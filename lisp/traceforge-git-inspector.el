;;; traceforge-git-inspector.el --- Git 提交變更與詳情 -*- lexical-binding: t; -*-
(require 'traceforge-git-query)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-git-inspector--files nil "變更清單緩衝區。")
(defvar traceforge-git-inspector--info nil "詳情緩衝區。")
(defvar traceforge-git-inspector--source nil "工作台 Lisp 來源目錄。")
(defvar traceforge-git-inspector--root nil "開啟時的專案根目錄。")
(defvar traceforge-git-inspector--token nil "開啟時的工作階段。")
(defvar traceforge-git-inspector--toggle nil "切換詳情的互動命令。")

(defvar traceforge-git-inspector--selected nil "呼叫端上次指定的版本。")
(defvar traceforge-git-inspector--complete nil "已完整顯示的版本。")
(defvar traceforge-git-inspector--shown nil "畫面內容所屬版本。")
(defvar traceforge-git-inspector--summary nil "變更總數與比較基準。")
(defvar traceforge-git-inspector--request nil "要求識別，每次使用版本號的新副本。")
(defvar traceforge-git-inspector--job nil "本檢視提出的查詢。")
(defvar traceforge-git-inspector--timer nil "延遲、輪詢或交付計時器。")

(defvar traceforge-git-inspector--remaining nil "尚未顯示的變更。")
(defvar traceforge-git-inspector--scroll-timer nil "重畫後判斷是否追加的計時器。")

(defun traceforge-git-inspector--headers (title &optional summary)
  "以 TITLE 標明目前資料，變更另含 SUMMARY。"
  (let ((files traceforge-git-inspector--files) (info traceforge-git-inspector--info))
    (when (buffer-live-p files)
      (with-current-buffer files
        (setq-local header-line-format
                    (list "  " (propertize "Show Details" 'face 'link 'pointer 'hand 'mouse-face 'highlight
                                           'keymap (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                                                  "<header-line> <mouse-1>" traceforge-git-inspector--toggle))
                          "   " (propertize (concat title summary) 'help-echo (concat title summary))))
        (force-mode-line-update)))
    (when (buffer-live-p info)
      (with-current-buffer info
        (setq-local header-line-format (list "  詳情    " title))
        (force-mode-line-update)))))

(defun traceforge-git-inspector--unwatch ()
  "停止共用工作與監聽，不關閉緩衝區。"
  (traceforge-git-inspector--stop)
  (setq traceforge-git-inspector--root nil traceforge-git-inspector--source nil
        traceforge-git-inspector--token nil traceforge-git-inspector--selected nil)
  (unless (or (buffer-live-p traceforge-git-inspector--files) (buffer-live-p traceforge-git-inspector--info))
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git-inspector-reset))
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-git-inspector--authorized)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-inspector--authorized))

(defun traceforge-git-inspector--detach ()
  "保留解除管理的文字，清空仍由檢視管理的另一窗。"
  (when (memq (current-buffer) (list traceforge-git-inspector--files traceforge-git-inspector--info))
    (if (eq (current-buffer) traceforge-git-inspector--files)
        (setq traceforge-git-inspector--files nil)
      (setq traceforge-git-inspector--info nil))
    (remove-hook 'kill-buffer-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'after-set-visited-file-name-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'change-major-mode-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'window-scroll-functions #'traceforge-git-inspector--scroll t)
    (kill-local-variable 'header-line-format)
    (use-local-map nil)
    (traceforge-git-inspector--unwatch)
    (traceforge-git-inspector--notice "提交檢視已關閉，請重新開啟 Git Log")))

(defun traceforge-git-inspector--create (name truncate)
  "建立 NAME 唯讀窗格，TRUNCATE 非空時不換行。"
  (with-current-buffer (generate-new-buffer name)
    (special-mode)
    (buffer-disable-undo)
    (setq-local truncate-lines truncate truncate-partial-width-windows nil bidi-paragraph-direction 'left-to-right)
    (when truncate (add-hook 'window-scroll-functions #'traceforge-git-inspector--scroll nil t))
    (use-local-map (define-keymap "<escape>" #'traceforge-workbench-focus))
    (add-hook 'kill-buffer-hook #'traceforge-git-inspector--detach nil t)
    (add-hook 'after-set-visited-file-name-hook #'traceforge-git-inspector--detach nil t)
    (add-hook 'change-major-mode-hook #'traceforge-git-inspector--detach nil t)
    (current-buffer)))

(defun traceforge-git-inspector-open (source toggle)
  "為 SOURCE 準備變更與詳情緩衝區，TOGGLE 用來切換詳情。"
  (let ((root (traceforge-workbench-root)) (token (traceforge-trust-ui-session)))
    (unless (and (equal root traceforge-git-inspector--root) (eq token traceforge-git-inspector--token)
                 (equal source traceforge-git-inspector--source))
      (traceforge-git-inspector--unwatch)
      (traceforge-git-inspector--notice ""))
    (condition-case err
        (traceforge-git-query-authorize root token)
      (error
       (traceforge-git-inspector--unwatch)
       (traceforge-git-inspector--notice (error-message-string err))
       (signal (car err) (cdr err))))
    (unless (buffer-live-p traceforge-git-inspector--files)
      (setq traceforge-git-inspector--files (traceforge-git-inspector--create "*TraceForge Git Changes*" t)))
    (unless (buffer-live-p traceforge-git-inspector--info)
      (setq traceforge-git-inspector--info (traceforge-git-inspector--create "*TraceForge Git Details*" nil)))
    (setq traceforge-git-inspector--root root traceforge-git-inspector--source source
          traceforge-git-inspector--token token traceforge-git-inspector--toggle toggle)
    (add-hook 'traceforge-trust-changed-hook #'traceforge-git-inspector--authorized)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-inspector--authorized)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-git-inspector-reset)
    (traceforge-git-inspector--title (and traceforge-git-inspector--request (not traceforge-git-inspector--job)))
    (cons traceforge-git-inspector--files traceforge-git-inspector--info)))

(defun traceforge-git-inspector--title (&optional waiting)
  "更新版本標頭。WAITING 時保留先前內容的版本。"
  (let ((oid traceforge-git-inspector--shown))
    (traceforge-git-inspector--headers
     (concat (when waiting "等候中  ") (when oid (substring oid 0 8)))
     traceforge-git-inspector--summary)))

(defun traceforge-git-inspector--replace (buffer text)
  "在 BUFFER 以 TEXT 取代目前內容，從首行顯示。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (widen)
        (erase-buffer)
        (insert text)
        (goto-char (point-min))
        (set-buffer-modified-p nil)
        (dolist (window (get-buffer-window-list buffer nil t))
          (set-window-start window (point-min))
          (set-window-point window (point-min)))))))

(defun traceforge-git-inspector--notice (text &optional oid)
  "清空兩窗並顯示 TEXT。OID 是對應的版本。"
  (traceforge-git-inspector--cancel-scroll)
  (setq traceforge-git-inspector--remaining nil traceforge-git-inspector--complete nil traceforge-git-inspector--shown oid
        traceforge-git-inspector--summary nil)
  (traceforge-git-inspector--replace traceforge-git-inspector--files text)
  (traceforge-git-inspector--replace traceforge-git-inspector--info text)
  (traceforge-git-inspector--title))

(defun traceforge-git-inspector--visible ()
  "至少一個受管理的緩衝區仍在畫面上。"
  (or (get-buffer-window traceforge-git-inspector--files t)
      (get-buffer-window traceforge-git-inspector--info t)))

(defun traceforge-git-inspector--stop ()
  "先讓舊通知失效，再取消本檢視的工作。"
  (let ((job traceforge-git-inspector--job))
    (setq traceforge-git-inspector--job nil traceforge-git-inspector--request nil)
    (when traceforge-git-inspector--timer
      (cancel-timer traceforge-git-inspector--timer)
      (setq traceforge-git-inspector--timer nil))
    (when (and job (traceforge-git-query-active-p job)) (traceforge-git-query-cancel job))))

(defun traceforge-git-inspector--authorized ()
  "核對開啟時的授權。失權後須重新開啟。"
  (when traceforge-git-inspector--token
    (condition-case err
        (progn (traceforge-git-query-authorize traceforge-git-inspector--root traceforge-git-inspector--token) t)
      (error
       (traceforge-git-inspector--stop)
       (setq traceforge-git-inspector--token nil traceforge-git-inspector--selected nil)
       (traceforge-git-inspector--notice (error-message-string err))
       nil))))

(defun traceforge-git-inspector--current (request)
  "檢查 REQUEST 的身分、授權和可見性。"
  (and (eq request traceforge-git-inspector--request)
       (traceforge-git-inspector--authorized)
       (or (traceforge-git-inspector--visible) (progn (traceforge-git-inspector-hide) nil))))

(defun traceforge-git-inspector--time (time)
  "轉為本機時間；缺少 TIME 時仍保留身分資料。"
  (or (and time (ignore-errors (format-time-string "%Y-%m-%d %H:%M" time))) "時間不明"))

(defun traceforge-git-inspector--details (data)
  "組合 DATA 的訊息、作者與版本。"
  (let ((author (traceforge-git-details-author data)) (email (traceforge-git-details-email data))
        (time (traceforge-git-details-time data)) (committer (traceforge-git-details-committer data))
        (address (traceforge-git-details-committer-email data)) (stamp (traceforge-git-details-commit-time data)))
    (concat (traceforge-git-details-message data)
            (when (traceforge-git-details-truncated data) "\n（訊息已截短）")
            "\n\n作者  " author " <" email ">    " (traceforge-git-inspector--time time)
            (cond
             ((not (and (equal author committer) (equal email address)))
              (concat "\n提交者  " committer " <" address ">    " (traceforge-git-inspector--time stamp)))
             ((not (equal time stamp)) (concat "\n提交時間  " (traceforge-git-inspector--time stamp))))
            "\n版本  " (traceforge-git-details-oid data)
            (mapconcat (lambda (parent) (concat "\n父版本  " parent)) (traceforge-git-details-parents data)))))

(defun traceforge-git-inspector--basis (data)
  "指出 DATA 的比較對象，不把缺少父版本的淺層歷史當成初始提交。"
  (let ((parents (traceforge-git-details-parents data)))
    (cond
     ((cdr parents) (format "相對第一父版本 %s，共 %d 個父版本" (substring (car parents) 0 8) (length parents)))
     (parents (concat "相對父版本 " (substring (car parents) 0 8)))
     ((traceforge-git-details-changes-error data) "無法確認比較基準")
     (t "初始提交，與空樹比較"))))

(defun traceforge-git-inspector--path (name)
  "以單行顯示 NAME，不讓控制字元影響後續欄位。"
  (replace-regexp-in-string
   (rx (in "\0-\37\177-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u206f")) "�" name t t))

(defun traceforge-git-inspector--insert (item)
  "插入一筆變更 ITEM，標示路徑和內容限制。"
  (let* ((old (traceforge-git-change-old item))
         (before (traceforge-git-change-old-mode item)) (after (traceforge-git-change-mode item))
         (modes (list before after)) (reason (traceforge-git-change-reason item))
         (status (traceforge-git-change-status item)))
    (insert "  " (propertize status 'face (pcase status ("A" 'success) ("D" 'error) (_ 'font-lock-keyword-face)))
            "  " (traceforge-git-inspector--path (traceforge-git-change-path item)))
    (when old (insert "  ← " (traceforge-git-inspector--path old)))
    (when (and before after (not (equal before after))) (insert "  " before " → " after))
    (when (member "120000" modes) (insert "  符號連結"))
    (when (member "160000" modes) (insert "  子模組"))
    (when reason (insert "  " reason))
    (insert "\n")))

(defun traceforge-git-inspector--append ()
  "從同一份查詢結果追加至多 200 筆，不移動選取視窗。"
  (with-current-buffer traceforge-git-inspector--files
    (let ((inhibit-read-only t))
      (save-excursion
        (goto-char (point-max))
        (cl-loop repeat 200 while traceforge-git-inspector--remaining
                 do (traceforge-git-inspector--insert (pop traceforge-git-inspector--remaining))))
      (set-buffer-modified-p nil))))

(defun traceforge-git-inspector--tail (window)
  "確認 WINDOW 顯示變更末尾後再追加。"
  (setq traceforge-git-inspector--scroll-timer nil)
  (when (and traceforge-git-inspector--remaining (window-live-p window)
             (eq (window-buffer window) traceforge-git-inspector--files)
             (traceforge-git-inspector--authorized))
    (with-current-buffer traceforge-git-inspector--files
      (when (pos-visible-in-window-p (1- (point-max)) window t)
        (traceforge-git-inspector--append)))))

(defun traceforge-git-inspector--scroll (window &optional _start)
  "在 WINDOW 捲動後排程檢查，不在重畫時修改內容。"
  (when (and traceforge-git-inspector--remaining (not traceforge-git-inspector--scroll-timer))
    (setq traceforge-git-inspector--scroll-timer (run-at-time 0 nil #'traceforge-git-inspector--tail window))))

(defun traceforge-git-inspector--cancel-scroll ()
  "取消先前的追加排程。"
  (when traceforge-git-inspector--scroll-timer
    (cancel-timer traceforge-git-inspector--scroll-timer)
    (setq traceforge-git-inspector--scroll-timer nil)))

(defun traceforge-git-inspector--render (data)
  "顯示 DATA。變更查詢失敗時保留詳情，允許同一版本重試。"
  (let ((reason (traceforge-git-details-changes-error data))
        (rows (traceforge-git-details-changes data)))
    (setq traceforge-git-inspector--shown (traceforge-git-details-oid data)
          traceforge-git-inspector--complete (unless reason traceforge-git-inspector--shown)
          traceforge-git-inspector--summary
          (concat (unless reason (format "   %d 個檔案" (length rows)))
                  "   " (traceforge-git-inspector--basis data)))
    (traceforge-git-inspector--replace traceforge-git-inspector--info (traceforge-git-inspector--details data))
    (traceforge-git-inspector--replace traceforge-git-inspector--files (or reason (if rows "" "空提交")))
    (setq traceforge-git-inspector--remaining (unless reason rows))
    (when traceforge-git-inspector--remaining (traceforge-git-inspector--append))
    (traceforge-git-inspector--title)))

(defun traceforge-git-inspector--deliver (request data reason)
  "只交付目前 REQUEST 的 DATA 或失敗 REASON。"
  (when (traceforge-git-inspector--current request)
    (traceforge-git-inspector--stop)
    (if reason (traceforge-git-inspector--notice reason request)
      (traceforge-git-inspector--render data))))

(defun traceforge-git-inspector--launch (request)
  "在空閒時查詢 REQUEST。回呼只排程交付，不在 Git 回呼內重畫。"
  (let (received)
    (condition-case err
        (let* ((callback
                (lambda (data reason)
                  (when (and (not received) (eq request traceforge-git-inspector--request))
                    (setq received t traceforge-git-inspector--job nil)
                    (cancel-timer traceforge-git-inspector--timer)
                    (setq traceforge-git-inspector--timer
                          (run-at-time 0 nil #'traceforge-git-inspector--deliver request data reason)))))
               (job (traceforge-git-query-details traceforge-git-inspector--source request callback)))
          (cond
           ((eq request traceforge-git-inspector--request)
            (unless received (setq traceforge-git-inspector--job job))
            (traceforge-git-inspector--notice "載入中…" request))
           ((traceforge-git-query-active-p job) (traceforge-git-query-cancel job))))
      (error
       (unless (or received (traceforge-git-query-busy-p))
         (traceforge-git-inspector--deliver request nil (error-message-string err)))))))

(defun traceforge-git-inspector--poll (request)
  "等候空閒並偵測 REQUEST 是否遭取代。"
  (when (traceforge-git-inspector--current request)
    (when (and traceforge-git-inspector--job
               (not (traceforge-git-query-active-p traceforge-git-inspector--job)))
      (setq traceforge-git-inspector--job nil)
      (traceforge-git-inspector--title t))
    (unless (or traceforge-git-inspector--job (traceforge-git-query-busy-p))
      (traceforge-git-inspector--launch request))))

(defun traceforge-git-inspector-select (oid)
  "開啟後排程顯示 OID，未選取時清空。"
  (when traceforge-git-inspector--token
    (unless (equal oid traceforge-git-inspector--selected)
      (traceforge-git-inspector--stop)
      (setq traceforge-git-inspector--selected (copy-sequence oid)))
    (cond
     ((not oid) (traceforge-git-inspector--notice ""))
     ((equal oid traceforge-git-inspector--complete) (traceforge-git-inspector--title))
     ((not (traceforge-git-inspector--visible)) (traceforge-git-inspector-hide))
     ((not traceforge-git-inspector--request)
      (traceforge-git-inspector--title t)
      (setq traceforge-git-inspector--request (substring-no-properties oid)
            traceforge-git-inspector--timer
            (run-at-time 0.15 0.1 #'traceforge-git-inspector--poll traceforge-git-inspector--request))))))

(defun traceforge-git-inspector-hide ()
  "隱藏時停止本檢視的工作。"
  (traceforge-git-inspector--cancel-scroll)
  (traceforge-git-inspector--stop))

(defun traceforge-git-inspector-reset ()
  "清理工作與緩衝區。"
  (let ((buffers (list traceforge-git-inspector--files traceforge-git-inspector--info)))
    (setq traceforge-git-inspector--files nil traceforge-git-inspector--info nil
          traceforge-git-inspector--toggle nil)
    (traceforge-git-inspector--unwatch)
    (traceforge-git-inspector--notice "")
    (dolist (buf buffers)
      (when (and (buffer-live-p buf) (not (buffer-file-name buf))) (kill-buffer buf)))))

(provide 'traceforge-git-inspector)
;;; traceforge-git-inspector.el ends here
