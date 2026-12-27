;;; traceforge-git.el --- Commit 工具視窗 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'jit-lock)
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-popup)
(require 'traceforge-git-query)
(require 'traceforge-editing)

(declare-function traceforge-git-inspector-open "traceforge-git-inspector" (source toggle &optional open))
(declare-function traceforge-git-log-set-refresh-buffers "traceforge-git-log" (buffers))
(declare-function traceforge-git-log-open "traceforge-git-log" (source &optional target header))
(declare-function traceforge-git-branches-open "traceforge-git-branches" (source &optional callback))
(declare-function traceforge-git-message-text "traceforge-git-message" (draft))
(declare-function traceforge-git-message-clear "traceforge-git-message" (draft))
(declare-function traceforge-git-marks-selected "traceforge-git-marks" (marks))
(declare-function traceforge-git-submit-add "traceforge-git-submit" (source head selected callback))
(declare-function traceforge-git-submit-start "traceforge-git-submit" (source head marks message callback))
(declare-function traceforge-git-submit-phase "traceforge-git-submit" (job))
(declare-function traceforge-git-submit-cancel "traceforge-git-submit" (job))
(declare-function traceforge-git-submit-terminate "traceforge-git-submit" (job))
(declare-function traceforge-git-message-create "traceforge-git-message" (&optional root))
(declare-function traceforge-git-message-save "traceforge-git-message" (draft))
(declare-function traceforge-git-message-blank-text-p "traceforge-git-message" (text))

(declare-function traceforge-git-marks-create "traceforge-git-marks" ())
(declare-function traceforge-git-marks-add "traceforge-git-marks" (marks row before))
(declare-function traceforge-git-marks-reason "traceforge-git-marks" (row))
(declare-function traceforge-git-marks-count "traceforge-git-marks" (marks))
(declare-function traceforge-git-marks-state "traceforge-git-marks" (marks item))
(declare-function traceforge-git-marks-toggle "traceforge-git-marks" (marks item))

(declare-function traceforge-git-diff-show "traceforge-git-diff" (entry pair release &optional revisions))
(declare-function traceforge-git-diff-close "traceforge-git-diff" (view))
(declare-function traceforge-git-diff-current-p "traceforge-git-diff" (view))
(declare-function traceforge-git-diff-focus "traceforge-git-diff" ())
(declare-function traceforge-git-diff-move "traceforge-git-diff" (step))
(declare-function traceforge-git-diff-right-line "traceforge-git-diff" ())

(defconst traceforge-git--show "Diff.ShowDiff")
(defconst traceforge-git--commands
  '(("NextDiff" traceforge-git--next-hunk "<f7>")
    ("PreviousDiff" traceforge-git--previous-hunk "S-<f7>")
    ("Diff.NextChange" traceforge-git--next-file "M-S-<right>")
    ("Diff.PrevChange" traceforge-git--previous-file "M-S-<left>")
    ("Diff.FocusOppositePane" traceforge-git--other-side "C-S-<tab>"))
  "差異檢視情境的動作、入口及 Windows 預設鍵。")

(cl-defstruct traceforge-git-comparison
  "單次比較的目標、起點與查詢。提交內比較另記錄父版本及本次版本。"
  entry position origin query view revisions progress)

(defvar traceforge-git--reading nil "尚未交付的檔案比較。")
(defvar traceforge-git--preview nil "目前顯示或暫時隱藏的檔案比較。")
(defvar traceforge-git--hint nil "比較進度或失敗說明。")

(defvar traceforge-git-directory nil "工作台的 Lisp 來源目錄。")
(defvar traceforge-git--close-branches nil "本次開窗時核對過來源的關閉函式。")
(defvar traceforge-git--draft nil "本次工作台的提交訊息草稿。")
(defvar traceforge-git--stopping nil "工作台已同意停用或正在撤回啟動，不再保存。")
(defvar traceforge-git--buffer nil "本次工作台的變更清單。")
(defvar traceforge-git--watch nil "等待查詢交付時核對是否已中止的計時器。")
(defvar traceforge-git--timer nil "下一批待繪製的變更或已交付的檔案比較。")
(defvar traceforge-git--budget 0.012 "每批清單的目標處理秒數。")

(defconst traceforge-git--id "ActivateCommitToolWindow")
(defconst traceforge-git--output-id "ActivateVersionControlToolWindow")
(defconst traceforge-git--log-id "Vcs.Show.Log")
(defconst traceforge-git--history-id "Vcs.ShowTabbedFileHistory")
(defconst traceforge-git--details-id "Vcs.Log.ShowDetailsAction")
(cl-defstruct traceforge-git-inspection
  "附屬窗格與已核對安裝來源的入口。"
  files info selected path select hide reset selection adjacent)
(defvar traceforge-git--inspection nil "最近一次開啟的提交檢視。")
(defvar traceforge-git--details t "本次工作階段是否偏好顯示提交詳情。")
(defvar traceforge-git--pane nil "Git 工具窗最近一次顯示的窗格與緩衝區。")
(defvar traceforge-git--tab 'log "上次手動選擇的分頁。")
(defvar traceforge-git--log-notice nil "無法開啟歷史時的提示。")
(defvar traceforge-git--reset-log nil "核對過來源的清理函式。")
(defvar traceforge-git--refresh-log nil "核對過來源的提交後更新函式。")
(defconst traceforge-git--add-id "ChangesView.AddUnversioned")
(defconst traceforge-git--refresh "Refresh")
(defconst traceforge-git--branches-id "Git.Branches")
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
  query head rows changes untracked marks summary committed follow)

(cl-defstruct traceforge-git-addition
  "反白的未追蹤列、所屬清單和本次加入的檔案。"
  item range rows token head source)

(cl-defstruct traceforge-git-submission
  "識別提交或加入工作，僅提交時保護原草稿。"
  draft text read-only job timer progress addition)

(defvar traceforge-git--sending nil "從儲存開始到收到結果的唯一工作。")
(defvar traceforge-git--dialog nil "仍有效的 Git 確認窗。")
(defvar traceforge-git--unknown nil "上次結果不明的工作，值為 commit、add 或 nil。")
(defvar traceforge-git--output nil "最近一次 Git 工作的唯讀輸出。")

(defconst traceforge-git--busy "Git 工作進行中，請先取消或終止。")

(defun traceforge-git--idle ()
  "拒絕影響進行中 Git 工作的操作。"
  (when traceforge-git--sending (user-error "%s" traceforge-git--busy)))

(defvar traceforge-git--head nil "目前清單可用的版本與分支，更新中或無效時為 nil。")
(defvar traceforge-git--last-head nil "上次成功交付的版本與分支，只供重新整理後比對。")
(defvar traceforge-git--branch nil "標頭顯示的分支與版本提示。")

(defvar traceforge-git--marks nil "目前顯示的清單所屬勾選集合。")
(defvar traceforge-git--retry-marks nil "加入後已核對的勾選，保留到新清單交付。")

(defun traceforge-git--before-count ()
  "取得這次更新用來比對的勾選數。"
  (let ((before (or traceforge-git--retry-marks traceforge-git--marks)))
    (if before (traceforge-git-marks-count before) 0)))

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

(defun traceforge-git--clear-comparing (request)
  "只清除 REQUEST 自己的歷史比較提示。"
  (when-let* ((request) (text (traceforge-git-comparison-progress request)))
    (setf (traceforge-git-comparison-progress request) nil)
    (when (equal text (current-message)) (message nil))))

(defun traceforge-git--cancel (&optional keep-hint)
  "先撤回交付資格，再取消查詢及繪製。KEEP-HINT 保留 Commit 的提示。"
  (let ((update traceforge-git--pending) (reading traceforge-git--reading))
    (setq traceforge-git--pending nil traceforge-git--reading nil)
    (traceforge-git--clear-comparing reading)
    (unless keep-hint (traceforge-git--hint nil))
    (traceforge-git--unwatch)
    (when traceforge-git--timer
      (cancel-timer traceforge-git--timer)
      (setq traceforge-git--timer nil))
    (when-let* ((reading) (job (traceforge-git-comparison-query reading)))
      (traceforge-git-query-cancel job))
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

(defun traceforge-git--marks-load ()
  "首次收到非空清單時，由查詢模組核對並載入勾選功能。"
  (traceforge-git-query-load traceforge-git-directory 'traceforge-git-marks 'traceforge-git-marks-add)
  (traceforge-git-marks-create))

(defconst traceforge-git--boxes
  ;; 三種符號若各自回落到不同字型，部分勾選會撐高整列。
  (cl-loop for (state glyph face) in '((none "☐" default) (disabled "☐" shadow)
                                      (all "☑" traceforge-appearance-ansi-4)
                                      (some "▣" traceforge-appearance-ansi-4))
           collect (cons state (propertize glyph 'face
                                           (list '(:family "Segoe UI Symbol" :height 0.8) face)))))

(defun traceforge-git--paint-boxes (beg end)
  "只繪製 BEG 至 END 需要顯示的核取方塊。"
  (when traceforge-git--marks
    (save-excursion
      (goto-char beg)
      (beginning-of-line)
      (while (< (point) end)
        (when-let* ((item (traceforge-git--item))
                    (state (traceforge-git-marks-state traceforge-git--marks item)))
          (put-text-property (+ (point) 2) (+ (point) 3) 'display
                             (alist-get state traceforge-git--boxes)))
        (forward-line 1)))))

(defun traceforge-git--mark (&optional pos)
  "切換 POS 或目前列的勾選，保留反白與預覽。"
  (interactive)
  (traceforge-git--idle)
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (unless traceforge-git--marks (user-error "沒有可勾選的項目"))
  (unless (traceforge-git--trusted-p) (user-error "%s" traceforge-git--trust))
  (save-excursion
    (when pos (goto-char pos))
    (let ((row (traceforge-git--item)))
      (traceforge-git-marks-toggle traceforge-git--marks row)
      (if (memq row '(changes untracked)) (jit-lock-refontify)
        (jit-lock-refontify (line-beginning-position) (line-beginning-position 2))
        (goto-char (overlay-start (traceforge-git--section)))
        (forward-line -1)
        (jit-lock-refontify (point) (1+ (point)))))))

(defun traceforge-git--click (event)
  "在 EVENT 的檔案列選取，或切換分組。"
  (interactive "e")
  (let* ((start (event-start event)) (pos (posn-point start)))
    (when (integerp pos)
      (select-window (posn-window start))
      (if (save-excursion
            (goto-char pos)
            (and (= pos (+ 2 (line-beginning-position))) (traceforge-git--item)))
          (traceforge-git--mark pos)
        (traceforge-git--select pos)
        (cond
         ((memq 'double (event-modifiers (car event))) (traceforge-git--activate))
         ((= pos (point)) (traceforge-git--toggle-group)))))))

(defun traceforge-git--source (row)
  "依 ROW 開啟已核對的來源，不寫入磁碟。"
  (when-let* ((reason (traceforge-git-entry-limited row))) (user-error "%s" reason))
  (unless (traceforge-git--trusted-p) (user-error "%s" traceforge-git--trust))
  (let ((file (concat traceforge-git--root (traceforge-git-entry-path row))))
    (when (file-symlink-p file) (user-error "不能開啟符號連結"))
    (unless (file-regular-p file) (user-error "檔案已刪除或移動"))
    (unless (file-in-directory-p file traceforge-git--root)
      (user-error "檔案不在專案內"))
    (traceforge-workbench-open file)
    t))

(defun traceforge-git--open ()
  "開啟目前清單選取的來源。"
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (when-let* (((eq (current-buffer) traceforge-git--buffer))
              (row (traceforge-git--item))
              ((traceforge-git-entry-p row)))
    (traceforge-git--source row)))

(defun traceforge-git--open-preview ()
  "依已顯示的預覽開啟來源，不使用尚未交付的比較目標。"
  (when (and traceforge-git--preview (traceforge-git-comparison-revisions traceforge-git--preview))
    (user-error "歷史版本無法定位目前的磁碟檔案"))
  (when-let* ((page traceforge-git--preview)
              (line (traceforge-git-diff-right-line)))
    (traceforge-git--source (traceforge-git-comparison-entry page))
    (goto-char (point-min))
    (forward-line (1- (min line (max 1 (count-lines (point-min) (point-max))))))
    t))

(defun traceforge-git--bind-source ()
  "設定唯讀比較的開啟來源動作。"
  (setq-local traceforge-actions-edit-source-function #'traceforge-git--open-preview))

(defun traceforge-git--next-hunk ()
  "移到下一處差異。"
  (interactive)
  (traceforge-git-diff-move 1))

(defun traceforge-git--previous-hunk ()
  "移到上一處差異。"
  (interactive)
  (traceforge-git-diff-move -1))

(defun traceforge-git--other-side ()
  "切換比較側。"
  (interactive)
  (traceforge-git-diff-focus))

(defun traceforge-git--close ()
  "只關閉本工具擁有的比較。"
  (when-let* ((old traceforge-git--preview))
    (setq traceforge-git--preview nil)
    ;; 工作台撤下預覽時會顯示檔案或歡迎頁，原工具窗還在就保留它的焦點。
    (save-selected-window
      (traceforge-git-diff-close (traceforge-git-comparison-view old)))))

(defun traceforge-git--close-commit ()
  "更新 Commit 時保留仍有權查看的歷史預覽。"
  (unless (and traceforge-git--preview (traceforge-git-comparison-revisions traceforge-git--preview)
               (traceforge-git--trusted-p))
    (traceforge-git--close)))

(defun traceforge-git--hint (text)
  "以單行純文字 TEXT 更新比較提示，nil 清除提示。"
  (setq traceforge-git--hint
        (when text
          (let ((plain (replace-regexp-in-string "[[:cntrl:]]" " " (substring-no-properties text))))
            (propertize (string-replace "%" "%%" (concat "    " plain)) 'help-echo plain))))
  (force-mode-line-update t))

(defun traceforge-git--changes-window ()
  "取得目前受管理的提交變更窗格，隱藏時回傳 nil。"
  (when-let* ((view traceforge-git--inspection) (files (traceforge-git-inspection-files view))
              ((buffer-live-p files)))
    (get-buffer-window files)))

(defun traceforge-git--failure (reason &optional history)
  "清除舊預覽，依 HISTORY 回到歷史或 Commit 清單並顯示 REASON。"
  (traceforge-git--close)
  (if history
      (condition-case nil
          (progn
            (unless (traceforge-git--changes-window) (traceforge-git--display-tab 'log))
            (when-let* ((window (traceforge-git--changes-window))) (select-window window)))
        (traceforge-workbench-space nil))
    (traceforge-git--ensure-draft)
    (traceforge-workbench-show-left traceforge-git--id traceforge-git--buffer traceforge-git--draft)
    (traceforge-git--hint reason))
  (message "%s" reason))

(defun traceforge-git--display (request pair)
  "從安裝位置載入比較檢視，以 REQUEST 取代原預覽並顯示 PAIR。"
  (let ((file (expand-file-name "traceforge-git-diff.el" traceforge-git-directory))
        (native-comp-jit-compilation nil))
    (unless (file-regular-p file) (user-error "找不到差異模組 %s" file))
    (require 'traceforge-git-diff file)
    (unless (file-equal-p file (symbol-file 'traceforge-git-diff-show 'defun))
      (user-error "差異模組來源不符 %s" file)))
  (unless (traceforge-git--trusted-p) (user-error "%s" traceforge-git--trust))
  (let ((view (traceforge-git-diff-show
               (traceforge-git-comparison-entry request) pair
               (lambda ()
                 (when (eq request traceforge-git--preview)
                   (setq traceforge-git--preview nil)))
               (traceforge-git-comparison-revisions request))))
    (setf (traceforge-git-comparison-view request) view
          (traceforge-git-comparison-origin request) nil)
    (setq traceforge-git--preview request)
    (unless (traceforge-git--trusted-p) (traceforge-git--notice traceforge-git--trust))))

(defun traceforge-git--wanted-p (request)
  "確認 REQUEST 發起時的工具或預覽仍有焦點，且仍選取當初的項目。"
  (let ((origin (traceforge-git-comparison-origin request))
        (buffer (window-buffer (selected-window))))
    (and (pcase origin
           ('commit (eq buffer traceforge-git--buffer))
           ('changes (eq (selected-window) (traceforge-git--changes-window)))
           (_ (and origin (eq origin traceforge-git--preview)
                   (traceforge-git-diff-current-p (traceforge-git-comparison-view origin))
                   (eq (buffer-local-value 'major-mode buffer) 'traceforge-git-diff-mode))))
         (if-let* ((versions (traceforge-git-comparison-revisions request)))
             (when-let* ((view traceforge-git--inspection)
                         (row (ignore-errors (funcall (traceforge-git-inspection-selection view)))))
               (and (equal (cdr versions) (car row)) (eq (nth 2 row) (traceforge-git-comparison-entry request))))
           (and (buffer-live-p traceforge-git--buffer)
                (with-current-buffer traceforge-git--buffer
                  (eq (traceforge-git--item) (traceforge-git-comparison-entry request))))))))

(defun traceforge-git--deliver (request pair reason)
  "在下一次事件中為仍有效的 REQUEST 顯示 PAIR 或 REASON。"
  (when (eq request traceforge-git--reading)
    (setq traceforge-git--reading nil traceforge-git--timer nil)
    (let ((history (traceforge-git-comparison-revisions request)))
      (if history (traceforge-git--clear-comparing request) (traceforge-git--hint nil))
      (cond
       ((not (traceforge-git--trusted-p)) (traceforge-git--notice traceforge-git--trust))
       ((not (traceforge-git--wanted-p request)) nil)
       (reason (traceforge-git--failure reason history))
       (t (condition-case err (traceforge-git--display request pair)
            ((error quit) (traceforge-git--failure (error-message-string err) history))))))))

(defun traceforge-git--received (request pair reason)
  "停止監看 REQUEST，延後處理 PAIR 和 REASON，避免核對與顯示連續阻塞。"
  (when (eq request traceforge-git--reading)
    (traceforge-git--unwatch)
    (setf (traceforge-git-comparison-query request) nil)
    (setq traceforge-git--timer (run-at-time 0 nil #'traceforge-git--deliver request pair reason))))

(defun traceforge-git--watch-reading (request)
  "偵測 REQUEST 已被取代或授權失效，結束載入狀態。"
  (when (and (eq request traceforge-git--reading)
             (not (traceforge-git-query-active-p (traceforge-git-comparison-query request))))
    (traceforge-git--received request nil "比較已中止，請重試。")))

(defun traceforge-git--compare (position origin)
  "從 ORIGIN 開啟清單 POSITION 的比較。清單與預覽共用一個查詢位置。"
  (traceforge-git--idle)
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (when-let* ((row (get-text-property position 'traceforge-git-item traceforge-git--buffer))
              ((traceforge-git-entry-p row)))
    (traceforge-git--cancel)
    (unless (traceforge-git--trusted-p)
      (traceforge-git--notice traceforge-git--trust)
      (user-error "%s" traceforge-git--trust))
    (let ((request (make-traceforge-git-comparison :entry row :origin origin :position position)))
      (traceforge-git--start-comparison request row))))

(defun traceforge-git--compare-history (origin &optional from step)
  "由 ORIGIN 開啟歷史比較，或從 FROM 的項目往 STEP 方向換檔。"
  (traceforge-git--idle)
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (let ((view traceforge-git--inspection) (token (traceforge-trust-ui-session)))
    (unless view (user-error "提交選取已改變"))
    (traceforge-git-query-authorize traceforge-git--root token)
    (when (and traceforge-git--token (not (eq traceforge-git--token token)))
      (user-error "工作階段已改變，請重新開啟 Git Log"))
    (pcase-let* ((`(,oid ,parent ,row)
                  (if from
                      (funcall (traceforge-git-inspection-adjacent view) (traceforge-git-comparison-entry from) step)
                    (funcall (traceforge-git-inspection-selection view))))
                 (request (make-traceforge-git-comparison :entry row :origin origin :revisions (cons parent oid))))
      (when (traceforge-git-change-limited row) (user-error "子模組或符號連結不支援比較"))
      (traceforge-git--cancel (or (not traceforge-git--reading)
                                  (traceforge-git-comparison-revisions traceforge-git--reading)))
      (traceforge-git-query-authorize traceforge-git--root token)
      (setq traceforge-git--token token)
      (traceforge-git--start-comparison request row))))

(defun traceforge-git--start-comparison (request row)
  "為 REQUEST 啟動 ROW 的比較及監看。"
  (setq traceforge-git--reading request)
  (condition-case err
      (let ((history (traceforge-git-comparison-revisions request)))
        (if history
            (let ((text (concat "Comparing… " (traceforge-git-query-display-path (traceforge-git-change-path row)))))
              (setf (traceforge-git-comparison-progress request) text)
              (message "%s" text))
          (traceforge-git--hint (concat "Comparing… " (traceforge-git-entry-path row)))
          (when-let* ((reason (traceforge-git-entry-limited row))) (user-error "%s" reason)))
        (let ((job (funcall (if history #'traceforge-git-query-compare-change #'traceforge-git-query-compare)
                            traceforge-git-directory row
                            (lambda (pair reason) (traceforge-git--received request pair reason)))))
          (when (and (eq request traceforge-git--reading) (not traceforge-git--timer))
            (setf (traceforge-git-comparison-query request) job)
            (setq traceforge-git--watch (run-at-time 0.25 0.25 #'traceforge-git--watch-reading request)))))
    ((error quit) (traceforge-git--deliver request nil (error-message-string err)))))

(defun traceforge-git-show-diff ()
  "顯示 Commit 或 Git Log 目前檔案的差異。"
  (interactive)
  (cond
   ((eq (current-buffer) traceforge-git--buffer)
    (traceforge-git--compare (line-beginning-position) 'commit))
   ((and traceforge-git--inspection
         (eq (current-buffer) (traceforge-git-inspection-files traceforge-git--inspection)))
    (traceforge-git--compare-history 'changes))))

(defun traceforge-git--activate ()
  "開啟檔案差異，或切換分組。"
  (interactive)
  (if (traceforge-git-entry-p (traceforge-git--item))
      (traceforge-git-show-diff)
    (traceforge-git--toggle-group)))

(defun traceforge-git--neighbor (from step)
  "從清單 FROM 依 STEP 找相鄰可比較項目，不繞回。"
  (save-excursion
    (goto-char from)
    (let (row)
      (while (and (not row) (zerop (forward-line step)) (not (eobp)))
        (let ((item (traceforge-git--item)))
          (when (and (traceforge-git-entry-p item) (not (traceforge-git-entry-limited item)))
            (setq row (point)))))
      row)))

(defun traceforge-git--change (step)
  "從讀取目標或現有預覽出發，依 STEP 方向選取並比較檔案。"
  (traceforge-git--idle)
  (let ((from (or traceforge-git--reading traceforge-git--preview)))
    (if (and from (traceforge-git-comparison-revisions from))
        (traceforge-git--compare-history traceforge-git--preview from step)
      (traceforge-git--change-commit from step))))

(defun traceforge-git--change-commit (from step)
  "從 FROM 沿 Commit 清單往 STEP 方向換檔。"
  (let ((pos (and from (with-current-buffer traceforge-git--buffer
                         (traceforge-git--neighbor (traceforge-git-comparison-position from) step)))))
    (if (not pos)
        (message "沒有更多可比較的檔案")
      (with-current-buffer traceforge-git--buffer
        (let* ((item (get-text-property pos 'traceforge-git-item))
               (group (traceforge-git--group item)))
          (when (memq group traceforge-git--folded)
            (setq traceforge-git--folded (delq group traceforge-git--folded))
            (traceforge-git--fold group)))
        (traceforge-git--select pos)
        (dolist (window (get-buffer-window-list traceforge-git--buffer nil t))
          (set-window-point window pos)))
      (traceforge-git--compare pos traceforge-git--preview))))

(defun traceforge-git--next-file ()
  "比較下一個可用檔案。"
  (interactive)
  (traceforge-git--change 1))

(defun traceforge-git--previous-file ()
  "比較上一個可用檔案。"
  (interactive)
  (traceforge-git--change -1))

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

(defun traceforge-git--row-text (text &rest properties)
  "使 TEXT 的滑鼠反白止於換行前，保留整列的 PROPERTIES。"
  (let ((line (concat text "\n")))
    (add-text-properties 0 (length line) properties line)
    (put-text-property 0 (length text) 'mouse-face 'highlight line)
    line))

(defun traceforge-git--line (entry)
  "將 ENTRY 轉成單列，避免把未驗證路徑交給檔名處理器。"
  (let* ((path (replace-regexp-in-string "[[:cntrl:]]" "�" (traceforge-git-entry-path entry) t t))
         (slash (string-match "/[^/]+/?\\'" path))
         (xy (traceforge-git-entry-xy entry))
         (style (traceforge-git--style xy))
         (reason (or (traceforge-git-marks-reason entry)
                     (and (member xy '("MM" "AM" "RM")) "提交會以磁碟版本取代先前暫存的內容"))))
    (traceforge-git--row-text
     (concat "      " (if slash (substring path (1+ slash)) path)
             (when slash (concat "   " (substring path 0 slash))))
     'face (car style) 'traceforge-git-item entry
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
      (insert (traceforge-git--row-text (format "▾   %s (%d)" name (length lines))
                                       'face 'bold 'traceforge-git-item group)))
    (let ((start (point)))
      (insert (apply #'concat (nreverse lines)))
      (push (cons group (make-overlay start (point))) traceforge-git--sections)
      (traceforge-git--fold group))))

(defun traceforge-git--restore (item follow)
  "找回 ITEM 所屬的可見列，若仍選取已加入的 FOLLOW 則展開 Changes 並追蹤路徑。"
  (let* ((file (traceforge-git-entry-p item))
         (added (and file (eq item follow)))
         (group (cond (added 'changes) (file (traceforge-git--group item)) (t item)))
         (range (alist-get group traceforge-git--sections))
         (first (seq-find (lambda (pair) (not (overlay-get (cdr pair) 'invisible)))
                          traceforge-git--sections))
         target)
    (when range
      (when (and added (memq 'changes traceforge-git--folded))
        (setq traceforge-git--folded (delq 'changes traceforge-git--folded))
        (traceforge-git--fold 'changes))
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

(defun traceforge-git--branch-name (head)
  "取得 HEAD 可安全顯示的完整分支名或分離版本。"
  (if (cdr head)
      (replace-regexp-in-string
       (rx (or cntrl (in "\u061c\u200e\u200f\u2028-\u202e\u2066-\u206f")))
       (lambda (ch) (format "U+%04X" (aref ch 0)))
       (replace-regexp-in-string traceforge-git-query--raw "�" (substring-no-properties (cdr head)) t t) t t)
    (concat "HEAD " (substring (car head) 0 8))))

(defun traceforge-git--publish-head (update lost)
  "與清單同時交付 UPDATE 的版本，合併結果和取消 LOST 筆勾選的提示。"
  (let* ((old traceforge-git--last-head)
         (head (traceforge-git-update-head update))
         (summary (traceforge-git-update-summary update))
         (name (traceforge-git--branch-name head))
         (width (string-width name))
         (label (if (<= width 24) name
                  (concat (truncate-string-to-width name 12) "…"
                          (truncate-string-to-width name width (- width 11)))))
         (tip (concat name "\n" (or (car head) "尚無提交")))
         (change (cond
                  ((or (not old) (equal old head)) nil)
                  ((equal (cdr old) (cdr head)) (unless (traceforge-git-update-committed update) "HEAD 已更新"))
                  (t (concat "分支已變更為 " label))))
         (removed (when (> lost 0) (format "已取消 %d 筆勾選" lost))))
    (setq traceforge-git--branch
          (propertize (concat "    " (string-replace "%" "%%" label)) 'help-echo tip)
          traceforge-git--head head traceforge-git--last-head head)
    (traceforge-git--hint (when (or summary change removed)
                            (string-join (delq nil (list summary change removed)) "，")))))

(defun traceforge-git--publish (update)
  "一次換上 UPDATE 的兩組資料。"
  (with-current-buffer traceforge-git--buffer
    (let ((inhibit-read-only t) (item (traceforge-git--item))
          (count (traceforge-git--before-count)))
      (traceforge-git--clear)
      (setq traceforge-git--marks (traceforge-git-update-marks update) traceforge-git--retry-marks nil)
      (setq-local truncate-lines t)
      (traceforge-git--insert 'changes (traceforge-git-update-changes update))
      (traceforge-git--insert 'untracked (traceforge-git-update-untracked update))
      (setq traceforge-git--sections (nreverse traceforge-git--sections))
      (traceforge-git--restore item (traceforge-git-update-follow update))
      (dolist (window (get-buffer-window-list (current-buffer) nil t))
        (set-window-point window (point)))
      (setq traceforge-git--pending nil)
      (traceforge-git--publish-head update
                                    (- count (traceforge-git-marks-count traceforge-git--marks))))))

(defun traceforge-git--notice (text)
  "清空過期資料並顯示 TEXT。"
  (when (and traceforge-git--retry-marks (not (traceforge-git--trusted-p)))
    (setq traceforge-git--retry-marks nil))
  (setq traceforge-git--head nil traceforge-git--branch nil)
  (traceforge-git--cancel)
  (traceforge-git--close-commit)
  (when (buffer-live-p traceforge-git--buffer)
    (with-current-buffer traceforge-git--buffer
      (let ((inhibit-read-only t))
        (setq traceforge-git--marks nil)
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
            (unless (traceforge-git-update-marks update)
              (setf (traceforge-git-update-marks update) (traceforge-git--marks-load)))
            (while (and more (traceforge-git-update-rows update))
              (let* ((row (pop (traceforge-git-update-rows update)))
                     (line (traceforge-git--line row)))
                (traceforge-git-marks-add (traceforge-git-update-marks update) row
                                          (or traceforge-git--retry-marks traceforge-git--marks))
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
    (let* ((job (traceforge-git-update-query update))
           (head (and (not reason) job (traceforge-git-query-head job))))
      (setf (traceforge-git-update-query update) nil)
      (cond
       (reason (traceforge-git--notice reason))
       ((not head) (traceforge-git--notice "未取得 Git 版本，請重新整理。"))
       ((not (traceforge-git--trusted-p)) (traceforge-git--notice traceforge-git--trust))
       (t
        (setf (traceforge-git-update-head update) head
              (traceforge-git-update-rows update) rows)
        (traceforge-git--display-rows update))))))

(defun traceforge-git--display-rows (update)
  "將已驗證的 UPDATE 交付清單，包含沒有變更的情況。"
  (if (traceforge-git-update-rows update)
      (traceforge-git--render update)
    (let ((lost (traceforge-git--before-count)))
      (setq traceforge-git--retry-marks nil)
      (traceforge-git--notice "No changes")
      (traceforge-git--publish-head update lost))))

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
  (traceforge-git--idle)
  (setq traceforge-git--head nil traceforge-git--branch nil)
  (traceforge-git--cancel)
  (traceforge-git--close-commit)
  (unless (eq traceforge-git--token (traceforge-trust-ui-session))
    (setq traceforge-git--retry-marks nil))
  (setq traceforge-git--token (traceforge-trust-ui-session))
  (if (not (traceforge-git--trusted-p))
      (traceforge-git--notice traceforge-git--trust)
    (let ((update (make-traceforge-git-update)))
      (setq traceforge-git--pending update)
      (force-mode-line-update t)
      (condition-case err
          ;; 同步交付時查詢物件尚未回傳，先保留回覆，包含成功的空清單。
          (let* (early ready
                 (job (traceforge-git-query-status
                       traceforge-git-directory
                       (lambda (rows reason)
                         (if ready (traceforge-git--receive update rows reason)
                           (setq early (cons rows reason)))))))
            (when (eq update traceforge-git--pending)
              (setf (traceforge-git-update-query update) job)
              (setq ready t)
              (if early (traceforge-git--receive update (car early) (cdr early))
                (setq traceforge-git--watch (run-at-time 0.25 0.25 #'traceforge-git--check update)))))
        ((error quit) (traceforge-git--notice (error-message-string err)))))))

(defun traceforge-git--untracked-p (item)
  "ITEM 是未追蹤檔案或其標題時回傳非空值。"
  (or (eq item 'untracked)
      (and (traceforge-git-entry-p item) (eq (traceforge-git--group item) 'untracked))))

(defun traceforge-git--add-row (row)
  "複製未追蹤的 ROW，指出不能加入的路徑。"
  (let ((path (traceforge-git-entry-path row)))
    (when-let* ((reason (traceforge-git-entry-limited row)))
      (user-error "無法加入 %s。%s" path reason))
    (make-traceforge-git-entry :path (copy-sequence path) :xy "??")))

(defun traceforge-git--addition ()
  "保留當前列或整組檔案的副本，包含收合的列。"
  (traceforge-git--idle)
  (let ((item (traceforge-git--item)) (range (traceforge-git--section)) rows)
    (unless (and range (traceforge-git--untracked-p item))
      (user-error "請先選取未追蹤檔案"))
    (if (eq item 'untracked)
        (save-excursion
          (goto-char (overlay-start range))
          (while (< (point) (overlay-end range))
            (push (traceforge-git--add-row (traceforge-git--item)) rows)
            (forward-line 1)))
      (push (traceforge-git--add-row item) rows))
    (make-traceforge-git-addition
     :item item :range range :rows (nreverse rows) :token traceforge-git--token
     :head traceforge-git--head :source traceforge-git-directory)))

(defun traceforge-git--verify-addition (addition)
  "核對 ADDITION 的不可變清單、反白及工作階段。每次更新都建立新的分組範圍。"
  (unless (and (eq (window-buffer) traceforge-git--buffer)
               (eq traceforge-git--token (traceforge-git-addition-token addition))
               (equal traceforge-git--head (traceforge-git-addition-head addition))
               (equal traceforge-git-directory (traceforge-git-addition-source addition))
               (with-current-buffer traceforge-git--buffer
                 (and (eq (traceforge-git--section) (traceforge-git-addition-range addition))
                      (eq (traceforge-git--item) (traceforge-git-addition-item addition)))))
    (user-error "變更清單或選取已改變，請重新確認"))
  addition)

(defun traceforge-git--add ()
  "將反白的未追蹤檔案或整組加入版本控制。"
  (interactive)
  (unless (eq (current-buffer) traceforge-git--buffer) (user-error "請從 Commit 清單加入檔案"))
  (traceforge-git--send (traceforge-git--addition)))

(defun traceforge-git--add-menu (event)
  "在 EVENT 點擊的未追蹤列開啟原生選單。"
  (interactive "e")
  (let* ((start (event-start event)) (pos (posn-point start)) (window (posn-window start)))
    (when (and (window-live-p window) (integerp pos) (eq (window-buffer window) traceforge-git--buffer))
      (select-window window)
      (when (get-text-property pos 'traceforge-git-item)
        (traceforge-git--select pos)
        (when (traceforge-git--untracked-p (traceforge-git--item))
          (let* ((addition (traceforge-git--addition))
                 (map (make-sparse-keymap))
                 (key (car (traceforge-actions-keys traceforge-git--add-id))))
            (define-key map [add] (list 'menu-item "Add to VCS" #'traceforge-git--add
                                        :keys (if key (traceforge-actions-key-name key) "")))
            (redisplay t)
            (when (equal '(add) (condition-case nil (x-popup-menu event map) (quit nil)))
              (traceforge-git--send addition))))))))

(defun traceforge-git--inputs (&optional addition)
  "核對加入目標 ADDITION 或草稿並傳回本次送出的所有輸入，供儲存前後比對。"
  (when traceforge-git--pending (user-error "變更清單更新中"))
  (unless (traceforge-git--trusted-p) (user-error "%s" traceforge-git--trust))
  (unless traceforge-git--head (user-error "請先重新整理變更清單"))
  (if addition (traceforge-git--verify-addition addition)
    (unless (and traceforge-git--marks (> (traceforge-git-marks-count traceforge-git--marks) 0))
      (user-error "請先勾選要提交的變更"))
    (unless (and (traceforge-git--draft-p traceforge-git--draft) (get-buffer-window traceforge-git--draft))
      (user-error "請放大視窗並重新開啟 Commit，確認提交訊息"))
    (let ((text (traceforge-git-message-text traceforge-git--draft)))
      (when (traceforge-git-message-blank-text-p text) (user-error "請填寫提交訊息"))
      (list text traceforge-git--draft traceforge-git--head traceforge-git-directory
            (traceforge-git-marks-selected traceforge-git--marks)))))

(defun traceforge-git--phase (request)
  "取得 REQUEST 當下階段，尚未啟動 Git 時正在儲存。"
  (let ((job (traceforge-git-submission-job request)))
    (if job (traceforge-git-submit-phase job) 'saving)))

(defun traceforge-git--progress (request)
  "只在 REQUEST 的進度文字改變時更新標頭。"
  (when (eq request traceforge-git--sending)
    (let ((label (pcase (traceforge-git--phase request)
                   ('saving "儲存中")
                   ('status "核對變更中")
                   ('inspect "檢查儲存庫中")
                   ('check "檢查路徑中")
                   ('add "加入中")
                   ('trial "試跑中")
                   ('diagnose "診斷中")
                   ('commit "提交中")
                   ('recheck "重查變更中"))))
      (unless (equal label (traceforge-git-submission-progress request))
        (setf (traceforge-git-submission-progress request) label)
        (force-mode-line-update t)))))

(defun traceforge-git--dismiss ()
  "先撤回確認資格，再關閉彈窗。"
  (when-let* ((frame traceforge-git--dialog))
    (setq traceforge-git--dialog nil)
    (traceforge-popup-close frame)))

(defun traceforge-git--confirm (title text action)
  "以 TITLE 和 TEXT 詢問，限本次確認才執行 ACTION。"
  (when traceforge-git--dialog (user-error "請先回答 Git 確認"))
  (let (frame)
    (setq frame
          (traceforge-popup-confirm
           title text
           (list :accept title :cancel "取消" :default 'cancel
                 :callback (lambda (accepted)
                             (when (eq frame traceforge-git--dialog)
                               (setq traceforge-git--dialog nil)
                               (when accepted (funcall action))))))
          traceforge-git--dialog frame)))

(defun traceforge-git--interrupt ()
  "依此刻的實際階段取消或確認終止，不依賴畫面上次顯示的進度。"
  (let* ((request (or traceforge-git--sending (user-error "目前沒有 Git 工作")))
         (job (traceforge-git-submission-job request)))
    (pcase (traceforge-git--phase request)
      ((or 'status 'inspect 'trial 'diagnose 'check) (traceforge-git-submit-cancel job))
      ((and phase (or 'commit 'add))
       (traceforge-git--confirm
        (if (eq phase 'add) "終止加入" "終止提交")
        (if (eq phase 'add) "可能已加入部分檔案，終止後請檢查暫存區和索引鎖。"
          "提交可能已寫入，終止後請檢查提交紀錄和索引鎖。")
        (lambda ()
          (when (eq request traceforge-git--sending)
            (let ((current (traceforge-git--phase request)))
              (cond
               ((eq current phase) (traceforge-git-submit-terminate job))
               ((eq current 'recheck)
                (message "%s" (if (and (eq phase 'add) (traceforge-git-submit-cancel job))
                                  "已要求取消，重查後停止提交"
                                "正在重查結果，終止未生效")))
               ;; 確認加入時可能已開始後續提交，重新依當下階段取消或詢問。
               ((eq phase 'add) (traceforge-git--interrupt))))))))
      (_ (user-error "儲存或重查中，請稍候")))))

(defun traceforge-git--release (request)
  "停止 REQUEST 的輪詢並還原原稿的唯讀狀態。"
  (when (eq request traceforge-git--sending)
    (setq traceforge-git--sending nil)
    (when-let* ((timer (traceforge-git-submission-timer request))) (cancel-timer timer))
    (when-let* ((draft (traceforge-git-submission-draft request)) ((buffer-live-p draft)))
      (with-current-buffer draft (setq buffer-read-only (traceforge-git-submission-read-only request))))
    (traceforge-git--dismiss)
    (force-mode-line-update t)
    (traceforge-git--sync-inspection)))

(defun traceforge-git--owns-output-p ()
  "只管理尚未另存成檔案的輸出。"
  (and (buffer-live-p traceforge-git--output) (not (buffer-file-name traceforge-git--output))))

(defun traceforge-git--withdraw ()
  "強制清理時撤回交付資格，重查由原工作自行結束。"
  (traceforge-git--dismiss)
  (when-let* ((request traceforge-git--sending))
    (traceforge-git--release request)
    (let ((job (traceforge-git-submission-job request)))
      (pcase (traceforge-git--phase request)
        ((or 'commit 'add) (traceforge-git-submit-terminate job))
        ((or 'status 'inspect 'trial 'diagnose 'check) (traceforge-git-submit-cancel job)))))
  (setq traceforge-git--unknown nil))

(defun traceforge-git--summary (result addition)
  "依 ADDITION 的檔案數或提交結果組成 RESULT 的單行提示。"
  (let ((label (pcase (plist-get result :outcome)
                 ('committed "已提交")
                 ('added (format "已加入 %d 筆" (length (traceforge-git-addition-rows addition))))
                 ('cancelled (if addition "已取消加入" "已取消提交"))
                 ('failed (if addition "加入失敗" "提交失敗"))
                 (_ (cond (addition "加入結果不明")
                          ((eq (plist-get result :unknown-source) 'add) "加入結果不明，尚未提交")
                          (t "提交結果不明")))))
        (reason (plist-get result :reason)))
    (replace-regexp-in-string
     (rx (or cntrl (in "\u2028\u2029"))) " "
     (cond ((not reason) label)
           ((or (string-prefix-p label reason) (string-prefix-p (concat "Git " label) reason)) reason)
           (t (concat label "。" reason))))))

(defun traceforge-git--ensure-output ()
  "準備 Git 工具窗的內容，已另存的文件不再使用。"
  (unless (traceforge-git--owns-output-p)
    (setq traceforge-git--output (generate-new-buffer "*TraceForge Git Output*"))
    (with-current-buffer traceforge-git--output
      (insert "尚無 Git 輸出")
      (goto-char (point-min))
      (special-mode)
      (buffer-disable-undo)
      (setq-local header-line-format (traceforge-git--tabs 'output) truncate-lines nil)
      (use-local-map (copy-keymap (current-local-map)))
      (local-set-key [escape] #'traceforge-workbench-focus)))
  traceforge-git--output)

(defun traceforge-git--tabs (active)
  "產生分頁標頭，標示 ACTIVE。"
  (let ((log (traceforge-git--control "  Log  " #'traceforge-git--show-log "Show Git Log"))
        (output (traceforge-git--control "  Output  " #'traceforge-git--show-output "Show Output")))
    (put-text-property 0 (length log) 'face (if (eq active 'log) 'tab-line-tab-current 'tab-line-tab-inactive) log)
    (put-text-property 0 (length output) 'face (if (eq active 'output) 'tab-line-tab-current 'tab-line-tab-inactive) output)
    (concat " " log " " output "    ")))

(defun traceforge-git--discard-notice ()
  "釋放仍由工具窗管理的歷史提示。"
  (when (and (buffer-live-p traceforge-git--log-notice) (not (buffer-file-name traceforge-git--log-notice)))
    (kill-buffer traceforge-git--log-notice))
  (setq traceforge-git--log-notice nil))

(defun traceforge-git--log-error (reason)
  "在獨立的唯讀分頁顯示 REASON。"
  (unless (and (buffer-live-p traceforge-git--log-notice) (not (buffer-file-name traceforge-git--log-notice)))
    (setq traceforge-git--log-notice (generate-new-buffer "*TraceForge Git Log Notice*"))
    (with-current-buffer traceforge-git--log-notice
      (special-mode)
      (buffer-disable-undo)
      (setq-local header-line-format (traceforge-git--tabs 'log))
      (use-local-map (copy-keymap (current-local-map)))
      (local-set-key [escape] #'traceforge-workbench-focus)))
  (with-current-buffer traceforge-git--log-notice
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert reason)
      (goto-char (point-min))))
  traceforge-git--log-notice)

(defun traceforge-git--ensure-log (&optional target)
  "授權後才載入 TARGET 的歷史清單，保留核對過的清理與更新入口。"
  (condition-case err
      (progn
        (traceforge-git-query-authorize traceforge-git--root (traceforge-trust-ui-session))
        (dolist (entry '(traceforge-git-log-open traceforge-git-log-reset traceforge-git-log-refresh-current))
          (traceforge-git-query-load traceforge-git-directory 'traceforge-git-log entry))
        (setq traceforge-git--reset-log (symbol-function 'traceforge-git-log-reset)
              traceforge-git--refresh-log (symbol-function 'traceforge-git-log-refresh-current))
        (let ((buffer (traceforge-git-log-open traceforge-git-directory target (traceforge-git--tabs 'log))))
          (unless (buffer-live-p buffer) (user-error "歷史清單已關閉，請重新開啟"))
          buffer))
    (error (traceforge-git--log-error (error-message-string err)))))

(defun traceforge-git--forget-inspection ()
  "先解除歷史監聽再釋放檢視，避免收尾時再次查詢。"
  (when-let* ((view traceforge-git--inspection))
    (setq traceforge-git--inspection nil)
    (remove-hook 'traceforge-git-log-selection-hook #'traceforge-git--inspect)
    (funcall (traceforge-git-inspection-reset view))))

(defun traceforge-git--inspect (oid)
  "把歷史選取 OID 交給提交檢視。"
  (when-let* ((reading traceforge-git--reading)
              (versions (traceforge-git-comparison-revisions reading))
              ((not (equal oid (cdr versions)))))
    (traceforge-git--cancel t))
  (when-let* ((view traceforge-git--inspection))
    ;; 儲存期間尚未取得 Git 預約，不能讓背景查詢占用位置。
    (unless (and oid traceforge-git--sending (not (traceforge-git-submission-job traceforge-git--sending)))
      (if-let* ((path (and oid (funcall (traceforge-git-inspection-path view)))))
          (funcall (traceforge-git-inspection-select view) oid path)
        (funcall (traceforge-git-inspection-select view) oid)))))

(defun traceforge-git--sync-inspection ()
  "在窗格就緒後交付目前選取，不讓畫面錯誤中斷其他工作。"
  (when-let* ((view traceforge-git--inspection))
    (condition-case err
        (traceforge-git--inspect (funcall (traceforge-git-inspection-selected view)))
      ((error quit) (message "無法更新提交檢視：%s" (error-message-string err))))))

(defun traceforge-git--pause-inspection ()
  "停止檢視查詢，保留已完成的版本。"
  (when-let* ((view traceforge-git--inspection))
    (funcall (traceforge-git-inspection-hide view))))

(defun traceforge-git--open-inspection ()
  "按需載入兩個附屬窗格。來源有誤時仍可閱讀歷史。"
  (condition-case err
      (progn
        (dolist (entry '(traceforge-git-log-selected-oid traceforge-git-log-selected-path
                         traceforge-git-log-set-refresh-buffers))
          (traceforge-git-query-load traceforge-git-directory 'traceforge-git-log entry))
        (dolist (entry '(traceforge-git-inspector-open traceforge-git-inspector-select
                         traceforge-git-inspector-selection traceforge-git-inspector-adjacent
                         traceforge-git-inspector-hide traceforge-git-inspector-reset))
          (traceforge-git-query-load traceforge-git-directory 'traceforge-git-inspector entry))
        (let ((pair (traceforge-git-inspector-open traceforge-git-directory #'traceforge-git--toggle-details
                                                   #'traceforge-git-show-diff)))
          (setq traceforge-git--inspection
                (make-traceforge-git-inspection
                 :files (car pair) :info (cdr pair)
                 :selection (symbol-function 'traceforge-git-inspector-selection)
                 :adjacent (symbol-function 'traceforge-git-inspector-adjacent)
                 :selected (symbol-function 'traceforge-git-log-selected-oid)
                 :path (symbol-function 'traceforge-git-log-selected-path)
                 :select (symbol-function 'traceforge-git-inspector-select)
                 :hide (symbol-function 'traceforge-git-inspector-hide)
                 :reset (symbol-function 'traceforge-git-inspector-reset)))
          (add-hook 'traceforge-git-log-selection-hook #'traceforge-git--inspect)
          traceforge-git--inspection))
    (error
     (traceforge-git--forget-inspection)
     (message "無法開啟提交檢視：%s" (error-message-string err))
     nil)))

(defun traceforge-git--layout (buffer view)
  "顯示 BUFFER，空間不夠時依序省略 VIEW 的詳情和變更。"
  (let ((id traceforge-git--output-id))
    (or (when view
          (let ((files (traceforge-git-inspection-files view)) (info (traceforge-git-inspection-info view)))
            (or (when traceforge-git--details
                  (condition-case nil
                      (traceforge-workbench-show-bottom id buffer files info 0.7)
                    (traceforge-workbench-space nil)))
                (condition-case nil
                    (traceforge-workbench-show-bottom id buffer files nil 0.7)
                  (traceforge-workbench-space nil)))))
        (progn
          (traceforge-git--pause-inspection)
          (traceforge-workbench-show-bottom id buffer)))))

(defun traceforge-git--display-tab (tab &optional remember target)
  "顯示並聚焦 TAB，以 REMEMBER 記住分頁，TARGET 指定歷史目標。"
  (when (member traceforge-git--output-id traceforge-git--installed)
    (let* ((buffer (if (eq tab 'log) (traceforge-git--ensure-log target) (traceforge-git--ensure-output)))
           (view (and (eq tab 'log) (not (eq buffer traceforge-git--log-notice))
                      (traceforge-git--open-inspection)))
           (window (traceforge-git--layout buffer view)))
      (setq traceforge-git--pane (cons window buffer))
      (when remember (setq traceforge-git--tab tab))
      (unless (eq buffer traceforge-git--log-notice) (traceforge-git--discard-notice))
      (when view
        (traceforge-git-log-set-refresh-buffers
         (list (traceforge-git-inspection-files view) (traceforge-git-inspection-info view)))
        (traceforge-git--sync-inspection))
      window)))

(defun traceforge-git--toggle-details ()
  "切換右下方的詳情。"
  (interactive)
  (let* ((view traceforge-git--inspection)
         (main (car traceforge-git--pane)) (log (cdr traceforge-git--pane))
         (files (and view (traceforge-git-inspection-files view)))
         (info (and view (traceforge-git-inspection-info view)))
         (upper (and (buffer-live-p files) (get-buffer-window files)))
         (lower (and (buffer-live-p info) (get-buffer-window info)))
         (focus (selected-window)))
    (unless (and (window-live-p main) (eq log (window-buffer main))
                 (not (memq log (list traceforge-git--output traceforge-git--log-notice)))
                 (window-live-p upper) (buffer-live-p info)
                 (not (or (buffer-file-name files) (buffer-file-name info))))
      (user-error "請先開啟 Git Log 的變更清單"))
    ;; 原生刪除其中一窗後，工作台會重建整組。依原本的內容還原焦點。
    (let ((window (traceforge-workbench-show-bottom traceforge-git--output-id log files (unless lower info) 0.7)))
      (setq traceforge-git--pane (cons window log) traceforge-git--details (not lower))
      (cond
       ((eq focus main) (select-window window))
       ((memq focus (list upper lower)) (select-window (get-buffer-window files)))
       ((window-live-p focus) (select-window focus))))))

(defun traceforge-git--toggle-output ()
  "切換底部 Git 工具窗，寫入期間優先顯示輸出。"
  (interactive)
  (let* ((window (car traceforge-git--pane))
         (buffer (cdr traceforge-git--pane))
         (visible (and (window-live-p window) (eq (window-buffer window) buffer)))
         (current (and visible (not (buffer-file-name buffer))
                       (if (eq buffer traceforge-git--output) 'output 'log))))
    (if (and visible
             (or (eq window (selected-window))
                 (and (eq current 'log) traceforge-git--inspection
                      (memq (window-buffer) (list (traceforge-git-inspection-files traceforge-git--inspection)
                                                  (traceforge-git-inspection-info traceforge-git--inspection)))))
             (or (not traceforge-git--sending) (eq current 'output)))
        (progn (traceforge-git--pause-inspection)
               (traceforge-workbench-hide-bottom traceforge-git--output-id))
      (traceforge-git--display-tab (if traceforge-git--sending 'output (or current traceforge-git--tab))))))

(defun traceforge-git--show-log ()
  "顯示並聚焦提交歷史。"
  (interactive)
  (traceforge-git--display-tab 'log t))

(defun traceforge-git--show-history ()
  "顯示編輯區或 Project 所選檔案的提交歷史。"
  (interactive)
  (let ((file (or (traceforge-workbench-selected-file)
                  (and (eq (selected-window) (traceforge-workbench-editor-window))
                       (buffer-local-value 'buffer-file-name (window-buffer)))
                  (user-error "請先選取檔案")))
        (token (traceforge-trust-ui-session)))
    (setq file (subst-char-in-string ?\\ ?/ file))
    (unless (string-match-p (rx bos (in "a-zA-Z") ":/") file)
      (user-error "只能查詢本機檔案"))
    (traceforge-git-query-authorize traceforge-git--root token)
    (when (file-directory-p file) (user-error "無法查詢目錄的檔案歷史"))
    (unless (file-regular-p file) (user-error "磁碟上找不到這個檔案"))
    ;; 依 Windows 實際檔名取相對路徑，保留接合點名稱與開頭的 ~。
    (let* ((root (w32-long-file-name (directory-file-name traceforge-git--root)))
           (base (and root (file-name-as-directory root)))
           (name (w32-long-file-name file)))
      (unless (and base name) (user-error "無法取得專案或檔案的實際名稱"))
      (unless (string-prefix-p base name t) (user-error "無法查詢專案外的檔案"))
      (let ((path (substring name (length base))))
        (unless (traceforge-git-query-valid-path-p path) (user-error "Git 不支援此檔案路徑"))
        (traceforge-git-query-authorize traceforge-git--root token)
        (traceforge-git--display-tab 'log t (cons 'file path))))))

(defun traceforge-git--show-output ()
  "顯示並聚焦最近的 Git 輸出。"
  (interactive)
  (traceforge-git--display-tab 'output t))

(defun traceforge-git--record (result summary)
  "只在專用緩衝區保留 SUMMARY 與本次 RESULT 的輸出。"
  (with-current-buffer (traceforge-git--ensure-output)
    (let ((inhibit-read-only t))
      (widen)
      (erase-buffer)
      (insert summary "\n")
      (when-let* ((lock (plist-get result :lock))) (insert "請檢查鎖定檔 " lock "\n"))
      (when (plist-get result :truncated) (insert "輸出已截斷，只保留最後 64 KiB。\n"))
      (insert (or (plist-get result :output) ""))
      (goto-char (point-min)))))

(defun traceforge-git--clear-sent (request)
  "只清除與 REQUEST 相同、仍由本工具管理的草稿。"
  (let ((draft (traceforge-git-submission-draft request)))
    (when (and (traceforge-git--draft-p draft)
               (equal (traceforge-git-message-text draft) (traceforge-git-submission-text request)))
      (let ((inhibit-read-only t)) (traceforge-git-message-clear draft))
      (traceforge-git-message-save draft))))

(defun traceforge-git--replace (result summary follow)
  "用 RESULT 更新，保留 SUMMARY 並在交付時追蹤 FOLLOW 列。"
  (let ((update (make-traceforge-git-update
                 :head (plist-get result :head) :rows (plist-get result :rows)
                 :summary summary :follow follow :committed (eq (plist-get result :outcome) 'committed))))
    (traceforge-git--close-commit)
    (setq traceforge-git--head nil traceforge-git--branch nil traceforge-git--pending update)
    (traceforge-git--hint summary)
    (traceforge-git--display-rows update)))

(defun traceforge-git--complete (request result)
  "僅接收目前 REQUEST 的 RESULT 一次。"
  (when (eq request traceforge-git--sending)
    (let* ((outcome (plist-get result :outcome))
           (addition (traceforge-git-submission-addition request))
           (follow (and (eq outcome 'added) (traceforge-git-addition-item addition)))
           (summary (traceforge-git--summary result addition)))
      (unwind-protect
          (progn
            (when (eq outcome 'unknown)
              (setq traceforge-git--unknown (or (plist-get result :unknown-source)
                                                (if addition 'add 'commit))
                    traceforge-git--head nil))
            (when (eq outcome 'committed)
              (setq traceforge-git--marks nil traceforge-git--head nil)
              (traceforge-git--clear-sent request))
            (when (and (not (eq outcome 'committed)) (plist-get result :staged)
                       (traceforge-git--trusted-p))
              (setq traceforge-git--retry-marks (plist-get result :marks)))
            (cond
             ((not (traceforge-git--trusted-p)) (traceforge-git--notice traceforge-git--trust))
             ((plist-get result :head) (traceforge-git--replace result summary (and (traceforge-git-entry-p follow) follow)))
             (traceforge-git--retry-marks (traceforge-git--notice "檔案已加入暫存區，請重新整理變更清單。"))
             ((eq outcome 'committed) (traceforge-git--notice "已提交，請重新整理變更清單。")))
            (unless traceforge-git--head (traceforge-git--hint summary))
            (traceforge-git--record result summary))
        (traceforge-git--release request)
        (when (and (memq outcome '(committed unknown)) traceforge-git--refresh-log)
          (condition-case nil (funcall traceforge-git--refresh-log) ((error quit) nil)))
        (message "%s" summary)))))

(defun traceforge-git--begin (inputs addition)
  "儲存後比對 INPUTS，依 ADDITION 決定加入或提交。"
  (traceforge-git-query-load traceforge-git-directory 'traceforge-git-submit
                             (if addition 'traceforge-git-submit-add 'traceforge-git-submit-start))
  (traceforge-git--cancel)
  (let* ((draft (unless addition traceforge-git--draft))
         (request (make-traceforge-git-submission
                   :addition addition :draft draft :text (and draft (car inputs))
                   :read-only (and draft (buffer-local-value 'buffer-read-only draft))))
         (reply (lambda (result) (traceforge-git--complete request result))))
    (setq traceforge-git--sending request)
    (unwind-protect
        (progn
          (traceforge-git--pause-inspection)
          (when draft (with-current-buffer draft (setq buffer-read-only t)))
          (traceforge-git--progress request)
          ;; 長路徑的儲存訊息會撐高回應區，讓第二次點擊落到訊息紀錄。
          (let ((save-silently t)) (traceforge-editing-save-all))
          (unless (and (eq request traceforge-git--sending) (equal inputs (traceforge-git--inputs addition)))
            (user-error "Git 工作內容已改變，請重新確認"))
          (setf (traceforge-git-submission-timer request)
                (run-at-time 0.2 0.2 #'traceforge-git--progress request))
          (setf (traceforge-git-submission-job request)
                (if addition
                    (traceforge-git-submit-add traceforge-git-directory traceforge-git--head
                                               (traceforge-git-addition-rows addition) reply)
                  (traceforge-git-submit-start traceforge-git-directory traceforge-git--head
                                              traceforge-git--marks (car inputs) reply)))
          (traceforge-git--sync-inspection)
          (traceforge-git--progress request))
      (unless (traceforge-git-submission-job request) (traceforge-git--release request)))))

(defun traceforge-git--send (&optional addition)
  "核對 ADDITION 或提交輸入，必要時先確認上次結果。"
  (traceforge-git--idle)
  (let ((inputs (traceforge-git--inputs addition)))
    (if (not traceforge-git--unknown)
        (traceforge-git--begin inputs addition)
      (traceforge-git--confirm
       (if addition "已檢查，繼續加入" "已檢查，繼續提交")
       (if (eq traceforge-git--unknown 'add)
           "上次加入結果不明。是否已檢查暫存區？"
         "上次提交結果不明。是否已檢查提交紀錄？")
       (lambda ()
         (setq traceforge-git--unknown nil)
         (traceforge-git--send addition))))))

(defun traceforge-git--draft-p (buffer)
  "BUFFER 必須仍為本工作階段的提交訊息欄。"
  (and (eq buffer traceforge-git--draft) (buffer-live-p buffer)
       (not (buffer-file-name buffer))
       (eq (buffer-local-value 'major-mode buffer) 'traceforge-git-message-mode)))

(defun traceforge-git--commit ()
  "只在 Commit 清單或原草稿中送出本機提交。"
  (interactive)
  (unless (or (eq (current-buffer) traceforge-git--buffer)
              (traceforge-git--draft-p (current-buffer)))
    (user-error "請從 Commit 清單或提交訊息欄送出"))
  (traceforge-git--send))

(defun traceforge-git--control (text command hint)
  "建立有 HINT 的 TEXT，只有 COMMAND 可以在該按鈕上執行。"
  (if (not command) (propertize text 'face 'shadow)
    (let ((map (define-keymap "<mouse-1>" command "<down-mouse-1>" #'ignore
                              "<drag-mouse-1>" #'ignore "<double-mouse-1>" #'ignore
                              "<double-down-mouse-1>" #'ignore "<triple-mouse-1>" #'ignore)))
      (propertize text 'keymap (define-keymap "<mode-line>" map "<header-line>" map)
                  'mouse-face 'highlight 'pointer 'hand 'help-echo hint))))

(defun traceforge-git--stop-button (request)
  "只允許對建立按鈕時的 REQUEST 操作。"
  (when (memq (traceforge-git--phase request) '(status inspect trial diagnose check add commit))
    (lambda ()
      (interactive)
      (unless (eq request traceforge-git--sending) (user-error (if (traceforge-git-submission-addition request) "目前沒有加入可中止" "目前沒有提交可中止")))
      (traceforge-git--interrupt))))

(defun traceforge-git--progress-label ()
  "將進度放在標頭最前面，訊息欄不可見時仍可中止。"
  (when-let* ((request traceforge-git--sending))
    (traceforge-git--control
     (concat (traceforge-git-submission-progress request) "… ")
     (traceforge-git--stop-button request) "取消或終止 Git 工作")))

(defun traceforge-git--primary (draft)
  "產生 DRAFT 下方的提交按鈕。固定送出或中止用途，避免舊事件誤觸。"
  (let* ((request traceforge-git--sending)
         (stop (and request (traceforge-git--stop-button request)))
         (label (cond ((not stop) (if (and request (traceforge-git-submission-addition request))
                                     "Add to VCS" "Commit"))
                      ((memq (traceforge-git--phase request) '(commit add)) "Terminate…")
                      (t "Cancel")))
         (start (lambda ()
                  (interactive)
                  (unless (traceforge-git--draft-p draft) (user-error "提交訊息欄已失效"))
                  (with-current-buffer draft (traceforge-git--commit))))
         (button (traceforge-git--control
                  (concat "   " label "   ") (if request stop start)
                  (if request "取消或終止 Git 工作" "Commit (Ctrl+Enter)，勾選的新檔會先加入暫存區")))
         (dark (equal (plist-get (traceforge-appearance-current) :theme) "Islands Dark"))
         (color (if dark "#3574f0" "#315fcd")))
    (add-face-text-property 0 (length button)
                            (if request 'traceforge-workbench-chrome
                              (list :foreground "#ffffff" :background color
                                    :box (list :line-width 3 :color color)
                                    :family "Segoe UI" :height 98))
                            t button)
    button))

(defun traceforge-git--footer ()
  "在原草稿的底部顯示操作，另存後不再顯示。"
  (when (traceforge-git--draft-p (current-buffer))
    (let* ((window (get-buffer-window (current-buffer)))
           (compact (and window (< (window-body-width window) 26)))
           (output (if compact (propertize "\ue8ab" 'face 'traceforge-workbench-symbol)
                     (propertize "Show Output" 'face 'traceforge-workbench-chrome))))
      (concat " " (traceforge-git--primary (current-buffer)) (if compact " " "   ")
              (traceforge-git--control output #'traceforge-git--show-output
                                       "Show Output · 查看最近一次 Git 輸出")))))

(defconst traceforge-git--button
  (propertize "  \ue72c  " 'face 'traceforge-workbench-symbol 'mouse-face 'highlight
              'help-echo "Refresh"
              'local-map (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                        "<header-line> <mouse-1>" #'traceforge-git-refresh)))

(defvar traceforge-git-list-mode-map
  (define-keymap
    "<escape>" #'traceforge-workbench-focus
    "<tab>" #'traceforge-git--focus-draft "TAB" #'traceforge-git--focus-draft
    "C-<return>" #'traceforge-git--commit
    "SPC" #'traceforge-git--mark
    "q" #'ignore "<down-mouse-1>" #'ignore
    "<down-mouse-3>" #'ignore "<mouse-3>" #'traceforge-git--add-menu
    "<mouse-1>" #'traceforge-git--click "<double-mouse-1>" #'traceforge-git--click
    "<up>" (lambda () (interactive) (traceforge-git--step -1))
    "<down>" (lambda () (interactive) (traceforge-git--step 1))
    "<home>" (lambda () (interactive) (traceforge-git--select (point-min)))
    "<end>" #'traceforge-git--end
    "<left>" (lambda () (interactive) (traceforge-git--horizontal nil))
    "<right>" (lambda () (interactive) (traceforge-git--horizontal t))
    "<return>" #'traceforge-git--activate "RET" #'traceforge-git--activate))

(define-derived-mode traceforge-git-list-mode special-mode "Commit"
  "顯示本機 Git 變更。"
  (buffer-disable-undo)
  (setq-local truncate-lines t cursor-type nil mode-line-format nil
              bidi-paragraph-direction 'left-to-right
              default-directory traceforge-git--root
              header-line-format (list '(:eval (traceforge-git--progress-label))
                                       traceforge-git--button "Local Changes"
                                       '(:eval (when traceforge-git--pending "    Updating…"))
                                       '(:eval (and traceforge-git--hint (list traceforge-git--hint)))
                                       '(:eval (and traceforge-git--branch (list traceforge-git--branch))))
              traceforge-git--selection (make-overlay (point-min) (point-min))
              traceforge-actions-edit-source-function #'traceforge-git--open)
  (overlay-put traceforge-git--selection 'face 'highlight)
  (add-hook 'post-command-hook #'traceforge-git--sync nil t)
  (add-hook 'kill-buffer-query-functions #'ignore nil t)
  (jit-lock-register #'traceforge-git--paint-boxes)
  (traceforge-actions-set-tool 'commit))

(defun traceforge-git--focus-list ()
  "從草稿返回目前的清單。"
  (interactive)
  (when-let* ((window (get-buffer-window traceforge-git--buffer)))
    (select-window window)))

(defun traceforge-git--focus-draft (&optional all)
  "聚焦草稿。ALL 非空時全選，否則保留原有選取。"
  (interactive)
  (let ((window (and (buffer-live-p traceforge-git--draft) (get-buffer-window traceforge-git--draft))))
    (cond
     (window
      (select-window window)
      (when all
        (widen)
        (if (zerop (buffer-size)) (deactivate-mark t)
          (traceforge-editing-select-all))))
     ((not all) (user-error "提交訊息欄未顯示，請重新開啟 Commit")))))

(defun traceforge-git--keep-draft ()
  "保護工具窗管理的草稿本體，允許刪除間接複本。"
  (not (eq (current-buffer) traceforge-git--draft)))

(defun traceforge-git--release-draft ()
  "解除刪除保護，保留已另存為檔案的緩衝區。"
  (when (buffer-live-p traceforge-git--draft)
    (with-current-buffer traceforge-git--draft
      (remove-hook 'kill-buffer-query-functions #'traceforge-git--keep-draft t)
      (unless buffer-file-name (kill-buffer))))
  (setq traceforge-git--draft nil))

(defun traceforge-git--ensure-draft ()
  "首次開啟時載入訊息模組。失敗則保留清單供操作。"
  (when (and (buffer-live-p traceforge-git--draft) (buffer-file-name traceforge-git--draft))
    (traceforge-git--release-draft))
  (unless (buffer-live-p traceforge-git--draft)
    (condition-case err
        (progn
          (traceforge-git-query-load traceforge-git-directory 'traceforge-git-message 'traceforge-git-message-create)
          (setq traceforge-git--draft (traceforge-git-message-create traceforge-git--root))
          (with-current-buffer traceforge-git--draft
            (use-local-map (copy-keymap (current-local-map)))
            (local-set-key [backtab] #'traceforge-git--focus-list)
            (local-set-key [escape] #'traceforge-workbench-focus)
            (local-set-key (kbd "C-<return>") #'traceforge-git--commit)
            (setq-local mode-line-format '((:eval (traceforge-git--footer))))
            (add-hook 'kill-buffer-query-functions #'traceforge-git--keep-draft nil t)))
      ((error quit)
       (setq traceforge-git--draft nil)
       (message "無法顯示提交訊息欄。%s" (error-message-string err))))))

(defun traceforge-git--show-list (toggle)
  "顯示 Commit，TOGGLE 非空時允許收合，首次顯示才提出查詢。"
  (let ((first (not (buffer-live-p traceforge-git--buffer))))
    (when first
      (setq traceforge-git--buffer (generate-new-buffer "*TraceForge Commit*"))
      (with-current-buffer traceforge-git--buffer (traceforge-git-list-mode)))
    (traceforge-git--ensure-draft)
    (funcall (if toggle #'traceforge-workbench-toggle-left #'traceforge-workbench-show-left)
             traceforge-git--id traceforge-git--buffer traceforge-git--draft)
    (when first (traceforge-git-refresh))
    (unless toggle (traceforge-git--focus-draft t))))

(defun traceforge-git-toggle ()
  "切換 Commit 工具窗。"
  (interactive)
  (traceforge-git--show-list t))

(defun traceforge-git-show ()
  "開啟或聚焦 Commit 工具窗。"
  (interactive)
  (traceforge-git--show-list nil))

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

(defun traceforge-git--save-draft ()
  "關閉前保存已開啟的草稿，失敗時阻止關閉。"
  (if traceforge-git--sending
      (progn (message "%s" traceforge-git--busy) nil)
    (traceforge-git--save-idle-draft)))

(defun traceforge-git--save-idle-draft ()
  "沒有提交進行時保存草稿。"
  (or (not (buffer-live-p traceforge-git--draft))
      (condition-case failure
          (with-current-buffer traceforge-git--draft
            (cond
             (buffer-file-name t)
             ((eq major-mode 'traceforge-git-message-mode)
              (traceforge-git-message-save traceforge-git--draft))
             (t
              (save-restriction
                (widen)
                (or (traceforge-git-message-blank-text-p
                     (buffer-substring-no-properties (point-min) (point-max)))
                    (user-error "草稿模式已變更，請先複製文字到別處，再清空訊息後關閉"))))))
        ((error quit)
         (message "無法保存提交訊息。%s" (error-message-string failure))
         nil))))

(defun traceforge-git--stop ()
  "工作台清理時直接移除模組，避免重複保存或在啟動失敗時保存。"
  (let ((traceforge-git--stopping t))
    (traceforge-git-mode -1)))

(defun traceforge-git--branches ()
  "開啟唯讀分支彈窗。"
  (interactive)
  (let ((root traceforge-git--root) (token (traceforge-trust-ui-session)))
    (traceforge-git-query-authorize root token)
    (dolist (entry '(traceforge-git-branches-open traceforge-git-branches-close))
      (traceforge-git-query-load traceforge-git-directory 'traceforge-git-branches entry))
    (let ((close (symbol-function 'traceforge-git-branches-close)))
      (traceforge-git-branches-open
       traceforge-git-directory
       (lambda (ref)
         (when (bound-and-true-p traceforge-git-mode)
           (traceforge-git-query-authorize root token)
           (traceforge-git--display-tab 'log t ref))))
      (setq traceforge-git--close-branches close))))

(defun traceforge-git--disable ()
  "只撤回本次登記和建立的資源。"
  (when-let* ((close traceforge-git--close-branches))
    (setq traceforge-git--close-branches nil)
    (funcall close))
  (traceforge-git--forget-inspection)
  (setq traceforge-git--details t)
  (traceforge-git--withdraw)
  (when (member traceforge-git--output-id traceforge-git--installed)
    (traceforge-workbench-unregister-bottom traceforge-git--output-id))
  (when traceforge-git--reset-log (funcall traceforge-git--reset-log))
  (traceforge-git--discard-notice)
  (setq traceforge-git--reset-log nil traceforge-git--refresh-log nil
        traceforge-git--pane nil traceforge-git--tab 'log)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git--stop)
  (remove-hook 'traceforge-workbench-stop-query-functions #'traceforge-git--save-draft)
  (remove-hook 'kill-emacs-query-functions #'traceforge-git--save-draft)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-git--trust-changed)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git--session)
  (remove-hook 'traceforge-git-diff-mode-hook #'traceforge-git--bind-source)
  (traceforge-git--cancel)
  (traceforge-git--close)
  (when (member traceforge-git--id traceforge-git--installed)
    (traceforge-workbench-unregister-left traceforge-git--id))
  (when (buffer-live-p traceforge-git--buffer)
    (with-current-buffer traceforge-git--buffer
      (remove-hook 'kill-buffer-query-functions #'ignore t)
      (kill-buffer)))
  (traceforge-git--release-draft)
  (mapc #'traceforge-actions-unregister traceforge-git--installed)
  (when (traceforge-git--owns-output-p) (kill-buffer traceforge-git--output))
  (setq traceforge-git--installed nil traceforge-git--root nil traceforge-git--output nil
        traceforge-git--head nil traceforge-git--last-head nil traceforge-git--branch nil
        traceforge-git--buffer nil traceforge-git--token nil traceforge-git--marks nil
        traceforge-git--retry-marks nil))

(defun traceforge-git--enable ()
  "依序登記動作、左側 Commit 和底部 Git 入口。"
  (setq traceforge-git--root (traceforge-workbench-root))
  (unless (and traceforge-git--root (stringp traceforge-git-directory)
               (file-name-absolute-p traceforge-git-directory))
    (user-error "請先啟動工作台並設定 Git 模組來源目錄"))
  (traceforge-actions-register traceforge-git--id #'traceforge-git-toggle '(:keys ("M-0")))
  (push traceforge-git--id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--output-id #'traceforge-git--toggle-output '(:keys ("M-9")))
  (push traceforge-git--output-id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--log-id #'traceforge-git--show-log nil)
  (push traceforge-git--log-id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--history-id #'traceforge-git--show-history nil)
  (push traceforge-git--history-id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--details-id #'traceforge-git--toggle-details nil)
  (push traceforge-git--details-id traceforge-git--installed)
  (traceforge-actions-register "CheckinProject" #'traceforge-git-show '(:keys ("C-k")))
  (push "CheckinProject" traceforge-git--installed)
  (traceforge-actions-register traceforge-git--refresh #'traceforge-git-refresh
                               '(:context commit :keys ("C-<f5>")))
  (push traceforge-git--refresh traceforge-git--installed)
  (traceforge-actions-register traceforge-git--branches-id #'traceforge-git--branches '(:keys ("C-~")))
  (push traceforge-git--branches-id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--add-id #'traceforge-git--add
                               '(:context commit :keys ("C-M-a")))
  (push traceforge-git--add-id traceforge-git--installed)
  (traceforge-actions-register traceforge-git--show #'traceforge-git-show-diff
                               '(:context commit :keys ("C-d")))
  (push traceforge-git--show traceforge-git--installed)
  (pcase-dolist (`(,id ,command ,key) traceforge-git--commands)
    (traceforge-actions-register id command (list :context 'diff :keys (list key)))
    (push id traceforge-git--installed))
  (add-hook 'traceforge-git-diff-mode-hook #'traceforge-git--bind-source)
  (traceforge-workbench-register-left traceforge-git--id "Commit" "\ue73e")
  (traceforge-workbench-register-bottom traceforge-git--output-id "Git" "\ue8ab")
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-git--stop)
  (add-hook 'traceforge-workbench-stop-query-functions #'traceforge-git--save-draft)
  (add-hook 'kill-emacs-query-functions #'traceforge-git--save-draft)
  (add-hook 'traceforge-trust-changed-hook #'traceforge-git--trust-changed)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git--session))

(define-minor-mode traceforge-git-mode
  "為目前工作台提供 Commit 視窗。"
  :global t :group 'tools
  (if (not traceforge-git-mode)
      (if (or traceforge-git--stopping (traceforge-git--save-draft))
          (traceforge-git--disable)
        (setq traceforge-git-mode t))
    (unless traceforge-git--installed
      (condition-case err (traceforge-git--enable)
        ((error quit)
         (setq traceforge-git-mode nil)
         (traceforge-git--disable)
         (signal (car err) (cdr err)))))))

(provide 'traceforge-git)
;;; traceforge-git.el ends here
