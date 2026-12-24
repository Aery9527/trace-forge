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

(defun traceforge-navigation--stop ()
  "工作台關閉時停用導覽。"
  (traceforge-navigation-mode -1))

(define-minor-mode traceforge-navigation-mode
  "在目前工作台記錄可返回與前進的文件位置。"
  :global t :group 'frames
  (if traceforge-navigation-mode
      (add-hook 'traceforge-workbench-stop-hook #'traceforge-navigation--stop)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-navigation--stop)
    (setq traceforge-navigation--back nil traceforge-navigation--forward nil)))

(defun traceforge-navigation--coordinate (pos)
  "取得 POS 的行與行內字元數，皆從零起算。"
  (save-excursion
    (goto-char pos)
    (cons (1- (line-number-at-pos)) (- pos (line-beginning-position)))))

(defun traceforge-navigation--capture ()
  "記錄中央文件在完整檔案中的位置，沒有本機文件時回傳 nil。"
  (when-let* ((editor (and traceforge-navigation-mode (traceforge-workbench-editor-window)))
              (buffer (window-buffer editor))
              ((memq buffer (traceforge-workbench-tabs)))
              (file (buffer-file-name buffer))
              ((ignore-error user-error (traceforge-trust-directory file))))
    (with-current-buffer buffer
      (save-restriction
        (widen)
        (make-traceforge-place
         :file (substring-no-properties file)
         :cursor (traceforge-navigation--coordinate (window-point editor))
         :anchor (when (use-region-p) (traceforge-navigation--coordinate (mark)))
         :top (line-number-at-pos (window-start editor))
         :read-only buffer-read-only)))))

(defun traceforge-navigation--push (place stack)
  "將非空的 PLACE 加到 STACK 前端，保留最近的位置。"
  (if place (cons place (seq-take stack (1- traceforge-navigation--limit))) stack))

(defun traceforge-navigation--record (before)
  "跳轉離開 BEFORE 時記錄返回位置並清空前進清單。"
  (when-let* ((after (and before (traceforge-navigation--capture))))
    (unless (and (equal (traceforge-place-file before) (traceforge-place-file after))
                 (equal (traceforge-place-cursor before) (traceforge-place-cursor after)))
      (setq traceforge-navigation--back (traceforge-navigation--push before traceforge-navigation--back)
            traceforge-navigation--forward nil))))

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
