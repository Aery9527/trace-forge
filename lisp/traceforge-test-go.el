;;; traceforge-test-go.el --- 選取 Go 測試並準備執行設定 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)
(require 'traceforge-run-go)

(defun traceforge-test-go--name ()
  "從 func 關鍵字之後取得符合 Go 頂層測試命名規則的名稱。"
  (forward-comment (point-max))
  (when (looking-at "Test[[:alnum:]_]*")
    (let ((name (match-string-no-properties 0)))
      (goto-char (match-end 0))
      (unless (or (equal name "TestMain")
                  (and (> (length name) 4)
                       (eq (get-char-code-property (aref name 4) 'general-category) 'Ll)))
        name))))

(defun traceforge-test-go--group (opening)
  "略過註解後，若有以 OPENING 開頭的成對區塊就前進至其後。"
  (forward-comment (point-max))
  (when (eq (char-after) opening)
    (when-let* ((end (ignore-error scan-error (scan-sexps (point) 1))))
      (goto-char end))))

(defun traceforge-test-go--declaration (start)
  "從 func 之後檢查 START 處的頂層宣告，成功時前進至函式結尾並回傳名稱。"
  (let ((state (save-excursion (syntax-ppss start))))
    (when (and (zerop (car state)) (not (nth 8 state)))
      (when-let* ((name (traceforge-test-go--name))
                  ((traceforge-test-go--group ?\())
                  ((traceforge-test-go--group ?{)))
        name))))

(defun traceforge-test-go--scan ()
  "掃描完整分頁，回傳游標所在測試名稱與依宣告順序排列的名稱及起點配對。"
  (save-match-data
    (save-excursion
      (save-restriction
        (widen)
        (let ((cursor (point)) (case-fold-search nil) selected names)
          (goto-char (point-min))
          (while (re-search-forward "\\_<func\\_>" nil t)
            (let* ((start (match-beginning 0))
                   (name (traceforge-test-go--declaration start)))
              (when name (push (cons name start) names))
              (when (and name (<= start cursor) (< cursor (point))) (setq selected name))))
          (unless names (user-error "此檔案沒有可執行的 Go 測試"))
          (cons selected (nreverse names)))))))

(defun traceforge-test-go--file (file)
  "核對 FILE 是本機的 Go 測試檔路徑，不開啟檔案。"
  (unless (and (stringp file) (string-match-p "\\`[a-zA-Z]:[/\\\\]" file)
               (not (string-search "\0" file)))
    (user-error "請選擇本機的 Go 測試檔案"))
  (let* ((path (expand-file-name file)) (name (file-name-nondirectory path)))
    (unless (and (string-suffix-p "_test.go" name) (not (string-match-p "\\`[._]" name)))
      (user-error "請選擇不以點或底線開頭的 _test.go 檔案"))
    path))

(defun traceforge-test-go--mode ()
  "確認可用目前分頁的 Go 語法資訊。"
  (unless (eq major-mode 'go-mode) (user-error "請在 go-mode 中選取測試")))

(defun traceforge-test-go-select ()
  "從目前的 Go 分頁選取單項或整檔測試。"
  (traceforge-test-go--mode)
  (list :file (traceforge-test-go--file buffer-file-name) :test (car (traceforge-test-go--scan))))

(defun traceforge-test-go-position (full-name)
  "在目前測試檔定位 FULL-NAME 的唯一頂層測試，回傳 func 的起點。"
  (save-match-data
    (traceforge-test-go--mode)
    (traceforge-test-go--file buffer-file-name)
    (unless (and (stringp full-name) (not (string-empty-p full-name)))
      (user-error "請選擇要定位的測試"))
    (let* ((name (substring full-name 0 (string-search "/" full-name)))
           (entries (cdr (traceforge-test-go--scan)))
           (matches (seq-filter (lambda (entry) (equal name (car entry))) entries)))
      (unless (length= matches 1) (user-error "目前檔案中找不到唯一的同名測試"))
      (cdar matches))))

(defun traceforge-test-go--current (file preview)
  "依 FILE 目前的宣告列舉名稱，只有預檢 PREVIEW 可略過儲存和磁碟時間核對。"
  (let ((buffer (get-file-buffer file)))
    (unless buffer (user-error "請先開啟測試檔案 %s" file))
    (with-current-buffer buffer
      (traceforge-test-go--mode)
      (unless preview
        (when (buffer-modified-p) (user-error "請先儲存測試檔案 %s" file))
        (unless (verify-visited-file-modtime buffer) (user-error "磁碟上的測試檔案已變更 %s" file)))
      (mapcar #'car (cdr (traceforge-test-go--scan))))))

(defconst traceforge-test-go--limit 30000 "名稱篩選條件的 UTF-8 位元組上限。")

(defun traceforge-test-go--pattern (names test)
  "核對 NAMES 仍包含 TEST 並建立完整名稱樣式。TEST 為 nil 時列出全檔測試。"
  (when test
    (unless (member test names) (user-error "檔案已不含測試 %s" test))
    (setq names (list test)))
  (let ((pattern (concat "^" (string-join names "$|^") "$")))
    (when (> (string-bytes (encode-coding-string pattern 'utf-8-unix)) traceforge-test-go--limit)
      (user-error "Go 測試名稱樣式過長，請在單項測試內執行"))
    pattern))

(defvar traceforge-test-go--directory nil "工作階段專用的 Go 測試暫存目錄。")
(defvar traceforge-test-go--pending nil "先前清理時遇到檔案錯誤的執行目錄。")

(defun traceforge-test-go--nonempty (dir)
  "先移除空目錄或接合點 DIR，只在確認為非空目錄時允許列舉。"
  (condition-case err
      (progn (delete-directory dir) nil)
    (file-error
     (if (and (eq (car err) 'file-error) (equal (nth 2 err) "Directory not empty"))
         t
       (signal (car err) (cdr err))))))

(defun traceforge-test-go--block (dir)
  "只移除第二層建置目錄 DIR 的直接檔案。"
  (when (traceforge-test-go--nonempty dir)
    (cl-loop for file in (directory-files dir t directory-files-no-dot-files-regexp t)
             when (file-regular-p file) do (delete-file file))
    (traceforge-test-go--nonempty dir)))

(defun traceforge-test-go--children (dir pattern clean)
  "只對 DIR 中名稱符合 PATTERN 的子目錄執行 CLEAN，最後再嘗試移除空目錄。"
  (when (traceforge-test-go--nonempty dir)
    (let ((case-fold-search nil))
      (cl-loop for path in (directory-files dir t directory-files-no-dot-files-regexp t)
               when (and (string-match-p pattern (file-name-nondirectory path)) (file-directory-p path))
               do (funcall clean path)))
    (traceforge-test-go--nonempty dir)))

(defun traceforge-test-go--build (dir)
  "只進入建置目錄 DIR 中 Go 配發的第二層目錄。"
  (traceforge-test-go--children dir "\\`b[0-9]+\\'" #'traceforge-test-go--block))

(defun traceforge-test-go--remove (dir)
  "程序結束後清理專用目錄 DIR，遇到占用時留待重試。"
  (condition-case nil
      (when (file-directory-p dir)
        (traceforge-test-go--children dir "\\`go-build[0-9]+\\'" #'traceforge-test-go--build))
    (file-error (cl-pushnew dir traceforge-test-go--pending :test #'equal))))

(defun traceforge-test-go--retry ()
  "只重試已經要求清理的目錄。"
  (let ((dirs traceforge-test-go--pending))
    (setq traceforge-test-go--pending nil)
    (mapc #'traceforge-test-go--remove dirs)))

(defun traceforge-test-go--exit ()
  "在停止執行之後短暫等待 Windows 釋放檔案，最後移除空的工作階段目錄。"
  (let ((deadline (+ (float-time) 0.5)))
    (traceforge-test-go--retry)
    (while (and traceforge-test-go--pending (< (float-time) deadline))
      (sleep-for (max 0 (min 0.05 (- deadline (float-time)))))
      (traceforge-test-go--retry)))
  (when traceforge-test-go--directory
    (ignore-error file-error (delete-directory traceforge-test-go--directory))))

(defun traceforge-test-go--temp ()
  "所有檢查通過後才建立本次專用的暫存目錄。"
  (traceforge-test-go--retry)
  (unless (and traceforge-test-go--directory (file-directory-p traceforge-test-go--directory))
    (setq traceforge-test-go--directory (make-temp-file "TF-GoTests-" t))
    (add-hook 'kill-emacs-hook #'traceforge-test-go--exit 95))
  (make-temp-file (expand-file-name "run-" traceforge-test-go--directory) t))

(defun traceforge-test-go-label (choice)
  "只依選擇 CHOICE 組出測試的顯示名稱。"
  (let ((file (plist-get choice :file)) (test (plist-get choice :test)))
    (if test
        (concat test " in " (file-name-nondirectory (directory-file-name (file-name-directory file))))
      (file-name-nondirectory file))))

(defun traceforge-test-go--prepare (root choice preview)
  "核對 ROOT 的選擇 CHOICE 和工具。PREVIEW 只回傳名稱，正式執行才配發目錄。"
  (condition-case err
      (let* ((file (traceforge-test-go--file (plist-get choice :file)))
             (test (plist-get choice :test))
             (pattern (traceforge-test-go--pattern (traceforge-test-go--current file preview) test))
             (context (traceforge-run-go-context root file))
             (name (traceforge-test-go-label choice)))
        (if preview name
          (let ((temp (traceforge-test-go--temp)))
            (push (concat "GOTMPDIR=" (subst-char-in-string ?/ ?\\ temp)) (plist-get context :environment))
            (append (list :name name :arguments (list "test" "-json" "-count=1" "-run" pattern ".")
                          :cleanup (lambda () (traceforge-test-go--remove temp)))
                    context))))
    (file-error (user-error "無法建立 Go 測試設定，%s" (error-message-string err)))))

(defun traceforge-test-go-preview (root choice)
  "儲存前預檢 ROOT 的選擇 CHOICE，回傳執行名稱，不配發暫存目錄。"
  (traceforge-test-go--prepare root choice t))

(defun traceforge-test-go-configuration (root choice)
  "為 ROOT 下的選擇 CHOICE 建立一次執行設定。
先取得信任並儲存檔案。未啟動或程序已結束後呼叫 :cleanup。"
  (traceforge-test-go--prepare root choice nil))

(provide 'traceforge-test-go)
;;; traceforge-test-go.el ends here
