;;; benchmark-quick-fix.el --- 量測 Alt+Enter 與修正清單 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-quick-fix.md
(require 'json)
(require 'cl-lib)

(defconst tfqp-base (file-name-as-directory (getenv "TF_FIX_LAB")) "本程序的隔離目錄。")
(defconst tfqp-root (expand-file-name "sample/" tfqp-base) "合成專案。")
(defconst tfqp-real (equal (getenv "TF_FIX_REAL") "1") "是否改用實際 JDT LS。")
(defvar tfqp-samples nil "本輪已量測的事件。")
(defvar tfqp-response nil "合成的服務回覆。")
(defvar tfqp-source nil "測試來源分頁。")
(defvar tfqp-original nil "磁碟原文。")
(defvar tfqp-before nil "快捷鍵派送前的時間。")
(defvar tfqp-waiting nil "首次等待或解析等待開始的時間。")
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
  "計入從按鍵到開始等候的模組載入與送出時間。"
  (setq tfqp-waiting (tfqp-stamp))
  (tfqp-log "beforeWait" tfqp-before))

(defun tfqp-reply (job &rest _)
  "把查詢與解析的等待時間分開，記錄 JOB 交付起點。"
  (setq tfqp-replied (tfqp-stamp))
  (tfqp-log (if (eq (car (traceforge-query-spec job)) 'quickfix) "query" "resolve") tfqp-waiting))

(defun tfqp-observe ()
  "記錄等待、交付與同步編輯的界線。"
  (advice-add 'traceforge-popup-wait :before #'tfqp-before-wait)
  (advice-add 'traceforge-lsp-query--finish :before #'tfqp-reply)
  (advice-add 'traceforge-popup-close :around (tfqp-wrap "close"))
  (advice-add 'traceforge-workspace-edit-source :around (tfqp-wrap "apply")))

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

(defun tfqp-send (_server method _params &rest options)
  "只在合成測試回覆 METHOD，透過 OPTIONS 提供的回呼送出。"
  (unless (eq method :textDocument/codeAction) (error "非預期查詢 %S" method))
  (run-at-time 0.03 nil (plist-get options :success-fn) tfqp-response)
  '(1))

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
  (search-forward "List")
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
  (seq-doseq (key (if tfqp-real "java.util" "99"))
    (tfqp-command "filter" (vector key)))
  (unless (string-search (if tfqp-real "Import 'List' (java.util)" "099") (buffer-string))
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

(defun tfqp-maxima ()
  "保留每種量測的最大值。外部等待與全程另列，不重複加總巢狀停頓。"
  (let ((values (list :pause 0.0)))
    (dolist (entry tfqp-samples values)
      (let* ((label (plist-get entry :name)) (ms (plist-get entry :ms))
             (key (intern (concat ":" label))))
        (setq values (plist-put values key (max (or (plist-get values key) 0) ms)))
        (unless (member label '("query" "resolve"))
          (setq values (plist-put values :pause (max (plist-get values :pause) ms))))))))

(defun tfqp-round ()
  "完成一次操作並核對所有必要區間都有取樣。"
  (let (tfqp-samples tfqp-before tfqp-replied tfqp-waiting)
    (tfqp-open)
    (tfqp-filter)
    (tfqp-confirm)
    (tfqp-check-undo)
    (tfqp-lazy)
    (let ((maxima (tfqp-maxima)))
      (dolist (key (append '(:beforeWait :query :display :filter :close :confirm :apply :undo :redo)
                           (if tfqp-real '(:resolve :resolved) '(:move :page))))
        (unless (plist-get maxima key) (error "缺少量測 %s" key)))
      (list :maxima maxima :events (vconcat (nreverse tfqp-samples))))))

(defun tfqp-synthetic ()
  "用可重複的 100 項回覆量測首輪與後續四輪。"
  (require 'eglot)
  (setq-local eglot--docver 0 eglot-current-linepos-function #'eglot-utf-16-linepos
              eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos)
  (setq tfqp-response (tfqp-actions))
  (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () 'sample))
            ((symbol-function 'eglot-server-capable) (lambda (_) t))
            ((symbol-function 'eglot--managed-buffers) (lambda (_) nil))
            ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
            ((symbol-function 'jsonrpc-async-request) #'tfqp-send))
    (vconcat (cl-loop repeat 5 collect (tfqp-round)))))

(defun tfqp-jdt ()
  "等候實際服務就緒後要求、解析並套用匯入建議。"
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
