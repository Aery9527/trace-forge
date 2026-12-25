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

(defun tf-batch-many (buf count)
  "建立 BUF 的 COUNT 筆有效修改，含同位插入、取代、刪除及檔尾插入。"
  (apply #'tf-batch-doc buf
         (append (make-list (- count 4) '(1 1 "" "x"))
                 '((1 1 "" "一") (1 2 "a" "二") (2 3 "b" "") (9 9 "" "!")))))

(defun tf-batch-many-text (count)
  "回傳 COUNT 筆修改後的完整文字。"
  (concat (make-string (- count 4) ?x) "一二c\n甲😀丁\n!"))

(ert-deftest tf-batch-preview-order ()
  "預覽亂序修改、同位插入與取代，原文及新文字的屬性都不帶入。"
  (tf-batch-test
    (put-text-property 2 3 'face 'bold)
    (let* ((doc (tf-batch-doc a '(9 9 "" "尾") '(6 7 "😀" "字") '(1 2 "a" "甲")
                              (list 1 1 "" (propertize "先" 'face 'italic)) '(1 1 "" "後")))
           (preview (traceforge-edit-batch-preview doc)))
      (should (equal-including-properties preview "先後甲bc\n甲字丁\n尾"))
      (should (equal '(1 . 5) (traceforge-edit-batch-apply (list doc))))
      (should (equal preview (tf-batch-text a))))))

(ert-deftest tf-batch-preview-narrow ()
  "讀取未儲存的全文，保留縮限、選區、原文、修改序號及歷史。"
  (tf-batch-test
    (goto-char (point-max))
    (insert "草稿")
    (narrow-to-region 2 6)
    (goto-char 3)
    (push-mark 5 t t)
    (let ((state (tf-batch-view (list a))) (tick (buffer-modified-tick))
          (doc (tf-batch-doc a '(1 2 "a" "A") '(10 11 "稿" "圖"))))
      (with-current-buffer b
        (should (equal "Abc\n甲😀丁\n草圖" (traceforge-edit-batch-preview doc)))
        (should (eq (current-buffer) b)))
      (should (equal state (tf-batch-view (list a))))
      (should (equal (list (point-min) (point-max)) '(2 6)))
      (should (= tick (buffer-modified-tick)))
      (should (equal (tf-batch-text a) "abc\n甲😀丁\n草稿")))))

(ert-deftest tf-batch-preview-unchanged ()
  "無修改和相同文字都傳回無屬性原文，預覽不占用整批操作。"
  (tf-batch-test
    (put-text-property 1 2 'face 'italic)
    (let ((state (tf-batch-view (list a))))
      (dolist (doc (list (tf-batch-doc a) (tf-batch-doc a '(1 2 "a" "a"))))
        (should (equal-including-properties "abc\n甲😀丁\n" (traceforge-edit-batch-preview doc))))
      (should-not traceforge-edit-batch--busy)
      (should (equal state (tf-batch-view (list a)))))))

(ert-deftest tf-batch-preview-limit ()
  "跨過合併門檻的前後都不觸發全域與來源掛鉤，結果與實際套用相同。"
  (dolist (count '(31 32))
    (tf-batch-test
      (let ((doc (tf-batch-many a count)) (calls 0) preview
            (before (default-value 'before-change-functions))
            (after (default-value 'after-change-functions)))
        (add-hook 'before-change-functions (lambda (&rest _) (cl-incf calls)) nil t)
        (add-hook 'after-change-functions (lambda (&rest _) (cl-incf calls)) nil t)
        (unwind-protect
            (progn
              (set-default 'before-change-functions (cons (lambda (&rest _) (cl-incf calls)) before))
              (set-default 'after-change-functions (cons (lambda (&rest _) (cl-incf calls)) after))
              (setq preview (traceforge-edit-batch-preview doc)))
          (set-default 'before-change-functions before)
          (set-default 'after-change-functions after))
        (should (zerop calls))
        (should (equal-including-properties (tf-batch-many-text count) preview))
        (traceforge-edit-batch-apply (list doc))
        (should (> calls 0))
        (should (equal preview (tf-batch-text a)))))))

(ert-deftest tf-batch-preview-reject ()
  "只收單份文件。重疊、原文不符或唯讀時拒絕。"
  (tf-batch-test
    (let ((state (tf-batch-view (list a))))
      (dolist (bad (list (list (tf-batch-doc a)) (tf-batch-doc a '(1 2 "b" "B"))
                         (tf-batch-doc a '(1 3 "ab" "x") '(2 3 "b" "y"))))
        (should-error (traceforge-edit-batch-preview bad) :type 'user-error))
      (let ((buffer-read-only t))
        (should-error (traceforge-edit-batch-preview (tf-batch-doc a)) :type 'user-error))
      (should (equal state (tf-batch-view (list a)))))))

(ert-deftest tf-batch-preview-recheck ()
  "預覽後另有輸入，舊文件不能再預覽或直接套用。"
  (tf-batch-test
    (let ((doc (tf-batch-doc a '(1 2 "a" "A"))))
      (should (string-prefix-p "A" (traceforge-edit-batch-preview doc)))
      (goto-char (point-max))
      (insert "新")
      (let ((state (tf-batch-view (list a))))
        (should-error (traceforge-edit-batch-preview doc) :type 'user-error)
        (should-error (traceforge-edit-batch-apply (list doc)) :type 'user-error)
        (should (equal state (tf-batch-view (list a))))))))

(ert-deftest tf-batch-preview-interrupt ()
  "副本寫入中斷時釋放副本，保留來源，傳回原本的錯誤或中止。"
  (dolist (kind '(error quit))
    (tf-batch-test
      (let ((state (tf-batch-view (list a))) temp caught)
        (cl-letf (((symbol-function 'traceforge-edit-batch--replace)
                   (lambda (_)
                     (setq temp (current-buffer))
                     (should-not (memq temp (list a b c)))
                     (should (eq buffer-undo-list t))
                     (should-not traceforge-edit-batch--busy)
                     (insert "部分修改")
                     (signal kind '("中斷")))))
          (condition-case err
              (traceforge-edit-batch-preview (tf-batch-doc a '(1 2 "a" "字")))
            ((error quit) (setq caught err))))
        (should (equal caught (list kind "中斷")))
        (should (bufferp temp))
        (should-not (buffer-live-p temp))
        (should (equal state (tf-batch-view (list a))))))))

(ert-deftest tf-batch-combined-limit ()
  "只計入實際修改，31 筆即使加上一筆未變動的修改也不合併。"
  (tf-batch-test
    (let ((doc (tf-batch-many a 31)) (before 0) (after 0))
      (push '(5 6 "甲" "甲") (traceforge-batch-document-edits doc))
      (add-hook 'before-change-functions (lambda (&rest _) (cl-incf before)) nil t)
      (add-hook 'after-change-functions (lambda (&rest _) (cl-incf after)) nil t)
      (should (equal '(1 . 31) (traceforge-edit-batch-apply (list doc))))
      (should (equal (buffer-string) (tf-batch-many-text 31)))
      (should (> before 1))
      (should (= before after)))))

(ert-deftest tf-batch-combined-cycle ()
  "32 筆一次通知。套用、復原、重做與再復原的範圍、長度與全文都正確。"
  (tf-batch-test
    (let ((doc (tf-batch-many a 32)) (original (buffer-string))
          (changed (tf-batch-many-text 32)) seen)
      (add-hook 'before-change-functions (lambda (beg end) (push (list beg end) seen)) nil t)
      (add-hook 'after-change-functions (lambda (beg end len) (push (list beg end len) seen)) nil t)
      (dolist (op '(apply undo redo undo))
        (setq seen nil)
        (if (eq op 'apply)
            (should (equal '(1 . 32) (traceforge-edit-batch-apply (list doc))))
          (tf-batch-cycle a op))
        (if (eq op 'undo)
            (progn
              (should (equal (buffer-string) original))
              (should (equal (reverse seen) '((1 38) (1 9 37)))))
          (should (equal (buffer-string) changed))
          (should (equal (reverse seen) '((1 9) (1 38 8)))))))))

(ert-deftest tf-batch-combined-inside ()
  "只通知首末修改之間，原縮小範圍、標記、選區與捲動跟隨原文。"
  (tf-batch-test
    (let ((transient-mark-mode t) (pos (copy-marker 6))
          (doc (apply #'tf-batch-doc a '(7 8 "丁" "末") (make-list 31 '(2 2 "" "x"))))
          seen)
      (narrow-to-region 5 8)
      (goto-char 6)
      (push-mark 7 t t)
      (set-window-start (selected-window) 5)
      (add-hook 'after-change-functions (lambda (&rest args) (push args seen)) nil t)
      (traceforge-edit-batch-apply (list doc))
      (should (equal seen '((2 39 6))))
      (should (equal (buffer-string) "甲😀末"))
      (should (= (point) (marker-position pos) 37))
      (should (= (mark) 38))
      (should (use-region-p))
      (should (= (window-start) 36))
      (set-marker pos nil))))

(defun tf-batch-fault (location kind)
  "在 LOCATION 第一次被呼叫時觸發 KIND，驗證文字、歷史與掛鉤都完整還原。"
  (tf-batch-test
    (goto-char (point-max))
    (insert "草稿")
    (undo-boundary)
    (let* ((before (tf-batch-snapshot (list a))) fired
           (fail (lambda (&rest _)
                   (unless fired (setq fired t) (signal kind '("中止寫入")))))
           (doc (tf-batch-many a 32))
           (write (symbol-function 'insert-before-markers)) (calls 0))
      (unless (eq location 'middle) (add-hook location fail nil t))
      (let ((hooks (list (copy-sequence before-change-functions) (copy-sequence after-change-functions))))
        (cl-letf (((symbol-function 'insert-before-markers)
                   (lambda (&rest args)
                     (when (and (eq location 'middle) (= 5 (cl-incf calls))) (funcall fail))
                     (apply write args))))
          (should (eq kind (condition-case err (traceforge-edit-batch-apply (list doc))
                             ((error quit) (car err))))))
        (should fired)
        (should (equal before (tf-batch-snapshot (list a))))
        (should (equal hooks (list before-change-functions after-change-functions)))))))

(ert-deftest tf-batch-combined-error ()
  "合併寫入前、中、後出錯時還原。"
  (dolist (at '(before-change-functions middle after-change-functions))
    (tf-batch-fault at 'error)))

(ert-deftest tf-batch-combined-quit ()
  "合併寫入前、中、後中止時還原。"
  (dolist (at '(before-change-functions middle after-change-functions))
    (tf-batch-fault at 'quit)))

(defun tf-batch-view (buffers)
  "記下 BUFFERS 的內容、歷史與可見位置。"
  (list (tf-batch-snapshot buffers)
        (mapcar (lambda (buf)
                  (let ((win (get-buffer-window buf)))
                    (with-current-buffer buf
                      (list (window-point win) (window-start win) (point) (mark t) mark-active))))
                buffers)))

(defun tf-batch-persistent (phase kind size)
  "讓最後一份文件在 PHASE 每次都發出 KIND。SIZE 為空時只修改第一份文件 32 處。"
  (tf-batch-test
    (when size (set-window-buffer (split-window-right) b))
    (let* ((buffers (if size (list a b) (list a)))
           (last (car (last buffers)))
           (apply-batch (lambda ()
                          (traceforge-edit-batch-apply
                           (mapcar (lambda (buf) (tf-batch-many buf (or size 32))) buffers))))
           (act (lambda () (if (eq phase 'apply) (funcall apply-batch)
                             (traceforge-edit-batch-replay phase))))
           (fail (lambda (&rest _) (signal kind '("掛鉤持續失敗"))))
           seen)
      (unless (eq phase 'apply) (funcall apply-batch))
      (when (eq phase 'redo) (tf-batch-cycle a 'undo))
      (dolist (buf buffers)
        (let ((win (get-buffer-window buf)))
          (set-window-start win 1)
          (set-window-point win 2)
          (with-current-buffer buf (push-mark 3 t t))))
      (with-current-buffer last
        (add-hook 'after-change-functions (lambda (&rest _) (push (buffer-string) seen)) nil t)
        (add-hook 'after-change-functions fail nil t))
      (let ((before (tf-batch-view buffers)))
        (dotimes (_ 2)
          (setq seen nil)
          (should (equal (condition-case err (funcall act) ((error quit) err))
                         (list kind "掛鉤持續失敗")))
          (should (equal before (tf-batch-view buffers)))
          (should (equal (car seen) (tf-batch-text last)))))
      (with-current-buffer last
        (should (memq fail after-change-functions))
        (remove-hook 'after-change-functions fail t))
      (should (funcall act))
      (dolist (buf buffers)
        (should (equal (tf-batch-text buf)
                       (if (eq phase 'undo) (tf-batch-text c) (tf-batch-many-text (or size 32))))))
      (deactivate-mark)
      (let ((other (if (eq phase 'undo) 'redo 'undo)))
        (tf-batch-cycle a other)
        (tf-batch-cycle a (if (eq other 'redo) 'undo 'redo)))
      (should (equal (tf-batch-text a)
                     (if (eq phase 'undo) (tf-batch-text c) (tf-batch-many-text (or size 32))))))))

(ert-deftest tf-batch-combined-persistent-apply ()
  "持續報錯或中止不損壞套用前的單檔與跨檔紀錄。"
  (dolist (kind '(error quit))
    (dolist (size '(nil 32 31)) (tf-batch-persistent 'apply kind size))))

(ert-deftest tf-batch-combined-persistent-undo ()
  "跨檔復原的掛鉤持續報錯或中止，仍可完整回復並重試。"
  (dolist (kind '(error quit))
    (dolist (size '(32 31)) (tf-batch-persistent 'undo kind size))))

(ert-deftest tf-batch-combined-persistent-redo ()
  "跨檔重做的掛鉤持續報錯或中止，仍可完整回復並重試。"
  (dolist (kind '(error quit))
    (dolist (size '(32 31)) (tf-batch-persistent 'redo kind size))))

(defun tf-batch-hooks (name local)
  "在第二份文件的 NAME 報錯。LOCAL 指定使用區域掛鉤。"
  (tf-batch-test
    (let* ((original (default-value name))
           (fail (lambda (&rest _) (when (eq b (current-buffer)) (error "拒絕修改"))))
           (global (if local original (cons fail original)))
           (apply-batch (lambda ()
                          (traceforge-edit-batch-apply (list (tf-batch-many a 32) (tf-batch-many b 31)))))
           (before (tf-batch-snapshot (list a b))))
      (with-current-buffer a
        (set-syntax-table (copy-syntax-table))
        (modify-syntax-entry ?b "\"")
        (should (nth 3 (syntax-ppss 3))))
      (with-current-buffer b
        (kill-local-variable name)
        (when local (add-hook name fail nil t)))
      (with-current-buffer c (kill-local-variable name))
      (unwind-protect
          (progn
            (set-default name global)
            (dotimes (_ 2)
              (should (equal "拒絕修改" (error-message-string (should-error (funcall apply-batch)))))
              (should (equal before (tf-batch-snapshot (list a b))))
              (should (equal global (default-value name)))
              (should (eq local (local-variable-p name b)))
              (should (memq fail (buffer-local-value name b)))
              (should (equal global (buffer-local-value name c)))
              (should (nth 3 (syntax-ppss 3)))))
        (set-default name original))
      (when local (with-current-buffer b (remove-hook name fail t)))
      (should (equal '(2 . 63) (funcall apply-batch))))))

(ert-deftest tf-batch-combined-hooks ()
  "原生變更通知清空報錯掛鉤後，區域與全域掛鉤都能還原。"
  (dolist (name '(before-change-functions after-change-functions))
    (dolist (local '(t nil)) (tf-batch-hooks name local))))

(ert-deftest tf-batch-combined-cleanup ()
  "取消一份文件時出錯，仍會處理其餘文件並釋放標記。"
  (tf-batch-test
    (let ((windows (symbol-function 'traceforge-edit-batch--windows))
          (cancel (symbol-function 'cancel-change-group))
          markers attempts)
      (cl-letf (((symbol-function 'traceforge-edit-batch--windows)
                 (lambda (buffers)
                   (let ((positions (funcall windows buffers)))
                     (setq markers (seq-filter #'markerp (apply #'append positions)))
                     positions)))
                ((symbol-function 'cancel-change-group)
                 (lambda (handle)
                   (push (caar handle) attempts)
                   (funcall cancel handle)
                   (when (eq (caar handle) a) (error "取消失敗")))))
        (let ((err (should-error (traceforge-edit-batch--atomic
                                  (list a b) (lambda () (error "初始錯誤"))))))
          (should (equal "初始錯誤" (error-message-string err)))))
      (should (equal (nreverse attempts) (list a b)))
      (should markers)
      (should-not (seq-some #'marker-buffer markers))
      (should-not traceforge-edit-batch--busy)
      (tf-batch-pair a b))))

(defun tf-batch-replay-gc (buffer direction)
  "跨檔重播中在 BUFFER 的一半修改完成時回收，核對 DIRECTION。"
  (let ((original (symbol-function 'undo--wrap-and-run-primitive-undo)) called)
    (cl-letf (((symbol-function 'undo--wrap-and-run-primitive-undo)
               (lambda (beg end items)
                 (let ((copy (copy-sequence items)))
                   (when (eq (current-buffer) buffer)
                     (let ((tail (nthcdr (/ (length copy) 2) copy)))
                       (push (list 'apply (lambda () (setq called t) (garbage-collect))) (cdr tail))))
                   (funcall original beg end copy)))))
      (tf-batch-cycle buffer direction))
    (should called)))

(ert-deftest tf-batch-combined-cross ()
  "同批文件各自判斷門檻。跨檔受阻不動，回收後仍能整批復原與重做。"
  (tf-batch-test
    (let ((undo-limit 128) (undo-strong-limit 256) (undo-outer-limit nil)
          (left 0) (right 0))
      (add-hook 'after-change-functions (lambda (&rest _) (cl-incf left)) nil t)
      (with-current-buffer b
        (add-hook 'after-change-functions (lambda (&rest _) (cl-incf right)) nil t))
      (should (equal '(2 . 63) (traceforge-edit-batch-apply
                                 (list (tf-batch-many a 32) (tf-batch-many b 31)))))
      (should (= left 1))
      (should (> right 1))
      (let ((before (tf-batch-snapshot (list a b))))
        (with-current-buffer b (setq buffer-read-only t))
        (should-error (traceforge-edit-batch-replay 'undo) :type 'user-error)
        (should (equal before (tf-batch-snapshot (list a b))))
        (with-current-buffer b (setq buffer-read-only nil)))
      (tf-batch-replay-gc a 'undo)
      (should (equal (tf-batch-text a) (tf-batch-text c)))
      (should (equal (tf-batch-text b) (tf-batch-text c)))
      (tf-batch-replay-gc a 'redo)
      (should (equal (tf-batch-text a) (tf-batch-many-text 32)))
      (should (equal (tf-batch-text b) (tf-batch-many-text 31))))))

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
