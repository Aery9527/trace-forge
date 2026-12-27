;;; benchmark-git-branches.el --- 原生分支彈窗操作量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 -BranchesBenchmark 在隔離的啟動程序中載入。
(require 'ert)
(require 'json)

(defvar tf-branches-bench--peak 0.0)
(defvar tf-branches-bench--timings nil)

(defun tf-branches-bench--ms (start)
  "從 START 起已經過的毫秒數。"
  (* 1000 (- (float-time) start)))

(defun tf-branches-bench--watch (name fn &rest args)
  "記錄 NAME 呼叫 FN 與 ARGS 的同步時間，巢狀呼叫只取最大值。"
  (let ((start (float-time)))
    (prog1 (apply fn args)
      (let ((ms (tf-branches-bench--ms start)))
        (setq tf-branches-bench--peak (max tf-branches-bench--peak ms))
        (when (memq name '(traceforge-git-query-load traceforge-git-query--launch))
          (push (vector (symbol-name name) ms) tf-branches-bench--timings))))))

(defun tf-branches-bench--check ()
  "確認使用啟動器的快取，且尚未載入分支彈窗。"
  (should (bound-and-true-p traceforge-git-mode))
  (should (bound-and-true-p traceforge-git-cache-directory))
  (should (equal traceforge-git-cache-directory traceforge-run-cache-directory))
  (dolist (pair '(("traceforge-actions.elc" . traceforge-actions-keys)
                  ("traceforge-git-query.elc" . traceforge-git-query-branches)))
    (should (byte-code-function-p (symbol-function (cdr pair))))
    (should (file-equal-p (symbol-file (cdr pair) 'defun)
                          (expand-file-name (car pair) traceforge-git-cache-directory))))
  (should-not (featurep 'traceforge-git-branches)))

(defun tf-branches-bench--open ()
  "由編輯區送出預設鍵，記錄載入畫面、千筆清單可操作及同步占用。"
  (let ((tf-branches-bench--peak 0.0) (tf-branches-bench--timings nil)
        (start (float-time)) shown ready)
    (execute-kbd-macro (kbd "C-~"))
    (set-buffer (window-buffer))
    (redisplay t)
    (setq shown (tf-branches-bench--ms start))
    (should (eq (current-buffer) traceforge-git-branches--input))
    (while (and traceforge-git-branches--request (< (float-time) (+ start 6)))
      (accept-process-output nil 0.005))
    (redisplay t)
    (setq ready (tf-branches-bench--ms start))
    (should-not traceforge-git-branches--request)
    (should (length= traceforge-git-branches--matches 1000))
    (list :shown shown :ready ready :peak tf-branches-bench--peak
          :calls (vconcat (nreverse tf-branches-bench--timings)))))

(defun tf-branches-bench--filters ()
  "將一萬個合成分支交給同一彈窗，量測插入一次文字至完成重畫。"
  (let ((refs (make-traceforge-git-refs
               :rows (cl-loop for i below 10000 collect
                              (make-traceforge-git-ref :name (format "refs/heads/fix/修正.%05d" i)
                                                       :oid (make-string 40 ?a))))))
    (traceforge-git-branches--prepare refs)
    (traceforge-git-branches--filter)
    (should (length= traceforge-git-branches--matches 10000))
    (cl-loop repeat 21 collect
             (progn
               (erase-buffer)
               (redisplay t)
               (let ((start (float-time)) elapsed)
                 (insert "FIX/修正.0")
                 (redisplay t)
                 (setq elapsed (tf-branches-bench--ms start))
                 (should (length= traceforge-git-branches--matches 10000))
                 elapsed)))))

(defun tf-branches-bench--measure ()
  "分開輸出首輪及其後二十輪，暖機 P95 取由小到大的第十九筆。"
  (let ((origin (selected-window)) rounds summary)
    (set-buffer (window-buffer))
    (set-frame-size nil 130 38)
    (redisplay t)
    (tf-branches-bench--check)
    (dolist (fn '(traceforge-git-query-load traceforge-git-query--launch traceforge-git-query-branches
                  traceforge-git-query--done traceforge-git-query--receive traceforge-git-query--resume))
      (advice-add fn :around (apply-partially #'tf-branches-bench--watch fn)))
    (dotimes (i 21)
      (push (tf-branches-bench--open) rounds)
      (unless (= i 20)
        (execute-kbd-macro (kbd "<escape>"))
        (should (eq (selected-window) origin))))
    (setq rounds (nreverse rounds))
    (cl-mapc (lambda (row ms) (nconc row (list :filter ms))) rounds (tf-branches-bench--filters))
    (traceforge-git-branches-close)
    (dolist (key '(:shown :ready :peak :filter))
      (let ((sorted (sort (mapcar (lambda (row) (plist-get row key)) (cdr rounds)) #'<)))
        (setq summary (plist-put summary key (nth 18 sorted)))))
    (json-serialize (list :first (car rounds) :warm (vconcat (cdr rounds)) :p95 summary))))

(defun tf-branches-bench--run ()
  "只在所有筆數及來源核對通過後寫入成功結果。"
  (let ((coding-system-for-write 'utf-8-unix) (status 1) report)
    (condition-case err
        (setq report (tf-branches-bench--measure) status 0)
      ((error quit) (setq report (error-message-string err))))
    (write-region report nil (getenv "TF_ERT_LOG") nil 'silent)
    (kill-emacs status)))

(when (getenv "TF_ERT_LOG")
  (add-hook 'window-setup-hook (lambda () (run-at-time 0.55 nil #'tf-branches-bench--run)) 95)
  (run-at-time 110 nil #'kill-emacs 1))

;;; benchmark-git-branches.el ends here
