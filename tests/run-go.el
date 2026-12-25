;;; code-mereology-leaf: lisp/sd-leaf-run-go.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-run-go nil t)

(defconst tf-rg-env "TRACEFORGE_GO")
(defconst tf-rg-package "package main")
(defconst tf-rg-main (concat tf-rg-package "\n"))
(defconst tf-rg-mod "go.mod")
(defconst tf-rg-work "go.work")
(defconst tf-rg-tag "//go:build")
(defconst tf-rg-path "本機完整路徑")
(defconst tf-rg-source ".go")
(defconst tf-rg-tool "bin/go.exe")
(defconst tf-rg-compile "pkg/tool/windows_amd64/compile.exe")
(defconst tf-rg-scoop "scoop/apps/go/")
(defconst tf-rg-current (concat tf-rg-scoop "current"))
(defconst tf-rg-program "Go")
(defconst tf-rg-project "專案")
(defconst tf-rg-files "ProgramFiles")

(defun tf-rg-write (path &optional text)
  "在測試 PATH 建立 UTF-8 檔案，預設 TEXT 為空。"
  (make-directory (file-name-directory path) t)
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region (or text "") nil path nil 'silent))
  path)

(defun tf-rg-sdk (path)
  "在 PATH 模擬發行目錄，只寫入空檔案。"
  (make-directory (expand-file-name "src" path) t)
  (tf-rg-write (expand-file-name tf-rg-compile path))
  (tf-rg-write (expand-file-name tf-rg-tool path)))

(defun tf-rg-win (path)
  "轉換 PATH 的分隔符號。"
  (subst-char-in-string ?/ ?\\ path))

(defmacro tf-rg (&rest body)
  "在隔離的專案、工具目錄和退出掛鉤中執行 BODY。"
  (declare (indent 0))
  `(let* ((process-environment (copy-sequence process-environment))
          (base (make-temp-file "TF-RunGo-" t))
          (temporary-file-directory (file-name-as-directory base))
          (root (expand-file-name "專案 [A]" base))
          (folder (expand-file-name "cmd/程式 甲/" root))
          (file (tf-rg-write (expand-file-name "entry.go" folder) tf-rg-main))
          (_mod (tf-rg-write (expand-file-name tf-rg-mod root)))
          (sdk (expand-file-name "工具 目錄" base))
          (go (tf-rg-sdk sdk))
          (kill-emacs-hook nil)
          (traceforge-run-go--directory nil)
          (traceforge-run-go--pending nil))
     (setenv tf-rg-env go)
     (setenv tf-rg-files base)
     (setenv "USERPROFILE" base)
     ,@body))

(defun tf-rg-build (root file)
  "取得 ROOT 中 FILE 的建置階段設定。"
  (plist-get (traceforge-run-go-configuration root file) :before))

(ert-deftest tf-rg-settings ()
  (tf-rg
    (setenv "GO111MODULE" "off")
    (setenv "GOOS" "linux")
    (setenv "GOFLAGS" "-mod=mod")
    (setenv "GOPRIVATE" "*")
    (let* ((env (copy-sequence process-environment))
           (cfg (traceforge-run-go-configuration (tf-rg-win root) (tf-rg-win file)))
           (build (plist-get cfg :before))
           (output (plist-get cfg :program)))
      (should (equal (plist-get cfg :name) "go build 程式 甲"))
      (should (equal (plist-get cfg :directory) (file-name-as-directory root)))
      (should-not (plist-get cfg :arguments))
      (should-not (plist-get cfg :environment))
      (should (string-suffix-p ".exe" output))
      (should (file-in-directory-p output base))
      (should-not (file-in-directory-p output root))
      (should (equal (plist-get build :directory) folder))
      (should (equal (plist-get build :program) go))
      (should (equal (plist-get build :arguments) (list "build" "-o" (tf-rg-win output) ".")))
      (should (equal (sort (copy-sequence (plist-get build :environment)) #'string<)
                     (list "GO111MODULE=on" "GOARCH=amd64" "GOENV=off" "GOFLAGS=-buildvcs=false"
                           "GONOPROXY=none" "GOOS=windows" "GOPROXY=off" (concat "GOROOT=" (tf-rg-win sdk))
                           "GOSUMDB=off" "GOTOOLCHAIN=local" "GOVCS=*:off" "GOWORK=off")))
      (should (equal env process-environment)))))

(ert-deftest tf-rg-root ()
  (tf-rg
    (ignore file) ; 改用專案根目錄的主程式。
    (let* ((src (tf-rg-write (expand-file-name "main.go" root) tf-rg-main))
           (cfg (traceforge-run-go-configuration (file-name-as-directory root) src)))
      (should (equal (plist-get cfg :name) "go build 專案 [A]"))
      (should (equal (plist-get (plist-get cfg :before) :directory) (file-name-as-directory root))))))

(ert-deftest tf-rg-nested ()
  (tf-rg
    (tf-rg-write (expand-file-name tf-rg-mod folder))
    (tf-rg-write (expand-file-name tf-rg-work base))
    (tf-rg-write (expand-file-name "vendor/modules.txt" folder))
    (should (equal (plist-get (tf-rg-build root file) :directory) folder))))

(ert-deftest tf-rg-header ()
  (tf-rg
    (tf-rg-write file "\ufeff// package lib\r\n/* 多行\r\n註解 */\r\n//go:build windows\r\n\r\npackage\tmain;")
    (should (tf-rg-build root file))))

(ert-deftest tf-rg-no-launch ()
  (tf-rg
    (let ((fail (lambda (&rest _) (ert-fail "設定階段不可啟動程序"))))
      (cl-letf (((symbol-function 'make-process) fail)
                ((symbol-function 'call-process) fail)
                ((symbol-function 'process-file) fail))
        (should (tf-rg-build root file))))))

(ert-deftest tf-rg-unsaved ()
  (tf-rg
    (tf-rg-write file "package lib\n")
    (with-temp-buffer
      (let ((buffer-file-name file))
        (insert tf-rg-main "func main() {}\n")
        (narrow-to-region 17 24)
        (goto-char 19)
        (set-mark 22)
        (setq mark-active t)
        (should (tf-rg-build root file))
        (should (equal (list (point-min) (point-max) (point) (mark) mark-active (buffer-modified-p))
                       '(17 24 19 22 t t)))
        (should (equal (buffer-string) "c main("))))))

(ert-deftest tf-rg-precedence ()
  (tf-rg
    (let ((default (tf-rg-sdk (expand-file-name tf-rg-program base))))
      (setenv tf-rg-env (tf-rg-win go))
      (should (equal (plist-get (tf-rg-build root file) :program) go))
      (setenv tf-rg-env "")
      (should (equal (plist-get (tf-rg-build root file) :program) default)))))

(ert-deftest tf-rg-scoop-version ()
  (tf-rg
    (setenv tf-rg-env nil)
    (let* ((current (expand-file-name tf-rg-current base))
           (version (expand-file-name (concat tf-rg-scoop "1.27.3") base))
           (tool (tf-rg-sdk version))
           (original (symbol-function 'file-equal-p)))
      (make-directory current t)
      (tf-rg-sdk (expand-file-name (concat tf-rg-scoop "1.28.0") base))
      (cl-letf (((symbol-function 'file-equal-p)
                 (lambda (x y)
                   (or (and (member current (list x y)) (member version (list x y)))
                       (funcall original x y)))))
        (should (equal (plist-get (tf-rg-build root file) :program) tool))))))

(defmacro tf-rg-reject (name reason &rest body)
  "定義 NAME，核對執行 BODY 後被拒絕的 REASON 及目錄內容。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     (tf-rg
       ,@body
       (let* ((before (directory-files base))
              (err (should-error (traceforge-run-go-configuration root file) :type 'user-error)))
         (should (string-search ,reason (error-message-string err)))
         (should (equal before (directory-files base)))
         (should-not kill-emacs-hook)))))

(defconst tf-rg-test-name "m_test.go")

(ert-deftest tf-rg-context ()
  (tf-rg
    (let* ((test (tf-rg-write (expand-file-name tf-rg-test-name folder) "package lib_test"))
           (before (directory-files base))
           (env (copy-sequence process-environment))
           (pending (expand-file-name "busy.exe" base))
           (traceforge-run-go--pending (list pending))
           (read (lambda (&rest _) (ert-fail "不應讀取檔頭")))
           (ctx (cl-letf (((symbol-function 'insert-file-contents) read))
                  (traceforge-run-go-context (tf-rg-win root) (tf-rg-win test)))))
      (should (equal before (directory-files base)))
      (should (equal env process-environment))
      (should-not kill-emacs-hook)
      (should-not traceforge-run-go--directory)
      (should (equal traceforge-run-go--pending (list pending)))
      (should (= (length ctx) 6))
      (should (equal (plist-get ctx :program) go))
      (should (equal (plist-get ctx :directory) folder))
      (should (equal (plist-get ctx :environment)
                     (plist-get (tf-rg-build root file) :environment))))))

(ert-deftest tf-rg-context-fresh ()
  (tf-rg
    (tf-rg-write file "package lib")
    (let* ((one (traceforge-run-go-context root file))
           (two (traceforge-run-go-context root file)))
      (should (equal one two))
      (should-not (eq one two))
      (should-not (eq (plist-get one :environment) (plist-get two :environment)))
      (setenv tf-rg-env (tf-rg-sdk (expand-file-name tf-rg-program base)))
      (should (equal (plist-get (traceforge-run-go-context root file) :program)
                     (getenv tf-rg-env))))))

(defmacro tf-rg-context-reject (name reason &rest body)
  "定義 NAME，確認 BODY 使工具環境因 REASON 被拒絕。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     (tf-rg
       ,@body
       (let ((err (should-error (traceforge-run-go-context root file) :type 'user-error)))
         (should (string-search ,reason (error-message-string err)))))))

(tf-rg-context-reject tf-rg-context-outside tf-rg-project
  (setq file (tf-rg-write (expand-file-name tf-rg-test-name base))))
(tf-rg-context-reject tf-rg-context-hidden tf-rg-source
  (setq file (tf-rg-write (expand-file-name "_m_test.go" folder))))
(tf-rg-context-reject tf-rg-context-missing tf-rg-source
  (setq file (expand-file-name tf-rg-test-name folder)))
(tf-rg-context-reject tf-rg-context-work tf-rg-work
  (tf-rg-write (expand-file-name tf-rg-work root)))
(tf-rg-context-reject tf-rg-context-module tf-rg-mod
  (setq root folder)
  (setenv tf-rg-env "go.exe"))
(tf-rg-context-reject tf-rg-context-tool tf-rg-env
  (setenv tf-rg-env "go.exe"))

(tf-rg-reject tf-rg-order-source "現有"
  (setq file (expand-file-name tf-rg-test-name folder)))
(tf-rg-reject tf-rg-order-test "無法直接執行"
  (setq file (tf-rg-write (expand-file-name tf-rg-test-name folder) "package lib")))
(tf-rg-reject tf-rg-order-main tf-rg-package
  (setq root folder)
  (tf-rg-write file "package lib"))
(tf-rg-reject tf-rg-order-module tf-rg-mod
  (setq root folder)
  (setenv tf-rg-env "go.exe"))

(tf-rg-reject tf-rg-unc tf-rg-path (setq root "//localhost/unused"))
(tf-rg-reject tf-rg-remote tf-rg-path (setq file "/ssh:localhost:/unused.go"))
(tf-rg-reject tf-rg-relative tf-rg-path (setq file "entry.go"))
(tf-rg-reject tf-rg-nul tf-rg-path (setq file (concat file "\0.go")))
(tf-rg-reject tf-rg-neighbor tf-rg-project (setq file (tf-rg-write (concat root "-old/main.go") tf-rg-main)))
(tf-rg-reject tf-rg-gone tf-rg-source (setq file (expand-file-name "gone.go" folder)))
(tf-rg-reject tf-rg-case tf-rg-source (setq file (tf-rg-write (expand-file-name "upper.GO" folder) tf-rg-main)))
(tf-rg-reject tf-rg-test "_test.go" (setq file (tf-rg-write (expand-file-name "m_test.go" folder) tf-rg-main)))
(tf-rg-reject tf-rg-hidden tf-rg-source (setq file (tf-rg-write (expand-file-name ".m.go" folder) tf-rg-main)))
(tf-rg-reject tf-rg-underscore tf-rg-source (setq file (tf-rg-write (expand-file-name "_m.go" folder) tf-rg-main)))
(tf-rg-reject tf-rg-work-file tf-rg-work (tf-rg-write (expand-file-name tf-rg-work folder)))
(tf-rg-reject tf-rg-parent-work tf-rg-work
  (tf-rg-write (expand-file-name tf-rg-mod folder))
  (tf-rg-write (expand-file-name tf-rg-work root)))
(tf-rg-reject tf-rg-no-mod tf-rg-mod (setq root folder))
(tf-rg-reject tf-rg-mod-folder tf-rg-mod
  (setq root folder)
  (make-directory (expand-file-name tf-rg-mod root)))
(tf-rg-reject tf-rg-comment tf-rg-package (tf-rg-write file "/* package main */\npackage other\n"))
(tf-rg-reject tf-rg-string tf-rg-package (tf-rg-write file "package library\nconst p = \"package main\""))
(tf-rg-reject tf-rg-prefix tf-rg-package (tf-rg-write file "package main其他\n"))
(tf-rg-reject tf-rg-incomplete tf-rg-package (tf-rg-write file "/*\npackage main\n"))
(tf-rg-reject tf-rg-limit tf-rg-package (tf-rg-write file (concat (make-string 65536 ?\s) tf-rg-main)))
(tf-rg-reject tf-rg-linux tf-rg-tag (tf-rg-write file (concat "//go:build linux\n\n" tf-rg-main)))
(tf-rg-reject tf-rg-ignore tf-rg-tag (tf-rg-write file (concat "//go:build ignore\n\n" tf-rg-main)))
(tf-rg-reject tf-rg-complex tf-rg-tag (tf-rg-write file (concat "//go:build windows && amd64\n" tf-rg-main)))
(tf-rg-reject tf-rg-repeat tf-rg-tag (tf-rg-write file (concat "//go:build windows\n//go:build windows\n" tf-rg-main)))
(tf-rg-reject tf-rg-bad-explicit tf-rg-env
  (tf-rg-sdk (expand-file-name tf-rg-program base))
  (setenv tf-rg-env (expand-file-name "broken/bin/go.exe" base)))
(tf-rg-reject tf-rg-path-only tf-rg-env (setenv tf-rg-env "go.exe"))
(tf-rg-reject tf-rg-local-tool tf-rg-project (setenv tf-rg-env (tf-rg-sdk (expand-file-name "SDK" root))))
(tf-rg-reject tf-rg-semicolon "分號" (setenv tf-rg-env (tf-rg-sdk (expand-file-name "SDK;1" base))))
(tf-rg-reject tf-rg-shim tf-rg-tool (setenv tf-rg-env (tf-rg-write (expand-file-name "shims/go.exe" base))))
(tf-rg-reject tf-rg-no-source "src" (setenv tf-rg-env (tf-rg-write (expand-file-name tf-rg-tool base))))
(tf-rg-reject tf-rg-no-compiler "compile.exe"
  (make-directory (expand-file-name "src" base))
  (setenv tf-rg-env (tf-rg-write (expand-file-name tf-rg-tool base))))
(tf-rg-reject tf-rg-bad-default tf-rg-tool
  (setenv tf-rg-env nil)
  (make-directory (expand-file-name "Go/bin/go.exe" base) t))
(tf-rg-reject tf-rg-no-version "Scoop"
  (setenv tf-rg-env nil)
  (tf-rg-sdk (expand-file-name tf-rg-current base))
  (tf-rg-sdk (expand-file-name (concat tf-rg-scoop "1.24") base)))

(ert-deftest tf-rg-independent ()
  (tf-rg
    (let* ((a (traceforge-run-go-configuration root file))
           (b (traceforge-run-go-configuration root file))
           (first (plist-get a :program))
           (second (plist-get b :program)))
      (should-not (equal first second))
      (should (equal (file-name-directory first) (file-name-directory second)))
      (should-not (file-exists-p first))
      (should-not (file-exists-p second))
      (tf-rg-write first)
      (tf-rg-write second)
      (funcall (plist-get a :cleanup))
      (funcall (plist-get a :cleanup))
      (should-not (file-exists-p first))
      (should (file-exists-p second))
      (funcall (plist-get b :cleanup))
      (run-hooks 'kill-emacs-hook)
      (should-not (file-exists-p (file-name-directory first))))))

(ert-deftest tf-rg-recreate ()
  (tf-rg
    (let ((dir (file-name-directory (plist-get (traceforge-run-go-configuration root file) :program))))
      (delete-directory dir)
      (should (file-directory-p
               (file-name-directory (plist-get (traceforge-run-go-configuration root file) :program)))))))

(defun tf-rg-blocked (cfg)
  "模擬 CFG 執行檔尚未釋放。"
  (let ((original (symbol-function 'delete-file)))
    (cl-letf (((symbol-function 'delete-file)
               (lambda (file &rest args)
                 (if (equal file (plist-get cfg :program)) (signal 'file-error '("占用中"))
                   (apply original file args)))))
      (funcall (plist-get cfg :cleanup)))))

(ert-deftest tf-rg-retry ()
  (tf-rg
    (let* ((cfg (traceforge-run-go-configuration root file))
           (exe (tf-rg-write (plist-get cfg :program))))
      (tf-rg-blocked cfg)
      (should (file-exists-p exe))
      (should (tf-rg-build root file))
      (should-not (file-exists-p exe)))))

(ert-deftest tf-rg-exit ()
  (tf-rg
    (let* ((cfg (traceforge-run-go-configuration root file))
           (exe (tf-rg-write (plist-get cfg :program)))
           (other (tf-rg-write (expand-file-name "keep.exe" (file-name-directory exe))))
           stopped)
      (add-hook 'kill-emacs-hook (lambda () (setq stopped (file-exists-p exe))))
      (tf-rg-blocked cfg)
      (run-hooks 'kill-emacs-hook)
      (should stopped)
      (should-not (file-exists-p exe))
      (should (file-exists-p other)))))

(defun tf-rg-run ()
  "在 Windows 原生視窗執行 Go 執行設定測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-rg-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rg-run 95)
