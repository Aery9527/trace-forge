;;; benchmark-find.el --- 原生工作台長檔尋找量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-find.md
(require 'json)

(defconst tf-bench-dense "dense" "每十行出現一次的文字。")
(defconst tf-bench-count 10000 "大量符合時的完整數量。")
(defconst tf-bench-queries
  (list (cons tf-bench-dense tf-bench-count) '("final" . 1) '("absent" . 0))
  "各情境的查詢字串與預期數量。")

(defun tf-bench-ms (start)
  "回傳自 START 起的毫秒數。"
  (* 1000.0 (float-time (time-since start))))

(defun tf-bench-wait ()
  "讓 GUI 計時器執行到完成計數，逾時即失敗。"
  (let ((deadline (+ (float-time) 10)))
    (while (and traceforge-find--timer (< (float-time) deadline))
      (accept-process-output nil 0.005)))
  (when (or traceforge-find--timer traceforge-find--problem)
    (error "計數失敗或逾時 %s" (traceforge-find--status))))

(defun tf-bench-check (query count)
  "核對 QUERY 的目前選取與完整計數 COUNT。"
  (let ((status (if (= count 0) "0/0" (format "1/%d" count))))
    (unless (equal (traceforge-find--status) status)
      (error "查詢 %s 的計數錯誤 %s" query (traceforge-find--status))))
  (with-current-buffer traceforge-find--file
    (unless (if (= count 0) (not mark-active)
              (and mark-active (equal query (buffer-substring-no-properties
                                              (region-beginning) (region-end)))))
      (error "查詢 %s 的目前選取錯誤" query))))

(defun tf-bench-query (case)
  "在查詢欄實際改寫 CASE 的查詢文字，量測首批與完整結果的重繪。"
  (let ((cycle (current-time)) start first complete)
    (erase-buffer)
    (setq start (current-time))
    (insert (car case))
    (redisplay t)
    (setq first (tf-bench-ms start))
    (when (and (> (cdr case) 0) (not (eq 0 traceforge-find--index)))
      (error "首批未選取第一筆 %s" (car case)))
    (tf-bench-wait)
    (redisplay t)
    (setq complete (tf-bench-ms start))
    (tf-bench-check (car case) (cdr case))
    (list :group (car case) :firstMs first :completeMs complete :cycleMs (tf-bench-ms cycle))))

(defun tf-bench-replace (file)
  "在 FILE 取代一萬處後復原，驗證內容與原文一致。"
  (let ((before (secure-hash 'sha256 file))
        (replacement "fresh") start replace-ms undo-ms)
    (tf-bench-query (car tf-bench-queries))
    (select-window (get-buffer-window traceforge-find--replacement))
    (insert replacement)
    (setq start (current-time))
    (traceforge-find-replace-all)
    (tf-bench-wait)
    (redisplay t)
    (setq replace-ms (tf-bench-ms start))
    (tf-bench-check tf-bench-dense 0)
    (traceforge-find-close)
    (unless (and (eq (current-buffer) file)
                 (= (how-many replacement (point-min) (point-max)) tf-bench-count))
      (error "取代結果不符"))
    (setq start (current-time))
    (traceforge-editing-undo)
    (redisplay t)
    (setq undo-ms (tf-bench-ms start))
    (unless (equal before (secure-hash 'sha256 file)) (error "復原後內容不符"))
    (list :replaceMs replace-ms :undoMs undo-ms)))

(defun tf-bench-run ()
  "在已開啟的原生工作台逐組預熱一次，再交替量測各二十次。"
  (traceforge-workbench-focus)
  (unless (and (eq window-system 'w32) buffer-file-name (= (buffer-size) 6100000)
               (= (count-lines (point-min) (point-max)) 100000))
    (error "沒有開啟指定的長檔"))
  (let ((file (current-buffer)) samples)
    (goto-char (point-min))
    (traceforge-find-replace)
    (mapc #'tf-bench-query tf-bench-queries)
    (dotimes (_ 20)
      (dolist (case tf-bench-queries) (push (tf-bench-query case) samples)))
    (list :samples (vconcat (nreverse samples)) :edit (tf-bench-replace file))))

(defun tf-bench-report ()
  "以測試目錄的報告通知量測程式取樣，確認後離開。"
  (let* ((path (expand-file-name "find.json" user-emacs-directory))
         (ack (concat path ".ack"))
         (deadline (+ (float-time) 240))
         (coding-system-for-write 'utf-8-unix)
         (result (condition-case failure (tf-bench-run)
                   ((error quit) (list :failure (error-message-string failure))))))
    (write-region (json-encode result) nil path nil 'silent)
    (while (and (not (file-exists-p ack)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (kill-emacs (if (file-exists-p ack) 0 1))))

(add-hook 'window-setup-hook #'tf-bench-report 95)
;;; benchmark-find.el ends here
