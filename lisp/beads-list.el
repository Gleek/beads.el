;;; beads-list.el --- Issue list mode for Beads -*- lexical-binding: t -*-

;; Copyright (C) 2025 Christian Tietze

;; Author: Christian Tietze
;; Keywords: tools

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Tabulated issue list mode with sorting, filtering, and bulk operations.

;;; Code:

(require 'beads-client)
(require 'beads-detail)

(declare-function beads-client-types "beads-client")
(require 'beads-filter)
(require 'beads-preview)
(require 'beads-faces)
(require 'tabulated-list)
(require 'seq)

(declare-function beads-autoupdate-mode "beads-autoupdate")
(declare-function beads-menu "beads-transient")
(declare-function beads-show-hint "beads")
(declare-function beads-form-open "beads-form")
(declare-function beads-edit-field-minibuffer "beads-edit")
(declare-function beads-edit-field-completing "beads-edit")
(declare-function beads-edit-field-markdown "beads-edit")
(declare-function beads-project-buffer-name "beads-project")
(declare-function evil-set-initial-state "evil-core")
(declare-function evil-make-overriding-map "evil-core")

(defgroup beads-list nil
  "Issue list display for Beads."
  :group 'beads)

(defcustom beads-list-show-header-stats t
  "Whether to show statistics in the header line.
When non-nil, displays issue counts (total, open, blocked, ready)
in the header line of the list view."
  :type 'boolean
  :group 'beads-list)

(defcustom beads-list-columns
  '(type priority status id title date)
  "Columns to display in beads list view.
Available: id, date, status, priority, type, title, assignee, labels, deps."
  :type '(repeat (choice (const :tag "ID" id)
                         (const :tag "Date" date)
                         (const :tag "Status" status)
                         (const :tag "Priority" priority)
                         (const :tag "Type" type)
                         (const :tag "Title" title)
                         (const :tag "Assignee" assignee)
                         (const :tag "Labels" labels)
                         (const :tag "Dependencies" deps)))
  :group 'beads-list)

(define-obsolete-variable-alias 'beads-list-type-style 'beads-type-style "0.47")
(define-obsolete-variable-alias 'beads-list-type-glyph 'beads-type-glyph "0.47")

(defcustom beads-list-sort-mode 'sectioned
  "How to sort issues in the list view.
When `sectioned', group issues into three sections:
  1. Unblocked (open/in_progress) - sorted by priority
  2. Blocked - sorted by priority
  3. Completed (closed) - sorted by completion date
When `column', use standard tabulated-list column sorting."
  :type '(choice (const :tag "Sectioned (unblocked/blocked/closed)" sectioned)
                 (const :tag "Column-based" column))
  :group 'beads-list)

(defcustom beads-list-section-separators t
  "Whether to show visual separators between sections.
Only applies when `beads-list-sort-mode' is `sectioned'."
  :type 'boolean
  :group 'beads-list)

(defcustom beads-list-id-column-max-width 15
  "Maximum width for the ID column in beads list view.
When nil, the column width is unlimited and adjusts to the longest ID.
When an integer, the column width will not exceed this value."
  :type '(choice (const :tag "Unlimited" nil)
                 (integer :tag "Maximum width"))
  :group 'beads-list)

(define-obsolete-face-alias 'beads-list-status-open 'beads-status-open "0.47")
(define-obsolete-face-alias 'beads-list-status-in-progress 'beads-status-in-progress "0.47")
(define-obsolete-face-alias 'beads-list-status-closed 'beads-status-closed "0.47")
(define-obsolete-face-alias 'beads-list-status-blocked 'beads-status-blocked "0.47")
(define-obsolete-face-alias 'beads-list-status-hooked 'beads-status-hooked "0.47")
(define-obsolete-face-alias 'beads-list-priority-p0 'beads-priority-p0 "0.47")
(define-obsolete-face-alias 'beads-list-priority-p1 'beads-priority-p1 "0.47")

(defface beads-list-header-line
  '((t :inherit header-line))
  "Face for stats header line.")

(defface beads-list-header-count
  '((t :inherit bold))
  "Face for counts in header line.")

(defface beads-list-deps-blocked
  '((t :inherit beads-status-blocked))
  "Face for blocked dependency indicator.")

(defface beads-list-deps-parent
  '((t :inherit beads-status-in-progress))
  "Face for has-parent dependency indicator.")

(defface beads-list-deps-child
  '((t :inherit beads-status-closed))
  "Face for has-children dependency indicator.")

(define-obsolete-face-alias 'beads-list-type-gate 'beads-type-gate "0.47")
(define-obsolete-face-alias 'beads-list-type-convoy 'beads-type-convoy "0.47")
(define-obsolete-face-alias 'beads-list-type-agent 'beads-type-agent "0.47")
(define-obsolete-face-alias 'beads-list-type-role 'beads-type-role "0.47")
(define-obsolete-face-alias 'beads-list-type-rig 'beads-type-rig "0.47")

(defface beads-list-row-p0
  '((t :inherit hl-line :extend t))
  "Face for entire row of P0 priority issues.
Uses `:extend t' to highlight to end of line."
  :group 'beads-list)

(defcustom beads-list-highlight-p0-rows t
  "Whether to highlight entire rows for P0 priority issues.
When non-nil, P0 issues get a distinctive background color
across the entire row for maximum visibility."
  :type 'boolean
  :group 'beads-list)

(defvar beads-list--column-defs
  '((id       . ("ID"       10 t              beads-list--format-id))
    (date     . ("Date"     10 beads-list--sort-by-date beads-list--format-date))
    (status   . ("Stat"      4 t              beads--format-status))
    (priority . ("Pri"       4 t              beads--format-priority))
    (type     . ("Ty"        8 beads-list--sort-by-type beads--format-type))
    (title    . ("Title"    50 t              beads-list--format-title))
    (assignee . ("Assignee" 12 t              beads-list--format-assignee))
    (labels   . ("Labels"   15 t              beads-list--format-labels))
    (deps     . ("Dep"       3 t              beads-list--format-deps)))
  "Column definitions for beads list view.
Each entry is (SYMBOL . (HEADER WIDTH SORTABLE FORMATTER)).")

(defvar-local beads-list--marked nil
  "List of marked issue IDs in current buffer.")

(defvar-local beads-list--show-only-marked nil
  "When non-nil, only show marked issues in the list.")

(defun beads-list--build-format (&optional id-width status-width)
  "Build `tabulated-list-format' from `beads-list-columns'.
Automatically prepends the mark column.
Use ID-WIDTH and STATUS-WIDTH for the widths of the displayed values."
  (vconcat
   (cons (list " " 1 nil)
         (mapcar (lambda (col)
                   (let ((def (alist-get col beads-list--column-defs)))
                     (if def
                         (list (nth 0 def)
                               (cond ((and id-width (eq col 'id)) id-width)
                                     ((and status-width (eq col 'status)) status-width)
                                     ((and (eq col 'type) (eq beads-type-style 'icon)) 2)
                                     (t (nth 1 def)))
                               (nth 2 def))
                       (error "Unknown column: %s" col))))
                 beads-list-columns))))

(defun beads-list--fit-title (window)
  "Fit the title column to WINDOW and return non-nil if its width changed."
  (when-let* (((window-live-p window))
              (index (cl-position "Title" tabulated-list-format :key #'car :test #'equal))
              ((< index (1- (length tabulated-list-format)))))
    (let* ((available (apply #'min (mapcar #'window-body-width
                                           (get-buffer-window-list nil nil t))))
           (title (aref tabulated-list-format index))
           (reserved (+ tabulated-list-padding
                        (1- (length tabulated-list-format))
                        (seq-reduce (lambda (sum col)
                                      (+ sum (if (eq col title) 0 (cadr col))))
                                    tabulated-list-format 0)))
           (width (max (length (car title)) (- available reserved))))
      (unless (= width (cadr title))
        (setf (cadr title) width)
        t))))

(defun beads-list--max-id-width (issues)
  "Return the ID column width for ISSUES.
Computes the maximum ID length with a minimum of 5.
Respects `beads-list-id-column-max-width' when set."
  (let ((max-len (seq-reduce (lambda (acc issue)
                               (max acc (length (beads-list--format-id issue))))
                             issues 0)))
    (setq max-len (max 5 max-len))
    (if beads-list-id-column-max-width
        (min max-len beads-list-id-column-max-width)
      max-len)))

(defun beads-list--build-entry (issue)
  "Build entry vector for ISSUE based on `beads-list-columns'.
Automatically prepends the mark indicator."
  (let ((id (alist-get 'id issue)))
    (vconcat
     (cons (if (member id beads-list--marked) "*" " ")
           (mapcar (lambda (col)
                     (let ((def (alist-get col beads-list--column-defs)))
                       (if def
                           (funcall (nth 3 def) issue)
                         "")))
                   beads-list-columns)))))

(defun beads-list--column-name (column)
  "Return the header name for COLUMN."
  (car (alist-get column beads-list--column-defs)))

(defvar-local beads-list--issues nil
  "Cached list of issues for current buffer.")

(defvar-local beads-list--issue-index nil
  "Cached issues indexed by full issue ID.")

(defvar-local beads-list--filter nil
  "Current filter applied to issue list.
Created via `beads-filter-make' functions.")

(defvar-local beads-list--sort-mode-override nil
  "Buffer-local override for `beads-list-sort-mode'.
When non-nil, overrides the global setting for this buffer.")

(defvar-local beads-list--section-overlays nil
  "List of overlays used for section separators.")

(defun beads-list--effective-sort-mode ()
  "Return the effective sort mode for this buffer."
  (or beads-list--sort-mode-override beads-list-sort-mode))

(defvar-local beads-list--project-root nil
  "Project root for this beads list buffer.
Used to ensure refresh uses the correct project context.")

(declare-function beads-filter-menu "beads-transient")
(declare-function beads-delete-issue "beads-transient")
(declare-function beads-reopen-issue "beads-transient")
(declare-function beads-search "beads-transient")
(declare-function beads-stats "beads-transient")
(declare-function beads-create-issue "beads-transient")
(declare-function beads-create-issue-preview "beads-transient")
(declare-function beads-hierarchy-show "beads-hierarchy")
(declare-function beads-types-edit "beads-types")
(declare-function beads-views-menu "beads-transient")

(defvar beads-list-mark-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "m") #'beads-list-mark-regexp)
    map)
  "Keymap for mark prefix commands in beads-list-mode.")

(defvar beads-list-bulk-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "s") #'beads-list-bulk-status)
    (define-key map (kbd "p") #'beads-list-bulk-priority)
    (define-key map (kbd "a") #'beads-list-quick-assign)
    (define-key map (kbd "c") #'beads-list-bulk-close)
    (define-key map (kbd "D") #'beads-list-bulk-delete)
    map)
  "Keymap for bulk operation commands in beads-list-mode.")

(defvar beads-list-edit-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "t") #'beads-list-edit-title)
    (define-key map (kbd "s") #'beads-list-edit-status)
    (define-key map (kbd "p") #'beads-list-edit-priority)
    (define-key map (kbd "T") #'beads-list-edit-type)
    (define-key map (kbd "d") #'beads-list-edit-description)
    map)
  "Keymap for edit commands in beads-list-mode.")

(declare-function beads-copy-link "beads")

(defvar beads-list-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map tabulated-list-mode-map)
    (define-key map (kbd "y") #'beads-copy-link)
    (define-key map (kbd "g") #'beads-list-refresh)
    (define-key map (kbd "RET") #'beads-list-goto-issue)
    (define-key map (kbd "c") #'beads-create-issue)
    (define-key map (kbd "C") #'beads-create-issue-preview)
    (define-key map (kbd "e") beads-list-edit-map)
    (define-key map (kbd "E") #'beads-list-edit-form)
    (define-key map (kbd "f") #'beads-filter-menu)
    (define-key map (kbd "/") #'beads-search)
    (define-key map (kbd "H") #'beads-hierarchy-show)
    (define-key map (kbd "P") #'beads-preview-mode)
    (define-key map (kbd "S") #'beads-stats)
    (define-key map (kbd "T") #'beads-types-edit)
    (define-key map (kbd "D") #'beads-delete-issue)
    (define-key map (kbd "R") #'beads-reopen-issue)
    (define-key map (kbd "s") #'beads-list-toggle-sort-mode)
    (define-key map (kbd "o") #'beads-list-cycle-sort)
    (define-key map (kbd "O") #'beads-list-reverse-sort)
    (define-key map (kbd "m") #'beads-list-mark)
    (define-key map (kbd "u") #'beads-list-unmark)
    (define-key map (kbd "U") #'beads-list-unmark-all)
    (define-key map (kbd "t") #'beads-list-toggle-marks)
    (define-key map (kbd "%") beads-list-mark-map)
    (define-key map (kbd "* m") #'beads-list-mark-regexp)
    (define-key map (kbd "* *") #'beads-list-toggle-marked-filter)
    (define-key map (kbd "B") beads-list-bulk-map)
    (define-key map (kbd "x") #'beads-list-bulk-close)
    (define-key map (kbd "a") #'beads-list-quick-assign)
    (define-key map (kbd "A") #'beads-list-assign-to-me)
    (define-key map (kbd "V") #'beads-views-menu)
    (define-key map (kbd "q") #'beads-list-quit)
    (define-key map (kbd "?") #'beads-menu)
    (define-key map (kbd "C-c m") #'beads-menu)
    (define-key map (kbd "M-n") #'beads-list-next-section)
    (define-key map (kbd "M-p") #'beads-list-previous-section)
    map)
  "Keymap for beads-list-mode.")

(defun beads-list--print-entry (id cols)
  "Print entry ID with COLS, applying row-level styling for P0 issues."
  (let ((beg (point)))
    (tabulated-list-print-entry id cols)
    (when (and beads-list-highlight-p0-rows beads-list--issue-index
               (= 0 (alist-get 'priority (gethash id beads-list--issue-index) 2)))
      (add-face-text-property beg (point) 'beads-list-row-p0 t))))

(defun beads-list--format-header-line (stats)
  "Format STATS for display in header line."
  (let ((total (alist-get 'total_issues stats 0))
        (open (alist-get 'open_issues stats 0))
        (in-progress (alist-get 'in_progress_issues stats 0))
        (blocked (alist-get 'blocked_issues stats 0))
        (ready (alist-get 'ready_issues stats 0)))
    (format " %s total | %s %s | %s %s | %s %s | %s ready"
            (propertize (number-to-string total) 'face 'beads-list-header-count)
            (propertize (number-to-string open) 'face 'beads-list-header-count)
            (beads--status-text "open")
            (propertize (number-to-string in-progress) 'face 'beads-list-header-count)
            (beads--status-text "in_progress")
            (propertize (number-to-string blocked) 'face 'beads-list-header-count)
            (beads--status-text "blocked")
            (propertize (number-to-string ready) 'face 'beads-list-header-count))))

(defun beads-list--update-header-line (&optional stats)
  "Update the header line using asynchronously fetched STATS."
  (setq header-line-format
        (when (and beads-list-show-header-stats stats)
          (beads-list--format-header-line stats)))
  (force-mode-line-update))

(defvar-local beads-list--refresh-process nil
  "Current asynchronous refresh process.")

(defvar-local beads-list--refresh-token nil
  "Identity of the latest refresh; invalidates superseded callbacks.")

(defun beads-list--cancel-refresh ()
  "Cancel any pending refresh and invalidate its callbacks."
  (setq beads-list--refresh-token nil)
  (beads-backend-cancel beads-list--refresh-process)
  (setq beads-list--refresh-process nil))

(defun beads-list--fetch (token operation args callback)
  "Fetch OPERATION with ARGS for refresh TOKEN, then call CALLBACK.
Ignore results if the originating buffer is gone or TOKEN is obsolete."
  (let ((buffer (current-buffer)))
    (setq beads-list--refresh-process
          (beads-client-request-async
           operation args
           (lambda (result err)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (when (eq token beads-list--refresh-token)
                   (setq beads-list--refresh-process nil)
                   (funcall callback result err)))))))))

(defun beads-list--refresh-error (err)
  "Report refresh ERR, retaining existing rows and stopping auto-refresh."
  (when (bound-and-true-p beads-autoupdate-mode)
    (beads-autoupdate-mode -1))
  (message "Failed to fetch issues: %s" (error-message-string err)))

(defun beads-list--resize (window)
  "Redraw cached rows when WINDOW changes width."
  (when (and (eq (window-buffer window) (current-buffer))
             (beads-list--fit-title window))
    (beads-list--redraw window)))

(define-derived-mode beads-list-mode tabulated-list-mode "Beads-List"
  "Major mode for displaying Beads issues in a table.

\\{beads-list-mode-map}"
  (setq tabulated-list-format (beads-list--build-format))
  ;; Reserve the header line for statistics; keep column labels in the table.
  (setq-local tabulated-list-use-header-line nil)
  (setq tabulated-list-padding 2)
  (setq tabulated-list-sort-key (cons "Date" t))
  (setq tabulated-list-printer #'beads-list--print-entry)
  (add-hook 'tabulated-list-revert-hook #'beads-list-refresh nil t)
  (add-hook 'kill-buffer-hook #'beads-list--cancel-refresh nil t)
  (add-hook 'change-major-mode-hook #'beads-list--cancel-refresh nil t)
  (add-hook 'window-size-change-functions #'beads-list--resize nil t)
  (tabulated-list-init-header)
  (hl-line-mode 1)
  (beads-show-hint))

;; Configure evil-mode IF user has it loaded (does not enable evil)
(with-eval-after-load 'evil
  (evil-set-initial-state 'beads-list-mode 'normal)
  (evil-make-overriding-map beads-list-mode-map 'normal))

(defun beads-list-refresh (&optional silent)
  "Fetch issues asynchronously and refresh the display.
When SILENT is non-nil, suppress the success message.  Keep existing rows
while loading.  A newer refresh cancels the previous request; killing or
changing the buffer's mode cancels pending work.  Fetch errors stop automatic
refresh in this buffer."
  (interactive)
  (beads-list--cancel-refresh)
  (let ((token (setq beads-list--refresh-token (list 'refresh))))
    (beads-list--fetch
     token "list" nil
     (lambda (issues err)
       (cond
        (err (beads-list--refresh-error err))
        ((beads-filter-needs-ready-p beads-list--filter)
         (beads-list--fetch
          token "ready" '((limit . 0))
          (lambda (ready err)
            (if err
                (beads-list--refresh-error err)
              (beads-list--finish-refresh
               token issues (mapcar (lambda (issue) (alist-get 'id issue)) ready)
               silent)))))
        (t (beads-list--finish-refresh token issues nil silent)))))))

(defun beads-list--finish-refresh (token issues ready-ids silent)
  "Render ISSUES and READY-IDS for TOKEN, then fetch optional header stats.
SILENT suppresses the success message."
  (beads-list--render issues ready-ids silent)
  (when (eq (current-buffer) (window-buffer (selected-window)))
    (beads-preview-trigger))
  (if beads-list-show-header-stats
      (beads-list--fetch
       token "stats" nil
       (lambda (stats _err) (beads-list--update-header-line stats)))
    (beads-list--update-header-line)))

(defun beads-list--render (all-issues ready-ids silent)
  "Render ALL-ISSUES using READY-IDS, preserving the current view.
SILENT suppresses the success message."
  (beads--index-display-ids all-issues)
  (setq beads-list--issues (append (if beads-list--filter
                                      (beads-filter-apply beads-list--filter all-issues ready-ids)
                                    all-issues) nil)
        beads-list--issue-index (make-hash-table :test 'equal))
  (dolist (issue beads-list--issues)
    (puthash (alist-get 'id issue) issue beads-list--issue-index))
  (beads-list--repaint)
  (unless silent
    (message "Refreshed %d issues%s%s" (length beads-list--issues)
             (if beads-list--filter (format " [%s]" (beads-filter-name beads-list--filter)) "")
             (if (eq (beads-list--effective-sort-mode) 'sectioned) " (sectioned)" ""))))

(defun beads-list--repaint ()
  "Rebuild the layout and rows from the cached, filtered issues."
  (let* ((window (get-buffer-window (current-buffer) t))
         (issues (if beads-list--show-only-marked
                     (seq-filter (lambda (issue) (member (alist-get 'id issue) beads-list--marked))
                                 beads-list--issues)
                   beads-list--issues))
         (sectioned (eq (beads-list--effective-sort-mode) 'sectioned)))
    (setq tabulated-list-format
          (beads-list--build-format
           (beads-list--max-id-width issues)
           (seq-reduce (lambda (width issue)
                         (max width (string-width (beads--format-status issue))))
                       issues 4))
          tabulated-list-sort-key
          (unless sectioned
            (if (seq-find (lambda (col) (equal (car col) (car tabulated-list-sort-key)))
                          tabulated-list-format)
                tabulated-list-sort-key
              (when beads-list-columns (list (beads-list--column-name (car beads-list-columns))))))
          tabulated-list-entries (beads-list-entries
                                  (if sectioned (beads-list--sectioned-sort issues) issues)))
    (beads-list--fit-title window)
    (beads-list--redraw window)))

(defun beads-list--redraw (window)
  "Print the cached rows, keeping point and WINDOW's start when possible."
  (let ((id (tabulated-list-get-id))
        (line (line-number-at-pos))
        (top (when window (line-number-at-pos (window-start window)))))
    (tabulated-list-init-header)
    (tabulated-list-print t)
    (beads-list--add-section-separators)
    (when (and id (not (equal id (tabulated-list-get-id))))
      (forward-line (1- line)))
    (when top
      (save-excursion
        (goto-char (point-min))
        (forward-line (1- top))
        (set-window-start window (point))))))

(defun beads-list-goto-id (id)
  "Move point to the line with issue ID.
Returns t if found, nil otherwise."
  (let ((found nil))
    (goto-char (point-min))
    (while (and (not found) (not (eobp)))
      (if (equal id (tabulated-list-get-id))
          (setq found t)
        (forward-line 1)))
    found))

(defun beads-list-entries (issues)
  "Convert ISSUES to tabulated-list entries."
  (mapcar (lambda (issue)
            (let ((id (alist-get 'id issue)))
              (list id (beads-list--build-entry issue))))
          issues))

(defun beads-list--format-id (issue)
  "Format ID column for ISSUE."
  (beads--display-id (alist-get 'id issue)))

(defun beads-list--sort-by-type (a b)
  "Compare entries A and B by the type names behind their icons."
  (let ((column (1+ (cl-position 'type beads-list-columns))))
    (string< (or (get-text-property 0 'beads-issue-type (aref (cadr a) column)) "")
             (or (get-text-property 0 'beads-issue-type (aref (cadr b) column)) ""))))

(defun beads-list--format-date (issue)
  "Format the creation date of ISSUE."
  (beads--format-created-date (alist-get 'created_at issue)))

(defun beads-list--sort-by-date (a b)
  "Compare entries A and B by their date column for sorting.
Returns non-nil if A should come before B."
  (let* ((column (1+ (cl-position 'date beads-list-columns)))
         (date-a (get-text-property 0 'beads-created-time (aref (cadr a) column)))
         (date-b (get-text-property 0 'beads-created-time (aref (cadr b) column))))
    (and date-b (or (not date-a) (< date-a date-b)))))

(defun beads-list--issue-section (issue)
  "Return section number for ISSUE: 0=unblocked, 1=blocked, 2=closed."
  (let ((status (alist-get 'status issue)))
    (cond
     ((string= status "closed") 2)
     ((string= status "blocked") 1)
     (t 0))))

(defun beads-list--sectioned-sort (issues)
  "Sort ISSUES into sections: unblocked, blocked, closed.
ISSUES can be a list or vector.
Within unblocked and blocked sections, sort by priority (ascending).
Within closed section, sort by closed_at date (most recent first)."
  (let ((unblocked nil)
        (blocked nil)
        (closed nil))
    (seq-doseq (issue issues)
      (pcase (beads-list--issue-section issue)
        (0 (push issue unblocked))
        (1 (push issue blocked))
        (2 (push issue closed))))
    (setq unblocked (sort unblocked
                          (lambda (a b)
                            (let ((status-a (alist-get 'status a))
                                  (status-b (alist-get 'status b))
                                  (prio-a (alist-get 'priority a 2))
                                  (prio-b (alist-get 'priority b 2)))
                              (cond
                               ((and (string= status-a "in_progress")
                                     (not (string= status-b "in_progress")))
                                t)
                               ((and (not (string= status-a "in_progress"))
                                     (string= status-b "in_progress"))
                                nil)
                               (t (< prio-a prio-b)))))))
    (setq blocked (sort blocked
                        (lambda (a b)
                          (< (alist-get 'priority a 2)
                             (alist-get 'priority b 2)))))
    (setq closed (sort closed
                       (lambda (a b)
                         (let ((date-a (or (alist-get 'closed_at a) ""))
                               (date-b (or (alist-get 'closed_at b) "")))
                           (string> date-a date-b)))))
    (append unblocked blocked closed)))

(defun beads-list--clear-section-overlays ()
  "Remove all section separator overlays."
  (mapc #'delete-overlay beads-list--section-overlays)
  (setq beads-list--section-overlays nil))

(defun beads-list--add-section-separators ()
  "Add visual separators between sections after printing.
Only adds separators when in sectioned sort mode and
`beads-list-section-separators' is non-nil."
  (beads-list--clear-section-overlays)
  (when (and beads-list-section-separators
             (eq (beads-list--effective-sort-mode) 'sectioned))
    (save-excursion
      (goto-char (point-min))
      (let ((prev-section nil))
        (while (not (eobp))
          (when-let* ((issue (beads-list--get-issue-at-point))
                      (section (beads-list--issue-section issue)))
            (when (and prev-section (> section prev-section))
              (let* ((ov (make-overlay (line-beginning-position)
                                       (line-beginning-position)))
                     (label (capitalize (beads--status-text (if (= section 1) "blocked" "closed"))))
                     (separator (propertize (format "\n  ── %s ──\n" label)
                                            'face 'shadow)))
                (overlay-put ov 'before-string separator)
                (push ov beads-list--section-overlays)))
            (setq prev-section section))
          (forward-line 1))))))

(defun beads-list--section-positions ()
  "Return sorted list of section start positions.
Includes `point-min' for the first section and overlay positions
for subsequent sections."
  (let ((positions (list (point-min))))
    (dolist (ov beads-list--section-overlays)
      (when (overlay-buffer ov)
        (push (overlay-start ov) positions)))
    (sort positions #'<)))

(defun beads-list-next-section ()
  "Move point to the next section in the beads list."
  (interactive)
  (let* ((positions (beads-list--section-positions))
         (next (seq-find (lambda (pos) (> pos (point))) positions)))
    (when next
      (goto-char next))))

(defun beads-list-previous-section ()
  "Move point to the previous section in the beads list."
  (interactive)
  (let* ((positions (reverse (beads-list--section-positions)))
         (prev (seq-find (lambda (pos) (< pos (point))) positions)))
    (when prev
      (goto-char prev))))

(defun beads-list--format-title (issue)
  "Format title column for ISSUE on one line."
  (replace-regexp-in-string "[\r\n]+" " " (alist-get 'title issue "")))

(defun beads-list--format-assignee (issue)
  "Format assignee column for ISSUE."
  (or (alist-get 'assignee issue) ""))

(defun beads-list--format-labels (issue)
  "Format labels column for ISSUE as comma-separated string."
  (let ((labels (alist-get 'labels issue)))
    (if (and labels (> (length labels) 0))
        (mapconcat #'identity labels ",")
      "")))

(defun beads-list--format-deps (issue)
  "Format dependency indicator for ISSUE.
Shows ↑ for has parents, ↓ for has children, ↕ for both."
  (let ((dep-count (alist-get 'dependency_count issue 0))
        (dependent-count (alist-get 'dependent_count issue 0)))
    (cond
     ((and (> dep-count 0) (> dependent-count 0))
      (propertize "↕" 'face 'beads-list-deps-parent))
     ((> dep-count 0)
      (propertize "↑" 'face 'beads-list-deps-blocked))
     ((> dependent-count 0)
      (propertize "↓" 'face 'beads-list-deps-child))
     (t ""))))

(defun beads-list--get-issue-at-point ()
  "Get issue data at current line.
Returns the issue alist or nil if not found."
  (when beads-list--issue-index
    (gethash (tabulated-list-get-id) beads-list--issue-index)))

(defun beads-list--has-active-filter ()
  "Return non-nil if any filter is currently active."
  (or beads-list--filter beads-list--show-only-marked))

(defun beads-list-quit ()
  "Quit beads list, clearing filters progressively.
First clears active filters, then closes preview, then quits window."
  (interactive)
  (cond
   ((beads-list--has-active-filter)
    (setq beads-list--filter nil)
    (setq beads-list--show-only-marked nil)
    (beads-list-refresh t)
    (message "Filter cleared"))
   (beads-preview-mode
    (beads-preview-mode -1))
   (t
    (quit-window))))

(defun beads-list-toggle-sort-mode ()
  "Toggle between sectioned and column sort modes."
  (interactive)
  (setq beads-list--sort-mode-override
        (if (eq (beads-list--effective-sort-mode) 'sectioned)
            'column
          'sectioned))
  (if (eq beads-list--sort-mode-override 'column)
      (setq tabulated-list-sort-key (cons "Date" t)))
  (beads-list--repaint)
  (message "Sort mode: %s" beads-list--sort-mode-override))

(defun beads-sort-by-column (column &optional descending)
  "Sort by COLUMN symbol or header name.  Reverse when DESCENDING is non-nil."
  (let ((name (if (symbolp column) (beads-list--column-name column) column)))
    (unless (member name (mapcar #'beads-list--column-name beads-list-columns))
      (user-error "Column is hidden or unknown: %s" column))
    (setq beads-list--sort-mode-override 'column
          tabulated-list-sort-key (cons name descending))
    (beads-list--repaint)
    (message "Sorted by %s%s" name (if descending " (descending)" ""))))

(defun beads-list-cycle-sort ()
  "Cycle through sort columns.
If in sectioned mode, first switches to column mode."
  (interactive)
  (let* ((columns (mapcar #'beads-list--column-name beads-list-columns))
         (index (cl-position (or (car tabulated-list-sort-key) "Date") columns :test #'equal)))
    (unless columns (user-error "No issue columns to sort"))
    (beads-sort-by-column (nth (mod (1+ (or index -1)) (length columns)) columns)
                          (cdr tabulated-list-sort-key))))

(defun beads-list-reverse-sort ()
  "Reverse the current sort direction.
If in sectioned mode, first switches to column mode."
  (interactive)
  (beads-sort-by-column (or (car tabulated-list-sort-key)
                            (and (memq 'date beads-list-columns) 'date)
                            (car beads-list-columns))
                        (not (cdr tabulated-list-sort-key))))

(defun beads-list-mark ()
  "Mark issue at point and move to next line."
  (interactive)
  (when-let ((id (tabulated-list-get-id)))
    (unless (member id beads-list--marked)
      (push id beads-list--marked))
    (beads-list--repaint)
    (forward-line 1)
    (message "%d marked" (length beads-list--marked))))

(defun beads-list-unmark ()
  "Unmark issue at point and move to next line."
  (interactive)
  (when-let ((id (tabulated-list-get-id)))
    (setq beads-list--marked (delete id beads-list--marked))
    (beads-list--repaint)
    (unless beads-list--show-only-marked (forward-line 1))
    (message "%d marked" (length beads-list--marked))))

(defun beads-list-unmark-all ()
  "Unmark all marked issues."
  (interactive)
  (let ((count (length beads-list--marked)))
    (setq beads-list--marked nil)
    (beads-list--repaint)
    (message "Unmarked %d issue%s" count (if (= count 1) "" "s"))))

(defun beads-list-toggle-marks ()
  "Toggle marks: marked become unmarked and vice versa."
  (interactive)
  (let ((all-ids (mapcar (lambda (issue) (alist-get 'id issue)) beads-list--issues)))
    (setq beads-list--marked
          (seq-filter (lambda (id) (not (member id beads-list--marked))) all-ids))
    (beads-list--repaint)
    (message "%d marked" (length beads-list--marked))))

(defun beads-list-mark-regexp (regexp)
  "Mark all issues whose title matches REGEXP."
  (interactive "sMark issues matching (title): ")
  (let ((count 0))
    (dolist (issue beads-list--issues)
      (let ((id (alist-get 'id issue))
            (title (alist-get 'title issue "")))
        (when (string-match-p regexp title)
          (unless (member id beads-list--marked)
            (push id beads-list--marked)
            (setq count (1+ count))))))
    (beads-list--repaint)
    (message "Marked %d issue%s (%d total)" count (if (= count 1) "" "s") (length beads-list--marked))))

(defun beads-list-toggle-marked-filter ()
  "Toggle display between all issues and only marked issues."
  (interactive)
  (if (null beads-list--marked)
      (message "No marked issues")
    (setq beads-list--show-only-marked (not beads-list--show-only-marked))
    (beads-list--repaint)
    (message "%s" (if beads-list--show-only-marked
                      (format "Showing %d marked issue(s)" (length beads-list--marked))
                    "Showing all issues"))))

(defun beads-list--get-marked-or-at-point ()
  "Return list of marked issue IDs, or ID at point if none marked."
  (if beads-list--marked
      beads-list--marked
    (when-let ((id (tabulated-list-get-id)))
      (list id))))

(defun beads-list-bulk-status (status)
  "Set STATUS for all marked issues (or issue at point if none marked)."
  (interactive
   (list (beads--read-status "Status: " beads--issue-statuses)))
  (let ((ids (beads-list--get-marked-or-at-point)))
    (unless ids
      (user-error "No issues marked or at point"))
    (let ((count 0)
          (errors 0))
      (dolist (id ids)
        (condition-case nil
            (progn
              (beads-client-update id :status status)
              (setq count (1+ count)))
          (beads-client-error
           (setq errors (1+ errors)))))
      (beads-list-refresh t)
      (if (> errors 0)
          (message "Updated %d issue(s), %d error(s)" count errors)
        (message "Updated %d issue(s) to %s" count (beads--status-text status))))))

(defun beads-list-bulk-priority (priority)
  "Set PRIORITY for all marked issues (or issue at point if none marked)."
  (interactive
   (let ((choice (completing-read "Priority: " (beads--priority-options) nil t)))
     (list (string-to-number (substring choice 1)))))
  (let ((ids (beads-list--get-marked-or-at-point)))
    (unless ids
      (user-error "No issues marked or at point"))
    (let ((count 0)
          (errors 0))
      (dolist (id ids)
        (condition-case nil
            (progn
              (beads-client-update id :priority priority)
              (setq count (1+ count)))
          (beads-client-error
           (setq errors (1+ errors)))))
      (beads-list-refresh t)
      (if (> errors 0)
          (message "Updated %d issue(s), %d error(s)" count errors)
        (message "Updated %d issue(s) to P%d" count priority)))))

(defun beads-list-bulk-close ()
  "Close all marked issues (or issue at point if none marked)."
  (interactive)
  (let ((ids (beads-list--get-marked-or-at-point)))
    (unless ids
      (user-error "No issues marked or at point"))
    (when (or (= (length ids) 1)
              (yes-or-no-p (format "Close %d issues? " (length ids))))
      (let ((count 0)
            (errors 0)
            (blocked-ids nil))
        (dolist (id ids)
          (condition-case err
              (progn
                (beads-client-close id)
                (setq count (1+ count)))
            (beads-client-error
             (setq errors (1+ errors))
             (when (string-match-p "\\(blocker\\|blocked\\|open depend\\)"
                                   (error-message-string err))
               (push id blocked-ids)))))
        (setq beads-list--marked nil)
        (beads-list-refresh t)
        (cond
         (blocked-ids
          (message "Closed %d issue(s), %d blocked (press H on issue to view blockers)"
                   count (length blocked-ids)))
         ((> errors 0)
          (message "Closed %d issue(s), %d error(s)" count errors))
         (t
          (message "Closed %d issue(s)" count)))))))

(defun beads-list-bulk-delete ()
  "Delete all marked issues (or issue at point if none marked).
Prompts for confirmation."
  (interactive)
  (let ((ids (beads-list--get-marked-or-at-point)))
    (unless ids
      (user-error "No issues marked or at point"))
    (when (yes-or-no-p (format "DELETE %d issue(s)? This cannot be undone! " (length ids)))
      (let ((count 0)
            (errors 0))
        (dolist (id ids)
          (condition-case nil
              (progn
                (beads-client-delete id :force t)
                (setq count (1+ count)))
            (beads-client-error
             (setq errors (1+ errors)))))
        (setq beads-list--marked nil)
        (beads-list-refresh t)
        (if (> errors 0)
            (message "Deleted %d issue(s), %d error(s)" count errors)
          (message "Deleted %d issue(s)" count))))))

(defun beads-list--collect-assignees ()
  "Collect unique assignees from current issue list."
  (let ((assignees nil))
    (dolist (issue beads-list--issues)
      (when-let ((assignee (alist-get 'assignee issue)))
        (unless (or (string-empty-p assignee)
                    (member assignee assignees))
          (push assignee assignees))))
    (sort assignees #'string<)))

(defun beads-list--collect-types ()
  "Collect unique issue types from current issue list."
  (let ((types nil))
    (dolist (issue beads-list--issues)
      (when-let ((type (alist-get 'issue_type issue)))
        (unless (or (string-empty-p type)
                    (member type types))
          (push type types))))
    (sort types #'string<)))

(defun beads-list-available-types ()
  "Return list of available issue types.
Combines types from daemon with any custom types found in current issues."
  (let ((daemon-types (beads-get-types))
        (custom-types (beads-list--collect-types)))
    (sort (seq-uniq (append daemon-types custom-types)) #'string<)))

(defun beads-list-quick-assign (assignee)
  "Assign ASSIGNEE to marked issues or issue at point.
With completion for known assignees from current issues."
  (interactive
   (let* ((known (beads-list--collect-assignees))
          (user (or (getenv "USER") (getenv "USERNAME") "me"))
          (choices (delete-dups (cons user known))))
     (list (completing-read "Assign to: " choices nil nil))))
  (let ((ids (beads-list--get-marked-or-at-point)))
    (unless ids
      (user-error "No issues marked or at point"))
    (let ((count 0)
          (errors 0))
      (dolist (id ids)
        (condition-case nil
            (progn
              (beads-client-update id :assignee assignee)
              (setq count (1+ count)))
          (beads-client-error
           (setq errors (1+ errors)))))
      (setq beads-list--marked nil)
      (beads-list-refresh t)
      (if (> errors 0)
          (message "Assigned %d issue(s) to %s, %d error(s)" count assignee errors)
        (message "Assigned %d issue(s) to %s" count assignee)))))

(defun beads-list-assign-to-me ()
  "Assign marked issues or issue at point to current user."
  (interactive)
  (let ((user (or (getenv "USER") (getenv "USERNAME") "me")))
    (beads-list-quick-assign user)))

(defun beads-list-goto-issue ()
  "Navigate to or display details for issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (condition-case err
          (let ((id (alist-get 'id issue)))
            (let ((full-issue (beads-client-show id)))
              (beads-detail-open full-issue)))
        (beads-client-error
         (message "Failed to fetch issue details: %s" (error-message-string err))))
    (message "No issue at point")))

(defun beads-list-edit-form ()
  "Open form editor for issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (condition-case err
          (let ((id (alist-get 'id issue)))
            (let ((full-issue (beads-client-show id)))
              (require 'beads-form)
              (beads-form-open full-issue)))
        (beads-client-error
         (message "Failed to fetch issue: %s" (error-message-string err))))
    (message "No issue at point")))

(defun beads-list-edit-title ()
  "Edit title of issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (let ((id (alist-get 'id issue))
            (title (alist-get 'title issue)))
        (require 'beads-edit)
        (when (beads-edit-field-minibuffer id :title title "Title: ")
          (beads-list-refresh)))
    (message "No issue at point")))

(defun beads-list-edit-status ()
  "Edit status of issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (let ((id (alist-get 'id issue))
            (status (alist-get 'status issue)))
        (require 'beads-edit)
        (when (beads-edit-field-completing
               id :status status "Status: "
               beads--issue-statuses)
          (beads-list-refresh)))
    (message "No issue at point")))

(defun beads-list-edit-priority ()
  "Edit priority of issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (let* ((id (alist-get 'id issue))
             (priority (alist-get 'priority issue))
             (priority-str (format "P%d" priority))
             (choices (beads--priority-options)))
        (when-let ((new-value (completing-read "Priority: " choices nil t priority-str)))
          (unless (string= new-value priority-str)
            (let ((new-priority (string-to-number (substring new-value 1))))
              (condition-case err
                  (progn
                    (beads-client-update id :priority new-priority)
                    (message "Updated priority for %s" id)
                    (beads-list-refresh))
                (beads-client-error
                 (message "Failed to update: %s" (error-message-string err))))))))
    (message "No issue at point")))

(defun beads-list-edit-type ()
  "Edit type of issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (let ((id (alist-get 'id issue))
            (type (alist-get 'issue_type issue)))
        (require 'beads-edit)
        (when (beads-edit-field-completing
               id :issue-type type "Type: "
               (beads-get-types))
          (beads-list-refresh)))
    (message "No issue at point")))

(defun beads-list-edit-description ()
  "Edit description of issue at point."
  (interactive)
  (if-let ((issue (beads-list--get-issue-at-point)))
      (condition-case err
          (let* ((id (alist-get 'id issue))
                 (full-issue (beads-client-show id))
                 (description (alist-get 'description full-issue)))
            (require 'beads-edit)
            (beads-edit-field-markdown id :description description))
        (beads-client-error
         (message "Failed to fetch issue: %s" (error-message-string err))))
    (message "No issue at point")))

;;;###autoload
(defun beads-list ()
  "Open the Beads issue list buffer.
If beads-project.el is loaded and per-project buffers are enabled,
creates a project-specific buffer."
  (interactive)
  (let* ((buffer-name (if (featurep 'beads-project)
                          (beads-project-buffer-name)
                        "*Beads Issues*"))
         (buffer (get-buffer-create buffer-name))
         (project-root default-directory))
    (with-current-buffer buffer
      (unless (eq major-mode 'beads-list-mode)
        (beads-list-mode))
      (setq default-directory project-root
            beads-list--project-root project-root)
      (beads-list-refresh))
    (switch-to-buffer buffer)))

(provide 'beads-list)
;;; beads-list.el ends here
