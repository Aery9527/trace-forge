;;; code-mereology-leaf: lisp/sd-leaf-text-search.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-text-search)

(defun tf-text-create (root relative)
  "在 ROOT 內建立 RELATIVE，以路徑為內容。"
  (let ((path (expand-file-name relative root)))
    (make-directory (file-name-directory path) t)
    (with-temp-file path (insert relative))
    path))

(ert-deftest tf-search-shim ()
  "只接受既有 rg.exe 的絕對路徑，無法辨識時仍用原程式。"
  (let* ((root (make-temp-file "tf-shim " t))
         (exe (tf-text-create root "rg.exe"))
         (actual (tf-text-create root "含 空白/rg.exe"))
         (shim (expand-file-name "rg.shim" root)))
    (unwind-protect
        (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) exe)))
          (should (equal (traceforge-text-search-program) exe))
          (dolist (bad '("unexpected" "path = \"sub/rg.exe\"" "path = \"C:/no-such-tf/rg.exe\""))
            (with-temp-file shim (insert bad))
            (should (equal (traceforge-text-search-program) exe)))
          (with-temp-file shim (insert "path = \"" (subst-char-in-string ?/ ?\\ actual) "\"\n"))
          (should (equal (expand-file-name (traceforge-text-search-program)) actual)))
      (delete-directory root t))))

(defconst tf-text-page 950 "繁體中文系統字碼頁。")
(defconst tf-text-dir "C:/專案 甲/" "可表示的完整目錄。")
(defconst tf-text-long "C:/工作😀/" "需要短路徑的目錄。")
(defconst tf-text-short "C:/WORK~1/" "可表示的短目錄。")

(ert-deftest tf-text-directory-valid ()
  "可往返的完整磁碟機及共用路徑依原樣傳回，不要求短路徑。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) (ert-fail "不應取得短路徑"))))
      (dolist (path (list tf-text-dir "D:\\dir\\" "c:/test" "//server/share/" "\\\\nas\\共用\\dir"))
        (should (equal (traceforge-text-search-directory path) path))))))

(ert-deftest tf-text-directory-invalid ()
  "不把相對路徑、缺少共用名稱或 TRAMP 路徑當成本機完整路徑。"
  (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t)))
    (dolist (path '(nil 3 "" "d:here" "~" "sub" "/tmp" "\\dir" "//server/" "/ssh:box:/tmp"
                    "c:/bad\0dir"))
      (should-error (traceforge-text-search-directory path) :type 'file-error))))

(ert-deftest tf-text-directory-missing ()
  "已消失的目錄和一般檔案回報路徑錯誤。"
  (let ((path (make-temp-file "tf-missing")))
    (unwind-protect
        (should-error (traceforge-text-search-directory path) :type 'file-error)
      (delete-file path))
    (should-error (traceforge-text-search-directory path) :type 'file-error)))

(ert-deftest tf-text-directory-short ()
  "不能以系統字碼頁往返的路徑，接受可表示的短路徑。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name)
               (lambda (path) (should (equal path tf-text-long)) tf-text-short)))
      (should (equal (traceforge-text-search-directory tf-text-long) tf-text-short)))))

(ert-deftest tf-text-directory-unavailable ()
  "未提供短名或短名本身仍無法表示時都拒絕啟動。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t)))
      (dolist (short '(nil "C:/caféx/"))
        (cl-letf (((symbol-function 'w32-short-file-name)
                   (lambda (_) short)))
          (should-not (traceforge-text-search-directory tf-text-long)))))))

(ert-deftest tf-text-directory-unknown ()
  "未知字碼頁時只接受 ASCII，包含短路徑。"
  (let ((w32-ansi-code-page 987654))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) nil)))
      (should (equal (traceforge-text-search-directory tf-text-short) tf-text-short))
      (should-not (traceforge-text-search-directory tf-text-dir)))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) tf-text-short)))
      (should (equal (traceforge-text-search-directory tf-text-dir) tf-text-short)))))

(ert-deftest tf-text-directory-unicode ()
  "UTF-8 系統字碼頁不需將表情符號轉為短路徑。"
  (let ((w32-ansi-code-page 65001))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) (ert-fail "不應取得短路徑"))))
      (should (equal (traceforge-text-search-directory tf-text-long) tf-text-long)))))

(defconst tf-text-chinese-case "中A a" "中文字與不分大小寫的命中測例。")
(defconst tf-text-letter "a" "單字邊界測試查詢。")
(defconst tf-text-ignore ".gitignore" "版本庫忽略規則檔。")
(defconst tf-text-ignored "ignore.md\n" "忽略的 Markdown 檔名。")
(defconst tf-text-name "a.txt" "一般搜尋測試檔。")
(defconst tf-text-query "foo" "基本查詢文字。")
(defconst tf-text-other "bar" "另一筆獨立查詢。")
(defconst tf-text-pattern "foo(" "只有純文字模式才有效的查詢。")
(defconst tf-text-end "$" "行尾正規式。")
(defconst tf-text-mask "*.MD" "只含 Markdown 的檔名條件。")
(defconst tf-text-limit 100 "測試預設的命中上限。")
(defconst tf-text-timeout 10 "等候完成通知的最長秒數。")
(defvar tf-text-root nil "隔離的搜尋目錄。")
(defvar tf-text-jobs nil "目前測試應收回的搜尋。")

(defmacro tf-text-fixture (&rest body)
  "以空白搜尋目錄執行 BODY，不論結果都取消未完成的搜尋。"
  (declare (indent 0))
  `(let ((tf-text-root (file-name-as-directory (make-temp-file "tf-search files " t)))
         (tf-text-jobs nil))
     (unwind-protect
         (progn ,@body)
       (mapc #'traceforge-text-search-cancel tf-text-jobs)
       (delete-directory tf-text-root t))))

(defun tf-text-write (name text &optional coding)
  "以指定 CODING 寫入 NAME 的 TEXT，預設使用 UTF-8 與 LF。"
  (let ((file (tf-text-create tf-text-root name))
        (coding-system-for-write (or coding 'utf-8-unix)))
    (with-temp-file file (insert text))
    file))

(defun tf-text-input (query &rest fields)
  "建立 QUERY 的測試請求，FIELDS 可覆寫各欄。"
  (apply #'make-traceforge-text-request :query query
         (append fields (list :directory tf-text-root :limit tf-text-limit))))

(defun tf-text-start (request callback)
  "啟動 REQUEST 並記錄識別物件，結果交由 CALLBACK。"
  (let ((job (traceforge-text-search-start request callback)))
    (should job)
    (push job tf-text-jobs)
    job))

(defun tf-text-wait (ready)
  "處理行程與計時事件至 READY 成立，再保留時間給遲到的通知。"
  (let ((until (+ (float-time) tf-text-timeout)))
    (while (and (not (funcall ready)) (< (float-time) until))
      (accept-process-output nil 0.01))
    (should (funcall ready))
    (sleep-for 0.04)))

(defun tf-text-run (request)
  "執行 REQUEST，確認只在啟動後收到一次回呼。"
  (let (results)
    (tf-text-start request (lambda (result) (push result results)))
    (should-not results)
    (tf-text-wait (lambda () results))
    (should (= 1 (length results)))
    (car results)))

(defun tf-text-success (query &rest fields)
  "確認 QUERY 搭配 FIELDS 正常完成，回傳結果列。"
  (let* ((result (tf-text-run (apply #'tf-text-input query fields)))
         (rows (plist-get result :rows)))
    (should-not (plist-get result :problem))
    (should-not (plist-get result :truncated))
    (should (zerop (plist-get result :skipped)))
    (should (= (plist-get result :count)
               (cl-loop for row in rows sum (length (traceforge-text-row-ranges row)))))
    rows))

(defun tf-text-files (rows)
  "按檔名排序 ROWS，避免依賴 ripgrep 輸出順序。"
  (sort (mapcar (lambda (row) (file-relative-name (traceforge-text-row-file row) tf-text-root))
                rows) #'string<))

(ert-deftest tf-text-bad-request ()
  "拒絕非請求、非單行查詢、無效上限與非布林選項，不建立行程。"
  (tf-text-fixture
    (cl-letf (((symbol-function 'make-process) (lambda (&rest _) (ert-fail "不該啟動"))))
      (dolist (query '(nil 3 "" "a\nb" "a\rb" "a\0b"))
        (should-error (traceforge-text-search-start (tf-text-input query) #'ignore) :type 'user-error))
      (dolist (limit '(nil 0 -1 0.5 "3"))
        (should-error (traceforge-text-search-start
                       (tf-text-input tf-text-query :limit limit) #'ignore) :type 'user-error))
      (dolist (key '(:case-sensitive :word :regexp :top-only))
        (should-error (traceforge-text-search-start
                       (tf-text-input tf-text-query key 1) #'ignore) :type 'user-error))
      (should-error (traceforge-text-search-start nil #'ignore) :type 'user-error)
      (should-error (traceforge-text-search-start (tf-text-input tf-text-query) nil) :type 'user-error))))

(ert-deftest tf-text-bad-cancel ()
  "只接受搜尋識別物件。"
  (dolist (job (list nil t "rg" (make-traceforge-text-request)))
    (should-error (traceforge-text-search-cancel job) :type 'user-error)))

(ert-deftest tf-text-bad-mask ()
  "拒絕含歧義、非 ASCII、目錄或空項的遮罩。"
  (tf-text-fixture
    (dolist (mask '(t "" "  " "," "*.a," "*.b,,*.a" "!" "! " "檔案.*"
                    "a/b" "a\\b" "a:b" "a[b" "a]b" "a{b" "a}b" "a\nb" "a\0b" "\tx" "x\177"))
      (should-error (traceforge-text-search-start (tf-text-input tf-text-query :mask mask) #'ignore)
                    :type 'user-error))))

(ert-deftest tf-text-start-errors ()
  "找不到程式、路徑無法表示、目錄不存在與行程啟動失敗都在啟動時拒絕。"
  (tf-text-fixture
    (let ((request (tf-text-input tf-text-query)) (before (process-list)))
      (cl-letf (((symbol-function 'traceforge-text-search-program) (lambda () nil)))
        (should-error (traceforge-text-search-start request #'ignore) :type 'user-error))
      (cl-letf (((symbol-function 'traceforge-text-search-directory) (lambda (_) nil)))
        (should-error (traceforge-text-search-start request #'ignore) :type 'user-error))
      (should-error (traceforge-text-search-start
                     (tf-text-input tf-text-query :directory "relative") #'ignore) :type 'file-error)
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest _) (signal 'file-error '("無法啟動")))))
        (should-error (traceforge-text-search-start request #'ignore) :type 'file-error))
      (should-not (cl-set-difference (process-list) before)))))

(ert-deftest tf-text-default ()
  "不分大小寫，保留同一行所有命中、行號與完整路徑。"
  (tf-text-fixture
    (let ((file (tf-text-write "目錄/中文 😀.txt" (concat "first\n" tf-text-chinese-case "\n"))))
      (should (equal (tf-text-success tf-text-letter)
                     (list (make-traceforge-text-row :file file :line 2 :text tf-text-chinese-case
                                                      :ranges '((1 . 2) (3 . 4)))))))))

(ert-deftest tf-text-stdin ()
  "使用 UTF-8 標準輸入。中文、重音、四位元組字元與類似選項的文字不可進入參數列。"
  (tf-text-fixture
    (tf-text-write tf-text-name "中文 é 𠮷 😀 --help & \"()\"\n")
    (let ((start (symbol-function 'make-process)))
      (dolist (query '("中文" "é" "𠮷" "😀" "--help & \"()\""))
        (let (args)
          (cl-letf (((symbol-function 'make-process)
                     (lambda (&rest options)
                       (setq args (plist-get options :command))
                       (apply start options))))
            (should (= 1 (length (tf-text-success query)))))
          (should (member "--no-config" args))
          (should (member "--json" args))
          (should (equal (cadr (member "-f" args)) "-"))
          (should-not (string-search query (string-join args " "))))))))

(ert-deftest tf-text-chars ()
  "含 BOM 與 CRLF 時，回傳起訖點為不含 BOM 的字元索引。"
  (tf-text-fixture
    (let* ((s "甲😀中𠮷é中")
           (file (tf-text-write tf-text-name (concat s "\n") 'utf-8-with-signature-dos)))
      (should (equal (tf-text-success "中")
                     (list (make-traceforge-text-row :file file :line 1 :text s
                                                      :ranges '((2 . 3) (5 . 6)))))))))

(ert-deftest tf-text-case ()
  "區分大小寫時只命中相同字形，查無結果正常完成。"
  (tf-text-fixture
    (tf-text-write tf-text-name "Foo foo FOOD")
    (should (equal (traceforge-text-row-ranges
                    (car (tf-text-success tf-text-query :case-sensitive t))) '((4 . 7))))
    (should-not (tf-text-success tf-text-other))))

(ert-deftest tf-text-word ()
  "完整單字比對以 Unicode 邊界為準。"
  (tf-text-fixture
    (tf-text-write tf-text-name tf-text-chinese-case)
    (should (equal (traceforge-text-row-ranges (car (tf-text-success tf-text-letter :word t))) '((3 . 4))))))

(ert-deftest tf-text-literal ()
  "純文字保留括號與尾端空白。"
  (tf-text-fixture
    (tf-text-write tf-text-name "foo(\nfoo\nfoo b")
    (should (= 1 (traceforge-text-row-line (car (tf-text-success tf-text-pattern)))))
    (should (equal '(3) (mapcar #'traceforge-text-row-line (tf-text-success "foo "))))))

(ert-deftest tf-text-regexp ()
  "正規式可配對數字，零寬行尾不包含 CR，空行也計數。"
  (tf-text-fixture
    (tf-text-write tf-text-name "a123\n\n" 'utf-8-dos)
    (should (equal '((1 . 4)) (traceforge-text-row-ranges (car (tf-text-success "[0-9]+" :regexp t)))))
    (should (equal '(((4 . 4)) ((0 . 0)))
                   (mapcar #'traceforge-text-row-ranges (tf-text-success tf-text-end :regexp t))))))

(ert-deftest tf-text-regexp-eof ()
  "末行沒有換行也能查到行尾，位置以字元計，並套用命中上限。"
  (tf-text-fixture
    (tf-text-write tf-text-name "中文😀")
    (should (equal '((3 . 3)) (traceforge-text-row-ranges
                              (car (tf-text-success tf-text-end :regexp t)))))
    (tf-text-write tf-text-name "a\nfoo")
    (let ((result (tf-text-run (tf-text-input tf-text-end :regexp t :limit 1))))
      (should-not (plist-get result :problem))
      (should (plist-get result :truncated))
      (should (= 1 (plist-get result :count)))
      (should (equal '((1 . 1)) (traceforge-text-row-ranges (car (plist-get result :rows))))))))

(ert-deftest tf-text-regexp-boundaries ()
  "只保留中文字元邊界的零寬命中，再決定是否截斷。"
  (tf-text-fixture
    (tf-text-write tf-text-name "中文\n")
    (dolist (limit '(3 2))
      (let* ((result (tf-text-run (tf-text-input "z*" :regexp t :limit limit)))
             (row (car (plist-get result :rows))))
        (should-not (plist-get result :problem))
        (should (zerop (plist-get result :skipped)))
        (should (= limit (plist-get result :count)))
        (should (eq (= limit 2) (plist-get result :truncated)))
        (should (equal (traceforge-text-row-ranges row)
                       (if (= limit 3) '((0 . 0) (1 . 1) (2 . 2)) '((0 . 0) (1 . 1)))))))))

(ert-deftest tf-text-regexp-failed ()
  "正規式錯誤由 rg 診斷，不能混入 Emacs 行程通知。"
  (tf-text-fixture
    (tf-text-write tf-text-name tf-text-pattern)
    (let ((result (tf-text-run (tf-text-input tf-text-pattern :regexp t))))
      (should (eq (plist-get result :problem) 'failed))
      (should (string-match-p "regex" (plist-get result :message)))
      (should-not (string-match-p "Process .*finished" (plist-get result :message))))))

(ert-deftest tf-text-scope ()
  "搜尋隱藏檔，遵守無版本庫的忽略規則，亦能只搜尋本層。"
  (tf-text-fixture
    (tf-text-write tf-text-ignore tf-text-ignored)
    (dolist (file '("a.md" "ignore.md" ".hidden.md" "nested/c.md"))
      (tf-text-write file tf-text-query))
    (should (equal (tf-text-files (tf-text-success tf-text-query))
                   '(".hidden.md" "a.md" "nested/c.md")))
    (should (equal (tf-text-files (tf-text-success tf-text-query :top-only t))
                   '(".hidden.md" "a.md")))
    (tf-text-write ".git/config" tf-text-query)
    (tf-text-write "nested/.git/hidden" tf-text-query)
    (should (equal (tf-text-files (tf-text-success tf-text-query))
                   '(".hidden.md" "a.md" "nested/c.md")))))

(ert-deftest tf-text-inventory-ignored ()
  "預設遵守三種忽略規則。明確要求時納入隱藏檔和遭忽略的檔案，仍排除各層 .git。"
  (tf-text-fixture
    (tf-text-write tf-text-ignore "out/\n")
    (tf-text-write ".ignore" "skip/\n")
    (tf-text-write ".rgignore" "tmp/\n")
    (dolist (name '("out/A.java" "skip/B.java" "tmp/C.java" ".hidden/D.java"
                    ".git/E.java" "sub/.git/F.java"))
      (tf-text-write name tf-text-query))
    (should (equal (tf-text-files (tf-text-success tf-text-query)) '(".hidden/D.java")))
    (should (equal (tf-text-files (tf-text-success tf-text-query :no-ignore t))
                   '(".hidden/D.java" "out/A.java" "skip/B.java" "tmp/C.java")))))

(ert-deftest tf-text-inventory-first-line ()
  "每檔各取第一個命中行，保留同行的所有範圍。"
  (tf-text-fixture
    (dolist (name '("A.java" "B.java"))
      (tf-text-write name "bar\nfoo foo\nfoo\n"))
    (should (= 4 (length (tf-text-success tf-text-query))))
    (let ((rows (tf-text-success tf-text-query :first-line t)))
      (should (equal (tf-text-files rows) '("A.java" "B.java")))
      (dolist (row rows)
        (should (= 2 (traceforge-text-row-line row)))
        (should (equal (traceforge-text-row-ranges row) '((0 . 3) (4 . 7))))))))

(ert-deftest tf-text-inventory-limits ()
  "在遭忽略的檔案內按完整單字與遮罩查詢，首個命中行仍可截斷。"
  (tf-text-fixture
    (tf-text-write tf-text-ignore "out/\n")
    (tf-text-write "out/A.JAVA" "Foo foo2\nfoo foo\nfoo\n")
    (tf-text-write "out/A.txt" tf-text-query)
    (let* ((request (tf-text-input tf-text-query :word t :case-sensitive t :mask "*.java"
                                   :no-ignore t :first-line t :limit 2))
           (rows (plist-get (tf-text-run request) :rows)))
      (should (equal (tf-text-files rows) '("out/A.JAVA")))
      (should (= 2 (traceforge-text-row-line (car rows))))
      (setf (traceforge-text-request-limit request) 1)
      (let ((result (tf-text-run request)))
        (should-not (plist-get result :problem))
        (should (plist-get result :truncated))
        (should (= 1 (plist-get result :count)))
        (should (equal (traceforge-text-row-ranges (car (plist-get result :rows))) '((0 . 3))))))))

(ert-deftest tf-text-inventory-invalid-ignore ()
  "不接受以數字停用忽略規則。"
  (tf-text-fixture
    (should-error (tf-text-start (tf-text-input tf-text-query :no-ignore 1) #'ignore)
                  :type 'user-error)))

(ert-deftest tf-text-inventory-invalid-line ()
  "不接受以字串選取首個命中行。"
  (tf-text-fixture
    (should-error (tf-text-start (tf-text-input tf-text-query :first-line "yes") #'ignore)
                  :type 'user-error)))

(ert-deftest tf-text-masks ()
  "Windows 檔名遮罩不分大小寫，包含條件不覆蓋忽略檔，可獨立排除。"
  (tf-text-fixture
    (tf-text-write tf-text-ignore tf-text-ignored)
    (dolist (file '("a.md" "ignore.md" "dir/B.JAVA" "C.generated.java" "test 1.GO"))
      (tf-text-write file tf-text-query))
    (should (equal (tf-text-files (tf-text-success tf-text-query :mask tf-text-mask)) '("a.md")))
    (should (equal (tf-text-files (tf-text-success tf-text-query :mask "*.Md, *.java, !*.GENERATED.java"))
                   '("a.md" "dir/B.JAVA")))
    (should (equal (tf-text-files (tf-text-success tf-text-query :mask "!*.JAVA"))
                   '("a.md" "test 1.GO")))
    (should (equal (tf-text-files (tf-text-success tf-text-query :mask "test ?.go")) '("test 1.GO")))
    (let ((name "a!.txt"))
      (tf-text-write name tf-text-query)
      (should (equal (tf-text-files (tf-text-success tf-text-query :mask name)) (list name))))))

(ert-deftest tf-text-mask-directory ()
  "排除樣式僅比對檔名，保留同名目錄下的其他檔案，且排除優先。"
  (tf-text-fixture
    (let ((name "tests/a.el"))
      (tf-text-write name tf-text-query)
      (tf-text-write "test-b.el" tf-text-query)
      (dolist (mask '("*.el,!test*" "!TEST*,*.el" "!test*"))
        (should (equal (list name) (tf-text-files (tf-text-success tf-text-query :mask mask))))))))

(defconst tf-text-one "?.md" "檔名主體只有一個碼位的 Markdown 檔。")
(defconst tf-text-long-name "abc.md" "多碼位檔名。")
(defconst tf-text-han-name "中.md" "單碼位中文檔名。")

(ert-deftest tf-text-mask-character ()
  "一個問號對應一個碼位，包含取聯集，排除優先，不分大小寫。"
  (tf-text-fixture
    (let* ((single (list "a.md" tf-text-han-name "😀.md"))
           (all (sort (cons tf-text-long-name (copy-sequence single)) #'string<))
           (case-fold-search nil))
      (dolist (name all) (tf-text-write name tf-text-query))
      (should (equal single (tf-text-files (tf-text-success tf-text-query :mask tf-text-one))))
      (dolist (mask '("???.md" "!?.md" "*.md,!?.MD"))
        (should (equal (list tf-text-long-name)
                       (tf-text-files (tf-text-success tf-text-query :mask mask :limit 1)))))
      (should (equal all (tf-text-files (tf-text-success tf-text-query :mask "?.md,abc.md")))))))

(ert-deftest tf-text-mask-before-limit ()
  "遮罩外的多筆命中不能佔用上限或令結果截斷。"
  (tf-text-fixture
    (tf-text-write tf-text-long-name "foofoofoo")
    (tf-text-write tf-text-han-name tf-text-query)
    (should (equal (list tf-text-han-name)
                   (tf-text-files (tf-text-success tf-text-query :mask tf-text-one :limit 1))))))

(ert-deftest tf-text-mask-legacy ()
  "只計入符合檔名條件的非 UTF-8 命中行。"
  (tf-text-fixture
    (let ((legacy "中文foo"))
      (tf-text-write tf-text-long-name legacy 'cp950)
      (should-not (tf-text-success tf-text-query :mask tf-text-one))
      (tf-text-write tf-text-han-name legacy 'cp950)
      (let ((result (tf-text-run (tf-text-input tf-text-query :mask tf-text-one))))
        (should-not (plist-get result :problem))
        (should (= 0 (plist-get result :count)))
        (should (= 1 (plist-get result :skipped)))))))

(ert-deftest tf-text-legacy ()
  "非 UTF-8 命中行略過，保留同一檔案內可表示的行。"
  (tf-text-fixture
    (tf-text-write tf-text-name "中文foo\nfoo\n" 'cp950)
    (let ((result (tf-text-run (tf-text-input tf-text-query))))
      (should-not (plist-get result :problem))
      (should (= 1 (plist-get result :skipped) (plist-get result :count)))
      (should (equal '(2) (mapcar #'traceforge-text-row-line (plist-get result :rows)))))))

(ert-deftest tf-text-limits ()
  "只有超出上限才標記截斷。界線落在行中時保留該行的部分範圍。"
  (tf-text-fixture
    (tf-text-write tf-text-name "foo\nfoofoofoo\n")
    (dolist (limit '(5 4 3))
      (let* ((result (tf-text-run (tf-text-input tf-text-query :limit limit)))
             (rows (plist-get result :rows)))
        (should-not (plist-get result :problem))
        (should (eq (plist-get result :truncated) (= limit 3)))
        (should (= (min 4 limit) (plist-get result :count)))
        (should (equal (mapcar #'traceforge-text-row-ranges rows)
                       (list '((0 . 3)) (if (= limit 3) '((0 . 3) (3 . 6))
                                         '((0 . 3) (3 . 6) (6 . 9))))))))))

(defun tf-text-utf8-size (text)
  "計算 TEXT 編成沒有 BOM 的 UTF-8 後佔用的位元組數。"
  (length (encode-coding-string text 'utf-8-unix)))

(defun tf-text-cut (result count)
  "確認 RESULT 回報正常截斷，保留 COUNT 個命中且未略過任何列。"
  (should (eq t (plist-get result :truncated)))
  (should-not (plist-get result :problem))
  (should (= 0 (plist-get result :skipped)))
  (should (= count (plist-get result :count)))
  (plist-get result :rows))

(ert-deftest tf-text-bytes-invalid ()
  "有指定容量時只接受正整數，檢查在啟動行程之前完成。"
  (tf-text-fixture
    (cl-letf (((symbol-function 'make-process) (lambda (&rest _) (ert-fail "不該啟動"))))
      (dolist (limit '(0 -1 0.5 "3" t))
        (should-error (traceforge-text-search-start
                       (tf-text-input tf-text-query :byte-limit limit) #'ignore) :type 'user-error)))))

(ert-deftest tf-text-bytes-unicode ()
  "同列多筆共用一份完整路徑與行文，計 UTF-8 位元組，不計 CRLF。"
  (tf-text-fixture
    (let* ((text (concat "甲😀" tf-text-query tf-text-query))
           (file (tf-text-write "測試😀.txt" (concat text "\r\n")))
           (size (+ (tf-text-utf8-size file) 3 4 6)))
      (dolist (limit (list size nil))
        (let ((rows (tf-text-success tf-text-query :byte-limit limit)))
          (should (equal (mapcar #'traceforge-text-row-file rows) (list file)))
          (should (equal (traceforge-text-row-ranges (car rows)) '((2 . 5) (5 . 8))))))
      (should-not (tf-text-cut (tf-text-run (tf-text-input tf-text-query :byte-limit (1- size))) 0)))))

(ert-deftest tf-text-bytes-lines ()
  "同檔每列都計路徑，第二列放不下即停止，不補上較短的末列。"
  (tf-text-fixture
    (let* ((line (concat tf-text-query "\n"))
           (file (tf-text-write tf-text-name (concat line tf-text-query line tf-text-query)))
           (one (+ (tf-text-utf8-size file) 3)))
      (dolist (limit (list one (* 2 one)))
        (let* ((result (tf-text-run (tf-text-input tf-text-query :byte-limit limit)))
               (rows (tf-text-cut result 1)))
          (should (equal (mapcar #'traceforge-text-row-line rows) '(1)))))
      (should (= 3 (length (tf-text-success tf-text-query :byte-limit (+ (* 3 one) 3))))))))

(ert-deftest tf-text-bytes-count ()
  "命中筆數上限能保留同列部分範圍，但容量也不足時整列拒絕。"
  (tf-text-fixture
    (let* ((file (tf-text-write tf-text-name (concat tf-text-query "\n" tf-text-query tf-text-query)))
           (total (+ (* 2 (tf-text-utf8-size file)) 9)))
      (dolist (limit (list total (1- total)))
        (let* ((result (tf-text-run (tf-text-input tf-text-query :limit 2 :byte-limit limit)))
               (rows (tf-text-cut result (if (= total limit) 2 1))))
          (should (equal (mapcar #'traceforge-text-row-ranges rows)
                         (if (= total limit) '(((0 . 3)) ((0 . 3))) '(((0 . 3)))))))))))

(ert-deftest tf-text-bytes-excluded ()
  "略過非文字列與排除的檔名不消耗容量，剛好用滿仍會檢查後續命中。"
  (tf-text-fixture
    (let* ((file (tf-text-write tf-text-name (concat "中文" tf-text-query "\n" tf-text-query "\n") 'cp950))
           (limit (+ (tf-text-utf8-size file) 3)))
      (tf-text-write tf-text-long-name (concat (make-string 120 ?a) tf-text-query))
      (dolist (size (list limit (1- limit)))
        (let ((result (tf-text-run (tf-text-input tf-text-query :mask "*.txt" :byte-limit size))))
          (should-not (plist-get result :problem))
          (should (= (plist-get result :skipped) 1))
          (should (= (plist-get result :count) (if (= size limit) 1 0)))
          (should (eq (plist-get result :truncated) (< size limit)))
          (should (equal (mapcar #'traceforge-text-row-line (plist-get result :rows))
                         (when (= size limit) '(2)))))))))

(ert-deftest tf-text-bytes-empty-range ()
  "未換行末列的零寬命中仍須保留完整原文與路徑。"
  (tf-text-fixture
    (let* ((file (tf-text-write tf-text-name tf-text-query))
           (limit (+ (tf-text-utf8-size file) 3))
           (rows (tf-text-success tf-text-end :regexp t :byte-limit limit)))
      (should (equal (mapcar #'traceforge-text-row-ranges rows) '(((3 . 3)))))
      (should-not (tf-text-cut (tf-text-run (tf-text-input tf-text-end :regexp t :byte-limit (1- limit))) 0)))))

(ert-deftest tf-text-concurrent ()
  "並行搜尋的結果互相獨立。完成後重複取消不再通知。"
  (tf-text-fixture
    (tf-text-write tf-text-name "foo\nbar\n")
    (let (a b)
      (tf-text-start (tf-text-input tf-text-query) (lambda (result) (push result a)))
      (tf-text-start (tf-text-input tf-text-other) (lambda (result) (push result b)))
      (tf-text-wait (lambda () (and a b)))
      (mapc #'traceforge-text-search-cancel tf-text-jobs)
      (sleep-for 0.05)
      (should (= 1 (length a) (length b)))
      (should (equal tf-text-query (traceforge-text-row-text (car (plist-get (car a) :rows)))))
      (should (equal tf-text-other (traceforge-text-row-text (car (plist-get (car b) :rows))))))))

(ert-deftest tf-text-directory-real ()
  "搜尋工作目錄含表情符號時，結果中仍為原始路徑。"
  (tf-text-fixture
    (let* ((root (expand-file-name "文件 😀" tf-text-root))
           (path (tf-text-write "文件 😀/file.txt" tf-text-query)))
      (when (= w32-ansi-code-page tf-text-page)
        (let ((short (w32-short-file-name root)))
          (skip-unless (and short (equal short (decode-coding-string
                                                 (encode-coding-string short 'cp950) 'cp950))))))
      (should (equal path (traceforge-text-row-file
                           (car (tf-text-success tf-text-query :directory root))))))))

(defconst tf-text-json
  "{\"type\":\"match\",\"data\":{\"path\":{\"text\":\"./a.txt\"},\"line_number\":3,\"lines\":{\"text\":\"😀foo\\n\"},\"submatches\":[{\"match\":{\"text\":\"foo\"},\"start\":4,\"end\":7}]}}\n"
  "結果行含一個四位元組的前置字元。")

(defun tf-text-output (content)
  "產生將 CONTENT 的位元組原樣輸出至標準輸出的測試程式。"
  (list 'progn
        (list 'princ (list 'base64-decode-string (base64-encode-string content t)))
        '(flush-standard-output)))

(defvar tf-text-chunks nil "非空時統計標準輸出送入正式過濾函式的次數。")

(defun tf-text-child (original options body)
  "保留 OPTIONS 的行程收取流程，僅以執行 BODY 的 Emacs 取代子行程命令。"
  (let ((command (list (expand-file-name invocation-name invocation-directory)
                       "-Q" "--batch" "--eval"
                       (prin1-to-string (append '(progn (set-binary-mode 'stdout t)) body)))))
    (let* ((proc (apply original (plist-put options :command command)))
           (filter (process-filter proc)))
      (when tf-text-chunks
        (set-process-filter proc (lambda (process text)
                                   (cl-incf tf-text-chunks)
                                   (funcall filter process text))))
      proc)))

(defun tf-text-controlled (&rest body)
  "在隔離子行程執行 BODY，取得實際回呼的內容。"
  (let ((original (symbol-function 'make-process)))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest options) (tf-text-child original options body))))
      (tf-text-run (tf-text-input tf-text-query)))))

(defun tf-text-json-line ()
  "以 UTF-8 位元組回傳測試用單行事件。"
  (encode-coding-string tf-text-json 'utf-8-unix))

(ert-deftest tf-text-split ()
  "四位元組字元被切成兩批輸出時仍能取得完整文字與正確位移。"
  (tf-text-fixture
    (let* ((tf-text-chunks 0)
           (raw (tf-text-json-line))
           (offset (+ 2 (string-search (encode-coding-string "😀" 'utf-8-unix) raw)))
           (result (tf-text-controlled (tf-text-output (substring raw 0 offset)) '(sleep-for 0.1)
                                       (tf-text-output (substring raw offset))))
           (row (car (plist-get result :rows))))
      (should-not (plist-get result :problem))
      (should (>= tf-text-chunks 2))
      (should (equal "😀foo" (traceforge-text-row-text row)))
      (should (equal '((1 . 4)) (traceforge-text-row-ranges row))))))

(ert-deftest tf-text-oversize ()
  "超過一 MiB 的輸出行分段抵達，只略過一行且保留緊接的下一行。"
  (tf-text-fixture
    (let ((result (tf-text-controlled
                   '(dotimes (_ 18) (princ (make-string 65536 ?x)))
                   '(princ "\n") (tf-text-output (tf-text-json-line)))))
      (should-not (plist-get result :problem))
      (should (= 1 (plist-get result :skipped) (plist-get result :count)))
      (should (= 3 (traceforge-text-row-line (car (plist-get result :rows))))))))

(defun tf-text-begin (name)
  "產生由子行程送出 NAME 檔案開始事件的程式。"
  (let ((event (json-serialize (list :type "begin" :data (list :path (list :text name))))))
    (tf-text-output (encode-coding-string (concat event "\n") 'utf-8-unix))))

(ert-deftest tf-text-mask-oversize ()
  "超長事件無法取得檔名時，依該檔案的開始事件決定是否列入略過數。"
  (tf-text-fixture
    (let* ((original (symbol-function 'make-process))
           (bytes (encode-coding-string (string-replace tf-text-name tf-text-han-name tf-text-json) 'utf-8-unix))
           (long '(princ (concat (make-string 1048577 ?x) "\n"))))
      (dolist (skip '(0 1))
        (let ((body (list (tf-text-begin tf-text-long-name) (and (= skip 0) long)
                          (tf-text-begin tf-text-han-name) (and (= skip 1) long) (tf-text-output bytes))))
          (cl-letf (((symbol-function 'make-process)
                     (lambda (&rest options) (tf-text-child original options body))))
            (let ((result (tf-text-run (tf-text-input tf-text-query :mask tf-text-one))))
              (should-not (plist-get result :problem))
              (should (= 1 (plist-get result :count)))
              (should (= skip (plist-get result :skipped))))))))))

(ert-deftest tf-text-corrupt ()
  "完整但格式錯誤或沒有結束的事件不可誤判成功。"
  (tf-text-fixture
    (dolist (text '("bad\n" "{" "{}\n" "{\"type\":\"match\",\"data\":{}}\n"))
      (let ((result (tf-text-controlled (tf-text-output (tf-text-json-line))
                                        (tf-text-output text))))
        (should (eq 'invalid-output (plist-get result :problem)))
        (should (stringp (plist-get result :message)))
        (should (= 1 (plist-get result :count)))))))

(ert-deftest tf-text-write-failure ()
  "只送出部分查詢就失敗時，關閉行程，捨棄不完整條件的所有命中。"
  (tf-text-fixture
    (tf-text-write tf-text-name "fo\nfoo\n")
    (let ((send (symbol-function 'process-send-string)) child)
      (cl-letf (((symbol-function 'process-send-string)
                 (lambda (process query)
                   (setq child process)
                   (funcall send process (substring query 0 2))
                   (error "模擬寫入中斷"))))
        (let ((result (tf-text-run (tf-text-input tf-text-query :limit 1))))
          (should (processp child))
          (should-not (process-live-p child))
          (should (eq 'failed (plist-get result :problem)))
          (should-not (plist-get result :rows))
          (should (= 0 (plist-get result :count) (plist-get result :skipped)))
          (should-not (plist-get result :truncated)))))))

(ert-deftest tf-text-partial ()
  "結束碼 2 優先於損毀的事件，保留有效結果和標準錯誤前 16 KiB。"
  (tf-text-fixture
    (let* ((result (tf-text-controlled
                    (tf-text-output (tf-text-json-line))
                    '(princ "bad\n")
                    '(princ (make-string 18000 ?E) #'external-debugging-output)
                    '(kill-emacs 2))))
      (should (eq 'failed (plist-get result :problem)))
      (should (equal (make-string 16384 ?E) (plist-get result :message)))
      (should (= 1 (plist-get result :count)))
      (should (= 3 (traceforge-text-row-line (car (plist-get result :rows))))))))

(ert-deftest tf-text-stop-early ()
  "超出上限時立即停止仍未結束的搜尋，後方的半筆事件不算錯誤。"
  (tf-text-fixture
    (let ((original (symbol-function 'make-process)) child)
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (let* ((row (tf-text-json-line))
                          (out (tf-text-output (concat row row "{"))))
                     (setq child (tf-text-child original args (list out '(sleep-for 20))))))))
        (let ((result (tf-text-run (tf-text-input tf-text-query :limit 1))))
          (should (plist-get result :truncated))
          (should-not (plist-get result :problem))
          (should-not (process-live-p child))
          (should (= 1 (plist-get result :count))))))))

(ert-deftest tf-text-cancel ()
  "取消不干擾並行查詢，過期通知與重複取消無效。"
  (tf-text-fixture
    (tf-text-write tf-text-name tf-text-other)
    (let ((original (symbol-function 'make-process)) child filter sentinel late job)
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (setq filter (plist-get args :filter) sentinel (plist-get args :sentinel)
                         child (tf-text-child original args '((sleep-for 20)))))))
        (setq job (tf-text-start (tf-text-input tf-text-query) (lambda (r) (push r late)))))
      (let (done)
        (tf-text-start (tf-text-input tf-text-other) (lambda (r) (push r done)))
        (traceforge-text-search-cancel job)
        (traceforge-text-search-cancel job)
        (should-not (process-live-p child))
        (funcall filter child (tf-text-json-line))
        (funcall sentinel child "finished\n")
        (tf-text-wait (lambda () done))
        (should-not late)
        (should (= 1 (length done) (plist-get (car done) :count)))))))
