;;; traceforge-actions.el --- 動作與快捷鍵 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'subr-x)

(defconst traceforge-actions--windows-copy
  '(("ActivateBookmarksToolWindow") ("RunAnything")
    ("CodeCompletion" "M-,") ("SmartTypeCompletion" "M-<")
    ("Git.Fetch" "M-f") ("OpenInlineChatAction" "C-S-g")
    ("Synchronize" "C-M-y" "M-d"))
  "IDEA 與 GoLand 共用的 Windows copy 覆寫，空清單代表解除綁定。")

(defconst traceforge-actions--builtins
  `(("IntelliJ (Windows)" nil nil)
    ("IDEA · Windows copy" (("ActivateGitHubCopilotChatToolWindow" "M-c")
                            ,@traceforge-actions--windows-copy) nil)
    ("GoLand · Windows copy" ,traceforge-actions--windows-copy nil))
  "唯讀方案，每筆依序包含名稱、初始覆寫及個人修改。")

(defconst traceforge-actions--default-profile (car (cadr traceforge-actions--builtins))
  "預設的 IDEA 方案名稱。")
(defvar traceforge-actions--profile traceforge-actions--default-profile
  "目前鍵位方案名稱。")
(defvar traceforge-actions--copies nil "本工作階段內建立的方案。")
(defvar traceforge-actions--registry nil "已註冊動作的識別碼、命令、情境及預設鍵。")
(defvar-local traceforge-actions-edit-source-function nil
  "開啟目前選取的來源。無參數，已處理時回傳非 nil，沒有來源時回傳 nil。")
(defvar traceforge-actions-keymap-hook nil "動作鍵位表更新後執行的無參數函式。")
(defvar traceforge-actions--maps nil "目前方案的各情境鍵位表。")
(defvar-local traceforge-actions--paused nil "目前緩衝區的暫停範圍。keys 只讓出鍵位，t 也停用動作。")
(defvar-local traceforge-actions--tool nil "主模式啟用後指定的工具視窗。")
(defvar-local traceforge-actions--diff nil "目前緩衝區是否套用差異檢視鍵位。")
(defvar-local traceforge-actions--git-changes nil "目前緩衝區是否為 Git Log 變更清單。")
(defvar-local traceforge-actions--commit nil "目前緩衝區是否套用 Commit 鍵位。")
(defvar-local traceforge-actions--editor nil "目前緩衝區是否為編輯區。")
(defvar-local traceforge-actions--global nil "目前緩衝區是否套用全域動作鍵位。")

(defconst traceforge-actions--contexts
  '((editor "Editor Actions" traceforge-actions--editor)
    (commit "Commit" traceforge-actions--commit)
    (diff "Diff Viewer" traceforge-actions--diff)
    (global "Main Menu" traceforge-actions--global))
  "依反查優先順序列出情境、設定分類名稱與鍵位表的啟用變數。")

(defun traceforge-actions-groups ()
  "以反查順序提供情境和設定分類名稱。"
  (mapcar (lambda (group) (cons (car group) (copy-sequence (cadr group))))
          traceforge-actions--contexts))

(defun traceforge-actions--name (name)
  "檢查識別碼或方案 NAME。"
  (unless (and (stringp name) (not (string-blank-p name)))
    (user-error "名稱不可留白"))
  (substring-no-properties name))

(defvar traceforge-actions-build-system-function nil
  "無參數函式，只讀記憶中的建置系統。傳回 maven、gradle 或 nil。")

(defconst traceforge-actions--names
  '(("EditorDuplicate" . "Duplicate Line or Selection")
    ("EditorDeleteLine" . "Delete Line") ("EditorJoinLines" . "Join Lines")
    ("EditorStartNewLine" . "Start New Line") ("EditorStartNewLineBefore" . "Start New Line Before Current")
    ("CommentByLineComment" . "Comment with Line Comment")
    ("SaveAll" . "Save All") ("ShowSettings" . "Settings...")
    ("$Copy" . "Copy") ("$Paste" . "Paste") ("$Cut" . "Cut") ("$SelectAll" . "Select All")
    ("$Undo" . "Undo") ("$Redo" . "Redo") ("CloseContent" . "Close Tab")
    ("NextTab" . "Select Next Tab") ("PreviousTab" . "Select Previous Tab")
    ("Find" . "Find…") ("Replace" . "Replace…")
    ("FindInPath" . "Find in Files…")
    ("ReplaceInPath" . "Replace in Files…")
    ("ActivateFindToolWindow" . "Find")
    ("ActivateCommitToolWindow" . "Commit")
    ("CheckinProject" . "Commit…")
    ("ActivateVersionControlToolWindow" . "Git")
    ("ChangesView.AddUnversioned" . "Add to VCS")
    ("Git.Branches" . "Branches…")
    ("Vcs.Show.Log" . "Show Git Log")
    ("Vcs.ShowTabbedFileHistory" . "Show History")
    ("Vcs.Log.ShowDetailsAction" . "Show Details")
    ("ActivateProblemsViewToolWindow" . "Problems")
    ("ActivateTerminalToolWindow" . "Terminal")
    ("ActivateRunToolWindow" . "Run Tool Window")
    ("RunClass" . "Run Current File")
    ("RerunTests" . "Rerun Tests")
    ("EditSource" . "Jump to Source")
    ("Diff.ShowDiff" . "Show Diff")
    ("NextDiff" . "Next Difference") ("PreviousDiff" . "Previous Difference")
    ("Diff.NextChange" . "Compare Next File") ("Diff.PrevChange" . "Compare Previous File")
    ("Diff.FocusOppositePane" . "Select Opposite Diff Pane")
    ;; IDEA 的動作識別碼使用單一 r 的 Occurence，顯示文字則使用 Occurrence。
    ("PreviousOccurence" . "Previous Occurrence")
    ("NextOccurence" . "Next Occurrence")
    ("FindNext" . "Find Next / Move to Next Occurrence")
    ("FindPrevious" . "Find Previous / Move to Previous Occurrence")
    ("FindWordAtCaret" . "Next Occurrence of the Word at Caret")
    ("ToggleFindInSelection" . "Search in Selection Only")
    ("RecentFiles" . "Recent Files") ("SearchEverywhere" . "Search Everywhere")
    ("GotoClass" . "Go to Class…") ("GotoFile" . "Go to File…")
    ("ShowIntentionActions" . "Show Context Actions")
    ("ReformatCode" . "Reformat Code")
    ("OptimizeImports" . "Optimize Imports")
    ("RenameElement" . "Rename…")
    ("CodeCompletion" . "Basic")
    ("QuickJavaDoc" . "Quick Documentation")
    ("ParameterInfo" . "Parameter Info")
    ("GotoDeclaration" . "Go to Declaration or Usages")
    ("FindUsages" . "Find Usages") ("ShowUsages" . "Show Usages")
    ("GotoImplementation" . "Go to Implementation(s)")
    ("GotoTypeDeclaration" . "Go to Type Declaration")
    ("GotoNextError" . "Next Highlighted Error")
    ("GotoPreviousError" . "Previous Highlighted Error")
    ("ShowErrorDescription" . "Error Description")
    ("GotoSymbol" . "Go to Symbol…") ("GotoAction" . "Find Action…")
    ("ShowTrustProjectDialog" . "Trust Project…")
    ("ExternalSystem.ProjectRefreshAction" . "Sync Changes")
    ("Maven.SyncIncrementally" . "Sync All Maven Projects")
    ("Maven.Reimport" . "Reload All Maven Projects")

    ("HideActiveWindow" . "Hide Active Tool Window")
    ("MainMenuButton.ShowMenu" . "Show Main Menu") ("ActivateProjectToolWindow" . "Project"))
  "已對照的動作名稱，沒有對應項目時顯示識別碼。")

(defun traceforge-actions-name (id)
  "依識別碼 ID 查詢動作名稱，不需先註冊。共用同步動作依目前建置系統命名。"
  (let* ((key (traceforge-actions--name id))
         (name (cdr (assoc key traceforge-actions--names))))
    (when (and (equal key "ExternalSystem.ProjectRefreshAction")
               traceforge-actions-build-system-function)
      (setq name (pcase (funcall traceforge-actions-build-system-function)
                   ('maven "Sync Maven Changes")
                   ('gradle "Sync Gradle Changes")
                   (_ name))))
    (if name (copy-sequence name) key)))

(defconst traceforge-actions-double-shift "<traceforge-double-shift>"
  "工作台連按 Shift 的單一鍵位名稱。")

(defun traceforge-actions--validate-key (key)
  "檢查 KEY 的按鍵語法。"
  (unless (and (stringp key) (not (string-blank-p key)) (key-valid-p key))
    (user-error "無效按鍵 %S" key))
  (when (and (string-search traceforge-actions-double-shift key)
             (not (equal traceforge-actions-double-shift key)))
    (user-error "Double Shift 只能單獨使用")))

(defun traceforge-actions--key-text (stroke)
  "將單次 STROKE 換成 Windows 快捷鍵標籤。"
  ;; Windows 將 Ctrl+Shift+反引號送成 C-~，這裡只換顯示文字。
  (when (equal stroke "C-~") (setq stroke "C-S-`"))
  (let ((modifiers "") (input stroke) (shift "Shift+"))
    (dolist (pair `(("C-" . "Ctrl+") ("M-" . "Alt+") ("S-" . ,shift)))
      (when (string-prefix-p (car pair) stroke)
        (setq modifiers (concat modifiers (cdr pair)) stroke (substring stroke 2))))
    (when (and (= (length stroke) 1) (<= ?A (aref stroke 0) ?Z)
               (not (string-suffix-p shift modifiers))
               (memq 'shift (event-modifiers (aref (kbd input) 0))))
      (setq modifiers (concat modifiers shift)))
    (concat modifiers (traceforge-actions--base-label stroke))))

(defconst traceforge-actions--special-keys
  `((,traceforge-actions-double-shift . "Double Shift")
    ("<mouse-1>" . "Click") ("<mouse-2>" . "Middle-Click") ("<mouse-3>" . "Right Click")
    ("<mouse-4>" . "Button 4 Click") ("<mouse-5>" . "Button 5 Click")
    ("<return>" . "Enter") ("SPC" . "Space") ("<tab>" . "Tab") ("<escape>" . "Escape")
    ("<insert>" . "Insert") ("<delete>" . "Delete") ("<backspace>" . "Backspace")
    ("<left>" . "Left") ("<right>" . "Right") ("<up>" . "Up") ("<down>" . "Down")
    ("<home>" . "Home") ("<end>" . "End") ("<prior>" . "Page Up") ("<next>" . "Page Down")
    ("<kp-divide>" . "NumPad /"))
  "常用按鍵的 Windows 顯示名稱。")

(defun traceforge-actions--base-label (key)
  "取得不含修飾鍵的 KEY 名稱，只移除成對的角括號。"
  (or (cdr (assoc key traceforge-actions--special-keys))
      (upcase (if (and (string-prefix-p "<" key) (string-suffix-p ">" key))
                  (substring key 1 -1)
                key))))

(defun traceforge-actions-key-name (key)
  "將 KEY 的所有按鍵組合顯示為 Windows 名稱。"
  (traceforge-actions--validate-key key)
  (mapconcat #'traceforge-actions--key-text (split-string key " ") ", "))

(defvar traceforge-actions--event-cache nil "只在一次鍵位表重建期間共用已核對的事件向量。")

(defun traceforge-actions--events (key)
  "取得 KEY 對應的唯讀事件向量。"
  (or (and traceforge-actions--event-cache (gethash key traceforge-actions--event-cache))
      (traceforge-actions--parse-events key)))

(defun traceforge-actions--parse-events (key)
  "將 KEY 轉成可比較的事件向量，保留 Escape 與實體輸入鍵。"
  (traceforge-actions--validate-key key)
  (let ((events (vconcat (kbd key))))
    (when (seq-some (lambda (event) (memq event '(27 escape tab return))) events)
      (user-error "保留的實體鍵 %s" key))
    (when traceforge-actions--event-cache (puthash key events traceforge-actions--event-cache))
    events))

(defun traceforge-actions--validated (keys)
  "檢查 KEYS，拒絕重複的事件序列。"
  (unless (proper-list-p keys) (user-error "快捷鍵須為清單"))
  (let ((events (mapcar #'traceforge-actions--events keys)))
    (unless (= (length keys) (length (delete-dups events)))
      (user-error "快捷鍵不可重複")))
  (mapcar #'substring-no-properties keys))

(defun traceforge-actions--action (id)
  "取得 ID 對應的註冊項目。"
  (or (assoc id traceforge-actions--registry)
      (user-error "找不到動作 %s" id)))

(defun traceforge-actions--scheme (name)
  "查詢名為 NAME 的方案，找不到時提示錯誤。"
  (or (assoc name traceforge-actions--builtins)
      (assoc name traceforge-actions--copies)
      (user-error "找不到鍵位方案 %s" name)))

(defun traceforge-actions-profiles ()
  "列出所有鍵位方案名稱。"
  (mapcar (lambda (scheme) (copy-sequence (car scheme)))
          (append traceforge-actions--builtins traceforge-actions--copies)))

(defconst traceforge-actions--yielding
  '("CheckinProject" "ActivateVersionControlToolWindow" "ChangesView.AddUnversioned" "Git.Branches")
  "個人方案和外掛已有的同鍵或前綴可優先於這些動作的預設鍵。")

(defun traceforge-actions--override (id scheme)
  "取得 SCHEME 中 ID 的修改或複製時的覆寫，空綁定也傳回該筆。"
  (or (assoc id (nth 2 scheme)) (assoc id (nth 1 scheme))))

(defun traceforge-actions--occupied-p (action scheme key)
  "在 SCHEME 比對其他已登記動作的原始鍵位，不遞迴解析 ACTION 的預設 KEY。"
  (let ((input (traceforge-actions--events key)))
    (cl-loop for (id _ context defaults) in traceforge-actions--registry
             unless (equal id (car action))
             thereis
             (cl-loop with entry = (traceforge-actions--override id scheme)
                      for other in (if entry (cdr entry) defaults)
                      for events = (traceforge-actions--events other)
                      thereis (if (= (length input) (length events))
                                  (and (or (eq context 'global) (eq context (nth 2 action)))
                                       (equal input events))
                                (if (< (length input) (length events))
                                    (equal input (seq-take events (length input)))
                                  (equal events (seq-take input (length events)))))))))

(defun traceforge-actions--bindings (action scheme)
  "依 SCHEME 解析 ACTION，保留明確的空綁定。"
  (let ((id (car action)) (defaults (nth 3 action)))
    (if-let* ((entry (traceforge-actions--override id scheme)))
        (cdr entry)
      (if (member id traceforge-actions--yielding)
          (seq-remove (lambda (key) (traceforge-actions--occupied-p action scheme key)) defaults)
        defaults))))

(defun traceforge-actions-keys (id)
  "取得動作 ID 在目前方案中的所有按鍵。"
  (mapcar #'copy-sequence
          (traceforge-actions--bindings (traceforge-actions--action id)
                                        (traceforge-actions--scheme traceforge-actions--profile))))

(defun traceforge-actions--allowed-p (action)
  "依目前緩衝區的情境判斷已註冊的 ACTION 是否可用。"
  (if (eq traceforge-actions--paused 'keys)
      (and (not (minibufferp)) (eq (nth 2 action) 'global))
    (or (and (symbol-value (nth 2 (assq (nth 2 action) traceforge-actions--contexts))) t)
        (and traceforge-actions--git-changes
             (traceforge-actions--shared-p 'git-changes (car action) (nth 2 action))))))

(defun traceforge-actions-available-p (id)
  "判斷目前緩衝區能否執行動作 ID，不呼叫命令。未註冊時提示錯誤。"
  (traceforge-actions--allowed-p (traceforge-actions--action id)))

(defun traceforge-actions-execute (id)
  "在目前情境以互動方式執行動作 ID。"
  (let ((action (traceforge-actions--action id)))
    (unless (traceforge-actions--allowed-p action)
      (user-error "目前無法使用動作 %s" id))
    (call-interactively (cadr action))))

(defun traceforge-actions--notify-keymap (receiver)
  "通知 RECEIVER，個別錯誤或中斷不影響其他監聽。"
  (condition-case failure
      (funcall receiver)
    ((error quit) (message "通知動作鍵位變更失敗：%s" (error-message-string failure))))
  nil)

(defun traceforge-actions--install (registry copies profile)
  "先檢查候選 REGISTRY、COPIES 和 PROFILE，再一次更新。"
  (let ((maps (let ((traceforge-actions--registry registry)
                    (traceforge-actions--copies copies))
                (traceforge-actions--build profile))))
    (setq traceforge-actions--registry registry
          traceforge-actions--copies copies
          traceforge-actions--profile profile
          traceforge-actions--maps maps)
    (run-hook-wrapped 'traceforge-actions-keymap-hook #'traceforge-actions--notify-keymap)))

(defun traceforge-actions-register (id command properties)
  "註冊動作 ID 與 COMMAND。PROPERTIES 接受 :keys 與 :context。"
  (setq id (traceforge-actions--name id))
  (when (assoc id traceforge-actions--registry) (user-error "動作已存在 %s" id))
  (unless (commandp command) (user-error "動作 %s 需要互動命令" id))
  (unless (and (proper-list-p properties) (plistp properties))
    (user-error "無效的動作屬性"))
  (let ((context (if (plist-member properties :context) (plist-get properties :context) 'global))
        (keys (traceforge-actions--validated (plist-get properties :keys))))
    (unless (assq context traceforge-actions--contexts) (user-error "未知的動作情境 %s" context))
    (traceforge-actions--install (cons (list id command context keys) traceforge-actions--registry)
                                 traceforge-actions--copies traceforge-actions--profile)))

(defun traceforge-actions-unregister (id)
  "移除 ID 的命令，保留個人方案。"
  (traceforge-actions--action id)
  (traceforge-actions--install (assoc-delete-all id (copy-sequence traceforge-actions--registry))
                               traceforge-actions--copies traceforge-actions--profile))

(defun traceforge-actions-select (name)
  "切換至方案 NAME。"
  (interactive (list (completing-read "鍵位方案 " (traceforge-actions-profiles) nil t)))
  (setq traceforge-actions--maps (traceforge-actions--build (car (traceforge-actions--scheme name)))
        traceforge-actions--profile (copy-sequence name))
  (run-hook-wrapped 'traceforge-actions-keymap-hook #'traceforge-actions--notify-keymap))

(defun traceforge-actions-copy (name)
  "以新名稱 NAME 複製目前的覆寫，並切換至複製品。"
  (interactive "s新鍵位方案 ")
  (setq name (traceforge-actions--name name))
  (when (member name (traceforge-actions-profiles)) (user-error "方案已存在 %s" name))
  (let* ((source (traceforge-actions--scheme traceforge-actions--profile))
         (base (seq-uniq (append (nth 2 source) (nth 1 source))
                         (lambda (a b) (equal (car a) (car b))))))
    (push (list name base nil) traceforge-actions--copies)
    (setq traceforge-actions--profile name)))

(defun traceforge-actions--edit (id replacement)
  "用 REPLACEMENT 取代目前方案內 ID 的個人修改。"
  (traceforge-actions--action id)
  (let* ((name traceforge-actions--profile)
         (current (traceforge-actions--personal))
         (others (assoc-delete-all id (copy-sequence (nth 2 current))))
         (edits (if replacement (cons replacement others) others))
         (next (list name (nth 1 current) edits)))
    (traceforge-actions--replace next)))

(defun traceforge-actions-bind (id keys)
  "替動作 ID 設定 KEYS，空清單表示解除所有按鍵。"
  (traceforge-actions--edit id (cons (traceforge-actions--name id)
                                    (traceforge-actions--validated keys))))

(defun traceforge-actions-reset (id)
  "還原動作 ID 在複製當時的鍵位。"
  (traceforge-actions--edit id nil))

(defun traceforge-actions--entries (scheme)
  "產生 SCHEME 的事件與動作對照，全域動作排在最後。"
  (let (groups)
    (dolist (action traceforge-actions--registry)
      (dolist (key (traceforge-actions--bindings action scheme))
        (push (cons (traceforge-actions--events key) action)
              (alist-get (nth 2 action) groups))))
    (cl-loop for (context) in traceforge-actions--contexts
             append (alist-get context groups))))

(defun traceforge-actions-find (key)
  "依 KEY 反查目前方案的動作識別碼，順序與分類一致。"
  (let ((events (traceforge-actions--events key))
        (scheme (traceforge-actions--scheme traceforge-actions--profile)))
    (cl-loop for (input id) in (traceforge-actions--entries scheme)
             when (equal input events) collect (copy-sequence id))))

(defun traceforge-actions--check (name entries)
  "檢查方案 NAME 的 ENTRIES 是否共用同一鍵或有前綴衝突。"
  (let ((complete (make-hash-table :test #'equal))
        (prefixes (make-hash-table :test #'equal)))
    (pcase-dolist (`(,input ,id ,_ ,context ,_) entries)
      (let ((conflict (or (gethash input prefixes)
                          (alist-get context (gethash input complete)))))
        (dotimes (i (1- (length input)))
          (let ((prefix (seq-take input (1+ i))))
            (setq conflict (or conflict (cdar (gethash prefix complete))))
            (puthash prefix id prefixes)))
        (when conflict
          (user-error "方案 %s 中的 %s 與 %s 快捷鍵衝突：%s"
                      name id conflict (key-description input)))
        (push (cons context id) (gethash input complete))))))

(defun traceforge-actions--bind-if-free (map input command)
  "在 MAP 內僅為未使用的 INPUT 安裝 COMMAND。"
  (let ((existing (lookup-key map input)))
    (when (or (null existing)
              (and (integerp existing) (not (lookup-key map (seq-take input existing)))))
      (define-key map input command))))

(defun traceforge-actions--mouse-down (map input)
  "為 INPUT 的點擊事件攔截 MAP 內的按下事件，避免先彈出選單。"
  (let* ((event (aref input (1- (length input))))
         (base (event-basic-type event)))
    (when (and (symbolp base) (string-match-p "^mouse-[0-9]+$" (symbol-name base)))
      (let ((down (copy-sequence input)))
        (aset down (1- (length down))
              (event-convert-list (append '(down) (event-modifiers event) (list base))))
        (traceforge-actions--bind-if-free map down #'ignore)))))

(defun traceforge-actions--physical (physical fallback)
  "保留實體鍵 PHYSICAL 的原生命令，未單獨設定時使用 FALLBACK。"
  (let ((traceforge-actions--maps nil))
    (or (key-binding physical) (key-binding fallback))))

(defun traceforge-actions--protect (map)
  "在查詢 MAP 時解析實體輸入鍵，讓命令迴圈得知實際命令。"
  (dolist (pair '(([tab] . "TAB") ([return] . "RET")))
    (let ((physical (car pair)) (fallback (kbd (cdr pair))))
      (when (lookup-key map fallback)
        (define-key map physical
                    (list 'menu-item "" nil :filter
                          (lambda (_) (traceforge-actions--physical physical fallback))))))))

(defun traceforge-actions--removed (action scheme)
  "取得 ACTION 在 SCHEME 中需要阻止回落至原生命令的舊按鍵。"
  (let ((known (append (nth 3 action) (cdr (assoc (car action) (nth 1 scheme))))))
    (seq-difference known (traceforge-actions--bindings action scheme) #'equal)))

(defun traceforge-actions--shared-p (scope id context)
  "判斷 SCOPE 是否借用 CONTEXT 的 ID 鍵位，不改變登記情境。"
  (pcase scope
    ('diff (and (eq context 'editor) (member id '("$Copy" "$SelectAll"))))
    ('git-changes (and (eq context 'commit) (equal id "Diff.ShowDiff")))))

(defun traceforge-actions--map (scheme entries scope)
  "以 SCHEME 和 ENTRIES 建立鍵位表，包含 SCOPE 與全域動作。"
  (let ((map (make-sparse-keymap)) inputs shared)
    (pcase-dolist (`(,input ,id ,command ,context ,_) entries)
      (cond
       ((or (eq context scope) (eq context 'global))
        (traceforge-actions--bind-if-free map input command)
        (push input inputs))
       ((traceforge-actions--shared-p scope id context)
        (push (cons input command) shared))))
    ;; 先讓情境和全域動作取得按鍵，再借用仍可用的鍵，最後才封鎖已解除的鍵。
    (dolist (pair shared)
      (traceforge-actions--bind-if-free map (car pair) (cdr pair))
      (push (car pair) inputs))
    (dolist (action traceforge-actions--registry)
      (let* ((context (nth 2 action))
             (use (or (eq context scope) (eq context 'global)
                      (traceforge-actions--shared-p scope (car action) context))))
        (dolist (key (and use (traceforge-actions--removed action scheme)))
          (let ((input (traceforge-actions--events key)))
            (traceforge-actions--bind-if-free map input #'ignore)
            (push input inputs)))))
    (dolist (input inputs) (traceforge-actions--mouse-down map input))
    (traceforge-actions--protect map)
    map))

(defun traceforge-actions--build (profile)
  "檢查所有方案，再建立 PROFILE 對應的鍵位表。"
  (let ((traceforge-actions--event-cache (make-hash-table :test #'equal)) maps)
    (dolist (scheme (append traceforge-actions--builtins traceforge-actions--copies))
      (let ((entries (traceforge-actions--entries scheme)))
        (traceforge-actions--check (car scheme) entries)
        (when (equal profile (car scheme))
          (setq maps
                (cl-loop for (scope _ flag) in traceforge-actions--contexts
                         collect (cons flag (traceforge-actions--map scheme entries scope))))
          ;; 變更清單只借用既有動作，不另設登記情境或設定分類。
          (when (assoc "Diff.ShowDiff" traceforge-actions--registry)
            (push (cons 'traceforge-actions--git-changes (traceforge-actions--map scheme entries 'git-changes))
                  maps)))))
    maps))

(defun traceforge-actions--context ()
  "根據緩衝區用途更新適用的動作情境。"
  (setq traceforge-actions--global (not (or traceforge-actions--paused (minibufferp)))
        traceforge-actions--diff (and traceforge-actions--global (eq traceforge-actions--tool 'diff))
        traceforge-actions--git-changes (and traceforge-actions--global (eq traceforge-actions--tool 'git-changes))
        traceforge-actions--commit (and traceforge-actions--global (eq traceforge-actions--tool 'commit))
        traceforge-actions--editor
        (and traceforge-actions--global (not traceforge-actions--tool)
             (not (derived-mode-p 'special-mode 'dired-mode))
             (or buffer-file-name (derived-mode-p 'text-mode 'prog-mode)))))

(defun traceforge-actions-set-tool (tool)
  "設定主模式後，以 TOOL 指定目前緩衝區的工具情境。nil 恢復自動判斷。"
  (unless (memq tool '(nil commit diff git-changes)) (user-error "未知的工具視窗情境 %s" tool))
  (setq traceforge-actions--tool tool)
  (traceforge-actions--context))

(defun traceforge-actions-close-window ()
  "向目前的 Windows 頂層視窗送出系統關閉要求，沿用原生的儲存與取消流程。"
  (interactive)
  (let ((frame (selected-frame)))
    (when (and (eq (window-system frame) 'w32) (not (frame-parent frame)) (not (minibufferp)))
      (w32-send-sys-command #xf060 frame))))

(defun traceforge-actions--window-key (command)
  "小緩衝區保留原按鍵，其餘情境使用視窗管理命令 COMMAND。"
  (unless (minibufferp) command))

(define-minor-mode traceforge-actions-mode
  "啟用或卸下 TraceForge 的快捷鍵層。"
  :global t :group 'editing
  :keymap (define-keymap "M-<f4>" '(menu-item "" traceforge-actions-close-window
                                   :filter traceforge-actions--window-key))
  (let ((hooks '(after-change-major-mode-hook find-file-hook minibuffer-setup-hook)))
    (if traceforge-actions-mode
        (progn
          (setq traceforge-actions--maps (traceforge-actions--build traceforge-actions--profile))
          (add-to-list 'emulation-mode-map-alists 'traceforge-actions--maps)
          (dolist (hook hooks) (add-hook hook #'traceforge-actions--context))
          (dolist (buf (buffer-list)) (with-current-buffer buf (traceforge-actions--context))))
      (setq emulation-mode-map-alists (remq 'traceforge-actions--maps emulation-mode-map-alists))
      (dolist (hook hooks) (remove-hook hook #'traceforge-actions--context)))))

(defun traceforge-actions-catalog ()
  "列出目前註冊的動作識別碼與情境，不提供可執行的命令。"
  (mapcar (lambda (item) (cons (copy-sequence (car item)) (nth 2 item)))
          traceforge-actions--registry))

(defun traceforge-actions-suspend (paused)
  "依 PAUSED 暫停目前緩衝區的動作。請在設定主模式後使用。
t 停用動作與鍵位，keys 讓出鍵位但仍可按識別碼執行全域動作，nil 恢復。"
  (unless (memq paused '(nil t keys)) (user-error "暫停狀態須為 t、keys 或 nil"))
  (setq traceforge-actions--paused paused)
  (traceforge-actions--context))

(defun traceforge-actions-current ()
  "回傳選用的鍵位方案名稱。"
  (copy-sequence traceforge-actions--profile))

(defun traceforge-actions--personal ()
  "取得目前可編輯的方案，內建方案提示先複製。"
  (or (assoc traceforge-actions--profile traceforge-actions--copies)
      (user-error "請先複製唯讀方案")))

(defun traceforge-actions--replace (next)
  "以 NEXT 取代目前的個人方案。"
  (let ((others (remq (traceforge-actions--personal) traceforge-actions--copies)))
    (traceforge-actions--install traceforge-actions--registry (cons next others) (car next))))

(defun traceforge-actions-rename (name)
  "將選用的個人方案改名為 NAME，保留原來的按鍵。"
  (let ((current (traceforge-actions--personal)))
    (setq name (traceforge-actions--name name))
    (when (member name (traceforge-actions-profiles)) (user-error "方案已存在 %s" name))
    (traceforge-actions--replace (cons name (cdr current)))))

(defun traceforge-actions-revert ()
  "還原個人方案至建立時的全部鍵位。"
  (let ((current (traceforge-actions--personal)))
    (traceforge-actions--replace (list (car current) (cadr current) nil))))

(defun traceforge-actions-delete ()
  "刪除選用的個人方案，回到 IDEA 的內建方案。"
  (traceforge-actions--install traceforge-actions--registry
                               (remq (traceforge-actions--personal) traceforge-actions--copies)
                               traceforge-actions--default-profile))

(defun traceforge-actions--pack (entries)
  "將 ENTRIES 的識別碼和按鍵複製到純資料陣列。"
  (vconcat (mapcar (lambda (entry) (vconcat (mapcar #'substring-no-properties entry)))
                   entries)))

(defun traceforge-actions-snapshot ()
  "匯出選用名稱和所有個人方案，每份包含名稱、初始覆寫、個人修改。"
  (vector (traceforge-actions-current)
          (vconcat
           (cl-loop for (name base edits) in traceforge-actions--copies
                    collect (vector (copy-sequence name)
                                    (traceforge-actions--pack base)
                                    (traceforge-actions--pack edits))))))

(defun traceforge-actions--unique (items reserved)
  "檢查 ITEMS 的首欄不可重複，也不能與 RESERVED 衝突。"
  (let ((seen reserved))
    (dolist (item items)
      (when (member (car item) seen) (user-error "重複名稱 %s" (car item)))
      (push (car item) seen)))
  items)

(defun traceforge-actions--unpack (entries)
  "將 ENTRIES 中每筆動作轉成識別碼與按鍵，保留明確解除。"
  (unless (vectorp entries) (user-error "按鍵覆寫應為陣列"))
  (traceforge-actions--unique
   (cl-loop for entry across entries
            unless (and (vectorp entry) (> (length entry) 0))
            do (user-error "按鍵覆寫缺少動作")
            collect (cons (traceforge-actions--name (aref entry 0))
                          (traceforge-actions--validated (cdr (append entry nil)))))
   nil))

(defun traceforge-actions--unpack-profile (item)
  "檢查 ITEM 的名稱、初始鍵位和修改內容。"
  (unless (and (vectorp item) (= (length item) 3))
    (user-error "鍵位方案需要名稱、初始覆寫與修改"))
  (list (traceforge-actions--name (aref item 0))
        (traceforge-actions--unpack (aref item 1))
        (traceforge-actions--unpack (aref item 2))))

(defun traceforge-actions-restore (state)
  "以 STATE 鍵位快照還原選用名稱和全部個人方案，不改變註冊的命令。"
  (unless (and (vectorp state) (= 2 (length state)) (vectorp (aref state 1)))
    (user-error "鍵位快照需要目前方案和個人方案陣列"))
  (let ((name (traceforge-actions--name (aref state 0)))
        (copies (mapcar #'traceforge-actions--unpack-profile (aref state 1))))
    (traceforge-actions--unique copies (mapcar #'car traceforge-actions--builtins))
    (unless (or (assoc name traceforge-actions--builtins) (assoc name copies))
      (user-error "找不到鍵位方案 %s" name))
    (traceforge-actions--install traceforge-actions--registry copies name)))

(provide 'traceforge-actions)
;;; traceforge-actions.el ends here
