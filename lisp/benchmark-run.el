;;; benchmark-run.el --- 量測 Go 和 Python 測試操作與長輸出期間的反應 -*- lexical-binding: t; -*-

;;; code-mereology-leaf: lisp/sd-leaf-run.md
(require 'json)
(load (expand-file-name "../tests/run.el" (file-name-directory load-file-name)) nil t t)
(remove-hook 'window-setup-hook #'tf-rx-run)

(defconst tf-br-size 1000 "快速測試或子測試的數量。")
(defconst tf-br-last (format "%04d" (1- tf-br-size)) "最後一項的編號。")
(defconst tf-br-quick (concat "Test" tf-br-last) "操作量測時選擇的測試。")
(defconst tf-br-many "TestMany" "長輸出測試名稱。")
(defconst tf-br-first "marker-0000 " "用來確認首項已輸出的標記。")
(defvar tf-br-refreshes nil "各次更新含重畫的毫秒數、回收次數及回收毫秒數。")
(defvar tf-br-events nil "本次結算的事件集合。")

(defun tf-br-ms (start &optional end)
  "計算 START 到 END 的毫秒數，省略 END 時使用目前時間。"
  (* 1000 (float-time (time-subtract (or end (current-time)) start))))

(defun tf-br-source (many)
  "建立快速測試，或以 MANY 選擇有長輸出的子測試。"
  (erase-buffer)
  (insert tf-rx-go-main)
  (if many
      (insert "import (\"testing\"; \"fmt\"; \"strings\"; \"time\")\n"
              "func " tf-br-many "(t *testing.T) {\n"
              "  payload := strings.Repeat(\"x\", 700)\n"
              (format "  for i:=0; i<%d; i++ {\n" tf-br-size)
              "    t.Run(fmt.Sprintf(\"%04d\", i), func(t *testing.T) {\n"
              "      t.Logf(\"marker-%04d %s\", i, payload)\n"
              "    })\n"
              "    if (i+1)%25==0 {time.Sleep(150*time.Millisecond)}\n  }\n}\n")
    (insert "import \"testing\"\n")
    (dotimes (i tf-br-size)
      (insert (format "func Test%04d(t *testing.T) {}\n" i))))
  (save-buffer)
  (tf-rt-point (if many tf-br-many tf-br-quick))
  (recenter)
  (redisplay t))

(defun tf-br-menu ()
  "修改測試檔，再以右鍵事件建立選單，攔下顯示動作並核對名稱。"
  (save-excursion (goto-char (point-max)) (insert "// change\n"))
  (tf-br-context (concat "Run '" tf-br-quick " in demo'")))

(defun tf-br-context (label)
  "在游標位置建立右鍵選單，計時並核對 LABEL。"
  (redisplay t)
  (let ((event (vector (list 'mouse-3 (posn-at-point (point))))) found start)
    (cl-letf (((symbol-function 'x-popup-menu)
               (lambda (_ menu)
                 (map-keymap (lambda (_ item) (when (equal (cadr item) label) (setq found t))) menu)
                 nil)))
      (setq start (current-time))
      (execute-kbd-macro event)
      (prog1 (tf-br-ms start) (should found)))))

(defun tf-br-key (key)
  "送出 KEY 並計時至強制重畫完成。"
  (let ((start (current-time)))
    (execute-kbd-macro key)
    (redisplay t)
    (tf-br-ms start)))

(defun tf-br-launch (key)
  "量測 KEY 的左右窗格重畫與完成時間。"
  (let ((old traceforge-run--buffer)
        (start (current-time))
        (paint (tf-br-key key)))
    (should-not (eq old traceforge-run--buffer))
    (tf-rt-panes)
    (let* ((pair (tf-rt-done))
           (end (tf-br-ms start))
           (output (tf-rx-text (cdr pair))))
      (should (string-search (concat "--- PASS: " tf-br-quick) output))
      (should-not (string-search "Test0000" output))
      (vector paint end))))

(defun tf-br-operations ()
  "先做一次冷啟動，右鍵最後的修改保留到第一次暖啟動。"
  (tf-br-source nil)
  (let* ((cold (tf-br-launch tf-rx-current))
         (menu (cl-loop repeat 20 collect (tf-br-menu)))
         (launch (cl-loop repeat 20 collect (tf-br-launch tf-rx-current)))
         (rerun (cl-loop repeat 5 collect (tf-br-launch tf-rx-rerun))))
    (list :cold cold :menu (vconcat menu) :launch (vconcat launch) :rerun (vconcat rerun))))

(defun tf-br-refresh (refresh left)
  "記錄 REFRESH 更新 LEFT 並重畫的耗時，包含結算更新。"
  (let ((start (current-time)) (before gcs-done) (elapsed gc-elapsed))
    (funcall refresh left)
    (redisplay t)
    (push (vector (tf-br-ms start) (- gcs-done before) (* 1000 (- gc-elapsed elapsed)))
          tf-br-refreshes)))

(defun tf-br-finish (events _)
  "保留已結算的 EVENTS 供核對。"
  (setq tf-br-events events))

(defun tf-br-check (pair)
  "核對 PAIR 的輸出首尾與結算結果，避免缺資料的量測通過。"
  (let ((summary (traceforge-test-go-events-summary tf-br-events))
        (output (tf-rx-text (cdr pair))))
    (should (eq (plist-get summary :status) 'passed))
    (should-not (plist-get summary :lost))
    (should-not (plist-get summary :truncated))
    (should (= (plist-get (plist-get summary :counts) :pass) tf-br-size))
    (should (string-search tf-br-first output))
    (should (string-search (concat "marker-" tf-br-last " ") output))
    (should (>= (length tf-br-refreshes) 20))
    (length output)))

(defun tf-br-intervals (source)
  "每輪等待約 20 毫秒，檢查 SOURCE 編輯區按鍵與重畫完成的間隔。"
  (let* ((start (current-time)) (last start) (pos (point)) gaps
         (limit (+ (float-time) tf-rx-timeout)))
    (while (and (not tf-br-events) (< (float-time) limit))
      (sleep-for 0.02)
      (should (eq (selected-window) (traceforge-workbench-editor-window)))
      (should (eq (current-buffer) source))
      (let ((right (= (point) pos)))
        (execute-kbd-macro (if right [right] [left]))
        (should (= (point) (if right (1+ pos) pos))))
      (redisplay t)
      (let ((now (current-time)))
        (push (tf-br-ms last now) gaps)
        (setq last now)))
    (should tf-br-events)
    (list :elapsed (tf-br-ms start last) :gaps (vconcat (nreverse gaps))
          :refresh (vconcat (reverse tf-br-refreshes)) :output (tf-br-check (tf-rt-done)))))

(defun tf-br-load ()
  "執行長輸出測試，記錄結算和更新，結束後移除量測函式。"
  (let ((source (current-buffer)) tf-br-refreshes tf-br-events)
    (advice-add 'traceforge-tests-refresh :around #'tf-br-refresh)
    (advice-add 'traceforge-test-go-events-finish :after #'tf-br-finish)
    (unwind-protect
        (progn
          (execute-kbd-macro tf-rx-current)
          (tf-br-intervals source))
      (advice-remove 'traceforge-test-go-events-finish #'tf-br-finish)
      (advice-remove 'traceforge-tests-refresh #'tf-br-refresh))))

(defun tf-br-stop ()
  "等到第二次長輸出測試開始後才量測停止。"
  (let ((owner (tf-rt-launch tf-br-many)))
    (tf-rt-output tf-br-first)
    (should (process-live-p (get-buffer-process owner)))
    (prog1 (tf-br-key tf-rx-stop)
      (should-not (get-buffer-process owner))
      (should (string-search tf-rt-stop (tf-rt-title (cdr (tf-rt-panes))))))))

(ert-deftest tf-br-run ()
  (tf-rt-with 'trusted
    (tf-rt-no-tests)
    (let ((ops (tf-br-operations)))
      (tf-br-source t)
      (message "TF-BENCH %s" (json-encode (append ops (list :load (tf-br-load) :stop (tf-br-stop))))))))

(defconst tf-br-method (concat "test" tf-br-last) "Python 量測檔的最後一個方法。")
(defvar tf-br-passed nil "觀察到首筆方法通過結果的時間。")
(defvar tf-br-stopped nil "觀察到主控台停止的時間。")

(defun tf-br-python-source (many)
  "建立 Python 測試檔。MANY 非空時，每 25 項長輸出後暫停。"
  (erase-buffer)
  (insert "import time, unittest\nclass Ledger(unittest.TestCase):\n")
  (dotimes (i tf-br-size)
    (insert (format "    def test%04d(self): print('marker-%04d '%s)" i i
                    (if many " + 'x' * 700" ""))
            (if (and many (zerop (% (1+ i) 25))) "; time.sleep(.15)" "") "\n"))
  (save-buffer)
  (tf-rt-point (unless many tf-br-method))
  (recenter)
  (redisplay t))

(defun tf-br-python-menu (head)
  "依 HEAD 決定在檔首或檔尾修改內容，建立最後一個方法的選單。"
  (save-excursion (goto-char (if head (point-min) (point-max))) (insert "# change\n"))
  (should (looking-back (regexp-quote tf-br-method) (line-beginning-position)))
  (tf-br-context (format "Run 'Unittests for alpha.Ledger.%s'" tf-br-method)))

(defun tf-br-result (events _)
  "記錄 EVENTS 首次出現通過結果的時間。"
  (when (and (not tf-br-passed)
             (= 1 (plist-get (plist-get (traceforge-test-go-events-summary events) :counts) :pass)))
    (setq tf-br-passed (current-time))))

(defun tf-br-python-key (key)
  "記錄 KEY 到重畫、觀察到方法通過、結束的時間，只允許執行最後一項。"
  (let ((old traceforge-run--buffer) tf-br-passed tf-br-events)
    (advice-add 'traceforge-test-go-events-feed :after #'tf-br-result)
    (advice-add 'traceforge-test-go-events-finish :after #'tf-br-finish)
    (unwind-protect
        (let* ((start (current-time))
               (paint (tf-br-key key))
               (pair (tf-rt-done))
               (end (tf-br-ms start))
               (summary (traceforge-test-go-events-summary tf-br-events)))
          (should-not (eq old traceforge-run--buffer))
          (should tf-br-passed)
          (should (eq (plist-get summary :status) 'passed))
          (should (= 1 (plist-get (plist-get summary :counts) :pass)))
          (should (string-search (concat "marker-" tf-br-last " ") (tf-rx-text (cdr pair))))
          (vector paint (tf-br-ms start tf-br-passed) end))
      (advice-remove 'traceforge-test-go-events-finish #'tf-br-finish)
      (advice-remove 'traceforge-test-go-events-feed #'tf-br-result))))

(defun tf-br-after-stop ()
  "記錄主控台同步停止返回的時間。"
  (setq tf-br-stopped (current-time)))

(defun tf-br-python-stop ()
  "在首段輸出後按停止，核對已收到的結果和程序。"
  (let* ((owner (tf-rt-launch nil)) (proc (get-buffer-process owner)) tf-br-stopped)
    ;; 執行中會自動追蹤目前方法，選取根後才看得到首項的輸出。
    (execute-kbd-macro tf-rx-toggle)
    (execute-kbd-macro [home])
    (tf-rt-output tf-br-first)
    (should (process-live-p proc))
    (advice-add 'traceforge-run-console-stop :after #'tf-br-after-stop)
    (unwind-protect
        (let* ((start (current-time)) (paint (tf-br-key tf-rx-stop))
               (right (cdr (tf-rt-panes))))
          (should tf-br-stopped)
          (should-not (process-live-p proc))
          (should (string-search tf-rt-stop (tf-rt-title right)))
          (should (string-search tf-br-first (tf-rx-text right)))
          (vector (tf-br-ms start tf-br-stopped) paint))
      (advice-remove 'traceforge-run-console-stop #'tf-br-after-stop))))

(ert-deftest tf-br-python ()
  (tf-rx-with 'trusted
    (let* ((group (getenv "TF_RUN_BENCH"))
           (head (equal group "python-head"))
           (tf-rx-timeout 45))
      (should-not (featurep 'traceforge-test-python))
      (tf-br-python-source (member group '("python-load" "python-stop")))
      (message "TF-BENCH %s"
               (json-encode
                (pcase group
                  ((or "python-head" "python-tail")
                   (list :cold (tf-br-python-menu head)
                         :menu (vconcat (cl-loop repeat 20 collect (tf-br-python-menu head)))))
                  ("python-run"
                   (list :cold (tf-br-python-key tf-rx-current)
                         :launch (vconcat (cl-loop repeat 20 collect (tf-br-python-key tf-rx-current)))
                         :rerun (vconcat (cl-loop repeat 5 collect (tf-br-python-key tf-rx-rerun)))))
                  ("python-load" (list :load (tf-br-load)))
                  ("python-stop" (list :stop (tf-br-python-stop)))
                  (_ (ert-fail group))))))))

(defun tf-br-main ()
  "以與 Run 測試相同的環境執行一次量測。"
  (prefer-coding-system 'utf-8)
  (setq package-user-dir (expand-file-name "packages" user-emacs-directory)
        package-directory-list nil package-archives nil package-quickstart nil
        native-comp-jit-compilation nil gc-cons-threshold (* 32 1024 1024)
        message-log-max t create-lockfiles nil)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 145 40)
  (redisplay t)
  (let ((stats (ert-run-tests-batch (if (getenv "TF_RUN_BENCH") 'tf-br-python 'tf-br-run)))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (tf-rx-passed stats) 0 1))))

(add-hook 'window-setup-hook #'tf-br-main 95)
