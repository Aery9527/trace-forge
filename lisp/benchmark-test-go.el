;;; benchmark-test-go.el --- 量測 Go 測試選取與設定 -*- lexical-binding: t; -*-

(require 'json)
(require 'go-mode)
(require 'traceforge-test-go)

(defconst tf-tg-bench-count 30 "首次呼叫外的樣本數。")
(defconst tf-tg-bench-env "TF_BENCH_TEST_GO" "指向本機 Go 工具的環境變數。")

(defun tf-tg-bench-input (root count)
  "在 ROOT 的模組中產生 COUNT 個含中文的頂層測試。"
  (let ((file (expand-file-name "sample_test.go" root)))
    (with-temp-file file
      (insert "package sample\nimport \"testing\"\n")
      (dotimes (i count)
        (insert (format "func Test案例%04d(t *testing.T) {\n" i)
                "  // 註解內的 func TestFake() {}\n"
                "  t.Run(\"子測試\", func(t *testing.T) { t.Log(\"測試\") })\n}\n")))
    (find-file-noselect file)))

(defun tf-tg-bench-ms (start)
  "回傳自 START 起經過的毫秒數。"
  (* 1000 (float-time (time-subtract (current-time) start))))

(defun tf-tg-bench-sample (root count single)
  "在 ROOT 量測選取及設定，驗證 SINGLE 單項或全檔 COUNT 筆均正確。"
  (let* ((start (current-time))
         (choice (traceforge-test-go-select))
         (cfg (traceforge-test-go-configuration root choice))
         (elapsed (tf-tg-bench-ms start))
         (pattern (nth 4 (plist-get cfg :arguments))))
    (unwind-protect
        (unless (if single
                    (equal pattern (format "^Test案例%04d$" (1- count)))
                  (and (not (plist-get choice :test))
                       (= count (length (split-string pattern "|")))))
          (error "篩選條件不符"))
      (funcall (plist-get cfg :cleanup)))
    elapsed))

(defun tf-tg-bench-stats (samples)
  "計算 SAMPLES 的第 50、95 百分位及最長毫秒數。"
  (let* ((sorted (sort samples #'<)) (n (length sorted)))
    (list :p50 (nth (1- (ceiling (* n 0.50))) sorted)
          :p95 (nth (1- (ceiling (* n 0.95))) sorted)
          :max (car (last sorted)))))

(defun tf-tg-bench-last (count)
  "取得 COUNT 筆測試中最末項的名稱。"
  (format "Test案例%04d" (1- count)))

(defun tf-tg-bench-round (root count single)
  "在 ROOT 的 COUNT 筆測試中選取末項或全檔，SINGLE 為真時選末項。"
  (goto-char (point-min))
  (when single (search-forward (tf-tg-bench-last count)))
  (let* ((original (symbol-function 'traceforge-run-go-context))
         (gc-start gcs-done)
         totals contexts)
    (cl-letf (((symbol-function 'traceforge-run-go-context)
               (lambda (base file)
                 (let ((start (current-time)))
                   (prog1 (funcall original base file)
                     (push (tf-tg-bench-ms start) contexts))))))
      (dotimes (_ (1+ tf-tg-bench-count))
        (push (tf-tg-bench-sample root count single) totals)))
    (unless (= (length contexts) (length totals)) (error "工具環境呼叫次數不符"))
    (setq totals (nreverse totals) contexts (nreverse contexts))
    (list :first (car totals) :firstContext (car contexts) :gc (- gcs-done gc-start)
          :total (tf-tg-bench-stats (cdr totals)) :context (tf-tg-bench-stats (cdr contexts)))))

(defun tf-tg-bench-check (root)
  "在 ROOT 依序選取、預檢與設定，同時量測預檢與三步總耗時。"
  (let* ((start (current-time))
         (choice (traceforge-test-go-select))
         (before (current-time))
         (name (traceforge-test-go-preview root choice))
         (preview (tf-tg-bench-ms before))
         (cfg (traceforge-test-go-configuration root choice))
         (total (tf-tg-bench-ms start)))
    (unwind-protect
        (unless (equal name (plist-get cfg :name)) (error "預檢與實際名稱不符"))
      (funcall (plist-get cfg :cleanup)))
    (cons preview total)))

(defun tf-tg-bench-series (values)
  "從逆序的 VALUES 中分列首次呼叫與後續統計。"
  (let ((samples (nreverse values)))
    (append (list :first (car samples)) (tf-tg-bench-stats (cdr samples)))))

(defun tf-tg-bench-actions (root count single)
  "在 ROOT 的 COUNT 筆測試中量測預檢和定位，SINGLE 為真時選末項。"
  (let* ((name (tf-tg-bench-last count))
         (child (concat name "/子測試"))
         (gc-start gcs-done)
         preview combined positions)
    (goto-char (point-min))
    (search-forward (concat "func " name))
    (let ((expected (match-beginning 0)))
      (unless single (goto-char (point-min)))
      (dotimes (_ (1+ tf-tg-bench-count))
        (let* ((sample (tf-tg-bench-check root))
               (start (current-time))
               (pos (traceforge-test-go-position child)))
          (push (tf-tg-bench-ms start) positions)
          (unless (= expected pos) (error "測試位置不符"))
          (push (car sample) preview)
          (push (cdr sample) combined))))
    (list :gc (- gcs-done gc-start) :preview (tf-tg-bench-series preview)
          :combined (tf-tg-bench-series combined) :position (tf-tg-bench-series positions))))

(defun tf-tg-bench-case (count)
  "在新模組量測 COUNT 個測試的檔案，先選末項再選全檔。"
  (let ((root (make-temp-file "TF-GoTestBench-" t)))
    (with-temp-file (expand-file-name "go.mod" root)
      (insert "module example.org/sample\n\ngo 1.27\n"))
    (with-current-buffer (tf-tg-bench-input root count)
      (list :count count :chars (buffer-size)
            :single (tf-tg-bench-round root count t)
            :whole (tf-tg-bench-round root count nil)
            :lastActions (tf-tg-bench-actions root count t)
            :fileActions (tf-tg-bench-actions root count nil)))))

(defun tf-tg-bench-run ()
  "在隔離的圖形工作階段量測兩種檔案大小，保留原始結果。"
  (let* ((process-environment (copy-sequence process-environment))
         (coding-system-for-write 'utf-8-unix)
         (gc-cons-threshold (max gc-cons-threshold (* 32 1024 1024)))
         (report (expand-file-name "go-test.json" user-emacs-directory))
         (data (condition-case err
                   (progn
                     (unless (display-graphic-p) (error "需要圖形工作階段"))
                     (setenv "TRACEFORGE_GO" (getenv tf-tg-bench-env))
                     (list :samples tf-tg-bench-count :small (tf-tg-bench-case 20)
                           :large (tf-tg-bench-case 1000)))
                 (error (list :error (error-message-string err))))))
    (write-region (json-encode data) nil report nil 'silent nil 'excl)
    (kill-emacs (if (plist-get data :error) 1 0))))

(when (getenv tf-tg-bench-env)
  (add-hook 'window-setup-hook #'tf-tg-bench-run 95))

;;; benchmark-test-go.el ends here
