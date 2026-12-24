;;; code-mereology-leaf: lisp/sd-leaf-edit-batch.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-edit-batch)

(defun tf-batch-file (root name)
  "在測試目錄 ROOT 中建立 NAME 並啟用復原。"
  (let ((path (expand-file-name name root)))
    (write-region "abc\n甲😀丁\n" nil path nil 'silent)
    (with-current-buffer (find-file-noselect path)
      (buffer-enable-undo)
      (goto-char 1)
      (current-buffer))))

(defmacro tf-batch-test (&rest body)
  "用三份暫存文件測試 BODY，不儲存測試中的編輯。"
  (declare (indent 0))
  `(let* ((root (make-temp-file "tf 批次" t))
          (vc-handled-backends nil) (make-backup-files nil) (create-lockfiles nil)
          (enable-local-variables nil) (enable-dir-local-variables nil)
          (auto-save-default nil) (coding-system-for-write 'utf-8-unix)
          (last-command nil) (this-command nil) (pending-undo-list nil)
          (a (tf-batch-file root "A.txt")) (b (tf-batch-file root "乙.txt"))
          (c (tf-batch-file root "C.txt")))
     (unwind-protect
         (save-window-excursion (switch-to-buffer a) ,@body)
       (dolist (buf (list a b c))
         (when (buffer-live-p buf)
           (with-current-buffer buf (set-buffer-modified-p nil) (kill-buffer buf))))
       (dolist (name '("A.txt" "乙.txt" "C.txt"))
         (let ((file (expand-file-name name root)))
           (when (file-exists-p file) (delete-file file))))
       (delete-directory root))))

(defun tf-batch-doc (buf &rest edits)
  "以 BUF 目前的版本建立包含 EDITS 的修改。"
  (with-current-buffer buf
    (make-traceforge-batch-document
     :buffer buf :file buffer-file-name :tick (buffer-chars-modified-tick) :edits edits)))

(defun tf-batch-pair (a b)
  "把 A 和 B 的第一個字元分別改為 XX 和 YY。"
  (should (equal '(2 . 2)
                 (traceforge-edit-batch-apply
                  (list (tf-batch-doc a '(1 2 "a" "XX")) (tf-batch-doc b '(1 2 "a" "YY")))))))

(defun tf-batch-text (buf)
  "讀出 BUF 全文。"
  (with-current-buffer buf (save-restriction (widen) (buffer-string))))

(defun tf-batch-cycle (buf direction)
  "在 BUF 內執行一次工作台式的 DIRECTION 復原或重做。"
  (with-current-buffer buf
    (let ((this-command 'tf-batch-cycle))
      (undo-boundary)
      (unless (traceforge-edit-batch-replay direction)
        (if (eq direction 'undo) (undo-only 1) (undo-redo 1)))
      (setq last-command this-command))))

(ert-deftest tf-batch-empty ()
  (should (equal '(0 . 0) (traceforge-edit-batch-apply nil))))

(ert-deftest tf-batch-mixed-no-op ()
  (tf-batch-test
    (let ((past (buffer-local-value 'buffer-undo-list b)))
      (should (equal '(1 . 1)
                     (traceforge-edit-batch-apply
                      (list (tf-batch-doc a '(1 2 "a" "X")) (tf-batch-doc b '(1 2 "a" "a"))))))
      (should-not (buffer-modified-p b))
      (should (eq past (buffer-local-value 'buffer-undo-list b)))
      (should-not (traceforge-edit-batch-replay 'undo))
      (tf-batch-cycle a 'undo)
      (should (equal (tf-batch-text a) (tf-batch-text c))))))

(ert-deftest tf-batch-no-op ()
  (tf-batch-test
    (let ((past buffer-undo-list))
      (should (equal '(0 . 0) (traceforge-edit-batch-apply
                               (list (tf-batch-doc a '(1 2 "a" "a")) (tf-batch-doc b)))))
      (should (eq past buffer-undo-list))
      (should-not (buffer-modified-p)))))

(ert-deftest tf-batch-unsorted-adjacent ()
  (tf-batch-test
    (should (equal '(1 . 3)
                   (traceforge-edit-batch-apply
                    (list (tf-batch-doc a '(9 9 "" "!") '(2 4 "bc" "大") '(1 2 "a" ""))))))
    (should (equal "大\n甲😀丁\n!" (buffer-string)))))

(ert-deftest tf-batch-insert-order ()
  (tf-batch-test
    (should (equal '(1 . 3)
                   (traceforge-edit-batch-apply
                    (list (tf-batch-doc a '(1 1 "" "一") '(1 2 "a" "三") '(1 1 "" "二"))))))
    (should (equal "一二三bc\n甲😀丁\n" (buffer-string)))))

(ert-deftest tf-batch-no-properties ()
  (tf-batch-test
    (should (traceforge-edit-batch-apply
             (list (tf-batch-doc a (list 1 2 "a" (propertize "A" 'read-only t))))))
    (should (equal "Abc\n甲😀丁\n" (buffer-string)))
    (should-not (get-text-property 1 'read-only))))

(ert-deftest tf-batch-narrowed ()
  (tf-batch-test
    (narrow-to-region 7 9)
    (should (traceforge-edit-batch-apply (list (tf-batch-doc a '(2 7 "bc\n甲😀" "譯\n字")))))
    (should (equal "a譯\n字丁\n" (tf-batch-text a)))
    (should (equal "丁\n" (buffer-string)))))

(ert-deftest tf-batch-notify ()
  (tf-batch-test
    (let (seen)
      (with-current-buffer b
        (add-hook 'after-change-functions (lambda (&rest _) (push (current-buffer) seen)) nil t))
      (tf-batch-pair a b)
      (should (memq b seen))
      (should (eq (window-buffer) a))
      (should (buffer-modified-p b))
      (with-temp-buffer
        (insert-file-contents (buffer-file-name b))
        (should (equal "abc\n甲😀丁\n" (buffer-string)))))))

(ert-deftest tf-batch-single-native ()
  (tf-batch-test
    (should (equal '(1 . 2) (traceforge-edit-batch-apply
                             (list (tf-batch-doc a '(1 2 "a" "X") '(3 4 "c" "Z"))))))
    (should-not (traceforge-edit-batch-replay 'undo))
    (tf-batch-cycle a 'undo)
    (should (equal (tf-batch-text a) (tf-batch-text b)))
    (should-not (traceforge-edit-batch-replay 'redo))
    (tf-batch-cycle a 'redo)
    (should (equal "XbZ\n甲😀丁\n" (buffer-string)))))

(ert-deftest tf-batch-preserve-dirty ()
  (tf-batch-test
    (with-current-buffer b (goto-char (point-max)) (insert "未存"))
    (tf-batch-pair a b)
    (should (equal "YYbc\n甲😀丁\n未存" (tf-batch-text b)))
    (tf-batch-cycle a 'undo)
    (should (equal "abc\n甲😀丁\n未存" (tf-batch-text b)))
    (should (buffer-modified-p b))
    (should-not (buffer-modified-p a))
    (tf-batch-cycle b 'undo)
    (should (equal (tf-batch-text b) (tf-batch-text c)))))

(ert-deftest tf-batch-invalid-direction ()
  (should-error (traceforge-edit-batch-replay 'repeat) :type 'user-error))

(ert-deftest tf-batch-invalid-document ()
  (should-error (traceforge-edit-batch-apply '(nil)) :type 'user-error))

(defmacro tf-batch-refuse (name edits &rest setup)
  "以 NAME 登記一例，SETUP 後拒絕第二份文件的 EDITS。"
  (declare (indent 2))
  `(ert-deftest ,(intern (format "tf-batch-refuse-%s" name)) ()
     (tf-batch-test
       (let ((plan (list (tf-batch-doc a '(1 2 "a" "X")) (apply #'tf-batch-doc b ,edits))))
         ,@setup
         (should-error (traceforge-edit-batch-apply plan) :type 'user-error)
         (should (equal (tf-batch-text a) (tf-batch-text c)))
         (should-not (buffer-modified-p a))))))

(tf-batch-refuse negative '((0 1 "" "X")))
(tf-batch-refuse end '((9 10 "" "X")))
(tf-batch-refuse reversed '((2 1 "" "X")))
(tf-batch-refuse wrong-text '((5 7 "甲😁" "!")))
(tf-batch-refuse malformed '((1 2 "a" nil)))
(tf-batch-refuse overlap '((2 4 "bc" "") (1 3 "ab" "")))
(tf-batch-refuse nested '((1 4 "abc" "") (2 2 "" "!")))
(tf-batch-refuse duplicate '((1 2 "a" "x"))
  (push (tf-batch-doc b '(4 4 "" "y")) plan))
(tf-batch-refuse alias '((1 2 "a" "x"))
  (with-current-buffer b (setq buffer-file-name (upcase (buffer-file-name a))))
  (setf (traceforge-batch-document-file (cadr plan)) (buffer-file-name b)))
(tf-batch-refuse renamed '((1 2 "a" "x"))
  (setf (traceforge-batch-document-file (cadr plan)) (buffer-file-name c)))
(tf-batch-refuse closed '((1 2 "a" "x")) (kill-buffer b))
(tf-batch-refuse readonly '((1 2 "a" "x")) (with-current-buffer b (setq buffer-read-only t)))
(tf-batch-refuse undo-disabled '((1 2 "a" "x")) (buffer-disable-undo b))
(tf-batch-refuse disk '((1 2 "a" "x"))
  (set-file-times (buffer-file-name b) (time-subtract (current-time) 90)))
(tf-batch-refuse missing '((1 2 "a" "x")) (delete-file (buffer-file-name b)))
(tf-batch-refuse stale '((1 2 "a" "x"))
  (with-current-buffer b (insert "x") (delete-region 1 2)))
(tf-batch-refuse indirect '((1 2 "a" "x"))
  (let ((child (make-indirect-buffer b (generate-new-buffer-name " indirect"))))
    (with-current-buffer child (setq buffer-file-name (buffer-file-name b)))
    (setf (traceforge-batch-document-buffer (cadr plan)) child)))

(ert-deftest tf-batch-stale-repeat ()
  (tf-batch-test
    (let ((plan (list (tf-batch-doc a '(1 1 "" "x")))))
      (should (traceforge-edit-batch-apply plan))
      (should-error (traceforge-edit-batch-apply plan) :type 'user-error)
      (should (equal "xabc\n甲😀丁\n" (buffer-string))))))

(ert-deftest tf-batch-reentrant ()
  (tf-batch-test
    (let (attempted)
      (add-hook 'before-change-functions
                (lambda (&rest _)
                  (setq attempted (should-error (traceforge-edit-batch-apply nil) :type 'user-error)))
                nil t)
      (tf-batch-pair a b)
      (should attempted))))

(defun tf-batch-snapshot (buffers)
  "記下 BUFFERS 的文字、修改狀態和復原紀錄。"
  (mapcar (lambda (buf)
            (with-current-buffer buf (list (buffer-string) (buffer-modified-p) (copy-tree buffer-undo-list))))
          buffers))

(defun tf-batch-interrupt (buffers signal-name)
  "第二份文件已變動時引發 SIGNAL-NAME，核對 BUFFERS 保留原狀。"
  (let ((fired nil))
    (with-current-buffer (car buffers) (goto-char (point-max)) (insert "未存") (undo-boundary))
    (with-current-buffer (cadr buffers)
      (add-hook 'after-change-functions
                (lambda (&rest _)
                  (unless fired (setq fired t) (signal signal-name '("第二份中斷"))))
                nil t))
    (let ((before (tf-batch-snapshot buffers))
          (plan (mapcar (lambda (buf) (tf-batch-doc buf '(1 2 "a" "改"))) buffers)))
      (should (eq signal-name
                  (condition-case err (traceforge-edit-batch-apply plan) ((quit error) (car err)))))
      (should fired)
      (should (equal before (tf-batch-snapshot buffers))))))

(ert-deftest tf-batch-failure ()
  (tf-batch-test (tf-batch-interrupt (list a b c) 'error)))

(ert-deftest tf-batch-quit ()
  (tf-batch-test (tf-batch-interrupt (list a b c) 'quit)))

(defun tf-batch-operation (a b kind)
  "在 A 觸發連同 B 的整批操作 KIND。"
  (with-current-buffer a
    (if (eq kind 'apply)
        (tf-batch-pair a b)
      (should (traceforge-edit-batch-replay kind)))))

(defun tf-batch-digest-quit (a b kind)
  "在 KIND 處理 B 的新摘要時取消，核對 A 與 B 的狀態和重試。"
  (when (eq kind 'undo) (tf-batch-pair a b))
  (let ((original (symbol-function 'buffer-hash))
        (before (tf-batch-snapshot (list a b)))
        (target (if (eq kind 'undo) "abc" "YY")) fired)
    (cl-letf (((symbol-function 'buffer-hash)
               (lambda (&optional buf)
                 (let ((current (or buf (current-buffer))))
                   (when (and (eq current b) (string-prefix-p target (tf-batch-text b)))
                     (setq fired t)
                     (signal 'quit nil)))
                 (funcall original buf))))
      (should (eq 'cancel
                  (condition-case nil (tf-batch-operation a b kind) (quit 'cancel)))))
    (should fired)
    (should (equal before (tf-batch-snapshot (list a b))))
    (tf-batch-operation a b kind)
    (should (string-prefix-p target (tf-batch-text b)))
    (should (string-prefix-p (if (eq kind 'undo) "abc" "XX") (tf-batch-text a)))))

(ert-deftest tf-batch-cancel-apply-digest ()
  (tf-batch-test (tf-batch-digest-quit a b 'apply)))

(ert-deftest tf-batch-cancel-undo-digest ()
  (tf-batch-test (tf-batch-digest-quit a b 'undo)))

(defun tf-batch-accept-quit (a b kind)
  "在接受 KIND 修改的瞬間要求取消，再從 B 撤回 A 和 B 的修改。"
  (unless (eq kind 'apply) (tf-batch-pair a b))
  (when (eq kind 'redo) (tf-batch-operation a b 'undo))
  (let ((original (symbol-function 'accept-change-group)) fired)
    (unwind-protect
        (cl-letf (((symbol-function 'accept-change-group)
                   (lambda (handle)
                     (funcall original handle)
                     (setq fired t quit-flag t))))
          (condition-case nil (tf-batch-operation a b kind) (quit nil)))
      (setq quit-flag nil))
    (should fired))
  (tf-batch-operation b a (if (eq kind 'undo) 'redo 'undo))
  (should (equal (if (eq kind 'undo) "XXbc\n甲😀丁\n" "abc\n甲😀丁\n") (tf-batch-text a)))
  (should (equal (if (eq kind 'undo) "YYbc\n甲😀丁\n" "abc\n甲😀丁\n") (tf-batch-text b))))

(ert-deftest tf-batch-cancel-apply-accepted ()
  (tf-batch-test (tf-batch-accept-quit a b 'apply)))

(ert-deftest tf-batch-cancel-undo-accepted ()
  (tf-batch-test (tf-batch-accept-quit a b 'undo)))

(ert-deftest tf-batch-cancel-redo-accepted ()
  (tf-batch-test (tf-batch-accept-quit a b 'redo)))

(ert-deftest tf-batch-roundtrip ()
  (tf-batch-test
    (tf-batch-pair a b)
    (with-current-buffer b (should (traceforge-edit-batch-replay 'undo)))
    (should (equal (tf-batch-text c) (buffer-string)))
    (should (equal (tf-batch-text c) (tf-batch-text b)))
    (should (traceforge-edit-batch-replay 'redo))
    (should (equal "XXbc\n甲😀丁\n" (buffer-string)))
    (should (equal "YYbc\n甲😀丁\n" (tf-batch-text b)))
    (should (traceforge-edit-batch-replay 'undo))
    (should (equal (tf-batch-text c) (buffer-string)))
    (should (equal (tf-batch-text c) (tf-batch-text b)))))

(ert-deftest tf-batch-save-undo ()
  (tf-batch-test
    (tf-batch-pair a b)
    (with-current-buffer b (save-buffer))
    (tf-batch-cycle a 'undo)
    (should (equal (tf-batch-text c) (tf-batch-text b)))
    (should (buffer-modified-p b))
    (should-not (buffer-modified-p a))))

(ert-deftest tf-batch-newer-in-other ()
  (tf-batch-test
    (tf-batch-pair a b)
    (with-current-buffer b (insert "新") (undo-boundary))
    (let ((reason (should-error (traceforge-edit-batch-replay 'undo) :type 'user-error)))
      (should (string-match-p "乙.txt.*先復原\\|先復原.*乙.txt" (error-message-string reason))))
    (should (equal "XXbc\n甲😀丁\n" (buffer-string)))
    (tf-batch-cycle b 'undo)
    (tf-batch-cycle a 'undo)
    (should (equal (tf-batch-text c) (tf-batch-text b)))
    (should (equal (tf-batch-text c) (tf-batch-text a)))))

(ert-deftest tf-batch-two-steps ()
  (tf-batch-test
    (tf-batch-pair a b)
    (should (traceforge-edit-batch-apply (list (tf-batch-doc b '(1 3 "YY" "zz"))
                                               (tf-batch-doc c '(1 2 "a" "C")))))
    (tf-batch-cycle c 'undo)
    (tf-batch-cycle a 'undo)
    (should (equal "abc\n甲😀丁\n" (tf-batch-text b)))
    (tf-batch-cycle b 'redo)
    (should (equal "XXbc\n甲😀丁\n" (tf-batch-text a)))
    (tf-batch-cycle c 'redo)
    (should (equal "zzbc\n甲😀丁\n" (tf-batch-text b)))
    (should (equal "Cbc\n甲😀丁\n" (tf-batch-text c)))))

(ert-deftest tf-batch-block-redo ()
  (tf-batch-test
    (tf-batch-pair a b)
    (tf-batch-cycle a 'undo)
    (with-current-buffer b (insert "新"))
    (should-error (traceforge-edit-batch-replay 'redo) :type 'user-error)
    (should (equal (tf-batch-text c) (buffer-string)))))

(defmacro tf-batch-block (name reason &rest action)
  "登記一例，ACTION 後從同批的另一份文件操作時提示 REASON。"
  (declare (indent 2))
  `(ert-deftest ,(intern (format "tf-batch-block-%s" name)) ()
     (tf-batch-test
       (tf-batch-pair a b)
       (with-current-buffer b ,@action)
       (let ((msg (error-message-string
                   (should-error (traceforge-edit-batch-replay 'undo) :type 'user-error))))
         (should (string-match-p "乙.txt" msg))
         (should (string-match-p ,reason msg)))
       (should (equal "XXbc\n甲😀丁\n" (buffer-string))))))

(tf-batch-block missing "無法再" (set-buffer-modified-p nil) (kill-buffer))
(tf-batch-block reloaded "無法再" (revert-buffer t t))
(tf-batch-block purged "無法再" (setq buffer-undo-list nil))
(tf-batch-block moved "改名" (setq buffer-file-name (buffer-file-name c)))
(tf-batch-block protected "唯讀" (setq buffer-read-only t))
(tf-batch-block external "磁碟" (set-file-times buffer-file-name (time-subtract (current-time) 90)))
(tf-batch-block changed "內容" (with-silent-modifications (insert "改")))

(ert-deftest tf-batch-windows ()
  (tf-batch-test
    (let ((first (selected-window)) (second (split-window-right)))
      (set-window-buffer second b)
      (set-window-start first 5)
      (set-window-start second 5)
      (set-window-point first 6)
      (set-window-point second 3)
      (should (traceforge-edit-batch-apply
               (list (tf-batch-doc a '(1 4 "abc" "A")) (tf-batch-doc b '(2 4 "bc" "123")))))
      (should (eq first (selected-window)))
      (should (equal '(3 4 6 2) (list (window-start first) (window-point first)
                                       (window-start second) (window-point second))))
      (tf-batch-cycle a 'undo)
      (should (equal '(5 6 5 2) (list (window-start first) (window-point first)
                                       (window-start second) (window-point second))))
      (tf-batch-cycle b 'redo)
      (should (equal '(3 4 6 2) (list (window-start first) (window-point first)
                                       (window-start second) (window-point second)))))))

(ert-deftest tf-batch-replay-narrowed ()
  (tf-batch-test
    (tf-batch-pair a b)
    (with-current-buffer b (narrow-to-region 6 10))
    (tf-batch-cycle a 'undo)
    (with-current-buffer b
      (should (= 5 (point-min)))
      (should (equal "甲😀丁\n" (buffer-string))))))

(ert-deftest tf-batch-rollback-undo ()
  (tf-batch-test
    (tf-batch-pair a b)
    (let ((before (tf-batch-snapshot (list a b))) fired)
      (with-current-buffer b
        (add-hook 'before-change-functions
                  (lambda (&rest _) (unless fired (setq fired t) (error "拒絕復原"))) nil t))
      (should-error (traceforge-edit-batch-replay 'undo))
      (should fired)
      (should (equal before (tf-batch-snapshot (list a b))))
      (should (traceforge-edit-batch-replay 'undo))
      (should (equal (tf-batch-text a) (tf-batch-text c)))
      (should (equal (tf-batch-text b) (tf-batch-text c))))))

(ert-deftest tf-batch-rollback-redo ()
  (tf-batch-test
    (tf-batch-pair a b)
    (tf-batch-cycle a 'undo)
    (let ((before (tf-batch-snapshot (list a b))) fired)
      (with-current-buffer b
        (add-hook 'before-change-functions
                  (lambda (&rest _) (unless fired (setq fired t) (error "拒絕重做"))) nil t))
      (should-error (traceforge-edit-batch-replay 'redo))
      (should fired)
      (should (equal before (tf-batch-snapshot (list a b))))
      (should (traceforge-edit-batch-replay 'redo))
      (should (equal "XXbc\n甲😀丁\n" (tf-batch-text a)))
      (should (equal "YYbc\n甲😀丁\n" (tf-batch-text b))))))
