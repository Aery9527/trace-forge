;;; traceforge-git-inspector.el --- Git 提交變更與詳情 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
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
(defvar traceforge-git-inspector--path nil "目前選取的歷史檔名。")
(defvar traceforge-git-inspector--complete-path nil "完整顯示時指定的歷史檔名。")
(defvar traceforge-git-inspector--complete nil "已完整顯示的版本。")
(defvar traceforge-git-inspector--shown nil "畫面內容所屬版本。")
(defvar traceforge-git-inspector--summary nil "變更總數與比較基準。")
(defvar traceforge-git-inspector--request nil "要求識別，每次使用版本號的新副本。")
(defvar traceforge-git-inspector--job nil "本檢視提出的查詢。")
(defvar traceforge-git-inspector--timer nil "延遲、輪詢或交付計時器。")

(defvar traceforge-git-inspector--open nil "開啟所選變更的命令。")
(defvar traceforge-git-inspector--parent nil "比較基準的版本，初始提交為 nil。")
(defvar traceforge-git-inspector--rows [] "完整清單，保留每筆變更物件的身分。")
(defvar traceforge-git-inspector--loaded 0 "已顯示的變更筆數。")
(defvar traceforge-git-inspector--clicked nil "同一清單內第一擊的變更物件。")
(defvar traceforge-git-inspector--selection nil "選取列的反白標記與索引。")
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
        traceforge-git-inspector--token nil traceforge-git-inspector--selected nil traceforge-git-inspector--path nil)
  (unless (or (buffer-live-p traceforge-git-inspector--files) (buffer-live-p traceforge-git-inspector--info))
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git-inspector-reset))
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-git-inspector--authorized)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-inspector--authorized))

(defun traceforge-git-inspector--detach ()
  "保留解除管理的文字，清空仍由檢視管理的另一窗。"
  (when (memq (current-buffer) (list traceforge-git-inspector--files traceforge-git-inspector--info))
    (if (eq (current-buffer) traceforge-git-inspector--files)
        (progn
          (traceforge-actions-set-tool nil)
          (setq traceforge-git-inspector--files nil))
      (setq traceforge-git-inspector--info nil))
    (remove-hook 'kill-buffer-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'after-set-visited-file-name-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'change-major-mode-hook #'traceforge-git-inspector--detach t)
    (remove-hook 'window-scroll-functions #'traceforge-git-inspector--scroll t)
    (kill-local-variable 'header-line-format)
    (kill-local-variable 'cursor-type)
    (use-local-map nil)
    (traceforge-git-inspector--unwatch)
    (traceforge-git-inspector--notice "提交檢視已關閉，請重新開啟 Git Log")))

(defun traceforge-git-inspector--create (name truncate)
  "建立 NAME 唯讀窗格，TRUNCATE 非空時不換行。"
  (with-current-buffer (generate-new-buffer name)
    (special-mode)
    (buffer-disable-undo)
    (setq-local truncate-lines truncate truncate-partial-width-windows nil bidi-paragraph-direction 'left-to-right)
    (use-local-map (define-keymap "<escape>" #'traceforge-workbench-focus))
    (when truncate
      (setq-local cursor-type nil)
      (traceforge-actions-set-tool 'git-changes)
      (traceforge-git-inspector--keys)
      (add-hook 'window-scroll-functions #'traceforge-git-inspector--scroll nil t))
    (add-hook 'kill-buffer-hook #'traceforge-git-inspector--detach nil t)
    (add-hook 'after-set-visited-file-name-hook #'traceforge-git-inspector--detach nil t)
    (add-hook 'change-major-mode-hook #'traceforge-git-inspector--detach nil t)
    (current-buffer)))

(defun traceforge-git-inspector-open (source toggle &optional open)
  "為 SOURCE 準備變更與詳情緩衝區，TOGGLE 用來切換詳情，OPEN 開啟變更。"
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
          traceforge-git-inspector--token token traceforge-git-inspector--toggle toggle
          traceforge-git-inspector--open open)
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
  (when traceforge-git-inspector--selection (delete-overlay traceforge-git-inspector--selection))
  (setq traceforge-git-inspector--clicked nil
        traceforge-git-inspector--rows [] traceforge-git-inspector--loaded 0
        traceforge-git-inspector--selection nil traceforge-git-inspector--parent nil
        traceforge-git-inspector--complete nil traceforge-git-inspector--complete-path nil
        traceforge-git-inspector--shown oid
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
       (setq traceforge-git-inspector--token nil traceforge-git-inspector--selected nil traceforge-git-inspector--path nil)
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

(defun traceforge-git-inspector--insert (item)
  "插入一筆變更 ITEM，標示路徑和內容限制。"
  (let* ((old (traceforge-git-change-old item))
         (before (traceforge-git-change-old-mode item)) (after (traceforge-git-change-mode item))
         (modes (list before after)) (reason (traceforge-git-change-reason item))
         (status (traceforge-git-change-status item)))
    (insert "  " (propertize status 'face (pcase status ("A" 'success) ("D" 'error) (_ 'font-lock-keyword-face)))
            "  " (traceforge-git-query-display-path (traceforge-git-change-path item)))
    (when old (insert "  ← " (traceforge-git-query-display-path old)))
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
        (cl-loop repeat 200 while (< traceforge-git-inspector--loaded (length traceforge-git-inspector--rows))
                 do (traceforge-git-inspector--insert (aref traceforge-git-inspector--rows traceforge-git-inspector--loaded))
                 (cl-incf traceforge-git-inspector--loaded)))
      (set-buffer-modified-p nil))))

(defun traceforge-git-inspector--mark (index)
  "將第 INDEX 筆變更標為選取。必要時追加內容，不切換焦點。"
  (with-current-buffer traceforge-git-inspector--files
    (while (>= index traceforge-git-inspector--loaded)
      (traceforge-git-inspector--append))
    (goto-char (point-min))
    (forward-line index)
    (unless traceforge-git-inspector--selection
      (setq traceforge-git-inspector--selection (make-overlay (point) (point)))
      (overlay-put traceforge-git-inspector--selection 'face '(:inherit highlight :extend t)))
    (overlay-put traceforge-git-inspector--selection 'index index)
    (move-overlay traceforge-git-inspector--selection (point) (1+ (line-end-position)))
    (when-let* ((window (get-buffer-window (current-buffer))))
      (set-window-point window (point)))))

(defun traceforge-git-inspector--ready-p ()
  "完整結果須同時符合目前選取的版本與歷史檔名。"
  (and traceforge-git-inspector--complete
       (equal traceforge-git-inspector--selected traceforge-git-inspector--complete)
       (equal traceforge-git-inspector--path traceforge-git-inspector--complete-path)))

(defun traceforge-git-inspector--check ()
  "拒絕失效、過期及尚未完成的清單，回傳選取索引。"
  (unless (and (traceforge-git-inspector--authorized)
               traceforge-git-inspector--selection (traceforge-git-inspector--ready-p)
               (equal traceforge-git-inspector--shown traceforge-git-inspector--complete))
    (user-error "請先選取已載入的提交變更"))
  (overlay-get traceforge-git-inspector--selection 'index))

(defun traceforge-git-inspector-selection ()
  "回傳目前版本、第一父版本和選取的變更物件。"
  (let ((index (traceforge-git-inspector--check)))
    (list traceforge-git-inspector--complete traceforge-git-inspector--parent
          (aref traceforge-git-inspector--rows index))))

(defun traceforge-git-inspector-adjacent (item step)
  "從 ITEM 往 STEP 方向選取相鄰可比較的項目，回傳新選取。"
  (traceforge-git-inspector--check)
  (unless (memq step '(-1 1)) (user-error "換檔方向無效"))
  (let* ((rows traceforge-git-inspector--rows) (index (seq-position rows item #'eq)))
    (unless index (user-error "提交選取已改變"))
    (cl-loop for i = (+ index step) then (+ i step)
             while (and (>= i 0) (< i (length rows)))
             unless (traceforge-git-change-limited (aref rows i))
             return (progn (traceforge-git-inspector--mark i) (traceforge-git-inspector-selection))
             finally (user-error "已無其他可比較的檔案"))))

(defun traceforge-git-inspector--move (where)
  "依 WHERE 在變更清單中逐列或逐頁選取。"
  (let* ((index (traceforge-git-inspector--check))
         (page (max 1 (1- (window-body-height))))
         (next (pcase where
                 ('first 0)
                 ('last (1- traceforge-git-inspector--loaded))
                 ('prior (- index page))
                 ('next (+ index page))
                 (_ (+ index where)))))
    (traceforge-git-inspector--mark (max 0 (min next (1- (length traceforge-git-inspector--rows)))))))

(defun traceforge-git-inspector--click (event)
  "選取 EVENT 指向的變更，雙擊時呼叫開啟命令。"
  (interactive "e")
  (let* ((at (event-end event)) (window (posn-window at)) (pos (posn-point at)))
    (when (and (window-live-p window) (eq (window-buffer window) traceforge-git-inspector--files))
      (select-window window)
      (let ((first traceforge-git-inspector--clicked) (kind (car (event-modifiers (car event)))))
        (setq traceforge-git-inspector--clicked nil)
        (when (and (integerp pos) (< pos (point-max)) traceforge-git-inspector--selection)
          (traceforge-git-inspector--check)
          (let* ((index (1- (line-number-at-pos pos))) (row (aref traceforge-git-inspector--rows index))
                 (origin (point)) (partial (cddr (pos-visible-in-window-p pos window t))))
            (traceforge-git-inspector--mark index)
            ;; 保留部分可見列的原捲動位置，避免第二擊落在其他檔案。
            (when partial (goto-char origin))
            (when (eq kind 'click) (setq traceforge-git-inspector--clicked row))
            (when (and (eq kind 'double) (eq first row) traceforge-git-inspector--open)
              (call-interactively traceforge-git-inspector--open))))))))

(defun traceforge-git-inspector--keys ()
  "在變更清單加入選列與開啟操作。"
  (let ((map (current-local-map)))
    (pcase-dolist (`(,key . ,where) '(([up] . -1) ([down] . 1) ([prior] . prior)
                                      ([next] . next) ([home] . first) ([end] . last)))
      (define-key map key (lambda () (interactive) (traceforge-git-inspector--move where))))
    (define-key map [down-mouse-1] #'ignore)
    (define-key map [drag-mouse-1] #'ignore)
    (dolist (key '([mouse-1] [double-mouse-1] [triple-mouse-1]))
      (define-key map key #'traceforge-git-inspector--click))))

(defun traceforge-git-inspector--tail (window)
  "確認 WINDOW 顯示變更末尾後再追加。"
  (setq traceforge-git-inspector--scroll-timer nil)
  (when (and (< traceforge-git-inspector--loaded (length traceforge-git-inspector--rows))
             (window-live-p window)
             (eq (window-buffer window) traceforge-git-inspector--files)
             (traceforge-git-inspector--authorized))
    (with-current-buffer traceforge-git-inspector--files
      (when (pos-visible-in-window-p (1- (point-max)) window t)
        (traceforge-git-inspector--append)))))

(defun traceforge-git-inspector--scroll (window &optional _start)
  "在 WINDOW 捲動後排程檢查，不在重畫時修改內容。"
  (when (and (< traceforge-git-inspector--loaded (length traceforge-git-inspector--rows))
             (not traceforge-git-inspector--scroll-timer))
    (setq traceforge-git-inspector--scroll-timer (run-at-time 0 nil #'traceforge-git-inspector--tail window))))

(defun traceforge-git-inspector--cancel-scroll ()
  "取消先前的追加排程。"
  (when traceforge-git-inspector--scroll-timer
    (cancel-timer traceforge-git-inspector--scroll-timer)
    (setq traceforge-git-inspector--scroll-timer nil)))

(defun traceforge-git-inspector--match (rows path)
  "找出 ROWS 中唯一符合 PATH 且路徑可辨識的變更。"
  (when path
    (let (found)
      (catch 'duplicate
        (dolist (item rows)
          (when (and (not (traceforge-git-change-path-reason item))
                     (equal (traceforge-git-change-path item) path))
            (when found (throw 'duplicate nil))
            (setq found item)))
        found))))

(defun traceforge-git-inspector--render (data)
  "顯示 DATA。變更查詢失敗時保留詳情，允許同一版本重試。"
  (let* ((reason (traceforge-git-details-changes-error data))
         (rows (traceforge-git-details-changes data))
         (path (unless reason traceforge-git-inspector--path))
         (match (traceforge-git-inspector--match rows path)))
    (setq traceforge-git-inspector--shown (traceforge-git-details-oid data)
          traceforge-git-inspector--complete (unless reason traceforge-git-inspector--shown)
          traceforge-git-inspector--complete-path path
          traceforge-git-inspector--summary
          (concat (when (and path (not match)) "   未列出所查檔案")
                  (unless reason (format "   %d 個檔案" (length rows)))
                  "   " (traceforge-git-inspector--basis data)))
    (traceforge-git-inspector--replace traceforge-git-inspector--info (traceforge-git-inspector--details data))
    (traceforge-git-inspector--replace traceforge-git-inspector--files (or reason (if rows "" "空提交")))
    (when (and rows (not reason))
      (setq traceforge-git-inspector--rows (if match (vconcat (list match) (remq match rows)) (vconcat rows))
            traceforge-git-inspector--parent (car (traceforge-git-details-parents data)))
      (traceforge-git-inspector--mark 0))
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

(defun traceforge-git-inspector-select (oid &optional path)
  "開啟後排程顯示 OID，優先選取 PATH，未選取版本時清空。"
  (when traceforge-git-inspector--token
    (unless (and (equal oid traceforge-git-inspector--selected) (equal path traceforge-git-inspector--path))
      (traceforge-git-inspector--stop)
      (setq traceforge-git-inspector--selected (copy-sequence oid)
            traceforge-git-inspector--path (and oid path (substring-no-properties path))))
    (cond
     ((not oid) (traceforge-git-inspector--notice ""))
     ((traceforge-git-inspector--ready-p) (traceforge-git-inspector--title))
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
          traceforge-git-inspector--toggle nil traceforge-git-inspector--open nil)
    (traceforge-git-inspector--unwatch)
    (traceforge-git-inspector--notice "")
    (dolist (buf buffers)
      (when (and (buffer-live-p buf) (not (buffer-file-name buf))) (kill-buffer buf)))))

(provide 'traceforge-git-inspector)
;;; traceforge-git-inspector.el ends here
