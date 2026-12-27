;;; traceforge-git-command.el --- Git 加入、提交命令與試跑核對 -*- lexical-binding: t; -*-
(require 'traceforge-git-query)
(require 'traceforge-git-marks)

(defconst traceforge-git-command--flags
  '("index.lock" "MERGE_HEAD" "CHERRY_PICK_HEAD" "REVERT_HEAD" "rebase-merge" "rebase-apply" "sequencer"))
(defconst traceforge-git-command--identity
  '("GIT_AUTHOR_NAME" "GIT_AUTHOR_EMAIL" "GIT_AUTHOR_DATE"
    "GIT_COMMITTER_NAME" "GIT_COMMITTER_EMAIL" "GIT_COMMITTER_DATE"))

(defun traceforge-git-command--directory (paths names)
  "核對 PATHS 是同一本機目錄中依 NAMES 排列的檔案，傳回目錄。"
  (let* ((case-fold-search nil)
         (path (car paths))
         (dir (and (stringp path) (string-match (rx bos (in "A-Za-z") ":/" (* nonl) "/") path)
                   (match-string 0 path))))
    (unless (and dir (not (string-match-p (rx (or (in "\0-\37\\:*?\"<>|") "//" "/./" "/../"
                                                    (not (in "\0-\U0010ffff"))))
                                          (substring dir 2)))
                 (equal paths (mapcar (lambda (name) (concat dir name)) names)))
      (user-error "Git 回報的檔案路徑不符"))
    dir))

(defun traceforge-git-command-paths (bytes)
  "依要求順序解析 Git 預查輸出 BYTES，傳回七個絕對路徑。"
  (unless (and (stringp bytes) (not (multibyte-string-p bytes)) (string-suffix-p "\n" bytes))
    (user-error "Git 預查輸出格式錯誤"))
  (let ((paths (split-string (decode-coding-string (substring bytes 0 -1) 'utf-8-unix) "\n" nil)))
    (traceforge-git-command--directory paths traceforge-git-command--flags)
    paths))

(defun traceforge-git-command--submit (files dry)
  "以 FILES 組成提交參數，DRY 時隔離掛鉤並只列出試跑結果。"
  (unless (consp files) (user-error "找不到提交檔案"))
  (let ((dir (traceforge-git-command--directory (list (car files) (cdr files)) '("paths" "message"))))
    (append '("-c" "i18n.commitEncoding=UTF-8" "-c" "gc.auto=0" "-c" "maintenance.auto=false")
            (when dry (list "-c" "status.renames=false" "-c" (concat "core.hooksPath=" dir)))
            (list "commit" "--only" "--cleanup=whitespace" (concat "--file=" (cdr files))
                  (concat "--pathspec-from-file=" (car files)) "--pathspec-file-nul")
            (when dry '("--dry-run" "--porcelain" "-z" "--untracked-files=no")))))

(defun traceforge-git-command-settings (phase &optional files)
  "為 PHASE 與 FILES 準備 Git 引數、環境設定及移除清單。"
  (let ((args (pcase phase
                ('inspect (append '("rev-parse" "--path-format=absolute")
                                  (cl-loop for name in traceforge-git-command--flags
                                           append (list "--git-path" name))))
                ('add
                 (traceforge-git-command--directory (list files) '("paths"))
                 (list "-c" "add.ignoreErrors=false" "add"
                       (concat "--pathspec-from-file=" files) "--pathspec-file-nul"))
                ((or 'trial 'diagnose 'commit) (traceforge-git-command--submit files (not (eq phase 'commit))))
                (_ (user-error "未知的 Git 提交階段"))))
        (env (cons "GIT_TERMINAL_PROMPT=0"
                   (when (memq phase '(inspect trial)) '("GIT_REDIRECT_STDERR=NUL")))))
    (list :arguments (append '("--no-pager")
                             (unless (eq phase 'commit) '("--no-lazy-fetch"))
                             (when (eq phase 'inspect) '("--no-replace-objects"))
                             '("-c" "core.fsmonitor=false") args)
          :environment env
          :unset-environment (seq-remove (lambda (name) (member (upcase name) traceforge-git-command--identity))
                                          (traceforge-git-query-excluded env)))))

(defun traceforge-git-command--expected (marks)
  "將已核對的 MARKS 展開為 Git 試跑應列出的路徑與狀態。"
  (let ((expected (make-hash-table :test #'equal :size (traceforge-git-marks-count marks))))
    (dolist (row (traceforge-git-marks-selected marks))
      (let ((kind (pcase (traceforge-git-marks-kind row)
                    ('modify ?M) ('add ?A) ('delete ?D)
                    ('rename
                     (puthash (encode-coding-string (traceforge-git-entry-original row) 'utf-8-unix) ?D expected)
                     ?A)
                    (_ (user-error "勾選的變更種類無效")))))
        (puthash (encode-coding-string (traceforge-git-entry-path row) 'utf-8-unix) kind expected)))
    (when (zerop (hash-table-count expected)) (user-error "請先勾選檔案"))
    expected))

(defun traceforge-git-command--reject (reason path)
  "用 REASON 提示試跑路徑 PATH 的問題。"
  (user-error "%s，請重新確認 %s" reason (decode-coding-string path 'utf-8-unix)))

(defun traceforge-git-command-verify (marks bytes)
  "核對 Git 成功試跑的 BYTES，只有與 MARKS 完全一致時才回傳 t。"
  (unless (and (stringp bytes) (not (multibyte-string-p bytes)))
    (user-error "Git 試跑輸出格式錯誤"))
  (let* ((expected (traceforge-git-command--expected marks))
         (seen (make-hash-table :test #'equal :size (hash-table-count expected)))
         (start 0))
    (while (< start (length bytes))
      (let* ((end (string-search "\0" bytes start))
             (index (aref bytes start))
             (path (substring bytes (min (+ start 3) (or end (length bytes))) end)))
        (unless (and end (not (string-empty-p path)) (= (aref bytes (+ start 2)) ?\s)
                     (memq index '(?\s ?A ?M ?D))
                     (let ((state (aref bytes (1+ start))))
                       (or (<= ?A state ?Z) (<= ?a state ?z) (and (= state ?\s) (/= index ?\s)))))
          (traceforge-git-command--reject "Git 試跑輸出格式錯誤" path))
        (when (gethash path seen) (traceforge-git-command--reject "Git 試跑路徑重複" path))
        (puthash path t seen)
        (unless (= index ?\s)
          (unless (eq index (gethash path expected))
            (traceforge-git-command--reject "Git 試跑多出檔案或變更種類不符" path))
          (remhash path expected))
        (setq start (1+ end))))
    (maphash (lambda (path _) (traceforge-git-command--reject "Git 試跑缺少勾選檔案" path)) expected)
    t))

(provide 'traceforge-git-command)
;;; traceforge-git-command.el ends here
