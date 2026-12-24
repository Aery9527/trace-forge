;;; code-mereology-leaf: lisp/sd-leaf-java-lsp.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-java-lsp)

(defconst tf-jl-script (expand-file-name "lsp-server.ps1" (file-name-directory load-file-name))
  "隔離用 PowerShell 協定伺服器。")
(defconst tf-jl-shell (getenv "TRACEFORGE_SHELL") "測試用 PowerShell。")
(defconst tf-jl-source "Main.java" "第一個來源檔。")
(defconst tf-jl-wait 10 "等候伺服器的秒數上限。")
(defconst tf-jl-poison
  '("JAVA_TOOL_OPTIONS" "_JAVA_OPTIONS" "JDK_JAVA_OPTIONS" "CLASSPATH" "GRADLE_USER_HOME"
    "MAVEN_OPTS" "M2_HOME" "TF_PRIVATE_VALUE")
  "不允許繼承的變數。")
(defconst tf-jl-prefix "cache/java/1.61.0/" "版本專用的快取目錄。")
(defconst tf-jl-guard "jdt-owner" "保護 -data 的專用檔名。")
(defconst tf-jl-main "C:/Workspace/Java/" "快取識別測試的專案。")
(defconst tf-jl-sdk "D:/jdk/21" "快取識別測試的 JDK。")
(defconst tf-jl-busy "此專案的 Java 服務仍在使用中" "快取已被占用的提示。")
(defconst tf-jl-diagnostic "型別不符" "測試服務的固定診斷。")
(defvar tf-jl-commands nil "觀察到的 Java 啟動命令。")
(defvar tf-jl-env nil "Java 子行程的環境。")
(defvar tf-jl-behavior "normal" "測試伺服器回應方式。")
(defvar tf-jl-check nil "本例的工作區回報。")
(defvar tf-jl-events nil "本例的狀態通知次數。")

(defun tf-jl-open (root name)
  "在 ROOT 建立 NAME，開啟工作台分頁。"
  (let ((path (expand-file-name name root)))
    (with-temp-file path (insert "class Test {}\n"))
    (traceforge-workbench-open path)
    (current-buffer)))

(defun tf-jl-clean (base buffers)
  "收回 BASE 裡的 BUFFERS 和連線。"
  (ignore-errors (traceforge-java-lsp--exit))
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (dolist (buffer buffers)
    (when (and buffer (buffer-live-p buffer)) (kill-buffer buffer)))
  (delete-directory base t))

(defun tf-jl-spawn (original args log)
  "記錄 ARGS 後只以 ORIGINAL 啟動測試伺服器，封包寫入 LOG。"
  (let ((command (plist-get args :command)))
    (push command tf-jl-commands)
    (setq tf-jl-env process-environment)
    (unless (equal (car command) (cadr tf-jl-check)) (error "非預期命令"))
    (apply original
           (plist-put args :command
                      (list tf-jl-shell "-NoProfile" "-NonInteractive" "-File"
                            tf-jl-script log tf-jl-behavior)))))

(defmacro tf-jl (&rest body)
  "在受信任的暫存工作台中，替換工具檢查與伺服器行程並執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-jl-" t)))
          (root (expand-file-name "Java 測試 [A]/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (log (expand-file-name "requests.jsonl" base))
          (jdk (expand-file-name "JDK 21" base))
          (java (expand-file-name "bin/java.exe" jdk))
          (jar (expand-file-name "plugins/launcher.jar" base))
          (config (expand-file-name "config_win/config.ini" base))
          (tf-jl-check (list root java jar config))
          (tf-jl-events 0) (tf-jl-commands nil) (tf-jl-env nil)
          (traceforge-trust-changed-hook nil)
          (traceforge-java-lsp-state-hook (list (lambda () (cl-incf tf-jl-events))))
          (create-lockfiles nil) (make-backup-files nil)
          (original (symbol-function 'make-process))
          (process-environment (copy-sequence process-environment)) first second)
     (unwind-protect
         (progn
           (make-directory root t)
           (make-directory user-emacs-directory t)
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root nil)
           (traceforge-trust-ui-mode 1)
           (setq first (tf-jl-open root tf-jl-source))
           (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                      (lambda (callback) (funcall callback tf-jl-check nil)))
                     ((symbol-function 'make-process)
                      (lambda (&rest args) (tf-jl-spawn original args log))))
             ,@body))
       (tf-jl-clean base (list first second)))))

(defun tf-jl-until (test)
  "等待 TEST 成立。"
  (let ((until (+ (float-time) tf-jl-wait)))
    (while (and (< (float-time) until) (not (funcall test)))
      (accept-process-output nil 0.03))
    (should (funcall test))))

(defun tf-jl-ready ()
  "要求服務並等到目前文件由該行程接管。"
  (traceforge-java-lsp-start)
  (tf-jl-until (lambda () (eglot-managed-p)))
  (should (eq (traceforge-java-lsp-status) 'ready))
  (should (eq (traceforge-java-lsp-server) (eglot-current-server)))
  (eglot-current-server))

(defun tf-jl-packet (log method)
  "讀取 LOG 中第一個 METHOD 封包。"
  (with-temp-buffer
    (insert-file-contents log)
    (goto-char (point-min))
    (cl-loop while (not (eobp))
             for packet = (json-parse-string
                           (buffer-substring-no-properties (point) (line-end-position))
                           :object-type 'plist)
             when (equal (plist-get packet :method) method) return (plist-get packet :params)
             do (forward-line 1))))

(defun tf-jl-options (java)
  "核對實際 JSON 中的 JAVA 設定，不把空陣列或 false 當成 null。"
  (let ((imports (plist-get java :import)))
    (dolist (tool '(:maven :gradle))
      (let ((opts (plist-get imports tool)))
        (should (eq (plist-get opts :enabled) :false))
        (should (eq (plist-get (plist-get opts :offline) :enabled) t))))
    (should (eq (plist-get (plist-get (plist-get imports :gradle) :wrapper) :enabled) :false)))
  (should (equal (plist-get (plist-get java :project) :referencedLibraries) []))
  (should (eq (plist-get (plist-get java :signatureHelp) :enabled) t))
  (should (equal (plist-get (plist-get java :search) :scope) "projectOnly"))
  (should (eq (plist-get (plist-get java :telemetry) :enabled) :false)))

(ert-deftest tf-jl-init ()
  "以已核准的檔案觸發純 Java 匯入，不宣告可動態登記監看。"
  (tf-jl
    (tf-jl-ready)
    (let* ((packet (tf-jl-packet log "initialize"))
           (caps (plist-get (plist-get packet :capabilities) :workspace))
           (opts (plist-get packet :initializationOptions)))
      (should (equal (plist-get packet :rootUri) (eglot-path-to-uri root)))
      (should (eq (plist-get (plist-get caps :didChangeWatchedFiles) :dynamicRegistration) :false))
      (should (equal (plist-get opts :triggerFiles) (vector (eglot-path-to-uri buffer-file-name))))
      (should (equal (plist-get opts :projectConfigurations) []))
      (should (eq (plist-get (plist-get opts :extendedClientCapabilities) :classFileContentsSupport) t))
      (tf-jl-options (plist-get (plist-get opts :settings) :java)))))

(ert-deftest tf-jl-config ()
  "只有服務仍在執行時提供 Java 設定，忽略未知要求。"
  (tf-jl
    (let* ((server (tf-jl-ready))
           (items [(:section "java") (:section "other")])
           (reply (lambda ()
                    (eglot-handle-request server 'workspace/configuration :items items)))
           (response (json-parse-string (jsonrpc--json-encode (funcall reply)) :object-type 'plist)))
      (tf-jl-options (aref response 0))
      (should (eq (aref response 1) :null))
      (traceforge-java-lsp-stop)
      (should (equal (funcall reply) [nil nil])))))

(ert-deftest tf-jl-shared ()
  "同一專案共用一個行程，兩個 java 文件都收到診斷。"
  (tf-jl
    (let ((server (tf-jl-ready)))
      (setq second (tf-jl-open root "Other.java"))
      (should (eq server (tf-jl-ready)))
      (dolist (buf (list first second))
        (with-current-buffer buf
          (tf-jl-until (lambda () (flymake-diagnostics)))
          (should (string-search tf-jl-diagnostic
                                 (flymake-diagnostic-text (car (flymake-diagnostics)))))))
      (let ((doc (plist-get (tf-jl-packet log "textDocument/didOpen") :textDocument)))
        (should (equal (plist-get doc :languageId) "java")))
      (should (= (length tf-jl-commands) 1))
      (should (>= tf-jl-events 3))
      (traceforge-java-lsp-stop)
      (traceforge-java-lsp-stop)
      (should-not (jsonrpc-running-p server))
      (should (stringp (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-rejected ()
  "工具缺失時保留具體原因，通知接收端並允許再次嘗試。"
  (tf-jl
    (let ((reason "找不到 JDK"))
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (funcall callback nil reason))))
        (traceforge-java-lsp-start)
        (should (equal (traceforge-java-lsp-status) reason))
        (should (equal (traceforge-java-lsp-server) reason))
        (should (= tf-jl-events 1))))
    (tf-jl-ready)))

(ert-deftest tf-jl-delayed ()
  "檢查尚未完成時可停止，遲到的結果不得建立服務。"
  (tf-jl
    (let (deliver cancelled)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check) (lambda (cb) (setq deliver cb)))
                ((symbol-function 'traceforge-java-workspace-cancel) (lambda () (setq cancelled t))))
        (traceforge-java-lsp-start)
        (should (equal (traceforge-java-lsp-server) "Java 工作區檢查中"))
        (traceforge-java-lsp-stop)
        (should cancelled)
        (funcall deliver tf-jl-check nil)
        (should-not (traceforge-java-lsp-status))
        (should (= tf-jl-events 0))))))

(ert-deftest tf-jl-passive ()
  "尚未要求服務時，查詢狀態及服務不會發起工作區檢查。"
  (tf-jl
    (cl-letf (((symbol-function 'traceforge-java-workspace-check) (lambda (_) (ert-fail "查詢觸發啟動"))))
      (should-not (traceforge-java-lsp-status))
      (should (equal (traceforge-java-lsp-server) "Java 語言服務未啟動")))))

(ert-deftest tf-jl-preview ()
  "未信任時不啟動，不要求工具查詢。"
  (tf-jl
    (traceforge-trust-update (list (cons root 'preview)))
    (cl-letf (((symbol-function 'traceforge-java-workspace-check)
               (lambda (_) (ert-fail "預覽時啟動查詢"))))
      (traceforge-java-lsp-start)
      (should-not tf-jl-commands)
      (should (string-search "信任" (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-cache ()
  "以工作區和 JDK 目錄的 UTF-8 摘要區分每個快取。"
  (let ((expected (expand-file-name (concat tf-jl-prefix "a0388c14f8e1e30eb8d27b6c")
                                    user-emacs-directory)))
    (should (equal expected (traceforge-java-lsp--cache tf-jl-main tf-jl-sdk)))
    (should (equal expected (traceforge-java-lsp--cache "c:\\workspace\\Java" "d:\\JDK\\21\\")))
    (should-not (equal expected (traceforge-java-lsp--cache "C:/Workspace/Other" tf-jl-sdk)))
    (should-not (equal expected (traceforge-java-lsp--cache tf-jl-main "D:/jdk/25")))))

(defun tf-jl-denied (hint)
  "拒絕建立行程，保留 HINT 說明並通知。"
  (traceforge-java-lsp-start)
  (should-not tf-jl-commands)
  (should (stringp (traceforge-java-lsp-status)))
  (should (string-search hint (traceforge-java-lsp-server)))
  (should (> tf-jl-events 0)))

(ert-deftest tf-jl-cache-blocked ()
  "快取目錄被一般檔案擋住時保留編輯。"
  (tf-jl
    (with-temp-file (expand-file-name "cache" user-emacs-directory) (insert "busy"))
    (tf-jl-denied "快取")
    (should-not buffer-read-only)))

(ert-deftest tf-jl-cache-project ()
  "不可在工作區內建立快取。"
  (tf-jl
    (let ((user-emacs-directory root))
      (tf-jl-denied "專案")
      (should-not (file-exists-p (expand-file-name "cache" root))))))

(ert-deftest tf-jl-cache-busy ()
  "其他持有者不會收到搶鎖詢問，並顯示重試方法。"
  (tf-jl
    (let (taken asked)
      (cl-letf (((symbol-function 'file-locked-p) (lambda (_) "owner"))
                ((symbol-function 'lock-file) (lambda (_) (setq taken t)))
                ((symbol-function 'ask-user-about-lock) (lambda (&rest _) (setq asked t))))
        (tf-jl-denied tf-jl-busy)
        (should (string-search "一分鐘" (traceforge-java-lsp-server)))
        (should (string-search "重新載入" (traceforge-java-lsp-server)))
        (should-not (or taken asked))))))

(ert-deftest tf-jl-cache-race ()
  "取得鎖的瞬間被他人占用，不顯示互動詢問。"
  (tf-jl
    (let (asked)
      (cl-letf (((symbol-function 'lock-file)
                 (lambda (file) (ask-user-about-lock file "owner")))
                ((symbol-function 'ask-user-about-lock) (lambda (&rest _) (setq asked t))))
        (tf-jl-denied tf-jl-busy)
        (should-not asked)))))

(ert-deftest tf-jl-cache-no-lock ()
  "未真正持有即停止。"
  (tf-jl
    (cl-letf (((symbol-function 'lock-file) #'ignore))
      (tf-jl-denied "鎖"))))

(defun tf-jl-owner (guard)
  "核對實際的 GUARD 鎖。"
  (let ((create-lockfiles t) (lock-file-name-transforms nil))
    (file-locked-p guard)))

(ert-deftest tf-jl-cache-restart ()
  "即使不開鎖功能，也鎖定專用快取。停止後保留到退出，再解鎖。"
  (tf-jl
    (let* ((guard (expand-file-name tf-jl-guard (traceforge-java-lsp--cache root jdk)))
           (lock-file-name-transforms '((".*" "ignored" t)))
           (one (tf-jl-ready)))
      (should (eq t (tf-jl-owner guard)))
      (traceforge-java-lsp-stop)
      (should-not (jsonrpc-running-p one))
      (should (eq t (tf-jl-owner guard)))
      (let ((two (tf-jl-ready)))
        (should-not (eq one two))
        (should (eq t (tf-jl-owner guard)))
        (should (memq #'traceforge-java-lsp--exit kill-emacs-hook))
        (traceforge-java-lsp--exit)
        (should-not (jsonrpc-running-p two))
        (should-not (tf-jl-owner guard))))))

(ert-deftest tf-jl-cache-refused ()
  "握手遭拒也保留鎖，可再連線。"
  (tf-jl
    (let ((tf-jl-behavior "refuse"))
      (traceforge-java-lsp-start)
      (tf-jl-until (lambda () (stringp (traceforge-java-lsp-status))))
      (should (string-search "拒絕初始化" (traceforge-java-lsp-server))))
    (should (eq t (tf-jl-owner (expand-file-name tf-jl-guard
                                                  (traceforge-java-lsp--cache root jdk)))))
    (tf-jl-ready)))

(ert-deftest tf-jl-multiple-locks ()
  "不同工作區各自取得鎖，直到退出時一起釋放。"
  (tf-jl
    (let* ((one (traceforge-java-lsp--cache root jdk))
           (two (traceforge-java-lsp--cache (expand-file-name "second" base) jdk)))
      (dolist (path (list one two))
        (make-directory path t)
        (traceforge-java-lsp--lock path))
      (dolist (path (list one two))
        (should (eq t (tf-jl-owner (expand-file-name tf-jl-guard path)))))
      (traceforge-java-lsp--exit)
      (dolist (path (list one two))
        (should-not (tf-jl-owner (expand-file-name tf-jl-guard path)))))))

(defconst tf-jl-hosts "offline.hosts" "Java 名稱解析使用的快取檔名。")
(defconst tf-jl-loopback "127.0.0.1 localhost\n::1 localhost\n" "核准的完整位元組內容。")

(defun tf-jl-hosts-file (root jdk)
  "回傳 ROOT 和 JDK 對應的名稱解析檔。"
  (expand-file-name tf-jl-hosts (traceforge-java-lsp--cache root jdk)))

(defun tf-jl-hosts-read (file)
  "按原始位元組讀回 FILE。"
  (with-temp-buffer
    (insert-file-contents-literally file)
    (buffer-string)))

(ert-deftest tf-jl-hosts-created ()
  "新工作區只為 localhost 提供 IPv4 與 IPv6。"
  (tf-jl
    (tf-jl-ready)
    (should (equal tf-jl-loopback (tf-jl-hosts-read (tf-jl-hosts-file root jdk))))))

(defun tf-jl-hosts-repair (content)
  "預放 CONTENT，確認啟動後只剩本機位址。"
  (tf-jl
    (let ((file (tf-jl-hosts-file root jdk)) (coding-system-for-write 'utf-8-unix))
      (make-directory (file-name-directory file) t)
      (write-region content nil file nil 'silent)
      (tf-jl-ready)
      (should (equal tf-jl-loopback (tf-jl-hosts-read file))))))

(ert-deftest tf-jl-hosts-short ()
  "修復未寫完的名稱解析檔。"
  (tf-jl-hosts-repair (substring tf-jl-loopback 0 -1)))

(ert-deftest tf-jl-hosts-extra ()
  "移除多餘內容。"
  (tf-jl-hosts-repair (concat tf-jl-loopback "x")))

(ert-deftest tf-jl-hosts-directory ()
  "同名目錄阻擋建立時不啟動。"
  (tf-jl
    (let ((file (tf-jl-hosts-file root jdk)))
      (make-directory file t)
      (tf-jl-denied tf-jl-hosts)
      (should (file-directory-p file))
      (should-not (directory-files file nil directory-files-no-dot-files-regexp)))))

(ert-deftest tf-jl-hosts-write-error ()
  "寫入失敗不啟動，仍可編輯。"
  (tf-jl
    (let ((file (tf-jl-hosts-file root jdk)) (rename (symbol-function 'rename-file)))
      (make-directory (file-name-directory file) t)
      (write-region "old" nil file nil 'silent)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest args)
                   (when (equal file (nth 1 args)) (signal 'file-error '("拒絕寫入")))
                   (apply rename args))))
        (tf-jl-denied tf-jl-hosts))
      (should (equal "old" (tf-jl-hosts-read file)))
      (should (equal (list tf-jl-hosts) (directory-files (file-name-directory file) nil "offline")))
      (should-not buffer-read-only))))

(ert-deftest tf-jl-hosts-busy ()
  "未取得鎖時不寫名稱解析檔。"
  (tf-jl
    (cl-letf (((symbol-function 'file-locked-p) (lambda (_) "owner")))
      (tf-jl-denied tf-jl-busy))
    (should-not (file-exists-p (tf-jl-hosts-file root jdk)))))

(ert-deftest tf-jl-command ()
  "執行核准的 Java 與啟動器，使用唯讀共用設定與專屬快取。"
  (tf-jl
    (let* ((cache (traceforge-java-lsp--cache root jdk))
           (data (expand-file-name "d" cache))
           (configuration (expand-file-name "c" cache))
           (home (expand-file-name "home" cache))
           (tmp (expand-file-name "tmp" cache))
           (shared (directory-file-name (file-name-directory config))))
      (tf-jl-ready)
      (dolist (item (list data configuration home tmp))
        (should (file-directory-p item)))
      (should
       (equal (car tf-jl-commands)
              (list java "-Declipse.application=org.eclipse.jdt.ls.core.id1"
                    "-Dosgi.bundles.defaultStartLevel=4"
                    "-Declipse.product=org.eclipse.jdt.ls.core.product"
                    "-Dosgi.checkConfiguration=true"
                    (concat "-Dosgi.sharedConfiguration.area=" shared)
                    "-Dosgi.sharedConfiguration.area.readOnly=true"
                    "-Dosgi.configuration.cascaded=true"
                    (concat "-Duser.home=" home) (concat "-Djava.io.tmpdir=" tmp)
                    (concat "-Djdk.net.hosts.file=" (tf-jl-hosts-file root jdk))
                    "-Xms128m" "-Xmx1G" "--add-modules=ALL-SYSTEM"
                    "--add-opens" "java.base/java.util=ALL-UNNAMED"
                    "--add-opens" "java.base/java.lang=ALL-UNNAMED"
                    "-jar" jar "-configuration" configuration "-data" data))))))

(ert-deftest tf-jl-environment ()
  "環境只允許系統、JDK 和專用的資料目錄。"
  (tf-jl
    (let ((system (getenv "SystemRoot"))
          (cache (traceforge-java-lsp--cache root jdk)))
      (dolist (key tf-jl-poison) (setenv key "forbidden"))
      (setenv "PATH" "forbidden")
      (tf-jl-ready)
      (let ((process-environment tf-jl-env)
            (locale-coding-system (intern (format "cp%d" w32-ansi-code-page))))
        (dolist (key tf-jl-poison) (should-not (getenv key)))
        (should (equal system (getenv "SystemRoot")))
        (should (equal system (getenv "WINDIR")))
        (should (equal jdk (getenv "JAVA_HOME")))
        (should (equal (getenv "PATH")
                       (concat jdk "/bin;" (expand-file-name "System32" system))))
        (dolist (key '("USERPROFILE" "HOME" "APPDATA" "LOCALAPPDATA"))
          (should (equal (getenv key) (expand-file-name "home" cache))))
        (dolist (key '("TEMP" "TMP"))
          (should (equal (getenv key) (expand-file-name "tmp" cache))))
        (should (equal (getenv "NoDefaultCurrentDirectoryInExePath") "1"))
        (should (equal (getenv "PATHEXT") ".EXE")))
      (dolist (key tf-jl-poison) (should (equal (getenv key) "forbidden"))))))

(defconst tf-jl-record "jdt-process" "語言服務的行程記錄名稱。")

(defun tf-jl-start-time (pid)
  "取得行程 PID 的建立時間，以奈秒表示。"
  (let ((stamp (alist-get 'start (process-attributes pid))))
    (should stamp)
    (car (time-convert stamp 1000000000))))

(defun tf-jl-put (cache value)
  "在 CACHE 寫入測試記錄 VALUE。"
  (make-directory cache t)
  (let ((coding-system-for-write 'utf-8-unix))
    (with-temp-file (expand-file-name tf-jl-record cache) (insert value))))

(defun tf-jl-get (cache)
  "原樣讀取 CACHE 的行程記錄。"
  (with-temp-buffer
    (insert-file-contents-literally (expand-file-name tf-jl-record cache))
    (buffer-string)))

(defun tf-jl-current ()
  "以本次 Emacs 的 PID 和時間模擬上一個仍在執行的行程。"
  (format "%d %d\n" (emacs-pid) (tf-jl-start-time (emacs-pid))))

(defun tf-jl-expect-record (cache)
  "核對 CACHE 已發布本次服務行程的記錄。"
  (let ((pid (process-id (jsonrpc--process (tf-jl-ready)))))
    (should (equal (tf-jl-get cache) (format "%d %d\n" pid (tf-jl-start-time pid))))))

(ert-deftest tf-jl-record-service ()
  "真實啟動的測試伺服器有對應記錄。"
  (tf-jl
    (tf-jl-expect-record (traceforge-java-lsp--cache root jdk))))

(ert-deftest tf-jl-record-active ()
  "同一行程仍在執行時拒絕並放掉新鎖，消失後可再次連線。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (tf-jl-put cache (tf-jl-current))
      (tf-jl-denied tf-jl-busy)
      (should-not (tf-jl-owner (expand-file-name tf-jl-guard cache)))
      (let ((get (symbol-function 'process-attributes)) (pids (list-system-processes)))
        (cl-letf (((symbol-function 'process-attributes)
                   (lambda (pid) (unless (= pid (emacs-pid)) (funcall get pid))))
                  ((symbol-function 'list-system-processes) (lambda () (remq (emacs-pid) pids))))
          (tf-jl-expect-record cache))))))

(ert-deftest tf-jl-record-recycled ()
  "PID 相同而建立時間不同時替換舊記錄。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (tf-jl-put cache (format "%d %d\n" (emacs-pid) (1- (tf-jl-start-time (emacs-pid)))))
      (tf-jl-expect-record cache))))

(ert-deftest tf-jl-record-reconnect ()
  "同一 Emacs 已持有鎖時可直接重連，不重新核對舊 PID。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (tf-jl-ready)
      (traceforge-java-lsp-stop)
      (tf-jl-put cache (tf-jl-current))
      (tf-jl-expect-record cache))))

(ert-deftest tf-jl-record-isolated ()
  "其他工作區的記錄不影響本工作區。"
  (tf-jl
    (let ((other (traceforge-java-lsp--cache (expand-file-name "other/" base) jdk)))
      (tf-jl-put other (tf-jl-current))
      (tf-jl-expect-record (traceforge-java-lsp--cache root jdk))
      (should (equal (tf-jl-get other) (tf-jl-current))))))

(defun tf-jl-check-record-error (cache)
  "確認拒絕連線時提示 CACHE 位置及處理方式。"
  (tf-jl-denied (expand-file-name tf-jl-record cache))
  (should (string-search "確認 Java 已結束後" (traceforge-java-lsp-server)))
  (should-not (tf-jl-owner (expand-file-name tf-jl-guard cache))))

(ert-deftest tf-jl-record-incomplete ()
  "讀到不完整、多餘或非數字的記錄，不得啟動。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (dolist (value '("" "1 " "0 12\n" "1 nil\n" "1 12\n2 34\n"))
        (tf-jl-put cache value)
        (tf-jl-check-record-error cache)))))

(ert-deftest tf-jl-record-unreadable ()
  "同名目錄阻擋讀取時說明路徑。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (make-directory (expand-file-name tf-jl-record cache) t)
      (tf-jl-check-record-error cache))))

(ert-deftest tf-jl-record-no-time ()
  "PID 存在但無從核對建立時間時拒絕。"
  (tf-jl
    (let ((cache (traceforge-java-lsp--cache root jdk)))
      (tf-jl-put cache (tf-jl-current))
      (cl-letf (((symbol-function 'process-attributes) #'ignore))
        (tf-jl-check-record-error cache)))))

(ert-deftest tf-jl-record-failed ()
  "發布失敗時停止新行程、保留舊記錄，不送出初始化。"
  (tf-jl
    (let* ((cache (traceforge-java-lsp--cache root jdk))
           (target (expand-file-name tf-jl-record cache))
           (rename (symbol-function 'rename-file))
           (previous (format "%d 1\n" (emacs-pid))) child src)
      (tf-jl-put cache previous)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (from to &optional replace)
                   (if (not (equal target to)) (funcall rename from to replace)
                     (setq child (traceforge-link-process (traceforge-service-owner)) src from)
                     (signal 'file-error '("模擬發布失敗"))))))
        (traceforge-java-lsp-start))
      (should child)
      (should-not (process-live-p child))
      (should (string-search "模擬發布失敗" (traceforge-java-lsp-server)))
      (should (equal (file-name-directory src) (file-name-as-directory cache)))
      (should-not (file-exists-p src))
      (should (equal (tf-jl-get cache) previous))
      (should-not (file-exists-p log)))))

(defun tf-jl-run ()
  "在 Windows 原生視窗執行 Java 服務測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-jl-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-jl-run 95)
