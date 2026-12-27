;;; benchmark-git-log-view.el --- 分頁歷史清單顯示量測 -*- lexical-binding: t; -*-
;; 在 tests/git-log.el 後面載入，沿用隔離的工作台與受控查詢。
(require 'ert)
(require 'json)

(defvar tf-log-view--times nil)
(defvar tf-log-view--callback nil)

(defun tf-log-view--deliver (fn &rest args)
  "記錄 FN 處理 ARGS、重畫、總和與垃圾回收的毫秒數。"
  (let ((count gcs-done) (elapsed gc-elapsed) (start (float-time)) split)
    (prog1 (apply fn args)
      (setq split (float-time))
      (redisplay t)
      (let ((end (float-time)))
        (setq tf-log-view--times
              (vector (* 1000 (- split start)) (* 1000 (- end split))
                      (* 1000 (- end start)) (* 1000 (- gc-elapsed elapsed)) (- gcs-done count)))))))

(defun tf-log-view--accept (fn &rest args)
  "量測完成回呼 FN 接收 ARGS 的時間。"
  (let ((start (float-time)))
    (prog1 (apply fn args)
      (setq tf-log-view--callback (* 1000 (- (float-time) start))))))

(defun tf-log-view--resize (columns)
  "記錄調至 COLUMNS 的尺寸調整與重畫時間，重畫包含欄位判斷。"
  (let ((window-resize-pixelwise t)
        (count gcs-done) (elapsed gc-elapsed) (start (float-time)))
    (window-resize (selected-window) (* (frame-char-width) (- columns (window-body-width))) t nil t)
    (let ((split (float-time)))
      (redisplay t)
      (let ((end (float-time)))
        (vector columns (* 1000 (- split start)) (* 1000 (- end split))
                (* 1000 (- end start)) (* 1000 (- gc-elapsed elapsed)) (- gcs-done count))))))

(defun tf-log-view--widths ()
  "在既有量測後另建萬筆清單，核對每次換欄的資料與位置。"
  (dotimes (i 100)
    (traceforge-git-log--render (tf-log-page (1+ (* 100 i)) 100 nil 1) (> i 0)))
  (should (= traceforge-git-log--count 10000))
  (set-window-buffer (split-window-right) (get-buffer-create "*scratch*"))
  (tf-log-fit 108)
  (let ((tick (buffer-modified-tick)) (top (window-start))
        (selection (overlay-start traceforge-git-log--selection))
        times)
    (dotimes (_ 21)
      (dolist (columns '(107 84 83 84 107 108))
        (push (tf-log-view--resize columns) times)
        (should (= columns (window-body-width)))
        (should (= tick (buffer-modified-tick)))
        (should (= top (window-start)))
        (should (= selection (overlay-start traceforge-git-log--selection)))
        (tf-log-check-columns (>= columns 108) (>= columns 84))))
    (let ((start (float-time)))
      (traceforge-git-log--detach)
      (let ((detach (* 1000 (- (float-time) start))))
        (should-not (text-property-not-all (point-min) (point-max) 'invisible nil))
        (kill-buffer (current-buffer))
        (list :widths (vconcat (nreverse times)) :detach detach)))))

(ert-deftest tf-log-bench ()
  (let ((gc-cons-threshold (* 32 1024 1024)) normal add replace move extreme first)
    (advice-add 'traceforge-git-log--deliver :around #'tf-log-view--deliver)
    (advice-add 'traceforge-git-log--receive :around #'tf-log-view--accept)
    (unwind-protect
        (tf-log-case
          (tf-log-open)
          (cl-labels
              ((measure (page)
                 (setq tf-log-view--times nil tf-log-view--callback nil)
                 (tf-log-wait-start)
                 (tf-log-reply page)
                 (should (and tf-log-view--times tf-log-view--callback))
                 (vconcat tf-log-view--times (vector tf-log-view--callback))))
            (dotimes (i 101)
              (when (> i 0) (traceforge-git-log--more))
              (let ((data (measure (tf-log-page (1+ (* i 100)) 100 (+ 101 (* i 100)) 1))))
                (should (= traceforge-git-log--count (* (1+ i) 100)))
                (pcase i
                  (0 (setq first data))
                  (100 (setq add data))
                  (_ (push data normal))))
              (when (= i 99)
                (dotimes (n 100)
                  (let ((start (float-time)))
                    (execute-kbd-macro [down])
                    (redisplay t)
                    (push (* 1000 (- (float-time) start)) move))
                  (should (string-search (format "主旨 %04d" (+ n 2)) (tf-log-selected))))))
            (traceforge-git-log--refresh)
            (setq replace (measure (tf-log-page 1 100)))
            (should (= traceforge-git-log--count 100))
            (let ((page (tf-log-page 1 100)))
              (dolist (row (traceforge-git-page-rows page))
                (setf (traceforge-git-revision-subject row) (make-string 1000 ?中)
                      (traceforge-git-revision-author row) (make-string 1000 ?甲)))
              (dotimes (_ 21)
                (traceforge-git-log--refresh)
                (push (measure page) extreme)
                (should (string-search "中中" (tf-log-selected)))))
            (message "LOG-VIEW %s"
                     (json-serialize
                      (append (list :compiled (if (byte-code-function-p (symbol-function 'traceforge-git-log-open)) t :false)
                                    :first first :normal (vconcat (nreverse normal)) :add add :replace replace
                                    :move (vconcat (nreverse move)) :extreme (vconcat (nreverse extreme)))
                              (tf-log-view--widths))))))
      (advice-remove 'traceforge-git-log--deliver #'tf-log-view--deliver)
      (advice-remove 'traceforge-git-log--receive #'tf-log-view--accept))))

(remove-hook 'window-setup-hook #'tf-log-run)
(defun tf-log-view-run ()
  "在原生視窗只執行顯示量測，保存各次原始資料。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 185 49)
  (let ((stats (ert-run-tests-batch "^tf-log-bench$"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (= (ert-stats-total stats) 1)) 0 1))))

(add-hook 'window-setup-hook #'tf-log-view-run 95)
