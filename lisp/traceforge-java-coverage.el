;;; traceforge-java-coverage.el --- 核對純 Java 來源目錄 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-java-lsp)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-text-search)
(require 'traceforge-edit-targets)

(defconst traceforge-java-coverage--timeout 30 "從開始核對到交還操作的秒數上限。")
(defconst traceforge-java-coverage--interval 0.25 "重新查詢來源目錄前的最短等待秒數。")

(cl-defstruct traceforge-coverage
  "本次來源目錄檢查的操作、接收者、等待階段、期限及候選文件。"
  scope source name callback phase cancel timer deadline files missing waiting)

(defvar traceforge-java-coverage--active nil "目前正在核對的工作。")

(defun traceforge-java-coverage--at-p (job phase)
  "判斷 JOB 是否仍等候 PHASE 的結果。"
  (and (eq job traceforge-java-coverage--active) (eq phase (traceforge-coverage-phase job))))

(defun traceforge-java-coverage--notify (job reason)
  "在原分頁仍存活時切回該緩衝區，交付 JOB 的 REASON。"
  (let ((source (traceforge-coverage-source job))
        (callback (traceforge-coverage-callback job)))
    (condition-case err
        (with-current-buffer (if (buffer-live-p source) source (current-buffer))
          (funcall callback reason))
      ((error quit) (message "處理來源目錄核對結果失敗。%s" (error-message-string err))))))

(defun traceforge-java-coverage--end (job reason)
  "結束 JOB。REASON 為 nil 時交還操作，為 cancel 時靜默釋放，否則回報失敗。"
  (when (eq job traceforge-java-coverage--active)
    (setq traceforge-java-coverage--active nil)
    (remove-hook 'post-command-hook #'traceforge-java-coverage--check)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-java-coverage--stop)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-java-coverage--trust)
    (when-let* ((timer (traceforge-coverage-timer job))) (cancel-timer timer))
    (when-let* ((cancel (traceforge-coverage-cancel job))) (funcall cancel))
    (when reason (traceforge-edit-targets-release (traceforge-coverage-scope job)))
    (unless (eq reason 'cancel) (traceforge-java-coverage--notify job reason))))

(defun traceforge-java-coverage--stop ()
  "工作台即將停用，趁分頁仍存在時清理。"
  (when-let* ((job traceforge-java-coverage--active))
    (traceforge-java-coverage--end job "工作台已停用")))

(defun traceforge-java-coverage--trust ()
  "原先的信任期間已結束。"
  (when-let* ((job traceforge-java-coverage--active))
    (traceforge-java-coverage--end job "專案信任狀態已改變")))

(defun traceforge-java-coverage--timeout-message (job)
  "列出 JOB 逾時時仍未涵蓋的文件。"
  (concat "核對 Java 來源目錄逾時。" (string-join (traceforge-coverage-missing job) "、")))

(defun traceforge-java-coverage--expired (job)
  "結束已到期的 JOB。"
  (traceforge-java-coverage--end job (traceforge-java-coverage--timeout-message job)))

(defun traceforge-java-coverage--verify (job)
  "核對 JOB 的期限、來源與已準備的目標。"
  (when (>= (float-time) (traceforge-coverage-deadline job))
    (user-error "%s" (traceforge-java-coverage--timeout-message job)))
  (traceforge-edit-targets-verify (traceforge-coverage-scope job)))

(defun traceforge-java-coverage--run (job phase action)
  "只在 JOB 仍等待 PHASE 時處理 ACTION，失敗時回報一次。"
  (when (traceforge-java-coverage--at-p job phase)
    (condition-case err
        (with-current-buffer (traceforge-coverage-source job) (funcall action))
      ((error quit) (traceforge-java-coverage--end job (error-message-string err))))))

(defun traceforge-java-coverage--check ()
  "命令後立即檢查來源。"
  (when-let* ((job traceforge-java-coverage--active))
    (traceforge-java-coverage--run job (traceforge-coverage-phase job)
                                    (lambda () (traceforge-java-coverage--verify job)))))

(defun traceforge-java-coverage--roots (raw)
  "檢查 RAW 的來源目錄，僅保留工作台內的本機目錄。"
  (let ((paths (and (plistp raw) (plist-get raw :org.eclipse.jdt.ls.core.sourcePaths)))
        (root (traceforge-workbench-root)))
    (unless (vectorp paths) (user-error "Java 來源目錄回覆格式無效"))
    (cl-loop for path across paths
             for dir = (traceforge-trust-directory path)
             when (string-prefix-p root dir t) collect dir)))

(defun traceforge-java-coverage--draft (tab name)
  "在 TAB 的草稿全文找 NAME，符合時回傳檔名。"
  (with-current-buffer tab
    (when (and buffer-file-name (buffer-modified-p)
               (string-suffix-p ".java" buffer-file-name t)
               (string-prefix-p (traceforge-workbench-root) buffer-file-name t))
      (save-match-data
        (save-excursion
          (save-restriction
            (widen)
            (goto-char (point-min))
            (let ((case-fold-search nil))
              (and (search-forward name nil t) buffer-file-name))))))))

(defun traceforge-java-coverage--files (result name)
  "確認搜尋 RESULT 完整，與含 NAME 的草稿取聯集。"
  (cond ((plist-get result :problem)
         (user-error "Java 文件搜尋失敗。%s" (or (plist-get result :message) "")))
        ((plist-get result :truncated) (user-error "Java 文件搜尋超過上限，結果已截斷"))
        ((not (zerop (plist-get result :skipped))) (user-error "Java 文件搜尋有略過的命中行")))
  (let ((files (mapcar #'traceforge-text-row-file (plist-get result :rows))))
    (dolist (tab (traceforge-workbench-tabs))
      (when-let* ((path (traceforge-java-coverage--draft tab name))) (push path files)))
    (sort (delete-dups files) #'string<)))

(defun traceforge-java-coverage--missing (files roots)
  "列出 FILES 中不在任何 ROOTS 內的文件。"
  (cl-remove-if (lambda (file) (seq-some (lambda (dir) (string-prefix-p dir file t)) roots))
                files))

(defun traceforge-java-coverage--again (job)
  "等待 JOB 的原服務更新來源目錄，再從原分頁重查。"
  (setf (traceforge-coverage-phase job) 'delay)
  (let* ((resume (lambda ()
                   (traceforge-java-coverage--run
                    job 'delay (lambda ()
                                 (setf (traceforge-coverage-cancel job) nil)
                                 (traceforge-java-coverage--query job)))))
         (timer (run-at-time traceforge-java-coverage--interval nil resume)))
    (setf (traceforge-coverage-cancel job) (lambda () (cancel-timer timer)))))

(defun traceforge-java-coverage--prepared (job reason)
  "收到 JOB 的準備結果，先交付準備失敗的 REASON。"
  (when reason (user-error "%s" reason))
  (traceforge-java-coverage--verify job)
  (traceforge-java-coverage--again job))

(defun traceforge-java-coverage--prepare (job file)
  "只為 JOB 準備第一份尚未涵蓋的 FILE。"
  (setf (traceforge-coverage-phase job) 'prepare
        (traceforge-coverage-waiting job) file)
  (traceforge-edit-targets-prepare
   (traceforge-coverage-scope job) (list file)
   (lambda (_tabs reason)
     (traceforge-java-coverage--run
      job 'prepare (lambda () (traceforge-java-coverage--prepared job reason))))))

(defun traceforge-java-coverage--advance (job roots)
  "依最新 ROOTS 核對 JOB 的全部候選文件。"
  (let ((missing (traceforge-java-coverage--missing (traceforge-coverage-files job) roots)))
    (setf (traceforge-coverage-missing job) missing)
    (traceforge-java-coverage--verify job)
    (cond ((not missing) (traceforge-java-coverage--end job nil))
          ((member (traceforge-coverage-waiting job) missing)
           (traceforge-java-coverage--again job))
          (t (traceforge-java-coverage--prepare job (car missing))))))

(defun traceforge-java-coverage--found (job roots result)
  "合併 JOB 的搜尋結果 RESULT，對照 ROOTS。"
  (setf (traceforge-coverage-cancel job) nil
        (traceforge-coverage-files job)
        (traceforge-java-coverage--files result (traceforge-coverage-name job)))
  (traceforge-java-coverage--advance job roots))

(defun traceforge-java-coverage--search (job roots)
  "為 JOB 搜尋工作台內可能需要加入 ROOTS 的文件。"
  (setf (traceforge-coverage-phase job) 'search)
  (let* ((request (make-traceforge-text-request
                   :directory (traceforge-workbench-root) :query (traceforge-coverage-name job)
                   :case-sensitive t :word t :mask "*.java" :no-ignore t :first-line t
                   :limit 50000 :byte-limit (* 16 1024 1024)))
         (receive (lambda (result)
                    (traceforge-java-coverage--run
                     job 'search (lambda () (traceforge-java-coverage--found job roots result)))))
         (search (traceforge-text-search-start request receive)))
    (setf (traceforge-coverage-cancel job) (lambda () (traceforge-text-search-cancel search)))))

(defun traceforge-java-coverage--reply (job raw reason)
  "處理 JOB 的來源目錄回覆 RAW 或失敗 REASON。"
  (setf (traceforge-coverage-cancel job) nil)
  (when reason
    (user-error "%s" (or (and (stringp reason) reason)
                          (and (plistp reason) (plist-get reason :message))
                          "無法查詢 Java 來源目錄")))
  (let ((roots (traceforge-java-coverage--roots raw)))
    (traceforge-java-coverage--verify job)
    (cond ((member-ignore-case (traceforge-workbench-root) roots)
           (traceforge-java-coverage--end job nil))
          ((traceforge-coverage-waiting job) (traceforge-java-coverage--advance job roots))
          (t (traceforge-java-coverage--search job roots)))))

(defun traceforge-java-coverage--query (job)
  "在 JOB 的原分頁查詢來源目錄並觀察失效。"
  (traceforge-java-coverage--verify job)
  (setf (traceforge-coverage-phase job) 'roots)
  (let* ((receive (lambda (raw _coding reason)
                    (traceforge-java-coverage--run
                     job 'roots (lambda () (traceforge-java-coverage--reply job raw reason)))))
         (lost (lambda () (when (traceforge-java-coverage--at-p job 'roots)
                            (traceforge-java-coverage--end job "來源目錄查詢已失效"))))
         (sent (traceforge-lsp-query-java-roots #'traceforge-lsp-server receive)))
    (when (traceforge-java-coverage--at-p job 'roots)
      (setf (traceforge-coverage-cancel job)
            (or (and sent (traceforge-lsp-query-watch receive lost))
                (user-error "無法追蹤來源目錄查詢"))))))

(defun traceforge-java-coverage-start (scope name callback)
  "核對 SCOPE 內可能含舊名稱 NAME 的來源目錄，再以 CALLBACK 通知失敗原因或 nil。"
  (unless (and (functionp callback) (stringp name) (not (string-empty-p name))
               (not (string-match-p "[\r\n\0]" name)))
    (user-error "請提供單行舊名稱與完成函式"))
  (traceforge-edit-targets-verify scope)
  (unless (and (eq (current-buffer) (window-buffer)) (eq major-mode 'java-mode)
               (not (traceforge-java-lsp-import-status)))
    (user-error "請從純 Java 專案的原分頁核對來源目錄"))
  (when traceforge-java-coverage--active (user-error "仍在核對 Java 來源目錄"))
  (let ((job (make-traceforge-coverage
              :scope scope :source (current-buffer) :name name :callback callback
              :deadline (+ (float-time) traceforge-java-coverage--timeout))))
    (setq traceforge-java-coverage--active job)
    (add-hook 'post-command-hook #'traceforge-java-coverage--check)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-java-coverage--stop -99)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-java-coverage--trust -99)
    (traceforge-java-coverage--run
     job nil (lambda ()
               (setf (traceforge-coverage-timer job)
                     (run-at-time traceforge-java-coverage--timeout nil
                                  #'traceforge-java-coverage--expired job))
               (traceforge-java-coverage--query job)))))

(defun traceforge-java-coverage-cancel (scope)
  "取消正在核對的 SCOPE，不通知接收者。"
  (when-let* ((job traceforge-java-coverage--active)
              ((eq scope (traceforge-coverage-scope job))))
    (traceforge-java-coverage--end job 'cancel)
    t))

(provide 'traceforge-java-coverage)
;;; traceforge-java-coverage.el ends here
