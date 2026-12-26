;;; traceforge-git-patch.el --- 核對 Git 原始文字與差異區塊 -*- lexical-binding: t; -*-
(require 'cl-lib)

(cl-defstruct traceforge-git-side
  "檔案存在狀態、整理後的文字與原始格式。"
  exists text lines bom eol)

(cl-defstruct traceforge-git-patch
  "左右兩側文字、比較狀態及已核對的差異區塊。"
  left right state hunks bom-change eol-change)

(defconst traceforge-git-patch--mib 1048576)
(defconst traceforge-git-patch--invalid "Git 差異格式或內容不符")

(defun traceforge-git-patch--decode (bytes label)
  "檢查 LABEL 的 BYTES 並保留開頭的 BOM。"
  (when (or (not (stringp bytes)) (multibyte-string-p bytes))
    (user-error "%s需要原始位元組" label))
  (when (> (length bytes) traceforge-git-patch--mib)
    (user-error "%s超過 1 MiB" label))
  (when (string-search "\0" bytes)
    (user-error "%s為二進位檔" label))
  (let ((text (decode-coding-string bytes 'utf-8-unix)))
    ;; Emacs 可把無效位元組解碼成 Unicode 範圍以外的字元。
    (when (string-match-p (rx (not (in "\0-\uD7FF\uE000-\U0010ffff"))) text)
      (user-error "%s不是有效的 UTF-8" label))
    text))

(defun traceforge-git-patch--eol (text)
  "辨認 TEXT 的原始換行格式。"
  (cond
   ((not (string-search "\r" text)) (if (string-search "\n" text) 'lf 'none))
   ((not (string-search "\n" text)) 'cr)
   ((or (string-match-p (rx (or string-start (not "\r")) "\n") text)
        (string-match-p (rx "\r" (or string-end (not "\n"))) text))
    'mixed)
   (t 'crlf)))

(defun traceforge-git-patch--count (text label)
  "核對 LABEL 的 TEXT 各行長度並回傳行數。"
  (let ((start 0) (count 0) (len (length text)))
    (while (< start len)
      (let ((end (or (string-search "\n" text start) len)))
        (when (> (- end start) 32768) (user-error "%s單行超過 32,768 字元" label))
        (setq start (1+ end) count (1+ count))))
    (when (> count 50000) (user-error "%s超過 50,000 行" label))
    count))

(defconst traceforge-git-patch--lfs
  (rx string-start "version https://" (or "git-lfs" "hawser") ".github.com/spec/v1"
      (or "\r" "\n" string-end)))

(defun traceforge-git-patch--side (bytes label)
  "為 LABEL 建立保留原始格式的內容，BYTES 為 nil 時表示沒有檔案。"
  (let* ((raw (if bytes (traceforge-git-patch--decode bytes label) ""))
         (bom (string-prefix-p "\ufeff" raw))
         (text (if bom (substring raw 1) raw))
         (eol (traceforge-git-patch--eol text)))
    (when (string-match-p traceforge-git-patch--lfs text)
      (user-error "%s為 Git LFS 指標檔" label))
    (when (memq eol '(crlf mixed))
      (setq text (string-replace "\r\n" "\n" text)))
    (when (memq eol '(cr mixed))
      (setq text (subst-char-in-string ?\r ?\n text)))
    (make-traceforge-git-side
     :exists (and bytes t) :bom bom :eol eol :text text
     :lines (traceforge-git-patch--count text label))))

(defun traceforge-git-patch--state (left right)
  "依 LEFT、RIGHT 決定是否需要 Git 比較。"
  (let ((a (traceforge-git-side-text left))
        (b (traceforge-git-side-text right)))
    (cond
     ((and (not (traceforge-git-side-exists left))
           (not (traceforge-git-side-exists right))) 'absent)
     ((not (equal a b)) (if (or (string-empty-p a) (string-empty-p b)) 'changed 'pending))
     ((and (traceforge-git-side-exists left) (traceforge-git-side-exists right)) 'same)
     (t 'empty))))

(defun traceforge-git-patch-prepare (old new)
  "比較 OLD 與 NEW 的原始位元組。缺檔以 nil 表示，需 Git 比較時狀態為 pending。"
  (save-match-data
    (let* ((case-fold-search nil)
           (left (traceforge-git-patch--side old "左側"))
           (right (traceforge-git-patch--side new "右側"))
           (state (traceforge-git-patch--state left right))
           (pair (make-traceforge-git-patch :left left :right right :state state)))
      (when (eq state 'changed)
        (setf (traceforge-git-patch-hunks pair)
              (list (list 0 (traceforge-git-side-lines left) 0 (traceforge-git-side-lines right)))))
      (when (and (eq state 'same) (not (equal old new)))
        (traceforge-git-patch--format pair old new))
      pair)))

(defun traceforge-git-patch--format (pair old new)
  "在 PAIR 文字相同時分辨 OLD 和 NEW 的 BOM 及換行差異。"
  (let ((a (traceforge-git-side-bom (traceforge-git-patch-left pair)))
        (b (traceforge-git-side-bom (traceforge-git-patch-right pair))))
    (setf (traceforge-git-patch-state pair) 'format
          (traceforge-git-patch-bom-change pair) (not (eq a b))
          (traceforge-git-patch-eol-change pair)
          (not (eq t (compare-strings old (if a 3 0) nil new (if b 3 0) nil))))))

(defconst traceforge-git-patch--header
  (rx "diff --git a/base b/current\nindex "
      (** 4 64 (in "0-9a-f")) ".." (** 4 64 (in "0-9a-f"))
      " 100644\n--- a/base\n+++ b/current\n"))

(defconst traceforge-git-patch--range
  (rx "@@ -" (group (** 1 5 (in "0-9"))) (opt "," (group (** 1 5 (in "0-9"))))
      " +" (group (** 1 5 (in "0-9"))) (opt "," (group (** 1 5 (in "0-9"))))
      " @@" (opt " " (* (not "\n"))) "\n")
  "只擷取區塊範圍，略過可能截斷 UTF-8 的函式說明。")

(defconst traceforge-git-patch--no-lf
  (regexp-quote "\\ No newline at end of file\n"))

(defun traceforge-git-patch--reject ()
  "拒絕整份不符的差異。"
  (user-error "%s" traceforge-git-patch--invalid))

(defun traceforge-git-patch--index (side)
  "為 SIDE 的 UTF-8 位元組建立行首索引，最後一格是內容結尾。"
  (let* ((text (encode-coding-string (traceforge-git-side-text side) 'utf-8-unix))
         (count (traceforge-git-side-lines side))
         (starts (make-vector (1+ count) 0))
         (offset 0))
    (dotimes (i (1- count))
      (setq offset (1+ (string-search "\n" text offset)))
      (aset starts (1+ i) offset))
    (aset starts count (length text))
    (cons text starts)))

(defun traceforge-git-patch--span (index group minimum)
  "從 GROUP 讀取 INDEX 一側的起訖行，起點不得小於 MINIMUM。"
  (let* ((number (string-to-number (match-string (1+ group))))
         (count (string-to-number (or (match-string (+ group 2)) "1")))
         (start (if (zerop count) number (1- number)))
         (end (+ start count)))
    (unless (and (<= minimum start) (< end (length (cdr index))))
      (traceforge-git-patch--reject))
    (cons start end)))

(defun traceforge-git-patch--gap (index first end)
  "取出 INDEX 從 FIRST 到 END 之前未改動的位元組。"
  (substring (car index) (aref (cdr index) first) (aref (cdr index) end)))

(defun traceforge-git-patch--consume (pattern)
  "確認目前位置符合 PATTERN 並跳過，留下比對欄位。"
  (unless (looking-at pattern) (traceforge-git-patch--reject))
  (goto-char (match-end 0)))

(defun traceforge-git-patch--body (index span sign)
  "核對 SIGN 開頭的增刪行與 INDEX 的 SPAN 範圍完全相同。"
  (let ((text (car index)) (starts (cdr index)))
    (cl-loop for i from (car span) below (cdr span) do
             (let* ((end (aref starts (1+ i)))
                    (lf (= (aref text (1- end)) ?\n))
                    (limit (if lf (1- end) end))
                    (next (+ (point) 1 (- limit (aref starts i)))))
               (unless (and (eq (char-after) sign) (< next (point-max))
                            (eq (char-after next) ?\n)
                            (eq t (compare-strings text (aref starts i) limit
                                                   (buffer-substring-no-properties (1+ (point)) next) 0 nil)))
                 (traceforge-git-patch--reject))
               (goto-char (1+ next))
               (unless lf (traceforge-git-patch--consume traceforge-git-patch--no-lf))))))

(defun traceforge-git-patch--blocks (left right)
  "依序核對 LEFT、RIGHT 與目前緩衝區中的所有區塊。"
  (let ((a 0) (b 0) (count 0) hunks)
    (traceforge-git-patch--consume traceforge-git-patch--header)
    (while (not (eobp))
      (when (> (cl-incf count) 5000) (user-error "Git 差異超過 5,000 個區塊"))
      (traceforge-git-patch--consume traceforge-git-patch--range)
      (let* ((x (traceforge-git-patch--span left 0 a))
             (y (traceforge-git-patch--span right 2 b))
             (minus (- (cdr x) (car x))) (plus (- (cdr y) (car y))))
        (unless (and (> (+ minus plus) 0)
                     (= (- (car x) a) (- (car y) b))
                     (equal (traceforge-git-patch--gap left a (car x))
                            (traceforge-git-patch--gap right b (car y))))
          (traceforge-git-patch--reject))
        (traceforge-git-patch--body left x ?-)
        (traceforge-git-patch--body right y ?+)
        (push (list (car x) minus (car y) plus) hunks)
        (setq a (cdr x) b (cdr y))))
    (unless (and hunks
                 (equal (traceforge-git-patch--gap left a (1- (length (cdr left))))
                        (traceforge-git-patch--gap right b (1- (length (cdr right))))))
      (traceforge-git-patch--reject))
    (nreverse hunks)))

(defun traceforge-git-patch-parse (pair bytes)
  "以 Git 的零背景行回覆 BYTES 核對等候中的 PAIR，回傳新結果。"
  (unless (and (traceforge-git-patch-p pair) (eq (traceforge-git-patch-state pair) 'pending)
               (stringp bytes) (not (multibyte-string-p bytes)))
    (traceforge-git-patch--reject))
  (when (> (length bytes) (* 4 traceforge-git-patch--mib))
    (user-error "Git 差異超過 4 MiB"))
  (save-match-data
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert bytes)
      (goto-char (point-min))
      (let ((case-fold-search nil)
            (result (copy-traceforge-git-patch pair)))
        (setf (traceforge-git-patch-hunks result)
              (traceforge-git-patch--blocks
               (traceforge-git-patch--index (traceforge-git-patch-left pair))
               (traceforge-git-patch--index (traceforge-git-patch-right pair)))
              (traceforge-git-patch-state result) 'changed)
        result))))

(provide 'traceforge-git-patch)
;;; traceforge-git-patch.el ends here
