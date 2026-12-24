;;; benchmark-maven.el --- Maven 匯入與確認視窗量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-maven.md

(require 'json)
(defconst tfmv-rounds 20 "每組正式樣本數。")
(defconst tfmv-limit 80 "單次匯入與重查的最長等待秒數。")
(defconst tfmv-sync (kbd "C-S-o") "從預設同步鍵進入 Maven 動作。")
(defconst tfmv-included "已納入 Maven 專案" "目前來源已核對。")
(defvar tfmv-source nil "唯一的 Java 分頁。")
(defvar tfmv-last nil "上次定時回呼時間。")
(defvar tfmv-gap 0 "當前階段的最大定時回呼間隔。")
(defvar tfmv-received nil "本輪收到確認文件歸屬的回覆時間。")

(defun tfmv-ms (since)
  "自 SINCE 起的毫秒數。"
  (* 1000 (float-time (time-since since))))

(defun tfmv-tick ()
  "記錄計時器間隔，包含等待語言服務與視窗重繪期間。"
  (let ((now (current-time)))
    (when tfmv-last
      (setq tfmv-gap (max tfmv-gap (* 1000 (float-time (time-subtract now tfmv-last))))))
    (setq tfmv-last now)))

(defun tfmv-end-gap ()
  "結算目前區間，保留上次計時器時間，讓跨區間的間隔也能完整計入。"
  (prog1 (max tfmv-gap (tfmv-ms tfmv-last))
    (setq tfmv-gap 0)))

(defun tfmv-wait (ready)
  "讓行程、計時器與重繪繼續，直到 READY 成立。"
  (let ((deadline (+ (float-time) tfmv-limit)))
    (while (not (funcall ready))
      (when (> (float-time) deadline)
        (error "等候逾時 %s %s" (current-message) (traceforge-lsp-server)))
      (accept-process-output nil 0.003)
      (redisplay))))

(defun tfmv-pause (seconds)
  "在事件迴圈等候 SECONDS 秒。"
  (let ((end (+ (float-time) seconds)))
    (tfmv-wait (lambda () (>= (float-time) end)))))

(defun tfmv-open ()
  "從同步鍵量到命令返回及確認視窗重繪。"
  (let ((start (current-time)) key)
    (execute-kbd-macro tfmv-sync)
    (setq key (tfmv-ms start))
    (tfmv-wait (lambda () (and (frame-parent) (eq traceforge-maven--frame (selected-frame)))))
    (redisplay t)
    (unless (and (frame-visible-p (selected-frame))
                 (eq traceforge-maven--focus 'cancel))
      (error "確認視窗未就緒"))
    (list :key key :open (tfmv-ms start))))

(defun tfmv-origin ()
  "核對工作台已回到原始文件。"
  (unless (and (not (frame-parent)) (eq (window-buffer (selected-window)) tfmv-source))
    (error "未回到原始分頁"))
  (set-buffer tfmv-source))

(defun tfmv-cancel ()
  "量測一次開窗與還原焦點，取消後不應有許可。"
  (let ((row (tfmv-open)) (start (current-time)))
    (execute-kbd-macro [escape])
    (tfmv-origin)
    (redisplay t)
    (let ((elapsed (tfmv-ms start)))
      (when (traceforge-java-workspace-maven-allowed-p (traceforge-java-workspace-maven-option))
        (error "取消後仍獲許可"))
      (append row (list :cancel elapsed :gap (tfmv-end-gap))))))

(defvar tfmv-loading nil "是否看過本次匯入中的狀態。")
(defvar tfmv-checking nil "是否正在等候本輪匯入與重繪。")

(defun tfmv-observe ()
  "記下本輪進入匯入狀態的事實，避免把舊結果當作本次回覆。"
  (when tfmv-checking
    (with-current-buffer tfmv-source
      (when (equal (traceforge-java-lsp-maven-status) "正在匯入 Maven")
        (setq tfmv-loading t)))))

(defun tfmv-reply (original &rest args)
  "量測 ORIGINAL 處理 ARGS 的起點，只計本文件獲得肯定答覆的回呼。"
  (let ((start (current-time)))
    (prog1 (apply original args)
      (when (and tfmv-checking tfmv-loading (not tfmv-received)
                 (eq (current-buffer) tfmv-source)
                 (equal tfmv-included (traceforge-java-lsp-maven-status)))
        (setq tfmv-received start)))))

(defun tfmv-rendered-p ()
  "本次操作已收到回覆，工作台已移除匯入提示且目前分頁可用。"
  (with-current-buffer tfmv-source
    (and tfmv-received (not traceforge-maven--timer) (not traceforge-maven--notice)
         (equal (cdr traceforge-maven--state) tfmv-included)
         (equal (traceforge-java-lsp-maven-status) tfmv-included)
         (eq (traceforge-java-lsp-status) 'ready))))

(defun tfmv-import (key)
  "送出 KEY，等候本次匯入完成與重繪。"
  (setq tfmv-checking t tfmv-loading nil tfmv-received nil)
  (let ((start (current-time)) returned row)
    (execute-kbd-macro key)
    (setq returned (tfmv-ms start))
    (tfmv-wait #'tfmv-rendered-p)
    (tfmv-origin)
    (redisplay t)
    (setq row (list :key returned :paint (tfmv-ms tfmv-received) :wait (tfmv-ms start))
          tfmv-checking nil)
    (tfmv-pause 0.4)
    (unless (tfmv-rendered-p) (error "匯入狀態未穩定"))
    (append row (list :gap (tfmv-end-gap)))))

(defconst tfmv-base (file-name-as-directory (getenv "TF_MAVEN_LAB")) "本輪專用的暫存目錄。")
(defconst tfmv-root (expand-file-name "專案/" tfmv-base) "由量測腳本建立的固定專案。")

(defun tfmv-approve ()
  "只允許本輪的工作台與已複製的離線儲存庫。"
  (let ((item (traceforge-maven-operation-option traceforge-maven--dialog)))
    (unless (and (eq traceforge-maven--frame (selected-frame))
                 (eq traceforge-maven--focus 'load)
                 (file-equal-p (traceforge-maven-option-root item) tfmv-root)
                 (file-equal-p (traceforge-maven-option-repository item)
                               (expand-file-name "repo/" tfmv-base)))
      (error "不符合專用量測專案的選項")))
  (tfmv-import [return]))

(defun tfmv-save (round)
  "第 ROUND 輪切換根 POM 名稱，每次都寫入不同的有效內容。"
  (let ((pom (expand-file-name "pom.xml" tfmv-root))
        (coding-system-for-write 'utf-8-unix))
    (with-temp-buffer
      (insert-file-contents pom)
      (unless (search-forward (if (zerop (% round 2)) "<name>A</name>" "<name>B</name>") nil t)
        (error "根 POM 與預期不符"))
      (replace-match (if (zerop (% round 2)) "<name>B</name>" "<name>A</name>") t t)
      (write-region (point-min) (point-max) pom nil 'silent))))

(defun tfmv-measure ()
  "依序量測初次與後續開窗、首次匯入與儲存後重新載入。"
  (setq tfmv-source (window-buffer (selected-window)))
  (tfmv-origin)
  (unless (and (display-graphic-p) (traceforge-trust-ui-session)
               (file-equal-p (traceforge-workbench-root) tfmv-root)
               (file-equal-p buffer-file-name (expand-file-name "app/src/main/java/demo/Main.java" tfmv-root))
               (not (featurep 'traceforge-java-lsp)))
    (error "開啟量測專案的初始狀態不符"))
  (redisplay t)
  (tfmv-tick)
  (let ((timer (run-at-time 0.01 0.01 #'tfmv-tick)) first dialogs initial reloads)
    (unwind-protect
        (progn
          (setq first (tfmv-cancel))
          (dotimes (_ tfmv-rounds) (push (tfmv-cancel) dialogs))
          (add-hook 'traceforge-lsp-state-hook #'tfmv-observe)
          (advice-add 'traceforge-java-lsp--resolve :around #'tfmv-reply)
          (tfmv-open)
          (execute-kbd-macro [tab])
          (tfmv-pause 1.1)
          (setq initial (tfmv-approve))
          (dotimes (round tfmv-rounds)
            (tfmv-save round)
            (push (tfmv-import tfmv-sync) reloads))
          (list :first first :dialogs (vconcat (nreverse dialogs))
                :initial initial :reloads (vconcat (nreverse reloads))))
      (cancel-timer timer))))

(defun tfmv-run ()
  "保留本輪的全部樣本或錯誤，然後關閉專用工作台。"
  (let* ((coding-system-for-write 'utf-8-unix)
         (result (condition-case err (tfmv-measure)
                   ((error quit) (list :error (error-message-string err))))))
    (write-region (json-encode result) nil (expand-file-name "samples.json" tfmv-base) nil 'silent)
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (expand-file-name "messages.txt" tfmv-base) nil 'silent))
    (traceforge-maven-mode -1)
    (traceforge-lsp-mode -1)
    (kill-emacs (if (plist-get result :error) 1 0))))

(add-hook 'window-setup-hook #'tfmv-run 95)
