;;; traceforge-git-files.el --- Git 唯讀查詢與比較、提交的暫存檔 -*- lexical-binding: t; -*-
(require 'seq)
(require 'traceforge-git-patch)

(defconst traceforge-git-files--invalid "Git 右側讀取回報錯誤")
(defconst traceforge-git-files--errors
  '(("path" . "檔案路徑無效") ("drive" . "請使用本機固定磁碟") ("root" . "專案根目錄不存在")
    ("link" . "不支援連結或重新分析點") ("short" . "不支援短檔名") ("type" . "項目類型不符")
    ("offline" . "檔案離線或需要下載") ("large" . "檔案超過 1 MiB")
    ("changed" . "讀取過程中檔案已變更") ("read" . "無法讀取檔案")))

(defun traceforge-git-files--shell (root)
  "核對 PowerShell 程式位於專案 ROOT 外。"
  (let ((program (getenv "TRACEFORGE_SHELL")) (case-fold-search t))
    (unless (and program (string-match-p (rx bos (in "A-Za-z") ":" (in "/\\")
                                              (opt (* nonl) (in "/\\")) "pwsh.exe" eos) program)
                 (file-regular-p program) (not (file-in-directory-p program root)))
      (user-error "請設定專案外的 pwsh.exe 完整路徑"))
    program))

(defun traceforge-git-files--script (script root path)
  "準備以 SCRIPT 核對 ROOT 與 PATH 的請求。"
  (let ((program (traceforge-git-files--shell root)))
    (unless (file-regular-p script) (user-error "找不到 Git 讀取腳本 %s" script))
    (let* ((json (json-serialize (vector (file-name-as-directory root) path)))
           (encoded (base64-encode-string (encode-coding-string json 'utf-8-unix) t)))
      (when (> (length encoded) 30000) (user-error "Git 檔案路徑過長"))
      (list :program program :directory user-emacs-directory
            :arguments (list "-NoProfile" "-NonInteractive" "-File" script)
            :environment (list (concat "TRACEFORGE_GIT_FILE=" encoded))))))

(defun traceforge-git-files-disk (source root path)
  "準備安裝目錄 SOURCE 的腳本，用來查詢 ROOT 內的相對路徑 PATH。"
  (traceforge-git-files--script
   (expand-file-name "../scripts/read-git-file.ps1" (file-name-as-directory source)) root path))

(defun traceforge-git-files--bytes (encoded)
  "確認 ENCODED 是無換行的標準 Base64 並檢查還原大小。"
  (let ((data (condition-case nil (base64-decode-string encoded) (error nil))))
    (unless (and data (equal encoded (base64-encode-string data t)))
      (user-error "%s" traceforge-git-files--invalid))
    (when (> (length data) 1048576) (user-error "右側檔案超過 1 MiB"))
    data))

(defun traceforge-git-files-decode (bytes)
  "核對腳本的緊湊 ASCII 回覆 BYTES，只有缺少檔案時回傳 nil。"
  (let ((prefix "[\"ok\",\"") (suffix "\"]"))
    (unless (and (stringp bytes) (not (multibyte-string-p bytes)) (<= (length bytes) 1400000))
      (user-error "%s" traceforge-git-files--invalid))
    (cond
     ((equal bytes "[\"missing\"]") nil)
     ((and (>= (length bytes) (+ (length prefix) (length suffix)))
           (string-prefix-p prefix bytes) (string-suffix-p suffix bytes))
      (traceforge-git-files--bytes (substring bytes (length prefix) (- (length suffix)))))
     (t
      (dolist (entry traceforge-git-files--errors)
        (when (equal bytes (concat "[\"" (car entry) suffix))
          (user-error "右側%s" (cdr entry))))
      (user-error "%s" traceforge-git-files--invalid)))))

(cl-defstruct traceforge-git-files
  "一次比較、加入或提交的專用目錄及可安全清理的項目。"
  directory identity purpose owned removed)

(defconst traceforge-git-files--base "base")
(defconst traceforge-git-files--current "current")

(defun traceforge-git-files--id (path directory)
  "取得 PATH 的本機識別碼，DIRECTORY 指定是否只接受目錄。"
  (let ((attrs (file-attributes (directory-file-name path) 'integer)))
    (when (and attrs (eq (file-attribute-type attrs) directory))
      (file-attribute-file-identifier attrs))))

(defun traceforge-git-files-create (root &optional purpose)
  "在工作樹 ROOT 外建立暫存目錄。PURPOSE 支援比較 nil、加入 add 或提交 commit。"
  (unless (memq purpose '(nil add commit)) (user-error "Git 暫存檔用途無效"))
  (let ((parent (expand-file-name (if purpose "cache/commit/" "cache/diff/") user-emacs-directory))
        (prefix (if purpose "submit-" "compare-")))
    (unless (and (string-match-p (rx bos (in "A-Za-z") ":" (in "/\\")) user-emacs-directory)
                 (not (file-in-directory-p user-emacs-directory root))
                 (not (file-in-directory-p parent root)))
      (user-error "Git 暫存目錄須位於工作樹外的本機磁碟"))
    (make-directory parent t)
    (let* ((dir (file-name-as-directory (make-temp-file (expand-file-name prefix parent) t)))
           (identity (traceforge-git-files--id dir t)))
      (unless identity (user-error "無法核對 Git 暫存目錄 %s" dir))
      (make-traceforge-git-files :directory dir :identity identity :purpose purpose))))

(defun traceforge-git-files--live-p (temp)
  "只允許繼續使用 TEMP 建立時的同一個目錄。"
  (and (not (traceforge-git-files-removed temp))
       (equal (traceforge-git-files-identity temp)
              (traceforge-git-files--id (traceforge-git-files-directory temp) t))))

(defun traceforge-git-files--write (temp name bytes)
  "在 TEMP 內獨佔建立 NAME，記錄識別碼後寫入 BYTES 並回傳路徑。"
  (unless (traceforge-git-files--live-p temp) (user-error "Git 暫存目錄已變更"))
  (let ((path (expand-file-name name (traceforge-git-files-directory temp)))
        (coding-system-for-write 'no-conversion)
        (write-region-annotate-functions nil)
        (write-region-post-annotation-function nil)
        (format-alist nil) (create-lockfiles nil))
    (write-region "" nil path nil 'silent nil 'excl)
    (let ((id (traceforge-git-files--id path nil)))
      (unless id (user-error "無法核對 Git 暫存檔 %s" path))
      (push (cons path id) (traceforge-git-files-owned temp)))
    (write-region bytes nil path t 'silent)
    path))

(defun traceforge-git-files--request (dir)
  "在 DIR 比對兩個固定名稱，排除系統與使用者的設定。"
  (let ((ceiling (directory-file-name (file-name-directory (directory-file-name dir)))))
    (list :directory dir
          :arguments (append '("--no-pager" "-c" "core.autocrlf=false" "diff" "--no-index"
                               "--no-color" "--no-ext-diff" "--no-textconv" "--text" "--no-renames"
                               "--src-prefix=a/" "--dst-prefix=b/" "--diff-algorithm=myers"
                               "--unified=0" "--inter-hunk-context=0" "--")
                             (list traceforge-git-files--base traceforge-git-files--current))
          :environment (list "GIT_CONFIG_NOSYSTEM=1" "GIT_CONFIG_GLOBAL=NUL" "GIT_ATTR_NOSYSTEM=1"
                             "GIT_REDIRECT_STDERR=NUL" "LC_ALL=C" "GIT_ALLOW_PROTOCOL="
                             "GIT_TERMINAL_PROMPT=0" (concat "HOME=" dir) (concat "XDG_CONFIG_HOME=" dir)
                             (concat "GIT_CEILING_DIRECTORIES=" ceiling)))))

(defun traceforge-git-files-diff (temp pair authorize)
  "為 PAIR 在 TEMP 準備比較檔案。每次寫入前由 AUTHORIZE 核對信任。"
  (when (traceforge-git-files-purpose temp) (user-error "Git 暫存檔用途不符"))
  (unless (eq (traceforge-git-patch-state pair) 'pending)
    (user-error "只有等候 Git 比較的文字可以寫入暫存檔"))
  (funcall authorize)
  (traceforge-git-files--write temp traceforge-git-files--base
                               (encode-coding-string (traceforge-git-side-text (traceforge-git-patch-left pair))
                                                     'utf-8-unix))
  (funcall authorize)
  (traceforge-git-files--write temp traceforge-git-files--current
                               (encode-coding-string (traceforge-git-side-text (traceforge-git-patch-right pair))
                                                     'utf-8-unix))
  (traceforge-git-files--request (traceforge-git-files-directory temp)))

(defun traceforge-git-files-add (temp bytes authorize)
  "由 AUTHORIZE 確認授權，在 TEMP 寫入待加入的路徑 BYTES 並回傳檔名。"
  (unless (eq (traceforge-git-files-purpose temp) 'add) (user-error "Git 暫存檔用途不符"))
  (unless (and (stringp bytes) (not (multibyte-string-p bytes)) (not (string-empty-p bytes)))
    (user-error "加入版本控制需要非空的路徑位元組字串"))
  (funcall authorize)
  (traceforge-git-files--write temp "paths" bytes))

(defun traceforge-git-files-commit (temp content authorize)
  "將 CONTENT 的路徑與訊息寫入 TEMP，逐檔呼叫 AUTHORIZE，回傳兩個檔案路徑。"
  (unless (eq (traceforge-git-files-purpose temp) 'commit) (user-error "Git 暫存檔用途不符"))
  (unless (and (consp content)
               (stringp (car content)) (not (multibyte-string-p (car content)))
               (stringp (cdr content)) (not (multibyte-string-p (cdr content))))
    (user-error "提交檔案需要兩份位元組字串"))
  (funcall authorize)
  (let ((paths (traceforge-git-files--write temp "paths" (car content))))
    (funcall authorize)
    (cons paths (traceforge-git-files--write temp "message" (cdr content)))))

(defun traceforge-git-files-verify (temp)
  "確認 TEMP 是本次加入或提交的目錄，且只有該用途的原始檔案。"
  (let ((dir (traceforge-git-files-directory temp))
        (owned (traceforge-git-files-owned temp))
        (names (pcase (traceforge-git-files-purpose temp)
                 ('add '("paths"))
                 ('commit '("message" "paths")))))
    (unless (and names
                 (traceforge-git-files--live-p temp)
                 (equal names (directory-files dir nil directory-files-no-dot-files-regexp))
                 (seq-every-p (lambda (name)
                                (let* ((path (expand-file-name name dir))
                                       (item (assoc path owned)))
                                  (and item (equal (cdr item) (traceforge-git-files--id path nil)))))
                              names))
      (user-error "Git 暫存目錄或檔案已變更"))
    t))

(defun traceforge-git-files-check (source root temp)
  "準備以 SOURCE 的腳本在 ROOT 核對 TEMP 內的加入清單。"
  (unless (eq (traceforge-git-files-purpose temp) 'add) (user-error "Git 暫存檔用途不符"))
  (traceforge-git-files-verify temp)
  (traceforge-git-files--script
   (expand-file-name "../scripts/check-git-paths.ps1" (file-name-as-directory source)) root
   (expand-file-name "paths" (traceforge-git-files-directory temp))))

(defun traceforge-git-files-checked (bytes paths)
  "核對加入前檢查的回報 BYTES 與選取的檔名清單 PATHS，不顯示未知路徑。"
  (let ((reply (and (stringp bytes) (not (multibyte-string-p bytes))
                    (ignore-errors (json-parse-string bytes)))))
    (pcase reply
      ((and `["ok" ,(and (pred integerp) n)] (guard (and (> n 0) (= n (length paths))))) t)
      (`["path"] (user-error "加入版本控制的路徑無效"))
      (`["read"] (user-error "無法讀取加入清單或查詢檔案"))
      ((and `[,(and (or "link" "short" "missing" "type") reason) ,path]
            (guard (member path paths)))
       (user-error "%s，無法加入 %s" (if (equal reason "missing") "找不到檔案"
                                       (cdr (assoc reason traceforge-git-files--errors))) path))
      (_ (user-error "Git 加入前的檢查回報不符")))))

(defun traceforge-git-files--discard (item)
  "只刪除識別碼仍符合 ITEM 的檔案。無法刪除時保留供重試。"
  (condition-case nil
      (when (equal (cdr item) (traceforge-git-files--id (car item) nil))
        (delete-file (car item))
        t)
    (file-error nil)))

(defun traceforge-git-files-remove (temp)
  "清理 TEMP 的自有檔案及空目錄。清理不完整時回傳 nil。"
  (or (traceforge-git-files-removed temp)
      (condition-case nil
          (when (traceforge-git-files--live-p temp)
            (setf (traceforge-git-files-owned temp)
                  (seq-remove #'traceforge-git-files--discard (traceforge-git-files-owned temp)))
            (delete-directory (traceforge-git-files-directory temp))
            (setf (traceforge-git-files-removed temp) t))
        (file-error nil))))

(provide 'traceforge-git-files)
;;; traceforge-git-files.el ends here
