;;; traceforge-java-workspace.el --- Java 工作區檢查 -*- lexical-binding: t; -*-
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(cl-defstruct traceforge-maven-option
  "一次工作區檢查所得的 Maven 選項。"
  root repository mirror settings session)

(defvar traceforge-java-workspace--enabled nil "目前開放 Maven 辨認的期間。")
(defvar traceforge-java-workspace--option nil "最近一次核對的 Maven 選項。")
(defvar traceforge-java-workspace--allowed nil "是否確認過目前的儲存庫與鏡像。")

(defun traceforge-java-workspace-maven-enable (enabled)
  "以 ENABLED 開關 Maven 辨認，停用時撤銷許可。"
  (if enabled
      (unless traceforge-java-workspace--enabled
        (setq traceforge-java-workspace--enabled (make-symbol "maven")))
    (setq traceforge-java-workspace--enabled nil
          traceforge-java-workspace--option nil
          traceforge-java-workspace--allowed nil)))

(defun traceforge-java-workspace-maven-option ()
  "取得目前工作台有效的 Maven 選項，沒有時回傳 nil。"
  (when-let* ((item traceforge-java-workspace--option)
              (session (traceforge-trust-ui-session))
              ((eq session (traceforge-maven-option-session item)))
              (root (traceforge-workbench-root))
              ((string-equal-ignore-case root (traceforge-maven-option-root item))))
    item))

(defun traceforge-java-workspace-maven-allow (option)
  "只允許目前核對的 OPTION。"
  (unless (and option (eq option (traceforge-java-workspace-maven-option)))
    (user-error "Maven 選項已失效，請重新檢查"))
  (setq traceforge-java-workspace--allowed t))

(defun traceforge-java-workspace--same-p (item other)
  "比對 ITEM 與 OTHER 所屬的信任期間和授權範圍。"
  (and (traceforge-maven-option-p item) (traceforge-maven-option-p other)
       (stringp (traceforge-maven-option-root other))
       (stringp (traceforge-maven-option-repository other))
       (eq (traceforge-maven-option-session item) (traceforge-maven-option-session other))
       (equal (traceforge-maven-option-mirror item) (traceforge-maven-option-mirror other))
       (string-equal-ignore-case (traceforge-maven-option-root item) (traceforge-maven-option-root other))
       (string-equal-ignore-case (traceforge-maven-option-repository item)
                                 (traceforge-maven-option-repository other))))

(defun traceforge-java-workspace-maven-allowed-p (option)
  "判斷 OPTION 是否已獲目前工作台授權。"
  (and traceforge-java-workspace--allowed
       (traceforge-java-workspace--same-p (traceforge-java-workspace-maven-option) option)))

(defvar traceforge-java-workspace-script nil "檢查腳本的完整路徑。")

(defvar traceforge-java-workspace--timeout 10 "單次路徑查詢的秒數上限。")

(defun traceforge-java-workspace--validate ()
  "檢查目前文件的主模式與副檔名。"
  (unless (eq major-mode 'java-mode) (user-error "需要 Java 編輯模式"))
  (unless (and buffer-file-name (string-suffix-p ".java" buffer-file-name t))
    (user-error "需要 .java 來源檔")))

(defconst traceforge-java-workspace--service "/TraceForge/tools/jdtls-1.61.0/"
  "Windows 服務安裝目錄的固定結尾。")
(defconst traceforge-java-workspace--jar
  (concat traceforge-java-workspace--service
          "plugins/org.eclipse.equinox.launcher_1.8.0.v20260804-1928.jar")
  "Equinox 啟動檔的路徑結尾。")
(defconst traceforge-java-workspace--config
  (concat traceforge-java-workspace--service "config_win/config.ini")
  "共用設定的路徑結尾。")

(defun traceforge-java-workspace--java (root paths)
  "核對 ROOT 外的 PATHS，啟動檔與共用設定須來自同一份安裝。"
  (let ((java (aref paths 0)) (jar (aref paths 1)) (config (aref paths 2)))
    (when (and (traceforge-workspace-tool-p root java "/bin/java.exe")
               (traceforge-workspace-tool-p root jar traceforge-java-workspace--jar)
               (traceforge-workspace-tool-p root config traceforge-java-workspace--config)
               (string-equal-ignore-case
                (substring jar 0 (- (length traceforge-java-workspace--jar)))
                (substring config 0 (- (length traceforge-java-workspace--config)))))
      (mapcar (lambda (path) (concat (downcase (substring path 0 1)) (substring path 1)))
              paths))))

(defun traceforge-java-workspace--settings (root fields)
  "核對 ROOT 外的儲存庫和 FIELDS 的鏡像及個人設定檔狀態。"
  (pcase fields
    (`["maven" ,(and (pred stringp) repo) ,mirror ,(and (or 't :false) settings)]
     (let ((case-fold-search nil))
       (when (and (> (length repo) 3)
                  (not (directory-name-p repo))
                  (traceforge-workspace-tool-p root repo "")
                  (not (string-equal-ignore-case root (concat repo "/")))
                  (or (eq mirror :null)
                      (and (stringp mirror)
                           (string-match-p "\\`[A-Za-z0-9][A-Za-z0-9._-]\\{0,127\\}\\'" mirror))))
         (make-traceforge-maven-option
          :root root :repository (concat (downcase (substring repo 0 1)) (substring repo 1))
          :mirror (unless (eq mirror :null) mirror) :settings (eq settings t)
          :session (traceforge-trust-ui-session)))))))

(defun traceforge-java-workspace--tools (root paths)
  "依 PATHS 欄位數核對 ROOT 的 Java 工具與可選的 Maven 設定。"
  (cond ((= (length paths) 3) (traceforge-java-workspace--java root paths))
        ((and traceforge-java-workspace--enabled (= (length paths) 7))
         (when-let* ((java (traceforge-java-workspace--java root (substring paths 0 3)))
                     (option (traceforge-java-workspace--settings root (substring paths 3))))
           (append java (list option))))))

(defconst traceforge-java-workspace--markers
  '("pom.xml" "build.gradle" "build.gradle.kts" "settings.gradle" "settings.gradle.kts"
    ".project" ".classpath" ".factorypath")
  "可以顯示的建置標記名稱。")

(defconst traceforge-java-workspace--hints
  '(("drive" . "需要直接對應本機固定磁碟的路徑")
    ("link" . "路徑含接合點或符號連結")
    ("short" . "請使用完整長檔名")
    ("missing" . "找不到指定的檔案或目錄")
    ("type" . "檔案或目錄類型不符")
    ("path" . "路徑或檔名不符")
    ("project" . "工具不可位於開啟的專案內")
    ("version" . "無法辨認 JDK 版本")
    ("old" . "需要 JDK 21 以上版本")
    ("none" . "找不到可用工具。請安裝 JDK 21 並指定其目錄")
    ("query" . "查詢工具位置失敗"))
  "可辨認的路徑錯誤。")

(defconst traceforge-java-workspace--invalid "Maven 設定無法使用。"
  "需撤銷許可的檢查失敗提示開頭。")

(defun traceforge-java-workspace--invalid-reason (kind)
  "依伺服器啟動前的檢查結果 KIND 產生可採取行動的說明。"
  (let ((hint (cdr (assoc (cadr kind) traceforge-java-workspace--hints))))
    (when-let* ((text
                 (pcase kind
                   ('("pom" "root") "請另開含 pom.xml 的專案根目錄")
                   ('("mirror" "id") "請檢查 TRACEFORGE_MAVEN_MIRROR_ID，限英數開頭及英數、點、底線和連字號，最多 128 字元")
                   (`("repo" ,_) (and hint (format "%s。請檢查 TRACEFORGE_MAVEN_REPOSITORY" hint)))
                   (`("pom" ,_) (and hint (format "pom.xml %s" hint))))))
      (concat traceforge-java-workspace--invalid text))))

(defun traceforge-java-workspace--reason (code)
  "只把已知的 CODE 轉成操作提示。"
  (pcase (and (stringp code) (split-string code "-"))
    (`(,kind) (cdr (assoc kind traceforge-java-workspace--hints)))
    (`("jdk" ,kind)
     (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
       (format "JDK 無法使用。%s。請檢查 TRACEFORGE_JAVA_HOME" hint)))
    (`("jdtls" ,kind)
     (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
       (format "JDT LS 無法使用。%s。請執行 scripts/install-jdtls.ps1" hint)))
    (`("marker" ,name)
     (when (member name traceforge-java-workspace--markers)
       (format "尚未支援匯入 %s" name)))
    (kind (traceforge-java-workspace--invalid-reason kind))))

(defconst traceforge-java-workspace--plan
  (make-traceforge-workspace-plan
   :label "Java" :validate #'traceforge-java-workspace--validate
   :script 'traceforge-java-workspace-script :timeout 'traceforge-java-workspace--timeout
   :variable "TRACEFORGE_JAVA_PATHS" :tools #'traceforge-java-workspace--tools
   :reason #'traceforge-java-workspace--reason)
  "Java 工作區檢查規格。")

(defun traceforge-java-workspace--select (item)
  "依 ITEM 更新待確認的選項，只有授權範圍變動才撤銷許可。"
  (let ((previous (traceforge-java-workspace-maven-option)))
    (cond ((not (traceforge-java-workspace--same-p previous item))
           (setq traceforge-java-workspace--allowed nil
                 traceforge-java-workspace--option item))
          ((not (eq (traceforge-maven-option-settings previous)
                    (traceforge-maven-option-settings item)))
           (setq traceforge-java-workspace--option item)))))

(defvar traceforge-java-workspace--sequence 0 "所有分頁共用的工作區檢查序號。")
(defvar traceforge-java-workspace--latest '(0) "最近一次核對的序號與設定是否有效。")

(defun traceforge-java-workspace--matches-p (item)
  "判斷先前要求的 ITEM 是否符合較晚送出的檢查結果。"
  (let ((current (traceforge-java-workspace-maven-option)))
    (or (eq current item)
        (and (traceforge-java-workspace--same-p current item)
             (eq (traceforge-maven-option-settings current)
                 (traceforge-maven-option-settings item))))))

(defun traceforge-java-workspace--authorized (tools)
  "純 Java 交付 TOOLS，Maven 另須核對許可。"
  (let ((item (traceforge-java-workspace-maven-option)))
    (cond ((not (nth 4 tools)) (list tools nil))
          ((traceforge-java-workspace-maven-allowed-p item)
           (list (append (seq-take tools 4) (list item)) nil))
          (t (list nil "請按 Load 載入 Maven 專案")))))

(defun traceforge-java-workspace--result (sequence tools reason)
  "核對 SEQUENCE 與 TOOLS，回傳核准結果或 REASON。"
  (let ((late (< sequence (car traceforge-java-workspace--latest)))
        (item (nth 4 tools)))
    (cond
     (reason
      (when (and (not late) (string-prefix-p traceforge-java-workspace--invalid reason))
        (setq traceforge-java-workspace--latest (list sequence))
        (traceforge-java-workspace--select nil))
      (list nil reason))
     ((not (equal (car tools) (traceforge-workbench-root)))
      (list nil "路徑查詢回報格式錯誤"))
     ((and late (not (and (cdr traceforge-java-workspace--latest)
                          (traceforge-java-workspace--matches-p item))))
      (list nil "工作區已改變，請重新檢查"))
     (t
      (unless late
        (setq traceforge-java-workspace--latest (cons sequence t))
        (traceforge-java-workspace--select item))
      (traceforge-java-workspace--authorized tools)))))

(defun traceforge-java-workspace-check (callback)
  "以 CALLBACK 接收工作台、工具及核准選項或失敗原因。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (let ((process-environment (copy-sequence process-environment))
        (enabled traceforge-java-workspace--enabled)
        (sequence (cl-incf traceforge-java-workspace--sequence)))
    (setenv "TRACEFORGE_JAVA_MAVEN" (if enabled "1" "0"))
    (traceforge-workspace-check
     traceforge-java-workspace--plan
     (lambda (tools reason)
       (if (and enabled (not (eq enabled traceforge-java-workspace--enabled))
                (or reason (nth 4 tools)))
           (funcall callback nil "Maven 辨認已停用")
         (apply callback (traceforge-java-workspace--result sequence tools reason)))))))

(defun traceforge-java-workspace-cancel ()
  "取消目前文件的查詢，不通知回呼。"
  (traceforge-workspace-cancel))

(provide 'traceforge-java-workspace)
;;; traceforge-java-workspace.el ends here
