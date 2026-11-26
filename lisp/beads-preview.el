;;; beads-preview.el --- Quicklook preview mode for Beads -*- lexical-binding: t -*-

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

;; Live preview mode for browsing issues with automatic detail display.

;;; Code:

(require 'beads-detail)
(require 'beads-client)

(declare-function beads-list--get-issue-at-point "beads-list")

(defgroup beads-preview nil
  "Automatic issue preview for Beads."
  :group 'beads)

(defcustom beads-preview-delay 0.1
  "Idle delay before fetching details missing from the immediate preview."
  :type 'number
  :group 'beads-preview)

(defvar-local beads-preview--timer nil
  "Idle timer for fetching missing details.")

(defvar-local beads-preview--process nil
  "Process fetching missing details for the current preview.")

(defvar-local beads-preview--source nil
  "List buffer that owns this preview pane.")

(defvar-local beads-preview--row nil
  "Cached list row used to render the preview.")

(define-minor-mode beads-preview-mode
  "Enable automatic issue preview as cursor moves in issue list."
  :lighter " Preview"
  :group 'beads-preview
  (if beads-preview-mode
      (progn
        (add-hook 'post-command-hook #'beads-preview-trigger nil t)
        (add-hook 'kill-buffer-hook #'beads-preview--cleanup nil t)
        (add-hook 'change-major-mode-hook #'beads-preview--cleanup nil t)
        (beads-preview-trigger))
    (beads-preview--cleanup)
    (remove-hook 'post-command-hook #'beads-preview-trigger t)
    (remove-hook 'kill-buffer-hook #'beads-preview--cleanup t)
    (remove-hook 'change-major-mode-hook #'beads-preview--cleanup t)))

(defun beads-preview-trigger ()
  "Update the preview from the issue at point when preview mode is active."
  (when (and beads-preview-mode (derived-mode-p 'beads-list-mode))
    (when-let* ((issue (beads-list--get-issue-at-point)))
      (beads-preview--display-issue issue))))

(defun beads-preview--cancel-fetch ()
  "Cancel pending detail work for this list."
  (when beads-preview--timer
    (cancel-timer beads-preview--timer))
  (beads-backend-cancel beads-preview--process)
  (setq beads-preview--timer nil
        beads-preview--process nil))

(defun beads-preview--display-issue (issue)
  "Display cached ISSUE and schedule any missing details."
  (let ((source (current-buffer))
        (preview (get-buffer beads-detail--preview-buffer-name))
        (directory default-directory))
    (unless (and preview (get-buffer-window preview (selected-frame))
                 (eq source (buffer-local-value 'beads-preview--source preview))
                 (eq issue (buffer-local-value 'beads-preview--row preview))
                 (equal directory (buffer-local-value 'default-directory preview)))
      (beads-preview--cancel-fetch)
      (let* ((dependencies (alist-get 'dependencies issue))
             ;; Modern bd list returns edges here. Detail links need issues.
             (links (seq-filter (lambda (dep) (alist-get 'id dep)) dependencies))
             (missing-comments (> (alist-get 'comment_count issue 0)
                                  (length (alist-get 'comments issue))))
             (snapshot (if (= (length dependencies) (length links))
                           issue
                         (cons (cons 'dependencies links)
                               (assq-delete-all 'dependencies (copy-sequence issue))))))
        (beads-detail-show snapshot)
        (setq preview (get-buffer beads-detail--preview-buffer-name))
        (with-current-buffer preview
          (setq beads-preview--source source
                beads-preview--row issue))
        (when (or (not (eq snapshot issue))
                  (> (alist-get 'dependency_count issue 0) (length links))
                  (> (alist-get 'dependent_count issue 0) (length (alist-get 'dependents issue)))
                  missing-comments)
          (setq beads-preview--timer
                (run-with-idle-timer beads-preview-delay nil
                                     #'beads-preview--fetch-details
                                     source preview directory snapshot missing-comments)))))))

(defun beads-preview--showing-snapshot-p (preview snapshot)
  "Return non-nil if PREVIEW still displays SNAPSHOT from this list."
  (and (buffer-live-p preview)
       (get-buffer-window preview t)
       (eq (current-buffer) (buffer-local-value 'beads-preview--source preview))
       (eq snapshot (buffer-local-value 'beads-detail--current-issue preview))))

(defun beads-preview--fetch-details (source preview directory snapshot comments)
  "Fetch missing details for SNAPSHOT, including COMMENTS when requested.
Only update PREVIEW while SOURCE still owns that snapshot in DIRECTORY."
  (when (buffer-live-p source)
    (with-current-buffer source
      (setq beads-preview--timer nil)
      (when (and (equal directory default-directory)
                 (beads-preview--showing-snapshot-p preview snapshot))
        (setq beads-preview--process
              (beads-client-request-async
               "show" `((id . ,(alist-get 'id snapshot)) (include_comments . ,comments))
               (lambda (result _err)
                 (when (buffer-live-p source)
                   (with-current-buffer source
                     (setq beads-preview--process nil)
                     (when (and result (equal directory default-directory)
                                (beads-preview--showing-snapshot-p preview snapshot))
                       (beads-detail--populate-buffer preview result)))))))))))

(defun beads-preview--cleanup ()
  "Full cleanup when preview mode is disabled."
  (beads-preview--cancel-fetch)
  (when-let* ((buffer (get-buffer beads-detail--preview-buffer-name))
              ((eq (current-buffer) (buffer-local-value 'beads-preview--source buffer))))
    (if-let* ((window (get-buffer-window buffer t)))
        (quit-window t window)
      (kill-buffer buffer))))

(provide 'beads-preview)
;;; beads-preview.el ends here
