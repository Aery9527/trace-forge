;;; code-mereology-leaf: lisp/sd-leaf-imports-go.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-imports-go)

(defmacro tf-ig-file (text setting &rest body)
  "在有 TEXT 的暫存分頁依 SETTING 建立診斷狀態並執行 BODY。"
  (declare (indent 2))
  `(with-temp-buffer
     (buffer-enable-undo)
     (insert ,text)
     (let ((mode ,setting))
       (setq-local eglot--docver (unless (memq mode '(no-version no-read neither)) 7))
       (setq-local eglot-current-linepos-function
                   (if (eq mode 'utf16) #'eglot-utf-16-linepos #'eglot-utf-8-linepos))
       (if (eq mode 'no-read)
           (cl-letf (((symbol-function 'flymake-diagnostics)
                      (lambda (&rest _) (ert-fail "不應讀取診斷"))))
             ,@body)
         ,@body))))

(defun tf-ig-diag (range mode)
  "製造原始範圍 RANGE 的診斷，依 MODE 變更一項條件。"
  (pcase-let* ((`(,line ,start ,end) range)
               (raw (list :code (if (eq mode 'code) "BrokenImport" "UnusedImport")
                          :source (if (eq mode 'source) "syntax" "compiler")
                          :message "測試"
                          :range (list :start (list :line line :character start)
                                       :end (list :line line :character end))))
               (version (pcase mode ('old 6) ('future 8) (_ 7)))
               (data (unless (eq mode 'unknown)
                       (cons (cons 'eglot-lsp-diag raw)
                             (unless (memq mode '(missing neither)) (list (cons 'eglot--doc-version version))))))
               (diag (flymake-make-diagnostic (current-buffer) 1 2 :error "測試" data)))
    (setf (flymake--diag-backend diag) (if (eq mode 'backend) 'other #'eglot-flymake-backend))
    (overlay-put (make-overlay 1 2) 'flymake-diagnostic diag)))

(defun tf-ig-expect (preview added pending)
  "檢查 PREVIEW 的新增 ADDED 與待確認 PENDING，字串表示預期拒絕原因片段。"
  (let* ((reply (traceforge-imports-go-check preview)) (reason (plist-get reply :reason)))
    (should (plistp reply))
    (should (equal-including-properties added (plist-get reply :added)))
    (if (stringp pending)
        (progn
          (should-not (plist-get reply :pending))
          (should (stringp reason))
          (should (string-search pending reason)))
      (should-not reason)
      (should (equal-including-properties pending (plist-get reply :pending))))))

(ert-deftest tf-ig-service-local-1 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/local/notthere\"\n    \"os\"\n)\nfunc main() { notthere.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport (\n\t\"example.invalid/local/notthere\"\n)\nfunc main() { notthere.Run() }\n"
                  nil nil)))

(ert-deftest tf-ig-service-local-2 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/absent/widget\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport (\n\t\"example.invalid/absent/widget\"\n)\nfunc main() { widget.Run() }\n"
                  nil nil)))

(ert-deftest tf-ig-service-local-3 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/local/v2\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport widget \"example.invalid/local/other\"\nfunc main() { widget.Run() }\n"
                  '("widget \"example.invalid/local/other\"") '("example.invalid/local/v2"))))

(ert-deftest tf-ig-service-local-4 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/absent/v2\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport widget \"example.invalid/local/other\"\nfunc main() { widget.Run() }\n"
                  '("widget \"example.invalid/local/other\"") '("example.invalid/absent/v2"))))

(ert-deftest tf-ig-service-local-5 ()
  (tf-ig-file "package main\n\nimport (\n    widget \"example.invalid/absent/v2\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport (\n\twidget \"example.invalid/absent/v2\"\n)\nfunc main() { widget.Run() }\n"
                  nil nil)))

(ert-deftest tf-ig-service-local-6 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/local/other\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport (\n\twidget \"example.invalid/local/other\"\n)\nfunc main() { widget.Run() }\n"
                  '("widget \"example.invalid/local/other\"") nil)))

(ert-deftest tf-ig-service-local-7 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/absent/other\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\n\nimport widget \"example.invalid/local/other\"\nfunc main() { widget.Run() }\n"
                  '("widget \"example.invalid/local/other\"") '("example.invalid/absent/other"))))

(ert-deftest tf-ig-service-local-8 ()
  (tf-ig-file "package main\n\nimport (\n    \"os\"\n    \"example.invalid/local/v2\"\n    unused \"strings\"\n    \"example.invalid/fixture/pkg\"\n)\nfunc main() {  }\n" nil
    (tf-ig-diag '(3 4 8) mode)
    (tf-ig-diag '(4 4 30) mode)
    (tf-ig-diag '(5 4 10) mode)
    (tf-ig-diag '(6 4 33) mode)
    (tf-ig-expect "package main\nfunc main() {  }\n"
                  nil nil)))

(ert-deftest tf-ig-service-local-9 ()
  (tf-ig-file "package main\n\nimport (\n    \"os\"\n    \"example.invalid/absent/v2\"\n)\nfunc main() {  }\n" nil
    (tf-ig-diag '(3 4 8) mode)
    (tf-ig-expect "package main\nfunc main() {  }\n"
                  nil '("example.invalid/absent/v2"))))

(ert-deftest tf-ig-service-local-10 ()
  (tf-ig-file "package main\n\nimport (\n    \"os\"\n)\nfunc main() { if ( }\n" nil
    (tf-ig-expect "package main\n\nimport (\n    \"os\"\n)\nfunc main() { if ( }\n"
                  nil nil)))

(ert-deftest tf-ig-service-offline-3 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/local/v2\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\nfunc main() { widget.Run() }\n"
                  nil '("example.invalid/local/v2"))))

(ert-deftest tf-ig-service-offline-4 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/absent/v2\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\nfunc main() { widget.Run() }\n"
                  nil '("example.invalid/absent/v2"))))

(ert-deftest tf-ig-service-offline-6 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/local/other\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\nfunc main() { widget.Run() }\n"
                  nil '("example.invalid/local/other"))))

(ert-deftest tf-ig-service-offline-7 ()
  (tf-ig-file "package main\n\nimport (\n    \"example.invalid/absent/other\"\n    \"os\"\n)\nfunc main() { widget.Run() }\n" nil
    (tf-ig-diag '(4 4 8) mode)
    (tf-ig-expect "package main\nfunc main() { widget.Run() }\n"
                  nil '("example.invalid/absent/other"))))

(ert-deftest tf-ig-service-offline-8 ()
  (tf-ig-file "package main\n\nimport (\n    \"os\"\n    \"example.invalid/local/v2\"\n    unused \"strings\"\n    \"example.invalid/fixture/pkg\"\n)\nfunc main() {  }\n" nil
    (tf-ig-diag '(3 4 8) mode)
    (tf-ig-diag '(5 4 10) mode)
    (tf-ig-diag '(6 4 33) mode)
    (tf-ig-expect "package main\nfunc main() {  }\n"
                  nil '("example.invalid/local/v2"))))

(ert-deftest tf-ig-wrong-missing ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'missing
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-old ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'old
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-future ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'future
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-backend ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'backend
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-code ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'code
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-source ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'source
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-unknown ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'unknown
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wrong-no-version ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'no-version
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-wide ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 6 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-short ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 7 10) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-all ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 0 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os"))))

(ert-deftest tf-ig-remove ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-one-proof ()
  (tf-ig-file "package main\nimport (\"os\"; \"io\")\nfunc main() {}\n" nil
    (tf-ig-diag '(1 8 12) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("io"))))

(ert-deftest tf-ig-keep-order ()
  (tf-ig-file "package main\nimport (\"os\"; \"io\"; \"os\")\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("os" "io"))))

(ert-deftest tf-ig-add-order ()
  (tf-ig-file "package main\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport (\"os\"; f \"fmt\"; \"os\"; g \"fmt\")\nfunc main() {}\n"
                  '("os" "f \"fmt\"" "g \"fmt\"") nil)))

(ert-deftest tf-ig-sort ()
  (tf-ig-file "package main\nimport (\"os\"; \"io\")\nfunc main() {}\n" 'no-read
    (tf-ig-expect "package main\nimport (\"io\"; \"os\")\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-raw ()
  (tf-ig-file "package main\nimport `os`\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"os\"\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-allow-alias ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'no-read
    (tf-ig-expect "package main\nimport a \"os\"\nfunc main() {}\n"
                  '("a \"os\"") nil)))

(ert-deftest tf-ig-changed-alias ()
  (tf-ig-file "package main\nimport a \"os\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport b \"os\"\nfunc main() {}\n"
                  nil "a \"os\"")))

(ert-deftest tf-ig-lost-alias ()
  (tf-ig-file "package main\nimport a \"os\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"os\"\nfunc main() {}\n"
                  nil "a \"os\"")))

(ert-deftest tf-ig-blank-alias ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport _ \"os\"\nfunc main() {}\n"
                  nil "os")))

(ert-deftest tf-ig-dot-alias ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport . \"os\"\nfunc main() {}\n"
                  nil "os")))

(ert-deftest tf-ig-locked-blank ()
  (tf-ig-file "package main\nimport _ \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 7 8) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil "_ \"os\"")))

(ert-deftest tf-ig-locked-dot ()
  (tf-ig-file "package main\nimport . \"os\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 7 8) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil ". \"os\"")))

(ert-deftest tf-ig-locked-c ()
  (tf-ig-file "package main\nimport \"C\"\nfunc main() {}\n" nil
    (tf-ig-diag '(1 7 10) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil "C")))

(ert-deftest tf-ig-two-alias ()
  (tf-ig-file "package main\nimport (a \"x\"; b \"x\")\nfunc main() {}\n" nil
    (tf-ig-diag '(1 15 16) mode)
    (tf-ig-expect "package main\nimport a \"x\"\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-two-alias-no-proof ()
  (tf-ig-file "package main\nimport (a \"x\"; b \"x\")\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport a \"x\"\nfunc main() {}\n"
                  nil '("b \"x\""))))

(ert-deftest tf-ig-alias-once ()
  (tf-ig-file "package main\nimport (\"x\"; a \"x\")\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport a \"x\"\nfunc main() {}\n"
                  nil '("x"))))

(ert-deftest tf-ig-repeat-other ()
  (tf-ig-file "package main\nimport (\"x\"; \"x\"; \"y\")\nfunc main() {}\n" nil
    (tf-ig-diag '(1 18 21) mode)
    (tf-ig-expect "package main\nimport (\"x\"; \"y\")\nfunc main() {}\n"
                  nil '("x"))))

(ert-deftest tf-ig-repeat-proof ()
  (tf-ig-file "package main\nimport (\"x\"; \"x\")\nfunc main() {}\n" nil
    (tf-ig-diag '(1 8 11) mode)
    (tf-ig-expect "package main\nimport \"x\"\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-repeat-same ()
  (tf-ig-file "package main\nimport (\"x\"; \"x\")\nfunc main() {}\n" nil
    (tf-ig-diag '(1 8 11) mode)
    (tf-ig-diag '(1 8 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n"
                  nil '("x"))))

(ert-deftest tf-ig-utf8 ()
  (tf-ig-file "package main\nimport /*中😀*/ \"os\"\nfunc main() {}\n" 'utf8
    (tf-ig-diag '(1 19 23) mode)
    (tf-ig-expect "package main\n/*中😀*/\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-utf16 ()
  (tf-ig-file "package main\nimport /*中😀*/ \"os\"\nfunc main() {}\n" 'utf16
    (tf-ig-diag '(1 15 19) mode)
    (tf-ig-expect "package main\n/*中😀*/\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-lost-comment ()
  (tf-ig-file "package main\nimport \"os\" // comment\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"os\"\nfunc main() {}\n"
                  nil "註解")))

(ert-deftest tf-ig-move-comment ()
  (tf-ig-file "package main\nimport (\n \"os\" // A\n \"io\" // B\n)\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport (\n \"io\" // B\n \"os\" // A\n)\nfunc main() {}\n"
                  nil nil)))

(ert-deftest tf-ig-package ()
  (tf-ig-file "package main\nfunc main() {}\n" nil
    (tf-ig-expect "package test\nfunc main() {}\n"
                  nil "套件")))

(ert-deftest tf-ig-body ()
  (tf-ig-file "package main\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nfunc main() { return }\n"
                  nil "正文")))

(ert-deftest tf-ig-empty ()
  (tf-ig-file "" nil
    (tf-ig-expect ""
                  nil "套件")))

(ert-deftest tf-ig-bad-quote ()
  (tf-ig-file "package main\nimport \"os\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"os\nfunc main() {}\n"
                  nil "匯入")))

(ert-deftest tf-ig-escape ()
  (tf-ig-file "package main\nimport \"a\\tb\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"a\\tb\"\nfunc main() {}\n"
                  nil "匯入")))

(ert-deftest tf-ig-space ()
  (tf-ig-file "package main\nimport \"a b\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport \"a b\"\nfunc main() {}\n"
                  nil "匯入")))

(ert-deftest tf-ig-bad-block ()
  (tf-ig-file "package main\nimport (\"x\"\nfunc main() {}\n" nil
    (tf-ig-expect "package main\nimport (\"x\"\nfunc main() {}\n"
                  nil "匯入")))

(ert-deftest tf-ig-bad-comment ()
  (tf-ig-file "/* unfinished" nil
    (tf-ig-expect "/* unfinished"
                  nil "註解")))

(ert-deftest tf-ig-other-data ()
  "其他後端的資料不一定是關聯清單，不應以 Eglot 的格式解讀。"
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (let ((diag (flymake-make-diagnostic (current-buffer) 1 2 :error "其他後端" 'other)))
      (setf (flymake--diag-backend diag) 'other)
      (overlay-put (make-overlay 1 2) 'flymake-diagnostic diag))
    (tf-ig-expect "package main\nfunc main() {}\n" nil '("os"))))

(ert-deftest tf-ig-neither ()
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" 'neither
    (tf-ig-diag '(1 7 11) mode)
    (tf-ig-expect "package main\nfunc main() {}\n" nil '("os"))))

(ert-deftest tf-ig-retry ()
  "同一份未存文件先待確認，再取得診斷。縮限在正文時也須核對完整原始範圍。"
  (tf-ig-file "package main\nimport \"os\"\nfunc main() {}\n" nil
    (let ((preview "package main\nfunc main() {}\n"))
      (tf-ig-expect preview nil '("os"))
      (tf-ig-diag '(1 7 11) mode)
      (narrow-to-region 26 34)
      (goto-char 27)
      (push-mark 30 t t)
      (let ((tick (buffer-modified-tick)) (active mark-active)
            (history (copy-tree buffer-undo-list)) (changed (buffer-modified-p)))
        (tf-ig-expect preview nil nil)
        (should (equal (list (point-min) (point-max) (point) (mark)) '(26 34 27 30)))
        (should (eq active mark-active))
        (should (eq changed (buffer-modified-p)))
        (should (= tick (buffer-modified-tick)))
        (should (equal history buffer-undo-list))))))
