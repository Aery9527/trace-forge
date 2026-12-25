;;; traceforge-run-java.el --- 純 Java 編譯與執行設定 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

(defconst traceforge-run-java--custom "TRACEFORGE_JAVA_HOME" "工作台指定的 JDK。")
(defconst traceforge-run-java--java "bin/java.exe" "JDK 內的執行工具。")
(defconst traceforge-run-java--javac "bin/javac.exe" "JDK 內的編譯器。")
(defconst traceforge-run-java--release "release" "發行版本檔。")
(defconst traceforge-run-java--minimum 21 "最低 JDK 主版本，也是自動搜尋的版本。")
(defconst traceforge-run-java--limit 65536 "最多讀取的檔頭位元組數或編輯中的字元數。")
(defconst traceforge-run-java--module "module-info.java" "Java 模組描述檔。")
(defconst traceforge-run-java--markers
  (list "pom.xml" "build.gradle" "build.gradle.kts" "settings.gradle" "settings.gradle.kts"
        ".project" ".classpath" ".factorypath" traceforge-run-java--module)
  "需要建置模型或模組資訊的專案標記。")
(defconst traceforge-run-java--ignore
  '("CLASSPATH" "JAVA_TOOL_OPTIONS" "_JAVA_OPTIONS" "JDK_JAVAC_OPTIONS" "JDK_JAVA_OPTIONS")
  "只在編譯時排除的外部設定。")
(defconst traceforge-run-java--encoding '("-Dstdout.encoding=UTF-8" "-Dstderr.encoding=UTF-8")
  "讓編譯錯誤與主程式文字使用主控台的 UTF-8 編碼。")
(defvar traceforge-run-java--directory nil "本工作階段專用目錄。")
(defvar traceforge-run-java--pending nil "已要求清理而未能移除的產物目錄。")

(defun traceforge-run-java--path (path source)
  "核對 SOURCE 提供的 PATH，回傳本機完整路徑。"
  (unless (and (stringp path) (string-match-p "\\`[a-zA-Z]:[/\\\\]" path)
               (not (string-search "\0" path)))
    (user-error "%s 需要本機完整路徑 %s" source path))
  (expand-file-name path))

(defun traceforge-run-java--source (root file)
  "確認 FILE 為 ROOT 內可執行的來源檔。"
  (let* ((path (traceforge-run-java--path file "Java 檔案"))
         (name (file-name-nondirectory path)))
    (unless (and (string-prefix-p root path t) (string-suffix-p ".java" name) (file-regular-p path))
      (user-error "請選擇專案內現有的 .java 檔案 %s" file))
    (when (member name (list traceforge-run-java--module "package-info.java"))
      (user-error "無法直接執行 %s" name))
    (traceforge-run-java-check-encoding name "來源檔名")
    (unless (traceforge-run-java--identifier-p (file-name-base name))
      (user-error "無法從檔名取得 Java 類別名稱 %s" name))
    path))

(defun traceforge-run-java--plain (root folder)
  "由 FOLDER 向上到 ROOT，排除建置模型或模組專案。"
  (while folder
    (when-let* ((marker (seq-find (lambda (name) (file-exists-p (expand-file-name name folder)))
                                  traceforge-run-java--markers)))
      (user-error "目前只支援純 Java，尚不支援含 %s 的專案 %s" marker folder))
    (setq folder (unless (string-equal-ignore-case folder root)
                   (file-name-parent-directory folder)))))

(defun traceforge-run-java--insert-header (file)
  "取得 FILE 的檔頭，優先使用編輯中的完整範圍。"
  (let ((open (get-file-buffer file))
        (coding-system-for-read 'utf-8-unix)
        (format-alist nil) (after-insert-file-functions nil))
    (if open
        (insert (with-current-buffer open
                  (save-restriction
                    (widen)
                    (buffer-substring-no-properties
                     (point-min) (min (point-max) (+ (point-min) traceforge-run-java--limit))))))
      (insert-file-contents file nil 0 traceforge-run-java--limit))))

(defun traceforge-run-java--header ()
  "略過開頭的空白與註解，停在第一個語法項目。"
  (goto-char (point-min))
  (skip-chars-forward " \t\r\n\f")
  (while (looking-at "//\\|/\\*")
    (if (looking-at "//") (forward-line)
      (forward-char 2)
      (unless (search-forward "*/" nil t) (user-error "註解未結束，無法確認 Java 套件")))
    (skip-chars-forward " \t\r\n\f"))
  (when (eobp) (user-error "檔頭沒有可確認的 Java 套件或類別")))

(defun traceforge-run-java--identifier-p (name)
  "NAME 是否為可處理的 Java 名稱片段。"
  (and (not (string-empty-p name))
       (not (eq (get-char-code-property (aref name 0) 'general-category) 'Nd))
       (seq-every-p (lambda (ch)
                      (or (memq ch '(?_ ?$))
                          (memq (get-char-code-property ch 'general-category) '(Lu Ll Lt Lm Lo Nd))))
                    name)))

(defun traceforge-run-java--package (file)
  "按宣告順序回傳 FILE 中的套件片段，預設套件為 nil。"
  (with-temp-buffer
    (let ((case-fold-search nil))
      (traceforge-run-java--insert-header file)
      (traceforge-run-java--header)
      (when (looking-at "package\\(?:[^[:alnum:]_$]\\|\\'\\)")
        (unless (looking-at "package[ \t\r\n\f]+\\([^;]+\\);")
          (user-error "無法確認 Java 套件宣告"))
        (let ((parts (split-string (match-string 1) "\\." nil "[ \t\r\n\f]+")))
          (unless (seq-every-p #'traceforge-run-java--identifier-p parts)
            (user-error "無法核對 Java 套件名稱"))
          parts)))))

(defun traceforge-run-java--root (root folder parts)
  "由 FOLDER 及套件 PARTS 反推來源根，禁止越過 ROOT。"
  (dolist (part (reverse parts))
    (when (string-equal-ignore-case folder root)
      (user-error "Java 來源根超出專案範圍 %s" root))
    (unless (equal part (file-name-nondirectory (directory-file-name folder)))
      (user-error "Java 套件與目錄名稱不符 %s %s" part folder))
    (setq folder (file-name-parent-directory folder)))
  folder)

(defun traceforge-run-java--version (jdk)
  "讀取 JDK 發行檔的版本數列，不執行任何工具。"
  (with-temp-buffer
    (let ((case-fold-search nil))
      (insert-file-contents-literally (expand-file-name traceforge-run-java--release jdk)
                                      nil 0 traceforge-run-java--limit)
      (when (re-search-forward "^JAVA_VERSION=\"\\([0-9]+\\(?:\\.[0-9]+\\)*\\)\"\r?$" nil t)
        (mapcar #'string-to-number (split-string (match-string 1) "\\."))))))

(defun traceforge-run-java--jdk (root folder)
  "確認 FOLDER 為 ROOT 外可用的 JDK，回傳路徑與版本數列。"
  (let ((jdk (directory-file-name (traceforge-run-java--path folder traceforge-run-java--custom))))
    (when (string-search ";" jdk) (user-error "%s 不接受分號" traceforge-run-java--custom))
    (when (string-prefix-p root (file-name-as-directory jdk) t)
      (user-error "%s 必須位於專案外" traceforge-run-java--custom))
    (dolist (item (list traceforge-run-java--java traceforge-run-java--javac "lib/modules"
                        traceforge-run-java--release))
      (unless (file-regular-p (expand-file-name item jdk))
        (user-error "%s 缺少 %s %s" traceforge-run-java--custom item jdk)))
    (let ((version (traceforge-run-java--version jdk)))
      (unless (and version (>= (car version) traceforge-run-java--minimum))
        (user-error "%s 需要 JDK %s 以上 %s" traceforge-run-java--custom traceforge-run-java--minimum jdk))
      (cons jdk version))))

(defun traceforge-run-java--candidate (root folder)
  "自動搜尋 ROOT 外的 JDK 時略過不合格的 FOLDER。"
  (ignore-errors (traceforge-run-java--jdk root folder)))

(defun traceforge-run-java--discover (root)
  "選擇 ROOT 外使用者 JDK 目錄中版本最高的指定主版本。"
  (let* ((home (traceforge-run-java--path (getenv "USERPROFILE") "JDK"))
         (dir (expand-file-name ".jdks" home))
         (paths (when (file-directory-p dir) (directory-files dir t directory-files-no-dot-files-regexp)))
         best)
    (dolist (path paths)
      (let ((candidate (traceforge-run-java--candidate root path)))
        (when (and candidate (= (cadr candidate) traceforge-run-java--minimum)
                   (or (not best) (version-list-< (cdr best) (cdr candidate))))
          (setq best candidate))))
    (or (car best) (user-error "找不到 JDK，請設定 %s" traceforge-run-java--custom))))

(defun traceforge-run-java--select (root)
  "依工作台、系統、自動搜尋順序選擇 ROOT 外的 JDK。"
  (let ((explicit (getenv traceforge-run-java--custom)))
    (if (and explicit (not (string-empty-p explicit)))
        (car (traceforge-run-java--jdk root explicit))
      (or (car (traceforge-run-java--candidate root (getenv "JAVA_HOME")))
          (traceforge-run-java--discover root)))))

(defun traceforge-run-java-check-encoding (text field)
  "確認 FIELD 的 TEXT 通過 Windows 命令列轉換後不變。"
  (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
    (unless (and (coding-system-p coding)
                 (equal text (decode-coding-string (encode-coding-string text coding) coding)))
      (user-error "%s 含 Windows 字碼頁 %d 不支援的字元 %s" field w32-ansi-code-page text))))

(defun traceforge-run-java--nonempty (dir)
  "先移除空目錄或接合點 DIR。只有明確為非空目錄才允許進入。"
  (condition-case err
      (progn (delete-directory dir) nil)
    (file-error
     (if (and (eq (car err) 'file-error) (equal (nth 2 err) "Directory not empty"))
         t
       (signal (car err) (cdr err))))))

(defun traceforge-run-java--clean-tree (dir)
  "只清理 DIR 下的類別檔與空目錄，不進入接合點。"
  (when (traceforge-run-java--nonempty dir)
    (dolist (path (directory-files dir t directory-files-no-dot-files-regexp t))
      (cond
       ((file-directory-p path) (traceforge-run-java--clean-tree path))
       ((string-suffix-p ".class" path) (delete-file path))))
    (traceforge-run-java--nonempty dir)))

(defun traceforge-run-java--remove (dir)
  "清理本次 DIR，遇到占用或不明錯誤保留待重試。"
  (condition-case nil
      (when (file-directory-p dir) (traceforge-run-java--clean-tree dir))
    (file-error (cl-pushnew dir traceforge-run-java--pending :test #'equal))))

(defun traceforge-run-java--retry ()
  "只重試先前已要求清理的產物。"
  (let ((dirs traceforge-run-java--pending))
    (setq traceforge-run-java--pending nil)
    (mapc #'traceforge-run-java--remove dirs)))

(defun traceforge-run-java--exit ()
  "停止程序後短暫等候 Windows 解除占用，只移除空的工作階段目錄。"
  (let ((deadline (+ (float-time) 0.5)))
    (traceforge-run-java--retry)
    (while (and traceforge-run-java--pending (< (float-time) deadline))
      (sleep-for (max 0 (min 0.05 (- deadline (float-time)))))
      (traceforge-run-java--retry)))
  (when traceforge-run-java--directory
    (ignore-error file-error (delete-directory traceforge-run-java--directory))))

(defun traceforge-run-java--output ()
  "在目前工作階段的暫存區建立新的空類別目錄。"
  (let ((base (traceforge-run-java--path temporary-file-directory "暫存目錄")))
    (when (string-search ";" base) (user-error "Java 暫存目錄不可含分號"))
    (traceforge-run-java-check-encoding base "暫存目錄"))
  (traceforge-run-java--retry)
  (unless (and traceforge-run-java--directory (file-directory-p traceforge-run-java--directory))
    (setq traceforge-run-java--directory (make-temp-file "TF-JavaRun-" t))
    (add-hook 'kill-emacs-hook #'traceforge-run-java--exit 95))
  (make-temp-file (expand-file-name "classes-" traceforge-run-java--directory) t))

(defun traceforge-run-java--build (source relative output)
  "編譯 SOURCE 下的 RELATIVE，僅使用 OUTPUT 作為類別路徑。"
  (list :directory source
        :unset-environment traceforge-run-java--ignore
        :arguments (append (mapcar (lambda (flag) (concat "-J" flag)) traceforge-run-java--encoding)
                           (list "-encoding" "UTF-8" "-proc:none" "-implicit:class" "-d" output
                                 "-classpath" output "-sourcepath" "." relative))))

(defun traceforge-run-java--main (root file)
  "由已通過來源檢查的 ROOT 與 FILE 取得主類別資料。"
  (let* ((name (file-name-base file))
         (package (traceforge-run-java--package file))
         (source (traceforge-run-java--root root (file-name-directory file) package))
         (class (string-join (append package (list name)) ".")))
    (when package
      (traceforge-run-java-check-encoding class "主類別及相對來源路徑"))
    (list :name name :source source :class class)))

(defun traceforge-run-java-main (root file)
  "核對 ROOT 下的 FILE，取得主類別名和帶結尾斜線的來源根，不選擇 JDK。"
  (condition-case err
      (let ((base (file-name-as-directory (traceforge-run-java--path root "專案"))))
        (traceforge-run-java--main base (traceforge-run-java--source base file)))
    (file-error (user-error "無法確認主類別，%s" (error-message-string err)))))

(defun traceforge-run-java-command (classpath class)
  "用已確認的 CLASSPATH 與 CLASS 組合新的 Java 執行引數。"
  (append '("-Dfile.encoding=UTF-8" "-Dstdin.encoding=UTF-8") traceforge-run-java--encoding
          (list "-cp" classpath class)))

(defun traceforge-run-java--config (root file jdk)
  "用 JDK 建立編譯 FILE 及在 ROOT 執行的設定。"
  (let* ((main (traceforge-run-java--main root file))
         (source (plist-get main :source))
         (relative (subst-char-in-string ?/ ?\\ (file-relative-name file source)))
         (dir (traceforge-run-java--output))
         (output (subst-char-in-string ?/ ?\\ dir))
         (build (traceforge-run-java--build source relative output)))
    (list :name (plist-get main :name) :directory root :program (expand-file-name traceforge-run-java--java jdk)
          :arguments (traceforge-run-java-command output (plist-get main :class))
          :before (plist-put build :program (expand-file-name traceforge-run-java--javac jdk))
          :cleanup (lambda () (traceforge-run-java--remove dir)))))

(defun traceforge-run-java-configuration (root file)
  "為 ROOT 內的 FILE 建立純 Java 執行設定。
- 先確認專案信任，儲存後重新取得設定。
- 每份設定使用完畢後呼叫 :cleanup 清理本次產物。"
  (condition-case err
      (let* ((base (file-name-as-directory (traceforge-run-java--path root "專案")))
             (path (traceforge-run-java--source base file)))
        (traceforge-run-java--plain base (file-name-directory path))
        (traceforge-run-java--config base path (traceforge-run-java--select base)))
    (file-error (user-error "無法建立 Java 執行設定，%s" (error-message-string err)))))

(provide 'traceforge-run-java)
;;; traceforge-run-java.el ends here
