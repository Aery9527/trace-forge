;;; traceforge-find-in-path.el --- 跨檔搜尋 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-text-search)
(require 'traceforge-popup)

(defvar traceforge-find-in-path--frame nil "目前的搜尋子視窗。")
(defvar traceforge-find-in-path--buffers nil "各欄位與顯示區的緩衝區。")
(defvar traceforge-find-in-path--timer nil "等待查詢的計時器。")
(defvar traceforge-find-in-path--job nil "執行中的文字查詢。")
(defvar traceforge-find-in-path--preview-timer nil "等待更新預覽的計時器。")

(defvar traceforge-find-in-path-mode)
(defconst traceforge-find-in-path--id "FindInPath" "跨檔搜尋的動作識別碼。")
(defvar traceforge-find-in-path--installed nil "本模組是否已登記動作。")
(defvar traceforge-find-in-path--memory nil "工作階段內上次使用的條件。")
(defvar-local traceforge-find-in-path--guards nil "目前窗格專用的快捷鍵表。")
(defvar traceforge-find-in-path--history nil "最近關閉時的完整查詢，由新到舊排列。")
(defvar traceforge-find-in-path--history-index nil "歷史清單選取索引，未顯示時為 nil。")
(defconst traceforge-find-in-path--history-limit 30 "本工作階段最多保留的查詢數量。")
(defvar traceforge-find-in-path--options nil "本次啟用的選項。")
(defconst traceforge-find-in-path--max-bytes (* 4 1024 1024) "允許完整預覽的檔案大小。")
;; UTF-16 每個碼元佔兩個位元組，核對區塊須為至少四個位元組的偶數。
(defvar traceforge-find-in-path--chunk-bytes (* 4 1024 1024) "開檔前每批讀取的位元組數。")
(defvar traceforge-find-in-path--active nil "上次顯示焦點框的欄位。")
(defvar traceforge-find-in-path--width nil "子視窗內容區的實體寬度。")
(defvar traceforge-find-in-path--height nil "子視窗內容區的實體高度。")
(defvar traceforge-find-in-path--rows nil "這次查詢的結果列。")
(defvar traceforge-find-in-path--clicked nil "連續點擊中第一擊命中的結果列，供第二擊核對。")
(defvar traceforge-find-in-path--index 0 "選取列的索引，從零起算。")
(defvar traceforge-find-in-path--summary nil "標題列中的命中與檔案數。")
(defvar traceforge-find-in-path--message nil "清單空白時應顯示的訊息。")
(defvar traceforge-find-in-path--cache nil "預覽檔案的路徑、大小及最後修改時間。")
(defvar traceforge-find-in-path--notice nil "搜尋結果附帶的常駐提示。")
(defvar traceforge-find-in-path--ready nil "全部欄位是否已建立並可使用。")
(defconst traceforge-find-in-path--accent "#3576ec" "焦點框使用的藍色。")
(defconst traceforge-find-in-path--fields '(mask query directory) "欄位巡覽順序。")

(defun traceforge-find-in-path--buffer (role)
  "取得 ROLE 對應的緩衝區。"
  (alist-get role traceforge-find-in-path--buffers))

(defun traceforge-find-in-path--window (role)
  "取得子視窗內顯示 ROLE 的窗格。"
  (get-buffer-window (traceforge-find-in-path--buffer role) traceforge-find-in-path--frame))

(defun traceforge-find-in-path--text (role)
  "取得 ROLE 的純文字。"
  (with-current-buffer (traceforge-find-in-path--buffer role)
    (buffer-substring-no-properties (point-min) (point-max))))

(defun traceforge-find-in-path--enabled (role)
  "判斷 ROLE 是否為啟用中的欄位或選項。"
  (or (eq role 'query) (memq role traceforge-find-in-path--options)))

(defun traceforge-find-in-path--set (role text)
  "將顯示區 ROLE 內容換成 TEXT。"
  (with-current-buffer (traceforge-find-in-path--buffer role)
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert text)
      (goto-char (point-min)))))

(defun traceforge-find-in-path--space (width height)
  "在控制列插入具有 WIDTH 和 HEIGHT 邏輯像素的空白。"
  (propertize " " 'display
              `(space :width (,(traceforge-popup-px width))
                      :height (,(traceforge-popup-px height)) :ascent 68)))

(defun traceforge-find-in-path--align (inset)
  "從右側預留 INSET 邏輯像素。"
  (propertize " " 'display `(space :align-to (- right (,(traceforge-popup-px inset))))))

(defun traceforge-find-in-path--focus (role &optional all)
  "聚焦 ROLE 欄位，ALL 指定全選。"
  (select-window (traceforge-find-in-path--window role))
  (traceforge-find-in-path--focus-style)
  (when (and all (> (buffer-size) 0))
    (goto-char (point-max))
    (push-mark (point-min) t t)
    (setq deactivate-mark nil)))

(defun traceforge-find-in-path--cycle (back)
  "輪流切換啟用中的欄位，BACK 指定反向。"
  (traceforge-find-in-path--history-hide)
  (let* ((fields (seq-filter #'traceforge-find-in-path--enabled traceforge-find-in-path--fields))
         (order (if back (reverse fields) fields))
         (here (car (rassq (window-buffer) traceforge-find-in-path--buffers))))
    (traceforge-find-in-path--focus (or (cadr (memq here order)) (car order)) t)))

(defconst traceforge-find-in-path--filters
  '((case "M-c" "Match case" "Alt+C") (word "M-w" "Words" "Alt+W")
    (regexp "M-x" "Regex" "Alt+X") (mask "M-k" "File mask" "Alt+K"))
  "搜尋選項、視窗內按鍵、名稱與顯示用按鍵。")

(defun traceforge-find-in-path--controls (editable)
  "建立欄位與清單的按鍵，EDITABLE 指定是否允許基本編輯。"
  (let* ((actions (list (cons traceforge-find-in-path--id #'traceforge-find-in-path-open)))
         (guard (traceforge-popup-guards actions editable))
         (keys (define-keymap
                 "<escape>" #'traceforge-find-in-path--escape
                 "M-<f4>" #'traceforge-find-in-path-close
                 "<return>" #'traceforge-find-in-path--confirm
                 "<down>" (lambda () (interactive) (traceforge-find-in-path--move 1))
                 "<up>" (lambda () (interactive) (traceforge-find-in-path--move -1))
                 "<tab>" (lambda () (interactive) (traceforge-find-in-path--cycle nil))
                 "<backtab>" (lambda () (interactive) (traceforge-find-in-path--cycle t))
                 "S-<tab>" (lambda () (interactive) (traceforge-find-in-path--cycle t)))))
    (when editable
      (set-keymap-parent keys (traceforge-editing-single-line-map))
      (when (eq (current-buffer) (traceforge-find-in-path--buffer 'query))
        (keymap-set keys "M-<down>" #'traceforge-find-in-path--history-show))
      (keymap-set keys "M-S-<backspace>" #'traceforge-find-in-path--reset)
      (dolist (entry traceforge-find-in-path--filters)
        (let ((name (car entry)))
          (keymap-set keys (cadr entry) (lambda () (interactive) (traceforge-find-in-path--toggle name t))))))
    (list (cons t keys) (cons t guard))))

(defun traceforge-find-in-path--preview-style ()
  "採主視窗的編輯器背景，標頭沿用介面主題。"
  (let ((home (frame-parent traceforge-find-in-path--frame)))
    (face-remap-add-relative 'default
                             (list :background (face-background 'default home)
                                   :foreground (face-foreground 'default home)))
    (face-remap-add-relative 'header-line '(:family "Segoe UI" :height 98) 'mode-line)))

(defun traceforge-find-in-path--init-buffer (role)
  "設定 ROLE 的編輯模式與配色。"
  (let ((field (memq role traceforge-find-in-path--fields)))
    (if field
        (progn (text-mode) (buffer-enable-undo))
      (special-mode)
      (use-local-map (copy-keymap (current-local-map)))
      (local-set-key [down-mouse-1] #'ignore)
      (local-set-key [mouse-1] #'ignore))
    (when (eq role 'history)
      (local-set-key [mouse-1] #'traceforge-find-in-path--history-mouse))
    (when (eq role 'results)
      (local-set-key [mouse-1] #'traceforge-find-in-path--single)
      (local-set-key [double-mouse-1] #'traceforge-find-in-path--double))
    (setq-local mode-line-format nil header-line-format nil truncate-lines t
                hscroll-step 1 hscroll-margin 2
                cursor-type (when field '(bar . 2)) default-directory (traceforge-workbench-root)
                traceforge-find-in-path--guards (traceforge-find-in-path--controls (and field t)))
    (let ((table (make-display-table)))
      (set-display-table-slot table 'truncation ?\s)
      (setq-local buffer-display-table table))
    (if (eq role 'preview)
        (traceforge-find-in-path--preview-style)
      (face-remap-add-relative 'default '(:family "Segoe UI" :height 98 :box nil) 'mode-line))))

(defun traceforge-find-in-path--make-buffers ()
  "先記錄每個緩衝區，讓任何初始化中斷都能完整回收。"
  (dolist (role '(query mask directory header extra search switches scopes folders results history preview footer))
    (let ((buffer (generate-new-buffer (format " *Find in Files %s*" role))))
      (push (cons role buffer) traceforge-find-in-path--buffers)
      (with-current-buffer buffer (traceforge-find-in-path--init-buffer role)))))

(defun traceforge-find-in-path--seed ()
  "僅在編輯器聚焦時擷取單行選取，保留空格。"
  (when (and (eq (selected-window) (traceforge-workbench-editor-window)) (use-region-p))
    (let ((text (buffer-substring-no-properties (region-beginning) (region-end))))
      (unless (string-match-p "[\r\n\0]" text) text))))

(defun traceforge-find-in-path--fill (role text)
  "設定 ROLE 的初始 TEXT，不加入復原紀錄。"
  (with-current-buffer (traceforge-find-in-path--buffer role)
    (insert text)
    (setq buffer-undo-list nil)))

(defun traceforge-find-in-path--restore (selection directory)
  "按 SELECTION 和 DIRECTORY 優先順序恢復條件。"
  (setq traceforge-find-in-path--options (copy-sequence (plist-get traceforge-find-in-path--memory :options)))
  (when directory (cl-pushnew 'directory traceforge-find-in-path--options))
  (traceforge-find-in-path--fill 'query (or selection (plist-get traceforge-find-in-path--memory :query) ""))
  (traceforge-find-in-path--fill 'mask (or (plist-get traceforge-find-in-path--memory :mask) "*.java"))
  (traceforge-find-in-path--fill 'directory (or directory (plist-get traceforge-find-in-path--memory :directory)
                                                (traceforge-workbench-root))))

(defun traceforge-find-in-path--remember ()
  "保存本次的查詢條件。"
  (let ((query (traceforge-find-in-path--text 'query)))
    (setq traceforge-find-in-path--history
          (seq-take (cons query (delete query traceforge-find-in-path--history)) traceforge-find-in-path--history-limit)
          traceforge-find-in-path--memory
          (list :options traceforge-find-in-path--options :query query
                :mask (traceforge-find-in-path--text 'mask) :directory (traceforge-find-in-path--text 'directory)))))

(defun traceforge-find-in-path--pane (window role)
  "在 WINDOW 顯示 ROLE 的內容。"
  (set-window-buffer window (traceforge-find-in-path--buffer role))
  window)

(defun traceforge-find-in-path--split (window role layout)
  "從 WINDOW 依 LAYOUT 的方向與邏輯尺寸切出 ROLE。"
  (traceforge-find-in-path--pane (split-window window (- (traceforge-popup-px (cdr layout))) (car layout) t) role))

(defun traceforge-find-in-path--layout ()
  "依主視窗空間排列輸入列、清單及預覽。"
  (let* ((window-min-height 1) (window-min-width 2) (window-resize-pixelwise t)
         (size (traceforge-popup-size traceforge-find-in-path--frame '(635 . 578)))
         (view (frame-selected-window traceforge-find-in-path--frame)))
    (setq traceforge-find-in-path--width (car size) traceforge-find-in-path--height (cdr size))
    (when (or (< traceforge-find-in-path--width (traceforge-popup-px 480))
              (< traceforge-find-in-path--height (traceforge-popup-px 205)))
      (user-error "請放大主視窗以使用 Find in Files"))
    (delete-other-windows view)
    (traceforge-find-in-path--pane view 'results)
    (let ((header (traceforge-find-in-path--split view 'header '(above . 42)))
          (query (traceforge-find-in-path--split view 'query '(above . 42)))
          (scope (traceforge-find-in-path--split view 'directory '(above . 42))))
      (traceforge-find-in-path--split view 'footer '(below . 44))
      (traceforge-find-in-path--split header 'extra '(right . 66))
      (traceforge-find-in-path--split header 'mask '(right . 109))
      (traceforge-find-in-path--split query 'switches '(right . 158))
      (traceforge-find-in-path--split query 'search '(left . 40))
      (traceforge-find-in-path--split scope 'scopes '(left . 294))
      (traceforge-find-in-path--split scope 'folders '(right . 66)))
    (traceforge-find-in-path--sync-preview)))

(defun traceforge-find-in-path--sync-preview ()
  "有命中且高度足夠時分出預覽，沒有結果時將空間還給清單。"
  (let ((preview (traceforge-find-in-path--window 'preview))
        (view (traceforge-find-in-path--window (if traceforge-find-in-path--history-index 'history 'results)))
        (window-min-height 1) (window-resize-pixelwise t))
    (cond
     ((or (not traceforge-find-in-path--rows) (< traceforge-find-in-path--height (traceforge-popup-px 306)))
      (when preview (delete-window preview)))
     ((not preview)
      (let ((rows (min (traceforge-popup-px 140) (/ (window-pixel-height view) 2))))
        (traceforge-find-in-path--pane (split-window view rows 'below t) 'preview))))))

(defun traceforge-find-in-path--resize ()
  "主視窗改變尺寸時重排，若無法配置則收回彈窗。"
  (let* ((active (frame-selected-window traceforge-find-in-path--frame))
         (role (car (rassq (window-buffer active) traceforge-find-in-path--buffers))))
    (condition-case err
        (with-selected-frame traceforge-find-in-path--frame
          (setq traceforge-find-in-path--history-index nil)
          (traceforge-find-in-path--layout)
          (traceforge-find-in-path--draw)
          (traceforge-find-in-path--focus (if (traceforge-find-in-path--enabled role) role 'query)))
      (error
       (traceforge-find-in-path-close)
       (message "%s" (error-message-string err))))))

(defun traceforge-find-in-path--cleanup ()
  "保留完整建立的條件並釋放彈窗內容。"
  (traceforge-find-in-path--cancel)
  (setq traceforge-find-in-path--frame nil traceforge-find-in-path--message nil traceforge-find-in-path--cache nil
        traceforge-find-in-path--clicked nil)
  (when traceforge-find-in-path--ready (traceforge-find-in-path--remember))
  (setq traceforge-find-in-path--ready nil traceforge-find-in-path--active nil traceforge-find-in-path--history-index nil)
  (dolist (item traceforge-find-in-path--buffers)
    (when (buffer-live-p (cdr item)) (kill-buffer (cdr item))))
  (setq traceforge-find-in-path--buffers nil traceforge-find-in-path--options nil
        traceforge-find-in-path--rows nil traceforge-find-in-path--index 0
        traceforge-find-in-path--summary nil traceforge-find-in-path--notice nil))

(defun traceforge-find-in-path--show (selection directory)
  "以 SELECTION 及 DIRECTORY 初始化欄位與視窗。"
  (setq traceforge-find-in-path--frame
        (traceforge-popup-create "Find in Files" #'traceforge-find-in-path--cleanup #'traceforge-find-in-path--resize))
  (traceforge-find-in-path--make-buffers)
  (traceforge-find-in-path--restore selection directory)
  (select-frame traceforge-find-in-path--frame)
  (traceforge-find-in-path--layout)
  (traceforge-find-in-path--toolbar)
  (traceforge-find-in-path--footer)
  (mapc #'traceforge-find-in-path--field-state traceforge-find-in-path--fields)
  (dolist (role traceforge-find-in-path--fields)
    (with-current-buffer (traceforge-find-in-path--buffer role)
      (add-hook 'post-command-hook #'traceforge-find-in-path--focus-style nil t)
      (add-hook 'after-change-functions #'traceforge-find-in-path--changed nil t)))
  (traceforge-find-in-path--changed)
  (traceforge-find-in-path--focus 'query t)
  (traceforge-popup-show traceforge-find-in-path--frame)
  (setq traceforge-find-in-path--ready t))

(defconst traceforge-find-in-path--disabled '(module scope newline filter pin new-tab find-window)
  "目前僅說明用途的控制項。")

(defun traceforge-find-in-path--button (name label &optional chosen)
  "為 NAME 產生顯示 LABEL 的按鈕，CHOSEN 標示目前狀態。"
  (let ((disabled (memq name traceforge-find-in-path--disabled)))
    (propertize label 'traceforge-control name
                'face (cond (disabled 'shadow) (chosen 'highlight) (t 'default))
                'mouse-face (unless disabled 'highlight)
                'help-echo (if disabled "尚未支援" (capitalize (symbol-name name)))
                'pointer (unless disabled 'hand)
                'keymap (define-keymap "<down-mouse-1>" #'ignore
                          "<mouse-1>" (lambda () (interactive) (traceforge-find-in-path--click name))))))

(defun traceforge-find-in-path--icon (name glyph &optional chosen)
  "以圖示 GLYPH 顯示 NAME，CHOSEN 表示作用中。"
  (let ((button (traceforge-find-in-path--button name (concat "  " glyph " ") chosen)))
    (add-face-text-property 2 3 '(:family "Segoe Fluent Icons" :height 98) nil button)
    button))

(defun traceforge-find-in-path--header ()
  "顯示標題、查詢統計與遮罩開關。"
  (let ((label (propertize "Find in Files" 'face '(:weight bold)))
        (count (propertize (or traceforge-find-in-path--summary "") 'face 'shadow)))
    (traceforge-find-in-path--set
     'header
     (concat (traceforge-find-in-path--space 19 38) label "   " count (traceforge-find-in-path--align 103)
             (traceforge-find-in-path--button 'mask
                                              (if (traceforge-find-in-path--enabled 'mask) "☑  File mask:" "☐  File mask:"))))))

(defun traceforge-find-in-path--footer (&optional hint)
  "顯示 HINT 及查詢附帶的提示，保留工具窗入口。"
  (let* ((messages (delq nil (list hint traceforge-find-in-path--notice)))
         (notice (replace-regexp-in-string "[\n\r]+" " " (string-join messages "   "))))
    (traceforge-find-in-path--set
     'footer
     (concat (when messages
               (propertize (concat "   " notice "\n") 'face '(warning (:height 88))
                           'help-echo notice))
             (traceforge-find-in-path--space 18 (if messages 20 39))
             (traceforge-find-in-path--button 'new-tab "☐  Open results in new tab")
             (traceforge-find-in-path--align 217)
             (traceforge-find-in-path--button 'find-window "Ctrl+Enter     Open in Find Window")))))

(defun traceforge-find-in-path--toolbar ()
  "顯示查詢選項和搜尋範圍。"
  (traceforge-find-in-path--header)
  (traceforge-find-in-path--set
   'extra
   (concat (traceforge-find-in-path--space 1 38)
           (traceforge-find-in-path--icon 'filter "")
           (traceforge-find-in-path--icon 'pin "")))
  (traceforge-find-in-path--set
   'search
   (concat (traceforge-find-in-path--inset 5) (traceforge-find-in-path--space 7 29)
           (traceforge-find-in-path--icon 'history "")))
  (traceforge-find-in-path--set
   'switches
   (concat (traceforge-find-in-path--inset 5) (traceforge-find-in-path--space 1 29)
           (traceforge-find-in-path--icon 'clear "")
           (traceforge-find-in-path--icon 'newline "")
           (traceforge-find-in-path--button 'case "  Cc  " (traceforge-find-in-path--enabled 'case))
           (traceforge-find-in-path--button 'word "  W  " (traceforge-find-in-path--enabled 'word))
           (traceforge-find-in-path--button 'regexp "  .*  " (traceforge-find-in-path--enabled 'regexp))))
  (let ((directory (traceforge-find-in-path--enabled 'directory)))
    (traceforge-find-in-path--set
     'scopes
     (concat (traceforge-find-in-path--inset 6) (traceforge-find-in-path--space 11 27)
             (traceforge-find-in-path--button 'project "  In Project  " (not directory))
             (traceforge-find-in-path--button 'module "  Module  ")
             (traceforge-find-in-path--button 'directory "  Directory  " directory)
             (traceforge-find-in-path--button 'scope "  Scope  ")))
    (traceforge-find-in-path--set
     'folders
     (if directory
         (concat (traceforge-find-in-path--inset 6) (traceforge-find-in-path--space 1 27)
                 (traceforge-find-in-path--button 'browse " … ")
                 (traceforge-find-in-path--icon 'recursive ""
                                                (not (traceforge-find-in-path--enabled 'top-only))))
       ""))))

(defvar-local traceforge-find-in-path--border nil "輸入欄的文字樣式與兩端空白。")

(defun traceforge-find-in-path--border-face (role)
  "依目前焦點決定 ROLE 的欄框顏色。"
  (let ((active (eq role traceforge-find-in-path--active)))
    (list :box (list :line-width (- (traceforge-popup-px (if active 2 1)))
                     :color (if active traceforge-find-in-path--accent (face-foreground 'mode-line-inactive))))))

(defun traceforge-find-in-path--inset (height)
  "控制列與上緣間保留 HEIGHT 邏輯像素。"
  (propertize " \n" 'face (list :height (* 6 height)) 'line-height t))

(defun traceforge-find-in-path--field-state (role)
  "更新 ROLE 的可編輯狀態及欄框。"
  (let ((active (traceforge-find-in-path--enabled role)) (face (traceforge-find-in-path--border-face role)))
    (with-current-buffer (traceforge-find-in-path--buffer role)
      (setq buffer-read-only (not active))
      (setq-local cursor-type (when active '(bar . 2)) cursor-in-non-selected-windows nil)
      (when traceforge-find-in-path--border (delete-overlay traceforge-find-in-path--border))
      (setq traceforge-find-in-path--border (make-overlay (point-min) (point-max) nil nil t))
      (if (and (eq role 'directory) (not active))
          (overlay-put traceforge-find-in-path--border 'invisible t)
        (traceforge-find-in-path--decorate role (if active face (list face 'shadow)))))))

(defun traceforge-find-in-path--decorate (role face)
  "以 FACE 在 ROLE 兩端補齊等高欄框，游標留在欄內。"
  (let* ((query (eq role 'query))
         (start (traceforge-find-in-path--space 6 (if query 31 27)))
         (end (concat " " (traceforge-find-in-path--align 15) " ")))
    (put-text-property 0 1 'cursor t end)
    (add-face-text-property 0 (length start) face nil start)
    (add-face-text-property 0 (length end) face nil end)
    (overlay-put traceforge-find-in-path--border 'face face)
    (overlay-put traceforge-find-in-path--border 'before-string
                 (concat (traceforge-find-in-path--inset (if query 4 6)) start))
    (overlay-put traceforge-find-in-path--border 'after-string end)))

(defun traceforge-find-in-path--focus-style ()
  "以實際鍵盤焦點顯示作用中的欄框。"
  (let ((role (car (rassq (window-buffer) traceforge-find-in-path--buffers))))
    (when (and traceforge-find-in-path--frame (memq role traceforge-find-in-path--fields)
               (not (eq role traceforge-find-in-path--active)))
      (unless (eq role 'query) (traceforge-find-in-path--history-hide))
      (setq traceforge-find-in-path--active role)
      (mapc #'traceforge-find-in-path--field-state traceforge-find-in-path--fields))))

(defun traceforge-find-in-path--browse ()
  "選擇目錄，取消時保留既有輸入並還原鍵盤焦點。"
  (let* ((path (traceforge-find-in-path--text 'directory))
         (start (if (and (file-name-absolute-p path) (not (file-remote-p path)) (file-directory-p path))
                    path (traceforge-workbench-root)))
         (picked (condition-case nil (x-file-dialog "Choose Directory" start nil t t)
                   (quit nil))))
    (select-frame-set-input-focus traceforge-find-in-path--frame)
    (traceforge-find-in-path--focus 'directory)
    (when picked (erase-buffer) (insert (file-name-as-directory picked)))))

(defconst traceforge-find-in-path--limit 100 "按命中而非行數計算的顯示上限。")
(defvar traceforge-find-in-path--ticket nil "最近一次查詢的識別物件。")
(defconst traceforge-find-in-path--hint "Type search query to find in files" "查詢欄空白時的提示。")

(defun traceforge-find-in-path--request ()
  "將啟用的搜尋選項轉換成一份獨立的請求。"
  (let ((folder (traceforge-find-in-path--enabled 'directory)))
    (make-traceforge-text-request
     :directory (if folder (traceforge-find-in-path--text 'directory) (traceforge-workbench-root))
     :query (traceforge-find-in-path--text 'query) :limit traceforge-find-in-path--limit
     :case-sensitive (and (traceforge-find-in-path--enabled 'case) t)
     :word (and (traceforge-find-in-path--enabled 'word) t)
     :regexp (and (traceforge-find-in-path--enabled 'regexp) t)
     :mask (and (traceforge-find-in-path--enabled 'mask) (traceforge-find-in-path--text 'mask))
     :top-only (and folder (traceforge-find-in-path--enabled 'top-only) t))))

(defun traceforge-find-in-path--cancel-preview ()
  "取消尚未執行的預覽。"
  (when traceforge-find-in-path--preview-timer (cancel-timer traceforge-find-in-path--preview-timer))
  (setq traceforge-find-in-path--preview-timer nil))

(defun traceforge-find-in-path--cancel ()
  "先使回呼失效，再中止搜尋和待處理的預覽。"
  (setq traceforge-find-in-path--ticket nil)
  (when traceforge-find-in-path--timer (cancel-timer traceforge-find-in-path--timer))
  (when traceforge-find-in-path--job (traceforge-text-search-cancel traceforge-find-in-path--job))
  (setq traceforge-find-in-path--timer nil traceforge-find-in-path--job nil)
  (traceforge-find-in-path--cancel-preview))

(defun traceforge-find-in-path--counts (result)
  "依 RESULT 計算標題要顯示的命中及檔案數。"
  (let* ((files (seq-uniq (mapcar #'traceforge-text-row-file traceforge-find-in-path--rows)))
         (count (plist-get result :count))
         (mark (if (plist-get result :truncated) "+" "")))
    (format "%d%s %s in %d%s %s" count mark (if (= count 1) "match" "matches")
            (length files) mark (if (cdr files) "files" "file"))))

(defun traceforge-find-in-path--problem (result)
  "將 RESULT 的失敗原因轉成可閱讀的提示。"
  (when-let* ((problem (plist-get result :problem)))
    (let ((text (plist-get result :message)))
      (cond
       ((and text (not (string-blank-p text))) (string-trim text))
       ((eq problem 'invalid-output) "搜尋輸出無法辨識")
       (t "文字搜尋失敗")))))

(defun traceforge-find-in-path--dirty ()
  "計算目前目錄深度範圍內未儲存的檔案分頁。"
  (let* ((request (traceforge-find-in-path--request))
         (path (traceforge-text-request-directory request))
         (top (traceforge-text-request-top-only request))
         (local (subst-char-in-string ?\\ ?/ path))
         (base (downcase (file-name-as-directory
                          (if (and (file-name-absolute-p local) (not (file-remote-p local)))
                              (expand-file-name local) local)))))
    (cl-loop for tab in (traceforge-workbench-tabs)
             for file = (buffer-local-value 'buffer-file-name tab)
             count (and file (buffer-modified-p tab)
                        (if top (equal base (downcase (file-name-directory file)))
                          (string-prefix-p base file t))))))

(defun traceforge-find-in-path--notes (result)
  "列出 RESULT 的略過及不完整診斷。"
  (let ((dirty (traceforge-find-in-path--dirty))
        (skipped (or (plist-get result :skipped) 0))
        (problem (traceforge-find-in-path--problem result)))
    (delq nil (list (and traceforge-find-in-path--rows problem (concat "結果不完整，" problem))
                    (when (> skipped 0) (format "略過 %d 行" skipped))
                    (when (> dirty 0) (format "%d 個未儲存檔案，結果以磁碟內容為準" dirty))))))

(defvar-local traceforge-find-in-path--marked nil "預覽先前套用臨時配色的範圍。")
(defconst traceforge-find-in-path--line-limit 16384 "預覽中單行最多顯示的字元數。")
(defconst traceforge-find-in-path--match-face '(:background "#f7d46b" :foreground "#191b1c")
  "命中時使用的底色和文字顏色。")

(defun traceforge-find-in-path--mark (row start end)
  "在目前緩衝區 START 至 END 的原文中標示 ROW 的命中。"
  (put-text-property start end 'face 'hl-line)
  (cl-loop for (left . right) in (traceforge-text-row-ranges row)
           for from = (+ start left) for to = (+ start right)
           when (< from to) do (put-text-property from to 'face traceforge-find-in-path--match-face)))

(defun traceforge-find-in-path--excerpt (row width)
  "取得以 ROW 首筆命中為中心、最多約 WIDTH 欄的文字片段。"
  (let* ((text (traceforge-text-row-text row)) (at (caar (traceforge-text-row-ranges row)))
         (left (max 0 (min (- (length text) width) (- at (/ width 3)))))
         (right (min (length text) (+ left width)))
         (part (subst-char-in-string ?\t ?\s (substring text left right)))
         (shown (truncate-string-to-width part width nil nil "…")))
    (cl-loop for (from . to) in (traceforge-text-row-ranges row)
             for begin = (max 0 (- from left))
             for end = (min (length shown) (- to left))
             when (< begin end) do (put-text-property begin end 'face traceforge-find-in-path--match-face shown))
    (concat (when (> left 0) "…") shown (when (< right (length text)) "…"))))

(defun traceforge-find-in-path--summary-view (reason row)
  "只顯示 REASON 與 ROW 中的命中摘要。"
  (setq traceforge-find-in-path--cache nil)
  (traceforge-find-in-path--set 'preview (concat "  " reason "\n\n  " (traceforge-find-in-path--excerpt row 100))))

(defun traceforge-find-in-path--long-p ()
  "檢查預覽中是否包含超長行。"
  (goto-char (point-min))
  (while (and (not (eobp)) (<= (- (line-end-position) (point)) traceforge-find-in-path--line-limit))
    (forward-line 1))
  (not (eobp)))

(defun traceforge-find-in-path--load (file)
  "只以原始位元組讀取 FILE，限制讀取量，不載入檔案模式及區域變數。"
  (let ((bytes (with-temp-buffer
                 (set-buffer-multibyte nil)
                 (insert-file-contents-literally file nil 0 (1+ traceforge-find-in-path--max-bytes))
                 (buffer-string))))
    (when (> (length bytes) traceforge-find-in-path--max-bytes) (user-error "檔案已變更，超過 4 MiB"))
    (traceforge-find-in-path--set 'preview (string-replace "\r\n" "\n" (traceforge-find-in-path--decode bytes)))))

(defun traceforge-find-in-path--reveal (row window)
  "在 WINDOW 置中 ROW 所在行，顯示目前命中。"
  (let* ((pos (traceforge-find-in-path--target row)) (inhibit-read-only t))
    (when traceforge-find-in-path--marked
      (remove-text-properties (car traceforge-find-in-path--marked) (cdr traceforge-find-in-path--marked) '(face nil)))
    (goto-char pos)
    (setq traceforge-find-in-path--marked (cons (line-beginning-position) (line-end-position)))
    (traceforge-find-in-path--mark row (car traceforge-find-in-path--marked) (cdr traceforge-find-in-path--marked))
    (when (window-live-p window)
      (set-window-point window pos)
      (set-window-hscroll window (max 0 (- (current-column) (/ (window-body-width window) 3))))
      (forward-line (- (/ (window-body-height window) 2)))
      (set-window-start window (point) t)
      (goto-char pos))))

(defun traceforge-find-in-path--read-row (row)
  "核對 ROW 的檔案狀態，需要時讀入磁碟原文。"
  (let* ((file (traceforge-text-row-file row))
         (attrs (file-attributes file)) (size (file-attribute-size attrs))
         (key (list file size (file-attribute-modification-time attrs))))
    (traceforge-find-in-path--check-file file)
    (setq-local header-line-format
                (list (traceforge-find-in-path--space 14 29)
                      (propertize (replace-regexp-in-string "%" "%%" (file-name-nondirectory file)) 'face 'bold)
                      "    " (propertize (replace-regexp-in-string "%" "%%" (file-name-directory file))
                                         'face 'shadow)))
    (if (> size traceforge-find-in-path--max-bytes)
        (traceforge-find-in-path--summary-view "超過 4 MiB，僅顯示命中摘要" row)
      (unless (equal key traceforge-find-in-path--cache)
        (setq traceforge-find-in-path--cache nil traceforge-find-in-path--marked nil)
        (traceforge-find-in-path--load file)
        (unless (traceforge-find-in-path--long-p) (setq traceforge-find-in-path--cache key)))
      (if traceforge-find-in-path--cache
          (traceforge-find-in-path--reveal row (traceforge-find-in-path--window 'preview))
        (traceforge-find-in-path--summary-view "單行過長，僅顯示命中摘要" row)))))

(defun traceforge-find-in-path--preview (row)
  "若 ROW 仍為選取項目，顯示唯讀預覽或錯誤提示。"
  (when (and traceforge-find-in-path--frame (eq row (nth traceforge-find-in-path--index traceforge-find-in-path--rows)))
    (setq traceforge-find-in-path--preview-timer nil)
    (with-current-buffer (traceforge-find-in-path--buffer 'preview)
      (setq-local display-line-numbers t)
      (condition-case err
          (traceforge-find-in-path--read-row row)
        (error (setq traceforge-find-in-path--cache nil)
               (traceforge-find-in-path--set 'preview (error-message-string err)))))))

(defun traceforge-find-in-path--clear-preview ()
  "移除預覽標頭、原文及位置標記。"
  (setq traceforge-find-in-path--cache nil)
  (with-current-buffer (traceforge-find-in-path--buffer 'preview)
    (setq traceforge-find-in-path--marked nil header-line-format nil display-line-numbers nil)
    (traceforge-find-in-path--set 'preview "")))

(defconst traceforge-find-in-path--row-height 24 "結果列的邏輯高度。")

(defun traceforge-find-in-path--measure (text)
  "使用結果窗格實際的字型量測 TEXT。"
  (if (equal (cdr (func-arity #'string-pixel-width)) 1)
      (string-pixel-width (propertize text 'face '(:family "Segoe UI" :height 98)))
    (funcall #'string-pixel-width text (traceforge-find-in-path--buffer 'results))))

(defun traceforge-find-in-path--row-label (row index)
  "編排 ROW 的片段、檔名與行號，INDEX 供滑鼠選取。"
  (let* ((file (file-name-nondirectory (traceforge-text-row-file row)))
         (suffix (format "%s:%d" (truncate-string-to-width file 24 nil nil "…")
                         (traceforge-text-row-line row)))
         (space (+ 18 (ceiling (traceforge-find-in-path--measure suffix)
                               (max 1 (traceforge-popup-px 1)))))
         (width (/ (- traceforge-find-in-path--width (traceforge-popup-px (+ 40 space))) (traceforge-popup-px 8)))
         (cell (concat (traceforge-find-in-path--space 10 traceforge-find-in-path--row-height)
                       (traceforge-find-in-path--excerpt row (max 10 width))
                       (traceforge-find-in-path--align space) (propertize suffix 'face 'shadow)
                       (traceforge-find-in-path--align 6))))
    (when (= index traceforge-find-in-path--index) (add-face-text-property 0 (length cell) 'highlight t cell))
    (propertize cell 'traceforge-row index 'pointer 'hand)))

(defconst traceforge-find-in-path--nothing "Nothing found" "無命中且查詢成功時的提示。")

(defun traceforge-find-in-path--link (name text)
  "顯示無命中時可點擊的 NAME 建議，標題為 TEXT。"
  (let ((button (traceforge-find-in-path--button name text)))
    (put-text-property 0 (length button) 'face 'link button)
    button))

(defun traceforge-find-in-path--filter-hints (filters)
  "列出已啟用的 FILTERS 及清除選項的操作。"
  (let* ((single (not (cdr filters)))
         (names (mapconcat (lambda (entry) (string-join (cddr entry) " ")) filters "  ")))
    (append (if single
                (list (concat "Search option used: " (nth 2 (car filters))))
              (list "Search options used:" names))
            (list (concat (traceforge-find-in-path--link 'reset (if single "Clear option" "Clear all options"))
                          " Alt+Shift+Backspace")))))

(defun traceforge-find-in-path--suggestions ()
  "依目前選項列出可擴大搜尋範圍的建議。"
  (let ((filters (traceforge-find-in-path--active-filters))
        (shallow (and (traceforge-find-in-path--enabled 'directory) (traceforge-find-in-path--enabled 'top-only))))
    (append (list (if (or shallow filters) "Nothing found." traceforge-find-in-path--nothing))
            (when shallow (list (traceforge-find-in-path--link 'recurse "Search recursively in subdirectories")))
            (when filters (cons "" (traceforge-find-in-path--filter-hints filters))))))

(defun traceforge-find-in-path--center (window line)
  "以實際文字寬度將 LINE 置於 WINDOW 水平中央。"
  (let* ((left (max 1 (/ (- (window-pixel-width window) (traceforge-find-in-path--measure line)) 2)))
         (text (copy-sequence line)))
    (add-face-text-property 0 (length text) 'shadow t text)
    (concat (propertize " " 'display (list 'space :align-to (list left)))
            (traceforge-find-in-path--space 1 traceforge-find-in-path--row-height) text)))

(defun traceforge-find-in-path--status (window)
  "在 WINDOW 中置中顯示空查詢、無命中建議或錯誤資訊。"
  (let* ((message traceforge-find-in-path--message)
         (suggest (and (eq message traceforge-find-in-path--nothing) (not traceforge-find-in-path--ticket)))
         (lines (if suggest (traceforge-find-in-path--suggestions) (list (propertize message 'help-echo message))))
         (height (* (length lines) (traceforge-popup-px traceforge-find-in-path--row-height)))
         (top (/ (- (window-pixel-height window) height) 2)))
    (if (or (string-match-p "[\n\r]" message)
            (> (traceforge-find-in-path--measure message) (- (window-pixel-width window) (traceforge-popup-px 40))))
        (concat "\n    " (propertize message 'face 'shadow 'help-echo message))
      (concat (when (> top (frame-char-height traceforge-find-in-path--frame))
                (concat (propertize " " 'display (list 'space :height (list top) :width '(1))) "\n"))
              (mapconcat (lambda (line) (traceforge-find-in-path--center window line)) lines "\n")))))

(defun traceforge-find-in-path--draw ()
  "更新命中清單並讓選取行保持可見。"
  (let* ((window (traceforge-find-in-path--window (if traceforge-find-in-path--history-index 'history 'results)))
         (start (window-start window)))
    (traceforge-find-in-path--set
     'results
     (if traceforge-find-in-path--message (traceforge-find-in-path--status window)
       (string-join (cl-loop for row in traceforge-find-in-path--rows for index from 0
                             collect (traceforge-find-in-path--row-label row index)) "\n")))
    (with-current-buffer (traceforge-find-in-path--buffer 'results)
      (forward-line traceforge-find-in-path--index)
      (unless traceforge-find-in-path--history-index
        (set-window-point window (point))
        (set-window-start window (min start (point)) t)))))

(defun traceforge-find-in-path--select (index)
  "選取 INDEX，快速移動時只預覽最後一筆。"
  (when (and (not traceforge-find-in-path--ticket) traceforge-find-in-path--rows)
    (setq traceforge-find-in-path--index (min (1- (length traceforge-find-in-path--rows)) (max 0 index)))
    (traceforge-find-in-path--cancel-preview)
    (traceforge-find-in-path--draw)
    (traceforge-find-in-path--footer)
    (setq traceforge-find-in-path--preview-timer
          (run-at-time 0.06 nil #'traceforge-find-in-path--preview
                       (nth traceforge-find-in-path--index traceforge-find-in-path--rows)))))

(defun traceforge-find-in-path--single (event)
  "單擊 EVENT 只選取結果，保留查詢焦點。"
  (interactive "e")
  (setq traceforge-find-in-path--clicked nil)
  (when-let* (((not traceforge-find-in-path--ticket))
              (index (traceforge-find-in-path--result-index event)))
    (setq traceforge-find-in-path--clicked (nth index traceforge-find-in-path--rows))
    (traceforge-find-in-path--focus 'query)
    (traceforge-find-in-path--select index)))

(defun traceforge-find-in-path--empty (message)
  "清空畫面及舊資料，顯示 MESSAGE。"
  (setq traceforge-find-in-path--rows nil traceforge-find-in-path--index 0 traceforge-find-in-path--message message)
  (traceforge-find-in-path--clear-preview)
  (traceforge-find-in-path--sync-preview)
  (traceforge-find-in-path--draw))

(defun traceforge-find-in-path--complete (ticket result)
  "接收 TICKET 的 RESULT，忽略已取消或取代的工作。"
  (when (eq ticket traceforge-find-in-path--ticket)
    (setq traceforge-find-in-path--job nil traceforge-find-in-path--ticket nil
          traceforge-find-in-path--rows (plist-get result :rows)
          traceforge-find-in-path--index 0 traceforge-find-in-path--message nil
          traceforge-find-in-path--summary (when traceforge-find-in-path--rows (traceforge-find-in-path--counts result)))
    (let ((notes (traceforge-find-in-path--notes result)))
      (setq traceforge-find-in-path--notice (when notes (string-join notes "    "))))
    (traceforge-find-in-path--header)
    (traceforge-find-in-path--footer)
    (if traceforge-find-in-path--rows
        (progn
          (traceforge-find-in-path--sync-preview)
          (traceforge-find-in-path--draw)
          (traceforge-find-in-path--preview (car traceforge-find-in-path--rows)))
      (traceforge-find-in-path--empty (or (traceforge-find-in-path--problem result)
                                          (and (> (or (plist-get result :skipped) 0) 0) "部分內容無法搜尋")
                                          traceforge-find-in-path--nothing)))))

(defun traceforge-find-in-path--start (ticket)
  "送出 TICKET 的查詢，將同步錯誤也顯示於彈窗。"
  (when (eq ticket traceforge-find-in-path--ticket)
    (setq traceforge-find-in-path--timer nil)
    (condition-case err
        (setq traceforge-find-in-path--job (traceforge-text-search-start
                                            (traceforge-find-in-path--request)
                                            (lambda (result) (traceforge-find-in-path--complete ticket result))))
      (error (traceforge-find-in-path--complete ticket
                                                (list :problem 'failed :message (error-message-string err)))))))

(defun traceforge-find-in-path--changed (&rest _changes)
  "條件變更時取消舊工作，非空查詢延後送出。"
  (setq traceforge-find-in-path--clicked nil)
  (traceforge-find-in-path--history-hide)
  (traceforge-find-in-path--cancel)
  (setq traceforge-find-in-path--summary nil traceforge-find-in-path--notice nil)
  (traceforge-find-in-path--header)
  (if (string-empty-p (traceforge-find-in-path--text 'query))
      (progn
        (traceforge-find-in-path--footer)
        (traceforge-find-in-path--empty traceforge-find-in-path--hint))
    (traceforge-find-in-path--footer "更新中…")
    (setq traceforge-find-in-path--ticket (make-symbol "find")
          traceforge-find-in-path--timer
          (run-at-time 0.1 nil #'traceforge-find-in-path--start traceforge-find-in-path--ticket))
    (when (eq traceforge-find-in-path--message traceforge-find-in-path--nothing) (traceforge-find-in-path--draw))))

(defun traceforge-find-in-path--refresh-options ()
  "同步選項與輸入欄後重新查詢一次。"
  (traceforge-find-in-path--toolbar)
  (mapc #'traceforge-find-in-path--field-state '(mask directory))
  (traceforge-find-in-path--changed))

(defun traceforge-find-in-path--active-filters ()
  "依顯示順序取得目前啟用的比對選項。"
  (seq-filter (lambda (entry) (traceforge-find-in-path--enabled (car entry))) traceforge-find-in-path--filters))

(defun traceforge-find-in-path--reset ()
  "清除搜尋選項並回到查詢欄，保留目錄與遞迴設定。"
  (interactive)
  (traceforge-find-in-path--history-hide)
  (when-let* ((filters (traceforge-find-in-path--active-filters)))
    (setq traceforge-find-in-path--options (seq-difference traceforge-find-in-path--options (mapcar #'car filters)))
    (traceforge-find-in-path--refresh-options))
  (traceforge-find-in-path--focus 'query))

(defun traceforge-find-in-path--toggle (name &optional keyboard)
  "切換 NAME 對應選項。KEYBOARD 指定鍵盤操作，切換文字比對條件時保留焦點與選取。"
  (let ((option (pcase name ('project 'directory) ('recursive 'top-only) (_ name))))
    (cond
     ((eq name 'directory) (cl-pushnew 'directory traceforge-find-in-path--options))
     ((or (eq name 'project) (traceforge-find-in-path--enabled option))
      (setq traceforge-find-in-path--options (delq option traceforge-find-in-path--options)))
     (t (push option traceforge-find-in-path--options))))
  (traceforge-find-in-path--refresh-options)
  (cond
   ((and keyboard (memq name '(case word regexp))) (setq deactivate-mark nil))
   ((and (memq name '(mask directory)) (traceforge-find-in-path--enabled name)) (traceforge-find-in-path--focus name t))
   (t (traceforge-find-in-path--focus 'query))))

(defun traceforge-find-in-path--history-label (query index)
  "顯示 QUERY 的摘要與選取狀態，以 INDEX 對應原文。"
  (let* ((width (max 12 (/ (- traceforge-find-in-path--width (traceforge-popup-px 40)) (traceforge-popup-px 8))))
         (text (concat (traceforge-find-in-path--space 14 traceforge-find-in-path--row-height)
                       (truncate-string-to-width query width nil nil "…")
                       (traceforge-find-in-path--align 8))))
    (when (= index traceforge-find-in-path--history-index)
      (add-face-text-property 0 (length text) 'highlight nil text))
    (propertize text 'traceforge-history index 'pointer 'hand 'mouse-face 'highlight)))

(defun traceforge-find-in-path--history-render ()
  "顯示最近的查詢，讓目前選取保持可見。"
  (let ((window (traceforge-find-in-path--window 'history)))
    (traceforge-find-in-path--set 'history
                                  (string-join (cl-loop for query in traceforge-find-in-path--history for index from 0
                                                        collect (traceforge-find-in-path--history-label query index)) "\n"))
    (with-current-buffer (traceforge-find-in-path--buffer 'history)
      (forward-line traceforge-find-in-path--history-index)
      (set-window-point window (point)))))

(defun traceforge-find-in-path--history-show ()
  "以結果窗格顯示查詢歷史，繼續在背景搜尋。"
  (interactive)
  (setq traceforge-find-in-path--clicked nil)
  (cond
   ((not traceforge-find-in-path--history) (traceforge-find-in-path--footer "No search history"))
   ((not traceforge-find-in-path--history-index)
    (traceforge-find-in-path--focus 'query)
    (traceforge-find-in-path--pane (traceforge-find-in-path--window 'results) 'history)
    (setq traceforge-find-in-path--history-index 0)
    (traceforge-find-in-path--history-render))))

(defun traceforge-find-in-path--history-hide ()
  "收起查詢歷史，恢復顯示最新結果。"
  (when traceforge-find-in-path--history-index
    (let ((window (traceforge-find-in-path--window 'history)))
      (setq traceforge-find-in-path--history-index nil)
      (traceforge-find-in-path--pane window 'results)
      (with-current-buffer (traceforge-find-in-path--buffer 'results)
        (set-window-point window (point))))))

(defun traceforge-find-in-path--escape ()
  "先收起歷史，未開啟歷史時關閉視窗。"
  (interactive)
  (if traceforge-find-in-path--history-index (traceforge-find-in-path--history-hide) (traceforge-find-in-path-close)))

(defun traceforge-find-in-path--move (step)
  "按 STEP 方向移動目前清單的選取。"
  (if traceforge-find-in-path--history-index
      (progn
        (setq traceforge-find-in-path--history-index
              (mod (+ traceforge-find-in-path--history-index step) (length traceforge-find-in-path--history)))
        (traceforge-find-in-path--history-render))
    (traceforge-find-in-path--select (+ traceforge-find-in-path--index step))))

(defun traceforge-find-in-path--history-use (index)
  "將 INDEX 對應的完整文字填入查詢欄，保留選項及歷史順序。"
  (let ((query (nth index traceforge-find-in-path--history)))
    (traceforge-find-in-path--history-hide)
    (traceforge-find-in-path--focus 'query)
    (deactivate-mark)
    (if (equal query (traceforge-find-in-path--text 'query))
        (goto-char (point-max))
      ;; 欄框 overlay 會使合併通知失效，避免暫時的空字串清除預覽。
      (let ((inhibit-modification-hooks t))
        (erase-buffer)
        (insert query))
      (traceforge-find-in-path--changed))))

(defun traceforge-find-in-path--history-mouse (event)
  "套用滑鼠 EVENT 指向的查詢。"
  (interactive "e")
  (when-let* ((pos (posn-point (event-start event)))
              ((integerp pos))
              (index (get-text-property pos 'traceforge-history (traceforge-find-in-path--buffer 'history))))
    (traceforge-find-in-path--history-use index)))

(defun traceforge-find-in-path--click (name)
  "操作 NAME 控制項。"
  (unless (eq name 'history) (traceforge-find-in-path--history-hide))
  (cond
   ((memq name traceforge-find-in-path--disabled) (traceforge-find-in-path--footer "尚未支援"))
   ((eq name 'history)
    (if traceforge-find-in-path--history-index (traceforge-find-in-path--history-hide) (traceforge-find-in-path--history-show)))
   ((eq name 'browse) (traceforge-find-in-path--browse))
   ((eq name 'reset) (unless traceforge-find-in-path--ticket (traceforge-find-in-path--reset)))
   ((eq name 'recurse) (unless traceforge-find-in-path--ticket (traceforge-find-in-path--toggle 'recursive)))
   ((eq name 'clear) (traceforge-find-in-path--focus 'query) (erase-buffer))
   (t (traceforge-find-in-path--toggle name))))

(defconst traceforge-find-in-path--stale "檔案已變更，請重新搜尋" "命中位置過期的提示。")

(defun traceforge-find-in-path--check-file (path)
  "確認 PATH 仍為本機可讀的一般檔案。"
  (unless (and (not (file-remote-p path)) (file-regular-p path) (file-readable-p path))
    (user-error "無法開啟檔案 %s" path)))

(defun traceforge-find-in-path--target (row)
  "核對目前緩衝區中 ROW 的行號與全文，回傳第一個命中的位置。"
  (save-restriction
    (widen)
    (save-excursion
      (goto-char (point-min))
      (unless (and (zerop (forward-line (1- (traceforge-text-row-line row)))) (bolp))
        (user-error "%s" traceforge-find-in-path--stale))
      (let ((text (buffer-substring-no-properties (point) (line-end-position))))
        (unless (equal (string-remove-suffix "\r" text) (traceforge-text-row-text row))
          (user-error "%s" traceforge-find-in-path--stale)))
      (+ (point) (caar (traceforge-text-row-ranges row))))))

(defun traceforge-find-in-path--utf16 (bytes)
  "由檔首 BYTES 判斷帶 BOM 的 UTF-16 編碼，其餘回傳 nil。"
  (cond ((string-prefix-p (unibyte-string #xff #xfe) bytes) 'utf-16le-unix)
        ((string-prefix-p (unibyte-string #xfe #xff) bytes) 'utf-16be-unix)))

(defun traceforge-find-in-path--decode (bytes)
  "解碼含檔首的 BYTES，去除 BOM 並保留實際行尾。"
  (decode-coding-string bytes
                        (pcase (traceforge-find-in-path--utf16 bytes)
                          ('utf-16le-unix 'utf-16le-with-signature-unix)
                          ('utf-16be-unix 'utf-16be-with-signature-unix)
                          (_ 'utf-8-with-signature-unix))))

(defun traceforge-find-in-path--skip-lines (remaining)
  "捨棄本批中目標行以前的內容，回傳尚需跳過的 REMAINING 行數。"
  (goto-char (point-min))
  (setq remaining (forward-line remaining))
  ;; 半行可直接捨棄，下一批仍須跳過該行的結尾。
  (unless (bolp) (cl-incf remaining))
  (delete-region (point-min) (point))
  remaining)

(defun traceforge-find-in-path--chunk (path offset)
  "從 PATH 的 OFFSET 位元組開始讀取一批原始資料。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally path nil offset (+ offset traceforge-find-in-path--chunk-bytes))
    (buffer-string)))

(defun traceforge-find-in-path--append-chunk (bytes coding first)
  "將 BYTES 附加到核對區。CODING 指定 UTF-16 端序，FIRST 指定首批。"
  (goto-char (point-max))
  (let* ((count (length bytes))
         (high (if (eq coding 'utf-16le-unix) 1 2)))
    ;; 若最後一個碼元是高代理，將它留給下批和低代理一起解碼。
    (when (and coding (= count traceforge-find-in-path--chunk-bytes)
               (<= #xd8 (aref bytes (- count high)) #xdb))
      (setq bytes (substring bytes 0 -2)))
    (insert (cond ((not coding) bytes)
                  (first (traceforge-find-in-path--decode bytes))
                  (t (decode-coding-string bytes coding))))
    (length bytes)))

(defun traceforge-find-in-path--disk-line (row)
  "分段讀到 ROW 的指定行，UTF-16 解碼後才以換行字元定位。"
  (let ((path (traceforge-text-row-file row)) (offset 0) coding done
        (remaining (1- (traceforge-text-row-line row))))
    (with-temp-buffer
      (while (not done)
        (let ((bytes (traceforge-find-in-path--chunk path offset)))
          (when (zerop offset)
            (setq coding (traceforge-find-in-path--utf16 bytes))
            (set-buffer-multibyte (and coding t)))
          (setq done (< (length bytes) traceforge-find-in-path--chunk-bytes))
          (cl-incf offset (traceforge-find-in-path--append-chunk bytes coding (zerop offset)))
          (setq remaining (traceforge-find-in-path--skip-lines remaining))
          (setq done (or done (search-forward "\n" nil t)))
          (when (and (not done) (> (buffer-size) traceforge-find-in-path--max-bytes))
            (user-error "%s" traceforge-find-in-path--stale))))
      (unless (zerop remaining) (user-error "%s" traceforge-find-in-path--stale))
      (goto-char (point-min))
      (let ((line (buffer-substring-no-properties (point-min) (line-end-position))))
        (cond (coding line)
              ((= (traceforge-text-row-line row) 1) (traceforge-find-in-path--decode line))
              (t (decode-coding-string line 'utf-8-unix)))))))

(defun traceforge-find-in-path--verify (row)
  "以已開啟的文件優先核對 ROW，其餘檔案重新核對磁碟。"
  (let ((file (traceforge-text-row-file row)))
    (traceforge-find-in-path--check-file file)
    (if-let* ((buffer (find-buffer-visiting file)))
        (with-current-buffer buffer (traceforge-find-in-path--target row))
      (unless (equal (string-remove-suffix "\r" (traceforge-find-in-path--disk-line row)) (traceforge-text-row-text row))
        (user-error "%s" traceforge-find-in-path--stale)))
    t))

(defun traceforge-find-in-path--jump (row)
  "驗證成功後由工作台開啟 ROW，保留既有分頁的未儲存編輯。"
  (when (condition-case err (traceforge-find-in-path--verify row)
          (error (traceforge-find-in-path--footer (error-message-string err)) nil))
    (traceforge-find-in-path-close)
    (let ((query-about-changed-file nil) (revert-without-query nil))
      (traceforge-workbench-open (traceforge-text-row-file row)))
    (let ((target (traceforge-find-in-path--target row)))
      (unless (<= (point-min) target (point-max)) (widen))
      (goto-char target)
      (deactivate-mark))))

(defun traceforge-find-in-path--confirm ()
  "確認目前選取，更新中不允許跳轉。"
  (interactive)
  (cond
   (traceforge-find-in-path--history-index (traceforge-find-in-path--history-use traceforge-find-in-path--history-index))
   (traceforge-find-in-path--ticket (traceforge-find-in-path--footer "更新中，請稍候"))
   (traceforge-find-in-path--rows
    (traceforge-find-in-path--jump (nth traceforge-find-in-path--index traceforge-find-in-path--rows)))
   (t (traceforge-find-in-path--footer "沒有可開啟的結果"))))

(defun traceforge-find-in-path--result-index (event)
  "取得滑鼠 EVENT 指向的結果列。"
  (let ((pos (posn-point (event-start event))))
    (when (integerp pos)
      (with-current-buffer (traceforge-find-in-path--buffer 'results)
        (get-text-property pos 'traceforge-row)))))

(defun traceforge-find-in-path--double (event)
  "僅當 EVENT 仍指向第一擊的結果時開檔。"
  (interactive "e")
  (let ((first traceforge-find-in-path--clicked))
    (setq traceforge-find-in-path--clicked nil)
    (when-let* ((index (traceforge-find-in-path--result-index event))
                (row (nth index traceforge-find-in-path--rows))
                ((eq first row)))
      (setq traceforge-find-in-path--index index)
      (traceforge-find-in-path--confirm))))

(defun traceforge-find-in-path-open ()
  "開啟 Find in Files 或回到查詢欄。"
  (interactive)
  (unless (and traceforge-find-in-path-mode (traceforge-workbench-editor-window)) (user-error "請先啟用跨檔搜尋"))
  (if traceforge-find-in-path--frame
      (traceforge-find-in-path--focus 'query t)
    (unwind-protect
        (traceforge-find-in-path--show (traceforge-find-in-path--seed) (traceforge-workbench-selected-directory))
      (unless traceforge-find-in-path--ready (traceforge-find-in-path-close)))))

(defun traceforge-find-in-path-close ()
  "關閉 Find in Files。"
  (interactive)
  (when traceforge-find-in-path--frame (traceforge-popup-close traceforge-find-in-path--frame)))

(defun traceforge-find-in-path--enable ()
  "工作台就緒後才註冊，保留其他模組的同名動作。"
  (unless (traceforge-workbench-editor-window) (user-error "請先啟動工作台"))
  (traceforge-actions-register traceforge-find-in-path--id #'traceforge-find-in-path-open '(:keys ("C-S-f")))
  (setq traceforge-find-in-path--installed t)
  (add-to-list 'emulation-mode-map-alists 'traceforge-find-in-path--guards))

(defun traceforge-find-in-path--disable ()
  "關閉搜尋並移除本模組的按鍵與動作。"
  (when traceforge-find-in-path--frame (traceforge-find-in-path-close))
  (setq emulation-mode-map-alists (remq 'traceforge-find-in-path--guards emulation-mode-map-alists)
        traceforge-find-in-path--memory nil traceforge-find-in-path--history nil)
  (when traceforge-find-in-path--installed
    (traceforge-actions-unregister traceforge-find-in-path--id)
    (setq traceforge-find-in-path--installed nil)))

(define-minor-mode traceforge-find-in-path-mode
  "啟用工作台的 Find in Files。"
  :global t :group 'editing
  (if (not traceforge-find-in-path-mode)
      (traceforge-find-in-path--disable)
    (unless traceforge-find-in-path--installed
      (unwind-protect
          (traceforge-find-in-path--enable)
        (unless traceforge-find-in-path--installed (setq traceforge-find-in-path-mode nil))))))

(provide 'traceforge-find-in-path)
;;; traceforge-find-in-path.el ends here
