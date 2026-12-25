;;; traceforge-terminal-view.el --- 終端操作介面 -*- lexical-binding: t; -*-

(require 'traceforge-actions)
(require 'traceforge-popup)
(require 'traceforge-terminal-session)
(declare-function eat-term-make-keymap "eat" (input-command categories exceptions))

(defvar-local traceforge-terminal-view--notify nil "收合或結束的通知函式。")
(defvar-local traceforge-terminal-view--active nil "本次操作介面的識別子。")
(defvar-local traceforge-terminal-view--maps nil "僅供目前緩衝區使用的優先鍵位。")
(defvar-local traceforge-terminal-view--size nil "上次送給主控台的欄列。")
(defvar traceforge-terminal-view--shell-map nil "首次開啟後共用的終端按鍵。")
(defconst traceforge-terminal-view--actions
  '("ActivateTerminalToolWindow" "ActivateProjectToolWindow" "ActivateFindToolWindow"
    "ActivateProblemsViewToolWindow" "HideActiveWindow" "FindInPath"
    "GotoClass" "GotoFile" "GotoSymbol" "GotoAction" "ShowSettings")
  "可在終端以目前方案呼叫的工作台動作。")

(defun traceforge-terminal-view--copy ()
  "將選取的終端文字複製到剪貼簿並取消選取。"
  (interactive)
  (when (use-region-p)
    (kill-new (traceforge-terminal-session-copy-text (region-beginning) (region-end)))
    (deactivate-mark)))

(defun traceforge-terminal-view--interrupt ()
  "有選取時複製，平時中斷。"
  (interactive)
  (if (use-region-p) (traceforge-terminal-view--copy)
    (deactivate-mark)
    (traceforge-terminal-session-send-event ?\C-c)))

(defun traceforge-terminal-view--paste ()
  "只貼上目前剪貼簿中的文字。"
  (interactive)
  (let ((text (gui-get-selection 'CLIPBOARD)))
    (when (and (stringp text) (not (string-empty-p text)))
      (deactivate-mark)
      (traceforge-terminal-session-paste text))))

(defun traceforge-terminal-view--input ()
  "將實體鍵或字元交給終端，還原由 ESC 前綴轉換的 Alt 修飾鍵。"
  (interactive)
  (deactivate-mark)
  (let* ((keys (this-command-keys-vector))
         (event (if (and (> (length keys) 1) (eq (aref keys (- (length keys) 2)) meta-prefix-char))
                    (event-convert-list (list 'meta last-command-event))
                  last-command-event)))
    (traceforge-terminal-session-send-event event)))

(defconst traceforge-terminal-view--fixed
  (define-keymap "C-c" #'traceforge-terminal-view--interrupt "C-<insert>" #'traceforge-terminal-view--copy
                 "C-v" #'traceforge-terminal-view--paste "S-<insert>" #'traceforge-terminal-view--paste
                 "<mouse-2>" #'ignore "<down-mouse-2>" #'ignore "<mouse-3>" #'ignore "<down-mouse-3>" #'ignore
                 "<traceforge-double-shift>" #'ignore "M-<f4>" #'traceforge-actions-close-window)
  "終端保留的實體鍵和滑鼠操作。")

(defun traceforge-terminal-view--function-keys (map)
  "在 MAP 補上 eat 以 F13 至 F60 表示的修飾功能鍵。"
  (pcase-dolist (`(,modifiers . ,offset) '(("S-" . 12) ("C-" . 24) ("C-S-" . 36) ("M-" . 48)))
    (dotimes (index 12)
      (let ((event (intern (format "f%d" (+ offset index 1)))))
        (keymap-set map (format "%s<f%d>" modifiers (1+ index))
                    (lambda ()
                      (interactive)
                      (deactivate-mark)
                      (traceforge-terminal-session-send-event event)))))))

(defun traceforge-terminal-view--shell ()
  "產生終端輸入表，保留滑鼠選取與捲動。"
  (or traceforge-terminal-view--shell-map
      (let* ((input #'traceforge-terminal-view--input)
             (map (eat-term-make-keymap input '(:ascii :arrow :navigation :function) nil)))
        (dolist (key '([escape] [return] [tab] [backspace])) (define-key map key input))
        (traceforge-terminal-view--function-keys map)
        (cl-loop for code from 32 to 126 do (define-key map (vector code) input))
        (setq traceforge-terminal-view--shell-map map))))

(defun traceforge-terminal-view--bind (map id)
  "把動作 ID 在目前方案的所有鍵位放入 MAP。"
  (let ((command (if (equal id "CloseContent") #'traceforge-terminal-view--ask
                   (lambda () (interactive) (traceforge-actions-execute id)))))
    (dolist (key (traceforge-actions-keys id)) (keymap-set map key command))))

(defun traceforge-terminal-view--bindings ()
  "只綁定已登記的動作，保留目前方案的多鍵組合。"
  (let ((map (make-sparse-keymap)) (catalog (traceforge-actions-catalog)))
    (dolist (id (cons "CloseContent" traceforge-terminal-view--actions))
      (when (eq 'global (cdr (assoc id catalog))) (traceforge-terminal-view--bind map id)))
    (make-composed-keymap (list traceforge-terminal-view--fixed map (traceforge-terminal-view--shell)))))

(defun traceforge-terminal-view--dimensions (window)
  "取得 WINDOW 目前可用的欄列。"
  (cons (window-max-chars-per-line window) (window-body-height window)))

(defun traceforge-terminal-view--resize (window)
  "只在 WINDOW 顯示本終端並改變尺寸時通知連線。"
  (when (and traceforge-terminal-view--active (eq window (get-buffer-window (current-buffer) (window-frame window)))
             (traceforge-terminal-session-live-p))
    (let ((size (traceforge-terminal-view--dimensions window)))
      (unless (or (equal traceforge-terminal-view--size size) (<= (car size) 0) (<= (cdr size) 0))
        (traceforge-terminal-session-resize (car size) (cdr size))
        (setq traceforge-terminal-view--size size)))))

(defun traceforge-terminal-view-refresh ()
  "依目前方案重建按鍵，依可見尺寸調整終端。"
  (when traceforge-terminal-view--active
    (setq traceforge-terminal-view--maps
          (list (cons 'traceforge-terminal-view--active (traceforge-terminal-view--bindings))))
    (when-let* ((window (get-buffer-window))) (traceforge-terminal-view--resize window))))

(defun traceforge-terminal-view--focus (window)
  "WINDOW 取得焦點時更新內容。"
  (when (eq window (frame-selected-window (window-frame window)))
    (traceforge-terminal-view-refresh)))

(defconst traceforge-terminal-view--font '(:family "Segoe UI" :height 105)
  "標題及確認視窗的介面字型。")

(defun traceforge-terminal-view--hide ()
  "請呼叫端收合目前窗格，保留工作階段。"
  (interactive)
  (when traceforge-terminal-view--notify (funcall traceforge-terminal-view--notify 'hide nil)))

(defun traceforge-terminal-view--invoke (owner command)
  "在標題所屬的 OWNER 執行 COMMAND，保留命令開啟的新視窗焦點。"
  (when (buffer-live-p owner)
    (let ((origin (selected-window)))
      (with-current-buffer owner (funcall command))
      (unless (eq origin (selected-window)) (set-buffer (window-buffer))))))

(defun traceforge-terminal-view--button (text hint command)
  "建立標題按鈕 TEXT，顯示 HINT 並執行 COMMAND。"
  (let ((owner (current-buffer)))
    (propertize text 'mouse-face 'highlight 'help-echo hint 'pointer 'hand 'local-map
                (define-keymap "<header-line> <down-mouse-1>" #'ignore
                               "<header-line> <mouse-1>" (lambda () (interactive)
                                                          (traceforge-terminal-view--invoke owner command))))))

(defun traceforge-terminal-view--header ()
  "繪製工具標題與目前分頁，配色跟隨工作台。"
  (let ((style (list traceforge-terminal-view--font '(:inherit tab-line-tab-current :box nil))))
    (concat (propertize " " 'display '(space :height 1.75 :ascent 70 :width 0.5))
            (propertize "  Terminal    " 'face (list 'bold traceforge-terminal-view--font))
            (propertize "   Local  " 'face style)
            (propertize (traceforge-terminal-view--button " ×  " "Close Tab" #'traceforge-terminal-view--ask)
                        'face style)
            (propertize " " 'display '(space :align-to (- right 5)))
            (propertize (traceforge-terminal-view--button "  −  " "Hide" #'traceforge-terminal-view--hide)
                        'face traceforge-terminal-view--font))))

(defvar traceforge-terminal-view--frame nil "目前的關閉確認窗。")
(defvar traceforge-terminal-view--dialog nil "確認窗專用的緩衝區。")
(defvar traceforge-terminal-view--owner nil "開啟確認的緩衝區和識別子。")
(defvar traceforge-terminal-view--terminate nil "確認窗中是否選取 Terminate。")
(defconst traceforge-terminal-view--title "Process 'Local' Is Running" "單一分頁的確認標題。")

(defun traceforge-terminal-view--choice (name terminate)
  "顯示名為 NAME 的按鈕。TERMINATE 表示要結束工作階段。"
  (let* ((selected (eq terminate traceforge-terminal-view--terminate))
         (accent (face-foreground 'traceforge-appearance-warning-link nil t))
         (face (if selected
                   `(:foreground ,(face-background 'header-line nil t) :background ,accent
                     :box (:line-width 5 :color ,accent))
                 `(:inherit tab-line-tab-current
                   :box (:line-width 5 :color ,(face-background 'tab-line-tab-current nil t))))))
    (propertize (concat "   " name "   ") 'face (list face traceforge-terminal-view--font)
                'traceforge-terminal-choice (if terminate 'terminate 'cancel)
                'mouse-face 'highlight 'pointer 'hand)))

(defun traceforge-terminal-view--paint ()
  "重排關閉確認內容與按鈕。"
  (traceforge-popup-size traceforge-terminal-view--frame '(430 . 146))
  (with-current-buffer traceforge-terminal-view--dialog
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert "\n     " (propertize traceforge-terminal-view--title 'face 'bold)
              "\n\n     Do you want to terminate the process 'Local'?\n\n"
              (propertize " " 'display `(space :align-to (- right (,(traceforge-popup-px 200)))))
              (traceforge-terminal-view--choice "Terminate" t)
              "     " (traceforge-terminal-view--choice "Cancel" nil))
      (goto-char 1))))

(defun traceforge-terminal-view--cleanup ()
  "外部關閉也只釋放確認窗，不授權停止。"
  (let ((buffer traceforge-terminal-view--dialog))
    (setq traceforge-terminal-view--frame nil traceforge-terminal-view--dialog nil
          traceforge-terminal-view--owner nil traceforge-terminal-view--terminate nil)
    (when (buffer-live-p buffer) (kill-buffer buffer))))

(defun traceforge-terminal-view--cancel ()
  "取消確認，恢復原焦點。"
  (interactive)
  (when traceforge-terminal-view--frame (traceforge-popup-close traceforge-terminal-view--frame)))

(defun traceforge-terminal-view--move ()
  "在兩個決定之間切換焦點。"
  (interactive)
  (setq traceforge-terminal-view--terminate (not traceforge-terminal-view--terminate))
  (traceforge-terminal-view--paint))

(defun traceforge-terminal-view--choose ()
  "關閉確認後，只對原本的工作階段套用決定。"
  (interactive)
  (let ((owner traceforge-terminal-view--owner)
        (terminate traceforge-terminal-view--terminate))
    (traceforge-terminal-view--cancel)
    (when (and terminate (buffer-live-p (car owner)))
      (with-current-buffer (car owner)
        (when (eq (cdr owner) traceforge-terminal-view--active)
          (traceforge-terminal-view--end nil))))))

(defun traceforge-terminal-view--click ()
  "依點擊處執行所選的決定。"
  (interactive)
  (let ((index (posn-point (event-end last-input-event))))
    (when (integerp index)
      (when-let* ((choice (get-text-property index 'traceforge-terminal-choice traceforge-terminal-view--dialog)))
        (setq traceforge-terminal-view--terminate (eq choice 'terminate))
        (traceforge-terminal-view--choose)))))

(defconst traceforge-terminal-view--response
  (define-keymap "<escape>" #'traceforge-terminal-view--cancel "M-<f4>" #'traceforge-terminal-view--cancel
                 "<left>" #'traceforge-terminal-view--move "<right>" #'traceforge-terminal-view--move
                 "<tab>" #'traceforge-terminal-view--move "<backtab>" #'traceforge-terminal-view--move
                 "S-<tab>" #'traceforge-terminal-view--move "<return>" #'traceforge-terminal-view--choose
                 "SPC" #'traceforge-terminal-view--choose "<mouse-1>" #'traceforge-terminal-view--click)
  "只接受確認所需的按鍵與點擊。")

(defun traceforge-terminal-view--ask ()
  "要求使用者確認是否結束目前終端。"
  (interactive)
  (when (and traceforge-terminal-view--active (not traceforge-terminal-view--frame))
    (let ((frame (traceforge-popup-create traceforge-terminal-view--title
                                          #'traceforge-terminal-view--cleanup
                                          #'traceforge-terminal-view--paint))
          ready)
      (unwind-protect
          (progn
            (setq traceforge-terminal-view--frame frame traceforge-terminal-view--terminate t
                  traceforge-terminal-view--owner (cons (current-buffer) traceforge-terminal-view--active)
                  traceforge-terminal-view--dialog (generate-new-buffer " *Terminal Close*"))
            (with-current-buffer traceforge-terminal-view--dialog
              (special-mode)
              (setq-local cursor-type nil mode-line-format nil header-line-format nil
                          display-line-numbers nil truncate-lines t)
              (face-remap-add-relative 'default traceforge-terminal-view--font 'mode-line))
            (set-window-buffer (frame-selected-window frame) traceforge-terminal-view--dialog)
            (traceforge-terminal-view--paint)
            (traceforge-popup-show frame traceforge-terminal-view--response)
            (setq ready t))
        (unless ready (traceforge-terminal-view--cancel))))))

(define-derived-mode traceforge-terminal-view-mode special-mode "Terminal"
  "在專用緩衝區顯示互動終端。"
  (setq-local header-line-format '(:eval (traceforge-terminal-view--header))
              mode-line-format nil tab-line-format nil display-line-numbers nil
              truncate-lines t bidi-display-reordering nil
              filter-buffer-substring-function #'traceforge-terminal-view--plain)
  (traceforge-actions-suspend 'keys))

(defun traceforge-terminal-view--plain (start end &optional _delete)
  "傳回 START 到 END 的純文字，供滑鼠選取使用。"
  (traceforge-terminal-session-copy-text start end))

(defun traceforge-terminal-view-stop ()
  "撤回確認並釋放目前緩衝區的終端，不通知呼叫端。"
  (when traceforge-terminal-view--active
    (let ((owner (eq traceforge-terminal-view--active (cdr traceforge-terminal-view--owner))))
      (setq traceforge-terminal-view--active nil traceforge-terminal-view--maps nil
            traceforge-terminal-view--notify nil traceforge-terminal-view--size nil)
      (remove-hook 'kill-buffer-hook #'traceforge-terminal-view-stop t)
      (remove-hook 'change-major-mode-hook #'traceforge-terminal-view-stop t)
      (remove-hook 'window-selection-change-functions #'traceforge-terminal-view--focus t)
      (remove-hook 'window-size-change-functions #'traceforge-terminal-view--resize t)
      (kill-local-variable 'emulation-mode-map-alists)
      (traceforge-actions-suspend nil)
      (traceforge-terminal-session-stop)
      (when owner (save-current-buffer (traceforge-terminal-view--cancel))))))

(defun traceforge-terminal-view--end (reason)
  "釋放所有資源後通知呼叫端結束原因 REASON。"
  (when-let* ((notify traceforge-terminal-view--notify))
    (traceforge-terminal-view-stop)
    (funcall notify 'close reason)))

(defun traceforge-terminal-view-open (root source notify)
  "在已授信的專案 ROOT，以原始碼目錄 SOURCE 開啟終端，收合或結束時呼叫 NOTIFY。"
  (let ((window (get-buffer-window)) ready)
    (unless (and window (zerop (buffer-size)) (not buffer-file-name)
                 (not (get-buffer-process (current-buffer))) (not traceforge-terminal-view--active)
                 (functionp notify))
      (user-error "需要顯示中的空白專用緩衝區和通知函式"))
    (traceforge-terminal-view-mode)
    (setq traceforge-terminal-view--active (make-symbol "terminal"))
    (unwind-protect
        (progn
          (setq traceforge-terminal-view--size (traceforge-terminal-view--dimensions window))
          (traceforge-terminal-session-start root source #'traceforge-terminal-view--end)
          (traceforge-terminal-view-refresh)
          (setq-local emulation-mode-map-alists
                      (cons 'traceforge-terminal-view--maps emulation-mode-map-alists))
          (add-hook 'window-size-change-functions #'traceforge-terminal-view--resize nil t)
          (add-hook 'window-selection-change-functions #'traceforge-terminal-view--focus nil t)
          (add-hook 'change-major-mode-hook #'traceforge-terminal-view-stop -80 t)
          (add-hook 'kill-buffer-hook #'traceforge-terminal-view-stop -80 t)
          (setq traceforge-terminal-view--notify notify ready t))
      (unless ready (traceforge-terminal-view-stop)))))

(provide 'traceforge-terminal-view)
;;; traceforge-terminal-view.el ends here
