;;; traceforge-java-workspace.el --- Java 工作區檢查 -*- lexical-binding: t; -*-
(eval-and-compile
  (unless (featurep 'traceforge-workspace)
    (let ((file (or (bound-and-true-p byte-compile-current-file) load-file-name)))
      (load (expand-file-name "traceforge-workspace.el" (file-name-directory file)) nil t t))))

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

(defun traceforge-java-workspace--tools (root paths)
  "核對 ROOT 外的 PATHS，啟動檔與共用設定須來自同一份安裝。"
  (when (= (length paths) 3)
    (let ((java (aref paths 0)) (jar (aref paths 1)) (config (aref paths 2)))
      (when (and (traceforge-workspace-tool-p root java "/bin/java.exe")
                 (traceforge-workspace-tool-p root jar traceforge-java-workspace--jar)
                 (traceforge-workspace-tool-p root config traceforge-java-workspace--config)
                 (string-equal-ignore-case
                  (substring jar 0 (- (length traceforge-java-workspace--jar)))
                  (substring config 0 (- (length traceforge-java-workspace--config)))))
        (mapcar (lambda (path) (concat (downcase (substring path 0 1)) (substring path 1)))
                paths)))))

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

(defun traceforge-java-workspace--reason (code)
  "只把已知的 CODE 轉成操作提示。"
  (when (stringp code)
    (pcase (split-string code "-")
      (`(,kind) (cdr (assoc kind traceforge-java-workspace--hints)))
      (`("jdk" ,kind)
       (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
         (format "JDK 無法使用。%s。請檢查 TRACEFORGE_JAVA_HOME" hint)))
      (`("jdtls" ,kind)
       (when-let* ((hint (cdr (assoc kind traceforge-java-workspace--hints))))
         (format "JDT LS 無法使用。%s。請執行 scripts/install-jdtls.ps1" hint)))
      (`("marker" ,name)
       (when (member name traceforge-java-workspace--markers)
         (format "尚未支援匯入 %s" name))))))

(defconst traceforge-java-workspace--plan
  (make-traceforge-workspace-plan
   :label "Java" :validate #'traceforge-java-workspace--validate
   :script 'traceforge-java-workspace-script :timeout 'traceforge-java-workspace--timeout
   :variable "TRACEFORGE_JAVA_PATHS" :tools #'traceforge-java-workspace--tools
   :reason #'traceforge-java-workspace--reason)
  "Java 工作區檢查規格。")

(defun traceforge-java-workspace-check (callback)
  "以 CALLBACK 接收工作台根、Java、啟動檔、共用設定或失敗原因。"
  (unless (functionp callback) (user-error "請提供接收查詢結果的函式"))
  (traceforge-workspace-check
   traceforge-java-workspace--plan
   (lambda (tools reason)
     (if (and tools (not (equal (car tools) (traceforge-workbench-root))))
         (funcall callback nil "路徑查詢回報格式錯誤")
       (funcall callback tools reason)))))

(defun traceforge-java-workspace-cancel ()
  "取消目前文件的查詢，不通知回呼。"
  (traceforge-workspace-cancel))

(provide 'traceforge-java-workspace)
;;; traceforge-java-workspace.el ends here
