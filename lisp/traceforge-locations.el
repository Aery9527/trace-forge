;;; traceforge-locations.el --- 位置清單 -*- lexical-binding: t; -*-
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)
(require 'traceforge-popup)
(require 'traceforge-actions)
(require 'traceforge-text-preview)
(require 'traceforge-text-search)

(cl-defstruct traceforge-locations
  "已整理的位置、傳入筆數、無效筆數、截斷狀態和另行排除的類別庫筆數。"
  items       ; 依回覆順序去重後的位置向量。
  total       ; 傳入筆數，含超過上限的項目，不含已排除的類別庫。
  skipped     ; 已處理但無效的位置數量。
  truncated   ; 是否只處理了傳入資料的前段。
  (libraries 0)) ; 呼叫端在限制處理筆數之前排除的類別庫位置數量。

(defconst traceforge-locations--limit 500 "每次回覆最多解析的位置數量。")

(defun traceforge-locations--unique (locations root)
  "依序保留 LOCATIONS 在 ROOT 內的不同範圍，ROOT 為 nil 時不限目錄。"
  (let ((seen (make-hash-table :test #'equal)) items)
    (dolist (location locations)
      (let* ((file (traceforge-location-file location))
             (key (list (downcase file) (traceforge-location-start location)
                        (traceforge-location-end location))))
        (when (and (or (null root) (string-prefix-p root file t)) (not (gethash key seen)))
          (puthash key t seen)
          (push location items))))
    (vconcat (nreverse items))))

(defun traceforge-locations-collect (raw coding root)
  "依 CODING 解析 RAW，可依 ROOT 過濾目錄。回傳位置及完整性資訊。"
  (let* ((directory (and root (traceforge-trust-directory root)))
         (total (cond ((null raw) 0) ((vectorp raw) (length raw)) (t 1)))
         (cut (> total traceforge-locations--limit))
         (data (if cut (substring raw 0 traceforge-locations--limit) raw))
         (parsed (traceforge-lsp-query-locations data coding)))
    (make-traceforge-locations :items (traceforge-locations--unique (car parsed) directory)
                               :total total :skipped (cdr parsed) :truncated cut)))

(defconst traceforge-locations--width 635 "彈窗的邏輯寬度。")
(defconst traceforge-locations--height 26 "標題、結果及底列各占的邏輯高度。")
(defconst traceforge-locations--page 10 "每頁可見的最多結果列數。")

(cl-defstruct (traceforge-locations--view (:conc-name traceforge-locations--))
  "一次清單顯示期間的選取和視窗資源。"
  frame buffer                 ; 子視窗和專用緩衝區。
  session root                 ; 開啟時的信任識別和專案目錄。
  headers-list                 ; 標題與完整性提示。
  items cache                  ; 候選位置和逐列摘要，nil 表示尚未嘗試取字。
  choose                       ; 確定後接收選定位置的函式。
  available                    ; 清單扣除留白後可用的像素寬度。
  (index 0) (top 0) count)     ; 選取與可見首列的零起算索引、可見列數。

(defvar traceforge-locations--current nil "目前開啟的清單，關閉時清空。")

(defun traceforge-locations--trusted (view)
  "檢查 VIEW 的信任期間與專案是否仍相同。"
  (and (eq (traceforge-locations--session view) (traceforge-trust-ui-session))
       (equal (traceforge-locations--root view) (traceforge-workbench-root))))

(defun traceforge-locations--number (number)
  "以千分位逗號顯示非負整數 NUMBER。"
  (let ((str (number-to-string number)))
    (cl-loop for i downfrom (- (length str) 3) above 0 by 3
             do (setq str (concat (substring str 0 i) "," (substring str i))))
    str))

(defun traceforge-locations--headers (result title)
  "為 RESULT 產生 TITLE 及必要提示，避免暗示只有畫面上這些位置。"
  (let ((skipped (traceforge-locations-skipped result))
        (libraries (traceforge-locations-libraries result)))
    (delq nil
          (list (propertize (substring-no-properties title) 'face 'bold)
                (when (traceforge-locations-truncated result)
                  (format "Only the first %d of %s results were processed"
                          traceforge-locations--limit
                          (traceforge-locations--number (traceforge-locations-total result))))
                (when (> skipped 0)
                  (format "%d invalid result%s skipped" skipped (if (= skipped 1) "" "s")))
                (when (> libraries 0)
                  (format "%s library result%s skipped"
                          (traceforge-locations--number libraries) (if (= libraries 1) "" "s")))))))

(defun traceforge-locations--offset (coding column)
  "用 CODING 將 COLUMN 轉為單行緩衝區內的字元位移。"
  (goto-char (point-min))
  (funcall coding column)
  (- (point) (point-min)))

(defun traceforge-locations-range (item text)
  "在 TEXT 上換算 ITEM 的首行命中範圍。"
  (let ((start (traceforge-location-start item)) (end (traceforge-location-end item))
        (coding (traceforge-location-coding item)))
    (with-temp-buffer
      (insert text)
      (cons (traceforge-locations--offset coding (cdr start))
            (if (= (car start) (car end))
                (traceforge-locations--offset coding (cdr end))
              (length text))))))

(defun traceforge-locations--summary (view item line)
  "讀取 VIEW 中 ITEM 的第 LINE 行，無法預覽時不影響選取。"
  (let ((file (traceforge-location-file item)))
    (when (or (string-prefix-p (traceforge-locations--root view) file t)
              (traceforge-lsp-source-p file))
      (condition-case nil
          (let* ((text (traceforge-text-preview-line file line))
                 (range (traceforge-locations-range item text))
                 (row (make-traceforge-text-row :file file :line line :text text :ranges (list range))))
            (traceforge-text-preview-excerpt row 72))
        (error nil)))))

(defun traceforge-locations--pixels (text)
  "以清單字型量測 TEXT 的像素寬度。"
  (string-pixel-width (propertize text 'face 'traceforge-workbench-chrome)))

(defun traceforge-locations--fit (text width middle)
  "將 TEXT 縮到 WIDTH 像素，MIDDLE 為真則兩端並留，否則保留尾端。"
  (if (<= (traceforge-locations--pixels text) width) text
    (let ((lo 0) (hi (length text)) (best "…"))
      (while (< lo hi)
        (let* ((n (/ (+ lo hi 1) 2))
               (head (if middle (/ n 2) 0))
               (part (concat (substring text 0 head) "…"
                             (substring text (+ (- (length text) n) head)))))
          (if (> (traceforge-locations--pixels part) width)
              (setq hi (1- n))
            (setq best part lo n))))
      best)))

(defun traceforge-locations--shorten (file width path)
  "以 WIDTH 像素顯示 FILE，PATH 為真時優先縮短目錄，保留底層原文。"
  (let* ((name (if path (file-name-nondirectory file) file))
         (short (traceforge-locations--fit name width t))
         (shown (if (and path (eq name short)) (traceforge-locations--fit file width nil) short)))
    (if (equal shown file) file (propertize file 'display shown 'help-echo file))))

(defun traceforge-locations--excerpt (text width)
  "在 WIDTH 像素內為命中保留至少半列空間，省略過長的前文。"
  (let ((hit (text-property-not-all 0 (length text) 'face nil text)))
    (if hit
        (concat (traceforge-locations--fit (substring text 0 hit) (/ width 2) nil)
                (substring text hit))
      text)))

(defun traceforge-locations--label (view index)
  "按當前寬度排列 VIEW 中第 INDEX 筆，讀取失敗的列也沿用快取。"
  (let* ((cache (traceforge-locations--cache view))
         (item (aref (traceforge-locations--items view) index))
         (start (traceforge-location-start item)) (line (1+ (car start)))
         (name (file-name-nondirectory (traceforge-location-file item)))
         (text (or (aref cache index)
                   (aset cache index (or (traceforge-locations--summary view item line) ""))))
         (width (traceforge-locations--available view)))
    (if (string-empty-p text)
        (let ((coord (format ":%d:%d" line (1+ (cdr start)))))
          (concat (traceforge-locations--shorten name (- width (traceforge-locations--pixels coord)) nil)
                  coord))
      (let* ((coord (format ":%d    " line))
             (budget (- width (traceforge-locations--pixels coord)))
             (limit (min (/ width 3) budget)))
        (concat (traceforge-locations--shorten name limit nil) coord
                (traceforge-locations--excerpt text (- budget limit)))))))

(defun traceforge-locations--line (label style &optional index)
  "排列 LABEL，套用 STYLE，只有結果列帶有 INDEX。"
  (let ((from (point))
        (space (list 'space :width (list (traceforge-popup-px 10))
                     :height (list (traceforge-popup-px traceforge-locations--height)) :ascent 65)))
    (insert (propertize " " 'display space) label "\n")
    (when style (add-face-text-property from (point) style t))
    (when index
      (add-text-properties from (1- (point))
                           (list 'traceforge-location-index index 'pointer 'hand)))))

(defun traceforge-locations--row (view index)
  "繪製 VIEW 的第 INDEX 列，保留命中樣式。"
  (unless (and (eq view traceforge-locations--current) (traceforge-locations--trusted view))
    (user-error "位置清單已失效"))
  (let ((selected (= index (traceforge-locations--index view))))
    (traceforge-locations--line (traceforge-locations--label view index)
                               (and selected '(:inherit highlight :extend t)) index)))

(defun traceforge-locations--draw (view)
  "重繪 VIEW 的可見範圍與目前選取的路徑。"
  (let* ((window (frame-selected-window (traceforge-locations--frame view)))
         (choice (aref (traceforge-locations--items view) (traceforge-locations--index view)))
         (inhibit-read-only t))
    (with-current-buffer (traceforge-locations--buffer view)
      (erase-buffer)
      (dolist (title (traceforge-locations--headers-list view))
        (traceforge-locations--line title nil))
      (dotimes (i (traceforge-locations--count view))
        (traceforge-locations--row view (+ i (traceforge-locations--top view))))
      (traceforge-locations--line
       (traceforge-locations--shorten (traceforge-location-file choice) (traceforge-locations--available view) t)
       'mode-line-inactive)
      (goto-char (point-min))
      (set-window-point window (point-min))
      (set-window-start window (point-min))
      (set-buffer-modified-p nil))))

(defun traceforge-locations--scroll (view start)
  "將 VIEW 的首列設為最接近 START 的可用索引。"
  (let ((last (- (length (traceforge-locations--items view)) (traceforge-locations--count view))))
    (setf (traceforge-locations--top view) (max 0 (min start last)))))

(defun traceforge-locations--reveal (view)
  "讓 VIEW 的選取列保持可見。"
  (let* ((index (traceforge-locations--index view))
         (first (1+ (- index (traceforge-locations--count view)))))
    (traceforge-locations--scroll view (max first (min index (traceforge-locations--top view))))))

(defun traceforge-locations--move ()
  "依目前按鍵移動選取列，首尾不循環。"
  (interactive)
  (let* ((view traceforge-locations--current) (index (traceforge-locations--index view))
         (page (traceforge-locations--count view)) (last (1- (length (traceforge-locations--items view))))
         (to (pcase last-command-event
               ('home 0) ('end last) ('up (1- index)) ('down (1+ index))
               ('next (+ index page)) ('prior (- index page)))))
    (when (memq last-command-event '(next prior))
      (traceforge-locations--scroll view (+ (traceforge-locations--top view) (- to index))))
    (setf (traceforge-locations--index view) (max 0 (min last to)))
    (traceforge-locations--reveal view)
    (traceforge-locations--draw view)))

(defun traceforge-locations--wheel (event)
  "滾輪 EVENT 只捲動結果列，不更改選取。"
  (interactive "e")
  (let ((view traceforge-locations--current)
        (step (if (eq (event-basic-type event) 'wheel-up) -3 3)))
    (traceforge-locations--scroll view (+ (traceforge-locations--top view) step))
    (traceforge-locations--draw view)))

(defun traceforge-locations--accept (&optional index)
  "關閉後交付 INDEX 指定的位置，未指定時使用選取列。"
  (interactive)
  (when-let* ((view traceforge-locations--current)
              ((eq (selected-frame) (traceforge-locations--frame view)))
              (item (aref (traceforge-locations--items view) (or index (traceforge-locations--index view))))
              (choose (traceforge-locations--choose view)))
    (traceforge-locations-close)
    (when (traceforge-locations--trusted view) (funcall choose item))))

(defun traceforge-locations--click (event)
  "僅接受落在結果列的點擊 EVENT。"
  (interactive "e")
  (when-let* ((view traceforge-locations--current)
              (pos (event-start event))
              ((eq (posn-window pos) (frame-selected-window (traceforge-locations--frame view))))
              (at (posn-point pos)) ((integerp at))
              (index (get-text-property at 'traceforge-location-index (traceforge-locations--buffer view))))
    (traceforge-locations--accept index)))

(defun traceforge-locations--guard (command)
  "只對鍵盤和清單內容區的滑鼠事件使用 COMMAND，保留視窗切換與外部操作。"
  (let ((event last-input-event) (view traceforge-locations--current))
    ;; 頂欄先送出 tab-bar 符號，後續才是帶座標的滑鼠事件。
    (when (or (and (not (consp event)) (not (memq event '(tab-bar menu-bar tool-bar))))
              (and view (consp (cadr event))
                   (eq (posn-window (event-start event))
                       (frame-selected-window (traceforge-locations--frame view)))
                   (null (posn-area (event-start event)))))
      command)))

(defun traceforge-locations--keys ()
  "保留清單操作並攔截背景動作。"
  (let ((map (traceforge-popup-guards nil)))
    (dolist (key '([up] [down] [home] [end] [next] [prior]))
      (define-key map key #'traceforge-locations--move))
    (dolist (key '([escape] [M-f4] "\C-g"))
      (define-key map key #'traceforge-locations-close))
    (dolist (key '([wheel-up] [wheel-down] [double-wheel-up] [double-wheel-down]
                   [triple-wheel-up] [triple-wheel-down]))
      (define-key map key #'traceforge-locations--wheel))
    (dolist (key '([down-mouse-1] [drag-mouse-1] [?\e t])) (define-key map key #'ignore))
    (define-key map [t] '(menu-item "" ignore :filter traceforge-locations--guard))
    (define-key map [mouse-1] #'traceforge-locations--click)
    (define-key map [return] #'traceforge-locations--accept)
    (define-key map "\r" #'traceforge-locations--accept)
    map))

(defun traceforge-locations--anchor (window)
  "取得 WINDOW 的游標相對於主視窗內容區的座標，無法定位時回傳 nil。"
  (when-let* ((pos (posn-at-point (window-point window) window))
              (xy (posn-x-y pos)))
    (let* ((parent (window-frame window)) (edges (frame-edges parent 'native-edges))
           (body (window-absolute-body-pixel-edges window))
           (x (+ (- (car body) (car edges)) (car xy)))
           (y (+ (- (cadr body) (cadr edges)) (cdr xy)))
           ;; Windows 上一般文字的 posn-object-width-height 可能是 (0 . 0)。
           (h (with-current-buffer (window-buffer window)
                (save-excursion
                  (goto-char (window-point window))
                  (max (frame-char-height parent)
                       (cdr (window-text-pixel-size window (line-beginning-position)
                                                    (line-end-position) (window-body-width window t))))))))
      (list x y (+ y h)))))

(defun traceforge-locations--layout (view)
  "依可用高度決定 VIEW 的列數，先置中再依可見的游標定位。"
  (let* ((frame (traceforge-locations--frame view)) (origin (traceforge-popup-origin frame))
         (extra (1+ (length (traceforge-locations--headers-list view))))
         (available (- (frame-pixel-height (window-frame origin)) (* 2 (traceforge-popup-px 1))))
         (rows (/ available (traceforge-popup-px traceforge-locations--height)))
         (count (min (- rows extra) traceforge-locations--page (length (traceforge-locations--items view)))))
    (unless (> count 0) (user-error "視窗太小，無法顯示位置清單"))
    (setf (traceforge-locations--count view) count)
    (let* ((height (+ 2 (* traceforge-locations--height (+ extra count))))
           (size (traceforge-popup-size frame (cons traceforge-locations--width height))))
      (setf (traceforge-locations--available view) (- (car size) (traceforge-popup-px 24))))
    (when-let* ((anchor (traceforge-locations--anchor origin)))
      (traceforge-popup-place frame anchor))
    (traceforge-locations--reveal view)
    (traceforge-locations--draw view)))

(defun traceforge-locations--resize (view)
  "主視窗變更時重排 VIEW，若已無法顯示則清理。"
  (when (eq view traceforge-locations--current)
    (condition-case err
        (traceforge-locations--layout view)
      (error
       (traceforge-popup-close (traceforge-locations--frame view))
       (message "%s" (error-message-string err))))))

(defun traceforge-locations--cleanup (view)
  "解除 VIEW 的監聽並回收內容。"
  (when (eq view traceforge-locations--current)
    (setq traceforge-locations--current nil)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-locations-close)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-locations-close))
  (when (buffer-live-p (traceforge-locations--buffer view))
    (kill-buffer (traceforge-locations--buffer view))))

(defun traceforge-locations-close ()
  "關閉位置清單，不交付結果。"
  (interactive)
  (when traceforge-locations--current
    (traceforge-popup-close (traceforge-locations--frame traceforge-locations--current))))

(defun traceforge-locations--prepare (view)
  "在 VIEW 安裝唯讀清單和專用按鍵。"
  (let ((buffer (generate-new-buffer " *TraceForge Locations*")))
    (setf (traceforge-locations--buffer view) buffer)
    (with-current-buffer buffer
      (special-mode)
      (traceforge-actions-suspend t)
      ;; Alt+F4 的全域次要模式按鍵優先於一般區域按鍵。
      (setq-local emulation-mode-map-alists
                  (cons (list (cons 'traceforge-locations--current (traceforge-locations--keys)))
                        emulation-mode-map-alists))
      (face-remap-add-relative 'default 'traceforge-workbench-chrome)
      (setq-local cursor-type nil truncate-lines t line-spacing 0
                  mode-line-format nil header-line-format nil tab-line-format nil
                  display-line-numbers nil))
    (set-window-buffer (frame-selected-window (traceforge-locations--frame view)) buffer)))

(defun traceforge-locations--check (result title choose)
  "驗證 RESULT、TITLE、CHOOSE 及呼叫來源，先於任何視窗操作。"
  (unless (and (traceforge-locations-p result)
               (vectorp (traceforge-locations-items result))
               (> (length (traceforge-locations-items result)) 0)
               (cl-every #'traceforge-location-p (traceforge-locations-items result))
               (natnump (traceforge-locations-total result))
               (natnump (traceforge-locations-skipped result))
               (natnump (traceforge-locations-libraries result))
               (booleanp (traceforge-locations-truncated result))
               (stringp title) (not (string-blank-p title)) (not (string-match-p "[\r\n]" title))
               (functionp choose))
    (user-error "請指定非空的位置清單、單行標題與接收函式"))
  (unless (and (traceforge-trust-ui-session)
               (eq (selected-window) (traceforge-workbench-editor-window))
               (eq (window-buffer) (current-buffer))
               (memq (current-buffer) (traceforge-workbench-tabs)))
    (user-error "請從已信任的工作台編輯分頁開啟清單")))

(defun traceforge-locations-show (result title choose)
  "從已信任的編輯分頁顯示 RESULT 與 TITLE，回傳子視窗。
RESULT 須為整理後的非空結果。確認時先關窗，再以選定的位置呼叫 CHOOSE。"
  (traceforge-locations--check result title choose)
  (let* ((items (traceforge-locations-items result))
         (view (make-traceforge-locations--view
                :items items :cache (make-vector (length items) nil) :choose choose
                :session (traceforge-trust-ui-session) :root (traceforge-workbench-root)
                :headers-list (traceforge-locations--headers result title)))
         (frame (traceforge-popup-create
                 (substring-no-properties title)
                 (lambda () (traceforge-locations--cleanup view))
                 (lambda () (traceforge-locations--resize view))))
         ready)
    (unwind-protect
        (progn
          (setf (traceforge-locations--frame view) frame)
          (setq traceforge-locations--current view)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-locations-close)
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-locations-close)
          (traceforge-locations--prepare view)
          (traceforge-locations--layout view)
          (traceforge-popup-show frame)
          (setq ready frame))
      (unless ready (traceforge-popup-close frame)))))

(provide 'traceforge-locations)
;;; traceforge-locations.el ends here
