;;; code-mereology-leaf: lisp/sd-leaf-java-lsp.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'xml)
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

(defun tf-jl-import-order (java)
  "核對 JAVA 的匯入分組、一般與靜態萬用匯入門檻。"
  (let ((group (plist-get (plist-get java :completion) :importOrder))
        (rules (plist-get (plist-get java :sources) :organizeImports)))
    (should (equal group ["" "javax" "java" "#"]))
    (should (equal 5 (plist-get rules :starThreshold)))
    (should (equal 3 (plist-get rules :staticStarThreshold)))))

(defun tf-jl-options (java)
  "核對實際 JSON 中的 JAVA 設定，不把空陣列或 false 當成 null。"
  (let ((imports (plist-get java :import)))
    (dolist (tool '(:maven :gradle))
      (let ((opts (plist-get imports tool)))
        (should (eq (plist-get opts :enabled) :false))
        (should (eq (plist-get (plist-get opts :offline) :enabled) t))))
    (should (eq (plist-get (plist-get (plist-get imports :gradle) :wrapper) :enabled) :false)))
  (should (equal (plist-get (plist-get java :project) :referencedLibraries) []))
  (tf-jl-import-order java)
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

(defconst tf-jl-pom "pom.xml" "工作台的 Maven 描述檔。")
(defconst tf-jl-mirror "Office-1" "區分大小寫的鏡像識別。")
(defconst tf-jl-user "settings.xml" "離線使用者設定的檔名。")
(defconst tf-jl-global "global.xml" "離線全域設定的檔名。")
(defconst tf-jl-repo-var "TRACEFORGE_MAVEN_REPOSITORY" "儲存庫的環境變數。")
(defconst tf-jl-mirror-var "TRACEFORGE_MAVEN_MIRROR_ID" "鏡像的環境變數。")
(defconst tf-jl-loading "正在匯入 Maven" "來源根尚未確認時的提示。")
(defconst tf-jl-included "已納入 Maven 專案" "目前文件可以查詢。")
(defconst tf-jl-unknown "無法確認" "未取得有效回覆的狀態。")
(defconst tf-jl-outside "不屬於已匯入" "不在 Maven 來源路徑內的提示。")
(defconst tf-jl-peer "Other.java" "第二份 Java 文件。")
(defconst tf-jl-status "ProjectStatus" "更新後的專案狀態。")
(defconst tf-jl-started "ServiceReady" "服務初始化完成。")
(defconst tf-jl-update :java/projectConfigurationsUpdate "要求重新匯入的通知。")
(defconst tf-jl-get "java.project.getSettings" "確認文件所屬模組的命令。")
(defconst tf-jl-nature "org.eclipse.m2e.core.maven2Nature" "Maven 模組識別。")
(defconst tf-jl-artifact "Offline / Missing artifact lab:probe:jar:1.0" "缺少本機相依套件。")
(defconst tf-jl-plugin "org.apache.maven.plugins:maven-compiler-plugin:3.15.0" "缺少的外掛。")
(defconst tf-jl-plan
  (concat "CoreException: Could not calculate build plan: Plugin " tf-jl-plugin
          " or one of its dependencies could not be resolved:\n"
          "\tCannot access central (https://repo.maven.apache.org/maven2) in offline mode and the artifact "
          "org.apache.maven.plugins:maven-compiler-plugin:jar:3.15.0 has not been downloaded from it before.\n")
  "實測建置計畫錯誤。")
(defvar tf-jl-queries nil "由新至舊的設定請求和回呼。")
(defvar tf-jl-updates nil "由新至舊的同步通知。")

(defun tf-jl-mock (request notify)
  "只攔截 Maven 設定請求與同步，其他封包交回 REQUEST 與 NOTIFY。"
  (list (lambda (server method params &rest options)
          (if (not (eq method :workspace/executeCommand))
              (apply request server method params options)
            (push (list server params options) tf-jl-queries)
            (list (+ 1000 (length tf-jl-queries)))))
        (lambda (server method params)
          (if (not (eq method tf-jl-update))
              (funcall notify server method params)
            (push (list server params) tf-jl-updates)))))

(defmacro tf-jl-maven (&rest body)
  "建立已核准的隔離儲存庫，使用實際 Eglot 握手執行 BODY。"
  (declare (indent 0))
  `(tf-jl
     (let* ((repo (expand-file-name "資料 & $ cache" base))
            (item (make-traceforge-maven-option
                   :root root :repository repo :session (traceforge-trust-ui-session)))
            (permit item)
            (tf-jl-queries nil) (tf-jl-updates nil)
            (mock (tf-jl-mock (symbol-function 'jsonrpc-async-request)
                              (symbol-function 'jsonrpc-notify))))
       (make-directory repo)
       (with-temp-file (expand-file-name tf-jl-pom root) (insert "<project/>"))
       (setq tf-jl-check (append tf-jl-check (list item)))
       (cl-letf (((symbol-function 'traceforge-java-workspace-maven-allowed-p)
                  (lambda (option) (and permit option
                                        (eq (traceforge-trust-ui-session)
                                            (traceforge-maven-option-session option))
                                        (equal (traceforge-maven-option-mirror permit)
                                               (traceforge-maven-option-mirror option))
                                        (equal (traceforge-maven-option-repository permit)
                                               (traceforge-maven-option-repository option)))))
                 ((symbol-function 'traceforge-java-workspace-maven-option) (lambda () permit))
                 ((symbol-function 'jsonrpc-async-request) (car mock))
                 ((symbol-function 'jsonrpc-notify) (cadr mock)))
         ,@body))))

(defun tf-jl-connect ()
  "啟動工作區並等待 Eglot 接管，不假設已匯入。"
  (traceforge-java-lsp-start)
  (tf-jl-until (lambda () (eglot-managed-p)))
  (eglot-current-server))

(defun tf-jl-signal (server kind)
  "模擬 SERVER 傳入 KIND 狀態。"
  (eglot-handle-notification server 'language/status :type kind :message "OK"))

(defun tf-jl-ask ()
  "連線並取得首次設定查詢。"
  (let ((server (tf-jl-connect)))
    (tf-jl-signal server tf-jl-started)
    (should (= 1 (length tf-jl-queries)))
    server))

(defun tf-jl-sources (path)
  "回報 Maven 專案與 Windows 原生來源目錄 PATH。"
  (list :org.eclipse.jdt.ls.core.natureIds (vector tf-jl-nature)
        :org.eclipse.jdt.ls.core.sourcePaths
        (vector (subst-char-in-string ?/ ?\\ (directory-file-name path)))))

(defun tf-jl-answer (value &optional query)
  "交付設定 VALUE，QUERY 省略時使用最新查詢。"
  (let ((call (or query (car tf-jl-queries))))
    (should call)
    (funcall (plist-get (nth 2 call) :success-fn) value)))

(defun tf-jl-loaded (root)
  "模擬已確認 ROOT 是來源根。"
  (let ((server (tf-jl-ask)))
    (tf-jl-answer (tf-jl-sources root))
    (should (eq server (traceforge-java-lsp-server)))
    server))

(defun tf-jl-message (expected)
  "只允許包含 EXPECTED 的匯入說明。"
  (let ((info (traceforge-java-lsp-maven-status)))
    (should (stringp info))
    (should (string-search expected info))))

(defun tf-jl-blocked (expected)
  "同時確認狀態與實際查詢受阻，並顯示 EXPECTED。"
  (tf-jl-message expected)
  (should (stringp (traceforge-java-lsp-server)))
  (should (string-search expected (traceforge-java-lsp-server))))

(defun tf-jl-publish (server uri diagnostics)
  "向 SERVER 注入 URI 的 DIAGNOSTICS。"
  (eglot-handle-notification server 'textDocument/publishDiagnostics
                             :uri uri :diagnostics diagnostics))

(defun tf-jl-error-pom (server root message)
  "模擬 SERVER 回報 ROOT 的 POM 出現 MESSAGE，nil 表示清除。"
  (tf-jl-publish server (eglot-path-to-uri (expand-file-name tf-jl-pom root))
                 (if message (vector (list :severity 1 :message message)) [])))

(defun tf-jl-cache-dir ()
  "從實際啟動命令回推快取目錄。"
  (directory-file-name (file-name-directory (cadr (member "-data" (car tf-jl-commands))))))

(defun tf-jl-read-settings (cache name)
  "以 UTF-8 讀回 CACHE 內的 NAME，確認 XML 可解析。"
  (should (file-regular-p (expand-file-name name cache)))
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-unix))
      (insert-file-contents (expand-file-name name cache)))
    (car (xml-parse-region (point-min) (point-max)))))

(defun tf-jl-element (node tag)
  "只接受 NODE 中一個 TAG 子元素，回傳其文字或唯一子元素。"
  (let ((children (xml-get-children node tag)))
    (should (= 1 (length children)))
    (car (seq-remove (lambda (child) (and (stringp child) (string-blank-p child)))
                     (xml-node-children (car children))))))

(ert-deftest tf-jl-maven-approval ()
  "許可已失效，即使收到工具清單也不啟動。"
  (tf-jl-maven
    (setq permit nil)
    (tf-jl-denied "許可")
    (should-not (file-exists-p (expand-file-name tf-jl-prefix user-emacs-directory)))))

(ert-deftest tf-jl-maven-variable ()
  "不把可能展開的儲存庫名稱寫入設定。"
  (tf-jl-maven
    (let ((name (expand-file-name "${user.home}" repo)))
      (make-directory name)
      (setf (traceforge-maven-option-repository item) name)
      (tf-jl-denied tf-jl-repo-var)
      (should (string-search name (traceforge-java-lsp-server)))
      (should-not (file-exists-p (expand-file-name tf-jl-prefix user-emacs-directory))))))

(ert-deftest tf-jl-maven-isolated ()
  "根目錄和 JDK 都相同時，純 Java 與 Maven 的快取和行程記錄仍分開。"
  (tf-jl-maven
    (let ((plain (traceforge-java-lsp--cache root jdk)))
      (tf-jl-connect)
      (let ((cache (tf-jl-cache-dir)))
        (should-not (equal plain cache))
        (should-not (file-exists-p plain))
        (should (eq t (tf-jl-owner (expand-file-name tf-jl-guard cache))))
        (should (file-regular-p (expand-file-name tf-jl-record cache)))
        (should (equal tf-jl-loopback (tf-jl-hosts-read (expand-file-name tf-jl-hosts cache))))
        (should (member (concat "-Djdk.net.hosts.file=" (expand-file-name tf-jl-hosts cache))
                        (car tf-jl-commands)))))))

(defun tf-jl-fresh-cache ()
  "啟動、取回快取位置並立即停止。"
  (tf-jl-connect)
  (prog1 (tf-jl-cache-dir) (traceforge-java-lsp-stop)))

(ert-deftest tf-jl-maven-repository ()
  "同一儲存庫大小寫不同時重用，改用其他儲存庫時不重用。"
  (tf-jl-maven
    (let ((cache (tf-jl-fresh-cache)) (other (expand-file-name "other" base)))
      (setf (traceforge-maven-option-repository item) (upcase repo))
      (should (equal cache (tf-jl-fresh-cache)))
      (make-directory other)
      (setf (traceforge-maven-option-repository item) other)
      (should-not (equal cache (tf-jl-fresh-cache))))))

(ert-deftest tf-jl-maven-mirror-cache ()
  "未指定與指定鏡像、識別大小寫不同都用不同快取。"
  (tf-jl-maven
    (let ((none (tf-jl-fresh-cache)))
      (setf (traceforge-maven-option-mirror item) tf-jl-mirror)
      (let ((upper (tf-jl-fresh-cache)))
        (should-not (equal none upper))
        (setf (traceforge-maven-option-mirror item) (downcase tf-jl-mirror))
        (should-not (equal upper (tf-jl-fresh-cache)))))))

(ert-deftest tf-jl-maven-settings ()
  "兩份設定都離線，使用者設定保留中文、&、空白和單獨的 $。"
  (tf-jl-maven
    (tf-jl-connect)
    (let* ((cache (tf-jl-cache-dir))
           (user (tf-jl-read-settings cache tf-jl-user))
           (global (tf-jl-read-settings cache tf-jl-global)))
      (dolist (node (list user global))
        (should (eq 'settings (xml-node-name node)))
        (should (equal "true" (tf-jl-element node 'offline)))
        (should-not (xml-get-children node 'mirrors)))
      (should (equal repo (tf-jl-element user 'localRepository))))))

(ert-deftest tf-jl-maven-mirror ()
  "指定鏡像只寫入離線設定，不改寫儲存庫的來源記錄。"
  (tf-jl-maven
    (let ((origin (expand-file-name "_remote.repositories" repo)))
      (with-temp-file origin (insert "sample.jar>Office-1="))
      (setf (traceforge-maven-option-mirror item) tf-jl-mirror)
      (tf-jl-connect)
      (let* ((node (tf-jl-read-settings (tf-jl-cache-dir) tf-jl-user))
             (mirror (tf-jl-element node 'mirrors)))
        (should (eq 'mirror (xml-node-name mirror)))
        (should (equal tf-jl-mirror (tf-jl-element mirror 'id)))
        (should (equal "*" (tf-jl-element mirror 'mirrorOf)))
        (should (equal "https://maven.invalid/" (tf-jl-element mirror 'url))))
      (should (equal "sample.jar>Office-1=" (tf-jl-hosts-read origin))))))

(defun tf-jl-unwritable (name)
  "發布 NAME 失敗時不啟動服務。"
  (let ((rename (symbol-function 'rename-file)))
    (cl-letf (((symbol-function 'rename-file)
               (lambda (from to &optional replace)
                 (if (equal name (file-name-nondirectory to))
                     (signal 'file-error '("模擬設定寫入失敗"))
                   (funcall rename from to replace)))))
      (tf-jl-denied name))))

(ert-deftest tf-jl-maven-user-error ()
  "使用者設定寫入失敗時保留編輯。"
  (tf-jl-maven (tf-jl-unwritable tf-jl-user)))

(ert-deftest tf-jl-maven-global-error ()
  "全域設定寫入失敗時保留編輯。"
  (tf-jl-maven (tf-jl-unwritable tf-jl-global)))

(ert-deftest tf-jl-maven-lock ()
  "取得鎖以前不發布 Maven 設定。"
  (tf-jl-maven
    (cl-letf (((symbol-function 'file-locked-p) (lambda (_) "owner")))
      (tf-jl-denied tf-jl-busy))
    (should-not (directory-files-recursively user-emacs-directory "\\.xml\\'"))))

(ert-deftest tf-jl-maven-init ()
  "只指定根 POM，保留觸發文件、類別查詢及專案內搜尋。"
  (tf-jl-maven
    (tf-jl-connect)
    (let* ((packet (tf-jl-packet log "initialize"))
           (opts (plist-get packet :initializationOptions))
           (settings (plist-get (plist-get opts :settings) :java)))
      (should (member "-Djava.import.generatesMetadataFilesAtProjectRoot=false" (car tf-jl-commands)))
      (should (equal (plist-get opts :projectConfigurations)
                     (vector (eglot-path-to-uri (expand-file-name tf-jl-pom root)))))
      (should (equal (plist-get opts :triggerFiles) (vector (eglot-path-to-uri buffer-file-name))))
      (should (eq (plist-get (plist-get opts :extendedClientCapabilities) :classFileContentsSupport) t))
      (tf-jl-import-order settings)
      (should (eq (plist-get (plist-get settings :signatureHelp) :enabled) t))
      (should (equal "projectOnly" (plist-get (plist-get settings :search) :scope)))
      (should (equal [] (plist-get (plist-get settings :project) :referencedLibraries)))
      (should (eq :false (plist-get (plist-get settings :telemetry) :enabled))))))

(ert-deftest tf-jl-maven-config ()
  "初始化及工作區回覆皆使用相同的隔離匯入選項。"
  (tf-jl-maven
    (let* ((server (tf-jl-connect))
           (cache (tf-jl-cache-dir))
           (opts (plist-get (tf-jl-packet log "initialize") :initializationOptions))
           (settings (plist-get (plist-get opts :settings) :java))
           (reply (eglot-handle-request server 'workspace/configuration :items [(:section "java")]))
           (imports (plist-get settings :import))
           (gradle (plist-get imports :gradle))
           (maven (plist-get imports :maven))
           (config (plist-get settings :configuration))
           (paths (plist-get config :maven)))
      (should (eq (plist-get maven :enabled) t))
      (should (eq (plist-get gradle :enabled) :false))
      (should (eq (plist-get (plist-get gradle :wrapper) :enabled) :false))
      (dolist (tool (list maven gradle))
        (should (eq t (plist-get (plist-get tool :offline) :enabled))))
      (should (eq :false (plist-get (plist-get settings :autobuild) :enabled)))
      (should (equal "disabled" (plist-get config :updateBuildConfiguration)))
      (should (equal (expand-file-name tf-jl-user cache) (plist-get paths :userSettings)))
      (should (equal (expand-file-name tf-jl-global cache) (plist-get paths :globalSettings)))
      (dolist (key '(:updateSnapshots :downloadSources))
        (should (eq :false (plist-get (plist-get settings :maven) key))))
      (tf-jl-import-order settings)
      (should (equal (vector settings)
                     (json-parse-string (jsonrpc--json-encode reply) :object-type 'plist))))))

(ert-deftest tf-jl-maven-pending ()
  "握手完成仍等待 ServiceReady，讀取狀態不觸發查詢。"
  (tf-jl-maven
    (let ((server (tf-jl-connect)))
      (tf-jl-signal server tf-jl-status)
      (tf-jl-signal server "Started")
      (tf-jl-blocked tf-jl-loading)
      (should (eq 'starting (traceforge-java-lsp-status)))
      (should-not tf-jl-queries)
      (should-error (traceforge-java-lsp-maven-reload) :type 'user-error)
      (should-not tf-jl-updates))))

(ert-deftest tf-jl-maven-early ()
  "文件接管前先收到 ServiceReady，待接管後只查一次。"
  (tf-jl-maven
    (let ((tf-jl-behavior "normal"))
      (traceforge-java-lsp-start)
      (let ((server (traceforge-link-server (traceforge-service-owner))))
        (should-not (eglot-managed-p))
        (tf-jl-signal server tf-jl-started)
        (should-not tf-jl-queries)
        (tf-jl-until (lambda () (eglot-managed-p)))
        (should (= 1 (length tf-jl-queries)))
        (tf-jl-answer (tf-jl-sources root))
        (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-request ()
  "非同步核對目前檔案的專案性質和來源路徑。"
  (tf-jl-maven
    (let* ((server (tf-jl-ask))
           (query (car tf-jl-queries)))
      (should (eq server (car query)))
      (should (equal (plist-get (cadr query) :command) tf-jl-get))
      (should (equal (plist-get (cadr query) :arguments)
                     (vector (eglot-path-to-uri buffer-file-name)
                             ["org.eclipse.jdt.ls.core.natureIds" "org.eclipse.jdt.ls.core.sourcePaths"])))
      (should (equal 10 (plist-get (nth 2 query) :timeout)))
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-signal server tf-jl-started)
      (tf-jl-signal server tf-jl-status)
      (should (= 1 (length tf-jl-queries))))))

(ert-deftest tf-jl-maven-source ()
  "以不分大小寫的目錄邊界確認來源後才提供服務，並通知工作台。"
  (tf-jl-maven
    (let* ((server (tf-jl-ask)) (before tf-jl-events))
      (tf-jl-answer (tf-jl-sources (upcase root)))
      (should (eq 'ready (traceforge-java-lsp-status)))
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-message tf-jl-included)
      (should (> tf-jl-events before)))))

(ert-deftest tf-jl-maven-other-nature ()
  "來源根相符，但不是 Maven 專案。"
  (tf-jl-maven
    (tf-jl-ask)
    (tf-jl-answer (plist-put (tf-jl-sources root) :org.eclipse.jdt.ls.core.natureIds
                             ["org.eclipse.jdt.core.javanature"]))
    (tf-jl-blocked tf-jl-outside)))

(ert-deftest tf-jl-maven-other-path ()
  "只有共同字首的來源根不含目前文件。"
  (tf-jl-maven
    (tf-jl-ask)
    (tf-jl-answer (tf-jl-sources (substring root 0 -2)))
    (tf-jl-blocked tf-jl-outside)))

(ert-deftest tf-jl-maven-empty-paths ()
  "服務明確回覆沒有來源根。"
  (tf-jl-maven
    (tf-jl-ask)
    (tf-jl-answer (plist-put (tf-jl-sources root) :org.eclipse.jdt.ls.core.sourcePaths []))
    (tf-jl-blocked tf-jl-outside)))

(ert-deftest tf-jl-maven-incomplete ()
  "來源根欄位遺失時，不推斷不屬於專案。"
  (tf-jl-maven
    (tf-jl-ask)
    (tf-jl-answer (list :org.eclipse.jdt.ls.core.natureIds (vector tf-jl-nature)))
    (tf-jl-blocked tf-jl-unknown)))

(ert-deftest tf-jl-maven-not-found ()
  "查不到專案不代表確定未列入。"
  (tf-jl-maven
    (tf-jl-ask)
    (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn)
             '(:code -32001 :message "sample does not exist"))
    (tf-jl-blocked tf-jl-unknown)
    (tf-jl-message "根 POM")
    (tf-jl-message "模組")))

(ert-deftest tf-jl-maven-query-timeout ()
  "設定查詢逾時允許重試，遲到的回覆無效。"
  (tf-jl-maven
    (tf-jl-ask)
    (funcall (plist-get (nth 2 (car tf-jl-queries)) :timeout-fn))
    (tf-jl-blocked tf-jl-unknown)
    (tf-jl-message "重新")
    (tf-jl-answer (tf-jl-sources root))
    (tf-jl-blocked tf-jl-unknown)
    (traceforge-java-lsp-maven-reload)
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-maven-later-file ()
  "後加入的第二份文件獨立確認，第一份仍能使用。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-open root tf-jl-peer))
      (should (eq server (tf-jl-connect)))
      (should (= 2 (length tf-jl-queries)))
      (should (equal (eglot-path-to-uri buffer-file-name)
                     (aref (plist-get (cadar tf-jl-queries) :arguments) 0)))
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources (expand-file-name "unrelated/" root)))
      (tf-jl-blocked tf-jl-outside)
      (with-current-buffer first
        (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-plan ()
  "就緒後收到建置計畫錯誤立即阻擋，清除後恢復，不因每筆診斷重查。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root)) (before tf-jl-events))
      (tf-jl-error-pom server root tf-jl-plan)
      (tf-jl-blocked tf-jl-plugin)
      (tf-jl-message "匯入失敗")
      (tf-jl-message "Java")
      (should (> tf-jl-events before))
      (tf-jl-error-pom server root nil)
      (should (eq server (traceforge-java-lsp-server)))
      (should (= 1 (length tf-jl-queries))))))

(ert-deftest tf-jl-maven-missing ()
  "缺少一般相依套件時仍可查詢，沒有個人設定檔時不提鏡像。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-artifact)
      (tf-jl-message "lab:probe:jar:1.0")
      (should-not (string-search tf-jl-mirror-var (traceforge-java-lsp-maven-status)))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-hint ()
  "缺件且有個人設定檔才提示兩個變數。"
  (tf-jl-maven
    (setf (traceforge-maven-option-settings item) t)
    (let ((server (tf-jl-loaded root)))
      (should-not (string-search tf-jl-repo-var (traceforge-java-lsp-maven-status)))
      (tf-jl-error-pom server root tf-jl-artifact)
      (tf-jl-message tf-jl-repo-var)
      (tf-jl-message tf-jl-mirror-var)
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-plan-first ()
  "查詢失敗時保留較早抵達的外掛診斷，即使缺件列在前面。"
  (tf-jl-maven
    (let* ((server (tf-jl-ask)) (uri (eglot-path-to-uri (expand-file-name tf-jl-pom root))))
      (tf-jl-publish server uri (vector (list :severity 1 :message tf-jl-artifact)
                                        (list :severity 1 :message tf-jl-plan)))
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) '(:code -32001))
      (tf-jl-blocked tf-jl-plugin)
      (tf-jl-error-pom server root nil)
      (tf-jl-blocked tf-jl-unknown))))

(ert-deftest tf-jl-maven-warning ()
  "相同文句的警告不阻擋。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root)) (uri (eglot-path-to-uri (expand-file-name tf-jl-pom root))))
      (tf-jl-publish server uri (vector (list :severity 2 :message tf-jl-plan)))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-text ()
  "不明錯誤僅以有長度上限的單行文字顯示。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root))
           (raw (concat "Unknown %s\n\t" (make-string 3000 ?x))))
      (tf-jl-error-pom server root raw)
      (tf-jl-message "Unknown %s")
      (let ((text (traceforge-java-lsp-maven-status)))
        (should (< (length text) 1024))
        (should-not (string-match-p "[\n\r\t]" text)))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-uri ()
  "略過非本機、專案外、跳脫與其他檔案的診斷，不開啟文件。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root))
           (prefix (concat (eglot-path-to-uri root) "/"))
           (files (buffer-list)))
      (dolist (uri (list "file://example.org/share/pom.xml" "https://example.org/pom.xml"
                         (eglot-path-to-uri (expand-file-name tf-jl-pom base))
                         (concat prefix "%2E%2E/pom.xml") (concat prefix "other.xml")))
        (tf-jl-publish server uri (vector (list :severity 1 :message tf-jl-plan))))
      (tf-jl-message tf-jl-included)
      (should-not (seq-find (lambda (buf) (and (buffer-file-name buf) (not (memq buf files))))
                            (buffer-list))))))

(defun tf-jl-child (root)
  "建立含子 POM 的子模組並開啟來源檔。"
  (let ((path (expand-file-name "app/" root)))
    (make-directory path)
    (with-temp-file (expand-file-name tf-jl-pom path) (insert "<project/>"))
    (tf-jl-open path tf-jl-peer)))

(ert-deftest tf-jl-maven-root-only ()
  "根 POM 的建置錯誤不阻擋從未回報診斷的子模組。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (setq second (tf-jl-child root))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources (file-name-directory buffer-file-name)))
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-message tf-jl-plugin)
      (with-current-buffer first (tf-jl-blocked tf-jl-plugin)))))

(ert-deftest tf-jl-maven-child-only ()
  "子 POM 的錯誤不阻擋根目錄的來源。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-child root))
      (tf-jl-connect)
      (let ((path (file-name-directory buffer-file-name)))
        (tf-jl-answer (tf-jl-sources path))
        (tf-jl-error-pom server path tf-jl-plan))
      (tf-jl-blocked tf-jl-plugin)
      (with-current-buffer first (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-initial-timeout ()
  "初次等候有上限，遲到的 ServiceReady 仍可觸發來源確認。"
  (tf-jl-maven
    (should (= 60 traceforge-java-lsp--import-timeout))
    (let* ((traceforge-java-lsp--import-timeout 0.1)
           (server (tf-jl-connect)))
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-maven-status) ""))))
      (tf-jl-blocked tf-jl-unknown)
      (tf-jl-message "重新")
      (tf-jl-signal server tf-jl-started)
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-reload ()
  "即使目前是子模組也只送根 POM，收到狀態後再核對所有分頁。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root))
          (uri (eglot-path-to-uri (expand-file-name tf-jl-pom root))))
      (setq second (tf-jl-child root))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources (file-name-directory buffer-file-name)))
      (traceforge-java-lsp-maven-reload)
      (should (equal (list (list server (list :identifiers (vector (list :uri uri))))) tf-jl-updates))
      (tf-jl-blocked tf-jl-loading)
      (with-current-buffer first (tf-jl-blocked tf-jl-loading))
      (should-error (traceforge-java-lsp-maven-reload) :type 'user-error)
      (should (= 1 (length tf-jl-updates)))
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-signal server tf-jl-status)
      (should (= 4 (length tf-jl-queries)))
      (tf-jl-blocked tf-jl-loading)
      (dolist (query (seq-take tf-jl-queries 2)) (tf-jl-answer (tf-jl-sources root) query))
      (should (eq server (traceforge-java-lsp-server)))
      (with-current-buffer first (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-reload-pom ()
  "更新後的首筆 POM 診斷觸發核對，後續診斷不重複觸發。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-error-pom server root nil)
      (tf-jl-error-pom server root tf-jl-artifact)
      (should (= 2 (length tf-jl-queries)))
      (should (stringp (traceforge-java-lsp-server)))
      (tf-jl-answer (tf-jl-sources root))
      (tf-jl-error-pom server root nil)
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-signal server tf-jl-status)
      (should (= 3 (length tf-jl-queries)))
      (tf-jl-blocked tf-jl-loading))))

(ert-deftest tf-jl-maven-reload-timeout ()
  "重新載入逾時後，遲到通知本身不代表已納入。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root)) (traceforge-java-lsp--import-timeout 0.05))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-maven-status) ""))))
      (tf-jl-blocked tf-jl-unknown)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-previous ()
  "更新後收到舊一輪其他分頁的回覆，不得提早放行。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (let ((old (car tf-jl-queries)))
        (with-current-buffer first (traceforge-java-lsp-maven-reload))
        (tf-jl-signal server tf-jl-status)
        (tf-jl-answer (tf-jl-sources root) old)
        (tf-jl-blocked tf-jl-loading)
        (should (= 4 (length tf-jl-queries)))))))

(ert-deftest tf-jl-maven-recheck ()
  "等待路徑重查時拒絕並行，重查成功才通知服務。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (let (deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (traceforge-java-lsp-maven-reload)
        (should deliver)
        (should-error (traceforge-java-lsp-maven-reload) :type 'user-error)
        (should-not tf-jl-updates)
        (funcall deliver tf-jl-check nil)
        (should (= 1 (length tf-jl-updates)))))))

(ert-deftest tf-jl-maven-recheck-lost ()
  "重查只缺 JDK 時提示原因，保留可用服務。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) (problem "找不到 JDK") (message-log-max t))
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (funcall callback nil problem))))
        (traceforge-java-lsp-maven-reload))
      (should-not tf-jl-updates)
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-message tf-jl-included)
      (should (string-search problem (or (current-message) ""))))))

(ert-deftest tf-jl-maven-recheck-timeout ()
  "重查未回呼時限時解除等待，之後才到的回報不做更新。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (should (= 15 traceforge-java-lsp--recheck-timeout))
    (let ((traceforge-java-lsp--recheck-timeout 0.05) deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (traceforge-java-lsp-maven-reload)
        (should deliver)
        (sleep-for 0.2)
        (funcall deliver tf-jl-check nil)
        (should-not tf-jl-updates))
      (traceforge-java-lsp-maven-reload)
      (should (= 1 (length tf-jl-updates))))))

(ert-deftest tf-jl-maven-recheck-close ()
  "發起重查的文件關閉後，另一份文件立即可重試。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (setq second (tf-jl-open root tf-jl-peer))
    (tf-jl-connect)
    (tf-jl-answer (tf-jl-sources root))
    (cl-letf (((symbol-function 'traceforge-java-workspace-check) #'ignore))
      (traceforge-java-lsp-maven-reload))
    (kill-buffer second)
    (with-current-buffer first (traceforge-java-lsp-maven-reload))
    (should (= 1 (length tf-jl-updates)))))

(defun tf-jl-obsolete (server buffers)
  "確認 SERVER 停止且所有 BUFFERS 得到同一則操作說明。"
  (should-not (jsonrpc-running-p server))
  (let ((reason (traceforge-java-lsp-server)))
    (should (stringp reason))
    (should (string-search "重新" reason))
    (dolist (buffer buffers)
      (with-current-buffer buffer
        (should (equal reason (traceforge-java-lsp-server)))
        (should-not (traceforge-java-lsp-maven-status))))))

(ert-deftest tf-jl-maven-delete ()
  "根 POM 移除後開啟新分頁不共用舊服務，既有和新分頁都有提示。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (delete-file (expand-file-name tf-jl-pom root))
      (setq permit nil tf-jl-check (seq-take tf-jl-check 4)
            second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second))
      (should (= 1 (length tf-jl-commands))))))

(ert-deftest tf-jl-maven-transition ()
  "不能把核准的 Maven 分頁交給已存在的純 Java 行程。"
  (tf-jl-maven
    (let ((old tf-jl-check) server)
      (setq tf-jl-check (seq-take old 4) server (tf-jl-ready))
      (setq tf-jl-check old second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second)))))

(ert-deftest tf-jl-maven-check-failed ()
  "子 POM 無效使舊許可失效，即使這次沒收到工具也要停止服務。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) (reason "Maven 設定無法使用。pom.xml 檔案或目錄類型不符"))
      (setq second (tf-jl-open root tf-jl-peer))
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq permit nil) (funcall callback nil reason))))
        (traceforge-java-lsp-start))
      (tf-jl-obsolete server (list first second))
      (should (string-search reason (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-new-mirror ()
  "重新核對得到不同鏡像，不能向原服務送出更新。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq permit (copy-traceforge-maven-option item))
      (setf (traceforge-maven-option-mirror permit) tf-jl-mirror)
      (setq tf-jl-check (append (seq-take tf-jl-check 4) (list permit)))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-obsolete server (list first))
      (should-not tf-jl-updates))))

(ert-deftest tf-jl-maven-personal ()
  "個人設定檔出現時共用連線，缺件提示依最新核對結果更新。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq permit (copy-traceforge-maven-option item))
      (setf (traceforge-maven-option-settings permit) t)
      (setq tf-jl-check (append (seq-take tf-jl-check 4) (list permit))
            second (tf-jl-open root tf-jl-peer))
      (should (eq server (tf-jl-connect)))
      (tf-jl-answer (tf-jl-sources root))
      (tf-jl-error-pom server root tf-jl-artifact)
      (tf-jl-message tf-jl-mirror-var)
      (should (= 1 (length tf-jl-commands))))))

(ert-deftest tf-jl-maven-stop ()
  "停用時停止握手中的 Maven，重複停止無作用。"
  (tf-jl-maven
    (let ((tf-jl-behavior "hold"))
      (traceforge-java-lsp-start)
      (let ((server (traceforge-link-server (traceforge-service-owner))))
        (tf-jl-blocked tf-jl-loading)
        (traceforge-java-lsp-maven-stop)
        (traceforge-java-lsp-maven-stop)
        (tf-jl-obsolete server (list first))))))

(ert-deftest tf-jl-maven-stop-query ()
  "服務結束後忽略遲到的通知與來源根回覆。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (traceforge-java-lsp-stop)
      (let ((before tf-jl-events))
        (tf-jl-signal server tf-jl-status)
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-answer (tf-jl-sources root))
        (should (= before tf-jl-events))
        (should-not (traceforge-java-lsp-maven-status))
        (should (stringp (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-stop-check ()
  "停止時取消同步前的路徑查詢，遲到回覆不通知服務。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (let (deliver cancelled)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback)))
                ((symbol-function 'traceforge-java-workspace-cancel)
                 (lambda () (setq cancelled t))))
        (traceforge-java-lsp-maven-reload)
        (traceforge-java-lsp-stop)
        (should cancelled)
        (funcall deliver tf-jl-check nil)
        (should-not tf-jl-updates)))))

(ert-deftest tf-jl-maven-revoke ()
  "信任撤銷後舊工作階段回覆無效。"
  (tf-jl-maven
    (tf-jl-ask)
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-jl-answer (tf-jl-sources root))
    (should-not (traceforge-java-lsp-maven-status))
    (should (string-search "信任" (traceforge-java-lsp-server)))))

(ert-deftest tf-jl-maven-pure ()
  "純 Java 不處理 Maven 通知，停用 Maven 不停止原連線。"
  (tf-jl-maven
    (setq tf-jl-check (seq-take tf-jl-check 4))
    (let ((server (tf-jl-ready)))
      (tf-jl-signal server tf-jl-started)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-error-pom server root tf-jl-plan)
      (traceforge-java-lsp-maven-stop)
      (should-not (traceforge-java-lsp-maven-status))
      (should-not tf-jl-queries)
      (should (eq server (traceforge-java-lsp-server)))
      (should-error (traceforge-java-lsp-maven-reload) :type 'user-error)
      (should-not tf-jl-updates))))

(ert-deftest tf-jl-maven-recheck-mode ()
  "發起同步的分頁切換模式，不影響下一份分頁重新核對。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (setq second (tf-jl-open root tf-jl-peer))
    (tf-jl-connect)
    (tf-jl-answer (tf-jl-sources root))
    (cl-letf (((symbol-function 'traceforge-java-workspace-check) #'ignore))
      (traceforge-java-lsp-maven-reload))
    (fundamental-mode)
    (with-current-buffer first (traceforge-java-lsp-maven-reload))
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-maven-file-changed ()
  "檔名不同時捨棄原始來源查詢的回覆。"
  (tf-jl-maven
    (tf-jl-ask)
    (let ((before tf-jl-events) (buffer-file-name (expand-file-name tf-jl-peer root)))
      (tf-jl-answer (tf-jl-sources root))
      (should (= before tf-jl-events))
      (should (stringp (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-reload-failed ()
  "若通知無法送出要解除等待，允許重試。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (let ((notify (symbol-function 'jsonrpc-notify)))
      (cl-letf (((symbol-function 'jsonrpc-notify)
                 (lambda (server method params)
                   (if (eq method tf-jl-update) (error "無法傳送")
                     (funcall notify server method params)))))
        (traceforge-java-lsp-maven-reload)))
    (tf-jl-blocked tf-jl-unknown)
    (traceforge-java-lsp-maven-reload)
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-maven-recheck-expired ()
  "重查逾時後才收到撤銷許可的失敗，仍要停止連線並通知所有分頁。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) (traceforge-java-lsp--recheck-timeout 0.05)
          (problem "Maven 設定無法使用。鏡像已失效") deliver)
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources root))
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (traceforge-java-lsp-maven-reload)
        (should deliver)
        (sleep-for 0.2)
        (should (jsonrpc-running-p server))
        (setq permit nil)
        (funcall deliver nil problem))
      (tf-jl-obsolete server (list first second))
      (should (string-search problem (traceforge-java-lsp-server)))
      (should-not tf-jl-updates))))

(defconst tf-jl-model "POM model error" "未列入外掛分類的 POM 錯誤。")
(defconst tf-jl-absent '(:code -32001 :message "sample does not exist") "查不到專案。")

(defun tf-jl-unconfirmed (reason)
  "應先列出 POM 錯誤，再列出來源核對結果 REASON。"
  (tf-jl-blocked reason)
  (tf-jl-blocked tf-jl-model)
  (let ((info (traceforge-java-lsp-maven-status)))
    (should (equal info (traceforge-java-lsp-server)))
    (should (< (string-search tf-jl-model info) (string-search reason info)))))

(ert-deftest tf-jl-maven-report-unknown ()
  "專案不存在時也要先顯示 POM 問題。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-error-pom server root tf-jl-model)
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) tf-jl-absent)
      (tf-jl-unconfirmed tf-jl-unknown)
      (tf-jl-error-pom server root nil)
      (tf-jl-blocked tf-jl-unknown)
      (should-not (string-search tf-jl-model (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-report-outside ()
  "來源不符時，後到的 POM 問題同樣要顯示。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-answer (tf-jl-sources (expand-file-name "src" root)))
      (tf-jl-error-pom server root tf-jl-model)
      (tf-jl-unconfirmed tf-jl-outside)
      (tf-jl-error-pom server root nil)
      (tf-jl-blocked tf-jl-outside)
      (should-not (string-search tf-jl-model (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-report-nearest ()
  "上層問題以最接近的為準，本模組問題優先。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root)) (middle (expand-file-name "outer/" root)))
      (make-directory middle)
      (with-temp-file (expand-file-name tf-jl-pom middle) (insert "<project/>"))
      (setq second (tf-jl-child middle))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources (file-name-directory buffer-file-name)))
      (tf-jl-error-pom server root "parent")
      (tf-jl-error-pom server middle "middle")
      (tf-jl-message "middle")
      (should-not (string-search "parent" (traceforge-java-lsp-maven-status)))
      (tf-jl-error-pom server (file-name-directory buffer-file-name) tf-jl-model)
      (tf-jl-message tf-jl-model)
      (should-not (string-search "middle" (traceforge-java-lsp-maven-status)))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-report-timeout ()
  "沒有 ServiceReady 時，逾時後仍可顯示根 POM 問題。"
  (tf-jl-maven
    (let* ((traceforge-java-lsp--import-timeout 0.1)
           (server (tf-jl-connect)))
      (tf-jl-error-pom server root tf-jl-model)
      (sleep-for 0.25)
      (tf-jl-unconfirmed tf-jl-unknown))))

(ert-deftest tf-jl-maven-report-loading ()
  "重新載入期間暫時隱藏原先的問題。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (traceforge-java-lsp-maven-reload)
      (should (equal tf-jl-loading (traceforge-java-lsp-server)))
      (should (equal tf-jl-loading (traceforge-java-lsp-maven-status))))))

(ert-deftest tf-jl-maven-defer-status ()
  "重新載入後先收到 POM，再收到兩次專案狀態，合併成一筆補查。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-error-pom server root nil)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-signal server tf-jl-status)
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-answer (tf-jl-sources root))
      (should (= 3 (length tf-jl-queries)))
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources (expand-file-name "src" root)))
      (tf-jl-blocked tf-jl-outside))))

(ert-deftest tf-jl-maven-defer-error ()
  "上一筆回覆失敗時，仍執行等待中的核對。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-signal server tf-jl-status)
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) tf-jl-absent)
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-defer-timeout ()
  "上一筆逾時後仍要核對新狀態。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-signal server tf-jl-status)
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :timeout-fn))
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-blocked tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-defer-next ()
  "第二次核對時又收到狀態，仍只保留下一次要求。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (dotimes (i 2)
        (tf-jl-signal server tf-jl-status)
        (tf-jl-answer (tf-jl-sources root))
        (should (= (+ i 2) (length tf-jl-queries)))
        (tf-jl-blocked tf-jl-loading))
      (tf-jl-answer (tf-jl-sources root))
      (should (= 3 (length tf-jl-queries)))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-maven-defer-stop ()
  "服務停止時取消等待中的補查。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-signal server tf-jl-status)
      (traceforge-java-lsp-stop)
      (tf-jl-answer (tf-jl-sources root))
      (should (= 1 (length tf-jl-queries))))))

(ert-deftest tf-jl-maven-defer-old ()
  "其他文件發起新一輪匯入，舊回覆不得補查。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (let ((old (car tf-jl-queries)))
        (tf-jl-signal server tf-jl-status)
        (should (= 3 (length tf-jl-queries)))
        (with-current-buffer first
          (tf-jl-answer (tf-jl-sources root))
          (traceforge-java-lsp-maven-reload))
        (tf-jl-answer (tf-jl-sources root) old)
        (should (= 3 (length tf-jl-queries)))
        (tf-jl-blocked tf-jl-loading)))))

(defconst tf-jl-parent-error
  (concat "Project build error: Non-resolvable parent POM for lab:sample:1.0: The following "
          "artifacts could not be resolved: lab:unknown-parent:pom:1.0 (absent): Cannot "
          "access central (https://repo.maven.apache.org/maven2) in offline mode and the "
          "artifact lab:unknown-parent:pom:1.0 has not been downloaded from it before. and "
          "'parent.relativePath' points at no local POM")
  "隔離樣本缺少父 POM 時的實際回報。")

(ert-deftest tf-jl-maven-report-parent ()
  "離線缺少父 POM 時回報完整座標，不當成外掛失敗。"
  (tf-jl-maven
    (setf (traceforge-maven-option-settings item) t)
    (let ((server (tf-jl-ask)))
      (tf-jl-error-pom server root tf-jl-parent-error)
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) tf-jl-absent)
      (tf-jl-blocked tf-jl-unknown)
      (tf-jl-blocked "lab:unknown-parent:pom:1.0")
      (tf-jl-message tf-jl-repo-var)
      (tf-jl-message tf-jl-mirror-var)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(defconst tf-jl-open-signal :textDocument/didOpen "服務開啟文件的通知。")
(defconst tf-jl-close-signal :textDocument/didClose "服務關閉文件的通知。")
(defvar tf-jl-signals nil "依送出順序記錄文件開關與當時的服務可用性。")
(defvar tf-jl-open-error nil "模擬下一次開啟失敗。")

(defmacro tf-jl-record (&rest body)
  "執行 BODY 並記錄發給 Eglot 服務的文件開關通知。"
  (declare (indent 0))
  `(let ((notify (symbol-function 'jsonrpc-notify)) (tf-jl-signals nil))
     (cl-letf (((symbol-function 'jsonrpc-notify)
                (lambda (target method params)
                  (when (memq method (list tf-jl-open-signal tf-jl-close-signal))
                    (setq tf-jl-signals
                          (append tf-jl-signals
                                  (list (list method target (plist-get params :textDocument)
                                              (traceforge-java-lsp-server))))))
                  (when (and tf-jl-open-error (eq method tf-jl-open-signal))
                    (setq tf-jl-open-error nil)
                    (error "模擬開啟失敗"))
                  (funcall notify target method params))))
       ,@body)))

(defun tf-jl-reopened (server &optional entries)
  "核對目前文件在 SERVER 上的補送內容。ENTRIES 預設為全部通知。"
  (let* ((pair (or entries tf-jl-signals))
         (uri (eglot-path-to-uri buffer-file-name))
         (document (nth 2 (cadr pair))))
    (should (equal (mapcar #'car pair) (list tf-jl-close-signal tf-jl-open-signal)))
    (dolist (signal pair)
      (should (eq server (cadr signal)))
      (should (equal uri (plist-get (nth 2 signal) :uri)))
      (should (equal tf-jl-loading (nth 3 signal))))
    (should (equal (plist-get document :text) (buffer-substring-no-properties (point-min) (point-max))))
    (should (eq server (traceforge-java-lsp-server)))))

(ert-deftest tf-jl-maven-restore-cleared ()
  "先清除建置失敗，確認已納入後才補送一次。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)
        (tf-jl-signal server tf-jl-status)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-error-pom server root nil)
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-confirmed ()
  "先確認已納入，建置失敗清除時才補送。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-blocked tf-jl-plugin)
        (should-not tf-jl-signals)
        (tf-jl-error-pom server root nil)
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-parent ()
  "父 POM 離線缺件修復後，跨重新載入保留補送需求。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-error-pom server root tf-jl-parent-error)
      (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) tf-jl-absent)
      (tf-jl-record
        (traceforge-java-lsp-maven-reload)
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-before-open ()
  "接管文件時已有建置失敗，首次來源確認前清除。"
  (tf-jl-maven
    (traceforge-java-lsp-start)
    (let ((server (traceforge-link-server (traceforge-service-owner))))
      (should-not (eglot-managed-p))
      (tf-jl-error-pom server root tf-jl-plan)
      (tf-jl-until (lambda () (eglot-managed-p)))
      (tf-jl-record
        (tf-jl-error-pom server root nil)
        (tf-jl-signal server tf-jl-started)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-before-query ()
  "接管後、首次核對前收到及清除問題。"
  (tf-jl-maven
    (let ((server (tf-jl-connect)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (tf-jl-signal server tf-jl-started)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-files ()
  "同一模組兩份已接管文件各收到一組完整通知。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources root))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (should (= 4 (length tf-jl-signals)))
        (dolist (buffer (list first second))
          (with-current-buffer buffer
            (let* ((uri (eglot-path-to-uri buffer-file-name))
                   (events (seq-filter (lambda (e) (equal uri (plist-get (nth 2 e) :uri)))
                                       tf-jl-signals)))
              (tf-jl-reopened server events))))))))

(ert-deftest tf-jl-maven-restore-module ()
  "上層建置失敗後只補送根目錄文件，子模組不受影響。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (setq second (tf-jl-child root))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources (file-name-directory buffer-file-name)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (with-current-buffer first (tf-jl-reopened server))
        (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-restore-dirty ()
  "補送包含未儲存內容，游標、復原紀錄、主模式、捲動位置與磁碟不變。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (unwind-protect
          (progn
            (goto-char (point-max))
            (insert "// 未儲存\n")
            (let ((undo buffer-undo-list) (pos (point)) (start (window-start))
                  (tick (buffer-chars-modified-tick)) (mode major-mode)
                  (file buffer-file-name))
              (tf-jl-record
                (tf-jl-error-pom server root tf-jl-plan)
                (tf-jl-error-pom server root nil)
                (tf-jl-reopened server))
              (should (buffer-modified-p))
              (should (eq undo buffer-undo-list))
              (should (eq mode major-mode))
              (should (= tick (buffer-chars-modified-tick)))
              (should (= pos (point)))
              (should (= start (window-start)))
              (with-temp-buffer
                (insert-file-contents file)
                (should (equal (buffer-string) "class Test {}\n")))))
        (set-buffer-modified-p nil)))))

(ert-deftest tf-jl-maven-restore-again ()
  "同一檔案再次失敗、恢復時可以再次補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (dotimes (_ 2)
        (tf-jl-record
          (tf-jl-error-pom server root tf-jl-plan)
          (tf-jl-error-pom server root nil)
          (tf-jl-reopened server))))))

(ert-deftest tf-jl-maven-restore-open-error ()
  "補送開啟失敗後禁止自動重試，手動載入可恢復。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) (tf-jl-open-error t))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (tf-jl-blocked tf-jl-unknown)
        (tf-jl-message "重新")
        (tf-jl-signal server tf-jl-status)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-blocked tf-jl-unknown)
        (should (= 2 (length tf-jl-signals))))
      (tf-jl-record
        (traceforge-java-lsp-maven-reload)
        (tf-jl-signal server tf-jl-status)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-deferred ()
  "有待處理的來源確認時，最後一次回覆才可補送。"
  (tf-jl-maven
    (let ((server (tf-jl-ask)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-signal server tf-jl-status)
        (tf-jl-error-pom server root nil)
        (tf-jl-answer (tf-jl-sources root))
        (should-not tf-jl-signals)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(ert-deftest tf-jl-maven-restore-new-file ()
  "修復後新開的分頁不需要補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (tf-jl-error-pom server root nil)
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (tf-jl-record
        (tf-jl-answer (tf-jl-sources root))
        (should-not tf-jl-signals)
        (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-maven-restore-artifact ()
  "一般缺件和警告都不觸發補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-artifact)
        (tf-jl-error-pom server root nil)
        (tf-jl-publish server (eglot-path-to-uri (expand-file-name tf-jl-pom root))
                       (vector (list :severity 2 :message tf-jl-plan)))
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)))))

(ert-deftest tf-jl-maven-restore-plain ()
  "純 Java 不補送開關通知。"
  (tf-jl
    (let ((server (tf-jl-ready)))
      (tf-jl-record
        (tf-jl-error-pom server root tf-jl-plan)
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)))))

(ert-deftest tf-jl-maven-restore-stop ()
  "服務結束後的清除通知不補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (traceforge-java-lsp-stop)
      (tf-jl-record
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)))))

(ert-deftest tf-jl-maven-restore-revoke ()
  "信任失效後的清除通知不補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (traceforge-trust-update (list (cons root 'preview)))
      (tf-jl-record
        (tf-jl-error-pom server root nil)
        (should-not tf-jl-signals)))))

(ert-deftest tf-jl-maven-restore-rename ()
  "文件名稱已不同時不補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (let ((buffer-file-name (expand-file-name tf-jl-peer root)))
        (tf-jl-record
          (tf-jl-error-pom server root nil)
          (should-not tf-jl-signals))))))

(ert-deftest tf-jl-maven-report-long ()
  "截短診斷前先辨認離線缺少父 POM 的訊息。"
  (tf-jl-maven
    (setf (traceforge-maven-option-settings item) t)
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root (replace-regexp-in-string "lab:sample" (make-string 550 ?x)
                                                            tf-jl-parent-error t t))
      (tf-jl-message tf-jl-mirror-var)
      (should (< (length (traceforge-java-lsp-maven-status)) 1024)))))

(ert-deftest tf-jl-maven-restore-joined ()
  "建置失敗期間才加入同模組的第二份文件也要補送。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (tf-jl-error-pom server root tf-jl-plan)
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (tf-jl-error-pom server root nil)
      (tf-jl-record
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-reopened server)))))

(defconst tf-jl-g-home "工具 Gradle 8.5" "分發目錄名。")
(defconst tf-jl-g-build "build.gradle" "根建置檔名。")
(defconst tf-jl-g-settings "settings.gradle" "根設定檔名。")
(defconst tf-jl-g-props "gu/gradle.properties" "使用者設定檔的相對路徑。")
(defconst tf-jl-g-data "GRADLE_RO_DEP_CACHE" "核准的唯讀相依快取。")
(defconst tf-jl-g-nature "org.eclipse.buildship.core.gradleprojectnature" "Gradle 專案性質。")
(defconst tf-jl-g-loading "正在匯入 Gradle" "等待通知或核對中。")
(defconst tf-jl-g-included "已納入 Gradle 專案" "目前文件已可查詢。")
(defconst tf-jl-g-missing "Unresolved dependency: lab:tools:1.0" "缺少相依套件。")
(defconst tf-jl-g-failure "The supplied phased action failed with an exception." "匯入失敗。")
(defconst tf-jl-g-reason "Plugin 'lab' not found" "具體失敗原因。")
(defconst tf-jl-g-pending "Gradle 工作可能仍在進行" "停止時的背景工作提示。")

(defmacro tf-jl-gradle (&rest body)
  "在隔離專案內以已核准的 Gradle 選項執行 BODY。"
  (declare (indent 0))
  `(tf-jl
     (let* ((home (expand-file-name tf-jl-g-home base))
            (deps (expand-file-name "唯讀 副本" base))
            (item (make-traceforge-gradle-option
                   :root root :java java :session (traceforge-trust-ui-session)
                   :home home :cache deps :settings tf-jl-g-settings :build tf-jl-g-build))
            (traceforge-java-workspace--option item)
            (traceforge-java-workspace--allowed t)
            (tf-jl-queries nil) (tf-jl-updates nil)
            (mock (tf-jl-mock (symbol-function 'jsonrpc-async-request)
                              (symbol-function 'jsonrpc-notify))))
       (setq tf-jl-check (append tf-jl-check (list item)))
       (cl-letf (((symbol-function 'jsonrpc-async-request) (car mock))
                 ((symbol-function 'jsonrpc-notify) (cadr mock)))
         ,@body))))

(defun tf-jl-g-connect ()
  "確認核准後確實建立服務，再等候接管。"
  (traceforge-java-lsp-start)
  (should (or (traceforge-service-owner) (error "未建立 Gradle 服務。%s" (traceforge-java-lsp-server))))
  (tf-jl-until (lambda () (eglot-managed-p)))
  (eglot-current-server))

(defun tf-jl-g-ask ()
  "模擬初次就緒。"
  (let ((server (tf-jl-g-connect)))
    (tf-jl-signal server tf-jl-started)
    (should (= 1 (length tf-jl-queries)))
    server))

(defun tf-jl-g-sources (path)
  "回報 Gradle 來源 PATH。"
  (plist-put (tf-jl-sources path) :org.eclipse.jdt.ls.core.natureIds (vector tf-jl-g-nature)))

(defun tf-jl-g-loaded (root)
  "確認 ROOT 已納入。"
  (let ((server (tf-jl-g-ask)))
    (tf-jl-answer (tf-jl-g-sources root))
    (should (eq server (traceforge-java-lsp-server)))
    server))

(defun tf-jl-g-error (server path text)
  "向 SERVER 回報 PATH 的錯誤 TEXT，nil 表示清除。"
  (tf-jl-publish server (eglot-path-to-uri path) (if text (vector (list :severity 1 :message text)) [])))

(defun tf-jl-g-hint (expected)
  "確認匯入提示含 EXPECTED。"
  (should (string-search expected (or (traceforge-java-lsp-import-status) ""))))

(defun tf-jl-g-blocked (expected)
  "匯入提示和查詢都含 EXPECTED。"
  (tf-jl-g-hint expected)
  (should (stringp (traceforge-java-lsp-server)))
  (should (string-search expected (traceforge-java-lsp-server))))

(ert-deftest tf-jl-g-denied ()
  "攔下過期的許可，不能誤稱 Maven。"
  (tf-jl-gradle
    (setq traceforge-java-workspace--allowed nil)
    (tf-jl-denied "Gradle 許可")
    (should-not (file-exists-p (expand-file-name tf-jl-prefix user-emacs-directory)))))

(ert-deftest tf-jl-g-key ()
  "快取鍵精確包含正規化路徑、設定與建置檔名，與舊模式分開。"
  (tf-jl-gradle
    (let* ((parts (list (directory-file-name root) jdk "gradle" home deps tf-jl-g-settings tf-jl-g-build))
           (bytes (encode-coding-string (downcase (string-join parts "\n")) 'utf-8-unix))
           (key (substring (secure-hash 'sha256 bytes) 0 24))
           (cache (traceforge-java-lsp--cache root jdk item))
           (maven (make-traceforge-maven-option :repository deps)))
      (should (equal cache (expand-file-name (concat tf-jl-prefix key) user-emacs-directory)))
      (should-not (equal cache (traceforge-java-lsp--cache root jdk)))
      (should-not (equal cache (traceforge-java-lsp--cache root jdk maven)))
      (setf (traceforge-gradle-option-home item) (upcase home)
            (traceforge-gradle-option-cache item) (concat deps "/"))
      (should (equal cache (traceforge-java-lsp--cache root jdk item))))))

(ert-deftest tf-jl-g-key-empty ()
  "無根建置檔及相依快取時保留兩個空欄位。"
  (tf-jl-gradle
    (setf (traceforge-gradle-option-build item) nil (traceforge-gradle-option-cache item) nil)
    (let* ((parts (list (directory-file-name root) jdk "gradle" home "" tf-jl-g-settings ""))
           (bytes (encode-coding-string (downcase (string-join parts "\n")) 'utf-8-unix)))
      (should (equal (file-name-nondirectory (traceforge-java-lsp--cache root jdk item))
                     (substring (secure-hash 'sha256 bytes) 0 24))))))

(ert-deftest tf-jl-g-env ()
  "只傳入核准路徑，不繼承任何啟動選項。"
  (tf-jl-gradle
    (dolist (name (append tf-jl-poison (list tf-jl-g-data "GRADLE_OPTS" "GRADLE_HOME")))
      (setenv name "forbidden"))
    (tf-jl-g-connect)
    (let ((process-environment tf-jl-env)
          (locale-coding-system (intern (format "cp%d" w32-ansi-code-page)))
          (cache (tf-jl-cache-dir)))
      (should (equal (getenv tf-jl-g-data) deps))
      (should (equal (getenv "GRADLE_HOME") home))
      (should (equal (getenv "GRADLE_USER_HOME") (expand-file-name "gu" cache)))
      (should-not (getenv "GRADLE_OPTS"))
      (dolist (key (remove "JAVA_TOOL_OPTIONS" (remove "GRADLE_USER_HOME" tf-jl-poison)))
        (should-not (getenv key)))
      (should (equal (getenv "JAVA_TOOL_OPTIONS")
                     (format "\"-Duser.home=%s/home\" \"-Djava.io.tmpdir=%s/tmp\" \"-Djdk.net.hosts.file=%s/offline.hosts\""
                             cache cache cache)))
      (should (eq t (tf-jl-owner (expand-file-name tf-jl-guard cache))))
      (should (file-regular-p (expand-file-name tf-jl-record cache)))
      (should (equal tf-jl-loopback (tf-jl-hosts-read (expand-file-name tf-jl-hosts cache))))
      (should-not (file-exists-p (expand-file-name tf-jl-user cache))))))

(ert-deftest tf-jl-g-no-deps ()
  "未核准相依快取時不傳個人快取。"
  (tf-jl-gradle
    (setenv tf-jl-g-data "forbidden")
    (setf (traceforge-gradle-option-cache item) nil)
    (tf-jl-g-connect)
    (let ((process-environment tf-jl-env)) (should-not (getenv tf-jl-g-data)))))

(ert-deftest tf-jl-g-properties ()
  "重啟前覆寫可能殘留的設定。"
  (tf-jl-gradle
    (tf-jl-g-connect)
    (let* ((cache (tf-jl-cache-dir))
           (file (expand-file-name tf-jl-g-props cache))
           (expected (concat "org.gradle.daemon.idletimeout=15000\n"
                             "org.gradle.java.installations.auto-download=false\n"
                             "org.gradle.java.installations.auto-detect=false\n"
                             "org.gradle.workers.max=2\norg.gradle.jvmargs=-Xmx1G\n")))
      (should (equal expected (tf-jl-hosts-read file)))
      (traceforge-java-lsp-stop)
      (with-temp-file file (insert "org.gradle.workers.max=5"))
      (tf-jl-g-connect)
      (should (equal expected (tf-jl-hosts-read file))))))

(ert-deftest tf-jl-g-unwritable ()
  "無法發布 Gradle 設定時不啟動。"
  (tf-jl-gradle
    (make-directory (expand-file-name tf-jl-g-props (traceforge-java-lsp--cache root jdk item)) t)
    (tf-jl-denied "gradle.properties")))

(ert-deftest tf-jl-g-unrepresentable ()
  "不能用系統字碼頁傳遞相依快取就不啟動。"
  (tf-jl-gradle
    (let ((check (symbol-function 'traceforge-workspace-coding)))
      (cl-letf (((symbol-function 'traceforge-workspace-coding)
                 (lambda (paths) (unless (member deps paths) (funcall check paths)))))
        (tf-jl-denied "字碼頁")))))

(ert-deftest tf-jl-g-init ()
  "根建置檔與目前文件各一個，保留 Java 查詢設定。"
  (tf-jl-gradle
    (tf-jl-g-connect)
    (let* ((packet (tf-jl-packet log "initialize"))
           (opts (plist-get packet :initializationOptions))
           (settings (plist-get (plist-get opts :settings) :java)))
      (should (member "-Djava.import.generatesMetadataFilesAtProjectRoot=false" (car tf-jl-commands)))
      (should (equal (plist-get opts :projectConfigurations)
                     (vector (eglot-path-to-uri (expand-file-name tf-jl-g-build root)))))
      (should (equal (plist-get opts :triggerFiles) (vector (eglot-path-to-uri buffer-file-name))))
      (should (eq (plist-get (plist-get opts :extendedClientCapabilities) :classFileContentsSupport) t))
      (tf-jl-import-order settings)
      (should (eq (plist-get (plist-get settings :signatureHelp) :enabled) t))
      (should (equal "projectOnly" (plist-get (plist-get settings :search) :scope)))
      (should (equal [] (plist-get (plist-get settings :project) :referencedLibraries)))
      (should (eq :false (plist-get (plist-get settings :telemetry) :enabled))))))

(ert-deftest tf-jl-g-config ()
  "初始化與設定回覆固定同一份離線 Gradle 組態。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-connect))
           (cache (tf-jl-cache-dir))
           (opts (plist-get (tf-jl-packet log "initialize") :initializationOptions))
           (settings (plist-get (plist-get opts :settings) :java))
           (reply (eglot-handle-request server 'workspace/configuration :items [(:section "java")]))
           (imports (plist-get settings :import))
           (gradle (plist-get imports :gradle))
           (ls (plist-get (plist-get settings :jdt) :ls))
           (maven (plist-get imports :maven)))
      (should (eq (plist-get maven :enabled) :false))
      (should (eq (plist-get gradle :enabled) t))
      (should-not (plist-member gradle :version))
      (should (equal home (plist-get gradle :home)))
      (should (equal jdk (plist-get (plist-get gradle :java) :home)))
      (should (equal (expand-file-name "gu" cache) (plist-get (plist-get gradle :user) :home)))
      (should (equal ["--offline"] (plist-get gradle :arguments)))
      (should (equal ["-Xmx1G"] (plist-get gradle :jvmArguments)))
      (dolist (key '(:wrapper :annotationProcessing))
        (should (eq :false (plist-get (plist-get gradle key) :enabled))))
      (dolist (tool (list maven gradle))
        (should (eq t (plist-get (plist-get tool :offline) :enabled))))
      (dolist (key '(:androidSupport :protobufSupport :aspectjSupport :kotlinSupport
                     :groovySupport :scalaSupport))
        (should (eq :false (plist-get (plist-get ls key) :enabled))))
      (should (eq :false (plist-get (plist-get settings :autobuild) :enabled)))
      (should (equal "disabled" (plist-get (plist-get settings :configuration) :updateBuildConfiguration)))
      (dolist (key '(:updateSnapshots :downloadSources))
        (should (eq :false (plist-get (plist-get settings :maven) key))))
      (tf-jl-import-order settings)
      (should (equal (vector settings)
                     (json-parse-string (jsonrpc--json-encode reply) :object-type 'plist))))))

(ert-deftest tf-jl-g-wait ()
  "握手後等候 ServiceReady，禁止提早查詢或同步。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-connect)))
      (tf-jl-signal server tf-jl-status)
      (should (eq 'starting (traceforge-java-lsp-status)))
      (tf-jl-g-blocked tf-jl-g-loading)
      (should-not tf-jl-queries)
      (should-error (traceforge-java-lsp-import-reload) :type 'user-error)
      (should-not tf-jl-updates))))

(ert-deftest tf-jl-g-in-scope ()
  "Windows 路徑和 Gradle 性質相符才交付服務。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (should (eq (traceforge-java-lsp-status) 'ready))
    (should (equal (traceforge-java-lsp-import-status) tf-jl-g-included))))

(ert-deftest tf-jl-g-wrong-nature ()
  "不能接受只有 Maven 性質的文件。"
  (tf-jl-gradle
    (tf-jl-g-ask)
    (tf-jl-answer (tf-jl-sources root))
    (tf-jl-g-blocked "不屬於已匯入的 Gradle")))

(ert-deftest tf-jl-g-wrong-folder ()
  "相同前綴不代表在來源目錄內。"
  (tf-jl-gradle
    (tf-jl-g-ask)
    (tf-jl-answer (tf-jl-g-sources (expand-file-name "Main" root)))
    (tf-jl-g-blocked "不屬於已匯入的 Gradle")))

(ert-deftest tf-jl-g-unknown ()
  "服務無法確認檔案歸屬時提示核對根設定檔。"
  (tf-jl-gradle
    (tf-jl-g-ask)
    (funcall (plist-get (nth 2 (car tf-jl-queries)) :error-fn) tf-jl-absent)
    (tf-jl-g-blocked "無法確認 Gradle")
    (tf-jl-g-hint "根設定檔")))

(defun tf-jl-g-expect-update (server path)
  "向 SERVER 重新載入，核對只送一份 PATH。"
  (let ((uri (eglot-path-to-uri path)))
    (traceforge-java-lsp-import-reload)
    (should (equal (list (list server (list :identifiers (vector (list :uri uri))))) tf-jl-updates))
    (tf-jl-g-blocked tf-jl-g-loading)
    (should-error (traceforge-java-lsp-import-reload) :type 'user-error)
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-g-kts ()
  "使用根 Kotlin 建置檔初始化與同步，狀態回報後再核對。"
  (tf-jl-gradle
    (setf (traceforge-gradle-option-build item) "build.gradle.kts"
          (traceforge-gradle-option-settings item) "settings.gradle.kts")
    (let* ((server (tf-jl-g-loaded root))
           (path (expand-file-name "build.gradle.kts" root))
           (opts (plist-get (tf-jl-packet log "initialize") :initializationOptions)))
      (should (equal (plist-get opts :projectConfigurations) (vector (eglot-path-to-uri path))))
      (tf-jl-g-expect-update server path)
      (tf-jl-signal server tf-jl-status)
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-g-settings-only ()
  "無根建置檔時使用根設定檔，診斷到達後開始核對一次。"
  (tf-jl-gradle
    (setf (traceforge-gradle-option-build item) nil)
    (let* ((server (tf-jl-g-loaded root))
           (path (expand-file-name tf-jl-g-settings root))
           (opts (plist-get (tf-jl-packet log "initialize") :initializationOptions)))
      (should (equal (plist-get opts :projectConfigurations) (vector (eglot-path-to-uri path))))
      (tf-jl-g-expect-update server path)
      (tf-jl-g-error server path nil)
      (tf-jl-g-error server path nil)
      (should (= 2 (length tf-jl-queries)))
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-g-recheck ()
  "重查中不能再次同步，許可失效不發通知。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check) (lambda (fn) (setq deliver fn))))
        (traceforge-java-lsp-import-reload)
        (should (string-search "Gradle" (error-message-string
                                         (should-error (traceforge-java-lsp-import-reload)
                                                       :type 'user-error))))
        (setq traceforge-java-workspace--allowed nil)
        (funcall deliver nil "請再確認 Gradle")
        (should-not tf-jl-updates)
        (tf-jl-obsolete server (list first))))))

(ert-deftest tf-jl-g-to-pure ()
  "根標記消失後不讓純 Java 加入舊 Gradle 連線。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (setq tf-jl-check (seq-take tf-jl-check 4)
            traceforge-java-workspace--option nil
            second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second))
      (should-not (traceforge-java-lsp-import-status)))))

(ert-deftest tf-jl-g-from-pure ()
  "載入 Gradle 時舊純 Java 連線失效，提示不提 Maven。"
  (tf-jl-gradle
    (let ((old tf-jl-check) server)
      (setq tf-jl-check (seq-take old 4) server (tf-jl-ready))
      (setq tf-jl-check old second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second))
      (should-not (string-search "Maven" (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-g-to-maven ()
  "Gradle 改用 Maven 時不沿用舊連線。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root))
          (new (make-traceforge-maven-option :root root :repository deps
                                             :session (traceforge-trust-ui-session))))
      (setq traceforge-java-workspace--option new
            tf-jl-check (append (seq-take tf-jl-check 4) (list new))
            second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second)))))

(ert-deftest tf-jl-g-stop ()
  "只有共用停止能停止 Gradle，Maven 介面視為沒有連線。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (should-not (traceforge-java-lsp-maven-status))
      (should-error (traceforge-java-lsp-maven-reload) :type 'user-error)
      (traceforge-java-lsp-maven-stop)
      (should-not tf-jl-updates)
      (should (eq server (traceforge-java-lsp-server)))
      (traceforge-java-lsp-import-stop)
      (should-not (jsonrpc-running-p server))
      (should-not (traceforge-java-lsp-import-status)))))

(ert-deftest tf-jl-g-maven ()
  "共用介面可查詢、同步與停止 Maven。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (should (equal tf-jl-included (traceforge-java-lsp-import-status)))
      (traceforge-java-lsp-import-reload)
      (should (equal tf-jl-loading (traceforge-java-lsp-import-status)))
      (should (= 1 (length tf-jl-updates)))
      (traceforge-java-lsp-import-stop)
      (should-not (jsonrpc-running-p server)))))

(ert-deftest tf-jl-g-pure ()
  "共用介面拒絕同步純 Java，停用匯入也不影響純 Java。"
  (tf-jl
    (let ((server (tf-jl-ready)))
      (should-error (traceforge-java-lsp-import-reload) :type 'user-error)
      (should-not (traceforge-java-lsp-import-status))
      (traceforge-java-lsp-import-stop)
      (should (eq server (traceforge-java-lsp-server))))))

(defun tf-jl-g-stop-warning ()
  "停止 Java，檢查當次是否提示仍在進行。"
  (let ((pos (with-current-buffer "*Messages*" (point-max))))
    (traceforge-java-lsp-stop)
    (with-current-buffer "*Messages*"
      (save-excursion
        (goto-char pos)
        (search-forward tf-jl-g-pending nil t)))))

(ert-deftest tf-jl-g-timeout ()
  "逾時不殺服務，之後撤銷信任仍提示。"
  (tf-jl-gradle
    (should (equal 180 traceforge-java-lsp--gradle-timeout))
    (let* ((traceforge-java-lsp--gradle-timeout 0.1)
           (server (tf-jl-g-connect)))
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-import-status) ""))))
      (should (jsonrpc-running-p server))
      (traceforge-trust-update (list (cons root 'preview)))
      (should (tf-jl-g-stop-warning))
      (should-not (jsonrpc-running-p server)))))

(ert-deftest tf-jl-g-reload-timeout ()
  "逾時後可接受通知恢復查詢，未確認更新結束仍須提示。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root))
          (traceforge-java-lsp--gradle-timeout 0.1))
      (traceforge-java-lsp-import-reload)
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-import-status) ""))))
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq server (traceforge-java-lsp-server)))
      (should (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-revoked ()
  "撤銷信任後不能套用遲來的設定查詢。"
  (tf-jl-gradle
    (tf-jl-g-ask)
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-jl-answer (tf-jl-g-sources root))
    (should-not (traceforge-java-lsp-import-status))
    (should (string-search "信任" (traceforge-java-lsp-server)))))

(ert-deftest tf-jl-g-missing ()
  "未開啟的根建置檔出現缺件時保留導覽，不補送。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (path (expand-file-name tf-jl-g-build root)))
      (tf-jl-record
        (tf-jl-g-error server path tf-jl-g-missing)
        (tf-jl-g-hint "Gradle 缺件")
        (tf-jl-g-hint "lab:tools:1.0")
        (tf-jl-g-hint "TRACEFORGE_GRADLE_DEPENDENCY_CACHE")
        (should (eq 'ready (traceforge-java-lsp-status)))
        (should (eq server (traceforge-java-lsp-server)))
        (tf-jl-g-error server path nil)
        (tf-jl-g-hint tf-jl-g-included)
        (should-not tf-jl-signals)))))

(ert-deftest tf-jl-g-startup ()
  "路徑太長時仍顯示腳本行號，單行且限制篇幅。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (tf-jl-g-error server root (concat tf-jl-g-failure "\n" (make-string 520 ?x)
                                        "\nstartup failed:\nbuild.gradle: 1: Unexpected input\t"
                                        (make-string 500 ?y)))
      (tf-jl-g-blocked "Gradle 匯入失敗")
      (tf-jl-g-blocked "build.gradle: 1: Unexpected input")
      (let ((text (traceforge-java-lsp-import-status)))
        (should-not (string-match-p "[\n\r\t]" text))
        (should-not (string-search (make-string 10 ?x) text))
        (should (< (length text) 520))))))

(ert-deftest tf-jl-g-plugin ()
  "沒有編譯錯誤段落時去掉固定前言，先列具體錯誤與無法確認的原因。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-ask)))
      (tf-jl-g-error server root (concat tf-jl-g-failure "\n" tf-jl-g-reason))
      (tf-jl-answer nil)
      (tf-jl-g-blocked tf-jl-g-reason)
      (tf-jl-g-hint "無法確認 Gradle")
      (should-not (string-search tf-jl-g-failure (traceforge-java-lsp-import-status))))))

(ert-deftest tf-jl-g-empty-detail ()
  "只有失敗前言時仍判定為匯入失敗。"
  (tf-jl-gradle
    (tf-jl-g-error (tf-jl-g-loaded root) root tf-jl-g-failure)
    (tf-jl-g-blocked tf-jl-g-failure)))

(ert-deftest tf-jl-g-separate ()
  "同目錄不同診斷各自記錄，清掉根錯誤時保留缺件。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root)) (path (expand-file-name tf-jl-g-build root)))
      (tf-jl-g-error server root tf-jl-g-failure)
      (tf-jl-publish server (eglot-path-to-uri path)
                     (vector (list :severity 1 :message "次要")
                             (list :severity 2 :message tf-jl-g-failure)
                             (list :severity 1 :message tf-jl-g-missing)))
      (tf-jl-g-blocked "Gradle 匯入失敗")
      (tf-jl-g-error server root nil)
      (tf-jl-g-hint tf-jl-g-missing)
      (should (eq server (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-g-nested ()
  "子模組不需要自備建置檔即可顯示根問題，同類以最近一層為先。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root))
           (child (expand-file-name "app/" root))
           (path (expand-file-name "build.gradle.kts" child)))
      (make-directory child)
      (setq second (tf-jl-open child tf-jl-peer))
      (tf-jl-g-connect)
      (tf-jl-answer (tf-jl-g-sources child))
      (tf-jl-g-error server (expand-file-name tf-jl-g-settings root) tf-jl-g-missing)
      (tf-jl-g-hint tf-jl-g-missing)
      (tf-jl-g-error server path "Unresolved dependency: app:other:2")
      (tf-jl-g-hint "app:other:2")
      (with-current-buffer first (tf-jl-g-hint tf-jl-g-missing))
      (tf-jl-g-error server root tf-jl-g-failure)
      (tf-jl-g-blocked tf-jl-g-failure)
      (with-current-buffer first (tf-jl-g-blocked tf-jl-g-failure)))))

(ert-deftest tf-jl-g-child-failure ()
  "子模組錯誤不阻擋根目錄文件。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root))
           (child (expand-file-name "app/" root)))
      (make-directory child)
      (tf-jl-g-error server (expand-file-name tf-jl-g-build child) tf-jl-g-failure)
      (setq second (tf-jl-open child tf-jl-peer))
      (tf-jl-g-connect)
      (tf-jl-answer (tf-jl-g-sources child))
      (tf-jl-g-blocked tf-jl-g-failure)
      (with-current-buffer first (should (eq server (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-g-uri ()
  "略過非本機、跳脫、其他專案、非根設定檔及 POM，不開檔。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (prefix (concat (eglot-path-to-uri root) "/")) (files (buffer-list)))
      (dolist (uri (list "file://host/dir/build.gradle" "https://host/settings.gradle"
                         (eglot-path-to-uri base) (eglot-path-to-uri (expand-file-name tf-jl-g-build base))
                         (concat prefix "%2e%2e/build.gradle") (concat prefix "%5cbuild.gradle")
                         (concat prefix "/build.gradle") (concat prefix "bad%3a/build.gradle")
                         (concat prefix "app/settings.gradle") (concat prefix "notbuild.gradle")
                         (concat prefix tf-jl-pom)))
        (tf-jl-publish server uri (vector (list :severity 1 :message tf-jl-g-failure))))
      (tf-jl-g-hint tf-jl-g-included)
      (should-not (seq-find (lambda (b) (and (buffer-file-name b) (not (memq b files))))
                            (buffer-list))))))

(ert-deftest tf-jl-g-other ()
  "一般錯誤保留導覽，清空時移除提示。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (tf-jl-g-error server root "其他錯誤")
      (tf-jl-g-hint "其他錯誤")
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-g-error server root nil)
      (tf-jl-g-hint tf-jl-g-included))))

(defun tf-jl-g-reopened (server)
  "確認只向 SERVER 補送一次，內容來自緩衝區。"
  (should (equal (mapcar #'car tf-jl-signals) (list tf-jl-close-signal tf-jl-open-signal)))
  (dolist (entry tf-jl-signals)
    (should (eq server (cadr entry)))
    (should (equal tf-jl-g-loading (nth 3 entry))))
  (should (equal (plist-get (nth 2 (cadr tf-jl-signals)) :text) (buffer-string)))
  (should (eq server (traceforge-java-lsp-server))))

(ert-deftest tf-jl-g-dirty ()
  "同步先清除根目錄錯誤，核對成功後只補送一次最新未儲存內容。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-ask)) (file buffer-file-name))
      (tf-jl-g-error server root tf-jl-g-failure)
      (tf-jl-answer nil)
      (unwind-protect
          (tf-jl-record
            (insert "// 尚未儲存\n")
            (traceforge-java-lsp-import-reload)
            (tf-jl-g-error server root nil)
            (should-not tf-jl-signals)
            (tf-jl-answer (tf-jl-g-sources root))
            (tf-jl-g-reopened server)
            (tf-jl-signal server tf-jl-status)
            (tf-jl-answer (tf-jl-g-sources root))
            (tf-jl-g-reopened server)
            (should (buffer-modified-p))
            (with-temp-buffer
              (insert-file-contents file)
              (should (equal (buffer-string) "class Test {}\n"))))
        (set-buffer-modified-p nil)))))

(ert-deftest tf-jl-g-cleared-last ()
  "先確認來源時仍受阻，清除所有阻擋錯誤後只補送一次。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-ask)) (path (expand-file-name tf-jl-g-settings root)))
      (tf-jl-record
        (tf-jl-g-error server root tf-jl-g-failure)
        (tf-jl-g-error server path tf-jl-g-failure)
        (tf-jl-answer (tf-jl-g-sources root))
        (tf-jl-g-error server root nil)
        (tf-jl-g-blocked tf-jl-g-failure)
        (should-not tf-jl-signals)
        (tf-jl-g-error server path nil)
        (tf-jl-g-error server path nil)
        (tf-jl-g-reopened server)))))

(ert-deftest tf-jl-g-from-maven ()
  "核准 Gradle 後停止原本的 Maven 服務。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root))
           (new (make-traceforge-gradle-option :root root :java java :home base
                                               :session (traceforge-trust-ui-session)
                                               :settings tf-jl-g-settings))
           (traceforge-java-workspace--option new)
           (traceforge-java-workspace--allowed t))
      (setq permit nil tf-jl-check (append (seq-take tf-jl-check 4) (list new))
            second (tf-jl-open root tf-jl-peer))
      (traceforge-java-lsp-start)
      (tf-jl-obsolete server (list first second))
      (should-not (string-search "Maven 許可" (traceforge-java-lsp-server))))))

(ert-deftest tf-jl-g-busy ()
  "無法取得 Gradle 快取鎖時不寫設定或啟動。"
  (tf-jl-gradle
    (let ((cache (traceforge-java-lsp--cache root jdk item)))
      (cl-letf (((symbol-function 'file-locked-p) (lambda (_) "other")))
        (tf-jl-denied tf-jl-busy))
      (should-not (file-exists-p (expand-file-name tf-jl-g-props cache))))))

(ert-deftest tf-jl-g-reload-stop ()
  "同步尚未回報就停止時留下提示，遲到的通知無效。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (traceforge-java-lsp-import-reload)
      (should (tf-jl-g-stop-warning))
      (tf-jl-signal server tf-jl-status)
      (should (= 1 (length tf-jl-queries)))
      (should-not (traceforge-java-lsp-import-status)))))

(ert-deftest tf-jl-g-root-uri ()
  "根網址有無結尾斜線都對應同一筆錯誤，同前綴鄰居不算。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (path (directory-file-name root)))
      (tf-jl-g-error server (concat path "x") tf-jl-g-failure)
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-g-error server path tf-jl-g-failure)
      (tf-jl-g-blocked tf-jl-g-failure)
      (tf-jl-publish server (concat (eglot-path-to-uri path) "/") [])
      (should (eq server (traceforge-java-lsp-server))))))

(defconst tf-jl-g-short "C:/TF~1/tmp" "替身回報的短路徑。")
(defconst tf-jl-g-tmp "-Djava.io.tmpdir=" "JVM 暫存位置參數。")

(ert-deftest tf-jl-g-short-name ()
  "只有 JDT LS 的暫存參數採用同一目錄的短名，環境仍用長路徑。"
  (tf-jl-gradle
    (let* ((user-emacs-directory (expand-file-name "工作 資料/" base))
           (cache (traceforge-java-lsp--cache root jdk item))
           (tmp (expand-file-name "tmp" cache))
           (same (symbol-function 'file-equal-p)) verified)
      (cl-letf (((symbol-function 'w32-short-file-name)
                 (lambda (path)
                   (when (and (equal path tmp) (file-directory-p path)) tf-jl-g-short)))
                ((symbol-function 'file-equal-p)
                 (lambda (a b)
                   (if (and (member tmp (list a b)) (member tf-jl-g-short (list a b)))
                       (setq verified t)
                     (funcall same a b)))))
        (tf-jl-g-connect))
      (should verified)
      (should (member (concat tf-jl-g-tmp tf-jl-g-short) (car tf-jl-commands)))
      (should-not (member (concat tf-jl-g-tmp tmp) (car tf-jl-commands)))
      (let ((process-environment tf-jl-env)
            (locale-coding-system (intern (format "cp%d" w32-ansi-code-page))))
        (should (equal tmp (getenv "TMP")))
        (should (string-search (concat tf-jl-g-tmp tmp) (getenv "JAVA_TOOL_OPTIONS")))))))

(defun tf-jl-g-short-reject (name)
  "短名 NAME 無法確認時不得啟動。"
  (tf-jl-gradle
    (let* ((user-emacs-directory (expand-file-name "工作 資料/" base))
           (tmp (expand-file-name "tmp" (traceforge-java-lsp--cache root jdk item)))
           (same (symbol-function 'file-equal-p)))
      (cl-letf (((symbol-function 'w32-short-file-name) (lambda (_) name))
                ((symbol-function 'file-equal-p)
                 (lambda (a b)
                   (if (member name (list a b))
                       (equal name "C:/TF TMP/tmp")
                     (funcall same a b)))))
        (tf-jl-denied "短檔名")
        (should (string-search tmp (traceforge-java-lsp-server)))))))

(ert-deftest tf-jl-g-short-none ()
  "無短名不改用其他目錄。"
  (tf-jl-g-short-reject nil))

(ert-deftest tf-jl-g-short-space ()
  "短名仍含空白時不啟動。"
  (tf-jl-g-short-reject "C:/TF TMP/tmp"))

(ert-deftest tf-jl-g-short-different ()
  "短名不能指向其他目錄。"
  (tf-jl-g-short-reject tf-jl-g-short))

(ert-deftest tf-jl-g-no-space ()
  "暫存位置沒有空白時使用完整名稱。"
  (tf-jl-gradle
    (let ((user-emacs-directory "C:/Data/"))
      (cl-letf (((symbol-function 'w32-short-file-name) (lambda (_) (error "不需要短名"))))
        (should (member (concat tf-jl-g-tmp
                                (expand-file-name "tmp" (traceforge-java-lsp--cache root jdk item)))
                        (traceforge-java-lsp--command tf-jl-check)))))))

(ert-deftest tf-jl-g-maven-space ()
  "Maven 快取有空白時也不改用短名或設定 JAVA_TOOL_OPTIONS。"
  (tf-jl-maven
    (let ((user-emacs-directory (expand-file-name "工作 資料/" base)))
      (setenv "JAVA_TOOL_OPTIONS" "forbidden")
      (tf-jl-connect)
      (should (member (concat tf-jl-g-tmp (expand-file-name "tmp" (tf-jl-cache-dir)))
                      (car tf-jl-commands)))
      (let ((process-environment tf-jl-env))
        (should-not (getenv "JAVA_TOOL_OPTIONS"))))))

(defconst tf-jl-marker "Updating project configurations..." "JDT LS 1.61.0 更新訊息。")
(defconst tf-jl-updating "同步中" "等待同步完成的提示。")
(defconst tf-jl-restart "重開工作台" "無法區分同步輪次時的復原方式。")

(defun tf-jl-context-reason (part)
  "只接受包含 PART 的建置阻擋原因。"
  (let ((value (traceforge-java-lsp-maven-context)))
    (should (stringp value))
    (should (string-search part value))))

(defun tf-jl-marker (server)
  "交付 SERVER 開始更新的通知。"
  (eglot-handle-notification server 'language/status :type "Message" :message tf-jl-marker))

(defun tf-jl-finish (server root)
  "向 SERVER 交付完整同步訊號和 ROOT 來源核對結果。"
  (tf-jl-marker server)
  (tf-jl-signal server tf-jl-status)
  (tf-jl-answer (tf-jl-sources root)))

(ert-deftest tf-jl-context-initial ()
  "首次就緒與歸屬缺一不可。查詢不改變文件、焦點、連線、封包或通知次數。"
  (tf-jl-maven
    (should-not (traceforge-java-lsp-maven-context))
    (let ((server (tf-jl-connect)))
      (tf-jl-context-reason tf-jl-loading)
      (tf-jl-signal server tf-jl-started)
      (tf-jl-context-reason tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (let* ((window (selected-window)) (events tf-jl-events)
             (info (traceforge-java-lsp-maven-context)))
        (should (eq first (current-buffer)))
        (should (eq window (selected-window)))
        (should (eq server (plist-get info :server)))
        (should (plist-get info :round))
        (should (eq item (plist-get info :option)))
        (should (equal root (plist-get info :root)))
        (should (equal java (plist-get info :java)))
        (should-not (eq info (traceforge-java-lsp-maven-context)))
        (should (equal info (traceforge-java-lsp-maven-context)))
        (should (= events tf-jl-events))
        (should (= 1 (length tf-jl-queries)))
        (should-not tf-jl-updates)))))

(ert-deftest tf-jl-context-plain ()
  "已連線的純 Java 文件沒有 Maven 建置資料。"
  (tf-jl
    (tf-jl-ready)
    (should-not (traceforge-java-lsp-maven-context))))

(ert-deftest tf-jl-context-gradle ()
  "通過 Gradle 歸屬檢查的文件也沒有 Maven 建置資料。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (should-not (traceforge-java-lsp-maven-context))))

(ert-deftest tf-jl-context-invalid ()
  "撤銷許可、文件改名或服務停止後不能沿用舊歸屬。"
  (tf-jl-maven
    (tf-jl-loaded root)
    (let ((buffer-file-name (expand-file-name tf-jl-peer root)))
      (should-not (traceforge-java-lsp-maven-context)))
    (setq permit nil)
    (tf-jl-context-reason "許可")
    (traceforge-java-lsp-stop)
    (should-not (traceforge-java-lsp-maven-context))))

(ert-deftest tf-jl-context-recheck ()
  "重查與等待歸屬時不交付建置資料，完成後必須換輪。"
  (tf-jl-maven
    (let* ((server (tf-jl-loaded root))
           (round (plist-get (traceforge-java-lsp-maven-context) :round)) deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (traceforge-java-lsp-maven-reload)
        (tf-jl-context-reason "核對")
        (funcall deliver tf-jl-check nil))
      (tf-jl-context-reason tf-jl-updating)
      (tf-jl-marker server)
      (eglot-handle-notification server 'language/status :type tf-jl-status :message "WARNING")
      (tf-jl-context-reason tf-jl-loading)
      (tf-jl-answer (tf-jl-sources root))
      (let ((info (traceforge-java-lsp-maven-context)))
        (should (eq server (plist-get info :server)))
        (should-not (eq round (plist-get info :round)))))))

(ert-deftest tf-jl-context-diagnostics ()
  "POM 診斷提前恢復一般查詢，完成通知的監聽者已能看到新狀態。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) seen)
      (traceforge-java-lsp-maven-reload)
      (tf-jl-marker server)
      (tf-jl-error-pom server root nil)
      (tf-jl-answer (tf-jl-sources root))
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-context-reason tf-jl-updating)
      (let ((traceforge-java-lsp-state-hook
             (list (lambda () (with-current-buffer first
                                (push (traceforge-java-lsp-maven-context) seen))))))
        (tf-jl-signal server tf-jl-status)
        (should (equal tf-jl-loading (car seen)))
        (tf-jl-answer (tf-jl-sources root))
        (should (eq server (plist-get (car seen) :server)))))))

(ert-deftest tf-jl-context-order ()
  "缺少正確更新訊息、順序相反或不完整的狀態均不得放行。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (traceforge-java-lsp-maven-reload)
      (eglot-handle-notification server 'language/status :type "Message" :message (concat tf-jl-marker " "))
      (eglot-handle-notification server 'language/status :type "Started" :message tf-jl-marker)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-sources root))
      (tf-jl-marker server)
      (tf-jl-context-reason tf-jl-updating)
      (dolist (value '("ERROR" "OK " "WARNING..." nil))
        (eglot-handle-notification server 'language/status :type tf-jl-status :message value)
        (tf-jl-answer (tf-jl-sources root))
        (tf-jl-context-reason tf-jl-updating))
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-sources repo))
      (tf-jl-context-reason tf-jl-outside))))

(ert-deftest tf-jl-context-retry ()
  "通知未送出，遲到訊號無效，再次送出後可恢復。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (cl-letf (((symbol-function 'jsonrpc-notify) (lambda (&rest _) (error "未送出"))))
        (traceforge-java-lsp-maven-reload))
      (tf-jl-context-reason "失敗")
      (tf-jl-finish server root)
      (tf-jl-context-reason "失敗")
      (traceforge-java-lsp-maven-reload)
      (tf-jl-finish server root)
      (should (eq server (plist-get (traceforge-java-lsp-maven-context) :server))))))

(defmacro tf-jl-sync (&rest body)
  "在完成匯入的文件中執行 BODY，收集同步的回呼。"
  (declare (indent 0))
  `(tf-jl-maven
     (let* ((server (tf-jl-loaded root))
            (before (oref server round))
            (listeners (copy-sequence traceforge-java-lsp-state-hook))
            (allowed t) replies
            (start (lambda ()
                     (traceforge-java-lsp-maven-sync
                      (lambda () (and (eq first (current-buffer)) allowed))
                      (lambda (context reason) (push (or reason context) replies))))))
       ,@body
       (should-not (oref server recheck))
       (should-not (oref server maven-job))
       (should (equal listeners traceforge-java-lsp-state-hook))
       (when (buffer-live-p first)
         (with-current-buffer first
           (should-not traceforge-java-lsp--checking)
           (dolist (hook '(kill-buffer-hook change-major-mode-hook after-set-visited-file-name-hook))
             (should-not (memq #'traceforge-java-lsp--abandon (symbol-value hook)))))))))

(defun tf-jl-refused (replies &optional text)
  "確認 REPLIES 只回覆一次原因，指定 TEXT 時須含該文字。"
  (should (= (length replies) 1))
  (should (stringp (car replies)))
  (when text (should (string-search text (car replies)))))

(ert-deftest tf-jl-sync-done ()
  "同步重查可立即完成，但仍須等到新輪次來源歸屬。"
  (tf-jl-sync
    (let ((job (funcall start)))
      (should (= 1 (length tf-jl-updates)))
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (should-not replies)
      (with-temp-buffer (tf-jl-answer (tf-jl-sources root)))
      (traceforge-java-lsp-maven-cancel job)
      (traceforge-java-lsp--notify)
      (should-not (eq before (oref server round)))
      (should (equal replies (list (traceforge-java-lsp-maven-context))))
      (should (eq (oref server round) (plist-get (car replies) :round))))))

(ert-deftest tf-jl-sync-early ()
  "診斷可恢復一般查詢，但不能提早放行，也不能重複同步。"
  (tf-jl-sync
    (funcall start)
    (tf-jl-marker server)
    (tf-jl-error-pom server root nil)
    (tf-jl-answer (tf-jl-sources root))
    (should (eq server (traceforge-java-lsp-server)))
    (should-not replies)
    (should (string-search tf-jl-updating
                           (error-message-string (should-error (traceforge-java-lsp-maven-reload)
                                                               :type 'user-error))))
    (funcall start)
    (tf-jl-refused replies tf-jl-updating)
    (should (= 1 (length tf-jl-updates)))
    (setq replies nil)
    (tf-jl-signal server tf-jl-status)
    (tf-jl-answer (tf-jl-sources root))
    (should (equal replies (list (traceforge-java-lsp-maven-context))))))

(ert-deftest tf-jl-sync-outside ()
  "服務已完成，但來源未納入，立即拒絕。"
  (tf-jl-sync
    (funcall start)
    (tf-jl-marker server)
    (tf-jl-signal server tf-jl-status)
    (should-not replies)
    (tf-jl-answer (tf-jl-sources (expand-file-name "unrelated/" root)))
    (tf-jl-refused replies tf-jl-outside)))

(ert-deftest tf-jl-sync-recheck ()
  "重查失敗、許可失效與拒絕重入都不送出更新。"
  (tf-jl-sync
    (let (deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (funcall start)
        (funcall start)
        (tf-jl-refused replies "核對")
        (setq replies nil)
        (funcall deliver nil "工具失效")
        (tf-jl-refused replies "工具失效")
        (setq replies nil)
        (funcall start)
        (setq allowed nil)
        (funcall deliver tf-jl-check nil)
        (funcall deliver tf-jl-check nil)
        (tf-jl-refused replies)
        (should-not tf-jl-updates)))))

(ert-deftest tf-jl-sync-denied ()
  "許可函式報錯不送出通知。"
  (tf-jl-sync
    (traceforge-java-lsp-maven-sync (lambda () (error "拒絕"))
                                    (lambda (_ reason) (push reason replies)))
    (tf-jl-refused replies)
    (should-not tf-jl-updates)))

(ert-deftest tf-jl-sync-discard ()
  "重查發現舊許可失效，停止後才回呼。"
  (tf-jl-sync
    (cl-letf (((symbol-function 'traceforge-java-workspace-check)
               (lambda (callback) (setq permit nil) (funcall callback nil "匯入失效"))))
      (traceforge-java-lsp-maven-sync
       #'always (lambda (_ reason) (push (unless (jsonrpc-running-p server) reason) replies))))
    (tf-jl-refused replies "匯入失效")
    (should-not tf-jl-updates)))

(ert-deftest tf-jl-sync-recheck-timeout ()
  "重查逾時後忽略遲到的成功。"
  (tf-jl-sync
    (let ((traceforge-java-lsp--recheck-timeout 0.05) deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback))))
        (funcall start)
        (tf-jl-until (lambda () replies))
        (funcall deliver tf-jl-check nil)))
    (tf-jl-refused replies "逾時")
    (should-not tf-jl-updates)))

(ert-deftest tf-jl-sync-cancel-check ()
  "重查取消會撤回檢查，遲到回覆不能送出更新。"
  (tf-jl-sync
    (let (deliver cancelled)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check)
                 (lambda (callback) (setq deliver callback)))
                ((symbol-function 'traceforge-java-workspace-cancel)
                 (lambda () (push (current-buffer) cancelled))))
        (let ((job (funcall start)))
          (traceforge-java-lsp-maven-cancel job)
          (traceforge-java-lsp-maven-cancel job)
          (funcall deliver tf-jl-check nil)
          (should (equal cancelled (list first))))))
    (should-not tf-jl-updates)
    (should-not replies)))

(ert-deftest tf-jl-sync-cancel-after ()
  "送出後取消只解除等待，立刻重試不製造重疊。"
  (tf-jl-sync
    (traceforge-java-lsp-maven-cancel (funcall start))
    (should-not replies)
    (funcall start)
    (tf-jl-finish server root)
    (tf-jl-refused replies tf-jl-updating)
    (should (eq 'done (oref server maven-sync)))
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-sync-failed ()
  "同步送出失敗立即回呼，可重試。"
  (tf-jl-sync
    (cl-letf (((symbol-function 'jsonrpc-notify) (lambda (&rest _) (error "無法傳送"))))
      (funcall start))
    (tf-jl-refused replies "失敗")
    (should (eq 'failed (oref server maven-sync)))
    (setq replies nil)
    (funcall start)
    (tf-jl-finish server root)
    (should (equal replies (list (traceforge-java-lsp-maven-context))))))

(ert-deftest tf-jl-sync-expired ()
  "更新逾時與無法區分的輪次皆不准再啟動。"
  (tf-jl-sync
    (let ((traceforge-java-lsp--import-timeout 0.1))
      (funcall start)
      (tf-jl-until (lambda () replies)))
    (tf-jl-refused replies tf-jl-restart)
    (should (eq 'expired (oref server maven-sync)))
    (dolist (state '(expired ambiguous))
      (oset server maven-sync state)
      (setq replies nil)
      (funcall start)
      (tf-jl-refused replies tf-jl-restart))
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-sync-leave ()
  "換模式放棄重查。"
  (tf-jl-sync
    (cl-letf (((symbol-function 'traceforge-java-workspace-check) #'ignore))
      (funcall start))
    (fundamental-mode)
    (tf-jl-refused replies)
    (should-not tf-jl-updates)))

(ert-deftest tf-jl-sync-close ()
  "等待中關閉文件解除等待。"
  (tf-jl-sync
    (funcall start)
    (kill-buffer first)
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-rename ()
  "等待中另存新檔立即解除等待。"
  (tf-jl-sync
    (funcall start)
    (let ((source (current-buffer)))
      (unwind-protect
          (progn
            (set-visited-file-name (expand-file-name "Other.java" root) t)
            (tf-jl-refused replies))
        (when (buffer-live-p source)
          (with-current-buffer source (set-buffer-modified-p nil)))))))

(ert-deftest tf-jl-sync-stop ()
  "等待中停止服務只回呼一次原因。"
  (tf-jl-sync
    (funcall start)
    (traceforge-java-lsp-stop)
    (traceforge-java-lsp--notify)
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-stop-query ()
  "等候定義期間停止服務，查詢中斷也必須交付一次同步失敗。"
  (tf-jl-sync
    (funcall start)
    (let ((timer (run-at-time 0.1 nil #'traceforge-java-lsp-stop)))
      (unwind-protect
          (let ((err (should-error
                      (jsonrpc-request server :textDocument/definition
                                       '(:position (:line 1 :character 4)) :timeout tf-jl-wait)
                      :type 'jsonrpc-error)))
            (should (equal -1 (cdr (assq 'jsonrpc-error-code (cddr err))))))
        (cancel-timer timer)))
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-revoke ()
  "更新中撤回執行許可，停止等待。"
  (tf-jl-sync
    (funcall start)
    (setq allowed nil)
    (traceforge-java-lsp--notify)
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-inactive ()
  "服務許可失效優先於等待同步訊號。"
  (tf-jl-sync
    (funcall start)
    (setq permit nil)
    (traceforge-java-lsp--notify)
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-new-round ()
  "等待中的輪次變更不得交付新結果。"
  (tf-jl-sync
    (funcall start)
    (oset server round (make-symbol "other"))
    (traceforge-java-lsp--notify)
    (tf-jl-refused replies)))

(ert-deftest tf-jl-sync-callback ()
  "回呼報錯不重試，也不影響服務。"
  (tf-jl-sync
    (traceforge-java-lsp-maven-sync
     #'always (lambda (context _) (push context replies) (error "接收失敗")))
    (tf-jl-finish server root)
    (traceforge-java-lsp--notify)
    (should (eq server (traceforge-java-lsp-server)))
    (should (equal replies (list (traceforge-java-lsp-maven-context))))))

(ert-deftest tf-jl-context-overlap ()
  "兩輪同步重疊時，收到兩組完整通知也要重開服務。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-marker server)
      (tf-jl-error-pom server root nil)
      (tf-jl-answer (tf-jl-sources root))
      (traceforge-java-lsp--update server tf-jl-check)
      (dotimes (_ 2)
        (tf-jl-finish server root)
        (should (eq server (traceforge-java-lsp-server)))
        (tf-jl-context-reason tf-jl-restart))
      (traceforge-java-lsp-stop)
      (setq tf-jl-queries nil)
      (let ((next (tf-jl-loaded root)))
        (should-not (eq next server))
        (should (eq next (plist-get (traceforge-java-lsp-maven-context) :server)))))))

(ert-deftest tf-jl-context-timeout ()
  "一般查詢提早恢復後仍限制等待時間，逾時後的通知和下次同步都不能放行。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)) (traceforge-java-lsp--import-timeout 0.1))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-error-pom server root nil)
      (tf-jl-answer (tf-jl-sources root))
      (tf-jl-until (lambda () (string-search "逾時" (traceforge-java-lsp-maven-context))))
      (tf-jl-finish server root)
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-context-reason tf-jl-restart)
      (traceforge-java-lsp-maven-reload)
      (tf-jl-finish server root)
      (tf-jl-context-reason tf-jl-restart))))

(ert-deftest tf-jl-context-timers ()
  "完成後解除計時，切換模式不影響同一服務的其他文件，停止後取消待處理的計時器。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (should (plist-get (traceforge-java-lsp-maven-context) :round))
      (traceforge-java-lsp-maven-reload)
      (let ((timer (oref server maven-timer)))
        (should (memq timer timer-list))
        (tf-jl-finish server root)
        (should-not (memq timer timer-list)))
      (setq second (tf-jl-open root tf-jl-peer))
      (tf-jl-connect)
      (tf-jl-answer (tf-jl-sources root))
      (traceforge-java-lsp-maven-reload)
      (let ((timer (oref server maven-timer)))
        (fundamental-mode)
        (should-not (traceforge-java-lsp-maven-context))
        (with-current-buffer first (tf-jl-context-reason tf-jl-updating))
        (should (memq timer timer-list))
        (traceforge-java-lsp-stop)
        (should-not (memq timer timer-list))))))

(ert-deftest tf-jl-context-stale-timer ()
  "改名後舊計時器即使觸發，也不得影響後續的新服務或發出通知。"
  (tf-jl-maven
    (let ((server (tf-jl-loaded root)))
      (should (plist-get (traceforge-java-lsp-maven-context) :round))
      (traceforge-java-lsp-maven-reload)
      (let* ((timer (oref server maven-timer))
             (action (timer--function timer))
             (args (timer--args timer)))
        (run-hooks 'after-set-visited-file-name-hook)
        (should-not (jsonrpc-running-p server))
        (setq tf-jl-queries nil)
        (tf-jl-loaded root)
        (let ((info (traceforge-java-lsp-maven-context)) (events tf-jl-events))
          (apply action args)
          (should (= events tf-jl-events))
          (should (equal info (traceforge-java-lsp-maven-context))))))))

(ert-deftest tf-jl-context-late-ready ()
  "初次就緒遲到仍能確認歸屬，接著可正常同步並更新輪次。"
  (tf-jl-maven
    (let ((traceforge-java-lsp--import-timeout 0.1) server)
      (setq server (tf-jl-connect))
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-maven-status) ""))))
      (tf-jl-context-reason tf-jl-unknown)
      (tf-jl-signal server tf-jl-started)
      (tf-jl-answer (tf-jl-sources root))
      (let ((round (plist-get (traceforge-java-lsp-maven-context) :round)))
        (should round)
        (traceforge-java-lsp-maven-reload)
        (tf-jl-finish server root)
        (let ((info (traceforge-java-lsp-maven-context)))
          (should (eq server (plist-get info :server)))
          (should-not (eq round (plist-get info :round))))))))

(ert-deftest tf-jl-context-initial-overlap ()
  "初次匯入逾時後先手動同步，未完成的初次匯入與新要求無法區分。"
  (tf-jl-maven
    (let* ((traceforge-java-lsp--import-timeout 0.1)
           (server (tf-jl-connect)))
      (tf-jl-until (lambda () (string-search tf-jl-unknown (or (traceforge-java-lsp-maven-status) ""))))
      (traceforge-java-lsp-maven-reload)
      (tf-jl-finish server root)
      (should (eq server (traceforge-java-lsp-server)))
      (tf-jl-context-reason tf-jl-restart))))

(defconst tf-jl-g-syncing "Gradle 同步中" "更新中尚未完成的提示。")

(defun tf-jl-g-early (server root)
  "模擬 SERVER 在同步中先收到 ROOT 的空診斷與來源回覆。"
  (traceforge-java-lsp-import-reload)
  (tf-jl-marker server)
  (tf-jl-g-error server root nil)
  (tf-jl-answer (tf-jl-g-sources root))
  (should (eq server (traceforge-java-lsp-server))))

(ert-deftest tf-jl-g-sync-early ()
  "文件已恢復查詢仍須等待同步完成。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (tf-jl-g-early server root)
      (should (eq 'updating (oref server maven-sync)))
      (should (equal tf-jl-g-syncing (traceforge-java-lsp--sync-reason server))))))

(ert-deftest tf-jl-g-sync-busy ()
  "診斷先到也不可送第二次更新。"
  (tf-jl-gradle
    (tf-jl-g-early (tf-jl-g-loaded root) root)
    (let ((err (should-error (traceforge-java-lsp-import-reload) :type 'user-error)))
      (should (equal tf-jl-g-syncing (error-message-string err))))
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-g-sync-stop ()
  "診斷先到後停止仍須警告。"
  (tf-jl-gradle
    (tf-jl-g-early (tf-jl-g-loaded root) root)
    (should (tf-jl-g-stop-warning))))

(ert-deftest tf-jl-g-sync-order ()
  "只有專案狀態或訊息多一個空白都不能完成同步。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (traceforge-java-lsp-import-reload)
      (eglot-handle-notification server 'language/status :type "Message" :message (concat tf-jl-marker " "))
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq 'awaiting (oref server maven-sync)))
      (should (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-sync-warning ()
  "更新完成後再收到建置檔錯誤，查詢受阻但更新已結束。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (eglot-handle-notification server 'language/status :type tf-jl-status :message "WARNING")
      (tf-jl-g-error server (expand-file-name tf-jl-g-build root) tf-jl-g-failure)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (stringp (traceforge-java-lsp-server)))
      (should (eq 'done (oref server maven-sync)))
      (should-not (oref server maven-timer))
      (should-not (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-sync-deadline ()
  "兩個計時器均使用 Gradle 的時限，後續文件查詢不縮短同步時限。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (start (current-time)))
      (traceforge-java-lsp-import-reload)
      (dolist (timer (list (oref server deadline) (oref server maven-timer)))
        (should (timerp timer))
        (should (<= 179 (float-time (time-subtract (timer--time timer) start)) 185)))
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (should (eq 'done (oref server maven-sync)))
      (should-not (oref server maven-timer)))))

(ert-deftest tf-jl-g-sync-expired ()
  "診斷先到後仍可逾時，遲到的完成通知不能解除逾時。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (traceforge-java-lsp--gradle-timeout 0.2))
      (tf-jl-g-early server root)
      (should (timerp (oref server maven-timer)))
      (tf-jl-until (lambda () (eq 'expired (oref server maven-sync))))
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq server (traceforge-java-lsp-server)))
      (should (string-search "Gradle 同步逾時" (traceforge-java-lsp--sync-reason server)))
      (should (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-sync-overlap ()
  "逾時後手動重試，更新通知已無法區分。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)) (traceforge-java-lsp--gradle-timeout 0.1))
      (traceforge-java-lsp-import-reload)
      (tf-jl-until (lambda () (eq 'expired (oref server deadline))))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq 'ambiguous (oref server maven-sync)))
      (should (string-search "Gradle 同步重疊" (traceforge-java-lsp--sync-reason server)))
      (should (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-sync-initial ()
  "初次逾時未就緒就重新同步，後續的通知不能證明兩者都已完成。"
  (tf-jl-gradle
    (let* ((traceforge-java-lsp--gradle-timeout 0.1)
           (server (tf-jl-g-connect)))
      (tf-jl-until (lambda () (eq 'expired (oref server deadline))))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-answer (tf-jl-g-sources root))
      (should (eq 'ambiguous (oref server maven-sync)))
      (should (tf-jl-g-stop-warning)))))

(ert-deftest tf-jl-g-sync-retry ()
  "送出失敗後可重試，完整更新後解除警告。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (cl-letf (((symbol-function 'jsonrpc-notify) (lambda (&rest _) (error "未送出"))))
        (traceforge-java-lsp-import-reload))
      (should (eq 'failed (oref server maven-sync)))
      (should (string-search "Gradle 更新要求失敗" (traceforge-java-lsp--sync-reason server)))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (should (eq 'done (oref server maven-sync)))
      (should-not (tf-jl-g-stop-warning)))))

(defconst tf-jl-g-building "Gradle 建置中" "持有令牌時的狀態。")
(defconst tf-jl-g-block (concat tf-jl-g-building "，請在完成後重新同步") "拒絕匯入時的提示。")

(defun tf-jl-g-context-reason (text)
  "確認目前的建置限制包含 TEXT。"
  (let ((value (traceforge-java-lsp-gradle-context)))
    (should (stringp value))
    (should (string-search text value))))

(defmacro tf-jl-g-hold (context &rest body)
  "持有 CONTEXT 的建置令牌時執行 BODY，最後釋放。"
  (declare (indent 1))
  `(let ((token (traceforge-java-lsp-gradle-acquire ,context)))
     (unwind-protect
         (progn
           (should token)
           (should (traceforge-java-lsp-gradle-held-p token))
           ,@body)
       (traceforge-java-lsp-gradle-release token))))

(ert-deftest tf-jl-g-run-none ()
  "沒有 Gradle 連線或非 Java 分頁不交付資料。"
  (tf-jl-gradle
    (should-not (traceforge-java-lsp-gradle-context))
    (tf-jl-g-loaded root)
    (let ((major-mode 'fundamental-mode))
      (should-not (traceforge-java-lsp-gradle-context)))
    (let ((buffer-file-name (expand-file-name tf-jl-peer root)))
      (should-not (traceforge-java-lsp-gradle-context)))))

(ert-deftest tf-jl-g-run-query ()
  "初次就緒後不等歸屬，重複查詢不改檔案、連線或建立新要求。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-ask))
           (cache (tf-jl-cache-dir))
           (expected (list :root root :java java :option item :cache cache)))
      (cl-letf (((symbol-function 'write-region) (lambda (&rest _) (error "意外寫入")))
                ((symbol-function 'lock-file) (lambda (&rest _) (error "意外取鎖"))))
        (let ((info (traceforge-java-lsp-gradle-context)))
          (should (equal info expected))
          (should (eq item (plist-get info :option)))
          (should-not (eq info (traceforge-java-lsp-gradle-context)))))
      (should (= 1 (length tf-jl-commands)))
      (should (= 1 (length tf-jl-queries)))
      (should-not tf-jl-updates)
      (should (eq server (eglot-current-server))))))

(ert-deftest tf-jl-g-run-outside ()
  "歸屬未涵蓋目前來源，由 Gradle 判斷能否建置。"
  (tf-jl-gradle
    (tf-jl-g-ask)
    (tf-jl-answer (tf-jl-g-sources deps))
    (should (stringp (traceforge-java-lsp-server)))
    (should (eq item (plist-get (traceforge-java-lsp-gradle-context) :option)))))

(ert-deftest tf-jl-g-run-failure ()
  "同步已完成，腳本錯誤仍可交由 Gradle 建置。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-g-error server root tf-jl-g-failure)
      (tf-jl-answer nil)
      (should (stringp (traceforge-java-lsp-server)))
      (should (eq item (plist-get (traceforge-java-lsp-gradle-context) :option))))))

(ert-deftest tf-jl-g-run-unmanaged ()
  "分頁失去接管時回報共用服務的原因。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (cl-letf (((symbol-function 'eglot-managed-p) (lambda () nil)))
      (tf-jl-g-context-reason "未接管"))))

(ert-deftest tf-jl-g-run-revoked ()
  "匯入許可失效時不再交付資料。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (setq traceforge-java-workspace--allowed nil)
    (tf-jl-g-context-reason "Gradle 許可已失效")))

(ert-deftest tf-jl-g-run-late ()
  "初次匯入逾時後遲到的就緒通知仍可解除等待。"
  (tf-jl-gradle
    (let* ((traceforge-java-lsp--gradle-timeout 0.2)
           (server (tf-jl-g-connect)))
      (tf-jl-until (lambda () (eq 'expired (oref server deadline))))
      (tf-jl-g-context-reason "逾時")
      (tf-jl-signal server tf-jl-started)
      (should (eq item (plist-get (traceforge-java-lsp-gradle-context) :option))))))

(ert-deftest tf-jl-g-run-recheck ()
  "重查中與已送出尚未回報時都拒絕。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (let (deliver)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check) (lambda (fn) (setq deliver fn))))
        (traceforge-java-lsp-import-reload)
        (tf-jl-g-context-reason "正在核對 Gradle 工作區")
        (funcall deliver tf-jl-check nil))
      (tf-jl-g-context-reason tf-jl-g-syncing))))

(ert-deftest tf-jl-g-run-early ()
  "提早確認歸屬時仍不可取得令牌。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root)) (info (traceforge-java-lsp-gradle-context)))
      (tf-jl-g-early server root)
      (tf-jl-g-context-reason tf-jl-g-syncing)
      (should-error (traceforge-java-lsp-gradle-acquire info) :type 'user-error)
      (should-not (traceforge-java-lsp-gradle-building-p)))))

(ert-deftest tf-jl-g-run-unsure ()
  "逾時或重疊時提示重開，送出失敗可重新同步。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (dolist (state '(expired ambiguous))
        (oset server maven-sync state)
        (tf-jl-g-context-reason tf-jl-restart))
      (oset server maven-sync 'failed)
      (tf-jl-g-context-reason "請重新同步"))))

(ert-deftest tf-jl-g-run-round ()
  "預檢後完成另一次同步仍可取得令牌。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root)) (info (traceforge-java-lsp-gradle-context)))
      (traceforge-java-lsp-import-reload)
      (tf-jl-marker server)
      (tf-jl-signal server tf-jl-status)
      (tf-jl-g-hold info (should (traceforge-java-lsp-gradle-building-p))))))

(ert-deftest tf-jl-g-run-restart ()
  "服務以相同選項重建，初次就緒前拒絕，完成後接受。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (let ((info (traceforge-java-lsp-gradle-context)))
      (traceforge-java-lsp-stop)
      (should-error (traceforge-java-lsp-gradle-acquire info) :type 'user-error)
      (let ((server (tf-jl-g-connect)))
        (tf-jl-g-context-reason tf-jl-g-loading)
        (should-error (traceforge-java-lsp-gradle-acquire info) :type 'user-error)
        (tf-jl-signal server tf-jl-started)
        (tf-jl-g-hold info (should (traceforge-java-lsp-gradle-building-p)))))))

(ert-deftest tf-jl-g-run-options ()
  "相同內容的副本、已變更的分發目錄或缺少選項都不能代替原物件。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (let ((other (copy-traceforge-gradle-option item)))
      (dolist (value (list nil (list :option other)))
        (should-error (traceforge-java-lsp-gradle-acquire value) :type 'user-error))
      (setf (traceforge-gradle-option-home other) deps)
      (should-error (traceforge-java-lsp-gradle-acquire (list :option other)) :type 'user-error)
      (should-not (traceforge-java-lsp-gradle-building-p)))))

(ert-deftest tf-jl-g-run-session ()
  "撤權後重新信任不接受上次的建置選項。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (let ((info (traceforge-java-lsp-gradle-context)))
      (traceforge-trust-update (list (cons root 'preview)))
      (traceforge-java-lsp-stop)
      (traceforge-trust-update (list (cons root 'trusted)))
      (let ((new (copy-traceforge-gradle-option item)))
        (setf (traceforge-gradle-option-session new) (traceforge-trust-ui-session))
        (should-not (eq (traceforge-gradle-option-session item) (traceforge-gradle-option-session new)))
        (setq traceforge-java-workspace--option new traceforge-java-workspace--allowed t
              tf-jl-check (append (seq-take tf-jl-check 4) (list new)) tf-jl-queries nil)
        (tf-jl-g-loaded root)
        (should-error (traceforge-java-lsp-gradle-acquire info) :type 'user-error)
        (should (eq new (plist-get (traceforge-java-lsp-gradle-context) :option)))))))

(ert-deftest tf-jl-g-run-held ()
  "重入不影響目前的令牌。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (let ((info (traceforge-java-lsp-gradle-context)))
      (tf-jl-g-hold info
        (tf-jl-g-context-reason tf-jl-g-building)
        (should-error (traceforge-java-lsp-gradle-acquire info) :type 'user-error)
        (should (traceforge-java-lsp-gradle-held-p token))))))

(ert-deftest tf-jl-g-run-release ()
  "空令牌與舊令牌不能影響新建置。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (should-not (traceforge-java-lsp-gradle-held-p nil))
    (let ((info (traceforge-java-lsp-gradle-context)) previous)
      (tf-jl-g-hold info (setq previous token))
      (traceforge-java-lsp-gradle-release previous)
      (should-not (traceforge-java-lsp-gradle-building-p))
      (tf-jl-g-hold info
        (traceforge-java-lsp-gradle-release nil)
        (traceforge-java-lsp-gradle-release previous)
        (should-not (traceforge-java-lsp-gradle-held-p previous))
        (should (traceforge-java-lsp-gradle-held-p token))))))

(ert-deftest tf-jl-g-run-reload ()
  "持有令牌時拒絕重查，釋放後只在手動要求時重試。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
      (cl-letf (((symbol-function 'traceforge-java-workspace-check) (lambda (_) (ert-fail "不應重查"))))
        (let ((err (should-error (traceforge-java-lsp-import-reload) :type 'user-error)))
          (should (equal tf-jl-g-block (error-message-string err))))))
    (should-not tf-jl-updates)
    (traceforge-java-lsp-import-reload)
    (should (= 1 (length tf-jl-updates)))))

(ert-deftest tf-jl-g-run-stop ()
  "停止服務不會釋放令牌，新連線被拒絕時不得改寫設定。"
  (tf-jl-gradle
    (let* ((server (tf-jl-g-loaded root))
           (file (expand-file-name tf-jl-g-props (tf-jl-cache-dir)))
           (marker "org.gradle.workers.max=1"))
      (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
        (traceforge-java-lsp-stop)
        (should-not (jsonrpc-running-p server))
        (should (traceforge-java-lsp-gradle-held-p token))
        (with-temp-file file (insert marker))
        (setq tf-jl-commands nil)
        (tf-jl-denied tf-jl-g-block)
        (should (equal marker (tf-jl-hosts-read file))))
      (should-not tf-jl-commands)
      (setq tf-jl-queries nil)
      (tf-jl-g-loaded root)
      (should (= 1 (length tf-jl-commands))))))

(ert-deftest tf-jl-g-run-share ()
  "建置期間其他分頁可使用既有服務。"
  (tf-jl-gradle
    (let ((server (tf-jl-g-loaded root)))
      (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
        (setq second (tf-jl-open root tf-jl-peer))
        (should (eq server (tf-jl-g-connect)))
        (should (= 1 (length tf-jl-commands)))
        (tf-jl-g-context-reason tf-jl-g-building)))))

(ert-deftest tf-jl-g-run-close ()
  "關閉來源分頁仍持有令牌。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
      (kill-buffer first)
      (should-not (buffer-live-p first))
      (should (traceforge-java-lsp-gradle-held-p token)))))

(ert-deftest tf-jl-g-run-pure ()
  "持有令牌時仍能啟動純 Java。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
      (traceforge-java-lsp-stop)
      (setq tf-jl-check (seq-take tf-jl-check 4))
      (tf-jl-ready)
      (should-not (traceforge-java-lsp-gradle-context))
      (should (traceforge-java-lsp-gradle-held-p token)))))

(ert-deftest tf-jl-g-run-maven ()
  "持有令牌時仍能啟動 Maven 並手動同步。"
  (tf-jl-gradle
    (tf-jl-g-loaded root)
    (tf-jl-g-hold (traceforge-java-lsp-gradle-context)
      (traceforge-java-lsp-stop)
      (setq tf-jl-check (append (seq-take tf-jl-check 4)
                                (list (make-traceforge-maven-option :root root :repository deps
                                                                   :session (traceforge-trust-ui-session))))
            tf-jl-queries nil)
      (cl-letf (((symbol-function 'traceforge-java-workspace-maven-allowed-p) #'identity))
        (tf-jl-loaded root)
        (should-not (traceforge-java-lsp-gradle-context))
        (traceforge-java-lsp-import-reload)
        (should (= 1 (length tf-jl-updates)))
        (should (traceforge-java-lsp-gradle-held-p token))))))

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
