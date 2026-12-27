;;; traceforge-git-message.el --- 多行 Git 提交訊息草稿 -*- lexical-binding: t; -*-
(require 'subr-x)

(defvar-local traceforge-git-message--hint nil "空白文件的輸入提示。")

(defun traceforge-git-message--update (&rest _)
  "只在草稿為空時顯示提示，不寫入文字。"
  (when (and (overlayp traceforge-git-message--hint)
             (eq (overlay-buffer traceforge-git-message--hint) (current-buffer)))
    (overlay-put traceforge-git-message--hint 'after-string
                 (when (zerop (buffer-size)) (propertize "Commit Message" 'face 'shadow 'cursor 0)))))

(define-derived-mode traceforge-git-message-mode text-mode "Commit Message"
  "編輯本次工作台的提交訊息。"
  (setq-local truncate-lines nil truncate-partial-width-windows nil
              mode-line-format nil header-line-format " "
              left-margin-width 1 right-margin-width 1
              backup-inhibited t buffer-auto-save-file-name nil
              traceforge-git-message--hint (make-overlay (point-min) (point-min)))
  (setq-local face-remapping-alist
              (cons '(header-line (:height 0.25) mode-line-inactive) face-remapping-alist))
  (buffer-enable-undo)
  (add-hook 'after-change-functions #'traceforge-git-message--update nil t)
  (traceforge-git-message--update))

(defun traceforge-git-message-create ()
  "建立一份獨立的多行草稿。"
  (let ((draft (generate-new-buffer "*TraceForge Commit Message*")) ready)
    (unwind-protect
        (with-current-buffer draft
          (traceforge-git-message-mode)
          (setq ready draft))
      (unless ready (kill-buffer draft)))))

(defun traceforge-git-message--check (draft)
  "只接受仍存在且沒有對應檔案的草稿本體 DRAFT。"
  (unless (and (buffer-live-p draft) (not (buffer-base-buffer draft))
               (not (buffer-file-name draft))
               (eq (buffer-local-value 'major-mode draft) 'traceforge-git-message-mode))
    (user-error "找不到提交訊息草稿")))

(defun traceforge-git-message-text (draft)
  "取得 DRAFT 全文，不含提示和顯示屬性。"
  (traceforge-git-message--check draft)
  (with-current-buffer draft
    (save-restriction
      (widen)
      (buffer-substring-no-properties (point-min) (point-max)))))

(defun traceforge-git-message-blank-p (draft)
  "判斷 DRAFT 是否只有提交內容核對所定義的空白。"
  (not (string-match-p (rx (not (in "\t-\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000")))
                       (traceforge-git-message-text draft))))

(defun traceforge-git-message-clear (draft)
  "清空 DRAFT 和復原紀錄。"
  (traceforge-git-message--check draft)
  (with-current-buffer draft
    (widen)
    (erase-buffer)
    (deactivate-mark t)
    (set-buffer-modified-p nil)
    (setq buffer-undo-list nil)))

(provide 'traceforge-git-message)
;;; traceforge-git-message.el ends here
