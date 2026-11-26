;;; beads-preview-test.el --- Tests for beads-preview.el -*- lexical-binding: t; -*-

;;; Commentary:
;; Tests for the Beads issue preview mode.
;;
;; Test categories:
;; 1. Mode tests - test minor mode lifecycle (no daemon)
;; 2. Timer tests - test deferred detail fetching (mocked)
;; 3. Keybinding tests - test mode activation keybindings (no daemon)
;; 4. Customization tests - test defcustom defaults

;;; Code:

(require 'ert)
(require 'beads-preview)
(require 'beads-list)

;;; Mode tests (no daemon needed)

(ert-deftest beads-preview-test-mode-defined ()
  "Test that beads-preview-mode is defined as a minor mode."
  (with-temp-buffer
    (beads-list-mode)
    (should (fboundp 'beads-preview-mode))
    (should (commandp 'beads-preview-mode))))

(ert-deftest beads-preview-test-mode-enable-adds-hook ()
  "Test that enabling beads-preview-mode adds post-command-hook."
  (with-temp-buffer
    (beads-list-mode)
    (beads-preview-mode 1)
    (should beads-preview-mode)
    (should (member 'beads-preview-trigger
                    (if (local-variable-p 'post-command-hook)
                        post-command-hook
                      (default-value 'post-command-hook))))))

(ert-deftest beads-preview-test-mode-disable-removes-hook ()
  "Test that disabling beads-preview-mode removes post-command-hook."
  (with-temp-buffer
    (beads-list-mode)
    (beads-preview-mode 1)
    (beads-preview-mode -1)
    (should-not beads-preview-mode)
    (should-not (member 'beads-preview-trigger
                        (if (local-variable-p 'post-command-hook)
                            post-command-hook
                          (default-value 'post-command-hook))))))

(ert-deftest beads-preview-test-mode-toggle ()
  "Test that beads-preview-mode can be toggled on and off."
  (with-temp-buffer
    (beads-list-mode)
    (beads-preview-mode 1)
    (should beads-preview-mode)
    (beads-preview-mode -1)
    (should-not beads-preview-mode)
    (beads-preview-mode 1)
    (should beads-preview-mode)))

(ert-deftest beads-preview-test-mode-lighter ()
  "Test that beads-preview-mode has ' Preview' lighter."
  (with-temp-buffer
    (beads-list-mode)
    (beads-preview-mode 1)
    (should (equal (cadr (assq 'beads-preview-mode minor-mode-alist)) " Preview"))))

(ert-deftest beads-preview-test-disable-cancels-timer ()
  "Disabling preview cancels pending detail work."
  (with-temp-buffer
    (beads-list-mode)
    (beads-preview-mode 1)
    (setq beads-preview--timer (run-with-idle-timer 60 nil #'ignore))
    (beads-preview-mode -1)
    (should-not beads-preview--timer)))

;;; Keybinding tests (no daemon)

(ert-deftest beads-preview-test-keybinding-in-list-mode ()
  "Test that P is bound to beads-preview-mode in beads-list-mode."
  (with-temp-buffer
    (beads-list-mode)
    (should (eq (lookup-key beads-list-mode-map (kbd "P"))
                #'beads-preview-mode))))

(ert-deftest beads-preview-test-keybinding-uppercase-p ()
  "Test that uppercase P specifically is used (not lowercase p)."
  (with-temp-buffer
    (beads-list-mode)
    (should (eq (lookup-key beads-list-mode-map (kbd "P"))
                #'beads-preview-mode))
    (should-not (eq (lookup-key beads-list-mode-map (kbd "p"))
                    #'beads-preview-mode))))

(ert-deftest beads-preview-test-keybinding-callable ()
  "Test that keybinding P can actually activate the mode."
  (with-temp-buffer
    (beads-list-mode)
    (let ((command (lookup-key beads-list-mode-map (kbd "P"))))
      (should (commandp command))
      (call-interactively command)
      (should beads-preview-mode))))

;;; Customization tests

(ert-deftest beads-preview-test-delay-default ()
  "Test that beads-preview-delay defaults to 0.1."
  (should (= beads-preview-delay 0.1)))

(ert-deftest beads-preview-test-delay-customizable ()
  "Test that beads-preview-delay is a customizable variable."
  (should (custom-variable-p 'beads-preview-delay)))

(ert-deftest beads-preview-test-delay-positive ()
  "Test that beads-preview-delay is positive."
  (should (> beads-preview-delay 0)))

;;; Display tests (mocked, no daemon)

(ert-deftest beads-preview-test-renders-cached-row-immediately ()
  "Preview movement renders cached text without calling bd or starting a timer."
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (beads-list-mode)
      (let ((row '((id . "bd-test") (title . "Cached title")
                   (description . "Cached description")))
            (beads-detail-use-vui nil))
        (cl-letf (((symbol-function 'beads-list--get-issue-at-point)
                   (lambda () row))
                  ((symbol-function 'beads-client-show)
                   (lambda (&rest _) (ert-fail "Synchronous fetch")))
                  ((symbol-function 'beads-client-request-async)
                   (lambda (&rest _) (ert-fail "Unnecessary background fetch"))))
          (unwind-protect
              (progn
                (beads-preview-mode 1)
                (should-not beads-preview--timer)
                (with-current-buffer (get-buffer beads-detail--preview-buffer-name)
                  (should (string-match-p "Cached description" (buffer-string))))
                (setq row '((id . "bd-test") (title . "Refreshed title")))
                (beads-preview-trigger)
                (with-current-buffer (get-buffer beads-detail--preview-buffer-name)
                  (should (string-match-p "Refreshed title" (buffer-string)))))
            (beads-preview-mode -1)))))))

(ert-deftest beads-preview-test-hydrates-only-the-current-preview ()
  "Fetch missing detail in the source directory and ignore superseded results."
  (save-window-excursion
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (beads-list-mode)
      (setq default-directory temporary-file-directory)
      (let ((row '((id . "bd-first") (title . "First row")
                   (dependencies . [((issue_id . "bd-first")
                                     (depends_on_id . "bd-parent") (type . "blocks"))])
                   (comment_count . 1)))
            (beads-detail-use-vui nil)
            idle callback first-row)
        (cl-letf (((symbol-function 'beads-list--get-issue-at-point)
                   (lambda () row))
                  ((symbol-function 'run-with-idle-timer)
                   (lambda (_delay _repeat fn &rest args)
                     (setq idle (cons fn args))
                     (timer-create)))
                  ((symbol-function 'beads-client-request-async)
                   (lambda (operation args fn)
                     (should (equal operation "show"))
                     (should (equal args '((id . "bd-first") (include_comments . t))))
                     (should (equal default-directory temporary-file-directory))
                     (setq callback fn)
                     nil)))
          (unwind-protect
              (progn
                (beads-preview-mode 1)
                (should-not callback)
                (with-current-buffer (get-buffer beads-detail--preview-buffer-name)
                  (should (string-match-p "First row" (buffer-string)))
                  (should-not (alist-get 'dependencies beads-detail--current-issue)))
                (with-temp-buffer
                  (setq default-directory "/")
                  (apply (car idle) (cdr idle)))
                (should callback)
                (setq first-row row
                      row '((id . "bd-second") (title . "Second row")))
                (beads-preview-trigger)
                (funcall callback '((id . "bd-first") (title . "Old result")) nil)
                (with-current-buffer (get-buffer beads-detail--preview-buffer-name)
                  (should (string-match-p "Second row" (buffer-string))))
                (setq row first-row)
                (beads-preview-trigger)
                (apply (car idle) (cdr idle))
                (funcall callback '((id . "bd-first") (title . "First row")
                                    (comments . [((text . "Loaded comment"))])) nil)
                (with-current-buffer (get-buffer beads-detail--preview-buffer-name)
                  (should (string-match-p "Loaded comment" (buffer-string)))))
            (beads-preview-mode -1)))))))

;;; Cleanup tests

(ert-deftest beads-preview-test-cleanup-kills-preview-buffer ()
  "Only the source list can close its preview."
  (let ((preview-buf (get-buffer-create "*Beads Preview*"))
        (source (current-buffer)))
    (unwind-protect
        (progn
          (with-current-buffer preview-buf (setq beads-preview--source source))
          (with-temp-buffer (beads-preview--cleanup))
          (should (buffer-live-p preview-buf))
          (beads-preview--cleanup)
          (should-not (buffer-live-p preview-buf)))
      (when (buffer-live-p preview-buf)
        (kill-buffer preview-buf)))))

(provide 'beads-preview-test)
;;; beads-preview-test.el ends here
