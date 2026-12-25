;;; traceforge-popup.el --- 共用彈窗 -*- lexical-binding: t; -*-
(require 'traceforge-actions)

(defvar traceforge-popup--frame nil "目前唯一的子視窗，亦用來辨識過期要求。")
(defvar traceforge-popup--origin nil "開啟子視窗前的窗格。")
(defvar traceforge-popup--parent nil "顯示期間轉送按鍵的主視窗，原窗格刪除後仍可解除轉送。")
(defvar traceforge-popup--scale 1.0 "建立子視窗時的縮放比例。")
(defvar traceforge-popup--cleanup nil "關閉時清理內容的函式。")
(defvar traceforge-popup--resize nil "主視窗大小變更時的重排函式。")
(defvar traceforge-popup--parent-size nil "上次配置時的主視窗尺寸。")
(defvar traceforge-popup--watch nil "偵測主視窗最小化與外部關閉的計時器。")

(defvar traceforge-popup--keep nil "保留編輯中的彈窗，忽略主視窗的滑鼠操作。")
(defvar traceforge-popup--response nil "強制回應時由內容端指定的鍵位表。")
(defvar traceforge-popup--release nil "解除本次暫時鍵位攔截的函式。")

(defun traceforge-popup--event (event)
  "處理等候時的 EVENT，只保留應交給彈窗的按鍵。"
  (cond
   ((memq event '(escape ?\C-g 27)) (signal 'quit nil))
   ((eq (event-basic-type event) 'mouse-movement) nil)
   ((or (mouse-event-p event)
        (memq (car-safe event) '(down-mouse-4 down-mouse-5 drag-mouse-4 drag-mouse-5))
        (memq (event-basic-type event)
              '(mouse-4 mouse-5 wheel-up wheel-down wheel-left wheel-right
                drag-n-drop n-drop switch-frame delete-frame)))
    (push event unread-command-events)
    (signal 'quit nil))
   ((consp event) nil)
   (t event)))

(defun traceforge-popup-wait (pending prompt)
  "在 PENDING 仍成立時以 PROMPT 讀取事件，依原順序交回按鍵。
取消以 quit 中止，期限與清理由呼叫端負責。"
  (let (keys)
    (while (funcall pending)
      (when-let* ((event (read-event prompt nil 0.02))
                  (key (traceforge-popup--event event)))
        (push key keys)))
    (nreverse keys)))

(defun traceforge-popup--make-frame (parameters)
  "用 PARAMETERS 建立子視窗，建立後的擴充函式中斷時回收該視窗。"
  ;; make-frame 會複製清單參數，未登記的符號可保留物件身分供 eq 辨識。
  (let ((token (make-symbol "traceforge-popup")) ready)
    (unwind-protect
        (setq ready (make-frame (cons (cons 'traceforge-popup token) parameters)))
      (unless ready
        (when-let* ((child (seq-find (lambda (frame)
                                      (eq token (frame-parameter frame 'traceforge-popup)))
                                    (frame-list))))
          (delete-frame child t))))))

(defun traceforge-popup-create (title cleanup resize)
  "以 TITLE 建立隱藏子視窗，關閉時執行 CLEANUP，主視窗變更尺寸時執行 RESIZE。"
  (unless (and (stringp title) (not (string-blank-p title)) (functionp cleanup) (functionp resize))
    (user-error "請提供彈窗標題、清理及重排函式"))
  (when (and (or traceforge-popup--response traceforge-popup--keep) (frame-live-p traceforge-popup--frame))
    (user-error "請先關閉目前的彈窗"))
  (when traceforge-popup--frame (traceforge-popup-close traceforge-popup--frame))
  (let* ((origin (selected-window))
         (parent (window-frame origin))
         (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
         (frame (traceforge-popup--make-frame
                 `((parent-frame . ,parent) (title . ,title)
                   (undecorated . t) (minibuffer . nil) (visibility . nil)
                   (menu-bar-lines . 0) (tool-bar-lines . 0) (tab-bar-lines . 0)
                   (vertical-scroll-bars . nil) (left-fringe . 0) (right-fringe . 0)
                   (child-frame-border-width . ,(round scale)) (internal-border-width . 0)
                   (background-color . ,(face-background 'mode-line))))))
    (setq traceforge-popup--scale scale traceforge-popup--origin origin
          traceforge-popup--cleanup cleanup traceforge-popup--resize resize
          traceforge-popup--frame frame)))

(defun traceforge-popup-origin (frame)
  "取得開啟 FRAME 前的焦點窗格。"
  (unless (and (eq frame traceforge-popup--frame) (frame-live-p frame))
    (user-error "彈窗已關閉或無效"))
  traceforge-popup--origin)

(defun traceforge-popup-px (units)
  "將 UNITS 邏輯像素轉換為實體像素。"
  (unless (and (integerp units) (frame-live-p traceforge-popup--frame))
    (user-error "請在彈窗內指定整數像素"))
  (round (* units traceforge-popup--scale)))

(defun traceforge-popup-size (frame size &optional compact)
  "依 SIZE 置中 FRAME。指定 COMPACT 時僅縮短高度，預設顯示完整高度。"
  (let* ((parent (window-frame (traceforge-popup-origin frame)))
         (width (frame-pixel-width parent)) (height (frame-pixel-height parent))
         (border (* 2 (traceforge-popup-px 1)))
         (window-min-height 1) (frame-resize-pixelwise t))
    (unless (and (consp size) (integerp (car size)) (> (car size) 0)
                 (integerp (cdr size)) (> (cdr size) 0)
                 (or (null compact) (and (integerp compact) (<= 1 compact (cdr size)))))
      (user-error "請指定正整數寬高，縮短高度不可大於展開高度"))
    (let* ((w (min width (traceforge-popup-px (car size))))
           (h (min height (traceforge-popup-px (cdr size))))
           (visible (if compact (min h (traceforge-popup-px compact)) h)))
      (setq traceforge-popup--parent-size (cons width height))
      (set-frame-size frame (max 1 (- w border)) (max 1 (- visible border)) t)
      (set-frame-position frame (/ (- width w) 2) (/ (- height h) 2))
      (cons (max 1 (- w border)) (max 1 (- h border))))))

(defun traceforge-popup-anchor (window)
  "取得 WINDOW 游標相對於主視窗內容區的實體像素錨點，無法定位時回傳 nil。"
  (when-let* ((pos (posn-at-point (window-point window) window))
              (xy (posn-x-y pos)))
    (let* ((parent (window-frame window))
           (body (window-inside-pixel-edges window))
           (x (+ (car body) (car xy)))
           (y (+ (cadr body) (cdr xy)))
           ;; 顯示列的座標包含分頁列及標頭，游標字形的座標從文字區開始。
           (row (window-line-height nil window))
           (top (and row (+ (cadr (window-pixel-edges window)) (nth 2 row))))
           (bottom (and row (+ top (car row) (nth 3 row)))))
      (if (and row (<= top y) (< y bottom))
          (list x top bottom)
        ;; 未重繪時可能沒有列資料，Windows 的字形高度也可能為零。
        (let ((height (max (frame-char-height parent) (or (cdr (posn-object-width-height pos)) 0))))
          (list x y (+ y height)))))))

(defun traceforge-popup-place (frame anchor)
  "將 FRAME 放在主視窗內的 ANCHOR 旁，優先下方。
ANCHOR 為實體像素表示的橫座標、上緣、下緣三項清單。"
  (let ((parent (window-frame (traceforge-popup-origin frame))))
    (unless traceforge-popup--parent-size (user-error "請先設定彈窗大小"))
    (unless (and (eq (proper-list-p anchor) 3) (seq-every-p #'integerp anchor)
                 (<= (nth 1 anchor) (nth 2 anchor)))
      (user-error "請指定整數橫座標、上緣和下緣，上緣不得大於下緣"))
    (let* ((height (frame-pixel-height parent))
           (width (frame-pixel-width parent))
           (h (frame-outer-height frame))
           (w (frame-outer-width frame))
           (top (max 0 (min height (nth 1 anchor))))
           (bottom (max 0 (min height (nth 2 anchor))))
           (below (- height bottom))
           (y (if (or (>= below h) (>= below top)) bottom (- top h))))
      (set-frame-position frame (max 0 (min (- width w) (car anchor)))
                          (max 0 (min (- height h) y))))))

(defun traceforge-popup--check (frame)
  "當 FRAME 或來源窗格消失時關閉。僅一般模式在主視窗最小化時關閉。"
  (when (and (eq frame traceforge-popup--frame)
             (or (not (frame-live-p frame)) (not (window-live-p traceforge-popup--origin))
                 (and (not (or traceforge-popup--response traceforge-popup--keep))
                      (not (eq (frame-visible-p traceforge-popup--parent) t)))))
    (traceforge-popup-close frame)))

(defun traceforge-popup--resized (parent)
  "當 PARENT 的可用範圍改變時通知內容重排。"
  (when (and (frame-live-p traceforge-popup--frame)
             (eq parent (frame-parent traceforge-popup--frame))
             (not (equal (cons (frame-pixel-width parent) (frame-pixel-height parent))
                         traceforge-popup--parent-size)))
    (funcall traceforge-popup--resize)))

(defun traceforge-popup--dismiss ()
  "點擊主視窗先關閉一般彈窗，仍由原命令處理點擊。"
  ;; 先解析修飾鍵，讓 event-basic-type 也能辨認首次出現的側鍵連點與拖曳。
  (let* ((event last-input-event)
         (pointer (and (consp event) (consp (cadr event))))
         (modifiers (and pointer (event-modifiers event)))
         (side (and pointer (memq (event-basic-type event) '(mouse-4 mouse-5)))))
    (when (or side (and (mouse-event-p event)
                        (not (eq (event-basic-type event) 'mouse-movement))))
      ;; 頂欄按下時就能開窗，放開同一按鍵時不可立即關閉。
      (let* ((target (posn-window (event-start event)))
             (frame (if (windowp target) (window-frame target)
                      (and (or side (memq 'down modifiers)) target))))
        (when (and (window-live-p traceforge-popup--origin)
                   (eq frame (window-frame traceforge-popup--origin)))
          (traceforge-popup-close traceforge-popup--frame)
          (redisplay t))))))

(defun traceforge-popup--switch (event)
  "處理從彈窗切換至其他視窗的 EVENT，保留欄位選取。"
  ;; 原命令的互動宣告 ^ 會在執行前取消滑鼠反白。
  (interactive "e")
  (handle-switch-frame event))

(defun traceforge-popup--parent-event-p (event)
  "檢查 EVENT 是否為起點在主視窗的滑鼠操作。"
  ;; Emacs 31.1 也會將 drag-n-drop 拆成 drag 修飾鍵與 n-drop。
  (and (consp event) (consp (cadr event))
       (memq (event-basic-type event)
             '(mouse-1 mouse-2 mouse-3 mouse-4 mouse-5
               wheel-up wheel-down wheel-left wheel-right drag-n-drop n-drop))
       (let ((target (posn-window (event-start event))))
         (eq traceforge-popup--parent (if (windowp target) (window-frame target) target)))))

(defun traceforge-popup--menu-filter (command)
  "只在主視窗收到滑鼠事件時用 COMMAND 取代讀鍵階段的選單。"
  (when (traceforge-popup--parent-event-p last-input-event) command))

(defconst traceforge-popup--menus
  (let ((map (make-sparse-keymap)))
    (dolist (key '([C-down-mouse-2] [C-down-mouse-3] [mode-line down-mouse-1] [mode-line down-mouse-3]))
      (define-key map key '(menu-item "" ignore :filter traceforge-popup--menu-filter)))
    (list (cons 'traceforge-popup--keep map)))
  "保留編輯時，先於命令執行階段攔截會直接開啟選單的按鍵。")

(defun traceforge-popup--outside ()
  "依顯示模式保留欄位輸入或關閉彈窗。"
  (let ((event last-input-event))
    (cond
     ((and (eq this-command #'handle-switch-frame) (eq (car-safe event) 'switch-frame)
           (eq (selected-frame) traceforge-popup--frame) (region-active-p))
      (setq this-command #'traceforge-popup--switch))
     ((not traceforge-popup--keep) (traceforge-popup--dismiss))
     ((traceforge-popup--parent-event-p event) (setq this-command #'ignore)))))

(defun traceforge-popup--refocus ()
  "從主視窗切回仍然開啟的彈窗，保留使用者對其他視窗及小緩衝區的操作。"
  (let ((parent traceforge-popup--parent) (child traceforge-popup--frame))
    (when (and (eq (selected-frame) parent) (frame-live-p child)
               (not (active-minibuffer-window)))
      ;; Windows 重新啟用主視窗時，Emacs 的 switch-frame 會改寫焦點轉送。
      (condition-case err
          (progn
            (select-frame child)
            (redirect-frame-focus parent child)
            (when (eq (frame-focus-state parent) t) (x-focus-frame child)))
        (error (message "無法恢復搜尋視窗焦點  %s" (error-message-string err)))))))

(defun traceforge-popup--inside-p (position)
  "檢查 POSITION 是否在目前彈窗的內容區。"
  (let ((window (posn-window position)))
    (and (window-live-p window) (eq (window-frame window) traceforge-popup--frame)
         (not (posn-area position)))))

(defun traceforge-popup--accept-p (event)
  "僅接受 EVENT 為主視窗或彈窗的鍵盤輸入，或彈窗內的完整點擊與垂直滾輪。"
  (if (consp event)
      (and (or (mouse-event-p event) (memq (event-basic-type event) '(wheel-up wheel-down)))
           (not (seq-intersection '(down drag) (event-modifiers event)))
           (traceforge-popup--inside-p (event-start event))
           (traceforge-popup--inside-p (event-end event)))
    (memq (selected-frame) (list traceforge-popup--frame traceforge-popup--parent))))

(defun traceforge-popup--respond ()
  "依實體事件查詢回應表，略過未綁定的事件與其他視窗的點擊。"
  (interactive)
  (let ((event last-input-event))
    (when (and traceforge-popup--response (frame-live-p traceforge-popup--frame)
               (traceforge-popup--accept-p event))
      (let* ((keys (vector event))
             (command (lookup-key traceforge-popup--response keys)))
        (when (commandp command)
          (traceforge-popup--refocus)
          (call-interactively command nil keys))))))

(defun traceforge-popup--filter (command)
  "小緩衝區作用時暫停攔截，其他時間交由 COMMAND 處理。"
  (unless (active-minibuffer-window) command))

(defun traceforge-popup--require-response (map)
  "安裝 MAP 專用的暫時鍵位表，顯示前清除可能誤觸回應的輸入。"
  (let ((set-transient-map-timeout nil)
        (guard (define-keymap "<switch-frame>" #'handle-switch-frame
                              "<t>" '(menu-item "" traceforge-popup--respond :filter traceforge-popup--filter))))
    (setq traceforge-popup--response map
          traceforge-popup--release (set-transient-map guard #'always))
    (discard-input)))

(defun traceforge-popup-show (frame &optional response-map keep)
  "顯示已配置尺寸的 FRAME 並移入焦點，可指定 RESPONSE-MAP 強制回應或 KEEP 保留編輯。"
  (traceforge-popup-origin frame)
  (unless (and (booleanp keep) (not (and response-map keep)))
    (user-error "保留編輯須使用布林值且不可與回應表並用"))
  (when (and response-map (not (and (keymapp response-map)
                                    (commandp (lookup-key response-map [escape])))))
    (user-error "回應鍵位表須指定 Escape 命令"))
  (when (and traceforge-popup--watch
             (or (not (eq keep traceforge-popup--keep)) (not (eq response-map traceforge-popup--response))))
    (user-error "已顯示的彈窗不可更換回應模式"))
  (unless traceforge-popup--parent-size (user-error "請先設定彈窗大小"))
  (unless traceforge-popup--watch
    (let (ready)
      (unwind-protect
          (progn
            (setq traceforge-popup--keep keep)
            (when keep (add-to-list 'emulation-mode-map-alists 'traceforge-popup--menus))
            (if response-map (traceforge-popup--require-response response-map)
              (add-hook 'pre-command-hook #'traceforge-popup--outside))
            (add-hook 'window-size-change-functions #'traceforge-popup--resized)
            (make-frame-visible frame)
            (select-frame-set-input-focus frame)
            (setq traceforge-popup--parent (frame-parent frame))
            (redirect-frame-focus traceforge-popup--parent frame)
            (add-hook 'post-command-hook #'traceforge-popup--refocus 70)
            (setq traceforge-popup--watch (run-at-time 0.2 0.2 #'traceforge-popup--check frame)
                  deactivate-mark nil ready t))
        (unless ready (traceforge-popup-close frame))))))

(defun traceforge-popup--detach ()
  "解除監看，先使彈窗識別失效，防止關閉期間重入。"
  (when traceforge-popup--release (funcall traceforge-popup--release))
  (when traceforge-popup--keep
    (setq emulation-mode-map-alists (remq 'traceforge-popup--menus emulation-mode-map-alists)))
  (setq traceforge-popup--release nil traceforge-popup--response nil traceforge-popup--keep nil)
  (remove-hook 'pre-command-hook #'traceforge-popup--outside)
  (remove-hook 'post-command-hook #'traceforge-popup--refocus)
  (remove-hook 'window-size-change-functions #'traceforge-popup--resized)
  (when (frame-live-p traceforge-popup--parent)
    (redirect-frame-focus traceforge-popup--parent nil))
  (when traceforge-popup--watch (cancel-timer traceforge-popup--watch))
  (setq traceforge-popup--frame nil traceforge-popup--origin nil traceforge-popup--parent nil
        traceforge-popup--cleanup nil traceforge-popup--resize nil
        traceforge-popup--watch nil traceforge-popup--parent-size nil))

(defun traceforge-popup--restore (origin)
  "主視窗可見時還原 ORIGIN 的焦點，避免打斷選取。"
  (when (and (window-live-p origin) (eq (frame-visible-p (window-frame origin)) t))
    (select-frame-set-input-focus (window-frame origin))
    (select-window origin)
    (setq deactivate-mark nil)))

(defun traceforge-popup-close (frame)
  "關閉 FRAME 並歸還焦點，重複關閉無影響。"
  (unless (and (framep frame) (or (eq frame traceforge-popup--frame) (not (frame-live-p frame))))
    (user-error "無效的彈窗"))
  (when (eq frame traceforge-popup--frame)
    (let ((origin traceforge-popup--origin) (cleanup traceforge-popup--cleanup))
      (traceforge-popup--detach)
      (unwind-protect
          (progn
            (when (frame-live-p frame) (delete-frame frame t))
            (funcall cleanup))
        (traceforge-popup--restore origin)))))

(defconst traceforge-popup--editor-actions
  '("$Copy" "$Cut" "$Paste" "$SelectAll" "$Undo" "$Redo")
  "編輯欄位可沿用的動作。")

(defun traceforge-popup--bind (map id command)
  "將 ID 在目前方案的所有快捷鍵於 MAP 中指定給 COMMAND。"
  (dolist (key (traceforge-actions-keys id))
    (define-key map (kbd key) command)))

(defun traceforge-popup-guards (commands &optional editable)
  "依 COMMANDS 建立動作攔截表，EDITABLE 非空時允許基本文字編輯，預設關閉。"
  (unless (and (proper-list-p commands) (booleanp editable))
    (user-error "請提供彈窗動作對應表與布林編輯開關"))
  (let ((catalog (traceforge-actions-catalog)) (map (make-sparse-keymap)) seen)
    (dolist (pair commands)
      (unless (and (consp pair) (assoc (car pair) catalog) (commandp (cdr pair))
                   (not (member (car pair) seen)))
        (user-error "未註冊、重複或無效的彈窗動作 %S" pair))
      (push (car pair) seen))
    (dolist (entry catalog)
      (traceforge-popup--bind map (car entry) #'ignore))
    (dolist (id (and editable traceforge-popup--editor-actions))
      (when (assoc id catalog) (traceforge-popup--bind map id nil)))
    (dolist (entry commands) (traceforge-popup--bind map (car entry) (cdr entry)))
    map))

(defconst traceforge-popup--confirm-font '(:family "Segoe UI" :height 105)
  "確認窗使用的介面字型。")

(defun traceforge-popup--choice (spec key)
  "使用 SPEC 的選取狀態繪製 KEY 所指的按鈕。"
  (let* ((selected (eq (plist-get spec :selected) key))
         (link (if (facep 'traceforge-appearance-warning-link) 'traceforge-appearance-warning-link 'link))
         (normal (if (facep 'tab-line-tab-current) 'tab-line-tab-current 'mode-line-inactive))
         (accent (face-foreground link nil t))
         (face (if selected
                   `(:foreground ,(face-background 'header-line nil t) :background ,accent
                     :box (:line-width 5 :color ,accent))
                 `(:inherit ,normal
                   :box (:line-width 5 :color ,(face-background normal nil t))))))
    (propertize (concat "   " (plist-get spec key) "   ") 'face (list face traceforge-popup--confirm-font)
                'traceforge-popup-choice key 'mouse-face 'highlight 'pointer 'hand)))

(defun traceforge-popup--draw-confirm (frame buffer spec)
  "在 FRAME 的 BUFFER 繪製 SPEC 的標題、訊息與按鈕。"
  (traceforge-popup-size frame (if (string-search "\n" (plist-get spec :text)) '(430 . 166) '(430 . 146)))
  (with-current-buffer buffer
    (let* ((inhibit-read-only t)
           (buttons (concat (traceforge-popup--choice spec :accept) "     "
                            (traceforge-popup--choice spec :cancel)))
           (space (max (traceforge-popup-px 200) (+ (string-pixel-width buttons) (traceforge-popup-px 18)))))
      (erase-buffer)
      (insert "\n     " (propertize (plist-get spec :title) 'face 'bold)
              "\n\n     " (plist-get spec :text) "\n\n"
              (propertize " " 'display `(space :align-to (- right (,space)))) buttons)
      (goto-char (point-min)))))

(defun traceforge-popup--confirm-keys (buffer move choose)
  "為 BUFFER 建立切換 MOVE 與決定 CHOOSE 的回應表。"
  (let ((cancel (lambda () (interactive) (funcall choose :cancel)))
        (click (lambda ()
                 (interactive)
                 (let ((position (posn-point (event-end last-input-event))))
                   (when-let* (((integerp position))
                               (key (get-text-property position 'traceforge-popup-choice buffer)))
                     (funcall choose key))))))
    (define-keymap "<escape>" cancel "M-<f4>" cancel "<left>" move "<right>" move
                   "<tab>" move "<backtab>" move "S-<tab>" move "<return>" choose
                   "SPC" choose "<mouse-1>" click)))

(defun traceforge-popup--confirm-spec (title text options)
  "建窗前檢查 TITLE、TEXT、OPTIONS，複製本次確認需要的文字。"
  (unless (and (proper-list-p options) (plistp options)
               (memq (plist-get options :default) '(accept cancel))
               (functionp (plist-get options :callback)))
    (user-error "請指定確認窗的預選按鈕與回呼"))
  (let ((accept (plist-get options :accept)) (cancel (plist-get options :cancel)))
    (dolist (s (list title text accept cancel))
      (unless (and (stringp s) (not (string-blank-p s))) (user-error "確認窗需要標題、訊息與兩個按鈕")))
    (when (or (string-match-p "[\r\n]" (concat title accept cancel))
              (string-match-p "\r\\|\n.*\n" text))
      (user-error "確認訊息最多兩行，標題和按鈕限單行"))
    (list :title (substring-no-properties title) :text (substring-no-properties text)
          :accept (substring-no-properties accept) :cancel (substring-no-properties cancel)
          :selected (if (eq (plist-get options :default) 'accept) :accept :cancel))))

(defun traceforge-popup-confirm (title text options)
  "以 TITLE 與 TEXT 顯示確認，回傳可撤回的 frame。
OPTIONS 須提供 :accept 和 :cancel 文字、:default 選項 accept 或 cancel
及 :callback 函式。確認時在焦點還原後通知 t，取消時在清理中通知 nil。"
  (let* ((spec (traceforge-popup--confirm-spec title text options))
         (callback (plist-get options :callback))
         frame buffer ready accepted
         (cleanup (lambda ()
                    (when (buffer-live-p buffer) (kill-buffer buffer))
                    (when (and ready (not accepted)) (funcall callback nil))))
         (draw (lambda () (traceforge-popup--draw-confirm frame buffer spec)))
         (move (lambda ()
                 (interactive)
                 (plist-put spec :selected (if (eq :accept (plist-get spec :selected)) :cancel :accept))
                 (funcall draw)))
         (choose (lambda (&optional key)
                   (interactive)
                   (when (and ready (eq frame traceforge-popup--frame))
                     (setq accepted (eq :accept (or key (plist-get spec :selected))))
                     (traceforge-popup-close frame)
                     (when accepted (funcall callback t))))))
    (setq frame (traceforge-popup-create (plist-get spec :title) cleanup draw))
    (unwind-protect
        (progn
          (setq buffer (generate-new-buffer " *Confirm*"))
          (with-current-buffer buffer
            (special-mode)
            (setq-local cursor-type nil mode-line-format nil header-line-format nil
                        display-line-numbers nil truncate-lines t)
            (face-remap-add-relative 'default traceforge-popup--confirm-font 'mode-line))
          (set-window-buffer (frame-selected-window frame) buffer)
          (funcall draw)
          (traceforge-popup-show frame (traceforge-popup--confirm-keys buffer move choose))
          (setq ready t)
          frame)
      (unless ready (traceforge-popup-close frame)))))

(provide 'traceforge-popup)
;;; traceforge-popup.el ends here
