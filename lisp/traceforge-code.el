;;; traceforge-code.el --- 程式開發 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-workbench)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-navigation)

(defconst traceforge-code--commands
  '(("GotoDeclaration" traceforge-code-declaration :context editor
     :keys ("C-b" "C-<mouse-1>" "<mouse-2>"))
    ("Back" traceforge-navigation-back :keys ("C-M-<left>" "<mouse-4>"))
    ("Forward" traceforge-navigation-forward :keys ("C-M-<right>" "<mouse-5>")))
  "程式導覽動作、情境與預設快捷鍵。")

(defvar traceforge-code--installed nil "本模式已註冊的動作識別碼。")
(defvar traceforge-code--navigation nil "是否由本模式啟用導覽紀錄。")

(defun traceforge-code--cancel ()
  "停止等待宣告查詢。"
  (interactive)
  (traceforge-lsp-query-cancel))

(defun traceforge-code--escape (command)
  "僅在中央編輯區等待查詢期間提供取消命令 COMMAND。"
  (when (and (traceforge-lsp-query-active-p)
             (eq (selected-window) (traceforge-workbench-editor-window)))
    command))

(defconst traceforge-code--maps
  `((traceforge-code-mode
     . ,(define-keymap "<escape>" '(menu-item "" traceforge-code--cancel
                                    :filter traceforge-code--escape))))
  "等待時覆蓋中央編輯區的 Esc，其他時候沿用既有按鍵。")

(defun traceforge-code--unmap ()
  "卸下取消查詢的鍵位表。"
  (setq emulation-mode-map-alists (remq 'traceforge-code--maps emulation-mode-map-alists)))

(defconst traceforge-code--missing "Cannot find declaration to go to"
  "目前符號沒有宣告時的提示。")
(defconst traceforge-code--duration 5 "宣告提示停留的最長秒數。")
(defconst traceforge-code--padding 6 "提示的內邊距，單位為像素。")
(defconst traceforge-code--gap 4 "提示與游標之間的像素數。")

(defun traceforge-code--hide ()
  "下一個命令前或停用時關閉本模式的提示。"
  (when (memq #'traceforge-code--hide (default-value 'pre-command-hook))
    (remove-hook 'pre-command-hook #'traceforge-code--hide)
    (x-hide-tip)))

(defun traceforge-code--style (xy)
  "以正文起點與游標相對座標 XY 計算提示位置與配色。"
  ;; pos-visible-in-window-p 已含分頁高度，不能再加到正文起點。
  (let* ((edges (window-absolute-body-pixel-edges))
         (x (+ (car edges) (car xy)))
         (y (+ (cadr edges) (cdr xy)))
         (width (+ (string-pixel-width traceforge-code--missing) (* 4 traceforge-code--padding)))
         (side (if (> (+ x width) (nth 2 edges)) 'right 'left)))
    (list (cons side x) (cons 'bottom (- y traceforge-code--gap))
          (cons 'internal-border-width traceforge-code--padding)
          (cons 'background-color (face-background 'mode-line nil t))
          (cons 'foreground-color (face-foreground 'default nil t)))))

(defun traceforge-code--hint ()
  "在游標上方提示查無宣告，取不到座標或無法顯示時改用訊息區。"
  (or (condition-case nil
          (when-let* ((pos (posn-at-point))
                      (xy (posn-x-y pos)))
            (x-show-tip traceforge-code--missing nil (traceforge-code--style xy)
                        traceforge-code--duration)
            (add-hook 'pre-command-hook #'traceforge-code--hide)
            t)
        (error nil))
      (message "%s" traceforge-code--missing)))

(defun traceforge-code--stop ()
  "工作台停用時卸下程式導覽入口。"
  (traceforge-code-mode -1))

(defun traceforge-code--enable ()
  "註冊程式導覽命令，保留先前已開啟的導覽模式。"
  (pcase-dolist (`(,id ,command . ,properties) traceforge-code--commands)
    (traceforge-actions-register id command properties)
    (push id traceforge-code--installed))
  (unless traceforge-navigation-mode
    (traceforge-navigation-mode 1)
    (setq traceforge-code--navigation t))
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-code--stop))

(defun traceforge-code--disable ()
  "只撤回本次啟用的項目。"
  (when traceforge-code--installed (traceforge-lsp-query-cancel))
  (traceforge-code--hide)
  (traceforge-code--unmap)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-code--stop)
  (dolist (id traceforge-code--installed) (traceforge-actions-unregister id))
  (setq traceforge-code--installed nil)
  (when traceforge-code--navigation
    (setq traceforge-code--navigation nil)
    (traceforge-navigation-mode -1)))

(define-minor-mode traceforge-code-mode
  "提供工作台的宣告跳轉、返回與前進命令。"
  :global t :group 'editing
  (cond
   ((not traceforge-code-mode) (traceforge-code--disable))
   ((not traceforge-code--installed)
    (condition-case err
        (traceforge-code--enable)
      ((error quit)
       (setq traceforge-code-mode nil)
       (traceforge-code--disable)
       (signal (car err) (cdr err)))))))

(defun traceforge-code--self-p (target)
  "判斷游標是否在 TARGET 的單行宣告上，包含結尾。"
  (let ((start (traceforge-location-start target))
        (end (traceforge-location-end target))
        (coding (traceforge-location-coding target))
        (cursor (point)))
    (and (string-equal-ignore-case buffer-file-name (traceforge-location-file target))
         (= (car start) (car end) (1- (line-number-at-pos nil t)))
         (save-restriction
           (widen)
           (save-excursion
             (<= (progn (funcall coding (cdr start)) (point))
                 cursor
                 (progn (funcall coding (cdr end)) (point))))))))

(defun traceforge-code--visit (targets skipped)
  "依有效 TARGETS 與略過筆數 SKIPPED 決定是否跳轉。"
  (let ((target (car targets)))
    (cond
     ((null target) (traceforge-code--hint))
     ((> skipped 0) (message "尚未支援多個目標，略過 %d 筆無效位置" skipped))
     ((cdr targets) (message "尚未支援多個目標"))
     ((traceforge-code--self-p target) (message "尚未提供用法清單"))
     (t (traceforge-navigation-jump (traceforge-location-file target)
                                   (traceforge-location-start target)
                                   (traceforge-location-coding target))))))

(defun traceforge-code--result (raw coding reason)
  "以 CODING 解讀 RAW，或在訊息區顯示原因 REASON。"
  (if reason
      (let ((text (if (plistp reason) (plist-get reason :message) reason)))
        (message "%s" (if (and (stringp text) (not (string-blank-p text))) text "定義查詢失敗")))
    (condition-case err
        (pcase-let ((`(,targets . ,skipped) (traceforge-lsp-query-locations raw coding)))
          (traceforge-code--visit targets skipped))
      (user-error (message "%s" (error-message-string err))))))

(defun traceforge-code--click (event)
  "只有首次點擊正文時才移到 EVENT 的位置並回傳 t。"
  ;; 未綁定的拖曳或連點可能已轉成單擊，須檢查原始輸入。
  (let* ((keys (this-single-command-raw-keys))
         (raw (if (> (length keys) 0) (aref keys (1- (length keys))) event))
         (pos (event-start event))
         (win (posn-window pos)))
    (when (and (memq 'click (event-modifiers raw))
               (= 1 (event-click-count raw))
               (eq win (traceforge-workbench-editor-window))
               (window-live-p win)
               (null (posn-area pos))
               (integerp (posn-point pos))
               (with-selected-window win
                 (>= (car (posn-x-y pos)) (line-number-display-width t))))
      (select-window win)
      (goto-char (posn-point pos))
      (deactivate-mark)
      t)))

(defun traceforge-code-declaration ()
  "查詢目前編輯分頁中的宣告位置。"
  (interactive)
  (unless traceforge-code-mode (user-error "尚未啟用程式導覽"))
  (when (or (not (eq this-command 'traceforge-code-declaration))
            (not (consp last-command-event))
            (traceforge-code--click last-command-event))
    (when (traceforge-lsp-query-definition #'traceforge-lsp-server #'traceforge-code--result)
      ;; 尋找列也會綁定 Esc。每次等待時把取消查詢放在前面。
      (traceforge-code--unmap)
      (push 'traceforge-code--maps emulation-mode-map-alists))))

(provide 'traceforge-code)
;;; traceforge-code.el ends here
