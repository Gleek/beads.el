;;; beads-hierarchy.el --- Dependency tree view for Beads -*- lexical-binding: t -*-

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

;; Tree view for visualizing issue dependencies using hierarchy.el.

;;; Code:

(require 'hierarchy)
(require 'subr-x)
(require 'wid-edit)
(require 'tree-widget)
(require 'beads-client)
(require 'beads-faces)

(declare-function beads-detail-open "beads-detail")
(declare-function evil-set-initial-state "evil-core")
(declare-function evil-make-overriding-map "evil-core")

(defgroup beads-hierarchy nil
  "Dependency tree display for Beads."
  :group 'beads)

(defvar-local beads-hierarchy--root-id nil
  "Root issue ID for a focused tree, or nil for the whole workspace.")

(defvar-local beads-hierarchy--refresh-process nil
  "Pending issue-list request for this hierarchy buffer.")

(defvar-local beads-hierarchy--refresh-token nil
  "Identity of the current refresh, used to ignore obsolete results.")

(defun beads-hierarchy--cancel-refresh ()
  "Cancel any pending hierarchy refresh."
  (setq beads-hierarchy--refresh-token nil)
  (beads-backend-cancel beads-hierarchy--refresh-process)
  (setq beads-hierarchy--refresh-process nil))

(defvar beads-hierarchy-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "q") #'quit-window)
    (define-key map (kbd "g") #'beads-hierarchy-refresh)
    (define-key map (kbd "RET") #'beads-hierarchy-goto-issue)
    (define-key map (kbd "SPC") #'beads-hierarchy-toggle-content)
    (define-key map (kbd "TAB") #'beads-hierarchy-next)
    (define-key map (kbd "<backtab>") #'beads-hierarchy-previous)
    map)
  "Keymap for beads-hierarchy-mode.")

(defun beads-hierarchy--collect-positions ()
  "Collect positions of all interactable elements in buffer.
Returns sorted list of positions for widgets and buttons."
  (let ((positions nil))
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (when (widget-at (point))
          (push (point) positions))
        (goto-char (next-single-char-property-change (point) 'button nil (point-max)))))
    (save-excursion
      (goto-char (point-min))
      (let ((button (next-button (point))))
        (while button
          (push (button-start button) positions)
          (setq button (next-button (button-end button))))))
    (sort (delete-dups positions) #'<)))

(defun beads-hierarchy-next ()
  "Move to next interactable element (widget or button)."
  (interactive)
  (let* ((positions (beads-hierarchy--collect-positions))
         (pos (point))
         (next (seq-find (lambda (p) (> p pos)) positions)))
    (if next
        (goto-char next)
      (when positions
        (goto-char (car positions))))))

(defun beads-hierarchy-previous ()
  "Move to previous interactable element (widget or button)."
  (interactive)
  (let* ((positions (beads-hierarchy--collect-positions))
         (pos (point))
         (prev (seq-find (lambda (p) (< p pos)) (reverse positions))))
    (if prev
        (goto-char prev)
      (when positions
        (goto-char (car (last positions)))))))

(define-derived-mode beads-hierarchy-mode special-mode "Beads-Deps"
  "Major mode for displaying issue dependency trees.

\\{beads-hierarchy-mode-map}"
  (setq-local truncate-lines t)
  (add-hook 'kill-buffer-hook #'beads-hierarchy--cancel-refresh nil t)
  (add-hook 'change-major-mode-hook #'beads-hierarchy--cancel-refresh nil t))

;; Configure evil-mode IF user has it loaded (does not enable evil)
(with-eval-after-load 'evil
  (evil-set-initial-state 'beads-hierarchy-mode 'normal)
  (evil-make-overriding-map beads-hierarchy-mode-map 'normal))

(define-widget 'beads-hierarchy-issue 'item
  "An issue row with foldable content."
  :format "%v"
  :value-create #'beads-hierarchy--insert-issue)

(defun beads-hierarchy--insert-issue (widget)
  "Insert the issue row and folded content for WIDGET."
  (let* ((issue (widget-get widget :issue))
         (start (point))
         (indent (widget-get widget :depth))
         (sections '((description . "Description") (design . "Design Notes")
                     (acceptance_criteria . "Acceptance Criteria") (notes . "Notes")))
         (content (seq-filter (lambda (section)
                                (when-let* ((value (alist-get (car section) issue)))
                                  (not (string-blank-p value))))
                              sections)))
    (beads-hierarchy--insert-label issue)
    (insert "\n")
    (when content
      (let ((body-start (point)))
        (dolist (section content)
          (insert (propertize (cdr section) 'face 'beads-detail-header-face)
                  "\n" (string-trim-right (alist-get (car section) issue)) "\n"))
        (let ((fold (make-overlay body-start (point) nil t)))
          (overlay-put fold 'evaporate t)
          (overlay-put fold 'invisible t)
          (overlay-put fold 'beads-content-prefix (make-string (+ 5 (* 3 indent)) ?\s))
          (put-text-property start body-start 'beads-content-fold fold))))
    (put-text-property start (point) 'beads-issue-id (alist-get 'id issue))))

(defun beads-hierarchy--insert-label (issue)
  "Insert ISSUE's label on a single line."
  (let* ((id (alist-get 'id issue))
         (title (replace-regexp-in-string "[\r\n]+" " " (alist-get 'title issue "")))
         (type-str (beads--format-type issue))
         (status-str (beads--format-status issue)))
    (unless (string-empty-p type-str)
      (insert " " type-str))
    (when-let* ((priority (alist-get 'priority issue)))
      (insert " " (beads--priority-text priority)))
    (insert " ")
    (insert-text-button (beads--display-id id)
                        'face 'beads-detail-id-face
                        'action #'beads-hierarchy--button-action
                        'beads-issue-id id
                        'help-echo id
                        'follow-link t)
    (insert " " title " [" status-str "]")
    (when-let* ((created (alist-get 'created_at issue)))
      (insert " " (beads--format-created-date created)))))

(defun beads-hierarchy--button-action (button)
  "Handle activation of issue BUTTON."
  (beads-hierarchy--open-issue (button-get button 'beads-issue-id)))

(defun beads-hierarchy-toggle-content ()
  "Show or hide the issue content beneath the current row."
  (interactive)
  (if-let* ((position (text-property-not-all (line-beginning-position)
                                             (line-end-position)
                                             'beads-content-fold nil))
            (fold (get-text-property position 'beads-content-fold)))
      (let* ((show (overlay-get fold 'invisible))
             (prefix (and show (overlay-get fold 'beads-content-prefix))))
        ;; Emacs can use a hidden line's prefix on the next visible row.
        (overlay-put fold 'line-prefix prefix)
        (overlay-put fold 'wrap-prefix prefix)
        (overlay-put fold 'invisible (not show)))
    (message "No expandable issue content on this row")))

(defun beads-hierarchy--build (issue-id issues)
  "Build ISSUE-ID's ancestor and descendant tree from ISSUES.
Visit each issue once, including when relationships contain cycles or
shared dependencies."
  (let ((all (make-hash-table :test 'equal))
        (parents (make-hash-table :test 'equal))
        (children (make-hash-table :test 'equal))
        (tree-parents (make-hash-table :test 'equal))
        (by-id (make-hash-table :test 'equal))
        (h (hierarchy-new)))
    (seq-doseq (issue issues)
      (let ((id (alist-get 'id issue)))
        (puthash id issue all)
        (dolist (parent
                 (delete-dups
                  (delq nil
                        (cons (beads-client-issue-parent issue)
                              (mapcar (lambda (dep)
                                        (or (alist-get 'depends_on_id dep)
                                            (alist-get 'id dep)))
                                      (append (alist-get 'dependencies issue) nil))))))
          (push parent (gethash id parents))
          (push id (gethash parent children)))))
    (unless (gethash issue-id all)
      (signal 'beads-client-error (list (format "Issue not found: %s" issue-id))))
    (puthash issue-id (gethash issue-id all) by-id)
    (cl-labels
        ((collect (links ancestors)
           (let ((pending (list issue-id)))
             (while pending
               (let ((id (pop pending)))
                 (dolist (next (gethash id links))
                   (when (and (gethash next all) (not (gethash next by-id)))
                     (puthash next (gethash next all) by-id)
                     (if ancestors
                         (unless (gethash id tree-parents)
                           (puthash id next tree-parents))
                       (puthash next id tree-parents))
                     (push next pending))))))))
      (collect parents t)
      (collect children nil))
    (maphash (lambda (_id issue)
               (hierarchy-add-tree
                h issue (lambda (item)
                          (gethash (gethash (alist-get 'id item) tree-parents) by-id))))
             by-id)
    h))

(defun beads-hierarchy--build-workspace (issues)
  "Group all ISSUES by their parent-child relationships."
  (let ((by-id (make-hash-table :test 'equal))
        (children (make-hash-table :test 'equal))
        (h (hierarchy-new))
        roots)
    (seq-doseq (issue issues)
      (puthash (alist-get 'id issue) issue by-id))
    (seq-doseq (issue issues)
      (let* ((relation (seq-find (lambda (dep)
                                   (equal (or (alist-get 'type dep)
                                              (alist-get 'dependency_type dep))
                                          "parent-child"))
                                 (alist-get 'dependencies issue)))
             (parent (or (beads-client-issue-parent issue)
                         (alist-get 'depends_on_id relation) (alist-get 'id relation))))
        (if (gethash parent by-id)
            (push issue (gethash parent children))
          (push issue roots))))
    (let ((childrenfn (lambda (issue)
                        (seq-remove (lambda (child) (hierarchy-has-item h child))
                                    (gethash (alist-get 'id issue) children)))))
      (hierarchy-add-trees h roots nil childrenfn)
      ;; Include components with cycles in their parent links as well.
      (hierarchy-add-trees h issues nil childrenfn))
    (hierarchy-sort h (lambda (a b) (string-version-lessp (alist-get 'id a) (alist-get 'id b))))
    h))

(defun beads-hierarchy--issue-id-at-point ()
  "Return the full issue ID for the current row."
  (when-let* ((position (text-property-not-all (line-beginning-position)
                                              (min (point-max) (1+ (line-end-position)))
                                              'beads-issue-id nil)))
    (get-text-property position 'beads-issue-id)))

(defun beads-hierarchy-goto-issue ()
  "Open detail view for issue at point."
  (interactive)
  (if-let* ((id (beads-hierarchy--issue-id-at-point)))
      (beads-hierarchy--open-issue id)
    (message "No issue at point")))

(defun beads-hierarchy--open-issue (id)
  "Open the full detail view for issue ID."
  (condition-case err
      (beads-detail-open (beads-client-show id))
    (beads-client-error
     (message "Failed to fetch issue: %s" (error-message-string err)))))

(defun beads-hierarchy--goto-issue (issue-id)
  "Move point to ISSUE-ID in the hierarchy buffer and return its position."
  (goto-char (point-min))
  (let ((button (next-button (point))))
    (while (and button
                (not (equal issue-id (button-get button 'beads-issue-id))))
      (setq button (next-button (button-end button))))
    (when button (goto-char (button-start button)))))

(defun beads-hierarchy-refresh ()
  "Refresh the hierarchy in the current buffer."
  (interactive)
  (unless (derived-mode-p 'beads-hierarchy-mode)
    (user-error "No hierarchy to refresh"))
  (beads-hierarchy--request))

(defun beads-hierarchy--request (&optional focus-id)
  "Fetch the issues asynchronously and render the current tree at FOCUS-ID."
  (beads-hierarchy--cancel-refresh)
  (let ((token (setq beads-hierarchy--refresh-token (list 'refresh)))
        (buffer (current-buffer)))
    (setq beads-hierarchy--refresh-process
          (beads-client-request-async
           "list" nil
           (lambda (issues err)
             (when (buffer-live-p buffer)
               (with-current-buffer buffer
                 (when (eq token beads-hierarchy--refresh-token)
                   (setq beads-hierarchy--refresh-process nil)
                   (if err
                       (message "Failed to fetch hierarchy: %s" (error-message-string err))
                     (condition-case err
                         (beads-hierarchy--render beads-hierarchy--root-id issues focus-id)
                       (beads-client-error
                        (message "%s" (error-message-string err)))))))))))))

;;;###autoload
(defun beads-hierarchy-show (&optional issue-id focus-id)
  "Display the workspace tree in the current window, with point at FOCUS-ID.
When ISSUE-ID is supplied, show its dependency tree instead."
  (interactive
   (list nil (cond
          ((and (boundp 'beads-detail--current-issue-id)
                beads-detail--current-issue-id)
           beads-detail--current-issue-id)
          ((and (derived-mode-p 'beads-list-mode)
                (tabulated-list-get-id))
           (tabulated-list-get-id)))))
  (let* ((directory default-directory)
         (workspace (abbreviate-file-name (expand-file-name directory)))
         (buffer (get-buffer-create
                  (if issue-id
                      (format "*Beads Deps: %s @ %s*" issue-id workspace)
                    (format "*Beads Tree: %s*" workspace)))))
    (with-current-buffer buffer
      (unless (derived-mode-p 'beads-hierarchy-mode)
        (beads-hierarchy-mode))
      (setq default-directory directory
            beads-hierarchy--root-id issue-id)
      (beads-hierarchy--request focus-id))
    (unless (eq buffer (window-buffer (selected-window)))
      (pop-to-buffer-same-window buffer))))

(defun beads-hierarchy--render (issue-id issues &optional focus-id)
  "Render ISSUES and move to FOCUS-ID, if supplied.
When ISSUE-ID is non-nil, render its dependency tree."
  (let* ((saved-id (beads-hierarchy--issue-id-at-point))
         (window (get-buffer-window (current-buffer) t))
         (top-id (when (and window (not focus-id))
                   (save-excursion
                     (goto-char (window-start window))
                     (beads-hierarchy--issue-id-at-point))))
         (h (if issue-id (beads-hierarchy--build issue-id issues)
              (beads-hierarchy--build-workspace issues)))
         (inhibit-read-only t))
    (beads--index-display-ids issues)
    (erase-buffer)
    (dolist (root (hierarchy-roots h))
      (widget-create
       (hierarchy-map-tree
        (lambda (issue indent children)
          (widget-convert 'tree-widget
                          :node `(beads-hierarchy-issue :issue ,issue :depth ,indent)
                          :open t :args children))
        h root)))
    (widget-setup)
    (or (and focus-id (beads-hierarchy--goto-issue focus-id))
        (and saved-id (beads-hierarchy--goto-issue saved-id))
        (and issue-id (beads-hierarchy--goto-issue issue-id))
        (goto-char (point-min)))
    (when top-id
      (save-excursion
        (when (beads-hierarchy--goto-issue top-id)
          (set-window-start window (line-beginning-position)))))))

(provide 'beads-hierarchy)
;;; beads-hierarchy.el ends here
