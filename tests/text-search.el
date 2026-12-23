;;; code-mereology-leaf: lisp/sd-leaf-text-search.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-text-search)

(defun tf-text-create (root relative)
  "在 ROOT 內建立 RELATIVE，以路徑為內容。"
  (let ((path (expand-file-name relative root)))
    (make-directory (file-name-directory path) t)
    (with-temp-file path (insert relative))
    path))

(ert-deftest tf-search-shim ()
  "只接受既有 rg.exe 的絕對路徑，無法辨識時仍用原程式。"
  (let* ((root (make-temp-file "tf-shim " t))
         (exe (tf-text-create root "rg.exe"))
         (actual (tf-text-create root "含 空白/rg.exe"))
         (shim (expand-file-name "rg.shim" root)))
    (unwind-protect
        (cl-letf (((symbol-function 'executable-find) (lambda (&rest _) exe)))
          (should (equal (traceforge-text-search-program) exe))
          (dolist (bad '("unexpected" "path = \"sub/rg.exe\"" "path = \"C:/no-such-tf/rg.exe\""))
            (with-temp-file shim (insert bad))
            (should (equal (traceforge-text-search-program) exe)))
          (with-temp-file shim (insert "path = \"" (subst-char-in-string ?/ ?\\ actual) "\"\n"))
          (should (equal (expand-file-name (traceforge-text-search-program)) actual)))
      (delete-directory root t))))

(defconst tf-text-page 950 "繁體中文系統字碼頁。")
(defconst tf-text-dir "C:/專案 甲/" "可表示的完整目錄。")
(defconst tf-text-long "C:/工作😀/" "需要短路徑的目錄。")
(defconst tf-text-short "C:/WORK~1/" "可表示的短目錄。")

(ert-deftest tf-text-directory-valid ()
  "可往返的完整磁碟機及共用路徑依原樣傳回，不要求短路徑。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) (ert-fail "不應取得短路徑"))))
      (dolist (path (list tf-text-dir "D:\\dir\\" "c:/test" "//server/share/" "\\\\nas\\共用\\dir"))
        (should (equal (traceforge-text-search-directory path) path))))))

(ert-deftest tf-text-directory-invalid ()
  "不把相對路徑、缺少共用名稱或 TRAMP 路徑當成本機完整路徑。"
  (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t)))
    (dolist (path '(nil 3 "" "d:here" "~" "sub" "/tmp" "\\dir" "//server/" "/ssh:box:/tmp"
                    "c:/bad\0dir"))
      (should-error (traceforge-text-search-directory path) :type 'file-error))))

(ert-deftest tf-text-directory-missing ()
  "已消失的目錄和一般檔案回報路徑錯誤。"
  (let ((path (make-temp-file "tf-missing")))
    (unwind-protect
        (should-error (traceforge-text-search-directory path) :type 'file-error)
      (delete-file path))
    (should-error (traceforge-text-search-directory path) :type 'file-error)))

(ert-deftest tf-text-directory-short ()
  "不能以系統字碼頁往返的路徑，接受可表示的短路徑。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name)
               (lambda (path) (should (equal path tf-text-long)) tf-text-short)))
      (should (equal (traceforge-text-search-directory tf-text-long) tf-text-short)))))

(ert-deftest tf-text-directory-unavailable ()
  "未提供短名或短名本身仍無法表示時都拒絕啟動。"
  (let ((w32-ansi-code-page tf-text-page))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t)))
      (dolist (short '(nil "C:/caféx/"))
        (cl-letf (((symbol-function 'w32-short-file-name)
                   (lambda (_) short)))
          (should-not (traceforge-text-search-directory tf-text-long)))))))

(ert-deftest tf-text-directory-unknown ()
  "未知字碼頁時只接受 ASCII，包含短路徑。"
  (let ((w32-ansi-code-page 987654))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) nil)))
      (should (equal (traceforge-text-search-directory tf-text-short) tf-text-short))
      (should-not (traceforge-text-search-directory tf-text-dir)))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) tf-text-short)))
      (should (equal (traceforge-text-search-directory tf-text-dir) tf-text-short)))))

(ert-deftest tf-text-directory-unicode ()
  "UTF-8 系統字碼頁不需將表情符號轉為短路徑。"
  (let ((w32-ansi-code-page 65001))
    (cl-letf (((symbol-function 'file-directory-p) (lambda (_) t))
              ((symbol-function 'w32-short-file-name) (lambda (_) (ert-fail "不應取得短路徑"))))
      (should (equal (traceforge-text-search-directory tf-text-long) tf-text-long)))))
