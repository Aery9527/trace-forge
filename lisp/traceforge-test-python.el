;;; traceforge-test-python.el --- Python 測試設定 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'python)
(require 'traceforge-run-python)

(defun traceforge-test-python--file (file)
  "核對本機 Python 來源路徑 FILE，不存取檔案系統。"
  (unless (and (stringp file) (string-match-p "\\`[a-zA-Z]:[/\\\\]" file)
               (not (string-search "\0" file)) (string-suffix-p ".py" file t))
    (user-error "請選擇本機 Python 原始碼"))
  (expand-file-name file))

(defun traceforge-test-python--buffer ()
  "核對目前分頁，套件初始化檔只提供一般腳本執行。"
  (unless (eq major-mode 'python-mode) (user-error "請在 Python 編輯模式選取測試"))
  (let ((file (traceforge-test-python--file buffer-file-name)))
    (unless (string-equal-ignore-case (file-name-nondirectory file) "__init__.py") file)))

(defconst traceforge-tp--bases
  '("TestCase" "unittest.TestCase" "unittest.case.TestCase"
    "IsolatedAsyncioTestCase" "unittest.IsolatedAsyncioTestCase")
  "靜態判斷直接繼承時接受的完整名稱。")

(cl-defstruct (traceforge-tp-decl (:constructor traceforge-tp-new))
  name                       ; 類別名稱或類別與方法的全名。
  pos                        ; 跳轉到的宣告關鍵字。
  end                        ; 類別最後一行正文的行尾，方法只記錄名稱與位置。
  shadowed)                  ; 較後的普通類別已覆蓋這個測試類別。

(defun traceforge-tp--base-p (known)
  "從目前的引數開頭核對一個完整基底，排除關鍵字引數與運算式。"
  (save-excursion
    (forward-comment (point-max))
    (when (looking-at (rx (+ (or word "_" "."))))
      (let ((base (match-string-no-properties 0)))
        (goto-char (match-end 0))
        (forward-comment (point-max))
        (and (memq (char-after) '(?, ?\))) (gethash base known))))))

(defun traceforge-tp--inherits-p (known)
  "從類別名稱之後檢查基底，僅在最外層逗號分隔處查詢 KNOWN。"
  (skip-chars-forward " \t")
  (when (eq (char-after) ?\()
    (let* ((open (point)) (end (scan-sexps open 1)))
      (when end
        (forward-char)
        (or (traceforge-tp--base-p known)
            (catch 'found
              (while (search-forward "," end t)
                (when (and (eq (nth 1 (syntax-ppss)) open)
                           (not (nth 8 (syntax-ppss)))
                           (traceforge-tp--base-p known))
                  (throw 'found t)))))))))

(defun traceforge-tp--start ()
  "從宣告反向尋找連續且縮排相同的裝飾器。"
  (save-excursion
    (let ((indent (current-indentation)) (start (line-beginning-position)))
      (while (and (> start (point-min))
                  (progn (goto-char start) (python-util-forward-comment -1)
                         (python-nav-beginning-of-statement)
                         (back-to-indentation)
                         (and (< (point) start) (= indent (current-indentation))
                              (eq (char-after) ?@))))
        (setq start (line-beginning-position)))
      start)))

(defun traceforge-tp--end ()
  "由宣告關鍵字取得最後一行正文的行尾。"
  (save-excursion
    (python-nav-end-of-defun)
    (if (and (eobp) (not (bolp))) (point) (1- (point)))))

(defun traceforge-tp--class-end ()
  "由頂層類別找到下一個頂層敘述，跨行內容交給 Python 模式判定。"
  (save-excursion
    (let ((start (point)))
      (forward-line 1)
      (if (re-search-forward "^[\f\r]*[^ \t\n\r\f#]" nil t)
          (backward-char)
        (goto-char (point-max)))
      (let ((state (syntax-ppss)))
        (if (or (nth 8 state) (not (zerop (car state)))
                (save-excursion (forward-line -1) (python-info-line-ends-backslash-p)))
            (progn (goto-char start) (traceforge-tp--end))
          (python-util-forward-comment -1)
          (line-end-position))))))

(defun traceforge-tp--header (known)
  "若目前行是可辨認的頂層測試類別，傳回宣告並更新 KNOWN。"
  (when (and (looking-at python-nav-beginning-of-defun-regexp)
             (not (nth 8 (syntax-ppss))))
    (let ((name (match-string-no-properties 1)) (after (match-end 1)))
      (if (save-excursion (goto-char after) (traceforge-tp--inherits-p known))
          (let ((entry (traceforge-tp-new :name name :pos (point) :end (traceforge-tp--class-end))))
            (puthash name entry known)
            entry)
        (let ((old (gethash name known)))
          (when (traceforge-tp-decl-p old)
            (setf (traceforge-tp-decl-shadowed old) t))
          (remhash name known)
          nil)))))

(defun traceforge-tp--method (entry indent)
  "辨認 ENTRY 內縮排為 INDENT 的直接測試方法。"
  (let ((name (match-string-no-properties 1)))
    (goto-char (match-beginning 0))
    (back-to-indentation)
    (when (and (string-prefix-p "test" name)
               (= indent (current-indentation)) (not (looking-at-p "class\\_>"))
               (let ((state (syntax-ppss))) (and (zerop (car state)) (not (nth 8 state)))))
      (traceforge-tp-new :pos (point) :name (concat (traceforge-tp-decl-name entry) "/" name)))))

(defun traceforge-tp--methods (entry)
  "列出 ENTRY 中由類別正文直接定義的方法。"
  (save-excursion
    (goto-char (traceforge-tp-decl-pos entry))
    (python-nav-end-of-statement)
    (python-util-forward-comment 1)
    (let ((indent (current-indentation)) (end (traceforge-tp-decl-end entry)) rows)
      (beginning-of-line)
      (when (and (> indent 0) (< (point) end))
        (while (re-search-forward python-nav-beginning-of-defun-regexp end t)
          (when-let* ((decl (save-excursion (traceforge-tp--method entry indent))))
            (push decl rows))))
      rows)))

(defun traceforge-tp--scan ()
  "掃描整份文件，依宣告位置反向排列。略過語法尚未完整的宣告。"
  (save-match-data
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (let ((case-fold-search nil) (known (make-hash-table :test #'equal)) rows)
          (dolist (base traceforge-tp--bases) (puthash base t known))
          (while (re-search-forward "^class\\_>" nil t)
            (let ((entry (save-excursion
                           (beginning-of-line)
                           (ignore-errors (traceforge-tp--header known)))))
              (when entry
                (push entry rows)
                (setq rows (nconc (ignore-errors (traceforge-tp--methods entry)) rows)))))
          rows)))))

(defun traceforge-tp--pick (pos class before after)
  "以 POS 檢查 CLASS 中相鄰的 BEFORE 方法正文與 AFTER 方法裝飾器。"
  (when after (goto-char (traceforge-tp-decl-pos after)))
  (if (and after (<= (traceforge-tp--start) pos))
      after
    (when before (goto-char (traceforge-tp-decl-pos before)))
    (if (and before (<= pos (traceforge-tp--end))) before class)))

(defun traceforge-tp--at-point (rows)
  "從反向排列的 ROWS 找出游標所屬宣告。"
  (let ((pos (point)) before after)
    (catch 'found
      (dolist (row rows)
        (cond
         ((traceforge-tp-decl-end row)
          (when (< (traceforge-tp-decl-end row) pos) (throw 'found nil))
          (goto-char (traceforge-tp-decl-pos row))
          (when (<= (traceforge-tp--start) pos)
            (throw 'found (traceforge-tp--pick pos row before after)))
          (setq before nil after nil))
         ((> (traceforge-tp-decl-pos row) pos) (setq after row))
         ((not before) (setq before row)))))))

(defun traceforge-test-python-select ()
  "回傳目前游標所在的測試，普通腳本為 nil。"
  (when-let* ((file (traceforge-test-python--buffer))
              (rows (traceforge-tp--scan)))
    (save-match-data
      (save-excursion
        (save-restriction
          (widen)
          (let ((entry (traceforge-tp--at-point rows)))
            (list :file file :test (and entry (traceforge-tp-decl-name entry)))))))))

(defun traceforge-test-python-position (name)
  "依 NAME 找出目前測試分頁的唯一宣告起點。"
  (unless (and (stringp name) (traceforge-test-python--buffer))
    (user-error "請選擇測試項目"))
  (traceforge-tp-decl-pos (traceforge-tp--unique (traceforge-tp--scan) name)))

(defun traceforge-tp--unique (rows name)
  "在 ROWS 找出 NAME 的唯一宣告，同時要求類別唯一。"
  (let* ((parent (substring name 0 (string-search "/" name)))
         (classes (seq-filter (lambda (row) (equal parent (traceforge-tp-decl-name row))) rows))
         (matches (seq-filter (lambda (row) (equal name (traceforge-tp-decl-name row))) rows)))
    (unless (and (length= classes 1) (not (traceforge-tp-decl-shadowed (car classes))) (length= matches 1))
      (user-error "找不到唯一的同名測試 %s" name))
    (car matches)))

(defun traceforge-test-python-label (choice)
  "依 CHOICE 中的來源與測試名稱組成選單與分頁標題。"
  (let ((file (traceforge-test-python--file (plist-get choice :file)))
        (name (plist-get choice :test)))
    (if name
        (format "Unittests for %s.%s" (file-name-base file) (subst-char-in-string ?/ ?. name))
      (concat "Unittests in " (file-name-nondirectory file)))))

(defun traceforge-tp--recheck (choice preview)
  "依 CHOICE 重查原檔，PREVIEW 允許尚未存檔的修改。"
  (let* ((file (traceforge-test-python--file (plist-get choice :file)))
         (buffer (get-file-buffer file)) (name (plist-get choice :test)))
    (unless buffer (user-error "請先開啟測試檔案 %s" file))
    (with-current-buffer buffer
      (unless (traceforge-test-python--buffer) (user-error "套件初始化檔不支援測試"))
      (unless preview
        (when (buffer-modified-p) (user-error "請先儲存測試檔案 %s" file))
        (unless (verify-visited-file-modtime buffer) (user-error "磁碟上的測試檔案已變更 %s" file)))
      (let ((rows (traceforge-tp--scan)))
        (unless rows (user-error "原檔已無可辨認的 unittest 類別"))
        (when name (traceforge-tp--unique rows name))))
    file))

(defun traceforge-tp--script (directory)
  "只使用安裝目錄 DIRECTORY 同層的隨附腳本。"
  (unless (and (stringp directory) (string-match-p "\\`[a-zA-Z]:[/\\\\]" directory))
    (user-error "需要 TraceForge 安裝目錄"))
  (let ((script (expand-file-name "../scripts/traceforge-unittest.py" directory)))
    (unless (and (file-regular-p script) (file-readable-p script))
      (user-error "找不到可讀取的 unittest 執行腳本 %s" script))
    script))

(defun traceforge-test-python-preview (root choice directory)
  "預檢 ROOT 下的 CHOICE 與安裝目錄 DIRECTORY，回傳測試名稱。"
  (traceforge-run-python-configuration root (traceforge-tp--recheck choice t))
  (traceforge-tp--script directory)
  (traceforge-test-python-label choice))

(defun traceforge-test-python-configuration (root choice directory)
  "為 ROOT 下已儲存的 CHOICE 建立設定，使用 DIRECTORY 對應的腳本。"
  (let* ((file (traceforge-tp--recheck choice nil))
         (config (traceforge-run-python-configuration root file))
         (script (traceforge-tp--script directory))
         (name (plist-get choice :test))
         (paths (list script (directory-file-name (expand-file-name root)) file)))
    (setf (plist-get config :name) (traceforge-test-python-label choice)
          (plist-get config :arguments)
          (append (mapcar (lambda (path) (subst-char-in-string ?/ ?\\ path)) paths)
                  (and name (split-string name "/"))))
    config))

(provide 'traceforge-test-python)
;;; traceforge-test-python.el ends here
