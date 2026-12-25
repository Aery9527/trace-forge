;;; benchmark-tests.el --- 量測測試結果雙窗格的更新與重畫 -*- lexical-binding: t; -*-

;;; code-mereology-leaf: lisp/sd-leaf-tests.md
(require 'traceforge-tests)
(require 'traceforge-appearance)
(require 'json)

(defconst tf-ts-bench-count 20 "各情境首次顯示後的更新次數。")
(defconst tf-ts-bench-max 4096 "大型測試樹的測試數。")
(defconst tf-ts-bench-block 8192 "每段合成輸出的字元數。")
(defconst tf-ts-bench-chunks 127 "長輸出的段數。")
(defconst tf-ts-bench-first "Test0000" "第一項測試的完整名稱。")

(defun tf-ts-bench-feed (state data)
  "把 DATA 當成單行 Go 測試事件送入 STATE。"
  (traceforge-test-go-events-feed state (concat (json-encode data) "\n")))

(defun tf-ts-bench-log (state text)
  "將 TEXT 送到 STATE 第一項測試。"
  (tf-ts-bench-feed state (list :Action "output" :Test tf-ts-bench-first :Output text)))

(defun tf-ts-bench-action (state action i)
  "將 ACTION 送至 STATE 的第 I 項，從零起算。"
  (tf-ts-bench-feed state (list :Action action :Test (format "Test%04d" i) :Elapsed 0.125)))

(defun tf-ts-bench-sample (size long)
  "建立 SIZE 個執行中測試，LONG 為真時第一項帶有大量單行輸出。"
  (let ((state (traceforge-test-go-events-create)))
    (tf-ts-bench-feed state '(:Action "start" :Package "example.org/sample"))
    (dotimes (i size) (tf-ts-bench-action state "run" i))
    (when long
      (dotimes (_ tf-ts-bench-chunks) (tf-ts-bench-log state (make-string tf-ts-bench-block ?x))))
    state))

(defun tf-ts-bench-time (action)
  "量測 ACTION 與後續重畫，回傳兩者各自耗時、總耗時與 GC 次數。"
  (let ((before gcs-done) (start (current-time)))
    (funcall action)
    (let ((middle (current-time)))
      (redisplay t)
      (let ((end (current-time)))
        (vector (* 1000 (float-time (time-subtract middle start)))
                (* 1000 (float-time (time-subtract end middle)))
                (* 1000 (float-time (time-subtract end start)))
                (- gcs-done before))))))

(defun tf-ts-bench-check (state left expected)
  "核對 STATE 事件完整、LEFT 列數與 EXPECTED 一致。"
  (let ((summary (traceforge-test-go-events-summary state)))
    (when (or (plist-get summary :lost) (plist-get summary :truncated)
              (not (= expected (with-current-buffer left (count-lines (point-min) (point-max))))))
      (error "結果樹資料與量測條件不符"))))

(defconst tf-ts-bench-active 8 "預設篩選組同時保留的執行中測試數。")

(defun tf-ts-bench-grow (state total i)
  "在 STATE 加入下一項並完成一項。TOTAL 是最終數量，I 是更新序號。"
  (let ((next (+ (- total tf-ts-bench-count) i)))
    (tf-ts-bench-action state "run" next)
    (tf-ts-bench-feed state (list :Action "output" :Test (format "Test%04d" next) :Output "."))
    (tf-ts-bench-action state "pass" (- next tf-ts-bench-active))))

(defun tf-ts-bench-round (size long mode)
  "量測共 SIZE 項測試。LONG 增加長輸出，MODE 為 single 時選第一項，grow 時逐步新增。"
  (let* ((grow (eq mode 'grow))
         (initial (if grow (- size tf-ts-bench-count) size))
         (state (tf-ts-bench-sample initial long))
         (left (generate-new-buffer " *results*"))
         (right (generate-new-buffer " *output*"))
         (traceforge-tests--passed (not grow))
         (options (list :name "sample_test.go" :events state :notify #'ignore))
         first updates)
    (unwind-protect
        (progn
          (when grow
            (dotimes (i (- initial tf-ts-bench-active)) (tf-ts-bench-action state "pass" i)))
          (set-window-buffer (selected-window) left)
          (set-window-buffer (next-window) right)
          (setq first (tf-ts-bench-time (lambda () (traceforge-tests-attach left right options))))
          (execute-kbd-macro (if (eq mode 'single) [home down] [home]))
          (redisplay t)
          (dotimes (i tf-ts-bench-count)
            (cond (grow (tf-ts-bench-grow state size i))
                  ((> size 1) (tf-ts-bench-action state "pass" (- size i 1))))
            (unless grow (tf-ts-bench-log state "."))
            (push (tf-ts-bench-time (lambda () (traceforge-tests-refresh left))) updates))
          (tf-ts-bench-check state left (1+ (if grow tf-ts-bench-active size)))
          (unless (= (with-current-buffer right (buffer-size))
                     (+ tf-ts-bench-count (if long (* tf-ts-bench-block tf-ts-bench-chunks) 0)))
            (error "輸出長度不符"))
          (list :first first :updates (vconcat (nreverse updates))))
      (kill-buffer right)
      (kill-buffer left))))

(defun tf-ts-bench-measure ()
  "以同一程序的兩個可見窗格依序量測六種負載。"
  (unless (display-graphic-p) (error "需要 Windows 圖形工作階段"))
  (traceforge-appearance-apply '(:theme "Islands Dark" :scheme "Islands Dark"))
  (delete-other-windows)
  (split-window-right)
  (let ((gc-cons-threshold (max gc-cons-threshold (* 32 1024 1024))))
    (list :width (frame-width) :height (frame-height)
          :tree (tf-ts-bench-round tf-ts-bench-max nil nil)
          :long (tf-ts-bench-round 1 t nil)
          :both (tf-ts-bench-round tf-ts-bench-max t nil)
          :item (tf-ts-bench-round tf-ts-bench-max t 'single)
          :normal (tf-ts-bench-round 1000 nil 'grow)
          :full (tf-ts-bench-round tf-ts-bench-max nil 'grow))))

(defun tf-ts-bench-run ()
  "輸出逐筆耗時至獨立使用者目錄，結束本次量測工作階段。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (data (condition-case err (tf-ts-bench-measure)
                 (error (list :error (error-message-string err))))))
    (write-region (json-encode data) nil (expand-file-name "results.json" user-emacs-directory) nil 'silent nil 'excl)
    (kill-emacs (if (plist-get data :error) 1 0))))

(when (getenv "TF_BENCH_TESTS")
  (add-hook 'window-setup-hook #'tf-ts-bench-run 95))

;;; benchmark-tests.el ends here
