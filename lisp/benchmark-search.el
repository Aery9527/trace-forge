;;; benchmark-search.el --- 原生工作台專案檔案搜尋量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-search.md
(require 'json)

(defconst tf-nav-size 50000 "專案檔案總數。")
(defconst tf-nav-first "dir-00/unit-00000.txt" "工作台預先開啟的檔案。")
(defconst tf-nav-cases
  (list (list "u" tf-nav-size tf-nav-first)
        '("unit-49999" 1 "dir-99/unit-49999.txt")
        '("zzzzz" 0 nil))
  "查詢、完整結果數及預期首筆。")
(defvar tf-nav-launches 0 "本輪開始列舉的次數。")

(defun tf-nav-start ()
  "觀察列舉次數，確認更改查詢時沒有重啟。"
  (cl-incf tf-nav-launches))

(defun tf-nav-ms (start)
  "回傳 START 至今的毫秒數。"
  (* 1000.0 (float-time (time-since start))))

(defun tf-nav-event (timeout)
  "在 TIMEOUT 秒內只接受視窗事件，鍵盤或滑鼠操作使整次量測失效。"
  (let ((event (read-event nil nil timeout)))
    (when (and event (not (memq (car-safe event) '(switch-frame focus-in focus-out))))
      (error "量測受到外部輸入干擾 %S" event))
    event))

(defun tf-nav-drain ()
  "處理先前的視窗事件，避免干擾大量檔案的篩選。"
  (while (tf-nav-event 0.001)))

(defun tf-nav-wait (start)
  "從 START 起等到視窗可見且結果完整，計至重繪結束。"
  (let ((limit 60000))
    (while (or traceforge-search--process traceforge-search--timer
               (not (eq (frame-visible-p traceforge-search--frame) t))
               (not (redisplay t)))
      (when (> (tf-nav-ms start) limit) (error "搜尋或重繪逾時"))
      (tf-nav-event 0.005))
    (when (> (tf-nav-ms start) limit) (error "搜尋或重繪逾時"))
    (tf-nav-ms start)))

(defun tf-nav-check (case)
  "檢查 CASE 的結果、順序與完整列舉。"
  (let ((first (nth 2 case)))
    (unless (and (not traceforge-search--failure)
                 (= tf-nav-launches 1)
                 (= (length traceforge-search--paths) tf-nav-size)
                 (= (length traceforge-search--items) (nth 1 case))
                 (zerop traceforge-search--index)
                 (equal (traceforge-search--selected)
                        (when first (cons 'file (expand-file-name first (traceforge-workbench-root))))))
      (error "查詢 %s 錯誤，列舉 %d 次，路徑 %d，結果 %d，選取 %S，診斷 %S"
             (car case) tf-nav-launches (length traceforge-search--paths)
             (length traceforge-search--items) (traceforge-search--selected)
             traceforge-search--failure))))

(defun tf-nav-query (case)
  "在空白 Files 欄位插入 CASE 的查詢，核對結果後清空。"
  (tf-nav-drain)
  (unless (and traceforge-search--folded (eq (current-buffer) traceforge-search--query)
               (zerop (buffer-size)))
    (error "查詢欄沒有收合或焦點不正確"))
  (let ((start (current-time)) elapsed)
    (insert (car case))
    (setq elapsed (tf-nav-wait start))
    (tf-nav-check case)
    (erase-buffer)
    (unless (= (length traceforge-search--paths) tf-nav-size)
      (error "清空查詢時失去檔案清單"))
    (redisplay t)
    elapsed))

(defun tf-nav-round (case)
  "從開啟空白 Files 到關閉，量測 CASE 的首次與再次查詢。"
  (tf-nav-drain)
  (setq tf-nav-launches 0)
  (let ((home (selected-frame)) (start (current-time)) popup first repeat)
    (traceforge-search-open 'files)
    (setq popup (tf-nav-wait start)
          first (tf-nav-query case)
          repeat (tf-nav-query case))
    (traceforge-search-close)
    (tf-nav-drain)
    (unless (and (eq (selected-frame) home) (redisplay t))
      (error "未回到工作台"))
    (list :group (car case) :popupMs popup :firstMs first :repeatMs repeat
          :cycleMs (tf-nav-ms start))))

(defun tf-nav-run ()
  "在同一個工作台各預熱一次，再輪流量測三種查詢各二十次。"
  (traceforge-workbench-focus)
  (unless (and (eq window-system 'w32)
               (equal buffer-file-name (expand-file-name tf-nav-first (traceforge-workbench-root))))
    (error "未開啟指定的測試專案"))
  (advice-add 'traceforge-search--start :before #'tf-nav-start)
  (mapc #'tf-nav-round tf-nav-cases)
  (let (samples)
    (dotimes (_ 20)
      (dolist (case tf-nav-cases) (push (tf-nav-round case) samples)))
    (list :samples (vconcat (nreverse samples)))))

(defun tf-nav-report ()
  "以測試目錄的報告通知量測程式取樣，確認後離開。"
  (let* ((path (expand-file-name "search.json" user-emacs-directory))
         (ack (concat path ".ack"))
         (deadline (+ (float-time) 900))
         (coding-system-for-write 'utf-8-unix)
         (result (condition-case failure (tf-nav-run)
                   ((error quit) (list :failure (error-message-string failure))))))
    (write-region (json-encode result) nil path nil 'silent)
    (while (and (not (file-exists-p ack)) (< (float-time) deadline))
      (accept-process-output nil 0.02))
    (kill-emacs (if (file-exists-p ack) 0 1))))

(add-hook 'window-setup-hook #'tf-nav-report 95)
;;; benchmark-search.el ends here
