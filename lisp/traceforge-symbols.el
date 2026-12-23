;;; traceforge-symbols.el --- 文件符號 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'imenu)

(cl-defstruct traceforge-symbol
  "文件內的候選名稱、種類、容器、位置及原始文件版本。"
  name kind container line position file buffer version)

(defvar-local traceforge-symbols--cache nil "最後一次完成索引的版本與項目。")

(defun traceforge-symbols--version ()
  "取得目前文件的索引版本。"
  (list buffer-file-name (buffer-chars-modified-tick) major-mode imenu-create-index-function))

(defun traceforge-symbols--current-p (version)
  "確認目前文件仍符合 VERSION，包括索引函式本身。"
  (and version (equal (car version) buffer-file-name)
       (eq (nth 1 version) (buffer-chars-modified-tick))
       (eq (nth 2 version) major-mode)
       (eq (nth 3 version) imenu-create-index-function)))

(defun traceforge-symbols--position (value)
  "將本文件有效的 VALUE 轉成整數，略過其他文件及自訂跳轉命令。"
  (let ((pos (cond ((integerp value) value)
                   ((and (markerp value) (eq (marker-buffer value) (current-buffer)))
                    (marker-position value)))))
    (and pos (<= (point-min) pos (point-max)) pos)))

(defun traceforge-symbols--leaf (entry version)
  "取出 VERSION 中 ENTRY 的名稱和位置。"
  (when-let* ((pos (traceforge-symbols--position (cdr entry))))
    (list (make-traceforge-symbol
           :name (substring-no-properties (car entry)) :kind 'symbol
           :position pos :line (line-number-at-pos pos)
           :file buffer-file-name :buffer (current-buffer) :version version))))

(defun traceforge-symbols--items (index version)
  "將 VERSION 的 INDEX 巢狀選單轉成可跳轉的項目。"
  (cl-loop for entry in index
           for name = (car-safe entry)
           when (and (stringp name) (not (string-empty-p name)))
           append (if (consp (car-safe (cdr entry)))
                      (traceforge-symbols--items (cdr entry) version)
                    (traceforge-symbols--leaf entry version))))

(defun traceforge-symbols--continuation-p ()
  "判斷行首是否位於字串、括號或明確反斜線續行內。"
  (let ((state (syntax-ppss)))
    (or (> (car state) 0) (nth 3 state)
        (and (> (point) (point-min)) (eq (char-before (1- (point))) ?\\)))))

(defun traceforge-symbols--dedent (stack indent)
  "移除 STACK 中遇到 INDENT 時已結束的定義。"
  (while (and stack (>= (caar stack) indent))
    (pop stack))
  stack)

(defun traceforge-symbols--between (stack end)
  "從前項下一行讀到 END 之前，核對 STACK 所涵蓋的縮排。"
  (while (and stack (< (point) end))
    (when (and (not (looking-at-p "[ \t]*\\(?:#\\|$\\)"))
               (<= (current-indentation) (caar stack))
               (not (traceforge-symbols--continuation-p)))
      (setq stack (traceforge-symbols--dedent stack (current-indentation))))
    (forward-line 1))
  stack)

(defun traceforge-symbols--containers (items)
  "依原文縮排補足 ITEMS 的容器，不把條件區塊當成前一筆定義的成員。"
  (let ((ordered (sort items :key #'traceforge-symbol-position :lessp #'<)) stack)
    (goto-char (point-min))
    (dolist (item ordered)
      (let* ((pos (traceforge-symbol-position item))
             (line (save-excursion (goto-char pos) (line-beginning-position)))
             (name (traceforge-symbol-name item)))
        (setq stack (traceforge-symbols--between stack line))
        (goto-char line)
        (let ((indent (current-indentation)))
          (setq stack (traceforge-symbols--dedent stack indent))
          (setf (traceforge-symbol-container item) (cdar stack))
          (push (cons indent (if stack (concat (cdar stack) "." name) name)) stack))
        (forward-line 1)))
    ordered))

(defun traceforge-symbols--python (index version)
  "將 VERSION 的 Python INDEX 轉為帶有定義類型的項目。"
  (cl-loop for entry in index
           for label = (car entry)
           for group = (consp (car-safe (cdr entry)))
           ;; 含子項的定義由選單首項記錄自身位置。
           for position = (if group (cdadr entry) (cdr entry))
           for tag = (string-match " (\\(class\\|def\\|async def\\))\\'" label)
           for class-p = (and tag (equal (match-string 1 label) "class"))
           for name = (if tag (substring label 0 tag) label)
           for items = (traceforge-symbols--leaf (cons name position) version)
           when (and class-p items)
           do (setf (traceforge-symbol-kind (car items)) 'class)
           append items
           when group append (traceforge-symbols--python (cddr entry) version)))

(defconst traceforge-symbols--java-rule
  '("TraceForge types"
    "\\_<\\(?:class\\|@?interface\\|enum\\)\\_>[ \t\r\n]+\\([[:alpha:]_$][[:alnum:]_$]*\\)" 1)
  "補上 Java 預設選單遺漏的型別，@ 在 java-mode 屬於符號字元，須明確比對。")

(defconst traceforge-symbols--record-rule
  '("TraceForge records"
    "\\_<record\\_>[ \t\r\n]+\\([[:alpha:]_$][[:alnum:]_$]*\\)[ \t\r\n]*[<(]" 1)
  "變數也能取名 record，只有後接參數或型別參數才視為紀錄。")

(defun traceforge-symbols--identity (item)
  "以名稱與位置辨識 ITEM，同一行可以有多個宣告。"
  (cons (traceforge-symbol-name item) (traceforge-symbol-position item)))

(defun traceforge-symbols--imenu ()
  "預設 imenu 超時會直接返回部分索引，超過期限的結果不可沿用。"
  (let* ((start (float-time))
         (index (funcall imenu-create-index-function)))
    (when (and (eq imenu-create-index-function #'imenu-default-create-index-function)
               (>= (- (float-time) start) imenu-max-index-time))
      (error "建立文件索引逾時"))
    index))

(defun traceforge-symbols--java (version)
  "在預設索引加入 VERSION 的 Java 型別，移除與型別重疊的方法。"
  (let* ((imenu-generic-expression (cons traceforge-symbols--java-rule
                                         (cons traceforge-symbols--record-rule imenu-generic-expression)))
         (imenu-generic-skip-comments-and-strings t)
         (imenu-case-fold-search nil)
         (index (traceforge-symbols--imenu))
         (group (assoc (car traceforge-symbols--java-rule) index))
         (records (assoc (car traceforge-symbols--record-rule) index))
         ;; 排除 case Foo record when (...) 的模式條件。
         (declared (append (cdr group) (cl-remove "when" (cdr records) :key #'car :test #'equal)))
         (types (traceforge-symbols--items declared version))
         (others (traceforge-symbols--items (remq records (remq group index)) version))
         (seen (make-hash-table :test #'equal)))
    (dolist (type types)
      (setf (traceforge-symbol-kind type) 'class)
      (puthash (traceforge-symbols--identity type) t seen))
    (nconc types (cl-delete-if (lambda (entry)
                                (gethash (traceforge-symbols--identity entry) seen))
                              others))))

(defconst traceforge-symbols--syntax-span 2048
  "語法快取的間距上限，以字元計。間距太大時，反向掃描會反覆解析同一段文字。")

(defun traceforge-symbols--index (version)
  "依主模式的索引來源取得 VERSION 的項目。"
  (cond ((and (eq major-mode 'java-mode)
              (eq imenu-create-index-function #'imenu-default-create-index-function))
         (let ((syntax-ppss-max-span (min syntax-ppss-max-span traceforge-symbols--syntax-span)))
           (traceforge-symbols--java version)))
        ((and (derived-mode-p 'python-mode)
              (eq imenu-create-index-function 'python-imenu-create-index))
         (let ((syntax-ppss-max-span (min syntax-ppss-max-span traceforge-symbols--syntax-span)))
           (traceforge-symbols--containers
            (traceforge-symbols--python (funcall imenu-create-index-function) version))))
        (t (traceforge-symbols--items (traceforge-symbols--imenu) version))))

(defun traceforge-symbols--collect ()
  "完成整份文件的讀取後才發布快取。"
  (let ((version (traceforge-symbols--version)))
    (save-match-data
      (save-mark-and-excursion
        (save-restriction
          (widen)
          (let ((items (traceforge-symbols--index version)))
            (unless (traceforge-symbols--current-p version) (error "索引期間文件已變更"))
            (setq traceforge-symbols--cache (cons version items))))))))

(defun traceforge-symbols-read (buffer)
  "取得 BUFFER 目前的符號 :items，無法讀取時以 :problem 標示原因。"
  (unless (and (buffer-live-p buffer) (buffer-local-value 'buffer-file-name buffer))
    (user-error "請指定已開啟的檔案緩衝區"))
  (with-current-buffer buffer
    (condition-case failure
        (progn
          (unless (traceforge-symbols--current-p (car traceforge-symbols--cache))
            (traceforge-symbols--collect))
          (list :items (cdr traceforge-symbols--cache)))
      (imenu-unavailable (list :problem 'unsupported))
      (error (list :problem 'failed :message (error-message-string failure))))))

(defun traceforge-symbols-valid-p (item)
  "判斷 ITEM 是否仍能在原文件定位。"
  (and (traceforge-symbol-p item) (buffer-live-p (traceforge-symbol-buffer item))
       (with-current-buffer (traceforge-symbol-buffer item)
         (traceforge-symbols--current-p (traceforge-symbol-version item)))))

(provide 'traceforge-symbols)
