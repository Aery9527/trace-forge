;;; traceforge-imports-java.el --- 檢查 Java 匯入變動 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'cc-mode)

(defconst traceforge-imports-java--name
  (let ((part "[[:alpha:]_$][[:alnum:]_$]*"))
    (concat part "\\(?:[ \t\r\n\f]*\\.[ \t\r\n\f]*" part "\\)*"))
  "以點號分隔的 Java 名稱，不含萬用字元。")

(defconst traceforge-imports-java--package
  (concat "package[ \t\r\n\f]+\\(" traceforge-imports-java--name "\\)[ \t\r\n\f]*;")
  "套件宣告，第一組是套件名稱。")

(defconst traceforge-imports-java--import
  (concat "import[ \t\r\n\f]+\\(static[ \t\r\n\f]+\\)?\\("
          traceforge-imports-java--name "\\(?:[ \t\r\n\f]*\\.[ \t\r\n\f]*\\*\\)?\\)[ \t\r\n\f]*;")
  "匯入宣告，第一組是靜態修飾，第二組是名稱。")

(defconst traceforge-imports-java--escape "\\\\u+\\([[:xdigit:]]\\{4\\}\\)"
  "可能改變識別字或註解邊界的 Unicode 跳脫。")

(defun traceforge-imports-java--reject (reason)
  "停止檢查，只回傳 REASON。"
  (throw 'traceforge-imports-java-rejected (list :reason reason)))

(defun traceforge-imports-java--comment ()
  "略過空白，若有註解則取出一筆並前進。"
  (skip-chars-forward " \t\r\n\f")
  (let ((start (point)))
    (cond
     ((looking-at "//[^\n]*")
      (goto-char (match-end 0))
      (buffer-substring-no-properties start (point)))
     ((looking-at-p "/\\*")
      (forward-char 2)
      (unless (search-forward "*/" nil t)
        (traceforge-imports-java--reject "檔首註解未結束，未套用"))
      (buffer-substring-no-properties start (point))))))

(defun traceforge-imports-java--declaration (pattern reason)
  "讀取符合 PATTERN 的宣告，否則回報 REASON。"
  (unless (looking-at pattern) (traceforge-imports-java--reject reason))
  (goto-char (match-end 0))
  (let* ((import (eq pattern traceforge-imports-java--import))
         (name (match-string-no-properties (if import 2 1)))
         (prefix (and import (match-beginning 1) "static ")))
    (concat prefix (replace-regexp-in-string "[ \t\r\n\f]" "" name))))

(defun traceforge-imports-java--setup ()
  "在檢查副本區分大小寫，讓註釋符號與其後的類型名稱分開。"
  (setq-local case-fold-search nil)
  (set-syntax-table (copy-syntax-table java-mode-syntax-table))
  (modify-syntax-entry ?@ "."))

(defun traceforge-imports-java--read (text)
  "只讀取 TEXT 的宣告區，保留註解與正文供比對。"
  (with-temp-buffer
    (traceforge-imports-java--setup)
    (insert (substring-no-properties text))
    (goto-char (point-min))
    (let (package imports comments done)
      (while (not done)
        (cl-loop for comment = (traceforge-imports-java--comment) while comment do (push comment comments))
        (cond
         ((looking-at-p "package\\_>")
          (or (and (not (or package imports))
                   (setq package (traceforge-imports-java--declaration
                                  traceforge-imports-java--package "無法辨認套件宣告，未套用")))
              (traceforge-imports-java--reject "套件宣告位置或數量不符，未套用")))
         ((looking-at-p "import\\_>")
          (push (traceforge-imports-java--declaration
                 traceforge-imports-java--import "無法辨認匯入宣告，未套用") imports))
         (t (setq done t))))
      (list :package package :imports (delete-dups (nreverse imports))
            :comments (sort comments #'string<)
            :body (buffer-substring-no-properties (point) (point-max))))))

(defun traceforge-imports-java--verify (original result)
  "核對 ORIGINAL 和 RESULT 中不應變動的內容。"
  (unless (equal (plist-get original :package) (plist-get result :package))
    (traceforge-imports-java--reject "整理建議改變套件宣告，未套用"))
  (unless (equal (plist-get original :comments) (plist-get result :comments))
    (traceforge-imports-java--reject "整理建議改變註解，未套用"))
  (unless (equal (plist-get original :body) (plist-get result :body))
    (traceforge-imports-java--reject "整理建議改變正文，未套用")))

(defconst traceforge-imports-java--tag
  "\\(?:{@\\(?:link\\(?:plain\\)?\\|value\\)\\|@see\\|@throws\\|@exception\\)\\_>"
  "需要核對名稱的 Javadoc 標記。")

(defun traceforge-imports-java--reference (tag limit)
  "取出 TAG 的引用文字，最多到註解結尾 LIMIT。"
  (let ((start (point)))
    (cond
     ((string-prefix-p "{" tag)
      (goto-char (or (search-forward "}" limit t) limit)))
     ((equal tag "@see")
      (let ((end (min limit (line-end-position))))
        (if (and (search-forward "(" end t) (search-forward ")" limit t))
            (goto-char (max (point) end))
          (goto-char end))))
     ((looking-at (concat "[ \t\r\n]+" traceforge-imports-java--name))
      (goto-char (min limit (match-end 0)))))
    (buffer-substring-no-properties start (point))))

(defun traceforge-imports-java--docs ()
  "擷取正文及檔首註解內的 Javadoc 引用，不收錄其他說明。"
  (goto-char (point-min))
  (let (refs)
    (while (re-search-forward traceforge-imports-java--tag nil t)
      (let* ((tag (match-string-no-properties 0))
             (state (save-excursion (syntax-ppss (match-beginning 0))))
             (start (nth 8 state)))
        (when (and (nth 4 state) (save-excursion (goto-char start) (looking-at-p "/\\*\\*")))
          (push (traceforge-imports-java--reference
                 tag (save-excursion (or (search-forward "*/" nil t) (point-max)))) refs))))
    (string-join refs "\n")))

(defun traceforge-imports-java--conservative-p ()
  "語法表無法可靠區分字串或註解時，改用保守比對。"
  (goto-char (point-min))
  (or (re-search-forward (concat "\"\"\"\\|" traceforge-imports-java--escape) nil t)
      (cl-loop while (search-forward "\n" nil t)
               thereis (nth 3 (save-excursion (syntax-ppss (1- (point))))))
      (let ((state (syntax-ppss (point-max))))
        (or (nth 3 state) (and (nth 4 state) (not (nth 7 state)))))))

(defun traceforge-imports-java--scan (pattern code)
  "找出第一個符合 PATTERN 的未限定名稱。CODE 非空時排除字串與註解。"
  (goto-char (point-min))
  (cl-loop while (re-search-forward pattern nil t)
           for start = (match-beginning 0)
           for name = (match-string-no-properties 0)
           unless (or (eq (char-before start) ?.)
                      (and code (save-excursion (nth 8 (syntax-ppss start)))))
           return name))

(defun traceforge-imports-java--escaped (pattern)
  "依 PATTERN 檢查換算 Unicode 跳脫後的文字。"
  (goto-char (point-min))
  (while (re-search-forward traceforge-imports-java--escape nil t)
    (replace-match (char-to-string (string-to-number (match-string 1) 16)) t t))
  (traceforge-imports-java--scan pattern nil))

(defun traceforge-imports-java--used (source names)
  "在 SOURCE 中尋找 NAMES 的引用，回傳一個仍有引用的簡名。"
  (with-temp-buffer
    (traceforge-imports-java--setup)
    (insert (string-join (plist-get source :comments) "\n") "\n" (plist-get source :body))
    (let ((pattern (regexp-opt names 'symbols)))
      (if (traceforge-imports-java--conservative-p)
          (or (traceforge-imports-java--scan pattern nil)
              (traceforge-imports-java--escaped pattern))
        (or (traceforge-imports-java--scan pattern t)
            (let ((refs (traceforge-imports-java--docs)))
              (erase-buffer)
              (insert refs)
              (traceforge-imports-java--scan pattern nil)))))))

(defun traceforge-imports-java--prefix (name)
  "取 NAME 最後一個點號以前的來源，保留末尾點號與靜態標記。"
  (if (string-match "[^.]+\\'" name) (substring name 0 (match-beginning 0)) ""))

(defun traceforge-imports-java--missing (before after)
  "從 BEFORE 找出 AFTER 不再涵蓋的簡名和原完整名稱。"
  (let (missing)
    (dolist (name (seq-difference before after #'equal) missing)
      (let ((prefix (traceforge-imports-java--prefix name)))
        (cond
         ((string-suffix-p ".*" name)
          (or (seq-some (lambda (item) (equal prefix (traceforge-imports-java--prefix item))) after)
              (traceforge-imports-java--reject (format "無法確認可移除 %s，未套用" name))))
         ((not (member (concat prefix "*") after))
          (push (cons (substring name (length prefix)) name) missing)))))))

(defun traceforge-imports-java-check (preview)
  "核對原分頁與 PREVIEW 的匯入，回傳新增項目及拒絕原因。"
  (catch 'traceforge-imports-java-rejected
    (save-match-data
      (let* ((text (save-restriction (widen) (buffer-substring-no-properties (point-min) (point-max))))
             (source (traceforge-imports-java--read text))
             (result (traceforge-imports-java--read preview))
             (before (plist-get source :imports))
             (after (plist-get result :imports)))
        (traceforge-imports-java--verify source result)
        (when-let* ((missing (traceforge-imports-java--missing before after))
                    (used (traceforge-imports-java--used source (mapcar #'car missing))))
          (traceforge-imports-java--reject
           (format "匯入 %s 可能仍在使用，未套用整理結果。請確認專案相依項目" (cdr (assoc used missing)))))
        (list :added (seq-difference after before #'equal))))))

(provide 'traceforge-imports-java)
;;; traceforge-imports-java.el ends here
