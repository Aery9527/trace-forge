;;; traceforge-java-source.el --- Java 類別原始碼 -*- lexical-binding: t; -*-
(require 'eglot)
(require 'traceforge-lsp-query)
(require 'traceforge-workbench)

(defconst traceforge-java-source--prefix "jdt://contents/" "JDT LS 類別位置的前綴。")

(defconst traceforge-java-source--limit (* 2 1024 1024) "單份 UTF-8 原始碼的位元組上限。")
(defconst traceforge-java-source--name
  (rx bos (in "A-Za-z_$") (** 0 119 (in "A-Za-z0-9_$")) ".java" eos)
  "允許用作分頁檔名的 Java 類別名稱，保留路徑長度空間。")
(defconst traceforge-java-source--device
  (rx bos (or "con" "aux" "prn" "nul" (seq (or "com" "lpt") (in "1-9"))) ".java" eos)
  "Windows 保留裝置名稱。")

(defun traceforge-java-source--filename (uri)
  "只使用 URI 路徑末段的合法檔名，不解碼或展開路徑。"
  (let* ((path (substring-no-properties uri 0 (string-match-p "[?#]" uri)))
         (name (substring path (1+ (cl-position ?/ path :from-end t))))
         (case-fold-search nil))
    (if (and (string-match-p traceforge-java-source--name name)
             (not (string-match-p traceforge-java-source--device (downcase name))))
        name "Class.java")))

(defun traceforge-java-source--bytes (content)
  "將非空的類別內容 CONTENT 編碼成限制大小的 UTF-8 位元組。"
  (unless (and (stringp content) (not (string-empty-p content)))
    (user-error "Java 服務沒有提供類別原始碼"))
  (let ((bytes (encode-coding-string content 'utf-8-unix)))
    (when (> (length bytes) traceforge-java-source--limit)
      (user-error "Java 類別原始碼超過 2 MiB"))
    bytes))

(defun traceforge-java-source--verify (file bytes)
  "核對既有 FILE 與 BYTES 完全一致，不取代不同內容。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file nil 0 (1+ (length bytes)))
    (unless (equal bytes (buffer-string))
      (user-error "Java 類別快取內容不符。請刪除 %s 後重試。" file))))

(defun traceforge-java-source--publish (file bytes)
  "透過同目錄暫存檔寫入 BYTES，若 FILE 先由其他視窗發布則核對內容。"
  (if (file-exists-p file) (traceforge-java-source--verify file bytes)
    (let ((temp (make-temp-file (expand-file-name "jdt-" (file-name-directory file))))
          (coding-system-for-write 'no-conversion))
      (unwind-protect
          (progn
            (write-region bytes nil temp nil 'silent)
            (condition-case nil
                (rename-file temp file nil)
              (file-already-exists (traceforge-java-source--verify file bytes))))
        (when (file-exists-p temp) (delete-file temp))))))

(defun traceforge-java-source--cache (uri content)
  "將 URI 的 CONTENT 快取在工作台之外，回傳檔案的本機 URI。"
  (let* ((root (file-name-as-directory (expand-file-name (traceforge-workbench-root))))
         (base (expand-file-name "cache/java-source/" user-emacs-directory))
         (bytes (traceforge-java-source--bytes content))
         (dir (expand-file-name (secure-hash 'sha256 bytes) base))
         (file (expand-file-name (traceforge-java-source--filename uri) dir)))
    (when (string-prefix-p root file t) (user-error "Java 類別快取不可位於專案內"))
    (make-directory dir t)
    (traceforge-java-source--publish file bytes)
    (eglot-path-to-uri file)))

(defun traceforge-java-source--receiver (uri range callback)
  "把 URI 的內容轉為同一 RANGE 的本機位置，只交付 CALLBACK 一次。"
  (lambda (content coding reason)
    (let ((result
           (condition-case err
               (if reason (list nil nil reason)
                 (let ((file (traceforge-java-source--cache uri content)))
                   (list (list :uri file :range range) coding nil)))
             (error (list nil nil (error-message-string err))))))
      (apply callback result))))

(defun traceforge-java-source--uri (location)
  "取得 LOCATION 的原始類別 URI，只接受 JDT LS 的內容位置。"
  (when (plistp location)
    (let ((uri (plist-get location (if (plist-member location :targetUri) :targetUri :uri))))
      (and (stringp uri) (string-prefix-p traceforge-java-source--prefix uri)
           (> (length uri) (length traceforge-java-source--prefix)) uri))))

(defun traceforge-java-source-filter (raw)
  "從多筆位置向量 RAW 排除類別庫，回傳剩餘位置向量與排除筆數的點對。"
  (let ((items (cl-remove-if #'traceforge-java-source--uri raw)))
    (cons items (- (length raw) (length items)))))

(defun traceforge-java-source--request (location resolve callback)
  "以 RESOLVE 要求 LOCATION 的內容，交付給 CALLBACK。"
  (when-let* ((uri (traceforge-java-source--uri location)))
    (let* ((key (if (plist-member location :targetUri) :targetSelectionRange :range))
           (receive (traceforge-java-source--receiver uri (plist-get location key) callback)))
      (traceforge-lsp-query-class uri resolve receive))
    t))

(defun traceforge-java-source-request (raw resolve callback)
  "透過 RESOLVE 處理 RAW 的類別位置，交給 CALLBACK。一般結果回傳 nil。"
  (cond
   ((not (vectorp raw)) (traceforge-java-source--request raw resolve callback))
   ((= (length raw) 1) (traceforge-java-source--request (aref raw 0) resolve callback))
   ((and (> (length raw) 1) (seq-every-p #'traceforge-java-source--uri raw))
    (funcall callback nil nil "類別庫內的多筆結果尚未支援")
    t)))

(provide 'traceforge-java-source)
;;; traceforge-java-source.el ends here
