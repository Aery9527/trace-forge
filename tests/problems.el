;;; code-mereology-leaf: lisp/sd-leaf-problems.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-problems)
(require 'traceforge-editing)
(require 'traceforge-navigation)
(require 'traceforge-find-window)

(defconst tf-pr-id "ActivateProblemsViewToolWindow" "問題工具窗動作。")
(defconst tf-pr-key "M-6" "問題工具窗快捷鍵。")
(defconst tf-pr-rows '((22 24 :note "提示") (4 6 :warning "警告") (22 24 :error "錯誤"))
  "第八行同位置的兩筆問題以及第二行的警告。")
(defconst tf-pr-empty "No problems in main.go" "空結果文案。")
(defconst tf-pr-lost "服務已離線" "連線消失後的說明。")
(defvar-local tf-pr-report-fn nil "目前文件的診斷回報函式。")
(defvar-local tf-pr-reason nil "目前文件沒有可用檢查的原因。")

(defun tf-pr-backend (report &rest _)
  "保留 Flymake 提供的 REPORT。"
  (setq tf-pr-report-fn report))

(defun tf-pr-state ()
  "模擬程式開發模組提供的檢查狀態。"
  (cond (tf-pr-reason)
        ((not (bound-and-true-p flymake-mode)) "未啟用錯誤檢查")
        ((flymake-reporting-backends) 'reported)
        (t 'waiting)))

(defun tf-pr-report (rows)
  "透過真實的 Flymake 通知交付 ROWS。"
  (funcall tf-pr-report-fn
           (mapcar (lambda (row) (apply #'flymake-make-diagnostic (current-buffer) row)) rows)
           :region (cons (point-min) (point-max))))

(defun tf-pr-toggle ()
  "從動作進入問題工具窗。"
  (interactive)
  (traceforge-problems-toggle tf-pr-id #'tf-pr-state))

(defun tf-pr-enable ()
  "只啟用測試後端，內容與檢查皆無外部依賴。"
  (setq-local flymake-diagnostic-functions '(tf-pr-backend)
              flymake-no-changes-timeout nil flymake-start-on-flymake-mode nil)
  (flymake-mode 1)
  (flymake-start)
  (should (functionp tf-pr-report-fn)))

(defun tf-pr-clean (root)
  "不保留工具窗和 ROOT 內的暫存文件。"
  (traceforge-problems-stop)
  (traceforge-workbench-unregister-bottom tf-pr-id)
  (when (assoc tf-pr-id (traceforge-actions-catalog)) (traceforge-actions-unregister tf-pr-id))
  (when (assoc "Back" (traceforge-actions-catalog)) (traceforge-actions-unregister "Back"))
  (traceforge-find-window-mode -1)
  (traceforge-navigation-mode -1)
  (traceforge-editing-mode -1)
  (traceforge-workbench-stop)
  (dolist (buffer (buffer-list))
    (when-let* ((file (buffer-file-name buffer)) ((string-prefix-p root file t)))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer)))
  (delete-directory root t))

(defmacro tf-pr (&rest body)
  "啟用隔離的主視窗和工具動作，再執行 BODY。"
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-pr-" t)))
          (user-emacs-directory root) (create-lockfiles nil) (make-backup-files nil)
          (source (expand-file-name "main.go" root)) (peer (expand-file-name "另一檔.txt" root))
          (snapshot (traceforge-actions-snapshot)) (auto-mode-alist nil)
          (interprogram-cut-function nil) (interprogram-paste-function nil)
          (kill-ring nil) (kill-ring-yank-pointer nil))
     (unwind-protect
         (progn
           (dolist (file (list source peer))
             (with-temp-file file (insert "aa\nbb\ncc\ndd\nee\nff\ngg\nhh\n")))
           (traceforge-workbench-start root (find-file-noselect source))
           (traceforge-navigation-mode 1)
           (traceforge-find-window-mode 1)
           (traceforge-editing-mode 1)
           (traceforge-actions-register "Back" #'traceforge-navigation-back '(:keys ("C-M-<left>")))
           (traceforge-actions-register tf-pr-id #'tf-pr-toggle (list :keys (list tf-pr-key)))
           (traceforge-workbench-register-bottom tf-pr-id "Problems" "!")
           (tf-pr-enable)
           (goto-char 1)
           (redisplay t)
           (let ((editor (selected-window)) (file (current-buffer)))
             ,@body))
       (tf-pr-clean root)
       (traceforge-actions-restore snapshot))))

(defun tf-pr-open ()
  "以預設按鍵展開並取得清單緩衝區。"
  (should (eq (key-binding (kbd tf-pr-key)) #'tf-pr-toggle))
  (execute-kbd-macro (kbd tf-pr-key))
  (redisplay t)
  (should-not (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (eq major-mode 'flymake-diagnostics-buffer-mode))
  (current-buffer))

(defun tf-pr-sync ()
  "讓視窗變更與合併更新完成。"
  (redisplay t)
  (sleep-for 0.12)
  (redisplay t))

(defun tf-pr-text (panel)
  "讀取 PANEL 清單顯示的內容。"
  (with-current-buffer panel (buffer-substring-no-properties (point-min) (point-max))))

(defun tf-pr-selected (panel)
  "讀取 PANEL 目前選取列。"
  (with-current-buffer panel
    (buffer-substring-no-properties (line-beginning-position) (line-end-position))))

(defun tf-pr-title (panel)
  "取得 PANEL 在所屬視窗的標題。"
  (with-current-buffer panel (format-mode-line tab-line-format nil (get-buffer-window panel))))

(ert-deftest tf-pr-order ()
  "依位置與嚴重度排序，首列已選取。移動不改變編輯位置。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (let* ((panel (tf-pr-open)) (title (tf-pr-title panel)) (lines (split-string (tf-pr-text panel) "\n" t)))
      (should (string-match-p "Problems.*File.*3" title))
      (should (= (length lines) 3))
      (should (string-match-p "警告.*2:1" (car lines)))
      (should (string-match-p "錯誤.*8:1" (cadr lines)))
      (should (string-match-p "提示.*8:1" (nth 2 lines)))
      (should (equal (tf-pr-selected panel) (car lines)))
      (pcase-dolist (`(,key ,index) '(([down] 1) ([up] 0) ([next] 2) ([prior] 0)))
        (execute-kbd-macro key)
        (should (equal (tf-pr-selected panel) (nth index lines)))
        (should (= (window-point editor) 1))))))

(ert-deftest tf-pr-narrowed ()
  "縮限起點在第二行中間。排除起點已隱藏的警告，保留原文件行欄。"
  (tf-pr
    (tf-pr-report (cons '(5 6 :error "第二欄") tf-pr-rows))
    (narrow-to-region 5 (point-max))
    (let ((text (tf-pr-text (tf-pr-open))))
      (should (string-match-p "第二欄.*2:2" text))
      (should (string-match-p "錯誤.*8:1" text))
      (should-not (string-search "警告" text))
      (execute-kbd-macro [f4])
      (should (eq (selected-window) editor))
      (should (= (point) 5))
      (should (= (point-min) 5)))))

(ert-deftest tf-pr-edit-source ()
  "清單使用改綁後的來源動作，空白頁不移交焦點。"
  (tf-pr
    (let ((id "EditSource") (key "<f8>"))
      (tf-pr-report nil)
      (tf-pr-open)
      (should (functionp traceforge-actions-edit-source-function))
      (traceforge-actions-execute id)
      (should (equal "目前沒有可開啟的來源" (current-message)))
      (should-not (eq editor (selected-window)))
      (traceforge-workbench-focus)
      (tf-pr-report tf-pr-rows)
      (tf-pr-open)
      (traceforge-actions-copy "問題來源")
      (traceforge-actions-bind id (list key))
      (should-not (local-key-binding [f4]))
      (should (eq (key-binding [f4]) #'ignore))
      (execute-kbd-macro (kbd key))
      (should (eq editor (selected-window)))
      (should (= (point) 4))
      (tf-pr-open)
      (traceforge-actions-bind id nil)
      (should-not (traceforge-actions-find key))
      (should-not (local-key-binding [f4]))
      (execute-kbd-macro [return])
      (should (eq editor (selected-window))))))

(ert-deftest tf-pr-navigation ()
  "診斷前插入一行後，Enter 和 F4 前往最新位置，返回一次即回原位。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (tf-pr-open)
    (with-current-buffer file (save-excursion (goto-char 1) (insert "前\n")))
    (dolist (key '([return] [f4]))
      (execute-kbd-macro key)
      (should (eq (selected-window) editor))
      (should (= (point) 6))
      (execute-kbd-macro (kbd "C-M-<left>"))
      (should (= (point) 1))
      (tf-pr-open))))

(ert-deftest tf-pr-mouse ()
  "單擊只選取，雙擊定位並保留返回位置。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (let* ((panel (tf-pr-open)) (pos (posn-at-point (save-excursion (forward-line 1) (point)))))
      (should pos)
      (execute-kbd-macro (vector (list 'mouse-1 pos)))
      (should (string-match-p "錯誤" (tf-pr-selected panel)))
      (should (= (window-point editor) 1))
      (execute-kbd-macro (vector (list 'double-mouse-1 pos 2)))
      (should (eq (selected-window) editor))
      (should (= (point) 22))
      (execute-kbd-macro (kbd "C-M-<left>"))
      (should (= (point) 1)))))

(ert-deftest tf-pr-copy ()
  "顯示訊息只佔一行，複製保留整段原文，重新綁定後立即採新按鍵。"
  (tf-pr
    (let ((raw (concat "中文 10%\n" (make-string 3000 ?字) "\n結尾")))
      (tf-pr-report (list (list 4 6 :warning raw)))
      (tf-pr-open)
      (should (= (count-lines (point-min) (point-max)) 1))
      (should (string-search "中文 10%" (buffer-string)))
      (dolist (key '("C-c" "C-<insert>"))
        (setq kill-ring nil)
        (execute-kbd-macro (kbd key))
        (should (equal (car kill-ring) raw)))
      (traceforge-actions-copy "問題清單複製")
      (traceforge-actions-bind "$Copy" '("C-6"))
      (redisplay t)
      (setq kill-ring nil)
      (execute-kbd-macro (kbd "C-6"))
      (should (equal (car kill-ring) raw))
      (traceforge-actions-bind "$Copy" nil)
      (redisplay t)
      (should-not (eq (key-binding (kbd "C-6")) #'traceforge-problems-copy)))))

(ert-deftest tf-pr-toggle-focus ()
  "重複開啟、收合、回編輯區和切換 Find 共用工作台下方區域。"
  (tf-pr
    (let ((panel (tf-pr-open)))
      (execute-kbd-macro [escape])
      (should (eq (selected-window) editor))
      (should (get-buffer-window panel))
      (dolist (key (list (kbd tf-pr-key) [S-escape]))
        (should (eq panel (tf-pr-open)))
        (execute-kbd-macro key)
        (should-not (get-buffer-window panel))
        (should (eq (selected-window) editor)))
      (tf-pr-open)
      (execute-kbd-macro (kbd "M-3"))
      (should-not (get-buffer-window panel))
      (let ((find (current-buffer)))
        (should-not (eq find file))
        (should (eq panel (tf-pr-open)))
        (should-not (get-buffer-window find))))))

(defconst tf-pr-shift-rows '((1 3 :warning "B") (4 6 :warning "B") (7 9 :note "C") (10 12 :error "D"))
  "四個依序排列的問題。")

(ert-deftest tf-pr-shift-remove ()
  "移除前一行後重報，選取仍在 B。"
  (tf-pr
    (tf-pr-report tf-pr-shift-rows)
    (let ((panel (tf-pr-open)))
      (execute-kbd-macro [down])
      (execute-kbd-macro [escape])
      (delete-region 1 4)
      (tf-pr-report '((1 3 :warning "B") (4 6 :note "C") (7 9 :error "D")))
      (tf-pr-sync)
      (should (string-match-p "B.*1:1" (tf-pr-selected panel))))))

(ert-deftest tf-pr-shift-insert ()
  "在 B 起點換行又加入新問題，重新聚焦後重報仍選在 B。"
  (tf-pr
    (tf-pr-report tf-pr-shift-rows)
    (let ((panel (tf-pr-open)))
      (execute-kbd-macro [down])
      (execute-kbd-macro [escape])
      (goto-char 4)
      (insert "\n")
      (tf-pr-open)
      (with-current-buffer file
        (tf-pr-report '((1 3 :warning "B") (4 5 :note "新增") (5 7 :warning "B") (8 10 :note "C"))))
      (tf-pr-sync)
      (should (string-match-p "B.*3:1" (tf-pr-selected panel))))))

(ert-deftest tf-pr-shift-other ()
  "透過一般命令改選 C，刪除前文後重報仍選在 C。停止後不再追蹤。"
  (tf-pr
    (tf-pr-report tf-pr-shift-rows)
    (let ((panel (tf-pr-open)))
      (local-set-key [f19] (lambda () (interactive) (forward-line 2)))
      (execute-kbd-macro [f19])
      (should (string-match-p "C.*3:1" (tf-pr-selected panel)))
      (with-current-buffer file
        (delete-region 1 4)
        (tf-pr-report '((1 3 :warning "B") (4 6 :note "C") (7 9 :error "D"))))
      (tf-pr-sync)
      (should (string-match-p "C.*2:1" (tf-pr-selected panel)))
      (let ((marker traceforge-problems--marker))
        (should (eq (marker-buffer marker) file))
        (traceforge-problems-stop)
        (should-not (marker-buffer marker))))))

(ert-deftest tf-pr-shift-service ()
  "沒有啟用 Flymake 也能收到啟動失敗的狀態。停止時解除訂閱。"
  (tf-pr
    (flymake-mode -1)
    (setq tf-pr-reason "Go 語言服務準備中")
    (let ((panel (tf-pr-open)))
      (should (string-search "準備中" (tf-pr-text panel)))
      (with-current-buffer file (setq tf-pr-reason "找不到 gopls.exe"))
      (run-hooks 'traceforge-lsp-state-hook)
      (tf-pr-sync)
      (should (string-search "找不到 gopls.exe" (tf-pr-text panel)))
      (should (eq (selected-window) (get-buffer-window panel)))
      (should (eq (window-buffer editor) file))
      (traceforge-problems-stop)
      (should-not traceforge-problems--timer)
      (should-not (memq #'traceforge-problems--schedule (default-value 'traceforge-lsp-state-hook))))))

(ert-deftest tf-pr-updates ()
  "連續回報只更新一次，保留位置、等級和訊息相同的選取，移除後選鄰近列。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (let ((panel (tf-pr-open)) (previous (selected-window)) (refreshes 0))
      (execute-kbd-macro [down])
      (add-hook 'before-change-functions
                (lambda (start end) (when (and (= start (point-min)) (> end start)) (cl-incf refreshes)))
                nil t)
      (with-current-buffer file
        (tf-pr-report nil)
        (tf-pr-report (cons '(1 3 :note "最早") tf-pr-rows)))
      (tf-pr-sync)
      (should (= refreshes 1))
      (should (eq (selected-window) previous))
      (should (string-match-p "錯誤" (tf-pr-selected panel)))
      (with-current-buffer file (tf-pr-report (list '(1 3 :note "最早") (car tf-pr-rows))))
      (tf-pr-sync)
      (should (string-match-p "提示" (tf-pr-selected panel)))
      (execute-kbd-macro [escape])
      (tf-pr-report nil)
      (tf-pr-sync)
      (should (eq (selected-window) editor))
      (should (string-search tf-pr-empty (tf-pr-text panel)))
      (should-not (string-search "1" (tf-pr-title panel))))))

(ert-deftest tf-pr-hidden ()
  "隱藏期間不重建，重開時即顯示最新內容。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (let ((panel (tf-pr-open)))
      (execute-kbd-macro [S-escape])
      (tf-pr-sync)
      (let ((tick (buffer-chars-modified-tick panel)))
        (tf-pr-report '((1 3 :error "未顯示")))
        (tf-pr-report nil)
        (tf-pr-sync)
        (should (= tick (buffer-chars-modified-tick panel))))
      (tf-pr-open)
      (should (string-search tf-pr-empty (tf-pr-text panel))))))

(ert-deftest tf-pr-switch ()
  "換檔、關檔及最後一頁關閉後不再顯示原分頁，切換不移走焦點。"
  (tf-pr
    (tf-pr-report tf-pr-rows)
    (let ((panel (tf-pr-open)))
      (execute-kbd-macro [down])
      (traceforge-workbench-open peer)
      (setq-local tf-pr-reason "不支援此文件")
      (tf-pr-sync)
      (should (eq editor (selected-window)))
      (should (string-search tf-pr-reason (tf-pr-text panel)))
      (should-not (string-search "警告" (tf-pr-text panel)))
      (traceforge-workbench-close)
      (tf-pr-sync)
      (should (eq file (current-buffer)))
      (should (string-search "警告" (tf-pr-selected panel)))
      (traceforge-workbench-close)
      (tf-pr-sync)
      (should (string-search "Open file in editor to see problems" (tf-pr-text panel))))))

(ert-deftest tf-pr-states ()
  "開啟時等候首次診斷，撤銷信任、斷線和停用均不需要另送回報。"
  (tf-pr
    (let ((panel (tf-pr-open)))
      (should (string-search "Analyzing main.go" (tf-pr-text panel)))
      (with-current-buffer file (tf-pr-report tf-pr-rows))
      (tf-pr-sync)
      (should (string-search "警告" (tf-pr-text panel)))
      (with-current-buffer file
        (setq tf-pr-reason "後端暫停")
        (run-hooks 'eglot-managed-mode-hook))
      (tf-pr-sync)
      (should (string-search "警告" (tf-pr-text panel)))
      (with-current-buffer file (flymake-mode -1))
      (tf-pr-sync)
      (should (string-search "後端暫停" (tf-pr-text panel)))
      (with-current-buffer file
        (setq tf-pr-reason tf-pr-lost)
        (run-hooks 'eglot-managed-mode-hook))
      (tf-pr-sync)
      (should (string-search tf-pr-lost (tf-pr-text panel)))
      (with-current-buffer file (setq tf-pr-reason "未信任"))
      (run-hooks 'traceforge-trust-ui-session-hook)
      (tf-pr-sync)
      (should (string-search "未信任" (tf-pr-text panel))))))

(ert-deftest tf-pr-stale ()
  "舊診斷消失時不可使用其文字或位置。"
  (dolist (key (list [return] (kbd "C-c")))
    (tf-pr
      (tf-pr-report tf-pr-rows)
      (let* ((panel (tf-pr-open)) (command (key-binding key)))
        (with-current-buffer file (tf-pr-report nil))
        (should-error (call-interactively command) :type 'user-error)
        (should-not kill-ring)
        (should (= (window-point editor) 1))
        (tf-pr-sync)
        (should (string-search tf-pr-empty (tf-pr-text panel)))))))

(ert-deftest tf-pr-stop ()
  "停止移除內容、計時器和通知。可重複停止，再次開啟只保留新內容。"
  (tf-pr
    (let ((panel (tf-pr-open)))
      (with-current-buffer file (tf-pr-report tf-pr-rows))
      (should (timerp traceforge-problems--timer))
      (dotimes (_ 2) (traceforge-problems-stop))
      (should-not (buffer-live-p panel))
      (should-not traceforge-problems--timer)
      (dolist (hook '(flymake-mode-hook eglot-managed-mode-hook window-buffer-change-functions
                       traceforge-trust-ui-session-hook))
        (should-not (seq-find (lambda (fn) (string-prefix-p "traceforge-problems-" (format "%s" fn)))
                              (default-value hook))))
      (tf-pr-report nil)
      (should (string-search tf-pr-empty (tf-pr-text (tf-pr-open)))))))

(ert-deftest tf-pr-missing ()
  "沒有指定版本的 Flymake 來源介面時拒絕開啟。"
  (tf-pr
    (let ((old flymake--diagnostics-buffer-source))
      (unwind-protect
          (progn
            (makunbound 'flymake--diagnostics-buffer-source)
            (should-error (tf-pr-toggle) :type 'user-error)
            (should (eq editor (selected-window))))
        (setq flymake--diagnostics-buffer-source old)))))

(defun tf-pr-run ()
  "在 Windows 原生視窗執行問題工具窗測試。"
  (prefer-coding-system 'utf-8)
  (traceforge-actions-mode 1)
  (set-frame-size nil 160 40)
  (let ((stats (ert-run-tests-batch "^tf-pr-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-pr-run 95)
