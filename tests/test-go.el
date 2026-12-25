;;; code-mereology-leaf: lisp/sd-leaf-test-go.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'go-mode)
(require 'traceforge-test-go)

(defconst tf-tg-name "示範_test.go")
(defconst tf-tg-first "TestOne")
(defconst tf-tg-second "Test二")
(defconst tf-tg-header "package sample\n")
(defconst tf-tg-one "func TestOne(t *testing.T) { t.Run(\"內層\", func(t *testing.T) {}) }\n")
(defconst tf-tg-two "func Test二(t *testing.T) {}\n")
(defconst tf-tg-both (concat tf-tg-header tf-tg-one tf-tg-two))
(defconst tf-tg-none "沒有")
(defconst tf-tg-mode "go-mode")
(defconst tf-tg-suffix "_test.go")
(defconst tf-tg-temp "GOTMPDIR=")
(defconst tf-tg-go "TRACEFORGE_GO")
(defconst tf-tg-pkg "server")
(defconst tf-tg-build "go-build123456")
(defconst tf-tg-block "b001")
(defconst tf-tg-exe "sample.test.exe")
(defconst tf-tg-long 30000)
(defvar tf-tg-root)
(defvar tf-tg-file)
(defvar traceforge-test-go--directory)
(defvar traceforge-test-go--pending)

(defun tf-tg-write (path &optional text)
  "將 TEXT 寫到測試用 PATH，預設建立空檔。"
  (make-directory (file-name-directory path) t)
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region (or text "") nil path nil 'silent))
  path)

(defun tf-tg-store (text)
  "更新分頁及磁碟的 TEXT，模擬已儲存的編輯。"
  (erase-buffer)
  (insert text)
  (tf-tg-write tf-tg-file text)
  (set-visited-file-modtime)
  (set-buffer-modified-p nil)
  (goto-char (point-min)))

(defmacro tf-tg (&rest body)
  "在獨立的虛擬工具、Go 分頁與暫存目錄執行 BODY。"
  (declare (indent 0))
  `(let* ((process-environment (copy-sequence process-environment))
          (temporary-file-directory (file-name-as-directory (make-temp-file "TF-GoTest-" t)))
          (tf-tg-root (expand-file-name "專案 甲" temporary-file-directory))
          (tf-tg-file (expand-file-name tf-tg-name (expand-file-name tf-tg-pkg tf-tg-root)))
          (kill-emacs-hook nil)
          (traceforge-test-go--directory nil)
          (traceforge-test-go--pending nil))
     (tf-tg-write (expand-file-name "go.mod" tf-tg-root))
     (make-directory (expand-file-name "工具/src" temporary-file-directory) t)
     (tf-tg-write (expand-file-name "工具/pkg/tool/windows_amd64/compile.exe" temporary-file-directory))
     (setenv tf-tg-go (tf-tg-write (expand-file-name "工具/bin/go.exe" temporary-file-directory)))
     (with-temp-buffer
       (setq buffer-file-name tf-tg-file)
       (go-mode)
       (tf-tg-store tf-tg-both)
       (should (eq (get-file-buffer tf-tg-file) (current-buffer)))
       (should (verify-visited-file-modtime (current-buffer)))
       (unwind-protect (progn ,@body)
         (set-buffer-modified-p nil)))))

(defun tf-tg-choice (&optional name)
  "以 NAME 指定單項，省略表示整檔。"
  (list :file tf-tg-file :test name))

(defun tf-tg-config (&optional name)
  "以目前專案及可選的 NAME 建立設定。"
  (traceforge-test-go-configuration tf-tg-root (tf-tg-choice name)))

(defun tf-tg-args (pattern)
  "指定 PATTERN 的完整工具引數。"
  (list "test" "-json" "-count=1" "-run" pattern "."))

(defun tf-tg-folder (cfg)
  "從 CFG 環境取得本次專用目錄。"
  (let ((field (seq-find (lambda (s) (string-prefix-p tf-tg-temp s)) (plist-get cfg :environment))))
    (should field)
    (expand-file-name (substring field (length tf-tg-temp)))))

(defun tf-tg-clean (cfg)
  "要求清理 CFG 的執行產物。"
  (funcall (plist-get cfg :cleanup)))

(defmacro tf-tg-error (reason form)
  "確認 FORM 回報 REASON，且未配發暫存目錄。"
  `(let ((before (directory-files temporary-file-directory))
         (failure (should-error ,form :type 'user-error)))
     (should (string-search ,reason (error-message-string failure)))
     (should (equal before (directory-files temporary-file-directory)))
     (should-not traceforge-test-go--directory)))

(ert-deftest tf-tg-range ()
  (tf-tg
    (let* ((start (1+ (length tf-tg-header)))
           (end (+ start (length tf-tg-one) -2)))
      (dolist (pos (list start (1+ start) (1- end) end))
        (goto-char pos)
        (should (equal (traceforge-test-go-select) (tf-tg-choice tf-tg-first))))
      (dolist (pos (list (1- start) (1+ end)))
        (goto-char pos)
        (should (equal (traceforge-test-go-select) (tf-tg-choice))))
      (search-forward tf-tg-second)
      (should (equal (traceforge-test-go-select) (tf-tg-choice tf-tg-second)))
      (should-not (eq (traceforge-test-go-select) (traceforge-test-go-select))))))

(ert-deftest tf-tg-state ()
  (tf-tg
    (insert "// 尚未儲存\n")
    (search-forward "內層")
    (let ((pos (point)))
      (narrow-to-region (1- pos) (1+ pos))
      (set-mark (point-min))
      (setq mark-active t)
      (string-match "\\(字\\)" "文字")
      (let ((data (match-data)))
        (should (equal (traceforge-test-go-select) (tf-tg-choice tf-tg-first)))
        (should (equal data (match-data)))
        (should (equal (list (point-min) (point-max) (point) (mark) mark-active (buffer-modified-p))
                       (list (1- pos) (1+ pos) pos (1- pos) t t)))))))

(defconst tf-tg-other
  (concat "func TestMain(m *testing.M) {}\nfunc helper() {}\nfunc BenchmarkA() {}\n"
          "func FuzzA() {}\nfunc ExampleA() {}\nfunc Testé() {}\nfunc Testing() {}\n"
          "func testX() {}\nfunc (r R) TestMethod() {}\nfunc TestGen[T any](t T) {}\n"))

(ert-deftest tf-tg-other ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-other tf-tg-two))
    (while (search-forward "{}" nil t)
      (backward-char)
      (should (equal (traceforge-test-go-select)
                     (tf-tg-choice (and (= (point) (- (point-max) 2)) tf-tg-second))))
      (forward-char))))

(ert-deftest tf-tg-zero ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-other))
    (tf-tg-error tf-tg-none (traceforge-test-go-select))))

(ert-deftest tf-tg-syntax ()
  (tf-tg
    (tf-tg-store
     (concat tf-tg-header "// func TestLine() {}\n/* func TestBlock() {} */\n"
             "var s = \"func TestQuote() {}\"\nvar b = `\nfunc TestRaw() {}\n`\n"
             "func /*名*/ Test_a(\n t *testing.T,\n) /*體*/ {\n"
             "  _ = '}' ; _ = `}` ; _ = \"}\" /* } */\n  t.Log(123)\n}\n"))
    (search-forward "123")
    (should (equal (traceforge-test-go-select) (tf-tg-choice "Test_a")))
    (should (equal (plist-get (tf-tg-config) :arguments) (tf-tg-args "^Test_a$")))))

(ert-deftest tf-tg-broken ()
  (tf-tg
    (dolist (tail '("func TestBad(t *testing.T) {" "func TestBad(" "func TestBad()"))
      (tf-tg-store (concat tf-tg-header tail))
      (tf-tg-error tf-tg-none (traceforge-test-go-select)))))

(ert-deftest tf-tg-names ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-other
                         "func Test() {}\nfunc Test1() {}\nfunc Test_a() {}\nfunc Test中文() {}\n"))
    (should (equal (plist-get (tf-tg-config) :arguments)
                   (tf-tg-args "^Test$|^Test1$|^Test_a$|^Test中文$")))))

(ert-deftest tf-tg-reject-path ()
  (tf-tg
    (dolist (path (list "a.go" "a_TEST.go" "_a_test.go" ".a_test.go"))
      (let ((buffer-file-name (expand-file-name path tf-tg-root)))
        (tf-tg-error tf-tg-suffix (traceforge-test-go-select))))
    (dolist (buffer-file-name '(nil "a_test.go" "//server/share/a_test.go" "/ssh:host:/a_test.go"))
      (tf-tg-error "本機" (traceforge-test-go-select)))))

(ert-deftest tf-tg-mode ()
  (tf-tg
    (fundamental-mode)
    (tf-tg-error tf-tg-mode (traceforge-test-go-select))
    (tf-tg-error tf-tg-mode (tf-tg-config))))

(ert-deftest tf-tg-config ()
  (tf-tg
    (let* ((env (copy-sequence process-environment))
           (context (traceforge-run-go-context tf-tg-root tf-tg-file))
           (cfg (tf-tg-config))
           (dir (tf-tg-folder cfg)))
      (should (equal (plist-get cfg :name) tf-tg-name))
      (should (equal (plist-get cfg :arguments) (tf-tg-args "^TestOne$|^Test二$")))
      (should (equal (plist-get cfg :directory) (file-name-directory tf-tg-file)))
      (should (equal (plist-get cfg :program) (getenv tf-tg-go)))
      (should (equal (sort (copy-sequence (plist-get cfg :environment)) #'string<)
                     (sort (cons (concat tf-tg-temp (subst-char-in-string ?/ ?\\ dir))
                                 (plist-get context :environment)) #'string<)))
      (should (equal env process-environment))
      (should (file-directory-p dir))
      (should (file-in-directory-p dir temporary-file-directory))
      (should-not (file-in-directory-p dir tf-tg-root)))))

(ert-deftest tf-tg-rerun ()
  (tf-tg
    (search-forward tf-tg-first)
    (let ((choice (traceforge-test-go-select)))
      (tf-tg-store (concat tf-tg-header tf-tg-two tf-tg-one))
      (search-forward tf-tg-second)
      (narrow-to-region (point-min) (point))
      (let ((cfg (traceforge-test-go-configuration tf-tg-root choice)))
        (should (equal (plist-get cfg :name) "TestOne in server"))
        (should (equal (plist-get cfg :arguments) (tf-tg-args "^TestOne$")))
        (should (equal choice (tf-tg-choice tf-tg-first)))
        (should (buffer-narrowed-p))
        (should (= (point) (point-max)))
        (should-not (buffer-modified-p))))))

(ert-deftest tf-tg-refresh ()
  (tf-tg
    (let ((choice (traceforge-test-go-select)))
      (tf-tg-store (concat tf-tg-header tf-tg-two))
      (search-forward tf-tg-second)
      (should (equal (plist-get (traceforge-test-go-configuration tf-tg-root choice) :arguments)
                     (tf-tg-args "^Test二$"))))))

(ert-deftest tf-tg-removed ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-two))
    (tf-tg-error tf-tg-first (tf-tg-config tf-tg-first))))

(ert-deftest tf-tg-empty ()
  (tf-tg
    (tf-tg-store tf-tg-header)
    (tf-tg-error tf-tg-none (tf-tg-config))))

(ert-deftest tf-tg-closed ()
  (tf-tg
    (setq buffer-file-name nil)
    (tf-tg-error "開啟" (tf-tg-config))))

(ert-deftest tf-tg-unsaved ()
  (tf-tg
    (insert "// 編輯中\n")
    (tf-tg-error "儲存" (tf-tg-config))))

(ert-deftest tf-tg-external ()
  (tf-tg
    (set-file-times tf-tg-file (time-subtract (current-time) 60))
    (should-not (verify-visited-file-modtime (current-buffer)))
    (tf-tg-error "磁碟" (tf-tg-config))))

(ert-deftest tf-tg-no-tool ()
  (tf-tg
    (setenv tf-tg-go "go.exe")
    (tf-tg-error tf-tg-go (tf-tg-config))))

(defun tf-tg-large (size)
  "寫入名稱樣式佔 SIZE 個 UTF-8 位元組的測試，回傳預期樣式。"
  (let* ((prefix "Test中")
         (count (- size (string-bytes (encode-coding-string prefix 'utf-8-unix)) 2))
         (name (concat prefix (make-string count ?A))))
    (tf-tg-store (concat tf-tg-header "func " name "() {}\n"))
    (concat "^" name "$")))

(ert-deftest tf-tg-limit ()
  (tf-tg
    (let ((pattern (tf-tg-large tf-tg-long)))
      (should (equal (plist-get (tf-tg-config) :arguments) (tf-tg-args pattern))))))

(ert-deftest tf-tg-over ()
  (tf-tg
    (tf-tg-large (1+ tf-tg-long))
    (setenv tf-tg-go "go.exe")
    (tf-tg-error "單項" (tf-tg-config))))

(defun tf-tg-dest (cfg)
  "指定 CFG 的模擬建置目錄。"
  (expand-file-name tf-tg-block (expand-file-name tf-tg-build (tf-tg-folder cfg))))

(defun tf-tg-product (cfg)
  "模擬 CFG 因停止而殘留的測試執行檔。"
  (tf-tg-write (expand-file-name tf-tg-exe (tf-tg-dest cfg))))

(ert-deftest tf-tg-independent ()
  (tf-tg
    (let* ((a (tf-tg-config)) (b (tf-tg-config))
           (one (tf-tg-folder a)) (two (tf-tg-folder b))
           (parent (file-name-directory one))
           (keep (tf-tg-product b)))
      (should-not (equal one two))
      (should (equal parent (file-name-directory two)))
      (tf-tg-product a)
      (tf-tg-write (expand-file-name "_pkg_.a" (tf-tg-dest a)))
      (tf-tg-clean a)
      (tf-tg-clean a)
      (should-not (file-exists-p one))
      (should (file-regular-p keep))
      (tf-tg-clean b)
      (run-hooks 'kill-emacs-hook)
      (should-not (file-exists-p parent)))))

(ert-deftest tf-tg-keep ()
  (tf-tg
    (let* ((cfg (tf-tg-config)) (root (tf-tg-folder cfg))
           (product (tf-tg-product cfg))
           (kept (mapcar (lambda (path) (tf-tg-write (expand-file-name path root)))
                         '("keep.txt" "TestOne123/001/data" "go-build123456/keep"
                           "go-build123456/b001/deep/data" "go-build123456/b42x/obj"
                           "go-buildA/b001/data" "go-build123456/b/obj"))))
      (tf-tg-clean cfg)
      (should-not (file-exists-p product))
      (should-not traceforge-test-go--pending)
      (run-hooks 'kill-emacs-hook)
      (should (seq-every-p #'file-regular-p kept)))))

(defun tf-tg-junction (link target)
  "建立僅指向測試專用 TARGET 的接合點 LINK。"
  (make-directory (file-name-directory link) t)
  (setenv "TF_JUNCTION" link)
  (setenv "TF_TARGET" target)
  (should (equal 0 (call-process (getenv "TRACEFORGE_SHELL") nil nil nil
                                 "-NoProfile" "-NonInteractive" "-Command"
                                 "New-Item -ItemType Junction -Path $env:TF_JUNCTION -Target $env:TF_TARGET"))))

(defun tf-tg-check-link (outer)
  "OUTER 為真時置換建置根目錄，否則置換第二層。"
  (let* ((cfg (tf-tg-config)) (dir (tf-tg-folder cfg))
         (link (if outer (expand-file-name tf-tg-build dir) (tf-tg-dest cfg)))
         (target (expand-file-name "另一個目錄" temporary-file-directory))
         (keep (tf-tg-write (expand-file-name tf-tg-exe
                                               (if outer (expand-file-name tf-tg-block target) target)))))
    (tf-tg-junction link target)
    (should (file-directory-p link))
    (tf-tg-clean cfg)
    (should (file-regular-p keep))
    (should-not (file-exists-p dir))))

(ert-deftest tf-tg-build-link () (tf-tg (tf-tg-check-link t)))
(ert-deftest tf-tg-block-link () (tf-tg (tf-tg-check-link nil)))

(ert-deftest tf-tg-busy ()
  (tf-tg
    (let* ((cfg (tf-tg-config)) (product (tf-tg-product cfg))
           (original (symbol-function 'delete-file)))
      (cl-letf (((symbol-function 'delete-file)
                 (lambda (path &rest args)
                   (if (equal path product) (signal 'file-error '("占用中"))
                     (apply original path args)))))
        (tf-tg-clean cfg))
      (should (file-exists-p product))
      (should (file-directory-p (tf-tg-folder (tf-tg-config))))
      (should-not (file-exists-p (tf-tg-folder cfg))))))

(ert-deftest tf-tg-exit ()
  (tf-tg
    (let* ((cfg (tf-tg-config)) (product (tf-tg-product cfg)) stopped)
      (cl-letf (((symbol-function 'delete-directory)
                 (lambda (&rest _) (signal 'file-error '("Removing directory" "Permission denied"))))
                ((symbol-function 'directory-files)
                 (lambda (&rest _) (ert-fail "不得進入狀態不明的目錄"))))
        (tf-tg-clean cfg))
      (add-hook 'kill-emacs-hook (lambda () (setq stopped (file-exists-p product))))
      (run-hooks 'kill-emacs-hook)
      (should stopped)
      (should-not (file-exists-p (tf-tg-folder cfg))))))

(ert-deftest tf-tg-position ()
  (tf-tg
    (let ((start (1+ (length tf-tg-header))))
      (should (= start (traceforge-test-go-position tf-tg-first)))
      (should (= start (traceforge-test-go-position (concat tf-tg-first "/甲/乙"))))
      (should (= (+ start (length tf-tg-one)) (traceforge-test-go-position tf-tg-second))))))

(ert-deftest tf-tg-position-edited ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-two tf-tg-one))
    (insert "// func TestOne() {}\n")
    (let ((expected (+ (point) (length tf-tg-header) (length tf-tg-two))))
      (search-forward tf-tg-second)
      (let ((pos (point)))
        (narrow-to-region (1- pos) (1+ pos))
        (set-mark (point-min))
        (setq mark-active t)
        (string-match "字" "文字")
        (let ((data (match-data)))
          (should (= expected (traceforge-test-go-position tf-tg-first)))
          (should (equal data (match-data)))
          (should (equal (list (point-min) (point-max) (point) (mark) mark-active (buffer-modified-p))
                         (list (1- pos) (1+ pos) pos (1- pos) t t))))))))

(ert-deftest tf-tg-position-unknown ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-other tf-tg-two))
    (dolist (name (list nil 1 "" "/x" "TestMain" "TestMethod" tf-tg-first "test二" "Test二級" "Test.*"))
      (should-error (traceforge-test-go-position name) :type 'user-error))))

(ert-deftest tf-tg-position-duplicate ()
  (tf-tg
    (insert tf-tg-one)
    (should-error (traceforge-test-go-position tf-tg-first) :type 'user-error)
    (should (integerp (traceforge-test-go-position tf-tg-second)))))

(ert-deftest tf-tg-position-file ()
  (tf-tg
    (let ((buffer-file-name (expand-file-name "main.go" tf-tg-root)))
      (should-error (traceforge-test-go-position tf-tg-first) :type 'user-error))
    (let ((major-mode 'fundamental-mode))
      (should-error (traceforge-test-go-position tf-tg-first) :type 'user-error))))

(defun tf-tg-preview (&optional name)
  "預檢 NAME 或整檔，核對環境、暫存目錄與清理佇列不變。"
  (let* ((before (directory-files temporary-file-directory))
         (environment (copy-sequence process-environment))
         (dir (expand-file-name "待清理" temporary-file-directory))
         (traceforge-test-go--pending (list dir))
         (choice (tf-tg-choice name)))
    (unwind-protect
        (traceforge-test-go-preview tf-tg-root choice)
      (should (equal choice (tf-tg-choice name)))
      (should (equal before (directory-files temporary-file-directory)))
      (should-not traceforge-test-go--directory)
      (should (equal traceforge-test-go--pending (list dir)))
      (should (equal environment process-environment)))))

(ert-deftest tf-tg-preview ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-one))
    (goto-char (point-max))
    (insert tf-tg-two)
    (let ((single (tf-tg-preview tf-tg-second)) (whole (tf-tg-preview)))
      (should (buffer-modified-p))
      (should (equal single (concat tf-tg-second " in " tf-tg-pkg)))
      (should (equal whole tf-tg-name))
      (tf-tg-store tf-tg-both)
      (should (equal single (plist-get (tf-tg-config tf-tg-second) :name)))
      (should (equal whole (plist-get (tf-tg-config) :name))))))

(ert-deftest tf-tg-preview-external ()
  (tf-tg
    (set-file-times tf-tg-file (time-subtract (current-time) 60))
    (should-not (verify-visited-file-modtime (current-buffer)))
    (should (equal (tf-tg-preview) tf-tg-name))
    (tf-tg-error "磁碟" (tf-tg-config))))

(ert-deftest tf-tg-preview-closed ()
  (tf-tg
    (setq buffer-file-name nil)
    (tf-tg-error "開啟" (tf-tg-preview))))

(ert-deftest tf-tg-preview-mode ()
  (tf-tg
    (let ((major-mode 'fundamental-mode))
      (tf-tg-error tf-tg-mode (tf-tg-preview)))))

(ert-deftest tf-tg-preview-removed ()
  (tf-tg
    (tf-tg-store (concat tf-tg-header tf-tg-two))
    (tf-tg-error tf-tg-first (tf-tg-preview tf-tg-first))))

(ert-deftest tf-tg-preview-over ()
  (tf-tg
    (tf-tg-large (1+ tf-tg-long))
    (tf-tg-error "過長" (tf-tg-preview))))

(ert-deftest tf-tg-preview-tool ()
  (tf-tg
    (setenv tf-tg-go "go.exe")
    (tf-tg-error tf-tg-go (tf-tg-preview))))

(ert-deftest tf-tg-label ()
  (tf-tg
    (dolist (name (list tf-tg-second nil))
      (let ((choice (tf-tg-choice name)))
        (should (equal (traceforge-test-go-label choice) (tf-tg-preview name)))
        (should (equal choice (tf-tg-choice name)))))))

(ert-deftest tf-tg-label-offline ()
  (tf-tg
    (let ((single (tf-tg-choice tf-tg-second)) (whole (tf-tg-choice)))
      (delete-file tf-tg-file)
      (setq buffer-file-name nil)
      (setenv tf-tg-go nil)
      (should (equal (traceforge-test-go-label single) (concat tf-tg-second " in " tf-tg-pkg)))
      (should (equal (traceforge-test-go-label whole) tf-tg-name)))))

(defun tf-tg-run ()
  "在 Windows 原生視窗執行 Go 測試設定測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-tg-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-tg-run 95)
