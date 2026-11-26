;;; beads-list-test.el --- Tests for beads-list.el -*- lexical-binding: t; -*-

;;; Commentary:
;; Tests for the Beads issue list mode.
;;
;; Test categories:
;; 1. Formatter tests - test formatters without daemon
;; 2. Entry conversion tests - test issue to tabulated-list conversion (mocked)
;; 3. Mode tests - test mode setup and keybindings
;; 4. Integration tests - test with actual daemon (tagged :integration)
;;
;; Note on test isolation:
;; Integration tests connect to the actual beads daemon in this repo.
;; Tests are read-only and do not modify data.

;;; Code:

(require 'ert)
(require 'beads-list)

(defvar beads-autoupdate-enable)
(defvar beads-verbose)

(ert-deftest beads-list-test-preserves-mode-line ()
  "Statistics and table updates preserve the user's mode line."
  (let ((beads-list-show-header-stats t))
    (with-temp-buffer
      (beads-list-mode)
      (setq-local mode-line-format '("Custom mode line"))
      (beads-list--update-header-line '((total_issues . 42)))
      (beads-list--render nil nil t)
      (should (equal mode-line-format '("Custom mode line")))
      (should (string-match-p "42 total" header-line-format))
      (should (tabulated-list-header-overlay-p))
      (should (string-match-p "ID" (buffer-substring (point-min) (line-end-position))))
      (let ((beads-list-show-header-stats nil))
        (beads-list--update-header-line '((total_issues . 42)))
        (should-not header-line-format))
      (beads-list--update-header-line)
      (should-not header-line-format)
      (should (equal mode-line-format '("Custom mode line"))))))

(ert-deftest beads-list-test-project-cache-isolation ()
  "Refreshing another project preserves row lookup and local re-rendering."
  (let ((a (generate-new-buffer " *beads-cache-a*"))
        (b (generate-new-buffer " *beads-cache-b*"))
        (beads-autoupdate-enable nil) (beads-verbose nil))
    (unwind-protect
        (progn
          (with-current-buffer a
            (beads-list-mode)
            (beads-list--render
             '(((id . "a-1") (title . "A") (status . "open")
                (priority . 2) (issue_type . "task"))) nil t))
          (with-current-buffer b
            (beads-list-mode)
            (beads-list--render
             '(((id . "b-1") (title . "B") (status . "closed")
                (priority . 1) (issue_type . "bug"))) nil t))
          (with-current-buffer a
            (beads-list-goto-id "a-1")
            (should (equal "a-1" (alist-get 'id (beads-list--get-issue-at-point))))
            (beads-list--render beads-list--issues nil t)
            (should (equal '("a-1") (mapcar #'car tabulated-list-entries))))
          (with-current-buffer b
            (should (equal '("b-1") (mapcar #'car tabulated-list-entries)))))
      (kill-buffer a)
      (kill-buffer b))))

;;; Formatter tests (no daemon needed)

(ert-deftest beads-list-test-format-id ()
  "Keep subtask suffixes and full IDs for display collisions and actions."
  (with-temp-buffer
    (let* ((issue '((id . "chat-v2-backend-8uh.2")))
           (row (car (beads-list-entries (list issue))))
           (label (beads-list--format-id issue)))
      (should (equal label "8uh.2"))
      (should (equal (get-text-property 0 'help-echo label) "chat-v2-backend-8uh.2"))
      (should (equal (car row) "chat-v2-backend-8uh.2"))
      (beads--index-display-ids (list issue '((id . "another-8uh.2"))))
      (should (equal (beads-list--format-id issue) "chat-v2-backend-8uh.2")))))

(ert-deftest beads-list-test-format-status-open ()
  "Test that beads--format-status formats open status correctly."
  (let ((issue '((status . "open"))))
    (let ((result (beads--format-status issue)))
      (should (equal result "open"))
      (should (eq (get-text-property 0 'face result) 'beads-status-open)))))

(ert-deftest beads-list-test-format-status-in-progress ()
  "Test that beads--format-status formats in_progress status with face."
  (let ((issue '((status . "in_progress"))))
    (let ((result (beads--format-status issue)))
      (should (equal result "doing"))
      (should (eq (get-text-property 0 'face result) 'beads-status-in-progress)))))

(ert-deftest beads-list-test-format-status-closed ()
  "Test that beads--format-status formats closed status with face."
  (let ((issue '((status . "closed"))))
    (let ((result (beads--format-status issue)))
      (should (equal result "close"))
      (should (eq (get-text-property 0 'face result) 'beads-status-closed)))))

(ert-deftest beads-list-test-format-status-blocked ()
  "Test that beads--format-status formats blocked status with face."
  (let ((issue '((status . "blocked"))))
    (let ((result (beads--format-status issue)))
      (should (equal result "block"))
      (should (eq (get-text-property 0 'face result) 'beads-status-blocked)))))

(ert-deftest beads-list-test-format-status-hooked ()
  "Test that beads--format-status formats hooked status with face."
  (let ((issue '((status . "hooked"))))
    (let ((result (beads--format-status issue)))
      (should (equal result "hook"))
      (should (eq (get-text-property 0 'face result) 'beads-status-hooked)))))

(ert-deftest beads-list-test-format-status-deferred ()
  "Display a compact label and keep the canonical value in status choices."
  (let ((result (beads--format-status '((status . "deferred")))))
    (should (equal result "defer"))
    (should (eq (get-text-property 0 'face result) 'beads-status-deferred))
    (should (equal (get-text-property 0 'help-echo result) "deferred"))
    (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "defer")))
      (should (equal (beads--read-status "Status: " beads--issue-statuses) "deferred")))))

(ert-deftest beads-list-test-format-priority-p0 ()
  "Test that beads--format-priority formats P0 with bold red face."
  (let ((issue '((priority . 0))))
    (let ((result (beads--format-priority issue)))
      (should (equal result "P0"))
      (should (eq (get-text-property 0 'face result) 'beads-priority-p0)))))

(ert-deftest beads-list-test-format-priority-p1 ()
  "Test that beads--format-priority formats P1 with orange face."
  (let ((issue '((priority . 1))))
    (let ((result (beads--format-priority issue)))
      (should (equal result "P1"))
      (should (eq (get-text-property 0 'face result) 'beads-priority-p1)))))

(ert-deftest beads-list-test-format-priority-p2 ()
  "Test that beads--format-priority formats P2 with its priority face."
  (let ((issue '((priority . 2))))
    (let ((result (beads--format-priority issue)))
      (should (equal result "P2"))
      (should (eq (get-text-property 0 'face result) 'beads-priority-p2)))))

(ert-deftest beads-list-test-format-priority-p3 ()
  "Test that beads--format-priority formats P3 correctly."
  (let ((issue '((priority . 3))))
    (should (equal (beads--format-priority issue) "P3"))))

(ert-deftest beads-list-test-format-priority-p4 ()
  "Test that beads--format-priority formats P4 correctly."
  (let ((issue '((priority . 4))))
    (should (equal (beads--format-priority issue) "P4"))))

(ert-deftest beads-list-test-format-type-full-style ()
  "Test that beads--format-type returns full type names when style is full."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (equal (beads--format-type '((issue_type . "bug"))) "bug"))
    (should (equal (beads--format-type '((issue_type . "feature"))) "feature"))
    (should (equal (beads--format-type '((issue_type . "task"))) "task"))
    (should (equal (beads--format-type '((issue_type . "epic"))) "epic"))
    (should (equal (beads--format-type '((issue_type . "chore"))) "chore"))
    (should (equal (beads--format-type '((issue_type . "gate"))) "gate"))
    (should (equal (beads--format-type '((issue_type . "convoy"))) "convoy"))
    (should (equal (beads--format-type '((issue_type . "rig"))) "rig"))
    (should (equal (beads--format-type '((issue_type . "agent"))) "agent"))
    (should (equal (beads--format-type '((issue_type . "role"))) "role"))))

(ert-deftest beads-list-test-format-type-short-style ()
  "Test that beads--format-type abbreviates types when style is short."
  (let ((beads-type-style 'short)
        (beads-type-glyph nil))
    (should (equal (beads--format-type '((issue_type . "bug"))) "bug"))
    (should (equal (beads--format-type '((issue_type . "feature"))) "feat"))
    (should (equal (beads--format-type '((issue_type . "task"))) "task"))
    (should (equal (beads--format-type '((issue_type . "epic"))) "epic"))
    (should (equal (beads--format-type '((issue_type . "chore"))) "chor"))
    (should (equal (beads--format-type '((issue_type . "gate"))) "gate"))
    (should (equal (beads--format-type '((issue_type . "convoy"))) "conv"))
    (should (equal (beads--format-type '((issue_type . "rig"))) "rig"))
    (should (equal (beads--format-type '((issue_type . "agent"))) "agnt"))
    (should (equal (beads--format-type '((issue_type . "role"))) "role"))))

(ert-deftest beads-list-test-format-type-special-faces ()
  "Test that special types get appropriate faces."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (eq (get-text-property 0 'face (beads--format-type '((issue_type . "gate"))))
                'beads-type-gate))
    (should (eq (get-text-property 0 'face (beads--format-type '((issue_type . "convoy"))))
                'beads-type-convoy))
    (should (eq (get-text-property 0 'face (beads--format-type '((issue_type . "agent"))))
                'beads-type-agent))
    (should (eq (get-text-property 0 'face (beads--format-type '((issue_type . "role"))))
                'beads-type-role))
    (should (eq (get-text-property 0 'face (beads--format-type '((issue_type . "rig"))))
                'beads-type-rig))))

(ert-deftest beads-list-test-format-type-regular-no-face ()
  "Test that regular types have no special face."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (null (get-text-property 0 'face (beads--format-type '((issue_type . "bug"))))))
    (should (null (get-text-property 0 'face (beads--format-type '((issue_type . "feature"))))))
    (should (null (get-text-property 0 'face (beads--format-type '((issue_type . "task"))))))))

(ert-deftest beads-list-test-format-type-glyphs ()
  "Test that glyphs are prepended when beads-type-glyph is non-nil."
  (let ((beads-type-style 'full)
        (beads-type-glyph t))
    (should (string-prefix-p "■ " (beads--format-type '((issue_type . "gate")))))
    (should (string-prefix-p "▶ " (beads--format-type '((issue_type . "convoy")))))
    (should (string-prefix-p "◉ " (beads--format-type '((issue_type . "agent")))))
    (should (string-prefix-p "● " (beads--format-type '((issue_type . "role")))))
    (should (string-prefix-p "⚙ " (beads--format-type '((issue_type . "rig")))))))

(ert-deftest beads-list-test-format-type-no-glyph-regular ()
  "Test that regular types have no glyph even when glyphs enabled."
  (let ((beads-type-style 'full)
        (beads-type-glyph t))
    (should (equal (beads--format-type '((issue_type . "bug"))) "bug"))
    (should (equal (beads--format-type '((issue_type . "task"))) "task"))))

(ert-deftest beads-list-test-format-type-glyph-with-short ()
  "Test that glyphs work with short style."
  (let ((beads-type-style 'short)
        (beads-type-glyph t))
    (should (equal (beads--format-type '((issue_type . "convoy"))) "▶ conv"))
    (should (equal (beads--format-type '((issue_type . "agent"))) "◉ agnt"))))

(ert-deftest beads-list-test-format-type-unknown ()
  "Test that beads--format-type returns unknown types unchanged."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (equal (beads--format-type '((issue_type . "unknown"))) "unknown"))))

(ert-deftest beads-list-test-format-title-short ()
  "Test that beads-list--format-title returns short titles unchanged."
  (let ((issue '((title . "Short title"))))
    (should (equal (beads-list--format-title issue) "Short title"))))

(ert-deftest beads-list-test-format-title-long ()
  "Keep long titles available to windows of any width."
  (let ((title (make-string 100 ?x)))
    (should (equal (beads-list--format-title `((title . ,(concat title "\nend"))))
                   (concat title " end")))))

(ert-deftest beads-list-test-format-title-exactly-50 ()
  "Test that beads-list--format-title does not truncate 50-char titles."
  (let ((issue '((title . "12345678901234567890123456789012345678901234567890"))))
    (should (equal (beads-list--format-title issue)
                   "12345678901234567890123456789012345678901234567890"))))

(ert-deftest beads-list-test-format-title-missing ()
  "Test that beads-list--format-title handles missing title gracefully."
  (let ((issue '((id . "bd-test"))))
    (should (equal (beads-list--format-title issue) ""))))

;;; Entry conversion tests (mocked)

(ert-deftest beads-list-test-entries-single-issue ()
  "Test that beads-list-entries converts a single issue correctly."
  (let ((issues '(((id . "bd-a1b2")
                   (title . "Test issue")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")))))
    (let ((entries (beads-list-entries issues)))
      (should (= (length entries) 1))
      (let ((entry (car entries)))
        (should (equal (car entry) "bd-a1b2"))
        (should (vectorp (cadr entry)))
        (should (= (length (cadr entry)) 7))))))

(ert-deftest beads-list-test-entries-multiple-issues ()
  "Test that beads-list-entries converts multiple issues correctly."
  (let ((issues '(((id . "bd-a1b2")
                   (title . "First issue")
                   (status . "open")
                   (priority . 1)
                   (issue_type . "bug"))
                  ((id . "bd-c3d4")
                   (title . "Second issue")
                   (status . "in_progress")
                   (priority . 0)
                   (issue_type . "feature")))))
    (let ((entries (beads-list-entries issues)))
      (should (= (length entries) 2))
      (should (equal (car (nth 0 entries)) "bd-a1b2"))
      (should (equal (car (nth 1 entries)) "bd-c3d4")))))

(ert-deftest beads-list-test-entries-empty ()
  "Test that beads-list-entries handles empty issue list."
  (let ((issues '()))
    (should (equal (beads-list-entries issues) '()))))

(ert-deftest beads-list-test-entries-column-order ()
  "Test that beads-list-entries produces columns in correct order."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil)
        (issues '(((id . "bd-test")
                   (title . "Test")
                   (status . "closed")
                   (priority . 0)
                   (issue_type . "feature")))))
    (let* ((entries (beads-list-entries issues))
           (entry (car entries))
           (columns (cadr entry)))
      (should (equal columns [" " "feature" "P0" "close" "test" "Test" ""])))))

(ert-deftest beads-list-test-format-type-icon ()
  "Known type icons expose the type name and fall back to text."
  (let ((beads-type-style 'icon) (issue '((issue_type . "task"))))
    (cl-letf (((symbol-function 'char-displayable-p) (lambda (_) t)))
      (let ((label (beads--format-type issue)))
        (should (equal label "📋"))
        (should (equal (get-text-property 0 'help-echo label) "task"))))
    (cl-letf (((symbol-function 'char-displayable-p) (lambda (_) nil)))
      (should (equal (beads--format-type issue) "task")))))

(ert-deftest beads-list-test-entries-preserves-faces ()
  "Test that beads-list-entries preserves text properties from formatters."
  (let ((issues '(((id . "bd-test")
                   (title . "Test")
                   (status . "in_progress")
                   (priority . 0)
                   (issue_type . "task")))))
    (let* ((entries (beads-list-entries issues))
           (columns (cadr (car entries)))
           (status-col (aref columns 3))
           (priority-col (aref columns 2)))
      (should (eq (get-text-property 0 'face status-col) 'beads-status-in-progress))
      (should (eq (get-text-property 0 'face priority-col) 'beads-priority-p0)))))

;;; Mode tests (no daemon)

(ert-deftest beads-list-test-mode-derived-from-tabulated-list ()
  "Test that beads-list-mode is derived from tabulated-list-mode."
  (with-temp-buffer
    (beads-list-mode)
    (should (derived-mode-p 'tabulated-list-mode))
    (should (derived-mode-p 'beads-list-mode))))

(ert-deftest beads-list-test-mode-sets-format ()
  "Default format includes the mark column and creation date."
  (with-temp-buffer
    (beads-list-mode)
    (should (vectorp tabulated-list-format))
    (should (equal (mapcar #'car (append tabulated-list-format nil))
                   '(" " "Ty" "Pri" "Stat" "ID" "Title" "Date")))))

(ert-deftest beads-list-test-resize-title-uses-cached-rows ()
  "Resize the title while respecting long status labels and preserving point."
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (let ((width 72)
            (beads-type-style 'icon)
            (issue `((id . "bd-long") (status . "reviewing") (priority . 2)
                     (title . ,(make-string 150 ?x)))))
        (cl-letf (((symbol-function 'window-body-width) (lambda (&rest _) width))
                  ((symbol-function 'beads-list-refresh)
                   (lambda (&rest _) (ert-fail "Resizing must use cached rows"))))
          (beads-list-mode)
          (beads-list--render (list issue) nil t)
          (should (= 2 (cadr (aref tabulated-list-format 1))))
          (should (= 9 (cadr (aref tabulated-list-format 3))))
          (beads-list-goto-id "bd-long")
          (let ((before (cadr (aref tabulated-list-format 5))))
            (setq width 120)
            (beads-list--resize (selected-window))
            (should (= (+ before 48) (cadr (aref tabulated-list-format 5))))
            (should (equal (tabulated-list-get-id) "bd-long"))))))))

(ert-deftest beads-list-test-created-date-display-and-sorting ()
  "Relative ages sort chronologically even when the date column moves."
  (let* ((beads-list-columns '(title date id))
         (beads-created-date-format 'relative)
         (now (current-time))
         (earlier (format-time-string "%FT%TZ" (time-subtract now (* 22 86400)) t))
         (later (format-time-string "%FT%TZ" (time-subtract now (+ (* 10 3600) 60)) t))
         (entries (beads-list-entries `(((id . "later") (created_at . ,later))
                                       ((id . "earlier") (created_at . ,earlier))))))
    (should (equal (aref (cadar entries) 2) "10h ago"))
    (should (equal (aref (cadadr entries) 2) "3w ago"))
    (should (beads-list--sort-by-date (cadr entries) (car entries)))
    (let ((beads-created-date-format 'absolute))
      (should (equal (beads--format-created-date later) (substring later 0 10))))))

(ert-deftest beads-list-test-mode-sets-padding ()
  "Test that beads-list-mode sets tabulated-list-padding."
  (with-temp-buffer
    (beads-list-mode)
    (should (= tabulated-list-padding 2))))

(ert-deftest beads-list-test-mode-sets-sort-key ()
  "Test that beads-list-mode sets initial sort key to newest date."
  (with-temp-buffer
    (beads-list-mode)
    (should (equal tabulated-list-sort-key '("Date" . t)))))

(ert-deftest beads-list-test-mode-keybindings ()
  "Test that beads-list-mode sets up keybindings correctly."
  (with-temp-buffer
    (beads-list-mode)
    (should (eq (lookup-key beads-list-mode-map (kbd "g")) #'beads-list-refresh))
    (should (eq (lookup-key beads-list-mode-map (kbd "RET")) #'beads-list-goto-issue))
    (should (eq (lookup-key beads-list-mode-map (kbd "q")) #'beads-list-quit))))

(ert-deftest beads-list-test-mode-inherits-parent-keybindings ()
  "Test that beads-list-mode inherits tabulated-list-mode keybindings."
  (with-temp-buffer
    (beads-list-mode)
    (should (eq (keymap-parent beads-list-mode-map) tabulated-list-mode-map))))

(ert-deftest beads-list-test-get-issue-at-point-found ()
  "Test that beads-list--get-issue-at-point returns issue when found."
  (with-temp-buffer
    (beads-list-mode)
    (let* ((issues '(((id . "bd-a1b2")
                      (title . "Test issue")
                      (status . "open")
                      (priority . 2)
                      (issue_type . "task"))
                     ((id . "bd-c3d4")
                      (title . "Another issue")
                      (status . "closed")
                      (priority . 1)
                      (issue_type . "bug")))))
      (beads-list--render issues nil t)
      (goto-char (point-min))
      (forward-line 1)
      (let ((issue (beads-list--get-issue-at-point)))
        (should issue)
        (should (member (alist-get 'id issue) '("bd-a1b2" "bd-c3d4")))))))

(ert-deftest beads-list-test-get-issue-at-point-not-found ()
  "Test that beads-list--get-issue-at-point returns nil when no issue at point."
  (with-temp-buffer
    (beads-list-mode)
    (let ((beads-list--issues '()))
      (should (null (beads-list--get-issue-at-point))))))

(ert-deftest beads-list-test-get-issue-at-point-multiple-issues ()
  "Test that beads-list--get-issue-at-point can find different issues."
  (with-temp-buffer
    (beads-list-mode)
    (let* ((issues '(((id . "bd-a1b2")
                      (title . "First")
                      (status . "open")
                      (priority . 2)
                      (issue_type . "task"))
                     ((id . "bd-c3d4")
                      (title . "Second")
                      (status . "closed")
                      (priority . 1)
                      (issue_type . "bug"))
                     ((id . "bd-e5f6")
                      (title . "Third")
                      (status . "open")
                      (priority . 3)
                      (issue_type . "feature")))))
      (beads-list--render issues nil t)
      (goto-char (point-min))
      (forward-line 1)
      (let* ((issue1 (beads-list--get-issue-at-point))
             (id1 (alist-get 'id issue1)))
        (should issue1)
        (should (member id1 '("bd-a1b2" "bd-c3d4" "bd-e5f6")))
        (forward-line 1)
        (let* ((issue2 (beads-list--get-issue-at-point))
               (id2 (when issue2 (alist-get 'id issue2))))
          (when issue2
            (should (member id2 '("bd-a1b2" "bd-c3d4" "bd-e5f6")))
            (should-not (equal id1 id2))))))))

;;; Integration tests (require daemon)

(ert-deftest beads-list-test-refresh-with-daemon ()
  "Test that beads-list-refresh fetches issues from daemon."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (with-temp-buffer
    (beads-list-mode)
    (beads-list-refresh)
    (should (vectorp (beads-client-list)))
    (should (>= (length beads-list--issues) 0))
    (should (listp beads-list--issues))))

(ert-deftest beads-list-test-refresh-populates-entries ()
  "Test that beads-list-refresh populates tabulated-list-entries."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (with-temp-buffer
    (beads-list-mode)
    (beads-list-refresh)
    (should (listp tabulated-list-entries))
    (should (= (length tabulated-list-entries) (length beads-list--issues)))))

(ert-deftest beads-list-test-refresh-error-handling ()
  "Test that beads-list-refresh handles RPC errors gracefully."
  :tags '(:integration)
  (with-temp-buffer
    (beads-list-mode)
    (cl-letf (((symbol-function 'beads-client-list)
               (lambda (&rest _args)
                 (signal 'beads-client-error '("Test error")))))
      (beads-list-refresh)
      (should t))))

(ert-deftest beads-list-test-list-command-creates-buffer ()
  "Test that beads-list creates and switches to issue buffer."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((buffer-name "*Beads Issues*"))
    (when (get-buffer buffer-name)
      (kill-buffer buffer-name))
    (unwind-protect
        (progn
          (beads-list)
          (should (get-buffer buffer-name))
          (should (eq major-mode 'beads-list-mode)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name)))))

(ert-deftest beads-list-test-list-command-refreshes ()
  "Test that beads-list fetches issues on open."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((buffer-name "*Beads Issues*"))
    (when (get-buffer buffer-name)
      (kill-buffer buffer-name))
    (unwind-protect
        (progn
          (beads-list)
          (with-current-buffer buffer-name
            (should (>= (length beads-list--issues) 0))))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name)))))

(ert-deftest beads-list-test-goto-issue-with-issue ()
  "Test that beads-list-goto-issue displays message for issue at point."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((buffer-name "*Beads Issues*"))
    (when (get-buffer buffer-name)
      (kill-buffer buffer-name))
    (unwind-protect
        (progn
          (beads-list)
          (with-current-buffer buffer-name
            (when (> (length beads-list--issues) 0)
              (goto-char (point-min))
              (forward-line 1)
              (let ((message-log-max t))
                (beads-list-goto-issue)
                (should (get-buffer "*Messages*"))))))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name)))))

(ert-deftest beads-list-test-goto-issue-no-issue ()
  "Test that beads-list-goto-issue shows message when no issue at point."
  (with-temp-buffer
    (beads-list-mode)
    (let ((beads-list--issues '()))
      (let ((message-log-max t))
        (beads-list-goto-issue)
        (should (get-buffer "*Messages*"))))))

(ert-deftest beads-list-test-buffer-reuse ()
  "Test that calling beads-list twice reuses the same buffer."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((buffer-name "*Beads Issues*"))
    (when (get-buffer buffer-name)
      (kill-buffer buffer-name))
    (unwind-protect
        (progn
          (beads-list)
          (let ((first-buffer (get-buffer buffer-name)))
            (beads-list)
            (should (eq first-buffer (get-buffer buffer-name)))))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name)))))

;;; Quit behavior tests

(ert-deftest beads-list-test-has-active-filter-none ()
  "Test that beads-list--has-active-filter returns nil with no filter."
  (with-temp-buffer
    (beads-list-mode)
    (setq beads-list--filter nil)
    (setq beads-list--show-only-marked nil)
    (should-not (beads-list--has-active-filter))))

(ert-deftest beads-list-test-has-active-filter-with-filter ()
  "Test that beads-list--has-active-filter detects beads-list--filter."
  (with-temp-buffer
    (beads-list-mode)
    (setq beads-list--filter '(:type :status :config (:value "open")))
    (setq beads-list--show-only-marked nil)
    (should (beads-list--has-active-filter))))

(ert-deftest beads-list-test-has-active-filter-with-marked ()
  "Test that beads-list--has-active-filter detects show-only-marked."
  (with-temp-buffer
    (beads-list-mode)
    (setq beads-list--filter nil)
    (setq beads-list--show-only-marked t)
    (should (beads-list--has-active-filter))))

(ert-deftest beads-list-test-quit-clears-filter ()
  "Test that beads-list-quit clears filter instead of quitting."
  (with-temp-buffer
    (beads-list-mode)
    (setq beads-list--filter '(:type :status :config (:value "open")))
    (setq beads-list--issues '())
    (cl-letf (((symbol-function 'beads-client-list) (lambda (&rest _) '()))
              ((symbol-function 'beads-client-stats) (lambda () '())))
      (beads-list-quit)
      (should-not beads-list--filter)
      (should-not beads-list--show-only-marked))))

(ert-deftest beads-list-test-quit-clears-marked-filter ()
  "Test that beads-list-quit clears show-only-marked filter."
  (with-temp-buffer
    (beads-list-mode)
    (setq beads-list--filter nil)
    (setq beads-list--show-only-marked t)
    (setq beads-list--issues '())
    (cl-letf (((symbol-function 'beads-client-list) (lambda (&rest _) '()))
              ((symbol-function 'beads-client-stats) (lambda () '())))
      (beads-list-quit)
      (should-not beads-list--filter)
      (should-not beads-list--show-only-marked))))

(ert-deftest beads-list-test-quit-command-defined ()
  "Test that beads-list-quit is a command."
  (should (fboundp 'beads-list-quit))
  (should (commandp 'beads-list-quit)))

;;; Quick assign tests

(ert-deftest beads-list-test-quick-assign-command-defined ()
  "Test that beads-list-quick-assign is a command."
  (should (fboundp 'beads-list-quick-assign))
  (should (commandp 'beads-list-quick-assign)))

(ert-deftest beads-list-test-assign-to-me-command-defined ()
  "Test that beads-list-assign-to-me is a command."
  (should (fboundp 'beads-list-assign-to-me))
  (should (commandp 'beads-list-assign-to-me)))

(ert-deftest beads-list-test-quick-assign-keybinding ()
  "Test that 'a' is bound to beads-list-quick-assign."
  (should (eq (lookup-key beads-list-mode-map (kbd "a"))
              #'beads-list-quick-assign)))

(ert-deftest beads-list-test-assign-to-me-keybinding ()
  "Test that 'A' is bound to beads-list-assign-to-me."
  (should (eq (lookup-key beads-list-mode-map (kbd "A"))
              #'beads-list-assign-to-me)))

(ert-deftest beads-list-test-bulk-assign-keybinding ()
  "Test that 'B a' is bound to beads-list-quick-assign."
  (should (eq (lookup-key beads-list-bulk-map (kbd "a"))
              #'beads-list-quick-assign)))

(ert-deftest beads-list-test-collect-assignees-empty ()
  "Test collecting assignees from empty list."
  (let ((beads-list--issues nil))
    (should (null (beads-list--collect-assignees)))))

(ert-deftest beads-list-test-collect-assignees-with-data ()
  "Test collecting assignees from issues."
  (let ((beads-list--issues '(((id . "bd-001") (assignee . "alice"))
                               ((id . "bd-002") (assignee . "bob"))
                               ((id . "bd-003") (assignee . "alice")))))
    (should (equal (beads-list--collect-assignees) '("alice" "bob")))))

(ert-deftest beads-list-test-collect-assignees-skips-empty ()
  "Test that empty assignees are skipped."
  (let ((beads-list--issues '(((id . "bd-001") (assignee . "alice"))
                               ((id . "bd-002") (assignee . ""))
                               ((id . "bd-003") (assignee . nil)))))
    (should (equal (beads-list--collect-assignees) '("alice")))))

;;; Custom type support tests

(ert-deftest beads-list-test-builtin-types-defined ()
  "Test that beads-builtin-types is defined with expected types."
  (should (listp beads-builtin-types))
  (should (member "bug" beads-builtin-types))
  (should (member "feature" beads-builtin-types))
  (should (member "task" beads-builtin-types))
  (should (member "epic" beads-builtin-types))
  (should (member "rig" beads-builtin-types)))

(ert-deftest beads-list-test-collect-types-empty ()
  "Test collecting types from empty list."
  (let ((beads-list--issues nil))
    (should (null (beads-list--collect-types)))))

(ert-deftest beads-list-test-collect-types-with-data ()
  "Test collecting types from issues."
  (let ((beads-list--issues '(((id . "bd-001") (issue_type . "bug"))
                               ((id . "bd-002") (issue_type . "task"))
                               ((id . "bd-003") (issue_type . "bug")))))
    (should (equal (beads-list--collect-types) '("bug" "task")))))

(ert-deftest beads-list-test-collect-types-with-custom ()
  "Test collecting custom types from issues."
  (let ((beads-list--issues '(((id . "bd-001") (issue_type . "custom-type"))
                               ((id . "bd-002") (issue_type . "task")))))
    (should (member "custom-type" (beads-list--collect-types)))))

(ert-deftest beads-list-test-available-types-includes-builtin ()
  "Test that available-types includes built-in types."
  (let ((beads-list--issues nil))
    (cl-letf (((symbol-function 'beads-get-types)
               (lambda () beads-builtin-types)))
      (let ((types (beads-list-available-types)))
        (should (member "bug" types))
        (should (member "feature" types))
        (should (member "rig" types))))))

(ert-deftest beads-list-test-available-types-includes-custom ()
  "Test that available-types includes custom types from issues."
  (let ((beads-list--issues '(((id . "bd-001") (issue_type . "my-custom-type")))))
    (let ((types (beads-list-available-types)))
      (should (member "my-custom-type" types))
      (should (member "bug" types)))))

(ert-deftest beads-list-test-format-type-custom ()
  "Test that custom types are formatted without error."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (equal (beads--format-type '((issue_type . "my-custom-type")))
                   "my-custom-type"))))

(ert-deftest beads-list-test-format-type-custom-no-glyph ()
  "Test that custom types have no glyph even when glyphs enabled."
  (let ((beads-type-style 'full)
        (beads-type-glyph t))
    (should (equal (beads--format-type '((issue_type . "my-custom-type")))
                   "my-custom-type"))))

(ert-deftest beads-list-test-format-type-custom-no-face ()
  "Test that custom types have no special face."
  (let ((beads-type-style 'full)
        (beads-type-glyph nil))
    (should (null (get-text-property 0 'face
                    (beads--format-type '((issue_type . "my-custom-type"))))))))

(provide 'beads-list-test)
;;; beads-list-test.el ends here
