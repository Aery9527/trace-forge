;;; benchmark-git.el --- Commit 清單的等待時間與操作延遲 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 載入 Git 查詢的測試環境與統計函式。
(require 'traceforge-git)
(remove-hook 'window-setup-hook #'tf-git-bench--main)
(remove-hook 'window-setup-hook #'tf-git-run)

(defun tf-panel-bench--press (key)
  "量測目前情境執行 KEY 至重畫結束。"
  (let ((stamp (float-time)))
    (tf-git-key key)
    (redisplay t)
    (tf-git-bench--ms stamp)))

(defun tf-panel-bench--navigation ()
  "記錄上下鍵和分組操作，下一輪從最後一個檔案重新整理。"
  (tf-git-key "<home>")
  (redisplay t)
  (tf-git-bench--add 'down (tf-panel-bench--press "<down>"))
  (unless (traceforge-git-entry-p (traceforge-git--item)) (error "未選取檔案"))
  (tf-git-bench--add 'up (tf-panel-bench--press "<up>"))
  (tf-git-bench--add 'fold (tf-panel-bench--press "<left>"))
  (unless (invisible-p (line-beginning-position 2)) (error "未收合"))
  (tf-git-bench--add 'expand (tf-panel-bench--press "<right>"))
  (when (invisible-p (line-beginning-position 2)) (error "未展開"))
  (tf-git-key "<end>")
  (redisplay t))

(defun tf-panel-bench--update (parts)
  "模擬接收 PARTS，末批計至完成重畫。首批繪製包含在末批解析內。"
  (let ((last (car (last parts)))
        (receive (symbol-function 'traceforge-git-query--receive))
        (resume (symbol-function 'traceforge-git-query--resume))
        (render (symbol-function 'traceforge-git--render))
        (peak 0.0) (queries 0) (draws 0) stamp done gc-count gc-time)
    (cl-letf (((symbol-function 'traceforge-run-console-start) (tf-gq-fake parts 0))
              ((symbol-function 'traceforge-git-query--receive)
               (lambda (job bytes)
                 (when (eq last bytes)
                   (setq stamp (float-time) gc-count gcs-done gc-time gc-elapsed))
                 (funcall receive job bytes)))
              ((symbol-function 'traceforge-git-query--resume)
               (lambda (job)
                 (let ((start (if (zerop queries) stamp (float-time))))
                   (cl-incf queries)
                   (funcall resume job)
                   (setq peak (max peak (tf-git-bench--ms start))))))
              ((symbol-function 'traceforge-git--render)
               (lambda (update)
                 (let ((start (float-time)))
                   (cl-incf draws)
                   (funcall render update)
                   (unless traceforge-git--pending
                     (redisplay t)
                     (setq done (float-time)))
                   (setq peak (max peak (tf-git-bench--ms start)))))))
      (tf-git-key tf-git-refresh)
      (tf-gq-wait (lambda () (not traceforge-git--pending))))
    (unless (and stamp done (> queries 1) (> draws 1) (not traceforge-git--timer)
                 (not (seq-some (lambda (timer) (eq (timer--function timer) #'traceforge-git--render))
                                timer-list))
                 (= 10002 (count-lines (point-min) (point-max))))
      (error "未完成一萬筆分批顯示或未解除計時器"))
    (tf-git-bench--add 'ready (* 1000.0 (- done stamp)))
    (tf-git-bench--add 'block peak)
    (tf-git-bench--add 'queries queries)
    (tf-git-bench--add 'draws draws)
    (tf-git-bench--add 'gc (* 1000.0 (- gc-elapsed gc-time)))
    (tf-git-bench--add 'collections (- gcs-done gc-count))
    (tf-panel-bench--navigation)))

(defun tf-panel-bench--check (key count glyph)
  "量測整組切換 KEY 並核對 COUNT 及 GLYPH。"
  (tf-git-bench--add key (tf-panel-bench--press "SPC"))
  (unless (and (= count (traceforge-git-marks-count traceforge-git--marks))
               (= (point) (point-min)) (= (window-start) (point-min))
               (equal (get-text-property (+ (point-min) 2) 'display) glyph)
               (equal (get-text-property (+ 2 (line-beginning-position 2)) 'display) glyph))
    (error "整組切換失敗 %s" key)))

(defun tf-panel-bench--checks ()
  "另建 10,000 筆全部可勾選的修改，反覆勾選及清除。"
  (let ((tf-git-bench--rows nil)
        (rows (cl-loop for n from 1 to 10000
                       collect (make-traceforge-git-entry
                                :path (format "目錄/測試 %05d.java" n) :xy ".M"))))
    (tf-gq-with tf-gq-main
      (cl-letf (((symbol-function 'traceforge-git-query-status)
                 (lambda (_source callback)
                   (funcall callback rows nil)
                   (make-traceforge-git-job :head (cons (make-string 40 ?a) "main")))))
        (tf-git-key tf-git-refresh)
        (tf-gq-wait (lambda () (not traceforge-git--pending))))
      (tf-git-key "<home>")
      (redisplay t)
      (let ((tick (buffer-chars-modified-tick)))
        (dotimes (_ 22)
          (tf-panel-bench--check 'all 10000 "☑")
          (tf-panel-bench--check 'clear 0 "☐"))
        (unless (= tick (buffer-chars-modified-tick)) (error "切換改動清單文字")))
      (tf-git-bench--report 'checks))))

(defun tf-panel-bench--run ()
  "在原生工作台先用實際 Git 開啟，再以 10,000 筆清單重新整理。"
  (setq gc-cons-threshold (* 32 1024 1024) create-lockfiles nil vc-handled-backends nil)
  (set-frame-size nil 170 46)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-actions-mode 1)
  (let ((traceforge-git-directory tf-gq-source)
        (tf-git-bench--chunk 65536))
    (unwind-protect
        (progn
          (traceforge-workbench-start (expand-file-name tf-gq-main tf-gq-lab) nil)
          (traceforge-git-mode 1)
          (tf-gq-with tf-gq-main
            (tf-git-key tf-git-toggle)
            (tf-gq-wait (lambda () (not traceforge-git--pending)))
            (redisplay t)
            (unless (= 11 (count-lines (point-min) (point-max))) (error "首次開啟失敗")))
          (let ((parts (tf-git-bench--pieces (tf-git-bench--payload 10000))))
            (push (format "Emacs %s，工作集 %.3f MiB，%d × %d" emacs-version
                          (/ (alist-get 'rss (process-attributes (emacs-pid))) 1024.0)
                          (window-pixel-width) (window-pixel-height)) tf-git-bench--output)
            (tf-git-bench--group 'empty
                                 (lambda ()
                                   (traceforge-git--notice "No changes")
                                   (redisplay t)
                                   (tf-panel-bench--update parts)))
            (tf-git-bench--group 'refresh (lambda () (tf-panel-bench--update parts))))
          (tf-panel-bench--checks))
      (traceforge-workbench-stop)
      (traceforge-actions-mode -1))))

(defun tf-panel-bench--main ()
  "使用 Git 查詢量測的輸出格式。"
  (cl-letf (((symbol-function 'tf-git-bench--run) #'tf-panel-bench--run))
    (tf-git-bench--main)))

(add-hook 'window-setup-hook #'tf-panel-bench--main 95)
;;; benchmark-git.el ends here
