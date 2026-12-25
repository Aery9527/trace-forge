;;; traceforge-edit-batch.el --- 整批編輯與跨檔復原 -*- lexical-binding: t; -*-
(require 'cl-lib)

(cl-defstruct traceforge-batch-document
  "同一份本機文件的修改要求。"
  buffer  ; 已開啟的文件緩衝區。
  file    ; 取得建議前的完整檔名。
  tick    ; 同時取得的文字修改序號。
  edits)  ; 有序的 (起點 終點 原文 新文字) 清單，以全文字元位置表示。

(defun traceforge-edit-batch--writable (buffer file)
  "檢查 BUFFER 是否仍可在原路徑 FILE 進行可復原的修改。"
  (unless (buffer-live-p buffer)
    (user-error "%s 已關閉，本批無法再復原" file))
  (with-current-buffer buffer
    (cond
     ((not (equal file buffer-file-name)) (user-error "%s 已改名，請重新核對文件" file))
     ((or (buffer-base-buffer) (not (stringp file)) (not (file-name-absolute-p file))
          (file-remote-p file) (string-match-p (rx bos (any "/\\") (any "/\\")) file))
      (user-error "需使用本機文件 %s" file))
     ((not (listp buffer-undo-list)) (user-error "%s 未啟用復原，本批無法再復原" file))
     ((or (not (file-regular-p file)) (not (verify-visited-file-modtime buffer)))
      (user-error "%s 磁碟檔案已變動，請先核對" file))
     ((or buffer-read-only (not (file-writable-p file)))
      (user-error "%s 是唯讀檔，請先解除唯讀" file)))))

(defun traceforge-edit-batch--check (doc seen)
  "驗證 DOC，並在 SEEN 記下檔名以拒絕同批重複的文件。"
  (unless (traceforge-batch-document-p doc) (user-error "修改要求無效"))
  (let ((buf (traceforge-batch-document-buffer doc))
        (file (traceforge-batch-document-file doc))
        (tick (traceforge-batch-document-tick doc)))
    (traceforge-edit-batch--writable buf file)
    (unless (and (natnump tick) (= tick (buffer-chars-modified-tick buf)))
      (user-error "%s 內容已變，請重新取得修改" file))
    (let ((key (downcase (expand-file-name file))))
      (when (gethash key seen) (user-error "%s 重複出現" file))
      (puthash key t seen))))

(defun traceforge-edit-batch--range (edit)
  "核對全文中的 EDIT 座標與預期文字。"
  (pcase edit
    (`(,beg ,end ,old ,new)
     (unless (and (integerp beg) (integerp end) (<= (point-min) beg end (point-max))
                  (stringp old) (stringp new)
                  (equal old (buffer-substring-no-properties beg end)))
       (user-error "%s 範圍或原文不符" buffer-file-name)))
    (_ (user-error "%s 修改格式錯誤" buffer-file-name))))

(defun traceforge-edit-batch--edits (edits)
  "驗證 EDITS，按位置由後向前回傳實際修改。同處的插入保留輸入次序。"
  (unless (proper-list-p edits) (user-error "%s 修改清單無效" buffer-file-name))
  (mapc #'traceforge-edit-batch--range edits)
  (let ((limit (point-min)) result)
    (dolist (edit (seq-sort-by (lambda (item) (vector (car item) (cadr item)))
                               #'value< edits))
      (when (< (car edit) limit) (user-error "%s 修改範圍重疊" buffer-file-name))
      (setq limit (cadr edit))
      (unless (equal (nth 2 edit) (nth 3 edit)) (push edit result)))
    result))

(defun traceforge-edit-batch--plan (documents)
  "驗證 DOCUMENTS，只為實際有變更的緩衝區保留修改。"
  (let ((seen (make-hash-table :test 'equal)) plan)
    (dolist (doc documents (nreverse plan))
      (traceforge-edit-batch--check doc seen)
      (with-current-buffer (traceforge-batch-document-buffer doc)
        (save-restriction
          (widen)
          (when-let* ((edits (traceforge-edit-batch--edits (traceforge-batch-document-edits doc))))
            (push (cons (current-buffer) edits) plan)))))))

(defconst traceforge-edit-batch--combine-limit 32 "單份文件開始合併變更通知的實際修改筆數。")

(defun traceforge-edit-batch--replace (edits)
  "從後往前寫入 EDITS，讓原文終點的標記跟著後文移動。"
  (pcase-dolist (`(,beg ,end ,_ ,text) edits)
    (goto-char end)
    (insert-before-markers (substring-no-properties text))
    (delete-region beg end)))

(defun traceforge-edit-batch--write (part)
  "在 PART 的緩衝區套用修改。大量修改只通知一次，並由 Emacs 合併復原紀錄。"
  (with-current-buffer (car part)
    (save-excursion
      (save-restriction
        (widen)
        (undo-boundary)
        (let ((edits (cdr part)))
          (if (length< edits traceforge-edit-batch--combine-limit)
              (traceforge-edit-batch--replace edits)
            (combine-change-calls (caar (last edits)) (cadar edits)
              (traceforge-edit-batch--replace edits))))
        (undo-boundary)))))

(defvar traceforge-edit-batch--busy nil "正在修改文件或使用復原紀錄時為非空值。")

(defun traceforge-edit-batch--hooks (name report)
  "依 NAME 的區域與全域順序包裝掛鉤，將個別錯誤交給 REPORT。"
  (let (hooks)
    (run-hook-wrapped
     name (lambda (fn)
            ;; 合併修改會按函式名稱辨識語法快取掛鉤。
            (push (if (eq fn #'syntax-ppss-flush-cache) fn
                    (lambda (&rest args)
                      (condition-case err (apply fn args)
                        ((error quit) (funcall report err)))))
                  hooks)
            nil))
    (nreverse hooks)))

(defun traceforge-edit-batch-notify (action)
  "在目前文件執行 ACTION，逐一通知變更掛鉤並回傳第一個掛鉤錯誤或 nil。
ACTION 本身出錯時立即拋出。只供單檔重播與失敗還原使用。"
  (let* ((buffer (current-buffer))
         (local-before (local-variable-p 'before-change-functions))
         (local-after (local-variable-p 'after-change-functions))
         failure
         (report (lambda (err) (unless failure (setq failure err))))
         (before (traceforge-edit-batch--hooks 'before-change-functions report))
         (after (traceforge-edit-batch--hooks 'after-change-functions report)))
    (unwind-protect
        (progn
          (make-local-variable 'before-change-functions)
          (make-local-variable 'after-change-functions)
          (let ((before-change-functions before) (after-change-functions after))
            (save-current-buffer (funcall action))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (unless local-before (kill-local-variable 'before-change-functions))
          (unless local-after (kill-local-variable 'after-change-functions)))))
    failure))

(defun traceforge-edit-batch--windows (buffers)
  "記下 BUFFERS 的可見位置。成功時依標記移動，失敗時使用原始座標。"
  (cl-loop for buf in buffers append
           (with-current-buffer buf
             (cl-loop for win in (get-buffer-window-list buf nil t)
                      collect (list win (copy-marker (window-point win))
                                    (copy-marker (window-start win))
                                    (window-point win) (window-start win))))))

(defun traceforge-edit-batch--restore (positions done)
  "按 DONE 決定是否跟隨變動還原 POSITIONS，無論成敗都釋放標記。"
  (unwind-protect
      (pcase-dolist (`(,win ,cursor ,start ,old-point ,old-start) positions)
        (when (and (window-live-p win) (eq (window-buffer win) (marker-buffer cursor)))
          (set-window-point win (if done cursor old-point))
          (set-window-start win (if done start old-start) t)))
    (dolist (entry positions)
      (set-marker (nth 1 entry) nil)
      (set-marker (nth 2 entry) nil))))

(defun traceforge-edit-batch--snapshot (buf)
  "記下 BUF 的游標、選區和變更掛鉤，供失敗還原使用。"
  (with-current-buffer buf
    (list (point) (mark t) mark-active
          (mapcar (lambda (name)
                    (list name (default-value name) (local-variable-p name) (symbol-value name)))
                  '(before-change-functions after-change-functions)))))

(defun traceforge-edit-batch--recover (hooks)
  "只恢復 HOOKS 中因變更通知報錯而被清空的值。"
  (pcase-dolist (`(,name ,global ,local ,value) hooks)
    (when (and global (not (default-value name))) (set-default name global))
    (when (and value (not (symbol-value name)))
      (if local (set (make-local-variable name) value) (kill-local-variable name)))))

(defun traceforge-edit-batch--cancel (entry saved)
  "以 SAVED 還原單份文件的變更群組 ENTRY、游標與選區。"
  (with-current-buffer (car entry)
    (pcase-let ((`(,cursor ,anchor ,active ,hooks) saved))
      (traceforge-edit-batch--recover hooks)
      (traceforge-edit-batch-notify (lambda () (cancel-change-group (list entry))))
      (goto-char cursor)
      (set-marker (mark-marker) anchor)
      (setq mark-active active))))

(defun traceforge-edit-batch--rollback (handle saved)
  "逐一取消 HANDLE 中的變更並還原 SAVED。保留觸發還原的原始錯誤。"
  (cl-mapc (lambda (entry state)
             (condition-case nil (traceforge-edit-batch--cancel entry state)
               ((error quit) nil)))
           handle saved))

(defun traceforge-edit-batch--atomic (buffers action &optional finish)
  "將 ACTION 對 BUFFERS 的修改放入同一個 Emacs 變更群組。
FINISH 若非 nil，接受變更時以 ACTION 的結果完成歷史更新。"
  (when traceforge-edit-batch--busy (user-error "整批編輯進行中，請稍候"))
  (let ((traceforge-edit-batch--busy t)
        (undo-limit most-positive-fixnum)
        (undo-strong-limit most-positive-fixnum)
        (undo-outer-limit nil)
        (saved (mapcar #'traceforge-edit-batch--snapshot buffers))
        (positions (traceforge-edit-batch--windows buffers))
        (handle (cl-mapcan #'prepare-change-group buffers))
        result done)
    (unwind-protect
        (progn
          (activate-change-group handle)
          (setq result (funcall action) done t))
      (let ((inhibit-quit t))
        (unwind-protect
            (if done
                (progn (accept-change-group handle) (when finish (funcall finish result)))
              (traceforge-edit-batch--rollback handle saved))
          (traceforge-edit-batch--restore positions done))))))

(defvar traceforge-edit-batch--history (make-hash-table :test 'eq :weakness 'key)
  "以 Emacs 原生復原紀錄為鍵，在紀錄仍存在時辨識同批文件。")

(defvar traceforge-edit-batch--buffers (make-hash-table :test 'eq :weakness 'key-or-value)
  "以同批的文件狀態辨認原緩衝區，不保留已關閉的緩衝區。")

(defun traceforge-edit-batch--head (history)
  "略過 HISTORY 開頭的分界，回傳第一筆紀錄，沒有時回傳 nil。"
  (while (and (consp history) (null (car history))) (setq history (cdr history)))
  (and (consp history) history))

(defun traceforge-edit-batch--next (direction)
  "辨認目前緩衝區在 DIRECTION 將處理的原生紀錄。"
  (let ((head (traceforge-edit-batch--head buffer-undo-list)))
    (if (eq direction 'redo)
        (and (gethash head undo-equiv-table) head)
      (while (gethash head undo-equiv-table)
        (setq head (traceforge-edit-batch--head (gethash head undo-equiv-table))))
      head)))

(defvar-local traceforge-edit-batch--generation nil "目前文件自上次重新載入以來的識別子。")

(defun traceforge-edit-batch--reloaded ()
  "使舊內容上的批次失效，包含保留主模式的重載。"
  (setq traceforge-edit-batch--generation nil))

(defun traceforge-edit-batch--state (buffer)
  "為 BUFFER 保留路徑與當前內容摘要，不複製整份文件。"
  (with-current-buffer buffer
    (unless traceforge-edit-batch--generation
      (setq traceforge-edit-batch--generation (make-symbol "version"))
      (add-hook 'after-revert-hook #'traceforge-edit-batch--reloaded nil t))
    (let ((state (list buffer-file-name (buffer-hash) traceforge-edit-batch--generation)))
      (puthash state buffer traceforge-edit-batch--buffers)
      state)))

(defun traceforge-edit-batch--record (batch)
  "將 BATCH 所有文件最新的原生紀錄關聯為同一批。"
  (dolist (state batch)
    (with-current-buffer (gethash state traceforge-edit-batch--buffers)
      (puthash (traceforge-edit-batch--head buffer-undo-list)
               batch traceforge-edit-batch--history))))

(defun traceforge-edit-batch--change (buffers action)
  "執行 ACTION 並取得 BUFFERS 修改後的摘要，任一中斷皆能整批退回。"
  (traceforge-edit-batch--atomic
   buffers
   (lambda ()
     (funcall action)
     (when (cdr buffers) (mapcar #'traceforge-edit-batch--state buffers)))
   #'traceforge-edit-batch--record))

(defun traceforge-edit-batch--member (state batch direction)
  "檢查 STATE 所指的文件可否與 BATCH 一起往 DIRECTION 操作。"
  (let ((buf (gethash state traceforge-edit-batch--buffers))
        (file (car state)))
    (traceforge-edit-batch--writable buf file)
    (with-current-buffer buf
      (let ((next (traceforge-edit-batch--next direction)))
        (cond
         ((or (null next) (not (eq traceforge-edit-batch--generation (nth 2 state))))
          (user-error "%s 已重載或紀錄遺失，本批無法再復原或重做" file))
         ((not (eq batch (gethash next traceforge-edit-batch--history)))
          (user-error "請先復原 %s 的後續修改" file))
         ((not (equal (cadr state) (buffer-hash)))
          (user-error "%s 內容不同，請先核對" file)))))
    buf))

(defun traceforge-edit-batch-preview (document)
  "核對 DOCUMENT，在副本套用修改並回傳不含屬性的全文。"
  (let* ((plan (traceforge-edit-batch--plan (list document)))
         (text (with-current-buffer (traceforge-batch-document-buffer document)
                 (save-restriction
                   (widen)
                   (buffer-substring-no-properties (point-min) (point-max))))))
    (if (null plan) text
      (with-temp-buffer
        (let ((inhibit-modification-hooks t))
          (insert text)
          (traceforge-edit-batch--replace (cdar plan))
          (buffer-substring-no-properties (point-min) (point-max)))))))

(defun traceforge-edit-batch-apply (documents)
  "整批套用 DOCUMENTS，回傳 (修改文件數 . 修改範圍數)。
每份文件為已核准的 `traceforge-batch-document'。"
  (unless (proper-list-p documents) (user-error "文件清單無效"))
  (let ((plan (traceforge-edit-batch--plan documents)))
    (traceforge-edit-batch--change (mapcar #'car plan)
                                   (lambda () (mapc #'traceforge-edit-batch--write plan)))
    (cons (length plan) (cl-loop for part in plan sum (length (cdr part))))))

(defun traceforge-edit-batch--undo (buffer)
  "在 BUFFER 復原一次，不沿用其他文件的連續復原狀態。"
  (with-current-buffer buffer
    (save-excursion
      (save-restriction
        (widen)
        (let ((last-command nil) (this-command nil) (pending-undo-list nil)
              (mark-active nil) (undo-in-region nil))
          (undo-boundary)
          (undo-only 1)
          (undo-boundary))))))

(defun traceforge-edit-batch--redo (buffer)
  "重做 BUFFER 的最新紀錄，將應留下的歷史交給整批操作完成後更新。"
  (with-current-buffer buffer
    (save-excursion
      (save-restriction
        (widen)
        (let ((undo-in-progress t))
          (cons buffer (primitive-undo 1 (traceforge-edit-batch--next 'redo))))))))

(defun traceforge-edit-batch--finish-redo (tails)
  "接受重做後，依 TAILS 一起更新所有文件的原生歷史。"
  (pcase-dolist (`(,buf . ,history) tails)
    (with-current-buffer buf
      (setq buffer-undo-list history)
      (undo-boundary))))

(defun traceforge-edit-batch--redo-all (buffers)
  "以原生重做規則處理 BUFFERS，全部成功前保留變更群組需要的紀錄。"
  (traceforge-edit-batch--atomic
   buffers (lambda () (mapcar #'traceforge-edit-batch--redo buffers))
   #'traceforge-edit-batch--finish-redo))

(defun traceforge-edit-batch-replay (direction)
  "在目前文件以 DIRECTION 指定 undo 或 redo。只在已處理跨檔操作時回傳 t。"
  (unless (memq direction '(undo redo)) (user-error "不支援的復原方向"))
  (when-let* ((next (traceforge-edit-batch--next direction))
              (batch (gethash next traceforge-edit-batch--history)))
    (let ((buffers (mapcar (lambda (state) (traceforge-edit-batch--member state batch direction))
                           batch)))
      (if (eq direction 'redo)
          (traceforge-edit-batch--redo-all buffers)
        (traceforge-edit-batch--change buffers (lambda () (mapc #'traceforge-edit-batch--undo buffers))))
      t)))

(provide 'traceforge-edit-batch)
;;; traceforge-edit-batch.el ends here
