;;; beads-detail.el --- Issue detail view for Beads -*- lexical-binding: t -*-

;; Copyright (C) 2025 Christian Tietze

;; Author: Christian Tietze
;; Keywords: tools, ui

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

;; Full issue detail view with all fields and metadata display.

;;; Code:

(require 'beads-client)
(require 'beads-faces)
(require 'beads-backend)
(require 'beads-edit)
(require 'beads-filter)
(require 'seq)
(require 'json)
(require 'parse-time)

(declare-function vui-mount "vui")
(declare-function vui-component "vui")
(defvar vui-mode-map)
(declare-function beads-vui-detail-view "beads-vui")

(declare-function beads-menu "beads-transient")
(declare-function beads-delete-issue "beads-transient")
(declare-function beads-reopen-issue "beads-transient")
(declare-function beads-list "beads-list")
(declare-function beads-list-refresh "beads-list")
(declare-function beads-form-open "beads-form")
(declare-function beads-show-hint "beads")
(declare-function beads-hierarchy-show "beads-hierarchy")
(declare-function evil-set-initial-state "evil-core")
(declare-function evil-make-overriding-map "evil-core")

(defgroup beads-detail nil
  "Issue detail display for Beads."
  :group 'beads)

(defcustom beads-detail-render-markdown t
  "Whether to render markdown syntax highlighting in detail view.
When non-nil and `markdown-mode' is available, descriptions, design notes,
acceptance criteria, and comments will be fontified with markdown highlighting."
  :type 'boolean
  :group 'beads-detail)

(defcustom beads-detail-use-vui t
  "Whether to use vui.el for rendering the detail view.
When non-nil, uses declarative vui components for layout.
When nil, uses traditional text insertion with properties."
  :type 'boolean
  :group 'beads-detail)

(defcustom beads-detail-section-style 'heading
  "How to render content sections in the detail view.
`heading'   - section heading with indented content, no separator line.
`separator' - horizontal rule above each section heading (classic style)."
  :type '(choice (const :tag "Heading only (compact)" heading)
                 (const :tag "Separator line above heading" separator))
  :group 'beads-detail)

(defcustom beads-detail-vui-editable t
  "Whether to show inline edit buttons in vui detail view.
Only applies when `beads-detail-use-vui' is non-nil."
  :type 'boolean
  :group 'beads-detail)

(defface beads-detail-id-face
  '((t :inherit beads-issue-metadata))
  "Face for issue ID in detail view.")

(defface beads-detail-title-face
  '((t :height 1.2 :weight bold))
  "Face for issue title in detail view.")

(defface beads-detail-header-face
  '((t :weight bold :underline t))
  "Face for section headers in detail view.")

(defface beads-detail-label-face
  '((t :weight bold))
  "Face for field labels in detail view.")

(defface beads-detail-value-face
  '((t :inherit default))
  "Face for field values in detail view.")

(defvar-local beads-detail--current-issue-id nil
  "Issue ID currently displayed in this buffer.")

(defvar-local beads-detail--current-issue nil
  "Full issue data currently displayed in this buffer.")

(defvar beads-detail-label-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "a") #'beads-detail-edit-label-add)
    (define-key map (kbd "r") #'beads-detail-edit-label-remove)
    map)
  "Keymap for label commands in beads-detail-mode.")

(defvar beads-detail-edit-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "d") #'beads-detail-edit-description)
    (define-key map (kbd "D") #'beads-detail-edit-design)
    (define-key map (kbd "a") #'beads-detail-edit-acceptance)
    (define-key map (kbd "n") #'beads-detail-edit-notes)
    (define-key map (kbd "t") #'beads-detail-edit-title)
    (define-key map (kbd "s") #'beads-detail-edit-status)
    (define-key map (kbd "p") #'beads-detail-edit-priority)
    (define-key map (kbd "T") #'beads-detail-edit-type)
    (define-key map (kbd "A") #'beads-detail-edit-assignee)
    (define-key map (kbd "x") #'beads-detail-edit-external-ref)
    (define-key map (kbd "l") beads-detail-label-map)
    map)
  "Keymap for edit commands in beads-detail-mode.")

(declare-function beads-copy-link "beads")

(defvar beads-detail-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "y") #'beads-copy-link)
    (define-key map (kbd "g") #'beads-detail-refresh)
    (define-key map (kbd "q") #'quit-window)
    (define-key map (kbd "e") beads-detail-edit-map)
    (define-key map (kbd "E") #'beads-detail-edit-form)
    (define-key map (kbd "H") #'beads-hierarchy-show)
    (define-key map (kbd "P") #'beads-detail-goto-parent)
    (define-key map (kbd "C") #'beads-detail-view-children)
    (define-key map (kbd "c") #'beads-detail-add-comment)
    (define-key map (kbd "D") #'beads-delete-issue)
    (define-key map (kbd "R") #'beads-reopen-issue)
    (define-key map (kbd "?") #'beads-menu)
    (define-key map (kbd "C-c m") #'beads-menu)
    (define-key map (kbd "M-n") #'beads-detail-next-section)
    (define-key map (kbd "M-p") #'beads-detail-previous-section)
    map)
  "Keymap for beads-detail-mode.")

(define-derived-mode beads-detail-mode special-mode "Beads-Detail"
  "Major mode for displaying Beads issue details.

\\{beads-detail-mode-map}"
  (setq buffer-read-only t)
  (visual-line-mode 1)
  (beads-show-hint))

(declare-function vui-mode "vui")

(defvar beads-detail-vui-mode-map
  (make-sparse-keymap)
  "Keymap for `beads-detail-vui-mode'.
Inherits bindings from both `beads-detail-mode-map' and `vui-mode-map'.")

(define-derived-mode beads-detail-vui-mode vui-mode "Beads-Detail"
  "Major mode for vui-based Beads detail view.
Derives from `vui-mode' and inherits keybindings from `beads-detail-mode'.

\\{beads-detail-vui-mode-map}"
  (visual-line-mode 1)
  (set-keymap-parent beads-detail-vui-mode-map
                     (make-composed-keymap beads-detail-mode-map vui-mode-map))
  (beads-show-hint))

;; Configure evil-mode IF user has it loaded (does not enable evil)
(with-eval-after-load 'evil
  (evil-set-initial-state 'beads-detail-mode 'normal)
  (evil-make-overriding-map beads-detail-mode-map 'normal)
  (evil-set-initial-state 'beads-detail-vui-mode 'normal)
  (evil-make-overriding-map beads-detail-vui-mode-map 'normal))

(defconst beads-detail--preview-buffer-name "*Beads Preview*")

(defvar-local beads-detail--request nil)

(defun beads-detail--cancel-request ()
  (beads-backend-cancel beads-detail--request)
  (setq beads-detail--request nil))

(defun beads-detail--event-fields (value)
  (when (and (stringp value) (string-prefix-p "{" value))
    (ignore-errors (json-parse-string value :object-type 'alist))))

(defun beads-detail--event-status (value)
  (when (stringp value)
    (let ((status (or (alist-get 'status (beads-detail--event-fields value)) value)))
      (when (and (stringp status) (string-match-p "\\`[a-z_]+\\'" status))
        (beads--status-text status)))))

(defun beads-detail--event-summary (event)
  (let ((kind (alist-get 'event_type event)))
    (pcase kind
      ("status_changed"
       (let ((before (beads-detail--event-status (alist-get 'old_value event)))
             (after (beads-detail--event-status (alist-get 'new_value event))))
         (if (and before after)
             (format "Status: %s → %s" before after)
           "Status changed")))
      ("updated"
       (let* ((patch (beads-detail--event-fields (alist-get 'new_value event)))
              (fields (seq-filter (lambda (field) (assq field patch))
                                  '(title description design acceptance_criteria notes
                                    assignee priority issue_type due_at defer_until))))
         (if fields
             (concat "Updated " (mapconcat (lambda (field)
                                             (replace-regexp-in-string "_" " " (symbol-name field)))
                                           fields ", "))
           "Updated")))
      ((or "label_added" "label_removed")
       (let ((comment (alist-get 'comment event)))
         (if (and (stringp comment)
                  (string-match "\\`\\(?:Added\\|Removed\\) label: \\([[:alnum:]_./:-]+\\)\\'" comment))
             (format "Label %s: %s" (if (equal kind "label_added") "added" "removed")
                     (match-string 1 comment))
           (if (equal kind "label_added") "Label added" "Label removed"))))
      ((or "created" "closed" "reopened") (capitalize kind))
      ("commented" "Comment added")
      ("dependency_added" "Dependency added")
      ("dependency_removed" "Dependency removed")
      (_ "Issue changed"))))

(defun beads-detail--history-node (unicode connected)
  "Return an event node, drawing the line through it when CONNECTED."
  (cond
   ((not unicode) "*")
   (connected (compose-string (copy-sequence "│●") nil nil '(?│ (mc . mc) ?●)))
   (t "●")))

(defun beads-detail--history-text (events error)
  "Return a newest-first summary of audit EVENTS or a fallback for ERROR."
  (cond
   (error "Audit history unavailable.")
   ((null events) "No audit events recorded.")
   (t
    (let* ((beads-created-date-format 'relative)
           (unicode (seq-every-p #'char-displayable-p "│●→"))
           (rows (mapcar
                  (lambda (event)
                    (cons (or (ignore-errors
                                (date-to-time (alist-get 'created_at event))) 0)
                          event))
                  ;; Keep the existing order for equal timestamps.
                  (reverse events)))
           (ordered (seq-sort (lambda (a b) (time-less-p (car b) (car a))) rows))
           (connected (cdr ordered))
           (node (beads-detail--history-node unicode connected))
           (continuation (if connected (if unicode "│" "|") " "))
           ;; Redisplay aligns these spaces even in proportional fonts.
           (event-column 13)
           (actor-column 44)
           (event-gap (propertize " " 'display `(space :align-to ,event-column)))
           (actor-gap (propertize " " 'display `(space :align-to ,actor-column))))
      (mapconcat
       (lambda (row)
         (let* ((event (cdr row))
                (timestamp (alist-get 'created_at event))
                (age (if (equal (car row) 0) "Unknown time"
                       (propertize (beads--format-created-date timestamp)
                                   'help-echo timestamp)))
                (actor (or (alist-get 'actor event) "Unknown actor"))
                (summary (beads-detail--event-summary event)))
           (propertize
            (concat node " " age event-gap " "
                    (if unicode summary
                      (replace-regexp-in-string "→" "->" summary))
                    (when (> (string-width summary) (- actor-column event-column 1))
                      (concat "\n" continuation))
                    actor-gap " "
                    (string-trim (replace-regexp-in-string "[[:cntrl:]]" " " actor)))
            'wrap-prefix (concat continuation "   "))))
       ordered
       "\n")))))

(defun beads-detail--draw (issue timeline)
  "Redraw ISSUE and optional TIMELINE, preserving point and window start."
  (let* ((saved-point (point))
         (window (get-buffer-window (current-buffer) t))
         (saved-window-point (and window (window-point window)))
         (saved-start (and window (window-start window))))
    (if (derived-mode-p 'beads-detail-vui-mode)
        (beads-detail--render-vui (current-buffer) issue timeline)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (beads-detail--render issue)
        (when timeline
          (insert "\n" (propertize "Timeline:\n\n" 'face 'beads-detail-header-face)
                  timeline "\n"))))
    (goto-char (min saved-point (point-max)))
    (when (window-live-p window)
      (set-window-point window (min saved-window-point (point-max)))
      (set-window-start window (min saved-start (point-max)) t))))

(defun beads-detail--load-history (issue)
  (let ((buffer (current-buffer)) process)
    (condition-case nil
        (setq process
              (beads-backend-cli-execute-async
               "history" `((id . ,(alist-get 'id issue)))
               (lambda (events error)
                 (when (buffer-live-p buffer)
                   (with-current-buffer buffer
                     (when (eq process beads-detail--request)
                       (setq beads-detail--request nil)
                       (beads-detail--draw issue (beads-detail--history-text events error))))))))
      (error (beads-detail--draw issue (beads-detail--history-text nil t))))
    (setq beads-detail--request process)))

(defun beads-detail--populate-buffer (buffer issue &optional preview refresh)
  "Render ISSUE in BUFFER using the calling workspace.
Skip audit history for PREVIEW and keep the current view type on REFRESH."
  (let ((directory default-directory)
        (preview (or preview (equal (buffer-name buffer) beads-detail--preview-buffer-name))))
    (with-current-buffer buffer
      (beads-detail--cancel-request)
      (unless refresh
        (let ((mode (if beads-detail-use-vui #'beads-detail-vui-mode #'beads-detail-mode)))
          (unless (eq major-mode mode)
            (funcall mode))))
      (add-hook 'kill-buffer-hook #'beads-detail--cancel-request nil t)
      (add-hook 'change-major-mode-hook #'beads-detail--cancel-request nil t)
      (setq default-directory directory
            beads-detail--current-issue-id (alist-get 'id issue)
            beads-detail--current-issue issue)
      (beads-detail--draw issue (unless preview "Loading audit history…"))
      (unless refresh (goto-char (point-min)))
      (unless preview
        (beads-detail--load-history issue)))))

(defun beads-detail-open (issue)
  "Open ISSUE, reusing an existing detail window when possible.
Creates a unique buffer per issue and focuses it.  Older issue buffers
remain available for manual comparison in split windows."
  (let ((buffer (get-buffer-create (format "*Beads Detail: %s*" (alist-get 'id issue)))))
    (beads-detail--populate-buffer buffer issue)
    (let ((window (display-buffer buffer
                                  '((display-buffer-reuse-window
                                     display-buffer-reuse-mode-window
                                     display-buffer-below-selected)
                                    (mode . (beads-detail-mode beads-detail-vui-mode))
                                    (window-height . 0.4)))))
      (when window
        (select-window window)))))

(defun beads-detail-show (issue)
  "Display ISSUE in preview buffer (for preview mode).
Uses a single reusable buffer in a regular split without focusing.
An existing preview window retains its size and position."
  (let ((buffer (get-buffer-create beads-detail--preview-buffer-name)))
    (beads-detail--populate-buffer buffer issue t)
    (or (get-buffer-window buffer (selected-frame))
        (display-buffer buffer '((display-buffer-pop-up-window display-buffer-below-selected)
                                 (inhibit-same-window . t)
                                 (dedicated . t)
                                 (window-width . 0.55)
                                 (window-height . 0.4))))))

(defun beads-detail--refresh-list-buffers ()
  "Refresh issue lists belonging to the current Beads workspace."
  (when-let ((root (locate-dominating-file default-directory ".beads")))
    (dolist (buf (buffer-list))
      (with-current-buffer buf
        (when (derived-mode-p 'beads-list-mode)
          (when-let ((list-root (locate-dominating-file default-directory ".beads")))
            (when (file-equal-p root list-root)
              (beads-list-refresh))))))))

(defun beads-detail-refresh ()
  "Re-fetch and redisplay current issue."
  (interactive)
  (unless beads-detail--current-issue-id
    (user-error "No issue to refresh"))
  (condition-case err
      (let ((issue (beads-client-show beads-detail--current-issue-id)))
        (beads-detail--populate-buffer
         (current-buffer) issue (equal (buffer-name) beads-detail--preview-buffer-name) t)
        (beads-detail--refresh-list-buffers)
        (message "Refreshed issue %s" beads-detail--current-issue-id))
    (beads-client-error
     (message "Failed to refresh issue: %s" (error-message-string err)))))

(defun beads-detail--require-issue ()
  "Return current issue or signal error."
  (unless beads-detail--current-issue
    (user-error "No issue in current buffer"))
  beads-detail--current-issue)

(defun beads-detail-goto-parent ()
  "Navigate to the parent issue of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (parent-id (beads-client-issue-parent issue)))
    (unless parent-id
      (user-error "This issue has no parent"))
    (condition-case err
        (let ((parent-issue (beads-client-show parent-id)))
          (beads-detail-open parent-issue))
      (beads-client-error
       (user-error "Failed to load parent issue: %s" (error-message-string err))))))

(defun beads-detail-view-children ()
  "View children of the current issue in a filtered list.
Filters the issue list to show only issues whose parent is this issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue)))
    (require 'beads-list)
    (beads-list)
    (setq-local beads-list--filter (beads-filter-by-parent id))
    (beads-list-refresh)
    (message "Showing children of %s" id)))

(defun beads-detail-add-comment ()
  "Add a comment to the current issue.
Uses CLI fallback since RPC does not support comment_add."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (text (read-string (format "Comment on %s: " id))))
    (when (string-empty-p text)
      (user-error "Comment text is required"))
    (let ((exit-code (beads-backend-cli-call-raw
                      (list "comments" "add" id text))))
      (if (zerop exit-code)
          (progn
            (message "Added comment to %s" id)
            (beads-detail-refresh))
        (user-error "Failed to add comment")))))

(defun beads-detail-edit-description ()
  "Edit the description of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (description (alist-get 'description issue)))
    (beads-edit-field-markdown id :description description)))

(defun beads-detail-edit-design ()
  "Edit the design notes of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (design (alist-get 'design issue)))
    (beads-edit-field-markdown id :design design)))

(defun beads-detail-edit-acceptance ()
  "Edit the acceptance criteria of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (acceptance (alist-get 'acceptance_criteria issue)))
    (beads-edit-field-markdown id :acceptance-criteria acceptance)))

(defun beads-detail-edit-notes ()
  "Edit the notes of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (notes (alist-get 'notes issue)))
    (beads-edit-field-markdown id :notes notes)))

(defun beads-detail-edit-title ()
  "Edit the title of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (title (alist-get 'title issue)))
    (when (beads-edit-field-minibuffer id :title title "Title: ")
      (beads-detail-refresh))))

(defun beads-detail-edit-status ()
  "Edit the status of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (status (alist-get 'status issue)))
    (when (beads-edit-field-completing
           id :status status "Status: "
           beads--issue-statuses)
      (beads-detail-refresh))))

(defun beads-detail-edit-priority ()
  "Edit the priority of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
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
                (beads-detail-refresh))
            (beads-client-error
             (message "Failed to update: %s" (error-message-string err)))))))))

(defun beads-detail-edit-type ()
  "Edit the type of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (type (alist-get 'issue_type issue)))
    (when (beads-edit-field-completing
           id :issue-type type "Type: "
           '("bug" "feature" "task" "epic" "chore" "gate" "convoy" "agent" "role"))
      (beads-detail-refresh))))

(defun beads-detail-edit-assignee ()
  "Edit the assignee of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (assignee (alist-get 'assignee issue)))
    (when (beads-edit-field-minibuffer id :assignee assignee "Assignee: ")
      (beads-detail-refresh))))

(defun beads-detail-edit-external-ref ()
  "Edit the external reference of the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (external-ref (alist-get 'external_ref issue)))
    (when (beads-edit-field-minibuffer id :external-ref external-ref "External ref: ")
      (beads-detail-refresh))))

(defun beads-detail-edit-label-add ()
  "Add a label to the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (labels (alist-get 'labels issue))
         (labels-str (if (and labels (> (length labels) 0))
                         (format " [current: %s]" (mapconcat #'identity (append labels nil) ", "))
                       ""))
         (label (read-string (format "Add label%s: " labels-str))))
    (when (and label (not (string-empty-p label)))
      (condition-case err
          (progn
            (beads-client-label-add id label)
            (message "Added label '%s' to %s" label id)
            (beads-detail-refresh))
        (beads-client-error
         (message "Failed to add label: %s" (error-message-string err)))))))

(defun beads-detail-edit-label-remove ()
  "Remove a label from the current issue."
  (interactive)
  (let* ((issue (beads-detail--require-issue))
         (id (alist-get 'id issue))
         (labels (alist-get 'labels issue))
         (labels-list (when labels (append labels nil))))
    (if (not labels-list)
        (message "Issue %s has no labels to remove" id)
      (let ((label (completing-read "Remove label: " labels-list nil t)))
        (when (and label (not (string-empty-p label)))
          (condition-case err
              (progn
                (beads-client-label-remove id label)
                (message "Removed label '%s' from %s" label id)
                (beads-detail-refresh))
            (beads-client-error
             (message "Failed to remove label: %s" (error-message-string err)))))))))

(defun beads-detail-edit-form ()
  "Open form editor for the current issue."
  (interactive)
  (let ((issue (beads-detail--require-issue)))
    (require 'beads-form)
    (beads-form-open issue)))

(defun beads-detail--render-vui (buffer issue &optional timeline)
  "Render ISSUE and optional TIMELINE in BUFFER using vui.el."
  (require 'beads-vui)
  (with-current-buffer buffer
    (unless (derived-mode-p 'beads-detail-vui-mode)
      (beads-detail-vui-mode)))
  (save-window-excursion
    (vui-mount (vui-component 'beads-vui-detail-view
                              :issue issue
                              :timeline timeline
                              :on-refresh #'beads-detail-refresh
                              :editable beads-detail-vui-editable)
               (buffer-name buffer))))

(defun beads-detail--render (issue)
  "Insert formatted ISSUE content into current buffer."
  (beads-detail--insert-header issue)
  (insert "\n")
  (beads-detail--insert-separator ?═)
  (insert "\n")
  (beads-detail--insert-metadata issue)
  (insert "\n")
  (beads-detail--insert-separator ?─)
  (insert "\n\n")

  (when-let ((description (alist-get 'description issue)))
    (unless (string-empty-p description)
      (beads-detail--insert-section "Description" description)))

  (when-let ((design (alist-get 'design issue)))
    (unless (string-empty-p design)
      (beads-detail--insert-section "Design Notes" design)))

  (when-let ((acceptance (alist-get 'acceptance_criteria issue)))
    (unless (string-empty-p acceptance)
      (beads-detail--insert-section "Acceptance Criteria" acceptance)))

  (when-let ((children (beads-client-issue-relations issue 'dependents t)))
    (insert (propertize "Subtasks:\n" 'face 'beads-detail-header-face))
    (dolist (child children)
      (beads-detail--insert-dep-link child))
    (insert "\n"))

  (when-let ((comments (alist-get 'comments issue)))
    (when (> (length comments) 0)
      (beads-detail--insert-comments comments))))

(defun beads-detail--insert-header (issue)
  "Insert ID and title for ISSUE."
  (let ((id (alist-get 'id issue))
        (title (alist-get 'title issue "")))
    (insert (propertize (format "[%s] " (beads--display-id id)) 'face 'beads-detail-id-face))
    (insert (propertize title 'face 'beads-detail-title-face))))

(defun beads-detail--insert-metadata (issue)
  "Insert status, priority, type, assignee, and labels for ISSUE."
  (let ((assignee (alist-get 'assignee issue))
        (created-by (alist-get 'created_by issue))
        (created (alist-get 'created_at issue))
        (updated (alist-get 'updated_at issue))
        (labels (alist-get 'labels issue))
        (parent-id (beads-client-issue-parent issue)))

    (beads-detail--insert-field "Status" (beads--format-status issue))
    (insert "     ")
    (beads-detail--insert-field "Priority" (beads--format-priority issue))
    (insert "     ")
    (beads-detail--insert-field "Type" (beads--format-type issue))
    (insert "\n")

    (when assignee
      (beads-detail--insert-field "Assignee" assignee)
      (insert "  "))
    (when created-by
      (beads-detail--insert-field "Created by" created-by)
      (insert "  "))
    (when created
      (beads-detail--insert-field "Created" (beads--format-created-date created)))
    (when updated
      (insert "  ")
      (beads-detail--insert-field "Updated" (beads--format-absolute-date updated)))
    (insert "\n")

    (when parent-id
      (beads-detail--insert-parent-link parent-id)
      (insert "\n"))

    (when (and labels (> (length labels) 0))
      (beads-detail--insert-field "Labels"
                                  (mapconcat #'identity (append labels nil) ", "))
      (insert "\n"))

    (beads-detail--insert-dependencies issue)
    (beads-detail--insert-dependents issue)))

(defun beads-detail--insert-field (label value)
  "Insert a LABEL: VALUE pair."
  (insert (propertize (concat label ": ") 'face 'beads-detail-label-face))
  (let ((start (point)))
    (insert (or value ""))
    (add-face-text-property start (point) 'beads-detail-value-face t)))

(defun beads-detail--insert-parent-link (parent-id)
  "Insert clickable parent link for PARENT-ID."
  (insert (propertize "Parent: " 'face 'beads-detail-label-face))
  (insert-text-button (beads--display-id parent-id)
                      'action (lambda (_) (beads-detail-goto-parent))
                      'follow-link t
                      'help-echo parent-id))

(defun beads-detail--insert-dep-link (dep)
  "Insert clickable link for dependency/dependent DEP."
  (let* ((id (alist-get 'id dep))
         (title (alist-get 'title dep ""))
         (status (alist-get 'status dep))
         (type (alist-get 'dependency_type dep)))
    (insert "  ")
    (insert-text-button (beads--display-id id)
                        'action (lambda (_button)
                                  (condition-case err
                                      (beads-detail-open (beads-client-show id))
                                    (beads-client-error
                                     (message "Failed to open %s: %s" id (error-message-string err)))))
                        'follow-link t
                        'help-echo (format "Click to view %s" id))
    (insert " ")
    (insert (truncate-string-to-width title 40 nil nil "…"))
    (when status
      (insert " [" (beads--status-text status) "]"))
    (when (and type (not (string= type "parent-child")))
      (insert (format " (%s)" type)))
    (insert "\n")))

(defun beads-detail--insert-dependencies (issue)
  "Insert dependencies section for ISSUE if any exist."
  (when-let ((deps (beads-client-issue-relations issue 'dependencies)))
    (when (> (length deps) 0)
      (insert (propertize "Depends on: " 'face 'beads-detail-label-face))
      (insert "\n")
      (seq-doseq (dep deps)
        (beads-detail--insert-dep-link dep)))))

(defun beads-detail--insert-dependents (issue)
  "Insert dependents section for ISSUE if any exist."
  (when-let ((deps (beads-client-issue-relations issue 'dependents)))
    (when (> (length deps) 0)
      (insert (propertize "Dependents: " 'face 'beads-detail-label-face))
      (insert "\n")
      (seq-doseq (dep deps)
        (beads-detail--insert-dep-link dep)))))

(defun beads-detail--fontify-markdown (text)
  "Fontify TEXT using the detail view's Markdown setting."
  (beads--fontify-markdown text beads-detail-render-markdown))

(defun beads-detail--insert-section (title content)
  "Insert a section with TITLE and CONTENT."
  (pcase beads-detail-section-style
    ('separator
     (beads-detail--insert-separator ?─)
     (insert "\n")
     (insert (propertize (concat title ":\n") 'face 'beads-detail-header-face))
     (insert "\n")
     (insert (beads-detail--fontify-markdown content))
     (insert "\n\n"))
    (_
     (insert (propertize (concat title ":") 'face 'beads-detail-header-face))
     (insert "\n\n")
     (insert "  " (replace-regexp-in-string
                    "\n" "\n  " (beads-detail--fontify-markdown content)))
     (insert "\n\n"))))

(defun beads-detail--insert-comments (comments)
  "Insert COMMENTS section.
COMMENTS is a vector/list of comment objects with id, author, text, created_at."
  (beads-detail--insert-separator ?─)
  (insert "\n")
  (insert (propertize (format "Comments (%d):\n" (length comments))
                      'face 'beads-detail-header-face))
  (insert "\n")
  (seq-doseq (comment comments)
    (let ((author (alist-get 'author comment "unknown"))
          (text (alist-get 'text comment ""))
          (created (alist-get 'created_at comment)))
      (insert (propertize (format "[%s] " author) 'face 'beads-detail-label-face))
      (when created
        (insert (propertize (beads--format-created-date created)
                            'face 'shadow)))
      (insert "\n")
      (insert (beads-detail--fontify-markdown text))
      (insert "\n\n"))))

(defun beads-detail--insert-separator (char)
  "Insert a separator line using CHAR."
  (insert (make-string 60 char)))

(defun beads-detail--section-positions ()
  "Return sorted list of section header positions.
Finds all positions where `beads-detail-header-face' is used."
  (let ((positions nil)
        (pos (point-min)))
    (while (< pos (point-max))
      (when (eq (get-text-property pos 'face) 'beads-detail-header-face)
        (push pos positions)
        (setq pos (next-single-property-change pos 'face nil (point-max))))
      (setq pos (or (next-single-property-change pos 'face nil (point-max))
                    (point-max))))
    (nreverse positions)))

(defun beads-detail-next-section ()
  "Move point to the next section header in the detail view."
  (interactive)
  (let* ((positions (beads-detail--section-positions))
         (next (seq-find (lambda (pos) (> pos (point))) positions)))
    (when next
      (goto-char next))))

(defun beads-detail-previous-section ()
  "Move point to the previous section header in the detail view."
  (interactive)
  (let* ((positions (reverse (beads-detail--section-positions)))
         (prev (seq-find (lambda (pos) (< pos (point))) positions)))
    (when prev
      (goto-char prev))))

(provide 'beads-detail)
;;; beads-detail.el ends here
