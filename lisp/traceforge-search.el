;;; traceforge-search.el --- 全域導覽 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-symbols)
(require 'traceforge-text-search)
(require 'traceforge-popup)

(defconst traceforge-search--commands
  `(("SearchEverywhere" all ,traceforge-actions-double-shift) ("GotoClass" classes "C-n")
    ("GotoFile" files "C-S-n") ("GotoSymbol" symbols "C-M-S-n")
    ("GotoAction" actions "C-S-a") ("RecentFiles" recent "C-e"))
  "各入口的識別碼、分頁與 Windows 預設鍵。")
(defvar traceforge-search--installed nil "本次已登記的動作識別碼。")

(defvar traceforge-search-mode)
(defvar traceforge-search--unsupported 0 "本次缺少 imenu 的文件數。")
(defvar traceforge-search--errors 0 "本次索引失敗的文件數。")

(defvar traceforge-search--items nil "目前的檔案、符號與動作清單。")
(defvar traceforge-search--tab nil "目前的分頁。")
(defvar traceforge-search--header nil "分頁或最近檔案標頭。")
(defvar traceforge-search--results nil "目前的結果緩衝區。")
(defvar traceforge-search--timer nil "待處理的查詢。")
(defvar traceforge-search--process nil "目前的列舉行程。")

(defvar traceforge-search--pinned nil "使用者手動移到的項目。")
(defvar traceforge-search--index 0 "結果清單的目前位置。")
(defvar traceforge-search--edited nil "最近清單是否只顯示編輯過的檔案。")

(defvar traceforge-search--tools nil "目前可用的工具視窗名稱與動作。")
(defvar traceforge-search--tool-index nil "左欄選取位置，在右欄時為 nil。")
(defvar-local traceforge-search--chooser nil "是否為最近檔案的操作區。")
(defvar-local traceforge-search--panel nil "是否為導覽彈窗的面板。")

(defconst traceforge-search--row-height 24 "每列結果的邏輯高度。")
(defconst traceforge-search--tool-start 17 "工具名稱的左側縮排。")
(defconst traceforge-search--tools-width 201 "最近檔案左側欄位的邏輯寬度。")

(defun traceforge-search--space (width height)
  "建立 WIDTH × HEIGHT 邏輯像素的空白。"
  (propertize " " 'display
              `(space :width (,(traceforge-popup-px width))
                      :height (,(traceforge-popup-px height)) :ascent 70)))

(defun traceforge-search--align (offset)
  "將文字起點對齊左側 OFFSET 邏輯像素。"
  (propertize " " 'display `(space :align-to (,(traceforge-popup-px offset)))))

(defun traceforge-search--button (text action)
  "讓文字 TEXT 可用滑鼠呼叫 ACTION。"
  (propertize text 'keymap (define-keymap "<down-mouse-1>" #'ignore "<mouse-1>" action)
              'mouse-face 'highlight 'pointer 'hand))

(defun traceforge-search--cell (text index tool)
  "列出 INDEX 位置的 TEXT，TOOL 指定是否為左側工具。"
  (let* ((current (if tool traceforge-search--tool-index
                    (unless traceforge-search--tool-index traceforge-search--index)))
         (edge (if tool (traceforge-search--align traceforge-search--tools-width)
                 (propertize " " 'display `(space :align-to (- right (,(traceforge-popup-px 8)))))))
         (inset (if tool traceforge-search--tool-start 10))
         (cell (concat (traceforge-search--space inset traceforge-search--row-height) text edge)))
    (when (equal current index)
      (add-face-text-property 0 (length cell) 'highlight t cell))
    (concat (unless tool
              (traceforge-search--align (if (eq traceforge-search--tab 'recent) traceforge-search--tools-width 7)))
            (traceforge-search--button
             cell (lambda ()
                    (interactive)
                    (setq traceforge-search--tool-index (when tool index))
                    (unless tool (setq traceforge-search--index index))
                    (traceforge-search--confirm))))))

(defvar traceforge-search--width 0 "調整中的彈窗內容寬度，原生視窗會在下一次重繪時更新。")

(defun traceforge-search--ellipsize (text width tool)
  "將過長的 TEXT 縮至 WIDTH 像素。TOOL 保留名稱開頭，底部提示保留結尾。"
  (let ((start 0) (end (length text))
        (measure (if tool #'traceforge-search--tool-pixels #'string-pixel-width))
        (cut (lambda (size)
               (if tool (concat (substring text 0 (- (length text) size)) "…")
                 (concat "…" (substring text size))))))
    (while (< start end)
      (let ((mid (/ (+ start end) 2)))
        (if (> (funcall measure (funcall cut mid)) width)
            (setq start (1+ mid))
          (setq end mid))))
    (funcall cut end)))

(defun traceforge-search--shorten (text)
  "依底部可用像素寬度省略 TEXT 的前端。"
  (let ((width (- traceforge-search--width (traceforge-popup-px 24))))
    (if (<= (string-pixel-width text) width) text
      (traceforge-search--ellipsize text width nil))))

(defun traceforge-search--footer ()
  "在結果窗格底部顯示選取項目的路徑或名稱。"
  (let* ((item (traceforge-search--selected))
         (label (pcase (car item)
                  ('file (cdr item))
                  ('symbol (traceforge-symbol-file (cdr item)))
                  ('tool (concat "Activate tool window: "
                                 (car (nth traceforge-search--tool-index traceforge-search--tools))))
                  ('action (traceforge-actions-name (cdr item)))
                  (_ ""))))
    (setq-local mode-line-format
                (list (traceforge-search--space 10 30)
                      (propertize (string-replace "%" "%%" (traceforge-search--shorten label)) 'face 'shadow)))))

(defun traceforge-search--recent-header ()
  "顯示標題和只看編輯檔案的核取方塊。"
  (with-current-buffer traceforge-search--header
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (traceforge-search--space 12 35) (propertize "Recent Files" 'face 'bold)
              (traceforge-search--align 338)
              (traceforge-search--button
               (concat (if traceforge-search--edited "☑" "☐") "  Show edited only")
               #'traceforge-search--toggle-edited))
      (goto-char (point-min)))))

(defconst traceforge-search--font '(:family "Segoe UI" :height 98 :box nil) "彈窗清單文字字型。")
(defconst traceforge-search--tool-end 188 "工具鍵位的右側對齊位置。")

(defun traceforge-search--tool-pixels (text)
  "以彈窗字型量測 TEXT 的實體像素寬度。"
  (string-pixel-width (propertize text 'face traceforge-search--font)))

(defun traceforge-search--tool-label (tool selected)
  "排列 TOOL 名稱與第一組鍵位，SELECTED 表示選取中。"
  (let* ((name (car tool))
         (key (car (traceforge-actions-keys (cdr tool))))
         (label (when key (traceforge-actions-key-name key)))
         (end (traceforge-popup-px traceforge-search--tool-end))
         (start (when label (- end (traceforge-search--tool-pixels label))))
         (right (+ (traceforge-popup-px traceforge-search--tool-start) (traceforge-search--tool-pixels name))))
    (cond
     ((> right end)
      (traceforge-search--ellipsize name (- end (traceforge-popup-px traceforge-search--tool-start)) t))
     ((and start (<= (+ right (traceforge-popup-px 6)) start))
      (concat name (propertize " " 'display `(space :align-to (,start)))
              (if selected label (propertize label 'face 'shadow))))
     (t name))))

(defun traceforge-search--recent-row (index)
  "列出最近清單第 INDEX 列的左右欄。"
  (let ((tool (nth index traceforge-search--tools))
        (file (cdr (nth index traceforge-search--items))))
    (when tool
      (let ((label (traceforge-search--tool-label tool (equal index traceforge-search--tool-index))))
        (insert (traceforge-search--cell label index t))))
    (when file
      (insert (traceforge-search--cell (file-name-nondirectory file) index nil)))
    (insert "\n")))

(defun traceforge-search--draw-recent ()
  "繪製最近使用的工具與檔案。"
  (traceforge-search--recent-header)
  (with-current-buffer traceforge-search--results
    (let ((inhibit-read-only t))
      (erase-buffer)
      (dotimes (i (max (length traceforge-search--tools) (length traceforge-search--items)))
        (traceforge-search--recent-row i))
      (traceforge-search--footer)
      (goto-char (point-min))
      (forward-line (or traceforge-search--tool-index traceforge-search--index)))))

(defun traceforge-search--move (delta)
  "沿目前欄位循環移動 DELTA 列。"
  (let* ((tool traceforge-search--tool-index)
         (items (if tool traceforge-search--tools traceforge-search--items)))
    (when items
      (if tool
          (setq traceforge-search--tool-index (mod (+ tool delta) (length items)))
        (setq traceforge-search--index (mod (+ traceforge-search--index delta) (length items))))
      (if (eq traceforge-search--tab 'recent)
          (traceforge-search--draw-recent)
        (setq traceforge-search--pinned (traceforge-search--selected))
        (traceforge-search--draw)))))

(defun traceforge-search--up ()
  "向上選取。"
  (interactive)
  (traceforge-search--move -1))

(defun traceforge-search--down ()
  "向下選取。"
  (interactive)
  (traceforge-search--move 1))

(defun traceforge-search--tools-column ()
  "將焦點移至可用工具的第一筆。"
  (interactive)
  (setq traceforge-search--tool-index 0)
  (traceforge-search--draw-recent))

(defun traceforge-search--files-column ()
  "將焦點移回最近的檔案。"
  (interactive)
  (setq traceforge-search--tool-index nil)
  (traceforge-search--draw-recent))

(defun traceforge-search--selected ()
  "取得選取項目。"
  (if traceforge-search--tool-index
      (cons 'tool (cdr (nth traceforge-search--tool-index traceforge-search--tools)))
    (nth traceforge-search--index traceforge-search--items)))

(defun traceforge-search--recent ()
  "從最近使用紀錄取得檔案清單，優先選取上一個檔案。"
  (let* ((history (traceforge-workbench-history traceforge-search--edited))
         (editor (traceforge-workbench-editor-window))
         (current (buffer-local-value 'buffer-file-name (window-buffer editor))))
    (setq traceforge-search--tools
          (mapcar (lambda (tool)
                    (cons (replace-regexp-in-string "[[:cntrl:]]+" " " (substring-no-properties (car tool)))
                          (cdr tool)))
                  (traceforge-workbench-tools))
          traceforge-search--tool-index nil
          traceforge-search--items (mapcar (lambda (name) (cons 'file name)) history)
          traceforge-search--index (if (and (cdr history) (equal (car history) current)) 1 0)))
  (traceforge-search--draw-recent))

(defun traceforge-search--target (item)
  "在 ITEM 所在行依完整名稱定位，查無時保留原索引位置。"
  (let ((case-fold-search nil)
        (name (regexp-quote (traceforge-symbol-name item)))
        (pos (traceforge-symbol-position item)))
    (save-restriction
      (widen)
      (save-excursion
        (goto-char pos)
        (beginning-of-line)
        (if (re-search-forward (concat "\\_<" name "\\_>") (line-end-position) t)
            (match-beginning 0)
          pos)))))

(defun traceforge-search--jump (item)
  "跳轉至已開啟文件的 ITEM，舊結果先更新再讓使用者重新選擇。"
  (unless (and (traceforge-symbols-valid-p item)
               (memq (traceforge-symbol-buffer item) (traceforge-workbench-tabs)))
    (traceforge-search--changed)
    (user-error "文件已變更，請重新選擇符號"))
  (let ((path (traceforge-symbol-file item)))
    (unless (and (file-regular-p path) (file-readable-p path))
      (user-error "無法開啟檔案 %s" path))
    (traceforge-search-close)
    ;; 符號來自開啟中的分頁，保留磁碟變更提示與日後存檔時的版本檢查。
    (let ((query-about-changed-file nil) (revert-without-query nil))
      (traceforge-workbench-open path)))
  (unless (and (eq (current-buffer) (traceforge-symbol-buffer item))
               (traceforge-symbols-valid-p item))
    (user-error "文件已變更，請重新搜尋"))
  (let ((pos (traceforge-search--target item)))
    (unless (<= (point-min) pos (point-max)) (widen))
    (goto-char pos)
    (deactivate-mark)
    (run-hooks 'traceforge-workbench-move-hook)))

(defun traceforge-search--confirm ()
  "開啟目前的選取項目。"
  (interactive)
  (let* ((item (traceforge-search--selected)) (path (cdr item)))
    (unless item (user-error "沒有可開啟的項目"))
    (pcase (car item)
      ('action (traceforge-search--execute path))
      ('symbol (traceforge-search--jump path))
      ('tool
       (traceforge-search-close)
       (traceforge-workbench-focus)
       (traceforge-actions-execute path))
      ('file
       (unless (and (file-regular-p path) (file-readable-p path))
         (user-error "無法開啟檔案 %s" path))
       (traceforge-search-close)
       (traceforge-workbench-open path)))))

(defun traceforge-search--execute (id)
  "確認來源可執行 ID 才收合彈窗。"
  (unless (traceforge-search--allowed id)
    (user-error "目前無法使用動作 %s" id))
  (traceforge-search-close)
  (traceforge-actions-execute id))

(defvar traceforge-search--frame nil "導覽用的子視窗。")
(defvar traceforge-search--origin nil "開啟彈窗時聚焦的窗格。")
(defvar traceforge-search--history nil "各搜尋分頁的上次查詢。")
(defvar traceforge-search--query nil "單行查詢緩衝區。")
(defvar-local traceforge-search--field nil "目前是否為單行搜尋欄。")

(defconst traceforge-search--tabs
  '((all . "All") (classes . "Classes") (files . "Files") (symbols . "Symbols") (actions . "Actions"))
  "搜尋分頁順序與標籤。")

(defun traceforge-search--previous-files ()
  "列出目前編輯器之外的最近檔案。"
  (let* ((editor (traceforge-workbench-editor-window))
         (current (buffer-local-value 'buffer-file-name (window-buffer editor))))
    (cl-loop for path in (traceforge-workbench-history)
             unless (equal current path) collect (cons 'file path))))

(defun traceforge-search--matching (query candidates)
  "使用 Emacs 內建補全從 CANDIDATES 篩選含有 QUERY 的項目。"
  (let ((completion-ignore-case t)
        (completion-regexp-list (list (regexp-quote query))))
    (all-completions "" candidates)))

(defun traceforge-search--actions (query)
  "在動作名稱及識別碼內搜尋 QUERY。"
  (let* ((names (cl-loop for (id . _) in (traceforge-actions-catalog)
                         collect (cons (concat (traceforge-actions-name id) " " id) id)))
         (matches (traceforge-search--matching query names)))
    (cl-loop for key in (sort matches #'string-lessp)
             collect (cons 'action (cdr (assoc key names))))))

(defun traceforge-search--allowed (id)
  "檢查來源窗格的動作 ID 情境。"
  (and (window-live-p traceforge-search--origin)
       (with-current-buffer (window-buffer traceforge-search--origin)
         (traceforge-actions-available-p id))))

(defun traceforge-search--action-label (id)
  "顯示動作 ID 的名稱、鍵位與情境。"
  (let ((name (traceforge-actions-name id))
        (keys (mapconcat #'traceforge-actions-key-name (traceforge-actions-keys id) "     ")))
    (concat (if (traceforge-search--allowed id) name
              (propertize (concat name "   Disabled") 'face 'shadow))
            "      " (propertize keys 'face 'shadow))))

(defvar traceforge-search--failure nil "目前檔案列舉失敗的原因。")

(defvar traceforge-search--started nil "目前彈窗是否已嘗試列舉。")
(defvar traceforge-search--stderr nil "分開接收診斷，避免將錯誤文字當作檔名。")
(defvar traceforge-search--paths nil "已收到的專案相對路徑。")
(defvar traceforge-search--fragment "" "跨越兩批輸出的不完整路徑。")
(defconst traceforge-search--failed "檔案列舉失敗" "無法取得完整清單時的提示。")

(defun traceforge-search--collect (process text)
  "從目前 PROCESS 的 TEXT 依 NUL 分隔符收取完整路徑。"
  (when (eq process traceforge-search--process)
    (let* ((data (concat traceforge-search--fragment text))
           (start 0) end)
      (while (setq end (string-search "\0" data start))
        (let ((name (subst-char-in-string ?\\ ?/ (substring data start end))))
          (push (string-remove-prefix "./" name) traceforge-search--paths))
        (setq start (1+ end)))
      (setq traceforge-search--fragment (substring data start))
      (traceforge-search--schedule t))))

(defun traceforge-search--finish (process _event)
  "清除已結束的 PROCESS，保留已收到的有效檔案。"
  (when (and (eq process traceforge-search--process)
             (memq (process-status process) '(exit signal failed)))
    (setq traceforge-search--process nil)
    (unless (and (eq (process-status process) 'exit)
                 (memq (process-exit-status process) '(0 1)))
      (setq traceforge-search--failure traceforge-search--failed))
    (traceforge-search--unschedule)
    (traceforge-search--schedule)))

(defun traceforge-search--enumerate (program directory)
  "在 DIRECTORY 啟動 PROGRAM，回傳列舉專案相對路徑的行程。"
  (let ((default-directory (file-name-as-directory directory)))
    (make-process
     :name "TraceForge files" :connection-type 'pipe :noquery t
     :coding 'utf-8-unix :stderr (setq traceforge-search--stderr
                                    (generate-new-buffer " *File diagnostics*"))
     :command (list program "--no-config" "--files" "--hidden" "--no-require-git"
                    "--null" "--glob" "!.git" "--" ".")
     :filter #'traceforge-search--collect :sentinel #'traceforge-search--finish)))

(defun traceforge-search--start ()
  "使用獨立的參數列舉專案，不將使用者查詢傳給外部程式。"
  (setq traceforge-search--started t)
  (condition-case err
      (let* ((rg (traceforge-text-search-program))
             (directory (and rg (traceforge-text-search-directory (traceforge-workbench-root)))))
        (cond ((not rg) (setq traceforge-search--failure "找不到 rg"))
              ((not directory)
               (setq traceforge-search--failure "系統字碼頁無法表示專案路徑，且沒有可用的短路徑"))
              (t (setq traceforge-search--process (traceforge-search--enumerate rg directory)))))
    (file-error
     (setq traceforge-search--failure
           (concat traceforge-search--failed "  " (error-message-string err))))))

(defun traceforge-search--stop ()
  "中止本次列舉，在行程回報結束之前解除關聯。"
  (traceforge-search--unschedule)
  (setq traceforge-search--pinned nil)
  (let ((process traceforge-search--process))
    (setq traceforge-search--process nil traceforge-search--started nil
          traceforge-search--paths nil traceforge-search--fragment "")
    (when (and process (process-live-p process)) (delete-process process))
    (when (buffer-live-p traceforge-search--stderr)
      (kill-buffer traceforge-search--stderr)
      (setq traceforge-search--stderr nil))))

(defun traceforge-search--emphasize (text query)
  "依內建 flex 命中的位置在 TEXT 標示 QUERY。"
  (unless (or (string-empty-p query) (string-empty-p text))
    (let* ((completion-styles '(flex)) (completion-ignore-case t)
           (first (car (completion-all-completions query (list text) nil (length query))))
           (dark (equal (plist-get (traceforge-appearance-current) :theme) "Islands Dark"))
           (style (list :background (if dark "#876a2a" "#f2d081"))))
      (dolist (pos (and first (get-text-property 0 'flex-matches first)))
        (add-face-text-property pos (1+ pos) style nil text))))
  text)

(defun traceforge-search--file-label (value query)
  "標示 VALUE 中符合 QUERY 的檔名和目錄，檔名在前。"
  (let* ((full (file-name-absolute-p query))
         (path (if full (copy-sequence value)
                 (file-relative-name value (traceforge-workbench-root))))
         (text (traceforge-search--emphasize path (subst-char-in-string ?\\ ?/ query)))
         (end (length (file-name-directory text))))
    (if (zerop end) text
      ;; 檔名函式會丟棄文字屬性，以子字串保留已命中的字元。
      (add-face-text-property 0 end 'shadow t text)
      (concat (substring text end) "    " (substring text 0 (1- end))))))

(defun traceforge-search--symbol-label (item query)
  "繪製 ITEM 的名稱、已知容器和檔案位置，僅在名稱標示 QUERY。"
  (let ((container (traceforge-symbol-container item))
        (name (copy-sequence (traceforge-symbol-name item))))
    (concat (propertize (if (eq (traceforge-symbol-kind item) 'class) "Ⓒ  " "ⓢ  ") 'face 'font-lock-type-face)
            (traceforge-search--emphasize name query)
            (when container (propertize (concat " of " container) 'face 'shadow))
            (propertize (format "     %s:%d" (file-name-nondirectory (traceforge-symbol-file item))
                               (traceforge-symbol-line item)) 'face 'shadow))))

(defun traceforge-search--label (kind value)
  "依 KIND 繪製 VALUE，標示符合的區段。"
  (let ((query (traceforge-search--text)))
    (pcase kind
      ('action (traceforge-search--emphasize (traceforge-search--action-label value) query))
      ('symbol (traceforge-search--symbol-label value query))
      (_ (traceforge-search--file-label value query)))))

(defconst traceforge-search--input-height 44 "查詢區的邏輯高度。")
(defvar traceforge-search--folded nil "搜尋結果區是否收合。")
(defvar traceforge-search--height 0 "展開後的目標內容高度。")

(defun traceforge-search--show-list ()
  "將搜尋結果放在目前查詢欄的下方。"
  (let* ((window-min-height 1) (window-resize-pixelwise t)
         (input (get-buffer-window traceforge-search--query t))
         (results (split-window input (traceforge-popup-px traceforge-search--input-height) 'below t)))
    (set-window-buffer results traceforge-search--results)))

(defun traceforge-search--fold (empty)
  "清單與查詢都為空時設定 EMPTY，維持搜尋框的頂端位置。"
  (unless (eq traceforge-search--folded empty)
    (when empty (delete-window (get-buffer-window traceforge-search--results t)))
    (setq traceforge-search--folded empty)
    (traceforge-search--size)
    (unless empty (traceforge-search--show-list))))

(defun traceforge-search--page ()
  "只繪製包含所選項目的結果頁，保留提示空間。"
  (let* ((height (- traceforge-search--height (traceforge-popup-px 116)))
         (rows (max 1 (- (/ height (traceforge-popup-px traceforge-search--row-height)) 2)))
         (start (* rows (/ traceforge-search--index rows)))
         (total (length traceforge-search--items)))
    (cl-loop for (kind . value) in (nthcdr start traceforge-search--items)
             for i from start below (+ start rows)
             for label = (traceforge-search--label kind value)
             do (insert (traceforge-search--cell label i nil) "\n"))
    (when (> total (+ start rows))
      (insert (propertize (format "    %d more…" (- total start rows)) 'face 'shadow)))))

(defun traceforge-search--diagnostics ()
  "只在文件符號分頁列出不支援索引與索引失敗的檔案數。"
  (when (and (traceforge-search--symbol-tab-p)
             (> (+ traceforge-search--unsupported traceforge-search--errors) 0))
    (let ((unsupported (when (> traceforge-search--unsupported 0)
                         (format "%d 個已開啟檔案不支援符號" traceforge-search--unsupported)))
          (failed (when (> traceforge-search--errors 0)
                    (format "%d 個已開啟檔案索引失敗" traceforge-search--errors))))
      (insert (propertize (concat "    " (string-join (delq nil (list unsupported failed)) "    "))
                          'face 'warning)
              "\n"))))

(defun traceforge-search--draw ()
  "繪製目前查詢的結果。"
  (with-current-buffer traceforge-search--results
    (let ((inhibit-read-only t))
      (erase-buffer)
      (traceforge-search--diagnostics)
      (cond ((and traceforge-search--failure (memq traceforge-search--tab '(all files))
                  (not (string-empty-p (traceforge-search--text))))
             (insert (propertize traceforge-search--failure 'face 'warning) "\n"))
            ((and (not traceforge-search--items) (not (string-empty-p (traceforge-search--text))))
             (insert (traceforge-search--space 16 traceforge-search--row-height)
                     (if (or traceforge-search--process traceforge-search--timer) "Searching…" "No matches")
                     "\n")))
      (traceforge-search--page)
      (traceforge-search--footer)
      (goto-char (point-min)))))

(defun traceforge-search--unschedule ()
  "取消排程中的查詢。"
  (when traceforge-search--timer
    (cancel-timer traceforge-search--timer)
    (setq traceforge-search--timer nil)))

(defun traceforge-search--large-p ()
  "已收到超過一千零二十四條路徑時，合併較多批次並允許中斷。"
  (nthcdr 1024 traceforge-search--paths))

(defun traceforge-search--schedule (&optional batch)
  "大量檔案的中途資料 BATCH 合併更新，列舉結束與查詢重試優先。"
  (unless traceforge-search--timer
    (let ((delay (if (and batch (traceforge-search--large-p)) 0.1 0.02)))
      (setq traceforge-search--timer (run-at-time delay nil #'traceforge-search--update)))))

(defun traceforge-search--changed (&rest _change)
  "輸入改變時不沿用舊選取。"
  (setq traceforge-search--unsupported 0 traceforge-search--errors 0
        traceforge-search--pinned nil traceforge-search--items nil
        traceforge-search--index 0)
  (traceforge-search--update))

(defun traceforge-search--candidates (query)
  "用內建 flex 篩選 QUERY，僅在繪製可見列時標示命中位置。"
  ;; Emacs 31 直接使用 flex 的內建比對函式。缺少此函式時走一般補全介面。
  (let ((completion-ignore-case t))
    (if (fboundp 'completion--flex-cost-gotoh)
        (all-completions "" traceforge-search--paths
                         (lambda (path) (completion--flex-cost-gotoh query path)))
      (let* ((completion-styles '(flex))
             (matches (completion-all-completions query traceforge-search--paths nil (length query))))
        (cl-loop while (consp matches) collect (substring-no-properties (pop matches)))))))

(defun traceforge-search--ordered (query root)
  "分組排列符合 QUERY 的專案檔案，再以 ROOT 組成完整路徑。"
  (let ((paths (sort (traceforge-search--candidates query) #'string-lessp))
        (groups (make-vector 5 nil))
        (literal (regexp-quote query))
        (case-fold-search t))
    ;; 由末往前分組，每組自動保留路徑順序。
    (mapc (lambda (path)
            (let* ((name (file-name-nondirectory path))
                   (start (string-match-p literal name))
                   (rank (cond ((eq start 0) (if (= (length query) (length name)) 0 1))
                               (start 2) ((string-match-p literal path) 3) (t 4)))
                   (item (cons 'file (concat root path))))
              (aset groups rank (cons item (aref groups rank)))))
          (nreverse paths))
    groups))

(defun traceforge-search--symbol-tab-p ()
  "目前分頁是否只查文件符號。"
  (memq traceforge-search--tab '(classes symbols)))

(defun traceforge-search--needs-symbols (query)
  "目前分頁是否需要為 QUERY 取得符號。"
  (and (not (string-empty-p query))
       (or (eq traceforge-search--tab 'all) (traceforge-search--symbol-tab-p))))

(defun traceforge-search--documents ()
  "收集各文件當下的符號，以單一文件為可沿用的單位。"
  (let (items (unsupported 0) (errors 0))
    (dolist (buffer (traceforge-workbench-tabs))
      (let ((result (traceforge-symbols-read buffer)))
        (pcase (plist-get result :problem)
          ('unsupported (cl-incf unsupported))
          ('failed (cl-incf errors))
          (_ (push (plist-get result :items) items))))
      (when (input-pending-p) (throw 'traceforge-search-pending t)))
    (setq traceforge-search--unsupported unsupported
          traceforge-search--errors errors)
    items))

(defun traceforge-search--file-groups (query)
  "以 QUERY 的相對路徑分級比對，絕對路徑只接受精確命中。"
  (let ((value (subst-char-in-string ?\\ ?/ query)))
    (if (string-match-p "\\`[a-zA-Z]:/" value)
        (vector (when (file-regular-p value) (list (cons 'file (expand-file-name value))))
                nil nil nil nil)
      (traceforge-search--ordered value (traceforge-workbench-root)))))

(defun traceforge-search--symbol-before-p (a b)
  "同級候選 A 與 B 依名稱、路徑及位置排列。"
  (let ((x (cdr a)) (y (cdr b)))
    (cond ((not (equal (traceforge-symbol-name x) (traceforge-symbol-name y)))
           (string< (traceforge-symbol-name x) (traceforge-symbol-name y)))
          ((not (equal (traceforge-symbol-file x) (traceforge-symbol-file y)))
           (string< (traceforge-symbol-file x) (traceforge-symbol-file y)))
          (t (< (traceforge-symbol-position x) (traceforge-symbol-position y))))))

(defun traceforge-search--symbol-rank (name query literal)
  "以 QUERY 和等值的純文字樣式 LITERAL 比對 NAME，符號不參與路徑分級。"
  (let ((start (string-match-p literal name)))
    (cond ((eq start 0) (if (= (length query) (length name)) 0 1))
          (start 2)
          ((if (fboundp 'completion--flex-cost-gotoh)
               (completion--flex-cost-gotoh query name)
             (let ((completion-styles '(flex)))
               (completion-all-completions query (list name) nil (length query))))
           4))))

(defun traceforge-search--symbol-groups (query)
  "比對文件符號的名稱，每個層級分開保留類別與一般符號。"
  (let ((groups (make-vector 10 nil)) (literal (regexp-quote query))
        (case-fold-search t) (completion-ignore-case t)
        (classes (eq traceforge-search--tab 'classes)))
    (dolist (document (traceforge-search--documents))
      (cl-loop for item in document
               for type = (eq (traceforge-symbol-kind item) 'class)
               for rank = (and (or type (not classes))
                               (traceforge-search--symbol-rank (traceforge-symbol-name item) query literal))
               when rank do (push (cons 'symbol item) (aref groups (+ (* 2 rank) (if type 0 1))))))
    (dotimes (i (length groups))
      (aset groups i (sort (aref groups i) #'traceforge-search--symbol-before-p)))
    groups))

(defun traceforge-search--matches (query)
  "依目前的分頁取得 QUERY 的候選項目。"
  (cond ((string-empty-p query)
         (when (eq traceforge-search--tab 'all) (traceforge-search--previous-files)))
        ((eq traceforge-search--tab 'actions) (traceforge-search--actions query))
        ((eq traceforge-search--tab 'files)
         (apply #'nconc (append (traceforge-search--file-groups query) nil)))
        (t
         (let* ((all (eq traceforge-search--tab 'all))
                (symbols (traceforge-search--symbol-groups query))
                (files (and all (traceforge-search--file-groups query))))
           (nconc (cl-loop for i below 5
                           nconc (aref symbols (* i 2))
                           nconc (aref symbols (1+ (* i 2)))
                           when all nconc (aref files i))
                  (when all (traceforge-search--actions query)))))))

(defconst traceforge-search--batch-memory (* 32 1024 1024)
  "大量結果篩選期間的垃圾回收門檻下限，單位為位元組。")

(defun traceforge-search--filter (query)
  "篩選 QUERY。讀取文件或大量檔案遇到新輸入時中斷，等下一次重繪重試。"
  (if (not (or (traceforge-search--needs-symbols query)
               (and (eq traceforge-search--tab 'files) (not (string-empty-p query))
                    (traceforge-search--large-p))))
      (traceforge-search--matches query)
    (let* ((gc-cons-threshold (max gc-cons-threshold traceforge-search--batch-memory))
           (result (catch 'traceforge-search-pending
                     (while-no-input (list (traceforge-search--matches query))))))
      (if (consp result)
          (car result)
        (traceforge-search--schedule)
        'interrupted))))

(defun traceforge-search--update ()
  "依查詢內容與分頁更新結果。"
  (traceforge-search--unschedule)
  (let ((query (traceforge-search--text)))
    (when (and (memq traceforge-search--tab '(all files)) (not (string-empty-p query))
               (not traceforge-search--started))
      (traceforge-search--start))
    (let ((matches (traceforge-search--filter query)))
      (unless (eq matches 'interrupted)
        (setq traceforge-search--items matches
              traceforge-search--index
              (or (and traceforge-search--pinned
                       (cl-position traceforge-search--pinned matches :test #'equal))
                  0)))))
  (traceforge-search--fold (and (null traceforge-search--items)
                                (string-empty-p (traceforge-search--text))))
  (unless traceforge-search--folded (traceforge-search--draw)))

(defconst traceforge-search--accent "#3576ec" "搜尋框的藍色。")

(defun traceforge-search--tab-label (tab label)
  "提供能切換到 TAB 的 LABEL。"
  (let* ((frame traceforge-search--frame)
         (box (face-attribute 'tab-line-tab-current :box frame))
         (active (eq tab traceforge-search--tab))
         ;; 兩側使用固定像素留白，讓描邊不改變標籤座標。
         (padding (traceforge-search--space 10 1))
         (style (if active
                    (list :background (face-background 'tab-line-tab-current frame)
                          :box (list :line-width (- (traceforge-popup-px 1))
                                     :color (plist-get box :color)))
                  'default)))
    (traceforge-search--button
     (propertize (concat padding label padding) 'face style)
     (lambda ()
       (interactive)
       (traceforge-search--switch tab)
       (select-window (get-buffer-window traceforge-search--query t))))))

(defun traceforge-search--draw-tabs ()
  "顯示能操作的分頁並標明目前的搜尋範圍。"
  (with-current-buffer traceforge-search--header
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (traceforge-search--space 7 33))
      (dolist (pair traceforge-search--tabs)
        (insert (traceforge-search--tab-label (car pair) (cdr pair))
                (traceforge-search--space 2 1)))
      (when-let* ((scope (pcase traceforge-search--tab
                           ('files "Project Files")
                           ((or 'classes 'symbols) "Open Files"))))
        (insert (propertize " " 'display '(space :align-to (- right 17)))
                (propertize scope 'face 'shadow)))
      (goto-char (point-min)))))

(defun traceforge-search--switch (tab)
  "切換到 TAB，沿用已輸入的文字。"
  (traceforge-search--remember)
  (setq traceforge-search--tab tab)
  (traceforge-search--draw-tabs)
  (traceforge-search--changed))

(defun traceforge-search--cycle (delta)
  "從目前分頁循環移動 DELTA 頁。"
  (let* ((tabs (mapcar #'car traceforge-search--tabs))
         (index (cl-position traceforge-search--tab tabs)))
    (traceforge-search--switch (nth (mod (+ index delta) (length tabs)) tabs))))

(defun traceforge-search--next-tab ()
  "移至下一個搜尋分頁。"
  (interactive)
  (traceforge-search--cycle 1))

(defun traceforge-search--previous-tab ()
  "移至上一個搜尋分頁。"
  (interactive)
  (traceforge-search--cycle -1))

(defvar-local traceforge-search--guards nil "導覽以外的動作攔截表，僅在彈窗生效。")

(defun traceforge-search--guard-keys ()
  "依目前方案攔截背景動作，保留導覽入口與輸入欄編輯鍵。"
  (let (commands)
    (dolist (entry traceforge-search--commands)
      (let ((tab (cadr entry)))
        (push (cons (car entry) (lambda () (interactive) (traceforge-search-open tab))) commands)))
    (setq traceforge-search--guards `((t . ,(traceforge-popup-guards commands traceforge-search--field))))))

(defun traceforge-search--close-window ()
  "先收合導覽，確認已回到原父視窗後才要求 Windows 關閉該視窗。"
  (interactive)
  (when (eq (selected-frame) traceforge-search--frame)
    (let ((parent (frame-parent traceforge-search--frame)))
      (traceforge-search-close)
      (when (eq (selected-frame) parent)
        (traceforge-actions-close-window)))))

(defconst traceforge-search--maps
  `((traceforge-search--panel . ,(define-keymap "M-<f4>" #'traceforge-search--close-window))
    (traceforge-search--chooser .
     ,(define-keymap "<escape>" #'traceforge-search-close "<return>" #'traceforge-search--confirm
                     "<up>" #'traceforge-search--up "<down>" #'traceforge-search--down
                     "<left>" #'traceforge-search--tools-column
                     "<right>" #'traceforge-search--files-column))
    (traceforge-search--field .
     ,(define-keymap :parent (traceforge-editing-single-line-map)
                     "<up>" #'traceforge-search--up "<down>" #'traceforge-search--down
                     "<return>" #'traceforge-search--confirm
                     "<tab>" #'traceforge-search--next-tab
                     "<backtab>" #'traceforge-search--previous-tab
                     "S-<tab>" #'traceforge-search--previous-tab
                     "<escape>" #'traceforge-search-close)))
  "彈窗的控制鍵優先於工作台快捷鍵。")

(defconst traceforge-search--header-height 42 "分頁列的邏輯高度。")

(defun traceforge-search--size ()
  "依分頁和結果區的展開狀態配置彈窗。"
  (let* ((size (if (eq traceforge-search--tab 'recent) '(500 . 659) '(700 . 600)))
         (room (traceforge-popup-size traceforge-search--frame size (and traceforge-search--folded 87))))
    (setq traceforge-search--width (car room) traceforge-search--height (cdr room))))

(defun traceforge-search--resize ()
  "重新配置目前的查詢與結果區。"
  (traceforge-search--size)
  (when (buffer-live-p traceforge-search--query)
    (with-current-buffer traceforge-search--query (traceforge-search--clip)))
  (cond ((eq traceforge-search--tab 'recent) (traceforge-search--draw-recent))
        ((not traceforge-search--folded) (traceforge-search--draw))))

(defun traceforge-search--layout ()
  "配置標頭、搜尋列與結果窗格。"
  (let ((window-min-height 1)
        (window-resize-pixelwise t)
        (window (selected-window)))
    (let ((header (split-window window (- (traceforge-popup-px traceforge-search--header-height)) 'above t)))
      (set-window-buffer header traceforge-search--header)
      (window-preserve-size header nil t))
    (unless (eq traceforge-search--tab 'recent)
      (traceforge-search--show-list))))

(defun traceforge-search--focus ()
  "點擊沒有動作的區域時回到輸入欄或最近清單。"
  (interactive)
  (let ((buffer (or traceforge-search--query traceforge-search--results)))
    (select-window (get-buffer-window buffer t))))

(defun traceforge-search--configure-buffer (editable)
  "設定目前的導覽緩衝區，EDITABLE 非空時接受查詢文字。"
  (if editable
      (progn
        (text-mode)
        (buffer-enable-undo)
        (setq-local traceforge-search--field t))
    (special-mode)
    (use-local-map (copy-keymap (current-local-map)))
    (local-set-key [down-mouse-1] #'ignore)
    (local-set-key [mouse-1] #'traceforge-search--focus)
    (local-set-key [drag-mouse-1] #'traceforge-search--focus)
    (local-set-key [mode-line down-mouse-1] #'ignore)
    (local-set-key [mode-line mouse-1] #'traceforge-search--focus)
    (local-set-key [escape] #'traceforge-search-close)
    (traceforge-actions-suspend t))
  (setq-local traceforge-search--panel t
              mode-line-format nil header-line-format nil truncate-lines t
              cursor-type (when editable '(bar . 2))
              default-directory (traceforge-workbench-root))
  (face-remap-add-relative 'default traceforge-search--font 'mode-line))

(defun traceforge-search--make-buffer (name &optional editable)
  "建立名為 NAME 的專用緩衝區，EDITABLE 省略時唯讀。"
  (let ((buffer (generate-new-buffer name)) ready)
    (unwind-protect
        (progn
          (with-current-buffer buffer (traceforge-search--configure-buffer editable))
          (setq ready buffer))
      (unless ready (kill-buffer buffer)))))

(defvar-local traceforge-search--omissions nil "查詢欄暫時省略的文字區段。")

(defun traceforge-search--omit (start end)
  "在 START 到 END 間只顯示省略號，不變更查詢文字。"
  (when (< start end)
    (let ((part (make-overlay start end)))
      (overlay-put part 'display "…")
      (push part traceforge-search--omissions))))

(defun traceforge-search--clip ()
  "長查詢只顯示游標附近的文字，保留圖示與焦點框。"
  (mapc #'delete-overlay traceforge-search--omissions)
  (setq traceforge-search--omissions nil)
  (let* ((room (- traceforge-search--width (traceforge-popup-px 90)))
         (limit (max 4 (/ room (traceforge-popup-px 15))))
         (left (max (point-min) (- (min (point-max) (+ (point) (/ limit 3))) limit))))
    (when (and (> (buffer-size) limit)
               (or (> (buffer-size) 256)
                   (> (car (window-text-pixel-size (get-buffer-window (current-buffer) t)
                                                   (point-min) (point-max) t))
                      traceforge-search--width)))
      (traceforge-search--omit (point-min) left)
      (traceforge-search--omit (+ left limit) (point-max)))))

(defun traceforge-search--decorate ()
  "顯示搜尋圖示與聚焦框，維持單行輸入的原始內容。"
  (let* ((overlay (make-overlay (point-min) (point-max) nil nil t))
         (box `(:box (:line-width ,(- (traceforge-popup-px 2)) :color ,traceforge-search--accent)))
         (icon (propertize "  \ue721  " 'face '(:family "Segoe Fluent Icons" :height 98)))
         (end (concat " " (propertize " " 'display `(space :align-to (- right (,(traceforge-popup-px 15))))) " ")))
    (add-face-text-property 0 (length icon) box nil icon)
    (add-face-text-property 0 (length end) box nil end)
    (put-text-property 0 1 'cursor t end)
    (overlay-put overlay 'face box)
    (overlay-put overlay 'before-string
                 (concat (propertize " \n" 'face '(:height 30) 'line-height t)
                         (traceforge-search--space 7 31) icon))
    (overlay-put overlay 'after-string end)))

(defun traceforge-search--text ()
  "取得純文字查詢。"
  (with-current-buffer traceforge-search--query
    (buffer-substring-no-properties (point-min) (point-max))))

(defun traceforge-search--remember ()
  "記住目前搜尋分頁的輸入。"
  (when (and (buffer-live-p traceforge-search--query) (not (eq traceforge-search--tab 'recent)))
    (setf (alist-get traceforge-search--tab traceforge-search--history) (traceforge-search--text))))

(defun traceforge-search--restore ()
  "重開時選取該分頁的上次查詢，並從這裡開始計算復原紀錄。"
  (when-let* ((query (alist-get traceforge-search--tab traceforge-search--history)))
    (insert query)
    (setq buffer-undo-list nil)
    (unless (bobp) (traceforge-editing-select-all))))

(defun traceforge-search--display (tab)
  "建立 TAB 所需的輸入欄、清單與標頭。"
  (setq traceforge-search--frame (traceforge-popup-create "TraceForge Search"
                                                          #'traceforge-search--cleanup
                                                          #'traceforge-search--resize)
        traceforge-search--origin (traceforge-popup-origin traceforge-search--frame)
        traceforge-search--tab tab
        traceforge-search--header (traceforge-search--make-buffer " *Search Tabs*")
        traceforge-search--results (traceforge-search--make-buffer " *Search Results*")
        traceforge-search--query (unless (eq tab 'recent) (traceforge-search--make-buffer " *Search Input*" t)))
  (select-frame traceforge-search--frame)
  (if traceforge-search--query
      (progn
        (switch-to-buffer traceforge-search--query)
        (traceforge-search--restore)
        (traceforge-search--decorate)
        (add-hook 'after-change-functions #'traceforge-search--changed nil t))
    (switch-to-buffer traceforge-search--results)
    (traceforge-actions-suspend nil)
    (setq-local traceforge-search--chooser t))
  (traceforge-search--guard-keys)
  (traceforge-search--size)
  (traceforge-search--layout)
  (when traceforge-search--query
    (add-hook 'post-command-hook #'traceforge-search--clip nil t)
    (traceforge-search--clip))
  (if (eq tab 'recent)
      (traceforge-search--recent)
    (traceforge-search--draw-tabs)
    (if (traceforge-search--needs-symbols (traceforge-search--text))
        (traceforge-search--schedule)
      (traceforge-search--update)))
  (traceforge-popup-show traceforge-search--frame))

(defun traceforge-search--cleanup ()
  "保留上次查詢，停止列舉和計時，釋放導覽內容。"
  (setq traceforge-search--frame nil traceforge-search--origin nil)
  (traceforge-search--remember)
  (traceforge-search--stop)
  (dolist (buffer (list traceforge-search--header traceforge-search--query traceforge-search--results))
    (when (buffer-live-p buffer) (kill-buffer buffer)))
  (setq traceforge-search--unsupported 0 traceforge-search--errors 0
        traceforge-search--failure nil traceforge-search--folded nil
        traceforge-search--tools nil traceforge-search--tool-index nil
        traceforge-search--index 0 traceforge-search--edited nil
        traceforge-search--tab nil traceforge-search--query nil traceforge-search--results nil
        traceforge-search--header nil traceforge-search--items nil))

(defun traceforge-search-close ()
  "取消全域導覽並將焦點還給開啟彈窗的窗格。"
  (interactive)
  (when traceforge-search--frame (traceforge-popup-close traceforge-search--frame)))

(defun traceforge-search-open (tab)
  "開啟 TAB，支援 all、classes、files、symbols、actions 和 recent。"
  (unless (and traceforge-search-mode (traceforge-workbench-editor-window))
    (user-error "請先啟用全域導覽"))
  (unless (assq tab (mapcar #'cdr traceforge-search--commands))
    (user-error "無效的導覽分頁 %S" tab))
  (if (and (eq tab 'recent) (eq traceforge-search--tab 'recent))
      (traceforge-search--toggle-edited)
    (traceforge-search-close)
    (let (complete)
      (unwind-protect
          (progn (traceforge-search--display tab) (setq complete t))
        (unless complete (traceforge-search-close))))))

(defun traceforge-search--toggle-edited ()
  "切換最近檔案的編輯條件。"
  (interactive)
  (setq traceforge-search--edited (not traceforge-search--edited))
  (traceforge-search--recent))

(defun traceforge-search--install ()
  "依序加入導覽入口。"
  (dolist (entry traceforge-search--commands)
    (let ((tab (cadr entry)))
      (traceforge-actions-register (car entry)
                                   (lambda () (interactive) (traceforge-search-open tab))
                                   (list :keys (cddr entry)))
      (push (car entry) traceforge-search--installed)))
  (add-to-list 'emulation-mode-map-alists 'traceforge-search--guards)
  (add-to-list 'emulation-mode-map-alists 'traceforge-search--maps)
  (traceforge-workbench-refresh-tools))

(defun traceforge-search--uninstall ()
  "移除已登記的入口並更新工具列。"
  (traceforge-search-close)
  (setq traceforge-search--history nil)
  (setq emulation-mode-map-alists (remq 'traceforge-search--maps
                                        (remq 'traceforge-search--guards emulation-mode-map-alists)))
  (mapc #'traceforge-actions-unregister traceforge-search--installed)
  (setq traceforge-search--installed nil)
  (when (traceforge-workbench-editor-window)
    (traceforge-workbench-refresh-tools)))

(defun traceforge-search--enable ()
  "啟用中途失敗時只撤回這次加入的動作。"
  (let (complete)
    (unwind-protect
        (progn
          (unless (traceforge-workbench-editor-window) (user-error "請先啟動工作台"))
          (traceforge-search--install)
          (setq complete t))
      (unless complete
        (setq traceforge-search-mode nil)
        (traceforge-search--uninstall)))))

(define-minor-mode traceforge-search-mode
  "工作台啟動後啟用全域導覽，停用時撤回所有入口。"
  :global t :group 'editing
  (if traceforge-search-mode
      (unless traceforge-search--installed (traceforge-search--enable))
    (traceforge-search--uninstall)))

(provide 'traceforge-search)
;;; traceforge-search.el ends here
