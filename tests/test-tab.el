;;; code-mereology-leaf: lisp/sd-leaf-test-tab.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-test-tab)

(defconst tf-tt-name "測試分頁")
(defconst tf-tt-dir "C:/模組/")
(defconst tf-tt-run-line "{\"Action\":\"run\",\"Package\":\"p\",\"Test\":\"TestOne\"}\n")
(defconst tf-tt-out "{\"Action\":\"output\",\"Package\":\"p\",\"Test\":\"TestOne\",\"Output\":\"甲\"}\n")
(defconst tf-tt-pass (concat "{\"Action\":\"pass\",\"Package\":\"p\",\"Test\":\"TestOne\"}\n"
                             "{\"Action\":\"pass\",\"Package\":\"p\"}"))
(defconst tf-tt-reason "測試診斷")
(defconst tf-tt-close-log '(released clean stop start))
(defconst tf-tt-end-log '(ended clean paint start))
(defvar tf-tt-owner)
(defvar tf-tt-left)
(defvar tf-tt-right)
(defvar tf-tt-log)
(defvar tf-tt-hook)
(defvar tf-tt-during)
(defvar tf-tt-receive)
(defvar tf-tt-done)
(defvar tf-tt-events)
(defvar tf-tt-input)
(defvar tf-tt-timers)
(defvar tf-tt-canceled)
(defvar tf-tt-fault)
(defvar tf-tt-seen)

(defun tf-tt-fail (stage)
  "在 STAGE 指定的階段模擬錯誤。"
  (when (eq stage tf-tt-fault) (error "%s" tf-tt-reason)))

(defun tf-tt-prepared (config source)
  "核對 CONFIG 與 SOURCE，保留接收輸出的入口。"
  (should (equal source tf-tt-dir))
  (should (equal (plist-get config :name) tf-tt-name))
  (setq tf-tt-receive (plist-get config :consume))
  (should (functionp tf-tt-receive))
  (tf-tt-fail 'prepare)
  'packet)

(defun tf-tt-start (packet callback)
  "確認收到的 PACKET，保存 CALLBACK。"
  (should (eq packet 'packet))
  (should (eq tf-tt-owner (current-buffer)))
  (setq tf-tt-done callback)
  (push 'start tf-tt-log)
  (tf-tt-fail 'start))

(defun tf-tt-note (event)
  "從程序緩衝區接收 EVENT，必要時模擬在通知內關閉。"
  (push event tf-tt-log)
  (push (current-buffer) tf-tt-seen)
  (when (eq tf-tt-during event) (kill-buffer tf-tt-owner))
  (tf-tt-fail event))

(defun tf-tt-clean ()
  "記錄清理次數。"
  (push 'clean tf-tt-log)
  (tf-tt-fail 'clean))

(defun tf-tt-create (&rest extra)
  "以 EXTRA 補充設定並準備測試分頁。"
  (setq tf-tt-input (append (list :name tf-tt-name :cleanup #'tf-tt-clean) extra))
  (setq tf-tt-owner (traceforge-test-tab-prepare tf-tt-input tf-tt-dir #'tf-tt-note)))

(defun tf-tt-begin ()
  "準備並啟動測試。"
  (tf-tt-create)
  (traceforge-test-tab-start tf-tt-owner))

(defvar tf-tt-attach)

(defun tf-tt-watch (left right options)
  "保留結果樹 收到的 LEFT、RIGHT 與 OPTIONS 供查驗。"
  (setq tf-tt-left left tf-tt-right right tf-tt-events (plist-get options :events)
        tf-tt-hook (plist-get options :notify))
  (funcall tf-tt-attach left right options)
  (tf-tt-fail 'attach))

(defun tf-tt-paint (refresh left)
  "記錄 REFRESH 對 LEFT 的更新。"
  (should (eq left tf-tt-left))
  (push 'paint tf-tt-log)
  (tf-tt-fail 'paint)
  (when (eq tf-tt-fault 'slow) (sleep-for 0.05))
  (funcall refresh left))

(defun tf-tt-schedule (time repeat fn &rest args)
  "保存以 TIME、REPEAT 排定的 FN 與 ARGS，讓案例控制觸發時間。"
  (should-not repeat)
  (let ((timer (list time (lambda () (apply fn args)))))
    (push timer tf-tt-timers)
    timer))

(defun tf-tt-buffers ()
  "回傳已建立的三個緩衝區。"
  (list tf-tt-owner tf-tt-left tf-tt-right))

(defmacro tf-tt (&rest body)
  "以實際結果樹和事件解析，配合可控制的程序與計時器執行 BODY。"
  (declare (indent 0))
  (let ((refresh (make-symbol "refresh")))
    `(let ((tf-tt-attach (symbol-function 'traceforge-tests-attach))
           (,refresh (symbol-function 'traceforge-tests-refresh))
           tf-tt-owner tf-tt-left tf-tt-right tf-tt-log tf-tt-hook tf-tt-during tf-tt-receive
           tf-tt-done tf-tt-events tf-tt-input tf-tt-timers tf-tt-canceled tf-tt-fault tf-tt-seen)
       (cl-letf (((symbol-function 'traceforge-run-console-prepare) #'tf-tt-prepared)
                 ((symbol-function 'traceforge-run-console-start) #'tf-tt-start)
                 ((symbol-function 'traceforge-run-console-stop) (lambda () (push 'stop tf-tt-log)))
                 ((symbol-function 'traceforge-tests-attach) #'tf-tt-watch)
                 ((symbol-function 'traceforge-tests-refresh) (lambda (left) (tf-tt-paint ,refresh left)))
                 ((symbol-function 'run-at-time) #'tf-tt-schedule)
                 ((symbol-function 'cancel-timer) (lambda (timer) (push timer tf-tt-canceled))))
         (unwind-protect (progn ,@body)
           (dolist (b (tf-tt-buffers)) (when (buffer-live-p b) (kill-buffer b))))))))

(defun tf-tt-send (text)
  "模擬主控台交付 TEXT。"
  (with-current-buffer tf-tt-owner (funcall tf-tt-receive text)))

(defun tf-tt-status ()
  "取得目前的整體事件狀態。"
  (plist-get (traceforge-test-go-events-summary tf-tt-events) :status))

(defun tf-tt-gone ()
  "確認分頁已完全釋放，通知均來自原本的程序緩衝區。"
  (should-not (seq-some #'buffer-live-p (tf-tt-buffers)))
  (should-not (traceforge-test-tab-panes tf-tt-owner))
  (dolist (buffer tf-tt-seen) (should (eq buffer tf-tt-owner))))

(ert-deftest tf-tt-prepare ()
  (tf-tt
    (tf-tt-create)
    (should (seq-every-p #'buffer-live-p (tf-tt-buffers)))
    (should (= 3 (length (delete-dups (tf-tt-buffers)))))
    (should (equal (cons tf-tt-left tf-tt-right) (traceforge-test-tab-panes tf-tt-owner)))
    (should-not (plist-member tf-tt-input :consume))
    (should-not tf-tt-log)
    (traceforge-test-tab-stop tf-tt-owner)
    (should-not tf-tt-log)
    (kill-buffer tf-tt-owner)
    (should (equal tf-tt-log '(released clean)))
    (tf-tt-gone)))

(ert-deftest tf-tt-invalid ()
  (dolist (key '(:consume :before))
    (tf-tt
      (should-error (tf-tt-create key nil) :type 'user-error)
      (should (equal tf-tt-log '(clean)))
      (should-not tf-tt-receive))))

(ert-deftest tf-tt-prepare-error ()
  (dolist (fault '(prepare attach))
    (tf-tt
      (let ((before (buffer-list)))
        (setq tf-tt-fault fault)
        (should (equal (error-message-string (should-error (tf-tt-create))) tf-tt-reason))
        (should (equal tf-tt-log '(clean)))
        (should-not (seq-difference (buffer-list) before))))))

(ert-deftest tf-tt-start-error ()
  (tf-tt
    (tf-tt-create)
    (setq tf-tt-fault 'start)
    (should (equal (error-message-string (should-error (traceforge-test-tab-start tf-tt-owner)))
                   tf-tt-reason))
    (should (equal tf-tt-log '(released clean start)))
    (tf-tt-gone)))

(ert-deftest tf-tt-once ()
  (tf-tt
    (tf-tt-begin)
    (should-error (traceforge-test-tab-start tf-tt-owner) :type 'user-error)
    (traceforge-test-tab-stop tf-tt-owner)
    (should-error (traceforge-test-tab-start tf-tt-owner) :type 'user-error)
    (kill-buffer tf-tt-owner)
    (should-error (traceforge-test-tab-start tf-tt-owner) :type 'user-error)
    (traceforge-test-tab-stop tf-tt-owner)
    (should (equal tf-tt-log '(released clean paint stop start)))))

(ert-deftest tf-tt-actions ()
  (tf-tt
    (tf-tt-begin)
    (let ((actions '(rerun stop close hide focus (source "TestOne/甲"))))
      (with-current-buffer tf-tt-left
        (dolist (event actions) (funcall tf-tt-hook event)))
      (should (equal tf-tt-log (append (reverse actions) '(start))))
      (should (equal tf-tt-seen (make-list (length actions) tf-tt-owner)))
      (setq tf-tt-fault 'hide)
      (should (equal (error-message-string (should-error (funcall tf-tt-hook 'hide))) tf-tt-reason)))))

(ert-deftest tf-tt-end ()
  (tf-tt
    (tf-tt-begin)
    (tf-tt-send tf-tt-run-line)
    (tf-tt-send tf-tt-pass)
    (funcall tf-tt-done 0 nil)
    (should (eq (tf-tt-status) 'passed))
    (should (equal tf-tt-canceled tf-tt-timers))
    (should (equal tf-tt-log tf-tt-end-log))
    (should (seq-every-p #'buffer-live-p (tf-tt-buffers)))
    (funcall tf-tt-done 1 nil)
    (traceforge-test-tab-stop tf-tt-owner)
    (tf-tt-send tf-tt-out)
    (should (equal tf-tt-log tf-tt-end-log))
    (should (= 1 (length tf-tt-timers)))
    (should (eq (tf-tt-status) 'passed))))

(ert-deftest tf-tt-failed ()
  (tf-tt
    (tf-tt-begin)
    (funcall tf-tt-done 1 nil)
    (should (eq (tf-tt-status) 'tool-error))
    (should (equal tf-tt-log tf-tt-end-log))))

(ert-deftest tf-tt-consume-error ()
  (tf-tt
    (tf-tt-begin)
    (cl-letf (((symbol-function 'traceforge-test-go-events-feed)
               (lambda (&rest _) (error "%s" tf-tt-reason))))
      (should (equal (error-message-string (should-error (tf-tt-send tf-tt-run-line))) tf-tt-reason)))
    (funcall tf-tt-done nil tf-tt-reason)
    (should (eq (tf-tt-status) 'incomplete))
    (should (equal tf-tt-reason (plist-get (car (traceforge-test-go-events-output tf-tt-events)) :text)))
    (should (equal tf-tt-log tf-tt-end-log))))

(ert-deftest tf-tt-stop ()
  (tf-tt
    (tf-tt-begin)
    (tf-tt-send tf-tt-run-line)
    (traceforge-test-tab-stop tf-tt-owner)
    (traceforge-test-tab-stop tf-tt-owner)
    (funcall tf-tt-done 0 nil)
    (should (eq (tf-tt-status) 'stopped))
    (should (equal tf-tt-log '(clean paint stop start)))
    (should (equal tf-tt-canceled tf-tt-timers))
    (should (seq-every-p #'buffer-live-p (tf-tt-buffers)))))

(ert-deftest tf-tt-close ()
  (dotimes (i 3)
    (tf-tt
      (tf-tt-begin)
      (tf-tt-send tf-tt-run-line)
      (kill-buffer (nth i (tf-tt-buffers)))
      (tf-tt-gone)
      (should (equal tf-tt-log tf-tt-close-log))
      (should (eq (tf-tt-status) 'running))
      (should (equal tf-tt-canceled tf-tt-timers)))))

(ert-deftest tf-tt-mode ()
  (dotimes (i 3)
    (tf-tt
      (tf-tt-begin)
      (let ((target (nth i (tf-tt-buffers))))
        (with-current-buffer target (fundamental-mode))
        (should (equal (seq-filter #'buffer-live-p (tf-tt-buffers)) (list target)))
        (should-not (traceforge-test-tab-panes tf-tt-owner))
        (should (equal tf-tt-log tf-tt-close-log))))))

(ert-deftest tf-tt-reentrant ()
  (dolist (event '(ended released))
    (tf-tt
      (tf-tt-begin)
      (setq tf-tt-during event)
      (if (eq event 'ended)
          (progn
            (funcall tf-tt-done 0 nil)
            (should (equal tf-tt-log (cons 'released tf-tt-end-log))))
        (kill-buffer tf-tt-left)
        (should (equal tf-tt-log tf-tt-close-log)))
      (tf-tt-gone))))

(ert-deftest tf-tt-late ()
  (tf-tt
    (tf-tt-begin)
    (tf-tt-send tf-tt-run-line)
    (kill-buffer tf-tt-owner)
    (funcall tf-tt-hook 'rerun)
    (funcall tf-tt-receive tf-tt-pass)
    (funcall tf-tt-done 0 nil)
    (funcall (cadar tf-tt-timers))
    (should (equal tf-tt-log tf-tt-close-log))
    (should (eq (tf-tt-status) 'running))
    (should (= 1 (length tf-tt-timers)))))

(ert-deftest tf-tt-throttle ()
  (tf-tt
    (tf-tt-begin)
    (tf-tt-send (substring tf-tt-run-line 0 5))
    (should-not tf-tt-timers)
    (tf-tt-send (substring tf-tt-run-line 5))
    (dotimes (_ 100) (tf-tt-send tf-tt-out))
    (should (= 1 (length tf-tt-timers)))
    (should (<= 0.075 (caar tf-tt-timers)))
    (should (equal tf-tt-log '(start)))
    (setq tf-tt-fault 'slow)
    (funcall (cadar tf-tt-timers))
    (tf-tt-send tf-tt-out)
    (should (equal tf-tt-log '(paint start)))
    (should (= 2 (length tf-tt-timers)))
    (should (>= (caar tf-tt-timers) 0.17))
    (funcall tf-tt-done 0 nil)
    (should (equal tf-tt-canceled (list (car tf-tt-timers))))
    (should (equal tf-tt-log '(ended clean paint paint start)))))

(ert-deftest tf-tt-paint-error ()
  (tf-tt
    (tf-tt-begin)
    (tf-tt-send tf-tt-run-line)
    (setq tf-tt-fault 'paint)
    (funcall (cadar tf-tt-timers))
    (tf-tt-send tf-tt-out)
    (tf-tt-send tf-tt-pass)
    (should (= 1 (length tf-tt-timers)))
    (funcall tf-tt-done 0 nil)
    (should (eq (tf-tt-status) 'passed))
    (should (equal tf-tt-log '(ended clean paint paint start)))))

(ert-deftest tf-tt-notify-error ()
  (dolist (fault '(ended released clean))
    (tf-tt
      (tf-tt-begin)
      (setq tf-tt-fault fault)
      (funcall tf-tt-done 0 nil)
      (kill-buffer tf-tt-owner)
      (tf-tt-gone)
      (should (equal tf-tt-log (cons 'released tf-tt-end-log))))))

(defun tf-tt-run ()
  "在 Windows 原生視窗執行測試分頁案例。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t create-lockfiles nil vc-handled-backends nil)
  (let ((stats (ert-run-tests-batch "^tf-tt-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-tt-run 95)
