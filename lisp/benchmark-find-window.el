;;; benchmark-find-window.el --- Find 工具窗原生 GUI 量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-find-window.md

(require 'json)

(defconst tfwb-query "needle" "每個測試列恰有一次的文字。")
(defconst tfwb-samples 20 "每組預熱後的正式輪數。")
(defconst tfwb-size 10000 "單檔及多檔組預期的命中數。")
(defconst tfwb-steps 99 "每輪連續向下的步數。")
(defconst tfwb-timeout 30 "每項操作等候上限，單位為秒。")

(defun tfwb-cache ()
  "核對實際載入的核心清單、順序與同一組位元組碼目錄。"
  (let ((cache (expand-file-name "cache/byte-code/" user-emacs-directory)) files)
    (dolist (entry load-history)
      (when (and (stringp (car entry))
                 (string-prefix-p "traceforge-" (file-name-nondirectory (car entry)))
                 (not (member (file-name-nondirectory (car entry))
                              '("traceforge-shift.el" "traceforge-shift.dll"
                                "traceforge-git-query.el" "traceforge-git-query.elc" "traceforge-git.el"))))
        (push (car entry) files)))
    (let ((dir (file-name-directory (car files))))
      (unless (and (equal (file-name-directory (directory-file-name dir)) cache)
                   (string-match-p "\\`[0-9a-f]\\{64\\}\\'" (file-name-nondirectory (directory-file-name dir)))
                   (equal files (mapcar (lambda (f) (expand-file-name (concat f "c") dir))
                                        traceforge-launch--modules))
                   (cl-every (lambda (fn) (byte-code-function-p (symbol-function fn)))
                             '(traceforge-find-window-toggle traceforge-text-preview-render traceforge-text-search-start traceforge-find-in-path-open)))
        (error "核心快取載入不符 %s" files))
      (file-name-nondirectory (directory-file-name dir)))))

(defun tfwb-ms (start)
  "計算自 START 經過的毫秒。"
  (* 1000.0 (float-time (time-since start))))

(defun tfwb-wait (done)
  "每次最多等候兩毫秒，直到 DONE 核對成功。"
  (let ((limit (+ (float-time) tfwb-timeout)))
    (while (not (funcall done))
      (when (> (float-time) limit) (error "等候逾時 %s %s" done (current-message)))
      (accept-process-output nil 0.002))))

(defun tfwb-draw (command)
  "量測互動執行 COMMAND 至重繪返回的毫秒數。"
  (let ((start (current-time)))
    (call-interactively command)
    (redisplay t)
    (tfwb-ms start)))

(defun tfwb-reset ()
  "完整關閉工具窗，讓編輯區取得焦點。"
  (traceforge-find-window-close)
  (select-window (traceforge-workbench-editor-window))
  (redisplay t)
  (when (or (assoc "Find" (traceforge-workbench-tools)) traceforge-find-window--page traceforge-find-window--tree traceforge-find-window--preview traceforge-find-window--job)
    (error "上一輪工具窗未清除")))

(defun tfwb-empty ()
  "從編輯區開啟空白頁，核對焦點與三個入口。"
  (tfwb-reset)
  (let ((ms (tfwb-draw (key-binding (kbd "M-3")))))
    (unless (and (eq (window-buffer) traceforge-find-window--page)
                 (assoc "Find" (traceforge-workbench-tools))
                 (with-current-buffer traceforge-find-window--page
                   (save-excursion
                     (goto-char (point-min))
                     (and (search-forward "Search Everywhere" nil t)
                          (search-forward "Find in Files" nil t)
                          (search-forward "Find Usages" nil t)))))
      (error "Find 空白頁不完整"))
    ms))

(defun tfwb-query-ready ()
  "輸入查詢，等候彈窗已完成預覽。"
  (tfwb-reset)
  (call-interactively (key-binding (kbd "C-S-f")))
  (unless (eq (window-buffer) (traceforge-find-in-path--buffer 'query)) (error "查詢欄未聚焦"))
  (deactivate-mark)
  (erase-buffer)
  (insert tfwb-query)
  (tfwb-wait (lambda () (not (or traceforge-find-in-path--ticket traceforge-find-in-path--timer traceforge-find-in-path--preview-timer))))
  (redisplay t)
  (unless (and (= 100 (length traceforge-find-in-path--rows))
               (with-current-buffer (traceforge-find-in-path--buffer 'preview)
                 (and traceforge-text-preview--marked (equal (car traceforge-text-preview--cache) (traceforge-text-row-file (car traceforge-find-in-path--rows))))))
    (error "彈窗結果不完整 %s" (current-message))))

(defun tfwb-preview-p (row)
  "確認預覽的檔案、行號、原文及標記都符合 ROW。"
  (and (not traceforge-find-window--preview-timer) (traceforge-text-row-p row)
       (with-current-buffer traceforge-find-window--preview
         (let ((window (get-buffer-window (current-buffer))))
           (and window traceforge-text-preview--marked
                (equal (traceforge-text-row-file row) (car traceforge-text-preview--cache))
                (= (window-point window) (car traceforge-text-preview--marked))
                (= (line-number-at-pos (car traceforge-text-preview--marked)) (traceforge-text-row-line row))
                (equal (buffer-substring-no-properties (car traceforge-text-preview--marked) (cdr traceforge-text-preview--marked))
                       (traceforge-text-row-text row))
                (equal (get-text-property (car traceforge-text-preview--marked) 'face) traceforge-find-window--match))))))

(defun tfwb-preview-ms (start)
  "從 START 計到目前選取的命中已更新預覽並完成重繪。"
  (let ((row (traceforge-find-window--data)))
    (unless (traceforge-text-row-p row) (error "選取位置不是命中列"))
    (tfwb-wait (lambda () (tfwb-preview-p row)))
    (redisplay t)
    (tfwb-ms start)))

(defun tfwb-submit ()
  "量測送出當前查詢至首筆預覽重繪，包含關閉彈窗。"
  (tfwb-query-ready)
  (let* ((command (key-binding (kbd "C-<return>"))) (start (current-time)))
    (call-interactively command)
    (tfwb-wait (lambda () (not traceforge-find-window--job)))
    (set-buffer (window-buffer))
    (unless (and (not traceforge-find-in-path--frame) (eq (current-buffer) traceforge-find-window--tree)
                 (= traceforge-find-window--choice traceforge-find-window--first) (= (point) traceforge-find-window--first))
      (error "首筆結果沒有取得焦點 %s" (current-message)))
    (prog1 (tfwb-preview-ms start)
      (unless (pos-visible-in-window-p) (error "首筆選取不可見")))))

(defun tfwb-count (hidden)
  "逐列確認命中可見性符合 HIDDEN，傳回總數。"
  (let ((count 0))
    (save-excursion
      (goto-char (point-min))
      (while (not (eobp))
        (when (traceforge-text-row-p (traceforge-find-window--data))
          (unless (eq (not (invisible-p (point))) (not hidden)) (error "命中可見性錯誤"))
          (cl-incf count))
        (forward-line 1)))
    count))

(defun tfwb-check (long)
  "核對數量與截斷提示。僅 LONG 長行組應有截斷。"
  (let ((count (tfwb-count nil))
        (header (save-excursion (goto-char (point-min)) (forward-line 2)
                                (buffer-substring-no-properties (pos-bol) (pos-eol)))))
    (unless (if long
                (and (< 0 count tfwb-size)
                     (string-search (format "  %d+ results" count) header)
                     (string-search "結果已截斷" header))
              (and (= count tfwb-size)
                   (string-suffix-p (format "  %d results" tfwb-size) header)))
      (error "結果數量或截斷狀態錯誤 %d %s" count header))
    count))

(defun tfwb-fold ()
  "量測全部收合與全部展開，各自核對每一個命中節點。"
  (let ((collapse (tfwb-draw #'traceforge-find-window--collapse-all)))
    (unless (and (= traceforge-find-window--choice traceforge-find-window--group)
                 (save-excursion (goto-char traceforge-find-window--choice) (search-forward "Unclassified" (pos-eol) t))
                 (= tfwb-size (tfwb-count t)))
      (error "全部收合狀態錯誤"))
    (let ((expand (tfwb-draw #'traceforge-find-window--expand-all)))
      (unless (= tfwb-size (tfwb-count nil)) (error "全部展開後命中數不符"))
      (list :collapse collapse :expand expand))))

(defun tfwb-down (steps)
  "連按 STEPS 次 Down，記錄各次重繪及最後一次到預覽完成的時間。"
  (let ((times (make-vector steps 0)) start)
    (dotimes (index steps)
      (let ((command (key-binding [down])) (expected (pos-bol 2)))
        (setq start (current-time))
        (call-interactively command)
        (redisplay t)
        (aset times index (tfwb-ms start))
        (unless (and (= traceforge-find-window--choice expected) (pos-visible-in-window-p expected))
          (error "第 %d 步未正確選取下一列" (1+ index)))))
    (list times (tfwb-preview-ms start))))

(defun tfwb-move (many)
  "單檔從首筆開始，MANY 多檔組從第二個檔名開始，確保末步都是命中列。"
  (when many
    (tfwb-draw (key-binding [down]))
    (unless (stringp (traceforge-find-window--data)) (error "第二個檔名缺失")))
  (let ((single (tfwb-down 1)))
    (tfwb-draw (key-binding [up]))
    (unless many (tfwb-preview-ms (current-time)))
    (let ((series (tfwb-down tfwb-steps)))
      (list :down (aref (car single) 0) :preview (cadr single)
            :steps (car series) :slowest (seq-max (car series)) :last (cadr series)))))

(defun tfwb-cycle (group)
  "執行 GROUP 的一輪量測與狀態核對。"
  (if (equal group "empty")
      (list :open (tfwb-empty))
    (let* ((long (equal group "long")) (ms (tfwb-submit))
           (result (list :submit ms :rows (tfwb-check long))))
      (if long result
        (append result (tfwb-move (equal group "many")) (tfwb-fold))))))

(defun tfwb-measure (group)
  "取得 GROUP 的正式樣本及整組垃圾回收時間，不強制回收。"
  (unless (and (eq window-system 'w32) traceforge-find-window-mode
               (equal (plist-get (traceforge-appearance-current) :theme) "Islands Dark")
               (member group '("empty" "one" "many" "long")))
    (error "工作台或測試組別不符 %s" group))
  (let ((cache (tfwb-cache)) (long (equal group "long")))
    (unless long (tfwb-cycle group))
    (let* ((gc0 gcs-done) (seconds gc-elapsed)
           (samples (cl-loop repeat (if long 1 tfwb-samples) collect (tfwb-cycle group))))
      (list :group group :gcCount (- gcs-done gc0) :gcMs (* 1000.0 (- gc-elapsed seconds))
            :cache cache :version emacs-version :width (frame-pixel-width)
            :height (frame-pixel-height) :scale traceforge-workbench--scale
            :samples (vconcat samples)))))

(defun tfwb-run ()
  "將量測結果或失敗原因寫入隔離目錄，等候外部取得工作集後離開。"
  (let* ((output (expand-file-name "report.json" user-emacs-directory))
         (part (concat output ".part"))
         (coding-system-for-write 'utf-8-unix)
         (result (condition-case failure
                     (tfwb-measure (getenv "TF_FIND_GROUP"))
                   ((error quit) (list :issue (error-message-string failure)
                                       :log (with-current-buffer "*Messages*" (buffer-string)))))))
    (write-region (json-encode result) nil part nil 'silent)
    (rename-file part output)
    (tfwb-wait (lambda () (file-exists-p (concat output ".ack"))))
    (kill-emacs (if (plist-get result :issue) 1 0))))

(add-hook 'window-setup-hook (lambda () (run-at-time 0.4 nil #'tfwb-run)) 95)
