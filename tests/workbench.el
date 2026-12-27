;;; code-mereology-leaf: lisp/sd-leaf-workbench.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-plugins)
(require 'traceforge-workbench)

(defmacro tf-workspace (initial &rest body)
  "在原生視窗建立含兩個同名檔案的專案，INITIAL 決定是否開啟檔案，再執行 BODY。"
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-工作台 " t)))
          (folder (expand-file-name "子目錄" root))
          (first (expand-file-name "檔案.txt" root))
          (other (expand-file-name "檔案.txt" folder))
          (menu-before menu-bar-mode) (top-before tab-bar-mode)
          (make-backup-files nil)
          (create-lockfiles nil))
     (unwind-protect
         (progn
           (make-directory folder)
           (with-temp-file first (insert "甲"))
           (with-temp-file other (insert "乙"))
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-workbench-start root (and ,initial (find-file-noselect first)))
           ,@body)
       (traceforge-workbench-stop)
       (traceforge-actions-mode -1)
       (dolist (path (list first other))
         (when-let* ((buf (get-file-buffer path)))
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))
       (delete-directory root t))))

(defun tf-wb-key (key)
  "執行目前焦點下 KEY 的命令。"
  (let ((command (key-binding (kbd key))))
    (should (commandp command))
    (call-interactively command)))

(defun tf-wb-popup ()
  "保留真正交給原生選單的按鍵映射。"
  (let (map)
    (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (setq map menu) nil)))
      (traceforge-workbench-menu))
    (should (keymapp map))
    map))

(defun tf-wb-entries (menu)
  "照 MENU 順序列出各標籤與對應的命令或子選單內容。"
  (let (items)
    (map-keymap
     (lambda (event entry)
       (let ((value (lookup-key menu (vector event))))
         (push (cons (nth 1 entry) (if (keymapp value) (tf-wb-entries value) value)) items)))
     menu)
    (nreverse items)))

(defun tf-wb-path (menu labels)
  "取得 MENU 中依序符合 LABELS 的原生事件路徑。"
  (let (events)
    (dolist (label labels)
      (let (key)
        (map-keymap (lambda (event item) (when (equal (nth 1 item) label) (setq key event))) menu)
        (push (should key) events)
        (setq menu (lookup-key menu (vector key)))))
    (nreverse events)))

(defun tf-wb-groups ()
  "取得主選單各群組，不執行其中的命令。"
  (tf-wb-entries (tf-wb-popup)))

(defun tf-wb-navigate ()
  "擷取主選單中的 Navigate 群組，未註冊時應完全不存在。"
  (assoc "Navigate" (tf-wb-groups)))

(defun tf-wb-hint (labels)
  "取得 LABELS 所指項目的原生快捷鍵欄。"
  (let* ((menu (tf-wb-popup)) (path (tf-wb-path menu labels)) item)
    (dolist (key (butlast path)) (setq menu (lookup-key menu (vector key))))
    (map-keymap (lambda (event entry) (when (eq event (car (last path))) (setq item entry))) menu)
    (plist-get (nthcdr 3 item) :keys)))

(defconst tf-wb-ctx-id "ShowIntentionActions" "快速修正動作。")
(defconst tf-wb-ctx-title "Show Context Actions" "快速修正顯示文字。")
(defconst tf-wb-ctx-text "甲123456" "來源文字。")
(defvar tf-wb-ctx-menus nil "最近顯示的選單在前。")
(defvar tf-wb-ctx-choice nil "要選取的選單項目。")
(defvar tf-wb-ctx-during nil "在原生選單等待期間呼叫的函式。")
(defvar tf-wb-ctx-calls nil "測試用動作收到的編輯情境。")

(defun tf-wb-ctx-state ()
  "取得目前編輯窗格與選區。"
  (list (selected-window) (current-buffer) (point) (and (use-region-p) (mark))))

(defun tf-wb-ctx-action ()
  "記錄快速修正動作實際收到的情境。"
  (interactive)
  (push (tf-wb-ctx-state) tf-wb-ctx-calls))

(defun tf-wb-ctx-menu (position map)
  "在 POSITION 接收原生選單 MAP，模擬選取或取消。"
  (push (cons position map) tf-wb-ctx-menus)
  (when tf-wb-ctx-during (funcall tf-wb-ctx-during))
  (when tf-wb-ctx-choice (tf-wb-path map (list tf-wb-ctx-choice))))

(defmacro tf-wb-ctx (&rest body)
  "使用隔離的剪貼內容和實際編輯動作執行 BODY。"
  (declare (indent 0))
  `(tf-workspace t
     (require 'traceforge-editing)
     (let ((saved (traceforge-actions-snapshot)) (transient-mark-mode t)
           (select-enable-clipboard nil) (select-enable-primary nil)
           interprogram-cut-function interprogram-paste-function kill-ring kill-ring-yank-pointer
           tf-wb-ctx-choice tf-wb-ctx-during tf-wb-ctx-menus tf-wb-ctx-calls)
       (unwind-protect
           (progn
             (traceforge-editing-mode 1)
             (traceforge-actions-register tf-wb-ctx-id #'tf-wb-ctx-action
                                          '(:context editor :keys ("M-<return>")))
             (goto-char (point-max))
             (insert "123456")
             (goto-char 2)
             (undo-boundary)
             (redisplay t)
             (cl-letf (((symbol-function 'x-popup-menu) #'tf-wb-ctx-menu))
               ,@body))
         (traceforge-actions-restore saved)
         (when (assoc tf-wb-ctx-id (traceforge-actions-catalog))
           (traceforge-actions-unregister tf-wb-ctx-id))
         (traceforge-editing-mode -1)))))

(defun tf-wb-ctx-event (point)
  "取得編輯窗格內 POINT 的右鍵事件。"
  (list 'mouse-3 (posn-at-point point (traceforge-workbench-editor-window))))

(defun tf-wb-ctx-click (point)
  "在目前分頁的 POINT 按右鍵。"
  (should (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu))
  (execute-kbd-macro (vector (tf-wb-ctx-event point))))

(defun tf-wb-ctx-items ()
  "讀取目前選單的完整原生項目。"
  (let (items)
    (map-keymap (lambda (_ entry) (push entry items)) (cdar tf-wb-ctx-menus))
    (nreverse items)))

(ert-deftest tf-workbench-ctx-double ()
  "快速連按右鍵的第二次點擊同樣只開選單。"
  (tf-wb-ctx
    (let* ((event (tf-wb-ctx-event 5))
           (double (list 'double-mouse-3 (event-start event) 2)))
      (execute-kbd-macro (vector event double))
      (should (equal (buffer-string) tf-wb-ctx-text))
      (should (length= tf-wb-ctx-menus 2))
      (should-not kill-ring))))

(ert-deftest tf-workbench-ctx-repeat ()
  "連按兩次右鍵只顯示選單，兩次取消都不刪除或複製文字。"
  (tf-wb-ctx
    (let ((event (tf-wb-ctx-event 5)))
      (execute-kbd-macro (vector event event))
      (should (equal (buffer-string) tf-wb-ctx-text))
      (should (length= tf-wb-ctx-menus 2))
      (should (equal (caar tf-wb-ctx-menus) event))
      (should-not kill-ring)
      (should-not (use-region-p))
      (should (= (point) 5)))))

(ert-deftest tf-workbench-ctx-items ()
  "選單符合已註冊的動作與順序，未註冊時不留下分隔線。"
  (tf-wb-ctx
    (tf-wb-ctx-click 4)
    (let ((items (tf-wb-ctx-items)))
      (should (equal (mapcar #'cadr items) '("Show Context Actions" "--" "Cut" "Copy" "Paste")))
      (should (equal (mapcar (lambda (item) (plist-get (nthcdr 3 item) :keys)) items)
                     '("Alt+Enter" nil "Ctrl+X" "Ctrl+C" "Ctrl+V"))))
    (traceforge-actions-unregister tf-wb-ctx-id)
    (tf-wb-ctx-click 4)
    (should (equal (mapcar #'cadr (tf-wb-ctx-items)) '("Cut" "Copy" "Paste")))))

(ert-deftest tf-workbench-ctx-keys ()
  "快捷鍵提示隨個人方案變動，改綁右鍵本身優先於選單。"
  (tf-wb-ctx
    (traceforge-actions-copy "選單")
    (traceforge-actions-bind tf-wb-ctx-id '("C-k C-j" "M-<return>"))
    (tf-wb-ctx-click 4)
    (should (equal (plist-get (nthcdr 3 (car (tf-wb-ctx-items))) :keys) "Ctrl+K, Ctrl+J"))
    (traceforge-actions-bind tf-wb-ctx-id nil)
    (tf-wb-ctx-click 4)
    (should (equal (plist-get (nthcdr 3 (car (tf-wb-ctx-items))) :keys) ""))
    (traceforge-actions-bind tf-wb-ctx-id '("<mouse-3>"))
    (execute-kbd-macro (vector (tf-wb-ctx-event 5)))
    (should (length= tf-wb-ctx-calls 1))
    (should (length= tf-wb-ctx-menus 2))))

(ert-deftest tf-workbench-ctx-region ()
  "含起點不含終點，內部點擊保留選取方向，外部點擊清除選區。"
  (tf-wb-ctx
    (setq tf-wb-ctx-choice tf-wb-ctx-title)
    (pcase-dolist (`(,at ,mark-at ,click ,target ,kept)
                   '((2 5 3 2 5) (5 2 2 5 2) (2 5 5 5 nil) (5 2 6 6 nil) (2 5 1 1 nil)))
      (goto-char at)
      (push-mark mark-at t t)
      (tf-wb-ctx-click click)
      (should (equal (pop tf-wb-ctx-calls) (list (selected-window) (current-buffer) target kept)))
      (should (equal (buffer-string) tf-wb-ctx-text)))))

(ert-deftest tf-workbench-ctx-blank ()
  "行尾後方空白對應行尾。"
  (tf-wb-ctx
    (let* ((window (selected-window))
           (y (+ (window-tab-line-height window) (window-header-line-height window) 6))
           (pos (posn-at-x-y 300 y window)))
      (should (= (posn-point pos) (point-max)))
      (execute-kbd-macro (vector (list 'mouse-3 pos)))
      (should (length= tf-wb-ctx-menus 1))
      (should (= (point) (point-max))))))

(ert-deftest tf-workbench-ctx-tree ()
  "從專案樹按編輯區右鍵，先聚焦原分頁再交付動作。"
  (tf-wb-ctx
    (let ((event (tf-wb-ctx-event 4)) (editor (selected-window)) (source (current-buffer)))
      (traceforge-workbench-project)
      (should-not (eq editor (selected-window)))
      (should-not (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu))
      (setq tf-wb-ctx-choice tf-wb-ctx-title)
      (execute-kbd-macro (vector event))
      (should (equal (car tf-wb-ctx-calls) (list editor source 4 nil))))))

(ert-deftest tf-workbench-ctx-read-only ()
  "唯讀檔案停用剪下與貼上，仍可複製。"
  (tf-wb-ctx
    (setq buffer-read-only t tf-wb-ctx-choice "Copy")
    (push-mark 5 t t)
    (tf-wb-ctx-click 3)
    (dolist (item (tf-wb-ctx-items))
      (let ((prop (nthcdr 3 item)))
        (should (eq (and (plist-member prop :enable) (null (plist-get prop :enable)))
                    (and (member (cadr item) '("Cut" "Paste")) t)))))
    (should (equal (car kill-ring) "123"))
    (should (equal (buffer-string) tf-wb-ctx-text))))

(ert-deftest tf-workbench-ctx-cut ()
  "剪下選區後可一次復原。"
  (tf-wb-ctx
    (setq tf-wb-ctx-choice "Cut")
    (push-mark 5 t t)
    (tf-wb-ctx-click 3)
    (should (equal (car kill-ring) "123"))
    (should (equal (buffer-string) "甲456"))
    (undo-boundary)
    (tf-wb-key "C-z")
    (should (equal (buffer-string) tf-wb-ctx-text))))

(ert-deftest tf-workbench-ctx-paste ()
  "貼上取代選區後可一次復原。"
  (tf-wb-ctx
    (kill-new "xyz")
    (setq tf-wb-ctx-choice "Paste")
    (push-mark 5 t t)
    (tf-wb-ctx-click 3)
    (should (equal (buffer-string) "甲xyz456"))
    (undo-boundary)
    (tf-wb-key "C-z")
    (should (equal (buffer-string) tf-wb-ctx-text))))

(defun tf-wb-ctx-invoke (event)
  "直接呼叫右鍵命令以檢查 EVENT 的失敗原因。"
  (call-interactively #'traceforge-workbench-context-menu nil (vector event)))

(ert-deftest tf-workbench-ctx-service ()
  "保留動作本身提供的語言服務提示。"
  (tf-wb-ctx
    (setq tf-wb-ctx-choice tf-wb-ctx-title)
    (cl-letf (((symbol-function 'tf-wb-ctx-action)
               (lambda () (interactive) (user-error "語言服務準備中"))))
      (should (string-match-p "語言服務準備中"
                              (error-message-string
                               (should-error (tf-wb-ctx-invoke (tf-wb-ctx-event 3)) :type 'user-error))))
      (should (equal (buffer-string) tf-wb-ctx-text)))))

(ert-deftest tf-workbench-ctx-stale ()
  "選單顯示中若編輯情境變動，拒絕作用在不同位置或檔案。"
  (dolist (change '(text point mark file window))
    (tf-wb-ctx
      (setq tf-wb-ctx-choice tf-wb-ctx-title
            tf-wb-ctx-during
            (lambda ()
              (pcase change
                ('text (save-excursion (insert "異動")))
                ('point (goto-char 4))
                ('mark (push-mark 6 t t))
                ('file (traceforge-workbench-open other))
                ('window (traceforge-workbench-project)))))
      (should (string-match-p "已改變"
                              (error-message-string
                               (should-error (tf-wb-ctx-invoke (tf-wb-ctx-event 3)) :type 'user-error))))
      (should-not tf-wb-ctx-calls))))

(ert-deftest tf-workbench-ctx-lifecycle ()
  "背景開檔、換主模式及重新讀檔持續生效，停止後兩個分頁皆還原。"
  (tf-wb-ctx
    (let ((front (current-buffer)) (back (car (traceforge-workbench-open-background other))))
      (with-current-buffer back
        (should (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu)))
      (fundamental-mode)
      (should (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu))
      (revert-buffer t t)
      (should (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu))
      (traceforge-workbench-stop)
      (dolist (buffer (list front back))
        (with-current-buffer buffer
          (should-not (eq (key-binding [mouse-3]) #'traceforge-workbench-context-menu)))))))

(ert-deftest tf-workbench-ctx-areas ()
  "分頁列、標頭、邊緣及狀態列不開正文選單。"
  (tf-wb-ctx
    (dolist (area '(tab-line header-line left-fringe right-margin mode-line))
      (should-not (eq (key-binding (vector area 'mouse-3)) #'traceforge-workbench-context-menu))
      (tf-wb-ctx-invoke (list 'mouse-3 (list (selected-window) area '(5 . 4) 0))))
    (should-not tf-wb-ctx-menus)
    (should (= (point) 2))))

(ert-deftest tf-workbench-ctx-popup ()
  "一般彈窗關閉後顯示右鍵選單，保留編輯與強制回應模式則攔截。"
  (require 'traceforge-popup)
  (dolist (kind '(ordinary keep response))
    (tf-wb-ctx
      (let ((event (tf-wb-ctx-event 4))
            (frame (traceforge-popup-create "測試" #'ignore #'ignore))
            (map (and (eq kind 'response) (define-keymap "<escape>" #'ignore))))
        (unwind-protect
            (progn
              (traceforge-popup-size frame '(220 . 90))
              (traceforge-popup-show frame map (eq kind 'keep))
              (setq tf-wb-ctx-during (lambda () (should-not (frame-live-p frame))))
              (execute-kbd-macro (vector event))
              (should (length= tf-wb-ctx-menus (if (eq kind 'ordinary) 1 0)))
              (should (eq (not (frame-live-p frame)) (eq kind 'ordinary))))
          (traceforge-popup-close frame))))))

(ert-deftest tf-workbench-ctx-wait ()
  "右鍵中止等待，原事件只交還一次。"
  (require 'traceforge-popup)
  (tf-wb-ctx
    (let* ((event (tf-wb-ctx-event 4)) (unread-command-events (list ?x event)))
      (should (eq 'quit (condition-case nil (traceforge-popup-wait #'always "等待") (quit 'quit))))
      (should (equal unread-command-events (list event)))
      (execute-kbd-macro (vector (pop unread-command-events)))
      (should (length= tf-wb-ctx-menus 1))
      (should-not unread-command-events))))

(ert-deftest tf-workbench-popup-keys ()
  "快捷鍵欄跟隨第一個設定、連續鍵、解綁和還原。"
  (tf-workspace t
    (let ((state (traceforge-actions-snapshot)) (id "ShowUsages")
          (labels '("Edit" "Find Usages" "Show Usages")))
      (unwind-protect
          (progn
            (traceforge-actions-register id #'ignore '(:keys ("C-M-<f7>" "<f9>")))
            (should (equal "Ctrl+Alt+F7" (tf-wb-hint labels)))
            (should (equal "Ctrl+F4" (tf-wb-hint '("File" "Close Tab"))))
            (should (equal "Alt+1" (tf-wb-hint '("View" "Tool Windows" "Project"))))
            (traceforge-actions-copy "選單")
            (traceforge-actions-bind id '("C-k C-j"))
            (should (equal "Ctrl+K, Ctrl+J" (tf-wb-hint labels)))
            (traceforge-actions-bind id nil)
            (should (string-empty-p (or (tf-wb-hint labels) "")))
            (traceforge-actions-reset id)
            (should (equal "Ctrl+Alt+F7" (tf-wb-hint labels))))
        (traceforge-actions-restore state)
        (traceforge-actions-unregister id)))))

(ert-deftest tf-workbench-popup-choice ()
  "重名外掛以各自的事件執行。取消、無效和不完整路徑都不執行。"
  (tf-workspace t
    (let ((ids '("Sample.One" "Sample.Two")) calls)
      (unwind-protect
          (progn
            (dolist (id ids)
              (let ((name id))
                (traceforge-actions-register name (lambda () (interactive) (push name calls)) nil)))
            (cl-letf (((symbol-function 'traceforge-plugins-menu)
                       (lambda () '(("Same" "Sample.One") ("Same" "Sample.Two")))))
              (dolist (choice '(nil missing short long quit second first))
                (cl-letf (((symbol-function 'x-popup-menu)
                           (lambda (_ map)
                             (let* ((prefix (tf-wb-path map '("Tools")))
                                    (tools (lookup-key map (vconcat prefix))) keys)
                               (map-keymap (lambda (key _) (push key keys)) tools)
                               (should (= 2 (length keys)))
                               (pcase choice
                                 ('quit (signal 'quit nil))
                                 ('missing '(unknown))
                                 ('short prefix)
                                 ('long (append prefix keys))
                                 ('second (append prefix (list (car keys))))
                                 ('first (append prefix (last keys))))))))
                  (traceforge-workbench-menu))))
            (should (equal calls ids)))
        (mapc #'traceforge-actions-unregister ids)))))

(ert-deftest tf-workbench-navigate ()
  "只列出已註冊的導覽動作，順序固定，呼叫時沿用動作表。"
  (tf-workspace t
    (let ((back "Back") (forward "Forward") (goto "GotoDeclaration") called)
      (should-not (tf-wb-navigate))
      (unwind-protect
          (progn
            (traceforge-actions-register forward (lambda () (interactive) (setq called t)) nil)
            (should (equal (mapcar #'car (cdr (tf-wb-navigate))) (list forward)))
            (traceforge-actions-register goto #'ignore nil)
            (traceforge-actions-register back #'ignore nil)
            (let ((items (cdr (tf-wb-navigate))))
              (should (equal (mapcar #'car items) (list back forward "Declaration or Usages")))
              (call-interactively (cdr (assoc forward items)))
              (should called)))
        (dolist (id (list goto forward back))
          (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id))))
      (should-not (tf-wb-navigate)))))

(ert-deftest tf-workbench-error-menu ()
  "前後錯誤在歷史和宣告之間，錯誤說明不放在 Navigate。"
  (tf-workspace t
    (let ((state (traceforge-actions-snapshot))
          (ids '("GotoPreviousError" "GotoImplementation" "GotoTypeDeclaration"
                 "GotoDeclaration" "Forward" "Back" "ShowErrorDescription" "GotoNextError"))
          (next '("Navigate" "Next Highlighted Error")))
      (unwind-protect
          (progn
            (dolist (id ids)
              (traceforge-actions-register id #'ignore
                                           (pcase id
                                             ("GotoNextError" '(:keys ("<f2>")))
                                             ("GotoPreviousError" '(:keys ("S-<f2>"))))))
            (should (equal (mapcar #'car (cdr (tf-wb-navigate)))
                           '("Back" "Forward" "Next Highlighted Error" "Previous Highlighted Error"
                             "Declaration or Usages" "Implementation(s)" "Type Declaration")))
            (should (equal "F2" (tf-wb-hint next)))
            (should (equal "Shift+F2" (tf-wb-hint '("Navigate" "Previous Highlighted Error"))))
            (traceforge-actions-copy "錯誤導覽")
            (traceforge-actions-bind "GotoNextError" '("C-<f8>"))
            (should (equal "Ctrl+F8" (tf-wb-hint next)))
            (traceforge-actions-bind "GotoNextError" nil)
            (should (string-empty-p (or (tf-wb-hint next) ""))))
        (traceforge-actions-restore state)
        (mapc #'traceforge-actions-unregister ids))
      (should-not (tf-wb-navigate)))))

(ert-deftest tf-workbench-rename-menu ()
  "註冊後在 Code 後方顯示改名選單，依目前鍵位派送到編輯區。"
  (tf-workspace t
    (let ((id "RenameElement") (code "CodeCompletion") (labels '("Refactor" "Rename…")) called)
      (should-not (assoc (car labels) (tf-wb-groups)))
      (unwind-protect
          (progn
            (traceforge-actions-register code #'ignore nil)
            (traceforge-actions-register id (lambda () (interactive) (setq called (selected-window)))
                                         '(:context editor :keys ("S-<f6>")))
            (should (equal (cadr (member "Code" (mapcar #'car (tf-wb-groups)))) (car labels)))
            (should (equal (tf-wb-hint labels) "Shift+F6"))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu labels))))
              (traceforge-workbench-menu))
            (should (eq called (traceforge-workbench-editor-window))))
        (traceforge-actions-unregister code)
        (traceforge-actions-unregister id))
      (should-not (assoc (car labels) (tf-wb-groups))))))

(ert-deftest tf-workbench-reformat-menu ()
  "格式化與補全依註冊狀態分別顯示，選單沿用自訂鍵位。"
  (tf-workspace t
    (let ((id "ReformatCode") (basic "CodeCompletion") (labels '("Code" "Reformat Code"))
          (saved (traceforge-actions-snapshot)) called)
      (should-not (assoc "Code" (tf-wb-groups)))
      (unwind-protect
          (progn
            (traceforge-actions-register id (lambda () (interactive) (setq called (selected-window)))
                                         '(:context editor :keys ("C-M-l")))
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups)))) '("Reformat Code")))
            (should (equal (tf-wb-hint labels) "Ctrl+Alt+L"))
            (traceforge-actions-register basic #'ignore nil)
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups))))
                           '("Code Completion" "Reformat Code")))
            (traceforge-actions-copy "格式化選單")
            (traceforge-actions-bind id '("C-k C-j"))
            (should (equal (tf-wb-hint labels) "Ctrl+K, Ctrl+J"))
            (traceforge-actions-bind id nil)
            (should (equal (tf-wb-hint labels) ""))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu labels))))
              (traceforge-workbench-menu))
            (should (eq called (traceforge-workbench-editor-window)))
            (traceforge-actions-unregister id)
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups)))) '("Code Completion"))))
        (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id))
        (when (assoc basic (traceforge-actions-catalog)) (traceforge-actions-unregister basic))
        (traceforge-actions-restore saved))
      (should-not (assoc "Code" (tf-wb-groups))))))

(ert-deftest tf-workbench-imports-menu ()
  "整理匯入與補全依註冊狀態分別顯示，選單沿用自訂鍵位。"
  (tf-workspace t
    (let ((id "OptimizeImports") (basic "CodeCompletion") (format-id "ReformatCode") (labels '("Code" "Optimize Imports"))
          (saved (traceforge-actions-snapshot)) called)
      (should-not (assoc "Code" (tf-wb-groups)))
      (unwind-protect
          (progn
            (traceforge-actions-register id (lambda () (interactive) (setq called (selected-window)))
                                         '(:context editor :keys ("C-M-o")))
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups)))) '("Optimize Imports")))
            (should (equal (tf-wb-hint labels) "Ctrl+Alt+O"))
            (traceforge-actions-register basic #'ignore nil)
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups))))
                           '("Code Completion" "Optimize Imports")))
            (traceforge-actions-register format-id #'ignore nil)
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups))))
                           '("Code Completion" "Reformat Code" "Optimize Imports")))
            (traceforge-actions-unregister format-id)
            (traceforge-actions-copy "整理匯入選單")
            (traceforge-actions-bind id '("C-k C-j"))
            (should (equal (tf-wb-hint labels) "Ctrl+K, Ctrl+J"))
            (traceforge-actions-bind id nil)
            (should (equal (tf-wb-hint labels) ""))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu labels))))
              (traceforge-workbench-menu))
            (should (eq called (traceforge-workbench-editor-window)))
            (traceforge-actions-unregister id)
            (should (equal (mapcar #'car (cdr (assoc "Code" (tf-wb-groups)))) '("Code Completion"))))
        (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id))
        (when (assoc format-id (traceforge-actions-catalog)) (traceforge-actions-unregister format-id))
        (when (assoc basic (traceforge-actions-catalog)) (traceforge-actions-unregister basic))
        (traceforge-actions-restore saved))
      (should-not (assoc "Code" (tf-wb-groups))))))

(ert-deftest tf-workbench-completion-menu ()
  "只有已註冊時提供巢狀補全入口，顯示個人方案並派發至目前編輯區。"
  (tf-workspace t
    (let ((id "CodeCompletion") (back "Back") (labels '("Code" "Code Completion" "Basic")) called)
      (should-not (assoc (car labels) (tf-wb-groups)))
      (unwind-protect
          (progn
            (traceforge-actions-register id (lambda () (interactive) (setq called (selected-window)))
                                         '(:context editor :keys ("C-SPC")))
            (traceforge-actions-register back #'ignore nil)
            (should (equal (cadr (member "Navigate" (mapcar #'car (tf-wb-groups)))) (car labels)))
            (should (equal (tf-wb-hint labels) "Alt+,"))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu labels))))
              (traceforge-workbench-menu))
            (should (eq called (traceforge-workbench-editor-window))))
        (traceforge-actions-unregister back)
        (traceforge-actions-unregister id))
      (should-not (assoc (car labels) (tf-wb-groups))))))

(ert-deftest tf-workbench-code-menu ()
  "依註冊狀態建立 Edit、Navigate 群組，選單順序不受註冊順序影響。"
  (tf-workspace t
    (let ((ids '("GotoTypeDeclaration" "ShowUsages" "GotoImplementation")) called)
      (should-not (assoc "Edit" (tf-wb-groups)))
      (unwind-protect
          (progn
            (dolist (id ids)
              (let ((name id))
                (traceforge-actions-register name (lambda () (interactive) (push name called)) nil)))
            (let* ((groups (tf-wb-groups)) (parent (cdr (assoc "Edit" groups)))
                   (edit (cdr (assoc "Find Usages" parent)))
                   (navigate (cdr (assoc "Navigate" groups))))
              (should (equal (seq-take (mapcar #'car groups) 4) '("File" "Edit" "View" "Navigate")))
              (should (equal (mapcar #'car parent) '("Find Usages")))
              (should (equal (mapcar #'car edit) '("Show Usages")))
              (should (equal (mapcar #'car navigate) '("Implementation(s)" "Type Declaration")))
              (mapc #'call-interactively (mapcar #'cdr (append edit navigate)))
              (should (equal called (list (car ids) (nth 2 ids) (cadr ids))))))
        (mapc #'traceforge-actions-unregister ids))
      (should-not (assoc "Edit" (tf-wb-groups)))
      (should-not (tf-wb-navigate)))))

(ert-deftest tf-workbench-layout ()
  "檔案啟動時焦點在中央，左右入口和專案樹可見。"
  (tf-workspace t
    (should (eq window-system 'w32))
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (equal buffer-file-name first))
    (should display-line-numbers)
    (should tab-line-mode)
    (should tab-bar-mode)
    (should (commandp (nth 3 (assq 'main-menu (tab-bar-format-list tab-bar-format)))))
    (should-not tool-bar-mode)
    (should-not menu-bar-mode)
    (should (equal (traceforge-workbench-tabs) (list (current-buffer))))
    (let ((windows (list traceforge-workbench--left traceforge-workbench--project
                         traceforge-workbench--editor traceforge-workbench--right)))
      (should (seq-every-p #'window-live-p windows))
      (should (apply #'< (mapcar (lambda (w) (car (window-pixel-edges w))) windows))))
    (should (string-search "檔案.txt" (format-mode-line mode-line-format)))))

(ert-deftest tf-workbench-focus ()
  "專案樹啟動、切換焦點與收合時保留工具入口。"
  (tf-workspace nil
    (should (eq major-mode 'traceforge-workbench-project-mode))
    (should (derived-mode-p 'special-mode))
    (should (equal (file-truename root) (file-truename default-directory)))
    (tf-wb-key "M-1")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (window-live-p traceforge-workbench--left))
    (should-not (window-live-p traceforge-workbench--project))
    (tf-wb-key "M-1")
    (should (eq (selected-window) traceforge-workbench--project))
    (tf-wb-key "<escape>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (window-live-p traceforge-workbench--project))
    (tf-wb-key "M-1")
    (tf-wb-key "S-<escape>")
    (should-not (window-live-p traceforge-workbench--project))))

(ert-deftest tf-workbench-project ()
  "未展開前不顯示子目錄內容，展開後以 Enter 開檔。"
  (tf-workspace nil
    (goto-char (point-min))
    (should (search-forward "子目錄" nil t))
    (should (= (how-many "檔案.txt" (point-min) (point-max)) 1))
    (tf-wb-key "<right>")
    (should (= (how-many "檔案.txt" (point-min) (point-max)) 2))
    (tf-wb-key "<down>")
    (tf-wb-key "<return>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (equal buffer-file-name other))
    (should (equal (buffer-string) "乙"))))

(ert-deftest tf-workbench-edit-source ()
  "F4 只開啟檔案。其他位置提示無來源，停用後恢復原鍵位。"
  (let ((id "EditSource") (key "<f4>") (hint "目前沒有可開啟的來源"))
    (tf-workspace nil
      (should (eq 'global (cdr (assoc id (traceforge-actions-catalog)))))
      (should (equal (list key) (traceforge-actions-keys id)))
      (tf-wb-key "<down>")
      (let ((tree (buffer-string)) (pos (point)) (origin (selected-window)))
        (tf-wb-key key)
        (should (equal hint (current-message)))
        (should (eq origin (selected-window)))
        (should (equal tree (buffer-string)))
        (should (= pos (point))))
      (tf-wb-key "<right>")
      (tf-wb-key "<down>")
      (message nil)
      (tf-wb-key key)
      (should (eq (selected-window) (traceforge-workbench-editor-window)))
      (should (equal buffer-file-name other))
      (should-not (equal hint (current-message)))
      (let ((pos (point)) (origin (selected-window)))
        (traceforge-actions-execute id)
        (should (equal hint (current-message)))
        (should (eq origin (selected-window)))
        (should (= pos (point))))
      (traceforge-workbench-stop)
      (should-not (assoc id (traceforge-actions-catalog)))
      (should-not (traceforge-actions-find key)))))

(ert-deftest tf-workbench-selected-file ()
  "只讀取有焦點的檔案節點，不開檔，保留過期節點的名稱。"
  (tf-workspace nil
    (should-not (traceforge-workbench-selected-file))
    (tf-wb-key "<down>")
    (should-not (traceforge-workbench-selected-file))
    (tf-wb-key "<right>")
    (tf-wb-key "<down>")
    (let ((before (point)) (tree (buffer-string)) (win (selected-window)))
      (with-temp-buffer
        (let ((path (traceforge-workbench-selected-file)))
          (should (equal path other))
          (aset path 0 ?!)))
      (delete-file other)
      (should (equal other (traceforge-workbench-selected-file)))
      (should (eq win (selected-window)))
      (should (= (point) before))
      (should (equal (buffer-string) tree))
      (should-not (traceforge-workbench-tabs)))
    (tf-wb-key "<down>")
    (should (equal first (traceforge-workbench-selected-file)))
    (tf-wb-key "<escape>")
    (with-current-buffer traceforge-workbench--tree
      (should-not (traceforge-workbench-selected-file)))
    (tf-wb-key "M-1")
    (goto-char (point-max))
    (should-not (traceforge-workbench-selected-file)))
  (should-not (traceforge-workbench-selected-file)))

(ert-deftest tf-workbench-selected-directory ()
  "根、子目錄與兩個同名檔案依自己的節點決定目錄，查詢不開檔或展開。"
  (tf-workspace nil
    (let ((path (traceforge-workbench-selected-directory))
          (sub (file-name-as-directory folder)))
      (should (equal root path))
      (aset path 0 ?!)
      (should (equal root (traceforge-workbench-selected-directory)))
      (tf-wb-key "<down>")
      (let ((position (point)) (tree (buffer-string)) (tabs (traceforge-workbench-tabs))
            (window (selected-window)))
        (should (equal sub (traceforge-workbench-selected-directory)))
        (should (eq window (selected-window)))
        (should (= position (point)))
        (should (equal tree (buffer-string)))
        (should (equal tabs (traceforge-workbench-tabs))))
      (should (= (how-many "檔案.txt" (point-min) (point-max)) 1))
      (tf-wb-key "<right>")
      (tf-wb-key "<down>")
      (should (equal sub (traceforge-workbench-selected-directory)))
      (tf-wb-key "<down>")
      (should (equal root (traceforge-workbench-selected-directory)))
      (should-not (traceforge-workbench-tabs)))))

(ert-deftest tf-workbench-selected-directory-focus ()
  "依有焦點的窗格取得目錄，空白行、編輯區與工作台停用後無選取目錄。"
  (tf-workspace nil
    (tf-wb-key "<down>")
    (with-temp-buffer
      (should (equal (file-name-as-directory folder) (traceforge-workbench-selected-directory))))
    (tf-wb-key "<escape>")
    (with-current-buffer traceforge-workbench--tree
      (should-not (traceforge-workbench-selected-directory)))
    (tf-wb-key "M-1")
    (should (equal (file-name-as-directory folder) (traceforge-workbench-selected-directory)))
    (goto-char (point-max))
    (should-not (traceforge-workbench-selected-directory))
    (tf-wb-key "M-1")
    (should-not (window-live-p traceforge-workbench--project))
    (should-not (traceforge-workbench-selected-directory)))
  (should-not (traceforge-workbench-selected-directory)))

(ert-deftest tf-workbench-selected-directory-stale ()
  "已顯示的節點即使從磁碟消失也保留目錄路徑。"
  (tf-workspace nil
    (tf-wb-key "<down>")
    (delete-file other)
    (delete-directory folder)
    (should (equal (file-name-as-directory folder) (traceforge-workbench-selected-directory)))))

(ert-deftest tf-workbench-tabs ()
  "同名檔案分開管理，重開原檔不重複，左右巡覽後可關閉至空白頁。"
  (tf-workspace t
    (let ((a (current-buffer)))
      (traceforge-workbench-open other)
      (let ((b (current-buffer)))
        (traceforge-workbench-open first)
        (should (eq a (current-buffer)))
        (should (equal (traceforge-workbench-tabs) (list a b)))
        (tf-wb-key "M-<right>")
        (should (eq b (current-buffer)))
        (tf-wb-key "M-<left>")
        (should (eq a (current-buffer)))
        (tf-wb-key "C-<f4>")
        (should-not (buffer-live-p a))
        (should (eq b (current-buffer)))
        (tf-wb-key "C-<f4>")
        (should-not (buffer-live-p b))
        (should-not (traceforge-workbench-tabs))
        (should (eq major-mode 'traceforge-workbench-welcome-mode))
        (should (string-search "Project" (buffer-string)))))))

(defmacro tf-wb-three-files (&rest body)
  "在雙檔專案中另建 THIRD，執行 BODY 後清理新檔的緩衝區。"
  (declare (indent 0))
  `(tf-workspace t
     (let ((third (expand-file-name "丙.txt" root)))
       (with-temp-file third (insert "丙"))
       (unwind-protect (progn ,@body)
         (when-let* ((buffer (get-file-buffer third)))
           (kill-buffer buffer))))))

(defun tf-wb-tab-files ()
  "按分頁列順序列出檔案路徑。"
  (mapcar #'buffer-file-name (traceforge-workbench-tabs)))

(ert-deftest tf-workbench-placement-insert ()
  "從專案樹開檔緊接中央分頁，切換、重開與最近紀錄不改變排列。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (traceforge-workbench-open first)
    (traceforge-workbench-project)
    (should (eq (selected-window) traceforge-workbench--project))
    (traceforge-workbench-open third)
    (should (equal (tf-wb-tab-files) (list first third other)))
    (should (equal (traceforge-workbench-history) (list third first other)))
    (traceforge-workbench-open other)
    (should (equal (tf-wb-tab-files) (list first third other)))
    (should (equal (traceforge-workbench-history) (list other third first)))
    (traceforge-workbench-previous)
    (should (equal buffer-file-name third))
    (traceforge-workbench-next)
    (should (equal buffer-file-name other))))

(ert-deftest tf-workbench-placement-close ()
  "連續開檔後關閉中間分頁，優先選左鄰，沒有左鄰才選右鄰。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (traceforge-workbench-open third)
    (should (equal (tf-wb-tab-files) (list first other third)))
    (traceforge-workbench-open other)
    (traceforge-workbench-close)
    (should (equal (tf-wb-tab-files) (list first third)))
    (should (equal buffer-file-name first))
    (traceforge-workbench-close)
    (should (equal buffer-file-name third))))

(ert-deftest tf-workbench-placement-cancel ()
  "取消關閉已修改的中間分頁或關閉背景分頁時，保留焦點與內容。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (traceforge-workbench-open third)
    (traceforge-workbench-open other)
    (insert "未存")
    (let ((editor (selected-window)) (file (current-buffer)))
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
        (traceforge-workbench-close))
      (should (equal (tf-wb-tab-files) (list first other third)))
      (should (eq (selected-window) editor))
      (should (eq (current-buffer) file))
      (traceforge-workbench-close (get-file-buffer first))
      (should (equal (tf-wb-tab-files) (list other third)))
      (should (eq (selected-window) editor))
      (should (eq (current-buffer) file))
      (should (buffer-modified-p))
      (should (string-prefix-p "未存" (buffer-string))))))

(ert-deftest tf-workbench-placement-detached ()
  "中央顯示非分頁緩衝區時，從專案樹開啟的新分頁加到最後。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (traceforge-workbench-project)
      (traceforge-workbench-open third)
      (should (equal (tf-wb-tab-files) (list first other third))))))

(ert-deftest tf-workbench-placement-killed ()
  "直接刪除目前緩衝區後仍可開檔，不保留失效分頁。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (kill-buffer (current-buffer))
    (traceforge-workbench-project)
    (traceforge-workbench-open third)
    (should (equal (tf-wb-tab-files) (list first third)))
    (should (seq-every-p #'buffer-live-p traceforge-workbench--tabs))))

(ert-deftest tf-workbench-close-cancel ()
  "取消或寫檔失敗時保留內容、焦點與分頁。"
  (tf-workspace t
    (goto-char (point-max))
    (insert "改")
    (let ((editor (selected-window)) (file (current-buffer)))
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
        (traceforge-workbench-close))
      (should (eq editor (selected-window)))
      (should (eq file (current-buffer)))
      (should (buffer-modified-p))
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'save))
                ((symbol-function 'save-buffer) (lambda (&rest _) (error "寫檔失敗"))))
        (should-error (traceforge-workbench-close)))
      (should (eq editor (selected-window)))
      (should (eq file (current-buffer)))
      (should (equal (traceforge-workbench-tabs) (list file)))
      (should (equal (buffer-string) "甲改"))
      (should (buffer-modified-p)))))

(ert-deftest tf-workbench-close-save ()
  "儲存後關閉會寫入正確檔案。"
  (tf-workspace t
    (goto-char (point-max))
    (insert "存")
    (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'save)))
      (traceforge-workbench-close))
    (should-not (traceforge-workbench-tabs))
    (with-temp-buffer
      (insert-file-contents first)
      (should (equal (string-trim-right (buffer-string)) "甲存")))))

(ert-deftest tf-workbench-close-discard ()
  "捨棄非目前分頁的修改不影響原焦點。"
  (tf-workspace t
    (let ((original (current-buffer)))
      (insert "改")
      (traceforge-workbench-open other)
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'discard)))
        (traceforge-workbench-close original))
      (should-not (buffer-live-p original))
      (should (equal buffer-file-name other))
      (with-temp-buffer
        (insert-file-contents first)
        (should (equal (buffer-string) "甲"))))))

(ert-deftest tf-workbench-missing ()
  "目錄或檔案消失時顯示原因，不開啟空白新檔。"
  (tf-workspace t
    (delete-file other)
    (delete-directory folder)
    (should-error (traceforge-workbench-open other) :type 'user-error)
    (should-error (traceforge-workbench--children folder) :type 'user-error)
    (should (equal buffer-file-name first))
    (should (equal (traceforge-workbench-tabs) (list (current-buffer))))))

(ert-deftest tf-workbench-link ()
  "連結目錄不自動列舉，即使其目標為專案內的目錄。"
  (tf-workspace t
    (let ((original (symbol-function 'file-symlink-p)))
      (cl-letf (((symbol-function 'file-symlink-p)
                 (lambda (path)
                   (if (equal (directory-file-name path) folder) root (funcall original path)))))
        (should-error (traceforge-workbench--children folder) :type 'user-error)))
    (should (equal buffer-file-name first))))

(ert-deftest tf-workbench-rollback ()
  "第二個動作註冊失敗時還原版面、模式及已註冊的第一個動作。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (let ((file (get-file-buffer first))
          (register (symbol-function 'traceforge-actions-register))
          (count 0))
      (cl-letf (((symbol-function 'traceforge-actions-register)
                 (lambda (&rest args)
                   (if (= (cl-incf count) 2) (error "註冊中斷") (apply register args)))))
        (should-error (traceforge-workbench-start root file)))
      (should (= count 2))
      (should (one-window-p t))
      (should-not (traceforge-actions-find "M-1"))
      (should (eq menu-before menu-bar-mode))
      (should (eq top-before tab-bar-mode))
      (should (buffer-live-p file)))))

(ert-deftest tf-workbench-rail ()
  "左右入口都只能點擊圖示，不能點擊空白處觸發命令。"
  (tf-workspace t
    (dolist (pair (list (cons traceforge-workbench--left #'traceforge-workbench--project-button)
                        (cons traceforge-workbench--right #'traceforge-workbench--recent)))
      (with-current-buffer (window-buffer (car pair))
        (goto-char (point-min))
        (should (search-forward (if (eq (car pair) traceforge-workbench--left) "\ue8b7" "\ue8a5")))
        (should (eq (key-binding [mouse-1] nil nil (1- (point))) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point)) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point-max)) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point-min)) (cdr pair)))))))

(ert-deftest tf-workbench-unicode-directory ()
  "一般目錄名稱超出系統字碼頁仍可展開。"
  (tf-workspace t
    (let* ((dir (expand-file-name (concat "dir" (string #x1f600)) root))
           (file (expand-file-name "a.txt" dir)))
      (make-directory dir)
      (with-temp-file file (insert "檔案"))
      (should (equal (traceforge-workbench--children dir) (list file))))))

(ert-deftest tf-workbench-junction ()
  "用暫存專案中的 Windows junction 驗證目錄邊界。"
  (tf-workspace t
    (let ((default-directory root)
          (link (expand-file-name (concat "junction" (string #x1f600)) root))
          (pwsh (or (getenv "TRACEFORGE_SHELL") (executable-find "pwsh"))))
      (should (= 0 (call-process pwsh nil nil nil "-NoProfile" "-NonInteractive" "-Command"
                                 (concat "$d=New-Item -ItemType Directory -Path target -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path ('junction'+[char]::ConvertFromUtf32(0x1f600)) -Target $d.FullName -ErrorAction Stop"))))
      (unwind-protect
          (progn
            (should (file-directory-p link))
            (should-error (traceforge-workbench--children link) :type 'user-error))
        (delete-directory link))
      (should (file-directory-p (expand-file-name "target" root)))
      (should (file-exists-p first)))))

(ert-deftest tf-workbench-compact ()
  "窄視窗保留檔案入口與可用編輯區。"
  (tf-workspace t
    (let ((width (frame-width)))
      (unwind-protect
          (progn
            (set-frame-width nil 78)
            (redisplay t)
            (should (window-live-p traceforge-workbench--left))
            (should (window-live-p traceforge-workbench--editor))
            (should (>= (window-body-width traceforge-workbench--editor) 30)))
        (set-frame-width nil width)))))

(ert-deftest tf-workbench-stop ()
  "重複停用仍保留修改並卸下按鍵與額外視窗。"
  (tf-workspace t
    (let ((file (current-buffer)))
      (insert "改")
      (traceforge-workbench-stop)
      (traceforge-workbench-stop)
      (should-not (traceforge-actions-find "M-1"))
      (should (one-window-p t))
      (should (eq menu-before menu-bar-mode))
      (should (eq top-before tab-bar-mode))
      (should (buffer-live-p file))
      (should (buffer-modified-p file))
      (should (equal (with-current-buffer file (buffer-string)) "改甲")))))

(ert-deftest tf-workbench-drive-root ()
  "磁碟機根使用完整路徑命名，建立後可用 Enter 收合和重新展開。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((drive (expand-file-name "/" root))
          (child (file-name-nondirectory (directory-file-name root)))
          (read (symbol-function 'directory-files))
          (calls 0))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (dir &rest args)
                   ;; file-equal-p 會比較存取時間，磁碟機根可能誤判。
                   (if (equal (file-name-as-directory dir) drive)
                       (progn (cl-incf calls) (list root))
                     (apply read dir args)))))
        (traceforge-workbench-start drive nil)
        (should (= calls 1))
        (should (string-search drive (buffer-string)))
        (should (string-search child (buffer-string)))
        (tf-wb-key "<return>")
        (should (= calls 1))
        (should (string-search drive (buffer-string)))
        (should-not (string-search child (buffer-string)))
        (tf-wb-key "<return>")
        (should (= calls 2))
        (should (= 1 (how-many (regexp-quote child) (point-min) (point-max))))
        (should (equal child (traceforge-workbench-display-name root)))
        (should (equal "100%" (traceforge-workbench-display-name (expand-file-name "100%" root))))
        (should (string-search child (buffer-string)))
        (should (equal drive (traceforge-workbench-display-name drive)))
        (should (string-search drive (nth 2 (assq 'project (traceforge-workbench--top)))))))))

(ert-deftest tf-workbench-root-junction ()
  "使用者指定的 junction 根可以顯示內容，有初始檔案時保持編輯焦點。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((default-directory root)
          (link (expand-file-name "root-link" root))
          (pwsh (or (getenv "TRACEFORGE_SHELL") (executable-find "pwsh"))))
      (unwind-protect
          (progn
            (should (= 0 (call-process pwsh nil nil nil "-NoProfile" "-NonInteractive" "-Command"
                                 (concat "$d=Get-ChildItem -Directory | Select-Object -First 1; "
                                         "New-Item -ItemType Junction -Path root-link -Target $d.FullName -ErrorAction Stop; "
                                         "$t=New-Item -ItemType Directory -Path target -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path root-link/other -Target $t.FullName -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path root-link/loop -Target $d.FullName -ErrorAction Stop"))))
            (traceforge-workbench-start link nil)
            (should (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-visit)
            (should-not (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-visit)
            (dolist (name '("other" "loop"))
              (should-error (traceforge-workbench--children (expand-file-name name link))
                            :type 'user-error))
            (should (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-stop)
            (let ((file (find-file-noselect (expand-file-name "檔案.txt" link))))
              (traceforge-workbench-start link file)
              (should (eq file (current-buffer)))
              (should (equal (buffer-string) "乙"))
              (should-not buffer-read-only)
              (traceforge-workbench-stop)
              (kill-buffer file)))
        (dolist (path (list (expand-file-name "other" folder) (expand-file-name "loop" folder) link))
          (when (file-directory-p path) (delete-directory path)))))))

(ert-deftest tf-workbench-root-unreadable ()
  "專案根無法列舉時顯示診斷，開檔仍可用。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (let ((file (get-file-buffer first))
          (read (symbol-function 'directory-files)))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (dir &rest args)
                   (if (equal (file-name-as-directory dir) root) (signal 'file-error '("無權列舉"))
                     (apply read dir args)))))
        (traceforge-workbench-start root nil)
        (should (string-search "無權列舉" (buffer-string)))
        (should-not (string-search "檔案.txt" (buffer-string)))
        (traceforge-workbench-stop)
        (traceforge-workbench-start root file)
        (should (eq file (current-buffer)))
        (with-current-buffer traceforge-workbench--tree
          (should (string-search "無權列舉" (buffer-string)))
          (should-not (string-search "檔案.txt" (buffer-string)))))
      (traceforge-workbench-project)
      (traceforge-workbench-visit)
      (should (string-search "檔案.txt" (buffer-string)))
      (should-not (string-search "無權列舉" (buffer-string))))))

(ert-deftest tf-workbench-window-protection ()
  "工具視窗中的原生命令不能移除編輯區或入口，停用後還原原有參數。"
  (tf-workspace nil
    (let* ((editor traceforge-workbench--editor)
           (left traceforge-workbench--left)
           (right traceforge-workbench--right)
           (project traceforge-workbench--project))
      (execute-kbd-macro (kbd "C-x 1"))
      (should (window-live-p editor))
      (dolist (window (list project left right editor))
        (select-window window)
        (execute-kbd-macro (kbd "q"))
        (should (window-live-p window))
        (should-not (kill-buffer (window-buffer window))))
      (dolist (window (list left right editor))
        (select-window window)
        (execute-kbd-macro (kbd "C-x 0"))
        (should (window-live-p window)))
      (let ((extra (split-window editor nil 'below)))
        (select-window extra)
        (execute-kbd-macro (kbd "C-x 1"))
        (should (seq-every-p #'window-live-p (list editor left right))))
      (traceforge-workbench-focus)
      (tf-wb-key "M-1")
      (tf-wb-key "<escape>")
      (traceforge-workbench-open first)
      (traceforge-workbench-open other)
      (tf-wb-key "M-<left>")
      (should (equal buffer-file-name first))
      (tf-wb-key "C-<f4>")
      (should (equal buffer-file-name other))
      (should (eq editor (selected-window)))
      (traceforge-workbench-stop)
      (should-not (window-parameter (selected-window) 'delete-window)))))

(ert-deftest tf-workbench-parameters ()
  "正常停用和啟動失敗都還原原本視窗參數，並清除所有工具緩衝區。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let* ((editor (selected-window))
           (buffers (buffer-list))
           (original (symbol-function 'traceforge-actions-register)))
      (unwind-protect
          (progn
            (set-window-parameter editor 'delete-window #'identity)
            (set-window-parameter editor 'no-delete-other-windows 'original)
            (dolist (fail '(nil t))
              (cl-letf (((symbol-function 'traceforge-actions-register)
                         (if fail (lambda (&rest _) (error "中斷")) original)))
                (if fail (should-error (traceforge-workbench-start root nil))
                  (traceforge-workbench-start root nil)
                  (traceforge-workbench-stop)))
              (should (eq (window-parameter editor 'delete-window) #'identity))
              (should (eq (window-parameter editor 'no-delete-other-windows) 'original))
              (dolist (name '("*Project*" "*Tools*" "*Files*" "*TraceForge Home*"))
                (should (or (not (get-buffer name)) (memq (get-buffer name) buffers))))))
        (set-window-parameter editor 'delete-window nil)
        (set-window-parameter editor 'no-delete-other-windows nil)))))

(ert-deftest tf-workbench-percent ()
  "專案和檔名的百分號保留字面值。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((dir (expand-file-name "100%" root)))
      (make-directory dir)
      (traceforge-workbench-start dir nil)
      (let ((label (nth 2 (assq 'project (traceforge-workbench--top)))))
        (should (string-search "100% " label)))
      (dolist (name '("a%b.md" "a%-b.md"))
        (let ((path (expand-file-name name dir)))
          (let ((coding-system-for-write 'utf-8-unix)) (with-temp-file path (insert "繁")))
          (traceforge-workbench-open path)
          (let ((status (format-mode-line mode-line-format)))
            (should (string-search (concat " " name " ") status))
            (should (string-search "1:1" status))
            (should (string-search "UTF-8" status)))
          (traceforge-workbench-close))))))

(ert-deftest tf-workbench-eol ()
  "空檔與無換行文字顯示 Windows 的預期換行，明確指定 LF 時尊重原值。"
  (tf-workspace t
    (dolist (content '("" "text" "text\n" "text\r\n"))
      (let* ((path (expand-file-name "eol.txt" root))
             (coding-system-for-write 'no-conversion)
             (lf (equal content "text\n"))
             (label (if lf " LF " " CRLF ")))
        (with-temp-file path (insert content))
        (let ((coding-system-for-write nil))
          (traceforge-workbench-open path)
          (should (string-search label (format-mode-line mode-line-format)))
          (goto-char (point-max))
          (insert "\n")
          (save-buffer)
          (should (string-search label (format-mode-line mode-line-format)))
          (with-temp-buffer
            (insert-file-contents-literally path)
            (should (equal (buffer-string) (concat content (if lf "\n" "\r\n")))))
          (traceforge-workbench-close))))))

(defun tf-workbench-settings-item ()
  "取得實際傳給原生 File 選單的設定入口，不執行動作。"
  (assoc "Settings..." (cdr (assoc "File" (tf-wb-groups)))))

(ert-deftest tf-workbench-settings ()
  "設定動作稍後才註冊時，頂欄與 File 同時出現並能開啟設定。"
  (tf-workspace t
    (let ((calls 0)
          (gear (lambda () (assq 'settings (tab-bar-format-list tab-bar-format)))))
      (should-not (funcall gear))
      (should-not (tf-workbench-settings-item))
      (unwind-protect
          (progn
            (traceforge-actions-register "ShowSettings" (lambda () (interactive) (cl-incf calls))
                                         '(:keys ("C-M-s")))
            (call-interactively (nth 3 (funcall gear)))
            (should (= calls 1))
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ menu) (tf-wb-path menu '("File" "Settings...")))))
              (traceforge-workbench-menu))
            (should (= calls 2)))
        (traceforge-actions-unregister "ShowSettings"))
      (should-not (tf-workbench-settings-item))
      (should-not (funcall gear)))))

(defconst tf-wb-tools '(("Inspect" left "Sample.Inspect") ("Output" right "Sample.Output"))
  "測試用擴充工具入口。")

(defmacro tf-wb-extension (&rest body)
  "建立兩個外掛擁有的緩衝區並執行 BODY。"
  (declare (indent 0))
  `(tf-workspace t
     (let ((inspect (generate-new-buffer "*Inspect*"))
           (output (generate-new-buffer "*Output*")))
       (unwind-protect
           (cl-letf (((symbol-function 'traceforge-plugins-tools) (lambda () tf-wb-tools))
                     ((symbol-function 'traceforge-plugins-menu)
                      (lambda () '(("Inspect Here" "Sample.Inspect")))))
             (with-current-buffer inspect (special-mode))
             (with-current-buffer output (special-mode))
             (traceforge-actions-register
              "Sample.Inspect" (lambda () (interactive) (traceforge-workbench-toggle-tool "Inspect" inspect))
              '(:keys ("C-k C-j")))
             (traceforge-actions-register
              "Sample.Output" (lambda () (interactive) (traceforge-workbench-show-tool "Output" output)) nil)
             ,@body)
         (dolist (id '("Sample.Inspect" "Sample.Output"))
           (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id)))
         (when (buffer-live-p inspect) (kill-buffer inspect))
         (when (buffer-live-p output) (kill-buffer output))))))

(defun tf-wb-rail-command (window label)
  "在 WINDOW 中依提示 LABEL 取得實際的滑鼠命令。"
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char (point-min))
      (when-let* ((match (text-property-search-forward 'help-echo label t)))
        (key-binding [mouse-1] nil nil (prop-match-beginning match))))))

(ert-deftest tf-workbench-plugin-left ()
  "左側入口取代 Project，Alt+1 切回專案樹，重按入口收合。"
  (tf-wb-extension
    (let ((left traceforge-workbench--left))
      (traceforge-workbench-refresh-tools)
      (traceforge-workbench-refresh-tools)
      (should (eq (selected-window) traceforge-workbench--editor))
      (should (tf-wb-rail-command left "Project"))
      (with-current-buffer (window-buffer left)
        (goto-char (point-min))
        (should (text-property-search-forward 'help-echo "Inspect" t))
        (should-not (text-property-search-forward 'help-echo "Inspect" t)))
      (should-not (tf-wb-rail-command traceforge-workbench--right "Inspect"))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (should (eq (current-buffer) inspect))
      (should-not (get-buffer-window traceforge-workbench--tree))
      (should (< (window-pixel-left) (window-pixel-left traceforge-workbench--editor)))
      (tf-wb-key "M-1")
      (should (eq (current-buffer) traceforge-workbench--tree))
      (should-not (get-buffer-window inspect))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (should (eq (selected-window) traceforge-workbench--editor))
      (should-not (get-buffer-window inspect))
      (should (buffer-live-p inspect)))))

(ert-deftest tf-workbench-plugin-right ()
  "右側擴充不影響 Project，收合後焦點回到檔案。"
  (tf-wb-extension
    (traceforge-workbench-refresh-tools)
    (with-current-buffer output (setq-local header-line-format '("Fields")))
    (let ((formats (with-current-buffer output (list mode-line-format header-line-format tab-line-format))))
      (call-interactively (tf-wb-rail-command traceforge-workbench--right "Output"))
      (redisplay t)
      (should (= 0 (window-mode-line-height)))
      (should (> (window-tab-line-height) 0))
      (should (> (window-header-line-height) 0))
      (should (string-search "Output" (format-mode-line (window-parameter nil 'tab-line-format))))
      (tf-wb-key "S-<escape>")
      (should (equal formats (with-current-buffer output
                               (list mode-line-format header-line-format tab-line-format)))))
    (call-interactively (tf-wb-rail-command traceforge-workbench--right "Output"))
    (should (eq (current-buffer) output))
    (should (> (window-pixel-left) (window-pixel-left traceforge-workbench--editor)))
    (should (window-live-p traceforge-workbench--project))
    (traceforge-workbench-show-tool "Output" output)
    (should (eq (current-buffer) output))
    (tf-wb-key "S-<escape>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should-not (get-buffer-window output))
    (should (buffer-live-p output))
    (traceforge-workbench-toggle-tool "Output" output)
    (traceforge-workbench-focus)
    (traceforge-workbench-toggle-tool "Output" output)
    (should (eq (current-buffer) output))
    (traceforge-workbench-toggle-tool "Output" output)
    (should-not (get-buffer-window output))
    (should (eq traceforge-workbench--editor (selected-window)))
    (should (window-live-p traceforge-workbench--project))))

(ert-deftest tf-workbench-plugin-menu ()
  "選單與鍵盤執行同一動作，切換擴充工具時只顯示一個。"
  (tf-wb-extension
    (cl-letf (((symbol-function 'x-popup-menu)
               (lambda (_ menu) (tf-wb-path menu '("Tools" "Inspect Here")))))
      (traceforge-workbench-menu))
    (should (eq (current-buffer) inspect))
    (traceforge-workbench-show-tool "Output" output)
    (should-not (get-buffer-window inspect))
    (should (eq (current-buffer) output))
    (tf-wb-key "C-k C-j")
    (should (eq (current-buffer) inspect))
    (should-not (get-buffer-window output))
    (traceforge-workbench-focus)
    (should (equal buffer-file-name first))))

(ert-deftest tf-workbench-plugin-invalid ()
  "未知工具和無效的內容不會改變畫面。"
  (tf-wb-extension
    (let ((windows (window-list)) (buffers (mapcar #'window-buffer (window-list))))
      (kill-buffer output)
      (should-error (traceforge-workbench-toggle-tool "Unknown" inspect) :type 'user-error)
      (should-error (traceforge-workbench-show-tool "Unknown" inspect) :type 'user-error)
      (should-error (traceforge-workbench-show-tool "Output" output) :type 'user-error)
      (should (equal windows (window-list)))
      (should (equal buffers (mapcar #'window-buffer (window-list)))))))

(ert-deftest tf-workbench-plugin-stop ()
  "工作台停用後保留外掛擁有的緩衝區。"
  (tf-wb-extension
    (traceforge-workbench-show-tool "Output" output)
    (traceforge-workbench-stop)
    (should-not (get-buffer-window output))
    (should (buffer-live-p output))
    (should-not (window-live-p traceforge-workbench--extension))))

(defmacro tf-wb-fields (&rest body)
  "提供兩個獨立輸入欄、編輯視窗及通知紀錄，再執行 BODY。"
  (declare (indent 0))
  `(let* ((query (generate-new-buffer " tf-query"))
          (replacement (generate-new-buffer " tf-replacement"))
          (editor (selected-window))
          (events nil)
          (traceforge-workbench-bar-hook (list (lambda (buffer) (push buffer events)))))
     (unwind-protect
         (progn ,@body)
       (dolist (field (list query replacement))
         (when (buffer-live-p field) (kill-buffer field))))))

(defun tf-wb-check-bar (height)
  "核對分頁及輸入列的邏輯高度 HEIGHT，容許四像素誤差。"
  (redisplay t)
  (let* ((editor (traceforge-workbench-editor-window))
         (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
         (tabs (/ (window-tab-line-height) scale))
         (total (/ (- (window-pixel-top editor) (window-pixel-top) (window-header-line-height)) scale)))
    (should (<= (abs (- tabs 42)) 4))
    (should (zerop (window-tab-line-height editor)))
    (should (<= (abs (- total tabs height)) 4))
    (should (= (window-pixel-left) (window-pixel-left editor)))
    (should (= (window-pixel-width) (window-pixel-width editor)))))

(defconst tf-wb-one-row 44 "單欄高度。")
(defconst tf-wb-two-rows 78 "雙欄合計高度。")

(ert-deftest tf-workbench-bar-layout ()
  "切換欄位數，保留分頁位置、主欄視窗和內容。"
  (tf-workspace t
    (tf-wb-fields
      (should (eq editor (traceforge-workbench-editor-window)))
      ;; 等待第一次重繪套用工作台頂欄高度，再記錄分頁頂點。
      (redisplay t)
      (let ((top (window-pixel-top))
            (bar (traceforge-workbench-show-bar query)))
        (should (eq bar (selected-window)))
        (should (eq query (current-buffer)))
        (insert "Hello")
        (tf-wb-check-bar tf-wb-one-row)
        (should (eq bar (traceforge-workbench-show-bar query replacement)))
        (should (get-buffer-window replacement))
        (tf-wb-check-bar tf-wb-two-rows)
        (should (eq bar (traceforge-workbench-show-bar query)))
        (should-not (get-buffer-window replacement))
        (should (= top (window-pixel-top)))
        (tf-wb-check-bar tf-wb-one-row)
        (traceforge-workbench-hide-bar)
        (redisplay t)
        (should (eq editor (selected-window)))
        (should (> (window-tab-line-height) 0))
        (should-not (window-live-p bar))
        (should (equal (with-current-buffer query (buffer-string)) "Hello"))
        (should-not events)))))

(ert-deftest tf-workbench-bar-change ()
  "原地換欄，原欄位停用後不再影響顯示，最終還原分頁參數。"
  (tf-workspace t
    (tf-wb-fields
      (let ((format '("保留")))
        (set-window-parameter editor 'tab-line-format format)
        (let ((bar (traceforge-workbench-show-bar query)))
          (should (eq bar (traceforge-workbench-show-bar replacement)))
          (should (eq replacement (current-buffer)))
          (kill-buffer query)
          (should (window-live-p bar))
          (traceforge-workbench-hide-bar)
          (should (equal format (window-parameter editor 'tab-line-format))))))))

(ert-deftest tf-workbench-bar-tabs ()
  "使用輸入列實際分頁的回呼切換及關檔，通知只跟隨使用中的檔案。"
  (tf-workspace t
    (tf-wb-fields
      (let ((one (current-buffer)))
        (rename-buffer "百分%檔案" t)
        (traceforge-workbench-open other)
        (let ((two (current-buffer))
              (bar (traceforge-workbench-show-bar query)))
          (redisplay t)
          (let ((tabs (funcall tab-line-tabs-function)))
            (should (string-search "百分%檔案" (alist-get 'name (car tabs))))
            (should-not (assq 'buffer (car tabs)))
            (should (alist-get 'selected (cadr tabs)))
            (funcall (alist-get 'select (car tabs)))
            (should (eq one (window-buffer editor)))
            (should (eq query (window-buffer bar)))
            (funcall (alist-get 'select (car tabs)))
            (funcall (alist-get 'close (cadr tabs)))
            (should-not (buffer-live-p two))
            (should (equal events (list one)))
            (funcall (alist-get 'close (car tabs)))
            (should (equal events (list nil one)))
            (should-not (window-live-p bar))
            (should (eq major-mode 'traceforge-workbench-welcome-mode))))))))

(ert-deftest tf-workbench-bar-close ()
  "取消關檔保持焦點，確認關檔後通知下一份文件。"
  (tf-workspace t
    (tf-wb-fields
      (let ((one (current-buffer)))
        (traceforge-workbench-open other)
        (insert "改")
        (traceforge-workbench-show-bar query)
        (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
          (tf-wb-key "C-<f4>"))
        (should (eq query (current-buffer)))
        (should (buffer-modified-p (window-buffer editor)))
        (should-not events)
        (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'discard)))
          (tf-wb-key "C-<f4>"))
        (should (equal events (list one)))
        (should (eq one (window-buffer editor)))
        (should (get-buffer-window query))))))

(ert-deftest tf-workbench-bar-columns ()
  "既有側欄與之後才建立的側欄都跨越整組編輯區。"
  (tf-wb-extension
    (tf-wb-fields
      (traceforge-workbench-show-tool "Output" output)
      (traceforge-workbench-show-bar query replacement)
      (tf-wb-check-bar tf-wb-two-rows)
      (tf-wb-key "M-1")
      (should (eq (current-buffer) traceforge-workbench--tree))
      (tf-wb-key "M-1")
      (traceforge-workbench-show-tool "Inspect" inspect)
      (should (= (window-pixel-top) (window-pixel-top (get-buffer-window query))))
      (tf-wb-key "M-1")
      (should (= (window-pixel-top) (window-pixel-top (get-buffer-window query))))
      (traceforge-workbench-show-tool "Output" output)
      (should (= (window-pixel-top) (window-pixel-top (get-buffer-window query))))
      (select-window (get-buffer-window query))
      (tf-wb-check-bar tf-wb-two-rows)
      (traceforge-workbench-hide-bar)
      (should (window-live-p traceforge-workbench--project))
      (should (get-buffer-window output)))))

(ert-deftest tf-workbench-bar-resize ()
  "視窗有足夠空間時，增高主視窗不應拉高輸入列。"
  (tf-workspace t
    (tf-wb-fields
      (let ((width (frame-width)) (height (frame-height)))
        (unwind-protect
            (progn
              (traceforge-workbench-show-bar query replacement)
              (set-frame-size nil width (+ height 12))
              (sit-for 0.1)
              (tf-wb-check-bar tf-wb-two-rows))
          (set-frame-size nil width height))))))

(ert-deftest tf-workbench-bar-invalid ()
  "不能占用檔案、已刪除或工作台保留的緩衝區，不能共用欄位。"
  (tf-workspace t
    (tf-wb-fields
      (let ((file (current-buffer)) (bar (traceforge-workbench-show-bar query)))
        (kill-buffer replacement)
        (dolist (bad (list query file replacement traceforge-workbench--tree))
          (should-error (traceforge-workbench-show-bar query bad) :type 'user-error))
        (should-error (traceforge-workbench-show-bar nil) :type 'user-error)
        (should (eq bar (selected-window)))
        (should (eq query (current-buffer)))
        (should (eq file (window-buffer editor)))
        (should-not events)))))

(ert-deftest tf-workbench-bar-no-file ()
  "空白工作區保持原布局。"
  (tf-workspace nil
    (with-temp-buffer
      (let ((before (window-list)))
        (should-error (traceforge-workbench-show-bar (current-buffer)) :type 'user-error)
        (should (equal before (window-list)))))))

(ert-deftest tf-workbench-bar-small ()
  "實際縮至編輯區僅餘一到兩行時，不能再增加第二欄。"
  (tf-workspace t
    (tf-wb-fields
      (let ((bar (traceforge-workbench-show-bar query))
            (width (frame-pixel-width)) (height (frame-pixel-height)))
        (unwind-protect
            (progn
              (redisplay t)
              (set-frame-size nil width
                              (+ (- height (window-body-height editor t))
                                 (* 2 (frame-char-height))) t)
              (sit-for 0.2)
              (tf-wb-check-bar tf-wb-one-row)
              (should-error (traceforge-workbench-show-bar query replacement) :type 'user-error)
              (should (eq (selected-window) bar))
              (should-not (get-buffer-window replacement))
              (tf-wb-check-bar tf-wb-one-row))
          (set-frame-size nil width height t)
          (sit-for 0.2))))))

(ert-deftest tf-workbench-bar-erroneous-hook ()
  "結束通知失敗不能阻止關閉最後一份檔案。"
  (tf-workspace t
    (tf-wb-fields
      (traceforge-workbench-show-bar query)
      (add-hook 'traceforge-workbench-bar-hook (lambda (_) (error "通知錯誤")) 90)
      (traceforge-workbench-close)
      (should-not (traceforge-workbench-tabs))
      (should-not (get-buffer-window query))
      (should (eq major-mode 'traceforge-workbench-welcome-mode)))))

(ert-deftest tf-workbench-bar-kill ()
  "任一輸入欄消失時回到編輯器，保留其他緩衝區。"
  (dolist (primary '(nil t))
    (tf-workspace t
      (tf-wb-fields
        (let ((bar (traceforge-workbench-show-bar query replacement)))
          (kill-buffer (if primary query replacement))
          (redisplay t)
          (should-not (window-live-p bar))
          (should-not (get-buffer-window replacement))
          (should (buffer-live-p (if primary replacement query)))
          (should (eq editor (selected-window)))
          (should (> (window-tab-line-height) 0))
          (should (equal events '(nil))))))))

(ert-deftest tf-workbench-bar-stop ()
  "停用通知內收合或出錯均能還原工作台，欄位留給呼叫端。"
  (tf-workspace t
    (tf-wb-fields
      (traceforge-workbench-show-bar query)
      (add-hook 'traceforge-workbench-bar-hook
                (lambda (_) (traceforge-workbench-hide-bar) (error "通知錯誤")) 90)
      (traceforge-workbench-stop)
      (should (equal events '(nil)))
      (should-not (get-buffer-window query))
      (should (buffer-live-p query))
      (should-not (traceforge-workbench-editor-window)))))

(defconst tf-wb-search-id "SearchEverywhere" "全域搜尋動作。")
(defconst tf-wb-recent-id "RecentFiles" "最近檔案動作。")
(defconst tf-wb-view "View" "工作台顯示選單。")
(defconst tf-wb-recent-label "Recent Files" "最近檔案選單文字。")

(ert-deftest tf-workbench-history-empty ()
  "未開檔時仍有專案根目錄。停用時不再提供根目錄。"
  (tf-workspace nil
    (should (equal (traceforge-workbench-root) root))
    (should-not (traceforge-workbench-history))
    (should-not (traceforge-workbench-history t))
    (traceforge-workbench-stop)
    (should-not (traceforge-workbench-root))))

(ert-deftest tf-workbench-history-tabs ()
  "重複開啟同名檔案與鍵盤切換時，最近使用順序獨立於分頁排列。"
  (tf-workspace t
    (should (equal (traceforge-workbench-history) (list first)))
    (traceforge-workbench-open other)
    (traceforge-workbench-open other)
    (should (equal (traceforge-workbench-history) (list other first)))
    (traceforge-workbench-previous)
    (should (equal (traceforge-workbench-history) (list first other)))
    (should (equal (mapcar #'buffer-file-name (traceforge-workbench-tabs)) (list first other)))
    (should-not (traceforge-workbench-history t))))

(ert-deftest tf-workbench-history-native ()
  "原生分頁點選路徑也必須更新最近紀錄。"
  (tf-workspace t
    (traceforge-workbench-open other)
    (redisplay t)
    (tab-line-select-tab-buffer (get-file-buffer first) (selected-window))
    (redisplay t)
    (should (equal (traceforge-workbench-history) (list first other)))))

(ert-deftest tf-workbench-history-edit ()
  "復原、儲存及關閉不會抹掉編輯紀錄。"
  (tf-workspace t
    (insert "a")
    (undo-boundary)
    (undo-only 1)
    (should-not (buffer-modified-p))
    (should (equal (traceforge-workbench-history t) (list first)))
    (traceforge-workbench-open other)
    (insert "b")
    (save-buffer)
    (traceforge-workbench-close)
    (should (equal (traceforge-workbench-history t) (list first other)))
    (traceforge-workbench-close)
    (should (equal (traceforge-workbench-history) (list first other)))
    (traceforge-workbench-stop)
    (should-not (traceforge-workbench-history t))
    (should-not (traceforge-workbench-history))))

(ert-deftest tf-workbench-history-snapshot ()
  "回傳值不可改動工作台狀態，停用後的編輯不影響下次啟動。"
  (tf-workspace t
    (aset (traceforge-workbench-root) 0 ?X)
    (aset (car (traceforge-workbench-history)) 0 ?X)
    (should (equal (traceforge-workbench-root) root))
    (should (equal (traceforge-workbench-history) (list first)))
    (let ((file (current-buffer)))
      (traceforge-workbench-stop)
      (with-current-buffer file (insert "x"))
      (traceforge-workbench-start root file)
      (should-not (traceforge-workbench-history t)))))

(defun tf-wb-view-item (label)
  "取得 View 選單中的 LABEL 命令。"
  (cdr (assoc label (cdr (assoc tf-wb-view (tf-wb-groups))))))

(ert-deftest tf-workbench-info-view ()
  "View 依序提供已登記的文件、參數與錯誤說明，跟隨方案並執行相符動作。"
  (tf-workspace t
    (let ((doc "Quick Documentation") (args "Parameter Info")
          (state (traceforge-actions-snapshot)) called)
      (should-not (tf-wb-view-item doc))
      (should-not (tf-wb-view-item args))
      (unwind-protect
          (progn
            (traceforge-actions-register "ShowErrorDescription" #'ignore nil)
            (traceforge-actions-register "ParameterInfo" (lambda () (interactive) (push args called))
                                         '(:context editor :keys ("C-p")))
            (traceforge-actions-register "QuickJavaDoc" (lambda () (interactive) (push doc called))
                                         '(:context editor :keys ("C-q" "M-<mouse-2>")))
            (let ((labels (mapcar #'car (cdr (assoc tf-wb-view (tf-wb-groups))))))
              (should (equal (seq-take (member doc labels) 3) (list doc args "Error Description"))))
            (should (equal (tf-wb-hint (list tf-wb-view doc)) "Ctrl+Q"))
            (should (equal (tf-wb-hint (list tf-wb-view args)) "Ctrl+P"))
            (dolist (label (list doc args)) (call-interactively (tf-wb-view-item label)))
            (should (equal called (list args doc)))
            (traceforge-actions-copy "文件")
            (traceforge-actions-bind "QuickJavaDoc" '("C-<f8>"))
            (should (equal (tf-wb-hint (list tf-wb-view doc)) "Ctrl+F8")))
        (traceforge-actions-restore state)
        (dolist (id '("QuickJavaDoc" "ParameterInfo" "ShowErrorDescription"))
          (traceforge-actions-unregister id))))))

(ert-deftest tf-workbench-error-view ()
  "View 只在錯誤說明已登記時列出，位置在最近檔案之前，入口跟隨鍵位方案。"
  (tf-workspace t
    (let ((id "ShowErrorDescription") (label "Error Description")
          (state (traceforge-actions-snapshot)) called)
      (should-not (tf-wb-view-item label))
      (unwind-protect
          (progn
            (traceforge-actions-register tf-wb-recent-id #'ignore nil)
            (traceforge-actions-register id (lambda () (interactive) (setq called t))
                                         '(:context editor :keys ("C-<f1>")))
            (let ((view (mapcar #'car (cdr (assoc tf-wb-view (tf-wb-groups))))))
              (should (equal (cadr (member label view)) tf-wb-recent-label)))
            (call-interactively (tf-wb-view-item label))
            (should called)
            (should (equal (tf-wb-hint (list tf-wb-view label)) "Ctrl+F1"))
            (traceforge-actions-copy "錯誤說明")
            (traceforge-actions-bind id '("C-<f8>"))
            (should (equal (tf-wb-hint (list tf-wb-view label)) "Ctrl+F8"))
            (traceforge-actions-bind id nil)
            (should (string-empty-p (or (tf-wb-hint (list tf-wb-view label)) ""))))
        (traceforge-actions-restore state)
        (traceforge-actions-unregister id)
        (traceforge-actions-unregister tf-wb-recent-id))
      (should-not (tf-wb-view-item label)))))

(ert-deftest tf-workbench-history-search-entry ()
  "搜尋動作註冊後才有頂欄和選單入口，兩者呼叫同一動作。"
  (tf-workspace t
    (let ((entry (lambda () (assq 'search (tab-bar-format-list tab-bar-format))))
          (label "Search Everywhere") (calls 0))
      (should-not (funcall entry))
      (should-not (tf-wb-view-item label))
      (unwind-protect
          (progn
            (traceforge-actions-register tf-wb-search-id (lambda () (interactive) (cl-incf calls)) nil)
            (should (commandp (nth 3 (funcall entry))))
            (call-interactively (nth 3 (funcall entry)))
            (call-interactively (tf-wb-view-item label))
            (should (= calls 2)))
        (traceforge-actions-unregister tf-wb-search-id))
      (should-not (funcall entry))
      (should-not (tf-wb-view-item label)))))

(ert-deftest tf-workbench-history-recent-entry ()
  "選單和右側入口開啟最近檔案，移除動作後回到原開檔清單。"
  (tf-workspace t
    (let ((calls 0) (fallback "Open Files"))
      (should-not (tf-wb-view-item tf-wb-recent-label))
      (should (commandp (tf-wb-view-item fallback)))
      (with-current-buffer (window-buffer traceforge-workbench--right)
        (should (equal (get-text-property 2 'help-echo) fallback)))
      (unwind-protect
          (progn
            (traceforge-actions-register tf-wb-recent-id (lambda () (interactive) (cl-incf calls)) nil)
            (traceforge-workbench-refresh-tools)
            (should (commandp (tf-wb-view-item tf-wb-recent-label)))
            (call-interactively (tf-wb-view-item tf-wb-recent-label))
            (with-current-buffer (window-buffer traceforge-workbench--right)
              (should (equal (get-text-property 2 'help-echo) tf-wb-recent-label))
              (call-interactively (lookup-key (get-text-property 2 'keymap) [mouse-1])))
            (should (= calls 2)))
        (traceforge-actions-unregister tf-wb-recent-id))
      (should-not (tf-wb-view-item tf-wb-recent-label))
      (traceforge-workbench-refresh-tools)
      (traceforge-workbench-open other)
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) (buffer-name (get-file-buffer first)))))
        (call-interactively (tf-wb-view-item fallback))
        (should (equal buffer-file-name first))
        (traceforge-workbench-open other)
        (let ((rail (window-buffer traceforge-workbench--right)))
          (should (equal (get-text-property 2 'help-echo rail) fallback))
          (call-interactively (lookup-key (get-text-property 2 'keymap rail) [mouse-1])))
        (should (equal buffer-file-name first))))))

(ert-deftest tf-workbench-history-style ()
  "只變更外觀不算編輯，之後真正改動文字才列入。"
  (tf-workspace t
    (put-text-property (point-min) (point-max) 'face 'bold)
    (should-not (traceforge-workbench-history t))
    (insert "a")
    (should (equal (traceforge-workbench-history t) (list first)))))

(ert-deftest tf-workbench-history-save-as ()
  "另存為新的文字或程式檔後，立即列出新路徑，繼續編輯時歸入新路徑。"
  (dolist (name '("after.txt" "after.java"))
    (tf-workspace t
      (let ((path (expand-file-name name root)) (file (current-buffer)))
        (unwind-protect
            (progn
              (goto-char (point-max))
              (insert "a\n")
              (write-file path)
              (should (equal (traceforge-workbench-history) (list path first)))
              (should (equal (traceforge-workbench-history t) (list first)))
              (should tab-line-mode)
              (should (string-search name (format-mode-line mode-line-format)))
              (put-text-property (point-min) (point-max) 'face 'bold)
              (should (equal (traceforge-workbench-history t) (list first)))
              (insert "b")
              (should (equal (traceforge-workbench-history t) (list path first))))
          (with-current-buffer file (set-buffer-modified-p nil))
          (traceforge-workbench-close file))))))

(ert-deftest tf-workbench-history-background-tab ()
  "在 Project 緩衝區收到編輯視窗的分頁變更通知，也須採用視窗顯示的檔案。"
  (tf-workspace t
    (traceforge-workbench-open other)
    (let ((editor (selected-window)))
      (traceforge-workbench-project)
      (set-window-buffer editor (get-file-buffer first))
      (traceforge-workbench--tab-changed editor)
      (should (derived-mode-p 'traceforge-workbench-project-mode))
      (should (equal (traceforge-workbench-history) (list first other))))))

(defconst tf-wb-reloads '(reload preserve mode) "重新讀檔或切換主模式。")

(defun tf-wb-reload (kind)
  "在目前分頁執行 KIND 指定的操作。"
  (pcase kind
    ('reload (revert-buffer t t))
    ('preserve (revert-buffer t t t))
    ('mode (emacs-lisp-mode))))

(defun tf-wb-decorated ()
  "核對分頁、狀態列、行號與兩個監聽。"
  (should tab-line-mode)
  (should display-line-numbers)
  (should (equal mode-line-format '((:eval (traceforge-workbench--status)))))
  (should (= 1 (cl-count #'traceforge-workbench--edited after-change-functions)))
  (should (= 1 (cl-count #'traceforge-workbench--tab-changed window-buffer-change-functions))))

(ert-deftest tf-workbench-reload-decoration ()
  "重新讀檔或切換模式後保留工作台，不將磁碟變化記為編輯。"
  (dolist (kind tf-wb-reloads)
    (tf-workspace t
      (unless (eq kind 'mode) (with-temp-file first (insert "新的內容")))
      (tf-wb-reload kind)
      (tf-wb-decorated)
      (should-not (traceforge-workbench-history t))
      (put-text-property 1 2 'face 'bold)
      (should-not (traceforge-workbench-history t))
      (insert "!")
      (should (equal (traceforge-workbench-history t) (list first)))
      (tf-wb-reload kind)
      (tf-wb-decorated)
      (should (equal (traceforge-workbench-history t) (list first))))))

(ert-deftest tf-workbench-reload-notify ()
  "操作完成後只通知一次，輸入列保持焦點。"
  (dolist (kind tf-wb-reloads)
    (tf-workspace t
      (tf-wb-fields
        (let ((file (current-buffer)) (bar (traceforge-workbench-show-bar query)))
          (with-current-buffer file (tf-wb-reload kind))
          (should (equal events (list file)))
          (should (eq bar (selected-window)))
          (should (eq query (current-buffer))))))))

(ert-deftest tf-workbench-reload-background ()
  "背景分頁重讀不影響輸入列、最近順序與中央分頁。"
  (tf-workspace t
    (let ((background (current-buffer)))
      (traceforge-workbench-open other)
      (tf-wb-fields
        (let ((current (current-buffer)) (bar (traceforge-workbench-show-bar query)))
          (with-current-buffer background
            (revert-buffer t t)
            (tf-wb-decorated))
          (should (equal (traceforge-workbench-history) (list other first)))
          (should-not (traceforge-workbench-history t))
          (should (eq bar (selected-window)))
          (should (eq current (window-buffer editor)))
          (should-not events))))))

(ert-deftest tf-workbench-reload-unmanaged ()
  "不接管其他檔案。停止時移除兩個全域監聽。"
  (tf-workspace t
    (let ((file (current-buffer)))
      (with-current-buffer (find-file-noselect other)
        (revert-buffer t t)
        (emacs-lisp-mode)
        (should-not traceforge-workbench--saved)
        (should-not (memq #'traceforge-workbench--edited after-change-functions)))
      (traceforge-workbench-stop)
      (dolist (hook '(after-change-major-mode-hook after-revert-hook))
        (should-not (cl-find-if (lambda (fn)
                                  (and (symbolp fn) (string-prefix-p "traceforge-workbench-" (symbol-name fn))))
                                (default-value hook))))
      (with-current-buffer file
        (emacs-lisp-mode)
        (should-not traceforge-workbench--saved)
        (should-not (memq #'traceforge-workbench--edited after-change-functions))))))

(defconst tf-wb-bottom-id "ActivateFindToolWindow" "測試下方工具的動作。")
(defconst tf-wb-bottom-name "Find" "工具名稱。")
(defconst tf-wb-bottom-icon "\ue721" "查詢圖示。")
(defconst tf-wb-bottom-key "M-3" "測試工具的切換鍵。")
(defconst tf-wb-bottom-height 0.35 "初始高度比例。")

(defmacro tf-wb-bottom (&rest body)
  "建立下方工具的提供者和兩個獨立的面板，執行 BODY。"
  (declare (indent 0))
  `(tf-wb-extension
     (let ((main (generate-new-buffer " tf-main"))
           (preview (generate-new-buffer " tf-preview"))
           (rail traceforge-workbench--left)
           (center (selected-window)))
       (unwind-protect
           (progn
             (dolist (panel (list main preview))
               (with-current-buffer panel
                 (special-mode)
                 (use-local-map (copy-keymap (current-local-map)))
                 (local-set-key [escape] #'traceforge-workbench-focus)
                 (setq-local tab-line-format (list tf-wb-bottom-name))))
             (traceforge-actions-register
              tf-wb-bottom-id (lambda () (interactive) (traceforge-workbench-toggle-bottom tf-wb-bottom-id main preview))
              (list :keys (list tf-wb-bottom-key)))
             ,@body)
         (when (assoc tf-wb-bottom-id (traceforge-actions-catalog))
           (traceforge-actions-unregister tf-wb-bottom-id))
         (dolist (panel (list main preview))
           (when (buffer-live-p panel) (kill-buffer panel)))))))

(defun tf-wb-register-bottom ()
  "提供下方測試工具的入口。"
  (traceforge-workbench-register-bottom tf-wb-bottom-id tf-wb-bottom-name tf-wb-bottom-icon))

(defconst tf-wb-left-id "ActivateCommitToolWindow")
(defconst tf-wb-left-name "Commit")
(defconst tf-wb-left-icon "\ue8fb")
(defconst tf-wb-left-key "M-0")

(defmacro tf-wb-left (&rest body)
  "建立獨立的內建左側工具與擴充工具，執行 BODY。"
  (declare (indent 0))
  `(tf-wb-bottom
     (let ((pane (generate-new-buffer " *Commit*")))
       (unwind-protect
           (progn
             (with-current-buffer pane (special-mode))
             (traceforge-actions-register
              tf-wb-left-id (lambda () (interactive) (traceforge-workbench-toggle-left tf-wb-left-id pane))
              (list :keys (list tf-wb-left-key)))
             ,@body)
         (when (assoc tf-wb-left-id (traceforge-actions-catalog))
           (traceforge-actions-unregister tf-wb-left-id))
         (when (buffer-live-p pane) (kill-buffer pane))))))

(defun tf-wb-register-left ()
  "登記測試入口。"
  (traceforge-workbench-register-left tf-wb-left-id tf-wb-left-name tf-wb-left-icon))

(defun tf-wb-left-face (rail)
  "重畫後核對 RAIL 的圖示位於 Project 與擴充之間，回傳樣式。"
  (redisplay t)
  (with-current-buffer (window-buffer rail)
    (save-excursion
      (goto-char (point-min))
      (should (text-property-search-forward 'help-echo "Project" t))
      (let ((pos (1- (search-forward tf-wb-left-icon))))
        (should (text-property-search-forward 'help-echo "Inspect" t))
        (get-text-property pos 'face)))))

(ert-deftest tf-workbench-left-order ()
  (tf-wb-left
    (tf-wb-register-bottom)
    (dotimes (_ 2) (tf-wb-register-left))
    (let ((tools (traceforge-workbench-tools)))
      (should (equal (mapcar #'car tools) '("Project" "Commit" "Find" "Inspect" "Output")))
      (should (equal tf-wb-left-id (cdadr tools)))
      (aset (caadr tools) 0 ?x)
      (should (assoc tf-wb-left-name (traceforge-workbench-tools))))
    (should-not (tf-wb-rail-command traceforge-workbench--right tf-wb-left-name))
    (should (eq center (selected-window)))))

(ert-deftest tf-workbench-left-invalid ()
  (tf-wb-left
    (dolist (id '("ActivateProjectToolWindow" "Missing"))
      (should-error (traceforge-workbench-register-left id tf-wb-left-name tf-wb-left-icon) :type 'user-error))
    (dolist (name '("" " " "換\n行"))
      (should-error (traceforge-workbench-register-left tf-wb-left-id name tf-wb-left-icon) :type 'user-error))
    (dolist (icon '("" " " "abc"))
      (should-error (traceforge-workbench-register-left tf-wb-left-id tf-wb-left-name icon) :type 'user-error))
    (should-error (traceforge-workbench-show-left tf-wb-left-id pane) :type 'user-error)
    (tf-wb-register-left)
    (should-error (traceforge-workbench-register-left tf-wb-left-id "Changed" tf-wb-left-icon) :type 'user-error)
    (should-error (traceforge-workbench-show-left tf-wb-left-id (current-buffer)) :type 'user-error)
    (kill-buffer pane)
    (should-error (traceforge-workbench-toggle-left tf-wb-left-id pane) :type 'user-error)
    (should (eq center (selected-window)))))

(ert-deftest tf-workbench-left-bottom-id ()
  (tf-wb-left
    (tf-wb-register-left)
    (tf-wb-register-bottom)
    (should-error (traceforge-workbench-register-left tf-wb-bottom-id tf-wb-left-name tf-wb-left-icon)
                  :type 'user-error)
    (should-error (traceforge-workbench-register-bottom tf-wb-left-id tf-wb-bottom-name tf-wb-bottom-icon)
                  :type 'user-error)))

(ert-deftest tf-workbench-left-keys ()
  (tf-wb-left
    (tf-wb-register-left)
    (tf-wb-key tf-wb-left-key)
    (should (eq pane (current-buffer)))
    (should-not (get-buffer-window traceforge-workbench--tree))
    (should (< (window-pixel-left) (window-pixel-left center)))
    (traceforge-workbench-focus)
    (tf-wb-key tf-wb-left-key)
    (should (eq pane (current-buffer)))
    (tf-wb-key tf-wb-left-key)
    (should-not (get-buffer-window pane))
    (should (eq center (selected-window)))
    (tf-wb-key tf-wb-left-key)
    (tf-wb-key "M-1")
    (should (eq (current-buffer) traceforge-workbench--tree))
    (tf-wb-key tf-wb-left-key)
    (tf-wb-key "S-<escape>")
    (should-not (get-buffer-window pane))
    (should (eq center (selected-window)))))

(ert-deftest tf-workbench-left-click ()
  "只登記左側工具，焦點變更時仍須重畫。"
  (tf-wb-left
    (tf-wb-register-left)
    (let ((hidden (tf-wb-left-face rail)))
      (call-interactively (tf-wb-rail-command rail tf-wb-left-name))
      (should (eq pane (current-buffer)))
      (let ((active (tf-wb-left-face rail)))
        (traceforge-workbench-focus)
        (should (= 3 (length (delete-dups (list hidden active (tf-wb-left-face rail)))))))
      (call-interactively (tf-wb-rail-command rail tf-wb-left-name))
      (should-not (get-buffer-window pane))
      (should (equal hidden (tf-wb-left-face rail))))))

(ert-deftest tf-workbench-left-same-name ()
  (tf-wb-left
    (traceforge-workbench-register-left tf-wb-left-id "Inspect" tf-wb-left-icon)
    (should (= 2 (seq-count (lambda (entry) (equal "Inspect" (car entry))) (traceforge-workbench-tools))))
    (tf-wb-key tf-wb-left-key)
    (should (eq pane (current-buffer)))
    (tf-wb-key "C-k C-j")
    (should (eq inspect (current-buffer)))
    (traceforge-workbench-hide-left tf-wb-left-id)
    (should (eq inspect (current-buffer)))
    (call-interactively (tf-wb-rail-command rail "Inspect"))
    (should (eq pane (current-buffer)))
    (traceforge-workbench-show-tool "Output" output)
    (should (eq output (current-buffer)))
    (should-not (get-buffer-window pane))))

(ert-deftest tf-workbench-left-bottom-buffer ()
  (tf-wb-left
    (tf-wb-register-left)
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
    (should-error (traceforge-workbench-show-left tf-wb-left-id preview) :type 'user-error)
    (should (eq (current-buffer) main))
    (traceforge-workbench-show-left tf-wb-left-id pane)
    (should (get-buffer-window main))
    (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id pane nil) :type 'user-error)
    (should (eq (current-buffer) pane))
    (traceforge-workbench-hide-left tf-wb-left-id)
    (should-not (get-buffer-window pane))
    (should (get-buffer-window main))))

(ert-deftest tf-workbench-left-unregister ()
  (tf-wb-left
    (tf-wb-register-left)
    (traceforge-workbench-show-left tf-wb-left-id pane)
    (traceforge-workbench-hide-left tf-wb-bottom-id)
    (should (eq (current-buffer) pane))
    (dotimes (_ 2) (traceforge-workbench-unregister-left tf-wb-left-id))
    (should (buffer-live-p pane))
    (should-not (get-buffer-window pane))
    (should (eq center (selected-window)))
    (should-not (tf-wb-rail-command rail tf-wb-left-name))
    (should-not (assoc tf-wb-left-name (traceforge-workbench-tools)))))

(ert-deftest tf-workbench-left-preserve-focus ()
  (tf-wb-left
    (tf-wb-register-left)
    (tf-wb-register-bottom)
    (dolist (close '(traceforge-workbench-hide-left traceforge-workbench-unregister-left))
      (traceforge-workbench-show-left tf-wb-left-id pane)
      (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
      (funcall close tf-wb-left-id)
      (should-not (get-buffer-window pane))
      (should (eq (current-buffer) main)))))

(ert-deftest tf-workbench-left-reserved ()
  (tf-wb-left
    (tf-wb-register-left)
    (let ((bar (traceforge-workbench-show-bar main))
          (tree (get-buffer-window traceforge-workbench--tree)))
      (dolist (buffer (list main traceforge-workbench--tree))
        (should-error (traceforge-workbench-show-left tf-wb-left-id buffer) :type 'user-error)
        (should (eq (get-buffer-window traceforge-workbench--tree) tree))
        (should (eq (selected-window) bar))
        (should (eq (current-buffer) main)))
      (traceforge-workbench-hide-bar))))

(ert-deftest tf-workbench-left-change ()
  (tf-wb-left
    (tf-wb-register-left)
    (traceforge-workbench-show-left tf-wb-left-id pane)
    (let ((window (selected-window)))
      (traceforge-workbench-toggle-left tf-wb-left-id main)
      (should (eq window (selected-window)))
      (should (eq main (current-buffer)))
      (should (buffer-live-p pane)))))

(ert-deftest tf-workbench-left-stop ()
  (tf-wb-left
    (tf-wb-register-left)
    (traceforge-workbench-show-left tf-wb-left-id pane)
    (traceforge-workbench-stop)
    (should (buffer-live-p pane))
    (should-not (get-buffer-window pane))
    (should-not traceforge-workbench--left-entries)
    (should-error (tf-wb-register-left) :type 'user-error)))

(defmacro tf-wb-on-stop (handlers &rest body)
  "依 HANDLERS 順序登記停用通知，執行 BODY 後移除。"
  (declare (indent 1))
  `(let ((callbacks ,handlers))
     (unwind-protect
         (progn
           (cl-loop for callback in callbacks for depth from 1
                    do (add-hook 'traceforge-workbench-stop-hook callback depth))
           ,@body)
       (dolist (callback callbacks) (remove-hook 'traceforge-workbench-stop-hook callback)))))

(ert-deftest tf-workbench-stop-notify ()
  "通知時內容仍可用，接收端可註銷工具，遞迴與重複停用不重複通知。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
    (let (seen)
      (tf-wb-on-stop
          (list (lambda ()
                  (push (list (eq center (traceforge-workbench-editor-window))
                              (window-live-p (get-buffer-window main))
                              (cdr (assoc tf-wb-bottom-name (traceforge-workbench-tools)))
                              (traceforge-actions-find "M-1")) seen)
                  (when (= 1 (length seen)) (traceforge-workbench-stop))
                  (traceforge-workbench-unregister-bottom tf-wb-bottom-id)))
        (dotimes (_ 2) (traceforge-workbench-stop)))
      (should (equal seen (list (list t t tf-wb-bottom-id '("ActivateProjectToolWindow")))))
      (should-not (traceforge-workbench-editor-window))
      (should-not (get-buffer-window main))
      (should (buffer-live-p main))
      (should (buffer-live-p preview)))))

(defconst tf-wb-stop-error "測試工具拒絕清理" "模擬的停用接收錯誤。")

(defun tf-wb-stop-error ()
  "模擬接收端失敗。"
  (error "%s" tf-wb-stop-error))

(defun tf-wb-stop-quit ()
  "模擬接收端在通知期間取消。"
  (signal 'quit nil))

(ert-deftest tf-workbench-stop-isolation ()
  "回傳非空值、錯誤及取消都不中斷後續通知，記錄兩種錯誤並保留修改。"
  (tf-workspace t
    (let ((file (current-buffer)) (log (messages-buffer)) events)
      (insert "未存")
      (let ((start (with-current-buffer log (point-max))))
        (tf-wb-on-stop
            (list (lambda () (push 'first events) t) #'tf-wb-stop-error #'tf-wb-stop-quit
                  (lambda () (push 'last events)))
          (traceforge-workbench-stop))
        (should (equal events '(last first)))
        (let ((text (with-current-buffer log (buffer-substring-no-properties start (point-max)))))
          (dolist (expected (list "tf-wb-stop-error" tf-wb-stop-error
                                  "tf-wb-stop-quit" (error-message-string '(quit))))
            (should (string-search expected text)))))
      (should-not (traceforge-workbench-editor-window))
      (should (one-window-p t))
      (should (buffer-modified-p file))
      (should (equal "未存甲" (with-current-buffer file (buffer-string)))))))

(ert-deftest tf-workbench-stop-retry ()
  "動作卸下後還原文件失敗，重試可還原版面、保留修改並再次啟動。"
  (tf-workspace t
    (let* ((file (current-buffer)) (failure '(error "測試還原失敗")) (calls 0)
           (queries 0) (traceforge-workbench-stop-query-functions (list (lambda () (cl-incf queries))))
           (id "NextTab") registered)
      (insert "保留")
      (unwind-protect
          (tf-wb-on-stop (list (lambda () (cl-incf calls)))
            (cl-letf (((symbol-function 'traceforge-workbench--restore-file)
                       (lambda (_) (signal (car failure) (cdr failure)))))
              (should (equal failure (should-error (traceforge-workbench-stop)))))
            (should (= 1 calls queries))
            (should-not (traceforge-actions-find "M-1"))
            (traceforge-actions-register id (lambda () (interactive) 'replacement) nil)
            (setq registered t)
            (traceforge-workbench-stop)
            (should (= 2 calls queries))
            (should (assoc id (traceforge-actions-catalog)))
            (should (eq 'replacement (traceforge-actions-execute id)))
            (traceforge-actions-unregister id)
            (setq registered nil)
            (should-not (traceforge-workbench-editor-window))
            (should (one-window-p t))
            (should (eq menu-before menu-bar-mode))
            (should (eq top-before tab-bar-mode))
            (should-not (buffer-local-value 'traceforge-workbench--saved file))
            (should (buffer-modified-p file))
            (should (equal "保留甲" (with-current-buffer file (buffer-string))))
            (traceforge-workbench-start root file)
            (should (eq file (window-buffer (traceforge-workbench-editor-window)))))
        ;; 重試本身失敗時，清除失效的登記，讓測試環境仍能卸下工作台。
        (when (and registered (assoc id (traceforge-actions-catalog)))
          (traceforge-actions-unregister id))
        (setq traceforge-workbench--installed
              (seq-filter (lambda (item) (assoc item (traceforge-actions-catalog)))
                          traceforge-workbench--installed))))))

(ert-deftest tf-workbench-stop-rollback ()
  "啟動版面失敗時仍通知並保留原錯誤，重新啟動後可再通知。"
  (tf-workspace t
    (let ((file (current-buffer)) (failure '(error "測試配置中斷")) seen)
      (traceforge-workbench-stop)
      (tf-wb-on-stop (list (lambda () (push (traceforge-workbench-root) seen)))
        (cl-letf (((symbol-function 'traceforge-workbench--make-tree)
                   (lambda () (signal (car failure) (cdr failure)))))
          (should (equal failure (should-error (traceforge-workbench-start root file)))))
        (should (equal seen (list root)))
        (should-not (traceforge-workbench-editor-window))
        (traceforge-workbench-start root file)
        (traceforge-workbench-stop)
        (should (equal seen (list root root)))))))

(ert-deftest tf-workbench-bottom-registration ()
  "入口依序登記且不重複，回傳的資料可獨立修改。"
  (tf-wb-bottom
    (let ((expected '(("Project" . "ActivateProjectToolWindow")
                      ("Find" . "ActivateFindToolWindow")
                      ("Inspect" . "Sample.Inspect") ("Output" . "Sample.Output"))))
      (should-not (tf-wb-rail-command rail tf-wb-bottom-name))
      (tf-wb-register-bottom)
      (tf-wb-register-bottom)
      (should (equal (traceforge-workbench-tools) expected))
      (let ((tools (traceforge-workbench-tools)))
        (aset (caadr tools) 0 ?!)
        (aset (cdadr tools) 0 ?!)
        (setcdr tools nil))
      (should (equal (traceforge-workbench-tools) expected))
      (should (tf-wb-rail-command rail tf-wb-bottom-name))
      (dotimes (_ 2) (traceforge-workbench-unregister-bottom tf-wb-bottom-id))
      (should-not (tf-wb-rail-command rail tf-wb-bottom-name))
      (should (equal (traceforge-workbench-tools) (cons (car expected) (cddr expected)))))))

(ert-deftest tf-workbench-bottom-invalid-entry ()
  "未登記動作、編輯動作、空白名稱、多字圖示、內容衝突與停用均拒絕。"
  (tf-wb-bottom
    (should-error (traceforge-workbench-register-bottom "NotInstalled" "None" "x") :type 'user-error)
    (unwind-protect
        (progn
          (traceforge-actions-register "OnlyEditor" #'ignore '(:context editor))
          (should-error (traceforge-workbench-register-bottom "OnlyEditor" "Editor" "e") :type 'user-error))
      (traceforge-actions-unregister "OnlyEditor"))
    (dolist (pair '((" " "x") ("A" "") ("A" "xy") ("A" "\n") ("A\nB" "x") (nil "x")))
      (should-error (traceforge-workbench-register-bottom tf-wb-bottom-id (car pair) (cadr pair)) :type 'user-error))
    (tf-wb-register-bottom)
    (should-error (traceforge-workbench-register-bottom tf-wb-bottom-id "Other" "x") :type 'user-error)
    (should (tf-wb-rail-command rail tf-wb-bottom-name))
    (traceforge-workbench-stop)
    (should-error (tf-wb-register-bottom) :type 'user-error)
    (should-not (traceforge-workbench-tools))
    (traceforge-workbench-unregister-bottom tf-wb-bottom-id)))

(defun tf-wb-bottom-face (rail)
  "取得 RAIL 上測試入口的圖示樣式，並核對位置。"
  (redisplay t)
  (with-current-buffer (window-buffer rail)
    (save-excursion
      (goto-char (point-min))
      (let* ((pos (1- (search-forward tf-wb-bottom-icon)))
             (xy (posn-x-y (posn-at-point pos rail))))
        (should (> (cdr xy) (* 0.7 (window-pixel-height rail))))
        (get-text-property pos 'face)))))

(ert-deftest tf-workbench-bottom-rail ()
  "滑鼠可開啟和收合，聚焦、失焦及隱藏使用不同樣式。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let ((hidden (tf-wb-bottom-face rail)))
      (call-interactively (tf-wb-rail-command rail tf-wb-bottom-name))
      (should (eq main (current-buffer)))
      (let ((active (tf-wb-bottom-face rail)))
        (tf-wb-key "<escape>")
        (should (eq center (selected-window)))
        (should (get-buffer-window main))
        (let ((passive (tf-wb-bottom-face rail)))
          (should (= 3 (length (delete-dups (list active passive hidden))))))
        (call-interactively (tf-wb-rail-command rail tf-wb-bottom-name))
        (should-not (get-buffer-window main))
        (should (equal hidden (tf-wb-bottom-face rail)))))))

(ert-deftest tf-workbench-bottom-three-layout ()
  "三窗首次按指定比例分割，重開保留人工調整，右下可獨立收合。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (redisplay t)
    (let* ((window-resize-pixelwise t)
           (left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7))
           (top (get-buffer-window preview))
           (low (get-buffer-window inspect))
           (width (+ (window-pixel-width left) (window-pixel-width top)))
           (height (window-pixel-height left)))
      (redisplay t)
      (should (eq left (selected-window)))
      (should (<= (abs (- (window-pixel-width left) (* width 0.7))) 2))
      (should (<= (abs (- (window-pixel-height top) (* height 0.7))) 2))
      (should (= (window-pixel-left top) (window-pixel-left low)))
      (should (= (window-pixel-width top) (window-pixel-width low)))
      (should (= height (+ (window-pixel-height top) (window-pixel-height low))))
      (dolist (w (list left top low))
        (should (window-dedicated-p w))
        (should (zerop (window-mode-line-height w))))
      (window-resize left -20 t nil t)
      (window-resize top -10 nil nil t)
      (let ((edges (mapcar #'window-pixel-edges (list left top low))))
        (should (eq left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)))
        (should (equal edges (mapcar #'window-pixel-edges (list left top low))))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview nil 0.7)
        (should (equal (car edges) (window-pixel-edges left)))
        (should (eq top (get-buffer-window preview)))
        (should (= height (window-pixel-height top)))
        (should-not (get-buffer-window inspect))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
        (should (equal (car edges) (window-pixel-edges left)))
        (should (eq top (get-buffer-window preview))))
      (traceforge-workbench-show-bottom tf-wb-bottom-id output)
      (should (eq left (get-buffer-window output)))
      (should (= width (window-pixel-width left)))
      (should-not (get-buffer-window preview))
      (should-not (get-buffer-window inspect))
      (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect)
      (should (<= (abs (- (window-pixel-width left) (* width 0.5))) 2)))))

(ert-deftest tf-workbench-bottom-three-replace ()
  "不同工具間重用一組窗格時，依工具比例調整欄寬。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-register-bottom "Sample.Output" "Other" tf-wb-bottom-icon)
    (let* ((left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7))
           (width (+ (window-pixel-width left) (window-pixel-width (get-buffer-window preview)))))
      (traceforge-workbench-show-bottom "Sample.Output" output inspect)
      (should (eq output (current-buffer)))
      (should (<= (abs (- (window-pixel-width left) (* width 0.5))) 2))
      (should-not (get-buffer-window preview))
      (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
      (should (<= (abs (- (window-pixel-width left) (* width 0.7))) 2))
      (should (get-buffer-window inspect))
      (traceforge-workbench-unregister-bottom tf-wb-bottom-id)
      (should-not (get-buffer-window inspect))
      (should (eq center (selected-window))))))

(ert-deftest tf-workbench-bottom-three-invalid ()
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id output)
    (let ((original (window-list)))
      (dolist (args (list (list nil inspect) (list preview main) (list preview preview)
                          (list preview (window-buffer center)) (list nil nil 0.7)
                          (list preview nil 0) (list preview inspect 1) (list preview inspect "0.7")))
        (should-error (apply #'traceforge-workbench-show-bottom tf-wb-bottom-id main args) :type 'user-error)
        (should (equal original (window-list)))
        (should (eq output (current-buffer)))))))

(ert-deftest tf-workbench-bottom-three-focus ()
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (dolist (buffer (list main preview inspect))
      (should (traceforge-workbench-toggle-bottom tf-wb-bottom-id main preview inspect 0.7))
      (select-window (get-buffer-window buffer))
      (should-not (traceforge-workbench-toggle-bottom tf-wb-bottom-id nil))
      (should (eq center (selected-window)))
      (should-not (seq-some #'get-buffer-window (list main preview inspect))))))

(ert-deftest tf-workbench-bottom-three-lifetime ()
  (dolist (index '(0 1 2))
    (tf-wb-bottom
      (tf-wb-register-bottom)
      (let* ((panels (list main preview inspect)) (buffer (nth index panels)))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
        (delete-window (get-buffer-window buffer))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
        (should (seq-every-p #'get-buffer-window panels))
        (select-window (get-buffer-window inspect))
        (kill-buffer buffer)
        (should (eq center (selected-window)))
        (should-not (seq-some #'get-buffer-window (delq buffer panels)))))))

(ert-deftest tf-workbench-bottom-three-failure ()
  "任一新窗格分割失敗均保留原視窗及焦點。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let ((split (symbol-function 'split-window)))
      (dotimes (old 3)
        (when (> old 0) (traceforge-workbench-show-bottom tf-wb-bottom-id output (and (= old 2) preview)))
        (when (= old 2) (select-window (get-buffer-window preview)))
        (dotimes (index (- 3 old))
          (let* ((before (window-list)) (edges (mapcar #'window-pixel-edges before))
                 (buffers (mapcar #'window-buffer before)) (focus (selected-window)) (calls 0))
            (cl-letf (((symbol-function 'split-window)
                       (lambda (&rest args)
                         (if (= (cl-incf calls) (1+ index)) (error "測試分割錯誤") (apply split args)))))
              (should (equal (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7))
                             '(error "測試分割錯誤"))))
            (should (eq focus (selected-window)))
            (should (equal before (window-list)))
            (should (equal edges (mapcar #'window-pixel-edges before)))
            (should (equal buffers (mapcar #'window-buffer before)))))))))

(ert-deftest tf-workbench-bottom-three-width ()
  "初開調整過窄的右欄，之後尊重手動縮窄的主欄。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let* ((window-resize-pixelwise t) (unit (frame-char-width))
           (left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.9))
           (top (get-buffer-window preview)))
      (should (>= (window-pixel-width left) (* 50 unit)))
      (should (= (window-pixel-width top) (* 24 unit)))
      (window-resize left (- (* 45 unit) (window-pixel-width left)) t nil t)
      (let ((before (window-pixel-edges left)))
        (should (< (window-pixel-width left) (* 50 unit)))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.9)
        (should (equal before (window-pixel-edges left)))))))

(ert-deftest tf-workbench-bottom-new-results ()
  "同一工具重查或換分頁時，即使換掉兩份緩衝區也保留手動寬度。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let* ((window-resize-pixelwise t)
           (left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)))
      (window-resize left 70 t nil t)
      (let ((edges (window-pixel-edges left)))
        (traceforge-workbench-show-bottom tf-wb-bottom-id output inspect)
        (should (eq output (current-buffer)))
        (should (get-buffer-window inspect))
        (should (equal edges (window-pixel-edges (get-buffer-window output))))
        (traceforge-workbench-show-bottom tf-wb-bottom-id output inspect preview 0.7)
        (window-resize (get-buffer-window inspect) -10 nil nil t)
        (let ((top (window-pixel-edges (get-buffer-window inspect))))
          (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
          (should (equal edges (window-pixel-edges (get-buffer-window main))))
          (should (equal top (window-pixel-edges (get-buffer-window preview)))))))))

(ert-deftest tf-workbench-bottom-three-resize-failure ()
  "調整比例後才失敗也還原原工具的寬度。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-register-bottom "Sample.Output" "Other" tf-wb-bottom-icon)
    (let* ((resize (symbol-function 'window-resize))
           (left (traceforge-workbench-show-bottom "Sample.Output" output preview))
           (before (window-list)) (edges (mapcar #'window-pixel-edges before)))
      (cl-letf (((symbol-function 'window-resize)
                 (lambda (&rest args)
                   (prog1 (apply resize args)
                     (when (eq left (car args)) (error "測試調整錯誤"))))))
        (should (equal (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7))
                       '(error "測試調整錯誤"))))
      (should (equal before (window-list)))
      (should (equal edges (mapcar #'window-pixel-edges before)))
      (should (eq output (current-buffer)))
      (should-not (traceforge-workbench-toggle-bottom "Sample.Output" output preview))
      (should (eq center (selected-window))))))

(ert-deftest tf-workbench-bottom-three-space ()
  "寬度或高度不足時可據錯誤類型退回較少窗格。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let ((width (frame-pixel-width)) (height (frame-pixel-height)))
      (unwind-protect
          (progn
            (set-frame-size nil 70 40)
            (sit-for 0.2)
            (traceforge-workbench-show-bottom tf-wb-bottom-id output)
            (let ((err (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview nil 0.7)
                                     :type 'traceforge-workbench-space)))
              (should (memq 'user-error (get (car err) 'error-conditions)))
              (should (equal (error-message-string err) "視窗空間不足，請先放大視窗")))
            (should (eq output (current-buffer)))
            (traceforge-workbench-hide-bottom tf-wb-bottom-id)
            (set-frame-size nil 160 20)
            (sit-for 0.2)
            (traceforge-workbench-show-bottom tf-wb-bottom-id main preview nil 0.7)
            (let ((before (window-list)))
              (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview inspect 0.7)
                            :type 'traceforge-workbench-space)
              (should (equal before (window-list)))
              (should (eq main (current-buffer)))))
        (set-frame-size nil width height t)
        (sit-for 0.2)))))

(ert-deftest tf-workbench-bottom-layout ()
  "下方工具橫跨整個主區，兩欄等寬，保留提供者的分頁列並隱藏底列。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (redisplay t)
    (let* ((area (window-pixel-edges (window-main-window)))
           (height (- (nth 3 area) (nth 1 area)))
           (left (traceforge-workbench-show-bottom tf-wb-bottom-id main preview))
           (right (get-buffer-window preview)))
      (redisplay t)
      (should (eq left (selected-window)))
      (should (eq main (window-buffer left)))
      (should (= (car area) (window-pixel-left left)))
      (should (= (nth 2 area) (nth 2 (window-pixel-edges right))))
      (should (= (nth 3 area) (nth 3 (window-pixel-edges left))))
      (should (<= (abs (- (window-pixel-width left) (window-pixel-width right))) 2))
      (should (< (abs (- (/ (float (window-pixel-height left)) height) tf-wb-bottom-height)) 0.02))
      (dolist (panel (list left right))
        (should (zerop (window-mode-line-height panel)))
        (should (> (window-tab-line-height panel) 0)))
      (should (equal (traceforge-workbench-tabs) (list (window-buffer center))))
      (traceforge-workbench-hide-bottom tf-wb-bottom-id)
      (should (equal area (window-pixel-edges (window-main-window)))))))

(ert-deftest tf-workbench-bottom-toggle ()
  "從其他區域按快捷鍵聚焦，從任一欄切換或收合則回編輯區。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (tf-wb-key tf-wb-bottom-key)
    (tf-wb-key "<escape>")
    (tf-wb-key tf-wb-bottom-key)
    (should (eq (current-buffer) main))
    (select-window (get-buffer-window preview))
    (should-not (traceforge-workbench-toggle-bottom tf-wb-bottom-id inspect))
    (should (eq (selected-window) center))
    (dolist (panel (list main preview))
      (tf-wb-key tf-wb-bottom-key)
      (select-window (get-buffer-window panel))
      (tf-wb-key "S-<escape>")
      (should (eq center (selected-window)))
      (should-not (get-buffer-window main))
      (should-not (get-buffer-window preview))
      (should (tf-wb-rail-command rail tf-wb-bottom-name)))))

(defun tf-wb-bottom-above (panel tool)
  "確認 PANEL 到 TOOL 上緣為止。"
  (should (= (nth 3 (window-pixel-edges panel)) (window-pixel-top tool))))

(ert-deftest tf-workbench-bottom-first ()
  "收合 Project，先開下方再開輸入列，後開的左右工具不佔到下方區域。"
  (tf-wb-bottom
    (tf-wb-fields
      (tf-wb-register-bottom)
      (tf-wb-key "M-1")
      (tf-wb-key "M-1")
      (let ((bottom (traceforge-workbench-show-bottom tf-wb-bottom-id main)))
        (traceforge-workbench-show-bar query replacement)
        (tf-wb-key "M-1")
        (tf-wb-bottom-above (selected-window) bottom)
        (traceforge-workbench-show-tool "Inspect" inspect)
        (tf-wb-bottom-above (selected-window) bottom)
        (tf-wb-key "M-1")
        (traceforge-workbench-show-tool "Output" output)
        (tf-wb-bottom-above (selected-window) bottom)
        (tf-wb-bottom-above traceforge-workbench--project bottom)
        (select-window (get-buffer-window query))
        (tf-wb-check-bar tf-wb-two-rows)
        (should (= (window-pixel-width bottom) (window-pixel-width (window-main-window))))
        (traceforge-workbench-hide-bar)
        (should (window-live-p bottom))))))

(ert-deftest tf-workbench-bottom-after-bar ()
  "先開輸入列與兩側工具，再顯示下方，重開 Project 後仍然只在上方。"
  (tf-wb-bottom
    (tf-wb-fields
      (tf-wb-register-bottom)
      (traceforge-workbench-show-tool "Output" output)
      (traceforge-workbench-show-bar query replacement)
      (let ((bottom (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)))
        (tf-wb-bottom-above (get-buffer-window output) bottom)
        (tf-wb-key "M-1")
        (tf-wb-key "M-1")
        (tf-wb-key "M-1")
        (tf-wb-bottom-above (selected-window) bottom)
        (select-window (get-buffer-window query))
        (tf-wb-check-bar tf-wb-two-rows)
        (traceforge-workbench-hide-bottom tf-wb-bottom-id)
        (select-window (get-buffer-window query))
        (tf-wb-check-bar tf-wb-two-rows)
        (should-not events)))))

(ert-deftest tf-workbench-bottom-bar-merge ()
  "上方只剩編輯器與輸入列，再展開 Project，底部仍橫跨主區。"
  (tf-wb-bottom
    (tf-wb-fields
      (tf-wb-register-bottom)
      (traceforge-workbench-show-bar query)
      (let ((bottom (traceforge-workbench-show-bottom tf-wb-bottom-id main)))
        (tf-wb-key "M-1")
        (tf-wb-key "M-1")
        (tf-wb-key "M-1")
        (tf-wb-bottom-above (selected-window) bottom)
        (select-window (get-buffer-window query))
        (tf-wb-check-bar tf-wb-one-row)))))

(ert-deftest tf-workbench-bottom-replace ()
  "同一工具增減右欄、替換主欄並切換工具，保留手動高度直到收合。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-register-bottom "Sample.Output" "第二工具" "2")
    (let* ((panel (traceforge-workbench-show-bottom tf-wb-bottom-id main))
           (initial (window-pixel-height panel)))
      (window-resize panel 1)
      (let ((height (window-pixel-height panel)))
        (should (> height initial))
        (traceforge-workbench-show-bottom tf-wb-bottom-id inspect preview)
        (should (eq (current-buffer) inspect))
        (should (= (window-pixel-height) height))
        (should-not (get-buffer-window main))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main)
        (should-not (get-buffer-window preview))
        (should (= (window-pixel-height) height))
        (traceforge-workbench-show-bottom "Sample.Output" output)
        (traceforge-workbench-hide-bottom tf-wb-bottom-id)
        (traceforge-workbench-unregister-bottom tf-wb-bottom-id)
        (should (eq output (current-buffer)))
        (should-not (get-buffer-window main))
        (traceforge-workbench-hide-bottom "Sample.Output")
        (traceforge-workbench-show-bottom "Sample.Output" output)
        (should (<= (abs (- (window-pixel-height) initial)) 2))))))

(ert-deftest tf-workbench-bottom-bad-buffer ()
  "不允許共用檔案、工具、欄位或重複的緩衝區，錯誤不換掉既有內容。"
  (tf-wb-bottom
    (tf-wb-fields
      (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main) :type 'user-error)
      (tf-wb-register-bottom)
      (traceforge-workbench-show-tool "Output" output)
      (traceforge-workbench-show-bar query)
      (traceforge-workbench-show-bottom tf-wb-bottom-id main)
      (kill-buffer preview)
      (let ((before (window-list)))
        (dolist (bad (list main preview output query (window-buffer rail) (window-buffer center)))
          (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main bad) :type 'user-error))
        (should-error (traceforge-workbench-show-bar main) :type 'user-error)
        (should-error (traceforge-workbench-show-tool "Output" main) :type 'user-error)
        (should (eq (current-buffer) main))
        (should (equal before (window-list)))
        (should (get-buffer-window query))
        (should (get-buffer-window output))))))

(ert-deftest tf-workbench-bottom-small ()
  "高度不足時不擠掉編輯內容，也不變更焦點。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (redisplay t)
    (let ((width (frame-pixel-width)) (height (frame-pixel-height)))
      (unwind-protect
          (progn
            (set-frame-size nil width (+ (- height (window-body-height center t))
                                         (* 5 (frame-char-height))) t)
            (sit-for 0.2)
            (let ((before (window-list)))
              (let ((err (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main)
                                       :type 'traceforge-workbench-space)))
                (should (memq 'user-error (get (car err) 'error-conditions)))
                (should (equal (error-message-string err) "視窗高度不足，請先放大視窗")))
              (should (equal before (window-list)))
              (should (eq center (selected-window)))))
        (set-frame-size nil width height t)
        (sit-for 0.2)))))

(ert-deftest tf-workbench-bottom-split-failure ()
  "第二次分割失敗撤銷下方空窗，已有主窗格時保留原內容。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let ((split (symbol-function 'split-window)))
      (dolist (existing '(nil t))
        (when existing (traceforge-workbench-show-bottom tf-wb-bottom-id inspect))
        (let ((before (window-list)) (edges (window-pixel-edges center)) (focus (current-buffer)))
          (cl-letf (((symbol-function 'split-window)
                     (lambda (win size side &optional pixel)
                       (if (eq side 'right) (error "測試分割失敗")
                         (funcall split win size side pixel)))))
            (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)))
          (should (eq (current-buffer) focus))
          (should (equal edges (window-pixel-edges center)))
          (should (equal before (window-list))))))))

(ert-deftest tf-workbench-bottom-damaged ()
  "原生刪除一欄後，再次切換會重開整組，收合也會移除殘留窗格。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
    (delete-window (get-buffer-window preview))
    (traceforge-workbench-toggle-bottom tf-wb-bottom-id main preview)
    (should (eq main (current-buffer)))
    (should (get-buffer-window preview))
    (delete-window (get-buffer-window main))
    (traceforge-workbench-hide-bottom tf-wb-bottom-id)
    (should-not (get-buffer-window preview))
    (should (tf-wb-rail-command rail tf-wb-bottom-name))))

(ert-deftest tf-workbench-bottom-kill ()
  "移除任一面板緩衝區會收合整組，原先在編輯器的焦點不移動。"
  (dolist (kill-main '(nil t))
    (tf-wb-bottom
      (tf-wb-register-bottom)
      (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
      (when kill-main (traceforge-workbench-focus))
      (kill-buffer (if kill-main main preview))
      (should (eq center (selected-window)))
      (should-not (get-buffer-window (if kill-main preview main)))
      (should (tf-wb-rail-command rail tf-wb-bottom-name)))))

(ert-deftest tf-workbench-bottom-cleanup ()
  "收合、註銷、停用均保留緩衝區與原設定，註銷不搶走其他側欄的焦點。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (let* ((state (lambda (buffer)
                    (with-current-buffer buffer
                      (list (copy-sequence kill-buffer-hook) mode-line-format tab-line-format))))
           (initial (mapcar state (list main preview))))
      (dolist (operation '(hide unregister stop))
        (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
        (pcase operation
          ('hide (traceforge-workbench-hide-bottom tf-wb-bottom-id))
          ('unregister
           (tf-wb-key "M-1")
           (traceforge-workbench-unregister-bottom tf-wb-bottom-id)
           (should (eq (selected-window) traceforge-workbench--project))
           (should-not (tf-wb-rail-command rail tf-wb-bottom-name))
           (tf-wb-register-bottom))
          ('stop (traceforge-workbench-stop)))
        (should (equal initial (mapcar state (list main preview))))
        (should-not (get-buffer-window main))
        (should-not (get-buffer-window preview))))
    (should-not (traceforge-workbench-tools))))

(ert-deftest tf-workbench-bottom-collapse-only ()
  "在已聚焦的工具收合時，不取用候選窗格。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
    (should-not (traceforge-workbench-toggle-bottom tf-wb-bottom-id nil))
    (should (eq center (selected-window)))
    (should-not (get-buffer-window main))
    (should-not (get-buffer-window preview))))

(ert-deftest tf-workbench-bottom-reuse ()
  "原生刪除右欄後可重用其緩衝區，保留仍在顯示的主欄。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
    (delete-window (get-buffer-window preview))
    (should-error (traceforge-workbench-show-tool "Output" main) :type 'user-error)
    (should-error (traceforge-workbench-show-bar main) :type 'user-error)
    (traceforge-workbench-show-tool "Output" preview)
    (should (eq preview (current-buffer)))
    (traceforge-workbench-hide)
    (traceforge-workbench-show-bar preview)
    (should (eq preview (current-buffer)))
    (kill-buffer preview)
    (should (get-buffer-window main))
    (traceforge-workbench-hide-bottom tf-wb-bottom-id)
    (should-not (get-buffer-window main))))

(ert-deftest tf-workbench-bottom-theme ()
  "未聚焦入口底色只跟著介面主題變化，預覽和取消不需要重新選取工具。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main)
    (traceforge-workbench-focus)
    (let ((dark (tf-wb-bottom-face rail)))
      (unwind-protect
          (progn
            (traceforge-appearance-preview '(:theme "Islands Light"))
            (let ((light (tf-wb-bottom-face rail)))
              (should-not (equal dark light))
              (traceforge-appearance-preview '(:scheme "Light"))
              (should (equal light (tf-wb-bottom-face rail)))))
        (traceforge-appearance-cancel))
      (should (equal dark (tf-wb-bottom-face rail)))
      (should (eq center (selected-window))))))

(ert-deftest tf-workbench-bottom-rail-ownership ()
  "兩側入口被借用時只更新原本的工具緩衝區，保留借用者的文字和修改狀態。"
  (tf-wb-bottom
    (let* ((right traceforge-workbench--right)
           (tools (window-buffer rail))
           (files (window-buffer right)))
      (dolist (buffer (list main preview))
        (with-current-buffer buffer
          (let ((inhibit-read-only t)) (insert "保留文字"))
          (set-buffer-modified-p nil)))
      (unwind-protect
          (progn
            (set-window-buffer rail main)
            (set-window-buffer right preview)
            (tf-wb-register-bottom)
            (traceforge-workbench-show-bottom tf-wb-bottom-id output)
            (redisplay t)
            (dolist (buffer (list main preview))
              (with-current-buffer buffer
                (should (equal "保留文字" (buffer-string)))
                (should-not (buffer-modified-p)))))
        (set-window-buffer rail tools)
        (set-window-buffer right files))
      (should (tf-wb-rail-command rail tf-wb-bottom-name)))))

(ert-deftest tf-workbench-bottom-rail-copy ()
  "在另一個高度不同的窗格顯示同一份工具列，不會改變原本的排列。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (redisplay t)
    (let ((copy (split-window center nil 'below)))
      (unwind-protect
          (progn
            (set-window-buffer copy (window-buffer rail))
            (redisplay t)
            (should (< (window-pixel-height copy) (window-pixel-height rail)))
            (with-current-buffer (window-buffer rail)
              (run-hook-with-args 'pre-redisplay-functions rail)
              (let ((before (buffer-string)))
                (run-hook-with-args 'pre-redisplay-functions copy)
                (should (equal-including-properties before (buffer-string))))))
        (delete-window copy)))))

(defconst tf-wb-note-tag "[notice]" "測試用的根節點後綴。")
(defconst tf-wb-note-text "提示 100% %b" "含百分號及格式符號的提示。")
(defconst tf-wb-note-button "操作" "測試用的提示按鈕。")
(defconst tf-wb-note-height 40 "範例提示的邏輯高度。")

(defun tf-wb-note-tag ()
  "取得根節點的顯示後綴。"
  (with-current-buffer traceforge-workbench--tree
    (save-excursion
      (goto-char (point-min))
      (overlay-get (widget-get (traceforge-workbench--node) :button-overlay) 'after-string))))

(defun tf-wb-note-window ()
  "取得分頁列下應容納提示的窗格。"
  (let ((row (car traceforge-workbench--bar)))
    (if (window-live-p row) row (traceforge-workbench-editor-window))))

(defun tf-wb-note-header ()
  "取得目前實際使用的提示列格式。"
  (window-parameter (tf-wb-note-window) 'header-line-format))

(defun tf-wb-note-render ()
  "核對提示高度，回傳目前顯示的標頭。"
  (redisplay t)
  (let ((window (tf-wb-note-window)))
    (should (>= (window-header-line-height window) (traceforge-workbench--px tf-wb-note-height)))
    (format-mode-line (tf-wb-note-header) nil window (window-buffer window))))

(defun tf-wb-note-show ()
  "同時顯示兩個範例提示。"
  (traceforge-workbench-set-notice tf-wb-note-tag (concat (traceforge-workbench--space 12 tf-wb-note-height) tf-wb-note-text)))

(ert-deftest tf-workbench-notice-input ()
  "整組檢查輸入，錯誤時保留畫面，未啟動只接受清除。"
  (should-not (traceforge-workbench-set-notice nil nil))
  (should-error (traceforge-workbench-set-notice tf-wb-note-tag nil) :type 'user-error)
  (should-error (traceforge-workbench-set-notice nil tf-wb-note-text) :type 'user-error)
  (tf-workspace t
    (should-not (tf-wb-note-show))
    (let ((header (tf-wb-note-header)) (tag (tf-wb-note-tag)))
      (dolist (invalid '(3 t ("x") "" "  " "x\ty" "x\ny" "x\ry" "x\0y" "x\177y"))
        (should-error (traceforge-workbench-set-notice invalid nil) :type 'user-error)
        (should-error (traceforge-workbench-set-notice nil invalid) :type 'user-error)
        (should (equal tag (tf-wb-note-tag)))
        (should (eq header (tf-wb-note-header)))))))

(ert-deftest tf-workbench-notice-root ()
  "根節點重建或專案樹隱藏時，僅在根上保留一份純文字後綴。"
  (tf-workspace nil
    (let ((dir (traceforge-workbench-selected-directory)) (before (buffer-string))
          (wanted (concat " " tf-wb-note-tag)))
      (traceforge-workbench-set-notice (propertize tf-wb-note-tag 'help-echo "ignore") nil)
      (should-not (get-text-property 1 'help-echo (tf-wb-note-tag)))
      (should (get-text-property 1 'face (tf-wb-note-tag)))
      (should (equal wanted (tf-wb-note-tag)))
      (should (equal before (buffer-string)))
      (dotimes (_ 2)
        (traceforge-workbench-visit)
        (should (equal wanted (tf-wb-note-tag)))
        (should (equal dir (traceforge-workbench-selected-directory))))
      (tf-wb-key "<down>")
      (tf-wb-key "<right>")
      (should-not (overlay-get (widget-get (traceforge-workbench--node) :button-overlay) 'after-string))
      (let ((pos (point)) (contents (buffer-string)) (selected (traceforge-workbench-selected-directory)))
        (tf-wb-key "M-1")
        (tf-wb-note-show)
        (tf-wb-key "M-1")
        (should (equal wanted (tf-wb-note-tag)))
        (traceforge-workbench-set-notice nil tf-wb-note-text)
        (should-not (tf-wb-note-tag))
        (should (equal contents (buffer-string)))
        (should (= pos (point)))
        (should (equal selected (traceforge-workbench-selected-directory)))))))

(ert-deftest tf-workbench-notice-controls ()
  "保留百分號、按鈕與提示，不允許從空白處拖曳調整高度。"
  (tf-workspace t
    (let* (clicked
           (map (define-keymap "<header-line> <down-mouse-1>" #'ignore
                               "<header-line> <mouse-1>" (lambda () (interactive) (setq clicked t))))
           (button (propertize tf-wb-note-button 'help-echo tf-wb-note-tag 'keymap map))
           (raw (concat (traceforge-workbench--space 12 tf-wb-note-height) tf-wb-note-text "  " button))
           (snapshot (copy-sequence raw)))
      (traceforge-workbench-set-notice nil raw)
      (should (equal-including-properties raw snapshot))
      (let* ((line (tf-wb-note-render)) (pos (string-search tf-wb-note-button line))
             (keymap (get-text-property pos 'keymap line)))
        (should (string-search tf-wb-note-text line))
        (should (equal tf-wb-note-tag (get-text-property pos 'help-echo line)))
        (call-interactively (lookup-key keymap [header-line mouse-1]))
        (should clicked)
        (dolist (index (list 0 (1- pos) (1- (length line))))
          (let ((key (get-text-property index 'keymap line)))
            (should (eq #'ignore (lookup-key key [header-line down-mouse-1])))))))))

(ert-deftest tf-workbench-notice-tabs ()
  "切換分頁、原生分頁選取、重載及主模式變動後仍顯示，歡迎頁不留空列。"
  (tf-workspace nil
    (let ((editor (traceforge-workbench-editor-window)))
      (tf-wb-note-show)
      (redisplay t)
      (should (zerop (window-header-line-height editor)))
      (traceforge-workbench-open first)
      (should (string-search tf-wb-note-text (tf-wb-note-render)))
      (traceforge-workbench-open other)
      (should (string-search tf-wb-note-text (tf-wb-note-render)))
      (tab-line-select-tab-buffer (get-file-buffer first) editor)
      (should (eq (get-file-buffer first) (window-buffer editor)))
      (should (string-search tf-wb-note-text (tf-wb-note-render)))
      (dolist (kind tf-wb-reloads)
        (tf-wb-reload kind)
        (should (string-search tf-wb-note-text (tf-wb-note-render))))
      (traceforge-workbench-close)
      (should (string-search tf-wb-note-text (tf-wb-note-render)))
      (traceforge-workbench-close)
      (redisplay t)
      (should (zerop (window-header-line-height editor)))
      (should (tf-wb-note-tag))
      (traceforge-workbench-open first)
      (should (string-search tf-wb-note-text (tf-wb-note-render))))))

(defun tf-wb-note-focus ()
  "改變或清除提示都不得影響現有焦點、選取與分頁紀錄。"
  (let ((window (selected-window)) (file (current-buffer)) (pos (point))
        (tabs (traceforge-workbench-tabs)) (recent (traceforge-workbench-history)) (edited (traceforge-workbench-history t))
        (mark-before (mark t)) (active mark-active) (tick (buffer-modified-tick)))
    (dolist (notice (list #'tf-wb-note-show (lambda () (traceforge-workbench-set-notice nil nil))))
      (funcall notice)
      (redisplay t)
      (should (eq window (selected-window)))
      (should (eq file (current-buffer)))
      (should (= pos (point)))
      (should (equal mark-before (mark t)))
      (should (eq active mark-active))
      (should (= tick (buffer-modified-tick)))
      (should (equal tabs (traceforge-workbench-tabs)))
      (should (equal recent (traceforge-workbench-history)))
      (should (equal edited (traceforge-workbench-history t))))))

(ert-deftest tf-workbench-notice-focus ()
  "提示更新不移動編輯區、專案樹、輸入列或下方工具的焦點。"
  (tf-wb-bottom
    (push-mark (point-max) t t)
    (tf-wb-note-focus)
    (tf-wb-key "M-1")
    (tf-wb-note-focus)
    (traceforge-workbench-focus)
    (tf-wb-fields
      (traceforge-workbench-show-bar query)
      (tf-wb-note-focus)
      (traceforge-workbench-hide-bar))
    (tf-wb-register-bottom)
    (tf-wb-key tf-wb-bottom-key)
    (should (eq main (current-buffer)))
    (tf-wb-note-focus)))

(ert-deftest tf-workbench-notice-bars ()
  "交錯開啟單列、雙列與下方工具，提示在分頁與輸入欄之間。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (tf-wb-fields
      (tf-wb-note-show)
      (let ((bar (traceforge-workbench-show-bar query)))
        (tf-wb-check-bar tf-wb-one-row)
        (should (>= (window-header-line-height bar) (traceforge-workbench--px tf-wb-note-height)))
        (should (zerop (window-header-line-height editor)))
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (tf-wb-key tf-wb-bottom-key)
        (should (eq main (current-buffer)))
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (traceforge-workbench-hide-bar)
        (traceforge-workbench-show-bar query replacement)
        (tf-wb-check-bar tf-wb-two-rows)
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (traceforge-workbench-hide-bottom tf-wb-bottom-id)
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (traceforge-workbench-hide-bar)
        (should (string-search tf-wb-note-text (tf-wb-note-render)))))))

(defconst tf-wb-note-second 34 "輸入列第二欄的邏輯高度。")

(defun tf-wb-note-check-limit (editor)
  "確認 EDITOR 的標頭高度與第二欄邊界可分辨舊門檻。"
  (let* ((head (window-header-line-height (tf-wb-note-window)))
         (remaining (- (window-body-height editor t) (traceforge-workbench--px tf-wb-note-second)))
         (lines (* 3 (frame-char-height))))
    (should (>= head (traceforge-workbench--px tf-wb-note-height)))
    (should (< 0 remaining lines))
    (should (>= (+ head remaining) lines))))

(ert-deftest tf-workbench-notice-room ()
  "加第二列後若不足三行，拒絕新增並保留原畫面。"
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-note-show)
      (let* ((bar (traceforge-workbench-show-bar query))
             (_ (redisplay t))
             (width (frame-text-width)) (height (frame-text-height)))
        (unwind-protect
            (progn
              (set-frame-size nil width
                              (+ (- height (window-body-height editor t))
                                 (traceforge-workbench--px tf-wb-note-second) (* 2 (frame-char-height))) t)
              (redisplay t)
              (tf-wb-note-check-limit editor)
              (should-error (traceforge-workbench-show-bar query replacement) :type 'user-error)
              (should (eq bar (selected-window)))
              (should-not (get-buffer-window replacement))
              (should (string-search tf-wb-note-text (tf-wb-note-render))))
          (set-frame-size nil width height t)
          (redisplay t))))))

(ert-deftest tf-workbench-notice-restore ()
  "提示只暫時遮住原標頭，更新後綴可獨立清除標頭。"
  (tf-workspace t
    (let ((prior '("Original")) (personal '("Document")))
      (setq-local header-line-format personal)
      (set-window-parameter nil 'header-line-format prior)
      (tf-wb-note-show)
      (traceforge-workbench-set-notice nil tf-wb-note-text)
      (should-not (tf-wb-note-tag))
      (should (equal tf-wb-note-text (string-trim-right (format-mode-line (tf-wb-note-header)))))
      (should (eq header-line-format personal))
      (traceforge-workbench-set-notice tf-wb-note-tag nil)
      (should (tf-wb-note-tag))
      (should (eq prior (tf-wb-note-header)))
      (set-window-parameter nil 'header-line-format nil)
      (tf-wb-note-show)
      (traceforge-workbench-set-notice nil nil)
      (should-not (tf-wb-note-header))
      (should (eq header-line-format personal)))))

(ert-deftest tf-workbench-notice-stop ()
  "停用通知仍可查到提示，接著清除並還原，重啟不殘留。"
  (tf-workspace t
    (let ((prior '("Before")) seen)
      (set-window-parameter nil 'header-line-format prior)
      (tf-wb-note-show)
      (let ((traceforge-workbench-stop-hook (list (lambda () (setq seen (tf-wb-note-tag))))))
        (traceforge-workbench-stop))
      (should seen)
      (should (equal prior (window-parameter nil 'header-line-format)))
      (set-window-parameter nil 'header-line-format nil)
      (traceforge-workbench-start root (get-file-buffer first))
      (should-not (tf-wb-note-tag))
      (should-not (tf-wb-note-header)))))

(ert-deftest tf-workbench-notice-failed-start ()
  "啟動途中設定提示後發生錯誤，還原原始標頭並清除提示。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (let ((prior '("Before")) (setup (symbol-function 'traceforge-workbench--setup)) ready)
      (set-window-parameter nil 'header-line-format prior)
      (cl-letf (((symbol-function 'traceforge-workbench--setup)
                 (lambda () (funcall setup) (tf-wb-note-show) (setq ready t) (error "測試中止"))))
        (should-error (traceforge-workbench-start root (get-file-buffer first))))
      (should ready)
      (should (equal prior (window-parameter nil 'header-line-format)))
      (set-window-parameter nil 'header-line-format nil)
      (traceforge-workbench-start root (get-file-buffer first))
      (should-not (tf-wb-note-tag))
      (should-not (tf-wb-note-header)))))

(defmacro tf-wb-note-limit (editor needed &rest body)
  "縮小 EDITOR 至預留提示後略低於 NEEDED，顯示提示後直接執行 BODY。"
  (declare (indent 2))
  `(progn
     (redisplay t)
     (let* ((width (frame-text-width)) (height (frame-text-height))
            (notice (traceforge-workbench--px tf-wb-note-height))
            (minimum ,needed)
            (target (- (+ minimum notice) (round (* 0.5 (frame-char-height)))))
            (focus (selected-window)))
       (unwind-protect
           (progn
             (set-frame-size nil width (+ (- height (window-body-height ,editor t)) target) t)
             (redisplay t)
             (should (>= (window-body-height ,editor t) minimum))
             (when traceforge-workbench--bar (tf-wb-note-show))
             (let ((windows (window-list)) (edges (window-pixel-edges ,editor)))
               (unless traceforge-workbench--bar (tf-wb-note-show))
               ,@body
               (should (eq focus (selected-window)))
               (should (equal windows (window-list)))
               (should (equal edges (window-pixel-edges ,editor)))
               (should (string-search tf-wb-note-text (tf-wb-note-render)))
               (should (< (window-body-height ,editor t) minimum))))
         (set-frame-size nil width height t)
         (redisplay t)))))

(ert-deftest tf-workbench-notice-pending-bar ()
  "提示尚未重繪就加第二欄，仍須保留完整提示與三行編輯高度。"
  (tf-workspace t
    (tf-wb-fields
      (traceforge-workbench-show-bar query)
      (tf-wb-note-limit editor (+ (traceforge-workbench--px tf-wb-note-second) (* 3 (frame-char-height)))
        (should-error (traceforge-workbench-show-bar query replacement) :type 'user-error)
        (should-not (get-buffer-window replacement))))))

(ert-deftest tf-workbench-notice-pending-bottom ()
  "提示尚未重繪就開下方工具，工具標頭與上下各三行均須保留。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (tf-wb-note-limit center (+ (traceforge-workbench--px 42) (* 6 (frame-char-height)))
      (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id main preview) :type 'user-error)
      (should-not (get-buffer-window main)))))

(ert-deftest tf-workbench-notice-native ()
  "從歡迎頁直接切換到未列入分頁的檔案，再切回非文件，不留空列。"
  (tf-workspace nil
    (traceforge-workbench-focus)
    (let ((welcome (current-buffer)) (file (find-file-noselect first)))
      (tf-wb-note-show)
      (switch-to-buffer file)
      (should-not (memq file (traceforge-workbench-tabs)))
      (should (string-search tf-wb-note-text (tf-wb-note-render)))
      (switch-to-buffer welcome)
      (redisplay t)
      (should-not (tf-wb-note-header))
      (should (zerop (window-header-line-height))))))

(ert-deftest tf-workbench-notice-controls-c1 ()
  "拒絕 Unicode 與單位元組的 C1 控制字元，保留兩項提示。"
  (tf-workspace t
    (traceforge-workbench-set-notice "x\u00a0y" "x\u00a0y")
    (should (string-match-p "x\u00a0y" (tf-wb-note-tag)))
    (should (string-match-p "x\u00a0y" (format-mode-line (tf-wb-note-header))))
    (tf-wb-note-show)
    (let ((header (tf-wb-note-header)) (tag (tf-wb-note-tag)))
      (dolist (invalid '("x\u0085y" "x\u009fy" "x\237y"))
        (should-error (traceforge-workbench-set-notice invalid nil) :type 'user-error)
        (should-error (traceforge-workbench-set-notice nil invalid) :type 'user-error)
        (should (equal tag (tf-wb-note-tag)))
        (should (eq header (tf-wb-note-header)))))))

(ert-deftest tf-workbench-notice-lost-editor ()
  "原生新分頁刪除編輯窗格後，停用仍還原標頭，重啟不殘留提示。"
  (tf-workspace t
    (let* ((editor (selected-window)) (prior '("Before"))
           (old (window-parameter editor 'header-line-format))
           (tabs (frame-parameter nil 'tabs)))
      (unwind-protect
          (progn
            (set-window-parameter editor 'header-line-format prior)
            (tf-wb-note-show)
            (tab-bar-new-tab)
            (should-not (window-live-p editor))
            (traceforge-workbench-stop)
            (let ((restored (eq editor (selected-window)))
                  (header (window-parameter editor 'header-line-format)))
              (traceforge-workbench-start root (get-file-buffer first))
              (should (equal (list restored header (tf-wb-note-tag) (tf-wb-note-header))
                             (list t prior nil prior)))))
        (traceforge-workbench-stop)
        (set-window-parameter editor 'header-line-format old)
        (set-frame-parameter nil 'tabs tabs)))))

(defconst tf-wb-note-tall 52 "較高的測試提示。")

(defun tf-wb-note-layout (bar editor)
  "取得 BAR、替換欄與 EDITOR 的實際高度。"
  (redisplay t)
  (list (window-pixel-height bar) (window-header-line-height bar)
        (when-let* ((second (cadr traceforge-workbench--bar))) (window-pixel-height second))
        (window-pixel-height editor) (window-body-height editor t)))

(defun tf-wb-note-resize (bar editor rows)
  "確認在 BAR 與 EDITOR 間調整提示高度，不改變 ROWS 的欄位高度與選取。"
  (let ((bare (tf-wb-note-layout bar editor)))
    (insert "abc")
    (goto-char 2)
    (push-mark (point-max) t t)
    (dolist (height (list tf-wb-note-height tf-wb-note-tall tf-wb-note-height))
      (let* ((px (traceforge-workbench--px height))
             (raw (concat (traceforge-workbench--space 12 height) tf-wb-note-text)))
        (traceforge-workbench-set-notice nil raw)
        (tf-wb-check-bar rows)
        (should (eq bar (selected-window)))
        (should (and (= 2 (point)) mark-active (= (mark) 4)))
        (should (equal (tf-wb-note-layout bar editor)
                       (list (+ (car bare) px) px (nth 2 bare)
                             (- (nth 3 bare) px) (- (nth 4 bare) px))))
        (should (zerop (window-header-line-height editor)))))
    (traceforge-workbench-set-notice nil nil)
    (should (eq bar (selected-window)))
    (should (and (= 2 (point)) mark-active (= (mark) 4)))
    (should (equal bare (tf-wb-note-layout bar editor)))))

(ert-deftest tf-workbench-notice-resize ()
  "先後加入提示和輸入列，最終版面相同。清除時只將空間歸還給編輯器。"
  (tf-workspace t
    (tf-wb-fields
      (dolist (second (list nil replacement))
        (let* ((rows (if second tf-wb-two-rows tf-wb-one-row))
               (bar (traceforge-workbench-show-bar query second)))
          (erase-buffer)
          (tf-wb-note-resize bar editor rows)
          (tf-wb-note-show)
          (let ((layout (tf-wb-note-layout bar editor)))
            (traceforge-workbench-hide-bar)
            (let ((again (traceforge-workbench-show-bar query second)))
              (should (equal layout (tf-wb-note-layout again editor)))))
          (traceforge-workbench-set-notice nil nil)
          (traceforge-workbench-hide-bar))))))

(ert-deftest tf-workbench-notice-bar-controls ()
  "分頁下的提示按鈕與空白拖曳互不干擾，移除提示後文件原標頭復原。"
  (tf-workspace t
    (tf-wb-fields
      (let* ((bar (traceforge-workbench-show-bar query))
             (prior '("Original")) clicked
             (map (define-keymap "<header-line> <mouse-1>" (lambda () (interactive) (setq clicked t))))
             (raw (concat (traceforge-workbench--space 12 tf-wb-note-height)
                          (propertize tf-wb-note-button 'keymap map))))
        (set-window-parameter editor 'header-line-format prior)
        (traceforge-workbench-set-notice nil raw)
        (let* ((line (tf-wb-note-render)) (pos (string-search tf-wb-note-button line))
               (blank (get-text-property 0 'keymap line)))
          (should (eq (tf-wb-note-window) bar))
          (should (zerop (window-header-line-height editor)))
          (call-interactively (lookup-key (get-text-property pos 'keymap line) [header-line mouse-1]))
          (should clicked)
          (should (eq #'ignore (lookup-key blank [header-line drag-mouse-1])))
          (tf-wb-check-bar tf-wb-one-row))
        (traceforge-workbench-set-notice nil nil)
        (should (eq prior (window-parameter editor 'header-line-format)))
        (set-window-parameter editor 'header-line-format nil)))))

(ert-deftest tf-workbench-notice-move ()
  "切換檔案、刪除欄位緩衝區和停用後，提示只跟著目前文件。"
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-note-show)
      (let ((bar (traceforge-workbench-show-bar query replacement)))
        (traceforge-workbench-open other)
        (should (eq bar (tf-wb-note-window)))
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (should (eq 'none (window-parameter editor 'header-line-format)))
        (kill-buffer replacement)
        (should-not (window-live-p bar))
        (should (eq editor (tf-wb-note-window)))
        (should (tf-wb-note-header))
        (should (string-search tf-wb-note-text (tf-wb-note-render))))
      (let ((bar (traceforge-workbench-show-bar query)))
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (traceforge-workbench-stop)
        (should-not (window-live-p bar))
        (should-not (window-parameter editor 'header-line-format))))))

(ert-deftest tf-workbench-notice-row-deleted ()
  "主欄被原生命令刪除後，提示回到正文上方。"
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-note-show)
      (let ((bar (traceforge-workbench-show-bar query)))
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (should (zerop (window-header-line-height editor)))
        (delete-window bar)
        (should (string-search tf-wb-note-text (tf-wb-note-render)))
        (should (eq editor (tf-wb-note-window)))))))

(ert-deftest tf-workbench-notice-tiny ()
  "空間放不下新提示時，收合輸入列保留提示。"
  (tf-workspace t
    (tf-wb-fields
      (let* ((bar (traceforge-workbench-show-bar query replacement))
             (_ (redisplay t))
             (width (frame-text-width)) (height (frame-text-height))
             (target (traceforge-workbench--px tf-wb-note-height)))
        (unwind-protect
            (progn
              (set-frame-size nil width (+ (- height (window-body-height editor t)) target) t)
              (redisplay t)
              (should (window-live-p bar))
              (should (< (- (window-body-height editor t) (frame-char-height)) target))
              (tf-wb-note-show)
              (should-not (window-live-p bar))
              (should (eq editor (selected-window)))
              (should (equal events '(nil)))
              (should (string-search tf-wb-note-text (tf-wb-note-render))))
          (set-frame-size nil width height t)
          (redisplay t))))))

(ert-deftest tf-workbench-notice-bar-native ()
  "開欄中原生切離文件再切回，主欄與編輯器高度均須還原。"
  (tf-workspace t
    (tf-wb-fields
      (let ((file (current-buffer)) (scratch (generate-new-buffer " tf-note-temp")))
        (unwind-protect
            (dolist (second (list nil replacement))
              (tf-wb-note-show)
              (let* ((bar (traceforge-workbench-show-bar query second))
                     (rows (if second tf-wb-two-rows tf-wb-one-row))
                     (layout (tf-wb-note-layout bar editor)))
                (tf-wb-check-bar rows)
                (with-selected-window editor (switch-to-buffer scratch))
                (redisplay t)
                (accept-process-output nil 0.05)
                (tf-wb-check-bar rows)
                (should (zerop (window-header-line-height bar)))
                (should (zerop (window-header-line-height editor)))
                (should (= (+ (nth 3 layout) (nth 1 layout)) (window-pixel-height editor)))
                (with-selected-window editor (switch-to-buffer file))
                (redisplay t)
                (accept-process-output nil 0.05)
                (tf-wb-check-bar rows)
                (should (string-search tf-wb-note-text (tf-wb-note-render)))
                (should (equal layout (tf-wb-note-layout bar editor)))
                (traceforge-workbench-hide-bar)))
          (kill-buffer scratch))))))

(defun tf-wb-note-at (height)
  "顯示邏輯高度 HEIGHT 的測試提示，nil 清除。"
  (traceforge-workbench-set-notice
   nil (when height (concat (traceforge-workbench--space 12 height) tf-wb-note-text))))

(defun tf-wb-note-native-swap (previous height fields)
  "切離文件時把 PREVIOUS 改為 HEIGHT，FIELDS 提供輸入欄。"
  (let* ((query (car fields)) (second (cdr fields)) (editor (selected-window))
         (file (current-buffer)) (scratch (generate-new-buffer " tf-note-switch"))
         (rows (if second tf-wb-two-rows tf-wb-one-row)))
    (unwind-protect
        (progn
          (tf-wb-note-at height)
          (let* ((top (traceforge-workbench-show-bar query second))
                 (expected (tf-wb-note-layout top editor)))
            (traceforge-workbench-hide-bar)
            (tf-wb-note-at previous)
            (let ((bar (traceforge-workbench-show-bar query second)))
              (erase-buffer)
              (insert "abc")
              (goto-char 2)
              (with-selected-window editor (switch-to-buffer scratch))
              (redisplay t)
              (accept-process-output nil 0.05)
              (tf-wb-check-bar rows)
              (tf-wb-note-at height)
              (with-selected-window editor (switch-to-buffer file))
              (redisplay t)
              (accept-process-output nil 0.05)
              (tf-wb-check-bar rows)
              (should (string-search tf-wb-note-text (tf-wb-note-render)))
              (should (eq bar (selected-window)))
              (should (equal "abc" (buffer-string)))
              (should (= 2 (point)))
              (should (equal expected (tf-wb-note-layout bar editor)))
              (traceforge-workbench-hide-bar))))
      (kill-buffer scratch))))

(ert-deftest tf-workbench-notice-native-height ()
  "切離文件期間提高、降低或首次加入提示，回到文件後與同高度直接開欄相同。"
  (tf-workspace t
    (tf-wb-fields
      (dolist (second (list nil replacement))
        (tf-wb-note-native-swap tf-wb-note-height tf-wb-note-tall (cons query second))
        (tf-wb-note-native-swap tf-wb-note-tall tf-wb-note-height (cons query second))
        (tf-wb-note-native-swap nil tf-wb-note-tall (cons query second))))))

(defun tf-wb-note-pending (action)
  "在重繪已排入提示同步後執行 ACTION，確認延後的同步不會還原舊版面。"
  (tf-workspace t
    (tf-wb-fields
      (let* ((file (current-buffer))
             (bar (traceforge-workbench-show-bar query))
             (start (with-current-buffer "*Messages*" (point-max))))
        (with-selected-window editor (switch-to-buffer "*scratch*"))
        (tf-wb-note-show)
        (with-selected-window editor (switch-to-buffer file))
        (redisplay t)
        (should (seq-find (lambda (timer) (eq (timer--function timer) #'traceforge-workbench--sync-notice))
                          timer-list))
        (pcase action
          ('hide (traceforge-workbench-hide-bar))
          ('clear (traceforge-workbench-set-notice nil nil))
          ('stop (traceforge-workbench-stop))
          ('restart (traceforge-workbench-stop)
                    (traceforge-workbench-start root file)))
        (let ((focus (selected-window)))
          (accept-process-output nil 0.05)
          (redisplay t)
          (should (eq focus (selected-window)))
          (should (eq (window-live-p bar) (eq action 'clear)))
          (if (eq action 'hide)
              (should (string-search tf-wb-note-text (tf-wb-note-render)))
            (should-not (window-parameter editor 'header-line-format)))
          (when (eq action 'clear)
            (should (zerop (window-header-line-height bar)))
            (tf-wb-check-bar tf-wb-one-row))
          (when (eq action 'restart) (should-not (tf-wb-note-tag)))
          (with-current-buffer "*Messages*"
            (should-not (string-search "Error running timer" (buffer-substring-no-properties start (point-max))))))))))

(ert-deftest tf-workbench-notice-native-cancel ()
  "尚未同步提示就收欄、清除、停用或重啟，維持最新狀態。"
  (mapc #'tf-wb-note-pending '(hide clear stop restart)))

(defun tf-wb-note-reserved (bar editor height)
  "量測設定 HEIGHT 提示時每次重繪前 BAR 的空間及重繪後 EDITOR 的版面。"
  (let ((redraw (symbol-function 'redisplay))
        (minimum (traceforge-workbench--px (+ 42 tf-wb-one-row height)))
        (start (window-start bar)) (scroll (window-hscroll bar))
        (buffer (window-buffer bar)) samples)
    (should (> scroll 0))
    (cl-letf (((symbol-function 'redisplay)
               (lambda (&rest args)
                 (when (consp (window-parameter bar 'header-line-format))
                   (push (window-pixel-height bar) samples))
                 (apply redraw args))))
      (tf-wb-note-at height))
    (should (eq (window-buffer bar) buffer))
    (should (= start (window-start bar)))
    (should (= scroll (window-hscroll bar)))
    (should samples)
    (list (apply #'min samples) minimum (tf-wb-note-layout bar editor))))

(ert-deftest tf-workbench-notice-reserve ()
  "首次或更新提示時，重繪前已留足空間。重繪後版面與直接開欄相同。"
  (tf-workspace t
    (tf-wb-fields
      (let ((auto-hscroll-mode nil) cases)
        (with-current-buffer query
          (setq-local truncate-lines t)
          (insert (make-string 300 ?q))
          (goto-char 50))
        (dolist (second (list nil replacement))
          (tf-wb-note-at nil)
          (let ((bar (traceforge-workbench-show-bar query second)))
            (set-window-hscroll bar 30)
            (redisplay t)
            (dolist (height (list tf-wb-note-tall tf-wb-note-height tf-wb-note-tall))
              (push (list height second (tf-wb-note-reserved bar editor height)) cases))
            (traceforge-workbench-hide-bar)))
        (should (seq-every-p (lambda (item) (>= (car item) (cadr item))) (mapcar #'caddr cases)))
        (pcase-dolist (`(,height ,second (,_ ,_ ,layout)) cases)
          (tf-wb-note-at height)
          (let ((bar (traceforge-workbench-show-bar query second)))
            (should (equal layout (tf-wb-note-layout bar editor)))
            (traceforge-workbench-hide-bar)))))))

(defun tf-wb-note-hidden (frame change)
  "最小化 FRAME 後執行 CHANGE，再顯示原視窗。"
  (unwind-protect
      (progn
        (iconify-frame frame)
        (accept-process-output nil 0.15)
        (should (eq (frame-visible-p frame) 'icon))
        (funcall change))
    (make-frame-visible frame)
    (let ((limit (+ (float-time) 3)))
      (while (and (not (eq (frame-visible-p frame) t)) (< (float-time) limit))
        (accept-process-output nil 0.02)))
    (should (eq (frame-visible-p frame) t))
    (select-frame-set-input-focus frame)))

(defun tf-wb-note-macro (change)
  "在鍵盤巨集中執行 CHANGE。"
  (let ((overriding-terminal-local-map
         (define-keymap "<f8>" (lambda () (interactive) (should executing-kbd-macro) (funcall change)))))
    (execute-kbd-macro [f8])))

(defun tf-wb-note-offscreen (run)
  "用 RUN 在無法重繪時切換提示高度，驗證還原時的欄位及正文。"
  (tf-workspace t
    (tf-wb-fields
      (let ((heights (list tf-wb-note-tall tf-wb-note-height tf-wb-note-tall nil))
            expected actual)
        (dolist (second (list nil replacement))
          (dolist (height heights)
            (tf-wb-note-at height)
            (let ((bar (traceforge-workbench-show-bar query second)))
              (push (tf-wb-note-layout bar editor) expected)
              (traceforge-workbench-hide-bar)))
          (let ((bar (traceforge-workbench-show-bar query second)))
            (redisplay t)
            (dolist (height heights)
              (funcall run (lambda () (tf-wb-note-at height)))
              (push (tf-wb-note-layout bar editor) actual))
            (traceforge-workbench-hide-bar)))
        (should (equal actual expected))))))

(ert-deftest tf-workbench-notice-minimized ()
  "最小化時仍能正確調整提示，還原後預留完整的欄高。"
  (tf-wb-note-offscreen (apply-partially #'tf-wb-note-hidden (selected-frame))))

(ert-deftest tf-workbench-notice-macro ()
  "巨集開欄及調整提示高度時，不以過期的高度覆蓋正確預留量。"
  (tf-wb-note-offscreen #'tf-wb-note-macro)
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-note-show)
      (redisplay t)
      (tf-wb-note-macro (lambda () (traceforge-workbench-show-bar query replacement)))
      (tf-wb-check-bar tf-wb-two-rows))))

(ert-deftest tf-workbench-find-usages ()
  "Edit 下同名群組與動作可區分，先列完整用法，再列浮動清單。"
  (tf-workspace t
    (let ((show "ShowUsages") (find "FindUsages") (name "Find Usages") calls)
      (unwind-protect
          (progn
            (traceforge-actions-register show #'ignore '(:context editor :keys ("C-M-<f7>")))
            (traceforge-actions-register find (lambda () (interactive) (push find calls))
                                         '(:context editor :keys ("M-<f7>")))
            (let* ((edit (cdr (assoc "Edit" (tf-wb-groups)))) (items (cdr (assoc name edit))))
              (should (equal (mapcar #'car items) (list name "Show Usages"))))
            (should (equal "Alt+F7" (tf-wb-hint (list "Edit" name name))))
            (traceforge-actions-unregister show)
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ menu) (tf-wb-path menu (list "Edit" name name)))))
              (traceforge-workbench-menu))
            (should (equal calls (list find))))
        (dolist (id (list show find))
          (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id)))))))

(ert-deftest tf-workbench-tools-menu ()
  "View 只在 Tool Windows 內依序顯示已登記的工具，沿用動作表與目前鍵位。"
  (tf-workspace t
    (let* ((id "ActivateProblemsViewToolWindow") (path '("View" "Tool Windows" "Problems"))
           (state (traceforge-actions-snapshot)) called)
      (unwind-protect
          (progn
            (let ((view (cdr (assoc "View" (tf-wb-groups)))))
              (should-not (assoc "Project" view))
              (should (equal (mapcar #'car (cdr (assoc "Tool Windows" view))) '("Project"))))
            (traceforge-actions-register id (lambda () (interactive) (setq called t)) '(:keys ("M-6")))
            (traceforge-actions-register tf-wb-bottom-id #'ignore '(:keys ("M-3")))
            (let ((view (cdr (assoc "View" (tf-wb-groups)))))
              (should (equal (mapcar #'car (cdr (assoc "Tool Windows" view)))
                             '("Project" "Find" "Problems"))))
            (should (equal "Alt+6" (tf-wb-hint path)))
            (traceforge-actions-copy "工具窗選單")
            (traceforge-actions-bind id '("C-6"))
            (should (equal "Ctrl+6" (tf-wb-hint path)))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu path))))
              (traceforge-workbench-menu))
            (should called))
        (traceforge-actions-restore state)
        (dolist (item (list tf-wb-bottom-id id))
          (when (assoc item (traceforge-actions-catalog)) (traceforge-actions-unregister item)))))))

(ert-deftest tf-workbench-python-icon ()
  "Python 介面檔沿用 Python 原始碼的字樣與顏色。"
  (let ((icon (traceforge-workbench--icon "types.PYI")))
    (should (equal "Py" icon))
    (should (equal-including-properties icon (traceforge-workbench--icon "module.py")))))

(defun tf-wb-bg-rejected (file)
  "確認拒絕 FILE 時指出完整檔名。"
  (let ((err (should-error (traceforge-workbench-open-background file) :type 'user-error)))
    (should (string-search file (error-message-string err)))))

(ert-deftest tf-workbench-bg-append ()
  "暫開分頁置於最右邊，不改變輸入列、編輯區、焦點與歷史。"
  (tf-wb-three-files
    (traceforge-workbench-open other)
    (traceforge-workbench-open first)
    (insert (make-string 100 ?\n))
    (goto-char 65)
    (set-window-start nil 58)
    (tf-wb-fields
      (let* ((original (current-buffer))
             (tabs (traceforge-workbench-tabs))
             (history (traceforge-workbench-history))
             (bar (traceforge-workbench-show-bar query))
             (start (window-start editor))
             (pos (window-point editor))
             (handle (traceforge-workbench-open-background third)))
        (should (cdr handle))
        (should (eq (car handle) (get-file-buffer third)))
        (should (equal (traceforge-workbench-tabs) (append tabs (list (car handle)))))
        (with-current-buffer (car handle) (tf-wb-decorated))
        (should (equal history (traceforge-workbench-history)))
        (should (eq bar (selected-window)))
        (should (eq query (current-buffer)))
        (should (eq original (window-buffer editor)))
        (should (= start (window-start editor)))
        (should (= pos (window-point editor)))
        (should-not events)))))

(ert-deftest tf-workbench-bg-release ()
  "清理只移除自己的暫開分頁，重複清理無效。"
  (tf-workspace t
    (tf-wb-fields
      (let* ((bar (traceforge-workbench-show-bar query))
             (handle (traceforge-workbench-open-background other)))
        (should (cdr handle))
        (should (eq t (traceforge-workbench-release-background handle)))
        (should-not (traceforge-workbench-release-background handle))
        (should-not (traceforge-workbench-release-background nil))
        (should-not (get-file-buffer other))
        (should (equal (traceforge-workbench-tabs) (list (get-file-buffer first))))
        (should (equal (traceforge-workbench-history) (list first)))
        (should (eq bar (selected-window)))
        (should-not events)))))

(ert-deftest tf-workbench-bg-known ()
  "已存在的分頁原樣回傳，不因工作台清理而關閉。"
  (tf-workspace t
    (insert "未儲存")
    (let ((handle (traceforge-workbench-open-background (upcase first))))
      (should (equal handle (list (current-buffer))))
      (should-not (traceforge-workbench-release-background handle))
      (should (buffer-modified-p))
      (should (string-search "未儲存" (buffer-string))))))

(ert-deftest tf-workbench-bg-second ()
  "另一次取得同一暫開分頁不會獲得關閉權。"
  (tf-workspace t
    (let ((owner (traceforge-workbench-open-background other))
          (later (traceforge-workbench-open-background other)))
      (should (cdr owner))
      (should (equal later (list (car owner))))
      (should-not (traceforge-workbench-release-background later))
      (should (traceforge-workbench-release-background owner)))))

(ert-deftest tf-workbench-bg-foreign ()
  "已在工作台外開啟的檔案，保留原狀並拒絕。"
  (tf-workspace t
    (let ((existing (find-file-noselect other)))
      (with-current-buffer existing (erase-buffer) (insert "編輯中"))
      (tf-wb-bg-rejected other)
      (should (equal (traceforge-workbench-tabs) (list (get-file-buffer first))))
      (with-current-buffer existing
        (should (equal (buffer-string) "編輯中"))
        (should (buffer-modified-p))))))

(ert-deftest tf-workbench-bg-unbound ()
  "工作台停用時不可開檔。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (tf-wb-bg-rejected other)
    (should-not (get-file-buffer other))))

(ert-deftest tf-workbench-bg-outside ()
  "拒絕已有實體檔案的專案外路徑。"
  (tf-workspace t
    (let ((outside (make-temp-file "tf-outside")))
      (unwind-protect
          (progn (tf-wb-bg-rejected outside) (should-not (get-file-buffer outside)))
        (delete-file outside)))))

(ert-deftest tf-workbench-bg-traversal ()
  "不接受指向現有檔案的相對區段。"
  (tf-workspace t
    (tf-wb-bg-rejected (concat folder "/../" (file-relative-name other root)))
    (should-not (get-file-buffer other))))

(ert-deftest tf-workbench-bg-missing ()
  "目標不存在時不建立空白緩衝區。"
  (tf-workspace t
    (delete-file other)
    (tf-wb-bg-rejected other)
    (should-not (get-file-buffer other))))

(ert-deftest tf-workbench-bg-readonly ()
  "唯讀檔案不得在背景開啟。"
  (tf-workspace t
    (let ((mode (file-modes other)))
      (unwind-protect
          (progn
            (set-file-modes other #o444)
            (should-not (file-writable-p other))
            (tf-wb-bg-rejected other)
            (should-not (get-file-buffer other)))
        (set-file-modes other mode)))))

(ert-deftest tf-workbench-bg-locals ()
  "即使外部允許區域設定，背景開檔仍停用三項設定，保留正常主模式。"
  (tf-workspace t
    (let* ((enable-local-variables t) (enable-dir-local-variables t) (enable-local-eval t)
           seen
           (find-file-hook (list (lambda () (setq seen (list enable-local-variables
                                                              enable-dir-local-variables
                                                              enable-local-eval major-mode))))))
      (should (cdr (traceforge-workbench-open-background other)))
      (should (equal seen '(nil nil nil text-mode))))))

(ert-deftest tf-workbench-bg-dialog ()
  "模擬滑鼠選單啟動時開檔需要詢問，拒絕且不顯示對話框。"
  (tf-workspace t
    (let* ((last-nonmenu-event '(mouse-1 nil))
           (use-dialog-box t) seen
           (find-file-hook (list (lambda ()
                                   (setq seen (list inhibit-interaction use-dialog-box))
                                   (when (equal seen '(t nil)) (read-string "測試"))))))
      (tf-wb-bg-rejected other)
      (should (equal seen '(t nil)))
      (should-not (get-file-buffer other)))))

(ert-deftest tf-workbench-bg-hook-error ()
  "開檔掛鉤改過文字並設關閉限制後報錯，不留檔案緩衝區且可重試。"
  (tf-workspace t
    (let* (created
           (find-file-hook (list (lambda ()
                                   (setq created (current-buffer))
                                   (insert "掛鉤")
                                   (setq-local kill-buffer-query-functions (list #'ignore))
                                   (error "開檔失敗")))))
      (tf-wb-bg-rejected other)
      (should created)
      (should-not (buffer-live-p created))
      (should-not (get-file-buffer other)))
    (should (cdr (traceforge-workbench-open-background other)))))

(ert-deftest tf-workbench-bg-quit ()
  "開檔收到中斷時清除本次新建的檔案緩衝區，繼續傳遞中斷。"
  (tf-workspace t
    (let ((find-file-hook (list (lambda () (signal 'quit nil)))))
      (should (condition-case nil (progn (traceforge-workbench-open-background other) nil)
                (quit t)))
      (should-not (get-file-buffer other)))))

(ert-deftest tf-workbench-bg-query ()
  "清理若需要詢問，不顯示對話框，不關閉分頁。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)) seen)
      (should (cdr handle))
      (with-current-buffer (car handle)
        (let ((kill-buffer-query-functions
               (list (lambda ()
                       (setq seen (list inhibit-interaction use-dialog-box))
                       (when (equal seen '(t nil)) (read-string "測試"))))))
          (should-not (traceforge-workbench-release-background handle))))
      (should (equal seen '(t nil)))
      (should (memq (car handle) (traceforge-workbench-tabs))))))

(ert-deftest tf-workbench-bg-selected ()
  "切換至暫開分頁再切回，保留該分頁與最近紀錄。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (traceforge-workbench-next)
      (should (eq (current-buffer) (car handle)))
      (traceforge-workbench-previous)
      (should-not (traceforge-workbench-release-background handle))
      (should (equal (traceforge-workbench-history) (list first other)))
      (should-not (traceforge-workbench-history t)))))

(ert-deftest tf-workbench-bg-native ()
  "經原生分頁列切換過的檔案不會自動關閉。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other))
          (start (current-buffer)))
      (should (cdr handle))
      (redisplay t)
      (tab-line-select-tab-buffer (car handle) (selected-window))
      (redisplay t)
      (should (equal (traceforge-workbench-history) (list other first)))
      (tab-line-select-tab-buffer start (selected-window))
      (redisplay t)
      (should-not (traceforge-workbench-release-background handle))
      (should (buffer-live-p (car handle))))))

(ert-deftest tf-workbench-bg-displayed ()
  "即使尚未收到畫面更新通知，也不關閉正在顯示的分頁。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (set-window-buffer (selected-window) (car handle))
      (should-not (traceforge-workbench-release-background handle))
      (should (buffer-live-p (car handle))))))

(ert-deftest tf-workbench-bg-edited ()
  "在背景改過的檔案不被清理，首次選取時帶入編輯紀錄。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle) (insert "編輯"))
      (should-not (traceforge-workbench-release-background handle))
      (should (equal (traceforge-workbench-history) (list first)))
      (traceforge-workbench-open other)
      (should (buffer-modified-p))
      (should (equal (traceforge-workbench-history t) (list other))))))

(ert-deftest tf-workbench-bg-undo ()
  "背景分頁改過再復原，清理仍須保留。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle)
        (insert "編輯") (undo-boundary) (undo-only 1)
        (should-not (buffer-modified-p)))
      (should-not (traceforge-workbench-release-background handle))
      (traceforge-workbench-next)
      (should (equal (traceforge-workbench-history t) (list other))))))

(ert-deftest tf-workbench-bg-rename ()
  "檔名已改變，舊識別物件失效。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle)
        (let ((buffer-file-name (concat other ".new")))
          (should-not (traceforge-workbench-release-background handle))))
      (should (buffer-live-p (car handle))))))

(ert-deftest tf-workbench-bg-mode ()
  "切換主模式後保留分頁。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle) (fundamental-mode))
      (should-not (traceforge-workbench-release-background handle)))))

(ert-deftest tf-workbench-bg-revert ()
  "重新載入使暫開識別物件失效。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle) (revert-buffer t t))
      (should-not (traceforge-workbench-release-background handle)))))

(ert-deftest tf-workbench-bg-stop ()
  "工作台停止後保留原緩衝區，舊識別物件失效。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (traceforge-workbench-stop)
      (should-not (traceforge-workbench-release-background handle))
      (should (buffer-live-p (car handle))))))

(ert-deftest tf-workbench-bg-reload-history ()
  "背景分頁從磁碟重讀新文字後第一次選取，不算編輯。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-temp-file other (insert "新的磁碟內容"))
      (with-current-buffer (car handle) (revert-buffer t t))
      (traceforge-workbench-next)
      (should (equal (buffer-string) "新的磁碟內容"))
      (should (equal (traceforge-workbench-history) (list other first)))
      (should-not (traceforge-workbench-history t)))))

(ert-deftest tf-workbench-bg-mode-history ()
  "切換主模式不抹去背景分頁在第一次選取前的編輯紀錄。"
  (tf-workspace t
    (let ((handle (traceforge-workbench-open-background other)))
      (should (cdr handle))
      (with-current-buffer (car handle) (insert "編輯") (fundamental-mode))
      (should (equal (traceforge-workbench-history) (list first)))
      (traceforge-workbench-next)
      (should (equal (traceforge-workbench-history t) (list other))))))

(ert-deftest tf-workbench-bg-case ()
  "家目錄大小寫不同時，開檔失敗也不留下緩衝區，並可重試。"
  (tf-workspace t
    (let* ((process-environment (copy-sequence process-environment))
           (abbreviated-home-dir nil)
           (name (concat (upcase root) (substring other (length root))))
           (home (get 'abbreviated-home-dir 'home)) created)
      (unwind-protect
          (progn
            (setenv "HOME" (directory-file-name root))
            (should (string-prefix-p "~/" (abbreviate-file-name name)))
            (let ((find-file-hook
                   (list (lambda ()
                           (setq created (current-buffer))
                           (insert "hook")
                           (error "測試開檔錯誤")))))
              (tf-wb-bg-rejected name))
            (should created)
            (should-not (buffer-live-p created))
            (should (cdr (traceforge-workbench-open-background name))))
        (put 'abbreviated-home-dir 'home home)
        (when (buffer-live-p created)
          (with-current-buffer created (set-buffer-modified-p nil))
          (kill-buffer created))))))

(defmacro tf-wb-java (text &rest body)
  "在工作台建立內容為 TEXT 的 Java 檔案，交給 BODY 開啟。"
  (declare (indent 1))
  `(tf-workspace t
     (let ((file (expand-file-name "Demo.java" root))
           (enable-local-variables nil) (enable-dir-local-variables nil))
       (with-temp-file file (insert ,text))
       (unwind-protect
           (progn ,@body)
         (when-let* ((buf (find-buffer-visiting file)))
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf))))))

(defun tf-wb-indent-state ()
  "取得 Tab 顯示寬度、輸入偏好與兩項的區域狀態。"
  (list tab-width indent-tabs-mode (local-variable-p 'tab-width) (local-variable-p 'indent-tabs-mode)))

(ert-deftest tf-workbench-indent-default ()
  "新檔、空格檔與 Tab 檔均保留文字和歷史，停用後還原區域狀態。"
  (dolist (text '("" "class Demo {\n    int n;\n}\n" "class Demo {\n\tint n;\n}\n"))
    (tf-wb-java text
      (let* ((source (find-file-noselect file))
             (before (with-current-buffer source (tf-wb-indent-state)))
             (history (buffer-local-value 'buffer-undo-list source))
             (tabs (and (string-search "\t" text) t)))
        (traceforge-workbench-open file)
        (should (eq major-mode 'java-mode))
        (should (equal (list 4 tabs t t) (tf-wb-indent-state)))
        (should (string-search (if tabs "Tab" "Spaces") (traceforge-workbench--status)))
        (should (equal text (buffer-string)))
        (should-not (buffer-modified-p))
        (should (eq history buffer-undo-list))
        (traceforge-workbench-stop)
        (with-current-buffer source (should (equal before (tf-wb-indent-state))))))))

(ert-deftest tf-workbench-indent-detect ()
  "比較行首字元，忽略空行與星號行。只看全文前五百行，保留縮小的範圍。"
  (dolist (sample (list '("x\n" nil) '("\tx\n \ty\n" nil) '("  \n * doc\n */\n\tx" t)
                        (list (concat (make-string 499 ?\n) "\tx") t)
                        (list (concat (make-string 500 ?\n) "\tx") nil)))
    (with-temp-buffer
      (insert (car sample))
      (narrow-to-region 1 2)
      (goto-char 2)
      (push-mark 1 t t)
      (should (eq (cadr sample) (traceforge-workbench-tabs-indent-p)))
      (should (equal '(1 2 2 1 t) (list (point-min) (point-max) (point) (mark) mark-active))))))

(ert-deftest tf-workbench-indent-custom ()
  "分別保留模式掛鉤設定的區域值。"
  (dolist (sample '((tab-width 6 (6 nil t t)) (indent-tabs-mode t (4 t t t))))
    (tf-wb-java "class Demo {\n    int n;\n}\n"
      (let* ((java-mode-hook (list (lambda () (set (make-local-variable (car sample)) (cadr sample)))))
             (source (find-file-noselect file))
             (before (with-current-buffer source (tf-wb-indent-state))))
        (traceforge-workbench-open file)
        (should (equal (nth 2 sample) (tf-wb-indent-state)))
        (traceforge-workbench-stop)
        (with-current-buffer source (should (equal before (tf-wb-indent-state))))))))

(ert-deftest tf-workbench-indent-background ()
  "背景分頁重讀後依新文字判斷，切換分頁不重算。"
  (tf-wb-java "class Demo {\n\tint n;\n}\n"
    (let ((source (car (traceforge-workbench-open-background file))))
      (should (equal first buffer-file-name))
      (with-current-buffer source
        (should (equal '(4 t t t) (tf-wb-indent-state)))
        (with-temp-file file (insert "class Demo {\n    int n;\n}\n"))
        (revert-buffer t t t)
        (should (equal '(4 nil t t) (tf-wb-indent-state)))
        (erase-buffer)
        (insert "\tint n;\n"))
      (traceforge-workbench-open file)
      (should (eq source (current-buffer)))
      (should-not indent-tabs-mode))))

(ert-deftest tf-workbench-indent-keys ()
  "在 Java 類別內按 Enter 或 Tab，依原文縮排，按 Ctrl+Z 復原。"
  (require 'traceforge-editing)
  (dolist (prefix '("    " "\t"))
    (tf-wb-java (concat "class Demo {\n" prefix "int n;\n}\n")
      (traceforge-workbench-open file)
      (unwind-protect
          (progn
            (traceforge-editing-mode 1)
            (goto-char (point-min))
            (end-of-line)
            (let ((before (buffer-string)))
              (execute-kbd-macro (kbd "RET"))
              (should (equal prefix (buffer-substring (line-beginning-position) (point))))
              (execute-kbd-macro (kbd "C-z"))
              (should (equal before (buffer-string))))
            (goto-char (point-min))
            (forward-line)
            (delete-horizontal-space)
            (undo-boundary)
            (execute-kbd-macro (kbd "TAB"))
            (should (looking-back prefix (line-beginning-position))))
        (traceforge-editing-mode -1)))))

(ert-deftest tf-workbench-indent-other ()
  "其他模式的分頁不接管縮排，停用時也保留使用者後來設定的值。"
  (tf-workspace t
    (dolist (mode '(text-mode go-mode python-mode))
      (with-current-buffer (find-file-noselect other)
        (setq-local major-mode mode tab-width 6 indent-tabs-mode t)
        (traceforge-workbench-open other)
        (should (equal '(6 t t t) (tf-wb-indent-state)))
        (setq-local tab-width 3 indent-tabs-mode nil)
        (traceforge-workbench-update-indent)
        (should (equal '(3 nil t t) (tf-wb-indent-state)))
        (traceforge-workbench--restore-file (current-buffer))
        (should (equal '(3 nil t t) (tf-wb-indent-state)))))))

(ert-deftest tf-workbench-indent-managed ()
  "開檔只更新一次，外掛改變設定後停止接管，停用時移除重播通知。"
  (require 'traceforge-editing)
  (tf-wb-java "\tint n;\n"
    (let ((original (symbol-function 'traceforge-workbench-update-indent)) (calls 0))
      (cl-letf (((symbol-function 'traceforge-workbench-update-indent)
                 (lambda () (cl-incf calls) (funcall original))))
        (traceforge-workbench-open file)
        (should (= 1 calls))))
    (should (memq #'traceforge-workbench-update-indent traceforge-editing-after-replay-hook))
    (setq-local indent-tabs-mode nil)
    (traceforge-workbench-update-indent)
    (should-not indent-tabs-mode)
    (setq-local indent-tabs-mode t)
    (erase-buffer)
    (insert "    int n;\n")
    (traceforge-workbench-update-indent)
    (should indent-tabs-mode)
    (traceforge-workbench-stop)
    (should-not (memq #'traceforge-workbench-update-indent traceforge-editing-after-replay-hook))))

(ert-deftest tf-workbench-terminal-menu ()
  "只在終端動作已登記時顯示入口，改鍵後沿用目前方案。"
  (tf-workspace t
    (let* ((id "ActivateTerminalToolWindow") (path '("View" "Tool Windows" "Terminal"))
           (state (traceforge-actions-snapshot)) called)
      (unwind-protect
          (progn
            (traceforge-actions-register id (lambda () (interactive) (setq called t)) '(:keys ("M-<f12>")))
            (should (equal "Alt+F12" (tf-wb-hint path)))
            (traceforge-actions-copy "終端選單")
            (traceforge-actions-bind id '("C-<f12>"))
            (should (equal "Ctrl+F12" (tf-wb-hint path)))
            (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu path))))
              (traceforge-workbench-menu))
            (should called)
            (traceforge-actions-unregister id)
            (let ((view (cdr (assoc "View" (tf-wb-groups)))))
              (should-not (assoc "Terminal" (cdr (assoc "Tool Windows" view))))))
        (traceforge-actions-restore state)
        (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id))))))

(defconst tf-wb-run-class "RunClass")
(defconst tf-wb-run-id "ActivateRunToolWindow")
(defconst tf-wb-run-label "Run 'a&b'c'")
(defconst tf-wb-run-key "Ctrl+Shift+F10")

(ert-deftest tf-workbench-run-menu ()
  "登記後才出現 Run 群組，項目順序、快捷鍵、執行及移除都跟隨動作表。"
  (tf-workspace t
    (let* ((state (traceforge-actions-snapshot)) (run '("Run" "Run"))
           (tool '("View" "Tool Windows" "Run")) calls
           (actions `(("RenameElement" "S-<f6>") ("Run" "S-<f10>") ("Stop" "C-<f2>")
                      ("Rerun" "C-<f5>") (,tf-wb-run-id "M-4"))))
      (should-not (assoc "Run" (tf-wb-groups)))
      (unwind-protect
          (progn
            (dolist (pair actions)
              (let ((id (car pair)))
                (traceforge-actions-register id (lambda () (interactive) (push id calls))
                                             (list :keys (cdr pair)))))
            (should (equal "Run" (cadr (member "Refactor" (mapcar #'car (tf-wb-groups))))))
            (should (equal (mapcar #'car (cdr (assoc "Run" (tf-wb-groups)))) '("Run" "Stop")))
            (should (equal "Shift+F10" (tf-wb-hint run)))
            (should (equal "Ctrl+F2" (tf-wb-hint '("Run" "Stop"))))
            (should (equal "Alt+4" (tf-wb-hint tool)))
            (traceforge-actions-copy "執行選單")
            (traceforge-actions-bind "Run" '("C-<f9>"))
            (should (equal "Ctrl+F9" (tf-wb-hint run)))
            (dolist (path (list run '("Run" "Stop") tool))
              (cl-letf (((symbol-function 'x-popup-menu) (lambda (_ menu) (tf-wb-path menu path))))
                (traceforge-workbench-menu)))
            (should (equal calls (list tf-wb-run-id "Stop" "Run"))))
        (traceforge-actions-restore state)
        (dolist (pair actions)
          (when (assoc (car pair) (traceforge-actions-catalog)) (traceforge-actions-unregister (car pair)))))
      (should-not (assoc "Run" (tf-wb-groups))))))

(defmacro tf-wb-run-context (&rest body)
  "在已登記執行動作的編輯區驗證 BODY。"
  (declare (indent 0))
  `(tf-wb-ctx
     (let ((buffer-file-name (expand-file-name "a&b'c.PY" root)) called)
       (tf-wb-ctx-click 4)
       (should-not (member tf-wb-run-label (mapcar #'cadr (tf-wb-ctx-items))))
       (unwind-protect
           (progn
             (traceforge-actions-register tf-wb-run-class (lambda () (interactive) (setq called (point)))
                                          '(:context editor :keys ("C-S-<f10>")))
             ,@body)
         (traceforge-actions-unregister tf-wb-run-class)))))

(ert-deftest tf-workbench-run-context ()
  "Python 腳本的執行標籤保留檔名字元，選取後使用點擊位置。"
  (tf-wb-run-context
    (dolist (suffix '(".txt" ".pyi"))
      (let ((buffer-file-name (expand-file-name (concat "a&b'c" suffix) root)))
        (tf-wb-ctx-click 4)
        (should (equal "Paste" (cadr (car (last (tf-wb-ctx-items))))))))
    (setq tf-wb-ctx-choice tf-wb-run-label)
    (tf-wb-ctx-click 5)
    (should (= called 5))
    (should (equal (mapcar #'cadr (last (tf-wb-ctx-items) 3)) (list "Paste" "--" tf-wb-run-label)))
    (should (equal tf-wb-run-key (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))
    (traceforge-actions-copy "編輯器執行")
    (traceforge-actions-bind tf-wb-run-class '("M-<f8>"))
    (tf-wb-ctx-click 4)
    (should (equal "Alt+F8" (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))))

(ert-deftest tf-workbench-run-changed ()
  "選單等待時若編輯位置改變，拒絕執行。"
  (tf-wb-run-context
    (setq tf-wb-ctx-choice tf-wb-run-label tf-wb-ctx-during (lambda () (goto-char 1)))
    (should-error (tf-wb-ctx-click 5) :type 'user-error)
    (should-not called)))

(ert-deftest tf-workbench-run-long ()
  "截短過長的檔名，沒有其他群組時不產生分隔線。"
  (tf-wb-run-context
    (traceforge-editing-mode -1)
    (traceforge-actions-unregister tf-wb-ctx-id)
    (let ((buffer-file-name (expand-file-name (concat (make-string 80 ?a) ".py") root)))
      (tf-wb-ctx-click 4)
      (should (equal (mapcar #'cadr (tf-wb-ctx-items))
                     (list (concat "Run '" (make-string (- 40 (string-width "…")) ?a) "…'")))))))

(defconst tf-wb-go-main "server/main.go")
(defconst tf-wb-go-run "Run 'go build server'")
(defconst tf-wb-go-edit "Paste")

(defvar traceforge-workbench-test-name-function)
(defconst tf-wb-test-file "server/x_test.go")
(defconst tf-wb-test-name "Test甲 in server")
(defconst tf-wb-test-label "Run 'Test甲 in server'")

(ert-deftest tf-workbench-test-point ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (traceforge-workbench-test-name-function
            (lambda () (if (= 3 (point)) tf-wb-test-name "Test乙 in server"))))
      (tf-wb-ctx-click 3)
      (should (equal tf-wb-test-label (cadr (car (last (tf-wb-ctx-items))))))
      (setq tf-wb-ctx-choice "Run 'Test乙 in server'")
      (tf-wb-ctx-click 5)
      (should (= called 5)))))

(ert-deftest tf-workbench-test-filter ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (traceforge-workbench-test-name-function
            (lambda () (push (point) called) nil)))
      (tf-wb-ctx-click 3)
      (should (equal called '(3)))
      (dolist (result '(nil "" "  " t))
        (setq traceforge-workbench-test-name-function (lambda () result))
        (tf-wb-ctx-click 4)
        (should (equal tf-wb-go-edit (cadr (car (last (tf-wb-ctx-items))))))))))

(ert-deftest tf-workbench-test-width ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (traceforge-workbench-test-name-function (lambda () (make-string 64 ?x))))
      (tf-wb-ctx-click 4)
      (should (equal (cadr (car (last (tf-wb-ctx-items))))
                     (concat "Run '" (make-string (- 40 (string-width "…")) ?x) "…'"))))))

(ert-deftest tf-workbench-test-scope ()
  (tf-wb-run-context
    (let ((traceforge-workbench-test-name-function (lambda () (push buffer-file-name called) tf-wb-test-name)))
      (dolist (file (list tf-wb-go-main "a.py" "Main.java" "x_TEST.go" "b.PY" tf-wb-test-file))
        (let ((buffer-file-name (expand-file-name file root)))
          (tf-wb-ctx-click 4)))
      (should (equal called (mapcar (lambda (name) (expand-file-name name root))
                                    (list tf-wb-test-file "b.PY" "a.py")))))))

(ert-deftest tf-workbench-test-python-fallback ()
  (tf-wb-run-context
    (let ((traceforge-workbench-test-name-function nil))
      (dolist (value '(absent nil "" "  " t))
        (setq traceforge-workbench-test-name-function
              (unless (eq value 'absent) (lambda () (push (point) called) value)))
        (tf-wb-ctx-click 3)
        (should (equal tf-wb-run-label (cadr (car (last (tf-wb-ctx-items)))))))
      (should (equal called '(3 3 3 3))))))

(ert-deftest tf-workbench-test-python-point ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name "ledger.py" root))
           (name "Unittests for ledger.Ledger.test_fee")
           (traceforge-workbench-test-name-function
            (lambda ()
              (should (= (point) 5))
              (should (use-region-p))
              (goto-char 1)
              (set-mark 4)
              (setq mark-active nil)
              name)))
      (goto-char 5)
      (set-mark 2)
      (setq mark-active t tf-wb-ctx-choice (format "Run '%s'" name))
      (tf-wb-ctx-click 3)
      (should (equal (list called (point) (mark) mark-active) '(5 5 2 t)))
      (setq tf-wb-ctx-choice nil
            traceforge-workbench-test-name-function (lambda () (make-string 64 ?y)))
      (tf-wb-ctx-click 6)
      (should (equal (cadr (car (last (tf-wb-ctx-items))))
                     (concat "Run '" (make-string (- 40 (string-width "…")) ?y) "…'"))))))

(ert-deftest tf-workbench-test-region ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (traceforge-workbench-test-name-function
            (lambda () (push (list (point) (use-region-p)) called) tf-wb-test-name)))
      (goto-char 5)
      (set-mark 2)
      (setq mark-active t)
      (tf-wb-ctx-click 3)
      (should (equal called '((5 t))))
      (tf-wb-ctx-click 6)
      (should (equal (car called) '(6 nil))))))

(ert-deftest tf-workbench-test-restore ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (original (current-buffer))
           (traceforge-workbench-test-name-function
            (lambda ()
              (set-mark 4)
              (goto-char 1)
              (setq mark-active nil)
              (set-buffer (get-buffer "*Messages*"))
              tf-wb-test-name)))
      (goto-char 5)
      (set-mark 2)
      (setq mark-active t tf-wb-ctx-choice tf-wb-test-label)
      (tf-wb-ctx-click 3)
      (should (eq original (current-buffer)))
      (should (equal (list called (point) (mark) mark-active) '(5 5 2 t))))))

(ert-deftest tf-workbench-test-error ()
  (tf-wb-run-context
    (let* ((buffer-file-name (expand-file-name tf-wb-test-file root))
           (traceforge-workbench-test-name-function
            (lambda () (goto-char 1) (set-mark 4) (setq mark-active nil) (error "無法取得名稱"))))
      (goto-char 5)
      (set-mark 2)
      (setq mark-active t)
      (should-error (traceforge-workbench-context-menu (tf-wb-ctx-event 3)))
      (should (equal (list (point) (mark) mark-active) '(5 2 t))))))

(ert-deftest tf-workbench-go-package ()
  "同一目錄顯示相同名稱，動作接收點擊位置並依鍵位方案顯示。"
  (tf-wb-run-context
    (dolist (file (list tf-wb-go-main "server/util.go"))
      (let ((buffer-file-name (expand-file-name file root)))
        (tf-wb-ctx-click 4)
        (should (equal (mapcar #'cadr (last (tf-wb-ctx-items) 3))
                       (list tf-wb-go-edit "--" tf-wb-go-run)))
        (should (equal tf-wb-run-key (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))))
    (let ((buffer-file-name (expand-file-name tf-wb-go-main root)))
      (traceforge-actions-copy "套件執行")
      (traceforge-actions-bind tf-wb-run-class '("M-<f9>"))
      (setq tf-wb-ctx-choice tf-wb-go-run)
      (tf-wb-ctx-click 5)
      (should (equal "Alt+F9" (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))
      (should (= called 5)))))

(ert-deftest tf-workbench-go-filter ()
  "只有候選檔案出現套件執行項目，省略時不留下分隔線。"
  (tf-wb-run-context
    (dolist (file '("x_test.go" ".x.go" "_x.go" "main.GO" "go.mod" "go.work"))
      (let ((buffer-file-name (expand-file-name file root)))
        (tf-wb-ctx-click 4)
        (should (equal tf-wb-go-edit (cadr (car (last (tf-wb-ctx-items))))))))
    (let ((buffer-file-name (expand-file-name "中文 & O'Hara/x.go" root)))
      (tf-wb-ctx-click 4)
      (should (equal "Run 'go build 中文 & O'Hara'" (cadr (car (last (tf-wb-ctx-items)))))))))

(ert-deftest tf-workbench-go-cold ()
  "即使沒有實際的來源檔，顯示右鍵選單也不載入工具、不建立程序或暫存檔。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-go-main root))
          (before (process-list))
          (fail (lambda (&rest _) (ert-fail "選單不應建立程序或暫存檔"))))
      (should-not (featurep 'traceforge-run-go))
      (cl-letf (((symbol-function 'make-process) fail)
                ((symbol-function 'call-process) fail)
                ((symbol-function 'make-temp-file) fail))
        (tf-wb-ctx-click 4))
      (should (member tf-wb-go-run (mapcar #'cadr (tf-wb-ctx-items))))
      (should (equal before (process-list)))
      (should-not (featurep 'traceforge-run-go)))))

(ert-deftest tf-workbench-go-availability ()
  "動作不可用時停用，未登記時移除。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-go-main root))
          (available (symbol-function 'traceforge-actions-available-p)))
      (cl-letf (((symbol-function 'traceforge-actions-available-p)
                 (lambda (id) (and (not (equal id tf-wb-run-class)) (funcall available id)))))
        (tf-wb-ctx-click 4)
        (let ((item (car (last (tf-wb-ctx-items)))))
          (should (equal tf-wb-go-run (cadr item)))
          (should-not (nth 2 item))
          (should (plist-member (nthcdr 3 item) :enable))
          (should-not (plist-get (nthcdr 3 item) :enable))))
      (let ((catalog (remove (assoc tf-wb-run-class (traceforge-actions-catalog))
                             (traceforge-actions-catalog))))
        (cl-letf (((symbol-function 'traceforge-actions-catalog) (lambda () catalog)))
          (tf-wb-ctx-click 4)
          (should (equal tf-wb-go-edit (cadr (car (last (tf-wb-ctx-items)))))))))))

(ert-deftest tf-workbench-go-changed ()
  "選單等待期間移動游標或修改文件均不得執行。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-go-main root)))
      (tf-wb-ctx-click 4)
      (should (member tf-wb-go-run (mapcar #'cadr (tf-wb-ctx-items))))
      (setq tf-wb-ctx-choice tf-wb-go-run)
      (dolist (change (list (lambda () (goto-char 1)) (lambda () (save-excursion (insert "x")))))
        (setq tf-wb-ctx-during change)
        (should-error (tf-wb-ctx-click 5) :type 'user-error)
        (should-not called)))))

(ert-deftest tf-workbench-go-long ()
  "建置命令前綴計入四十欄上限。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name (concat (make-string 80 ?a) "/x.go") root)))
      (tf-wb-ctx-click 4)
      (should (equal (cadr (car (last (tf-wb-ctx-items))))
                     (concat "Run 'go build " (make-string (- 40 (string-width "go build …")) ?a) "…'"))))))

(defconst tf-wb-java-main "src/sample/Main.java")
(defconst tf-wb-java-run "Run 'Main'")

(ert-deftest tf-workbench-java-class ()
  "執行名稱只取類別檔名，顯示目前快捷鍵並使用點擊位置。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-java-main root)))
      (tf-wb-ctx-click 4)
      (should (equal (mapcar #'cadr (last (tf-wb-ctx-items) 3))
                     (list tf-wb-go-edit "--" tf-wb-java-run)))
      (should (equal tf-wb-run-key (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))
      (traceforge-actions-copy "執行主類別")
      (traceforge-actions-bind tf-wb-run-class '("M-<f9>"))
      (setq tf-wb-ctx-choice tf-wb-java-run)
      (tf-wb-ctx-click 5)
      (should (equal "Alt+F9" (plist-get (nthcdr 3 (car (last (tf-wb-ctx-items)))) :keys)))
      (should (= called 5)))))

(ert-deftest tf-workbench-java-filter ()
  "描述檔、建置檔和大寫副檔名不顯示執行項目或分隔線。"
  (tf-wb-run-context
    (dolist (file '("Main.JAVA" "src/package-info.java" "module-info.java" "pom.xml" "build.gradle"))
      (let ((buffer-file-name (expand-file-name file root)))
        (tf-wb-ctx-click 4)
        (should (equal tf-wb-go-edit (cadr (car (last (tf-wb-ctx-items))))))))
    (let ((buffer-file-name (expand-file-name "src/範例/主程式.java" root)))
      (tf-wb-ctx-click 4)
      (should (equal "Run '主程式'" (cadr (car (last (tf-wb-ctx-items)))))))))

(ert-deftest tf-workbench-java-long ()
  "依顯示欄數縮短中文名稱。"
  (tf-wb-run-context
    (let* ((name (make-string 50 ?甲))
           (buffer-file-name (expand-file-name (concat name ".java") root)))
      (tf-wb-ctx-click 4)
      (should (equal (cadr (car (last (tf-wb-ctx-items))))
                     (concat "Run '" (truncate-string-to-width name 40 nil nil "…") "'"))))))

(ert-deftest tf-workbench-java-cold ()
  "即使沒有實際的來源檔，顯示右鍵選單也不載入工具、不建立程序或暫存檔。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-java-main root))
          (before (process-list))
          (fail (lambda (&rest _) (ert-fail "選單不應建立程序或暫存檔"))))
      (should-not (featurep 'traceforge-run-java))
      (cl-letf (((symbol-function 'make-process) fail)
                ((symbol-function 'call-process) fail)
                ((symbol-function 'make-temp-file) fail)
                ((symbol-function 'make-directory) fail))
        (tf-wb-ctx-click 4))
      (should (member tf-wb-java-run (mapcar #'cadr (tf-wb-ctx-items))))
      (should (equal before (process-list)))
      (should-not (featurep 'traceforge-run-java)))))

(ert-deftest tf-workbench-java-availability ()
  "動作不可用時停用，未登記時移除。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-java-main root))
          (available (symbol-function 'traceforge-actions-available-p)))
      (cl-letf (((symbol-function 'traceforge-actions-available-p)
                 (lambda (id) (and (not (equal id tf-wb-run-class)) (funcall available id)))))
        (tf-wb-ctx-click 4)
        (let ((item (car (last (tf-wb-ctx-items)))))
          (should (equal tf-wb-java-run (cadr item)))
          (should-not (nth 2 item))
          (should (plist-member (nthcdr 3 item) :enable))
          (should-not (plist-get (nthcdr 3 item) :enable))))
      (let ((catalog (remove (assoc tf-wb-run-class (traceforge-actions-catalog))
                             (traceforge-actions-catalog))))
        (cl-letf (((symbol-function 'traceforge-actions-catalog) (lambda () catalog)))
          (tf-wb-ctx-click 4)
          (should (equal tf-wb-go-edit (cadr (car (last (tf-wb-ctx-items)))))))))))

(ert-deftest tf-workbench-java-changed ()
  "選單等待期間移動游標或修改文件均不得執行。"
  (tf-wb-run-context
    (let ((buffer-file-name (expand-file-name tf-wb-java-main root)))
      (tf-wb-ctx-click 4)
      (should (member tf-wb-java-run (mapcar #'cadr (tf-wb-ctx-items))))
      (setq tf-wb-ctx-choice tf-wb-java-run)
      (dolist (change (list (lambda () (goto-char 1)) (lambda () (save-excursion (insert "x")))))
        (setq tf-wb-ctx-during change)
        (should-error (tf-wb-ctx-click 5) :type 'user-error)
        (should-not called)))))

(defconst tf-wb-progress-text "正在建置 %b 100%" "測試狀態列文字不解讀百分號。")
(defconst tf-wb-progress-label "取消" "進度按鈕。")

(defun tf-wb-progress-pos (char)
  "在編輯窗格狀態列從左向右找出 CHAR 的實際位置。"
  (redisplay t)
  (let* ((window (traceforge-workbench-editor-window))
         (y (- (window-pixel-height window) (/ (window-mode-line-height window) 2))))
    (should
     (cl-loop for x from 0 below (window-pixel-width window) by 3
              for pos = (posn-at-x-y x y window t)
              for hit = (and (eq (posn-area pos) 'mode-line) (posn-string pos))
              when (and hit (eq char (aref (car hit) (cdr hit)))) return pos))))

(defun tf-wb-progress-prop (pos property)
  "取得狀態列 POS 上的 PROPERTY。"
  (pcase-let ((`(,line . ,index) (posn-string pos)))
    (get-text-property index property line)))

(defun tf-wb-progress-click (pos)
  "以狀態列 POS 的左鍵事件查詢命令並執行。"
  ;; 鍵盤巨集的合成事件可能派給正文。這裡只驗證座標對應的命令與行為，不涵蓋實體滑鼠派送。
  (let* ((last-input-event (list 'mouse-1 pos))
         (command (key-binding (vector 'mode-line last-input-event) nil nil pos)))
    (when (commandp command) (call-interactively command nil (vector last-input-event)))))

(ert-deftest tf-workbench-progress-render ()
  "進度取代路徑，保留右側資訊，移除時恢復目前文件的狀態列。"
  (tf-workspace t
    (let* ((before (format-mode-line mode-line-format))
           (text (propertize tf-wb-progress-text 'display "錯誤" 'help-echo "錯誤" 'keymap (make-sparse-keymap)))
           (remove (traceforge-workbench-progress text #'ignore))
           (status (format-mode-line mode-line-format)))
      (should (string-search (concat tf-wb-progress-label "  ·  " tf-wb-progress-text) status))
      (should-not (string-search "檔案.txt" status))
      (should (string-suffix-p (substring before (string-search "1:1" before)) status))
      (dolist (prop '(display keymap help-echo mouse-face pointer))
        (should-not (get-text-property (string-search tf-wb-progress-text status) prop status)))
      (traceforge-workbench-open other)
      (should (string-search tf-wb-progress-text (format-mode-line mode-line-format)))
      (traceforge-workbench-open first)
      (funcall remove)
      (should (equal before (format-mode-line mode-line-format))))))

(ert-deftest tf-workbench-progress-mouse ()
  "兩種介面主題下只有按鈕可取消，不搶下方工具焦點，拖曳不調整高度。"
  (tf-wb-bottom
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id main)
    (let ((origin (selected-window)) (calls 0))
      (traceforge-workbench-progress tf-wb-progress-text (lambda () (cl-incf calls)))
      (should (eq main (window-buffer origin)))
      (unwind-protect
          (dolist (theme '("Islands Dark" "Islands Light"))
            (traceforge-appearance-preview (list :theme theme))
            (let* ((start (tf-wb-progress-pos ?取)) (end (tf-wb-progress-pos ?正))
                   (height (window-pixel-height center)) (before calls))
              (should (tf-wb-progress-prop start 'mouse-face))
              (should (tf-wb-progress-prop start 'help-echo))
              (should (eq 'hand (tf-wb-progress-prop start 'pointer)))
              (dolist (event (list (list 'down-mouse-1 start) (list 'drag-mouse-1 start end)))
                (let* ((last-input-event event)
                       (command (key-binding (vector 'mode-line event) nil nil start)))
                  (should (eq command #'ignore))
                  (call-interactively command)))
              (should (= height (window-pixel-height center)))
              (tf-wb-progress-click end)
              (should (= calls before))
              (select-window origin)
              (should (eq main (window-buffer (selected-window))))
              (tf-wb-progress-click (tf-wb-progress-pos ?消))
              (should (= calls (1+ before)))
              (should (eq origin (selected-window)))
              (should (tf-wb-progress-pos ?取))))
        (traceforge-appearance-cancel)))))

(ert-deftest tf-workbench-progress-narrow ()
  "縮小視窗且檔案路徑過長時，取消按鈕仍可操作。"
  (tf-workspace t
    (let ((width (frame-width)) (height (frame-height)) clicked
          (buffer-file-name (expand-file-name (make-string 150 ?a) root)))
      (unwind-protect
          (progn
            (set-frame-size nil 84 height)
            (sit-for 0.2)
            (should (< (frame-width) width))
            (traceforge-workbench-progress tf-wb-progress-text (lambda () (setq clicked t)))
            (should (tf-wb-progress-pos ?取))
            (tf-wb-progress-click (tf-wb-progress-pos ?消))
            (should clicked))
        (set-frame-size nil width height)
        (sit-for 0.2)))))

(ert-deftest tf-workbench-progress-owner ()
  "舊進度移除後，舊按鈕及舊移除函式都失效。"
  (tf-workspace t
    (let* (old new
           (remove (traceforge-workbench-progress tf-wb-progress-text (lambda () (setq old t))))
           (button (tf-wb-progress-pos ?消))
           (click (lookup-key (tf-wb-progress-prop button 'keymap) [mode-line mouse-1])))
      (funcall remove)
      (traceforge-workbench-progress tf-wb-progress-text (lambda () (setq new t)))
      (funcall remove)
      (call-interactively click)
      (should-not (or old new))
      (tf-wb-progress-click (tf-wb-progress-pos ?消))
      (should new))))

(ert-deftest tf-workbench-progress-invalid ()
  "無效文字、取消函式或第二項工作不得占用或覆蓋狀態列。"
  (should-error (traceforge-workbench-progress tf-wb-progress-text #'ignore) :type 'user-error)
  (tf-workspace t
    (dolist (bad '(nil 1 "" "  " "abc\n" "abc\t" "abc\u0085"))
      (should-error (traceforge-workbench-progress bad #'ignore) :type 'user-error))
    (should-error (traceforge-workbench-progress tf-wb-progress-text nil) :type 'user-error)
    (traceforge-workbench-progress tf-wb-progress-text #'ignore)
    (should-error (traceforge-workbench-progress "另一項" #'ignore) :type 'user-error)
    (should (string-search tf-wb-progress-text (format-mode-line mode-line-format)))))

(ert-deftest tf-workbench-progress-stop ()
  "歡迎頁隱藏進度。停用通知後才清除，重新啟用可再次登記。"
  (tf-workspace nil
    (let (called visible blocked)
      (traceforge-workbench-progress tf-wb-progress-text (lambda () (setq called t)))
      (traceforge-workbench-focus)
      (should-not (string-search tf-wb-progress-text (format-mode-line mode-line-format)))
      (traceforge-workbench-open first)
      (tf-wb-on-stop
          (list (lambda ()
                  (setq visible (string-search tf-wb-progress-text (format-mode-line mode-line-format)))
                  (setq blocked (condition-case nil (progn (traceforge-workbench-progress "停止中" #'ignore) nil)
                                  (user-error t)))))
        (traceforge-workbench-stop))
      (should (and visible blocked (not called)))
      (traceforge-workbench-start root (find-file-noselect first))
      (should-not (string-search tf-wb-progress-text (format-mode-line mode-line-format)))
      (should (functionp (traceforge-workbench-progress tf-wb-progress-text #'ignore))))))

(defun tf-wb-preview-pane (name)
  "建立唯讀的預覽緩衝區 NAME。"
  (let ((buffer (generate-new-buffer name)))
    (with-current-buffer buffer
      (insert name)
      (special-mode))
    buffer))

(defmacro tf-wb-preview (&rest body)
  "提供兩對預覽緩衝區與清理次數，執行 BODY。"
  (declare (indent 0))
  `(let* ((lhs (tf-wb-preview-pane " *左*"))
          (rhs (tf-wb-preview-pane " *右*"))
          (alt-l (tf-wb-preview-pane " *新左*"))
          (alt-r (tf-wb-preview-pane " *新右*"))
          (released 0) (release (lambda () (cl-incf released)))
          (edit (traceforge-workbench-editor-window))
          (original (window-buffer edit)))
     (unwind-protect
         (progn ,@body)
       (dolist (panel (list lhs rhs alt-l alt-r))
         (when (buffer-live-p panel) (kill-buffer panel))))))

(defun tf-wb-preview-tab ()
  "從當前緩衝區的分頁列取得最後一個項目。"
  (car (last (funcall tab-line-tabs-function))))

(defun tf-wb-preview-layout (edit lhs rhs)
  "核對 EDIT 顯示 LHS，右側顯示 RHS，兩側形成完整的一欄。"
  (redisplay t)
  (let ((right (get-buffer-window rhs)))
    (should (window-live-p right))
    (should (eq (window-buffer edit) lhs))
    (should (eq (window-parent edit) (window-parent right)))
    (should (eq (window-next-sibling edit) right))
    (should (eq (traceforge-workbench--column) (window-parent edit)))
    (should (window-dedicated-p right))
    (should (> (window-tab-line-height edit) 0))
    (should (= (window-tab-line-height edit) (window-tab-line-height right)))
    (should (= (window-mode-line-height edit) (window-mode-line-height right) 0))))

(ert-deftest tf-workbench-preview-files ()
  (tf-workspace t
    (tf-wb-preview
      (insert "未儲存")
      (redisplay t)
      (let ((history (copy-tree (traceforge-workbench-history)))
            (tabs-height (window-tab-line-height edit))
            (status-height (window-mode-line-height edit))
            (text (buffer-string)) (width (window-pixel-width edit)))
        (traceforge-workbench-show-preview "差異 50%" lhs rhs release)
        (should (eq (current-buffer) rhs))
        (tf-wb-preview-layout edit lhs rhs)
        (should (equal (traceforge-workbench-tabs) (list original)))
        (should (equal history (traceforge-workbench-history)))
        (dolist (win (list edit (get-buffer-window rhs)))
          (with-selected-window win
            (should-not buffer-file-name)
            (should buffer-read-only)
            (should-not (traceforge-workbench--context))
            (should-not (bound-and-true-p traceforge-actions--editor))
            (should-not (bound-and-true-p eglot--managed-mode))))
        (tf-wb-key "M-<left>")
        (should (eq original (current-buffer)))
        (should (equal (buffer-string) text))
        (should (buffer-modified-p))
        (should-not (get-buffer-window rhs))
        (redisplay t)
        (should (= width (window-pixel-width edit)))
        (should (= tabs-height (window-tab-line-height edit)))
        (should (= status-height (window-mode-line-height edit)))
        (let ((tab (tf-wb-preview-tab)))
          (should (string-search "差異 50%" (alist-get 'name tab)))
          (funcall (alist-get 'select tab)))
        (should (eq rhs (current-buffer)))
        (tf-wb-key "M-<right>")
        (should (eq original (current-buffer)))
        (tf-wb-key "M-<right>")
        (should (eq rhs (current-buffer)))
        (should (= released 0))
        (traceforge-workbench-open other)
        (should (equal (traceforge-workbench-tabs) (list original (current-buffer))))
        (should-not (get-buffer-window rhs))
        (let ((options nil))
          (cl-letf (((symbol-function 'completing-read)
                     (lambda (_prompt choices &rest _) (setq options choices) (car choices))))
            (traceforge-workbench--open-files))
          (should (equal options (mapcar #'buffer-name (traceforge-workbench-tabs)))))
        (traceforge-workbench-show-preview "同頁" lhs rhs #'ignore)
        (tf-wb-key "C-<f4>")
        (should (= released 1))
        (should (equal buffer-file-name other))
        (should-not (get-buffer-window rhs))
        (should (buffer-modified-p original))))))

(ert-deftest tf-workbench-preview-empty ()
  (tf-workspace nil
    (tf-wb-preview
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (should-not (traceforge-workbench-tabs))
      (should-not (traceforge-workbench-history))
      (tf-wb-key "M-<right>")
      (tf-wb-preview-layout edit lhs rhs)
      (tf-wb-key "C-<f4>")
      (should (eq major-mode 'traceforge-workbench-welcome-mode))
      (should (= released 1)))))

(ert-deftest tf-workbench-preview-cancel ()
  (tf-workspace t
    (tf-wb-preview
      (insert "改")
      (traceforge-workbench-show-preview "未儲存" lhs rhs release)
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
        (traceforge-workbench-close original))
      (should (eq rhs (current-buffer)))
      (should (buffer-modified-p original))
      (tf-wb-key "M-<left>")
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'discard)))
        (tf-wb-key "C-<f4>"))
      (should (eq rhs (current-buffer)))
      (should-not (traceforge-workbench-tabs))
      (traceforge-workbench-close-preview lhs)
      (should (= released 1))
      (should (eq major-mode 'traceforge-workbench-welcome-mode)))))

(ert-deftest tf-workbench-preview-bar ()
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-preview
        (traceforge-workbench-show-preview "預覽" lhs rhs release)
        (traceforge-workbench-open first)
        (let ((row (traceforge-workbench-show-bar query)))
          (with-selected-window row
            (funcall (alist-get 'select (tf-wb-preview-tab))))
          (should-not (window-live-p row))
          (should (equal events '(nil)))
          (tf-wb-preview-layout edit lhs rhs))
        (traceforge-workbench-open first)
        (let ((row (traceforge-workbench-show-bar query)))
          (select-window row)
          (funcall (alist-get 'close (tf-wb-preview-tab)))
          (should (eq row (selected-window)))
          (should (eq original (window-buffer edit)))
          (should (= released 1)))))))

(ert-deftest tf-workbench-preview-validation ()
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-preview
        (let ((row (traceforge-workbench-show-bar query)))
          (select-window row)
          (with-current-buffer query (setq buffer-read-only t))
          (dolist (args (list (list "" lhs rhs release) (list "壞\n標題" lhs rhs release)
                              (list "檔案" original rhs release) (list "重複" lhs lhs release)
                              (list "函式" lhs rhs 1) (list "欄位" query rhs release)))
            (should-error (apply #'traceforge-workbench-show-preview args) :type 'user-error))
          (with-current-buffer lhs (setq buffer-read-only nil))
          (should-error (traceforge-workbench-show-preview "可寫" lhs rhs release) :type 'user-error)
          (with-current-buffer lhs (setq buffer-read-only t))
          (cl-letf (((symbol-function 'traceforge-workbench--preview-space-p) #'ignore))
            (should-error (traceforge-workbench-show-preview "太窄" lhs rhs release) :type 'user-error))
          (should (eq row (selected-window)))
          (should (eq original (window-buffer edit)))
          (should (= released 0)))))))

(ert-deftest tf-workbench-preview-replace ()
  (tf-workspace t
    (tf-wb-preview
      (let (observed)
        (traceforge-workbench-show-preview
         "第一頁" lhs rhs
         (lambda ()
           (setq observed (and (eq alt-l (window-buffer edit)) (get-buffer-window alt-r)))
           (funcall release)))
        (dolist (pair (list (list lhs alt-r) (list alt-l rhs) (list rhs lhs)))
          (should-error (traceforge-workbench-show-preview "重疊" (car pair) (cadr pair) #'ignore)
                        :type 'user-error))
        (should (eq rhs (current-buffer)))
        (traceforge-workbench-show-preview "第二頁" alt-l alt-r release)
        (should (window-live-p observed)))
      (should (= released 1))
      (traceforge-workbench-close-preview lhs)
      (tf-wb-preview-layout edit alt-l alt-r)
      (should-not (get-buffer-window rhs))
      (traceforge-workbench-close-preview alt-l)
      (traceforge-workbench-close-preview alt-l)
      (should (= released 2))
      (should (eq original (window-buffer edit))))))

(ert-deftest tf-workbench-preview-reenter ()
  (tf-workspace t
    (tf-wb-preview
      (traceforge-workbench-show-preview
       "第一頁" lhs rhs
       (lambda ()
         (funcall release)
         (traceforge-workbench-close-preview lhs)
         (traceforge-workbench-show-preview "第二頁" alt-l alt-r release)
         (error "測試清理失敗")))
      (traceforge-workbench-close-preview lhs)
      (should (= released 1))
      (tf-wb-preview-layout edit alt-l alt-r)
      (traceforge-workbench-close-preview alt-l)
      (should (= released 2)))))

(ert-deftest tf-workbench-preview-kill ()
  (tf-workspace t
    (dolist (side '(left right hidden))
      (tf-wb-preview
        (traceforge-workbench-show-preview "預覽" lhs rhs release)
        (when (eq side 'hidden) (traceforge-workbench-open first))
        (kill-buffer (if (eq side 'left) lhs rhs))
        (should (= released 1))
        (should (eq original (window-buffer edit)))
        (should (equal (traceforge-workbench-tabs) (list original)))
        (should-not (get-buffer-window (if (eq side 'left) rhs lhs)))))))

(ert-deftest tf-workbench-stop-query-veto ()
  "拒絕時保留工具、預覽、文件和焦點。區域值不能略過全域檢查。"
  (tf-wb-bottom
    (tf-wb-preview
      (insert "修改")
      (tf-wb-register-bottom)
      (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (let* ((focus (selected-window))
             (layout (current-window-configuration))
             (tools (traceforge-workbench-tools))
             events allow
             (traceforge-workbench-stop-query-functions
              (list (lambda () (push 'first events) t)
                    (lambda () (push 'check events) allow)
                    (lambda () (push 'last events) t))))
        (tf-wb-on-stop (list (lambda () (push 'cleanup events)))
          (setq-local traceforge-workbench-stop-query-functions nil)
          (should-not (traceforge-workbench-stop))
          (should (equal events '(check first)))
          (should (eq focus (selected-window)))
          (should (compare-window-configurations layout (current-window-configuration)))
          (should (equal tools (traceforge-workbench-tools)))
          (should (get-buffer-window main))
          (should (traceforge-actions-find "M-1"))
          (should (zerop released))
          (tf-wb-preview-layout edit lhs rhs)
          (should (buffer-modified-p original))
          (should (equal (with-current-buffer original (buffer-string)) "修改甲"))
          (setq allow t events nil)
          (should (eq t (traceforge-workbench-stop)))
          (should-not (traceforge-workbench-stop))
          (should (equal events '(cleanup last check first)))
          (should (= released 1)))))))

(ert-deftest tf-workbench-stop-query-reentry ()
  "詢問與清理期間拒絕再入，未啟動時不詢問。"
  (tf-workspace t
    (let* (events nested
           (callback (lambda ()
                       (push traceforge-workbench--stopping events)
                       (when (< (length events) 4)
                         (push (traceforge-workbench-stop) nested)
                         (push (traceforge-workbench-rollback-start) nested))
                       t))
           (traceforge-workbench-stop-query-functions (list callback)))
      (tf-wb-on-stop (list callback)
        (should (traceforge-workbench-stop))
        (should-not (traceforge-workbench-stop))
        (should-not (traceforge-workbench-rollback-start))
        (should (equal events '(t nil)))
        (should (equal nested '(nil nil nil nil)))))))

(ert-deftest tf-workbench-stop-query-failure ()
  "錯誤與取消都中止詢問，指出函式與原因，之後仍可停用。"
  (tf-workspace t
    (let ((file (current-buffer)) events)
      (tf-wb-on-stop (list (lambda () (push 'cleanup events)))
        (dolist (case (list (cons #'tf-wb-stop-error tf-wb-stop-error)
                            (cons #'tf-wb-stop-quit (error-message-string '(quit)))))
          (let ((start (with-current-buffer (messages-buffer) (point-max)))
                (traceforge-workbench-stop-query-functions
                 (list (car case) (lambda () (push 'later events)))))
            (should-not (traceforge-workbench-stop))
            (should-not events)
            (should (eq file (window-buffer (traceforge-workbench-editor-window))))
            (let ((text (with-current-buffer (messages-buffer)
                          (buffer-substring-no-properties start (point-max)))))
              (should (string-search (symbol-name (car case)) text))
              (should (string-search (cdr case) text)))))
        (should (traceforge-workbench-stop))
        (should (equal events '(cleanup)))))))

(ert-deftest tf-workbench-stop-query-rollback ()
  "撤回失敗的啟動不詢問。途中若已停止，保留原始錯誤且不重複清理。"
  (tf-workspace t
    (let ((file (current-buffer)) (failure '(error "測試初始化失敗")))
      (traceforge-workbench-stop)
      (dolist (early '(nil t))
        (let* (events
               (traceforge-workbench-stop-query-functions
                (list (lambda () (push 'query events) early))))
          (tf-wb-on-stop (list (lambda () (push 'cleanup events)))
            (cl-letf (((symbol-function 'traceforge-workbench--make-tree)
                       (lambda ()
                         (when early (traceforge-workbench-stop))
                         (signal (car failure) (cdr failure)))))
              (should (equal failure (should-error (traceforge-workbench-start root file)))))
            (should-not (traceforge-workbench-editor-window))
            (should (one-window-p t))
            (should (equal events (if early '(cleanup query) '(cleanup))))))))))

(ert-deftest tf-workbench-preview-stop ()
  (tf-workspace t
    (tf-wb-preview
      (let (blocked)
        (traceforge-workbench-show-preview
         "預覽" lhs rhs
         (lambda ()
           (funcall release)
           (setq blocked (condition-case nil
                             (traceforge-workbench-show-preview "停用" alt-l alt-r #'ignore)
                           (user-error 'blocked)))
           (signal 'quit nil)))
        (traceforge-workbench-stop)
        (should (eq blocked 'blocked))
        (should (= released 1))
        (should-not (get-buffer-window rhs))
        (should (buffer-live-p original))
        (traceforge-workbench-start root original)
        (should (equal (traceforge-workbench-tabs) (list original)))
        (should (= 1 (length (funcall tab-line-tabs-function))))))))

(ert-deftest tf-workbench-preview-click ()
  "原生分頁處理完滑鼠事件並還原點擊前的視窗後，仍須聚焦右側。"
  (tf-workspace t
    (tf-wb-preview
      (traceforge-workbench-show-preview "差異測試" lhs rhs release)
      (traceforge-workbench-open first)
      (redisplay t)
      (let* ((name (format-mode-line tab-line-format))
             (at (string-search "差異測試" name))
             (event (list 'mouse-1 (list edit 'tab-line '(20 . 10) 0
                                        (cons (substring name at (+ at 3)) 0))))
             (this-command 'tab-line-select-tab))
        (should (get-text-property at 'tab name))
        (tab-line-select-tab event)
        (run-hooks 'post-command-hook)
        (should (eq (selected-window) (get-buffer-window rhs)))
        (should (eq rhs (current-buffer)))
        ;; 按下時切到預覽，放開時使用重繪後的分頁列。
        (redisplay t)
        (let* ((line (format-mode-line (window-parameter edit 'tab-line-format) nil edit lhs))
               (map (get-text-property (string-search "差異測試" line) 'keymap line)))
          (should (eq (lookup-key map [tab-line mouse-1]) #'ignore))
          (should (eq (lookup-key map [tab-line down-mouse-1]) #'tab-line-select-tab))
          (should-not (lookup-key tab-line-tab-map [tab-line mouse-1])))))))

(ert-deftest tf-workbench-preview-kill-owner ()
  (tf-workspace t
    (dolist (side '(left right))
      (tf-wb-preview
        (let ((target (if (eq side 'left) lhs rhs)) observed)
          (with-current-buffer target
            (add-hook 'kill-buffer-hook (lambda () (setq observed (current-buffer))) nil t))
          (traceforge-workbench-show-preview "預覽" lhs rhs release)
          (kill-buffer target)
          (should (eq observed target))
          (should (= released 1)))))))

(ert-deftest tf-workbench-preview-native-bar ()
  (tf-workspace t
    (tf-wb-fields
      (tf-wb-preview
        (redisplay t)
        (let ((tabs-height (window-tab-line-height edit))
              (status-height (window-mode-line-height edit)))
          (traceforge-workbench-show-preview "預覽" lhs rhs release)
          (traceforge-workbench-open first)
          (traceforge-workbench-show-bar query)
          (set-window-buffer edit lhs)
          (redisplay t)
          (should-not (get-buffer-window query))
          (tf-wb-preview-layout edit lhs rhs)
          (traceforge-workbench-open first)
          (redisplay t)
          (should (= tabs-height (window-tab-line-height edit)))
          (should (= status-height (window-mode-line-height edit))))))))

(ert-deftest tf-workbench-preview-restore ()
  (tf-workspace t
    (tf-wb-preview
      (let ((count (length (window-list))))
        (traceforge-workbench-show-preview "預覽" lhs rhs release)
        (save-window-excursion
          (traceforge-workbench-open first)
          (should-not (get-buffer-window rhs)))
        (redisplay t)
        (tf-wb-preview-layout edit lhs rhs)
        (should (= (1+ count) (length (window-list))))
        (traceforge-workbench-open first)
        (should (= count (length (window-list))))))))

(ert-deftest tf-workbench-preview-native-change ()
  (tf-workspace t
    (tf-wb-preview
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (ignore-errors (delete-window (get-buffer-window rhs)))
      (should (get-buffer-window rhs))
      (select-window edit)
      (ignore-errors (delete-other-windows edit))
      (should (get-buffer-window rhs))
      (set-window-buffer edit original)
      (redisplay t)
      (should-not (get-buffer-window rhs))
      (set-window-buffer edit lhs)
      (redisplay t)
      (tf-wb-preview-layout edit lhs rhs)
      (should (= released 0)))))

(ert-deftest tf-workbench-preview-width ()
  (tf-workspace t
    (tf-wb-preview
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (let ((right (get-buffer-window rhs)))
        (dolist (width '(20 19))
          (window-resize right (- width (window-body-width right)) t)
          (redisplay t)
          (should (= width (window-body-width right)))
          (should (eq (traceforge-workbench--preview-space-p) (= width 20)))
          (should (window-live-p right))
          (should (= released 0)))))))

(ert-deftest tf-workbench-preview-too-small ()
  (tf-workspace t
    (tf-wb-preview
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (traceforge-workbench-open first)
      (cl-letf (((symbol-function 'traceforge-workbench--preview-space-p) #'ignore))
        (tf-wb-key "C-<f4>"))
      (should (eq major-mode 'traceforge-workbench-welcome-mode))
      (should (= released 0))
      (tf-wb-key "M-<right>")
      (tf-wb-preview-layout edit lhs rhs))))

(defun tf-wb-stacked (upper lower)
  "顯示 UPPER 和 LOWER，核對左側位置、焦點與內容。"
  (let ((win (traceforge-workbench-show-left tf-wb-left-id upper lower))
        (bottom (get-buffer-window lower)))
    (should (eq win (selected-window)))
    (should (eq (window-buffer win) upper))
    (should (window-live-p bottom))
    (should (window-dedicated-p bottom))
    (should (= (window-pixel-left win) (window-pixel-left bottom)))
    (should (= (window-pixel-width win) (window-pixel-width bottom)))
    (should (= (+ (window-pixel-top win) (window-pixel-height win)) (window-pixel-top bottom)))
    bottom))

(ert-deftest tf-workbench-left-stack-focus ()
  (tf-wb-left
    (tf-wb-register-left)
    (with-current-buffer main
      (let ((inhibit-read-only t)) (insert "草稿")))
    (dolist (act '(toggle hide click project plugin unregister))
      (let* ((lower (tf-wb-stacked pane main))
             (active (tf-wb-left-face rail)))
        (select-window lower)
        (should (equal active (tf-wb-left-face rail)))
        (tf-wb-key "<escape>")
        (should (eq center (selected-window)))
        (should-not (equal active (tf-wb-left-face rail)))
        (traceforge-workbench-toggle-left tf-wb-left-id pane main)
        (should (eq pane (current-buffer)))
        (select-window lower)
        (pcase act
          ('toggle (traceforge-workbench-toggle-left tf-wb-left-id pane main))
          ('hide (tf-wb-key "S-<escape>"))
          ('click (call-interactively (tf-wb-rail-command rail tf-wb-left-name)))
          ('project (tf-wb-key "M-1"))
          ('plugin (traceforge-workbench-show-tool "Output" output))
          ('unregister (traceforge-workbench-unregister-left tf-wb-left-id)))
        (should (eq (current-buffer)
                    (pcase act ('project traceforge-workbench--tree) ('plugin output) (_ (window-buffer center)))))
        (should-not (get-buffer-window main))
        (should-not (get-buffer-window pane))
        (should (buffer-live-p pane))
        (should (equal "草稿" (with-current-buffer main (buffer-string))))))))

(ert-deftest tf-workbench-left-stack-update ()
  (tf-wb-left
    (tf-wb-register-left)
    (with-current-buffer main
      (setq-local mode-line-format '("送出") header-line-format '("訊息")))
    (let* ((lower (tf-wb-stacked pane main)) (top (selected-window)))
      (redisplay t)
      (should (> (window-mode-line-height lower) 0))
      (should (> (window-header-line-height lower) 0))
      (adjust-window-trailing-edge top (- (frame-char-height)) nil t)
      (let ((height (window-pixel-height lower)))
        (select-window lower)
        (should (eq lower (tf-wb-stacked pane main)))
        (should (= height (window-pixel-height lower))))
      (traceforge-workbench-toggle-left tf-wb-left-id pane preview)
      (should (eq top (selected-window)))
      (should-not (get-buffer-window main))
      (should (get-buffer-window preview))
      (traceforge-workbench-show-left tf-wb-left-id pane)
      (should-not (get-buffer-window preview))
      (should (eq top (selected-window)))
      (tf-wb-stacked pane main)
      (select-window (get-buffer-window main))
      (traceforge-workbench-hide-left tf-wb-left-id)
      (should (eq center (selected-window))))))

(ert-deftest tf-workbench-left-stack-reserved ()
  (tf-wb-left
    (tf-wb-register-left)
    (tf-wb-register-bottom)
    (traceforge-workbench-show-bottom tf-wb-bottom-id preview)
    (let ((bar (traceforge-workbench-show-bar inspect)))
      (dolist (invalid (list pane preview inspect (window-buffer center) traceforge-workbench--tree))
        (should-error (traceforge-workbench-show-left tf-wb-left-id pane invalid) :type 'user-error)
        (should (eq bar (selected-window)))))
    (let ((lower (tf-wb-stacked pane main)))
      (dolist (buf (list pane main))
        (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id buf) :type 'user-error)
        (should-error (traceforge-workbench-show-bar buf) :type 'user-error)
        (should (eq lower (get-buffer-window main)))
        (should (eq pane (current-buffer))))
      (select-window (get-buffer-window preview))
      (traceforge-workbench-hide-left tf-wb-left-id)
      (should (eq preview (current-buffer)))
      (should-not (window-live-p lower)))))

(ert-deftest tf-workbench-left-stack-clone ()
  "刪除內容的間接複本不應移除任何工具窗格。"
  (tf-wb-left
    (tf-wb-register-left)
    (let* ((lower (tf-wb-stacked pane main))
           (top (selected-window)))
      (dolist (buffer (list main pane))
        (with-current-buffer buffer
          (let ((inhibit-read-only t)) (insert "內容"))))
      (select-window lower)
      (dolist (buffer (list main pane))
        (with-current-buffer buffer
          (should (kill-buffer (clone-indirect-buffer nil nil))))
        (should (eq lower (selected-window)))
        (should (eq lower (get-buffer-window main)))
        (should (eq top (get-buffer-window pane)))
        (dolist (original (list pane main))
          (should (equal "內容" (with-current-buffer original (buffer-string))))))
      (kill-buffer main)
      (should (eq top (selected-window)))
      (should-not (window-live-p lower))
      (kill-buffer pane)
      (should-not (window-live-p top)))))

(ert-deftest tf-workbench-left-stack-kill ()
  (tf-wb-left
    (tf-wb-register-left)
    (select-window (tf-wb-stacked pane main))
    (kill-buffer main)
    (should (eq (window-buffer (selected-window)) pane))
    (traceforge-workbench-toggle-left tf-wb-left-id pane)
    (should-not (get-buffer-window pane))
    (tf-wb-stacked pane preview)
    (kill-buffer pane)
    (should (eq center (selected-window)))
    (should-not (get-buffer-window preview))
    (should (buffer-live-p preview))))

(ert-deftest tf-workbench-left-stack-damaged ()
  (tf-wb-left
    (tf-wb-register-left)
    (dolist (target (list main pane))
      (tf-wb-stacked pane main)
      (delete-window (get-buffer-window target))
      (tf-wb-stacked pane main)
      (delete-window (get-buffer-window target))
      (traceforge-workbench-hide-left tf-wb-left-id)
      (should-not (get-buffer-window main))
      (should-not (get-buffer-window pane)))))

(ert-deftest tf-workbench-left-stack-combine ()
  (dolist (first-side '(nil t))
    (tf-wb-left
      (tf-wb-preview
        (tf-wb-register-left)
        (tf-wb-register-bottom)
        (let ((width (frame-width)))
          (unwind-protect
              (progn
                (when first-side (tf-wb-stacked pane main))
                (set-frame-width nil (+ 6 width))
                (sit-for 0.1)
                (traceforge-workbench-show-bar inspect)
                (traceforge-workbench-show-bottom tf-wb-bottom-id preview)
                (unless first-side (tf-wb-stacked pane main))
                (should (get-buffer-window inspect))
                (should (get-buffer-window preview))
                (should (get-buffer-window main))
                (when (not first-side) (traceforge-workbench-hide-left tf-wb-left-id))
                (traceforge-workbench-show-preview "預覽" lhs rhs release)
                (unless first-side (tf-wb-stacked pane main))
                (tf-wb-preview-layout edit lhs rhs)
                (should (get-buffer-window preview))
                (should (get-buffer-window main))
                (should-error (traceforge-workbench-show-preview "占用" main alt-r release) :type 'user-error)
                (should-error (traceforge-workbench-show-left tf-wb-left-id pane rhs) :type 'user-error)
                (should (get-buffer-window main)))
            (set-frame-width nil width)))))))

(ert-deftest tf-workbench-left-stack-small ()
  (tf-wb-left
    (tf-wb-register-left)
    (redisplay t)
    (let ((width (frame-pixel-width)) (height (frame-pixel-height)))
      (unwind-protect
          (progn
            (set-frame-size nil width (+ (- height (window-pixel-height center)) (* 5 (frame-char-height))) t)
            (sit-for 0.2)
            (traceforge-workbench-show-left tf-wb-left-id pane main)
            (should (eq pane (current-buffer)))
            (should-not (get-buffer-window main))
            (should (string-search "高度" (current-message)))
            (traceforge-workbench-toggle-left tf-wb-left-id pane main)
            (should-not (get-buffer-window pane)))
        (set-frame-size nil width height t)
        (sit-for 0.2))
      (traceforge-workbench-toggle-left tf-wb-left-id pane main)
      (should (get-buffer-window main)))))

(ert-deftest tf-workbench-left-stack-failure ()
  (tf-wb-left
    (tf-wb-register-left)
    (traceforge-workbench-show-left tf-wb-left-id pane)
    (let ((before (window-list)))
      (cl-letf (((symbol-function 'split-window) (lambda (&rest _) (error "測試分割失敗"))))
        (traceforge-workbench-show-left tf-wb-left-id pane main)
        (should (string-search "分割" (current-message)))
        (should (equal before (window-list)))
        (should (eq pane (current-buffer)))))
    (traceforge-workbench-toggle-left tf-wb-left-id pane main)
    (should-not (get-buffer-window pane))
    (tf-wb-stacked pane main)))

(ert-deftest tf-workbench-left-stack-scale ()
  "在隔離視窗改變預設字級，量測實際窗格像素。"
  (tf-wb-left
    (tf-wb-register-left)
    (let ((old (face-attribute 'default :height nil)))
      (unwind-protect
          (dolist (scale '(1.0 1.5))
            (set-face-attribute 'default nil :height (round (* old scale)))
            (redisplay t)
            (let* ((lower (tf-wb-stacked pane main))
                   (line (frame-char-height))
                   (total (+ (window-pixel-height) (window-pixel-height lower)))
                   (expected (min (* 8 line) (max (* 4 line) (floor (* 0.4 total))))))
              (message "左側窗格 %s 倍字級，每行 %d 像素，總高 %d，下方 %d"
                       scale line total (window-pixel-height lower))
              (should (>= (window-pixel-height) (* 5 line)))
              (should (<= (abs (- expected (window-pixel-height lower))) 1))
              (traceforge-workbench-hide-left tf-wb-left-id)))
        (set-face-attribute 'default nil :height old)))))

(ert-deftest tf-workbench-left-stack-stop ()
  (let ((before (window-list)))
    (tf-wb-left
      (tf-wb-register-left)
      (tf-wb-stacked pane main)
      (traceforge-workbench-stop)
      (should (equal before (window-list)))
      (dolist (buffer (list pane main))
        (should (buffer-live-p buffer))
        (should-not (get-buffer-window buffer))))))

(ert-deftest tf-workbench-preview-tools ()
  (tf-wb-left
    (tf-wb-preview
      (tf-wb-register-left)
      (tf-wb-register-bottom)
      (traceforge-workbench-show-preview "預覽" lhs rhs release)
      (let ((width (frame-width)))
        (unwind-protect
            (progn
              (traceforge-workbench-project)
              (set-frame-width nil (+ 10 width))
              (sit-for 0.1)
              (tf-wb-preview-layout edit lhs rhs)
              (traceforge-workbench-hide)
              (traceforge-workbench-show-left tf-wb-left-id pane)
              (tf-wb-preview-layout edit lhs rhs)
              (should-error (traceforge-workbench-show-preview "占用" pane alt-r release) :type 'user-error)
              (traceforge-workbench-show-tool "Output" output)
              (tf-wb-preview-layout edit lhs rhs)
              (should-error (traceforge-workbench-show-preview "占用" output alt-r release) :type 'user-error)
              (traceforge-workbench-hide)
              (traceforge-workbench-show-bottom tf-wb-bottom-id main preview)
              (tf-wb-preview-layout edit lhs rhs)
              (should-error (traceforge-workbench-show-preview "占用" main alt-r release) :type 'user-error)
              (traceforge-workbench-hide-bottom tf-wb-bottom-id)
              (traceforge-workbench-open first)
              (should-error (traceforge-workbench-show-left tf-wb-left-id lhs) :type 'user-error)
              (should-error (traceforge-workbench-show-tool "Output" rhs) :type 'user-error)
              (should-error (traceforge-workbench-show-bottom tf-wb-bottom-id lhs) :type 'user-error)
              (should-error (traceforge-workbench-show-bar rhs) :type 'user-error)
              (should (= released 0)))
          (set-frame-width nil width))))))

(ert-deftest tf-workbench-preview-save ()
  (tf-workspace t
    (tf-wb-preview
      (require 'traceforge-editing)
      (insert "更動")
      (traceforge-workbench-show-preview "唯讀" lhs rhs release)
      (let (saved)
        (cl-letf (((symbol-function 'save-buffer)
                   (lambda () (push (current-buffer) saved) (set-buffer-modified-p nil)))
                  ((symbol-function 'buffer-list) (lambda (&rest _) (list original lhs rhs))))
          (traceforge-editing-save-all))
        (should (equal saved (list original))))
      (traceforge-appearance-apply (traceforge-appearance-defaults))
      (tf-wb-preview-layout edit lhs rhs))))

(defun tf-workbench-run ()
  "在 Windows 原生 GUI 執行工作台測試並保存結果。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 160 40)
  (let ((stats (ert-run-tests-batch "^tf-workbench-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-workbench-run 95)
