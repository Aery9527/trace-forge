;;; traceforge-maven-paths.el --- Maven 執行路徑 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'url-util)

(defconst traceforge-maven-paths--output "/target/classes" "支援的模組輸出位置。")
(defconst traceforge-maven-paths--keep '("compile" "runtime") "加入執行清單的相依範圍。")
(defconst traceforge-maven-paths--provided "provided" "由執行環境另外提供的相依。")

(defun traceforge-maven-paths--path (name)
  "檢查 NAME 並統一分隔字元，不用檔案系統解析服務提供的路徑。"
  (let ((path (and (stringp name) (subst-char-in-string ?\\ ?/ name))))
    (unless (and path (string-match-p (rx bos (in "A-Za-z") ":/") path)
                 (not (string-match-p
                       (rx (or (any control ":;*?\"<>|" (#x110000 . #x3fffff))
                               "//" (seq (any ". ") (or "/" eos))))
                       path 2)))
      (user-error "無法使用 Maven 路徑 %s" name))
    (string-remove-suffix "/" path)))

(defun traceforge-maven-paths--uri (uri)
  "將模組 URI 的本機檔名解為 UTF-8，拒絕錯誤的百分比編碼或隱藏的分隔符。"
  (let ((case-fold-search t))
    (unless (and (stringp uri)
                 (not (string-match-p (rx (or (any "\\?#") "%2f" "%5c")) uri))
                 (string-match (rx bos "file:" (or "///" "/")
                                   (group (in "a-z") ":/"
                                          (* (or (not (any "%")) (seq "%" xdigit xdigit)))) eos)
                               uri))
      (user-error "無法辨認 Maven 模組位置 %s" uri))
    (traceforge-maven-paths--path
     (decode-coding-string (url-unhex-string (encode-coding-string (match-string 1 uri) 'utf-8-unix))
                           'utf-8-unix))))

(defun traceforge-maven-paths--under (root path)
  "確認 PATH 嚴格位於 ROOT 下方，目錄本身不算。"
  (string-prefix-p (concat root "/") path t))

(defun traceforge-maven-paths--projects (root projects)
  "依 PROJECTS 建立 ROOT 內可對應的輸出清單，略過不適用的其他專案。"
  (let ((outputs (make-hash-table :test #'equal)))
    (seq-doseq (uri projects)
      (when-let* ((dir (ignore-error user-error (traceforge-maven-paths--uri uri)))
                  ((or (string-equal-ignore-case dir root) (traceforge-maven-paths--under root dir))))
        (puthash (downcase (concat dir traceforge-maven-paths--output)) t outputs)))
    outputs))

(defun traceforge-maven-paths--module (scope path)
  "判斷相依模組 PATH 的 SCOPE 是否須對應一個執行輸出目錄。"
  (cond ((member scope traceforge-maven-paths--keep) 1)
        ((equal scope "test") 0)
        (t (user-error "不支援 Maven 模組 %s 的相依範圍 %s" path scope))))

(defun traceforge-maven-paths--jar (jars name scope)
  "在 JARS 以 NAME 記下 SCOPE。只在實際引用時拒絕範圍不明或矛盾的項目。"
  (let* ((key (downcase (traceforge-maven-paths--file name)))
         (old (gethash key jars 'absent)))
    (puthash key (if (or (eq old 'absent) (equal old scope)) scope 'conflict) jars)))

(defun traceforge-maven-paths--file (name)
  "檢查 NAME 是檔案路徑，不接受目錄結尾。"
  (when (and (stringp name) (string-match-p (rx (any "/\\") eos) name))
    (user-error "Maven 檔案路徑不能以分隔符結尾 %s" name))
  (traceforge-maven-paths--path name))

(defun traceforge-maven-paths--candidate (entry file)
  "若 ENTRY 包含 FILE，保留其目錄與設定，包含測試來源。"
  (let ((path (traceforge-maven-paths--path (plist-get entry :path))))
    (when (traceforge-maven-paths--under path file) (cons path entry))))

(defun traceforge-maven-paths--source (sources file output)
  "先由 SOURCES 決定 FILE 所屬目錄，再核對 OUTPUT 和測試標記。"
  (let* ((size (lambda (pair) (length (car pair))))
         (ordered (sort (delq nil sources) :key size :lessp #'>))
         (source (caar ordered))
         (entry (cdar ordered))
         (dest (plist-get entry :output))
         (attrs (plist-get entry :attributes)))
    (unless (and source (> (length source) (length (caadr ordered)))
                 dest (string-equal-ignore-case output (traceforge-maven-paths--path dest))
                 (member (plist-get attrs :test) '(nil "false")))
      (user-error "無法確認唯一的 Maven 主要來源目錄，請排除測試來源 %s" file))
    source))

(defun traceforge-maven-paths--entries (entries file output)
  "依 ENTRIES 分類 JAR、相依模組與輸出至 OUTPUT 的 FILE 來源。"
  (let ((jars (make-hash-table :test #'equal)) (modules 0) sources)
    (seq-doseq (entry entries)
      (let* ((path (and (plistp entry) (plist-get entry :path)))
             (attrs (and (plistp entry) (plist-get entry :attributes)))
             (scope (and (plistp attrs) (plist-get attrs :maven.scope))))
        (unless (and (stringp path) (not (string-empty-p path)) (plistp attrs))
          (user-error "Maven 類別路徑項目不完整 %s" path))
        (pcase (plist-get entry :kind)
          (1 (traceforge-maven-paths--jar jars path scope))
          (2 (cl-incf modules (traceforge-maven-paths--module scope path)))
          (3 (push (traceforge-maven-paths--candidate entry file) sources))
          (_ (user-error "不支援 Maven 類別路徑項目 %s" path)))))
    (list :jars jars :modules modules :source (traceforge-maven-paths--source sources file output))))

(defun traceforge-maven-paths--keep-p (jars repo path)
  "檢查 PATH 在 REPO 內，依 JARS 的相依範圍決定是否加入執行清單。"
  (unless (traceforge-maven-paths--under repo path)
    (user-error "無法對應 Maven 輸出或儲存庫 JAR %s" path))
  (let ((scope (gethash (downcase path) jars)))
    (cond ((member scope traceforge-maven-paths--keep) t)
          ((equal scope traceforge-maven-paths--provided) nil)
          (t (user-error "無法使用 Maven 相依範圍 %s，請檢查 %s" scope path)))))

(defun traceforge-maven-paths--runtime (paths index repo)
  "依 PATHS 順序核對 INDEX 和 REPO，交付建置模組與執行類別路徑。"
  (let ((outputs (plist-get index :outputs)) (output (plist-get index :output))
        (seen (make-hash-table :test #'equal)) modules classpath)
    (seq-doseq (name paths)
      (let* ((path (traceforge-maven-paths--path name)) (key (downcase path)))
        (when (gethash key seen) (user-error "Maven 執行路徑重複 %s" name))
        (puthash key t seen)
        (cond
         ((gethash key outputs)
          (push (substring path 0 (- (length traceforge-maven-paths--output))) modules)
          (push path classpath))
         ((not (string-suffix-p ".jar" name t)) (user-error "無法對應 Maven 執行路徑 %s" name))
         ((traceforge-maven-paths--keep-p (plist-get index :jars) repo path)
          (push path classpath)))))
    (unless (and (gethash (downcase output) outputs) (gethash (downcase output) seen))
      (user-error "Maven 模組或執行清單缺少主輸出 %s" output))
    (unless (= (length modules) (1+ (plist-get index :modules)))
      (user-error "Maven 執行清單的模組數與相依設定不符"))
    (setq classpath (nreverse classpath))
    (unless (string-equal-ignore-case output (car classpath))
      (user-error "Maven 執行路徑的第一項必須是主模組輸出 %s" output))
    (list :modules (nreverse modules) :classpath classpath
          :source (plist-get index :source) :output output)))

(defun traceforge-maven-paths--vector (object key)
  "取得 OBJECT 內 KEY 的非空陣列。"
  (let ((items (and (plistp object) (plist-get object key))))
    (unless (and (vectorp items) (> (length items) 0))
      (user-error "Maven 查詢缺少有效的 %s 清單" key))
    items))

(defun traceforge-maven-paths-resolve (target model)
  "核對 TARGET 的工作台、儲存庫與檔案，根據 MODEL 交付建置模組和執行路徑。"
  (unless (and (plistp target) (plistp model) (plistp (plist-get model :runtime)))
    (user-error "Maven 執行資料格式不符"))
  (let* ((root (traceforge-maven-paths--path (plist-get target :root)))
         (file (traceforge-maven-paths--file (plist-get target :file)))
         (repo (traceforge-maven-paths--path (plist-get target :repository)))
         (projects (traceforge-maven-paths--vector model :projects))
         (runtime (plist-get model :runtime))
         (paths (traceforge-maven-paths--vector runtime :classpaths))
         (main (traceforge-maven-paths--uri (plist-get runtime :projectRoot)))
         (settings (plist-get model :settings))
         (entries (traceforge-maven-paths--vector settings :org.eclipse.jdt.ls.core.classpathEntries))
         (output (traceforge-maven-paths--path (plist-get settings :org.eclipse.jdt.ls.core.outputPath))))
    (unless (equal (plist-get runtime :modulepaths) [])
      (user-error "Maven 執行需要空的 modulepaths"))
    (unless (and (traceforge-maven-paths--under main file)
                 (string-suffix-p ".java" file)
                 (string-equal-ignore-case (concat main traceforge-maven-paths--output) output))
      (user-error "Maven 主模組、來源或輸出位置不符 %s %s" file output))
    (let ((index (traceforge-maven-paths--entries entries file output)))
      (unless (string-equal-ignore-case (concat main "/src/main/java") (plist-get index :source))
        (user-error "不支援 Maven 來源位置 %s，請使用主模組的 src/main/java" (plist-get index :source)))
      (traceforge-maven-paths--runtime
       paths (append index (list :output output :outputs (traceforge-maven-paths--projects root projects)))
       repo))))

(provide 'traceforge-maven-paths)
;;; traceforge-maven-paths.el ends here
