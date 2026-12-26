;;; benchmark-git-query.el --- Git 查詢量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 載入隔離專案及測試函式。
(require 'cl-lib)
(require 'traceforge-git-query)
(remove-hook 'window-setup-hook #'tf-gq-run)

(defconst tf-git-bench--checkpoints '(1 19 20) "正式樣本排序後取最小值、P95 和最大值。")
(defvar tf-git-bench--rows nil "本組各欄位的樣本，依執行順序反向排列。")
(defvar tf-git-bench--chunk 0 "真實管線的最大片段。")
(defvar tf-git-bench--output nil "依執行順序保留量測結果。")

(defun tf-git-bench--ms (start)
  "自 START 起經過的毫秒數。"
  (* 1000.0 (- (float-time) start)))

(defun tf-git-bench--add (key ms)
  "為 KEY 加入 MS。"
  (push ms (alist-get key tf-git-bench--rows)))

(defun tf-git-bench--report (name)
  "彙整 NAME 各欄的首次、最小、P95 與最大值。"
  (pcase-dolist (`(,key . ,samples) tf-git-bench--rows)
    (unless (length= samples 22) (error "樣本數不符 %s" key))
    (let* ((ordered (nreverse samples))
           (sorted (sort (cddr ordered) #'<))
           (values (mapcar (lambda (n) (nth (1- n) sorted)) tf-git-bench--checkpoints)))
      (push (apply #'format "%s %s %.3f %.3f %.3f %.3f" name key (car ordered) values)
            tf-git-bench--output))))

(defun tf-git-bench--step (last)
  "移動游標並重畫，回傳自 LAST 至此的時間間隔。"
  (if (eolp) (beginning-of-line) (forward-char))
  (redisplay t)
  (tf-git-bench--ms last))

(defun tf-git-bench--idle ()
  "以約十毫秒的間隔量測沒有查詢時的操作。"
  (let ((last (float-time)) (peak 0.0))
    (dotimes (_ 15)
      (accept-process-output nil 0.01)
      (setq peak (max peak (tf-git-bench--step last)) last (float-time)))
    (tf-git-bench--add 'gap peak)))

(defun tf-git-bench--payload (count)
  "建立 COUNT 筆修改、更名、未追蹤的 Git 原始紀錄。"
  (let* ((oid (make-string 40 ?b))
         (pair (concat " N... 100644 100644 100644 " oid " " oid " "))
         (dir "backend/modules/專案 資料/src/main/java/com/example/feature/"))
    (encode-coding-string
     (concat tf-gq-header
             (mapconcat (lambda (n)
                          (let ((name (format "%sItem %05d.java\0" dir n)))
                            (pcase (mod n 5)
                              (0 (concat "? " name))
                              (1 (concat "2 R." pair "R100 " name "old/" name))
                              (_ (concat "1 .M" pair name)))))
                        (number-sequence 1 count) ""))
     'utf-8-unix)))

(defun tf-git-bench--parse (data count)
  "量測 DATA 的解析並核對 COUNT。"
  (let* ((start (float-time)) (entries (tf-gq-parse-bytes data)))
    (tf-git-bench--add 'parse (tf-git-bench--ms start))
    (unless (length= entries count) (error "解析筆數不符"))))

(defun tf-git-bench--receive (original job bytes)
  "包裝 ORIGINAL，記錄 JOB 收到的最大 BYTES 長度。"
  (setq tf-git-bench--chunk (max tf-git-bench--chunk (length bytes)))
  (funcall original job bytes))

(defun tf-git-bench--timed (key original args)
  "記錄以 ARGS 呼叫 ORIGINAL 的 KEY 階段。"
  (let ((start (float-time)))
    (prog1 (apply original args) (tf-git-bench--add key (tf-git-bench--ms start)))))

(defun tf-git-bench--real (oid)
  "測量真實的清單或 OID 版本查詢，同時操作編輯區。"
  (let* ((begin (float-time)) (last begin) (peak 0.0) done result
         (start (symbol-function 'traceforge-run-console-start))
         (receive (symbol-function 'traceforge-git-query--receive))
         (batch (symbol-function 'traceforge-git-query--batch)) (elapsed 0.0)
         (verify (symbol-function 'traceforge-git-query--verify))
         (callback (lambda (data reason) (setq done (float-time) result (cons data reason)))))
    (cl-letf (((symbol-function 'traceforge-run-console-start)
               (lambda (request fn)
                 (let ((stage (traceforge-git-job-phase traceforge-git-query--current))
                       (stamp (float-time)))
                   (funcall start request
                            (lambda (code reason)
                              (tf-git-bench--add stage (tf-git-bench--ms stamp))
                              (funcall fn code reason))))))
              ((symbol-function 'traceforge-git-query--receive)
               (lambda (job bytes) (tf-git-bench--receive receive job bytes)))
              ((symbol-function 'traceforge-git-query--batch)
               (lambda (scan)
                 (let ((stamp (float-time)))
                   (prog1 (funcall batch scan)
                     (cl-incf elapsed (tf-git-bench--ms stamp))))))
              ((symbol-function 'traceforge-git-query--verify)
               (lambda (&rest args) (tf-git-bench--timed 'verify verify args))))
      (if oid (traceforge-git-query-blob tf-gq-source oid callback)
        (traceforge-git-query-status tf-gq-source callback))
      (while (and (not done) (< (tf-git-bench--ms begin) 5000))
        (accept-process-output nil 0.01)
        (setq peak (max peak (tf-git-bench--step last)) last (float-time))))
    (unless (and done (not (cdr result)) (length= (car result) (if oid tf-gq-limit 9)))
      (error "查詢失敗 %s" (cdr result)))
    (unless oid (tf-git-bench--add 'parse elapsed))
    (tf-git-bench--add 'gap peak)
    (tf-git-bench--add 'total (* 1000.0 (- done begin)))))

(defun tf-git-bench--pieces (data)
  "按真實管線量得的大小切分 DATA，切分時間不計入查詢。"
  (unless (> tf-git-bench--chunk 0) (error "缺少管線片段"))
  (let ((at 0) parts)
    (while (< at (length data))
      (push (substring data at (min (+ at tf-git-bench--chunk) (length data))) parts)
      (cl-incf at tf-git-bench--chunk))
    (nreverse parts)))

(defun tf-git-bench--deliver (parts)
  "以 PARTS 驗證大量清單最後一段至完成回呼的延遲。"
  (let* ((fake (tf-gq-fake parts 0))
         (last (car (last parts)))
         (receive (symbol-function 'traceforge-git-query--receive))
         (resume (symbol-function 'traceforge-git-query--resume))
         (count 0) (peak 0.0) gc-time gc-count stamp done ok)
    (cl-letf (((symbol-function 'traceforge-run-console-start) fake)
              ((symbol-function 'traceforge-git-query--receive)
               (lambda (job bytes)
                 (when (eq last bytes)
                   (setq stamp (float-time) gc-time gc-elapsed gc-count gcs-done))
                 (funcall receive job bytes)))
              ((symbol-function 'traceforge-git-query--resume)
               (lambda (job)
                 ;; 首批從接收最後片段算起，末批計入授權檢查和完成回呼。
                 (let ((start (if (zerop count) stamp (float-time))))
                   (funcall resume job)
                   (let ((duration (tf-git-bench--ms start)))
                     (when (zerop count) (tf-git-bench--add 'first duration))
                     (setq peak (max peak duration))
                     (cl-incf count))))))
      (traceforge-git-query-status
       tf-gq-source (lambda (rows reason)
                      (setq done (float-time) ok (and (not reason) (length= rows 10000)))))
      (tf-gq-wait (lambda () done)))
    (unless (and ok stamp (> count 1)) (error "未分批交付完整清單"))
    (tf-git-bench--add 'collections (- gcs-done gc-count))
    (tf-git-bench--add 'gc (* 1000.0 (- gc-elapsed gc-time)))
    (tf-git-bench--add 'batches count)
    (tf-git-bench--add 'block peak)
    (tf-git-bench--add 'delivery (* 1000.0 (- done stamp)))))

(defun tf-git-bench--leftover-p (pid)
  "PID 是否為本輪新增且尚未退出的執行器或 Git。"
  (member-ignore-case (or (alist-get 'comm (process-attributes pid)) "") '("git.exe" "traceforge-runner.exe")))

(defun tf-git-bench--group (name run)
  "執行 NAME 的 RUN，兩輪暖機後取二十輪。"
  (let (tf-git-bench--rows)
    (dotimes (_ 22)
      (let ((before (list-system-processes)))
        (tf-gq-with tf-gq-main (funcall run))
        (when (seq-some (lambda (timer) (eq (timer--function timer) #'traceforge-git-query--resume))
                        timer-list)
          (error "仍有分批解析計時器"))
        (when (seq-some #'tf-git-bench--leftover-p (seq-difference (list-system-processes) before))
          (error "本輪結束時仍有新 Git 或執行器程序，無法確認清理狀態"))))
    (tf-git-bench--report name)))

(defun tf-git-bench--run ()
  "只在隔離測試工作台執行一次，量測包含垃圾回收。"
  (setq gc-cons-threshold (* 32 1024 1024) create-lockfiles nil vc-handled-backends nil)
  (switch-to-buffer (get-buffer-create "*Git benchmark*"))
  (insert (make-string 60 ?a))
  (redisplay t)
  (push (format "Emacs %s，開始工作集 %.3f MiB" emacs-version
                (/ (alist-get 'rss (process-attributes (emacs-pid))) 1024.0)) tf-git-bench--output)
  (tf-git-bench--group 'idle #'tf-git-bench--idle)
  (tf-git-bench--group 'list (lambda () (tf-git-bench--real nil)))
  (tf-git-bench--group 'version (lambda () (tf-git-bench--real (getenv "TF_OID_limit"))))
  (let* ((small (tf-git-bench--payload 1000))
         (large (tf-git-bench--payload 10000))
         (parts (tf-git-bench--pieces large)))
    (push (format "接收片段上限 %d，大清單 %d 位元組" tf-git-bench--chunk (length large))
          tf-git-bench--output)
    (tf-git-bench--group 'small (lambda () (tf-git-bench--parse small 1000)))
    (tf-git-bench--group 'large (lambda () (tf-git-bench--parse large 10000)))
    (tf-git-bench--group 'large (lambda () (tf-git-bench--deliver parts)))))

(defun tf-git-bench--main ()
  "寫出全部量測結果或失敗原因。"
  (let ((status 0) (coding-system-for-write 'utf-8-unix))
    (condition-case err (tf-git-bench--run)
      ((error quit) (push (error-message-string err) tf-git-bench--output) (setq status 1)))
    (write-region (string-join (nreverse tf-git-bench--output) "\n") nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(add-hook 'window-setup-hook #'tf-git-bench--main 95)
;;; benchmark-git-query.el ends here
