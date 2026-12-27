;;; code-mereology-leaf: lisp/sd-leaf-git-command.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-git-marks)
(require 'traceforge-git-command nil t)

(defconst tf-cc-dir "C:/資料 [1]/提交 😀/")
(defconst tf-cc-pair (cons (concat tf-cc-dir "paths") (concat tf-cc-dir "message")))
(defconst tf-cc-flags '("index.lock" "MERGE_HEAD" "CHERRY_PICK_HEAD" "REVERT_HEAD"
                         "rebase-merge" "rebase-apply" "sequencer"))

(defun tf-cc-bytes (text)
  "將 TEXT 轉為 Git 原始位元組。"
  (encode-coding-string text 'utf-8-unix))

(ert-deftest tf-cc-settings ()
  (dolist (phase '(inspect trial diagnose commit))
    (let* ((inspect (eq phase 'inspect)) (dry (memq phase '(trial diagnose)))
           (settings (traceforge-git-command-settings phase (unless inspect tf-cc-pair)))
           (args (plist-get settings :arguments))
           (env (plist-get settings :environment)))
      (should (equal env (append '("GIT_TERMINAL_PROMPT=0")
                                 (when (memq phase '(inspect trial)) '("GIT_REDIRECT_STDERR=NUL")))))
      (should
       (equal args
              (append
               '("--no-pager")
               (unless (eq phase 'commit) '("--no-lazy-fetch"))
               (when inspect '("--no-replace-objects"))
               '("-c" "core.fsmonitor=false")
               (if inspect
                   (append '("rev-parse" "--path-format=absolute")
                           (cl-loop for flag in tf-cc-flags append (list "--git-path" flag)))
                 (append
                  '("-c" "i18n.commitEncoding=UTF-8"
                    "-c" "gc.auto=0" "-c" "maintenance.auto=false")
                  (when dry (list "-c" "status.renames=false" "-c" (concat "core.hooksPath=" tf-cc-dir)))
                  (list "commit" "--only" "--cleanup=whitespace"
                        (concat "--file=" (cdr tf-cc-pair)) (concat "--pathspec-from-file=" (car tf-cc-pair))
                        "--pathspec-file-nul")
                  (when dry '("--dry-run" "--porcelain" "-z" "--untracked-files=no")))))))
      (when (eq phase 'commit)
        (dolist (prefix '("--literal-pathspecs" "--no-lazy-fetch" "--no-replace-objects"
                          "core.hooksPath=" "--no-verify" "--no-gpg-sign" "GIT_ALLOW_PROTOCOL=" "GIT_REDIRECT_STDERR="))
          (should-not (seq-some (lambda (arg) (string-prefix-p prefix arg)) (append args env))))))))

(ert-deftest tf-cc-environment ()
  (let ((initial-environment
         '("git_author_name=A" "GIT_AUTHOR_EMAIL=b" "GIT_AUTHOR_DATE=c"
           "GIT_COMMITTER_NAME=d" "GIT_COMMITTER_EMAIL=e" "GIT_COMMITTER_DATE=f"
           "Git_Dir=elsewhere" "GIT_CONFIG_COUNT=3" "Git_Author_Name_Extra=no" "GIT_INDEX_FILE=other"
           "GIT_ALLOW_PROTOCOL=file" "GIT_REDIRECT_STDERR=log" "Git_Terminal_Prompt=1" "PATH=x")))
    (dolist (phase '(inspect trial diagnose commit))
      (let* ((settings (traceforge-git-command-settings phase (unless (eq phase 'inspect) tf-cc-pair)))
             (names (plist-get settings :unset-environment)))
        (should (equal (sort (copy-sequence names) #'string<)
                       (sort (append '("Git_Dir" "GIT_CONFIG_COUNT" "Git_Author_Name_Extra" "GIT_INDEX_FILE"
                                       "GIT_ALLOW_PROTOCOL")
                                     (when (memq phase '(diagnose commit)) (list "GIT_REDIRECT_STDERR"))) #'string<))))))
  (let ((initial-environment nil))
    (should-not (plist-get (traceforge-git-command-settings 'commit tf-cc-pair) :unset-environment))))

(ert-deftest tf-cc-settings-denied ()
  (should-error (traceforge-git-command-settings 'other tf-cc-pair) :type 'user-error)
  (dolist (pair '(nil ("paths" . "message") ("C:/a/paths" . "C:/b/message") ("C:/a/pre-commit" . "C:/a/message")
                  ("//host/x/paths" . "//host/x/message") ("C:/a/paths" . "C:/a/post-index-change")))
    (dolist (phase '(trial diagnose commit))
      (should-error (traceforge-git-command-settings phase pair) :type 'user-error))))

(ert-deftest tf-cc-add ()
  (let* ((initial-environment '("GIT_INDEX_FILE=x" "Git_Literal_Pathspecs=1" "GIT_REDIRECT_STDERR=NUL"
                                "GIT_AUTHOR_EMAIL=a" "GIT_DIR=y" "PATH=z"))
         (settings (traceforge-git-command-settings 'add (car tf-cc-pair))))
    (should (equal (plist-get settings :arguments)
                   (list "--no-pager" "--no-lazy-fetch" "-c" "core.fsmonitor=false" "-c" "add.ignoreErrors=false"
                         "add" (concat "--pathspec-from-file=" (car tf-cc-pair)) "--pathspec-file-nul")))
    (should (equal (plist-get settings :environment) '("GIT_TERMINAL_PROMPT=0")))
    (should (equal (sort (copy-sequence (plist-get settings :unset-environment)) #'string<)
                   '("GIT_DIR" "GIT_INDEX_FILE" "GIT_REDIRECT_STDERR" "Git_Literal_Pathspecs")))))

(ert-deftest tf-cc-add-denied ()
  (dolist (bad (list nil "paths" "temp/paths" "//host/t/paths" "C:/x/../paths" "C:/a/paths\0"
                     (cdr tf-cc-pair) tf-cc-pair))
    (should-error (traceforge-git-command-settings 'add bad) :type 'user-error))
  (dolist (phase '(trial diagnose commit))
    (should-error (traceforge-git-command-settings phase (car tf-cc-pair)) :type 'user-error)))

(defun tf-cc-paths (dir)
  "為模擬管理目錄 DIR 準備完整的預查回報。"
  (concat (mapconcat (lambda (name) (concat dir name)) tf-cc-flags "\n") "\n"))

(ert-deftest tf-cc-paths ()
  (dolist (dir '("C:/原始 [1]😀/.git/" "D:/main/.git/worktrees/edit/"))
    (should (equal (traceforge-git-command-paths (tf-cc-bytes (tf-cc-paths dir)))
                   (mapcar (lambda (flag) (concat dir flag)) tf-cc-flags))))
  (let ((valid (tf-cc-paths "C:/x/")))
    (dolist (bad (list "" (tf-cc-paths ".git/") (tf-cc-paths "//host/x/") (tf-cc-paths "C:/../")
                       (substring valid 0 -1) (substring valid (1+ (string-search "\n" valid)))
                       (concat valid "C:/x/extra\n") (concat (unibyte-string 255) valid)
                       (replace-regexp-in-string "C:/x/MERGE_HEAD" "D:/y/MERGE_HEAD" valid t t)
                       (replace-regexp-in-string "MERGE_HEAD" "merge_head" valid t t)))
      (should-error (traceforge-git-command-paths bad) :type 'user-error))))

(defun tf-cc-marks (&rest rows)
  "按 ROWS 提供的變更建立全選清單。"
  (let ((marks (traceforge-git-marks-create)))
    (pcase-dolist (`(,xy ,path . ,old) rows)
      (traceforge-git-marks-add marks (make-traceforge-git-entry :path path :xy xy :original (car old)) nil))
    (when rows (traceforge-git-marks-toggle marks 'changes))
    marks))

(ert-deftest tf-cc-verify ()
  (should (traceforge-git-command-verify (tf-cc-marks '(".M" "a")) "MM a\0"))
  (pcase-dolist (`(,xy ,kind)
                 '((".M" "M") ("M." "M") ("MM" "M") ("A." "A") ("AM" "A") (".D" "D") ("D." "D")))
    (should (traceforge-git-command-verify
             (tf-cc-marks (list xy "甲 [1]😀"))
             (tf-cc-bytes (concat " A intent\0" kind "  甲 [1]😀\0 M sub\0 D keep\0")))))
  (dolist (xy '("R." "RM"))
    (should (traceforge-git-command-verify
             (tf-cc-marks (list xy "--新" "舊") '(".M" " b"))
             (tf-cc-bytes "M   b\0A  --新\0 M keep\0D  舊\0")))))

(ert-deftest tf-cc-mismatch ()
  (pcase-dolist (`(,bytes ,name)
                 '(("M  a\0A  b\0" "b") ("M  a\0M  a\0" "a") (" M a\0" "a")
                   ("D  a\0" "a") ("M  A\0" "A") ("M  a" "a") ("M  a\0 M a\0" "a")))
    (let ((reason (should-error (traceforge-git-command-verify (tf-cc-marks '("MM" "a")) bytes)
                                :type 'user-error))
          (case-fold-search nil))
      (should (string-search name (error-message-string reason)))))
  (dolist (bad '("A  new\0" "M  old\0A  new\0" "D  old\0" "R  new\0old\0"))
    (should-error (traceforge-git-command-verify (tf-cc-marks '("RM" "new" "old")) bad) :type 'user-error)))

(ert-deftest tf-cc-malformed ()
  (dolist (bad '("" "\0" "   keep\0M  a\0" "M a\0" "m  a\0" "M  \0" "M  a\0\0" "M  a\0 M \0"
                 "M  a\0 M keep" "M  a\0UU b\0" "warning\nM  a\0" "M  a\0M! b\0"))
    (should-error (traceforge-git-command-verify (tf-cc-marks '(".M" "a")) bad) :type 'user-error))
  (should-error (traceforge-git-command-verify (tf-cc-marks) " M keep\0") :type 'user-error))
