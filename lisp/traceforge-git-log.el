;;; traceforge-git-log.el --- Git 歷史清單 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-git-query)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar-local traceforge-git-log--maps nil "只在歷史清單優先使用的重新整理鍵位。")
(defvar traceforge-git-log--buffer nil "歷史清單的專屬緩衝區。")
(defvar traceforge-git-log--source nil "工作台 Lisp 來源目錄。")
(defvar traceforge-git-log--root nil "工作台根目錄。")
(defvar traceforge-git-log--token nil "開啟時取得的信任識別。")
(defvar traceforge-git-log--branch nil "選用的分支完整引用名。")
(defvar traceforge-git-log--file nil "選用的單一檔案相對路徑，與分支互斥。")
(defvar traceforge-git-log--header nil "呼叫端提供的分頁標頭。")
(defvar traceforge-git-log--start nil "第一頁使用的完整提交版本。")
(defvar traceforge-git-log--next nil "下一頁首筆的版本。")
(defvar traceforge-git-log--count 0 "目前已載入筆數。")
(defvar traceforge-git-log--footer 1 "清單操作列的起點。")
(defvar traceforge-git-log--selection nil "選取列的標記。")
(defvar traceforge-git-log--request nil "要求識別，內容是階段 resolve、first 或 more 與首頁指定版本。")
(defvar traceforge-git-log--job nil "本清單啟動的查詢。")
(defvar traceforge-git-log--timer nil "等候、偵測取代或交付計時器。")
(defvar traceforge-git-log--scroll-timer nil "捲動結束後確認是否翻頁的排程。")
(defvar traceforge-git-log--paused nil "收合中暫緩的操作。")
(defvar traceforge-git-log--retry nil "有錯誤時只接受手動重試。")
(defvar traceforge-git-log--notice nil "載入狀態或失敗原因。")
(defvar traceforge-git-log--hint nil "目前重新整理的鍵位提示。")

(defvar traceforge-git-log-selection-hook nil "通知接收者目前所選的版本號，清空時傳入 nil。")

(defun traceforge-git-log--selected-row ()
  "取得反白列，與游標所在位置無關。"
  (when (and (buffer-live-p traceforge-git-log--buffer) (> traceforge-git-log--count 0))
    (with-current-buffer traceforge-git-log--buffer
      (save-restriction
        (widen)
        (when-let* ((pos (overlay-start traceforge-git-log--selection)))
          (get-text-property pos 'traceforge-git-log-row))))))

(defun traceforge-git-log-selected-oid ()
  "回傳目前選取的完整版本號副本，未選取時回傳 nil。"
  (when-let* ((row (traceforge-git-log--selected-row)))
    (substring-no-properties (traceforge-git-revision-oid row))))

(defun traceforge-git-log-selected-path ()
  "回傳反白列當時的檔名副本，無檔案目標或無可用名稱時回傳 nil。"
  (when-let* ((_ traceforge-git-log--file)
              (row (traceforge-git-log--selected-row))
              (path (traceforge-git-revision-path row)))
    (substring-no-properties path)))

(defvar traceforge-git-log--generation 0 "重入時辨識已過期的選取通知。")

(defun traceforge-git-log--notify ()
  "逐一通知目前選取。接收者觸發新通知時，停止傳遞舊通知。"
  (let ((generation (cl-incf traceforge-git-log--generation))
        (oid (traceforge-git-log-selected-oid)))
    (run-hook-wrapped
     'traceforge-git-log-selection-hook
     (lambda (receiver)
       (condition-case err
           (save-current-buffer
             (save-selected-window (funcall receiver (copy-sequence oid))))
         ((error quit) (message "無法通知歷史選取變更：%s" (error-message-string err))))
       (/= generation traceforge-git-log--generation)))))

(defun traceforge-git-log--select (position)
  "移至 POSITION 的提交並標記整列。"
  (goto-char (min position (1- traceforge-git-log--footer)))
  (beginning-of-line)
  (move-overlay traceforge-git-log--selection (point) (1+ (line-end-position))))

(defun traceforge-git-log--column (text width stop)
  "將 TEXT 截至 WIDTH 格，讓下一欄對齊 STOP。"
  ;; 零寬字元可能使前綴不足以決定截斷位置，此時仍量完整欄位。
  (let* ((prefix (and (> (length text) (* 2 width)) (substring text 0 (* 2 width))))
         (value (if (and prefix (> (string-width prefix) width)) prefix text))
         (label (truncate-string-to-width value width nil nil "…"))
         (gap (make-string (- (+ width 2) (string-width label)) ?\s)))
    (concat label (propertize gap 'display (list 'space :align-to stop)))))

(defun traceforge-git-log--columns ()
  "依最窄的可見窗格顯示欄位，不重建已載入的提交。"
  ;; 另一個窗格換掉清單時，本窗格的尺寸可能沒有改變。
  (when-let* ((windows (get-buffer-window-list (current-buffer) nil 'visible)))
    (let* ((width (apply #'min (mapcar #'window-body-width windows)))
           (hidden (cond ((< width 84) '(traceforge-log-author traceforge-log-date))
                         ((< width 108) '(traceforge-log-author)))))
      (unless (equal hidden buffer-invisibility-spec)
        (setq-local buffer-invisibility-spec hidden)
        (force-window-update (current-buffer))))))

(defun traceforge-git-log--insert (row)
  "在目前位置插入一列提交 ROW。"
  (let* ((subject (traceforge-git-revision-subject row))
         (author (traceforge-git-revision-author row))
         (stamp (traceforge-git-revision-time row))
         (date (and stamp (ignore-errors (format-time-string "%Y-%m-%d %H:%M" stamp))))
         (hint (concat subject "\n" author "    " date "\n" (traceforge-git-revision-oid row))))
    (insert (propertize
             (concat "  " (traceforge-git-log--column (if (string-empty-p subject) "（無主旨）" subject) 64 68)
                     (propertize (traceforge-git-log--column author 22 92) 'invisible 'traceforge-log-author)
                     (propertize (or date "") 'invisible 'traceforge-log-date) "\n")
             'traceforge-git-log-row row
             'help-echo (propertize hint 'help-echo-inhibit-substitution t)))))

(defun traceforge-git-log--button (text command &optional hint)
  "在操作列插入 TEXT，點擊時執行 COMMAND，提示 HINT。"
  (insert (propertize text 'traceforge-git-log-action command 'mouse-face 'highlight
                      'pointer 'hand 'face 'link 'help-echo (or hint text)) "    "))

(defun traceforge-git-log--status ()
  "只更新操作列，不移動選取。"
  (let ((inhibit-read-only t))
    (save-excursion
      (delete-region traceforge-git-log--footer (point-max))
      (goto-char traceforge-git-log--footer)
      (insert "  ")
      (when traceforge-git-log--token
        (traceforge-git-log--button "重新整理" #'traceforge-git-log--refresh traceforge-git-log--hint)
        (when (and traceforge-git-log--next (not (eq traceforge-git-log--retry 'first)))
          (traceforge-git-log--button "載入更多" #'traceforge-git-log--more))
        (when (> traceforge-git-log--count 0) (insert (format "%d 筆    " traceforge-git-log--count))))
      (when traceforge-git-log--notice (insert (propertize traceforge-git-log--notice 'face (if traceforge-git-log--retry 'error 'shadow)))))
    (set-buffer-modified-p nil)))

(defun traceforge-git-log--clear ()
  "清除所有提交與選取。"
  (let ((inhibit-read-only t))
    (delete-overlay traceforge-git-log--selection)
    (erase-buffer)
    (setq traceforge-git-log--start nil traceforge-git-log--next nil traceforge-git-log--count 0 traceforge-git-log--footer (point-min) traceforge-git-log--retry nil)))

(defun traceforge-git-log--render (page more)
  "顯示 PAGE。MORE 非空時只附加新列，保留原有視窗位置。"
  (let* ((inhibit-read-only t)
         (rows (traceforge-git-page-rows page))
         (old (and (not more) (overlay-start traceforge-git-log--selection)
                   (get-text-property (overlay-start traceforge-git-log--selection) 'traceforge-git-log-row)))
         (wanted (and old (traceforge-git-revision-oid old)))
         selected)
    (unless more (traceforge-git-log--clear))
    (save-excursion
      (delete-region traceforge-git-log--footer (point-max))
      (goto-char traceforge-git-log--footer)
      (dolist (row rows)
        (when (equal wanted (traceforge-git-revision-oid row)) (setq selected (point)))
        (traceforge-git-log--insert row))
      (setq traceforge-git-log--footer (point) traceforge-git-log--start (traceforge-git-page-start page)
            traceforge-git-log--next (traceforge-git-page-next page))
      (cl-incf traceforge-git-log--count (length rows)))
    (unless more
      (traceforge-git-log--select (or selected (point-min)))
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (set-window-point window (point))))))

(defun traceforge-git-log--stop ()
  "清除排程，只取消清單自己的查詢。"
  (let ((job traceforge-git-log--job))
    (setq traceforge-git-log--request nil traceforge-git-log--job nil traceforge-git-log--paused nil)
    (when traceforge-git-log--timer (cancel-timer traceforge-git-log--timer) (setq traceforge-git-log--timer nil))
    (when traceforge-git-log--scroll-timer (cancel-timer traceforge-git-log--scroll-timer) (setq traceforge-git-log--scroll-timer nil))
    (when (and job (traceforge-git-query-active-p job)) (traceforge-git-query-cancel job))))

(defun traceforge-git-log--authorized ()
  "核對開窗時的授權。失效時保留窗格並清空資料。"
  (when (buffer-live-p traceforge-git-log--buffer)
    (condition-case err
        (progn (traceforge-git-query-authorize traceforge-git-log--root traceforge-git-log--token) t)
      (error
       (traceforge-git-log--stop)
       (let ((selected (traceforge-git-log-selected-oid)))
         (with-current-buffer traceforge-git-log--buffer
           (traceforge-git-log--clear)
           (setq traceforge-git-log--token nil traceforge-git-log--branch nil traceforge-git-log--file nil
                 traceforge-git-log--notice (error-message-string err))
           (traceforge-git-log--status)
           (traceforge-git-log--title))
         (when selected (traceforge-git-log--notify)))
       nil))))

(defun traceforge-git-log--pause (request)
  "隱藏時暫停 REQUEST，分支首頁恢復時須重新取得版本。"
  (traceforge-git-log--stop)
  (setq traceforge-git-log--paused (if (eq (car request) 'more) 'more 'first)))

(defun traceforge-git-log--resolved (request refs)
  "在 REQUEST 的下一階段以 REFS 中同名分支的版本查詢首頁。"
  (let ((row (seq-find (lambda (ref)
                         (and (not (traceforge-git-ref-reason ref))
                              (equal traceforge-git-log--branch (traceforge-git-ref-name ref))))
                       (traceforge-git-refs-rows refs))))
    (if (and row (traceforge-git-ref-oid row))
        (progn
          (setcar request 'first)
          (setcdr request (copy-sequence (traceforge-git-ref-oid row)))
          (setq traceforge-git-log--timer (run-at-time 0 0.1 #'traceforge-git-log--poll request)))
      (traceforge-git-log--stop)
      (setq traceforge-git-log--retry 'first traceforge-git-log--notice "找不到分支，請重新整理")
      (traceforge-git-log--status))))

(defun traceforge-git-log--deliver (request result reason)
  "核對 REQUEST 後處理分支或歷史 RESULT，失敗顯示 REASON。"
  (when (and (eq request traceforge-git-log--request) (traceforge-git-log--authorized))
    (with-current-buffer traceforge-git-log--buffer
      (cond
       ((and (or traceforge-git-log--branch traceforge-git-log--file) (not (get-buffer-window (current-buffer) t)))
        (traceforge-git-log--pause request))
       ((and (eq (car request) 'resolve) (not reason))
        (traceforge-git-log--resolved request result))
       (t (traceforge-git-log--page request result reason))))))

(defun traceforge-git-log--page (request page reason)
  "交付 REQUEST 的 PAGE 或 REASON，接續頁須符合固定起點。"
  (let* ((more (eq (car request) 'more))
         (selected (traceforge-git-log-selected-oid))
         (rows (and (not reason) page (traceforge-git-page-rows page))))
    (traceforge-git-log--stop)
    (cond
     (reason (setq traceforge-git-log--retry (if more 'more 'first) traceforge-git-log--notice reason))
     ((and traceforge-git-log--file (not more) page (not rows))
      (traceforge-git-log--clear)
      (setq traceforge-git-log--start (traceforge-git-page-start page)
            traceforge-git-log--notice "此檔案沒有提交歷史"))
     ((or (not rows)
          (and more (not (and (equal traceforge-git-log--start (traceforge-git-page-start page))
                              (equal traceforge-git-log--next (traceforge-git-revision-oid (car rows)))))))
      (setq traceforge-git-log--retry 'first traceforge-git-log--notice "歷史無法接續，請重新整理"))
     (t
      (setq traceforge-git-log--notice (when (traceforge-git-page-truncated page) "只列最近 1,000 筆")
            traceforge-git-log--retry nil)
      (traceforge-git-log--render page more)))
    (traceforge-git-log--status)
    (when (and (not more) (or rows (and selected (zerop traceforge-git-log--count))))
      (traceforge-git-log--notify))))

(defun traceforge-git-log--receive (request page reason)
  "保留 REQUEST 的 PAGE 和 REASON，另行排程更新畫面。"
  (when (eq request traceforge-git-log--request)
    (cancel-timer traceforge-git-log--timer)
    (setq traceforge-git-log--job nil traceforge-git-log--timer (run-at-time 0 nil #'traceforge-git-log--deliver request page reason))))

(defun traceforge-git-log--launch (request)
  "從第一頁或已讀取的位置啟動 REQUEST。"
  (let ((more (eq (car request) 'more)) delivered)
    (setq traceforge-git-log--notice "正在載入歷史…")
    (traceforge-git-log--status)
    (condition-case err
        (let* ((callback (lambda (result reason)
                           (unless delivered
                             (setq delivered t)
                             (traceforge-git-log--receive request result reason))))
               (job (if (eq (car request) 'resolve)
                        (traceforge-git-query-branches traceforge-git-log--source callback)
                      (apply #'traceforge-git-query-log traceforge-git-log--source callback
                             (if more traceforge-git-log--start (cdr request))
                             (and more traceforge-git-log--count)
                             (when traceforge-git-log--file (list traceforge-git-log--file))))))
          (unless delivered
            (if (eq request traceforge-git-log--request) (setq traceforge-git-log--job job)
              (when (traceforge-git-query-active-p job) (traceforge-git-query-cancel job)))))
      (error
       (when (and (eq request traceforge-git-log--request) (not delivered))
         (if (traceforge-git-query-busy-p)
             (progn (setq traceforge-git-log--notice "等候 Git 空閒…") (traceforge-git-log--status))
           (traceforge-git-log--receive request nil (error-message-string err))))))))

(defun traceforge-git-log--poll (request)
  "等候可啟動的位置，或偵測 REQUEST 已被取代。"
  (when (and (eq request traceforge-git-log--request) (traceforge-git-log--authorized))
    (with-current-buffer traceforge-git-log--buffer
      (cond
       ((and (or traceforge-git-log--branch traceforge-git-log--file) (not (get-buffer-window traceforge-git-log--buffer t)))
        (traceforge-git-log--pause request))
       (traceforge-git-log--job
        (unless (traceforge-git-query-active-p traceforge-git-log--job)
          (traceforge-git-log--receive request nil "歷史查詢已中止")))
       ((not (get-buffer-window traceforge-git-log--buffer t))
        (traceforge-git-log--pause request))
       ((not (traceforge-git-query-busy-p)) (traceforge-git-log--launch request))
       ((not (equal traceforge-git-log--notice "等候 Git 空閒…"))
        (setq traceforge-git-log--notice "等候 Git 空閒…")
        (traceforge-git-log--status))))))

(defun traceforge-git-log--begin (kind &optional oid)
  "建立 KIND 要求。分支首頁未指定 OID 時先核對分支目前的版本。"
  (traceforge-git-log--stop)
  (let ((resolve (and (eq kind 'first) traceforge-git-log--branch (not oid))))
    (setq traceforge-git-log--request (cons (if resolve 'resolve kind) oid)
          traceforge-git-log--notice "正在載入歷史…"))
  (traceforge-git-log--status)
  (setq traceforge-git-log--timer (run-at-time 0 0.1 #'traceforge-git-log--poll traceforge-git-log--request)))

(defun traceforge-git-log--refresh ()
  "保留目前清單直到新首頁備妥。"
  (interactive)
  (when (traceforge-git-log--authorized) (traceforge-git-log--begin 'first)))

(defun traceforge-git-log--more ()
  "接續歷史，一次只載入一頁。"
  (interactive)
  (when (and traceforge-git-log--next (not traceforge-git-log--request) (not (eq traceforge-git-log--retry 'first)) (traceforge-git-log--authorized))
    (traceforge-git-log--begin 'more)))

(defun traceforge-git-log--tail (buffer window)
  "確認 WINDOW 仍顯示 BUFFER 尾端後才讀取下一頁。"
  (setq traceforge-git-log--scroll-timer nil)
  (when (and (eq buffer traceforge-git-log--buffer) (window-live-p window) (eq buffer (window-buffer window))
             traceforge-git-log--next (not traceforge-git-log--retry) (not traceforge-git-log--request)
             (pos-visible-in-window-p (1- traceforge-git-log--footer) window t))
    (with-current-buffer buffer (traceforge-git-log--more))))

(defun traceforge-git-log--scroll (window &optional _start)
  "在 WINDOW 捲動後安排一次尾端檢查。"
  (when (and traceforge-git-log--next (not traceforge-git-log--request) (not traceforge-git-log--retry) (not traceforge-git-log--scroll-timer))
    (setq traceforge-git-log--scroll-timer (run-at-time 0 nil #'traceforge-git-log--tail traceforge-git-log--buffer window))))

(defun traceforge-git-log--choose (pos &optional scroll)
  "選取 POS 並在版本改變時通知。SCROLL 非空時檢查是否翻頁。"
  (let ((old (traceforge-git-log-selected-oid)))
    (traceforge-git-log--select pos)
    (when (and scroll (= (1+ (line-end-position)) traceforge-git-log--footer))
      (traceforge-git-log--scroll (selected-window)))
    (unless (equal old (traceforge-git-log-selected-oid)) (traceforge-git-log--notify))))

(defun traceforge-git-log--move (where)
  "移至 WHERE 指定的相對位置或清單首尾。"
  (when (> traceforge-git-log--count 0)
    (goto-char (overlay-start traceforge-git-log--selection))
    (let ((height (max 1 (1- (window-body-height)))))
      (pcase where
        ('first (goto-char (point-min)))
        ('last (goto-char (1- traceforge-git-log--footer)))
        (_ (forward-line (pcase where ('prior (- height)) ('next height) (_ where)))))
      (traceforge-git-log--choose (point) t))))

(defun traceforge-git-log--click (event)
  "選取 EVENT 指向的提交或執行操作列按鈕。"
  (interactive "e")
  (let* ((at (event-end event)) (window (posn-window at)) (pos (posn-point at)))
    (when (and (window-live-p window) (eq traceforge-git-log--buffer (window-buffer window)) (integerp pos))
      (select-window window)
      (if-let* ((action (get-text-property pos 'traceforge-git-log-action)))
          (funcall action)
        (when (< pos traceforge-git-log--footer) (traceforge-git-log--choose pos))))))

(defvar traceforge-git-log--peers nil "共用重新整理的附屬緩衝區。")

(defun traceforge-git-log--refresh-from-peer ()
  "從附屬窗格重新整理歷史，保留目前焦點。"
  (interactive)
  (traceforge-git-log-refresh-current))

(defun traceforge-git-log--refresh-map (keys command)
  "以 KEYS 建立 COMMAND 的優先鍵位表。"
  (when keys
    (let ((map (make-sparse-keymap)))
      (dolist (key keys) (define-key map (kbd key) command))
      (list (cons t map)))))

(defun traceforge-git-log--forget-peer ()
  "目前緩衝區不再共用重新整理。"
  (setq traceforge-git-log--peers (delq (current-buffer) traceforge-git-log--peers))
  (kill-local-variable 'traceforge-git-log--maps)
  (remove-hook 'kill-buffer-hook #'traceforge-git-log--forget-peer t)
  (remove-hook 'change-major-mode-hook #'traceforge-git-log--forget-peer t)
  (remove-hook 'after-set-visited-file-name-hook #'traceforge-git-log--forget-peer t))

(defun traceforge-git-log-set-refresh-buffers (buffers)
  "開啟清單後以 BUFFERS 取代共用歷史重新整理鍵位的緩衝區。"
  (unless (or (null buffers)
              (and (buffer-live-p traceforge-git-log--buffer) (proper-list-p buffers)
                   (cl-every (lambda (buf)
                               (and (buffer-live-p buf) (not (eq buf traceforge-git-log--buffer))
                                    (not (buffer-file-name buf))))
                             buffers)))
    (user-error "共用重新整理需要已開啟的歷史清單和專用的非檔案緩衝區"))
  (dolist (buf traceforge-git-log--peers)
    (when (and (buffer-live-p buf) (not (memq buf buffers)))
      (with-current-buffer buf (traceforge-git-log--forget-peer))))
  (setq traceforge-git-log--peers (delete-dups (copy-sequence buffers)))
  (dolist (buf traceforge-git-log--peers)
    (with-current-buffer buf
      (add-hook 'kill-buffer-hook #'traceforge-git-log--forget-peer nil t)
      (add-hook 'change-major-mode-hook #'traceforge-git-log--forget-peer nil t)
      (add-hook 'after-set-visited-file-name-hook #'traceforge-git-log--forget-peer nil t)))
  (when buffers (traceforge-git-log--keys)))

(defun traceforge-git-log--keys ()
  "依目前方案重建清單鍵位，不啟用 Commit 動作。"
  (when (buffer-live-p traceforge-git-log--buffer)
    (with-current-buffer traceforge-git-log--buffer
      (let ((map (make-sparse-keymap))
            (keys (and (assoc "Refresh" (traceforge-actions-catalog)) (traceforge-actions-keys "Refresh"))))
        (pcase-dolist (`(,event . ,target) '(([up] . -1) ([down] . 1) ([prior] . prior)
                                             ([next] . next) ([home] . first) ([end] . last)))
          (define-key map event (lambda () (interactive) (traceforge-git-log--move target))))
        (define-key map [down-mouse-1] #'ignore)
        (define-key map [drag-mouse-1] #'ignore)
        (dolist (key '([mouse-1] [double-mouse-1] [triple-mouse-1]))
          (define-key map key #'traceforge-git-log--click))
        (define-key map [escape] #'traceforge-workbench-focus)
        (setq traceforge-git-log--maps (traceforge-git-log--refresh-map keys #'traceforge-git-log--refresh))
        (let ((peer-map (traceforge-git-log--refresh-map keys #'traceforge-git-log--refresh-from-peer)))
          (dolist (buf traceforge-git-log--peers)
            (with-current-buffer buf (setq traceforge-git-log--maps peer-map))))
        (setq traceforge-git-log--hint (concat "重新整理" (and keys (concat "  " (mapconcat #'traceforge-actions-key-name keys " / ")))))
        (use-local-map map)
        (traceforge-git-log--status)))))

(defun traceforge-git-log--detach ()
  "解除清單監聽和狀態，不遞迴關閉緩衝區。"
  (when (eq (current-buffer) traceforge-git-log--buffer)
    (let ((selected (traceforge-git-log-selected-oid)))
      (setq traceforge-git-log--buffer nil)
      (traceforge-git-log-set-refresh-buffers nil)
      (kill-local-variable 'traceforge-git-log--maps)
      (setq-default emulation-mode-map-alists
                    (remq 'traceforge-git-log--maps (default-value 'emulation-mode-map-alists)))
      (traceforge-git-log--stop)
      (remove-hook 'traceforge-actions-mode-hook #'traceforge-git-log--prioritize)
      (remove-hook 'traceforge-actions-keymap-hook #'traceforge-git-log--keys)
      (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-log--authorized)
      (remove-hook 'traceforge-trust-changed-hook #'traceforge-git-log--authorized)
      (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git-log-reset)
      (remove-hook 'window-configuration-change-hook #'traceforge-git-log--columns t)
      ;; 主模式切換後預設會隱藏所有帶 invisible 的字元，先還原專屬清單的文字。
      (with-silent-modifications
        (save-restriction
          (widen)
          (remove-list-of-text-properties (point-min) (point-max) '(invisible))))
      (kill-local-variable 'buffer-invisibility-spec)
      (remove-hook 'window-scroll-functions #'traceforge-git-log--scroll t)
      (remove-hook 'kill-buffer-hook #'traceforge-git-log--detach t)
      (remove-hook 'change-major-mode-hook #'traceforge-git-log--detach t)
      (remove-hook 'after-set-visited-file-name-hook #'traceforge-git-log--detach t)
      (delete-overlay traceforge-git-log--selection)
      (setq traceforge-git-log--root nil traceforge-git-log--token nil traceforge-git-log--source nil
            traceforge-git-log--branch nil traceforge-git-log--file nil traceforge-git-log--header nil
            traceforge-git-log--selection nil traceforge-git-log--next nil traceforge-git-log--start nil traceforge-git-log--count 0 traceforge-git-log--footer 1
            traceforge-git-log--notice nil traceforge-git-log--retry nil traceforge-git-log--hint nil)
      (when selected (traceforge-git-log--notify)))))

(defun traceforge-git-log-reset ()
  "停止歷史查詢並清除緩衝區。"
  (let ((buffer traceforge-git-log--buffer))
    (when (buffer-live-p buffer)
      (with-current-buffer buffer (traceforge-git-log--detach))
      (when (and (buffer-live-p buffer) (not (buffer-file-name buffer)))
        (kill-buffer buffer)))))

(defun traceforge-git-log--prioritize (&optional opening)
  "初次開啟 OPENING 或重新啟用鍵位層時，讓歷史清單優先處理重新整理。"
  (when (or opening traceforge-actions-mode)
    (setq-default emulation-mode-map-alists
                  (cons 'traceforge-git-log--maps
                        (remq 'traceforge-git-log--maps (default-value 'emulation-mode-map-alists))))))

(defun traceforge-git-log--create ()
  "建立唯讀清單並監聽授權及鍵位更新。"
  (setq traceforge-git-log--buffer (generate-new-buffer "*TraceForge Git Log*"))
  (with-current-buffer traceforge-git-log--buffer
    (special-mode)
    (buffer-disable-undo)
    (setq-local truncate-lines t cursor-type nil bidi-paragraph-direction 'left-to-right)
    (setq traceforge-git-log--selection (make-overlay (point-min) (point-min)))
    (overlay-put traceforge-git-log--selection 'face '(:inherit highlight :extend t))
    (setq-local buffer-display-table (make-display-table))
    (set-display-table-slot buffer-display-table 'truncation ?\s)
    (add-hook 'kill-buffer-hook #'traceforge-git-log--detach nil t)
    (add-hook 'change-major-mode-hook #'traceforge-git-log--detach nil t)
    (add-hook 'after-set-visited-file-name-hook #'traceforge-git-log--detach nil t)
    (setq-local buffer-invisibility-spec nil)
    (add-hook 'window-configuration-change-hook #'traceforge-git-log--columns nil t)
    (add-hook 'window-scroll-functions #'traceforge-git-log--scroll nil t)
    ;; 全域動作也使用優先鍵位表。只在清單給這個符號局部值，其他緩衝區維持原鍵位。
    (traceforge-git-log--prioritize t)
    (add-hook 'traceforge-actions-mode-hook #'traceforge-git-log--prioritize)
    (add-hook 'traceforge-actions-keymap-hook #'traceforge-git-log--keys)
    (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-log--authorized)
    (add-hook 'traceforge-trust-changed-hook #'traceforge-git-log--authorized)
    (add-hook 'traceforge-workbench-stop-hook #'traceforge-git-log-reset)
    (traceforge-git-log--keys)))

(defun traceforge-git-log-refresh-current ()
  "更新已開啟的歷史，收合時延至再次顯示才查詢。"
  (when (traceforge-git-log--authorized)
    (with-current-buffer traceforge-git-log--buffer
      (if (get-buffer-window traceforge-git-log--buffer t)
          (traceforge-git-log--begin 'first)
        (traceforge-git-log--stop)
        (setq traceforge-git-log--paused 'first)))))

(defun traceforge-git-log--head ()
  "移除分支與檔案篩選，從目前的 HEAD 重新載入。"
  (interactive)
  (when (and (or traceforge-git-log--branch traceforge-git-log--file) (traceforge-git-log--authorized))
    (traceforge-git-log-open traceforge-git-log--source 'head traceforge-git-log--header)))

(defun traceforge-git-log--label ()
  "以字面值顯示目標，提示保留完整名稱。"
  (let* ((file (and traceforge-git-log--file (traceforge-git-query-display-path traceforge-git-log--file)))
         (name (or file traceforge-git-log--branch))
         (text (cond (file (concat "檔案  " file))
                     (name (substring name (length (if (string-prefix-p "refs/heads/" name)
                                                       "refs/heads/" "refs/remotes/")))))))
    (if (not name) "HEAD"
      (propertize (string-replace "%" "%%" text)
                  'help-echo (propertize name 'help-echo-inhibit-substitution t)))))

(defun traceforge-git-log--title ()
  "在分頁標頭後顯示目前的查詢目標。"
  (setq-local header-line-format
              (list (or traceforge-git-log--header "  Log    ")
                    (when (or traceforge-git-log--branch traceforge-git-log--file)
                      (propertize "顯示 HEAD    " 'pointer 'hand 'mouse-face 'highlight 'face 'link
                                  'keymap (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                                         "<header-line> <mouse-1>" #'traceforge-git-log--head)))
                    (traceforge-git-log--label)))
  (force-mode-line-update))

(defun traceforge-git-log--validate (ref)
  "只接受有完整名稱與版本的分支 REF。"
  (let ((case-fold-search nil)
        (name (and (traceforge-git-ref-p ref) (traceforge-git-ref-name ref)))
        (oid (and (traceforge-git-ref-p ref) (traceforge-git-ref-oid ref))))
    (unless (and (stringp name) (not (traceforge-git-ref-reason ref))
                 (string-match-p (rx bos "refs/" (or "heads/" "remotes/") (+ (not (in cntrl " "))) eos) name)
                 (stringp oid) (string-match-p (rx bos (or (= 40 (in "0-9a-f")) (= 64 (in "0-9a-f"))) eos) oid)
                 (not (string-match-p (rx bos (+ "0") eos) oid)))
      (user-error "歷史目標必須是可辨識的分支與完整版本號"))))

(defun traceforge-git-log-open (source &optional target header)
  "回傳從 SOURCE 查詢的歷史清單，HEADER 是分頁標頭。
TARGET 可為 head、分支物件、(file . 相對檔名) 或 nil。省略時沿用目前的目標。"
  (cond
   ((eq (car-safe target) 'file)
    (unless (traceforge-git-query-valid-path-p (cdr target)) (user-error "Git 歷史路徑無效")))
   ((and target (not (eq target 'head))) (traceforge-git-log--validate target)))
  (let* ((root (traceforge-workbench-root)) (token (traceforge-trust-ui-session))
         (same (and (equal root traceforge-git-log--root) (eq token traceforge-git-log--token)
                    (equal source traceforge-git-log--source)))
         (ref (and (traceforge-git-ref-p target) target))
         (file (cond ((eq (car-safe target) 'file) (substring-no-properties (cdr target)))
                     ((and same (not target)) traceforge-git-log--file)))
         (branch (cond (ref (substring-no-properties (traceforge-git-ref-name ref)))
                       ((and same (not target)) traceforge-git-log--branch)))
         (oid (and ref (substring-no-properties (traceforge-git-ref-oid ref))))
         cleared)
    (unless (buffer-live-p traceforge-git-log--buffer) (traceforge-git-log--create))
    (with-current-buffer traceforge-git-log--buffer
      (unless (and same (equal branch traceforge-git-log--branch) (equal file traceforge-git-log--file))
        (setq cleared (traceforge-git-log-selected-oid))
        (traceforge-git-log--stop)
        (traceforge-git-log--clear)
        (setq traceforge-git-log--root root traceforge-git-log--token token
              traceforge-git-log--source source traceforge-git-log--branch branch traceforge-git-log--file file))
      (setq traceforge-git-log--header header)
      (traceforge-git-log--title)
      (when (traceforge-git-log--authorized)
        (cond
         ((and oid (not (equal oid (or (cdr traceforge-git-log--request) traceforge-git-log--start))))
          (traceforge-git-log--begin 'first oid))
         (traceforge-git-log--request nil)
         (traceforge-git-log--paused (traceforge-git-log--begin traceforge-git-log--paused))
         ((or (not traceforge-git-log--start) (and oid (eq traceforge-git-log--retry 'first)))
          (traceforge-git-log--begin 'first oid)))))
    (when cleared (traceforge-git-log--notify))
    traceforge-git-log--buffer))

(provide 'traceforge-git-log)
;;; traceforge-git-log.el ends here
