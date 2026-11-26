;;; beads-faces.el --- Shared faces and formatters for Beads -*- lexical-binding: t -*-

;; Copyright (C) 2025 Christian Tietze

;; Author: Christian Tietze
;; Keywords: tools, faces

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

;; Shared faces and formatting functions for displaying Beads issues
;; across different views (list, hierarchy, detail, etc.).

;;; Code:

(require 'seq)
(require 'subr-x)
(require 'time-date)

(declare-function markdown-mode "markdown-mode")

(defgroup beads-faces nil
  "Faces for Beads issue display."
  :group 'beads)

(defface beads-status-open
  '((t :inherit success))
  "Face for open status."
  :group 'beads-faces)

(defface beads-status-in-progress
  '((t :inherit warning))
  "Face for in_progress status."
  :group 'beads-faces)

(defface beads-status-closed
  '((t :inherit shadow))
  "Face for closed status."
  :group 'beads-faces)

(defface beads-status-blocked
  '((t :inherit error))
  "Face for blocked status."
  :group 'beads-faces)

(defface beads-status-deferred
  '((t :inherit font-lock-preprocessor-face))
  "Face for deferred status."
  :group 'beads-faces)

(defface beads-status-hooked
  '((t :inherit font-lock-constant-face))
  "Face for hooked status (hook-based work assignment)."
  :group 'beads-faces)

(defface beads-priority-p0
  '((t :inherit error :weight bold :inverse-video t))
  "Face for P0 priority.
Uses inverted error colors for maximum visibility."
  :group 'beads-faces)

(defface beads-priority-p1
  '((t :inherit error))
  "Face for P1 priority."
  :group 'beads-faces)

(defface beads-priority-p2
  '((t :inherit warning :weight normal))
  "Face for P2 priority."
  :group 'beads-faces)

(defface beads-priority-p3
  '((t :inherit font-lock-constant-face :weight normal))
  "Face for P3 priority."
  :group 'beads-faces)

(defface beads-priority-p4
  '((t :inherit shadow :weight normal))
  "Face for P4 priority."
  :group 'beads-faces)

(defface beads-issue-metadata
  '((t :inherit shadow))
  "Face for issue IDs and creation dates."
  :group 'beads-faces)

(defface beads-type-icon
  '((t :height 0.8))
  "Face for issue type emoji, sized to fit ordinary text rows."
  :group 'beads-faces)

(defface beads-type-gate
  '((t :inherit warning))
  "Face for gate type (checkpoint/approval gate)."
  :group 'beads-faces)

(defface beads-type-convoy
  '((t :inherit font-lock-type-face))
  "Face for convoy type (grouped work items)."
  :group 'beads-faces)

(defface beads-type-agent
  '((t :inherit font-lock-function-name-face))
  "Face for agent type (AI/automation tasks)."
  :group 'beads-faces)

(defface beads-type-role
  '((t :inherit font-lock-variable-name-face))
  "Face for role type (people/responsibility definitions)."
  :group 'beads-faces)

(defface beads-type-rig
  '((t :inherit font-lock-constant-face))
  "Face for rig type (Gas Town rig identity tracking)."
  :group 'beads-faces)

(defcustom beads-type-style 'icon
  "How to display issue types.
When `icon', use an emoji for known types when it can be displayed.
When `full', display full type names (bug, feature, task, epic, chore).
When `short', display 4-character abbreviations (bug, feat, task, epic, chor)."
  :type '(choice (const :tag "Icons" icon)
                 (const :tag "Full names" full)
                 (const :tag "Short (4-char)" short))
  :group 'beads-faces)

(defconst beads--type-icons
  '(("task" . "📋") ("bug" . "🐛") ("feature" . "✨") ("epic" . "🚀")
    ("chore" . "🧹") ("docs" . "📝") ("decision" . "⚖") ("question" . "❓")
    ("gate" . "🔒") ("convoy" . "📦") ("agent" . "🤖") ("role" . "👤") ("rig" . "⚙")))

(defcustom beads-id-style 'short
  "Display compact issue IDs or full IDs."
  :type '(choice (const short) (const full))
  :group 'beads-faces)

(defvar-local beads--display-id-index nil
  "Index of displayed issue suffixes, mapping collisions to t.")

(defun beads--id-suffix (id)
  "Return the suffix of ID, including any subtask numbers."
  (save-match-data
    (if (string-match "-\\([[:alnum:]]+\\(?:\\.[0-9]+\\)*\\)\\'" id)
        (match-string 1 id)
      id)))

(defun beads--index-display-ids (issues)
  "Index ISSUES so repeated suffixes can be displayed with their prefix."
  (setq beads--display-id-index (make-hash-table :test 'equal))
  (when (eq beads-id-style 'short)
    (seq-doseq (issue issues)
      (when-let* ((id (alist-get 'id issue))
                  (suffix (beads--id-suffix id)))
        (let ((previous (gethash suffix beads--display-id-index)))
          (puthash suffix (if (and previous (not (equal previous id))) t id)
                   beads--display-id-index))))))

(defun beads--display-id (id)
  "Format ID for display, with the full ID available on hover."
  (let* ((id (or id ""))
         (suffix (if (eq beads-id-style 'short) (beads--id-suffix id) id))
         (ambiguous (and beads--display-id-index
                         (eq t (gethash suffix beads--display-id-index)))))
    (propertize (if ambiguous id suffix) 'help-echo id 'face 'beads-issue-metadata)))

(defcustom beads-type-glyph nil
  "Whether to show glyphs for special issue types.
When non-nil, display a unicode glyph prefix for gate, convoy,
agent, role, and rig types:
  gate   → ■
  convoy → ▶
  agent  → ◉
  role   → ●
  rig    → ⚙"
  :type 'boolean
  :group 'beads-faces)

(defcustom beads-created-date-format 'relative
  "Display issue and comment creation dates as relative ages or absolute dates."
  :type '(choice (const relative) (const absolute))
  :group 'beads-faces)

(defconst beads--status-display
  '(("open" "open" beads-status-open)
    ("in_progress" "doing" beads-status-in-progress)
    ("blocked" "block" beads-status-blocked)
    ("deferred" "defer" beads-status-deferred)
    ("hooked" "hook" beads-status-hooked)
    ("closed" "close" beads-status-closed)))

(defconst beads--issue-statuses (mapcar #'car beads--status-display)
  "Canonical issue statuses offered by the status selectors.")

(defun beads--status-text (status)
  "Return the display label and face for STATUS."
  (if-let* ((entry (assoc status beads--status-display)))
      (propertize (cadr entry) 'face (nth 2 entry) 'help-echo status)
    (or status "")))

(defun beads--format-status (issue)
  "Format the status for ISSUE."
  (beads--status-text (alist-get 'status issue)))

(defun beads--priority-text (priority)
  "Return the display label and face for PRIORITY."
  (if (numberp priority)
      (propertize (format "P%d" priority)
                  'face (pcase priority
                          (0 'beads-priority-p0)
                          (1 'beads-priority-p1)
                          (2 'beads-priority-p2)
                          (3 'beads-priority-p3)
                          (4 'beads-priority-p4)))
    ""))

(defun beads--format-priority (issue)
  "Format priority for ISSUE as P0-P4 with face."
  (beads--priority-text (alist-get 'priority issue)))

(defun beads--status-options (statuses)
  "Return (value . label) options for STATUSES."
  (mapcar (lambda (status) (cons status (beads--status-text status))) statuses))

(defun beads--priority-options ()
  "Return the display labels for the supported priorities."
  (mapcar #'beads--priority-text '(0 1 2 3 4)))

(defun beads--read-status (prompt statuses &optional current)
  "Read a status from STATUSES using display labels and return its raw value."
  (let* ((options (beads--status-options statuses))
         (label (completing-read prompt (mapcar #'cdr options) nil t
                                 nil nil (cdr (assoc current options)))))
    (car (rassoc label options))))

(defun beads--format-absolute-date (timestamp)
  "Return the calendar date portion of TIMESTAMP."
  (if (stringp timestamp)
      (car (split-string timestamp "T"))
    (format "%s" timestamp)))

(defun beads--format-created-date (timestamp)
  "Format issue creation TIMESTAMP and retain its value for sorting."
  (if (not (stringp timestamp))
      ""
    (let* ((time (ignore-errors (float-time (date-to-time timestamp))))
           (text (if (and time (eq beads-created-date-format 'relative))
                     (let* ((delta (- (float-time) time))
                            (age (abs delta))
                            (unit (cond ((>= age 31536000) '(31536000 . "y"))
                                        ((>= age 604800) '(604800 . "w"))
                                        ((>= age 86400) '(86400 . "d"))
                                        ((>= age 3600) '(3600 . "h"))
                                        ((>= age 60) '(60 . "m")))))
                       (if unit
                           (format (if (< delta 0) "in %d%s" "%d%s ago")
                                   (floor age (car unit)) (cdr unit))
                         "just now"))
                   (beads--format-absolute-date timestamp))))
      (propertize text 'beads-created-time time 'face 'beads-issue-metadata))))

(defun beads--format-type (issue)
  "Format type for ISSUE based on `beads-type-style'.
Applies faces for special types (gate, convoy, agent, role, rig).
When `beads-type-glyph' is non-nil, prepends a unicode glyph."
  (let* ((type (or (alist-get 'issue_type issue) ""))
         (icon (and (eq beads-type-style 'icon) (cdr (assoc type beads--type-icons))))
         (icon (and icon (char-displayable-p (aref icon 0)) icon))
         (display-type (if (eq beads-type-style 'short)
                           (pcase type
                             ("feature" "feat")
                             ("chore" "chor")
                             ("convoy" "conv")
                             ("agent" "agnt")
                             (_ (or type "")))
                         (or type "")))
         (face (pcase type
                 ("gate" 'beads-type-gate)
                 ("convoy" 'beads-type-convoy)
                 ("agent" 'beads-type-agent)
                 ("role" 'beads-type-role)
                 ("rig" 'beads-type-rig)
                 (_ nil)))
         (glyph (when beads-type-glyph
                  (pcase type
                    ("gate" "■ ")
                    ("convoy" "▶ ")
                    ("agent" "◉ ")
                    ("role" "● ")
                    ("rig" "⚙ ")
                    (_ nil))))
         (result (or icon (concat glyph display-type))))
    (propertize result 'face (if icon 'beads-type-icon face)
                'help-echo type 'beads-issue-type type)))

(defun beads--fontify-markdown (text enabled)
  "Fontify TEXT with markdown-mode when ENABLED and available."
  (if (and enabled (fboundp 'markdown-mode) (stringp text) (not (string-empty-p text)))
      (with-temp-buffer
        (insert text)
        (delay-mode-hooks (markdown-mode))
        (font-lock-mode 1)
        (font-lock-ensure)
        (buffer-string))
    text))

(provide 'beads-faces)
;;; beads-faces.el ends here
