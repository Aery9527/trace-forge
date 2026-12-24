;;; traceforge-usages.el --- 整理專案用法 -*- lexical-binding: t; -*-
(require 'traceforge-lsp-query)
(require 'traceforge-locations)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)
(require 'traceforge-text-preview)
(require 'traceforge-find-window)
(require 'traceforge-navigation)

(cl-defstruct traceforge-usages-request
  "原符號名稱、重查函式與本次是否為重查。"
  name rerun repeat)

(defconst traceforge-usages--slice 0.008 "每批處理的目標秒數。")
(defconst traceforge-usages--none "No usages found in Project Files" "專案內無用法的提示。")

(cl-defstruct (traceforge-usages--work (:conc-name traceforge-usages--))
  "一次用法回覆的解析進度、檔案分組與待交付結果。"
  session root job timer repeat versions-table stale
  raw coding (index 0) (skipped 0) truncated
  (seen (make-hash-table :test #'equal)) (groups (make-hash-table :test #'equal))
  files targets file document reason (line 0)
  rows (bytes 0) stopped)

(defun traceforge-usages--check (session)
  "只有 SESSION 仍是本次信任識別時才能處理用法。"
  (unless (and session (eq session (traceforge-trust-ui-session)))
    (user-error "請先信任目前的專案")))

(defun traceforge-usages--visit (session row)
  "在 SESSION 有效時核對 ROW 的行文，再依原始座標跳轉。"
  (traceforge-usages--check session)
  (unless (traceforge-find-row-position row)
    (user-error "%s" (traceforge-find-row-reason row)))
  (unless (traceforge-find-row-reason row)
    (traceforge-text-preview-verify row))
  (let ((item (traceforge-find-row-position row)))
    (traceforge-navigation-jump (traceforge-location-file item)
                                (traceforge-location-start item)
                                (traceforge-location-coding item))))

(defun traceforge-usages--source (session request)
  "依 SESSION 與 REQUEST 提供 Find 顯示、重查和開啟所需資訊。"
  (let ((name (traceforge-usages-request-name request)))
    (make-traceforge-find-source
     :title (if name (format "Usages of '%s'" name) "Usages")
     :scope "Project Files"
     :visit (lambda (row) (traceforge-usages--visit session row))
     :rerun (and name (traceforge-usages-request-rerun request)))))

(defun traceforge-usages--group (work item)
  "將 WORK 中首次出現的專案內位置 ITEM 歸入對應檔案。"
  (let* ((file (traceforge-location-file item)) (path (downcase file))
         (key (list path (traceforge-location-start item) (traceforge-location-end item)))
         (groups (traceforge-usages--groups work)))
    (when (and (string-prefix-p (traceforge-usages--root work) file t)
               (not (gethash key (traceforge-usages--seen work))))
      (puthash key t (traceforge-usages--seen work))
      (unless (gethash path groups)
        (push path (traceforge-usages--files work)))
      (push item (gethash path groups)))))

(defun traceforge-usages--parse (work)
  "解析 WORK 的下一個位置。按單筆呼叫，讓出控制權時不用重掃已解析項目。"
  (let* ((index (traceforge-usages--index work))
         (value (aref (traceforge-usages--raw work) index))
         (parsed (ignore-error user-error
                   (traceforge-lsp-query-locations (vector value) (traceforge-usages--coding work)))))
    (if parsed
        (traceforge-usages--group work (caar parsed))
      (cl-incf (traceforge-usages--skipped work)))
    (cl-incf (traceforge-usages--index work))))

(defun traceforge-usages--release (work)
  "釋放 WORK 目前的原文快照。"
  (when-let* ((buffer (traceforge-usages--document work)))
    (setf (traceforge-usages--document work) nil)
    (when (buffer-live-p buffer) (kill-buffer buffer))))

(defun traceforge-usages--stop (work)
  "停止 WORK，不再交付後續結果。"
  (setf (traceforge-usages--stopped work) t)
  (when-let* ((timer (traceforge-usages--timer work)))
    (cancel-timer timer)
    (setf (traceforge-usages--timer work) nil))
  (traceforge-usages--release work))

(defun traceforge-usages--versions (root)
  "依檔名記下 ROOT 內已開啟的文件與文字修改計數。"
  (let ((versions (make-hash-table :test #'equal)))
    (dolist (doc (buffer-list) versions)
      (when-let* ((file (buffer-file-name doc)) ((string-prefix-p root file t)))
        (puthash (downcase file) (cons doc (buffer-chars-modified-tick doc)) versions)))))

(defun traceforge-usages--changed-p (work file)
  "核對 WORK 開始後 FILE 的文件身分與修改計數。"
  (let* ((version (gethash (downcase file) (traceforge-usages--versions-table work)))
         (doc (ignore-error file-error (find-buffer-visiting file))))
    (if version
        (or (not (eq doc (car version)))
            (not (string-equal-ignore-case file (buffer-file-name doc)))
            (/= (cdr version) (buffer-chars-modified-tick doc)))
      (and doc (buffer-modified-p doc)))))

(defun traceforge-usages--snapshot (work file)
  "取得 WORK 中 FILE 的原文，拒絕將舊位置套用到已變更文件。"
  (when (traceforge-usages--changed-p work file)
    (setf (traceforge-usages--stale work) t)
    (user-error "文件在整理期間已變更，請重新查詢"))
  (traceforge-text-preview-snapshot file))

(defun traceforge-usages--open (work)
  "載入 WORK 下一個檔案的快照。無法讀取時保留原因，仍逐一處理位置。"
  (traceforge-usages--release work)
  (let* ((path (pop (traceforge-usages--files work)))
         (items (nreverse (gethash path (traceforge-usages--groups work))))
         (file (traceforge-location-file (car items))))
    (setf (traceforge-usages--file work) file
          (traceforge-usages--targets work) items
          (traceforge-usages--line work) 0
          (traceforge-usages--stale work) nil
          (traceforge-usages--reason work) nil)
    (condition-case failure
        (let ((text (traceforge-usages--snapshot work file)))
          (setf (traceforge-usages--document work) (generate-new-buffer " *TraceForge Usages*"))
          (with-current-buffer (traceforge-usages--document work)
            (insert text)
            (goto-char (point-min))))
      (user-error
       (setf (traceforge-usages--reason work)
             (replace-regexp-in-string "[\r\n\t]+" " " (error-message-string failure)))))))

(defun traceforge-usages--read (work line)
  "從 WORK 上次停留的行首移至零起算的 LINE，取出原文，保留檔尾空行。"
  (with-current-buffer (traceforge-usages--document work)
    (unless (and (<= line (buffer-size)) (zerop (forward-line (- line (traceforge-usages--line work)))) (bolp))
      (goto-char (point-min))
      (setf (traceforge-usages--line work) 0)
      (user-error "找不到指定行"))
    (setf (traceforge-usages--line work) line)
    (string-remove-suffix "\r" (buffer-substring-no-properties (point) (line-end-position)))))

(defun traceforge-usages--row (work item)
  "把 WORK 內的 ITEM 轉成一筆可跳轉的用法，有原文時附上命中範圍。"
  (let* ((start (traceforge-location-start item))
         (row (make-traceforge-find-row :file (traceforge-location-file item)
                                        :line (1+ (car start)) :column (1+ (cdr start))
                                        :position (unless (traceforge-usages--stale work) item)
                                        :reason (traceforge-usages--reason work))))
    (unless (traceforge-find-row-reason row)
      (condition-case failure
          (let* ((text (traceforge-usages--read work (car start)))
                 (range (traceforge-locations-range item text)))
            (setf (traceforge-text-row-text row) text
                  (traceforge-text-row-ranges row) (list range)))
        (error (setf (traceforge-find-row-reason row) (error-message-string failure)))))
    row))

(defun traceforge-usages--append (work)
  "在 WORK 的容量內保留下一列，超過時停止讀取後續位置。"
  (let ((item (pop (traceforge-usages--targets work))))
    (setf (traceforge-location-file item) (traceforge-usages--file work))
    (let* ((row (traceforge-usages--row work item))
           (size (+ (string-bytes (traceforge-text-row-file row))
                    (string-bytes (or (traceforge-text-row-text row) "")))))
      (if (> (+ (traceforge-usages--bytes work) size) traceforge-find-window-byte-limit)
          (setf (traceforge-usages--truncated work) t
                (traceforge-usages--targets work) nil
                (traceforge-usages--files work) nil)
        (cl-incf (traceforge-usages--bytes work) size)
        (push row (traceforge-usages--rows work))))))

(defun traceforge-usages--parsed (work)
  "結束 WORK 的解析，改為依檔案首次出現順序處理。"
  (let ((skipped (traceforge-usages--skipped work)))
    (when (and (> skipped 0) (= skipped (traceforge-usages--index work)))
      (user-error "位置無效，共 %d 筆" skipped)))
  (setf (traceforge-usages--raw work) nil
        (traceforge-usages--seen work) nil
        (traceforge-usages--files work) (nreverse (traceforge-usages--files work))))

(defun traceforge-usages--step (work)
  "執行 WORK 下一步，所有位置均已處理時回傳 nil。"
  (cond
   ((< (traceforge-usages--index work) (length (traceforge-usages--raw work)))
    (traceforge-usages--parse work) t)
   ((traceforge-usages--raw work) (traceforge-usages--parsed work) t)
   ((traceforge-usages--targets work) (traceforge-usages--append work) t)
   ((traceforge-usages--files work) (traceforge-usages--open work) t)))

(defun traceforge-usages--deliver (work problem)
  "先釋放 WORK 的資源，再交付已完成的列、截斷或錯誤 PROBLEM。"
  (unless (traceforge-usages--stopped work)
    (traceforge-usages--stop work)
    (traceforge-find-window-deliver
     (traceforge-usages--job work)
     (list :rows (nreverse (traceforge-usages--rows work))
           :rerun (traceforge-usages--repeat work) :empty traceforge-usages--none
           :skipped (unless problem (traceforge-usages--skipped work))
           :truncated (traceforge-usages--truncated work) :problem (and problem t) :message problem))))

(defun traceforge-usages--batch (work)
  "在一次計時器回呼內處理 WORK 的一批位置。"
  (unless (traceforge-usages--stopped work)
    (setf (traceforge-usages--timer work) nil)
    (condition-case failure
        (let ((deadline (+ (float-time) traceforge-usages--slice)) (more t))
          (traceforge-usages--check (traceforge-usages--session work))
          (while (and more (not (traceforge-usages--stopped work)) (< (float-time) deadline))
            (setq more (traceforge-usages--step work)))
          (if more (traceforge-usages--schedule work) (traceforge-usages--deliver work nil)))
      ((error quit) (traceforge-usages--deliver work (error-message-string failure))))))

(defun traceforge-usages--schedule (work)
  "安排 WORK 的下一批，保留命令迴圈處理輸入的機會。"
  (unless (traceforge-usages--stopped work)
    (setf (traceforge-usages--timer work) (run-at-time 0.001 nil #'traceforge-usages--batch work))))

(defun traceforge-usages-show (raw coding request)
  "將 REQUEST 的 RAW 回覆分批交給 Find，使用 CODING 換算欄位。"
  (cl-check-type coding function)
  (cl-check-type request traceforge-usages-request)
  (let* ((session (traceforge-trust-ui-session))
         (items (cond ((vectorp raw) raw) ((null raw) []) (t (vector raw))))
         (cut (> (length items) traceforge-find-window-limit)))
    (traceforge-usages--check session)
    (let* ((root (traceforge-trust-directory (traceforge-workbench-root)))
           (work (make-traceforge-usages--work
                  :root root :versions-table (traceforge-usages--versions root)
                  :session session :repeat (traceforge-usages-request-repeat request)
                  :coding coding :truncated cut
                  :raw (if cut (substring items 0 traceforge-find-window-limit) items))))
      (setf (traceforge-usages--job work)
            (traceforge-find-window-begin (traceforge-usages--source session request)
                                           (lambda () (traceforge-usages--stop work))))
      (traceforge-usages--schedule work))))

(provide 'traceforge-usages)
;;; traceforge-usages.el ends here
