;;; traceforge-maven-requests.el --- Maven 建置請求 -*- lexical-binding: t; -*-

(require 'traceforge-java-lsp)
(require 'traceforge-maven-paths)

(defvar traceforge-maven-requests--read-timeout 15 "每筆查詢與等待歸屬恢復的秒數。")
(defvar traceforge-maven-requests--build-timeout 600 "增量建置時限秒數。")

(cl-defstruct (traceforge-maven-model (:constructor traceforge-maven-requests--model))
  "已核對的唯讀執行模型。"
  buffer file context projects paths)

(cl-defstruct (traceforge-maven-job (:constructor traceforge-maven-requests--job))
  "一項獨立的查詢或建置。CALLBACK 清空後不再接受訊號。"
  (key (make-symbol "maven")) model previous allowed callback state leave
  token id waiting timer projects settings)

(defconst traceforge-maven-requests--local-hooks
  '(kill-buffer-hook change-major-mode-hook after-set-visited-file-name-hook)
  "來源文件失效時的掛鉤。")

(defun traceforge-maven-requests--server (job)
  "取得 JOB 綁定的服務。"
  (plist-get (traceforge-maven-model-context (traceforge-maven-job-model job)) :server))

(defun traceforge-maven-requests--unwait (job)
  "撤回 JOB 等候歸屬恢復的時限與後續動作。"
  (when-let* ((timer (traceforge-maven-job-timer job))) (cancel-timer timer))
  (setf (traceforge-maven-job-timer job) nil
        (traceforge-maven-job-waiting job) nil))

(defun traceforge-maven-requests--detach (job)
  "解除 JOB 本身的監聽，並在可能時撤回尚未回覆的要求。"
  (let ((buffer (traceforge-maven-model-buffer (traceforge-maven-job-model job)))
        (server (traceforge-maven-requests--server job))
        (id (traceforge-maven-job-id job)))
    (setf (traceforge-maven-job-callback job) nil
          (traceforge-maven-job-token job) nil
          (traceforge-maven-job-id job) nil)
    (traceforge-maven-requests--unwait job)
    (remove-hook 'traceforge-java-lsp-state-hook (traceforge-maven-job-state job))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (dolist (hook traceforge-maven-requests--local-hooks)
          (remove-hook hook (traceforge-maven-job-leave job) t))))
    (condition-case err
        (when (and id (jsonrpc-running-p server))
          (jsonrpc-notify server :$/cancelRequest (list :id id)))
      ((error quit) (message "通知取消 Maven 要求失敗。%s" (error-message-string err))))))

(defun traceforge-maven-requests-cancel (job)
  "取消 JOB，不再交付結果。"
  (when (traceforge-maven-job-callback job) (traceforge-maven-requests--detach job)))

(defun traceforge-maven-requests--finish (job reason)
  "解除 JOB 後只交付一次模型或 REASON。"
  (when-let* ((callback (traceforge-maven-job-callback job)))
    (traceforge-maven-requests--detach job)
    (condition-case err
        (funcall callback (unless reason (traceforge-maven-job-model job)) reason)
      ((error quit) (message "接收 Maven 建置結果失敗。%s" (error-message-string err))))))

(defun traceforge-maven-requests--same (model context)
  "核對 MODEL 是否仍可用於本分頁和 CONTEXT。"
  (let ((original (traceforge-maven-model-context model)))
    (unless (and (eq (traceforge-maven-model-buffer model) (current-buffer))
                 (equal (traceforge-maven-model-file model) buffer-file-name)
                 (eq major-mode 'java-mode)
                 (eq (plist-get original :server) (plist-get context :server))
                 (eq (plist-get original :round) (plist-get context :round)))
      (user-error "Maven 文件、服務或同步輪次已變更"))))

(defun traceforge-maven-requests--permit (job)
  "只有 JOB 是建置或建置後查詢時才核對額外許可。"
  (when (traceforge-maven-job-previous job)
    (let ((allowed (traceforge-maven-job-allowed job)))
      (unless (and (functionp allowed) (funcall allowed))
        (user-error "Maven 建置許可已失效")))))

(defun traceforge-maven-requests--wait (job reason)
  "JOB 已有回覆但因 REASON 尚不能繼續，時限自第一次等待起算。"
  (unless (traceforge-maven-job-timer job)
    (setf (traceforge-maven-job-timer job)
          (run-at-time traceforge-maven-requests--read-timeout nil
                       (lambda ()
                         (when (traceforge-maven-job-waiting job)
                           (traceforge-maven-requests--finish job reason)))))))

(defun traceforge-maven-requests--advance (job)
  "在原分頁服務與輪次有效時，接續 JOB 等待交付的回覆。"
  (let ((context (traceforge-java-lsp-maven-context))
        (next (traceforge-maven-job-waiting job)))
    (cond
     ((not context) (user-error "檔案已不在 Maven 服務中"))
     ((stringp context) (when next (traceforge-maven-requests--wait job context)))
     (t
      (traceforge-maven-requests--same (traceforge-maven-job-model job) context)
      (when next
        (traceforge-maven-requests--unwait job)
        (traceforge-maven-requests--permit job)
        (funcall next))))))

(defun traceforge-maven-requests--check (job)
  "從任意分頁處理 JOB 的狀態通知，不改變焦點。"
  (when (traceforge-maven-job-callback job)
    (condition-case err
        (with-current-buffer (traceforge-maven-model-buffer (traceforge-maven-job-model job))
          (traceforge-maven-requests--advance job))
      ((error quit) (traceforge-maven-requests--finish job (error-message-string err))))))

(defun traceforge-maven-requests--receive (job token next)
  "只接收 JOB 當次 TOKEN 的一次回覆。NEXT 為成功處理函式或錯誤說明。"
  (when (eq token (traceforge-maven-job-token job))
    (setf (traceforge-maven-job-token job) nil
          (traceforge-maven-job-id job) nil)
    (if (stringp next)
        (traceforge-maven-requests--finish job next)
      (setf (traceforge-maven-job-waiting job) next)
      (traceforge-maven-requests--check job))))

(defun traceforge-maven-requests--send (job packet receive)
  "為 JOB 傳送 PACKET，成功時交給 RECEIVE。同步回覆不得覆蓋下一步識別碼。"
  (traceforge-maven-requests--permit job)
  (let* ((token (make-symbol "request"))
         (method (car packet))
         (build (eq method :java/buildProjects))
         (timeout (if build traceforge-maven-requests--build-timeout traceforge-maven-requests--read-timeout)))
    (setf (traceforge-maven-job-token job) token)
    (let ((request
           (jsonrpc-async-request
            (traceforge-maven-requests--server job) method (cdr packet)
            :success-fn (lambda (raw)
                          (traceforge-maven-requests--receive job token (lambda () (funcall receive raw))))
            :error-fn (lambda (reason)
                        (traceforge-maven-requests--receive job token (format "Maven 要求失敗。%s" reason)))
            :timeout timeout
            :timeout-fn (lambda ()
                          (when (eq token (traceforge-maven-job-token job))
                            (traceforge-maven-requests--finish
                             job (if build "Maven 建置逾時" "Maven 查詢逾時")))))))
      (when (eq token (traceforge-maven-job-token job))
        (setf (traceforge-maven-job-id job) (car request))))))

(defun traceforge-maven-requests--resolve (job runtime)
  "用 RUNTIME 與 JOB 先前查得的資料核對執行路徑。"
  (let* ((model (traceforge-maven-job-model job))
         (context (traceforge-maven-model-context model))
         (target (list :file (traceforge-maven-model-file model) :root (plist-get context :root)
                       :repository (traceforge-maven-option-repository (plist-get context :option))))
         (projects (traceforge-maven-job-projects job))
         (data (list :projects projects :settings (traceforge-maven-job-settings job) :runtime runtime))
         (paths (traceforge-maven-paths-resolve target data))
         (previous (traceforge-maven-job-previous job)))
    (when (and previous
               (not (and (equal paths (traceforge-maven-model-paths previous))
                         (seq-set-equal-p projects (traceforge-maven-model-projects previous) #'equal))))
      (user-error "Maven 模組或執行路徑已變更，請重新執行"))
    (setf (traceforge-maven-model-projects model) projects
          (traceforge-maven-model-paths model) paths)
    (traceforge-maven-requests--finish job nil)))

(defun traceforge-maven-requests--query (job command receive)
  "以 JOB 的服務要求執行 COMMAND，將回覆交給 RECEIVE。"
  (traceforge-maven-requests--send job (cons :workspace/executeCommand command) receive))

(defun traceforge-maven-requests--settings (job projects)
  "取得 JOB 的 PROJECTS 後，依序查詢來源輸出位置與執行路徑。"
  (unless (and (vectorp projects) (> (length projects) 0) (seq-every-p #'stringp projects))
    (user-error "未取得有效的 Maven 模組清單"))
  (setf (traceforge-maven-job-projects job) projects)
  (let* ((uri (eglot-path-to-uri buffer-file-name :truenamep t))
         (keys ["org.eclipse.jdt.ls.core.classpathEntries" "org.eclipse.jdt.ls.core.outputPath"])
         (settings (list :command "java.project.getSettings" :arguments (vector uri keys)))
         (runtime (list :command "java.project.getClasspaths"
                        :arguments (vector uri (json-serialize '(:scope "runtime"))))))
    (traceforge-maven-requests--query
     job settings
     (lambda (result)
       (setf (traceforge-maven-job-settings job) result)
       (traceforge-maven-requests--query
        job runtime (lambda (paths) (traceforge-maven-requests--resolve job paths)))))))

(defun traceforge-maven-requests--projects (job)
  "向 JOB 的服務索取 Java 模組清單。"
  (traceforge-maven-requests--query
   job '(:command "java.project.getAll" :arguments [])
   (lambda (projects) (traceforge-maven-requests--settings job projects))))

(defun traceforge-maven-requests--build (job)
  "要求 JOB 原模型已核對的模組增量建置，成功時重新讀取模型。"
  (let* ((previous (traceforge-maven-job-previous job))
         (modules (plist-get (traceforge-maven-model-paths previous) :modules))
         (ids (mapcar (lambda (dir) (list :uri (eglot-path-to-uri dir :truenamep t))) modules))
         (params (list :identifiers (vconcat ids) :isFullBuild :json-false)))
    (unless ids (user-error "Maven 模型缺少建置模組"))
    (traceforge-maven-requests--send
     job (cons :java/buildProjects params)
     (lambda (code)
       (cond ((eq code 1) (traceforge-maven-requests--projects job))
             ((eq code 2) (user-error "Maven 建置有錯誤，請一併檢查測試來源"))
             (t (user-error "Maven 建置未成功，回覆 %s" code)))))))

(defun traceforge-maven-requests--watch (job)
  "只監聽 JOB 所屬文件及 Java 狀態。"
  (let ((state (lambda () (traceforge-maven-requests--check job)))
        (leave (lambda () (traceforge-maven-requests--finish job "Maven 來源文件已變更或關閉"))))
    (setf (traceforge-maven-job-state job) state
          (traceforge-maven-job-leave job) leave)
    (add-hook 'traceforge-java-lsp-state-hook state)
    (dolist (hook traceforge-maven-requests--local-hooks)
      (add-hook hook leave nil t))))

(defun traceforge-maven-requests--start (previous allowed callback)
  "依 PREVIOUS 決定查詢或建置。ALLOWED 核對許可，CALLBACK 接收結果。"
  (let* ((model (traceforge-maven-requests--model :buffer (current-buffer) :file buffer-file-name))
         (job (traceforge-maven-requests--job :model model :previous previous :allowed allowed :callback callback)))
    (condition-case err
        (let ((context (traceforge-java-lsp-maven-context)))
          (unless context (user-error "請先載入 Maven 專案"))
          (when (stringp context) (user-error "%s" context))
          (setf (traceforge-maven-model-context model) context)
          (when previous (traceforge-maven-requests--same previous context))
          (traceforge-maven-requests--watch job)
          (if previous (traceforge-maven-requests--build job)
            (traceforge-maven-requests--projects job)))
      ((error quit) (traceforge-maven-requests--finish job (error-message-string err))))
    job))

(defun traceforge-maven-requests-read (callback)
  "非同步讀取目前文件的 Maven 模型，交付 CALLBACK。"
  (traceforge-maven-requests--start nil nil callback))

(defun traceforge-maven-requests-build (model allowed callback)
  "在 ALLOWED 核准下增量建置 MODEL，將重新核對的結果交給 CALLBACK。"
  (traceforge-maven-requests--start (or model 'invalid) allowed callback))

(provide 'traceforge-maven-requests)
;;; traceforge-maven-requests.el ends here
