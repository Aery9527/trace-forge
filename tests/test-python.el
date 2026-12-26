;;; code-mereology-leaf: lisp/sd-leaf-test-python.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-test-python)

(defconst tf-py-class "Ledger")
(defconst tf-py-method "Ledger/test_balance")
(defconst tf-py-file "checks.py")
(defconst tf-py-env "TRACEFORGE_PYTHON")
(defconst tf-py-script "scripts/traceforge-unittest.py")
(defconst tf-py-runner
  (expand-file-name (concat "../" tf-py-script) (file-name-directory load-file-name)))
(defconst tf-py-sample
  "import unittest
@unittest.skipUnless(True, 'class')
class Ledger(unittest.TestCase):
    def setUp(self):
        pass

    @unittest.skipUnless(
        True, 'method')
    def test_balance(self):
        def nested():
            return 3
        self.assertEqual(nested(), 3)

    def test_more(self): pass
    async def test_async(self):
        pass

class Child(Ledger): pass
")
(defconst tf-py-script-only "def test_alone(): pass\n")
(defconst tf-py-balance-label "Unittests for checks.Ledger.test_balance")

(defmacro tf-py-buffer (text &rest body)
  "在有本機路徑的暫存分頁執行 BODY。"
  (declare (indent 1))
  `(with-temp-buffer
     (setq buffer-file-name (expand-file-name tf-py-file temporary-file-directory))
     (python-mode)
     (insert ,text)
     (goto-char 1)
     (unwind-protect (progn ,@body)
       (setq buffer-file-name nil)
       (set-buffer-modified-p nil))))

(defun tf-py-pick (needle)
  "在 NEEDLE 首字元按游標選取。"
  (goto-char 1)
  (search-forward needle)
  (goto-char (match-beginning 0))
  (traceforge-test-python-select))

(defun tf-py-choice (name)
  "依目前分頁及 NAME 構造預期選擇。"
  (list :file buffer-file-name :test name))

(ert-deftest tf-py-levels ()
  (tf-py-buffer tf-py-sample
    (dolist (item '(("import") ("@unittest.skipUnless(True" . "Ledger")
                    ("setUp" . "Ledger") ("@unittest.skipUnless(\n" . "Ledger/test_balance")
                    ("'method'" . "Ledger/test_balance") ("nested" . "Ledger/test_balance")
                    ("self.assertEqual" . "Ledger/test_balance") ("test_more" . "Ledger/test_more")
                    ("async" . "Ledger/test_async") ("Child" . "Child")))
      (should (equal (tf-py-pick (car item)) (tf-py-choice (cdr item)))))))

(ert-deftest tf-py-ordinary ()
  (dolist (body (list tf-py-script-only "print(1)\n" "class Any(metaclass=TestCase): pass"
                      "class Other(other.TestCase): pass" "# class Fake(TestCase): pass"
                      "s = '''\nclass Fake(TestCase):\n    def test_b(self): pass\n'''"
                      "class Other('TestCase'): pass" "class A(  # TestCase\n Other): pass"))
    (tf-py-buffer body (should-not (traceforge-test-python-select)))))

(ert-deftest tf-py-init ()
  (tf-py-buffer tf-py-sample
    (setq buffer-file-name (expand-file-name "__init__.py" temporary-file-directory))
    (should-not (traceforge-test-python-select))))

(ert-deftest tf-py-base ()
  (dolist (base '("TestCase" "unittest.TestCase" "unittest.case.TestCase" "IsolatedAsyncioTestCase"
                  "unittest.IsolatedAsyncioTestCase" "Mixin,\n  unittest.TestCase, # hello\n"))
    (tf-py-buffer (format "class 帳本(%s):\n    def test_甲(self): pass" base)
      (goto-char (point-max))
      (should (equal (traceforge-test-python-select) (tf-py-choice "帳本/test_甲"))))))

(ert-deftest tf-py-nested ()
  (tf-py-buffer "class Ledger(TestCase):\n    class Inner:\n        def test_inside(self): pass\n"
    (should (equal (tf-py-pick "test_inside") (tf-py-choice tf-py-class)))
    (should-error (traceforge-test-python-position "Ledger/test_inside") :type 'user-error)))

(ert-deftest tf-py-boundaries ()
  (tf-py-buffer "class Ledger(TestCase):\n    def test_balance(self):\n        v = '''\nclass X(TestCase):\n'''\n# comment\n        x = (\n1)\n        y = \\\n2\n        return v\n\n    def helper(self): pass\n\noutside = 1"
    (dolist (text '("class X" "# comment" "1)" "2\n" "return v"))
      (should (equal (tf-py-pick text) (tf-py-choice tf-py-method))))
    (should (equal (tf-py-pick "\n    def helper") (tf-py-choice tf-py-class)))
    (should (equal (tf-py-pick "outside") (tf-py-choice nil)))))

(ert-deftest tf-py-untouched ()
  (tf-py-buffer tf-py-sample
    (search-forward "nested")
    (let ((pos (point)) (end (1+ (point))) (before (match-data)) (dirty (buffer-modified-p)))
      (narrow-to-region pos end)
      (set-mark end)
      (setq mark-active t)
      (let* ((choice (traceforge-test-python-select))
             (found (traceforge-test-python-position tf-py-class)))
        (should (equal choice (tf-py-choice tf-py-method)))
        (should (< found pos))
        (should (equal before (match-data))))
      (should (= pos (point) (point-min)))
      (should (= end (point-max) (mark)))
      (should mark-active)
      (should (eq dirty (buffer-modified-p))))))

(ert-deftest tf-py-locate ()
  (tf-py-buffer tf-py-sample
    (dolist (pair '(("Ledger" . "class Ledger") ("Ledger/test_balance" . "def test_balance")
                    ("Ledger/test_async" . "async def test_async")))
      (goto-char (traceforge-test-python-position (car pair)))
      (should (looking-at-p (cdr pair))))))

(ert-deftest tf-py-invalid-position ()
  (tf-py-buffer tf-py-sample
    (dolist (name '(nil "" "external.Ledger" "Ledger/test_balance#01" "Ledger/setUp"
                    "Child/test_balance" "Ledger/test_balance/sub"))
      (should-error (traceforge-test-python-position name) :type 'user-error))))

(ert-deftest tf-py-duplicate ()
  (dolist (suffix '("class Ledger(TestCase): pass\n" "    def test_balance(self): pass\n"))
    (tf-py-buffer (concat "class Ledger(TestCase):\n    def test_balance(self): pass\n" suffix)
      (should-error (traceforge-test-python-position tf-py-method) :type 'user-error))))

(ert-deftest tf-py-mode ()
  (tf-py-buffer tf-py-sample
    (fundamental-mode)
    (should-error (traceforge-test-python-select) :type 'user-error)))

(ert-deftest tf-py-path ()
  (dolist (path '("relative.py" "//host/share/demo.py" "/ssh:host:/demo.py" "C:/a.pyi" nil))
    (tf-py-buffer tf-py-sample
      (setq buffer-file-name path)
      (should-error (traceforge-test-python-select) :type 'user-error))))

(ert-deftest tf-py-labels ()
  (tf-py-buffer tf-py-sample
    (dolist (pair (list '(nil . "Unittests in checks.py") '("Ledger" . "Unittests for checks.Ledger")
                        (cons tf-py-method tf-py-balance-label)))
      (should (equal (traceforge-test-python-label (tf-py-choice (car pair))) (cdr pair))))))

(defmacro tf-py-disk (&rest body)
  "建立獨立安裝目錄與已儲存的專案文件。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "TF Python 測試 " t))
          (root (expand-file-name "工作區" base))
          (dir (expand-file-name "lisp" base))
          (script (expand-file-name tf-py-script base))
          (file (expand-file-name tf-py-file root))
          (process-environment (copy-sequence process-environment))
          (default-directory (file-name-as-directory base)))
     (unwind-protect
         (progn
           (make-directory root)
           (make-directory dir)
           (make-directory (file-name-directory script))
           (copy-file tf-py-runner script)
           (write-region tf-py-sample nil file nil 'silent)
           (with-current-buffer (find-file-noselect file)
             (unwind-protect (progn ,@body)
               (set-buffer-modified-p nil)
               (kill-buffer))))
       (delete-directory base t))))

(defun tf-py-win (path)
  "建立預期傳到 Windows 程序的路徑。"
  (subst-char-in-string ?/ ?\\ path))

(ert-deftest tf-py-arguments ()
  (tf-py-disk
    (dolist (pair (list '(nil) (list tf-py-class tf-py-class) (list tf-py-method tf-py-class "test_balance")))
      (let* ((choice (tf-py-choice (car pair)))
             (config (traceforge-test-python-configuration root choice dir))
             (plain (traceforge-run-python-configuration root file)))
        (dolist (key '(:program :environment :directory :source))
          (should (equal (plist-get config key) (plist-get plain key))))
        (should (equal (plist-get config :arguments)
                       (append (mapcar #'tf-py-win (list script root file)) (cdr pair))))
        (should (equal (plist-get config :name) (traceforge-test-python-label choice)))
        (should-not (plist-get config :cleanup))))))

(ert-deftest tf-py-preview ()
  (tf-py-disk
    (insert "# change\n")
    (let ((choice (tf-py-choice tf-py-method)))
      (should (equal (traceforge-test-python-preview root choice dir) tf-py-balance-label))
      (should-error (traceforge-test-python-configuration root choice dir) :type 'user-error))))

(ert-deftest tf-py-modtime ()
  (tf-py-disk
    (set-file-times file (seconds-to-time 1234567890))
    (should-error (traceforge-test-python-configuration root (tf-py-choice nil) dir) :type 'user-error)))

(ert-deftest tf-py-no-script ()
  (tf-py-disk
    (delete-file script)
    (should-error (traceforge-test-python-preview root (tf-py-choice nil) dir) :type 'user-error)
    (should-error (traceforge-test-python-configuration root (tf-py-choice nil) dir) :type 'user-error)))

(ert-deftest tf-py-no-tool ()
  (tf-py-disk
    (setenv tf-py-env (expand-file-name "missing.exe" base))
    (should-error (traceforge-test-python-preview root (tf-py-choice nil) dir) :type 'user-error)))

(ert-deftest tf-py-stale ()
  (tf-py-disk
    (let ((choice (tf-py-choice tf-py-method)))
      (goto-char (point-min))
      (search-forward "test_balance")
      (replace-match "test_other")
      (should-error (traceforge-test-python-preview root choice dir) :type 'user-error)
      (erase-buffer)
      (insert tf-py-script-only)
      (dolist (name (list tf-py-class nil))
        (should-error (traceforge-test-python-preview root (tf-py-choice name) dir) :type 'user-error)))))

(ert-deftest tf-py-closed ()
  (tf-py-disk
    (let ((choice (list :file (expand-file-name "closed.py" root) :test nil)))
      (copy-file file (plist-get choice :file))
      (should-error (traceforge-test-python-preview root choice dir) :type 'user-error))))

(ert-deftest tf-py-init-preview ()
  (tf-py-disk
    (let ((init (expand-file-name "__init__.py" root)))
      (copy-file file init)
      (with-current-buffer (find-file-noselect init)
        (unwind-protect
            (should-error (traceforge-test-python-preview root (tf-py-choice nil) dir) :type 'user-error)
          (kill-buffer))))))

(ert-deftest tf-py-duplicate-preview ()
  (tf-py-disk
    (dolist (suffix '("class Ledger(TestCase): pass\n" "    def test_balance(self): pass\n"))
      (erase-buffer)
      (insert "class Ledger(TestCase):\n    def test_balance(self): pass\n" suffix)
      (should-error (traceforge-test-python-preview root (tf-py-choice tf-py-method) dir) :type 'user-error))))

(ert-deftest tf-py-real ()
  (tf-py-disk
    (goto-char (point-min))
    (let* ((config (traceforge-test-python-configuration root (tf-py-choice tf-py-method) dir))
           (default-directory (plist-get config :directory))
           ;; Windows 的 call-process 以系統字碼頁傳遞引數。
           (coding-system-for-write (intern (format "cp%d" w32-ansi-code-page)))
           (process-environment (append (plist-get config :environment) process-environment)))
      (with-temp-buffer
        (should (zerop (apply #'call-process (plist-get config :program) nil t nil
                              (plist-get config :arguments))))
        (let ((events (mapcar #'json-parse-string (split-string (buffer-string) "[\r\n]+" t)))
              runs)
          (dolist (event events)
            (when (equal "run" (gethash "Action" event))
              (push (gethash "Test" event) runs)))
          (should (equal (nreverse runs) (list tf-py-class tf-py-method)))
          (should (equal (gethash "Action" (car (last events))) "pass")))))))

(defconst tf-py-shadow "class Ledger: pass\n" "遮蔽測試類別的普通類別。")

(ert-deftest tf-py-shadowed ()
  (tf-py-disk
    (goto-char (point-max))
    (insert tf-py-shadow)
    (let ((make-backup-files nil)) (save-buffer))
    (dolist (name (list tf-py-class tf-py-method))
      (should-error (traceforge-test-python-position name) :type 'user-error)
      (should-error (traceforge-test-python-preview root (tf-py-choice name) dir) :type 'user-error)
      (should-error (traceforge-test-python-configuration root (tf-py-choice name) dir) :type 'user-error))
    (should (traceforge-test-python-preview root (tf-py-choice nil) dir))))

(ert-deftest tf-py-shadow-child ()
  (tf-py-buffer (concat tf-py-sample tf-py-shadow "class Other(Ledger):\n    def test_other(self): pass")
    (should-error (traceforge-test-python-position "Other/test_other") :type 'user-error)))

(ert-deftest tf-py-shadow-builtin ()
  (tf-py-buffer "class TestCase: pass\nclass Other(TestCase): pass"
    (should-not (traceforge-test-python-select))))

(ert-deftest tf-py-shadow-before ()
  (tf-py-disk
    (goto-char 1)
    (insert tf-py-shadow)
    (let ((choice (tf-py-pick "test_balance")))
      (should (equal choice (tf-py-choice tf-py-method)))
      (goto-char (traceforge-test-python-position tf-py-class))
      (should (looking-at-p "class Ledger("))
      (should (equal tf-py-balance-label (traceforge-test-python-preview root choice dir))))))

(ert-deftest tf-py-partial ()
  (dolist (text '("class Ledger(TestCase)" "class Ledger(TestCase):\n    def test_bad("
                  "class Ledger(TestCase):\n    def test_more(self):\n        s = '''"))
    (tf-py-buffer text
      (condition-case nil (traceforge-test-python-select) (user-error nil)))))

(ert-deftest tf-py-neighbors ()
  "方法之間的註解歸類別，後一方法的裝飾器及宣告行縮排歸該方法。"
  (tf-py-buffer "class A(TestCase):\n\tdef test_a(self): pass\n\t# gap\n\t@skip(\n\t    42)\n\tasync def test_b(self): pass\n# outside\nclass B(A): pass"
    (dolist (item '(("test_a" . "A/test_a") ("# gap" . "A") ("@skip" . "A/test_b")
                    ("42" . "A/test_b") ("\tasync" . "A/test_b") ("# outside") ("B(A)" . "B")))
      (should (equal (tf-py-pick (car item)) (tf-py-choice (cdr item)))))))

(ert-deftest tf-py-continuations ()
  "第零欄的續行不會遮掉後續方法或提早結束類別。"
  (dolist (expr '("x = 1 + \\\n2" "x = (\n2)" "x = '''\n2\n'''"))
    (tf-py-buffer (concat "class A(TestCase):\n    def test_a(self):\n        " expr
                          "\n    def test_b(self): pass\n# end")
      (should (equal (tf-py-pick "2") (tf-py-choice "A/test_a")))
      (should (equal (tf-py-pick "test_b") (tf-py-choice "A/test_b")))
      (should (equal (tf-py-pick "# end") (tf-py-choice nil))))))

(ert-deftest tf-py-page-break ()
  "換頁和回車空白行不截斷類別，換頁後的頂層敘述仍在類別外。"
  (dolist (gap '("\f\n" "\r\n"))
    (tf-py-buffer (concat "class A(TestCase):\n    def test_a(self): pass\n" gap
                          "    def test_b(self): pass\n\foutside = 1\n")
      (should (equal (tf-py-pick "test_b") (tf-py-choice "A/test_b")))
      (should (= (- (point) 4) (traceforge-test-python-position "A/test_b")))
      (should (equal (tf-py-pick "outside") (tf-py-choice nil))))))

(ert-deftest tf-py-scan-cost ()
  "在一千個單行測試的最後一項選取並定位，查詢語法狀態的次數應接近方法數。"
  (tf-py-buffer "class A(TestCase):\n"
    (goto-char (point-max))
    (dotimes (n 1000) (insert (format "    def test%04d(self): pass\n" n)))
    (let ((original (symbol-function 'syntax-ppss)) (calls 0))
      (cl-letf (((symbol-function 'syntax-ppss)
                 (lambda (&optional pos) (cl-incf calls) (funcall original pos))))
        (should (equal (tf-py-pick "test0999") (tf-py-choice "A/test0999")))
        (should (= (- (point) 4) (traceforge-test-python-position "A/test0999")))
        (should (< calls 3000))))))

(defun tf-py-run ()
  "在隔離的 Windows Emacs 視窗執行測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-py-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-py-run 95)
