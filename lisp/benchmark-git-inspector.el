;;; benchmark-git-inspector.el --- Git Log 三窗格操作量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -InspectorBenchmark 在隔離工作台載入。
(require 'ert)
(require 'json)

(defvar tf-inspect--calls nil)
(defvar tf-inspect--queries nil)
(defvar tf-inspect--loading nil)
(defvar tf-inspect--deliveries nil)
(defvar tf-inspect--start nil)
(defvar tf-inspect--query nil)
(defvar tf-inspect--total nil)

(defun tf-inspect--now ()
  "回傳時間與累計垃圾回收秒數。"
  (cons (float-time) gc-elapsed))

(defun tf-inspect--elapsed (since)
  "回傳 SINCE 以來的總毫秒與垃圾回收毫秒。"
  (vector (* 1000 (- (float-time) (car since))) (* 1000 (- gc-elapsed (cdr since)))))

(defun tf-inspect--watch (name fn &rest args)
  "量測 NAME 對 FN 與 ARGS 的同步呼叫，另記錄詳情查詢到回呼的時間。"
  (let ((start (tf-inspect--now)))
    (when (eq name 'traceforge-git-query-details)
      (push (nth 1 args) tf-inspect--queries)
      (let ((callback (nth 2 args)))
        (setf (nth 2 args) (lambda (data reason)
                             (setq tf-inspect--query (tf-inspect--elapsed start))
                             (funcall callback data reason)))))
    (prog1 (apply fn args)
      (push (vconcat (tf-inspect--elapsed start) (vector (symbol-name name))) tf-inspect--calls))))

(defun tf-inspect--notice (fn text &optional oid)
  "執行 FN 顯示 TEXT，僅量測載入 OID 的通知與重畫。"
  (let ((start (tf-inspect--now)))
    (prog1 (funcall fn text oid)
      (when (and oid (equal text "載入中…"))
        (redisplay t)
        (push (cons oid (tf-inspect--elapsed start)) tf-inspect--loading)))))

(defun tf-inspect--deliver (fn request data reason)
  "執行 FN 交付 REQUEST 的 DATA 或 REASON，量至兩窗重畫完成。"
  (let ((start (tf-inspect--now)))
    (prog1 (funcall fn request data reason)
      (redisplay t)
      (setq tf-inspect--total (tf-inspect--elapsed tf-inspect--start))
      (push (cons request (tf-inspect--elapsed start)) tf-inspect--deliveries))))

(defun tf-inspect--setup ()
  "核對啟動器快取，在載入檢視前掛上量測。"
  (should (bound-and-true-p traceforge-git-mode))
  (should (bound-and-true-p traceforge-git-cache-directory))
  (should (equal traceforge-git-cache-directory traceforge-run-cache-directory))
  (dolist (pair '(("traceforge-actions.elc" . traceforge-actions-keys)
                  ("traceforge-git-query.elc" . traceforge-git-query-details)))
    (should (byte-code-function-p (symbol-function (cdr pair))))
    (should (file-equal-p (symbol-file (cdr pair) 'defun)
                          (expand-file-name (car pair) traceforge-git-cache-directory))))
  (should-not (featurep 'traceforge-git-log))
  (should-not (featurep 'traceforge-git-inspector))
  (dolist (fn '(traceforge-git-query-details traceforge-git-query--launch traceforge-git-query--done
                traceforge-git-query--receive traceforge-git-query--resume))
    (advice-add fn :around (apply-partially #'tf-inspect--watch fn)))
  (advice-add 'traceforge-git-inspector--notice :around #'tf-inspect--notice)
  (advice-add 'traceforge-git-inspector--deliver :around #'tf-inspect--deliver))

(defun tf-inspect--panes (oid pending)
  "核對 OID 所屬三窗與內容，PENDING 表示尚在查詢，回傳尺寸。"
  (should (eq (window-buffer) traceforge-git-log--buffer))
  (should (equal oid (traceforge-git-log-selected-oid)))
  (should (equal oid traceforge-git-inspector--shown))
  (let ((files traceforge-git-inspector--files) (info traceforge-git-inspector--info))
    (dolist (buffer (list files info))
      (let ((win (get-buffer-window buffer)))
        (should (window-live-p win))
        (with-current-buffer buffer
          (let ((header (format-mode-line header-line-format nil win buffer)))
            (should (string-match-p (substring oid 0 8) header))
            (cond
             (pending (should (equal "載入中…" (buffer-string))))
             ((eq buffer files)
              (should (string-match-p "200 個檔案" header))
              (should (= 200 (count-lines (point-min) (point-max)))))
             (t (should (string-match-p (concat "版本  " oid) (buffer-string)))))))))
    (vconcat (mapcar (lambda (buf)
                       (let ((win (get-buffer-window buf)))
                         (vector (window-body-width win) (window-body-height win))))
                     (list traceforge-git-log--buffer files info)))))

(defun tf-inspect--sample (key oid pending)
  "按 KEY 選取 OID，PENDING 時在查詢啟動後交回控制。"
  (let ((tf-inspect--calls nil) (tf-inspect--queries nil) (tf-inspect--loading nil)
        (tf-inspect--deliveries nil) (tf-inspect--query nil) (tf-inspect--total nil)
        (tf-inspect--start (tf-inspect--now)) elapsed)
    (execute-kbd-macro key)
    (set-buffer (window-buffer))
    (redisplay t)
    (setq elapsed (tf-inspect--elapsed tf-inspect--start))
    (while (and (not (if pending tf-inspect--loading tf-inspect--deliveries))
                (< (float-time) (+ 6 (car tf-inspect--start))))
      (accept-process-output nil 0.005))
    (should (equal (list oid) tf-inspect--queries))
    (should (equal (list oid) (mapcar #'car tf-inspect--loading)))
    (if pending
        (progn
          (should-not tf-inspect--deliveries)
          (should-not tf-inspect--query)
          (should (traceforge-git-query-active-p traceforge-git-inspector--job)))
      (should (equal (list oid) (mapcar #'car tf-inspect--deliveries)))
      (should (equal oid traceforge-git-inspector--complete))
      (should tf-inspect--query))
    (append (list :key elapsed :loading (cdar tf-inspect--loading)
                  :calls (vconcat (nreverse tf-inspect--calls)) :panes (tf-inspect--panes oid pending))
            (unless pending
              (list :query tf-inspect--query :render (cdar tf-inspect--deliveries) :total tf-inspect--total)))))

(defun tf-inspect--measure ()
  "記錄首次顯示、逐筆載入及查詢途中反向改選。"
  (traceforge-workbench-focus)
  (set-buffer (window-buffer))
  (set-frame-size nil 185 49)
  (redisplay t)
  (tf-inspect--setup)
  (let* ((ids (split-string (getenv "TF_OID_inspector") ","))
         (first (tf-inspect--sample (kbd "M-9") (car ids) nil))
         warm reverse)
    (dolist (pair '((traceforge-git-log-open . "traceforge-git-log.el")
                    (traceforge-git-inspector-open . "traceforge-git-inspector.el")))
      (should (file-equal-p (symbol-file (car pair) 'defun)
                            (expand-file-name (cdr pair) traceforge-git-directory))))
    (cl-loop for i from 1 to 20 do (push (tf-inspect--sample [down] (nth i ids) nil) warm))
    ;; 先移至基底提交並等候查詢啟動，讓每次向上都有一筆進行中的查詢。
    (tf-inspect--sample [down] (nth 21 ids) t)
    (cl-loop for i downfrom 20 to 1 do
             (should (traceforge-git-query-active-p traceforge-git-inspector--job))
             (push (tf-inspect--sample [up] (nth i ids) (> i 1)) reverse))
    (json-serialize (list :first first :warm (vconcat (nreverse warm))
                          :reverse (vconcat (nreverse reverse))))))

(defun tf-inspect--run ()
  "核對通過後才寫出量測結果。"
  (let ((coding-system-for-write 'utf-8-unix) (status 1) report)
    (condition-case err
        (setq report (tf-inspect--measure) status 0)
      ((error quit) (setq report (error-message-string err))))
    (write-region report nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(when (getenv "TF_ERT_LOG")
  (add-hook 'window-setup-hook (lambda () (run-at-time 0.55 nil #'tf-inspect--run)) 95)
  (run-at-time 110 nil #'kill-emacs 1))

;;; benchmark-git-inspector.el ends here
