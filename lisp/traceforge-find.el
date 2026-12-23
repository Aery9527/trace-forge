;;; traceforge-find.el --- 檔內尋找與取代 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-editing)
(require 'traceforge-workbench)

(defvar traceforge-find--timer nil "等待繼續計數的計時器。")

(defvar traceforge-find--query nil "本次工作階段的查詢欄。")
(defvar traceforge-find--replacement nil "本次工作階段的取代欄。")
(defvar traceforge-find--file nil "尋找列操作的文件。")
(defvar traceforge-find--expanded nil "是否顯示取代欄。")
(defvar-local traceforge-find--field nil "目前緩衝區的輸入欄用途。")
(defvar-local traceforge-find--active nil "是否為目前尋找中的編輯器。")

(defun traceforge-find--document ()
  "取得工作台正在編輯的檔案。"
  (let ((editor (traceforge-workbench-editor-window)))
    (unless (and editor (memq (window-buffer editor) (traceforge-workbench-tabs)))
      (user-error "請先開啟檔案"))
    (window-buffer editor)))

(defvar traceforge-find--writing nil "正在套用本次取代，不重新處理每一筆變更。")
(defvar traceforge-find--excluded nil "排除項目的起訖標記。")
(defvar traceforge-find--preserve-point nil "文件變更時保留輸入位置，分批計數時比對先前選取。")
(defvar traceforge-find--zero nil "最近巡覽的零長結果，包含文件、編輯版本與位置。")
(defvar traceforge-find--strict nil "單筆零長取代後只往後找，避免自動重複取代。")
(defvar traceforge-find--origin nil "進入搜尋時的游標位置。")
(defvar traceforge-find--selection nil "開啟時的選取範圍，使用兩端標記跟隨編輯。")
(defvar traceforge-find--scope nil "是否只搜尋原選取範圍。")
(defvar traceforge-find--case nil "是否區分大小寫。")
(defvar traceforge-find--word nil "是否只搜尋完整單字。")
(defvar traceforge-find--regexp nil "是否以 Emacs 正規表示式搜尋。")
(defvar traceforge-find--hits [] "按順序排列的符合項目，每項保留整數位置與子群組。")
(defvar traceforge-find--index nil "目前項目在結果向量中的索引。")
(defvar traceforge-find--problem nil "目前查詢無法執行的原因。")
(defvar traceforge-find--marks nil "本次搜尋建立的文字標記。")
(defvar traceforge-find--wrap nil "上次遇到邊界的巡覽方向。")
(defconst traceforge-find--highlight-limit 200 "同時顯示的背景標記上限。")

(defun traceforge-find--text (field)
  "讀取 FIELD 的純文字。"
  (if (buffer-live-p field)
      (with-current-buffer field (buffer-substring-no-properties (point-min) (point-max)))
    ""))

(defun traceforge-find--pattern ()
  "為內建搜尋提供查詢式，完整單字採用包含底線的符號邊界。"
  (let* ((text (traceforge-find--text traceforge-find--query))
         (pattern (if traceforge-find--regexp text (regexp-quote text))))
    (if traceforge-find--word (concat "\\_<\\(?:" pattern "\\)\\_>") pattern)))

(defun traceforge-find--start ()
  "取得目前範圍的起點。"
  (if traceforge-find--scope (marker-position (car traceforge-find--selection)) (point-min)))

(defconst traceforge-find--batch-size 512 "每次讓出操作權前最多收集的筆數。")

(defun traceforge-find--batch (start &optional budget)
  "從 START 收集最多 BUDGET 筆，回傳後續位置與逆序結果。省略時掃完。"
  (let ((case-fold-search (not traceforge-find--case))
        (pattern (traceforge-find--pattern))
        (limit (if traceforge-find--scope (marker-position (cdr traceforge-find--selection))
                 (point-max)))
        hits done next)
    (save-excursion
      (goto-char start)
      (while (and (not done) (not (eq budget 0)) (re-search-forward pattern limit t))
        (push (match-data t) hits)
        (when budget (cl-decf budget))
        (when (= (match-beginning 0) (point))
          (setq done (= (point) limit))
          (forward-char (if done 0 1))))
      (when (and (eq budget 0) (not done)) (setq next (point))))
    (cons next hits)))

(defun traceforge-find--scan (start)
  "從 START 重新掃描整個範圍，用於立即要求完整結果的操作。"
  (vconcat (nreverse (cdr (traceforge-find--batch start)))))

(defun traceforge-find--cancel ()
  "取消前次查詢延後的工作。"
  (when traceforge-find--timer (cancel-timer traceforge-find--timer))
  (setq traceforge-find--timer nil))

(defun traceforge-find--clear ()
  "移除所有搜尋標記與位置資訊。"
  (traceforge-find--cancel)
  (mapc #'delete-overlay traceforge-find--marks)
  (setq traceforge-find--marks nil traceforge-find--hits [] traceforge-find--index nil
        traceforge-find--problem nil traceforge-find--wrap nil))

(defun traceforge-find--excluded-p (hit)
  "HIT 的起迄位置是否與任一排除項目相同。"
  (seq-some (lambda (pair) (and (= (car hit) (car pair)) (= (cadr hit) (cdr pair))))
            traceforge-find--excluded))

(defun traceforge-find--mark (hit face)
  "用 FACE 標記目前文件的 HIT。"
  (let ((mark (make-overlay (car hit) (cadr hit))))
    (overlay-put mark 'face (if (traceforge-find--excluded-p hit) '(:strike-through t) face))
    (overlay-put mark 'priority (if (eq face 'region) 102 101))
    (push mark traceforge-find--marks)))

(defun traceforge-find--coordinate (position)
  "取得目前文件與版本中的 POSITION。"
  (list (current-buffer) (buffer-chars-modified-tick) position))

(defun traceforge-find--position ()
  "記下文件視窗內的游標和選取狀態。"
  (list (window-point (traceforge-workbench-editor-window)) (mark t) mark-active))

(defun traceforge-find--select (index &optional preserve)
  "在編輯區標記 INDEX。PRESERVE 非空時只畫標記，保留原選取和捲動位置。"
  (setq traceforge-find--index index traceforge-find--wrap nil)
  (mapc #'delete-overlay traceforge-find--marks)
  (setq traceforge-find--marks nil)
  (let ((hit (and index (aref traceforge-find--hits index)))
        (editor (traceforge-workbench-editor-window)))
    (with-selected-window editor
      (when traceforge-find--file
        (dotimes (i (min traceforge-find--highlight-limit (length traceforge-find--hits)))
          (traceforge-find--mark (aref traceforge-find--hits i) 'highlight)))
      (when (and hit traceforge-find--file) (traceforge-find--mark hit 'region))
      (cond
       (preserve nil)
       (hit
        (goto-char (cadr hit))
        (setq traceforge-find--zero
              (and (= (car hit) (cadr hit)) (traceforge-find--coordinate (point))))
        (set-mark (car hit))
        (setq deactivate-mark nil)
        (unless (pos-visible-in-window-p) (recenter)))
       (traceforge-find--timer (deactivate-mark))
       (traceforge-find--origin
        (deactivate-mark)
        (goto-char traceforge-find--origin))))))

(defun traceforge-find--publish (items anchor)
  "從 ANCHOR 或重新定位的游標選出 ITEMS 中的目前項目。"
  (setq traceforge-find--hits (vconcat items))
  (let* ((position (traceforge-find--position))
         (preserve (and traceforge-find--preserve-point
                        (not (equal position traceforge-find--preserve-point))))
         (from (if preserve (car position) anchor))
         (strict (and traceforge-find--strict (not preserve)))
         (index (and items (or (cl-position-if (lambda (hit) (>= (car hit) from))
                                               traceforge-find--hits)
                               (unless (or strict traceforge-find--timer) 0)))))
    (traceforge-find--select index (or preserve (and strict (not index))))
    (unless preserve (setq traceforge-find--preserve-point (traceforge-find--position)))))

(defun traceforge-find--count (start collected anchor)
  "接續 START 處的計數，保留已收集的 COLLECTED 與起點 ANCHOR。"
  (setq traceforge-find--timer nil)
  (with-current-buffer traceforge-find--file
    (let* ((batch (traceforge-find--batch start traceforge-find--batch-size))
           (items (nconc (cdr batch) collected)))
      (if (not (car batch))
          (traceforge-find--publish (nreverse items) anchor)
        (setq traceforge-find--timer
              (run-at-time 0.015 nil #'traceforge-find--continue (car batch) items anchor))
        (unless collected (traceforge-find--publish (reverse items) anchor))))))

(defun traceforge-find--guard (count)
  "執行可中斷的計數 COUNT，避免錯誤逸出變更通知而移除監聽。"
  (condition-case failure
      (let ((inhibit-quit nil)) (funcall count))
    ((error quit)
     (traceforge-find--clear)
     (setq traceforge-find--problem (error-message-string failure))
     (message "%s" traceforge-find--problem))))

(defun traceforge-find--continue (start collected anchor)
  "在輸入或計時器中從 START 續算 COLLECTED，維持起點 ANCHOR。"
  (traceforge-find--guard (lambda () (traceforge-find--count start collected anchor)))
  (traceforge-find--draw))

(defun traceforge-find--refresh (&optional anchor preserve strict)
  "從 ANCHOR 或原游標處顯示結果，PRESERVE 保留編輯游標，STRICT 禁止自動循環。"
  (setq traceforge-find--preserve-point preserve traceforge-find--strict strict)
  (unless strict (setq traceforge-find--zero nil))
  (unless anchor (setq traceforge-find--excluded nil))
  (traceforge-find--clear)
  (with-current-buffer traceforge-find--file
    (if (string-empty-p (traceforge-find--text traceforge-find--query))
        (progn (traceforge-find--select nil preserve) (traceforge-find--draw))
      (traceforge-find--continue (traceforge-find--start) nil (or anchor traceforge-find--origin)))))

(defvar-local traceforge-find--trim nil "欄位兩端暫時省略的文字區段。")
(defvar-local traceforge-find--decoration nil "不屬於輸入內容的欄位控制項。")
(defvar-local traceforge-find--scale 1.0 "介面使用的顯示縮放倍率。")
(defconst traceforge-find--focus-color "#3576ec" "聚焦欄位的藍色外框。")

(defun traceforge-find--px (units)
  "將邏輯像素 UNITS 轉成螢幕像素。"
  (round (* traceforge-find--scale units)))

(defun traceforge-find--omit (a b)
  "以省略號暫時顯示 A 到 B 的內容，原始文字保持不變。"
  (when (< a b)
    (let ((overlay (make-overlay a b)))
      (overlay-put overlay 'display "…")
      (push overlay traceforge-find--trim))))

(defun traceforge-find--clip (width)
  "限制輸入文字的顯示寬度 WIDTH，始終保留游標附近的內容。"
  (mapc #'delete-overlay traceforge-find--trim)
  (setq traceforge-find--trim nil)
  (let* ((capacity (max 4 (floor (/ width 14.0))))
         (left (max (point-min) (- (min (point-max) (+ (point) (/ capacity 3))) capacity)))
         (right (min (point-max) (+ left capacity))))
    (when (and (> (buffer-size) capacity)
               (or (> (buffer-size) 256)
                   (> (string-pixel-width (buffer-string) (current-buffer))
                      (traceforge-find--px width))))
      (traceforge-find--omit (point-min) left)
      (traceforge-find--omit right (point-max)))))

(defun traceforge-find--button (label hint action)
  "建立顯示 LABEL、說明 HINT 的按鈕。ACTION 為 nil 時停用。"
  (let ((text (propertize label 'help-echo hint)))
    (if action
        (propertize text 'keymap (define-keymap "<down-mouse-1>" #'ignore "<mouse-1>" action)
                    'mouse-face (list :inherit 'highlight :underline t)
                    'pointer 'hand)
      (propertize text 'face 'shadow))))

(defun traceforge-find--align (x)
  "將下一個控制項對齊邏輯座標 X。"
  (propertize " " 'display `(space :align-to (,(traceforge-find--px x)))))

(defun traceforge-find--clear-query ()
  "清除搜尋文字並將焦點放回查詢欄。"
  (interactive)
  (select-window (get-buffer-window traceforge-find--query))
  (erase-buffer))

(defun traceforge-find--option (label hint action)
  "為選項 LABEL、HINT 和 ACTION 標示目前的開關狀態。"
  (let ((text (traceforge-find--button label hint action))
        (active (pcase action
                  ('traceforge-find-toggle-case traceforge-find--case)
                  ('traceforge-find-toggle-word traceforge-find--word)
                  ('traceforge-find-toggle-regexp traceforge-find--regexp)
                  ('traceforge-find-toggle-scope traceforge-find--scope))))
    (if active (propertize text 'face 'highlight) text)))

(defun traceforge-find--options ()
  "建立查詢欄內的文字選項與清空按鈕。"
  (concat (if (zerop (buffer-size)) "      "
            (traceforge-find--button "  ×   " "Clear" #'traceforge-find--clear-query))
          (traceforge-find--option "  Cc  " "Match Case" #'traceforge-find-toggle-case)
          (traceforge-find--option "  W  " "Words" #'traceforge-find-toggle-word)
          (traceforge-find--option "  .*  " "Emacs regexp" #'traceforge-find-toggle-regexp)))

(defun traceforge-find--navigation ()
  "產生計數、巡覽及關閉按鈕。"
  (let ((ready (> (length traceforge-find--hits) 0)))
    (concat "      " (truncate-string-to-width (traceforge-find--status) 16 nil nil "…") "     "
            (traceforge-find--button "  ↑  " "Previous" (and ready #'traceforge-find-previous))
            (traceforge-find--button "  ↓  " "Next" (and ready #'traceforge-find-next))
            (traceforge-find--option "  ▤  " "In Selection"
                                     (and traceforge-find--selection #'traceforge-find-toggle-scope))
            (propertize " " 'display '(space :align-to (- right 5)))
            (traceforge-find--button "  ×  " "Close" #'traceforge-find-close))))

(defun traceforge-find--framed (label hint action)
  "為取代按鈕 LABEL 和提示 HINT 加上框線，沒有 ACTION 時停用。"
  (let ((text (traceforge-find--button label hint action)))
    (add-face-text-property 0 (length text) (traceforge-find--box nil) nil text)
    text))

(defun traceforge-find--replace-buttons ()
  "根據文件權限與排除狀態顯示可執行的取代動作。"
  (let* ((active traceforge-find--index)
         (writable (and (> (length traceforge-find--hits) 0)
                        (not (buffer-local-value 'buffer-read-only traceforge-find--file))))
         (excluded (and active (traceforge-find--excluded-p (aref traceforge-find--hits active))))
         (label (if excluded "Include" "Exclude")))
    (concat "    "
            (traceforge-find--framed "   Replace   " "Replace"
                                     (and writable active (not excluded) #'traceforge-find-replace-one))
            "  " (traceforge-find--framed "   Replace All   " "Replace All"
                                          (and writable #'traceforge-find-replace-all))
            "  " (traceforge-find--framed (concat "   " label "   ") label
                                          (and active #'traceforge-find-exclude)))))

(defun traceforge-find--box (active)
  "產生聚焦狀態 ACTIVE 的欄位外框。"
  `(:box (:line-width ,(- (traceforge-find--px (if active 2 1)))
          :color ,(if active traceforge-find--focus-color (face-foreground 'mode-line-inactive)))))

(defun traceforge-find--prefix (query box)
  "建立查詢列 QUERY 或取代列的左側操作與輸入框 BOX。"
  (let* ((height (traceforge-find--px (if query 31 28)))
         (space (propertize " " 'display `(space :width (,(traceforge-find--px 8))
                                               :height (,height) :ascent 65)))
         (toggle (if traceforge-find--expanded "  ﹀ " "  〉 "))
         (icon (propertize "  \ue721   " 'face 'traceforge-workbench-symbol)))
    (add-face-text-property 0 (length icon) box nil icon)
    (concat (when query (propertize " \n" 'face '(:height 38) 'line-height t))
            space
            (when query (traceforge-find--button toggle "Toggle Replace"
                                                 #'traceforge-find-toggle-replace))
            (traceforge-find--align 42) icon)))

(defun traceforge-find--suffix (query edge box)
  "建立查詢欄 QUERY 或取代欄至 EDGE 的輸入區與框線 BOX。"
  (let ((text (concat (if (= 0 (buffer-size))
                          (propertize (if query "Search" "Replace") 'face 'shadow)
                        " ")
                      (when query (traceforge-find--align (- edge 126)))
                      (when query (traceforge-find--options))
                      (traceforge-find--align (- edge 4)) " ")))
    (add-face-text-property 0 (length text) box nil text)
    (put-text-property 0 1 'cursor t text)
    text))

(defun traceforge-find--paint (window)
  "為 WINDOW 的欄位附加控制項，不改變內容、選取或復原記錄。"
  (with-current-buffer (window-buffer window)
    (let* ((width (floor (/ (window-body-width window t) traceforge-find--scale)))
           (edge (max 160 (min 524 (- width 256))))
           (query (eq traceforge-find--field 'query))
           (box (traceforge-find--box (eq window (selected-window))))
           (after (concat (traceforge-find--suffix query edge box)
                          (if query (traceforge-find--navigation)
                            (traceforge-find--replace-buttons)))))
      (traceforge-find--clip (- edge (if query 210 88)))
      (when (overlayp traceforge-find--decoration)
        (delete-overlay traceforge-find--decoration))
      (setq traceforge-find--decoration (make-overlay (point-min) (point-max) nil nil t))
      (overlay-put traceforge-find--decoration 'face box)
      (overlay-put traceforge-find--decoration 'before-string (traceforge-find--prefix query box))
      (overlay-put traceforge-find--decoration 'after-string after))))

(defun traceforge-find--draw (&optional _frame)
  "更新畫面上可見的輸入欄，可由主視窗 _FRAME 的焦點或尺寸改變觸發。"
  (when traceforge-find--file
    (dolist (field (list traceforge-find--query traceforge-find--replacement))
      (when-let* ((_ (buffer-live-p field)) (window (get-buffer-window field t)))
        (traceforge-find--paint window)))))

(defun traceforge-find--changed (&rest _)
  "查詢文字改變時更新文件中的符合項目。"
  (when (and traceforge-find--file (eq (current-buffer) traceforge-find--query))
    (save-match-data (traceforge-find--refresh)))
  (when (eq traceforge-find--field 'replacement) (traceforge-find--draw)))

(defun traceforge-find--file-changed (&rest _)
  "外部編輯立即使舊位置失效，待輸入暫停後再計數。"
  (unless traceforge-find--writing
    (traceforge-find--clear)
    (setq traceforge-find--excluded nil
          traceforge-find--timer (run-at-time 0.1 nil #'traceforge-find--refresh nil t))))

(defun traceforge-find--manual-selection-p ()
  "確認編輯區有別於目前自動反白項目的手動選取。"
  (when (and (eq (current-buffer) traceforge-find--file) (use-region-p))
    (let ((hit (and traceforge-find--index (aref traceforge-find--hits traceforge-find--index))))
      (not (and hit (= (region-beginning) (car hit)) (= (region-end) (cadr hit)))))))

(defun traceforge-find--capture (limit)
  "記住選取範圍，有 LIMIT 時直接限制範圍，否則用單行選取預填查詢。"
  (let* ((a (region-beginning)) (b (region-end))
         (text (unless limit (buffer-substring-no-properties a b))))
    (setq traceforge-find--selection (cons (copy-marker a) (copy-marker b t))
          traceforge-find--scope (or limit (string-match-p "[\r\n]" text)))
    (set-marker traceforge-find--origin a)
    (unless traceforge-find--scope
      (with-current-buffer traceforge-find--query
        (let ((inhibit-modification-hooks t))
          (erase-buffer)
          (insert text))))))

(defun traceforge-find--attach (file &optional switched)
  "記住 FILE 的游標與選取。切換文件 SWITCHED 時保留查詢。"
  (with-selected-window (traceforge-workbench-editor-window)
    (add-hook 'after-change-functions #'traceforge-find--file-changed nil t)
    (setq traceforge-find--file file traceforge-find--active t
          traceforge-find--origin (point-marker)
          traceforge-find--selection nil traceforge-find--scope nil)
    (when (and (not switched) (use-region-p)) (traceforge-find--capture nil)))
  (traceforge-find--refresh))

(defun traceforge-find--make-field (kind)
  "建立用途為 KIND 的可編輯輸入欄。"
  (let ((buffer (generate-new-buffer (if (eq kind 'query) " Search" " Replace"))))
    (with-current-buffer buffer
      (text-mode)
      (buffer-enable-undo)
      (face-remap-add-relative 'default 'traceforge-workbench-chrome)
      (setq-local traceforge-find--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
      (add-hook 'post-command-hook #'traceforge-find--draw nil t)
      (add-hook 'after-change-functions #'traceforge-find--changed nil t)
      (setq-local traceforge-find--field kind truncate-lines t cursor-type '(bar . 2)
                  cursor-in-non-selected-windows nil))
    buffer))

(defun traceforge-find--focus (buffer)
  "將焦點切到 BUFFER 並選取原有文字。"
  (select-window (get-buffer-window buffer))
  (goto-char (point-max))
  (unless (bobp)
    (push-mark (point-min) t t)
    (setq deactivate-mark nil)))

(defun traceforge-find--tab ()
  "切換查詢與取代欄。"
  (interactive)
  (if (and traceforge-find--expanded (eq traceforge-find--field 'query))
      (traceforge-find--focus traceforge-find--replacement)
    (traceforge-find--focus traceforge-find--query)))

(defun traceforge-find--paste ()
  "貼上純文字，移除尾端換行，不把多行資料截斷。"
  (interactive)
  (let ((text (replace-regexp-in-string "[\r\n]+\\'" ""
                                        (substring-no-properties (current-kill 0)))))
    (when (string-match-p "[\r\n]" text) (user-error "尋找與取代欄只接受單行"))
    (atomic-change-group
      (when (use-region-p) (delete-region (region-beginning) (region-end)))
      (insert text))
    (deactivate-mark)))

(defconst traceforge-find--maps
  `((traceforge-find--field .
     ,(define-keymap "<escape>" #'traceforge-find-close
                     "<tab>" #'traceforge-find--tab "<backtab>" #'traceforge-find--tab
                     "S-<tab>" #'traceforge-find--tab
                     "<return>" #'traceforge-find--enter
                     "S-<return>" #'traceforge-find-previous
                     "<remap> <traceforge-editing-paste>" #'traceforge-find--paste
                     "<remap> <traceforge-editing-duplicate>" #'ignore
                     "<remap> <traceforge-editing-delete-line>" #'ignore
                     "<remap> <traceforge-editing-newline>" #'ignore
                     "<remap> <traceforge-editing-before>" #'ignore
                     "<remap> <traceforge-editing-join>" #'ignore
                     "<remap> <traceforge-editing-comment>" #'ignore))
    (traceforge-find--active . ,(define-keymap "<escape>" #'traceforge-find-close)))
  "尋找欄優先處理焦點切換，編輯器只在顯示搜尋列時接管 Escape。")

(defun traceforge-find--show (expanded)
  "顯示查詢欄，EXPANDED 非空時加上取代欄。"
  (let ((file (traceforge-find--document))
        (manual (traceforge-find--manual-selection-p)))
    (unless (buffer-live-p traceforge-find--query)
      (setq traceforge-find--query (traceforge-find--make-field 'query)))
    (unless (buffer-live-p traceforge-find--replacement)
      (setq traceforge-find--replacement (traceforge-find--make-field 'replacement)))
    (traceforge-workbench-show-bar traceforge-find--query (and expanded traceforge-find--replacement))
    (setq traceforge-find--expanded expanded)
    (when (or manual (not (eq file traceforge-find--file))) (traceforge-find--attach file))
    (traceforge-find--focus traceforge-find--query)
    (traceforge-find--draw)))

(defconst traceforge-find--commands
  '(("Find" traceforge-find-open "C-f" "M-<f3>")
    ("Replace" traceforge-find-replace "C-r")
    ("FindNext" traceforge-find-next "<f3>" "C-l")
    ("FindPrevious" traceforge-find-previous "S-<f3>" "C-S-l")
    ("FindWordAtCaret" traceforge-find-word "C-<f3>")
    ("ToggleFindInSelection" traceforge-find-toggle-scope "C-M-e"))
  "Windows 的檔內尋找動作。")
(defvar traceforge-find--installed nil "目前已註冊的動作。")

(defun traceforge-find--detach ()
  "停止監聽先前的文件，釋放標記。"
  (when (buffer-live-p traceforge-find--file)
    (with-current-buffer traceforge-find--file
      (remove-hook 'after-change-functions #'traceforge-find--file-changed t)
      (setq traceforge-find--active nil)))
  (traceforge-find--clear)
  (setq traceforge-find--file nil traceforge-find--origin nil traceforge-find--excluded nil
        traceforge-find--scope nil traceforge-find--selection nil))

(defun traceforge-find--switch (file)
  "輸入列切換至 FILE 或即將從工作台移除。"
  (when traceforge-find--file
    (traceforge-find--detach)
    (if file (traceforge-find--attach file t)
      (setq traceforge-find--expanded nil))))

(defun traceforge-find--disable ()
  "移除本模組已註冊的動作。"
  (traceforge-find-close)
  (remove-hook 'window-selection-change-functions #'traceforge-find--draw)
  (remove-hook 'window-size-change-functions #'traceforge-find--draw)
  (remove-hook 'traceforge-workbench-bar-hook #'traceforge-find--switch)
  (setq emulation-mode-map-alists (remq 'traceforge-find--maps emulation-mode-map-alists))
  (dolist (field (list traceforge-find--query traceforge-find--replacement))
    (when (buffer-live-p field) (kill-buffer field)))
  (setq traceforge-find--query nil traceforge-find--replacement nil traceforge-find--zero nil
        traceforge-find--case nil traceforge-find--word nil traceforge-find--regexp nil)

  (dolist (id traceforge-find--installed) (traceforge-actions-unregister id))
  (setq traceforge-find--installed nil))

(defun traceforge-find--enable ()
  "將尋找動作加入編輯區。"
  (add-hook 'window-selection-change-functions #'traceforge-find--draw)
  ;; 等工作台完成側欄的寬度調整，再計算輸入區和右側按鈕的位置。
  (add-hook 'window-size-change-functions #'traceforge-find--draw 85)
  (add-hook 'traceforge-workbench-bar-hook #'traceforge-find--switch)
  (add-to-list 'emulation-mode-map-alists 'traceforge-find--maps)

  (dolist (entry traceforge-find--commands)
    (traceforge-actions-register (car entry) (cadr entry) (list :context 'editor :keys (cddr entry)))
    (push (car entry) traceforge-find--installed)))

(define-minor-mode traceforge-find-mode
  "啟用或卸下工作階段內的尋找動作。"
  :global t :group 'editing
  (cond
   ((not traceforge-find-mode) (traceforge-find--disable))
   ((not traceforge-find--installed)
    (condition-case failure
        (traceforge-find--enable)
      (error
       (setq traceforge-find-mode nil)
       (traceforge-find--disable)
       (signal (car failure) (cdr failure)))))))

(defun traceforge-find-open ()
  "開啟檔內尋找。"
  (interactive)
  (traceforge-find--show nil))

(defun traceforge-find-replace ()
  "開啟取代列。"
  (interactive)
  (traceforge-find--show t))

(defun traceforge-find--enter ()
  "查詢欄往後找，取代欄則取代目前項目。"
  (interactive)
  (if (eq traceforge-find--field 'replacement)
      (traceforge-find-replace-one)
    (traceforge-find-next)))

(defun traceforge-find--at-point (direction)
  "計算從目前編輯器游標按 DIRECTION 巡覽的目標序號。"
  (let* ((forward (> direction 0))
         (from (if (use-region-p)
                   (if forward (region-end) (region-beginning))
                 (point)))
         (skip (equal traceforge-find--zero (traceforge-find--coordinate from)))
         (eligible (lambda (hit)
                     (and (not (and skip (= (car hit) (cadr hit) from)))
                          (if forward (>= (car hit) from) (<= (cadr hit) from))))))
    (or (cl-position-if eligible traceforge-find--hits :from-end (not forward))
        (if forward (length traceforge-find--hits) -1))))

(defun traceforge-find--navigate (direction)
  "往 DIRECTION 找下一筆，同方向再次越界才循環。"
  (let ((file (traceforge-find--document))
        (text (traceforge-find--text traceforge-find--query)))
    (when (string-empty-p text) (user-error "請先輸入查詢"))
    (when (or traceforge-find--timer (not traceforge-find--file))
      (traceforge-find--cancel)
      (setq traceforge-find--problem nil)
      (traceforge-find--guard
       (lambda ()
         (with-current-buffer file
           (setq traceforge-find--hits (traceforge-find--scan (traceforge-find--start)))))))
    (let* ((size (length traceforge-find--hits))
           (target (if (and traceforge-find--field traceforge-find--index)
                       (+ traceforge-find--index direction)
                     (with-selected-window (traceforge-workbench-editor-window)
                       (traceforge-find--at-point direction)))))
      (cond
       (traceforge-find--problem (message "%s" traceforge-find--problem))
       ((zerop size) (message "找不到 %s" text))
       ((or (<= 0 target (1- size)) (eq direction traceforge-find--wrap))
        (traceforge-find--select (mod target size)))
       (t (setq traceforge-find--wrap direction)
          (message "已到達邊界，再按 %s 繼續" (if (> direction 0) "F3" "Shift+F3")))))))

(defun traceforge-find-next ()
  "尋找下一處符合項目。"
  (interactive)
  (traceforge-find--navigate 1)
  (traceforge-find--draw))

(defun traceforge-find-previous ()
  "尋找上一處符合項目。"
  (interactive)
  (traceforge-find--navigate -1)
  (traceforge-find--draw))

(defun traceforge-find-word ()
  "尋找游標下的完整單字，不開啟輸入列。"
  (interactive)
  (traceforge-find--document)
  (traceforge-find-close)
  (traceforge-workbench-focus)
  (let* ((range (or (bounds-of-thing-at-point 'symbol) (user-error "游標下沒有單字")))
         (text (buffer-substring-no-properties (car range) (cdr range))))
    (unless (buffer-live-p traceforge-find--query)
      (setq traceforge-find--query (traceforge-find--make-field 'query)))
    (with-current-buffer traceforge-find--query
      (erase-buffer)
      (insert text))
    (setq traceforge-find--word t traceforge-find--regexp nil traceforge-find--wrap nil)
    (goto-char (cdr range))
    (deactivate-mark)
    (traceforge-find-next)))

(defun traceforge-find--status ()
  "產生尋找列目前的狀態文字。"
  (cond (traceforge-find--problem traceforge-find--problem)
        (traceforge-find--wrap (if (> traceforge-find--wrap 0) "F3  ↑" "Shift+F3  ↓"))
        (traceforge-find--timer "…")
        ((string-empty-p (traceforge-find--text traceforge-find--query)) "")
        (t (format "%d/%d" (if traceforge-find--index (1+ traceforge-find--index) 0)
                   (length traceforge-find--hits)))))

(defun traceforge-find-close ()
  "關閉輸入列並返回文件。"
  (interactive)
  (when traceforge-find--file
    (traceforge-find--detach)
    (setq traceforge-find--expanded nil)
    (traceforge-workbench-hide-bar)))

(defun traceforge-find-toggle-case ()
  "切換大小寫選項。"
  (interactive)
  (unless traceforge-find--file (user-error "請先開啟尋找列"))
  (setq traceforge-find--case (not traceforge-find--case))
  (traceforge-find--refresh))

(defun traceforge-find-toggle-word ()
  "切換完整單字選項。"
  (interactive)
  (unless traceforge-find--file (user-error "請先開啟尋找列"))
  (setq traceforge-find--word (not traceforge-find--word))
  (traceforge-find--refresh))

(defun traceforge-find-toggle-regexp ()
  "切換正規表示式選項。"
  (interactive)
  (unless traceforge-find--file (user-error "請先開啟尋找列"))
  (setq traceforge-find--regexp (not traceforge-find--regexp))
  (traceforge-find--refresh))

(defun traceforge-find-toggle-scope ()
  "切換選取範圍選項。"
  (interactive)
  (if (traceforge-find--manual-selection-p)
      (traceforge-find--capture t)
    (unless traceforge-find--selection (user-error "請先選取要搜尋的範圍"))
    (setq traceforge-find--scope (not traceforge-find--scope)))
  (traceforge-find--refresh))

(defun traceforge-find-toggle-replace ()
  "展開或收合取代欄。"
  (interactive)
  (traceforge-find--show (not traceforge-find--expanded)))

(defun traceforge-find--apply (items)
  "由後往前取代 ITEMS，讓位置與子群組不受先前取代影響。"
  (let ((text (traceforge-find--text traceforge-find--replacement))
        (traceforge-find--writing t))
    (undo-boundary)
    (atomic-change-group
      (dolist (hit items)
        (set-match-data hit)
        (replace-match text t (not traceforge-find--regexp))))
    (undo-boundary)
    (point)))

(defun traceforge-find--targets (all)
  "重新核對符合項目，ALL 非空時回傳反向排列的全部目標。"
  (when (or (string-empty-p (traceforge-find--text traceforge-find--query))
            traceforge-find--problem)
    (user-error "請先輸入有效查詢"))
  (let* ((current (and traceforge-find--index (aref traceforge-find--hits traceforge-find--index)))
         (matches (cdr (traceforge-find--batch (traceforge-find--start)))))
    (setq matches (seq-remove #'traceforge-find--excluded-p matches))
    (if all (or matches (user-error "找不到符合項目"))
      (unless (member current matches) (user-error "目前項目已變更，請重新尋找"))
      (list current))))

(defun traceforge-find--after-zero (end)
  "零長取代後停在插入文字的 END，下一筆須在其後。"
  (set-window-point (traceforge-workbench-editor-window) end)
  (deactivate-mark)
  (setq traceforge-find--zero (traceforge-find--coordinate end))
  (traceforge-find--refresh (1+ end) nil t))

(defun traceforge-find--edit (all)
  "在目前文件套用取代，ALL 非空時一併取代全部符合項目。"
  (unless (and traceforge-find--expanded (eq traceforge-find--file (traceforge-find--document)))
    (user-error "請先開啟取代列"))
  (when (and (not all) traceforge-find--timer (not traceforge-find--index))
    (user-error "尚在計數，請稍後再取代"))
  (with-current-buffer traceforge-find--file
    (when buffer-read-only (user-error "唯讀文件不能取代"))
    (save-match-data
      (condition-case failure
          (let* ((targets (traceforge-find--targets all))
                 (anchor (traceforge-find--apply targets)))
            (if (and (not all) (= (caar targets) (cadar targets)))
                (traceforge-find--after-zero anchor)
              (traceforge-find--refresh anchor)))
        (error (user-error "無法取代  %s" (error-message-string failure)))))))

(defun traceforge-find-replace-one ()
  "取代目前項目並跳至下一筆。"
  (interactive)
  (traceforge-find--edit nil))

(defun traceforge-find-replace-all ()
  "以一次可復原的操作取代所有符合項目。"
  (interactive)
  (traceforge-find--edit t))

(defun traceforge-find-exclude ()
  "切換目前項目的排除狀態，並跳至下一筆。"
  (interactive)
  (unless (and traceforge-find--expanded traceforge-find--index)
    (user-error "沒有可排除的項目"))
  (let ((hit (aref traceforge-find--hits traceforge-find--index)))
    (with-current-buffer traceforge-find--file
      (let ((pair (cons (copy-marker (car hit) t) (copy-marker (cadr hit)))))
        (if (member pair traceforge-find--excluded)
            (setq traceforge-find--excluded (delete pair traceforge-find--excluded))
          (push pair traceforge-find--excluded)))))
  (traceforge-find--select traceforge-find--index)
  (traceforge-find-next))

(provide 'traceforge-find)
;;; traceforge-find.el ends here
