;;; code-mereology-leaf: lisp/sd-leaf-java-source.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'eglot)
(require 'traceforge-java-source)

(defconst tf-js-uri "jdt://contents/java.base/java.lang/String.java?x%3D1#id"
  "包含查詢參數與片段的 Java 類別位置。")
(defconst tf-js-range '(:start (:line 3 :character 17) :end (:line 3 :character 23))
  "由原查詢回傳的定位範圍。")
(defconst tf-js-text "// 原始碼😀\r\npackage java.lang;\r\n\r\npublic final class String {}\r\n"
  "保留換行與非 ASCII 文字的類別內容。")
(defconst tf-js-limit (* 2 1024 1024) "可快取內容的位元組上限。")
(defconst tf-js-dir "cache/java-source" "類別快取的相對路徑。")
(defvar tf-js-requests nil "依時間倒序排列的要求。")
(defvar tf-js-delivered nil "接收的內容或錯誤。")

(defun tf-js-request (uri resolve receive)
  "只記錄 URI、RESOLVE 和 RECEIVE，不執行外部工具。"
  (push (list uri resolve receive) tf-js-requests)
  t)

(defun tf-js-receive (raw coding reason)
  "記錄 RAW、CODING 和 REASON。"
  (push (list raw coding reason) tf-js-delivered))

(defun tf-js-ask (raw)
  "以 RAW 發起查詢，記下是否由類別模組處理。"
  (setq tf-js-requests nil tf-js-delivered nil)
  (traceforge-java-source-request raw #'ignore #'tf-js-receive))

(defun tf-js-plain (uri)
  "產生 URI 的一般位置。"
  (list :uri uri :range tf-js-range))

(defun tf-js-start (uri)
  "送入單一 URI 並核對第二次查詢。"
  (should (eq t (tf-js-ask (vector (tf-js-plain uri)))))
  (should (= 1 (length tf-js-requests)))
  (should (equal (caar tf-js-requests) uri))
  (should (eq (cadar tf-js-requests) #'ignore))
  (should-not tf-js-delivered))

(defun tf-js-reply (content &optional reason)
  "交付 CONTENT 或 REASON，回傳唯一一次交付的值。"
  (funcall (nth 2 (car tf-js-requests)) content (unless reason #'eglot-move-to-utf-16-linepos) reason)
  (should (= 1 (length tf-js-delivered)))
  (car tf-js-delivered))

(defun tf-js-path (name text)
  "由 TEXT 的位元組摘要取得檔名 NAME 應在的位置。"
  (let* ((hash (secure-hash 'sha256 (encode-coding-string text 'utf-8-unix)))
         (relative (string-join (list tf-js-dir hash name) "/")))
    (expand-file-name relative user-emacs-directory)))

(defun tf-js-bytes (file)
  "原樣讀回 FILE。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(defun tf-js-success (name content)
  "核對交付位置的 NAME、原範圍、編碼與磁碟上 CONTENT 的每個位元組。"
  (pcase-let* ((`(,raw ,coding ,reason) (tf-js-reply content))
               (path (tf-js-path name content)))
    (should-not reason)
    (should (eq coding #'eglot-move-to-utf-16-linepos))
    (let* ((parsed (traceforge-lsp-query-locations raw coding))
           (location (caar parsed)))
      (should (= (length (car parsed)) 1))
      (should (zerop (cdr parsed)))
      (should (string-equal-ignore-case path (traceforge-location-file location)))
      (should (equal (traceforge-location-start location) '(3 . 17)))
      (should (equal (traceforge-location-end location) '(3 . 23))))
    (should (equal (tf-js-bytes path) (encode-coding-string content 'utf-8-unix)))
    path))

(defun tf-js-failure (content)
  "要求 CONTENT 處理失敗，只交付具體錯誤。"
  (pcase-let ((`(,raw ,coding ,reason) (tf-js-reply content)))
    (should-not (or raw coding))
    (should (and (stringp reason) (not (string-empty-p reason))))
    reason))

(defmacro tf-js (&rest body)
  "以隔離的工作台根和快取執行 BODY。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "tf-js 類別 [A] " t))
          (root (expand-file-name "app/" base))
          (user-emacs-directory (expand-file-name "app2/" base))
          (cache (expand-file-name tf-js-dir user-emacs-directory))
          (make-backup-files nil) (create-lockfiles nil)
          (tf-js-requests nil) (tf-js-delivered nil))
     (unwind-protect
         (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () root))
                   ((symbol-function 'traceforge-lsp-query-class) #'tf-js-request))
           (make-directory root)
           ,@body)
       (delete-directory base t))))

(ert-deftest tf-js-filter ()
  "一般位置與連結共用類別辨認規則，保留順序、重複項及無效位置。"
  (let* ((first (tf-js-plain "file:///c:/app/Main.java"))
         (link (list :targetUri "file:///c:/src/Job.java" :uri tf-js-uri))
         (raw (vector (tf-js-plain tf-js-uri) first nil
                      (list :targetUri tf-js-uri) link first))
         (before (copy-tree raw t))
         (filtered (traceforge-java-source-filter raw)))
    (should (equal raw before))
    (should (equal filtered (cons (vector first nil link first) 2)))))

(ert-deftest tf-js-filter-prefix ()
  "只略過前綴與大小寫完全相符、且前綴後還有內容的類別位置。"
  (let ((raw (vector (tf-js-plain "JDT://contents/X") (tf-js-plain "jdt://contents/")
                     (tf-js-plain "jdt://content/X") (tf-js-plain "jdt://contentsX")
                     (tf-js-plain nil) 1)))
    (should (equal (traceforge-java-source-filter raw) (cons raw 0)))))

(ert-deftest tf-js-ordinary ()
  "一般、空、混合及其他協定位置皆交回原流程，不寫檔。"
  (tf-js
    (let ((ordinary (tf-js-plain "file:///c:/app/Main.java")))
      (dolist (raw (list nil [] ordinary (vector ordinary) (vector (tf-js-plain tf-js-uri) ordinary)
                         (tf-js-plain "jdt://wrong/X") (tf-js-plain "jdt://contents/")
                         (tf-js-plain "JDT://contents/X") (tf-js-plain nil) [1]))
        (should-not (tf-js-ask raw))
        (should-not tf-js-requests)
        (should-not tf-js-delivered)
        (should-not (file-exists-p cache))))))

(ert-deftest tf-js-multiple ()
  "全部為類別的多筆結果有專用提示，不查內容。"
  (tf-js
    (should (eq t (tf-js-ask (vector (tf-js-plain tf-js-uri) (list :targetUri tf-js-uri)))))
    (should-not tf-js-requests)
    (should (equal tf-js-delivered '((nil nil "類別庫內的多筆結果尚未支援"))))
    (should-not (file-exists-p cache))))

(ert-deftest tf-js-content ()
  "先等待內容，取得後才建立與工作台同前綴但位於外部的專用快取。"
  (tf-js
    (tf-js-start tf-js-uri)
    (should-not (file-exists-p cache))
    (tf-js-success "String.java" tf-js-text)))

(ert-deftest tf-js-link ()
  "LocationLink 使用選取範圍，不採用整份類別宣告的範圍。"
  (tf-js
    (let* ((link (list :targetUri tf-js-uri :targetSelectionRange tf-js-range
                       :targetRange '(:start (:line 0 :character 0) :end (:line 4 :character 0))))
           (copy (copy-tree link)))
      (should (tf-js-ask link))
      (tf-js-success "String.java" tf-js-text)
      (should (equal copy link)))))

(ert-deftest tf-js-name ()
  "合法的 Java 檔名只取最後一段，忽略參數與片段。"
  (tf-js
    (dolist (name '("Object.java" "X$Inner_2.java" "_A.java" "COM10.java"))
      (tf-js-start (concat "jdt://contents/java.base/" name "#/Other.java"))
      (tf-js-success name tf-js-text))))

(ert-deftest tf-js-unsafe-name ()
  "特殊路徑、保留裝置名稱、過長與不支援的檔名回退到固定名稱。"
  (tf-js
    (dolist (name (list "CON.java" "cOm1.java" "lpt9.java" "Aux.java" "NUL.java" "Prn.java"
                        "a..java" "A.java.exe" "1.java" "a%2Fb.java" "x\\X.java" "測試.java"
                        "C:Run.java" "Outer.class" "" (concat (make-string 300 ?x) ".java")))
      (tf-js-start (concat "jdt://contents/java.base/" name "?/Other.java"))
      (tf-js-success "Class.java" tf-js-text))))

(ert-deftest tf-js-limit ()
  "恰好 2 MiB 的 UTF-8 文字仍可開啟。"
  (tf-js
    (tf-js-start tf-js-uri)
    (tf-js-success "String.java" (concat "中" (make-string (- tf-js-limit 3) ?a)))))

(ert-deftest tf-js-too-large ()
  "以 UTF-8 位元組數判斷，超過一個位元組即拒絕。"
  (tf-js
    (tf-js-start tf-js-uri)
    (should (string-search "2 MiB" (tf-js-failure (concat "中" (make-string (- tf-js-limit 2) ?a)))))
    (should-not (file-exists-p cache))))

(ert-deftest tf-js-empty ()
  "沒有內容或內容不是文字都不得寫入。"
  (tf-js
    (dolist (bad '(nil "" [] 1 (:text "source")))
      (tf-js-start tf-js-uri)
      (tf-js-failure bad)
      (should-not (file-exists-p cache)))))

(ert-deftest tf-js-error ()
  "錯誤物件與逾時文字原樣交給接收者。"
  (tf-js
    (dolist (error '("類別原始碼查詢逾時" (:code 42 :message "讀取失敗 %s")))
      (tf-js-start tf-js-uri)
      (should (equal (tf-js-reply nil error) (list nil nil error)))
      (should-not (file-exists-p cache)))))

(ert-deftest tf-js-under-root ()
  "大小寫不同也不可把原始碼快取建立在專案內。"
  (tf-js
    (let ((user-emacs-directory (expand-file-name "data/" (upcase root))))
      (tf-js-start tf-js-uri)
      (should (string-search "專案" (tf-js-failure tf-js-text)))
      (should-not (file-exists-p user-emacs-directory)))))

(ert-deftest tf-js-reuse ()
  "相同內容不重寫。不同內容使用另一份快取。"
  (tf-js
    (tf-js-start tf-js-uri)
    (let ((path (tf-js-success "String.java" tf-js-text))
          (changed (concat tf-js-text "// new\n")))
      (tf-js-start tf-js-uri)
      (cl-letf (((symbol-function 'write-region)
                 (lambda (&rest _) (error "不應寫入"))))
        (should (equal (tf-js-success "String.java" tf-js-text) path)))
      (tf-js-start tf-js-uri)
      (should-not (equal (tf-js-success "String.java" changed) path))
      (should (equal (tf-js-bytes path) (encode-coding-string tf-js-text 'utf-8-unix))))))

(defun tf-js-conflict (path)
  "核對 PATH 中的既有內容未被取代，且有修復方式。"
  (let ((reason (tf-js-failure tf-js-text)))
    (should (string-search path reason))
    (should (string-search "刪除" reason))
    (should (equal (tf-js-bytes path) "broken"))))

(ert-deftest tf-js-damaged ()
  "已有不同內容，不覆寫也不開啟。"
  (tf-js
    (tf-js-start tf-js-uri)
    (let ((path (tf-js-path "String.java" tf-js-text)))
      (make-directory (file-name-directory path) t)
      (write-region "broken" nil path nil 'silent)
      (tf-js-conflict path))))

(defun tf-js-race (same)
  "另一行程在改名之前建立檔案，SAME 為真時內容相同。"
  (tf-js
    (tf-js-start tf-js-uri)
    (let ((path (tf-js-path "String.java" tf-js-text))
          (rename (symbol-function 'rename-file)) temp)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (from to &optional replace)
                   (setq temp from)
                   (if same (copy-file from to)
                     (write-region "broken" nil to nil 'silent))
                   (funcall rename from to replace))))
        (if same (tf-js-success "String.java" tf-js-text) (tf-js-conflict path)))
      (should (equal (file-name-directory path) (file-name-directory temp)))
      (should-not (file-exists-p temp)))))

(ert-deftest tf-js-race-same ()
  "另一工作台先發布相同內容時可沿用。"
  (tf-js-race t))

(ert-deftest tf-js-race-other ()
  "另一行程先發布不同內容時不覆寫。"
  (tf-js-race nil))

(ert-deftest tf-js-no-directory ()
  "快取目錄無法建立時保留阻擋的檔案。"
  (tf-js
    (tf-js-start tf-js-uri)
    (make-directory (file-name-directory cache) t)
    (write-region "data" nil cache nil 'silent)
    (tf-js-failure tf-js-text)
    (should (equal (tf-js-bytes cache) "data"))))

(defun tf-js-interrupt (operation)
  "在 OPERATION 失敗後不得留下不完整的原始碼或暫存檔案。"
  (tf-js
    (tf-js-start tf-js-uri)
    (let ((path (tf-js-path "String.java" tf-js-text)) called)
      (cl-letf (((symbol-function operation)
                 (lambda (&rest _)
                   (setq called t)
                   (signal 'file-error '("拒絕存取")))))
        (should (string-search "拒絕存取" (tf-js-failure tf-js-text))))
      (should called)
      (should-not (file-exists-p path))
      (should-not (directory-files (file-name-directory path) nil directory-files-no-dot-files-regexp)))))

(ert-deftest tf-js-write-error ()
  "寫入失敗清走本次暫存檔。"
  (tf-js-interrupt 'write-region))

(ert-deftest tf-js-rename-error ()
  "改名失敗清走本次暫存檔。"
  (tf-js-interrupt 'rename-file))

(defun tf-js-run ()
  "在 Windows 原生視窗執行類別原始碼測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-js-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-js-run 95)
