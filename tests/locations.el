;;; code-mereology-leaf: lisp/sd-leaf-locations.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-locations)
(defconst tf-lv-passive (not (featurep 'eglot)) "清單不主動載入語言服務。")
(require 'eglot)

(defconst tf-lv-code #'eglot-move-to-utf-16-linepos "預設欄位換算。")
(defconst tf-lv-title "Function Square    24 usages    Project Files" "測試標題。")
(defconst tf-lv-in "C:/proj/中 文.go" "專案內檔案。")
(defconst tf-lv-out "C:/proj2/中 文.go" "同名前綴相鄰目錄。")

(defun tf-lv-raw (file &optional start end)
  "回傳 FILE 的 START 至 END，預設第一行的中文。"
  (let ((from (or start '(0 . 3))) (to (or end '(0 . 5))))
    (list :uri (concat "file:///" file)
          :range (list :start (list :line (car from) :character (cdr from))
                       :end (list :line (car to) :character (cdr to))))))

(defun tf-lv-list (raw &optional root)
  "整理 RAW，可依 ROOT 過濾。"
  (traceforge-locations-collect raw tf-lv-code root))

(ert-deftest tf-lv-shared-range ()
  "清單和工具窗共用 UTF-16 的行內換算，跨行只標到首行結尾。"
  (let* ((text "🧩 中 文")
         (items (traceforge-locations-items
                 (tf-lv-list (vector (tf-lv-raw tf-lv-in) (tf-lv-raw tf-lv-in nil '(1 . 2)))))))
    (should (equal '(2 . 4) (traceforge-locations-range (aref items 0) text)))
    (should (equal '(2 . 5) (traceforge-locations-range (aref items 1) text)))))

(ert-deftest tf-lv-collect-empty ()
  "不啟動語言服務，空回覆和空向量都保留零筆。"
  (should tf-lv-passive)
  (dolist (raw '(nil []))
    (let ((r (tf-lv-list raw)))
      (should (equal [] (traceforge-locations-items r)))
      (should (zerop (traceforge-locations-total r)))
      (should (zerop (traceforge-locations-skipped r)))
      (should-not (traceforge-locations-truncated r)))))

(ert-deftest tf-lv-collect-filter ()
  "同檔同範圍忽略大小寫去重，保留第一筆順序、欄位換算和其他範圍。"
  (let* ((raw (vector (tf-lv-raw tf-lv-in) (tf-lv-raw tf-lv-out) nil
                      (tf-lv-raw (upcase tf-lv-in)) (tf-lv-raw tf-lv-in nil '(0 . 7))
                      (tf-lv-raw tf-lv-in '(0 . 1))))
         (all (tf-lv-list raw)))
    (should (= (length (traceforge-locations-items all)) 4))
    (dolist (dir '("c:/PROJ" "C:\\proj\\"))
      (let* ((r (tf-lv-list raw dir)) (items (traceforge-locations-items r)))
        (should (= 6 (traceforge-locations-total r)))
        (should (= 1 (traceforge-locations-skipped r)))
        (should (equal (mapcar #'traceforge-location-end items) '((0 . 5) (0 . 7) (0 . 5))))
        (should (equal (traceforge-location-file (aref items 0)) tf-lv-in))
        (should (eq (traceforge-location-coding (aref items 1)) tf-lv-code))
        (should (equal (traceforge-location-start (aref items 2)) '(0 . 1)))))))

(ert-deftest tf-lv-collect-cut ()
  "前五百筆之外不解析也不過濾。"
  (let* ((one (tf-lv-raw tf-lv-in)) (raw (make-vector 500 (tf-lv-raw tf-lv-out)))
         (more (vconcat raw (vector one))) (r (tf-lv-list more "c:/proj/")))
    (should (= 1 (traceforge-locations-total (tf-lv-list one))))
    (should-not (traceforge-locations-truncated (tf-lv-list raw)))
    (should (eq t (traceforge-locations-truncated r)))
    (should (= 501 (traceforge-locations-total r)))
    (should (zerop (traceforge-locations-skipped r)))
    (should (equal [] (traceforge-locations-items r)))
    (should-error (tf-lv-list (vconcat (make-vector 500 nil) (vector one))) :type 'user-error)))

(ert-deftest tf-lv-collect-invalid ()
  "拒絕錯誤根目錄、編碼和無效回覆。"
  (should (traceforge-locations-p (tf-lv-list nil)))
  (dolist (root '("./" "//host/share" 1))
    (should-error (tf-lv-list [] root) :type 'user-error))
  (should-error (traceforge-locations-collect [] nil nil) :type 'wrong-type-argument)
  (should-error (tf-lv-list [nil]) :type 'user-error))

(defun tf-lv-clean (base source)
  "關閉 SOURCE 和測試工作台，清理 BASE。"
  (ignore-errors (traceforge-locations-close))
  (traceforge-trust-ui-mode -1)
  (traceforge-workbench-stop)
  (when (buffer-live-p source)
    (with-current-buffer source (set-buffer-modified-p nil))
    (kill-buffer source))
  (delete-directory base t))

(defmacro tf-lv (&rest body)
  "在已信任的工作台執行 BODY。"
  (declare (indent 0))
  `(let* ((base (make-temp-file "tf-lv-" t))
          (root (expand-file-name "測試 專案/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (traceforge-trust-changed-hook nil) (traceforge-trust-ui-session-hook nil)
          (create-lockfiles nil) (make-backup-files nil)
          (file (expand-file-name "中 文.txt" root))
          (sdk (expand-file-name "builtin.go" base))
          (other (expand-file-name "outside.txt" base))
          source)
     (unwind-protect
         (progn
           (make-directory root)
           (make-directory user-emacs-directory)
           (dolist (path (list file sdk other))
             (with-temp-file path (insert "a😀中文z\nsecond\nthird\n")))
           (setq source (find-file-noselect file))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root source)
           (traceforge-trust-ui-mode 1)
           (redisplay t)
           ,@body)
       (tf-lv-clean base source))))

(defun tf-lv-many (dir)
  "在 DIR 下產生二十四個不同位置。"
  (tf-lv-list (vconcat (cl-loop for i from 1 to 24
                                collect (tf-lv-raw (expand-file-name (format "file%02d.go" i) dir))))))

(defun tf-lv-open (result &optional callback)
  "顯示 RESULT，選取時通知 CALLBACK。"
  (traceforge-locations-show result tf-lv-title (or callback #'ignore)))

(defun tf-lv-body (frame)
  "取得 FRAME 正在顯示的緩衝區。"
  (window-buffer (frame-selected-window frame)))

(defun tf-lv-text (frame)
  "取得 FRAME 的文字及標記。"
  (with-current-buffer (tf-lv-body frame) (buffer-string)))

(defun tf-lv-footer (frame)
  "讀出 FRAME 最末一列。"
  (car (last (split-string (tf-lv-text frame) "\n" t))))

(defun tf-lv-pos (frame text)
  "建立在 FRAME 點擊 TEXT 的位置。"
  (let ((pos (string-search text (tf-lv-text frame))))
    (should pos)
    (list (frame-selected-window frame) (1+ pos) '(10 . 10) 0)))

(defun tf-lv-key (key)
  "在清單上派送 KEY。"
  (execute-kbd-macro (kbd key)))

(ert-deftest tf-lv-invalid ()
  "參數及來源不合時不建立子視窗。"
  (tf-lv
    (let ((result (tf-lv-many root)) (before (frame-list)))
      (dolist (title '(nil "" " " "a\nb" "a\rb"))
        (should-error (traceforge-locations-show result title #'ignore) :type 'user-error))
      (dolist (r (list nil (tf-lv-list []) (make-traceforge-locations :items [nil])))
        (should-error (tf-lv-open r) :type 'user-error))
      (should-error (traceforge-locations-show result "x" 5) :type 'user-error)
      (with-temp-buffer (should-error (tf-lv-open result) :type 'user-error))
      (traceforge-trust-update (list (cons root 'preview)))
      (should-error (tf-lv-open result) :type 'user-error)
      (should (equal before (frame-list))))))

(ert-deftest tf-lv-hints ()
  "標題、無效數和截斷資訊都可見，首筆預選。"
  (tf-lv
    (let ((data (make-vector 5000 (tf-lv-raw file))))
      (aset data 10 nil)
      (aset data 24 nil)
      (let* ((child (tf-lv-open (tf-lv-list data))) (text (tf-lv-text child)))
        (should (string-search tf-lv-title text))
        (should (string-search "Only the first 500 of 5,000 results were processed" text))
        (should (string-search "2 invalid results skipped" text))
        (should (string-search "中 文.txt" (tf-lv-footer child)))))))

(ert-deftest tf-lv-source ()
  "依欄位編碼標記未存的文字，保留游標、選取、縮限與修改狀態。"
  (tf-lv
    (goto-char 4)
    (insert "測")
    (narrow-to-region 7 12)
    (goto-char 8)
    (push-mark 10 t t)
    (dolist (sample '((eglot-move-to-utf-8-linepos 5 11)
                      (eglot-move-to-utf-16-linepos 3 5)
                      (eglot-move-to-utf-32-linepos 2 4)))
      (let* ((raw (tf-lv-raw file (cons 0 (nth 1 sample)) (cons 0 (nth 2 sample))))
             (r (traceforge-locations-collect raw (car sample) nil))
             (child (tf-lv-open r)) (text (tf-lv-text child))
             (i (string-search "中測文z" text)))
        (should i)
        (should-not (equal (get-text-property i 'face text) (get-text-property (+ i 2) 'face text)))
        (should (equal (get-text-property i 'face text) (get-text-property (1+ i) 'face text)))
        (tf-lv-key "<escape>")
        (should (eq source (window-buffer)))
        (with-current-buffer source
          (should (equal (list (point-min) (point) (mark) (point-max)) '(7 8 10 12)))
          (should mark-active)
          (should (buffer-modified-p)))))))

(ert-deftest tf-lv-range ()
  "跨行和過長欄位標到行尾，零寬不多標一字。"
  (tf-lv
    (dolist (end '((1 . 0) (0 . 999) (0 . 3)))
      (let* ((child (tf-lv-open (tf-lv-list (tf-lv-raw file nil end))))
             (text (tf-lv-text child)) (i (string-search "a😀中文z" text)))
        (should i)
        (should (equal (get-text-property (+ i 2) 'face text) (get-text-property (+ i 4) 'face text)))
        (should (eq (equal end '(0 . 3))
                    (equal (get-text-property i 'face text) (get-text-property (+ i 2) 'face text))))
        (traceforge-locations-close)))))

(ert-deftest tf-lv-external ()
  "可預覽專案外 Go 來源，外部文字檔仍可辨識行欄與選取。"
  (tf-lv
    (let ((original (symbol-function 'traceforge-text-preview-line)) files chosen)
      (cl-letf (((symbol-function 'traceforge-text-preview-line)
                 (lambda (path n) (push path files) (funcall original path n))))
        (let* ((r (tf-lv-list (vector (tf-lv-raw sdk) (tf-lv-raw other))))
               (child (tf-lv-open r (lambda (location) (setq chosen location))))
               (text (tf-lv-text child)))
          (should (equal files (list sdk)))
          (should (string-search "a😀中文z" text))
          (should (string-search "outside.txt:1:4" text))
          (tf-lv-key "<down> <return>")
          (should (equal (traceforge-location-file chosen) other)))))))

(ert-deftest tf-lv-paging ()
  "只讀可見十列，成功或失敗都不重讀，確認後先還焦點再交付。"
  (tf-lv
    (let ((r (tf-lv-many root)) (origin (selected-window)) reads child body chosen)
      (cl-letf (((symbol-function 'traceforge-text-preview-line)
                 (lambda (path _n)
                   (push path reads)
                   (when (string-search "file02" path) (user-error "無法讀取"))
                   "a😀中文z")))
        (setq child (tf-lv-open r (lambda (location)
                                    (should (eq origin (selected-window)))
                                    (should-not (or (frame-live-p child) (buffer-live-p body)))
                                    (push location chosen)))
              body (tf-lv-body child))
        (should (= 10 (length reads)))
        (dolist (step '(("<up>" "01") ("<next>" "11") ("<prior>" "01") ("<end>" "24")
                        ("<down>" "24") ("<home>" "01") ("<down>" "02")))
          (tf-lv-key (car step))
          (should (string-search (concat "file" (cadr step) ".go") (tf-lv-footer child))))
        (should (member (expand-file-name "file24.go" root) reads))
        (should (= (length reads) (length (delete-dups (copy-sequence reads)))))
        (tf-lv-key "<return>")
        (should (equal chosen (list (aref (traceforge-locations-items r) 1))))))))

(ert-deftest tf-lv-wheel ()
  "滾輪不更動底列與選取，方向鍵讓選取回到可見範圍。"
  (tf-lv
    (let* ((child (tf-lv-open (tf-lv-many root))) (first (tf-lv-footer child))
           (pos (tf-lv-pos child "file01.go")))
      (dolist (key '(wheel-down wheel-up wheel-down wheel-down wheel-down wheel-down))
        (execute-kbd-macro (vector (list key pos)))
        (should (equal first (tf-lv-footer child)))
        (should (eq (eq key 'wheel-up)
                    (and (string-search "file01.go:" (tf-lv-text child)) t))))
      (tf-lv-key "<down>")
      (should (string-search "file02.go:" (tf-lv-text child)))
      (should (string-search "file02.go" (tf-lv-footer child))))))

(ert-deftest tf-lv-mouse ()
  "只接受結果列的完整單擊。"
  (tf-lv
    (let* ((r (tf-lv-many root)) chosen
           (child (tf-lv-open r (lambda (value) (push value chosen))))
           (row (tf-lv-pos child "file03.go"))
           (header (tf-lv-pos child "Function"))
           (foot (tf-lv-pos child (tf-lv-footer child)))
           (empty (list (frame-selected-window child) nil '(5 . 5) 0)))
      (dolist (event (list (list 'mouse-1 header) (list 'mouse-1 foot)
                           (list 'mouse-1 empty) (list 'down-mouse-1 row)
                           (list 'drag-mouse-1 row header)))
        (execute-kbd-macro (vector event))
        (should (frame-live-p child))
        (should-not chosen))
      (execute-kbd-macro (vector (list 'mouse-1 row)))
      (should-not (frame-live-p child))
      (should (equal chosen (list (aref (traceforge-locations-items r) 2)))))))

(ert-deftest tf-lv-cancel ()
  "攔截背景動作，取消後不送出並還原來源。"
  (tf-lv
    (let ((r (tf-lv-many root)) chosen)
      (dolist (key '("<escape>" "C-g" "M-<f4>" nil))
        (let* ((child (tf-lv-open r (lambda (value) (push value chosen))))
               (body (tf-lv-body child)))
          (tf-lv-key "C-s")
          (should (eq (selected-frame) child))
          (if key (tf-lv-key key) (traceforge-locations-close))
          (should-not (frame-live-p child))
          (should-not (buffer-live-p body))
          (should (eq (window-buffer) source))
          (should-not chosen)
          (traceforge-locations-close))))))

(ert-deftest tf-lv-revoke ()
  "撤銷信任或停止工作台後立即關閉，沒有遺留監聽或呼叫。"
  (tf-lv
    (let* ((original (copy-sequence traceforge-trust-ui-session-hook))
           (r (tf-lv-many root)) chosen
           (choose (lambda (value) (push value chosen)))
           (child (tf-lv-open r choose)))
      (traceforge-trust-update (list (cons root 'preview)))
      (should-not (frame-live-p child))
      (should (equal original traceforge-trust-ui-session-hook))
      (traceforge-trust-update (list (cons root 'trusted)))
      (setq child (tf-lv-open r choose))
      (traceforge-workbench-stop)
      (should-not (frame-live-p child))
      (should-not chosen))))

(defun tf-lv-wait (ready)
  "處理視窗事件直到 READY 或逾時。"
  (let ((limit (+ (float-time) 3)))
    (while (and (not (funcall ready)) (< (float-time) limit))
      (accept-process-output nil 0.02)
      (redisplay t))
    (should (funcall ready))))

(ert-deftest tf-lv-reopen ()
  "外部刪框清理後，舊視窗的關閉要求不影響新清單。"
  (tf-lv
    (let* ((r (tf-lv-many root)) chosen (child (tf-lv-open r (lambda (v) (push v chosen))))
           (body (tf-lv-body child)))
      (delete-frame child t)
      (tf-lv-wait (lambda () (not (buffer-live-p body))))
      (let ((next (tf-lv-open r)))
        (traceforge-popup-close child)
        (should (frame-live-p next))
        (should-not chosen)))))

(ert-deftest tf-lv-error ()
  "接收者拋錯前已完成清理。"
  (tf-lv
    (let* (called (child (tf-lv-open (tf-lv-many root)
                                     (lambda (_) (setq called t) (error "跳轉失敗"))))
           (body (tf-lv-body child)))
      (should-error (call-interactively (key-binding [return])))
      (should called)
      (should-not (frame-live-p child))
      (should-not (buffer-live-p body))
      (should (eq source (window-buffer))))))

(ert-deftest tf-lv-rejected ()
  "保留編輯的視窗不能被取代。"
  (tf-lv
    (let* ((home (selected-window)) (r (tf-lv-many root))
           (owner (traceforge-popup-create "Edit" #'ignore #'ignore)))
      (unwind-protect
          (progn
            (traceforge-popup-size owner '(200 . 120))
            (traceforge-popup-show owner nil t)
            (with-selected-window home
              (let ((before (buffer-list)))
                (should-error (tf-lv-open r) :type 'user-error)
                (should-not (seq-difference (buffer-list) before))))
            (should (frame-live-p owner)))
        (traceforge-popup-close owner)))))

(ert-deftest tf-lv-layout-fails ()
  "配置失敗時回收新視窗和緩衝區。"
  (tf-lv
    (let ((r (tf-lv-many root)) child body)
      (cl-letf (((symbol-function 'traceforge-popup-size)
                 (lambda (frame &rest _)
                   (setq child frame body (tf-lv-body frame))
                   (error "配置失敗"))))
        (should-error (tf-lv-open r))
        (should child)
        (should-not (frame-live-p child))
        (should-not (buffer-live-p body))
        (should (eq source (window-buffer)))))))

(ert-deftest tf-lv-mixed-row ()
  "游標與高字同列時，位置清單上緣對齊下一列。"
  (tf-lv
    (let ((home (selected-frame)) (origin (selected-window)) (r (tf-lv-many root)))
      (goto-char (point-min))
      (insert (propertize "A" 'face '(:height 2.0)) " bc\nNext\n")
      (goto-char 3)
      (redisplay t)
      (let* ((xy (window-absolute-body-pixel-edges origin))
             (edges (frame-edges home 'native-edges))
             (next (posn-at-point 6 origin))
             (bottom (+ (- (cadr xy) (cadr edges)) (cdr (posn-x-y next))))
             (child (tf-lv-open r)))
        (should (> (cdr (posn-x-y next)) (frame-char-height home)))
        (should (= (cdr (frame-position child)) bottom))))))

(ert-deftest tf-lv-anchor ()
  "清單放在編輯游標下方，包含分頁列和水平捲動的位移。"
  (tf-lv
    (let ((home (selected-frame)) (origin (selected-window)) (r (tf-lv-many root)))
      (goto-char (point-max))
      (insert (make-string 240 ?a))
      (backward-char 200)
      (set-window-hscroll origin 20)
      (redisplay t)
      (let* ((xy (window-absolute-body-pixel-edges origin))
             (edges (frame-edges home 'native-edges))
             (at (posn-at-point (point) origin))
             (x (+ (- (car xy) (car edges)) (car (posn-x-y at))))
             (y (+ (- (cadr xy) (cadr edges)) (cdr (posn-x-y at))))
             (child (tf-lv-open r)))
        (should (= (frame-outer-width child) (min (frame-pixel-width home) (traceforge-popup-px 635))))
        (should (= (car (frame-position child)) (min x (- (frame-pixel-width home) (frame-outer-width child)))))
        (should (< y (cdr (frame-position child)) (+ y (* 3 (frame-char-height home)))))))))

(ert-deftest tf-lv-center-resize ()
  "無法定位時置中，縮小時減少結果列並保留所選位置。"
  (tf-lv
    (let* ((home (selected-frame)) (width (frame-width home)) (height (frame-height home))
           (r (tf-lv-many root))
           (child (cl-letf (((symbol-function 'posn-at-point) (lambda (&rest _) nil)))
                    (tf-lv-open r)))
           (h (frame-outer-height child)))
      (unwind-protect
          (progn
            (should (= (cdr (frame-position child)) (/ (- (frame-pixel-height home) h) 2)))
            (tf-lv-key "<end>")
            (set-frame-size home 100 14)
            (redisplay t)
            (tf-lv-wait (lambda () (< (frame-outer-height child) h)))
            (should (string-search "file24.go:" (tf-lv-text child)))
            (should (string-search "file24.go" (tf-lv-footer child)))
            (should-not (string-search "file15.go:" (tf-lv-text child))))
        (traceforge-locations-close)
        (set-frame-size home width height)
        (redisplay t)))))

(defun tf-lv-view (child top selection)
  "確認 CHILD 的可見首列 TOP 及底列 SELECTION。"
  (let ((text (tf-lv-text child)))
    (should (string-match (format "\n +file%02d.go:" top) text))
    (should (string-search (format "file%02d.go:" (+ 9 top)) text))
    (should (string-search (format "file%02d.go" selection) (tf-lv-footer child)))))

(ert-deftest tf-lv-keypad-enter ()
  "數字鍵盤 Enter 確認目前位置。"
  (tf-lv
    (let* ((r (tf-lv-many root)) chosen
           (child (tf-lv-open r (lambda (item) (push item chosen)))))
      (execute-kbd-macro [kp-enter])
      (should-not (frame-live-p child))
      (should (equal chosen (list (aref (traceforge-locations-items r) 0)))))))

(ert-deftest tf-lv-keypad-move ()
  "數字鍵盤導覽與一般方向鍵、首末及翻頁一致。"
  (tf-lv
    (let ((before (buffer-string)) (child (tf-lv-open (tf-lv-many root))))
      (dolist (step '((kp-end 15 24) (kp-home 1 1) (kp-down 1 2)
                      (kp-next 11 12) (kp-prior 1 2)
                      (kp-8 1 2) (kp-add 1 2) (kp-up 1 1)))
        (execute-kbd-macro (vector (car step)))
        (tf-lv-view child (nth 1 step) (nth 2 step)))
      (tf-lv-key "<escape>")
      (should-not (frame-live-p child))
      (should (eq (current-buffer) source))
      (should (equal (buffer-string) before)))))

(ert-deftest tf-lv-full-page ()
  "翻頁移動十筆，首尾分別限制選取和首列。"
  (tf-lv
    (let ((reads 0))
      (cl-letf (((symbol-function 'traceforge-text-preview-line)
                 (lambda (_file _line) (cl-incf reads) "a😀中文z")))
        (let ((child (tf-lv-open (tf-lv-many root))))
          (tf-lv-key "<down>")
          (tf-lv-view child 1 2)
          (should (= 10 reads))
          (tf-lv-key "<next>")
          (should (= 20 reads))
          (tf-lv-view child 11 12)
          (tf-lv-key "<prior>")
          (tf-lv-view child 1 2)
          (should (= 20 reads))
          (tf-lv-key "<prior>")
          (tf-lv-view child 1 1)
          (tf-lv-key "<down> <next> <next>")
          (tf-lv-view child 15 22)
          (tf-lv-key "<next>")
          (tf-lv-view child 15 24)
          (should (= 24 reads)))))))

(ert-deftest tf-lv-fast-wheel ()
  "連續滾輪每次三列，向上捲回後選取不變。"
  (tf-lv
    (let* ((child (tf-lv-open (tf-lv-many root))) (pos (tf-lv-pos child "file01.go")))
      (dolist (step '((wheel-down 4) (double-wheel-down 7) (triple-wheel-down 10)
                      (wheel-up 7) (double-wheel-up 4) (triple-wheel-up 1)))
        (execute-kbd-macro (vector (list (car step) pos)))
        (tf-lv-view child (cadr step) 1))
      (dotimes (_ 5) (execute-kbd-macro (vector (list 'wheel-down pos))))
      (tf-lv-key "<next>")
      (should (string-search "file11.go:" (tf-lv-text child))))))

(defconst tf-lv-long-name (concat "起點😀" (make-string 76 ?長) "結尾.go") "超過清單寬度的檔名。")
(defconst tf-lv-deep (concat (make-string 90 ?目) "/nav/") "超過清單寬度的目錄。")

(defun tf-lv-displayed (child original)
  "取得 CHILD 內 ORIGINAL 在畫面中的替代文字。"
  (let* ((text (tf-lv-text child)) (index (string-search original text)))
    (should index)
    (let ((shown (get-text-property index 'display text)))
      (should (stringp shown))
      (should (string-search "…" shown))
      shown)))

(ert-deftest tf-lv-path ()
  "長路徑保留最後目錄，檔名過長則保留兩端，交付原始位置。"
  (tf-lv
    (dolist (name (list (concat tf-lv-deep "math.go") tf-lv-long-name (concat tf-lv-deep tf-lv-long-name)))
      (let* ((path (expand-file-name name root)) (r (tf-lv-list (tf-lv-raw path))) chosen
             (child (tf-lv-open r (lambda (item) (setq chosen item))))
             (shown (tf-lv-displayed child path)))
        (should (or (string-suffix-p "/nav/math.go" shown)
                    (and (string-search "起點" shown) (string-suffix-p ".go" shown))))
        (tf-lv-key "<return>")
        (should (eq (aref (traceforge-locations-items r) 0) chosen))
        (should (equal path (traceforge-location-file chosen)))))))

(ert-deftest tf-lv-long-row ()
  "縮略長檔名，保留行欄、中文摘要中的命中及原文。"
  (tf-lv
    (let* ((path (expand-file-name tf-lv-long-name root))
           (raw (vector (tf-lv-raw path '(0 . 100) '(0 . 102))
                        (tf-lv-raw path '(99 . 100) '(99 . 102)))))
      (cl-letf (((symbol-function 'traceforge-text-preview-line)
                 (lambda (_f line)
                   (unless (= 1 line) (user-error "無此行"))
                   (concat (make-string 100 ?甲) "命中" (make-string 150 ?乙)))))
        (let* ((child (tf-lv-open (tf-lv-list raw))) (w (frame-selected-window child))
               (text (tf-lv-text child)) (label (tf-lv-displayed child tf-lv-long-name)))
          (redisplay t)
          (should (string-prefix-p "起點" label))
          (should (string-suffix-p ".go" label))
          (should (< (string-pixel-width label) (/ (window-body-width w t) 3)))
          (dolist (part '(":100:101" "命中"))
            (should (string-search part text))
            (should (pos-visible-in-window-p (+ (string-search part text) (length part)) w))))))))

(ert-deftest tf-lv-reflow ()
  "主視窗寬度改變時重新縮略，不重讀內容。"
  (tf-lv
    (let* ((home (selected-frame)) (width (frame-width home)) (height (frame-height home))
           (reads 0) (path (expand-file-name tf-lv-long-name root)))
      (cl-letf (((symbol-function 'traceforge-text-preview-line)
                 (lambda (_file _line) (cl-incf reads) "a😀中文z")))
        (let* ((child (tf-lv-open (tf-lv-list (tf-lv-raw path)))) (w (frame-outer-width child))
               (wide (tf-lv-displayed child path)))
          (unwind-protect
              (progn
                (set-frame-size home 64 height)
                (tf-lv-wait (lambda () (< (frame-outer-width child) w)))
                (should (< (length (tf-lv-displayed child path)) (length wide)))
                (set-frame-size home width height)
                (tf-lv-wait (lambda () (= (frame-outer-width child) w)))
                (should (equal wide (tf-lv-displayed child path)))
                (should (= reads 1)))
            (traceforge-locations-close)
            (set-frame-size home width height)
            (redisplay t)))))))

(ert-deftest tf-lv-bottom ()
  "游標靠近底端時整個清單放在上方。"
  (tf-lv
    (goto-char (point-max))
    (dotimes (_ 80) (insert "row\n"))
    (recenter -2)
    (redisplay t)
    (let* ((home (selected-frame)) (top (- (cadr (window-absolute-body-pixel-edges))
                                           (cadr (frame-edges home 'native-edges))))
           (y (+ top (cdr (posn-x-y (posn-at-point)))))
           (child (tf-lv-open (tf-lv-many root))) (pos (frame-position child)))
      (should (<= 0 (cdr pos) (- y (frame-outer-height child))))
      (should (<= 0 (car pos) (- (frame-pixel-width home) (frame-outer-width child)))))))

(ert-deftest tf-lv-minimum ()
  "以可用高度模擬三列的臨界值，多一列放不下時仍可用，少一像素則清理。"
  (tf-lv
    (let* ((home (selected-frame)) (r (tf-lv-many root)) (test (tf-lv-open r))
           (minimum (traceforge-popup-px 80)) (actual (symbol-function 'frame-pixel-height)))
      (traceforge-locations-close)
      (should-not (frame-live-p test))
      (cl-letf (((symbol-function 'frame-pixel-height)
                 (lambda (&optional f) (if (eq f home) minimum (funcall actual f)))))
        (let ((child (tf-lv-open r)))
          (should (string-search "file01.go:" (tf-lv-text child)))
          (should-not (string-search "file02.go:" (tf-lv-text child)))
          (traceforge-locations-close))
        (cl-decf minimum)
        (let ((original (frame-list)))
          (should-error (tf-lv-open r) :type 'user-error)
          (should (equal original (frame-list))))))))

(ert-deftest tf-lv-switch ()
  "切至其他頂層視窗，Enter 不應交付位置，回來仍可選取。"
  (tf-lv
    (let* ((home (selected-frame)) (foreign (make-frame '((visibility . nil))))
           (target (generate-new-buffer " *tf-lv-other*")) chosen entered
           (child (tf-lv-open (tf-lv-many root) (lambda (item) (push item chosen)))))
      (unwind-protect
          (progn
            (with-current-buffer target
              (use-local-map (define-keymap "<return>" (lambda () (interactive) (setq entered t)))))
            (set-window-buffer (frame-selected-window foreign) target)
            (execute-kbd-macro (vector (list 'switch-frame foreign)))
            (should (eq (selected-frame) foreign))
            (tf-lv-key "<return>")
            (should entered)
            (should-not chosen)
            (should (frame-live-p child))
            (execute-kbd-macro (vector (list 'switch-frame home)))
            (should (eq (selected-frame) child))
            (tf-lv-key "<down> <return>")
            (should (string-suffix-p "file02.go" (traceforge-location-file (car chosen)))))
        (delete-frame foreign t)
        (kill-buffer target)))))

(ert-deftest tf-lv-guard ()
  "清單內仍須攔截原生鍵盤、右鍵和縮放命令。"
  (tf-lv
    (let* ((child (tf-lv-open (tf-lv-many root))) (pos (tf-lv-pos child "file01.go")))
      (dolist (event (list ?\C-x (list 'mouse-3 pos) (list 'C-wheel-up pos)))
        (let ((last-input-event event))
          (should (eq (key-binding (vector event) t) #'ignore))))
      (let ((last-input-event ?x))
        (should (eq (key-binding (kbd "M-x") t) #'ignore)))
      (tf-lv-key "C-x C-f")
      (should (eq (selected-frame) child))
      (should-not (active-minibuffer-window))
      (should (string-search "file01.go" (tf-lv-footer child))))))

(ert-deftest tf-lv-top ()
  "保留主視窗頂欄的按下事件，首次點擊即可開啟選單。"
  (tf-lv
    (let* ((last-input-event 'tab-bar)
           (expected (key-binding [tab-bar down-mouse-1] t)))
      (should (eq expected #'tab-bar-mouse-down-1))
      (tf-lv-open (tf-lv-many root))
      (should (eq (key-binding [tab-bar down-mouse-1] t) expected)))))

(ert-deftest tf-lv-external-py ()
  "清單可以預覽外部 PY 文件的命中行。"
  (tf-lv
    (let ((path (expand-file-name "library.PY" base)))
      (with-temp-file path (insert "def PYFunction(): ...\n"))
      (cl-letf (((symbol-function 'traceforge-lsp-source-p)
                 (lambda (file) (equal file path))))
        (let ((child (tf-lv-open (tf-lv-list (vector (tf-lv-raw path) (tf-lv-raw other))))))
          (should (string-search "PYFunction" (tf-lv-text child)))
          (traceforge-locations-close))))))

(ert-deftest tf-lv-external-pyi ()
  "清單可以預覽外部 pyi 文件的命中行。"
  (tf-lv
    (let ((path (expand-file-name "library.pyi" base)))
      (with-temp-file path (insert "def pyiFunction(): ...\n"))
      (cl-letf (((symbol-function 'traceforge-lsp-source-p)
                 (lambda (file) (equal file path))))
        (let ((child (tf-lv-open (tf-lv-list (vector (tf-lv-raw path) (tf-lv-raw other))))))
          (should (string-search "pyiFunction" (tf-lv-text child)))
          (traceforge-locations-close))))))

(ert-deftest tf-lv-external-java ()
  "使用協調器實際的副檔名判斷預覽專案外 Java 命中行。"
  (tf-lv
    (let ((path (expand-file-name "Library.java" base)))
      (with-temp-file path (insert "class Library {}\n"))
      (let ((child (tf-lv-open (tf-lv-list (vector (tf-lv-raw path) (tf-lv-raw other))))))
        (should (string-search "class Library" (tf-lv-text child)))
        (traceforge-locations-close)))))

(ert-deftest tf-lv-libraries ()
  "類別庫筆數預設為零，提示有單複數及千分位。"
  (tf-lv
    (let ((result (tf-lv-many root)))
      (should (= 0 (traceforge-locations-libraries result)))
      (dolist (pair '((1 . "1 library result skipped") (1286 . "1,286 library results skipped")))
        (setf (traceforge-locations-libraries result) (car pair))
        (let ((child (tf-lv-open result)))
          (should (string-search (cdr pair) (tf-lv-text child)))
          (traceforge-locations-close))))))

(ert-deftest tf-lv-libraries-invalid ()
  "略過筆數不是非負整數時不開窗。"
  (tf-lv
    (let ((result (tf-lv-many root)))
      (dolist (value '(nil -1 2.5 "3"))
        (setf (traceforge-locations-libraries result) value)
        (should-error (tf-lv-open result) :type 'user-error)
        (should-not (frame-parent))))))

(defun tf-lv-run ()
  "在原生視窗執行位置清單測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (set-frame-size nil 160 40)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-lv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-lv-run 95)
