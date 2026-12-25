;;; code-mereology-leaf: lisp/sd-leaf-terminal-view.md -*- lexical-binding: t; -*-
(require 'traceforge-terminal-view)
(require 'traceforge-appearance)
(load (expand-file-name "terminal-session.el" (file-name-directory load-file-name)) nil t t)
(remove-hook 'window-setup-hook #'tf-ts-run)

(defvar tf-tv-events nil "操作介面的通知。")
(defvar tf-tv-clip nil "專用剪貼簿。")
(defvar tf-tv-origin nil "終端所在的主視窗。")
(defconst tf-tv-terminal "ActivateTerminalToolWindow")
(defconst tf-tv-close "CloseContent")
(defconst tf-tv-project "ActivateProjectToolWindow")

(defun tf-tv-notify (event reason)
  "記下 EVENT、REASON、緩衝區和通知當下的連線狀態。"
  (push (list event reason (current-buffer) (and (traceforge-terminal-session-live-p) t))
        tf-tv-events))

(defmacro tf-tv-with (mode &rest body)
  "在隔離的 MODE 工作階段操作 BODY，完全替換系統剪貼簿。"
  (declare (indent 1))
  (let ((buffer (make-symbol "view")))
    `(tf-ts-with ,mode
       (let ((,buffer (current-buffer)) (tf-tv-origin (selected-frame))
             (traceforge-actions--registry nil) (traceforge-actions--copies nil)
             (traceforge-actions--profile "IntelliJ (Windows)")
             (interprogram-cut-function (lambda (s) (setq tf-tv-clip s)))
             (interprogram-paste-function (lambda () tf-tv-clip))
             (transient-mark-mode t) (select-enable-clipboard t)
             kill-ring kill-ring-yank-pointer tf-tv-clip tf-tv-events)
         (cl-letf (((symbol-function 'gui-get-selection) (lambda (type &rest _) (when (eq type 'CLIPBOARD) tf-tv-clip)))
                   ((symbol-function 'gui-set-selection) (lambda (type s) (when (eq type 'CLIPBOARD) (setq tf-tv-clip s)))))
           (unwind-protect
               (progn
                 (traceforge-actions-mode 1)
                 (traceforge-actions-register tf-tv-close #'ignore '(:keys ("C-<f4>")))
                 (traceforge-actions-register tf-tv-project #'ignore '(:keys ("M-1")))
                 ,@body)
             (when (buffer-live-p ,buffer)
               (with-current-buffer ,buffer (kill-buffer ,buffer)))
             (traceforge-actions-mode -1)))))))

(defun tf-tv-open ()
  "開啟單一終端。"
  (traceforge-terminal-view-open tf-ts-project tf-ts-lib #'tf-tv-notify))

(defun tf-tv-select (text)
  "將畫面的最後一處 TEXT 設為選取範圍。"
  (goto-char (point-max))
  (search-backward text)
  (push-mark (point) t t)
  (forward-char (length text)))

(defun tf-tv-active ()
  "目前子視窗中的文字。"
  (should (eq tf-tv-origin (frame-parent)))
  (buffer-substring-no-properties (point-min) (point-max)))

(defun tf-tv-confirm ()
  "以預設鍵開啟確認並檢查文案。"
  (execute-kbd-macro [C-f4])
  (let ((text (tf-tv-active)))
    (dolist (s '("Process 'Local' Is Running" "Do you want to terminate the process 'Local'?"
                 "Terminate" "Cancel"))
      (should (string-search s text)))))

(ert-deftest tf-tv-copy ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (tf-ts-feed "abc")
    (dolist (key '([3] [C-insert]))
      (tf-tv-select "abc")
      (setq tf-tv-clip nil)
      (execute-kbd-macro key)
      (should (equal "abc" tf-tv-clip))
      (should-not (text-properties-at 0 tf-tv-clip))
      (should-not (region-active-p)))
    (execute-kbd-macro [C-insert])
    (should (equal "abc" tf-tv-clip))
    (should (equal "" (tf-ts-input)))
    (execute-kbd-macro [3])
    (should (equal "\C-c" (tf-ts-input)))))

(ert-deftest tf-tv-paste ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (tf-ts-feed "abc")
    (setq kill-ring '("不可以貼上") kill-ring-yank-pointer kill-ring)
    (execute-kbd-macro [22])
    (should (equal "" (tf-ts-input)))
    (setq tf-tv-clip "甲\r\n乙")
    (dolist (key '([22] [S-insert]))
      (tf-tv-select "abc")
      (execute-kbd-macro key)
      (should-not (region-active-p)))
    (should (equal "甲\r乙甲\r乙" (tf-ts-input)))
    (dolist (key '([mouse-2] [down-mouse-2] [mouse-3] [down-mouse-3]))
      (should (eq (key-binding key) #'ignore)))))

(ert-deftest tf-tv-selection-output ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (tf-ts-feed (concat "first\r\n" (apply #'concat (make-list 80 "aaa\r\n"))))
    (tf-tv-select "first")
    (set-window-start nil 1)
    (tf-ts-feed "next\r\n")
    (should (use-region-p))
    (should (equal "first" (buffer-substring-no-properties (region-beginning) (region-end))))
    (execute-kbd-macro "a")
    (should-not (region-active-p))
    (should (equal "a" (tf-ts-input)))))

(ert-deftest tf-tv-events ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (execute-kbd-macro [escape])
    (should (equal "\e" (tf-ts-input)))
    (dolist (key '([5] [7] [24] [8] [?\M-x] [tab] [return] [backspace] [?中] [traceforge-double-shift]))
      (execute-kbd-macro key))
    (should (equal "\e\C-e\C-g\C-x\C-h\ex\t\r\177中" (tf-ts-input)))
    (should (eq (key-binding [M-f4]) #'traceforge-actions-close-window))))

(defun tf-tv-refocus ()
  "切離再切回終端，讓實際重繪觸發監聽。"
  (let ((window (selected-window)) (buffer (generate-new-buffer " *焦點*")))
    (unwind-protect
        (progn
          (select-window (split-window-below))
          (set-window-buffer (selected-window) buffer)
          (redisplay t)
          (select-window window)
          (redisplay t))
      (delete-other-windows window)
      (kill-buffer buffer))))

(defconst tf-tv-kept
  '(("ActivateTerminalToolWindow" "M-<f12>") ("ActivateProjectToolWindow" "M-1")
    ("ActivateFindToolWindow" "M-3") ("ActivateProblemsViewToolWindow" "M-6")
    ("HideActiveWindow" "S-<escape>") ("FindInPath" "C-S-f") ("GotoClass" "C-n")
    ("GotoFile" "C-S-n") ("GotoSymbol" "C-M-S-n") ("GotoAction" "C-S-a") ("ShowSettings" "C-M-s"))
  "各工作台命令的測試鍵。")

(defun tf-tv-check-kept ()
  "區分保留動作與應送往 shell 的按鍵。"
  (let ((pass '(("RecentFiles" "C-e") ("NextTab" "M-<right>") ("PreviousTab" "M-<left>")))
        calls)
    (traceforge-actions-unregister tf-tv-project)
    (pcase-dolist (`(,id ,key) (append tf-tv-kept pass))
      (let ((action id))
        (traceforge-actions-register id (lambda () (interactive) (push action calls)) (list :keys (list key)))))
    (tf-tv-open)
    (pcase-dolist (`(,id ,key) tf-tv-kept)
      (execute-kbd-macro (kbd key))
      (should (equal (pop calls) id)))
    (dolist (pair pass)
      (let ((before (tf-ts-input)))
        (execute-kbd-macro (kbd (cadr pair)))
        (should-not calls)
        (should (> (length (tf-ts-input)) (length before)))))
    (traceforge-actions-unregister tf-tv-terminal)))

(ert-deftest tf-tv-keys ()
  (tf-tv-with 'wire
    (tf-tv-check-kept)
    (let (calls)
      (traceforge-actions-register tf-tv-terminal (lambda () (interactive) (push 'toggle calls))
                                   '(:keys ("M-<f12>")))
      (tf-tv-refocus)
      (execute-kbd-macro [M-f12])
      (should (equal calls '(toggle)))
      (traceforge-actions-copy "測試")
      (traceforge-actions-bind tf-tv-terminal '("C-x C-o"))
      (traceforge-actions-bind tf-tv-project nil)
      (traceforge-actions-bind tf-tv-close '("C-c C-f" "C-<f9>"))
      (tf-tv-refocus)
      (execute-kbd-macro [24 15])
      (should (= 2 (length calls)))
      (setq tf-ts-sends nil)
      (dolist (key '([M-f12] [C-f5] [S-f1] [C-S-f1])) (execute-kbd-macro key))
      (should (equal "\e[24;3~\e[15;5~\e[1;2P\e[1;6P" (tf-ts-input)))
      (execute-kbd-macro [?\M-1])
      (should (= 2 (length calls)))
      (should (string-suffix-p "\e1" (tf-ts-input)))
      (execute-kbd-macro [3])
      (should (string-suffix-p "\C-c" (tf-ts-input)))
      (execute-kbd-macro [C-f9])
      (should (string-search "Terminate" (tf-tv-active)))
      (execute-kbd-macro [escape])
      (traceforge-actions-bind tf-tv-close '("C-v"))
      (traceforge-terminal-view-refresh)
      (setq tf-tv-clip "clip")
      (execute-kbd-macro [22])
      (should (string-suffix-p "clip" (tf-ts-input))))))

(ert-deftest tf-tv-precedence ()
  (tf-tv-with 'wire
    (let ((minor-mode-map-alist
           (cons (cons t (define-keymap "C-e" #'ignore "C-v" #'ignore "M-x" #'ignore))
                 minor-mode-map-alist)))
      (tf-tv-open)
      (setq tf-tv-clip "!")
      (execute-kbd-macro [5 22 ?\M-x])
      (should (equal "\C-e!\ex" (tf-ts-input)))
      (with-temp-buffer
        (should (eq (key-binding [5]) #'ignore))
        (should (eq (key-binding [22]) #'ignore))))))

(defun tf-tv-resizes ()
  "取出目前收到的尺寸封包。"
  (cl-remove-if-not (lambda (p) (= ?R (aref p 0))) tf-ts-sends))

(ert-deftest tf-tv-size ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((buffer (current-buffer))
          (window (selected-window))
          (other (generate-new-buffer " *另一工具*")))
      (unwind-protect
          (progn
            (traceforge-terminal-view-refresh)
            (should-not (tf-tv-resizes))
            (split-window-below)
            (redisplay t)
            (tf-ts-wait (lambda () (= (length (tf-tv-resizes)) 1)))
            (set-window-buffer window other)
            (delete-other-windows window)
            (redisplay t)
            (with-current-buffer buffer
              (traceforge-terminal-view-refresh)
              (should (= 1 (length (tf-tv-resizes)))))
            (set-window-buffer window buffer)
            (redisplay t)
            (with-current-buffer buffer
              (should (= 2 (length (tf-tv-resizes))))
              (traceforge-terminal-view-refresh)
              (should (= 2 (length (tf-tv-resizes))))
              (let ((p (car (tf-tv-resizes))))
                (should (= (window-max-chars-per-line) (aref p 5)))
                (should (= (window-body-height) (aref p 7))))))
        (delete-other-windows window)
        (kill-buffer other)))))

(defun tf-tv-click (label)
  "在確認視窗點擊 LABEL。"
  (redisplay t)
  (let* ((case-fold-search nil)
         (position (save-excursion
                    (goto-char 1)
                    (search-forward label)
                    (posn-at-point (- (point) 2)))))
    (should position)
    (execute-kbd-macro (vector (list 'mouse-1 position)))))

(defun tf-tv-closed (buffer)
  "確認 BUFFER 收到唯一的結束事件且沒有連線。"
  (should (eq (selected-frame) tf-tv-origin))
  (should (equal (list (list 'close nil buffer nil)) tf-tv-events))
  (should-not (process-live-p tf-ts-child)))

(ert-deftest tf-tv-cancel ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((terminal (current-buffer)))
      (dolist (key '([escape] [M-f4] [tab return] [backtab return] [S-tab return]
                     [right return] [left 32]))
        (tf-tv-confirm)
        (execute-kbd-macro key)
        (should (eq (current-buffer) terminal))
        (should (traceforge-terminal-session-live-p))
        (should-not tf-tv-events))
      (tf-tv-confirm)
      (tf-tv-click "Cancel")
      (should (eq (current-buffer) terminal))
      (should-not tf-tv-events)
      (tf-tv-confirm)
      (tf-tv-click "Terminate")
      (tf-tv-closed terminal))))

(ert-deftest tf-tv-confirm-default ()
  (dolist (keys '([return] [32] [tab backtab return]))
    (tf-tv-with 'wire
      (tf-tv-open)
      (let ((terminal (current-buffer)))
        (tf-tv-confirm)
        (let ((prompt (selected-frame)))
          (execute-kbd-macro [C-f4])
          (should (eq (selected-frame) prompt)))
        (execute-kbd-macro keys)
        (tf-tv-closed terminal)
        (traceforge-terminal-view-stop)
        (tf-tv-closed terminal)))))

(ert-deftest tf-tv-dismissed ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((terminal (current-buffer)))
      (tf-tv-confirm)
      (delete-frame (selected-frame) t)
      (tf-ts-wait (lambda () (not traceforge-popup--frame)))
      (tf-tv-confirm)
      (execute-kbd-macro [escape])
      (with-current-buffer terminal
        (should (traceforge-terminal-session-live-p))
        (should-not tf-tv-events)))))

(defun tf-tv-hooks ()
  "記下本緩衝區及全域的鍵位和視窗監聽。"
  (mapcar (lambda (var) (list (copy-sequence (symbol-value var)) (copy-sequence (default-value var))))
          '(emulation-mode-map-alists window-size-change-functions window-selection-change-functions)))

(ert-deftest tf-tv-other-owner ()
  "從另一個終端停止確認中的工作階段，只撤回原本的確認。"
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((first (current-buffer)) (second (generate-new-buffer " *其他終端*")))
      (unwind-protect
          (progn
            (switch-to-buffer second)
            (tf-tv-open)
            (switch-to-buffer first)
            (tf-tv-confirm)
            (let ((frame (selected-frame)))
              (with-current-buffer second
                (with-current-buffer first (traceforge-terminal-view-stop))
                (should (eq second (current-buffer)))
                (should (traceforge-terminal-session-live-p)))
              (should-not (frame-live-p frame))
              (should-not tf-tv-events)))
        (when (buffer-live-p second) (kill-buffer second))))))

(ert-deftest tf-tv-stop-confirming ()
  (dolist (action '(stop kill))
    (tf-tv-with 'wire
      (let ((terminal (current-buffer)) (before (tf-tv-hooks)))
        (tf-tv-open)
        (tf-tv-confirm)
        (let ((prompt (selected-frame)))
          (with-current-buffer terminal
            (if (eq action 'stop)
                (traceforge-terminal-view-stop)
              (kill-buffer terminal)))
          (should-not (frame-live-p prompt))
          (should-not tf-tv-events)
          (should-not (process-live-p tf-ts-child))
          (when (buffer-live-p terminal)
            (switch-to-buffer terminal)
            (should (equal before (tf-tv-hooks)))
            (let ((inhibit-read-only t)) (erase-buffer))
            (tf-tv-open)
            (execute-kbd-macro "z")
            (should (equal (tf-ts-input) "z"))
            (should (traceforge-terminal-session-live-p))))))))

(ert-deftest tf-tv-exit-confirming ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((terminal (current-buffer)) (packet (car tf-ts-sends)))
      (tf-tv-confirm)
      (let ((tf-ts-mode 'bad)) (process-send-string tf-ts-child packet))
      (tf-ts-wait (lambda () tf-tv-events))
      (should (eq (selected-frame) tf-tv-origin))
      (should (equal tf-tv-events (list (list 'close "未知旗標" terminal nil))))
      (should-not (process-live-p tf-ts-child)))))

(defun tf-tv-header (window button)
  "在其他窗格操作 WINDOW 標題列的 BUTTON。"
  (redisplay t)
  (let* ((title (with-current-buffer (window-buffer window)
                  (format-mode-line header-line-format 'header-line window)))
         (index (string-search button title)))
    (should (string-search "Terminal" title))
    (should (string-search "Local" title))
    (should index)
    (let* ((map (or (get-text-property index 'local-map title) (get-text-property index 'keymap title)))
           (command (or (lookup-key map [header-line mouse-1]) (lookup-key map [mouse-1]))))
      (should (commandp command))
      (let ((last-input-event (list 'mouse-1 (list window 'header-line '(0 . 0) 0))))
        (call-interactively command nil (vector last-input-event))))))

(ert-deftest tf-tv-header ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((terminal (current-buffer)) (window (selected-window))
          (buffer (generate-new-buffer " *其他窗格*")))
      (unwind-protect
          (progn
            (select-window (split-window-below))
            (switch-to-buffer buffer)
            (redisplay t)
            (should (eq buffer (current-buffer)))
            (tf-tv-header window "−")
            (should (equal tf-tv-events (list (list 'hide nil terminal t))))
            (should (with-current-buffer terminal (traceforge-terminal-session-live-p)))
            (should (eq buffer (current-buffer)))
            (tf-tv-header window "×")
            (should (string-search "Terminate" (tf-tv-active)))
            (execute-kbd-macro [escape])
            (should (with-current-buffer terminal (traceforge-terminal-session-live-p))))
        (delete-other-windows window)
        (kill-buffer buffer)))))

(ert-deftest tf-tv-exit-from-editor ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((terminal (current-buffer)) (packet (car tf-ts-sends))
          (window (selected-window)) (editor (generate-new-buffer " *編輯窗*")))
      (unwind-protect
          (let ((origin (split-window-below)))
            (select-window origin)
            (switch-to-buffer editor)
            (tf-tv-header window "×")
            (should (string-search "Terminate" (tf-tv-active)))
            (let ((tf-ts-mode 'bad)) (process-send-string tf-ts-child packet))
            (tf-ts-wait (lambda () tf-tv-events))
            (should-not traceforge-popup--frame)
            (should (eq (selected-window) origin))
            (should (eq editor (window-buffer origin)))
            (should (equal tf-tv-events (list (list 'close "未知旗標" terminal nil)))))
        (delete-other-windows window)
        (kill-buffer editor)))))

(defun tf-tv-stream ()
  "送出超過一頁的文字。"
  (tf-ts-feed (apply #'concat (make-list 80 "abc\r\n"))))

(ert-deftest tf-tv-follow-confirming ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (let ((window (selected-window)) (screen traceforge-terminal-session--screen))
      (tf-tv-confirm)
      (tf-tv-stream)
      (should (= (window-start window) (eat-term-display-beginning screen)))
      (should (= (window-point window) (eat-term-display-cursor screen)))
      (execute-kbd-macro [escape])
      (tf-ts-feed "xyz\r\n")
      (should (= (window-start window) (eat-term-display-beginning screen)))
      (should (= (window-point window) (eat-term-display-cursor screen))))))

(ert-deftest tf-tv-history-confirming ()
  (tf-tv-with 'wire
    (tf-tv-open)
    (tf-ts-feed "first\r\n")
    (tf-tv-stream)
    (goto-char 5)
    (set-window-start nil 1)
    (let ((window (selected-window)))
      (tf-tv-confirm)
      (tf-tv-stream)
      (should (= (window-start window) 1))
      (with-current-buffer (window-buffer window)
        (should (equal (buffer-substring-no-properties 1 6) "first")))
      (execute-kbd-macro [escape])
      (tf-ts-feed "xyz\r\n")
      (should (= (window-start window) 1))
      (should (equal (buffer-substring-no-properties 1 6) "first")))))

(ert-deftest tf-tv-failed-open ()
  (tf-tv-with 'wire
    (let ((keys (copy-sequence emulation-mode-map-alists))
          (user-emacs-directory tf-ts-lab)
          (hooks (copy-sequence window-size-change-functions))
          (watchers (copy-sequence window-selection-change-functions)))
      (should (string-match-p "install-conpty" (error-message-string (should-error (tf-tv-open)))))
      (should (equal emulation-mode-map-alists keys))
      (should (equal hooks window-size-change-functions))
      (should (equal watchers window-selection-change-functions))
      (should-not (get-buffer-process (current-buffer)))
      (should-not tf-tv-events)
      (should (eq (key-binding [C-f4]) #'ignore)))))

(defun tf-tv-send (text)
  "使用貼上及實體 Enter 送出 TEXT。"
  (setq tf-tv-clip text)
  (execute-kbd-macro [22])
  (execute-kbd-macro [return]))

(defun tf-tv-prompt ()
  "等候提示符與游標。"
  (tf-ts-wait (lambda () (string-suffix-p "\nTEST> " (buffer-substring-no-properties 1 (point))))))

(defun tf-tv-screen-test ()
  "調整畫面並操作替代畫面。"
  (let ((window (selected-window)))
    (unwind-protect
        (progn
          (split-window-below)
          (redisplay t)
          (traceforge-terminal-view-refresh)
          (tf-tv-send "$Host.UI.RawUI.WindowSize.ToString()")
          (tf-ts-screen (format "\n%d,%d\nTEST> " (window-max-chars-per-line) (window-body-height)))
          (tf-tv-send ".\\screen.ps1")
          (tf-ts-screen "SCREEN-READY")
          (execute-kbd-macro "x")
          (tf-ts-screen "KEY-x")
          (execute-kbd-macro "q")
          (tf-tv-prompt)
          (should-not (string-search "KEY-x" (buffer-string))))
      (delete-other-windows window)
      (redisplay t)
      (traceforge-terminal-view-refresh))))

(defun tf-tv-interactive (kind)
  "以 KIND 的真實終端執行輸入、輸出、複製、貼上與中斷。"
  (tf-tv-with 'real
    (let ((traceforge-terminal-session-shell kind)
          (buffer (current-buffer)))
      (tf-tv-open)
      (tf-ts-screen "> ")
      (tf-tv-send "function prompt {'TEST> '};'準'+'備'")
      (tf-tv-prompt)
      (execute-kbd-macro [?' ?中 ?文 ?' return])
      (tf-ts-wait (lambda () (string-search "\n中文\nTEST> "
                                            (traceforge-terminal-session-copy-text 1 (point-max)))))
      (goto-char (point-max))
      (search-backward "\nTEST> ")
      (push-mark (point) t t)
      (beginning-of-line)
      (execute-kbd-macro [3])
      (should (equal tf-tv-clip "中文"))
      (tf-tv-screen-test)
      (tf-tv-send "'SLEEP'+'ING';Start-Sleep 30")
      (tf-ts-screen "\nSLEEPING")
      (execute-kbd-macro [3])
      (tf-tv-prompt)
      (tf-tv-send "exit")
      (tf-ts-wait (lambda () tf-tv-events))
      (tf-tv-closed buffer))))

(ert-deftest tf-tv-powershell ()
  (tf-tv-interactive 'powershell))

(ert-deftest tf-tv-pwsh ()
  (tf-tv-interactive 'pwsh))

(defun tf-tv-run ()
  "在測試視窗執行終端操作。"
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (prefer-coding-system 'utf-8)
  (setq package-user-dir (expand-file-name "packages" user-emacs-directory)
        package-directory-list nil package-archives nil package-quickstart nil
        native-comp-jit-compilation nil gc-cons-threshold (* 32 1024 1024)
        message-log-max t create-lockfiles nil)
  (set-frame-size nil 100 25)
  (redisplay t)
  (let ((stats (ert-run-tests-batch "^tf-tv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-tv-run 95)
