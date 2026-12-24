;;; code-mereology-leaf: lisp/sd-leaf-java-workspace.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-java-workspace)

(defconst tf-jw-script (expand-file-name "../scripts/check-java-workspace.ps1"
                                         (file-name-directory load-file-name))
  "實際的 Windows 查詢命令。")
(defconst tf-jw-shell "TRACEFORGE_SHELL" "測試用 PowerShell。")
(defconst tf-jw-key "TRACEFORGE_JAVA_HOME" "工作台指定的 JDK。")
(defconst tf-jw-system "JAVA_HOME" "系統指定的 JDK。")
(defconst tf-jw-version "1.61.0" "JDT LS 版本。")
(defconst tf-jw-service (concat "TraceForge/tools/jdtls-" tf-jw-version "/") "安裝器的服務目錄。")
(defconst tf-jw-jar
  (concat tf-jw-service "plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar")
  "Equinox 啟動檔。")
(defconst tf-jw-config (concat tf-jw-service "config_win/config.ini") "共用設定。")
(defconst tf-jw-exe "bin/java.exe" "JDK 執行檔。")
(defconst tf-jw-compiler "bin/javac.exe" "編譯器。")
(defconst tf-jw-modules "lib/modules" "模組檔。")
(defconst tf-jw-release "release" "版本檔。")
(defconst tf-jw-current "21.0.13.1" "預設測試版本。")
(defconst tf-jw-new "25" "只在明確設定時可用的較新版本。")
(defconst tf-jw-missing "找不到" "明確指定的工具不完整。")
(defconst tf-jw-path "路徑" "工具路徑格式不符。")
(defconst tf-jw-project-hint "專案" "不可採用專案中的工具。")
(defconst tf-jw-install "scripts/install-jdtls.ps1" "服務不完整時的提示。")
(defconst tf-jw-version-hint "版本" "無法判讀版本時的提示。")
(defconst tf-jw-link-hint "連結" "拒絕接合點的提示。")
(defconst tf-jw-gradle "build.gradle" "Gradle 專案標記。")
(defconst tf-jw-pom "pom.xml" "Maven 專案標記。")
(defconst tf-jw-limit 14 "上限秒數。")
(defvar tf-jw-children nil "查詢行程。")
(defvar tf-jw-events nil "已收到的回報。")

(defun tf-jw-touch (folder name)
  "在 FOLDER 建立測試用 NAME，回傳檔名。"
  (let ((file (expand-file-name name folder)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert "fixture\n"))
    file))

(defun tf-jw-jdk (folder version)
  "建立假工具於 FOLDER，只寫入版本 VERSION。"
  (dolist (name (list tf-jw-exe tf-jw-compiler tf-jw-modules))
    (tf-jw-touch folder name))
  (with-temp-file (expand-file-name tf-jw-release folder)
    (insert "IMPLEMENTOR=\"測試\"\nJAVA_VERSION=\"" version "\"\n"))
  (directory-file-name folder))

(defmacro tf-jw (&rest body)
  "以實際工作台及本機路徑檢查執行 BODY，不執行測試工具。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-jw-" t)))
          (root (expand-file-name "工作台 [A]'s/" base))
          (src (expand-file-name "src/" root))
          (leaf (expand-file-name "lib/" src))
          (user-emacs-directory (expand-file-name "data/" base))
          (traceforge-java-workspace-script tf-jw-script)
          (process-environment (copy-sequence process-environment))
          (jdks (expand-file-name ".jdks/" base))
          (jdk (expand-file-name "ms-21/" jdks))
          (server (tf-jw-touch base tf-jw-jar))
          (config (tf-jw-touch base tf-jw-config))
          (traceforge-trust-changed-hook nil) (tf-jw-children nil) (tf-jw-events nil)
          (create-lockfiles nil) (make-backup-files nil) file)
     (unwind-protect
         (progn
           (setenv tf-jw-key nil)
           (setenv tf-jw-system nil)
           (setenv "USERPROFILE" (directory-file-name base))
           (tf-jw-jdk jdk tf-jw-current)
           (setenv "LOCALAPPDATA" (directory-file-name base))
           (make-directory user-emacs-directory t)
           (setq file (find-file-noselect (tf-jw-touch leaf "檔 案.java")))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root file)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (should (eq major-mode 'java-mode))
           ,@body)
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (when (and file (buffer-live-p file)) (kill-buffer file))
       (delete-directory base t))))

(defun tf-jw-start ()
  "記錄啟動的查詢行程及完成通知。"
  (let ((start (symbol-function 'make-process)))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest args)
                 (let ((child (apply start args)))
                   (push child tf-jw-children)
                   child))))
      (traceforge-java-workspace-check
       (lambda (folder reason) (push (list folder reason) tf-jw-events))))))

(defun tf-jw-wait ()
  "等待已送出的檢查結束，不要求一定有通知。"
  (let ((end (+ (float-time) tf-jw-limit)))
    (while (and (seq-some #'process-live-p tf-jw-children) (< (float-time) end))
      (accept-process-output nil 0.05))
    (accept-process-output nil 0.05)
    (should-not (seq-some #'process-live-p tf-jw-children))))

(defun tf-jw-result ()
  "執行一次檢查，取得唯一的一筆通知。"
  (tf-jw-start)
  (tf-jw-wait)
  (should (= 1 (length tf-jw-events)))
  (car tf-jw-events))

(defun tf-jw-denied (&rest hints)
  "確認查詢沒有提供目錄，且說明包含 HINTS。"
  (pcase-let ((`(,folder ,reason) (tf-jw-result)))
    (should-not folder)
    (should (stringp reason))
    (dolist (hint hints) (should (string-search hint reason)))))

(defun tf-jw-junction (folder name)
  "在暫存 FOLDER 建立 NAME 接合點，指向同目錄內的 target。"
  (let ((default-directory folder))
    (make-directory (expand-file-name "target" folder))
    (setenv "TF_JW_LINK" name)
    (should (equal 0 (call-process (getenv tf-jw-shell) nil nil nil
                                   "-NoProfile" "-NonInteractive" "-Command"
                                   (concat "$t=[IO.DirectoryInfo]::new('target');"
                                           "New-Item -Path $env:TF_JW_LINK -ItemType Junction "
                                           "-Target $t.FullName -ErrorAction Stop"))))
    (expand-file-name name folder)))

(defmacro tf-jw-success (folder)
  "比對預期的工作區、FOLDER 內的 JDK、啟動檔和設定檔。"
  `(should (equal (tf-jw-result)
                  (list (list root (expand-file-name tf-jw-exe ,folder) server config) nil))))

(ert-deftest tf-jw-default ()
  "使用工作台根，略過兄弟目錄及根以外的建置標記。"
  (tf-jw
    (tf-jw-touch base tf-jw-pom)
    (tf-jw-touch (expand-file-name "other" root) tf-jw-gradle)
    (tf-jw-success jdk)))

(ert-deftest tf-jw-case ()
  "副檔名不區分大小寫。"
  (tf-jw
    (let ((buffer-file-name (tf-jw-touch root "Main.JAVA")))
      (tf-jw-success jdk))))

(defconst tf-jw-unsupported "尚未支援匯入" "未開放專案匯入時的說明。")
(defconst tf-jw-eclipse ".project" "Eclipse 專案標記。")

(ert-deftest tf-jw-marker-pom-xml ()
  "工作台根有 pom.xml 時回報檔名。"
  (tf-jw
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-denied tf-jw-unsupported tf-jw-pom)))

(ert-deftest tf-jw-marker-build-gradle ()
  "工作台根有 build.gradle 時回報檔名。"
  (tf-jw
    (tf-jw-touch root tf-jw-gradle)
    (tf-jw-denied tf-jw-unsupported tf-jw-gradle)))

(ert-deftest tf-jw-marker-build-gradle-kts ()
  "工作台根有 build.gradle.kts 時回報檔名。"
  (tf-jw
    (let ((marker "build.gradle.kts"))
      (tf-jw-touch root marker)
      (tf-jw-denied tf-jw-unsupported marker))))

(ert-deftest tf-jw-marker-settings-gradle ()
  "工作台根有 settings.gradle 時回報檔名。"
  (tf-jw
    (let ((marker "settings.gradle"))
      (tf-jw-touch root marker)
      (tf-jw-denied tf-jw-unsupported marker))))

(ert-deftest tf-jw-marker-settings-gradle-kts ()
  "工作台根有 settings.gradle.kts 時回報檔名。"
  (tf-jw
    (let ((marker "settings.gradle.kts"))
      (tf-jw-touch root marker)
      (tf-jw-denied tf-jw-unsupported marker))))

(ert-deftest tf-jw-marker-project ()
  "工作台根有 .project 時回報檔名。"
  (tf-jw
    (tf-jw-touch root tf-jw-eclipse)
    (tf-jw-denied tf-jw-unsupported tf-jw-eclipse)))

(ert-deftest tf-jw-marker-classpath ()
  "工作台根有 .classpath 時回報檔名。"
  (tf-jw
    (let ((marker ".classpath"))
      (tf-jw-touch root marker)
      (tf-jw-denied tf-jw-unsupported marker))))

(ert-deftest tf-jw-marker-factorypath ()
  "工作台根有 .factorypath 時回報檔名。"
  (tf-jw
    (let ((marker ".factorypath"))
      (tf-jw-touch root marker)
      (tf-jw-denied tf-jw-unsupported marker))))

(ert-deftest tf-jw-nearest ()
  "先檢查較近的目錄，同層依既定順序檢查，同名目錄也會擋下。"
  (tf-jw
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch src tf-jw-eclipse)
    (make-directory (expand-file-name tf-jw-gradle src))
    (tf-jw-denied tf-jw-unsupported tf-jw-gradle)))

(ert-deftest tf-jw-marker-link ()
  "檔案同層的建置標記即使是接合點也只回報名稱。"
  (tf-jw
    (let ((link (tf-jw-junction leaf tf-jw-pom)))
      (unwind-protect
          (tf-jw-denied tf-jw-unsupported tf-jw-pom)
        (delete-directory link)))))

(ert-deftest tf-jw-override ()
  "優先指定的 JDK，接受反斜線、大寫和尾端分隔符。"
  (tf-jw
    (let ((custom (expand-file-name "指定 JDK [A]/" base)))
      (tf-jw-jdk custom tf-jw-new)
      (setenv tf-jw-system (directory-file-name jdk))
      (setenv tf-jw-key (subst-char-in-string ?/ ?\\ (upcase custom)))
      (tf-jw-success (upcase custom)))))

(ert-deftest tf-jw-system ()
  "未指定時接受 JAVA_HOME 的新版工具。"
  (tf-jw
    (let ((system (tf-jw-jdk (expand-file-name "system" base) tf-jw-new)))
      (setenv tf-jw-system system)
      (tf-jw-success system))))

(ert-deftest tf-jw-system-invalid ()
  "JAVA_HOME 低於 21，略過失效候選並選定可用版本。"
  (tf-jw
    (setenv tf-jw-system (tf-jw-jdk (expand-file-name "old" base) "20.0.2"))
    (tf-jw-jdk (expand-file-name "new" jdks) tf-jw-new)
    (tf-jw-jdk (expand-file-name "bad" jdks) "21-ea")
    (tf-jw-success jdk)))

(ert-deftest tf-jw-order ()
  "依數字比較各段，忽略比 21 新的主版。"
  (tf-jw
    (tf-jw-jdk (expand-file-name "first" jdks) "21.0.13.0.2")
    (tf-jw-jdk (expand-file-name "second" jdks) "21.0.9")
    (tf-jw-jdk (expand-file-name "third" jdks) tf-jw-new)
    (tf-jw-success jdk)))

(ert-deftest tf-jw-long-segment ()
  "版本缺段與大整數比較時，仍須選出正確的 JDK。"
  (tf-jw
    (tf-jw-jdk jdk "21.0.13")
    (let ((winner (tf-jw-jdk (expand-file-name "A" jdks) "21.0.13.99999999999")))
      (tf-jw-success winner))))

(ert-deftest tf-jw-tie ()
  "缺段視為零，選 Ordinal 最前的目錄。"
  (tf-jw
    (let ((winner (tf-jw-jdk (expand-file-name "Z" jdks) (concat tf-jw-current ".0"))))
      (tf-jw-jdk (expand-file-name "apple" jdks) tf-jw-current)
      (tf-jw-success winner))))

(ert-deftest tf-jw-no-jdk ()
  "不可搜尋第二層、PATH 和其他主版。"
  (tf-jw
    (tf-jw-jdk jdk tf-jw-new)
    (let ((nested (tf-jw-jdk (expand-file-name "nested/valid" jdks) tf-jw-current)))
      (setenv "PATH" (concat (expand-file-name "bin" nested) ";" (getenv "PATH")))
      (tf-jw-denied tf-jw-key "JDK 21"))))

(ert-deftest tf-jw-old ()
  "無效的明確指定不可改用 JAVA_HOME 或個人目錄。"
  (tf-jw
    (setenv tf-jw-key (tf-jw-jdk (expand-file-name "early" base) "17"))
    (setenv tf-jw-system (directory-file-name jdk))
    (tf-jw-denied tf-jw-key "21")))

(ert-deftest tf-jw-version ()
  "版本檔沒有 JAVA_VERSION 即不採用。"
  (tf-jw
    (tf-jw-touch jdk tf-jw-release)
    (setenv tf-jw-key (directory-file-name jdk))
    (tf-jw-denied tf-jw-key tf-jw-version-hint)))

(ert-deftest tf-jw-preview ()
  "預覽版的非數字後綴不可略過。"
  (tf-jw
    (setenv tf-jw-key (tf-jw-jdk jdk "25-ea"))
    (tf-jw-denied tf-jw-key tf-jw-version-hint)))

(ert-deftest tf-jw-no-exe ()
  "明確指定的工具缺少 java.exe 時拒絕。"
  (tf-jw
    (delete-file (expand-file-name tf-jw-exe jdk))
    (setenv tf-jw-key (directory-file-name jdk))
    (tf-jw-denied tf-jw-key tf-jw-missing)))

(ert-deftest tf-jw-no-compiler ()
  "明確指定的工具缺少 javac.exe 時拒絕。"
  (tf-jw
    (delete-file (expand-file-name tf-jw-compiler jdk))
    (setenv tf-jw-key (directory-file-name jdk))
    (tf-jw-denied tf-jw-key tf-jw-missing)))

(ert-deftest tf-jw-no-modules ()
  "明確指定的工具缺少 modules 時拒絕。"
  (tf-jw
    (delete-file (expand-file-name tf-jw-modules jdk))
    (setenv tf-jw-key (directory-file-name jdk))
    (tf-jw-denied tf-jw-key tf-jw-missing)))

(ert-deftest tf-jw-no-release ()
  "明確指定的工具缺少 release 時拒絕。"
  (tf-jw
    (delete-file (expand-file-name tf-jw-release jdk))
    (setenv tf-jw-key (directory-file-name jdk))
    (tf-jw-denied tf-jw-key tf-jw-missing)))

(ert-deftest tf-jw-project ()
  "不可用專案根下的 JDK。"
  (tf-jw
    (setenv tf-jw-key (tf-jw-jdk root tf-jw-current))
    (tf-jw-denied tf-jw-key tf-jw-project-hint)))

(ert-deftest tf-jw-relative ()
  "不接受相對路徑。"
  (tf-jw
    (setenv tf-jw-key "jdk")
    (tf-jw-denied tf-jw-key tf-jw-path)))

(ert-deftest tf-jw-semicolon ()
  "避免工具目錄能額外插入其他搜尋位置。"
  (tf-jw
    (setenv tf-jw-key (tf-jw-jdk (expand-file-name "my;jdk" base) tf-jw-current))
    (tf-jw-denied tf-jw-key tf-jw-path)))

(ert-deftest tf-jw-link ()
  "指定的 JDK 不可經由接合點。"
  (tf-jw
    (let ((link (tf-jw-junction base "redirect")))
      (unwind-protect
          (progn (setenv tf-jw-key link)
                 (tf-jw-denied tf-jw-key tf-jw-link-hint))
        (delete-directory link)))))

(ert-deftest tf-jw-skip ()
  "自動選擇時不跟隨接合點，繼續檢查有效候選。"
  (tf-jw
    (let ((link (tf-jw-junction jdks "aaa")))
      (unwind-protect
          (progn (setenv tf-jw-system link)
                 (tf-jw-success jdk))
        (delete-directory link)))))

(ert-deftest tf-jw-missing-jar ()
  "服務缺少啟動檔時說明安裝方式。"
  (tf-jw
    (delete-file server)
    (tf-jw-denied tf-jw-install)))

(ert-deftest tf-jw-missing-config ()
  "服務缺少設定檔時說明安裝方式。"
  (tf-jw
    (delete-file config)
    (tf-jw-denied tf-jw-install)))

(ert-deftest tf-jw-service-under-root ()
  "不可從專案內載入服務。"
  (tf-jw
    (setenv "LOCALAPPDATA" (directory-file-name root))
    (tf-jw-touch root tf-jw-jar)
    (tf-jw-touch root tf-jw-config)
    (tf-jw-denied tf-jw-project-hint tf-jw-install)))

(ert-deftest tf-jw-extension ()
  "略過不支援的 Java 格式，不建立查詢行程。"
  (tf-jw
    (let ((buffer-file-name (tf-jw-touch src "Main.class")))
      (tf-jw-denied ".java")
      (should-not tf-jw-children))))

(ert-deftest tf-jw-wrong-mode ()
  "純文字分頁不執行檢查。"
  (tf-jw
    (let ((major-mode 'text-mode))
      (tf-jw-denied "Java")
      (should-not tf-jw-children))))

(ert-deftest tf-jw-trust ()
  "撤銷信任後不啟動查詢。"
  (tf-jw
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-jw-denied "信任")
    (should-not tf-jw-children)))

(ert-deftest tf-jw-cancel ()
  "取消後終止查詢且不回報，重複取消無影響。"
  (tf-jw
    (tf-jw-start)
    (should (process-live-p (car tf-jw-children)))
    (traceforge-java-workspace-cancel)
    (traceforge-java-workspace-cancel)
    (tf-jw-wait)
    (should-not tf-jw-events)))

(ert-deftest tf-jw-revoke ()
  "查詢中撤銷信任，不交付舊結果。"
  (tf-jw
    (tf-jw-start)
    (should (process-live-p (car tf-jw-children)))
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-jw-wait)
    (should-not tf-jw-events)))

(defmacro tf-jw-report (depth &rest paths)
  "檢查未受信任的回報欄位 DEPTH 與工具清單 PATHS。"
  `(let* ((script (expand-file-name "report.ps1" base))
          (traceforge-java-workspace-script script)
          (n (1- (length (split-string root "/" t))))
          (fields (vector "ok" ,depth (make-vector n "") ,@paths))
          (data (base64-encode-string (encode-coding-string (json-serialize fields) 'utf-8-unix) t)))
     (with-temp-file script
       (insert "[Console]::Write([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"
               data "')))"))
     (tf-jw-denied "格式")))

(ert-deftest tf-jw-report-root ()
  "不得縮小成其他來源根。"
  (tf-jw (tf-jw-report 1 (expand-file-name tf-jw-exe jdk) server config)))

(ert-deftest tf-jw-report-inside ()
  "拒絕工作台內的工具回報。"
  (tf-jw (tf-jw-report 0 (expand-file-name tf-jw-exe root) server config)))

(ert-deftest tf-jw-report-extension ()
  "拒絕轉接命令。"
  (tf-jw (tf-jw-report 0 (expand-file-name "bin/java.cmd" jdk) server config)))

(ert-deftest tf-jw-report-version ()
  "拒絕錯用另一版啟動器。"
  (tf-jw
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk)
                  (string-replace tf-jw-version "1.60.0" server) config)))

(ert-deftest tf-jw-report-config ()
  "拒絕其他安裝目錄的共用設定。"
  (tf-jw
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server
                  (expand-file-name tf-jw-config user-emacs-directory))))

(defconst tf-jw-repo-key "TRACEFORGE_MAVEN_REPOSITORY" "外部儲存庫。")
(defconst tf-jw-mirror-key "TRACEFORGE_MAVEN_MIRROR_ID" "鏡像識別。")
(defconst tf-jw-switch "TRACEFORGE_JAVA_MAVEN" "工作台控制的辨認開關。")

(defmacro tf-jw-maven (&rest body)
  "在隔離的個人目錄與工作台啟用 Maven 辨認，執行 BODY。"
  (declare (indent 0))
  `(tf-jw
     (let ((repo (expand-file-name ".m2/repository" base))
           (custom (expand-file-name "套件庫 [A] & B" base)))
       (setenv tf-jw-repo-key nil)
       (setenv tf-jw-mirror-key nil)
       (setenv tf-jw-switch "0")
       (make-directory repo t)
       (unwind-protect
           (progn
             (traceforge-java-workspace-maven-enable t)
             ,@body)
         (traceforge-java-workspace-maven-enable nil)))))

(defun tf-jw-offer ()
  "核對尚未同意時只提示 Load。"
  (setq tf-jw-events nil)
  (tf-jw-denied "Maven" "Load")
  (let ((option (traceforge-java-workspace-maven-option)))
    (should (traceforge-maven-option-p option))
    (should-not (traceforge-java-workspace-maven-allowed-p option))
    option))

(defun tf-jw-approve ()
  "同意一次待確認選項並回傳選項。"
  (let ((option (tf-jw-offer)))
    (should (eq t (traceforge-java-workspace-maven-allow option)))
    (should (traceforge-java-workspace-maven-allowed-p option))
    option))

(defmacro tf-jw-import (option)
  "確認成功結果中的工具與 OPTION。"
  `(progn
     (setq tf-jw-events nil)
     (should (equal (tf-jw-result)
                    (list (list root (expand-file-name tf-jw-exe jdk) server config ,option) nil)))))

(defun tf-jw-no-access (option)
  "舊 OPTION 不可再授權或取得服務。"
  (should-not (traceforge-java-workspace-maven-allowed-p option))
  (should-error (traceforge-java-workspace-maven-allow option) :type 'user-error))

(ert-deftest tf-jw-maven-pending ()
  "在回呼前保留選項，不交付 Java 工具。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let (received)
      (traceforge-java-workspace-check
       (lambda (tools reason)
         (setq received (list (traceforge-java-workspace-maven-option) tools reason))))
      (let ((end (+ (float-time) tf-jw-limit)))
        (while (and (null received) (< (float-time) end))
          (accept-process-output nil 0.05)))
      (pcase-let ((`(,item ,tools ,reason) received))
        (should-not tools)
        (should (string-search "Load" reason))
        (should (equal root (traceforge-maven-option-root item)))
        (should (eq (traceforge-trust-ui-session) (traceforge-maven-option-session item)))
        (should (equal repo (traceforge-maven-option-repository item)))
        (should-not (traceforge-maven-option-mirror item))
        (should-not (traceforge-maven-option-settings item))))))

(ert-deftest tf-jw-maven-nested ()
  "根與子 POM 共用工作台，許可後重查才交付工具。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch src tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (should (traceforge-java-workspace-maven-allow item))
      (tf-jw-import item)
      (should (eq item (traceforge-java-workspace-maven-option))))))

(ert-deftest tf-jw-maven-again ()
  "同一信任期間另一分頁完成檢查不更換待確認選項。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-offer)))
      (with-temp-buffer
        (java-mode)
        (setq buffer-file-name (tf-jw-touch src "Other.java"))
        (should (eq item (tf-jw-offer))))
      (should (traceforge-java-workspace-maven-allow item)))))

(ert-deftest tf-jw-maven-identity ()
  "內容相同的副本不能代替待確認物件授權。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-offer)))
      (tf-jw-no-access (copy-traceforge-maven-option item))
      (should-not (traceforge-java-workspace-maven-allowed-p item))
      (should (traceforge-java-workspace-maven-allow item))
      (should (traceforge-java-workspace-maven-allowed-p (copy-traceforge-maven-option item))))))

(ert-deftest tf-jw-maven-no-option ()
  "沒有有效選項不可授權。"
  (tf-jw-maven
    (should-not (traceforge-java-workspace-maven-option))
    (tf-jw-no-access nil)
    (tf-jw-no-access 'invalid)))

(ert-deftest tf-jw-maven-settings ()
  "個人設定檔存在性改變只更新選項，保留已同意的路徑。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (tf-jw-touch base ".m2/settings.xml")
      (tf-jw-import (traceforge-java-workspace-maven-option))
      (let ((next (traceforge-java-workspace-maven-option)))
        (should-not (eq item next))
        (should (eq t (traceforge-maven-option-settings next)))
        (should-error (traceforge-java-workspace-maven-allow item) :type 'user-error)
        (should (traceforge-java-workspace-maven-allowed-p next))
        (should (traceforge-java-workspace-maven-allowed-p item))))))

(ert-deftest tf-jw-maven-retrust ()
  "撤銷及重新信任後不能復用舊許可。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (traceforge-trust-update (list (cons root 'preview)))
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item)
      (traceforge-trust-update (list (cons root 'trusted)))
      (should-not (eq item (tf-jw-offer)))
      (tf-jw-no-access item))))

(ert-deftest tf-jw-maven-disable ()
  "停用後舊許可失效且恢復拒絕。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (traceforge-java-workspace-maven-enable nil)
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-unsupported tf-jw-pom)
      (traceforge-java-workspace-maven-enable t)
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-pending-stop ()
  "查詢期間停用後再開，舊回報仍只回呼一次並說明已停用。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-start)
    (should (process-live-p (car tf-jw-children)))
    (traceforge-java-workspace-maven-enable nil)
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-wait)
    (should (equal tf-jw-events '((nil "Maven 辨認已停用"))))
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-sub ()
  "只有子 POM 提示另開專案根。"
  (tf-jw-maven
    (tf-jw-touch src tf-jw-pom)
    (tf-jw-denied tf-jw-pom "另開")
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-mixed ()
  "根 POM 與 Gradle 共存仍拒絕。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch root tf-jw-gradle)
    (tf-jw-denied tf-jw-unsupported tf-jw-gradle)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-eclipse ()
  "子 POM 與 Eclipse 共存仍拒絕。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch src tf-jw-pom)
    (tf-jw-touch src tf-jw-eclipse)
    (tf-jw-denied tf-jw-unsupported tf-jw-eclipse)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-directory ()
  "根 POM 不可為目錄。"
  (tf-jw-maven
    (make-directory (expand-file-name tf-jw-pom root))
    (tf-jw-denied tf-jw-pom "類型")
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-link ()
  "子 POM 接合點應拒絕。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((link (tf-jw-junction src tf-jw-pom)))
      (unwind-protect (tf-jw-denied tf-jw-pom tf-jw-link-hint)
        (delete-directory link)))
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-same-root ()
  "儲存庫不得等於根路徑。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key (directory-file-name root))
    (tf-jw-denied tf-jw-repo-key tf-jw-project-hint)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-inside ()
  "儲存庫不得位於專案內。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key src)
    (tf-jw-denied tf-jw-repo-key tf-jw-project-hint)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-missing ()
  "沒有明確指定的儲存庫時不可建立或回退。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key custom)
    (tf-jw-denied tf-jw-repo-key tf-jw-missing)
    (should-not (file-exists-p custom))
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-no-default ()
  "預設儲存庫不存在時不建立。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (delete-directory repo)
    (tf-jw-denied tf-jw-repo-key tf-jw-missing)
    (should-not (file-exists-p repo))
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-repo-link ()
  "拒絕用接合點指定儲存庫。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((link (tf-jw-junction base "linked")))
      (unwind-protect
          (progn (setenv tf-jw-repo-key link) (tf-jw-denied tf-jw-repo-key tf-jw-link-hint))
        (delete-directory link)))
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-repo-file ()
  "儲存庫不可是檔案。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key (tf-jw-touch base "file"))
    (tf-jw-denied tf-jw-repo-key "類型")
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-empty-repo ()
  "拒絕無效的指定儲存庫 \"\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key "")
    (tf-jw-denied tf-jw-repo-key tf-jw-path)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-relative ()
  "拒絕無效的指定儲存庫 \"relative\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key "relative")
    (tf-jw-denied tf-jw-repo-key tf-jw-path)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-semicolon ()
  "拒絕無效的指定儲存庫 (concat repo \";lib\")。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-repo-key (concat repo ";lib"))
    (tf-jw-denied tf-jw-repo-key tf-jw-path)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-empty-mirror ()
  "拒絕不符合格式的鏡像識別 \"\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "")
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-long-mirror ()
  "拒絕不符合格式的鏡像識別 (make-string 129 ?a)。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key (make-string 129 ?a))
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-first-char ()
  "拒絕不符合格式的鏡像識別 \"_local\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "_local")
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-blank ()
  "拒絕不符合格式的鏡像識別 \"a \"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "a ")
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-non-ascii ()
  "拒絕不符合格式的鏡像識別 \"a中\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "a中")
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-xml ()
  "拒絕不符合格式的鏡像識別 \"a<&\"。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "a<&")
    (tf-jw-denied tf-jw-mirror-key)
    (should-not (traceforge-java-workspace-maven-option))))

(ert-deftest tf-jw-maven-custom ()
  "明確的儲存庫接受反斜線、尾端分隔符且不要求有個人設定目錄。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (delete-directory repo)
    (delete-directory (expand-file-name ".m2" base))
    (make-directory custom)
    (setenv tf-jw-repo-key (subst-char-in-string ?/ ?\\ (file-name-as-directory custom)))
    (let ((item (tf-jw-offer)))
      (should (equal custom (traceforge-maven-option-repository item)))
      (should-not (traceforge-maven-option-settings item)))))

(ert-deftest tf-jw-maven-mirror ()
  "保留 128 字元合法鏡像識別的大小寫。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((id (concat "9a.B_-" (make-string 122 ?Z))))
      (setenv tf-jw-mirror-key id)
      (should (equal id (traceforge-maven-option-mirror (tf-jw-offer)))))))

(ert-deftest tf-jw-maven-path-case ()
  "同一儲存庫不同大小寫不撤銷許可。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-repo-key (upcase repo))
      (tf-jw-import item))))

(ert-deftest tf-jw-maven-moved ()
  "改用另一個儲存庫後即使改回也要重新確認。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (make-directory custom)
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-repo-key custom)
      (should-not (eq item (tf-jw-offer)))
      (tf-jw-no-access item)
      (setenv tf-jw-repo-key nil)
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-mirror-case ()
  "鏡像識別只改大小寫也要重新確認。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (setenv tf-jw-mirror-key "Lab")
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-mirror-key "lab")
      (should-not (eq item (tf-jw-offer)))
      (tf-jw-no-access item)
      (setenv tf-jw-mirror-key "Lab")
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-invalid-repo ()
  "指定無效儲存庫後原許可失效。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-repo-key custom)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-repo-key)
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item)
      (setenv tf-jw-repo-key nil)
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-invalid-id ()
  "指定無效鏡像後原許可失效。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-mirror-key " ")
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-mirror-key)
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item)
      (setenv tf-jw-mirror-key nil)
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-changed-pom ()
  "根 POM 變成目錄後原許可失效。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (delete-file (expand-file-name tf-jw-pom root))
      (make-directory (expand-file-name tf-jw-pom root))
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-pom)
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item)
      (delete-directory (expand-file-name tf-jw-pom root))
      (tf-jw-touch root tf-jw-pom)
      (should-not (eq item (tf-jw-offer))))))

(ert-deftest tf-jw-maven-deleted ()
  "移除根 POM 後回到純 Java 並使原許可失效。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (delete-file (expand-file-name tf-jw-pom root))
      (setq tf-jw-events nil)
      (tf-jw-success jdk)
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item))))

(ert-deftest tf-jw-maven-lost-jdk ()
  "JDK 暫時不合格不交付工具，恢復後沿用許可。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (setenv tf-jw-key custom)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-key)
      (setenv tf-jw-key nil)
      (tf-jw-import item))))

(ert-deftest tf-jw-maven-timeout ()
  "查詢逾時不交付工具，保留原許可。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (cl-letf (((symbol-function 'traceforge-workspace-check)
                 (lambda (_ callback) (funcall callback nil "Windows 路徑查詢逾時"))))
        (setq tf-jw-events nil)
        (tf-jw-denied "逾時"))
      (should (traceforge-java-workspace-maven-allowed-p item)))))

(ert-deftest tf-jw-maven-late ()
  "舊分頁的純 Java 回報晚到，不可清除新選項或取得工具。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let (late old)
      (cl-letf (((symbol-function 'traceforge-workspace-check)
                 (lambda (_ callback) (setq late callback))))
        (traceforge-java-workspace-check
         (lambda (tools reason) (setq old (list tools reason)))))
      (let ((next (tf-jw-approve)))
        (funcall late (list root (expand-file-name tf-jw-exe jdk) server config) nil)
        (should-not (car old))
        (should (stringp (cadr old)))
        (should (eq next (traceforge-java-workspace-maven-option)))
        (should (traceforge-java-workspace-maven-allowed-p next))))))

(ert-deftest tf-jw-maven-late-maven ()
  "較舊的 Maven 回報不可代替新選項。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((old (tf-jw-offer)) late result)
      (cl-letf (((symbol-function 'traceforge-workspace-check)
                 (lambda (_ callback) (setq late callback))))
        (traceforge-java-workspace-check
         (lambda (tools reason) (setq result (list tools reason)))))
      (setenv tf-jw-mirror-key "local")
      (let ((next (tf-jw-approve)))
        (funcall late (list root (expand-file-name tf-jw-exe jdk) server config old) nil)
        (should-not (car result))
        (should (stringp (cadr result)))
        (should (eq next (traceforge-java-workspace-maven-option)))
        (should (traceforge-java-workspace-maven-allowed-p next))))))

(ert-deftest tf-jw-maven-report-bad-id ()
  "拒絕回報中的不合格識別。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config "maven" repo "<" t)))

(ert-deftest tf-jw-maven-report-inside ()
  "拒絕回報中位於專案內的儲存庫。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config "maven" src "local" t)))

(ert-deftest tf-jw-maven-report-settings ()
  "拒絕回報中非布林的設定檔存在狀態。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config "maven" repo "local" 1)))

(ert-deftest tf-jw-maven-closed ()
  "關閉時忽略外部開關並拒絕額外的 Maven 欄位。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (traceforge-java-workspace-maven-enable nil)
    (setenv tf-jw-switch "1")
    (tf-jw-denied tf-jw-unsupported tf-jw-pom)
    (setq tf-jw-events nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config "maven" repo "local" t)))

(ert-deftest tf-jw-maven-plain ()
  "沒有建置標記時不驗證 Maven 變數。"
  (tf-jw-maven
    (setenv tf-jw-repo-key custom)
    (setenv tf-jw-mirror-key " ")
    (tf-jw-success jdk)
    (should-not (traceforge-java-workspace-maven-option))))

(defun tf-jw-deliver-late (tools)
  "在另一個分頁收到 TOOLS 後，交付舊分頁的同一份核准結果。"
  (let ((folder (file-name-directory buffer-file-name)) late answer)
    (cl-letf (((symbol-function 'traceforge-workspace-check)
               (lambda (_ callback) (setq late callback))))
      (traceforge-java-workspace-check
       (lambda (data reason) (setq answer (list data reason)))))
    (with-temp-buffer
      (java-mode)
      (setq buffer-file-name (tf-jw-touch folder "Also.java")
            tf-jw-events nil)
      (should (equal (tf-jw-result) (list tools nil))))
    (funcall late tools nil)
    (should (equal answer (list tools nil)))))

(ert-deftest tf-jw-maven-late-plain ()
  "純 Java 分頁先送後到仍交付工具。"
  (tf-jw-maven
    (tf-jw-deliver-late (list root (expand-file-name tf-jw-exe jdk) server config))))

(ert-deftest tf-jw-maven-late-same ()
  "相同 Maven 許可先送後到仍交付目前選項。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (tf-jw-deliver-late (list root (expand-file-name tf-jw-exe jdk) server config item))
      (should (eq item (traceforge-java-workspace-maven-option))))))

(ert-deftest tf-jw-maven-report-valid ()
  "合格的 Maven 回報會建立待確認選項。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (let* ((script (expand-file-name "valid.ps1" base))
           (traceforge-java-workspace-script script)
           (n (1- (length (split-string root "/" t))))
           (fields (vector "ok" 0 (make-vector n "") (expand-file-name tf-jw-exe jdk)
                           server config "maven" repo "local" t))
           (data (base64-encode-string (encode-coding-string (json-serialize fields) 'utf-8-unix) t)))
      (with-temp-file script
        (insert "[Console]::Write([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"
                data "')))"))
      (let ((item (tf-jw-offer)))
        (should (equal repo (traceforge-maven-option-repository item)))
        (should (equal "local" (traceforge-maven-option-mirror item)))
        (should (traceforge-maven-option-settings item))))))

(ert-deftest tf-jw-maven-deleted-sub ()
  "根 POM 移除而留下子 POM 仍使原許可失效。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch src tf-jw-pom)
    (let ((item (tf-jw-approve)))
      (delete-file (expand-file-name tf-jw-pom root))
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-pom "另開")
      (should-not (traceforge-java-workspace-maven-option))
      (tf-jw-no-access item))))

(defconst tf-jw-g-key "TRACEFORGE_GRADLE_HOME" "明確指定的 Gradle 目錄。")
(defconst tf-jw-g-deps "TRACEFORGE_GRADLE_DEPENDENCY_CACHE" "指定的相依快取。")
(defconst tf-jw-g-switch "TRACEFORGE_JAVA_GRADLE" "Gradle 辨認開關。")
(defconst tf-jw-g-settings "settings.gradle" "Groovy 主設定檔。")
(defconst tf-jw-g-kotlin "settings.gradle.kts" "Kotlin 主設定檔。")
(defconst tf-jw-g-build "build.gradle.kts" "Kotlin 建置檔。")
(defconst tf-jw-g-init "init.d/readme.txt" "分發版隨附的初始化說明。")
(defconst tf-jw-g-launcher "lib/gradle-launcher-8.5.jar" "8.5 啟動器。")
(defconst tf-jw-g-bootstrap "lib/gradle-bootstrap-8.5.jar" "啟動類別。")
(defconst tf-jw-g-core "lib/gradle-core-8.5.jar" "Gradle 核心。")
(defconst tf-jw-g-agent "lib/agents/gradle-instrumentation-agent-8.5.jar" "Gradle 代理。")
(defconst tf-jw-g-files "modules-2/files-2.1" "相依檔案目錄。")
(defconst tf-jw-g-meta "modules-2/metadata-2.106" "8.5 快取格式。")
(defconst tf-jw-g-label "Gradle" "建置種類。")
(defconst tf-jw-g-tag "gradle" "回報種類。")
(defconst tf-jw-g-stop "Gradle 辨認已停用" "停用時的通知。")
(defconst tf-jw-g-change "辨認設定已變更，請重新檢查" "辨認範圍已改變。")

(defun tf-jw-g-dist (path)
  "在 PATH 建立分發版的假檔案，回傳該目錄。"
  (dolist (name (list tf-jw-g-launcher tf-jw-g-bootstrap tf-jw-g-core tf-jw-g-agent tf-jw-g-init))
    (tf-jw-touch path name))
  path)

(defmacro tf-jw-gradle (&rest body)
  "在有本機工具與未指定快取的工作台開啟 Gradle 辨認，執行 BODY。"
  (declare (indent 0))
  `(tf-jw
     (let ((dist (tf-jw-g-dist (expand-file-name "分發版 [8.5] & A" base)))
           (cache (expand-file-name "快取 [B]" base)))
       (setenv tf-jw-g-key dist)
       (setenv tf-jw-g-deps nil)
       (setenv tf-jw-g-switch "0")
       (make-directory (expand-file-name tf-jw-g-files cache) t)
       (make-directory (expand-file-name tf-jw-g-meta cache) t)
       (unwind-protect
           (progn
             (traceforge-java-workspace-gradle-enable t)
             ,@body)
         (traceforge-java-workspace-gradle-enable nil)
         (traceforge-java-workspace-maven-enable nil)))))

(defun tf-jw-g-offer ()
  "待確認時不提供工具，舊 Maven 入口也不可授權。"
  (setq tf-jw-events nil)
  (tf-jw-denied "Load Gradle Project")
  (let ((item (traceforge-java-workspace-option)))
    (should (traceforge-gradle-option-p item))
    (should-not (traceforge-java-workspace-allowed-p item))
    (should-not (traceforge-java-workspace-maven-option))
    (tf-jw-no-access item)
    item))

(defun tf-jw-g-approve ()
  "確認目前選項，回傳已許可的物件。"
  (let ((item (tf-jw-g-offer)))
    (should (eq t (traceforge-java-workspace-allow item)))
    (should (traceforge-java-workspace-allowed-p item))
    item))

(defun tf-jw-g-expired (item)
  "失效的 ITEM 不能取得服務或重新授權。"
  (should-not (traceforge-java-workspace-allowed-p item))
  (should-error (traceforge-java-workspace-allow item) :type 'user-error))

(ert-deftest tf-jw-g-groovy ()
  "根設定與子建置檔即可載入。忽略個人快取設定及其他分支的標記。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch src tf-jw-gradle)
    (tf-jw-touch root (concat "other/" tf-jw-pom))
    (setenv "GRADLE_RO_DEP_CACHE" cache)
    (let ((item (tf-jw-g-approve)))
      (should (equal root (traceforge-gradle-option-root item)))
      (should (eq (traceforge-trust-ui-session) (traceforge-gradle-option-session item)))
      (should (equal (expand-file-name tf-jw-exe jdk) (traceforge-gradle-option-java item)))
      (should (equal dist (traceforge-gradle-option-home item)))
      (should-not (traceforge-gradle-option-cache item))
      (should (equal tf-jw-g-settings (traceforge-gradle-option-settings item)))
      (should-not (traceforge-gradle-option-build item))
      (tf-jw-import item)
      (should (eq item (traceforge-java-workspace-option))))))

(ert-deftest tf-jw-g-kotlin ()
  "兩種辨認都開放，接受設定與建置檔名的大小寫差異及外部的快取。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root (upcase tf-jw-g-kotlin))
    (tf-jw-touch root tf-jw-g-build)
    (tf-jw-touch src tf-jw-g-build)
    (setenv tf-jw-g-key (subst-char-in-string ?/ ?\\ (file-name-as-directory dist)))
    (setenv tf-jw-g-deps (subst-char-in-string ?/ ?\\ (file-name-as-directory cache)))
    (let ((item (tf-jw-g-approve)))
      (should (equal tf-jw-g-kotlin (traceforge-gradle-option-settings item)))
      (should (equal tf-jw-g-build (traceforge-gradle-option-build item)))
      (should (equal dist (traceforge-gradle-option-home item)))
      (should (equal cache (traceforge-gradle-option-cache item)))
      (setenv tf-jw-g-key (upcase dist))
      (setenv tf-jw-g-deps (upcase cache))
      (tf-jw-import item))))

(ert-deftest tf-jw-g-current ()
  "重查同一範圍保留物件，不能以副本授權。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-offer)))
      (tf-jw-g-expired (copy-traceforge-gradle-option item))
      (should (eq item (tf-jw-g-offer)))
      (should (traceforge-java-workspace-allow item))
      (should (traceforge-java-workspace-allow item))
      (should (traceforge-java-workspace-allowed-p (copy-traceforge-gradle-option item))))))

(ert-deftest tf-jw-g-disabled ()
  "父行程開放 Gradle 不能取代工作台的選擇。"
  (tf-jw
    (setenv tf-jw-g-switch "1")
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-denied tf-jw-unsupported tf-jw-g-settings)))

(ert-deftest tf-jw-g-maven-only ()
  "只啟用 Maven 不接受父行程傳入的 Gradle 開關。"
  (tf-jw-maven
    (setenv tf-jw-g-switch "1")
    (tf-jw-touch root tf-jw-g-kotlin)
    (tf-jw-denied tf-jw-unsupported tf-jw-g-kotlin)))

(ert-deftest tf-jw-g-no-maven ()
  "只啟用 Gradle 不放行 POM。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-denied tf-jw-unsupported tf-jw-pom)))

(ert-deftest tf-jw-g-plain ()
  "純 Java 忽略不可用的 Gradle 路徑，仍可明確指定較新 JDK。"
  (tf-jw-gradle
    (setenv tf-jw-g-key root)
    (setenv tf-jw-g-deps "")
    (setenv tf-jw-key (tf-jw-jdk dist tf-jw-new))
    (tf-jw-success dist)))

(ert-deftest tf-jw-g-maven-api ()
  "原有與共用介面取得同一份 Maven 選項，停用 Gradle 不撤銷 Maven。"
  (tf-jw-maven
    (unwind-protect
        (progn
          (traceforge-java-workspace-gradle-enable t)
          (tf-jw-touch root tf-jw-pom)
          (let ((item (tf-jw-offer)))
            (should (eq item (traceforge-java-workspace-option)))
            (should (traceforge-java-workspace-allow item))
            (traceforge-java-workspace-gradle-enable nil)
            (should (traceforge-java-workspace-maven-allowed-p item))
            (should (traceforge-java-workspace-allowed-p item))
            (tf-jw-import item)))
      (traceforge-java-workspace-gradle-enable nil))))

(ert-deftest tf-jw-g-only-build ()
  "工作台根只有建置檔，不能採用上層設定。"
  (tf-jw-gradle
    (tf-jw-touch base tf-jw-g-settings)
    (tf-jw-touch root tf-jw-gradle)
    (tf-jw-denied tf-jw-g-settings)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-only-sub ()
  "只有子建置檔時提示另開專案根。"
  (tf-jw-gradle
    (tf-jw-touch src tf-jw-g-build)
    (tf-jw-denied "另開")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-mixed ()
  "根有 POM 且有 Gradle 設定時優先拒絕混用。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-denied tf-jw-g-label "Maven")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-duplicate ()
  "根有兩個設定檔。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch root tf-jw-g-kotlin)
    (tf-jw-denied tf-jw-g-settings tf-jw-g-kotlin)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-duplicate-build ()
  "根有兩個建置檔。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch root tf-jw-gradle)
    (tf-jw-touch root tf-jw-g-build)
    (tf-jw-denied tf-jw-gradle tf-jw-g-build)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-folder ()
  "建置檔是目錄。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (make-directory (expand-file-name tf-jw-gradle root))
    (tf-jw-denied tf-jw-gradle "類型")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-no-dist ()
  "不可用個人安裝取代未指定的分發版。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv "GRADLE_HOME" dist)
    (setenv tf-jw-g-key nil)
    (tf-jw-denied tf-jw-g-key "8.5")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-empty ()
  "不接受空白字串作為分發版路徑。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-key "")
    (tf-jw-denied tf-jw-g-key tf-jw-path)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-inside ()
  "拒絕專案中的分發版。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-key src)
    (tf-jw-denied tf-jw-g-key tf-jw-project-hint)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-same ()
  "分發版與專案不可為同一目錄。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-key root)
    (tf-jw-denied tf-jw-g-key tf-jw-project-hint)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-relative ()
  "分發版須為完整路徑。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-key "local")
    (tf-jw-denied tf-jw-g-key tf-jw-path)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-semicolon ()
  "拒絕以分號串接的路徑。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-key (concat dist ";other"))
    (tf-jw-denied tf-jw-g-key tf-jw-path)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-wrong-dist ()
  "另一版啟動器不能替代指定版本。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (rename-file (expand-file-name tf-jw-g-launcher dist)
                 (expand-file-name "lib/gradle-launcher-9.3.0.jar" dist))
    (tf-jw-denied tf-jw-g-key "8.5")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-missing-bootstrap ()
  "缺少啟動類別時不放行。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (delete-file (expand-file-name tf-jw-g-bootstrap dist))
    (tf-jw-denied tf-jw-g-key)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-missing-core ()
  "缺少核心 JAR時不放行。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (delete-file (expand-file-name tf-jw-g-core dist))
    (tf-jw-denied tf-jw-g-key)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-missing-agent ()
  "缺少代理 JAR時不放行。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (delete-file (expand-file-name tf-jw-g-agent dist))
    (tf-jw-denied tf-jw-g-key)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-missing-init ()
  "缺少初始化說明時不放行。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (delete-file (expand-file-name tf-jw-g-init dist))
    (tf-jw-denied tf-jw-g-key)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-init-script ()
  "分發版不得預先載入額外腳本。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch dist "init.d/custom.gradle.kts")
    (tf-jw-denied tf-jw-g-key "init.d")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-properties ()
  "分發版頂層有 Gradle 屬性檔時拒絕。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch dist "gradle.properties")
    (tf-jw-denied tf-jw-g-key "gradle.properties")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-bad-cache ()
  "拒絕專案中的唯讀相依快取。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps root)
    (tf-jw-denied tf-jw-g-deps tf-jw-project-hint)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-empty-cache ()
  "拒絕空值的快取路徑。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps "")
    (tf-jw-denied tf-jw-g-deps tf-jw-path)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-cache-files ()
  "快取缺少套件目錄。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps cache)
    (delete-directory (expand-file-name tf-jw-g-files cache))
    (tf-jw-denied tf-jw-g-deps)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-cache-version ()
  "不能用 9.3.0 的快取格式代替 8.5。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps cache)
    (rename-file (expand-file-name tf-jw-g-meta cache)
                 (expand-file-name "modules-2/metadata-2.107" cache))
    (tf-jw-denied tf-jw-g-deps "8.5")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-lock ()
  "含 modules-2.lock 的相依快取不採用。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps cache)
    (tf-jw-touch cache "modules-2/modules-2.lock")
    (tf-jw-denied tf-jw-g-deps)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-gc ()
  "含 gc.properties 的相依快取不採用。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-g-deps cache)
    (tf-jw-touch cache "modules-2/gc.properties")
    (tf-jw-denied tf-jw-g-deps)
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-jdk25 ()
  "明確指定較新 JDK 時不回退。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-key (tf-jw-jdk (expand-file-name "extra" base) tf-jw-new))
    (tf-jw-denied tf-jw-key "JDK 21")
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-link ()
  "分發版不得是接合點。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((link (tf-jw-junction base "dist-link")))
      (unwind-protect
          (progn (setenv tf-jw-g-key link) (tf-jw-denied tf-jw-g-key tf-jw-link-hint))
        (delete-directory link)))))

(ert-deftest tf-jw-g-cache-link ()
  "相依快取不得是接合點。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((link (tf-jw-junction base "deps-link")))
      (unwind-protect
          (progn (setenv tf-jw-g-deps link) (tf-jw-denied tf-jw-g-deps tf-jw-link-hint))
        (delete-directory link)))))

(ert-deftest tf-jw-g-marker-link ()
  "建置檔不得是接合點。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((link (tf-jw-junction root tf-jw-gradle)))
      (unwind-protect
          (tf-jw-denied tf-jw-gradle tf-jw-link-hint)
        (delete-directory link)))))

(ert-deftest tf-jw-g-system25 ()
  "系統 JDK 太新時搜尋 21。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (setenv tf-jw-system (tf-jw-jdk (expand-file-name "other" base) tf-jw-new))
    (let ((item (tf-jw-g-approve)))
      (tf-jw-import item))))

(ert-deftest tf-jw-g-late ()
  "另一分頁先取到相同的許可時仍交付原選項。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-deliver-late (list root (expand-file-name tf-jw-exe jdk) server config item))
      (should (eq item (traceforge-java-workspace-option))))))

(ert-deftest tf-jw-g-late-invalid ()
  "舊的 Gradle 成功回報不能復活已失效的分發版。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)) late result)
      (cl-letf (((symbol-function 'traceforge-workspace-check)
                 (lambda (_ callback) (setq late callback))))
        (traceforge-java-workspace-check
         (lambda (tools reason) (setq result (list tools reason)))))
      (setenv tf-jw-g-key nil)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-g-key)
      (funcall late (list root (expand-file-name tf-jw-exe jdk) server config item) nil)
      (should-not (car result))
      (should (stringp (cadr result)))
      (should-not (traceforge-java-workspace-option))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-edited ()
  "修改建置檔內容不改變許可範圍。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let* ((build (tf-jw-touch root tf-jw-gradle))
           (item (tf-jw-g-approve)))
      (with-temp-file build (insert "subprojects {}"))
      (tf-jw-import item))))

(ert-deftest tf-jw-g-change-home ()
  "改用另一份 Gradle後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (setenv tf-jw-g-key (tf-jw-g-dist (expand-file-name "other" base)))
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-java ()
  "改用另一個 JDK後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (setenv tf-jw-key (tf-jw-jdk (expand-file-name "ms" base) tf-jw-current))
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-deps ()
  "增設快取後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (setenv tf-jw-g-deps cache)
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-settings ()
  "更換設定檔後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (rename-file (expand-file-name tf-jw-g-settings root)
                   (expand-file-name tf-jw-g-kotlin root))
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-build ()
  "新增建置檔後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch root tf-jw-gradle)
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-remove-build ()
  "移除建置檔後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-touch root tf-jw-gradle)
    (let ((item (tf-jw-g-approve)))
      (delete-file (expand-file-name tf-jw-gradle root))
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-session ()
  "重新信任後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (traceforge-trust-update (list (cons root 'preview)))
      (should-not (traceforge-java-workspace-option))
      (traceforge-trust-update (list (cons root 'trusted)))
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-change-reopen ()
  "停用再啟用辨認後必須重新確認。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (traceforge-java-workspace-gradle-enable nil)
      (should-not (traceforge-java-workspace-option))
      (traceforge-java-workspace-gradle-enable t)
      (should-not (eq item (tf-jw-g-offer)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-check-conflict ()
  "根標記衝突不能被子設定遮蔽。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch root tf-jw-pom)
      (tf-jw-touch src tf-jw-g-settings)
      (setq tf-jw-events nil)
      (tf-jw-denied "Maven" tf-jw-g-label)
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-check-no-root ()
  "根設定消失不能被子設定遮蔽。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (delete-file (expand-file-name tf-jw-g-settings root))
      (tf-jw-touch src tf-jw-g-settings)
      (setq tf-jw-events nil)
      (tf-jw-denied "另開")
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-check-duplicate ()
  "重複根建置檔撤銷許可。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch root tf-jw-gradle)
      (tf-jw-touch root tf-jw-g-build)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-gradle tf-jw-g-build)
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-check-cache ()
  "指定的快取失效時撤銷許可。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (setenv tf-jw-g-deps src)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-g-deps)
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-check-child-project ()
  "子設定只拒絕該分頁。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch src tf-jw-g-kotlin)
      (setq tf-jw-events nil)
      (tf-jw-denied "另開")
      (should (traceforge-java-workspace-allowed-p item)))))

(ert-deftest tf-jw-g-check-child-pom ()
  "子 POM 只拒絕該分頁。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch src tf-jw-pom)
      (setq tf-jw-events nil)
      (tf-jw-denied "另開" tf-jw-pom)
      (should (traceforge-java-workspace-allowed-p item)))))

(ert-deftest tf-jw-g-check-child-type ()
  "不合格子建置檔只拒絕該分頁。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (make-directory (expand-file-name tf-jw-gradle leaf))
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-gradle "類型")
      (should (traceforge-java-workspace-allowed-p item)))))

(ert-deftest tf-jw-g-check-eclipse ()
  "遇到 Eclipse 標記時只拒絕該分頁。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch root tf-jw-eclipse)
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-unsupported tf-jw-eclipse)
      (should (traceforge-java-workspace-allowed-p item)))))

(ert-deftest tf-jw-g-check-missing-jdk ()
  "暫時缺少 JDK 不撤銷許可。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (setenv tf-jw-key (expand-file-name "missing" base))
      (setq tf-jw-events nil)
      (tf-jw-denied tf-jw-key)
      (should (traceforge-java-workspace-allowed-p item)))))

(ert-deftest tf-jw-g-short ()
  "指定的分發版必須用完整長檔名。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((short (w32-short-file-name dist)))
      (should (stringp short))
      (should-not (string-equal-ignore-case short dist))
      (setenv tf-jw-g-key short)
      (tf-jw-denied tf-jw-g-key "長檔名"))))

(ert-deftest tf-jw-g-stop ()
  "查詢途中停用再開啟只回報一次停用。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-start)
    (should (process-live-p (car tf-jw-children)))
    (traceforge-java-workspace-gradle-enable nil)
    (traceforge-java-workspace-gradle-enable t)
    (tf-jw-wait)
    (should (equal tf-jw-events (list (list nil tf-jw-g-stop))))
    (should-not (traceforge-java-workspace-option))))

(ert-deftest tf-jw-g-changed ()
  "查詢途中開放 Gradle 會捨棄原本的 Maven 混用檢查結果。"
  (tf-jw-maven
    (tf-jw-touch root tf-jw-pom)
    (tf-jw-touch root tf-jw-gradle)
    (unwind-protect
        (progn
          (tf-jw-start)
          (traceforge-java-workspace-gradle-enable t)
          (tf-jw-wait)
          (should (equal tf-jw-events (list (list nil tf-jw-g-change)))))
      (traceforge-java-workspace-gradle-enable nil))))

(ert-deftest tf-jw-g-timeout-change ()
  "兩者均開時只關閉一方，無類型的失敗要求重查。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (let (pending)
      (cl-letf (((symbol-function 'traceforge-workspace-check)
                 (lambda (_ callback) (setq pending callback))))
        (tf-jw-start))
      (traceforge-java-workspace-gradle-enable nil)
      (funcall pending nil "查詢逾時")
      (should (equal tf-jw-events (list (list nil tf-jw-g-change)))))))

(ert-deftest tf-jw-g-stop-maven ()
  "停用 Maven 不撤銷 Gradle 許可。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (traceforge-java-workspace-maven-enable nil)
      (tf-jw-import item))))

(ert-deftest tf-jw-g-plain-switch ()
  "純 Java 成功回報不受其他開關影響。"
  (tf-jw-gradle
    (tf-jw-start)
    (traceforge-java-workspace-gradle-enable nil)
    (tf-jw-wait)
    (should (equal tf-jw-events (list (list (list root (expand-file-name tf-jw-exe jdk) server config) nil))))))

(ert-deftest tf-jw-g-to-plain ()
  "移除唯一根標記後回到純 Java 並撤銷許可。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (delete-file (expand-file-name tf-jw-g-settings root))
      (setq tf-jw-events nil)
      (tf-jw-success jdk)
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-to-maven ()
  "改為 Maven 不可復用原許可。"
  (tf-jw-gradle
    (traceforge-java-workspace-maven-enable t)
    (setenv tf-jw-repo-key cache)
    (setenv tf-jw-mirror-key nil)
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (delete-file (expand-file-name tf-jw-g-settings root))
      (tf-jw-touch root tf-jw-pom)
      (should (eq (tf-jw-offer) (traceforge-java-workspace-option)))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-maven-child ()
  "Maven 專案中的子 Gradle 標記只拒絕該分頁。"
  (tf-jw-maven
    (unwind-protect
        (progn
          (traceforge-java-workspace-gradle-enable t)
          (tf-jw-touch root tf-jw-pom)
          (let ((item (tf-jw-approve)))
            (tf-jw-touch src tf-jw-gradle)
            (setq tf-jw-events nil)
            (tf-jw-denied "另開" tf-jw-g-label)
            (should (traceforge-java-workspace-allowed-p item))))
      (traceforge-java-workspace-gradle-enable nil))))

(ert-deftest tf-jw-g-report-home ()
  "拒絕分發版位於專案。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-g-offer)
    (setq tf-jw-events nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config
                  tf-jw-g-tag src :null tf-jw-g-settings :null)))

(ert-deftest tf-jw-g-report-cache ()
  "拒絕快取等於專案。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-g-offer)
    (setq tf-jw-events nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config
                  tf-jw-g-tag dist (directory-file-name root) tf-jw-g-settings :null)))

(ert-deftest tf-jw-g-report-settings ()
  "拒絕非預期設定檔。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-g-offer)
    (setq tf-jw-events nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config
                  tf-jw-g-tag dist :null tf-jw-gradle :null)))

(ert-deftest tf-jw-g-report-build ()
  "拒絕建置檔有路徑。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (tf-jw-g-offer)
    (setq tf-jw-events nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config
                  tf-jw-g-tag dist :null tf-jw-g-settings "../build.gradle")))

(ert-deftest tf-jw-g-report-off ()
  "拒絕關閉辨認後收到完整回報。"
  (tf-jw-gradle
    (traceforge-java-workspace-gradle-enable nil)
    (tf-jw-report 0 (expand-file-name tf-jw-exe jdk) server config
                  tf-jw-g-tag dist cache tf-jw-g-settings tf-jw-gradle)))

(ert-deftest tf-jw-g-check-root-shape ()
  "已核准的根設定或建置檔變成目錄，或有兩個根設定檔時，拒絕並撤銷。"
  (dolist (marker (list tf-jw-g-settings tf-jw-g-kotlin tf-jw-gradle))
    (tf-jw-gradle
      (tf-jw-touch root tf-jw-g-settings)
      (tf-jw-touch root tf-jw-gradle)
      (let ((item (tf-jw-g-approve))
            (path (expand-file-name marker root)))
        (if (equal marker tf-jw-g-kotlin)
            (tf-jw-touch root marker)
          (delete-file path)
          (make-directory path))
        (setq tf-jw-events nil)
        (tf-jw-denied marker)
        (tf-jw-g-expired item)))))

(ert-deftest tf-jw-g-only-mixed ()
  "只辨認 Gradle 時，根目錄新增 POM 也須先拒絕混用並撤銷。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (tf-jw-touch root tf-jw-pom)
      (setq tf-jw-events nil)
      (tf-jw-denied "Maven" tf-jw-g-label)
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-only-pom ()
  "根設定換成未開放的 POM 時維持原提示並撤銷。"
  (tf-jw-gradle
    (tf-jw-touch root tf-jw-g-settings)
    (let ((item (tf-jw-g-approve)))
      (delete-file (expand-file-name tf-jw-g-settings root))
      (tf-jw-touch root tf-jw-pom)
      (setq tf-jw-events nil)
      (should (equal (tf-jw-result) (list nil (concat tf-jw-unsupported " " tf-jw-pom))))
      (tf-jw-g-expired item))))

(ert-deftest tf-jw-g-gone-marker ()
  "根設定消失後，Eclipse 或未開放的子 POM 不可遮蔽撤銷。"
  (dolist (where '(root-eclipse child-eclipse child-pom))
    (tf-jw-gradle
      (tf-jw-touch root tf-jw-g-settings)
      (let ((item (tf-jw-g-approve))
            (marker (if (eq where 'child-pom) tf-jw-pom tf-jw-eclipse)))
        (delete-file (expand-file-name tf-jw-g-settings root))
        (tf-jw-touch (if (eq where 'root-eclipse) root src) marker)
        (setq tf-jw-events nil)
        (should (equal (tf-jw-result) (list nil (concat tf-jw-unsupported " " marker))))
        (tf-jw-g-expired item)))))

(defun tf-jw-run ()
  "在 Windows 原生視窗執行 Java 工作區測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t
        package-user-dir (expand-file-name "TraceForge/packages" (getenv "LOCALAPPDATA"))
        vc-handled-backends nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-jw-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-jw-run 95)
