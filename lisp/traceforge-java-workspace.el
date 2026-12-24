;;; traceforge-java-workspace.el --- Java 工作區檢查 -*- lexical-binding: t; -*-
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

(cl-defstruct traceforge-maven-option
  "一次工作區檢查所得的 Maven 選項。"
  root repository mirror settings session)

(cl-defstruct traceforge-gradle-option
  "本次 Gradle 匯入的許可範圍。"
  root session java home cache settings build)

(defvar traceforge-java-workspace--enabled nil "目前開放 Maven 辨認的期間。")
(defvar traceforge-java-workspace--gradle nil "目前開放 Gradle 辨認的期間。")
(defvar traceforge-java-workspace--revision 0 "每次辨認開關改變時遞增。")
(defvar traceforge-java-workspace--option nil "最近一次核對的建置專案選項。")
(defvar traceforge-java-workspace--allowed nil "是否確認過目前的匯入範圍。")

(defun traceforge-java-workspace--clear ()
  "撤銷現有許可及待確認選項。"
  (setq traceforge-java-workspace--allowed nil
        traceforge-java-workspace--option nil))

(defun traceforge-java-workspace-gradle-enable (enabled)
  "以 ENABLED 開關 Gradle 辨認，停用時僅撤銷 Gradle 許可。"
  (unless (eq (not enabled) (not traceforge-java-workspace--gradle))
    (cl-incf traceforge-java-workspace--revision)
    (setq traceforge-java-workspace--gradle (and enabled (make-symbol "gradle")))
    (when (and (not enabled) (traceforge-gradle-option-p traceforge-java-workspace--option))
      (traceforge-java-workspace--clear))))

(defun traceforge-java-workspace-maven-enable (enabled)
  "以 ENABLED 開關 Maven 辨認，停用時僅撤銷 Maven 許可。"
  (unless (eq (not enabled) (not traceforge-java-workspace--enabled))
    (cl-incf traceforge-java-workspace--revision)
    (setq traceforge-java-workspace--enabled (and enabled (make-symbol "maven")))
    (when (and (not enabled) (traceforge-maven-option-p traceforge-java-workspace--option))
      (traceforge-java-workspace--clear))))

(defun traceforge-java-workspace-option ()
  "取得目前工作台在同一信任期間的有效選項。"
  (when-let* ((item traceforge-java-workspace--option)
              (session (traceforge-trust-ui-session))
              (root (traceforge-workbench-root)))
    (when (if (traceforge-gradle-option-p item)
              (and (eq session (traceforge-gradle-option-session item))
                   (string-equal-ignore-case root (traceforge-gradle-option-root item)))
            (and (eq session (traceforge-maven-option-session item))
                 (string-equal-ignore-case root (traceforge-maven-option-root item))))
      item)))

(defun traceforge-java-workspace-maven-option ()
  "取得目前工作台有效的 Maven 選項，沒有時回傳 nil。"
  (let ((item (traceforge-java-workspace-option)))
    (and (traceforge-maven-option-p item) item)))

(defun traceforge-java-workspace-allow (option)
  "只允許目前核對的 OPTION。"
  (unless (and option (eq option (traceforge-java-workspace-option)))
    (user-error "建置選項已失效，請重新檢查"))
  (setq traceforge-java-workspace--allowed t))

(defun traceforge-java-workspace-maven-allow (option)
  "只允許目前核對的 Maven OPTION。"
  (unless (and option (eq option (traceforge-java-workspace-maven-option)))
    (user-error "Maven 選項已失效，請重新檢查"))
  (setq traceforge-java-workspace--allowed t))

(defun traceforge-java-workspace--path-equal-p (path other)
  "核對 PATH 和 OTHER，兩者都沒有指定路徑時也視為相同。"
  (or (and (null path) (null other))
      (and (stringp path) (stringp other) (string-equal-ignore-case path other))))

(defun traceforge-java-workspace--gradle-equal-p (item other)
  "比對 ITEM 和 OTHER 的 Gradle 許可範圍，兩個根檔名都已統一小寫。"
  (and (eq (traceforge-gradle-option-session item) (traceforge-gradle-option-session other))
       (equal (traceforge-gradle-option-settings item) (traceforge-gradle-option-settings other))
       (equal (traceforge-gradle-option-build item) (traceforge-gradle-option-build other))
       (traceforge-java-workspace--path-equal-p
        (traceforge-gradle-option-root item) (traceforge-gradle-option-root other))
       (traceforge-java-workspace--path-equal-p
        (traceforge-gradle-option-java item) (traceforge-gradle-option-java other))
       (traceforge-java-workspace--path-equal-p
        (traceforge-gradle-option-home item) (traceforge-gradle-option-home other))
       (traceforge-java-workspace--path-equal-p
        (traceforge-gradle-option-cache item) (traceforge-gradle-option-cache other))))

(defun traceforge-java-workspace--same-p (item other)
  "比對 ITEM 與 OTHER 所屬的信任期間和授權範圍。"
  (cond
   ((and (traceforge-gradle-option-p item) (traceforge-gradle-option-p other))
    (traceforge-java-workspace--gradle-equal-p item other))
   ((and (traceforge-maven-option-p item) (traceforge-maven-option-p other))
    (and (eq (traceforge-maven-option-session item) (traceforge-maven-option-session other))
         (equal (traceforge-maven-option-mirror item) (traceforge-maven-option-mirror other))
         (traceforge-java-workspace--path-equal-p
          (traceforge-maven-option-root item) (traceforge-maven-option-root other))
         (traceforge-java-workspace--path-equal-p
          (traceforge-maven-option-repository item) (traceforge-maven-option-repository other))))))

(defun traceforge-java-workspace-allowed-p (option)
  "判斷 OPTION 是否已獲目前工作台授權。"
  (and traceforge-java-workspace--allowed
       (traceforge-java-workspace--same-p (traceforge-java-workspace-option) option)))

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

(defun traceforge-java-workspace--directory (root name)
  "核對 ROOT 外的目錄 NAME，統一磁碟代號大小寫。"
  (when (and (stringp name) (> (length name) 3) (not (directory-name-p name))
             (traceforge-workspace-tool-p root name "")
             (not (string-equal-ignore-case root (concat name "/"))))
    (concat (downcase (substring name 0 1)) (substring name 1))))

(defun traceforge-java-workspace--settings (root fields)
  "核對 ROOT 外的儲存庫和 FIELDS 的鏡像及個人設定檔狀態。"
  (pcase fields
    (`["maven" ,(and (pred stringp) repo) ,mirror ,(and (or 't :false) settings)]
     (let ((case-fold-search nil)
           (directory (traceforge-java-workspace--directory root repo)))
       (when (and directory
                  (or (eq mirror :null)
                      (and (stringp mirror)
                           (string-match-p "\\`[A-Za-z0-9][A-Za-z0-9._-]\\{0,127\\}\\'" mirror))))
         (make-traceforge-maven-option
          :root root :repository directory
          :mirror (unless (eq mirror :null) mirror) :settings (eq settings t)
          :session (traceforge-trust-ui-session)))))))

(defun traceforge-java-workspace--gradle-option (root java fields)
  "依 ROOT、已核對的 JAVA 與 FIELDS 建立待確認範圍。"
  (pcase fields
    (`["gradle" ,dist ,deps ,settings ,build]
     (when-let* ((home (traceforge-java-workspace--directory root dist))
                 ((member settings '("settings.gradle" "settings.gradle.kts")))
                 ((or (eq build :null) (member build '("build.gradle" "build.gradle.kts")))))
       (let ((cache (traceforge-java-workspace--directory root deps)))
         (when (or (eq deps :null) cache)
           (make-traceforge-gradle-option
            :root root :session (traceforge-trust-ui-session) :java java
            :home home :cache cache :settings settings :build (unless (eq build :null) build))))))))

(defun traceforge-java-workspace--tools (root paths)
  "核對 ROOT 的 Java 工具與 PATHS 夾帶的建置設定。開關由交付端比對。"
  (when (memq (length paths) '(3 7 8))
    (when-let* ((java (traceforge-java-workspace--java root (substring paths 0 3))))
      (if (= (length paths) 3) java
        (when-let* ((fields (substring paths 3))
                    (option (if (= (length fields) 4)
                                (traceforge-java-workspace--settings root fields)
                              (traceforge-java-workspace--gradle-option root (car java) fields))))
          (append java (list option)))))))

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
  "Maven 設定錯誤的統一提示。")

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

(defconst traceforge-java-workspace--gradle-invalid "Gradle 設定無法使用。"
  "根目錄或 Gradle 來源失效的統一提示。")

(defun traceforge-java-workspace--marker-reason (detail)
  "依建置標記的 DETAIL 說明有衝突或無法採用的檔案。"
  (pcase detail
    ('("mixed") "Maven 與 Gradle 標記並存，請另開單一建置系統的專案根")
    ('("settings") "請在專案根建立 settings.gradle 或另開含設定檔的專案")
    ('("sub") "請另開含 settings.gradle 或 settings.gradle.kts 的 Gradle 專案根")
    ('("pom") "請另開含 pom.xml 的 Maven 專案根")
    (`(,file "both")
     (when (member file '("build.gradle" "settings.gradle"))
       (format "%s 和 %s.kts 不可並存" file file)))
    (`(,file ,problem)
     (when-let* (((member file traceforge-java-workspace--markers))
                 (hint (cdr (assoc problem traceforge-java-workspace--hints))))
       (format "%s %s" file hint)))))

(defun traceforge-java-workspace--source-reason (kind)
  "說明 KIND 所指的分發目錄或唯讀快取問題。"
  (pcase-let* ((`(,source ,problem) kind)
               (hint (cdr (assoc problem traceforge-java-workspace--hints))))
    (pcase source
      ("gdist"
       (when-let* ((text (pcase problem
                           ("init" "init.d 只允許 readme.txt")
                           ("properties" "分發版不可包含 gradle.properties")
                           (_ hint))))
         (format "%s。請以 TRACEFORGE_GRADLE_HOME 指定可信的 Gradle 8.5 目錄" text)))
      ("gcache"
       (when-let* ((text (if (equal problem "busy") "副本含鎖檔或 gc.properties" hint)))
         (format "%s。請檢查 TRACEFORGE_GRADLE_DEPENDENCY_CACHE 的 Gradle 8.5 快取副本" text))))))

(defun traceforge-java-workspace--gradle-reason (kind)
  "只有根層或指定位置的錯誤 KIND 會使整個工作台許可失效。"
  (if (equal (car kind) "gchild")
      (traceforge-java-workspace--marker-reason (cdr kind))
    (when-let* ((message (if (equal (car kind) "groot")
                             (traceforge-java-workspace--marker-reason (cdr kind))
                           (traceforge-java-workspace--source-reason kind))))
      (concat traceforge-java-workspace--gradle-invalid message))))

(defun traceforge-java-workspace--reason (code)
  "只把已知的 CODE 轉成操作提示。"
  (pcase (and (stringp code) (split-string code "-"))
    (`(,kind) (cdr (assoc kind traceforge-java-workspace--hints)))
    ('("jdk" "gradle") "Gradle 8.5 需要 JDK 21。請檢查 TRACEFORGE_JAVA_HOME")
    (`("jdk" ,kind)
     (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
       (format "JDK 無法使用。%s。請檢查 TRACEFORGE_JAVA_HOME" hint)))
    (`("jdtls" ,kind)
     (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
       (format "JDT LS 無法使用。%s。請執行 scripts/install-jdtls.ps1" hint)))
    ((or `("marker" ,name) `("unmarked" ,name))
     (when (member name traceforge-java-workspace--markers)
       (format "尚未支援匯入 %s" name)))
    ((and kind (or `("groot" . ,_) `("gchild" . ,_) `("gdist" ,_) `("gcache" ,_)))
     (traceforge-java-workspace--gradle-reason kind))
    (kind (traceforge-java-workspace--invalid-reason kind))))

(defconst traceforge-java-workspace--plan
  (make-traceforge-workspace-plan
   :label "Java" :validate #'traceforge-java-workspace--validate
   :script 'traceforge-java-workspace-script :timeout 'traceforge-java-workspace--timeout
   :variable "TRACEFORGE_JAVA_PATHS" :tools #'traceforge-java-workspace--tools
   :reason #'traceforge-java-workspace--reason)
  "Java 工作區檢查規格。")

(defun traceforge-java-workspace--matches-p (item)
  "比較 ITEM 與目前選項，包含不影響許可的個人設定檔狀態。"
  (let ((current (traceforge-java-workspace-option)))
    (or (eq current item)
        (and (traceforge-java-workspace--same-p current item)
             (or (traceforge-gradle-option-p item)
                 (eq (traceforge-maven-option-settings current)
                     (traceforge-maven-option-settings item)))))))

(defun traceforge-java-workspace--select (item)
  "依 ITEM 更新待確認的選項，只有授權範圍變動才撤銷許可。"
  (unless (traceforge-java-workspace--matches-p item)
    (unless (traceforge-java-workspace--same-p (traceforge-java-workspace-option) item)
      (setq traceforge-java-workspace--allowed nil))
    (setq traceforge-java-workspace--option item)))

(defvar traceforge-java-workspace--sequence 0 "所有分頁共用的工作區檢查序號。")
(defvar traceforge-java-workspace--latest '(0) "最近一次核對的序號與設定是否有效。")

(defun traceforge-java-workspace--authorized (tools)
  "純 Java 交付 TOOLS，建置專案另須核對許可。"
  (let ((item (traceforge-java-workspace-option)))
    (cond ((not (nth 4 tools)) (list tools nil))
          ((traceforge-java-workspace-allowed-p item)
           (list (append (seq-take tools 4) (list item)) nil))
          ((traceforge-gradle-option-p item) (list nil "請按 Load Gradle Project 載入專案"))
          (t (list nil "請按 Load 載入 Maven 專案")))))

(defun traceforge-java-workspace--result (check tools reason)
  "依 CHECK 的序號與撤銷註記，交付核准的 TOOLS 或失敗原因 REASON。"
  (let* ((sequence (car check))
         (late (< sequence (car traceforge-java-workspace--latest)))
         (item (nth 4 tools)))
    (cond
     (reason
      (when (and (not late) (cdr check))
        (setq traceforge-java-workspace--latest (list sequence))
        (traceforge-java-workspace--select nil))
      (list nil reason))
     ((or (not (equal (car tools) (traceforge-workbench-root)))
          (and (traceforge-gradle-option-p item) (not traceforge-java-workspace--gradle))
          (and (traceforge-maven-option-p item) (not traceforge-java-workspace--enabled)))
      (list nil "路徑查詢回報格式錯誤"))
     ((and late (not (and (cdr traceforge-java-workspace--latest)
                          (traceforge-java-workspace--matches-p item))))
      (list nil "工作區已改變，請重新檢查"))
     (t
      (unless late
        (setq traceforge-java-workspace--latest (cons sequence t))
        (traceforge-java-workspace--select item))
      (traceforge-java-workspace--authorized tools)))))

(defun traceforge-java-workspace--switch-error (snapshot item)
  "由查詢當時的 SNAPSHOT 和回報的 ITEM 判斷設定是否已改變。"
  (pcase-let ((`(,version ,maven ,gradle) snapshot))
    (unless (= version traceforge-java-workspace--revision)
      (cond ((and maven (not (eq maven traceforge-java-workspace--enabled))
                  (or (traceforge-maven-option-p item) (and (not item) (not gradle))))
             "Maven 辨認已停用")
            ((and gradle (not (eq gradle traceforge-java-workspace--gradle))
                  (or (traceforge-gradle-option-p item) (and (not item) (not maven))))
             "Gradle 辨認已停用")
            (t "辨認設定已變更，請重新檢查")))))

(defun traceforge-java-workspace--check-plan (check)
  "將撤銷原因保留在本次 CHECK 內。共用檢查只轉送純文字的提示。"
  (let ((plan (copy-traceforge-workspace-plan traceforge-java-workspace--plan)))
    (setf (traceforge-workspace-plan-reason plan)
          (lambda (code)
            (when-let* ((reason (traceforge-java-workspace--reason code)))
              (when (member (car (split-string code "-"))
                            '("pom" "repo" "mirror" "groot" "gdist" "gcache" "unmarked"))
                (setcdr check t))
              reason)))
    plan))

(defun traceforge-java-workspace-check (callback)
  "以 CALLBACK 接收工作台、工具及核准選項或失敗原因。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (let ((process-environment (copy-sequence process-environment))
        (snapshot (list traceforge-java-workspace--revision
                        traceforge-java-workspace--enabled traceforge-java-workspace--gradle))
        (check (cons (cl-incf traceforge-java-workspace--sequence) nil)))
    (setenv "TRACEFORGE_JAVA_MAVEN" (if traceforge-java-workspace--enabled "1" "0"))
    (setenv "TRACEFORGE_JAVA_GRADLE" (if traceforge-java-workspace--gradle "1" "0"))
    (traceforge-workspace-check
     (traceforge-java-workspace--check-plan check)
     (lambda (tools reason)
       (if-let* ((changed (and (or reason (nth 4 tools))
                               (traceforge-java-workspace--switch-error snapshot (nth 4 tools)))))
           (funcall callback nil changed)
         (apply callback (traceforge-java-workspace--result check tools reason)))))))

(defun traceforge-java-workspace-cancel ()
  "取消目前文件的查詢，不通知回呼。"
  (traceforge-workspace-cancel))

(provide 'traceforge-java-workspace)
;;; traceforge-java-workspace.el ends here
