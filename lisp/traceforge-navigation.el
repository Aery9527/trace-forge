;;; traceforge-navigation.el --- 文件跳轉 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-trust)
(require 'traceforge-workbench)

(defun traceforge-navigation--open (file)
  "在中央開啟 FILE，專案外只接受 Go 檔，首次開啟時設為唯讀。"
  (let* ((root (or (traceforge-workbench-root) (user-error "工作台尚未啟動")))
         (outside (not (string-prefix-p (traceforge-trust-directory root)
                                        (traceforge-trust-directory file) t))))
    (when (and outside (not (string-suffix-p ".go" file t)))
      (user-error "專案外只可跳到 Go 來源檔"))
    (let ((existing (and outside (find-buffer-visiting file)))
          (query-about-changed-file nil)
          (revert-without-query nil))
      (traceforge-workbench-open file)
      (when (and outside (not (eq existing (current-buffer))))
        (read-only-mode 1)))))

(defun traceforge-navigation--target (position coding)
  "從完整文件起算 POSITION 的行，使用 CODING 換算欄位，保留原游標。"
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      ;; 最後一行沒有換行時，forward-line 也可能回傳零並停在行尾。
      (unless (and (zerop (forward-line (car position))) (bolp))
        (user-error "目標行不存在，檔案可能已變更"))
      (funcall coding (cdr position))
      (point))))

(defun traceforge-navigation-jump (file position coding)
  "在工作台開啟 FILE，依 CODING 移到 POSITION 指定的零起算行與欄。"
  (cl-check-type file string)
  (cl-check-type position cons)
  (cl-check-type (car position) (satisfies natnump))
  (cl-check-type (cdr position) (satisfies natnump))
  (cl-check-type coding function)
  (traceforge-navigation--open file)
  (let ((target (traceforge-navigation--target position coding)))
    (unless (<= (point-min) target (point-max)) (widen))
    (goto-char target)
    (deactivate-mark)
    (unless (pos-visible-in-window-p target) (recenter))))

(provide 'traceforge-navigation)
;;; traceforge-navigation.el ends here
