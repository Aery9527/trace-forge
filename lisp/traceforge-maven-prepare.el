;;; traceforge-maven-prepare.el --- Maven 執行準備 -*- lexical-binding: t; -*-

(require 'traceforge-java-lsp)
(require 'traceforge-java-workspace)
(require 'traceforge-maven-requests)
(require 'traceforge-run-java)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(cl-defstruct (traceforge-maven-preparation (:constructor traceforge-maven-prepare--new))
  "一份執行準備。每次委派前更換 STEP，CANCEL 只撤回該步驟。"
  buffer file root session main context permit model ask callback step cancel watch)

(cl-defstruct (traceforge-maven-permit (:constructor traceforge-maven-prepare--permit))
  "一次核准的環境、模組與 POM 摘要。"
  session server option modules poms)

(defvar traceforge-maven-prepare--active nil "本工作台唯一正在準備的工作。")
(defvar traceforge-maven-prepare--approved nil "最近一次確認的 Maven 執行許可。")
(defconst traceforge-maven-prepare--pom "pom.xml" "核對許可的專案設定。")
(defconst traceforge-maven-prepare--limit (* 4 1024 1024) "每份 POM 的最大位元組數。")
(defconst traceforge-maven-prepare--max-line 32766 "保留結尾零之後可使用的 UTF-16 碼元數。")
(defconst traceforge-maven-prepare--changed "Maven 模組或 POM 已變更，請重新執行" "許可範圍改變。")
(defconst traceforge-maven-prepare--stale "Maven 服務或同步輪次已變更，請重新執行" "模型已失效。")
(defconst traceforge-maven-prepare--leave "Maven 來源文件已變更或關閉" "文件已失效。")
(defconst traceforge-maven-prepare--events
  '(kill-buffer-hook change-major-mode-hook after-set-visited-file-name-hook) "詢問期間的文件事件。")

(defun traceforge-maven-prepare--file (path)
  "確認 PATH 是可讀的一般檔案。"
  (unless (and (file-regular-p path) (file-readable-p path))
    (user-error "找不到或無法讀取 Maven 執行所需的檔案 %s" path)))

(defun traceforge-maven-prepare--saved (dirs)
  "拒絕 DIRS 範圍內有未儲存變更的 POM，包含不同大小寫的分頁。"
  (dolist (buffer (buffer-list))
    (when-let* ((file (buffer-file-name buffer))
                ((buffer-modified-p buffer))
                (path (downcase (subst-char-in-string ?\\ ?/ file)))
                ((equal (file-name-nondirectory path) traceforge-maven-prepare--pom))
                ((gethash (file-name-directory path) dirs)))
      (user-error "請先儲存 %s" file))))

(defun traceforge-maven-prepare--digest (file)
  "核對 FILE 型別與大小，按原始位元組計算摘要。"
  (traceforge-maven-prepare--file file)
  (when (file-symlink-p file) (user-error "不支援以符號連結提供 %s" file))
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (let ((format-alist nil) (after-insert-file-functions nil))
      (insert-file-contents-literally file nil 0 (1+ traceforge-maven-prepare--limit)))
    (when (> (buffer-size) traceforge-maven-prepare--limit)
      (user-error "Maven 設定檔超過 4 MiB %s" file))
    (secure-hash 'sha256 (current-buffer))))

(defun traceforge-maven-prepare--folders (root modules)
  "從已核對的 MODULES 向上列出到 ROOT 的目錄。值為 t 表示必須存在 POM。"
  (let ((dirs (make-hash-table :test #'equal))
        (base (downcase (file-name-as-directory root))))
    (puthash base t dirs)
    (dolist (module modules)
      (let ((folder (file-name-as-directory module)))
        (unless (string-prefix-p base folder) (user-error "模組不在工作台內 %s" module))
        (puthash folder t dirs)
        (while (and (not (equal folder base)) (setq folder (file-name-parent-directory folder))
                    (not (gethash folder dirs)))
          (puthash folder 'optional dirs))))
    dirs))

(defun traceforge-maven-prepare--poms (root modules initial)
  "取得 ROOT 內 MODULES 各層 POM 的穩定摘要清單，INITIAL 表示首次讀取。"
  (let ((dirs (traceforge-maven-prepare--folders root modules)) results)
    (when initial (traceforge-maven-prepare--saved dirs))
    (dolist (dir (sort (hash-table-keys dirs) #'string<))
      (let ((file (expand-file-name traceforge-maven-prepare--pom dir)))
        (when (or (eq t (gethash dir dirs)) (file-exists-p file) (file-symlink-p file))
          (push (cons file (traceforge-maven-prepare--digest file)) results))))
    results))

(defun traceforge-maven-prepare--snapshot (job model initial)
  "依 JOB 和 MODEL 取得許可範圍。INITIAL 表示詢問前首次快照。"
  (let* ((context (traceforge-maven-model-context model))
         (paths (traceforge-maven-model-paths model))
         (modules (sort (delete-dups (mapcar #'downcase (plist-get paths :modules))) #'string<)))
    (traceforge-maven-prepare--permit
     :session (traceforge-maven-preparation-session job)
     :server (plist-get context :server) :option (plist-get context :option)
     :modules modules :poms (traceforge-maven-prepare--poms
                             (traceforge-maven-preparation-root job) modules initial))))

(defun traceforge-maven-prepare--owner-p (permit)
  "判斷 PERMIT 是否與前次核准的許可同屬一個信任期間、連線及選項。"
  (let ((prior traceforge-maven-prepare--approved))
    (and prior
         (eq (traceforge-maven-permit-session permit) (traceforge-maven-permit-session prior))
         (eq (traceforge-maven-permit-server permit) (traceforge-maven-permit-server prior))
         (eq (traceforge-maven-permit-option permit) (traceforge-maven-permit-option prior)))))

(defun traceforge-maven-prepare--trusted-p (root session)
  "查詢 ROOT 的信任選擇。發現撤權時只清除 SESSION 的許可，保留失敗回呼。"
  (let ((trusted (eq 'trusted (car (traceforge-trust-choice root)))))
    (when (and (not trusted) traceforge-maven-prepare--approved
               (eq session (traceforge-maven-permit-session traceforge-maven-prepare--approved)))
      (setq traceforge-maven-prepare--approved nil))
    trusted))

(defun traceforge-maven-prepare--origin (job)
  "在 JOB 的原分頁核對檔名、模式與專案信任。"
  (let ((root (traceforge-maven-preparation-root job))
        (session (traceforge-maven-preparation-session job)))
    (unless (and (eq major-mode 'java-mode) buffer-file-name
                 (equal buffer-file-name (traceforge-maven-preparation-file job)))
      (user-error "%s" traceforge-maven-prepare--leave))
    (unless (and root session (equal root (traceforge-workbench-root))
                 (eq session (traceforge-trust-ui-session))
                 (traceforge-maven-prepare--trusted-p root session))
      (user-error "請先信任目前的 Maven 專案"))))

(defun traceforge-maven-prepare--trust (job)
  "確認 JOB 原分頁、信任與匯入許可。"
  (traceforge-maven-prepare--origin job)
  (let ((option (plist-get (traceforge-maven-preparation-context job) :option)))
    (unless (traceforge-java-workspace-maven-allowed-p option)
      (user-error "Maven 匯入許可已失效"))))

(defun traceforge-maven-prepare--disk (job)
  "核對 JOB 當初顯示的內容仍與磁碟一致。"
  (let ((permit (traceforge-maven-preparation-permit job)))
    (unless (equal (traceforge-maven-permit-poms permit)
                   (traceforge-maven-prepare--poms (traceforge-maven-preparation-root job)
                                                   (traceforge-maven-permit-modules permit) nil))
      (user-error "%s" traceforge-maven-prepare--changed))))

(defun traceforge-maven-prepare--allowed (job)
  "在原文件核對 JOB 的執行許可。同步中不要求取得建置資料。"
  (and (eq job traceforge-maven-prepare--active)
       (eq traceforge-maven-prepare--approved (traceforge-maven-preparation-permit job))
       (condition-case nil
           (progn (traceforge-maven-prepare--trust job) (traceforge-maven-prepare--disk job) t)
         ((error quit) nil))))

(defun traceforge-maven-prepare--context ()
  "取得可用的建置資料，有阻擋原因時立即回報。"
  (let ((context (traceforge-java-lsp-maven-context)))
    (unless context (user-error "請先載入 Maven 專案"))
    (when (stringp context) (user-error "%s" context))
    context))

(defun traceforge-maven-prepare--match (job context &optional fresh)
  "核對 CONTEXT 與 JOB 同屬一次連線。只在 FRESH 時要求新輪次，否則必須同輪。"
  (let ((old (traceforge-maven-preparation-context job)))
    (unless (and (eq (plist-get old :server) (plist-get context :server))
                 (eq (plist-get old :option) (plist-get context :option))
                 (plist-get context :round)
                 (eq (not fresh) (eq (plist-get old :round) (plist-get context :round))))
      (user-error "%s" traceforge-maven-prepare--stale))))

(defun traceforge-maven-prepare--model (job model)
  "核對 MODEL 仍然適用於 JOB。"
  (traceforge-maven-prepare--trust job)
  (traceforge-maven-prepare--match job (traceforge-maven-prepare--context))
  (traceforge-maven-prepare--match job (traceforge-maven-model-context model))
  (unless (and (eq (current-buffer) (traceforge-maven-model-buffer model))
               (equal buffer-file-name (traceforge-maven-model-file model)))
    (user-error "%s" traceforge-maven-prepare--leave)))

(defun traceforge-maven-prepare--unwatch (job)
  "移除 JOB 詢問期間的監聽。"
  (let ((watch (traceforge-maven-preparation-watch job))
        (buffer (traceforge-maven-preparation-buffer job)))
    (when watch
      (setf (traceforge-maven-preparation-watch job) nil)
      (remove-hook 'traceforge-java-lsp-state-hook (car watch))
      (remove-hook 'traceforge-trust-ui-session-hook (car watch)))
    (when (and watch (buffer-live-p buffer))
      (with-current-buffer buffer
        (dolist (hook traceforge-maven-prepare--events)
          (remove-hook hook (cdr watch) t))))))

(defun traceforge-maven-prepare--withdraw (action)
  "執行已解除註冊的取消或關窗函式 ACTION。"
  (when action
    (condition-case err (funcall action)
      ((error quit) (message "取消 Maven 操作失敗。%s" (error-message-string err))))))

(defun traceforge-maven-prepare--finish (job config reason)
  "先解除 JOB，再交付 CONFIG 與 REASON。兩者皆 nil 表示主動取消。"
  (when-let* ((callback (traceforge-maven-preparation-callback job)))
    (setf (traceforge-maven-preparation-callback job) nil
          (traceforge-maven-preparation-step job) nil)
    (traceforge-maven-prepare--unwatch job)
    (when (eq job traceforge-maven-prepare--active) (setq traceforge-maven-prepare--active nil))
    (traceforge-maven-prepare--withdraw (traceforge-maven-preparation-cancel job))
    (setf (traceforge-maven-preparation-cancel job) nil)
    (condition-case err
        (and (or config reason) (funcall callback config reason))
      ((error quit) (message "接收 Maven 執行設定失敗。%s" (error-message-string err))))))

(defun traceforge-maven-prepare-cancel (job)
  "取消本模組回傳的 JOB，完成或取消後不再處理。"
  (traceforge-maven-prepare--finish job nil nil))

(defun traceforge-maven-prepare-reset ()
  "清除本次信任期間的建置許可並取消進行中的工作，不回呼。"
  (setq traceforge-maven-prepare--approved nil)
  (when traceforge-maven-prepare--active
    (traceforge-maven-prepare-cancel traceforge-maven-prepare--active)))

(defun traceforge-maven-prepare--continue (job action data)
  "回到 JOB 的原分頁，交給 ACTION 處理 DATA。任何錯誤都結束此次工作。"
  (when (traceforge-maven-preparation-callback job)
    (condition-case err
        (with-current-buffer (traceforge-maven-preparation-buffer job)
          (funcall action job data))
      ((error quit) (traceforge-maven-prepare--finish job nil (error-message-string err))))))

(defun traceforge-maven-prepare--request (job begin next)
  "委派 JOB 給 BEGIN，收到答覆再呼叫 NEXT。同步答覆不覆蓋下一步的取消函式。"
  (let ((step (make-symbol "step")) replied cancel)
    (setf (traceforge-maven-preparation-step job) step)
    (setq cancel
          (funcall begin
                   (lambda (data reason)
                     (when (eq step (traceforge-maven-preparation-step job))
                       (setq replied t)
                       (setf (traceforge-maven-preparation-step job) nil
                             (traceforge-maven-preparation-cancel job) nil)
                       (traceforge-maven-prepare--unwatch job)
                       (if reason (traceforge-maven-prepare--finish job nil reason)
                         (traceforge-maven-prepare--continue job next data))))))
    (unless replied
      (if (eq step (traceforge-maven-preparation-step job))
          (setf (traceforge-maven-preparation-cancel job) cancel)
        (traceforge-maven-prepare--withdraw cancel)))))

(defun traceforge-maven-prepare--prompt-valid (job _)
  "確認 JOB 的詢問仍可繼續，暫時重新核對歸屬時保留視窗。"
  (traceforge-maven-prepare--trust job)
  (let ((context (traceforge-java-lsp-maven-context)))
    (unless (stringp context) (traceforge-maven-prepare--match job context))))

(defun traceforge-maven-prepare--watch (job)
  "在詢問期間監看 JOB 的服務與來源文件。"
  (let ((state (lambda ()
                 (when (traceforge-maven-preparation-watch job)
                   (traceforge-maven-prepare--continue job #'traceforge-maven-prepare--prompt-valid nil))))
        (leave (lambda () (traceforge-maven-prepare--finish job nil traceforge-maven-prepare--leave))))
    (setf (traceforge-maven-preparation-watch job) (cons state leave))
    (add-hook 'traceforge-java-lsp-state-hook state)
    (add-hook 'traceforge-trust-ui-session-hook state)
    (dolist (hook traceforge-maven-prepare--events) (add-hook hook leave nil t))))

(defun traceforge-maven-prepare--utf16 (field)
  "計算 FIELD 的 UTF-16 碼元數，加入兩側雙引號。"
  (when (or (string-search "\"" field) (string-suffix-p "\\" field))
    (user-error "無法組合 Maven 啟動參數"))
  (+ 2 (length field) (seq-count (lambda (c) (> c #xffff)) field)))

(defun traceforge-maven-prepare--check-length (program arguments)
  "依啟動器的引號與空格規則核對 PROGRAM 和 ARGUMENTS。"
  (let ((total (traceforge-maven-prepare--utf16 program)))
    (dolist (field arguments)
      (cl-incf total (1+ (traceforge-maven-prepare--utf16 field))))
    (when (> total traceforge-maven-prepare--max-line)
      (user-error "Maven 執行命令列過長，請縮短專案或儲存庫路徑"))))

(defun traceforge-maven-prepare--artifacts (job)
  "檢查 JOB 核准的執行檔、輸出、相依套件與主類別檔。"
  (let* ((paths (traceforge-maven-model-paths (traceforge-maven-preparation-model job)))
         (class (plist-get (traceforge-maven-preparation-main job) :class))
         (binary (concat (subst-char-in-string ?. ?/ class) ".class")))
    (traceforge-maven-prepare--file (plist-get (traceforge-maven-preparation-context job) :java))
    (dolist (path (plist-get paths :classpath))
      (cond ((string-suffix-p ".jar" path t) (traceforge-maven-prepare--file path))
            ((not (file-directory-p path)) (user-error "找不到 Maven 輸出目錄 %s" path))))
    (traceforge-maven-prepare--file (expand-file-name binary (plist-get paths :output)))))

(defun traceforge-maven-prepare--validate (job)
  "啟動前重新核對 JOB 的許可、服務、輪次及產物，失效即報錯。"
  (unless (and (buffer-live-p (traceforge-maven-preparation-buffer job))
               (eq (traceforge-maven-preparation-permit job) traceforge-maven-prepare--approved))
    (user-error "Maven 執行許可已失效"))
  (with-current-buffer (traceforge-maven-preparation-buffer job)
    (traceforge-maven-prepare--model job (traceforge-maven-preparation-model job))
    (traceforge-maven-prepare--disk job)
    (traceforge-maven-prepare--artifacts job))
  t)

(defun traceforge-maven-prepare--ready (job model)
  "以 JOB 的主類別及建置重查所得 MODEL 交付執行設定。"
  (setf (traceforge-maven-preparation-model job) model)
  (traceforge-maven-prepare--validate job)
  (let* ((main (traceforge-maven-preparation-main job))
         (program (plist-get (traceforge-maven-preparation-context job) :java))
         (class (plist-get main :class))
         (paths (plist-get (traceforge-maven-model-paths model) :classpath))
         (classpath (subst-char-in-string ?/ ?\\ (string-join paths ";")))
         (args (traceforge-run-java-command classpath class)))
    (traceforge-run-java-check-encoding class "主類別")
    (traceforge-run-java-check-encoding classpath "類別路徑")
    (traceforge-maven-prepare--check-length program args)
    (traceforge-maven-prepare--finish
     job (list :name (plist-get main :name) :program program :arguments args
               :directory (traceforge-maven-preparation-root job)
               :validate (lambda () (traceforge-maven-prepare--validate job)))
     nil)))

(defun traceforge-maven-prepare--build (job model)
  "只建置同步後仍符合 JOB 執行許可與主類別位置的 MODEL。"
  (traceforge-maven-prepare--model job model)
  (unless (equal (traceforge-maven-preparation-permit job)
                 (traceforge-maven-prepare--snapshot job model nil))
    (user-error "%s" traceforge-maven-prepare--changed))
  (let ((main (traceforge-maven-preparation-main job))
        (paths (traceforge-maven-model-paths model)))
    (unless (string-equal-ignore-case (directory-file-name (plist-get main :source))
                                     (plist-get paths :source))
      (user-error "主類別的來源根與 Maven 模型不符")))
  (traceforge-maven-prepare--request
   job (lambda (reply)
         (let ((task (traceforge-maven-requests-build
                      model (lambda () (traceforge-maven-prepare--allowed job)) reply)))
           (lambda () (traceforge-maven-requests-cancel task))))
   #'traceforge-maven-prepare--ready))

(defun traceforge-maven-prepare--read (reply)
  "讀取目前模型，將結果交給 REPLY，回傳撤回函式。"
  (let ((task (traceforge-maven-requests-read reply)))
    (lambda () (traceforge-maven-requests-cancel task))))

(defun traceforge-maven-prepare--synced (job context)
  "確認 CONTEXT 是 JOB 的新同步輪次，再讀取模型。"
  (traceforge-maven-prepare--trust job)
  (traceforge-maven-prepare--match job context t)
  (setf (traceforge-maven-preparation-context job) context)
  (traceforge-maven-prepare--match job (traceforge-maven-prepare--context))
  (traceforge-maven-prepare--request
   job #'traceforge-maven-prepare--read #'traceforge-maven-prepare--build))

(defun traceforge-maven-prepare--sync (job accepted)
  "依 ACCEPTED 決定是否為 JOB 保存許可並要求一次同步。"
  (unless accepted (user-error "已取消 Maven 執行"))
  (traceforge-maven-prepare--prompt-valid job nil)
  (traceforge-maven-prepare--disk job)
  (setq traceforge-maven-prepare--approved (traceforge-maven-preparation-permit job))
  (traceforge-maven-prepare--request
   job (lambda (reply)
         (let ((task (traceforge-java-lsp-maven-sync
                      (lambda () (traceforge-maven-prepare--allowed job)) reply)))
           (lambda () (traceforge-java-lsp-maven-cancel task))))
   #'traceforge-maven-prepare--synced))

(defun traceforge-maven-prepare--confirm (job model)
  "核對 MODEL 與 JOB，必要時透過呼叫端取得許可。"
  (traceforge-maven-prepare--model job model)
  (let* ((permit (traceforge-maven-prepare--snapshot job model t))
         (same (traceforge-maven-prepare--owner-p permit))
         (info (list :root (traceforge-maven-preparation-root job)
                     :java (plist-get (traceforge-maven-preparation-context job) :java)
                     :changed same)))
    (setf (traceforge-maven-preparation-permit job) permit)
    (if (and same (equal permit traceforge-maven-prepare--approved))
        (traceforge-maven-prepare--sync job t)
      (traceforge-maven-prepare--watch job)
      (traceforge-maven-prepare--request
       job (lambda (reply)
             (funcall (traceforge-maven-preparation-ask job) info
                      (lambda (accepted) (funcall reply accepted nil))))
       #'traceforge-maven-prepare--sync))))

(defun traceforge-maven-prepare--begin (job _)
  "確認 JOB 來自已儲存的受信任文件，在任何非同步步驟前取得主類別。"
  (when traceforge-maven-prepare--active (user-error "正在準備 Maven 執行"))
  (setq traceforge-maven-prepare--active job)
  (traceforge-maven-prepare--origin job)
  (when (buffer-modified-p) (user-error "請先儲存 Java 文件"))
  (setf (traceforge-maven-preparation-context job) (traceforge-maven-prepare--context))
  (traceforge-maven-prepare--trust job)
  (setf (traceforge-maven-preparation-main job)
        (traceforge-run-java-main (traceforge-maven-preparation-root job) buffer-file-name))
  (traceforge-maven-prepare--request
   job #'traceforge-maven-prepare--read #'traceforge-maven-prepare--confirm))

(defun traceforge-maven-prepare-start (ask callback)
  "先儲存全部檔案並確認信任後，在已納入的 Java 分頁要求 Maven 執行設定。
ASK 接受許可資訊和答覆函式，回傳關窗函式。CALLBACK 收到設定與 nil 或 nil
與原因，可能在本函式返回前發生。回傳可取消的工作。"
  (let ((job (traceforge-maven-prepare--new
              :buffer (current-buffer) :file buffer-file-name :root (traceforge-workbench-root)
              :session (traceforge-trust-ui-session) :ask ask :callback callback)))
    (traceforge-maven-prepare--continue job #'traceforge-maven-prepare--begin nil)
    job))

(provide 'traceforge-maven-prepare)
;;; traceforge-maven-prepare.el ends here
