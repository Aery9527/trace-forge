;;; traceforge-git-query.el --- 讀取 Git 狀態與原始版本 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)

(declare-function traceforge-run-console-prepare "traceforge-run-console" (config source))
(declare-function traceforge-run-console-start "traceforge-run-console" (request callback))
(declare-function traceforge-run-console-stop "traceforge-run-console" ())

(declare-function traceforge-git-files-create "traceforge-git-files" (root &optional purpose))
(declare-function traceforge-git-files-disk "traceforge-git-files" (source root path))
(declare-function traceforge-git-files-diff "traceforge-git-files" (temp pair authorize))
(declare-function traceforge-git-files-directory "traceforge-git-files" (temp))
(declare-function traceforge-git-files-remove "traceforge-git-files" (temp))
(declare-function traceforge-git-files-decode "traceforge-git-files" (bytes))
(declare-function traceforge-git-patch-prepare "traceforge-git-patch" (old new))
(declare-function traceforge-git-patch-parse "traceforge-git-patch" (pair bytes))
(declare-function traceforge-git-patch-state "traceforge-git-patch" (pair))

(cl-defstruct traceforge-git-entry
  "工作樹中的一筆變更。"
  path                                  ; 工作樹相對路徑，只顯示狀態時不可用於檔案操作。
  original                              ; 更名前的路徑。
  xy                                    ; 暫存區和工作樹的狀態。
  oid                                   ; HEAD 或衝突第 2 階段的物件識別碼，缺少時為 nil。
  limited)                              ; 只能顯示狀態的原因，允許比較時為 nil。

(defconst traceforge-git-query--invalid "Git 變更清單格式錯誤")
(defvar traceforge-git-query--budget 0.012 "每批清單的目標處理秒數。")
(defconst traceforge-git-query--max-rows 10000)
;; rx 的最外層選擇式不一定有括號，嵌入紀錄時須把兩種長度視為同一欄。
(defconst traceforge-git-query--id
  (concat "\\(?:" (rx (or (= 40 (in "0-9a-f")) (= 64 (in "0-9a-f")))) "\\)"))
(defconst traceforge-git-query--raw (rx (not (in "\0-\U0010ffff"))))
(defconst traceforge-git-query--unsafe
  (rx (or (in "\0-\37\177\\:*?\"<>|")
          (seq (or string-start "/")
               (or (seq ".git" (or "/" string-end))
                   (seq (or "con" "aux" "prn" "nul" "conin$" "conout$"
                            (seq (or "com" "lpt") (in "0-9¹²³")))
                        (* " ") (or "." "/" string-end))))
          (seq (in ". ") (or "/" string-end))
          (seq string-start "/") "//"))
  "不能從變更清單開啟的 Windows 路徑。")

(defun traceforge-git-query-display-path (name)
  "以單行顯示 NAME，不讓控制字元影響後續欄位。"
  (replace-regexp-in-string
   (rx (in "\0-\37\177-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u206f")) "�" name t t))

(defun traceforge-git-query--path (bytes)
  "解碼 BYTES，回傳可顯示的名稱和只允許顯示狀態的原因。"
  (when (string-empty-p bytes) (user-error "%s" traceforge-git-query--invalid))
  (let ((name (decode-coding-string bytes 'utf-8-unix))
        (case-fold-search t))
    (cond
     ((string-match-p traceforge-git-query--raw name)
      (cons (replace-regexp-in-string traceforge-git-query--raw "�" name t t) "檔名不是 UTF-8"))
     ((string-match-p traceforge-git-query--unsafe name) (cons name "不支援此 Windows 路徑"))
     ((string-suffix-p "/" name) (cons name "目錄"))
     (t (list name)))))

(defun traceforge-git-query-valid-path-p (path)
  "判定 PATH 是否為符合 Windows 路徑規則的 UTF-8 相對檔名。"
  (and (stringp path) (not (string-empty-p path))
       (equal (list path) (traceforge-git-query--path (encode-coding-string path 'utf-8-unix)))))

(defun traceforge-git-query--verify (oid bytes)
  "依完整 OID 核對未經任何轉換的 BYTES。"
  (let* ((algorithm (if (length= oid 40) 'sha1 'sha256))
         (header (encode-coding-string (format "blob %d\0" (length bytes)) 'us-ascii)))
    (unless (equal oid (secure-hash algorithm (concat header bytes)))
      (user-error "Git 物件內容與識別碼不符")))
  bytes)

;; 三種已追蹤紀錄固定擷取狀態、子模組、所有模式、基準物件和路徑。
(defun traceforge-git-query--pattern (kind xy objects)
  "依 KIND、XY 與 OBJECTS 建立單筆 porcelain v2 的格式。"
  (concat "\\`" kind " \\(" xy "\\) \\(N\\.\\.\\.\\|S[C.][M.][U.]\\) "
          "\\(\\(?:\\(?:000000\\|100644\\|100755\\|120000\\|160000\\) \\)\\{" (if (equal kind "u") "4" "3") "\\}\\)"
          objects "\\([^\0]+\\)\\'"))

(defconst traceforge-git-query--formats
  (let* ((oid traceforge-git-query--id)
         (pair (concat "\\(" oid "\\) " oid " ")))
    (list (cons ?1 (traceforge-git-query--pattern "1" "[.MTAD][.MTAD]" pair))
          (cons ?2 (traceforge-git-query--pattern
                    "2" "\\(?:[RC][.MTD]\\|[.MTAD][RC]\\)"
                    (concat pair "[RC]\\(?:100\\|[0-9][0-9]?\\) ")))
          (cons ?u (traceforge-git-query--pattern
                    "u" "\\(?:DD\\|AU\\|UD\\|UA\\|DU\\|AA\\|UU\\)"
                    (concat oid " " pair))))))

(defun traceforge-git-query--tracked (line old)
  "解析已追蹤紀錄 LINE，OLD 是更名或複製的原始路徑位元組。"
  (let ((pattern (alist-get (aref line 0) traceforge-git-query--formats)))
    (unless (and pattern (string-match pattern line))
      (user-error "%s" traceforge-git-query--invalid)))
  (let* ((xy (match-string 1 line))
         (sub (match-string 2 line))
         (modes (match-string 3 line))
         (oid (match-string 4 line))
         (name (traceforge-git-query--path (match-string 5 line)))
         (original (and old (traceforge-git-query--path old))))
    (when (equal xy "..") (user-error "%s" traceforge-git-query--invalid))
    (make-traceforge-git-entry
     :xy xy :path (car name) :original (car original)
     :oid (unless (string-match-p "\\`0+\\'" oid) oid)
     :limited (or (cdr name) (cdr original)
                  (and (or (equal (aref sub 0) ?S) (string-search "160000" modes)) "子模組")
                  (and (string-search "120000" modes) "符號連結")))))

(defun traceforge-git-query--line (line old)
  "解析一筆完整的 LINE 與可能的原路徑 OLD。"
  (if (string-prefix-p "? " line)
      (let ((name (traceforge-git-query--path (substring line 2))))
        (make-traceforge-git-entry :path (car name) :xy "??" :limited (cdr name)))
    (traceforge-git-query--tracked line old)))

(cl-defstruct traceforge-git-scan
  "尚未交付的變更或分支清單。"
  bytes head                            ; 完整的原始輸出及待核對的版本與分支。
  (at 0) (count 0) rows)                ; 下一筆位置、已解析筆數與反向排列的紀錄。

(defun traceforge-git-query--headers (scan)
  "核對 SCAN 的兩個必要標頭，先保留可能有歧義的分支名。"
  (let* ((bytes (traceforge-git-scan-bytes scan))
         (first (traceforge-git-query--field bytes 0))
         (next (1+ (length first)))
         (second (traceforge-git-query--field bytes next))
         (oid-key "# branch.oid ") (head-key "# branch.head "))
    (unless (and (string-prefix-p oid-key first) (string-prefix-p head-key second)
                 (> (length second) (length head-key)))
      (user-error "%s" traceforge-git-query--invalid))
    (let* ((raw (substring first (length oid-key)))
           (oid (unless (equal raw "(initial)") (traceforge-git-query--oid raw)))
           (branch (decode-coding-string (substring second (length head-key)) 'utf-8-unix)))
      (setf (traceforge-git-scan-head scan) (cons oid branch)
            (traceforge-git-scan-at scan) (+ next 1 (length second))))))

(defun traceforge-git-query--batch (scan)
  "從 SCAN 的下一筆開始解析，完成時回傳 t。最後一批才還原 Git 的順序。"
  (let ((case-fold-search nil)
        (deadline (+ (float-time) traceforge-git-query--budget))
        (bytes (traceforge-git-scan-bytes scan))
        (at nil)
        (count (traceforge-git-scan-count scan))
        (rows (traceforge-git-scan-rows scan))
        (more t))
    (unless (traceforge-git-scan-head scan) (traceforge-git-query--headers scan))
    (setq at (traceforge-git-scan-at scan))
    (while (and more (< at (length bytes)))
      (let* ((line (traceforge-git-query--field bytes at))
             (next (+ at 1 (length line))))
        (setq at next)
        (if (and (zerop count) (string-prefix-p "# " line))
            (when (string-match-p (rx bos "# branch." (or "oid" "head") (or " " eos)) line)
              (user-error "%s" traceforge-git-query--invalid))
          (when (> (cl-incf count) traceforge-git-query--max-rows)
            (user-error "Git 變更超過 %d 筆" traceforge-git-query--max-rows))
          (let ((old (and (= (aref line 0) ?2) (traceforge-git-query--field bytes next))))
            (push (traceforge-git-query--line line old) rows)
            (when old (setq at (+ next 1 (length old)))))))
      (setq more (< (float-time) deadline)))
    (let ((done (= at (length bytes))))
      (setf (traceforge-git-scan-at scan) at
            (traceforge-git-scan-count scan) count
            (traceforge-git-scan-rows scan) (if done (nreverse rows) rows))
      done)))

(defun traceforge-git-query--field (bytes at)
  "從 BYTES 的 AT 取得下一個非空欄位。"
  (let ((end (string-search "\0" bytes at)))
    (unless (and end (> end at)) (user-error "%s" traceforge-git-query--invalid))
    (substring bytes at end)))

(cl-defstruct traceforge-git-job
  "一次查詢的授權、程序與尚未交付的資料。"
  root token                            ; 提出要求時的工作台與信任識別子。
  source program oid                    ; 安裝目錄、Git 完整路徑、選用的版本。
  blobs                                 ; 提交內比較的兩側物件識別碼，缺側為 nil。
  disk base pair files                  ; 比較時的磁碟請求、原始版本、兩側內容及暫存位置。
  callback timer                        ; 交付前先解除回呼及期限。
  reservation notified                  ; 選用的預約識別物件與是否已通知。
  details                               ; 查詢詳情時起初為 t，之後保存詳情直到變更查詢結束。
  skip path                             ; 歷史查詢略過的筆數及選用的相對檔名。
  branches                              ; 分支查詢起初為 t，再記錄原始引用名或 detached。
  owner phase                           ; 目前階段的專用緩衝區與命令種類。
  scan resume head                      ; 分批解析進度、續跑計時器、成功交付的版本與分支。
  (size 0) parts)                       ; 此階段已收到的位元組總數及片段，最新在前。

(defvar traceforge-git-query--current nil "唯一仍可交付的查詢。")
(defconst traceforge-git-query--wrong-root "請改開 Git 工作樹根目錄")
(defconst traceforge-git-query--no-repo "目前專案沒有 Git 儲存庫")
(defconst traceforge-git-query--trust "請先信任目前專案再查詢 Git")

(defvar traceforge-git-query--reservation nil "目前保留查詢位置的識別物件。")

(cl-defstruct traceforge-git-ref
  "本機或遠端追蹤分支，名稱無法解碼時提供只供瀏覽的原因。"
  name oid target upstream reason)

(cl-defstruct traceforge-git-revision
  "單筆提交版本、父版本、作者、作者時間、主旨與選用的歷史檔名。"
  oid parents author time subject path)

(cl-defstruct traceforge-git-details
  "一筆提交的身分、版本與顯示訊息。"
  oid parents author email time committer committer-email commit-time message truncated
  changes changes-error)

(cl-defstruct traceforge-git-change
  "提交中的檔案變更。路徑限制與內容比較限制分開判斷。"
  status path old mode old-mode oid old-oid limited reason path-reason)

(cl-defstruct traceforge-git-page
  "固定的歷史起點、本頁提交、下一頁首筆版本與是否已達檔案歷史上限。"
  start rows next truncated)

(cl-defstruct traceforge-git-refs
  "目前分支與 Git 列出的分支。"
  current rows)

(defun traceforge-git-query-busy-p ()
  "判斷是否有使用中或預約中的查詢。"
  (and (or traceforge-git-query--current traceforge-git-query--reservation) t))

(defun traceforge-git-query-reserve ()
  "預約閒置的 Git 查詢位置，回傳本次的識別物件。"
  (when (or traceforge-git-query--current traceforge-git-query--reservation)
    (user-error "Git 忙碌中，請稍後再試"))
  (setq traceforge-git-query--reservation (list t)))

(defun traceforge-git-query-release (reservation)
  "釋放 RESERVATION，若查詢仍在進行或識別物件不符則回傳 nil。"
  (when (and reservation (eq reservation traceforge-git-query--reservation)
             (not traceforge-git-query--current))
    (setq traceforge-git-query--reservation nil)
    t))

(defun traceforge-git-query--available (reservation)
  "只有持相同 RESERVATION 的清單查詢才可使用已預約的位置。"
  (unless (and (eq reservation traceforge-git-query--reservation)
               (not (and reservation traceforge-git-query--current)))
    (user-error "Git 忙碌或預約已失效，請稍後再試")))

(defun traceforge-git-query--authorize (job)
  "核對 JOB 的工作樹及信任識別子。"
  (traceforge-git-query-authorize (traceforge-git-job-root job) (traceforge-git-job-token job)))

(defun traceforge-git-query-authorize (root token)
  "核對 ROOT 與 TOKEN 的授權，含專案內明確標示為安全預覽的目錄。"
  (let ((locations (traceforge-trust-locations)))
    (unless (and root token (eq token (traceforge-trust-ui-session))
                 (equal root (traceforge-workbench-root))
                 (eq 'trusted (car (traceforge-trust-match root locations))))
      (user-error "%s" traceforge-git-query--trust))
    (when (seq-some (lambda (entry)
                      (and (eq (cdr entry) 'preview)
                           (string-prefix-p (file-name-as-directory root) (car entry) t)))
                    locations)
      (user-error "專案內有安全預覽目錄，無法查詢整個工作樹"))))

(defun traceforge-git-query--repository (root)
  "拒絕缺少儲存庫的 ROOT，不從上層儲存庫查詢內容。"
  (unless (file-exists-p (expand-file-name ".git" root))
    (user-error "%s" (if (locate-dominating-file root ".git")
                         traceforge-git-query--wrong-root traceforge-git-query--no-repo))))

(defun traceforge-git-query--trusted-p (job)
  "核對 JOB 的信任狀態，無法確認時拒絕。"
  (condition-case nil (progn (traceforge-git-query--authorize job) t)
    ((error quit) nil)))

(defun traceforge-git-query--authorized-p (job)
  "只有 JOB 仍是目前工作且授權持續有效才允許後續操作。"
  (and job (eq job traceforge-git-query--current) (traceforge-git-query--trusted-p job)))

(defun traceforge-git-query-program (root)
  "只允許明確的本機 Git，拒絕直接從工作樹 ROOT 啟動。"
  (let* ((base (getenv "ProgramFiles"))
         (exe (or (getenv "TRACEFORGE_GIT") (and base (expand-file-name "Git/cmd/git.exe" base)))))
    (unless (and exe (string-match-p "\\`[a-zA-Z]:[/\\\\]" exe)
                 (string-suffix-p ".exe" exe t) (file-regular-p exe)
                 (not (file-in-directory-p exe root)))
      (user-error "找不到可用的 Git，請用 TRACEFORGE_GIT 指定專案外的 Git for Windows 完整路徑"))
    (expand-file-name exe)))

(defun traceforge-git-query--environment (phase)
  "提供 PHASE 的唯讀設定，只有根目錄檢查保留診斷。"
  (append '("LC_ALL=C" "GIT_ALLOW_PROTOCOL=" "GIT_TERMINAL_PROMPT=0")
          (unless (eq phase 'root) '("GIT_REDIRECT_STDERR=NUL"))))

(defun traceforge-git-query-excluded (environment)
  "排除初始環境中的 Git 覆寫，保留由 ENVIRONMENT 直接取代的項目。"
  (let (names)
    (dolist (field initial-environment names)
      (when-let* (((string-prefix-p "GIT_" field t))
                  (end (string-search "=" field))
                  (prefix (substring field 0 (1+ end)))
                  ((not (seq-some (lambda (pair) (string-prefix-p prefix pair t)) environment))))
        (push (substring field 0 end) names)))))

(defun traceforge-git-query--log-arguments (job phase)
  "為 JOB 產生 PHASE 的歷史或詳情引數。檔名只能放在選項終止符後。"
  (let ((path (traceforge-git-job-path job)) (skip (traceforge-git-job-skip job)))
    (append (when path '("--literal-pathspecs" "-c" "diff.orderFile=NUL" "-c" "diff.renameLimit=1000"))
            '("log" "--no-use-mailmap" "--no-decorate" "--no-color" "--no-show-signature"
              "--no-notes")
            (if path
                '("--follow" "--find-renames=50%" "-l1000" "--no-ext-diff" "--no-textconv"
                  "--no-relative" "--no-diff-merges" "--root" "--name-status")
              '("--no-patch"))
            '("--encoding=UTF-8" "-z")
            (if (eq phase 'details)
                '("--no-walk" "--max-count=1" "--format=%H%x00%P%x00%an%x00%ae%x00%at%x00%cn%x00%ce%x00%ct%x00%B")
              (cons "--format=%H%x00%P%x00%an%x00%at%x00%s"
                    (if path (list (format "--max-count=%d" (+ skip 101)))
                      (list "--max-count=101" (format "--skip=%d" skip)))))
            (list "--end-of-options" (traceforge-git-job-oid job) "--")
            (when path (list path)))))

(defun traceforge-git-query--arguments (job phase)
  "建立 JOB 在 PHASE 的完整引數。"
  (append '("--no-pager" "--no-optional-locks" "--no-lazy-fetch" "--no-replace-objects"
            "-c" "core.fsmonitor=false")
          (pcase phase
            ('root '("rev-parse" "--show-prefix" "--show-toplevel"))
            ('tip '("rev-parse" "--verify" "--quiet" "HEAD^{commit}"))
            ((or 'log 'details) (traceforge-git-query--log-arguments job phase))
            ('parents (list "cat-file" "commit" (traceforge-git-job-oid job)))
            ('changes
             (let ((parent (car (traceforge-git-details-parents (traceforge-git-job-details job)))))
               (append '("diff-tree" "-r" "--raw" "-z" "--no-commit-id" "--no-abbrev"
                         "--no-ext-diff" "--no-textconv" "--ignore-submodules=none" "--no-color"
                         "--no-relative" "-O" "NUL" "--find-renames=50%" "-l1000")
                       (if parent (list "--end-of-options" parent) '("--root" "--end-of-options"))
                       (list (traceforge-git-job-oid job) "--"))))
            ('status '("status" "--branch" "--no-ahead-behind" "--no-show-stash" "--porcelain=v2" "-z"
                       "--untracked-files=all" "--renames" "--ignore-submodules=dirty"))
            ('symbol '("symbolic-ref" "--quiet" "HEAD"))
            ('refs '("for-each-ref" "--count=10001" "--sort=refname"
                     "--format=%(refname)%00%(objectname)%00%(symref)%00%(upstream)%00%(HEAD)"
                     "refs/heads" "refs/remotes"))
            ((or 'blob 'left 'right)
             (list "cat-file" "blob"
                   (pcase phase
                     ('left (car (traceforge-git-job-blobs job)))
                     ('right (cdr (traceforge-git-job-blobs job)))
                     (_ (traceforge-git-job-oid job))))))))

(defun traceforge-git-query--root (job bytes)
  "比對 JOB 與 BYTES 回報的前綴和實際工作樹根，防止工作樹另指其他位置。"
  (let ((text (decode-coding-string bytes 'utf-8-unix)))
    (unless (and (string-match "\\`\n\\([a-zA-Z]:/[^\0\n\r]+\\)\n\\'" text)
                 (file-equal-p (match-string 1 text) (traceforge-git-job-root job)))
      (user-error "%s" traceforge-git-query--wrong-root))))

(defun traceforge-git-query--release (job)
  "解除 JOB 的目前階段，避免上一階段的結束通知影響新程序。"
  (let ((owner (traceforge-git-job-owner job)))
    (setf (traceforge-git-job-owner job) nil
          (traceforge-git-job-parts job) nil
          (traceforge-git-job-size job) 0)
    (when (buffer-live-p owner)
      (with-current-buffer owner
        (traceforge-run-console-stop)
        (kill-buffer owner)))))

(defun traceforge-git-query-active-p (job)
  "JOB 是否仍是尚未交付的查詢，只核對身分。"
  (and job (eq job traceforge-git-query--current)))

(defvar traceforge-git-query--pending nil "清理未完成的暫存識別物件與計時器。")
(defconst traceforge-git-query--delay 0.1)
(defconst traceforge-git-query--retries 3)

(defun traceforge-git-query--unhook ()
  "查詢與暫存資料都已釋放時，不必再監聽結束。"
  (unless (or traceforge-git-query--current traceforge-git-query--pending)
    (remove-hook 'kill-emacs-hook #'traceforge-git-query--shutdown)))

(defun traceforge-git-query--clean (files)
  "嘗試釋放 FILES，不讓清理錯誤中斷查詢的收尾。"
  (condition-case nil (traceforge-git-files-remove files) ((error quit) nil)))

(defun traceforge-git-query--warn (files)
  "指出 FILES 中無法確認已清理的暫存目錄。"
  (display-warning 'traceforge
                   (format "無法確認已清除 Git 暫存檔 %s" (traceforge-git-files-directory files))))

(defun traceforge-git-query--retry (files remaining)
  "清理 FILES，允許另外嘗試 REMAINING 次。計時器不保留查詢物件。"
  (setq traceforge-git-query--pending (assq-delete-all files traceforge-git-query--pending))
  (unless (traceforge-git-query--clean files)
    (if (zerop remaining)
        (traceforge-git-query--warn files)
      (add-hook 'kill-emacs-hook #'traceforge-git-query--shutdown)
      (push (cons files (run-at-time traceforge-git-query--delay nil
                                     #'traceforge-git-query--retry files (1- remaining)))
            traceforge-git-query--pending)))
  (traceforge-git-query--unhook))

(defun traceforge-git-query-cleanup (files)
  "清除本次建立的 FILES，必要時排程重試。"
  (traceforge-git-query--retry files traceforge-git-query--retries))

(defun traceforge-git-query--shutdown ()
  "結束 Emacs 前停止查詢，所有仍被占用的目錄共享三次等待。"
  (let ((inhibit-quit t))
    (traceforge-git-query-cancel traceforge-git-query--current)
    (traceforge-git-query-flush)))

(defun traceforge-git-query-flush ()
  "僅供退出 Emacs 時同步清理所有仍在等待重試的暫存目錄。"
  (let ((inhibit-quit t))
    (let ((files (mapcar #'car traceforge-git-query--pending)))
      (mapc #'cancel-timer (mapcar #'cdr traceforge-git-query--pending))
      (setq traceforge-git-query--pending nil)
      (dotimes (_ traceforge-git-query--retries)
        (when files
          (sleep-for traceforge-git-query--delay)
          (setq files (seq-remove #'traceforge-git-query--clean files))))
      (mapc #'traceforge-git-query--warn files)
      (traceforge-git-query--unhook))))

(defun traceforge-git-query-cancel (job)
  "只終止仍在執行的 JOB，成功回傳 t，不通知完成函式。"
  (when (traceforge-git-query-active-p job)
    (let ((inhibit-quit t)
          (files (traceforge-git-job-files job)))
      (setq traceforge-git-query--current nil)
      (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-query--recheck)
      (when-let* ((timer (traceforge-git-job-timer job))) (cancel-timer timer))
      (when-let* ((resume (traceforge-git-job-resume job))) (cancel-timer resume))
      (setf (traceforge-git-job-timer job) nil (traceforge-git-job-callback job) nil
            (traceforge-git-job-scan job) nil (traceforge-git-job-resume job) nil)
      (setf (traceforge-git-job-files job) nil (traceforge-git-job-base job) nil
            (traceforge-git-job-branches job) nil (traceforge-git-job-details job) nil
            (traceforge-git-job-disk job) nil (traceforge-git-job-pair job) nil)
      (unwind-protect (traceforge-git-query--release job)
        (when files (traceforge-git-query-cleanup files))
        (traceforge-git-query--unhook)))
    t))

(defun traceforge-git-query--recheck ()
  "信任更新時立即停止失效的查詢。"
  (let ((job traceforge-git-query--current))
    (when (and job (not (traceforge-git-query--authorized-p job)))
      (if (traceforge-git-job-reservation job)
          (traceforge-git-query--finish job nil traceforge-git-query--trust)
        (traceforge-git-query-cancel job)))))

(defun traceforge-git-query--finish (job result reason)
  "有權交付才通知 JOB 的 RESULT 或 REASON。先釋放資源以允許回呼重入。"
  (let* ((callback (traceforge-git-job-callback job))
         (details (traceforge-git-job-details job))
         (scan (unless (or details (traceforge-git-job-branches job)) (traceforge-git-job-scan job))))
    (when (and (traceforge-git-query-cancel job) callback)
      (let ((trusted (traceforge-git-query--trusted-p job)))
        (when (or (traceforge-git-job-reservation job) (and trusted (not traceforge-git-query--current)))
          (unless trusted (setq result nil reason traceforge-git-query--trust))
          (when reason
            (pcase (traceforge-git-job-phase job)
              ('left (setq reason (concat "左側" reason)))
              ('right (setq reason (concat "右側" reason)))))
          (when (and trusted reason (traceforge-git-details-p details))
            (setf (traceforge-git-details-changes-error details) reason)
            (setq result details reason nil))
          (when (and scan (not reason))
            (setf (traceforge-git-job-head job) (traceforge-git-scan-head scan)))
          (setf (traceforge-git-job-notified job) t)
          (condition-case err (funcall callback result reason)
            ((error quit) (message "Git 查詢回呼失敗。%s" (error-message-string err)))))))))

(defun traceforge-git-query--timeout (job)
  "僅在 JOB 仍待交付時回報逾時。"
  (traceforge-git-query--finish job nil "Git 查詢逾時"))

(defconst traceforge-git-query--limits
  '((root 65536 "64 KiB") (symbol 65536 "64 KiB") (status 4194304 "4 MiB") (refs 4194304 "4 MiB")
    (parents 1048576 "1 MiB") (changes 4194304 "4 MiB")
    (tip 65536 "64 KiB") (log 4194304 "4 MiB") (details 1048576 "1 MiB") (blob 1048576 "1 MiB")
    (left 1048576 "1 MiB") (right 1048576 "1 MiB")
    (disk 1400000 "1,400,000 位元組") (diff 4194304 "4 MiB"))
  "各階段的位元組上限與顯示單位。")

(defun traceforge-git-query--receive (job bytes)
  "按階段累計 JOB 的 BYTES，超過上限立即停止。"
  (when (and (eq job traceforge-git-query--current)
             (eq (current-buffer) (traceforge-git-job-owner job)))
    (let ((limit (alist-get (traceforge-git-job-phase job) traceforge-git-query--limits)))
      (if (> (cl-incf (traceforge-git-job-size job) (length bytes)) (car limit))
          (traceforge-git-query--finish
           job nil (format (pcase (traceforge-git-job-phase job)
                             ((or 'left 'right) "檔案超過 %s")
                             ('blob (if (traceforge-git-job-disk job) "左側檔案超過 %s" "Git 輸出超過 %s"))
                             (_ "Git 輸出超過 %s"))
                           (cadr limit)))
        (push bytes (traceforge-git-job-parts job))))))

(defun traceforge-git-query--failure (phase bytes code)
  "將 PHASE 的診斷 BYTES 與結束碼 CODE 轉為可顯示的原因。"
  (cond
   ((eq phase 'disk) (format "無法讀取右側檔案，結束碼 %s" code))
   ((eq phase 'diff) (format "Git 比較失敗，結束碼 %s" code))
   ((memq phase '(blob left right)) (format "無法取得 Git 物件，結束碼 %s" code))
   ((string-search "dubious ownership" bytes)
    "Git 無法確認儲存庫擁有者，請檢查擁有權與 safe.directory 設定")
   ((string-search "not a git repository" bytes) traceforge-git-query--no-repo)
   (t (format "Git 查詢失敗，結束碼 %s" code))))

(defun traceforge-git-query--create (job)
  "為 JOB 建立暫存目錄，登記前若已被取消即自行清理。"
  (let* ((inhibit-quit t)
         (files (traceforge-git-files-create (traceforge-git-job-root job))))
    (unless (traceforge-git-query-active-p job)
      (traceforge-git-query-cleanup files)
      (user-error "Git 比較已取消"))
    (setf (traceforge-git-job-files job) files)))

(defun traceforge-git-query--settings (job phase)
  "取得 JOB 在 PHASE 的目錄、程式、參數及環境覆寫。"
  (pcase phase
    ('disk (traceforge-git-job-disk job))
    ('diff
     (traceforge-git-files-diff
      (traceforge-git-query--create job) (traceforge-git-job-pair job)
      (lambda ()
        (unless (traceforge-git-query--authorized-p job)
          (user-error "%s" traceforge-git-query--trust)))))
    (_ (list :directory (traceforge-git-job-root job)
             :arguments (traceforge-git-query--arguments job phase)
             :environment (traceforge-git-query--environment phase)))))

(defun traceforge-git-query--request (job phase)
  "準備 JOB 在 PHASE 的單一階段執行請求。"
  (let* ((settings (traceforge-git-query--settings job phase))
         (env (plist-get settings :environment)))
    (traceforge-run-console-prepare
     (append settings
             (unless (plist-get settings :program) (list :program (traceforge-git-job-program job)))
             (list :unset-environment (traceforge-git-query-excluded env)
                   :binary t :consume (lambda (bytes)
                                        (when (eq phase (traceforge-git-job-phase job))
                                          (traceforge-git-query--receive job bytes)))))
     (traceforge-git-job-source job))))

(defun traceforge-git-query--launch (job phase)
  "在新的專用緩衝區啟動 JOB 的 PHASE。"
  ;; 準備請求時也可能失敗，先記下本次讀取的側別。
  (setf (traceforge-git-job-phase job) phase)
  (unless (traceforge-git-query--authorized-p job)
    (user-error "%s" traceforge-git-query--trust))
  (traceforge-git-query--repository (traceforge-git-job-root job))
  (let ((request (traceforge-git-query--request job phase)))
    (traceforge-git-query--authorize job)
    (when (eq job traceforge-git-query--current)
      (setf (traceforge-git-job-owner job) (generate-new-buffer " *Git query*"))
      (with-current-buffer (traceforge-git-job-owner job)
        (traceforge-run-console-start
         request (lambda (code reason)
                   (when (eq phase (traceforge-git-job-phase job))
                     (traceforge-git-query--done job code reason))))))))

(defconst traceforge-git-query--ref-invalid "Git 分支清單格式錯誤")

(defun traceforge-git-query--ref-name (bytes)
  "核對非空引用 BYTES 的邊界，允許 Git 回報非 UTF-8 名稱。"
  (and (not (string-empty-p bytes))
       (not (string-match-p (rx (or (in "\0-\40\177~^:?*[\\") ".." "//" "@{"
                                    (seq (or bos "/") ".") (seq (or "." "/") eos)
                                    (seq ".lock" (or "/" eos)))) bytes))))

(defun traceforge-git-query--ref-text (bytes)
  "取得 BYTES 的顯示文字，缺少的欄位為 nil。"
  (unless (string-empty-p bytes)
    (replace-regexp-in-string traceforge-git-query--raw "�"
                              (decode-coding-string bytes 'utf-8-unix) t t)))

(defun traceforge-git-query--ref (name &optional oid target upstream)
  "將已核對的 NAME、OID、TARGET 與 UPSTREAM 轉成分支。"
  (let* ((text (decode-coding-string name 'utf-8-unix))
         (bad (string-match-p traceforge-git-query--raw text)))
    (make-traceforge-git-ref
     :name (if bad (traceforge-git-query--ref-text name) text)
     :oid oid :reason (and bad "分支名稱不是 UTF-8")
     :target (and target (traceforge-git-query--ref-text target))
     :upstream (and upstream (traceforge-git-query--ref-text upstream)))))

(defun traceforge-git-query--ref-line (scan head line)
  "核對 LINE 的原始名稱與 HEAD 標記，再將應顯示的分支加入 SCAN。"
  (pcase (split-string line "\0" nil)
    (`(,name ,oid ,target ,upstream ,marker)
     (let ((remote (string-prefix-p "refs/remotes/" name))
           (current (equal name head)))
       (unless (and (or remote (string-prefix-p "refs/heads/" name))
                    (traceforge-git-query--ref-name name)
                    (or (string-empty-p target) (traceforge-git-query--ref-name target))
                    (or (string-empty-p upstream) (traceforge-git-query--ref-name upstream))
                    (member marker '("*" " ")))
         (user-error "%s" traceforge-git-query--ref-invalid))
       (condition-case nil (traceforge-git-query--oid oid)
         (user-error (user-error "%s" traceforge-git-query--ref-invalid)))
       (unless (and (eq current (equal marker "*"))
                    (not (and current (traceforge-git-scan-head scan))))
         (user-error "目前分支不符，請重新整理"))
       (unless (and remote (not (string-empty-p target)))
         (let ((row (traceforge-git-query--ref name oid target upstream)))
           (push row (traceforge-git-scan-rows scan))
           (when current (setf (traceforge-git-scan-head scan) row))))))
    (_ (user-error "%s" traceforge-git-query--ref-invalid))))

(defun traceforge-git-query--refs-batch (scan head)
  "依 HEAD 解析 SCAN 的下一批分支，只在全部完成時回傳結果。"
  (let ((case-fold-search nil)
        (deadline (+ (float-time) traceforge-git-query--budget))
        (bytes (traceforge-git-scan-bytes scan))
        (at (traceforge-git-scan-at scan)) (more t))
    (while (and more (< at (length bytes)))
      (when (> (cl-incf (traceforge-git-scan-count scan)) traceforge-git-query--max-rows)
        (user-error "Git 分支超過 10,000 筆"))
      (let ((end (string-search "\n" bytes at)))
        (unless end (user-error "%s" traceforge-git-query--ref-invalid))
        (traceforge-git-query--ref-line scan head (substring bytes at end))
        (setq at (1+ end) more (< (float-time) deadline))))
    (setf (traceforge-git-scan-at scan) at)
    (when (= at (length bytes))
      (make-traceforge-git-refs
       :current (or (traceforge-git-scan-head scan)
                    (and (stringp head) (traceforge-git-query--ref head)))
       :rows (nreverse (traceforge-git-scan-rows scan))))))

(defun traceforge-git-query--branch-head (job code bytes)
  "從 CODE 和 BYTES 取得 JOB 的 HEAD 目標，分離時不指定目前分支。"
  (setf (traceforge-git-job-branches job)
        (cond
         ((and (eql code 1) (string-empty-p bytes)) 'detached)
         ((and (eql code 0) (string-prefix-p "refs/heads/" bytes) (string-suffix-p "\n" bytes)
               (let ((case-fold-search nil)) (traceforge-git-query--ref-name (substring bytes 0 -1))))
          (substring bytes 0 -1))
         (t (user-error "無法確認目前分支，請重新整理"))))
  (traceforge-git-query--release job)
  (traceforge-git-query--launch job 'refs))

(defun traceforge-git-query--symbol (job code bytes)
  "依 CODE 與 BYTES 核對 JOB 的分支名，區分同名分支、分離 HEAD 與無效指向。"
  (let* ((scan (traceforge-git-job-scan job))
         (head (traceforge-git-scan-head scan)))
    (cond
     ((and (car head) (equal (cdr head) "(detached)") (eql code 1) (string-empty-p bytes))
      (setcdr head nil))
     ((not (and (eql code 0) (equal bytes (concat "refs/heads/" (cdr head) "\n"))))
      (user-error "無法確認目前分支，請重新整理")))
    (traceforge-git-query--finish job (traceforge-git-scan-rows scan) nil)))

(defconst traceforge-git-query--change-header
  (let ((mode (rx (group (or "000000" "100644" "100755" "120000" "160000")) " "))
        (id (concat "\\(" traceforge-git-query--id "\\) ")))
    (concat (rx bos ":") mode mode id id
            (rx (group (or (in "ADMT") (seq "R" (or "100" (seq "0" (= 2 (in "0-9"))))))) eos))))

(defun traceforge-git-query--change-path (scan)
  "讀取 SCAN 的下一個路徑，解碼前先核對長度。"
  (let* ((at (traceforge-git-scan-at scan))
         (raw (traceforge-git-query--field (traceforge-git-scan-bytes scan) at)))
    (when (> (length raw) 32768) (user-error "Git 變更路徑超過 32 KiB"))
    (setf (traceforge-git-scan-at scan) (+ at (length raw) 1))
    raw))

(defun traceforge-git-query--change (scan width)
  "從 SCAN 取出一筆變更，兩個物件欄位的寬度均為 WIDTH。"
  (let* ((at (traceforge-git-scan-at scan))
         (line (traceforge-git-query--field (traceforge-git-scan-bytes scan) at)))
    (unless (string-match traceforge-git-query--change-header line)
      (user-error "%s" traceforge-git-query--invalid))
    (let* ((before (match-string 1 line)) (after (match-string 2 line))
           (left (match-string 3 line)) (right (match-string 4 line))
           (status (substring (match-string 5 line) 0 1))
           (added (equal status "A")) (deleted (equal status "D")))
      ;; 支援的模式中，第二位區分一般檔案、符號連結和子模組。
      (unless (and (length= left width) (length= right width)
                   (eq added (equal before "000000"))
                   (eq deleted (equal after "000000"))
                   (eq added (not (string-match-p "[^0]" left)))
                   (eq deleted (not (string-match-p "[^0]" right)))
                   (or added deleted
                       (eq (equal status "T") (/= (aref before 1) (aref after 1)))))
        (user-error "%s" traceforge-git-query--invalid))
      (setf (traceforge-git-scan-at scan) (+ at (length line) 1))
      (let* ((old (and (equal status "R") (traceforge-git-query--change-path scan)))
             (new (traceforge-git-query--change-path scan))
             (original (and old (traceforge-git-query--path old)))
             (path (traceforge-git-query--path new)))
        (when (equal old new) (user-error "%s" traceforge-git-query--invalid))
        (make-traceforge-git-change
         :status status :path (car path) :old (car original)
         :old-mode (unless added before) :old-oid (unless added left)
         :mode (unless deleted after) :oid (unless deleted right)
         :limited (or (/= (aref before 1) ?0) (/= (aref after 1) ?0))
         :reason (or (cdr path) (cdr original)) :path-reason (cdr path))))))

(defun traceforge-git-query--changes-batch (scan width)
  "依物件寬度 WIDTH 解析 SCAN 的一批變更，只在完成時還原順序。"
  (let ((case-fold-search nil)
        (deadline (+ (float-time) traceforge-git-query--budget))
        (size (length (traceforge-git-scan-bytes scan)))
        (more t))
    (while (and more (< (traceforge-git-scan-at scan) size))
      (when (> (cl-incf (traceforge-git-scan-count scan)) traceforge-git-query--max-rows)
        (user-error "Git 變更超過 %d 筆" traceforge-git-query--max-rows))
      (push (traceforge-git-query--change scan width) (traceforge-git-scan-rows scan))
      (setq more (< (float-time) deadline)))
    (when (= (traceforge-git-scan-at scan) size)
      (setf (traceforge-git-scan-rows scan) (nreverse (traceforge-git-scan-rows scan)))
      t)))

(defun traceforge-git-query--initial (oid bytes)
  "檢查 OID 的原始提交 BYTES，避免將淺層歷史的邊界視為初始提交。"
  (let ((case-fold-search nil)
        (end (string-search "\n\n" bytes)))
    (unless (and end (string-match (concat (rx bos "tree ") traceforge-git-query--id "\n") bytes)
                 (= (match-end 0) (+ 6 (length oid))))
      (user-error "Git 提交標頭格式錯誤"))
    (when-let* ((parent (string-search "\nparent " bytes)) ((< parent end)))
      (user-error "淺層歷史缺少父版本"))))

(defun traceforge-git-query--resume (job)
  "處理 JOB 的一批變更，若未完成則交回事件迴圈。"
  (when (eq job traceforge-git-query--current)
    (setf (traceforge-git-job-resume job) nil)
    (save-match-data
      (condition-case err
          (let* ((scan (traceforge-git-job-scan job))
                 (branches (traceforge-git-job-branches job))
                 (details (traceforge-git-job-details job))
                 (done (cond (branches (traceforge-git-query--refs-batch scan branches))
                             (details (traceforge-git-query--changes-batch scan (length (traceforge-git-job-oid job))))
                             (t (traceforge-git-query--batch scan)))))
            (cond
             ((not done)
              (setf (traceforge-git-job-resume job)
                    (run-at-time 0.001 nil #'traceforge-git-query--resume job)))
             (branches (traceforge-git-query--finish job done nil))
             (details
              (setf (traceforge-git-details-changes details) (traceforge-git-scan-rows scan))
              (traceforge-git-query--finish job details nil))
             (t
              (let ((head (traceforge-git-scan-head scan)))
                (if (or (member (cdr head) '("(NULL)" "(unknown)"))
                        (and (car head) (equal (cdr head) "(detached)")))
                    (traceforge-git-query--launch job 'symbol)
                  (traceforge-git-query--finish job (traceforge-git-scan-rows scan) nil))))))
        ((error quit) (traceforge-git-query--finish job nil (error-message-string err)))))))

(defun traceforge-git-query--prepare (job right)
  "用 JOB 的左側版本和 RIGHT 原始內容準備比較。"
  ;; 兩側已讀取完成，解碼失敗時由文字模組指出側別。
  (setf (traceforge-git-job-phase job) 'prepare)
  (let ((pair (traceforge-git-patch-prepare (traceforge-git-job-base job) right)))
    (setf (traceforge-git-job-base job) nil)
    (if (eq (traceforge-git-patch-state pair) 'pending)
        (progn
          (traceforge-git-query--release job)
          (setf (traceforge-git-job-pair job) pair)
          (traceforge-git-query--launch job 'diff))
      (traceforge-git-query--finish job pair nil))))

(defconst traceforge-git-query--log-unsafe
  (concat traceforge-git-query--raw "\\|"
          (rx (in "\0-\37\177-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069"))))

(defconst traceforge-git-query--log-translation
  (let ((table (make-char-table nil)))
    (dolist (range '((0 . 31) (127 . 159) #x61c (#x200e . #x200f)
                     (#x2028 . #x202e) (#x2066 . #x2069) (#x110000 . #x3fffff)))
      (set-char-table-range table range ?�))
    table))

(defun traceforge-git-query--safe-text (text &optional multiline)
  "替換 TEXT 中的不安全字元，MULTILINE 時保留 LF 和水平定位。"
  (if-let* ((pos (string-match-p traceforge-git-query--log-unsafe text)))
      (concat (substring text 0 pos)
              (apply #'string
                     (mapcar (lambda (ch)
                               (if (and multiline (memq ch '(?\n ?\t))) ch
                                 (or (aref traceforge-git-query--log-translation ch) ch)))
                             (substring text pos))))
    text))

(defun traceforge-git-query--log-text (bytes start end)
  "只解碼 BYTES 從 START 到 END 可顯示的前綴。"
  (let* ((limit (min end (+ start 4000)))
         (text (decode-coding-string (substring bytes start limit) 'utf-8-unix))
         (cut (or (< limit end) (> (length text) 1000))))
    (when (> (length text) 1000) (setq text (substring text 0 1000)))
    (setq text (traceforge-git-query--safe-text text))
    (if cut (concat text "…") text)))

(defun traceforge-git-query--parents (ids width &optional used)
  "讀取寬度 WIDTH 的父版本 IDS。歷史頁另傳已使用的數量 USED。"
  (unless (string-empty-p ids)
    (unless (zerop (% (1+ (length ids)) (1+ width)))
      (user-error "Git 父版本長度不符"))
    (when (> (+ (or used 0) (/ (1+ (length ids)) (1+ width))) 2048)
      (user-error (if used "Git 歷史單頁父版本超過 2,048 個" "Git 父版本超過 2,048 個")))
    (cl-loop for i from 0 below (length ids) by (1+ width)
             when (and (> i 0) (/= (aref ids (1- i)) ?\s))
             do (user-error "Git 父版本分隔錯誤")
             collect (traceforge-git-query--oid (substring ids i (+ i width))))))

(defun traceforge-git-query--stamp (stamp)
  "轉換時間戳 STAMP，無效時回傳 nil。"
  (and (<= (length stamp) 20)
       (string-match-p (rx string-start (? "-") (+ (in "0-9")) string-end) stamp)
       (string-to-number stamp)))

(defun traceforge-git-query--message-end (bytes)
  "找出 BYTES 移除結尾 LF 與 CRLF 後的長度。"
  (if (not (string-suffix-p "\n" bytes)) (length bytes)
    ;; 末尾為 LF，連續換行內只有緊接另一個 CR 的 CR 未配對。
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert bytes)
      (let ((end (point)))
        (skip-chars-backward "\r\n")
        (let ((first (point)))
          (goto-char end)
          (or (search-backward "\r\r" first t) (1- first)))))))

(defun traceforge-git-query--details (oid bytes)
  "核對指定提交 OID 的九個欄位 BYTES。"
  (let ((pos 0))
    (cl-labels ((field ()
                  (let ((end (string-search "\0" bytes pos)))
                    (unless end (user-error "Git 詳情欄位不完整"))
                    (prog1 (substring bytes pos end) (setq pos (1+ end)))))
                (identity-text ()
                  (let ((raw (field))) (traceforge-git-query--log-text raw 0 (length raw)))))
      (unless (equal oid (field)) (user-error "Git 詳情版本不符"))
      (let* ((parents (traceforge-git-query--parents (field) (length oid)))
             (author (identity-text)) (email (identity-text)) (time (traceforge-git-query--stamp (field)))
             (committer (identity-text)) (committer-email (identity-text)) (commit-time (traceforge-git-query--stamp (field)))
             (raw (field)))
        (unless (= pos (length bytes)) (user-error "Git 詳情欄位過多"))
        (let* ((end (traceforge-git-query--message-end raw))
               (text (string-replace "\r\n" "\n" (decode-coding-string (substring raw 0 (min end 64000)) 'utf-8-unix)))
               (cut (or (> end 64000) (> (length text) 16000))))
          (make-traceforge-git-details
           :oid oid :parents parents :author author :email email :time time
           :committer committer :committer-email committer-email :commit-time commit-time
           :message (traceforge-git-query--safe-text (substring text 0 (min 16000 (length text))) t)
           :truncated cut))))))

(defun traceforge-git-query--log-file (field display)
  "透過 FIELD 讀取狀態與檔名。DISPLAY 為真時回傳可用於選取的檔名。"
  (let ((status (funcall field)) (case-fold-search nil))
    (unless (string-match-p (rx bos "\n" (or (in "ADMT") (seq (in "RC") (or "100" (seq "0" (= 2 digit))))) eos)
                            status)
      (user-error "Git 歷史檔案狀態無效"))
    (when (and (length= status 5) (string-empty-p (funcall field)))
      (user-error "Git 歷史缺少原檔名"))
    (let ((raw (funcall field)))
      (when (string-empty-p raw) (user-error "Git 歷史缺少檔名"))
      (when display
        (let ((name (traceforge-git-query--path raw)))
          (unless (cdr name) (car name)))))))

(defun traceforge-git-query--log-page (job bytes)
  "核對 JOB 的歷史 BYTES，略過檔案歷史已讀部分，保留下頁首筆版本號。"
  (let* ((start (traceforge-git-job-oid job)) (skip (traceforge-git-job-skip job))
         (file (traceforge-git-job-path job)) (offset (if file skip 0))
         (pos 0) (count 0) (total 0) (width (length start)) rows next)
    (cl-labels
        ((field (&optional mode)
           (let ((end (string-search "\0" bytes pos)))
             (unless end (user-error "Git 歷史欄位不完整"))
             (prog1 (pcase mode
                      ('text (traceforge-git-query--log-text bytes pos end))
                      ('omit nil)
                      (_ (substring bytes pos end)))
               (setq pos (1+ end)))))
         (version (id)
           (unless (length= id width) (user-error "Git 歷史版本長度不符"))
           (traceforge-git-query--oid id))
         (parents (ids)
           (let ((rows (traceforge-git-query--parents ids width total)))
             (cl-incf total (length rows))
             rows)))
      (while (< pos (length bytes))
        (when (> (cl-incf count) (+ offset 101)) (user-error "Git 歷史超過單頁筆數"))
        (let* ((display (<= (1+ offset) count (+ offset 100)))
               (mode (if display 'text 'omit))
               (oid (version (field))) (parents (parents (field)))
               (author (field mode)) (stamp (field)) (subject (field mode))
               (path (when (and file (or (not (cdr parents))
                                         (and (< pos (length bytes)) (= (aref bytes pos) ?\n))))
                       (traceforge-git-query--log-file #'field display))))
          (when display
            (push (make-traceforge-git-revision
                   :oid oid :parents parents :author author :subject subject
                   :time (traceforge-git-query--stamp stamp) :path path)
                  rows))
          (when (= count (+ offset 101)) (setq next oid)))))
    (setq rows (nreverse rows))
    (when (and (not file) (zerop skip) (not (and rows (equal start (traceforge-git-revision-oid (car rows))))))
      (user-error "Git 歷史起點不符"))
    (let ((cut (and next (= offset 900))))
      (make-traceforge-git-page :start start :rows rows :next (unless cut next) :truncated cut))))

(defun traceforge-git-query--advance (job bytes)
  "依 JOB 目前階段解讀完整的 BYTES，再啟動下一階段或交付結果。"
  (let ((oid (traceforge-git-job-oid job))
        (blobs (traceforge-git-job-blobs job))
        (disk (traceforge-git-job-disk job)))
    (pcase (traceforge-git-job-phase job)
      ('root
       (traceforge-git-query--root job bytes)
       (traceforge-git-query--release job)
       (traceforge-git-query--launch job (cond ((traceforge-git-job-skip job) (if oid 'log 'tip))
                                                ((traceforge-git-job-details job) 'details)
                                                ((traceforge-git-job-branches job) 'symbol)
                                                (blobs (if (car blobs) 'left 'right))
                                                (oid 'blob) (disk 'disk) (t 'status))))
      ('details
       (let ((data (traceforge-git-query--details oid bytes)))
         (setf (traceforge-git-job-details job) data)
         (traceforge-git-query--release job)
         (traceforge-git-query--launch job (if (traceforge-git-details-parents data) 'changes 'parents))))
      ('parents
       (traceforge-git-query--initial oid bytes)
       (traceforge-git-query--release job)
       (traceforge-git-query--launch job 'changes))
      ('log (traceforge-git-query--finish job (traceforge-git-query--log-page job bytes) nil))
      ('blob
       (traceforge-git-query--verify oid bytes)
       (if disk (traceforge-git-query--from-blob job bytes)
         (traceforge-git-query--finish job bytes nil)))
      ('left
       (setf (traceforge-git-job-base job) (traceforge-git-query--verify (car blobs) bytes))
       (cond
        ((not (cdr blobs)) (traceforge-git-query--prepare job nil))
        ((equal (car blobs) (cdr blobs)) (traceforge-git-query--prepare job bytes))
        (t (traceforge-git-query--release job)
           (traceforge-git-query--launch job 'right))))
      ('right (traceforge-git-query--prepare job (traceforge-git-query--verify (cdr blobs) bytes)))
      ('disk (traceforge-git-query--prepare job (traceforge-git-files-decode bytes)))
      ('diff (traceforge-git-query--finish
              job (traceforge-git-patch-parse (traceforge-git-job-pair job) bytes) nil))
      ((or 'status 'refs 'changes)
       (traceforge-git-query--release job)
       (when (eq job traceforge-git-query--current)
         (setf (traceforge-git-job-scan job) (make-traceforge-git-scan :bytes bytes))
         (traceforge-git-query--resume job))))))

(defun traceforge-git-query--from-blob (job bytes)
  "暫存 JOB 已核對的版本 BYTES，接續查詢磁碟。"
  (traceforge-git-query--release job)
  (setf (traceforge-git-job-base job) bytes)
  (traceforge-git-query--launch job 'disk))

(defun traceforge-git-query--done (job code reason)
  "只處理 JOB 目前程序的 CODE 和 REASON。"
  (when (and (eq job traceforge-git-query--current)
             (eq (current-buffer) (traceforge-git-job-owner job)))
    (condition-case err
        (traceforge-git-query--result job code reason)
      ((error quit) (traceforge-git-query--finish job nil (error-message-string err))))))

(defun traceforge-git-query--tip (job code bytes)
  "依 CODE 與 BYTES 固定 JOB 的歷史起點。"
  (cond
   ((and (eql code 1) (string-empty-p bytes))
    (user-error "目前 HEAD 沒有可讀取的提交"))
   ((and (eql code 0) (string-suffix-p "\n" bytes))
    (let ((case-fold-search nil))
      (setf (traceforge-git-job-oid job) (traceforge-git-query--oid (substring bytes 0 -1))))
    (traceforge-git-query--release job)
    (traceforge-git-query--launch job 'log))
   (t (user-error "無法確認 Git 歷史起點"))))

(defun traceforge-git-query--result (job code reason)
  "核對 JOB 的授權，依 CODE 和 REASON 區分執行器錯誤及 Git 錯誤。"
  (traceforge-git-query--authorize job)
  (let ((bytes (apply #'concat (nreverse (traceforge-git-job-parts job)))))
    (cond
     (reason (traceforge-git-query--finish job nil reason))
     ((eq (traceforge-git-job-phase job) 'tip) (traceforge-git-query--tip job code bytes))
     ((eq (traceforge-git-job-phase job) 'symbol)
      (if (traceforge-git-job-branches job) (traceforge-git-query--branch-head job code bytes)
        (traceforge-git-query--symbol job code bytes)))
     ((not (eql code (if (eq (traceforge-git-job-phase job) 'diff) 1 0)))
      (traceforge-git-query--finish
       job nil (traceforge-git-query--failure (traceforge-git-job-phase job) bytes code)))
     (t (traceforge-git-query--advance job bytes)))))

(defvar traceforge-git-cache-directory nil "啟動時已核對的 Git 快取絕對目錄，nil 表示使用安裝端原始碼。")

(defun traceforge-git-query--bytes (file)
  "讀取 FILE 原始位元組，不轉換編碼與換行。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(defun traceforge-git-query--cached (source feature)
  "核對 FEATURE 的快取副本與 SOURCE，傳回位元組碼路徑。"
  (let* ((name (concat (symbol-name feature) ".el"))
         (copy (expand-file-name name traceforge-git-cache-directory))
         (compiled (concat copy "c")))
    (unless (and (file-regular-p compiled) (file-readable-p compiled)
                 (equal (traceforge-git-query--bytes copy)
                        (traceforge-git-query--bytes (expand-file-name name source))))
      (error "快取失效 %s" name))
    compiled))

(defun traceforge-git-query--require (feature entry file)
  "從 FILE 載入 FEATURE，核對 ENTRY 的來源，包含已載入的模組。"
  (unless (file-regular-p file) (user-error "找不到模組 %s" file))
  (unless (featurep feature) (require feature file))
  (let ((origin (symbol-file entry 'defun)))
    (unless (and origin (file-equal-p file origin))
      (user-error "模組來源不符 %s" file))))

(defun traceforge-git-query-load (source feature entry)
  "依 SOURCE 與快取設定載入 FEATURE，核對入口 ENTRY 的來源。"
  (unless (and (stringp source) (file-name-absolute-p source))
    (user-error "未指定 Git 模組來源目錄"))
  (let ((native-comp-jit-compilation nil))
    (if (and traceforge-git-cache-directory
             (memq feature '(traceforge-git-marks traceforge-git-content traceforge-git-command traceforge-git-submit)))
        (condition-case err
            (progn
              (unless (file-name-absolute-p traceforge-git-cache-directory)
                (error "Git 快取目錄必須是絕對路徑"))
              (traceforge-git-query--require 'traceforge-git-query 'traceforge-git-query-load
                                            (traceforge-git-query--cached source 'traceforge-git-query))
              ;; 先檢查兩份檔案，再載入依賴，避免從預設路徑取得其他版本。
              (let ((target (traceforge-git-query--cached source feature)))
                (unless (eq feature 'traceforge-git-marks)
                  (traceforge-git-query--require 'traceforge-git-marks 'traceforge-git-marks-add
                                                (traceforge-git-query--cached source 'traceforge-git-marks)))
                (traceforge-git-query--require feature entry target)))
          (error (user-error "%s。請重新啟動 TraceForge" (error-message-string err))))
      (traceforge-git-query--require feature entry (expand-file-name (concat (symbol-name feature) ".el") source)))))

(defun traceforge-git-query--oid (oid)
  "核對並複製完整的版本識別碼 OID。"
  (let ((case-fold-search nil))
    (unless (and (stringp oid) (string-match-p (concat "\\`" traceforge-git-query--id "\\'") oid)
                 (not (string-match-p "\\`0+\\'" oid)))
      (user-error "Git 物件識別碼無效")))
  (substring-no-properties oid))

(defun traceforge-git-query--compare (job entry)
  "在取代舊查詢前，核對 ENTRY 並將比較參數存入 JOB。"
  (let ((source (traceforge-git-job-source job))
        (oid (traceforge-git-entry-oid entry))
        (path (traceforge-git-entry-path entry)))
    (when (traceforge-git-entry-limited entry)
      (user-error "%s" (traceforge-git-entry-limited entry)))
    (unless (traceforge-git-query-valid-path-p path) (user-error "Git 比較路徑無效"))
    (when oid (setf (traceforge-git-job-oid job) (traceforge-git-query--oid oid)))
    (traceforge-git-query-load source 'traceforge-git-patch 'traceforge-git-patch-prepare)
    (traceforge-git-query-load source 'traceforge-git-files 'traceforge-git-files-disk)
    (setf (traceforge-git-job-disk job)
          (traceforge-git-files-disk source (traceforge-git-job-root job) path))))

(defun traceforge-git-query--change-blobs (job change)
  "為 JOB 複製 CHANGE 的左右識別碼。比較內容不使用路徑。"
  (when (traceforge-git-change-limited change)
    (user-error "無法比較符號連結或子模組的內容"))
  (let* ((source (traceforge-git-job-source job))
         (old (traceforge-git-change-old-oid change)) (new (traceforge-git-change-oid change))
         (left (and old (traceforge-git-query--oid old)))
         (right (and new (traceforge-git-query--oid new))))
    (unless (and (or left right) (or (not left) (not right) (length= left (length right))))
      (user-error "Git 比較物件識別碼無效"))
    (setf (traceforge-git-job-blobs job) (cons left right))
    (traceforge-git-query-load source 'traceforge-git-patch 'traceforge-git-patch-prepare)
    (traceforge-git-query-load source 'traceforge-git-files 'traceforge-git-files-diff)))

(defun traceforge-git-query--nonpreempting-p (target)
  "分支、歷史和詳情查詢的 TARGET 只能使用空閒位置。"
  (or (eq target 'branches) (memq (car-safe target) '(log details))))

(defun traceforge-git-query--check-slot (target reservation)
  "核對 TARGET 和預約 RESERVATION 是否可使用查詢位置。"
  (when (and (traceforge-git-query--nonpreempting-p target) (traceforge-git-query-busy-p))
    (user-error "Git 忙碌中，請稍後再試"))
  (traceforge-git-query--available reservation))

(defun traceforge-git-query--start (source target callback &optional reservation)
  "用 SOURCE 查詢 TARGET，完成時呼叫 CALLBACK。清單可提供 RESERVATION。"
  (traceforge-git-query--check-slot target reservation)
  (unless (functionp callback) (user-error "Git 查詢需要完成函式"))
  (let* ((root (traceforge-workbench-root))
         (job (make-traceforge-git-job :root root :token (traceforge-trust-ui-session)
                                      :source (copy-sequence source) :callback callback :reservation reservation)))
    (traceforge-git-query--authorize job)
    (traceforge-git-query--repository root)
    (setf (traceforge-git-job-program job) (traceforge-git-query-program root))
    (traceforge-git-query-load source 'traceforge-run-console 'traceforge-run-console-prepare)
    (cond
     ((eq (car-safe target) 'details)
      (setf (traceforge-git-job-details job) t (traceforge-git-job-oid job) (cadr target)))
     ((eq (car-safe target) 'log)
      (when-let* ((path (nth 3 target)))
        (when (file-directory-p (concat (file-name-as-directory root) path))
          (user-error "Git 檔案歷史不接受目錄")))
      (setf (traceforge-git-job-oid job) (nth 1 target) (traceforge-git-job-skip job) (nth 2 target)
            (traceforge-git-job-path job) (nth 3 target)))
     ((eq target 'branches) (setf (traceforge-git-job-branches job) t))
     ((traceforge-git-change-p target) (traceforge-git-query--change-blobs job target))
     ((traceforge-git-entry-p target) (traceforge-git-query--compare job target))
     (t (setf (traceforge-git-job-oid job) target)))
    ;; 載入模組與清理舊程序期間都可能有新的預約。
    (traceforge-git-query--check-slot target reservation)
    (unless (traceforge-git-query--nonpreempting-p target)
      (traceforge-git-query-cancel traceforge-git-query--current))
    (traceforge-git-query--available reservation)
    (when traceforge-git-query--current (user-error "已有新的 Git 查詢"))
    (setq traceforge-git-query--current job)
    (condition-case err
        (progn
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-query--recheck)
          (add-hook 'kill-emacs-hook #'traceforge-git-query--shutdown)
          (setf (traceforge-git-job-timer job) (run-at-time 30 nil #'traceforge-git-query--timeout job))
          (traceforge-git-query--launch job 'root)
          job)
      ((error quit)
       (if (traceforge-git-job-notified job) job
         (traceforge-git-query-cancel job)
         (signal (car err) (cdr err)))))))

(defun traceforge-git-query-head (job)
  "取得 JOB 成功交付清單時的版本與分支配對。首次提交前版本為 nil，分離時分支為 nil。"
  (traceforge-git-job-head job))

(defun traceforge-git-query-details (source oid callback)
  "以 SOURCE 查詢完整版本 OID 的提交詳情，將結果或原因交給 CALLBACK。"
  (traceforge-git-query--start source (list 'details (traceforge-git-query--oid oid)) callback))

(defun traceforge-git-query-log (source callback &optional oid skip path)
  "用 SOURCE 讀取一頁歷史並交給 CALLBACK。指定 OID 時可略過 SKIP 筆。
未指定起點時查詢目前提交。指定 PATH 時按檔案追溯更名。忙碌時拒絕。"
  (when (and skip (not (and oid (natnump skip) (<= skip 2147483647))))
    (user-error "Git 歷史分頁位置無效"))
  (let ((case-fold-search nil))
    (when oid (setq oid (traceforge-git-query--oid oid))))
  (when path
    (unless (traceforge-git-query-valid-path-p path) (user-error "Git 歷史路徑無效"))
    (when (and skip (or (> skip 900) (not (zerop (% skip 100)))))
      (user-error "Git 檔案歷史分頁位置無效"))
    (setq path (substring-no-properties path)))
  (traceforge-git-query--start source (list 'log oid (or skip 0) path) callback))

(defun traceforge-git-query-branches (source callback)
  "從 SOURCE 查詢分支，將目前分支和清單或失敗原因交給 CALLBACK。
忙碌時不取代其他查詢。取消、取代或信任失效時不通知。"
  (traceforge-git-query--start source 'branches callback))

(defun traceforge-git-query-status (source callback &optional reservation)
  "用工作台 Lisp 目錄 SOURCE 查詢變更，將清單和失敗原因交給 CALLBACK。
回傳查詢物件。取消或取代時不通知。信任失效時僅通知持有 RESERVATION 的查詢。"
  (traceforge-git-query--start source nil callback reservation))

(defun traceforge-git-query-blob (source oid callback)
  "用工作台 Lisp 目錄 SOURCE 查詢完整 OID，將原始內容和失敗原因交給 CALLBACK。
回傳查詢物件。取消、取代或信任失效時不通知。"
  (traceforge-git-query--start source (traceforge-git-query--oid oid) callback))

(defun traceforge-git-query-compare (source entry callback)
  "用工作台 Lisp 目錄 SOURCE 比較 ENTRY，將結果和失敗原因交給 CALLBACK。
回傳查詢物件。取消、取代或信任失效時不通知。"
  (unless (traceforge-git-entry-p entry) (user-error "請先選擇 Git 變更項目"))
  (traceforge-git-query--start source entry callback))

(defun traceforge-git-query-compare-change (source change callback)
  "用工作台 Lisp 目錄 SOURCE 比較 CHANGE 兩側的 Git 物件，將結果或失敗原因交給 CALLBACK。
回傳查詢物件。取消、取代或信任失效時不通知。"
  (unless (traceforge-git-change-p change) (user-error "請先選擇提交中的檔案變更"))
  (traceforge-git-query--start source change callback))

(provide 'traceforge-git-query)
;;; traceforge-git-query.el ends here
