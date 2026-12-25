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

(defvar native-comp-jit-compilation)
(defvar traceforge-code-mode)
(defvar flymake-wrap-around)
(declare-function eglot-move-to-utf-16-linepos "eglot" (n))
(declare-function eglot-utf-16-linepos "eglot" (&optional lbp))
(declare-function flymake-diagnostics "flymake" (&optional beg end))
(declare-function flymake-running-backends "flymake" ())
(declare-function flymake-disabled-backends "flymake" ())
(declare-function flymake-reporting-backends "flymake" ())
(declare-function flymake-goto-next-error "flymake" (&optional n filter interactive))
(declare-function flymake-diagnostic-message "flymake" (diag))
(declare-function flymake-diagnostic-type "flymake" (diag))

(defconst traceforge-code--doc-lines 20 "快速文件行數上限。")
(defconst traceforge-code--problem-duration 30 "多行提示停留的最長秒數。")
(defconst traceforge-code--problem-columns 100 "多行提示單行欄數上限。")
(defconst traceforge-code--problem-lines 10 "診斷說明、參數及縮短文件行數上限。")

(defconst traceforge-code--tool-id "ActivateProblemsViewToolWindow" "問題清單在工作台的動作。")

(defconst traceforge-code--commands
  `((,traceforge-code--tool-id traceforge-code-problems :keys ("M-6"))
    ("ShowIntentionActions" traceforge-code-quick-fix :context editor :keys ("M-<return>"))
    ("ReformatCode" traceforge-code-reformat :context editor :keys ("C-M-l"))
    ("OptimizeImports" traceforge-code-optimize-imports :context editor :keys ("C-M-o"))
    ("RenameElement" traceforge-code-rename :context editor :keys ("S-<f6>"))
    ("CodeCompletion" traceforge-code-complete :context editor :keys ("C-SPC"))
    ("QuickJavaDoc" traceforge-code-documentation :context editor :keys ("C-q" "M-<mouse-2>"))
    ("ParameterInfo" traceforge-code-parameters :context editor :keys ("C-p"))
    ("GotoDeclaration" traceforge-code-declaration :context editor
     :keys ("C-b" "C-<mouse-1>" "<mouse-2>"))
    ("FindUsages" traceforge-code-find-usages :context editor :keys ("M-<f7>"))
    ("ShowUsages" traceforge-code-usages :context editor :keys ("C-M-<f7>"))
    ("GotoImplementation" traceforge-code-implementation :context editor
     :keys ("C-M-b" "C-M-<mouse-1>"))
    ("GotoTypeDeclaration" traceforge-code-type-declaration :context editor
     :keys ("C-S-b" "C-S-<mouse-1>"))
    ("GotoNextError" traceforge-code-next-error :context editor :keys ("<f2>"))
    ("GotoPreviousError" traceforge-code-previous-error :context editor :keys ("S-<f2>"))
    ("ShowErrorDescription" traceforge-code-error-description :context editor :keys ("C-<f1>"))
    ("Back" traceforge-navigation-back :keys ("C-M-<left>" "<mouse-4>"))
    ("Forward" traceforge-navigation-forward :keys ("C-M-<right>" "<mouse-5>")))
  "程式開發動作、情境與預設快捷鍵。")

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

(defvar traceforge-code--tip-timer nil "目前浮動提示釋放 Esc 的計時器。")

(declare-function traceforge-quick-fix-active-p "traceforge-quick-fix" ())
(declare-function traceforge-quick-fix-cancel "traceforge-quick-fix" ())
(declare-function traceforge-quick-fix-start "traceforge-quick-fix" ())
(declare-function traceforge-reformat-active-p "traceforge-reformat" ())
(declare-function traceforge-optimize-imports-active-p "traceforge-optimize-imports" ())
(declare-function traceforge-reformat-cancel "traceforge-reformat" ())
(declare-function traceforge-optimize-imports-cancel "traceforge-optimize-imports" ())
(declare-function traceforge-reformat-start "traceforge-reformat" ())
(declare-function traceforge-optimize-imports-start "traceforge-optimize-imports" ())
(declare-function traceforge-rename-active-p "traceforge-rename" ())
(declare-function traceforge-rename-cancel "traceforge-rename" ())
(declare-function traceforge-rename-start "traceforge-rename" ())
(declare-function traceforge-java-lsp-import-status "traceforge-java-lsp" ())

(defun traceforge-code--renaming-p ()
  "是否有改名操作需要優先取消。"
  (and (featurep 'traceforge-rename) (traceforge-rename-active-p)))

(defun traceforge-code--fixing-p ()
  "是否有快速修正需要優先取消。"
  (and (featurep 'traceforge-quick-fix) (traceforge-quick-fix-active-p)))

(defun traceforge-code--formatting-p ()
  "是否有格式化操作需要優先取消。"
  (and (featurep 'traceforge-reformat) (traceforge-reformat-active-p)))

(defun traceforge-code--optimizing-p ()
  "是否有整理匯入操作需要優先取消。"
  (and (featurep 'traceforge-optimize-imports) (traceforge-optimize-imports-active-p)))

(defun traceforge-code--escape (command)
  "在中央編輯區優先取消改名、快速修正、格式化或整理匯入，再關閉提示，最後才用 COMMAND 取消查詢。"
  (when (eq (selected-window) (traceforge-workbench-editor-window))
    (cond
     ((traceforge-code--renaming-p) #'traceforge-rename-cancel)
     ((traceforge-code--fixing-p) #'traceforge-quick-fix-cancel)
     ((traceforge-code--formatting-p) #'traceforge-reformat-cancel)
     ((traceforge-code--optimizing-p) #'traceforge-optimize-imports-cancel)
     (traceforge-code--tip-timer #'traceforge-code--dismiss)
     ((or (traceforge-lsp-query-active-p) (traceforge-find-window-external-p)) command))))

(defconst traceforge-code--maps
  `((traceforge-code-mode
     . ,(define-keymap "<escape>" '(menu-item "" traceforge-code--cancel
                                    :filter traceforge-code--escape))))
  "提示或等待時覆蓋中央編輯區的 Esc，其他時候沿用既有按鍵。")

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
  (when traceforge-code--tip-timer
    (cancel-timer traceforge-code--tip-timer)
    (setq traceforge-code--tip-timer nil)
    (remove-hook 'pre-command-hook #'traceforge-code--hide)
    (x-hide-tip)))

(defun traceforge-code--dismiss ()
  "只關閉提示，不將 Esc 傳給其他功能。"
  (interactive)
  (traceforge-code--hide))

(defun traceforge-code--expire (duration)
  "在 DURATION 秒後釋放本次提示的 Esc，不影響後續提示。"
  (let (timer)
    (setq timer (run-at-time duration nil
                             (lambda ()
                               (when (eq timer traceforge-code--tip-timer)
                                 (setq traceforge-code--tip-timer nil)
                                 (remove-hook 'pre-command-hook #'traceforge-code--hide))))
          traceforge-code--tip-timer timer)
    (add-hook 'pre-command-hook #'traceforge-code--hide)
    (traceforge-code--watch)))

(defun traceforge-code--detail-position (point text below-first)
  "在螢幕座標 POINT 附近顯示 TEXT，BELOW-FIRST 時優先選下方。"
  (pcase-let* ((`(,left ,top ,width ,height) (alist-get 'workarea (frame-monitor-attributes)))
               (margin (* 4 traceforge-code--padding))
               (rightmost (- (+ left width) margin (string-pixel-width text)))
               (pixels (+ margin (* (frame-char-height) (1+ (cl-count ?\n text)))))
               (above (- (cdr point) traceforge-code--gap))
               (below (+ (cdr point) (frame-char-height) traceforge-code--gap))
               (bottom (+ top height))
               (up (and (<= (+ top pixels) above bottom) (cons 'bottom above)))
               (down (and (<= top below (- bottom pixels)) (cons 'top below)))
               (vertical (if below-first (or down up) (or up down))))
    (when (and vertical (<= left rightmost))
      (list (cons 'left (max left (min (car point) rightmost))) vertical))))

(defun traceforge-code--style (xy text detail)
  "依游標相對座標 XY 計算 TEXT 的位置與配色。DETAIL 指定多行提示的種類。"
  ;; pos-visible-in-window-p 已含分頁高度，不能再加到正文起點。
  (let* ((edges (window-absolute-body-pixel-edges))
         (x (+ (car edges) (car xy)))
         (y (+ (cadr edges) (cdr xy)))
         (position
          (if detail (traceforge-code--detail-position (cons x y) text (eq detail 'hover))
            (let* ((width (+ (string-pixel-width text) (* 4 traceforge-code--padding)))
                   (side (if (> (+ x width) (nth 2 edges)) 'right 'left)))
              (list (cons side x) (cons 'bottom (- y traceforge-code--gap)))))))
    (when position
      (append position
              (list (cons 'internal-border-width traceforge-code--padding)
                    (cons 'background-color (face-background 'mode-line nil t))
                    (cons 'foreground-color (face-foreground 'default nil t)))))))

(defun traceforge-code--show-tip (text style detail)
  "以 STYLE 顯示 TEXT。DETAIL 決定提示所需的尺寸及閱讀時間。"
  ;; Windows 預設再次以 80 欄換行。預留寬字空間，實際視窗仍隨文字縮小。
  (let ((x-max-tooltip-size
         (if detail (cons (* 2 traceforge-code--problem-columns)
                          (1+ (if (eq detail 'hover) traceforge-code--doc-lines traceforge-code--problem-lines)))
           x-max-tooltip-size))
        (duration (if detail traceforge-code--problem-duration traceforge-code--duration)))
    (x-show-tip text nil style duration)
    (traceforge-code--expire duration)
    t))

(defun traceforge-code--display (xy text detail)
  "在 XY 放置 TEXT。DETAIL 為快速文件且放不下時，改用較短的內容再試一次。"
  (let ((style (traceforge-code--style xy text detail)))
    (when (and (not style) (eq detail 'hover))
      (setq text (traceforge-code--wrap text traceforge-code--problem-lines)
            style (traceforge-code--style xy text detail)))
    (when style (traceforge-code--show-tip text style detail))))

(defun traceforge-code--hint (text &optional detail)
  "顯示 TEXT，DETAIL 指定多行提示的種類。無法定位或顯示時改用訊息區。"
  (traceforge-code--hide)
  (or (condition-case nil
          (when-let* ((pos (posn-at-point)) (xy (posn-x-y pos)))
            (traceforge-code--display xy text detail))
        (error nil))
      (message "%s" text)))

(defvar traceforge-code--auto-timer nil "等待編輯區輸入停頓的計時器。")
(declare-function traceforge-completion-auto "traceforge-completion" ())
(declare-function traceforge-completion-basic "traceforge-completion" ())
(declare-function traceforge-completion-stop "traceforge-completion" ())
(declare-function traceforge-java-source-filter "traceforge-java-source" (raw))
(declare-function traceforge-java-source-request "traceforge-java-source" (raw resolve callback))

(declare-function traceforge-problems-toggle "traceforge-problems" (id state))
(declare-function traceforge-problems-stop "traceforge-problems" ())

(defun traceforge-code--load (feature)
  "只從啟動端指定的位置載入 FEATURE。"
  (unless (featurep feature)
    (unless (and (stringp traceforge-lsp-directory) (file-name-absolute-p traceforge-lsp-directory))
      (user-error "未指定程式開發模組目錄"))
    (let ((native-comp-jit-compilation nil))
      (load (expand-file-name (concat (symbol-name feature) ".el") traceforge-lsp-directory) nil t t))))

(defun traceforge-code--completion ()
  "在手動查詢或輸入停頓後載入補全。"
  (traceforge-code--load 'traceforge-completion))

(defun traceforge-code--auto-state ()
  "記下受管編輯區、文件、信任期間及其服務，避免在其他位置補全。"
  (when-let* (((memq major-mode '(go-mode python-mode java-mode)))
              (editor (traceforge-workbench-editor-window))
              ((eq editor (selected-window)))
              ((eq (window-buffer editor) (current-buffer)))
              ((not (or buffer-read-only (active-minibuffer-window))))
              (trust (traceforge-trust-ui-session))
              (server (traceforge-lsp-server))
              ((not (stringp server))))
    (list editor (current-buffer) (buffer-chars-modified-tick) (point) trust server)))

(defun traceforge-code--clear-auto ()
  "在下一命令、停用或到期時收回待處理的補全。"
  (when traceforge-code--auto-timer
    (cancel-timer traceforge-code--auto-timer)
    (setq traceforge-code--auto-timer nil)
    (remove-hook 'pre-command-hook #'traceforge-code--clear-auto)))

(defun traceforge-code--auto (state)
  "只有 STATE 與輸入當時一致且仍有焦點，才載入補全。"
  (traceforge-code--clear-auto)
  (let ((inhibit-message t))
    (condition-case nil
        (when (and (frame-focus-state) (equal state (traceforge-code--auto-state)))
          (traceforge-code--completion)
          (traceforge-completion-auto))
      (error nil))))

(defun traceforge-code--identifier-p ()
  "排除註解、字串與數字開頭的詞，避免換行誤觸補全。"
  (save-excursion
    (when (eq (char-before) ?.) (backward-char))
    (skip-chars-backward "[:alnum:]_")
    (not (or (looking-at-p "[0-9]") (nth 8 (syntax-ppss))))))

(defun traceforge-code--typed ()
  "僅在直接輸入英數字、底線或點號時等待短暫停頓。"
  (when-let* (((eq this-command 'self-insert-command))
              ((characterp last-command-event))
              ((eq (char-before) last-command-event))
              ((or (<= ?a last-command-event ?z) (<= ?A last-command-event ?Z)
                   (<= ?0 last-command-event ?9) (memq last-command-event '(?_ ?.))))
              (state (traceforge-code--auto-state))
              ((traceforge-code--identifier-p)))
    (traceforge-code--clear-auto)
    (setq traceforge-code--auto-timer (run-at-time 0.12 nil #'traceforge-code--auto state))
    (add-hook 'pre-command-hook #'traceforge-code--clear-auto)))

(defun traceforge-code--prepare-edit ()
  "確認編輯服務就緒，依序載入共用模組。"
  (unless traceforge-code-mode (user-error "尚未啟用程式導覽"))
  (let ((service (traceforge-lsp-server)))
    (when (stringp service) (user-error "%s" service)))
  (dolist (feature '(traceforge-edit-batch traceforge-edit-response traceforge-edit-paths
                     traceforge-edit-targets traceforge-workspace-edit))
    (traceforge-code--load feature)))

(defun traceforge-code--start-edit (start active)
  "清除舊提示後呼叫 START，依 ACTIVE 判斷是否在來源分頁安裝取消鍵。"
  (traceforge-code--hide)
  (setq traceforge-code--waiting-for-find nil)
  (let ((source (current-buffer)))
    (funcall start)
    (when (and (buffer-live-p source) (funcall active))
      (with-current-buffer source (traceforge-code--watch)))))

(defun traceforge-code-quick-fix ()
  "在編輯區選取目前位置的快速修正。"
  (interactive)
  (traceforge-code--prepare-edit)
  (traceforge-code--load 'traceforge-fix-recheck)
  (traceforge-code--load 'traceforge-quick-fix)
  (traceforge-code--start-edit #'traceforge-quick-fix-start #'traceforge-code--fixing-p))

(defun traceforge-code-reformat ()
  "在編輯區格式化選段或整份文件。"
  (interactive)
  (traceforge-code--prepare-edit)
  (traceforge-code--load 'traceforge-reformat)
  (traceforge-code--start-edit #'traceforge-reformat-start #'traceforge-code--formatting-p))

(defun traceforge-code-optimize-imports ()
  "在編輯區整理整份文件的匯入。"
  (interactive)
  (traceforge-code--prepare-edit)
  (pcase major-mode
    ('go-mode (traceforge-code--load 'traceforge-imports-go))
    ('java-mode (traceforge-code--load 'traceforge-imports-java)))
  (traceforge-code--load 'traceforge-optimize-imports)
  (traceforge-code--start-edit #'traceforge-optimize-imports-start #'traceforge-code--optimizing-p))

(defun traceforge-code-rename ()
  "在編輯區重新命名符號。"
  (interactive)
  (traceforge-code--prepare-edit)
  (when (and (eq major-mode 'java-mode) (not (traceforge-java-lsp-import-status)))
    (traceforge-code--load 'traceforge-java-coverage))
  (traceforge-code--load 'traceforge-rename)
  (traceforge-code--start-edit #'traceforge-rename-start #'traceforge-code--renaming-p))

(defun traceforge-code-complete ()
  "在編輯區啟動基本補全。"
  (interactive)
  (let ((service (traceforge-lsp-server)))
    (when (stringp service) (user-error "%s" service)))
  (traceforge-code--completion)
  (traceforge-completion-basic))

(defun traceforge-code-problems ()
  "切換目前分頁的 Problems 工具窗。"
  (interactive)
  (traceforge-code--load 'traceforge-problems)
  (traceforge-problems-toggle traceforge-code--tool-id #'traceforge-code--problem-state))

(defun traceforge-code--stop ()
  "工作台停用時卸下程式導覽入口。"
  (traceforge-code-mode -1))

(defun traceforge-code--enable ()
  "註冊程式導覽命令，保留先前已開啟的導覽模式。"
  (pcase-dolist (`(,id ,command . ,properties) traceforge-code--commands)
    (traceforge-actions-register id command properties)
    (push id traceforge-code--installed))
  (traceforge-workbench-register-bottom traceforge-code--tool-id "Problems" "\ue7ba")
  (unless traceforge-navigation-mode
    (traceforge-navigation-mode 1)
    (setq traceforge-code--navigation t))
  (add-hook 'post-self-insert-hook #'traceforge-code--typed)
  (add-hook 'traceforge-find-window-reset-hook #'traceforge-code--reset-find)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-code--clear-find)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-code--stop))

(defun traceforge-code--disable ()
  "只撤回本次啟用的項目。"
  (remove-hook 'post-self-insert-hook #'traceforge-code--typed)
  (traceforge-code--clear-auto)
  (when (member traceforge-code--tool-id traceforge-code--installed)
    (when (featurep 'traceforge-problems) (traceforge-problems-stop))
    (traceforge-workbench-unregister-bottom traceforge-code--tool-id))
  (when traceforge-code--installed
    (when (traceforge-code--renaming-p) (traceforge-rename-cancel))
    (when (traceforge-code--fixing-p) (traceforge-quick-fix-cancel))
    (when (traceforge-code--formatting-p) (traceforge-reformat-cancel))
    (when (traceforge-code--optimizing-p) (traceforge-optimize-imports-cancel))
    (when (featurep 'traceforge-completion) (traceforge-completion-stop))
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
  "提供工作台的基本補全、快速文件、參數提示、宣告、用法、實作、型別宣告、錯誤導覽、返回與前進命令。"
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
    (traceforge-code--request 'references (eq major-mode 'python-mode)))
   ((and (traceforge-code--jump target) (eq kind 'references))
    (redisplay t)
    (traceforge-code--hint "It's the only usage in Project Files"))))

(defun traceforge-code--visit (kind result)
  "依 KIND 和 RESULT 的完整性選擇提示、清單或直接跳轉。"
  (let* ((items (traceforge-locations-items result)) (count (length items))
         (partial (or (traceforge-locations-truncated result)
                      (> (traceforge-locations-skipped result) 0)
                      (> (traceforge-locations-libraries result) 0))))
    (cond
     ((zerop count)
      (traceforge-code--hint (if partial "Results are incomplete" (traceforge-code--empty kind))))
     ((or partial (> count 1))
      (traceforge-locations-show result (traceforge-code--title kind count partial) #'traceforge-code--jump))
     (t (traceforge-code--single kind (aref items 0))))))

(defun traceforge-code--collect (method raw coding)
  "依 METHOD 和欄位編碼 CODING 整理 RAW，在筆數限制之前排除 Java 類別庫位置。"
  (if (and (eq major-mode 'java-mode)
           (memq method '(definition typeDefinition implementation))
           (vectorp raw) (> (length raw) 1)
           (fboundp 'traceforge-java-source-filter))
      (let* ((filtered (traceforge-java-source-filter raw))
             (result (traceforge-locations-collect (car filtered) coding nil)))
        (setf (traceforge-locations-libraries result) (cdr filtered))
        result)
    (traceforge-locations-collect raw coding
                                  (when (eq method 'references) (traceforge-workbench-root)))))

(defun traceforge-code--locations (kind raw coding)
  "依 KIND 和欄位編碼 CODING 整理 RAW，僅用法限制在目前專案。"
  ;; 多筆回覆會同時建立位置和摘要，離開本次回覆後恢復原門檻。
  (let* ((exclude-self (eq kind 'usages-from-declaration))
         (method (if exclude-self 'references kind))
         (gc-cons-threshold (if (and (vectorp raw) (> (length raw) 1))
                                (max gc-cons-threshold (* 8 1024 1024))
                              gc-cons-threshold)))
    (condition-case err
        (let ((result (traceforge-code--collect method raw coding)))
          (when exclude-self
            (setf (traceforge-locations-items result)
                  (cl-remove-if #'traceforge-code--self-p (traceforge-locations-items result))))
          (traceforge-code--visit method result))
      (user-error (message "%s" (error-message-string err))))))

(defun traceforge-code--failure (kind reason)
  "原樣顯示 KIND 查詢的錯誤 REASON，未提供文字時顯示查詢種類。"
  (let ((text (if (plistp reason) (plist-get reason :message) reason)))
    (if (and (stringp text) (not (string-blank-p text)))
        (message "%s" text)
      (message "%s查詢失敗" (pcase kind
                             ('definition "定義") ('references "用法")
                             ('implementation "實作") ('typeDefinition "型別宣告"))))))

(defun traceforge-code--deliver (kind raw coding)
  "將 Java 類別的 KIND 跳轉交給原始碼模組，其餘依 CODING 解讀 RAW。"
  (unless (and (eq major-mode 'java-mode)
               (memq kind '(definition typeDefinition implementation))
               (fboundp 'traceforge-java-source-request)
               (traceforge-java-source-request
                raw #'traceforge-lsp-server
                (lambda (target encoding reason)
                  (if reason (traceforge-code--failure kind reason)
                    (traceforge-code--locations kind target encoding)))))
    (traceforge-code--locations kind raw coding)))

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

(defun traceforge-code--text (value)
  "取得 VALUE 的非空純文字，不保留服務附帶的屬性。"
  (when (and (stringp value) (not (string-blank-p value)))
    (substring-no-properties value)))

(defun traceforge-code--documentation (raw)
  "只從 RAW 擷取文字，不解讀 Markdown、程式碼或外部連結。"
  (let* ((contents (plist-get raw :contents))
         (parts (if (vectorp contents) contents (list contents)))
         (texts (seq-keep (lambda (part)
                            (traceforge-code--text (if (listp part) (plist-get part :value) part)))
                          parts)))
    (when texts
      (replace-regexp-in-string "\r\n?" "\n" (string-join texts "\n") t t))))

(defun traceforge-code--index (index items)
  "依協定將 ITEMS 中省略或越界的 INDEX 視為零。"
  (if (and (natnump index) (< index (length items))) index 0))

(defun traceforge-code--offset (units)
  "將目前單行簽章的 UTF-16 碼元數 UNITS 換算為字元索引，無效時回傳 nil。"
  (when (natnump units)
    (eglot-move-to-utf-16-linepos units)
    (when (= units (eglot-utf-16-linepos)) (1- (point)))))

(defun traceforge-code--bounds (value label start)
  "在 LABEL 中取得 VALUE 的起訖索引。文字標籤從 START 往後找。"
  (cond
   ((and (stringp value) (not (string-empty-p value)))
    (when-let* ((beg (string-search value label start)))
      (cons beg (+ beg (length value)))))
   ((and (vectorp value) (= (length value) 2))
    (with-temp-buffer
      (insert (string-replace "\n" " " label))
      (when-let* ((beg (traceforge-code--offset (aref value 0)))
                  (end (traceforge-code--offset (aref value 1)))
                  ((< beg end)))
        (cons beg end))))))

(defun traceforge-code--range (params index label)
  "以 PARAMS 的第 INDEX 個標籤在 LABEL 中定位，重複的文字依序比對。"
  (let* ((value (plist-get (aref params index) :label))
         (current (if (vectorp value) index 0))
         (span (cons 0 (1+ (or (string-search "(" label) -1)))))
    (while (and span (<= current index))
      (setq span (traceforge-code--bounds (plist-get (aref params current) :label) label (cdr span))
            current (1+ current)))
    span))

(defun traceforge-code--highlight (sig label active)
  "在純文字副本 LABEL 上只強調 SIG 目前參數，未指定索引時沿用回覆的 ACTIVE。"
  (when-let* ((params (plist-get sig :parameters))
              ((and (vectorp params) (> (length params) 0)))
              (index (traceforge-code--index (or (plist-get sig :activeParameter) active) params))
              (span (traceforge-code--range params index label)))
    (put-text-property (car span) (cdr span) 'face 'eldoc-highlight-function-argument label))
  label)

(defun traceforge-code--signatures (raw)
  "將 RAW 中的目前簽章列在其他簽章之前，僅標示目前的參數。"
  (let* ((value (plist-get raw :signatures))
         (items (if (vectorp value) value []))
         (index (traceforge-code--index (plist-get raw :activeSignature) items))
         first rest)
    (dotimes (i (length items))
      (let* ((sig (aref items i))
             (label (and (listp sig) (traceforge-code--text (plist-get sig :label)))))
        (cond
         ((not label) nil)
         ((= index i) (setq first (traceforge-code--highlight sig label (plist-get raw :activeParameter))))
         (t (push label rest)))))
    (when (or first rest)
      (string-join (delq nil (cons first (nreverse rest))) "\n"))))

(defun traceforge-code--info (kind raw reason)
  "在原編輯區顯示 KIND 的說明 RAW，查詢失敗則提示 REASON。"
  (let* ((doc (eq kind 'hover))
         (name (if doc "快速文件" "參數提示"))
         (limit (if doc traceforge-code--doc-lines traceforge-code--problem-lines))
         (text (and (not reason) (listp raw)
                    (if doc (traceforge-code--documentation raw) (traceforge-code--signatures raw)))))
    (cond
     (reason
      (let ((why (if (plistp reason) (plist-get reason :message) reason)))
        (message "%s查詢失敗%s" name (if (traceforge-code--text why) (concat "，" why) ""))))
     (text (traceforge-code--hint (traceforge-code--wrap text limit) kind))
     (t (traceforge-code--hint (concat "沒有可用的" name))))))

(defun traceforge-code--receiver (kind exclude-self)
  "依 KIND 選擇接收者。EXCLUDE-SELF 表示用法須排除宣告本身。"
  (cond
   ((eq kind 'definition) #'traceforge-code--result)
   ((memq kind '(hover signatureHelp))
    (lambda (raw _coding reason) (traceforge-code--info kind raw reason)))
   (t
    (lambda (raw coding reason)
      (if reason (traceforge-code--failure kind reason)
        (traceforge-code--deliver (if exclude-self 'usages-from-declaration kind) raw coding))))))

(defun traceforge-code--request (kind &optional exclude-self)
  "送出 KIND 查詢，EXCLUDE-SELF 表示從宣告改查用法時排除宣告本身。"
  (setq traceforge-code--waiting-for-find nil)
  (let ((receive (traceforge-code--receiver kind exclude-self)))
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

(defun traceforge-code-documentation ()
  "查詢目前符號的快速文件。"
  (interactive)
  (traceforge-code--invoke 'hover #'traceforge-code-documentation))

(defun traceforge-code-parameters ()
  "顯示目前呼叫的參數提示。"
  (interactive)
  (traceforge-code--invoke 'signatureHelp #'traceforge-code-parameters))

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

(defun traceforge-code--severity (diagnostic)
  "取得 DIAGNOSTIC 的 Flymake 等級值，含 Eglot 指定的分類。"
  (let ((type (flymake-diagnostic-type diagnostic)))
    (or (get type 'severity)
        (get (get type 'flymake-category) 'severity)
        (get 'flymake-error 'severity))))

(defun traceforge-code--more-severe (first second)
  "從 FIRST 與 SECOND 取嚴重等級較高的診斷。"
  (if (< (traceforge-code--severity first) (traceforge-code--severity second)) second first))

(defun traceforge-code--destination (step type)
  "依 STEP 方向找 TYPE 同級的問題，回傳可存取位置，保留目前游標。"
  (save-excursion
    ;; 跨界診斷起點早於縮限起點，反向巡覽須從範圍末端環繞。
    (when (and (< step 0) (= (point) (point-min))) (goto-char (point-max)))
    (let ((flymake-wrap-around t))
      (flymake-goto-next-error step (list type)))
    (point)))

(defun traceforge-code--problem-move (step)
  "依 STEP 的正負方向前往最嚴重的診斷，有問題時回傳 t。"
  ;; Flymake 非互動巡覽即使成功也可回傳 nil，先確認級別，避免繼續跳到警告。
  (when-let* ((all (flymake-diagnostics (point-min) (point-max)))
              (target (seq-reduce #'traceforge-code--more-severe (cdr all) (car all)))
              (where (traceforge-code--destination step (flymake-diagnostic-type target))))
    (unless (= where (point))
      (goto-char where)
      (deactivate-mark)
      (run-hooks 'traceforge-workbench-move-hook)
      (redisplay t))
    t))

(defun traceforge-code--problem-line (width)
  "自目前行首取至多 WIDTH 欄，並前進至下一段的開頭。"
  (let ((beg (point)))
    (when (> (move-to-column width) width) (backward-char))
    (prog1 (buffer-substring beg (point))
      (if (eolp) (forward-line 1) (insert "\n")))))

(defun traceforge-code--wrap (text limit)
  "限制 TEXT 的欄數與行數上限 LIMIT，在省略處加上刪節號。"
  (let ((width traceforge-code--problem-columns) rows)
    (with-temp-buffer
      (insert text)
      (goto-char (point-min))
      (while (and (not (eobp)) (< (length rows) limit))
        (push (traceforge-code--problem-line width) rows))
      (unless (eobp)
        (setcar rows (concat (truncate-string-to-width (car rows) (1- width)) "…"))))
    (string-join (nreverse rows) "\n")))

(defun traceforge-code--explain ()
  "顯示包含游標或剛好在游標結束的診斷說明。"
  (let* ((from (max (point-min) (1- (point))))
         (to (min (point-max) (1+ (point))))
         (issues (flymake-diagnostics from to))
         (sorted (sort issues :key #'traceforge-code--severity :reverse t))
         (texts (delete-dups (mapcar #'flymake-diagnostic-message sorted))))
    (if texts
        (let ((text (substring-no-properties (string-join texts "\n"))))
          (traceforge-code--hint (traceforge-code--wrap text traceforge-code--problem-lines) t))
      (traceforge-code--no-problem nil))))

(defun traceforge-code--check-state ()
  "只查目前登記的後端，回傳已回報、尚在等候或無結果。"
  (let ((running (flymake-running-backends))
        (reported (flymake-reporting-backends))
        (disabled (flymake-disabled-backends))
        pending)
    ;; 由 Emacs 展開局部設定中的 t，不執行檢查函式。
    (or (run-hook-wrapped
         'flymake-diagnostic-functions
         (lambda (backend)
           (cond
            ((memq backend reported) (and (memq backend running) 'reported))
            ((not (memq backend disabled)) (setq pending 'waiting) nil))))
        pending)))

(defun traceforge-code--reason (fallback)
  "回傳服務未就緒原因，服務仍可用則回傳 FALLBACK。"
  (let ((server (traceforge-lsp-server)))
    (if (stringp server) server fallback)))

(defun traceforge-code--problem-state ()
  "取得目前文件的診斷狀態或無法檢查的原因，不主動發起檢查。"
  (if (bound-and-true-p flymake-mode)
      (or (traceforge-code--check-state) (traceforge-code--reason "沒有可用的錯誤檢查結果"))
    (traceforge-code--reason "未啟用錯誤檢查")))

(defun traceforge-code--no-problem (step)
  "依檢查狀態提示 STEP 巡覽或原地查看未取得問題的原因。"
  (pcase (traceforge-code--problem-state)
    ('reported (traceforge-code--hint (if step "No errors found in this file" "游標位置沒有問題")))
    ('waiting (traceforge-code--hint "Error analysis is in progress"))
    (reason (message "%s" reason))))

(defun traceforge-code--problem (step)
  "以 STEP 指定的方向巡覽問題，nil 表示只顯示目前位置的說明。"
  (unless traceforge-code-mode (user-error "尚未啟用程式導覽"))
  (cond
   ((not (bound-and-true-p flymake-mode)) (traceforge-code--no-problem step))
   ((and step (not (traceforge-code--problem-move step))) (traceforge-code--no-problem step))
   (t (traceforge-code--explain))))

(defun traceforge-code-next-error ()
  "跳至下一個錯誤。"
  (interactive)
  (traceforge-code--problem 1))

(defun traceforge-code-previous-error ()
  "跳至上一個錯誤。"
  (interactive)
  (traceforge-code--problem -1))

(defun traceforge-code-error-description ()
  "顯示游標處的診斷說明。"
  (interactive)
  (traceforge-code--problem nil))

(provide 'traceforge-code)
;;; traceforge-code.el ends here
