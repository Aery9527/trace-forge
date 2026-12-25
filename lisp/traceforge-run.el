;;; traceforge-run.el --- Run 工具窗與執行控制 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'traceforge-actions)
(require 'traceforge-editing)
(require 'traceforge-popup)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-run-directory nil "工作台提供的 Lisp 原始碼目錄。")
(defvar traceforge-run-mode)
(declare-function traceforge-find-window-rerun-here "traceforge-find-window" ())
(declare-function traceforge-run-go-configuration "traceforge-run-go" (root file))
(declare-function traceforge-run-java-configuration "traceforge-run-java" (root file))
(declare-function traceforge-run-python-configuration "traceforge-run-python" (root file))
(declare-function traceforge-run-console-prepare "traceforge-run-console" (config source))
(declare-function traceforge-run-console-start "traceforge-run-console" (request callback))
(declare-function traceforge-run-console-stop "traceforge-run-console" ())
(declare-function traceforge-run-console-live-p "traceforge-run-console" ())
(declare-function traceforge-run-view-empty "traceforge-run-view" (notify))
(declare-function traceforge-run-view-attach "traceforge-run-view" (name notify))
(declare-function traceforge-run-view-refresh "traceforge-run-view" ())

(declare-function traceforge-java-lsp-maven-context "traceforge-java-lsp" ())
(declare-function traceforge-maven-confirm-run "traceforge-maven" (info reply))
(declare-function traceforge-maven-prepare-start "traceforge-maven-prepare" (ask callback))
(declare-function traceforge-maven-prepare-cancel "traceforge-maven-prepare" (job))
(declare-function traceforge-maven-prepare-reset "traceforge-maven-prepare" ())

(cl-defstruct (traceforge-run-plan (:constructor traceforge-run--plan))
  "一次執行要求。MAVEN 是預檢時的來源分頁與服務，純 Java 等其他設定為 nil。"
  root token file maven job timer remove-progress)

(defvar traceforge-run--preparing nil "尚在準備或等待顯示的 Maven 執行要求。")
(defconst traceforge-run--wait 0.2 "其他視窗仍在操作時重查的間隔秒數。")
(defconst traceforge-run--stop-id "Stop" "停止程序或取消準備的動作。")
(defconst traceforge-run--preparation "正在準備 Maven 執行" "準備期間的固定提示。")
(defconst traceforge-run--building "正在同步並建置 Maven" "等待同步與建置的提示。")
(defconst traceforge-run--changed "Java 分頁或服務已變更，請重新執行" "預檢後可能已變更專案。")


(defconst traceforge-run--id "ActivateRunToolWindow" "下方工具窗識別碼。")
(defvar traceforge-run--registered nil "本模式已登記的動作，最後登記者在前。")
(defvar traceforge-run--buffer nil "目前的執行分頁或操作提示。")
(defvar traceforge-run--file nil "目前分頁的檔案，空窗時為 nil。")
(defvar-local traceforge-run--name nil "這個執行分頁的完整名稱。")
(defvar-local traceforge-run--cleanup nil "這個執行分頁在程序停止後須呼叫的清理函式。")
(defvar traceforge-run--last nil "本次信任期間上次成功啟動的檔案。")
(defvar traceforge-run--token nil "執行記憶所屬的信任期間。")
(defvar traceforge-run--pending nil "確認後要繼續的操作。")
(defvar traceforge-run--frame nil "目前的確認窗。")
(defvar traceforge-run--timer nil "程序於確認期間結束時，在通知外繼續操作的計時器。")
(defvar traceforge-run--busy nil "目前操作尚未完成，禁止重入。")

(defun traceforge-run--load (feature entry)
  "向工作台指定目錄載入 FEATURE，確認 ENTRY 定義於預期檔案。"
  (unless (and (stringp traceforge-run-directory) (file-name-absolute-p traceforge-run-directory))
    (user-error "未指定執行模組來源目錄"))
  (let* ((native-comp-jit-compilation nil)
         (file (expand-file-name (concat (symbol-name feature) ".el") traceforge-run-directory)))
    (unless (file-regular-p file) (user-error "找不到執行模組 %s" file))
    (require feature file)
    (unless (file-equal-p file (symbol-file entry 'defun))
      (user-error "執行模組來源不符 %s" file))))

(defun traceforge-run--running ()
  "目前分頁是否仍在執行。"
  (and traceforge-run--file (buffer-live-p traceforge-run--buffer)
       (with-current-buffer traceforge-run--buffer (traceforge-run-console-live-p))))

(defun traceforge-run--finish-plan (plan)
  "只有 PLAN 仍是目前工作時才解除，並移除該工作的進度。"
  (when (eq plan traceforge-run--preparing)
    (setq traceforge-run--preparing nil)
    (when-let* ((remove (traceforge-run-plan-remove-progress plan))) (funcall remove))
    t))

(defun traceforge-run--withdraw ()
  "先解除目前的 Maven 要求，再撤回在途工作，保留舊程序。"
  (when-let* ((plan traceforge-run--preparing))
    (traceforge-run--finish-plan plan)
    (when-let* ((timer (traceforge-run-plan-timer plan))) (cancel-timer timer))
    (when-let* ((job (traceforge-run-plan-job plan)))
      (save-current-buffer (traceforge-maven-prepare-cancel job)))))

(defun traceforge-run--reset-permit ()
  "清除本次信任期間的許可，不因此載入 Maven。"
  (when (featurep 'traceforge-maven-prepare) (traceforge-maven-prepare-reset)))

(defun traceforge-run--owns-p (token)
  "判斷 TOKEN 是否屬於目前或準備中的執行工作。"
  (and token (or (eq token traceforge-run--token)
                 (and traceforge-run--preparing (eq token (traceforge-run-plan-token traceforge-run--preparing))))))


(defun traceforge-run--cancel ()
  "先清除待辦操作，避免關窗時把撤回當成使用者回應。"
  (let ((frame traceforge-run--frame))
    (setq traceforge-run--pending nil traceforge-run--frame nil)
    (when traceforge-run--timer (cancel-timer traceforge-run--timer))
    (setq traceforge-run--timer nil)
    ;; 還原彈窗焦點可能切換緩衝區，後續刪除掛鉤仍須在原分頁執行。
    (when frame (save-current-buffer (traceforge-popup-close frame)))))

(defun traceforge-run--killed ()
  "外部刪除分頁時撤回確認，不遺失上次執行的記憶。"
  (when (eq traceforge-run--buffer (current-buffer))
    (setq traceforge-run--buffer nil traceforge-run--file nil)
    (traceforge-run--withdraw)
    (traceforge-run--cancel)))

(defun traceforge-run--close ()
  "關閉本工具的內容，保留最後成功啟動的檔案。"
  (traceforge-run--withdraw)
  (traceforge-run--cancel)
  (let ((old traceforge-run--buffer))
    (setq traceforge-run--buffer nil traceforge-run--file nil)
    (unwind-protect
        (traceforge-workbench-hide-bottom traceforge-run--id)
      (when (buffer-live-p old) (kill-buffer old)))))

(defun traceforge-run--clear ()
  "撤銷本次信任期間所有執行內容。"
  (traceforge-run--withdraw)
  (traceforge-run--reset-permit)
  (setq traceforge-run--last nil traceforge-run--token nil)
  (traceforge-run--close))

(defun traceforge-run--recheck ()
  "工作台切換信任期間時立即清理，包含尚未啟動的工作。"
  (let ((current (traceforge-trust-ui-session))
        (pending (and traceforge-run--preparing (traceforge-run-plan-token traceforge-run--preparing))))
    (cond
     ((or (and traceforge-run--token (not (eq current traceforge-run--token)))
          (and pending (not (eq current pending))))
      (traceforge-run--clear))
     ((not (or pending traceforge-run--token)) (traceforge-run--reset-permit)))))

(defun traceforge-run--authorize (root token)
  "只允許操作開始時的專案 ROOT 和信任期間 TOKEN。"
  (unless (and traceforge-run-mode root token
               (equal root (traceforge-workbench-root))
               (eq token (traceforge-trust-ui-session))
               (eq 'trusted (car (traceforge-trust-choice root))))
    ;; 首次建置失敗後還沒有分頁，但可能已核准建置。不可重設其他工作正在使用的許可。
    (cond
     ((traceforge-run--owns-p token) (traceforge-run--clear))
     ((not traceforge-run--preparing) (traceforge-run--reset-permit)))
    (user-error "請先信任目前專案再執行程式")))

(defun traceforge-run--continue (owner action)
  "確認 OWNER 仍是本次執行分頁，在結束通知之外呼叫 ACTION。"
  (setq traceforge-run--timer nil)
  (when (and (eq owner traceforge-run--buffer) (buffer-live-p owner))
    (condition-case err
        (funcall action)
      ((error quit) (message "無法繼續執行。%s" (error-message-string err))))))

(defun traceforge-run--clean ()
  "程序停止後釋放本分頁的產物，重複通知不重複清理。"
  (when-let* ((cleanup traceforge-run--cleanup))
    (setq traceforge-run--cleanup nil)
    (funcall cleanup)))

(defun traceforge-run--ended (owner)
  "清理通知所屬的 OWNER，只為目前分頁更新介面及安排續行。"
  (when (buffer-live-p owner)
    (with-current-buffer owner (traceforge-run--clean)))
  (when (and (eq owner traceforge-run--buffer) (buffer-live-p owner))
    (with-current-buffer owner (traceforge-run-view-refresh))
    (when-let* ((action traceforge-run--pending))
      (traceforge-run--cancel)
      (setq traceforge-run--timer (run-at-time 0 nil #'traceforge-run--continue owner action)))))

(defun traceforge-run--reply (action accepted)
  "只對目前的 ACTION 處理 ACCEPTED 回應。"
  (when (eq action traceforge-run--pending)
    (setq traceforge-run--pending nil traceforge-run--frame nil)
    (when accepted (funcall action))))

(defconst traceforge-run--label-width 16 "確認窗內的名稱欄數上限。")

(defun traceforge-run--short (name)
  "將 NAME 限制在確認窗的可用欄數內。"
  (truncate-string-to-width name traceforge-run--label-width nil nil "…"))

(defun traceforge-run--item (file)
  "以 Go 套件目錄或來源檔完整路徑識別 FILE 的執行項目。"
  (if (string-suffix-p ".go" file) (file-name-directory file) file))

(defun traceforge-run--relative (file)
  "在同名項目間用專案相對路徑識別 FILE。"
  (let* ((item (traceforge-run--item file))
         (path (file-relative-name item (traceforge-workbench-root))))
    (if (directory-name-p item)
        (concat "go build " (directory-file-name path))
      path)))

(defun traceforge-run--names (target)
  "取得目前分頁及 TARGET 的簡短名稱。TARGET 為檔案與名稱配對，未替換時為 nil。"
  (let ((old (buffer-local-value 'traceforge-run--name traceforge-run--buffer))
        (new (cdr target)))
    (when (and target (string-equal-ignore-case old new))
      (setq old (traceforge-run--relative traceforge-run--file)
            new (traceforge-run--relative (car target))))
    (when (and new (string-equal-ignore-case (traceforge-run--short old) (traceforge-run--short new)))
      (let* ((diff (compare-strings old nil nil new nil nil t))
             (offset (if (integerp diff) (max 0 (- (abs diff) 4)) 0)))
        (setq old (concat "…" (substring old offset))
              new (concat "…" (substring new offset)))))
    (cons (traceforge-run--short old) (and new (traceforge-run--short new)))))

(defun traceforge-run--question (kind target)
  "依 KIND 和 TARGET 建立標題、訊息和按鈕。"
  (pcase-let* ((`(,old . ,new) (traceforge-run--names (and (eq kind 'replace) target)))
               (title (format "Process '%s' Is Running" old)))
    (pcase kind
      ('close (list title (format "Do you want to terminate the process '%s'?" old) "Terminate"))
      ('replace (list title (format "Stop the current process and run '%s'?" new) "Stop and Run"))
      (_ (list title (format "'%s' is not allowed to run in parallel.\nWould you like to stop the running one?" old)
               "Stop and Rerun")))))

(defun traceforge-run--ask (kind target action)
  "依 KIND 詢問是否停止舊程序，確認時才為 TARGET 執行 ACTION。"
  (pcase-let* ((`(,title ,text ,button) (traceforge-run--question kind target))
               (options (list :accept button :cancel "Cancel" :default (if (eq kind 'replace) 'cancel 'accept)
                              :callback (lambda (answer) (traceforge-run--reply action answer))))
               (frame nil))
    (setq traceforge-run--pending action)
    (unwind-protect
        (progn
          (setq frame (traceforge-popup-confirm title text options))
          (if (eq traceforge-run--pending action)
              (setq traceforge-run--frame frame)
            (traceforge-popup-close frame)))
      (unless frame (setq traceforge-run--pending nil)))))

(defun traceforge-run--stop-process ()
  "停止目前程序，保留分頁。"
  (when (traceforge-run--running)
    (traceforge-run--cancel)
    (with-current-buffer traceforge-run--buffer
      (traceforge-run-console-stop)
      (traceforge-run--clean)
      (traceforge-run-view-refresh))))

(defun traceforge-run--cancel-plan (plan)
  "只撤回 PLAN，不得停止目前程序或其他工作。"
  (when (eq plan traceforge-run--preparing)
    (traceforge-run--withdraw)
    (message "已取消 Maven 執行準備")))

(defun traceforge-run-stop ()
  "取消準備中的 Maven 執行，沒有準備工作時停止目前程序。"
  (interactive)
  (if traceforge-run--preparing
      (traceforge-run--cancel-plan traceforge-run--preparing)
    (traceforge-run--stop-process)))

(defun traceforge-run--notify (event)
  "只處理目前分頁的 EVENT。"
  (when (eq (current-buffer) traceforge-run--buffer)
    (pcase event
      ('focus (traceforge-workbench-focus))
      ('hide (traceforge-workbench-hide-bottom traceforge-run--id))
      ('stop (traceforge-run--stop-process))
      ('rerun (traceforge-run-rerun))
      ('close (traceforge-run--withdraw)
              (if (traceforge-run--running)
                  (traceforge-run--ask 'close nil #'traceforge-run--close)
                (traceforge-run--close))))))

(defun traceforge-run--empty ()
  "建立獨立的操作提示，不載入主控台或執行設定。"
  (traceforge-run--load 'traceforge-run-view 'traceforge-run-view-empty)
  (let ((buffer (generate-new-buffer " *Run*")))
    (unwind-protect
        (with-current-buffer buffer
          (traceforge-run-view-empty #'traceforge-run--notify)
          (add-hook 'kill-buffer-hook #'traceforge-run--killed nil t)
          (setq traceforge-run--buffer buffer))
      (unless (eq buffer traceforge-run--buffer) (kill-buffer buffer)))))

(defun traceforge-run-toggle ()
  "聚焦或收合 Run，沒有結果時顯示提示。"
  (interactive)
  (when traceforge-run--token
    (traceforge-run--authorize (traceforge-workbench-root) traceforge-run--token))
  (unless (buffer-live-p traceforge-run--buffer) (traceforge-run--empty))
  (traceforge-workbench-toggle-bottom traceforge-run--id traceforge-run--buffer))

(defun traceforge-run--configuration (root file)
  "取得 ROOT 內 FILE 的執行設定。"
  (cond
   ((and (stringp file) (string-suffix-p ".py" file t))
    (traceforge-run--load 'traceforge-run-python 'traceforge-run-python-configuration)
    (plist-put (traceforge-run-python-configuration root file) :name (file-name-base file)))
   ((and (stringp file) (string-suffix-p ".go" file))
    (traceforge-run--load 'traceforge-run-go 'traceforge-run-go-configuration)
    (traceforge-run-go-configuration root file))
   ((and (stringp file) (string-suffix-p ".java" file))
    (traceforge-run--load 'traceforge-run-java 'traceforge-run-java-configuration)
    (traceforge-run-java-configuration root file))
   (t (user-error "請在編輯區開啟專案內的 Python、Go 或純 Java 檔案"))))

(defun traceforge-run--release (config)
  "釋放尚未交由分頁管理的 CONFIG。"
  (when-let* ((cleanup (plist-get config :cleanup)))
    (funcall cleanup)))

(defun traceforge-run--target (root file)
  "預檢 ROOT 內的 FILE，只保留檔案和顯示名稱。"
  (let ((config (traceforge-run--configuration root file)))
    (unwind-protect
        (cons file (plist-get config :name))
      (traceforge-run--release config))))

(defun traceforge-run--source (file)
  "尋找 FILE 仍開啟的 Java 分頁，允許背景分頁與不同的路徑大小寫。"
  (seq-find (lambda (buffer)
              (with-current-buffer buffer
                (and (eq major-mode 'java-mode) buffer-file-name
                     (string-equal-ignore-case buffer-file-name file))))
            (traceforge-workbench-tabs)))

(defun traceforge-run--maven (root file)
  "只對 ROOT 內已載入的 Maven 文件 FILE 取得來源及服務，不自動匯入。"
  (when (and (stringp file) (string-suffix-p ".java" file))
    (let* ((source (and (featurep 'traceforge-java-lsp) (traceforge-run--source file)))
           (context (and source (with-current-buffer source (traceforge-java-lsp-maven-context)))))
      (cond
       ((stringp context) (user-error "%s" context))
       ((and context (featurep 'traceforge-maven)) (cons source (plist-get context :server)))
       ((or context (file-exists-p (expand-file-name "pom.xml" root)))
        (user-error "專案含 pom.xml，請先開啟 Java 檔案並執行 Load Maven Project，載入完成後再執行。"))))))

(defun traceforge-run--save (plan)
  "按 PLAN 的信任期間儲存全部文件，再確認原預檢結果仍然適用。"
  (let ((root (traceforge-run-plan-root plan)) (token (traceforge-run-plan-token plan))
        (previous (traceforge-run-plan-maven plan)))
    (traceforge-run--authorize root token)
    (traceforge-editing-save-all)
    (traceforge-run--authorize root token)
    (let ((current (traceforge-run--maven root (traceforge-run-plan-file plan))))
      (unless (and (eq (car previous) (car current)) (eq (cdr previous) (cdr current)))
        (user-error "%s" traceforge-run--changed)))))

(defun traceforge-run--console (plan config)
  "準備 PLAN 的主控台，未能交付時直接釋放 CONFIG。"
  (let (request)
    (unwind-protect
        (progn
          (traceforge-run--load 'traceforge-run-console 'traceforge-run-console-live-p)
          (traceforge-run--load 'traceforge-run-view 'traceforge-run-view-empty)
          (let ((console (traceforge-run-console-prepare config traceforge-run-directory)))
            (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
            (setq request (list :console console :name (plist-get config :name)
                                :cleanup (plist-get config :cleanup)))))
      (unless request (traceforge-run--release config)))))

(defun traceforge-run--attach (request)
  "在目前分頁啟動 REQUEST，主控台建立後由分頁負責清理。"
  (let ((owner (current-buffer)))
    (traceforge-run-console-start (plist-get request :console)
                                  (lambda (_code _reason) (traceforge-run--ended owner)))
    (setq traceforge-run--name (plist-get request :name)
          traceforge-run--cleanup (plist-get request :cleanup))
    (plist-put request :cleanup nil)
    (add-hook 'kill-buffer-hook #'traceforge-run--clean 90 t)
    (traceforge-run-view-attach traceforge-run--name #'traceforge-run--notify)
    (add-hook 'kill-buffer-hook #'traceforge-run--killed nil t)))

(defun traceforge-run--open (request file token)
  "以 REQUEST 建立 FILE 的主控台，成功顯示後才更新 TOKEN 和執行記憶。"
  (let ((old traceforge-run--buffer) (next (generate-new-buffer (format " *Run: %s*" (plist-get request :name)))))
    (unwind-protect
        (progn
          (with-current-buffer next (traceforge-run--attach request))
          (traceforge-workbench-show-bottom traceforge-run--id next)
          (traceforge-run--authorize (traceforge-workbench-root) token)
          (setq traceforge-run--buffer next traceforge-run--file file
                traceforge-run--last file traceforge-run--token token)
          (when (buffer-live-p old) (kill-buffer old)))
      (unless (eq traceforge-run--buffer next)
        (when (buffer-live-p next) (kill-buffer next))))))

(defun traceforge-run--restore (token)
  "啟動失敗時在有效的 TOKEN 期間重新顯示舊結果或操作提示。"
  (when (and traceforge-run-mode (eq token (traceforge-trust-ui-session)))
    (unless (buffer-live-p traceforge-run--buffer) (traceforge-run--empty))
    (traceforge-workbench-show-bottom traceforge-run--id traceforge-run--buffer)))

(defun traceforge-run--replace (plan request origin)
  "啟動 PLAN 的 REQUEST，失敗時還原結果。儘量保留 ORIGIN 的焦點。"
  (let ((token (traceforge-run-plan-token plan)))
    (unwind-protect
        (condition-case err
            (progn
              (traceforge-run--stop-process)
              (traceforge-run--open request (traceforge-run-plan-file plan) token))
          ((error quit)
           (traceforge-run--restore token)
           (signal (car err) (cdr err))))
      (traceforge-run--release request)
      (if (window-live-p origin)
          (select-window origin)
        (when (traceforge-workbench-editor-window) (traceforge-workbench-focus))))))

(defun traceforge-run--progress (text)
  "在準備提示 TEXT 之後列出當前的取消鍵或動作。"
  (if-let* ((key (car (traceforge-actions-keys traceforge-run--stop-id))))
      (message "%s，按 %s 取消" text (traceforge-actions-key-name key))
    (message "%s，可執行 Stop 取消" text)))

(defun traceforge-run--permission (plan info reply)
  "為 PLAN 顯示 INFO，只有仍在準備同一項目時才答覆 REPLY。"
  (when (eq plan traceforge-run--preparing)
    (traceforge-maven-confirm-run
     info (lambda (accepted)
            (when (eq plan traceforge-run--preparing)
              (when accepted (traceforge-run--progress traceforge-run--building))
              (funcall reply accepted))))))

(defun traceforge-run--ready (plan config)
  "核對 PLAN 的授權、CONFIG 的封包及啟動條件後，才可停止舊程序。"
  (let ((traceforge-run--busy t) (origin (selected-window)))
    (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
    (let ((request (traceforge-run--console plan config)))
      (unless (funcall (plist-get config :validate)) (user-error "Maven 啟動檢查失敗"))
      (when (traceforge-run--finish-plan plan)
        (traceforge-run--replace plan request origin)))))

(defun traceforge-run--resume (plan config)
  "在通知外啟動 PLAN 的 CONFIG，使用者仍在操作彈窗時再等候。"
  (when (eq plan traceforge-run--preparing)
    (setf (traceforge-run-plan-timer plan) nil)
    (condition-case err
        (if (or (active-minibuffer-window)
                (not (eq (selected-frame) (window-frame (traceforge-workbench-editor-window)))))
            (setf (traceforge-run-plan-timer plan)
                  (run-at-time traceforge-run--wait nil #'traceforge-run--resume plan config))
          (traceforge-run--ready plan config))
      ((error quit)
       (traceforge-run--finish-plan plan)
       (message "無法啟動 Maven 程式。%s" (error-message-string err))))))

(defun traceforge-run--prepared (plan config reason)
  "只接收目前 PLAN 的 CONFIG 或失敗原因 REASON。"
  (when (eq plan traceforge-run--preparing)
    (setf (traceforge-run-plan-job plan) nil)
    (if reason
        (progn (traceforge-run--finish-plan plan) (message "%s" reason))
      (setf (traceforge-run-plan-timer plan)
            (run-at-time 0 nil #'traceforge-run--resume plan config)))))

(defun traceforge-run--build (plan)
  "在 PLAN 原分頁發起 Maven 準備。同步答覆與撤回都不得遺留工作。"
  (traceforge-run--load 'traceforge-run-java 'traceforge-run-java-configuration)
  (traceforge-run--load 'traceforge-maven-paths 'traceforge-maven-paths-resolve)
  (traceforge-run--load 'traceforge-maven-requests 'traceforge-maven-requests-read)
  (traceforge-run--load 'traceforge-maven-prepare 'traceforge-maven-prepare-start)
  (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
  (traceforge-run--progress traceforge-run--building)
  (setq traceforge-run--preparing plan)
  (let (answered job)
    (unwind-protect
        (with-current-buffer (car (traceforge-run-plan-maven plan))
          (setf (traceforge-run-plan-remove-progress plan)
                (traceforge-workbench-progress (concat traceforge-run--preparation "…")
                                               (lambda () (traceforge-run--cancel-plan plan))))
          (setq job
                (traceforge-maven-prepare-start
                 (lambda (info reply) (traceforge-run--permission plan info reply))
                 (lambda (config reason)
                   (unless answered
                     (setq answered t)
                     (traceforge-run--prepared plan config reason))))))
      (cond
       (answered nil)
       ((not (eq plan traceforge-run--preparing)) (when job (traceforge-maven-prepare-cancel job)))
       (job (setf (traceforge-run-plan-job plan) job))
       (t (traceforge-run--finish-plan plan))))))

(defun traceforge-run--launch (plan)
  "儲存後執行 PLAN，只有 Maven 使用非同步準備。"
  (let ((traceforge-run--busy t) (origin (selected-window)))
    (traceforge-run--save plan)
    (if (traceforge-run-plan-maven plan)
        (traceforge-run--build plan)
      (let ((config (traceforge-run--configuration (traceforge-run-plan-root plan)
                                                   (traceforge-run-plan-file plan))))
        (traceforge-run--replace plan (traceforge-run--console plan config) origin)))))

(defun traceforge-run--select (file rerun)
  "預檢 FILE，RERUN 可略過停止舊程序的詢問。"
  (let* ((traceforge-run--busy t)
         (root (traceforge-workbench-root)) (token (traceforge-trust-ui-session)))
    (traceforge-run--authorize root token)
    (let* ((maven (traceforge-run--maven root file))
           (plan (traceforge-run--plan :root root :token token :file file :maven maven))
           (target (if maven (cons file (file-name-base file)) (traceforge-run--target root file)))
           (launch (lambda () (traceforge-run--launch plan))))
      (if (and (not rerun) (traceforge-run--running))
          (let ((same (string-equal-ignore-case (traceforge-run--item traceforge-run--file)
                                                (traceforge-run--item file))))
            (traceforge-run--ask (if same 'same 'replace) target launch))
        (funcall launch)))))

(defun traceforge-run--request (file rerun)
  "執行 FILE。RERUN 表示重用目前分頁，可直接替換。"
  (cond
   (traceforge-run--preparing (traceforge-run--progress traceforge-run--preparation))
   ((not (or traceforge-run--busy traceforge-run--pending traceforge-run--timer))
    (traceforge-run--select file rerun))))

(defun traceforge-run--current ()
  "取得中央編輯區的檔案名稱，無檔案時為 nil。"
  (when-let* ((editor (traceforge-workbench-editor-window)))
    (buffer-file-name (window-buffer editor))))

(defun traceforge-run-start ()
  "執行上次成功啟動的檔案，首次使用中央編輯區檔案。"
  (interactive)
  (traceforge-run--request (or traceforge-run--last (traceforge-run--current)) nil))

(defun traceforge-run-current ()
  "執行目前編輯的檔案。"
  (interactive)
  (traceforge-run--request (traceforge-run--current) nil))

(defun traceforge-run-rerun ()
  "在 Find 工具窗內重查，其他位置重跑目前執行分頁的檔案。"
  (interactive)
  (unless (and (fboundp 'traceforge-find-window-rerun-here)
               (traceforge-find-window-rerun-here))
    (unless (or traceforge-run--file traceforge-run--preparing) (user-error "目前沒有可重跑的分頁"))
    (traceforge-run--request traceforge-run--file t)))

(defconst traceforge-run--actions
  `(("Run" traceforge-run-start "S-<f10>" global)
    ("RunClass" traceforge-run-current "C-S-<f10>" editor)
    ("Rerun" traceforge-run-rerun "C-<f5>" global)
    (,traceforge-run--stop-id traceforge-run-stop "C-<f2>" global)
    (,traceforge-run--id traceforge-run-toggle "M-4" global))
  "執行動作、命令、預設鍵位及情境。")

(defun traceforge-run--shutdown ()
  "跟隨工作台停用本模式。"
  (traceforge-run-mode -1))

(defun traceforge-run--disable ()
  "撤回本模式已登記的項目並清理所有執行狀態。"
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-run--shutdown)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-run--recheck)
  (remove-hook 'kill-emacs-hook #'traceforge-run--clear)
  (traceforge-run--clear)
  (when (member traceforge-run--id traceforge-run--registered)
    (traceforge-workbench-unregister-bottom traceforge-run--id))
  (while traceforge-run--registered
    (traceforge-actions-unregister (car traceforge-run--registered))
    (pop traceforge-run--registered)))

(defun traceforge-run--enable ()
  "登記動作、工具入口與撤權監聽，失敗時撤銷本次登記。"
  (let (ready)
    (unwind-protect
        (progn
          (pcase-dolist (`(,id ,cmd ,key ,context) traceforge-run--actions)
            (traceforge-actions-register id cmd (list :context context :keys (list key)))
            (push id traceforge-run--registered))
          (traceforge-workbench-register-bottom traceforge-run--id "Run" "\ue768")
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-run--shutdown)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-run--recheck)
          (add-hook 'kill-emacs-hook #'traceforge-run--clear)
          (setq ready t))
      (unless ready
        (setq traceforge-run-mode nil)
        (traceforge-run--disable)))))

(define-minor-mode traceforge-run-mode
  "為工作台提供手動執行和 Run 工具窗。"
  :global t :group 'frames
  (if traceforge-run-mode
      (unless traceforge-run--registered (traceforge-run--enable))
    (traceforge-run--disable)))

(provide 'traceforge-run)
;;; traceforge-run.el ends here
