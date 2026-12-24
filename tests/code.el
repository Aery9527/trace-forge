;;; code-mereology-leaf: lisp/sd-leaf-code.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-code)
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

(ert-deftest tf-code-menu ()
  "由頂欄點擊選單而來時仍用文件游標。"
  (tf-code
    (forward-char)
    (let ((this-command #'traceforge-workbench-menu)
          (last-command-event (list 'mouse-1 (list (selected-frame) 'tab-bar '(1 . 1) 0))))
      (cl-letf (((symbol-function 'x-popup-menu)
                 (lambda (_ menu)
                   (cdr (assoc "Declaration or Usages" (cdr (assoc "Navigate" (cdr menu))))))))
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
                   "專案外只可跳到 Go 來源檔"))
    (should (equal (tf-code-message (tf-code-target src 50)) "目標行不存在，檔案可能已變更"))
    (tf-code-at src 1)))

(ert-deftest tf-code-multiple ()
  "多筆結果不能逕自選第一筆，部分資料無效也須說明。"
  (tf-code
    (let ((target (tf-code-target peer)))
      (should (string-search "多個目標" (tf-code-message (vector target target))))
      (let ((text (tf-code-message (vector target nil))))
        (should (string-search "多個目標" text))
        (should (string-search "略過 1 筆" text)))
      (tf-code-at src 1)
      (should-not (get-file-buffer peer)))))

(ert-deftest tf-code-self ()
  "同路徑忽略大小寫，以完整文件的 UTF-16 範圍及兩端辨認自身。"
  (tf-code
    (save-restriction
      (narrow-to-region (1- tf-code-start) (point-max))
      (cl-loop for n from tf-code-start to tf-code-end do
               (goto-char n)
               (should (string-search "用法" (tf-code-message (tf-code-target (upcase src)))))
               (tf-code-at src n)))
    (goto-char (1+ tf-code-end))
    (tf-code-ask)
    (tf-code-reply (tf-code-target src))
    (tf-code-at src tf-code-start)))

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
