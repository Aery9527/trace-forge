;;; benchmark-git-history-diff.el --- Git Log 歷史差異量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -HistoryDiffBenchmark 在隔離工作台載入。
(require 'ert)
(require 'json)

(defvar tf-hd--calls nil)
(defvar tf-hd--phases nil)
(defvar tf-hd--outer nil)
(defvar tf-hd--start nil)
(defvar tf-hd--last nil)
(defvar tf-hd--gap nil)
(defvar tf-hd--display nil)
(defvar tf-hd--total nil)

(defun tf-hd--now ()
  "回傳時間與累計垃圾回收秒數。"
  (cons (float-time) gc-elapsed))

(defun tf-hd--elapsed (start &optional end)
  "回傳 START 到 END 或目前的總毫秒及垃圾回收毫秒。"
  (let ((stop (or end (tf-hd--now))))
    (vector (* 1000 (- (car stop) (car start))) (* 1000 (- (cdr stop) (cdr start))))))

(defun tf-hd--record-gap (end)
  "更新顯示前至 END 的最長重畫間隔。"
  (let ((gap (tf-hd--elapsed tf-hd--last end)))
    (when (> (aref gap 0) (aref tf-hd--gap 0)) (setq tf-hd--gap gap))
    (setq tf-hd--last end)))

(defun tf-hd--watch (name fn &rest args)
  "記錄 NAME 的 FN 呼叫，只計最外層。ARGS 用來核對查詢階段。"
  (when (eq name 'traceforge-git-query--launch) (push (cadr args) tf-hd--phases))
  (if (or tf-hd--outer (not tf-hd--start))
      (apply fn args)
    (let ((tf-hd--outer (tf-hd--now)))
      (prog1 (apply fn args)
        ;; 交付中的核對部分在顯示入口結算。
        (unless tf-hd--total
          (push (vconcat (tf-hd--elapsed tf-hd--outer) (vector (symbol-name name))) tf-hd--calls))))))

(defun tf-hd--show (fn &rest args)
  "從 FN 接收 ARGS 到雙欄重畫完成為止。"
  (let ((begin (tf-hd--now)))
    (tf-hd--record-gap begin)
    (push (vconcat (tf-hd--elapsed tf-hd--outer begin) ["deliver"]) tf-hd--calls)
    (prog1 (apply fn args)
      (redisplay t)
      (let ((end (tf-hd--now)))
        (setq tf-hd--total (tf-hd--elapsed tf-hd--start end)
              tf-hd--display (tf-hd--elapsed begin end))))))

(defun tf-hd--key (key)
  "執行 KEY 並重畫視窗。"
  (set-buffer (window-buffer))
  (execute-kbd-macro key)
  (set-buffer (window-buffer))
  (redisplay t))

(defun tf-hd--setup ()
  "開啟 Log，核對模組來源並聚焦變更。"
  (traceforge-workbench-focus)
  (set-frame-size nil 185 49)
  (redisplay t)
  (should (bound-and-true-p traceforge-git-mode))
  (should (equal traceforge-git-cache-directory traceforge-run-cache-directory))
  (should (byte-code-function-p (symbol-function 'traceforge-git-query-compare-change)))
  (should (file-equal-p (symbol-file 'traceforge-git-query-compare-change 'defun)
                        (expand-file-name "traceforge-git-query.elc" traceforge-git-cache-directory)))
  (should (file-equal-p (symbol-file 'traceforge-git-show-diff 'defun)
                        (expand-file-name "traceforge-git.el" traceforge-git-directory)))
  (tf-hd--key (kbd "M-9"))
  (let ((end (+ 6 (float-time))))
    (while (and (not traceforge-git-inspector--complete) (< (float-time) end))
      (accept-process-output nil 0.005)))
  (should (equal traceforge-git-inspector--complete (getenv "TF_OID_second")))
  (select-window (get-buffer-window traceforge-git-inspector--files))
  (redisplay t)
  (should-not (featurep 'traceforge-git-diff))
  (dolist (fn '(traceforge-git-query-compare-change traceforge-git-query--launch
                traceforge-git-query--receive traceforge-git-query--done
                traceforge-git-query--resume traceforge-git--deliver))
    (advice-add fn :around (apply-partially #'tf-hd--watch fn)))
  (advice-add 'traceforge-git--display :around #'tf-hd--show))

(defun tf-hd--check (line)
  "核對兩側標題、游標、LINE 的內容及可見性。"
  (let ((left (traceforge-workbench-editor-window)) (right (selected-window)))
    (should-not (eq left right))
    (dolist (win (list left right))
      (let ((oid (getenv (if (eq win left) "TF_OID_first" "TF_OID_second")))
            (data (if (eq win left) "測試資料" "變更資料")))
        (with-current-buffer (window-buffer win)
          (should (eq major-mode 'traceforge-git-diff-mode))
          (should (string-search (substring oid 0 8)
                                 (format-mode-line header-line-format nil win (current-buffer))))
          (save-excursion
            (goto-char (window-point win))
            (should (= line (line-number-at-pos)))
            (should (pos-visible-in-window-p (point) win))
            (should (equal (buffer-substring-no-properties (line-beginning-position) (line-end-position))
                           (format "第%05d行 %s %s" line data (make-string 64 ?a))))))))))

(defun tf-hd--jump (key line)
  "量測 KEY 到重畫完成，再核對 LINE。"
  (let ((start (tf-hd--now)))
    (tf-hd--key key)
    (prog1 (tf-hd--elapsed start) (tf-hd--check line))))

(defun tf-hd--close ()
  "關閉差異，確認暫存目錄、查詢與計時器已釋放。"
  (tf-hd--key (kbd "C-<f4>"))
  (should-not (or traceforge-git--preview traceforge-git--reading traceforge-git--watch
                  traceforge-git--timer traceforge-git-query--current traceforge-git-query--pending
                  (directory-files (expand-file-name "cache/diff" user-emacs-directory)
                                   nil directory-files-no-dot-files-regexp)
                  (seq-some (lambda (timer)
                              (memq (timer--function timer)
                                    '(traceforge-git-diff--sync traceforge-git-query--timeout
                                      traceforge-git-query--retry traceforge-git--deliver
                                      traceforge-git--watch-reading)))
                            timer-list)))
  (select-window (get-buffer-window traceforge-git-inspector--files))
  (redisplay t))

(defun tf-hd--sample ()
  "取得一輪由變更清單到雙欄預覽與往返跳轉的紀錄。"
  (should (eq (window-buffer) traceforge-git-inspector--files))
  (let* ((tf-hd--calls nil) (tf-hd--phases nil) (tf-hd--gap [0 0])
         (tf-hd--total nil) (tf-hd--display nil) (key (kbd "C-d"))
         (tf-hd--start (tf-hd--now)) (tf-hd--last tf-hd--start) elapsed)
    (let ((tf-hd--outer tf-hd--start))
      (tf-hd--key key)
      (setq elapsed (tf-hd--elapsed tf-hd--start)))
    (should-not tf-hd--total)
    (tf-hd--record-gap (tf-hd--now))
    (while (and traceforge-git--reading (< (float-time) (+ 8 (car tf-hd--start))))
      (accept-process-output nil 0.005)
      (unless tf-hd--total (redisplay t))
      (unless tf-hd--total (tf-hd--record-gap (tf-hd--now))))
    (should tf-hd--total)
    (should (equal (reverse tf-hd--phases) '(root left right diff)))
    (should traceforge-git--preview)
    (tf-hd--check 100)
    (prog1 (list :key elapsed :calls (vconcat (nreverse tf-hd--calls))
                 :gap tf-hd--gap :display tf-hd--display :total tf-hd--total
                 :next (tf-hd--jump [f7] 9900) :prev (tf-hd--jump [S-f7] 100))
      (tf-hd--close))))

(defun tf-hd--measure ()
  "記錄首次及後續二十輪，不改變啟動器的垃圾回收設定。"
  (tf-hd--setup)
  (let ((first (tf-hd--sample)) warm)
    (dolist (pair '((traceforge-git-log-open . "traceforge-git-log.el")
                    (traceforge-git-inspector-open . "traceforge-git-inspector.el")
                    (traceforge-git-diff-show . "traceforge-git-diff.el")
                    (traceforge-git-patch-parse . "traceforge-git-patch.el")
                    (traceforge-git-files-diff . "traceforge-git-files.el")))
      (should (file-equal-p (symbol-file (car pair) 'defun)
                            (expand-file-name (cdr pair) traceforge-git-directory))))
    (dotimes (_ 20) (push (tf-hd--sample) warm))
    (json-serialize (list :first first :warm (vconcat (nreverse warm))))))

(defun tf-hd--run ()
  "全部通過才輸出量測資料。"
  (let ((coding-system-for-write 'utf-8-unix) (status 1) report)
    (condition-case err
        (setq report (tf-hd--measure) status 0)
      ((error quit) (setq report (error-message-string err))))
    (write-region report nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(when (getenv "TF_ERT_LOG")
  (add-hook 'window-setup-hook (lambda () (run-at-time 0.55 nil #'tf-hd--run)) 95)
  (run-at-time 110 nil #'kill-emacs 1))

;;; benchmark-git-history-diff.el ends here
