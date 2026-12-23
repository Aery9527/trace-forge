;;; benchmark-search.el --- 原生工作台檔案與符號搜尋量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-search.md
(require 'json)

(defconst tf-nav-size 50000 "專案檔案總數。")
(defconst tf-nav-first "dir-00/unit-00000.txt" "工作台預先開啟的檔案。")
(defconst tf-nav-cases
  (list (list "u" tf-nav-size tf-nav-first)
        '("unit-49999" 1 "dir-99/unit-49999.txt")
        '("zzzzz" 0 nil))
  "查詢、完整結果數及預期首筆。")
(defvar tf-nav-launches 0 "本輪開始列舉的次數。")

(defun tf-nav-start ()
  "觀察列舉次數，確認更改查詢時沒有重啟。"
  (cl-incf tf-nav-launches))

(defun tf-nav-ms (start)
  "回傳 START 至今的毫秒數。"
  (* 1000.0 (float-time (time-since start))))

(defun tf-nav-event (timeout)
  "在 TIMEOUT 秒內只接受視窗事件，鍵盤或滑鼠操作使整次量測失效。"
  (let ((event (read-event nil nil timeout)))
    (when (and event (not (memq (car-safe event) '(switch-frame focus-in focus-out))))
      (error "量測受到外部輸入干擾 %S" event))
    event))

(defun tf-nav-drain ()
  "處理先前的視窗事件，避免干擾大量檔案的篩選。"
  (while (tf-nav-event 0.001)))

(defun tf-nav-wait (start)
  "從 START 起等到視窗可見且結果完整，計至重繪結束。"
  (let ((limit 60000))
    (while (or traceforge-search--process traceforge-search--timer
               (not (eq (frame-visible-p traceforge-search--frame) t))
               (not (redisplay t)))
      (when (> (tf-nav-ms start) limit) (error "搜尋或重繪逾時"))
      (tf-nav-event 0.005))
    (when (> (tf-nav-ms start) limit) (error "搜尋或重繪逾時"))
    (tf-nav-ms start)))

(defconst tf-nav-scope
  (pcase (downcase (or (getenv "TF_NAV_SCOPE") "files"))
    ("symbols" 'symbols) ("all" 'all) ("files" 'files)
    (_ (error "未知的搜尋量測分頁")))
  "本次量測的單一分頁。")

(defconst tf-nav-documents 50 "工作台的程式碼文件數。")
(defconst tf-nav-symbol-count 10000 "兩種語言合計的定義數。")
(defconst tf-nav-symbol-first "ItemJ00" "按名稱排序的第一個合成類別。")
(defconst tf-nav-symbol-file (concat tf-nav-symbol-first ".java") "第一個合成檔案。")
(defconst tf-nav-symbol-case '("Item" "tem") "無快取及沿用快取時的符號查詢。")
(defvar tf-nav-reads 0 "本次開窗後實際建立索引的次數。")

(defun tf-nav-read ()
  "觀察每一次實際的文件索引建立。"
  (cl-incf tf-nav-reads))

(defun tf-nav-open-documents ()
  "開啟合成文件，確認數量、模式和每檔行數。"
  (dolist (path (directory-files (traceforge-workbench-root) t "\\.\\(?:java\\|py\\)\\'"))
    (traceforge-workbench-open path)
    (unless (and (if (string-suffix-p ".java" path) (eq major-mode 'java-mode)
                   (eq major-mode 'python-mode))
                 (= (count-lines (point-min) (point-max)) 2000))
      (error "測試文件錯誤 %s" path)))
  (unless (= (length (traceforge-workbench-tabs)) tf-nav-documents)
    (error "未開啟所有合成文件"))
  (advice-add 'traceforge-symbols--collect :before #'tf-nav-read))

(defun tf-nav-edit-documents ()
  "在每個文件開頭編輯再還原原文，讓索引版本過期。"
  (dolist (buffer (traceforge-workbench-tabs))
    (with-current-buffer buffer
      (save-excursion
        (goto-char (point-min))
        (insert " ")
        (delete-char -1))
      (set-buffer-modified-p nil))))

(defun tf-nav-check-all (query)
  "獨立比對 QUERY 的動作數與類型順序。"
  (let* ((actions (cl-loop for (id . _) in (traceforge-actions-catalog)
                           for label = (concat (traceforge-actions-name id) " " id)
                           count (string-search query (downcase label))))
         (tail (nthcdr tf-nav-size traceforge-search--items)))
    (unless (and (> actions 0) (= actions (length tail))
                 (cl-loop for item in traceforge-search--items repeat tf-nav-size
                          always (eq (car item) 'file))
                 (cl-every (lambda (item) (eq (car item) 'action)) tail))
      (error "All 的檔案與動作數量或順序不符"))
    actions))

(defun tf-nav-check-symbols ()
  "核對符號總數、分類、首筆、錯誤和外部列舉次數。"
  (let* ((head (traceforge-search--selected)) (item (cdr head)))
    (unless (and (eq (car head) 'symbol) (zerop traceforge-search--index)
                 (equal (traceforge-symbol-name item) tf-nav-symbol-first)
                 (equal (file-name-nondirectory (traceforge-symbol-file item)) tf-nav-symbol-file)
                 (= (traceforge-symbol-line item) 1)
                 (eq (traceforge-symbol-kind item) 'class)
                 (= (length traceforge-search--items) tf-nav-symbol-count)
                 (= (cl-loop for (kind . value) in traceforge-search--items
                             unless (eq kind 'symbol) do (error "混入非符號項目")
                             count (eq (traceforge-symbol-kind value) 'class)) 2525)
                 (zerop traceforge-search--unsupported) (zerop traceforge-search--errors)
                 (not traceforge-search--failure) (zerop tf-nav-launches))
      (error "符號查詢不完整或首筆不符，結果 %d，索引 %d，列舉 %d"
             (length traceforge-search--items) tf-nav-reads tf-nav-launches))))

(defun tf-nav-check (case)
  "檢查 CASE 的結果、順序與完整列舉。"
  (let ((first (nth 2 case))
        (actions (if (eq tf-nav-scope 'all) (tf-nav-check-all (car case)) 0)))
    (unless (and (not traceforge-search--failure)
                 (= tf-nav-launches 1)
                 (= (length traceforge-search--paths) tf-nav-size)
                 (= (length traceforge-search--items) (+ (nth 1 case) actions))
                 (zerop traceforge-search--index)
                 (equal (traceforge-search--selected)
                        (when first (cons 'file (expand-file-name first (traceforge-workbench-root))))))
      (error "查詢 %s 錯誤，列舉 %d 次，路徑 %d，結果 %d，選取 %S，診斷 %S"
             (car case) tf-nav-launches (length traceforge-search--paths)
             (length traceforge-search--items) (traceforge-search--selected)
             traceforge-search--failure))))

(defun tf-nav-query (case repeat)
  "在空白查詢欄插入 CASE 內容，核對結果後清空。REPEAT 表示沿用同次開窗結果。"
  (tf-nav-drain)
  (unless (and traceforge-search--folded (eq (current-buffer) traceforge-search--query)
               (eq traceforge-search--tab tf-nav-scope) (zerop (buffer-size)))
    (error "查詢欄沒有收合、分頁或焦點不正確"))
  (let ((start (current-time)) elapsed)
    (insert (if (and repeat (eq tf-nav-scope 'symbols)) (cadr case) (car case)))
    (setq elapsed (tf-nav-wait start))
    (if (eq tf-nav-scope 'symbols) (tf-nav-check-symbols) (tf-nav-check case))
    (erase-buffer)
    (unless (or (eq tf-nav-scope 'symbols) (= (length traceforge-search--paths) tf-nav-size))
      (error "清空查詢時失去檔案清單"))
    (redisplay t)
    elapsed))

(defun tf-nav-round (case)
  "從開啟指定分頁到關閉，量測 CASE 的首次與再次查詢。"
  (when (eq tf-nav-scope 'symbols) (tf-nav-edit-documents))
  (tf-nav-drain)
  (setq tf-nav-launches 0 tf-nav-reads 0)
  (let ((home (selected-frame)) (start (current-time)) popup first repeat reads)
    (traceforge-search-open tf-nav-scope)
    (setq popup (tf-nav-wait start)
          first (tf-nav-query case nil)
          reads tf-nav-reads
          repeat (tf-nav-query case t))
    (when (and (eq tf-nav-scope 'symbols)
               (or (< reads tf-nav-documents) (/= reads tf-nav-reads)))
      (error "兩次索引建立數不符 %d 與 %d" reads (- tf-nav-reads reads)))
    (traceforge-search-close)
    (tf-nav-drain)
    (unless (and (eq (selected-frame) home) (redisplay t))
      (error "未回到工作台"))
    (append (list :group (car case) :popupMs popup :firstMs first :repeatMs repeat
                  :cycleMs (tf-nav-ms start))
            (when (eq tf-nav-scope 'symbols)
              (list :firstReads reads :repeatReads (- tf-nav-reads reads))))))

(defun tf-nav-run ()
  "在同一個工作台將各組預熱一次，再輪流量測各二十次。"
  (traceforge-workbench-focus)
  (let* ((symbols (eq tf-nav-scope 'symbols))
         (file (if symbols tf-nav-symbol-file tf-nav-first))
         (cases (pcase tf-nav-scope
                  ('symbols (list tf-nav-symbol-case))
                  ('all (list (car tf-nav-cases)))
                  (_ tf-nav-cases)))
         samples warmup)
    (unless (and (eq window-system 'w32)
                 (equal buffer-file-name (expand-file-name file (traceforge-workbench-root))))
      (error "未開啟指定的測試專案"))
    (advice-add 'traceforge-search--start :before #'tf-nav-start)
    (when symbols (tf-nav-open-documents))
    (setq warmup (mapcar #'tf-nav-round cases))
    (dotimes (_ 20)
      (dolist (case cases) (push (tf-nav-round case) samples)))
    (list :samples (vconcat (nreverse samples)) :warmup (vconcat warmup))))

(defun tf-nav-report ()
  "以測試目錄的報告通知量測程式取樣，確認後離開。"
  (let* ((path (expand-file-name "search.json" user-emacs-directory))
         (ack (concat path ".ack"))
         (deadline (+ (float-time) 900))
         (coding-system-for-write 'utf-8-unix)
         (result (condition-case failure (tf-nav-run)
                   ((error quit) (list :failure (error-message-string failure))))))
    (write-region (json-encode result) nil path nil 'silent)
    (while (and (not (file-exists-p ack)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (kill-emacs (if (file-exists-p ack) 0 1))))

(add-hook 'window-setup-hook #'tf-nav-report 95)
;;; benchmark-search.el ends here
