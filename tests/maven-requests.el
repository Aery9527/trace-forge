;;; code-mereology-leaf: lisp/sd-leaf-maven-requests.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-maven-requests)

(defconst tf-mr-root "C:/TF sample/專案/" "測試專案。")
(defconst tf-mr-app (concat tf-mr-root "app") "主模組。")
(defconst tf-mr-core (concat tf-mr-root "core") "相依模組。")
(defconst tf-mr-source (concat tf-mr-app "/src/main/java") "主來源。")
(defconst tf-mr-file (concat tf-mr-source "/demo/Main.java") "主檔案。")
(defconst tf-mr-main (concat tf-mr-app "/target/classes") "主輸出。")
(defconst tf-mr-other (concat tf-mr-core "/target/classes") "相依輸出。")
(defconst tf-mr-uri "file:/C:/TF%20sample/%E5%B0%88%E6%A1%88/" "服務的專案前綴。")
(defconst tf-mr-projects (vector (concat tf-mr-uri "app/") (concat tf-mr-uri "core/")) "模組清單。")
(defconst tf-mr-keys ["org.eclipse.jdt.ls.core.classpathEntries" "org.eclipse.jdt.ls.core.outputPath"]
  "必要的設定。")
(defconst tf-mr-settings
  (list :org.eclipse.jdt.ls.core.classpathEntries
        (vector (list :kind 3 :path tf-mr-source :output tf-mr-main)
                (list :kind 2 :path "\\core" :attributes '(:maven.scope "compile")))
        :org.eclipse.jdt.ls.core.outputPath tf-mr-main)
  "雙模組設定。")
(defconst tf-mr-runtime
  (list :projectRoot (concat tf-mr-uri "app") :classpaths (vector tf-mr-main tf-mr-other) :modulepaths [])
  "雙模組執行路徑。")
(defconst tf-mr-wait "正在匯入 Maven" "暫時不可用。")
(defconst tf-mr-cancel :$/cancelRequest "取消方法。")
(defconst tf-mr-execute :workspace/executeCommand "查詢方法。")
(defvar tf-mr-context nil "模擬服務狀態。")
(defvar tf-mr-calls nil "倒序排列的請求。")
(defvar tf-mr-notices nil "收到的取消通知。")
(defvar tf-mr-results nil "交付的結果。")
(defvar tf-mr-permit t "建置許可。")

(defun tf-mr-request (server method params &rest options)
  "記下 SERVER 上的 METHOD、PARAMS 與 OPTIONS，分配遞增識別碼。"
  (push (list server method params options) tf-mr-calls)
  (list (length tf-mr-calls)))

(defun tf-mr-receive (model reason)
  "記下 MODEL 及 REASON。"
  (push (cons model reason) tf-mr-results))

(defun tf-mr-reply (value &optional call key)
  "交付 CALL 的 VALUE，預設執行最新請求的成功回呼，KEY 可另指定。"
  (let ((fn (plist-get (nth 3 (or call (car tf-mr-calls))) (or key :success-fn))))
    (if (eq key :timeout-fn) (funcall fn) (funcall fn value))))

(defmacro tf-mr (&rest body)
  "用隔離緩衝區與模擬連線執行 BODY。"
  (declare (indent 0))
  `(let ((source (generate-new-buffer " *tf-mr*")))
     (unwind-protect
         (with-current-buffer source
           (let* ((inhibit-interaction t)
                  (server (make-symbol "server"))
                  (tf-mr-context (list :server server :round (make-symbol "round") :root tf-mr-root
                                       :java "C:/jdk/bin/java.exe"
                                       :option (make-traceforge-maven-option :root tf-mr-root :repository "C:/repo/")))
                  (tf-mr-calls nil) (tf-mr-notices nil) (tf-mr-results nil) (tf-mr-permit t)
                  (traceforge-java-lsp-state-hook nil))
             (setq major-mode 'java-mode buffer-file-name tf-mr-file)
             (cl-letf (((symbol-function 'traceforge-java-lsp-maven-context)
                        (lambda () (should (eq source (current-buffer))) tf-mr-context))
                       ((symbol-function 'jsonrpc-running-p) (lambda (subject) (eq subject server)))
                       ((symbol-function 'jsonrpc-notify)
                        (lambda (subject method params) (push (list subject method params) tf-mr-notices)))
                       ((symbol-function 'jsonrpc-async-request) #'tf-mr-request))
               ,@body)))
       (when (buffer-live-p source)
         (with-current-buffer source (set-buffer-modified-p nil))
         (kill-buffer source)))))

(defun tf-mr-read ()
  "讀取到一份模型，清除本輪交付紀錄。"
  (traceforge-maven-requests-read #'tf-mr-receive)
  (tf-mr-reply tf-mr-projects)
  (tf-mr-reply tf-mr-settings)
  (tf-mr-reply tf-mr-runtime)
  (should (= 1 (length tf-mr-results)))
  (should-not (cdar tf-mr-results))
  (caar (prog1 tf-mr-results (setq tf-mr-results nil))))

(defun tf-mr-build (model)
  "以目前許可要求建置 MODEL。"
  (traceforge-maven-requests-build model (lambda () tf-mr-permit) #'tf-mr-receive))

(defun tf-mr-failed (&optional hint)
  "預期單次失敗，必要時檢查 HINT。"
  (should (= 1 (length tf-mr-results)))
  (should-not (caar tf-mr-results))
  (should (stringp (cdar tf-mr-results)))
  (when hint (should (string-search hint (cdar tf-mr-results))))
  (should-not traceforge-java-lsp-state-hook))

(defun tf-mr-packet (method params seconds)
  "核對最新封包 METHOD、PARAMS 與時限 SECONDS。"
  (let ((call (car tf-mr-calls)))
    (should (eq (car call) (plist-get tf-mr-context :server)))
    (should (eq method (nth 1 call)))
    (should (equal params (nth 2 call)))
    (should (= seconds (plist-get (nth 3 call) :timeout)))))

(ert-deftest tf-mr-sequence ()
  "三次查詢依序送出，不依賴當前焦點，不因繼續編輯取消。"
  (tf-mr
    (let ((uri (eglot-path-to-uri tf-mr-file)))
      (traceforge-maven-requests-read #'tf-mr-receive)
      (should (= 1 (length tf-mr-calls)))
      (tf-mr-packet tf-mr-execute '(:command "java.project.getAll" :arguments []) 15)
      (insert "class Main {}")
      (goto-char (point-min))
      (with-temp-buffer
        (let ((origin (current-buffer)))
          (tf-mr-reply tf-mr-projects)
          (tf-mr-packet tf-mr-execute (list :command "java.project.getSettings"
                                            :arguments (vector uri tf-mr-keys)) 15)
          (tf-mr-reply tf-mr-settings)
          (tf-mr-packet tf-mr-execute (list :command "java.project.getClasspaths"
                                            :arguments (vector uri "{\"scope\":\"runtime\"}")) 15)
          (tf-mr-reply tf-mr-runtime)
          (should (eq origin (current-buffer)))))
      (should (= 3 (length tf-mr-calls)))
      (should (= 1 (length tf-mr-results)))
      (let ((model (caar tf-mr-results)))
        (should (eq source (traceforge-maven-model-buffer model)))
        (should (equal tf-mr-file (traceforge-maven-model-file model)))
        (should (equal tf-mr-context (traceforge-maven-model-context model)))
        (should (equal tf-mr-projects (traceforge-maven-model-projects model)))
        (should (equal (plist-get (traceforge-maven-model-paths model) :modules)
                       (list tf-mr-app tf-mr-core))))
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mr-incremental ()
  "只為已核對的主模組和相依模組要求增量建置，成功後重查全部資料。"
  (tf-mr
    (let ((model (tf-mr-read)) (count 0))
      (traceforge-maven-requests-build
       model (lambda () (cl-incf count) (eq source (current-buffer))) #'tf-mr-receive)
      (tf-mr-packet :java/buildProjects
                    (list :identifiers (vector (list :uri (eglot-path-to-uri tf-mr-app))
                                               (list :uri (eglot-path-to-uri tf-mr-core)))
                          :isFullBuild :json-false) 600)
      (tf-mr-reply 1)
      (tf-mr-reply (reverse tf-mr-projects))
      (tf-mr-reply tf-mr-settings)
      (should-not tf-mr-results)
      (tf-mr-reply tf-mr-runtime)
      (should (>= count 8))
      (should (= 7 (length tf-mr-calls)))
      (should (= 1 (length tf-mr-results)))
      (should (equal (traceforge-maven-model-paths model)
                     (traceforge-maven-model-paths (caar tf-mr-results))))
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mr-blocked ()
  "未接管或尚在同步時不送出任何要求。"
  (dolist (state (list nil tf-mr-wait))
    (tf-mr
      (setq tf-mr-context state)
      (traceforge-maven-requests-read #'tf-mr-receive)
      (tf-mr-failed state)
      (should-not tf-mr-calls))))

(ert-deftest tf-mr-denied ()
  "無許可、許可檢查出錯以及不同文件提供的模型都不送建置。"
  (dolist (allowed (list #'ignore (lambda () (error "不可用")) nil))
    (tf-mr
      (traceforge-maven-requests-build (tf-mr-read) allowed #'tf-mr-receive)
      (tf-mr-failed)
      (should (= 3 (length tf-mr-calls)))))
  (tf-mr
    (let ((model (tf-mr-read)))
      (setq buffer-file-name "C:/Other.java")
      (tf-mr-build model)
      (tf-mr-failed)
      (should (= 3 (length tf-mr-calls))))))

(ert-deftest tf-mr-revoked ()
  "送出後撤權不能繼續下一步，最後回覆時撤權也不能交付模型。"
  (dotimes (stage 4)
    (tf-mr
      (tf-mr-build (tf-mr-read))
      (let ((values (list 1 tf-mr-projects tf-mr-settings tf-mr-runtime)))
        (dotimes (_ stage) (tf-mr-reply (pop values)))
        (setq tf-mr-permit nil)
        (tf-mr-reply (car values))
        (tf-mr-failed)
        (should (= (+ stage 4) (length tf-mr-calls)))))))

(ert-deftest tf-mr-status ()
  "只有整數 1 表示成功，錯誤 2 提醒使用者檢查測試來源。"
  (dolist (status '(0 2 3 4 1.0 "1" nil t))
    (tf-mr
      (tf-mr-build (tf-mr-read))
      (tf-mr-reply status)
      (tf-mr-failed (and (eq status 2) "測試"))
      (should (= 4 (length tf-mr-calls))))))

(ert-deftest tf-mr-invalid ()
  "不交付缺漏、錯誤或無法對應的模型。"
  (dolist (value (list nil [] [123] (vector (concat tf-mr-uri "app"))))
    (tf-mr
      (traceforge-maven-requests-read #'tf-mr-receive)
      (tf-mr-reply value)
      (unless tf-mr-results (tf-mr-reply tf-mr-settings))
      (unless tf-mr-results (tf-mr-reply tf-mr-runtime))
      (tf-mr-failed))))

(ert-deftest tf-mr-changed ()
  "建置後模組集合不同或有效執行路徑改變就失敗。"
  (dolist (projects-changed '(t nil))
    (tf-mr
      (let* ((extra "C:/repo/new.jar")
             (settings (copy-tree tf-mr-settings t))
             (runtime (copy-tree tf-mr-runtime t))
             (entries :org.eclipse.jdt.ls.core.classpathEntries))
        (tf-mr-build (tf-mr-read))
        (tf-mr-reply 1)
        (tf-mr-reply (if projects-changed (vconcat tf-mr-projects ["file:/C:/new/"]) tf-mr-projects))
        (unless projects-changed
          (plist-put settings entries
                     (vconcat (plist-get settings entries)
                              (vector (list :kind 1 :path extra :attributes '(:maven.scope "runtime")))))
          (plist-put runtime :classpaths (vector tf-mr-main extra tf-mr-other)))
        (unless tf-mr-results (tf-mr-reply settings))
        (unless tf-mr-results (tf-mr-reply runtime))
        (tf-mr-failed "變更")))))

(ert-deftest tf-mr-transient ()
  "建置過程暫時無法取得歸屬，收到回覆後等待原輪恢復。"
  (tf-mr
    (let ((context tf-mr-context))
      (tf-mr-build (tf-mr-read))
      (setq tf-mr-context tf-mr-wait)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (tf-mr-reply 1)
      (should-not tf-mr-results)
      (should (= 4 (length tf-mr-calls)))
      (setq tf-mr-context context)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (run-hooks 'traceforge-java-lsp-state-hook)
      (should (= 5 (length tf-mr-calls)))
      (tf-mr-reply tf-mr-projects)
      (tf-mr-reply tf-mr-settings)
      (tf-mr-reply tf-mr-runtime)
      (should (= 1 (length tf-mr-results)))
      (should (traceforge-maven-model-p (caar tf-mr-results)))
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mr-wait-timeout ()
  "最後一步仍無法核對時，交付等待原因，不交付過時結果。"
  (tf-mr
    (let ((traceforge-maven-requests--read-timeout 0.03))
      (traceforge-maven-requests-read #'tf-mr-receive)
      (tf-mr-reply tf-mr-projects)
      (tf-mr-reply tf-mr-settings)
      (setq tf-mr-context tf-mr-wait)
      (tf-mr-reply tf-mr-runtime)
      (should-not tf-mr-results)
      (sleep-for 0.1)
      (tf-mr-failed tf-mr-wait)
      (should-not tf-mr-notices))))

(ert-deftest tf-mr-stale ()
  "服務或輪次變更、失去連線與等待後換輪，皆不可交付舊結果。"
  (dolist (field '(:server :round nil))
    (tf-mr
      (let ((context (copy-sequence tf-mr-context)))
        (traceforge-maven-requests-read #'tf-mr-receive)
        (when (eq field :round)
          (setq tf-mr-context tf-mr-wait)
          (tf-mr-reply tf-mr-projects))
        (setq tf-mr-context (and field (plist-put context field (make-symbol "changed"))))
        (run-hooks 'traceforge-java-lsp-state-hook)
        (tf-mr-reply tf-mr-projects)
        (tf-mr-failed)
        (should (= 1 (length tf-mr-calls)))))))

(ert-deftest tf-mr-leave ()
  "關閉、改名或切換主模式主動撤回請求。"
  (dolist (action (list (lambda () (kill-buffer (current-buffer)))
                        (lambda () (setq buffer-file-name "C:/New.java")
                          (run-hooks 'after-set-visited-file-name-hook))
                        #'fundamental-mode))
    (tf-mr
      (traceforge-maven-requests-read #'tf-mr-receive)
      (funcall action)
      (tf-mr-failed)
      (should (equal tf-mr-notices (list (list server tf-mr-cancel '(:id 1)))))
      (tf-mr-reply tf-mr-projects)
      (tf-mr-failed))))

(ert-deftest tf-mr-cancel-isolated ()
  "取消建置只撤回其識別碼，另一項讀取仍能正常完成。"
  (tf-mr
    (let* ((job (tf-mr-build (tf-mr-read)))
           (attempt (car tf-mr-calls)))
      (traceforge-maven-requests-read #'tf-mr-receive)
      (traceforge-maven-requests-cancel job)
      (traceforge-maven-requests-cancel job)
      (tf-mr-reply 1 attempt)
      (should (equal tf-mr-notices (list (list server tf-mr-cancel '(:id 4)))))
      (should-not tf-mr-results)
      (should traceforge-java-lsp-state-hook)
      (tf-mr-reply tf-mr-projects)
      (tf-mr-reply tf-mr-settings)
      (tf-mr-reply tf-mr-runtime)
      (should (= 1 (length tf-mr-results)))
      (should (traceforge-maven-model-p (caar tf-mr-results)))
      (should-not traceforge-java-lsp-state-hook))))

(ert-deftest tf-mr-timeouts ()
  "各階段逾時僅取消目前要求，遲到回覆無效。"
  (dotimes (stage 4)
    (tf-mr
      (tf-mr-build (tf-mr-read))
      (dolist (reply (seq-take (list 1 tf-mr-projects tf-mr-settings) stage)) (tf-mr-reply reply))
      (tf-mr-reply nil nil :timeout-fn)
      (tf-mr-reply 1)
      (tf-mr-failed "逾時")
      (should (equal tf-mr-notices (list (list server tf-mr-cancel (list :id (+ 4 stage)))))))))

(ert-deftest tf-mr-cancel-reading ()
  "取消任一筆讀取後，即使取消通知失敗也不能留下掛鉤。"
  (dotimes (stage 3)
    (tf-mr
      (let ((job (traceforge-maven-requests-read #'tf-mr-receive)))
        (dolist (reply (seq-take (list tf-mr-projects tf-mr-settings) stage)) (tf-mr-reply reply))
        (cl-letf (((symbol-function 'jsonrpc-notify) (lambda (&rest _) (error "送出失敗"))))
          (traceforge-maven-requests-cancel job))
        (tf-mr-reply tf-mr-runtime)
        (should-not tf-mr-results)
        (should-not traceforge-java-lsp-state-hook)
        (should (= (1+ stage) (length tf-mr-calls)))))))

(ert-deftest tf-mr-error ()
  "送出失敗及服務回報錯誤均交付原因且不接續。"
  (tf-mr
    (cl-letf (((symbol-function 'jsonrpc-async-request) (lambda (&rest _) (error "握手中斷"))))
      (traceforge-maven-requests-read #'tf-mr-receive))
    (tf-mr-failed "握手中斷"))
  (tf-mr
    (traceforge-maven-requests-read #'tf-mr-receive)
    (tf-mr-reply '(:code -32001 :message "workspace error") nil :error-fn)
    (tf-mr-reply tf-mr-projects)
    (tf-mr-failed)
    (should (= 1 (length tf-mr-calls)))))

(ert-deftest tf-mr-reentry ()
  "同步回覆早於傳回識別碼，遲到及重複回覆均不得覆蓋下一步。"
  (tf-mr
    (let ((send (symbol-function 'jsonrpc-async-request)))
      (cl-letf (((symbol-function 'jsonrpc-async-request)
                 (lambda (&rest args)
                   (prog1 (apply send args)
                     (when (= 1 (length tf-mr-calls)) (tf-mr-reply tf-mr-projects))))))
        (let ((job (traceforge-maven-requests-read #'tf-mr-receive)))
          (should (= 2 (length tf-mr-calls)))
          (tf-mr-reply nil (cadr tf-mr-calls) :timeout-fn)
          (tf-mr-reply tf-mr-projects (cadr tf-mr-calls))
          (should (= 2 (length tf-mr-calls)))
          (traceforge-maven-requests-cancel job)
          (should (equal tf-mr-notices (list (list server tf-mr-cancel '(:id 2)))))
          (should-not tf-mr-results))))))

(ert-deftest tf-mr-callback-error ()
  "最後的回呼出錯時，已解除掛鉤且不會再次交付。"
  (tf-mr
    (let ((called 0) (before kill-buffer-hook))
      (traceforge-maven-requests-read (lambda (&rest _) (cl-incf called) (error "接收者失敗")))
      (tf-mr-reply tf-mr-projects)
      (tf-mr-reply tf-mr-settings)
      (tf-mr-reply tf-mr-runtime)
      (tf-mr-reply tf-mr-runtime)
      (should (= 1 called))
      (should (equal before kill-buffer-hook))
      (should-not traceforge-java-lsp-state-hook))))

(defun tf-mr-run ()
  "在 Windows 原生視窗執行 Maven 建置請求測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-mr-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-mr-run 95)
