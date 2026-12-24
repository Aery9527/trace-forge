;;; code-mereology-leaf: lisp/sd-leaf-problems.md -*- lexical-binding: t; -*-
(defvar-local tf-bpr-publish nil "文件的 Flymake 回報入口。")
(defvar tf-bpr-start nil "切換分頁的按鍵時間。")
(defvar tf-bpr-duration nil "本次重建至重繪的毫秒數。")

(defun tf-bpr-backend (report &rest _)
  "保存測試後端的 REPORT。"
  (setq tf-bpr-publish report))

(defun tf-bpr-report (label)
  "每行回報一個帶有 LABEL 的錯誤。"
  (funcall tf-bpr-publish
           (cl-loop for i from 1 to 500 for pos from 1 by 3
                    collect (flymake-make-diagnostic (current-buffer) pos (+ pos 2)
                                                     :error (format "%s %d" label i)))
           :region (cons (point-min) (point-max))))

(defun tf-bpr-init (label)
  "在目前分頁建立以 LABEL 辨識的診斷集合。"
  (setq-local flymake-diagnostic-functions '(tf-bpr-backend)
              flymake-no-changes-timeout nil flymake-start-on-flymake-mode nil)
  (flymake-mode 1)
  (flymake-start)
  (tf-bpr-report label))

(defun tf-bpr-check (label)
  "核對可見清單的 LABEL、筆數與來源。"
  (unless (get-buffer-window traceforge-problems--panel) (error "問題清單未開啟"))
  (with-current-buffer traceforge-problems--panel
    (unless (and (= (count-lines (point-min) (point-max)) 500)
                 (eq flymake--diagnostics-buffer-source (window-buffer (traceforge-workbench-editor-window)))
                 (string-search label (buffer-string)))
      (error "回報內容不符 %s" label))))

(defun tf-bpr-elapsed (start)
  "從 START 計時到完成重繪。"
  (redisplay t)
  (* 1000.0 (float-time (time-since start))))

(defun tf-bpr-key (key)
  "量測按下 KEY 到清單重繪。"
  (let ((start (current-time)) (this-command #'ignore))
    (execute-kbd-macro key)
    (tf-bpr-elapsed start)))

(defun tf-bpr-move (key direction)
  "按 KEY 並核對清單移動方向 DIRECTION。"
  (let* ((before (line-number-at-pos)) (ms (tf-bpr-key key))
         (distance (* direction (- (line-number-at-pos) before))))
    (unless (and (eq (current-buffer) traceforge-problems--panel)
                 (if (member key '([up] [down])) (= distance 1) (> distance 1)))
      (error "問題清單未依按鍵移動 %S" key))
    ms))

(defun tf-bpr-render (render window)
  "記錄 RENDER 更新 WINDOW 的耗時。分頁切換從按鍵起算。"
  (let ((start (or tf-bpr-start (current-time))))
    (funcall render window)
    (setq tf-bpr-duration (tf-bpr-elapsed start))))

(defun tf-bpr-change (label)
  "量測一次回報或切換分頁，結果須包含 LABEL。"
  (let ((tf-bpr-start nil) (tf-bpr-duration nil) (limit (time-add nil 3)))
    (if (equal label "更新")
        (tf-bpr-report label)
      (setq tf-bpr-start (current-time))
      (tf-bpr-key (kbd "M-<right>")))
    (while (and (not tf-bpr-duration) (time-less-p nil limit)) (sleep-for 0.005))
    (unless tf-bpr-duration (error "等候工具窗更新逾時 %s" label))
    (tf-bpr-check label)
    (unless (eq (selected-window) (traceforge-workbench-editor-window)) (error "焦點已離開編輯區"))
    tf-bpr-duration))

(defun tf-bpr-run ()
  "首次開啟後量測清單操作與更新。"
  (unless (and (display-graphic-p) (eq system-type 'windows-nt)
               (not (featurep 'traceforge-problems)) (not (featurep 'flymake))
               (byte-code-function-p (symbol-function 'traceforge-code-problems)))
    (error "工作台啟動或延後載入狀態不符"))
  (require 'flymake)
  (traceforge-workbench-open (expand-file-name "peer.txt" traceforge-project-root))
  (tf-bpr-init "鄰檔")
  (traceforge-workbench-open (expand-file-name "main.txt" traceforge-project-root))
  (tf-bpr-init "原檔")
  (redisplay t)
  (when (featurep 'traceforge-problems) (error "問題清單提前載入"))
  (let ((first (tf-bpr-key (kbd "M-6"))))
    (tf-bpr-check "原檔")
    (let ((down (tf-bpr-move [down] 1)) (up (tf-bpr-move [up] -1))
          (next (tf-bpr-move [next] 1)) (prior (tf-bpr-move [prior] -1)))
      (tf-bpr-key [escape])
      (advice-add 'traceforge-problems--render :around #'tf-bpr-render)
      `((version . ,emacs-version) (open . ,first) (down . ,down) (up . ,up)
        (pageDown . ,next) (pageUp . ,prior) (update . ,(tf-bpr-change "更新"))
        (switch . ,(tf-bpr-change "鄰檔"))))))

(defun tf-bpr-main ()
  "在獨立工作台記錄結果或失敗原因，完成後結束行程。"
  (let ((result (condition-case failure (tf-bpr-run)
                  ((error quit) `((failure . ,(error-message-string failure))))))
        (coding-system-for-write 'utf-8-unix))
    (write-region (json-serialize result) nil (expand-file-name "report.json" user-emacs-directory)
                  nil 'silent)
    (kill-emacs)))

(add-hook 'window-setup-hook (lambda () (run-at-time 0.25 nil #'tf-bpr-main)) 96)
