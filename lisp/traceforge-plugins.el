;;; traceforge-plugins.el --- 本機擴充套件 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'package)
(require 'json)

(defvar traceforge-plugins--saved nil "上次保存時已啟用的內容。")
(defvar traceforge-plugins--preferences nil "下次啟動的選擇和自訂欄位。")
(defvar traceforge-plugins--installed nil "本次已確認安裝的內容。")
(defvar traceforge-plugins--active nil "本次登記成功的擴充。")
(defvar traceforge-plugins--issues nil "載入時的個別診斷。")
(defvar traceforge-plugins--attempted nil "本次嘗試載入的套件與指紋。")
(defvar traceforge-plugins--started nil "本次工作階段是否已處理啟動。")

(defun traceforge-plugins--name (name)
  "驗證 NAME 可用在專用目錄，傳回小寫。"
  (let ((case-fold-search nil))
    (unless (and (stringp name) (string-match-p "\\`[a-zA-Z][a-zA-Z0-9_-]*\\'" name)
                 (not (string-match-p "\\`\\(?:con\\|prn\\|aux\\|nul\\|com[1-9]\\|lpt[1-9]\\)\\'"
                                      (downcase name))))
      (user-error "無效的套件名稱 %s" name)))
  (downcase name))

(defun traceforge-plugins--directory ()
  "取得本機外掛專用目錄。"
  (expand-file-name "plugins" user-emacs-directory))

(defun traceforge-plugins--file (name)
  "取得 NAME 在專用目錄內的完整路徑。"
  (expand-file-name (concat (traceforge-plugins--name name) ".el") (traceforge-plugins--directory)))

(defun traceforge-plugins--names ()
  "列出專用目錄中有效的外掛檔名。"
  (let ((dir (traceforge-plugins--directory)))
    (when (file-directory-p dir)
      (cl-loop for file in (directory-files dir nil "\\.el\\'")
               for name = (ignore-errors (traceforge-plugins--name (file-name-base file)))
               when name collect name))))

(defun traceforge-plugins--local-p (file)
  "檢查 FILE 的本機路徑格式，先排除 UNC 和遠端路徑。"
  (and (stringp file) (not (string-prefix-p "//" (subst-char-in-string ?\\ ?/ file)))
       (not (file-remote-p file)) (string-equal-ignore-case (or (file-name-extension file) "") "el")
       (file-regular-p file) (not (file-symlink-p file))))

(defun traceforge-plugins--check (desc text)
  "檢查 DESC 的內建相依版本及 TEXT 的 UTF-8 編碼。"
  (when (string-match-p "[\x3fff80-\x3fffff]" text)
    (user-error "請使用 UTF-8 儲存套件"))
  (let ((missing (cl-loop for (pkg version) in (package-desc-reqs desc)
                          unless (package-built-in-p pkg version)
                          collect (format "%s %s" pkg (package-version-join version)))))
    (when missing (user-error "缺少內建相依項目 %s" (string-join missing "、")))))

(defun traceforge-plugins--read (file)
  "只讀一次 FILE，從同一份內容取得描述和指紋。"
  (unless (traceforge-plugins--local-p file) (user-error "需要本機單檔 .el 套件 %s" file))
  (condition-case failure
      (with-temp-buffer
        (set-buffer-multibyte nil)
        (insert-file-contents-literally file)
        (let* ((bytes (buffer-string))
               (text (decode-coding-string bytes 'utf-8))
               (desc (with-temp-buffer (insert text) (package-buffer-info)))
               (name (traceforge-plugins--name (symbol-name (package-desc-name desc)))))
          (traceforge-plugins--check desc text)
          (list :name name :version (package-version-join (package-desc-version desc))
                :summary (package-desc-summary desc) :text text :bytes bytes
                :digest (secure-hash 'sha256 bytes))))
    (error (user-error "外掛檔案 %s 無效。%s" file (error-message-string failure)))))

(defun traceforge-plugins--choice (name)
  "查詢 NAME 的啟用指紋和偏好，尚無記錄時提供空資料。"
  (or (assoc name traceforge-plugins--preferences) (list name "" nil)))

(defun traceforge-plugins--update (choice)
  "取代單一套件的偏好 CHOICE，省略已清空的資料。"
  (let ((name (car choice)))
    (setq traceforge-plugins--preferences
          (assoc-delete-all name traceforge-plugins--preferences))
    (unless (equal (cdr choice) '("" nil))
      (push choice traceforge-plugins--preferences))))

(defun traceforge-plugins--restart-p (name enabled active)
  "比較 NAME 的 ENABLED 選擇與 ACTIVE 執行資料，失敗且內容未改時只顯示原因。"
  (let* ((attempt (cdr (assoc name traceforge-plugins--attempted)))
         (changed (not (equal attempt (cadr (traceforge-plugins--choice name))))))
    (if active
        (or (not enabled) changed
            (cl-some (lambda (field)
                       (not (equal (traceforge-plugins-value name (car field))
                                   (traceforge-plugins-value name (car field) t))))
                     (plist-get active :fields)))
      (and enabled changed))))

(defconst traceforge-plugins--changed "外掛內容已變更，請重新確認信任"
  "磁碟內容與啟用記錄不符時顯示的原因。")

(defun traceforge-plugins--info (name)
  "整理 NAME 的安裝及執行狀態，損壞的檔案仍能移除。"
  (let* ((file (traceforge-plugins--file name))
         (installed (file-regular-p file))
         issue
         (item (condition-case failure
                   (traceforge-plugins--at name)
                 (error (setq issue (error-message-string failure)) nil)))
         (active (cdr (assoc name traceforge-plugins--active)))
         (digest (cadr (traceforge-plugins--choice name)))
         (requested (not (equal digest "")))
         (enabled (equal digest (plist-get item :digest))))
    (cond ((and item requested (not enabled)) (setq issue traceforge-plugins--changed))
          ((and item (equal (plist-get item :digest) (cdr (assoc name traceforge-plugins--attempted))))
           (setq issue (cdr (assoc name traceforge-plugins--issues)))))
    (list :name name :installed installed :requested requested :enabled enabled :active (and active t)
          :version (plist-get item :version) :summary (plist-get item :summary)
          :restart (traceforge-plugins--restart-p name enabled active)
          :fields (plist-get active :fields) :problem issue)))

(defun traceforge-plugins--write (item replace)
  "將信任時的 ITEM 以原始內容寫入，REPLACE 決定是否允許取代。"
  (let* ((name (plist-get item :name))
         (file (traceforge-plugins--file name))
         (digest (plist-get item :digest))
         (coding-system-for-write 'no-conversion))
    (make-directory (traceforge-plugins--directory) t)
    (let ((temp (make-temp-file (concat file ".") nil ".tmp")))
      (unwind-protect
          (progn
            (write-region (plist-get item :bytes) nil temp nil 'silent)
            (rename-file temp file replace))
        (when (file-exists-p temp) (delete-file temp))))
    (setf (alist-get name traceforge-plugins--installed nil nil #'equal) digest)
    (traceforge-plugins--update (list name digest (nth 2 (traceforge-plugins--choice name))))
    name))

(defun traceforge-plugins-install (file confirm)
  "檢查 FILE，經 CONFIRM 接受信任警告後安裝。"
  (let* ((item (traceforge-plugins--read file))
         (name (plist-get item :name))
         (target (traceforge-plugins--file name))
         (existing (file-exists-p target))
         (old (when existing (plist-get (traceforge-plugins--info name) :version)))
         (change (if existing (format "取代 %s 版本 %s。" name (or old "未知")) "")))
    (when (funcall confirm (format "%s信任 %s 的 %s %s？啟用後會以目前使用者權限執行 Lisp。"
                                   change file name (plist-get item :version)))
      (traceforge-plugins--write item existing))))

(defun traceforge-plugins-remove (name confirm)
  "經 CONFIRM 確認後移除 NAME 的安裝檔。"
  (setq name (traceforge-plugins--name name))
  (let ((file (traceforge-plugins--file name)))
    (unless (file-regular-p file) (user-error "找不到外掛檔案 %s" file))
    (when (funcall confirm (format "立即移除 %s 的檔案？保留偏好。重啟後停止執行。" name))
      (delete-file file)
      (setq traceforge-plugins--installed (assoc-delete-all name traceforge-plugins--installed))
      (traceforge-plugins--update (list name "" (nth 2 (traceforge-plugins--choice name))))
      t)))

(defun traceforge-plugins-list ()
  "列出安裝與使用狀態。"
  (let ((names (append (traceforge-plugins--names)
                       (mapcar #'car traceforge-plugins--active)
                       (cl-loop for (name digest) in traceforge-plugins--preferences
                                unless (equal digest "") collect name))))
    (mapcar #'traceforge-plugins--info (sort (delete-dups names) #'string-lessp))))

(defun traceforge-plugins--at (name)
  "取得 NAME 的已安裝檔案，確認套件名稱與檔名相符。"
  (let* ((file (traceforge-plugins--file name))
         (item (if (file-exists-p file)
                   (traceforge-plugins--read file)
                 (user-error "找不到外掛檔案 %s" file))))
    (unless (equal name (plist-get item :name)) (user-error "外掛名稱不符 %s" name))
    item))

(defun traceforge-plugins-enable (name enabled confirm)
  "調整 NAME 的 ENABLED 選擇，必要時交由 CONFIRM 詢問。"
  (setq name (traceforge-plugins--name name))
  (unless (booleanp enabled) (user-error "啟用選擇必須是布林值"))
  (let* ((item (when enabled (traceforge-plugins--at name)))
         (digest (or (plist-get item :digest) ""))
         (choice (traceforge-plugins--choice name)))
    (when (or (not enabled) (equal digest (cadr choice))
              (equal digest (cdr (assoc name traceforge-plugins--saved)))
              (equal digest (cdr (assoc name traceforge-plugins--installed)))
              (funcall confirm (format "信任 %s 版本 %s 並允許以目前使用者權限執行 Lisp？\n%s"
                                       name (plist-get item :version) (traceforge-plugins--file name))))
      (traceforge-plugins--update (list name digest (nth 2 choice)))
      t)))

(defun traceforge-plugins--unique (entries)
  "拒絕 ENTRIES 中重複的名稱。"
  (let ((names (mapcar #'car entries)))
    (unless (= (length names) (length (delete-dups names))) (user-error "擴充項目名稱重複"))))

(defun traceforge-plugins--copy (value)
  "複製 VALUE 的字串，布林值維持原值。"
  (if (stringp value) (substring-no-properties value) value))

(defun traceforge-plugins--pack (entry)
  "把 ENTRY 和欄位轉為獨立的設定向量。"
  (pcase-let ((`(,name ,digest ,fields) entry))
    (vector (copy-sequence name) (copy-sequence digest)
            (vconcat (cl-loop for (key . value) in fields
                              collect (vector (copy-sequence key) (traceforge-plugins--copy value)))))))

(defun traceforge-plugins--unpack-field (pair)
  "從偏好向量 PAIR 取得欄位，保留尚未登記的值。"
  (unless (and (vectorp pair) (= 2 (length pair))
               (stringp (aref pair 0)) (not (string-blank-p (aref pair 0)))
               (or (stringp (aref pair 1)) (memq (aref pair 1) '(t :false))))
    (user-error "外掛欄位格式不符"))
  (cons (copy-sequence (aref pair 0)) (traceforge-plugins--copy (aref pair 1))))

(defun traceforge-plugins--unpack (row)
  "檢查 ROW 並取得個別套件的偏好。"
  (unless (and (vectorp row) (= (length row) 3) (vectorp (aref row 2))
               (stringp (aref row 1))
               (or (equal (aref row 1) "") (string-match-p "\\`[0-9a-f]\\{64\\}\\'" (aref row 1))))
    (user-error "擴充套件偏好格式不符"))
  (let ((fields (mapcar #'traceforge-plugins--unpack-field (aref row 2))))
    (traceforge-plugins--unique fields)
    (list (traceforge-plugins--name (aref row 0)) (copy-sequence (aref row 1)) fields)))

(defun traceforge-plugins-snapshot ()
  "匯出獨立的偏好向量。"
  (vconcat (mapcar #'traceforge-plugins--pack traceforge-plugins--preferences)))

(defun traceforge-plugins-restore (state)
  "檢查整份 STATE 後更新偏好。"
  (unless (vectorp state) (user-error "擴充偏好應為陣列"))
  (let* ((choices (mapcar #'traceforge-plugins--unpack state))
         (saved (mapcar (lambda (entry) (cons (car entry) (cadr entry))) choices)))
    (traceforge-plugins--unique choices)
    (setq traceforge-plugins--preferences choices traceforge-plugins--saved saved)))

(defun traceforge-plugins-diagnostics ()
  "依本次載入順序取得診斷副本。"
  (cl-loop for (name . reason) in (reverse traceforge-plugins--issues)
           collect (cons (copy-sequence name) (copy-sequence reason))))

(defun traceforge-plugins--activate (choice)
  "檢查 CHOICE 的內容後才執行，個別失敗記錄於外掛清單。"
  (let ((name (car choice)))
    (condition-case failure
        (let ((item (traceforge-plugins--at name)))
          (unless (equal (cadr choice) (plist-get item :digest))
            (user-error "%s" traceforge-plugins--changed))
          (push (cons name (cadr choice)) traceforge-plugins--attempted)
          (save-window-excursion (traceforge-plugins--load item)))
      ((error quit) (push (cons name (error-message-string failure)) traceforge-plugins--issues)))))

(defun traceforge-plugins-start (&optional skip)
  "只在還原偏好後執行一次，SKIP 為真則略過外掛。"
  (unless traceforge-plugins--started
    (setq traceforge-plugins--started (if skip 'skipped t))
    (unless skip
      (dolist (choice (sort (copy-sequence traceforge-plugins--preferences) (lambda (a b) (string-lessp (car a) (car b)))))
        (unless (equal (cadr choice) "") (traceforge-plugins--activate choice))))))

(defvar traceforge-plugins--pending nil "目前執行的外掛登記內容，僅在載入期間有效。")

(defun traceforge-plugins--entries (kind)
  "合併各套件已登記的 KIND 入口。"
  (cl-loop for (_ . spec) in traceforge-plugins--active append (copy-tree (plist-get spec kind))))

(defun traceforge-plugins--evaluate (item)
  "執行 ITEM 已驗證的同一份內容，取得唯一的登記要求。"
  (let* ((traceforge-plugins--pending 'waiting)
         (load-file-name (traceforge-plugins--file (plist-get item :name))))
    (with-temp-buffer
      (insert (plist-get item :text))
      (eval-buffer nil nil load-file-name))
    (when (eq traceforge-plugins--pending 'waiting) (user-error "外掛沒有登記功能"))
    traceforge-plugins--pending))

(defun traceforge-plugins--text-p (value)
  "檢查 VALUE 是否為非空白名稱。"
  (and (stringp value) (not (string-blank-p value))))

(defun traceforge-plugins--valid-p (field value)
  "依 FIELD 宣告檢查 VALUE。"
  (pcase (cadr field)
    ('boolean (and (= (length field) 3) (memq value '(t :false))))
    ('string (and (= (length field) 3) (stringp value)))
    ('choice (and (cl-every #'stringp (nthcdr 3 field)) (member value (nthcdr 3 field))))))

(defun traceforge-plugins--links (kind spec)
  "驗證 SPEC 的 KIND 入口只引用同一套件的動作。"
  (let ((entries (plist-get spec kind)))
    (traceforge-plugins--unique (append entries (traceforge-plugins--entries kind)))
    (dolist (entry entries)
      (unless (and (traceforge-plugins--text-p (car entry))
                   (if (eq kind :tools)
                       (and (= (length entry) 3) (memq (cadr entry) '(left right)))
                     (= (length entry) 2))
                   (assoc (car (last entry)) (plist-get spec :actions)))
        (user-error "外掛入口或動作不符 %s" (car entry))))))

(defun traceforge-plugins--validate (spec)
  "檢查 SPEC 中所有項目及欄位定義。"
  (let (seen)
    (cl-loop for (kind rows) on spec by #'cddr do
             (unless (and (memq kind '(:menu :tools :actions :fields)) (not (memq kind seen))
                          (proper-list-p rows) (cl-every #'proper-list-p rows))
               (user-error "未支援或重複的擴充項目 %s" kind))
             (push kind seen)))
  (dolist (kind '(:menu :tools)) (traceforge-plugins--links kind spec))
  (traceforge-plugins--unique (plist-get spec :fields))
  (dolist (field (plist-get spec :fields))
    (unless (and (traceforge-plugins--text-p (car field))
                 (traceforge-plugins--valid-p field (nth 2 field)))
      (user-error "外掛欄位或預設值不符 %s" (car field)))))

(defun traceforge-plugins--effective (field values)
  "從 VALUES 讀出 FIELD 目前適用的值，無效時採預設值。"
  (let ((value (cdr (assoc (car field) values))))
    (if (traceforge-plugins--valid-p field value) value (nth 2 field))))

(defun traceforge-plugins--values (name fields)
  "載入 NAME 的 FIELDS，保留未識別欄位並提示失效的值。"
  (let* ((values (nth 2 (traceforge-plugins--choice name)))
         (invalid (cl-loop for (key . value) in values
                           for field = (assoc key fields)
                           when (and field (not (traceforge-plugins--valid-p field value)))
                           collect key)))
    (when invalid
      (push (cons name (format "以下欄位採預設值 %s" (string-join invalid "、")))
            traceforge-plugins--issues))
    (copy-tree values)))

(defun traceforge-plugins--load (item)
  "登記 ITEM 的動作，完成前出錯則只撤回本次新增的識別碼。"
  (let ((spec (traceforge-plugins--evaluate item))
        (name (plist-get item :name))
        added complete)
    (traceforge-plugins--validate spec)
    (unwind-protect
        (progn
          (dolist (entry (plist-get spec :actions))
            (apply #'traceforge-actions-register entry)
            (push (car entry) added))
          (let ((values (traceforge-plugins--values name (plist-get spec :fields))))
            (push (cons name (plist-put spec :values values)) traceforge-plugins--active))
          (setq complete t))
      (unless complete (mapc #'traceforge-actions-unregister added)))))

(defun traceforge-plugins-register (spec)
  "載入期間登記本套件的 SPEC。"
  (unless (eq traceforge-plugins--pending 'waiting)
    (user-error "每個外掛只能於載入時登記一次"))
  (unless (and (consp spec) (plistp spec)) (user-error "外掛需要登記項目"))
  (setq traceforge-plugins--pending spec))

(defun traceforge-plugins-menu ()
  "取得作用中的選單入口。"
  (traceforge-plugins--entries :menu))

(defun traceforge-plugins-tools ()
  "取得作用中的工具窗入口。"
  (traceforge-plugins--entries :tools))

(defun traceforge-plugins--field (name field)
  "取得作用中套件 NAME 的 FIELD 定義。"
  (or (assoc field (plist-get (cdr (assoc name traceforge-plugins--active)) :fields))
      (user-error "找不到外掛欄位 %s %s" name field)))

(defun traceforge-plugins-value (name field &optional draft)
  "讀取 NAME 的 FIELD 執行值，DRAFT 為真時讀取草稿。"
  (let* ((spec (cdr (assoc name traceforge-plugins--active)))
         (values (if draft (nth 2 (traceforge-plugins--choice name)) (plist-get spec :values))))
    (traceforge-plugins--copy (traceforge-plugins--effective (traceforge-plugins--field name field) values))))

(defun traceforge-plugins-set (name field value)
  "更新 NAME 的 FIELD 草稿為 VALUE。"
  (unless (traceforge-plugins--valid-p (traceforge-plugins--field name field) value)
    (user-error "不適用的欄位值 %s" field))
  (let* ((choice (traceforge-plugins--choice name))
         (values (copy-tree (nth 2 choice))))
    (setf (alist-get field values nil nil #'equal) (traceforge-plugins--copy value))
    (traceforge-plugins--update (list name (cadr choice) values))))

(provide 'traceforge-plugins)
