;;; traceforge-java-lsp.el --- Java 語言服務 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'xml)
(require 'traceforge-java-workspace)
(eval-and-compile
  (unless (featurep 'traceforge-service)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-service.el" (file-name-directory file)) nil t t))))

(defvar traceforge-java-lsp--timeout 60 "等待 JDT LS 回應初始化要求的秒數上限。")
(defvar-local traceforge-java-lsp--problem nil "目前分頁的最近一次失敗原因。")
(defvar traceforge-java-lsp-state-hook nil "Java 服務狀態改變時的通知。")

(defconst traceforge-java-lsp--prefix "cache/java/1.61.0/" "此版服務的專用目錄。")

(defun traceforge-java-lsp--path (path)
  "將已核准的 PATH 轉成不帶結尾分隔符的小寫路徑。"
  (downcase (directory-file-name (subst-char-in-string ?\\ ?/ path))))

(defun traceforge-java-lsp--key-fields (item)
  "回傳 ITEM 在工作區與 JDK 之後的快取識別欄位。"
  (cond
   ((traceforge-gradle-option-p item)
    (let ((cache (traceforge-gradle-option-cache item)))
      (list "gradle" (traceforge-java-lsp--path (traceforge-gradle-option-home item))
            (if cache (traceforge-java-lsp--path cache) "")
            (traceforge-gradle-option-settings item) (or (traceforge-gradle-option-build item) ""))))
   (item
    (list "maven" (traceforge-java-lsp--path (traceforge-maven-option-repository item))
          (or (traceforge-maven-option-mirror item) "")))))

(defun traceforge-java-lsp--cache (root jdk &optional item)
  "依 ROOT 與 JDK 區分快取。省略 ITEM 時使用原來的純 Java 快取。"
  (let* ((base (mapcar #'traceforge-java-lsp--path (list root jdk)))
         (key (string-join (append base (traceforge-java-lsp--key-fields item)) "\n"))
         (hash (secure-hash 'sha256 (encode-coding-string key 'utf-8-unix))))
    (expand-file-name (concat traceforge-java-lsp--prefix (substring hash 0 24))
                      user-emacs-directory)))

(defun traceforge-java-lsp--directory (tools)
  "依已核准的 TOOLS 選擇快取。"
  (traceforge-java-lsp--cache (car tools) (traceforge-java-lsp--jdk tools) (nth 4 tools)))

(defconst traceforge-java-lsp--busy
  "此專案的 Java 服務仍在使用中。請關閉另一個 TraceForge。若剛才異常結束，請稍候一分鐘，再重新載入文件。"
  "專用快取仍有其他行程使用時的提示。")
(defvar traceforge-java-lsp--guards nil "本行程持有到退出時的快取鎖。")

(defconst traceforge-java-lsp--record "jdt-process" "快取內上一次啟動的行程記錄。")
(defconst traceforge-java-lsp--identity
  "\\`\\([1-9][0-9]\\{0,9\\}\\) \\([1-9][0-9]\\{0,19\\}\\)\n\\'"
  "行程編號與建立時間的完整格式。")

(defun traceforge-java-lsp--stamp (pid)
  "取得 PID 的建立時間，轉成從 Unix 紀元起算的奈秒數。"
  (when-let* ((start (alist-get 'start (process-attributes pid))))
    (car (time-convert start 1000000000))))

(defun traceforge-java-lsp--invalid (file)
  "提示無法核對 FILE 時的處理方式。"
  (user-error "無法核對 Java 行程記錄 %s。確認 Java 已結束後，可刪除此檔再重新載入文件。" file))

(defun traceforge-java-lsp--previous (file)
  "讀取 FILE，回傳先前的行程編號與建立時間，尚無記錄時回傳 nil。"
  (condition-case nil
      (with-temp-buffer
        (insert-file-contents-literally file nil 0 40)
        (goto-char (point-min))
        (unless (looking-at traceforge-java-lsp--identity)
          (traceforge-java-lsp--invalid file))
        (cons (string-to-number (match-string 1)) (string-to-number (match-string 2))))
    (file-missing nil)
    (file-error (traceforge-java-lsp--invalid file))))

(defun traceforge-java-lsp--verify (path)
  "新取得 PATH 的鎖後，確認先前的 Java 行程已退出。"
  (let* ((file (expand-file-name traceforge-java-lsp--record path))
         (last (traceforge-java-lsp--previous file)))
    (when last
      (let* ((pid (car last)) (now (traceforge-java-lsp--stamp pid)))
        (cond
         ((equal now (cdr last)) (user-error "%s" traceforge-java-lsp--busy))
         ((and (not now) (memq pid (list-system-processes)))
          (traceforge-java-lsp--invalid file)))))))

(defun traceforge-java-lsp--lock (path)
  "取得並確認 PATH 的鎖，不詢問或搶占。"
  (let* ((guard (expand-file-name "jdt-owner" path))
         (create-lockfiles t) (lock-file-name-transforms nil) (inhibit-quit t)
         (owner (file-locked-p guard)))
    (unless (eq owner t)
      (setq traceforge-java-lsp--guards (delete guard traceforge-java-lsp--guards))
      (when (stringp owner) (user-error "%s" traceforge-java-lsp--busy))
      (cl-letf (((symbol-function 'ask-user-about-lock)
                 (lambda (&rest _) (user-error "%s" traceforge-java-lsp--busy))))
        (lock-file guard))
      (unless (eq t (file-locked-p guard)) (user-error "無法確認 Java 快取鎖")))
    (unless (member guard traceforge-java-lsp--guards)
      (unwind-protect
          (progn
            (traceforge-java-lsp--verify path)
            (push guard traceforge-java-lsp--guards))
        (unless (member guard traceforge-java-lsp--guards) (unlock-file guard))))))

(defun traceforge-java-lsp--jdk (tools)
  "由已核准 TOOLS 的 bin/java.exe 取得 JDK 目錄。"
  (directory-file-name (file-name-directory
                        (directory-file-name (file-name-directory (nth 1 tools))))))

(defconst traceforge-java-lsp--hosts "offline.hosts" "專用的本機名稱解析檔名。")
(defconst traceforge-java-lsp--loopback "127.0.0.1 localhost\n::1 localhost\n"
  "僅允許 JVM 內建解析器查到 localhost 的兩個回送位址。")

(defun traceforge-java-lsp--publish (file text)
  "在 FILE 所在目錄寫入 TEXT，再改名取代 FILE。"
  (when (file-directory-p file) (user-error "Java 快取檔案位置是目錄。%s" file))
  (let ((coding-system-for-write 'utf-8-unix)
        (temp (make-temp-file (concat file ".") nil ".tmp")))
    (unwind-protect
        (progn
          (write-region text nil temp nil 'silent)
          (rename-file temp file t))
      (when (file-exists-p temp) (delete-file temp)))))

(defun traceforge-java-lsp--save (tools child)
  "在核准的 TOOLS 專用快取內發布 CHILD 的識別資料。"
  (let* ((cache (traceforge-java-lsp--directory tools))
         (file (expand-file-name traceforge-java-lsp--record cache))
         (pid (process-id child))
         (stamp (traceforge-java-lsp--stamp pid)))
    (unless stamp (user-error "無法取得 Java 行程 %s 的建立時間" pid))
    (traceforge-java-lsp--publish file (format "%d %d\n" pid stamp))))

(defvar traceforge-java-lsp--connection nil "目前工作台最後建立的 Java 連線。")

(defclass traceforge-java-server (traceforge-eglot-server)
  ((phase :initform 'initial :documentation "尚未收到初次就緒或重新載入的通知時為非 nil。")
   (maven-sync :initform nil :documentation "本輪 Maven 或 Gradle 的更新進度，獨立於文件歸屬。")
   (maven-timer :initform nil :documentation "獨立於文件歸屬核對的建置專案同步時限。")
   (maven-job :initform nil :documentation "已送出更新，等待同步與來源歸屬的工作。")
   (recheck :initform nil :documentation "重新載入前正在等待的工作區檢查。")
   (repairs :initform (make-hash-table :weakness 'key) :documentation "依緩衝區記錄待補送的檔名與進度。")
   (problems :initform (make-hash-table :test #'equal) :documentation "依模組或診斷路徑記錄建置問題。")
   (deadline :initform nil :documentation "匯入計時器，已逾時為 expired。")
   (round :initform (make-symbol "import") :documentation "每輪建置專案來源確認的識別子。"))
  "受工作台管理的 Eclipse JDT LS。")

(defconst traceforge-java-lsp--settings
  '(:import (:gradle (:enabled :json-false :offline (:enabled t) :wrapper (:enabled :json-false))
             :maven (:enabled :json-false :offline (:enabled t)))
    :search (:scope "projectOnly")
    :signatureHelp (:enabled t)
    :completion (:importOrder ["" "javax" "java" "#"])
    :sources (:organizeImports (:starThreshold 5 :staticStarThreshold 3))
    :project (:referencedLibraries []) :telemetry (:enabled :json-false))
  "只使用純 Java 來源，不匯入建置專案或額外的函式庫。")

(defconst traceforge-java-lsp--global "global.xml" "快取內的 Maven 全域設定。")
(defconst traceforge-java-lsp--user "settings.xml" "快取內的 Maven 使用者設定。")

(defconst traceforge-java-lsp--gradle-user "gu" "Gradle 專用的使用者目錄。")

(defun traceforge-java-lsp--gradle-temp (dir)
  "只接受與已建立的 DIR 相同且無空白的路徑，避免同步時拆開初始化腳本名稱。"
  (if (not (string-match-p "[[:space:]]" dir)) dir
    (or (condition-case nil
            (when-let* ((short (w32-short-file-name dir))
                        ((not (string-match-p "[[:space:]]" short)))
                        ((file-equal-p dir short)))
              short)
          (file-error nil))
        (user-error "Gradle 暫存路徑含空白，且 Windows 未提供可核對的短檔名。%s" dir))))

(defun traceforge-java-lsp--jvm-paths (cache &optional gradle-server)
  "取得 CACHE 內的隔離設定。GRADLE-SERVER 表示為匯入 Gradle 的 JDT LS 產生命令列。"
  (let ((tmp (expand-file-name "tmp" cache)))
    (list (concat "-Duser.home=" (expand-file-name "home" cache))
          (concat "-Djava.io.tmpdir=" (if gradle-server (traceforge-java-lsp--gradle-temp tmp) tmp))
          (concat "-Djdk.net.hosts.file=" (expand-file-name traceforge-java-lsp--hosts cache)))))

(defun traceforge-java-lsp--gradle-options (tools cache)
  "為 TOOLS 指定本機分發版與 CACHE，不讓 Buildship 選用 Wrapper。"
  (let* ((options (copy-tree traceforge-java-lsp--settings))
         (imports (plist-get options :import))
         (gradle (plist-get imports :gradle)))
    (setf (plist-get gradle :enabled) t
          (plist-get imports :gradle)
          (append gradle
                  (list :home (traceforge-gradle-option-home (nth 4 tools))
                        :user (list :home (expand-file-name traceforge-java-lsp--gradle-user cache))
                        :java (list :home (traceforge-java-lsp--jdk tools))
                        :jvmArguments ["-Xmx1G"]
                        :arguments ["--offline"]
                        :annotationProcessing '(:enabled :json-false))))
    (append options
            '(:configuration (:updateBuildConfiguration "disabled")
              :jdt (:ls (:protobufSupport (:enabled :json-false) :androidSupport (:enabled :json-false)
                         :aspectjSupport (:enabled :json-false) :kotlinSupport (:enabled :json-false)
                         :groovySupport (:enabled :json-false) :scalaSupport (:enabled :json-false)))))))

(defun traceforge-java-lsp--maven-options (cache)
  "使用 CACHE 內的兩份離線設定匯入 Maven。"
  (let ((paths (list :globalSettings (expand-file-name traceforge-java-lsp--global cache)
                     :userSettings (expand-file-name traceforge-java-lsp--user cache)))
        (options (copy-tree traceforge-java-lsp--settings)))
    (setf (plist-get (plist-get (plist-get options :import) :maven) :enabled) t)
    (append options (list :configuration (list :maven paths :updateBuildConfiguration "disabled")))))

(defun traceforge-java-lsp--options (tools)
  "依 TOOLS 產生初始化和工作區查詢共用的設定。"
  (if (not (nth 4 tools)) traceforge-java-lsp--settings
    (let ((cache (traceforge-java-lsp--directory tools)))
      (append (if (traceforge-gradle-option-p (nth 4 tools))
                  (traceforge-java-lsp--gradle-options tools cache)
                (traceforge-java-lsp--maven-options cache))
              '(:maven (:downloadSources :json-false :updateSnapshots :json-false)
                :autobuild (:enabled :json-false))))))

(defconst traceforge-java-lsp--pom "pom.xml" "Maven 專案描述檔。")

(defun traceforge-java-lsp--build-uri (tools)
  "取得 TOOLS 核准的根建置檔 URI，無 Gradle 建置檔時用根設定檔。"
  (let* ((item (nth 4 tools))
         (name (if (traceforge-gradle-option-p item)
                   (or (traceforge-gradle-option-build item) (traceforge-gradle-option-settings item))
                 traceforge-java-lsp--pom)))
    (eglot-path-to-uri (expand-file-name name (car tools)))))

(cl-defmethod eglot-initialization-options ((server traceforge-java-server))
  "以 SERVER 已核准的文件和匯入選項啟動 Java 服務。"
  (let ((owner (traceforge-service-owner)) (tools (traceforge-service-tools server)))
    (unless (and owner (eq server (traceforge-link-server owner))
                 tools
                 (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files owner)))))
      (user-error "請重新檢查啟動 Java 服務的文件"))
    (traceforge-java-lsp--save tools (traceforge-link-process owner))
    (setq traceforge-java-lsp--connection owner)
    (list :settings (list :java (traceforge-java-lsp--options tools))
          :extendedClientCapabilities '(:classFileContentsSupport t)
          :projectConfigurations (if (nth 4 tools)
                                     (vector (traceforge-java-lsp--build-uri tools))
                                   [])
          :triggerFiles (vector (eglot-path-to-uri buffer-file-name)))))

(cl-defmethod eglot-handle-request
  ((server traceforge-java-server) (_method (eql workspace/configuration)) &key items)
  "只為目前有效的 SERVER 回覆 ITEMS 中的 Java 設定。"
  (let ((tools (traceforge-service-tools server)))
    (vconcat (mapcar (lambda (item)
                       (when (and tools (equal (plist-get item :section) "java"))
                         (traceforge-java-lsp--options tools)))
                     items))))

(defun traceforge-java-lsp--command (tools)
  "使用核准的 TOOLS 與 Windows 共用設定。須先準備環境，才能核對暫存目錄短名。"
  (let* ((cache (traceforge-java-lsp--directory tools))
         (shared (directory-file-name (file-name-directory (nth 3 tools)))))
    (append
     (list (nth 1 tools))
     (when (nth 4 tools) '("-Djava.import.generatesMetadataFilesAtProjectRoot=false"))
     (list "-Declipse.application=org.eclipse.jdt.ls.core.id1"
           "-Dosgi.bundles.defaultStartLevel=4"
           "-Declipse.product=org.eclipse.jdt.ls.core.product"
           "-Dosgi.checkConfiguration=true"
           (concat "-Dosgi.sharedConfiguration.area=" shared)
           "-Dosgi.sharedConfiguration.area.readOnly=true"
           "-Dosgi.configuration.cascaded=true")
     (traceforge-java-lsp--jvm-paths cache (traceforge-gradle-option-p (nth 4 tools)))
     (list "-Xms128m" "-Xmx1G" "--add-modules=ALL-SYSTEM"
           "--add-opens" "java.base/java.util=ALL-UNNAMED"
           "--add-opens" "java.base/java.lang=ALL-UNNAMED"
           "-jar" (nth 2 tools)
           "-configuration" (expand-file-name "c" cache)
           "-data" (expand-file-name "d" cache)))))

(defun traceforge-java-lsp--write (cache name text)
  "發布 CACHE 下的 NAME 和 TEXT，失敗時提示完整路徑。"
  (let ((file (expand-file-name name cache)))
    (condition-case err
        (traceforge-java-lsp--publish file text)
      (file-error (user-error "無法寫入 %s。%s" file (error-message-string err))))))

(defun traceforge-java-lsp--offline (cache item)
  "在已鎖定的 CACHE 發布 ITEM 專用的 Maven 離線設定。"
  (let ((repo (xml-escape-string (traceforge-maven-option-repository item)))
        (start "<settings><offline>true</offline>")
        (mirror (traceforge-maven-option-mirror item))
        (end "</settings>"))
    (traceforge-java-lsp--write cache traceforge-java-lsp--global (concat start end))
    (traceforge-java-lsp--write
     cache traceforge-java-lsp--user
     (concat start "<localRepository>" repo "</localRepository>"
             (when mirror
               (concat "<mirrors><mirror><id>" (xml-escape-string mirror) "</id>"
                       "<mirrorOf>*</mirrorOf><url>https://maven.invalid/</url></mirror></mirrors>"))
             end))))

(defun traceforge-java-lsp--prepare (root cache gradle)
  "只能在 ROOT 外建立服務專用的 CACHE。GRADLE 模式在建立子目錄前就要取得鎖。"
  (when (string-prefix-p root (file-name-as-directory cache) t)
    (user-error "Java 快取不可位於專案內"))
  (condition-case err
      (progn
        (when gradle
          (make-directory cache t)
          (traceforge-java-lsp--lock cache))
        (dolist (dir '("c" "d" "home" "tmp"))
          (make-directory (expand-file-name dir cache) t))
        (unless gradle (traceforge-java-lsp--lock cache)))
    (file-error (user-error "無法建立或鎖定 Java 快取。%s" (error-message-string err))))
  (traceforge-java-lsp--write cache traceforge-java-lsp--hosts traceforge-java-lsp--loopback))

(defconst traceforge-java-lsp--properties
  (concat "org.gradle.daemon.idletimeout=15000\n"
          "org.gradle.java.installations.auto-download=false\n"
          "org.gradle.java.installations.auto-detect=false\n"
          "org.gradle.workers.max=2\n"
          "org.gradle.jvmargs=-Xmx1G\n")
  "每次啟動 Gradle 匯入前重設的使用者設定。")

(defun traceforge-java-lsp--gradle-env (cache item)
  "準備已鎖定的 CACHE，回傳 ITEM 專用的 Gradle 環境變數。"
  (let ((user (expand-file-name traceforge-java-lsp--gradle-user cache))
        (home (traceforge-gradle-option-home item))
        (deps (traceforge-gradle-option-cache item)))
    (traceforge-service-check-string "Gradle 分發目錄" home)
    (when deps (traceforge-service-check-string "Gradle 相依快取" deps))
    (make-directory user t)
    (traceforge-java-lsp--write user "gradle.properties" traceforge-java-lsp--properties)
    (append (list (concat "GRADLE_HOME=" home) (concat "GRADLE_USER_HOME=" user)
                  (concat "JAVA_TOOL_OPTIONS="
                          (mapconcat (lambda (arg) (concat "\"" arg "\""))
                                     (traceforge-java-lsp--jvm-paths cache) " ")))
            (when deps (list (concat "GRADLE_RO_DEP_CACHE=" deps))))))

(defvar traceforge-java-lsp--build-token nil "工作台目前的 Gradle 建置令牌，與服務生命週期無關。")
(defconst traceforge-java-lsp--building "Gradle 建置中" "目前不能啟動另一份 Gradle 工作。")

(defun traceforge-java-lsp-gradle-building-p ()
  "工作台是否持有建置令牌。"
  (not (null traceforge-java-lsp--build-token)))

(defun traceforge-java-lsp-gradle-held-p (token)
  "TOKEN 是否仍為工作台持有的建置令牌。"
  (and token (eq token traceforge-java-lsp--build-token)))

(defun traceforge-java-lsp-gradle-release (token)
  "建置結束或交接後釋放 TOKEN，重複釋放不影響其他建置。"
  (when (traceforge-java-lsp-gradle-held-p token)
    (setq traceforge-java-lsp--build-token nil)))

(defun traceforge-java-lsp--guard-import (option)
  "持有令牌時阻止 OPTION 啟動新的 Gradle 匯入。"
  (when (and (traceforge-gradle-option-p option) (traceforge-java-lsp-gradle-building-p))
    (user-error "%s，請在完成後重新同步" traceforge-java-lsp--building)))

(defun traceforge-java-lsp--environment (tools)
  "以 TOOLS 的核准位置和專用資料目錄建立 Java 行程環境。"
  (traceforge-java-lsp--guard-import (nth 4 tools))
  (let* ((root (car tools)) (jdk (traceforge-java-lsp--jdk tools))
         (cache (traceforge-java-lsp--directory tools))
         (coding (traceforge-service-check-string "Java 快取" cache))
         (system (traceforge-service-variable "SystemRoot" coding))
         (system-bin (expand-file-name "System32" (substring system (length "SystemRoot="))))
         (tmp (expand-file-name "tmp" cache))
         (home (expand-file-name "home" cache))
         (rows (list system (traceforge-service-variable "WINDIR" coding)
                     (concat "JAVA_HOME=" jdk) (concat "PATH=" jdk "/bin;" system-bin)
                     (concat "USERPROFILE=" home) (concat "HOME=" home)
                     (concat "APPDATA=" home) (concat "LOCALAPPDATA=" home)
                     (concat "TEMP=" tmp) (concat "TMP=" tmp)
                     "PATHEXT=.EXE" "NoDefaultCurrentDirectoryInExePath=1")))
    (traceforge-service-check-string "Java 工作區" root)
    (traceforge-service-check-string "JDK" jdk)
    (when-let* ((option (nth 4 tools)) ((traceforge-maven-option-p option))
                (repo (traceforge-maven-option-repository option))
                ((string-search "${" repo)))
      (user-error "Maven 儲存庫 %s 含變數起始符號，請以 TRACEFORGE_MAVEN_REPOSITORY 指定其他儲存庫" repo))
    (traceforge-java-lsp--prepare root cache (traceforge-gradle-option-p (nth 4 tools)))
    (when-let* ((item (nth 4 tools)))
      (if (traceforge-gradle-option-p item)
          (setq rows (append rows (traceforge-java-lsp--gradle-env cache item)))
        (traceforge-java-lsp--offline cache item)))
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defvar traceforge-java-lsp--pending nil "仍在工作區檢查中的 Java 文件。")

(defun traceforge-java-lsp--cancel ()
  "移除目前文件的在途檢查。"
  (setq traceforge-java-lsp--pending (delq (current-buffer) traceforge-java-lsp--pending))
  (traceforge-java-workspace-cancel))

(defun traceforge-java-lsp--allowed-p (item)
  "只採用本次信任期間仍有效的 ITEM。"
  (if (traceforge-gradle-option-p item)
      (traceforge-java-workspace-allowed-p item)
    (traceforge-java-workspace-maven-allowed-p item)))

(defun traceforge-java-lsp--expired (item)
  "說明 ITEM 失效時如何恢復。"
  (concat (if (traceforge-gradle-option-p item) "Gradle" "Maven") " 許可已失效，請重新載入"))

(defun traceforge-java-lsp--obsolete-p (tools)
  "核對舊連線的許可與新 TOOLS 的匯入模式，檢查失敗時也核對許可。"
  (when-let* ((server (traceforge-java-lsp--current)))
    (let ((item (nth 4 (traceforge-service-tools server))))
      (or (and item (not (traceforge-java-lsp--allowed-p item)))
          (and tools (not (eq (type-of item) (type-of (nth 4 tools)))))))))

(defun traceforge-java-lsp--check (callback)
  "核對服務要使用的許可，再交付給 CALLBACK。"
  (cl-pushnew (current-buffer) traceforge-java-lsp--pending)
  (traceforge-java-workspace-check
   (lambda (tools reason)
     (setq traceforge-java-lsp--pending (delq (current-buffer) traceforge-java-lsp--pending))
     (cond
      ((traceforge-java-lsp--obsolete-p tools)
       (let ((message (format "%s，請重新載入文件" (or reason "Java 匯入設定或許可已變更"))))
         (setq traceforge-java-lsp--problem message)
         (traceforge-java-lsp--discard message)))
      ((and (nth 4 tools) (not (traceforge-java-lsp--allowed-p (nth 4 tools))))
       (funcall callback nil (traceforge-java-lsp--expired (nth 4 tools))))
      (t (funcall callback tools reason))))))

(defconst traceforge-java-lsp--profile
  (make-traceforge-profile
   :label "Java" :mode 'java-mode
   :accepts (lambda (file) (string-suffix-p ".java" file t))
   :language "java" :tool "JDT LS" :class 'traceforge-java-server
   :check #'traceforge-java-lsp--check :cancel #'traceforge-java-lsp--cancel
   :command #'traceforge-java-lsp--command
   :environment #'traceforge-java-lsp--environment
   :timeout 'traceforge-java-lsp--timeout :problem 'traceforge-java-lsp--problem
   :hook 'traceforge-java-lsp-state-hook)
  "工作台 Java 分頁的語言服務規格。")

(defvar traceforge-java-lsp--import-timeout 60 "Maven 匯入等待秒數。")
(defvar traceforge-java-lsp--gradle-timeout 180 "Gradle 匯入等待秒數。")
(defvar traceforge-java-lsp--settings-timeout 10 "單檔來源根查詢的等待秒數。")
(defconst traceforge-java-lsp--source-grace 15 "等待同步後來源核對的額外秒數。")
(defconst traceforge-java-lsp--unconfirmed '(awaiting updating expired ambiguous)
  "未確認建置系統完成更新的狀態。")
(defconst traceforge-java-lsp--need-maven "請先載入 Maven 專案" "缺少 Maven 連線的提示。")
(defvar traceforge-java-lsp--recheck-timeout 15 "重新核對工作區的等待秒數。")

(defun traceforge-java-lsp--gradle-p (server)
  "確認 SERVER 使用核准的 Gradle 選項。"
  (traceforge-gradle-option-p (nth 4 (traceforge-service-tools server))))

(defun traceforge-java-lsp--label (server)
  "取得 SERVER 的建置系統名稱。"
  (if (traceforge-java-lsp--gradle-p server) "Gradle" "Maven"))

(defun traceforge-java-lsp--loading (server)
  "回傳等待 SERVER 匯入或核對的提示。"
  (concat "正在匯入 " (traceforge-java-lsp--label server)))

(defvar-local traceforge-java-lsp--membership nil "目前文件的建置專案來源核對。")
(cl-defstruct traceforge-java-membership
  "ROUND 與 FILE 指出適用範圍。結果尚未回覆時為 nil。"
  round file folder result pending)

(defun traceforge-java-lsp--active-p (server)
  "只接收目前信任期間與許可下的 SERVER 回報。"
  (when-let* ((item (nth 4 (traceforge-service-tools server))))
    (traceforge-java-lsp--allowed-p item)))

(defun traceforge-java-lsp--member (server)
  "取得 SERVER 本輪對目前檔名的來源核對。"
  (when-let* ((check traceforge-java-lsp--membership)
              ((eq (traceforge-java-membership-round check) (oref server round)))
              ((equal buffer-file-name (traceforge-java-membership-file check))))
    check))

(defun traceforge-java-lsp--included (server)
  "回傳 SERVER 已確認來源的提示。"
  (concat "已納入 " (traceforge-java-lsp--label server) " 專案"))

(defun traceforge-java-lsp--unknown (server)
  "說明無法核對 SERVER 來源時的恢復方法。"
  (if (traceforge-java-lsp--gradle-p server)
      "無法確認 Gradle 匯入狀態，請檢查檔案是否屬於根設定檔列入的模組，再重新載入"
    "無法確認 Maven 匯入狀態，請檢查檔案是否屬於根 POM 列入的模組，再重新載入"))

(defun traceforge-java-lsp--notify ()
  "逐一通知工作台，不讓單一接收者的錯誤中斷其他通知。"
  (run-hook-wrapped
   'traceforge-java-lsp-state-hook
   (lambda (receiver)
     (condition-case err
         (funcall receiver)
       ((error quit) (message "Java 服務狀態通知失敗。%s" (error-message-string err))))
     nil)))

(defun traceforge-java-lsp--classify (server raw)
  "依 SERVER 回報的 RAW 專案性質與來源目錄判定目前檔案的歸屬。"
  (let ((natures (plist-get raw :org.eclipse.jdt.ls.core.natureIds))
        (paths (plist-get raw :org.eclipse.jdt.ls.core.sourcePaths)))
    (cond
     ((not (and (vectorp natures) (seq-every-p #'stringp natures)
                (vectorp paths) (seq-every-p #'stringp paths)))
      (traceforge-java-lsp--unknown server))
     ((and (seq-contains-p natures
                            (if (traceforge-java-lsp--gradle-p server)
                                "org.eclipse.buildship.core.gradleprojectnature"
                              "org.eclipse.m2e.core.maven2Nature")
                            #'equal)
           (seq-some (lambda (path)
                       (string-prefix-p (concat (traceforge-java-lsp--path path) "/")
                                        buffer-file-name t))
                     paths))
      (traceforge-java-lsp--included server))
     (t (concat "目前文件不屬於已匯入的 " (traceforge-java-lsp--label server) " 專案")))))

(defun traceforge-java-lsp--repair (server)
  "取得 SERVER 對目前檔名的補送記錄。尾端為 nil、sending 或失敗的輪次。"
  (when-let* ((entry (gethash (current-buffer) (oref server repairs)))
              ((equal buffer-file-name (car entry))))
    entry))

(defun traceforge-java-lsp--valid-p (server)
  "確認目前文件仍在有效許可下由 SERVER 接管。"
  (and (traceforge-java-lsp--active-p server)
       (eq server (traceforge-service-server traceforge-java-lsp--profile))))

(defun traceforge-java-lsp--resend (server)
  "透過 Eglot 更新 SERVER 接管的文件，不更動分頁。"
  (condition-case err
      (save-restriction
        (widen)
        (eglot--signal-textDocument/didClose)
        (when (traceforge-java-lsp--valid-p server)
          (eglot--signal-textDocument/didOpen)
          (traceforge-java-lsp--valid-p server)))
    ((error quit)
     (message "%s 文件補送失敗。%s" (traceforge-java-lsp--label server) (error-message-string err))
     nil)))

(defun traceforge-java-lsp--reopen (server entry)
  "為 SERVER 補送 ENTRY 對應的文件，失敗時只允許下一輪重試。"
  (let ((round (oref server round)))
    (setcdr entry 'sending)
    (if (traceforge-java-lsp--resend server)
        (remhash (current-buffer) (oref server repairs))
      (setcdr entry round))))

(defun traceforge-java-lsp--gradle-issue (folder problems)
  "在 PROBLEMS 選出影響 FOLDER 的最高優先問題，同類取最近一層。"
  (let ((best 0) (depth 0) selected)
    (maphash
     (lambda (path issue)
       (let ((parent (file-name-directory path))
             (rank (pcase (car issue) ('failure 3) ('missing 2) (_ 1))))
         (when (and (string-prefix-p parent folder)
                    (or (> rank best) (and (= rank best) (> (length parent) depth))))
           (setq best rank depth (length parent) selected issue))))
     problems)
    selected))

(defun traceforge-java-lsp--issue (server folder)
  "取得 SERVER 中直接影響 FOLDER 的建置問題。"
  (let ((problems (oref server problems)))
    (when (> (hash-table-count problems) 0)
      (if (traceforge-java-lsp--gradle-p server)
          (traceforge-java-lsp--gradle-issue folder problems)
        (gethash folder problems)))))

(defun traceforge-java-lsp--restore (server check)
  "確認 SERVER 已納入 CHECK 的文件且匯入錯誤已清除，才補送最新內容。"
  (when-let* ((entry (traceforge-java-lsp--repair server))
              ((not (memq (cdr entry) (list 'sending (oref server round)))))
              ((equal (traceforge-java-membership-result check) (traceforge-java-lsp--included server)))
              (folder (traceforge-java-membership-folder check))
              ((not (memq (car (traceforge-java-lsp--issue server folder)) '(failure parent))))
              ((traceforge-java-lsp--valid-p server)))
    (traceforge-java-lsp--reopen server entry)))

(defun traceforge-java-lsp--track (server)
  "在 SERVER 接管期間記下本模組曾匯入失敗的文件。"
  (when-let* (((eglot-managed-p))
              ((eq server eglot--cached-server))
              ((eq server (traceforge-java-lsp--import-server)))
              ((not (traceforge-java-lsp--repair server)))
              ((> (hash-table-count (oref server problems)) 0))
              (folder (if-let* ((check (traceforge-java-lsp--member server)))
                          (traceforge-java-membership-folder check)
                        (traceforge-java-lsp--module server)))
              ((memq (car (traceforge-java-lsp--issue server folder)) '(failure parent))))
    (puthash (current-buffer) (cons buffer-file-name nil) (oref server repairs))))

(defun traceforge-java-lsp--resolve (server check raw)
  "只為仍由 SERVER 接管且正等待 CHECK 的文件採用 RAW。"
  (when (and (traceforge-java-lsp--valid-p server)
             (eq check (traceforge-java-lsp--member server))
             (not (traceforge-java-membership-result check)))
    (if (traceforge-java-membership-pending check)
        (traceforge-java-lsp--request server)
      (setf (traceforge-java-membership-result check) (traceforge-java-lsp--classify server raw))
      (traceforge-java-lsp--restore server check)
      (traceforge-java-lsp--notify))))

(defun traceforge-java-lsp--module (server)
  "Gradle 使用文件目錄。Maven 向上尋找最近的 POM，止於 SERVER 的工作區根。"
  (let ((root (car (traceforge-service-tools server)))
        (folder (file-name-directory buffer-file-name)))
    (while (and (not (traceforge-java-lsp--gradle-p server))
                (> (length folder) (length root))
                (string-prefix-p root folder t)
                (not (file-exists-p (expand-file-name traceforge-java-lsp--pom folder))))
      (setq folder (file-name-directory (directory-file-name folder))))
    (downcase folder)))

(defun traceforge-java-lsp--request (server)
  "向 SERVER 確認目前文件所屬專案的性質與來源根。"
  (let* ((buffer (current-buffer))
         (check (make-traceforge-java-membership :round (oref server round) :file buffer-file-name
                                                  :folder (traceforge-java-lsp--module server)))
         (receive (lambda (raw)
                    (when (buffer-live-p buffer)
                      (with-current-buffer buffer (traceforge-java-lsp--resolve server check raw)))))
         (params (list :command "java.project.getSettings"
                       :arguments (vector (eglot-path-to-uri buffer-file-name)
                                          ["org.eclipse.jdt.ls.core.natureIds"
                                           "org.eclipse.jdt.ls.core.sourcePaths"]))))
    (setq traceforge-java-lsp--membership check)
    (traceforge-java-lsp--track server)
    (condition-case nil
        (jsonrpc-async-request
         server :workspace/executeCommand params
         :success-fn receive :error-fn (lambda (_) (funcall receive nil))
         :timeout traceforge-java-lsp--settings-timeout :timeout-fn (lambda () (funcall receive nil)))
      (error (funcall receive nil)))))

(defun traceforge-java-lsp--inspect (server refresh)
  "只在 SERVER 接管後核對文件。REFRESH 時合併尚未回覆期間的狀態更新。"
  (when (eq server (traceforge-service-server traceforge-java-lsp--profile))
    (let ((check (traceforge-java-lsp--member server)))
      (cond
       ((not check) (traceforge-java-lsp--request server))
       ((not refresh) nil)
       ((traceforge-java-membership-result check) (traceforge-java-lsp--request server))
       (t (setf (traceforge-java-membership-pending check) t))))))

(defun traceforge-java-lsp--managed ()
  "在 Eglot 已送出文件開啟通知後處理新分頁。"
  (when-let* (((eq major-mode 'java-mode))
              ((eglot-managed-p))
              (server (traceforge-java-lsp--import-server))
              ((traceforge-java-lsp--active-p server)))
    (traceforge-java-lsp--track server)
    (unless (oref server phase) (traceforge-java-lsp--inspect server nil))))

(defun traceforge-java-lsp--each (action)
  "對目前連線的每份文件執行 ACTION。"
  (dolist (pair (traceforge-link-files traceforge-java-lsp--connection))
    (when (buffer-live-p (car pair))
      (with-current-buffer (car pair) (funcall action)))))

(defun traceforge-java-lsp--clear-timeout (server)
  "解除 SERVER 的匯入時限。"
  (let ((timer (oref server deadline)))
    (when (timerp timer) (cancel-timer timer))
    (oset server deadline nil)))

(defun traceforge-java-lsp--limit (server)
  "依 SERVER 的建置系統取得匯入和同步時限。"
  (if (traceforge-java-lsp--gradle-p server)
      traceforge-java-lsp--gradle-timeout
    traceforge-java-lsp--import-timeout))

(defun traceforge-java-lsp--wait (server)
  "為 SERVER 此輪匯入設定等待上限，逾時後仍接受有效通知。"
  (traceforge-java-lsp--clear-timeout server)
  (oset server deadline
        (run-at-time (traceforge-java-lsp--limit server) nil
                     (lambda ()
                       (when (traceforge-java-lsp--active-p server)
                         (oset server deadline 'expired)
                         (traceforge-java-lsp--notify))))))

(defun traceforge-java-lsp--resume (server)
  "SERVER 已收到匯入通知，重新查詢本輪文件。"
  (traceforge-java-lsp--clear-timeout server)
  (oset server phase nil)
  (traceforge-java-lsp--each (lambda () (traceforge-java-lsp--inspect server t)))
  (traceforge-java-lsp--notify))

(defconst traceforge-java-lsp--project-status "ProjectStatus" "JDT LS 專案狀態通知。")

(defun traceforge-java-lsp--end-sync (server state)
  "解除 SERVER 此輪建置等待，記錄 STATE。"
  (when-let* ((timer (oref server maven-timer)))
    (cancel-timer timer)
    (oset server maven-timer nil))
  (oset server maven-sync state))

(defun traceforge-java-lsp--sync-timeout (server round)
  "只在 SERVER 同一輪 ROUND 還在等候通知時回報同步逾時。"
  (when (and (eq round (oref server round))
             (memq (oref server maven-sync) '(awaiting updating))
             (traceforge-java-lsp--active-p server))
    (traceforge-java-lsp--end-sync server 'expired)
    (traceforge-java-lsp--notify)))

(defun traceforge-java-lsp--begin-sync (server)
  "為 SERVER 等候建置系統更新訊號。已送出且未完成的兩輪無法區分。"
  (if (or (eq (oref server phase) 'initial)
          (memq (oref server maven-sync) traceforge-java-lsp--unconfirmed))
      (traceforge-java-lsp--end-sync server 'ambiguous)
    (oset server maven-sync 'awaiting)
    (oset server maven-timer
          (run-at-time (traceforge-java-lsp--limit server) nil
                       #'traceforge-java-lsp--sync-timeout server (oref server round)))))

(defun traceforge-java-lsp--sync-status (server type message)
  "按 SERVER 回報的 TYPE 與 MESSAGE 順序確認專案更新，不推論建置成功。"
  (pcase (oref server maven-sync)
    ('awaiting
     (when (and (equal type "Message") (equal message "Updating project configurations..."))
       (oset server maven-sync 'updating)))
    ('updating
     (when (and (equal type traceforge-java-lsp--project-status) (member message '("OK" "WARNING")))
       (traceforge-java-lsp--end-sync server 'done)))))

(cl-defmethod eglot-handle-notification
  ((server traceforge-java-server) (_method (eql language/status)) &key type message &allow-other-keys)
  "依 SERVER 的 TYPE 與 MESSAGE 記錄同步進度。文件歸屬仍須另行核對。"
  (when (traceforge-java-lsp--active-p server)
    (traceforge-java-lsp--sync-status server type message)
    (when (or (and (equal type "ServiceReady") (eq (oref server phase) 'initial))
              (and (equal type traceforge-java-lsp--project-status) (not (eq (oref server phase) 'initial))))
      (traceforge-java-lsp--resume server))))

(defun traceforge-java-lsp--diagnostic-path (server uri)
  "只解碼 SERVER 工作區內的本機 URI，不開檔。將根目錄統一為帶尾斜線的路徑。"
  (when-let* (((stringp uri))
              ((string-prefix-p "file:///" uri t))
              (root (car (traceforge-service-tools server)))
              (bytes (url-unhex-string (encode-coding-string (substring uri 8) 'utf-8-unix)))
              (name (decode-coding-string bytes 'utf-8-unix)))
    (cond
     ((string-equal-ignore-case name (directory-file-name root)) (downcase root))
     ((string-prefix-p root name t)
      (let ((relative (substring name (length root))))
        (unless (or (string-prefix-p "/" relative)
                    (string-match-p (rx (or (any "\\:" control) "//" (seq (any ". ") "/"))) relative))
          (downcase name)))))))

(defun traceforge-java-lsp--diagnostic-key (server uri)
  "為 SERVER 選取相關的建置問題。Maven 以 POM 所在目錄為鍵，Gradle 以完整路徑為鍵。"
  (when-let* ((path (traceforge-java-lsp--diagnostic-path server uri)))
    (let ((file (file-name-nondirectory path)))
      (if-let* ((tools (traceforge-service-tools server))
                (item (nth 4 tools))
                ((traceforge-gradle-option-p item)))
          (let ((root (downcase (car tools))))
            (when (or (equal path root)
                      (equal path (concat root (traceforge-gradle-option-settings item)))
                      (member file '("build.gradle" "build.gradle.kts")))
              path))
        (when (equal file traceforge-java-lsp--pom) (file-name-directory path))))))

(defconst traceforge-java-lsp--gradle-failure
  "The supplied phased action failed with an exception."
  "Buildship 回報匯入失敗時的固定開頭。")

(defun traceforge-java-lsp--gradle-diagnosis (full)
  "從 FULL 擷取 Gradle 錯誤，讓過長的快取路徑不致遮蔽腳本行號。"
  (cond
   ((string-prefix-p traceforge-java-lsp--gradle-failure full)
    (let* ((start (or (string-search "startup failed:" full)
                      (length traceforge-java-lsp--gradle-failure)))
           (detail (string-trim-left (substring full start))))
      (cons 'failure (if (string-empty-p detail) full detail))))
   ((string-prefix-p "Unresolved dependency:" full) (cons 'missing full))
   (t (cons 'other full))))

(defun traceforge-java-lsp--maven-diagnosis (full)
  "由完整訊息 FULL 判定 Maven 問題。"
  (cond
   ((or (string-prefix-p "CoreException: Could not calculate build plan:" full)
        (and (string-prefix-p "Plugin " full)
             (string-search " or one of its dependencies could not be resolved:" full)))
    (cons 'failure full))
   ((and (string-prefix-p "Project build error: Non-resolvable parent POM" full)
         (string-search "in offline mode" full))
    (cons 'parent full))
   ((string-search "Missing artifact " full) (cons 'missing full))
   (t (cons 'other full))))

(defun traceforge-java-lsp--diagnosis (server entry)
  "依 SERVER 的匯入模式辨認錯誤 ENTRY，分類後才縮短顯示文字。"
  (when-let* (((equal (plist-get entry :severity) 1))
              (raw (plist-get entry :message))
              ((stringp raw))
              (full (string-trim (replace-regexp-in-string "[[:cntrl:]]+" " " raw)))
              ((not (string-empty-p full)))
              (issue (if (traceforge-java-lsp--gradle-p server)
                         (traceforge-java-lsp--gradle-diagnosis full)
                       (traceforge-java-lsp--maven-diagnosis full)))
              (text (cdr issue)))
    (cons (car issue) (substring-no-properties text 0 (min 480 (length text))))))

(defun traceforge-java-lsp--reconcile (server issue)
  "依 SERVER 本次更新的 ISSUE 檢查是否需要記錄或補送文件。"
  (cond
   ((memq (car issue) '(failure parent))
    (traceforge-java-lsp--each (lambda () (traceforge-java-lsp--track server))))
   ((> (hash-table-count (oref server repairs)) 0)
    (traceforge-java-lsp--each
     (lambda ()
       (when-let* ((check (traceforge-java-lsp--member server)))
         (traceforge-java-lsp--restore server check)))))))

(defun traceforge-java-lsp--diagnostics (server key diagnostics)
  "更新 SERVER 在 KEY 的建置錯誤。DIAGNOSTICS 沒有錯誤時清除。"
  (when (vectorp diagnostics)
    (let* ((issues (delq nil (mapcar (lambda (d) (traceforge-java-lsp--diagnosis server d))
                                    diagnostics)))
           (top (or (assq 'failure issues) (assq 'parent issues) (assq 'missing issues) (car issues)))
           (problems (oref server problems)))
      (if top (puthash key top problems) (remhash key problems))
      (traceforge-java-lsp--reconcile server top)
      (if (eq (oref server phase) 'reload)
          (traceforge-java-lsp--resume server)
        (traceforge-java-lsp--notify)))))

(cl-defmethod eglot-handle-notification :around
  ((server traceforge-java-server) (_method (eql textDocument/publishDiagnostics))
   &key uri diagnostics &allow-other-keys)
  "在篩除未開啟文件前接收 SERVER 傳入的建置診斷。"
  (if-let* (((traceforge-java-lsp--active-p server))
            (key (traceforge-java-lsp--diagnostic-key server uri)))
      (traceforge-java-lsp--diagnostics server key diagnostics)
    (cl-call-next-method)))

(defun traceforge-java-lsp--connected (server)
  "當 SERVER 先收到 ServiceReady，再於握手完成時補查已接管文件。"
  (when (and (object-of-class-p server 'traceforge-java-server)
             (traceforge-java-lsp--active-p server))
    (if (oref server phase) (traceforge-java-lsp--wait server)
      (traceforge-java-lsp--each (lambda () (traceforge-java-lsp--inspect server nil))))))

(add-hook 'eglot-managed-mode-hook #'traceforge-java-lsp--managed)
(add-hook 'eglot-connect-hook #'traceforge-java-lsp--connected 90)

(defun traceforge-java-lsp--current ()
  "取得本次信任期間最後建立且仍在使用中的 Java 服務。"
  (when-let* ((link traceforge-java-lsp--connection)
              (server (traceforge-link-server link))
              ((traceforge-service-tools server)))
    server))

(defun traceforge-java-lsp--discard (reason)
  "將 REASON 留給連線上的每個分頁，再停止行程並通知。"
  (let ((buffers (mapcar #'car (traceforge-link-files traceforge-java-lsp--connection))))
    (dolist (buffer (append buffers traceforge-java-lsp--pending))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (setq traceforge-java-lsp--problem reason)))))
  (traceforge-java-lsp-stop)
  (traceforge-java-lsp--notify))

(defun traceforge-java-lsp--import-server ()
  "取得目前文件在本次信任期間使用的建置專案服務。"
  (when-let* ((link (traceforge-service-owner traceforge-java-lsp--profile))
              (server (traceforge-link-server link))
              ((nth 4 (traceforge-service-tools server)))
              ((equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files link))))))
    server))

(defun traceforge-java-lsp--problem-text (server issue)
  "顯示 SERVER 的建置問題 ISSUE 與可用的恢復方法。"
  (if (not (traceforge-java-lsp--gradle-p server))
      (traceforge-java-lsp--maven-text issue)
    (pcase (car issue)
      ('failure (concat "Gradle 匯入失敗，Java 功能無法使用。" (cdr issue)))
      ('missing (concat "Gradle 缺件。" (cdr issue) "。請檢查 TRACEFORGE_GRADLE_DEPENDENCY_CACHE"))
      (_ (concat "Gradle 專案錯誤。" (cdr issue))))))

(defun traceforge-java-lsp--maven-text (issue)
  "依 ISSUE 類型顯示說明，只在缺件且有個人設定檔時提示環境變數。"
  (let* ((failure (eq (car issue) 'failure))
         (missing (or (memq (car issue) '(missing parent))
                      (and failure (string-search "could not be resolved" (cdr issue)))))
         (option (traceforge-java-workspace-maven-option)))
    (concat (cond (failure "Maven 匯入失敗，Java 功能無法使用。")
                  (missing "Maven 缺件。")
                  (t "Maven 專案錯誤。"))
            (cdr issue)
            (when (and missing option (traceforge-maven-option-settings option))
              "。未讀取個人設定檔，請檢查 TRACEFORGE_MAVEN_REPOSITORY 和 TRACEFORGE_MAVEN_MIRROR_ID"))))

(defun traceforge-java-lsp--blocked (server reason)
  "在 SERVER 的來源核對結果 REASON 前附上目前的建置問題。"
  (if-let* ((notice (traceforge-java-lsp--notice server)))
      (concat notice "。" reason)
    reason))

(defun traceforge-java-lsp--result (server)
  "回報 SERVER 目前文件的查詢資格，只有影響此文件的建置失敗可阻擋已納入的文件。"
  (let* ((check (traceforge-java-lsp--member server))
         (issue (and check (traceforge-java-lsp--issue server (traceforge-java-membership-folder check))))
         (repair (cdr (traceforge-java-lsp--repair server)))
         (result (and check (traceforge-java-membership-result check))))
    (cond
     ((not (traceforge-java-lsp--active-p server))
      (traceforge-java-lsp--expired (nth 4 (traceforge-service-tools server))))
     ((eq (oref server deadline) 'expired) (traceforge-java-lsp--blocked server (traceforge-java-lsp--unknown server)))
     ((oref server phase) (traceforge-java-lsp--loading server))
     ((eq (car issue) 'failure)
      (if (or (not result) (equal result (traceforge-java-lsp--included server)))
          (traceforge-java-lsp--problem-text server issue)
        (traceforge-java-lsp--blocked server result)))
     ((eq repair (oref server round)) (traceforge-java-lsp--blocked server (traceforge-java-lsp--unknown server)))
     ((or (eq repair 'sending) (not result)) (traceforge-java-lsp--loading server))
     ((equal result (traceforge-java-lsp--included server)) result)
     (t (traceforge-java-lsp--blocked server result)))))

(defun traceforge-java-lsp--ancestor (folder problems)
  "從 PROBLEMS 找出 FOLDER 最接近的上層問題。"
  (cl-loop with nearest
           for path being the hash-keys of problems
           when (and (> (length path) (length nearest)) (string-prefix-p path folder))
           do (setq nearest path)
           finally return (when nearest (concat "上層 POM 錯誤。" (cdr (gethash nearest problems))))))

(defun traceforge-java-lsp--notice (server)
  "顯示 SERVER 目前文件的建置問題。Maven 另可提示上層 POM 錯誤。"
  (when-let* ((problems (oref server problems))
              ((> (hash-table-count problems) 0))
              (folder (if-let* ((check (traceforge-java-lsp--member server)))
                          (traceforge-java-membership-folder check)
                        (if (traceforge-java-lsp--gradle-p server)
                            (traceforge-java-lsp--module server)
                          (downcase (car (traceforge-service-tools server)))))))
    (if-let* ((issue (traceforge-java-lsp--issue server folder)))
        (traceforge-java-lsp--problem-text server issue)
      (unless (traceforge-java-lsp--gradle-p server)
        (traceforge-java-lsp--ancestor folder problems)))))

(defun traceforge-java-lsp--sync-busy-text (server)
  "依 SERVER 的建置系統提示同步中。"
  (concat (traceforge-java-lsp--label server) " 同步中"))

(defun traceforge-java-lsp--sync-reason (server)
  "取得 SERVER 不能提供建置資料的同步原因。"
  (let ((label (traceforge-java-lsp--label server)))
    (pcase (oref server maven-sync)
      ('ambiguous (concat "多次 " label " 同步重疊，無法確認結果，請關閉並重開工作台"))
      ('expired (concat label " 同步逾時，未收到完成狀態，請關閉並重開工作台"))
      ('failed (concat label " 更新要求失敗，請重新同步"))
      ((or 'awaiting 'updating) (traceforge-java-lsp--sync-busy-text server)))))

(defun traceforge-java-lsp--gradle-wait (server)
  "回報 SERVER 尚未完成的匯入或同步，不依賴建置診斷或來源歸屬。"
  (cond
   ((traceforge-java-lsp-gradle-building-p) traceforge-java-lsp--building)
   ((oref server recheck) "正在核對 Gradle 工作區")
   ((eq (oref server phase) 'initial)
    (if (eq (oref server deadline) 'expired)
        "Gradle 初次匯入逾時，請稍後再試或重開工作台"
      (traceforge-java-lsp--loading server)))
   (t (traceforge-java-lsp--sync-reason server))))

(defun traceforge-java-lsp-gradle-context ()
  "取得目前 Java 文件的 Gradle 建置資料或原因，無相符連線時回傳 nil。
選項為唯讀。來源集由 Gradle 判斷，啟動前仍須取得建置令牌。"
  (when-let* (((eq major-mode 'java-mode))
              (server (traceforge-java-lsp--import-server))
              (tools (traceforge-service-tools server))
              (item (nth 4 tools))
              ((traceforge-gradle-option-p item)))
    (or (unless (traceforge-java-lsp--allowed-p item) (traceforge-java-lsp--expired item))
        (traceforge-java-lsp--gradle-wait server)
        (let ((current (traceforge-service-server traceforge-java-lsp--profile)))
          (if (eq current server)
              (list :root (car tools) :java (cadr tools) :option item :cache (traceforge-java-lsp--directory tools))
            (and (stringp current) current))))))

(defun traceforge-java-lsp-gradle-acquire (context)
  "重查 CONTEXT 的選項並取得唯一的建置令牌，交接或結束後須釋放。"
  (let ((current (traceforge-java-lsp-gradle-context)))
    (when (stringp current) (user-error "%s" current))
    (unless (and current (consp context) (eq (plist-get context :option) (plist-get current :option)))
      (user-error "Gradle 建置設定或許可已變更，請重新執行"))
    (setq traceforge-java-lsp--build-token (make-symbol "gradle-build"))))

(defun traceforge-java-lsp-maven-context ()
  "取得目前文件的 Maven 建置資料或阻擋原因，沒有相符連線時為 nil。
選項為唯讀。後續操作須重新比對 :server 和 :round 的身分。"
  (when-let* (((eq major-mode 'java-mode))
              (server (traceforge-java-lsp--import-server))
              (tools (traceforge-service-tools server))
              (item (nth 4 tools))
              ((traceforge-maven-option-p item)))
    (or (unless (traceforge-java-lsp--allowed-p item) (traceforge-java-lsp--expired item))
        (and (oref server recheck) "正在核對 Maven 工作區")
        (traceforge-java-lsp--sync-reason server)
        (let ((current (traceforge-java-lsp-server)))
          (if (eq current server)
              (list :server server :round (oref server round) :root (car tools) :option item :java (cadr tools))
            (and (stringp current) current))))))

(defun traceforge-java-lsp-maven-status ()
  "只回傳 Maven 連線的匯入說明。"
  (when-let* ((server (traceforge-java-lsp--import-server))
              ((not (traceforge-java-lsp--gradle-p server))))
    (traceforge-java-lsp-import-status)))

(defun traceforge-java-lsp-import-status ()
  "回傳目前文件的匯入說明，沒有建置專案連線時回傳 nil。"
  (when-let* ((server (traceforge-java-lsp--import-server)))
    (let ((result (traceforge-java-lsp--result server)))
      (if (equal result (traceforge-java-lsp--included server))
          (or (traceforge-java-lsp--notice server) result)
        result))))

(defun traceforge-java-lsp-maven-stop ()
  "停用 Maven 操作時停止 Maven 連線。"
  (when (traceforge-maven-option-p (nth 4 (traceforge-service-tools (traceforge-java-lsp--current))))
    (traceforge-java-lsp-import-stop)))

(defun traceforge-java-lsp-import-stop ()
  "只停止已建立的建置專案服務，保留純 Java。"
  (when-let* ((server (traceforge-java-lsp--current))
              ((nth 4 (traceforge-service-tools server))))
    (traceforge-java-lsp--discard
     (concat (traceforge-java-lsp--label server) " 已停用，請重新載入文件"))))

(defun traceforge-java-lsp--update (server tools)
  "依重查的 TOOLS 要求 SERVER 更新根建置設定。"
  (let ((uri (traceforge-java-lsp--build-uri tools)))
    (oset server round (make-symbol "reload"))
    (traceforge-java-lsp--begin-sync server)
    (oset server phase 'reload)
    (traceforge-java-lsp--wait server)
    (condition-case err
        (jsonrpc-notify server :java/projectConfigurationsUpdate
                        (list :identifiers (vector (list :uri uri))))
      (error
       (traceforge-java-lsp--clear-timeout server)
       (oset server deadline 'expired)
       (when (eq (oref server maven-sync) 'awaiting)
         (traceforge-java-lsp--end-sync server 'failed))
       (message "%s 更新要求失敗。%s" (traceforge-java-lsp--label server) (error-message-string err))))
    (traceforge-java-lsp--notify)))

(cl-defstruct traceforge-java-recheck
  "SERVER 由 BUFFER 發起的檢查，可續等 FILE 的 ROUND，並由 STATE 監聽。"
  server buffer timer file allowed callback round state)

(defvar-local traceforge-java-lsp--checking nil "目前文件發起的重新載入檢查。")

(defun traceforge-java-lsp--unwatch (job cancel)
  "移除 JOB 的文件掛鉤。CANCEL 非 nil 時另撤回工作區檢查。"
  (when-let* ((buffer (traceforge-java-recheck-buffer job))
              ((buffer-live-p buffer))
              ((eq job (buffer-local-value 'traceforge-java-lsp--checking buffer))))
    (with-current-buffer buffer
      (remove-hook 'kill-buffer-hook #'traceforge-java-lsp--abandon t)
      (remove-hook 'change-major-mode-hook #'traceforge-java-lsp--abandon t)
      (remove-hook 'after-set-visited-file-name-hook #'traceforge-java-lsp--abandon t)
      (setq traceforge-java-lsp--checking nil)
      (when cancel (traceforge-java-lsp--cancel)))))

(defun traceforge-java-lsp--release (job cancel)
  "解除 JOB 的時限及掛鉤。CANCEL 非 nil 時另撤回尚在重查的工作。"
  (let* ((server (traceforge-java-recheck-server job))
         (checking (and server (eq job (oref server recheck)))))
    (when checking (oset server recheck nil))
    (when (and server (eq job (oref server maven-job))) (oset server maven-job nil))
    (when-let* ((timer (traceforge-java-recheck-timer job)))
      (cancel-timer timer)
      (setf (traceforge-java-recheck-timer job) nil))
    (when-let* ((hook (traceforge-java-recheck-state job)))
      (remove-hook 'traceforge-java-lsp-state-hook hook)
      (setf (traceforge-java-recheck-state job) nil))
    (traceforge-java-lsp--unwatch job (and cancel checking))))

(defun traceforge-java-lsp--deliver (job result)
  "將建置資料或原因 RESULT 交給已解除等待的 JOB，最多一次。"
  (when-let* ((callback (traceforge-java-recheck-callback job)))
    (setf (traceforge-java-recheck-callback job) nil)
    (condition-case err
        (funcall callback (and (consp result) result) (and (stringp result) result))
      ((error quit) (message "接收 Maven 同步結果失敗。%s" (error-message-string err))))))

(defun traceforge-java-lsp--abandon ()
  "發起文件消失、改名或改變模式時解除等待。"
  (when-let* ((job traceforge-java-lsp--checking))
    (traceforge-java-lsp--release job t)
    (traceforge-java-lsp--deliver job "Maven 來源文件已變更或關閉")))

(defun traceforge-java-lsp--expire (job)
  "工作區檢查或同步未回呼時，讓 JOB 失效。"
  (let ((server (traceforge-java-recheck-server job)))
    (cond
     ((eq job (oref server recheck))
      (traceforge-java-lsp--release job t)
      (cond ((traceforge-java-recheck-callback job)
             (traceforge-java-lsp--deliver job "Maven 工作區重查逾時，請重新載入"))
            ((traceforge-java-lsp--active-p server)
             (message "%s 工作區重查逾時，請重新載入" (traceforge-java-lsp--label server)))))
     ((eq job (oref server maven-job))
      (traceforge-java-lsp--release job nil)
      (traceforge-java-lsp--deliver job "等待 Maven 同步與文件核對逾時")))))

(defun traceforge-java-lsp--sync-invalid (job)
  "在原文件中核對 JOB 的服務、輪次與執行許可，失效時回傳原因。"
  (let ((server (traceforge-java-recheck-server job))
        (round (traceforge-java-recheck-round job)))
    (cond
     ((not (and (eq major-mode 'java-mode)
                (equal buffer-file-name (traceforge-java-recheck-file job))
                (eq server (traceforge-java-lsp--import-server))
                (or (not round) (eq round (oref server round)))))
      "Maven 文件、服務或同步輪次已變更")
     ((not (and (traceforge-java-lsp--valid-p server)
                (condition-case nil (funcall (traceforge-java-recheck-allowed job))
                  ((error quit) nil))))
      "Maven 服務或執行許可已失效"))))

(defun traceforge-java-lsp--sync-result (server)
  "取得 SERVER 的同步結果或原因，尚須等待時為 nil。"
  (unless (memq (oref server maven-sync) '(awaiting updating))
    (or (traceforge-java-lsp--sync-reason server)
        (let ((context (traceforge-java-lsp-maven-context)))
          (cond
           ((consp context) context)
           ((equal (traceforge-java-lsp--result server) (traceforge-java-lsp--loading server)) nil)
           (t (or context "無法確認 Maven 文件歸屬")))))))

(defun traceforge-java-lsp--observe (job)
  "確認 JOB 尚有效，取得最終結果才解除等待。"
  (when-let* ((server (traceforge-java-recheck-server job))
              ((eq job (oref server maven-job)))
              (buffer (traceforge-java-recheck-buffer job))
              (result (if (buffer-live-p buffer)
                          (with-current-buffer buffer
                            (or (traceforge-java-lsp--sync-invalid job)
                                (traceforge-java-lsp--sync-result server)))
                        "Maven 文件已關閉")))
    (traceforge-java-lsp--release job nil)
    (traceforge-java-lsp--deliver job result)))

(defun traceforge-java-lsp--send-sync (job tools)
  "使用已核對的 TOOLS 送出 JOB，立即核對送出期間發生的狀態變更。"
  (let ((server (traceforge-java-recheck-server job))
        (hook (lambda () (traceforge-java-lsp--observe job))))
    (cancel-timer (traceforge-java-recheck-timer job))
    (setf (traceforge-java-recheck-timer job) nil)
    (oset server recheck nil)
    (oset server maven-job job)
    (traceforge-java-lsp--update server tools)
    (when (eq job (oref server maven-job))
      (setf (traceforge-java-recheck-round job) (oref server round)
            (traceforge-java-recheck-state job) hook
            (traceforge-java-recheck-timer job)
            (run-at-time (+ traceforge-java-lsp--import-timeout traceforge-java-lsp--source-grace)
                         nil #'traceforge-java-lsp--expire job))
      (add-hook 'traceforge-java-lsp-state-hook hook)
      (traceforge-java-lsp--observe job))))

(defun traceforge-java-lsp--checked (job tools reason)
  "依 JOB 的 TOOLS 與 REASON 決定是否送出更新。"
  (let* ((server (traceforge-java-recheck-server job))
         (sync (traceforge-java-recheck-callback job))
         (issue (or reason (and sync (eq job (oref server recheck))
                                (traceforge-java-lsp--sync-invalid job)))))
    (when (eq job (oref server recheck))
      (unless (and sync (not issue)) (traceforge-java-lsp--release job nil))
      (cond
       ((and sync issue) (traceforge-java-lsp--deliver job issue))
       (sync (traceforge-java-lsp--send-sync job tools))
       (reason (message "%s 無法重新載入。%s" (traceforge-java-lsp--label server) reason))
       ((traceforge-java-lsp--valid-p server) (traceforge-java-lsp--update server tools))))))

(defun traceforge-java-lsp--recheck (server &optional request)
  "為 SERVER 檢查匯入選項。REQUEST 非 nil 時繼續等待 Maven 同步。"
  (let ((job (or request (make-traceforge-java-recheck :server server :buffer (current-buffer)))))
    (oset server recheck job)
    (setq traceforge-java-lsp--checking job)
    (add-hook 'kill-buffer-hook #'traceforge-java-lsp--abandon nil t)
    (add-hook 'change-major-mode-hook #'traceforge-java-lsp--abandon nil t)
    (when request (add-hook 'after-set-visited-file-name-hook #'traceforge-java-lsp--abandon nil t))
    (setf (traceforge-java-recheck-timer job)
          (run-at-time traceforge-java-lsp--recheck-timeout nil #'traceforge-java-lsp--expire job))
    (traceforge-java-lsp--check
     (lambda (tools reason) (traceforge-java-lsp--checked job tools reason)))))

(defun traceforge-java-lsp--sync-busy (server)
  "SERVER 有尚未完成的專案更新或工作時拒絕重入。"
  (when (or (oref server maven-job) (memq (oref server maven-sync) '(awaiting updating)))
    (user-error "%s" (traceforge-java-lsp--sync-busy-text server))))

(defun traceforge-java-lsp-maven-sync (allowed callback)
  "重查目前 Maven 文件後同步。ALLOWED 是原文件的無參數許可函式。
CALLBACK 可能立即收到建置資料與 nil，或 nil 與原因。回傳可取消的工作。"
  (let* ((server (traceforge-java-lsp--import-server))
         (job (make-traceforge-java-recheck :server server :buffer (current-buffer)
                                           :file buffer-file-name :allowed allowed :callback callback)))
    (condition-case err
        (let ((context (traceforge-java-lsp-maven-context)))
          (unless context (user-error "%s" traceforge-java-lsp--need-maven))
          (traceforge-java-lsp--sync-busy server)
          (when (and (stringp context)
                     (or (oref server recheck) (not (eq 'failed (oref server maven-sync)))))
            (user-error "%s" context))
          (traceforge-java-lsp--recheck server job))
      ((error quit)
       (traceforge-java-lsp--release job t)
       (traceforge-java-lsp--deliver job (error-message-string err))))
    job))

(defun traceforge-java-lsp-maven-cancel (job)
  "取消 JOB，不再回呼。若更新已送出，不中止服務的同步。"
  (when (traceforge-java-recheck-callback job)
    (setf (traceforge-java-recheck-callback job) nil)
    (traceforge-java-lsp--release job t)))

(defun traceforge-java-lsp-maven-reload ()
  "只接受 Maven 分頁的重新載入要求。"
  (let ((server (traceforge-java-lsp--import-server)))
    (unless (and server (not (traceforge-java-lsp--gradle-p server)))
      (user-error "%s" traceforge-java-lsp--need-maven))
    (traceforge-java-lsp-import-reload)))

(defun traceforge-java-lsp-import-reload ()
  "呼叫端確認建置設定已儲存後，為目前 Java 分頁重查許可並同步。"
  (let ((server (traceforge-java-lsp--import-server)))
    (unless (and server (eq server (traceforge-service-server traceforge-java-lsp--profile)))
      (user-error "請先載入 Maven 或 Gradle 專案"))
    (traceforge-java-lsp--guard-import (nth 4 (traceforge-service-tools server)))
    (when (equal (traceforge-java-lsp--result server) (traceforge-java-lsp--loading server))
      (user-error "%s" (traceforge-java-lsp--loading server)))
    (traceforge-java-lsp--sync-busy server)
    (when (oref server recheck) (user-error "正在核對 %s 工作區" (traceforge-java-lsp--label server)))
    (traceforge-java-lsp--recheck server)))

(defun traceforge-java-lsp-start ()
  "對目前受信任工作台中的 Java 來源分頁要求連線。"
  (traceforge-service-start traceforge-java-lsp--profile))

(defun traceforge-java-lsp--stop-import (server tools)
  "解除 SERVER 的匯入與重查，按 TOOLS 提示背景工作，回傳待通知的工作。"
  (when (and (traceforge-gradle-option-p (nth 4 tools))
             (or (oref server phase)
                 (memq (oref server maven-sync) traceforge-java-lsp--unconfirmed)))
    (message "Gradle 工作可能仍在進行"))
  (traceforge-java-lsp--clear-timeout server)
  (traceforge-java-lsp--end-sync server nil)
  (when-let* ((job (or (oref server recheck) (oref server maven-job))))
    (traceforge-java-lsp--release job t)
    job))

(defun traceforge-java-lsp-stop ()
  "停止本工作台的 Java 檢查和服務。"
  (let* ((link traceforge-java-lsp--connection)
         (server (and link (traceforge-link-server link)))
         (job (and server (traceforge-java-lsp--stop-import server (traceforge-link-tools link))))
         (buffer (and job (traceforge-java-recheck-buffer job)))
         (reason (and (buffer-live-p buffer) (buffer-local-value 'traceforge-java-lsp--problem buffer))))
    (setq traceforge-java-lsp--connection nil)
    ;; 同步查詢的錯誤回呼可直接跳回查詢端，仍須交付已解除等待的工作。
    (unwind-protect
        (traceforge-service-stop traceforge-java-lsp--profile)
      (when job (traceforge-java-lsp--deliver job (or reason "Java 服務已停止"))))))

(defun traceforge-java-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (if-let* ((server (traceforge-java-lsp--import-server))
            (result (traceforge-java-lsp--result server)))
      (cond ((equal result (traceforge-java-lsp--loading server)) 'starting)
            ((equal result (traceforge-java-lsp--included server)) 'ready)
            (t result))
    (traceforge-service-status traceforge-java-lsp--profile)))

(defun traceforge-java-lsp-server ()
  "取得接管目前 Java 分頁的服務，否則回傳原因字串。"
  (if-let* ((server (traceforge-java-lsp--import-server))
            (result (traceforge-java-lsp--result server))
            ((not (equal result (traceforge-java-lsp--included server)))))
      result
    (traceforge-service-server traceforge-java-lsp--profile)))

(defun traceforge-java-lsp--exit ()
  "退出時先停止服務，再釋放本行程的快取鎖。"
  (traceforge-java-lsp-stop)
  (let ((create-lockfiles t) (lock-file-name-transforms nil))
    (while traceforge-java-lsp--guards
      (let ((guard (pop traceforge-java-lsp--guards)))
        (condition-case err
            (when (eq t (file-locked-p guard)) (unlock-file guard))
          (error (message "Java 快取解鎖失敗。%s" (error-message-string err))))))))

(add-hook 'kill-emacs-hook #'traceforge-java-lsp--exit)

(provide 'traceforge-java-lsp)
;;; traceforge-java-lsp.el ends here
