;;; traceforge-java-lsp.el --- Java 語言服務 -*- lexical-binding: t; -*-
(require 'eglot)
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

(defun traceforge-java-lsp--cache (root jdk)
  "以工作區 ROOT 與 JDK 位置區分服務快取。"
  (let* ((key (mapconcat #'traceforge-java-lsp--path (list root jdk) "\n"))
         (hash (secure-hash 'sha256 (encode-coding-string key 'utf-8-unix))))
    (expand-file-name (concat traceforge-java-lsp--prefix (substring hash 0 24))
                      user-emacs-directory)))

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
  (let* ((cache (traceforge-java-lsp--cache (car tools) (traceforge-java-lsp--jdk tools)))
         (file (expand-file-name traceforge-java-lsp--record cache))
         (pid (process-id child))
         (stamp (traceforge-java-lsp--stamp pid)))
    (unless stamp (user-error "無法取得 Java 行程 %s 的建立時間" pid))
    (traceforge-java-lsp--publish file (format "%d %d\n" pid stamp))))

(defclass traceforge-java-server (traceforge-eglot-server) ()
  "受工作台管理的 Eclipse JDT LS。")

(defconst traceforge-java-lsp--settings
  '(:import (:gradle (:enabled :json-false :offline (:enabled t) :wrapper (:enabled :json-false))
             :maven (:enabled :json-false :offline (:enabled t)))
    :search (:scope "projectOnly")
    :signatureHelp (:enabled t)
    :project (:referencedLibraries []) :telemetry (:enabled :json-false))
  "只使用純 Java 來源，不匯入建置專案或額外的函式庫。")

(cl-defmethod eglot-initialization-options ((server traceforge-java-server))
  "只以 SERVER 已核准的目前文件觸發 Java 來源根推斷。"
  (let ((owner (traceforge-service-owner)) (tools (traceforge-service-tools server)))
    (unless (and owner (eq server (traceforge-link-server owner))
                 tools
                 (equal buffer-file-name (cdr (assq (current-buffer) (traceforge-link-files owner)))))
      (user-error "請重新檢查啟動 Java 服務的文件"))
    (traceforge-java-lsp--save tools (traceforge-link-process owner))
    (list :settings (list :java traceforge-java-lsp--settings)
          :extendedClientCapabilities '(:classFileContentsSupport t)
          :projectConfigurations [] :triggerFiles (vector (eglot-path-to-uri buffer-file-name)))))

(cl-defmethod eglot-handle-request
  ((server traceforge-java-server) (_method (eql workspace/configuration)) &key items)
  "只為目前有效的 SERVER 回覆 ITEMS 中的 Java 設定。"
  (let ((tools (traceforge-service-tools server)))
    (vconcat (mapcar (lambda (item)
                       (when (and tools (equal (plist-get item :section) "java"))
                         traceforge-java-lsp--settings))
                     items))))

(defun traceforge-java-lsp--command (tools)
  "只使用核准的 TOOLS 與 Windows 共用設定啟動 JDT LS。"
  (let* ((cache (traceforge-java-lsp--cache (car tools) (traceforge-java-lsp--jdk tools)))
         (shared (directory-file-name (file-name-directory (nth 3 tools)))))
    (list (nth 1 tools)
          "-Declipse.application=org.eclipse.jdt.ls.core.id1"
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
          "-data" (expand-file-name "d" cache))))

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
  (let ((file (expand-file-name traceforge-java-lsp--hosts cache)))
    (condition-case err
        (traceforge-java-lsp--publish file traceforge-java-lsp--loopback)
      (file-error (user-error "無法寫入 %s。%s" file (error-message-string err))))))

(defun traceforge-java-lsp--environment (tools)
  "以 TOOLS 的核准位置和專用資料目錄建立 Java 行程環境。"
  (let* ((root (car tools)) (jdk (traceforge-java-lsp--jdk tools))
         (cache (traceforge-java-lsp--cache root jdk))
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
    (traceforge-java-lsp--prepare root cache)
    (mapcar (lambda (row) (encode-coding-string row coding)) rows)))

(defconst traceforge-java-lsp--profile
  (make-traceforge-profile
   :label "Java" :mode 'java-mode
   :accepts (lambda (file) (string-suffix-p ".java" file t))
   :language "java" :tool "JDT LS" :class 'traceforge-java-server
   :check #'traceforge-java-workspace-check :cancel #'traceforge-java-workspace-cancel
   :command #'traceforge-java-lsp--command
   :environment #'traceforge-java-lsp--environment
   :timeout 'traceforge-java-lsp--timeout :problem 'traceforge-java-lsp--problem
   :hook 'traceforge-java-lsp-state-hook)
  "工作台 Java 分頁的語言服務規格。")

(defun traceforge-java-lsp-start ()
  "對目前受信任工作台中的 Java 來源分頁要求連線。"
  (traceforge-service-start traceforge-java-lsp--profile))

(defun traceforge-java-lsp-stop ()
  "停止本工作台的 Java 檢查和服務。"
  (traceforge-service-stop traceforge-java-lsp--profile))

(defun traceforge-java-lsp-status ()
  "回傳目前文件的 starting、ready、錯誤說明或 nil。"
  (traceforge-service-status traceforge-java-lsp--profile))

(defun traceforge-java-lsp-server ()
  "取得接管目前 Java 分頁的服務，否則回傳原因字串。"
  (traceforge-service-server traceforge-java-lsp--profile))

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
