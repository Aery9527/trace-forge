;;; code-mereology-leaf: lisp/sd-leaf-git.md -*- lexical-binding: t; -*-
(require 'traceforge-git)
(setq tf-gq-selector "^tf-panel-")

(defmacro tf-panel-with (folder &rest body)
  "在隔離的真實儲存庫 FOLDER 內勾選第一筆後執行 BODY。"
  (declare (indent 1))
  `(tf-gq-with ,folder
     (let ((traceforge-git-directory tf-gq-source))
       (unwind-protect
           (progn
             (traceforge-appearance-apply (traceforge-appearance-defaults))
             (traceforge-actions-mode 1)
             (traceforge-workbench-start tf-gq-root nil)
             (traceforge-git-mode 1)
             (traceforge-git-toggle)
             (tf-gq-wait (lambda () (not traceforge-git--pending)))
             (should (equal (traceforge-git-entry-path (traceforge-git--item))
                            (if (equal ,folder "add-panel") "keep" "edit")))
             (traceforge-git--mark)
             (with-current-buffer traceforge-git--draft (insert "修正\n\n#12"))
             ,@body)
         (traceforge-workbench-rollback-start)
         (traceforge-actions-mode -1)))))

(defun tf-panel-wait ()
  "等候 Git 工作與繪製結束。"
  (tf-gq-wait (lambda () (not (or traceforge-git--sending traceforge-git--pending))))
  (should-not traceforge-git-query--reservation)
  (should-not (buffer-local-value 'buffer-read-only traceforge-git--draft)))

(ert-deftest tf-panel-cancel-success ()
  "先取消再提交，未勾選的 keep 保留在清單，實際版本由外層腳本核對。"
  (tf-panel-with "panel"
    (let ((head traceforge-git--head))
      (call-interactively (key-binding (kbd "C-<return>")))
      (traceforge-git--interrupt)
      (tf-panel-wait)
      (should (equal head traceforge-git--head))
      (should (= 1 (traceforge-git-marks-count traceforge-git--marks)))
      (should (equal "修正\n\n#12" (traceforge-git-message-text traceforge-git--draft)))
      (execute-kbd-macro [tab])
      (should (eq (current-buffer) traceforge-git--draft))
      (execute-kbd-macro [C-return])
      (tf-panel-wait)
      (select-window (get-buffer-window traceforge-git--buffer))
      (should (car traceforge-git--head))
      (should-not (equal head traceforge-git--head))
      (should (traceforge-git-message-blank-p traceforge-git--draft))
      (should (zerop (traceforge-git-marks-count traceforge-git--marks)))
      (should (equal (traceforge-git-entry-path (traceforge-git--item)) "keep")))))

(ert-deftest tf-panel-add ()
  "只加入選取的 want，保留原先勾選的 keep 和草稿，外層另查暫存區。"
  (tf-panel-with "add-panel"
    (let ((head traceforge-git--head))
      (execute-kbd-macro [end])
      (should (equal "want" (traceforge-git-entry-path (traceforge-git--item))))
      (execute-kbd-macro (kbd "C-M-a"))
      (tf-panel-wait)
      (should (string-search "已加入 1 筆" traceforge-git--hint))
      (should (equal head traceforge-git--head))
      (should (equal "want" (traceforge-git-entry-path (traceforge-git--item))))
      (should (equal "A." (traceforge-git-entry-xy (traceforge-git--item))))
      (should (equal '("keep") (mapcar #'traceforge-git-entry-path
                                       (traceforge-git-marks-selected traceforge-git--marks))))
      (should (equal "修正\n\n#12" (traceforge-git-message-text traceforge-git--draft))))))

(ert-deftest tf-panel-mixed-retry ()
  "勾選新檔與修改，掛鉤只拒絕第一次提交，不改勾選直接重試。"
  (tf-panel-with "mix-panel"
    (let ((head traceforge-git--head))
      (execute-kbd-macro [end])
      (should (equal "want" (traceforge-git-entry-path (traceforge-git--item))))
      (execute-kbd-macro (kbd "SPC"))
      (execute-kbd-macro [C-return])
      (tf-panel-wait)
      (should (equal head traceforge-git--head))
      (should (string-search "Git 提交失敗，結束碼 1。檔案已加入暫存區" traceforge-git--hint))
      (should-not (string-search "提交失敗。Git" traceforge-git--hint))
      (with-current-buffer traceforge-git--output (should (string-search "rejected" (buffer-string))))
      (should (equal "修正\n\n#12" (traceforge-git-message-text traceforge-git--draft)))
      (let ((rows (traceforge-git-marks-selected traceforge-git--marks)))
        (should (equal '("edit" "want") (mapcar #'traceforge-git-entry-path rows)))
        (should (equal "A." (traceforge-git-entry-xy (cadr rows)))))
      (execute-kbd-macro [C-return])
      (tf-panel-wait)
      (should-not (equal head traceforge-git--head))
      (should (string-search "已提交" traceforge-git--hint))
      (should (traceforge-git-message-blank-p traceforge-git--draft))
      (should (zerop (traceforge-git-marks-count traceforge-git--marks))))))

(ert-deftest tf-panel-reject ()
  "提交掛鉤拒絕時顯示失敗，保留勾選和草稿。"
  (tf-panel-with "reject"
    (execute-kbd-macro [C-return])
    (tf-panel-wait)
    (should (string-search "失敗" traceforge-git--hint))
    (should (= 1 (traceforge-git-marks-count traceforge-git--marks)))
    (should (equal "修正\n\n#12" (traceforge-git-message-text traceforge-git--draft)))
    (with-current-buffer traceforge-git--output (should (string-search "rejected" (buffer-string))))))

(ert-deftest tf-panel-stop ()
  "掛鉤核對工作目錄和命令列，確認時間和 PID 後才同意終止。"
  (tf-panel-with "panel-pre"
    (let ((start (floor (float-time))) (marker (expand-file-name ".git/running" tf-gq-root)))
      (execute-kbd-macro [C-return])
      (tf-gq-wait (lambda () (or (file-exists-p marker) (not traceforge-git--sending))))
      (let* ((data (with-temp-buffer (insert-file-contents marker)
                                      (mapcar #'string-to-number (split-string (buffer-string)))))
             (ids (list (car data) (cadr data))) answer)
        (should (<= start (nth 2 data) (float-time)))
        (should (length= (seq-intersection ids (list-system-processes)) 2))
        (cl-letf (((symbol-function 'traceforge-popup-confirm)
                   (lambda (_title _text spec)
                     (should (eq (plist-get spec :default) 'cancel))
                     (setq answer (plist-get spec :callback)) 'test)))
          (traceforge-git--interrupt)
          (funcall answer t))
        (tf-panel-wait)
        (should-not (seq-intersection ids (list-system-processes)))
        (should (string-search "終止" traceforge-git--hint))
        (should (= 1 (traceforge-git-marks-count traceforge-git--marks)))
        (should-not (traceforge-git-message-blank-p traceforge-git--draft))))))
