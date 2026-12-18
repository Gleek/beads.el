;;; beads-detail-test.el --- Tests for beads-detail.el -*- lexical-binding: t; -*-

;;; Commentary:
;; Tests for the Beads issue detail mode.
;;
;; Test categories:
;; 1. Face definition tests - test all faces are defined with expected properties
;; 2. Render tests - test beads-detail--render inserts expected sections (mocked)
;; 3. Mode tests - test mode setup, keybindings, and read-only behavior
;; 4. Integration tests - test with actual daemon (tagged :integration)
;;
;; Note on test isolation:
;; Integration tests connect to the actual beads daemon in this repo.
;; Tests are read-only and do not modify data.

;;; Code:

(require 'ert)
(require 'beads-detail)
(require 'beads-list)

;;; Face definition tests (no daemon needed)

(ert-deftest beads-detail-test-faces-defined ()
  "Test that all detail mode faces are defined."
  (should (facep 'beads-detail-id-face))
  (should (facep 'beads-detail-title-face))
  (should (facep 'beads-detail-header-face))
  (should (facep 'beads-detail-label-face))
  (should (facep 'beads-detail-value-face)))

(ert-deftest beads-detail-test-id-face-properties ()
  "Test that beads-detail-id-face has expected properties."
  (let ((face-attrs (face-all-attributes 'beads-detail-id-face nil)))
    (should (listp face-attrs))))

(ert-deftest beads-detail-test-title-face-properties ()
  "Test that beads-detail-title-face has expected properties."
  (let ((face-attrs (face-all-attributes 'beads-detail-title-face nil)))
    (should (listp face-attrs))))

(ert-deftest beads-detail-test-section-face-properties ()
  "Test that beads-detail-header-face has expected properties."
  (let ((face-attrs (face-all-attributes 'beads-detail-header-face nil)))
    (should (listp face-attrs))))

(ert-deftest beads-detail-test-label-face-properties ()
  "Test that beads-detail-label-face has expected properties."
  (let ((face-attrs (face-all-attributes 'beads-detail-label-face nil)))
    (should (listp face-attrs))))

(ert-deftest beads-detail-test-value-face-properties ()
  "Test that beads-detail-value-face has expected properties."
  (let ((face-attrs (face-all-attributes 'beads-detail-value-face nil)))
    (should (listp face-attrs))))

;;; Render tests (mocked, no daemon)

(ert-deftest beads-detail-test-render-inserts-header ()
  "Test that beads-detail--render inserts ID and title in header."
  (with-temp-buffer
    (let ((issue '((id . "bd-test123")
                   (title . "Test Issue Title")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "[test123]" nil t))
      (should (search-forward "Test Issue Title" nil t)))))

(ert-deftest beads-detail-test-render-inserts-metadata ()
  "Test that beads-detail--render inserts status, priority, and type."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "in_progress")
                   (priority . 1)
                   (issue_type . "bug"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should (string-match-p "Status: doing" buffer-content))
        (should (string-match-p "1" buffer-content))
        (should (string-match-p (regexp-quote (concat "Type: " (beads--format-type issue)))
                                buffer-content))))))

(ert-deftest beads-detail-test-render-created-by-present ()
  "Test that beads-detail--render shows created_by when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (created_by . "alice"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should (string-match-p "Created by:" buffer-content))
        (should (string-match-p "alice" buffer-content))))))

(ert-deftest beads-detail-test-render-created-by-absent ()
  "Test that beads-detail--render handles missing created_by gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Created by:" buffer-content))))))

(ert-deftest beads-detail-test-render-comments-present ()
  "Test that beads-detail--render shows comments when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (comments . [((id . 1)
                                 (author . "alice")
                                 (text . "This is a test comment")
                                 (created_at . "2026-01-06T10:00:00Z"))]))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should (string-match-p "Comments (1):" buffer-content))
        (should (string-match-p "\\[alice\\]" buffer-content))
        (should (string-match-p "This is a test comment" buffer-content))))))

(ert-deftest beads-detail-test-render-comments-absent ()
  "Test that beads-detail--render handles missing comments gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Comments" buffer-content))))))

(ert-deftest beads-detail-test-render-comments-empty ()
  "Test that beads-detail--render handles empty comments array gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (comments . []))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Comments" buffer-content))))))

(ert-deftest beads-detail-test-render-description-present ()
  "Test that beads-detail--render shows description when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (description . "This is a test description"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "This is a test description" nil t)))))

(ert-deftest beads-detail-test-render-description-absent ()
  "Test that beads-detail--render handles missing description gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Description:" buffer-content))))))

(ert-deftest beads-detail-test-render-description-empty ()
  "Test that beads-detail--render handles empty description gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (description . ""))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Description:" buffer-content))))))

(ert-deftest beads-detail-test-render-design-present ()
  "Test that beads-detail--render shows design section when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (design . "Design notes here"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "Design notes here" nil t)))))

(ert-deftest beads-detail-test-render-design-absent ()
  "Test that beads-detail--render handles missing design gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Design:" buffer-content))))))

(ert-deftest beads-detail-test-render-acceptance-present ()
  "Test that beads-detail--render shows acceptance criteria when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (acceptance_criteria . "Acceptance criteria here"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "Acceptance criteria here" nil t)))))

(ert-deftest beads-detail-test-render-acceptance-absent ()
  "Test that beads-detail--render handles missing acceptance criteria gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Acceptance:" buffer-content))))))

(ert-deftest beads-detail-test-render-dependencies-present ()
  "Test that beads-detail--render shows dependencies when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (dependencies . [((id . "bd-dep1")
                                   (dependency_type . "blocks"))
                                  ((id . "bd-dep2")
                                   (dependency_type . "related"))]))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "dep1" nil t))
      (should (equal (button-get (button-at (1- (point))) 'help-echo) "Click to view bd-dep1"))
      (should (search-forward "dep2" nil t)))))

(ert-deftest beads-detail-test-render-dependencies-absent ()
  "Test that beads-detail--render handles missing dependencies gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Dependencies:" buffer-content))))))

(ert-deftest beads-detail-test-render-labels-present ()
  "Test that beads-detail--render shows labels when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (labels . ["backend" "urgent"]))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "backend" nil t))
      (should (search-forward "urgent" nil t)))))

(ert-deftest beads-detail-test-render-labels-absent ()
  "Test that beads-detail--render handles missing labels gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Labels:" buffer-content))))))

(ert-deftest beads-detail-test-render-timestamps ()
  "Both renderers show a muted creation age and an absolute update date."
  (let ((issue '((id . "bd-test") (title . "Test") (status . "open")
                 (priority . 2) (issue_type . "task")
                 (created_at . "2025-01-01T10:00:00Z")
                 (updated_at . "2025-01-02T11:00:00Z"))))
    (dolist (vui '(nil t))
      (with-temp-buffer
        (if vui (beads-detail--render-vui (current-buffer) issue)
          (beads-detail--render issue))
        (goto-char (point-min))
        (should (re-search-forward "Created:[ \t]+\\([0-9]+[ywdhm] ago\\)" nil t))
        (let ((face (get-text-property (match-beginning 1) 'face)))
          (should (memq 'beads-issue-metadata (ensure-list face))))
        (should (search-forward "2025-01-02" nil t))))))

(ert-deftest beads-detail-test-render-assignee-present ()
  "Test that beads-detail--render shows assignee when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (assignee . "alice"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "alice" nil t)))))

(ert-deftest beads-detail-test-render-minimal-issue ()
  "Test that beads-detail--render handles minimal issue with only required fields."
  (with-temp-buffer
    (let ((issue '((id . "bd-minimal")
                   (title . "Minimal Issue")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (goto-char (point-min))
      (should (search-forward "[minimal]" nil t))
      (should (search-forward "Minimal Issue" nil t)))))

(ert-deftest beads-detail-test-render-all-fields ()
  "Test that beads-detail--render handles issue with all fields populated."
  (with-temp-buffer
    (let ((issue '((id . "bd-full")
                   (title . "Full Issue")
                   (status . "in_progress")
                   (priority . 1)
                   (issue_type . "feature")
                   (description . "Full description")
                   (design . "Design notes")
                   (acceptance_criteria . "Acceptance criteria")
                   (assignee . "bob")
                   (labels . ["frontend" "ui"])
                   (dependencies . [((id . "bd-dep1") (dependency_type . "blocks"))])
                   (created_at . "2025-01-01T10:00:00Z")
                   (updated_at . "2025-01-02T11:00:00Z"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should (string-match-p (regexp-quote "[full]") buffer-content))
        (should (string-match-p "Full Issue" buffer-content))
        (should (string-match-p "Full description" buffer-content))
        (should (string-match-p "Design notes" buffer-content))
        (should (string-match-p "Acceptance criteria" buffer-content))
        (should (string-match-p "bob" buffer-content))
        (should (string-match-p "frontend" buffer-content))
        (should (string-match-p "dep1 +(blocks)" buffer-content))))))

(ert-deftest beads-detail-test-render-parent-present ()
  "Test that beads-detail--render shows parent link when present."
  (with-temp-buffer
    (let ((issue '((id . "bd-child")
                   (title . "Child Issue")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task")
                   (parent_id . "bd-parent"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should (string-match-p "Parent: parent" buffer-content))))))

(ert-deftest beads-detail-test-render-parent-absent ()
  "Test that beads-detail--render handles missing parent gracefully."
  (with-temp-buffer
    (let ((issue '((id . "bd-test")
                   (title . "Test")
                   (status . "open")
                   (priority . 2)
                   (issue_type . "task"))))
      (beads-detail--render issue)
      (let ((buffer-content (buffer-string)))
        (should-not (string-match-p "Parent:" buffer-content))))))

;;; Parent navigation tests (no daemon)

(ert-deftest beads-detail-test-goto-parent-defined ()
  "Test that beads-detail-goto-parent is defined as a command."
  (should (fboundp 'beads-detail-goto-parent))
  (should (commandp 'beads-detail-goto-parent)))

(ert-deftest beads-detail-test-view-children-defined ()
  "Test that beads-detail-view-children is defined as a command."
  (should (fboundp 'beads-detail-view-children))
  (should (commandp 'beads-detail-view-children)))

(ert-deftest beads-detail-test-keybinding-goto-parent ()
  "Test that P is bound to beads-detail-goto-parent."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq (lookup-key beads-detail-mode-map (kbd "P"))
                #'beads-detail-goto-parent))))

(ert-deftest beads-detail-test-keybinding-view-children ()
  "Test that C is bound to beads-detail-view-children."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq (lookup-key beads-detail-mode-map (kbd "C"))
                #'beads-detail-view-children))))

(ert-deftest beads-detail-test-goto-parent-no-parent ()
  "Test that beads-detail-goto-parent errors when no parent."
  (with-temp-buffer
    (beads-detail-mode)
    (setq beads-detail--current-issue '((id . "bd-test")
                                        (title . "Test")
                                        (status . "open")
                                        (priority . 2)
                                        (issue_type . "task")))
    (should-error (beads-detail-goto-parent) :type 'user-error)))

;;; Comment tests (no daemon)

(ert-deftest beads-detail-test-add-comment-defined ()
  "Test that beads-detail-add-comment is defined as a command."
  (should (fboundp 'beads-detail-add-comment))
  (should (commandp 'beads-detail-add-comment)))

(ert-deftest beads-detail-test-keybinding-add-comment ()
  "Test that c is bound to beads-detail-add-comment."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq (lookup-key beads-detail-mode-map (kbd "c"))
                #'beads-detail-add-comment))))

(ert-deftest beads-detail-test-add-comment-empty-text ()
  "Test that beads-detail-add-comment errors on empty text."
  (with-temp-buffer
    (beads-detail-mode)
    (setq beads-detail--current-issue '((id . "bd-test")
                                        (title . "Test")
                                        (status . "open")
                                        (priority . 2)
                                        (issue_type . "task")))
    (cl-letf (((symbol-function 'read-string) (lambda (_) "")))
      (should-error (beads-detail-add-comment) :type 'user-error))))

;;; Mode tests (no daemon)

(ert-deftest beads-detail-test-mode-derived-from-special ()
  "Test that beads-detail-mode is derived from special-mode."
  (with-temp-buffer
    (beads-detail-mode)
    (should (derived-mode-p 'special-mode))
    (should (derived-mode-p 'beads-detail-mode))))

(ert-deftest beads-detail-test-mode-buffer-read-only ()
  "Test that beads-detail-mode sets buffer to read-only."
  (with-temp-buffer
    (beads-detail-mode)
    (should buffer-read-only)))

(ert-deftest beads-detail-test-mode-keybinding-refresh ()
  "Test that beads-detail-mode binds 'g' to beads-detail-refresh."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq (lookup-key beads-detail-mode-map (kbd "g"))
                #'beads-detail-refresh))))

(ert-deftest beads-detail-test-mode-keybinding-quit ()
  "Test that beads-detail-mode binds 'q' to quit-window."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq (lookup-key beads-detail-mode-map (kbd "q"))
                #'quit-window))))

(ert-deftest beads-detail-test-mode-keybinding-edit ()
  "Test that beads-detail-mode binds 'e' to edit prefix map."
  (with-temp-buffer
    (beads-detail-mode)
    (should (keymapp (lookup-key beads-detail-mode-map (kbd "e"))))
    (should (eq (lookup-key beads-detail-mode-map (kbd "e d"))
                #'beads-detail-edit-description))))

(ert-deftest beads-detail-test-mode-keybinding-label-prefix ()
  "Test that 'e l' is a prefix map for label commands."
  (with-temp-buffer
    (beads-detail-mode)
    (should (keymapp (lookup-key beads-detail-mode-map (kbd "e l"))))
    (should (eq (lookup-key beads-detail-mode-map (kbd "e l a"))
                #'beads-detail-edit-label-add))
    (should (eq (lookup-key beads-detail-mode-map (kbd "e l r"))
                #'beads-detail-edit-label-remove))))

(ert-deftest beads-detail-test-label-add-defined ()
  "Test that beads-detail-edit-label-add is defined as a command."
  (should (fboundp 'beads-detail-edit-label-add))
  (should (commandp 'beads-detail-edit-label-add)))

(ert-deftest beads-detail-test-label-remove-defined ()
  "Test that beads-detail-edit-label-remove is defined as a command."
  (should (fboundp 'beads-detail-edit-label-remove))
  (should (commandp 'beads-detail-edit-label-remove)))

(ert-deftest beads-detail-test-label-add-calls-rpc ()
  "Test that beads-detail-edit-label-add calls beads-client-label-add."
  (let ((rpc-called nil)
        (rpc-args nil))
    (with-temp-buffer
      (beads-detail-mode)
      (setq beads-detail--current-issue '((id . "test-123")
                                          (title . "Test")
                                          (status . "open")
                                          (priority . 2)
                                          (issue_type . "task")
                                          (labels . ["existing"])))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (_prompt)
                   "new-label"))
                ((symbol-function 'beads-client-label-add)
                 (lambda (id label)
                   (setq rpc-called t)
                   (setq rpc-args (list id label))))
                ((symbol-function 'beads-detail-refresh)
                 (lambda () nil)))
        (beads-detail-edit-label-add)
        (should rpc-called)
        (should (equal rpc-args '("test-123" "new-label")))))))

(ert-deftest beads-detail-test-label-add-empty-input ()
  "Test that beads-detail-edit-label-add ignores empty input."
  (let ((rpc-called nil))
    (with-temp-buffer
      (beads-detail-mode)
      (setq beads-detail--current-issue '((id . "test-123")
                                          (title . "Test")
                                          (status . "open")
                                          (priority . 2)
                                          (issue_type . "task")))
      (cl-letf (((symbol-function 'read-string)
                 (lambda (_prompt) ""))
                ((symbol-function 'beads-client-label-add)
                 (lambda (_id _label)
                   (setq rpc-called t))))
        (beads-detail-edit-label-add)
        (should-not rpc-called)))))

(ert-deftest beads-detail-test-label-remove-no-labels ()
  "Test that beads-detail-edit-label-remove handles issues with no labels."
  (let ((completing-read-called nil))
    (with-temp-buffer
      (beads-detail-mode)
      (setq beads-detail--current-issue '((id . "test-123")
                                          (title . "Test")
                                          (status . "open")
                                          (priority . 2)
                                          (issue_type . "task")
                                          (labels . [])))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _)
                   (setq completing-read-called t)
                   "")))
        (beads-detail-edit-label-remove)
        (should-not completing-read-called)))))

(ert-deftest beads-detail-test-label-remove-calls-rpc ()
  "Test that beads-detail-edit-label-remove calls beads-client-label-remove."
  (let ((rpc-called nil)
        (rpc-args nil))
    (with-temp-buffer
      (beads-detail-mode)
      (setq beads-detail--current-issue '((id . "test-456")
                                          (title . "Test")
                                          (status . "open")
                                          (priority . 2)
                                          (issue_type . "task")
                                          (labels . ["label1" "label2"])))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (_prompt _choices &rest _)
                   "label1"))
                ((symbol-function 'beads-client-label-remove)
                 (lambda (id label)
                   (setq rpc-called t)
                   (setq rpc-args (list id label))))
                ((symbol-function 'beads-detail-refresh)
                 (lambda () nil)))
        (beads-detail-edit-label-remove)
        (should rpc-called)
        (should (equal rpc-args '("test-456" "label1")))))))

(ert-deftest beads-detail-test-mode-inherits-parent-keybindings ()
  "Test that beads-detail-mode inherits special-mode keybindings."
  (with-temp-buffer
    (beads-detail-mode)
    (should (commandp (lookup-key beads-detail-mode-map (kbd "SPC"))))))

(ert-deftest beads-detail-test-mode-sets-buffer-name ()
  "Test that beads-detail-mode sets appropriate buffer name pattern."
  (with-temp-buffer
    (beads-detail-mode)
    (should (eq major-mode 'beads-detail-mode))))

;;; Integration tests (require daemon)

(ert-deftest beads-detail-test-show-creates-buffer ()
  "Test that beads-detail-show creates detail buffer."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((issues (beads-client-list '(:limit 1))))
    (skip-unless (> (length issues) 0))
    (let* ((issue-id (alist-get 'id (aref issues 0)))
           (buffer-name (format "*Beads: %s*" issue-id)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name))
      (unwind-protect
          (progn
            (beads-detail-show issue-id)
            (should (get-buffer buffer-name))
            (with-current-buffer buffer-name
              (should (eq major-mode 'beads-detail-mode))))
        (when (get-buffer buffer-name)
          (kill-buffer buffer-name))))))

(ert-deftest beads-detail-test-show-displays-content ()
  "Test that beads-detail-show displays issue content."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((issues (beads-client-list '(:limit 1))))
    (skip-unless (> (length issues) 0))
    (let* ((issue-id (alist-get 'id (aref issues 0)))
           (buffer-name (format "*Beads: %s*" issue-id)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name))
      (unwind-protect
          (progn
            (beads-detail-show issue-id)
            (with-current-buffer buffer-name
              (goto-char (point-min))
              (should (search-forward issue-id nil t))))
        (when (get-buffer buffer-name)
          (kill-buffer buffer-name))))))

(ert-deftest beads-detail-test-show-sets-buffer-local-issue-id ()
  "Test that beads-detail-show sets buffer-local issue ID."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((issues (beads-client-list '(:limit 1))))
    (skip-unless (> (length issues) 0))
    (let* ((issue-id (alist-get 'id (aref issues 0)))
           (buffer-name (format "*Beads: %s*" issue-id)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name))
      (unwind-protect
          (progn
            (beads-detail-show issue-id)
            (with-current-buffer buffer-name
              (should (boundp 'beads-detail--current-issue-id))
              (should (equal beads-detail--current-issue-id issue-id))))
        (when (get-buffer buffer-name)
          (kill-buffer buffer-name))))))

(ert-deftest beads-detail-test-refresh-updates-content ()
  "Test that beads-detail-refresh updates buffer content."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((issues (beads-client-list '(:limit 1))))
    (skip-unless (> (length issues) 0))
    (let* ((issue-id (alist-get 'id (aref issues 0)))
           (buffer-name (format "*Beads: %s*" issue-id)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name))
      (unwind-protect
          (progn
            (beads-detail-show issue-id)
            (with-current-buffer buffer-name
              (let ((old-content (buffer-string)))
                (beads-detail-refresh)
                (let ((new-content (buffer-string)))
                  (should (string= old-content new-content))))))
        (when (get-buffer buffer-name)
          (kill-buffer buffer-name))))))

(ert-deftest beads-detail-test-show-error-handling ()
  "Test that beads-detail-show handles RPC errors gracefully."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((buffer-name "*Beads: bd-nonexistent*"))
    (when (get-buffer buffer-name)
      (kill-buffer buffer-name))
    (unwind-protect
        (should-error (beads-detail-show "bd-nonexistent")
                      :type 'beads-client-error)
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name)))))

(ert-deftest beads-detail-test-refresh-without-issue-id ()
  "Test that beads-detail-refresh handles missing issue ID gracefully."
  (with-temp-buffer
    (beads-detail-mode)
    (should-error (beads-detail-refresh))))

(ert-deftest beads-detail-test-buffer-reuse ()
  "Test that calling beads-detail-show twice reuses the same buffer."
  :tags '(:integration)
  (skip-unless (beads-client--socket-path))
  (skip-unless (file-exists-p (beads-client--socket-path)))
  (let ((issues (beads-client-list '(:limit 1))))
    (skip-unless (> (length issues) 0))
    (let* ((issue-id (alist-get 'id (aref issues 0)))
           (buffer-name (format "*Beads: %s*" issue-id)))
      (when (get-buffer buffer-name)
        (kill-buffer buffer-name))
      (unwind-protect
          (progn
            (beads-detail-show issue-id)
            (let ((first-buffer (get-buffer buffer-name)))
              (beads-detail-show issue-id)
              (should (eq first-buffer (get-buffer buffer-name)))))
        (when (get-buffer buffer-name)
          (kill-buffer buffer-name))))))

;;; Markdown fontification tests

(ert-deftest beads-detail-test-fontify-markdown-defined ()
  "Test that beads-detail--fontify-markdown is defined."
  (should (fboundp 'beads-detail--fontify-markdown)))

(ert-deftest beads-detail-test-fontify-markdown-returns-string ()
  "Test that beads-detail--fontify-markdown returns a string."
  (let ((result (beads-detail--fontify-markdown "test text")))
    (should (stringp result))
    (should (string= result "test text"))))

(ert-deftest beads-detail-test-fontify-markdown-preserves-content ()
  "Test that beads-detail--fontify-markdown preserves text content."
  (let ((text "# Heading\n\n**bold** and *italic*\n\n`code`"))
    (let ((result (beads-detail--fontify-markdown text)))
      (should (string-match-p "Heading" result))
      (should (string-match-p "bold" result))
      (should (string-match-p "italic" result))
      (should (string-match-p "code" result)))))

(ert-deftest beads-detail-test-fontify-markdown-disabled ()
  "Test that beads-detail--fontify-markdown respects the disable flag."
  (let ((beads-detail-render-markdown nil)
        (text "**bold** text"))
    (let ((result (beads-detail--fontify-markdown text)))
      (should (string= result text)))))

(ert-deftest beads-detail-test-render-markdown-customizable ()
  "Test that beads-detail-render-markdown is a customizable option."
  (should (custom-variable-p 'beads-detail-render-markdown)))

(ert-deftest beads-detail-test-render-description-with-markdown ()
  "Test that description is rendered through markdown fontification."
  (let ((beads-detail-render-markdown nil))
    (with-temp-buffer
      (let ((issue '((id . "bd-test")
                     (title . "Test")
                     (status . "open")
                     (priority . 2)
                     (issue_type . "task")
                     (description . "**bold** description"))))
        (beads-detail--render issue)
        (let ((buffer-content (buffer-string)))
          (should (string-match-p "\\*\\*bold\\*\\* description" buffer-content)))))))

(ert-deftest beads-detail-test-render-comments-with-markdown ()
  "Test that comments are rendered through markdown fontification."
  (let ((beads-detail-render-markdown nil))
    (with-temp-buffer
      (let ((issue '((id . "bd-test")
                     (title . "Test")
                     (status . "open")
                     (priority . 2)
                     (issue_type . "task")
                     (comments . [((id . 1)
                                   (author . "alice")
                                   (text . "**bold** comment")
                                   (created_at . "2026-01-06T10:00:00Z"))]))))
        (beads-detail--render issue)
        (let ((buffer-content (buffer-string)))
          (should (string-match-p "\\*\\*bold\\*\\* comment" buffer-content)))))))

(ert-deftest beads-detail-test-subtasks-and-parent ()
  "Separate children, blockers and the modern parent field in both renderers."
  (let ((issue '((id . "epic") (title . "Epic") (priority . 2)
                 (parent . "root")
                 (dependencies . [((id . "root") (dependency_type . "parent-child"))])
                 (dependents . [((id . "child") (title . "Done task")
                                 (status . "closed") (dependency_type . "parent-child"))
                                ((id . "blocked") (dependency_type . "blocks"))]))))
    (dolist (vui '(nil t))
      (with-temp-buffer
        (if vui
            (progn
              (require 'beads-vui)
              (beads-detail--render-vui (current-buffer) issue))
          (beads-detail--render issue))
        (let ((text (buffer-string)))
          (should (string-match-p "Parent:.*root" text))
          (should (string-match-p "Subtasks:\n.*child.*Done task.*close" text))
          (should (string-match-p "^Dependents: *\n.*blocked" text))
          (should-not (string-match-p "Depends on:" text)))))))

(ert-deftest beads-detail-test-view-children-current-buffer ()
  "The children shortcut filters the actual project list, including closed tasks."
  (let ((beads-detail--current-issue '((id . "epic"))))
    (with-temp-buffer
      (cl-letf (((symbol-function 'beads-list) (lambda () nil))
                ((symbol-function 'beads-list-refresh) (lambda (&rest _) nil)))
        (beads-detail-view-children)
        (should (equal (mapcar (lambda (issue) (alist-get 'id issue))
                              (beads-filter-apply
                               beads-list--filter
                               '(((id . "child") (parent . "epic") (status . "closed"))
                                 ((id . "legacy") (parent_id . "epic"))
                                 ((id . "other") (parent . "elsewhere")))))
                       '("child" "legacy")))))))

(ert-deftest beads-detail-test-reuse-window-and-compare ()
  "Both renderers reuse a window and retain buffers for manual comparison."
  (dolist (beads-detail-use-vui '(nil t))
    (let ((source (generate-new-buffer " *beads-window-source*"))
          (display-buffer-alist nil)
          (display-buffer-overriding-action nil)
          (display-buffer-base-action nil))
      (unwind-protect
          (save-window-excursion
            (delete-other-windows)
            (switch-to-buffer source)
            (let ((source-window (selected-window)))
              (beads-detail-open '((id . "window-one") (title . "One") (priority . 2)))
              (let ((detail-window (selected-window)))
                (should-not (eq detail-window source-window))
                (select-window source-window)
                (beads-detail-open '((id . "window-two") (title . "Two") (priority . 2)))
                (should (eq detail-window (selected-window)))
                (should (= 2 (length (window-list))))
                (let ((comparison-window (split-window-right)))
                  (set-window-buffer comparison-window "*Beads Detail: window-one*")
                  (should (equal (buffer-name (window-buffer detail-window))
                                 "*Beads Detail: window-two*"))
                  (should (equal (buffer-name (window-buffer comparison-window))
                                 "*Beads Detail: window-one*"))))))
        (dolist (buffer (list source
                              (get-buffer "*Beads Detail: window-one*")
                              (get-buffer "*Beads Detail: window-two*")))
          (when (buffer-live-p buffer) (kill-buffer buffer)))))))

(ert-deftest beads-detail-test-preview-retains-resized-window ()
  "Preview updates preserve manual resizing and keep focus in the list."
  (dolist (beads-detail-use-vui '(nil t))
    (let ((source (generate-new-buffer " *beads-preview-source*"))
          (display-buffer-alist nil)
          (display-buffer-overriding-action nil)
          (display-buffer-base-action nil)
          (split-height-threshold nil)
          (split-width-threshold 0))
      (unwind-protect
          (save-window-excursion
            (delete-other-windows)
            (switch-to-buffer source)
            (let ((source-window (selected-window)))
              (beads-detail-show '((id . "preview-one") (title . "One") (priority . 2)))
              (let ((preview-window (get-buffer-window "*Beads Preview*")))
                (should (eq preview-window (window-in-direction 'right source-window)))
                (should-not (window-parameter preview-window 'window-side))
                (window-resize preview-window 5 t)
                (let ((width (window-total-width preview-window)))
                  (beads-detail-show '((id . "preview-two") (title . "Two") (priority . 2)))
                  (should (eq preview-window (get-buffer-window "*Beads Preview*")))
                  (should (= width (window-total-width preview-window)))
                  (should (eq source-window (selected-window)))
                  (with-current-buffer (window-buffer preview-window)
                    (should (equal beads-detail--current-issue-id "preview-two")))))))
        (when-let ((preview (get-buffer "*Beads Preview*"))) (kill-buffer preview))
        (kill-buffer source)))))

(ert-deftest beads-detail-test-preview-splits-below-in-narrow-layout ()
  "Use a lower split when the normal split preferences cannot split either pane."
  (let ((beads-detail-use-vui nil)
        (beads-detail--preview-buffer-name " *beads-split-preview-test*")
        (split-height-threshold nil)
        (split-width-threshold most-positive-fixnum))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (let* ((source (selected-window))
                 (sibling (split-window-right))
                 (preview (beads-detail-show '((id . "fixture") (title . "Fixture")))))
            (should (eq preview (window-in-direction 'below source)))
            (should (eq source (selected-window)))
            (quit-window t preview)
            (should (window-live-p sibling))
            (should (= 2 (length (window-list))))))
      (when-let* ((buffer (get-buffer beads-detail--preview-buffer-name)))
        (kill-buffer buffer)))))

(ert-deftest beads-detail-timeline-summarizes-events-in-order ()
  (let* ((events '(((event_type . "closed")
                    (created_at . "2026-12-16T09:03:00Z")
                    (new_value . "raw close reason"))
                   ((event_type . "status_changed")
                    (created_at . "2026-12-16T09:01:00Z")
                    (actor . "Umar")
                    (old_value . "{\"status\":\"open\"}")
                    (new_value . "{\"status\":\"blocked\",\"notes\":\"raw notes\"}"))
                   ((event_type . "updated")
                    (created_at . "2026-12-16T09:02:00Z")
                    (new_value . "{\"notes\":\"raw notes\"}"))
                   ((event_type . "created")
                    (created_at . "2026-12-16T09:00:00Z"))))
         (text (cl-letf (((symbol-function 'char-displayable-p) (lambda (_) nil)))
                 (beads-detail--history-text events nil))))
    (should (string-match-p "Closed  Unknown actor\n\\* .*Updated notes  Unknown actor\n\\* .*Status: open -> block  Umar\n\\* .*Created  Unknown actor\\'" text))
    (should-not (string-match-p "raw" text))
    (let* ((start (string-match "block  Umar" text))
           (label (beads--status-text "blocked")))
      (should (equal (get-text-property start 'face text)
                     (get-text-property 0 'face label)))
      (should (equal (get-text-property (+ start (length label)) 'display text)
                     '(space :align-to 44))))))

(ert-deftest beads-detail-timeline-relative-ages-and-centered-nodes ()
  (let* ((older '((event_type . "created") (created_at . "2026-12-02T09:00:00Z")))
         (newer '((event_type . "closed") (created_at . "2026-12-15T08:00:00Z")))
         (latest '((event_type . "reopened") (created_at . "2026-12-15T09:00:00Z")
                   (actor . "First in input")))
         (same-time '((event_type . "updated") (created_at . "2026-12-15T09:00:00Z")
                      (actor . "Last in input")))
         (now (date-to-time "2026-12-16T09:00:00Z"))
         (clock (symbol-function 'float-time)))
    (cl-letf (((symbol-function 'char-displayable-p) (lambda (_) t))
              ((symbol-function 'float-time)
               (lambda (&optional time) (funcall clock (or time now)))))
      (should (equal (beads-detail--history-text nil nil) "No audit events recorded."))
      (let ((single (beads-detail--history-text (list older) nil))
            (rows (split-string (beads-detail--history-text (list older latest newer same-time) nil)
                                "\n")))
        (should (string-prefix-p "● 2w" single))
        (should (equal (get-text-property 2 'help-echo single) "2026-12-02T09:00:00Z"))
        (cl-mapc (lambda (row node)
                   (should (string-prefix-p node row))
                   (should (get-text-property 0 'composition row)))
                 rows '("│● 1d" "│● 1d" "│● 1d" "│● 2w"))
        (should (equal (mapcar (lambda (row) (get-text-property 3 'help-echo row)) rows)
                       '("2026-12-15T09:00:00Z" "2026-12-15T09:00:00Z"
                         "2026-12-15T08:00:00Z" "2026-12-02T09:00:00Z")))
        (should (string-suffix-p "Last in input" (nth 0 rows)))
        (should (string-suffix-p "First in input" (nth 1 rows)))))))

(ert-deftest beads-detail-timeline-connects-continuation-lines ()
  (let ((events '(((event_type . "updated") (created_at . "2026-12-16T09:03:00Z")
                   (new_value . "{\"title\":\"Example\",\"description\":\"Description\",\"acceptance_criteria\":\"Criteria\"}")
                   (actor . "Long reviewer name"))
                  ((event_type . "label_removed") (created_at . "2026-12-16T09:00:00Z")
                   (comment . "Removed label: waiting-on-umar") (actor . "Reviewer")))))
    (cl-letf (((symbol-function 'char-displayable-p) (lambda (_) t)))
      (let ((text (beads-detail--history-text events nil)))
        (should (string-match-p "\n│  Long reviewer name" text))
        (should (string-match-p "Label removed: waiting-on-umar  Reviewer" text))
        (should (equal (get-text-property 0 'wrap-prefix text) "│   "))
        (should (equal (get-text-property
                        (string-match "Long reviewer name" text) 'wrap-prefix text)
                       "│   "))))))

(ert-deftest beads-detail-timeline-ignores-replaced-request ()
  (let ((beads-detail-use-vui nil) old new)
    (with-temp-buffer
      (cl-letf (((symbol-function 'beads-backend-cli-execute-async)
                 (lambda (_op args callback)
                   (if (equal (alist-get 'id args) "test-first")
                       (progn (setq old callback) 'old-process)
                     (setq new callback)
                     'new-process))))
        (beads-detail--populate-buffer (current-buffer) '((id . "test-first") (title . "First")))
        (should (string-match-p "Loading audit history" (buffer-string)))
        (beads-detail--populate-buffer (current-buffer) '((id . "test-second") (title . "Second")))
        (funcall old '(((event_type . "created") (actor . "Stale actor"))) nil)
        (should-not (string-match-p "Stale actor" (buffer-string)))
        (funcall new nil 'unavailable)
        (should (string-match-p "Second" (buffer-string)))
        (should (string-match-p "Audit history unavailable" (buffer-string)))))))

(provide 'beads-detail-test)
;;; beads-detail-test.el ends here
