;;; code-mereology-leaf: lisp/sd-leaf-run-java.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-run-java nil t)

(defconst tf-rj-custom "TRACEFORGE_JAVA_HOME")
(defconst tf-rj-home "JAVA_HOME")
(defconst tf-rj-release "release")
(defconst tf-rj-java "bin/java.exe")
(defconst tf-rj-javac "bin/javac.exe")
(defconst tf-rj-modules "lib/modules")
(defconst tf-rj-version "21.0.13.1")
(defconst tf-rj-file "Main.java")
(defconst tf-rj-name "Main")
(defconst tf-rj-class "Main.class")
(defconst tf-rj-main "public class Main {}\n")
(defconst tf-rj-package "套件")
(defconst tf-rj-path "本機完整路徑")
(defconst tf-rj-project "專案")
(defconst tf-rj-page "字碼頁")
(defconst tf-rj-semi "分號")
(defconst tf-rj-extension ".java")
(defconst tf-rj-jpms "module-info.java")
(defconst tf-rj-info "package-info.java")

(defun tf-rj-win (path)
  "將 PATH 轉成 Windows 分隔符號。"
  (subst-char-in-string ?/ ?\\ path))

(defun tf-rj-write (path &optional text)
  "在 PATH 建立預設為空白的 UTF-8 測試檔，TEXT 指定其他內容。"
  (make-directory (file-name-directory path) t)
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region (or text "") nil path nil 'silent))
  path)

(defun tf-rj-sdk (dir version)
  "在 DIR 模擬 VERSION 的 JDK，使用空白檔案代替工具。"
  (dolist (name (list tf-rj-java tf-rj-javac tf-rj-modules))
    (tf-rj-write (expand-file-name name dir)))
  (tf-rj-write (expand-file-name tf-rj-release dir)
               (format "IMPLEMENTOR=\"Test\"\nJAVA_VERSION=\"%s\"\n" version))
  dir)

(defmacro tf-rj (&rest body)
  "隔離工作台、JDK 選項、字碼頁與退出掛鉤，執行 BODY。"
  (declare (indent 0))
  `(let* ((process-environment (copy-sequence process-environment))
          (base (make-temp-file "TF-JavaRun-" t))
          (temporary-file-directory (file-name-as-directory base))
          (root (expand-file-name "專案 [A] 😀" base))
          (src (expand-file-name "src/" root))
          (dir (expand-file-name "org/example/" src))
          (file (tf-rj-write (expand-file-name tf-rj-file dir)
                             (concat "package org.example;\n" tf-rj-main)))
          (jdk (tf-rj-sdk (expand-file-name "工具 JDK" base) tf-rj-version))
          (jdks (expand-file-name ".jdks" base))
          (kill-emacs-hook nil)
          (w32-ansi-code-page 950)
          (traceforge-run-java--directory nil)
          (traceforge-run-java--pending nil))
     (setenv tf-rj-custom jdk)
     (setenv tf-rj-home nil)
     (setenv "USERPROFILE" base)
     ,@body))

(defun tf-rj-output (cfg)
  "由 CFG 取出本次的類別路徑。"
  (expand-file-name (cadr (member "-cp" (plist-get cfg :arguments)))))

(defun tf-rj-config (root file)
  "取得 ROOT 與 FILE 的設定。"
  (traceforge-run-java-configuration root file))

(ert-deftest tf-rj-settings ()
  (tf-rj
    (let* ((before (copy-sequence process-environment))
           (cfg (tf-rj-config (tf-rj-win root) (tf-rj-win file)))
           (out (tf-rj-output cfg))
           (build (plist-get cfg :before)))
      (should (equal tf-rj-name (plist-get cfg :name)))
      (should (file-in-directory-p out base))
      (should-not (file-in-directory-p out root))
      (should (directory-empty-p out))
      (should (equal (plist-get build :directory) src))
      (should (equal (plist-get build :program) (expand-file-name tf-rj-javac jdk)))
      (should (equal (plist-get build :arguments)
                     (list "-J-Dstdout.encoding=UTF-8" "-J-Dstderr.encoding=UTF-8" "-encoding" "UTF-8"
                           "-proc:none" "-implicit:class" "-d" (tf-rj-win out) "-classpath" (tf-rj-win out)
                           "-sourcepath" "." "org\\example\\Main.java")))
      (should (equal (sort (copy-sequence (plist-get build :unset-environment)) #'string<)
                     '("CLASSPATH" "JAVA_TOOL_OPTIONS" "JDK_JAVAC_OPTIONS" "JDK_JAVA_OPTIONS" "_JAVA_OPTIONS")))
      (should-not (plist-get build :environment))
      (should-not (plist-get cfg :environment))
      (should-not (plist-get cfg :unset-environment))
      (should (equal (plist-get cfg :program) (expand-file-name tf-rj-java jdk)))
      (should (equal (plist-get cfg :directory) (file-name-as-directory root)))
      (should (equal (plist-get cfg :arguments)
                     (list "-Dfile.encoding=UTF-8" "-Dstdin.encoding=UTF-8" "-Dstdout.encoding=UTF-8" "-Dstderr.encoding=UTF-8"
                           "-cp" (tf-rj-win out) "org.example.Main")))
      (should (equal before process-environment))
      (funcall (plist-get cfg :cleanup))
      (should-not (file-exists-p out)))))

(ert-deftest tf-rj-default-package ()
  (tf-rj
    (tf-rj-write file (concat "// package fake;\n/* package x; */\n" tf-rj-main))
    (let* ((cfg (tf-rj-config root file)) (build (plist-get cfg :before)))
      (should (equal (plist-get build :directory) dir))
      (should (equal (car (last (plist-get build :arguments))) tf-rj-file))
      (should (equal (car (last (plist-get cfg :arguments))) tf-rj-name)))))

(ert-deftest tf-rj-chinese ()
  (tf-rj
    (let* ((path (tf-rj-write (expand-file-name "範例/主程式.java" src)
                              "/* 多行\r\n註解 */\r\npackage\t範例 ;\r\nclass 主程式 {}"))
           (cfg (tf-rj-config root path)))
      (should (equal (plist-get cfg :name) "主程式"))
      (should (equal (car (last (plist-get cfg :arguments))) "範例.主程式"))
      (should (equal (plist-get (plist-get cfg :before) :directory) src)))))

(ert-deftest tf-rj-buffer ()
  (tf-rj
    (with-temp-buffer
      (let ((buffer-file-name file))
        (insert "package example;\n" tf-rj-main)
        (narrow-to-region 20 27)
        (goto-char 21)
        (set-mark 24)
        (setq mark-active t)
        (let ((cfg (tf-rj-config root file)))
          (should (equal (car (last (plist-get cfg :arguments))) "example.Main"))
          (should (equal (plist-get (plist-get cfg :before) :directory) (expand-file-name "org/" src))))
        (should (equal (list (point-min) (point-max) (point) (mark) mark-active (buffer-modified-p))
                       '(20 27 21 24 t t)))))))

(ert-deftest tf-rj-no-program ()
  (tf-rj
    (let ((fail (lambda (&rest _) (ert-fail "不可啟動程序"))))
      (cl-letf (((symbol-function 'make-process) fail)
                ((symbol-function 'call-process) fail)
                ((symbol-function 'process-file) fail))
        (should (tf-rj-config root file))))))

(ert-deftest tf-rj-explicit ()
  (tf-rj
    (let ((other (tf-rj-sdk (expand-file-name "other" base) "25")))
      (setenv tf-rj-home other)
      (setenv tf-rj-custom (tf-rj-win jdk))
      (should (equal (plist-get (tf-rj-config root file) :program) (expand-file-name tf-rj-java jdk)))
      (setenv tf-rj-custom "")
      (should (equal (plist-get (tf-rj-config root file) :program) (expand-file-name tf-rj-java other))))))

(ert-deftest tf-rj-automatic ()
  (tf-rj
    (setenv tf-rj-custom nil)
    (setenv tf-rj-home (tf-rj-sdk (expand-file-name "old" base) "17"))
    (tf-rj-sdk (expand-file-name "new" jdks) "22")
    (tf-rj-sdk (expand-file-name "patch" jdks) "21.0.13.0.2")
    (tf-rj-sdk (expand-file-name "early" jdks) "21.0.14-ea")
    (tf-rj-sdk (expand-file-name "b" jdks) tf-rj-version)
    (let ((best (tf-rj-sdk (expand-file-name "a" jdks) "21.0.13.1.0")))
      (should (equal (plist-get (tf-rj-config root file) :program) (expand-file-name tf-rj-java best))))))

(defmacro tf-rj-reject (name reason &rest body)
  "建立 NAME 案例，執行 BODY 後須因 REASON 拒絕且未建立產物。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     (tf-rj
       ,@body
       (let* ((initial (directory-files temporary-file-directory))
              (err (should-error (tf-rj-config root file) :type 'user-error)))
         (should (string-search ,reason (error-message-string err)))
         (should (equal initial (directory-files temporary-file-directory)))
         (should-not kill-emacs-hook)))))

(tf-rj-reject tf-rj-relative tf-rj-path (setq file tf-rj-file))
(tf-rj-reject tf-rj-remote tf-rj-path (setq root "/ssh:localhost:/ignored"))
(tf-rj-reject tf-rj-unc tf-rj-path (setq root "//localhost/ignored"))
(tf-rj-reject tf-rj-nul tf-rj-path (setq file (concat file "\0.java")))
(tf-rj-reject tf-rj-missing tf-rj-extension (setq file (expand-file-name "Gone.java" dir)))
(tf-rj-reject tf-rj-outside tf-rj-project (setq file (tf-rj-write (concat root "-old/Main.java"))))
(tf-rj-reject tf-rj-extension-case tf-rj-extension (setq file (tf-rj-write (expand-file-name "X.JAVA" dir))))
(tf-rj-reject tf-rj-descriptor tf-rj-jpms (setq file (tf-rj-write (expand-file-name tf-rj-jpms dir))))
(tf-rj-reject tf-rj-package-info tf-rj-info (setq file (tf-rj-write (expand-file-name tf-rj-info dir))))
(tf-rj-reject tf-rj-wrong-case tf-rj-package (tf-rj-write file "package org.Example;"))
(tf-rj-reject tf-rj-wrong-package tf-rj-package (tf-rj-write file "package other;"))
(tf-rj-reject tf-rj-overflow tf-rj-project (setq root (expand-file-name "org" src)))
(tf-rj-reject tf-rj-package-error tf-rj-package (tf-rj-write file "package org..example;"))
(tf-rj-reject tf-rj-open-comment tf-rj-package (tf-rj-write file "/* package fake;"))
(tf-rj-reject tf-rj-prefix tf-rj-package (tf-rj-write file (concat (make-string 65536 ?\s) tf-rj-main)))
(tf-rj-reject tf-rj-option "類別" (setq file (tf-rj-write (expand-file-name "-Help.java" src))))
(tf-rj-reject tf-rj-tool-inside tf-rj-project
  (setenv tf-rj-custom (tf-rj-sdk (expand-file-name "tool" root) tf-rj-version)))
(tf-rj-reject tf-rj-tool-invalid tf-rj-custom
  (setenv tf-rj-home jdk)
  (setenv tf-rj-custom "bin"))
(tf-rj-reject tf-rj-tool-blank "JDK" (setenv tf-rj-custom nil))
(tf-rj-reject tf-rj-tool-legacy tf-rj-custom
  (setenv tf-rj-home (tf-rj-sdk (expand-file-name "system" base) tf-rj-version))
  (tf-rj-write (expand-file-name tf-rj-release jdk) "JAVA_VERSION=\"1.8.0_492\""))
(tf-rj-reject tf-rj-tool-separator tf-rj-semi
  (setenv tf-rj-custom (tf-rj-sdk (expand-file-name "jdk;1" base) tf-rj-version)))
(tf-rj-reject tf-rj-no-javac tf-rj-custom (delete-file (expand-file-name tf-rj-javac jdk)))
(tf-rj-reject tf-rj-no-runtime tf-rj-custom (delete-file (expand-file-name tf-rj-java jdk)))
(tf-rj-reject tf-rj-no-modules tf-rj-custom (delete-file (expand-file-name tf-rj-modules jdk)))
(tf-rj-reject tf-rj-no-release tf-rj-custom (delete-file (expand-file-name tf-rj-release jdk)))
(tf-rj-reject tf-rj-temp-separator tf-rj-semi
  (setq temporary-file-directory (file-name-as-directory (expand-file-name "x;y" base)))
  (make-directory temporary-file-directory))
(tf-rj-reject tf-rj-temp-codepage tf-rj-page
  (setq temporary-file-directory (file-name-as-directory (expand-file-name "temp 😀" base)))
  (make-directory temporary-file-directory))
(tf-rj-reject tf-rj-class-codepage tf-rj-page
  (setq file (tf-rj-write (expand-file-name "Жив字あ한.java" dir))))

(tf-rj-reject tf-rj-marker-pom-xml "pom.xml"
  (tf-rj-write (expand-file-name "pom.xml" root)))
(tf-rj-reject tf-rj-marker-build-gradle "build.gradle"
  (tf-rj-write (expand-file-name "build.gradle" dir)))
(tf-rj-reject tf-rj-marker-build-gradle-kts "build.gradle.kts"
  (tf-rj-write (expand-file-name "build.gradle.kts" src)))
(tf-rj-reject tf-rj-marker-settings-gradle "settings.gradle"
  (tf-rj-write (expand-file-name "settings.gradle" root)))
(tf-rj-reject tf-rj-marker-settings-gradle-kts "settings.gradle.kts"
  (tf-rj-write (expand-file-name "settings.gradle.kts" dir)))
(tf-rj-reject tf-rj-marker-project ".project"
  (tf-rj-write (expand-file-name ".project" src)))
(tf-rj-reject tf-rj-marker-classpath ".classpath"
  (tf-rj-write (expand-file-name ".classpath" root)))
(tf-rj-reject tf-rj-marker-factorypath ".factorypath"
  (tf-rj-write (expand-file-name ".factorypath" dir)))
(tf-rj-reject tf-rj-marker-module-info-java tf-rj-jpms
  (tf-rj-write (expand-file-name tf-rj-jpms src)))

(ert-deftest tf-rj-independent ()
  (tf-rj
    (let* ((a (tf-rj-config root file)) (b (tf-rj-config root file))
           (one (tf-rj-output a)) (two (tf-rj-output b))
           (parent (file-name-directory one))
           (other (tf-rj-write (expand-file-name tf-rj-class two))))
      (should-not (equal one two))
      (should (equal parent (file-name-directory two)))
      (tf-rj-write (expand-file-name "org/example/Main.class" one))
      (tf-rj-write (expand-file-name "org/example/Main$Inner.class" one))
      (funcall (plist-get a :cleanup))
      (funcall (plist-get a :cleanup))
      (should-not (file-exists-p one))
      (should (file-regular-p other))
      (funcall (plist-get b :cleanup))
      (run-hooks 'kill-emacs-hook)
      (should-not (file-exists-p parent)))))

(ert-deftest tf-rj-keep ()
  (tf-rj
    (let* ((cfg (tf-rj-config root file)) (dest (tf-rj-output cfg))
           (keep (tf-rj-write (expand-file-name "org/do-not-touch.txt" dest)))
           (class (tf-rj-write (expand-file-name "org/Main.class" dest))))
      (funcall (plist-get cfg :cleanup))
      (run-hooks 'kill-emacs-hook)
      (should (file-exists-p keep))
      (should-not (file-exists-p class)))))

(ert-deftest tf-rj-busy ()
  (tf-rj
    (let* ((cfg (tf-rj-config root file)) (dest (tf-rj-output cfg))
           (class (tf-rj-write (expand-file-name tf-rj-class dest)))
           (original (symbol-function 'delete-file)))
      (cl-letf (((symbol-function 'delete-file)
                 (lambda (name &rest args)
                   (if (equal name class) (signal 'file-error '("占用中"))
                     (apply original name args)))))
        (funcall (plist-get cfg :cleanup)))
      (should (file-exists-p class))
      (let ((next (tf-rj-config root file)))
        (should-not (file-exists-p dest))
        (should (file-directory-p (tf-rj-output next)))))))

(ert-deftest tf-rj-unreadable ()
  (tf-rj
    (let* ((cfg (tf-rj-config root file)) (dest (tf-rj-output cfg))
           (class (tf-rj-write (expand-file-name tf-rj-class dest))) stopped)
      (cl-letf (((symbol-function 'delete-directory)
                 (lambda (&rest _) (signal 'file-error '("Removing directory" "Permission denied"))))
                ((symbol-function 'directory-files)
                 (lambda (&rest _) (ert-fail "不可列舉狀態不明的目錄"))))
        (funcall (plist-get cfg :cleanup)))
      (add-hook 'kill-emacs-hook (lambda () (setq stopped (file-exists-p class))))
      (run-hooks 'kill-emacs-hook)
      (should stopped)
      (should-not (file-exists-p dest)))))

(ert-deftest tf-rj-junction ()
  (tf-rj
    (let* ((cfg (tf-rj-config root file)) (dest (tf-rj-output cfg))
           (target (expand-file-name "other" base))
           (keep (tf-rj-write (expand-file-name tf-rj-class target)))
           (link (expand-file-name "org" dest)))
      (setenv "TF_JUNCTION" link)
      (setenv "TF_TARGET" target)
      (should (equal 0 (call-process (getenv "TRACEFORGE_SHELL") nil nil nil
                                     "-NoProfile" "-NonInteractive" "-Command"
                                     "New-Item -ItemType Junction -Path $env:TF_JUNCTION -Target $env:TF_TARGET")))
      (should (file-equal-p link target))
      (funcall (plist-get cfg :cleanup))
      (should-not (file-exists-p dest))
      (should (file-exists-p keep)))))

(defconst tf-rj-pom "pom.xml" "Maven 專案標記。")
(defconst tf-rj-full "org.example.Main" "範例完整主類別名。")

(ert-deftest tf-rj-main-model ()
  "只要求主類別時可以有 POM，無須查詢 JDK、建立目錄或啟動程序。"
  (tf-rj
    (tf-rj-write (expand-file-name tf-rj-pom root))
    (let ((deny (lambda (&rest _) (error "不可查詢工具、建立目錄或啟動程序"))))
      (cl-letf (((symbol-function 'traceforge-run-java--select) deny)
                ((symbol-function 'make-process) deny)
                ((symbol-function 'call-process) deny)
                ((symbol-function 'make-directory) deny)
                ((symbol-function 'make-temp-file) deny))
        (let ((before features))
          (dolist (base (list root (file-name-as-directory root)))
            (should (equal (traceforge-run-java-main base file)
                           (list :name tf-rj-name :source src :class tf-rj-full))))
          (should (eq before features))
          (should-not traceforge-run-java--directory))))
    (should (string-search tf-rj-pom (error-message-string
                                     (should-error (tf-rj-config root file) :type 'user-error))))))

(ert-deftest tf-rj-main-priority ()
  "建置標記仍優先於套件與目錄不符的錯誤。"
  (tf-rj
    (tf-rj-write (expand-file-name tf-rj-pom root))
    (tf-rj-write file "package other; class Main {}")
    (should (string-search tf-rj-pom (error-message-string
                                     (should-error (tf-rj-config root file) :type 'user-error))))))

(ert-deftest tf-rj-main-default ()
  "無套件時使用來源檔所在目錄。"
  (tf-rj
    (tf-rj-write file tf-rj-main)
    (should (equal (traceforge-run-java-main root file)
                   (list :name tf-rj-name :source dir :class tf-rj-name)))))

(ert-deftest tf-rj-main-edit ()
  "編輯中優先採用完整緩衝區的宣告。"
  (tf-rj
    (with-temp-buffer
      (let ((buffer-file-name file))
        (insert "package example;\n" tf-rj-main)
        (narrow-to-region 20 27)
        (should (equal (traceforge-run-java-main root file)
                       (list :name tf-rj-name :source (expand-file-name "org/" src) :class "example.Main")))))))

(ert-deftest tf-rj-main-invalid ()
  "拒絕套件不符、非法名稱與無法表示的檔名。"
  (tf-rj
    (tf-rj-write file "package wrong; class Main {}")
    (should-error (traceforge-run-java-main root file) :type 'user-error)
    (dolist (name '("123.java" "ab-c.java" "😀.java"))
      (let ((path (tf-rj-write (expand-file-name name src) tf-rj-main)))
        (should-error (traceforge-run-java-main root path) :type 'user-error)))))

(ert-deftest tf-rj-main-read ()
  "讀取主類別時的檔案錯誤改以操作提示交付。"
  (tf-rj
    (cl-letf (((symbol-function 'insert-file-contents)
               (lambda (&rest _) (signal 'file-error '("無法讀取")))))
      (should (string-search "無法確認主類別"
                             (error-message-string
                              (should-error (traceforge-run-java-main root file) :type 'user-error)))))))

(ert-deftest tf-rj-command ()
  "不同呼叫不共用引數清單的節點，保留類別路徑與主類別文字。"
  (let* ((path "C:\\dir name\\classes;D:\\repository\\test.jar")
         (expected (list "-Dfile.encoding=UTF-8" "-Dstdin.encoding=UTF-8" "-Dstdout.encoding=UTF-8"
                         "-Dstderr.encoding=UTF-8" "-cp" path tf-rj-full))
         (args (traceforge-run-java-command path tf-rj-full)))
    (should (equal args expected))
    (setcar args "changed")
    (setcar (last args) "changed")
    (should (equal (traceforge-run-java-command path tf-rj-full) expected))))

(ert-deftest tf-rj-command-encoding ()
  "共用字碼頁檢查保留欄位名稱。"
  (let ((w32-ansi-code-page 950))
    (traceforge-run-java-check-encoding "中文" tf-rj-project)
    (let ((err (should-error (traceforge-run-java-check-encoding "😀" tf-rj-project) :type 'user-error)))
      (should (string-search tf-rj-project (error-message-string err)))
      (should (string-search tf-rj-page (error-message-string err))))))

(defun tf-rj-run ()
  "在 Windows 原生視窗執行 Java 執行設定測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-rj-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rj-run 95)
