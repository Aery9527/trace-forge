;;; traceforge-git-message.el --- 多行 Git 提交訊息草稿 -*- lexical-binding: t; -*-
(require 'subr-x)

(defvar-local traceforge-git-message--hint nil "空白文件的輸入提示。")
(defvar-local traceforge-git-message--unread nil "上次還原失敗，不可覆寫未讀出的舊稿。")
(defvar-local traceforge-git-message--file nil "這份草稿的本機保存路徑。")
(defvar-local traceforge-git-message--saved "" "最近一次還原或成功保存的純文字，只有空白時為空字串。")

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

(defun traceforge-git-message--restore (root)
  "依 ROOT 取得本機保存路徑，只還原文字，不載入檔案設定。"
  (let* ((path (downcase (file-name-as-directory (expand-file-name root))))
         (key (secure-hash 'sha256 (encode-coding-string path 'utf-8-unix))))
    (setq traceforge-git-message--file
          (expand-file-name (concat "commit-drafts/" key) user-emacs-directory)))
  (when (file-exists-p traceforge-git-message--file)
    (condition-case failure
        (let* ((file traceforge-git-message--file)
               (text (with-temp-buffer
                       (set-buffer-multibyte nil)
                       (insert-file-contents-literally file)
                       (decode-coding-string (buffer-string) 'utf-8-emacs-unix))))
          (insert text)
          (unless (traceforge-git-message-blank-p (current-buffer))
            (setq traceforge-git-message--saved text))
          (set-buffer-modified-p nil)
          (setq buffer-undo-list nil))
      ((error quit)
       (setq traceforge-git-message--unread t)
       (message "無法還原提交訊息。%s" (error-message-string failure))))))

(defun traceforge-git-message-create (&optional root)
  "建立一份獨立的多行草稿。提供 ROOT 時還原該專案的草稿。"
  (let ((draft (generate-new-buffer "*TraceForge Commit Message*")) ready)
    (unwind-protect
        (with-current-buffer draft
          (traceforge-git-message-mode)
          (when root (traceforge-git-message--restore root))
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
  (traceforge-git-message-blank-text-p (traceforge-git-message-text draft)))

(defun traceforge-git-message-blank-text-p (text)
  "判斷純文字 TEXT 是否只含提交訊息的空白字元。"
  (not (string-match-p (rx (not (in "\t-\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000")))
                       text)))

(defun traceforge-git-message-clear (draft)
  "清空 DRAFT 和復原紀錄。"
  (traceforge-git-message--check draft)
  (with-current-buffer draft
    (widen)
    (erase-buffer)
    (deactivate-mark t)
    (set-buffer-modified-p nil)
    (setq buffer-undo-list nil)))

(defun traceforge-git-message--write (file text)
  "在 FILE 同目錄完整寫入 TEXT 後再取代原檔。"
  (make-directory (file-name-directory file) t)
  (let ((temp (make-temp-file (concat file ".")))
        (coding-system-for-write 'utf-8-emacs-unix)
        (write-region-inhibit-fsync nil)
        (write-region-annotate-functions nil))
    (unwind-protect
        (progn
          (write-region text nil temp nil 'silent)
          (rename-file temp file (not traceforge-git-message--unread))
          (setq temp nil))
      (when temp (delete-file temp)))))

(defun traceforge-git-message-save (draft)
  "保存 DRAFT 有變動的內容。非空白草稿無法保存時回傳 nil，請呼叫端阻止關閉。"
  (traceforge-git-message--check draft)
  (with-current-buffer draft
    (let* ((text (traceforge-git-message-text draft))
           (blank (traceforge-git-message-blank-text-p text))
           (value (if blank "" text)))
      (condition-case failure
          (progn
            (unless (equal value traceforge-git-message--saved)
              (unless traceforge-git-message--file (user-error "未指定專案根目錄"))
              (when (and traceforge-git-message--unread (file-exists-p traceforge-git-message--file))
                (user-error "未能讀取的舊稿仍在，請先把新稿複製到別處"))
              (if blank
                  (delete-file traceforge-git-message--file)
                (traceforge-git-message--write traceforge-git-message--file text))
              (setq traceforge-git-message--saved value traceforge-git-message--unread nil))
            t)
        ((error quit)
         (message (if blank "無法刪除提交訊息，舊稿可能再次出現。%s"
                    "無法保存提交訊息。%s。清空訊息後可繼續關閉。")
                  (error-message-string failure))
         blank)))))

(provide 'traceforge-git-message)
;;; traceforge-git-message.el ends here
