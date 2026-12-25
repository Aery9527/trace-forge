;;; code-mereology-leaf: lisp/sd-leaf-edit-targets.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-edit-targets)

(defvar tf-et-root nil "本例的專案目錄。")
(defvar tf-et-scope nil "目前的操作。")
(defvar tf-et-source nil "原始分頁。")
(defvar tf-et-trust nil "模擬信任期間。")
(defvar tf-et-server nil "來源所屬服務。")
(defvar tf-et-checks nil "路徑檢查，最新的在前。")
(defvar tf-et-canceled nil "被取消的路徑檢查。")
(defvar tf-et-requests nil "送給語言服務的要求，最新的在前。")
(defvar tf-et-answers nil "收到的回覆，最新的在前。")
(defvar tf-et-initial nil "背景要求的初始狀態。")
(defconst tf-et-denied "此檔案不屬於來源服務" "模擬不同工作區的拒絕原因。")
(defconst tf-et-timeout "逾時" "每批逾時的提示。")
(defconst tf-et-limit 32 "同一次操作的文件上限。")
(defconst tf-et-draft "尚未儲存" "使用者保留的文字。")

(defun tf-et-path (n)
  "取得第 N 份文件，零代表來源。"
  (expand-file-name (format "檔案 %02d.txt" n) tf-et-root))

(defun tf-et-buffer (n)
  "取得第 N 份文件的分頁。"
  (get-file-buffer (tf-et-path n)))

(defun tf-et-files (start end)
  "依次建立並列出 START 到 END 的文件。"
  (let ((files (mapcar #'tf-et-path (number-sequence start end))))
    (dolist (file files files)
      (unless (file-exists-p file) (with-temp-file file (insert "甲乙丙"))))))

(defun tf-et-request (target)
  "只允許原始分頁對其他分頁 TARGET 提出要求。"
  (should (eq (current-buffer) tf-et-source))
  (should-not (eq target tf-et-source))
  (should (memq target (traceforge-workbench-tabs)))
  (car (push (cons target tf-et-initial) tf-et-requests)))

(defun tf-et-check (files receive)
  "保留 FILES 和接收者 RECEIVE，交由案例選擇回報時機。"
  (should (eq (current-buffer) tf-et-source))
  (car (push (cons files receive) tf-et-checks)))

(defun tf-et-answer (tabs reason)
  "記錄本批的 TABS 和 REASON。"
  (push (list tabs reason) tf-et-answers))

(defun tf-et-clean ()
  "清理本例的操作和暫存專案，包含刻意接手的分頁。"
  (when tf-et-scope (traceforge-edit-targets-release tf-et-scope))
  (traceforge-workbench-stop)
  (dolist (path (directory-files tf-et-root t "\\.txt\\'"))
    (when-let* ((tab (get-file-buffer path)))
      (with-current-buffer tab (set-buffer-modified-p nil))
      (kill-buffer tab)))
  (delete-directory tf-et-root t))

(defmacro tf-et-test (&rest body)
  "在真實工作台執行 BODY，由案例控制路徑檢查與語言服務的時序。"
  (declare (indent 0))
  `(let* ((tf-et-root (file-name-as-directory (make-temp-file "tf-背景 " t)))
          (tf-et-trust (list t)) (tf-et-server (list t))
          (tf-et-source (find-file-noselect (car (tf-et-files 0 0))))
          (tf-et-initial 'ready) tf-et-scope tf-et-checks tf-et-canceled
          tf-et-requests tf-et-answers)
     (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () tf-et-trust))
               ((symbol-function 'traceforge-lsp-server) (lambda () tf-et-server))
               ((symbol-function 'traceforge-lsp-request-background) #'tf-et-request)
               ((symbol-function 'traceforge-lsp-background-state) #'cdr)
               ((symbol-function 'traceforge-edit-paths-check) #'tf-et-check)
               ((symbol-function 'traceforge-edit-paths-cancel)
                (lambda (job) (push job tf-et-canceled))))
       (unwind-protect
           (progn
             (traceforge-workbench-start tf-et-root tf-et-source)
             ,@body)
         (tf-et-clean)))))

(defun tf-et-begin ()
  "記下本次操作。"
  (setq tf-et-scope (traceforge-edit-targets-begin)))

(defun tf-et-prepare (files)
  "提出本批 FILES 的要求。"
  (traceforge-edit-targets-prepare tf-et-scope files #'tf-et-answer))

(defun tf-et-drain ()
  "允許已排程的通知執行。"
  (sleep-for 0.05))

(defun tf-et-pass ()
  "放行最後一次路徑檢查。"
  (let ((check (car tf-et-checks)))
    (with-temp-buffer (funcall (cdr check) (car check) nil)))
  (tf-et-drain))

(defun tf-et-wait (n)
  "開啟第 1 至 N 份文件，保持服務檢查中。"
  (setq tf-et-initial 'checking)
  (tf-et-begin)
  (tf-et-prepare (tf-et-files 1 n))
  (tf-et-pass)
  (should-not tf-et-answers))

(defun tf-et-ready (n)
  "讓第 N 份目標就緒。"
  (setcdr (assq (tf-et-buffer n) tf-et-requests) 'ready))

(defun tf-et-notify ()
  "從別的緩衝區通知，再等候事件迴圈。"
  (with-temp-buffer (run-hooks 'traceforge-lsp-state-hook))
  (tf-et-drain))

(defun tf-et-failure (&optional detail)
  "確認最近收到失敗通知，若提供 DETAIL 則確認原因含指定文字。"
  (should-not (caar tf-et-answers))
  (let ((message (cadar tf-et-answers)))
    (should (stringp message))
    (should-not (string-empty-p message))
    (when detail (should (string-search detail message)))))

(defun tf-et-failed-once (&optional detail)
  "再通知後仍只有一次失敗，並比對 DETAIL。"
  (tf-et-notify)
  (should (length= tf-et-answers 1))
  (tf-et-failure detail)
  (should-error (traceforge-edit-targets-verify tf-et-scope) :type 'user-error))

(defun tf-et-success (files)
  "確認最新成功結果的分頁身分與 FILES 順序完全相同。"
  (let ((tabs (mapcar #'get-file-buffer files)))
    (should (seq-every-p #'buffer-live-p tabs))
    (should (equal (car tf-et-answers) (list tabs nil)))))

(ert-deftest tf-et-begin ()
  "已信任的來源可開始，釋放後不可再驗證或送出。"
  (tf-et-test
    (should (tf-et-begin))
    (should (traceforge-edit-targets-verify tf-et-scope))
    (traceforge-edit-targets-release tf-et-scope)
    (should-error (traceforge-edit-targets-verify tf-et-scope) :type 'user-error)
    (should-error (tf-et-prepare nil) :type 'user-error)))

(ert-deftest tf-et-exclusive ()
  "新操作不取代未釋放的操作，舊識別子也無法釋放新操作。"
  (tf-et-test
    (let ((first (tf-et-begin)))
      (should-error (traceforge-edit-targets-begin) :type 'user-error)
      (should (traceforge-edit-targets-verify first))
      (traceforge-edit-targets-release first)
      (tf-et-begin)
      (traceforge-edit-targets-release first)
      (should (traceforge-edit-targets-verify tf-et-scope)))))

(ert-deftest tf-et-untrusted ()
  "沒有信任期間時拒絕。"
  (tf-et-test
    (setq tf-et-trust nil)
    (should-error (tf-et-begin) :type 'user-error)))

(ert-deftest tf-et-unavailable ()
  "保留服務不可用的原因。"
  (tf-et-test
    (setq tf-et-server tf-et-denied)
    (let ((err (should-error (tf-et-begin) :type 'user-error)))
      (should (string-search tf-et-denied (error-message-string err))))))

(ert-deftest tf-et-outside ()
  "只有目前編輯分頁可發起操作。"
  (tf-et-test
    (with-temp-buffer (should-error (tf-et-begin) :type 'user-error))))

(defmacro tf-et-change (name description &rest body)
  "以 NAME 和 DESCRIPTION 驗證 BODY 使來源失效。"
  (declare (indent 2))
  `(ert-deftest ,name ()
     ,description
     (tf-et-test
       (tf-et-begin)
       ,@body
       (should-error (traceforge-edit-targets-verify tf-et-scope) :type 'user-error))))

(tf-et-change tf-et-point "來源游標改變時拒絕。" (goto-char (point-max)))
(tf-et-change tf-et-tick "文字先改再還原仍拒絕。" (insert "a") (delete-char -1))
(tf-et-change tf-et-mode "來源主模式改變時拒絕。" (fundamental-mode))
(tf-et-change tf-et-service "來源服務被取代時拒絕。" (setq tf-et-server (list t)))
(tf-et-change tf-et-session "信任識別子被取代時拒絕。" (setq tf-et-trust (list t)))
(tf-et-change tf-et-switched "改到另一分頁時拒絕。"
  (traceforge-workbench-open (car (tf-et-files 1 1))))

(ert-deftest tf-et-name ()
  "來源檔名改變時拒絕。"
  (tf-et-test
    (tf-et-begin)
    (let ((buffer-file-name (tf-et-path 1)))
      (should-error (traceforge-edit-targets-verify tf-et-scope) :type 'user-error))))

(ert-deftest tf-et-empty ()
  "空清單直接交付，不查路徑。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare nil)
    (should (equal tf-et-answers '((nil nil))))
    (should-not tf-et-checks)))

(ert-deftest tf-et-invalid-callback ()
  "沒有接收者時不開始等待。"
  (tf-et-test
    (tf-et-begin)
    (should-error (traceforge-edit-targets-prepare tf-et-scope nil nil) :type 'user-error)
    (tf-et-prepare nil)
    (should (equal tf-et-answers '((nil nil))))))

(ert-deftest tf-et-busy ()
  "同時提出第二批不會取代第一批。"
  (tf-et-test
    (tf-et-begin)
    (let ((files (tf-et-files 1 2)))
      (tf-et-prepare files)
      (should-error (tf-et-prepare nil) :type 'user-error)
      (tf-et-pass)
      (should (length= tf-et-answers 1))
      (tf-et-success files))))

(ert-deftest tf-et-paths ()
  "第三個檔名有問題時不得先開前兩個。"
  (tf-et-test
    (tf-et-begin)
    (let ((files (tf-et-files 1 3)))
      (tf-et-prepare files)
      (should (equal files (caar tf-et-checks)))
      (should (equal (traceforge-workbench-tabs) (list tf-et-source)))
      (funcall (cdar tf-et-checks) nil (concat (tf-et-path 3) " 不存在"))
      (tf-et-failed-once (tf-et-path 3))
      (should-not tf-et-canceled)
      (should-not tf-et-requests)
      (should (equal (traceforge-workbench-tabs) (list tf-et-source))))))

(ert-deftest tf-et-sync-error ()
  "路徑檢查同步拒絕且回傳 nil，只通知一次。"
  (tf-et-test
    (tf-et-begin)
    (cl-letf (((symbol-function 'traceforge-edit-paths-check)
               (lambda (_files cb) (funcall cb nil "忙碌") nil)))
      (tf-et-prepare (tf-et-files 1 1)))
    (tf-et-failed-once "忙碌")
    (should-not tf-et-canceled)
    (should (tf-et-begin))))

(ert-deftest tf-et-release-paths ()
  "取消只影響自己的檢查，遲到的成功回覆不得開檔。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 1))
    (traceforge-edit-targets-release tf-et-scope)
    (should (equal tf-et-canceled tf-et-checks))
    (tf-et-begin)
    (tf-et-pass)
    (should-not tf-et-requests)
    (should-not tf-et-answers)
    (should (traceforge-edit-targets-verify tf-et-scope))))

(ert-deftest tf-et-source-only ()
  "來源列入本批時先查路徑，直接交付原分頁。"
  (tf-et-test
    (tf-et-begin)
    (let ((files (list (tf-et-path 0))))
      (tf-et-prepare files)
      (should (equal (caar tf-et-checks) files))
      (tf-et-pass)
      (tf-et-success files)
      (should-not tf-et-requests))))

(ert-deftest tf-et-immediate ()
  "已開的修改分頁可立即就緒，不等待其他通知也不丟失草稿。"
  (tf-et-test
    (let ((files (tf-et-files 1 2)))
      (traceforge-workbench-open (car files))
      (insert tf-et-draft)
      (traceforge-workbench-open (tf-et-path 0))
      (tf-et-begin)
      (tf-et-prepare files)
      (tf-et-pass)
      (tf-et-success files)
      (traceforge-edit-targets-release tf-et-scope)
      (should-not (tf-et-buffer 2))
      (with-current-buffer (tf-et-buffer 1)
        (should (buffer-modified-p))
        (should (string-search tf-et-draft (buffer-string)))))))

(ert-deftest tf-et-refill ()
  "六份文件最多同時等候四份，依就緒通知補位，依原順序交付。"
  (tf-et-test
    (let ((history (traceforge-workbench-history)) (start (window-start)) (pos (point)))
      (tf-et-wait 6)
      (should (= (length tf-et-requests) 4))
      (should-not (tf-et-buffer 5))
      (tf-et-ready 3)
      (run-hooks 'traceforge-lsp-state-hook)
      (should-not (tf-et-buffer 5))
      (tf-et-drain)
      (should (tf-et-buffer 5))
      (should-not (tf-et-buffer 6))
      (tf-et-ready 1)
      (tf-et-notify)
      (should (tf-et-buffer 6))
      (should-not tf-et-answers)
      (mapc #'tf-et-ready '(6 5 4 2))
      (tf-et-notify)
      (tf-et-notify)
      (should (length= tf-et-answers 1))
      (tf-et-success (tf-et-files 1 6))
      (should (eq tf-et-source (window-buffer)))
      (should (= pos (point)))
      (should (= start (window-start)))
      (should (equal history (traceforge-workbench-history))))))

(ert-deftest tf-et-fifth ()
  "第五份開檔失敗時，清理前四份暫開分頁，保留既有分頁。"
  (tf-et-test
    (traceforge-workbench-open (car (tf-et-files 6 6)))
    (traceforge-workbench-open (tf-et-path 0))
    (let ((before (traceforge-workbench-tabs)))
      (tf-et-begin)
      (tf-et-prepare (append (tf-et-files 1 4) (list (tf-et-path 5))))
      (tf-et-pass)
      (tf-et-failed-once (file-name-nondirectory (tf-et-path 5)))
      (should (= 4 (length tf-et-requests)))
      (should (equal before (traceforge-workbench-tabs))))))

(ert-deftest tf-et-refusal ()
  "同一工作台內的另一個模組被拒，保留原因和檔名。"
  (tf-et-test
    (tf-et-wait 2)
    (setcdr (car tf-et-requests) tf-et-denied)
    (tf-et-failed-once tf-et-denied)
    (tf-et-failure (file-name-nondirectory (tf-et-path 2)))
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))))

(ert-deftest tf-et-request-error ()
  "服務要求本身報錯也須清理剛開的分頁。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 1))
    (cl-letf (((symbol-function 'traceforge-lsp-request-background)
               (lambda (_target) (user-error "%s" tf-et-denied))))
      (tf-et-pass))
    (tf-et-failed-once tf-et-denied)
    (tf-et-failure (file-name-nondirectory (tf-et-path 1)))
    (should-not (tf-et-buffer 1))))

(ert-deftest tf-et-restart ()
  "已交付的目標回到檢查中，重驗必須拒絕。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 2))
    (tf-et-pass)
    (tf-et-success (tf-et-files 1 2))
    (setcdr (car tf-et-requests) 'checking)
    (should-error (traceforge-edit-targets-verify tf-et-scope) :type 'user-error)))

(ert-deftest tf-et-stale-ready ()
  "同批等候期間，已就緒的第一份失效不得交付。"
  (tf-et-test
    (tf-et-wait 2)
    (tf-et-ready 1)
    (tf-et-notify)
    (setcdr (assq (tf-et-buffer 1) tf-et-requests) 'checking)
    (tf-et-ready 2)
    (tf-et-failed-once (file-name-nondirectory (tf-et-path 1)))))

(ert-deftest tf-et-lost-trust ()
  "等候時撤銷信任，不靠其他服務通知也要結束。"
  (tf-et-test
    (tf-et-wait 2)
    (setq tf-et-trust nil)
    (run-hooks 'traceforge-trust-ui-session-hook)
    (tf-et-drain)
    (should (length= tf-et-answers 1))
    (tf-et-failed-once)
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))))

(ert-deftest tf-et-stop ()
  "工作台停用時通知一次，清理暫開分頁。"
  (tf-et-test
    (tf-et-wait 2)
    (traceforge-workbench-stop)
    (tf-et-failed-once)
    (should-not (tf-et-buffer 1))
    (should-not (tf-et-buffer 2))))

(ert-deftest tf-et-close-source ()
  "等候期間關閉來源，下次核對時失敗。"
  (tf-et-test
    (tf-et-wait 2)
    (traceforge-workbench-close tf-et-source)
    (tf-et-failed-once)
    (should-not (tf-et-buffer 2))))

(ert-deftest tf-et-close-target ()
  "目標關閉後即使收到就緒通知也不得交付。"
  (tf-et-test
    (tf-et-wait 2)
    (traceforge-workbench-close (tf-et-buffer 1))
    (dolist (item tf-et-requests) (setcdr item 'ready))
    (tf-et-failed-once (file-name-nondirectory (tf-et-path 1)))
    (should-not (tf-et-buffer 2))))

(ert-deftest tf-et-cancel ()
  "等候服務時明確取消，不通知，不取消已完成的路徑檢查。"
  (tf-et-test
    (tf-et-wait 4)
    (traceforge-edit-targets-release tf-et-scope)
    (tf-et-notify)
    (should-not tf-et-answers)
    (should-not tf-et-canceled)
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))))

(ert-deftest tf-et-takeover ()
  "使用者選過的分頁，以及有草稿的分頁均保留。"
  (tf-et-test
    (tf-et-wait 3)
    (traceforge-workbench-open (tf-et-path 1))
    (traceforge-workbench-open (tf-et-path 0))
    (with-current-buffer (tf-et-buffer 2) (insert tf-et-draft))
    (traceforge-edit-targets-release tf-et-scope)
    (should (tf-et-buffer 1))
    (should (buffer-modified-p (tf-et-buffer 2)))
    (should-not (tf-et-buffer 3))
    (should-not tf-et-answers)))

(ert-deftest tf-et-clean-failure ()
  "單份清理報錯仍處理其他分頁。"
  (tf-et-test
    (tf-et-wait 3)
    (let ((release (symbol-function 'traceforge-workbench-release-background)))
      (cl-letf (((symbol-function 'traceforge-workbench-release-background)
                 (lambda (handle)
                   (if (eq (car handle) (tf-et-buffer 2)) (error "拒絕清理")
                     (funcall release handle)))))
        (traceforge-edit-targets-release tf-et-scope)))
    (should-not (tf-et-buffer 1))
    (should (tf-et-buffer 2))
    (should-not (tf-et-buffer 3))
    (should (tf-et-begin))))

(ert-deftest tf-et-reentrant ()
  "第一批回呼可立即排第二批，第一批的遲到回報無效。"
  (tf-et-test
    (tf-et-begin)
    (let ((one (tf-et-files 1 2)) (two (tf-et-files 2 3)))
      (traceforge-edit-targets-prepare
       tf-et-scope one (lambda (tabs reason)
                         (tf-et-answer tabs reason)
                         (tf-et-prepare two)))
      (tf-et-pass)
      (tf-et-success one)
      (should (length= tf-et-checks 2))
      (funcall (cdr (cadr tf-et-checks)) nil "第一批遲到")
      (tf-et-pass)
      (should (length= tf-et-answers 2))
      (tf-et-success two)
      (should (length= tf-et-requests 3)))))

(defun tf-et-half ()
  "第一批準備來源和 15 份其他文件。"
  (tf-et-begin)
  (let ((files (tf-et-files 0 15)))
    (tf-et-prepare files)
    (tf-et-pass)
    (tf-et-success files)))

(ert-deftest tf-et-max ()
  "兩批共用大小寫不同的路徑，合計 32 份含來源可用。"
  (tf-et-test
    (tf-et-half)
    (let ((files (cons (upcase (tf-et-path 15)) (tf-et-files 16 (1- tf-et-limit)))))
      (tf-et-prepare files)
      (tf-et-pass)
      (should (length= tf-et-answers 2))
      (tf-et-success (tf-et-files 15 (1- tf-et-limit)))
      (should (length= tf-et-requests (1- tf-et-limit)))
      (should (length= (traceforge-workbench-tabs) tf-et-limit)))))

(ert-deftest tf-et-over ()
  "兩批合計 33 份拒絕，回報總數與上限，並清理第一批。"
  (tf-et-test
    (tf-et-half)
    (tf-et-prepare (tf-et-files 15 tf-et-limit))
    (tf-et-drain)
    (should (length= tf-et-answers 2))
    (tf-et-failure "33")
    (tf-et-failure "32")
    (should (length= tf-et-requests 15))
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))))

(defmacro tf-et-after (seconds &rest body)
  "模擬經過 SECONDS 秒後執行 BODY。"
  (declare (indent 1))
  `(let ((clock (symbol-function 'float-time)))
     (cl-letf (((symbol-function 'float-time)
                (lambda (&optional time)
                  (if time (funcall clock time) (+ ,seconds (funcall clock))))))
       ,@body)))

(ert-deftest tf-et-deadlines ()
  "兩批間隔超過三十秒，第二批仍有完整期限。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 1))
    (tf-et-pass)
    (tf-et-success (tf-et-files 1 1))
    (tf-et-after 40 (tf-et-prepare (tf-et-files 2 2)))
    (tf-et-after 69 (tf-et-pass))
    (tf-et-success (tf-et-files 2 2))))

(ert-deftest tf-et-late-paths ()
  "路徑檢查在期限後回報，不得開檔。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 1))
    (tf-et-after 31 (tf-et-pass))
    (tf-et-failed-once tf-et-timeout)
    (should-not tf-et-requests)))

(ert-deftest tf-et-late-service ()
  "服務晚到，即使期限計時器尚未執行也拒絕。"
  (tf-et-test
    (tf-et-wait 1)
    (tf-et-ready 1)
    (tf-et-after 31 (tf-et-notify))
    (tf-et-failed-once tf-et-timeout)
    (should-not (tf-et-buffer 1))))

(ert-deftest tf-et-silent ()
  "沒有任何狀態回覆，三十秒計時器須交付失敗並取消本次檢查。"
  (tf-et-test
    (tf-et-begin)
    (let ((run (symbol-function 'run-at-time)) expiry)
      (cl-letf (((symbol-function 'run-at-time)
                 (lambda (time repeat fn &rest args)
                   (when (and (numberp time) (= time 30)) (setq expiry (cons fn args)))
                   (apply run time repeat fn args))))
        (tf-et-prepare (tf-et-files 1 1)))
      (should expiry)
      (tf-et-after 31 (apply (car expiry) (cdr expiry)))
      (tf-et-failed-once tf-et-timeout)
      (should (equal tf-et-checks tf-et-canceled)))))

(ert-deftest tf-et-during-open ()
  "第二份開檔掛鉤內取消，須清理第二份、不連線也不開第三份。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 3))
    (let* (opened
           (find-file-hook
            (cons (lambda ()
                    (push buffer-file-name opened)
                    (when (equal buffer-file-name (tf-et-path 2))
                      (traceforge-edit-targets-release tf-et-scope)))
                  find-file-hook)))
      (tf-et-pass)
      (should (equal (reverse opened) (tf-et-files 1 2))))
    (should (length= tf-et-requests 1))
    (should-not tf-et-answers)
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))
    (should-not (tf-et-buffer 2))
    (should (tf-et-begin))))

(ert-deftest tf-et-releasing ()
  "清理中的操作不可收新批次，重複釋放也不可提早接受新操作。"
  (tf-et-test
    (tf-et-wait 2)
    (let (reused new)
      (with-current-buffer (tf-et-buffer 2)
        (add-hook 'kill-buffer-hook
                  (lambda ()
                    (with-current-buffer tf-et-source
                      (condition-case nil (tf-et-prepare nil)
                        (user-error (setq reused 'refused)))
                      (traceforge-edit-targets-release tf-et-scope)
                      (setq new (condition-case nil (traceforge-edit-targets-begin)
                                  (user-error 'refused)))))
                  nil t))
      (traceforge-edit-targets-release tf-et-scope)
      (should (eq reused 'refused))
      (should (eq new 'refused))
      (should-not tf-et-answers)
      (should (equal (traceforge-workbench-tabs) (list tf-et-source)))
      (tf-et-begin)
      (should (traceforge-edit-targets-verify tf-et-scope)))))

(defun tf-et-interrupt-open (interrupt)
  "在工作台交還分頁前執行 INTERRUPT，記錄交付當下能否另開新操作。"
  (tf-et-begin)
  (let ((open (symbol-function 'traceforge-workbench-open-background)) fresh leftover)
    (traceforge-edit-targets-prepare
     tf-et-scope (tf-et-files 1 1)
     (lambda (tabs reason)
       (tf-et-answer tabs reason)
       (setq leftover (tf-et-buffer 1))
       (with-current-buffer tf-et-source
         (setq fresh (traceforge-edit-targets-begin))
         (traceforge-edit-targets-release fresh))))
    (cl-letf (((symbol-function 'traceforge-workbench-open-background)
               (lambda (file) (prog1 (funcall open file) (funcall interrupt)))))
      (tf-et-pass))
    (should fresh)
    (should-not leftover)
    (should-not tf-et-requests)))

(ert-deftest tf-et-change-in-open ()
  "開檔期間移動來源游標，不再向服務提出要求。"
  (tf-et-test
    (tf-et-interrupt-open (lambda () (with-current-buffer tf-et-source (goto-char (point-max)))))
    (tf-et-failed-once)))

(ert-deftest tf-et-expire-in-open ()
  "開檔期間超過期限，不再向服務提出要求。"
  (tf-et-test
    (let ((offset 0))
      (tf-et-after offset (tf-et-interrupt-open (lambda () (setq offset 31)))))
    (tf-et-failed-once tf-et-timeout)))

(ert-deftest tf-et-bad-files ()
  "非字串目標回報失敗且不啟動路徑檢查。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (list (tf-et-path 1) 2))
    (tf-et-failed-once)
    (should-not tf-et-checks)))

(ert-deftest tf-et-sync-notice ()
  "服務要求期間即使同步通知並處理事件，也不可重入開檔。"
  (tf-et-test
    (let (nested requesting counts)
      (cl-letf (((symbol-function 'traceforge-lsp-request-background)
                 (lambda (target)
                   (if requesting (setq nested t)
                     (setq requesting t)
                     (push (cons (length tf-et-requests) (length (traceforge-workbench-tabs))) counts)
                     (tf-et-notify)
                     (push (cons (length tf-et-requests) (length (traceforge-workbench-tabs))) counts)
                     (setq requesting nil))
                   (tf-et-request target))))
        (tf-et-wait 5))
      (should (equal (reverse counts) '((0 . 2) (0 . 2) (1 . 3) (1 . 3)
                                        (2 . 4) (2 . 4) (3 . 5) (3 . 5))))
      (should-not nested)
      (should (length= tf-et-requests 4))
      (should-not (tf-et-buffer 5)))))

(ert-deftest tf-et-cancel-request ()
  "服務要求中取消，不拋錯也不通知，清理後可再次開始。"
  (tf-et-test
    (tf-et-begin)
    (tf-et-prepare (tf-et-files 1 2))
    (let ((open (symbol-function 'traceforge-workbench-open-background)) files)
      (cl-letf (((symbol-function 'traceforge-workbench-open-background)
                 (lambda (file) (push file files) (funcall open file)))
                ((symbol-function 'traceforge-lsp-request-background)
                 (lambda (target)
                   (prog1 (tf-et-request target) (traceforge-edit-targets-release tf-et-scope)))))
        (tf-et-pass))
      (should (equal files (list (tf-et-path 1)))))
    (should-not tf-et-answers)
    (should (equal (traceforge-workbench-tabs) (list tf-et-source)))
    (tf-et-begin)
    (should (traceforge-edit-targets-verify tf-et-scope))))

(defmacro tf-et-quit (&rest body)
  "在 BODY 清理第二份分頁時模擬掛鉤中止，在測試外層辨認未處理的中止。"
  (declare (indent 0))
  `(let ((release (symbol-function 'traceforge-workbench-release-background))
         stopped)
     (cl-letf (((symbol-function 'traceforge-workbench-release-background)
                (lambda (handle)
                  (if (eq (car handle) (tf-et-buffer 2)) (signal 'quit nil)
                    (funcall release handle)))))
       (condition-case nil (progn ,@body) (quit (setq stopped t))))
     (should-not stopped)))

(ert-deftest tf-et-quit-release ()
  "第二份清理遭中止時仍須處理其他分頁。"
  (tf-et-test
    (tf-et-wait 3)
    (tf-et-quit (traceforge-edit-targets-release tf-et-scope))
    (should-not (tf-et-buffer 1))
    (should (tf-et-buffer 2))
    (should-not (tf-et-buffer 3))
    (should-not tf-et-answers)
    (should (tf-et-begin))))

(ert-deftest tf-et-quit-notify ()
  "撤銷信任時某一份清理中止，不可漏掉原本的失敗通知。"
  (tf-et-test
    (tf-et-wait 3)
    (setq tf-et-trust nil)
    (tf-et-quit (run-hooks 'traceforge-trust-ui-session-hook))
    (tf-et-failed-once)
    (should-not (tf-et-buffer 1))
    (should-not (tf-et-buffer 3))))

(defun tf-et-run ()
  "在原生視窗驗證背景目標準備。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil create-lockfiles nil)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-et-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-et-run 95)
