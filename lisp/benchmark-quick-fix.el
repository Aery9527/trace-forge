;;; benchmark-quick-fix.el --- 量測 Alt+Enter 與修正清單 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-quick-fix.md
(require 'json)
(require 'cl-lib)

(defconst tfqp-base (file-name-as-directory (getenv "TF_FIX_LAB")) "本程序的隔離目錄。")
(defconst tfqp-root (expand-file-name "sample/" tfqp-base) "合成專案。")
(defconst tfqp-real (equal (getenv "TF_FIX_REAL") "1") "是否改用實際 JDT LS。")
(defconst tfqp-line (equal (getenv "TF_FIX_CASE") "line") "是否量測三次補查。")
(defconst tfqp-cross (member (getenv "TF_FIX_CASE") '("open" "closed")) "是否量測跨檔。")
(defconst tfqp-closed (equal (getenv "TF_FIX_CASE") "closed") "目標是否尚未開啟。")
(defconst tfqp-peer (expand-file-name "More.java" tfqp-root) "第二份文件。")
(defconst tfqp-other "class More { }" "第二份文件的原文。")
(defvar tfqp-choice nil "合成的第 99 項及其完整修改。")
(defvar tfqp-requests nil "本輪依序送出的要求與背景開檔，最近的在前。")
(defvar tfqp-steps nil "確認後尚未量測的回覆和預期同步段。")
(defvar tfqp-joining nil "開檔後仍待服務接管。")
(defvar tfqp-gap nil "等候期間扣除逾時後的最長讀取間隔。")
(defconst tfqp-added "補充匯入" "第三次補查才出現的標題。")
(defvar tfqp-more nil "包含新增項目的合成回覆。")
(defvar tfqp-columns nil "本輪收到的要求起始欄，最新的在前。")
(defvar tfqp-marks nil "當輪建立的診斷標記。")
(defvar tfqp-samples nil "本輪已量測的事件。")
(defvar tfqp-response nil "合成的服務回覆。")
(defvar tfqp-source nil "測試來源分頁。")
(defvar tfqp-original nil "磁碟原文。")
(defvar tfqp-before nil "快捷鍵派送前的時間。")
(defvar tfqp-waiting nil "清單查詢或解析開始等候的時間。")
(defvar tfqp-replied nil "收到回覆的時間。")

(defun tfqp-stamp ()
  "以相同基準記錄時間及已發生的記憶體回收。"
  (list (current-time) gcs-done gc-elapsed))

(defun tfqp-sample (label start)
  "回傳 LABEL 自 START 至今的毫秒數、記憶體回收次數及其耗時。"
  (list :name label :ms (* 1000.0 (float-time (time-subtract (current-time) (car start))))
        :gcCount (- gcs-done (cadr start)) :gcMs (* 1000.0 (- gc-elapsed (nth 2 start)))))

(defun tfqp-log (label start)
  "記錄 LABEL 從 START 開始的樣本。"
  (push (tfqp-sample label start) tfqp-samples))

(defun tfqp-painted (label start)
  "自 START 計時到要求重繪後，記為 LABEL。鍵盤巨集執行中不會重繪。"
  (redisplay t)
  (tfqp-log label start))

(defun tfqp-command (label keys)
  "量測 KEYS 到重繪，記為 LABEL。"
  (let ((start (tfqp-stamp)))
    (execute-kbd-macro keys)
    (tfqp-painted label start)))

(defun tfqp-wrap (label)
  "計時 LABEL 標示的子區間。巨集內略過重繪，成本計入外層確認操作。"
  (lambda (original &rest args)
    (let ((start (tfqp-stamp)))
      (prog1 (apply original args) (tfqp-painted label start)))))

(defun tfqp-before-wait (&rest _)
  "首輪自快捷鍵計時。補查自前一次收到回覆開始計時。"
  (setq tfqp-waiting (tfqp-stamp))
  (if tfqp-replied
      (tfqp-log "between" tfqp-replied)
    (tfqp-log "beforeWait" tfqp-before)))

(defun tfqp-reply (job &rest _)
  "把查詢與解析的等待時間分開，記錄 JOB 交付起點。"
  (setq tfqp-replied (tfqp-stamp))
  (tfqp-log (if (eq (car (traceforge-query-spec job)) 'quickfix) "query" "resolve") tfqp-waiting))

(defun tfqp-read (original &rest args)
  "計算每次 ORIGINAL 讀取事件超過 ARGS 所訂逾時的時間，保留最長的一筆。"
  (let ((timeout (nth 2 args)) (start (tfqp-stamp)))
    (prog1 (apply original args)
      (when (member timeout '(0.01 0.02))
        (let* ((row (tfqp-sample "gap" start))
               (excess (max 0.0 (- (plist-get row :ms) (* 1000 timeout)))))
          (when (or (null tfqp-gap) (> excess (plist-get tfqp-gap :ms)))
            (setq tfqp-gap (plist-put row :ms excess))))))))

(defun tfqp-progress (event original args)
  "核對 EVENT 順序，以 ARGS 執行 ORIGINAL 並計至重繪。"
  (let ((step (pop tfqp-steps)) (start (tfqp-stamp)))
    (unless (eq event (car step)) (error "未預期的回覆 %S，應為 %S" event step))
    (tfqp-log (nth 1 step) tfqp-waiting)
    (prog1 (apply original args)
      (tfqp-painted (nth 2 step) start)
      (setq tfqp-waiting (tfqp-stamp))
      (when (eq event 'prepare)
        (setq tfqp-joining (not (eq (car tfqp-requests) 'quickfix)))))))

(defun tfqp-service (original job &rest args)
  "首次清單沿用原計時。後續 JOB 以 ARGS 和 ORIGINAL 量解析及重查。"
  (if tfqp-steps
      (tfqp-progress (car (traceforge-query-spec job)) original (cons job args))
    (tfqp-reply job)
    (apply original job args)))

(defun tfqp-paths (original &rest args)
  "以 ARGS 執行 ORIGINAL，分開計時開檔前與套用前的核准。"
  (tfqp-progress (if (and tfqp-closed (not (memq 'open tfqp-requests))) 'prepare 'final)
                 original args))

(defun tfqp-resume (original &rest args)
  "若開檔後仍在等候服務，記錄每次喚醒時 ORIGINAL 處理 ARGS 的工作。"
  (if (not tfqp-joining) (apply original args)
    (let ((start (tfqp-stamp)))
      (tfqp-log "join" tfqp-waiting)
      (prog1 (apply original args)
        (tfqp-painted "resume" start)
        (setq tfqp-waiting (tfqp-stamp)
              tfqp-joining (not (eq (car tfqp-requests) 'quickfix)))))))

(defun tfqp-observe-cross ()
  "計時跨檔的回覆，另記錄要求次數與實際開檔次數。"
  (advice-add 'read-event :around #'tfqp-read)
  (advice-add 'traceforge-lsp-query--send :before
              (lambda (job) (push (car (traceforge-query-spec job)) tfqp-requests)))
  (advice-add 'traceforge-workbench-open-background :before (lambda (_) (push 'open tfqp-requests)))
  (advice-add 'traceforge-edit-paths-check :before (lambda (&rest _) (push 'paths tfqp-requests)))
  (advice-add 'traceforge-edit-paths--complete :around #'tfqp-paths)
  (advice-add 'traceforge-edit-targets--resume :around #'tfqp-resume)
  (advice-add 'traceforge-lsp-query--finish :around #'tfqp-service)
  (advice-add 'traceforge-edit-batch-apply :around (tfqp-wrap "apply")))

(defun tfqp-observe ()
  "記錄等待、交付與同步編輯的界線。"
  (advice-add 'traceforge-popup-wait :before #'tfqp-before-wait)
  (advice-add 'traceforge-popup-close :around (tfqp-wrap "close"))
  (if tfqp-cross (tfqp-observe-cross)
    (advice-add 'traceforge-lsp-query--finish :before #'tfqp-reply)
    (advice-add 'traceforge-workspace-edit-source :around (tfqp-wrap "apply"))))

(defun tfqp-actions ()
  "產生 100 項建議，第一項含千字標題，只有第 99 項提供目標修改。"
  (let* ((uri (intern (concat ":" (eglot-path-to-uri buffer-file-name))))
         (range '(:start (:line 1 :character 4) :end (:line 1 :character 8)))
         (long (make-string 1000 ?W)))
    (vconcat
     (cl-loop for n from 1 to 100
              for title = (format "修正 %03d %s" n (if (= n 1) long "類別名稱"))
              for text = (if (= n 99) "java.util.List" "Other")
              for changes = (list uri (vector (list :range range :newText text)))
              collect (list :title title :kind "quickfix" :edit (list :changes changes))))))

;; 設定診斷後端的 setf 需要在展開下方函式前取得 Flymake 的結構宣告。
(when tfqp-line (require 'flymake))

(defun tfqp-diagnostics ()
  "為目前行的 List 重建三筆錯誤，核對補查候選。"
  (mapc #'delete-overlay tfqp-marks)
  (setq tfqp-marks nil)
  (let (wanted)
    (dotimes (i 3)
      (let* ((at (+ (point) 4 i)) (overlay (make-overlay at (1+ at)))
             (raw (list :range (eglot-region-range at (1+ at)) :message "缺少匯入" :severity 1))
             (data (list (cons 'eglot-lsp-diag raw) (cons 'eglot--doc-version eglot--docver)))
             (diag (flymake-make-diagnostic (current-buffer) at (1+ at) :error "缺少匯入" data)))
        (setf (flymake--diag-backend diag) #'eglot-flymake-backend)
        (overlay-put overlay 'flymake-diagnostic diag)
        (push overlay tfqp-marks)
        (push raw wanted)))
    (unless (equal (traceforge-lsp-query-line-errors) (nreverse wanted))
      (error "三個補查位置不符"))))

(defun tfqp-send (_server method params &rest options)
  "核對 METHOD 與 PARAMS，依 OPTIONS 非同步回覆。"
  (unless (or (eq method :textDocument/codeAction)
              (and tfqp-closed (eq method :codeAction/resolve) (equal params (aref tfqp-response 98))))
    (error "非預期查詢 %S" method))
  (when tfqp-line
    (let* ((range (plist-get params :range)) (start (plist-get range :start))
           (column (plist-get start :character)))
      (unless (and (= (plist-get start :line) 1)
                   (equal (plist-get range :end)
                          (list :line 1 :character (if (zerop column) 0 (1+ column)))))
        (error "要求範圍錯誤 %S" range))
      (push column tfqp-columns)))
  (run-at-time 0.03 nil (plist-get options :success-fn)
               (cond ((eq method :codeAction/resolve) tfqp-choice)
                     ((length= tfqp-columns 4) tfqp-more)
                     (t tfqp-response)))
  (list (max 1 (length tfqp-columns))))

(defun tfqp-verify-line ()
  "確認四次要求、每段計時和最後的新增項目。"
  (unless (equal (reverse tfqp-columns) '(0 4 5 6)) (error "補查順序不符 %S" tfqp-columns))
  (let ((names (mapcar (lambda (event) (plist-get event :name)) tfqp-samples)))
    (pcase-dolist (`(,key ,count) '(("beforeWait" 1) ("between" 3) ("query" 4)))
      (unless (= count (cl-count key names :test #'equal)) (error "區間次數錯誤 %s" key))))
  (tfqp-command "end" [end])
  (unless (string-search tfqp-added (buffer-string)) (error "沒有新增項目"))
  (tfqp-command "home" [home])
  (unless (string-search "001" (buffer-string)) (error "沒有回到第一筆")))

(defun tfqp-core ()
  "核對所有核心來自本次工作台的位元組快取。"
  (let ((cache (expand-file-name "cache/byte-code/" user-emacs-directory)))
    (unless (and (= (length traceforge-launch--modules) 24)
                 (string-suffix-p ".elc" (symbol-file 'traceforge-code-quick-fix 'defun)))
      (error "程式開發入口未使用核心快取"))
    (dolist (file traceforge-launch--modules)
      (unless (seq-some (lambda (entry)
                          (let ((path (car entry)))
                            (and (stringp path) (string-prefix-p cache path t)
                                 (string-suffix-p (concat "/" file "c") path))))
                        load-history)
        (error "核心載入來源有誤 %s" file)))))

(defun tfqp-lazy ()
  "核對實際執行的快速修正相關函式均來自指定的原始碼目錄。"
  (pcase-dolist (`(,fn . ,module)
                 '((traceforge-quick-fix-start . "quick-fix")
                   (traceforge-fix-recheck-start . "fix-recheck")
                   (traceforge-edit-batch-replay . "edit-batch")
                   (traceforge-edit-response-parse . "edit-response")
                   (traceforge-edit-targets-prepare . "edit-targets")
                   (traceforge-edit-paths-check . "edit-paths")
                   (traceforge-workspace-edit-source . "workspace-edit")))
    (let ((file (expand-file-name (concat "traceforge-" module ".el") traceforge-lsp-directory)))
      (unless (file-equal-p file (symbol-file fn 'defun)) (error "載入來源不符 %s" fn)))))

(defun tfqp-open ()
  "從按鍵派送到清單重繪，排除等待服務的時間。"
  (goto-char (point-min))
  (if (and tfqp-real tfqp-cross)
      (progn (search-forward "missing") (backward-char))
    (search-forward "List"))
  (when tfqp-line
    (beginning-of-line)
    (tfqp-diagnostics))
  (redisplay t)
  (setq tfqp-before (tfqp-stamp))
  (execute-kbd-macro [M-return])
  (tfqp-painted "display" tfqp-replied)
  (unless (and (frame-parent (selected-frame)) (traceforge-quick-fix-active-p))
    (error "沒有快速修正清單"))
  (unless (or tfqp-real
              (and (string-search "…" (buffer-string)) (string-search "010" (buffer-string))))
    (error "應顯示十列且長標題省略")))

(defun tfqp-filter ()
  "執行單步、翻頁與逐字篩選，確認命中正確項目。"
  (unless tfqp-real
    (dolist (key '([down] [up])) (tfqp-command "move" key))
    (tfqp-command "page" [next])
    (unless (string-search "020" (buffer-string)) (error "沒有翻頁"))
    (tfqp-command "page" [prior]))
  (seq-doseq (key (cond ((not tfqp-real) "99") (tfqp-cross "create") (t "java.util")))
    (tfqp-command "filter" (vector key)))
  (unless (string-search (cond ((not tfqp-real) "099") (tfqp-cross "Create method 'missing()'")
                               (t "Import 'List' (java.util)"))
                         (buffer-string))
    (error "篩選結果不符")))

(defun tfqp-confirm ()
  "記錄確認、關窗與修改。實際服務另外等候解析。"
  (setq tfqp-replied nil)
  (tfqp-command "confirm" [return])
  (when tfqp-real
    (setq tfqp-waiting (tfqp-stamp))
    (let ((until (+ 35 (float-time))))
      (while (and (traceforge-quick-fix-active-p) (< (float-time) until))
        (accept-process-output nil 0.01)))
    (unless tfqp-replied (error "未收到解析結果"))
    (tfqp-painted "resolved" tfqp-replied))
  (unless (and (eq (window-buffer) tfqp-source) (eq (current-buffer) tfqp-source)
               (not (traceforge-quick-fix-active-p)) (buffer-modified-p)
               (string-search (if tfqp-real "import java.util.List;" "java.util.List<String>")
                              (buffer-string)))
    (error "沒有套用目標修改或未恢復焦點")))

(defun tfqp-check-undo ()
  "核對工作台復原、重做、再次復原和磁碟原文。"
  (let ((after (buffer-string)))
    (tfqp-command "undo" (kbd "C-z"))
    (unless (equal (buffer-string) tfqp-original) (error "復原失敗"))
    (tfqp-command "redo" (kbd "C-S-z"))
    (unless (equal (buffer-string) after) (error "重做失敗"))
    (tfqp-command "undo" (kbd "C-z"))
    (unless (equal (buffer-string) tfqp-original) (error "再次復原失敗")))
  (let ((file buffer-file-name))
    (unless (equal tfqp-original (with-temp-buffer (insert-file-contents file) (buffer-string)))
      (error "磁碟內容變更"))))

(defun tfqp-peer-tab ()
  "取得本次工作台中唯一的目標分頁。"
  (let ((tab (get-file-buffer tfqp-peer)))
    (unless (and tab (memq tab (traceforge-workbench-tabs))) (error "目標分頁未開啟"))
    tab))

(defun tfqp-cross-wait ()
  "推進實際的事件迴圈，逐筆核對要求與回覆。"
  (setq tfqp-steps
        (append (when tfqp-closed
                  '((resolveAction "resolve" "plan") (prepare "prepareWait" "open")
                    (quickfix "requery" "choose") (resolveAction "secondResolve" "match")))
                '((final "finalWait" "complete"))))
  (tfqp-command "confirm" [return])
  (setq tfqp-waiting (tfqp-stamp))
  (let ((until (+ 95 (float-time))))
    (while (and (traceforge-quick-fix-active-p) (< (float-time) until))
      (read-event nil nil 0.01)))
  (unless (and (not (traceforge-quick-fix-active-p)) tfqp-gap (not tfqp-steps)
               (equal (reverse tfqp-requests)
                      (if tfqp-closed '(quickfix resolveAction paths open quickfix resolveAction paths)
                        '(quickfix paths))))
    (error "跨檔要求或回覆不符 %S %S" tfqp-requests tfqp-steps))
  (push tfqp-gap tfqp-samples))

(defun tfqp-both (source target)
  "核對 SOURCE 與 TARGET 兩份分頁。"
  (unless (and (equal source (with-current-buffer tfqp-source (buffer-string)))
               (equal target (with-current-buffer (tfqp-peer-tab) (buffer-string))))
    (error "跨檔修改或整批復原結果不符")))

(defun tfqp-disk (file original)
  "核對 FILE 仍保留磁碟原文 ORIGINAL。"
  (unless (equal original (with-temp-buffer (insert-file-contents file) (buffer-string)))
    (error "磁碟原文已改變 %s" file)))

(defun tfqp-verify-cross ()
  "核對兩份文字、復原與重做，關閉本輪暫開的目標。"
  (let ((source (buffer-string))
        (other (with-current-buffer (tfqp-peer-tab) (buffer-string))))
    (unless (and (eq (current-buffer) tfqp-source) (eq (window-buffer) tfqp-source)
                 (eq (selected-window) (traceforge-workbench-editor-window))
                 (buffer-modified-p (tfqp-peer-tab))
                 (if tfqp-real
                     (and (equal source tfqp-original) (string-search "public int missing()" other))
                   (and (buffer-modified-p) (equal other "class More { int n; }")
                        (equal source (string-replace "List" "java.util.List" tfqp-original)))))
      (error "跨檔套用結果或焦點不符"))
    (when tfqp-real (tfqp-command "switch" (kbd "M-<right>")))
    (unless (eq (window-buffer) (if tfqp-real (tfqp-peer-tab) tfqp-source))
      (error "未選取可復原的分頁"))
    (tfqp-command "undo" (kbd "C-z"))
    (tfqp-both tfqp-original tfqp-other)
    (tfqp-command "redo" (kbd "C-S-z"))
    (tfqp-both source other)
    (tfqp-command "undo" (kbd "C-z"))
    (tfqp-both tfqp-original tfqp-other))
  (tfqp-disk (buffer-file-name tfqp-source) tfqp-original)
  (tfqp-disk tfqp-peer tfqp-other)
  (when tfqp-closed
    (when (buffer-modified-p (tfqp-peer-tab)) (error "目標復原後仍有修改"))
    (let ((inhibit-interaction t)) (traceforge-workbench-close (tfqp-peer-tab)))
    (when (get-file-buffer tfqp-peer) (error "目標未關閉"))))

(defun tfqp-maxima ()
  "保留每種量測的最大值。外部等待與全程另列，不重複加總巢狀停頓。"
  (let ((values (list :pause 0.0)))
    (dolist (entry tfqp-samples values)
      (let* ((label (plist-get entry :name)) (ms (plist-get entry :ms))
             (key (intern (concat ":" label))))
        (setq values (plist-put values key (max (or (plist-get values key) 0) ms)))
        (unless (member label '("query" "resolve" "prepareWait" "join" "requery" "secondResolve" "finalWait"))
          (setq values (plist-put values :pause (max (plist-get values :pause) ms))))))))

(defun tfqp-round ()
  "完成一次操作並核對所有必要區間都有取樣。"
  (let (tfqp-samples tfqp-before tfqp-replied tfqp-waiting tfqp-columns
        tfqp-requests tfqp-steps tfqp-joining tfqp-gap)
    (when (and tfqp-closed (get-file-buffer tfqp-peer)) (error "目標已開啟"))
    (when (and tfqp-cross (not tfqp-closed)) (tfqp-peer-tab))
    (tfqp-open)
    (when tfqp-line (tfqp-verify-line))
    (tfqp-filter)
    (if tfqp-cross
        (progn (tfqp-cross-wait) (tfqp-verify-cross))
      (tfqp-confirm)
      (tfqp-check-undo))
    (tfqp-lazy)
    (let ((maxima (tfqp-maxima)))
      (dolist (key (append '(:beforeWait :query :display :filter :close :confirm :apply :undo :redo)
                           (unless tfqp-real '(:move :page))
                           (when (and tfqp-real (not tfqp-cross)) '(:resolve :resolved))
                           (when tfqp-cross '(:gap :finalWait :complete))
                           (when tfqp-closed '(:resolve :plan :prepareWait :open :requery
                                               :choose :secondResolve :match))))
        (unless (plist-get maxima key) (error "缺少量測 %s" key)))
      (list :maxima maxima :events (vconcat (nreverse tfqp-samples))))))

(defun tfqp-manage (buffer)
  "在合成測試中設定 BUFFER 的文件版本和欄位編碼。"
  (with-current-buffer buffer
    (setq-local eglot--docver 0 eglot-current-linepos-function #'eglot-utf-16-linepos
                eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos))
  buffer)

(defun tfqp-cross-setup ()
  "讓第 99 項同時修改來源與目標。需要解析時先隱藏修改。"
  (let* ((item (aref tfqp-response 98))
         (changes (plist-get (plist-get item :edit) :changes))
         (uri (intern (concat ":" (eglot-path-to-uri tfqp-peer))))
         (at '(:line 0 :character 12))
         (edit (list :range (list :start at :end at) :newText " int n;")))
    (setq tfqp-choice (append item nil))
    (plist-put tfqp-choice :edit (list :changes (append changes (list uri (vector edit)))))
    (aset tfqp-response 98
          (if tfqp-closed (list :title (plist-get item :title) :kind "quickfix" :data 99)
            tfqp-choice)))
  (unless tfqp-closed
    (traceforge-workbench-open tfqp-peer)
    (tfqp-manage (current-buffer))
    (traceforge-workbench-open (buffer-file-name tfqp-source))))

(defun tfqp-synthetic ()
  "用可重複的 100 項回覆量測首輪與後續四輪。"
  (require 'eglot)
  (tfqp-manage tfqp-source)
  (setq tfqp-response (tfqp-actions))
  (when tfqp-cross (tfqp-cross-setup))
  (when tfqp-line
    (let ((added (plist-put (copy-sequence (aref tfqp-response 0)) :title tfqp-added)))
      (setq tfqp-more (vconcat tfqp-response (vector added)))))
  (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () 'sample))
            ((symbol-function 'eglot-server-capable)
             (lambda (key) (if (and tfqp-closed (eq key :codeActionProvider)) '(:resolveProvider t) t)))
            ((symbol-function 'traceforge-lsp-request-background) #'tfqp-manage)
            ((symbol-function 'traceforge-lsp-background-state) (lambda (_) 'ready))
            ((symbol-function 'eglot--managed-buffers) (lambda (_) nil))
            ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
            ((symbol-function 'jsonrpc-async-request) #'tfqp-send))
    (vconcat (cl-loop repeat 5 collect (tfqp-round)))))

(defun tfqp-jdt ()
  "等候實際服務就緒後要求、解析並套用匯入或新增方法建議。"
  (let ((limit (+ 90 (float-time))))
    (while (and (stringp (traceforge-lsp-server)) (< (float-time) limit))
      (accept-process-output nil 0.05)))
  (when (stringp (traceforge-lsp-server)) (error "%s" (traceforge-lsp-server)))
  (let ((limit (+ 6 (float-time))))
    (while (< (float-time) limit) (accept-process-output nil 0.05)))
  (vector (tfqp-round)))

(defun tfqp-run ()
  "驗證隔離來源與實際載入方式，再選擇樣本。"
  (setq tfqp-source (window-buffer (selected-window)))
  (set-buffer tfqp-source)
  (unless (and (display-graphic-p) (traceforge-trust-ui-session)
               (file-equal-p (traceforge-workbench-root) tfqp-root)
               (file-equal-p buffer-file-name (expand-file-name "Main.java" tfqp-root))
               (eq (key-binding [M-return]) #'traceforge-code-quick-fix)
               (not (featurep 'traceforge-fix-recheck))
               (not (featurep 'traceforge-quick-fix)))
    (error "隔離專案或快速修正初始狀態不符"))
  (tfqp-core)
  (setq tfqp-original (buffer-string))
  (tfqp-observe)
  (list :rows (if tfqp-real (tfqp-jdt) (tfqp-synthetic))))

(defun tfqp-main ()
  "保存結果或錯誤並結束本次量測程序。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (result (condition-case err (tfqp-run)
                   ((error quit) (list :error (error-message-string err))))))
    (write-region (json-encode result) nil (expand-file-name "samples.json" tfqp-base) nil 'silent)
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (expand-file-name "messages.txt" tfqp-base) nil 'silent))
    (traceforge-lsp-mode -1)
    (kill-emacs (if (plist-get result :error) 1 0))))

(add-hook 'window-setup-hook #'tfqp-main 95)
;;; benchmark-quick-fix.el ends here
