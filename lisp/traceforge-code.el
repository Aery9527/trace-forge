;;; traceforge-code.el --- 程式開發 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-workbench)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-navigation)
(require 'traceforge-locations)
(require 'traceforge-find-window)
(require 'traceforge-trust-ui)
(require 'traceforge-usages)
(require 'thingatpt)

(defconst traceforge-code--commands
  '(("GotoDeclaration" traceforge-code-declaration :context editor
     :keys ("C-b" "C-<mouse-1>" "<mouse-2>"))
    ("FindUsages" traceforge-code-find-usages :context editor :keys ("M-<f7>"))
    ("ShowUsages" traceforge-code-usages :context editor :keys ("C-M-<f7>"))
    ("GotoImplementation" traceforge-code-implementation :context editor
     :keys ("C-M-b" "C-M-<mouse-1>"))
    ("GotoTypeDeclaration" traceforge-code-type-declaration :context editor
     :keys ("C-S-b" "C-S-<mouse-1>"))
    ("Back" traceforge-navigation-back :keys ("C-M-<left>" "<mouse-4>"))
    ("Forward" traceforge-navigation-forward :keys ("C-M-<right>" "<mouse-5>")))
  "程式導覽動作、情境與預設快捷鍵。")

(defvar traceforge-code--installed nil "本模式已註冊的動作識別碼。")
(defvar traceforge-code--navigation nil "是否由本模式啟用導覽紀錄。")

(defvar traceforge-code--waiting-for-find nil "最近送出的查詢是否仍在等候 Find Usages 回覆。")

(defun traceforge-code--reset-find ()
  "工作被取代或關閉時，只撤回等待中的 Find Usages。"
  (when traceforge-code--waiting-for-find
    (setq traceforge-code--waiting-for-find nil)
    (traceforge-lsp-query-cancel)))

(defun traceforge-code--clear-find ()
  "停用或信任期間改變時清除用法結果及工作，保留文字搜尋。"
  (traceforge-code--reset-find)
  (traceforge-find-window-clear-external))

(defun traceforge-code--cancel ()
  "停止等待位置查詢。"
  (interactive)
  (setq traceforge-code--waiting-for-find nil)
  (traceforge-lsp-query-cancel)
  (traceforge-find-window-cancel-external))

(defun traceforge-code--escape (command)
  "僅在中央編輯區等待查詢期間提供取消命令 COMMAND。"
  (when (and (or (traceforge-lsp-query-active-p) (traceforge-find-window-external-p))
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
(defconst traceforge-code--duration 5 "導覽提示停留的最長秒數。")
(defconst traceforge-code--padding 6 "提示的內邊距，單位為像素。")
(defconst traceforge-code--gap 4 "提示與游標之間的像素數。")

(defun traceforge-code--hide ()
  "下一個命令前或停用時關閉本模式的提示。"
  (when (memq #'traceforge-code--hide (default-value 'pre-command-hook))
    (remove-hook 'pre-command-hook #'traceforge-code--hide)
    (x-hide-tip)))

(defun traceforge-code--style (xy text)
  "以正文起點與游標相對座標 XY 計算 TEXT 的提示位置與配色。"
  ;; pos-visible-in-window-p 已含分頁高度，不能再加到正文起點。
  (let* ((edges (window-absolute-body-pixel-edges))
         (x (+ (car edges) (car xy)))
         (y (+ (cadr edges) (cdr xy)))
         (width (+ (string-pixel-width text) (* 4 traceforge-code--padding)))
         (side (if (> (+ x width) (nth 2 edges)) 'right 'left)))
    (list (cons side x) (cons 'bottom (- y traceforge-code--gap))
          (cons 'internal-border-width traceforge-code--padding)
          (cons 'background-color (face-background 'mode-line nil t))
          (cons 'foreground-color (face-foreground 'default nil t)))))

(defun traceforge-code--hint (text)
  "在游標上方顯示 TEXT，取不到座標或無法顯示時改用訊息區。"
  (or (condition-case nil
          (when-let* ((pos (posn-at-point))
                      (xy (posn-x-y pos)))
            (x-show-tip text nil (traceforge-code--style xy text)
                        traceforge-code--duration)
            (add-hook 'pre-command-hook #'traceforge-code--hide)
            t)
        (error nil))
      (message "%s" text)))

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
  (add-hook 'traceforge-find-window-reset-hook #'traceforge-code--reset-find)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-code--clear-find)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-code--stop))

(defun traceforge-code--disable ()
  "只撤回本次啟用的項目。"
  (when traceforge-code--installed
    (traceforge-code--clear-find)
    (traceforge-lsp-query-cancel)
    (traceforge-locations-close))
  (remove-hook 'traceforge-find-window-reset-hook #'traceforge-code--reset-find)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-code--clear-find)
  (traceforge-code--hide)
  (traceforge-code--unmap)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-code--stop)
  (dolist (id traceforge-code--installed) (traceforge-actions-unregister id))
  (setq traceforge-code--installed nil)
  (when traceforge-code--navigation
    (setq traceforge-code--navigation nil)
    (traceforge-navigation-mode -1)))

(define-minor-mode traceforge-code-mode
  "提供工作台的宣告、用法、實作、型別宣告、返回與前進命令。"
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

(defun traceforge-code--empty (kind)
  "取得 KIND 查無位置時的提示。"
  (pcase kind
    ('references "No usages found in Project Files")
    ('implementation "No implementations found")
    (_ traceforge-code--missing)))

(defun traceforge-code--title (kind count incomplete)
  "依 KIND、保留筆數 COUNT 和不完整狀態 INCOMPLETE 產生清單標題。"
  (let ((name (thing-at-point 'symbol t))
        (shown (and incomplete (format "%d shown" count))))
    (pcase kind
      ('definition "Choose Declaration")
      ('typeDefinition "Choose Type Declaration")
      ('implementation
       (format "Choose Implementation%s (%s)" (if name (concat " of " name) "")
               (or shown (format "%d found" count))))
      ('references
       (format "%s    %s    Project Files" (or name "Usages")
               (or shown (format "%d usage%s" count (if (= count 1) "" "s"))))))))

(defun traceforge-code--jump (target)
  "跳至 TARGET，成功時回傳 t，若檔案或行號失效則在訊息區說明原因。"
  (condition-case err
      (progn
        (traceforge-navigation-jump (traceforge-location-file target)
                                    (traceforge-location-start target)
                                    (traceforge-location-coding target))
        t)
    (user-error (message "%s" (error-message-string err)) nil)))

(defun traceforge-code--single (kind target)
  "處理 KIND 查詢唯一的 TARGET，在宣告位置改查用法。"
  (cond
   ((and (eq kind 'definition) (traceforge-code--self-p target))
    (traceforge-code--request 'references))
   ((and (traceforge-code--jump target) (eq kind 'references))
    (redisplay t)
    (traceforge-code--hint "It's the only usage in Project Files"))))

(defun traceforge-code--visit (kind result)
  "依 KIND 和 RESULT 的完整性選擇提示、清單或直接跳轉。"
  (let* ((items (traceforge-locations-items result)) (count (length items))
         (partial (or (traceforge-locations-truncated result) (> (traceforge-locations-skipped result) 0))))
    (cond
     ((zerop count)
      (traceforge-code--hint (if partial "Results are incomplete" (traceforge-code--empty kind))))
     ((or partial (> count 1))
      (traceforge-locations-show result (traceforge-code--title kind count partial) #'traceforge-code--jump))
     (t (traceforge-code--single kind (aref items 0))))))

(defun traceforge-code--deliver (kind raw coding)
  "依 KIND 和欄位編碼 CODING 整理 RAW，僅用法限制在目前專案。"
  ;; 多筆回覆會同時建立位置和摘要，離開本次回覆後恢復原門檻。
  (let ((root (when (eq kind 'references) (traceforge-workbench-root)))
        (gc-cons-threshold (if (and (vectorp raw) (> (length raw) 1))
                               (max gc-cons-threshold (* 8 1024 1024))
                             gc-cons-threshold)))
    (condition-case err
        (traceforge-code--visit kind (traceforge-locations-collect raw coding root))
      (user-error (message "%s" (error-message-string err))))))

(defun traceforge-code--failure (kind reason)
  "原樣顯示 KIND 查詢的錯誤 REASON，未提供文字時顯示查詢種類。"
  (let ((text (if (plistp reason) (plist-get reason :message) reason)))
    (if (and (stringp text) (not (string-blank-p text)))
        (message "%s" text)
      (message "%s查詢失敗" (pcase kind
                             ('definition "定義") ('references "用法")
                             ('implementation "實作") ('typeDefinition "型別宣告"))))))

(defun traceforge-code--result (raw coding reason)
  "定義查詢的回覆入口，以 CODING 解讀 RAW 或顯示 REASON。"
  (if reason (traceforge-code--failure 'definition reason)
    (traceforge-code--deliver 'definition raw coding)))

(defun traceforge-code--symbol (marker)
  "在 MARKER 處取得完整符號名稱，不改變來源分頁或游標。"
  (with-current-buffer (marker-buffer marker)
    (save-restriction
      (widen)
      (save-excursion
        (goto-char marker)
        (thing-at-point 'symbol t)))))

(defun traceforge-code--rerun (file marker name)
  "原 FILE 分頁的 MARKER 仍指向 NAME 時，回到該處重查。"
  (let ((doc (marker-buffer marker)))
    (unless (and (buffer-live-p doc) (memq doc (traceforge-workbench-tabs))
                 (equal file (buffer-file-name doc))
                 (equal name (traceforge-code--symbol marker)))
      (user-error "原分頁已關閉或符號已變更，請重新查詢"))
    (traceforge-workbench-open file)
    (unless (eq doc (current-buffer)) (user-error "找不到原分頁"))
    (unless (<= (point-min) (marker-position marker) (point-max)) (widen))
    (goto-char marker)
    (deactivate-mark)
    (run-hooks 'traceforge-workbench-move-hook)
    (traceforge-code--find t)))

(defun traceforge-code--marker ()
  "標記目前查詢位置，位於符號結尾時留在後續插入文字之前。"
  (save-restriction
    (widen)
    (copy-marker (point) (not (eq (point) (cdr (bounds-of-thing-at-point 'symbol)))))))

(defun traceforge-code--find-receiver (repeat)
  "保留原符號的標記供重查，REPEAT 表示本次為重查。"
  (let* ((file buffer-file-name) (marker (traceforge-code--marker))
         (name (traceforge-code--symbol marker))
         (request (make-traceforge-usages-request
                   :name name :repeat repeat
                   :rerun (when name (lambda () (traceforge-code--rerun file marker name))))))
    (lambda (raw coding reason)
      (setq traceforge-code--waiting-for-find nil)
      (if reason (traceforge-code--failure 'references reason)
        (traceforge-usages-show raw coding request)))))

(defun traceforge-code--watch ()
  "等候期間優先派送編輯區的取消鍵。"
  (traceforge-code--unmap)
  (push 'traceforge-code--maps emulation-mode-map-alists))

(defun traceforge-code--find (repeat)
  "向目前服務查詢專案用法。REPEAT 表示重查。"
  (unless traceforge-find-window-mode (user-error "請先啟用 Find 工具窗"))
  (traceforge-find-window-cancel-external)
  (setq traceforge-code--waiting-for-find nil)
  (when (traceforge-lsp-query-request 'references #'traceforge-lsp-server (traceforge-code--find-receiver repeat))
    (setq traceforge-code--waiting-for-find t)
    (traceforge-code--watch)))

(defun traceforge-code--request (kind)
  "送出 KIND 查詢並讓編輯區的 Esc 優先取消本次等待。"
  (setq traceforge-code--waiting-for-find nil)
  (let ((receive (if (eq kind 'definition) #'traceforge-code--result
                   (lambda (raw coding reason)
                     (if reason (traceforge-code--failure kind reason)
                       (traceforge-code--deliver kind raw coding))))))
    (when (traceforge-lsp-query-request kind #'traceforge-lsp-server receive)
      (traceforge-code--watch))))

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

(defun traceforge-code--invoke (kind command)
  "執行 KIND 查詢。僅直接觸發 COMMAND 的滑鼠事件會移動游標。"
  (unless traceforge-code-mode (user-error "尚未啟用程式導覽"))
  (when (or (not (eq this-command command))
            (not (consp last-command-event))
            (traceforge-code--click last-command-event))
    (if (eq kind 'find) (traceforge-code--find nil)
      (traceforge-code--request kind))))

(defun traceforge-code-declaration ()
  "跳至宣告，在宣告位置則查詢專案內用法。"
  (interactive)
  (traceforge-code--invoke 'definition #'traceforge-code-declaration))

(defun traceforge-code-find-usages ()
  "在 Find 工具窗列出目前符號的專案用法。"
  (interactive)
  (traceforge-code--invoke 'find #'traceforge-code-find-usages))

(defun traceforge-code-usages ()
  "查詢目前符號在專案內的用法。"
  (interactive)
  (traceforge-code--invoke 'references #'traceforge-code-usages))

(defun traceforge-code-implementation ()
  "查詢目前符號的實作關係。"
  (interactive)
  (traceforge-code--invoke 'implementation #'traceforge-code-implementation))

(defun traceforge-code-type-declaration ()
  "查詢目前符號的型別宣告。"
  (interactive)
  (traceforge-code--invoke 'typeDefinition #'traceforge-code-type-declaration))

(provide 'traceforge-code)
;;; traceforge-code.el ends here
