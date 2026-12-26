;;; traceforge-run.el --- Run 工具窗與執行控制 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'traceforge-actions)
(require 'traceforge-editing)
(require 'traceforge-popup)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-run-directory nil "工作台提供的 Lisp 原始碼目錄。")
(defvar traceforge-run-cache-directory nil "啟動時已驗證的快取絕對路徑，nil 表示只用原始碼。")
(defvar traceforge-run-mode)
(defvar traceforge-find-window-occurrence-function nil)
(declare-function traceforge-find-window-rerun-here "traceforge-find-window" ())
(declare-function traceforge-run-go-configuration "traceforge-run-go" (root file))
(declare-function traceforge-test-go-select "traceforge-test-go" ())
(declare-function traceforge-test-go-label "traceforge-test-go" (choice))
(declare-function traceforge-test-go-preview "traceforge-test-go" (root choice))
(declare-function traceforge-test-go-configuration "traceforge-test-go" (root choice))
(declare-function traceforge-test-go-position "traceforge-test-go" (full-name))
(declare-function traceforge-test-python-select "traceforge-test-python" ())
(declare-function traceforge-test-python-label "traceforge-test-python" (choice))
(declare-function traceforge-test-python-preview "traceforge-test-python" (root choice directory))
(declare-function traceforge-test-python-configuration "traceforge-test-python" (root choice directory))
(declare-function traceforge-test-python-position "traceforge-test-python" (name))
(declare-function traceforge-tests-previous-failure "traceforge-tests" (left))
(declare-function traceforge-tests-next-failure "traceforge-tests" (left))
(declare-function traceforge-test-tab-prepare "traceforge-test-tab" (config source notify))
(declare-function traceforge-test-tab-start "traceforge-test-tab" (owner))
(declare-function traceforge-test-tab-stop "traceforge-test-tab" (owner))
(declare-function traceforge-test-tab-panes "traceforge-test-tab" (owner))
(declare-function traceforge-run-java-configuration "traceforge-run-java" (root file))
(declare-function traceforge-run-python-configuration "traceforge-run-python" (root file))
(declare-function traceforge-run-console-prepare "traceforge-run-console" (config source))
(declare-function traceforge-run-console-start "traceforge-run-console" (request callback))
(declare-function traceforge-run-console-stop "traceforge-run-console" ())
(declare-function traceforge-run-console-live-p "traceforge-run-console" ())
(declare-function traceforge-run-view-empty "traceforge-run-view" (notify))
(declare-function traceforge-run-view-attach "traceforge-run-view" (name notify))
(declare-function traceforge-run-view-refresh "traceforge-run-view" ())

(declare-function traceforge-java-lsp-maven-context "traceforge-java-lsp" ())
(declare-function traceforge-java-lsp-gradle-context "traceforge-java-lsp" ())
(declare-function traceforge-java-lsp-gradle-acquire "traceforge-java-lsp" (context))
(declare-function traceforge-java-lsp-gradle-held-p "traceforge-java-lsp" (token))
(declare-function traceforge-java-lsp-gradle-release "traceforge-java-lsp" (token))
(declare-function traceforge-java-workspace-option "traceforge-java-workspace" ())
(declare-function traceforge-java-workspace-allowed-p "traceforge-java-workspace" (option))
(declare-function traceforge-run-gradle-configuration "traceforge-run-gradle" (context file check))
(declare-function traceforge-maven-confirm-run "traceforge-maven" (info reply))
(declare-function traceforge-maven-prepare-start "traceforge-maven-prepare" (ask callback))
(declare-function traceforge-maven-prepare-cancel "traceforge-maven-prepare" (job))
(declare-function traceforge-maven-prepare-reset "traceforge-maven-prepare" ())

(cl-defstruct (traceforge-run-plan (:constructor traceforge-run--plan))
  "一次執行要求。MAVEN 保存來源分頁與服務，GRADLE 保存來源分頁與核准的選項。"
  root token file choice source maven gradle job timer remove-progress)

(defvar traceforge-run--preparing nil "準備中的 Maven 執行要求或等待確認的 Gradle 執行要求。")
(defvar traceforge-run--gradle-permit nil "本次信任期間允許執行的 Gradle 選項。")
(defconst traceforge-run--wait 0.2 "其他視窗仍在操作時重查的間隔秒數。")
(defconst traceforge-run--stop-id "Stop" "停止程序或取消準備的動作。")
(defconst traceforge-run--preparation "正在準備 Maven 執行" "準備期間的固定提示。")
(defconst traceforge-run--building "正在同步並建置 Maven" "等待同步與建置的提示。")
(defconst traceforge-run--changed "Java 分頁或服務已變更，請重新執行" "預檢後可能已變更專案。")


(defconst traceforge-run--id "ActivateRunToolWindow" "下方工具窗識別碼。")
(defvar traceforge-run--registered nil "本模式已登記的動作，最後登記者在前。")
(defvar traceforge-run--buffer nil "目前的執行分頁或操作提示。")
(defvar traceforge-run--file nil "目前分頁的檔案，空窗時為 nil。")
(defvar-local traceforge-run--test-root nil "測試程序緩衝區所屬的專案根目錄。")
(defvar-local traceforge-run--name nil "這個執行分頁的完整名稱。")
(defvar-local traceforge-run--cleanup nil "這個執行分頁在程序停止後須呼叫的清理函式。")
(defvar traceforge-run--last nil "本次信任期間上次成功啟動的檔案。")
(defvar traceforge-run--choice nil "上次成功啟動的測試選擇，其他執行項目為 nil。")
(defvar traceforge-run--token nil "執行記憶所屬的信任期間。")
(defvar traceforge-run--pending nil "確認後要繼續的操作。")
(defvar traceforge-run--frame nil "目前的確認窗。")
(defvar traceforge-run--timer nil "程序於確認期間結束時，在通知外繼續操作的計時器。")
(defvar traceforge-run--busy nil "目前操作尚未完成，禁止重入。")

(defun traceforge-run--load (feature entry &optional cache)
  "載入 FEATURE 並確認 ENTRY 的來源。CACHE 為選定的位元組碼目錄，預設使用安裝原始碼。"
  (unless (and (stringp traceforge-run-directory) (file-name-absolute-p traceforge-run-directory))
    (user-error "未指定執行模組來源目錄"))
  (let* ((native-comp-jit-compilation nil)
         (file (expand-file-name (concat (symbol-name feature) (if cache ".elc" ".el"))
                                 (or cache traceforge-run-directory))))
    (unless (file-regular-p file) (user-error "找不到執行模組 %s" file))
    (require feature file)
    (unless (file-equal-p file (symbol-file entry 'defun))
      (user-error "執行模組來源不符 %s" file))))

(defconst traceforge-run--test-modules
  '((traceforge-test-go-events . traceforge-test-go-events-create)
    (traceforge-tests . traceforge-tests-attach))
  "依載入順序列出必須使用同一來源的測試模組與入口。")

(defun traceforge-run--bytes (file)
  "讀取 FILE 的原始位元組，保留編碼與換行。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(defun traceforge-run--cached-p (module)
  "確認 MODULE 的快取位元組碼可讀且原始碼仍與編譯時相同。"
  (let* ((name (concat (symbol-name (car module)) ".el"))
         (copy (expand-file-name name traceforge-run-cache-directory))
         (compiled (concat copy "c")))
    (and (file-regular-p compiled) (file-readable-p compiled)
         (equal (traceforge-run--bytes copy)
                (traceforge-run--bytes (expand-file-name name traceforge-run-directory))))))

(defconst traceforge-run--origin-error "測試模組來源不一致，請重新啟動 TraceForge"
  "無法沿用測試模組來源時的處理提示。")

(defun traceforge-run--test-origin (module cache)
  "核對 MODULE 的入口來自安裝目錄或 CACHE，尚未載入則回傳 nil。"
  (when (featurep (car module))
    (let ((file (symbol-file (cdr module) 'defun))
          (name (concat (symbol-name (car module)) ".el")))
      (cond ((and file (file-equal-p file (expand-file-name name traceforge-run-directory))) 'source)
            ((and file cache (file-equal-p file (expand-file-name (concat name "c") cache))) 'compiled)
            (t (user-error "%s" traceforge-run--origin-error))))))

(defun traceforge-run--test-cache (origins cache)
  "依兩個模組的 ORIGINS 選擇 CACHE 或原始碼，禁止使用不同來源。"
  (cond
   ((and (memq 'source origins) (memq 'compiled origins))
    (user-error "%s" traceforge-run--origin-error))
   ((memq 'source origins) nil)
   ((not (memq nil origins)) cache)
   ((and cache (condition-case nil
                   (seq-every-p #'traceforge-run--cached-p traceforge-run--test-modules)
                 (file-error nil)))
    cache)
   ((memq 'compiled origins) (user-error "%s" traceforge-run--origin-error))))

(defun traceforge-run--load-tests ()
  "以同一來源依序載入測試事件和結果樹。"
  (let* ((cache (and (stringp traceforge-run-cache-directory)
                     (file-name-absolute-p traceforge-run-cache-directory)
                     traceforge-run-cache-directory))
         (origins (mapcar (lambda (item) (traceforge-run--test-origin item cache))
                          traceforge-run--test-modules))
         (chosen (traceforge-run--test-cache origins cache)))
    (dolist (item traceforge-run--test-modules)
      (unless (featurep (car item))
        (traceforge-run--load (car item) (cdr item) chosen)))))

(defun traceforge-run--python-p (file)
  "FILE 是否為 Python 檔案。"
  (and (stringp file) (string-suffix-p ".py" file t)))

(defun traceforge-run--load-selection (python)
  "依 PYTHON 選擇 Python 或 Go，先核對執行模組，再載入測試設定。"
  (if python
      (progn
        (traceforge-run--load 'traceforge-run-python 'traceforge-run-python-configuration)
        (traceforge-run--load 'traceforge-test-python 'traceforge-test-python-select))
    (traceforge-run--load 'traceforge-run-go 'traceforge-run-go-context)
    (traceforge-run--load 'traceforge-test-go 'traceforge-test-go-select)))

(defun traceforge-run--test-name ()
  "依右鍵操作的分頁和游標組名，不預檢工具或啟動程序。"
  (let ((python (traceforge-run--python-p buffer-file-name)))
    (when (if python (eq major-mode 'python-mode)
            (and buffer-file-name (string-suffix-p "_test.go" buffer-file-name)))
      (traceforge-run--load-selection python)
      (ignore-error user-error
        (if python
            (when-let* ((choice (traceforge-test-python-select)))
              (traceforge-test-python-label choice))
          (traceforge-test-go-label (traceforge-test-go-select)))))))

(defun traceforge-run--running ()
  "目前分頁是否仍在執行。"
  (and traceforge-run--file (buffer-live-p traceforge-run--buffer)
       (with-current-buffer traceforge-run--buffer (traceforge-run-console-live-p))))

(defun traceforge-run--finish-plan (plan)
  "只有 PLAN 仍是目前工作時才解除，並移除該工作的進度。"
  (when (eq plan traceforge-run--preparing)
    (setq traceforge-run--preparing nil)
    (when-let* ((remove (traceforge-run-plan-remove-progress plan))) (funcall remove))
    t))

(defun traceforge-run--withdraw ()
  "先解除目前的建置要求，再撤回在途工作，保留舊程序。"
  (when-let* ((plan traceforge-run--preparing))
    (traceforge-run--finish-plan plan)
    (when-let* ((timer (traceforge-run-plan-timer plan))) (cancel-timer timer))
    (when-let* ((job (traceforge-run-plan-job plan)))
      (save-current-buffer
        (if (traceforge-run-plan-gradle plan) (funcall job) (traceforge-maven-prepare-cancel job))))))

(defun traceforge-run--reset-permit ()
  "清除本次信任期間的許可，不因此載入建置模組。"
  (setq traceforge-run--gradle-permit nil)
  (when (featurep 'traceforge-maven-prepare) (traceforge-maven-prepare-reset)))

(defun traceforge-run--owns-p (token)
  "判斷 TOKEN 是否屬於目前或準備中的執行工作。"
  (and token (or (eq token traceforge-run--token)
                 (and traceforge-run--preparing (eq token (traceforge-run-plan-token traceforge-run--preparing))))))


(defun traceforge-run--cancel ()
  "先清除待辦操作，避免關窗時把撤回當成使用者回應。"
  (let ((frame traceforge-run--frame))
    (setq traceforge-run--pending nil traceforge-run--frame nil)
    (when traceforge-run--timer (cancel-timer traceforge-run--timer))
    (setq traceforge-run--timer nil)
    ;; 還原彈窗焦點可能切換緩衝區，後續刪除掛鉤仍須在原分頁執行。
    (when frame (save-current-buffer (traceforge-popup-close frame)))))

(defun traceforge-run--killed ()
  "外部刪除分頁時撤回確認，不遺失上次執行的記憶。"
  (when (eq traceforge-run--buffer (current-buffer))
    (setq traceforge-run--buffer nil traceforge-run--file nil)
    (traceforge-run--withdraw)
    (traceforge-run--cancel)))

(defun traceforge-run--close ()
  "關閉本工具的內容，保留最後成功啟動的檔案。"
  (traceforge-run--withdraw)
  (traceforge-run--cancel)
  (let ((old traceforge-run--buffer))
    (setq traceforge-run--buffer nil traceforge-run--file nil)
    (unwind-protect
        (traceforge-workbench-hide-bottom traceforge-run--id)
      (when (buffer-live-p old) (kill-buffer old)))))

(defun traceforge-run--clear ()
  "撤銷本次信任期間所有執行內容。"
  (traceforge-run--withdraw)
  (traceforge-run--reset-permit)
  (setq traceforge-run--last nil traceforge-run--choice nil traceforge-run--token nil)
  (traceforge-run--close))

(defun traceforge-run--recheck ()
  "工作台切換信任期間時立即清理，包含尚未啟動的工作。"
  (let ((current (traceforge-trust-ui-session))
        (pending (and traceforge-run--preparing (traceforge-run-plan-token traceforge-run--preparing))))
    (cond
     ((or (and traceforge-run--token (not (eq current traceforge-run--token)))
          (and pending (not (eq current pending))))
      (traceforge-run--clear))
     ((not (or pending traceforge-run--token)) (traceforge-run--reset-permit)))))

(defun traceforge-run--authorized-p (root token)
  "檢查 ROOT、信任期間 TOKEN 與目前儲存的選擇是否仍允許執行。"
  (and traceforge-run-mode root token
       (equal root (traceforge-workbench-root))
       (eq token (traceforge-trust-ui-session))
       (eq 'trusted (car (traceforge-trust-choice root)))))

(defun traceforge-run--authorize (root token)
  "只允許操作開始時的專案 ROOT 和信任期間 TOKEN。"
  (unless (traceforge-run--authorized-p root token)
    ;; 首次建置失敗後還沒有分頁，但可能已核准建置。不可重設其他工作正在使用的許可。
    (cond
     ((traceforge-run--owns-p token) (traceforge-run--clear))
     ((not traceforge-run--preparing) (traceforge-run--reset-permit)))
    (user-error "請先信任目前專案再執行程式")))

(defun traceforge-run--continue (owner action)
  "確認 OWNER 仍是本次執行分頁，在結束通知之外呼叫 ACTION。"
  (setq traceforge-run--timer nil)
  (when (and (eq owner traceforge-run--buffer) (buffer-live-p owner))
    (condition-case err
        (funcall action)
      ((error quit) (message "無法繼續執行。%s" (error-message-string err))))))

(defun traceforge-run--clean ()
  "程序停止後釋放本分頁的產物，重複通知不重複清理。"
  (when-let* ((cleanup traceforge-run--cleanup))
    (setq traceforge-run--cleanup nil)
    (funcall cleanup)))

(defun traceforge-run--ended (owner)
  "清理通知所屬的 OWNER，只為目前分頁更新介面及安排續行。"
  (when (buffer-live-p owner)
    (with-current-buffer owner
      (unless traceforge-run--test-root (traceforge-run--clean))))
  (when (and (eq owner traceforge-run--buffer) (buffer-live-p owner))
    (with-current-buffer owner
      (unless traceforge-run--test-root (traceforge-run-view-refresh)))
    (when-let* ((action traceforge-run--pending))
      (traceforge-run--cancel)
      (setq traceforge-run--timer (run-at-time 0 nil #'traceforge-run--continue owner action)))))

(defun traceforge-run--reply (action accepted)
  "只對目前的 ACTION 處理 ACCEPTED 回應。"
  (when (eq action traceforge-run--pending)
    (setq traceforge-run--pending nil traceforge-run--frame nil)
    (when accepted (funcall action))))

(defconst traceforge-run--label-width 16 "確認窗內的名稱欄數上限。")

(defun traceforge-run--short (name)
  "將 NAME 限制在確認窗的可用欄數內。"
  (truncate-string-to-width name traceforge-run--label-width nil nil "…"))

(defun traceforge-run--item (file)
  "Go 主程式以套件目錄識別，測試與其他程式使用 FILE 完整路徑。"
  (if (and (string-suffix-p ".go" file) (not (string-suffix-p "_test.go" file)))
      (file-name-directory file)
    file))

(defun traceforge-run--same-item (plan)
  "核對 PLAN 是否重啟目前的同一執行項目，測試名稱須區分大小寫。"
  (let ((choice (traceforge-run-plan-choice plan)))
    (and (eq (null choice) (null traceforge-run--choice))
         (equal (plist-get choice :test) (plist-get traceforge-run--choice :test))
         (string-equal-ignore-case (traceforge-run--item traceforge-run--file)
                                   (traceforge-run--item (traceforge-run-plan-file plan))))))

(defun traceforge-run--relative (file)
  "在同名項目間用專案相對路徑識別 FILE。"
  (let* ((item (traceforge-run--item file))
         (path (file-relative-name item (traceforge-workbench-root))))
    (if (directory-name-p item)
        (concat "go build " (directory-file-name path))
      path)))

(defun traceforge-run--names (target)
  "取得目前分頁及 TARGET 的簡短名稱。TARGET 為檔案與名稱配對，未替換時為 nil。"
  (let ((old (buffer-local-value 'traceforge-run--name traceforge-run--buffer))
        (new (cdr target)))
    (when (and target (equal old new))
      (setq old (traceforge-run--relative traceforge-run--file)
            new (traceforge-run--relative (car target))))
    (when (and new (equal (traceforge-run--short old) (traceforge-run--short new)))
      (let* ((diff (compare-strings old nil nil new nil nil))
             (offset (if (integerp diff) (max 0 (- (abs diff) 4)) 0)))
        (setq old (concat "…" (substring old offset))
              new (concat "…" (substring new offset)))))
    (cons (traceforge-run--short old) (and new (traceforge-run--short new)))))

(defun traceforge-run--question (kind target)
  "依 KIND 和 TARGET 建立標題、訊息和按鈕。"
  (pcase-let* ((`(,old . ,new) (traceforge-run--names (and (eq kind 'replace) target)))
               (title (format "Process '%s' Is Running" old)))
    (pcase kind
      ('close (list title (format "Do you want to terminate the process '%s'?" old) "Terminate"))
      ('replace (list title (format "Stop the current process and run '%s'?" new) "Stop and Run"))
      (_ (list title (format "'%s' is not allowed to run in parallel.\nWould you like to stop the running one?" old)
               "Stop and Rerun")))))

(defun traceforge-run--ask (kind target action)
  "依 KIND 詢問是否停止舊程序，確認時才為 TARGET 執行 ACTION。"
  (pcase-let* ((`(,title ,text ,button) (traceforge-run--question kind target))
               (options (list :accept button :cancel "Cancel" :default (if (eq kind 'replace) 'cancel 'accept)
                              :callback (lambda (answer) (traceforge-run--reply action answer))))
               (frame nil))
    (setq traceforge-run--pending action)
    (unwind-protect
        (progn
          (setq frame (traceforge-popup-confirm title text options))
          (if (eq traceforge-run--pending action)
              (setq traceforge-run--frame frame)
            (traceforge-popup-close frame)))
      (unless frame (setq traceforge-run--pending nil)))))

(defun traceforge-run--stop-process ()
  "停止目前程序，保留分頁。"
  (when (traceforge-run--running)
    (traceforge-run--cancel)
    (with-current-buffer traceforge-run--buffer
      (if traceforge-run--test-root
          (traceforge-test-tab-stop traceforge-run--buffer)
        (traceforge-run-console-stop)
        (traceforge-run--clean)
        (traceforge-run-view-refresh)))))

(defun traceforge-run--cancel-plan (plan)
  "只撤回 PLAN，不得停止目前程序或其他工作。"
  (when (eq plan traceforge-run--preparing)
    (traceforge-run--withdraw)
    (message "%s" (if (traceforge-run-plan-gradle plan) "已取消 Gradle 執行確認" "已取消 Maven 執行準備"))))

(defun traceforge-run-stop ()
  "取消準備中的執行，沒有準備工作時停止目前程序。"
  (interactive)
  (if traceforge-run--preparing
      (traceforge-run--cancel-plan traceforge-run--preparing)
    (traceforge-run--stop-process)))

(defun traceforge-run--occurrence (direction)
  "測試樹可見時依 DIRECTION 巡覽失敗項目，其他情況回傳 nil。"
  (when-let* ((owner traceforge-run--buffer)
              ((buffer-live-p owner))
              ((buffer-local-value 'traceforge-run--test-root owner))
              (left (car (traceforge-test-tab-panes owner)))
              ((get-buffer-window left)))
    (if (< direction 0)
        (traceforge-tests-previous-failure left)
      (traceforge-tests-next-failure left))
    t))

(defun traceforge-run--locate (name)
  "從目前的測試結果回到原檔，依 NAME 查找唯一頂層測試。"
  (let ((root traceforge-run--test-root)
        (file traceforge-run--file)
        (owner (current-buffer)))
    (traceforge-run--authorize root traceforge-run--token)
    (unless (and (eq owner traceforge-run--buffer)
                 (file-in-directory-p file root))
      (user-error "測試來源不在目前專案內"))
    (traceforge-workbench-open file)
    (let ((pos (if (traceforge-run--python-p file)
                   (traceforge-test-python-position name)
                 (traceforge-test-go-position name))))
      (unless (<= (point-min) pos (point-max)) (widen))
      (goto-char pos)
      (deactivate-mark)
      (unless (pos-visible-in-window-p pos) (recenter))
      (run-hooks 'traceforge-workbench-move-hook))))

(defun traceforge-run--notify (event)
  "只處理目前分頁的 EVENT。"
  (when (eq (current-buffer) traceforge-run--buffer)
    (pcase event
      (`(source ,name) (traceforge-run--locate name))
      ('ended (traceforge-run--ended (current-buffer)))
      ('released (traceforge-run--killed))
      ('focus (traceforge-workbench-focus))
      ('hide (traceforge-workbench-hide-bottom traceforge-run--id))
      ('stop (traceforge-run--stop-process))
      ('rerun (traceforge-run-rerun))
      ('close (traceforge-run--withdraw)
              (if (traceforge-run--running)
                  (traceforge-run--ask 'close nil #'traceforge-run--close)
                (traceforge-run--close))))))

(defun traceforge-run--empty ()
  "建立獨立的操作提示，不載入主控台或執行設定。"
  (traceforge-run--load 'traceforge-run-view 'traceforge-run-view-empty)
  (let ((buffer (generate-new-buffer " *Run*")))
    (unwind-protect
        (with-current-buffer buffer
          (traceforge-run-view-empty #'traceforge-run--notify)
          (add-hook 'kill-buffer-hook #'traceforge-run--killed nil t)
          (setq traceforge-run--buffer buffer))
      (unless (eq buffer traceforge-run--buffer) (kill-buffer buffer)))))

(defun traceforge-run--display (owner toggle)
  "顯示 OWNER 的單欄或雙欄內容，TOGGLE 表示可收合已聚焦的窗格。"
  (unless (buffer-live-p owner) (user-error "執行分頁已關閉"))
  (let ((show (if toggle #'traceforge-workbench-toggle-bottom #'traceforge-workbench-show-bottom)))
    (if (buffer-local-value 'traceforge-run--test-root owner)
        (let ((pair (traceforge-test-tab-panes owner)))
          (unless pair (user-error "測試分頁已關閉"))
          (funcall show traceforge-run--id (car pair) (cdr pair)))
      (funcall show traceforge-run--id owner))))

(defun traceforge-run-toggle ()
  "聚焦或收合 Run，沒有結果時顯示提示。"
  (interactive)
  (when traceforge-run--token
    (traceforge-run--authorize (traceforge-workbench-root) traceforge-run--token))
  (unless (buffer-live-p traceforge-run--buffer) (traceforge-run--empty))
  (traceforge-run--display traceforge-run--buffer t))

(defun traceforge-run--configuration (root file)
  "取得 ROOT 內 FILE 的執行設定。"
  (cond
   ((traceforge-run--python-p file)
    (traceforge-run--load 'traceforge-run-python 'traceforge-run-python-configuration)
    (plist-put (traceforge-run-python-configuration root file) :name (file-name-base file)))
   ((and (stringp file) (string-suffix-p ".go" file))
    (traceforge-run--load 'traceforge-run-go 'traceforge-run-go-configuration)
    (traceforge-run-go-configuration root file))
   ((and (stringp file) (string-suffix-p ".java" file))
    (traceforge-run--load 'traceforge-run-java 'traceforge-run-java-configuration)
    (traceforge-run-java-configuration root file))
   (t (user-error "請在編輯區開啟專案內的 Python、Go 或純 Java 檔案"))))

(defun traceforge-run--release (config)
  "釋放尚未交由分頁管理的 CONFIG。"
  (when-let* ((cleanup (plist-get config :cleanup)))
    (funcall cleanup)))

(defun traceforge-run--target (root file)
  "預檢 ROOT 內的 FILE，只保留檔案和顯示名稱。"
  (let ((config (traceforge-run--configuration root file)))
    (unwind-protect
        (cons file (plist-get config :name))
      (traceforge-run--release config))))

(defun traceforge-run--tab (file &optional mode)
  "不分大小寫尋找 FILE 的工作台分頁。指定 MODE 時只接受該主模式。"
  (seq-find (lambda (buffer)
              (with-current-buffer buffer
                (and (or (not mode) (eq major-mode mode)) buffer-file-name
                     (string-equal-ignore-case buffer-file-name file))))
            (traceforge-workbench-tabs)))

(defun traceforge-run--source (file)
  "尋找 FILE 仍開啟的 Java 分頁，允許背景分頁與不同的路徑大小寫。"
  (traceforge-run--tab file 'java-mode))

(defun traceforge-run--maven (root file)
  "只對 ROOT 內已載入的 Maven 文件 FILE 取得來源及服務，不自動匯入。"
  (when (and (stringp file) (string-suffix-p ".java" file))
    (let* ((source (and (featurep 'traceforge-java-lsp) (traceforge-run--source file)))
           (context (and source (with-current-buffer source (traceforge-java-lsp-maven-context)))))
      (cond
       ((stringp context) (user-error "%s" context))
       ((and context (featurep 'traceforge-maven)) (cons source (plist-get context :server)))
       ((or context (file-exists-p (expand-file-name "pom.xml" root)))
        (user-error "專案含 pom.xml，請先開啟 Java 檔案並執行 Load Maven Project，載入完成後再執行。"))))))

(defun traceforge-run--gradle (root file)
  "檢查 ROOT 中 FILE 的 Gradle 連線。沒有載入時依根目錄標記提示下一步。"
  (when (and (stringp file) (string-suffix-p ".java" file))
    (let* ((source (and (featurep 'traceforge-java-lsp) (traceforge-run--source file)))
           (ctx (and source (fboundp 'traceforge-java-lsp-gradle-context)
                     (with-current-buffer source (traceforge-java-lsp-gradle-context)))))
      (cond
       ((equal ctx "Gradle 建置中") (user-error "%s，請先停止目前的執行，再重新執行" ctx))
       ((stringp ctx) (user-error "%s" ctx))
       ((and ctx (featurep 'traceforge-maven)) (cons source (plist-get ctx :option)))
       ((or ctx (file-exists-p (expand-file-name "settings.gradle" root))
            (file-exists-p (expand-file-name "settings.gradle.kts" root)))
        (user-error "請先開啟 Java 檔案並執行 Load Gradle Project，載入完成後再執行"))
       ((or (file-exists-p (expand-file-name "build.gradle" root))
            (file-exists-p (expand-file-name "build.gradle.kts" root)))
        (user-error "請先在專案根建立 settings.gradle，再載入 Gradle 專案"))))))

(defun traceforge-run--same-p (previous current)
  "檢查 PREVIOUS 與 CURRENT 的分頁和建置依據是否仍為原物件。"
  (and (eq (car previous) (car current)) (eq (cdr previous) (cdr current))))

(defun traceforge-run--test-source (file)
  "取得工作台仍開啟的測試分頁 FILE。"
  (or (traceforge-run--tab file) (user-error "請先開啟測試檔案 %s" file)))

(defun traceforge-run--test-target (plan previous)
  "為 PLAN 預檢 PREVIOUS 的選擇，沒有紀錄時依中央游標選取。"
  (let* ((root (traceforge-run-plan-root plan))
         (source (traceforge-run--test-source (traceforge-run-plan-file plan)))
         (file (buffer-file-name source))
         (python (traceforge-run--python-p file)))
    (if (and python (not previous) (not (eq (buffer-local-value 'major-mode source) 'python-mode)))
        (traceforge-run--target root file)
      (traceforge-run--load-selection python)
      (let ((choice (if previous
                        (plist-put (copy-sequence previous) :file file)
                      (with-selected-window (traceforge-workbench-editor-window)
                        (unless (eq source (current-buffer)) (user-error "請在編輯區選擇測試"))
                        (if python (traceforge-test-python-select) (traceforge-test-go-select))))))
        (if (and python (not choice))
            (traceforge-run--target root file)
          (setf (traceforge-run-plan-file plan) file
                (traceforge-run-plan-source plan) source
                (traceforge-run-plan-choice plan) choice)
          (cons file (if python
                         (traceforge-test-python-preview root choice traceforge-run-directory)
                       (traceforge-test-go-preview root choice))))))))

(defun traceforge-run--save (plan)
  "按 PLAN 的信任期間儲存全部文件，再確認原預檢結果仍然適用。"
  (let ((root (traceforge-run-plan-root plan)) (token (traceforge-run-plan-token plan))
        (file (traceforge-run-plan-file plan)))
    (traceforge-run--authorize root token)
    (traceforge-editing-save-all)
    (traceforge-run--authorize root token)
    (when-let* ((source (traceforge-run-plan-source plan)))
      (unless (eq source (traceforge-run--test-source file))
        (user-error "測試分頁已變更，請重新執行")))
    (let ((maven (traceforge-run--maven root file)))
      (unless (and (traceforge-run--same-p (traceforge-run-plan-maven plan) maven)
                   (or maven (traceforge-run--same-p (traceforge-run-plan-gradle plan)
                                                     (traceforge-run--gradle root file))))
        (user-error "%s" traceforge-run--changed)))))

(defun traceforge-run--console (plan config)
  "準備 PLAN 的主控台，未能交付時直接釋放 CONFIG。"
  (let (request)
    (unwind-protect
        (progn
          (traceforge-run--load 'traceforge-run-console 'traceforge-run-console-live-p)
          (traceforge-run--load 'traceforge-run-view 'traceforge-run-view-empty)
          (let ((console (traceforge-run-console-prepare config traceforge-run-directory)))
            (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
            (setq request (list :console console :name (plist-get config :name)
                                :cleanup (plist-get config :cleanup)))))
      (unless request (traceforge-run--release config)))))

(defun traceforge-run--test-request (plan)
  "為 PLAN 準備測試分頁，從準備開始即由分頁負責清理。"
  (traceforge-run--load 'traceforge-run-console 'traceforge-run-console-live-p)
  (traceforge-run--load-tests)
  (traceforge-run--load 'traceforge-test-tab 'traceforge-test-tab-prepare)
  (let* ((root (traceforge-run-plan-root plan))
         (choice (traceforge-run-plan-choice plan))
         (config (if (traceforge-run--python-p (traceforge-run-plan-file plan))
                     (traceforge-test-python-configuration root choice traceforge-run-directory)
                   (traceforge-test-go-configuration root choice)))
         (owner (traceforge-test-tab-prepare config traceforge-run-directory #'traceforge-run--notify)))
    (with-current-buffer owner
      (setq traceforge-run--name (plist-get config :name) traceforge-run--test-root root))
    (list :owner owner)))

(defun traceforge-run--attach (request)
  "在目前分頁啟動 REQUEST，主控台建立後由分頁負責清理。"
  (let ((owner (current-buffer)))
    (traceforge-run-console-start (plist-get request :console)
                                  (lambda (_code _reason) (traceforge-run--ended owner)))
    (setq traceforge-run--name (plist-get request :name)
          traceforge-run--cleanup (plist-get request :cleanup))
    (plist-put request :cleanup nil)
    (add-hook 'kill-buffer-hook #'traceforge-run--clean 90 t)
    (traceforge-run-view-attach traceforge-run--name #'traceforge-run--notify)
    (add-hook 'kill-buffer-hook #'traceforge-run--killed nil t)))

(defun traceforge-run--open (request plan)
  "啟動 PLAN 的 REQUEST，成功顯示後才更新執行記憶。"
  (let* ((old traceforge-run--buffer)
         (file (traceforge-run-plan-file plan))
         (token (traceforge-run-plan-token plan))
         (next (or (plist-get request :owner)
                   (generate-new-buffer (format " *Run: %s*" (plist-get request :name))))))
    (unwind-protect
        (progn
          (if (plist-get request :owner)
              (traceforge-test-tab-start next)
            (with-current-buffer next (traceforge-run--attach request)))
          (traceforge-run--display next nil)
          (traceforge-run--authorize (traceforge-run-plan-root plan) token)
          (setq traceforge-run--buffer next traceforge-run--file file
                traceforge-run--last file traceforge-run--token token
                traceforge-run--choice (traceforge-run-plan-choice plan))
          (when (buffer-live-p old) (kill-buffer old)))
      ;; 測試窗格在還原舊內容後才釋放，避免關閉掛鉤先刪除原視窗。
      (unless (or (eq traceforge-run--buffer next) (plist-get request :owner))
        (when (buffer-live-p next) (kill-buffer next))))))

(defun traceforge-run--restore (root token)
  "啟動失敗時只在 ROOT 仍有 TOKEN 授權時顯示舊結果或操作提示。"
  (when (traceforge-run--authorized-p root token)
    (unless (buffer-live-p traceforge-run--buffer) (traceforge-run--empty))
    (traceforge-run--display traceforge-run--buffer nil)))

(defun traceforge-run--replace (plan request origin)
  "啟動 PLAN 的 REQUEST，失敗時還原結果。儘量保留 ORIGIN 的焦點。"
  (let ((token (traceforge-run-plan-token plan)))
    (unwind-protect
        (condition-case err
            (progn
              (when (plist-get request :owner)
                (traceforge-run--authorize (traceforge-run-plan-root plan) token))
              (traceforge-run--stop-process)
              (traceforge-run--open request plan))
          ((error quit)
           (traceforge-run--restore (traceforge-run-plan-root plan) token)
           (signal (car err) (cdr err))))
      (when-let* ((owner (plist-get request :owner))
                  ((not (eq owner traceforge-run--buffer))) ((buffer-live-p owner)))
        (kill-buffer owner))
      (traceforge-run--release request)
      (if (window-live-p origin)
          (select-window origin)
        (when (traceforge-workbench-editor-window) (traceforge-workbench-focus))))))

(defun traceforge-run--progress (text)
  "在準備提示 TEXT 之後列出當前的取消鍵或動作。"
  (if-let* ((key (car (traceforge-actions-keys traceforge-run--stop-id))))
      (message "%s，按 %s 取消" text (traceforge-actions-key-name key))
    (message "%s，可執行 Stop 取消" text)))

(defun traceforge-run--permission (plan info reply)
  "為 PLAN 顯示 INFO，只有仍在準備同一項目時才答覆 REPLY。"
  (when (eq plan traceforge-run--preparing)
    (traceforge-maven-confirm-run
     info (lambda (accepted)
            (when (eq plan traceforge-run--preparing)
              (when accepted (traceforge-run--progress traceforge-run--building))
              (funcall reply accepted))))))

(defun traceforge-run--ready (plan config)
  "核對 PLAN 的授權、CONFIG 的封包及啟動條件後，才可停止舊程序。"
  (let ((traceforge-run--busy t) (origin (selected-window)))
    (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
    (let ((request (traceforge-run--console plan config)))
      (unless (funcall (plist-get config :validate)) (user-error "Maven 啟動檢查失敗"))
      (when (traceforge-run--finish-plan plan)
        (traceforge-run--replace plan request origin)))))

(defun traceforge-run--resume (plan config)
  "在通知外啟動 PLAN 的 CONFIG，使用者仍在操作彈窗時再等候。"
  (when (eq plan traceforge-run--preparing)
    (setf (traceforge-run-plan-timer plan) nil)
    (condition-case err
        (if (or (active-minibuffer-window)
                (not (eq (selected-frame) (window-frame (traceforge-workbench-editor-window)))))
            (setf (traceforge-run-plan-timer plan)
                  (run-at-time traceforge-run--wait nil #'traceforge-run--resume plan config))
          (traceforge-run--ready plan config))
      ((error quit)
       (traceforge-run--finish-plan plan)
       (message "無法啟動 Maven 程式。%s" (error-message-string err))))))

(defun traceforge-run--prepared (plan config reason)
  "只接收目前 PLAN 的 CONFIG 或失敗原因 REASON。"
  (when (eq plan traceforge-run--preparing)
    (setf (traceforge-run-plan-job plan) nil)
    (if reason
        (progn (traceforge-run--finish-plan plan) (message "%s" reason))
      (setf (traceforge-run-plan-timer plan)
            (run-at-time 0 nil #'traceforge-run--resume plan config)))))

(defun traceforge-run--build (plan)
  "在 PLAN 原分頁發起 Maven 準備。同步答覆與撤回都不得遺留工作。"
  (traceforge-run--load 'traceforge-run-java 'traceforge-run-java-configuration)
  (traceforge-run--load 'traceforge-maven-paths 'traceforge-maven-paths-resolve)
  (traceforge-run--load 'traceforge-maven-requests 'traceforge-maven-requests-read)
  (traceforge-run--load 'traceforge-maven-prepare 'traceforge-maven-prepare-start)
  (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
  (traceforge-run--progress traceforge-run--building)
  (setq traceforge-run--preparing plan)
  (let (answered job)
    (unwind-protect
        (with-current-buffer (car (traceforge-run-plan-maven plan))
          (setf (traceforge-run-plan-remove-progress plan)
                (traceforge-workbench-progress (concat traceforge-run--preparation "…")
                                               (lambda () (traceforge-run--cancel-plan plan))))
          (setq job
                (traceforge-maven-prepare-start
                 (lambda (info reply) (traceforge-run--permission plan info reply))
                 (lambda (config reason)
                   (unless answered
                     (setq answered t)
                     (traceforge-run--prepared plan config reason))))))
      (cond
       (answered nil)
       ((not (eq plan traceforge-run--preparing)) (when job (traceforge-maven-prepare-cancel job)))
       (job (setf (traceforge-run-plan-job plan) job))
       (t (traceforge-run--finish-plan plan))))))

(defun traceforge-run--gradle-context (plan)
  "確認 PLAN 來源未被替換，取得同一份選項的最新建置資料。"
  (pcase-let* ((`(,source . ,option) (traceforge-run-plan-gradle plan))
               (file (traceforge-run-plan-file plan)))
    (traceforge-run--authorize (traceforge-run-plan-root plan) (traceforge-run-plan-token plan))
    (unless (eq source (traceforge-run--source file)) (user-error "%s" traceforge-run--changed))
    (with-current-buffer source
      (when (buffer-modified-p) (user-error "請先儲存 Java 文件"))
      (let ((ctx (traceforge-java-lsp-gradle-context)))
        (when (stringp ctx) (user-error "%s" ctx))
        (unless (and (eq option (plist-get ctx :option))
                     (eq option (traceforge-java-workspace-option))
                     (traceforge-java-workspace-allowed-p option))
          (user-error "%s" traceforge-run--changed))
        ctx))))

(defun traceforge-run--gradle-check (plan lease)
  "在建置與主程式之間核對 PLAN 和 LEASE，失效只交回原因，不中止其他程序。"
  (let ((root (traceforge-run-plan-root plan)) (option (cdr (traceforge-run-plan-gradle plan))))
    (if (and traceforge-run-mode (equal root (traceforge-workbench-root))
             (eq (traceforge-run-plan-token plan) (traceforge-trust-ui-session))
             (eq 'trusted (car (traceforge-trust-choice root)))
             (eq option traceforge-run--gradle-permit)
             (eq option (traceforge-java-workspace-option))
             (traceforge-java-workspace-allowed-p option)
             (traceforge-java-lsp-gradle-held-p lease))
        (progn (traceforge-java-lsp-gradle-release lease) t)
      "Gradle 執行許可或建置令牌已失效，請重新執行")))

(defun traceforge-run--gradle-start (plan ctx)
  "為 PLAN 準備 CTX 的兩階段執行，封包與令牌均取得後才能替換原程序。"
  (let* ((origin (selected-window))
         (lease nil) (denied nil)
         (check (lambda ()
                  (setq denied t)
                  (let ((result (traceforge-run--gradle-check plan lease)))
                    (when (eq result t) (setq denied nil))
                    result)))
         (config (traceforge-run-gradle-configuration ctx (traceforge-run-plan-file plan) check))
         (clean (plist-get config :cleanup)))
    (plist-put config :cleanup
               (lambda ()
                 (when lease (traceforge-java-lsp-gradle-release lease))
                 (when (and denied (eq traceforge-run--gradle-permit (plist-get ctx :option)))
                   (setq traceforge-run--gradle-permit nil))
                 (funcall clean)))
    (let ((request (traceforge-run--console plan config)))
      (unwind-protect
          (setq lease (with-current-buffer (car (traceforge-run-plan-gradle plan))
                        (traceforge-java-lsp-gradle-acquire ctx)))
        (unless lease (traceforge-run--release request)))
      (unless lease (user-error "無法取得 Gradle 建置令牌"))
      (traceforge-run--replace plan request origin))))

(defun traceforge-run--gradle-error (err)
  "在執行確認的呼叫端回報 ERR。"
  (message "無法啟動 Gradle 程式。%s" (error-message-string err)))

(defun traceforge-run--gradle-answer (plan accepted)
  "只在 PLAN 仍等待答覆時依 ACCEPTED 決定是否建置。"
  (when (and (traceforge-run--finish-plan plan) accepted)
    (let ((traceforge-run--busy t))
      (condition-case err
          (let ((ctx (traceforge-run--gradle-context plan)))
            (setq traceforge-run--gradle-permit (plist-get ctx :option))
            (traceforge-run--gradle-start plan ctx))
        ((error quit) (traceforge-run--gradle-error err))))))

(defun traceforge-run--gradle-ask (plan ctx)
  "顯示 CTX 的執行範圍，開窗失敗或同步答覆不得遺留 PLAN。"
  (let ((info (list :root (plist-get ctx :root) :java (plist-get ctx :java)
                    :gradle (plist-get ctx :option))))
    (setq traceforge-run--preparing plan)
    (condition-case err
        (let ((close (with-current-buffer (car (traceforge-run-plan-gradle plan))
                       (traceforge-maven-confirm-run
                        info (lambda (accepted) (traceforge-run--gradle-answer plan accepted))))))
          (if (eq plan traceforge-run--preparing)
              (setf (traceforge-run-plan-job plan) close)
            (funcall close)))
      ((error quit)
       (traceforge-run--finish-plan plan)
       (traceforge-run--gradle-error err)))))

(defun traceforge-run--gradle-build (plan)
  "為 PLAN 核對執行模組和選項，只有同一份許可可直接使用。"
  (traceforge-run--load 'traceforge-run-java 'traceforge-run-java-configuration)
  (traceforge-run--load 'traceforge-run-gradle 'traceforge-run-gradle-configuration)
  (let ((ctx (traceforge-run--gradle-context plan)))
    (if (eq (plist-get ctx :option) traceforge-run--gradle-permit)
        (traceforge-run--gradle-start plan ctx)
      (setq traceforge-run--gradle-permit nil)
      (traceforge-run--gradle-ask plan ctx))))

(defun traceforge-run--launch (plan)
  "儲存後依 PLAN 的建置方式準備執行。"
  (let ((traceforge-run--busy t) (origin (selected-window)))
    (traceforge-run--save plan)
    (cond
     ((traceforge-run-plan-choice plan)
      (traceforge-run--replace plan (traceforge-run--test-request plan) origin))
     ((traceforge-run-plan-maven plan) (traceforge-run--build plan))
     ((traceforge-run-plan-gradle plan) (traceforge-run--gradle-build plan))
     (t
      (let ((config (traceforge-run--configuration (traceforge-run-plan-root plan)
                                                   (traceforge-run-plan-file plan))))
        (traceforge-run--replace plan (traceforge-run--console plan config) origin))))))

(defun traceforge-run--select (file rerun previous)
  "預檢 FILE 與先前測試選擇 PREVIOUS，RERUN 可略過替換確認。"
  (let* ((traceforge-run--busy t)
         (root (traceforge-workbench-root)) (token (traceforge-trust-ui-session)))
    (traceforge-run--authorize root token)
    (let* ((maven (traceforge-run--maven root file))
           (gradle (unless maven (traceforge-run--gradle root file)))
           (plan (traceforge-run--plan :root root :token token :file file :maven maven :gradle gradle))
           (target (cond
                    ((or maven gradle) (cons file (file-name-base file)))
                    ((or (and (stringp file) (string-suffix-p "_test.go" file))
                         (and (traceforge-run--python-p file) (not (eq previous 'script))))
                     (traceforge-run--test-target plan previous))
                    (t (traceforge-run--target root file))))
           (launch (lambda () (traceforge-run--launch plan))))
      (if (and (not rerun) (traceforge-run--running))
          (traceforge-run--ask (if (traceforge-run--same-item plan) 'same 'replace) target launch)
        (funcall launch)))))

(defun traceforge-run--request (file rerun &optional previous)
  "執行 FILE 與測試選擇 PREVIOUS。RERUN 表示重用目前分頁，可直接替換。"
  (cond
   (traceforge-run--preparing
    (traceforge-run--progress (if (traceforge-run-plan-gradle traceforge-run--preparing)
                                  "正在確認 Gradle 執行許可" traceforge-run--preparation)))
   ((not (or traceforge-run--busy traceforge-run--pending traceforge-run--timer))
    (traceforge-run--select file rerun previous))))

(defun traceforge-run--current ()
  "取得中央編輯區的檔案名稱，無檔案時為 nil。"
  (when-let* ((editor (traceforge-workbench-editor-window)))
    (buffer-file-name (window-buffer editor))))

(defun traceforge-run--previous ()
  "回傳上次的測試選擇，以 script 區分已執行過的 Python 腳本和首次執行。"
  (or traceforge-run--choice (and (traceforge-run--python-p traceforge-run--last) 'script)))

(defun traceforge-run-start ()
  "執行上次成功啟動的檔案，首次使用中央編輯區檔案。"
  (interactive)
  (traceforge-run--request (or traceforge-run--last (traceforge-run--current)) nil (traceforge-run--previous)))

(defun traceforge-run-current ()
  "執行目前編輯的檔案。"
  (interactive)
  (traceforge-run--request (traceforge-run--current) nil))

(defun traceforge-run-rerun ()
  "在 Find 工具窗內重查，其他位置重跑目前執行分頁的檔案。"
  (interactive)
  (unless (and (fboundp 'traceforge-find-window-rerun-here)
               (traceforge-find-window-rerun-here))
    (unless (or traceforge-run--file traceforge-run--preparing) (user-error "目前沒有可重跑的分頁"))
    (traceforge-run--request traceforge-run--file t (traceforge-run--previous))))

(defun traceforge-run-rerun-tests ()
  "只重跑目前測試分頁的原始選擇。"
  (interactive)
  (unless (and (buffer-live-p traceforge-run--buffer)
               (buffer-local-value 'traceforge-run--test-root traceforge-run--buffer))
    (user-error "目前沒有可重跑的測試分頁"))
  (traceforge-run--request traceforge-run--file t traceforge-run--choice))

(defconst traceforge-run--actions
  `(("Run" traceforge-run-start "S-<f10>" global)
    ("RunClass" traceforge-run-current "C-S-<f10>" editor)
    ("Rerun" traceforge-run-rerun "C-<f5>" global)
    ("RerunTests" traceforge-run-rerun-tests "M-R" global)
    (,traceforge-run--stop-id traceforge-run-stop "C-<f2>" global)
    (,traceforge-run--id traceforge-run-toggle "M-4" global))
  "執行動作、命令、預設鍵位及情境。")

(defun traceforge-run--shutdown ()
  "跟隨工作台停用本模式。"
  (traceforge-run-mode -1))

(defun traceforge-run--disable ()
  "撤回本模式已登記的項目並清理所有執行狀態。"
  (when (eq traceforge-find-window-occurrence-function #'traceforge-run--occurrence)
    (setq traceforge-find-window-occurrence-function nil))
  (when (eq traceforge-workbench-test-name-function #'traceforge-run--test-name)
    (setq traceforge-workbench-test-name-function nil))
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-run--shutdown)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-run--recheck)
  (remove-hook 'kill-emacs-hook #'traceforge-run--clear)
  (traceforge-run--clear)
  (when (member traceforge-run--id traceforge-run--registered)
    (traceforge-workbench-unregister-bottom traceforge-run--id))
  (while traceforge-run--registered
    (traceforge-actions-unregister (car traceforge-run--registered))
    (pop traceforge-run--registered)))

(defun traceforge-run--enable ()
  "登記動作、工具入口與撤權監聽，失敗時撤銷本次登記。"
  (let (ready)
    (unwind-protect
        (progn
          (pcase-dolist (`(,id ,cmd ,key ,context) traceforge-run--actions)
            (traceforge-actions-register id cmd (list :context context :keys (list key)))
            (push id traceforge-run--registered))
          (traceforge-workbench-register-bottom traceforge-run--id "Run" "\ue768")
          (setq traceforge-workbench-test-name-function #'traceforge-run--test-name
                traceforge-find-window-occurrence-function #'traceforge-run--occurrence)
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-run--shutdown)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-run--recheck)
          (add-hook 'kill-emacs-hook #'traceforge-run--clear)
          (setq ready t))
      (unless ready
        (setq traceforge-run-mode nil)
        (traceforge-run--disable)))))

(define-minor-mode traceforge-run-mode
  "為工作台提供手動執行和 Run 工具窗。"
  :global t :group 'frames
  (if traceforge-run-mode
      (unless traceforge-run--registered (traceforge-run--enable))
    (traceforge-run--disable)))

(provide 'traceforge-run)
;;; traceforge-run.el ends here
