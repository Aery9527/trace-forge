;;; code-mereology-leaf: lisp/sd-leaf-maven-paths.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-maven-paths)

(defconst tf-mp-root "C:/TF sample/專案/" "合成工作台根目錄。")
(defconst tf-mp-uri "file:/C:/TF%20sample/%E5%B0%88%E6%A1%88/" "服務回報的模組前綴。")
(defconst tf-mp-repo "C:/TF sample/repo/" "合成儲存庫。")
(defconst tf-mp-app (concat tf-mp-root "app") "主模組。")
(defconst tf-mp-core (concat tf-mp-root "core") "直接相依。")
(defconst tf-mp-lib (concat tf-mp-root "lib") "間接相依。")
(defconst tf-mp-source (concat tf-mp-app "/src/main/java") "主要來源根。")
(defconst tf-mp-file (concat tf-mp-source "/demo/Main.java") "執行來源。")
(defconst tf-mp-output "/target/classes" "主要輸出。")
(defconst tf-mp-main (concat tf-mp-app tf-mp-output) "主模組輸出。")
(defconst tf-mp-io (concat tf-mp-repo "commons-io/commons-io/2.11.0/commons-io-2.11.0.jar") "編譯相依。")
(defconst tf-mp-log (concat tf-mp-repo "org/slf4j/slf4j-api/1.7.36/slf4j-api-1.7.36.jar") "執行相依。")
(defconst tf-mp-inject (concat tf-mp-repo "javax/inject/javax.inject/1/javax.inject-1.jar") "測試相依。")
(defconst tf-mp-lang
  (concat tf-mp-repo "org/apache/commons/commons-lang3/3.20.0/commons-lang3-3.20.0.jar") "外部提供。")
(defconst tf-mp-entries :org.eclipse.jdt.ls.core.classpathEntries "JDT LS 類別路徑設定。")
(defconst tf-mp-out :org.eclipse.jdt.ls.core.outputPath "JDT LS 輸出設定。")

(defun tf-mp-target (&optional file)
  "建立選定 FILE 的執行範圍。"
  (list :root tf-mp-root :repository tf-mp-repo :file (or file tf-mp-file)))

(defun tf-mp-source-entry (path &optional test)
  "建立來源 PATH，TEST 為真時改用測試輸出。"
  (list :kind 3 :path path :output (if test (concat tf-mp-app "/target/test-classes") tf-mp-main)
        :attributes (if test (list :test "true") (list :optional "true"))))

(defun tf-mp-entry (kind path scope)
  "建立 KIND 類型的 PATH 與 SCOPE。"
  (list :kind kind :path path :attributes (list :maven.scope scope)))

(defun tf-mp-model (&optional lib)
  "依雙模組試驗保留參與判斷的欄位。LIB 為真時採用三模組試驗的間接相依。"
  (let ((log (tf-mp-entry 1 tf-mp-log "runtime")))
    (plist-put log :attributes (plist-put (plist-get log :attributes) :test "true"))
    (list :projects (vconcat (vector (concat tf-mp-uri "app/") (concat tf-mp-uri "core/"))
                             (and lib (vector (concat tf-mp-uri "lib/"))))
          :runtime (list :projectRoot (concat tf-mp-uri "app")
                         :classpaths (vconcat (vector tf-mp-main tf-mp-io tf-mp-log tf-mp-lang
                                                       (concat tf-mp-core tf-mp-output))
                                             (and lib (vector (concat tf-mp-lib tf-mp-output))))
                         :modulepaths [])
          :settings
          (list tf-mp-out tf-mp-main tf-mp-entries
                (vconcat
                 (vector (tf-mp-source-entry tf-mp-source)
                         (tf-mp-source-entry (concat tf-mp-app "/src/main/resources"))
                         (tf-mp-source-entry (concat tf-mp-app "/src/test/java") t)
                         (tf-mp-source-entry (concat tf-mp-app "/src/test/resources") t)
                         (list :kind 3 :path (concat tf-mp-app "/target/generated-sources/annotations"))
                         (tf-mp-entry 1 tf-mp-io "compile") log
                         (tf-mp-entry 1 tf-mp-inject "test") (tf-mp-entry 1 tf-mp-lang "provided")
                         (tf-mp-entry 2 "\\core" "compile"))
                 (and lib (vector (tf-mp-entry 2 "\\lib" "compile"))))))))

(defun tf-mp-paths (model)
  "取得 MODEL 的執行清單。"
  (plist-get (plist-get model :runtime) :classpaths))

(defun tf-mp-add (model entry)
  "在 MODEL 設定末端加入 ENTRY。"
  (let ((settings (plist-get model :settings)))
    (plist-put settings tf-mp-entries (vconcat (plist-get settings tf-mp-entries) (vector entry)))))

(defun tf-mp-check (model &optional target)
  "以 TARGET 或預設範圍判斷 MODEL。"
  (traceforge-maven-paths-resolve (or target (tf-mp-target)) model))

(ert-deftest tf-mp-samples ()
  "雙模組與三模組均保留原順序、間接相依、帶測試旗標的執行相依，排除外部提供與測試套件。"
  (dolist (lib '(nil t))
    (let* ((model (tf-mp-model lib))
           (before (copy-tree model t))
           (modules (append (list tf-mp-app tf-mp-core) (when lib (list tf-mp-lib))))
           (paths (append (list tf-mp-main tf-mp-io tf-mp-log (concat tf-mp-core tf-mp-output))
                          (when lib (list (concat tf-mp-lib tf-mp-output)))))
           (actual (tf-mp-check model)))
      (should (equal actual (list :modules modules :classpath paths :source tf-mp-source :output tf-mp-main)))
      (should (equal before model)))))

(ert-deftest tf-mp-local ()
  "接受本機 URI、空白、中文與編碼的百分號，不因未引用的外部模組、測試模組或名稱差異誤判。"
  (let* ((model (tf-mp-model))
         (core (concat tf-mp-root "other%"))
         (uri "file:///c:/TF%20sample/%E5%B0%88%E6%A1%88/OTHER%25/"))
    (plist-put model :projects (vector "file:/C:/extra/" uri (concat tf-mp-uri "app")))
    (aset (tf-mp-paths model) 4 (concat core tf-mp-output))
    (aset (tf-mp-paths model) 1 (subst-char-in-string ?/ ?\\ (downcase tf-mp-io)))
    (tf-mp-add model (tf-mp-entry 2 "\\tests" "test"))
    (let ((actual (tf-mp-check model)))
      (should (equal (plist-get actual :modules) (list tf-mp-app core)))
      (should (equal (nth 1 (plist-get actual :classpath)) (downcase tf-mp-io))))))

(ert-deftest tf-mp-depth ()
  "不論主要來源順序，均取最深的目錄，重複最深者則拒絕。"
  (dolist (first '(nil t))
    (let* ((model (tf-mp-model))
           (entries (plist-get (plist-get model :settings) tf-mp-entries))
           (shallow (tf-mp-source-entry (concat tf-mp-app "/src"))))
      (when first (aset entries 0 shallow))
      (tf-mp-add model (if first (tf-mp-source-entry tf-mp-source) shallow))
      (should (equal tf-mp-source (plist-get (tf-mp-check model) :source)))
      (tf-mp-add model (tf-mp-source-entry tf-mp-source))
      (should-error (tf-mp-check model) :type 'user-error))))

(ert-deftest tf-mp-sources ()
  "不允許測試、相似前綴、其他模組或越界的來源。"
  (dolist (file (list (concat tf-mp-app "/src/test/java/Main.java")
                      (concat tf-mp-source "2/Main.java") (concat tf-mp-core "/Main.java")
                      (concat tf-mp-source "/../Main.java") "C:/other/Main.java"))
    (should-error (tf-mp-check (tf-mp-model) (tf-mp-target file)) :type 'user-error)))

(ert-deftest tf-mp-runtime ()
  "模組路徑、未知輸出、缺少主輸出、重複項目或測試套件不得執行。"
  (let ((model (tf-mp-model)))
    (plist-put (plist-get model :runtime) :modulepaths ["C:/modules"])
    (should-error (tf-mp-check model) :type 'user-error))
  (dolist (item (list (concat tf-mp-core "/bin") (concat tf-mp-root "other" tf-mp-output)
                      (downcase tf-mp-main) tf-mp-inject (concat tf-mp-repo "unknown.jar")))
    (let ((model (tf-mp-model)))
      (aset (tf-mp-paths model) 4 item)
      (should-error (tf-mp-check model) :type 'user-error)))
  (let ((model (tf-mp-model)))
    (aset (tf-mp-paths model) 0 (concat tf-mp-repo "missing.jar"))
    (tf-mp-add model (tf-mp-entry 1 (aref (tf-mp-paths model) 0) "compile"))
    (should-error (tf-mp-check model) :type 'user-error)))

(ert-deftest tf-mp-scopes ()
  "未支援、缺漏、矛盾的套件範圍，或無法對應的模組數量均中止。"
  (dolist (scope '("test" "system" "unknown" nil))
    (let ((model (tf-mp-model)))
      (aset (tf-mp-paths model) 1 (concat tf-mp-repo "extra.jar"))
      (tf-mp-add model (tf-mp-entry 1 (aref (tf-mp-paths model) 1) scope))
      (should-error (tf-mp-check model) :type 'user-error)))
  (let ((model (tf-mp-model)))
    (tf-mp-add model (tf-mp-entry 1 (downcase tf-mp-io) "provided"))
    (should-error (tf-mp-check model) :type 'user-error))
  (dolist (scope '("provided" "unknown" nil "compile" "runtime"))
    (let ((model (tf-mp-model)))
      (tf-mp-add model (tf-mp-entry 2 "\\different" scope))
      (should-error (tf-mp-check model) :type 'user-error))))

(ert-deftest tf-mp-unsafe ()
  "完整字串即使可對應，也不能引入越界、歧義或無法組成類別路徑的項目。"
  (dolist (suffix '("../other.jar" "a;b.jar" "a/*.jar" "a?.jar" "a:.jar" "a//b.jar" "./a.jar"
                    "a /b.jar" "a./b.jar" "a\nb.jar" "bad.zip"))
    (let ((model (tf-mp-model)) (path (concat tf-mp-repo suffix)))
      (aset (tf-mp-paths model) 1 path)
      (tf-mp-add model (tf-mp-entry 1 path "compile"))
      (should-error (tf-mp-check model) :type 'user-error)))
  (dolist (path '("a.jar" "C:/TF sample/repo2/a.jar" "//host/share/a.jar" "C:/other/a.jar"))
    (let ((model (tf-mp-model)))
      (aset (tf-mp-paths model) 1 path)
      (tf-mp-add model (tf-mp-entry 1 path "compile"))
      (should-error (tf-mp-check model) :type 'user-error))))

(ert-deftest tf-mp-projects ()
  "模組清單須涵蓋主模組與相依輸出，不能以越界路徑或非法 URI 代替。"
  (dolist (uri '("file://host/share/core" "file:/C:/bad%/core" "file:/C:/bad%ff/core"
                 "file:/C:/other/core/" "https://host/core/" "file:/C:/TF%20sample/專案/%2e%2e/core"))
    (let ((model (tf-mp-model)))
      (aset (plist-get model :projects) 1 uri)
      (should-error (tf-mp-check model) :type 'user-error)))
  (let ((model (tf-mp-model)))
    (aset (plist-get model :projects) 1 "file:/C:/other/core/")
    (aset (tf-mp-paths model) 4 "C:/other/core/target/classes")
    (should-error (tf-mp-check model) :type 'user-error)))

(ert-deftest tf-mp-single ()
  "單一模組無額外相依，工作台根目錄本身也是模組。"
  (let ((model (tf-mp-model)) (target (tf-mp-target)))
    (plist-put target :root tf-mp-app)
    (plist-put model :projects (vector (concat tf-mp-uri "app/")))
    (plist-put (plist-get model :runtime) :classpaths (vector tf-mp-main))
    (plist-put (plist-get model :settings) tf-mp-entries (vector (tf-mp-source-entry tf-mp-source)))
    (should (equal (tf-mp-check model target)
                   (list :modules (list tf-mp-app) :classpath (list tf-mp-main)
                         :source tf-mp-source :output tf-mp-main)))))

(ert-deftest tf-mp-missing ()
  "主輸出或設定歸屬不符，不可改用其他模組或自訂輸出。"
  (let ((model (tf-mp-model)))
    (plist-put (plist-get model :settings) tf-mp-out (concat tf-mp-app "/bin"))
    (should-error (tf-mp-check model) :type 'user-error))
  (let ((model (tf-mp-model)))
    (plist-put (plist-get model :runtime) :projectRoot (concat tf-mp-uri "core"))
    (should-error (tf-mp-check model) :type 'user-error))
  (let ((model (tf-mp-model)))
    (plist-put (plist-get model :runtime) :classpaths (vector tf-mp-main tf-mp-io))
    (should-error (tf-mp-check model) :type 'user-error)))

(ert-deftest tf-mp-shape ()
  "缺少必要欄位、型別不符、空的模組或執行清單時明確拒絕。"
  (dolist (path '((:projects) (:settings) (:runtime) (:runtime :classpaths)
                  (:runtime :modulepaths) (:runtime :projectRoot)
                  (:settings :org.eclipse.jdt.ls.core.outputPath)
                  (:settings :org.eclipse.jdt.ls.core.classpathEntries)))
    (dolist (value '(nil 1 ""))
      (let ((model (tf-mp-model)))
        (if (cdr path)
            (plist-put (plist-get model (car path)) (cadr path) value)
          (plist-put model (car path) value))
        (should-error (tf-mp-check model) :type 'user-error))))
  (let ((model (tf-mp-model)))
    (plist-put (plist-get model :runtime) :classpaths [])
    (should-error (tf-mp-check model) :type 'user-error))
  (let ((model (tf-mp-model)))
    (plist-put model :projects [])
    (should-error (tf-mp-check model) :type 'user-error)))

(ert-deftest tf-mp-isolation ()
  "只用現有資料，不查檔、不建立行程、不載入其他模組。"
  (let ((model (tf-mp-model))
        (deny (lambda (&rest _) (error "路徑判斷不應存取外部資料"))))
    (cl-letf (((symbol-function 'file-exists-p) deny)
              ((symbol-function 'file-attributes) deny)
              ((symbol-function 'insert-file-contents) deny)
              ((symbol-function 'make-process) deny)
              ((symbol-function 'call-process) deny))
      (let ((before features))
        (should (tf-mp-check model))
        (should (eq before features))))))

(ert-deftest tf-mp-inner ()
  "更深的測試、缺少輸出或自訂輸出目錄不可退回外層來源。"
  (let ((nested (concat tf-mp-source "/demo")))
    (dolist (entry (list (tf-mp-source-entry nested t)
                         (list :kind 3 :path nested)
                         (list :kind 3 :path nested :output (concat tf-mp-app "/other"))
                         (list :kind 3 :path nested :output tf-mp-main :attributes "invalid")))
      (let ((model (tf-mp-model)))
        (tf-mp-add model entry)
        (should-error (tf-mp-check model) :type 'user-error)))))

(ert-deftest tf-mp-optional-attributes ()
  "來源有主輸出且未附屬性時可用。"
  (let* ((model (tf-mp-model))
         (entries (plist-get (plist-get model :settings) tf-mp-entries)))
    (aset entries 0 (list :kind 3 :path tf-mp-source :output tf-mp-main))
    (should (equal tf-mp-source (plist-get (tf-mp-check model) :source)))))

(ert-deftest tf-mp-trailing ()
  "JAR 與來源檔不可帶有目錄結尾。"
  (dolist (slash '("/" "\\"))
    (let ((model (tf-mp-model)))
      (aset (tf-mp-paths model) 1 (concat tf-mp-io slash))
      (should-error (tf-mp-check model) :type 'user-error))
    (should-error (tf-mp-check (tf-mp-model) (tf-mp-target (concat tf-mp-file slash))) :type 'user-error)))

(defun tf-mp-rejected (model file part)
  "由 MODEL 核對 FILE，拒絕原因須包含 PART。"
  (let ((reason (should-error (tf-mp-check model (tf-mp-target file)) :type 'user-error)))
    (should (string-search part (error-message-string reason)))))

(ert-deftest tf-mp-standard ()
  "標準主要來源不分大小寫，以服務提供的拼法交付。"
  (let* ((model (tf-mp-model))
         (entries (plist-get (plist-get model :settings) tf-mp-entries)))
    (aset entries 0 (tf-mp-source-entry (upcase tf-mp-source)))
    (should (equal (upcase tf-mp-source) (plist-get (tf-mp-check model) :source)))))

(ert-deftest tf-mp-resources ()
  "即使資源目錄和主要來源共用輸出，也不可用同名資源檔啟動。"
  (let ((file (concat tf-mp-app "/src/main/resources/demo/Main.java")))
    (tf-mp-rejected (tf-mp-model) file "來源位置")))

(ert-deftest tf-mp-custom ()
  "已回報的自訂來源和看似標準位置的同前綴目錄也不支援。"
  (dolist (folder '("/source" "/src/main/java2" "/src/main/java/demo"))
    (let ((model (tf-mp-model)) (path (concat tf-mp-app folder)))
      (tf-mp-add model (tf-mp-source-entry path))
      (tf-mp-rejected model (concat path "/Main.java") "來源位置"))))

(ert-deftest tf-mp-precedence ()
  "執行清單不得讓其他模組或 JAR 排在主輸出之前。"
  (dolist (index '(1 4))
    (let* ((model (tf-mp-model)) (paths (tf-mp-paths model)))
      (aset paths 0 (aref paths index))
      (aset paths index tf-mp-main)
      (tf-mp-rejected model tf-mp-file "第一項"))))

(defun tf-mp-run ()
  "在 Windows 原生視窗執行 Maven 執行路徑測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-mp-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-mp-run 95)
