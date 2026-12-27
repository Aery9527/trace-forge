;;; traceforge-git-diff.el --- Git 雙欄唯讀差異 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'jit-lock)
(require 'traceforge-appearance)
(require 'traceforge-actions)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-git-query)
(require 'traceforge-git-patch)

(defface traceforge-git-diff-added
  '((((background light)) :background "#dbefdc" :extend t)
    (t :background "#203b2b" :extend t)) "新增行。" :group 'diff)
(defface traceforge-git-diff-removed
  '((((background light)) :background "#f8dede" :extend t)
    (t :background "#49292c" :extend t)) "刪除行。" :group 'diff)
(defface traceforge-git-diff-modified
  '((((background light)) :background "#dceafd" :extend t)
    (t :background "#243954" :extend t)) "修改行。" :group 'diff)
(defface traceforge-git-diff-gap
  '((((background light)) :background "#eceef1" :extend t)
    (t :background "#303236" :extend t)) "對齊用的補列。" :group 'diff)

(cl-defstruct (traceforge-git-view (:conc-name traceforge-gv-))
  "單一預覽的緩衝區、顯示列索引、捲動狀態及釋放通知。"
  left right starts last timer release)

(defvar traceforge-git-diff--current nil "現有 Git 預覽，含切回檔案後隱藏的預覽。")
(defvar-local traceforge-git-diff--view nil "目前緩衝區所屬的 Git 預覽。")
(defvar-local traceforge-git-diff--lines nil "實際行數，缺檔為 nil。")

(defun traceforge-git-diff--status (state xy conflict)
  "依比較狀態 STATE、清單狀態 XY 及衝突標記 CONFLICT 說明差異。"
  (pcase state
    ('same (if (or (not xy) conflict (memq (aref xy 0) '(?. ??))) "相同" "相同，仍有暫存變更"))
    ('format "僅格式不同")
    ('absent "兩側不存在")))

(defun traceforge-git-diff--format (side)
  "回傳 SIDE 可見的檔案狀態或換行類型。"
  (cond
   ((not (traceforge-git-side-exists side)) "不存在")
   ((zerop (traceforge-git-side-lines side)) "空檔")
   (t (upcase (symbol-name (traceforge-git-side-eol side))))))

(defun traceforge-git-diff--path (entry revisions right)
  "取得 ENTRY 的顯示路徑。REVISIONS 表示提交內比較，RIGHT 表示右側。"
  (if revisions
      (traceforge-git-query-display-path
       (or (and (not right) (traceforge-git-change-old entry)) (traceforge-git-change-path entry)))
    (or (and (not right) (traceforge-git-entry-original entry)) (traceforge-git-entry-path entry))))

(defun traceforge-git-diff--name (path)
  "取得 Git 路徑 PATH 的末段。反斜線在歷史檔名中是普通字元。"
  (substring path (1+ (or (cl-position ?/ path :from-end t) -1))))

(defun traceforge-git-diff--header (entry pair right revisions)
  "產生 ENTRY 在 PAIR 的單行表頭。RIGHT 表示右側，REVISIONS 指定比較的版本。"
  (let* ((xy (unless revisions (traceforge-git-entry-xy entry)))
         (oid (if right (cdr revisions) (car revisions)))
         (conflict (member xy '("DD" "AU" "UD" "UA" "DU" "AA" "UU")))
         (path (traceforge-git-diff--path entry revisions right))
         (side (if right (traceforge-git-patch-right pair) (traceforge-git-patch-left pair)))
         (parts (list (cond (revisions (if oid (substring oid 0 8) "空樹"))
                            (right "Disk (saved)") (conflict "ours") (t "HEAD"))
                      (traceforge-git-diff--format side)
                      (traceforge-git-diff--status (traceforge-git-patch-state pair) xy conflict)
                      (traceforge-git-diff--name path)))
         (title (concat "  " (string-join (delq nil parts) "   ")))
         (tip (concat path "\n"
                      (if (traceforge-git-side-bom side) "含 BOM" "無 BOM")
                      (when (and (> (traceforge-git-side-lines side) 0)
                                 (not (string-suffix-p "\n" (traceforge-git-side-text side))))
                        "，末尾無換行")
                      (cond (revisions (concat "\n" (or oid "空樹")))
                            (conflict "\n不含未儲存編輯，左側使用索引第 2 階段。")
                            (t "\n不含未儲存編輯，不含一般暫存區內容。")))))
    (list (list :propertize (string-replace "%" "%%" title)
                'help-echo (propertize tip 'help-echo-inhibit-substitution t)))))

(defun traceforge-git-diff--copy (beg end delete)
  "複製 BEG 和 END 之間的原文，略過補列和額外換行。不允許 DELETE。"
  (when delete (signal 'buffer-read-only (list (current-buffer))))
  (let ((start (min beg end)) (limit (max beg end)) chunks)
    (while (< start limit)
      (let ((next (next-single-property-change start 'traceforge-extra nil limit)))
        (unless (get-text-property start 'traceforge-extra)
          (push (buffer-substring-no-properties start next) chunks))
        (setq start next)))
    (apply #'concat (nreverse chunks))))

(defun traceforge-git-diff--number (row)
  "回傳目前行首對應的實際行號。ROW 為顯示列，補列回傳 nil。"
  (unless (or (eobp) (get-text-property (point) 'traceforge-gap))
    (- row (or (get-text-property (point) 'traceforge-offset) 0))))

(defun traceforge-git-diff--numbers (beg end)
  "只為 BEG 到 END 需要顯示的文字補上行號，避免逐行製作整份檔案的字串。"
  (save-excursion
    (goto-char beg)
    (beginning-of-line)
    (let ((row (line-number-at-pos)))
      (while (< (point) end)
        (let ((start (point)) (line (traceforge-git-diff--number row)))
          (forward-line 1)
          (when line
            (let* ((num (propertize (format "%5d " line) 'face 'line-number))
                   (prefix (propertize " " 'display (list '(margin left-margin) num))))
              (put-text-property start (point) 'line-prefix prefix))))
        (cl-incf row)))))

(defun traceforge-git-diff--paint (count face)
  "從目前位置替 COUNT 行設定 FACE，並前進到下一段。"
  (when (> count 0)
    (let ((start (point)))
      (forward-line count)
      (put-text-property start (point) 'face face))))

(defun traceforge-git-diff--align (hunks right)
  "依序套用 HUNKS 並傳回各區塊的首列。RIGHT 決定本側欄位與額外行的底色。"
  (goto-char 1)
  (let ((source 0) (offset 0) (base 1) starts)
    (dolist (h hunks)
      (let* ((from (nth (if right 2 0) h))
             (size (nth (if right 3 1) h))
             (other (nth (if right 1 3) h))
             (extra (- size other)))
        (unless right (push (+ 1 from offset) starts))
        (forward-line (- from source))
        (traceforge-git-diff--paint (min size other) 'traceforge-git-diff-modified)
        (traceforge-git-diff--paint extra (if right 'traceforge-git-diff-added 'traceforge-git-diff-removed))
        (when (< extra 0)
          (when (> offset 0) (put-text-property base (point) 'traceforge-offset offset))
          (insert (propertize (make-string (- extra) ?\n)
                              'face 'traceforge-git-diff-gap 'traceforge-extra t
                              'traceforge-gap (1+ (+ from size))))
          (setq base (point) offset (- offset extra)))
        (setq source (+ from size))))
    (when (> offset 0) (put-text-property base (point-max) 'traceforge-offset offset))
    (nreverse starts)))

(define-derived-mode traceforge-git-diff-mode special-mode "Diff"
  "工作台的唯讀差異。"
  (buffer-disable-undo)
  (setq-local truncate-lines t bidi-paragraph-direction 'left-to-right
              display-line-numbers nil left-margin-width 6
              filter-buffer-substring-function #'traceforge-git-diff--copy)
  (use-local-map (define-keymap :parent traceforge-git-diff-mode-map
                                "q" #'ignore "g" #'ignore
                                "<remap> <traceforge-editing-copy>" #'traceforge-git-diff--copy-selection))
  (traceforge-actions-set-tool 'diff))

(defun traceforge-git-diff--copy-selection ()
  "只複製此側的實際文字。沒有選取時保留整行貼上的語意。"
  (interactive)
  (let* ((region (use-region-p))
         (start (if region (region-beginning) (line-beginning-position)))
         (end (if region (region-end) (line-beginning-position 2)))
         (text (filter-buffer-substring start end)))
    (cond
     ((string-empty-p text) (message "沒有可複製的內容"))
     (region (kill-new text))
     (t
      (unless (string-suffix-p "\n" text) (setq text (concat text "\n")))
      (kill-new (propertize text 'traceforge-whole-line t))
      (push-mark start t t)
      (goto-char end)
      (traceforge-editing-temporary-selection)))))

(defun traceforge-git-diff--render (view entry pair revisions)
  "在 VIEW 的目前側呈現 ENTRY、PAIR 與選用版本 REVISIONS。"
  (traceforge-git-diff-mode)
  (let* ((right (eq (current-buffer) (traceforge-gv-right view)))
         (side (if right (traceforge-git-patch-right pair) (traceforge-git-patch-left pair)))
         (text (traceforge-git-side-text side))
         (inhibit-read-only t))
    (setq traceforge-git-diff--view view
          traceforge-git-diff--lines (and (traceforge-git-side-exists side) (traceforge-git-side-lines side))
          header-line-format (traceforge-git-diff--header entry pair right revisions))
    (insert text)
    (unless (or (bobp) (bolp)) (insert (propertize "\n" 'traceforge-extra t)))
    (let ((starts (traceforge-git-diff--align (traceforge-git-patch-hunks pair) right)))
      (unless right (setf (traceforge-gv-starts view) starts)))
    (goto-char 1)
    (set-buffer-modified-p nil)
    (jit-lock-register #'traceforge-git-diff--numbers)
    (add-hook 'window-scroll-functions #'traceforge-git-diff--schedule nil t)
    (add-hook 'window-state-change-functions #'traceforge-git-diff--selection nil t)
    (add-hook 'post-command-hook #'traceforge-git-diff--schedule nil t)))

(defun traceforge-git-diff-current-p (view)
  "VIEW 是否仍是工作台中的 Git 預覽，包含暫時切回檔案的情形。"
  (and view (eq view traceforge-git-diff--current)))

(defun traceforge-git-diff--schedule (&rest _)
  "合併同一次重繪或操作引起的捲動通知，不在重繪中修改視窗。"
  (let ((view traceforge-git-diff--view))
    ;; 零延遲可能早於自動水平捲動，須留給這次命令一次重繪的機會。
    (when (and (traceforge-git-diff-current-p view) (not (traceforge-gv-timer view)))
      (setf (traceforge-gv-timer view) (run-at-time 0.01 nil #'traceforge-git-diff--sync view)))))

(defun traceforge-git-diff--selection (window)
  "讓 WINDOW 僅在有焦點時依游標自動水平捲動。"
  (setq-local auto-hscroll-mode (eq window (selected-window)))
  (traceforge-git-diff--schedule))

(defun traceforge-git-diff--row (window pos)
  "取得 WINDOW 中 POS 的顯示列。"
  (with-current-buffer (window-buffer window)
    (line-number-at-pos pos)))

(defun traceforge-git-diff--position (window row)
  "找出 WINDOW 中 ROW 的起點。"
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char 1)
      (forward-line (1- row))
      (point))))

(defun traceforge-git-diff--state (w)
  "記錄 W 的首字位置與水平捲動量。"
  (cons (window-start w) (window-hscroll w)))

(defun traceforge-git-diff--scroll (source target)
  "將 TARGET 對齊 SOURCE，兩側文字長度可以不同。"
  (let* ((row (traceforge-git-diff--row source (window-start source)))
         (start (traceforge-git-diff--position target row))
         (column (window-hscroll source)))
    (unless (= start (window-start target))
      (let ((dest (traceforge-git-diff--row source (window-point source))))
        (set-window-point target (traceforge-git-diff--position target dest)))
      (set-window-start target start))
    (unless (= column (window-hscroll target))
      (set-window-hscroll target column))))

(defun traceforge-git-diff--sync (view)
  "比對 VIEW 上次同步的位置，只有兩側都改變時才優先採用有焦點的一側。"
  (setf (traceforge-gv-timer view) nil)
  (when-let* (((traceforge-git-diff-current-p view))
              (a (get-buffer-window (traceforge-gv-left view)))
              (b (get-buffer-window (traceforge-gv-right view))))
    (let* ((last (traceforge-gv-last view))
           (left (not (equal (car last) (traceforge-git-diff--state a))))
           (right (not (equal (cdr last) (traceforge-git-diff--state b)))))
      (cond
       ((and left (or (not right) (eq a (selected-window)))) (traceforge-git-diff--scroll a b))
       (right (traceforge-git-diff--scroll b a)))
      (setf (traceforge-gv-last view)
            (cons (traceforge-git-diff--state a) (traceforge-git-diff--state b))))))

(defun traceforge-git-diff--selected ()
  "確認目前在可見的差異預覽上，否則拒絕操作。"
  (unless (and (traceforge-git-diff-current-p traceforge-git-diff--view)
               (eq (current-buffer) (window-buffer (selected-window))))
    (user-error "請先選取差異檢視"))
  traceforge-git-diff--view)

(defun traceforge-git-diff-right-line ()
  "取得對應磁碟行號。補列優先向下尋找，缺檔時拒絕。"
  (let* ((view (traceforge-git-diff--selected))
         (right (traceforge-gv-right view))
         (row (line-number-at-pos)))
    (with-current-buffer right
      (unless traceforge-git-diff--lines (user-error "磁碟檔案不存在"))
      (save-excursion
        (goto-char 1)
        (forward-line (1- row))
        (let ((last (max 1 traceforge-git-diff--lines)))
          (min last (or (traceforge-git-diff--number row)
                        (get-text-property (point) 'traceforge-gap) last)))))))

(defun traceforge-git-diff-focus ()
  "在雙欄之間切換，焦點移到對側同一列。"
  (interactive)
  (let* ((view (traceforge-git-diff--selected))
         (left (traceforge-gv-left view))
         (next (if (eq left (current-buffer)) (traceforge-gv-right view) left))
         (target (get-buffer-window next))
         (row (line-number-at-pos))
         (column (current-column)))
    (unless target (user-error "另一側未顯示"))
    (select-window target)
    (goto-char (traceforge-git-diff--position target row))
    (move-to-column column)))

(defun traceforge-git-diff--jump (view row)
  "將 VIEW 兩側移到 ROW，差異上方最多保留四行。"
  (dolist (buffer (list (traceforge-gv-left view) (traceforge-gv-right view)))
    (let* ((w (get-buffer-window buffer))
           (top (max 1 (- row (min 4 (/ (window-body-height w) 3))))))
      (set-window-hscroll w 0)
      (set-window-point w (traceforge-git-diff--position w row))
      (set-window-start w (traceforge-git-diff--position w top))))
  ;; 第一個同步計時器執行前也能辨認是哪一側先捲動。
  (setf (traceforge-gv-last view)
        (cons (traceforge-git-diff--state (get-buffer-window (traceforge-gv-left view)))
              (traceforge-git-diff--state (get-buffer-window (traceforge-gv-right view)))))
  t)

(defun traceforge-git-diff-move (step)
  "由目前顯示列依 STEP 為 1 或 −1 前往下一或上一個差異。"
  (let* ((view (traceforge-git-diff--selected))
         (starts (traceforge-gv-starts view))
         (row (line-number-at-pos))
         (target (if (> step 0)
                     (seq-find (lambda (r) (> r row)) starts)
                   (car (last (seq-take-while (lambda (r) (< r row)) starts))))))
    (if target (traceforge-git-diff--jump view target)
      (message "沒有更多差異")
      nil)))

(defun traceforge-git-diff--release (view)
  "釋放 VIEW，先撤回自身再通知，以免干擾下一個預覽。"
  (let ((release (traceforge-gv-release view)) (inhibit-quit t))
    (setf (traceforge-gv-release view) nil)
    (when (traceforge-git-diff-current-p view)
      (setq traceforge-git-diff--current nil))
    (when-let* ((timer (traceforge-gv-timer view))) (cancel-timer timer))
    (dolist (b (list (traceforge-gv-left view) (traceforge-gv-right view)))
      (when (buffer-live-p b) (kill-buffer b)))
    (when release (funcall release))))

(defun traceforge-git-diff-close (view)
  "經工作台關閉 VIEW，不影響其他預覽。"
  (when (traceforge-git-diff-current-p view)
    (traceforge-workbench-close-preview (traceforge-gv-left view))
    t))

(defun traceforge-git-diff-show (entry pair release &optional revisions)
  "為 ENTRY 開啟已核對的 PAIR，成功回傳預覽，關閉時呼叫 RELEASE。
比較提交內變更時，ENTRY 為提交變更，REVISIONS 為父版本與本次版本的序對。
呼叫前須確認專案持續受信任，撤銷信任時須由呼叫端關閉。"
  (unless (and (functionp release)
               (if revisions (traceforge-git-change-p entry) (traceforge-git-entry-p entry))
               (memq (traceforge-git-patch-state pair) '(changed format same empty absent)))
    (user-error "差異預覽資料不完整"))
  (let* ((left (generate-new-buffer " *Git base*"))
         (right (generate-new-buffer " *Git disk*"))
         (view (make-traceforge-git-view :left left :right right))
         (title (concat "Diff  " (traceforge-git-diff--name (traceforge-git-diff--path entry revisions t))))
         ready)
    (unwind-protect
        (progn
          (dolist (b (list left right))
            (with-current-buffer b (traceforge-git-diff--render view entry pair revisions)))
          (traceforge-workbench-show-preview
           title left right (lambda () (traceforge-git-diff--release view)))
          ;; 舊預覽的釋放函式可再次開啟預覽，這次要求可能已經被取代。
          (unless (and (buffer-live-p left) (buffer-live-p right))
            (user-error "差異預覽已被取代"))
          (setq traceforge-git-diff--current view)
          (traceforge-git-diff--jump view (or (car (traceforge-gv-starts view)) 1))
          (setf (traceforge-gv-release view) release)
          (setq ready view))
      (unless ready
        (traceforge-workbench-close-preview left)
        (traceforge-git-diff--release view)))))

(provide 'traceforge-git-diff)
