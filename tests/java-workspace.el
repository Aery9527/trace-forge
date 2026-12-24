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
