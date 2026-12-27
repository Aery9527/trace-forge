;;; code-mereology-leaf: lisp/sd-leaf-git-query.md -*- lexical-binding: t; -*-
;; 由 git-query.ps1 -Submit -Compile 在額外的 Emacs 行程執行。
(setq tf-gq-selector "^tf-cache-")
(defvar traceforge-git-cache-directory nil)
(defconst tf-cache-dir (expand-file-name "快取 [A]" tf-gq-lab))
(defconst tf-cache-modules
  '((traceforge-git-submit . traceforge-git-submit-start)
    (traceforge-git-content . traceforge-git-content-prepare)
    (traceforge-git-command . traceforge-git-command-settings)
    (traceforge-git-marks . traceforge-git-marks-add)))

(defun tf-cache-check (item cache)
  "載入 ITEM 並核對入口定義檔，CACHE 非空時要求編譯版。"
  (let* ((feature (car item)) (entry (cdr item))
         (file (expand-file-name (concat (symbol-name feature) (if cache ".elc" ".el"))
                                 (if cache tf-cache-dir tf-gq-source))))
    (traceforge-git-query-load tf-gq-source feature entry)
    (should (file-equal-p (symbol-file entry 'defun) file))
    (when cache (should (byte-code-function-p (symbol-function entry))))))

(defun tf-cache-reject (item)
  "拒絕載入 ITEM 並提醒重啟。"
  (let ((err (should-error (traceforge-git-query-load tf-gq-source (car item) (cdr item)) :type 'user-error)))
    (should (string-search "請重新啟動 TraceForge" (error-message-string err)))))

(ert-deftest tf-cache-modules ()
  "四個模組從同一快取載入，其他依賴仍從安裝端載入。"
  (let ((traceforge-git-cache-directory tf-cache-dir))
    (dolist (item tf-cache-modules) (tf-cache-check item t))
    (dolist (item '((traceforge-git-patch . traceforge-git-patch-prepare)
                    (traceforge-git-files . traceforge-git-files-commit)
                    (traceforge-run-console . traceforge-run-console-prepare)
                    (traceforge-git-message . traceforge-git-message-text)))
      (tf-cache-check item nil))
    (let ((traceforge-git-cache-directory nil))
      (dolist (item tf-cache-modules)
        (should-error (traceforge-git-query-load tf-gq-source (car item) (cdr item)) :type 'user-error)))))

(ert-deftest tf-cache-origin ()
  "查詢或已載入的入口來源不符時，即使快取內有檔案也拒絕。"
  (let ((traceforge-git-cache-directory tf-cache-dir) (origin (symbol-function 'symbol-file)))
    (dolist (item tf-cache-modules)
      (tf-cache-check item t)
      (dolist (wrong (list 'traceforge-git-query-load (cdr item)))
        (cl-letf (((symbol-function 'symbol-file)
                   (lambda (name &rest args)
                     (if (eq name wrong) (expand-file-name "traceforge-git-marks.el" tf-gq-source)
                       (apply origin name args)))))
          (tf-cache-reject item))))))

(ert-deftest tf-cold-missing ()
  "先核對所有檔案，拒絕時不能載入目標或它的依賴。"
  (let ((traceforge-git-cache-directory tf-cache-dir)
        (item (car tf-cache-modules)))
    (dolist (name '("traceforge-git-submit.elc" "traceforge-git-marks.elc"))
      (let ((file (expand-file-name name tf-cache-dir)))
        (should-not (featurep 'traceforge-git-submit))
        (should-not (featurep 'traceforge-git-marks))
        (rename-file file (concat file ".original"))
        (unwind-protect
            (progn
              (tf-cache-reject item)
              (should-not (featurep 'traceforge-git-submit))
              (should-not (featurep 'traceforge-git-marks)))
          (rename-file (concat file ".original") file))))
    (tf-cache-check item t)
    (tf-cache-check (assq 'traceforge-git-marks tf-cache-modules) t)))

(ert-deftest tf-cache-common ()
  "無效目錄或共同依賴失效時，拒絕載入。"
  (let ((traceforge-git-cache-directory "relative"))
    (tf-cache-reject (car tf-cache-modules)))
  (let ((traceforge-git-cache-directory tf-cache-dir))
    (dolist (file (list (expand-file-name "traceforge-git-query.el" tf-gq-source)
                        (expand-file-name "traceforge-git-query.el" tf-cache-dir)
                        (expand-file-name "traceforge-git-query.elc" tf-cache-dir)
                        (expand-file-name "traceforge-git-marks.el" tf-gq-source)))
      (rename-file file (concat file ".original"))
      (unwind-protect
          (progn
            (when (string-suffix-p ".el" file) (with-temp-file file (insert ";; 修改")))
            (dolist (item tf-cache-modules) (tf-cache-reject item)))
        (rename-file (concat file ".original") file t)))))

(ert-deftest tf-cache-files ()
  "缺少編譯檔、安裝端或快取的原始碼改變時，不沿用已載入的版本。"
  (let ((traceforge-git-cache-directory tf-cache-dir))
    (dolist (item tf-cache-modules)
      (tf-cache-check item t)
      (let* ((name (concat (symbol-name (car item)) ".el"))
             (source (expand-file-name name tf-gq-source))
             (copy (expand-file-name name tf-cache-dir)))
        (dolist (file (list source copy (concat copy "c")))
          (let ((backup (concat file ".original")))
            (rename-file file backup)
            (unwind-protect
                (progn
                  (when (string-suffix-p ".el" file) (with-temp-file file (insert ";; 修改")))
                  (tf-cache-reject item))
              (rename-file backup file t))))
        (tf-cache-check item t)))))

(ert-deftest tf-cache-submit ()
  "面板使用快取，保留查詢位置後才遇到內容模組失效時仍須釋放，不能改動草稿。"
  (let ((traceforge-git-cache-directory tf-cache-dir)
        (file (expand-file-name "traceforge-git-content.elc" tf-cache-dir)))
    (tf-panel-with "reject"
      (should (file-equal-p (symbol-file 'traceforge-git-marks-add 'defun)
                            (expand-file-name "traceforge-git-marks.elc" tf-cache-dir)))
      (rename-file file (concat file ".original"))
      (unwind-protect
          (let ((err (should-error (traceforge-git--send) :type 'user-error)))
            (should (string-search "請重新啟動 TraceForge" (error-message-string err)))
            (should-not traceforge-git-query--reservation)
            (should-not traceforge-git--sending)
            (should-not (buffer-local-value 'buffer-read-only traceforge-git--draft))
            (should (equal "修正\n\n#12" (traceforge-git-message-text traceforge-git--draft))))
        (rename-file (concat file ".original") file)))))
