;;; traceforge-lsp.el --- 語言服務自動啟動 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(declare-function eglot-managed-p "eglot" ())
(declare-function eglot-current-server "eglot" ())

(defvar traceforge-lsp-auto-start t "在信任的工作台按需連線。請在啟用模式前設定。")
(defvar traceforge-lsp-directory nil "安裝端指定的語言模組原始碼目錄。")
(defvar traceforge-lsp--loaded nil "已從指定位置載入的語言。")
(defvar traceforge-lsp--timer nil "下一次處理分頁的計時器。")
(defvar traceforge-lsp-mode)
(defvar traceforge-lsp-state-hook nil "通知工作台重新核對分頁的服務狀態。")

(defun traceforge-lsp--notify (receiver)
  "通知 RECEIVER 重新核對狀態，失敗時讓其他接收者繼續。"
  (condition-case err
      (funcall receiver)
    ((error quit) (message "語言服務狀態通知失敗。%s" (error-message-string err))))
  nil)

(defun traceforge-lsp--state-changed ()
  "在狀態更新後通知接收者，不要求服務已接管文件。"
  (run-hook-wrapped 'traceforge-lsp-state-hook #'traceforge-lsp--notify))

(cl-defstruct traceforge-language
  "協調器辨識分頁與延後載入所需的固定規格，各欄皆必填。"
  label mode extensions missing files start stop server status hook)

(defconst traceforge-lsp--languages
  (list
   (make-traceforge-language
    :label "Go" :mode 'go-mode :extensions '("go")
    :missing "Go 編輯模式未啟用，請確認已安裝 go-mode"
    :files '("traceforge-go-workspace.el" "traceforge-go-lsp.el")
    :start 'traceforge-go-lsp-start :stop 'traceforge-go-lsp-stop
    :server 'traceforge-go-lsp-server :status 'traceforge-go-lsp-status
    :hook 'traceforge-go-lsp-state-hook)
   (make-traceforge-language
    :label "Python" :mode 'python-mode :extensions '("py" "pyi")
    :missing "Python 編輯模式未啟用"
    :files '("traceforge-python-workspace.el" "traceforge-python-lsp.el")
    :start 'traceforge-python-lsp-start :stop 'traceforge-python-lsp-stop
    :server 'traceforge-python-lsp-server :status 'traceforge-python-lsp-status
    :hook 'traceforge-python-lsp-state-hook)
   (make-traceforge-language
    :label "Java" :mode 'java-mode :extensions '("java")
    :missing "Java 編輯模式未啟用"
    :files '("traceforge-java-workspace.el" "traceforge-java-lsp.el" "traceforge-java-source.el")
    :start 'traceforge-java-lsp-start :stop 'traceforge-java-lsp-stop
    :server 'traceforge-java-lsp-server :status 'traceforge-java-lsp-status
    :hook 'traceforge-java-lsp-state-hook))
  "支援的來源檔與各語言公開介面。列出名稱不會載入模組。")

(defvar native-comp-jit-compilation)
(defvar traceforge-lsp--loading nil "正在載入模組或套件時，延後其他計時器的載入要求。")

(defconst traceforge-lsp--delay 0.2 "等候編輯分頁穩定的秒數。")
(defconst traceforge-lsp--interval 0.5 "處理其他未儲存分頁前等候的秒數。")
(defvar traceforge-lsp--round nil "本輪檢查的識別子，停用時為 nil。")
(defvar traceforge-lsp--failed nil "本輪因載入失敗而停用的語言。")
(defvar traceforge-lsp--shown nil "上次觀察到的編輯區文件。")
(defvar-local traceforge-lsp--checked nil "已要求服務的輪次與檔名。")

(defun traceforge-lsp--language (file)
  "僅依 FILE 最後一個副檔名取得語言規格。"
  (when-let* (((stringp file))
              ((not (directory-name-p file)))
              (extension (file-name-extension file)))
    (let ((key (downcase extension)))
      (seq-find (lambda (lang) (member key (traceforge-language-extensions lang)))
                traceforge-lsp--languages))))

(defun traceforge-lsp-source-p (file)
  "判斷 FILE 是否為支援的來源檔，不載入語言模組或查詢磁碟。"
  (and (traceforge-lsp--language file) t))

(defun traceforge-lsp--load (&optional language)
  "從指定位置載入 LANGUAGE，省略時依目前文件決定。"
  (when-let* ((lang (or language (traceforge-lsp--language buffer-file-name))))
    (or (memq lang traceforge-lsp--loaded)
        (traceforge-lsp--load-files lang))))

(defun traceforge-lsp--load-files (lang)
  "只有 LANG 的模組全部載入後才登記為可用。"
  (let ((native-comp-jit-compilation nil)
        (traceforge-lsp--loading t)
        (directory traceforge-lsp-directory))
    (unless (and (stringp directory) (file-name-absolute-p directory))
      (user-error "未指定語言服務模組目錄"))
    (dolist (name (traceforge-language-files lang))
      (load (expand-file-name name directory) nil t t))
    (push lang traceforge-lsp--loaded)))

(defun traceforge-lsp--current ()
  "取得目前編輯區顯示的緩衝區。"
  (when-let* ((window (traceforge-workbench-editor-window)))
    (window-buffer window)))

(defun traceforge-lsp--active-p ()
  "目前工作台是否允許自動連線。"
  (and traceforge-lsp--round traceforge-lsp-mode traceforge-lsp-auto-start
       (traceforge-trust-ui-session)))

(defun traceforge-lsp--inside-p ()
  "目前文件是否位於工作台專案目錄內，以相同前綴規則處理要求與查詢。"
  (let ((root (traceforge-workbench-root)))
    (and root buffer-file-name (string-prefix-p root buffer-file-name t))))

(defun traceforge-lsp--unchecked-p ()
  "回傳本輪尚未要求服務且可處理的專案內來源檔語言。"
  (when-let* ((lang (traceforge-lsp--language buffer-file-name)))
    (and (eq major-mode (traceforge-language-mode lang))
         (not (memq lang traceforge-lsp--failed))
         (not (and (eq traceforge-lsp--round (car traceforge-lsp--checked))
                   (equal buffer-file-name (cdr traceforge-lsp--checked))))
         (traceforge-lsp--inside-p)
         lang)))

(defun traceforge-lsp-server ()
  "取得目前分頁可用的語言服務或原因字串，不觸發載入、排程或連線。"
  (let* ((lang (traceforge-lsp--language buffer-file-name))
         (label (and lang (traceforge-language-label lang))))
    (cond
     ((not (and lang (memq (current-buffer) (traceforge-workbench-tabs))))
      "此文件不支援語言服務")
     ((not (eq major-mode (traceforge-language-mode lang))) (traceforge-language-missing lang))
     ((not (traceforge-lsp--inside-p)) (format "專案外的 %s 來源檔不支援語言服務" label))
     ((not (traceforge-trust-ui-session)) "工作台尚未信任此專案")
     ((not traceforge-lsp-mode) "語言服務未啟用")
     ((not traceforge-lsp-auto-start) "語言服務自動啟動已停用")
     ((memq lang traceforge-lsp--failed) (format "%s 語言服務載入失敗" label))
     ((or (not (memq lang traceforge-lsp--loaded)) (traceforge-lsp--unchecked-p))
      (format "%s 語言服務準備中" label))
     (t (funcall (traceforge-language-server lang))))))

(defun traceforge-lsp--candidates ()
  "列出應處理的分頁，優先考慮編輯區文件。"
  (let ((current (traceforge-lsp--current))
        (tabs (traceforge-workbench-tabs)))
    (when (memq current tabs)
      (setq tabs (cons current (remq current tabs))))
    (seq-filter (lambda (buffer)
                  (and (or (eq buffer current) (buffer-modified-p buffer))
                       (with-current-buffer buffer (traceforge-lsp--unchecked-p))))
                tabs)))

(defun traceforge-lsp--start (buffer lang)
  "完成載入後為仍有效的 BUFFER 提出一次 LANG 服務要求。"
  (when (and (traceforge-lsp--load lang) (traceforge-lsp--active-p)
             (memq buffer (traceforge-workbench-tabs)))
    (with-current-buffer buffer
      (when (eq lang (traceforge-lsp--unchecked-p))
        (setq traceforge-lsp--checked (cons traceforge-lsp--round buffer-file-name))
        (traceforge-lsp--request lang)))))

(defun traceforge-lsp--peer-p (buffer lang)
  "核對 BUFFER 是工作台專案內使用 LANG 主模式的分頁。"
  (and (memq buffer (traceforge-workbench-tabs))
       (with-current-buffer buffer
         (and (traceforge-lsp--inside-p)
              (eq lang (traceforge-lsp--language buffer-file-name))
              (eq major-mode (traceforge-language-mode lang))))))

(cl-defstruct traceforge-background
  "背景要求的原始分頁、連線與檢查記錄。"
  language                              ; 兩個分頁的語言規格及預期主模式。
  session                               ; 工作台的持續信任識別子。
  server                                ; 已接管來源的服務。
  origin                                ; 提出要求的分頁。
  source-check                          ; 來源的原始檢查記錄，含輪次及檔名。
  target                                ; 指定的背景分頁。
  target-check)                         ; 目標的原始檢查記錄，含輪次及檔名。

(defun traceforge-lsp-request-background (target)
  "要求 TARGET 加入目前分頁的語言服務，回傳供後續查詢的識別物件。
只有已取得服務的分頁可提出要求。呼叫端須自行限制等候時間。"
  (let ((server (traceforge-lsp-server))
        (lang (traceforge-lsp--language buffer-file-name))
        (session (traceforge-lsp--active-p))
        (source traceforge-lsp--checked))
    (when (or (not session) (not server) (stringp server))
      (user-error "請先確認來源分頁已有可用的語言服務"))
    (unless (and (not (eq target (current-buffer))) (traceforge-lsp--peer-p target lang))
      (user-error "請指定專案內同一語言的其他來源分頁"))
    (traceforge-lsp--start target lang)
    (make-traceforge-background
     :language lang :session session :server server
     :origin (current-buffer) :source-check source :target target
     :target-check (and (buffer-live-p target) (buffer-local-value 'traceforge-lsp--checked target)))))

(defun traceforge-lsp--same-check-p (buffer lang record)
  "只有 BUFFER 在本輪仍使用 LANG 且保有原檢查 RECORD 時才有效。"
  (and record (eq traceforge-lsp--round (car record))
       (traceforge-lsp--peer-p buffer lang)
       (eq record (buffer-local-value 'traceforge-lsp--checked buffer))
       (equal (cdr record) (buffer-file-name buffer))))

(defun traceforge-lsp--background-valid-p (request)
  "確認 REQUEST 仍屬原信任期間、兩份原檢查及原服務。"
  (let ((lang (traceforge-background-language request))
        (origin (traceforge-background-origin request)))
    (and (traceforge-background-session request)
         (eq (traceforge-background-session request) (traceforge-lsp--active-p))
         (traceforge-lsp--same-check-p origin lang (traceforge-background-source-check request))
         (traceforge-lsp--same-check-p (traceforge-background-target request) lang
                                        (traceforge-background-target-check request))
         (eq (traceforge-background-server request) (with-current-buffer origin (traceforge-lsp-server))))))

(defun traceforge-lsp--background-server (expected)
  "確認接管目前目標分頁的服務就是 EXPECTED，否則保留拒絕原因。"
  (let ((server (traceforge-lsp-server)))
    (cond ((eq server expected) 'ready)
          ((stringp server) server)
          (t "目標與來源未使用同一個語言服務"))))

(defun traceforge-lsp-background-state (request)
  "查詢背景要求 REQUEST，回傳 checking、ready 或原因字串。"
  (if (and (traceforge-background-p request) (traceforge-lsp--background-valid-p request))
      (with-current-buffer (traceforge-background-target request)
        (pcase (funcall (traceforge-language-status (traceforge-background-language request)))
          ('nil 'checking)
          ((and 'starting (guard (and (eglot-managed-p)
                                      (eq (eglot-current-server) (traceforge-background-server request)))))
           'checking)
          ('ready (traceforge-lsp--background-server (traceforge-background-server request)))
          ((and (pred stringp) reason) reason)
          (_ "目標正在連線或重新載入，無法確認為同一個語言服務")))
    "背景分頁的語言服務要求已失效"))

(defun traceforge-lsp--request (lang)
  "只為目前文件要求 LANG 服務，失敗時保留其他文件的排程。"
  (condition-case err
      (funcall (traceforge-language-start lang))
    (error (message "無法啟動 %s 語言服務。%s" (traceforge-language-label lang)
                    (error-message-string err))))
  (traceforge-lsp--state-changed))

(defvar traceforge-lsp--libraries '(ert diff-mode flymake eglot)
  "首次需要語言服務時依序載入的內建套件。")

(defun traceforge-lsp--require (library)
  "載入 LIBRARY 期間停用背景原生編譯。"
  (let ((native-comp-jit-compilation nil)
        (traceforge-lsp--loading t))
    (require library)))

(defun traceforge-lsp--preload ()
  "需要讓出事件迴圈時回傳非 nil。每次最多載入一個套件。"
  (or traceforge-lsp--loading
      (when-let* ((library (seq-find (lambda (item) (not (featurep item))) traceforge-lsp--libraries)))
        (traceforge-lsp--require library)
        t)))

(defun traceforge-lsp--continue ()
  "讓事件迴圈處理輸入，分頁仍有效時再繼續。"
  (when (and (not traceforge-lsp--timer) (traceforge-lsp--active-p))
    (setq traceforge-lsp--timer (run-at-time 0.03 nil #'traceforge-lsp--tick))))

(defun traceforge-lsp--step (buffer lang)
  "載入下一個內建套件或為 BUFFER 啟動 LANG，載入錯誤只停用該語言。"
  (condition-case err
      (if (traceforge-lsp--preload)
          (traceforge-lsp--continue)
        (traceforge-lsp--start buffer lang))
    (error
     (push lang traceforge-lsp--failed)
     (traceforge-lsp--state-changed)
     (message "無法載入 %s 語言服務。%s" (traceforge-language-label lang) (error-message-string err)))))

(defun traceforge-lsp--switched-p (buffer)
  "若編輯區已換成 BUFFER，重新等候分頁穩定並回傳 t。"
  (unless (eq buffer traceforge-lsp--shown)
    (setq traceforge-lsp--shown buffer)
    (traceforge-lsp--schedule)
    t))

(defun traceforge-lsp--tick ()
  "重新核對分頁，一次只載入一個內建套件或送出一項檢查。"
  (setq traceforge-lsp--timer nil)
  (let ((gc-cons-threshold (max gc-cons-threshold (* 8 1024 1024))))
    ;; 舊計時器可能比視窗的重繪通知先執行。
    (when-let* (((traceforge-lsp--active-p))
                ((not (traceforge-lsp--switched-p (traceforge-lsp--current))))
                (candidates (traceforge-lsp--candidates))
                (buffer (car candidates))
                (lang (with-current-buffer buffer (traceforge-lsp--unchecked-p))))
      (traceforge-lsp--step buffer lang)
      (when (and (cdr candidates) (not traceforge-lsp--timer) (traceforge-lsp--active-p))
        (setq traceforge-lsp--timer
              (run-at-time traceforge-lsp--interval nil #'traceforge-lsp--tick))))))

(defun traceforge-lsp--cancel ()
  "取消尚未送出的要求。"
  (when traceforge-lsp--timer
    (cancel-timer traceforge-lsp--timer)
    (setq traceforge-lsp--timer nil)))

(defun traceforge-lsp--schedule ()
  "合併相近的顯示與編輯事件。"
  (when (traceforge-lsp--active-p)
    (traceforge-lsp--cancel)
    (setq traceforge-lsp--timer (run-at-time traceforge-lsp--delay nil #'traceforge-lsp--tick))))

(defun traceforge-lsp--display (window)
  "重繪 WINDOW 前只核對編輯區，涵蓋兩次重繪間已切回原頁的情況。"
  (when (eq window (traceforge-workbench-editor-window))
    (traceforge-lsp--switched-p (window-buffer window))))

(defun traceforge-lsp--changed ()
  "重新載入或改變主模式後，只為工作台的分頁排程。"
  (when (and buffer-file-name (memq (current-buffer) (traceforge-workbench-tabs)))
    (traceforge-lsp--schedule)))

(defun traceforge-lsp--edit ()
  "首次改動待查文件時，排程檢查尚未儲存的分頁。"
  (when buffer-file-name
    (condition-case err
        (when (traceforge-lsp--unchecked-p) (traceforge-lsp--changed))
      (error (message "無法排定語言服務檢查。%s" (error-message-string err))))))

(defun traceforge-lsp--reset ()
  "放棄原來的排程，讓仍受信任的分頁重新要求服務。"
  (traceforge-lsp--cancel)
  (traceforge-lsp--cancel-preparation)
  (setq traceforge-lsp--round (make-symbol "lsp")
        traceforge-lsp--failed nil)
  (traceforge-lsp--state-changed)
  (traceforge-lsp--schedule))

(defun traceforge-lsp--renamed ()
  "改名可能停止同一模組的服務，重新檢查需要的分頁。"
  (when (memq (current-buffer) (traceforge-workbench-tabs))
    (traceforge-lsp--reset)))

(defun traceforge-lsp--stop-services (languages)
  "逐一停止 LANGUAGES，即使停止時出錯或取消也要處理其餘語言。"
  (when languages
    (unwind-protect
        (funcall (traceforge-language-stop (car languages)))
      (traceforge-lsp--stop-services (cdr languages)))))

(defun traceforge-lsp--trust ()
  "信任識別子或位置變更時，立即停止原服務再核對所有分頁。"
  (traceforge-lsp--cancel)
  (traceforge-lsp--cancel-preparation)
  (unwind-protect
      (traceforge-lsp--stop-services traceforge-lsp--loaded)
    (traceforge-lsp--reset)))

(defun traceforge-lsp--stop ()
  "在工作台停用前撤回服務。"
  (traceforge-lsp-mode -1))

(cl-defstruct traceforge-lsp-task
  "手動要求的原分頁及信任期間。只有非同步準備需要回呼及計時器。"
  buffer file round session language callback timer)

(defun traceforge-lsp--java (buffer)
  "取得仍可提出 Java 要求的 BUFFER 的語言規格。"
  (when (and (traceforge-lsp--active-p) (memq buffer (traceforge-workbench-tabs)))
    (with-current-buffer buffer
      (when-let* (((eq major-mode 'java-mode))
                  ((traceforge-lsp--inside-p))
                  (lang (traceforge-lsp--language buffer-file-name))
                  ((eq major-mode (traceforge-language-mode lang))))
        lang))))

(defun traceforge-lsp--task (buffer &optional callback)
  "核對 BUFFER 並保留本次要求的上下文和 CALLBACK。"
  (let ((lang (traceforge-lsp--java buffer)))
    (unless lang (user-error "請在已信任且啟用語言服務的專案中開啟 Java 來源檔"))
    (make-traceforge-lsp-task :buffer buffer :file (buffer-file-name buffer) :language lang
                              :round traceforge-lsp--round :session (traceforge-trust-ui-session)
                              :callback callback)))

(defvar traceforge-lsp--preparing nil "目前正在準備模組的手動要求。")

(defun traceforge-lsp--valid-p (task)
  "只有原分頁、路徑、信任期間及輪次都符合時才繼續 TASK。"
  (let ((buffer (traceforge-lsp-task-buffer task)))
    (and (eq traceforge-lsp--round (traceforge-lsp-task-round task))
         (eq (traceforge-trust-ui-session) (traceforge-lsp-task-session task))
         (eq (traceforge-lsp--java buffer) (traceforge-lsp-task-language task))
         (equal (buffer-file-name buffer) (traceforge-lsp-task-file task)))))

(defun traceforge-lsp--cancel-preparation ()
  "解除手動要求，不影響自動排程。"
  (when-let* ((task traceforge-lsp--preparing))
    (setq traceforge-lsp--preparing nil)
    (cancel-timer (traceforge-lsp-task-timer task))))

(defun traceforge-lsp--deliver (task)
  "先釋放等待位置，再於 TASK 原分頁內交付結果。"
  (when (eq task traceforge-lsp--preparing)
    (setq traceforge-lsp--preparing nil)
    (when (traceforge-lsp--valid-p task)
      (with-current-buffer (traceforge-lsp-task-buffer task)
        (funcall (traceforge-lsp-task-callback task))))))

(defun traceforge-lsp--prepare-error (task err)
  "只有 TASK 仍在載入時才將 ERR 記為模組載入失敗。"
  (if (not (eq task traceforge-lsp--preparing))
      (message "執行 Java 操作失敗。%s" (error-message-string err))
    (traceforge-lsp--cancel-preparation)
    (cl-pushnew (traceforge-lsp-task-language task) traceforge-lsp--failed)
    (traceforge-lsp--state-changed)
    (message "無法載入 Java 語言服務。%s" (error-message-string err))))

(defun traceforge-lsp--load-step (task)
  "為 TASK 載入一個套件，或在套件齊備後載入模組。"
  (let ((lang (traceforge-lsp-task-language task)))
    (if (traceforge-lsp--preload)
        (when (eq task traceforge-lsp--preparing)
          (setf (traceforge-lsp-task-timer task) (run-at-time 0.03 nil #'traceforge-lsp--prepare task)))
      (traceforge-lsp--load lang)
      (when (and (eq task traceforge-lsp--preparing) (memq lang traceforge-lsp--failed))
        (setq traceforge-lsp--failed (delq lang traceforge-lsp--failed))
        (traceforge-lsp--state-changed))
      (traceforge-lsp--deliver task))))

(defun traceforge-lsp--prepare (task)
  "只為仍有效的 TASK 準備模組。"
  (let ((gc-cons-threshold (max gc-cons-threshold (* 8 1024 1024))))
    (cond
     ((not (eq task traceforge-lsp--preparing)) nil)
     ((not (traceforge-lsp--valid-p task)) (traceforge-lsp--cancel-preparation))
     (t
      (condition-case err
          (traceforge-lsp--load-step task)
        ((error quit) (traceforge-lsp--prepare-error task err)))))))

(defun traceforge-lsp-prepare-java (buffer callback)
  "為 BUFFER 準備 Java 模組，再於原分頁執行 CALLBACK。"
  (unless (functionp callback) (user-error "請提供接收 Java 準備結果的函式"))
  (when traceforge-lsp--preparing (user-error "正在準備 Java 模組"))
  (let ((task (traceforge-lsp--task buffer callback)))
    (setf (traceforge-lsp-task-timer task) (run-at-time 0 nil #'traceforge-lsp--prepare task))
    (setq traceforge-lsp--preparing task))
  nil)

(defun traceforge-lsp--clear-language (lang)
  "清除所有 LANG 分頁的檢查記錄。"
  (dolist (tab (traceforge-workbench-tabs))
    (with-current-buffer tab
      (when (eq lang (traceforge-lsp--language buffer-file-name))
        (setq traceforge-lsp--checked nil)))))

(defun traceforge-lsp--stop-java (lang)
  "停止 LANG 後清除其分頁記錄。失敗時保留記錄並回傳 nil。"
  (condition-case err
      (progn
        (funcall (traceforge-language-stop lang))
        (traceforge-lsp--clear-language lang)
        t)
    ((error quit) (message "無法停止 Java 語言服務。%s" (error-message-string err)) nil)))

(defun traceforge-lsp-restart-java (buffer)
  "只重啟 Java，優先檢查 BUFFER。"
  (let* ((task (traceforge-lsp--task buffer))
         (lang (traceforge-lsp-task-language task)))
    (unless (memq lang traceforge-lsp--loaded) (user-error "請先準備 Java 模組"))
    (let ((stopped (traceforge-lsp--stop-java lang)))
      (traceforge-lsp--state-changed)
      (when (and stopped (traceforge-lsp--valid-p task))
        (traceforge-lsp--start buffer lang)
        (traceforge-lsp--schedule)))))

(defun traceforge-lsp--enable ()
  "以現有分頁與目前信任選擇開始第一輪檢查。"
  (setq traceforge-lsp--round (make-symbol "lsp")
        traceforge-lsp--failed nil
        traceforge-lsp--shown (traceforge-lsp--current))
  (add-hook 'pre-redisplay-functions #'traceforge-lsp--display)
  (add-hook 'first-change-hook #'traceforge-lsp--edit)
  (add-hook 'after-change-major-mode-hook #'traceforge-lsp--changed)
  (add-hook 'after-revert-hook #'traceforge-lsp--changed)
  (add-hook 'after-set-visited-file-name-hook #'traceforge-lsp--renamed)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-lsp--trust)
  (add-hook 'traceforge-trust-changed-hook #'traceforge-lsp--trust 90)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-lsp--stop -90)
  (dolist (lang traceforge-lsp--languages)
    (add-hook (traceforge-language-hook lang) #'traceforge-lsp--state-changed))
  (traceforge-lsp--state-changed)
  (traceforge-lsp--schedule))

(defun traceforge-lsp--disable ()
  "停止自動檢查與已載入的服務。"
  (setq traceforge-lsp--round nil traceforge-lsp--shown nil)
  (traceforge-lsp--cancel-preparation)
  (remove-hook 'pre-redisplay-functions #'traceforge-lsp--display)
  (remove-hook 'first-change-hook #'traceforge-lsp--edit)
  (remove-hook 'after-change-major-mode-hook #'traceforge-lsp--changed)
  (remove-hook 'after-revert-hook #'traceforge-lsp--changed)
  (remove-hook 'after-set-visited-file-name-hook #'traceforge-lsp--renamed)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-lsp--trust)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-lsp--trust)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-lsp--stop)
  (dolist (lang traceforge-lsp--languages)
    (remove-hook (traceforge-language-hook lang) #'traceforge-lsp--state-changed))
  (traceforge-lsp--cancel)
  (unwind-protect
      (traceforge-lsp--stop-services traceforge-lsp--loaded)
    (traceforge-lsp--state-changed)))

(define-minor-mode traceforge-lsp-mode
  "在工作台中隨分頁狀態及信任選擇啟動語言服務。"
  :global t :group 'tools
  (cond ((and traceforge-lsp-mode (not traceforge-lsp--round)) (traceforge-lsp--enable))
        ((and (not traceforge-lsp-mode) traceforge-lsp--round) (traceforge-lsp--disable))))

(provide 'traceforge-lsp)
;;; traceforge-lsp.el ends here
