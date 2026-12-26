;;; traceforge-git.el --- Commit 工具視窗 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-git-query)

(defvar traceforge-git-directory nil "工作台的 Lisp 來源目錄。")
(defvar traceforge-git--buffer nil "本次工作台的變更清單。")
(defvar traceforge-git--watch nil "等待查詢交付時核對是否已中止的計時器。")
(defvar traceforge-git--timer nil "下一批待繪製的變更。")
(defvar traceforge-git--budget 0.012 "每批清單的目標處理秒數。")

(defconst traceforge-git--id "ActivateCommitToolWindow")
(defconst traceforge-git--refresh "Refresh")
(defconst traceforge-git--trust "專案未受信任或含安全預覽目錄，無法顯示變更。")
(defvar traceforge-git--installed nil "本次模式已登記的動作。")
(defvar traceforge-git--root nil "啟用時的工作台根目錄。")
(defvar traceforge-git--token nil "目前清單使用的信任識別子。")
(defvar traceforge-git--pending nil "唯一可替換清單的更新。")
(defvar-local traceforge-git--selection nil "目前選取列的底色。")
(defvar-local traceforge-git--sections nil "各組標題與所屬檔案列的範圍。")
(defvar-local traceforge-git--folded nil "收合的分組。")

(cl-defstruct traceforge-git-update
  "一次更新的查詢和繪製進度。"
  query rows changes untracked)

(defun traceforge-git--trusted-p ()
  "確認專案、識別子和目錄範圍仍允許查詢。"
  (and traceforge-git--token
       (eq traceforge-git--token (traceforge-trust-ui-session))
       (equal traceforge-git--root (traceforge-workbench-root))
       (condition-case nil
           (let ((locations (traceforge-trust-locations)))
             (and (eq 'trusted (car (traceforge-trust-match traceforge-git--root locations)))
                  (not (seq-some (lambda (item)
                                   (and (eq 'preview (cdr item))
                                        (string-prefix-p traceforge-git--root (car item) t)))
                                 locations))))
         (error nil))))

(defun traceforge-git--unwatch ()
  "停止等候查詢的中止訊號。"
  (when traceforge-git--watch
    (cancel-timer traceforge-git--watch)
    (setq traceforge-git--watch nil)))

(defun traceforge-git--cancel ()
  "先撤回交付資格，再取消查詢及繪製。"
  (let ((update traceforge-git--pending))
    (setq traceforge-git--pending nil)
    (traceforge-git--unwatch)
    (when traceforge-git--timer
      (cancel-timer traceforge-git--timer)
      (setq traceforge-git--timer nil))
    (when-let* ((update) (query (traceforge-git-update-query update)))
      (traceforge-git-query-cancel query))))

(defun traceforge-git--item ()
  "取得目前列的分組代號或變更。"
  (get-text-property (line-beginning-position) 'traceforge-git-item))

(defun traceforge-git--group (row)
  "依 ROW 的追蹤狀態選取分組。"
  (if (equal (traceforge-git-entry-xy row) "??") 'untracked 'changes))

(defun traceforge-git--section ()
  "取得目前列所屬分組的檔案範圍。"
  (let ((row (traceforge-git--item)))
    (alist-get (if (traceforge-git-entry-p row) (traceforge-git--group row) row)
               traceforge-git--sections)))

(defun traceforge-git--select (pos)
  "選取 POS 所在列。"
  (goto-char (min pos (max (point-min) (1- (point-max)))))
  (beginning-of-line)
  (when (traceforge-git--item)
    (move-overlay traceforge-git--selection (point) (line-beginning-position 2))))

(defun traceforge-git--step (direction)
  "依 DIRECTION 移動一列，跳過整組收合的檔案。"
  (let ((origin (point)))
    (forward-line direction)
    (when (and (not (eobp)) (invisible-p (point)))
      (let ((range (traceforge-git--section)))
        (if (> direction 0) (goto-char (overlay-end range))
          (goto-char (overlay-start range))
          (forward-line -1))))
    (traceforge-git--select (if (eobp) origin (point)))))

(defun traceforge-git--end ()
  "移到最後一個可見項目。"
  (interactive)
  (goto-char (point-max))
  (traceforge-git--step -1))

(defun traceforge-git--sync ()
  "捲動或原生移動命令結束後讓反白與目前可見列一致。"
  (when traceforge-git--sections
    (cond
     ((eobp) (traceforge-git--end))
     ((invisible-p (point))
      (traceforge-git--select (1- (overlay-start (traceforge-git--section)))))
     ((not (eq (overlay-start traceforge-git--selection) (line-beginning-position)))
      (traceforge-git--select (point))))))

(defun traceforge-git--fold (group)
  "依 GROUP 的收合狀態更新範圍與箭頭。"
  (let* ((range (alist-get group traceforge-git--sections))
         (hidden (memq group traceforge-git--folded))
         (inhibit-read-only t))
    (overlay-put range 'invisible (and hidden t))
    (save-excursion
      (goto-char (overlay-start range))
      (forward-line -1)
      (put-text-property (point) (1+ (point)) 'display (if hidden "▸" "▾")))))

(defun traceforge-git--toggle-group ()
  "只在分組標題切換顯示。"
  (interactive)
  (when-let* ((row (traceforge-git--item)) ((symbolp row)))
    (if (memq row traceforge-git--folded)
        (setq traceforge-git--folded (delq row traceforge-git--folded))
      (push row traceforge-git--folded))
    (traceforge-git--fold row)))

(defun traceforge-git--horizontal (right)
  "RIGHT 非空時展開或進入群組，否則收合或回到群組。"
  (when-let* ((range (traceforge-git--section)))
    (cond
     ((traceforge-git-entry-p (traceforge-git--item))
      (unless right (traceforge-git--select (1- (overlay-start range)))))
     ((eq right (overlay-get range 'invisible)) (traceforge-git--toggle-group))
     (right (traceforge-git--step 1)))))

(defun traceforge-git--click (event)
  "在 EVENT 的檔案列選取，或切換分組。"
  (interactive "e")
  (let* ((start (event-start event)) (pos (posn-point start)))
    (when (integerp pos)
      (select-window (posn-window start))
      (traceforge-git--select pos)
      (when (or (= pos (point)) (memq 'double (event-modifiers (car event))))
        (traceforge-git--toggle-group)))))

(defun traceforge-git--open ()
  "開啟目前清單選取的來源，不寫入磁碟。"
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (when-let* (((eq (current-buffer) traceforge-git--buffer))
              (row (traceforge-git--item))
              ((traceforge-git-entry-p row)))
    (when-let* ((reason (traceforge-git-entry-limited row))) (user-error "%s" reason))
    (unless (traceforge-git--trusted-p) (user-error "%s" traceforge-git--trust))
    (let ((file (concat traceforge-git--root (traceforge-git-entry-path row))))
      (when (file-symlink-p file) (user-error "不能開啟符號連結"))
      (unless (file-regular-p file) (user-error "檔案已刪除或移動"))
      (unless (file-in-directory-p file traceforge-git--root)
        (user-error "檔案不在專案內"))
      (traceforge-workbench-open file)
      t)))

(defconst traceforge-git--states
  '((?. . "無變更") (?A . "新增") (?D . "刪除") (?M . "修改") (?T . "類型變更")
    (?R . "更名") (?C . "複製") (?U . "未合併")))

(defun traceforge-git--style (xy)
  "提供 XY 的狀態色及滑鼠提示。"
  (cond
   ((equal xy "??") '(warning . "未追蹤"))
   ((member xy '("DD" "AU" "UD" "UA" "DU" "AA" "UU")) '(error . "合併衝突"))
   (t (cons (cond ((string-search "D" xy) 'shadow)
                  ((string-search "A" xy) 'success)
                  (t 'traceforge-appearance-ansi-4))
            (format "暫存區：%s　工作樹：%s"
                    (alist-get (aref xy 0) traceforge-git--states)
                    (alist-get (aref xy 1) traceforge-git--states))))))

(defun traceforge-git--line (entry)
  "將 ENTRY 轉成單列，避免把未驗證路徑交給檔名處理器。"
  (let* ((path (replace-regexp-in-string "[[:cntrl:]]" "�" (traceforge-git-entry-path entry) t t))
         (slash (string-match "/[^/]+/?\\'" path))
         (xy (traceforge-git-entry-xy entry))
         (style (traceforge-git--style xy))
         (reason (traceforge-git-entry-limited entry)))
    (propertize
     (concat "      " (if slash (substring path (1+ slash)) path)
             (when slash (concat "   " (substring path 0 slash))) "\n")
     'face (car style) 'traceforge-git-item entry 'mouse-face 'highlight
     'help-echo (concat xy "　" (cdr style) "　" path (and reason (concat "　" reason))))))

(defun traceforge-git--clear ()
  "清除列與範圍，保留收合偏好。"
  (mapc (lambda (pair) (delete-overlay (cdr pair))) traceforge-git--sections)
  (setq traceforge-git--sections nil)
  (delete-overlay traceforge-git--selection)
  (erase-buffer))

(defun traceforge-git--insert (group lines)
  "加入非空的 GROUP 和反向排列的 LINES。"
  (when lines
    (let ((name (if (eq group 'changes) "Changes" "Unversioned Files")))
      (insert (propertize (format "▾  %s (%d)\n" name (length lines))
                          'face 'bold 'mouse-face 'highlight 'traceforge-git-item group)))
    (let ((start (point)))
      (insert (apply #'concat (nreverse lines)))
      (push (cons group (make-overlay start (point))) traceforge-git--sections)
      (traceforge-git--fold group))))

(defun traceforge-git--restore (item)
  "找回 ITEM 所屬的可見列，否則選第一個可見檔案或標題。"
  (let* ((file (traceforge-git-entry-p item))
         (group (if file (traceforge-git--group item) item))
         (range (alist-get group traceforge-git--sections))
         (first (seq-find (lambda (pair) (not (overlay-get (cdr pair) 'invisible)))
                          traceforge-git--sections))
         target)
    (when range
      (goto-char (overlay-start range))
      (cond
       ((not file) (setq target (1- (point))))
       ((not (overlay-get range 'invisible))
        (while (and (not target) (< (point) (overlay-end range)))
          (when (equal (traceforge-git-entry-path (traceforge-git--item))
                       (traceforge-git-entry-path item))
            (setq target (point)))
          (forward-line 1)))))
    (traceforge-git--select (or target (and first (overlay-start (cdr first))) (point-min)))))

(defun traceforge-git--publish (update)
  "一次換上 UPDATE 的兩組資料。"
  (with-current-buffer traceforge-git--buffer
    (let ((inhibit-read-only t) (item (traceforge-git--item)))
      (traceforge-git--clear)
      (setq-local truncate-lines t)
      (traceforge-git--insert 'changes (traceforge-git-update-changes update))
      (traceforge-git--insert 'untracked (traceforge-git-update-untracked update))
      (setq traceforge-git--sections (nreverse traceforge-git--sections))
      (traceforge-git--restore item)
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (set-window-point window (point)))
      (setq traceforge-git--pending nil)
      (force-mode-line-update))))

(defun traceforge-git--notice (text)
  "清空過期資料並顯示 TEXT。"
  (traceforge-git--cancel)
  (when (buffer-live-p traceforge-git--buffer)
    (with-current-buffer traceforge-git--buffer
      (let ((inhibit-read-only t))
        (traceforge-git--clear)
        (setq-local truncate-lines nil truncate-partial-width-windows nil)
        (insert (propertize text 'face 'shadow))
        (goto-char (point-min))
        (force-mode-line-update)))))

(defun traceforge-git--render (update)
  "為仍待交付的 UPDATE 組合一批文字。"
  (when (eq update traceforge-git--pending)
    (setq traceforge-git--timer nil)
    (save-match-data
      (condition-case err
          (let ((deadline (+ (float-time) traceforge-git--budget)) (more t))
            (while (and more (traceforge-git-update-rows update))
              (let* ((row (pop (traceforge-git-update-rows update)))
                     (line (traceforge-git--line row)))
                (if (eq 'changes (traceforge-git--group row))
                    (push line (traceforge-git-update-changes update))
                  (push line (traceforge-git-update-untracked update))))
              (setq more (< (float-time) deadline)))
            (cond
             ((traceforge-git-update-rows update)
              (setq traceforge-git--timer (run-at-time 0.001 nil #'traceforge-git--render update)))
             ((traceforge-git--trusted-p) (traceforge-git--publish update))
             (t (traceforge-git--notice traceforge-git--trust))))
        ((error quit) (traceforge-git--notice (error-message-string err)))))))

(defun traceforge-git--receive (update rows reason)
  "為 UPDATE 接收完整 ROWS 或失敗 REASON。"
  (when (eq update traceforge-git--pending)
    (traceforge-git--unwatch)
    (setf (traceforge-git-update-query update) nil
          (traceforge-git-update-rows update) rows)
    (cond (reason (traceforge-git--notice reason))
          (rows (traceforge-git--render update))
          (t (traceforge-git--notice "No changes")))))

(defun traceforge-git--check (update)
  "查詢被取代或失去授權時不會發出完成通知，仍須結束 UPDATE。"
  (when (and (eq update traceforge-git--pending)
             (traceforge-git-update-query update)
             (not (traceforge-git-query-active-p (traceforge-git-update-query update))))
    (setf (traceforge-git-update-query update) nil)
    (traceforge-git--notice (if (traceforge-git--trusted-p)
                                "查詢已中止，請重新整理。"
                              traceforge-git--trust))))

(defun traceforge-git-refresh ()
  "重新查詢目前專案，保留畫面直到結果備妥。"
  (interactive)
  (traceforge-git--cancel)
  (setq traceforge-git--token (traceforge-trust-ui-session))
  (if (not (traceforge-git--trusted-p))
      (traceforge-git--notice traceforge-git--trust)
    (let ((update (make-traceforge-git-update)))
      (setq traceforge-git--pending update)
      (force-mode-line-update t)
      (condition-case err
          (let ((job (traceforge-git-query-status
                      traceforge-git-directory
                      (lambda (rows reason) (traceforge-git--receive update rows reason)))))
            (when (and (eq update traceforge-git--pending) (not traceforge-git--timer))
              (setf (traceforge-git-update-query update) job)
              (setq traceforge-git--watch (run-at-time 0.25 0.25 #'traceforge-git--check update))))
        ((error quit) (traceforge-git--notice (error-message-string err)))))))

(defconst traceforge-git--button
  (propertize "  \ue72c  " 'face 'traceforge-workbench-symbol 'mouse-face 'highlight
              'help-echo "Refresh"
              'local-map (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                        "<header-line> <mouse-1>" #'traceforge-git-refresh)))

(defvar traceforge-git-list-mode-map
  (define-keymap
    "<escape>" #'traceforge-workbench-focus
    "q" #'ignore "<down-mouse-1>" #'ignore
    "<mouse-1>" #'traceforge-git--click "<double-mouse-1>" #'traceforge-git--click
    "<up>" (lambda () (interactive) (traceforge-git--step -1))
    "<down>" (lambda () (interactive) (traceforge-git--step 1))
    "<home>" (lambda () (interactive) (traceforge-git--select (point-min)))
    "<end>" #'traceforge-git--end
    "<left>" (lambda () (interactive) (traceforge-git--horizontal nil))
    "<right>" (lambda () (interactive) (traceforge-git--horizontal t))
    "<return>" #'traceforge-git--toggle-group "RET" #'traceforge-git--toggle-group))

(define-derived-mode traceforge-git-list-mode special-mode "Commit"
  "顯示本機 Git 變更。"
  (buffer-disable-undo)
  (setq-local truncate-lines t cursor-type nil mode-line-format nil
              bidi-paragraph-direction 'left-to-right
              default-directory traceforge-git--root
              header-line-format (list traceforge-git--button "Local Changes"
                                       '(:eval (when traceforge-git--pending "    Updating…")))
              traceforge-git--selection (make-overlay (point-min) (point-min))
              traceforge-actions-edit-source-function #'traceforge-git--open)
  (overlay-put traceforge-git--selection 'face 'highlight)
  (add-hook 'post-command-hook #'traceforge-git--sync nil t)
  (add-hook 'kill-buffer-query-functions #'ignore nil t)
  (traceforge-actions-set-tool 'commit))

(defun traceforge-git-toggle ()
  "顯示或收合 Commit，首次顯示才提出查詢。"
  (interactive)
  (let ((first (not (buffer-live-p traceforge-git--buffer))))
    (when first
      (setq traceforge-git--buffer (generate-new-buffer "*TraceForge Commit*"))
      (with-current-buffer traceforge-git--buffer (traceforge-git-list-mode)))
    (traceforge-workbench-toggle-left traceforge-git--id traceforge-git--buffer)
    (when first (traceforge-git-refresh))))

(defun traceforge-git--trust-changed ()
  "只在目前專案的信任範圍失效時清除結果。"
  (when (and traceforge-git--token (not (traceforge-git--trusted-p)))
    (traceforge-git--notice traceforge-git--trust)))

(defun traceforge-git--session ()
  "信任識別子改變即作廢所有舊資料。"
  (unless (eq traceforge-git--token (traceforge-trust-ui-session))
    (setq traceforge-git--token nil)
    (traceforge-git--notice (if (traceforge-trust-ui-session)
                                "請重新整理變更清單。"
                              traceforge-git--trust))))

(defun traceforge-git--stop ()
  "工作台停用時移除模組。"
  (traceforge-git-mode -1))

(defun traceforge-git--disable ()
  "只撤回本次登記和建立的資源。"
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git--stop)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-git--trust-changed)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git--session)
  (traceforge-git--cancel)
  (when (member traceforge-git--id traceforge-git--installed)
    (traceforge-workbench-unregister-left traceforge-git--id))
  (when (buffer-live-p traceforge-git--buffer)
    (with-current-buffer traceforge-git--buffer
      (remove-hook 'kill-buffer-query-functions #'ignore t)
      (kill-buffer)))
  (mapc #'traceforge-actions-unregister traceforge-git--installed)
  (setq traceforge-git--installed nil traceforge-git--root nil
        traceforge-git--buffer nil traceforge-git--token nil))

(defun traceforge-git--enable ()
  "依序登記動作及左側入口。"
  (setq traceforge-git--root (traceforge-workbench-root))
  (unless (and traceforge-git--root (stringp traceforge-git-directory)
               (file-name-absolute-p traceforge-git-directory))
    (user-error "請先啟動工作台並設定 Git 模組來源目錄"))
  (traceforge-actions-register traceforge-git--id #'traceforge-git-toggle '(:keys ("M-0")))
  (push traceforge-git--id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--refresh #'traceforge-git-refresh
                               '(:context commit :keys ("C-<f5>")))
  (push traceforge-git--refresh traceforge-git--installed)
  (traceforge-workbench-register-left traceforge-git--id "Commit" "\ue73e")
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-git--stop)
  (add-hook 'traceforge-trust-changed-hook #'traceforge-git--trust-changed)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git--session))

(define-minor-mode traceforge-git-mode
  "為目前工作台提供 Commit 視窗。"
  :global t :group 'tools
  (if (not traceforge-git-mode)
      (traceforge-git--disable)
    (unless traceforge-git--installed
      (condition-case err (traceforge-git--enable)
        ((error quit)
         (setq traceforge-git-mode nil)
         (traceforge-git--disable)
         (signal (car err) (cdr err)))))))

(provide 'traceforge-git)
;;; traceforge-git.el ends here
