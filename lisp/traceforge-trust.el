;;; traceforge-trust.el --- 專案信任選擇 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)

(defvar traceforge-trust-changed-hook nil "信任記錄保存及解鎖後執行的無參數函式。")

(defun traceforge-trust--normalize (path)
  "將合法的 PATH 化為帶尾端斜線的目錄鍵，不存取目標。"
  (unless (stringp path) (user-error "路徑必須是字串"))
  (let* ((name (subst-char-in-string ?\\ ?/ (substring-no-properties path)))
         (case-fold-search nil)
         (unc (string-prefix-p "//" name))
         (dir (if (string-suffix-p "/" name) name (concat name "/"))))
    (when (or (string-prefix-p "//?/" name) (string-prefix-p "//./" name))
      (user-error "不接受裝置路徑 %s" name))
    (unless (if unc (string-match-p "\\`//[^/]+/[^/]+/" dir)
              (string-match-p "\\`[a-zA-Z]:/" name))
      (user-error "路徑必須是完整的磁碟或網路共用路徑 %s" name))
    (when (or (string-match-p "//" dir (if unc 1 0))
              (string-match-p "[\0-\37\177<>:\"|?*]" dir (if unc 2 3))
              (string-match-p "[. ]/" dir))
      (user-error "無效的路徑區段 %s" name))
    dir))

(defun traceforge-trust-directory (path)
  "回傳 PATH 的本機目錄鍵，拒絕網路共用，不檢查目標是否存在。"
  (let ((dir (traceforge-trust--normalize path)))
    (when (string-prefix-p "//" dir) (user-error "網路共用僅能安全預覽"))
    dir))

(defun traceforge-trust--home (name)
  "讀取 NAME，略過未設定或非本機磁碟絕對路徑的家目錄。"
  (condition-case nil
      (let ((dir (traceforge-trust--normalize (getenv name))))
        (unless (string-prefix-p "//" dir) dir))
    (user-error nil)))

(defun traceforge-trust--allowed-p (dir)
  "若標準化的 DIR 不含家目錄且不是磁碟根或網路共用，回傳非空值。"
  (and (> (length dir) 3) (not (string-prefix-p "//" dir))
       (not (seq-some (lambda (home) (and home (string-prefix-p dir home t)))
                      (mapcar #'traceforge-trust--home '("HOME" "USERPROFILE"))))))

(defun traceforge-trust-allowed-p (directory)
  "回傳 DIRECTORY 能否記錄為信任。此結果不授權執行程式。"
  (traceforge-trust--allowed-p (traceforge-trust--normalize directory)))

(defun traceforge-trust-parent (directory)
  "回傳 DIRECTORY 可供選擇的上層目錄，無適用目錄時回傳 nil。"
  (let* ((dir (traceforge-trust--normalize directory))
         (parent (replace-regexp-in-string "[^/]+/\\'" "" dir)))
    (when (traceforge-trust--allowed-p parent) parent)))

(defun traceforge-trust--path ()
  "回傳本使用者的選擇記錄檔完整路徑。"
  (expand-file-name "trust.json" user-emacs-directory))

(defun traceforge-trust--record (row)
  "檢查磁碟上的 ROW，轉為目錄與選擇的配對。"
  (unless (and (vectorp row) (= 2 (length row)))
    (user-error "記錄須有目錄和選擇"))
  (cons (aref row 0)
        (pcase (aref row 1)
          ("trusted" 'trusted)
          ("preview" 'preview)
          (_ (user-error "無效的開啟選擇")))))

(defun traceforge-trust--validate (items editing)
  "驗證並正規化 ITEMS。EDITING 非空時允許刪除並限制信任範圍。"
  (unless (proper-list-p items) (user-error "須提供目錄與選擇的清單"))
  (let ((choices (if editing '(nil trusted preview) '(trusted preview))) checked)
    (dolist (item items (nreverse checked))
      (unless (and (consp item) (memq (cdr item) choices))
        (user-error "無效的目錄與選擇"))
      (let ((dir (traceforge-trust-directory (car item))))
        (when (assoc dir checked #'string-equal-ignore-case)
          (user-error "目錄重複 %s" dir))
        (when (and editing (eq (cdr item) 'trusted) (not (traceforge-trust--allowed-p dir)))
          (user-error "不可將這個範圍設為信任 %s" dir))
        (push (cons dir (cdr item)) checked)))))

(defun traceforge-trust--load (path)
  "讀取 PATH 的 UTF-8 版本與記錄，缺檔時回傳 nil。"
  (when (file-exists-p path)
    (unless (file-regular-p path) (user-error "需要一般檔案"))
    (let ((data (with-temp-buffer
                  (set-buffer-multibyte nil)
                  (insert-file-contents-literally path)
                  (json-parse-string (buffer-string)))))
      (unless (and (vectorp data) (= 2 (length data))
                   (eql 1 (aref data 0)) (vectorp (aref data 1)))
        (user-error "不支援的版本或格式"))
      (traceforge-trust--validate (mapcar #'traceforge-trust--record (aref data 1)) nil))))

(defun traceforge-trust-locations ()
  "回傳目前明確記錄的目錄及選擇，讀取失敗時報錯。"
  (let ((path (traceforge-trust--path)))
    (condition-case failure
        (traceforge-trust--load path)
      (error (user-error "無法讀取 %s。%s。請修復或移走檔案後再變更"
                         path (error-message-string failure))))))

(defun traceforge-trust--match (dir locations)
  "在 LOCATIONS 中找出涵蓋 DIR 的最近有效選擇。"
  (let (best)
    (pcase-dolist (`(,root . ,choice) locations)
      (when (and (> (length root) (length (cdr best)))
                 (string-prefix-p root dir t)
                 (or (eq choice 'preview) (traceforge-trust--allowed-p root)))
        (setq best (cons choice root))))
    best))

(defun traceforge-trust-match (path locations)
  "驗證 LOCATIONS 並查詢 PATH 最近的有效選擇，不讀取記錄檔。"
  (let ((records (traceforge-trust--validate locations nil))
        (dir (traceforge-trust--normalize path)))
    (if (string-prefix-p "//" dir) '(preview)
      (traceforge-trust--match dir records))))

(defun traceforge-trust-choice (path)
  "查詢 PATH 最近的開啟選擇與來源目錄。此選擇不能單獨授權執行程式。"
  (let ((dir (traceforge-trust--normalize path)))
    (if (string-prefix-p "//" dir) '(preview)
      (condition-case failure
          (traceforge-trust--match dir (traceforge-trust-locations))
        (user-error
         (message "%s" (error-message-string failure))
         '(preview))))))

(defun traceforge-trust--merge (current changes)
  "將 CHANGES 合入剛讀取的 CURRENT。內容相同的記錄保留原順序與大小寫。"
  (pcase-dolist (`(,dir . ,state) changes)
    (let ((existing (assoc dir current #'string-equal-ignore-case)))
      (cond ((eq (cdr existing) state))
            ((not state) (setq current (delq existing current)))
            (existing (setcdr existing state))
            (t (push (cons dir state) current)))))
  current)

(defun traceforge-trust--save (path records)
  "在 PATH 同目錄寫完 RECORDS，成功後才取代舊檔。"
  (let* ((existed (file-exists-p path))
         (rows (mapcar (lambda (item) (vector (car item) (symbol-name (cdr item)))) records))
         (raw (json-serialize (vector 1 (vconcat rows))))
         (coding-system-for-write 'no-conversion)
         (write-region-inhibit-fsync nil)
         temp keep)
    (when (and existed (not (file-writable-p path)))
      (user-error "檔案為唯讀 %s" path))
    (setq temp (make-temp-file (concat path ".") nil ".tmp"))
    (unwind-protect
        (progn
          (write-region raw nil temp nil 'silent)
          (condition-case failure
              (rename-file temp path t)
            (error
             (setq keep (and existed (not (file-exists-p path))))
             (unless keep (signal (car failure) (cdr failure)))
             (user-error "%s。原檔已消失，%s 含尚未套用的變更，請核對後再復原"
                         (error-message-string failure) temp)))
          (setq temp nil)
          t)
      (when (and temp (not keep) (file-exists-p temp)) (delete-file temp)))))

(defun traceforge-trust--commit (merge)
  "以 MERGE 合併鎖內重讀的記錄，僅在內容變動時保存。"
  (let* ((before (traceforge-trust-locations))
         (after (funcall merge (copy-tree before))))
    (unless (equal before after)
      (traceforge-trust--save (traceforge-trust--path) after))))

(defvar traceforge-trust--saving nil "本次呼叫是否已持鎖進入保存區段。")

(defun traceforge-trust--try-lock (guard)
  "嘗試取得 GUARD。只有另一工作階段先取得鎖時回傳 nil。"
  (catch 'busy
    (when (stringp (file-locked-p guard)) (throw 'busy nil))
    (cl-letf (((symbol-function 'ask-user-about-lock) (lambda (&rest _) (throw 'busy nil))))
      (lock-file guard))
    (unless (eq t (file-locked-p guard)) (user-error "無法確認持有鎖 %s" guard))
    t))

(defun traceforge-trust--acquire (guard)
  "等待其他工作階段釋放 GUARD，最多一秒。"
  (let ((deadline (+ (float-time) 1)))
    (while (not (traceforge-trust--try-lock guard))
      (let ((left (- deadline (float-time))))
        (when (<= left 0) (user-error "其他工作階段仍在保存 %s" guard))
        (sleep-for (min left 0.025))))))

(defun traceforge-trust--release (guard)
  "釋放 GUARD。失敗時提示，不改變已完成的保存結果。"
  (condition-case failure
      (unlock-file guard)
    ((error quit) (message "無法解除鎖 %s。%s" guard (error-message-string failure)))))

(defun traceforge-trust--notify (fn)
  "執行 FN，單一通知失敗不妨礙後續通知。"
  (condition-case failure
      (funcall fn)
    ((error quit) (message "信任變更通知失敗。%s" (error-message-string failure))))
  nil)

(defun traceforge-trust--apply (merge)
  "持鎖以 MERGE 合併記錄，完成解鎖與通知後才處理中止要求。"
  (let ((guard (expand-file-name "trust.guard" user-emacs-directory))
        (create-lockfiles t) (lock-file-name-transforms nil) (inhibit-quit t))
    (when traceforge-trust--saving (user-error "此工作階段正在保存 %s" guard))
    (traceforge-trust--acquire guard)
    (when (let ((traceforge-trust--saving t))
            (unwind-protect (traceforge-trust--commit merge) (traceforge-trust--release guard)))
      (run-hook-wrapped 'traceforge-trust-changed-hook #'traceforge-trust--notify)
      t)))

(defun traceforge-trust--write (merge)
  "使用 MERGE 保存，錯誤時一併提示記錄檔位置。"
  (condition-case failure
      (traceforge-trust--apply merge)
    (error (user-error "無法變更 %s。%s" (traceforge-trust--path) (error-message-string failure)))))

(defun traceforge-trust-update (changes)
  "一次保存 CHANGES 指定的目錄與選擇，nil 表示移除該目錄的記錄。"
  (let ((items (traceforge-trust--validate changes t)))
    (traceforge-trust--write (lambda (current) (traceforge-trust--merge current items)))))

(defun traceforge-trust--reconcile (current before changes)
  "在 CURRENT 副本核對 BEFORE，僅將實際變更的 CHANGES 依序放到最前。"
  (let (front conflicts)
    (pcase-dolist (`(,dir . ,target) changes)
      (let* ((record (assoc dir current #'string-equal-ignore-case))
             (state (cdr record)))
        (cond ((eq state target))
              ((not (eq state (cdr (assoc dir before #'string-equal-ignore-case))))
               (push dir conflicts))
              ((not target) (setq current (delq record current)))
              (t
               (setq current (delq record current))
               (push (cons (or (car record) dir) target) front)))))
    (when conflicts
      (user-error "下列目錄的選擇已變更，請重新讀取。%s" (string-join (nreverse conflicts) "、")))
    (nconc (nreverse front) current)))

(defun traceforge-trust-replace (before changes)
  "以 BEFORE 快照核對 CHANGES 涉及的明確記錄，衝突時拒絕整批。"
  (let ((snapshot (traceforge-trust--validate before nil))
        (items (traceforge-trust--validate changes t)))
    (traceforge-trust--write
     (lambda (current) (traceforge-trust--reconcile current snapshot items)))))

(provide 'traceforge-trust)
;;; traceforge-trust.el ends here
