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

(defun traceforge-java-lsp--cache (root jdk &optional item)
  "依 ROOT 與 JDK 區分快取。省略 ITEM 時使用原來的純 Java 快取。"
  (let* ((base (mapcar #'traceforge-java-lsp--path (list root jdk)))
         (extra (when item
                  (list "maven" (traceforge-java-lsp--path (traceforge-maven-option-repository item))
                        (or (traceforge-maven-option-mirror item) ""))))
         (key (string-join (append base extra) "\n"))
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
   (recheck :initform nil :documentation "重新載入前正在等待的工作區檢查。")
   (repairs :initform (make-hash-table :weakness 'key) :documentation "依緩衝區記錄待補送的檔名與進度。")
   (problems :initform (make-hash-table :test #'equal) :documentation "依模組目錄記錄 POM 問題。")
   (deadline :initform nil :documentation "匯入計時器，已逾時為 expired。")
   (round :initform (make-symbol "import") :documentation "每輪 Maven 來源確認的識別子。"))
  "受工作台管理的 Eclipse JDT LS。")

(defconst traceforge-java-lsp--settings
  '(:import (:gradle (:enabled :json-false :offline (:enabled t) :wrapper (:enabled :json-false))
             :maven (:enabled :json-false :offline (:enabled t)))
    :search (:scope "projectOnly")
    :signatureHelp (:enabled t)
    :project (:referencedLibraries []) :telemetry (:enabled :json-false))
  "只使用純 Java 來源，不匯入建置專案或額外的函式庫。")

(defconst traceforge-java-lsp--global "global.xml" "快取內的 Maven 全域設定。")
(defconst traceforge-java-lsp--user "settings.xml" "快取內的 Maven 使用者設定。")

(defun traceforge-java-lsp--options (tools)
  "依 TOOLS 產生初始化和工作區查詢共用的設定。"
  (if (not (nth 4 tools)) traceforge-java-lsp--settings
    (let* ((cache (traceforge-java-lsp--directory tools))
           (paths (list :globalSettings (expand-file-name traceforge-java-lsp--global cache)
                        :userSettings (expand-file-name traceforge-java-lsp--user cache)))
           (options (copy-tree traceforge-java-lsp--settings)))
      (setf (plist-get (plist-get (plist-get options :import) :maven) :enabled) t)
      (append options
              (list :configuration (list :maven paths :updateBuildConfiguration "disabled")
                    :maven '(:downloadSources :json-false :updateSnapshots :json-false)
                    :autobuild '(:enabled :json-false))))))

(defconst traceforge-java-lsp--pom "pom.xml" "Maven 專案描述檔。")

(defun traceforge-java-lsp--pom-uri (root)
  "取得 ROOT 下唯一要送給服務的根 POM 識別碼。"
  (eglot-path-to-uri (expand-file-name traceforge-java-lsp--pom root)))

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
                                     (vector (traceforge-java-lsp--pom-uri (car tools)))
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
  "只使用核准的 TOOLS 與 Windows 共用設定啟動 JDT LS。"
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
           "-Dosgi.configuration.cascaded=true"
           (concat "-Duser.home=" (expand-file-name "home" cache))
           (concat "-Djava.io.tmpdir=" (expand-file-name "tmp" cache))
           (concat "-Djdk.net.hosts.file=" (expand-file-name traceforge-java-lsp--hosts cache))
           "-Xms128m" "-Xmx1G" "--add-modules=ALL-SYSTEM"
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

(defun traceforge-java-lsp--prepare (root cache)
  "只能在 ROOT 外建立服務專用的 CACHE。啟動前必須持有鎖。"
  (when (string-prefix-p root (file-name-as-directory cache) t)
    (user-error "Java 快取不可位於專案內"))
  (condition-case err
      (progn
        (dolist (dir '("c" "d" "home" "tmp"))
          (make-directory (expand-file-name dir cache) t))
        (traceforge-java-lsp--lock cache))
    (file-error (user-error "無法建立或鎖定 Java 快取。%s" (error-message-string err))))
  (traceforge-java-lsp--write cache traceforge-java-lsp--hosts traceforge-java-lsp--loopback))

(defun traceforge-java-lsp--environment (tools)
  "以 TOOLS 的核准位置和專用資料目錄建立 Java 行程環境。"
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
    (when-let* ((option (nth 4 tools))
                (repo (traceforge-maven-option-repository option))
                ((string-search "${" repo)))
      (user-error "Maven 儲存庫 %s 含變數起始符號，請以 TRACEFORGE_MAVEN_REPOSITORY 指定其他儲存庫" repo))
    (traceforge-java-lsp--prepare root cache)
    (when-let* ((item (nth 4 tools))) (traceforge-java-lsp--offline cache item))
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defvar traceforge-java-lsp--pending nil "仍在工作區檢查中的 Java 文件。")

(defun traceforge-java-lsp--cancel ()
  "移除目前文件的在途檢查。"
  (setq traceforge-java-lsp--pending (delq (current-buffer) traceforge-java-lsp--pending))
  (traceforge-java-workspace-cancel))

(defun traceforge-java-lsp--obsolete-p (tools)
  "核對舊連線的許可與新 TOOLS 的匯入模式，檢查失敗時也核對許可。"
  (when-let* ((server (traceforge-java-lsp--current)))
    (let ((item (nth 4 (traceforge-service-tools server))))
      (or (and item (not (traceforge-java-workspace-maven-allowed-p item)))
          (and tools (not (eq (null item) (null (nth 4 tools)))))))))

(defun traceforge-java-lsp--check (callback)
  "核對服務要使用的許可，再交付給 CALLBACK。"
  (cl-pushnew (current-buffer) traceforge-java-lsp--pending)
  (traceforge-java-workspace-check
   (lambda (tools reason)
     (setq traceforge-java-lsp--pending (delq (current-buffer) traceforge-java-lsp--pending))
     (cond
      ((traceforge-java-lsp--obsolete-p tools)
       (let ((message (format "%s，請重新載入文件" (or reason "Java 匯入設定或 Maven 許可已變更"))))
         (setq traceforge-java-lsp--problem message)
         (traceforge-java-lsp--discard message)))
      ((and (nth 4 tools) (not (traceforge-java-workspace-maven-allowed-p (nth 4 tools))))
       (funcall callback nil "Maven 許可已失效，請重新載入"))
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

(defvar traceforge-java-lsp--import-timeout 60 "初次匯入或重新載入的等待秒數。")
(defvar traceforge-java-lsp--settings-timeout 10 "單檔來源根查詢的等待秒數。")
(defvar traceforge-java-lsp--recheck-timeout 15 "重新核對工作區的等待秒數。")

(defconst traceforge-java-lsp--loading "正在匯入 Maven" "查詢受阻時的匯入提示。")

(defvar-local traceforge-java-lsp--membership nil "目前文件的 Maven 來源核對。")
(cl-defstruct traceforge-java-membership
  "ROUND 與 FILE 指出適用範圍。結果尚未回覆時為 nil。"
  round file folder result pending)

(defun traceforge-java-lsp--active-p (server)
  "只接收目前信任期間與許可下的 SERVER 回報。"
  (when-let* ((item (nth 4 (traceforge-service-tools server))))
    (traceforge-java-workspace-maven-allowed-p item)))

(defun traceforge-java-lsp--member (server)
  "取得 SERVER 本輪對目前檔名的來源核對。"
  (when-let* ((check traceforge-java-lsp--membership)
              ((eq (traceforge-java-membership-round check) (oref server round)))
              ((equal buffer-file-name (traceforge-java-membership-file check))))
    check))

(defconst traceforge-java-lsp--included "已納入 Maven 專案" "來源核對通過。")
(defconst traceforge-java-lsp--outside "目前文件不屬於已匯入的 Maven 專案" "來源不在匯入範圍。")
(defconst traceforge-java-lsp--unknown
  "無法確認 Maven 匯入狀態，請檢查檔案是否屬於根 POM 列入的模組，再重新載入"
  "尚無足夠證據時的恢復方法。")

(defun traceforge-java-lsp--notify ()
  "逐一通知工作台，不讓單一接收者的錯誤中斷其他通知。"
  (run-hook-wrapped
   'traceforge-java-lsp-state-hook
   (lambda (receiver)
     (condition-case err
         (funcall receiver)
       ((error quit) (message "Java 服務狀態通知失敗。%s" (error-message-string err))))
     nil)))

(defun traceforge-java-lsp--classify (raw)
  "依 RAW 的專案性質與來源目錄判定目前檔案的歸屬。"
  (let ((natures (plist-get raw :org.eclipse.jdt.ls.core.natureIds))
        (paths (plist-get raw :org.eclipse.jdt.ls.core.sourcePaths)))
    (cond
     ((not (and (vectorp natures) (seq-every-p #'stringp natures)
                (vectorp paths) (seq-every-p #'stringp paths)))
      traceforge-java-lsp--unknown)
     ((and (seq-contains-p natures "org.eclipse.m2e.core.maven2Nature" #'equal)
           (seq-some (lambda (path)
                       (string-prefix-p (concat (traceforge-java-lsp--path path) "/")
                                        buffer-file-name t))
                     paths))
      traceforge-java-lsp--included)
     (t traceforge-java-lsp--outside))))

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
    ((error quit) (message "Maven 文件補送失敗。%s" (error-message-string err)) nil)))

(defun traceforge-java-lsp--reopen (server entry)
  "為 SERVER 補送 ENTRY 對應的文件，失敗時只允許下一輪重試。"
  (let ((round (oref server round)))
    (setcdr entry 'sending)
    (if (traceforge-java-lsp--resend server)
        (remhash (current-buffer) (oref server repairs))
      (setcdr entry round))))

(defun traceforge-java-lsp--restore (server check)
  "確認 SERVER 已納入 CHECK 的文件且匯入錯誤已清除，才補送最新內容。"
  (when-let* ((entry (traceforge-java-lsp--repair server))
              ((not (memq (cdr entry) (list 'sending (oref server round)))))
              ((equal (traceforge-java-membership-result check) traceforge-java-lsp--included))
              ((not (memq (car (gethash (traceforge-java-membership-folder check)
                                        (oref server problems))) '(failure parent))))
              ((traceforge-java-lsp--valid-p server)))
    (traceforge-java-lsp--reopen server entry)))

(defun traceforge-java-lsp--track (server)
  "在 SERVER 接管期間記下本模組曾匯入失敗的文件。"
  (when-let* (((eglot-managed-p))
              ((eq server eglot--cached-server))
              ((eq server (traceforge-java-lsp--maven)))
              ((not (traceforge-java-lsp--repair server)))
              ((> (hash-table-count (oref server problems)) 0))
              (folder (if-let* ((check (traceforge-java-lsp--member server)))
                          (traceforge-java-membership-folder check)
                        (traceforge-java-lsp--module server)))
              ((memq (car (gethash folder (oref server problems))) '(failure parent))))
    (puthash (current-buffer) (cons buffer-file-name nil) (oref server repairs))))

(defun traceforge-java-lsp--resolve (server check raw)
  "只為仍由 SERVER 接管且正等待 CHECK 的文件採用 RAW。"
  (when (and (traceforge-java-lsp--valid-p server)
             (eq check (traceforge-java-lsp--member server))
             (not (traceforge-java-membership-result check)))
    (if (traceforge-java-membership-pending check)
        (traceforge-java-lsp--request server)
      (setf (traceforge-java-membership-result check) (traceforge-java-lsp--classify raw))
      (traceforge-java-lsp--restore server check)
      (traceforge-java-lsp--notify))))

(defun traceforge-java-lsp--module (server)
  "從已核准的檔名往上尋找最近的 POM，止於 SERVER 的工作區根。"
  (let ((root (car (traceforge-service-tools server)))
        (folder (file-name-directory buffer-file-name)))
    (while (and (> (length folder) (length root))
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
              (server (traceforge-java-lsp--maven))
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

(defun traceforge-java-lsp--wait (server)
  "為 SERVER 此輪匯入設定等待上限，逾時後仍接受有效通知。"
  (traceforge-java-lsp--clear-timeout server)
  (oset server deadline
        (run-at-time traceforge-java-lsp--import-timeout nil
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

(cl-defmethod eglot-handle-notification
  ((server traceforge-java-server) (_method (eql language/status)) &key type &allow-other-keys)
  "只依 SERVER 的 TYPE 觸發核對，不採信狀態訊息作為已納入的證據。"
  (when (and (traceforge-java-lsp--active-p server)
             (or (and (equal type "ServiceReady") (eq (oref server phase) 'initial))
                 (and (equal type "ProjectStatus") (not (eq (oref server phase) 'initial)))))
    (traceforge-java-lsp--resume server)))

(defun traceforge-java-lsp--pom-folder (server uri)
  "只接受 SERVER 專案內的本機 POM URI。僅解碼字串，不開啟回報路徑。"
  (when-let* (((stringp uri))
              ((string-prefix-p "file:///" uri t))
              (root (car (traceforge-service-tools server)))
              (bytes (url-unhex-string (encode-coding-string (substring uri 8) 'utf-8-unix)))
              (name (decode-coding-string bytes 'utf-8-unix))
              ((string-prefix-p root name t))
              ((string-suffix-p (concat "/" traceforge-java-lsp--pom) name t))
              (relative (substring name (length root)))
              ((not (string-match-p (rx (or (any "\\:" control) "//" (seq (any ". ") "/"))) relative)))
              ((not (string-prefix-p "/" relative))))
    (downcase (file-name-directory name))))

(defun traceforge-java-lsp--diagnosis (entry)
  "把錯誤 ENTRY 轉為可顯示的問題，僅辨認已知的建置失敗。"
  (when-let* (((equal (plist-get entry :severity) 1))
              (raw (plist-get entry :message))
              ((stringp raw))
              (full (string-trim (replace-regexp-in-string "[[:cntrl:]]+" " " raw)))
              ((not (string-empty-p full)))
              (text (substring-no-properties full 0 (min 480 (length full)))))
    (cond
     ((or (string-prefix-p "CoreException: Could not calculate build plan:" full)
          (and (string-prefix-p "Plugin " full)
               (string-search " or one of its dependencies could not be resolved:" full)))
      (cons 'failure text))
     ((and (string-prefix-p "Project build error: Non-resolvable parent POM" full)
           (string-search "in offline mode" full))
      (cons 'parent text))
     ((string-search "Missing artifact " full) (cons 'missing text))
     (t (cons 'other text)))))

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

(defun traceforge-java-lsp--diagnostics (server folder diagnostics)
  "更新 SERVER 在 FOLDER 的 POM 錯誤。DIAGNOSTICS 沒有錯誤時清除。"
  (when (vectorp diagnostics)
    (let* ((issues (delq nil (mapcar #'traceforge-java-lsp--diagnosis diagnostics)))
           (top (or (assq 'failure issues) (assq 'parent issues) (assq 'missing issues) (car issues)))
           (problems (oref server problems)))
      (if top (puthash folder top problems) (remhash folder problems))
      (traceforge-java-lsp--reconcile server top)
      (if (eq (oref server phase) 'reload)
          (traceforge-java-lsp--resume server)
        (traceforge-java-lsp--notify)))))

(cl-defmethod eglot-handle-notification :around
  ((server traceforge-java-server) (_method (eql textDocument/publishDiagnostics))
   &key uri diagnostics &allow-other-keys)
  "在篩除未開啟文件前接收 SERVER 傳入的專案 POM 診斷。"
  (if-let* (((traceforge-java-lsp--active-p server))
            (folder (traceforge-java-lsp--pom-folder server uri)))
      (traceforge-java-lsp--diagnostics server folder diagnostics)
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

(defun traceforge-java-lsp--maven ()
  "取得目前文件在本次信任期間使用的 Maven 服務。"
  (when-let* ((link (traceforge-service-owner traceforge-java-lsp--profile))
              (server (traceforge-link-server link))
              ((nth 4 (traceforge-service-tools server)))
              ((equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files link))))))
    server))

(defun traceforge-java-lsp--problem-text (issue)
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
  "在 SERVER 的來源核對結果 REASON 前附上目前的 POM 問題。"
  (if-let* ((notice (traceforge-java-lsp--notice server)))
      (concat notice "。" reason)
    reason))

(defun traceforge-java-lsp--result (server)
  "回報 SERVER 目前文件的查詢資格，只有自己所屬模組的建置失敗可阻擋。"
  (let* ((check (traceforge-java-lsp--member server))
         (issue (and check (gethash (traceforge-java-membership-folder check) (oref server problems))))
         (repair (cdr (traceforge-java-lsp--repair server)))
         (result (and check (traceforge-java-membership-result check))))
    (cond
     ((not (traceforge-java-lsp--active-p server)) "Maven 許可已失效，請重新載入")
     ((eq (oref server deadline) 'expired) (traceforge-java-lsp--blocked server traceforge-java-lsp--unknown))
     ((oref server phase) traceforge-java-lsp--loading)
     ((eq (car issue) 'failure) (traceforge-java-lsp--problem-text issue))
     ((eq repair (oref server round)) (traceforge-java-lsp--blocked server traceforge-java-lsp--unknown))
     ((or (eq repair 'sending) (not result)) traceforge-java-lsp--loading)
     ((equal result traceforge-java-lsp--included) result)
     (t (traceforge-java-lsp--blocked server result)))))

(defun traceforge-java-lsp--ancestor (folder problems)
  "從 PROBLEMS 找出 FOLDER 最接近的上層問題。"
  (cl-loop with nearest
           for path being the hash-keys of problems
           when (and (> (length path) (length nearest)) (string-prefix-p path folder))
           do (setq nearest path)
           finally return (when nearest (concat "上層 POM 錯誤。" (cdr (gethash nearest problems))))))

(defun traceforge-java-lsp--notice (server)
  "顯示 SERVER 目前文件所屬模組或其上層 POM 的問題。"
  (when-let* ((problems (oref server problems))
              ((> (hash-table-count problems) 0))
              (folder (if-let* ((check (traceforge-java-lsp--member server)))
                          (traceforge-java-membership-folder check)
                        (downcase (car (traceforge-service-tools server))))))
    (if-let* ((issue (gethash folder problems)))
        (traceforge-java-lsp--problem-text issue)
      (traceforge-java-lsp--ancestor folder problems))))

(defun traceforge-java-lsp-maven-status ()
  "回傳目前文件的 Maven 匯入說明，沒有 Maven 連線時回傳 nil。"
  (when-let* ((server (traceforge-java-lsp--maven)))
    (let ((result (traceforge-java-lsp--result server)))
      (if (equal result traceforge-java-lsp--included)
          (or (traceforge-java-lsp--notice server) result)
        result))))

(defun traceforge-java-lsp-maven-stop ()
  "停用 Maven 操作時停止 Maven 連線。"
  (when (nth 4 (traceforge-service-tools (traceforge-java-lsp--current)))
    (traceforge-java-lsp--discard "Maven 已停用，請重新載入文件")))

(defun traceforge-java-lsp--update (server tools)
  "依重查的 TOOLS 要求 SERVER 更新根 POM。"
  (let ((uri (traceforge-java-lsp--pom-uri (car tools))))
    (oset server round (make-symbol "reload"))
    (oset server phase 'reload)
    (traceforge-java-lsp--wait server)
    (condition-case err
        (jsonrpc-notify server :java/projectConfigurationsUpdate
                        (list :identifiers (vector (list :uri uri))))
      (error
       (traceforge-java-lsp--clear-timeout server)
       (oset server deadline 'expired)
       (message "Maven 更新要求失敗。%s" (error-message-string err))))
    (traceforge-java-lsp--notify)))

(cl-defstruct traceforge-java-recheck
  "SERVER 重新載入前由 BUFFER 發起的檢查。TIMER 是獨立的等待時限。"
  server buffer timer)

(defvar-local traceforge-java-lsp--checking nil "目前文件發起的重新載入檢查。")

(defun traceforge-java-lsp--release (job cancel)
  "解除 JOB 的時限及掛鉤。CANCEL 非 nil 時另撤回路徑檢查。"
  (let ((server (traceforge-java-recheck-server job))
        (buffer (traceforge-java-recheck-buffer job)))
    (oset server recheck nil)
    (cancel-timer (traceforge-java-recheck-timer job))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (remove-hook 'kill-buffer-hook #'traceforge-java-lsp--abandon t)
        (remove-hook 'change-major-mode-hook #'traceforge-java-lsp--abandon t)
        (setq traceforge-java-lsp--checking nil)
        (when cancel (traceforge-java-lsp--cancel))))))

(defun traceforge-java-lsp--abandon ()
  "發起文件消失或改變模式時允許其他分頁重新載入。"
  (when traceforge-java-lsp--checking
    (traceforge-java-lsp--release traceforge-java-lsp--checking t)))

(defun traceforge-java-lsp--expire (job)
  "工作區檢查未回呼時，讓 JOB 失效。"
  (let ((server (traceforge-java-recheck-server job)))
    (when (eq job (oref server recheck))
      (traceforge-java-lsp--release job t)
      (when (traceforge-java-lsp--active-p server)
        (message "Maven 工作區重查逾時，請重新載入")))))

(defun traceforge-java-lsp--checked (job tools reason)
  "依 JOB 的 TOOLS 與 REASON 決定是否送出更新。"
  (let ((server (traceforge-java-recheck-server job)))
    (when (eq job (oref server recheck))
      (traceforge-java-lsp--release job nil)
      (cond (reason (message "Maven 無法重新載入。%s" reason))
            ((and (eq server (traceforge-service-server traceforge-java-lsp--profile))
                  (traceforge-java-lsp--active-p server))
             (traceforge-java-lsp--update server tools))))))

(defun traceforge-java-lsp--recheck (server)
  "為 SERVER 檢查匯入選項。文件關閉、換模式、停止與逾時皆解除等待。"
  (let ((job (make-traceforge-java-recheck :server server :buffer (current-buffer))))
    (oset server recheck job)
    (setq traceforge-java-lsp--checking job)
    (add-hook 'kill-buffer-hook #'traceforge-java-lsp--abandon nil t)
    (add-hook 'change-major-mode-hook #'traceforge-java-lsp--abandon nil t)
    (setf (traceforge-java-recheck-timer job)
          (run-at-time traceforge-java-lsp--recheck-timeout nil #'traceforge-java-lsp--expire job))
    (traceforge-java-lsp--check
     (lambda (tools reason) (traceforge-java-lsp--checked job tools reason)))))

(defun traceforge-java-lsp-maven-reload ()
  "核對目前 Java 分頁所屬工作區，要求重新載入 Maven。"
  (let ((server (traceforge-java-lsp--maven)))
    (unless (and server (eq server (traceforge-service-server traceforge-java-lsp--profile)))
      (user-error "請先載入 Maven 專案"))
    (when (equal (traceforge-java-lsp--result server) traceforge-java-lsp--loading)
      (user-error "%s" traceforge-java-lsp--loading))
    (when (oref server recheck) (user-error "正在核對 Maven 工作區"))
    (traceforge-java-lsp--recheck server)))

(defun traceforge-java-lsp-start ()
  "對目前受信任工作台中的 Java 來源分頁要求連線。"
  (traceforge-service-start traceforge-java-lsp--profile))

(defun traceforge-java-lsp-stop ()
  "停止本工作台的 Java 檢查和服務。"
  (when-let* ((link traceforge-java-lsp--connection)
              (server (traceforge-link-server link)))
    (traceforge-java-lsp--clear-timeout server)
    (when-let* ((job (oref server recheck))) (traceforge-java-lsp--release job t)))
  (setq traceforge-java-lsp--connection nil)
  (traceforge-service-stop traceforge-java-lsp--profile))

(defun traceforge-java-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (if-let* ((server (traceforge-java-lsp--maven))
            (result (traceforge-java-lsp--result server)))
      (cond ((equal result traceforge-java-lsp--loading) 'starting)
            ((equal result traceforge-java-lsp--included) 'ready)
            (t result))
    (traceforge-service-status traceforge-java-lsp--profile)))

(defun traceforge-java-lsp-server ()
  "取得接管目前 Java 分頁的服務，否則回傳原因字串。"
  (if-let* ((server (traceforge-java-lsp--maven))
            (result (traceforge-java-lsp--result server))
            ((not (equal result traceforge-java-lsp--included))))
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
