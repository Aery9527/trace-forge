;;; traceforge-trust-ui.el --- 專案信任提示 -*- lexical-binding: t; -*-
(require 'traceforge-trust)
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-popup)
(require 'face-remap)

(defconst traceforge-trust-ui--id "ShowTrustProjectDialog" "全域信任動作。")
(defconst traceforge-trust-ui--title-height 42 "確認窗標題列的邏輯高度。")
(defconst traceforge-trust-ui--first-height 50 "首次詢問的標題列邏輯高度。")
(defconst traceforge-trust-ui--line 22 "內文每行的邏輯高度。")
(defconst traceforge-trust-ui--banner-height 40 "安全模式提示的邏輯高度。")
(defconst traceforge-trust-ui--trust "Trust project…" "文件提示的確認入口。")
(defconst traceforge-trust-ui--more "Read more" "文件提示的說明入口。")
(defconst traceforge-trust-ui--font '(:family "Segoe UI" :height 98) "介面文字字型。")
(defconst traceforge-trust-ui--normal "Safe mode, limited functionality." "安全模式的簡短說明。")
(defconst traceforge-trust-ui--full (concat traceforge-trust-ui--normal " Trust the project to access full IDE functionality.")
  "安全模式的完整說明。")
(defconst traceforge-trust-ui--failure "Safe mode. Trust settings could not be read." "讀取選擇失敗時的說明。")
(defconst traceforge-trust-ui--short "Safe mode." "窄視窗的最短說明。")

(defvar traceforge-trust-ui--root nil "啟用模式時的專案根。")
(defvar traceforge-trust-ui--allowed nil "目前可否顯示信任入口。")
(defvar traceforge-trust-ui--issue nil "目前讀取失敗的原因。")
(defvar traceforge-trust-ui--scale 1.0 "每個邏輯像素對應的實體像素數。")
(defvar traceforge-trust-ui--layout nil "目前顯示的提示內容規格。")
(defvar traceforge-trust-ui--widths nil "依目前內容預先量得的提示寬度與規格。")
(defvar traceforge-trust-ui--timer nil "待重排提示的計時器。")
(defvar traceforge-trust-ui--frame nil "目前的確認或說明窗。")

(defun traceforge-trust-ui--px (size)
  "將邏輯距離 SIZE 轉為實體像素。"
  (round (* size traceforge-trust-ui--scale)))

(defun traceforge-trust-ui--space (width height)
  "指定實體寬 WIDTH 和邏輯高 HEIGHT 的留白。"
  (propertize " " 'display `(space :width (,(max 1 width)) :height (,(traceforge-trust-ui--px height))
                                :ascent ,(cond ((memq height (list traceforge-trust-ui--title-height traceforge-trust-ui--first-height)) 78)
                                               ((= height traceforge-trust-ui--line) 72)
                                               (t 64)))))

(defun traceforge-trust-ui--measure (text)
  "量出介面文字 TEXT 的實體寬度。"
  (string-pixel-width (propertize text 'face traceforge-trust-ui--font)))

(defun traceforge-trust-ui--icon (size)
  "產生指定點數 SIZE 的警告圖示。"
  (propertize "\ue7ba" 'face `(traceforge-appearance-warning-icon
                              (:family "Segoe Fluent Icons" :height ,(* size 10)))
              'display (if (= size 11) '(raise -0.1) '(raise -0.31))))

(defun traceforge-trust-ui--read ()
  "取得目前選擇，記下可操作範圍與讀取錯誤。"
  (setq traceforge-trust-ui--issue nil traceforge-trust-ui--allowed (traceforge-trust-allowed-p traceforge-trust-ui--root))
  (let ((choice (traceforge-trust-choice traceforge-trust-ui--root)))
    (when (and (equal choice '(preview)) (not (string-match-p "\\`[/\\\\][/\\\\]" traceforge-trust-ui--root)))
      ;; 匿名預覽也可能是暫時讀取失敗。再確認記錄以取得完整原因。
      (condition-case err
          (progn
            (traceforge-trust-locations)
            (setq choice (traceforge-trust-choice traceforge-trust-ui--root))
            (when (equal choice '(preview))
              (setq traceforge-trust-ui--issue "無法讀取 trust.json，請稍後重試。")))
        (user-error (setq traceforge-trust-ui--issue (error-message-string err)))))
    (car choice)))

(defun traceforge-trust-ui--trusted-p ()
  "重讀目前專案的信任選擇，只接受明確或繼承的信任。"
  (eq (traceforge-trust-ui--read) 'trusted))

(defun traceforge-trust-ui--options ()
  "依可用操作與錯誤決定各種提示的最小寬度。"
  (let* ((trust (and traceforge-trust-ui--allowed traceforge-trust-ui--trust))
         (last (or trust traceforge-trust-ui--more))
         (both (if trust (list trust traceforge-trust-ui--more) (list traceforge-trust-ui--more)))
         (buttons (+ (traceforge-trust-ui--measure traceforge-trust-ui--more)
                     (if trust (+ (traceforge-trust-ui--px 20) (traceforge-trust-ui--measure trust)) 0)))
         (texts (if traceforge-trust-ui--issue (list traceforge-trust-ui--failure traceforge-trust-ui--short)
                  (list traceforge-trust-ui--full traceforge-trust-ui--normal traceforge-trust-ui--short))))
    (append (mapcar (lambda (text)
                      (list (+ (traceforge-trust-ui--px 77) (traceforge-trust-ui--measure text) buttons) text both))
                    texts)
            (list (list (+ (traceforge-trust-ui--px 32) buttons) nil both)
                  (list 0 nil (list last))))))

(defun traceforge-trust-ui--choice (width)
  "選出符合 WIDTH 實體像素的提示內容。"
  (seq-find (lambda (item) (<= (car item) width)) traceforge-trust-ui--widths))

(defun traceforge-trust-ui--link (text)
  "以 TEXT 建立保留原窗格焦點的提示列操作。"
  (let ((command (if (equal text traceforge-trust-ui--trust) #'traceforge-trust-ui--ask #'traceforge-trust-ui--help)))
    (propertize text 'face (list 'traceforge-appearance-warning-link traceforge-trust-ui--font)
                'mouse-face '(:underline t) 'pointer 'hand
                'keymap (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                       "<header-line> <drag-mouse-1>" #'ignore
                                       "<header-line> <mouse-1>" command))))

(defun traceforge-trust-ui--banner (width)
  "為 WIDTH 個實體像素組成一列有警告底色的提示。"
  (pcase-let* ((`(,_ ,text ,links) (traceforge-trust-ui--choice width))
               (buttons (mapconcat #'traceforge-trust-ui--link links
                                   (traceforge-trust-ui--space (traceforge-trust-ui--px 20) traceforge-trust-ui--banner-height)))
               (pad (+ (traceforge-trust-ui--px 20) (string-pixel-width buttons)))
               (start (concat (traceforge-trust-ui--space (traceforge-trust-ui--px (if text 16 2)) traceforge-trust-ui--banner-height)
                              (when text (concat (traceforge-trust-ui--icon 11)
                                                 (traceforge-trust-ui--space (traceforge-trust-ui--px 8) traceforge-trust-ui--banner-height)
                                                 text))
                              (propertize " " 'display `(space :align-to (- right (,pad)))))))
    (let ((line (concat start buttons (propertize " " 'display '(space :align-to (+ right-fringe (12)))))))
      (add-face-text-property 0 (length line) (list 'traceforge-appearance-warning-banner traceforge-trust-ui--font) t line)
      line)))

(defun traceforge-trust-ui--width ()
  "回傳目前編輯區的實體寬度。"
  (window-pixel-width (traceforge-workbench-editor-window)))

(defun traceforge-trust-ui--display ()
  "在重繪之外依最新狀態更新提示。"
  (setq traceforge-trust-ui--timer nil)
  (when (and traceforge-trust-ui--widths (traceforge-workbench-editor-window))
    (let ((width (traceforge-trust-ui--width)))
      (traceforge-workbench-set-notice "[untrusted]" (traceforge-trust-ui--banner width))
      (setq traceforge-trust-ui--layout (traceforge-trust-ui--choice width)))))

(defun traceforge-trust-ui--resize (frame)
  "僅當 FRAME 寬度跨過提示門檻時排定重繪，不查詢記錄。"
  (let ((editor (traceforge-workbench-editor-window)))
    (when (and traceforge-trust-ui--widths editor (eq frame (window-frame editor))
               (not traceforge-trust-ui--timer)
               (not (eq traceforge-trust-ui--layout (traceforge-trust-ui--choice (traceforge-trust-ui--width)))))
      (setq traceforge-trust-ui--timer (run-at-time 0 nil #'traceforge-trust-ui--display)))))

(defvar traceforge-trust-ui-session-hook nil "本次信任識別子改變時執行的無參數函式。")

(defvar traceforge-trust-ui--session nil "本視窗持續信任目前專案期間共用的識別子。")
(defvar traceforge-trust-ui--saving nil "確認信任的保存流程是否仍在進行。")

(defun traceforge-trust-ui-session ()
  "回傳目前工作台最近確認的信任識別子。"
  (and traceforge-trust-ui--session
       (equal traceforge-trust-ui--root (traceforge-workbench-root))
       traceforge-trust-ui--session))

(defun traceforge-trust-ui--notify-session (receiver)
  "通知 RECEIVER 重新確認信任，失敗時讓其他接收者繼續。"
  (condition-case failure
      (funcall receiver)
    ((error quit) (message "信任期間變更通知失敗。%s" (error-message-string failure))))
  nil)

(defun traceforge-trust-ui--notice (trusted)
  "依 TRUSTED 清除提示或重建可用內容。"
  (let ((previous traceforge-trust-ui--session))
    (setq traceforge-trust-ui--session
          (and trusted traceforge-trust-ui--root (not traceforge-trust-ui--saving)
               (or previous (make-symbol "trust"))))
    (unless (eq previous traceforge-trust-ui--session)
      (run-hook-wrapped 'traceforge-trust-ui-session-hook #'traceforge-trust-ui--notify-session))
    (when traceforge-trust-ui--timer (cancel-timer traceforge-trust-ui--timer))
    (setq traceforge-trust-ui--timer nil traceforge-trust-ui--layout nil
          traceforge-trust-ui--widths (unless trusted (traceforge-trust-ui--options)))
    ;; 持續受信任時，文件提示由顯示該提示的功能管理。
    (cond ((not trusted) (traceforge-trust-ui--display))
          ((not (and previous (eq previous traceforge-trust-ui--session)))
           (traceforge-workbench-set-notice nil nil)))))

(defun traceforge-trust-ui--refresh ()
  "啟用或選擇變更後更新目前專案。"
  (when traceforge-trust-ui--root (traceforge-trust-ui--notice (traceforge-trust-ui--trusted-p))))

(defconst traceforge-trust-ui--warning
  "Project tools may execute potentially malicious code from this folder. If you don't trust the source, stay in safe mode."
  "未信任專案的操作風險。")
(defconst traceforge-trust-ui--limit "此目錄無法信任。網路共用、磁碟根、家目錄及家目錄的祖先都不能新增為信任位置。"
  "禁止信任的目錄範圍。")
(defconst traceforge-trust-ui--guide
  '("安全模式可以瀏覽、搜尋和編輯檔案。"
    "信任後，開啟 Go 會自動啟動 gopls，純 Java 會以 JDK 執行 JDT LS。"
    "Python 以 Node.js 執行 basedpyright，可能執行指定的 Python 直譯器。"
    "服務可能採用專案上層設定、讀取專案外的相依套件與原始碼。啟動時加 -NoLsp 可略過本次連線。"
    "信任不是沙箱。已啟用的本機外掛另行管理，不受這項選擇限制。"
    "在 Settings → Appearance & Behavior → Trusted Locations 移除信任位置並套用。若上層仍受信任，專案會沿用該選擇。")
  "不連線的本機說明。")
(defconst traceforge-trust-ui--blue "#3871e1" "Islands 預設按鈕的底色。")
(defconst traceforge-trust-ui--order '(trust stay help) "確認頁的焦點順序。")
(defvar traceforge-trust-ui--first nil "目前是否從首次詢問進入。")
(defvar traceforge-trust-ui--parent nil "首次詢問時可供信任的上層目錄。")
(defvar traceforge-trust-ui--checked nil "首次詢問是否已勾選上層。")
(defvar traceforge-trust-ui--buffer nil "用於目前彈窗的專用緩衝區。")
(defvar traceforge-trust-ui--origin nil "開窗當下的專案根。")
(defvar traceforge-trust-ui--page nil "目前頁面，確認、直接開啟的說明或確認頁的說明。")
(defvar traceforge-trust-ui--focus nil "目前使用鍵盤可執行的按鈕。")
(defvar traceforge-trust-ui--error nil "確認頁上需保留的錯誤原因。")
(defvar traceforge-trust-ui--wait nil "是否提示需要停止連按。")
(defvar traceforge-trust-ui--last nil "最近一次可能造成重複確認的按鍵時間。")
(defvar traceforge-trust-ui--offset 0 "目前略過的內文行數。")
(defvar traceforge-trust-ui--lines nil "依目前視窗寬度分行的內容。")
(defvar traceforge-trust-ui--count 0 "可見內文行數。")
(defvar traceforge-trust-ui--room nil "目前內容區可用的邏輯寬高。")

(defun traceforge-trust-ui--literal (path)
  "將 PATH 內的雙向控制字元顯示為字碼。"
  (replace-regexp-in-string "[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]"
                            (lambda (match) (format "[U+%04X]" (aref match 0)))
                            (substring-no-properties path) t t))

(defun traceforge-trust-ui--cut (name count)
  "保留 NAME 頭尾合計 COUNT 個字元。"
  (concat (substring name 0 (/ (1+ count) 2)) "…"
          (substring name (- (length name) (/ count 2)))))

(defun traceforge-trust-ui--label (path template margin)
  "將 PATH 的末段填入 TEMPLATE，預留 MARGIN 邏輯像素並附完整路徑。"
  (let* ((full (traceforge-trust-ui--literal path))
         (name (file-name-nondirectory (directory-file-name full)))
         (width (traceforge-trust-ui--px (- (car traceforge-trust-ui--room) margin)))
         (low 0) (high (length name)))
    (while (< low high)
      (let* ((mid (/ (+ low high 1) 2))
             (label (format template (traceforge-trust-ui--cut name mid))))
        (if (<= (traceforge-trust-ui--measure label) width) (setq low mid) (setq high (1- mid)))))
    (propertize (format template (if (<= (traceforge-trust-ui--measure (format template name)) width)
                                     name (traceforge-trust-ui--cut name low)))
                'help-echo full)))

(defun traceforge-trust-ui--heading ()
  "回傳依頁面及專案決定的標題。"
  (cond ((not (eq traceforge-trust-ui--page 'confirm)) "Safe Mode")
        (traceforge-trust-ui--first (traceforge-trust-ui--label traceforge-trust-ui--origin "Trust and Open Project '%s'?" 116))
        (t "Trust Project?")))

(defun traceforge-trust-ui--paths ()
  "首次詢問的說明頁列出完整的可選目錄。"
  (when traceforge-trust-ui--first
    (list (concat "專案  " (traceforge-trust-ui--literal traceforge-trust-ui--origin))
          (when traceforge-trust-ui--parent (concat "上層  " (traceforge-trust-ui--literal traceforge-trust-ui--parent))))))

(defun traceforge-trust-ui--body ()
  "回傳目前頁面的純文字。"
  (if (eq traceforge-trust-ui--page 'confirm)
      (string-join (delq nil (list (and traceforge-trust-ui--wait "請停止按鍵一秒後再確認")
                                   traceforge-trust-ui--error traceforge-trust-ui--warning)) "\n")
    (string-join (append (delq nil (append (list traceforge-trust-ui--issue (unless traceforge-trust-ui--allowed traceforge-trust-ui--limit))
                                               (traceforge-trust-ui--paths)))
                         traceforge-trust-ui--guide) "\n")))

(defun traceforge-trust-ui--break (text width)
  "取出 TEXT 第一行可放入 WIDTH 實體像素的長度，優先於空白處斷行。"
  (let ((low 1) (high (min (length text) width)))
    (while (< low high)
      (let ((mid (/ (+ low high 1) 2)))
        (if (<= (traceforge-trust-ui--measure (substring text 0 mid)) width)
            (setq low mid)
          (setq high (1- mid)))))
    (if (or (= low (length text)) (not (string-match-p "[A-Za-z0-9]" (substring text low (1+ low)))))
        low
      (or (cl-position ?\s text :from-end t :end low :start 1) low))))

(defun traceforge-trust-ui--wrap (width)
  "以寬度 WIDTH 排列各段內文，保留長路徑中的所有文字。"
  (let (rows)
    (dolist (line (split-string (substring-no-properties (traceforge-trust-ui--body)) "[\r\n]+" t))
      (while (> (length line) 0)
        (let ((end (traceforge-trust-ui--break line width)))
          (push (substring line 0 end) rows)
          (setq line (if (and traceforge-trust-ui--first (eq traceforge-trust-ui--page 'details)) (substring line end)
                       (string-trim-left (substring line end)))))))
    (nreverse rows)))

(defun traceforge-trust-ui--align (distance)
  "以 DISTANCE 邏輯像素自右側對齊。"
  (propertize " " 'display `(space :align-to (- right (,(traceforge-trust-ui--px distance))))))

(defun traceforge-trust-ui--face (id)
  "依焦點和主題決定 ID 的邊框及底色。"
  (let* ((dark (equal (plist-get (traceforge-appearance-current) :theme) "Islands Dark"))
         (edge (cond ((eq id traceforge-trust-ui--focus) (if dark "#f7f8f9" "#191a1c"))
                     ((eq id 'parent) (face-background 'mode-line))
                     (t (if dark "#40434a" "#d1d3d9"))))
         (width (traceforge-trust-ui--px (if (eq id traceforge-trust-ui--focus) 2 1))))
    `(:box (:line-width ,(- width) :color ,edge)
           ,@(when (eq id 'trust) (list :foreground "#ffffff" :background traceforge-trust-ui--blue)))))

(defun traceforge-trust-ui--button (id label width)
  "將 LABEL 置中於 WIDTH 邏輯像素的 ID 按鈕。"
  (let ((side (traceforge-trust-ui--space (/ (- (traceforge-trust-ui--px width) (traceforge-trust-ui--measure label)) 2) 25)))
    (propertize (concat side label side) 'face (traceforge-trust-ui--face id) 'traceforge-trust-ui-button id
                'pointer 'hand)))

(defun traceforge-trust-ui--title ()
  "繪製警告圖示、標題及適用的關閉按鈕。"
  (let ((height (if traceforge-trust-ui--first traceforge-trust-ui--first-height traceforge-trust-ui--title-height)))
    (insert (traceforge-trust-ui--space (traceforge-trust-ui--px 20) height)
            (traceforge-trust-ui--icon 18) (traceforge-trust-ui--space (traceforge-trust-ui--px (if traceforge-trust-ui--first 18 12)) height)
            (propertize (traceforge-trust-ui--heading) 'face '(:weight semi-bold))))
  (unless traceforge-trust-ui--first
    (insert (traceforge-trust-ui--align 24)
            (propertize "×" 'traceforge-trust-ui-button 'close 'pointer 'hand
                        'face '(:height 130) 'mouse-face 'highlight 'display '(raise 0.63))))
  (insert "\n"))

(defun traceforge-trust-ui--checkbox ()
  "繪製首次詢問的上層目錄核取框。"
  (let* ((face (traceforge-trust-ui--face 'parent))
         (glyph (append face '(:family "Segoe Fluent Icons" :height 114)))
         (icon (propertize (if traceforge-trust-ui--checked "\ue73a" "\ue739") 'face glyph 'display '(raise -0.1)))
         (label (traceforge-trust-ui--label traceforge-trust-ui--parent "Trust all projects in '%s' folder" 122))
         (row (concat icon (propertize (concat (traceforge-trust-ui--space (traceforge-trust-ui--px 8) traceforge-trust-ui--line) label) 'face face))))
    (insert (traceforge-trust-ui--space (traceforge-trust-ui--px (traceforge-trust-ui--indent)) traceforge-trust-ui--line)
            (propertize row 'traceforge-trust-ui-button 'parent
                        'pointer 'hand)
            "\n" (traceforge-trust-ui--space 1 18) "\n")))

(defun traceforge-trust-ui--footer ()
  "繪製固定在內文下方的操作按鈕。"
  (cond
   ((not (eq traceforge-trust-ui--page 'confirm))
    (insert (traceforge-trust-ui--align 110) (traceforge-trust-ui--button 'back "Back" 90)))
   (traceforge-trust-ui--first
    (when traceforge-trust-ui--parent (traceforge-trust-ui--checkbox))
    (insert (traceforge-trust-ui--space (traceforge-trust-ui--px 22) 26) (traceforge-trust-ui--button 'help "?" 24)
            (traceforge-trust-ui--align 388) (traceforge-trust-ui--button 'trust "Trust Project" 99)
            (traceforge-trust-ui--space (traceforge-trust-ui--px 12) 26) (traceforge-trust-ui--button 'preview "Preview in Safe Mode" 150)
            (traceforge-trust-ui--space (traceforge-trust-ui--px 12) 26) (traceforge-trust-ui--button 'exit "Don't Open" 95)))
   (t
    (insert (traceforge-trust-ui--space (traceforge-trust-ui--px 20) 26) (traceforge-trust-ui--button 'help "?" 24)
            (traceforge-trust-ui--align 285) (traceforge-trust-ui--button 'trust "Trust Project" 107)
            (traceforge-trust-ui--space (traceforge-trust-ui--px 18) 26) (traceforge-trust-ui--button 'stay "Stay in Safe Mode" 140)))))

(defun traceforge-trust-ui--indent ()
  "依彈窗寬度決定說明內文的縮排。"
  (cond ((< (car traceforge-trust-ui--room) 400) 12) (traceforge-trust-ui--first 64) (t 59)))

(defun traceforge-trust-ui--paint ()
  "保留標題與按鈕，只顯示捲動範圍內的內文。"
  (with-current-buffer traceforge-trust-ui--buffer
    (let ((inhibit-read-only t)
          (margin (traceforge-trust-ui--px (traceforge-trust-ui--indent))))
      (erase-buffer)
      (traceforge-trust-ui--title)
      (dotimes (index traceforge-trust-ui--count)
        (insert (traceforge-trust-ui--space margin traceforge-trust-ui--line)
                (or (nth (+ traceforge-trust-ui--offset index) traceforge-trust-ui--lines) "") "\n"))
      (traceforge-trust-ui--footer)
      (goto-char (point-min))
      (set-buffer-modified-p nil))))

(defun traceforge-trust-ui--height ()
  "量出目前標題、內文和按鈕的總高度，包含可見範圍以外的部分。"
  (with-current-buffer traceforge-trust-ui--buffer
    (cdr (window-text-pixel-size (frame-selected-window traceforge-trust-ui--frame) (point-min) (point-max) t most-positive-fixnum))))

(defun traceforge-trust-ui--fit (height)
  "依可用的實體 HEIGHT 及實際字高保留按鈕和下方間距。"
  (traceforge-trust-ui--paint)
  (while (and (> traceforge-trust-ui--count 0) (> (traceforge-trust-ui--height) (- height (traceforge-trust-ui--px 12))))
    (cl-decf traceforge-trust-ui--count)
    (traceforge-trust-ui--paint)))

(defun traceforge-trust-ui--render ()
  "依目前頁面調整視窗及重排內文。"
  (let* ((size (cond ((not (eq traceforge-trust-ui--page 'confirm)) '(540 . 360))
                     ((and traceforge-trust-ui--first traceforge-trust-ui--error) '(637 . 320))
                     (traceforge-trust-ui--first (cons 637 (+ (if traceforge-trust-ui--parent 180 142) (if traceforge-trust-ui--wait 22 0))))
                     (traceforge-trust-ui--error '(520 . 320))
                     (traceforge-trust-ui--wait '(440 . 200))
                     (t '(440 . 180))))
         (room (traceforge-popup-size traceforge-trust-ui--frame size))
         (reserved (if (and traceforge-trust-ui--parent (eq traceforge-trust-ui--page 'confirm)) 2 0)))
    (setq traceforge-trust-ui--room (cons (round (car room) traceforge-trust-ui--scale) (round (cdr room) traceforge-trust-ui--scale))
          traceforge-trust-ui--count (max 0 (- (/ (- (cdr traceforge-trust-ui--room) 82) traceforge-trust-ui--line) reserved))
          traceforge-trust-ui--lines
          (traceforge-trust-ui--wrap (max 1 (- (car room) (traceforge-trust-ui--px (+ (traceforge-trust-ui--indent) 20)))))
          traceforge-trust-ui--offset
          (max 0 (min traceforge-trust-ui--offset (- (length traceforge-trust-ui--lines) traceforge-trust-ui--count))))
    (traceforge-trust-ui--fit (cdr room))))

(defun traceforge-trust-ui--close ()
  "結束整個確認或說明流程。"
  (interactive)
  (when traceforge-trust-ui--frame (traceforge-popup-close traceforge-trust-ui--frame)))

(defun traceforge-trust-ui--clear ()
  "子視窗關閉後釋放本次確認狀態。"
  (let ((buffer traceforge-trust-ui--buffer))
    (setq traceforge-trust-ui--buffer nil traceforge-trust-ui--frame nil traceforge-trust-ui--page nil
          traceforge-trust-ui--first nil traceforge-trust-ui--parent nil traceforge-trust-ui--checked nil
          traceforge-trust-ui--origin nil traceforge-trust-ui--error nil traceforge-trust-ui--focus nil
          traceforge-trust-ui--wait nil traceforge-trust-ui--last nil traceforge-trust-ui--offset 0
          traceforge-trust-ui--room nil traceforge-trust-ui--lines nil traceforge-trust-ui--count 0)
    (when (buffer-live-p buffer) (kill-buffer buffer))))

(defun traceforge-trust-ui--cancel ()
  "取消本次詢問。首次詢問明確拒絕開啟時執行正常存檔與退出流程。"
  (interactive)
  (let ((exit traceforge-trust-ui--first))
    (when exit (discard-input))
    (traceforge-trust-ui--close)
    (when exit (save-buffers-kill-emacs))))

(defun traceforge-trust-ui--back ()
  "從說明回到確認頁，直接開啟的說明或確認頁則取消。"
  (interactive)
  (if (eq traceforge-trust-ui--page 'details)
      (progn
        (setq traceforge-trust-ui--page 'confirm traceforge-trust-ui--focus 'help traceforge-trust-ui--offset 0)
        (traceforge-trust-ui--render))
    (traceforge-trust-ui--cancel)))

(defun traceforge-trust-ui--scroll ()
  "上下與換頁鍵只捲動內文。"
  (interactive)
  (let* ((limit (max 0 (- (length traceforge-trust-ui--lines) traceforge-trust-ui--count)))
         (amount (pcase last-input-event
                   ('home (- limit)) ('end limit) ('up -1) ('down 1)
                   ('prior (- traceforge-trust-ui--count)) ('next traceforge-trust-ui--count))))
    (setq traceforge-trust-ui--offset (max 0 (min limit (+ traceforge-trust-ui--offset amount))))
    (traceforge-trust-ui--paint)))

(defun traceforge-trust-ui--move ()
  "左右方向鍵只切換決定，Tab 類按鍵移動到每個可操作項目。"
  (interactive)
  (let* ((tab (memq last-input-event '(tab backtab S-tab)))
         (order (cond ((not traceforge-trust-ui--first) traceforge-trust-ui--order)
                      (traceforge-trust-ui--parent '(trust preview exit parent help))
                      (t '(trust preview exit help))))
         (limit (cond (tab (length order)) (traceforge-trust-ui--first 3) (t 2)))
         (index (cl-position traceforge-trust-ui--focus order))
         (step (if (memq last-input-event '(left backtab S-tab)) -1 1)))
    (when (and (eq traceforge-trust-ui--page 'confirm) index (< index limit))
      (setq traceforge-trust-ui--focus (nth (mod (+ index step) limit) order))
      (traceforge-trust-ui--paint))))

(defun traceforge-trust-ui--fail (reason)
  "保留目前專案的安全提示以及保存失敗原因 REASON。"
  (traceforge-trust-ui--notice nil)
  (setq traceforge-trust-ui--error reason traceforge-trust-ui--offset 0)
  (traceforge-trust-ui--render))

(defun traceforge-trust-ui--check ()
  "重新查詢信任狀態並核對本次要求的範圍。"
  (let ((choice (traceforge-trust-ui--read)))
    (when traceforge-trust-ui--issue (user-error "%s" traceforge-trust-ui--issue))
    (unless traceforge-trust-ui--allowed (user-error "%s" traceforge-trust-ui--limit))
    (when (and traceforge-trust-ui--checked (not (and traceforge-trust-ui--parent (equal traceforge-trust-ui--parent (traceforge-trust-parent traceforge-trust-ui--origin)))))
      (user-error "可信任的上層目錄已改變，請取消後重試"))
    choice))

(defun traceforge-trust-ui--trust-choice ()
  "確認本次信任選擇，回傳最終狀態或失敗原因。"
  (let ((choice (traceforge-trust-ui--check)))
    (cond
     ((eq choice 'trusted) 'trusted)
     ((and traceforge-trust-ui--first (eq choice 'preview)) 'preview)
     (t
      (traceforge-trust-ui--notice nil)
      (traceforge-trust-update (list (cons (if traceforge-trust-ui--checked traceforge-trust-ui--parent traceforge-trust-ui--origin) 'trusted)))
      (let ((after (traceforge-trust-ui--read)))
        (cond (traceforge-trust-ui--issue traceforge-trust-ui--issue)
              ((eq after 'trusted) 'trusted)
              ((and traceforge-trust-ui--first (eq after 'preview)) 'overridden)
              (t "重新查詢後尚未信任專案，請重試")))))))

(defun traceforge-trust-ui--result (result)
  "依信任 RESULT 完成回應或保留錯誤。"
  (cond
   ((stringp result) (traceforge-trust-ui--fail result))
   (t
    (traceforge-trust-ui--notice (eq result 'trusted))
    (let ((parent traceforge-trust-ui--checked))
      (traceforge-trust-ui--close)
      (pcase result
        ('preview (message "其他工作階段已選擇安全預覽"))
        ('overridden (message (if parent "已保存上層選擇，目前專案仍為安全預覽"
                               "保存後的最新選擇為安全預覽"))))))))

(defun traceforge-trust-ui--save ()
  "核對專案，保存信任並依重新查詢的結果決定是否關窗。"
  (let ((result (condition-case err
                    ;; 保存通知先於最後確認，期間不可發出識別子。
                    (let ((traceforge-trust-ui--saving t))
                      (traceforge-trust-ui--trust-choice))
                  (error (error-message-string err))
                  (quit "確認中止，請重新檢查信任選擇"))))
    (discard-input)
    (cond (traceforge-trust-ui--frame (traceforge-trust-ui--result result))
          ((eq result 'trusted) (traceforge-trust-ui--refresh)))))

(defun traceforge-trust-ui--preview ()
  "只保存目前專案為預覽，即使保存失敗仍維持安全模式。"
  (let ((failure (condition-case err
                     (progn
                       (traceforge-trust-ui--notice nil)
                       (traceforge-trust-update (list (cons traceforge-trust-ui--origin 'preview))) nil)
                   (error (error-message-string err))
                   (quit "保存中止"))))
    (discard-input)
    (when traceforge-trust-ui--frame
      (traceforge-trust-ui--notice nil)
      (traceforge-trust-ui--close)
      (when failure (message "本次安全預覽未保存，下次可能再次詢問。%s" failure)))))

(defun traceforge-trust-ui--decide (decision)
  "確保 DECISION 仍對應開窗時的專案。"
  (cond ((not (equal traceforge-trust-ui--origin (traceforge-workbench-root))) (traceforge-trust-ui--fail "工作台已更換專案，請取消後重試"))
        ((eq decision 'preview) (traceforge-trust-ui--preview))
        (t (traceforge-trust-ui--save))))

(defun traceforge-trust-ui--now ()
  "取得用於判斷重複按鍵的目前秒數。"
  (float-time))

(defun traceforge-trust-ui--toggle ()
  "點擊上層核取框時移入焦點，更新選擇並重新計時。"
  (setq traceforge-trust-ui--checked (not traceforge-trust-ui--checked) traceforge-trust-ui--focus 'parent traceforge-trust-ui--wait nil)
  (traceforge-trust-ui--render)
  (setq traceforge-trust-ui--last (traceforge-trust-ui--now)))

(defun traceforge-trust-ui--act (button)
  "執行已確認焦點或點擊位置的 BUTTON。"
  (pcase button
    ((or 'trust 'preview) (traceforge-trust-ui--decide button))
    ('help (setq traceforge-trust-ui--page 'details traceforge-trust-ui--focus 'back traceforge-trust-ui--offset 0)
           (traceforge-trust-ui--render))
    ('back (traceforge-trust-ui--back))
    ('exit (traceforge-trust-ui--cancel))
    ('parent (traceforge-trust-ui--toggle))
    ((or 'stay 'close) (traceforge-trust-ui--close))))

(defun traceforge-trust-ui--press ()
  "只觸發目前焦點，在鍵盤連按時延後確認。"
  (interactive)
  (let ((now (traceforge-trust-ui--now)) (frame traceforge-trust-ui--frame))
    (setq traceforge-trust-ui--wait
          (and (eq traceforge-trust-ui--focus 'trust) traceforge-trust-ui--last
               (< (- now traceforge-trust-ui--last) 1)))
    (unwind-protect
        (if traceforge-trust-ui--wait
            (progn (setq traceforge-trust-ui--offset 0) (traceforge-trust-ui--render))
          (traceforge-trust-ui--act traceforge-trust-ui--focus))
      ;; 等鎖本身就可能耗盡一秒，從回應完成時再計時。
      (when (and (eq frame traceforge-trust-ui--frame) (frame-live-p frame))
        (setq traceforge-trust-ui--last (traceforge-trust-ui--now))))))

(defun traceforge-trust-ui--target (position)
  "讀取點擊 POSITION 所在按鈕，非內容區回傳 nil。"
  (let ((point (posn-point position)))
    (when (and (integerp point) (<= 1 point) (< point (with-current-buffer traceforge-trust-ui--buffer (point-max))))
      (get-text-property point 'traceforge-trust-ui-button traceforge-trust-ui--buffer))))

(defun traceforge-trust-ui--click (event)
  "只接受按下和放開位於同一個按鈕的 EVENT。"
  (interactive "e")
  (let ((button (traceforge-trust-ui--target (event-start event))))
    (when (and button (eq button (traceforge-trust-ui--target (event-end event))))
      (traceforge-trust-ui--act button))))

(defconst traceforge-trust-ui--map
  (define-keymap "<escape>" #'traceforge-trust-ui--back "M-<f4>" #'traceforge-trust-ui--cancel
                 "<tab>" #'traceforge-trust-ui--move "<backtab>" #'traceforge-trust-ui--move "S-<tab>" #'traceforge-trust-ui--move
                 "<left>" #'traceforge-trust-ui--move "<right>" #'traceforge-trust-ui--move
                 "<return>" #'traceforge-trust-ui--press "SPC" #'traceforge-trust-ui--press "<mouse-1>" #'traceforge-trust-ui--click
                 "<up>" #'traceforge-trust-ui--scroll "<down>" #'traceforge-trust-ui--scroll
                 "<prior>" #'traceforge-trust-ui--scroll "<next>" #'traceforge-trust-ui--scroll
                 "<home>" #'traceforge-trust-ui--scroll "<end>" #'traceforge-trust-ui--scroll)
  "確認與說明頁共用的實體回應鍵。")

(defun traceforge-trust-ui--show (page)
  "建立唯一的回應窗，初始頁為 PAGE。"
  (when (active-minibuffer-window) (user-error "請先完成或取消目前的輸入"))
  (let ((mouse (mouse-event-p last-input-event)) done)
    (setq traceforge-trust-ui--frame (traceforge-popup-create "Project Trust" #'traceforge-trust-ui--clear #'traceforge-trust-ui--render))
    (unwind-protect
        (progn
          (setq traceforge-trust-ui--buffer (generate-new-buffer " *Project Trust*")
                traceforge-trust-ui--origin traceforge-trust-ui--root traceforge-trust-ui--first (eq page 'first)
                traceforge-trust-ui--parent (and traceforge-trust-ui--first (traceforge-trust-parent traceforge-trust-ui--root))
                traceforge-trust-ui--page (if traceforge-trust-ui--first 'confirm page)
                traceforge-trust-ui--focus (if (eq traceforge-trust-ui--page 'confirm) 'trust 'back))
          (with-current-buffer traceforge-trust-ui--buffer
            (special-mode)
            (setq-local mode-line-format nil header-line-format nil truncate-lines t
                        cursor-type nil display-line-numbers nil bidi-display-reordering nil)
            (face-remap-add-relative 'default traceforge-trust-ui--font 'mode-line))
          (set-window-buffer (frame-selected-window traceforge-trust-ui--frame) traceforge-trust-ui--buffer)
          (traceforge-trust-ui--render)
          (traceforge-popup-show traceforge-trust-ui--frame traceforge-trust-ui--map)
          (setq traceforge-trust-ui--last (when (or traceforge-trust-ui--first (not mouse)) (traceforge-trust-ui--now)) done t))
      (unless done (traceforge-trust-ui--close)))))

(defun traceforge-trust-ui--ask ()
  "重新查詢專案選擇，只有目前可記錄且尚未信任才要求決定。"
  (interactive)
  (unless traceforge-trust-ui--root (user-error "請先啟用專案信任提示"))
  (let ((trusted (traceforge-trust-ui--trusted-p)))
    (traceforge-trust-ui--notice trusted)
    (cond (trusted (message "目前專案已受信任"))
          (traceforge-trust-ui--issue (traceforge-trust-ui--show 'guide))
          ((not traceforge-trust-ui--allowed) (message "%s" traceforge-trust-ui--limit))
          (t (traceforge-trust-ui--show 'confirm)))))

(defun traceforge-trust-ui--help ()
  "顯示安全模式說明，關閉後回到原窗格。"
  (interactive)
  (unless traceforge-trust-ui--root (user-error "請先啟用專案信任提示"))
  (traceforge-trust-ui--show 'guide))

(defun traceforge-trust-ui-prompt ()
  "只在工作台專案尚無選擇且允許信任時開啟首次詢問。"
  (unless (and traceforge-trust-ui--root (equal traceforge-trust-ui--root (traceforge-workbench-root)))
    (user-error "請先在目前工作台啟用專案信任提示"))
  (unless (frame-live-p traceforge-trust-ui--frame)
    (let ((choice (traceforge-trust-ui--read)))
      (traceforge-trust-ui--notice (eq choice 'trusted))
      (when (and traceforge-trust-ui--allowed (not choice) (not traceforge-trust-ui--issue))
        (traceforge-trust-ui--show 'first))))
  nil)

(defvar traceforge-trust-ui-mode)

(defun traceforge-trust-ui--stop ()
  "跟隨工作台完整停用。"
  (traceforge-trust-ui-mode -1))

(defun traceforge-trust-ui--disable ()
  "撤回本模式的動作與畫面。"
  (remove-hook 'window-size-change-functions #'traceforge-trust-ui--resize)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-trust-ui--refresh)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-trust-ui--stop)
  (when traceforge-trust-ui--frame (traceforge-popup-close traceforge-trust-ui--frame))
  (traceforge-actions-unregister traceforge-trust-ui--id)
  (setq traceforge-trust-ui--root nil traceforge-trust-ui--issue nil traceforge-trust-ui--allowed nil)
  (traceforge-trust-ui--notice t))

(defun traceforge-trust-ui--enable ()
  "完成動作註冊後才接管提示。"
  (let ((root (traceforge-workbench-root)) done)
    (unwind-protect
        (progn
          (unless root (user-error "請先啟用工作台"))
          (traceforge-actions-register traceforge-trust-ui--id #'traceforge-trust-ui--ask nil)
          (setq traceforge-trust-ui--root root traceforge-trust-ui--scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-trust-ui--stop)
          (add-hook 'traceforge-trust-changed-hook #'traceforge-trust-ui--refresh)
          (add-hook 'window-size-change-functions #'traceforge-trust-ui--resize)
          (traceforge-trust-ui--refresh)
          (setq done t))
      (unless done
        (setq traceforge-trust-ui-mode nil)
        (when traceforge-trust-ui--root (traceforge-trust-ui--disable))))))

(define-minor-mode traceforge-trust-ui-mode
  "在工作台啟用後顯示目前專案的信任選擇。"
  :global t :group 'frames
  (cond ((and traceforge-trust-ui-mode (not traceforge-trust-ui--root)) (traceforge-trust-ui--enable))
        ((and (not traceforge-trust-ui-mode) traceforge-trust-ui--root) (traceforge-trust-ui--disable))))

(provide 'traceforge-trust-ui)
;;; traceforge-trust-ui.el ends here
