;;; beads.el --- Emacs client for Beads issue tracker -*- lexical-binding: t -*-

;; Copyright (C) 2025 Christian Tietze

;; Author: Christian Tietze
;; Version: 0.1.0
;; Package-Requires: ((emacs "28.1") (transient "0.4.0") (vui "0.1.0"))
;; Keywords: tools, project, ui, widget
;; URL: https://codeberg.org/ctietze/beads.el

;; This file is NOT part of GNU Emacs.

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

;; beads.el provides an Emacs interface to the Beads issue tracking system.
;; Beads is a Git-backed, AI-native issue tracker that stores data in `.beads/`
;; and communicates through CLI JSON commands by default.
;;
;; Usage:
;;   M-x beads  - Open the Beads issue list
;;
;; The CLI discovers the workspace from `default-directory` and environment
;; variables, including Dolt-backed workspaces without a SQLite database.
;; Multiple CLI backends are supported
;; (bd, br) and auto-detected per project; see `beads-cli-program'.
;;
;; You can use beads.el on multiple projects at the same time.
;;
;; Make sure to try:
;;
;; - Transient menu to discover all user-facing functions, including
;;   the various ways to edit parts of an issue, or the whole issue
;;   at once in a form.
;; - Preview mode, where you can 'peek' at issue details as you move
;;   point in the list.

;;; Code:

(require 'vui)
(require 'url-util)
(require 'thingatpt)

(defvar org-protocol-protocol-alist)
(declare-function org-protocol-parse-parameters "org-protocol")

(defgroup beads nil
  "Beads issue tracker."
  :group 'tools
  :prefix "beads-")

(defcustom beads-verbose t
  "When non-nil, show helpful hints about keybindings in the minibuffer.
Hints are shown when entering beads modes to help with discoverability."
  :type 'boolean
  :group 'beads)

(defvar beads-hints-alist
  '((beads-list-mode
     . "? menu | RET open | y copy link | e <key> edit | f <key> filter | E form | P preview | q quit")
    (beads-list-mode-preview
     . "↑↓ browse | RET open | e/E edit | P/q exit preview | ? menu")
    (beads-detail-mode
     . "? menu | y copy link | e <key> edit | E form | g refresh | q quit")
    (beads-form-mode
     . "TAB next | C-c C-c save | C-c C-k cancel"))
  "Alist of mode symbols to hint strings.")

;;;###autoload
(defun beads-show-hint ()
  "Show hint for current major mode if `beads-verbose' is enabled."
  (when beads-verbose
    (let* ((mode-key (if (and (eq major-mode 'beads-list-mode)
                              (bound-and-true-p beads-preview-mode))
                         'beads-list-mode-preview
                       major-mode))
           (hint (alist-get mode-key beads-hints-alist)))
      (when hint
        (run-at-time 0.1 nil (lambda (h) (message h)) hint)))))

(require 'beads-client)
(require 'beads-list)
(require 'beads-detail)
(require 'beads-transient)
(require 'beads-autoupdate)
(require 'beads-project)

(autoload 'beads-hierarchy-show "beads-hierarchy" "Display the workspace hierarchy." t)

;;;###autoload
(defun beads ()
  "Open the Beads issue tracker."
  (interactive)
  (beads-list))

(defconst beads-link--prefix "org-protocol://beads?")
(defconst beads-link--id-regexp "\\`[A-Za-z0-9][A-Za-z0-9_.-]*\\'")

(defun beads-link--valid-id-p (id)
  (and (stringp id) (string-match-p beads-link--id-regexp id)))

;;;###autoload
(defun beads-copy-link ()
  "Copy a URL for the issue at point in the Beads list or detail."
  (interactive)
  (let* ((id (or beads-detail--current-issue-id
                 (and (derived-mode-p 'beads-list-mode)
                      (tabulated-list-get-id))))
         (project (unless (file-remote-p default-directory) (project-current)))
         (root (and project (expand-file-name (project-root project))))
         (workspace (and root (locate-dominating-file
                               default-directory #'beads-project--workspace-p))))
    (unless (beads-link--valid-id-p id)
      (user-error "No linkable Beads issue at point"))
    (unless (and workspace
                 (file-equal-p root workspace)
                 (not (getenv "BEADS_DIR")))
      (user-error "Cannot link an issue outside the current project's Beads workspace"))
    (project-remember-project project)
    (kill-new (concat beads-link--prefix "id=" id
                      "&project=" (url-hexify-string root)))
    (message "Copied Beads link for %s" id)))

;;;###autoload
(defun beads-open-link (url)
  "Open the Beads issue named by URL, regardless of the current buffer."
  (interactive
   (let ((at-point (thing-at-point-url-at-point)))
     (list (read-string "Beads URL: " nil nil
                        (if (and at-point (string-prefix-p beads-link--prefix at-point))
                            at-point
                          (and kill-ring (current-kill 0 t)))))))
  (unless (and (string-prefix-p beads-link--prefix url)
               (string-match-p
                "\\`id=[A-Za-z0-9_.-]+&project=\\(?:[A-Za-z0-9_.~/-]\\|%[[:xdigit:]][[:xdigit:]]\\)+\\'"
                (substring url (length beads-link--prefix))))
    (user-error "Malformed Beads URL"))
  (require 'org-protocol)
  (beads-link--follow
   (org-protocol-parse-parameters
    (substring url (length beads-link--prefix)) t)))

;;;###autoload
(defun beads-link--follow (parameters)
  "Open the exact issue named by Org Protocol PARAMETERS."
  (pcase parameters
    (`(:id ,id :project ,path)
     (unless (and (beads-link--valid-id-p id) (stringp path))
       (user-error "Malformed Beads URL"))
     ;; Match the decoded path against trusted roots before using it for I/O.
     (let ((root (seq-find
                  (lambda (known)
                    (and (not (file-remote-p known))
                         (equal path (expand-file-name known))))
                  (project-known-project-roots))))
       (unless (and root (beads-project--workspace-p root))
         (user-error "Beads link points outside known local Beads projects"))
       (let* ((default-directory (file-name-as-directory (expand-file-name root)))
              (process-environment (copy-sequence process-environment)))
         (setenv "BEADS_DIR" nil)
         (let ((issue (beads-backend-cli-execute "show" `((id . ,id)))))
           (unless (equal id (alist-get 'id issue))
             (user-error "Beads issue %s was not found by exact ID" id))
           (beads-detail-open issue)))))
    (_ (user-error "Malformed Beads URL")))
  nil)

;;;###autoload
(with-eval-after-load 'org-protocol
  (add-to-list 'org-protocol-protocol-alist
               '("Beads" :protocol "beads" :function beads-link--follow)))

(provide 'beads)
;;; beads.el ends here
