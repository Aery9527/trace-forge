;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-git-query)
(require 'traceforge-run-console)

(defconst tf-gq-lab (file-name-directory (getenv "TF_ERT_LOG")))
(defconst tf-gq-source (expand-file-name "lisp" tf-gq-lab))
(defconst tf-gq-main "專案 [A] 😀")
(defconst tf-gq-name "新 [A] 😀.txt")
(defconst tf-gq-slow "slow")
(defconst tf-gq-empty (getenv "TF_OID_empty"))
(defconst tf-gq-limit 1048576)
(defconst tf-gq-header (concat "# branch.oid " tf-gq-empty "\0# branch.head main\0"))
(defconst tf-gq-record "1 .M N... 100644 100644 100644 ")
(defconst tf-gq-invalid "格式")
(defconst tf-gq-marker (expand-file-name "marker" tf-gq-lab))
(defconst tf-gq-hold (expand-file-name "hold" tf-gq-lab))
(defvar tf-gq-root nil)
(defvar tf-gq-token nil)
(defvar tf-gq-locations nil)
(defvar tf-gq-replies nil)

(defmacro tf-gq-with (folder &rest body)
  "只替換工作台根目錄、信任狀態及記錄來源，以 FOLDER 模擬目前專案。"
  (declare (indent 1))
  `(let* ((tf-gq-root (file-name-as-directory (expand-file-name ,folder tf-gq-lab)))
          (tf-gq-token (list t)) (tf-gq-locations (list (cons tf-gq-root 'trusted)))
          (tf-gq-replies nil) (process-environment (copy-sequence process-environment))
          (before (process-list)) (hooks traceforge-trust-ui-session-hook))
     (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () tf-gq-root))
               ((symbol-function 'traceforge-trust-ui-session) (lambda () tf-gq-token))
               ((symbol-function 'traceforge-trust-locations) (lambda () tf-gq-locations)))
       ,@body
       (should (equal hooks traceforge-trust-ui-session-hook))
       (should-not (seq-some (lambda (timer) (eq (timer--function timer) #'traceforge-git-query--timeout))
                             timer-list))
       (should-not (seq-filter #'process-live-p (seq-difference (process-list) before))))))

(defun tf-gq-reply (data reason)
  "保留 DATA 與 REASON，檢查只通知一次。"
  (push (cons data reason) tf-gq-replies))

(defun tf-gq-start (&optional oid)
  "啟動清單或 OID 查詢。"
  (if oid (traceforge-git-query-blob tf-gq-source oid #'tf-gq-reply)
    (traceforge-git-query-status tf-gq-source #'tf-gq-reply)))

(defun tf-gq-wait (done)
  "最多八秒等候 DONE 成立。"
  (let ((deadline (+ (float-time) 8)))
    (while (and (not (funcall done)) (< (float-time) deadline))
      (accept-process-output nil 0.01))
    (should (funcall done))))

(defun tf-gq-result (&optional failure)
  "等候唯一一次結果，預期失敗時核對 FAILURE。"
  (tf-gq-wait (lambda () tf-gq-replies))
  (should (length= tf-gq-replies 1))
  (if failure
      (progn (should-not (caar tf-gq-replies))
             (should (string-search failure (cdar tf-gq-replies))))
    (should-not (cdar tf-gq-replies))
    (caar tf-gq-replies)))

(defun tf-gq-get (&optional oid)
  "啟動查詢，取得清單或 OID 對應的內容。"
  (let ((job (tf-gq-start oid)))
    (should job)
    (should-not tf-gq-replies)
    (prog1 (tf-gq-result) (should-not (traceforge-git-query-cancel job)))))

(defun tf-gq-index ()
  "取得索引時間與內容摘要。"
  (let ((index (expand-file-name ".git/index" tf-gq-root)))
    (list (file-attribute-modification-time (file-attributes index))
          (with-temp-buffer
            (set-buffer-multibyte nil)
            (insert-file-contents-literally index)
            (secure-hash 'sha256 (current-buffer))))))

(defun tf-gq-oid (bytes &optional hash)
  "用原始 BYTES 算出預期的物件識別碼，預設 HASH 為 SHA-1。"
  (secure-hash (or hash 'sha1) (concat (format "blob %d\0" (length bytes)) bytes)))

(defun tf-gq-entry (entries path)
  "尋找 ENTRIES 中唯一的 PATH。"
  (let ((rows (seq-filter (lambda (row) (equal path (traceforge-git-entry-path row))) entries)))
    (should (length= rows 1))
    (car rows)))

(ert-deftest tf-gq-status ()
  "環境另指其他儲存庫時仍使用目前工作樹，保留索引與衝突的 ours。"
  (tf-gq-with tf-gq-main
    (let* ((index (tf-gq-index)) (entries (tf-gq-get))
           (expected (list '("both" "MM" "both") '("edit" ".M" "edit") '("index" "M." "index")
                           '("delete" "D." "delete") '("new" "A." nil) '("conflict" "UU" "ours")
                           (list tf-gq-name "R." "舊 '名稱.txt") '("--空 白😀" "??" nil))))
      (should (equal index (tf-gq-index)))
      (should (length= entries 9))
      (should (equal (traceforge-git-entry-original (tf-gq-entry entries tf-gq-name)) "舊 '名稱.txt"))
      (should (traceforge-git-entry-limited (tf-gq-entry entries "nested/")))
      (pcase-dolist (`(,path ,xy ,head) expected)
        (let ((entry (tf-gq-entry entries path)))
          (should-not (traceforge-git-entry-limited entry))
          (should (equal xy (traceforge-git-entry-xy entry)))
          (should (equal (and head (tf-gq-oid (encode-coding-string head 'utf-8-unix)))
                         (traceforge-git-entry-oid entry))))))))

(ert-deftest tf-gq-stash ()
  "使用者啟用 stash 摘要時，仍只交付變更紀錄。"
  (tf-gq-with "stash"
    (let ((rows (tf-gq-get)))
      (should (length= rows 1))
      (should (equal ".M" (traceforge-git-entry-xy (tf-gq-entry rows "file")))))))

(ert-deftest tf-gq-linked ()
  (tf-gq-with "linked" (should-not (tf-gq-get))))

(ert-deftest tf-gq-unborn ()
  (tf-gq-with "unborn"
    (let ((row (tf-gq-entry (tf-gq-get) "bytes")))
      (should-not (traceforge-git-entry-oid row))
      (should (equal "A." (traceforge-git-entry-xy row))))))

(ert-deftest tf-gq-sha256 ()
  (tf-gq-with "unborn"
    (should (equal (tf-gq-get (getenv "TF_OID_wide")) (unibyte-string 13 10 0 255)))))

(ert-deftest tf-gq-blob ()
  (tf-gq-with tf-gq-main
    (should (equal (tf-gq-get (getenv "TF_OID_all")) (apply #'unibyte-string (number-sequence 0 255))))))

(ert-deftest tf-gq-empty ()
  (tf-gq-with tf-gq-main (should (equal (tf-gq-get tf-gq-empty) ""))))

(ert-deftest tf-gq-max ()
  (tf-gq-with tf-gq-main
    (let ((bytes (tf-gq-get (getenv "TF_OID_limit"))))
      (should-not (multibyte-string-p bytes))
      (should (length= bytes tf-gq-limit))
      (should (equal (make-string tf-gq-limit 0) bytes)))))

(ert-deftest tf-gq-large ()
  (tf-gq-with tf-gq-main (tf-gq-start (getenv "TF_OID_large")) (tf-gq-result "1 MiB")))

(ert-deftest tf-gq-reject-object ()
  (dolist (oid (list (getenv "TF_OID_commit") (make-string 40 ?f)))
    (tf-gq-with tf-gq-main (tf-gq-start oid) (tf-gq-result "物件"))))

(ert-deftest tf-gq-reject-id ()
  (tf-gq-with tf-gq-main
    (dolist (oid (list "" (make-string 40 ?0) "HEAD" (make-string 40 ?G) (make-string 64 ?A) "--filters"))
      (should-error (tf-gq-start oid) :type 'user-error))))

(ert-deftest tf-gq-reject-mismatch ()
  (should-error (traceforge-git-query--verify tf-gq-empty "x") :type 'user-error))

(ert-deftest tf-gq-other-root ()
  (dolist (oid (list nil tf-gq-empty))
    (tf-gq-with "wrong" (tf-gq-start oid) (tf-gq-result "工作樹根"))))

(defun tf-gq-refuse (hint)
  "確認啟動前拒絕並指出 HINT。"
  (should (string-search hint (error-message-string (should-error (tf-gq-start) :type 'user-error))))
  (should-not tf-gq-replies))

(ert-deftest tf-gq-subdirectory ()
  (tf-gq-with (concat tf-gq-main "/sub") (tf-gq-refuse "工作樹根")))

(ert-deftest tf-gq-no-repository ()
  (tf-gq-with "lisp" (tf-gq-refuse "儲存庫")))

(ert-deftest tf-gq-no-program ()
  (tf-gq-with tf-gq-main
    (setenv "TRACEFORGE_GIT" "git.exe")
    (tf-gq-refuse "Git")))

(ert-deftest tf-gq-no-session ()
  (tf-gq-with tf-gq-main (setq tf-gq-token nil) (tf-gq-refuse "信任")))

(ert-deftest tf-gq-preview ()
  (tf-gq-with tf-gq-main (setq tf-gq-locations nil) (tf-gq-refuse "信任")))

(ert-deftest tf-gq-nested-preview ()
  (tf-gq-with tf-gq-main
    (push (cons (concat tf-gq-root "sub/") 'preview) tf-gq-locations)
    (tf-gq-refuse "預覽")))

(ert-deftest tf-gq-warning ()
  (tf-gq-with tf-gq-slow
    (should (equal "AM" (traceforge-git-entry-xy (tf-gq-entry (tf-gq-get) "file"))))))

(defun tf-gq-parse-bytes (bytes)
  "在解析測試中逐批檢查 BYTES。"
  (let ((scan (make-traceforge-git-scan :bytes bytes)))
    (while (not (traceforge-git-query--batch scan)))
    (traceforge-git-scan-rows scan)))

(defun tf-gq-parse (text)
  "將 TEXT 轉為 Git 的 UTF-8 位元組後解析。"
  (tf-gq-parse-bytes (encode-coding-string (concat tf-gq-header text) 'utf-8-unix)))

;; 與 tests/git-disk.ps1 使用相同的相對路徑，避免可比較的檔名在下一步被誤拒。
(ert-deftest tf-gq-disk-paths ()
  (dolist (name '("中文 [1] 😀.py" "sub/console.txt" "a/com12" "a/com1b" ".github/config"))
    (should (equal (traceforge-git-query--path (encode-coding-string name 'utf-8-unix)) (list name))))
  (dolist (name '("NUL" "con.py" "子目錄/Lpt².txt" "CONOUT$.log" "a/aux .txt" "a/b:stream" "a./b"
                  "a " "sub/.GiT/config" ".git" "a//b" "/a" "a\\b" "a/.." "a/" "a?"))
    (should (cdr (traceforge-git-query--path (encode-coding-string name 'utf-8-unix))))))

(ert-deftest tf-gq-limited ()
  (dolist (path '("a/../x" "a//b" "C:/a" "/a" "a\\b" ".GIT/config" "a/aux.c" "COM1" "x:$DATA"
                  "x." "a /b" "a?" "a\nb" "bad|" "nested/"))
    (let ((row (car (tf-gq-parse (concat "? " path "\0")))))
      (should (traceforge-git-entry-limited row))))
  (let ((row (car (tf-gq-parse-bytes (concat tf-gq-header "? " (unibyte-string 255 0))))))
    (should (equal (traceforge-git-entry-path row) "�"))
    (should (traceforge-git-entry-limited row))))

(ert-deftest tf-gq-modes ()
  (dolist (mode '("120000" "160000"))
    (let ((row (car (tf-gq-parse (format "1 .M N... 100644 100644 %s %s %s p\0" mode tf-gq-empty tf-gq-empty)))))
      (should (traceforge-git-entry-limited row))))
  (let ((row (car (tf-gq-parse (format "1 .M SCMU 160000 160000 160000 %s %s s\0" tf-gq-empty tf-gq-empty)))))
    (should (traceforge-git-entry-limited row))))

(ert-deftest tf-gq-type-change ()
  (dolist (fields '(".T N... 100644 100644 120000" "T. N... 120000 100644 100644"
                    ".D N... 120000 120000 000000"))
    (let ((row (car (tf-gq-parse (format "1 %s %s %s p\0" fields tf-gq-empty tf-gq-empty)))))
      (should (equal (substring fields 0 2) (traceforge-git-entry-xy row)))
      (should (traceforge-git-entry-limited row)))))

(ert-deftest tf-gq-missing-ours ()
  (let* ((zero (make-string 40 ?0))
         (raw (format "u DU N... 100644 000000 100644 100644 %s %s %s path\0"
                      tf-gq-empty zero tf-gq-empty))
         (row (car (tf-gq-parse raw))))
    (should (equal (traceforge-git-entry-xy row) "DU"))
    (should-not (traceforge-git-entry-oid row))))

(ert-deftest tf-gq-malformed ()
  (dolist (raw (list "? " "? \0" "? ok\0? no" "! file\0" "? ok\0\0" "bad\0"
                     (concat tf-gq-record "x x path\0")
                     (format "2 R. N... 100644 100644 100644 %s %s R100 n\0" tf-gq-empty tf-gq-empty)
                     (format "1 Z. N... 100644 100644 100644 %s %s n\0" tf-gq-empty tf-gq-empty)
                     (format "1 .M N... 100644 x 100644 %s %s n\0" tf-gq-empty tf-gq-empty)))
    (should (string-search tf-gq-invalid (error-message-string (should-error (tf-gq-parse raw) :type 'user-error))))))

(ert-deftest tf-gq-count ()
  (let ((rows (mapconcat (lambda (n) (format "? f%d\0" n)) (number-sequence 1 10000) "")))
    (should (length= (tf-gq-parse rows) 10000))
    (should-error (tf-gq-parse (concat rows "? extra\0")) :type 'user-error)))

(defmacro tf-gq-reserved (&rest body)
  "在主儲存庫預約查詢位置，執行 BODY 後清理。"
  (declare (indent 0))
  `(tf-gq-with tf-gq-main
     (let ((slot (traceforge-git-query-reserve)))
       (unwind-protect (progn ,@body)
         (traceforge-git-query-cancel traceforge-git-query--current)
         (traceforge-git-query-release slot)))))

(ert-deftest tf-gq-reserve-busy ()
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start)))
      (unwind-protect
          (progn
            (should-error (traceforge-git-query-reserve) :type 'user-error)
            (should (traceforge-git-query-active-p job))
            (should (length= (tf-gq-result) 9)))
        (traceforge-git-query-cancel job)))))

(ert-deftest tf-gq-reserve-exclusive ()
  (tf-gq-reserved
    (should slot)
    (should-error (traceforge-git-query-reserve) :type 'user-error)
    (should-not (traceforge-git-query-release (list t)))
    (should-error (tf-gq-start) :type 'user-error)
    (should-error (tf-gq-start tf-gq-empty) :type 'user-error)
    (should-error (traceforge-git-query-compare tf-gq-source (make-traceforge-git-entry :path "edit")
                                                #'tf-gq-reply) :type 'user-error)
    (should-error (traceforge-git-query-status tf-gq-source #'tf-gq-reply (list t)) :type 'user-error)
    (let ((job (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot)))
      (should-not (traceforge-git-query-release slot))
      (should-error (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot) :type 'user-error)
      (should-error (tf-gq-start) :type 'user-error)
      (should (traceforge-git-query-active-p job))
      (should (length= (tf-gq-result) 9))
      (should (equal (cdr (traceforge-git-query-head job)) "main")))
    (setq tf-gq-replies nil)
    (let ((job (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot)))
      (should (traceforge-git-query-cancel job))
      (should-not tf-gq-replies))
    (should-error (tf-gq-start) :type 'user-error)
    (should (traceforge-git-query-release slot))
    (should-not (traceforge-git-query-release slot))
    (should-error (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot) :type 'user-error)
    (let ((new (traceforge-git-query-reserve)))
      (unwind-protect
          (progn
            (should-not (eq slot new))
            (should-not (traceforge-git-query-release slot))
            (should-error (tf-gq-start) :type 'user-error))
        (traceforge-git-query-release new)))))

(ert-deftest tf-gq-reserve-trust ()
  (dolist (when-lost '(signal finish))
    (tf-gq-reserved
      (let ((job (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot)))
        (setq tf-gq-token nil)
        (if (eq when-lost 'signal)
            (run-hooks 'traceforge-trust-ui-session-hook)
          (traceforge-git-query--finish job '("不交付") nil))
        (should-not (traceforge-git-query-active-p job))
        (should-not (traceforge-git-query-head job))
        (traceforge-git-query--timeout job)
        (tf-gq-result "信任")
        (should-error (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot) :type 'user-error)
        (should (traceforge-git-query-release slot))))))

(ert-deftest tf-gq-reserve-during-load ()
  (tf-gq-with tf-gq-main
    (let (slot)
      (unwind-protect
          (cl-letf (((symbol-function 'traceforge-git-query-load)
                     (lambda (&rest _) (setq slot (traceforge-git-query-reserve)))))
            (should-error (tf-gq-start) :type 'user-error)
            (should slot)
            (should-not tf-gq-replies))
        (traceforge-git-query-cancel traceforge-git-query--current)
        (traceforge-git-query-release slot)))))

(ert-deftest tf-gq-reserve-launch-revoke ()
  (tf-gq-reserved
    (cl-letf (((symbol-function 'traceforge-run-console-start)
               (lambda (&rest _)
                 (setq tf-gq-token nil)
                 (run-hooks 'traceforge-trust-ui-session-hook)
                 (error "程序啟動中斷"))))
      (let ((job (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot)))
        (should job)
        (should-not (traceforge-git-query-active-p job))
        (tf-gq-result "信任")))))

(ert-deftest tf-gq-reserve-reentry ()
  (tf-gq-reserved
    (let ((job (traceforge-git-query-status tf-gq-source #'tf-gq-reply slot)))
      (traceforge-git-query--timeout job)
      (tf-gq-result "逾時"))
    (setq tf-gq-replies nil)
    (should-error (tf-gq-start) :type 'user-error)
    (traceforge-git-query-status tf-gq-source
                                 (lambda (_rows _reason)
                                   (traceforge-git-query-release slot)
                                   (tf-gq-start tf-gq-empty))
                                 slot)
    (should (equal (tf-gq-result) ""))))

(ert-deftest tf-gq-shared ()
  (tf-gq-with tf-gq-main
    (traceforge-git-query-authorize tf-gq-root tf-gq-token)
    (should-error (traceforge-git-query-authorize tf-gq-root (list t)) :type 'user-error)
    (should-error (traceforge-git-query-authorize tf-gq-lab tf-gq-token) :type 'user-error)
    (should (file-equal-p (traceforge-git-query-program tf-gq-root) (getenv "TRACEFORGE_GIT")))
    (traceforge-git-query-load tf-gq-source 'traceforge-run-console 'traceforge-run-console-prepare)
    (should-error (traceforge-git-query-load tf-gq-lab 'traceforge-run-console 'traceforge-run-console-prepare)
                  :type 'user-error)
    (let ((files (list t)) (calls 0))
      (cl-letf (((symbol-function 'traceforge-git-files-remove)
                 (lambda (item) (and (eq item files) (> (cl-incf calls) 1)))))
        (traceforge-git-query-cleanup files)
        (tf-gq-wait (lambda () (= calls 2)))
        (should-not (assq files traceforge-git-query--pending))))))

(ert-deftest tf-gq-active ()
  (tf-gq-with tf-gq-main
    (should-not (traceforge-git-query-active-p nil))
    (let ((old (tf-gq-start)))
      (should (eq t (traceforge-git-query-active-p old)))
      (let ((new (tf-gq-start tf-gq-empty)))
        (should-not (traceforge-git-query-active-p old))
        (should (traceforge-git-query-active-p new))
        (should (equal "" (tf-gq-result)))
        (should-not (traceforge-git-query-active-p new))))))

(ert-deftest tf-gq-cancel ()
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start)))
      (should (traceforge-git-query-cancel job))
      (should-not (traceforge-git-query-cancel job))
      (accept-process-output nil 0.05)
      (should-not tf-gq-replies))))

(ert-deftest tf-gq-console-source ()
  "主控台缺少或與既有模組來自不同位置時，保留原查詢。"
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start tf-gq-empty))
          (other (make-temp-file (expand-file-name "other-" tf-gq-lab) t))
          (name "traceforge-run-console.el"))
      (unwind-protect
          (progn
            (dolist (message '("找不到" "來源不符"))
              (when (equal message "來源不符")
                (copy-file (expand-file-name name tf-gq-source) (expand-file-name name other)))
              (should (string-search message
                                     (error-message-string
                                      (should-error (traceforge-git-query-status other #'tf-gq-reply)
                                                    :type 'user-error))))
              (should (traceforge-git-query-active-p job)))
            (should (equal (tf-gq-result) "")))
        (traceforge-git-query-cancel traceforge-git-query--current)))))

(ert-deftest tf-gq-replace ()
  (tf-gq-with tf-gq-main
    (let ((old (tf-gq-start)))
      (should (tf-gq-start tf-gq-empty))
      (should-not (traceforge-git-query-cancel old))
      (should (equal (tf-gq-result) "")))))

(ert-deftest tf-gq-session ()
  (tf-gq-with tf-gq-main
    (tf-gq-start)
    (setq tf-gq-token (list t))
    (run-hooks 'traceforge-trust-ui-session-hook)
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-settings-changed ()
  (tf-gq-with tf-gq-main
    (tf-gq-start)
    (setq tf-gq-locations nil)
    (tf-gq-wait (lambda () (not traceforge-trust-ui-session-hook)))
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-timeout ()
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start)))
      (traceforge-git-query--timeout job)
      (traceforge-git-query--timeout job)
      (tf-gq-result "逾時"))))

(ert-deftest tf-gq-reenter ()
  (tf-gq-with tf-gq-main
    (traceforge-git-query-status tf-gq-source (lambda (_rows _reason) (tf-gq-start tf-gq-empty)))
    (should (equal "" (tf-gq-result)))))

(ert-deftest tf-gq-handler-failure ()
  (tf-gq-with tf-gq-main
    (traceforge-git-query-blob tf-gq-source tf-gq-empty
                               (lambda (data reason) (tf-gq-reply data reason) (error "回呼報錯")))
    (should (equal "" (tf-gq-result)))))

(ert-deftest tf-gq-launch ()
  (tf-gq-with tf-gq-main
    (let ((before (process-list)))
      (let* ((user-emacs-directory (expand-file-name "sub/" tf-gq-root))
             (err (should-error (tf-gq-start) :type 'user-error)))
        (should (string-search "native/install-runner.ps1" (error-message-string err))))
      (should (equal before (process-list))))))

(ert-deftest tf-gq-child ()
  "專屬測試腳本確認命令列及工作目錄，核對啟動時間和 PID 後取消。"
  (tf-gq-with tf-gq-slow
    (unwind-protect
        (let* ((start (floor (float-time)))
               (_ (write-region "" nil tf-gq-hold nil 'silent))
               (job (tf-gq-start)))
          (tf-gq-wait (lambda () (file-exists-p tf-gq-marker)))
          (let* ((data (with-temp-buffer (insert-file-contents tf-gq-marker)
                                         (mapcar #'string-to-number (split-string (buffer-string)))))
                 (ids (list (car data) (cadr data))))
            (should (<= start (nth 2 data) (float-time)))
            (should (length= (seq-intersection ids (list-system-processes)) 2))
            (should (traceforge-git-query-cancel job))
            (tf-gq-wait (lambda () (not (seq-intersection ids (list-system-processes)))))
            (should-not tf-gq-replies)))
      (delete-file tf-gq-hold))))

(defun tf-gq-fake (payload code)
  "模擬已排程的主控台，以 PAYLOAD 和 CODE 回報結果。"
  (lambda (request callback)
    (let* ((buffer (current-buffer))
           (consume (plist-get request :consume))
           (first (string-search " rev-parse " (plist-get request :line)))
           (root (encode-coding-string (concat "\n" (directory-file-name tf-gq-root) "\n") 'utf-8-unix))
           (parts (if (and first (zerop code)) (list root) payload)))
      (should (eq (plist-get request :binary) t))
      (run-at-time
       0 nil
       (lambda ()
         (when (buffer-live-p buffer)
           (with-current-buffer buffer
             (dolist (part parts) (funcall consume part))
             (when (buffer-live-p buffer) (funcall callback code nil)))))))))

(ert-deftest tf-gq-head-real ()
  "實際讀取兩種 Git 版本長度、空清單、上游、同名分支與分離 HEAD。"
  (should (fboundp 'traceforge-git-query-head))
  (pcase-dolist (`(,folder ,key ,branch ,stages)
                 (list (list tf-gq-main "commit" "main" 2)
                       '("unborn" nil "main" 2) '("initial" nil "(detached)" 2)
                       '("linked" "linked" nil 3) '("named" "named" "(detached)" 3)
                       '("null-name" nil "(NULL)" 3) '("unknown-name" "unknown" "(unknown)" 3)
                       '("topic" "topic" "功能/中文😀" 2)))
    (tf-gq-with folder
      (let ((expected (cons (and key (getenv (concat "TF_OID_" key))) branch))
            (start (symbol-function 'traceforge-run-console-start))
            (calls 0) job inside)
        (cl-letf (((symbol-function 'traceforge-run-console-start)
                   (lambda (&rest args) (cl-incf calls) (apply start args))))
          (setq job (traceforge-git-query-status
                     tf-gq-source (lambda (rows reason)
                                    (setq inside (traceforge-git-query-head job))
                                    (tf-gq-reply rows reason))))
          (should-not (traceforge-git-query-head job))
          (let ((rows (tf-gq-result)))
            (when (member folder '("linked" "named" "topic" "initial")) (should-not rows)))
          (should (= calls stages))
          (should (equal inside expected))
          (should (equal (traceforge-git-query-head job) expected)))))))

(ert-deftest tf-gq-head-not-branch ()
  (dolist (folder '("tag-head" "broken-head"))
    (tf-gq-with folder
      (let ((job (tf-gq-start)))
        (tf-gq-result "重新整理")
        (should-not (traceforge-git-query-head job))))))

(ert-deftest tf-gq-head-blob ()
  (tf-gq-with tf-gq-main
    (let ((job (tf-gq-start tf-gq-empty)))
      (should (equal (tf-gq-result) ""))
      (should-not (traceforge-git-query-head job)))))

(ert-deftest tf-gq-head-format ()
  (let ((oid "# branch.oid (initial)\0") (name "# branch.head main\0"))
    (dolist (bad (list "" oid name (concat name oid) (concat oid name name)
                       (concat oid oid name) (concat oid name oid)
                       (concat oid "# branch.head \0")
                       (concat "# branch.oid " (make-string 40 ?0) "\0" name)
                       (concat "# branch.oid " (make-string 64 ?A) "\0" name)
                       (concat "# branch.oid abc\0" name)
                       (concat tf-gq-header "? ok\0# extra 1\0")))
      (should-error (tf-gq-parse-bytes bad) :type 'user-error))
    (should (length= (tf-gq-parse-bytes (concat oid name "# extra 1\0# future 2\0? ok\0")) 1))))

(ert-deftest tf-gq-head-rejected ()
  (tf-gq-with tf-gq-main
    (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake (list (concat tf-gq-header "? bad")) 0)))
      (let ((job (tf-gq-start)))
        (tf-gq-result tf-gq-invalid)
        (should-not (traceforge-git-query-head job))))))

(ert-deftest tf-gq-head-bytes ()
  (tf-gq-with tf-gq-main
    (let* ((name (unibyte-string 255))
           (payload (concat "# branch.oid (initial)\0# branch.head " name "\0? ok\0")))
      (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake (list payload) 0)))
        (let ((job (traceforge-git-query-status
                    tf-gq-source (lambda (rows reason) (tf-gq-reply rows reason) (error "回呼報錯")))))
          (should (length= (tf-gq-result) 1))
          (should (equal (traceforge-git-query-head job) (cons nil (decode-coding-string name 'utf-8-unix)))))))))

(defconst tf-gq-ambiguous (concat "# branch.oid " tf-gq-empty "\0# branch.head (detached)\0? ok\0"))

(ert-deftest tf-gq-head-changed ()
  (pcase-dolist (`(,code ,output)
                 '((1 "unexpected") (0 "refs/heads/other\n") (0 "refs/heads/(detached)")
                   (0 "") (128 "")))
    (tf-gq-with tf-gq-main
      (cl-letf (((symbol-function 'traceforge-run-console-start)
                 (lambda (request callback)
                   (funcall (if (string-search " symbolic-ref " (plist-get request :line))
                                (tf-gq-fake (list output) code)
                              (tf-gq-fake (list tf-gq-ambiguous) 0))
                            request callback))))
        (let ((job (tf-gq-start)))
          (tf-gq-result "重新整理")
          (should-not (traceforge-git-query-head job)))))))

(ert-deftest tf-gq-head-false-detached ()
  (dolist (name '("(unknown)" "(NULL)"))
    (tf-gq-with tf-gq-main
      (let ((payload (concat "# branch.oid " tf-gq-empty "\0# branch.head " name "\0")))
        (cl-letf (((symbol-function 'traceforge-run-console-start)
                   (lambda (request callback)
                     (funcall (if (string-search " symbolic-ref " (plist-get request :line))
                                  (tf-gq-fake '("") 1)
                                (tf-gq-fake (list payload) 0))
                              request callback))))
          (let ((job (tf-gq-start)))
            (tf-gq-result "重新整理")
            (should-not (traceforge-git-query-head job))))))))

(ert-deftest tf-gq-head-interrupted ()
  (dolist (stop '(cancel revoke replace timeout))
    (tf-gq-with tf-gq-main
      (let (held)
        (cl-letf (((symbol-function 'traceforge-run-console-start)
                   (lambda (request callback)
                     (let ((line (plist-get request :line)))
                       (cond ((string-search " symbolic-ref " line) (setq held callback))
                             ((string-search " cat-file " line) (funcall (tf-gq-fake '("") 0) request callback))
                             (t (funcall (tf-gq-fake (list tf-gq-ambiguous) 0) request callback)))))))
          (let ((job (tf-gq-start)))
            (tf-gq-wait (lambda () (or held tf-gq-replies)))
            (should held)
            (should-not (traceforge-git-query-head job))
            (pcase stop
              ('cancel (should (traceforge-git-query-cancel job)))
              ('revoke (setq tf-gq-token nil) (run-hooks 'traceforge-trust-ui-session-hook))
              ('replace (tf-gq-start tf-gq-empty) (should (equal (tf-gq-result) "")))
              ('timeout (traceforge-git-query--timeout job) (tf-gq-result "逾時")))
            (funcall held 1 nil)
            (should (length= tf-gq-replies (if (memq stop '(timeout replace)) 1 0)))
            (should-not (traceforge-git-query-head job))))))))

(defconst tf-gq-three "? a\0? b\0? c\0")
(defmacro tf-gq-batches (payload hold &rest body)
  "以 PAYLOAD 逐筆處理。HOLD 非空時延後執行續跑計時器，讓測試控制中止時機。"
  (declare (indent 2))
  `(tf-gq-with tf-gq-main
     (let ((traceforge-git-query--budget 0)
           (schedule (symbol-function 'run-at-time)) pending)
       (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake (list tf-gq-header ,payload) 0))
                 ((symbol-function 'run-at-time)
                  (lambda (delay repeat fn &rest args)
                    (if (eq fn #'traceforge-git-query--resume)
                        (car (push (apply schedule (if ,hold 60 delay) repeat fn args) pending))
                      (apply schedule delay repeat fn args)))))
         (let ((job (tf-gq-start)))
           (tf-gq-wait (lambda () (or pending tf-gq-replies)))
           (should pending)
           ,@body
           (should-not (traceforge-git-query-cancel job))
           (dolist (timer pending) (should-not (memq timer timer-list))))))))

(ert-deftest tf-gq-batch-headers ()
  (tf-gq-batches "# unknown 1\0# future 2\0? a\0" nil
    (should (equal (mapcar #'traceforge-git-entry-path (tf-gq-result)) '("a")))
    (should (length= pending 2))))

(ert-deftest tf-gq-batch-order ()
  (tf-gq-batches tf-gq-three nil
    (should (equal (mapcar #'traceforge-git-entry-path (tf-gq-result)) '("a" "b" "c")))
    (should (length= pending 2))))

(ert-deftest tf-gq-batch-match-data ()
  "計時器不得改寫其他命令正在使用的比對結果。"
  (tf-gq-batches (concat "? a\0" tf-gq-record tf-gq-empty " " tf-gq-empty " b\0") t
    (string-match "xy" "123xy")
    (let ((before (match-data)))
      (timer-event-handler (car pending))
      (should (equal before (match-data))))
    (should (length= (tf-gq-result) 2))))

(ert-deftest tf-gq-batch-invalid-tail ()
  (tf-gq-batches "? a\0? b\0? c" nil
    (tf-gq-result tf-gq-invalid)
    (should (length= pending 2))))

(ert-deftest tf-gq-batch-cancel ()
  (tf-gq-batches tf-gq-three t
    (should-not tf-gq-replies)
    (should (traceforge-git-query-cancel job))
    (traceforge-git-query--resume job)
    (should (length= pending 1))
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-batch-timeout ()
  (tf-gq-batches tf-gq-three t
    (should (memq (traceforge-git-job-timer job) timer-list))
    (traceforge-git-query--timeout job)
    (traceforge-git-query--resume job)
    (tf-gq-result "逾時")))

(ert-deftest tf-gq-batch-revoke ()
  (tf-gq-batches tf-gq-three t
    (setq tf-gq-token nil)
    (run-hooks 'traceforge-trust-ui-session-hook)
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-batch-replace ()
  (tf-gq-batches tf-gq-three t
    (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake '("") 0)))
      (let ((next (tf-gq-start tf-gq-empty)))
        (traceforge-git-query--resume job)
        (should (equal (tf-gq-result) ""))
        (should-not (traceforge-git-query-cancel next))
        (should (length= pending 1))))))

(ert-deftest tf-gq-batch-before-delivery ()
  (tf-gq-batches "? a\0? b\0" t
    (setq tf-gq-locations nil)
    (timer-event-handler (car pending))
    (should-not tf-gq-replies)))

(ert-deftest tf-gq-fragments ()
  (tf-gq-with tf-gq-main
    (let* ((line (encode-coding-string (concat tf-gq-header "? 甲😀\0?  leading space\0") 'utf-8-unix))
           (pieces (mapcar #'unibyte-string (string-to-list line))))
      (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake pieces 0)))
        (should (equal (mapcar #'traceforge-git-entry-path (tf-gq-get)) '("甲😀" " leading space")))))))

(ert-deftest tf-gq-safe-directory ()
  (tf-gq-with tf-gq-main
    (cl-letf (((symbol-function 'traceforge-run-console-start)
               (tf-gq-fake '("fatal: detected dubious ownership in repository\n") 128)))
      (tf-gq-start)
      (tf-gq-result "safe.directory"))))

(ert-deftest tf-gq-root-limit ()
  (tf-gq-with tf-gq-main
    (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake (list (make-string 65537 ?x)) 128)))
      (tf-gq-start)
      (tf-gq-result "64 KiB"))))

(ert-deftest tf-gq-status-limit ()
  (tf-gq-with tf-gq-main
    (cl-letf (((symbol-function 'traceforge-run-console-start)
               (tf-gq-fake (list (make-string (* 4 tf-gq-limit) ?x) "y") 0)))
      (tf-gq-start)
      (tf-gq-result "4 MiB"))))

(defvar tf-gq-selector "^tf-gq-" "本次查詢環境要執行的測試。")

(defun tf-gq-run ()
  "在隔離的原生圖形環境執行測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch tf-gq-selector))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-gq-run 95)
