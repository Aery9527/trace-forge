;;; traceforge-workbench.el --- 工作台 -*- lexical-binding: t; -*-
(require 'traceforge-appearance)
(require 'traceforge-actions)
(require 'traceforge-plugins)

(require 'tree-widget)
(require 'face-remap)
(defvar traceforge-workbench-project-mode-map)
(require 'tab-bar)
(require 'tab-line)

(defvar traceforge-workbench-test-name-function nil "在 Python 檔或 Go 測試檔依游標取得測試名稱的無引數函式。")
(defvar traceforge-workbench-move-hook nil "搜尋命令完成文件定位後呼叫，不接收參數。")
(defvar traceforge-workbench-stop-query-functions nil
  "停用前依序檢查的全域無參數函式清單。任一函式回傳 nil 即取消停用。")
(defvar traceforge-workbench-stop-hook nil "工作台開始停用時，逐一呼叫不接收參數的清理函式。")

(defvar traceforge-workbench-bar-hook nil "輸入列顯示中，切換文件或結束時接收新文件或 nil。")
(defvar traceforge-workbench--bar nil "依序排列的輸入欄視窗。")
(defvar traceforge-workbench--bar-file nil "目前輸入列對應的檔案。")
(defvar traceforge-workbench--bar-format nil "編輯視窗原先的分頁參數。")
(defvar traceforge-workbench--width nil "上次完成配置時的主視窗寬度。")
(defvar traceforge-workbench--root nil "目前專案的根目錄。")
(defvar traceforge-workbench--editor nil "顯示檔案或操作提示的主視窗。")
(defvar traceforge-workbench--left nil "左側工具入口。")
(defvar traceforge-workbench--right nil "右側工具入口。")
(defvar traceforge-workbench--left-entries nil "本次工作台的內建左側入口。")
(defvar traceforge-workbench--bottom-entries nil "依登記順序列出下方工具的動作、名稱與圖示。")
(defvar traceforge-workbench--bottom-id nil "目前顯示的下方工具動作。")
(defvar traceforge-workbench--bottom-panes nil "下方工具的窗格與專用緩衝區對應表，主欄在前。")
(cl-defstruct traceforge-wb-stack
  "內建左側工具的識別碼、主內容、要求的下方內容與實際下窗格。"
  id main lower window)
(defvar traceforge-workbench--stack nil "上次要求顯示的內建左側工具。")
(defvar traceforge-workbench--extension nil "目前顯示內建左側或擴充工具的視窗。")
(defvar traceforge-workbench--project nil "Project 的視窗，收合時為 nil。")
(defvar traceforge-workbench--tree nil "專案樹緩衝區，收合時保留展開狀態。")
(defvar traceforge-workbench--tabs nil "依分頁列由左至右排列的檔案緩衝區。")
(defvar traceforge-workbench--buffers nil "只屬於這個工作台的工具緩衝區。")
(defvar traceforge-workbench--installed nil "由工作台成功註冊的動作識別碼。")
(defvar traceforge-workbench--previous nil "啟用前的布局和工具列設定。")
(defvar traceforge-workbench--querying-stop nil "詢問期間拒絕再次停用或撤回啟動。")
(defvar traceforge-workbench--stopping nil "停用期間防止重入。")
(defvar traceforge-workbench--scale 1.0 "每個 96 DPI 邏輯像素對應的實體像素。")
(defvar-local traceforge-workbench--saved nil "工作台接管前的緩衝區顯示設定。")

(defface traceforge-workbench-panel
  '((t :inherit header-line :family "Segoe UI" :height 98))
  "工具區內文。" :group 'frames)
(defface traceforge-workbench-chrome
  '((t :inherit mode-line :family "Segoe UI" :height 98))
  "工具列與狀態列。" :group 'frames)
(defface traceforge-workbench-symbol
  '((t :inherit traceforge-workbench-chrome :family "Segoe Fluent Icons" :height 120))
  "Windows 工具列圖示。" :group 'frames)

(defun traceforge-workbench--px (size)
  "將邏輯像素 SIZE 換成目前螢幕的像素。"
  (round (* size traceforge-workbench--scale)))

(defun traceforge-workbench--space (width height)
  "產生指定邏輯寬 WIDTH 和高 HEIGHT 的留白。"
  (propertize " " 'display
              `(space :width (,(traceforge-workbench--px width))
                      :height (,(traceforge-workbench--px height)) :ascent 68)))

(defun traceforge-workbench--tool (name)
  "建立隨工作台關閉的 NAME 緩衝區。"
  (let ((buffer (generate-new-buffer name)))
    (push buffer traceforge-workbench--buffers)
    buffer))

(defun traceforge-workbench--keep-tool ()
  "工作台啟用期間保留工具緩衝區。"
  nil)

(defun traceforge-workbench--protect-tool ()
  "工具區不接受原生的退出與刪除緩衝區命令。"
  (local-set-key (kbd "q") #'ignore)
  (add-hook 'kill-buffer-query-functions #'traceforge-workbench--keep-tool nil t))

(defun traceforge-workbench--plain-directory-p (path)
  "用啟動器提供的 PowerShell 確認 PATH 沒有轉向其他目錄。"
  (let ((shell (or (getenv "TRACEFORGE_SHELL") (executable-find "pwsh")))
        (process-environment (copy-sequence process-environment))
        (default-directory user-emacs-directory)
        (command (concat "$ErrorActionPreference='Stop'; "
                         "$b=[Convert]::FromBase64String($env:TRACEFORGE_DIRECTORY); "
                         "$d=[IO.DirectoryInfo]::new([Text.Encoding]::UTF8.GetString($b)); "
                         "if (!$d.Exists -or $d.LinkTarget) {exit 1}")))
    (setenv "TRACEFORGE_DIRECTORY" (base64-encode-string (encode-coding-string path 'utf-8-unix) t))
    (and shell (not (file-symlink-p path))
         (equal 0 (call-process shell nil nil nil "-NoProfile" "-NonInteractive" "-Command" command)))))

(defun traceforge-workbench--children (directory)
  "只列出 DIRECTORY 的直接子項。只有指定的專案根可為連結。"
  (let ((path (directory-file-name directory)))
    (when (or (file-remote-p path) (not (file-directory-p path)))
      (user-error "無法展開目錄 %s" path))
    (unless (or (equal path (directory-file-name traceforge-workbench--root))
                (traceforge-workbench--plain-directory-p path))
      (user-error "目錄是連結或無法確認其屬性 %s" path))
    (condition-case failure
        (let* ((paths (directory-files path t directory-files-no-dot-files-regexp))
               (groups (seq-group-by #'file-directory-p paths)))
          (append (alist-get t groups) (alist-get nil groups)))
      (file-error (user-error "讀取目錄失敗 %s" (error-message-string failure))))))

(defun traceforge-workbench--icon (path)
  "依 PATH 的副檔名提供短標記，其他檔案使用 Windows 文件圖示。"
  (let ((style (pcase (downcase (or (file-name-extension path) ""))
                 ("java" '("J" "#e58a4b")) ((or "py" "pyi") '("Py" "#6aa7dc"))
                 ("go" '("Go" "#44b4cc")) ("md" '("M↓" "#599bdf"))
                 ("el" '("λ" "#bb8fe3")) ("sql" '("DB" "#b6ac71")))))
    (if style
        (propertize (car style) 'face `(:family "Segoe UI" :weight bold :height 86
                                                :foreground ,(cadr style)))
      (propertize "\ue8a5" 'face '(:family "Segoe Fluent Icons" :height 100)))))

(defvar traceforge-workbench--notice-suffix nil "顯示在專案根節點之後的次要文字。")

(defun traceforge-workbench--label-suffix (widget)
  "只在專案根節點 WIDGET 的標籤末端顯示後綴。"
  (when (and widget (equal (widget-get widget :path) traceforge-workbench--root))
    (overlay-put (widget-get widget :button-overlay) 'after-string traceforge-workbench--notice-suffix)))

(defun traceforge-workbench--create-label (widget)
  "以獨立的圖示顯示 WIDGET，避免文字按鈕覆蓋圖示字型。"
  (widget-default-create widget)
  (let ((icon (if (widget-get widget :folder)
                  (propertize "\ue8b7" 'face '(:family "Segoe Fluent Icons" :height 104))
                (traceforge-workbench--icon (widget-get widget :path)))))
    (overlay-put (widget-get widget :button-overlay) 'before-string (concat " " icon "  ")))
  (traceforge-workbench--label-suffix widget))

(defun traceforge-workbench-display-name (path)
  "取得 PATH 的字面名稱，磁碟機根目錄保留完整路徑。"
  (unless (and (stringp path) (not (string-empty-p path)))
    (user-error "請提供檔案或目錄路徑"))
  (let ((name (file-name-nondirectory (directory-file-name path))))
    (if (string-empty-p name) path name)))

(defun traceforge-workbench--label (path folder)
  "建立 PATH 的節點標籤，FOLDER 指定是否為目錄。"
  (let ((name (traceforge-workbench-display-name path)))
    `(push-button :format "%[%t%]\n" :button-face traceforge-workbench-panel
                  :create traceforge-workbench--create-label
                  :keymap ,traceforge-workbench-project-mode-map
                  :path ,path :folder ,folder :tag ,name :help-echo ,path)))

(defun traceforge-workbench--entry (path)
  "以內建樹狀元件表示 PATH，目錄在第一次展開時讀取。"
  (if (or (equal path traceforge-workbench--root) (file-directory-p path))
      `(tree-widget :path ,path :node ,(traceforge-workbench--label path t)
                    :guide (item :format "  ") :no-guide (item :format "  ")
                    :nohandle-guide (item :format "  ") :end-guide (item :format "  ")
                    :handle (item :format "  ") :no-handle (item :format "  ")
                    :open-icon (tree-widget-open-icon :tag "▾" :button-face traceforge-workbench-panel
                                                       :action traceforge-workbench--expand-button)
                    :close-icon (tree-widget-close-icon :tag "›" :button-face traceforge-workbench-panel
                                                         :action traceforge-workbench--expand-button)
                    :empty-icon (tree-widget-empty-icon :tag "▾" :button-face traceforge-workbench-panel
                                                         :action traceforge-workbench--expand-button)
                    :leaf-icon (tree-widget-leaf-icon :tag "  "))
    (traceforge-workbench--label path nil)))

(defun traceforge-workbench--expand (widget)
  "讀取 WIDGET 對應目錄的下一層。"
  (mapcar #'traceforge-workbench--entry
          (traceforge-workbench--children (widget-get widget :path))))

(defun traceforge-workbench--node ()
  "從目前行找出代表檔名的節點。"
  (cl-loop for pos from (line-beginning-position) below (line-end-position)
           for node = (widget-at pos)
           when (and node (eq (widget-type node) 'push-button)) return node))

(defun traceforge-workbench--toggle (node)
  "展開或收合 NODE，先確認能讀取子項，避免清除舊版面。"
  (let ((tree (widget-get node :parent)) (inhibit-read-only t)
        (begin (line-beginning-position)))
    (unless (widget-get tree :open)
      (widget-put tree :args (mapcar #'widget-convert (traceforge-workbench--expand tree)))
      (when (equal (widget-get tree :path) traceforge-workbench--root)
        (delete-region (line-beginning-position 2) (point-max))))
    (widget-apply-action tree)
    (widget-setup)
    (goto-char begin)))

(defun traceforge-workbench--expand-button (icon &optional _event)
  "點擊 ICON 與鍵盤使用相同的目錄驗證。"
  (goto-char (widget-get icon :from))
  (traceforge-workbench--toggle (widget-get icon :node)))

(defun traceforge-workbench--project-source ()
  "開啟 Project 選取的檔案，目錄沒有來源。"
  (when-let* ((node (traceforge-workbench--node))
              ((not (widget-get node :folder))))
    (traceforge-workbench-open (widget-get node :path))
    t))

(defun traceforge-workbench-visit ()
  "切換選取目錄的展開狀態或開啟選取的檔案。"
  (interactive)
  (when-let* ((node (traceforge-workbench--node)))
    (if (widget-get node :folder)
        (traceforge-workbench--toggle node)
      (traceforge-workbench-open (widget-get node :path)))))

(defun traceforge-workbench--tree-click (event)
  "在雙擊 EVENT 所在的行開啟項目。"
  (interactive "e")
  (mouse-set-point event)
  (traceforge-workbench-visit))

(defun traceforge-workbench--direction (open)
  "OPEN 為真時展開目前目錄，否則收合或移至上一層。"
  (when-let* ((node (traceforge-workbench--node))
              (tree (widget-get node :parent)))
    (cond
     ((and (widget-get node :folder) (not (eq open (widget-get tree :open))))
      (traceforge-workbench--toggle node))
     (open (forward-line 1))
     (t (let ((parent (if (widget-get node :folder) (widget-get tree :parent) tree)))
          (when parent (goto-char (widget-get parent :from))))))))

(defvar traceforge-workbench--notice nil "提示啟用時保存原始窗格標頭與新的提示列格式。")

(defconst traceforge-workbench--notice-map
  (define-keymap "<header-line> <down-mouse-1>" #'ignore
                 "<header-line> <mouse-1>" #'ignore
                 "<header-line> <drag-mouse-1>" #'ignore)
  "提示列的非按鈕區域不接受拖曳或切換焦點。")

(defun traceforge-workbench--notice-line (header)
  "將 HEADER 的百分號及文字屬性保留在標頭，攔截留白區的拖曳。"
  (let* ((text (replace-regexp-in-string "%" (lambda (part) (concat part part)) header t t))
         (line (concat text (propertize " " 'display '(space :align-to right))))
         (start 0))
    (while (< start (length line))
      (let ((end (next-single-property-change start 'keymap line (length line))))
        (unless (get-text-property start 'keymap line)
          (put-text-property start end 'keymap traceforge-workbench--notice-map line))
        (setq start end)))
    (list line)))

(defconst traceforge-workbench--primary-height 86 "包含分頁的主欄邏輯高度。")

(defun traceforge-workbench--size-notice (row height)
  "為 ROW 預留 HEIGHT 像素的標頭。僅從編輯器取用空間，成功時回傳 t。"
  (let* ((editor traceforge-workbench--editor)
         (window-min-height 1)
         (window-resize-pixelwise t)
         (delta (- (+ (traceforge-workbench--px traceforge-workbench--primary-height) height)
                   (window-pixel-height row)))
         (available (- (window-body-height editor t) (frame-char-height (window-frame editor)))))
    (or (zerop delta)
        (and (or (< delta 0) (<= delta available))
             (= delta (window-resizable row delta nil row t))
             (progn (window-resize row delta nil row t) t)))))

(defun traceforge-workbench--estimate-notice (row)
  "以 ROW 量測提示字串高度，無提示時回傳零。"
  (let ((header (window-parameter row 'header-line-format)))
    (if (not (consp header)) 0
      (with-temp-buffer
        (setq-local truncate-lines t)
        (insert (car header))
        (cdr (buffer-text-pixel-size nil row t))))))

(defun traceforge-workbench--fit-notice (row)
  "為 ROW 預留提示空間，再依重繪結果校正高度。"
  ;; 主欄過矮時標頭無法完整重繪。先放大，最小化或巨集略過重繪時保留估計值。
  (let* ((estimate (traceforge-workbench--estimate-notice row))
         (needed (+ (traceforge-workbench--px traceforge-workbench--primary-height) estimate)))
    (if (and (< (window-pixel-height row) needed)
             (not (traceforge-workbench--size-notice row estimate)))
        (traceforge-workbench--finish-bar)
      (force-mode-line-update t)
      (let ((height (if (and (redisplay t) (eq (frame-visible-p (window-frame row)) t)
                             (> estimate 0))
                        (window-header-line-height row)
                      estimate)))
        (unless (traceforge-workbench--size-notice row height)
          (traceforge-workbench--finish-bar))))))

(defun traceforge-workbench--row-notice (format)
  "在主欄顯示 FORMAT，未指定時移除提示與佔用的高度。"
  (let ((row (car traceforge-workbench--bar))
        (header (or format 'none)))
    (when (and (window-live-p row) (not (eq header (window-parameter row 'header-line-format))))
      (set-window-parameter row 'header-line-format header)
      (traceforge-workbench--fit-notice row))))

(defun traceforge-workbench--sync-notice ()
  "讓文件提示跟隨分頁列，歡迎頁不保留提示空間。"
  (let ((editor traceforge-workbench--editor))
    (when (and traceforge-workbench--notice (window-live-p editor))
      (let* ((header (and (buffer-file-name (window-buffer editor)) (cdr traceforge-workbench--notice)))
             (format (cond ((not header) (car traceforge-workbench--notice))
                           ((window-live-p (car traceforge-workbench--bar)) 'none)
                           (t header))))
        (unless (eq format (window-parameter editor 'header-line-format))
          (set-window-parameter editor 'header-line-format format))
        (traceforge-workbench--row-notice header)))))

(defun traceforge-workbench--set-header (header)
  "以 HEADER 暫代標頭，清除時還原原本的視窗參數。"
  (cond
   (header
    (let ((old (if traceforge-workbench--notice (car traceforge-workbench--notice)
                 (window-parameter traceforge-workbench--editor 'header-line-format))))
      (setq traceforge-workbench--notice (cons old (traceforge-workbench--notice-line header)))
      (traceforge-workbench--sync-notice)))
   (traceforge-workbench--notice
    (set-window-parameter traceforge-workbench--editor 'header-line-format (car traceforge-workbench--notice))
    (setq traceforge-workbench--notice nil)
    (traceforge-workbench--row-notice nil)))
  (force-mode-line-update t))

(defun traceforge-workbench--set-suffix (suffix)
  "更新專案樹的根節點 SUFFIX，不重建節點或更動選取。"
  (setq traceforge-workbench--notice-suffix
        (when suffix (propertize (concat " " (substring-no-properties suffix)) 'face 'shadow)))
  (when (buffer-live-p traceforge-workbench--tree)
    (with-current-buffer traceforge-workbench--tree
      (save-excursion
        (goto-char (point-min))
        (traceforge-workbench--label-suffix (traceforge-workbench--node))))))

(defun traceforge-workbench--check-text (value)
  "拒絕空白、多行或含控制字元的顯示文字 VALUE。"
  (unless (and (stringp value) (not (string-blank-p value))
               (not (string-match-p "[\0-\37\177-\237]" value))
               (not (string-match-p "[\u0080-\u009f]" value)))
    (user-error "提示須為非空白單行文字")))

(defun traceforge-workbench-set-notice (suffix header)
  "以 SUFFIX 更新專案根節點後綴，並以 HEADER 更新文件提示。nil 清除對應項目。"
  (dolist (value (list suffix header))
    (when value (traceforge-workbench--check-text value)))
  (when (and (or suffix header) (not (traceforge-workbench-editor-window)))
    (user-error "請先啟用工作台"))
  (traceforge-workbench--set-suffix suffix)
  (traceforge-workbench--set-header header)
  nil)

(defun traceforge-workbench-focus ()
  "將焦點交回中央編輯區。"
  (interactive)
  (select-window traceforge-workbench--editor))

(define-derived-mode traceforge-workbench-project-mode special-mode "Project"
  "用方向鍵瀏覽專案，以 Enter 或雙擊開啟項目。"
  (traceforge-workbench--protect-tool)
  (setq-local default-directory traceforge-workbench--root
              traceforge-actions-edit-source-function #'traceforge-workbench--project-source
              cursor-type nil mode-line-format nil truncate-lines t
              tree-widget-image-enable nil line-spacing (traceforge-workbench--px 5)
              header-line-format (list (traceforge-workbench--space 12 42) "Project  ▾"))
  (face-remap-add-relative 'default 'traceforge-workbench-panel)
  (face-remap-add-relative 'header-line '(:family "Segoe UI" :height 98))
  (setq-local hl-line-face 'highlight)
  (hl-line-mode 1))

(let ((map traceforge-workbench-project-mode-map))
  (define-key map [return] #'traceforge-workbench-visit)
  (define-key map (kbd "RET") #'traceforge-workbench-visit)
  (define-key map [double-mouse-1] #'traceforge-workbench--tree-click)
  (define-key map [right] (lambda () (interactive) (traceforge-workbench--direction t)))
  (define-key map [left] (lambda () (interactive) (traceforge-workbench--direction nil)))
  (define-key map [escape] #'traceforge-workbench-focus)
  (define-key map [down] (lambda () (interactive) (forward-line 1)))
  (define-key map [up] (lambda () (interactive) (forward-line -1))))

(defun traceforge-workbench--make-tree ()
  "載入根目錄的直接子項，保持其他目錄收合。"
  (setq traceforge-workbench--tree (traceforge-workbench--tool "*Project*"))
  (with-current-buffer traceforge-workbench--tree
    (traceforge-workbench-project-mode)
    (let ((inhibit-read-only t)
          (spec (traceforge-workbench--entry traceforge-workbench--root)))
      (apply #'widget-create (car spec) (cdr spec))
      (widget-setup)
      (goto-char (point-min))
      (condition-case failure
          (traceforge-workbench-visit)
        (user-error
         (save-excursion
           (goto-char (point-max))
           (insert (error-message-string failure))))))))

(defvar traceforge-workbench--history nil "依最近使用排序的路徑，每筆記下是否編輯過。")

(defvar-local traceforge-workbench--temporary nil "暫開檔案的原路徑及文字版本，同時用作清理識別物件。")
(defvar-local traceforge-workbench--deferred nil "尚未顯示的分頁所保留的最近紀錄項目。")
(put 'traceforge-workbench--deferred 'permanent-local t)
(defvar-local traceforge-workbench--baseline nil "尚未編輯的檔案在最近一次選取時的文字版本。")

(defun traceforge-workbench-root ()
  "取得本次專案根目錄，未啟動時為 nil。"
  (copy-sequence traceforge-workbench--root))

(defun traceforge-workbench--selected-node ()
  "只取得目前聚焦的 Project 節點。"
  (when (and (eq (selected-window) traceforge-workbench--project)
             (eq (window-buffer) traceforge-workbench--tree))
    (with-current-buffer traceforge-workbench--tree (traceforge-workbench--node))))

(defun traceforge-workbench-selected-file ()
  "回傳聚焦的 Project 檔案節點路徑副本，其他情況回傳 nil。"
  (when-let* ((node (traceforge-workbench--selected-node))
              ((not (widget-get node :folder))))
    (copy-sequence (widget-get node :path))))

(defun traceforge-workbench-selected-directory ()
  "取得聚焦的 Project 節點所對應的目錄，沒有選取時回傳 nil。"
  (when-let* ((node (traceforge-workbench--selected-node))
              (path (widget-get node :path)))
    (copy-sequence (if (widget-get node :folder)
                       (file-name-as-directory path)
                     (file-name-directory path)))))

(defun traceforge-workbench-history (&optional edited)
  "取得最近使用的完整路徑清單，EDITED 非空時限已編輯檔案。"
  (cl-loop for (path . changed) in traceforge-workbench--history
           when (or (not edited) changed) collect (copy-sequence path)))

(defun traceforge-workbench--reverting-p ()
  "檢查目前是否正在重新讀檔，相容於 Emacs 30 的舊變數名稱。"
  (if (boundp 'revert-buffer-in-progress)
      revert-buffer-in-progress
    (bound-and-true-p revert-buffer-in-progress-p)))

(defun traceforge-workbench--reset-baseline (entry)
  "依最近紀錄 ENTRY 記下本次讀取或選取後的文字版本。"
  (setq traceforge-workbench--baseline (unless (cdr entry) (buffer-chars-modified-tick))))

(defun traceforge-workbench--remember ()
  "將目前文件移到最近紀錄首位，保留曾經編輯的狀態。"
  (let* ((entry (assoc-string buffer-file-name traceforge-workbench--history t))
         (pending traceforge-workbench--deferred)
         (edited (or (cdr entry) (and (equal buffer-file-name (car pending)) (cdr pending))))
         (next (cons (copy-sequence buffer-file-name) edited)))
    (setq traceforge-workbench--temporary nil traceforge-workbench--deferred nil)
    (traceforge-workbench--reset-baseline next)
    (when entry
      (setq traceforge-workbench--history (delq entry traceforge-workbench--history)))
    (push next traceforge-workbench--history)))

(defun traceforge-workbench-tabs ()
  "依分頁列由左至右的順序列出仍開啟的檔案。"
  (seq-filter #'buffer-live-p traceforge-workbench--tabs))

(cl-defstruct (traceforge-workbench-preview (:conc-name traceforge-wb-preview-))
  title left right release)

(defvar traceforge-workbench--preview nil "檔案分頁之後的單一唯讀預覽。")
(defvar traceforge-workbench--peer nil "預覽顯示時的右側窗格。")
(defvar traceforge-workbench--preview-formats nil "分割前的編輯區分頁列和狀態列。")

(defun traceforge-workbench--preview-left ()
  "回傳預覽分頁的識別緩衝區。"
  (and traceforge-workbench--preview (traceforge-wb-preview-left traceforge-workbench--preview)))

(defun traceforge-workbench--preview-uses-p (buffer)
  "BUFFER 是否由目前預覽使用。"
  (and traceforge-workbench--preview
       (or (eq buffer (traceforge-workbench--preview-left))
           (eq buffer (traceforge-wb-preview-right traceforge-workbench--preview)))))

(defun traceforge-workbench--all-tabs ()
  "提供顯示順序，保留檔案清單的原有用途。"
  (append (traceforge-workbench-tabs) (when-let* ((left (traceforge-workbench--preview-left))) (list left))))

(defun traceforge-workbench--split-preview ()
  "將中央欄位分成一組獨立的左右窗格。"
  (let ((window-combination-limit t))
    (split-window traceforge-workbench--editor nil 'right)))

(defun traceforge-workbench--preview-space-p ()
  "核對兩側各有 20 個字元的正文空間，尚未顯示時以實際分割試算。"
  (let ((existing (window-live-p traceforge-workbench--peer)))
    (condition-case nil
        (let ((right (if existing traceforge-workbench--peer (traceforge-workbench--split-preview))))
          (unwind-protect
              (and (>= (window-body-width traceforge-workbench--editor) 20)
                   (>= (window-body-width right) 20))
            (unless existing (delete-window right))))
      (error nil))))

(defvar-keymap traceforge-workbench--preview-tab-map
  :doc "預覽分頁在按下時選取，放開滑鼠不再選取左側窗格。"
  :parent tab-line-tab-map
  "<tab-line> <mouse-1>" #'ignore)

(defun traceforge-workbench--preview-line ()
  "在左側窗格繪製包含預覽的分頁列。"
  (let ((tab-line-tabs-function #'traceforge-workbench--bar-tabs)
        (tab-line-tab-map traceforge-workbench--preview-tab-map)
        (tab-line-new-button-show nil)
        (tab-line-close-button-show t)
        (tab-line-separator (traceforge-workbench--space 4 42)))
    (tab-line-format)))

(defun traceforge-workbench--sync-preview (&optional frame)
  "依中央編輯區目前的內容配置預覽，忽略其他 FRAME 的通知。"
  (let ((editor traceforge-workbench--editor)
        (peer traceforge-workbench--peer))
    (when (and (window-live-p editor) (or (not frame) (eq (window-frame editor) frame)))
      (cond
       ((eq (window-buffer editor) (traceforge-workbench--preview-left))
        (unless (window-live-p peer)
          (traceforge-workbench--finish-bar)
          ;; 還原視窗配置時 Emacs 可能已一併還原原來的右窗。
          (let ((next (window-next-sibling editor)))
            (setq peer (if (and (window-live-p next)
                                (eq (window-buffer next)
                                    (traceforge-wb-preview-right traceforge-workbench--preview)))
                           next
                         (traceforge-workbench--split-preview))
                  traceforge-workbench--peer peer))
          (unless traceforge-workbench--preview-formats
            (setq traceforge-workbench--preview-formats
                  (list (window-parameter editor 'tab-line-format)
                        (window-parameter editor 'mode-line-format))))
          (set-window-parameter peer 'delete-window #'ignore)
          (set-window-parameter peer 'no-delete-other-windows t)
          (set-window-parameter peer 'tab-line-format (list (traceforge-workbench--space 4 42)))
          (set-window-parameter peer 'mode-line-format 'none)
          (set-window-parameter editor 'tab-line-format '(:eval (traceforge-workbench--preview-line)))
          (set-window-parameter editor 'mode-line-format 'none))
        (let ((buffer (traceforge-wb-preview-right traceforge-workbench--preview)))
          (unless (eq buffer (window-buffer peer))
            (set-window-dedicated-p peer nil)
            (set-window-buffer peer buffer)
            (set-window-dedicated-p peer t))))
       (peer
        (when (window-live-p peer)
          (when (eq peer (selected-window)) (select-window editor))
          (set-window-parameter peer 'delete-window nil)
          (delete-window peer))
        (set-window-parameter editor 'tab-line-format (car traceforge-workbench--preview-formats))
        (set-window-parameter editor 'mode-line-format (cadr traceforge-workbench--preview-formats))
        (setq traceforge-workbench--peer nil traceforge-workbench--preview-formats nil))))))

(defun traceforge-workbench--focus-peer ()
  "原生分頁命令還原點擊前的視窗後，將焦點交給仍在顯示的右窗。"
  (remove-hook 'post-command-hook #'traceforge-workbench--focus-peer)
  (when (and (window-live-p traceforge-workbench--peer)
             (eq (window-buffer traceforge-workbench--editor) (traceforge-workbench--preview-left)))
    (select-window traceforge-workbench--peer)))

(defun traceforge-workbench--visit-preview ()
  "顯示已登記的預覽並聚焦右側。"
  (traceforge-workbench--finish-bar)
  (traceforge-workbench-focus)
  (set-window-buffer traceforge-workbench--editor (traceforge-workbench--preview-left))
  (traceforge-workbench--sync-notice)
  (traceforge-workbench--sync-preview)
  (select-window traceforge-workbench--peer)
  (when (eq this-command 'tab-line-select-tab)
    (add-hook 'post-command-hook #'traceforge-workbench--focus-peer))
  (force-mode-line-update t))

(defun traceforge-workbench--preview-killed ()
  "任一側被關閉時一併撤下預覽。"
  (when (traceforge-workbench--preview-uses-p (current-buffer))
    (save-current-buffer
      (traceforge-workbench-close-preview (traceforge-workbench--preview-left)))))

(defun traceforge-workbench--release-preview (page)
  "解除 PAGE 的監聽後通知擁有者，不干擾新分頁。"
  (dolist (buffer (list (traceforge-wb-preview-left page) (traceforge-wb-preview-right page)))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (remove-hook 'kill-buffer-hook #'traceforge-workbench--preview-killed t))))
  (condition-case err
      (funcall (traceforge-wb-preview-release page))
    ((error quit) (message "清理預覽失敗：%s" (error-message-string err)))))

(defun traceforge-workbench-close-preview (left)
  "只有 LEFT 仍代表目前預覽時才關閉它。"
  (when (and left (eq left (traceforge-workbench--preview-left)))
    (let ((page traceforge-workbench--preview))
      (remove-hook 'post-command-hook #'traceforge-workbench--focus-peer)
      (setq traceforge-workbench--preview nil)
      (unwind-protect
          (progn
            (traceforge-workbench--sync-preview)
            (when (and (not traceforge-workbench--stopping)
                       (eq left (window-buffer traceforge-workbench--editor)))
              (if-let* ((file (car (last (traceforge-workbench-tabs)))))
                  (traceforge-workbench--select file)
                (traceforge-workbench--welcome)))
            (force-mode-line-update t))
        (traceforge-workbench--release-preview page)))))

(defun traceforge-workbench-show-preview (title left right release)
  "顯示 TITLE 的 LEFT 和 RIGHT，預覽關閉或被取代時呼叫 RELEASE。"
  (let* ((old traceforge-workbench--preview)
         (same (and old (eq left (traceforge-wb-preview-left old))
                    (eq right (traceforge-wb-preview-right old)))))
    (unless (and (not traceforge-workbench--stopping) (traceforge-workbench-editor-window)
                 (stringp title) (not (string-blank-p title)) (not (string-match-p "[\r\n]" title))
                 (functionp release) (not (eq left right)))
      (user-error "無效的預覽分頁"))
    (dolist (buffer (list left right))
      (unless (and (buffer-live-p buffer) (not (buffer-file-name buffer))
                   (buffer-local-value 'buffer-read-only buffer)
                   (or same (and (traceforge-workbench--panel-p buffer)
                                 (not (get-buffer-window buffer t)))))
        (user-error "預覽需要未占用的唯讀緩衝區")))
    (unless (traceforge-workbench--preview-space-p) (user-error "左右預覽各需 20 個字元寬"))
    (if same
        (setf (traceforge-wb-preview-title old) (substring-no-properties title))
      (remove-hook 'post-command-hook #'traceforge-workbench--focus-peer)
      (setq traceforge-workbench--preview
            (make-traceforge-workbench-preview :title (substring-no-properties title)
                                               :left left :right right :release release))
      (dolist (buffer (list left right))
        (with-current-buffer buffer
          (add-hook 'kill-buffer-hook #'traceforge-workbench--preview-killed nil t))))
    (traceforge-workbench--visit-preview)
    (when (and old (not same)) (traceforge-workbench--release-preview old))))

(defvar traceforge-workbench--progress nil "狀態列目前的進度識別子與顯示文字。")

(defun traceforge-workbench--progress-button (id cancel)
  "建立只在 ID 仍有效時呼叫 CANCEL 的取消按鈕。"
  (let* ((click (lambda ()
                  (interactive)
                  (when (eq id (car traceforge-workbench--progress)) (funcall cancel))))
         (map (define-keymap "<mode-line> <down-mouse-1>" #'ignore
                             "<mode-line> <drag-mouse-1>" #'ignore
                             "<mode-line> <mouse-1>" click)))
    (propertize "取消" 'face 'traceforge-workbench-chrome 'mouse-face 'highlight
                'help-echo "取消目前工作" 'pointer 'hand 'keymap map)))

(defun traceforge-workbench-progress (text cancel)
  "在文件狀態列顯示單行 TEXT，點擊取消時呼叫無參數函式 CANCEL。
同時只接受一項工作。提供者在結束或取消時須呼叫回傳的無參數移除函式。"
  (unless (and (traceforge-workbench-editor-window) (not traceforge-workbench--stopping))
    (user-error "請先啟用工作台"))
  (traceforge-workbench--check-text text)
  (unless (functionp cancel) (user-error "需要取消函式"))
  (when traceforge-workbench--progress (user-error "狀態列已顯示進度"))
  (let* ((id (make-symbol "progress"))
         (label (string-replace "%" "%%" (substring-no-properties text)))
         (line (concat (traceforge-workbench--progress-button id cancel)
                       (propertize (concat "  ·  " label) 'face 'traceforge-workbench-chrome))))
    (setq traceforge-workbench--progress (cons id line))
    (force-mode-line-update t)
    (lambda ()
      (when (eq id (car traceforge-workbench--progress))
        (setq traceforge-workbench--progress nil)
        (force-mode-line-update t)))))

(defun traceforge-workbench--status ()
  "顯示路徑或進度、行列、換行方式、檔案編碼與縮排。"
  (let* ((path (string-replace "%" "%%" (file-relative-name buffer-file-name traceforge-workbench--root)))
         (coding buffer-file-coding-system)
         (eol (pcase (coding-system-eol-type coding) (0 "LF") (2 "CR") (_ "CRLF")))
         (name (if (eq (coding-system-base coding) 'undecided) "ASCII"
                 (upcase (symbol-name (coding-system-base coding))))))
    (concat (traceforge-workbench--space 12 31)
            (or (cdr traceforge-workbench--progress)
                (propertize (replace-regexp-in-string "/" "   ›   " path)
                            'face 'traceforge-workbench-chrome))
            (propertize " " 'display '(space :align-to (- right 39)))
            (propertize (format "%d:%d     %s     %s     %s   " (line-number-at-pos)
                                (1+ (current-column)) eol name
                                (if indent-tabs-mode "Tab" "Spaces"))
                        'face 'traceforge-workbench-chrome))))

(defun traceforge-workbench--tab-name (buffer _tabs)
  "以 BUFFER 的唯一緩衝區名稱標示檔案分頁。"
  (concat (traceforge-workbench--space 11 28)
          (propertize " " 'display (traceforge-workbench--icon (buffer-name buffer)))
          "  " (buffer-name buffer) "   "))

(defconst traceforge-workbench--locals
  '(mode-line-format tab-line-tabs-function tab-line-tab-name-function
    tab-line-close-tab-function tab-line-close-button-show tab-line-new-button-show
    tab-line-separator tab-line-mode display-line-numbers line-spacing
    hl-line-mode cursor-type truncate-lines)
  "工作台會調整的緩衝區顯示設定。")

(defun traceforge-workbench--tab-changed (window)
  "原生分頁直接切換 WINDOW 的緩衝區時，同步最近紀錄。"
  (when (and (eq window traceforge-workbench--editor)
             (memq (window-buffer window) traceforge-workbench--tabs))
    (with-current-buffer (window-buffer window)
      (setq traceforge-workbench--temporary nil)
      (when (and buffer-file-name
                 (or traceforge-workbench--deferred
                     (not (equal buffer-file-name (caar traceforge-workbench--history)))))
        (traceforge-workbench--remember)))))

(defun traceforge-workbench--edited (&rest _)
  "記下分頁的第一次編輯。復原、儲存或關閉分頁不清除紀錄。"
  (when-let* ((baseline traceforge-workbench--baseline)
              (_ (not (traceforge-workbench--reverting-p)))
              (_ (/= baseline (buffer-chars-modified-tick)))
              (path buffer-file-name)
              (entry (or traceforge-workbench--deferred
                         (assoc-string path traceforge-workbench--history t))))
    (setcdr entry t)
    (setq traceforge-workbench--baseline nil)))

(defun traceforge-workbench--context-key (command)
  "只在中央編輯窗格處理右鍵 COMMAND，其他窗格沿用原繫結。"
  (unless (and (mouse-event-p last-input-event)
               (eq (event-basic-type last-input-event) 'mouse-3)
               (not (eq (posn-window (event-start last-input-event)) traceforge-workbench--editor)))
    command))

(define-minor-mode traceforge-workbench--context-mode
  "在工作台分頁啟用編輯器右鍵選單。"
  :keymap (define-keymap "<mouse-3>" '(menu-item "" traceforge-workbench-context-menu
                                       :filter traceforge-workbench--context-key)))

(defvar-local traceforge-workbench--indent nil "上次自動選擇的 tabs 或 spaces，未接管時為 nil。")

(defun traceforge-workbench--indent-score ()
  "依本行的第一個字元計算 Tab 與空格的票差，略過空白行與星號開頭的行。"
  (let ((first (char-after)))
    (skip-chars-forward " \t")
    (cond ((or (eolp) (eq (char-after) ?*)) 0)
          ((eq first ?\t) 1)
          ((eq first ?\s) -1)
          (t 0))))

(defun traceforge-workbench-tabs-indent-p ()
  "目前文件全文的前 500 行以 Tab 開頭的縮排行較多時回傳 t。"
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (let ((score 0))
        (cl-loop repeat 500 until (eobp) do
                 (cl-incf score (traceforge-workbench--indent-score))
                 (forward-line 1))
        (> score 0)))))

(defun traceforge-workbench-update-indent ()
  "依目前 Java 分頁的內容更新自動縮排方式。外部改過設定後不再接管。"
  (when (and (eq major-mode 'java-mode) traceforge-workbench--saved traceforge-workbench--indent)
    (if (not (eq traceforge-workbench--indent (if indent-tabs-mode 'tabs 'spaces)))
        (setq traceforge-workbench--indent nil)
      (setq-local indent-tabs-mode (traceforge-workbench-tabs-indent-p)
                  traceforge-workbench--indent (if indent-tabs-mode 'tabs 'spaces)))))

(defun traceforge-workbench--java-indent ()
  "套用 Java 分頁預設值，保留開啟前已有的區域設定。"
  (unless (local-variable-p 'tab-width) (setq-local tab-width 4))
  (unless (local-variable-p 'indent-tabs-mode)
    (setq traceforge-workbench--indent (if indent-tabs-mode 'tabs 'spaces))
    (traceforge-workbench-update-indent)))

(defun traceforge-workbench--decorate ()
  "讓目前檔案顯示分頁、行號與狀態列。"
  (unless traceforge-workbench--saved
    (setq traceforge-workbench--saved
          (mapcar (lambda (name) (list name (local-variable-p name) (symbol-value name)))
                  (if (eq major-mode 'java-mode)
                      (append '(tab-width indent-tabs-mode) traceforge-workbench--locals)
                    traceforge-workbench--locals)))
    (when (eq major-mode 'java-mode) (traceforge-workbench--java-indent))
    (setq-local mode-line-format '((:eval (traceforge-workbench--status)))
                tab-line-tabs-function #'traceforge-workbench--visible-tabs
                tab-line-tab-name-function #'traceforge-workbench--tab-name
                tab-line-close-tab-function #'traceforge-workbench-close
                tab-line-close-button-show t tab-line-new-button-show nil
                tab-line-separator (traceforge-workbench--space 4 42) display-line-numbers t cursor-type '(bar . 3)
                line-spacing (traceforge-workbench--px 6) truncate-lines t)
    (traceforge-workbench--context-mode 1)
    (add-hook 'after-change-functions #'traceforge-workbench--edited nil t)
    (add-hook 'window-buffer-change-functions #'traceforge-workbench--tab-changed nil t)
    (tab-line-mode 1)
    (hl-line-mode 1)))

(defun traceforge-workbench--rebind ()
  "重建目前分頁的顯示與編輯監聽，保持最近順序。"
  (when (and buffer-file-name (memq (current-buffer) traceforge-workbench--tabs))
    (setq traceforge-workbench--temporary nil)
    (if traceforge-workbench--saved
        (traceforge-workbench-update-indent)
      (traceforge-workbench--decorate))
    (traceforge-workbench--reset-baseline
     (assoc-string buffer-file-name traceforge-workbench--history t))
    (when (and (eq (current-buffer) traceforge-workbench--bar-file)
               (window-live-p traceforge-workbench--editor)
               (eq (current-buffer) (window-buffer traceforge-workbench--editor)))
      (traceforge-workbench--notify-bar (current-buffer)))))

(defun traceforge-workbench--mode-changed ()
  "切換主模式時重建分頁。重新讀檔時只在整份文件就緒後重建一次。"
  (unless (traceforge-workbench--reverting-p)
    (traceforge-workbench--rebind)))

(defun traceforge-workbench--path-changed ()
  "分頁更名後恢復主模式重設的顯示與監聽，改用新路徑記錄。"
  (when (and buffer-file-name (memq (current-buffer) traceforge-workbench--tabs))
    (traceforge-workbench--decorate)
    (traceforge-workbench--remember)))

(defun traceforge-workbench--restore-file (buffer)
  "還原 BUFFER 的原生顯示設定，不更動內容。"
  (with-current-buffer buffer
    (when traceforge-workbench--saved
      (kill-local-variable 'traceforge-workbench--temporary)
      (kill-local-variable 'traceforge-workbench--deferred)
      (kill-local-variable 'traceforge-workbench--baseline)
      (traceforge-workbench--context-mode -1)
      (remove-hook 'after-change-functions #'traceforge-workbench--edited t)
      (remove-hook 'window-buffer-change-functions #'traceforge-workbench--tab-changed t)
      (tab-line-mode (if (caddr (assq 'tab-line-mode traceforge-workbench--saved)) 1 -1))
      (hl-line-mode (if (caddr (assq 'hl-line-mode traceforge-workbench--saved)) 1 -1))
      (pcase-dolist (`(,name ,local ,value) traceforge-workbench--saved)
        (if local (set (make-local-variable name) value) (kill-local-variable name)))
      (kill-local-variable 'traceforge-workbench--indent)
      (setq traceforge-workbench--saved nil))))

(defun traceforge-workbench--select (buffer)
  "在中央開啟 BUFFER，已存在的分頁維持位置。"
  (traceforge-workbench-focus)
  (let ((previous (window-buffer traceforge-workbench--editor)))
    (switch-to-buffer buffer)
    (traceforge-workbench--sync-preview)
    (traceforge-workbench--sync-notice)
    (unless (memq buffer traceforge-workbench--tabs)
      (let* ((tabs (traceforge-workbench-tabs))
             (anchor (or (memq previous tabs) (last tabs))))
        (if anchor (push buffer (cdr anchor)) (push buffer tabs))
        (setq traceforge-workbench--tabs tabs)))
    (traceforge-workbench--decorate)
    (traceforge-workbench--remember)
    (when (and traceforge-workbench--bar-file
               (or (not (eq buffer previous)) (not (eq buffer traceforge-workbench--bar-file))))
      (setq traceforge-workbench--bar-file buffer)
      (traceforge-workbench--notify-bar buffer)))
  (force-mode-line-update t))

(defun traceforge-workbench--background-file-p (file)
  "核對已經過路徑檢查的 FILE 仍在目前工作台且能讀寫。"
  (and traceforge-workbench--previous (not traceforge-workbench--stopping)
       (window-live-p traceforge-workbench--editor)
       (stringp file) (string-prefix-p traceforge-workbench--root file t)
       (not (string-match-p (rx (or "//" (any "\\:") (seq (any ". ") "/"))) file 3))
       (not (file-remote-p file)) (file-regular-p file)
       (file-readable-p file) (file-writable-p file)))

(defun traceforge-workbench--discard-open (file before)
  "撤銷失敗的同步開檔，只處理 BEFORE 沒有且正在開啟 FILE 的緩衝區。"
  (when-let* ((buffer (seq-find
                       (lambda (item)
                         (when-let* (((not (memq item before)))
                                     (name (buffer-file-name item)))
                           (string-equal-ignore-case name file)))
                       (buffer-list))))
    (setq traceforge-workbench--tabs (delq buffer traceforge-workbench--tabs))
    (with-current-buffer buffer
      (let ((kill-buffer-query-functions nil))
        (set-buffer-modified-p nil)
        (kill-buffer buffer)))))

(defun traceforge-workbench--append-background (file)
  "暫開 FILE 於最右側，失敗或中斷時撤銷本次新建的分頁。"
  (let ((enable-local-variables nil) (enable-dir-local-variables nil) (enable-local-eval nil)
        (before (buffer-list)) handle)
    (unwind-protect
        (with-current-buffer (find-file-noselect file)
          (when (or (memq (current-buffer) before) buffer-read-only
                    (not (and buffer-file-name (string-equal-ignore-case buffer-file-name file)))
                    (not (traceforge-workbench--background-file-p file)))
            (user-error "檔案無法用於背景編輯"))
          (traceforge-workbench--decorate)
          (setq traceforge-workbench--deferred (list (copy-sequence buffer-file-name)))
          (traceforge-workbench--reset-baseline traceforge-workbench--deferred)
          (setq traceforge-workbench--temporary
                (cons (copy-sequence buffer-file-name) traceforge-workbench--baseline)
                traceforge-workbench--tabs (append (traceforge-workbench-tabs) (list (current-buffer))))
          (force-mode-line-update t)
          (setq handle (cons (current-buffer) traceforge-workbench--temporary)))
      (unless handle (traceforge-workbench--discard-open file before)))))

(defun traceforge-workbench--background-tab (file)
  "沿用已開啟的 FILE 分頁，只讓新分頁取得清理資格。"
  (let ((existing (find-buffer-visiting file)))
    (cond ((not existing) (traceforge-workbench--append-background file))
          ((and (memq existing traceforge-workbench--tabs)
                (string-equal-ignore-case (buffer-file-name existing) file))
           (list existing))
          (t (user-error "檔案已由其他緩衝區開啟")))))

(defun traceforge-workbench-open-background (file)
  "背景開啟 FILE，回傳緩衝區與暫開識別物件的配對。
呼叫端須先核准信任和每個路徑區段，並傳入以正斜線分隔的完整檔名。"
  (let ((inhibit-interaction t) (use-dialog-box nil))
    (condition-case err
        (save-window-excursion
          (unless (traceforge-workbench--background-file-p file)
            (user-error "工作台無法讀寫檔案"))
          (traceforge-workbench--background-tab file))
      (error (user-error "無法在背景開啟 %s。%s" file (error-message-string err))))))

(defun traceforge-workbench--untouched-p (token)
  "檢查目前分頁是否仍由 TOKEN 暫開且未被顯示或改動。"
  (and token (eq token traceforge-workbench--temporary)
       (memq (current-buffer) traceforge-workbench--tabs)
       (not (get-buffer-window (current-buffer) t))
       (not (buffer-modified-p)) (equal buffer-file-name (car token))
       (= (buffer-chars-modified-tick) (cdr token))))

(defun traceforge-workbench-release-background (handle)
  "嘗試清理背景開檔結果 HANDLE。只在安靜關閉原暫開分頁時回傳 t。"
  (when-let* ((buffer (car-safe handle))
              ((buffer-live-p buffer))
              (inhibit-interaction t))
    (let ((use-dialog-box nil))
      (with-current-buffer buffer
        (when (and (traceforge-workbench--untouched-p (cdr handle))
                   (condition-case nil (save-window-excursion (kill-buffer buffer))
                     (error nil)))
          (setq traceforge-workbench--tabs (delq buffer traceforge-workbench--tabs))
          (force-mode-line-update t)
          t)))))

(defun traceforge-workbench-open (file)
  "開啟現有的本機 FILE，檔案不存在時保留目前畫面。"
  (interactive "fOpen File ")
  (when (or (file-remote-p file) (not (file-regular-p file)) (not (file-readable-p file)))
    (user-error "無法開啟檔案 %s" file))
  (traceforge-workbench--select (find-file-noselect file)))

(define-derived-mode traceforge-workbench-welcome-mode special-mode "TraceForge"
  "當沒有檔案分頁時顯示操作提示。"
  (traceforge-workbench--protect-tool)
  (setq-local default-directory traceforge-workbench--root
              cursor-type nil mode-line-format nil))

(defun traceforge-workbench--welcome ()
  "在編輯區顯示實際可用的操作。"
  (traceforge-workbench--finish-bar)
  (traceforge-workbench-focus)
  (let ((welcome (or (seq-find (lambda (buf)
                                 (and (buffer-live-p buf)
                                      (eq (buffer-local-value 'major-mode buf)
                                          'traceforge-workbench-welcome-mode)))
                               traceforge-workbench--buffers)
                     (traceforge-workbench--tool "*TraceForge Home*"))))
    (switch-to-buffer welcome)
    (traceforge-workbench--sync-preview)
    (traceforge-workbench--sync-notice)
    (traceforge-workbench-welcome-mode)
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (make-string (max 1 (- (/ (window-body-height) 2) 2)) ?\n))
      (insert (propertize " " 'display '(space :align-to (- center 10)))
              (propertize "Project     Alt+1" 'face 'shadow))
      (goto-char (point-min)))))

(defun traceforge-workbench--decision (buffer)
  "以原生對話框詢問是否儲存 BUFFER，關閉對話框視為取消。"
  (condition-case nil
      (or (x-popup-dialog (selected-frame)
                          (list (format "儲存 %s 的變更？" (buffer-name buffer))
                                '("儲存" . save) '("捨棄" . discard) '("取消" . cancel)))
          'cancel)
    (quit 'cancel)))

(defun traceforge-workbench--kill-file (buffer)
  "完整處理儲存決定，確定可關閉才移除 BUFFER。"
  (with-current-buffer buffer
    (let ((decision (if (buffer-modified-p) (traceforge-workbench--decision buffer) 'clean)))
      (when (eq decision 'save)
        (save-buffer)
        (when (buffer-modified-p) (user-error "檔案尚未儲存")))
      (when (memq decision '(clean save discard))
        (let ((modified (buffer-modified-p)))
          (unwind-protect
              (progn
                (when (eq decision 'discard) (set-buffer-modified-p nil))
                (kill-buffer buffer))
            (when (and modified (buffer-live-p buffer))
              (with-current-buffer buffer (set-buffer-modified-p t)))))))))

(defun traceforge-workbench--visit-tab (buffer)
  "從分頁列或快捷鍵切換到 BUFFER。"
  (cond ((eq buffer (traceforge-workbench--preview-left))
         (unless (traceforge-workbench--preview-space-p) (user-error "左右預覽各需 20 個字元寬"))
         (traceforge-workbench--visit-preview))
        ((memq buffer (traceforge-workbench-tabs)) (traceforge-workbench--select buffer))))

(defun traceforge-workbench-close (&optional buffer)
  "關閉 BUFFER 分頁，省略時關閉中央顯示的分頁。"
  (interactive)
  (let* ((current (window-buffer traceforge-workbench--editor))
         (target (or buffer current))
         (tabs (traceforge-workbench-tabs))
         (index (cl-position target tabs))
         (next (and index (nth (if (zerop index) 1 (1- index)) tabs))))
    (cond
     ((traceforge-workbench--preview-uses-p target)
      (traceforge-workbench-close-preview (traceforge-workbench--preview-left)))
     ((and index (traceforge-workbench--kill-file target))
      (setq traceforge-workbench--tabs (delq target tabs))
      (when (eq target current)
        (cond (next (traceforge-workbench--select next))
              ((and traceforge-workbench--preview (traceforge-workbench--preview-space-p))
               (traceforge-workbench--visit-preview))
              (t (traceforge-workbench--welcome))))
      (force-mode-line-update t)))))

(defun traceforge-workbench--move (offset)
  "依 OFFSET 切換分頁，到端點時循環。"
  (let* ((tabs (traceforge-workbench--all-tabs))
         (pos (cl-position (window-buffer traceforge-workbench--editor) tabs)))
    (cond (pos (traceforge-workbench--visit-tab (nth (mod (+ pos offset) (length tabs)) tabs)))
          (traceforge-workbench--preview (traceforge-workbench--visit-tab (traceforge-workbench--preview-left))))))

(defun traceforge-workbench-next ()
  "切換至下一個檔案分頁。"
  (interactive)
  (traceforge-workbench--move 1))

(defun traceforge-workbench-previous ()
  "切換至前一個檔案分頁。"
  (interactive)
  (traceforge-workbench--move -1))

(defun traceforge-workbench--entry-command (entry)
  "建立 ENTRY 的滑鼠操作，按已顯示的入口只會收合。"
  (lambda ()
    (interactive)
    (if (traceforge-workbench--displayed-p (car entry))
        (traceforge-workbench--hide-extension)
      (traceforge-actions-execute (nth 2 entry)))))

(defconst traceforge-workbench--rail-step 40 "每個入口的邏輯高度。")

(defun traceforge-workbench--rail-item (icon label command)
  "在側欄加入 ICON，提示為 LABEL，按一下執行 COMMAND。"
  (let ((map (make-sparse-keymap))
        (face (get-text-property 0 'face icon)))
    (define-key map [mouse-1] command)
    (insert (if face (traceforge-workbench--space 5 30) (traceforge-workbench--space 10 traceforge-workbench--rail-step)))
    (insert (propertize icon 'face (or face 'traceforge-workbench-symbol)
                        'mouse-face 'highlight
                        'keymap map 'rear-nonsticky t 'help-echo label))))

(defconst traceforge-workbench--recent-id "RecentFiles" "最近檔案動作識別碼。")

(defun traceforge-workbench--recent-label ()
  "依動作表顯示最近檔案或目前開啟的分頁。"
  (if (assoc traceforge-workbench--recent-id (traceforge-actions-catalog))
      "Recent Files" "Open Files"))

(defun traceforge-workbench--bottom-click (id)
  "以滑鼠切換 ID 對應的下方工具。"
  (if (and (equal id traceforge-workbench--bottom-id) (traceforge-workbench--bottom-valid-p))
      (traceforge-workbench-hide-bottom id)
    (traceforge-actions-execute id)))

(defvar traceforge-workbench--rail-snapshot nil "左側入口最近一次繪製時的高度、工具、焦點與主題。")

(defun traceforge-workbench--rail-state (window)
  "依 WINDOW 所在主視窗取得高度、主題和下方與左側工具的焦點狀態。"
  (let ((selected (frame-selected-window (window-frame window)))
        (tool (traceforge-workbench--visible-tool)))
    (list (window-pixel-height window)
          (plist-get (traceforge-appearance-current) :theme)
          (and (traceforge-workbench--bottom-valid-p)
               (cons traceforge-workbench--bottom-id (and (assq selected traceforge-workbench--bottom-panes) t)))
          (and (consp tool) (cons (cdr tool) (traceforge-workbench--side-focus-p selected))))))

(defun traceforge-workbench--update-rail (window)
  "只在左側 WINDOW 的入口位置、焦點或主題變更時重畫。"
  (when (and (eq window traceforge-workbench--left)
             (or traceforge-workbench--left-entries traceforge-workbench--bottom-entries)
             (not (equal (traceforge-workbench--rail-state window) traceforge-workbench--rail-snapshot)))
    (traceforge-workbench--fill-rail window 'left (traceforge-plugins-tools))))

(defun traceforge-workbench--bottom-changed (frame)
  "FRAME 內切換文件、焦點或大小時，同步文件提示與左側入口。"
  (let ((editor traceforge-workbench--editor) (row (car traceforge-workbench--bar)))
    (when (and traceforge-workbench--notice (window-live-p editor) (eq frame (window-frame editor)))
      ;; 重繪中的視窗變更掛鉤無法重新量測主欄。等重繪結束後，依當時的文件同步。
      (cond
       ((not (window-live-p row)) (traceforge-workbench--sync-notice))
       ((not (eq (window-parameter row 'header-line-format)
                 (if (buffer-file-name (window-buffer editor)) (cdr traceforge-workbench--notice) 'none)))
        (run-at-time 0 nil #'traceforge-workbench--sync-notice)))))
  (let ((left traceforge-workbench--left))
    (when (and (window-live-p left) (eq frame (window-frame left)))
      (traceforge-workbench--update-rail left))))

(defun traceforge-workbench--tool-icon (id icon state)
  "依工具 ID 和 STATE 的焦點狀態設定 ICON 底色。"
  (if (not (equal id (car state))) icon
    (let* ((active (cdr state))
           (color (cond (active "#3576ec")
                        ((equal (cadr traceforge-workbench--rail-snapshot) "Islands Light") "#cfd1d5")
                        (t "#47494c")))
           (face `(:inherit traceforge-workbench-symbol :background ,color
                    :box (:line-width ,(traceforge-workbench--px 4) :color ,color))))
      (when active (setq face (plist-put face :foreground "#ffffff")))
      (propertize icon 'face face))))

(defun traceforge-workbench--bottom-icons (window)
  "在左側 WINDOW 下方排列工具入口，空間不足時緊接其他圖示。"
  (let* ((count (+ (count-lines (point-min) (point-max)) (length traceforge-workbench--bottom-entries)))
         (gap (- (window-pixel-height window) (* count (traceforge-workbench--px traceforge-workbench--rail-step))
                 (traceforge-workbench--px 6))))
    (when (and traceforge-workbench--bottom-entries (> gap (frame-char-height (window-frame window))))
      (insert "\n" (propertize " " 'display `(space :height (,gap))))))
  (pcase-dolist (`(,id ,name ,icon) traceforge-workbench--bottom-entries)
    (insert "\n")
    (traceforge-workbench--rail-item
     (traceforge-workbench--tool-icon id icon (nth 2 traceforge-workbench--rail-snapshot)) name
     (lambda () (interactive) (traceforge-workbench--bottom-click id)))))

(defun traceforge-workbench--left-icons (window)
  "先畫 WINDOW 的 Project，再依登記順序畫內建左側工具。"
  (setq traceforge-workbench--rail-snapshot (traceforge-workbench--rail-state window))
  (traceforge-workbench--rail-item "\ue8b7" "Project" #'traceforge-workbench--project-button)
  (pcase-dolist (`(,id ,name ,icon) traceforge-workbench--left-entries)
    (insert "\n")
    (traceforge-workbench--rail-item
     (traceforge-workbench--tool-icon id icon (nth 3 traceforge-workbench--rail-snapshot)) name
     (lambda ()
       (interactive)
       (if (traceforge-workbench--displayed-p (cons 'left id))
           (traceforge-workbench-hide-left id)
         (traceforge-actions-execute id))))))

(defun traceforge-workbench--draw-rail (window side tools)
  "依 WINDOW 尺寸在目前緩衝區繪製 SIDE 側的入口及 TOOLS。"
  (let ((inhibit-read-only t))
    (erase-buffer)
    (if (eq side 'left)
        (traceforge-workbench--left-icons window)
      (traceforge-workbench--rail-item "\ue8a5" (traceforge-workbench--recent-label) #'traceforge-workbench--recent))
    (dolist (entry tools)
      (when (eq (nth 1 entry) side)
        (insert "\n")
        (traceforge-workbench--rail-item "\ue943" (car entry) (traceforge-workbench--entry-command entry))))
    (when (eq side 'left) (traceforge-workbench--bottom-icons window))
    (goto-char (point-min))))

(defun traceforge-workbench--fill-rail (window side tools)
  "只在 WINDOW 原有的工具緩衝區更新 SIDE 側的入口及 TOOLS。"
  (let ((buffer (window-parameter window 'traceforge-buffer)))
    (when (and (buffer-live-p buffer) (memq buffer traceforge-workbench--buffers))
      (with-current-buffer buffer
        (traceforge-workbench--draw-rail window side tools)))))

(defun traceforge-workbench-refresh-tools ()
  "更新擴充入口。"
  (let ((tools (traceforge-plugins-tools)))
    (traceforge-workbench--fill-rail traceforge-workbench--left 'left tools)
    (traceforge-workbench--fill-rail traceforge-workbench--right 'right tools)))

(defun traceforge-workbench--visible-tool ()
  "取得目前正確顯示的工具識別值，擴充使用名稱，內建工具使用帶類別的動作識別碼。"
  (let ((window traceforge-workbench--extension))
    (and (window-live-p window)
         (eq (window-buffer window) (window-parameter window 'traceforge-buffer))
         (window-parameter window 'traceforge-tool))))

(defun traceforge-workbench--displayed-p (key)
  "判斷 KEY 是否仍顯示原工具。"
  (equal key (traceforge-workbench--visible-tool)))

(defun traceforge-workbench--side-focus-p (window)
  "WINDOW 是否位於目前的側欄工具。"
  (or (eq window traceforge-workbench--extension)
      (and traceforge-workbench--stack (eq window (traceforge-wb-stack-window traceforge-workbench--stack)))))

(defun traceforge-workbench--side-uses-p (buffer)
  "側欄工具是否正在顯示 BUFFER。"
  (let ((main traceforge-workbench--extension)
        (lower (and traceforge-workbench--stack (traceforge-wb-stack-window traceforge-workbench--stack))))
    (or (and (window-live-p main) (eq buffer (window-buffer main)))
        (and (window-live-p lower) (eq buffer (window-buffer lower))))))

(defun traceforge-workbench--unstack (&optional keep)
  "解除左側兩份內容的監聽，KEEP 非空時保留下窗格供重用。"
  (when-let* ((stack traceforge-workbench--stack))
    (setq traceforge-workbench--stack nil)
    (dolist (buffer (list (traceforge-wb-stack-main stack) (traceforge-wb-stack-lower stack)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (remove-hook 'kill-buffer-hook #'traceforge-workbench--left-killed t))))
    (let ((window (traceforge-wb-stack-window stack)))
      (when (and (not keep) (window-live-p window)) (delete-window window)))))

(defun traceforge-workbench--hide-extension (&optional preserve)
  "隱藏工具但保留內容，PRESERVE 表示不移動其他區域的焦點。"
  (when (or (not preserve) (traceforge-workbench--side-focus-p (selected-window)))
    (traceforge-workbench-focus))
  (traceforge-workbench--unstack)
  (when (window-live-p traceforge-workbench--extension)
    (delete-window traceforge-workbench--extension))
  (setq traceforge-workbench--extension nil))

(defun traceforge-workbench--left-killed ()
  "主內容消失時收合整組，附加內容消失時只移除下窗格。"
  (when-let* ((stack traceforge-workbench--stack)
              ((memq (current-buffer) (list (traceforge-wb-stack-main stack) (traceforge-wb-stack-lower stack)))))
    (save-current-buffer
      (if (or (eq (current-buffer) (traceforge-wb-stack-main stack))
              (not (window-live-p traceforge-workbench--extension)))
          (traceforge-workbench--hide-extension t)
        (when (eq (selected-window) (traceforge-wb-stack-window stack))
          (select-window traceforge-workbench--extension))
        (setf (traceforge-wb-stack-lower stack) nil)
        (when-let* ((window (traceforge-wb-stack-window stack)))
          (setf (traceforge-wb-stack-window stack) nil)
          (when (window-live-p window) (delete-window window)))))))

(defun traceforge-workbench--column ()
  "取得包含編輯器與輸入列的整欄，讓左右工具窗占滿高度。"
  (let ((row (seq-find #'window-live-p traceforge-workbench--bar)))
    (cond (row (window-parent row))
          ((window-live-p traceforge-workbench--peer) (window-parent traceforge-workbench--editor))
          (t traceforge-workbench--editor))))

(defun traceforge-workbench--tool-window (side)
  "於編輯區 SIDE 建立擴充工具窗，左側與 Project 共用位置。"
  (traceforge-workbench--hide-extension)
  (when (eq side 'left) (traceforge-workbench--hide-project))
  (let ((width (min (traceforge-workbench--px 315)
                    (floor (* 0.43 (window-pixel-width (traceforge-workbench--column)))))))
    (split-window (traceforge-workbench--column) (- width) side t)))

(defun traceforge-workbench-toggle-tool (name buffer)
  "透過快捷鍵切換工具 NAME 的 BUFFER。"
  (if (and (traceforge-workbench--displayed-p name)
           (eq (selected-window) traceforge-workbench--extension)
           (eq (current-buffer) buffer)
           (assoc name (traceforge-plugins-tools)))
      (traceforge-workbench--hide-extension)
    (traceforge-workbench-show-tool name buffer)))

(defun traceforge-workbench-show-tool (name buffer)
  "以工具 NAME 顯示 BUFFER。"
  (unless (and (window-live-p traceforge-workbench--editor)
               (assoc name (traceforge-plugins-tools)) (buffer-live-p buffer)
               (not (traceforge-workbench--preview-uses-p buffer))
               (not (traceforge-workbench--bottom-uses-p buffer)))
    (user-error "找不到工具或緩衝區 %s" name))
  (traceforge-workbench--show-side name (assoc name (traceforge-plugins-tools)) buffer))

(defun traceforge-workbench--show-side (key entry buffer)
  "依 KEY 重用或建立 ENTRY 的側欄，以 BUFFER 顯示內容。"
  (let* ((name (car entry))
         (side (cadr entry))
         (window (if (traceforge-workbench--displayed-p key)
                     traceforge-workbench--extension
                   (traceforge-workbench--tool-window side))))
    (setq traceforge-workbench--extension window)
    (set-window-dedicated-p window nil)
    (set-window-buffer window buffer)
    (set-window-dedicated-p window t)
    (set-window-parameter window 'mode-line-format 'none)
    (set-window-parameter window 'tab-line-format
                          (list (traceforge-workbench--space 12 42)
                                (propertize (string-replace "%" "%%" name)
                                            'face 'traceforge-workbench-chrome)))
    (set-window-parameter window 'traceforge-tool key)
    (set-window-parameter window 'traceforge-buffer buffer)
    (set-window-parameter window 'traceforge-side side)
    (select-window window)))

(defun traceforge-workbench--hide-project ()
  "收合 Project 並將焦點交回編輯區。"
  (traceforge-workbench-focus)
  (when (window-live-p traceforge-workbench--project)
    (delete-window traceforge-workbench--project))
  (setq traceforge-workbench--project nil))

(defun traceforge-workbench--resize (frame)
  "主視窗 FRAME 寬度改變時重新配置側欄，保留使用者在同一尺寸下的拖曳。"
  (let ((project traceforge-workbench--project)
        (editor traceforge-workbench--editor))
    (when (and (window-live-p project) (window-live-p editor)
               (eq frame (window-frame editor))
               (not (equal (frame-pixel-width frame) traceforge-workbench--width)))
      (setq traceforge-workbench--width (frame-pixel-width frame))
      (let* ((current (window-pixel-width project))
             (area (+ current (window-pixel-width (traceforge-workbench--column))))
             (width (min (traceforge-workbench--px 315) (floor (* 0.43 area)))))
        (adjust-window-trailing-edge project (- width current) t t)))))

(defun traceforge-workbench--show-project ()
  "在主區左側顯示 Project，狹窄視窗仍留出編輯空間。"
  (when (or traceforge-workbench--stack
            (and (window-live-p traceforge-workbench--extension)
                 (eq 'left (window-parameter traceforge-workbench--extension 'traceforge-side))))
    (traceforge-workbench--hide-extension))
  (unless (window-live-p traceforge-workbench--project)
    (let* ((width (min (traceforge-workbench--px 315)
                       (floor (* 0.43 (window-pixel-width (traceforge-workbench--column))))))
           (window (split-window (traceforge-workbench--column) (- width) 'left t)))
      (setq traceforge-workbench--project window)
      (set-window-buffer window traceforge-workbench--tree)
      (set-window-dedicated-p window t)
      (set-window-fringes window 0 0)
      (set-window-parameter window 'no-other-window t)))
  (select-window traceforge-workbench--project))

(defun traceforge-workbench-project ()
  "從其他區域聚焦 Project，再按一次則收合。"
  (interactive)
  (if (eq (selected-window) traceforge-workbench--project)
      (traceforge-workbench--hide-project)
    (traceforge-workbench--show-project)))

(defun traceforge-workbench-hide ()
  "收合目前的工具視窗。"
  (interactive)
  (cond ((assq (selected-window) traceforge-workbench--bottom-panes)
         (traceforge-workbench-hide-bottom traceforge-workbench--bottom-id))
        ((traceforge-workbench--side-focus-p (selected-window))
         (traceforge-workbench--hide-extension))
        ((eq (selected-window) traceforge-workbench--project)
         (traceforge-workbench--hide-project))))

(defun traceforge-workbench--project-button ()
  "點擊左側入口切換專案樹可見性。"
  (interactive)
  (if (window-live-p traceforge-workbench--project)
      (traceforge-workbench--hide-project)
    (traceforge-workbench--show-project)))

(defun traceforge-workbench--recent ()
  "開啟最近檔案，沒有註冊動作時仍可切換現有分頁。"
  (interactive)
  (if (assoc traceforge-workbench--recent-id (traceforge-actions-catalog))
      (traceforge-actions-execute traceforge-workbench--recent-id)
    (traceforge-workbench--open-files)))

(defun traceforge-workbench--open-files ()
  "從工作台開啟的檔案中選取分頁。"
  (traceforge-workbench-focus)
  (let ((choices (mapcar #'buffer-name (traceforge-workbench-tabs))))
    (unless choices (user-error "沒有開啟的檔案"))
    (traceforge-workbench--select (get-buffer (completing-read "Open Files   " choices nil t)))))

(defun traceforge-workbench--save ()
  "透過動作表執行儲存全部。"
  (interactive)
  (traceforge-actions-execute "SaveAll"))

(defconst traceforge-workbench--search-id "SearchEverywhere" "全域搜尋動作識別碼。")
(defconst traceforge-workbench--search-label "Search Everywhere" "全域搜尋入口文字。")

(defun traceforge-workbench--search ()
  "從頂欄或選單進入全域搜尋。"
  (interactive)
  (traceforge-actions-execute traceforge-workbench--search-id))

(defun traceforge-workbench--search-available-p ()
  "全域搜尋動作已註冊時才顯示入口。"
  (assoc traceforge-workbench--search-id (traceforge-actions-catalog)))

(defconst traceforge-workbench--settings-id "ShowSettings" "設定視窗的動作識別碼。")

(defun traceforge-workbench--settings ()
  "從主選單或工具列開啟設定。"
  (interactive)
  (traceforge-actions-execute traceforge-workbench--settings-id))

(defun traceforge-workbench--settings-available-p ()
  "設定動作已註冊時才顯示入口。"
  (assoc traceforge-workbench--settings-id (traceforge-actions-catalog)))

(defconst traceforge-workbench--navigate
  '(("Back" . "Back") ("Forward" . "Forward")
    ("GotoNextError" . "Next Highlighted Error") ("GotoPreviousError" . "Previous Highlighted Error")
    ("GotoDeclaration" . "Declaration or Usages")
    ("GotoImplementation" . "Implementation(s)") ("GotoTypeDeclaration" . "Type Declaration"))
  "依選單順序列出動作與導覽標籤。")

(defun traceforge-workbench--menu-item (label command &optional id)
  "建立 LABEL 的選單項目，執行 COMMAND，並顯示 ID 的第一組快捷鍵。"
  (let ((key (and id (assoc id (traceforge-actions-catalog)) (car (traceforge-actions-keys id)))))
    (list 'menu-item label command :keys (if key (traceforge-actions-key-name key) ""))))

(defun traceforge-workbench--menu-map (items)
  "依 ITEMS 的順序建立原生選單，讓同名項目也有獨立的事件。"
  ;; define-key 會合併同名的未駐留符號，改用群組內的序號。
  (let ((map (make-sparse-keymap)) (index 0))
    (dolist (item (reverse items) map)
      (when item
        (let ((event (intern (format "traceforge-menu-%d" (cl-incf index)))))
          (define-key map (vector event) item))))))

(defun traceforge-workbench--submenu (label items)
  "有可選的 ITEMS 時才建立 LABEL 子選單。"
  (when (seq-some #'identity items)
    (list 'menu-item label (traceforge-workbench--menu-map items))))

(defun traceforge-workbench--action-item (id label)
  "若 ID 已註冊，建立以 LABEL 顯示並透過動作表執行的項目。"
  (when (assoc id (traceforge-actions-catalog))
    (traceforge-workbench--menu-item
     label (lambda () (interactive) (traceforge-actions-execute id)) id)))

(defun traceforge-workbench--action-menu (title entries)
  "用 TITLE 和 ENTRIES 建立選單群組，只顯示已註冊的動作。"
  (traceforge-workbench--submenu
   title (mapcar (lambda (entry) (traceforge-workbench--action-item (car entry) (cdr entry)))
                 entries)))

(defun traceforge-workbench--file-menu ()
  "建立檔案操作和設定入口。"
  (traceforge-workbench--submenu
   "File" (list (traceforge-workbench--menu-item "Open..." #'traceforge-workbench-open)
                (traceforge-workbench--menu-item "Save All" #'traceforge-workbench--save "SaveAll")
                (when (traceforge-workbench--settings-available-p)
                  (traceforge-workbench--menu-item "Settings..." #'traceforge-workbench--settings
                                                   traceforge-workbench--settings-id))
                (traceforge-workbench--menu-item "Close Tab" #'traceforge-workbench-close "CloseContent"))))

(defun traceforge-workbench--view-menu ()
  "建立工具窗、搜尋、程式說明與介面入口。"
  (traceforge-workbench--submenu
   "View" (list (traceforge-workbench--action-menu
                 "Tool Windows" '(("ActivateProjectToolWindow" . "Project")
                                  ("ActivateFindToolWindow" . "Find")
                                  ("ActivateRunToolWindow" . "Run")
                                  ("ActivateProblemsViewToolWindow" . "Problems")
                                  ("ActivateTerminalToolWindow" . "Terminal")))
                (when (traceforge-workbench--search-available-p)
                  (traceforge-workbench--menu-item traceforge-workbench--search-label #'traceforge-workbench--search
                                                   traceforge-workbench--search-id))
                (traceforge-workbench--action-item "QuickJavaDoc" "Quick Documentation")
                (traceforge-workbench--action-item "ParameterInfo" "Parameter Info")
                (traceforge-workbench--action-item "ShowErrorDescription" "Error Description")
                (traceforge-workbench--menu-item (traceforge-workbench--recent-label) #'traceforge-workbench--recent
                                                 traceforge-workbench--recent-id)
                (traceforge-workbench--menu-item "Keymap..." #'traceforge-actions-select)
                (traceforge-workbench--menu-item "Emacs Menu" #'menu-bar-mode))))

(defun traceforge-workbench--main-menu ()
  "每次開啟時依目前的動作、鍵位與外掛建立主選單。"
  (let ((usages (traceforge-workbench--action-menu "Find Usages" '(("FindUsages" . "Find Usages")
                                                                  ("ShowUsages" . "Show Usages"))))
        (tools (mapcar (lambda (entry) (cons (cadr entry) (car entry))) (traceforge-plugins-menu))))
    (traceforge-workbench--menu-map
     (list (traceforge-workbench--file-menu)
           (traceforge-workbench--submenu "Edit" (list usages))
           (traceforge-workbench--view-menu)
           (traceforge-workbench--action-menu "Navigate" traceforge-workbench--navigate)
           (traceforge-workbench--submenu
            "Code" (list (traceforge-workbench--action-menu "Code Completion" '(("CodeCompletion" . "Basic")))
                         (traceforge-workbench--action-item "ReformatCode" "Reformat Code")
                         (traceforge-workbench--action-item "OptimizeImports" "Optimize Imports")))
           (traceforge-workbench--action-menu "Refactor" '(("RenameElement" . "Rename…")))
           (traceforge-workbench--action-menu "Run" '(("Run" . "Run") ("Stop" . "Stop")))
           (traceforge-workbench--action-menu "Tools" tools)))))

(defun traceforge-workbench--context ()
  "記下中央分頁目前的執行位置與內容版本。"
  (when (and (eq (selected-window) (traceforge-workbench-editor-window))
             (eq (window-buffer) (current-buffer))
             (memq (current-buffer) traceforge-workbench--tabs))
    (list (selected-window) (current-buffer) (point) (and (use-region-p) (mark))
          (buffer-chars-modified-tick))))

(defun traceforge-workbench--show-menu (map position &optional context)
  "在 POSITION 顯示 MAP。有 CONTEXT 時，執行前確認仍在同一編輯位置。"
  (let* ((path (condition-case nil (x-popup-menu position map) (quit nil)))
         (choice (and (consp path) (lookup-key map (vconcat path)))))
    (when (commandp choice)
      (when (and context (not (equal context (traceforge-workbench--context))))
        (user-error "編輯位置或文件已改變，請重新開啟選單"))
      (call-interactively choice))))

(defun traceforge-workbench-menu ()
  "在頂欄顯示可執行的工作台選單。"
  (interactive)
  (traceforge-workbench--show-menu (traceforge-workbench--main-menu) t))

(defun traceforge-workbench--context-item (id &optional label)
  "建立動作 ID 的右鍵選單項目，優先顯示 LABEL，停用唯讀文件的剪下與貼上。"
  (when-let* ((item (traceforge-workbench--action-item id (or label (traceforge-actions-name id)))))
    (if (or (not (traceforge-actions-available-p id))
            (and buffer-read-only (member id '("$Cut" "$Paste"))))
        (list 'menu-item (cadr item) nil :keys (plist-get (nthcdr 3 item) :keys) :enable nil)
      item)))

(defun traceforge-workbench--test-name ()
  "從提供者取得有效的測試名稱，還原目前文件、游標與選取。"
  (when-let* (((functionp traceforge-workbench-test-name-function))
              (label (save-mark-and-excursion (funcall traceforge-workbench-test-name-function)))
              ((stringp label)) ((not (string-blank-p label))))
    label))

(defun traceforge-workbench--run-name (file)
  "依 FILE 選擇執行項目名稱，測試檔由提供者依目前游標判斷。"
  (let ((name (file-name-nondirectory file)))
    (cond
     ((string-suffix-p ".py" name t) (or (traceforge-workbench--test-name) (file-name-base name)))
     ((and (string-suffix-p ".java" name)
           (not (member name '("module-info.java" "package-info.java"))))
      (file-name-base name))
     ((string-suffix-p "_test.go" name)
      (traceforge-workbench--test-name))
     ((and (string-suffix-p ".go" name)
           (not (string-match-p "\\`[._]" name)))
      (concat "go build " (file-name-nondirectory (directory-file-name (file-name-directory file))))))))

(defun traceforge-workbench--context-run ()
  "以腳本、主類別或套件名稱顯示目前檔案的執行動作。"
  (when-let* ((file buffer-file-name)
              (name (traceforge-workbench--run-name file)))
    (traceforge-workbench--context-item
     "RunClass" (format "Run '%s'" (truncate-string-to-width name 40 nil nil "…")))))

(defun traceforge-workbench--context-items ()
  "依編輯器選單順序列出已註冊的動作，省略空群組。"
  (let ((fix (traceforge-workbench--context-item "ShowIntentionActions"))
        (edit (delq nil (mapcar #'traceforge-workbench--context-item '("$Cut" "$Copy" "$Paste"))))
        (run (traceforge-workbench--context-run))
        (divider '(menu-item "--" nil)))
    (append (and fix (list fix)) (and fix edit (list divider)) edit
            (and (or fix edit) run (list divider)) (and run (list run)))))

(defun traceforge-workbench--context-at (event at)
  "依 EVENT 點擊位置 AT 更新選區，再於該處開啟選單。"
  (unless (and (use-region-p) (<= (region-beginning) at) (< at (region-end)))
    (deactivate-mark)
    (goto-char at))
  (when-let* ((context (traceforge-workbench--context))
              (items (traceforge-workbench--context-items)))
    (redisplay t)
    (traceforge-workbench--show-menu (traceforge-workbench--menu-map items) event context)))

(defun traceforge-workbench-context-menu (event)
  "在中央分頁的正文收到右鍵 EVENT 時，聚焦並顯示編輯器選單。"
  (interactive "e")
  (when-let* ((pos (event-start event))
              (window (traceforge-workbench-editor-window))
              (at (posn-point pos))
              (_ (and (eq (posn-window pos) window) (not (posn-area pos)) (integerp at)
                      (memq (window-buffer window) traceforge-workbench--tabs))))
    (select-window window)
    (when (<= (point-min) at (point-max))
      (traceforge-workbench--context-at event at))))

(defun traceforge-workbench--top ()
  "建立主選單、專案選擇和檔案入口。"
  (let* ((title (traceforge-workbench-display-name traceforge-workbench--root))
         (icon (propertize "  \ue700  " 'face 'traceforge-workbench-symbol))
         (badge (propertize " TF " 'face '(:background "#3d6595" :foreground "#ffffff"
                                                        :family "Segoe UI" :weight bold))))
    `((main-menu menu-item ,(concat (traceforge-workbench--space 6 42) icon)
                 traceforge-workbench-menu :help "Main Menu")
      (project menu-item ,(concat badge (propertize (concat "  " title "   ▾     ")
                                                    'face 'traceforge-workbench-chrome))
               traceforge-workbench-project :help "Project"))))

(defun traceforge-workbench--top-end ()
  "在右上方提供開檔、鍵位、搜尋及設定入口。"
  `((open menu-item ,(propertize "  \ue8e5   " 'face 'traceforge-workbench-symbol)
          traceforge-workbench-open :help "Open File")
    (choose-keys menu-item ,(propertize "  \ue765    " 'face 'traceforge-workbench-symbol)
            traceforge-actions-select :help "Keymap")
    ,@(when (traceforge-workbench--search-available-p)
        `((search menu-item ,(propertize "  \ue721    " 'face 'traceforge-workbench-symbol)
                  traceforge-workbench--search :help ,traceforge-workbench--search-label)))
    ,@(when (traceforge-workbench--settings-available-p)
        `((settings menu-item ,(propertize "  \ue713    " 'face 'traceforge-workbench-symbol)
                    traceforge-workbench--settings :help "Settings")))))

(defun traceforge-workbench--rail (side)
  "建立 SIDE 側的工具入口，固定邏輯寬度。"
  (let* ((left (eq side 'left))
         (buffer (traceforge-workbench--tool (if left "*Tools*" "*Files*")))
         (window-min-width 2)
         (width (traceforge-workbench--px 40))
         (window (display-buffer-in-side-window
                  buffer `((side . ,side) (window-width . 6)
                           (window-parameters . ((no-other-window . t)
                                                 (no-delete-other-windows . t)))))))
    (set-window-fringes window 0 0)
    (set-window-scroll-bars window nil nil nil nil t)
    (window-resize window (- width (window-pixel-width window)) t 'safe t)
    (with-current-buffer buffer
      (special-mode)
      (use-local-map (copy-keymap (current-local-map)))
      (traceforge-workbench--protect-tool)
      (set-window-parameter window 'delete-window #'ignore)
      (setq-local cursor-type nil mode-line-format nil truncate-lines t window-size-fixed 'width)
      (face-remap-add-relative 'default 'traceforge-workbench-chrome)
      (set-window-parameter window 'traceforge-buffer buffer)
      (when left (add-hook 'pre-redisplay-functions #'traceforge-workbench--update-rail nil t))
      (traceforge-workbench--fill-rail window side (traceforge-plugins-tools))
      (local-set-key [mouse-1] #'ignore)
      (local-set-key [down-mouse-1] #'ignore))
    window))

(defun traceforge-workbench-edit-source ()
  "在目前窗格開啟選取項目的來源。"
  (interactive)
  (unless (and traceforge-actions-edit-source-function
               (funcall traceforge-actions-edit-source-function))
    (message "目前沒有可開啟的來源")))

(defconst traceforge-workbench--commands
  '(("ActivateProjectToolWindow" traceforge-workbench-project "M-1")
    ("HideActiveWindow" traceforge-workbench-hide "S-<escape>")
    ("CloseContent" traceforge-workbench-close "C-<f4>")
    ("EditSource" traceforge-workbench-edit-source "<f4>")
    ("NextTab" traceforge-workbench-next "M-<right>")
    ("PreviousTab" traceforge-workbench-previous "M-<left>")
    ("MainMenuButton.ShowMenu" traceforge-workbench-menu "M-\\"))
  "IDEA 工作台的全域動作及預設鍵。")

(defun traceforge-workbench--initial-size ()
  "等 Windows 完成最大化後套用初始尺寸。"
  (traceforge-workbench--resize (selected-frame)))

(defun traceforge-workbench--setup ()
  "隱藏原工具列，建立工作台入口並掛接動作。"
  (setq traceforge-workbench--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)
        tab-bar-format '(traceforge-workbench--top tab-bar-format-align-right
                         traceforge-workbench--top-end))
  (set-window-parameter traceforge-workbench--editor 'delete-window #'ignore)
  (set-window-parameter traceforge-workbench--editor 'no-delete-other-windows t)
  (menu-bar-mode -1)
  (tool-bar-mode -1)
  (scroll-bar-mode -1)
  (tab-bar-mode 1)
  (setq traceforge-workbench--left (traceforge-workbench--rail 'left)
        traceforge-workbench--right (traceforge-workbench--rail 'right))
  (traceforge-workbench--make-tree)
  (traceforge-workbench--show-project)
  (add-hook 'after-change-major-mode-hook #'traceforge-workbench--mode-changed)
  (add-hook 'after-revert-hook #'traceforge-workbench--rebind)
  (add-hook 'traceforge-editing-after-replay-hook #'traceforge-workbench-update-indent)
  (add-hook 'after-set-visited-file-name-hook #'traceforge-workbench--path-changed)
  (add-hook 'window-size-change-functions #'traceforge-workbench--resize)
  (add-hook 'window-state-change-functions #'traceforge-workbench--bottom-changed)
  (add-hook 'window-state-change-functions #'traceforge-workbench--sync-preview)
  (add-hook 'window-setup-hook #'traceforge-workbench--initial-size 80)
  (dolist (entry traceforge-workbench--commands)
    (traceforge-actions-register (car entry) (cadr entry) (list :keys (cddr entry)))
    (push (car entry) traceforge-workbench--installed)))

(defun traceforge-workbench-start (directory file-buffer)
  "在 DIRECTORY 建立工作台，有 FILE-BUFFER 時開啟檔案，否則聚焦專案樹。"
  (when traceforge-workbench--previous (user-error "工作台已啟用"))
  (unless (and (file-directory-p directory)
               (or (not file-buffer) (and (buffer-live-p file-buffer)
                                         (buffer-local-value 'buffer-file-name file-buffer))))
    (user-error "工作台需要有效專案和檔案"))
  (setq traceforge-workbench--root (file-name-as-directory (expand-file-name directory))
        traceforge-workbench--editor (selected-window)
        traceforge-workbench--previous
        (list (current-window-configuration) menu-bar-mode tool-bar-mode
              scroll-bar-mode tab-bar-mode tab-bar-format
              (window-parameter nil 'delete-window)
              (window-parameter nil 'no-delete-other-windows)))
  (let (complete)
    (unwind-protect
        (progn
          (traceforge-workbench--setup)
          (if file-buffer
              (traceforge-workbench--select file-buffer)
            (traceforge-workbench--welcome)
            (traceforge-workbench--show-project))
          (setq complete t))
      (unless complete (traceforge-workbench-rollback-start)))))

(defun traceforge-workbench--can-stop-p ()
  "只允許已建立版面且尚未開始詢問或清理的工作台進入停用流程。"
  (and traceforge-workbench--previous
       (not traceforge-workbench--querying-stop)
       (not traceforge-workbench--stopping)))

(defun traceforge-workbench-rollback-start ()
  "只供撤回未完成的啟動，略過停用詢問，完成清理才回傳 t。"
  (when (traceforge-workbench--can-stop-p)
    (traceforge-workbench--teardown)
    t))

(defun traceforge-workbench--query-stop ()
  "依序詢問所有模組。任一模組拒絕、取消或出錯即保留工作台。"
  (let ((traceforge-workbench--querying-stop t))
    (seq-every-p
     (lambda (check)
       (condition-case failure
           (funcall check)
         ((error quit)
          (message "工作台停用檢查失敗  %s  %s"
                   (if (symbolp check) check "匿名函式") (error-message-string failure))
          nil)))
     (default-value 'traceforge-workbench-stop-query-functions))))

(defun traceforge-workbench-stop ()
  "各模組同意後卸下工作台並還原版面，完成清理才回傳 t。"
  (interactive)
  (when (and (traceforge-workbench--can-stop-p) (traceforge-workbench--query-stop))
    (traceforge-workbench--teardown)
    t))

(defun traceforge-workbench--notify-stop (receiver)
  "通知 RECEIVER 並回傳 nil，讓其他模組不受錯誤或取消影響。"
  (condition-case failure
      (funcall receiver)
    ((error quit)
     (message "工作台停用通知失敗  %s  %s"
              (if (symbolp receiver) receiver "匿名函式") (error-message-string failure))))
  nil)

(defun traceforge-workbench--unregister-actions ()
  "逐一卸下動作並移除已處理的紀錄，讓中斷後的重試只處理剩下的項目。"
  (while traceforge-workbench--installed
    (let ((inhibit-quit t)
          (id (car traceforge-workbench--installed)))
      (when (assoc id (traceforge-actions-catalog))
        (traceforge-actions-unregister id))
      (pop traceforge-workbench--installed))))

(defun traceforge-workbench--teardown ()
  "從開始通知到還原版面，全程避免遞迴停用。"
  (let ((traceforge-workbench--stopping t))
    (run-hook-wrapped 'traceforge-workbench-stop-hook #'traceforge-workbench--notify-stop)
    (traceforge-workbench-close-preview (traceforge-workbench--preview-left))
    (setq traceforge-workbench--progress nil)
    (traceforge-workbench-set-notice nil nil)
    (traceforge-workbench--finish-bar)
    (traceforge-workbench-hide-bottom traceforge-workbench--bottom-id)
    (remove-hook 'after-change-major-mode-hook #'traceforge-workbench--mode-changed)
    (remove-hook 'after-revert-hook #'traceforge-workbench--rebind)
    (remove-hook 'traceforge-editing-after-replay-hook #'traceforge-workbench-update-indent)
    (remove-hook 'after-set-visited-file-name-hook #'traceforge-workbench--path-changed)
    (remove-hook 'window-size-change-functions #'traceforge-workbench--resize)
    (remove-hook 'window-state-change-functions #'traceforge-workbench--bottom-changed)
    (remove-hook 'window-state-change-functions #'traceforge-workbench--sync-preview)
    (remove-hook 'post-command-hook #'traceforge-workbench--focus-peer)
    (remove-hook 'window-setup-hook #'traceforge-workbench--initial-size)
    (traceforge-workbench--unstack t)
    (setq traceforge-workbench--width nil traceforge-workbench--extension nil
          traceforge-workbench--left-entries nil traceforge-workbench--bottom-entries nil
          traceforge-workbench--rail-snapshot nil)
    (traceforge-workbench--unregister-actions)
    (mapc #'traceforge-workbench--restore-file (traceforge-workbench-tabs))
    (pcase-let ((`(,windows ,menu ,tools ,scroll ,top ,format ,delete ,keep)
                 traceforge-workbench--previous))
      (set-window-parameter traceforge-workbench--editor 'delete-window delete)
      (set-window-parameter traceforge-workbench--editor 'no-delete-other-windows keep)
      (setq tab-bar-format format)
      (tab-bar-mode (if top 1 -1))
      (scroll-bar-mode (if scroll 1 -1))
      (tool-bar-mode (if tools 1 -1))
      (menu-bar-mode (if menu 1 -1))
      (set-window-configuration windows))
    (dolist (buffer traceforge-workbench--buffers)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (remove-hook 'kill-buffer-query-functions #'traceforge-workbench--keep-tool t)
          (kill-buffer buffer))))
    (setq traceforge-workbench--installed nil traceforge-workbench--previous nil
          traceforge-workbench--buffers nil traceforge-workbench--tabs nil traceforge-workbench--history nil
          traceforge-workbench--project nil traceforge-workbench--root nil)))

(defun traceforge-workbench-editor-window ()
  "回傳工作台編輯視窗，未啟動時回傳 nil。"
  (and traceforge-workbench--previous (window-live-p traceforge-workbench--editor)
       traceforge-workbench--editor))

(defun traceforge-workbench--check-bar (primary secondary)
  "確認目前可在檔案上方顯示 PRIMARY 與 SECONDARY。"
  (let ((editor (traceforge-workbench-editor-window)))
    (unless (and editor (memq (window-buffer editor) (traceforge-workbench-tabs)))
      (user-error "請先開啟檔案")))
  (when (eq primary secondary) (user-error "請使用不同輸入欄"))
  (dolist (field (if secondary (list primary secondary) (list primary)))
    (unless (and (buffer-live-p field) (not (buffer-file-name field))
                 (not (memq field traceforge-workbench--buffers))
                 (not (traceforge-workbench--preview-uses-p field))
                 (not (and traceforge-workbench--stack (traceforge-workbench--side-uses-p field)))
                 (not (traceforge-workbench--bottom-uses-p field)))
      (user-error "無效的輸入欄"))))

(defconst traceforge-workbench--secondary-height 34 "第二欄的邏輯高度。")

(defun traceforge-workbench--measure-notice ()
  "分割窗格前先重繪提示，避免使用尚未排版的預估標頭高度。"
  (when traceforge-workbench--notice (redisplay t)))

(defun traceforge-workbench--room (secondary)
  "顯示欄位後須保留狀態列和至少三行編輯空間，SECONDARY 指定第二欄。"
  (traceforge-workbench--measure-notice)
  (let* ((editor traceforge-workbench--editor)
         (top (if traceforge-workbench--bar 0 traceforge-workbench--primary-height))
         (extra (if (and secondary (not (cadr traceforge-workbench--bar)))
                    traceforge-workbench--secondary-height 0))
         (required (+ (traceforge-workbench--px (+ top extra))
                      (window-mode-line-height editor)
                      (window-header-line-height editor)
                      (* 3 (frame-char-height (window-frame editor))))))
    (when (and (> (+ top extra) 0) (< (window-pixel-height editor) required))
      (user-error "視窗高度不足，請先放大視窗"))))

(defun traceforge-workbench--new-row (height)
  "緊貼編輯區上方新增邏輯高度 HEIGHT 的輸入欄。"
  (let* ((window-resize-pixelwise t)
         ;; 隔開側欄與下方工具。第二欄與編輯器自成一組，避免縮短主欄時第二欄也被拉高。
         (window-combination-limit t)
         (row (split-window traceforge-workbench--editor
                            (- (traceforge-workbench--px height)) 'above t)))
    (set-window-fringes row 0 0)
    (set-window-parameter row 'mode-line-format 'none)
    (set-window-parameter row 'header-line-format 'none)
    (set-window-parameter row 'no-other-window t)
    row))

(defvar-local traceforge-workbench--field-state nil "顯示輸入欄前的區域設定。")

(defun traceforge-workbench--notify-bar (file)
  "通知各接收端目前的 FILE，個別通知失敗不能中斷關檔。"
  (run-hook-wrapped
   'traceforge-workbench-bar-hook
   (lambda (fn)
     (condition-case failure
         (funcall fn file)
       ((error quit) (message "輸入列通知失敗  %s" (error-message-string failure))))
     nil)))

(defun traceforge-workbench--finish-bar ()
  "結束目前輸入並確保還原分頁，通知內可主動收合。"
  (when traceforge-workbench--bar-file
    (setq traceforge-workbench--bar-file nil)
    (unwind-protect
        (traceforge-workbench--notify-bar nil)
      (traceforge-workbench-hide-bar))))

(defun traceforge-workbench--release-row (row)
  "卸下 ROW 的顯示設定與關閉掛鉤。"
  (when (window-live-p row)
    (with-current-buffer (window-buffer row)
      (remove-hook 'kill-buffer-hook #'traceforge-workbench--finish-bar t)
      (pcase-dolist (`(,name ,local ,value) traceforge-workbench--field-state)
        (if local (set (make-local-variable name) value) (kill-local-variable name)))
      (setq traceforge-workbench--field-state nil))))

(defun traceforge-workbench--bar-tab (file)
  "把 FILE 或預覽分頁的操作導向中央編輯視窗。"
  (let ((name (if (eq file (traceforge-workbench--preview-left))
                  (concat (traceforge-workbench--space 11 28)
                          (traceforge-wb-preview-title traceforge-workbench--preview) "   ")
                (traceforge-workbench--tab-name file nil))))
    `((name . ,name)
      (selected . ,(eq file (window-buffer traceforge-workbench--editor)))
      (select . ,(lambda () (traceforge-workbench--visit-tab file)))
      (close . ,(lambda () (traceforge-workbench-close file))))))

(defun traceforge-workbench--bar-tabs ()
  "讓尋找欄與預覽分頁使用中央編輯區的選取與關閉命令。"
  (mapcar #'traceforge-workbench--bar-tab (traceforge-workbench--all-tabs)))

(defun traceforge-workbench--visible-tabs ()
  "沒有預覽時保留原生檔案分頁。"
  (if traceforge-workbench--preview (traceforge-workbench--bar-tabs) (traceforge-workbench-tabs)))

(defun traceforge-workbench--prepare-field (primary)
  "暫存目前欄位的顯示設定，PRIMARY 非空時用於分頁。"
  (setq traceforge-workbench--field-state
        (mapcar (lambda (name) (list name (local-variable-p name) (symbol-value name)))
                '(tab-line-tabs-function tab-line-separator tab-line-new-button-show
                  tab-line-close-button-show window-size-fixed)))
  (setq-local window-size-fixed 'height)
  (traceforge-actions-suspend nil)
  (add-hook 'kill-buffer-hook #'traceforge-workbench--finish-bar nil t)
  (when primary
    (setq-local tab-line-tabs-function #'traceforge-workbench--bar-tabs
                tab-line-separator (traceforge-workbench--space 4 42)
                tab-line-close-button-show t tab-line-new-button-show nil)))

(defun traceforge-workbench--set-row (row buffer primary)
  "在 ROW 顯示 BUFFER，PRIMARY 非空時顯示分頁。"
  (set-window-dedicated-p row nil)
  (set-window-buffer row buffer)
  (set-window-dedicated-p row t)
  (set-window-parameter row 'tab-line-format (if primary '(:eval (tab-line-format)) 'none))
  (with-current-buffer buffer (traceforge-workbench--prepare-field primary)))

(defun traceforge-workbench--rows (secondary)
  "備妥輸入欄視窗，需要 SECONDARY 時分割第二欄，失敗則撤銷新視窗。"
  (let ((top (car traceforge-workbench--bar))
        (bottom (cadr traceforge-workbench--bar))
        ready)
    (unwind-protect
        (progn
          (unless top
            (setq top (traceforge-workbench--new-row traceforge-workbench--primary-height)))
          (when (and secondary (not bottom))
            (setq bottom (traceforge-workbench--new-row traceforge-workbench--secondary-height)))
          (setq ready (if secondary (list top bottom) (list top))))
      (unless (or ready traceforge-workbench--bar (not (window-live-p top)))
        (delete-window top)))))

(defun traceforge-workbench-show-bar (primary &optional secondary)
  "聚焦主欄 PRIMARY，回傳其視窗。省略 SECONDARY 時只顯示主欄。
兩欄須是專用的非檔案緩衝區。顯示欄位會啟用其工作台動作。"
  (traceforge-workbench--check-bar primary secondary)
  (traceforge-workbench--room secondary)
  (let ((editor traceforge-workbench--editor)
        (rows (traceforge-workbench--rows secondary))
        (bottom (cadr traceforge-workbench--bar)))
    (unless traceforge-workbench--bar
      (setq traceforge-workbench--bar-format (window-parameter editor 'tab-line-format)
            traceforge-workbench--bar-file (window-buffer editor))
      (set-window-parameter editor 'tab-line-format 'none))
    ;; 移除第二欄時主欄仍須維持固定高度，讓編輯器取回多出的空間。
    (when bottom (traceforge-workbench--release-row bottom))
    (when (and bottom (not secondary)) (delete-window bottom))
    (when traceforge-workbench--bar (traceforge-workbench--release-row (car rows)))
    (setq traceforge-workbench--bar rows)
    (traceforge-workbench--set-row (car rows) primary t)
    (when secondary (traceforge-workbench--set-row (cadr rows) secondary nil))
    (traceforge-workbench--sync-notice)
    (when (window-live-p (car rows)) (select-window (car rows)))))

(defun traceforge-workbench-hide-bar ()
  "收起輸入列並聚焦編輯區。"
  (when traceforge-workbench--bar
    (traceforge-workbench-focus)
    (set-window-parameter traceforge-workbench--editor 'tab-line-format traceforge-workbench--bar-format)
    (mapc #'traceforge-workbench--release-row traceforge-workbench--bar)
    (dolist (window traceforge-workbench--bar)
      (when (window-live-p window) (delete-window window)))
    (setq traceforge-workbench--bar nil traceforge-workbench--bar-file nil)
    (traceforge-workbench--sync-notice)))

(defun traceforge-workbench-tools ()
  "提供目前工具的名稱與動作對應表。"
  (when (traceforge-workbench-editor-window)
    (mapcar (lambda (entry) (cons (copy-sequence (car entry)) (copy-sequence (cdr entry))))
            (append '(("Project" . "ActivateProjectToolWindow"))
                    (mapcar (lambda (item) (cons (cadr item) (car item)))
                            (append traceforge-workbench--left-entries traceforge-workbench--bottom-entries))
                    (mapcar (lambda (item) (cons (car item) (nth 2 item))) (traceforge-plugins-tools))))))

(defun traceforge-workbench--tool-entry (id name icon)
  "核對動作 ID、名稱 NAME 與圖示 ICON，保留入口副本。"
  (unless (and (traceforge-workbench-editor-window)
               (eq 'global (cdr (assoc id (traceforge-actions-catalog))))
               (stringp name) (not (string-blank-p name)) (not (string-match-p "[[:cntrl:]]" name))
               (stringp icon) (= 1 (length icon)) (not (string-match-p "[[:space:][:cntrl:]]" icon)))
    (user-error "請使用已登記的全域動作、單行名稱及單一圖示"))
  (mapcar #'substring-no-properties (list id name icon)))

(defun traceforge-workbench-register-left (id name icon)
  "登記動作 ID 的左側入口 NAME 和圖示 ICON。"
  (let ((entry (traceforge-workbench--tool-entry id name icon))
        (previous (assoc id traceforge-workbench--left-entries)))
    (when (or (equal id "ActivateProjectToolWindow")
              (assoc id traceforge-workbench--bottom-entries)
              (and previous (not (equal previous entry))))
      (user-error "左側工具 %s 已登記其他內容" id))
    (unless previous
      (setq traceforge-workbench--left-entries (append traceforge-workbench--left-entries (list entry)))
      (traceforge-workbench-refresh-tools)))
  nil)

(defun traceforge-workbench-unregister-left (id)
  "移除動作 ID 的左側入口，保留提供端的緩衝區。"
  (when (assoc id traceforge-workbench--left-entries)
    (traceforge-workbench-hide-left id)
    (setq traceforge-workbench--left-entries (assoc-delete-all id traceforge-workbench--left-entries))
    (traceforge-workbench-refresh-tools))
  nil)

(defun traceforge-workbench--split-left (main)
  "在 MAIN 下方分出附加窗格。高度不足或分割失敗仍保留主窗格。"
  (let* ((height (window-pixel-height main))
         (line (frame-char-height (window-frame main)))
         (size (min (* 8 line) (max (* 4 line) (floor (* 0.4 height)))))
         (window-combination-limit t)
         (window-resize-pixelwise t))
    (cond
     ((< height (* 9 line)) (message "左側工具高度不足，請放大視窗後再開啟") nil)
     (t (condition-case err (split-window main (- size) 'below t)
          (error (message "左側工具分割失敗。%s" (error-message-string err)) nil))))))

(defun traceforge-workbench--stack-left (id window main lower)
  "在 ID 的 WINDOW 下方顯示 LOWER，記住 MAIN 和 LOWER 以供切換。"
  (let* ((previous (and traceforge-workbench--stack (traceforge-wb-stack-window traceforge-workbench--stack)))
         (second (and lower (if (window-live-p previous) previous (traceforge-workbench--split-left window)))))
    (traceforge-workbench--unstack second)
    (setq traceforge-workbench--stack
          (make-traceforge-wb-stack :id id :main main :lower lower :window second))
    (when second
      (set-window-dedicated-p second nil)
      (set-window-buffer second lower)
      (set-window-dedicated-p second t))
    (dolist (buffer (if lower (list main lower) (list main)))
      (with-current-buffer buffer
        (add-hook 'kill-buffer-hook #'traceforge-workbench--left-killed nil t)))
    (select-window window)))

(defun traceforge-workbench-show-left (id buffer &optional lower)
  "顯示左側工具 ID 的 BUFFER 與選用的 LOWER，聚焦並回傳主窗格。"
  (let ((entry (assoc id traceforge-workbench--left-entries)))
    (unless (and entry (traceforge-workbench-editor-window)
                 (eq 'global (cdr (assoc id (traceforge-actions-catalog))))
                 (not (eq buffer lower))
                 (cl-every (lambda (buf) (and (traceforge-workbench--panel-p buf)
                                              (not (traceforge-workbench--bottom-uses-p buf))))
                           (if lower (list buffer lower) (list buffer))))
      (user-error "找不到左側工具或專用緩衝區 %s" id))
    (let ((window (traceforge-workbench--show-side (cons 'left (car entry)) (list (cadr entry) 'left) buffer)))
      (traceforge-workbench--stack-left (car entry) window buffer lower))))

(defun traceforge-workbench-toggle-left (id buffer &optional lower)
  "切換左側工具 ID，已聚焦相同 BUFFER 和所要求的 LOWER 時收合整組。"
  (if (and (traceforge-workbench--displayed-p (cons 'left id))
           (traceforge-workbench--side-focus-p (selected-window))
           (eq (window-buffer traceforge-workbench--extension) buffer)
           (eq (traceforge-wb-stack-lower traceforge-workbench--stack) lower))
      (traceforge-workbench-hide-left id)
    (traceforge-workbench-show-left id buffer lower)))

(defun traceforge-workbench-hide-left (id)
  "只收合內建工具 ID，不改變其他區域的焦點。"
  (when (and traceforge-workbench--stack (equal id (traceforge-wb-stack-id traceforge-workbench--stack)))
    (traceforge-workbench--hide-extension t)))

(defun traceforge-workbench--panel-p (buffer)
  "BUFFER 是否為工具可用的專用非檔案緩衝區。"
  (and (buffer-live-p buffer) (not (buffer-file-name buffer))
       (not (minibufferp buffer)) (not (memq buffer traceforge-workbench--buffers))
       (not (traceforge-workbench--preview-uses-p buffer))
       (not (memq buffer (mapcar #'window-buffer traceforge-workbench--bar)))))

(defun traceforge-workbench-register-bottom (id name icon)
  "登記動作 ID 的下方入口 NAME 和圖示 ICON。"
  (let ((entry (traceforge-workbench--tool-entry id name icon))
        (previous (assoc id traceforge-workbench--bottom-entries)))
    (when (or (assoc id traceforge-workbench--left-entries) (and previous (not (equal previous entry))))
      (user-error "下方工具 %s 已登記其他內容" id))
    (unless previous
      (setq traceforge-workbench--bottom-entries (append traceforge-workbench--bottom-entries (list entry)))
      (traceforge-workbench-refresh-tools)))
  nil)

(defun traceforge-workbench-unregister-bottom (id)
  "移除動作 ID 的下方入口。"
  (when (assoc id traceforge-workbench--bottom-entries)
    (when (equal id traceforge-workbench--bottom-id) (traceforge-workbench-hide-bottom id))
    (setq traceforge-workbench--bottom-entries (assoc-delete-all id traceforge-workbench--bottom-entries))
    (traceforge-workbench-refresh-tools))
  nil)

(defun traceforge-workbench--bottom-uses-p (buffer)
  "下方工具是否仍在原窗格中顯示 BUFFER。"
  (let ((window (car (rassq buffer traceforge-workbench--bottom-panes))))
    (and (window-live-p window) (eq buffer (window-buffer window)))))

(defun traceforge-workbench--bottom-valid-p ()
  "目前下方窗格是否仍完整顯示原本的內容。"
  (and traceforge-workbench--bottom-id
       (cl-every (lambda (pane) (traceforge-workbench--bottom-uses-p (cdr pane))) traceforge-workbench--bottom-panes)))

(define-error 'traceforge-workbench-space "視窗空間不足，請先放大視窗" 'user-error)
(define-error 'traceforge-workbench-height "視窗高度不足，請先放大視窗" 'traceforge-workbench-space)

(defun traceforge-workbench--check-bottom (id main right below share)
  "確認 ID、主欄 MAIN、右欄 RIGHT、右下欄 BELOW 及寬度比例 SHARE。"
  (unless (and (traceforge-workbench-editor-window) (assoc id traceforge-workbench--bottom-entries)
               (eq 'global (cdr (assoc id (traceforge-actions-catalog)))))
    (user-error "找不到下方工具 %s" id))
  (when (and (or below share) (not right)) (user-error "下方工具需要右欄"))
  (when (and share (not (and (numberp share) (< 0 share 1)))) (user-error "下方工具比例無效"))
  (when (or (eq main right) (and below (memq below (list main right))))
    (user-error "下方窗格需要不同的緩衝區"))
  (dolist (buffer (cons main (delq nil (list right below))))
    (unless (and (traceforge-workbench--panel-p buffer)
                 (not (traceforge-workbench--side-uses-p buffer)))
      (user-error "下方工具需要專用的非檔案緩衝區"))))

(defun traceforge-workbench--bottom-height (area)
  "計算 AREA 的下方工具初始高度，為編輯區保留三行。"
  (traceforge-workbench--measure-notice)
  (let* ((lines (* 3 (frame-char-height (window-frame area))))
         (height (max (+ (traceforge-workbench--px 42) lines)
                      (round (* 0.35 (window-pixel-height area))))))
    (when (< (window-body-height traceforge-workbench--editor t) (+ height lines))
      (signal 'traceforge-workbench-height nil))
    height))

(defun traceforge-workbench--bottom-size (size share first second)
  "在 SIZE 內依 SHARE 分配第一窗格，兩邊至少保留 FIRST 及 SECOND 像素。"
  (when (< size (+ first second))
    (signal 'traceforge-workbench-space nil))
  (max first (min (round (* size share)) (- size second))))

(defun traceforge-workbench--bottom-lines (buffer)
  "計算 BUFFER 預留三行內容及標題所需的標準行數。"
  (with-current-buffer buffer
    (+ 3 (if tab-line-format 1 0) (if header-line-format 1 0))))

(defun traceforge-workbench--bottom-windows (id right below share)
  "為 ID 分配主欄及 RIGHT、BELOW。SHARE 只在建立左右分割或換工具時生效。"
  (let* ((window-combination-limit t)
         (window-resize-pixelwise t)
         (frame (window-frame traceforge-workbench--editor))
         (area (window-main-window frame))
         (panes traceforge-workbench--bottom-panes)
         (left (caar panes)) (top (caadr panes)) (low (car (nth 2 panes)))
         (height (if left (window-pixel-height left) (traceforge-workbench--bottom-height area)))
         (same (and top (equal id traceforge-workbench--bottom-id)))
         (width (if left (+ (window-pixel-width left) (if top (window-pixel-width top) 0))
                  (window-pixel-width area)))
         (unit (frame-char-width frame))
         (target (when (and right (not same))
                   (if (or below share)
                       (traceforge-workbench--bottom-size width (or share 0.5) (* 50 unit) (* 24 unit))
                     (/ width 2))))
         (upper (when (and below (not low))
                  (traceforge-workbench--bottom-size
                   height 0.7 (* (frame-char-height frame) (traceforge-workbench--bottom-lines right))
                   (* (frame-char-height frame) (traceforge-workbench--bottom-lines below)))))
         (previous (current-window-configuration frame))
         ready)
    (unwind-protect
        (progn
          (unless left (setq left (split-window area (- height) 'below t)))
          (when (and right (not top)) (setq top (split-window left target 'right t)))
          (when upper (setq low (split-window top upper 'below t)))
          (when (and target (/= target (window-pixel-width left)))
            (window-resize left (- target (window-pixel-width left)) t nil t))
          (setq ready (cond (below (list left top low)) (right (list left top)) (t (list left)))))
      (unless ready (set-window-configuration previous)))))

(defun traceforge-workbench--bottom-killed ()
  "下方任一面板消失時一併收合其餘面板。"
  ;; 收合會聚焦編輯區，後續刪除掛鉤仍須在原工具的緩衝區執行。
  (when (traceforge-workbench--bottom-uses-p (current-buffer))
    (save-current-buffer (traceforge-workbench-hide-bottom traceforge-workbench--bottom-id))))

(defun traceforge-workbench--release-bottom (keep)
  "移除下方窗格的監聽，保留 KEEP 中的窗格供新內容使用。"
  (let ((panes traceforge-workbench--bottom-panes))
    (setq traceforge-workbench--bottom-id nil traceforge-workbench--bottom-panes nil)
    (pcase-dolist (`(,window . ,buffer) panes)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (remove-hook 'kill-buffer-hook #'traceforge-workbench--bottom-killed t)))
      (when (and (window-live-p window) (not (memq window keep)))
        (delete-window window)))))

(defun traceforge-workbench--place-bottom (window buffer)
  "在下方 WINDOW 顯示 BUFFER，保留提供者的標題及分頁設定。"
  (set-window-dedicated-p window nil)
  (set-window-buffer window buffer)
  (set-window-dedicated-p window t)
  (set-window-parameter window 'mode-line-format 'none)
  (set-window-fringes window 0 0)
  (with-current-buffer buffer
    (add-hook 'kill-buffer-hook #'traceforge-workbench--bottom-killed nil t))
  (cons window buffer))

(defun traceforge-workbench-show-bottom (id main &optional right below share)
  "顯示 ID 的 MAIN 及選用的 RIGHT 與 BELOW，聚焦並回傳主窗格。
SHARE 為主欄初始寬度比例。BELOW 顯示在 RIGHT 下方。"
  (traceforge-workbench--check-bottom id main right below share)
  (unless (traceforge-workbench--bottom-valid-p) (traceforge-workbench--release-bottom nil))
  (let ((windows (traceforge-workbench--bottom-windows id right below share)))
    (traceforge-workbench--release-bottom windows)
    (setq traceforge-workbench--bottom-panes (cl-mapcar #'traceforge-workbench--place-bottom windows (list main right below))
          traceforge-workbench--bottom-id (copy-sequence id))
    (select-window (car windows))))

(defun traceforge-workbench-toggle-bottom (id main &optional right below share)
  "切換 ID 對應的工具，回傳主窗格或 nil。
顯示 MAIN 時選用 RIGHT、BELOW 和 SHARE。收合只依工具與焦點判斷，不取用候選內容。"
  (if (and (equal id traceforge-workbench--bottom-id) (traceforge-workbench--bottom-valid-p)
           (assq (selected-window) traceforge-workbench--bottom-panes))
      (traceforge-workbench-hide-bottom id)
    (if (or below share)
        (traceforge-workbench-show-bottom id main right below share)
      (traceforge-workbench-show-bottom id main right))))

(defun traceforge-workbench-hide-bottom (id)
  "收合 ID 對應的工具，保留其入口。"
  (when (and traceforge-workbench--bottom-id (equal id traceforge-workbench--bottom-id))
    (when (assq (selected-window) traceforge-workbench--bottom-panes) (traceforge-workbench-focus))
    (traceforge-workbench--release-bottom nil))
  nil)

(provide 'traceforge-workbench)
;;; traceforge-workbench.el ends here
