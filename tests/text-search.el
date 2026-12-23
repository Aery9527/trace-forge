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
