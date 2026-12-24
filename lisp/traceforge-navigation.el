;;; traceforge-navigation.el --- 文件跳轉 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-trust)
(require 'traceforge-workbench)

(cl-defstruct traceforge-place
  "瀏覽過的文件、游標、選取另一端、可見頂行與唯讀狀態。"
  file cursor anchor top read-only)

(defconst traceforge-navigation--limit 100 "單一方向保留的位置數量。")
(defvar traceforge-navigation--back nil "可返回的位置，最近的在前。")
(defvar traceforge-navigation--forward nil "可前進的位置，最近的在前。")

(cl-defstruct traceforge-origin
  "命令前的中央文件與原始字元位置，關閉前才預先換算成 PLACE。"
  buffer file cursor anchor top read-only depth kind place)

(defvar traceforge-navigation--pending nil "最外層命令開始時的文件位置。")
(defvar traceforge-navigation--press nil "尚未放開左鍵時的原始位置。")

(defun traceforge-navigation--clear ()
  "取消目前命令與滑鼠按下時的暫存位置。"
  (setq traceforge-navigation--pending nil traceforge-navigation--press nil))

(defun traceforge-navigation--stop ()
  "工作台關閉時停用導覽。"
  (traceforge-navigation-mode -1))

(define-minor-mode traceforge-navigation-mode
  "在目前工作台記錄可返回與前進的文件位置。"
  :global t :group 'frames
  (if traceforge-navigation-mode
      (progn
        (add-hook 'traceforge-workbench-stop-hook #'traceforge-navigation--stop)
        (add-hook 'pre-command-hook #'traceforge-navigation--before -80)
        (add-hook 'kill-buffer-hook #'traceforge-navigation--closing)
        (add-hook 'post-command-hook #'traceforge-navigation--after))
    (remove-hook 'pre-command-hook #'traceforge-navigation--before)
    (remove-hook 'post-command-hook #'traceforge-navigation--after)
    (remove-hook 'kill-buffer-hook #'traceforge-navigation--closing)
    (traceforge-navigation--clear)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-navigation--stop)
    (setq traceforge-navigation--back nil traceforge-navigation--forward nil)))

(defun traceforge-navigation--coordinate (pos)
  "取得 POS 的行與行內字元數，皆從零起算。"
  (save-excursion
    (goto-char pos)
    (cons (1- (line-number-at-pos)) (- (point) (line-beginning-position)))))

(defun traceforge-navigation--kind (editor)
  "辨認從 EDITOR 觸發的同檔移動。"
  (when (and (eq editor (selected-window))
             (memq this-command '(beginning-of-buffer end-of-buffer traceforge-find-next)))
    'move))

(defun traceforge-navigation--origin (editor)
  "取得 EDITOR 內文件的原始位置，避免每次輸入都計算行號。"
  (with-current-buffer (window-buffer editor)
    (when buffer-file-name
      (make-traceforge-origin
       :buffer (current-buffer) :file buffer-file-name
       :cursor (window-point editor) :anchor (and (use-region-p) (mark))
       :top (window-start editor) :read-only buffer-read-only
       :kind (traceforge-navigation--kind editor) :depth (recursion-depth)))))

(defun traceforge-navigation--place (origin)
  "將仍開啟的本機文件 ORIGIN 轉為全檔行欄。"
  (let ((buffer (traceforge-origin-buffer origin))
        (file (traceforge-origin-file origin))
        (anchor (traceforge-origin-anchor origin)))
    (when (and (memq buffer (traceforge-workbench-tabs))
               (ignore-error user-error (traceforge-trust-directory file)))
      (with-current-buffer buffer
        (save-restriction
          (widen)
          (make-traceforge-place
           :file (substring-no-properties file)
           :cursor (traceforge-navigation--coordinate (traceforge-origin-cursor origin))
           :anchor (and anchor (traceforge-navigation--coordinate anchor))
           :top (line-number-at-pos (min (point-max) (traceforge-origin-top origin)))
           :read-only (traceforge-origin-read-only origin)))))))

(defun traceforge-navigation--capture ()
  "記錄中央文件在完整檔案中的位置，沒有本機文件時回傳 nil。"
  (when-let* ((editor (and traceforge-navigation-mode (traceforge-workbench-editor-window)))
              (origin (traceforge-navigation--origin editor)))
    (traceforge-navigation--place origin)))

(defun traceforge-navigation--push (place stack)
  "將非空的 PLACE 加到 STACK 前端，保留最近的位置。"
  (if place (cons place (seq-take stack (1- traceforge-navigation--limit))) stack))

(defun traceforge-navigation--remember (place)
  "記錄離開的 PLACE 並清空前進清單。"
  (when place
    (setq traceforge-navigation--back (traceforge-navigation--push place traceforge-navigation--back)
          traceforge-navigation--forward nil)))

(defun traceforge-navigation--observe (function)
  "執行觀察函式 FUNCTION，錯誤時放棄本次紀錄並避免掛鉤被移除。"
  (condition-case err
      (funcall function)
    (error (traceforge-navigation--clear)
           (message "無法記錄導覽位置，%s" (error-message-string err)))))

(defun traceforge-navigation--input (editor)
  "在 EDITOR 放開左鍵時沿用按下前的位置，拖曳選取則放棄。"
  (let ((origin (traceforge-navigation--origin editor))
        (press traceforge-navigation--press)
        (event (car-safe last-command-event)))
    (unless (eq event 'mouse-movement) (setq traceforge-navigation--press nil))
    (cond
     ((and origin (eq this-command 'mouse-drag-region) (eq event 'down-mouse-1)
           (eq editor (posn-window (event-start last-command-event))))
      (setq traceforge-navigation--press origin))
     ((and press (eq this-command 'mouse-set-point) (eq event 'mouse-1)
           (eq editor (posn-window (event-start last-command-event)))
           (eq (traceforge-origin-buffer press) (window-buffer editor))
           (= (traceforge-origin-depth press) (recursion-depth)))
      (setf (traceforge-origin-kind press) 'click)
      press)
     (t origin))))

(defun traceforge-navigation--begin ()
  "只保留最外層命令開始時的文件位置。"
  (let ((pending traceforge-navigation--pending))
    (unless (and pending (> (recursion-depth) (traceforge-origin-depth pending)))
      (setq traceforge-navigation--pending
            (when-let* ((editor (traceforge-workbench-editor-window)))
              (traceforge-navigation--input editor))))))

(defun traceforge-navigation--moved (origin editor)
  "判斷 EDITOR 的文件或指定命令的游標是否已離開 ORIGIN。"
  (or (not (eq (traceforge-origin-buffer origin) (window-buffer editor)))
      (pcase (traceforge-origin-kind origin)
        ('move (/= (traceforge-origin-cursor origin) (window-point editor)))
        ('click
         (with-current-buffer (window-buffer editor)
           (save-excursion
             (goto-char (window-point editor))
             (not (<= (line-beginning-position) (traceforge-origin-cursor origin)
                      (line-end-position)))))))))

(defun traceforge-navigation--finish ()
  "命令結束時記錄離開的分頁或指定的移動。"
  (when-let* ((origin traceforge-navigation--pending)
              ((= (traceforge-origin-depth origin) (recursion-depth)))
              (editor (traceforge-workbench-editor-window)))
    (setq traceforge-navigation--pending nil)
    (when (traceforge-navigation--moved origin editor)
      (traceforge-navigation--remember
       (or (traceforge-origin-place origin) (traceforge-navigation--place origin))))))

(defun traceforge-navigation--closing ()
  "在離開的文件銷毀前換算行欄，分頁確實改變後才記錄。"
  (when-let* ((origin traceforge-navigation--pending)
              ((eq (traceforge-origin-buffer origin) (current-buffer))))
    (traceforge-navigation--observe
     (lambda () (setf (traceforge-origin-place origin) (traceforge-navigation--place origin))))))

(defun traceforge-navigation--before ()
  "在編輯與選取狀態改變前擷取位置。"
  (traceforge-navigation--observe #'traceforge-navigation--begin))

(defun traceforge-navigation--after ()
  "在命令結束後判斷是否需要記錄。"
  (traceforge-navigation--observe #'traceforge-navigation--finish))

(defun traceforge-navigation--record (before)
  "跳轉離開 BEFORE 時記錄返回位置並清空前進清單。"
  (when-let* ((after (and before (traceforge-navigation--capture))))
    (unless (and (equal (traceforge-place-file before) (traceforge-place-file after))
                 (equal (traceforge-place-cursor before) (traceforge-place-cursor after)))
      (traceforge-navigation--remember before))))

(defun traceforge-navigation--visit (file read-only)
  "開啟 FILE，僅對新開啟的文件套用 READ-ONLY 限制。"
  (let ((existing (and read-only (find-buffer-visiting file)))
        (query-about-changed-file nil)
        (revert-without-query nil))
    (traceforge-workbench-open file)
    (when (and read-only (not (eq existing (current-buffer))))
      (read-only-mode 1))))

(defun traceforge-navigation--open (file)
  "在中央開啟 FILE，專案外只接受 Go 檔，首次開啟時設為唯讀。"
  (let* ((root (or (traceforge-workbench-root) (user-error "工作台尚未啟動")))
         (outside (not (string-prefix-p (traceforge-trust-directory root)
                                        (traceforge-trust-directory file) t))))
    (when (and outside (not (string-suffix-p ".go" file t)))
      (user-error "專案外只可跳到 Go 來源檔"))
    (traceforge-navigation--visit file outside)))

(defun traceforge-navigation--target (position coding)
  "從完整文件起算 POSITION 的行，使用 CODING 換算欄位，保留原游標。"
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      ;; 最後一行沒有換行時，forward-line 也可能回傳零並停在行尾。
      (unless (and (zerop (forward-line (car position))) (bolp))
        (user-error "目標行不存在，檔案可能已變更"))
      (funcall coding (cdr position))
      (point))))

(defun traceforge-navigation-jump (file position coding)
  "在工作台開啟 FILE，依 CODING 移到 POSITION 指定的零起算行與欄。"
  (traceforge-navigation--clear)
  (cl-check-type file string)
  (cl-check-type position cons)
  (cl-check-type (car position) (satisfies natnump))
  (cl-check-type (cdr position) (satisfies natnump))
  (cl-check-type coding function)
  (let ((before (traceforge-navigation--capture)))
    (unwind-protect
        (progn
          (traceforge-navigation--open file)
          (let ((target (traceforge-navigation--target position coding)))
            (unless (<= (point-min) target (point-max)) (widen))
            (goto-char target)
            (deactivate-mark)
            (unless (pos-visible-in-window-p target) (recenter))))
      (traceforge-navigation--record before))))

(defun traceforge-navigation--resolve (coordinate)
  "依 COORDINATE 找到全檔位置，超出時停在最後一行或行尾。"
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (if (and (zerop (forward-line (car coordinate))) (bolp))
          (min (line-end-position) (+ (point) (cdr coordinate)))
        (point-max)))))

(defun traceforge-navigation--restore (place)
  "還原 PLACE 的游標、選取與可見頂行。"
  (let* ((cursor (traceforge-navigation--resolve (traceforge-place-cursor place)))
         (mark-position (traceforge-place-anchor place))
         (anchor (and mark-position (traceforge-navigation--resolve mark-position)))
         (top (traceforge-navigation--resolve (cons (1- (traceforge-place-top place)) 0))))
    (unless (and (<= (point-min) cursor (point-max))
                 (or (not anchor) (<= (point-min) anchor (point-max))))
      (widen))
    (goto-char cursor)
    (if (and anchor (/= cursor anchor))
        (push-mark anchor t t)
      (deactivate-mark))
    (if (or (= top (point-max)) (> top cursor))
        (recenter)
      (set-window-start nil (max (point-min) top))
      (unless (pos-visible-in-window-p cursor) (recenter)))))

(defun traceforge-navigation--move (forward)
  "FORWARD 非空時前進，否則返回。開檔失敗時保留兩份清單。"
  (traceforge-navigation--clear)
  (let* ((from (if forward traceforge-navigation--forward traceforge-navigation--back))
         (to (if forward traceforge-navigation--back traceforge-navigation--forward))
         (place (car from))
         (file (and place (traceforge-place-file place))))
    (when (and traceforge-navigation-mode file)
      (when (and (file-regular-p file) (file-readable-p file))
        (setq to (traceforge-navigation--push (traceforge-navigation--capture) to))
        (traceforge-navigation--visit file (traceforge-place-read-only place))
        (traceforge-navigation--restore place))
      (when traceforge-navigation-mode
        (setq traceforge-navigation--back (if forward to (cdr from))
              traceforge-navigation--forward (if forward (cdr from) to))))))

(defun traceforge-navigation-back ()
  "回到前一個位置。沒有紀錄時不移動。"
  (interactive)
  (traceforge-navigation--move nil))

(defun traceforge-navigation-forward ()
  "前往下一個位置。沒有紀錄時不移動。"
  (interactive)
  (traceforge-navigation--move t))

(provide 'traceforge-navigation)
;;; traceforge-navigation.el ends here
