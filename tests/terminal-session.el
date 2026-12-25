;;; code-mereology-leaf: lisp/sd-leaf-terminal-session.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'cl-lib)
(require 'package)
(require 'traceforge-appearance)
(require 'traceforge-terminal-session)

(defconst tf-ts-lab (file-name-as-directory (file-name-directory (getenv "TF_ERT_LOG"))))
(defconst tf-ts-project (expand-file-name "專案 [A] 😀" tf-ts-lab))
(defconst tf-ts-lib (expand-file-name "lisp" tf-ts-lab))
(defvar tf-ts-sends nil "本次測試收到的封包。")
(defvar tf-ts-child nil "專屬連線程序。")
(defvar tf-ts-return nil "結束回呼紀錄。")
(defvar tf-ts-mode nil "測試使用真實 shell、只記錄或產生啟動錯誤。")
(defvar tf-ts-env nil "啟動連線時的環境。")
(defvar tf-ts-cwd nil "連線程序的啟動目錄。")

(defun tf-ts-out (previous proc packet)
  "只允許隔離旗標送往測試用連線，保留產品送出的原始封包。"
  (if (not (and (processp proc)
                (string-suffix-p "traceforge-conpty.exe" (car (process-command proc)))))
      (funcall previous proc packet)
    (push packet tf-ts-sends)
    (setq tf-ts-child proc)
    (when (eq (aref packet 0) ?S)
      (setq packet (copy-sequence packet))
      (aset packet 9 (if (eq tf-ts-mode 'bad) 2 1)))
    (unless (eq tf-ts-mode 'wire) (funcall previous proc packet))))

(defun tf-ts-make (previous &rest args)
  "記下建立連線時的環境及路徑。"
  (when (string-suffix-p "traceforge-conpty.exe" (or (car (plist-get args :command)) ""))
    (setq tf-ts-env process-environment tf-ts-cwd default-directory))
  (apply previous args))

(defun tf-ts-close (buffer)
  "釋放測試 BUFFER，失敗時也不殘留連線。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (when (get-buffer-process buffer) (traceforge-terminal-session-stop))
      (kill-buffer buffer))))

(defmacro tf-ts-with (mode &rest body)
  "在專屬緩衝區中，以 MODE 監看連線並執行 BODY。"
  (declare (indent 1))
  `(let ((tf-ts-mode ,mode) tf-ts-child tf-ts-sends tf-ts-return tf-ts-env tf-ts-cwd
         (buf (generate-new-buffer "*終端測試*")))
     (unwind-protect
         (progn
           (switch-to-buffer buf)
           (setq-local default-directory tf-ts-lab)
           (advice-add 'process-send-string :around #'tf-ts-out)
           (advice-add 'make-process :around #'tf-ts-make)
           ,@body)
       (advice-remove 'make-process #'tf-ts-make)
       (advice-remove 'process-send-string #'tf-ts-out)
       (tf-ts-close buf))))

(defun tf-ts-on-exit (reason)
  "記下結束原因 REASON、回呼時連線及最後輸出。"
  (push (list reason (traceforge-terminal-session-live-p) (buffer-substring-no-properties
                                                           (max 1 (- (point-max) 512)) (point-max)))
        tf-ts-return))

(defun tf-ts-start (&optional root)
  "以測試專案或 ROOT 啟動。"
  (traceforge-terminal-session-start (or root tf-ts-project) tf-ts-lib #'tf-ts-on-exit))

(defun tf-ts-wait (condition)
  "等到 CONDITION 成立，十秒後報告最後畫面。"
  (let ((end (+ (float-time) 10)))
    (while (and (not (funcall condition)) (< (float-time) end))
      (accept-process-output nil 0.012)
      (redisplay t))
    (unless (funcall condition)
      (ert-fail (list 'timeout (buffer-substring-no-properties (max 1 (- (point-max) 180)) (point-max))
                      tf-ts-return)))))

(defun tf-ts-screen (expected)
  "等候畫面出現 EXPECTED。"
  (tf-ts-wait (lambda ()
                (save-excursion
                  (goto-char (point-max))
                  (search-backward expected nil t)))))

(defun tf-ts-send (text)
  "送出命令 TEXT，再以一般按鍵送 Enter。"
  (traceforge-terminal-session-paste text)
  (traceforge-terminal-session-send-event 'return))

(defun tf-ts-feed (output)
  "模擬主控台輸出 OUTPUT。"
  (funcall (process-filter tf-ts-child) tf-ts-child output))

(defun tf-ts-input ()
  "依封包順序取得原始輸入。"
  (let (pieces)
    (dolist (s tf-ts-sends)
      (when (= (aref s 0) ?D) (push (substring s 5) pieces)))
    (decode-coding-string (apply #'concat pieces) 'utf-8-unix)))

(defun tf-ts-reject (message &optional root)
  "檢查啟動失敗的 MESSAGE，並核對沒有回呼或殘留。"
  (let* ((timers (copy-sequence timer-list))
         (err (should-error (tf-ts-start root))))
    (should (string-match-p message (error-message-string err)))
    (should-not tf-ts-sends)
    (should-not (get-buffer-process (current-buffer)))
    (should-not tf-ts-return)
    (should-not (cl-set-difference timer-list timers))))

(ert-deftest tf-ts-missing-helper ()
  (tf-ts-with 'wire
    (let ((user-emacs-directory tf-ts-lab)) (tf-ts-reject "install-conpty.ps1"))))

(ert-deftest tf-ts-invalid-project ()
  (tf-ts-with 'wire
    (tf-ts-reject "專案" (expand-file-name "missing" tf-ts-lab))))

(ert-deftest tf-ts-missing-eat ()
  (tf-ts-with 'wire
    (let ((package-user-dir (expand-file-name "no-packages" tf-ts-lab)))
      (tf-ts-reject "install-eat.ps1"))))

(ert-deftest tf-ts-wrong-helper ()
  (tf-ts-with 'wire
    (let* ((user-emacs-directory (expand-file-name "broken/" tf-ts-lab))
           (hash (with-temp-buffer
                   (insert-file-contents (expand-file-name "native/conpty.sha256" tf-ts-lab))
                   (string-trim (buffer-string))))
           (file (expand-file-name (concat "native/" hash "/traceforge-conpty.exe") user-emacs-directory)))
      (make-directory (file-name-directory file) t)
      (with-temp-file file (insert "broken"))
      (tf-ts-reject "摘要.*install-conpty.ps1"))))

(ert-deftest tf-ts-start-packet ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (let* ((p (car (last tf-ts-sends)))
           (shell (expand-file-name "System32/WindowsPowerShell/v1.0/powershell.exe" (getenv "SystemRoot")))
           (data (decode-coding-string (substring p 10) 'utf-8-unix))
           (paths (split-string data "\0"))
           (process-environment tf-ts-env))
      (should-not (multibyte-string-p p))
      (should (= ?S (aref p 0)))
      (should (= (- (length p) 5) (aref p 1)))
      (should (equal (substring p 2 10) (unibyte-string 0 0 0 (window-max-chars-per-line) 0
                                                        (window-body-height) 0 0)))
      (should (= 2 (length paths)))
      (should (file-equal-p (car paths) shell))
      (should (file-equal-p (cadr paths) tf-ts-project))
      (should (file-equal-p tf-ts-cwd (file-name-directory (car (process-command tf-ts-child)))))
      (dolist (key '("ROOT" "FILE" "NO_PLUGINS" "NO_LSP" "SHELL"))
        (should-not (getenv (concat "TRACEFORGE_" key))))
      (should (member "DISPLAY" process-environment))
      (should (equal (getenv "HOME") (getenv-internal "HOME" initial-environment))))))

(ert-deftest tf-ts-failure-once ()
  (tf-ts-with 'bad
    (tf-ts-start)
    (tf-ts-wait (lambda () tf-ts-return))
    (traceforge-terminal-session-stop)
    (should (= 1 (length tf-ts-return)))
    (should (equal (caar tf-ts-return) "未知旗標"))
    (should-not (cadar tf-ts-return))
    (should-not (process-live-p tf-ts-child))))

(ert-deftest tf-ts-reopen ()
  (tf-ts-with 'bad
    (let ((calls 0))
      (traceforge-terminal-session-start
       tf-ts-project tf-ts-lib
       (lambda (reason)
         (cl-incf calls)
         (should (equal reason "未知旗標"))
         (should-not (traceforge-terminal-session-live-p))
         (let ((inhibit-read-only t)) (erase-buffer))
         (setq tf-ts-mode 'wire)
         (tf-ts-start)))
      (let* ((old tf-ts-child) (sentinel (process-sentinel old)))
        (tf-ts-wait (lambda () (not (eq tf-ts-child old))))
        (funcall sentinel old "finished\n")
        (tf-ts-feed "REOPENED")
        (should (traceforge-terminal-session-live-p))
        (should (equal (buffer-string) "REOPENED"))
        (should (= calls 1))
        (should-not tf-ts-return)))))

(ert-deftest tf-ts-keyboard ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (dolist (e '(?中 ?😀 up down right left home end tab backspace escape return))
      (traceforge-terminal-session-send-event e))
    (tf-ts-wait (lambda () (string-suffix-p "\r" (tf-ts-input))))
    (should (equal "中😀\e[A\e[B\e[C\e[D\e[H\e[F\t\177\e\r" (tf-ts-input)))))

(ert-deftest tf-ts-plain-paste ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (let ((text (make-string 9000 ?測)))
      (traceforge-terminal-session-paste text)
      (traceforge-terminal-session-paste "a\r\nb\nc\rd")
      (traceforge-terminal-session-send-event ?!)
      (tf-ts-wait (lambda () (string-suffix-p "!" (tf-ts-input))))
      (should (equal (concat text "a\rb\rc\rd!") (tf-ts-input))))))

(ert-deftest tf-ts-bracketed ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-feed "\e[?2004h")
    (traceforge-terminal-session-paste "甲\r\n乙")
    (tf-ts-wait (lambda () (string-suffix-p "\e[201~" (tf-ts-input))))
    (should (equal (tf-ts-input) "\e[200~甲\r乙\e[201~"))))

(ert-deftest tf-ts-paste-no-escape ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-feed "\e[?2004h")
    (traceforge-terminal-session-paste "A\e[201~B\e[20\e[201~1~C")
    (tf-ts-wait (lambda () (string-suffix-p "\e[201~" (tf-ts-input))))
    (should (equal (tf-ts-input) "\e[200~ABC\e[201~"))))

(ert-deftest tf-ts-nested-paste ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-feed "\e[?2004h")
    (let* ((sample (concat (make-string 8000 ?\e) (apply #'concat (make-list 8000 "[201~")) "ok"))
           (begin (float-time)))
      (traceforge-terminal-session-paste sample)
      (let ((elapsed (- (float-time) begin)))
        (message "巢狀標記貼上耗時 %.3f ms" (* 1000 elapsed))
        (should (equal (tf-ts-input) "\e[200~ok\e[201~"))
        (should (<= elapsed 0.150))))))

(ert-deftest tf-ts-interrupt-queue ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-feed "\e[?2004h")
    (traceforge-terminal-session-paste (make-string 1048576 ?x))
    (traceforge-terminal-session-send-event ?!)
    (tf-ts-wait (lambda () (string-prefix-p "\e[200~x" (tf-ts-input))))
    (traceforge-terminal-session-send-event ?\C-c)
    (let ((sent (tf-ts-input)))
      (should (< (length sent) 1048576))
      (should-not (string-search "!" sent))
      (should (string-suffix-p "\e[201~\C-c" sent)))))

(ert-deftest tf-ts-osc ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (let ((cwd default-directory) (title frame-title-format)
          (interprogram-cut-function (lambda (&rest _) (ert-fail "不可寫入剪貼簿")))
          (interprogram-paste-function (lambda () (ert-fail "不可讀取剪貼簿"))))
      (tf-ts-feed "\e]0;Title\a\e]7;file://localhost/C:/\a\e]52;c;YWJj\a\e]52;c;?\aTEXT")
      (should (equal cwd default-directory))
      (should (equal title frame-title-format))
      (should-not (string-match-p "YWJj" (tf-ts-input)))
      (should (equal (buffer-string) "TEXT")))))

(ert-deftest tf-ts-scroll-history ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (traceforge-terminal-session-resize 100 10)
    (tf-ts-feed (mapconcat (lambda (i) (format "ROW-%05d\r\n" i)) (number-sequence 1 6000) ""))
    (should (= 5009 (count-lines (point-min) (point-max))))
    (should (string-prefix-p "ROW-00992" (buffer-string)))
    (goto-char (point-min))
    (forward-line 70)
    (set-window-start nil (point))
    (let ((line (thing-at-point 'line t)))
      (tf-ts-feed "NEW\r\n")
      (should (equal line (thing-at-point 'line t)))
      (should (= (point) (window-start))))
    (traceforge-terminal-session-send-event ?x)
    (should (= (point) (point-max)))))

(ert-deftest tf-ts-independent ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-feed "甲")
    (let ((a (current-buffer))
          (p tf-ts-child))
      (tf-ts-with 'wire
        (tf-ts-start)
        (tf-ts-feed "乙")
        (should (equal (traceforge-terminal-session-copy-text 1 (point-max)) "乙"))
        (should-not (eq p tf-ts-child))
        (kill-buffer (current-buffer))
        (should-not (process-live-p tf-ts-child))
        (should-not tf-ts-return))
      (switch-to-buffer a)
      (should (traceforge-terminal-session-live-p))
      (should (equal (traceforge-terminal-session-copy-text 1 (point-max)) "甲"))
      (traceforge-terminal-session-stop)
      (traceforge-terminal-session-stop)
      (should-not (process-live-p p))
      (should-not tf-ts-return))))

(defun tf-ts-interactive (kind)
  "在真實 KIND 工作階段編輯中文並切換畫面。"
  (tf-ts-with 'real
    (let ((traceforge-terminal-session-shell kind))
      (tf-ts-start)
      (tf-ts-screen "> ")
      (tf-ts-send "function prompt {'TF> '};$PSVersionTable.PSVersion.Major")
      (tf-ts-screen (if (eq kind 'pwsh) "\n7\nTF> " "\n5\nTF> "))
      (traceforge-terminal-session-paste "'中文")
      (tf-ts-screen "文")
      (should (= 9 (current-column)))
      (traceforge-terminal-session-send-event 'backspace)
      (tf-ts-wait (lambda () (= 7 (current-column))))
      (tf-ts-send "字'")
      (tf-ts-wait (lambda () (string-search "\n中字\nTF> "
                                            (traceforge-terminal-session-copy-text 1 (point-max)))))
      (tf-ts-send "'SLEEP'+'ING';Start-Sleep 30")
      (tf-ts-screen "\nSLEEPING")
      (traceforge-terminal-session-send-event ?\C-c)
      (tf-ts-wait (lambda () (string-suffix-p "TF> " (buffer-string))))
      (tf-ts-send "21*2")
      (tf-ts-screen "\n42\nTF> ")
      (traceforge-terminal-session-resize 72 18)
      (tf-ts-send "$Host.UI.RawUI.WindowSize.ToString()")
      (tf-ts-screen "\n72,18\nTF> ")
      (tf-ts-send ".\\screen.ps1")
      (tf-ts-screen "SCREEN-READY")
      (traceforge-terminal-session-send-event ?x)
      (tf-ts-screen "KEY-x")
      (traceforge-terminal-session-send-event ?q)
      (tf-ts-wait (lambda () (and (not (string-search "KEY-x" (buffer-string)))
                                  (string-match-p "72,18" (buffer-string))
                                  (string-suffix-p "TF> " (buffer-substring-no-properties 1 (point)))
                                  (string-blank-p (buffer-substring-no-properties (point) (point-max))))))
      (tf-ts-send "'FINAL'+'-OUTPUT';exit 7")
      (tf-ts-wait (lambda () tf-ts-return))
      (should (= 1 (length tf-ts-return)))
      (should-not (caar tf-ts-return))
      (should-not (cadar tf-ts-return))
      (should (string-search "FINAL-OUTPUT" (nth 2 (car tf-ts-return)))))))

(ert-deftest tf-ts-powershell ()
  (tf-ts-interactive 'powershell))

(ert-deftest tf-ts-pwsh ()
  (tf-ts-interactive 'pwsh))

(ert-deftest tf-ts-decode ()
  (tf-ts-with 'real
    (let ((traceforge-terminal-session-shell 'pwsh)
          (read-process-output-max 1))
      (tf-ts-start)
      (should (eq 'utf-8-unix (car (process-coding-system tf-ts-child))))
      (tf-ts-screen "> ")
      (tf-ts-send (concat "[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);"
                          "1..100|%{[Console]::Write('中😀')};'LAST'+'ROW'"))
      (tf-ts-screen "LASTROW")
      (should (string-search (apply #'concat (make-list 100 "中😀"))
                             (traceforge-terminal-session-copy-text 1 (point-max)))))))

(defun tf-ts-busy ()
  "讓 PowerShell 回報自己的 PID 並持續輸出。"
  (tf-ts-start)
  (tf-ts-screen "> ")
  (tf-ts-send "'SHELL-'+$PID;1..200000|%{'BUSY-{0:D6}' -f $_};Start-Sleep 40")
  (tf-ts-screen "BUSY-000100")
  (save-excursion
    (goto-char 1)
    (re-search-forward "SHELL-\\([0-9]+\\)")
    (string-to-number (match-string 1))))

(ert-deftest tf-ts-close-busy ()
  (tf-ts-with 'real
    (let* ((traceforge-terminal-session-shell 'pwsh)
           (id (tf-ts-busy))
           (helper (process-id tf-ts-child))
           (before (copy-sequence timer-list))
           (next nil)
           (gap 0.0)
           (last (float-time)))
      (should (memq id (list-system-processes)))
      (traceforge-terminal-session-paste (make-string 1048576 ?x))
      (run-at-time 0.5 nil (lambda () (setq next t)))
      (tf-ts-wait (lambda ()
                    (setq gap (max gap (- (float-time) last)) last (float-time))
                    next))
      (traceforge-terminal-session-send-event ?!)
      (let ((n (length (tf-ts-input))))
        (should (> n 100))
        (should (< n 1048576)))
      (message "大型貼上操作最長間隔 %.3f ms" (* gap 1000))
      (should (< gap 0.150))
      (traceforge-terminal-session-stop)
      (should-not (traceforge-terminal-session-live-p))
      (should-not (cl-set-difference timer-list before))
      (tf-ts-wait (lambda ()
                    (let ((ids (list-system-processes)))
                      (not (or (memq helper ids) (memq id ids))))))
      (should-not tf-ts-return))))

(defmacro tf-ts-in-popup (&rest body)
  "選取與編輯器底色不同的子視窗，執行 BODY。"
  (declare (indent 0))
  `(let ((parent (selected-frame)) (saved-appearance (traceforge-appearance-current)) child)
     (unwind-protect
         (progn
           (traceforge-appearance-apply '(:theme "Islands Dark" :scheme "Light"))
           (setq child (make-frame (list (cons 'parent-frame parent) '(minibuffer . nil)
                                         '(width . 20) '(height . 3) '(undecorated . t)
                                         (cons 'background-color (face-background 'mode-line)))))
           (set-window-buffer (frame-selected-window child) (get-buffer-create "*scratch*"))
           (select-frame child)
           (should-not (equal (face-background 'default) (face-background 'default parent)))
           ,@body)
       (select-frame parent)
       (when (frame-live-p child) (delete-frame child))
       (traceforge-appearance-apply saved-appearance))))

(defun tf-ts-ink (position property)
  "讀取終端 POSITION 的文字屬性 PROPERTY。"
  (with-current-buffer (process-buffer tf-ts-child)
    (plist-get (get-text-property position 'face) property)))

(ert-deftest tf-ts-ansi ()
  (tf-ts-with 'wire
    (tf-ts-start)
    (tf-ts-in-popup
      (dotimes (index 16)
        (let ((code (+ (if (< index 8) 30 82) index))
              (color (face-foreground (intern (format "traceforge-appearance-ansi-%d" index)))))
          (tf-ts-feed (format "\e[%d;%dmX" code (+ 10 code)))
          (should (equal color (tf-ts-ink (1+ index) :foreground)))
          (should (equal color (tf-ts-ink (1+ index) :background)))))
      (tf-ts-feed "\e[0;93mA")
      (traceforge-appearance-apply '(:scheme "Islands Dark"))
      (tf-ts-feed "B\e[93mC\e[38;5;6mD")
      (should (equal "#7b6c00" (tf-ts-ink 17 :foreground)))
      (should (equal "#7b6c00" (tf-ts-ink 18 :foreground)))
      (should (equal "#ffec1a" (tf-ts-ink 19 :foreground)))
      (should (equal "#47ccbd" (tf-ts-ink 20 :foreground))))))

(defun tf-ts-eat-colors ()
  "讀取套件原有的 256 個顏色。"
  (cl-loop for i below 256 collect (face-foreground (intern (format "eat-term-color-%d" i)) nil t)))

(ert-deftest tf-ts-extended-colors ()
  (tf-ts-with 'wire
    (traceforge-terminal-session--activate)
    (let ((before (tf-ts-eat-colors)))
      (tf-ts-start)
      (tf-ts-in-popup
        (dotimes (i 240)
          (tf-ts-feed (format "\r\e[38;5;%dmX" (+ i 16)))
          (should (equal (nth (+ i 16) before) (tf-ts-ink 1 :foreground))))
        (tf-ts-feed "\r\e[38;2;18;52;86;48;2;171;205;239mX")
        (should (equal "#123456" (tf-ts-ink 1 :foreground)))
        (should (equal "#abcdef" (tf-ts-ink 1 :background)))
        (should (equal before (tf-ts-eat-colors)))))))

(defun tf-ts-run ()
  "以原生視窗執行本機終端工作階段測試。"
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (prefer-coding-system 'utf-8)
  (setq package-user-dir (expand-file-name "packages" user-emacs-directory)
        package-directory-list nil package-archives nil package-quickstart nil
        native-comp-jit-compilation nil gc-cons-threshold (* 32 1024 1024)
        message-log-max t create-lockfiles nil)
  (set-frame-size nil 100 25)
  (redisplay t)
  (let ((stats (ert-run-tests-batch "^tf-ts-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-ts-run 95)
