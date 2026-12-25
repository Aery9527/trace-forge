;;; traceforge-imports-go.el --- 檢查 Go 匯入變動 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'eglot)

(cl-defstruct traceforge-go-import
  "一筆 Go 匯入及未使用診斷應覆蓋的全文範圍。"
  path alias start end)

(defvar traceforge-imports-go--comments nil "本次讀取宣告時收集的註解。")

(defun traceforge-imports-go--reject (reason)
  "只回傳拒絕原因 REASON。"
  (throw 'traceforge-imports-go-rejected (list :reason reason)))

(defun traceforge-imports-go--take (pattern)
  "若目前位置符合 PATTERN，取出文字並前進。"
  (when (looking-at pattern)
    (goto-char (match-end 0))
    (match-string-no-properties 0)))

(defun traceforge-imports-go--comment ()
  "取出目前位置的一筆註解，區塊註解未結束時拒絕。"
  (or (traceforge-imports-go--take "//[^\n]*")
      (when (looking-at-p "/\\*")
        (let ((start (point)))
          (forward-char 2)
          (unless (search-forward "*/" nil t)
            (traceforge-imports-go--reject "檔首註解未結束，未套用"))
          (buffer-substring-no-properties start (point))))))

(defun traceforge-imports-go--gap ()
  "略過空白並收集註解，若已跨行就回傳非空值。"
  (let ((start (point)) comment)
    (skip-chars-forward " \t\r\n")
    (while (setq comment (traceforge-imports-go--comment))
      (push comment traceforge-imports-go--comments)
      (skip-chars-forward " \t\r\n"))
    (save-excursion (search-backward "\n" start t))))

(defun traceforge-imports-go--end (group)
  "讀取宣告分隔，GROUP 為真時允許右括號直接結束一筆匯入。"
  (unless (or (traceforge-imports-go--gap) (eobp) (and group (eq (char-after) ?\)))
              (traceforge-imports-go--take ";"))
    (traceforge-imports-go--reject "套件或匯入宣告缺少分隔，未套用"))
  (traceforge-imports-go--gap))

(defun traceforge-imports-go--spec ()
  "讀取一筆匯入，保留別名或帶引號路徑的起訖位置。"
  (let* ((start (point))
         (alias (traceforge-imports-go--take "\\.\\|[[:alpha:]_][[:alnum:]_]*"))
         (end (point)))
    (when (and alias (traceforge-imports-go--gap))
      (traceforge-imports-go--reject "無法辨認跨行的匯入別名，未套用"))
    (let ((quoted (traceforge-imports-go--take
                   "\\([\"`]\\)[^\"`\\\\[:space:]]+\\1")))
      (unless quoted (traceforge-imports-go--reject "無法辨認匯入路徑，未套用"))
      (make-traceforge-go-import :path (substring quoted 1 -1) :alias alias
                                 :start start :end (if alias end (point))))))

(defun traceforge-imports-go--group ()
  "讀取括號內的匯入，回傳反序清單。"
  (traceforge-imports-go--gap)
  (let (items)
    (while (not (traceforge-imports-go--take ")"))
      (push (traceforge-imports-go--spec) items)
      (traceforge-imports-go--end t))
    items))

(defun traceforge-imports-go--read (text)
  "在無屬性的 TEXT 副本讀取套件、匯入、註解與正文。"
  (with-temp-buffer
    (setq-local case-fold-search nil)
    (insert (substring-no-properties text))
    (goto-char (point-min))
    (let (traceforge-imports-go--comments package imports)
      (traceforge-imports-go--gap)
      (unless (traceforge-imports-go--take "package\\_>")
        (traceforge-imports-go--reject "找不到 Go 套件宣告，未套用"))
      (traceforge-imports-go--gap)
      (setq package (traceforge-imports-go--take "[[:alpha:]_][[:alnum:]_]*"))
      (unless package (traceforge-imports-go--reject "無法辨認套件名稱，未套用"))
      (traceforge-imports-go--end nil)
      (while (traceforge-imports-go--take "import\\_>")
        (traceforge-imports-go--gap)
        (if (traceforge-imports-go--take "(")
            (setq imports (nconc (traceforge-imports-go--group) imports))
          (push (traceforge-imports-go--spec) imports))
        (traceforge-imports-go--end nil))
      (list :package package :comments (sort traceforge-imports-go--comments #'string<)
            :imports (nreverse imports) :body (buffer-substring-no-properties (point) (point-max))))))

(defun traceforge-imports-go--name (item)
  "回傳 ITEM 的路徑，保留明確指定的別名。"
  (let ((alias (traceforge-go-import-alias item)) (path (traceforge-go-import-path item)))
    (if alias (format "%s \"%s\"" alias path) path)))

(defun traceforge-imports-go--counts (items)
  "按路徑與別名統計 ITEMS 的份數。"
  (let ((counts (make-hash-table :test #'equal)))
    (dolist (item items counts)
      (cl-incf (gethash (traceforge-imports-go--name item) counts 0)))))

(defun traceforge-imports-go--extra (items other)
  "依序取 ITEMS 中無法與 OTHER 一對一配對的項目。"
  (let ((counts (traceforge-imports-go--counts other)))
    (cl-loop for item in items
             for name = (traceforge-imports-go--name item)
             if (> (gethash name counts 0) 0) do (cl-decf (gethash name counts))
             else collect item)))

(defun traceforge-imports-go--protected-p (item)
  "ITEM 為必須原樣保留的特殊匯入時回傳非空值。"
  (or (equal "C" (traceforge-go-import-path item))
      (member (traceforge-go-import-alias item) '("_" "."))))

(defun traceforge-imports-go--removed (extra added)
  "以來源多出的 EXTRA 核對 ADDED 中新增的別名，保留真正消失的項目。"
  (let ((unmatched (copy-sequence added)) removed)
    (dolist (item extra (nreverse removed))
      (let* ((path (traceforge-go-import-path item))
             (match (seq-find (lambda (new) (equal path (traceforge-go-import-path new))) unmatched)))
        (cond
         ((or (traceforge-imports-go--protected-p item)
              (and match (or (traceforge-go-import-alias item)
                             (traceforge-imports-go--protected-p match))))
          (traceforge-imports-go--reject
           (format "建議會移除特殊匯入或變更別名 %s，未套用" (traceforge-imports-go--name item))))
         (match (setq unmatched (delq match unmatched)))
         (t (push item removed)))))))

(defun traceforge-imports-go--range (range)
  "從 RANGE 取出起訖行欄，忽略屬性次序。"
  (let ((start (plist-get range :start)) (end (plist-get range :end)))
    (list (plist-get start :line) (plist-get start :character)
          (plist-get end :line) (plist-get end :character))))

(defun traceforge-imports-go--proof (diag)
  "只採用目前版本的 Eglot 未使用匯入診斷 DIAG，回傳原始範圍。"
  (when (eq (flymake-diagnostic-backend diag) #'eglot-flymake-backend)
    (let* ((data (flymake-diagnostic-data diag))
           (raw (alist-get 'eglot-lsp-diag data))
           (version (alist-get 'eglot--doc-version data)))
      (when (and (natnump version) (equal version eglot--docver)
                 (equal (plist-get raw :source) "compiler")
                 (equal (plist-get raw :code) "UnusedImport"))
        (traceforge-imports-go--range (plist-get raw :range))))))

(defun traceforge-imports-go--pending (original removed)
  "逐一核對 ORIGINAL 的位置，只列出 REMOVED 中證明不足的名稱。"
  (let ((needed (traceforge-imports-go--counts removed))
        (ranges (make-hash-table :test #'equal)))
    (dolist (diag (flymake-diagnostics))
      (when-let* ((range (traceforge-imports-go--proof diag)))
        (puthash range t ranges)))
    (dolist (item original)
      (when-let* ((name (traceforge-imports-go--name item))
                  ((> (gethash name needed 0) 0))
                  (range (eglot-region-range (traceforge-go-import-start item) (traceforge-go-import-end item)))
                  ((gethash (traceforge-imports-go--range range) ranges)))
        (cl-decf (gethash name needed))))
    (delete-dups (cl-loop for item in original
                          for name = (traceforge-imports-go--name item)
                          when (> (gethash name needed 0) 0) collect name))))

(defun traceforge-imports-go--compare (source result)
  "核對 SOURCE 和 RESULT，拒絕非匯入區的變更與註解遺失。"
  (unless (equal (plist-get source :package) (plist-get result :package))
    (traceforge-imports-go--reject "整理建議改變套件宣告，未套用"))
  (unless (equal (plist-get source :comments) (plist-get result :comments))
    (traceforge-imports-go--reject "整理建議改變註解，未套用"))
  (unless (equal (plist-get source :body) (plist-get result :body))
    (traceforge-imports-go--reject "整理建議改變正文，未套用"))
  (let* ((before (plist-get source :imports)) (after (plist-get result :imports))
         (added (traceforge-imports-go--extra after before))
         (removed (traceforge-imports-go--removed (traceforge-imports-go--extra before after) added)))
    (list :added (delete-dups (mapcar #'traceforge-imports-go--name added))
          :pending (and removed (traceforge-imports-go--pending before removed)))))

(defun traceforge-imports-go-check (preview)
  "核對來源分頁與 PREVIEW，回傳新增項目、待確認項目或拒絕原因。"
  (catch 'traceforge-imports-go-rejected
    (save-match-data
      (save-excursion
        (save-restriction
          (widen)
          (traceforge-imports-go--compare
           (traceforge-imports-go--read (buffer-substring-no-properties (point-min) (point-max)))
           (traceforge-imports-go--read preview)))))))

(provide 'traceforge-imports-go)
;;; traceforge-imports-go.el ends here
