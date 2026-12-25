;;; code-mereology-leaf: lisp/sd-leaf-maven.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-maven)
(require 'traceforge-search)

(defconst tf-mv-sync "ExternalSystem.ProjectRefreshAction" "同步目前的 Maven 變更。")
(defconst tf-mv-all "Maven.SyncIncrementally" "同步所有 Maven 專案。")
(defconst tf-mv-reload "Maven.Reimport" "重新載入 Maven 專案。")
(defconst tf-mv-ids (list tf-mv-sync tf-mv-all tf-mv-reload) "三個全域入口。")
(defconst tf-mv-key "C-S-o" "同步的 Windows 預設鍵。")
(defconst tf-mv-load "Load Maven Project" "載入按鈕。")
(defconst tf-mv-skip "Skip" "略過按鈕。")
(defconst tf-mv-hide "Hide This Notification" "關閉狀態提示。")
(defconst tf-mv-pom "pom.xml" "專案設定檔。")
(defconst tf-mv-main "Main.java" "第一份 Java 來源檔。")
(defconst tf-mv-peer "Peer.java" "同一工作台的另一份 Java 來源檔。")
(defconst tf-mv-included "已納入 Maven 專案" "確認來源屬於本專案。")
(defconst tf-mv-loading "正在匯入 Maven" "匯入尚未完成。")
(defconst tf-mv-pass "Maven 驗收" "複製的鍵位方案名稱。")
(defvar tf-mv-item nil "工作區核對後提供的選項。")
(defvar tf-mv-allowed nil "模擬已核准的選項。")
(defvar traceforge-java-workspace--option)
(defvar tf-mv-g-enabled nil "工作區是否開啟 Gradle 辨認。")
(defvar tf-mv-enabled nil "工作區是否已開啟辨認。")
(defvar tf-mv-events nil "依反向順序記錄要求和目標分頁。")
(defvar tf-mv-states nil "模擬各分頁的匯入狀態。")
(defvar tf-mv-general nil "模擬 Java 服務狀態。")
(defvar tf-mv-start nil "模擬重啟後的動作。")
(defvar tf-mv-log nil "這次操作的回應訊息。")
(defvar traceforge-maven--timeout)

(defun tf-mv-note (kind)
  "記錄 KIND 以及服務操作所在的分頁。"
  (push (cons kind (current-buffer)) tf-mv-events))

(defun tf-mv-count (kind)
  "計算 KIND 事件次數。"
  (cl-count kind tf-mv-events :key #'car))

(defun tf-mv-prepare (buffer callback)
  "在 BUFFER 內模擬非同步執行 CALLBACK。"
  (run-at-time 0 nil (lambda ()
                       (when (buffer-live-p buffer)
                         (with-current-buffer buffer
                           (tf-mv-note 'prepare)
                           (funcall callback)))))
  nil)

(defun tf-mv-start (buffer)
  "只記錄重啟與分頁 BUFFER，不啟動外部行程。"
  (with-current-buffer buffer
    (tf-mv-note 'restart)
    (run-hooks 'traceforge-lsp-state-hook)
    (when tf-mv-start (funcall tf-mv-start))))

(defun tf-mv-grant (item)
  "驗證 ITEM，並記錄所有的授權嘗試。"
  (tf-mv-note 'allow)
  (unless (and item (eq item tf-mv-item)) (user-error "選項已失效"))
  (setq tf-mv-allowed item))

(defun tf-mv-option (root &optional mirror settings)
  "建立 ROOT 的待確認選項，可指定 MIRROR 與 SETTINGS。"
  (make-traceforge-maven-option :root root :repository (expand-file-name "離線 repo/" (file-name-directory (directory-file-name root)))
                                :mirror mirror :settings settings :session (traceforge-trust-ui-session)))

(defun tf-mv-wait (&optional seconds)
  "讓 GUI 重繪與計時器執行 SECONDS 秒。"
  (let ((end (+ (float-time) (or seconds 0.18))))
    (while (< (float-time) end)
      (redisplay)
      (accept-process-output nil 0.01)))
  (redisplay t)
  ;; 計時器會還原呼叫端的緩衝區。模擬下一次讀鍵時使用已選取的彈窗內容。
  (when (frame-parent) (set-buffer (window-buffer (selected-window)))))

(defun tf-mv-change ()
  "讓工作台收到服務更新。"
  (run-hooks 'traceforge-lsp-state-hook)
  (tf-mv-wait))

(defun tf-mv-header ()
  "取得目前文件上方的提示列及文字屬性。"
  (let* ((window (traceforge-workbench-editor-window))
         (line (window-parameter window 'header-line-format)))
    (if (and (consp line) (stringp (car line))) (car line) "")))

(defun tf-mv-link (text)
  "執行提示列 TEXT 位置的滑鼠命令。"
  (let* ((line (tf-mv-header)) (position (string-search text line)))
    (should position)
    (let ((map (get-text-property position 'keymap line))
          (last-input-event (list 'mouse-1 (list (selected-window) 'header-line '(0 . 0) 0))))
      (should (keymapp map))
      (call-interactively (lookup-key map [header-line mouse-1])))))

(defun tf-mv-action (&optional id)
  "從動作表要求 ID，等候非同步操作。"
  (let ((action (or id tf-mv-sync)))
    (should (assoc action (traceforge-actions-catalog)))
    (traceforge-actions-execute action)
    (tf-mv-wait)))

(defun tf-mv-message-p (text)
  "回應訊息中是否包含 TEXT。"
  (seq-some (lambda (row) (string-search text row)) tf-mv-log))

(defun tf-mv-open (root name)
  "在 ROOT 開啟既有的 NAME。"
  (traceforge-workbench-open (expand-file-name name root))
  (current-buffer))

(defun tf-mv-clean (root)
  "清除 ROOT 的工作台及分頁。"
  (traceforge-maven-mode -1)
  (traceforge-search-mode -1)
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (traceforge-actions-mode -1)
  (dolist (buffer (buffer-list))
    (when-let* ((file (buffer-file-name buffer)) ((string-prefix-p root file t)))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer))))

(defmacro tf-mv-home (&rest body)
  "在獨立的工作台執行 BODY，初始為可信任的 Java 分頁。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-mv-" t)))
          (root (expand-file-name "測試 A/" base))
          (user-emacs-directory (expand-file-name "資料/" base))
          (pom (expand-file-name tf-mv-pom root))
          (home (selected-frame)) (saved (traceforge-actions-snapshot))
          (create-lockfiles nil) (make-backup-files nil)
          (traceforge-lsp-mode t) (traceforge-lsp-auto-start t)
          (traceforge-trust-changed-hook nil) (traceforge-trust-ui-session-hook nil)
          (traceforge-actions-build-system-function nil)
          (traceforge-lsp-state-hook nil) (first nil))
     (unwind-protect
         (progn
           (make-directory root)
           (make-directory user-emacs-directory)
           (dolist (file (list tf-mv-pom tf-mv-main tf-mv-peer))
             (with-temp-file (expand-file-name file root)
               (insert (if (equal file tf-mv-pom) "<project/>\n" "class Sample {}\n"))))
           (setq first (find-file-noselect (expand-file-name tf-mv-main root)))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-actions-mode 1)
           (traceforge-workbench-start root first)
           (traceforge-trust-ui-mode 1)
           (redisplay t)
           ,@body)
       (tf-mv-clean root)
       (traceforge-actions-restore saved)
       (delete-directory base t))))

(defmacro tf-mv (&rest body)
  "在工作台以公開介面的替身記錄 Maven 操作後執行 BODY。"
  (declare (indent 0))
  `(tf-mv-home
     (require 'traceforge-java-workspace)
     (require 'traceforge-java-lsp)
     (let ((tf-mv-events nil) (tf-mv-item nil) (tf-mv-enabled nil) (tf-mv-allowed nil)
           (tf-mv-g-enabled nil) (option-reader (symbol-function 'traceforge-java-workspace-option))
           (tf-mv-states nil) (tf-mv-general nil) (tf-mv-start nil)
           (tf-mv-log nil) (original (symbol-function 'message)))
       (cl-letf (((symbol-function 'traceforge-java-workspace-maven-enable)
                  (lambda (on) (setq tf-mv-enabled on) (unless on (setq tf-mv-allowed nil))))
                 ((symbol-function 'traceforge-java-workspace-gradle-enable)
                  (lambda (on) (setq tf-mv-g-enabled on) (unless on (setq tf-mv-allowed nil))))
                 ((symbol-function 'traceforge-java-workspace-option)
                  (lambda ()
                    (let ((traceforge-java-workspace--option tf-mv-item)) (funcall option-reader))))
                 ((symbol-function 'traceforge-java-workspace-allow) #'tf-mv-grant)
                 ((symbol-function 'traceforge-java-workspace-allowed-p)
                  (lambda (item) (and item (eq item tf-mv-allowed))))
                 ((symbol-function 'traceforge-java-lsp-import-status)
                  (lambda () (alist-get (current-buffer) tf-mv-states)))
                 ((symbol-function 'traceforge-java-lsp-import-stop)
                  (lambda ()
                    (should-not (or tf-mv-enabled tf-mv-g-enabled))
                    (tf-mv-note 'stop)))
                 ((symbol-function 'traceforge-java-lsp-import-reload) (lambda () (tf-mv-note 'reload)))
                 ((symbol-function 'traceforge-java-lsp-status) (lambda () tf-mv-general))
                 ((symbol-function 'traceforge-lsp-prepare-java) #'tf-mv-prepare)
                 ((symbol-function 'traceforge-lsp-restart-java) #'tf-mv-start)
                 ((symbol-function 'message)
                  (lambda (&rest args)
                    (when (car args) (push (apply #'format args) tf-mv-log))
                    (apply original args))))
         (unwind-protect
             (progn (traceforge-maven-mode 1) ,@body)
           (traceforge-maven-mode -1))))))

(defun tf-mv-offer (root)
  "送出 ROOT 的待確認選項並等待提示列。"
  (setq tf-mv-item (tf-mv-option root))
  (tf-mv-change)
  (should (string-search tf-mv-load (tf-mv-header))))

(defun tf-mv-dialog (root)
  "透過提示列在 ROOT 開啟確認視窗。"
  (tf-mv-offer root)
  (tf-mv-link tf-mv-load)
  (tf-mv-wait)
  (should (frame-parent))
  (should (string-search tf-mv-load (buffer-string))))

(defun tf-mv-cancelled (home)
  "關閉後回到 HOME，沒有授權或重啟。"
  (tf-mv-wait)
  (should (eq (selected-frame) home))
  (should-not tf-mv-allowed)
  (should (zerop (tf-mv-count 'allow)))
  (should (zerop (tf-mv-count 'restart))))

(ert-deftest tf-mv-00-cold ()
  "只登記動作與監聽，不預先讀取 POM、儲存庫或載入 Java。"
  (tf-mv-home
    (should-not (featurep 'traceforge-java-workspace))
    (let ((reject (lambda (&rest _) (ert-fail "啟用時不應讀取檔案或列出目錄"))))
      (cl-letf (((symbol-function 'file-exists-p) reject)
                ((symbol-function 'insert-file-contents) reject)
                ((symbol-function 'directory-files) reject))
        (traceforge-maven-mode 1)))
    (should (assoc tf-mv-sync (traceforge-actions-catalog)))
    (should (equal "Sync Changes" (traceforge-actions-name tf-mv-sync)))
    (should-not (or (featurep 'traceforge-java-workspace) (featurep 'traceforge-java-lsp)))
    (require 'traceforge-java-workspace)
    (should traceforge-java-workspace--enabled)
    (should traceforge-java-workspace--gradle)
    (traceforge-maven-mode -1)
    (should-not traceforge-java-workspace--gradle)
    (should-not traceforge-java-workspace--enabled)))

(ert-deftest tf-mv-enable ()
  "啟用辨認與全域動作，重複啟用也只安裝一次。"
  (tf-mv
    (traceforge-maven-mode 1)
    (should tf-mv-enabled)
    (dolist (id tf-mv-ids)
      (should (equal (list (cons id 'global))
                     (seq-filter (lambda (entry) (equal (car entry) id)) (traceforge-actions-catalog)))))
    (should-not tf-mv-events)))

(ert-deftest tf-mv-keys ()
  "三個內建方案使用相同預設，複製後可改鍵和解除綁定。"
  (tf-mv
    (dolist (profile (traceforge-actions-profiles))
      (traceforge-actions-select profile)
      (should (equal (traceforge-actions-find tf-mv-key) (list tf-mv-sync)))
      (should-not (or (traceforge-actions-keys tf-mv-reload) (traceforge-actions-keys tf-mv-all))))
    (traceforge-actions-copy tf-mv-pass)
    (traceforge-actions-bind tf-mv-sync '("C-<f11>"))
    (should (equal (traceforge-actions-find "C-<f11>") (list tf-mv-sync)))
    (should-not (traceforge-actions-find tf-mv-key))
    (traceforge-actions-bind tf-mv-sync nil)
    (should-not (traceforge-actions-find "C-<f11>"))
    (traceforge-actions-reset tf-mv-sync)
    (should (equal (traceforge-actions-keys tf-mv-sync) (list tf-mv-key)))))

(ert-deftest tf-mv-disable ()
  "停用時撤銷辨認、動作與服務，只停止建置專案的連線。"
  (tf-mv
    (let ((fail (lambda () (ert-fail "不可直接停止語言服務"))))
      (cl-letf (((symbol-function 'traceforge-java-lsp-stop) fail)
                ((symbol-function 'traceforge-go-lsp-stop) fail)
                ((symbol-function 'traceforge-python-lsp-stop) fail))
        (dotimes (_ 2) (traceforge-maven-mode -1))))
    (should (= 1 (tf-mv-count 'stop)))
    (should-not (or tf-mv-enabled traceforge-lsp-state-hook))
    (dolist (id tf-mv-ids) (should-not (assoc id (traceforge-actions-catalog))))
    (traceforge-maven-mode 1)
    (should tf-mv-enabled)
    (should (equal (traceforge-actions-find tf-mv-key) (list tf-mv-sync)))))

(ert-deftest tf-mv-conflict ()
  "同名動作已存在時，撤回這次安裝的入口，保留原動作。"
  (tf-mv-home
    (traceforge-actions-register tf-mv-reload #'beginning-of-buffer '(:context global))
    (unwind-protect
        (progn
          (should-error (traceforge-maven-mode 1) :type 'user-error)
          (should-not traceforge-maven-mode)
          (should-not (or (assoc tf-mv-sync (traceforge-actions-catalog))
                          (assoc tf-mv-all (traceforge-actions-catalog))))
          (should (assoc tf-mv-reload (traceforge-actions-catalog))))
      (traceforge-actions-unregister tf-mv-reload))))

(ert-deftest tf-mv-banner ()
  "初次辨認時顯示兩個入口，不取得焦點。"
  (tf-mv
    (let ((origin (selected-window)))
      (tf-mv-offer root)
      (should (string-search tf-mv-skip (tf-mv-header)))
      (should (eq origin (selected-window)))
      (should (eq first (current-buffer)))
      (should-not tf-mv-events))))

(ert-deftest tf-mv-once ()
  "內容不變時不重排。略過後，等值的新選項也不自動顯示。"
  (tf-mv
    (tf-mv-offer root)
    (let ((header (tf-mv-header)))
      (tf-mv-change)
      (should (eq header (tf-mv-header))))
    (tf-mv-link tf-mv-skip)
    (setq tf-mv-item (tf-mv-option root))
    (tf-mv-change)
    (should-not (string-search tf-mv-load (tf-mv-header)))
    (tf-mv-action)
    (should (frame-parent))
    (execute-kbd-macro [escape])
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-options ()
  "鏡像、是否有設定檔或儲存庫不同時，分別再提示一次。"
  (tf-mv
    (let ((other (make-traceforge-maven-option :root root :repository (expand-file-name "其他" base)
                                             :mirror "lab" :settings t :session (traceforge-trust-ui-session))))
      (dolist (item (list (tf-mv-option root) (tf-mv-option root "lab")
                          (tf-mv-option root "lab" t) other))
        (setq tf-mv-item item)
        (tf-mv-change)
        (tf-mv-link tf-mv-skip)
        (tf-mv-change)
        (should-not (string-search tf-mv-load (tf-mv-header)))))))

(ert-deftest tf-mv-safe ()
  "其他信任位置改變後恢復提示，撤銷信任後不得清除安全警告。"
  (tf-mv
    (tf-mv-offer root)
    (let ((extra (expand-file-name "其他/" base)))
      (make-directory extra)
      (traceforge-trust-update (list (cons root 'trusted) (cons extra 'trusted))))
    (tf-mv-wait)
    (should (string-search tf-mv-load (tf-mv-header)))
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-mv-change)
    (should (string-search "Trust project" (tf-mv-header)))
    (traceforge-maven-mode -1)
    (should (string-search "Trust project" (tf-mv-header)))))

(ert-deftest tf-mv-narrow ()
  "窄視窗仍可按 Load 和 Skip。"
  (tf-mv
    (let ((width (frame-width home)))
      (unwind-protect
          (progn
            (set-frame-width home 82)
            (setq tf-mv-item (tf-mv-option root))
            (tf-mv-change)
            (let* ((line (tf-mv-header)) (end (string-search tf-mv-skip line)))
              (should end)
              (should (string-search "Load" line))
              (should (<= (string-pixel-width (substring line 0 (+ end 4)))
                          (window-pixel-width (traceforge-workbench-editor-window)))))
            (tf-mv-link "Load")
            (tf-mv-wait)
            (should (frame-parent))
            (execute-kbd-macro [escape]))
        (set-frame-width home width)))))

(ert-deftest tf-mv-last-java ()
  "關閉最後一份背景 Java 文件時移除提示，重新開啟時恢復。"
  (tf-mv
    (tf-mv-open root tf-mv-pom)
    (tf-mv-offer root)
    (traceforge-workbench-close first)
    (tf-mv-wait)
    (should-not (string-search tf-mv-load (tf-mv-header)))
    (tf-mv-open root tf-mv-main)
    (tf-mv-wait)
    (should (string-search tf-mv-load (tf-mv-header)))))

(ert-deftest tf-mv-state ()
  "匯入中顯示進度，確認已納入後只提示一次。"
  (tf-mv
    (setq tf-mv-states (list (cons first tf-mv-loading)))
    (tf-mv-change)
    (should (string-search tf-mv-loading (tf-mv-header)))
    (setf (alist-get first tf-mv-states) tf-mv-included)
    (tf-mv-change)
    (should (tf-mv-message-p tf-mv-included))
    (should-not (string-search "Maven" (tf-mv-header)))
    (setq tf-mv-log nil)
    (tf-mv-change)
    (should-not (tf-mv-message-p tf-mv-included))))

(ert-deftest tf-mv-state-error ()
  "錯誤可略過，內容更新時才重新出現。"
  (tf-mv
    (let ((issue (concat "Maven 缺件。" (make-string 400 ?x) "lab:probe:jar:1.0")))
      (setq tf-mv-states (list (cons first issue)))
      (tf-mv-change)
      (should (string-search "Maven 缺件" (tf-mv-header)))
      (should (tf-mv-message-p issue))
      (tf-mv-link tf-mv-hide)
      (tf-mv-change)
      (should-not (string-search "Maven 缺件" (tf-mv-header)))
      (setf (alist-get first tf-mv-states) "無法確認 Maven 匯入狀態")
      (tf-mv-change)
      (should (string-search "無法確認" (tf-mv-header))))))

(ert-deftest tf-mv-state-current ()
  "切換至另一個 Java 分頁時顯示該分頁自己的狀態。"
  (tf-mv
    (let ((peer (tf-mv-open root tf-mv-peer)))
      (setq tf-mv-states (list (cons first "Maven 缺件。a") (cons peer "Maven 缺件。b")))
      (tf-mv-change)
      (should (string-search "缺件。b" (tf-mv-header)))
      (traceforge-workbench-open (buffer-file-name first))
      (tf-mv-wait)
      (should (string-search "缺件。a" (tf-mv-header))))))

(defun tf-mv-reject (text)
  "確認命令以含有 TEXT 的錯誤拒絕，沒有提交準備要求。"
  (let ((reason (should-error (traceforge-actions-execute tf-mv-sync) :type 'user-error)))
    (should (string-search text (error-message-string reason)))
    (should-not tf-mv-events)))

(ert-deftest tf-mv-reject-root ()
  "沒有根 POM 時不停止純 Java。"
  (tf-mv
    (rename-file pom (concat pom ".bak"))
    (tf-mv-reject tf-mv-pom)))

(ert-deftest tf-mv-reject-dirty ()
  "背景子 POM 未儲存時也要拒絕，不代替使用者儲存。"
  (tf-mv
    (let ((file (expand-file-name "app/POM.XML" root)))
      (make-directory (file-name-directory file))
      (with-temp-file file (insert "<project/>"))
      (traceforge-workbench-open file)
      (insert "<!-- 尚未儲存 -->")
      (traceforge-workbench-open (buffer-file-name first))
      (tf-mv-reject "儲存")
      (should (buffer-modified-p (get-file-buffer file)))
      (with-temp-buffer (insert-file-contents file) (should (equal (buffer-string) "<project/>"))))))

(ert-deftest tf-mv-reject-source ()
  "沒有開啟 Java 分頁時提示先開啟。"
  (tf-mv
    (tf-mv-open root tf-mv-pom)
    (traceforge-workbench-close first)
    (tf-mv-reject "Java")))

(ert-deftest tf-mv-reject-outside ()
  "只有專案外的 Java 分頁時不得匯入。"
  (tf-mv
    (with-current-buffer first
      (let ((buffer-file-name (expand-file-name tf-mv-main base)))
        (tf-mv-reject "Java")))))

(ert-deftest tf-mv-reject-trust ()
  "預覽模式不得載入。"
  (tf-mv
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-mv-reject "信任")))

(ert-deftest tf-mv-reject-disabled ()
  "停用自動啟動時不得匯入。"
  (tf-mv
    (let ((traceforge-lsp-auto-start nil))
      (tf-mv-reject "語言服務"))))

(ert-deftest tf-mv-reject-mini ()
  "小緩衝區不提供同步命令。"
  (tf-mv
    (should (assoc tf-mv-sync (traceforge-actions-catalog)))
    (with-current-buffer (window-buffer (minibuffer-window))
      (should-not (traceforge-actions-available-p tf-mv-sync)))))

(ert-deftest tf-mv-reload ()
  "三個動作都透過現有連線要求重新載入，不在受理時宣稱成功。"
  (tf-mv
    (setq tf-mv-states (list (cons first tf-mv-included)) tf-mv-general 'ready)
    (dolist (id tf-mv-ids)
      (setq tf-mv-events nil tf-mv-log nil)
      (tf-mv-action id)
      (should (equal tf-mv-events (list (cons 'reload first) (cons 'prepare first))))
      (should (tf-mv-message-p "已要求重新載入 Maven"))
      (should-not (tf-mv-message-p tf-mv-included)))))

(ert-deftest tf-mv-reload-other ()
  "已連線的背景分頁優先於未連線的前景分頁。"
  (tf-mv
    (let ((peer (tf-mv-open root tf-mv-peer)))
      (setq tf-mv-states (list (cons first tf-mv-included)))
      (tf-mv-action)
      (should (equal tf-mv-events (list (cons 'reload first) (cons 'prepare first))))
      (should (eq peer (current-buffer))))))

(ert-deftest tf-mv-reload-current ()
  "多個已連線的分頁優先使用正在編輯的文件。"
  (tf-mv
    (let ((peer (tf-mv-open root tf-mv-peer)))
      (setq tf-mv-states (list (cons first tf-mv-included) (cons peer tf-mv-included)))
      (tf-mv-action)
      (should (equal (car tf-mv-events) (cons 'reload peer))))))

(ert-deftest tf-mv-reload-wait ()
  "服務尚未完成握手時顯示進度，不重新啟動。"
  (tf-mv
    (setq tf-mv-states (list (cons first tf-mv-loading)) tf-mv-general 'starting)
    (tf-mv-action)
    (should (equal tf-mv-events (list (cons 'prepare first))))
    (should (tf-mv-message-p tf-mv-loading))))

(ert-deftest tf-mv-reload-failed ()
  "重查失敗且舊狀態不變時不提示成功。"
  (tf-mv
    (setq tf-mv-states (list (cons first tf-mv-included)))
    (cl-letf (((symbol-function 'traceforge-java-lsp-import-reload)
               (lambda () (message "Maven 無法重新載入。查詢失敗"))))
      (tf-mv-action)
      (should (tf-mv-message-p "查詢失敗"))
      ;; 訊息由新到舊排列，立即失敗的原因要留在要求訊息之前。
      (should (< (cl-position "Maven 無法重新載入。查詢失敗" tf-mv-log :test #'equal)
                 (cl-position "已要求重新載入 Maven" tf-mv-log :test #'equal)))
      (should-not (tf-mv-message-p tf-mv-included)))))

(ert-deftest tf-mv-tree ()
  "專案樹執行快捷鍵後仍停留在專案樹。"
  (tf-mv
    (traceforge-workbench-project)
    (let ((origin (selected-window)))
      (setq tf-mv-states (list (cons first tf-mv-included)))
      (should (equal (traceforge-actions-find tf-mv-key) (list tf-mv-sync)))
      (execute-kbd-macro (kbd tf-mv-key))
      (tf-mv-wait)
      (should (equal (car tf-mv-events) (cons 'reload first)))
      (should (eq origin (selected-window))))))

(ert-deftest tf-mv-search ()
  "沒有工作區選項時，從通用名稱找出同步鍵並要求同步。"
  (tf-mv
    (traceforge-search-mode 1)
    (setq tf-mv-states (list (cons first tf-mv-included)))
    (traceforge-actions-execute "GotoAction")
    (erase-buffer)
    (insert "sync changes")
    (tf-mv-wait)
    (with-current-buffer traceforge-search--results
      (should (string-search "Sync Changes" (buffer-string)))
      (should (string-search "Ctrl+Shift+O" (buffer-string))))
    (call-interactively (key-binding [return]))
    (tf-mv-wait)
    (should (eq home (selected-frame)))
    (should (equal (car tf-mv-events) (cons 'reload first)))))

(ert-deftest tf-mv-intent ()
  "從 POM 初次同步前先檢查，回報選項後開啟確認。"
  (tf-mv
    (let ((config (tf-mv-open root tf-mv-pom)))
      (setq tf-mv-general "原連線的舊狀態"
            tf-mv-start (lambda () (setq tf-mv-general nil)))
      (tf-mv-action)
      (should (equal tf-mv-events (list (cons 'restart first) (cons 'prepare first))))
      (should-not (frame-parent))
      (should (eq config (current-buffer)))
      (setq tf-mv-item (tf-mv-option root))
      (tf-mv-change)
      (should (frame-parent))
      (should-not tf-mv-allowed)
      (execute-kbd-macro [escape])
      (should (eq config (current-buffer))))))

(ert-deftest tf-mv-intent-immediate ()
  "重查同步交付選項時，重啟返回後也要接續確認。"
  (tf-mv
    (setq tf-mv-start (lambda () (setq tf-mv-item (tf-mv-option root))))
    (tf-mv-action)
    (should (frame-parent))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-intent-switched ()
  "等候選項期間改選其他分頁，不搶焦點。"
  (tf-mv
    (tf-mv-action)
    (let ((peer (tf-mv-open root tf-mv-peer)))
      (tf-mv-offer root)
      (should-not (frame-parent))
      (should (eq peer (current-buffer))))))

(ert-deftest tf-mv-intent-late ()
  "等待有時限，遲到的選項只能顯示提示。"
  (tf-mv
    (should (= traceforge-maven--timeout 15))
    (let ((traceforge-maven--timeout 0.05))
      (tf-mv-action)
      (should (tf-mv-message-p "逾時"))
      (tf-mv-offer root)
      (should-not (frame-parent)))))

(ert-deftest tf-mv-intent-error ()
  "工作區核對失敗時結束操作，不自動重試。"
  (tf-mv
    (tf-mv-action)
    (setq tf-mv-general "找不到測試儲存庫")
    (tf-mv-change)
    (should (tf-mv-message-p tf-mv-general))
    (should (= (tf-mv-count 'restart) 1))
    (setq tf-mv-general nil)
    (tf-mv-offer root)
    (should-not (frame-parent))))

(ert-deftest tf-mv-intent-plain ()
  "只啟動了純 Java 時結束操作。"
  (tf-mv
    (tf-mv-action)
    (setq tf-mv-general 'starting)
    (tf-mv-change)
    (setq tf-mv-general nil)
    (tf-mv-offer root)
    (should-not (frame-parent))))

(ert-deftest tf-mv-intent-busy ()
  "等待工作區時不重複重啟。"
  (tf-mv
    (tf-mv-action)
    (should-error (traceforge-actions-execute tf-mv-sync) :type 'user-error)
    (should (= (tf-mv-count 'restart) 1))))

(ert-deftest tf-mv-intent-allowed ()
  "許可仍然有效而沒有連線時重啟一次，不必另行授權。"
  (tf-mv
    (setq tf-mv-item (tf-mv-option root) tf-mv-allowed tf-mv-item)
    (tf-mv-action)
    (should (equal tf-mv-events (list (cons 'restart first) (cons 'prepare first))))
    (should-not (frame-parent))))

(ert-deftest tf-mv-intent-modal ()
  "已有強制回應視窗時不取代也不授權。"
  (tf-mv
    (tf-mv-action)
    (let ((frame (traceforge-popup-create "另一個提示" #'ignore #'ignore)))
      (unwind-protect
          (progn
            (traceforge-popup-size frame '(240 . 100))
            (traceforge-popup-show frame (define-keymap "<escape>" #'keyboard-quit))
            (tf-mv-offer root)
            (should (eq frame (selected-frame)))
            (should-not tf-mv-allowed))
        (traceforge-popup-close frame)))))

(ert-deftest tf-mv-intent-mini ()
  "小緩衝區作用中時只顯示提示。"
  (tf-mv
    (tf-mv-action)
    (cl-letf (((symbol-function 'active-minibuffer-window) #'minibuffer-window))
      (tf-mv-offer root)
      (should-not (frame-parent)))))

(defun tf-mv-accept ()
  "從預設的取消按鈕移到載入，等候防連按時間後確認。"
  (execute-kbd-macro [tab])
  (tf-mv-wait 1.05)
  (execute-kbd-macro [return])
  (tf-mv-wait))

(defconst tf-mv-execute "Build and Run" "建置並執行的按鈕。")
(defconst tf-mv-execute-title "Build and Run Maven Project" "執行許可視窗標題。")
(defconst tf-mv-changed "執行模組或 POM 已變更，請重新確認。" "重新確認的原因。")

(defmacro tf-mv-run-dialog (&rest body)
  "在第一份來源分頁要求執行許可，由 BODY 檢查呼叫次數和視窗。"
  (declare (indent 0))
  `(tf-mv
     (let* ((java (expand-file-name "JDK 21/bin/java.exe" base))
            (info (list :root root :java java))
            (replies nil)
            (reply (lambda (ok) (push ok replies)))
            (show (lambda ()
                    (prog1 (with-current-buffer first (traceforge-maven-confirm-run info reply))
                      (tf-mv-wait)))))
       ,@body
       (should-not tf-mv-allowed)
       (dolist (event '(allow restart reload)) (should (zerop (tf-mv-count event)))))))

(defun tf-mv-run-fit ()
  "兩個按鈕與內容都必須在確認視窗內。"
  (redisplay t)
  (let* ((size (window-text-pixel-size nil (point-min) (point-max) t 4000))
         (max-width (traceforge-popup-px 620)) (max-height (traceforge-popup-px 390)))
    (should (<= (car size) (window-body-width nil t) max-width))
    (should (<= (cdr size) (window-body-height nil t) max-height)))
  (should (string-search tf-mv-execute-title (buffer-string)))
  (should (string-search tf-mv-execute (car (last (split-string (buffer-string) "\n" t)))))
  (should (string-search "Cancel" (buffer-string))))

(ert-deftest tf-mv-run-themes ()
  "亮暗主題都可辨識風險、完整路徑與預設的取消按鈕。"
  (tf-mv-run-dialog
    (let ((original (traceforge-appearance-current)))
      (unwind-protect
          (dolist (theme '("Islands Light" "Islands Dark"))
            (traceforge-appearance-apply (list :theme theme))
            (funcall show)
            (tf-mv-run-fit)
            (should (eq traceforge-maven--focus 'cancel))
            (should-not (string-search tf-mv-changed (buffer-string)))
            (let ((text (string-join traceforge-maven--lines "")))
              (dolist (part (list root java "重新同步 POM" "增量建置" "外掛" "註解處理器" "寫入 target"
                                  "本機儲存庫" "沒有沙箱" "本次信任期間" "到專案根" "不會觸發詢問"))
                (should (string-search part text))))
            (execute-kbd-macro [escape])
            (tf-mv-cancelled home))
        (traceforge-appearance-apply original)))
    (should (equal replies '(nil nil)))))

(ert-deftest tf-mv-run-scroll ()
  "強調變更並保留長 JDK 路徑與控制字元的可讀表示。"
  (tf-mv-run-dialog
    (setq info (list :root root :java (concat "C:/\u202e" (make-string 480 ?寬) "/bin/java.exe") :changed t))
    (funcall show)
    (should (string-search tf-mv-changed (buffer-string)))
    (should (string-search "[U+202E]" (string-join traceforge-maven--lines "")))
    (should-not (string-search "/bin/java.exe" (buffer-string)))
    (execute-kbd-macro [end])
    (tf-mv-run-fit)
    (should (string-search "/bin/java.exe" (string-join (split-string (buffer-string) "[ \n]+") "")))
    (execute-kbd-macro [M-f4])
    (tf-mv-cancelled home)
    (should (equal replies '(nil)))))

(ert-deftest tf-mv-run-width ()
  "兩顆按鈕剛好容納時顯示完整文字，少一像素才縮短。"
  (tf-mv-run-dialog
    (funcall show)
    (let* ((buttons (traceforge-maven--run-buttons 2000))
           (width (traceforge-maven--measure buttons)))
      (should (string-search tf-mv-execute buttons))
      (should (equal buttons (traceforge-maven--run-buttons width)))
      (let ((short (traceforge-maven--run-buttons (1- width))))
        (should-not (string-search tf-mv-execute short))
        (should (string-search "Run" short))
        (should (string-search "Cancel" short))))
    (execute-kbd-macro [escape])))

(ert-deftest tf-mv-run-keyboard ()
  "確認鍵防連按，預設取消，明確接受只答覆一次。"
  (tf-mv-run-dialog
    (funcall show)
    (execute-kbd-macro [return tab])
    (execute-kbd-macro " ")
    (should-not replies)
    (execute-kbd-macro [left])
    (tf-mv-wait 1.05)
    (execute-kbd-macro [return])
    (tf-mv-cancelled home)
    (should (equal replies '(nil)))
    (let ((close (funcall show)))
      (execute-kbd-macro [right])
      (tf-mv-wait 1.05)
      (execute-kbd-macro " ")
      (funcall close)
      (tf-mv-cancelled home)
      (should (eq first (current-buffer)))
      (should (equal replies '(t nil))))))

(defun tf-mv-run-event (from to)
  "模擬按下 FROM 並於 TO 放開。"
  (let ((start (text-property-any (point-min) (point-max) 'traceforge-maven-button from))
        (end (text-property-any (point-min) (point-max) 'traceforge-maven-button to)))
    (should (and start end))
    (traceforge-maven--click
     (list 'drag-mouse-1 (list (selected-window) start '(0 . 0) 0) (list (selected-window) end '(0 . 0) 1)))))

(ert-deftest tf-mv-run-pointer ()
  "滑鼠跨按鈕不授權，按下與放開同一按鈕才有效。"
  (tf-mv-run-dialog
    (funcall show)
    (tf-mv-run-event 'load 'cancel)
    (should-not replies)
    (tf-mv-run-event 'load 'load)
    (tf-mv-cancelled home)
    (should (equal replies '(t)))))

(ert-deftest tf-mv-run-background ()
  "重跑的 Java 分頁可在背景，還原目前的另一份分頁。"
  (tf-mv-run-dialog
    (let ((peer (tf-mv-open root tf-mv-peer)) (origin (selected-window)))
      (funcall show)
      (tf-mv-accept)
      (should (equal replies '(t)))
      (should (eq origin (selected-window)))
      (should (eq peer (window-buffer origin))))))

(ert-deftest tf-mv-run-withdraw ()
  "呼叫端撤回不答覆，遲到的關窗函式不能關閉下一個視窗。"
  (tf-mv-run-dialog
    (let ((close (funcall show)))
      (funcall close)
      (tf-mv-cancelled home)
      (funcall show)
      (funcall close)
      (should (frame-parent))
      (should-not replies)
      (traceforge-popup-close (selected-frame))
      (should (equal replies '(nil))))))

(ert-deftest tf-mv-run-invalid ()
  "專案、選項、使用中的小緩衝區或目前建置工作不合時，拒絕而不答覆。"
  (tf-mv-run-dialog
    (should-error (traceforge-maven-confirm-run (list :root base :java java) reply) :type 'user-error)
    (should-error (traceforge-maven-confirm-run (list :root root :java "") reply) :type 'user-error)
    (let ((traceforge-lsp-auto-start nil)) (should-error (funcall show) :type 'user-error))
    (let ((traceforge-maven--waiting t)) (should-error (funcall show) :type 'user-error))
    (cl-letf (((symbol-function 'active-minibuffer-window) #'selected-window))
      (should-error (funcall show) :type 'user-error))
    (should-not replies)
    (should-not traceforge-maven--dialog)))

(ert-deftest tf-mv-run-popup ()
  "保留使用者已打開的一般彈窗。"
  (tf-mv-run-dialog
    (let ((frame (traceforge-popup-create "另一個提示" #'ignore #'ignore)))
      (unwind-protect
          (progn
            (traceforge-popup-size frame '(240 . 100))
            (traceforge-popup-show frame)
            (should-error (funcall show) :type 'user-error)
            (should (eq frame (selected-frame)))
            (should-not replies))
        (traceforge-popup-close frame)))))

(ert-deftest tf-mv-run-load ()
  "載入確認期間不得要求執行。"
  (tf-mv-run-dialog
    (tf-mv-dialog root)
    (let ((frame (selected-frame)))
      (should-error (funcall show) :type 'user-error)
      (should (eq frame (selected-frame)))
      (should (string-search tf-mv-load (buffer-string))))
    (execute-kbd-macro [escape])
    (should-not replies)))

(ert-deftest tf-mv-run-modal ()
  "執行確認期間不得換成其他確認，即使另一個載入要求已完成。"
  (tf-mv-run-dialog
    (funcall show)
    (let ((frame (selected-frame)) (op traceforge-maven--dialog))
      (should-error (funcall show) :type 'user-error)
      (with-current-buffer first
        (setq tf-mv-item (tf-mv-option root))
        (traceforge-maven--confirm
         (make-traceforge-maven-operation :buffer first :origin first :file buffer-file-name
                                          :session (traceforge-trust-ui-session)
                                          :epoch traceforge-maven--epoch :system 'maven)
         tf-mv-item))
      (should (eq op traceforge-maven--dialog))
      (should (eq frame (selected-frame))))
    (tf-mv-accept)
    (should (equal replies '(t)))))

(ert-deftest tf-mv-run-stale ()
  "確認前來源分頁已移出工作台，原按鈕不得授權。"
  (tf-mv-run-dialog
    (funcall show)
    (cl-letf (((symbol-function 'traceforge-workbench-tabs) #'ignore))
      (tf-mv-run-event 'load 'load))
    (should (equal replies '(nil)))))

(ert-deftest tf-mv-run-trust ()
  "信任記錄改變或撤銷、停用均取消並只答覆一次。"
  (dolist (event '(trust revoke disable))
    (tf-mv-run-dialog
      (let ((close (funcall show)))
        (pcase event
          ('trust (run-hooks 'traceforge-trust-changed-hook))
          ('revoke (traceforge-trust-update (list (cons root 'preview))))
          ('disable (traceforge-maven-mode -1)))
        (funcall close)
        (tf-mv-cancelled home)
        (should (equal replies '(nil)))))))

(ert-deftest tf-mv-run-error ()
  "顯示失敗須保留原錯誤，即使共用彈窗已先執行清理。"
  (dolist (stage '(create render show))
    (tf-mv-run-dialog
      (let ((failure "測試建窗失敗"))
        (cl-letf (((symbol-function (pcase stage
                                      ('create 'traceforge-popup-create)
                                      ('render 'traceforge-maven--render)
                                      ('show 'traceforge-popup-show)))
                   (lambda (&rest args)
                     (when (eq stage 'show) (traceforge-popup-close (car args)))
                     (error "%s" failure))))
          (should (equal failure (error-message-string (should-error (funcall show)))))))
      (should-not replies)
      (should-not traceforge-maven--dialog)
      (should-not traceforge-maven--frame)
      (should (eq (selected-frame) home)))))

(ert-deftest tf-mv-run-early ()
  "顯示期間外部關閉，只回覆一次取消。"
  (tf-mv-run-dialog
    (cl-letf (((symbol-function 'traceforge-popup-show)
               (lambda (frame &rest _) (traceforge-popup-close frame))))
      (let ((close (funcall show)))
        (funcall close)
        (should (equal replies '(nil)))))))

(ert-deftest tf-mv-run-close-error ()
  "按下建置後還原焦點失敗，仍須答覆取消並保留原錯誤。"
  (tf-mv-run-dialog
    (let ((withdraw (funcall show)) (original (symbol-function 'traceforge-popup-close))
          (failure "還原焦點失敗"))
      (cl-letf (((symbol-function 'traceforge-popup-close)
                 (lambda (frame) (funcall original frame) (error "%s" failure))))
        (should (equal failure (error-message-string (should-error (tf-mv-run-event 'load 'load))))))
      (should (equal replies '(nil)))
      (funcall withdraw)
      (should (equal replies '(nil)))
      (should-not traceforge-maven--frame)
      (should-not traceforge-maven--dialog)
      (tf-mv-cancelled home))))

(ert-deftest tf-mv-run-reply-error ()
  "接收答覆時出錯，不重複答覆或遺留視窗。"
  (tf-mv-run-dialog
    (setq reply (lambda (ok) (push ok replies) (error "測試答覆失敗")))
    (funcall show)
    (tf-mv-run-event 'load 'load)
    (should (equal replies '(t)))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-details ()
  "確認前列出兩個實際路徑、鏡像識別與離線風險。"
  (tf-mv
    (setq tf-mv-item (tf-mv-option root "lab-mirror" t))
    (tf-mv-action)
    (should (frame-parent))
    (dolist (text (list tf-mv-load "Cancel" root (traceforge-maven-option-repository tf-mv-item)
                        "lab-mirror" "離線" "執行" "外掛" "target" "寫入" "儲存庫" "沙箱"))
      (should (string-search text (buffer-string))))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-dialog-escape ()
  "未指定鏡像時清楚標示。按 Esc 返回原編輯區。"
  (tf-mv
    (tf-mv-dialog root)
    (should (string-search "未設定" (buffer-string)))
    (execute-kbd-macro [escape])
    (tf-mv-cancelled home)
    (should (eq first (current-buffer)))))

(ert-deftest tf-mv-dialog-close ()
  "按 Alt+F4 只關閉確認視窗。"
  (tf-mv
    (tf-mv-dialog root)
    (execute-kbd-macro [M-f4])
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-cancel ()
  "初始焦點在取消，按 Enter 不授權。"
  (tf-mv
    (tf-mv-dialog root)
    (tf-mv-wait 1.05)
    (execute-kbd-macro [return])
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-repeat ()
  "打開後立即連按 Enter 與空白鍵都不作決定。"
  (tf-mv
    (tf-mv-dialog root)
    (execute-kbd-macro [return])
    (should (frame-parent))
    (execute-kbd-macro [tab])
    (execute-kbd-macro " ")
    (should (frame-parent))
    (tf-mv-wait 0.6)
    (execute-kbd-macro [return])
    (should (frame-parent))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-dialog-grant ()
  "主動確認後，以原選項授權一次，接著只重啟指定文件。"
  (tf-mv
    (tf-mv-dialog root)
    (tf-mv-accept)
    (should (eq home (selected-frame)))
    (should (eq first (current-buffer)))
    (should (eq tf-mv-item tf-mv-allowed))
    (should (equal (reverse (mapcar #'car tf-mv-events)) '(prepare allow restart)))
    (should (eq first (cdar tf-mv-events)))
    (should-not (string-search tf-mv-load (tf-mv-header)))))

(ert-deftest tf-mv-dialog-disable ()
  "停用期間不能保留確認視窗或載入入口。"
  (tf-mv
    (tf-mv-dialog root)
    (traceforge-maven-mode -1)
    (tf-mv-cancelled home)
    (should-not (string-search tf-mv-load (tf-mv-header)))
    (should-not (assoc tf-mv-sync (traceforge-actions-catalog)))))

(ert-deftest tf-mv-dialog-stale-option ()
  "確認視窗顯示後改變選項，不允許舊操作授權。"
  (tf-mv
    (tf-mv-dialog root)
    (setq tf-mv-item (tf-mv-option root "another"))
    (when (frame-parent) (tf-mv-accept))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-stale-dirty ()
  "確認視窗顯示後修改根 POM，不允許舊操作授權。"
  (tf-mv
    (tf-mv-open root tf-mv-pom)
    (tf-mv-dialog root)
    (let ((file (find-file-noselect pom)))
      (with-current-buffer file (insert "<!-- 變動 -->")))
    (when (frame-parent) (tf-mv-accept))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-stale-rename ()
  "確認視窗顯示後改名，不允許舊操作授權。"
  (tf-mv
    (tf-mv-dialog root)
    (with-current-buffer first (set-visited-file-name (expand-file-name "New.java" root) t))
    (when (frame-parent) (tf-mv-accept))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-stale-closed ()
  "確認視窗顯示後關閉原分頁，不允許舊操作授權。"
  (tf-mv
    (tf-mv-dialog root)
    (traceforge-workbench-close first)
    (when (frame-parent) (tf-mv-accept))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-stale-mode ()
  "確認視窗顯示後改為非 Java 模式，不允許舊操作授權。"
  (tf-mv
    (tf-mv-dialog root)
    (with-current-buffer first (fundamental-mode))
    (when (frame-parent) (tf-mv-accept))
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-dialog-revoked ()
  "信任撤銷時立即關閉確認視窗，保留安全提示。"
  (tf-mv
    (tf-mv-dialog root)
    (traceforge-trust-update (list (cons root 'preview)))
    (tf-mv-cancelled home)
    (should (string-search "Trust project" (tf-mv-header)))))

(ert-deftest tf-mv-intent-trust ()
  "其他信任記錄變更時，取消等待或關閉確認，不影響本專案信任。"
  (tf-mv
    (let ((extra (expand-file-name "其他專案/" base)))
      (make-directory extra)
      (tf-mv-action)
      (traceforge-trust-update (list (cons root 'trusted) (cons extra 'trusted)))
      (tf-mv-wait)
      (should (traceforge-trust-ui-session))
      (should (tf-mv-message-p "取消"))
      (tf-mv-offer root)
      (should-not (frame-parent))
      (setq tf-mv-events nil tf-mv-log nil)
      (tf-mv-action)
      (should (frame-parent))
      (traceforge-trust-update (list (cons extra nil)))
      (tf-mv-cancelled home)
      (should (traceforge-trust-ui-session))
      (should (tf-mv-message-p "取消")))))

(ert-deftest tf-mv-intent-release ()
  "逾時、停用和重啟異常都會解除等待，後續操作可以重新檢查。"
  (tf-mv
    (let ((traceforge-maven--timeout 0.05)) (tf-mv-action))
    (should (tf-mv-message-p "逾時"))
    (tf-mv-action)
    (should (= (tf-mv-count 'restart) 2))
    (traceforge-maven-mode -1)
    (traceforge-maven-mode 1)
    (tf-mv-offer root)
    (should-not (frame-parent))
    (setq tf-mv-item nil)
    (tf-mv-change)
    (let ((tf-mv-start (lambda () (error "測試重啟失敗"))))
      (tf-mv-action))
    (should (= (tf-mv-count 'restart) 3))
    (should (tf-mv-message-p "測試重啟失敗"))
    (tf-mv-action)
    (should (= (tf-mv-count 'restart) 4))))

(ert-deftest tf-mv-dialog-settings ()
  "只在有個人設定檔時提示未讀取，列出指定儲存庫和鏡像的方法。"
  (tf-mv
    (dolist (settings '(nil t))
      (setq tf-mv-item (tf-mv-option root nil settings))
      (tf-mv-action)
      (should (frame-parent))
      (dolist (text '("未讀取" "settings.xml" "TRACEFORGE_MAVEN_REPOSITORY" "TRACEFORGE_MAVEN_MIRROR_ID"))
        (should (eq settings (not (null (string-search text (buffer-string)))))))
      (execute-kbd-macro [escape])
      (tf-mv-cancelled home))))

(ert-deftest tf-mv-ask-trusted ()
  "已信任專案再次執行信任動作，保留載入與略過提示。"
  (tf-mv
    (tf-mv-offer root)
    (traceforge-actions-execute "ShowTrustProjectDialog")
    (tf-mv-wait)
    (should (string-search tf-mv-load (tf-mv-header)))
    (should (string-search tf-mv-skip (tf-mv-header)))
    (tf-mv-link tf-mv-skip)
    (tf-mv-wait)
    (should-not (string-search tf-mv-load (tf-mv-header)))))

(ert-deftest tf-mv-trust-no-option ()
  "其他位置的信任記錄更新時，即使選項已消失也能收回原提示。"
  (tf-mv
    (tf-mv-offer root)
    (setq tf-mv-item nil)
    (traceforge-trust-update (list (cons base 'preview)))
    (tf-mv-wait)
    (should (traceforge-trust-ui-session))
    (should-not (string-search tf-mv-load (tf-mv-header)))))

(defun tf-mv-dialog-fits ()
  "含留白與按鈕的最寬一行必須在確認視窗內。"
  (redisplay t)
  (should (string-search "Cancel" (buffer-string)))
  (should (string-search tf-mv-load (buffer-string)))
  (let ((size (window-text-pixel-size nil (point-min) (point-max) t 4000)))
    (should (<= (car size) (window-body-width nil t)))
    (should (<= (cdr size) (window-body-height nil t)))))

(defun tf-mv-scroll-repo (repo)
  "逐行向下捲動，將顯示過的內容合併後核對 REPO。"
  (let ((seen (mapconcat #'identity (butlast (split-string (buffer-string) "\n") 2) "")))
    (dotimes (_ 16)
      (unless (string-search "鏡像" (buffer-string))
        (execute-kbd-macro [down])
        (tf-mv-dialog-fits)
        (setq seen (concat seen "\n" (car (last (split-string (buffer-string) "\n") 3))))))
    (should (string-search "鏡像" (buffer-string)))
    (should (string-search repo (replace-regexp-in-string "[ \n]" "" seen)))))

(ert-deftest tf-mv-dialog-font ()
  "編輯器使用 8 點字時，長中文路徑仍完整分行，捲動後按鈕不超出視窗。"
  (tf-mv
    (let ((original (traceforge-appearance-current))
          (repo (concat "c:/本機/" (make-string 182 ?寬) "/" (make-string 185 ?庫) "/")))
      (unwind-protect
          (progn
            (traceforge-appearance-apply '(:size 8))
            (setq tf-mv-item (make-traceforge-maven-option
                              :root root :repository repo :session (traceforge-trust-ui-session)))
            (tf-mv-action)
            (should (frame-parent))
            (tf-mv-dialog-fits)
            (should-not (string-search "鏡像" (buffer-string)))
            (tf-mv-scroll-repo repo)
            (execute-kbd-macro [escape])
            (tf-mv-cancelled home))
        (traceforge-appearance-apply original)))))

(defun tf-mv-wheel (kind expected)
  "送出 KIND，確認彈窗仍在原位且顯示 EXPECTED。"
  (let ((dialog (selected-frame)) (events (copy-sequence tf-mv-events))
        (pos (list (selected-window) 1 '(0 . 0) 0)))
    (execute-kbd-macro (vector (list kind pos)))
    (should (eq dialog (selected-frame)))
    (should (equal-including-properties expected (buffer-string)))
    (should-not tf-mv-allowed)
    (should (equal tf-mv-events events))))

(ert-deftest tf-mv-dialog-wheel ()
  "一般及快速滾輪只捲動長路徑內文，不越過首尾或改變選取。"
  (tf-mv
    (setq tf-mv-item
          (make-traceforge-maven-option
           :root root :session (traceforge-trust-ui-session)
           :repository (concat "c:/本機/" (make-string 180 ?寬) "/" (make-string 180 ?庫)
                               "/" (make-string 180 ?字) "/")))
    (tf-mv-action)
    (should (frame-parent))
    (let ((views (list (buffer-string))))
      (dotimes (_ 3)
        (execute-kbd-macro [down])
        (should-not (equal (car views) (buffer-string)))
        (push (buffer-string) views))
      (execute-kbd-macro [home])
      (tf-mv-wheel 'wheel-up (nth 3 views))
      (tf-mv-wheel 'wheel-down (nth 2 views))
      (tf-mv-wheel 'double-wheel-down (nth 1 views))
      (tf-mv-wheel 'triple-wheel-down (car views))
      (tf-mv-wheel 'wheel-up (nth 1 views))
      (tf-mv-wheel 'double-wheel-up (nth 2 views))
      (tf-mv-wheel 'triple-wheel-up (nth 3 views))
      (execute-kbd-macro [end])
      (should (string-search "鏡像" (buffer-string)))
      (tf-mv-wheel 'triple-wheel-down (buffer-string)))
    (tf-mv-wait 1.05)
    (execute-kbd-macro [return])
    (tf-mv-cancelled home)))

(defconst tf-mv-g-load "Load Gradle Project" "Gradle 載入按鈕。")
(defconst tf-mv-g-name "Sync Gradle Changes" "Gradle 同步動作名稱。")
(defconst tf-mv-g-file "settings.gradle.kts" "Gradle 根設定檔。")
(defconst tf-mv-g-state "已納入 Gradle 專案" "已確認 Gradle 來源歸屬。")
(defconst tf-mv-g-busy "正在匯入 Gradle" "Gradle 匯入進度。")
(defconst tf-mv-g-change "專案的建置系統已變更，請關閉並重新開啟 Java 文件，再同步" "變更系統時的處理方式。")

(defun tf-mv-g-file (root name)
  "在 ROOT 下建立 NAME，回傳檔名。"
  (let ((file (expand-file-name name root)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert "// initial\n"))
    file))

(defun tf-mv-g-root (root)
  "將測試工作台 ROOT 切換為 Gradle。"
  (rename-file (expand-file-name tf-mv-pom root) (expand-file-name tf-mv-g-file root)))

(defun tf-mv-g-option (root &optional fields)
  "建立 ROOT 的 Gradle 選項，FIELDS 可指定不同的工具與根檔名。"
  (make-traceforge-gradle-option
   :root root :session (traceforge-trust-ui-session)
   :java (or (plist-get fields :java) "C:/Program Files/測試 JDK/bin/java.exe")
   :home (or (plist-get fields :home) "C:/工具 目錄/gradle-8.5/")
   :settings (or (plist-get fields :settings) tf-mv-g-file)
   :build (plist-get fields :build) :cache (plist-get fields :cache)))

(defmacro tf-mv-gradle (&rest body)
  "在已辨認 Gradle、尚未授權的測試工作台執行 BODY。"
  (declare (indent 0))
  `(tf-mv
     (tf-mv-g-root root)
     (setq tf-mv-item (tf-mv-g-option root))
     ,@body))

(defun tf-mv-g-dialog ()
  "透過載入提示開啟 Gradle 的確認視窗。"
  (tf-mv-change)
  (tf-mv-link tf-mv-g-load)
  (tf-mv-wait)
  (should (frame-parent))
  (should (string-search tf-mv-g-load (buffer-string))))

(defun tf-mv-g-ready (source)
  "模擬已獲准且 SOURCE 已納入 Gradle。"
  (setq tf-mv-allowed tf-mv-item tf-mv-general 'ready
        tf-mv-states (list (cons source tf-mv-g-state))))

(ert-deftest tf-mv-g-enable ()
  "重複啟用時同時開放兩個系統，停用後先撤銷再停止。"
  (tf-mv
    (traceforge-maven-mode 1)
    (should (and tf-mv-enabled tf-mv-g-enabled))
    (traceforge-maven-mode -1)
    (should-not (or tf-mv-enabled tf-mv-g-enabled))
    (should (equal '(stop) (mapcar #'car tf-mv-events)))))

(ert-deftest tf-mv-g-late-failure ()
  "最後一個監聽無法裝上時也要完整回復。"
  (tf-mv-home
    (require 'traceforge-java-workspace)
    (let ((add (symbol-function 'add-hook))
          (hooks traceforge-lsp-state-hook))
      (cl-letf (((symbol-function 'add-hook)
                 (lambda (hook &rest args)
                   (when (eq hook 'traceforge-workbench-stop-hook) (error "停止監聽失敗"))
                   (apply add hook args))))
        (should-error (traceforge-maven-mode 1)))
      (should-not traceforge-maven-mode)
      (should-not traceforge-actions-build-system-function)
      (should-not (or traceforge-java-workspace--enabled traceforge-java-workspace--gradle))
      (should (equal hooks traceforge-lsp-state-hook))
      (dolist (id tf-mv-ids) (should-not (assoc id (traceforge-actions-catalog)))))))

(ert-deftest tf-mv-g-name-memory ()
  "動作名稱只讀有效選項，不查服務或磁碟。"
  (tf-mv-gradle
    (let ((reject (lambda (&rest _) (ert-fail "只可讀取已知的選項"))))
      (cl-letf (((symbol-function 'file-exists-p) reject)
                ((symbol-function 'file-regular-p) reject)
                ((symbol-function 'directory-files) reject)
                ((symbol-function 'traceforge-java-lsp-import-status) reject))
        (should (equal tf-mv-g-name (traceforge-actions-name tf-mv-sync)))))
    (should-not tf-mv-events)))

(ert-deftest tf-mv-g-name-revoke ()
  "撤銷信任後，舊選項不能提供動作名稱。"
  (tf-mv-gradle
    (should (equal tf-mv-g-name (traceforge-actions-name tf-mv-sync)))
    (traceforge-trust-update (list (cons root 'preview)))
    (should (equal "Sync Changes" (traceforge-actions-name tf-mv-sync)))))

(ert-deftest tf-mv-g-name-root ()
  "工作台根切換後不沿用舊名稱。"
  (tf-mv-gradle
    (should (equal tf-mv-g-name (traceforge-actions-name tf-mv-sync)))
    (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () base)))
      (should (equal "Sync Changes" (traceforge-actions-name tf-mv-sync))))))

(ert-deftest tf-mv-g-name-disable ()
  "停用後不再提供工作區的名稱。"
  (tf-mv-gradle
    (should (equal tf-mv-g-name (traceforge-actions-name tf-mv-sync)))
    (traceforge-maven-mode -1)
    (should-not traceforge-actions-build-system-function)
    (should (equal "Sync Changes" (traceforge-actions-name tf-mv-sync)))))

(ert-deftest tf-mv-g-name-replaced ()
  "停用不影響其他模組後來設定的提供者。"
  (tf-mv-gradle
    (should (equal tf-mv-g-name (traceforge-actions-name tf-mv-sync)))
    (let ((traceforge-actions-build-system-function (lambda () 'maven)))
      (traceforge-maven-mode -1)
      (should (equal "Sync Maven Changes" (traceforge-actions-name tf-mv-sync))))))

(defun tf-mv-search-by (name)
  "開啟實際動作搜尋視窗，依 NAME 找到同步鍵並執行。"
  (traceforge-search-mode 1)
  (traceforge-actions-execute "GotoAction")
  (erase-buffer)
  (insert (downcase name))
  (tf-mv-wait)
  (should (frame-parent))
  (with-current-buffer traceforge-search--results
    (should (string-search name (buffer-string)))
    (should (string-search "Ctrl+Shift+O" (buffer-string))))
  (call-interactively (key-binding [return]))
  (tf-mv-wait))

(ert-deftest tf-mv-g-search-maven ()
  "開啟搜尋視窗仍能取得 Maven 選項並執行共用同步。"
  (tf-mv
    (setq tf-mv-item (tf-mv-option root) tf-mv-allowed tf-mv-item
          tf-mv-states (list (cons first tf-mv-included)) tf-mv-general 'ready)
    (tf-mv-search-by "Sync Maven Changes")
    (should (eq home (selected-frame)))
    (should (equal (car tf-mv-events) (cons 'reload first)))))

(ert-deftest tf-mv-g-search-gradle ()
  "開啟搜尋視窗仍能取得 Gradle 選項並執行共用同步。"
  (tf-mv-gradle
    (tf-mv-g-ready first)
    (tf-mv-search-by tf-mv-g-name)
    (should (eq home (selected-frame)))
    (should (equal (car tf-mv-events) (cons 'reload first)))
    (should (tf-mv-message-p "已要求重新載入 Gradle"))
    (should-not (tf-mv-message-p tf-mv-g-state))))

(ert-deftest tf-mv-g-specific ()
  "兩個 Maven 專用動作在 Gradle 根目錄不準備 Java。"
  (tf-mv-gradle
    (dolist (id (list tf-mv-reload tf-mv-all))
      (let ((err (should-error (traceforge-actions-execute id) :type 'user-error)))
        (should (string-search tf-mv-g-name (error-message-string err)))))
    (should-not tf-mv-events)))

(ert-deftest tf-mv-g-mixed ()
  "根目錄同時有 POM 和 Gradle 建置檔時不選邊。"
  (tf-mv
    (tf-mv-g-file root "build.gradle.kts")
    (tf-mv-reject "混用")))

(ert-deftest tf-mv-g-missing ()
  "只有建置檔時明示需要 settings.gradle。"
  (tf-mv
    (rename-file pom (expand-file-name "build.gradle" root))
    (tf-mv-reject "settings.gradle")))

(ert-deftest tf-mv-g-two-settings ()
  "兩份根設定檔不能用來同步。"
  (tf-mv-gradle
    (tf-mv-g-file root "settings.gradle")
    (tf-mv-reject "重複")))

(ert-deftest tf-mv-g-two-builds ()
  "兩份根建置檔不能用來同步。"
  (tf-mv-gradle
    (tf-mv-g-file root "build.gradle")
    (tf-mv-g-file root "build.gradle.kts")
    (tf-mv-reject "重複")))

(defun tf-mv-dirty (root name)
  "在 ROOT 修改 NAME，再回到原始碼。"
  (tf-mv-g-file root name)
  (let ((tab (tf-mv-open root name)))
    (insert "// 未儲存\n")
    (tf-mv-open root tf-mv-main)
    tab))

(defun tf-mv-g-block (root name)
  "有未儲存的 NAME 時不能同步 ROOT，且不寫入磁碟。"
  (let ((tab (tf-mv-dirty root name)))
    (tf-mv-reject "儲存")
    (should (buffer-modified-p tab))
    (with-temp-buffer
      (insert-file-contents (buffer-file-name tab))
      (should (equal "// initial\n" (buffer-string))))))

(ert-deftest tf-mv-g-dirty-groovy ()
  "未儲存的子模組 Groovy 腳本阻止同步。"
  (tf-mv-gradle (tf-mv-g-block root "app/PLUGIN.GRADLE")))

(ert-deftest tf-mv-g-dirty-kotlin ()
  "未儲存的子模組 Kotlin 腳本阻止同步。"
  (tf-mv-gradle (tf-mv-g-block root "app/Build.gradle.KTS")))

(ert-deftest tf-mv-g-dirty-properties ()
  "未儲存的 Gradle 屬性檔阻止同步。"
  (tf-mv-gradle (tf-mv-g-block root "gradle.Properties")))

(ert-deftest tf-mv-g-dirty-versions ()
  "未儲存的版本目錄阻止同步。"
  (tf-mv-gradle (tf-mv-g-block root "gradle/libs.versions.toml")))

(ert-deftest tf-mv-g-unrelated-pom ()
  "Gradle 同步不受其他子目錄未儲存的 POM 影響。"
  (tf-mv-gradle
    (tf-mv-dirty root "other/pom.xml")
    (tf-mv-g-ready first)
    (tf-mv-action)
    (should (equal (car tf-mv-events) (cons 'reload first)))))

(ert-deftest tf-mv-g-unrelated-build ()
  "Maven 同步不受其他子目錄未儲存的 Gradle 建置檔影響。"
  (tf-mv
    (tf-mv-dirty root "other/build.gradle")
    (setq tf-mv-states (list (cons first tf-mv-included)))
    (tf-mv-action)
    (should (equal (car tf-mv-events) (cons 'reload first)))))

(ert-deftest tf-mv-g-stale ()
  "磁碟已換回 Maven 時，不能使用舊 Gradle 選項。"
  (tf-mv-gradle
    (rename-file (expand-file-name tf-mv-g-file root) pom)
    (tf-mv-reject tf-mv-g-change)))

(ert-deftest tf-mv-g-switched-prepare ()
  "非同步準備完成時系統改變，即使新選項有效也應取消。"
  (tf-mv
    (traceforge-actions-execute tf-mv-all)
    (tf-mv-g-root root)
    (setq tf-mv-item (tf-mv-g-option root))
    (tf-mv-wait)
    (should (tf-mv-message-p tf-mv-g-change))
    (should (equal '(prepare) (mapcar #'car tf-mv-events)))
    (should-not (frame-parent))))

(ert-deftest tf-mv-g-switched-wait ()
  "非同步等待工作區時改為 Maven，不接續確認。"
  (tf-mv-gradle
    (setq tf-mv-item nil)
    (tf-mv-action)
    (should (= 1 (tf-mv-count 'restart)))
    (rename-file (expand-file-name tf-mv-g-file root) pom)
    (setq tf-mv-item (tf-mv-option root))
    (tf-mv-change)
    (should (tf-mv-message-p tf-mv-g-change))
    (should-not (frame-parent))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-g-wrong-result ()
  "Gradle 重新檢查立即回報 Maven 舊選項，不開啟錯誤的確認視窗。"
  (tf-mv-gradle
    (setq tf-mv-item nil tf-mv-start (lambda () (setq tf-mv-item (tf-mv-option root))))
    (tf-mv-action)
    (should (= 1 (tf-mv-count 'restart)))
    (should (tf-mv-message-p tf-mv-g-change))
    (should-not (frame-parent))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-g-intent ()
  "手動同步尚無選項的 Gradle 專案，重查後顯示確認。"
  (tf-mv-gradle
    (setq tf-mv-item nil)
    (tf-mv-action)
    (should (= 1 (tf-mv-count 'restart)))
    (setq tf-mv-item (tf-mv-g-option root))
    (tf-mv-change)
    (should (frame-parent))
    (should (string-search tf-mv-g-load (buffer-string)))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-g-banner ()
  "提示列使用 Gradle 名稱，略過後仍能用共用快捷鍵載入。"
  (tf-mv-gradle
    (tf-mv-change)
    (should (string-search "Gradle '測試 A' build scripts found" (tf-mv-header)))
    (should (string-search tf-mv-g-load (tf-mv-header)))
    (should (eq first (current-buffer)))
    (tf-mv-link tf-mv-skip)
    (setq tf-mv-item (tf-mv-g-option root))
    (tf-mv-change)
    (should-not (string-search tf-mv-g-load (tf-mv-header)))
    (execute-kbd-macro (kbd tf-mv-key))
    (tf-mv-wait)
    (should (frame-parent))
    (should (string-search tf-mv-g-load (buffer-string)))
    (execute-kbd-macro [escape])
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-g-reshow ()
  "相同專案及信任期間內，任一工具或建置選項變動後都再次提示。"
  (tf-mv-gradle
    (let ((original tf-mv-item))
      (tf-mv-change)
      (tf-mv-link tf-mv-skip)
      (dolist (fields '((:cache "c:/deps/") (:home "c:/g/") (:java "c:/jdk/bin/java.exe")
                        (:settings "settings.gradle") (:build "build.gradle")))
        (setq tf-mv-item (tf-mv-g-option root fields))
        (tf-mv-change)
        (should (string-search tf-mv-g-load (tf-mv-header)))
        (setq tf-mv-item original)
        (tf-mv-change)
        (should-not (string-search tf-mv-g-load (tf-mv-header)))))))

(defun tf-mv-g-read ()
  "逐行捲動，合併所有可見的確認文字，並檢查按鈕保持可見。"
  (execute-kbd-macro [home])
  (let ((seen (string-join (butlast (split-string (buffer-string) "\n") 2)))
        previous (remaining 100))
    (while (and (> remaining 0) (not (equal (buffer-string) previous)))
      (setq previous (buffer-string))
      (redisplay t)
      (let ((size (window-text-pixel-size nil (point-min) (point-max) t 4000)))
        (should (<= (car size) (window-body-width nil t)))
        (should (<= (cdr size) (window-body-height nil t))))
      (should (string-search "Cancel" previous))
      (execute-kbd-macro [down])
      (let ((line (car (last (split-string (buffer-string) "\n") 3))))
        (setq seen (concat seen "\n" line)))
      (cl-decf remaining))
    (should (> remaining 0))
    (replace-regexp-in-string "[ \n]" "" seen)))

(defconst tf-mv-gr-title "Build and Run Gradle Project" "Gradle 專案執行標題。")
(defconst tf-mv-gr-risk
  '("每次執行都會要求 Gradle 建置。建置腳本、外掛和主程式可讀寫專案內外的檔案、連網及啟動其他程式。離線模式不提供沙箱隔離。"
    "本次信任期間，即使建置腳本、外掛或程式已修改，也會直接執行，不再詢問。"
    "許可適用於本專案的所有主類別。專案、Java、Gradle、相依快取或根檔名改變時，會重新詢問。"
    "停止後，已開始的 Gradle 工作仍可能繼續。工作台關閉後，背景程序可能再存留 10 分鐘。")
  "不用捲動即可讀完的執行風險與許可範圍。")

(defun tf-mv-gr-info (root item)
  "建立 ROOT 的 Gradle 執行確認資料，附上 ITEM 和只供 Maven 使用的變更標記。"
  (list :root root :java (traceforge-gradle-option-java item) :gradle item :changed t))

(defun tf-mv-gr-fit ()
  "核對 Gradle 標題、尺寸、風險與預設選取的按鈕。"
  (let* ((op traceforge-maven--dialog)
         (visible (string-replace "\n " "" (buffer-string)))
         (buttons (car (last (split-string (buffer-string) "\n" t)))))
    (should (string-search tf-mv-gr-title visible))
    (should (eq (traceforge-maven-operation-system op) 'gradle))
    (should (equal (traceforge-maven--dialog-size op) '(620 . 500)))
    (should (<= (window-body-width nil t) (traceforge-popup-px 620)))
    (should (<= (window-body-height nil t) (traceforge-popup-px 500)))
    (dolist (part tf-mv-gr-risk) (should (string-search part visible)))
    (should (string-search tf-mv-execute buttons))
    (should (string-search "Cancel" buttons))
    (should (eq traceforge-maven--focus 'cancel))))

(ert-deftest tf-mv-gr-themes ()
  "深淺主題都顯示執行範圍及核准的工具，沒有 Maven 或匯入專用提示。"
  (tf-mv-run-dialog
    (let* ((original (traceforge-appearance-current))
           (item (tf-mv-g-option root '(:build "build.gradle" :cache "C:/相依 快取/"))))
      (setq info (tf-mv-gr-info root item))
      (unwind-protect
          (dolist (theme '("Islands Light" "Islands Dark"))
            (traceforge-appearance-apply (list :theme theme))
            (funcall show)
            (tf-mv-gr-fit)
            (let ((text (tf-mv-g-read)))
              (dolist (part (list root tf-mv-g-file "build.gradle" "Gradle 8.5"
                                  (traceforge-gradle-option-java item) (traceforge-gradle-option-home item)
                                  (traceforge-gradle-option-cache item)))
                (should (string-search (string-replace " " "" part) text)))
              (dolist (part (list tf-mv-changed "Maven" "重啟服務" "同步"))
                (should-not (string-search part text))))
            (execute-kbd-macro [escape])
            (tf-mv-cancelled home))
        (traceforge-appearance-apply original)))
    (should (equal replies '(nil nil)))))

(ert-deftest tf-mv-gr-optional ()
  "未設定的根建置檔與相依快取有明確標示。"
  (tf-mv-run-dialog
    (setq info (tf-mv-gr-info root (tf-mv-g-option root)))
    (funcall show)
    (let ((text (tf-mv-g-read)))
      (should (string-search "唯讀相依快取未設定" text))
      (should (string-search "根建置檔無" text)))
    (execute-kbd-macro [escape])
    (should (equal replies '(nil)))))

(ert-deftest tf-mv-gr-scroll ()
  "長快取路徑可捲到尾端，控制字元顯示碼位。"
  (tf-mv-run-dialog
    (let ((cache (concat "C:/\u202e" (make-string 220 ?長) "/末端/")))
      (setq info (tf-mv-gr-info root (tf-mv-g-option root (list :cache cache))))
      (funcall show)
      (should-not (string-search "/末端/" (buffer-string)))
      (let ((text (tf-mv-g-read)))
        (should (string-search "[U+202E]" text))
        (should (string-search "/末端/" text))))
    (execute-kbd-macro [escape])
    (should (equal replies '(nil)))))

(ert-deftest tf-mv-gr-keys ()
  "預設取消，Tab 後 Enter 可同意。回收舊視窗不能重複答覆。"
  (tf-mv-run-dialog
    (setq info (tf-mv-gr-info root (tf-mv-g-option root)))
    (dolist (keys '([escape] [M-f4] [return] [tab return]))
      (let ((close (funcall show)))
        (when (memq 'return (append keys nil)) (tf-mv-wait 1.05))
        (execute-kbd-macro keys)
        (funcall close)
        (tf-mv-cancelled home)))
    (should (equal replies '(t nil nil nil)))))

(ert-deftest tf-mv-gr-close ()
  "撤銷信任或停用時只取消一次，呼叫端主動撤回不答覆。"
  (dolist (event '(revoke disable withdraw))
    (tf-mv-run-dialog
      (setq info (tf-mv-gr-info root (tf-mv-g-option root)))
      (let ((close (funcall show)))
        (pcase event
          ('revoke (traceforge-trust-update (list (cons root 'preview))))
          ('disable (traceforge-maven-mode -1)))
        (funcall close)
        (tf-mv-cancelled home)
        (should (equal replies (unless (eq event 'withdraw) '(nil))))))))

(defmacro tf-mv-gr-reject (name &rest setup)
  "確認 SETUP 準備的無效資料會被拒絕，NAME 為測試名稱。"
  (declare (indent 1))
  `(ert-deftest ,name ()
     (tf-mv-run-dialog
       (let ((item (tf-mv-g-option root)))
         (setq info (tf-mv-gr-info root item))
         (cl-progv '(features) (list (copy-sequence features))
           ,@setup
           (let ((err (should-error (funcall show) :type 'user-error)))
             (should (string-search "Gradle" (error-message-string err))))
           (should-not replies)
           (should-not traceforge-maven--dialog))))))

(tf-mv-gr-reject tf-mv-gr-nil (plist-put info :gradle nil))
(tf-mv-gr-reject tf-mv-gr-type (plist-put info :gradle (tf-mv-option root)))
(tf-mv-gr-reject tf-mv-gr-session
  (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () (list t))))
    (plist-put info :gradle (tf-mv-g-option root))))
(tf-mv-gr-reject tf-mv-gr-root (plist-put info :gradle (tf-mv-g-option base)))
(tf-mv-gr-reject tf-mv-gr-java (plist-put info :java java))
(tf-mv-gr-reject tf-mv-gr-module
  (setq features (delq 'traceforge-java-workspace features))
  (should-not (featurep 'traceforge-java-workspace)))

(ert-deftest tf-mv-g-details ()
  "確認包含實際路徑、兩份根檔名和執行風險。"
  (tf-mv-gradle
    (tf-mv-g-file root "build.gradle")
    (setq tf-mv-item (tf-mv-g-option root '(:build "build.gradle" :cache "C:/相依 快取/")))
    (tf-mv-g-dialog)
    (let ((text (tf-mv-g-read)))
      (dolist (part (list root "C:/相依 快取/" tf-mv-g-file "build.gradle"
                          (traceforge-gradle-option-java tf-mv-item)
                          (traceforge-gradle-option-home tf-mv-item)
                          "Gradle 8.5" "建置腳本" "外掛" "讀寫專案內外" "連網" "啟動其他程式"
                          "離線" "沙箱" "本視窗" "信任" "設定相同" "同步" "重啟服務"
                          "修改後" "沒有修改" "不再詢問" "停止服務" "仍可能繼續"))
        (should (string-search (string-replace " " "" part) text))))
    (should-not tf-mv-allowed)))

(ert-deftest tf-mv-g-optional ()
  "未指定快取和根建置檔時不捏造路徑。"
  (tf-mv-gradle
    (tf-mv-g-dialog)
    (let ((text (tf-mv-g-read)))
      (should (string-search "唯讀相依快取未設定" text))
      (should (string-search "根建置檔無" text))
      (should-not (string-search "Maven" text)))))

(ert-deftest tf-mv-g-small ()
  "主視窗較小時可捲到超長的相依快取路徑及根檔名。"
  (tf-mv-gradle
    (let ((width (frame-width)) (height (frame-height))
          (cache (concat "C:/deps/" (make-string 140 ?長) "/尾端/")))
      (unwind-protect
          (progn
            (set-frame-size home 85 23)
            (setq tf-mv-item (tf-mv-g-option root (list :cache cache)))
            (tf-mv-g-dialog)
            (should (string-search "捲動" (buffer-string)))
            (let ((text (tf-mv-g-read)))
              (should (string-search cache text))
              (should (string-search tf-mv-g-file text))))
        (when (frame-parent) (execute-kbd-macro [escape]))
        (set-frame-size home width height)))))

(ert-deftest tf-mv-g-cancel ()
  "Gradle 預設選取 Cancel，取消不授權。"
  (tf-mv-gradle
    (tf-mv-g-dialog)
    (tf-mv-wait 1.05)
    (execute-kbd-macro [return])
    (tf-mv-cancelled home)))

(ert-deftest tf-mv-g-grant ()
  "明確載入時只授權原本選項一次，並重啟原始碼分頁。"
  (tf-mv-gradle
    (tf-mv-g-dialog)
    (tf-mv-accept)
    (should (eq first (current-buffer)))
    (should (eq tf-mv-item tf-mv-allowed))
    (should (equal '(restart allow prepare) (mapcar #'car tf-mv-events)))
    (should (eq first (cdar tf-mv-events)))))

(ert-deftest tf-mv-g-switch-dialog ()
  "確認期間磁碟改回 Maven，不能將舊要求轉給新系統。"
  (tf-mv-gradle
    (tf-mv-g-dialog)
    (rename-file (expand-file-name tf-mv-g-file root) pom)
    (tf-mv-accept)
    (tf-mv-cancelled home)
    (should (tf-mv-message-p tf-mv-g-change))))

(ert-deftest tf-mv-g-dirty-dialog ()
  "開啟確認後修改設定檔，載入前再次檢查。"
  (tf-mv-gradle
    (let ((file (tf-mv-open root tf-mv-g-file)))
      (tf-mv-g-dialog)
      (with-current-buffer file (insert "// 尚未儲存"))
      (tf-mv-accept)
      (tf-mv-cancelled home)
      (should (tf-mv-message-p "儲存")))))

(ert-deftest tf-mv-g-restart ()
  "有效許可遇到未連線文件，直接重查且不再授權。"
  (tf-mv-gradle
    (setq tf-mv-allowed tf-mv-item)
    (tf-mv-action)
    (should (equal '(restart prepare) (mapcar #'car tf-mv-events)))
    (should-not (frame-parent))))

(ert-deftest tf-mv-g-state ()
  "進度不能略過，已納入時清除進度並提示一次。"
  (tf-mv-gradle
    (tf-mv-g-ready first)
    (setf (alist-get first tf-mv-states) tf-mv-g-busy)
    (tf-mv-change)
    (should (string-search tf-mv-g-busy (tf-mv-header)))
    (should-not (string-search tf-mv-hide (tf-mv-header)))
    (setf (alist-get first tf-mv-states) tf-mv-g-state)
    (tf-mv-change)
    (should (tf-mv-message-p tf-mv-g-state))
    (should-not (string-search "Gradle" (tf-mv-header)))
    (setq tf-mv-log nil)
    (tf-mv-change)
    (should-not (tf-mv-message-p tf-mv-g-state))))

(ert-deftest tf-mv-g-loading ()
  "匯入中不發送重複同步要求。"
  (tf-mv-gradle
    (tf-mv-g-ready first)
    (setq tf-mv-general 'starting)
    (setf (alist-get first tf-mv-states) tf-mv-g-busy)
    (tf-mv-action)
    (should (tf-mv-message-p tf-mv-g-busy))
    (should (zerop (tf-mv-count 'reload)))))

(ert-deftest tf-mv-g-issue ()
  "缺件與失敗可分別關閉，恢復時不誤報同步成功。"
  (tf-mv-gradle
    (tf-mv-g-ready first)
    (dolist (state '("Gradle 缺件。tools" "Gradle 匯入失敗。build.gradle"))
      (setf (alist-get first tf-mv-states) state)
      (tf-mv-change)
      (should (string-search state (tf-mv-header)))
      (tf-mv-link tf-mv-hide)
      (tf-mv-change)
      (should-not (string-search state (tf-mv-header))))
    (setf (alist-get first tf-mv-states) tf-mv-g-state)
    (tf-mv-change)
    (should-not (tf-mv-message-p tf-mv-g-state))))

(defun tf-mv-run ()
  "以 Windows 原生視窗執行 Maven 和 Gradle 操作測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size (selected-frame) 156 42)
  (let ((stats (ert-run-tests-batch "^tf-mv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-mv-run 95)
