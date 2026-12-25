;;; code-mereology-leaf: lisp/sd-leaf-maven-prepare.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-maven-prepare)

(defconst tf-mq-pom "pom.xml" "模組設定檔。")
(defconst tf-mq-initial "<project>A</project>" "原設定。")
(defconst tf-mq-change "<project>B</project>" "相同長度的新設定。")
(defconst tf-mq-main "package demo; class Main {}" "合成主類別。")
(defconst tf-mq-limit (* 4 1024 1024) "單份 POM 上限。")
(defconst tf-mq-cycle '(read ask sync reread build) "首次執行的步驟。")
(defvar tf-mq-trace nil "步驟的發生順序。")
(defvar tf-mq-hold nil "暫停回覆的步驟。")
(defvar tf-mq-next nil "待交付的回覆。")
(defvar tf-mq-stop nil "取消的工作。")
(defvar tf-mq-check nil "等待時的許可函式。")
(defvar tf-mq-results nil "回呼資料，最新在前。")

(defun tf-mq-write (file content)
  "把 CONTENT 寫入測試用 FILE。"
  (make-directory (file-name-directory file) t)
  (let ((coding-system-for-write 'utf-8-unix))
    (with-temp-file file (insert content))))

(defun tf-mq-step (step check reply)
  "記錄 STEP 與許可 CHECK，立即或稍後以 REPLY 回覆。"
  (setq tf-mq-trace (append tf-mq-trace (list step)))
  (if (eq step tf-mq-hold)
      (setq tf-mq-check check tf-mq-next reply)
    (funcall reply nil))
  step)

(defun tf-mq-receive (config reason)
  "記錄 CONFIG 與 REASON。"
  (push (list config reason) tf-mq-results))

(defun tf-mq-success ()
  "確認只成功收到一次設定。"
  (should (= 1 (length tf-mq-results)))
  (should-not (cadar tf-mq-results))
  (let ((config (caar tf-mq-results)))
    (should (functionp (plist-get config :validate)))
    config))

(defun tf-mq-failed (&optional text)
  "確認只回呼一次失敗，必要時核對原因包含 TEXT。"
  (should (= 1 (length tf-mq-results)))
  (should-not (caar tf-mq-results))
  (should (stringp (cadar tf-mq-results)))
  (when text (should (string-search text (cadar tf-mq-results)))))

(defmacro tf-mq (&rest body)
  "建立真實檔案，在隔離的工作台與模擬非同步介面下執行 BODY。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "tf-mq-" t))
          (root (expand-file-name "專案 A/" base))
          (app (expand-file-name "group/app" root))
          (core (expand-file-name "core" root))
          (pom (expand-file-name tf-mq-pom app))
          (middle (expand-file-name "group/pom.xml" root))
          (source (expand-file-name "src/main/java" app))
          (file (expand-file-name "demo/Main.java" source))
          (output (expand-file-name "target/classes" app))
          (other (expand-file-name "target/classes" core))
          (binary (expand-file-name "demo/Main.class" output))
          (jar (expand-file-name "repo/lib.jar" base))
          (java (expand-file-name "JDK 21/bin/java.exe" base))
          (paths (list :modules (list app core) :source source :output output
                       :classpath (list output jar other)))
          (buffer (generate-new-buffer " *tf-mq*"))
          (session (make-symbol "session")) (trusted t) (permit t)
          (option (make-traceforge-maven-option :root root :session session))
          (context (list :root root :server (make-symbol "server") :round (make-symbol "initial")
                         :option option :java java))
          (tf-mq-hold nil) (tf-mq-next nil) (tf-mq-results nil) (tf-mq-check nil)
          (tf-mq-stop nil) (tf-mq-trace nil)
          (traceforge-java-lsp-state-hook nil) (traceforge-trust-ui-session-hook nil)
          (w32-ansi-code-page 950) (inhibit-interaction t) (make-backup-files nil)
          (asked nil) (closed 0) (agree t) (reads 0) built
          (read (lambda (done)
                  (cl-incf reads)
                  (tf-mq-step
                   (if (= reads 1) 'read 'reread) nil
                   (lambda (err)
                     (funcall done (unless err (traceforge-maven-requests--model
                                                :buffer buffer :file file :context context :paths paths))
                              err)))))
          (ask (lambda (info reply)
                 (push info asked)
                 (tf-mq-step 'ask nil (lambda (err) (funcall reply (and agree (not err)))))
                 (lambda () (cl-incf closed))))
          (sync (lambda (check done)
                  (tf-mq-step
                   'sync check
                   (lambda (err)
                     (unless err
                       (setq context (plist-put (copy-sequence context) :round (make-symbol "sync"))))
                     (funcall done (unless err context) err)))))
          (build (lambda (model check done)
                   (setq built model)
                   (tf-mq-step 'build check (lambda (err) (funcall done (unless err model) err)))))
          (cancel (lambda (job) (push job tf-mq-stop)))
          (start (lambda ()
                   (setq tf-mq-trace nil reads 0 tf-mq-results nil)
                   (traceforge-maven-prepare-start ask #'tf-mq-receive))))
     (unwind-protect
         (with-current-buffer buffer
           (dolist (dir (list root app core)) (tf-mq-write (expand-file-name tf-mq-pom dir) tf-mq-initial))
           (dolist (path (list binary jar java)) (tf-mq-write path "fixture"))
           (make-directory other t)
           (tf-mq-write file tf-mq-main)
           (insert tf-mq-main)
           (setq buffer-file-name file major-mode 'java-mode)
           (set-buffer-modified-p nil)
           (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () root))
                     ((symbol-function 'traceforge-trust-choice) (lambda (_) (list (if trusted 'trusted 'preview))))
                     ((symbol-function 'traceforge-trust-ui-session) (lambda () session))
                     ((symbol-function 'traceforge-java-workspace-maven-allowed-p)
                      (lambda (item) (and permit (eq item option))))
                     ((symbol-function 'traceforge-java-lsp-maven-context) (lambda () context))
                     ((symbol-function 'traceforge-maven-requests-read) (lambda (cb) (funcall read cb)))
                     ((symbol-function 'traceforge-maven-requests-build) build)
                     ((symbol-function 'traceforge-maven-requests-cancel) cancel)
                     ((symbol-function 'traceforge-java-lsp-maven-sync) (lambda (ok cb) (funcall sync ok cb)))
                     ((symbol-function 'traceforge-java-lsp-maven-cancel) cancel))
             (unwind-protect (progn ,@body)
               (ignore-errors (traceforge-maven-prepare-reset)))))
       (when (buffer-live-p buffer)
         (with-current-buffer buffer (set-buffer-modified-p nil))
         (kill-buffer buffer))
       (delete-directory base t))))

(ert-deftest tf-mq-cycle ()
  "依模型順序組合主類別與參數，沿用 Java 執行檔及專案根。"
  (tf-mq
    (let ((job (funcall start)) (config (tf-mq-success)))
      (should (equal tf-mq-trace tf-mq-cycle))
      (should (equal (plist-get (car asked) :root) root))
      (should (equal (plist-get (car asked) :java) java))
      (should-not (plist-get (car asked) :changed))
      (should (equal context (traceforge-maven-model-context built)))
      (should (equal "Main" (plist-get config :name)))
      (should (equal root (plist-get config :directory)))
      (should (equal java (plist-get config :program)))
      (should (equal (traceforge-run-java-command
                      (subst-char-in-string ?/ ?\\ (string-join (list output jar other) ";")) "demo.Main")
                     (plist-get config :arguments)))
      (should (eq t (funcall (plist-get config :validate))))
      (traceforge-maven-prepare-cancel job)
      (should-not tf-mq-stop)
      (should (zerop closed))
      (should-not traceforge-trust-ui-session-hook)
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mq-single ()
  "只執行主模組時不因未使用模組的變更重問。"
  (tf-mq
    (setq paths (list :modules (list app) :source source :output output :classpath (list output)))
    (funcall start)
    (tf-mq-success)
    (tf-mq-write (expand-file-name tf-mq-pom core) tf-mq-change)
    (funcall start)
    (tf-mq-success)
    (should (equal '(read sync reread build) tf-mq-trace))
    (should (= 1 (length asked)))))

(ert-deftest tf-mq-chinese ()
  "含中文的預設系統字碼頁可用套件。"
  (tf-mq
    (setq file (expand-file-name "範例/Main.java" source) buffer-file-name file)
    (erase-buffer)
    (insert "package 範例; class Main {}")
    (tf-mq-write file (buffer-string))
    (tf-mq-write (expand-file-name "範例/Main.class" output) "fixture")
    (set-buffer-modified-p nil)
    (funcall start)
    (should (equal (last (plist-get (tf-mq-success) :arguments)) '("範例.Main")))))

(ert-deftest tf-mq-pom-revert ()
  "同長度同時間變更仍重問，拒絕不覆寫舊許可。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (let ((mtime (file-attribute-modification-time (file-attributes pom))))
      (tf-mq-write pom tf-mq-change)
      (set-file-times pom mtime))
    (setq agree nil)
    (dotimes (_ 2)
      (funcall start)
      (tf-mq-failed "取消")
      (should (plist-get (car asked) :changed))
      (should (equal tf-mq-trace '(read ask))))
    (tf-mq-write pom tf-mq-initial)
    (funcall start)
    (tf-mq-success)
    (should (= 3 (length asked)))))

(ert-deftest tf-mq-between ()
  "中間 POM 新增、更新、刪除與根 POM 變更都要重問。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (dolist (change (list (lambda () (tf-mq-write middle tf-mq-initial))
                          (lambda () (tf-mq-write middle tf-mq-change))
                          (lambda () (delete-file middle))
                          (lambda () (tf-mq-write (expand-file-name tf-mq-pom root) tf-mq-change))))
      (funcall change)
      (funcall start)
      (tf-mq-success)
      (should (equal tf-mq-trace tf-mq-cycle))
      (should (plist-get (car asked) :changed)))))

(ert-deftest tf-mq-modules ()
  "模組集合改變時重問，順序改變不重問。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (setq paths (plist-put (copy-sequence paths) :modules (list core app)))
    (funcall start)
    (tf-mq-success)
    (should (= 1 (length asked)))
    (setq paths (list :modules (list app) :source source :output output :classpath (list output)))
    (funcall start)
    (tf-mq-success)
    (should (= 2 (length asked)))
    (should (plist-get (car asked) :changed))))

(ert-deftest tf-mq-new-owner ()
  "服務、信任期間或選項改變須視為首次確認。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (dolist (key '(:server :session :option))
      (pcase key
        (:session (setq session (make-symbol "new")))
        (:server (setq context (plist-put (copy-sequence context) :server (make-symbol "new"))))
        (:option (setq option (copy-traceforge-maven-option option)
                       context (plist-put (copy-sequence context) :option option))))
      (funcall start)
      (tf-mq-success)
      (should (equal tf-mq-trace tf-mq-cycle))
      (should-not (plist-get (car asked) :changed)))))

(ert-deftest tf-mq-ineligible ()
  "未授權、檔案未存或初始連線不可用，不得詢問或建置。"
  (tf-mq
    (dolist (which '(trust session permit unsaved missing busy))
      (let ((old context) (token session))
        (pcase which
          ('trust (setq trusted nil))
          ('session (setq session nil))
          ('permit (setq permit nil))
          ('unsaved (set-buffer-modified-p t))
          ('missing (setq context nil))
          ('busy (setq context "正在匯入 Maven")))
        (funcall start)
        (tf-mq-failed)
        (should-not tf-mq-trace)
        (setq context old session token trusted t permit t)
        (set-buffer-modified-p nil)))))

(ert-deftest tf-mq-folder ()
  "磁碟及分頁的套件與目錄不符時在詢問前失敗。"
  (tf-mq
    (erase-buffer)
    (insert "package bad;")
    (tf-mq-write file (buffer-string))
    (set-buffer-modified-p nil)
    (funcall start)
    (tf-mq-failed "套件")
    (should-not asked)))

(ert-deftest tf-mq-source ()
  "同步後模型回報另一來源根時拒絕建置。"
  (tf-mq
    (setq paths (plist-put paths :source other))
    (funcall start)
    (tf-mq-failed "來源")
    (should-not built)))

(ert-deftest tf-mq-pom-size ()
  "POM 最多接受 4 MiB，不得截斷。"
  (tf-mq
    (tf-mq-write pom (make-string tf-mq-limit ?x))
    (funcall start)
    (tf-mq-success)
    (tf-mq-write pom (make-string (1+ tf-mq-limit) ?x))
    (funcall start)
    (tf-mq-failed "4 MiB")
    (should (equal '(read) tf-mq-trace))))

(ert-deftest tf-mq-pom-missing ()
  "主模組 POM 必須是普通檔案。"
  (tf-mq
    (delete-file pom)
    (funcall start)
    (tf-mq-failed tf-mq-pom)
    (make-directory pom)
    (funcall start)
    (tf-mq-failed tf-mq-pom)
    (should-not asked)))

(ert-deftest tf-mq-pom-dirty ()
  "初次讀取拒絕未存的 POM，送出後只核對磁碟內容。"
  (tf-mq
    (let ((other-buffer (generate-new-buffer " *pom*")))
      (unwind-protect
          (progn
            (with-current-buffer other-buffer (setq buffer-file-name pom) (insert "edit"))
            (funcall start)
            (tf-mq-failed "儲存")
            (should-not asked)
            (with-current-buffer other-buffer (set-buffer-modified-p nil))
            (setq tf-mq-hold 'sync)
            (funcall start)
            (with-current-buffer other-buffer (insert "later"))
            (should (funcall tf-mq-check))
            (funcall tf-mq-next nil)
            (tf-mq-success))
        (with-current-buffer other-buffer (set-buffer-modified-p nil))
        (kill-buffer other-buffer)))))

(ert-deftest tf-mq-prompt-change ()
  "顯示許可內容後變更 POM，不能用舊畫面核准。"
  (tf-mq
    (setq tf-mq-hold 'ask)
    (funcall start)
    (tf-mq-write pom tf-mq-change)
    (funcall tf-mq-next nil)
    (tf-mq-failed)
    (should (equal tf-mq-trace '(read ask)))
    (should (= 0 closed))
    (setq tf-mq-hold nil)
    (funcall start)
    (tf-mq-success)
    (should (= 2 (length asked)))))

(ert-deftest tf-mq-prompt-stale ()
  "等候確認時文件、工作台或服務失效，立即關窗，忽略遲到答覆。"
  (dolist (event '(rename mode close session revoke trust service round missing))
    (tf-mq
      (setq tf-mq-hold 'ask)
      (funcall start)
      (pcase event
        ('rename (setq buffer-file-name jar) (run-hooks 'after-set-visited-file-name-hook))
        ('mode (fundamental-mode))
        ('close (kill-buffer buffer))
        ('session (setq session nil) (run-hooks 'traceforge-trust-ui-session-hook))
        ('trust (setq trusted nil))
        ('revoke (setq context "正在匯入" permit nil))
        ('service (setq context (plist-put (copy-sequence context) :server 'new)))
        ('round (setq context (plist-put (copy-sequence context) :round 'new)))
        ('missing (setq context nil)))
      (run-hooks 'traceforge-java-lsp-state-hook)
      (should (= 1 closed))
      (funcall tf-mq-next nil)
      (tf-mq-failed)
      (should (equal tf-mq-trace '(read ask)))
      (should-not traceforge-trust-ui-session-hook)
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mq-prompt-wait ()
  "詢問時若重新查詢歸屬，待服務恢復後仍能確認一次。"
  (tf-mq
    (let ((original context))
      (setq tf-mq-hold 'ask)
      (funcall start)
      (setq context "正在匯入 Maven")
      (run-hooks 'traceforge-java-lsp-state-hook)
      (should-not tf-mq-results)
      (setq context original)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (with-temp-buffer (funcall tf-mq-next nil))
      (funcall tf-mq-next nil)
      (should (equal tf-mq-trace tf-mq-cycle))
      (should (zerop closed))
      (tf-mq-success))))

(ert-deftest tf-mq-prompt-interrupted ()
  "尚未取得關窗函式時工作已失效，返回後只關閉一次。"
  (tf-mq
    (setq ask (lambda (_ _reply)
                (setq session nil)
                (run-hooks 'traceforge-trust-ui-session-hook)
                (lambda () (cl-incf closed) (error "關窗失敗"))))
    (funcall start)
    (should (= 1 closed))
    (tf-mq-failed)
    (should-not built)))

(ert-deftest tf-mq-prompt-error ()
  "無法顯示視窗時失敗，清除監聽。"
  (tf-mq
    (setq ask (lambda (_ _reply) (error "詢問失敗")))
    (funcall start)
    (tf-mq-failed "詢問失敗")
    (should-not traceforge-trust-ui-session-hook)
    (should-not traceforge-java-lsp-state-hook)))

(ert-deftest tf-mq-reenter ()
  "重入不影響先前工作，重設清除許可並取消當前工作。"
  (tf-mq
    (setq tf-mq-hold 'build)
    (funcall start)
    (let ((job (traceforge-maven-prepare-start ask #'tf-mq-receive)))
      (tf-mq-failed)
      (traceforge-maven-prepare-cancel job)
      (should-not tf-mq-stop))
    (setq tf-mq-results nil)
    (traceforge-maven-prepare-reset)
    (funcall tf-mq-next nil)
    (should-not tf-mq-results)
    (should (equal '(build) tf-mq-stop))
    (setq tf-mq-hold nil)
    (funcall start)
    (tf-mq-success)
    (should (= 2 (length asked)))))

(ert-deftest tf-mq-cancel ()
  "逐步取消，保留同步回覆後的正確取消目標，忽略過期成功。"
  (dolist (step tf-mq-cycle)
    (tf-mq
      (setq tf-mq-hold step)
      (let ((job (funcall start)))
        (should-not tf-mq-results)
        (traceforge-maven-prepare-cancel job)
        (traceforge-maven-prepare-cancel job)
        (funcall tf-mq-next nil)
        (should-not tf-mq-results)
        (should (eq step (car (last tf-mq-trace))))
        (if (eq step 'ask)
            (should (= 1 closed))
          (should (equal tf-mq-stop (list step))))))))

(ert-deftest tf-mq-step-error ()
  "查詢、同步、重讀與建置各自失敗後不得繼續。"
  (dolist (step '(read sync reread build))
    (tf-mq
      (setq tf-mq-hold step)
      (funcall start)
      (funcall tf-mq-next "步驟失敗")
      (funcall tf-mq-next nil)
      (tf-mq-failed "步驟失敗")
      (should (eq step (car (last tf-mq-trace)))))))

(ert-deftest tf-mq-allowed ()
  "許可核對不取同步期間的建置資料，仍拒絕失效匯入許可與磁碟變更。"
  (dolist (step '(sync build))
    (tf-mq
      (setq tf-mq-hold step)
      (funcall start)
      (setq context "Maven 同步中")
      (should (funcall tf-mq-check))
      (setq permit nil)
      (should-not (funcall tf-mq-check))
      (setq permit t)
      (tf-mq-write pom tf-mq-change)
      (should-not (funcall tf-mq-check))
      (funcall tf-mq-next "許可失效")
      (tf-mq-failed))))

(ert-deftest tf-mq-edits ()
  "同步或建置期間修改未存的套件，沿用發起當時的主類別。"
  (dolist (step '(sync build))
    (tf-mq
      (setq tf-mq-hold step)
      (funcall start)
      (erase-buffer)
      (insert "package changed;")
      (should (funcall tf-mq-check))
      (with-temp-buffer (funcall tf-mq-next nil))
      (should (equal (last (plist-get (tf-mq-success) :arguments)) '("demo.Main"))))))

(ert-deftest tf-mq-late-change ()
  "同步期間新增模組或修改 POM，不得建置。"
  (dolist (event '(pom module))
    (tf-mq
      (setq paths (list :modules (list app) :classpath (list output) :source source :output output)
            tf-mq-hold 'sync)
      (funcall start)
      (if (eq event 'pom) (tf-mq-write pom tf-mq-change)
        (setq paths (list :modules (list app core) :source source :output output
                          :classpath (list output other))))
      (funcall tf-mq-next nil)
      (tf-mq-failed "重新執行")
      (should-not built))))

(ert-deftest tf-mq-round ()
  "同一輪同步回覆或查詢時另起新輪次，均不得建置。"
  (dolist (step '(sync reread))
    (tf-mq
      (if (eq step 'sync)
          (setq sync (lambda (_ done) (funcall done context nil)))
        (setq tf-mq-hold step))
      (funcall start)
      (when (eq step 'reread)
        (setq context (plist-put (copy-sequence context) :round 'new))
        (funcall tf-mq-next nil))
      (tf-mq-failed)
      (should-not built))))

(ert-deftest tf-mq-files ()
  "交付前驗證 JDK、主類別、相依 JAR 及輸出目錄。"
  (dolist (missing '(java class jar output))
    (tf-mq
      (pcase missing
        ('java (delete-file java))
        ('class (delete-file binary))
        ('jar (delete-file jar))
        ('output (delete-directory other)))
      (funcall start)
      (tf-mq-failed))))

(ert-deftest tf-mq-validate ()
  "交付後啟動前再次驗證許可、連線、輪次及產物。"
  (dolist (event '(jar class pom session busy round reset))
    (tf-mq
      (funcall start)
      (let ((validate (plist-get (tf-mq-success) :validate)))
        (pcase event
          ('jar (delete-file jar))
          ('class (delete-file binary))
          ('pom (tf-mq-write pom tf-mq-change))
          ('session (setq session nil))
          ('busy (setq context "正在匯入"))
          ('round (setq context (plist-put (copy-sequence context) :round 'new)))
          ('reset (traceforge-maven-prepare-reset)))
        (with-temp-buffer (should-error (funcall validate)))))))

(ert-deftest tf-mq-encoding ()
  "不把無法經系統字碼頁往返的類別路徑交給 Run。"
  (tf-mq
    (let ((bad (expand-file-name "😀.jar" base)))
      (tf-mq-write bad "fixture")
      (setq paths (plist-put paths :classpath (list output bad other)))
      (funcall start)
      (tf-mq-failed "字碼頁"))))

(ert-deftest tf-mq-length ()
  "計入程式、雙引號、空格及代理對，保留結尾的零。"
  (let ((args (list (make-string 32758 ?a))))
    (traceforge-maven-prepare--check-length "X😀" args)
    (should-error (traceforge-maven-prepare--check-length "XX😀" args) :type 'user-error)))

(ert-deftest tf-mq-receiver ()
  "接收端報錯只交付一次，後續工作可正常啟動。"
  (tf-mq
    (traceforge-maven-prepare-start ask (lambda (cfg why) (tf-mq-receive cfg why) (error "接收失敗")))
    (tf-mq-success)
    (funcall start)
    (tf-mq-success)))

(defun tf-mq-reapprove (start)
  "恢復信任後重新 START，必須以首次確認方式取得新許可。"
  (setq tf-mq-hold nil)
  (funcall start)
  (tf-mq-success)
  (should (equal tf-mq-trace tf-mq-cycle)))

(ert-deftest tf-mq-external-check ()
  "已送出的同步或建置發現撤權時，失敗一次並丟棄原許可。"
  (dolist (step '(sync build))
    (tf-mq
      (setq tf-mq-hold step)
      (funcall start)
      (setq trusted nil)
      (should-not (funcall tf-mq-check))
      (funcall tf-mq-next "許可失效")
      (tf-mq-failed)
      (setq trusted t)
      (tf-mq-reapprove start)
      (should-not (plist-get (car asked) :changed)))))

(ert-deftest tf-mq-external-query ()
  "第二次查詢時尚未建立本次許可，收到模型後偵測撤權仍須丟棄上次許可。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (setq tf-mq-hold 'read)
    (funcall start)
    (setq trusted nil)
    (funcall tf-mq-next nil)
    (tf-mq-failed)
    (setq trusted t)
    (tf-mq-reapprove start)))

(ert-deftest tf-mq-external-prompt ()
  "等待新內容確認時偵測撤權，關窗後即使恢復原 POM 也要重問。"
  (tf-mq
    (funcall start)
    (tf-mq-success)
    (tf-mq-write pom tf-mq-change)
    (setq tf-mq-hold 'ask)
    (funcall start)
    (setq trusted nil)
    (run-hooks 'traceforge-java-lsp-state-hook)
    (should (= 1 closed))
    (funcall tf-mq-next nil)
    (tf-mq-failed)
    (setq trusted t)
    (tf-mq-write pom tf-mq-initial)
    (tf-mq-reapprove start)))

(ert-deftest tf-mq-external-validate ()
  "啟動前發現撤權，恢復信任後不能再用同一份設定。"
  (tf-mq
    (funcall start)
    (let ((validate (plist-get (tf-mq-success) :validate)))
      (setq trusted nil)
      (should-error (funcall validate) :type 'user-error)
      (setq trusted t)
      (should-error (funcall validate) :type 'user-error)
      (tf-mq-reapprove start))))

(ert-deftest tf-mq-external-unreadable ()
  "信任記錄讀取失敗時，經過真正的信任查詢判為預覽並清除許可。"
  (let ((choice (symbol-function 'traceforge-trust-choice)))
    (tf-mq
      (funcall start)
      (let ((validate (plist-get (tf-mq-success) :validate)) (calls 0))
        (cl-letf (((symbol-function 'traceforge-trust-choice) choice)
                  ((symbol-function 'traceforge-trust-locations)
                   (lambda () (cl-incf calls) (user-error "信任記錄損壞"))))
          (should-error (funcall validate) :type 'user-error)
          (should (= 1 calls)))
        (tf-mq-reapprove start)))))

(ert-deftest tf-mq-external-stale ()
  "過期的工作不能丟棄另一個信任期間的許可。"
  (tf-mq
    (let ((old (funcall start)))
      (tf-mq-success)
      (setq session (make-symbol "new"))
      (funcall start)
      (tf-mq-success)
      (setq trusted nil)
      (should-error (traceforge-maven-prepare--origin old) :type 'user-error)
      (setq trusted t)
      (funcall start)
      (tf-mq-success)
      (should (= 2 (length asked))))))

(ert-deftest tf-mq-external-error ()
  "建置錯誤並非撤權，後續仍沿用同一份許可。"
  (tf-mq
    (setq tf-mq-hold 'build)
    (funcall start)
    (funcall tf-mq-next "建置有錯誤")
    (tf-mq-failed)
    (setq tf-mq-hold nil)
    (funcall start)
    (tf-mq-success)
    (should (= 1 (length asked)))))

(defun tf-mq-run ()
  "在 Windows 原生視窗執行 Maven 執行準備測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-mq-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-mq-run 95)
