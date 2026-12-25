;;; code-mereology-leaf: lisp/sd-leaf-java-coverage.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-java-coverage)
(require 'traceforge-workspace-edit)
(require 'eglot)

(defvar tf-jc-root nil "本次工作台的暫存目錄。")
(defvar tf-jc-source nil "原始分頁。")
(defvar tf-jc-scope nil "交付編輯的操作。")
(defvar tf-jc-trust nil "連續信任識別。")
(defvar tf-jc-server nil "原始服務。")
(defvar-local tf-jc-managed nil "此分頁已接管的服務。")
(defvar tf-jc-status nil "背景要求回傳的狀態。")
(defvar tf-jc-checks nil "每批路徑要求，最新的在前。")
(defvar tf-jc-canceled nil "已取消的路徑要求。")
(defvar tf-jc-sent nil "已送出的查詢，最新的在前。")
(defvar tf-jc-notes nil "向服務發出的撤銷通知。")
(defvar tf-jc-results nil "已交付的結果。")
(defvar tf-jc-files nil "本次建立的文件。")
(defvar tf-jc-search nil "待回覆的搜尋。")
(defvar tf-jc-aborted nil "取消的搜尋。")
(defconst tf-jc-name "Greet" "舊名稱。")
(defconst tf-jc-main "src/demo/Main.java" "原始文件。")
(defconst tf-jc-more "test/demo/More.java" "候選文件。")
(defconst tf-jc-extra "extra/demo/Extra.java" "另一份候選文件。")
(defconst tf-jc-key :org.eclipse.jdt.ls.core.sourcePaths "查詢的 Java 設定。")
(defconst tf-jc-error "服務拒絕查詢" "可辨識的測試錯誤。")

(defun tf-jc-path (name)
  "工作台內 NAME 的完整路徑。"
  (expand-file-name name tf-jc-root))

(defun tf-jc-write (name &optional text)
  "寫入 NAME，TEXT 預設為舊名稱。"
  (let ((file (tf-jc-path name)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert (or text tf-jc-name)))
    (push file tf-jc-files)
    file))

(defun tf-jc-manage (buffer)
  "模擬服務接管 BUFFER，開始追蹤版本。"
  (with-current-buffer buffer
    (unless tf-jc-managed
      (setq-local tf-jc-managed tf-jc-server eglot--docver 0
                  eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos
                  eglot-current-linepos-function #'eglot-utf-16-linepos)))
  buffer)

(defun tf-jc-rpc (_server method _params &rest options)
  "用 METHOD 與 OPTIONS 建立可由測試回覆的要求。"
  (push (cons method options) tf-jc-sent)
  (list (length tf-jc-sent)))

(defun tf-jc-paths (files callback)
  "記錄以來源分頁提出的 FILES 檢查和 CALLBACK。"
  (should (eq (current-buffer) tf-jc-source))
  (car (push (cons files callback) tf-jc-checks)))

(defun tf-jc-startup ()
  "在原生工作台開啟一份 Java 文件。"
  (setq tf-jc-source (tf-jc-manage (find-file-noselect (tf-jc-write tf-jc-main))))
  (traceforge-workbench-start tf-jc-root tf-jc-source)
  (setq tf-jc-scope (traceforge-edit-targets-begin)))

(defun tf-jc-clean ()
  "收回本次操作、分頁與暫存目錄。"
  (ignore-errors (traceforge-java-coverage-cancel tf-jc-scope))
  (traceforge-workspace-edit-cancel tf-jc-scope)
  (traceforge-lsp-query-cancel)
  (traceforge-edit-targets-release tf-jc-scope)
  (dolist (file tf-jc-files)
    (when-let* ((tab (get-file-buffer file))) (with-current-buffer tab (set-buffer-modified-p nil))))
  (traceforge-workbench-stop)
  (dolist (file tf-jc-files)
    (when-let* ((tab (get-file-buffer file))) (kill-buffer tab)))
  (delete-directory tf-jc-root t))

(defmacro tf-jc-test (&rest body)
  "以真實工作台、查詢、目標準備和整批編輯執行 BODY，控制路徑與服務回覆。"
  (declare (indent 0))
  `(let ((tf-jc-root (file-name-as-directory (make-temp-file "tf-涵蓋 " t)))
         (tf-jc-trust (list t)) (tf-jc-server (list t)) (tf-jc-status 'ready)
         tf-jc-source tf-jc-scope tf-jc-sent tf-jc-results tf-jc-checks tf-jc-canceled tf-jc-notes
         tf-jc-files tf-jc-search tf-jc-aborted)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-jc-trust))
               ((symbol-function 'traceforge-lsp-server) (lambda () (or tf-jc-managed "尚未接管")))
               ((symbol-function 'traceforge-lsp-request-background) #'tf-jc-manage)
               ((symbol-function 'traceforge-lsp-background-state) (lambda (_) tf-jc-status))
               ((symbol-function 'traceforge-edit-paths-check) #'tf-jc-paths)
               ((symbol-function 'traceforge-edit-paths-cancel)
                (lambda (request) (push request tf-jc-canceled)))
               ((symbol-function 'traceforge-java-lsp-import-status) #'ignore)
               ((symbol-function 'eglot-server-capable)
                (lambda (_) '(:commands ["java.project.getSettings"])))
               ((symbol-function 'eglot--managed-buffers) (lambda (_) (traceforge-workbench-tabs)))
               ((symbol-function 'eglot--signal-textDocument/didChange) #'ignore)
               ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
               ((symbol-function 'jsonrpc-notify)
                (lambda (_server method params) (push (cons method params) tf-jc-notes)))
               ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
               ((symbol-function 'jsonrpc-async-request) #'tf-jc-rpc))
       (unwind-protect
           (progn (tf-jc-startup) ,@body)
         (tf-jc-clean)))))

(defun tf-jc-reply (raw &optional request)
  "交付 RAW 給 REQUEST 或最末一次要求。"
  (with-temp-buffer
    (funcall (plist-get (cdr (or request (car tf-jc-sent))) :success-fn) raw)))

(defun tf-jc-pass (&optional job)
  "從無關緩衝區交付 JOB 或最新路徑檢查的成功結果。"
  (let ((request (or job (car tf-jc-checks))))
    (with-temp-buffer (funcall (cdr request) (car request) nil))))

(defun tf-jc-answer (reason)
  "確認在原分頁接收 REASON。"
  (push (cons (current-buffer) reason) tf-jc-results))

(defun tf-jc-start (&optional name)
  "要求核對 NAME 的來源目錄。"
  (traceforge-java-coverage-start tf-jc-scope (or name tf-jc-name) #'tf-jc-answer))

(defun tf-jc-roots (&rest names)
  "模擬語言服務以反斜線回報 NAMES。"
  (should (eq (caar tf-jc-sent) :workspace/executeCommand))
  (tf-jc-reply (list tf-jc-key
                     (vconcat (mapcar (lambda (name) (subst-char-in-string ?/ ?\\ (tf-jc-path name)))
                                      names)))))

(defun tf-jc-wait (condition)
  "處理計時和行程事件，直到 CONDITION 成立。"
  (let ((until (+ (float-time) 5)))
    (while (and (not (funcall condition)) (< (float-time) until))
      (accept-process-output nil 0.01))
    (should (funcall condition))))

(defun tf-jc-ready ()
  "已完成或下一批路徑待檢查。"
  (or tf-jc-results tf-jc-checks))

(defun tf-jc-ok ()
  "只交付一次，仍可移交操作。"
  (tf-jc-wait (lambda () tf-jc-results))
  (should (equal tf-jc-results (list (cons tf-jc-source nil))))
  (should (traceforge-edit-targets-verify tf-jc-scope))
  (should-not (traceforge-java-coverage-cancel tf-jc-scope)))

(defun tf-jc-failed (&optional part)
  "失敗只交付一次，原因須含 PART 且操作已結束。"
  (tf-jc-wait (lambda () tf-jc-results))
  (should (length= tf-jc-results 1))
  (should (eq (caar tf-jc-results) tf-jc-source))
  (let ((reason (cdar tf-jc-results)))
    (should (stringp reason))
    (should-not (string-empty-p reason))
    (when part (should (string-search part reason))))
  (should-error (traceforge-edit-targets-verify tf-jc-scope) :type 'user-error))

(defun tf-jc-next (name)
  "確認只準備 NAME 並等候下一輪查詢。"
  (let ((prior tf-jc-sent))
    (tf-jc-wait #'tf-jc-ready)
    (should-not tf-jc-results)
    (should (equal (caar tf-jc-checks) (list (tf-jc-path name))))
    (tf-jc-pass)
    (tf-jc-wait (lambda () (not (eq prior tf-jc-sent))))))

(ert-deftest tf-jc-entire-workspace ()
  "工作台根目錄已列入，直接交還操作。"
  (tf-jc-test
    (cl-letf (((symbol-function 'traceforge-text-search-start)
               (lambda (&rest _) (ert-fail "不該搜尋"))))
      (tf-jc-start)
      (tf-jc-roots ".")
      (tf-jc-ok)
      (should-not tf-jc-checks))))

(ert-deftest tf-jc-covered ()
  "候選文件已在來源目錄內，目錄比對忽略大小寫。"
  (tf-jc-test
    (tf-jc-write "src/sub/Other.java")
    (tf-jc-write "out/Test.java" "greet Greet2")
    (tf-jc-write "out/Test.txt")
    (tf-jc-write ".git/File.java")
    (tf-jc-start)
    (tf-jc-roots "SRC")
    (tf-jc-ok)
    (should-not tf-jc-checks)))

(ert-deftest tf-jc-many-packages ()
  "同一目錄下的 40 個套件只需補入第一份。"
  (tf-jc-test
    (dotimes (i 40) (tf-jc-write (format "test/pkg%d/A.java" i)))
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-next "test/pkg0/A.java")
    (tf-jc-roots "src" "test")
    (tf-jc-ok)
    (should (length= tf-jc-checks 1))
    (should (length= (traceforge-workbench-tabs) 2))))

(ert-deftest tf-jc-two-roots ()
  "按路徑順序一次補入一份，保留前次已加入的分頁。"
  (tf-jc-test
    (tf-jc-write tf-jc-more)
    (tf-jc-write tf-jc-extra)
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-next tf-jc-extra)
    (tf-jc-roots "src" "extra")
    (tf-jc-next tf-jc-more)
    (tf-jc-roots "test" "extra" "src")
    (tf-jc-ok)
    (should (length= tf-jc-checks 2))
    (should (length= (traceforge-workbench-tabs) 3))))

(ert-deftest tf-jc-boundary ()
  "上層目錄與同前綴目錄都不能當作涵蓋證明。"
  (tf-jc-test
    (tf-jc-write tf-jc-more)
    (tf-jc-start)
    (tf-jc-roots "src" ".." "tes")
    (tf-jc-next tf-jc-more)
    (tf-jc-roots "src" "test")
    (tf-jc-ok)))

(ert-deftest tf-jc-dollar ()
  "真實 rg 能在遭忽略的隱藏目錄找到含錢號的名稱。"
  (tf-jc-test
    (tf-jc-write ".gitignore" ".out/\n")
    (tf-jc-write ".out/File.JAVA" "class A { int $name$ = 0; }")
    (tf-jc-start "$name$")
    (tf-jc-roots "src")
    (tf-jc-next ".out/File.JAVA")
    (tf-jc-roots "src" ".out")
    (tf-jc-ok)))

(ert-deftest tf-jc-draft ()
  "磁碟未命中，僅草稿的縮窄區域外含有較長名稱。"
  (tf-jc-test
    (let ((file (tf-jc-write tf-jc-more "before")))
      (traceforge-workbench-open file)
      (insert "GreetMore ")
      (save-restriction
        (narrow-to-region (point) (point-max))
        (traceforge-workbench-open (tf-jc-path tf-jc-main))
        (tf-jc-start)
        (tf-jc-roots "src")
        (tf-jc-next tf-jc-more)
        (tf-jc-roots "src" "test")
        (tf-jc-ok))
      (with-current-buffer (get-file-buffer file)
        (should (buffer-modified-p))
        (should (equal (buffer-string) "GreetMore before"))))))

(ert-deftest tf-jc-delay ()
  "目錄未出現前只重查，不重複準備。"
  (tf-jc-test
    (tf-jc-write tf-jc-more)
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-next tf-jc-more)
    (let ((time (float-time)))
      (tf-jc-roots "src")
      (tf-jc-wait (lambda () (length= tf-jc-sent 3)))
      (should (>= (- (float-time) time) 0.24)))
    (tf-jc-roots "src" "test")
    (tf-jc-ok)
    (should (length= tf-jc-checks 1))))

(ert-deftest tf-jc-transition ()
  "完成函式能將同一操作立即交給服務編輯。"
  (tf-jc-test
    (traceforge-java-coverage-start
     tf-jc-scope tf-jc-name
     (lambda (why)
       (should-not why)
       (traceforge-workspace-edit-start
        tf-jc-scope
        (lambda (receive) (traceforge-lsp-query-rename "Hello" #'traceforge-lsp-server receive))
        (lambda (counts reason) (push (cons counts reason) tf-jc-results)))))
    (tf-jc-roots "src")
    (tf-jc-wait (lambda () (eq (caar tf-jc-sent) :textDocument/rename)))
    (tf-jc-reply '(:documentChanges []))
    (should (equal tf-jc-results '(((0 . 0)))))
    (should-error (traceforge-edit-targets-verify tf-jc-scope) :type 'user-error)))

(ert-deftest tf-jc-input ()
  "無效的名稱與接收者均在接手前拒絕。"
  (tf-jc-test
    (dolist (name '(nil 1 "" "a\nb" "a\rb" "a\0b"))
      (should-error (traceforge-java-coverage-start tf-jc-scope name #'ignore) :type 'user-error))
    (should-error (traceforge-java-coverage-start tf-jc-scope tf-jc-name nil) :type 'user-error)
    (should (traceforge-edit-targets-verify tf-jc-scope))
    (should-not tf-jc-sent)))

(ert-deftest tf-jc-build ()
  "拒絕已匯入的 Maven 與 Gradle 分頁，原操作仍有效。"
  (tf-jc-test
    (dolist (status '("Maven" "Gradle"))
      (cl-letf (((symbol-function 'traceforge-java-lsp-import-status) (lambda () status)))
        (should-error (tf-jc-start) :type 'user-error)
        (should (traceforge-edit-targets-verify tf-jc-scope))))
    (should-not tf-jc-sent)))

(ert-deftest tf-jc-non-java ()
  "其他模式不得啟動純 Java 核對。"
  (tf-jc-test
    (traceforge-edit-targets-release tf-jc-scope)
    (let ((major-mode 'python-mode))
      (setq tf-jc-scope (traceforge-edit-targets-begin))
      (should-error (tf-jc-start) :type 'user-error)
      (should (traceforge-edit-targets-verify tf-jc-scope)))))

(ert-deftest tf-jc-busy ()
  "再次提出要求不得搶走進行中的操作。"
  (tf-jc-test
    (tf-jc-start)
    (should-error (tf-jc-start) :type 'user-error)
    (should-not (traceforge-java-coverage-cancel nil))
    (tf-jc-roots ".")
    (tf-jc-ok)))

(ert-deftest tf-jc-bad-root ()
  "來源目錄須為完整本機路徑字串向量，不接受穿越或非字串。"
  (dolist (value '(nil ("src") [3] ["src"] ["C:/src/../bad"] ["//server/share/"]))
    (tf-jc-test
      (tf-jc-start)
      (tf-jc-reply (list tf-jc-key value))
      (tf-jc-failed)
      (should-not tf-jc-checks))))

(ert-deftest tf-jc-service-error ()
  "保留服務拒絕的訊息。"
  (tf-jc-test
    (tf-jc-start)
    (funcall (plist-get (cdar tf-jc-sent) :error-fn) (list :code -1 :message tf-jc-error))
    (tf-jc-failed tf-jc-error)))

(ert-deftest tf-jc-no-capability ()
  "服務未宣告要求時同步結束。"
  (tf-jc-test
    (cl-letf (((symbol-function 'eglot-server-capable) #'ignore))
      (tf-jc-start)
      (should tf-jc-results)
      (tf-jc-failed)
      (should-not tf-jc-sent))))

(ert-deftest tf-jc-search-incomplete ()
  "搜尋失敗、截斷與略過均拒絕，不使用部分結果。"
  (dolist (result '((:problem failed :message "搜尋失敗") (:truncated t :skipped 0) (:skipped 1)))
    (tf-jc-test
      (cl-letf (((symbol-function 'traceforge-text-search-start)
                 (lambda (request receive) (setq tf-jc-search (cons request receive)))))
        (tf-jc-start)
        (tf-jc-roots "src")
        (should (= 50000 (traceforge-text-request-limit (car tf-jc-search))))
        (should (= (* 16 1024 1024) (traceforge-text-request-byte-limit (car tf-jc-search))))
        (funcall (cdr tf-jc-search) result)
        (tf-jc-failed)
        (should-not tf-jc-checks)))))

(ert-deftest tf-jc-long-line ()
  "真實搜尋略過首個命中行，不用後續的短行認定清單完整。"
  (tf-jc-test
    (tf-jc-write tf-jc-more (concat (make-string (* 1024 1024) ?a) " Greet\nGreet\n"))
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-failed "略過")
    (should-not tf-jc-checks)))

(ert-deftest tf-jc-start-failure ()
  "啟動搜尋拋錯時立即交還原因。"
  (tf-jc-test
    (cl-letf (((symbol-function 'traceforge-text-search-start)
               (lambda (&rest _) (user-error "%s" tf-jc-error))))
      (tf-jc-start)
      (tf-jc-roots "src")
      (tf-jc-failed tf-jc-error))))

(ert-deftest tf-jc-path-failure ()
  "準備時的路徑錯誤中止核對。"
  (tf-jc-test
    (tf-jc-write tf-jc-more)
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-wait #'tf-jc-ready)
    (funcall (cdar tf-jc-checks) nil tf-jc-error)
    (tf-jc-failed tf-jc-error)))

(ert-deftest tf-jc-limit ()
  "先前用完 32 份額度，不能再準備新目標。"
  (tf-jc-test
    (let ((files (cl-loop for i below 32 collect (tf-jc-write (format "src/F%d.java" i))))
          done)
      (traceforge-edit-targets-prepare tf-jc-scope files (lambda (tabs _) (setq done tabs)))
      (tf-jc-pass)
      (tf-jc-wait (lambda () (length= done 32))))
    (tf-jc-write tf-jc-extra)
    (tf-jc-start)
    (tf-jc-roots "src")
    (tf-jc-failed "32")
    (should (length= tf-jc-checks 1))
    (should (equal (traceforge-workbench-tabs) (list tf-jc-source)))))

(ert-deftest tf-jc-timeout ()
  "第一份一直未涵蓋，總期限到時列出所有缺漏並收回已開啟的分頁。"
  (tf-jc-test
    (tf-jc-write tf-jc-more)
    (tf-jc-write tf-jc-extra)
    (let ((traceforge-java-coverage--timeout 1.8))
      (tf-jc-start)
      (tf-jc-roots "src")
      (tf-jc-next tf-jc-extra)
      (tf-jc-roots "src")
      (tf-jc-failed "Extra.java")
      (should (string-search "More.java" (cdar tf-jc-results)))
      (should (equal (traceforge-workbench-tabs) (list tf-jc-source))))))

(ert-deftest tf-jc-replaced ()
  "快速文件取代目前查詢，結束核對時不得取消新查詢。"
  (tf-jc-test
    (let (done)
      (tf-jc-start)
      (traceforge-lsp-query-request 'hover #'traceforge-lsp-server
                                    (lambda (raw _coding _reason) (setq done raw)))
      (tf-jc-failed)
      (should (eq (caar tf-jc-sent) :textDocument/hover))
      (tf-jc-reply "說明")
      (should (equal done "說明")))))

(defun tf-jc-pause (stage)
  "讓核對停在 STAGE 指定的階段。"
  (tf-jc-start)
  (unless (eq stage 'first)
    (tf-jc-roots "src"))
  (when (memq stage '(paths waiting delay poll))
    (funcall (cdr tf-jc-search)
             (list :rows (list (make-traceforge-text-row :file (tf-jc-path tf-jc-more))) :skipped 0))
    (should tf-jc-checks))
  (when (eq stage 'waiting) (setq tf-jc-status 'checking))
  (when (memq stage '(waiting delay poll)) (tf-jc-pass))
  (when (eq stage 'poll) (tf-jc-wait (lambda () (length= tf-jc-sent 2))))
  (should-not tf-jc-results))

(defun tf-jc-late ()
  "重送已失效的查詢、搜尋和目標狀態。"
  (tf-jc-roots ".")
  (when tf-jc-search (funcall (cdr tf-jc-search) '(:skipped 0)))
  (when tf-jc-checks (tf-jc-pass))
  (setq tf-jc-status 'ready)
  (run-hooks 'traceforge-lsp-state-hook))

(defun tf-jc-end (stage how)
  "在 STAGE 依 HOW 結束核對，驗證取消範圍與清理。"
  (tf-jc-write tf-jc-more)
  (cl-letf (((symbol-function 'traceforge-text-search-start)
             (lambda (request receive) (setq tf-jc-search (cons request receive))))
            ((symbol-function 'traceforge-text-search-cancel)
             (lambda (job) (push job tf-jc-aborted))))
    (tf-jc-pause stage)
    (pcase how
      ('cancel
       (should-not (traceforge-java-coverage-cancel 'other))
       (should (eq t (traceforge-java-coverage-cancel tf-jc-scope)))
       (should-not (traceforge-java-coverage-cancel tf-jc-scope)))
      ('stop (traceforge-workbench-stop))
      ('trust (setq tf-jc-trust nil) (run-hooks 'traceforge-trust-ui-session-hook))
      ('move (forward-char) (run-hooks 'post-command-hook)))
    (should-not (traceforge-lsp-query-active-p))
    (should (equal tf-jc-aborted (and (eq stage 'search) (list tf-jc-search))))
    (should (equal tf-jc-canceled (and (eq stage 'paths) (list (car tf-jc-checks)))))
    (tf-jc-late)
    (when (eq stage 'delay) (sleep-for 0.3))
    (should (= (length tf-jc-sent) (if (eq stage 'poll) 2 1)))
    (should-not (get-file-buffer (tf-jc-path tf-jc-more)))
    (if (eq how 'cancel)
        (progn
          (should-not tf-jc-results)
          (should (setq tf-jc-scope (traceforge-edit-targets-begin))))
      (tf-jc-failed))))

(defmacro tf-jc-stage (stage)
  "逐一驗證 STAGE 等候期間的失效與取消。"
  `(progn
     ,@(cl-loop for how in '(cancel stop trust move)
                collect `(ert-deftest ,(intern (format "tf-jc-%s-%s" how stage)) ()
                           (tf-jc-test (tf-jc-end ',stage ',how))))))

(tf-jc-stage first)
(tf-jc-stage search)
(tf-jc-stage paths)
(tf-jc-stage waiting)
(tf-jc-stage delay)
(tf-jc-stage poll)

(defun tf-jc-run ()
  "在原生視窗驗證純 Java 來源目錄核對。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-jc-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-jc-run 95)
