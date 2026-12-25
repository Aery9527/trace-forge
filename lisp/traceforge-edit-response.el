;;; traceforge-edit-response.el --- 驗證服務建議的文字修改 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-batch)

(declare-function eglot-path-to-uri "eglot" (path &rest options))
(defvar eglot--docver)
(defvar eglot-move-to-linepos-function)
(defvar eglot-current-linepos-function)

(cl-defstruct traceforge-edit-snapshot
  "同一輪送出查詢後的文件識別。"
  buffer                                ; 當時的分頁。
  file                                  ; 分頁所用的完整檔名。
  tick                                  ; 文字修改序號。
  version)                              ; Eglot 非負文件版本或 nil。

(defun traceforge-edit-response-snapshot (buffer)
  "記錄 BUFFER 的文件版本和修改狀態。"
  (unless (and (buffer-live-p buffer) (buffer-file-name buffer))
    (user-error "無法記錄已關閉或沒有檔名的文件"))
  (with-current-buffer buffer
    (when (< (or (bound-and-true-p eglot--docver) 0) 0)
      (user-error "%s 尚未由語言服務接管" buffer-file-name))
    (make-traceforge-edit-snapshot
     :buffer buffer :file (substring-no-properties buffer-file-name)
     :tick (buffer-chars-modified-tick) :version (bound-and-true-p eglot--docver))))

(defun traceforge-edit-response--object (value keys)
  "核對 VALUE 的屬性清單，只允許 KEYS 中各欄位出現一次。"
  (unless (plistp value) (user-error "修改物件格式錯誤"))
  (let ((available (copy-sequence keys)))
    (cl-loop for (key _) on value by #'cddr do
             (unless (memq key available) (user-error "修改包含未知或重複欄位 %s" key))
             (setq available (delq key available)))))

(defun traceforge-edit-response--entries (raw uri)
  "將 RAW 的文件修改統一成清單，單檔向量使用來源 URI。"
  (if (vectorp raw)
      (list (list :textDocument (list :uri uri) :edits raw))
    (traceforge-edit-response--object raw '(:changes :documentChanges :changeAnnotations))
    (let ((map (plist-get raw :changes))
          (entries (plist-get raw :documentChanges)))
      (when (plist-get raw :changeAnnotations) (user-error "尚不支援帶註解的修改"))
      (unless (and (plistp map) (or (null entries) (vectorp entries)))
        (user-error "工作區修改清單格式錯誤"))
      (when (and map (length> entries 0)) (user-error "服務同時提供兩份修改清單"))
      (if map (traceforge-edit-response--changes map) (append entries nil)))))

(defun traceforge-edit-response--changes (map)
  "將 MAP 的 URI 鍵還原成字串，保留重複項目供解碼後核對。"
  (cl-loop for (key edits) on map by #'cddr
           unless (keywordp key) do (user-error "檔案識別格式錯誤")
           collect (list :textDocument (list :uri (substring (symbol-name key) 1)) :edits edits)))

(cl-defstruct traceforge-edit-change
  "一份文件的原始版本與按回覆次序排列的修改。"
  file                                  ; 已解碼的檔名。
  version                               ; 要求的文件版本，nil 表示未指定。
  locations                             ; 修改範圍，保留欄位編碼。
  texts)                                ; 與範圍一一對應的新文字。

(defconst traceforge-edit-response--origin
  '(:start (:line 0 :character 0) :end (:line 0 :character 0))
  "空修改向量也必須核對 URI，以文件起點交給位置解析器。")

(defun traceforge-edit-response--range-fields (range)
  "核對 RANGE 內的欄位名稱與重複鍵。"
  (traceforge-edit-response--object range '(:start :end))
  (dolist (key '(:start :end))
    (traceforge-edit-response--object (plist-get range key) '(:line :character))))

(defun traceforge-edit-response--text (edit)
  "核對 EDIT 與範圍的欄位，將取代文字換成緩衝區內的換行。"
  (traceforge-edit-response--object edit '(:range :newText))
  (let ((range (plist-get edit :range))
        (text (plist-get edit :newText)))
    (traceforge-edit-response--range-fields range)
    (unless (stringp text) (user-error "缺少有效的取代文字"))
    (let ((plain (string-replace "\r\n" "\n" (substring-no-properties text))))
      (when (string-match-p "[\0\r]" plain) (user-error "取代文字含有 NUL 或單獨的 CR"))
      plain)))

(defun traceforge-edit-response--ranges (uri edits coding)
  "依 CODING 驗證 URI 與 EDITS 的全部範圍，不容許略過。"
  (let* ((ranges (if (length> edits 0) (mapcar (lambda (item) (plist-get item :range)) edits)
                   (list traceforge-edit-response--origin)))
         (items (vconcat (mapcar (lambda (range) (list :uri uri :range range)) ranges)))
         (parsed (traceforge-lsp-query-locations items coding)))
    (unless (zerop (cdr parsed)) (user-error "部分修改範圍無效"))
    (car parsed)))

(defun traceforge-edit-response--file (document edits coding)
  "核對 DOCUMENT 指定的文件、版本與 EDITS，以 CODING 記錄位置。"
  (traceforge-edit-response--object document '(:uri :version))
  (let ((uri (plist-get document :uri)) (version (plist-get document :version)))
    (unless (stringp uri) (user-error "缺少文件 URI"))
    (unless (vectorp edits) (user-error "修改清單必須是向量"))
    (unless (or (null version) (and (natnump version) (<= version 2147483647)))
      (user-error "文件版本無效"))
    (let* ((texts (mapcar #'traceforge-edit-response--text edits))
           (locations (traceforge-edit-response--ranges uri edits coding)))
      (make-traceforge-edit-change :file (traceforge-location-file (car locations))
                                   :version version :locations locations :texts texts))))

(defun traceforge-edit-response--error-file (entry coding)
  "僅在報錯時嘗試以 CODING 核對 ENTRY 的本機檔名，不以解碼錯誤取代原始原因。"
  (when (plistp entry)
    (let* ((doc (plist-get entry :textDocument))
           (uri (pcase (plist-get entry :kind)
                  ("rename" (plist-get entry :oldUri))
                  ((or "create" "delete") (plist-get entry :uri))
                  (_ (and (plistp doc) (plist-get doc :uri))))))
      (ignore-errors
        (traceforge-location-file (car (traceforge-edit-response--ranges uri [] coding)))))))

(defun traceforge-edit-response--entry (entry coding)
  "只允許 ENTRY 提供文字修改，使用 CODING 解析範圍。"
  (condition-case err
      (progn
        (when (and (plistp entry) (member (plist-get entry :kind) '("create" "rename" "delete")))
          (user-error "目前只支援文字修改，無法建立、搬移、改名或刪除檔案"))
        (traceforge-edit-response--object entry '(:textDocument :edits))
        (traceforge-edit-response--file (plist-get entry :textDocument) (plist-get entry :edits) coding))
    (user-error
     (if-let* ((file (traceforge-edit-response--error-file entry coding)))
         (user-error "%s。%s" file (error-message-string err))
       (signal (car err) (cdr err))))))

(defun traceforge-edit-response-parse (raw uri coding)
  "核對 RAW 的修改目標。URI 和 CODING 來自本次要求。"
  (let ((seen (make-hash-table :test 'equal)) changes)
    (dolist (entry (traceforge-edit-response--entries raw uri) (nreverse changes))
      (let* ((change (traceforge-edit-response--entry entry coding))
             (file (traceforge-edit-change-file change))
             (key (downcase file)))
        (when (gethash key seen) (user-error "修改目標重複 %s" file))
        (puthash key t seen)
        (when (traceforge-edit-change-texts change) (push change changes))))))

(defun traceforge-edit-response-files (changes)
  "取得 CHANGES 中的目標檔名。"
  (mapcar #'traceforge-edit-change-file changes))

(defun traceforge-edit-response--match (file snapshots)
  "在 SNAPSHOTS 找出 FILE 唯一對應的快照，忽略檔名大小寫。"
  (let ((matches (seq-filter (lambda (item)
                               (string-equal-ignore-case file (traceforge-edit-snapshot-file item)))
                             snapshots)))
    (unless (length= matches 1) (user-error "%s 缺少快照或對應到多份快照" file))
    (car matches)))

(defun traceforge-edit-response--verify (change snapshot)
  "在 SNAPSHOT 所屬分頁比對版本和 CHANGE 的原始要求。"
  (let ((file (traceforge-edit-snapshot-file snapshot))
        (version (traceforge-edit-change-version change))
        (coding (traceforge-location-coding (car (traceforge-edit-change-locations change)))))
    (unless (and (equal buffer-file-name file)
                 (= (traceforge-edit-snapshot-tick snapshot) (buffer-chars-modified-tick))
                 (equal (traceforge-edit-snapshot-version snapshot) (bound-and-true-p eglot--docver)))
      (user-error "%s 文件已變動，請重新取得修改" file))
    (when (and version (not (equal version (traceforge-edit-snapshot-version snapshot))))
      (user-error "%s 回覆版本與文件不符" file))
    (unless (eq coding eglot-move-to-linepos-function)
      (user-error "%s 欄位編碼與來源不符" file))))

(defun traceforge-edit-response--document (change snapshots)
  "驗證 CHANGE 的文件並以 SNAPSHOTS 內的檔名交付。"
  (let* ((file (traceforge-edit-change-file change))
         (snapshot (traceforge-edit-response--match file snapshots))
         (buffer (traceforge-edit-snapshot-buffer snapshot)))
    (unless (buffer-live-p buffer) (user-error "%s 文件已關閉" file))
    (with-current-buffer buffer
      (traceforge-edit-response--verify change snapshot)
      (make-traceforge-batch-document
       :buffer buffer :file (traceforge-edit-snapshot-file snapshot)
       :tick (traceforge-edit-snapshot-tick snapshot)
       :edits (traceforge-edit-response--edits change)))))

(defun traceforge-edit-response--locator ()
  "回傳在目前全文內依序定位的函式。從上一次的行號移動，不重掃整份文件。"
  (goto-char (point-min))
  ;; Emacs 只按 LF 計行。若全文另有單獨的 CR，服務行號可能指向別行。
  (when (save-excursion (re-search-forward "\r\\(?:[^\n]\\|\\'\\)" nil t))
    (user-error "%s 含單獨的 CR，無法準確定位修改" buffer-file-name))
  (let ((line 0))
    (lambda (position)
      (unless (and (zerop (forward-line (- (car position) line))) (bolp))
        (user-error "%s 修改超出文件行數" buffer-file-name))
      (setq line (car position))
      (funcall eglot-move-to-linepos-function (cdr position))
      ;; Eglot 會把字元中間的位置向右移，也會在行尾停下。
      (unless (= (cdr position) (funcall eglot-current-linepos-function))
        (user-error "%s 修改欄位超出行尾或落在字元中間" buffer-file-name))
      (when (eq (char-before) ?\r)
        (user-error "%s 修改欄位落在 CR 和 LF 之間" buffer-file-name))
      (point))))

(defun traceforge-edit-response--edits (change)
  "在目前分頁換算 CHANGE 的全文位置，取出原文並保留輸入次序。"
  (save-excursion
    (save-restriction
      (widen)
      (let* ((inhibit-field-text-motion t)
             (locate (traceforge-edit-response--locator)))
        (cl-loop for range in (traceforge-edit-change-locations change)
                 for text in (traceforge-edit-change-texts change)
                 for start = (funcall locate (traceforge-location-start range))
                 for end = (funcall locate (traceforge-location-end range))
                 collect (list start end (buffer-substring-no-properties start end) text))))))

(defun traceforge-edit-response-documents (changes snapshots)
  "依 SNAPSHOTS 將 CHANGES 換算成整批編輯的文件清單。"
  (mapcar (lambda (change) (traceforge-edit-response--document change snapshots)) changes))

(defun traceforge-edit-response--name-range (raw)
  "從 RAW 取出改名範圍，提示名稱不參與定位。"
  (unless raw (user-error "此處無法重新命名"))
  (unless (plistp raw) (user-error "改名範圍格式錯誤"))
  (if (not (plist-member raw :range)) raw
    (traceforge-edit-response--object raw '(:range :placeholder))
    (unless (stringp (plist-get raw :placeholder)) (user-error "缺少有效的提示名稱"))
    (plist-get raw :range)))

(defun traceforge-edit-response--name-location (range coding)
  "檢查目前文件的 RANGE 與 CODING，沿用位置解析規則。"
  (traceforge-edit-response--range-fields range)
  (unless (and buffer-file-name (functionp coding) (eq coding eglot-move-to-linepos-function))
    (user-error "改名來源或欄位編碼不符"))
  ;; 只須核對目前文件的行欄，不解析磁碟上的連結。
  (let* ((uri (eglot-path-to-uri buffer-file-name :truenamep t))
         (item (car (traceforge-edit-response--ranges uri (list (list :range range)) coding))))
    (unless (= (car (traceforge-location-start item)) (car (traceforge-location-end item)))
      (user-error "改名範圍不可跨行"))
    item))

(defun traceforge-edit-response-name (raw coding)
  "核對目前分頁的改名回覆 RAW 和欄位編碼 CODING，回傳全文起訖位置。"
  (let* ((range (traceforge-edit-response--name-range raw))
         (item (traceforge-edit-response--name-location range coding))
         (origin (point)))
    (save-excursion
      (save-restriction
        (widen)
        (let* ((inhibit-field-text-motion t)
               (locate (traceforge-edit-response--locator))
               (start (funcall locate (traceforge-location-start item)))
               (end (funcall locate (traceforge-location-end item))))
          (unless (and (< start end) (<= start origin end))
            (user-error "改名範圍為空或不在游標處"))
          (cons start end))))))

(provide 'traceforge-edit-response)
;;; traceforge-edit-response.el ends here
