;;; traceforge-settings.el --- 設定視窗 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-plugins)
(require 'traceforge-trust)
(require 'traceforge-popup)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-appearance)
(require 'json)
(require 'button)
(require 'svg)
(require 'warnings)

(defvar traceforge-settings--frame nil "目前的設定視窗。")
(defvar traceforge-settings--nav nil "左側類別與搜尋。")
(defvar traceforge-settings--pane nil "設定頁面。")
(defvar traceforge-settings--details nil "擴充清單右側的詳細資訊。")
(defvar traceforge-settings--footer nil "確認、取消與套用按鈕。")
(defvar traceforge-settings--last nil "最後成功載入或保存的原始內容。")
(defvar traceforge-settings--page 'appearance "上次開啟的設定頁。")
(defvar traceforge-settings--problem nil "載入失敗的原因。")

(require 'face-remap)

(defvar traceforge-settings--origin nil "開啟設定前的焦點。")
(defvar traceforge-settings--plugin-baseline [] "上次套用或開啟設定時的擴充偏好。")
(defvar traceforge-settings--baseline nil "開啟或上次套用時的鍵位方案。")
(defvar traceforge-settings--buffers nil "關閉設定時應清除的緩衝區。")
(defvar traceforge-settings--scale 1.0 "顯示器的實體與邏輯像素比例。")

(defvar traceforge-settings--locations nil "獨立捲動的信任位置清單窗格。")
(defvar traceforge-settings--records 'unread "信任位置頁開啟時的記錄，未讀取時為 unread，無法讀取時為 failed。")
(defvar traceforge-settings--changes nil "尚未套用的目錄選擇，由新到舊排列。")
(defvar traceforge-settings--selected nil "目前選取的信任位置鍵。")
(defvar traceforge-settings--notice nil "移除後的上層信任提示。")
(defvar traceforge-settings--issue nil "信任位置頁最近一次讀寫錯誤。")
(defvar traceforge-settings--sent nil "本次開窗是否曾送出信任變更。")
(defvar traceforge-settings--preferences nil "開窗或上次保存時個人偏好的序列化內容。")

(defun traceforge-settings-enable ()
  "核心動作就緒後註冊 Settings 並載入個人設定，無效檔案保留供修復。"
  (traceforge-actions-register "ShowSettings" #'traceforge-settings-open '(:keys ("C-M-s")))
  (condition-case failure
      (traceforge-settings-load)
    (user-error
     (setq traceforge-settings--problem (error-message-string failure))
     (message "%s" traceforge-settings--problem)))
  (force-mode-line-update t))

(defun traceforge-settings--px (size)
  "將邏輯尺寸 SIZE 換算成目前螢幕的像素。"
  (round (* size traceforge-settings--scale)))

(define-derived-mode traceforge-settings-mode special-mode "Settings"
  "用 Tab、Enter 和滑鼠操作設定頁。"
  (traceforge-actions-suspend t)
  (setq-local cursor-type nil mode-line-format nil truncate-lines t
              line-spacing (traceforge-settings--px 6))
  (face-remap-add-relative 'default '(:family "Segoe UI" :height 98) 'header-line)
  (local-set-key [double-mouse-1] #'traceforge-settings--double-click)
  (local-set-key [escape] #'traceforge-settings-cancel)
  (local-set-key (kbd "TAB") #'forward-button)
  (local-set-key [tab] #'forward-button)
  (local-set-key [backtab] #'backward-button)
  (local-set-key [return] #'push-button)
  (local-set-key (kbd "RET") #'push-button)
  (cl-loop for code from 32 to 126 do
           (local-set-key (vector code) #'traceforge-settings--type))
  (local-set-key [backspace] #'traceforge-settings--backspace)
  (local-set-key (kbd "C-v") #'traceforge-settings--paste)
  (local-set-key (kbd "C-f") #'traceforge-settings--focus-search)
  (local-set-key (kbd "C-g") #'traceforge-settings-cancel))

(defun traceforge-settings--section (window name)
  "將 WINDOW 設為顯示 NAME 的專用區域。"
  (let ((buffer (generate-new-buffer name)))
    (push buffer traceforge-settings--buffers)
    (with-current-buffer buffer (traceforge-settings-mode))
    (set-window-buffer window buffer)
    (set-window-dedicated-p window t)
    (set-window-fringes window 0 0)
    (set-window-scroll-bars window nil nil nil nil t)
    window))

(defun traceforge-settings--layout ()
  "依本機 IDE 的邏輯像素配置導覽、設定頁與底部按鈕。"
  (let* ((window-min-height 1)
         (window-resize-pixelwise t)
         (main (selected-window))
         (foot-height (max (frame-char-height)
                           (- (traceforge-settings--px 52) (window-pixel-height (minibuffer-window)))))
         (footer (split-window main (- foot-height) 'below t))
         (pane (split-window main (traceforge-settings--px 245) 'right t)))
    (setq traceforge-settings--nav (traceforge-settings--section main " *Settings navigation*")
          traceforge-settings--pane (traceforge-settings--section pane " *Settings page*")
          traceforge-settings--footer (traceforge-settings--section footer " *Settings buttons*"))))

(defun traceforge-settings--control ()
  "依目前介面配色建立有邊框的欄位和按鈕。"
  (list :inherit 'default :background (face-background 'mode-line)
        :box (list :line-width (traceforge-settings--px 1)
                   :color (face-background 'highlight))))

(defun traceforge-settings--button (label command &optional face)
  "加入執行 COMMAND 的 LABEL 按鈕，省略 FACE 時沿用設定頁文字。"
  (insert-text-button label 'action (lambda (_) (funcall command))
                      'face (if (eq face 'control) (traceforge-settings--control) (or face 'default)) 'mouse-face 'highlight 'follow-link t))

(defmacro traceforge-settings--draw (window &rest body)
  "在 WINDOW 的唯讀緩衝區中以 BODY 取代原有內容。"
  (declare (indent 1))
  `(with-current-buffer (window-buffer ,window)
     (let ((inhibit-read-only t))
       (erase-buffer)
       ,@body
       (goto-char (point-min)))))

(defvar traceforge-settings--query "" "左側分類搜尋文字。")
(defvar traceforge-settings--action-query "" "右側動作搜尋文字。")
(defvar traceforge-settings--shortcut nil "目前反查的鍵位。")
(defvar traceforge-settings--plugin-query "" "本機外掛搜尋文字。")
(defvar traceforge-settings--plugin nil "右欄選定的外掛。")
(defconst traceforge-settings--pages
  '((appearance "Appearance" "Appearance & Behavior" "Theme Editor color scheme")
    (locations "Trusted Locations" "Appearance & Behavior" "Project Trust Safe Mode")
    (keymap "Keymap" nil "Keyboard Shortcut Mouse")
    (font "Font" "Editor" "Size")
    (scheme "Color Scheme" "Editor" "Colors")
    (plugins "Plugins" nil "Installed Install Plugin from Disk"))
  "目前提供的設定頁面、群組與搜尋關鍵字。")

(defun traceforge-settings--space (width &optional height)
  "建立 WIDTH 邏輯像素的留白，省略 HEIGHT 時沿用文字高度。"
  (propertize " " 'display
              `(space :width (,(traceforge-settings--px width))
                      ,@(when height `(:height (,(traceforge-settings--px height)) :ascent 68)))))

(defun traceforge-settings--icon (code)
  "以 Windows 系統圖示字型顯示 CODE。"
  (propertize " " 'display (propertize code 'face '(:family "Segoe Fluent Icons" :height 100))))

(defun traceforge-settings--page (page)
  "切換到 PAGE 並更新導覽選取狀態。"
  (setq traceforge-settings--page page)
  (traceforge-settings--render)
  (select-window (if (eq page 'locations) traceforge-settings--locations traceforge-settings--pane)))

(defun traceforge-settings--nav-item (entry)
  "加入 ENTRY 對應的設定頁按鈕。"
  (let ((id (car entry)) (label (cadr entry)) (group (nth 2 entry)))
    (traceforge-settings--button
     (concat (traceforge-settings--space (if group 45 30) 16) label
             (propertize " " 'display '(space :align-to (- right 1))))
     (lambda () (traceforge-settings--page id))
     (if (eq id traceforge-settings--page) 'highlight 'default))
    (insert "\n")))

(defun traceforge-settings--navigation ()
  "繪製左側搜尋框及設定類別。"
  (traceforge-settings--draw traceforge-settings--nav
    (insert (traceforge-settings--space 12 33))
    (traceforge-settings--button
     (concat "   " (traceforge-settings--icon "\ue721") "   " traceforge-settings--query
             (propertize " " 'display '(space :align-to (- right 2))))
     (lambda () (select-window traceforge-settings--nav)) 'control)
    (insert "\n")
    (let (last-group)
      (dolist (entry (traceforge-settings--filtered-pages))
        (let ((group (nth 2 entry)))
          (when (and group (not (equal group last-group)))
            (insert (traceforge-settings--space 15 18) "▾   " group "\n"))
          (setq last-group group)
          (traceforge-settings--nav-item entry))))))

(defun traceforge-settings--field (label text command)
  "在設定頁放置 LABEL 與能執行 COMMAND 的 TEXT 選項。"
  (insert (traceforge-settings--space 22 32) label "    ")
  (traceforge-settings--button (concat "   " text "     ▾   ") command 'control)
  (insert "\n"))

(defun traceforge-settings--menu (title choices)
  "以 TITLE 顯示 CHOICES 的標籤和對應值，取消時回傳 nil。"
  (condition-case nil
      (x-popup-menu t (list title (cons title choices)))
    (quit nil)))

(defun traceforge-settings--choose (title names)
  "以 TITLE 顯示可選的 NAMES。"
  (traceforge-settings--menu title (mapcar (lambda (name) (cons name name)) names)))

(defun traceforge-settings--choose-style (key)
  "選取 KEY 對應的值並立即預覽。"
  (let* ((options (traceforge-appearance-options))
         (value (pcase key
                  (:theme (traceforge-settings--choose "Theme" (plist-get options :themes)))
                  (:scheme (traceforge-settings--choose "Editor color scheme"
                                                       (plist-get options :schemes)))
                  (:font (completing-read "Font  " (sort (font-family-list) #'string-lessp) nil t))
                  (:size (read-number "Size  " (plist-get (traceforge-appearance-current) :size))))))
    (when value
      (let ((frame-inhibit-implied-resize t))
        (traceforge-appearance-preview (list key value)))
      (traceforge-settings--render))))

(defun traceforge-settings--style-page ()
  "依頁面列出目前可調整的外觀欄位。"
  (let ((style (traceforge-appearance-current)))
    (when (eq traceforge-settings--page 'appearance)
      (traceforge-settings--field "Theme" (plist-get style :theme)
                                  (lambda () (traceforge-settings--choose-style :theme))))
    (when (memq traceforge-settings--page '(appearance scheme))
      (traceforge-settings--field "Editor color scheme" (plist-get style :scheme)
                                  (lambda () (traceforge-settings--choose-style :scheme))))
    (when (eq traceforge-settings--page 'font)
      (traceforge-settings--field "Font" (plist-get style :font)
                                  (lambda () (traceforge-settings--choose-style :font)))
      (traceforge-settings--field "Size" (number-to-string (plist-get style :size))
                                  (lambda () (traceforge-settings--choose-style :size))))))

(defun traceforge-settings--plugin-layout ()
  "只在外掛頁將右半部切成清單及詳細資料。"
  (let ((plugins (eq traceforge-settings--page 'plugins))
        (window-resize-pixelwise t))
    (cond
     ((and plugins (not (window-live-p traceforge-settings--details)))
      (setq traceforge-settings--details
            (traceforge-settings--section
             (split-window traceforge-settings--pane nil 'right) " *Settings details*")))
     ((and (not plugins) (window-live-p traceforge-settings--details))
      (let ((buffer (window-buffer traceforge-settings--details)))
        (delete-window traceforge-settings--details)
        (setq traceforge-settings--details nil
              traceforge-settings--buffers (delq buffer traceforge-settings--buffers))
        (kill-buffer buffer))))))

(defun traceforge-settings--confirm (prompt &optional removal)
  "分行顯示 PROMPT。REMOVAL 非空時，鍵盤移除須輸入完整答覆。"
  (let ((width 0) (start 0) parts
        ;; yes-or-no-p 在 C 端直接檢查事件。移除會立即刪檔，避免連按 Enter 誤選 Yes。
        (use-short-answers nil) (use-dialog-box t)
        (last-nonmenu-event (unless removal '(mouse-1))))
    (dotimes (i (length prompt))
      (let ((size (char-width (aref prompt i))))
        (when (> (+ width size) 26)
          (push (substring prompt start i) parts)
          (setq width 0 start i))
        (setq width (if (= (aref prompt i) ?\n) 0 (+ width size)))))
    (push (substring prompt start) parts)
    (yes-or-no-p (string-join (nreverse parts) "\n"))))

(defun traceforge-settings--plugins-menu ()
  "從本機檔案安裝擴充。"
  (when (eq 'disk (traceforge-settings--menu "Plugins" '(("Install Plugin from Disk" . disk))))
    (when-let* ((name (traceforge-plugins-install
                       (read-file-name "Install Plugin from Disk  " nil nil t) #'traceforge-settings--confirm)))
      (setq traceforge-settings--plugin name traceforge-settings--plugin-query "")
      (traceforge-settings--render))))

(defun traceforge-settings--toggle (row)
  "切換 ROW 下次啟動時的狀態，必要時先詢問。"
  (when (traceforge-plugins-enable (plist-get row :name) (not (plist-get row :enabled)) #'traceforge-settings--confirm)
    (traceforge-settings--render)))

(defun traceforge-settings--plugin-field (name field)
  "顯示 NAME 的 FIELD，支援開關、文字及單選。"
  (let* ((key (car field))
         (current (traceforge-plugins-value name key t))
         (label (pcase current ('t "On") (:false "Off") (_ current))))
    (traceforge-settings--field
     key label
     (lambda ()
       (when-let* ((value (pcase (cadr field)
                            ('boolean (if (eq current t) :false t))
                            ('choice (traceforge-settings--choose key (nthcdr 3 field)))
                            ('string (read-string (concat key "  ") current)))))
         (traceforge-plugins-set name key value)
         (traceforge-settings--render))))))

(defun traceforge-settings--plugin-buttons (row)
  "依 ROW 的檔案及啟用記錄提供可用操作。"
  (let ((name (plist-get row :name)) (installed (plist-get row :installed)))
    (insert (traceforge-settings--space 16 32))
    (when (and installed (not (plist-get row :enabled)))
      (traceforge-settings--button "   Enable   " (lambda () (traceforge-settings--toggle row)) 'control)
      (insert "  "))
    (when (plist-get row :requested)
      (traceforge-settings--button
       "   Disable   "
       (lambda ()
         (traceforge-plugins-enable name nil #'traceforge-settings--confirm)
         (traceforge-settings--render))
       'control)
      (insert "  "))
    (when installed
      (traceforge-settings--button
       "   Uninstall   "
       (lambda ()
         (when (traceforge-plugins-remove name (lambda (prompt) (traceforge-settings--confirm prompt t)))
           (traceforge-settings--render)))
       'control))
    (insert "\n")))

(defun traceforge-settings--plugin-details (row)
  "在清單右側顯示 ROW 的說明和狀態。"
  (traceforge-settings--draw traceforge-settings--details
    (when row
      (let ((name (plist-get row :name)))
        (insert (traceforge-settings--space 16 44) (propertize name 'face 'bold)
                "     " (or (plist-get row :version) (if (plist-get row :installed) "" "Missing")) "\n"
                (traceforge-settings--space 16 30) (or (plist-get row :summary) "") "\n")
        (traceforge-settings--plugin-buttons row)
        (when (plist-get row :restart)
          (insert (traceforge-settings--space 16 27) "Restart required\n"))
        (when-let* ((issue (plist-get row :problem)))
          (setq-local truncate-lines nil truncate-partial-width-windows nil)
          (insert (traceforge-settings--space 16 27) (propertize issue 'face 'warning) "\n"))
        (dolist (field (plist-get row :fields)) (traceforge-settings--plugin-field name field))))))

(defun traceforge-settings--switch (enabled)
  "依 ENABLED 畫出開關，沒有 SVG 時保留可讀的文字。"
  (let ((label (if enabled "On" "Off")))
    (if (image-type-available-p 'svg)
        (let* ((width (traceforge-settings--px 26))
               (height (traceforge-settings--px 16))
               (radius (/ height 2))
               (svg (svg-create width height)))
          (svg-rectangle svg 0 0 width height :rx radius :ry radius
                         :fill (if enabled "#3576ec" "#666c78"))
          (svg-circle svg (if enabled (- width radius) radius) radius (traceforge-settings--px 5)
                      :fill "#ffffff")
          (propertize label 'display (svg-image svg :ascent 'center :scale 1)))
      label)))

(defun traceforge-settings--plugin-row (row)
  "在已安裝清單加入 ROW。"
  (let ((name (plist-get row :name)))
    (insert (traceforge-settings--space 12 34))
    (traceforge-settings--button
     (concat "    " name "     " (or (plist-get row :version) (if (plist-get row :installed) "" "Missing")))
     (lambda () (setq traceforge-settings--plugin name) (traceforge-settings--render))
     (if (equal name traceforge-settings--plugin) 'highlight 'default))
    (when (plist-get row :installed)
      (insert (propertize " " 'display '(space :align-to (- right 7))))
      (traceforge-settings--button (traceforge-settings--switch (plist-get row :enabled))
                                   (lambda () (traceforge-settings--toggle row))))
    (insert "\n")))

(defun traceforge-settings--plugins-page ()
  "繪製外掛搜尋、安裝、清單及目前的選取。"
  (let* ((rows (cl-loop for row in (traceforge-plugins-list)
                        when (traceforge-settings--matches traceforge-settings--plugin-query
                                                          (plist-get row :name))
                        collect row))
         (current (or (seq-find (lambda (row) (equal (plist-get row :name)
                                                     traceforge-settings--plugin)) rows)
                      (car rows))))
    (setq traceforge-settings--plugin (plist-get current :name))
    (insert (traceforge-settings--space 16 33))
    (traceforge-settings--button
     (concat "  " (traceforge-settings--icon "\ue721") "   "
             (if (string-empty-p traceforge-settings--plugin-query)
                 "Search plugins" traceforge-settings--plugin-query)
             (propertize " " 'display '(space :align-to (- right 6))))
     #'traceforge-settings--focus-search 'control)
    (insert "   ")
    (traceforge-settings--button "\ue713" #'traceforge-settings--plugins-menu
                                 '(:family "Segoe Fluent Icons" :height 110))
    (insert "\n" (traceforge-settings--space 16 32) (format "Installed   %d\n" (length rows)))
    (mapc #'traceforge-settings--plugin-row rows)
    (traceforge-settings--plugin-details current)))

(defun traceforge-settings--locations-reset ()
  "結束本次信任位置編輯，清除選取與未保存的草稿。"
  (setq traceforge-settings--records 'unread traceforge-settings--changes nil traceforge-settings--selected nil
        traceforge-settings--notice nil traceforge-settings--issue nil traceforge-settings--sent nil))

(defun traceforge-settings--read-locations (&optional saved)
  "讀取目前記錄。SAVED 表示先前的寫入已完成。"
  (setq traceforge-settings--changes nil traceforge-settings--selected nil traceforge-settings--notice nil traceforge-settings--issue nil)
  (condition-case failure
      (setq traceforge-settings--records (traceforge-trust-locations))
    (error
     (setq traceforge-settings--records 'failed
           traceforge-settings--issue (concat (when saved "信任已保存，重新讀取失敗。")
                            (error-message-string failure))))))

(defun traceforge-settings--location-name (dir)
  "將目錄鍵 DIR 顯示成 Windows 路徑，保留磁碟根斜線。"
  (subst-char-in-string ?/ ?\\ (if (= (length dir) 3) dir (substring dir 0 -1))))

(defun traceforge-settings--draft ()
  "取得本次編輯後的全部明確選擇，保留預覽供上層判定。"
  (when (listp traceforge-settings--records)
    (append (seq-filter #'cdr traceforge-settings--changes)
            (seq-remove (lambda (row) (assoc (car row) traceforge-settings--changes #'string-equal-ignore-case))
                        traceforge-settings--records))))

(defun traceforge-settings--trusted ()
  "回傳草稿中可見的信任目錄，包含目前禁止新增的舊記錄。"
  (cl-loop for (dir . choice) in (traceforge-settings--draft) when (eq choice 'trusted) collect dir))

(defun traceforge-settings--revert ()
  "只捨棄信任位置草稿，重新讀取磁碟。"
  (traceforge-settings--read-locations)
  (traceforge-settings--page 'locations))

(defun traceforge-settings--list-close ()
  "離開信任位置時回收專用清單窗格及緩衝區。"
  (when (window-live-p traceforge-settings--locations)
    (let ((buffer (window-buffer traceforge-settings--locations)))
      (delete-window traceforge-settings--locations)
      (setq traceforge-settings--locations nil traceforge-settings--buffers (delq buffer traceforge-settings--buffers))
      (kill-buffer buffer)))
  (when (window-live-p traceforge-settings--pane)
    (with-current-buffer (window-buffer traceforge-settings--pane)
      (setq truncate-lines t)
      (kill-local-variable 'bidi-display-reordering))))

(defun traceforge-settings--list-open ()
  "使長清單與上方說明和工具列分開捲動，只在清單內綁定選取按鍵。"
  (unless (window-live-p traceforge-settings--locations)
    (let ((window-min-height 1) (window-resize-pixelwise t))
      (setq traceforge-settings--locations (traceforge-settings--section (split-window traceforge-settings--pane nil 'below) " *Trusted Locations*")))
    (set-window-fringes traceforge-settings--locations (traceforge-settings--px 16) (traceforge-settings--px 10))
    (with-current-buffer (window-buffer traceforge-settings--locations)
      (face-remap-add-relative 'fringe 'default)
      (setq-local truncate-lines nil line-spacing (traceforge-settings--px 3) bidi-display-reordering nil)
      (use-local-map (copy-keymap (current-local-map)))
      (dolist (key '([up] [down] [home] [end]))
        (local-set-key key #'traceforge-settings--move))
      (local-set-key (kbd "M-<insert>") #'traceforge-settings--new-location)
      (local-set-key (kbd "M-<delete>") #'traceforge-settings--remove-location))))

(defun traceforge-settings--list-size ()
  "依標題、說明和錯誤文字高度調整兩個窗格，為清單保留空間。"
  (let* ((top traceforge-settings--pane) (size (window-pixel-height top))
         (height (cdr (window-text-pixel-size top (point-min) (point-max))))
         (limit (- (+ size (window-pixel-height traceforge-settings--locations)) (traceforge-settings--px 56)))
         (goal (min limit (max (traceforge-settings--px 107) height)))
         (window-min-height 1) (window-resize-pixelwise t))
    (when (> goal 0)
      (window-resize top (window-resizable top (- goal size) nil nil t) nil nil t))))

(defun traceforge-settings--location-row (dir)
  "在目前清單加入 DIR 的選取按鈕。"
  (let ((name (traceforge-settings--location-name dir)))
    (traceforge-settings--button
     (concat (traceforge-settings--space 3 18) name (unless (traceforge-trust-allowed-p dir) "  (Invalid)")
             (propertize " " 'display '(space :align-to (- right 1))))
     (lambda () (traceforge-settings--select-location dir))
     (if (equal dir traceforge-settings--selected) 'highlight 'default))
    (insert "\n")))

(defun traceforge-settings--rows ()
  "保留清單頂端位置並讓選取列可見。"
  (let ((start (window-start traceforge-settings--locations)) (dirs (traceforge-settings--trusted)) selected)
    (traceforge-settings--draw traceforge-settings--locations
      (when (and (not dirs) (not (eq traceforge-settings--records 'failed)))
        (insert (traceforge-settings--space 1 (min 248 (round (/ (window-pixel-height traceforge-settings--locations) (* 2 traceforge-settings--scale)))))
                (propertize " " 'display '(space :align-to (- center 7)))
                (propertize "Nothing to show" 'face 'shadow)))
      (dolist (dir dirs)
        (when (equal dir traceforge-settings--selected) (setq selected (point)))
        (traceforge-settings--location-row dir)))
    (with-selected-window traceforge-settings--locations
      (goto-char (or selected (point-min)))
      (set-window-start nil (min start (point-max)) t)
      (when (and selected (not (pos-visible-in-window-p selected)))
        (recenter (if (< selected start) 0 -1))))))

(defun traceforge-settings--select-location (dir)
  "選取 DIR 並保持焦點在清單。"
  (setq traceforge-settings--selected dir)
  (traceforge-settings--render)
  (select-window traceforge-settings--locations))

(defun traceforge-settings--move ()
  "使用方向鍵、Home 或 End 單選位置。"
  (interactive)
  (let* ((dirs (traceforge-settings--trusted))
         (index (seq-position dirs traceforge-settings--selected))
         (last (1- (length dirs))))
    (when dirs
      (traceforge-settings--select-location
       (nth (pcase last-command-event
              ('home 0) ('end last)
              ('up (max 0 (1- (or index 1))))
              (_ (min last (1+ (or index -1)))))
            dirs)))))

(defvar traceforge-settings--dialog nil "新增信任位置的子視窗。")
(defvar traceforge-settings--title nil "新增窗標題與關閉按鈕。")
(defvar traceforge-settings--path nil "新增窗單行目錄欄。")
(defvar traceforge-settings--folder nil "新增窗的原生目錄選擇器入口。")
(defvar traceforge-settings--buttons nil "新增窗的確認與取消按鈕。")
(defvar traceforge-settings--target nil "新增窗目前的鍵盤焦點。")
(defvar traceforge-settings--message nil "新增位置時需顯示的驗證訊息。")
(defvar traceforge-settings--fields nil "新增窗的專用緩衝區。")
(defvar-local traceforge-settings--guards nil "新增窗的控制鍵與背景快捷鍵攔截表。")
(defconst traceforge-settings--order '(ok cancel path browse) "新增位置的 Tab 順序。")

(defun traceforge-settings--clean-dialog ()
  "移除新增窗鍵位與所有專用緩衝區。"
  (setq emulation-mode-map-alists (remq 'traceforge-settings--guards emulation-mode-map-alists))
  (dolist (buffer traceforge-settings--fields)
    (when (buffer-live-p buffer) (kill-buffer buffer)))
  (setq traceforge-settings--dialog nil traceforge-settings--title nil traceforge-settings--path nil
        traceforge-settings--folder nil traceforge-settings--buttons nil traceforge-settings--fields nil
        traceforge-settings--target nil traceforge-settings--message nil))

(defun traceforge-settings--dismiss ()
  "只關閉新增窗，不影響位置草稿。"
  (interactive)
  (when traceforge-settings--dialog (traceforge-popup-close traceforge-settings--dialog)))

(defun traceforge-settings--activate ()
  "執行新增窗目前聚焦的按鈕或提交輸入。"
  (interactive)
  (pcase traceforge-settings--target
    ('cancel (traceforge-settings--dismiss))
    ('browse (traceforge-settings--browse))
    (_ (traceforge-settings--submit))))

(defun traceforge-settings--cycle (back)
  "在新增窗巡覽按鈕與欄位，BACK 非空時反向。"
  (let ((order (if back (reverse traceforge-settings--order) traceforge-settings--order)))
    (traceforge-settings--target (or (cadr (memq traceforge-settings--target order)) (car order)))))

(defun traceforge-settings--controls (editable)
  "建立新增窗控制鍵，EDITABLE 表示可編輯的路徑欄。"
  (let* ((next (lambda () (interactive) (traceforge-settings--cycle nil)))
         (back (lambda () (interactive) (traceforge-settings--cycle t)))
         (keys (define-keymap
                 "<escape>" #'traceforge-settings--dismiss
                 "M-<f4>" #'traceforge-settings--dismiss "C-g" #'traceforge-settings--dismiss
                 "<tab>" next "TAB" next "<backtab>" back "S-<tab>" back
                 "<return>" #'traceforge-settings--activate "RET" #'traceforge-settings--activate)))
    (if editable
        (set-keymap-parent keys (traceforge-editing-single-line-map))
      (keymap-set keys "SPC" #'traceforge-settings--activate)
      (keymap-set keys "<remap> <self-insert-command>" #'ignore))
    (list (cons t keys) (cons t (traceforge-popup-guards nil editable)))))

(defun traceforge-settings--area (window name &optional editable)
  "為 WINDOW 建立 NAME 專用緩衝區。只在 EDITABLE 非空時啟用文字編輯。"
  (let ((buffer (generate-new-buffer name)))
    (push buffer traceforge-settings--fields)
    (with-current-buffer buffer
      (if editable
          (progn
            (text-mode)
            (buffer-enable-undo)
            (add-hook 'after-change-functions #'traceforge-settings--edited nil t)
            (add-hook 'post-command-hook #'traceforge-settings--follow nil t))
        (special-mode))
      (setq-local mode-line-format nil header-line-format nil display-line-numbers nil
                  cursor-type (when editable '(bar . 2)) truncate-lines t
                  hscroll-step 1 hscroll-margin 2 bidi-display-reordering nil
                  traceforge-settings--guards (traceforge-settings--controls editable))
      (face-remap-add-relative 'default '(:family "Segoe UI" :height 98) (if editable 'default 'header-line))
      (face-remap-add-relative 'fringe 'header-line))
    (set-window-buffer window buffer)
    (set-window-dedicated-p window t)
    (set-window-fringes window (if editable (traceforge-settings--px 16) 0) 0)
    window))

(defun traceforge-settings--dialog-size ()
  "依驗證訊息調整新增窗高度，保持欄位及底列可見。"
  (traceforge-popup-size traceforge-settings--dialog (cons 361 (if traceforge-settings--message 146 117))))

(defun traceforge-settings--layout-dialog ()
  "將輸入區分為標題、路徑、瀏覽按鈕與頁尾。"
  (let* ((window-min-height 1) (window-min-width 2) (window-resize-pixelwise t)
         (top (frame-selected-window traceforge-settings--dialog))
         (field (split-window top (traceforge-settings--px 42) 'below t))
         (buttons (split-window field (traceforge-settings--px 26) 'below t))
         (folder (split-window field (- (traceforge-settings--px 42)) 'right t)))
    (setq traceforge-settings--title (traceforge-settings--area top " *Location title*")
          traceforge-settings--path (traceforge-settings--area field " *Location field*" t)
          traceforge-settings--folder (traceforge-settings--area folder " *Location picker*")
          traceforge-settings--buttons (traceforge-settings--area buttons " *Location buttons*"))
    (traceforge-settings--draw traceforge-settings--title
      (insert (traceforge-settings--space 15 29) (propertize "New Trusted Location" 'face 'bold)
              (propertize " " 'display '(space :align-to (- right 4))))
      (traceforge-settings--button " × " #'traceforge-settings--dismiss))))

(defun traceforge-settings--dialog-button (id name command)
  "插入識別為 ID 的 NAME 按鈕，執行 COMMAND。"
  (traceforge-settings--button
   name command
   (if (eq traceforge-settings--target id) '(:inherit highlight :box (:line-width -2)) 'control)))

(defun traceforge-settings--redraw-dialog ()
  "依焦點和輸入錯誤重繪新增窗按鈕，不改變選取。"
  (traceforge-settings--draw traceforge-settings--folder
    (insert (traceforge-settings--space 1 21))
    (traceforge-settings--dialog-button 'browse (concat " " (traceforge-settings--icon "\ue8b7") " ") #'traceforge-settings--browse))
  (traceforge-settings--draw traceforge-settings--buttons
    (when traceforge-settings--message
      (insert (traceforge-settings--space 16 25) (propertize traceforge-settings--message 'face 'error) "\n"))
    (insert (propertize "\n" 'face '(:height 40))
            (traceforge-settings--space 1 25) (propertize " " 'display '(space :align-to (- right 22))))
    (traceforge-settings--dialog-button 'ok "       OK       " #'traceforge-settings--submit)
    (insert (traceforge-settings--space 8))
    (traceforge-settings--dialog-button 'cancel "    Cancel    " #'traceforge-settings--dismiss)))

(defun traceforge-settings--edited (_begin _end _old)
  "路徑改變時清空過期錯誤，保留訊息列高度。"
  (when (and traceforge-settings--message (not (string-empty-p traceforge-settings--message)))
    (setq traceforge-settings--message "")
    (traceforge-settings--redraw-dialog)))

(defun traceforge-settings--target (target)
  "將鍵盤焦點移到 TARGET 並重繪按鈕。"
  (setq traceforge-settings--target target)
  (traceforge-settings--redraw-dialog)
  (select-window (pcase target ('path traceforge-settings--path) ('browse traceforge-settings--folder) (_ traceforge-settings--buttons))))

(defun traceforge-settings--follow ()
  "滑鼠進入欄位後接續鍵盤焦點順序。"
  (when (and (eq (selected-window) traceforge-settings--path) (not (eq traceforge-settings--target 'path)))
    (traceforge-settings--target 'path)))

(defun traceforge-settings--directory ()
  "取得欄位內可新增的既存目錄，先排除不允許的範圍再查磁碟。"
  (let ((input (with-current-buffer (window-buffer traceforge-settings--path)
                 (buffer-substring-no-properties (point-min) (point-max)))))
    (when (string-blank-p input) (user-error "請輸入目錄"))
    (when (string-match-p "[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]" input)
      (user-error "不可使用雙向控制字元"))
    (when (string-prefix-p "//" (subst-char-in-string ?\\ ?/ input))
      (user-error "網路共用僅能安全預覽"))
    (let ((dir (condition-case nil (traceforge-trust-directory input)
                 (user-error (user-error "請輸入有效的完整本機目錄路徑")))))
      (unless (traceforge-trust-allowed-p dir) (user-error "不可將這個範圍設為信任"))
      (unless (file-directory-p dir) (user-error "找不到目錄或無法存取"))
      dir)))

(defun traceforge-settings--dialog-error (reason)
  "顯示短訊息 REASON，留下輸入讓使用者修正。"
  (setq traceforge-settings--message reason)
  (traceforge-settings--dialog-size)
  (traceforge-settings--target 'path))

(defun traceforge-settings--browse ()
  "開啟原生目錄選擇器，取消不清空欄位，原窗已關閉則不取用結果。"
  (let* ((frame traceforge-settings--dialog)
         (start (condition-case nil (traceforge-settings--directory)
                  ((user-error file-error) (or (traceforge-workbench-root) default-directory))))
         (dir (condition-case nil (x-file-dialog "Choose Directory" start nil t t)
                (quit nil))))
    (when (and (eq frame traceforge-settings--dialog) (frame-live-p frame))
      (select-frame-set-input-focus frame)
      (traceforge-settings--target 'path)
      (when dir
        (atomic-change-group
          (erase-buffer)
          (insert (traceforge-settings--location-name (file-name-as-directory dir))))
        (push-mark (point-min) t t)
        ;; 和滑鼠選取一致，未按 Shift 的移動鍵會取消反白。
        (unless (eq (car-safe transient-mark-mode) 'only)
          (setq-local transient-mark-mode
                      (cons 'only (unless (eq transient-mark-mode 'lambda) transient-mark-mode))))
        (setq deactivate-mark nil)))))

(defun traceforge-settings--promote (dir)
  "在覆寫 DIR 的明確預覽選擇前，先確認完整目錄。"
  (condition-case nil
      (traceforge-settings--confirm
       (concat "這個目錄原先選擇安全預覽。\n" (traceforge-settings--location-name dir)
               "\n專案工具可能執行目錄內的程式。改為信任此目錄及其子目錄？"))
    (quit nil)))

(defun traceforge-settings--change-location (dir choice)
  "將 DIR 的草稿設成 CHOICE。對已改動的位置執行反向操作時回到原記錄。"
  (let ((prior (assoc dir traceforge-settings--changes #'string-equal-ignore-case)))
    (if prior
        (setq traceforge-settings--changes (delq prior traceforge-settings--changes))
      (push (cons dir choice) traceforge-settings--changes))))

(defun traceforge-settings--add-location (dir)
  "將 DIR 加入草稿，已在清單時只選取，取消確認則繼續編輯。"
  (let* ((frame traceforge-settings--dialog)
         (original (assoc dir traceforge-settings--records #'string-equal-ignore-case))
         (name (or (car original) dir))
         (existing (seq-find (lambda (row) (string-equal-ignore-case name row)) (traceforge-settings--trusted)))
         (accepted (or existing (not (eq (cdr original) 'preview)) (traceforge-settings--promote name))))
    (when (and (eq frame traceforge-settings--dialog) (frame-live-p frame))
      (if (not accepted)
          (select-frame-set-input-focus frame)
        (traceforge-settings--dismiss)
        (unless existing (traceforge-settings--change-location name 'trusted))
        (setq traceforge-settings--notice nil)
        (traceforge-settings--select-location existing)
        (unless existing (set-window-start traceforge-settings--locations 1))))))

(defun traceforge-settings--submit ()
  "驗證欄位內的目錄，成功才交給草稿處理。"
  (when-let* ((dir (condition-case err (traceforge-settings--directory)
                     (user-error (traceforge-settings--dialog-error (error-message-string err)) nil)
                     (file-error (traceforge-settings--dialog-error "無法存取目錄") nil))))
    (traceforge-settings--add-location dir)))

(defun traceforge-settings--new-location ()
  "新增本機信任位置，讀取失敗時停用。"
  (interactive)
  (when (listp traceforge-settings--records)
    (select-window traceforge-settings--locations)
    (let ((frame (traceforge-popup-create "New Trusted Location"
                                          #'traceforge-settings--clean-dialog
                                          #'traceforge-settings--dialog-size))
          ready)
      (unwind-protect
          (progn
            (setq traceforge-settings--dialog frame)
            (add-to-list 'emulation-mode-map-alists 'traceforge-settings--guards)
            (traceforge-settings--dialog-size)
            (traceforge-settings--layout-dialog)
            (traceforge-popup-show frame nil t)
            (traceforge-settings--target 'ok)
            (setq ready t))
        (unless ready (traceforge-settings--dismiss))))))

(defun traceforge-settings--remove-location ()
  "移除選取位置。若仍有上層授權，提示其路徑。"
  (interactive)
  (when-let* ((dir traceforge-settings--selected) (dirs (traceforge-settings--trusted)) (index (seq-position dirs dir)))
    (traceforge-settings--change-location dir nil)
    (let ((match (traceforge-trust-match dir (traceforge-settings--draft))))
      (setq traceforge-settings--notice
            (when (eq (car match) 'trusted)
              (concat "仍由上層目錄信任  " (traceforge-settings--location-name (cdr match))))))
    (traceforge-settings--select-location (or (nth (1+ index) dirs) (and (> index 0) (nth (1- index) dirs))))))

(defun traceforge-settings--location-page ()
  "顯示信任位置說明、復原及增刪工具列。"
  (when (eq traceforge-settings--records 'unread) (traceforge-settings--read-locations))
  (traceforge-settings--list-open)
  (setq-local truncate-lines nil bidi-display-reordering nil)
  (when (or traceforge-settings--changes traceforge-settings--issue)
    (insert "    ")
    (traceforge-settings--button "Revert changes" #'traceforge-settings--revert 'link))
  (insert "\n" (traceforge-settings--space 17 29) "Projects under these local directories are trusted unless a closer choice applies.\n")
  (dolist (note (list traceforge-settings--issue traceforge-settings--notice))
    (when note (insert (traceforge-settings--space 17) (propertize note 'face 'warning) "\n")))
  (unless (eq traceforge-settings--records 'failed)
    (insert (traceforge-settings--space 17 20))
    (traceforge-settings--button "  +  " #'traceforge-settings--new-location)
    (if traceforge-settings--selected
        (traceforge-settings--button "  −  " #'traceforge-settings--remove-location)
      (insert (propertize "  −  " 'face 'shadow))))
  (traceforge-settings--list-size)
  (traceforge-settings--rows))

(defun traceforge-settings--render ()
  "更新分類和工作頁，不改動目前套用狀態。"
  (traceforge-settings--navigation)
  (traceforge-settings--footer)
  (unless (eq traceforge-settings--page 'locations) (traceforge-settings--list-close))
  (traceforge-settings--plugin-layout)
  (traceforge-settings--draw traceforge-settings--pane
    (let ((entry (assq traceforge-settings--page traceforge-settings--pages)))
      (insert (traceforge-settings--space 18 36))
      (when (nth 2 entry) (insert (nth 2 entry) "   ›   "))
      (insert (propertize (cadr entry) 'face 'bold))
      (unless (eq traceforge-settings--page 'locations) (insert "\n")))
    (pcase traceforge-settings--page
      ('keymap (traceforge-settings--keymap-page))
      ('locations (traceforge-settings--location-page))
      ('plugins (traceforge-settings--plugins-page))
      (_ (traceforge-settings--style-page)))))

(defun traceforge-settings--matches-action (id)
  "依目前的按鍵或名稱篩選 ID。"
  (if traceforge-settings--shortcut
      (member id (traceforge-actions-find traceforge-settings--shortcut))
    (traceforge-settings--matches traceforge-settings--action-query
                                  (concat id " " (traceforge-actions-name id)))))

(defun traceforge-settings--shortcut-label (text)
  "按工作頁的實際字型量測 TEXT，讓按鍵標籤靠齊右緣。"
  (let ((start (point)))
    (insert (propertize text 'face 'shadow))
    (let* ((size (window-text-pixel-size traceforge-settings--pane start (point) t))
           (offset (+ (car size) (traceforge-settings--px 24))))
      (save-excursion
        (goto-char start)
        (insert (propertize " " 'display `(space :align-to (- right (,offset)))))))))

(defun traceforge-settings--row (id)
  "列出動作 ID 和目前的按鍵。"
  (let* ((start (point))
         (keys (traceforge-actions-keys id))
         (key-text (mapconcat #'traceforge-actions-key-name keys "     ")))
    (insert (traceforge-settings--space 50 16) (traceforge-actions-name id))
    (unless (string-empty-p key-text)
      (traceforge-settings--shortcut-label key-text))
    (insert "\n")
    (add-text-properties start (1- (point))
                         (list 'traceforge-action id 'mouse-face 'highlight
                               'help-echo "Double-click to edit shortcuts"))))

(defun traceforge-settings--select-profile ()
  "選取要預覽的鍵位方案。"
  (when-let* ((name (traceforge-settings--choose "Keymap" (traceforge-actions-profiles))))
    (traceforge-actions-select name)
    (traceforge-settings--render)))

(defun traceforge-settings--manage ()
  "在目前方案的齒輪選單提供可以執行的管理命令。"
  (let ((choices '(("Duplicate..." . duplicate))))
    (when (traceforge-settings--personal-p)
      (setq choices (append choices '(("Rename..." . rename)
                                      ("Restore Defaults" . revert) ("Delete" . delete)))))
    (pcase (traceforge-settings--menu "Keymap" choices)
      ('duplicate (traceforge-settings--duplicate))
      ('rename (traceforge-actions-rename (read-string "Rename keymap  " (traceforge-actions-current))))
      ('revert (when (yes-or-no-p "Restore defaults? ") (traceforge-actions-revert)))
      ('delete (when (yes-or-no-p "Delete keymap? ") (traceforge-actions-delete))))
    (traceforge-settings--render)))

(defun traceforge-settings--edit-menu (id)
  "顯示 ID 的鍵位編輯選單，保留其他按鍵。"
  (let* ((remove (cl-loop for key in (traceforge-actions-keys id)
                          collect (cons (concat "Remove " (traceforge-actions-key-name key)) key)))
         (options (append '(("Add Keyboard Shortcut" . keyboard)
                            ("Add Mouse Shortcut" . mouse))
                          remove '(("Reset Shortcuts" . reset))))
         (choice (traceforge-settings--menu "Edit Shortcuts" options)))
    (pcase choice
      ('reset (traceforge-settings--edit id 'reset nil))
      ((pred stringp) (traceforge-settings--edit id 'remove choice))
      ((or 'keyboard 'mouse)
       (when-let* ((key (traceforge-settings--prompt-key choice)))
         (traceforge-settings--edit id 'add key))))))

(defun traceforge-settings--double-click (event)
  "雙擊 EVENT 指向的動作列時顯示快捷鍵選單。"
  (interactive "e")
  (let* ((where (event-start event)) (pos (posn-point where)))
    (when (integer-or-marker-p pos)
      (select-window (posn-window where))
      (when-let* ((id (get-text-property pos 'traceforge-action)))
        (traceforge-settings--edit-menu id)))))

(defun traceforge-settings--action-search ()
  "在動作清單上方顯示按名稱篩選和按鍵反查的入口。"
  (let ((value (if traceforge-settings--shortcut
                   (traceforge-actions-key-name traceforge-settings--shortcut)
                 traceforge-settings--action-query)))
    (insert (traceforge-settings--space 18 36)
            (propertize " " 'display '(space :align-to (- right 44))))
    (traceforge-settings--button
     (concat "   " (traceforge-settings--icon "\ue721") "   " value (propertize " " 'display '(space :align-to (- right 11))))
     #'traceforge-settings--focus-search 'control)
    (insert "   ")
    (traceforge-settings--button "\ue765" #'traceforge-settings--find-key
                                 '(:family "Segoe Fluent Icons" :height 110))
    (when (not (string-empty-p value))
      (traceforge-settings--button "   ×" (lambda () (traceforge-settings--filter 'actions ""))))
    (insert "\n")))

(defun traceforge-settings--keymap-page ()
  "顯示目前使用的方案和依情境分類的動作。"
  (insert (traceforge-settings--space 18 32))
  (traceforge-settings--button (concat "   " (traceforge-actions-current) "     ▾   ")
                               #'traceforge-settings--select-profile 'control)
  (insert "    ")
  (traceforge-settings--button "\ue713" #'traceforge-settings--manage
                               '(:family "Segoe Fluent Icons" :height 110))
  (insert "\n")
  (traceforge-settings--action-search)
  (let ((items (traceforge-actions-catalog)))
    (dolist (group '((editor . "Editor Actions") (global . "Main Menu")))
      (let ((matching (cl-loop for (id . context) in items
                               when (and (eq context (car group))
                                         (traceforge-settings--matches-action id))
                               collect id)))
        (when matching
          (insert (traceforge-settings--space 26 26) "▾    " (cdr group) "\n")
          (mapc #'traceforge-settings--row (sort matching #'string-lessp)))))))

(defun traceforge-settings--footer ()
  "顯示底部的套用與關閉操作。"
  (traceforge-settings--draw traceforge-settings--footer
    (insert (traceforge-settings--space 1 33)
            (propertize " " 'display '(space :align-to (- right 33))))
    (traceforge-settings--button "       OK       " #'traceforge-settings-ok
                                 '(:inherit highlight :box (:line-width -2)))
    (insert "   ")
    (traceforge-settings--button "    Cancel    " #'traceforge-settings-cancel 'control)
    (insert "   ")
    (traceforge-settings--button "    Apply    " #'traceforge-settings-apply 'control)))

(defun traceforge-settings--new-frame ()
  "在工作台中央建立不含工具列和分頁的設定視窗。"
  (let* ((parent (selected-frame))
         (edges (frame-edges parent 'outer-edges))
         (width (min (traceforge-settings--px 889) (- (display-pixel-width) 50)))
         (height (min (traceforge-settings--px 666) (- (display-pixel-height) 160)))
         (left (max 0 (+ (car edges) (/ (- (frame-pixel-width parent) width) 2))))
         (top (max 0 (+ (cadr edges) (/ (- (frame-pixel-height parent) height) 2)))))
    (let ((frame-resize-pixelwise t)
          (frame (make-frame `((title . "Settings") (name . "Settings")
                              (delete-before . ,parent)
                  (left . ,left) (top . ,top) (visibility . nil)
                  (menu-bar-lines . 0) (tool-bar-lines . 0) (tab-bar-lines . 0)
                  (vertical-scroll-bars . nil) (left-fringe . 0) (right-fringe . 0)
                  (width . (text-pixels . ,width)) (height . (text-pixels . ,height))))))
      (set-frame-size frame width height t)
      frame)))

(defun traceforge-settings-open ()
  "開啟唯一的 Settings 原生視窗，重複執行只移入焦點。"
  (interactive)
  (unless (frame-live-p traceforge-settings--frame)
    (setq traceforge-settings--origin (selected-window)
          traceforge-settings--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)
          traceforge-settings--baseline (traceforge-actions-snapshot)
          traceforge-settings--plugin-baseline (traceforge-plugins-snapshot)
          traceforge-settings--preferences (traceforge-settings--preference-bytes traceforge-settings--baseline traceforge-settings--plugin-baseline)
          traceforge-settings--frame (traceforge-settings--new-frame))
    (add-hook 'delete-frame-functions #'traceforge-settings--closing)
    (let (complete)
      (unwind-protect
          (progn
            (select-frame traceforge-settings--frame)
            (traceforge-settings--layout)
            (setq traceforge-settings--plugin-query ""
                  traceforge-settings--query "" traceforge-settings--action-query ""
                  traceforge-settings--shortcut nil)
            (traceforge-settings--render)
            (make-frame-visible traceforge-settings--frame)
            (setq complete t))
        (unless complete (traceforge-settings-cancel)))))
  (select-frame-set-input-focus traceforge-settings--frame)
  (select-window (frame-selected-window traceforge-settings--frame)))

(defun traceforge-settings--file ()
  "回傳專用初始化目錄中的個人設定檔路徑。"
  (expand-file-name "settings.json" user-emacs-directory))

(defun traceforge-settings--raw (path)
  "讀取 PATH 的原始位元組，尚未建立時回傳 nil。"
  (when (file-exists-p path)
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path)
      (buffer-string))))

(defun traceforge-settings--appearance (fields)
  "檢查 FIELDS 只含完整的四個外觀欄位。"
  (unless (and (hash-table-p fields) (= (hash-table-count fields) 4))
    (user-error "外觀欄位不完整"))
  (let ((font (gethash "font" fields)) (size (gethash "size" fields))
        (theme (gethash "theme" fields)) (scheme (gethash "scheme" fields)))
    (unless (and (stringp font) (integerp size) (stringp theme) (stringp scheme))
      (user-error "外觀欄位格式錯誤"))
    (list :theme theme :scheme scheme :font font :size size)))

(defun traceforge-settings--restore (raw)
  "從 RAW 還原外觀、鍵位與擴充偏好，整份成功才生效。"
  (let* ((data (json-parse-string raw))
         (version (and (hash-table-p data) (gethash "version" data)))
         (keys (traceforge-actions-snapshot))
         (plugins (traceforge-plugins-snapshot)))
    (unless (and (memq version '(1 2)) (= (hash-table-count data) (+ version 2)))
      (user-error "不支援的設定版本或欄位"))
    (let ((style (traceforge-settings--appearance (gethash "appearance" data)))
          (frame-inhibit-implied-resize t)
          complete)
      (unwind-protect
          (progn
            (traceforge-plugins-restore (if (= version 1) [] (gethash "plugins" data)))
            (traceforge-actions-restore (gethash "keymap" data))
            (traceforge-appearance-apply style)
            (setq complete t))
        (unless complete
          (traceforge-plugins-restore plugins)
          (traceforge-actions-restore keys))))))

(defun traceforge-settings-load ()
  "核心動作註冊後還原設定，失敗保留原狀並提示原因。"
  (when (frame-live-p traceforge-settings--frame) (user-error "請先關閉 Settings"))
  (condition-case failure
      (let ((raw (traceforge-settings--raw (traceforge-settings--file))))
        (when raw (traceforge-settings--restore raw))
        (setq traceforge-settings--last raw traceforge-settings--problem nil))
    (error (user-error "無法載入 settings.json。%s" (error-message-string failure)))))

(defun traceforge-settings--closing (frame)
  "關閉設定 FRAME 時復原未套用的變更，並清除專用緩衝區。"
  (when (eq frame traceforge-settings--frame)
    (traceforge-settings--dismiss)
    (let ((frame-inhibit-implied-resize t))
      (traceforge-appearance-cancel))
    (traceforge-actions-restore traceforge-settings--baseline)
    (traceforge-plugins-restore traceforge-settings--plugin-baseline)
    (remove-hook 'delete-frame-functions #'traceforge-settings--closing)
    (traceforge-settings--locations-reset)
    (setq traceforge-settings--frame nil traceforge-settings--details nil traceforge-settings--locations nil traceforge-settings--preferences nil)
    (when (window-live-p traceforge-settings--origin)
      (select-frame-set-input-focus (window-frame traceforge-settings--origin))
      (select-window traceforge-settings--origin))
    (dolist (buffer traceforge-settings--buffers)
      (when (buffer-live-p buffer) (kill-buffer buffer)))
    (setq traceforge-settings--buffers nil)))

(defun traceforge-settings-cancel ()
  "關閉設定並復原上次套用之後的變更。"
  (interactive)
  (when (frame-live-p traceforge-settings--frame)
    (delete-frame traceforge-settings--frame)))

(defun traceforge-settings-ok ()
  "成功套用後才關閉設定。"
  (interactive)
  (traceforge-settings-apply)
  (traceforge-settings-cancel))

(defun traceforge-settings--acquire (guard)
  "取得 GUARD 專用鎖。其他行程已取得鎖時不詢問或搶鎖。"
  (let ((lock (make-lock-file-name guard)))
    (condition-case failure
        (progn
          (when (stringp (file-locked-p guard)) (user-error "其他工作階段正在保存"))
          (cl-letf (((symbol-function 'ask-user-about-lock)
                     (lambda (&rest _) (user-error "其他工作階段正在保存"))))
            (lock-file guard))
          (unless (eq t (file-locked-p guard)) (user-error "無法確認鎖的持有者")))
      (error (user-error "無法取得設定鎖 %s。%s" lock (error-message-string failure))))))

(defun traceforge-settings--release (guard)
  "釋放 GUARD，解鎖錯誤只提示，避免已完成的寫入被視為失敗。"
  (let ((warning-suppress-types (cons '(unlock-file) warning-suppress-types)))
    (condition-case failure
        (unlock-file guard)
      (error (message "無法解除設定鎖 %s。%s"
                      (make-lock-file-name guard) (error-message-string failure))))))

(defun traceforge-settings--replace (temp path)
  "讓同一時間只有一個工作階段可以檢查並以 TEMP 取代 PATH。"
  (let ((guard (expand-file-name "settings.guard" user-emacs-directory))
        (create-lockfiles t) (lock-file-name-transforms nil))
    (traceforge-settings--acquire guard)
    (unwind-protect
        (let ((disk (traceforge-settings--raw path)))
          (when (and disk (not (equal traceforge-settings--last disk)))
            (traceforge-settings--backup path))
          (rename-file temp path t))
      (traceforge-settings--release guard))))

(defun traceforge-settings--save (path raw)
  "將 RAW 寫進和 PATH 同目錄的暫存檔，成功後再取代設定。"
  (let ((temp (make-temp-file (concat path ".") nil ".tmp"))
        (coding-system-for-write 'no-conversion)
        (write-region-inhibit-fsync nil))
    (unwind-protect
        (progn
          (write-region raw nil temp nil 'silent)
          (traceforge-settings--replace temp path)
          (setq temp nil))
      (when (and temp (file-exists-p temp)) (delete-file temp)))))

(defun traceforge-settings--preference-bytes (keys plugins)
  "將目前外觀、KEYS 和 PLUGINS 轉成與設定檔相同的格式。"
  (json-serialize (list :version 2 :appearance (traceforge-appearance-current)
                        :keymap keys :plugins plugins)))

(defun traceforge-settings--save-preferences ()
  "視本次信任操作與一般偏好變動決定是否寫設定檔。回傳是否已寫入。"
  (let* ((keys (traceforge-actions-snapshot))
         (plugins (traceforge-plugins-snapshot))
         (raw (traceforge-settings--preference-bytes keys plugins)))
    (unless (and traceforge-settings--sent (equal traceforge-settings--preferences raw))
      (traceforge-settings--save (traceforge-settings--file) raw)
      (traceforge-appearance-confirm)
      (traceforge-plugins-restore plugins)
      (setq traceforge-settings--plugin-baseline plugins traceforge-settings--baseline keys
            traceforge-settings--preferences raw traceforge-settings--last raw traceforge-settings--problem nil)
      t)))

(defun traceforge-settings--save-locations (saved)
  "核對並保存信任位置。SAVED 表示個人偏好已成功保存。"
  (condition-case failure
      (progn
        (traceforge-trust-replace traceforge-settings--records traceforge-settings--changes)
        (traceforge-settings--read-locations t))
    (error
     (setq traceforge-settings--issue
           (concat (if saved "設定已套用，信任未保存。" "信任未保存。")
                   (error-message-string failure)))))
  (when traceforge-settings--issue
    (traceforge-settings--page 'locations)
    (user-error "%s" traceforge-settings--issue))
  (when (eq traceforge-settings--page 'locations) (traceforge-settings--render)))

(defun traceforge-settings-apply ()
  "先套用個人偏好，再保存獨立的信任位置，失敗時保留未保存的草稿。"
  (interactive)
  (unless (frame-live-p traceforge-settings--frame) (user-error "請先開啟 Settings"))
  (when traceforge-settings--changes (setq traceforge-settings--sent t))
  (let ((saved (traceforge-settings--save-preferences)))
    (when traceforge-settings--changes (traceforge-settings--save-locations saved))))

(defun traceforge-settings--filter (scope query)
  "在 SCOPE 中篩選 QUERY，名稱和按鍵的反查互斥。"
  (pcase scope
    ('pages (setq traceforge-settings--query query))
    ('plugins (setq traceforge-settings--plugin-query query))
    ('actions (setq traceforge-settings--action-query query traceforge-settings--shortcut nil))
    ('shortcut (setq traceforge-settings--shortcut query traceforge-settings--action-query "")))
  (traceforge-settings--render))

(defun traceforge-settings--focus-search ()
  "將鍵盤焦點移至分類搜尋，Keymap 頁則聚焦動作搜尋。"
  (interactive)
  (select-window (if (memq traceforge-settings--page '(keymap plugins))
                     traceforge-settings--pane traceforge-settings--nav)))

(defun traceforge-settings--input (text)
  "將 TEXT 附加到目前的搜尋欄。nil 表示退格。"
  (let* ((scope (if (eq (selected-window) traceforge-settings--nav) 'pages
                  (pcase traceforge-settings--page ('keymap 'actions) ('plugins 'plugins) (_ 'pages))))
         (value (pcase scope ('actions traceforge-settings--action-query)
                       ('plugins traceforge-settings--plugin-query) (_ traceforge-settings--query)))
         (new (if text (concat value text) (substring value 0 (max 0 (1- (length value)))))))
    (when (eq scope 'pages) (select-window traceforge-settings--nav))
    (traceforge-settings--filter scope new)))

(defun traceforge-settings--type ()
  "輸入一個搜尋字元。"
  (interactive)
  (traceforge-settings--input (char-to-string last-command-event)))

(defun traceforge-settings--backspace ()
  "清除按鍵反查或刪除上一個搜尋字元。"
  (interactive)
  (traceforge-settings--input nil))

(defun traceforge-settings--paste ()
  "從 Windows 剪貼簿貼上純文字搜尋內容。"
  (interactive)
  (when-let* ((text (gui-get-selection 'CLIPBOARD 'STRING)))
    (traceforge-settings--input (string-trim (substring-no-properties text)))))

(defun traceforge-settings--prompt-key (kind)
  "擷取 KIND 所需的鍵盤或滑鼠事件，結束後回到鍵位頁。"
  (let ((choice (if (eq kind 'mouse) 'mouse
                  (traceforge-settings--menu
                   (if (eq kind 'find) "Find Shortcut" "Keyboard Shortcut")
                   '(("Shortcut" . single) ("Second stroke" . second)
                     ("Mouse shortcut" . mouse))))))
    (when choice
      (unwind-protect
          (progn
            (traceforge-settings--draw traceforge-settings--pane
              (insert (traceforge-settings--space 28 60)
                      (pcase choice
                        ('second "Press two successive shortcuts")
                        ('mouse "Click here with any modifier keys")
                        (_ "Press a shortcut"))
                      "\n\n       Escape to cancel"))
            (redisplay t)
            (traceforge-settings--capture (eq choice 'second)))
        (traceforge-settings--render)))))

(defun traceforge-settings--find-key ()
  "依使用者輸入的快捷鍵反查動作。"
  (when-let* ((key (traceforge-settings--prompt-key 'find)))
    (traceforge-actions-find key)
    (traceforge-settings--filter 'shortcut key)))

(defun traceforge-settings--matches (query text)
  "使用 Emacs 內建字串比對查詢 QUERY 是否出現在 TEXT。"
  (let ((case-fold-search t))
    (string-match-p (regexp-quote query) text)))

(defun traceforge-settings--filtered-pages ()
  "依類別名稱與選項篩選設定頁。"
  (seq-filter (lambda (entry)
                (traceforge-settings--matches traceforge-settings--query
                                              (string-join (delq nil (copy-sequence (cdr entry))) " ")))
              traceforge-settings--pages))

(defun traceforge-settings--personal-p ()
  "目前方案是否可直接編輯。"
  (let ((state (traceforge-actions-snapshot)))
    (seq-some (lambda (profile) (equal (aref profile 0) (aref state 0))) (aref state 1))))

(defun traceforge-settings--duplicate ()
  "輸入一個新名稱並以目前的鍵位建立方案。"
  (traceforge-actions-copy (read-string "New keymap name  " (concat (traceforge-actions-current) " copy"))))

(defun traceforge-settings--edit (id op key)
  "對 ID 執行 OP 所指定的鍵位變更，重設時 KEY 為 nil。"
  (let ((before (traceforge-actions-snapshot))
        (keys (traceforge-actions-keys id))
        complete)
    (unwind-protect
        (progn
          (unless (traceforge-settings--personal-p) (traceforge-settings--duplicate))
          (pcase op
            ('add (traceforge-actions-bind id (append keys (list key))))
            ('remove (traceforge-actions-bind id (remove key keys)))
            ('reset (traceforge-actions-reset id)))
          (setq complete t))
      (unless complete (traceforge-actions-restore before))))
  (traceforge-settings--render))

(defun traceforge-settings--read-key ()
  "等待一次按鍵或滑鼠放開，忽略滑鼠按下與切換視窗事件。"
  (let ((event (read-event "Press a shortcut")))
    (while (or (eq (car-safe event) 'switch-frame)
               (memq 'down (event-modifiers event)))
      (setq event (read-event)))
    (unless (memq event '(escape 27))
      (key-description (vector (if (consp event) (car event) event))))))

(defun traceforge-settings--capture (two)
  "擷取快捷鍵，TWO 為真時再讀第二次按鍵。"
  (when-let* ((first (traceforge-settings--read-key)))
    (if two
        (when-let* ((second (traceforge-settings--read-key))) (concat first " " second))
      first)))

(defun traceforge-settings--backup (path)
  "取代 PATH 前建立可獨立復原的逐位元組備份。"
  (let ((copy (make-temp-file (concat path ".") nil ".bak"))
        complete)
    (unwind-protect
        (progn
          (copy-file path copy t)
          (setq complete t))
      (unless complete (delete-file copy)))))

(provide 'traceforge-settings)
;;; traceforge-settings.el ends here
