;;; code-mereology-leaf: lisp/sd-leaf-run-view.md -*- lexical-binding: t; -*-
(load (expand-file-name "run-console.el" (file-name-directory load-file-name)) nil t t)
(remove-hook 'window-setup-hook #'tf-rc-run)
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-run-view)

(defvar tf-rv-clip nil "測試專用剪貼簿。")
(defvar tf-rv-events nil "工具通知。")
(defconst tf-rv-name "主程式 😀")
(defconst tf-rv-copy "$Copy")
(defconst tf-rv-close "CloseContent")
(defconst tf-rv-scheme "IntelliJ (Windows)")
(defconst tf-rv-undo [26])
(defconst tf-rv-redo (kbd "C-S-z"))

(defun tf-rv-notify (event)
  "記下 EVENT 及其緩衝區。"
  (push (cons event (current-buffer)) tf-rv-events))

(defun tf-rv-register ()
  "登記測試所需的編輯及工作台動作。"
  (dolist (item '(("$Copy" "C-c" "C-<insert>") ("$Cut" "C-x") ("$Paste" "C-v")
                  ("$SelectAll" "C-a") ("$Undo" "C-z") ("$Redo" "C-S-z")))
    (traceforge-actions-register (car item) #'ignore (list :context 'editor :keys (cdr item))))
  (traceforge-actions-register tf-rv-close #'traceforge-workbench-close '(:keys ("C-<f4>")))
  (traceforge-actions-register "Run" (lambda () (interactive) (tf-rv-notify 'run))
                               '(:keys ("S-<f10>"))))

(defmacro tf-rv-with (&rest body)
  "在有真實回音程序的主控台測試 BODY，隔離全域動作與剪貼簿。"
  (declare (indent 0))
  `(let ((traceforge-actions--registry nil) (traceforge-actions--copies nil)
         (traceforge-actions--profile tf-rv-scheme)
         (interprogram-cut-function (lambda (s) (setq tf-rv-clip s)))
         (interprogram-paste-function (lambda () tf-rv-clip))
         (select-enable-clipboard t) (transient-mark-mode t)
         tf-rv-clip tf-rv-events kill-ring kill-ring-yank-pointer)
     (cl-letf (((symbol-function 'traceforge-workbench-close) (lambda () (interactive) (ert-fail "誤關中央檔案")))
               ((symbol-function 'gui-get-selection) (lambda (type &rest _) (when (eq type 'CLIPBOARD) tf-rv-clip)))
               ((symbol-function 'gui-set-selection) (lambda (type s) (when (eq type 'CLIPBOARD) (setq tf-rv-clip s)))))
       (unwind-protect
           (progn
             (traceforge-actions-mode 1)
             (tf-rv-register)
             (tf-rc-with tf-rc-echo
               (traceforge-run-view-attach tf-rv-name #'tf-rv-notify)
               ,@body))
         (traceforge-actions-mode -1)))))

(defun tf-rv-input ()
  "取得程序標記後的待送文字。"
  (buffer-substring-no-properties (process-mark (get-buffer-process (current-buffer))) (point-max)))

(defun tf-rv-select (from to)
  "從 FROM 選至 TO。"
  (goto-char from)
  (push-mark (point) t t)
  (goto-char to))

(defun tf-rv-refuse (keys)
  "執行 KEYS，允許拒絕時顯示操作提示。"
  (condition-case nil (execute-kbd-macro keys)
    ((user-error buffer-read-only text-read-only) nil)))

(defun tf-rv-header ()
  "取得目前標題列。"
  (redisplay t)
  (format-mode-line header-line-format 'header-line (selected-window)))

(defun tf-rv-click (title hint)
  "取得 TITLE 上提示為 HINT 的點擊命令。"
  (when-let* ((index (cl-position-if (lambda (i) (equal hint (get-text-property i 'help-echo title)))
                                     (number-sequence 0 (1- (length title)))))
              (map (get-text-property index 'local-map title)))
    (lookup-key map [header-line mouse-1])))

(ert-deftest tf-rv-invalid ()
  (with-temp-buffer
    (should-error (traceforge-run-view-attach tf-rv-name #'ignore) :type 'user-error))
  (tf-rc-with tf-rc-echo
    (dolist (name '(nil "" " " "A\nB" "A\rB"))
      (should-error (traceforge-run-view-attach name #'ignore) :type 'user-error))
    (should-error (traceforge-run-view-attach tf-rv-name nil) :type 'user-error)
    (traceforge-run-console-stop)
    (should-error (traceforge-run-view-attach tf-rv-name #'ignore) :type 'user-error)))

(ert-deftest tf-rv-attach ()
  (tf-rv-with
    (should (derived-mode-p 'comint-mode))
    (should (traceforge-run-console-live-p))
    (should-error (traceforge-run-view-attach "B" #'ignore) :type 'user-error)
    (should (string-search tf-rv-name (tf-rv-header)))))

(ert-deftest tf-rv-comint ()
  (tf-rc-with tf-rc-echo
    (let* ((keys (kbd "C-c C-c")) (old (key-binding keys)))
      (should (eq old 'comint-interrupt-subjob))
      (insert "留著")
      (traceforge-run-view-attach tf-rv-name #'ignore)
      (should-not (eq old (key-binding keys)))
      (should-not (eq (current-local-map) comint-mode-map))
      (should (equal (tf-rv-input) "留著")))))

(ert-deftest tf-rv-send ()
  (tf-rv-with
    (let ((send (symbol-function 'traceforge-run-console-send))
          (eof (symbol-function 'traceforge-run-console-eof)) (sent 0) (ended 0))
      (cl-letf (((symbol-function 'traceforge-run-console-send) (lambda () (cl-incf sent) (funcall send)))
                ((symbol-function 'traceforge-run-console-eof) (lambda () (cl-incf ended) (funcall eof))))
        (dolist (key '([return] [13] [kp-enter]))
          (insert (number-to-string sent))
          (execute-kbd-macro key))
        (execute-kbd-macro [4])
        (should (= 3 sent))
        (should (= 1 ended))
        (should buffer-read-only)
        (tf-rc-finished 0)
        (tf-rc-until "回覆 0\n回覆 1\n回覆 2\n結束輸入\n")
        (tf-rc-until "Process finished with exit code 0")))))

(ert-deftest tf-rv-eof-failure ()
  (tf-rv-with
    (cl-letf (((symbol-function 'traceforge-run-console-eof) (lambda () (user-error "拒絕"))))
      (tf-rv-refuse [4]))
    (should-not buffer-read-only)
    (execute-kbd-macro "abc")
    (should (equal (tf-rv-input) "abc"))))

(ert-deftest tf-rv-delete ()
  (tf-rv-with
    (execute-kbd-macro "abc")
    (execute-kbd-macro [left delete])
    (should (equal (tf-rv-input) "ab"))
    (execute-kbd-macro [return])
    (tf-rc-until "回覆 ab\n")))

(ert-deftest tf-rv-global ()
  (tf-rv-with
    (execute-kbd-macro [S-f10 C-f4 escape])
    (traceforge-actions-copy "改鍵")
    (traceforge-actions-bind tf-rv-close '("C-<f9>"))
    (execute-kbd-macro [C-f4 C-f9])
    (should (equal (mapcar #'car tf-rv-events) '(close focus close run)))))

(ert-deftest tf-rv-copy-keys ()
  (tf-rv-with
    (let ((original (key-binding [3])))
      (traceforge-actions-copy "改鍵")
      (traceforge-actions-bind tf-rv-copy '("C-<f8>"))
      (should-not (eq (key-binding [3]) original))
      (tf-rv-select 1 4)
      (execute-kbd-macro [C-f8])
      (should (equal tf-rv-clip (buffer-substring-no-properties 1 4)))
      (should-not (text-properties-at 0 tf-rv-clip))
      (traceforge-actions-bind tf-rv-copy nil)
      (should-not (eq (key-binding [C-f8]) original))
      (traceforge-actions-select tf-rv-scheme)
      (should (eq (key-binding [3]) original)))))

(ert-deftest tf-rv-fixed ()
  (tf-rv-with
    (traceforge-actions-copy "改鍵")
    (traceforge-actions-bind tf-rv-copy '("C-d" "RET"))
    (execute-kbd-macro "go")
    (execute-kbd-macro [13 4])
    (tf-rc-finished 0)
    (tf-rc-until "回覆 go\n結束輸入\n")))

(ert-deftest tf-rv-no-selection ()
  (tf-rv-with
    (setq tf-rv-clip "原文")
    (insert "待送")
    (execute-kbd-macro [3 24])
    (should (equal tf-rv-clip "原文"))
    (should (equal (tf-rv-input) "待送"))))

(ert-deftest tf-rv-paste ()
  (tf-rv-with
    (setq tf-rv-clip (propertize "xy" 'read-only t 'traceforge-whole-line t))
    (insert "ab")
    (backward-char)
    (execute-kbd-macro [22])
    (should (equal (tf-rv-input) "axyb"))
    (should-not (get-text-property (1- (point)) 'read-only))
    (should-not (get-text-property (1- (point)) 'traceforge-whole-line))
    (tf-rv-select (- (point-max) 3) (1- (point-max)))
    (execute-kbd-macro [24])
    (should (equal (tf-rv-input) "ab"))
    (should (equal tf-rv-clip "xy"))))

(ert-deftest tf-rv-crossing ()
  (tf-rv-with
    (setq tf-rv-clip "保留")
    (let ((start (point-max)) (prior delete-selection-mode))
      (unwind-protect
          (progn
            (delete-selection-mode 1)
            (insert "abc")
            (let ((before (buffer-string)))
              (dolist (key '([24] [22] [?x]))
                (execute-kbd-macro [1])
                (should (= 1 (region-beginning)))
                (should (= (point-max) (region-end)))
                (tf-rv-refuse key)
                (should (equal before (buffer-string)))
                (should (equal tf-rv-clip "保留")))
              (deactivate-mark)
              (goto-char start)
              (tf-rv-refuse [backspace])
              (should (equal before (buffer-string)))))
        (delete-selection-mode (if prior 1 -1))))))

(ert-deftest tf-rv-output ()
  (tf-rv-with
    (execute-kbd-macro "abc")
    (let ((before (buffer-string)))
      (dolist (key (list "x" [22] tf-rv-undo tf-rv-redo [return]))
        (goto-char 2)
        (setq tf-rv-clip "保留")
        (tf-rv-refuse key)
        (should (equal before (buffer-string)))))))

(ert-deftest tf-rv-group ()
  (tf-rv-with
    (execute-kbd-macro "abc")
    (execute-kbd-macro [left ?X ?Y])
    (should (equal (tf-rv-input) "abXYc"))
    (execute-kbd-macro tf-rv-undo)
    (should (equal (tf-rv-input) "abc"))
    (execute-kbd-macro tf-rv-undo)
    (should (equal (tf-rv-input) ""))
    (execute-kbd-macro tf-rv-redo)
    (should (equal (tf-rv-input) "abc"))
    (execute-kbd-macro "z")
    (tf-rv-refuse tf-rv-redo)
    (should (equal (tf-rv-input) "abcz"))))

(ert-deftest tf-rv-case ()
  (tf-rv-with
    (dolist (item '(("abc" "M-c" "Abc") ("abC" "M-u" "ABC") ("Abc" "M-l" "abc")))
      (let ((base (point-max)))
        (insert (car item))
        (goto-char base)
        (execute-kbd-macro (kbd (nth 1 item)))
        (should (equal (tf-rv-input) (nth 2 item)))
        (execute-kbd-macro tf-rv-undo)
        (should (equal (tf-rv-input) (car item)))
        (execute-kbd-macro tf-rv-redo)
        (should (equal (tf-rv-input) (nth 2 item)))
        (delete-region base (point-max))))))

(ert-deftest tf-rv-stream ()
  (tf-rv-with
    (insert "第一行")
    (execute-kbd-macro [return])
    (execute-kbd-macro "abc")
    (tf-rc-until "回覆 第一行\n")
    (execute-kbd-macro tf-rv-undo)
    (should (equal (tf-rv-input) ""))
    (should (string-suffix-p "回覆 第一行\n" (buffer-string)))
    (execute-kbd-macro tf-rv-redo)
    (should (equal (tf-rv-input) "abc"))))

(ert-deftest tf-rv-limit ()
  (tf-rv-with
    (setq tf-rv-clip "a")
    (dotimes (_ 101) (execute-kbd-macro [22]))
    (dotimes (_ 100) (execute-kbd-macro tf-rv-undo))
    (tf-rv-refuse tf-rv-undo)
    (should (equal (tf-rv-input) "a"))))

(ert-deftest tf-rv-send-limit ()
  (tf-rv-with
    (setq tf-rv-clip (make-string tf-rc-size ?x))
    (execute-kbd-macro [22])
    (should-error (execute-kbd-macro [return]) :type 'user-error)
    (should (= tf-rc-size (length (tf-rv-input))))
    (execute-kbd-macro tf-rv-undo)
    (should (equal (tf-rv-input) ""))))

(ert-deftest tf-rv-sent ()
  (tf-rv-with
    (execute-kbd-macro "abc")
    (execute-kbd-macro [backspace return])
    (tf-rv-refuse tf-rv-undo)
    (should (equal (tf-rv-input) ""))
    (tf-rc-until "回覆 ab\n")))

(ert-deftest tf-rv-history ()
  (tf-rv-with
    (execute-kbd-macro "test")
    (execute-kbd-macro [return])
    (tf-rc-until "回覆 test\n")
    (execute-kbd-macro "other")
    (execute-kbd-macro [up])
    (should (equal (tf-rv-input) "test"))
    (execute-kbd-macro tf-rv-undo)
    (should (equal (tf-rv-input) "other"))
    (execute-kbd-macro [up down])
    (should (equal (tf-rv-input) "other"))))

(ert-deftest tf-rv-hidden ()
  (tf-rv-with
    (insert "未完成")
    (backward-char)
    (let ((pos (point)) (before (buffer-string)) (owner (current-buffer)))
      (switch-to-buffer "*scratch*")
      (traceforge-actions-copy "改鍵")
      (traceforge-actions-bind tf-rv-copy '("C-<f7>"))
      (switch-to-buffer owner)
      (traceforge-run-view-refresh)
      (should (equal before (buffer-string)))
      (should (= pos (point)))
      (tf-rv-select 1 3)
      (execute-kbd-macro [C-f7])
      (should (equal tf-rv-clip (buffer-substring-no-properties 1 3))))))

(ert-deftest tf-rv-header ()
  (tf-rv-with
    (let ((owner (current-buffer)))
      (dolist (theme '("Islands Light" "Islands Dark"))
        (traceforge-appearance-apply (list :theme theme))
        (let ((title (tf-rv-header)))
          (should (string-search "Run" title))
          (should (string-search tf-rv-name title))
          (should (< (string-search "↻" title) (string-search "■" title)))
          (with-temp-buffer
            (dolist (hint '("Rerun" "Stop" "Close Tab" "Hide"))
              (call-interactively (tf-rv-click title hint))))))
      (should (equal (mapcar #'car tf-rv-events) '(hide close stop rerun hide close stop rerun)))
      (should (cl-every (lambda (e) (eq (cdr e) owner)) tf-rv-events)))))

(ert-deftest tf-rv-finished ()
  (tf-rv-with
    (let ((stop (tf-rv-click (tf-rv-header) "Stop")))
      (execute-kbd-macro [4])
      (tf-rc-finished 0)
      (traceforge-run-view-refresh)
      (should buffer-read-only)
      (call-interactively stop)
      (should-not tf-rv-events)
      (let ((title (tf-rv-header)))
        (should (string-search tf-rv-name title))
        (should-not (tf-rv-click title "Stop"))
        (call-interactively (tf-rv-click title "Rerun"))
        (should (eq 'rerun (caar tf-rv-events))))
      (tf-rv-select 1 3)
      (execute-kbd-macro [3])
      (should (equal tf-rv-clip (buffer-substring-no-properties 1 3))))))

(ert-deftest tf-rv-refresh ()
  (tf-rv-with
    (let ((owner (current-buffer)))
      (switch-to-buffer "*scratch*")
      (with-current-buffer owner
        (traceforge-run-console-stop)
        (traceforge-run-view-refresh))
      (should-not (eq owner (window-buffer)))
      (switch-to-buffer owner)
      (should-not (tf-rv-click (tf-rv-header) "Stop")))))

(ert-deftest tf-rv-long ()
  (tf-rc-with tf-rc-echo
    (let ((name (concat "100% " (make-string 200 ?文))))
      (traceforge-run-view-attach name #'ignore)
      (let ((title (tf-rv-header)))
        (should (string-search "100%" title))
        (should-not (string-search name title))
        (should (equal name (get-text-property (string-search "100%" title) 'help-echo title)))
        (should (tf-rv-click title "Close Tab"))
        (should (tf-rv-click title "Hide"))))))

(ert-deftest tf-rv-release ()
  (let ((before (copy-sequence traceforge-actions-keymap-hook)))
    (dolist (change '(nil t))
      (tf-rv-with
        (let ((stale (tf-rv-click (tf-rv-header) "Close Tab")))
          (if change (fundamental-mode) (kill-buffer (current-buffer)))
          (should (equal before traceforge-actions-keymap-hook))
          (call-interactively stale)
          (should-not tf-rv-events)
          (traceforge-actions-copy "改鍵")
          (traceforge-actions-bind tf-rv-copy '("C-<f8>"))
          (should-not (local-key-binding [C-f8])))))))

(ert-deftest tf-rv-building ()
  "建置中無法送出，待送文字與復原重做紀錄在主程式啟動後仍有效。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rv-with
      (tf-rc-built-first)
      (tf-rc-until tf-rc-build-ready)
      (execute-kbd-macro "abc")
      (should-error (execute-kbd-macro [return]) :type 'user-error)
      (should (equal "abc" (tf-rv-input)))
      (tf-rc-build-allow step)
      (tf-rc-until "建置完成\n")
      (tf-rc-wait (lambda () (string-search (tf-rc-win tf-rc-file) (buffer-string))))
      (execute-kbd-macro tf-rv-undo)
      (should (equal "" (tf-rv-input)))
      (execute-kbd-macro tf-rv-redo)
      (should (equal "abc" (tf-rv-input)))
      (execute-kbd-macro [return])
      (tf-rc-until "回覆 abc\n"))))

(ert-deftest tf-rv-gap ()
  "建置已退出但還在等最後通知時，待送區仍可記錄復原及重做。"
  (tf-rc-before (tf-rc-builder tf-rc-hold)
    (tf-rv-with
      (tf-rc-until tf-rc-build-ready)
      (let ((child traceforge-run-console--process) (pipe traceforge-run-console--errors))
        (execute-kbd-macro "abc")
        (dolist (proc (list child pipe)) (set-process-sentinel proc #'ignore))
        (tf-rc-build-allow step)
        (tf-rc-wait (lambda () (not (or (process-live-p child) (process-live-p pipe)))))
        (execute-kbd-macro [left left left ?X])
        (should (string-suffix-p "Xabc" (buffer-string)))
        (traceforge-run-console--sentinel pipe "complete")
        (tf-rc-wait (lambda () (string-search (tf-rc-win tf-rc-file) (buffer-string))))
        (should (equal "Xabc" (tf-rv-input)))
        (execute-kbd-macro tf-rv-undo)
        (should (equal "abc" (tf-rv-input)))
        (execute-kbd-macro tf-rv-undo)
        (should (equal "" (tf-rv-input)))
        (execute-kbd-macro tf-rv-redo)
        (execute-kbd-macro tf-rv-redo)
        (should (equal "Xabc" (tf-rv-input)))))))

(defun tf-rv-run ()
  "在隔離主視窗驗證 Run 操作介面。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil
        gc-cons-threshold (* 32 1024 1024))
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 100 25)
  (redisplay t)
  (let ((stats (ert-run-tests-batch "^tf-rv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-rv-run 95)
