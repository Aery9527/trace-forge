;;; benchmark-find-in-path.el --- 跨檔搜尋、選取與預覽量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-find-in-path.md
(require 'json)
(require 'traceforge-find-in-path)

(defconst tf-pb-cases
  '(("common" "common" 100) ("unique" "unit-49999" 1)
    ("switch" "switch" 2) ("same" "same" 2) ("long" "long" 2))
  "每組的名稱、查詢及預期結果列數。")
(defconst tf-pb-first "dir-00/unit-00000.txt" "預先開啟的文件。")
(defconst tf-pb-down [down] "清單向下移動的按鍵。")
(defconst tf-pb-limit 60000 "單次操作容許的最長毫秒數。")

(defun tf-pb-ms (start)
  "回傳 START 至今的毫秒數。"
  (* 1000.0 (float-time (time-since start))))

(defun tf-pb-event (timeout)
  "在 TIMEOUT 秒內只接受視窗事件，鍵盤或滑鼠操作使整次量測失效。"
  (let ((event (read-event nil nil timeout)))
    (when (and event (not (memq (car-safe event) '(switch-frame focus-in focus-out))))
      (error "量測受到外部輸入干擾 %S" event))
    event))

(defun tf-pb-drain ()
  "處理先前的視窗事件，避免干擾下一次查詢。"
  (while (tf-pb-event 0.001)))

(defun tf-pb-running ()
  "檢查查詢計時器、工作、待處理預覽及原生搜尋行程。"
  (or traceforge-find-in-path--ticket traceforge-find-in-path--timer traceforge-find-in-path--job traceforge-find-in-path--preview-timer
      (cl-some (lambda (p) (and (string-prefix-p "TraceForge rg" (process-name p)) (process-live-p p)))
               (process-list))))

(defun tf-pb-wait (start)
  "從 START 等到搜尋與預覽都完成，計時包含重繪。"
  (while (or (tf-pb-running) (not (eq (frame-visible-p traceforge-find-in-path--frame) t)) (not (redisplay t)))
    (when (> (tf-pb-ms start) tf-pb-limit) (error "查詢或重繪逾時"))
    (tf-pb-event 0.005))
  (let ((elapsed (tf-pb-ms start)))
    (when (> elapsed tf-pb-limit) (error "查詢或重繪逾時"))
    elapsed))

(defun tf-pb-directory (group)
  "選擇 GROUP 專屬目錄，小檔用專案，大檔用專案外的獨立目錄。"
  (if (member group '("common" "unique")) (traceforge-workbench-root)
    (expand-file-name (concat "../" group "/") (file-name-as-directory (traceforge-workbench-root)))))

(defun tf-pb-expected (group name line)
  "依 GROUP、檔案相對路徑 NAME 和 LINE 產生期望命中原文。"
  (pcase group
    ((or "common" "unique")
     (unless (and (= line 1) (string-match (rx bos "dir-" (group (= 2 digit)) "/unit-" (group (= 5 digit)) ".txt" eos) name)
                  (= (string-to-number (match-string 1 name)) (/ (string-to-number (match-string 2 name)) 500))
                  (or (equal group "common") (equal name "dir-99/unit-49999.txt")))
       (error "小檔位置錯誤 %s %s" name line))
     (concat "common unit-" (match-string 2 name)))
    ("switch" (when (and (= line 1) (member name '("a.txt" "b.txt")))
                (format "%-63s" (concat "switch " (file-name-base name)))))
    ("same" (when (and (equal name "c.txt") (memq line '(1 65536)))
              (format "%-63s" (if (= line 1) "same first" "same last"))))
    ("long" (when (and (equal name "d.txt") (memq line '(1 2)))
              (format "%-63s" (if (= line 1) "long first" "long second"))))))

(defun tf-pb-check-list (case)
  "核對 CASE 的每筆命中、總數、截斷狀態與有無錯誤。"
  (let* ((group (car case)) (dir (file-name-as-directory (tf-pb-directory group)))
         (query (cadr case)) (seen nil))
    (unless (and (not traceforge-find-in-path--notice) (not traceforge-find-in-path--message)
                 (= (length traceforge-find-in-path--rows) (nth 2 case))
                 (equal traceforge-find-in-path--summary
                        (pcase group
                          ("common" "100+ matches in 100+ files")
                          ("unique" "1 match in 1 file")
                          ("switch" "2 matches in 2 files")
                          (_ "2 matches in 1 file"))))
      (error "%s 結果錯誤 %S %S %S" group traceforge-find-in-path--summary traceforge-find-in-path--notice traceforge-find-in-path--message))
    (dolist (row traceforge-find-in-path--rows)
      (let* ((file (traceforge-text-row-file row)) (line (traceforge-text-row-line row))
             (name (string-remove-prefix dir file))
             (expected (tf-pb-expected group name line))
             (pos (and expected (string-search query expected)))
             (key (cons name line)))
        (unless (and pos (not (member key seen)) (equal expected (traceforge-text-row-text row))
                     (equal (list (cons pos (+ pos (length query)))) (traceforge-text-row-ranges row)))
          (error "結果不符或重複 %S" key))
        (push key seen)))))

(defun tf-pb-check-selection (index)
  "確認 INDEX 的列已選取且在可見區域內，焦點仍在查詢欄。"
  (let* ((view (traceforge-find-in-path--window 'results)) (pos (window-point view)))
    (unless (and (= index traceforge-find-in-path--index)
                 (eq (current-buffer) (traceforge-find-in-path--buffer 'query))
                 (eq (get-text-property pos 'traceforge-row (window-buffer view)) index)
                 (pos-visible-in-window-p pos view))
      (error "結果第 %d 列未選取或不可見" (1+ index)))))

(defun tf-pb-check-preview (case index)
  "核對 CASE 的第 INDEX 筆預覽標頭、行號及原文或摘要。"
  (tf-pb-check-selection index)
  (let* ((row (nth index traceforge-find-in-path--rows)) (file (traceforge-text-row-file row))
         (view (traceforge-find-in-path--window 'preview)) (text (traceforge-text-row-text row)))
    (with-current-buffer (window-buffer view)
      (save-excursion
        (goto-char (window-point view))
        (unless (and (equal (file-name-nondirectory file) (nth 1 header-line-format))
                     (equal (file-name-directory file) (nth 3 header-line-format))
                     (if (equal (car case) "long")
                         (and (string-search "單行過長" (buffer-string)) (string-search text (buffer-string)))
                       (and (= (line-number-at-pos) (traceforge-text-row-line row))
                            (equal text (buffer-substring (line-beginning-position) (line-end-position)))
                            (looking-at-p (regexp-quote (cadr case))))))
          (error "預覽位置或內容錯誤 %s %d" file index))))))

(defun tf-pb-open (case)
  "在沒有選取文字與查詢內容時開啟 CASE 的目錄。"
  (tf-pb-drain)
  (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
               (not (use-region-p)) (not (tf-pb-running)))
    (error "工作台尚未就緒"))
  (let ((dir (tf-pb-directory (car case))))
    (setq traceforge-find-in-path--memory (list :options '(directory) :directory dir :query ""))
    (let ((start (current-time)))
      (traceforge-find-in-path-open)
      (let ((elapsed (tf-pb-wait start)))
        (unless (and (equal traceforge-find-in-path--options '(directory)) (equal dir (traceforge-find-in-path--text 'directory))
                     (eq (current-buffer) (traceforge-find-in-path--buffer 'query)) (zerop (buffer-size)))
          (error "查詢欄或搜尋範圍錯誤"))
        (cons start elapsed)))))

(defun tf-pb-query (case)
  "插入完整的 CASE 查詢文字，計時至首筆預覽重繪。"
  (tf-pb-drain)
  (let ((start (current-time)))
    (insert (cadr case))
    (prog1 (tf-pb-wait start)
      (tf-pb-check-list case)
      (tf-pb-check-preview case 0))))

(defun tf-pb-close (home)
  "關閉彈窗並確認已回到 HOME 且未殘留搜尋工作。"
  (traceforge-find-in-path-close)
  (tf-pb-drain)
  (unless (and (eq (selected-frame) home) (not traceforge-find-in-path--frame)
               (not (tf-pb-running)) (redisplay t))
    (error "關閉未完成")))

(defun tf-pb-move (case count)
  "以查詢欄的向下鍵命令在 CASE 連續移動 COUNT 次，最後一步另量到預覽為止。"
  (tf-pb-drain)
  (let (start steps)
    (dotimes (index count)
      (setq start (current-time))
      (call-interactively (key-binding tf-pb-down))
      (unless (redisplay t) (error "移動未完成重繪"))
      (push (tf-pb-ms start) steps)
      (tf-pb-check-selection (1+ index)))
    (let ((elapsed (tf-pb-wait start)))
      (tf-pb-check-preview case count)
      (list :previewMs elapsed :steps (vconcat (nreverse steps))))))

(defun tf-pb-round (case)
  "量測 CASE 的開啟、查詢、選取與關閉，只有一筆時不移動。"
  (let* ((home (selected-frame)) (opening (tf-pb-open case))
         (first (tf-pb-query case))
         (move (when (> (nth 2 case) 1) (tf-pb-move case 1))))
    (tf-pb-close home)
    (append (list :group (car case) :popupMs (cdr opening) :firstMs first
                  :cycleMs (tf-pb-ms (car opening)))
            (when move (list :moveMs (aref (plist-get move :steps) 0) :previewMs (plist-get move :previewMs))))))

(defun tf-pb-sequence ()
  "獨立量測從首列連續移動到最後一列。"
  (let ((home (selected-frame)) (case (car tf-pb-cases)))
    (tf-pb-open case)
    (tf-pb-query case)
    (prog1 (tf-pb-move case (1- (nth 2 case)))
      (tf-pb-close home))))

(defun tf-pb-run ()
  "各預熱一次，交替量測各二十次，再量測連續移動。"
  (traceforge-workbench-focus)
  (unless (and (eq window-system 'w32)
               (equal buffer-file-name (expand-file-name tf-pb-first (traceforge-workbench-root))))
    (error "未開啟指定的測試專案"))
  (let ((warmup (mapcar #'tf-pb-round tf-pb-cases)) samples)
    (dotimes (_ 20)
      (dolist (case tf-pb-cases) (push (tf-pb-round case) samples)))
    (list :samples (vconcat (nreverse samples)) :warmup (vconcat warmup) :sequence (tf-pb-sequence))))

(defun tf-pb-report ()
  "以測試目錄的報告通知量測程式取樣，確認後離開。"
  (let* ((path (expand-file-name "find-in-path.json" user-emacs-directory))
         (ack (concat path ".ack"))
         (deadline (+ (float-time) 900))
         (coding-system-for-write 'utf-8-unix)
         (result (condition-case failure (tf-pb-run)
                   ((error quit) (list :failure (error-message-string failure))))))
    (write-region (json-encode result) nil path nil 'silent)
    (while (and (not (file-exists-p ack)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (kill-emacs (if (file-exists-p ack) 0 1))))

(add-hook 'window-setup-hook #'tf-pb-report 95)
;;; benchmark-find-in-path.el ends here
