;;; traceforge-run-go.el --- Go 套件建置與執行設定 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defconst traceforge-run-go--limit 65536 "檔頭讀取上限。磁碟以位元組計，編輯中的文件以字元計。")
(defconst traceforge-run-go--system "ProgramFiles" "系統程式安裝位置的環境變數。")
(defconst traceforge-run-go--variable "TRACEFORGE_GO" "指定 Go 工具的環境變數。")
(defconst traceforge-run-go--tool "bin/go.exe" "發行目錄內的工具。")
(defconst traceforge-run-go--compiler "pkg/tool/windows_amd64/compile.exe" "本機編譯器。")
(defvar traceforge-run-go--directory nil "目前工作階段的產物目錄。")
(defvar traceforge-run-go--serial 0 "本次工作階段已配發的檔名序號。")
(defvar traceforge-run-go--pending nil "已要求清理但仍被占用的執行檔路徑。")

(defun traceforge-run-go--path (path source)
  "核對 SOURCE 提供的 PATH，回傳本機完整路徑。"
  (unless (and (stringp path) (string-match-p "\\`[a-zA-Z]:[/\\\\]" path)
               (not (string-search "\0" path)))
    (user-error "%s 需要本機完整路徑 %s" source path))
  (expand-file-name path))

(defun traceforge-run-go--source (root file)
  "核對 FILE 是 ROOT 內可供 Go 建置的來源檔。"
  (let* ((path (traceforge-run-go--path file "Go 檔案"))
         (name (file-name-nondirectory path)))
    (unless (and (string-prefix-p root path t) (string-suffix-p ".go" name)
                 (not (string-match-p "\\`[._]" name)) (file-regular-p path))
      (user-error "請選擇專案內現有且不以點或底線開頭的 .go 檔案 %s" file))
    path))

(defun traceforge-run-go--insert-header (file)
  "在目前暫存區插入 FILE 的檔頭，優先採用尚未儲存的文字。"
  (let ((open (get-file-buffer file))
        (coding-system-for-read 'utf-8-unix)
        (format-alist nil)
        (after-insert-file-functions nil))
    (if open
        (insert (with-current-buffer open
                  (save-restriction
                    (widen)
                    (buffer-substring-no-properties
                     (point-min) (min (point-max) (+ (point-min) traceforge-run-go--limit))))))
      (insert-file-contents file nil 0 traceforge-run-go--limit))))

(defun traceforge-run-go--skip-comments ()
  "略過套件宣告前的註解與空白，拒絕無法確認的建置條件。"
  (let (tagged)
    (skip-chars-forward " \t\n\r")
    (while (looking-at "//\\|/\\*")
      (cond
       ((looking-at "//go:build\\(?:[ \t\r]\\|$\\)")
        (when (or tagged (not (looking-at "//go:build[ \t]+windows[ \t\r]*$")))
          (user-error "目前只支援單一 //go:build windows 條件"))
        (setq tagged t)
        (forward-line))
       ((looking-at "//") (forward-line))
       (t (forward-char 2)
          (unless (search-forward "*/" nil t) (user-error "註解未結束，無法確認 package main"))))
      (skip-chars-forward " \t\n\r"))))

(defun traceforge-run-go--main (file)
  "確認 FILE 開頭宣告可執行套件，避免誤把函式庫封存檔當作程式。"
  (with-temp-buffer
    (let ((case-fold-search nil))
      (traceforge-run-go--insert-header file)
      (goto-char (point-min))
      (when (eq (char-after) ?\ufeff) (forward-char))
      (traceforge-run-go--skip-comments)
      (unless (looking-at "package[ \t\r\n]+main\\(?:[ \t\r\n;/]\\|\\'\\)")
        (user-error "只能執行 package main 的 Go 來源檔 %s" file)))))

(defun traceforge-run-go--module (root folder)
  "由 FOLDER 向上確認模組，即使已找到仍須查到 ROOT 以排除工作區。"
  (let (found)
    (while folder
      (when (file-exists-p (expand-file-name "go.work" folder))
        (user-error "尚不支援 go.work 工作區 %s" folder))
      (setq found (or found (file-regular-p (expand-file-name "go.mod" folder)))
            folder (unless (string-equal-ignore-case folder root)
                     (file-name-parent-directory folder))))
    (unless found (user-error "請在專案內建立 go.mod 後再執行 Go 套件"))))

(defun traceforge-run-go--scoop ()
  "以目錄身分核對 Scoop 的 current 接合點，不自行選擇最新版本。"
  (let* ((home (traceforge-run-go--path (getenv "USERPROFILE") "Scoop"))
         (folder (expand-file-name "scoop/apps/go" home))
         (current (expand-file-name "current" folder))
         (version (and (file-directory-p current)
                       (seq-find (lambda (path) (file-equal-p current path))
                                 (directory-files folder t "\\`[0-9]+\\(?:\\.[0-9]+\\)+\\'" t)))))
    (unless version (user-error "無法確認 Scoop 目前的 Go 版本，請設定 %s" traceforge-run-go--variable))
    (expand-file-name traceforge-run-go--tool version)))

(defun traceforge-run-go--program ()
  "依明確設定、標準安裝位置及 Scoop 的順序取得 Go 工具路徑。"
  (let ((custom (getenv traceforge-run-go--variable))
        (base (getenv traceforge-run-go--system)))
    (if (and custom (not (string-empty-p custom)))
        (traceforge-run-go--path custom traceforge-run-go--variable)
      (let ((default (and base (not (string-empty-p base))
                          (expand-file-name (concat "Go/" traceforge-run-go--tool)
                                            (traceforge-run-go--path base traceforge-run-go--system)))))
        (if (and default (file-exists-p default)) default (traceforge-run-go--scoop))))))

(defun traceforge-run-go--sdk (root program)
  "核對 PROGRAM 的發行目錄位於 ROOT 外，包含原始碼與編譯器。"
  (when (string-search ";" program) (user-error "Go 工具路徑含分號 %s" program))
  (unless (and (string-suffix-p (concat "/" traceforge-run-go--tool) program t)
               (file-regular-p program))
    (user-error "請用 %s 指定有效的 %s，目前為 %s"
                traceforge-run-go--variable traceforge-run-go--tool program))
  (let ((sdk (directory-file-name (file-name-parent-directory (file-name-directory program)))))
    (when (string-prefix-p root program t)
      (user-error "Go 工具須位於專案外 %s" program))
    (unless (file-directory-p (expand-file-name "src" sdk))
      (user-error "Go 發行目錄缺少 src 目錄 %s" sdk))
    (unless (file-regular-p (expand-file-name traceforge-run-go--compiler sdk))
      (user-error "Go 發行目錄缺少 %s %s" traceforge-run-go--compiler sdk))
    sdk))

(defun traceforge-run-go--environment (sdk)
  "以 SDK 建立只供建置使用的環境，保留 Go 預設的 vendor 與 cgo 判定。"
  (list (concat "GOROOT=" (subst-char-in-string ?/ ?\\ sdk))
        "GO111MODULE=on" "GOOS=windows" "GOARCH=amd64" "GOTOOLCHAIN=local"
        "GOENV=off" "GOWORK=off" "GOFLAGS=-buildvcs=false" "GOPROXY=off"
        "GONOPROXY=none" "GOSUMDB=off" "GOVCS=*:off"))

(defun traceforge-run-go--remove (path)
  "清理 PATH，暫時被占用時留待重試。"
  (condition-case nil
      (when (file-exists-p path) (delete-file path))
    (file-error (cl-pushnew path traceforge-run-go--pending :test #'equal))))

(defun traceforge-run-go--retry ()
  "只重試先前已要求移除的產物。"
  (let ((paths traceforge-run-go--pending))
    (setq traceforge-run-go--pending nil)
    (mapc #'traceforge-run-go--remove paths)))

(defun traceforge-run-go--exit ()
  "在工作台停止執行後短暫等待 Windows 釋放檔案，只移除空目錄。"
  (let ((deadline (+ (float-time) 0.5)))
    (traceforge-run-go--retry)
    (while (and traceforge-run-go--pending (< (float-time) deadline))
      (sleep-for (max 0 (min 0.05 (- deadline (float-time)))))
      (traceforge-run-go--retry)))
  (when traceforge-run-go--directory
    (ignore-error file-error (delete-directory traceforge-run-go--directory))))

(defun traceforge-run-go--output ()
  "在專用目錄配發未使用的檔名，不預先建立執行檔。"
  (traceforge-run-go--retry)
  (unless (and traceforge-run-go--directory (file-directory-p traceforge-run-go--directory))
    (setq traceforge-run-go--directory (make-temp-file "TF-GoRun-" t))
    (add-hook 'kill-emacs-hook #'traceforge-run-go--exit 95))
  (let (path)
    (while (or (not path) (file-exists-p path))
      (setq path (expand-file-name (format "run-%d.exe" (cl-incf traceforge-run-go--serial))
                                   traceforge-run-go--directory)))
    path))

(defun traceforge-run-go--tools (root folder)
  "確認 ROOT 內的 FOLDER 可使用模組，再取得本機工具與離線環境。"
  (traceforge-run-go--module root folder)
  (let* ((program (traceforge-run-go--program))
         (sdk (traceforge-run-go--sdk root program)))
    (list :program program :directory folder :environment (traceforge-run-go--environment sdk))))

(defun traceforge-run-go-context (root file)
  "取得 ROOT 中 FILE 的 Go 工具、套件目錄與建置環境，不讀取檔頭或配發產物。"
  (condition-case err
      (let* ((base (file-name-as-directory (traceforge-run-go--path root "專案")))
             (source (traceforge-run-go--source base file)))
        (traceforge-run-go--tools base (file-name-directory source)))
    (file-error (user-error "無法取得 Go 工具環境，%s" (error-message-string err)))))

(defun traceforge-run-go-configuration (root file)
  "為 ROOT 下的 FILE 建立套件建置與執行設定。
- 由呼叫端確認專案信任，儲存後重新取得設定。
- 使用完畢後呼叫 :cleanup 釋放該次建置產物。"
  (condition-case err
      (let* ((base (file-name-as-directory (traceforge-run-go--path root "專案")))
             (source (traceforge-run-go--source base file))
             (folder (file-name-directory source)))
        (when (string-suffix-p "_test.go" source)
          (user-error "目前無法直接執行 _test.go 檔案 %s" file))
        (traceforge-run-go--main source)
        (let* ((tools (traceforge-run-go--tools base folder))
               (output (traceforge-run-go--output)))
          (list :name (concat "go build " (file-name-nondirectory (directory-file-name folder)))
                :before (plist-put tools :arguments
                                   (list "build" "-o" (subst-char-in-string ?/ ?\\ output) "."))
                :program output :directory base
                :cleanup (lambda () (traceforge-run-go--remove output)))))
    (file-error (user-error "無法建立 Go 執行設定，%s" (error-message-string err)))))

(provide 'traceforge-run-go)
;;; traceforge-run-go.el ends here
