;;; traceforge-completion.el --- 程式碼補全 -*- lexical-binding: t; -*-
(require 'traceforge-lsp)
(require 'traceforge-appearance)
(require 'package)
(eval-when-compile (require 'use-package))

(declare-function eglot-managed-p "eglot" ())
(declare-function eglot-completion-at-point "eglot" ())
(declare-function eglot-server-capable "eglot" (&rest path))
(declare-function company-capf "company-capf" (command &optional arg &rest rest))
(declare-function company-childframe-frontend "company-childframe" (command))
(declare-function company-enable-overriding-keymap "company" (keymap))
(declare-function company-idle-begin "company" (buf win tick pos))
(declare-function company-next-page "company" (&optional arg))
(declare-function company-previous-page "company" (&optional arg))
(declare-function company-select-next "company" (&optional arg))
(declare-function company-select-previous "company" (&optional arg))
(declare-function company-select-mouse "company" (event))

(use-package company
  :ensure nil :no-require t :defer t
  :commands (company-mode company-abort company-begin-backend company-complete-selection))

(defvar company-mode)
(defvar company-candidates)
(defvar company-timer)
(defvar company-active-map)
(defvar company--capf-cache)
(defvar company-childframe--frame)
(defvar company-childframe-buffer-map)
(defvar company-childframe-show-params)
(defvar native-comp-jit-compilation-deny-list nil)

(defconst traceforge-completion--group "completion-1.3.1-1.5.4" "兩包同時發布的套件組。")
(defconst traceforge-completion--timeout 3 "等候候選的最長秒數。")
(defvar traceforge-completion--focus-timer nil "等待 Windows 完成父子視窗間的焦點轉移。")
(defvar traceforge-completion--loaded nil "專用套件組已完成載入。")
(defvar traceforge-completion--buffers nil "由本模組管理補全的文件。")
(defvar traceforge-completion--insert nil "目前套用操作是否採用插入範圍。")
(defvar-local traceforge-completion--saved nil "啟用前的分頁設定與本模組設定值。")
(defvar-local traceforge-completion--stamp nil "候選所屬文件的視窗、信任、服務、位置和版本。")
(defvar-local traceforge-completion--reason nil "最近一次查詢無法交付的原因。")
(defvar-local traceforge-completion--waiting nil "當前等待可撤銷的查詢標記。")

(defun traceforge-completion--activate (group)
  "只從 GROUP 讀取兩個描述檔，避免掃描其他套件。"
  (let ((package-alist nil) (native-comp-jit-compilation nil))
    (add-to-list 'native-comp-jit-compilation-deny-list (regexp-quote group))
    (dolist (name '("posframe-1.5.4" "company-1.3.1"))
      (unless (package-load-descriptor (expand-file-name name group))
        (error "缺少 %s" name)))
    (unless (package-activate 'company) (error "無法啟用 Company"))
    (dolist (feature '(posframe company company-capf company-childframe))
      (let ((source (locate-library (symbol-name feature))))
        (unless (and source (file-in-directory-p source group))
          (error "套件來源不符 %s" feature))
        (require feature)))
    (setq traceforge-completion--loaded t)))

(defun traceforge-completion--load ()
  "在需要時啟用專用套件，失敗後仍可再試。"
  (unless traceforge-completion--loaded
    (condition-case failure
        (traceforge-completion--activate
         (file-name-as-directory (expand-file-name traceforge-completion--group package-user-dir)))
      (error (user-error "請執行 scripts/install-completion.ps1 後重啟工作台。%s"
                         (error-message-string failure))))))

(defun traceforge-completion--state ()
  "只認目前選中的編輯區和仍由原服務接管的文件。"
  (when-let* ((editor (traceforge-workbench-editor-window))
              ((eq editor (selected-window)))
              ((eq (window-buffer editor) (current-buffer)))
              ((not (or buffer-read-only (active-minibuffer-window))))
              (trust (traceforge-trust-ui-session))
              (server (traceforge-lsp-server))
              ((not (stringp server))))
    (list editor trust server (point) (buffer-chars-modified-tick))))

(defun traceforge-completion--valid-p ()
  "檢查是否仍能使用上次交付的候選。"
  (and traceforge-completion--stamp
       (equal traceforge-completion--stamp (traceforge-completion--state))))

(defun traceforge-completion--candidate (candidate)
  "只在 Enter 或雙擊且提供兩個範圍時調整 CANDIDATE 的副本。"
  (if-let* (((and traceforge-completion--insert (not (string-empty-p candidate))))
            (item (get-text-property 0 'eglot--lsp-item candidate))
            (edit (plist-get item :textEdit))
            (range (plist-get edit :insert))
            ((plist-get edit :replace)))
      (let ((proxy (copy-sequence candidate)) (copy (copy-tree item)))
        (setf (plist-get (plist-get copy :textEdit) :replace) range)
        (put-text-property 0 1 'eglot--lsp-item copy proxy)
        proxy)
    candidate))

(defun traceforge-completion--capf ()
  "保留 Eglot 的候選來源及編輯方式，只調整插入範圍。"
  (when-let* ((data (eglot-completion-at-point))
              (props (nthcdr 3 data))
              (exit (plist-get props :exit-function)))
    (setf (plist-get props :exit-function)
          (lambda (candidate status) (funcall exit (traceforge-completion--candidate candidate) status)))
    data))

(defun traceforge-completion--fetch (args)
  "傳遞 ARGS，保留原始服務錯誤，避免 Company 將其視為空結果。"
  (condition-case failure
      (apply #'company-capf 'candidates args)
    (error
     (setq traceforge-completion--reason
           (or (and (eq (car failure) 'jsonrpc-error)
                    (alist-get 'jsonrpc-error-message (cddr failure)))
               (error-message-string failure)))
     nil)))

(defun traceforge-completion--request (args)
  "使用 ARGS 等候 Company 的 CAPF 結果，逾時或失去資格即撤銷。"
  (let ((tag (make-symbol "補全查詢")))
    (setq traceforge-completion--waiting tag)
    (unwind-protect
        (catch tag
          (with-timeout (traceforge-completion--timeout 'timeout)
            (traceforge-completion--fetch args)))
      (setq traceforge-completion--waiting nil))))

(defun traceforge-completion--query (args)
  "確認目前文件的版本後才交付 ARGS 的查詢結果。"
  (setq traceforge-completion--stamp nil traceforge-completion--reason nil)
  ;; Company 和 JSON-RPC 在等候期間抑制重繪，先顯示剛輸入的文字。
  (unless (input-pending-p)
    (let ((inhibit-redisplay nil)) (redisplay)))
  (when-let* ((state (traceforge-completion--state)))
    (let ((continuing company-candidates)
          (result (traceforge-completion--request args)))
      ;; 解除接管會清除 Company 的前綴位置，不能繼續用它判斷續打是否成功。
      (when (and continuing (not traceforge-completion--saved))
        (throw 'interrupted 'new-input))
      (cond
       ;; 斷線時 Eglot 可能已解除接管，不能用狀態變更蓋掉服務錯誤。
       ((stringp traceforge-completion--reason) nil)
       ((eq result 'timeout) (setq traceforge-completion--reason 'timeout) nil)
       ((or (eq result 'cancelled) (not (equal state (traceforge-completion--state))))
        (setq traceforge-completion--reason 'cancelled) nil)
       ((and (not result) (input-pending-p))
        (setq traceforge-completion--reason 'cancelled)
        ;; 讓 Company 保留續打的起點，舊清單在下一筆結果到達前不可選用。
        (when company-candidates (throw 'interrupted 'new-input)))
       (result (setq traceforge-completion--stamp state) result)))))

(defun traceforge-completion--backend (command &rest args)
  "以受控的 Eglot 來源處理 Company 的 COMMAND 與 ARGS。"
  (let ((completion-at-point-functions '(traceforge-completion--capf))
        (company--capf-cache nil))
    (pcase command
      ('candidates (traceforge-completion--query args))
      ('prefix (when (traceforge-completion--state) (company-capf command)))
      (_ (apply #'company-capf command args)))))

(defun traceforge-completion--accept (insert)
  "在一次可撤銷的編輯中套用候選，INSERT 代表採用插入範圍。"
  (unless (traceforge-completion--valid-p)
    (company-abort)
    (user-error "補全已失效，請重新查詢"))
  (let ((traceforge-completion--insert insert) (origin (point)) done)
    (unwind-protect
        (progn
          (atomic-change-group (company-complete-selection))
          (setq done t))
      (unless done (goto-char origin))
      (when company-candidates (company-abort)))))

(defun traceforge-completion--enter ()
  "插入選中的候選。"
  (interactive)
  (traceforge-completion--accept t))

(defun traceforge-completion--tab ()
  "以選中候選取代目前範圍。"
  (interactive)
  (traceforge-completion--accept nil))

(defun traceforge-completion--click (event)
  "選取 EVENT 所指的候選，讓輸入法游標回到編輯區。"
  (interactive "e")
  (when (company-select-mouse event)
    (x-focus-frame (selected-frame))
    t))

(defun traceforge-completion--double (event)
  "插入 EVENT 所指的候選。"
  (interactive "e")
  (when (traceforge-completion--click event) (traceforge-completion--enter)))

(defvar traceforge-completion--pending-map
  (define-keymap "<escape>" #'company-abort "C-g" #'company-abort)
  "續打中斷後只保留取消鍵，避免 Esc 變成下一個命令的前綴。")

(defvar traceforge-completion--map
  (define-keymap :parent traceforge-completion--pending-map
    "<up>" #'company-select-previous "<down>" #'company-select-next
    "<prior>" #'company-previous-page "<next>" #'company-next-page
    "<return>" #'traceforge-completion--enter "<tab>" #'traceforge-completion--tab
    "<down-mouse-1>" #'ignore "<double-down-mouse-1>" #'ignore
    "<mouse-1>" #'traceforge-completion--click "<double-mouse-1>" #'traceforge-completion--double)
  "只在補全清單中生效的快捷鍵。")

(defun traceforge-completion--paint (child)
  "依目前主題和配色更新 CHILD，避免每次移動或輸入都重設相同的顏色。"
  (cl-flet ((color (face attribute value)
              (unless (equal value (face-attribute face attribute child))
                (set-face-attribute face child attribute value))))
    (color 'company-tooltip :background (face-background 'header-line nil t))
    (color 'company-tooltip :foreground (face-foreground 'header-line nil t))
    (color 'company-tooltip-selection :background (face-background 'highlight nil t))
    (color 'company-tooltip-annotation :foreground (face-foreground 'minibuffer-prompt nil t))
    (color 'company-tooltip-common :foreground (face-foreground 'font-lock-keyword-face nil t))))

(defun traceforge-completion--frontend (command)
  "將 COMMAND 交給 Company 子視窗，避免顯示已過期的清單。"
  (let ((company-childframe-buffer-map traceforge-completion--map)
        (company-childframe-show-params '(:accept-focus t)))
    (cond
     ((not (eq command 'post-command)) (company-childframe-frontend command))
     ((not (traceforge-completion--valid-p))
      (company-enable-overriding-keymap traceforge-completion--pending-map)
      (company-childframe-frontend 'hide))
     (t
      (company-childframe-frontend command)
      (when (frame-live-p company-childframe--frame)
        (traceforge-completion--paint company-childframe--frame))))))

(defun traceforge-completion--cancel ()
  "中止本分頁的等待或選取。"
  (when (and traceforge-completion--saved
             (or company-candidates company-timer traceforge-completion--waiting))
    (setq traceforge-completion--stamp nil)
    (when traceforge-completion--waiting
      (throw traceforge-completion--waiting 'cancelled))
    (company-abort)))

(defun traceforge-completion--lost ()
  "清理已不在編輯區的清單，保留點擊子視窗時的暫時焦點。"
  (let ((editor (traceforge-workbench-editor-window)))
    (dolist (buffer traceforge-completion--buffers)
      (unless (and (window-live-p editor) (eq (window-buffer editor) buffer)
                   (or (eq editor (selected-window))
                       (eq (selected-frame) company-childframe--frame)))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer (traceforge-completion--cancel)))))))

(defun traceforge-completion--window (_frame)
  "視窗內容或選取改變時檢查補全狀態。"
  (traceforge-completion--lost))

(defun traceforge-completion--clear-focus ()
  "撤銷上次失焦檢查。"
  (when traceforge-completion--focus-timer
    (cancel-timer traceforge-completion--focus-timer)
    (setq traceforge-completion--focus-timer nil)))

(defun traceforge-completion--focus ()
  "Windows 先送失焦再送子視窗取得焦點，延後確認是否真的離開。"
  (traceforge-completion--clear-focus)
  (setq traceforge-completion--focus-timer
        (run-at-time 0.05 nil #'traceforge-completion--check-focus)))

(defun traceforge-completion--check-focus ()
  "焦點離開工作台與候選清單時隱藏清單。"
  (setq traceforge-completion--focus-timer nil)
  (when-let* ((editor (traceforge-workbench-editor-window))
              ((not (frame-focus-state (window-frame editor))))
              ((not (and (frame-live-p company-childframe--frame)
                         (frame-focus-state company-childframe--frame)))))
    (with-current-buffer (window-buffer editor) (traceforge-completion--cancel))))

(defun traceforge-completion--set (name value)
  "在文件中設定 NAME 為 VALUE，記住本次變更前的狀態。"
  (push (list name value (local-variable-p name) (and (boundp name) (symbol-value name)))
        traceforge-completion--saved)
  (set (make-local-variable name) value))

(defun traceforge-completion--detach ()
  "移除本模組在目前分頁的模式，保留第三方或 Eglot 還原的值。"
  (when traceforge-completion--saved
    (setq traceforge-completion--buffers (delq (current-buffer) traceforge-completion--buffers))
    (remove-hook 'eglot-managed-mode-hook #'traceforge-completion--disconnect t)
    (remove-hook 'change-major-mode-hook #'traceforge-completion--detach t)
    (remove-hook 'kill-buffer-hook #'traceforge-completion--detach t)
    (company-mode -1)
    (pcase-dolist (`(,name ,ours ,local ,value) traceforge-completion--saved)
      (when (eq (symbol-value name) ours)
        (if local (set name value) (kill-local-variable name))))
    (setq traceforge-completion--stamp nil traceforge-completion--saved nil)))

(defun traceforge-completion--disconnect ()
  "失去語言服務時放棄已取得的候選。"
  (unless (eglot-managed-p) (traceforge-completion--detach)))

(defun traceforge-completion-stop ()
  "收回本模組啟用的清單、文件設定和通知。"
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-completion-stop)
  (remove-hook 'window-buffer-change-functions #'traceforge-completion--window)
  (remove-hook 'window-selection-change-functions #'traceforge-completion--window)
  (remove-hook 'minibuffer-setup-hook #'traceforge-completion--lost)
  (traceforge-completion--clear-focus)
  (remove-function after-focus-change-function #'traceforge-completion--focus)
  (dolist (buffer traceforge-completion--buffers)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer (traceforge-completion--detach))))
  (setq traceforge-completion--buffers nil))

(defun traceforge-completion--hooks ()
  "跟隨分頁、信任、服務與焦點的變動。"
  (add-hook 'eglot-managed-mode-hook #'traceforge-completion--disconnect nil t)
  (add-hook 'change-major-mode-hook #'traceforge-completion--detach -95 t)
  (add-hook 'kill-buffer-hook #'traceforge-completion--detach -95 t)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-completion-stop -90)
  (add-hook 'window-buffer-change-functions #'traceforge-completion--window)
  (add-hook 'window-selection-change-functions #'traceforge-completion--window)
  (add-hook 'minibuffer-setup-hook #'traceforge-completion--lost)
  (add-function :after after-focus-change-function #'traceforge-completion--focus))

(defun traceforge-completion--enable ()
  "只在目前文件啟用本地清單，保留工作台的非補全鍵位。"
  (traceforge-completion--load)
  (unless traceforge-completion--saved
    (when company-mode (user-error "此文件已由其他 Company 設定接管"))
    (traceforge-completion--set 'company-backends '(traceforge-completion--backend))
    (traceforge-completion--set 'company-frontends '(traceforge-completion--frontend))
    (traceforge-completion--set 'company-active-map traceforge-completion--map)
    (traceforge-completion--set 'company-idle-delay nil)
    (traceforge-completion--set 'company-timer nil)
    (traceforge-completion--set 'company-minimum-prefix-length 0)
    (traceforge-completion--set 'company-begin-commands '(self-insert-command))
    (traceforge-completion--set 'company-continue-commands
                                '(ignore handle-switch-frame traceforge-editing--switch-frame
                                  delete-backward-char backward-delete-char-untabify
                                  traceforge-completion--enter traceforge-completion--tab
                                  traceforge-completion--click traceforge-completion--double))
    (traceforge-completion--set 'company-require-match nil)
    (traceforge-completion--set 'company-insertion-on-trigger nil)
    (traceforge-completion--set 'minor-mode-overriding-map-alist
                                (cons (cons 'company-mode (make-sparse-keymap))
                                      minor-mode-overriding-map-alist))
    (push (current-buffer) traceforge-completion--buffers)
    (traceforge-completion--hooks)
    (company-mode 1)))

(defun traceforge-completion-auto ()
  "輸入停頓後自動顯示候選。"
  (let ((inhibit-message t) (message-log-max nil))
    (condition-case nil
        (when (and (not (bound-and-true-p company-candidates))
                   (traceforge-completion--state)
                   (eglot-server-capable :completionProvider))
          (traceforge-completion--enable)
          (company-idle-begin (current-buffer) (selected-window) (buffer-chars-modified-tick) (point)))
      (error nil))))

(defun traceforge-completion-basic ()
  "在目前編輯區手動要求基本補全。"
  (interactive)
  (unless (traceforge-completion--state) (user-error "目前編輯區無法使用補全"))
  (unless (eglot-server-capable :completionProvider) (user-error "語言服務不支援補全"))
  (traceforge-completion--enable)
  (when company-candidates (company-abort))
  (setq traceforge-completion--reason nil)
  (condition-case nil
      (let ((inhibit-message t))
        (company-begin-backend 'traceforge-completion--backend))
    (user-error
     (company-abort)
     (pcase traceforge-completion--reason
       ((pred stringp) (user-error "補全查詢失敗。%s" traceforge-completion--reason))
       ('timeout (user-error "補全查詢逾時"))
       ('cancelled nil)
       (_ (user-error "沒有可用的補全候選"))))))

(provide 'traceforge-completion)
;;; traceforge-completion.el ends here
