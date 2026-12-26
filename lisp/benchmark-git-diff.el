;;; benchmark-git-diff.el --- 原生 Commit 雙欄差異操作量測 -*- lexical-binding: t; -*-
;; 由 tests/git-query.ps1 載入隔離工作樹、查詢測試與統計函式。
(require 'traceforge-git)
(remove-hook 'window-setup-hook #'tf-git-bench--main)

(defun tf-diff-bench--press (key)
  "在目前視窗依 KEY 查鍵並執行，包含命令後的通知。"
  (set-buffer (window-buffer))
  (call-interactively (key-binding (kbd key)))
  (run-hooks 'post-command-hook)
  (redisplay t))

(defun tf-diff-bench--position (window)
  "取得 WINDOW 的首行、水平捲動量與游標行。"
  (with-current-buffer (window-buffer window)
    (list (line-number-at-pos (window-start window))
          (window-hscroll window)
          (line-number-at-pos (window-point window)))))

(defun tf-diff-bench--check (windows line)
  "確認 WINDOWS 兩側都捲動至 LINE 所在區塊。"
  (dolist (w windows)
    (let ((pos (tf-diff-bench--position w)))
      (unless (and (= (nth 2 pos) line) (<= 0 (- line (car pos)) 4)
                   (pos-visible-in-window-p (window-point w) w))
        (error "差異位置不符 %s %s" line pos)))))

(defun tf-diff-bench--jump (windows key line)
  "由 KEY 到重畫完成，另核對 WINDOWS 的 LINE。"
  (let ((start (float-time)))
    (tf-diff-bench--press key)
    (tf-git-bench--add key (tf-git-bench--ms start))
    (tf-diff-bench--check windows line)))

(defun tf-diff-bench--vertical ()
  "向下捲動一頁。"
  (interactive)
  (scroll-up-command 15))

(defun tf-diff-bench--horizontal ()
  "水平捲動至另一個位置，保留可見游標。"
  (interactive)
  (move-to-column 24)
  (set-window-hscroll nil (if (zerop (window-hscroll)) 12 0)))

(defun tf-diff-bench--sync (source target command key)
  "執行 COMMAND，從 SOURCE 捲動到 TARGET 跟上為止，記入 KEY。"
  (select-window source)
  (redisplay t)
  (accept-process-output nil 0.02)
  (let* ((before (tf-diff-bench--position source))
         (start (float-time)) new)
    (call-interactively command)
    (run-hooks 'post-command-hook)
    (redisplay t)
    (setq new (tf-diff-bench--position source))
    (unless (if (eq command #'tf-diff-bench--vertical)
                (= (- (car new) (car before)) 15)
              (equal (list (cadr before) (cadr new))
                     (if (eq key 'horizontal-right) '(0 12) '(12 0))))
      (error "來源捲動不符 %s %s %s" key before new))
    (while (and (not (equal (seq-take new 2) (seq-take (tf-diff-bench--position target) 2)))
                (< (tf-git-bench--ms start) 2000))
      (accept-process-output nil 0.001))
    (redisplay t)
    (tf-git-bench--add key (tf-git-bench--ms start))
    (unless (and (eq (selected-window) source)
                 (equal new (tf-diff-bench--position source))
                 (equal (seq-take new 2) (seq-take (tf-diff-bench--position target) 2)))
      (error "同步失敗 %s %s %s" key new (tf-diff-bench--position target)))))

(defun tf-diff-bench--navigate ()
  "從首個區塊測試跳轉及左右各自帶動捲動。"
  (let* ((left (traceforge-workbench-editor-window))
         (right (selected-window))
         (windows (list left right)))
    (when (eq left right) (error "差異未聚焦磁碟側"))
    (tf-diff-bench--check windows 100)
    (tf-diff-bench--jump windows "<f7>" 9900)
    (tf-diff-bench--jump windows "S-<f7>" 100)
    (tf-diff-bench--sync right left #'tf-diff-bench--vertical 'vertical-right)
    (tf-diff-bench--sync left right #'tf-diff-bench--vertical 'vertical-left)
    (tf-diff-bench--sync right left #'tf-diff-bench--horizontal 'horizontal-right)
    (tf-diff-bench--sync left right #'tf-diff-bench--horizontal 'horizontal-left)))

(defun tf-diff-bench--open ()
  "從清單查鍵到預覽重畫。等候期間只重畫，不改變選取項目。"
  (let ((launch (symbol-function 'traceforge-run-console-start))
        (display (symbol-function 'traceforge-git--display))
        (gc gc-elapsed) (peak 0.0) begin last done)
    (cl-letf (((symbol-function 'traceforge-run-console-start)
               (lambda (request callback)
                 (let ((stamp (float-time))
                       (phase (traceforge-git-job-phase traceforge-git-query--current)))
                   (funcall launch request
                            (lambda (code reason)
                              (tf-git-bench--add phase (tf-git-bench--ms stamp))
                              (funcall callback code reason))))))
              ((symbol-function 'traceforge-git--display)
               (lambda (request pair)
                 (let ((stamp (float-time)))
                   (setq peak (max peak (tf-git-bench--ms last)))
                   (funcall display request pair)
                   (redisplay t)
                   (setq done (float-time))
                   (tf-git-bench--add 'display (* 1000.0 (- done stamp)))))))
      (setq begin (float-time) last begin)
      (tf-diff-bench--press "C-d")
      (while (and traceforge-git--reading (< (tf-git-bench--ms begin) 8000))
        (accept-process-output nil 0.01)
        ;; 重畫本身也可能觸發交付計時器。顯示開始後不得再更新等待間隔。
        (unless done (redisplay t))
        (unless done
          (setq peak (max peak (tf-git-bench--ms last)) last (float-time)))))
    (unless (and done traceforge-git--preview (not traceforge-git--reading)
                 (eq 'traceforge-git-diff-mode (buffer-local-value 'major-mode (window-buffer))))
      (error "無法開啟比較 %s" traceforge-git--hint))
    (tf-git-bench--add 'ready (* 1000.0 (- done begin)))
    (tf-git-bench--add 'gap peak)
    (tf-git-bench--add 'gc (* 1000.0 (- gc-elapsed gc)))))

(defun tf-diff-bench--clean ()
  "核對每輪結束時不再保留比較檔案、計時器或查詢。"
  (when (or traceforge-git--preview traceforge-git--reading traceforge-git--watch
            traceforge-git--timer traceforge-git-query--current traceforge-git-query--pending
            (directory-files (expand-file-name "cache/diff" user-emacs-directory)
                             nil directory-files-no-dot-files-regexp)
            (seq-some (lambda (timer)
                        (memq (timer--function timer)
                              '(traceforge-git-diff--sync traceforge-git-query--timeout
                                traceforge-git-query--retry traceforge-git--deliver
                                traceforge-git--watch-reading)))
                      timer-list))
    (error "仍有查詢、暫存檔或計時器")))

(defun tf-diff-bench--round ()
  "在同一列發起一次比較，完成後關閉預覽並返回清單。"
  (let ((before (list-system-processes)) (processes (process-list))
        (hooks traceforge-trust-ui-session-hook))
    (set-buffer (window-buffer))
    (unless (eq (current-buffer) traceforge-git--buffer) (error "焦點不在清單"))
    (goto-char 1)
    (search-forward "edit")
    (beginning-of-line)
    (traceforge-git--sync)
    (redisplay t)
    (tf-diff-bench--open)
    (tf-diff-bench--navigate)
    (let ((start (float-time)))
      (tf-diff-bench--press "C-<f4>")
      (tf-diff-bench--press "M-0")
      (tf-git-bench--add 'close (tf-git-bench--ms start)))
    (tf-diff-bench--clean)
    (unless (and (eq (window-buffer) traceforge-git--buffer)
                 (equal hooks traceforge-trust-ui-session-hook)
                 (not (seq-filter #'process-live-p (seq-difference (process-list) processes)))
                 (not (seq-some #'tf-git-bench--leftover-p (seq-difference (list-system-processes) before))))
      (error "無法確認查詢程序或信任監聽已釋放"))))

(defun tf-diff-bench--sample ()
  "首次開啟含模組載入。另暖機兩輪，再記錄二十輪。"
  (when (seq-some #'featurep '(traceforge-git-diff traceforge-git-patch traceforge-git-files))
    (error "比較模組已提前載入"))
  (let (tf-git-bench--rows)
    (tf-diff-bench--round)
    (dolist (item tf-git-bench--rows)
      (push (format "首次 %s %.3f" (car item) (cadr item)) tf-git-bench--output)))
  (let (tf-git-bench--rows)
    (dotimes (_ 22) (tf-diff-bench--round))
    (tf-git-bench--report 'compare)))

(defun tf-diff-bench--run ()
  "在原生 GUI 以真實 Git 取得清單，沿用同一份專案信任。"
  (setq gc-cons-threshold (* 32 1024 1024) create-lockfiles nil vc-handled-backends nil)
  (set-frame-size nil 150 44)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (traceforge-actions-mode 1)
  (let ((traceforge-git-directory tf-gq-source))
    (unwind-protect
        (progn
          (traceforge-workbench-start (expand-file-name tf-gq-main tf-gq-lab) nil)
          (traceforge-git-mode 1)
          (tf-gq-with tf-gq-main
            (tf-diff-bench--press "M-0")
            (tf-gq-wait (lambda () (not traceforge-git--pending)))
            (redisplay t)
            (push (format "Emacs %s，工作集 %.3f MiB，%d × %d" emacs-version
                          (/ (alist-get 'rss (process-attributes (emacs-pid))) 1024.0)
                          (frame-pixel-width) (frame-pixel-height)) tf-git-bench--output)
            (tf-diff-bench--sample)))
      (traceforge-workbench-stop)
      (traceforge-actions-mode -1))))

(defun tf-diff-bench--main ()
  "沿用 Git 查詢的統計與寫檔方式。"
  (cl-letf (((symbol-function 'tf-git-bench--run) #'tf-diff-bench--run))
    (tf-git-bench--main)))

(add-hook 'window-setup-hook #'tf-diff-bench--main 95)
;;; benchmark-git-diff.el ends here
