;;; code-mereology-leaf: lisp/sd-leaf-run-python.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-run-python)

(defconst tf-rp-env "TRACEFORGE_PYTHON")
(defconst tf-rp-path "PYTHONPATH")
(defconst tf-rp-fallback "Programs/Python/Python312/python.exe")
(defconst tf-rp-name ".venv")
(defconst tf-rp-python ".venv/Scripts/python.exe")

(defun tf-rp-win (file)
  "將 FILE 轉成 Windows 路徑。"
  (subst-char-in-string ?/ ?\\ file))

(defun tf-rp-make (name folder)
  "在 FOLDER 建立 NAME 空檔案，不寫入可執行內容。"
  (let ((file (expand-file-name name folder)))
    (make-directory (file-name-directory file) t)
    (write-region "" nil file nil 'silent)
    file))

(defmacro tf-rp (&rest body)
  "在獨立目錄建立專案和空白測試檔後執行 BODY。"
  (declare (indent 0))
  `(let* ((process-environment (copy-sequence process-environment))
          (base (make-temp-file "TF-RunPython-" t))
          (root (expand-file-name "專案 [A] 😀" base))
          (folder (expand-file-name "子 目錄/程式/" root))
          (file (tf-rp-make "腳本 😀.py" folder))
          (python (tf-rp-make "工具 測試/python.EXE" base)))
     (setenv tf-rp-env python)
     (setenv tf-rp-path nil)
     (setenv "LOCALAPPDATA" base)
     ,@body))

(defun tf-rp-check (config program source)
  "核對 CONFIG 的 PROGRAM 與顯示的 SOURCE。"
  (should (equal (plist-get config :program) program))
  (should (equal (plist-get config :source) source)))

(ert-deftest tf-rp-script ()
  (tf-rp
    (let* ((copy (copy-sequence process-environment))
           (cfg (traceforge-run-python-configuration root file)))
      (tf-rp-check cfg python tf-rp-env)
      (should (equal (plist-get cfg :directory) folder))
      (should (equal (plist-get cfg :arguments) (list (tf-rp-win file))))
      (should (equal (sort (copy-sequence (plist-get cfg :environment)) #'string<)
                     (list "PYTHONIOENCODING=utf-8" (concat "PYTHONPATH=" (tf-rp-win root))
                           "PYTHONUNBUFFERED=1")))
      (should (equal copy process-environment)))))

(ert-deftest tf-rp-inherit-path ()
  (tf-rp
    (setenv tf-rp-path "d:\\套件甲;E:\\Apps\\B")
    (let ((cfg (traceforge-run-python-configuration (file-name-as-directory root) file)))
      (should (member (concat "PYTHONPATH=" (tf-rp-win root) ";d:\\套件甲;E:\\Apps\\B")
                      (plist-get cfg :environment))))))

(ert-deftest tf-rp-root-separator ()
  (tf-rp
    (let* ((project (expand-file-name "App;v2" base))
           (script (tf-rp-make "src/main.py" project))
           (failure (should-error (traceforge-run-python-configuration project script) :type 'user-error)))
      (should (string-search "分號" (error-message-string failure)))
      (should (string-search tf-rp-path (error-message-string failure))))))

(ert-deftest tf-rp-empty-path ()
  (tf-rp
    (setenv tf-rp-path "")
    (should (member (concat "PYTHONPATH=" (tf-rp-win root))
                    (plist-get (traceforge-run-python-configuration root file) :environment)))))

(ert-deftest tf-rp-windows-paths ()
  (tf-rp
    (let ((script (tf-rp-make "Main.PY" root)))
      (setenv tf-rp-env (tf-rp-win python))
      (tf-rp-check (traceforge-run-python-configuration (tf-rp-win root) (tf-rp-win script))
                   python tf-rp-env))))

(ert-deftest tf-rp-nearest ()
  (tf-rp
    (tf-rp-make tf-rp-python root)
    (let ((near (tf-rp-make tf-rp-python (expand-file-name ".." folder))))
      (tf-rp-check (traceforge-run-python-configuration root file) near tf-rp-name))))

(ert-deftest tf-rp-recheck ()
  (tf-rp
    (tf-rp-check (traceforge-run-python-configuration root file) python tf-rp-env)
    (let ((near (tf-rp-make tf-rp-python folder)))
      (tf-rp-check (traceforge-run-python-configuration root file) near tf-rp-name))))

(ert-deftest tf-rp-ignore-file ()
  (tf-rp
    (tf-rp-make tf-rp-name folder)
    (let ((top (tf-rp-make tf-rp-python root)))
      (tf-rp-check (traceforge-run-python-configuration root file) top tf-rp-name))))

(ert-deftest tf-rp-no-parent ()
  (tf-rp
    (tf-rp-make tf-rp-python base)
    (tf-rp-check (traceforge-run-python-configuration root file) python tf-rp-env)))

(ert-deftest tf-rp-broken-venv ()
  (tf-rp
    (tf-rp-make tf-rp-python root)
    (make-directory (expand-file-name tf-rp-name folder))
    (let ((failure (should-error (traceforge-run-python-configuration root file) :type 'user-error)))
      (should (string-search (expand-file-name tf-rp-python folder) (error-message-string failure))))))

(ert-deftest tf-rp-configured-missing ()
  (tf-rp
    (tf-rp-make tf-rp-fallback base)
    (setenv tf-rp-env (expand-file-name "missing.exe" base))
    (let ((failure (should-error (traceforge-run-python-configuration root file) :type 'user-error)))
      (should (string-search tf-rp-env (error-message-string failure)))
      (should (string-search (getenv tf-rp-env) (error-message-string failure))))))

(ert-deftest tf-rp-unrepresentable ()
  (tf-rp
    (let ((path (expand-file-name "工具 ??/python.exe" base)))
      (setenv tf-rp-env path)
      (let ((failure (should-error (traceforge-run-python-configuration root file) :type 'user-error)))
        (should (string-search tf-rp-env (error-message-string failure)))
        (should (string-search path (error-message-string failure)))))))

(defconst tf-rp-default "Python 3.12")

(ert-deftest tf-rp-unset ()
  (tf-rp
    (setenv tf-rp-env nil)
    (let ((fallback (tf-rp-make tf-rp-fallback base)))
      (tf-rp-check (traceforge-run-python-configuration root file) fallback tf-rp-default))))

(ert-deftest tf-rp-blank ()
  (tf-rp
    (setenv tf-rp-env "")
    (let ((fallback (tf-rp-make tf-rp-fallback base)))
      (tf-rp-check (traceforge-run-python-configuration root file) fallback tf-rp-default))))

(defmacro tf-rp-reject (name &rest body)
  "定義名稱為 NAME 的測試，先執行 BODY，再確認拒絕設定。"
  (declare (indent 1))
  `(ert-deftest ,name ()
     (tf-rp
       ,@body
       (should-error (traceforge-run-python-configuration root file) :type 'user-error))))

(tf-rp-reject tf-rp-missing-default (setenv tf-rp-env nil))
(tf-rp-reject tf-rp-no-data-root (setenv tf-rp-env nil) (setenv "LOCALAPPDATA" nil))
(tf-rp-reject tf-rp-relative-python (setenv tf-rp-env "python.exe"))
(tf-rp-reject tf-rp-unc-python (setenv tf-rp-env "\\\\localhost\\unused\\python.exe"))
(tf-rp-reject tf-rp-directory-python
  (let ((path (expand-file-name "folder.exe" folder)))
    (make-directory path)
    (setenv tf-rp-env path)))
(tf-rp-reject tf-rp-batch (setenv tf-rp-env (tf-rp-make "python.cmd" base)))
(tf-rp-reject tf-rp-other-language (setq file (tf-rp-make "script.pyw" root)))
(tf-rp-reject tf-rp-directory (setq file (expand-file-name "dir.py" root)) (make-directory file))
(tf-rp-reject tf-rp-missing-script (setq file (expand-file-name "gone.py" folder)))
(tf-rp-reject tf-rp-outside (setq file (tf-rp-make "outside.py" base)))
(tf-rp-reject tf-rp-sibling (setq file (tf-rp-make "entry.py" (concat root "-copy"))))
(tf-rp-reject tf-rp-backtrack
  (tf-rp-make "up.py" base)
  (setq file (concat root "/../up.py")))
(tf-rp-reject tf-rp-relative-file (setq file "script.py"))
(tf-rp-reject tf-rp-relative-root (setq root "."))
(tf-rp-reject tf-rp-invalid-root (setq root file))
(tf-rp-reject tf-rp-remote (setq file "/ssh:localhost:/script.py"))
(tf-rp-reject tf-rp-unc (setq root "//localhost/unused") (setq file "//localhost/unused/test.py"))
(tf-rp-reject tf-rp-nul (setq file (concat root "/a\0b.py")))

(defun tf-rp-run ()
  "在 Windows 原生視窗執行 Python 執行設定測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-rp-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rp-run 95)
