;;; traceforge-text-preview.el --- 文字命中預覽與跳轉 -*- lexical-binding: t; -*-
(require 'traceforge-text-search)
(require 'traceforge-workbench)
(require 'traceforge-trust)

(defconst traceforge-text-preview--max-bytes (* 4 1024 1024) "允許完整預覽的檔案大小。")
;; UTF-16 每個碼元佔兩個位元組，核對區塊須為至少四個位元組的偶數。
(defvar traceforge-text-preview--chunk-bytes (* 4 1024 1024) "開檔前每批讀取的位元組數。")

(defconst traceforge-text-preview--match-face '(:background "#f7d46b" :foreground "#191b1c")
  "命中時使用的底色和文字顏色。")

(defun traceforge-text-preview--range-p (range length)
  "確認 RANGE 的字元位移在 LENGTH 內。"
  (and (consp range) (natnump (car range)) (natnump (cdr range))
       (<= (car range) (cdr range) length)))

(defun traceforge-text-preview--check (row &optional face)
  "檢查 ROW 和可選的 FACE，傳回命中樣式。"
  (unless (and (traceforge-text-row-p row)
               (stringp (traceforge-text-row-file row)) (file-name-absolute-p (traceforge-text-row-file row))
               (integerp (traceforge-text-row-line row)) (> (traceforge-text-row-line row) 0)
               (stringp (traceforge-text-row-text row))
               (consp (traceforge-text-row-ranges row)) (proper-list-p (traceforge-text-row-ranges row))
               (cl-every (lambda (range)
                           (traceforge-text-preview--range-p range (length (traceforge-text-row-text row))))
                         (traceforge-text-row-ranges row)))
    (user-error "無效的命中列"))
  (unless (or (null face) (and (symbolp face) (facep face))
              (and (consp face) (plistp face)
                   (cl-loop for (key _) on face by #'cddr always (assq key face-attribute-name-alist))))
    (user-error "無效的命中樣式"))
  (or face traceforge-text-preview--match-face))

(defun traceforge-text-preview-excerpt (row width &optional face)
  "取得靠近 ROW 首筆命中的片段，最多約 WIDTH 欄，以 FACE 標示命中。"
  (unless (and (integerp width) (> width 0)) (user-error "摘要欄寬必須為正整數"))
  (let* ((style (traceforge-text-preview--check row face))
         (text (traceforge-text-row-text row)) (at (caar (traceforge-text-row-ranges row)))
         (left (max 0 (min (- (length text) width) (- at (/ width 3)))))
         (right (min (length text) (+ left width)))
         (part (subst-char-in-string ?\t ?\s (substring text left right)))
         (shown (truncate-string-to-width part width nil nil "…")))
    (cl-loop for (from . to) in (traceforge-text-row-ranges row)
             for begin = (max 0 (- from left))
             for end = (min (length shown) (- to left))
             when (< begin end) do (put-text-property begin end 'face style shown))
    (concat (when (> left 0) "…") shown (when (< right (length text)) "…"))))

(defvar-local traceforge-text-preview--marked nil "預覽先前套用臨時配色的範圍。")
(defconst traceforge-text-preview--line-limit 16384 "預覽中單行最多顯示的字元數。")
(defvar-local traceforge-text-preview--cache nil "這份預覽的檔案路徑、大小及最後修改時間。")

(defun traceforge-text-preview--check-buffer ()
  "確認目前緩衝區可專供唯讀預覽使用。"
  (unless (and (derived-mode-p 'special-mode) buffer-read-only
               (not buffer-file-name) (not (buffer-base-buffer)) (not (minibufferp)))
    (user-error "需要專用的唯讀預覽緩衝區")))

(defun traceforge-text-preview-clear ()
  "清除目前預覽區的標記、快取和內容，保留呼叫端的外觀設定。"
  (traceforge-text-preview--check-buffer)
  (setq traceforge-text-preview--cache nil traceforge-text-preview--marked nil)
  (let ((inhibit-read-only t)) (erase-buffer)))

(defun traceforge-text-preview--set (text)
  "以 TEXT 取代目前預覽區的內容，重設標記與快取。"
  (traceforge-text-preview-clear)
  (let ((inhibit-read-only t))
    (insert text)
    (goto-char (point-min))))

(defun traceforge-text-preview--mark (row region face)
  "在目前緩衝區 REGION 內以 FACE 標示 ROW 的命中。"
  (put-text-property (car region) (cdr region) 'face 'hl-line)
  (cl-loop for (left . right) in (traceforge-text-row-ranges row)
           for from = (+ (car region) left) for to = (+ (car region) right)
           when (< from to) do (put-text-property from to 'face face)))

(defun traceforge-text-preview--load (file)
  "只以原始位元組讀取 FILE，限制讀取量，不載入檔案模式及區域變數。"
  (let ((bytes (with-temp-buffer
                 (set-buffer-multibyte nil)
                 (insert-file-contents-literally file nil 0 (1+ traceforge-text-preview--max-bytes))
                 (buffer-string))))
    (when (> (length bytes) traceforge-text-preview--max-bytes) (user-error "檔案已變更，超過 4 MiB"))
    (traceforge-text-preview--set (string-replace "\r\n" "\n" (traceforge-text-preview--decode bytes)))))

(defun traceforge-text-preview--reveal (row window face)
  "在 WINDOW 置中 ROW 所在行，以 FACE 顯示目前命中。"
  (let* ((pos (traceforge-text-preview--target row)) (inhibit-read-only t))
    (when traceforge-text-preview--marked
      (remove-text-properties (car traceforge-text-preview--marked) (cdr traceforge-text-preview--marked) '(face nil)))
    (goto-char pos)
    (setq traceforge-text-preview--marked (cons (line-beginning-position) (line-end-position)))
    (traceforge-text-preview--mark row traceforge-text-preview--marked face)
    (when (window-live-p window)
      (set-window-point window pos)
      (set-window-hscroll window (max 0 (- (current-column) (/ (window-body-width window) 3))))
      (forward-line (- (/ (window-body-height window) 2)))
      (set-window-start window (point) t)
      (goto-char pos))))

(defun traceforge-text-preview--summary-view (reason row face)
  "顯示 REASON，並以 FACE 標示 ROW 的命中摘要。"
  (traceforge-text-preview--set (concat "  " reason "\n\n  " (traceforge-text-preview-excerpt row 100 face))))

(defun traceforge-text-preview--long-p ()
  "檢查預覽中是否包含超長行。"
  (goto-char (point-min))
  (while (and (not (eobp)) (<= (- (line-end-position) (point)) traceforge-text-preview--line-limit))
    (forward-line 1))
  (not (eobp)))

(defun traceforge-text-preview--content (row attrs face)
  "依檔案資訊 ATTRS 讀取 ROW 的全文或以 FACE 標示的摘要。"
  (let* ((file (traceforge-text-row-file row)) (size (file-attribute-size attrs))
         (key (list file size (file-attribute-modification-time attrs))))
    (cond
     ((> size traceforge-text-preview--max-bytes)
      (traceforge-text-preview--summary-view "超過 4 MiB，僅顯示命中摘要" row face))
     ((not (equal key traceforge-text-preview--cache))
      (traceforge-text-preview--load file)
      (if (traceforge-text-preview--long-p)
          (traceforge-text-preview--summary-view "單行過長，僅顯示命中摘要" row face)
        (setq traceforge-text-preview--cache key))))))

(defun traceforge-text-preview--read-row (row window face)
  "核對 ROW 的檔案狀態，將結果標示為 FACE 並更新 WINDOW。"
  (let ((file (traceforge-text-row-file row)))
    (traceforge-text-preview--check-file file)
    (traceforge-text-preview--content row (file-attributes file) face)
    (if traceforge-text-preview--cache
        (traceforge-text-preview--reveal row window face)
      (when window (set-window-hscroll window 0)))))

(defun traceforge-text-preview--check-window (window)
  "確認 WINDOW 未指定或顯示目前的預覽。"
  (unless (or (null window) (and (window-live-p window) (eq (window-buffer window) (current-buffer))))
    (user-error "窗格未顯示目前預覽")))

(defun traceforge-text-preview-render (row window &optional face)
  "在目前預覽區顯示 ROW，以 FACE 標記命中。有 WINDOW 時一併定位。"
  (traceforge-text-preview--check-buffer)
  (let (done)
    (unwind-protect
        (progn
          (traceforge-text-preview--check-window window)
          (traceforge-text-preview--read-row row window (traceforge-text-preview--check row face))
          (setq done t))
      (unless done (traceforge-text-preview-clear)))))

(defconst traceforge-text-preview--stale "檔案已變更，請重新搜尋" "命中位置過期的提示。")

(defun traceforge-text-preview--check-file (path)
  "確認 PATH 仍為本機可讀的一般檔案。"
  (unless (and (not (file-remote-p path)) (file-regular-p path) (file-readable-p path))
    (user-error "無法開啟檔案 %s" path)))

(defun traceforge-text-preview--target (row)
  "核對目前緩衝區中 ROW 的行號與全文，回傳第一個命中的位置。"
  (save-restriction
    (widen)
    (save-excursion
      (goto-char (point-min))
      (unless (and (zerop (forward-line (1- (traceforge-text-row-line row)))) (bolp))
        (user-error "%s" traceforge-text-preview--stale))
      (let ((text (buffer-substring-no-properties (point) (line-end-position))))
        (unless (equal (string-remove-suffix "\r" text) (traceforge-text-row-text row))
          (user-error "%s" traceforge-text-preview--stale)))
      (+ (point) (caar (traceforge-text-row-ranges row))))))

(defun traceforge-text-preview--utf16 (bytes)
  "由檔首 BYTES 判斷帶 BOM 的 UTF-16 編碼，其餘回傳 nil。"
  (cond ((string-prefix-p (unibyte-string #xff #xfe) bytes) 'utf-16le-unix)
        ((string-prefix-p (unibyte-string #xfe #xff) bytes) 'utf-16be-unix)))

(defun traceforge-text-preview--decode (bytes)
  "解碼含檔首的 BYTES，去除 BOM 並保留實際行尾。"
  (decode-coding-string bytes
                        (pcase (traceforge-text-preview--utf16 bytes)
                          ('utf-16le-unix 'utf-16le-with-signature-unix)
                          ('utf-16be-unix 'utf-16be-with-signature-unix)
                          (_ 'utf-8-with-signature-unix))))

(defun traceforge-text-preview--skip-lines (remaining)
  "捨棄本批中目標行以前的內容，回傳尚需跳過的 REMAINING 行數。"
  (goto-char (point-min))
  (setq remaining (forward-line remaining))
  ;; 半行可直接捨棄，下一批仍須跳過該行的結尾。
  (unless (bolp) (cl-incf remaining))
  (delete-region (point-min) (point))
  remaining)

(defun traceforge-text-preview--chunk (path offset)
  "從 PATH 的 OFFSET 位元組開始讀取一批原始資料。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally path nil offset (+ offset traceforge-text-preview--chunk-bytes))
    (buffer-string)))

(defun traceforge-text-preview--append-chunk (bytes coding first)
  "將 BYTES 附加到核對區。CODING 指定 UTF-16 端序，FIRST 指定首批。"
  (goto-char (point-max))
  (let* ((count (length bytes))
         (high (if (eq coding 'utf-16le-unix) 1 2)))
    ;; 若最後一個碼元是高代理，將它留給下批和低代理一起解碼。
    (when (and coding (= count traceforge-text-preview--chunk-bytes)
               (<= #xd8 (aref bytes (- count high)) #xdb))
      (setq bytes (substring bytes 0 -2)))
    (insert (cond ((not coding) bytes)
                  (first (traceforge-text-preview--decode bytes))
                  (t (decode-coding-string bytes coding))))
    (length bytes)))

(defun traceforge-text-preview--disk-line (row)
  "分段讀到 ROW 的指定行，UTF-16 解碼後才以換行字元定位。"
  (let ((path (traceforge-text-row-file row)) (offset 0) coding done
        (remaining (1- (traceforge-text-row-line row))))
    (with-temp-buffer
      (while (not done)
        (let ((bytes (traceforge-text-preview--chunk path offset)))
          (when (zerop offset)
            (setq coding (traceforge-text-preview--utf16 bytes))
            (set-buffer-multibyte (and coding t)))
          (setq done (< (length bytes) traceforge-text-preview--chunk-bytes))
          (cl-incf offset (traceforge-text-preview--append-chunk bytes coding (zerop offset)))
          (setq remaining (traceforge-text-preview--skip-lines remaining))
          (setq done (or done (search-forward "\n" nil t)))
          (when (and (not done) (> (buffer-size) traceforge-text-preview--max-bytes))
            (user-error "%s" traceforge-text-preview--stale))))
      (unless (zerop remaining) (user-error "%s" traceforge-text-preview--stale))
      (goto-char (point-min))
      (let ((line (buffer-substring-no-properties (point-min) (line-end-position))))
        (cond (coding line)
              ((= (traceforge-text-row-line row) 1) (traceforge-text-preview--decode line))
              (t (decode-coding-string line 'utf-8-unix)))))))

(defconst traceforge-text-preview--prefix (* 256 1024) "單行摘要可使用的磁碟位元組上限。")

(defun traceforge-text-preview--line-end (bytes start newline)
  "在 BYTES 的 START 之後尋找與碼元對齊的 NEWLINE，回傳起點或 nil。"
  (let ((end (string-match newline bytes start)))
    (while (and end (not (zerop (% end (length newline)))))
      (setq end (string-match newline bytes (1+ end))))
    end))

(defun traceforge-text-preview--line-string (bytes coding)
  "以 CODING 解碼一行不含檔首簽名的 BYTES，拒絕不完整或無效的字元。"
  (let ((text (decode-coding-string bytes coding)))
    ;; UTF-16 解碼可能略過孤立高代理或保留低代理，兩種情況都要檢查。
    (when (or (string-match-p (rx (any (#xd800 . #xdfff) (#x110000 . #x3fffff))) text)
              (and (not (eq coding 'utf-8-unix))
                   (not (equal bytes (encode-coding-string text coding)))))
      (user-error "指定行的編碼無效"))
    text))

(defun traceforge-text-preview--prefix-line (bytes line truncated)
  "從檔首 BYTES 取出第 LINE 行。TRUNCATED 非空時，該行必須包含換行。"
  (let* ((utf16 (traceforge-text-preview--utf16 bytes))
         (newline (pcase utf16
                    ('utf-16le-unix (unibyte-string 10 0))
                    ('utf-16be-unix (unibyte-string 0 10))
                    (_ "\n")))
         (start (cond (utf16 2) ((string-prefix-p (unibyte-string #xef #xbb #xbf) bytes) 3) (t 0)))
         (end (traceforge-text-preview--line-end bytes start newline)))
    (while (and end (> line 1))
      (setq start (+ end (length newline))
            end (traceforge-text-preview--line-end bytes start newline)
            line (1- line)))
    (when (or (> line 1) (and truncated (not end)))
      (user-error "檔首找不到完整的指定行"))
    (traceforge-text-preview--line-string (substring bytes start end) (or utf16 'utf-8-unix))))

(defun traceforge-text-preview--read-line (file line)
  "只讀取 FILE 的檔首，額外一個位元組只用來判斷是否截斷第 LINE 行。"
  (let* ((limit traceforge-text-preview--prefix)
         (traceforge-text-preview--chunk-bytes (1+ limit))
         (bytes (traceforge-text-preview--chunk file 0))
         (truncated (> (length bytes) limit)))
    (traceforge-text-preview--prefix-line (if truncated (substring bytes 0 limit) bytes) line truncated)))

(defun traceforge-text-preview--live-line (buffer line)
  "保留 BUFFER 的游標及限制，取出第 LINE 行文字。"
  (with-current-buffer buffer
    (save-restriction
      (widen)
      (save-excursion
        (goto-char (point-min))
        (unless (and (<= line (1+ (buffer-size))) (zerop (forward-line (1- line))) (bolp))
          (user-error "找不到指定行"))
        (let ((end (line-end-position)))
          (when (> (- end (point)) (1+ traceforge-text-preview--line-limit))
            (user-error "指定行過長"))
          (buffer-substring-no-properties (point) end))))))

(defun traceforge-text-preview-line (file line)
  "讀取本機 FILE 的第 LINE 行原文，行號從 1 起算，優先使用未儲存內容。"
  (traceforge-trust-directory file)
  (unless (and (integerp line) (> line 0)) (user-error "行號必須是正整數"))
  (condition-case err
      (progn
        (traceforge-text-preview--check-file file)
        (let* ((source (find-buffer-visiting file))
               (raw (if source (traceforge-text-preview--live-line source line)
                      (traceforge-text-preview--read-line file line)))
               (text (string-remove-suffix "\r" raw)))
          (when (> (length text) traceforge-text-preview--line-limit)
            (user-error "指定行過長"))
          text))
    (file-error (user-error "%s" (error-message-string err)))))

(defun traceforge-text-preview--buffer-text (source)
  "取出 SOURCE 的純文字全文，先檢查內部位元組數。"
  (with-current-buffer source
    (save-restriction
      (widen)
      (when (> (1- (position-bytes (point-max))) traceforge-text-preview--max-bytes)
        (user-error "文件超過 4 MiB"))
      (buffer-substring-no-properties (point-min) (point-max)))))

(defun traceforge-text-preview--disk-text (file)
  "從 FILE 讀取有大小限制的原始位元組，檢查整份編碼後統一換行。"
  (let* ((traceforge-text-preview--chunk-bytes (1+ traceforge-text-preview--max-bytes))
         (bytes (traceforge-text-preview--chunk file 0))
         (utf16 (traceforge-text-preview--utf16 bytes))
         (start (cond (utf16 2) ((string-prefix-p (unibyte-string #xef #xbb #xbf) bytes) 3) (t 0))))
    (when (> (length bytes) traceforge-text-preview--max-bytes) (user-error "檔案超過 4 MiB"))
    (let ((text (condition-case nil
                    (traceforge-text-preview--line-string (substring bytes start) (or utf16 'utf-8-unix))
                  (user-error (user-error "檔案編碼無效")))))
      (string-replace "\r\n" "\n" text))))

(defun traceforge-text-preview-snapshot (file)
  "取得可讀的本機 FILE 的全文，優先使用已開啟文件的未儲存內容。"
  (traceforge-trust-directory file)
  (condition-case err
      (progn
        (traceforge-text-preview--check-file file)
        (let ((text (if-let* ((source (find-buffer-visiting file)))
                        (traceforge-text-preview--buffer-text source)
                      (traceforge-text-preview--disk-text file))))
          (with-temp-buffer
            (insert text)
            (when (traceforge-text-preview--long-p) (user-error "單行過長")))
          text))
    (file-error (user-error "%s" (error-message-string err)))))

(defun traceforge-text-preview-render-live (row window &optional face)
  "在專用預覽區以 FACE 標出 ROW，優先採用已開啟文件，並同步 WINDOW。"
  (traceforge-text-preview--check-buffer)
  (let (done)
    (unwind-protect
        (let ((style (traceforge-text-preview--check row face)))
          (traceforge-text-preview--check-window window)
          (traceforge-text-preview--set (traceforge-text-preview-snapshot (traceforge-text-row-file row)))
          (traceforge-text-preview--reveal row window style)
          (setq done t))
      (unless done (traceforge-text-preview-clear)))))

(defun traceforge-text-preview-verify (row)
  "以已開啟的文件優先核對 ROW，其餘檔案重新核對磁碟。"
  (traceforge-text-preview--check row)
  (let ((file (traceforge-text-row-file row)))
    (traceforge-text-preview--check-file file)
    (if-let* ((buffer (find-buffer-visiting file)))
        (with-current-buffer buffer (traceforge-text-preview--target row))
      (unless (equal (string-remove-suffix "\r" (traceforge-text-preview--disk-line row)) (traceforge-text-row-text row))
        (user-error "%s" traceforge-text-preview--stale)))
    t))

(defun traceforge-text-preview-visit (row)
  "在工作台開啟 ROW，再次核對後定位到第一個命中。
呼叫端須先以 `traceforge-text-preview-verify' 確認同一列再離開搜尋介面。
跳過核對會直接嘗試開檔，原文不符時發出 user-error 並保留已開啟的分頁。"
  (traceforge-text-preview--check row)
  (let ((query-about-changed-file nil) (revert-without-query nil))
    (traceforge-workbench-open (traceforge-text-row-file row)))
  (let ((target (traceforge-text-preview--target row)))
    (unless (<= (point-min) target (point-max)) (widen))
    (goto-char target)
    (deactivate-mark)
    (run-hooks 'traceforge-workbench-move-hook)))

(provide 'traceforge-text-preview)
