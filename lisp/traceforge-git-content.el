;;; traceforge-git-content.el --- 核對勾選與準備 Git 提交內容 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-git-query)
(require 'traceforge-git-marks)

(defun traceforge-git-content--message (text)
  "將 TEXT 轉成 Git 要讀取的 UTF-8 訊息，保留註解行和行尾空白。"
  (unless (and (stringp text)
               (not (string-match-p (rx (not (in "\1-\uD7FF\uE000-\U0010ffff"))) text))
               (or (multibyte-string-p text) (not (string-match-p "[\200-\377]" text))))
    (user-error "提交訊息含有 NUL 或無效字元"))
  (unless (string-match-p (rx (not (in "\t-\r \u0085\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000"))) text)
    (user-error "請輸入提交訊息"))
  (let* ((lf (replace-regexp-in-string "\r\n?" "\n" (substring-no-properties text) t t))
         (bytes (encode-coding-string (if (string-suffix-p "\n" lf) lf (concat lf "\n")) 'utf-8-unix)))
    (when (> (length bytes) 65536) (user-error "提交訊息超過 64 KiB"))
    bytes))

(defun traceforge-git-content--missing (before selected)
  "指出 BEFORE 中未能沿用到 SELECTED 的第一個路徑。"
  (let ((paths (make-hash-table :test #'equal)))
    (dolist (row selected) (puthash (traceforge-git-entry-path row) t paths))
    (dolist (row (traceforge-git-marks-selected before))
      (let ((path (traceforge-git-entry-path row)))
        (unless (gethash path paths)
          (user-error "勾選已失效，請重新確認 %s" path))))
    (user-error "勾選已失效，請重新確認變更清單")))

(defun traceforge-git-content--check-conflict (row)
  "拒絕仍有合併衝突的 ROW。"
  (when (member (traceforge-git-entry-xy row) '("DD" "AU" "UD" "UA" "DU" "AA" "UU"))
    (user-error "請先解決合併衝突 %s" (traceforge-git-entry-path row))))

(defun traceforge-git-content--refresh (before rows &optional stage)
  "從 ROWS 找出符合 BEFORE 的列，只在 STAGE 時允許未追蹤檔案。"
  (when (zerop (traceforge-git-marks-count before)) (user-error "請先勾選檔案"))
  (let (selected)
    (dolist (row rows)
      (traceforge-git-content--check-conflict row)
      (when (traceforge-git-marks-retained-p before row)
        (when (and (not stage) (equal "??" (traceforge-git-entry-xy row)))
          (user-error "請先加入版本控制 %s" (traceforge-git-entry-path row)))
        (push row selected)))
    ;; 相符筆數足夠仍可能重複，由後續完整路徑核對拒絕。
    (when (< (length selected) (traceforge-git-marks-count before))
      (traceforge-git-content--missing before selected))
    (nreverse selected)))

(defun traceforge-git-content--overlap (a b)
  "拒絕同名或互為上下層的 A、B 兩個路徑。"
  (user-error "路徑重疊，請先分開處理 %s 與 %s" a b))

(defun traceforge-git-content--paths (selected rows)
  "在完整 ROWS 檢查涉及 SELECTED 的重疊，依清單順序傳回路徑。"
  (let ((all (make-hash-table :test #'equal))
        (checked (make-hash-table :test #'equal))
        (items (make-hash-table :test #'eq)) paths)
    (dolist (row selected) (puthash row t items))
    (dolist (row rows)
      (let ((include (gethash row items)))
        (dolist (path (list (traceforge-git-entry-original row) (traceforge-git-entry-path row)))
          (when path
            (let* ((key (downcase (string-remove-suffix "/" path))) (other (gethash key all)))
              (when (and other (or include (gethash key checked)))
                (traceforge-git-content--overlap path other))
              (puthash key path all)
              (when include
                (when (or (string-empty-p path) (string-search "\0" path))
                  (user-error "提交路徑無效"))
                (puthash key t checked)
                (push path paths)))))))
    ;; 勾選的子項查全部上層，其餘子項只查勾選的上層。
    (maphash
     (lambda (key path)
       (let ((include (gethash key checked)) (start 0) slash)
         (while (setq slash (string-search "/" key start))
           (let* ((parent (substring key 0 slash)) (other (gethash parent all)))
             (when (and other (or include (gethash parent checked)))
               (traceforge-git-content--overlap path other)))
           (setq start (1+ slash)))))
     all)
    (nreverse paths)))

(defun traceforge-git-content--untracked (row)
  "核對 ROW 可加入版本控制，回傳原始相對路徑。"
  (let ((path (traceforge-git-entry-path row)))
    (unless (and (equal (traceforge-git-entry-xy row) "??")
                 (not (traceforge-git-entry-limited row))
                 (not (traceforge-git-entry-original row))
                 (stringp path) (not (string-empty-p path))
                 (not (string-search "\0" path)) (not (string-suffix-p "/" path)))
      (user-error "無法加入版本控制，請重新確認 %s" path))
    path))

(defun traceforge-git-content--match (before rows)
  "在最新 ROWS 中找出 BEFORE 的未追蹤檔案，並拒絕失效或重複的選取。"
  (unless before (user-error "請先選取未追蹤檔案"))
  (let ((wanted (make-hash-table :test #'equal :size (length before))) selected)
    (dolist (row before)
      (let ((path (traceforge-git-content--untracked row)))
        (when (gethash path wanted) (user-error "重複選取 %s" path))
        (puthash path 'pending wanted)))
    (dolist (row rows)
      (traceforge-git-content--check-conflict row)
      (when (gethash (traceforge-git-entry-path row) wanted)
        (puthash (traceforge-git-content--untracked row) 'found wanted)
        (push row selected)))
    (maphash (lambda (path state)
               (when (eq state 'pending) (user-error "選取已失效，請重新確認 %s" path)))
             wanted)
    selected))

(defun traceforge-git-content--add-bytes (paths)
  "將已核對的 PATHS 編碼為只加入本身、排除同名目錄子項的路徑規格。"
  (encode-coding-string
   (mapconcat (lambda (path) (concat ":(top,literal)" path "\0:(top,exclude,literal)" path "/\0")) paths "")
   'utf-8-unix))

(defun traceforge-git-content-add (before rows)
  "重新核對 BEFORE 在 ROWS 中的選取，回傳供 Git 加入的 UTF-8 路徑清單。"
  (save-match-data
    (let* ((case-fold-search nil)
           (selected (traceforge-git-content--match before rows))
           (paths (traceforge-git-content--paths selected rows)))
      (traceforge-git-content--add-bytes paths))))

(defun traceforge-git-content-stage (before rows message)
  "依 BEFORE、ROWS 與 MESSAGE 核對全部勾選，交付未追蹤列和加入資料。"
  (save-match-data
    (let* ((case-fold-search nil)
           (selected (progn (traceforge-git-content--message message)
                            (traceforge-git-content--refresh before rows t)))
           (new (seq-filter (lambda (row) (equal "??" (traceforge-git-entry-xy row))) selected)))
      (unless new (user-error "請先勾選未追蹤檔案"))
      (traceforge-git-content--paths selected rows)
      (cons new (traceforge-git-content--add-bytes (mapcar #'traceforge-git-content--untracked new))))))

(defun traceforge-git-content--expected (before)
  "建立 BEFORE 所有勾選路徑與原名對應的來源列。"
  (let ((table (make-hash-table :test #'equal :size (traceforge-git-marks-count before))))
    (dolist (row (traceforge-git-marks-selected before) table)
      (dolist (path (list (traceforge-git-entry-path row) (traceforge-git-entry-original row)))
        (when path
          (when (gethash path table) (user-error "重複勾選 %s" path))
          (puthash path row table))))))

(defun traceforge-git-content--matches-p (source row deleted)
  "核對 SOURCE 變成 ROW 時，是否保留原種類或與已勾選的 DELETED 合併。"
  (let ((kind (traceforge-git-marks-kind row)) (old (traceforge-git-entry-original row)))
    (if (equal "??" (traceforge-git-entry-xy source))
        (if old (and (eq kind 'rename) (equal "D." (traceforge-git-entry-xy deleted)))
          (eq kind 'add))
      (and (eq kind (traceforge-git-marks-kind source))
           (equal old (traceforge-git-entry-original source))))))

(defun traceforge-git-content--consume (expected row)
  "核對 ROW 的每個名稱與種類，從 EXPECTED 取走對應路徑。"
  (let* ((path (traceforge-git-entry-path row))
         (old (traceforge-git-entry-original row))
         (source (gethash path expected))
         (deleted (and old (gethash old expected))))
    (unless source (user-error "尚未確認新路徑 %s" path))
    (when (and old (not deleted)) (user-error "尚未確認原路徑的刪除 %s" old))
    (when (or (traceforge-git-marks-reason row)
              (not (equal path (traceforge-git-entry-path source)))
              (not (traceforge-git-content--matches-p source row deleted)))
      (user-error "加入後變更不符，請重新確認 %s" path))
    (remhash path expected)
    (when old (remhash old expected))))

(defun traceforge-git-content-added (before rows)
  "以加入後的 ROWS 核對 BEFORE，交付新勾選與同一份清單中核對過的路徑。"
  (let ((expected (traceforge-git-content--expected before))
        (marks (traceforge-git-marks-create)) selected)
    (dolist (row rows)
      (traceforge-git-content--check-conflict row)
      (when (or (gethash (traceforge-git-entry-path row) expected)
                (gethash (traceforge-git-entry-original row) expected))
        (traceforge-git-content--consume expected row)
        (traceforge-git-marks-add marks row nil)
        (push row selected)))
    (maphash (lambda (path _row) (user-error "加入後缺少勾選路徑 %s" path)) expected)
    (unless selected (user-error "請先勾選檔案"))
    (let ((paths (traceforge-git-content--paths selected rows)))
      (traceforge-git-marks-toggle marks 'changes)
      (cons marks paths))))

(defun traceforge-git-content--encode (paths)
  "將 PATHS 轉成逐項指定字面比對、以 NUL 結尾的 UTF-8 路徑規格。"
  (let ((prefix ":(top,literal)"))
    (encode-coding-string (concat prefix (string-join paths (concat "\0" prefix)) "\0") 'utf-8-unix)))

(defun traceforge-git-content-encode (paths message)
  "將剛由 `traceforge-git-content-added' 核對的 PATHS 和 MESSAGE 編碼。"
  (save-match-data
    (let ((body (traceforge-git-content--message message)))
      (cons (traceforge-git-content--encode paths) body))))

(defun traceforge-git-content-prepare (before rows message)
  "核對原勾選 BEFORE 與同一工作樹的最新查詢 ROWS，傳回路徑與 MESSAGE 位元組配對。"
  (save-match-data
    (let* ((case-fold-search nil)
           (body (traceforge-git-content--message message))
           (selected (traceforge-git-content--refresh before rows))
           (paths (traceforge-git-content--paths selected rows)))
      (cons (traceforge-git-content--encode paths) body))))

(provide 'traceforge-git-content)
;;; traceforge-git-content.el ends here
