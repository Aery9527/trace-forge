;;; benchmark-test-go-events.el --- 量測原生執行器交付的 Go 測試事件 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-test-go-events.md

(require 'json)
(require 'traceforge-run-console)
(require 'traceforge-test-go-events)

(defconst tf-ge-bench-source (file-name-directory load-file-name) "受測 Lisp 目錄。")
(defconst tf-ge-bench-tests
  "package sample
import (\"fmt\"; \"strings\"; \"testing\")
func TestMany(t *testing.T) {
    for i := 0; i < 1000; i++ {
        t.Run(fmt.Sprint(i), func(t *testing.T) { t.Log(\"簡短輸出\") })
    }
}
func TestLong(t *testing.T) { fmt.Print(strings.Repeat(\"漢😀\", 1000000)) }
"
  "只使用標準庫。兩組分別產生大量短事件或沒有換行的長文字。")

(defun tf-ge-bench-env (base go)
  "在 BASE 隔離 GO 所需的工具環境、個人目錄與快取。"
  (let* ((home (expand-file-name "home" base))
         (temp (expand-file-name "tmp" base))
         (root (directory-file-name (expand-file-name ".." (file-name-directory go))))
         (system (getenv "SystemRoot")))
    (make-directory home)
    (make-directory temp)
    (list (concat "SystemRoot=" system) (concat "WINDIR=" system)
          (concat "PATH=" root "/bin;" system "/System32")
          (concat "USERPROFILE=" home) (concat "HOME=" home)
          (concat "APPDATA=" home) (concat "LOCALAPPDATA=" home)
          (concat "TEMP=" temp) (concat "TMP=" temp) (concat "GOTMPDIR=" temp)
          (concat "GOCACHE=" base "/cache") (concat "GOPATH=" base "/gopath")
          (concat "GOROOT=" root) "GOENV=off" "GOWORK=off" "GOTOOLCHAIN=local"
          "GO111MODULE=on" "GOFLAGS=-buildvcs=false" "GOOS=windows" "GOARCH=amd64"
          "GOPROXY=off" "GONOPROXY=none" "GOSUMDB=off" "GOVCS=*:off")))

(defun tf-ge-bench-distribution (values)
  "按最接近上界的順位傳回 VALUES 的 P50、P95 與最大值。"
  (let* ((sorted (vconcat (sort values #'<))) (n (length sorted)))
    (when (zerop n) (error "沒有收到測試事件"))
    (list :p50 (aref sorted (1- (ceiling n 2)))
          :p95 (aref sorted (1- (ceiling (* 95 n) 100)))
          :max (aref sorted (1- n)))))

(defun tf-ge-bench-check (state many)
  "核對 STATE 的末端項目及保留結果，MANY 非空時為短事件組。"
  (let ((data (traceforge-test-go-events-summary state)))
    (unless (and (eq (plist-get data :status) 'passed)
                 (not (plist-get data :lost))
                 (= (plist-get (plist-get data :counts) :pass) (if many 1000 1))
                 (if many (not (plist-get data :truncated)) (plist-get data :truncated)))
      (error "樣本結果不符 %S" data))))

(defun tf-ge-bench-wait (request complete)
  "執行 REQUEST，等到 COMPLETE 收到兩條管線的結果。"
  (let ((limit (+ (float-time) 120)))
    (unwind-protect
        (progn
          (traceforge-run-console-start request complete)
          (while (traceforge-run-console-live-p)
            (when (> (float-time) limit) (error "等待測試結束逾時"))
            (accept-process-output nil 0.01)))
      (traceforge-run-console-stop))))

(defun tf-ge-bench-round (request many)
  "量測 REQUEST 各片段的解析耗時。MANY 非空時核對短事件組。"
  (let ((state (traceforge-test-go-events-create))
        (before gcs-done) times sizes finish failure)
    (with-temp-buffer
      (cl-labels
          ((receive (_proc text)
             (let ((start (current-time)))
               (condition-case err (traceforge-test-go-events-feed state text)
                 (error (setq failure err)))
               (push (* 1000 (float-time (time-since start))) times)
               (push (length text) sizes)))
           (complete (code reason)
             (let ((start (current-time)))
               (traceforge-test-go-events-finish state (or reason code))
               (setq finish (* 1000 (float-time (time-since start)))))))
        ;; 只在本輪獨立工作台攔截輸出，不把大量 JSON 送入 comint。
        (cl-letf (((symbol-function 'traceforge-run-console--receive) #'receive))
          (tf-ge-bench-wait request #'complete))))
    (when failure (signal (car failure) (cdr failure)))
    (unless finish (error "缺少結算結果"))
    (tf-ge-bench-check state many)
    (list :count (length sizes) :gc (- gcs-done before) :finish finish
          :size (tf-ge-bench-distribution sizes) :feed (tf-ge-bench-distribution times))))

(defun tf-ge-bench-request (go base name)
  "準備在 BASE 用 GO 重跑 NAME 的請求。"
  (traceforge-run-console-prepare
   (list :program go :directory base
         :arguments (list "test" "-json" "-count=1" "-run" (concat "^" name "$") "."))
   tf-ge-bench-source))

(defun tf-ge-bench-measure (go)
  "在獨立模組使用 GO 執行兩組各三輪的量測。"
  (unless (and (display-graphic-p) (file-name-absolute-p go) (file-regular-p go))
    (error "請使用圖形視窗並指定可信任的 go.exe 完整路徑"))
  (let* ((base (make-temp-file "TF-GoEvents-" t))
         (initial-environment (tf-ge-bench-env base go))
         (coding-system-for-write 'utf-8-unix)
         (gc-cons-threshold (max gc-cons-threshold (* 32 1024 1024)))
         (many (tf-ge-bench-request go base "TestMany"))
         (long (tf-ge-bench-request go base "TestLong"))
         rows)
    (write-region "module example.org/sample\n\ngo 1.27\n" nil (expand-file-name "go.mod" base) nil 'silent)
    (write-region tf-ge-bench-tests nil (expand-file-name "sample_test.go" base) nil 'silent)
    (dotimes (_ 3)
      (push (list :many (tf-ge-bench-round many t) :long (tf-ge-bench-round long nil)) rows))
    (list :directory base :rounds (vconcat (nreverse rows)))))

(defun tf-ge-bench-main ()
  "從專用工作台讀取 TF_BENCH_GO，將量測報告寫入本次使用者目錄。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (report (expand-file-name "go-events.json" user-emacs-directory))
         (data (condition-case err (tf-ge-bench-measure (getenv "TF_BENCH_GO"))
                 (error (list :error (error-message-string err))))))
    (write-region (json-encode data) nil report nil 'silent nil 'excl)
    (kill-emacs (if (plist-get data :error) 1 0))))

(when (getenv "TF_BENCH_GO")
  (add-hook 'window-setup-hook #'tf-ge-bench-main 95))
