;;; code-mereology-leaf: lisp/sd-leaf-run-console.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'comint)
(require 'traceforge-run-console)

(defconst tf-rc-lab (file-name-directory (getenv "TF_ERT_LOG")))
(defconst tf-rc-lib (expand-file-name "lisp" tf-rc-lab))
(defconst tf-rc-root (expand-file-name "專案 [A] 😀" tf-rc-lab))
(defconst tf-rc-file (expand-file-name "主程式 😀.py" tf-rc-root))
(defconst tf-rc-python (expand-file-name (getenv "TF_PYTHON")))
(defconst tf-rc-size 1048576)
(defconst tf-rc-limit 150)
(defconst tf-rc-ready "就緒\n")
(defconst tf-rc-idle "idle")
(defconst tf-rc-echo "echo")
(defconst tf-rc-last "\nProcess finished with exit code ")
(defvar tf-rc-results nil "依序收到的回呼。")
(defvar tf-rc-previous nil "上次重繪完成時間。")
(defvar tf-rc-gap 0 "最長重繪間隔。")

(defun tf-rc-win (name)
  "將 NAME 轉為 Windows 路徑。"
  (subst-char-in-string ?/ ?\\ name))

(defun tf-rc-config (mode)
  "用 MODE 選擇暫存專案中的測試行為。"
  (list :directory tf-rc-root :program tf-rc-python
        :environment (list "PYTHONIOENCODING=utf-8" "PYTHONUNBUFFERED=1"
                           (concat "PYTHONPATH=" (tf-rc-win tf-rc-root)))
        :arguments (append (list (tf-rc-win tf-rc-file) mode)
                           (when (equal mode "check") '("" "引\"號" "尾端 \\" "a&b")))))

(defun tf-rc-start (mode)
  "啟動 MODE 的程序並紀錄結束事件。"
  (let ((request (traceforge-run-console-prepare (tf-rc-config mode) tf-rc-lib))
        (before w32-pipe-buffer-size))
    (traceforge-run-console-start
     request (lambda (code reason) (push (list code reason (current-buffer)) tf-rc-results)))
    (should (equal w32-pipe-buffer-size before))
    (should (derived-mode-p 'comint-mode))
    (should (traceforge-run-console-live-p))))

(defmacro tf-rc-with (mode &rest body)
  "在可見的專用緩衝區執行 MODE 和 BODY，完成後清理。"
  (declare (indent 1))
  `(let ((buffer (generate-new-buffer " *執行測試*"))
         (tf-rc-results nil) (tf-rc-previous nil) (tf-rc-gap 0))
     (unwind-protect
         (progn
           (switch-to-buffer buffer)
           (tf-rc-start ,mode)
           ,@body)
       (when (buffer-live-p buffer) (kill-buffer buffer)))))

(defun tf-rc-frame ()
  "強制更新可見畫面並記錄間隔。"
  (redisplay t)
  (when tf-rc-previous
    (setq tf-rc-gap (max tf-rc-gap (* 1000 (- (float-time) tf-rc-previous)))))
  (setq tf-rc-previous (float-time)))

(defun tf-rc-wait (predicate)
  "持續處理視窗事件，直到 PREDICATE 成立或逾時。"
  (let ((end (+ 9 (float-time))))
    (while (and (not (funcall predicate)) (< (float-time) end))
      (accept-process-output nil 0.01)
      (tf-rc-frame))
    (unless (funcall predicate)
      (ert-fail (buffer-substring-no-properties (max (point-min) (- (point-max) 200)) (point-max))))))

(defun tf-rc-until (text)
  "等候畫面出現 TEXT。"
  (tf-rc-wait (lambda () (save-excursion (goto-char (point-min)) (search-forward text nil t)))))

(defun tf-rc-finished (code)
  "核對唯一一次回呼的 CODE、緩衝區及執行狀態。"
  (tf-rc-wait (lambda () tf-rc-results))
  (should (equal tf-rc-results (list (list code nil (current-buffer)))))
  (should-not (traceforge-run-console-live-p)))

(defun tf-rc-time (mode)
  "核對 MODE 全程重新顯示的時間。"
  (tf-rc-frame)
  (message "主控台 %s 最大間隔 %.3f ms" mode tf-rc-gap)
  (should (<= tf-rc-gap tf-rc-limit)))

(defmacro tf-rc-status (name number signed &optional suffix)
  "以 NAME 測試原始 NUMBER 顯示為 SIGNED，附加 SUFFIX。"
  `(ert-deftest ,name ()
     (tf-rc-with (number-to-string ,number)
       (tf-rc-finished ,signed)
       (let ((text (buffer-substring-no-properties (point-min) (point-max))))
         (should (string-search (tf-rc-win tf-rc-python) (car (split-string text "\n"))))
         (should (string-search (tf-rc-win tf-rc-file) (car (split-string text "\n"))))
         (should (string-suffix-p
                  (concat (format "完成 %s\n" ,number) tf-rc-last (number-to-string ,signed) ,suffix "\n")
                  text))))))

(tf-rc-status tf-rc-zero 0 0)
(tf-rc-status tf-rc-one 1 1)
(tf-rc-status tf-rc-byte 255 255)
(tf-rc-status tf-rc-wide 256 256)
(tf-rc-status tf-rc-crash 3221225477 -1073741819 " (0xC0000005)")
(tf-rc-status tf-rc-interrupt 3221225786 -1073741510 " (0xC000013A: interrupted by Ctrl+C)")
(tf-rc-status tf-rc-max 4294967295 -1)

(ert-deftest tf-rc-report ()
  (dolist (report '(nil "" "EXIT=0" "EXIT=4294967296\n" "EXIT=-1\n" "Exit=1\n"
                    "EXIT=0\nEXIT=1\n" "問題\nEXIT=0\n" "EXIT=1\n失敗"))
    (should-not (traceforge-run-console--code report)))
  (should (equal (traceforge-run-console--code "EXIT=256\n") 256)))

(ert-deftest tf-rc-environment ()
  (tf-rc-with "check"
    (tf-rc-finished 0)
    (tf-rc-until "標準錯誤\nEXIT=9\n")))

(ert-deftest tf-rc-exception ()
  (tf-rc-with "error"
    (tf-rc-finished 1)
    (tf-rc-until "ValueError: 失敗示例")))

(ert-deftest tf-rc-format ()
  (tf-rc-with "format"
    (tf-rc-finished 0)
    (let ((text (buffer-substring-no-properties (point-min) (point-max))))
      (should (string-search "\n20%\n紅色😀\n" text))
      (should-not (string-match-p "10%\\|[\e\r]" text)))))

(defmacro tf-rc-invalid (name field value)
  "用 NAME 確認準備時拒絕指定 FIELD 的 VALUE。"
  `(ert-deftest ,name ()
     (let ((config (plist-put (tf-rc-config tf-rc-idle) ,field ,value)))
       (should-error (traceforge-run-console-prepare config tf-rc-lib) :type 'user-error))))

(tf-rc-invalid tf-rc-relative :program "python.exe")
(tf-rc-invalid tf-rc-unc :directory "\\\\localhost\\unused")
(tf-rc-invalid tf-rc-missing :program (expand-file-name "missing.exe" tf-rc-root))
(tf-rc-invalid tf-rc-script :program tf-rc-file)
(tf-rc-invalid tf-rc-absent :directory (expand-file-name "missing" tf-rc-root))
(tf-rc-invalid tf-rc-file-directory :directory tf-rc-file)
(tf-rc-invalid tf-rc-nul :arguments '("a\0b"))
(tf-rc-invalid tf-rc-name :environment '("=x"))
(tf-rc-invalid tf-rc-separator :environment '("x"))
(tf-rc-invalid tf-rc-oversize :arguments (list (make-string 17000 ?😀)))

(ert-deftest tf-rc-missing-helper ()
  (let* ((user-emacs-directory (file-name-as-directory tf-rc-root))
         (err (should-error (traceforge-run-console-prepare (tf-rc-config tf-rc-idle) tf-rc-lib)
                            :type 'user-error)))
    (should (string-search "install-runner.ps1" (error-message-string err)))))

(ert-deftest tf-rc-wrong-hash ()
  (let* ((base (make-temp-file "tf-rc-hash-" t))
         (user-emacs-directory (file-name-as-directory base))
         (hash (with-temp-buffer
                 (insert-file-contents-literally (expand-file-name "native/runner.sha256" tf-rc-lab))
                 (string-trim (buffer-string))))
         (target (expand-file-name (concat "native/" hash "/traceforge-runner.exe") base)))
    (make-directory (file-name-directory target) t)
    (write-region "異常" nil target nil 'silent)
    (should-error (traceforge-run-console-prepare (tf-rc-config tf-rc-idle) tf-rc-lib) :type 'user-error)))

(ert-deftest tf-rc-launch-failure ()
  (let ((target (expand-file-name "bad.exe" tf-rc-root))
        (tf-rc-results nil))
    (write-region "無法啟動" nil target nil 'silent)
    (with-temp-buffer
      (let ((cfg (plist-put (tf-rc-config tf-rc-idle) :program target)))
        (traceforge-run-console-start
         (traceforge-run-console-prepare cfg tf-rc-lib)
         (lambda (code reason) (push (list code reason) tf-rc-results))))
      (tf-rc-wait (lambda () tf-rc-results))
      (should (equal tf-rc-results '((nil "無法啟動主程式"))))
      (should-not (traceforge-run-console-live-p)))))

(ert-deftest tf-rc-echo-eof ()
  (tf-rc-with tf-rc-echo
    (insert "第一行 😀")
    (traceforge-run-console-send)
    (tf-rc-until "回覆 第一行 😀\n")
    (traceforge-run-console-send)
    (tf-rc-until "回覆 \n")
    (traceforge-run-console-eof)
    (should-error (traceforge-run-console-send) :type 'user-error)
    (tf-rc-finished 0)
    (tf-rc-until "結束輸入\n")
    (should-error (traceforge-run-console-eof) :type 'user-error)))

(ert-deftest tf-rc-protected ()
  (tf-rc-with tf-rc-echo
    (insert "測試")
    (traceforge-run-console-send)
    (tf-rc-until "回覆 測試\n")
    (goto-char (point-min))
    (should-error (delete-char 1) :type 'text-read-only)
    (search-forward "測試")
    (should-error (delete-char -1) :type 'text-read-only)
    (should-error (traceforge-run-console-send) :type 'user-error)
    (search-forward "回覆")
    (should-error (insert "改") :type 'text-read-only)
    (goto-char (point-max))
    (comint-previous-input 1)
    (should (looking-back "測試" (- (point) 2)))))

(ert-deftest tf-rc-over-limit ()
  (tf-rc-with tf-rc-idle
    (tf-rc-until tf-rc-ready)
    (insert (make-string (/ tf-rc-size 4) ?😀))
    (let ((end (point)))
      (should-error (traceforge-run-console-send) :type 'user-error)
      (should (= end (point) (point-max)))
      (should (equal (char-before) ?😀)))
    (delete-char -1)
    (insert "中")
    (traceforge-run-console-send)
    (should-error (traceforge-run-console-send) :type 'user-error)))

(ert-deftest tf-rc-reset ()
  (tf-rc-with tf-rc-idle
    (insert (make-string (1- tf-rc-size) ?x))
    (traceforge-run-console-send)
    (traceforge-run-console-stop)
    (let ((inhibit-read-only t)) (erase-buffer))
    (tf-rc-start tf-rc-echo)
    (insert "新")
    (traceforge-run-console-send)
    (tf-rc-until "回覆 新\n")))

(ert-deftest tf-rc-result-buffer ()
  (tf-rc-with tf-rc-idle
    (should-not (process-buffer traceforge-run-console--errors))
    (should-not (get-buffer "執行回報"))))

(defun tf-rc-write-after-close ()
  "取得已關閉輸入的主程式識別碼，再送出一行。"
  (tf-rc-until "未接收\n")
  (goto-char (point-min))
  (should (re-search-forward "主程式識別碼 \\([0-9]+\\)\n" nil t))
  (let ((id (string-to-number (match-string 1))))
    (should (memq id (list-system-processes)))
    (goto-char (point-max))
    (insert "送出這行")
    (traceforge-run-console-send)
    id))

(ert-deftest tf-rc-closed-output ()
  (tf-rc-with "closed-output"
    (tf-rc-write-after-close)
    (tf-rc-finished 41)
    (tf-rc-until "仍有輸出\n")))

(ert-deftest tf-rc-closed-stop ()
  (tf-rc-with "closed-stop"
    (let ((id (tf-rc-write-after-close))
          (end (+ 2 (float-time))))
      (traceforge-run-console-stop)
      (while (and (memq id (list-system-processes)) (< (float-time) end))
        (accept-process-output nil 0.02))
      (should-not (memq id (list-system-processes)))
      (should-not tf-rc-results))))

(ert-deftest tf-rc-close ()
  (tf-rc-with tf-rc-idle
    (tf-rc-until tf-rc-ready)
    (let ((p (get-buffer-process buffer)))
      (should (process-live-p p))
      (kill-buffer buffer)
      (should-not (process-live-p p))
      (should-not tf-rc-results))))

(ert-deftest tf-rc-long-line ()
  (tf-rc-with "line"
    (tf-rc-frame)
    (tf-rc-finished 0)
    (tf-rc-time "單行")
    (should (search-backward "尾\n" nil t))
    (should (equal (buffer-substring-no-properties (- (point) 1000000) (point))
                   (make-string 1000000 ?x)))))

(ert-deftest tf-rc-busy ()
  (tf-rc-with "busy"
    (insert "尚未送出😀")
    (backward-char 2)
    (tf-rc-frame)
    (tf-rc-wait (lambda () (>= (buffer-size) (+ tf-rc-size 5))))
    (should (= (buffer-size) (+ tf-rc-size 5)))
    (should (= (point) (- (point-max) 2)))
    (should (equal (buffer-substring-no-properties (- (point-max) 5) (point-max)) "尚未送出😀"))
    (traceforge-run-console-stop)
    (tf-rc-time "連續輸出")
    (should-not (traceforge-run-console-live-p))
    (should-not tf-rc-results)
    (should (save-excursion (goto-char (point-min)) (search-forward "Process stopped" nil t)))
    (let ((size (buffer-size)))
      (traceforge-run-console-stop)
      (accept-process-output nil 0.03)
      (should (= (buffer-size) size)))))

(defun tf-rc-transfer (mode size)
  "以 MODE 傳入 SIZE 個位元組並量測重新顯示間隔。"
  (tf-rc-with mode
    (tf-rc-until tf-rc-ready)
    (tf-rc-frame)
    (insert (make-string (1- size) ?x))
    (traceforge-run-console-send)
    (tf-rc-frame)
    (traceforge-run-console-eof)
    (tf-rc-finished 0)
    (tf-rc-time mode)
    (tf-rc-until "完整輸入\n")))

(ert-deftest tf-rc-late-reader () (tf-rc-transfer "sleep" 16384))
(ert-deftest tf-rc-delayed-eof () (tf-rc-transfer "eof" tf-rc-size))
(ert-deftest tf-rc-simultaneous () (tf-rc-transfer "both" tf-rc-size))

(ert-deftest tf-rc-no-reader ()
  (tf-rc-with tf-rc-idle
    (tf-rc-until tf-rc-ready)
    (tf-rc-frame)
    (insert (make-string (1- tf-rc-size) ?x))
    (traceforge-run-console-send)
    (tf-rc-frame)
    (should (traceforge-run-console-live-p))
    (traceforge-run-console-stop)
    (tf-rc-time "未讀取")
    (should-not tf-rc-results)))

(ert-deftest tf-rc-padded ()
  (let* ((config (tf-rc-config "eof"))
         (extra (list (concat "A=" (make-string 22000 ?p))
                      (concat "B=" (make-string 22000 ?q))
                      (concat "C=" (make-string 20200 ?r))))
         (original (symbol-function 'tf-rc-config)))
    (cl-letf (((symbol-function 'tf-rc-config)
               (lambda (mode)
                 (let ((cfg (funcall original mode)))
                   (plist-put cfg :environment (append extra (plist-get config :environment)))))))
      (tf-rc-with "eof"
        (tf-rc-frame)
        (insert (make-string (1- tf-rc-size) ?x))
        (traceforge-run-console-send)
        (traceforge-run-console-eof)
        (tf-rc-finished 0)
        (tf-rc-until "完整輸入\n")
        (tf-rc-time "接近上限的啟動資料與輸入")))))

(defun tf-rc-run ()
  "在原生視窗執行主控台測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil
        gc-cons-threshold (* 32 1024 1024))
  (set-frame-size nil 100 20)
  (redisplay t)
  (let ((stats (ert-run-tests-batch "^tf-rc-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rc-run 95)
