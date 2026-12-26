;;; code-mereology-leaf: lisp/sd-leaf-git-files.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-git-files)

(defconst tf-gf-one 1048576)
(defconst tf-gf-file "資料 [1] 😀.py")
(defconst tf-gf-base "base")
(defconst tf-gf-current "current")
(defconst tf-gf-env "TRACEFORGE_SHELL")
(defconst tf-gf-bad "回報")

(defmacro tf-gf-denied (pattern form)
  "執行 FORM，須以使用者錯誤提示 PATTERN。"
  (declare (indent 1))
  `(should (string-match-p ,pattern (error-message-string (should-error ,form :type 'user-error)))))

(defun tf-gf-read (path)
  "原樣讀取 PATH。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally path)
    (buffer-string)))

(defmacro tf-gf-lab (&rest body)
  "在隔離工作台執行 BODY，不執行模擬的工具。"
  (declare (indent 0))
  `(let* ((lab (file-name-as-directory (make-temp-file "TF-檔案" t)))
          (default-directory lab)
          (user-emacs-directory (expand-file-name "設定/" lab))
          (root (expand-file-name "專案 [A] 😀/" lab))
          (source (expand-file-name "lisp/" root))
          (script (expand-file-name "scripts/read-git-file.ps1" root))
          (pwsh (expand-file-name "pwsh.exe" lab))
          (process-environment (copy-sequence process-environment)))
     (mapc (lambda (d) (make-directory d t)) (list user-emacs-directory source (file-name-directory script)))
     (dolist (file (list script pwsh)) (write-region "" nil file nil 'silent))
     (setenv tf-gf-env pwsh)
     ,@body))

(ert-deftest tf-gf-disk ()
  (tf-gf-lab
    (let* ((request (traceforge-git-files-disk source root tf-gf-file))
           (env (plist-get request :environment))
           (prefix "TRACEFORGE_GIT_FILE="))
      (should (equal (plist-get request :program) pwsh))
      (should (equal (plist-get request :directory) user-emacs-directory))
      (should (equal (plist-get request :arguments) (list "-NoProfile" "-NonInteractive" "-File" script)))
      (should (length= env 1))
      (should (string-prefix-p prefix (car env)))
      (should (equal (json-parse-string
                      (decode-coding-string (base64-decode-string (substring (car env) (length prefix))) 'utf-8-unix))
                     (vector root tf-gf-file))))))

(ert-deftest tf-gf-disk-denied ()
  (tf-gf-lab
    (tf-gf-denied "長" (traceforge-git-files-disk source root (make-string 8000 ?甲)))
    (dolist (path (list nil "pwsh.exe" (expand-file-name "pwsh.exe" user-emacs-directory)
                        script (expand-file-name "pwsh.exe" root)))
      (write-region "" nil (expand-file-name "pwsh.exe" root) nil 'silent)
      (setenv tf-gf-env path)
      (tf-gf-denied "pwsh" (traceforge-git-files-disk source root tf-gf-file)))
    (setenv tf-gf-env pwsh)
    (delete-file script)
    (tf-gf-denied "腳本" (traceforge-git-files-disk source root tf-gf-file))))

(ert-deftest tf-gf-decode ()
  (should-not (traceforge-git-files-decode "[\"missing\"]"))
  (should (equal (traceforge-git-files-decode "[\"ok\",\"\"]") ""))
  (should (equal (traceforge-git-files-decode "[\"ok\",\"AP8=\"]") (unibyte-string 0 255)))
  (let ((raw (make-string tf-gf-one ?a)))
    (should (equal (traceforge-git-files-decode (format "[\"ok\",\"%s\"]" (base64-encode-string raw t))) raw)))
  (pcase-dolist (`(,code ,word) '(("path" "路徑") ("drive" "磁碟") ("root" "根") ("link" "連結")
                                ("short" "短") ("type" "類型") ("offline" "離線") ("large" "1 MiB")
                                ("changed" "變") ("read" "讀")))
    (tf-gf-denied (concat "右側.*" word) (traceforge-git-files-decode (format "[\"%s\"]" code)))))

(ert-deftest tf-gf-invalid ()
  (dolist (value '("" "null" "[]" "[\"OK\",\"QQ==\"]" "[\"unknown\"]" "[\"missing\",1]"
                   "[\"ok\",null]" "[\"ok\",\"QQ\"]" "[\"ok\",\"QR==\"]" "[\"ok\",\"Q Q==\"]"
                   "[\"ok\",\"QQ==\"]\n" "warning[\"missing\"]" "[\"ok\",\"!!!!\"]"))
    (tf-gf-denied tf-gf-bad (traceforge-git-files-decode value)))
  (tf-gf-denied tf-gf-bad (traceforge-git-files-decode (make-string 1400001 ?a)))
  (tf-gf-denied "1 MiB"
    (traceforge-git-files-decode (format "[\"ok\",\"%s\"]"
                                        (base64-encode-string (make-string (1+ tf-gf-one) ?a) t)))))

(defun tf-gf-pair ()
  "建立等候 Git 比較的正規化文字。"
  (traceforge-git-patch-prepare (encode-coding-string "\ufeff甲\r\n" 'utf-8-unix)
                                 (encode-coding-string "😀" 'utf-8-unix)))

(ert-deftest tf-gf-diff ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root))
           (dir (traceforge-git-files-directory temp))
           (write-region-annotate-functions (list (lambda (&rest _) (error "不應附加註記"))))
           (calls 0)
           (request (traceforge-git-files-diff temp (tf-gf-pair) (lambda () (cl-incf calls))))
           (args (plist-get request :arguments))
           (env (plist-get request :environment)))
      (should (= calls 2))
      (should (file-in-directory-p dir (expand-file-name "cache/diff/" user-emacs-directory)))
      (should (equal (plist-get request :directory) dir))
      (should (equal (tf-gf-read (expand-file-name tf-gf-base dir)) (encode-coding-string "甲\n" 'utf-8-unix)))
      (should (equal (tf-gf-read (expand-file-name tf-gf-current dir)) (encode-coding-string "😀" 'utf-8-unix)))
      (dolist (arg '("core.autocrlf=false" "--no-index" "--no-ext-diff" "--no-textconv" "--no-color"
                     "--text" "--no-renames" "--diff-algorithm=myers" "--unified=0" "--inter-hunk-context=0"
                     "--src-prefix=a/" "--dst-prefix=b/"))
        (should (member arg args)))
      (should (equal (last args 3) (list "--" tf-gf-base tf-gf-current)))
      (dolist (pair '("GIT_CONFIG_NOSYSTEM=1" "GIT_CONFIG_GLOBAL=NUL" "GIT_ATTR_NOSYSTEM=1" "GIT_REDIRECT_STDERR=NUL" "LC_ALL=C"))
        (should (member pair env)))
      (should (member (concat "GIT_CEILING_DIRECTORIES=" (directory-file-name
                                                         (file-name-directory (directory-file-name dir)))) env))
      (should (member (concat "HOME=" dir) env))
      (should (member (concat "XDG_CONFIG_HOME=" dir) env))
      (should (traceforge-git-files-remove temp))
      (should (traceforge-git-files-remove temp))
      (should-not (file-exists-p dir)))))

(ert-deftest tf-gf-inside ()
  (tf-gf-lab
    (let ((user-emacs-directory (expand-file-name "data/" root)))
      (make-directory user-emacs-directory)
      (should (traceforge-git-files-disk source root tf-gf-file))
      (tf-gf-denied "工作樹" (traceforge-git-files-create root))
      (should-not (file-exists-p (expand-file-name "cache" user-emacs-directory))))))

(ert-deftest tf-gf-interrupted ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root)) (dir (traceforge-git-files-directory temp))
           (a (expand-file-name tf-gf-base dir)) (b (expand-file-name tf-gf-current dir)))
      (tf-gf-denied "等候" (traceforge-git-files-diff temp (traceforge-git-patch-prepare "a" "a") #'ignore))
      (should-not (file-exists-p a))
      (tf-gf-denied "撤權"
        (traceforge-git-files-diff temp (tf-gf-pair) (lambda () (when (file-exists-p a) (user-error "撤權")))))
      (should (file-exists-p a))
      (should-not (file-exists-p b))
      (should (traceforge-git-files-remove temp))
      (should-not (file-exists-p dir)))))

(ert-deftest tf-gf-short-write ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root)) (dir (traceforge-git-files-directory temp))
           (a (expand-file-name tf-gf-base dir))
           (write (symbol-function 'write-region)))
      (cl-letf (((symbol-function 'write-region)
                 (lambda (start end file &rest args)
                   (if (and (equal a file) (file-exists-p a))
                       (signal 'file-error '("磁碟已滿"))
                     (apply write start end file args)))))
        (should-error (traceforge-git-files-diff temp (tf-gf-pair) #'ignore) :type 'file-error))
      (should (equal (tf-gf-read a) ""))
      (should (traceforge-git-files-remove temp))
      (should-not (file-exists-p dir)))))

(ert-deftest tf-gf-foreign ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root)) (dir (traceforge-git-files-directory temp))
           (a (expand-file-name tf-gf-base dir)) (b (expand-file-name tf-gf-current dir)))
      (write-region "keep" nil b nil 'silent)
      (should-error (traceforge-git-files-diff temp (tf-gf-pair) #'ignore))
      (should-not (traceforge-git-files-remove temp))
      (should-not (file-exists-p a))
      (should (equal (tf-gf-read b) "keep"))
      (delete-file b)
      (should (traceforge-git-files-remove temp)))))

(ert-deftest tf-gf-replaced ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root)) (dir (traceforge-git-files-directory temp))
           (a (expand-file-name tf-gf-base dir)) (backup (expand-file-name "old" lab)))
      (traceforge-git-files-diff temp (tf-gf-pair) #'ignore)
      (rename-file a backup)
      (write-region "other" nil a nil 'silent)
      (should-not (traceforge-git-files-remove temp))
      (should (equal (tf-gf-read a) "other"))
      (delete-file a)
      (rename-file backup a)
      (should (traceforge-git-files-remove temp)))))

(ert-deftest tf-gf-cleanup ()
  (tf-gf-lab
    (let* ((one (traceforge-git-files-create root)) (two (traceforge-git-files-create root))
           (dir (traceforge-git-files-directory one)) (other (traceforge-git-files-directory two))
           (backup (expand-file-name "backup" lab)))
      (should-not (equal dir other))
      (traceforge-git-files-diff one (tf-gf-pair) #'ignore)
      (rename-file (directory-file-name dir) backup)
      (make-directory dir)
      (should-not (traceforge-git-files-remove one))
      (should (file-directory-p dir))
      (delete-directory dir)
      (rename-file backup (directory-file-name dir))
      (cl-letf (((symbol-function 'delete-file) (lambda (&rest _) (signal 'file-error '("busy")))))
        (should-not (traceforge-git-files-remove one)))
      (should (traceforge-git-files-remove one))
      (should (file-directory-p other))
      (should (traceforge-git-files-remove two)))))

(defconst tf-gf-content
  (cons (encode-coding-string "舊\0--新 [1] 😀\0" 'utf-8-unix)
        (encode-coding-string "修正  \n#12\n" 'utf-8-unix)))

(ert-deftest tf-gf-commit ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root 'commit))
           (dir (traceforge-git-files-directory temp))
           (calls 0)
           (paths (traceforge-git-files-commit temp tf-gf-content (lambda () (cl-incf calls)))))
      (should (= calls 2))
      (should (file-in-directory-p dir (expand-file-name "cache/commit/" user-emacs-directory)))
      (should (equal paths (cons (expand-file-name "paths" dir) (expand-file-name "message" dir))))
      (should (equal (tf-gf-read (car paths)) (car tf-gf-content)))
      (should (equal (tf-gf-read (cdr paths)) (cdr tf-gf-content)))
      (should (traceforge-git-files-remove temp))
      (should-not (file-exists-p dir)))))

(ert-deftest tf-gf-commit-denied ()
  (tf-gf-lab
    (let ((user-emacs-directory root))
      (tf-gf-denied "工作樹" (traceforge-git-files-create root 'commit))
      (should-not (file-exists-p (expand-file-name "cache" root))))
    (tf-gf-denied "用途" (traceforge-git-files-create root 'other))
    (let* ((temp (traceforge-git-files-create root 'commit))
           (diff (traceforge-git-files-create root))
           (dir (traceforge-git-files-directory temp)))
      (tf-gf-denied "用途" (traceforge-git-files-commit diff tf-gf-content #'ignore))
      (tf-gf-denied "用途" (traceforge-git-files-diff temp (tf-gf-pair) #'ignore))
      (dolist (invalid '(nil ("中文" . "message") ("path" . "中文") ("path" "message")))
        (tf-gf-denied "位元組" (traceforge-git-files-commit temp invalid #'ignore)))
      (should-not (directory-files dir nil directory-files-no-dot-files-regexp))
      (should (traceforge-git-files-remove temp))
      (should (traceforge-git-files-remove diff)))))

(ert-deftest tf-gf-commit-interrupted ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root 'commit))
           (dir (traceforge-git-files-directory temp))
           (path (expand-file-name "paths" dir))
           (msg (expand-file-name "message" dir)))
      (tf-gf-denied "撤權"
        (traceforge-git-files-commit temp tf-gf-content (lambda () (user-error "撤權"))))
      (should-not (file-exists-p path))
      (tf-gf-denied "撤權"
        (traceforge-git-files-commit temp tf-gf-content (lambda () (when (file-exists-p path) (user-error "撤權")))))
      (should (file-exists-p path))
      (should-not (file-exists-p msg))
      (should (traceforge-git-files-remove temp))
      (should-not (file-exists-p dir)))))

(ert-deftest tf-gf-commit-foreign ()
  (tf-gf-lab
    (let* ((temp (traceforge-git-files-create root 'commit))
           (dir (traceforge-git-files-directory temp))
           (msg (expand-file-name "message" dir)))
      (write-region "keep" nil msg nil 'silent)
      (should-error (traceforge-git-files-commit temp tf-gf-content #'ignore) :type 'file-error)
      (should-not (traceforge-git-files-remove temp))
      (should-not (file-exists-p (expand-file-name "paths" dir)))
      (should (equal (tf-gf-read msg) "keep"))
      (delete-file msg)
      (should (traceforge-git-files-remove temp)))))

(defun tf-gf-run ()
  "在原生視窗執行比較檔案測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-gf-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-gf-run 95)
