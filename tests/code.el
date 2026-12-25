;;; code-mereology-leaf: lisp/sd-leaf-code.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-code)
(defconst tf-code-tools-lazy (not (or (featurep 'traceforge-problems) (featurep 'flymake)))
  "載入動作入口不應載入問題清單或檢查後端。")
(defconst tf-code-passive (not (or (featurep 'eglot) (featurep 'traceforge-go-lsp)))
  "導覽入口不應載入語言服務。")
(require 'traceforge-find)
(require 'traceforge-search)
(require 'traceforge-settings)
(require 'eglot)

(defconst tf-code-id "GotoDeclaration" "跳至宣告的動作。")
(defconst tf-code-keys '("C-b" "C-<mouse-1>" "<mouse-2>") "預設鍵位。")
(defconst tf-code-label "Go to Declaration or Usages" "動作搜尋完整名稱。")
(defconst tf-code-text "main\na😀中文z\nlast\n" "第二行含多個 UTF-16 碼元的字元。")
(defconst tf-code-start 8 "第二行中文字的開頭。")
(defconst tf-code-end 10 "第二行中文字範圍尾端。")
(defconst tf-code-hint "Cannot find declaration to go to" "找不到宣告時的浮動提示。")
(defconst tf-code-profile "測試鍵位" "可改綁鍵位的方案。")
(defconst tf-code-back "C-M-<left>" "返回的預設快捷鍵。")
(defconst tf-code-forward "C-M-<right>" "前進的預設快捷鍵。")
(defconst tf-code-missing "語言服務準備中" "暫時不能查詢的原因。")
(defvar tf-code-requests nil "收到的要求，最新一筆在前。")
(defvar tf-code-cancelled nil "已取消的要求編號。")

(defun tf-code-send (_server method _params &rest options)
  "記錄目前位置、METHOD 與 OPTIONS。"
  (push (list (point) method options) tf-code-requests)
  (list (length tf-code-requests)))

(defun tf-code-reply (response &optional errorp index)
  "從暫存緩衝區交付第 INDEX 筆 RESPONSE，ERRORP 表示失敗。"
  (let ((options (nth 2 (nth (or index 0) tf-code-requests))))
    (with-temp-buffer
      (funcall (plist-get options (if errorp :error-fn :success-fn)) response))))

(defun tf-code-target (path &optional row)
  "目標在 PATH 的 ROW 行，預設指向第二行中文兩個字。"
  (let ((line (or row 1)))
    (list :uri (concat "file:///" path)
          :range (list :start (list :line line :character 3)
                       :end (list :line line :character 5)))))

(defun tf-code-clean (base)
  "卸下測試模組並關閉暫存資料夾 BASE 中的文件。"
  (traceforge-search-mode -1)
  (traceforge-find-mode -1)
  (when (fboundp 'traceforge-code-mode) (traceforge-code-mode -1))
  (traceforge-navigation-mode -1)
  (traceforge-editing-mode -1)
  (traceforge-workbench-stop)
  (dolist (buf (buffer-list))
    (when-let* ((file (buffer-file-name buf)) ((string-prefix-p base file t)))
      (with-current-buffer buf (set-buffer-modified-p nil))
      (kill-buffer buf)))
  (delete-directory base t))

(defmacro tf-code-workspace (&rest body)
  "在專用工作台以模擬語言服務執行 BODY，實際派送按鍵、查詢與跳轉。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-code-" t)))
          (root (expand-file-name "測試 A/" base))
          (user-emacs-directory base)
          (src (expand-file-name "main.txt" root))
          (peer (expand-file-name "中文.txt" root))
          (sdk (expand-file-name "builtin.go" base))
          (saved (traceforge-actions-snapshot))
          (create-lockfiles nil) (make-backup-files nil)
          (tf-code-requests nil) (tf-code-cancelled nil))
     (unwind-protect
         (progn
           (make-directory root)
           (dolist (file (list src peer sdk))
             (with-temp-file file (insert tf-code-text)))
           (traceforge-workbench-start root (find-file-noselect src))
           (traceforge-editing-mode 1)
           (redisplay t)
           (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () 'trusted))
                     ((symbol-function 'traceforge-lsp-server) (lambda () 'server))
                     ((symbol-function 'eglot-server-capable) (lambda (_) t))
                     ((symbol-function 'eglot--managed-buffers) (lambda (_) nil))
                     ((symbol-function 'eglot--TextDocumentPositionParams) (lambda () nil))
                     ((symbol-function 'jsonrpc-running-p) (lambda (_) t))
                     ((symbol-function 'jsonrpc-async-request) #'tf-code-send)
                     ((symbol-function 'jsonrpc-notify)
                      (lambda (_ _method data) (push (plist-get data :id) tf-code-cancelled))))
             (let ((eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos))
               ,@body)))
       (tf-code-clean base)
       (traceforge-actions-restore saved))))

(defmacro tf-code (&rest body)
  "啟用程式開發模式後執行 BODY。"
  (declare (indent 0))
  `(tf-code-workspace (traceforge-code-mode 1) ,@body))

(defun tf-code-ask ()
  "執行一次預設快捷鍵，核對發送方法。"
  (let ((count (length tf-code-requests)))
    (execute-kbd-macro (kbd (car tf-code-keys)))
    (should (= (length tf-code-requests) (1+ count)))
    (should (eq (cadar tf-code-requests) :textDocument/definition))))

(defun tf-code-at (file position)
  "確認中央正顯示 FILE，游標位於 POSITION。"
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (equal (buffer-file-name (window-buffer)) file))
  (should (= (window-point) position)))

(defun tf-code-click (key pos)
  "在 POS 派送單一滑鼠事件 KEY。"
  (execute-kbd-macro (vector (list key pos))))

(ert-deftest tf-code-passive ()
  "載入本模組不啟動語言服務。"
  (should tf-code-passive))

(ert-deftest tf-code-mode ()
  "重複啟用只安裝一組入口，停用時還原動作、鍵位與導覽模式。"
  (tf-code-workspace
    (let ((catalog (traceforge-actions-catalog))
          (old (mapcar (lambda (key) (key-binding (kbd key))) tf-code-keys))
          (maps emulation-mode-map-alists))
      (dotimes (_ 2) (traceforge-code-mode 1))
      (should traceforge-navigation-mode)
      (dolist (entry `((,tf-code-id editor ,@tf-code-keys)
                       ("Back" global ,tf-code-back "<mouse-4>")
                       ("Forward" global ,tf-code-forward "<mouse-5>")))
        (should (eq (cdr (assoc (car entry) (traceforge-actions-catalog))) (cadr entry)))
        (should (equal (traceforge-actions-keys (car entry)) (cddr entry))))
      (dotimes (_ 2) (traceforge-code-mode -1))
      (should-not traceforge-navigation-mode)
      (should (equal catalog (traceforge-actions-catalog)))
      (should (equal old (mapcar (lambda (key) (key-binding (kbd key))) tf-code-keys)))
      (should (equal maps emulation-mode-map-alists)))))

(defconst tf-code-rename-id "RenameElement" "工作台的符號改名動作。")
(defconst tf-code-edit-deps
  '(traceforge-edit-batch traceforge-edit-response traceforge-edit-paths
    traceforge-edit-targets traceforge-workspace-edit)
  "在改名或快速修正模組之前載入的共用功能。")

(ert-deftest tf-code-rename-keys ()
  "預設和個人方案在編輯區提供改名，允許解綁、改綁與停用。"
  (tf-code
    (let ((id tf-code-rename-id) (key "S-<f6>"))
      (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor))
      (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
        (traceforge-actions-select profile)
        (should (equal (traceforge-actions-keys id) (list key)))
        (should (eq (key-binding (kbd key)) #'traceforge-code-rename)))
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind id nil)
      (should-not (eq (key-binding (kbd key)) #'traceforge-code-rename))
      (traceforge-actions-bind id '("C-k C-j"))
      (should (eq (key-binding (kbd "C-k C-j")) #'traceforge-code-rename))
      (traceforge-code-mode -1)
      (should-not (assoc id (traceforge-actions-catalog)))
      (should-error (traceforge-code-rename) :type 'user-error))))

(ert-deftest tf-code-rename-blocked ()
  "服務未就緒時不載入改名工具。"
  (tf-code
    (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing))
              ((symbol-function 'traceforge-code--load) (lambda (_) (ert-fail "提前載入"))))
      (should (equal (cadr (should-error (traceforge-code-rename) :type 'user-error)) tf-code-missing)))))

(ert-deftest tf-code-rename-dispatch ()
  "鍵盤與動作搜尋都交付目前分頁，且不再等待先前的 Find Usages。"
  (tf-code
    (let ((traceforge-code--waiting-for-find t) calls)
      (traceforge-search-mode 1)
      (cl-letf (((symbol-function 'traceforge-code--load) #'ignore)
                ((symbol-function 'traceforge-rename-start)
                 (lambda () (push (selected-window) calls))))
        (execute-kbd-macro (kbd "S-<f6>"))
        (should-not traceforge-code--waiting-for-find)
        (execute-kbd-macro (kbd "C-S-a"))
        (erase-buffer)
        (insert tf-code-rename-id)
        (let ((until (+ (float-time) 5)))
          (while (and traceforge-search--timer (< (float-time) until))
            (read-event nil nil 0.02)))
        (execute-kbd-macro [return])
        (should (equal calls (make-list 2 (traceforge-workbench-editor-window))))))))

(ert-deftest tf-code-rename-load ()
  "依序載入相依功能。只有沒有匯入狀態的 Java 才需要檢查來源目錄。"
  (tf-code
    (pcase-dolist (`(,mode ,status ,extra)
                   '((go-mode nil nil) (python-mode nil nil)
                     (java-mode maven nil) (java-mode gradle nil) (java-mode nil (traceforge-java-coverage))))
      (let ((major-mode mode) loaded)
        (cl-letf (((symbol-function 'traceforge-code--load) (lambda (name) (push name loaded)))
                  ((symbol-function 'traceforge-java-lsp-import-status)
                   (lambda () (should (eq major-mode 'java-mode)) status))
                  ((symbol-function 'traceforge-rename-start) (lambda () (push 'start loaded))))
          (traceforge-code-rename)
          (should (equal (nreverse loaded) (append tf-code-edit-deps extra '(traceforge-rename start)))))))))

(defmacro tf-code-renaming (&rest body)
  "模擬正在等待編輯回覆，記錄 BODY 執行時的取消順序。"
  (declare (indent 0))
  `(let ((active t) cancelled)
     (cl-letf (((symbol-function 'traceforge-code--load) #'ignore)
               ((symbol-function 'traceforge-rename-start) #'ignore)
               ((symbol-function 'traceforge-rename-active-p) (lambda () active))
               ((symbol-function 'traceforge-rename-cancel)
                (lambda () (interactive) (setq active nil) (push 'rename cancelled)))
               ((symbol-function 'traceforge-lsp-query-active-p) (lambda () t))
               ((symbol-function 'traceforge-lsp-query-cancel) (lambda () (push 'query cancelled))))
       (cl-progv '(features) (list (cons 'traceforge-rename features))
         (traceforge-code-rename)
         ,@body))))

(ert-deftest tf-code-rename-escape ()
  "編輯區 Esc 優先取消改名，再依序處理提示與一般查詢。"
  (tf-code
    (tf-code-renaming
      (let ((traceforge-code--tip-timer t))
        (should (eq (key-binding [escape]) #'traceforge-rename-cancel))
        (execute-kbd-macro [escape])
        (should (equal cancelled '(rename)))
        (should (eq (key-binding [escape]) #'traceforge-code--dismiss)))
      (should (eq (key-binding [escape]) #'traceforge-code--cancel)))))

(ert-deftest tf-code-rename-disable ()
  "停用模式先取消改名，再清理一般查詢。"
  (tf-code
    (tf-code-renaming
      (traceforge-code-mode -1)
      (should (equal (nreverse cancelled) '(rename query))))))

(defconst tf-code-fix-id "ShowIntentionActions" "工作台的快速修正動作。")

(ert-deftest tf-code-fix-keys ()
  "預設和個人方案在編輯區提供快速修正，允許解綁、改綁與停用。"
  (tf-code
    (let ((id tf-code-fix-id) (key "M-<return>"))
      (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor))
      (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
        (traceforge-actions-select profile)
        (should (equal (traceforge-actions-keys id) (list key)))
        (should (eq (key-binding (kbd key)) #'traceforge-code-quick-fix)))
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind id nil)
      (should-not (eq (key-binding (kbd key)) #'traceforge-code-quick-fix))
      (traceforge-actions-bind id '("C-k C-j"))
      (should (eq (key-binding (kbd "C-k C-j")) #'traceforge-code-quick-fix))
      (traceforge-code-mode -1)
      (should-not (assoc id (traceforge-actions-catalog)))
      (should-error (traceforge-code-quick-fix) :type 'user-error))))

(ert-deftest tf-code-fix-blocked ()
  "服務未就緒時不載入快速修正工具。"
  (tf-code
    (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing))
              ((symbol-function 'traceforge-code--load) (lambda (_) (ert-fail "提前載入"))))
      (should (equal (cadr (should-error (traceforge-code-quick-fix) :type 'user-error)) tf-code-missing)))))

(ert-deftest tf-code-fix-dispatch ()
  "鍵盤與動作搜尋都交付目前分頁，且不再等待先前的 Find Usages。"
  (tf-code
    (let ((traceforge-code--waiting-for-find t) calls)
      (traceforge-search-mode 1)
      (cl-letf (((symbol-function 'traceforge-code--load) #'ignore)
                ((symbol-function 'traceforge-quick-fix-start)
                 (lambda () (push (selected-window) calls))))
        (execute-kbd-macro (kbd "M-<return>"))
        (should-not traceforge-code--waiting-for-find)
        (execute-kbd-macro (kbd "C-S-a"))
        (erase-buffer)
        (insert "Show Context Actions")
        (let ((until (+ (float-time) 5)))
          (while (and traceforge-search--timer (< (float-time) until))
            (read-event nil nil 0.02)))
        (execute-kbd-macro [return])
        (should (equal calls (make-list 2 (traceforge-workbench-editor-window))))))))

(ert-deftest tf-code-fix-load ()
  "首次進入只載入共用編輯與快速修正，Java 不查建置匯入狀態。"
  (tf-code
    (dolist (major-mode '(go-mode python-mode java-mode))
      (let (loaded)
        (cl-letf (((symbol-function 'traceforge-code--load) (lambda (name) (push name loaded)))
                  ((symbol-function 'traceforge-java-lsp-import-status) (lambda () (ert-fail "查詢匯入狀態")))
                  ((symbol-function 'traceforge-quick-fix-start) (lambda () (push 'start loaded))))
          (traceforge-code-quick-fix)
          (should (equal (nreverse loaded) (append tf-code-edit-deps '(traceforge-fix-recheck traceforge-quick-fix start)))))))))

(defmacro tf-code-fixing (&rest body)
  "模擬正在等待編輯回覆，記錄 BODY 執行時的取消順序。"
  (declare (indent 0))
  `(let ((active t) cancelled)
     (cl-letf (((symbol-function 'traceforge-code--load) #'ignore)
               ((symbol-function 'traceforge-quick-fix-start) #'ignore)
               ((symbol-function 'traceforge-quick-fix-active-p) (lambda () active))
               ((symbol-function 'traceforge-quick-fix-cancel)
                (lambda () (interactive) (setq active nil) (push 'fix cancelled)))
               ((symbol-function 'traceforge-lsp-query-active-p) (lambda () t))
               ((symbol-function 'traceforge-lsp-query-cancel) (lambda () (push 'query cancelled))))
       (cl-progv '(features) (list (cons 'traceforge-quick-fix features))
         (traceforge-code-quick-fix)
         ,@body))))

(ert-deftest tf-code-fix-escape ()
  "編輯區 Esc 優先取消快速修正，再依序處理提示與一般查詢。"
  (tf-code
    (tf-code-fixing
      (let ((traceforge-code--tip-timer t))
        (should (eq (key-binding [escape]) #'traceforge-quick-fix-cancel))
        (execute-kbd-macro [escape])
        (should (equal cancelled '(fix)))
        (should (eq (key-binding [escape]) #'traceforge-code--dismiss)))
      (should (eq (key-binding [escape]) #'traceforge-code--cancel)))))

(ert-deftest tf-code-fix-disable ()
  "停用模式先取消快速修正，再清理一般查詢。"
  (tf-code
    (tf-code-fixing
      (traceforge-code-mode -1)
      (should (equal (nreverse cancelled) '(fix query))))))

(defun tf-code-fix-select (mouse)
  "透過 MOUSE 拖曳或 Shift 加方向鍵建立選區。"
  (goto-char (point-max))
  (insert "unsaved")
  (goto-char 1)
  (redisplay t)
  (if mouse
      (mouse-set-region (list 'drag-mouse-1
                              (list (selected-window) 1 '(0 . 0) 0)
                              (list (selected-window) 3 '(20 . 0) 0)))
    (execute-kbd-macro (kbd "S-<right> S-<right>")))
  (should (use-region-p))
  (should (= (region-beginning) 1))
  (should (= (region-end) 3)))

(defun tf-code-fix-state ()
  "核對來源游標、選區與未儲存內容。"
  (list (point) (and (use-region-p) (mark)) (buffer-chars-modified-tick)
        (buffer-modified-p) (buffer-string)))

(defun tf-code-fix-region (mouse)
  "驗證快捷鍵交付 MOUSE 或鍵盤選區時保留完整編輯狀態。"
  (tf-code-fix-select mouse)
  (let ((before (tf-code-fix-state)) received)
    (cl-letf (((symbol-function 'traceforge-code--load) #'ignore)
              ((symbol-function 'traceforge-quick-fix-start)
               (lambda () (setq received (tf-code-fix-state)))))
      (execute-kbd-macro (kbd "M-<return>"))
      (should (equal before received))
      (should (equal before (tf-code-fix-state))))))

(ert-deftest tf-code-fix-shift ()
  "以 Shift 加方向鍵建立的選區交給快速修正。"
  (tf-code (tf-code-fix-region nil)))

(ert-deftest tf-code-fix-mouse ()
  "以滑鼠拖曳建立的選區交給快速修正。"
  (tf-code (tf-code-fix-region t)))

(defun tf-code-fix-real (mouse)
  "以 MOUSE 或鍵盤選區送出實際查詢，回覆前收到的 Enter 只確認一次。"
  (tf-code-fix-select mouse)
  (let* ((traceforge-lsp-directory (file-name-directory (locate-library "traceforge-code")))
         (source (current-buffer)) (before (buffer-string))
         (uri (intern (concat ":" (eglot-path-to-uri buffer-file-name))))
         (range '(:start (:line 0 :character 0) :end (:line 0 :character 2)))
         (changes (list uri (vector (list :range range :newText "OK"))))
         (response (vector (list :title "Fix" :kind "quickfix" :edit (list :changes changes))))
         (unread-command-events nil) timer requested)
    (setq-local eglot--docver 0 eglot-current-linepos-function #'eglot-utf-16-linepos
                eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos)
    (cl-letf (((symbol-function 'jsonrpc-async-request)
               (lambda (_server method params &rest options)
                 (push (list method (plist-get params :range)) requested)
                 (setq unread-command-events '(return)
                       timer (run-at-time 0.04 nil (plist-get options :success-fn) response))
                 '(1))))
      (unwind-protect
          (progn
            (should (eq (key-binding [M-return]) #'traceforge-code-quick-fix))
            (execute-kbd-macro [M-return])
            (should (equal requested (list (list :textDocument/codeAction range))))
            (when unread-command-events
              (let ((events (vconcat unread-command-events)))
                (setq unread-command-events nil)
                (execute-kbd-macro events)))
            (should (eq (window-buffer) source))
            (should (buffer-modified-p))
            (should (equal (buffer-string) (concat "OK" (substring before 2)))))
        (when timer (cancel-timer timer))
        (when (featurep 'traceforge-quick-fix) (traceforge-quick-fix-cancel))))))

(ert-deftest tf-code-fix-apply-shift ()
  "Alt+Enter 後立即確認，套用鍵盤選區的建議。"
  (tf-code (tf-code-fix-real nil)))

(ert-deftest tf-code-fix-apply-mouse ()
  "Alt+Enter 後立即確認，套用滑鼠選區的建議。"
  (tf-code (tf-code-fix-real t)))

(defconst tf-code-completion "CodeCompletion" "基本補全動作。")
(defconst tf-code-personal "M-," "IDEA 和 GoLand 個人方案的基本補全按鍵。")

(ert-deftest tf-code-completion-keys ()
  "只有編輯區提供補全，遵循個人與預設方案，可以解綁。"
  (tf-code
    (should (eq (cdr (assoc tf-code-completion (traceforge-actions-catalog))) 'editor))
    (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
      (traceforge-actions-select profile)
      (let ((key (if (string-prefix-p "IntelliJ" profile) "C-SPC" tf-code-personal)))
        (should (equal (traceforge-actions-keys tf-code-completion) (list key)))
        (should (eq (key-binding (kbd key)) #'traceforge-code-complete))))
    (traceforge-actions-copy tf-code-profile)
    (traceforge-actions-bind tf-code-completion nil)
    (should-not (traceforge-actions-keys tf-code-completion))
    (traceforge-code-mode -1)
    (should-not (assoc tf-code-completion (traceforge-actions-catalog)))))

(ert-deftest tf-code-completion-blocked ()
  "沒有可用服務時回報原因，不載入補全或啟動語言服務。"
  (tf-code
    (let ((reason "尚未接管測試分頁"))
      (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () reason))
                ((symbol-function 'traceforge-go-lsp-start) (lambda () (ert-fail "啟動服務"))))
        (should (equal (cadr (should-error (traceforge-code-complete) :type 'user-error)) reason))
        (should-not (featurep 'traceforge-completion))
        (should-not (featurep 'company))))))

(ert-deftest tf-code-completion-dispatch ()
  "個人快捷鍵和動作搜尋聚焦編輯區，第一次操作才從指定目錄取得補全模組。"
  (tf-code
    (let* ((traceforge-lsp-directory base)
           (module (expand-file-name "traceforge-completion.el" base))
           (present (featurep 'traceforge-completion)) loaded calls stopped)
      (traceforge-search-mode 1)
      (unwind-protect
          (cl-letf* ((real-load (symbol-function 'load))
                     ((symbol-function 'load)
                      (lambda (path &rest args)
                        (if (not (equal module path)) (apply real-load path args)
                          (cl-incf loaded) (provide 'traceforge-completion))))
                     ((symbol-function 'traceforge-completion-basic)
                      (lambda () (push (selected-window) calls)))
                     ((symbol-function 'traceforge-completion-stop)
                      (lambda () (setq stopped t))))
            (setq loaded 0)
            (execute-kbd-macro (kbd tf-code-personal))
            (execute-kbd-macro (kbd "C-S-a"))
            (erase-buffer)
            (insert tf-code-completion)
            (let ((until (+ (float-time) 5)))
              (while (and traceforge-search--timer (< (float-time) until))
                (read-event nil nil 0.02)))
            (execute-kbd-macro [return])
            (should (= loaded 1))
            (should (equal calls (make-list 2 (traceforge-workbench-editor-window))))
            (traceforge-code-mode -1)
            (should stopped))
        ;; 模擬載入仍會寫入全域 features，只移除本例加入的項目。
        (unless present (setq features (delq 'traceforge-completion features)))))))

(defmacro tf-code-auto (&rest body)
  "在模擬 Go 分頁用實際計時器執行 BODY，記錄模組載入與自動補全。"
  (declare (indent 0))
  `(tf-code
     (let ((major-mode 'go-mode) (focus t) (trust 'trusted) (server 'server)
           (editor (selected-window)) minibuffer calls loads)
       (with-syntax-table (copy-syntax-table (standard-syntax-table))
         (modify-syntax-entry ?/ ". 124b")
         (modify-syntax-entry ?\n "> b")
         (cl-letf (((symbol-function 'traceforge-workbench-editor-window) (lambda () editor))
                   ((symbol-function 'traceforge-trust-ui-session) (lambda () trust))
                   ((symbol-function 'traceforge-lsp-server) (lambda () server))
                   ((symbol-function 'frame-focus-state) (lambda (&optional _) focus))
                   ((symbol-function 'active-minibuffer-window) (lambda () minibuffer))
                   ((symbol-function 'traceforge-code--completion)
                    (lambda () (push (current-buffer) loads)))
                   ((symbol-function 'traceforge-completion-auto)
                    (lambda () (push (buffer-string) calls))))
           ,@body)))))

(defun tf-code-type (text &optional command)
  "僅對 TEXT 的最後一個字元執行 COMMAND 的輸入鉤子。"
  (let ((this-command (or command 'self-insert-command))
        (last-command-event (aref text (1- (length text)))))
    (run-hooks 'pre-command-hook)
    (erase-buffer)
    (insert text)
    (run-hooks 'post-self-insert-hook)))

(ert-deftest tf-code-java-auto ()
  "受管 Java 分頁輸入點號後自動查詢補全。"
  (tf-code-auto
    (let ((major-mode 'java-mode)
          (buffer-file-name (expand-file-name "Demo.java" default-directory))
          (prefix "System."))
      (tf-code-type prefix)
      (should-not calls)
      (sleep-for 0.2)
      (should (equal calls (list prefix))))))

(ert-deftest tf-code-python-auto ()
  "受管 Python 分頁輸入點號後自動查詢補全。"
  (tf-code-auto
    (let ((major-mode 'python-mode)
          (buffer-file-name (expand-file-name "demo.py" default-directory))
          (prefix "helper."))
      (tf-code-type prefix)
      (should-not calls)
      (sleep-for 0.2)
      (should (equal calls (list prefix))))))

(ert-deftest tf-code-completion-auto ()
  "直接輸入後延遲 120 毫秒，首次按鍵不載入補全。連續打字僅查最後一筆。"
  (tf-code-auto
    (dolist (text '("fmt." "x" "X" "_" "x1" "x1."))
      (setq calls nil loads nil)
      (tf-code-type "fm")
      (should (timerp traceforge-code--auto-timer))
      (tf-code-type text)
      (should-not (or loads calls (featurep 'company) (featurep 'traceforge-completion)))
      (sleep-for 0.07)
      (should-not loads)
      (sleep-for 0.11)
      (should (equal loads (list (current-buffer))))
      (should (equal calls (list text))))))

(ert-deftest tf-code-completion-auto-skip ()
  "註解、字串、純數字、非 ASCII、搜尋欄、貼上與復原都不觸發。"
  (tf-code-auto
    (dolist (text '("你" " " "\n" "123" "3." "123x" "//a" "\"a" "("))
      (tf-code-type text)
      (should-not traceforge-code--auto-timer))
    (dolist (command '(yank undo))
      (tf-code-type "fmt" command)
      (should-not traceforge-code--auto-timer))
    (let ((major-mode 'text-mode)) (tf-code-type "x") (should-not traceforge-code--auto-timer))
    (setq editor nil)
    (tf-code-type "x")
    (should-not traceforge-code--auto-timer)
    (setq editor (selected-window) minibuffer (minibuffer-window))
    (tf-code-type "x")
    (should-not traceforge-code--auto-timer)
    (setq minibuffer nil trust nil)
    (tf-code-type "x")
    (should-not traceforge-code--auto-timer)
    (setq trust 'trusted server tf-code-missing)
    (tf-code-type "x")
    (should-not traceforge-code--auto-timer)
    (setq server 'server)
    (dolist (text '("//a" "\"a"))
      (tf-code-type text)
      (let (manual)
        (cl-letf (((symbol-function 'traceforge-completion-basic) (lambda () (setq manual t))))
          (traceforge-code-complete)
          (should manual))))))

(ert-deftest tf-code-completion-auto-cancel ()
  "移動、變更文件、分頁、信任或服務、失焦、新命令、停用都撤回排程。"
  (tf-code-auto
    (dolist (event '(point text tab trust server focus command disable))
      (let ((buffer (current-buffer)))
        (setq trust 'trusted server 'server focus t)
        (tf-code-type "fmt.Pr")
        (should (timerp traceforge-code--auto-timer))
        (pcase event
          ('point (backward-char))
          ('text (save-excursion (goto-char 1) (delete-char 1) (insert "g")))
          ('tab (switch-to-buffer "*scratch*"))
          ('trust (setq trust nil))
          ('server (setq server tf-code-missing))
          ('focus (setq focus nil))
          ('command (run-hooks 'pre-command-hook))
          ('disable (traceforge-code-mode -1)))
        (sleep-for 0.18)
        (should-not traceforge-code--auto-timer)
        (should-not (or loads calls))
        (switch-to-buffer buffer)))
    (tf-code-type "f")
    (should-not traceforge-code--auto-timer)))

(ert-deftest tf-code-independent ()
  "保留原本就啟用的導覽模式與其歷史。"
  (tf-code-workspace
    (traceforge-navigation-mode 1)
    (traceforge-code-mode 1)
    (traceforge-navigation-jump peer '(0 . 0) #'eglot-move-to-utf-16-linepos)
    (traceforge-code-mode -1)
    (should traceforge-navigation-mode)
    (traceforge-navigation-back)
    (tf-code-at src 1)))

(ert-deftest tf-code-collision ()
  "任何一個同名動作都使載入撤銷，保留舊動作。"
  (tf-code-workspace
    (dolist (id (list "Forward" "Back" tf-code-id))
      (traceforge-actions-register id #'ignore nil)
      (unwind-protect
          (let ((catalog (traceforge-actions-catalog)))
            (should-error (traceforge-code-mode 1) :type 'user-error)
            (should-not traceforge-code-mode)
            (should-not traceforge-navigation-mode)
            (should (equal catalog (traceforge-actions-catalog))))
        (traceforge-actions-unregister id)))))

(ert-deftest tf-code-keymap-conflict ()
  "載入舊方案時揭露 Ctrl+B 與複製行的衝突，設定檔保留原內容。"
  (tf-code-workspace
    (traceforge-actions-copy tf-code-profile)
    (traceforge-actions-bind "EditorDuplicate" (list (car tf-code-keys)))
    (let* ((path (traceforge-settings--file))
           (raw (traceforge-settings--preference-bytes (traceforge-actions-snapshot) [])))
      (traceforge-settings--save path raw)
      (traceforge-actions-restore saved)
      (traceforge-code-mode 1)
      (let ((err (should-error (traceforge-settings-load) :type 'user-error)))
        (dolist (name (list tf-code-id tf-code-profile "EditorDuplicate"))
          (should (string-search name (error-message-string err)))))
      (should (equal raw (traceforge-settings--raw path)))
      (should (equal saved (traceforge-actions-snapshot))))))

(ert-deftest tf-code-keyboard ()
  "Ctrl+B 跳到另一檔案的同行同欄，返回與前進都保留位置。"
  (tf-code
    (goto-char tf-code-start)
    (tf-code-ask)
    (tf-code-reply (tf-code-target peer))
    (tf-code-at peer tf-code-start)
    (execute-kbd-macro (kbd tf-code-back))
    (tf-code-at src tf-code-start)
    (execute-kbd-macro (kbd tf-code-forward))
    (tf-code-at peer tf-code-start)))

(defun tf-code-menu-path (menu labels)
  "從原生 MENU 依 LABELS 取得事件清單。"
  (let (events)
    (dolist (label labels)
      (let (key)
        (map-keymap (lambda (event item) (when (equal (nth 1 item) label) (setq key event))) menu)
        (push (should key) events)
        (setq menu (lookup-key menu (vector key)))))
    (nreverse events)))

(defconst tf-code-reformat-id "ReformatCode" "工作台的格式化動作。")
(defconst tf-code-reformat-key "C-M-l" "編輯區格式化的預設鍵位。")
(defconst tf-code-reformat-edit
  [(:range (:start (:line 0 :character 1) :end (:line 0 :character 1)) :newText " ")]
  "在首行第二個字元前插入空格。")

(defmacro tf-code-formatting (&rest body)
  "設定格式化所需的載入目錄與欄位編碼後執行 BODY。"
  (declare (indent 0))
  `(tf-code
     (let ((traceforge-lsp-directory (file-name-directory (locate-library "traceforge-code"))))
       (setq-local eglot--docver 0 eglot-current-linepos-function #'eglot-utf-16-linepos
                   eglot-move-to-linepos-function #'eglot-move-to-utf-16-linepos)
       ,@body)))

(ert-deftest tf-code-reformat-keys ()
  "三方案均在編輯區生效，可解綁、改綁和停用。"
  (tf-code
    (let ((id tf-code-reformat-id) (key (kbd tf-code-reformat-key)))
      (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor))
      (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
        (traceforge-actions-select profile)
        (should (equal (traceforge-actions-keys id) (list tf-code-reformat-key)))
        (should (eq (key-binding key) #'traceforge-code-reformat)))
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind id nil)
      (should-not (eq (key-binding key) #'traceforge-code-reformat))
      (traceforge-actions-bind id '("C-k C-j"))
      (should-not (eq (key-binding key) #'traceforge-code-reformat))
      (should (eq (key-binding (kbd "C-k C-j")) #'traceforge-code-reformat))
      (traceforge-code-mode -1)
      (should-not (assoc id (traceforge-actions-catalog)))
      (should-error (traceforge-code-reformat) :type 'user-error))))

(ert-deftest tf-code-reformat-project ()
  "專案樹不提供編輯分頁的格式化動作。"
  (tf-code
    (should (assoc tf-code-reformat-id (traceforge-actions-catalog)))
    (traceforge-workbench-project)
    (should-not (eq (key-binding (kbd tf-code-reformat-key)) #'traceforge-code-reformat))
    (should-not (traceforge-actions-available-p tf-code-reformat-id))
    (should-error (traceforge-actions-execute tf-code-reformat-id) :type 'user-error)
    (should-not tf-code-requests)))

(ert-deftest tf-code-reformat-00-lazy ()
  "模式啟用不載入格式化模組，兩次全檔查詢只從指定目錄載入一次。"
  (tf-code-formatting
    (should-not (featurep 'traceforge-reformat))
    (let* ((file (expand-file-name "traceforge-reformat.el" traceforge-lsp-directory))
           (loaded 0)
           (after-load-functions
            (cons (lambda (path) (when (equal file path) (cl-incf loaded))) after-load-functions)))
      (dotimes (_ 2)
        (execute-kbd-macro (kbd tf-code-reformat-key))
        (should (eq (cadar tf-code-requests) :textDocument/formatting))
        (tf-code-reply []))
      (should (= (length tf-code-requests) 2))
      (should (= loaded 1)))))

(ert-deftest tf-code-reformat-deps ()
  "各語言的格式化途徑都只要求共用編輯與格式化功能。"
  (tf-code
    (dolist (major-mode '(go-mode python-mode java-mode))
      (let (loaded)
        (cl-letf (((symbol-function 'traceforge-code--load) (lambda (name) (push name loaded)))
                  ((symbol-function 'traceforge-reformat-start) (lambda () (push 'start loaded))))
          (traceforge-code-reformat)
          (should (equal (nreverse loaded) (append tf-code-edit-deps '(traceforge-reformat start)))))))))

(defun tf-code-reformat-search ()
  "在動作搜尋中依名稱執行格式化。"
  (traceforge-search-mode 1)
  (execute-kbd-macro (kbd "C-S-a"))
  (should (eq (current-buffer) traceforge-search--query))
  (erase-buffer)
  (insert "Reformat Code")
  (let ((until (+ (float-time) 5)))
    (while (and traceforge-search--timer (< (float-time) until)) (read-event nil nil 0.02))
    (should-not traceforge-search--timer))
  (execute-kbd-macro [return]))

(defun tf-code-reformat-menu ()
  "從 Code 主選單選取格式化。"
  (cl-letf (((symbol-function 'x-popup-menu)
             (lambda (_ menu) (tf-code-menu-path menu '("Code" "Reformat Code")))))
    (traceforge-workbench-menu)))

(defun tf-code-reformat-selection (command mouse)
  "用 COMMAND 格式化 MOUSE 或鍵盤選區，確認一次復原時保留草稿。"
  (tf-code-fix-select mouse)
  (undo-boundary)
  (let ((before (tf-code-fix-state)))
    (funcall command)
    (should (equal before (tf-code-fix-state)))
    (should (equal (mapcar #'cadr tf-code-requests) '(:textDocument/rangeFormatting)))
    (tf-code-reply tf-code-reformat-edit)
    (redisplay t)
    (should (use-region-p))
    (should (equal (buffer-substring (region-beginning) (region-end)) "m a"))
    (should (equal (buffer-string) (concat "m " (substring (car (last before)) 1))))
    (execute-kbd-macro (kbd "C-z"))
    (should (equal (buffer-string) (car (last before))))))

(ert-deftest tf-code-reformat-action ()
  "動作搜尋關閉後交付鍵盤選區。"
  (tf-code-formatting (tf-code-reformat-selection #'tf-code-reformat-search nil)))

(ert-deftest tf-code-reformat-menu ()
  "主選單交付滑鼠選區。"
  (tf-code-formatting (tf-code-reformat-selection #'tf-code-reformat-menu t)))

(ert-deftest tf-code-reformat-shift ()
  "快捷鍵交付鍵盤選區。"
  (tf-code-formatting
    (tf-code-reformat-selection (lambda () (execute-kbd-macro (kbd tf-code-reformat-key))) nil)))

(ert-deftest tf-code-reformat-unsupported ()
  "不支援選段時說明原因，不改查整份文件。"
  (tf-code-formatting
    (tf-code-fix-select nil)
    (let ((before (tf-code-fix-state)) messages)
      (cl-letf (((symbol-function 'eglot-server-capable)
                 (lambda (cap) (eq cap :documentFormattingProvider)))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (when fmt (push (apply #'format fmt args) messages)))))
        (traceforge-code-reformat))
      (should (member "語言服務不支援選取範圍格式化查詢" messages))
      (should (equal before (tf-code-fix-state)))
      (should-not tf-code-requests))))

(ert-deftest tf-code-reformat-refused ()
  "未就緒時不載入，唯讀時不查詢，兩者都保留選區與草稿。"
  (tf-code-formatting
    (tf-code-fix-select nil)
    (let ((before (tf-code-fix-state)))
      (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing))
                ((symbol-function 'traceforge-code--load) (lambda (_) (ert-fail "提前載入"))))
        (should (equal (cadr (should-error (traceforge-code-reformat) :type 'user-error)) tf-code-missing)))
      (let ((buffer-read-only t))
        (should-error (traceforge-code-reformat) :type 'user-error))
      (should-not tf-code-requests)
      (should (equal before (tf-code-fix-state))))))

(defun tf-code-reformat-busy (start waiting active)
  "在 START 的 WAITING 階段嘗試格式化，既有操作仍須為 ACTIVE。"
  (tf-code-fix-select nil)
  (let ((before (tf-code-fix-state)))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function waiting) (lambda (_) (throw 'tf-code-waiting t))))
            (should (catch 'tf-code-waiting (funcall start) nil)))
          (let ((requests (copy-sequence tf-code-requests)))
            (should (funcall active))
            (should-error (traceforge-code-reformat) :type 'user-error)
            (should (funcall active))
            (should (equal before (tf-code-fix-state)))
            (should (equal requests tf-code-requests))
            (should-not tf-code-cancelled)))
      (traceforge-code-mode -1))))

(ert-deftest tf-code-reformat-rename ()
  "格式化不可取消正在等待的改名。"
  (tf-code-formatting
    (traceforge-code--prepare-edit)
    (traceforge-code--load 'traceforge-rename)
    (tf-code-reformat-busy #'traceforge-code-rename 'traceforge-rename--wait #'traceforge-rename-active-p)))

(ert-deftest tf-code-reformat-fix ()
  "格式化不可取消正在收集的快速修正。"
  (tf-code-formatting
    (traceforge-code--prepare-edit)
    (traceforge-code--load 'traceforge-fix-recheck)
    (traceforge-code--load 'traceforge-quick-fix)
    (tf-code-reformat-busy #'traceforge-code-quick-fix 'traceforge-quick-fix--collect
                           #'traceforge-quick-fix-active-p)))

(ert-deftest tf-code-reformat-escape ()
  "Esc 優先取消格式化，再依序處理提示與原按鍵。"
  (tf-code-formatting
    (let ((old (key-binding [escape])) (traceforge-code--waiting-for-find t))
      (execute-kbd-macro (kbd tf-code-reformat-key))
      (should-not traceforge-code--waiting-for-find)
      (let ((traceforge-code--tip-timer t))
        (should (eq (key-binding [escape]) #'traceforge-reformat-cancel))
        (execute-kbd-macro [escape])
        (should (equal tf-code-cancelled '(1)))
        (should (eq (key-binding [escape]) #'traceforge-code--dismiss)))
      (should (eq (key-binding [escape]) old))
      (tf-code-reply tf-code-reformat-edit)
      (should (equal (buffer-string) tf-code-text)))))

(ert-deftest tf-code-reformat-disable ()
  "停用模式時立即取消格式化，遲到修改不生效。"
  (tf-code-formatting
    (traceforge-code-reformat)
    (should (traceforge-reformat-active-p))
    (traceforge-code-mode -1)
    (should-not (traceforge-reformat-active-p))
    (should (equal tf-code-cancelled '(1)))
    (tf-code-reply tf-code-reformat-edit)
    (should (equal (buffer-string) tf-code-text))))

(defconst tf-code-imports-id "OptimizeImports" "工作台的整理匯入動作。")
(defconst tf-code-imports-key "C-M-o" "編輯區整理匯入的預設鍵位。")
(defconst tf-code-imports-action '(:title "整理" :kind "source.organizeImports" :data (:id 3))
  "需要解析的整理動作。")

(ert-deftest tf-code-imports-keys ()
  "三方案均在編輯區生效，可解綁、改綁和停用。"
  (tf-code
    (let ((id tf-code-imports-id) (key (kbd tf-code-imports-key)))
      (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor))
      (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
        (traceforge-actions-select profile)
        (should (equal (traceforge-actions-keys id) (list tf-code-imports-key)))
        (should (eq (key-binding key) #'traceforge-code-optimize-imports)))
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind id nil)
      (should-not (eq (key-binding key) #'traceforge-code-optimize-imports))
      (traceforge-actions-bind id '("C-k C-j"))
      (should-not (eq (key-binding key) #'traceforge-code-optimize-imports))
      (should (eq (key-binding (kbd "C-k C-j")) #'traceforge-code-optimize-imports))
      (traceforge-code-mode -1)
      (should-not (assoc id (traceforge-actions-catalog)))
      (should-error (traceforge-code-optimize-imports) :type 'user-error))))

(ert-deftest tf-code-imports-project ()
  "專案樹不提供編輯分頁的整理匯入動作。"
  (tf-code
    (should (assoc tf-code-imports-id (traceforge-actions-catalog)))
    (traceforge-workbench-project)
    (should-not (eq (key-binding (kbd tf-code-imports-key)) #'traceforge-code-optimize-imports))
    (should-not (traceforge-actions-available-p tf-code-imports-id))
    (should-error (traceforge-actions-execute tf-code-imports-id) :type 'user-error)
    (should-not tf-code-requests)))

(ert-deftest tf-code-imports-00-lazy ()
  "啟用時不載入。Python 只載入主模組，Go 與 Java 先後補載檢查。"
  (tf-code-formatting
    (let* ((features '(traceforge-optimize-imports traceforge-imports-go traceforge-imports-java))
           (files (mapcar (lambda (name) (expand-file-name (format "%s.el" name) traceforge-lsp-directory))
                          features))
           (paths nil)
           (after-load-functions
            (cons (lambda (path) (when (member path files) (push path paths))) after-load-functions)))
      (should-not (seq-some #'featurep features))
      (dolist (mode '(python-mode go-mode java-mode))
        (setq-local major-mode mode)
        (dotimes (_ 2)
          (execute-kbd-macro (kbd tf-code-imports-key))
          (should (eq (cadar tf-code-requests) :textDocument/codeAction))
          (tf-code-reply []))
        (should (equal (reverse paths)
                       (seq-take files (pcase mode ('python-mode 1) ('go-mode 2) (_ 3)))))))))

(ert-deftest tf-code-imports-deps ()
  "已載入主模組時仍依語言要求對應檢查，不載入其他操作。"
  (tf-code
    (dolist (major-mode '(go-mode python-mode java-mode))
      (let ((check (pcase major-mode
                     ('go-mode '(traceforge-imports-go))
                     ('java-mode '(traceforge-imports-java))))
            loaded)
        (cl-letf (((symbol-function 'traceforge-code--load) (lambda (name) (push name loaded)))
                  ((symbol-function 'traceforge-optimize-imports-start) (lambda () (push 'start loaded))))
          (traceforge-code-optimize-imports)
          (should (equal (nreverse loaded)
                         (append tf-code-edit-deps check '(traceforge-optimize-imports start)))))))))

(ert-deftest tf-code-imports-load-error ()
  "檢查模組無法載入，顯示原因且不保留操作。"
  (tf-code-formatting
    (setq-local major-mode 'java-mode)
    (let ((load-fn (symbol-function 'traceforge-code--load)))
      (cl-letf (((symbol-function 'traceforge-code--load)
                 (lambda (name)
                   (if (eq name 'traceforge-imports-java) (error "無法載入 Java 匯入檢查")
                     (funcall load-fn name)))))
        (let ((err (should-error (traceforge-code-optimize-imports))))
          (should (string-search "無法載入 Java 匯入檢查" (error-message-string err))))))
    (should-not tf-code-requests)
    (should-not (traceforge-lsp-query-active-p))
    (traceforge-edit-targets-release (traceforge-edit-targets-begin))))

(defun tf-code-imports-search ()
  "在動作搜尋中依名稱執行整理匯入。"
  (traceforge-search-mode 1)
  (execute-kbd-macro (kbd "C-S-a"))
  (should (eq (current-buffer) traceforge-search--query))
  (erase-buffer)
  (insert "Optimize Imports")
  (let ((until (+ (float-time) 5)))
    (while (and traceforge-search--timer (< (float-time) until)) (read-event nil nil 0.02))
    (should-not traceforge-search--timer))
  (execute-kbd-macro [return]))

(defun tf-code-imports-menu ()
  "從 Code 主選單選取整理匯入。"
  (cl-letf (((symbol-function 'x-popup-menu)
             (lambda (_ menu) (tf-code-menu-path menu '("Code" "Optimize Imports")))))
    (traceforge-workbench-menu)))

(defun tf-code-imports-reply (start end text)
  "回覆將 START 到 END 替換成 TEXT 的建議。"
  (let* ((edit (list :range (eglot-region-range start end) :newText text))
         (doc (list :textDocument (list :uri (eglot-path-to-uri buffer-file-name)) :edits (vector edit)))
         (action (append tf-code-imports-action (list :edit (list :documentChanges (vector doc))))))
    (tf-code-reply (vector action))))

(defun tf-code-imports-selection (command mouse)
  "使用 COMMAND 整理全文，保留 MOUSE 或鍵盤建立的選區方向與草稿。"
  (setq-local major-mode 'java-mode)
  (erase-buffer)
  (insert "class Main { ArrayList<String> items; }\n// ")
  (tf-code-fix-select mouse)
  (undo-boundary)
  (let* ((before (tf-code-fix-state)) (prefix "import java.util.ArrayList;\n\n")
         (range (eglot-region-range 1 (point-max))) (offset (length prefix)) params)
    (cl-letf (((symbol-function 'jsonrpc-async-request)
               (lambda (srv method raw &rest options)
                 (setq params raw)
                 (apply #'tf-code-send srv method raw options))))
      (funcall command))
    (should (equal before (tf-code-fix-state)))
    (should (equal (mapcar #'cadr tf-code-requests) '(:textDocument/codeAction)))
    (should (equal range (plist-get params :range)))
    (should (equal (plist-get (plist-get params :context) :only) ["source.organizeImports"]))
    (tf-code-imports-reply 1 1 prefix)
    (redisplay t)
    (should (use-region-p))
    (should (= (point) (+ offset (car before))))
    (should (= (mark) (+ offset (cadr before))))
    (should (equal (buffer-string) (concat prefix (car (last before)))))
    (execute-kbd-macro (kbd "C-z"))
    (should (equal (buffer-string) (car (last before))))))

(ert-deftest tf-code-imports-action ()
  "動作搜尋關閉後交付鍵盤選區。"
  (tf-code-formatting (tf-code-imports-selection #'tf-code-imports-search nil)))

(ert-deftest tf-code-imports-menu ()
  "主選單交付滑鼠選區。"
  (tf-code-formatting (tf-code-imports-selection #'tf-code-imports-menu t)))

(ert-deftest tf-code-imports-shift ()
  "快捷鍵交付鍵盤選區。"
  (tf-code-formatting
    (tf-code-imports-selection (lambda () (execute-kbd-macro (kbd tf-code-imports-key))) nil)))

(ert-deftest tf-code-imports-refused ()
  "未就緒時不載入，唯讀時不查詢，兩者都保留選區與草稿。"
  (tf-code-formatting
    (tf-code-fix-select nil)
    (let ((before (tf-code-fix-state)))
      (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing))
                ((symbol-function 'traceforge-code--load) (lambda (_) (ert-fail "提前載入"))))
        (should (equal (cadr (should-error (traceforge-code-optimize-imports) :type 'user-error)) tf-code-missing)))
      (let ((buffer-read-only t))
        (should-error (traceforge-code-optimize-imports) :type 'user-error))
      (should-not tf-code-requests)
      (should (equal before (tf-code-fix-state))))))

(defun tf-code-imports-busy (start waiting active)
  "在 START 的 WAITING 階段嘗試整理匯入，既有操作仍須為 ACTIVE。"
  (tf-code-fix-select nil)
  (let ((before (tf-code-fix-state)))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function waiting) (lambda (_) (throw 'tf-code-waiting t))))
            (should (catch 'tf-code-waiting (funcall start) nil)))
          (let ((requests (copy-sequence tf-code-requests)))
            (should (funcall active))
            (should-error (traceforge-code-optimize-imports) :type 'user-error)
            (should (funcall active))
            (should (equal before (tf-code-fix-state)))
            (should (equal requests tf-code-requests))
            (should-not tf-code-cancelled)))
      (traceforge-code-mode -1))))

(ert-deftest tf-code-imports-rename ()
  "整理匯入不可取消正在等待的改名。"
  (tf-code-formatting
    (traceforge-code--prepare-edit)
    (traceforge-code--load 'traceforge-rename)
    (tf-code-imports-busy #'traceforge-code-rename 'traceforge-rename--wait #'traceforge-rename-active-p)))

(ert-deftest tf-code-imports-fix ()
  "整理匯入不可取消正在收集的快速修正。"
  (tf-code-formatting
    (traceforge-code--prepare-edit)
    (traceforge-code--load 'traceforge-fix-recheck)
    (traceforge-code--load 'traceforge-quick-fix)
    (tf-code-imports-busy #'traceforge-code-quick-fix 'traceforge-quick-fix--collect
                           #'traceforge-quick-fix-active-p)))

(ert-deftest tf-code-reformat-vs-imports ()
  "格式化與整理匯入雙向互斥，不撤銷原要求。"
  (dolist (first '(traceforge-code-reformat traceforge-code-optimize-imports))
    (tf-code-formatting
      (funcall first)
      (let ((next (if (eq first 'traceforge-code-reformat)
                      #'traceforge-code-optimize-imports #'traceforge-code-reformat)))
        (should-error (funcall next) :type 'user-error))
      (should (= (length tf-code-requests) 1))
      (should-not tf-code-cancelled)
      (execute-kbd-macro [escape])
      (should (equal tf-code-cancelled '(1))))))

(ert-deftest tf-code-imports-escape ()
  "查詢和解析期間優先取消整理，遲到回覆不會再發出要求。"
  (dolist (resolve '(nil t))
    (tf-code-formatting
      (let ((old (key-binding [escape])) (traceforge-code--waiting-for-find t))
        (cl-letf (((symbol-function 'eglot-server-capable) (lambda (_) '(:resolveProvider t))))
          (execute-kbd-macro (kbd tf-code-imports-key))
          (should-not traceforge-code--waiting-for-find)
          (when resolve
            (tf-code-reply (vector tf-code-imports-action))
            (should (eq (cadar tf-code-requests) :codeAction/resolve))))
        (let ((traceforge-code--tip-timer t))
          (should (eq (key-binding [escape]) #'traceforge-optimize-imports-cancel))
          (execute-kbd-macro [escape])
          (should (equal tf-code-cancelled (list (if resolve 2 1))))
          (should (eq (key-binding [escape]) #'traceforge-code--dismiss)))
        (should (eq (key-binding [escape]) old))
        (tf-code-reply (if resolve tf-code-imports-action (vector tf-code-imports-action)))
        (should (= (length tf-code-requests) (if resolve 2 1)))
        (should-not (traceforge-optimize-imports-active-p))
        (should (equal (buffer-string) tf-code-text))))))

(ert-deftest tf-code-imports-wait ()
  "沒有待決查詢時也能以 Esc 或停用撤銷整理，清除計時器。"
  (dolist (disable '(nil t))
    (tf-code-formatting
      (setq-local major-mode 'go-mode)
      (erase-buffer)
      (insert "package main\nimport \"os\"\nfunc main() {}\n")
      (let ((before (tf-code-fix-state)))
        (execute-kbd-macro (kbd tf-code-imports-key))
        (should (eq (cadar tf-code-requests) :textDocument/codeAction))
        (tf-code-imports-reply 1 (point-max) "package main\nfunc main() {}\n")
        (should-not (traceforge-lsp-query-active-p))
        (should (traceforge-optimize-imports-active-p))
        (let ((timer (traceforge-oi-timer traceforge-optimize-imports--job)))
          (should (memq timer timer-list))
          (if disable (traceforge-code-mode -1) (execute-kbd-macro [escape]))
          (should-not (memq timer timer-list)))
        (should-not (traceforge-optimize-imports-active-p))
        (should-not tf-code-cancelled)
        (should (equal before (tf-code-fix-state)))))))

(ert-deftest tf-code-menu ()
  "由頂欄點擊選單而來時仍用文件游標。"
  (tf-code
    (forward-char)
    (let ((this-command #'traceforge-workbench-menu)
          (last-command-event (list 'mouse-1 (list (selected-frame) 'tab-bar '(1 . 1) 0))))
      (cl-letf (((symbol-function 'x-popup-menu)
                 (lambda (_ menu)
                   (tf-code-menu-path menu '("Navigate" "Declaration or Usages")))))
        (traceforge-workbench-menu)))
    (should (equal (caar tf-code-requests) 2))
    (tf-code-reply (tf-code-target peer))
    (tf-code-at peer tf-code-start)))

(ert-deftest tf-code-action ()
  "動作搜尋顯示完整名稱，Esc 能取消，確認後跳到宣告。"
  (tf-code
    (traceforge-search-mode 1)
    (let ((key (kbd "C-S-a")) (home (selected-frame)))
      (execute-kbd-macro key)
      (should-not (eq home (selected-frame)))
      (execute-kbd-macro [escape])
      (should (eq home (selected-frame)))
      (execute-kbd-macro key)
      (erase-buffer)
      (insert tf-code-label)
      (let ((until (+ (float-time) 5)))
        (while (and traceforge-search--timer (< (float-time) until))
          (read-event nil nil 0.02))
        (should-not traceforge-search--timer))
      (with-current-buffer traceforge-search--results
        (should (string-search tf-code-label (buffer-string))))
      (execute-kbd-macro [return])
      (should (eq home (selected-frame)))
      (should (= (length tf-code-requests) 1))
      (tf-code-reply (tf-code-target peer))
      (tf-code-at peer tf-code-start))))

(ert-deftest tf-code-click ()
  "專案樹有焦點時在正文 Ctrl+Click，放開才查詢。返回到點擊處。"
  (tf-code
    (let ((pos (posn-at-point tf-code-start)))
      (traceforge-workbench-project)
      (tf-code-click 'C-down-mouse-1 pos)
      (should-not tf-code-requests)
      (tf-code-click 'C-mouse-1 pos)
      (tf-code-at src tf-code-start)
      (should (equal (caar tf-code-requests) tf-code-start))
      (tf-code-reply (tf-code-target peer))
      (tf-code-at peer tf-code-start)
      (execute-kbd-macro (kbd tf-code-back))
      (tf-code-at src tf-code-start)
      (execute-kbd-macro (kbd tf-code-forward))
      (tf-code-at peer tf-code-start))))

(ert-deftest tf-code-middle ()
  "中鍵在唯讀的外部 Go 文件不會貼上或改動原文。"
  (tf-code
    (traceforge-navigation-jump sdk '(0 . 0) #'eglot-move-to-utf-16-linepos)
    (should buffer-read-only)
    (redisplay t)
    (let ((pos (posn-at-point tf-code-start)))
      (tf-code-click 'down-mouse-2 pos)
      (should-not tf-code-requests)
      (tf-code-click 'mouse-2 pos)
      (should (equal (caar tf-code-requests) tf-code-start))
      (should-not (buffer-modified-p))
      (should (equal tf-code-text (buffer-string))))))

(ert-deftest tf-code-mouse-boundary ()
  "行號不定位，Project 與分頁中鍵保留原有綁定。"
  (tf-code-workspace
    (traceforge-workbench-project)
    (let* ((project (selected-window)) (middle (key-binding [mouse-2]))
           (editor (traceforge-workbench-editor-window))
           (tab (posn-at-x-y 55 (/ (window-tab-line-height editor) 2) editor))
           (close (key-binding [tab-line mouse-2] nil nil tab)))
      (should (eq (posn-area tab) 'tab-line))
      (should (eq close 'tab-line-close-tab))
      (traceforge-code-mode 1)
      (should (eq middle (key-binding [mouse-2])))
      (should (eq close (key-binding [tab-line mouse-2] nil nil tab)))
      (should-not (eq #'traceforge-code-declaration (key-binding [C-mouse-1])))
      (let ((line (posn-at-x-y 1 (+ (window-tab-line-height editor) 3) editor)))
        (should (integerp (posn-point line)))
        (tf-code-click 'C-mouse-1 line)
        (tf-code-click 'mouse-2 line))
      (should (eq (selected-window) project))
      (should-not tf-code-requests))))

(ert-deftest tf-code-drag ()
  "拖曳的原始事件不能降為跳轉。"
  (tf-code
    (let ((pos (posn-at-point 1)) (to (posn-at-point tf-code-start)))
      (dolist (key '(C-drag-mouse-1 drag-mouse-2))
        (execute-kbd-macro (vector (list key pos to))))
      (should-not tf-code-requests)
      (tf-code-at src 1))))

(ert-deftest tf-code-double ()
  "連點兩次時兩種宣告手勢皆只處理第一次。"
  (tf-code
    (let ((pos (posn-at-point 1)))
      (dolist (pair '((C-mouse-1 C-double-mouse-1) (mouse-2 double-mouse-2)))
        (tf-code-click (car pair) pos)
        (execute-kbd-macro (vector (list (cadr pair) pos 2)))
        (should (= 1 (length tf-code-requests)))
        (traceforge-lsp-query-cancel)
        (setq tf-code-requests nil)))))

(ert-deftest tf-code-rebind ()
  "改綁 Shift+Click，保留放開時定位的行為。"
  (tf-code
    (traceforge-actions-copy tf-code-profile)
    (traceforge-actions-bind tf-code-id '("S-<mouse-1>"))
    (let ((pos (posn-at-point tf-code-end)))
      (tf-code-click 'C-mouse-1 pos)
      (tf-code-click 'S-down-mouse-1 pos)
      (should-not tf-code-requests)
      (tf-code-click 'S-mouse-1 pos)
      (should (equal (caar tf-code-requests) tf-code-end)))))

(ert-deftest tf-code-side ()
  "側鍵返回與前進，垂直滾輪沿用原命令。"
  (tf-code-workspace
    (let ((up (key-binding [wheel-up])) (down (key-binding [wheel-down])))
      (traceforge-code-mode 1)
      (should (eq up (key-binding [wheel-up])))
      (should (eq down (key-binding [wheel-down]))))
    (tf-code-ask)
    (tf-code-reply (tf-code-target peer))
    (redisplay t)
    (let ((pos (posn-at-point)))
      (tf-code-click 'down-mouse-4 pos)
      (tf-code-at peer tf-code-start)
      (tf-code-click 'mouse-4 pos)
      (tf-code-at src 1))
    (redisplay t)
    (tf-code-click 'mouse-5 (posn-at-point))
    (tf-code-at peer tf-code-start)))

(defun tf-code-escape ()
  "尋找欄仍開啟時，中央 Esc 先取消要求，再關閉尋找列。"
  (traceforge-find-open)
  (execute-kbd-macro [escape])
  (should-not traceforge-find--file)
  (traceforge-find-open)
  (traceforge-workbench-focus)
  (tf-code-ask)
  (execute-kbd-macro [escape])
  (should-not (traceforge-lsp-query-active-p))
  (should (equal tf-code-cancelled '(1)))
  (should traceforge-find--file)
  (execute-kbd-macro [escape])
  (should-not traceforge-find--file))

(ert-deftest tf-code-escape-before ()
  "先開尋找模式不影響取消。"
  (tf-code-workspace
    (traceforge-find-mode 1)
    (traceforge-code-mode 1)
    (tf-code-escape)))

(ert-deftest tf-code-escape-after ()
  "後開尋找模式不影響取消。"
  (tf-code
    (traceforge-find-mode 1)
    (tf-code-escape)))

(ert-deftest tf-code-escape-normal ()
  "只有在查詢仍待交付時才覆蓋中央 Esc。"
  (tf-code-workspace
    (let ((before (key-binding [escape])))
      (traceforge-code-mode 1)
      (should (eq before (key-binding [escape])))
      (tf-code-ask)
      (execute-kbd-macro [escape])
      (should (equal tf-code-cancelled '(1)))
      (should (eq before (key-binding [escape])))
      (tf-code-reply (tf-code-target peer))
      (tf-code-at src 1))))

(ert-deftest tf-code-replace ()
  "重複要求或移動游標使舊回覆失效。"
  (tf-code
    (tf-code-ask)
    (execute-kbd-macro [right])
    (tf-code-reply (tf-code-target peer))
    (tf-code-at src 2)
    (tf-code-ask)
    (tf-code-ask)
    (tf-code-reply (tf-code-target peer) nil 1)
    (tf-code-at src 2)
    (should (equal tf-code-cancelled '(2 1)))
    (tf-code-reply (tf-code-target src))
    (tf-code-at src tf-code-start)))

(ert-deftest tf-code-stop ()
  "關閉工作台撤銷查詢，重入停用不重複取消。"
  (tf-code
    (tf-code-ask)
    (traceforge-workbench-stop)
    (should-not traceforge-code-mode)
    (should-not traceforge-navigation-mode)
    (should-not (traceforge-lsp-query-active-p))
    (should-not (assoc tf-code-id (traceforge-actions-catalog)))
    (traceforge-code-mode -1)
    (should (equal tf-code-cancelled '(1)))
    (tf-code-reply (tf-code-target peer))
    (should-not (get-file-buffer peer))))

(defun tf-code-message (raw &optional errorp)
  "交付 RAW 並取得訊息區文字，ERRORP 表示服務錯誤。"
  (tf-code-ask)
  (message nil)
  (tf-code-reply raw errorp)
  (or (current-message) ""))

(ert-deftest tf-code-error ()
  "保留伺服器的原始訊息，無訊息時給明確提示。"
  (tf-code
    (dolist (text '("undefined label" "進度 95% %s"))
      (should (equal text (tf-code-message (list :code 0 :message text) t))))
    (should (string-search "失敗" (tf-code-message '(:code 1) t)))
    (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing)))
      (call-interactively #'traceforge-code-declaration)
      (should (equal tf-code-missing (current-message))))
    (tf-code-at src 1)))

(ert-deftest tf-code-invalid ()
  "無法開啟的位置呈現原有錯誤，不加回呼處理失敗前綴。"
  (tf-code
    (should (equal (tf-code-message [nil nil]) "位置無效，共 2 筆"))
    (should (equal (tf-code-message (tf-code-target (expand-file-name "file.txt" base)))
                   "專案外只可跳到支援的來源檔"))
    (should (equal (tf-code-message (tf-code-target src 50)) "目標行不存在，檔案可能已變更"))
    (tf-code-at src 1)))

(defconst tf-code-extras
  '(("ShowUsages" traceforge-code-usages :textDocument/references
     ("C-M-<f7>") "Show Usages" "Edit" "Show Usages")
    ("GotoImplementation" traceforge-code-implementation :textDocument/implementation
     ("C-M-b" "C-M-<mouse-1>") "Go to Implementation(s)" "Navigate" "Implementation(s)")
    ("GotoTypeDeclaration" traceforge-code-type-declaration :textDocument/typeDefinition
     ("C-S-b" "C-S-<mouse-1>") "Go to Type Declaration" "Navigate" "Type Declaration"))
  "新動作的識別碼、命令、方法、鍵位、全名與選單位置。")
(defconst tf-code-usage-empty "No usages found in Project Files" "沒有專案內用法的提示。")
(defconst tf-code-usage-one "It's the only usage in Project Files" "唯一用法的提示。")
(defconst tf-code-reference :textDocument/references "查詢用法的服務方法。")
(defconst tf-code-choose "Choose Declaration" "多個宣告的標題。")
(defconst tf-code-shown "1 shown" "不完整時顯示保留筆數。")
(defconst tf-code-incomplete "Results are incomplete" "處理後沒有候選但結果不完整的提示。")

(defun tf-code-extra (index)
  "取得 INDEX 所指動作，先驗證已註冊且綁定正確。"
  (let* ((row (nth index tf-code-extras)) (id (car row)) (keys (nth 3 row)))
    (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor))
    (should (equal (traceforge-actions-keys id) keys))
    (dolist (key keys) (should (eq (key-binding (kbd key)) (nth 1 row))))
    row))

(defun tf-code-send-extra (index)
  "派送 INDEX 指定的預設按鍵，確認送出一次正確要求。"
  (let ((row (tf-code-extra index)) (before (length tf-code-requests)))
    (execute-kbd-macro (kbd (car (nth 3 row))))
    (should (= (length tf-code-requests) (1+ before)))
    (should (eq (cadar tf-code-requests) (nth 2 row)))))

(defun tf-code-list (title)
  "確認焦點位於 TITLE 的位置清單，回傳子視窗。"
  (let ((child (selected-frame)))
    (should (frame-parent child))
    (should (equal (frame-parameter child 'title) title))
    child))

(defun tf-code-two (src peer)
  "產生 SRC 和 PEER 的兩個位置。"
  (vector (tf-code-target src) (tf-code-target peer)))

(defmacro tf-code-tips (&rest body)
  "在 BODY 中截取提示及其所在檔案，不建立系統提示框。"
  (declare (indent 0))
  `(let (tip tip-file)
     (cl-letf (((symbol-function 'x-show-tip)
                (lambda (text &rest _) (setq tip text tip-file buffer-file-name))))
       ,@body)))

(defun tf-code-budget (raw threshold)
  "以 THRESHOLD 處理 RAW，記下整理、開窗及確認選取時的回收門檻。"
  (let ((gc-cons-threshold threshold)
        (collect (symbol-function 'traceforge-locations-collect))
        (show (symbol-function 'traceforge-locations-show))
        collect-limit show-limit choose-limit)
    (cl-letf (((symbol-function 'traceforge-locations-collect)
               (lambda (&rest args)
                 (setq collect-limit gc-cons-threshold)
                 (apply collect args)))
              ((symbol-function 'traceforge-locations-show)
               (lambda (result title _choose)
                 (setq show-limit gc-cons-threshold)
                 (funcall show result title (lambda (_) (setq choose-limit gc-cons-threshold))))))
      (tf-code-ask)
      (tf-code-reply raw)
      (should (= gc-cons-threshold threshold))
      (when show-limit (execute-kbd-macro [return]))
      (list collect-limit show-limit choose-limit))))

(ert-deftest tf-code-budget-multiple ()
  "整理多筆和開窗至少保留 8 MiB，確認選取時已恢復原設定。"
  (tf-code
    (let* ((low (* 1024 1024)) (limit (* 8 low))
           (seen (tf-code-budget (tf-code-two src peer) low)))
      (should (= (nth 0 seen) limit))
      (should (= (nth 1 seen) limit))
      (should (= (nth 2 seen) low)))))

(ert-deftest tf-code-budget-higher ()
  "使用者已設定較高的門檻時不降低。"
  (tf-code
    (let ((high (* 16 1024 1024)))
      (should (equal (tf-code-budget (tf-code-two src peer) high)
                     (list high high high))))))

(ert-deftest tf-code-budget-small ()
  "空回覆和單筆位置都不提高門檻。"
  (tf-code
    (tf-code-tips
      (let ((low (* 1024 1024)))
        (dolist (raw (list nil [] (tf-code-target peer) (vector (tf-code-target src))))
          (should (equal (tf-code-budget raw low) (list low nil nil))))))))

(ert-deftest tf-code-budget-error ()
  "解析或開窗時出錯，原來的回收門檻仍保留。"
  (tf-code
    (let ((gc-cons-threshold (* 1024 1024)) seen)
      (dolist (name '(traceforge-locations-collect traceforge-locations-show))
        (cl-letf (((symbol-function name)
                   (lambda (&rest _) (push name seen) (user-error "測試失敗路徑"))))
          (tf-code-ask)
          (tf-code-reply (tf-code-two src peer))
          (should (eq name (car seen)))
          (should (= gc-cons-threshold (* 1024 1024))))))))

(ert-deftest tf-code-multiple ()
  "多筆有效位置由使用者選取。按 Esc 不開啟檔案或新增歷史。"
  (tf-code
    (tf-code-ask)
    (tf-code-reply (tf-code-two src peer))
    (tf-code-list tf-code-choose)
    (execute-kbd-macro [escape])
    (tf-code-at src 1)
    (should-not traceforge-navigation--back)
    (should-not (get-file-buffer peer))))

(ert-deftest tf-code-duplicates ()
  "同一位置重複回傳視為唯一目標。"
  (tf-code
    (tf-code-ask)
    (tf-code-reply (tf-code-two peer (upcase peer)))
    (tf-code-at peer tf-code-start)))

(ert-deftest tf-code-partial ()
  "略過一筆時即使只剩自身，也須由使用者確認。"
  (tf-code
    (goto-char tf-code-start)
    (tf-code-ask)
    (tf-code-reply (vector (tf-code-target src) nil))
    (tf-code-list tf-code-choose)
    (with-current-buffer (window-buffer)
      (should (string-search "1 invalid result skipped" (buffer-string))))
    (execute-kbd-macro [return])
    (should (= 1 (length tf-code-requests)))
    (tf-code-at src tf-code-start)))

(ert-deftest tf-code-python-self ()
  "Python 在定義處改查用法，回覆含自身和一處呼叫時直接跳到呼叫。"
  (tf-code
    (let ((major-mode 'python-mode))
      (goto-char tf-code-start)
      (tf-code-ask)
      (tf-code-reply (tf-code-target src))
      (should (eq (cadar tf-code-requests) tf-code-reference))
      (tf-code-tips
        (tf-code-reply (vector (tf-code-target peer) (tf-code-target src)))
        (tf-code-at peer tf-code-start)
        (should (equal tip tf-code-usage-one))))))

(ert-deftest tf-code-self ()
  "同路徑忽略大小寫，以完整文件的 UTF-16 範圍及兩端辨認自身。"
  (tf-code
    (save-restriction
      (narrow-to-region (1- tf-code-start) (point-max))
      (cl-loop for n from tf-code-start to tf-code-end do
               (goto-char n)
               (tf-code-ask)
               (tf-code-reply (tf-code-target (upcase src)))
               (should (eq (cadar tf-code-requests) tf-code-reference))
               (should (= n (caar tf-code-requests)))
               (tf-code-tips
                 (redisplay t)
                 (tf-code-reply [])
                 (should (equal tip tf-code-usage-empty)))
               (tf-code-at src n)
               (should-not traceforge-navigation--back)))
    (goto-char (1+ tf-code-end))
    (tf-code-ask)
    (tf-code-reply (tf-code-target src))
    (tf-code-at src tf-code-start)))

(ert-deftest tf-code-self-choose ()
  "宣告改查用法，從清單選定再返回與前進，不多記一筆。"
  (tf-code
    (goto-char tf-code-start)
    (tf-code-ask)
    (tf-code-reply (tf-code-target src))
    (should (eq (cadar tf-code-requests) tf-code-reference))
    (tf-code-reply (vector (tf-code-target src 0) (tf-code-target sdk) (tf-code-target peer)))
    (tf-code-list "a😀中文z    2 usages    Project Files")
    (execute-kbd-macro [down return])
    (tf-code-at peer tf-code-start)
    (should (= 1 (length traceforge-navigation--back)))
    (execute-kbd-macro (kbd tf-code-back))
    (tf-code-at src tf-code-start)
    (execute-kbd-macro (kbd tf-code-forward))
    (tf-code-at peer tf-code-start)))

(ert-deftest tf-code-self-cancel ()
  "改查用法後 Esc 先取消用法，移動游標也會使回覆失效。"
  (tf-code
    (traceforge-find-mode 1)
    (traceforge-find-open)
    (traceforge-workbench-focus)
    (dolist (key '([escape] [right]))
      (goto-char tf-code-start)
      (tf-code-ask)
      (tf-code-reply (tf-code-target src))
      (should (eq (cadar tf-code-requests) tf-code-reference))
      (execute-kbd-macro key)
      (should-not (traceforge-lsp-query-active-p))
      (should traceforge-find--file)
      (tf-code-reply (tf-code-target peer))
      (should (eq (window-buffer) (get-file-buffer src))))
    (should (equal tf-code-cancelled '(4 2)))))

(ert-deftest tf-code-extra-keys ()
  "新動作都能以鍵盤送出要求，後者取代前者。"
  (tf-code
    (dotimes (i 3) (tf-code-send-extra i))
    (should (equal tf-code-cancelled '(2 1)))
    (tf-code-reply (tf-code-target peer) nil 1)
    (tf-code-at src 1)
    (tf-code-reply (tf-code-target sdk))
    (tf-code-at sdk tf-code-start)))

(ert-deftest tf-code-extra-menu ()
  "從 Edit 或 Navigate 啟動查詢，不把選單點擊當作正文點擊。"
  (tf-code
    (forward-char)
    (dotimes (i 3)
      (let ((row (tf-code-extra i)) (this-command #'traceforge-workbench-menu)
            (last-command-event (list 'mouse-1 (list (selected-frame) 'tab-bar '(1 . 1) 0))))
        (cl-letf (((symbol-function 'x-popup-menu)
                   (lambda (_ menu)
                     (tf-code-menu-path menu (if (equal (nth 5 row) "Edit")
                                                 (list "Edit" "Find Usages" (nth 6 row))
                                               (list (nth 5 row) (nth 6 row)))))))
          (traceforge-workbench-menu))
        (should (eq (cadar tf-code-requests) (nth 2 row)))
        (should (= 2 (caar tf-code-requests)))))))

(ert-deftest tf-code-extra-action ()
  "由動作搜尋用全名找到新動作並執行。"
  (tf-code
    (traceforge-search-mode 1)
    (dotimes (i 3)
      (let* ((row (tf-code-extra i)) (label (nth 4 row)) (home (selected-frame)))
        (execute-kbd-macro (kbd "C-S-a"))
        (should-not (eq home (selected-frame)))
        (erase-buffer)
        (insert label)
        (let ((until (+ (float-time) 5)))
          (while (and traceforge-search--timer (< (float-time) until))
            (read-event nil nil 0.02))
          (should-not traceforge-search--timer))
        (with-current-buffer traceforge-search--results
          (should (string-search label (buffer-string))))
        (execute-kbd-macro [return])
        (should (eq home (selected-frame)))
        (should (eq (cadar tf-code-requests) (nth 2 row)))
        (execute-kbd-macro [escape])))))

(ert-deftest tf-code-extra-mouse ()
  "預設實作與型別手勢、自訂用法手勢都只在首次放開時查詢。"
  (tf-code
    (traceforge-actions-copy tf-code-profile)
    (dolist (pair '((1 C-M-down-mouse-1 C-M-mouse-1 C-M-double-mouse-1 C-M-drag-mouse-1)
                    (2 C-S-down-mouse-1 C-S-mouse-1 C-S-double-mouse-1 C-S-drag-mouse-1)
                    (0 S-down-mouse-1 S-mouse-1 S-double-mouse-1 S-drag-mouse-1)))
      (let ((row (tf-code-extra (car pair))) (pos (posn-at-point tf-code-start)))
        (when (zerop (car pair)) (traceforge-actions-bind (car row) '("S-<mouse-1>")))
        (goto-char (point-min))
        (tf-code-click (nth 1 pair) pos)
        (should-not tf-code-requests)
        (tf-code-click (nth 2 pair) pos)
        (should (= tf-code-start (caar tf-code-requests)))
        (should (eq (cadar tf-code-requests) (nth 2 row)))
        (execute-kbd-macro (vector (list (nth 3 pair) pos 2)))
        (execute-kbd-macro (vector (list (nth 4 pair) pos (posn-at-point 1))))
        (should (= 1 (length tf-code-requests)))
        (execute-kbd-macro [escape])
        (setq tf-code-requests nil)))))

(ert-deftest tf-code-extra-targets ()
  "非用法查詢保留專案外位置，多筆清單可選擇，唯一實作直接跳轉。"
  (tf-code
    (dolist (pair '((1 "Choose Implementation of main (2 found)") (2 "Choose Type Declaration")))
      (tf-code-send-extra (car pair))
      (tf-code-reply (tf-code-two peer sdk))
      (tf-code-list (cadr pair))
      (execute-kbd-macro [down return])
      (tf-code-at sdk tf-code-start)
      (execute-kbd-macro (kbd tf-code-back))
      (tf-code-at src 1))
    (tf-code-send-extra 1)
    (tf-code-reply (tf-code-target peer))
    (tf-code-at peer tf-code-start)))

(ert-deftest tf-code-extra-empty ()
  "各動作的無結果提示出現在原處。"
  (tf-code
    (tf-code-tips
      (let ((labels (list tf-code-usage-empty "No implementations found" tf-code-hint)))
        (dotimes (i 3)
          (tf-code-send-extra i)
          (tf-code-reply [])
          (should (equal tip (nth i labels)))
          (should (equal tip-file src))
          (tf-code-at src 1))))))

(ert-deftest tf-code-only-usage ()
  "唯一用法依專案篩選和去重後判斷，在目標顯示提示。"
  (tf-code
    (tf-code-tips
      (tf-code-send-extra 0)
      (tf-code-reply (vector (tf-code-target sdk) (tf-code-target peer) (tf-code-target (upcase peer))))
      (tf-code-at peer tf-code-start)
      (should (equal tip tf-code-usage-one))
      (should (equal tip-file peer)))))

(ert-deftest tf-code-incomplete ()
  "五百筆之外無法推斷唯一或沒有用法，無效項也不可忽略。"
  (tf-code
    (tf-code-tips
      (let ((data (make-vector 501 (tf-code-target sdk))))
        (aset data 500 (tf-code-target peer))
        (tf-code-send-extra 0)
        (tf-code-reply data)
        (should (equal tip tf-code-incomplete))
        (aset data 0 (tf-code-target peer))
        (tf-code-send-extra 0)
        (tf-code-reply data)
        (tf-code-list (concat "main    " tf-code-shown "    Project Files"))
        (execute-kbd-macro [escape])
        (tf-code-send-extra 1)
        (tf-code-reply (vector (tf-code-target peer) nil))
        (tf-code-list (concat "Choose Implementation of main (" tf-code-shown ")"))
        (execute-kbd-macro [escape])
        (tf-code-at src 1)))))

(ert-deftest tf-code-extra-no-symbol ()
  "找不到符號時仍能顯示清單，標題略去名稱。"
  (tf-code
    (cl-letf (((symbol-function 'thing-at-point) (lambda (&rest _) nil)))
      (dotimes (i 2)
        (tf-code-send-extra i)
        (tf-code-reply (tf-code-two src peer))
        (tf-code-list (nth i '("Usages    2 usages    Project Files" "Choose Implementation (2 found)")))
        (execute-kbd-macro [escape])))))

(ert-deftest tf-code-extra-reason ()
  "安全預覽、停用、準備中和服務錯誤都保留原因，沒有送出不合法的要求。"
  (tf-code
    (tf-code-extra 0)
    (dolist (reason (list nil "語言服務自動啟動已停用" tf-code-missing))
      (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () reason))
                ((symbol-function 'traceforge-lsp-server) (lambda () reason)))
        (dolist (id (cons tf-code-id (mapcar #'car tf-code-extras)))
          (message nil)
          (traceforge-actions-execute id)
          (should (equal (current-message) (or reason "工作台尚未信任此專案")))
          (should-not tf-code-requests))))
    (dotimes (i 3)
      (let ((text "cannot find type %s 50%"))
        (tf-code-send-extra i)
        (tf-code-reply (list :code 0 :message text) t)
        (should (equal (current-message) text))))))

(ert-deftest tf-code-extra-shortcuts ()
  "三項新動作都能改鍵，儲存再載入後仍可派送。"
  (tf-code
    (traceforge-actions-copy tf-code-profile)
    (let ((keys '("C-k u" "C-k i" "C-k t")))
      (dotimes (i 3)
        (traceforge-actions-bind (car (tf-code-extra i)) (list (nth i keys))))
      (traceforge-settings--save (traceforge-settings--file)
                                 (traceforge-settings--preference-bytes (traceforge-actions-snapshot) []))
      (traceforge-actions-restore saved)
      (traceforge-settings-load)
      (dotimes (i 3)
        (execute-kbd-macro (kbd (nth i keys)))
        (should (eq (cadar tf-code-requests) (nth 2 (nth i tf-code-extras))))))))

(ert-deftest tf-code-extra-conflicts ()
  "舊方案占用任何一個新鍵位時保留原檔，指出動作衝突。"
  (tf-code-workspace
    (dolist (row tf-code-extras)
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind "EditorDuplicate" (nth 3 row))
      (let ((path (traceforge-settings--file))
            (raw (traceforge-settings--preference-bytes (traceforge-actions-snapshot) [])))
        (traceforge-settings--save path raw)
        (traceforge-actions-restore saved)
        (traceforge-code-mode 1)
        (let ((err (should-error (traceforge-settings-load) :type 'user-error)))
          (should (string-search (car row) (error-message-string err))))
        (should (equal raw (traceforge-settings--raw path)))
        (traceforge-code-mode -1)
        (should (equal saved (traceforge-actions-snapshot)))))))

(ert-deftest tf-code-list-stop ()
  "停用、信任撤銷、關閉工作台都收起清單，不額外跳轉。"
  (dolist (action '(disable revoke stop))
    (tf-code
      (let ((traceforge-trust-ui-session-hook nil))
        (tf-code-send-extra 0)
        (tf-code-reply (tf-code-two src peer))
        (let ((child (selected-frame)))
          (should (frame-parent child))
          (pcase action
            ('disable (traceforge-code-mode -1))
            ('revoke (cl-letf (((symbol-function 'traceforge-trust-ui-session) #'ignore))
                       (run-hooks 'traceforge-trust-ui-session-hook)))
            ('stop (traceforge-workbench-stop)))
          (should-not (frame-live-p child))
          (should-not (get-file-buffer peer)))))))

(ert-deftest tf-code-list-stale ()
  "確認時檔案已刪除或行號失效，清單關閉並沿用導覽錯誤。"
  (tf-code
    (dolist (missing '(t nil))
      (tf-code-send-extra 0)
      (tf-code-reply (tf-code-two peer src))
      (let ((child (selected-frame)))
        (should (frame-parent child))
        (if missing (delete-file peer) (with-temp-file peer (insert "short")))
        (message nil)
        (with-current-buffer (window-buffer)
          (call-interactively (key-binding [return])))
        (should-not (frame-live-p child))
        (should (string-search (if missing "無法開啟檔案" "目標行不存在") (current-message)))))))

(ert-deftest tf-code-empty ()
  "沒有結果時提示出現在游標上方，不搶走下一次輸入。"
  (tf-code
    (let ((window (selected-window)) (before (copy-sequence (default-value 'pre-command-hook)))
          text params hidden)
      (cl-letf (((symbol-function 'x-show-tip)
                 (lambda (msg _frame style &rest _)
                   (setq text msg params style)))
                ((symbol-function 'x-hide-tip) (lambda () (setq hidden t))))
        (tf-code-ask)
        (redisplay t)
        (setq hidden nil)
        (tf-code-reply [])
        (should (equal text tf-code-hint))
        (should (<= (alist-get 'bottom params) (cadr (window-absolute-body-pixel-edges))))
        (should (eq (selected-window) window))
        (should-not hidden)
        (execute-kbd-macro "x")
        (should hidden)
        (should (equal (buffer-string) (concat "x" tf-code-text)))
        (should (equal before (default-value 'pre-command-hook)))))))

(ert-deftest tf-code-hide ()
  "停用時關閉尚未消失的提示。"
  (tf-code
    (let (shown hidden)
      (cl-letf (((symbol-function 'x-show-tip) (lambda (&rest _) (setq shown t)))
                ((symbol-function 'x-hide-tip) (lambda () (setq hidden t))))
        (tf-code-ask)
        (redisplay t)
        (tf-code-reply nil)
        (should shown)
        (setq hidden nil)
        (traceforge-code-mode -1)
        (should hidden)))))

(ert-deftest tf-code-fallback ()
  "游標不可見或系統提示顯示失敗時仍可讀到訊息。"
  (tf-code
    (cl-letf (((symbol-function 'posn-at-point) (lambda (&rest _) nil)))
      (should (equal tf-code-hint (tf-code-message nil))))
    (cl-letf (((symbol-function 'x-show-tip) (lambda (&rest _) (error "顯示失敗"))))
      (should (equal tf-code-hint (tf-code-message []))))))

(require 'traceforge-find-window)

(defconst tf-code-full-id "FindUsages" "在工具窗查用法。")
(defconst tf-code-full-key "M-<f7>" "完整查詢的預設鍵。")
(defconst tf-code-full-label "Find Usages" "完整查詢的標籤。")
(defconst tf-code-full-title "Usages of 'main' in Project Files" "測試用法標題。")

(defmacro tf-code-full (&rest body)
  "開啟與程式導覽共用的 Find 工具窗功能，並執行 BODY。"
  (declare (indent 0))
  `(tf-code
     (traceforge-find-window-mode 1)
     (unwind-protect (progn ,@body)
       (traceforge-find-window-mode -1))))

(defun tf-code-full-ask ()
  "從目前位置用 Alt+F7 送出用法查詢。"
  (let ((before (length tf-code-requests)))
    (execute-kbd-macro (kbd tf-code-full-key))
    (should (= (1+ before) (length tf-code-requests)))
    (should (eq (cadar tf-code-requests) tf-code-reference))
    (should-not (traceforge-find-window-external-p))))

(defun tf-code-full-show (response)
  "送入 RESPONSE，等到工具窗完成建樹。"
  (tf-code-reply response)
  (let ((deadline (+ (float-time) 5)))
    (while (and (traceforge-find-window-external-p) (< (float-time) deadline)) (sleep-for 0.01)))
  (should-not (traceforge-find-window-external-p))
  (redisplay t)
  (set-buffer (window-buffer (selected-window)))
  (should (eq (current-buffer) traceforge-find-window--tree)))

(ert-deftest tf-code-full-keys ()
  "編輯區的 Alt+F7 支援改鍵、衝突檢查、解綁、還原和停用。"
  (tf-code-full
    (let ((other "<f9>"))
      (should (eq (cdr (assoc tf-code-full-id (traceforge-actions-catalog))) 'editor))
      (should (equal (list tf-code-full-key) (traceforge-actions-keys tf-code-full-id)))
      (traceforge-actions-copy tf-code-profile)
      (should-error (traceforge-actions-bind tf-code-full-id tf-code-keys) :type 'user-error)
      (traceforge-actions-bind tf-code-full-id (list other))
      (execute-kbd-macro (kbd other))
      (should (eq tf-code-reference (cadar tf-code-requests)))
      (execute-kbd-macro [escape])
      (traceforge-actions-bind tf-code-full-id nil)
      (should-not (traceforge-actions-keys tf-code-full-id))
      (traceforge-actions-reset tf-code-full-id)
      (tf-code-full-ask)
      (traceforge-code-mode -1)
      (should-not (traceforge-lsp-query-active-p))
      (should-not (assoc tf-code-full-id (traceforge-actions-catalog))))))

(ert-deftest tf-code-full-conflict ()
  "完整查詢的鍵位被占用時，不留下部分註冊的導覽動作。"
  (tf-code-workspace
    (let ((occupied "Test.Occupied"))
      (traceforge-actions-register occupied #'ignore (list :context 'editor :keys (list tf-code-full-key)))
      (unwind-protect
          (let ((before (traceforge-actions-catalog)))
            (should-error (traceforge-code-mode 1) :type 'user-error)
            (should-not traceforge-code-mode)
            (should (equal before (traceforge-actions-catalog))))
        (traceforge-actions-unregister occupied)))))

(ert-deftest tf-code-full-one ()
  "一筆也開樹，位置以 UTF-16 換算，按 Enter 和返回時保留工具窗。"
  (tf-code-full
    (forward-char 1)
    (tf-code-full-ask)
    (tf-code-full-show (vector (tf-code-target peer) (tf-code-target sdk)))
    (should (string-search tf-code-full-title (buffer-string)))
    (should (string-search "1 result" (buffer-string)))
    (should (string-search "a😀中文z" (buffer-string)))
    (execute-kbd-macro [return])
    (tf-code-at peer tf-code-start)
    (should (get-buffer-window traceforge-find-window--tree))
    (execute-kbd-macro (kbd tf-code-back))
    (tf-code-at src 2)))

(ert-deftest tf-code-full-rerun ()
  "修改別行後可從另一分頁回到原符號重查，確定空結果時更新為零筆。"
  (tf-code-full
    (forward-char 1)
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (goto-char (point-min))
    (insert "new\n")
    (goto-char (point-max))
    (traceforge-workbench-open peer)
    (execute-kbd-macro (kbd "M-3"))
    (execute-kbd-macro [C-f5])
    (tf-code-at src 6)
    (should (= 6 (caar tf-code-requests)))
    (should (= 2 (length tf-code-requests)))
    (tf-code-full-show [])
    (should (string-search "0 results" (buffer-string)))))

(ert-deftest tf-code-full-return ()
  "在同一分頁移動後重查，返回鍵能回到重查前的編輯位置。"
  (tf-code-full
    (forward-char 1)
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (goto-char (point-max))
    (forward-line -1)
    (let ((before (point)))
      (execute-kbd-macro (kbd "M-3"))
      (execute-kbd-macro [C-f5])
      (tf-code-at src 2)
      (tf-code-full-show (tf-code-target peer))
      (execute-kbd-macro (kbd tf-code-back))
      (tf-code-at src before))))

(ert-deftest tf-code-full-end ()
  "從符號結尾查用法，在尾端補上引數後仍在原欄重查。"
  (tf-code-full
    (end-of-line)
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (insert "(x)")
    (execute-kbd-macro (kbd "M-3"))
    (execute-kbd-macro [C-f5])
    (tf-code-at src 5)
    (should (= 2 (length tf-code-requests)))
    (should (= 5 (caar tf-code-requests)))))

(ert-deftest tf-code-full-identical ()
  "在原位置重查不記錄移動，從其他分頁重查只記一次。"
  (tf-code-full
    (forward-char 1)
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (let ((count (length traceforge-navigation--back)))
      (execute-kbd-macro [C-f5])
      (tf-code-at src 2)
      (should (= count (length traceforge-navigation--back))))
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (traceforge-workbench-open peer)
    (execute-kbd-macro (kbd "M-3"))
    (let ((count (length traceforge-navigation--back)))
      (execute-kbd-macro [C-f5])
      (tf-code-at src 2)
      (should (= (1+ count) (length traceforge-navigation--back))))))

(ert-deftest tf-code-full-extend ()
  "從符號尾端查詢，延長名稱時須重新選擇符號。"
  (tf-code-full
    (end-of-line)
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (insert "More")
    (execute-kbd-macro (kbd "M-3"))
    (should-error (call-interactively (key-binding [C-f5])) :type 'user-error)
    (should (= 1 (length tf-code-requests)))))

(ert-deftest tf-code-full-prefix ()
  "從符號開頭查詢，插入前置文字與空格後標記跟著符號移動。"
  (tf-code-full
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (execute-kbd-macro [escape])
    (insert "func ")
    (execute-kbd-macro (kbd "M-3"))
    (execute-kbd-macro [C-f5])
    (tf-code-at src 6)
    (should (= 6 (caar tf-code-requests)))))

(ert-deftest tf-code-full-rerun-stale ()
  "符號改名、分頁改檔名或已關閉時不移動焦點或誤查。"
  (tf-code-full
    (let ((doc (current-buffer)))
      (forward-char 1)
      (tf-code-full-ask)
      (tf-code-full-show (tf-code-target peer))
      (let ((focus (selected-window)) (key (key-binding [C-f5])))
        (should (commandp key))
        (with-current-buffer doc (insert "x"))
        (should-error (call-interactively key) :type 'user-error)
        (should (eq focus (selected-window)))
        (with-current-buffer doc
          (delete-char -1)
          (set-buffer-modified-p nil)
          (setq buffer-file-name peer))
        (should-error (call-interactively key) :type 'user-error)
        (with-current-buffer doc (setq buffer-file-name src))
        (traceforge-workbench-close doc)
        (select-window focus)
        (should-error (call-interactively key) :type 'user-error)
        (should (eq focus (selected-window)))
        (should (= 1 (length tf-code-requests)))))))

(ert-deftest tf-code-full-cancel ()
  "Esc 或關窗能中止等待，移動游標使回覆過期，建樹中也可取消。"
  (tf-code-full
    (tf-code-full-ask)
    (execute-kbd-macro [escape])
    (should-not (traceforge-lsp-query-active-p))
    (tf-code-full-ask)
    (traceforge-find-window-close)
    (should-not (traceforge-lsp-query-active-p))
    (tf-code-full-ask)
    (forward-char 1)
    (tf-code-reply (tf-code-target peer))
    (should-not (traceforge-find-window-external-p))
    (tf-code-full-ask)
    (tf-code-reply (make-vector 10000 (tf-code-target peer)))
    (should (traceforge-find-window-external-p))
    (execute-kbd-macro [escape])
    (should-not (traceforge-find-window-external-p))
    (execute-kbd-macro "x")
    (should (string-prefix-p "mx" (buffer-string)))
    (should-not traceforge-find-window--tree)))

(ert-deftest tf-code-full-coexist ()
  "Ctrl+B 不取消既有用法處理，編輯區 Esc 可同時取消兩者。"
  (tf-code-full
    (tf-code-full-ask)
    (tf-code-reply (make-vector 10000 (tf-code-target peer)))
    (tf-code-ask)
    (should (traceforge-find-window-external-p))
    (should (traceforge-lsp-query-active-p))
    (execute-kbd-macro [escape])
    (should-not (traceforge-find-window-external-p))
    (should-not (traceforge-lsp-query-active-p))
    (tf-code-ask)
    (traceforge-find-window-close)
    (should (traceforge-lsp-query-active-p))))

(ert-deftest tf-code-full-trust ()
  "撤銷信任時移除結果與預覽，未信任時不送出查詢。"
  (tf-code-full
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (let ((tree (current-buffer)) (preview traceforge-find-window--preview))
      (cl-letf (((symbol-function 'traceforge-trust-ui-session) #'ignore))
        (run-hooks 'traceforge-trust-ui-session-hook)
        (should-not (buffer-live-p tree))
        (should-not (buffer-live-p preview))
        (tf-code-at src 1)
        (execute-kbd-macro (kbd tf-code-full-key))
        (should (= 1 (length tf-code-requests)))))))

(ert-deftest tf-code-full-error ()
  "服務未就緒和服務錯誤顯示原因，首次完整零筆保留舊結果。"
  (tf-code-full
    (tf-code-full-ask)
    (tf-code-full-show (tf-code-target peer))
    (let ((tree (current-buffer)))
      (execute-kbd-macro [escape])
      (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing)))
        (call-interactively (key-binding (kbd tf-code-full-key)))
        (should (equal tf-code-missing (current-message))))
      (tf-code-full-ask)
      (tf-code-reply '(:message "服務拒絕") t)
      (should (equal "服務拒絕" (current-message)))
      (tf-code-full-ask)
      (tf-code-reply [])
      (let ((deadline (+ (float-time) 4)))
        (while (and (traceforge-find-window-external-p) (< (float-time) deadline)) (sleep-for 0.01)))
      (should (eq traceforge-find-window--tree tree))
      (should (string-search tf-code-usage-empty (current-message))))))

(ert-deftest tf-code-full-menu ()
  "從主選單第三層及動作搜尋都可對目前的游標查詢。"
  (tf-code-full
    (forward-char 1)
    (cl-letf (((symbol-function 'x-popup-menu)
               (lambda (_ menu) (tf-code-menu-path menu (list "Edit" tf-code-full-label tf-code-full-label)))))
      (traceforge-workbench-menu))
    (should (= (caar tf-code-requests) 2))
    (execute-kbd-macro [escape])
    (traceforge-search-mode 1)
    (execute-kbd-macro (kbd "C-S-a"))
    (erase-buffer)
    (insert tf-code-full-label)
    (let ((until (+ (float-time) 5)))
      (while (and traceforge-search--timer (< (float-time) until)) (read-event nil nil 0.02))
      (should-not traceforge-search--timer))
    (execute-kbd-macro [return])
    (should (= (length tf-code-requests) 2))
    (should (= 2 (caar tf-code-requests)))
    (should (eq tf-code-reference (cadar tf-code-requests)))))

(defconst tf-code-problem-actions
  '(("GotoNextError" "<f2>" traceforge-code-next-error)
    ("GotoPreviousError" "S-<f2>" traceforge-code-previous-error)
    ("ShowErrorDescription" "C-<f1>" traceforge-code-error-description))
  "錯誤導覽預設鍵與直接執行的命令。")

(ert-deftest tf-code-problem-bindings ()
  "編輯區直接按 F2 不等後續按鍵，可解除、重綁或停用。"
  (tf-code-workspace
    (let ((native (key-binding [f2])))
      (traceforge-code-mode 1)
      (traceforge-actions-copy tf-code-profile)
      (pcase-dolist (`(,id ,key ,command) tf-code-problem-actions)
        (should (eq 'editor (cdr (assoc id (traceforge-actions-catalog)))))
        (should (equal (traceforge-actions-keys id) (list key)))
        (should (eq (key-binding (kbd key)) command))
        (traceforge-actions-bind id nil)
        (should-not (eq (key-binding (kbd key)) command))
        (traceforge-actions-bind id '("C-k C-j"))
        (should (eq (key-binding (kbd "C-k C-j")) command))
        (traceforge-actions-reset id))
      (traceforge-code-mode -1)
      (should (eq (key-binding [f2]) native))
      (dolist (entry tf-code-problem-actions)
        (should-not (assoc (car entry) (traceforge-actions-catalog)))
        (should-error (call-interactively (nth 2 entry)) :type 'user-error)))))

(ert-deftest tf-code-problem-conflict ()
  "保留舊方案並說明新預設鍵與既有動作的衝突。"
  (dolist (row tf-code-problem-actions)
    (tf-code-workspace
      (traceforge-actions-copy tf-code-profile)
      (traceforge-actions-bind "EditorDuplicate" (list (cadr row)))
      (let* ((path (traceforge-settings--file))
             (raw (traceforge-settings--preference-bytes (traceforge-actions-snapshot) [])))
        (traceforge-settings--save path raw)
        (traceforge-actions-restore saved)
        (traceforge-code-mode 1)
        (let ((err (should-error (traceforge-settings-load) :type 'user-error)))
          (dolist (id (list (car row) tf-code-profile "EditorDuplicate"))
            (should (string-search id (error-message-string err)))))
        (should (equal raw (traceforge-settings--raw path)))
        (should (equal saved (traceforge-actions-snapshot)))))))

(defvar-local tf-code-reporter nil "目前分頁 Flymake 提供的回報入口。")

(defun tf-code-backend (report &rest _)
  "保留 REPORT 供測試主動交付資料。"
  (setq tf-code-reporter report))

(defun tf-code-report (&rest rows)
  "在目前緩衝區交付 ROWS 各項的位置、等級和訊息。"
  (funcall tf-code-reporter
           (mapcar (lambda (row) (apply #'flymake-make-diagnostic (current-buffer) row)) rows)
           :region (cons (point-min) (point-max)))
  (should (memq #'tf-code-backend (flymake-reporting-backends))))

(defmacro tf-code-problems (&rest body)
  "在有八行的分頁啟動 Flymake，以測試後端執行 BODY。"
  (declare (indent 0))
  `(tf-code
     (erase-buffer)
     (insert "aa\nbb\ncc\ndd\nee\nff\ngg\nhh\n")
     (undo-boundary)
     (goto-char 1)
     (setq-local flymake-diagnostic-functions '(tf-code-backend)
                 flymake-no-changes-timeout nil
                 flymake-start-on-flymake-mode nil)
     (flymake-mode 1)
     (flymake-start)
     (should (functionp tf-code-reporter))
     (redisplay t)
     (tf-code-tips ,@body)))

(defconst tf-code-tool-id "ActivateProblemsViewToolWindow" "Problems 的全域動作。")
(defconst tf-code-tool-key "M-6" "目前問題工具窗的預設鍵位。")

(ert-deftest tf-code-tool-bindings ()
  "啟用即顯示入口，鍵位可改綁與移除，不提早載入工具。"
  (tf-code
    (should tf-code-tools-lazy)
    (traceforge-code-mode 1)
    (should (eq 'global (cdr (assoc tf-code-tool-id (traceforge-actions-catalog)))))
    (should (equal (assoc "Problems" (traceforge-workbench-tools)) (cons "Problems" tf-code-tool-id)))
    (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
      (traceforge-actions-select profile)
      (should (equal (traceforge-actions-keys tf-code-tool-id) (list tf-code-tool-key)))
      (should (eq (key-binding (kbd tf-code-tool-key)) #'traceforge-code-problems)))
    (traceforge-actions-copy tf-code-profile)
    (traceforge-actions-bind tf-code-tool-id '("C-6"))
    (should (eq (key-binding (kbd "C-6")) #'traceforge-code-problems))
    (traceforge-actions-bind tf-code-tool-id nil)
    (should-not (traceforge-actions-keys tf-code-tool-id))
    (traceforge-code-mode -1)
    (should-not (assoc "Problems" (traceforge-workbench-tools)))
    (should-not (assoc tf-code-tool-id (traceforge-actions-catalog)))
    (should-not (featurep 'traceforge-problems))))

(ert-deftest tf-code-tool-conflict ()
  "同名動作既有的下方工具不可被撤回。"
  (tf-code-workspace
    (traceforge-actions-register tf-code-tool-id #'ignore nil)
    (unwind-protect
        (progn
          (traceforge-workbench-register-bottom tf-code-tool-id "外部" "!")
          (should-error (traceforge-code-mode 1) :type 'user-error)
          (should (assoc "外部" (traceforge-workbench-tools)))
          (should-not traceforge-navigation-mode))
      (traceforge-workbench-unregister-bottom tf-code-tool-id)
      (traceforge-actions-unregister tf-code-tool-id))))

(ert-deftest tf-code-tool-dispatch ()
  "首次按鍵才從指定目錄載入，提供目前分頁的狀態函式，停止時收回。"
  (tf-code-problems
    (let* ((traceforge-lsp-directory base) (count 0) state stopped
           (expected (expand-file-name "traceforge-problems.el" base)))
      (should-not (featurep 'traceforge-problems))
      (unwind-protect
          (cl-letf* ((loader (symbol-function 'load))
                     ((symbol-function 'load)
                      (lambda (path &rest args)
                        (if (not (equal path expected)) (apply loader path args)
                          (cl-incf count) (provide 'traceforge-problems))))
                     ((symbol-function 'traceforge-problems-toggle)
                      (lambda (id reader) (should (equal id tf-code-tool-id)) (setq state reader)))
                     ((symbol-function 'traceforge-problems-stop) (lambda () (setq stopped t))))
            (execute-kbd-macro (kbd tf-code-tool-key))
            (traceforge-actions-execute tf-code-tool-id)
            (should (= count 1))
            (should (eq (funcall state) 'waiting))
            (tf-code-report)
            (should (eq (funcall state) 'reported))
            (setq-local flymake-diagnostic-functions nil)
            (should (equal (funcall state) "沒有可用的錯誤檢查結果"))
            (flymake-mode -1)
            (should (equal (funcall state) "未啟用錯誤檢查"))
            (dolist (reason '("未信任" "已斷線" "不支援此文件"))
              (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () reason)))
                (should (equal reason (funcall state)))))
            (should-not tf-code-requests)
            (traceforge-code-mode -1)
            (should stopped))
        (setq features (delq 'traceforge-problems features))))))

(ert-deftest tf-code-problem-priority ()
  "只走最高等級，反向也環繞，不改動文件或原先的環繞設定。"
  (tf-code-problems
    (tf-code-report '(4 6 eglot-warning "警告") '(10 12 eglot-error "A")
                    '(22 24 :error "B") '(16 18 :note "提示"))
    (let ((flymake-wrap-around nil) (undo buffer-undo-list)
          (tick (buffer-chars-modified-tick)) (dirty (buffer-modified-p)))
      (dolist (where '(10 22 10))
        (execute-kbd-macro [f2])
        (should (= where (point)))
        (should (equal tip (if (= 10 where) "A" "B"))))
      (execute-kbd-macro [S-f2])
      (should (= (point) 22))
      (should (equal tip "B"))
      (tf-code-report '(4 6 :warning "警告") '(16 18 :note "提示"))
      (execute-kbd-macro [f2])
      (should (= (point) 4))
      (tf-code-report '(16 18 eglot-note "提示"))
      (execute-kbd-macro [S-f2])
      (should (= (point) 16))
      (should-not flymake-wrap-around)
      (should (eq undo buffer-undo-list))
      (should (= tick (buffer-chars-modified-tick)))
      (should (eq dirty (buffer-modified-p)))
      (should-not tf-code-requests))))

(ert-deftest tf-code-problem-history ()
  "實際移動才取消選取並記錄歷史，原地按鍵仍顯示說明。"
  (tf-code-problems
    (tf-code-report '(10 12 :error "A") '(4 6 :warning "B"))
    (push-mark 6 t t)
    (execute-kbd-macro [f2])
    (should (= (point) 10))
    (should-not mark-active)
    (should (= (length traceforge-navigation--back) 1))
    (push-mark 12 t t)
    (setq tip nil)
    (execute-kbd-macro [S-f2])
    (should (equal tip "A"))
    (should (and mark-active (= (point) 10) (= (mark) 12)))
    (should (= (length traceforge-navigation--back) 1))
    (execute-kbd-macro (kbd tf-code-back))
    (should (= (point) 1))
    (execute-kbd-macro (kbd tf-code-forward))
    (should (= (point) 10))))

(ert-deftest tf-code-problem-overlap ()
  "同起點多筆說明依嚴重度去重，包含結尾，下一次巡覽略過相同起點。"
  (tf-code-problems
    (tf-code-report '(10 12 :warning "警告") '(10 12 :error ("origin" "E" "錯誤"))
                    '(10 12 :note "錯誤") '(16 18 :error "另一筆"))
    (execute-kbd-macro [f2])
    (should (equal tip "錯誤\n警告"))
    (goto-char 12)
    (push-mark 4 t t)
    (setq tip nil)
    (execute-kbd-macro [C-f1])
    (should (equal tip "錯誤\n警告"))
    (should (and mark-active (= (point) 12) (= (mark) 4)))
    (goto-char 10)
    (execute-kbd-macro [f2])
    (should (equal tip "另一筆"))
    (should (= (point) 16))))

(ert-deftest tf-code-problem-inactive ()
  "未啟用檢查時顯示原因，不啟動任何服務。"
  (tf-code
    (should-not (bound-and-true-p flymake-mode))
    (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () tf-code-missing)))
      (dolist (row tf-code-problem-actions)
        (call-interactively (nth 2 row))
        (should (equal tf-code-missing (current-message)))))
    (call-interactively #'traceforge-code-next-error)
    (should (equal (current-message) "未啟用錯誤檢查"))
    (should-not (bound-and-true-p flymake-mode))
    (should-not tf-code-requests)))

(ert-deftest tf-code-problem-states ()
  "等待回報、空結果與游標沒有命中各有提示，保留選取與歷史。"
  (tf-code-problems
    (should-not (flymake-reporting-backends))
    (push-mark 3 t t)
    (execute-kbd-macro [f2])
    (should (equal tip "Error analysis is in progress"))
    (tf-code-report)
    (execute-kbd-macro [S-f2])
    (should (equal tip "No errors found in this file"))
    (tf-code-report '(10 12 :error "問題"))
    (execute-kbd-macro [C-f1])
    (should (equal tip "游標位置沒有問題"))
    (should (and mark-active (= 3 (mark)) (= (point) 1)))
    (should-not traceforge-navigation--back)))

(ert-deftest tf-code-problem-local ()
  "縮限內只走目前可見的等級，不需有效連線。"
  (tf-code-problems
    (tf-code-report '(1 3 :error "外部") '(10 12 :warning "內部"))
    (narrow-to-region 4 15)
    (set-window-start (selected-window) (point-min))
    (redisplay t)
    (goto-char 4)
    (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () (ert-fail "不需查詢服務"))))
      (execute-kbd-macro [S-f2])
      (should (= (point) 10))
      (should (equal tip "內部"))
      (should (= (point-min) 4))
      (should (= (point-max) 15)))))

(ert-deftest tf-code-problem-edited ()
  "新回報到達前，使用跟著文字移動的診斷位置與結尾。"
  (tf-code-problems
    (tf-code-report '(10 12 :error "原說明"))
    (insert "more\n")
    (execute-kbd-macro [f2])
    (should (= (point) 15))
    (should (equal tip "原說明"))
    (goto-char 17)
    (setq tip nil)
    (execute-kbd-macro [C-f1])
    (should (equal tip "原說明"))))

(ert-deftest tf-code-problem-tooltip ()
  "首行過長或多行說明放在下方，下一次操作收起。"
  (tf-code-problems
    (let ((long (concat "錯誤😀 50% %s\n" (make-string 2400 ?中)))
          style seconds hidden)
      (tf-code-report (list 1 3 :error (propertize long 'face 'error)))
      (cl-letf (((symbol-function 'x-show-tip)
                 (lambda (msg _frame params duration &rest _)
                   (setq tip msg style params seconds duration)))
                ((symbol-function 'x-hide-tip) (lambda () (setq hidden t)))
                ((symbol-function 'frame-monitor-attributes)
                 (lambda (&rest _) '((workarea 0 0 3840 2160) (geometry 0 0 3840 2160))))
                ((symbol-function 'window-absolute-body-pixel-edges)
                 (lambda (&rest _) '(100 80 3100 1800))))
        (execute-kbd-macro [C-f1])
        (should (= 30 seconds))
        (should (>= (alist-get 'top style) 80))
        (should (string-prefix-p "錯誤😀 50% %s\n" tip))
        (should-not (text-properties-at 0 tip))
        (should (string-suffix-p "…" tip))
        (let ((lines (split-string tip "\n")))
          (should (<= 2 (length lines) 10))
          (dolist (line lines) (should (<= (string-width line) 100))))
        (setq hidden nil)
        (execute-kbd-macro [right])
        (should hidden)))))

(ert-deftest tf-code-problem-native-width ()
  "系統提示寬度足以放下 100 欄，避免 10 行再折成 20 行，且不改變個人設定。"
  (tf-code-problems
    (let ((x-max-tooltip-size '(80 . 40)) size)
      (tf-code-report (list 1 3 :error (make-string 1100 ?a)))
      (cl-letf (((symbol-function 'x-show-tip)
                 (lambda (msg &rest _) (setq tip msg size x-max-tooltip-size))))
        (execute-kbd-macro [C-f1])
        (should (= 10 (length (split-string tip "\n"))))
        (should (> (car size) 100))
        (should (>= (cdr size) 10))
        (should (equal x-max-tooltip-size '(80 . 40)))))))

(ert-deftest tf-code-problem-fallback ()
  "找不到螢幕座標時以訊息區呈現原文百分號。"
  (tf-code-problems
    (tf-code-report '(1 3 :error "格式 80% %s 😀"))
    (cl-letf (((symbol-function 'posn-at-point) (lambda (&rest _) nil)))
      (call-interactively #'traceforge-code-error-description)
      (should (equal (current-message) "格式 80% %s 😀")))))

(ert-deftest tf-code-problem-menu ()
  "透過原生選單巡覽雙向問題。"
  (tf-code-problems
    (tf-code-report '(10 12 :error "一") '(16 18 :error "二"))
    (dolist (entry '(("Previous Highlighted Error" 16) ("Next Highlighted Error" 10)))
      (let ((this-command #'traceforge-workbench-menu) (last-command-event ?a))
        (cl-letf (((symbol-function 'x-popup-menu)
                   (lambda (_ menu) (tf-code-menu-path menu (list "Navigate" (car entry))))))
          (traceforge-workbench-menu))
        (should (= (point) (cadr entry)))))))

(ert-deftest tf-code-problem-edge-offline ()
  "後端清空診斷並移除後，三個入口都顯示原因，不把清理當成分析結果。"
  (tf-code-problems
    (tf-code-report '(10 12 :error "原錯誤"))
    (tf-code-report)
    (setq-local flymake-diagnostic-functions nil)
    (let ((reason "語言服務未啟用"))
      (cl-letf (((symbol-function 'traceforge-lsp-server) (lambda () reason)))
        (dolist (entry tf-code-problem-actions)
          (message nil)
          (call-interactively (nth 2 entry))
          (should (equal reason (current-message))))))
    (message nil)
    (call-interactively #'traceforge-code-next-error)
    (should (equal (current-message) "沒有可用的錯誤檢查結果"))
    (should-not tip)
    (should-not traceforge-navigation--back)))

(ert-deftest tf-code-problem-edge-disabled ()
  "後端停止後，即使重新發起檢查也不會永遠等待。"
  (tf-code-problems
    (funcall tf-code-reporter :panic :explanation "測試停用")
    (should (memq #'tf-code-backend (flymake-disabled-backends)))
    (dotimes (_ 2)
      (message nil)
      (call-interactively #'traceforge-code-next-error)
      (should (equal (current-message) "沒有可用的錯誤檢查結果"))
      (flymake-start))))

(ert-deftest tf-code-problem-edge-panic ()
  "後端未說明原因就停止時，其回報狀態不代表已完成。"
  (tf-code-problems
    (funcall tf-code-reporter :panic)
    (should-not (memq #'tf-code-backend (flymake-running-backends)))
    (message nil)
    (call-interactively #'traceforge-code-previous-error)
    (should (equal (current-message) "沒有可用的錯誤檢查結果"))))

(ert-deftest tf-code-problem-edge-retained ()
  "重新檢查與停用期間仍可在現有問題之間巡覽。"
  (tf-code-problems
    (tf-code-report '(10 12 :error "A") '(16 18 :error "B"))
    (flymake-start)
    (should-not (flymake-reporting-backends))
    (execute-kbd-macro [f2])
    (should (and (= (point) 10) (equal tip "A")))
    (funcall tf-code-reporter :panic :explanation "停止")
    (execute-kbd-macro [f2])
    (should (and (= (point) 16) (equal tip "B")))))

(ert-deftest tf-code-problem-edge-replaced ()
  "移除舊後端後，尚無狀態的新後端屬於等待中，不能執行檢查。"
  (tf-code-problems
    (tf-code-report)
    (let (started)
      (setq-local flymake-diagnostic-functions (list (lambda (&rest _) (setq started t))))
      (execute-kbd-macro [f2])
      (should (equal tip "Error analysis is in progress"))
      (should-not started))))

(ert-deftest tf-code-problem-edge-global ()
  "後端經 t 繼承自全域時，仍可顯示正常的空報告。"
  (tf-code-problems
    (let ((old (default-value 'flymake-diagnostic-functions)))
      (unwind-protect
          (progn
            (setq-default flymake-diagnostic-functions '(tf-code-backend))
            (setq-local flymake-diagnostic-functions '(t))
            (setq tf-code-reporter nil)
            (flymake-start)
            (tf-code-report)
            (execute-kbd-macro [f2])
            (should (equal tip "No errors found in this file")))
        (setq-default flymake-diagnostic-functions old)))))

(ert-deftest tf-code-problem-edge-wrap ()
  "縮限切過第一個錯誤時，反向環繞至最後一個錯誤，再往前回到可見起點。"
  (tf-code-problems
    (tf-code-report '(1 6 :error "A") '(10 12 :error "B"))
    (narrow-to-region 4 15)
    (set-window-start (selected-window) 4)
    (goto-char 4)
    (redisplay t)
    (execute-kbd-macro [S-f2])
    (should (and (= (point) 10) (equal tip "B")))
    (execute-kbd-macro [f2])
    (should (and (= (point) 4) (equal tip "A")))
    (should (and (= 4 (point-min)) (= 15 (point-max))))))

(ert-deftest tf-code-problem-edge-stay ()
  "只有跨界的診斷時，反向巡覽會顯示說明且保留選取與歷史。"
  (tf-code-problems
    (tf-code-report '(1 6 :error "A"))
    (narrow-to-region 4 15)
    (set-window-start (selected-window) 4)
    (goto-char 4)
    (push-mark 9 t t)
    (redisplay t)
    (execute-kbd-macro [S-f2])
    (should (and (= (point) 4) (equal tip "A")))
    (should (and mark-active (= 9 (mark))))
    (should-not traceforge-navigation--back)))

(defconst tf-code-doc-id "QuickJavaDoc" "快速文件的動作識別碼。")
(defconst tf-code-param-id "ParameterInfo" "參數提示的動作識別碼。")
(defconst tf-code-doc-key "C-q" "快速文件的按鍵。")
(defconst tf-code-doc-click "M-<mouse-2>" "快速文件的滑鼠組合。")
(defconst tf-code-param-key "C-p" "參數提示的按鍵。")
(defconst tf-code-info-doc '(:contents (:kind "plaintext" :value "說明")) "純文字文件。")
(defconst tf-code-info-sig
  '(:signatures [(:label "Add(left int, right int) int"
                  :parameters [(:label "left int") (:label "right int")])]
    :activeParameter 1)
  "Go 第二個參數採用字串標籤。")

(defun tf-code-info-ask (doc)
  "用快捷鍵查詢，DOC 非空查文件，否則查參數。"
  (let ((id (if doc tf-code-doc-id tf-code-param-id))
        (key (if doc tf-code-doc-key tf-code-param-key))
        (count (length tf-code-requests)))
    (should (member key (traceforge-actions-keys id)))
    (execute-kbd-macro (kbd key))
    (should (= (1+ count) (length tf-code-requests)))
    (should (eq (cadar tf-code-requests) (if doc :textDocument/hover :textDocument/signatureHelp)))))

(defun tf-code-info-active (text)
  "取出 TEXT 中以 Eglot 目前參數字型標示的所有字元。"
  (let (chars)
    (dotimes (i (length text))
      (when (memq 'eldoc-highlight-function-argument (ensure-list (get-text-property i 'face text)))
        (push (aref text i) chars)))
    (concat (nreverse chars))))

(ert-deftest tf-code-info-keys ()
  "三個方案都登記編輯區快捷鍵，可改綁與移除。"
  (tf-code
    (dolist (profile '("IDEA · Windows copy" "GoLand · Windows copy" "IntelliJ (Windows)"))
      (traceforge-actions-select profile)
      (dolist (id (list tf-code-doc-id tf-code-param-id))
        (should (eq (cdr (assoc id (traceforge-actions-catalog))) 'editor)))
      (should (equal (traceforge-actions-keys tf-code-doc-id) (list tf-code-doc-key tf-code-doc-click)))
      (should (equal (traceforge-actions-keys tf-code-param-id) (list tf-code-param-key))))
    (traceforge-actions-copy tf-code-profile)
    (traceforge-actions-bind tf-code-param-id '("C-<f8>"))
    (execute-kbd-macro [C-f8])
    (should (eq (cadar tf-code-requests) :textDocument/signatureHelp))
    (traceforge-code-mode -1)
    (dolist (id (list tf-code-doc-id tf-code-param-id))
      (should-not (assoc id (traceforge-actions-catalog))))))

(ert-deftest tf-code-info-click ()
  "Alt 加中鍵放開時才查詢正文點擊處，不貼上。"
  (tf-code
    (should (member tf-code-doc-click (traceforge-actions-keys tf-code-doc-id)))
    (let ((pos (posn-at-point tf-code-start)))
      (tf-code-click 'M-down-mouse-2 pos)
      (should-not tf-code-requests)
      (tf-code-click 'M-mouse-2 pos)
      (should (eq (cadar tf-code-requests) :textDocument/hover))
      (should (= (caar tf-code-requests) tf-code-start))
      (tf-code-at src tf-code-start)
      (should-not (buffer-modified-p)))))

(ert-deftest tf-code-info-text ()
  "不同格式的文件都只顯示文字，不保留外部屬性或移動游標。"
  (tf-code
    (tf-code-tips
      (dolist (pair '(("說明" . "說明")
                      ((:kind "plaintext" :value "中文\r\n說明") . "中文\n說明")
                      ((:kind "markdown" :value "[文件](https://example.invalid)") . "[文件](https://example.invalid)")
                      ([(:language "go" :value "func Add()") "說明"] . "func Add()\n說明")))
        (tf-code-info-ask t)
        (tf-code-reply (list :contents (car pair)))
        (should (equal tip (cdr pair)))
        (tf-code-at src 1))
      (tf-code-info-ask t)
      (tf-code-reply (list :contents (propertize "原文" 'display "偽裝")))
      (should (equal tip "原文"))
      (should-not (text-properties-at 0 tip)))))

(ert-deftest tf-code-info-signature ()
  "處理 Go 文字與 Python UTF-16 起訖，標示跨過換行位置的參數。"
  (tf-code
    (tf-code-tips
      (tf-code-info-ask nil)
      (tf-code-reply tf-code-info-sig)
      (should (equal tip "Add(left int, right int) int"))
      (should (equal (tf-code-info-active tip) "right int"))
      (let* ((prefix (concat "😀" (make-string 95 ?a) "("))
             (label (concat prefix "right: int)"))
             (sig (list :label label :parameters [(:label [0 2]) (:label [98 108])])))
        (let ((eglot-move-to-linepos-function #'eglot-move-to-utf-32-linepos))
          (tf-code-info-ask nil)
          (tf-code-reply (list :signatures (vector sig) :activeParameter 1)))
        (should (string-search "\n" tip))
        (should (equal (tf-code-info-active tip) "right: int"))
        (tf-code-at src 1)))))

(ert-deftest tf-code-info-index ()
  "先列目前簽章。參數索引由該簽章優先，缺失或越界時用零，不修改回覆。"
  (tf-code
    (tf-code-tips
      (let* ((a '(:label "f(x)" :parameters [(:label "x")]))
             (b '(:label "f(y, z)" :parameters [(:label "y") (:label "z")] :activeParameter 1))
             (sigs (vector a b)))
        (dolist (row '((nil "f(x)\nf(y, z)" "x")
                       ((:activeSignature 9 :activeParameter 7) "f(x)\nf(y, z)" "x")
                       ((:activeSignature 1 :activeParameter 0) "f(y, z)\nf(x)" "z")))
          (tf-code-info-ask nil)
          (tf-code-reply (append (list :signatures sigs) (car row)))
          (should (equal tip (nth 1 row)))
          (should (equal (tf-code-info-active tip) (nth 2 row))))
        (let ((copy (plist-put (copy-sequence b) :activeParameter 8)))
          (tf-code-info-ask nil)
          (tf-code-reply (list :signatures (vector copy) :activeParameter 1))
          (should (equal (tf-code-info-active tip) "y"))
          (should (= (plist-get copy :activeParameter) 8)))))))

(ert-deftest tf-code-info-no-parameter ()
  "沒有參數或無法定位時不強調任何文字。"
  (tf-code
    (tf-code-tips
      (dolist (params '([] [(:label "不存在")] [(:label [30 40])] [(:label [4 2])]))
        (tf-code-info-ask nil)
        (tf-code-reply (list :signatures (vector (list :label "add()" :parameters params))))
        (should (equal tip "add()"))
        (should (string-empty-p (tf-code-info-active tip)))))))

(ert-deftest tf-code-info-empty ()
  "沒有說明或簽章時依查詢種類提示，保留伺服器錯誤原文。"
  (tf-code
    (tf-code-tips
      (dolist (doc '(t nil))
        (dolist (raw '(nil (:contents "  ") (:signatures []) (:signatures [(:label 4)])))
          (tf-code-info-ask doc)
          (tf-code-reply raw)
          (should (equal tip (if doc "沒有可用的快速文件" "沒有可用的參數提示"))))
        (tf-code-info-ask doc)
        (tf-code-reply '(:message "錯誤 %s") t)
        (should (string-search (if doc "快速文件" "參數提示") (current-message)))
        (should (string-search "錯誤 %s" (current-message)))))))

(ert-deftest tf-code-info-stale ()
  "移動、編輯、信任改變、切頁時都捨棄遲到的查詢結果。"
  (tf-code
    (tf-code-tips
      (tf-code-info-ask t)
      (forward-char)
      (tf-code-reply tf-code-info-doc)
      (tf-code-info-ask nil)
      (save-excursion (insert "改"))
      (tf-code-reply tf-code-info-sig)
      (tf-code-info-ask t)
      (cl-letf (((symbol-function 'traceforge-trust-ui-session) (lambda () nil)))
        (tf-code-reply tf-code-info-doc))
      (tf-code-info-ask nil)
      (traceforge-workbench-open peer)
      (tf-code-reply tf-code-info-sig)
      (should-not tip))))

(ert-deftest tf-code-info-escape ()
  "編輯區的 Esc 先收提示，不會關閉尋找或停止用法整理。"
  (tf-code
    (traceforge-find-mode 1)
    (traceforge-find-open)
    (traceforge-workbench-focus)
    (tf-code-tips
      (tf-code-info-ask t)
      (tf-code-reply tf-code-info-doc)
      (should (equal tip "說明"))
      (let (hidden cancelled)
        (cl-letf (((symbol-function 'x-hide-tip) (lambda () (setq hidden t)))
                  ((symbol-function 'traceforge-find-window-external-p) (lambda () t))
                  ((symbol-function 'traceforge-find-window-cancel-external) (lambda () (setq cancelled t))))
          (execute-kbd-macro [escape]))
        (should hidden)
        (should-not cancelled)
        (should traceforge-find--file)
        (execute-kbd-macro [escape])
        (should-not traceforge-find--file)))))

(ert-deftest tf-code-info-timeout ()
  "舊計時器不會移除新提示的 Esc，最近的提示逾時才恢復原鍵。"
  (tf-code
    (tf-code-tips
      (let ((native (key-binding [escape]))
            (original (symbol-function 'run-at-time)) timers)
        (cl-letf (((symbol-function 'run-at-time)
                   (lambda (time repeat fn &rest args)
                     (when (equal time 30) (push (cons fn args) timers))
                     (apply original time repeat fn args))))
          (dotimes (_ 2)
            (tf-code-info-ask t)
            (tf-code-reply tf-code-info-doc)))
        (should (= 2 (length timers)))
        (apply (caadr timers) (cdadr timers))
        (should-not (eq native (key-binding [escape])))
        (apply (caar timers) (cdar timers))
        (should (eq native (key-binding [escape])))))))

(ert-deftest tf-code-info-fallback ()
  "無法顯示時保留文字，訊息區不會攔截 Esc。"
  (tf-code
    (let ((native (key-binding [escape])))
      (cl-letf (((symbol-function 'x-show-tip) (lambda (&rest _) (error "顯示失敗"))))
        (tf-code-info-ask t)
        (tf-code-reply tf-code-info-doc)
        (should (equal (current-message) "說明"))
        (should (eq native (key-binding [escape])))))))

(ert-deftest tf-code-info-position ()
  "文件先下後上，參數先上後下，兩側不足才將文件從 20 行縮到 10 行。"
  (tf-code
    (let* ((h (frame-char-height))
           (y (* h 25)) (height (* h 50))
           (long (list :contents (make-string 2300 ?a)))
           tip style)
      (cl-letf (((symbol-function 'x-show-tip)
                 (lambda (msg _frame params duration &rest _)
                   (should (= 30 duration))
                   (setq tip msg style params)))
                ((symbol-function 'frame-monitor-attributes)
                 (lambda (&rest _) (list (list 'workarea 0 0 6000 height))))
                ((symbol-function 'window-absolute-body-pixel-edges) (lambda (&rest _) (list 100 y 3000 height))))
        (tf-code-info-ask t)
        (tf-code-reply long)
        (should (alist-get 'top style))
        (should (= 20 (length (split-string tip "\n"))))
        (should (string-suffix-p "…" tip))
        (tf-code-info-ask nil)
        (tf-code-reply tf-code-info-sig)
        (should (alist-get 'bottom style))
        (setq y (- height (* h 2)))
        (tf-code-info-ask t)
        (tf-code-reply long)
        (should (alist-get 'bottom style))
        (setq y 0)
        (tf-code-info-ask nil)
        (tf-code-reply tf-code-info-sig)
        (should (alist-get 'top style))
        (setq height (* h 30) y (* h 15))
        (tf-code-info-ask t)
        (tf-code-reply long)
        (should (= 10 (length (split-string tip "\n"))))
        (should (string-suffix-p "…" tip))))))

(defun tf-code-info-range (text start end)
  "確認 TEXT 僅在 START 到 END 之間有強調字型。"
  (dotimes (i (length text))
    (should-not (get-text-property i 'font-lock-face text))
    (let ((face (get-text-property i 'face text)))
      (if (and (<= start i) (< i end))
          (should (memq 'eldoc-highlight-function-argument (ensure-list face)))
        (should-not face)))))

(ert-deftest tf-code-info-range-go ()
  "Go 不突出函式名，第二個參數換行後仍只有它有字型。"
  (tf-code
    (tf-code-tips
      (let* ((label (concat (make-string 95 ?a) "(x, right int)"))
             (sig (list :label label :parameters [(:label "x") (:label "right int")])))
        (tf-code-info-ask nil)
        (tf-code-reply (list :signatures (vector sig) :activeParameter 1))
        (should (string-search "\n" tip))
        (tf-code-info-range (string-replace "\n" "" tip) 99 108)))))

(ert-deftest tf-code-info-range-python ()
  "Python 起訖標籤前的內容不加底色。"
  (tf-code
    (tf-code-tips
      (let* ((label (concat "(" (make-string 96 ?x) ", right: int)"))
             (sig (list :label label :parameters [(:label [1 97]) (:label [99 109])])))
        (tf-code-info-ask nil)
        (tf-code-reply (list :signatures (vector sig) :activeParameter 1))
        (should (string-search "\n" tip))
        (tf-code-info-range (string-replace "\n" "" tip) 99 109)))))

(ert-deftest tf-code-info-range-repeat ()
  "同名參數依出現順序標示第二個。"
  (tf-code
    (tf-code-tips
      (tf-code-info-ask nil)
      (tf-code-reply '(:signatures [(:label "f(int, int)" :parameters [(:label "int") (:label "int")])]
                       :activeParameter 1))
      (should (equal tip "f(int, int)"))
      (tf-code-info-range tip 7 10))))

(ert-deftest tf-code-info-range-name ()
  "參數出現在函式名內時，從括號後才開始尋找。"
  (tf-code
    (tf-code-tips
      (tf-code-info-ask nil)
      (tf-code-reply '(:signatures [(:label "print(int)" :parameters [(:label "int")])]))
      (should (equal tip "print(int)"))
      (tf-code-info-range tip 6 9))))

(defconst tf-code-class-item
  '(:uri "jdt://contents/java.base/java.lang/String.java?x%3D1"
    :range (:start (:line 1 :character 3) :end (:line 1 :character 5)))
  "單筆 JDK 類別位置。")
(defconst tf-code-class-keys '("C-b" "C-M-b" "C-S-b") "可能接收類別位置的操作。")

(defun tf-code-class-open (root)
  "在 ROOT 以真實 Java 模式開啟新分頁。"
  (require 'traceforge-java-source)
  (let ((name (expand-file-name "Main.java" root)))
    (with-temp-file name (insert "class Main { String text; }"))
    (traceforge-workbench-open name)
    (should (eq major-mode 'java-mode))
    (goto-char (point-min))
    (search-forward "Str")
    (redisplay t)
    name))

(defun tf-code-class-ask (key)
  "從 KEY 查詢位置並回傳單一 JDK 位置，確認正在等候第二次回覆。"
  (let ((before (length tf-code-requests)))
    (execute-kbd-macro (kbd key))
    (tf-code-reply (vector tf-code-class-item))
    (should (= (+ before 2) (length tf-code-requests)))
    (should (eq (cadar tf-code-requests) :java/classFileContents))
    (should (traceforge-lsp-query-active-p))))

(defun tf-code-class-jump (key)
  "核對 KEY 的原始碼、唯讀、行欄與前後導覽。"
  (tf-code
    (let* ((main (tf-code-class-open root)) (from (point))
           (hash (secure-hash 'sha256 (encode-coding-string tf-code-text 'utf-8-unix)))
           (path (expand-file-name (concat "cache/java-source/" hash "/String.java") base)))
      (tf-code-class-ask key)
      (should-not (file-exists-p path))
      (tf-code-reply tf-code-text)
      (should-not (traceforge-lsp-query-active-p))
      (tf-code-at path tf-code-start)
      (with-current-buffer (window-buffer)
        (should buffer-read-only)
        (should (eq major-mode 'java-mode))
        (should (equal (buffer-string) tf-code-text)))
      (execute-kbd-macro (kbd tf-code-back))
      (tf-code-at main from)
      (execute-kbd-macro (kbd tf-code-forward))
      (tf-code-at path tf-code-start)
      (should (= 2 (length tf-code-requests))))))

(ert-deftest tf-code-class-definition ()
  "按 Ctrl+B 從 JDK 類別跳至原始碼。"
  (tf-code-class-jump "C-b"))

(ert-deftest tf-code-class-type ()
  "按 Ctrl+Shift+B 從 JDK 類別跳至型別宣告。"
  (tf-code-class-jump "C-S-b"))

(ert-deftest tf-code-class-implementation ()
  "按 Ctrl+Alt+B 從 JDK 類別跳至實作。"
  (tf-code-class-jump "C-M-b"))

(defun tf-code-class-stale (change)
  "在第二筆要求等候中發生 CHANGE，回覆不得開檔或建立快取。"
  (tf-code
    (let ((main (tf-code-class-open root)))
      (tf-code-class-ask "C-b")
      (pcase change
        ('escape
         (execute-kbd-macro [escape])
         (should (equal tf-code-cancelled '(2))))
        ('move (forward-char))
        ('edit (save-excursion (insert "x")))
        ('switch (traceforge-workbench-open peer)))
      (let ((old (symbol-function 'traceforge-lsp-server))
            (trust (symbol-function 'traceforge-trust-ui-session)))
        (cl-letf (((symbol-function 'traceforge-lsp-server)
                   (if (eq change 'server) (lambda () 'another) old))
                  ((symbol-function 'traceforge-trust-ui-session)
                   (if (eq change 'trust) #'ignore trust)))
          (tf-code-reply tf-code-text)))
      (should-not (traceforge-lsp-query-active-p))
      (should (equal (buffer-file-name (window-buffer)) (if (eq change 'switch) peer main)))
      (should-not (file-exists-p (expand-file-name "cache/java-source" base))))))

(ert-deftest tf-code-class-escape ()
  "按 Esc 取消第二筆要求，通知服務的識別碼必須正確。"
  (tf-code-class-stale 'escape))

(ert-deftest tf-code-class-move ()
  "第二筆要求後移動游標。"
  (tf-code-class-stale 'move))

(ert-deftest tf-code-class-edit ()
  "第二筆要求後修改文件。"
  (tf-code-class-stale 'edit))

(ert-deftest tf-code-class-switch ()
  "第二筆要求後切換分頁。"
  (tf-code-class-stale 'switch))

(ert-deftest tf-code-class-replaced ()
  "第二筆要求後換了服務。"
  (tf-code-class-stale 'server))

(ert-deftest tf-code-class-revoke ()
  "第二筆要求後失去信任。"
  (tf-code-class-stale 'trust))

(ert-deftest tf-code-class-failure ()
  "顯示取用類別內容失敗的原始訊息，不移動來源游標。"
  (tf-code
    (let* ((main (tf-code-class-open root)) (pos (point)))
      (tf-code-class-ask "C-b")
      (tf-code-reply '(:message "查無 JDK 原始碼 50%") t)
      (should (equal "查無 JDK 原始碼 50%" (current-message)))
      (tf-code-at main pos)
      (should-not (file-exists-p (expand-file-name "cache/java-source" base))))))

(ert-deftest tf-code-class-multiple ()
  "多筆都是類別時直接提示，不查原始碼。"
  (tf-code
    (tf-code-class-open root)
    (let ((both (vector tf-code-class-item tf-code-class-item)))
      (should (equal (tf-code-message both) "類別庫內的多筆結果尚未支援"))
      (should (= 1 (length tf-code-requests))))))

(ert-deftest tf-code-class-mixed ()
  "混合結果在清單標示僅保留的筆數，不查類別。"
  (tf-code
    (tf-code-class-open root)
    (execute-kbd-macro (kbd "C-M-b"))
    (tf-code-reply (vector tf-code-class-item (tf-code-target peer)))
    (should (= 1 (length tf-code-requests)))
    (should (frame-parent))
    (should (string-search "1 shown" (frame-parameter nil 'title)))
    (execute-kbd-macro [escape])))

(ert-deftest tf-code-class-ordinary ()
  "即使未載入 Java 類別模組，三種普通跳轉都使用原來流程。"
  (tf-code
    (let ((main (tf-code-class-open root)))
      (cl-letf (((symbol-function 'traceforge-java-source-request) nil))
        (dolist (key tf-code-class-keys)
          (execute-kbd-macro (kbd key))
          (tf-code-reply (tf-code-target peer))
          (tf-code-at peer tf-code-start)
          (execute-kbd-macro (kbd tf-code-back))
          (should (equal (buffer-file-name (window-buffer)) main)))))))

(ert-deftest tf-code-class-other-language ()
  "Go 和 Python 回覆不能啟動 Java 類別查詢。"
  (tf-code
    (let (called)
      (cl-letf (((symbol-function 'traceforge-java-source-request)
                 (lambda (&rest _) (setq called t))))
        (dolist (mode '(go-mode python-mode))
          (let ((major-mode mode))
            (tf-code-ask)
            (tf-code-reply tf-code-class-item)
            (should-not called)
            (should-not (traceforge-lsp-query-active-p))))))))

(ert-deftest tf-code-class-usages ()
  "兩種專案用法查詢都不應要求 Java 類別內容。"
  (tf-code-full
    (tf-code-class-open root)
    (let (called)
      (cl-letf (((symbol-function 'traceforge-java-source-request)
                 (lambda (&rest _) (setq called t))))
        (dolist (key (list "C-M-<f7>" tf-code-full-key))
          (execute-kbd-macro (kbd key))
          (should (eq (cadar tf-code-requests) tf-code-reference))
          (tf-code-reply (vector tf-code-class-item))
          (should-not called)
          (should-not (traceforge-lsp-query-active-p)))))
    (should (= 2 (length tf-code-requests)))))

(defconst tf-code-invalid-note "1 invalid result skipped" "略過單一無效位置的提示。")
(defconst tf-code-library-note "1 library result skipped" "略過單筆類別位置的提示。")

(defun tf-code-popup-text ()
  "取得目前位置清單的標題、提示與可見列。"
  (should (frame-parent))
  (with-current-buffer (window-buffer) (buffer-string)))

(ert-deftest tf-code-class-comparable ()
  "第 736 筆的專案實作可由清單開啟並返回來源。"
  (tf-code
    (let* ((main (tf-code-class-open root)) (from (point))
           (job (expand-file-name "Job.java" root))
           (raw (make-vector 1287 tf-code-class-item)))
      (with-temp-file job (insert "class\n   Job {}\n"))
      (aset raw 735 (tf-code-target job))
      (execute-kbd-macro (kbd "C-M-b"))
      (tf-code-reply raw)
      (tf-code-list (concat "Choose Implementation of String (" tf-code-shown ")"))
      (let ((text (tf-code-popup-text)))
        (should (string-search "Job.java" text))
        (should (string-search "1,286 library results skipped" text))
        (should-not (string-search "invalid" text))
        (should-not (string-search "Only the first" text)))
      (execute-kbd-macro [return])
      (tf-code-at job 10)
      (execute-kbd-macro (kbd tf-code-back))
      (tf-code-at main from)
      (should (= 1 (length tf-code-requests))))))

(ert-deftest tf-code-class-three-kinds ()
  "三種 Java 跳轉分開計算類別與無效位置，取消保留原分頁。"
  (tf-code
    (let* ((main (tf-code-class-open root)) (from (point))
           (raw (vector nil tf-code-class-item (tf-code-target peer))))
      (dolist (key tf-code-class-keys)
        (execute-kbd-macro (kbd key))
        (tf-code-reply raw)
        (let ((text (tf-code-popup-text)))
          (should (string-search tf-code-library-note text))
          (should (string-search tf-code-invalid-note text)))
        (execute-kbd-macro [escape])
        (tf-code-at main from))
      (should (= (length tf-code-class-keys) (length tf-code-requests)))
      (should (equal "位置無效，共 1 筆" (tf-code-message (vector tf-code-class-item nil)))))))

(ert-deftest tf-code-class-truncation ()
  "第 501 筆一般位置超過處理上限，類別位置不佔額度。"
  (tf-code
    (tf-code-class-open root)
    (let ((raw (make-vector 501 (tf-code-target src))))
      (aset raw 499 (tf-code-target peer))
      (aset raw 500 (tf-code-target sdk))
      (tf-code-ask)
      (tf-code-reply (vconcat (vector tf-code-class-item) raw))
      (let ((text (tf-code-popup-text)))
        (should (string-search "Only the first 500 of 501 results were processed" text))
        (should (string-search tf-code-library-note text))
        (should-not (string-search "invalid" text)))
      (execute-kbd-macro [end return])
      (tf-code-at peer tf-code-start))))

(ert-deftest tf-code-class-project-pair ()
  "兩個專案位置沒有不完整提示，方向鍵選取仍可跳轉。"
  (tf-code
    (tf-code-class-open root)
    (execute-kbd-macro (kbd "C-M-b"))
    (tf-code-reply (vector (tf-code-target src) (tf-code-target peer)))
    (tf-code-list "Choose Implementation of String (2 found)")
    (should-not (string-search "skipped" (tf-code-popup-text)))
    (execute-kbd-macro [down return])
    (tf-code-at peer tf-code-start)))

(ert-deftest tf-code-class-no-filter ()
  "其他語言、用法及從宣告改查用法都不套用 Java 跳轉篩選。"
  (tf-code
    (require 'traceforge-java-source)
    (let ((raw (vector tf-code-class-item (tf-code-target peer))) calls)
      (cl-letf (((symbol-function 'traceforge-java-source-filter)
                 (lambda (data) (push data calls) (cons data 0))))
        (dolist (mode '(go-mode python-mode java-mode))
          (let ((major-mode mode))
            (if (eq mode 'java-mode)
                (execute-kbd-macro (kbd "C-M-<f7>"))
              (tf-code-ask))
            (tf-code-reply raw)
            (should (string-search tf-code-invalid-note (tf-code-popup-text)))
            (execute-kbd-macro [escape])))
        (let ((major-mode 'java-mode))
          (goto-char tf-code-start)
          (tf-code-ask)
          (tf-code-reply (tf-code-target src))
          (should (eq (cadar tf-code-requests) tf-code-reference))
          (tf-code-reply raw)
          (should (string-search tf-code-invalid-note (tf-code-popup-text)))
          (execute-kbd-macro [escape]))
        (should-not calls)))))

(defun tf-code-run ()
  "在原生視窗執行程式開發測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (set-frame-size nil 160 40)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-code-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-code-run 95)
