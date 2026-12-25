;;; code-mereology-leaf: lisp/sd-leaf-popup.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-popup)

(defconst tf-popup-title "Test" "測試用子視窗標題。")
(defconst tf-popup-size '(510 . 320) "標準邏輯尺寸。")
(defconst tf-popup-trim 87 "縮短時的邏輯高度。")
(defconst tf-popup-failure "測試中斷" "注入的錯誤訊息。")
(defvar tf-popup-frames nil "本次測試建立的子視窗。")

(defmacro tf-popup (&rest body)
  "在原生主視窗執行 BODY，最後還原焦點與佈局。"
  (declare (indent 0))
  `(let ((home (selected-frame)) (origin (selected-window))
         (tf-popup-frames nil) (calls 0) (changes 0))
     (unwind-protect
         (save-window-excursion ,@body)
       (dolist (frame tf-popup-frames)
         (when (frame-live-p frame) (traceforge-popup-close frame)))
       (make-frame-visible home)
       (select-frame-set-input-focus home))))

(defun tf-popup-create (cleanup resize)
  "建立接受 CLEANUP 及 RESIZE 的子視窗，加入測試清理清單。"
  (let ((frame (traceforge-popup-create tf-popup-title cleanup resize)))
    (push frame tf-popup-frames)
    frame))

(defmacro tf-popup-ready ()
  "建立並顯示彈窗，記下清理與重排次數。"
  `(let ((frame (tf-popup-create (lambda () (cl-incf calls)) (lambda () (cl-incf changes)))))
     (traceforge-popup-size frame tf-popup-size)
     (traceforge-popup-show frame)
     frame))

(defun tf-popup-wait (ready)
  "處理 Windows 事件直到 READY 或逾時。"
  (let ((limit (+ (float-time) 3)))
    (while (and (not (funcall ready)) (< (float-time) limit))
      (accept-process-output nil 0.02)
      (redisplay t))
    (should (funcall ready))))

(defun tf-popup-monitors ()
  "取得彈窗模組掛在主視窗上的監看函式和計時器。"
  (seq-filter (lambda (fn) (and (symbolp fn) (string-prefix-p "traceforge-popup-" (symbol-name fn))))
              (append pre-command-hook post-command-hook window-size-change-functions (mapcar #'timer--function timer-list))))

(defun tf-popup-switch (frame)
  "處理切至 FRAME 的事件並執行命令結束時的監看。"
  (let ((this-command #'handle-switch-frame)
        (last-input-event (list 'switch-frame frame)))
    (handle-switch-frame last-input-event)
    (run-hooks 'post-command-hook)))

(ert-deftest tf-popup-route-lifetime ()
  "開窗後轉送主視窗的輸入，暫時選取主視窗不改變轉送，重開不殘留。"
  (tf-popup
    (dotimes (_ 2)
      (let ((frame (tf-popup-ready)))
        (should (eq (frame-focus home) frame))
        (with-selected-frame home (should (eq (selected-frame) home)))
        (should (eq (frame-focus home) frame))
        (traceforge-popup-close frame)
        (should-not (frame-focus home))
        (should-not (tf-popup-monitors))))))

(ert-deftest tf-popup-route-input ()
  "重啟主視窗後焦點回到查詢，後續文字不改變原文件。"
  (tf-popup
    (let* ((source (current-buffer)) (tick (buffer-chars-modified-tick))
           (frame (tf-popup-ready)) (query (generate-new-buffer " *Test query*")))
      (unwind-protect
          (progn
            (switch-to-buffer query)
            (insert "xyz")
            (goto-char 2)
            (push-mark (point-max) t t)
            (tf-popup-switch home)
            (should (eq (selected-frame) frame))
            (should (eq (frame-focus home) frame))
            (should (eq query (current-buffer)))
            (should (= 2 (point)))
            (should (and mark-active (= 4 (mark))))
            (deactivate-mark)
            (execute-kbd-macro "he")
            (should (equal (buffer-string) "xheyz"))
            (should (= tick (buffer-chars-modified-tick source))))
        (kill-buffer query)))))

(ert-deftest tf-popup-route-background ()
  "切換時只在主視窗確有系統焦點時要求移回，不搶走其他程式的焦點。"
  (tf-popup
    (let ((frame (tf-popup-ready)) requested)
      (dolist (state '(nil unknown t))
        (let ((focus (symbol-function 'frame-focus-state)))
          (setq requested nil)
          (select-frame home)
          (cl-letf (((symbol-function 'frame-focus-state)
                     (lambda (&optional target) (if (eq target home) state (funcall focus target))))
                    ((symbol-function 'x-focus-frame)
                     (lambda (target &optional _) (setq requested target))))
            (run-hooks 'post-command-hook)))
        (should (eq frame (selected-frame)))
        (should (eq frame (frame-focus home)))
        (should (eq requested (and (eq state t) frame)))))))

(ert-deftest tf-popup-route-exceptions ()
  "不打斷其他頂層視窗或小緩衝區，結束後恢復保護。"
  (tf-popup
    (let* ((frame (tf-popup-ready)) (other (make-frame '((visibility . nil)))))
      (unwind-protect
          (progn
            (select-frame other)
            (run-hooks 'post-command-hook)
            (should (eq (selected-frame) other))
            (select-frame home)
            (cl-letf (((symbol-function 'active-minibuffer-window) (lambda () (minibuffer-window home))))
              (run-hooks 'post-command-hook)
              (should (eq (selected-frame) home)))
            (run-hooks 'post-command-hook)
            (should (eq (selected-frame) frame))
            (should (eq (frame-focus home) frame))
            (select-frame home)
            (traceforge-popup-close frame)
            (should-not (frame-focus home)))
        (delete-frame other t)))))

(ert-deftest tf-popup-route-abort ()
  "轉送建立後顯示中斷，解除轉送與監看，還原原窗格。"
  (tf-popup
    (let ((frame (tf-popup-create #'ignore #'ignore))
          (redirect (symbol-function 'redirect-frame-focus)))
      (traceforge-popup-size frame tf-popup-size)
      (cl-letf (((symbol-function 'redirect-frame-focus)
                 (lambda (target &optional destination)
                   (funcall redirect target destination)
                   (when (and (eq target home) (eq destination frame)) (tf-popup-fail)))))
        (should (equal tf-popup-failure
                       (error-message-string (should-error (traceforge-popup-show frame))))))
      (should-not (frame-focus home))
      (should-not (frame-live-p frame))
      (should (eq (selected-window) origin))
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-lifecycle ()
  "建立時隱藏，顯示時移入焦點，關閉時保留原選取且只清理一次。"
  (tf-popup
    (let ((transient-mark-mode t) (deactivate-mark nil))
      (switch-to-buffer (current-buffer))
      (should (eq (current-buffer) (window-buffer origin)))
      (insert "abc")
      (push-mark (1- (point)) t t)
      (let ((point (point)) (buffer (current-buffer))
            (frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
        (should (eq (frame-parent frame) home))
        (should (eq (traceforge-popup-origin frame) origin))
        (should-not (frame-visible-p frame))
        (should (frame-parameter frame 'undecorated))
        (should (equal tf-popup-title (frame-parameter frame 'title)))
        (traceforge-popup-size frame tf-popup-size)
        (traceforge-popup-show frame)
        (should (eq (selected-frame) frame))
        (should (eq t (frame-visible-p frame)))
        (should (tf-popup-monitors))
        (traceforge-popup-close frame)
        (traceforge-popup-close frame)
        (should (= 1 calls))
        (should-not (frame-live-p frame))
        (should (eq origin (selected-window)))
        (should (eq buffer (current-buffer)))
        (should (and (use-region-p) (= point (point)) (= (mark) (1- point))))
        (should-not (tf-popup-monitors))))))

(ert-deftest tf-popup-replace ()
  "舊彈窗關閉後才建立新視窗。過期操作不得改動新視窗。"
  (tf-popup
    (let* ((a (tf-popup-ready))
           (b (tf-popup-create #'ignore #'ignore)))
      (should (= calls 1))
      (should-not (frame-live-p a))
      (should (eq origin (traceforge-popup-origin b)))
      (should (eq home (frame-parent b)))
      (traceforge-popup-close a)
      (should-error (traceforge-popup-origin a) :type 'user-error)
      (should-error (traceforge-popup-show a) :type 'user-error)
      (should-error (traceforge-popup-size a tf-popup-size) :type 'user-error)
      (should (frame-live-p b))
      (traceforge-popup-close b)
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-invalid ()
  "驗證失敗時保留原來的彈窗。"
  (tf-popup
    (let ((frame (tf-popup-ready)))
      (dolist (bad '(nil 1 "" " "))
        (should-error (traceforge-popup-create bad #'ignore #'ignore) :type 'user-error))
      (should-error (traceforge-popup-create tf-popup-title nil #'ignore) :type 'user-error)
      (should-error (traceforge-popup-create tf-popup-title #'ignore 4) :type 'user-error)
      (should-error (traceforge-popup-close home) :type 'user-error)
      (should-error (traceforge-popup-close nil) :type 'user-error)
      (should-error (traceforge-popup-px nil) :type 'user-error)
      (dolist (size '(nil (1 2) (0 . 1) (1 . -1) ("x" . 2)))
        (should-error (traceforge-popup-size frame size) :type 'user-error))
      (dolist (h '(0 1.5 321))
        (should-error (traceforge-popup-size frame tf-popup-size h) :type 'user-error))
      (should (eq frame (selected-frame)))
      (should (= 0 calls)))))

(defun tf-popup-check-center (home frame)
  "比較 HOME 和 FRAME 的中心像素，允許視窗邊框的誤差。"
  (pcase-let ((`(,x ,y ,right ,bottom) (frame-edges home 'native-edges))
              (`(,a ,b ,c ,d) (frame-edges frame 'outer-edges)))
    (should (<= x a c right))
    (should (<= y b d bottom))
    (should (<= (abs (- (+ x right) (+ a c))) 8))
    (should (<= (abs (- (+ y bottom) (+ b d))) 8))))

(defconst tf-popup-card '(275 . 150) "游標旁的彈窗邏輯尺寸。")
(defmacro tf-popup-text (&rest body)
  "在主視窗內建立可捲動的文字，執行 BODY 後還原窗格。"
  (declare (indent 0))
  `(tf-popup
     (with-temp-buffer
       (switch-to-buffer (current-buffer))
       (setq-local truncate-lines t)
       (dotimes (_ 120) (insert (make-string 240 ?x) "\n"))
       (goto-char 5)
       (redisplay t)
       ,@body)))

(defun tf-popup-check-anchor (window)
  "依 WINDOW 的實際游標和下一行座標核對錨點與讀取前後的狀態。"
  (let* ((text (window-buffer window)) (pos (window-point window))
         (body (window-absolute-body-pixel-edges window))
         (native (frame-edges (window-frame window) 'native-edges))
         (xy (posn-x-y (posn-at-point pos window)))
         (start (with-current-buffer text
                  (save-excursion (goto-char pos) (line-beginning-position))))
         (first (or (posn-at-point start window) (posn-at-point pos window)))
         (next (with-current-buffer text
                 (save-excursion
                   (goto-char pos)
                   (forward-line)
                   (posn-at-point (+ (point) (- pos start)) window))))
         (y (- (cadr body) (cadr native)))
         (x (+ (- (car body) (car native)) (car xy)))
         (state (list (current-buffer) (selected-window) (point) (mark t) mark-active
                      (window-start window) (window-hscroll window))))
    (should (equal (traceforge-popup-anchor window)
                   (list x (+ y (cdr (posn-x-y first))) (+ y (cdr (posn-x-y next))))))
    (should (= pos (window-point window)))
    (should (equal state (list (current-buffer) (selected-window) (point) (mark t) mark-active
                               (window-start window) (window-hscroll window))))))

(ert-deftest tf-popup-caret-normal ()
  "未開彈窗即可換算一般文字列，不改變選區。"
  (tf-popup-text
    (push-mark 2 t t)
    (tf-popup-check-anchor origin)))

(ert-deftest tf-popup-caret-tall ()
  "游標同列的高字會增加錨點高度。"
  (tf-popup-text
    (put-text-property 1 3 'face '(:height 2.0))
    (redisplay t)
    (tf-popup-check-anchor origin)
    (pcase-let ((`(,_ ,top ,bottom) (traceforge-popup-anchor origin)))
      (should (> (- bottom top) (frame-char-height home))))))

(ert-deftest tf-popup-caret-split ()
  "非選取的右窗格已有水平捲動。"
  (tf-popup-text
    (let ((right (split-window-right)))
      (set-window-point right 48)
      (set-window-hscroll right 20)
      (redisplay t)
      (tf-popup-check-anchor right))))

(ert-deftest tf-popup-caret-hidden ()
  "未顯示的游標不提供錨點。"
  (tf-popup-text
    (let ((right (split-window-right)))
      (redisplay t)
      (set-window-point right (point-max))
      (should-not (traceforge-popup-anchor right)))))

(ert-deftest tf-popup-caret-moved ()
  "游標移到下一列後不等重繪，仍以新位置計算。"
  (tf-popup-text
    (forward-line)
    (tf-popup-check-anchor origin)))

(ert-deftest tf-popup-caret-bars ()
  "有分頁和標頭時不重複計入高度。"
  (tf-popup-text
    (setq-local tab-line-format "Tab" header-line-format "Header")
    (forward-line)
    (redisplay t)
    (should (> (window-tab-line-height origin) 0))
    (should (> (window-header-line-height origin) 0))
    (tf-popup-check-anchor origin)))

(defconst tf-popup-anchor '(75 81 101) "內容區內的一段游標行。")
(defconst tf-popup-away 100000 "明顯超出測試主視窗的座標。")

(defun tf-popup-expect (frame x y)
  "量測 FRAME 外框，核對相對主視窗的 X、Y 及完整可見性。"
  (pcase-let ((`(,left ,top ,right ,bottom) (frame-edges (frame-parent frame) 'native-edges))
              (`(,a ,b ,c ,d) (frame-edges frame 'outer-edges)))
    (should (equal (list (- a left) (- b top)) (list x y)))
    (should (<= left a c right))
    (should (<= top b d bottom))))

(ert-deftest tf-popup-place-hidden ()
  "顯示前可先放在游標下方，直到顯示才轉送焦點。"
  (tf-popup
    (let ((frame (tf-popup-create #'ignore #'ignore)))
      (traceforge-popup-size frame tf-popup-card)
      (traceforge-popup-place frame tf-popup-anchor)
      (should-not (frame-visible-p frame))
      (should (eq (selected-frame) home))
      (should-not (frame-focus home))
      (tf-popup-expect frame 75 101)
      (traceforge-popup-show frame)
      (redisplay t)
      (tf-popup-expect frame 75 101)
      (traceforge-popup-place frame '(123 187 207))
      (should (eq (selected-frame) frame))
      (should (eq (frame-focus home) frame))
      (should (frame-visible-p frame))
      (tf-popup-expect frame 123 207)
      (traceforge-popup-size frame tf-popup-card)
      (tf-popup-check-center home frame))))

(ert-deftest tf-popup-place-edges ()
  "下方與右側剛好足夠不移位，少一個像素就翻到上方或向左移。"
  (tf-popup
    (let ((frame (tf-popup-ready)))
      (traceforge-popup-size frame tf-popup-card)
      (let* ((w (frame-outer-width frame)) (h (frame-outer-height frame))
             (x (- (frame-pixel-width home) w)) (y (- (frame-pixel-height home) h))
             (top (- y 20)))
        (traceforge-popup-place frame (list x top y))
        (tf-popup-expect frame x y)
        (traceforge-popup-place frame (list (1+ x) top (1+ y)))
        (tf-popup-expect frame x (- top h))
        (traceforge-popup-place frame '(-100 -20 -10))
        (tf-popup-expect frame 0 0)
        (traceforge-popup-place frame (make-list 3 tf-popup-away))
        (tf-popup-expect frame x y)
        (should (= w (frame-outer-width frame)))
        (should (= h (frame-outer-height frame)))))))

(ert-deftest tf-popup-place-tight ()
  "上下空間都不足時選較寬的一側，同寬時選下方。"
  (tf-popup
    (let* ((frame (tf-popup-ready)) (height (frame-pixel-height home))
           (y (- height (frame-outer-height frame))))
      (traceforge-popup-place frame (list 10 90 (- height 90)))
      (tf-popup-expect frame 10 y)
      (traceforge-popup-place frame (list 10 91 (- height 90)))
      (tf-popup-expect frame 10 0)
      (traceforge-popup-place frame (list 10 89 (- height 90)))
      (tf-popup-expect frame 10 y))))

(ert-deftest tf-popup-place-compact ()
  "縮短的彈窗以目前高度判定上下方空間。"
  (tf-popup
    (let* ((frame (tf-popup-ready)) (expanded (frame-outer-height frame)))
      (traceforge-popup-size frame tf-popup-size tf-popup-trim)
      (let* ((h (frame-outer-height frame)) (y (- (frame-pixel-height home) h)))
        (traceforge-popup-place frame (list 0 (- y 40) y))
        (should (< h expanded))
        (tf-popup-expect frame 0 y)
        (should (= h (frame-outer-height frame)))))))

(ert-deftest tf-popup-place-errors ()
  "尚未設定尺寸、參數錯誤或已過期時拒絕定位，不影響目前彈窗。"
  (tf-popup
    (let ((old (tf-popup-create #'ignore #'ignore)))
      (traceforge-popup-size old tf-popup-card)
      (traceforge-popup-place old tf-popup-anchor)
      (let ((frame (tf-popup-create #'ignore #'ignore)))
        (should-error (traceforge-popup-place frame tf-popup-anchor) :type 'user-error)
        (traceforge-popup-size frame tf-popup-card)
        (let ((before (frame-position frame)))
          (dolist (invalid '(nil "a" 5 (1 . 2) (1 2) (1 2 3 4) (a 2 3) (1 nil 3)
                             (1 2 3.0) (1 4 3)))
            (should-error (traceforge-popup-place frame invalid) :type 'user-error))
          (should-error (traceforge-popup-place old tf-popup-anchor) :type 'user-error)
          (should (equal before (frame-position frame))))))))

(ert-deftest tf-popup-place-resize ()
  "主視窗縮小後重新設定尺寸及錨點，彈窗維持完整可見。"
  (tf-popup
    (let ((frame (tf-popup-ready)) (width (frame-width home)) (height (frame-height home)))
      (traceforge-popup-place frame tf-popup-anchor)
      (unwind-protect
          (progn
            (setq changes 0)
            (set-frame-size home 70 22)
            (redisplay t)
            (tf-popup-wait (lambda () (> changes 0)))
            (traceforge-popup-size frame tf-popup-card)
            (traceforge-popup-place frame (make-list 3 tf-popup-away))
            (redisplay t)
            (tf-popup-expect frame (- (frame-pixel-width home) (frame-outer-width frame))
                             (- (frame-pixel-height home) (frame-outer-height frame))))
        (set-frame-size home width height)
        (redisplay t)))))

(ert-deftest tf-popup-size ()
  "縮短後保留上緣及寬度，回傳展開尺寸，比例按建立時的螢幕計算。"
  (tf-popup
    (let* ((frame (tf-popup-ready)) (size (traceforge-popup-size frame tf-popup-size))
           (ratio (/ (aref (font-info "Segoe UI-12") 2) 16.0))
           (top (cadr (frame-edges frame 'outer-edges))))
      (redisplay t)
      (tf-popup-check-center home frame)
      (should (= (traceforge-popup-px 100) (round (* 100 ratio))))
      (should (<= (abs (- 510 (/ (frame-outer-width frame) ratio))) 4))
      (should (<= (abs (- 320 (/ (frame-outer-height frame) ratio))) 4))
      (should (equal size (traceforge-popup-size frame tf-popup-size tf-popup-trim)))
      (redisplay t)
      (should (= top (cadr (frame-edges frame 'outer-edges))))
      (should (<= (abs (- 510 (/ (frame-outer-width frame) ratio))) 4))
      (should (<= (abs (- tf-popup-trim (/ (frame-outer-height frame) ratio))) 4)))))

(ert-deftest tf-popup-resize ()
  "主視窗變小時通知重排，縮短尺寸大於可用空間時仍限制在主視窗內。"
  (tf-popup
    (let ((frame (tf-popup-ready)) (width (frame-width home)) (height (frame-height home)))
      (unwind-protect
          (progn
            (setq changes 0)
            (set-frame-size home 44 12)
            (redisplay t)
            (tf-popup-wait (lambda () (> changes 0)))
            (let ((size (traceforge-popup-size frame '(3000 . 2400) 2200)))
              (redisplay t)
              (should (<= (car size) (frame-pixel-width home)))
              (should (<= (cdr size) (frame-pixel-height home)))
              (tf-popup-check-center home frame)))
        (set-frame-size home width height)
        (redisplay t)))))

(ert-deftest tf-popup-motion ()
  "主視窗的滑鼠移動不關窗，之後點擊仍關閉一次。"
  (tf-popup
    (let* ((frame (tf-popup-ready))
           (pos (list origin 1 '(0 . 0) 0))
           (event (list 'mouse-movement pos))
           (last-input-event event) (this-command #'ignore))
      (run-hooks 'pre-command-hook)
      (should (eq this-command #'ignore))
      (should (eq last-input-event event))
      (should (frame-live-p frame))
      (should (zerop calls))
      (setq last-input-event (list 'down-mouse-1 pos) this-command #'mouse-set-point)
      (run-hooks 'pre-command-hook)
      (should (eq this-command #'mouse-set-point))
      (should-not (frame-live-p frame))
      (should (= calls 1))
      (should (eq origin (selected-window))))))

(ert-deftest tf-popup-outside ()
  "主視窗收到滑鼠按下事件時關閉彈窗，保留原命令及事件。"
  (tf-popup
    (let* ((frame (tf-popup-ready))
           (event (list 'down-mouse-1 (list origin 1 '(0 . 0) 0)))
           (last-input-event event) (this-command #'mouse-set-point))
      (let ((last-input-event (list 'down-mouse-1 (list (frame-selected-window frame) 1 '(0 . 0) 0))))
        (run-hooks 'pre-command-hook)
        (should (frame-live-p frame))
        (should (= calls 0)))
      (run-hooks 'pre-command-hook)
      (should (eq event last-input-event))
      (should (eq this-command #'mouse-set-point))
      (should-not (frame-live-p frame))
      (should (= calls 1))
      (should (eq origin (selected-window))))))

(ert-deftest tf-popup-minimize ()
  "主視窗最小化時清理子視窗，不將主視窗自行還原。"
  (tf-popup
    (let ((frame (tf-popup-ready)))
      (iconify-frame home)
      (tf-popup-wait (lambda () (= calls 1)))
      (should-not (eq t (frame-visible-p home)))
      (should-not (frame-live-p frame))
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-lost-origin ()
  "原窗格消失時釋放子視窗。"
  (tf-popup
    (split-window-right)
    (let ((frame (tf-popup-ready)))
      (delete-window origin)
      (tf-popup-wait (lambda () (= calls 1)))
      (should-not (frame-focus home))
      (should-not (frame-live-p frame))
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-lost-child ()
  "子視窗被外部關閉時仍清理內容及監看。"
  (tf-popup
    (let ((frame (tf-popup-ready)))
      (delete-frame frame t)
      (tf-popup-wait (lambda () (= calls 1)))
      (should-not (frame-focus home))
      (traceforge-popup-close frame)
      (should (= calls 1))
      (should (eq origin (selected-window)))
      (should-not (tf-popup-monitors)))))

(defun tf-popup-fail (&rest _)
  "模擬視窗生命週期中途中斷。"
  (error "%s" tf-popup-failure))

(ert-deftest tf-popup-create-failure ()
  "無法建立子視窗時保留主視窗，不留下監看。"
  (tf-popup
    (let ((frames (frame-list)))
      (cl-letf (((symbol-function 'make-frame) #'tf-popup-fail))
        (should (equal tf-popup-failure
                       (error-message-string (should-error (tf-popup-create #'ignore #'ignore))))))
      (should (equal frames (frame-list)))
      (should (eq origin (selected-window)))
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-frame-hook-failure ()
  "建立後的擴充函式失敗時不殘留子視窗，正常重開時仍可移除一次性函式。"
  (tf-popup
    (let ((frames (frame-list)) child once)
      (unwind-protect
          (let ((after-make-frame-functions
                 (list (lambda (frame) (setq child frame) (tf-popup-fail)))))
            (should (equal tf-popup-failure
                           (error-message-string (should-error (tf-popup-create #'ignore #'ignore)))))
            (should (framep child))
            (should-not (frame-live-p child))
            (should (equal frames (frame-list)))
            (should (eq origin (selected-window)))
            (should-not traceforge-popup--frame)
            (should-not (tf-popup-monitors)))
        (when (frame-live-p child) (delete-frame child t)))
      (setq once (lambda (_frame)
                   (cl-incf calls)
                   (remove-hook 'after-make-frame-functions once)))
      (let ((after-make-frame-functions (list once)))
        (let ((frame (tf-popup-create #'ignore #'ignore)))
          (should (= calls 1))
          (should-not (memq once after-make-frame-functions))
          (traceforge-popup-close frame)
          (should-not (frame-live-p frame)))))))

(ert-deftest tf-popup-show-failure ()
  "子視窗顯示失敗時清理一次並還原焦點。"
  (tf-popup
    (let ((frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (cl-letf (((symbol-function 'make-frame-visible) #'tf-popup-fail))
        (should (equal tf-popup-failure
                       (error-message-string (should-error (traceforge-popup-show frame))))))
      (should (= 1 calls))
      (should-not (frame-live-p frame))
      (should (eq origin (selected-window)))
      (should-not (tf-popup-monitors)))))

(ert-deftest tf-popup-cleanup-failure ()
  "取代前清理失敗，還原原窗格並回報原因，不建立新的彈窗。"
  (tf-popup
    (let* ((frames (frame-list)) (frame (tf-popup-create #'tf-popup-fail #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame)
      (should (equal tf-popup-failure
                     (error-message-string (should-error (tf-popup-create #'ignore #'ignore)))))
      (should (equal frames (frame-list)))
      (should (eq origin (selected-window)))
      (should-not (tf-popup-monitors)))))

(defconst tf-popup-action "Choose" "彈窗要重新指定的動作。")
(defconst tf-popup-bindings '(("Choose" . forward-char)) "指定的互動命令。")

(ert-deftest tf-popup-guards ()
  "攔截背景命令，允許指定動作，編輯開關決定是否讓出基本編輯鍵。"
  (let ((editors '("$Copy" "$Paste" "$Cut" "$SelectAll" "$Undo" "$Redo"))
        (keys '("C-c" "C-v" "C-x" "C-a" "C-z" "C-S-z"))
        (background "Behind"))
    (unwind-protect
        (progn
          (traceforge-actions-register tf-popup-action #'ignore '(:keys ("C-k C-y")))
          (traceforge-actions-register background #'forward-char '(:keys ("C-s")))
          (cl-mapc (lambda (id key) (traceforge-actions-register id #'ignore (list :keys (list key))))
                   editors keys)
          (let ((fixed (traceforge-popup-guards tf-popup-bindings))
                (field (traceforge-popup-guards tf-popup-bindings t)))
            (dolist (map (list fixed field))
              (should (eq #'ignore (lookup-key map (kbd "C-s"))))
              (should (eq #'forward-char (lookup-key map (kbd "C-k C-y")))))
            (dolist (key keys)
              (should (eq #'ignore (lookup-key fixed (kbd key))))
              (should-not (lookup-key field (kbd key))))))
      (mapc #'traceforge-actions-unregister (append editors (list background tf-popup-action))))))

(ert-deftest tf-popup-guards-invalid ()
  "拒絕無效動作、非互動命令、同一動作重複指定或非布林的編輯開關。"
  (traceforge-actions-register tf-popup-action #'ignore nil)
  (unwind-protect
      (progn
        (dolist (wrong (list 1 '("x") '(("unknown" . ignore)) (list (cons tf-popup-action #'car))
                             (append tf-popup-bindings tf-popup-bindings)))
          (should-error (traceforge-popup-guards wrong) :type 'user-error))
        (should-error (traceforge-popup-guards nil 1) :type 'user-error))
    (traceforge-actions-unregister tf-popup-action)))

(defvar tf-popup-answers nil "記錄本次回應發生在哪個視窗。")
(defvar tf-popup-pointer nil "最近收到的完整滑鼠事件。")

(defun tf-popup-answer ()
  "記下明示的回應。"
  (interactive)
  (push (selected-frame) tf-popup-answers))

(defun tf-popup-click (event)
  "收取點擊 EVENT。"
  (interactive "e")
  (setq tf-popup-pointer event))

(defun tf-popup-response ()
  "建立只接受單一回應與取消鍵的測試表。"
  (define-keymap "<return>" #'tf-popup-answer
                 "<mouse-1>" #'tf-popup-click
                 "<escape>" #'tf-popup-answer
                 "M-<f4>" #'tf-popup-answer))

(defmacro tf-popup-modal (&rest body)
  "在有強制回應彈窗的工作階段執行 BODY。"
  (declare (indent 0))
  `(tf-popup
     (let* ((tf-popup-answers nil) (tf-popup-pointer nil)
            (map (tf-popup-response))
            (frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
       (traceforge-popup-size frame tf-popup-size)
       (traceforge-popup-show frame map)
       ,@body)))

(ert-deftest tf-popup-response-invalid ()
  "只有明確綁定 Escape 到互動命令的鍵位表才可強制回應。"
  (tf-popup
    (let ((frame (tf-popup-create #'ignore #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (dolist (bad (list t 3 (make-sparse-keymap) (define-keymap "<t>" #'ignore)
                         (define-keymap "<escape>" #'car)))
        (should-error (traceforge-popup-show frame bad) :type 'user-error)
        (should-not (frame-visible-p frame))
        (should-not (tf-popup-monitors)))
      (traceforge-popup-show frame)
      (should-error (traceforge-popup-show frame (tf-popup-response)) :type 'user-error)
      (should (eq frame (selected-frame))))))

(ert-deftest tf-popup-response-reentry ()
  "只有重傳同一回應表才不報錯，其他彈窗不得取代。"
  (tf-popup-modal
    (traceforge-popup-show frame map)
    (should-error (traceforge-popup-show frame) :type 'user-error)
    (should-error (traceforge-popup-show frame (tf-popup-response)) :type 'user-error)
    (should-error (tf-popup-create #'ignore #'ignore) :type 'user-error)
    (should (zerop calls))
    (should (eq origin (traceforge-popup-origin frame)))
    (should (eq frame (selected-frame)))
    (execute-kbd-macro [return])
    (should (equal tf-popup-answers (list frame)))))

(ert-deftest tf-popup-response-queued ()
  "一般模式保留排隊按鍵，強制回應只在首次顯示時清除。"
  (tf-popup
    (let* ((unread-command-events '(return))
           (frame (tf-popup-ready)))
      (should (memq 'return unread-command-events))
      (traceforge-popup-close frame))
    (let* ((frame (tf-popup-create #'ignore #'ignore)) (map (tf-popup-response))
           (tf-popup-answers nil) (unread-command-events '(return)))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame map)
      (should-not (memq 'return unread-command-events))
      (should-not tf-popup-answers)
      (setq unread-command-events '(return))
      (traceforge-popup-show frame map)
      (should (memq 'return unread-command-events)))))

(ert-deftest tf-popup-response-keys ()
  "攔截未指定的實體鍵、前綴與模擬模式，保留視窗切換及指定鍵。"
  (tf-popup-modal
    (let ((emulation-mode-map-alists (list (list (cons t (define-keymap "a" #'tf-popup-answer)))))
          (tick (buffer-chars-modified-tick)))
      (should (eq (key-binding [switch-frame] t) #'handle-switch-frame))
      (execute-kbd-macro (kbd "a z C-x C-f M-x <f10> M-3 C-g <tab> RET <return>"))
      (should (= tick (buffer-chars-modified-tick)))
      (should (equal tf-popup-answers (list frame)))
      (execute-kbd-macro (kbd "M-<f4> <escape>"))
      (should (equal tf-popup-answers (make-list 3 frame))))))

(ert-deftest tf-popup-response-scope ()
  "其他頂層視窗按 Enter 無效，主視窗收到第一鍵時由子視窗執行。"
  (tf-popup-modal
    (let ((other (make-frame '((visibility . nil)))))
      (unwind-protect
          (progn
            (select-frame other)
            (execute-kbd-macro [return])
            (should-not tf-popup-answers)
            (should (eq other (selected-frame)))
            (select-frame home)
            (execute-kbd-macro [return])
            (should (equal tf-popup-answers (list frame)))
            (should (eq frame (selected-frame))))
        (delete-frame other t)))))

(ert-deftest tf-popup-response-minibuffer ()
  "允許小緩衝區正常使用按鍵，結束後恢復攔截。"
  (tf-popup-modal
    (let ((emulation-mode-map-alists (list (list (cons t (define-keymap "a" #'tf-popup-answer))))))
      (cl-letf (((symbol-function 'active-minibuffer-window) (lambda () (minibuffer-window home))))
        (should (eq (key-binding "a" t) #'tf-popup-answer)))
      (execute-kbd-macro "a")
      (should-not tf-popup-answers))))

(defun tf-popup-pos (window)
  "建立位於 WINDOW 文字區的測試位置。"
  (list window 1 '(0 . 0) 0))

(ert-deftest tf-popup-response-mouse ()
  "只有子視窗內完整點擊生效，背景按鍵和拖放不穿透。"
  (tf-popup-modal
    (let* ((inside (tf-popup-pos (selected-window))) (outside (tf-popup-pos origin))
           (click (list 'mouse-1 inside)))
      (dolist (kind '(mouse-1 down-mouse-1 mouse-3 wheel-up wheel-down drag-n-drop))
        (execute-kbd-macro (vector (list kind outside))))
      (dolist (positions (list (list outside inside) (list inside outside)))
        (execute-kbd-macro (vector (cons 'drag-mouse-1 positions)))
        (execute-kbd-macro (vector (cons 'mouse-1 positions))))
      (dolist (kind '(double-mouse-1 triple-mouse-1 down-mouse-1 wheel-up))
        (execute-kbd-macro (vector (list kind inside))))
      (should-not tf-popup-pointer)
      (should-not tf-popup-answers)
      (should (zerop calls))
      (should (eq frame (selected-frame)))
      (execute-kbd-macro (vector click))
      (should (equal click tf-popup-pointer)))))

(defun tf-popup-wheel (event expected)
  "送出 EVENT，確認只收到 EXPECTED 次回應。"
  (let ((tf-popup-answers nil))
    (execute-kbd-macro (vector event))
    (should (equal tf-popup-answers (make-list expected (selected-frame))))))

(ert-deftest tf-popup-response-wheel ()
  "只有子視窗內容區內明確綁定的垂直滾輪生效。"
  (tf-popup-modal
    (let ((inside (tf-popup-pos (selected-window))) (outside (tf-popup-pos origin))
          (bar (list (selected-window) 'mode-line '(0 . 0) 0)))
      (tf-popup-wheel (list 'wheel-up inside) 0)
      (dolist (key '("<wheel-up>" "<wheel-down>" "<wheel-left>" "<wheel-right>"))
        (keymap-set map key #'tf-popup-answer))
      (dolist (kind '(wheel-left wheel-right double-wheel-down C-wheel-down))
        (tf-popup-wheel (list kind inside) 0))
      (dolist (pos (list (list outside) (list inside outside) (list outside inside) (list bar)))
        (tf-popup-wheel (cons 'wheel-down pos) 0))
      (keymap-set map "<double-wheel-down>" #'tf-popup-answer)
      (dolist (kind '(wheel-up wheel-down double-wheel-down))
        (tf-popup-wheel (list kind inside) 1))
      (should (eq frame (selected-frame)))
      (should (zerop calls)))))

(ert-deftest tf-popup-response-minimize ()
  "最小化保留彈窗，還原時第一個回應有效。"
  (tf-popup-modal
    (iconify-frame home)
    (tf-popup-wait (lambda () (not (eq t (frame-visible-p home)))))
    (traceforge-popup--check frame)
    (should (frame-live-p frame))
    (should (zerop calls))
    (make-frame-visible home)
    (tf-popup-wait (lambda () (eq t (frame-visible-p home))))
    (tf-popup-switch home)
    (should (eq frame (frame-focus home)))
    (execute-kbd-macro [return])
    (should (equal tf-popup-answers (list frame)))))

(defun tf-popup-released (home origin)
  "確認主視窗 HOME 的轉送與攔截均解除，回到 ORIGIN。"
  (should-not (frame-focus home))
  (should-not (tf-popup-monitors))
  (should (eq origin (selected-window)))
  (should (eq (key-binding "z" t) #'self-insert-command)))

(ert-deftest tf-popup-response-close ()
  "回應命令直接關閉，立即釋放鍵盤且只清理一次。"
  (tf-popup
    (let* ((frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore))
           (map (define-keymap "<escape>" (lambda () (interactive) (traceforge-popup-close frame)))))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame map)
      (execute-kbd-macro [escape])
      (should (= calls 1))
      (should-not (frame-live-p frame))
      (tf-popup-released home origin))))

(ert-deftest tf-popup-response-stack ()
  "不復活已解除的舊表，也不移除後來加入的暫時鍵位表。"
  (let* ((normal (key-binding "z" t))
         (prior (set-transient-map (define-keymap "z" #'backward-char) #'always))
         later)
    (unwind-protect
        (tf-popup-modal
          (funcall prior)
          (setq later (set-transient-map (define-keymap "z" #'forward-char) #'always))
          (traceforge-popup-close frame)
          (should (eq (key-binding "z" t) #'forward-char))
          (funcall later)
          (should (eq normal (key-binding "z" t))))
      (when later (funcall later))
      (funcall prior))))

(ert-deftest tf-popup-response-external ()
  "強制彈窗被外部刪除後，可立即另開一般彈窗，原回應表已解除。"
  (tf-popup-modal
    (delete-frame frame t)
    (let ((other (tf-popup-create #'ignore #'ignore)))
      (should (= calls 1))
      (should-not tf-popup-answers)
      (should (eq origin (traceforge-popup-origin other)))
      (tf-popup-released home origin))))

(ert-deftest tf-popup-response-lost-origin ()
  "原窗格消失時仍解除攔截，不觸發回應。"
  (tf-popup
    (let ((remaining (split-window-right)) (tf-popup-answers nil)
          (frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame (tf-popup-response))
      (delete-window origin)
      (tf-popup-wait (lambda () (= calls 1)))
      (should-not tf-popup-answers)
      (should-not (frame-live-p frame))
      (tf-popup-released home remaining))))

(ert-deftest tf-popup-response-show-failure ()
  "顯示失敗前已攔截輸入，失敗時釋放鍵盤和視窗。"
  (tf-popup
    (let ((frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)) blocked)
      (traceforge-popup-size frame tf-popup-size)
      (cl-letf (((symbol-function 'make-frame-visible)
                 (lambda (&rest _)
                   (setq blocked (not (eq (key-binding "z" t) #'self-insert-command)))
                   (tf-popup-fail))))
        (should (equal tf-popup-failure
                       (error-message-string
                        (should-error (traceforge-popup-show frame (tf-popup-response)))))))
      (should blocked)
      (should (= calls 1))
      (should-not (frame-live-p frame))
      (tf-popup-released home origin))))

(ert-deftest tf-popup-response-cleanup-failure ()
  "進入內容清理前先釋放鍵盤，即使清理失敗仍回復原視窗。"
  (tf-popup
    (let* (restored armed
           (frame (tf-popup-create
                   (lambda ()
                     (setq restored (key-binding "z" t))
                     (when armed (tf-popup-fail)))
                   #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame (tf-popup-response))
      (setq armed t)
      (should (equal tf-popup-failure (error-message-string (should-error (traceforge-popup-close frame)))))
      (should (eq restored #'self-insert-command))
      (should-not (frame-live-p frame))
      (tf-popup-released home origin))))

(defmacro tf-popup-keep (&rest body)
  "在保留編輯的彈窗內執行 BODY。"
  (declare (indent 0))
  `(tf-popup
     (let ((frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
       (traceforge-popup-size frame tf-popup-size)
       (traceforge-popup-show frame nil t)
       ,@body)))

(defun tf-popup-pre (event command)
  "傳入 EVENT 並傳回執行前的 COMMAND。"
  (let ((last-input-event event) (this-command command))
    (run-hooks 'pre-command-hook)
    this-command))

(defun tf-popup-side-parent (kind)
  "主視窗收到側鍵 KIND 時，原命令取得事件前彈窗須已關閉。"
  (tf-popup
    (let* ((frame (tf-popup-ready))
           (outside (tf-popup-pos origin))
           (inside (tf-popup-pos (selected-window)))
           (event (if (string-prefix-p "drag-" (symbol-name kind))
                      (list kind outside inside)
                    (list kind outside)))
           (last-input-event event)
           (this-command #'tf-popup-click))
      (run-hooks 'pre-command-hook)
      (should-not (frame-live-p frame))
      (should (= calls 1))
      (should (eq origin (selected-window)))
      (should (eq event last-input-event))
      (should (eq this-command #'tf-popup-click)))))

(ert-deftest tf-popup-side-click ()
  "單擊主視窗的側鍵 4 或 5，先關窗再執行命令。"
  (dolist (kind '(mouse-4 mouse-5)) (tf-popup-side-parent kind)))

(ert-deftest tf-popup-side-down ()
  "按下側鍵即關窗。"
  (dolist (kind '(down-mouse-4 down-mouse-5)) (tf-popup-side-parent kind)))

(ert-deftest tf-popup-side-repeat ()
  "在主視窗連點側鍵也會關窗。"
  (dolist (kind '(double-mouse-4 triple-mouse-5)) (tf-popup-side-parent kind)))

(ert-deftest tf-popup-side-drag ()
  "從主視窗拖向彈窗時，依起點關窗。"
  (dolist (kind '(drag-mouse-4 drag-mouse-5)) (tf-popup-side-parent kind)))

(ert-deftest tf-popup-side-inside ()
  "彈窗內的側鍵、向外拖曳及主視窗滾輪不觸發一般彈窗關閉。"
  (tf-popup
    (let* ((frame (tf-popup-ready)) (inside (tf-popup-pos (selected-window))) (outside (tf-popup-pos origin)))
      (dolist (event (list (list 'mouse-4 inside) (list 'down-mouse-5 inside)
                           (list 'drag-mouse-4 inside outside)
                           (list 'wheel-up outside) (list 'wheel-down outside)))
        (should (eq #'tf-popup-click (tf-popup-pre event #'tf-popup-click)))
        (should (frame-live-p frame)))
      (should (zerop calls)))))

(ert-deftest tf-popup-side-keep ()
  "保留編輯時仍攔截主視窗的側鍵點擊。"
  (tf-popup-keep
    (dolist (kind '(mouse-4 mouse-5))
      (should (eq #'ignore (tf-popup-pre (list kind (tf-popup-pos origin)) #'tf-popup-click))))
    (should (frame-live-p frame))
    (should (zerop calls))))

(ert-deftest tf-popup-side-modal ()
  "強制回應時主視窗側鍵不關窗或觸發回應。"
  (tf-popup-modal
    (dolist (kind '(mouse-4 mouse-5))
      (execute-kbd-macro (vector (list kind (tf-popup-pos origin)))))
    (should-not tf-popup-answers)
    (should (frame-live-p frame))
    (should (zerop calls))))

(ert-deftest tf-popup-keep-invalid ()
  "拒絕非布林開關及保留與強制回應並用。"
  (tf-popup
    (let ((frame (tf-popup-create #'ignore #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (should-error (traceforge-popup-show frame nil 1) :type 'user-error)
      (should-error (traceforge-popup-show frame (tf-popup-response) t) :type 'user-error)
      (should-not (frame-visible-p frame))
      (should-not (tf-popup-monitors))
      (traceforge-popup-show frame)
      (should-error (traceforge-popup-show frame nil t) :type 'user-error))))

(ert-deftest tf-popup-keep-reentry ()
  "重顯不改變現有模式。"
  (tf-popup-keep
    (traceforge-popup-show frame nil t)
    (should-error (traceforge-popup-show frame) :type 'user-error)
    (should-error (traceforge-popup-show frame (tf-popup-response)) :type 'user-error)
    (should (zerop calls))
    (should (eq frame (selected-frame)))))

(ert-deftest tf-popup-keep-exclusive ()
  "保留期間拒絕開另一彈窗，不呼叫清理函式。"
  (tf-popup-keep
    (should-error (tf-popup-create #'ignore #'ignore) :type 'user-error)
    (should (zerop calls))
    (should (eq origin (traceforge-popup-origin frame)))))

(ert-deftest tf-popup-keep-parent ()
  "切換事件不移除攔截，父視窗內容及各列操作皆無作用。"
  (tf-popup-keep
    (let ((outside (tf-popup-pos origin)) (inside (tf-popup-pos (selected-window))))
      (should (eq #'handle-switch-frame (tf-popup-pre (list 'switch-frame home) #'handle-switch-frame)))
      (should (eq #'mouse-set-point (tf-popup-pre (list 'mouse-movement outside) #'mouse-set-point)))
      (dolist (area '(1 header-line mode-line tab-bar))
        (let ((pos (list (if (eq area 'tab-bar) home origin) area '(0 . 0) 0)))
          (dolist (kind '(down-mouse-1 mouse-1 double-mouse-1 mouse-3))
            (should (eq #'ignore (tf-popup-pre (list kind pos) #'tf-popup-click))))))
      (should (eq #'ignore (tf-popup-pre (list 'drag-mouse-1 outside inside) #'mouse-set-region)))
      (should (eq frame (selected-frame)))
      (should (zerop calls)))))

(ert-deftest tf-popup-keep-wheel ()
  "阻擋父視窗的滾輪、縮放及檔案拖放。"
  (tf-popup-keep
    (dolist (kind '(wheel-up wheel-down wheel-left wheel-right C-wheel-up C-wheel-down drag-n-drop))
      (should (eq #'ignore (tf-popup-pre (list kind (tf-popup-pos origin)) #'tf-popup-click))))
    (should (eq frame (selected-frame)))))

(ert-deftest tf-popup-keep-field ()
  "點過父視窗不執行背景命令，保留游標、選取與文字並接收下一鍵。"
  (tf-popup-keep
    (let ((query (generate-new-buffer " *Test field*")) (tf-popup-pointer nil)
          (overriding-local-map (define-keymap "<down-mouse-1>" #'tf-popup-click)))
      (unwind-protect
          (progn
            (switch-to-buffer query)
            (execute-kbd-macro "xyz")
            (goto-char 2)
            (push-mark (point-max) t t)
            (execute-kbd-macro (vector (list 'down-mouse-1 (tf-popup-pos origin))))
            (should-not tf-popup-pointer)
            (should (eq frame (selected-frame)))
            (should (eq query (current-buffer)))
            (should (equal "xyz" (buffer-string)))
            (should (= 2 (point)))
            (should (and mark-active (= 4 (mark))))
            (deactivate-mark)
            (execute-kbd-macro "h")
            (should (equal "xhyz" (buffer-string))))
        (kill-buffer query)))))

(ert-deftest tf-popup-keep-inside ()
  "保留開窗前按鍵及內容區點擊，從欄位拖至父視窗仍允許選取。"
  (let ((unread-command-events '(return)))
    (tf-popup-keep
      (should (memq 'return unread-command-events))
      (setq unread-command-events nil)
      (let* ((inside (tf-popup-pos (selected-window))) (outside (tf-popup-pos origin))
             (other (make-frame '((visibility . nil))))
             (click (list 'mouse-1 inside)) (tf-popup-pointer nil)
             (overriding-local-map (define-keymap "<mouse-1>" #'tf-popup-click)))
        (unwind-protect
            (progn
              (execute-kbd-macro (vector click))
              (should (equal click tf-popup-pointer))
              (push-mark (point) t t)
              (should (eq #'mouse-set-region
                          (tf-popup-pre (list 'drag-mouse-1 inside outside) #'mouse-set-region)))
              (should mark-active)
              (should (eq #'tf-popup-click
                          (tf-popup-pre (list 'mouse-1 (tf-popup-pos (frame-selected-window other)))
                                        #'tf-popup-click)))
              (should (eq frame (selected-frame))))
          (deactivate-mark)
          (delete-frame other t))))))

(ert-deftest tf-popup-keep-minimize ()
  "主視窗最小化及還原時保留內容，第一鍵可以接續輸入。"
  (tf-popup-keep
    (let ((query (generate-new-buffer " *Test field*")))
      (unwind-protect
          (progn
            (switch-to-buffer query)
            (execute-kbd-macro "ab")
            (iconify-frame home)
            (tf-popup-wait (lambda () (not (eq t (frame-visible-p home)))))
            (traceforge-popup--check frame)
            (should (frame-live-p frame))
            (should (zerop calls))
            (make-frame-visible home)
            (tf-popup-wait (lambda () (eq t (frame-visible-p home))))
            (tf-popup-switch home)
            (should (eq frame (frame-focus home)))
            (execute-kbd-macro "c")
            (should (equal "abc" (buffer-string))))
        (kill-buffer query)))))

(defmacro tf-popup-check-normal ()
  "確認下一個一般彈窗在父視窗按下時關閉。"
  `(let ((next (tf-popup-ready)))
     (should (eq #'tf-popup-click (tf-popup-pre (list 'down-mouse-1 (tf-popup-pos origin)) #'tf-popup-click)))
     (should-not (frame-live-p next))
     (should (= 2 calls))
     (tf-popup-released home origin)))

(ert-deftest tf-popup-keep-close ()
  "正常關閉後不殘留保留模式。"
  (tf-popup-keep
    (traceforge-popup-close frame)
    (tf-popup-check-normal)))

(ert-deftest tf-popup-keep-external ()
  "遭外部刪窗後可以立即開一般彈窗。"
  (tf-popup-keep
    (delete-frame frame t)
    (tf-popup-check-normal)))

(ert-deftest tf-popup-keep-lost-origin ()
  "來源消失時保留模式也清理。"
  (tf-popup
    (let ((remaining (split-window-right))
          (frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (traceforge-popup-show frame nil t)
      (delete-window origin)
      (tf-popup-wait (lambda () (= calls 1)))
      (should-not (frame-live-p frame))
      (tf-popup-released home remaining))))

(ert-deftest tf-popup-keep-show-failure ()
  "顯示出錯後也可再開一般彈窗。"
  (tf-popup
    (let ((frame (tf-popup-create (lambda () (cl-incf calls)) #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (cl-letf (((symbol-function 'make-frame-visible) (lambda (&rest _) (tf-popup-fail))))
        (should (equal tf-popup-failure
                       (error-message-string (should-error (traceforge-popup-show frame nil t))))))
      (should-not (frame-live-p frame))
      (tf-popup-check-normal))))

(defmacro tf-popup-selection (&rest body)
  "以滑鼠在輸入欄選取 bc 後執行 BODY。"
  (declare (indent 0))
  `(let ((field (generate-new-buffer " *Test selection*"))
         (replace delete-selection-mode) (cleared 0))
     (unwind-protect
         (progn
           (delete-selection-mode 1)
           (switch-to-buffer field)
           (insert "abcde")
           (mouse-set-region (list 'drag-mouse-1
                                   (list (selected-window) 2 '(10 . 0) 0)
                                   (list (selected-window) 4 '(30 . 0) 0)))
           (should (and (region-active-p) (= 4 (point)) (= 2 (mark))))
           (add-hook 'deactivate-mark-hook (lambda () (cl-incf cleared)) nil t)
           ,@body)
       (delete-selection-mode (if replace 1 -1))
       (kill-buffer field))))

(defun tf-popup-switch-command (parent)
  "透過互動命令切換至 PARENT。"
  (execute-kbd-macro (vector (list 'switch-frame parent))))

(ert-deftest tf-popup-keep-selection ()
  "切換到主視窗仍保留滑鼠反白、游標與焦點。"
  (tf-popup-keep
    (tf-popup-selection
      (tf-popup-switch-command home)
      (should (eq frame (selected-frame)))
      (should (eq field (current-buffer)))
      (should (and (region-active-p) (= 4 (point)) (= 2 (mark))))
      (should (zerop cleared)))))

(ert-deftest tf-popup-keep-replace ()
  "切換後第一鍵取代滑鼠反白。"
  (tf-popup-keep
    (tf-popup-selection
      (tf-popup-switch-command home)
      (execute-kbd-macro "x")
      (should (equal "axde" (buffer-string))))))

(ert-deftest tf-popup-keep-tab-click ()
  "切到主視窗後按下、放開分頁列都不執行背景命令，按鍵可取代反白。"
  (tf-popup-keep
    (tf-popup-selection
      (tf-popup-switch-command home)
      (dolist (kind '(down-mouse-1 mouse-1))
        (let ((event (list kind (list home 'tab-bar '(2 . 2) 0))))
          (should (eq #'ignore (tf-popup-pre event #'tf-popup-click)))))
      (execute-kbd-macro "x")
      (should (equal "axde" (buffer-string))))))

(ert-deftest tf-popup-keep-other-return ()
  "從彈窗切至另一個頂層視窗，不搶回焦點，返回後第一鍵取代反白。"
  (tf-popup-keep
    (let ((other (make-frame)))
      (unwind-protect
          (progn
            (select-frame frame)
            (tf-popup-selection
              (tf-popup-switch-command other)
              (should (eq other (selected-frame)))
              (should (with-current-buffer field (region-active-p)))
              (should (zerop cleared))
              (tf-popup-switch-command home)
              (should (eq frame (selected-frame)))
              (should (eq field (current-buffer)))
              (execute-kbd-macro "x")
              (should (equal "axde" (buffer-string)))))
        (delete-frame other t)))))

(ert-deftest tf-popup-keep-other-selection ()
  "從另一個頂層視窗切回主視窗時，沿用原命令並解除該視窗的反白。"
  (tf-popup-keep
    (let ((other (make-frame)))
      (unwind-protect
          (progn
            (tf-popup-switch-command other)
            (should (eq other (selected-frame)))
            (tf-popup-selection
              (should (eq #'handle-switch-frame
                          (tf-popup-pre (list 'switch-frame home) #'handle-switch-frame)))
              (tf-popup-switch-command home)
              (should (eq frame (selected-frame)))
              (should-not (with-current-buffer field (region-active-p)))
              (should (= 1 cleared))))
        (delete-frame other t)))))

(ert-deftest tf-popup-keep-switch-scope ()
  "一般模式沒有選取時沿用原本的切換命令。"
  (tf-popup
    (tf-popup-ready)
    (deactivate-mark)
    (should (eq #'handle-switch-frame (tf-popup-pre (list 'switch-frame home) #'handle-switch-frame)))))

(ert-deftest tf-popup-selection-parent ()
  "一般彈窗切回主視窗且未點擊時，下一鍵仍可取代反白。"
  (tf-popup
    (let ((frame (tf-popup-ready)))
      (tf-popup-selection
        (tf-popup-switch-command home)
        (should (eq frame (selected-frame)))
        (should (zerop cleared))
        (execute-kbd-macro "x")
        (should (equal "axde" (buffer-string)))))))

(ert-deftest tf-popup-selection-other ()
  "一般彈窗切到其他頂層視窗再回來，保留原選取且不搶焦點。"
  (tf-popup
    (let ((frame (tf-popup-ready)) (other (make-frame)))
      (unwind-protect
          (progn
            (select-frame frame)
            (tf-popup-selection
              (tf-popup-switch-command other)
              (should (eq other (selected-frame)))
              (should (with-current-buffer field (region-active-p)))
              (tf-popup-switch-command home)
              (should (eq frame (selected-frame)))
              (should (zerop cleared))
              (execute-kbd-macro "x")
              (should (equal "axde" (buffer-string)))))
        (delete-frame other t)))))

(defconst tf-popup-menu-keys
  '([C-down-mouse-2] [C-down-mouse-3] [mode-line down-mouse-1] [mode-line down-mouse-3])
  "原生讀鍵階段會展開選單的按下事件。")

(defun tf-popup-menu-binding (window key)
  "在 WINDOW 的內容或原生主模式文字上查詢 KEY。"
  (let* ((label (propertize "Lisp" 'local-map mode-line-major-mode-keymap))
         (pos (if (eq 'mode-line (aref key 0))
                  (list window 'mode-line '(2 . 2) 0 (cons label 0))
                (tf-popup-pos window)))
         (last-input-event (list (aref key (1- (length key))) pos)))
    (key-binding key nil nil pos)))

(defun tf-popup-menu-native (window)
  "確認 WINDOW 的四種原生選單仍可用。"
  (dolist (key tf-popup-menu-keys)
    (should (keymapp (tf-popup-menu-binding window key)))))

(ert-deftest tf-popup-keep-menus ()
  "在讀鍵時攔截主視窗原生選單。"
  (tf-popup-keep
    (should (equal (make-list 4 #'ignore)
                   (mapcar (lambda (key)
                             (let ((binding (tf-popup-menu-binding origin key)))
                               (if (keymapp binding) 'menu binding)))
                           tf-popup-menu-keys)))))

(ert-deftest tf-popup-keep-menus-scope ()
  "保留子視窗及其他頂層視窗的選單，關閉後主視窗也恢復。"
  (tf-popup-keep
    (let ((other (make-frame '((visibility . nil)))))
      (unwind-protect
          (progn
            (tf-popup-menu-native (selected-window))
            (tf-popup-menu-native (frame-selected-window other)))
        (delete-frame other t)))
    (traceforge-popup-close frame)
    (tf-popup-menu-native origin)))

(ert-deftest tf-popup-keep-menus-failure ()
  "顯示失敗後可用主視窗原生選單。"
  (tf-popup
    (let ((frame (tf-popup-create #'ignore #'ignore)))
      (traceforge-popup-size frame tf-popup-size)
      (cl-letf (((symbol-function 'make-frame-visible) (lambda (&rest _) (tf-popup-fail))))
        (should (equal tf-popup-failure
                       (error-message-string (should-error (traceforge-popup-show frame nil t))))))
      (tf-popup-menu-native origin))))

(ert-deftest tf-popup-keep-menus-external ()
  "外部關閉後監看清理也會還原原生選單。"
  (tf-popup-keep
    (delete-frame frame t)
    (tf-popup-wait (lambda () (= calls 1)))
    (tf-popup-menu-native origin)))

(defconst tf-popup-prompt "等待開窗" "開窗前的讀鍵提示。")

(ert-deftest tf-popup-collect-ready ()
  "不須等待時，不取走待處理鍵。"
  (let ((unread-command-events '(?x)))
    (should-not (traceforge-popup-wait #'ignore tf-popup-prompt))
    (should (equal unread-command-events '(?x)))))

(ert-deftest tf-popup-collect-keys ()
  "保留退格、貼上、方向鍵及連按的 Enter。"
  (let ((unread-command-events (list ?a 'backspace ?\C-v 'down 'return)))
    (should (equal (traceforge-popup-wait (lambda () unread-command-events) tf-popup-prompt)
                   '(?a backspace ?\C-v down return)))
    (should-not unread-command-events)))

(ert-deftest tf-popup-collect-timer ()
  "沒有輸入時仍讓計時器結束等候。"
  (let* ((until (+ (float-time) 3)) done
         (timer (run-at-time 0.04 nil (lambda () (setq done t)))))
    (unwind-protect
        (progn
          (traceforge-popup-wait (lambda () (and (not done) (< (float-time) until))) tf-popup-prompt)
          (should done))
      (cancel-timer timer))))

(ert-deftest tf-popup-collect-skip ()
  "滑鼠移動與未知串列事件不影響後續輸入。"
  (let ((unread-command-events (list ?x (list 'mouse-movement (posn-at-point))
                                     '(unknown-test-event nil) ?y)))
    (should (equal (traceforge-popup-wait (lambda () unread-command-events) tf-popup-prompt)
                   '(?x ?y)))))

(defun tf-popup-interrupt (event)
  "已暫存一鍵後收到 EVENT 或中止，回傳尚未處理的佇列。"
  (let ((unread-command-events '(?z)) (events (list ?x event)))
    (cl-letf (((symbol-function 'read-event)
               (lambda (prompt inherit seconds)
                 (should (equal prompt tf-popup-prompt))
                 (should-not inherit)
                 (should (= seconds 0.02))
                 (let ((input (pop events)))
                   (if input input (signal 'quit nil))))))
      (should (eq 'stopped
                  (condition-case nil
                      (traceforge-popup-wait (lambda () events) tf-popup-prompt)
                    (quit 'stopped))))
      (should-not events)
      unread-command-events)))

(ert-deftest tf-popup-collect-escape ()
  "兩種 Esc 與 Ctrl+G 不回送。"
  (dolist (event '(escape 27 ?\C-g))
    (should (equal (tf-popup-interrupt event) '(?z)))))

(ert-deftest tf-popup-collect-quit ()
  "讀鍵時的中止訊號傳到呼叫端。"
  (should (equal (tf-popup-interrupt nil) '(?z))))

(ert-deftest tf-popup-collect-pointer ()
  "原樣重送滑鼠、滾輪與拖放事件，置於佇列最前一次。"
  (dolist (kind '(mouse-1 down-mouse-1 drag-mouse-1 mouse-4 mouse-5
                  down-mouse-4 down-mouse-5 drag-mouse-4 drag-mouse-5
                  wheel-up wheel-down wheel-left wheel-right drag-n-drop))
    (let* ((event (list kind (posn-at-point)))
           (queue (tf-popup-interrupt event)))
      (should (eq event (car queue)))
      (should (equal (cdr queue) '(?z))))))

(ert-deftest tf-popup-collect-window ()
  "切換或關閉視窗時重送觸發事件。"
  (dolist (kind '(switch-frame delete-frame))
    (let ((event (list kind (list (selected-frame)))))
      (should (equal (tf-popup-interrupt event) (list event ?z))))))

(ert-deftest tf-popup-collect-deadline ()
  "已暫存一鍵後，期限錯誤原樣傳出。"
  (let ((unread-command-events '(?a)))
    (let ((pending (lambda () (or unread-command-events (user-error "%s" tf-popup-failure)))))
      (should (equal tf-popup-failure
                     (error-message-string
                      (should-error (traceforge-popup-wait pending tf-popup-prompt)
                                    :type 'user-error)))))
    (should-not unread-command-events)))

(defconst tf-popup-yes "Stop and Rerun")
(defconst tf-popup-no "Cancel")
(defconst tf-popup-question "Already running.\nWould you like to stop it?")
(defvar tf-popup-replies nil "收到的選擇。")

(defun tf-popup-confirm-options (default)
  "提供預選 DEFAULT 的完整設定。"
  (list :default default :accept tf-popup-yes :cancel tf-popup-no
        :callback (lambda (yes) (push yes tf-popup-replies))))

(defun tf-popup-confirm (default &optional callback)
  "顯示兩行確認，預選 DEFAULT，接受選用的 CALLBACK。"
  (let ((options (tf-popup-confirm-options default)))
    (when callback (setq options (plist-put options :callback callback)))
    (car (push (traceforge-popup-confirm tf-popup-title tf-popup-question options) tf-popup-frames))))

(ert-deftest tf-popup-confirm-next ()
  (tf-popup
    (let* ((frame (tf-popup-confirm 'accept
                                   (lambda (ok)
                                     (should (and ok (eq (selected-window) origin)))
                                     (cl-incf calls)
                                     (tf-popup-confirm 'cancel))))
           (dialog (window-buffer (frame-selected-window frame))))
      (execute-kbd-macro [return])
      (should (= calls 1))
      (should-not (buffer-live-p dialog))
      (should-not (frame-live-p frame))
      (should (eq (selected-frame) (car tf-popup-frames)))
      (should-not (eq (selected-frame) home)))))

(ert-deftest tf-popup-confirm-default-cancel ()
  (tf-popup
    (let (tf-popup-replies)
      (tf-popup-confirm 'cancel)
      (execute-kbd-macro [return])
      (should (equal tf-popup-replies '(nil)))
      (should (eq (selected-window) origin)))))

(ert-deftest tf-popup-confirm-switch ()
  (tf-popup
    (dolist (keys '([left 32] [right return] [tab 32] [backtab return] [S-tab return]))
      (let (tf-popup-replies)
        (tf-popup-confirm 'cancel)
        (execute-kbd-macro keys)
        (should (equal tf-popup-replies '(t)))))))

(ert-deftest tf-popup-confirm-escape ()
  (tf-popup
    (dolist (keys '([escape] [M-f4]))
      (let (tf-popup-replies)
        (tf-popup-confirm 'accept)
        (execute-kbd-macro keys)
        (should (equal tf-popup-replies '(nil)))
        (should (eq (selected-window) origin))))))

(ert-deftest tf-popup-confirm-withdraw ()
  (tf-popup
    (let* ((tf-popup-replies nil) (frame (tf-popup-confirm 'accept)))
      (traceforge-popup-close frame)
      (traceforge-popup-close frame)
      (should (equal tf-popup-replies '(nil)))
      (should (eq (selected-window) origin)))))

(ert-deftest tf-popup-confirm-invalid ()
  (tf-popup
    (let ((frame (tf-popup-ready)) tf-popup-replies)
      (dolist (key '(:accept :cancel :default :callback))
        (let ((options (plist-put (tf-popup-confirm-options 'accept) key nil)))
          (should-error (traceforge-popup-confirm tf-popup-title tf-popup-question options)
                        :type 'user-error)))
      (dolist (bad '(" " "a\nb\nc" nil))
        (should-error (traceforge-popup-confirm tf-popup-title bad (tf-popup-confirm-options 'cancel))
                      :type 'user-error))
      (should (eq traceforge-popup--frame frame))
      (should-not tf-popup-replies)
      (should (zerop calls)))))

(ert-deftest tf-popup-confirm-failure ()
  (tf-popup
    (let (tf-popup-replies dialog child)
      (cl-letf (((symbol-function 'traceforge-popup-show)
                 (lambda (frame &rest _)
                   (setq child frame dialog (window-buffer (frame-selected-window frame)))
                   (user-error "%s" tf-popup-failure))))
        (should-error (tf-popup-confirm 'accept) :type 'user-error))
      (should (and child dialog))
      (should-not (frame-live-p child))
      (should-not (buffer-live-p dialog))
      (should-not traceforge-popup--response)
      (should-not traceforge-popup--release)
      (should-not tf-popup-replies))))

(ert-deftest tf-popup-confirm-exclusive ()
  (tf-popup
    (let* ((tf-popup-replies nil) (frame (tf-popup-confirm 'accept)))
      (execute-kbd-macro [tab])
      (should-error (tf-popup-confirm 'accept) :type 'user-error)
      (should (eq frame (selected-frame)))
      (should-not tf-popup-replies)
      (execute-kbd-macro [return])
      (should (equal tf-popup-replies '(nil))))))

(defun tf-popup-confirm-point (label)
  "找出按鈕 LABEL 在子視窗內的起點。"
  (save-excursion
    (goto-char (point-min))
    (search-forward label)
    (match-beginning 0)))

(ert-deftest tf-popup-confirm-click ()
  (tf-popup
    (dolist (choice (list tf-popup-yes tf-popup-no))
      (let* ((tf-popup-replies nil)
             (yes (equal choice tf-popup-yes))
             (frame (tf-popup-confirm (if yes 'cancel 'accept)))
             (win (frame-selected-window frame))
             (pos (tf-popup-confirm-point choice)))
        (execute-kbd-macro (vector (list 'mouse-1 (tf-popup-pos win))))
        (should (and (frame-live-p frame) (not tf-popup-replies)))
        (execute-kbd-macro (vector (list 'mouse-1 (list win pos '(0 . 0) 0))))
        (should (equal tf-popup-replies (list yes)))))))

(ert-deftest tf-popup-confirm-resize ()
  (tf-popup
    (let* ((tf-popup-replies nil) (frame (tf-popup-confirm 'accept))
           (width (frame-width home)) (height (frame-height home)))
      (unwind-protect
          (progn
            (execute-kbd-macro [right])
            (set-frame-size home (- width 5) height)
            (traceforge-popup--resized home)
            (redisplay t)
            (should (string-search tf-popup-question (buffer-string)))
            (dolist (label (list tf-popup-yes tf-popup-no))
              (let ((start (tf-popup-confirm-point label)))
                (should (pos-visible-in-window-p start (frame-selected-window frame)))
                (should (pos-visible-in-window-p (+ start (1- (length label))) (frame-selected-window frame)))))
            (execute-kbd-macro [return])
            (should (equal tf-popup-replies '(nil))))
        (set-frame-size home width height)))))

(defun tf-popup-run ()
  "在原生視窗中執行共用彈窗測試。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 185 49)
  (let ((stats (ert-run-tests-batch "^tf-popup-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-popup-run 95)
