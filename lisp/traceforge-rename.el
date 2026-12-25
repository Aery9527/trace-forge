;;; traceforge-rename.el --- 在編輯器內重新命名符號 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-response)
(require 'traceforge-edit-targets)
(require 'traceforge-editing)
(require 'traceforge-popup)
(require 'traceforge-workspace-edit)

(declare-function traceforge-java-lsp-import-status "traceforge-java-lsp" ())
(declare-function traceforge-java-coverage-start "traceforge-java-coverage" (scope name callback))
(declare-function traceforge-java-coverage-cancel "traceforge-java-coverage" (scope))

(defconst traceforge-rename--timeout 10 "等候名稱範圍的秒數上限。")

(cl-defstruct traceforge-rename
  "一次改名的來源、操作、名稱查詢和輸入欄。"
  scope source phase cancel-function reply position old frame field width)

(defvar traceforge-rename--job nil "目前正在處理的改名。")

(defun traceforge-rename-active-p ()
  "是否仍在處理改名。"
  (and traceforge-rename--job t))

(defun traceforge-rename--stop ()
  "工作台停用時取消並提示。"
  (when (traceforge-rename-cancel) (message "工作台已停用")))

(defun traceforge-rename--trust ()
  "原信任期間結束時取消並提示。"
  (when (traceforge-rename-cancel) (message "專案信任狀態已改變")))

(defun traceforge-rename--finish (job reason)
  "結束目前的 JOB，若有 REASON 則回報原因。"
  (when (eq job traceforge-rename--job)
    (setq traceforge-rename--job nil)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-rename--stop)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-rename--trust)
    (unwind-protect
        (when-let* ((cancel (traceforge-rename-cancel-function job))) (funcall cancel))
      (traceforge-edit-targets-release (traceforge-rename-scope job)))
    (if reason (message "%s" reason) (message nil))
    t))

(defun traceforge-rename--event (job event)
  "處理 JOB 等候時的 EVENT，只保留應交給輸入欄的按鍵。"
  (cond
   ((memq event '(escape ?\C-g 27)) (traceforge-rename-cancel) nil)
   ((eq (event-basic-type event) 'mouse-movement) nil)
   ((or (mouse-event-p event)
        (memq (car-safe event) '(down-mouse-4 down-mouse-5 drag-mouse-4 drag-mouse-5))
        (memq (event-basic-type event)
              '(mouse-4 mouse-5 wheel-up wheel-down wheel-left wheel-right
                drag-n-drop n-drop switch-frame delete-frame)))
    (push event unread-command-events)
    (traceforge-rename--finish job nil)
    nil)
   ((consp event) nil)
   (t event)))

(defun traceforge-rename--wait (job)
  "等候 JOB 的名稱範圍，同時接收事件與服務通知。"
  (let ((until (+ (float-time) traceforge-rename--timeout)) keys)
    (while (and (eq job traceforge-rename--job) (not (traceforge-rename-reply job)))
      (when (>= (float-time) until) (user-error "查詢改名範圍逾時"))
      (when-let* ((event (read-event "正在準備重新命名，Esc 取消" nil 0.02))
                  (key (traceforge-rename--event job event)))
        (push key keys)))
    (nreverse keys)))

(defun traceforge-rename--prepare (job)
  "向 JOB 的服務要求改名範圍。回呼只記錄結果，由命令負責開窗。"
  (let* ((receive (lambda (raw coding reason)
                    (setf (traceforge-rename-reply job) (list raw coding reason))))
         (lost (lambda () (funcall receive nil nil "名稱查詢已失效")))
         (sent (traceforge-lsp-query-request 'prepareRename #'traceforge-lsp-server receive)))
    (unless (traceforge-rename-reply job)
      (setf (traceforge-rename-cancel-function job)
            (or (and sent (traceforge-lsp-query-watch receive lost))
                (user-error "未能送出名稱查詢"))))))

(defun traceforge-rename--range (job)
  "在 JOB 的來源解讀實際名稱範圍。"
  (pcase-let ((`(,raw ,coding ,reason) (traceforge-rename-reply job)))
    (when reason
      (user-error "%s" (or (and (stringp reason) reason)
                            (and (plistp reason) (plist-get reason :message))
                            "無法取得改名範圍")))
    (unless raw (user-error "此處目前無法重新命名，可待語言服務就緒後重試"))
    (traceforge-edit-targets-verify (traceforge-rename-scope job))
    (traceforge-edit-response-name raw coding)))

(defun traceforge-rename--anchor (job)
  "取得 JOB 舊名稱的左上角，扣除輸入欄的邊框。"
  (let* ((window (traceforge-popup-origin (traceforge-rename-frame job)))
         (pos (traceforge-rename-position job))
         (xy (and (eq (window-buffer window) (traceforge-rename-source job))
                  (pos-visible-in-window-p pos window)
                  (posn-x-y (posn-at-point pos window)))))
    (unless (and xy (>= (car xy) 0)) (user-error "原名稱已不在畫面內"))
    (let* ((body (window-absolute-body-pixel-edges window))
           (outer (frame-edges (window-frame window) 'native-edges))
           (border (traceforge-popup-px 1))
           (x (+ (- (car body) (car outer) border) (car xy)))
           (y (+ (- (cadr body) (cadr outer) border) (cdr xy))))
      (list x y y))))

(defun traceforge-rename--units (pixels)
  "將 PIXELS 轉為足以容納內容和兩側邊框的最少邏輯單位。"
  ;; 兩側邊框分別捨入，不能直接在邏輯尺寸上加二。
  (let* ((need (+ pixels (* 2 (traceforge-popup-px 1))))
         (units (ceiling (* 100 need) (traceforge-popup-px 100))))
    (while (< (traceforge-popup-px units) need) (cl-incf units))
    (while (>= (traceforge-popup-px (1- units)) need) (cl-decf units))
    units))

(defun traceforge-rename--layout (job resize)
  "按 JOB 目前文字調整尺寸。RESIZE 表示主視窗大小改變，需重新定位。"
  (let* ((frame (traceforge-rename-frame job))
         (before (traceforge-rename-width job))
         (width (with-current-buffer (traceforge-rename-field job)
                  (string-pixel-width (buffer-string))))
         (cell (frame-char-width frame)))
    (when (or resize (not before) (> (+ width cell) before))
      (let ((next (max (or before 0) (+ width (* 3 cell))))
            (anchor (traceforge-rename--anchor job)))
        (setf (traceforge-rename-width job) next)
        (traceforge-popup-size frame (cons (traceforge-rename--units next)
                                           (traceforge-rename--units (frame-char-height frame))))
        (traceforge-popup-place frame anchor)))))

(defun traceforge-rename--resize (job)
  "重新對齊 JOB 的欄位，無法顯示時取消。"
  (when (eq job traceforge-rename--job)
    (condition-case err
        (traceforge-rename--layout job t)
      ((error quit) (traceforge-rename--finish job (error-message-string err))))))

(defun traceforge-rename--schedule (job)
  "等主視窗完成縮放和子視窗自動平移後再定位 JOB。"
  (run-at-time 0 nil #'traceforge-rename--resize job))

(defun traceforge-rename--grow ()
  "輸入後僅在欄位不足時加寬。"
  (when-let* ((job traceforge-rename--job)
              ((eq (current-buffer) (traceforge-rename-field job))))
    (traceforge-rename--layout job nil)))

(defconst traceforge-rename--python-keywords
  '("False" "None" "True" "and" "as" "assert" "async" "await" "break" "class" "continue"
    "def" "del" "elif" "else" "except" "finally" "for" "from" "global" "if" "import" "in"
    "is" "lambda" "nonlocal" "not" "or" "pass" "raise" "return" "try" "while" "with" "yield")
  "Python 硬關鍵字，軟關鍵字仍可作為名稱。")

(defun traceforge-rename--valid-p (name mode)
  "依 MODE 檢查 NAME 的字形，語言情境由服務判斷。"
  (and (not (string-empty-p name))
       (cl-loop for char across name
                for index from 0
                for category = (get-char-code-property char 'general-category)
                always (or (= char ?_) (memq category '(Lu Ll Lt Lm Lo))
                           (and (eq mode 'java-mode) (= char ?$))
                           (and (> index 0)
                                (or (eq category 'Nd)
                                    (and (memq mode '(java-mode python-mode))
                                         (memq category '(Mn Mc)))))))))

(defun traceforge-rename--done (job counts reason)
  "結束 JOB 並顯示修改筆數 COUNTS 或失敗 REASON。"
  (when (eq job traceforge-rename--job)
    (setf (traceforge-rename-cancel-function job) nil)
    (traceforge-rename--finish
     job (cond (reason reason)
               ((zerop (car counts)) "服務沒有修改任何文件")
               (t (format "已重新命名，修改 %d 份文件、%d 處" (car counts) (cdr counts)))))))

(defun traceforge-rename--edit (job name reason)
  "接手 JOB 並向原服務要求改為 NAME。來源核對失敗時只回報 REASON。"
  (when (eq job traceforge-rename--job)
    (setf (traceforge-rename-cancel-function job) nil)
    (condition-case err
        (with-current-buffer (traceforge-rename-source job)
          (when reason (user-error "%s" reason))
          (message "正在取得並套用重新命名的修改，Esc 取消")
          (setf (traceforge-rename-phase job) 'edit)
          (traceforge-workspace-edit-start
           (traceforge-rename-scope job)
           (lambda (receive) (traceforge-lsp-query-rename name #'traceforge-lsp-server receive))
           (lambda (counts why) (traceforge-rename--done job counts why))))
      ((error quit) (traceforge-rename--finish job (error-message-string err))))))

(defun traceforge-rename--submit (job name)
  "確認 JOB 的新名稱 NAME，還原原分頁後才核對來源。"
  (setf (traceforge-rename-phase job) 'submit)
  (traceforge-popup-close (traceforge-rename-frame job))
  (with-current-buffer (traceforge-rename-source job)
    (let ((scope (traceforge-rename-scope job)))
      (traceforge-edit-targets-verify scope)
      (if (and (eq major-mode 'java-mode) (not (traceforge-java-lsp-import-status)))
          (progn
            (message "正在核對 Java 來源目錄，Esc 取消")
            (setf (traceforge-rename-phase job) 'coverage
                  (traceforge-rename-cancel-function job)
                  (lambda () (traceforge-java-coverage-cancel scope)))
            (traceforge-java-coverage-start scope (traceforge-rename-old job)
                                            (lambda (why) (traceforge-rename--edit job name why))))
        (traceforge-rename--edit job name nil)))))

(defun traceforge-rename--accept ()
  "保留無效輸入供修正。名稱有效且不同時才送出。"
  (interactive)
  (let* ((job traceforge-rename--job)
         (source (traceforge-rename-source job))
         (mode (and (buffer-live-p source) (buffer-local-value 'major-mode source)))
         (name (buffer-substring-no-properties (point-min) (point-max))))
    (cond
     ((not mode) (traceforge-rename--finish job "原始分頁已關閉"))
     ((equal name (traceforge-rename-old job)) (traceforge-rename-cancel))
     ((not (traceforge-rename--valid-p name mode)) (message "名稱不可留空、以數字開頭或包含無效字元"))
     ((and (eq mode 'python-mode) (member name traceforge-rename--python-keywords))
      (message "%s 是 Python 關鍵字，請改用其他名稱" name))
     (t (condition-case err
            (traceforge-rename--submit job name)
          ((error quit) (traceforge-rename--finish job (error-message-string err))))))))

(defvar-local traceforge-rename--maps nil "輸入欄使用的命令和背景動作攔截表。")

(defun traceforge-rename--keys ()
  "保留單行文字編輯，攔下工作台的其他動作。"
  (let ((keys (define-keymap :parent (traceforge-editing-single-line-map)
                "<return>" #'traceforge-rename--accept "RET" #'traceforge-rename--accept
                "<escape>" #'traceforge-rename-cancel "C-g" #'traceforge-rename-cancel
                "M-<f4>" #'traceforge-rename-cancel "<tab>" #'ignore)))
    (setq traceforge-rename--maps (list (cons t keys) (cons t (traceforge-popup-guards nil t))))
    (setq-local emulation-mode-map-alists (cons 'traceforge-rename--maps emulation-mode-map-alists))))

(defun traceforge-rename--field (job)
  "為 JOB 建立獨立且可復原的單行文字欄位。"
  (let* ((frame (traceforge-rename-frame job))
         (parent (frame-parent frame))
         (field (generate-new-buffer " *TraceForge Rename*")))
    (setf (traceforge-rename-field job) field)
    (set-face-attribute 'child-frame-border frame :background (face-background 'region parent))
    (set-face-attribute 'default frame :background (face-background 'default parent)
                        :foreground (face-foreground 'default parent))
    (with-current-buffer field
      (text-mode)
      (setq-local mode-line-format nil header-line-format nil tab-line-format nil
                  truncate-lines t cursor-type 'bar)
      (traceforge-rename--keys)
      (insert (traceforge-rename-old job))
      (set-buffer-modified-p nil)
      (buffer-enable-undo)
      (push-mark (point-min) t t)
      (traceforge-editing-temporary-selection)
      (add-hook 'post-command-hook #'traceforge-rename--grow nil t))
    (set-window-buffer (frame-root-window frame) field)))

(defun traceforge-rename--closed (job)
  "清理 JOB 的輸入欄。只有主動確認後仍保留操作。"
  (let ((field (traceforge-rename-field job)))
    (setf (traceforge-rename-frame job) nil
          (traceforge-rename-cancel-function job) nil)
    (when (buffer-live-p field) (kill-buffer field)))
  (when (eq (traceforge-rename-phase job) 'input)
    (traceforge-rename--finish job nil)))

(defun traceforge-rename--show (job bounds)
  "在 JOB 的原文 BOUNDS 上方顯示輸入欄。"
  (let* ((old (buffer-substring-no-properties (car bounds) (cdr bounds)))
         (frame (traceforge-popup-create "Rename" (lambda () (traceforge-rename--closed job))
                                         (lambda () (traceforge-rename--schedule job)))))
    (setf (traceforge-rename-phase job) 'input
          (traceforge-rename-position job) (car bounds)
          (traceforge-rename-old job) old
          (traceforge-rename-frame job) frame
          (traceforge-rename-cancel-function job) (lambda () (traceforge-popup-close frame)))
    (traceforge-rename--field job)
    (traceforge-rename--layout job t)
    (traceforge-popup-show frame)
    (message "重新命名。Enter 套用，Esc 取消")))

(defun traceforge-rename--begin (job)
  "接手 JOB 並在名稱查詢成功後開窗。"
  (setq traceforge-rename--job job)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-rename--stop -100)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-rename--trust -100)
  (traceforge-rename--prepare job)
  (let ((keys (traceforge-rename--wait job)))
    (when (eq job traceforge-rename--job)
      (setf (traceforge-rename-cancel-function job) nil)
      (traceforge-rename--show job (traceforge-rename--range job))
      (setq unread-command-events (append keys unread-command-events)))))

(defun traceforge-rename-start ()
  "在已選取的編輯分頁重新命名游標處的符號。"
  (interactive)
  (when traceforge-rename--job (user-error "仍在重新命名"))
  (when buffer-read-only (user-error "唯讀文件無法重新命名"))
  (let ((job (make-traceforge-rename :source (current-buffer) :phase 'prepare
                                      :scope (traceforge-edit-targets-begin))))
    (condition-case err
        (traceforge-rename--begin job)
      (quit (traceforge-rename--finish job nil))
      (error (traceforge-rename--finish job (error-message-string err))))))

(defun traceforge-rename-cancel ()
  "取消目前的改名操作，成功時回傳 t。同步套用期間不接受取消。"
  (interactive)
  (when-let* ((job traceforge-rename--job)
              ((or (not (eq (traceforge-rename-phase job) 'edit))
                   (traceforge-workspace-edit-cancel (traceforge-rename-scope job)))))
    (traceforge-rename--finish job nil)))

(provide 'traceforge-rename)
;;; traceforge-rename.el ends here
