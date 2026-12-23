;;; code-mereology-leaf: lisp/sd-leaf-settings.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-settings)
(require 'button)
(require 'json)

(defconst tf-settings-profile "我的方案" "測試使用的個人方案。")
(defconst tf-settings-action "EditorDuplicate" "測試修改的編輯動作。")
(defconst tf-settings-default "IDEA · Windows copy" "預設內建鍵位。")
(defconst tf-settings-light '(:theme "Islands Light" :scheme "Light" :size 12) "外觀變更。")
(defconst tf-settings-keys '("C-k C-d" "C-<mouse-1>") "連續鍵和滑鼠組合。")

(defmacro tf-settings (&rest body)
  "在隔離設定目錄執行 BODY，保留原始視窗和使用者方案。"
  (declare (indent 0))
  `(let* ((root (make-temp-file "tf-設定 " t))
          (user-emacs-directory (file-name-as-directory root))
          (file (expand-file-name "settings.json" root))
          (original (traceforge-actions-snapshot))
          (home (selected-frame))
          (origin (selected-window))
          (defaults (traceforge-appearance-defaults))
          (traceforge-settings--last nil)
          (traceforge-settings--page 'appearance)
          (traceforge-settings--problem nil))
     (unwind-protect
         (progn
           (traceforge-appearance-apply defaults)
           (traceforge-actions-mode 1)
           (traceforge-actions-register tf-settings-action #'ignore '(:context editor :keys ("C-d")))
           ,@body)
       (when (frame-live-p traceforge-settings--frame) (traceforge-settings-cancel))
       (select-frame home)
       (traceforge-appearance-cancel)
       (traceforge-appearance-apply defaults)
       (when (assoc "ShowSettings" (traceforge-actions-catalog))
         (traceforge-actions-unregister "ShowSettings"))
       (traceforge-actions-unregister tf-settings-action)
       (traceforge-actions-restore original)
       (traceforge-actions-mode -1)
       (delete-directory root t))))

(defun tf-settings-raw (path)
  "取得 PATH 的未解碼內容。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally path)
    (buffer-string)))

(defun tf-settings-press (window text)
  "在 WINDOW 啟動文字為 TEXT 的真實按鈕。"
  (select-window window)
  (goto-char (point-min))
  (should (search-forward text nil t))
  (let ((button (button-at (1- (point)))))
    (should button)
    (button-activate button)))

(defun tf-settings-change ()
  "修改本次的鍵位與外觀。"
  (traceforge-actions-copy tf-settings-profile)
  (traceforge-actions-bind tf-settings-action tf-settings-keys)
  (traceforge-appearance-preview tf-settings-light))

(ert-deftest tf-settings-start ()
  "沒有個人設定時啟用入口，Ctrl+Alt+S 開啟唯一的原生設定視窗。"
  (tf-settings
    (traceforge-settings-enable)
    (should (equal (traceforge-appearance-current) defaults))
    (should-not (file-exists-p file))
    (should (eq (key-binding (kbd "C-M-s")) #'traceforge-settings-open))
    (call-interactively (key-binding (kbd "C-M-s")))
    (let ((frame (selected-frame)))
      (should-not (eq home frame))
      (should (eq frame traceforge-settings--frame))
      (should (eq (window-system frame) 'w32))
      (should (equal "Settings" (frame-parameter frame 'title)))
      (select-frame home)
      (traceforge-settings-open)
      (should (eq frame (selected-frame)))
      (should-not (eq (key-binding (kbd "C-M-s")) #'traceforge-settings-open))
      (tf-settings-press traceforge-settings--footer "Cancel")
      (should-not (frame-live-p frame))
      (should (eq origin (selected-window))))))

(ert-deftest tf-settings-pages ()
  "左側導覽、右側工作頁、底部按鈕分離，重開回到最後一頁。"
  (tf-settings
    (traceforge-settings-open)
    (let ((nav traceforge-settings--nav)
          (pane traceforge-settings--pane)
          (footer traceforge-settings--footer))
      (should (< (window-pixel-left nav) (window-pixel-left pane)))
      (should (> (window-pixel-top footer) (window-pixel-top nav)))
      (should (eq traceforge-settings--page 'appearance))
      (with-current-buffer (window-buffer pane)
        (should (string-search "Islands Dark" (buffer-string)))
        (should (string-search "Darcula-Aery" (buffer-string))))
      (tf-settings-press nav "Font")
      (should (eq traceforge-settings--page 'font))
      (tf-settings-press nav "Color Scheme")
      (should (eq traceforge-settings--page 'scheme))
      (tf-settings-press nav "Keymap")
      (should (eq traceforge-settings--page 'keymap))
      (tf-settings-press footer "Cancel")
      (traceforge-settings-open)
      (should (eq traceforge-settings--page 'keymap)))))

(ert-deftest tf-settings-filter ()
  "搜尋設定與篩選動作名稱互不干擾，可用快捷鍵反查。"
  (tf-settings
    (traceforge-settings-open)
    (traceforge-settings--filter 'pages "font")
    (with-current-buffer (window-buffer traceforge-settings--nav)
      (should (string-search "Font" (buffer-string)))
      (should-not (string-search "Keymap" (buffer-string))))
    (traceforge-settings--filter 'pages "")
    (tf-settings-press traceforge-settings--nav "Keymap")
    (traceforge-settings--filter 'actions "duplicate")
    (with-current-buffer (window-buffer traceforge-settings--pane)
      (should (string-search "Duplicate Line or Selection" (buffer-string)))
      (should (string-search "Ctrl+D" (buffer-string))))
    (traceforge-settings--filter 'shortcut "C-j")
    (with-current-buffer (window-buffer traceforge-settings--pane)
      (should-not (string-search "Duplicate Line or Selection" (buffer-string))))
    (traceforge-settings--filter 'shortcut "C-d")
    (with-current-buffer (window-buffer traceforge-settings--pane)
      (should (string-search "Duplicate Line or Selection" (buffer-string))))))

(ert-deftest tf-settings-capture ()
  "按鍵擷取保留單鍵、第二次按鍵和滑鼠修飾鍵。"
  (tf-settings
    (dolist (key (cons "C-d" tf-settings-keys))
      (let* ((events (append (kbd key) nil))
             (unread-command-events events))
        (should (equal (traceforge-settings--capture (= 2 (length events))) key))))))

(defun tf-settings-choice (text choice)
  "按下右側 TEXT 控制項，以 CHOICE 取代原生彈出選單的選擇。"
  (cl-letf (((symbol-function 'x-popup-menu)
             (lambda (_ menu)
               (should (rassoc choice (cdadr menu)))
               choice)))
    (tf-settings-press traceforge-settings--pane text)))

(defun tf-settings-size (frame)
  "傳回 FRAME 目前的實體像素寬高。"
  (redisplay t)
  (cons (frame-pixel-width frame) (frame-pixel-height frame)))

(ert-deftest tf-settings-preview-controls ()
  "逐一變更主題、配色、字型與點數，控制項只預覽指定值。"
  (tf-settings
    (traceforge-settings-open)
    (let* ((main-size (tf-settings-size home))
           (dialog-size (tf-settings-size traceforge-settings--frame))
           (expected (copy-sequence defaults))
           (font (seq-find (lambda (name) (not (equal name (plist-get defaults :font))))
                           '("Consolas" "Courier New"))))
      (tf-settings-choice (plist-get defaults :theme) "Islands Light")
      (setq expected (plist-put expected :theme "Islands Light"))
      (should (equal expected (traceforge-appearance-current)))
      (should (equal main-size (tf-settings-size home)))
      (should (equal dialog-size (tf-settings-size traceforge-settings--frame)))
      (tf-settings-choice (plist-get defaults :scheme) "Light")
      (setq expected (plist-put expected :scheme "Light"))
      (should (equal expected (traceforge-appearance-current)))
      (should (equal main-size (tf-settings-size home)))
      (should (equal dialog-size (tf-settings-size traceforge-settings--frame)))
      (tf-settings-press traceforge-settings--nav "Font")
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) font)))
        (tf-settings-press traceforge-settings--pane (plist-get defaults :font)))
      (setq expected (plist-put expected :font font))
      (should (equal expected (traceforge-appearance-current)))
      (should (equal main-size (tf-settings-size home)))
      (should (equal dialog-size (tf-settings-size traceforge-settings--frame)))
      (cl-letf (((symbol-function 'read-number) (lambda (&rest _) 13)))
        (tf-settings-press traceforge-settings--pane "10"))
      (setq expected (plist-put expected :size 13))
      (should (equal expected (traceforge-appearance-current)))
      (should (equal main-size (tf-settings-size home)))
      (should (equal dialog-size (tf-settings-size traceforge-settings--frame)))
      (tf-settings-press traceforge-settings--footer "Cancel")
      (should (equal main-size (tf-settings-size home)))
      (should (equal defaults (traceforge-appearance-current))))))

(ert-deftest tf-settings-profile-controls ()
  "從設定頁管理方案，雙擊動作可編輯其鍵位。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-press traceforge-settings--nav "Keymap")
    (tf-settings-choice tf-settings-default "IntelliJ (Windows)")
    (should (equal (traceforge-actions-current) "IntelliJ (Windows)"))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) tf-settings-profile)))
      (tf-settings-choice "\ue713" 'duplicate))
    (should (equal (traceforge-actions-current) tf-settings-profile))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "New")))
      (tf-settings-choice "\ue713" 'rename))
    (should (equal (traceforge-actions-current) "New"))
    (traceforge-settings--filter 'actions "duplicate")
    (select-window traceforge-settings--pane)
    (goto-char (point-min))
    (should (search-forward "Duplicate Line or Selection" nil t))
    (let* ((pos (1- (point)))
           (event (list 'double-mouse-1 (list (selected-window) pos '(0 . 0) 0) 2))
           (command (key-binding [double-mouse-1] nil nil pos))
           (last-input-event event)
           menu)
      (cl-letf (((symbol-function 'x-popup-menu)
                 (lambda (_ items) (setq menu (cdadr items)) nil)))
        (call-interactively command nil (vector event)))
      (dolist (label '("Add Keyboard Shortcut" "Add Mouse Shortcut" "Remove Ctrl+D" "Reset Shortcuts"))
        (should (assoc label menu))))
    (traceforge-actions-bind tf-settings-action nil)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
      (tf-settings-choice "\ue713" 'revert)
      (should (equal (traceforge-actions-keys tf-settings-action) '("C-d")))
      (tf-settings-choice "\ue713" 'delete))
    (should (equal tf-settings-default (traceforge-actions-current)))))

(ert-deftest tf-settings-mouse-capture ()
  "實體滑鼠的按下和放開合併為單次點擊。"
  (tf-settings
    (let* ((pos (list (selected-window) (point) '(2 . 2) 0))
           (unread-command-events (list (list 'C-down-mouse-1 pos) (list 'C-mouse-1 pos))))
      (should (equal (traceforge-settings--capture nil) "C-<mouse-1>"))
      (should-not unread-command-events))))

(ert-deftest tf-settings-edit-shortcuts ()
  "編輯內建方案要先建立副本，增加、移除、重設與取消都能恢復。"
  (tf-settings
    (traceforge-settings-open)
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) tf-settings-profile)))
      (traceforge-settings--edit tf-settings-action 'add "C-j"))
    (should (equal (traceforge-actions-current) tf-settings-profile))
    (should (equal (traceforge-actions-keys tf-settings-action) '("C-d" "C-j")))
    (traceforge-settings--edit tf-settings-action 'remove "C-d")
    (should (equal (traceforge-actions-keys tf-settings-action) '("C-j")))
    (traceforge-settings--edit tf-settings-action 'reset nil)
    (should (equal (traceforge-actions-keys tf-settings-action) '("C-d")))
    (traceforge-settings-cancel)
    (should-not (member tf-settings-profile (traceforge-actions-profiles)))))

(ert-deftest tf-settings-escape ()
  "按 Escape 取消未套用的變更，恢復原焦點且不寫檔。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-change)
    (call-interactively (key-binding [escape]))
    (should (eq origin (selected-window)))
    (should (equal defaults (traceforge-appearance-current)))
    (should (equal tf-settings-default (traceforge-actions-current)))
    (should-not (file-exists-p file))))

(ert-deftest tf-settings-close ()
  "從系統關閉視窗也必須取消，且可重新開啟。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-change)
    (delete-frame traceforge-settings--frame)
    (should (equal defaults (traceforge-appearance-current)))
    (should (equal tf-settings-default (traceforge-actions-current)))
    (should-not (file-exists-p file))
    (traceforge-settings-open)
    (should (frame-live-p traceforge-settings--frame))))

(ert-deftest tf-settings-apply ()
  "Apply 保存但不關閉，下一次 Cancel 只撤銷後續變更。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-change)
    (let ((expected (traceforge-appearance-current)))
      (tf-settings-press traceforge-settings--footer "Apply")
      (should (file-exists-p file))
      (should (frame-live-p traceforge-settings--frame))
      (traceforge-appearance-preview defaults)
      (traceforge-actions-delete)
      (tf-settings-press traceforge-settings--footer "Cancel")
      (should (equal expected (traceforge-appearance-current)))
      (should (equal tf-settings-keys (traceforge-actions-keys tf-settings-action))))))

(ert-deftest tf-settings-persist ()
  "OK 關閉後，可在乾淨狀態載入 UTF-8 設定的外觀與個人鍵位。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-change)
    (let ((expected (traceforge-appearance-current)))
      (tf-settings-press traceforge-settings--footer "OK")
      (should (eq origin (selected-window)))
      (should (string-search tf-settings-profile (decode-coding-string (tf-settings-raw file) 'utf-8)))
      (traceforge-actions-restore original)
      (traceforge-appearance-apply defaults)
      (traceforge-settings-load)
      (should (equal expected (traceforge-appearance-current)))
      (should (equal tf-settings-profile (traceforge-actions-current)))
      (should (equal tf-settings-keys (traceforge-actions-keys tf-settings-action))))))

(defun tf-settings-json (appearance keymap)
  "製作含 APPEARANCE 與 KEYMAP 的版本一設定。"
  (decode-coding-string (json-serialize (list :version 1 :appearance appearance :keymap keymap)) 'utf-8))

(ert-deftest tf-settings-invalid ()
  "不執行設定檔，拒絕未知版本、欄位不完整和單一模組的錯誤。"
  (tf-settings
    (let ((changed (plist-put (copy-sequence defaults) :size 13)))
      (dolist (text (list "(error \"不應執行\")" "{}" "{\"version\":2}"
                          (tf-settings-json '(:size 12) original)
                          (tf-settings-json (plist-put (copy-sequence defaults) :theme "Unknown")
                                            ["IntelliJ (Windows)" []])
                          (tf-settings-json changed ["Unknown" []])))
        (with-temp-file file (insert text))
        (let ((raw (tf-settings-raw file)))
          (should-error (traceforge-settings-load) :type 'user-error)
          (should (equal raw (tf-settings-raw file)))
          (should (equal defaults (traceforge-appearance-current)))
          (should (equal original (traceforge-actions-snapshot))))))))

(ert-deftest tf-settings-corrupt ()
  "損壞設定不阻擋入口，後續 Apply 先保留逐位元組相同的備份。"
  (tf-settings
    (with-temp-file file (insert "{broken 資料"))
    (let ((before (tf-settings-raw file)))
      (traceforge-settings-enable)
      (should (stringp traceforge-settings--problem))
      (should (equal before (tf-settings-raw file)))
      (traceforge-actions-execute "ShowSettings")
      (tf-settings-change)
      (traceforge-settings-apply)
      (let ((copies (directory-files root t "\\.bak\\'")))
        (should (= 1 (length copies)))
        (should (equal before (tf-settings-raw (car copies)))))
      (should (equal 1 (gethash "version" (json-parse-string (tf-settings-raw file))))))))

(ert-deftest tf-settings-external ()
  "其他工作階段寫入後再次保存，必須先備份其內容。"
  (tf-settings
    (traceforge-settings-open)
    (traceforge-settings-apply)
    (with-temp-file file (insert (tf-settings-json defaults ["IntelliJ (Windows)" []])))
    (let ((external (tf-settings-raw file)))
      (tf-settings-change)
      (traceforge-settings-apply)
      (should (equal external (tf-settings-raw (car (directory-files root t "\\.bak\\'")))))
      (should-not (equal external (tf-settings-raw file))))))

(ert-deftest tf-settings-backup-failure ()
  "無法備份時禁止覆蓋他人的內容，設定視窗可繼續操作。"
  (tf-settings
    (traceforge-settings-open)
    (with-temp-file file (insert "Other"))
    (tf-settings-change)
    (cl-letf (((symbol-function 'traceforge-settings--backup)
               (lambda (&rest _) (signal 'file-error '("無法備份")))))
      (should-error (traceforge-settings-apply)))
    (should (equal "Other" (tf-settings-raw file)))
    (should (frame-live-p traceforge-settings--frame))
    (should (equal tf-settings-profile (traceforge-actions-current)))))

(ert-deftest tf-settings-save-failure ()
  "取代檔案失敗時保留之前的檔案及草稿，仍可重試。"
  (tf-settings
    (traceforge-settings-open)
    (traceforge-settings-apply)
    (let ((before (tf-settings-raw file)))
      (tf-settings-change)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest _) (signal 'file-error '("無法取代")))))
        (should-error (traceforge-settings-apply)))
      (should (equal before (tf-settings-raw file)))
      (should (frame-live-p traceforge-settings--frame))
      (should (equal tf-settings-profile (traceforge-actions-current)))
      (traceforge-settings-apply)
      (should-not (equal before (tf-settings-raw file))))))

(ert-deftest tf-settings-close-home ()
  "關閉工作台走既有的儲存流程，取消退出後仍保留兩個視窗。"
  (tf-settings
    (traceforge-settings-open)
    (let ((calls 0))
      (cl-letf (((symbol-function 'save-buffers-kill-emacs)
                 (lambda (&rest _) (cl-incf calls))))
        (handle-delete-frame (list 'delete-frame (list home))))
      (should (= calls 1))
      (should (frame-live-p home))
      (should (frame-live-p traceforge-settings--frame)))))

(defun tf-settings-lock (root)
  "取得測試目錄 ROOT 中專用的鎖檔名稱。"
  (let ((lock-file-name-transforms nil))
    (make-lock-file-name (expand-file-name "settings.guard" root))))

(defun tf-settings-owner (lock pid)
  "建立代表本機 PID 的 Emacs 鎖檔 LOCK。"
  (let ((coding-system-for-write 'no-conversion))
    (with-temp-file lock (insert (format "test@%s.%d" (system-name) pid)))))

(ert-deftest tf-settings-dead-lock ()
  "持有鎖的行程已不存在時自動復原。"
  (tf-settings
    (traceforge-settings-open)
    (let ((lock (tf-settings-lock root)))
      (tf-settings-owner lock 2147483646)
      (traceforge-settings-apply)
      (should (file-exists-p file))
      (should-not (file-exists-p lock)))))

(ert-deftest tf-settings-live-lock ()
  "其他行程持有有效鎖時不詢問、不改寫，也不留下暫存檔。"
  (tf-settings
    (traceforge-settings-open)
    (traceforge-settings-apply)
    (tf-settings-change)
    (let ((lock (tf-settings-lock root)) (before (tf-settings-raw file)))
      (tf-settings-owner lock 4)
      (let* ((owner (tf-settings-raw lock))
             (failure (cl-letf (((symbol-function 'ask-user-about-lock)
                                 (lambda (&rest _) (ert-fail "不可詢問搶鎖"))))
                        (should-error (traceforge-settings-apply) :type 'user-error))))
        (should (string-search lock (error-message-string failure)))
        (should (equal before (tf-settings-raw file)))
        (should (equal owner (tf-settings-raw lock)))
        (should-not (directory-files root t "\\.tmp\\'"))
        (should (equal tf-settings-profile (traceforge-actions-current)))))))

(ert-deftest tf-settings-blocked-lock ()
  "無法建立鎖檔不得執行備份與取代。"
  (tf-settings
    (traceforge-settings-open)
    (traceforge-settings-apply)
    (tf-settings-change)
    (let ((lock (tf-settings-lock root)) (before (tf-settings-raw file)))
      (make-directory lock)
      (let ((failure (should-error (traceforge-settings-apply) :type 'user-error)))
        (should (string-search lock (error-message-string failure))))
      (should (equal before (tf-settings-raw file)))
      (should (equal tf-settings-profile (traceforge-actions-current))))))

(ert-deftest tf-settings-unlock-failure ()
  "成功取代後才發生解鎖錯誤，保留已保存的值，避免警告視窗蓋過工作區。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-change)
    (let ((lock (tf-settings-lock root)) (rename (symbol-function 'rename-file)))
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest args)
                   (apply rename args)
                   (should (file-exists-p lock))
                   (delete-file lock)
                   (make-directory lock))))
        (traceforge-settings-apply))
      (should (file-directory-p lock))
      (should-not (get-buffer-window "*Warnings*" t))
      (should (equal traceforge-settings--last (tf-settings-raw file)))
      (should (equal traceforge-settings--baseline (traceforge-actions-snapshot)))
      (traceforge-actions-delete)
      (traceforge-settings-cancel)
      (should (equal tf-settings-profile (traceforge-actions-current))))))

(ert-deftest tf-settings-relock ()
  "同一工作階段尚未釋放自己的鎖時仍可再次套用。"
  (tf-settings
    (traceforge-settings-open)
    (let ((lock (tf-settings-lock root)))
      (cl-letf (((symbol-function 'unlock-file) #'ignore))
        (traceforge-settings-apply))
      (should (file-exists-p lock))
      (tf-settings-change)
      (traceforge-settings-apply)
      (should-not (file-exists-p lock))
      (should (equal traceforge-settings--last (tf-settings-raw file))))))

(ert-deftest tf-settings-legacy-directory ()
  "舊版鎖目錄不阻擋套用，也不刪除。"
  (tf-settings
    (traceforge-settings-open)
    (let ((directory (concat file ".lock")))
      (make-directory directory)
      (traceforge-settings-apply)
      (should (file-exists-p file))
      (should (file-directory-p directory)))))

(defun tf-settings-run ()
  "在原生 GUI 執行設定測試。"
  (let ((stats (ert-run-tests-batch "^tf-settings-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-settings-run 95)
