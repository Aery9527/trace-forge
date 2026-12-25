;;; traceforge-run-gradle.el --- Gradle 建置及主類別執行設定 -*- lexical-binding: t; -*-

(require 'traceforge-java-workspace)
(require 'traceforge-run-java)

(defconst traceforge-run-gradle--script
  (expand-file-name "traceforge-run.gradle" (file-name-directory load-file-name))
  "隨模組提供的初始化腳本。")
(defconst traceforge-run-gradle--launcher "lib/gradle-launcher-8.5.jar" "核准版本的啟動程式。")
(defconst traceforge-run-gradle--input "source.txt" "本次 Java 來源根。")
(defconst traceforge-run-gradle--output "main.args" "本次啟動類別路徑。")
(defvar traceforge-run-gradle--idle 600000 "Gradle 背景行程閒置時限，單位為毫秒。")

(defun traceforge-run-gradle--path (path)
  "核對 PATH 可以作為 Windows 上的 Java 工具或類別路徑。"
  (when (string-search ";" path) (user-error "Gradle 路徑不可含分號 %s" path))
  (traceforge-run-java-check-encoding path "Gradle 路徑"))

(defun traceforge-run-gradle--validate (context check)
  "確認 CONTEXT 仍指向核准的工具與工作區，並且已提供 CHECK。"
  (unless (functionp check) (user-error "請指定啟動檢查函式"))
  (let* ((item (plist-get context :option))
         (root (plist-get context :root))
         (java (plist-get context :java))
         (cache (plist-get context :cache)))
    (unless (and (traceforge-gradle-option-p item)
                 (equal root (traceforge-gradle-option-root item))
                 (equal java (traceforge-gradle-option-java item)))
      (user-error "Gradle 工作區或 Java 與許可不符"))
    (when (string-prefix-p (file-name-as-directory root) (file-name-as-directory cache) t)
      (user-error "Gradle 快取不可位於工作區內"))
    (let* ((home (traceforge-gradle-option-home item))
           (jar (expand-file-name traceforge-run-gradle--launcher home))
           (settings (expand-file-name (traceforge-gradle-option-settings item) root)))
      (dolist (path (list root java cache home traceforge-run-gradle--script))
        (traceforge-run-gradle--path path))
      (dolist (path (list settings java jar traceforge-run-gradle--script))
        (unless (file-regular-p path) (user-error "找不到 Gradle 執行所需檔案 %s" path))))))

(defun traceforge-run-gradle--write (dir name text)
  "把 TEXT 以 UTF-8 寫入 DIR 下的 NAME。"
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region text nil (expand-file-name name dir) nil 'silent)))

(defun traceforge-run-gradle--clean (dir)
  "只清理 DIR 的兩個固定檔案和空目錄。保留遭占用的項目。"
  (dolist (name (list traceforge-run-gradle--input traceforge-run-gradle--output))
    (ignore-error file-error (delete-file (expand-file-name name dir))))
  (ignore-error file-error (delete-directory dir)))

(defun traceforge-run-gradle--check (output check)
  "只有 OUTPUT 為非空一般檔時才呼叫 CHECK。"
  (if (and (file-regular-p output) (> (or (file-attribute-size (file-attributes output)) 0) 0))
      (funcall check)
    (format "Gradle 未產生有效的引數檔 %s" output)))

(defconst traceforge-run-gradle--hosts "offline.hosts" "建置用的本機名稱解析檔。")

(defun traceforge-run-gradle--prepare (base)
  "重設 BASE 下的 Gradle 設定，回傳使用者目錄。"
  (let ((user (expand-file-name "user" base)))
    (dolist (dir (list user (expand-file-name "home" base) (expand-file-name "tmp" base)))
      (make-directory dir t))
    (traceforge-run-gradle--write base traceforge-run-gradle--hosts "127.0.0.1 localhost\n::1 localhost\n")
    (traceforge-run-gradle--write
     user "gradle.properties"
     (concat (format "org.gradle.daemon.idletimeout=%d\n" traceforge-run-gradle--idle)
             "org.gradle.java.installations.auto-download=false\n"
             "org.gradle.java.installations.auto-detect=false\n"
             "org.gradle.configuration-cache=false\n"
             "org.gradle.configureondemand=false\n"
             "org.gradle.workers.max=2\n"
             "org.gradle.jvmargs=-Xmx1G\n"))
    user))

(defun traceforge-run-gradle--environment (base jdk item)
  "在 BASE 下隔離建置環境，只用 JDK 和 ITEM 核准的位置。"
  (let* ((home (expand-file-name "home" base))
         (tmp (expand-file-name "tmp" base))
         (hosts (expand-file-name traceforge-run-gradle--hosts base))
         (deps (traceforge-gradle-option-cache item))
         (system (getenv-internal "SystemRoot" initial-environment)))
    (unless system (user-error "找不到 SystemRoot"))
    (when deps (traceforge-run-java-check-encoding deps "Gradle 相依快取"))
    (append
     (list (concat "PATH=" jdk "/bin;" (expand-file-name "System32" system))
           "PATHEXT=.EXE" "NoDefaultCurrentDirectoryInExePath=1"
           (concat "USERPROFILE=" home) (concat "HOME=" home)
           (concat "APPDATA=" home) (concat "LOCALAPPDATA=" home)
           (concat "TEMP=" tmp) (concat "TMP=" tmp)
           (concat "JAVA_HOME=" jdk)
           (concat "GRADLE_HOME=" (traceforge-gradle-option-home item))
           (concat "GRADLE_USER_HOME=" (traceforge-run-gradle--prepare base))
           (format "JAVA_TOOL_OPTIONS=\"-Duser.home=%s\" \"-Djava.io.tmpdir=%s\" \"-Djdk.net.hosts.file=%s\""
                   home tmp hosts))
     (when deps (list (concat "GRADLE_RO_DEP_CACHE=" deps))))))

(defun traceforge-run-gradle--exclude (env)
  "排除初始環境中未由 ENV 取代且非系統路徑的具名變數。"
  (let ((keep '("SystemRoot" "WINDIR")) excluded)
    (dolist (field env)
      (push (substring field 0 (string-search "=" field)) keep))
    (dolist (field initial-environment)
      (let ((name (substring field 0 (string-search "=" field))))
        (unless (or (string-empty-p name) (assoc-string name keep t))
          (push name excluded))))
    excluded))

(defun traceforge-run-gradle--build (context base)
  "依 CONTEXT 組合建置命令，請求目錄在 BASE 中建立後才附加。"
  (let* ((item (plist-get context :option))
         (java (plist-get context :java))
         (jdk (expand-file-name ".." (file-name-directory java)))
         (jar (expand-file-name traceforge-run-gradle--launcher (traceforge-gradle-option-home item)))
         (env (traceforge-run-gradle--environment base jdk item)))
    (list :program java :directory (plist-get context :root)
          :environment env :unset-environment (traceforge-run-gradle--exclude env)
          :arguments (list "-Dstdout.encoding=UTF-8" "-Dstderr.encoding=UTF-8"
                           (concat "-Dorg.gradle.java.home=" jdk)
                           "-cp" jar "org.gradle.launcher.GradleMain"
                           "--offline" "--no-watch-fs" "--console=plain" "--no-scan"
                           "--init-script" traceforge-run-gradle--script))))

(defun traceforge-run-gradle--request (main context check)
  "在 CONTEXT 指定的快取為 MAIN 建立請求，從主控台交接時呼叫 CHECK。"
  (let* ((base (expand-file-name "gr" (plist-get context :cache)))
         (build (traceforge-run-gradle--build context base))
         (dir (make-temp-file (expand-file-name "run-" base) t))
         (output (expand-file-name traceforge-run-gradle--output dir))
         (class (plist-get main :class))
         ready)
    (unwind-protect
        (progn
          (traceforge-run-gradle--write
           dir traceforge-run-gradle--input (concat (directory-file-name (plist-get main :source)) "\n"))
          (plist-put build :arguments
                     (append (plist-get build :arguments)
                             (list (concat "-PtraceForgeRequest=" dir) ":traceForgePrepareMain")))
          (setq ready
                (list :name (plist-get main :name) :directory (plist-get build :directory)
                      :program (plist-get build :program) :before build
                      :arguments (traceforge-run-java-command (concat "@" output) class)
                      :check-main (lambda () (traceforge-run-gradle--check output check))
                      :cleanup (lambda () (traceforge-run-gradle--clean dir)))))
      (unless ready (traceforge-run-gradle--clean dir)))))

(defun traceforge-run-gradle-configuration (context file check)
  "為 CONTEXT 中的 FILE 準備 Gradle 建置與執行，交接前呼叫 CHECK。
呼叫端須確認信任與執行許可，執行前取得令牌。不再使用設定時呼叫 :cleanup。"
  (condition-case err
      (progn
        (traceforge-run-gradle--validate context check)
        (let ((main (traceforge-run-java-main (plist-get context :root) file)))
          (traceforge-run-gradle--request main context check)))
    (file-error (user-error "無法建立 Gradle 執行設定，%s" (error-message-string err)))))

(provide 'traceforge-run-gradle)
;;; traceforge-run-gradle.el ends here
