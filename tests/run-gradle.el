;;; code-mereology-leaf: lisp/sd-leaf-run-gradle.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-java-workspace)
(require 'traceforge-run-console)
(require 'traceforge-run-gradle nil t)

(defconst tf-gr-settings "settings.gradle")
(defconst tf-gr-build "build.gradle")
(defconst tf-gr-props "gradle.properties")
(defconst tf-gr-jar "lib/gradle-launcher-8.5.jar")
(defconst tf-gr-java "bin/java.exe")
(defconst tf-gr-init "traceforge-run.gradle")
(defconst tf-gr-args "main.args")
(defconst tf-gr-source "source.txt")
(defconst tf-gr-main "app/自訂/demo/Main.java")
(defconst tf-gr-header "package demo; ")
(defconst tf-gr-class "demo.Main")
(defconst tf-gr-task ":traceForgePrepareMain")
(defconst tf-gr-cache "快取 A")
(defconst tf-gr-project "專案 功")
(defconst tf-gr-user "gr/user")
(defconst tf-gr-label "引數檔")
(defconst tf-gr-semi "分號")
(defconst tf-gr-env "GRADLE_RO_DEP_CACHE")
(defconst tf-gr-options "JAVA_TOOL_OPTIONS")
(defconst tf-gr-marker "TF_SENTINEL")
(defconst tf-gr-test "TF_TEST_GRADLE")
(defconst tf-gr-outside "上層設定已執行")
(defvar traceforge-run-gradle--idle)

(defun tf-gr-write (file &optional text)
  "建立 FILE，使用 UTF-8 寫入 TEXT。"
  (make-directory (file-name-directory file) t)
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region (or text "") nil file nil 'silent))
  file)

(defun tf-gr-read (file)
  "以 UTF-8 讀回 FILE。"
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-unix)) (insert-file-contents file))
    (buffer-string)))

(defun tf-gr-context (base root live)
  "為 BASE 內的 ROOT 提供已核准資料，LIVE 指定實際 Gradle。"
  (let* ((jdk (if live (getenv "JAVA_HOME") (expand-file-name "jdk 21" base)))
         (home (or live (expand-file-name "gradle 8.5" base)))
         (java (expand-file-name tf-gr-java jdk))
         (cache (expand-file-name tf-gr-cache base))
         (option (make-traceforge-gradle-option
                  :root root :java java :home home :session (list t) :settings tf-gr-settings)))
    (make-directory cache t)
    (unless live
      (tf-gr-write java)
      (tf-gr-write (expand-file-name tf-gr-jar home)))
    (list :root root :java java :cache cache :option option)))

(defmacro tf-gr (&rest body)
  "隔離測試的根目錄與建置資料後執行 BODY。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "TF-Gradle-" t))
          (root (file-name-as-directory (expand-file-name tf-gr-project base)))
          (settings (tf-gr-write (expand-file-name tf-gr-settings root)))
          (file (tf-gr-write (expand-file-name tf-gr-main root) tf-gr-header))
          (ctx (tf-gr-context base root nil))
          (option (plist-get ctx :option))
          (cache (plist-get ctx :cache))
          (java (plist-get ctx :java)))
     (unwind-protect (progn ,@body) (delete-directory base t))))

(defmacro tf-gr-with (check &rest body)
  "用 CHECK 取得設定，BODY 返回或失敗時清理。"
  (declare (indent 1))
  `(let* ((config (traceforge-run-gradle-configuration ctx file ,check))
          (before (plist-get config :before))
          (args (plist-get before :arguments))
          (env (plist-get before :environment))
          (path (substring (nth 5 (plist-get config :arguments)) 1))
          (dir (file-name-directory path))
          (handoff (plist-get config :check-main))
          (clean (plist-get config :cleanup)))
     (unwind-protect (progn ,@body) (funcall clean))))

(defun tf-gr-value (env name)
  "取 ENV 中 NAME 對應的值。"
  (getenv-internal name env))

(ert-deftest tf-gr-plan ()
  (tf-gr
    (tf-gr-with #'always
      (should (equal (plist-get config :name) "Main"))
      (dolist (stage (list before config))
        (should (equal java (plist-get stage :program)))
        (should (equal root (plist-get stage :directory))))
      (should-not (plist-get config :environment))
      (should-not (plist-get config :unset-environment))
      (should (equal (file-name-nondirectory path) tf-gr-args))
      (should-not (file-exists-p path))
      (should (file-in-directory-p dir (expand-file-name "gr" cache)))
      (should (equal (tf-gr-read (expand-file-name tf-gr-source dir))
                     (concat (expand-file-name "app/自訂" root) "\n")))
      (should (equal (plist-get config :arguments)
                     (traceforge-run-java-command (concat "@" path) tf-gr-class)))
      (should (equal (car (last args)) tf-gr-task))
      (should (equal (cadr (member "-cp" args))
                     (expand-file-name tf-gr-jar (traceforge-gradle-option-home option))))
      (let ((script (cadr (member "--init-script" args))))
        (should (equal (file-name-nondirectory script) tf-gr-init))
        (should (file-regular-p script)))
      (dolist (arg (list "--offline" "--no-watch-fs" "--console=plain" "--no-scan"
                         "org.gradle.launcher.GradleMain" (concat "-PtraceForgeRequest=" (directory-file-name dir))
                         (concat "-Dorg.gradle.java.home=" (tf-gr-value env "JAVA_HOME"))))
        (should (member arg args)))
      (should-not (member "--no-daemon" args))
      (should-not (member "--settings-file" args)))))

(ert-deftest tf-gr-env ()
  (tf-gr
    (let ((initial-environment
           (append '("=C:=C:/x" "SECRET=abc" "PaTh=old" "Java_tool_options=old"
                     "CLASSPATH=old" "GRADLE_RO_DEP_CACHE=old" "GRADLE_OPTS=old")
                   initial-environment)))
      (tf-gr-with #'always
        (let* ((unset (plist-get before :unset-environment))
               (inherited (traceforge-run-console--environment unset))
               (home (expand-file-name "gr/home" cache))
               (tmp (expand-file-name "gr/tmp" cache))
               (hosts (expand-file-name "gr/offline.hosts" cache))
               (jdk (tf-gr-value env "JAVA_HOME")))
          (should-not (member "" unset))
          (dolist (name (list "SECRET" "CLASSPATH" "GRADLE_OPTS" tf-gr-env))
            (should (assoc-string name unset t))
            (should-not (tf-gr-value inherited name)))
          (dolist (name (list "SystemRoot" "WINDIR" "PATH" tf-gr-options))
            (should-not (assoc-string name unset t)))
          (dolist (name '("USERPROFILE" "HOME" "APPDATA" "LOCALAPPDATA"))
            (should (equal home (tf-gr-value env name))))
          (dolist (name '("TEMP" "TMP")) (should (equal tmp (tf-gr-value env name))))
          (should (file-directory-p home))
          (should (file-directory-p tmp))
          (should (equal (tf-gr-read hosts) "127.0.0.1 localhost\n::1 localhost\n"))
          (should (equal (tf-gr-value env tf-gr-options)
                         (format "\"-Duser.home=%s\" \"-Djava.io.tmpdir=%s\" \"-Djdk.net.hosts.file=%s\"" home tmp hosts)))
          (should (equal (expand-file-name tf-gr-java jdk) java))
          (should (equal (tf-gr-value env "GRADLE_HOME") (traceforge-gradle-option-home option)))
          (should (equal (tf-gr-value env "GRADLE_USER_HOME") (expand-file-name tf-gr-user cache)))
          (should-not (tf-gr-value env tf-gr-env))
          (should (equal (tf-gr-value env "PATHEXT") ".EXE"))
          (should (equal (tf-gr-value env "NoDefaultCurrentDirectoryInExePath") "1"))
          (should (equal (tf-gr-value env "PATH")
                         (concat jdk "/bin;" (expand-file-name "System32" (getenv "SystemRoot")))))
          (cl-letf (((symbol-function 'traceforge-run-console--helper) #'identity))
            (should (plist-get (traceforge-run-console-prepare config java) :next))))))))

(ert-deftest tf-gr-deps ()
  (tf-gr
    (setf (traceforge-gradle-option-cache option) base)
    (tf-gr-with #'always
      (should (equal base (tf-gr-value env tf-gr-env)))
      (should-not (assoc-string tf-gr-env (plist-get before :unset-environment) t)))))

(ert-deftest tf-gr-properties ()
  (tf-gr
    (let ((props (tf-gr-write (expand-file-name tf-gr-props (expand-file-name tf-gr-user cache)) "bad")))
      (tf-gr-with #'always
        (should (equal (sort (split-string (tf-gr-read props) "\n" t) #'string<)
                       '("org.gradle.configuration-cache=false" "org.gradle.configureondemand=false"
                         "org.gradle.daemon.idletimeout=600000" "org.gradle.java.installations.auto-detect=false"
                         "org.gradle.java.installations.auto-download=false" "org.gradle.jvmargs=-Xmx1G"
                         "org.gradle.workers.max=2")))))))
(ert-deftest tf-gr-handoff ()
  (tf-gr
    (dolist (result '(t "許可失效"))
      (let ((count 0))
        (tf-gr-with (lambda () (cl-incf count) result)
          (tf-gr-write path "cp")
          (should (eq result (funcall handoff)))
          (should (= count 1)))))))

(ert-deftest tf-gr-invalid-file ()
  (tf-gr
    (let ((count 0))
      (tf-gr-with (lambda () (cl-incf count))
        (dolist (state '(missing empty directory))
          (pcase state
            ('empty (tf-gr-write path))
            ('directory (delete-file path) (make-directory path)))
          (should (string-search tf-gr-label (funcall handoff)))
          (should (zerop count)))))))

(ert-deftest tf-gr-clean ()
  (tf-gr
    (tf-gr-with #'always
      (let ((first dir) (finish clean))
        (tf-gr-write path "cp")
        (tf-gr-with #'always
          (should-not (equal first dir))
          (funcall finish)
          (funcall finish)
          (should-not (file-exists-p first))
          (should (file-exists-p (expand-file-name tf-gr-source dir)))
          (let ((keep (tf-gr-write (expand-file-name "keep" dir))))
            (funcall clean)
            (funcall clean)
            (should (file-regular-p keep))
            (should-not (file-exists-p (expand-file-name tf-gr-source dir)))))))))

(defmacro tf-gr-reject (reason &optional check)
  "確認無法建立設定，訊息包含 REASON，CHECK 預設為永遠通過。"
  `(let ((failure (should-error (traceforge-run-gradle-configuration ctx file ,(or check '#'always))
                                :type 'user-error)))
     (should (string-search ,reason (error-message-string failure)))))

(ert-deftest tf-gr-nil-check ()
  (tf-gr (let (check) (tf-gr-reject "檢查" check))))

(ert-deftest tf-gr-nonfunction ()
  (tf-gr (tf-gr-reject "檢查" 1)))

(ert-deftest tf-gr-root-mismatch ()
  (tf-gr (setf (traceforge-gradle-option-root option) base) (tf-gr-reject "不符")))

(ert-deftest tf-gr-java-mismatch ()
  (tf-gr (setf (traceforge-gradle-option-java option) file) (tf-gr-reject "不符")))

(ert-deftest tf-gr-no-settings ()
  (tf-gr (delete-file settings) (tf-gr-reject tf-gr-settings)))

(ert-deftest tf-gr-no-java ()
  (tf-gr (delete-file java) (tf-gr-reject "java.exe")))

(ert-deftest tf-gr-no-launcher ()
  (tf-gr
    (delete-file (expand-file-name tf-gr-jar (traceforge-gradle-option-home option)))
    (tf-gr-reject "gradle-launcher")))

(ert-deftest tf-gr-no-script ()
  (tf-gr
    (let ((original (symbol-function 'file-regular-p)))
      (cl-letf (((symbol-function 'file-regular-p)
                 (lambda (f) (unless (string-suffix-p tf-gr-init f) (funcall original f)))))
        (tf-gr-reject tf-gr-init)))))

(ert-deftest tf-gr-cache-inside ()
  (tf-gr (plist-put ctx :cache (expand-file-name "inside" root)) (tf-gr-reject "快取")))

(ert-deftest tf-gr-bad-source ()
  (tf-gr (tf-gr-write file "package other;") (tf-gr-reject "套件")))

(ert-deftest tf-gr-unencodable ()
  (tf-gr
    (plist-put ctx :cache (expand-file-name "😀" base))
    (let ((w32-ansi-code-page 950)) (tf-gr-reject "字碼頁"))))

(ert-deftest tf-gr-java-semicolon ()
  (tf-gr
    (let ((bad (tf-gr-write (expand-file-name "jdk;/bin/java.exe" base))))
      (setf (traceforge-gradle-option-java option) bad)
      (plist-put ctx :java bad)
      (tf-gr-reject tf-gr-semi))))

(ert-deftest tf-gr-root-semicolon ()
  (tf-gr
    (let ((bad (file-name-as-directory (expand-file-name "root;" base))))
      (tf-gr-write (expand-file-name tf-gr-settings bad))
      (setq file (tf-gr-write (expand-file-name tf-gr-main bad) tf-gr-header))
      (setf (traceforge-gradle-option-root option) bad)
      (plist-put ctx :root bad)
      (tf-gr-reject tf-gr-semi))))

(ert-deftest tf-gr-write-failure ()
  (tf-gr
    (let ((original (symbol-function 'write-region)) folder)
      (cl-letf (((symbol-function 'write-region)
                 (lambda (start end output &rest more)
                   (prog1 (apply original start end output more)
                     (when (string-suffix-p tf-gr-source output)
                       (setq folder (file-name-directory output))
                       (signal 'file-error '("寫入中斷")))))))
        (tf-gr-reject "寫入中斷")
        (should folder)
        (should-not (file-exists-p folder))))))

;; 真實案例只用指定的 Gradle 8.5、JAVA_HOME 的 JDK 21 和已安裝的執行器。
;; 由測試呼叫端隔離初始環境及 TEMP，提供 TF_SENTINEL=initial。保留輸出供檢查。
(defconst tf-gr-live-script
  "assert gradle.startParameter.offline
assert !gradle.startParameter.configureOnDemand
assert !gradle.startParameter.configurationCacheRequested
assert gradle.gradleVersion == '8.5'
assert System.getenv('TF_SENTINEL') == null
assert new File(System.getenv('JAVA_HOME')).canonicalFile == new File(System.getProperty('java.home')).canonicalFile
assert new File(System.getProperty('user.home')).canonicalFile.parentFile == gradle.gradleUserHomeDir.canonicalFile.parentFile
assert new File(System.getProperty('jdk.net.hosts.file')).isFile()
println 'DAEMON=' + ProcessHandle.current().pid()
subprojects {
  apply plugin: 'java'
  tasks.withType(JavaCompile).configureEach { options.encoding = 'UTF-8' }
}
project(':app') {
  dependencies { implementation project(':core') }
  def generated = file('build/generated/demoSrc')
  def gen = tasks.register('generateSample') {
    outputs.dir(generated)
    doLast {
      def src = new File(generated, 'demo/Generated.java')
      src.parentFile.mkdirs()
      src.setText('package demo; class Generated { static String value(){return \"BUILT\";} }','UTF-8')
    }
  }
  sourceSets.main.java.srcDirs = ['自訂', generated]
  compileJava.dependsOn(gen)
  processResources { filter { line -> line.replace('RAW','DONE') } }
}
")

(defconst tf-gr-program
  "package demo;
public class Main {
  public static void main(String[] args) throws Exception {
    System.out.println(\"READY\");
    var in = new java.io.BufferedReader(new java.io.InputStreamReader(System.in, \"UTF-8\"));
    var resource = Main.class.getResourceAsStream(\"/sample.txt\");
    System.out.println(core.Helper.value()+Generated.value()+new String(resource.readAllBytes())
      +System.getenv(\"TF_SENTINEL\")+in.readLine());
    System.exit(7);
  }
}")

(defun tf-gr-sample (root)
  "在 ROOT 建立含有子建置、資源和產生來源的雙模組專案。"
  (tf-gr-write (expand-file-name tf-gr-settings root)
               "rootProject.name='sample'\ninclude 'app','core'\nincludeBuild 'other'\n")
  (tf-gr-write (expand-file-name "other/settings.gradle" root) "rootProject.name='other'")
  (tf-gr-write (expand-file-name tf-gr-build root) tf-gr-live-script)
  (tf-gr-write (expand-file-name tf-gr-props root)
               (concat "org.gradle.java.home=C:/invalid-jdk-for-traceforge-test\n"
                       "org.gradle.configuration-cache=true\norg.gradle.configureondemand=true\n"))
  (tf-gr-write (expand-file-name "app/src/main/resources/sample.txt" root) "RAW")
  (tf-gr-write (expand-file-name "app/src/test/java/demo/Test.java" root) "package demo; class Test {}")
  (tf-gr-write (expand-file-name tf-gr-main root) tf-gr-program))

(defun tf-gr-console (request)
  "透過主控台執行 REQUEST，看到提示後才送出輸入。"
  (with-temp-buffer
    (let ((limit (+ (float-time) 80)) code reason sent)
      (traceforge-run-console-start request (lambda (c why) (setq code c reason why)))
      (unwind-protect
          (while (and (traceforge-run-console-live-p) (< (float-time) limit))
            (accept-process-output nil 0.02)
            (when (and (not sent) (string-search "READY" (buffer-string)))
              (setq sent t)
              (goto-char (point-max))
              (insert "中文")
              (traceforge-run-console-send)))
        (when (traceforge-run-console-live-p) (traceforge-run-console-stop)))
      (message "%s" (buffer-string))
      (should-not reason)
      (should (integerp code))
      (cons code (buffer-string)))))

(defun tf-gr-run (ctx file &optional change)
  "依 CTX 準備 FILE，在準備後執行 CHANGE 模擬根設定檔消失。"
  (let ((source (file-name-directory (symbol-file 'traceforge-run-console-start 'defun)))
        (count 0))
    (tf-gr-with (lambda () (cl-incf count) t)
      (when change (funcall change))
      (let ((result (tf-gr-console (traceforge-run-console-prepare config source))))
        (should (= count (if (= 7 (car result)) 1 0)))
        result))))

(defun tf-gr-success (ctx file value)
  "寫入相依模組的 VALUE，執行 FILE 後核對輸出，回傳 daemon 識別碼。"
  (tf-gr-write (expand-file-name "core/src/main/java/core/Helper.java" (plist-get ctx :root))
               (format "package core; public class Helper { public static String value(){return \"%s\";} }" value))
  (pcase-let ((`(,code . ,output) (tf-gr-run ctx file)))
    (should (= 7 code))
    (should (string-search (concat value "BUILTDONEinitial中文") output))
    (should (string-match "DAEMON=\\([0-9]+\\)" output))
    (match-string 1 output)))

(defun tf-gr-denied (ctx file reason)
  "確認 CTX 下的 FILE 在建置階段以 REASON 失敗。"
  (pcase-let ((`(,code . ,output) (tf-gr-run ctx file)))
    (should (= 1 code))
    (should (string-search reason output))
    (should-not (string-search "READY" output))))

(defun tf-gr-changes (ctx file)
  "依序改變 CTX 的建置腳本，確認拒絕執行 FILE 的原因。"
  (let ((script (expand-file-name tf-gr-build (plist-get ctx :root))))
    (dolist (row '(("project(':app') { sourceSets.main.java.srcDirs=[] }" "找不到主要來源")
                   ("project(':core') { sourceSets.main.java.srcDir('../app/自訂') }" "多個專案")
                   ("tasks.register('traceForgePrepareMain')" "同名工作")
                   ("project(':app') { dependencies { runtimeOnly files('x;y.jar') } }" "分號")))
      (tf-gr-write script (concat tf-gr-live-script (car row)))
      (tf-gr-denied ctx file (cadr row)))
    (tf-gr-write script tf-gr-live-script)))

(defun tf-gr-parent (ctx file)
  "準備後移走設定檔，檢查是否執行了 CTX 上層的設定。"
  (let* ((root (plist-get ctx :root))
         (marker (expand-file-name "../trap" root))
         (settings (expand-file-name tf-gr-settings root)))
    (tf-gr-write (expand-file-name "../settings.gradle" root)
                 (concat "file('trap').text='bad'\nthrow new GradleException('" tf-gr-outside "')"))
    (let ((result (tf-gr-run ctx file (lambda () (delete-file settings)))))
      (should (= 1 (car result)))
      (should-not (file-exists-p marker))
      (should-not (string-search tf-gr-outside (cdr result)))
      (should (string-search "設定目錄" (cdr result))))))

(ert-deftest tf-gr-live ()
  (skip-unless (getenv tf-gr-test))
  (let* ((base (make-temp-file "TF-Gradle-Live-" t))
         (root (file-name-as-directory (expand-file-name tf-gr-project base)))
         (file (tf-gr-sample root))
         (ctx (tf-gr-context base root (getenv tf-gr-test)))
         (traceforge-run-gradle--idle 15000))
    (should (equal (tf-gr-success ctx file "初版") (tf-gr-success ctx file "新版")))
    (tf-gr-write file "package demo; !!!")
    (tf-gr-denied ctx file "compileJava")
    (tf-gr-write file tf-gr-program)
    (tf-gr-denied ctx (expand-file-name "app/src/test/java/demo/Test.java" root) "測試來源")
    (let ((module (tf-gr-write (expand-file-name "app/自訂/module-info.java" root) "module demo {}")))
      (tf-gr-denied ctx file "module-info.java")
      (delete-file module))
    (tf-gr-changes ctx file)
    (tf-gr-parent ctx file)))
