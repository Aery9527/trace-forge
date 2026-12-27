;;; code-mereology-leaf: lisp/sd-leaf-git-message.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-git-message)

(defun tf-git-message-hint ()
  "回傳空草稿在開頭顯示的提示。"
  (seq-some (lambda (overlay) (overlay-get overlay 'after-string))
            (overlays-in (point-min) (point-max))))

(ert-deftest tf-git-message-draft ()
  (let* ((ran nil)
         (text-mode-hook (list (lambda () (setq ran t))))
         (draft (traceforge-git-message-create)))
    (unwind-protect
        (with-current-buffer draft
          (should ran)
          (should (derived-mode-p 'text-mode))
          (should-not buffer-file-name)
          (should-not buffer-auto-save-file-name)
          (should backup-inhibited)
          (should-not truncate-lines)
          (should-not (eq buffer-undo-list t))
          (should (traceforge-git-message-blank-p draft))
          (should (equal "Commit Message" (tf-git-message-hint)))
          (should (equal "" (traceforge-git-message-text draft)))
          (insert " \n\t\r\v\f\u3000\u00a0\u0085\u1680\u2028\u2029\u202f\u205f")
          (insert (apply #'string (number-sequence #x2000 #x200a)))
          (should-not (tf-git-message-hint))
          (should (traceforge-git-message-blank-p draft))
          (insert "\u200b")
          (should-not (traceforge-git-message-blank-p draft))
          (delete-char -1)
          (insert (propertize "#12\n中文😀  " 'face 'bold))
          (should-not (traceforge-git-message-blank-p draft))
          (let ((all (buffer-substring-no-properties (point-min) (point-max))))
            (narrow-to-region 2 3)
            (should (equal-including-properties all (traceforge-git-message-text draft))))
          (push-mark (point-min) t t)
          (dotimes (_ 2) (traceforge-git-message-clear draft))
          (should (zerop (buffer-size)))
          (should (equal "Commit Message" (tf-git-message-hint)))
          (should (equal "" (traceforge-git-message-text draft)))
          (should-not mark-active)
          (should-not buffer-undo-list)
          (should-not (buffer-modified-p)))
      (kill-buffer draft))
    (should-error (traceforge-git-message-text draft) :type 'user-error)))

(defmacro tf-git-message-store (&rest body)
  "建立隔離的本機資料目錄與兩個專案。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "tf-msg" t))
          (user-emacs-directory (expand-file-name "home/" base))
          (root (expand-file-name "專案 A/" base))
          (other (expand-file-name "專案 B/" base))
          (dir (expand-file-name "commit-drafts/" user-emacs-directory))
          (file (expand-file-name (secure-hash 'sha256 (encode-coding-string (downcase root) 'utf-8-unix)) dir))
          (text "主旨😀\n\n說明  \n# 保留\r\n"))
     (unwind-protect
         (progn
           (dolist (path (list root other user-emacs-directory)) (make-directory path t))
           ,@body)
       (delete-directory base t))))

(defmacro tf-git-message-open (project &rest body)
  "在 PROJECT 重新建立草稿，結束時釋放。"
  (declare (indent 1))
  `(let ((draft (traceforge-git-message-create ,project)))
     (unwind-protect (with-current-buffer draft ,@body)
       (kill-buffer draft))))

(ert-deftest tf-git-message-store-roundtrip ()
  (tf-git-message-store
    (tf-git-message-open root
      (should (traceforge-git-message-save draft))
      (should-not (file-exists-p dir))
      (insert text)
      (should (traceforge-git-message-save draft)))
    (should (equal (directory-files dir t directory-files-no-dot-files-regexp) (list file)))
    (should (equal (with-temp-buffer
                     (let ((coding-system-for-read 'utf-8-emacs-unix)) (insert-file-contents file))
                     (buffer-string)) text))
    (tf-git-message-open other (should (zerop (buffer-size))))
    (tf-git-message-open (directory-file-name (upcase root))
      (should (equal (buffer-string) text))
      (should-not (buffer-modified-p))
      (should-not buffer-undo-list)
      (should-not (tf-git-message-hint))
      (goto-char (point-max))
      (insert "續寫")
      (undo-boundary)
      (undo-only 1)
      (should (equal (buffer-string) text))
      (traceforge-git-message-clear draft)
      (insert "\u3000\n")
      (should (traceforge-git-message-save draft))
      (should-not (file-exists-p file)))
    (should-not (directory-files root nil directory-files-no-dot-files-regexp))))

(ert-deftest tf-git-message-store-unchanged ()
  "另一個工作階段更新後，未編輯或復原至原稿時不覆寫。"
  (tf-git-message-store
    (tf-git-message-open root
      (insert text)
      (should (traceforge-git-message-save draft))
      (tf-git-message-open root
        (erase-buffer)
        (insert "新稿")
        (should (traceforge-git-message-save draft)))
      (insert "暫改")
      (delete-char -2)
      (should (traceforge-git-message-save draft)))
    (tf-git-message-open root (should (equal (buffer-string) "新稿")))))

(ert-deftest tf-git-message-store-failure ()
  "改名失敗時保留原檔及編輯，清除暫存。重試成功後能還原新稿。"
  (tf-git-message-store
    (tf-git-message-open root
      (insert text)
      (should (traceforge-git-message-save draft))
      (insert "變更")
      (cl-letf (((symbol-function 'rename-file) (lambda (&rest _) (error "測試改名失敗"))))
        (should-not (traceforge-git-message-save draft))
        (should (string-search "測試改名失敗" (with-current-buffer (messages-buffer) (buffer-string)))))
      (should (equal (directory-files dir t directory-files-no-dot-files-regexp) (list file)))
      (tf-git-message-open root (should (equal (buffer-string) text)))
      (should (equal (buffer-string) (concat text "變更")))
      (should (traceforge-git-message-save draft)))
    (tf-git-message-open root
      (should (equal (buffer-string) (concat text "變更")))
      (erase-buffer)
      (cl-letf (((symbol-function 'delete-file) (lambda (&rest _) (error "無法刪除"))))
        (should (traceforge-git-message-save draft))
        (should (string-search "無法刪除" (with-current-buffer (messages-buffer) (buffer-string)))))
      (should (file-exists-p file))
      (should (traceforge-git-message-save draft))
      (should-not (file-exists-p file)))
    (should-not (string-search text (with-current-buffer (messages-buffer) (buffer-string))))))

(ert-deftest tf-git-message-store-whitespace ()
  "空稿只輸入空白，不移除另一個工作階段的內容。"
  (tf-git-message-store
    (tf-git-message-open root
      (tf-git-message-open root
        (insert text)
        (should (traceforge-git-message-save draft)))
      (insert " \n\u3000")
      (should (traceforge-git-message-save draft)))
    (tf-git-message-open root (should (equal (buffer-string) text)))
    (should-not (string-search text (with-current-buffer (messages-buffer) (buffer-string))))))

(ert-deftest tf-git-message-store-unreadable ()
  "舊稿暫時讀不到時，不讓新稿覆蓋原檔。移除舊檔後可重試。"
  (tf-git-message-store
    (tf-git-message-open root
      (insert text)
      (should (traceforge-git-message-save draft)))
    (let ((draft (cl-letf (((symbol-function 'insert-file-contents-literally)
                            (lambda (&rest _) (error "暫時無法讀取"))))
                   (traceforge-git-message-create root))))
      (unwind-protect
          (with-current-buffer draft
            (should (zerop (buffer-size)))
            (should (traceforge-git-message-save draft))
            (insert " \u3000")
            (should (traceforge-git-message-save draft))
            (erase-buffer)
            (insert "新稿")
            (should-not (traceforge-git-message-save draft))
            (should (equal (directory-files dir t directory-files-no-dot-files-regexp) (list file)))
            (should (equal "新稿" (buffer-string)))
            (tf-git-message-open root (should (equal text (buffer-string))))
            (delete-file file)
            (should (traceforge-git-message-save draft))
            (tf-git-message-open root (should (equal "新稿" (buffer-string))))
            (insert "二")
            (should (traceforge-git-message-save draft))
            (tf-git-message-open root (should (equal "新稿二" (buffer-string)))))
        (kill-buffer draft)))))

(ert-deftest tf-git-message-store-invalid ()
  (tf-git-message-store
    (make-directory file t)
    (tf-git-message-open root
      (should (zerop (buffer-size)))
      (should (string-search "無法還原" (with-current-buffer (messages-buffer) (buffer-string))))
      (should (traceforge-git-message-save draft)))
    (let ((user-emacs-directory (expand-file-name "data/" root)))
      (tf-git-message-open root
        (insert text)
        (should (traceforge-git-message-save draft)))
      (tf-git-message-open root (should (equal (buffer-string) text))))))

(ert-deftest tf-git-message-other ()
  (with-temp-buffer
    (insert "保留")
    (dolist (fn '(traceforge-git-message-clear traceforge-git-message-blank-p traceforge-git-message-text))
      (should-error (funcall fn (current-buffer)) :type 'user-error))
    (should (equal (buffer-string) "保留")))
  (let ((draft (traceforge-git-message-create)))
    (unwind-protect
        (with-current-buffer draft
          (insert "保留")
          (let ((copy (clone-indirect-buffer nil nil)))
            (unwind-protect
                (should-error (traceforge-git-message-clear copy) :type 'user-error)
              (kill-buffer copy)))
          (should (equal (buffer-string) "保留")))
      (kill-buffer draft))))
