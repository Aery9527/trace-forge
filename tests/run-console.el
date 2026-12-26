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

(defconst tf-rc-build-file (expand-file-name "建置.py" tf-rc-lab))
(defconst tf-rc-build-ready "建置就緒\n")
(defconst tf-rc-main-ready "主程式就緒\n")
(defconst tf-rc-main "after-build")
(defconst tf-rc-success "0")
(defconst tf-rc-hold "hold")

(defun tf-rc-builder (mode)
  "用 MODE 控制一次獨立建置。"
  (list :directory tf-rc-lab :program tf-rc-python
        :environment '("PYTHONIOENCODING=utf-8" "PYTHONUNBUFFERED=1" "TF_BUILD_ONLY=yes")
        :arguments (list (tf-rc-win tf-rc-build-file) mode
                         (tf-rc-win (make-temp-name (expand-file-name "gate-" tf-rc-lab))))))

(defun tf-rc-build-allow (cfg)
  "允許 CFG 的建置結束。"
  (write-region "go" nil (car (last (plist-get cfg :arguments))) nil 'silent))

(defmacro tf-rc-before (builder &rest body)
  "為 BODY 中的主程式加上 BUILDER，沿用原本的執行測試。"
  (declare (indent 1))
  `(let ((make-main (symbol-function 'tf-rc-config)) (step ,builder))
     (cl-letf (((symbol-function 'tf-rc-config)
                (lambda (mode) (plist-put (funcall make-main mode) :before step))))
       ,@body)))

(defun tf-rc-built-first ()
  "第一行須為建置命令。"
  (should (string-search (tf-rc-win tf-rc-build-file) (car (split-string (buffer-string) "\n")))))

(defun tf-rc-build-error (config field)
  "拒絕 CONFIG 並指出錯誤的 FIELD，不建立新程序。"
  (let ((before (process-list)))
    (should (string-search field
                           (error-message-string
                            (should-error (traceforge-run-console-prepare config tf-rc-lib) :type 'user-error))))
    (should-not (seq-difference (process-list) before))))

(ert-deftest tf-rc-build-invalid ()
  "兩個階段都在 prepare 核對，只有主程式是否存在可以延後。"
  (let* ((step (tf-rc-builder tf-rc-success))
         (cfg (plist-put (tf-rc-config tf-rc-success) :before step))
         (missing (expand-file-name "missing.exe" tf-rc-lab)))
    (tf-rc-build-error (plist-put (copy-sequence cfg) :directory missing) missing)
    (tf-rc-build-error (plist-put (copy-sequence cfg) :program tf-rc-file) tf-rc-file)
    (tf-rc-build-error (plist-put (copy-sequence cfg) :arguments '("a\0b")) "無效欄位")
    (tf-rc-build-error (plist-put (copy-sequence cfg) :environment '("=x")) "環境變數")
    (tf-rc-build-error (plist-put (copy-sequence cfg) :arguments (list (make-string 66000 ?a))) "64 KiB")
    (tf-rc-build-error (plist-put cfg :before (plist-put (copy-sequence step) :program missing)) missing)
    (tf-rc-build-error (plist-put cfg :before (plist-put step :before (tf-rc-builder "1"))) "巢狀")))

(ert-deftest tf-rc-build-input ()
  "建置關閉標準輸入。保留待送文字、位置與額度，主程式只收到一行。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rc-with tf-rc-main
      (tf-rc-built-first)
      (tf-rc-until tf-rc-build-ready)
      (insert "甲乙")
      (backward-char)
      (let ((old (get-buffer-process buffer)) (pos (point)) (text (buffer-string)))
        (dolist (command '(traceforge-run-console-send traceforge-run-console-eof))
          (should (string-search "建置" (error-message-string (should-error (funcall command) :type 'user-error))))
          (should (equal text (buffer-string)))
          (should (= pos (point)))
          (should (zerop traceforge-run-console--sent))
          (should-not traceforge-run-console--closed))
        (tf-rc-build-allow step)
        (tf-rc-until tf-rc-main-ready)
        (should-not (eq old (get-buffer-process buffer)))
        (should-not (process-buffer old))
        (should (traceforge-run-console-live-p))
        (should-not tf-rc-results)
        (should (string-suffix-p "甲乙" (buffer-string)))
        (should (= (point) (1- (point-max))))
        (traceforge-run-console-send)
        (traceforge-run-console-eof)
        (tf-rc-finished 0)
        (tf-rc-until "已收到 甲乙\n")
        (should-not (string-search "Compilation finished" (buffer-string)))))))

(ert-deftest tf-rc-build-failed ()
  "建置回報非零時不顯示或啟動主程式。"
  (tf-rc-before (tf-rc-builder "23")
    (tf-rc-with tf-rc-success
      (tf-rc-built-first)
      (tf-rc-finished 23)
      (should (string-suffix-p "建置完成\n\nCompilation finished with exit code 23\n" (buffer-string)))
      (should-not (string-search (tf-rc-win tf-rc-file) (buffer-string))))))

(ert-deftest tf-rc-build-status ()
  "大量建置輸出後只通知主程式的完整結束碼。"
  (dolist (pair '(("256" 256) ("3221225477" -1073741819)))
    (tf-rc-before (tf-rc-builder "large")
      (tf-rc-with (car pair)
        (tf-rc-built-first)
        (tf-rc-finished (cadr pair))
        (should (<= (buffer-size) tf-rc-size))
        (should (string-search "建置完成\n" (buffer-string)))
        (should (string-search (concat tf-rc-last (number-to-string (cadr pair))) (buffer-string)))))))

(defun tf-rc-build-diagnostic (cfg)
  "啟動 CFG 並取得唯一一筆診斷，確認沒有殘留程序。"
  (let (tf-rc-results)
    (with-temp-buffer
      (traceforge-run-console-start
       (traceforge-run-console-prepare cfg tf-rc-lib)
       (lambda (code reason) (push (list code reason) tf-rc-results)))
      (tf-rc-wait (lambda () tf-rc-results))
      (should (length= tf-rc-results 1))
      (should-not (caar tf-rc-results))
      (should-not (traceforge-run-console-live-p))
      (should-not (get-buffer-process (current-buffer)))
      (let ((reason (cadar tf-rc-results)))
        (should (string-search reason (buffer-string)))
        reason))))

(ert-deftest tf-rc-build-missing-output ()
  "建置成功但沒有主程式，不可回報程式正常結束。"
  (let* ((cfg (tf-rc-config tf-rc-success))
         (target (expand-file-name "no-output.exe" tf-rc-root)))
    (setq cfg (plist-put cfg :before (tf-rc-builder tf-rc-success)))
    (let ((reason (tf-rc-build-diagnostic (plist-put cfg :program target))))
      (should (string-search "Compiled binary cannot be executed" reason))
      (should (string-search "no-output.exe" reason)))))

(ert-deftest tf-rc-build-launch-error ()
  "無法啟動建置工具時，主程式不能執行。"
  (let* ((tool (expand-file-name "not-a-builder.exe" tf-rc-root))
         (build (plist-put (tf-rc-builder tf-rc-success) :program tool)))
    (write-region "不是執行檔" nil tool nil 'silent)
    (should (equal "無法啟動主程式"
                   (tf-rc-build-diagnostic (plist-put (tf-rc-config tf-rc-success) :before build))))))

(ert-deftest tf-rc-build-stop ()
  "在建置期間停止或關閉，主程式不執行。"
  (dolist (close '(nil t))
    (tf-rc-before (tf-rc-builder tf-rc-hold)
      (tf-rc-with tf-rc-success
        (tf-rc-built-first)
        (tf-rc-until tf-rc-build-ready)
        (let ((child (get-buffer-process buffer)))
          (if close (kill-buffer buffer) (traceforge-run-console-stop))
          (should-not (process-live-p child))
          (tf-rc-build-allow step)
          (accept-process-output nil 0.05)
          (should-not tf-rc-results)
          (unless close
            (should-not (traceforge-run-console-live-p))
            (should-not (string-search (tf-rc-win tf-rc-file) (buffer-string)))))))))

(ert-deftest tf-rc-build-stop-finished ()
  "在建置兩條管線都已結束、尚未處理最後通知時停止，不能啟動主程式。"
  (tf-rc-before (tf-rc-builder tf-rc-success)
    (tf-rc-with tf-rc-success
      (tf-rc-built-first)
      (let ((old (get-buffer-process buffer)) held)
        (dolist (proc (list old traceforge-run-console--errors))
          (let ((notify (process-sentinel proc)))
            (set-process-sentinel proc (lambda (p event) (push (list notify p event) held)))))
        (tf-rc-wait (lambda () (and (not (process-live-p old))
                                    (not (process-live-p traceforge-run-console--errors)) held)))
        (traceforge-run-console-stop)
        (dolist (args held) (apply (car args) (cdr args)))
        (should-not tf-rc-results)
        (should-not (traceforge-run-console-live-p))
        (should-not (string-search (tf-rc-win tf-rc-file) (buffer-string)))))))

(ert-deftest tf-rc-build-lost-runner ()
  "在交接前移走測試副本中的執行器，主程式啟動失敗只通知一次。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rc-with tf-rc-success
      (tf-rc-built-first)
      (tf-rc-until tf-rc-build-ready)
      (let* ((old (get-buffer-process buffer))
             (path (car (process-command old)))
             (aside (concat path ".aside"))
             (notify (symbol-function 'traceforge-run-console--notify))
             moved)
        (should (file-in-directory-p path tf-rc-lab))
        (unwind-protect
            (cl-letf (((symbol-function 'traceforge-run-console--notify)
                       (lambda ()
                         (unless moved
                           (rename-file path aside)
                           (setq moved t))
                         (funcall notify))))
              (tf-rc-build-allow step)
              (tf-rc-wait (lambda () tf-rc-results))
              (should moved)
              (should (length= tf-rc-results 1))
              (should-not (caar tf-rc-results))
              (should (string-search (cadar tf-rc-results) (buffer-string)))
              (should-not (traceforge-run-console-live-p))
              (should-not (get-buffer-process buffer)))
          (when moved (rename-file aside path)))))))

(ert-deftest tf-rc-build-swap ()
  "刪除舊程序可能觸發重繪，此時仍須看得見執行中狀態。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rc-with tf-rc-main
      (tf-rc-until tf-rc-build-ready)
      (let ((child (get-buffer-process buffer)) (remove (symbol-function 'delete-process)) states)
        (cl-letf (((symbol-function 'delete-process)
                   (lambda (proc)
                     (when (eq proc child)
                       (with-current-buffer buffer
                         (push (list (traceforge-run-console-live-p)
                                     (and (fboundp 'traceforge-run-console-input-start)
                                          (traceforge-run-console-input-start))
                                     (point-max)) states)))
                     (funcall remove proc))))
          (tf-rc-build-allow step)
          (tf-rc-until tf-rc-main-ready))
        (should (length= states 1))
        (should (caar states))
        (should (equal (cadar states) (nth 2 (car states))))))))

(ert-deftest tf-rc-build-packet ()
  "建立第二對管線後送出啟動資料失敗，只有一次診斷並釋放程序。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rc-with tf-rc-main
      (tf-rc-until tf-rc-build-ready)
      (let ((send (symbol-function 'process-send-string)) (reason "送出失敗")
            (old (get-buffer-process buffer)) sent)
        (cl-letf (((symbol-function 'process-send-string)
                   (lambda (proc data)
                     (if (eq proc traceforge-run-console--process)
                         (progn (setq sent proc) (error "%s" reason))
                       (funcall send proc data)))))
          (tf-rc-build-allow step)
          (tf-rc-wait (lambda () tf-rc-results)))
        (should sent)
        (should-not (process-live-p old))
        (should (string-search reason (buffer-string)))
        (should-not (process-live-p sent))
        (should (equal tf-rc-results (list (list nil reason buffer))))
        (should-not (get-buffer-process buffer))
        (should-not (traceforge-run-console-live-p))))))

(defconst tf-rc-env-name "tf_drop")
(defconst tf-rc-env-visible "original")
(defconst tf-rc-env-absent "absent")
(defconst tf-rc-env-probe
  "import os;print('probe',os.getenv('TF_DROP','absent'),os.environ['TF_DROP_SUFFIX'])")

(defun tf-rc-env-config (remove)
  "用 REMOVE 指定要移除的名稱，從實際 Python 子程序回報環境。"
  (let ((config (tf-rc-config tf-rc-success)))
    (plist-put config :arguments (list "-c" tf-rc-env-probe))
    (plist-put config :unset-environment remove)))

(defun tf-rc-env-check (config expected &optional change)
  "準備 CONFIG 後可執行 CHANGE，核對每一階段的 EXPECTED 及兩份原始環境。"
  (let* ((initial-environment (append '("Tf_DroP=original" "TF_DROP_SUFFIX=retained") initial-environment))
         (original (mapcar #'copy-sequence initial-environment))
         (current (mapcar #'copy-sequence process-environment))
         (tf-rc-results nil)
         (request (traceforge-run-console-prepare config tf-rc-lib)))
    (when change (funcall change))
    (with-temp-buffer
      (traceforge-run-console-start
       request (lambda (code reason) (push (list code reason (current-buffer)) tf-rc-results)))
      (tf-rc-finished 0)
      (let ((lines (split-string (buffer-string) "\n" t)))
        (should (equal (seq-filter (lambda (line) (string-prefix-p "probe " line)) lines)
                       (mapcar (lambda (value) (concat "probe " value " retained")) expected)))))
    (should (equal original initial-environment))
    (should (equal current process-environment))))

(ert-deftest tf-rc-unset-single ()
  "混合大小寫的同名變數全部移除，前綴相同的變數保留。"
  (let ((initial-environment (cons "TF_DROP=second" initial-environment)))
    (tf-rc-env-check (tf-rc-env-config (list tf-rc-env-name tf-rc-env-name "TF_NOT_PRESENT"))
                     (list tf-rc-env-absent))))

(ert-deftest tf-rc-unset-build ()
  "建置移除變數，主程式仍使用原值。"
  (tf-rc-env-check (plist-put (tf-rc-env-config nil) :before (tf-rc-env-config (list tf-rc-env-name)))
                   (list tf-rc-env-absent tf-rc-env-visible)))

(ert-deftest tf-rc-unset-main ()
  "只在主程式移除，不影響建置。"
  (tf-rc-env-check (plist-put (tf-rc-env-config (list tf-rc-env-name)) :before (tf-rc-env-config nil))
                   (list tf-rc-env-visible tf-rc-env-absent)))

(ert-deftest tf-rc-unset-snapshot ()
  "準備後再修改清單和字串，不影響已準備的請求。"
  (let* ((name (copy-sequence tf-rc-env-name)) (names (list name)))
    (tf-rc-env-check (tf-rc-env-config names) (list tf-rc-env-absent)
                     (lambda () (aset name 0 ?X) (setcar names "TF_DROP_SUFFIX")))))

(ert-deftest tf-rc-unset-invalid ()
  "兩階段在準備時均須拒絕不合法的移除清單。"
  (dolist (names (list tf-rc-env-name '(4) '("") '("a=b") '("a\0b") (cons tf-rc-env-name 1)))
    (tf-rc-build-error (tf-rc-env-config names) "環境變數")
    (tf-rc-build-error (plist-put (tf-rc-env-config nil) :before (tf-rc-env-config names)) "環境變數")))

(ert-deftest tf-rc-unset-conflict ()
  "拒絕同階段同時設定與移除同名變數，即使大小寫不同。"
  (let ((config (tf-rc-env-config '("PyThOnIoEnCoDiNg"))))
    (tf-rc-build-error config "環境變數")
    (tf-rc-build-error (plist-put (tf-rc-env-config nil) :before config) "環境變數")))

(defconst tf-rc-check-reason "啟動條件已改變" "拒絕交接的測試診斷。")
(defconst tf-rc-check-failed "無法確認主程式可以啟動，請重新執行" "無效回傳值的診斷。")
(defconst tf-rc-check-field ":check-main" "交接檢查設定名稱。")

(defun tf-rc-check-config (check)
  "建立會呼叫 CHECK 的成功建置與主程式。"
  (let ((cfg (tf-rc-config tf-rc-success)))
    (setq cfg (plist-put cfg :before (tf-rc-builder tf-rc-success)))
    (plist-put cfg :check-main check)))

(defun tf-rc-check-start (cfg)
  "以 CFG 啟動並記錄回呼所在的緩衝區。"
  (traceforge-run-console-start
   (traceforge-run-console-prepare cfg tf-rc-lib)
   (lambda (code reason) (push (list code reason (current-buffer)) tf-rc-results))))

(ert-deftest tf-rc-check-invalid ()
  "準備階段拒絕非函式，不停止目前執行。"
  (tf-rc-with tf-rc-idle
    (let ((proc (get-buffer-process buffer)))
      (tf-rc-build-error (tf-rc-check-config t) tf-rc-check-field)
      (should (process-live-p proc)))))

(ert-deftest tf-rc-check-single ()
  "無建置時不接受交接函式。"
  (tf-rc-build-error (plist-put (tf-rc-config tf-rc-success) :check-main #'ignore) tf-rc-check-field))

(ert-deftest tf-rc-check-builder ()
  "建置階段不能指定交接函式。"
  (let ((cfg (tf-rc-check-config nil)))
    (plist-put cfg :before (plist-put (plist-get cfg :before) :check-main #'ignore))
    (tf-rc-build-error cfg tf-rc-check-field)))

(ert-deftest tf-rc-check-snapshot ()
  "啟動前只呼叫準備時的檢查一次，允許檢查暫時切換緩衝區。"
  (let (tf-rc-results seen)
    (with-temp-buffer
      (let* ((other (current-buffer))
             (check (lambda ()
                      (push (list (current-buffer) (traceforge-run-console-live-p)
                                  (string-search (tf-rc-win tf-rc-file) (buffer-string))) seen)
                      (set-buffer other)
                      t))
             (cfg (tf-rc-check-config check))
             (request (traceforge-run-console-prepare cfg tf-rc-lib)))
        (plist-put cfg :check-main #'ignore)
        (with-temp-buffer
          (traceforge-run-console-start
           request (lambda (code reason) (push (list code reason (current-buffer)) tf-rc-results)))
          (tf-rc-finished 0)
          (should (equal seen (list (list (current-buffer) t nil))))
          (should (string-search (tf-rc-win tf-rc-file) (buffer-string)))))
      (should (zerop (buffer-size))))))

(defun tf-rc-check-rejected (check reason)
  "確認 CHECK 只在原主控台顯示 REASON 一次，沒有啟動主程式。"
  (let (tf-rc-results)
    (with-temp-buffer
      (tf-rc-check-start (tf-rc-check-config check))
      (tf-rc-wait (lambda () tf-rc-results))
      (should (equal tf-rc-results (list (list nil reason (current-buffer)))))
      (should-not (traceforge-run-console-live-p))
      (should-not (string-search (tf-rc-win tf-rc-file) (buffer-string)))
      (should (= 1 (count-matches (regexp-quote reason) (point-min) (point-max)))))))

(ert-deftest tf-rc-check-deny ()
  "切換緩衝區後否決，另一個緩衝區不變。"
  (with-temp-buffer
    (let ((other (current-buffer)) (reason (concat " " tf-rc-check-reason " ")))
      (tf-rc-check-rejected (lambda () (set-buffer other) reason) reason)
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-check-result ()
  "只有 t 放行，無效值都回報相同診斷。"
  (dolist (value '(nil "" " \t\n" 1 yes))
    (tf-rc-check-rejected (lambda () value) tf-rc-check-failed)))

(ert-deftest tf-rc-check-error ()
  "檢查報錯時回報診斷。"
  (tf-rc-check-rejected (lambda () (error "%s" tf-rc-check-reason)) tf-rc-check-reason))

(ert-deftest tf-rc-check-quit ()
  "檢查中斷時回報診斷。"
  (tf-rc-check-rejected (lambda () (signal 'quit nil)) (error-message-string '(quit))))

(ert-deftest tf-rc-check-input ()
  "檢查期間不能送出輸入，交接後保留待送文字及游標。"
  (let* ((tf-rc-results nil) checked (step (tf-rc-builder tf-rc-hold))
         (cfg (tf-rc-check-config
               (lambda ()
                 (setq checked t)
                 (condition-case err (traceforge-run-console-send)
                   (user-error (and (string-search "建置" (error-message-string err)) t))))))
         (text "待送文字"))
    (with-temp-buffer
      (plist-put cfg :before step)
      (plist-put cfg :arguments (plist-get (tf-rc-config tf-rc-main) :arguments))
      (tf-rc-check-start cfg)
      (tf-rc-until tf-rc-build-ready)
      (insert text)
      (backward-char)
      (tf-rc-build-allow step)
      (tf-rc-until tf-rc-main-ready)
      (should checked)
      (should (string-suffix-p text (buffer-string)))
      (should (= (point) (1- (point-max))))
      (traceforge-run-console-stop))))

(defun tf-rc-check-outcome (choice)
  "以 CHOICE 模擬已失效的檢查結果。"
  (pcase choice
    ('deny tf-rc-check-reason)
    ('error (error "%s" tf-rc-check-reason))
    ('quit (signal 'quit nil))
    ('invalid nil)
    (_ t)))

(defun tf-rc-check-cancel (close choice)
  "檢查中依 CLOSE 關閉或停止，忽略隨後的 CHOICE。"
  (let* (tf-rc-results checked
         (before (process-list))
         (owner (generate-new-buffer " *交接取消*"))
         (check (lambda ()
                  (setq checked t)
                  (if close (kill-buffer owner) (traceforge-run-console-stop))
                  (tf-rc-check-outcome choice))))
    (unwind-protect
        (progn
          (with-current-buffer owner (tf-rc-check-start (tf-rc-check-config check)))
          (tf-rc-wait (lambda () (or checked tf-rc-results)))
          (should checked)
          (should-not tf-rc-results)
          (if close (should-not (buffer-live-p owner))
            (with-current-buffer owner
              (should-not (traceforge-run-console-live-p))
              (should (string-suffix-p "Process stopped\n" (buffer-string)))
              (should-not (string-search (tf-rc-win tf-rc-file) (buffer-string)))))
          (should-not (seq-difference (process-list) before)))
      (when (buffer-live-p owner) (kill-buffer owner)))))

(defconst tf-rc-check-late '(accept deny invalid error quit) "取消後不應再處理的回傳與例外。")

(ert-deftest tf-rc-check-stop ()
  "檢查中停止，不啟動、不通知。"
  (dolist (choice tf-rc-check-late) (tf-rc-check-cancel nil choice)))

(ert-deftest tf-rc-check-close ()
  "檢查中關閉，不啟動、不通知。"
  (dolist (choice tf-rc-check-late) (tf-rc-check-cancel t choice)))

(ert-deftest tf-rc-check-replace ()
  "檢查中停止原執行並在另一個主控台執行，不干擾新程序。"
  (let (tf-rc-results checked)
    (with-temp-buffer
      (let* ((other (current-buffer))
             (check (lambda ()
                      (traceforge-run-console-stop)
                      (set-buffer other)
                      (tf-rc-start tf-rc-success)
                      (setq checked t)
                      tf-rc-check-reason)))
        (with-temp-buffer
          (tf-rc-check-start (tf-rc-check-config check))
          (tf-rc-wait (lambda () (or checked tf-rc-results)))
          (should checked)
          (should-not (traceforge-run-console-live-p))
          (should-not (string-search tf-rc-check-reason (buffer-string)))))
      (tf-rc-finished 0)
      (should-not (string-search tf-rc-check-reason (buffer-string))))))

(ert-deftest tf-rc-check-build-fail ()
  "建置失敗不檢查。"
  (let* (called tf-rc-results (cfg (tf-rc-check-config (lambda () (setq called t)))))
    (with-temp-buffer
      (tf-rc-check-start (plist-put cfg :before (tf-rc-builder "31")))
      (tf-rc-finished 31)
      (should-not called))))

(ert-deftest tf-rc-check-missing ()
  "缺少主程式不檢查。"
  (let* (called (cfg (tf-rc-check-config (lambda () (setq called t)))))
    (plist-put cfg :program (expand-file-name "missing-main.exe" tf-rc-root))
    (should (string-search "missing-main.exe" (tf-rc-build-diagnostic cfg)))
    (should-not called)))

(ert-deftest tf-rc-check-no-report ()
  "建置回報無效不檢查。"
  (let* (called (cfg (tf-rc-check-config (lambda () (setq called t)))))
    (cl-letf (((symbol-function 'traceforge-run-console--code) (lambda (_) nil)))
      (should (stringp (tf-rc-build-diagnostic cfg))))
    (should-not called)))

(ert-deftest tf-rc-check-cancel-build ()
  "建置中停止或關閉都不檢查或回呼。"
  (dolist (close '(nil t))
    (let* (called tf-rc-results (cfg (tf-rc-check-config (lambda () (setq called t)))))
      (with-temp-buffer
        (tf-rc-check-start (plist-put cfg :before (tf-rc-builder tf-rc-hold)))
        (tf-rc-until tf-rc-build-ready)
        (if close (kill-buffer (current-buffer)) (traceforge-run-console-stop)))
      (should-not called)
      (should-not tf-rc-results))))

(defconst tf-rc-consume-field ":consume")
(defconst tf-rc-consume-format "format")
(defconst tf-rc-consume-reason "接收中斷")
(defconst tf-rc-consume-exit "23")
(defvar tf-rc-parts nil "收到的片段，最新在前。")

(defun tf-rc-consume-config (mode fn)
  "使用 MODE 的程式與接收函式 FN。"
  (plist-put (tf-rc-config mode) :consume fn))

(defun tf-rc-collect (text)
  "依到達順序保留 TEXT，回傳非空值。"
  (push text tf-rc-parts))

(defun tf-rc-consume-start (mode fn)
  "啟動 MODE 的程序並核對 FN 是準備時保存的函式。"
  (let* ((cfg (tf-rc-consume-config mode fn))
         (request (traceforge-run-console-prepare cfg tf-rc-lib)))
    (plist-put cfg :consume #'ignore)
    (should (eq fn (plist-get request :consume)))
    (traceforge-run-console-start
     request (lambda (code reason) (push (list code reason (current-buffer)) tf-rc-results)))
    (get-buffer-process (current-buffer))))

(defmacro tf-rc-direct (&rest body)
  "在專用隱藏緩衝區和獨立的接收記錄執行 BODY。"
  (declare (indent 0))
  ;; with-temp-buffer 會略過 kill-buffer-hook，無法驗證關閉時的程序清理。
  `(let ((buffer (generate-new-buffer " *測試輸出*")) tf-rc-parts tf-rc-results)
     (unwind-protect
         (with-current-buffer buffer ,@body)
       (when (buffer-live-p buffer) (kill-buffer buffer)))))

(ert-deftest tf-rc-consume-invalid ()
  (tf-rc-build-error (tf-rc-consume-config tf-rc-idle t) tf-rc-consume-field))

(ert-deftest tf-rc-consume-main ()
  (tf-rc-build-error (plist-put (tf-rc-consume-config tf-rc-idle #'ignore) :before (tf-rc-builder "0"))
                     tf-rc-consume-field))

(ert-deftest tf-rc-consume-step ()
  (let ((step (plist-put (tf-rc-builder "0") :consume #'ignore)))
    (tf-rc-build-error (plist-put (tf-rc-config tf-rc-idle) :before step) tf-rc-consume-field)))

(ert-deftest tf-rc-consume-stream ()
  (tf-rc-direct
    (let* ((cfg (tf-rc-consume-config tf-rc-consume-format #'tf-rc-collect))
           (request (traceforge-run-console-prepare cfg tf-rc-lib))
           at-end)
      (plist-put cfg :consume #'ignore)
      (traceforge-run-console-start
       request (lambda (code reason)
                 (setq at-end (apply #'concat (reverse tf-rc-parts)))
                 (push (list code reason (current-buffer)) tf-rc-results)))
      (tf-rc-finished 0)
      (should (equal at-end "10%\r20%\n\e[31m紅色😀\e[0m\n"))
      (should (equal at-end (apply #'concat (reverse tf-rc-parts))))
      (should buffer-read-only)
      (should-not (derived-mode-p 'comint-mode))
      (should (zerop (buffer-size)))
      (should-error (traceforge-run-console-start request #'ignore) :type 'user-error))))

(ert-deftest tf-rc-consume-tail ()
  (tf-rc-direct
    (let ((cfg (tf-rc-consume-config tf-rc-idle #'tf-rc-collect)))
      (tf-rc-check-start (plist-put cfg :arguments '("-c" "import sys;sys.stderr.write('最後一段')")))
      (tf-rc-finished 0)
      (should (equal (apply #'concat (reverse tf-rc-parts)) "最後一段"))
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-consume-nonzero ()
  (tf-rc-direct
    (tf-rc-consume-start tf-rc-consume-exit #'tf-rc-collect)
    (tf-rc-finished 23)
    (should (equal (apply #'concat (reverse tf-rc-parts)) "完成 23\n"))
    (should (zerop (buffer-size)))))

(ert-deftest tf-rc-consume-no-report ()
  (tf-rc-direct
    (cl-letf (((symbol-function 'traceforge-run-console--code) (lambda (_) nil)))
      (tf-rc-consume-start tf-rc-consume-exit #'ignore)
      (tf-rc-wait (lambda () tf-rc-results))
      (should (= 1 (length tf-rc-results)))
      (should-not (caar tf-rc-results))
      (should (stringp (cadar tf-rc-results)))
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-consume-eof ()
  (tf-rc-direct
    (tf-rc-consume-start tf-rc-echo #'tf-rc-collect)
    (should (traceforge-run-console-live-p))
    (should buffer-read-only)
    (should-not (traceforge-run-console-input-start))
    (should-error (traceforge-run-console-send) :type 'user-error)
    (should-error (traceforge-run-console-eof) :type 'user-error)
    (tf-rc-finished 0)
    (should (equal (apply #'concat (reverse tf-rc-parts)) "結束輸入\n"))))

(defun tf-rc-consume-failure (quit)
  "確認接收時報錯或 QUIT 中斷後解除程序再回呼。"
  (tf-rc-direct
    (let* ((owner (current-buffer)) (called 0)
           (proc (tf-rc-consume-start
                  tf-rc-idle (lambda (_)
                               (cl-incf called)
                               (if quit (signal 'quit nil) (error "%s" tf-rc-consume-reason))))))
      (tf-rc-wait (lambda () tf-rc-results))
      (should-not (process-live-p proc))
      (should-not (traceforge-run-console-live-p))
      (traceforge-run-console--receive proc "late")
      (traceforge-run-console--sentinel proc "")
      (should (= called 1))
      (should (= (length tf-rc-results) 1))
      (pcase-let ((`(,code ,reason ,buffer) (car tf-rc-results)))
        (should-not code)
        (should (eq owner buffer))
        (should (if quit (equal reason (error-message-string '(quit)))
                  (equal reason tf-rc-consume-reason))))
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-consume-error () (tf-rc-consume-failure nil))
(ert-deftest tf-rc-consume-quit () (tf-rc-consume-failure t))

(defun tf-rc-consume-cancel (close fail)
  "接收時依 CLOSE 關閉或停止，FAIL 指定是否在取消後報錯。"
  (tf-rc-direct
    (let* ((owner (current-buffer)) called
           (proc (tf-rc-consume-start
                  tf-rc-idle (lambda (_)
                               (setq called t)
                               (if close (kill-buffer owner) (traceforge-run-console-stop))
                               (when fail (error "%s" tf-rc-consume-reason))))))
      (tf-rc-wait (lambda () called))
      (should-not (process-buffer proc))
      (should (eq (process-sentinel proc) #'ignore))
      (should-not (process-live-p proc))
      (should (eq (buffer-live-p owner) (not close)))
      (unless close (should (zerop (buffer-size))))
      (traceforge-run-console--sentinel proc "")
      (should-not tf-rc-results))))

(ert-deftest tf-rc-consume-stop () (tf-rc-consume-cancel nil nil))
(ert-deftest tf-rc-consume-stop-error () (tf-rc-consume-cancel nil t))
(ert-deftest tf-rc-consume-close () (tf-rc-consume-cancel t nil))
(ert-deftest tf-rc-consume-close-error () (tf-rc-consume-cancel t t))

(ert-deftest tf-rc-consume-switch ()
  (with-temp-buffer
    (let ((other (current-buffer)))
      (tf-rc-direct
        (let ((owner (current-buffer)))
          (tf-rc-consume-start tf-rc-consume-format
                               (lambda (text)
                                 (push (cons (current-buffer) text) tf-rc-parts)
                                 (set-buffer other)))
          (tf-rc-finished 0)
          (should (seq-every-p (lambda (part) (eq owner (car part))) tf-rc-parts))
          (should (string-search "紅色😀" (mapconcat #'cdr (reverse tf-rc-parts) "")))))
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-consume-old ()
  (let (old)
    (tf-rc-direct
      (setq old (tf-rc-consume-start tf-rc-idle #'tf-rc-collect))
      (traceforge-run-console-stop))
    (tf-rc-direct
      (tf-rc-consume-start tf-rc-echo #'tf-rc-collect)
      (set-process-buffer old (current-buffer))
      (traceforge-run-console--receive old "late")
      (set-process-buffer old nil)
      (tf-rc-finished 0)
      (should (equal (apply #'concat (reverse tf-rc-parts)) "結束輸入\n")))))

(defconst tf-rc-binary-field ":binary")
(defconst tf-rc-binary-tail (unibyte-string 13 10 13 255 0 192 128))

(defun tf-rc-binary-config (fn)
  "將所有位元組交給 FN，標準錯誤的末段含 CRLF、單獨 CR、NUL 和無效 UTF-8。"
  (let ((cfg (tf-rc-consume-config tf-rc-idle fn)))
    (plist-put cfg :arguments
               '("-c" "import sys;sys.stdout.buffer.write(bytes(range(256))*4097);sys.stdout.flush();sys.stderr.buffer.write(bytes([13,10,13,255,0,192,128]))"))
    (plist-put cfg :binary t)))

(ert-deftest tf-rc-binary-interactive ()
  (tf-rc-build-error (plist-put (tf-rc-config tf-rc-idle) :binary t) tf-rc-binary-field))

(ert-deftest tf-rc-binary-invalid ()
  (dolist (value '(1 "t" raw))
    (tf-rc-build-error (plist-put (tf-rc-binary-config #'ignore) :binary value) tf-rc-binary-field)))

(ert-deftest tf-rc-binary-main ()
  (let ((cfg (plist-put (tf-rc-config tf-rc-success) :before (tf-rc-builder tf-rc-success))))
    (tf-rc-build-error (plist-put cfg :binary t) tf-rc-binary-field)))

(ert-deftest tf-rc-binary-build ()
  (let ((step (plist-put (tf-rc-builder tf-rc-success) :binary t)))
    (tf-rc-build-error (plist-put (tf-rc-config tf-rc-success) :before step) tf-rc-binary-field)))

(ert-deftest tf-rc-binary-stream ()
  (tf-rc-direct
    (let* ((cfg (tf-rc-binary-config #'tf-rc-collect))
           (request (traceforge-run-console-prepare cfg tf-rc-lib))
           (block (apply #'unibyte-string (number-sequence 0 255)))
           (expected (concat (apply #'concat (make-list 4097 block)) tf-rc-binary-tail))
           at-end)
      (plist-put cfg :binary nil)
      (traceforge-run-console-start
       request (lambda (code reason)
                 (setq at-end (apply #'concat (reverse tf-rc-parts)))
                 (push (list code reason (current-buffer)) tf-rc-results)))
      (tf-rc-finished 0)
      (should (length> tf-rc-parts 1))
      (should-not (seq-some #'multibyte-string-p tf-rc-parts))
      (should (= (length expected) (length at-end)))
      (should (equal (secure-hash 'sha256 expected) (secure-hash 'sha256 at-end)))
      (should (zerop (buffer-size))))))

(ert-deftest tf-rc-binary-nil ()
  (dolist (build '(nil t))
    (tf-rc-direct
      (let ((cfg (plist-put (tf-rc-config tf-rc-success) :binary nil)))
        (when build
          (setq cfg (plist-put cfg :before (plist-put (tf-rc-builder tf-rc-success) :binary nil))))
        (tf-rc-check-start cfg)
        (tf-rc-finished 0)
        (should (derived-mode-p 'comint-mode))
        (should (string-search "完成 0\n" (buffer-string)))
        (when build (tf-rc-built-first)))))
  (tf-rc-direct
    (let ((cfg (tf-rc-consume-config tf-rc-consume-format #'tf-rc-collect)))
      (tf-rc-check-start (plist-put cfg :binary nil))
      (tf-rc-finished 0)
      (should (equal (apply #'concat (reverse tf-rc-parts)) "10%\r20%\n\e[31m紅色😀\e[0m\n")))))

(ert-deftest tf-rc-binary-diagnostic ()
  (tf-rc-direct
    (let ((target (expand-file-name "bad-binary.exe" tf-rc-root)))
      (write-region "無法啟動" nil target nil 'silent)
      (tf-rc-check-start (plist-put (tf-rc-binary-config #'tf-rc-collect) :program target))
      (tf-rc-wait (lambda () tf-rc-results))
      (should (equal tf-rc-results (list (list nil "無法啟動主程式" (current-buffer)))))
      (should-not tf-rc-parts))))

(defun tf-rc-binary-interrupt (stop)
  "接收第一段時由 STOP 選擇停止或報錯，兩者均不得再交付資料。"
  (tf-rc-direct
    (let ((cfg (tf-rc-binary-config
                (lambda (part)
                  (push part tf-rc-parts)
                  (if stop (traceforge-run-console-stop) (error "%s" tf-rc-consume-reason))))))
      (tf-rc-check-start cfg)
      (tf-rc-wait (lambda () (not (traceforge-run-console-live-p))))
      (should (length= tf-rc-parts 1))
      (should-not (multibyte-string-p (car tf-rc-parts)))
      (should (equal tf-rc-results (unless stop (list (list nil tf-rc-consume-reason (current-buffer)))))))))

(ert-deftest tf-rc-binary-stop () (tf-rc-binary-interrupt t))
(ert-deftest tf-rc-binary-error () (tf-rc-binary-interrupt nil))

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
