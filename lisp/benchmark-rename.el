;;; benchmark-rename.el --- 量測改名、背景開檔與整批復原 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-rename.md
(require 'json)
(require 'cl-lib)

(defconst tfrp-base (file-name-as-directory (getenv "TF_RENAME_LAB")) "本程序的隔離目錄。")
(defconst tfrp-root (expand-file-name "sample/" tfrp-base) "產生的 Go 專案。")
(defconst tfrp-count 32 "每次改名涵蓋的文件數。")
(defconst tfrp-initial 28 "每輪起始已開啟的文件數。")
(defvar tfrp-source nil "發起改名的來源分頁。")
(defvar tfrp-originals nil "依檔名排序的路徑和磁碟原文。")
(defvar tfrp-samples nil "這輪各段的時間，最新在前。")
(defvar tfrp-counts nil "收到的修改數量。")
(defvar tfrp-opened nil "本輪實際新開的檔名。")
(defvar tfrp-last nil "計時器上次取樣時間。")
(defvar tfrp-gap nil "本輪最大取樣間隔。")
(defvar tfrp-key nil "進入改名命令的時間。")
(defvar tfrp-field nil "名稱範圍就緒的時間。")
(defvar tfrp-rpc nil "待回覆查詢的種類與開始時間。")
(defvar tfrp-path nil "路徑檢查開始時間。")

(defun tfrp-stamp ()
  "以相同基準記錄時間及已發生的記憶體回收。"
  (list (current-time) gcs-done gc-elapsed))

(defun tfrp-sample (label start)
  "回傳 LABEL 自 START 至今的毫秒數、記憶體回收次數及其耗時。"
  (list :name label :ms (* 1000.0 (float-time (time-subtract (current-time) (car start))))
        :gcCount (- gcs-done (cadr start)) :gcMs (* 1000.0 (- gc-elapsed (nth 2 start)))))

(defun tfrp-log (label start)
  "記錄 LABEL 從 START 開始的樣本。"
  (push (tfrp-sample label start) tfrp-samples))

(defun tfrp-tick ()
  "保留實際最大間隔，不扣掉計時器的週期。"
  (let ((sample (tfrp-sample "gap" tfrp-last)))
    (when (> (plist-get sample :ms) (or (plist-get tfrp-gap :ms) 0))
      (setq tfrp-gap sample)))
  (setq tfrp-last (tfrp-stamp)))

(defun tfrp-painted (label start)
  "計入 LABEL 自 START 起的執行及其後重繪。"
  (redisplay t)
  (tfrp-log label start))

(defun tfrp-command (label keys)
  "量測 KEYS 到重繪，記為 LABEL。"
  (let ((start (tfrp-stamp)))
    (execute-kbd-macro keys)
    (tfrp-painted label start)))

(defun tfrp-wrap (label)
  "計時 LABEL 所標示的同步階段，包含重繪。"
  (lambda (original &rest args)
    (let ((start (tfrp-stamp)))
      (prog1 (apply original args) (tfrp-painted label start)))))

(defun tfrp-module (original feature)
  "記錄 ORIGINAL 載入 FEATURE 的子區間，包含在首次等待前的總時間。"
  (let ((start (tfrp-stamp)))
    (prog1 (funcall original feature)
      (tfrp-log (symbol-name feature) start))))

(defun tfrp-start (&rest _)
  "從改名命令起點算到首次等待事件。"
  (setq tfrp-key (tfrp-stamp)))

(defun tfrp-read (&rest _)
  "只在已送出名稱查詢後的第一次讀取事件時計時。"
  (when (and tfrp-key (equal (car tfrp-rpc) "prepare"))
    (tfrp-log "beforeRead" tfrp-key)
    (setq tfrp-key nil)))

(defun tfrp-prepare (kind &rest _)
  "只為名稱查詢 KIND 記錄開始時間。"
  (when (eq kind 'prepareRename) (setq tfrp-rpc (cons "prepare" (tfrp-stamp)))))

(defun tfrp-finish (&rest _)
  "收到服務回應時區別名稱範圍查詢與兩輪修改要求。"
  (when tfrp-rpc
    (when (equal (car tfrp-rpc) "prepare") (setq tfrp-field (tfrp-stamp)))
    (tfrp-log (car tfrp-rpc) (cdr tfrp-rpc))
    (setq tfrp-rpc nil)))

(defun tfrp-open (original file)
  "記錄透過 ORIGINAL 實際新開的 FILE，排除已在工作台的分頁。"
  ;; 以工作台實際交回的新分頁識別物件計數，不假設路徑字母大小寫一致。
  (let ((handle (funcall original file)))
    (when (cdr handle) (push file tfrp-opened))
    handle))

(defun tfrp-observe ()
  "只在預開完成後加入量測，維持產品的延後載入與原有回呼身分。"
  (advice-add 'traceforge-code-rename :before #'tfrp-start)
  (advice-add 'traceforge-code--load :around #'tfrp-module)
  (advice-add 'read-event :before #'tfrp-read)
  (advice-add 'traceforge-lsp-query-request :before #'tfrp-prepare)
  (advice-add 'traceforge-lsp-query-rename :before
              (lambda (&rest _) (setq tfrp-rpc (cons "query" (tfrp-stamp)))))
  (advice-add 'traceforge-lsp-query--finish :before #'tfrp-finish)
  (advice-add 'traceforge-edit-paths-check :before (lambda (&rest _) (setq tfrp-path (tfrp-stamp))))
  (advice-add 'traceforge-edit-paths--complete :before
              (lambda (&rest _) (tfrp-log "path" tfrp-path) (setq tfrp-path nil)))
  (advice-add 'traceforge-workbench-open-background :around #'tfrp-open)
  (advice-add 'traceforge-workspace-edit--reply :around (tfrp-wrap "reply"))
  (advice-add 'traceforge-edit-targets--resume :around (tfrp-wrap "advance"))
  (advice-add 'traceforge-workspace-edit--apply :around (tfrp-wrap "apply"))
  (advice-add 'traceforge-rename--done :before (lambda (_ counts _) (setq tfrp-counts counts))))

(defun tfrp-wait (ready)
  "處理程序與計時器，直到 READY 成立或逾時。"
  (let ((limit (+ (float-time) 60)))
    (while (not (funcall ready))
      (when (> (float-time) limit) (error "等候逾時 %s" (traceforge-lsp-server)))
      (accept-process-output nil 0.003)
      (redisplay))))

(defun tfrp-read-file (file)
  "直接讀取磁碟 FILE。"
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(defun tfrp-check (count changed)
  "核對 COUNT 份分頁與 CHANGED 對應的全文及修改狀態，不把測試讀檔算入操作。"
  (unless (and (= (length (traceforge-workbench-tabs)) count)
               (eq tfrp-source (window-buffer (selected-window))))
    (error "分頁數量或焦點不符"))
  (pcase-dolist (`(,file . ,text) (seq-take tfrp-originals count))
    (let* ((tab (get-file-buffer file))
           (expected (if changed (string-replace "Greet" "Hello" text) text)))
      (unless (and (buffer-live-p tab)
                   (with-current-buffer tab
                     (and (equal expected (buffer-string)) (eq (buffer-modified-p) changed))))
        (error "分頁內容或修改狀態不符 %s" file)))))

(defun tfrp-reset ()
  "確認磁碟原文，關閉本輪新增的四份已復原文件。"
  (pcase-dolist (`(,file . ,text) tfrp-originals)
    (unless (equal text (tfrp-read-file file)) (error "磁碟原文已改變 %s" file)))
  (dolist (entry (nthcdr tfrp-initial tfrp-originals))
    (traceforge-workbench-close (get-file-buffer (car entry))))
  (tfrp-check tfrp-initial nil))

(defun tfrp-preopen ()
  "先等來源就緒，每批最多讓四份預開文件加入同一服務。"
  (tfrp-wait (lambda () (not (stringp (traceforge-lsp-server)))))
  (dolist (batch (seq-partition (cdr (seq-take tfrp-originals tfrp-initial)) 4))
    (let (requests)
      (dolist (entry batch)
        (let ((handle (traceforge-workbench-open-background (car entry))))
          (push (traceforge-lsp-request-background (car handle)) requests)))
      (tfrp-wait (lambda () (seq-every-p #'tfrp-ready requests)))))
  (tfrp-check tfrp-initial nil))

(defun tfrp-ready (request)
  "排除超出同一服務的背景要求 REQUEST。"
  (pcase (traceforge-lsp-background-state request)
    ('checking nil) ('ready t) (reason (error "%s" reason))))

(defun tfrp-core ()
  "核對所有核心來自本次工作台的位元組快取。"
  (let ((cache (expand-file-name "cache/byte-code/" user-emacs-directory)))
    (unless (and (= (length traceforge-launch--modules) 24)
                 (string-suffix-p ".elc" (symbol-file 'traceforge-code-rename 'defun)))
      (error "程式開發入口未使用核心快取"))
    (dolist (file traceforge-launch--modules)
      (unless (seq-some (lambda (entry)
                          (let ((path (car entry)))
                            (and (stringp path) (string-prefix-p cache path t)
                                 (string-suffix-p (concat "/" file "c") path))))
                        load-history)
        (error "核心載入來源有誤 %s" file)))))

(defun tfrp-lazy ()
  "核對實際執行的改名相關函式均來自指定的原始碼目錄。"
  (pcase-dolist (`(,fn . ,module)
                 '((traceforge-rename-start . "rename")
                   (traceforge-edit-batch-replay . "edit-batch")
                   (traceforge-edit-response-parse . "edit-response")
                   (traceforge-edit-targets-prepare . "edit-targets")
                   (traceforge-edit-paths-check . "edit-paths")
                   (traceforge-workspace-edit-start . "workspace-edit")))
    (let ((file (expand-file-name (concat "traceforge-" module ".el") traceforge-lsp-directory)))
      (unless (file-equal-p file (symbol-file fn 'defun)) (error "載入來源不符 %s" fn)))))

(defun tfrp-position ()
  "每次從來源宣告的相同位置開始。"
  (set-buffer tfrp-source)
  (goto-char (point-min))
  (search-forward "func Greet")
  (backward-char 3)
  (redisplay t))

(defun tfrp-edit ()
  "連續計時快捷鍵、名稱欄、送出與完成，保留各段明細。"
  (let ((start (tfrp-stamp)))
    (execute-kbd-macro (kbd "S-<f6>"))
    (unless (and tfrp-field (traceforge-rename-active-p) (frame-parent))
      (error "改名欄沒有開啟 %s" (current-message)))
    (tfrp-painted "field" tfrp-field)
    (tfrp-command "typing" "Hello")
    (tfrp-command "enter" [return])
    (tfrp-wait (lambda () (not (traceforge-rename-active-p))))
    (tfrp-painted "total" start)
    (unless (equal tfrp-counts (cons tfrp-count (* 3 tfrp-count)))
      (error "改名數量不符 %S %s" tfrp-counts (current-message)))))

(defun tfrp-measure (action)
  "只在工作台動作 ACTION 的執行期間取樣。"
  (setq tfrp-last (tfrp-stamp))
  (let ((timer (run-at-time 0.01 0.01 #'tfrp-tick)))
    (unwind-protect (funcall action)
      (cancel-timer timer)
      (tfrp-tick))))

(defun tfrp-cycle ()
  "各動作完成就核對結果，最後一次復原用於還原下輪起點。"
  (tfrp-position)
  (tfrp-measure #'tfrp-edit)
  (tfrp-check tfrp-count t)
  (tfrp-lazy)
  (dolist (step '(("undo" "C-z" nil) ("redo" "C-S-z" t) ("restore" "C-z" nil)))
    (tfrp-measure (lambda () (tfrp-command (car step) (kbd (cadr step)))))
    (tfrp-check tfrp-count (nth 2 step)))
  (tfrp-reset))

(defun tfrp-maxima ()
  "保留每種量測的最大值。外部等待與全程另列，不重複加總巢狀停頓。"
  (let ((values (list :pause 0.0)))
    (dolist (entry tfrp-samples values)
      (let* ((label (plist-get entry :name)) (ms (plist-get entry :ms))
             (key (intern (concat ":" label))))
        (setq values (plist-put values key (max (or (plist-get values key) 0) ms)))
        (unless (member label '("prepare" "query" "path" "total"))
          (setq values (plist-put values :pause (max (plist-get values :pause) ms))))))))

(defun tfrp-round ()
  "執行一輪，拒絕階段數、背景開檔或量測不完整的樣本。"
  (let (tfrp-samples tfrp-counts tfrp-opened tfrp-gap tfrp-key tfrp-field tfrp-rpc tfrp-path)
    (tfrp-cycle)
    (push tfrp-gap tfrp-samples)
    (unless (= (length tfrp-opened) (- tfrp-count tfrp-initial))
      (error "新開檔案數不符 %S" tfrp-opened))
    (pcase-dolist (`(,label . ,count)
                   '(("prepare" . 1) ("beforeRead" . 1) ("query" . 2)
                     ("path" . 2) ("reply" . 2) ("apply" . 1)))
      (unless (= count (cl-count label tfrp-samples :key (lambda (x) (plist-get x :name)) :test #'equal))
        (error "階段 %s 次數不符" label)))
    (let ((values (tfrp-maxima)))
      (unless (plist-get values :advance) (error "未取得背景準備時間"))
      (list :maxima values :events (vconcat (nreverse tfrp-samples))))))

(defun tfrp-run ()
  "核對隔離專案與啟動方式，保存冷啟動一次、同程序重複四次。"
  (setq tfrp-source (window-buffer (selected-window)))
  (set-buffer tfrp-source)
  (unless (and (display-graphic-p) (traceforge-trust-ui-session)
               (file-equal-p (traceforge-workbench-root) tfrp-root)
               (file-equal-p buffer-file-name (expand-file-name "file00.go" tfrp-root))
               (not (featurep 'traceforge-rename)))
    (error "隔離專案或改名初始狀態不符"))
  (tfrp-core)
  (setq tfrp-originals
        (mapcar (lambda (file) (cons file (tfrp-read-file file)))
                (directory-files tfrp-root t (rx bos "file" digit digit ".go" eos))))
  (unless (= tfrp-count (length tfrp-originals)) (error "樣本文件數不符"))
  (tfrp-preopen)
  (tfrp-observe)
  (let (rows)
    (dotimes (n 5)
      (push (tfrp-round) rows)
      (write-region (json-encode (car rows)) nil (expand-file-name (format "%d.json" n) tfrp-base) nil 'silent))
    (list :rows (vconcat (nreverse rows)))))

(defun tfrp-main ()
  "保存結果或錯誤並結束本次量測程序。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (result (condition-case err (tfrp-run)
                   ((error quit) (list :error (error-message-string err))))))
    (write-region (json-encode result) nil (expand-file-name "samples.json" tfrp-base) nil 'silent)
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (expand-file-name "messages.txt" tfrp-base) nil 'silent))
    (traceforge-lsp-mode -1)
    (kill-emacs (if (plist-get result :error) 1 0))))

(add-hook 'window-setup-hook #'tfrp-main 95)
;;; benchmark-rename.el ends here
