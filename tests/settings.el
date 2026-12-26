;;; code-mereology-leaf: lisp/sd-leaf-settings.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-plugins)
(defvar tf-settings-count 0 "測試外掛執行次數。")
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
          (traceforge-plugins--preferences nil) (traceforge-plugins--saved nil)
          (traceforge-plugins--installed nil) (traceforge-plugins--started nil)
          (traceforge-plugins--attempted nil) (traceforge-plugins--active nil) (traceforge-plugins--issues nil)
          (tf-settings-count 0)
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
  (let ((case-fold-search nil)) (should (search-forward text nil t)))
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

(defconst tf-settings-short-label "Ctrl+D" "複製行的單一短鍵標籤。")

(ert-deftest tf-settings-key-face ()
  "兩個介面主題都使用有效的鍵位文字樣式，重繪不產生無效樣式警告。"
  (tf-settings
    (let ((start (with-current-buffer "*Messages*" (copy-marker (point-max)))))
      (traceforge-settings-open)
      (dolist (style (list defaults tf-settings-light))
        (traceforge-appearance-preview style)
        (tf-settings-press traceforge-settings--nav "Keymap")
        (redisplay t)
        (with-current-buffer (window-buffer traceforge-settings--pane)
          (goto-char (point-min))
          (should (search-forward tf-settings-short-label nil t))
          (should (facep (get-text-property (1- (point)) 'face))))
        (with-current-buffer "*Messages*"
          (goto-char start)
          (should-not (search-forward "Invalid face reference" nil t)))))))

(defun tf-settings-right-edge (label)
  "取得 LABEL 末端的實際像素位置。"
  (goto-char (point-min))
  (should (search-forward label nil t))
  (should (eolp))
  (let ((pos (posn-at-point (point) traceforge-settings--pane)))
    (should pos)
    (car (posn-x-y pos))))

(ert-deftest tf-settings-key-alignment ()
  "單鍵、多組按鍵及標點的右緣對齊，無按鍵列仍能顯示。"
  (tf-settings
    (let ((entries '(("FindPrevious" "S-<f3>" "C-S-l") ("SmartTypeCompletion") ("NoShortcut"))))
      (unwind-protect
          (progn
            (mapc (lambda (e) (traceforge-actions-register (car e) #'ignore (list :keys (cdr e)))) entries)
            (traceforge-settings-open)
            (tf-settings-press traceforge-settings--nav "Keymap")
            (redisplay t)
            (with-current-buffer (window-buffer traceforge-settings--pane)
              (let ((edges (mapcar #'tf-settings-right-edge
                                   (list tf-settings-short-label "Ctrl+Shift+L" "Alt+<"))))
                (should (<= (apply #'max edges) (window-body-width traceforge-settings--pane t)))
                (should (<= (- (apply #'max edges) (apply #'min edges))
                            (* 2 traceforge-settings--scale))))
              (goto-char (point-min))
              (should (search-forward "NoShortcut" nil t))))
        (mapc (lambda (e) (traceforge-actions-unregister (car e))) entries)))))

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

(ert-deftest tf-settings-diff-keymap ()
  "沒有動作時隱藏 Diff Viewer，登記後可從按鍵和分類查詢。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-press traceforge-settings--nav "Keymap")
    (with-current-buffer (window-buffer traceforge-settings--pane)
      (goto-char (point-min))
      (should-not (search-forward "Diff Viewer" nil t)))
    (let ((id "NextDiff"))
      (traceforge-actions-register id #'ignore '(:context diff :keys ("<f7>")))
      (unwind-protect
          (progn
            (traceforge-settings--filter 'shortcut "<f7>")
            (with-current-buffer (window-buffer traceforge-settings--pane)
              (goto-char (point-min))
              (should (search-forward "Diff Viewer" nil t))
              (should (search-forward "Next Difference" nil t))
              (should (equal id (get-text-property (1- (point)) 'traceforge-action))))
            (cl-letf (((symbol-function 'read-string) (lambda (&rest _) tf-settings-profile)))
              (traceforge-settings--edit id 'add "<f6>"))
            (traceforge-settings--edit id 'remove "<f7>")
            (should (equal '("<f6>") (traceforge-actions-keys id))))
        (traceforge-settings-cancel)
        (traceforge-actions-unregister id)))))

(ert-deftest tf-settings-commit-keymap ()
  "同鍵跨情境可查、可改，隱藏無符合項目的群組。"
  (tf-settings
    (let ((id "Diff.ShowDiff"))
      (traceforge-actions-register id #'ignore '(:context commit :keys ("C-d")))
      (unwind-protect
          (progn
            (traceforge-settings-open)
            (tf-settings-press traceforge-settings--nav "Keymap")
            (traceforge-settings--filter 'shortcut "C-d")
            (with-current-buffer (window-buffer traceforge-settings--pane)
              (goto-char (point-min))
              (should (search-forward "Editor Actions" nil t))
              (should (search-forward (traceforge-actions-name tf-settings-action) nil t))
              (should (search-forward "Commit" nil t))
              (should (search-forward (traceforge-actions-name id) nil t))
              (should (equal (get-text-property (1- (point)) 'traceforge-action) id)))
            (traceforge-settings--filter 'actions id)
            (with-current-buffer (window-buffer traceforge-settings--pane)
              (goto-char (point-min))
              (should-not (search-forward "Editor Actions" nil t))
              (should (search-forward "Commit" nil t)))
            (cl-letf (((symbol-function 'read-string) (lambda (&rest _) tf-settings-profile)))
              (traceforge-settings--edit id 'add "C-j"))
            (traceforge-settings--edit id 'remove "C-d")
            (should (equal (traceforge-actions-keys id) '("C-j")))
            (should (equal (traceforge-actions-keys tf-settings-action) '("C-d")))
            (traceforge-settings--edit id 'reset nil)
            (should (equal (traceforge-actions-keys id) '("C-d"))))
        (traceforge-actions-unregister id)))))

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

(ert-deftest tf-settings-double-shift ()
  "鍵盤選單可直接加入及反查手勢，套用後可重新載入。"
  (tf-settings
    (traceforge-settings-open)
    (tf-settings-press traceforge-settings--nav "Keymap")
    (traceforge-actions-copy tf-settings-profile)
    (let ((key "<traceforge-double-shift>") (label "Double Shift") choices)
      (cl-letf (((symbol-function 'x-popup-menu)
                 (lambda (_ items)
                   (let* ((title (car items))
                          (value (if (equal title "Edit Shortcuts") "Add Keyboard Shortcut" label)))
                     (push title choices)
                     (cdr (or (assoc value (cdadr items)) (ert-fail value))))))
                ((symbol-function 'traceforge-settings--capture)
                 (lambda (_) (ert-fail "不應進入按鍵擷取"))))
        (traceforge-settings--edit-menu tf-settings-action)
        (should (equal (traceforge-actions-keys tf-settings-action) (list "C-d" key)))
        (traceforge-settings--find-key)
        (should (equal traceforge-settings--shortcut key))
        (should (traceforge-settings--matches-action tf-settings-action))
        (should (equal choices '("Find Shortcut" "Keyboard Shortcut" "Edit Shortcuts"))))
      (tf-settings-press traceforge-settings--footer "OK")
      (traceforge-actions-restore original)
      (traceforge-settings-load)
      (should (equal (traceforge-actions-find key) (list tf-settings-action))))))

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
      (should (equal 2 (gethash "version" (json-parse-string (tf-settings-raw file))))))))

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

(defconst tf-settings-close-key "M-<f4>" "Windows 關閉視窗鍵。")
(defconst tf-settings-close-code #xf060 "Windows 系統關閉要求。")

(ert-deftest tf-settings-close-key ()
  "主視窗和暫停動作的設定視窗各自送出一次關閉要求，錄製快捷鍵時只擷取輸入。"
  (tf-settings
    (let ((key (kbd tf-settings-close-key)) sent)
      (cl-letf (((symbol-function 'w32-send-sys-command) (lambda (&rest args) (push args sent))))
        (call-interactively (key-binding key))
        (should (equal sent (list (list tf-settings-close-code home))))
        (traceforge-settings-open)
        (should (eq (selected-frame) traceforge-settings--frame))
        (let ((unread-command-events (append key nil)))
          (should (equal tf-settings-close-key (traceforge-settings--capture nil))))
        (should (equal sent (list (list tf-settings-close-code home))))
        (call-interactively (key-binding key))
        (should (equal sent (list (list tf-settings-close-code traceforge-settings--frame)
                                  (list tf-settings-close-code home))))))))

(ert-deftest tf-settings-close-child ()
  "有父視窗的子視窗不可觸發系統關窗。"
  (tf-settings
    (let ((frame (make-frame `((parent-frame . ,home) (visibility . nil)))) sent)
      (unwind-protect
          (with-selected-frame frame
            (cl-letf (((symbol-function 'w32-send-sys-command) (lambda (&rest args) (push args sent))))
              (call-interactively (key-binding (kbd tf-settings-close-key)))
              (should-not sent)))
        (delete-frame frame t)))))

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

(defun tf-settings-package (version)
  "製作版本 VERSION 的單檔外掛。"
  (let ((path (expand-file-name "sample.el" user-emacs-directory)))
    (with-temp-file path
      (insert ";;; sample.el --- Example plugin\n;; Version: " version "\n;;; Code:\n"
              "(cl-incf tf-settings-count)\n(traceforge-plugins-register "
              "'(:fields ((\"caption\" string \"My Title\") (\"bars\" boolean t)"
              " (\"style\" choice \"Red\" \"Red\" \"Blue\"))))\n;;; sample.el ends here\n"))
    path))

(defun tf-settings-disk (version)
  "從設定頁的齒輪選單安裝 VERSION。"
  (let ((source (tf-settings-package version)))
    (cl-letf (((symbol-function 'read-file-name) (lambda (&rest _) source))
              ((symbol-function 'yes-or-no-p) #'always)
              ((symbol-function 'x-popup-menu)
               (lambda (_ items)
                 (cdr (or (assoc "Install Plugin from Disk" (cdadr items)) (ert-fail "缺少安裝入口"))))))
      (tf-settings-press traceforge-settings--pane "\ue713"))))

(defun tf-settings-view (window)
  "讀取 WINDOW 目前的文字。"
  (with-current-buffer (window-buffer window) (buffer-string)))

(defun tf-settings-plugins ()
  "在設定視窗進入 Plugins。"
  (traceforge-settings-open)
  (tf-settings-press traceforge-settings--nav "Plugins"))

(ert-deftest tf-settings-plugins-migration ()
  "版本一設定可開啟，套用後版本二保留鍵位與外觀。"
  (tf-settings
    (tf-settings-change)
    (let ((style (traceforge-appearance-current)) (keys (traceforge-actions-snapshot)))
      (with-temp-file file (insert (tf-settings-json style keys)))
      (traceforge-appearance-cancel)
      (traceforge-actions-restore original)
      (traceforge-settings-load)
      (traceforge-settings-open)
      (traceforge-settings-apply)
      (let ((data (json-parse-string (tf-settings-raw file))))
        (should (equal (gethash "version" data) 2))
        (should (equal (gethash "plugins" data) []))
        (should (equal (gethash "keymap" data) keys))
        (should (equal (traceforge-appearance-current) style))))))

(ert-deftest tf-settings-plugins-cancel ()
  "取消保留安裝檔，但不會啟用。可從清單搜尋。"
  (tf-settings
    (tf-settings-plugins)
    (tf-settings-disk "1.0")
    (let ((pane traceforge-settings--pane) (detail traceforge-settings--details))
      (should (< (window-pixel-left pane) (window-pixel-left detail)))
      (should (string-search "Installed" (tf-settings-view pane)))
      (should (string-search "Example plugin" (tf-settings-view detail)))
      (should (string-search "1.0" (tf-settings-view detail)))
      (should (string-search "Restart" (tf-settings-view detail)))
      (select-window pane)
      (traceforge-settings--input "other")
      (should-not (string-search "sample" (tf-settings-view pane)))
      (traceforge-settings--filter 'plugins "AMP")
      (should (string-search "sample" (tf-settings-view pane)))
      (tf-settings-press traceforge-settings--nav "Keymap")
      (should-not (window-live-p detail)))
    (traceforge-settings-cancel)
    (should (file-exists-p (expand-file-name "plugins/sample.el" root)))
    (should-not (plist-get (car (traceforge-plugins-list)) :enabled))
    (should-not (file-exists-p file))))

(ert-deftest tf-settings-plugins-toggle ()
  "手動置入的外掛需要確認。套用後再停用並取消會保留啟用。"
  (tf-settings
    (make-directory (expand-file-name "plugins" root))
    (copy-file (tf-settings-package "1.0") (expand-file-name "plugins/sample.el" root))
    (tf-settings-plugins)
    (cl-letf (((symbol-function 'yes-or-no-p) #'ignore))
      (tf-settings-press traceforge-settings--details "Enable"))
    (should-not (plist-get (car (traceforge-plugins-list)) :enabled))
    (cl-letf (((symbol-function 'yes-or-no-p) #'always))
      (tf-settings-press traceforge-settings--details "Enable"))
    (traceforge-settings-apply)
    (tf-settings-press traceforge-settings--details "Disable")
    (cl-letf (((symbol-function 'yes-or-no-p) #'ignore))
      (tf-settings-press traceforge-settings--details "Enable"))
    (should (plist-get (car (traceforge-plugins-list)) :enabled))
    (tf-settings-press traceforge-settings--details "Disable")
    (should-not (plist-get (car (traceforge-plugins-list)) :enabled))
    (traceforge-settings-cancel)
    (should (plist-get (car (traceforge-plugins-list)) :enabled))
    (traceforge-plugins-restore [])
    (traceforge-settings-load)
    (traceforge-plugins-start)
    (should (= 1 tf-settings-count))))

(ert-deftest tf-settings-plugins-replace ()
  "取消取代後舊設定不會授權同名的新程式。"
  (tf-settings
    (tf-settings-plugins)
    (tf-settings-disk "1.0")
    (traceforge-settings-apply)
    (tf-settings-disk "2.0")
    (traceforge-settings-cancel)
    (traceforge-settings-load)
    (traceforge-plugins-start)
    (should (zerop tf-settings-count))
    (should (equal "2.0" (plist-get (car (traceforge-plugins-list)) :version)))
    (tf-settings-plugins)
    (should (string-search "變更" (tf-settings-view traceforge-settings--details)))))

(ert-deftest tf-settings-plugins-remove ()
  "移除後取消，重啟仍會列出已缺檔的原啟用項目。"
  (tf-settings
    (tf-settings-plugins)
    (tf-settings-disk "1.0")
    (traceforge-settings-apply)
    (cl-letf (((symbol-function 'yes-or-no-p) #'always))
      (tf-settings-press traceforge-settings--details "Uninstall"))
    (traceforge-settings-cancel)
    (traceforge-settings-load)
    (traceforge-plugins-start)
    (let ((item (car (traceforge-plugins-list))))
      (should-not (plist-get item :installed))
      (should (plist-get item :problem))
      (should (zerop tf-settings-count)))))

(ert-deftest tf-settings-plugins-fields ()
  "文字、開關及單選欄位會保存，重開仍可修改。"
  (tf-settings
    (traceforge-plugins-install (tf-settings-package "1.0") #'always)
    (traceforge-plugins-start)
    (tf-settings-plugins)
    (should-not (string-search "Restart required" (tf-settings-view traceforge-settings--details)))
    (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "我的偏好"))
              ((symbol-function 'x-popup-menu) (lambda (&rest _) "Blue")))
      (tf-settings-press traceforge-settings--details "My Title")
      (tf-settings-press traceforge-settings--details "On")
      (tf-settings-press traceforge-settings--details "Red"))
    (should (string-search "Restart required" (tf-settings-view traceforge-settings--details)))
    (traceforge-settings-ok)
    (traceforge-plugins-restore [])
    (traceforge-settings-load)
    (should (equal (traceforge-plugins-value "sample" "caption" t) "我的偏好"))
    (should (eq (traceforge-plugins-value "sample" "bars" t) :false))
    (should (equal (traceforge-plugins-value "sample" "style" t) "Blue"))))

(ert-deftest tf-settings-plugins-atomic ()
  "偏好結構錯誤不改變鍵位或外觀，寫入失敗保留擴充草稿。"
  (tf-settings
    (tf-settings-plugins)
    (tf-settings-disk "1.0")
    (let ((draft (traceforge-plugins-snapshot)))
      (cl-letf (((symbol-function 'rename-file) (lambda (&rest _) (error "唯讀"))))
        (should-error (traceforge-settings-apply)))
      (should (equal (traceforge-plugins-snapshot) draft)))
    (traceforge-settings-cancel)
    (with-temp-file file
      (insert (decode-coding-string
               (json-serialize (list :version 2 :plugins [["bad" "oops" []]]
                                     :keymap ["IntelliJ (Windows)" []]
                                     :appearance (plist-put (copy-sequence defaults) :size 13))) 'utf-8)))
    (should-error (traceforge-settings-load) :type 'user-error)
    (should (equal (traceforge-actions-snapshot) original))
    (should (equal (traceforge-appearance-current) defaults))
    (should (equal (traceforge-plugins-snapshot) []))))

(defun tf-settings-clear-request (changed)
  "清除缺檔的啟用要求。CHANGED 為真時改測被取代的內容。"
  (tf-settings
    (traceforge-plugins-install (tf-settings-package "1.0") #'always)
    (let ((state (traceforge-plugins-snapshot)))
      (aset (aref state 0) 2 [["caption" "偏好"]])
      (traceforge-plugins-restore state))
    (traceforge-settings-open)
    (traceforge-settings-ok)
    (let ((target (expand-file-name "plugins/sample.el" root)))
      (if changed (copy-file (tf-settings-package "2.0") target t) (delete-file target)))
    (traceforge-plugins-start)
    (tf-settings-plugins)
    (let ((text (tf-settings-view traceforge-settings--details)))
      (if changed
          (should (and (string-search "Enable" text) (string-search "Uninstall" text)
                       (string-search "內容已變更" text)))
        (should (and (string-search "Missing" text) (string-search "找不到外掛檔案" text)))
        (should-not (string-search "Uninstall" text))))
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) (ert-fail "停用不需信任"))))
      (tf-settings-press traceforge-settings--details "Disable"))
    (traceforge-settings-ok)
    (let ((traceforge-plugins--issues nil) (traceforge-plugins--started nil)
          (traceforge-plugins--attempted nil))
      (traceforge-settings-load)
      (traceforge-plugins-start)
      (should-not (traceforge-plugins-diagnostics))
      (should (equal (traceforge-plugins-snapshot) [["sample" "" [["caption" "偏好"]]]]))
      (should (= (length (traceforge-plugins-list)) (if changed 1 0))))))

(ert-deftest tf-settings-clear-changed ()
  "不信任新內容也可停用。"
  (tf-settings-clear-request t))

(ert-deftest tf-settings-clear-missing ()
  "缺檔時可停用，保存後消除錯誤。"
  (tf-settings-clear-request nil))

(ert-deftest tf-settings-confirm-long-path ()
  "信任提示保留完整訊息並分行，中文以雙寬計算。"
  (let ((prompt (concat "信任 C:/安裝/外掛/" (make-string 70 ?a)
                        "/測試套件.el？\n版本 1.0，將以目前使用者權限執行程式。"))
        actual)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (message) (setq actual message) t)))
      (should (traceforge-settings--confirm prompt)))
    (should (equal (string-replace "\n" "" actual) (string-replace "\n" "" prompt)))
    (dolist (line (split-string actual "\n")) (should (<= (string-width line) 30)))))

(require 'traceforge-trust-ui)

(defconst tf-settings-loc-title "Trusted Locations" "信任位置設定頁。")
(defconst tf-settings-loc-base "C:/TraceForge/測試 A/" "範例上層位置。")
(defconst tf-settings-loc-project "C:/TraceForge/測試 A/範例/" "範例子專案。")
(defconst tf-settings-loc-hidden "C:/TraceForge/測試 A/範例/Preview/" "不可因移除信任而消失的選擇。")
(defconst tf-settings-loc-label "C:\\TraceForge\\測試 A\\範例" "子專案顯示文字。")
(defconst tf-settings-loc-remove "−" "移除所選位置的按鈕。")
(defconst tf-settings-loc-revert "Revert changes" "捨棄位置草稿並重新讀取。")
(defconst tf-settings-loc-broken "{bad" "損壞的設定或信任記錄。")

(defun tf-settings-loc-open ()
  "由設定視窗左欄進入信任位置。"
  (traceforge-settings-open)
  (tf-settings-press traceforge-settings--nav tf-settings-loc-title)
  (should (window-live-p traceforge-settings--locations)))

(defun tf-settings-loc-rows ()
  "讀取右側實際清單的文字。"
  (tf-settings-view traceforge-settings--locations))

(defun tf-settings-loc-head ()
  "讀取清單上方的標題、訊息和工具列。"
  (tf-settings-view traceforge-settings--pane))

(defun tf-settings-loc-seed ()
  "準備明確信任的專案和未信任的子目錄。"
  (traceforge-trust-update (list (cons tf-settings-loc-project 'trusted) (cons tf-settings-loc-hidden 'preview))))

(defun tf-settings-loc-delete ()
  "選取範例專案並用減號移除。"
  (tf-settings-press traceforge-settings--locations tf-settings-loc-label)
  (tf-settings-press traceforge-settings--pane tf-settings-loc-remove))

(ert-deftest tf-settings-loc-lazy ()
  "未進入信任位置頁時不讀取或保存信任。"
  (tf-settings
    (let ((reject (lambda (&rest args) (ert-fail args))))
      (cl-letf (((symbol-function 'traceforge-trust-locations) reject)
                ((symbol-function 'traceforge-trust-replace) reject))
        (traceforge-settings-open)
        (tf-settings-press traceforge-settings--nav "Font")
        (traceforge-settings-ok)
        (should (file-exists-p file))))))

(ert-deftest tf-settings-loc-load ()
  "透過分類搜尋開啟清單，跨頁保留第一次讀取的資料，重開才重新讀取。"
  (tf-settings
    (tf-settings-loc-seed)
    (traceforge-settings-open)
    (traceforge-settings--filter 'pages "trusted")
    (should (string-search "Appearance & Behavior" (tf-settings-view traceforge-settings--nav)))
    (should-not (string-search "Keymap" (tf-settings-view traceforge-settings--nav)))
    (tf-settings-loc-open)
    (should (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (should-not (string-search "Preview" (tf-settings-loc-rows)))
    (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
    (traceforge-settings--filter 'pages "")
    (tf-settings-press traceforge-settings--nav "Plugins")
    (should-not (window-live-p traceforge-settings--locations))
    (traceforge-trust-update (list (cons tf-settings-loc-project nil)))
    (tf-settings-loc-open)
    (should-not (window-live-p traceforge-settings--details))
    (should (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (traceforge-settings-cancel)
    (traceforge-settings-open)
    (should (string-search "Nothing to show" (tf-settings-loc-rows)))))

(ert-deftest tf-settings-loc-remove ()
  "減號只刪草稿。切換頁面及還原不影響外觀和鍵位草稿。"
  (tf-settings
    (tf-settings-loc-seed)
    (tf-settings-loc-open)
    (tf-settings-change)
    (tf-settings-loc-delete)
    (should (string-search "Nothing to show" (tf-settings-loc-rows)))
    (should (eq 'trusted (car (traceforge-trust-choice tf-settings-loc-project))))
    (tf-settings-press traceforge-settings--nav "Keymap")
    (tf-settings-loc-open)
    (should-not (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (tf-settings-press traceforge-settings--pane tf-settings-loc-revert)
    (should (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
    (should (equal tf-settings-profile (traceforge-actions-current)))
    (should (equal "Islands Light" (plist-get (traceforge-appearance-current) :theme)))))

(ert-deftest tf-settings-loc-inherited ()
  "Alt+Delete 只移除所選位置，提示仍授權的上層，保留下層預覽。"
  (tf-settings
    (tf-settings-loc-seed)
    (traceforge-trust-update (list (cons tf-settings-loc-base 'trusted)))
    (tf-settings-loc-open)
    (select-window traceforge-settings--locations)
    (execute-kbd-macro (kbd "M-<delete>"))
    (should (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (tf-settings-press traceforge-settings--locations tf-settings-loc-label)
    (execute-kbd-macro (kbd "M-<delete>"))
    (should-not (string-search tf-settings-loc-label (tf-settings-loc-rows)))
    (should (string-search "C:\\TraceForge\\測試 A" (tf-settings-loc-head)))
    (tf-settings-press traceforge-settings--footer "OK")
    (should (equal (cons 'trusted tf-settings-loc-base) (traceforge-trust-choice tf-settings-loc-project)))
    (should (equal (cons 'preview tf-settings-loc-hidden) (traceforge-trust-choice tf-settings-loc-hidden)))
    (should-not (file-exists-p file))))

(ert-deftest tf-settings-loc-close ()
  "取消、Esc 與關窗捨棄未保存的信任編輯。"
  (tf-settings
    (tf-settings-loc-seed)
    (dolist (close '(cancel escape window))
      (tf-settings-loc-open)
      (tf-settings-loc-delete)
      (pcase close
        ('cancel (tf-settings-press traceforge-settings--footer "Cancel"))
        ('escape (execute-kbd-macro [escape]))
        ('window (delete-frame traceforge-settings--frame)))
      (should-not (frame-live-p traceforge-settings--frame))
      (should (eq 'trusted (car (traceforge-trust-choice tf-settings-loc-project)))))))

(ert-deftest tf-settings-loc-invalid ()
  "即使是禁止信任的磁碟根也能顯示、標示無效及移除。"
  (tf-settings
    (with-temp-file (expand-file-name "trust.json" root)
      (insert "[1,[[\"C:/\",\"trusted\"]]]"))
    (tf-settings-loc-open)
    (should (string-search "Invalid" (tf-settings-loc-rows)))
    (tf-settings-press traceforge-settings--locations "C:\\")
    (tf-settings-press traceforge-settings--pane tf-settings-loc-remove)
    (traceforge-settings-ok)
    (should-not (traceforge-trust-locations))))

(ert-deftest tf-settings-loc-damaged ()
  "信任記錄損壞時仍可保存其他設定，修復後能重讀。"
  (tf-settings
    (let ((path (expand-file-name "trust.json" root)))
      (with-temp-file path (insert tf-settings-loc-broken))
      (tf-settings-loc-open)
      (should (string-search "trust.json" (tf-settings-loc-head)))
      (should-not (string-search tf-settings-loc-remove (tf-settings-loc-head)))
      (tf-settings-change)
      (traceforge-settings-apply)
      (should (file-exists-p file))
      (should (equal tf-settings-loc-broken (tf-settings-raw path)))
      (delete-file path)
      (tf-settings-loc-seed)
      (tf-settings-press traceforge-settings--pane tf-settings-loc-revert)
      (should (string-search tf-settings-loc-label (tf-settings-loc-rows)))
      (should-not (string-search "trust.json" (tf-settings-loc-head))))))

(defun tf-settings-loc-bad-settings (file)
  "建立損壞的 FILE，啟用設定並準備移除專案。"
  (with-temp-file file (insert tf-settings-loc-broken))
  (traceforge-settings-enable)
  (tf-settings-loc-seed)
  (tf-settings-loc-open)
  (tf-settings-loc-delete))

(defun tf-settings-loc-unchanged (file)
  "確認 FILE 未覆寫，也沒有產生多餘備份。"
  (should (equal tf-settings-loc-broken (tf-settings-raw file)))
  (should-not (directory-files (file-name-directory file) nil "\\.bak\\'"))
  (should traceforge-settings--problem))

(ert-deftest tf-settings-loc-only ()
  "只移除信任，Apply 再 OK 均不影響損壞的設定。"
  (tf-settings
    (tf-settings-loc-bad-settings file)
    (tf-settings-press traceforge-settings--footer "Apply")
    (should (frame-live-p traceforge-settings--frame))
    (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
    (should-not (traceforge-trust-choice tf-settings-loc-project))
    (tf-settings-loc-unchanged file)
    (tf-settings-press traceforge-settings--footer "OK")
    (tf-settings-loc-unchanged file)))

(ert-deftest tf-settings-loc-after ()
  "移除信任後調整偏好，才備份壞設定並寫回。"
  (tf-settings
    (tf-settings-loc-bad-settings file)
    (traceforge-settings-apply)
    (tf-settings-loc-unchanged file)
    (tf-settings-change)
    (traceforge-settings-ok)
    (should (equal tf-settings-loc-broken (tf-settings-raw (car (directory-files root t "\\.bak\\'")))))
    (should-not traceforge-settings--problem)
    (should-not (equal tf-settings-loc-broken (tf-settings-raw file)))))

(ert-deftest tf-settings-loc-conflict ()
  "其他視窗正在保護此目錄時，報出衝突並保留原有預覽，復原後可關窗。"
  (tf-settings
    (tf-settings-loc-bad-settings file)
    (tf-settings-press traceforge-settings--nav "Keymap")
    (traceforge-trust-update (list (cons tf-settings-loc-project 'preview)))
    (should-error (traceforge-settings-ok) :type 'user-error)
    (should (eq traceforge-settings--frame (selected-frame)))
    (should (string-search tf-settings-loc-title (tf-settings-loc-head)))
    (should (string-search "重新讀取" (tf-settings-loc-head)))
    (should (string-search tf-settings-loc-project (tf-settings-loc-head)))
    (tf-settings-press traceforge-settings--pane tf-settings-loc-revert)
    (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
    (should (string-search "Nothing to show" (tf-settings-loc-rows)))
    (traceforge-settings-ok)
    (should (eq 'preview (car (traceforge-trust-choice tf-settings-loc-project))))
    (tf-settings-loc-unchanged file)))

(ert-deftest tf-settings-loc-settings-failure ()
  "寫入一般設定失敗時不曾保存信任，兩份草稿仍可重試。"
  (tf-settings
    (tf-settings-loc-seed)
    (tf-settings-loc-open)
    (tf-settings-loc-delete)
    (tf-settings-change)
    (cl-letf (((symbol-function 'traceforge-settings--save) (lambda (&rest _) (error "測試偏好失敗"))))
      (should-error (traceforge-settings-ok)))
    (should (eq 'trusted (car (traceforge-trust-choice tf-settings-loc-project))))
    (should (string-search tf-settings-loc-revert (tf-settings-loc-head)))
    (should (equal tf-settings-profile (traceforge-actions-current)))
    (traceforge-settings-ok)
    (should (file-exists-p file))
    (should-not (traceforge-trust-choice tf-settings-loc-project))))

(ert-deftest tf-settings-loc-retry ()
  "偏好已保存而信任失敗時，OK 保留草稿並提示部分成功，重試只寫信任。"
  (tf-settings
    (tf-settings-loc-seed)
    (tf-settings-loc-open)
    (tf-settings-loc-delete)
    (tf-settings-change)
    (cl-letf (((symbol-function 'traceforge-trust-replace) (lambda (&rest _) (user-error "測試衝突"))))
      (should-error (traceforge-settings-ok) :type 'user-error))
    (should (file-exists-p file))
    (should (frame-live-p traceforge-settings--frame))
    (should (string-search "設定已套用，信任未保存" (tf-settings-loc-head)))
    (should (string-search "測試衝突" (tf-settings-loc-head)))
    (should (eq 'trusted (car (traceforge-trust-choice tf-settings-loc-project))))
    (cl-letf (((symbol-function 'traceforge-settings--save) (lambda (&rest args) (ert-fail args))))
      (traceforge-settings-apply))
    (should-not (traceforge-trust-choice tf-settings-loc-project))
    (traceforge-settings-cancel)
    (should (equal tf-settings-profile (traceforge-actions-current)))))

(ert-deftest tf-settings-loc-reload-failure ()
  "保存完成後讀取失敗，須清除已提交草稿，明示結果並允許重新讀取。"
  (tf-settings
    (tf-settings-loc-seed)
    (tf-settings-loc-open)
    (tf-settings-loc-delete)
    (let ((replace (symbol-function 'traceforge-trust-replace))
          (read (symbol-function 'traceforge-trust-locations)) saved)
      (cl-letf (((symbol-function 'traceforge-trust-replace)
                 (lambda (&rest args) (setq saved (apply replace args))))
                ((symbol-function 'traceforge-trust-locations)
                 (lambda () (if saved (user-error "測試重讀失敗") (funcall read)))))
        (should-error (traceforge-settings-ok) :type 'user-error)))
    (should (string-search "信任已保存" (tf-settings-loc-head)))
    (should (string-search "測試重讀失敗" (tf-settings-loc-head)))
    (should-not (string-search "未保存" (tf-settings-loc-head)))
    (should-not (traceforge-trust-choice tf-settings-loc-project))
    (tf-settings-press traceforge-settings--pane tf-settings-loc-revert)
    (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))))

(ert-deftest tf-settings-loc-long ()
  "窄窗中可讀取完整中文路徑，方向鍵移至末列並捲動，工具列保持可見。"
  (tf-settings
    (let* ((name (concat "C:\\" (make-string 60 ?長) "\\"))
           (items (cl-loop for i below 40 collect (cons (format "%s%02d" name i) 'trusted))))
      (traceforge-trust-replace nil items)
      (tf-settings-loc-open)
      (let ((frame-resize-pixelwise t))
        (set-frame-size traceforge-settings--frame (traceforge-settings--px 566) (traceforge-settings--px 440) t))
      (redisplay t)
      (select-window traceforge-settings--locations)
      (should-not truncate-lines)
      (should (string-search (concat name "39") (tf-settings-loc-rows)))
      (execute-kbd-macro [down down up])
      (should (string-search "00" (thing-at-point 'line t)))
      (execute-kbd-macro [end])
      (redisplay t)
      (should (string-search "39" (thing-at-point 'line t)))
      (should (pos-visible-in-window-p (point)))
      (should (> (window-start) (point-min)))
      (should (window-live-p traceforge-settings--pane))
      (should (string-search tf-settings-loc-remove (tf-settings-loc-head)))
      (execute-kbd-macro (kbd "M-<delete>"))
      (should-not (string-search (concat name "39") (tf-settings-loc-rows)))
      (should (string-search "38" (thing-at-point 'line t)))
      (should (> (window-start) (point-min))))))

(ert-deftest tf-settings-loc-active ()
  "移除目前專案後立即顯示文件提示，焦點留在淺色設定視窗。"
  (tf-settings
    (let* ((project (expand-file-name "測試/" root))
           (sample (expand-file-name "sample.txt" project))
           (traceforge-trust-changed-hook nil))
      (make-directory project)
      (with-temp-file sample (insert "abc"))
      (traceforge-trust-update (list (cons project 'trusted)))
      (unwind-protect
          (progn
            (set-frame-size home 167 42)
            (traceforge-workbench-start project (find-file-noselect sample))
            (traceforge-trust-ui-mode 1)
            (traceforge-appearance-apply tf-settings-light)
            (tf-settings-loc-open)
            (tf-settings-press traceforge-settings--locations "測試")
            (tf-settings-press traceforge-settings--pane tf-settings-loc-remove)
            (should-not (window-parameter (traceforge-workbench-editor-window) 'header-line-format))
            (tf-settings-press traceforge-settings--footer "Apply")
            (should (eq traceforge-settings--frame (selected-frame)))
            (should (string-search "Safe mode" (car (window-parameter (traceforge-workbench-editor-window) 'header-line-format)))))
        (traceforge-settings-cancel)
        (traceforge-trust-ui-mode -1)
        (traceforge-workbench-stop)
        (when-let* ((buffer (get-file-buffer sample))) (kill-buffer buffer))))))

(require 'traceforge-editing)

(defconst tf-settings-loc-dialog "New Trusted Location" "新增窗標題。")
(defconst tf-settings-loc-add "+" "新增位置按鈕。")
(defconst tf-settings-loc-example "C:\\試用 目錄" "輸入法及單行測試文字。")

(defun tf-settings-loc-new (&optional shortcut)
  "用加號開啟新增窗。SHORTCUT 非空時改用清單的 Alt+Insert。"
  (if shortcut
      (progn (select-window traceforge-settings--locations) (execute-kbd-macro (kbd "M-<insert>")))
    (tf-settings-press traceforge-settings--pane tf-settings-loc-add))
  (let ((child (selected-frame)))
    (should (eq traceforge-settings--frame (frame-parent child)))
    (should (eq child traceforge-settings--dialog))
    (should (eq 'ok traceforge-settings--target))
    child))

(defun tf-settings-loc-input (value)
  "從預設按鈕按兩次 Tab 並輸入 VALUE。"
  (execute-kbd-macro [tab tab])
  (should (eq 'path traceforge-settings--target))
  (should (eq traceforge-settings--path (selected-window)))
  (execute-kbd-macro value)
  (should (equal (buffer-string) value)))

(defun tf-settings-loc-submit (dir)
  "以鍵盤開啟新增窗並提交 DIR。"
  (let ((child (tf-settings-loc-new t)))
    (tf-settings-loc-input dir)
    (execute-kbd-macro [return])
    (should-not (frame-live-p child))
    (should (eq traceforge-settings--locations (selected-window)))))

(defun tf-settings-loc-dir (base name)
  "在 BASE 建立 NAME 並回傳目錄鍵。"
  (let ((dir (expand-file-name name base)))
    (make-directory dir t)
    (traceforge-trust-directory dir)))

(ert-deftest tf-settings-loc-new-focus ()
  "加號開啟的新增窗以 OK 為預設，按鈕一般字元不改搜尋或路徑，焦點可循環。"
  (tf-settings
    (tf-settings-loc-open)
    (let ((child (tf-settings-loc-new)) (query traceforge-settings--query))
      (redisplay t)
      (should (string-search tf-settings-loc-dialog (tf-settings-view traceforge-settings--title)))
      (should (< (abs (- (frame-outer-width child) (traceforge-settings--px 361))) 12))
      (should (< (abs (- (frame-outer-height child) (traceforge-settings--px 117))) 12))
      (execute-kbd-macro "abc")
      (should (equal traceforge-settings--query query))
      (should (string-empty-p (tf-settings-view traceforge-settings--path)))
      (dolist (target '(cancel path browse ok))
        (execute-kbd-macro [tab])
        (should (eq target traceforge-settings--target)))
      (dolist (target '(browse path cancel ok))
        (execute-kbd-macro [backtab])
        (should (eq target traceforge-settings--target)))
      (execute-kbd-macro [tab return])
      (should-not (frame-live-p child))
      (should (eq traceforge-settings--locations (selected-window))))))

(ert-deftest tf-settings-loc-new-close ()
  "取消、×、Esc、Alt+F4、Ctrl+G 只放棄輸入，不關設定或清除草稿。"
  (tf-settings
    (tf-settings-loc-open)
    (let ((dir (tf-settings-loc-dir root "先前")))
      (tf-settings-loc-submit dir)
      (dolist (how (list 'cancel 'cross [escape] (kbd "M-<f4>") (kbd "C-g")))
        (let ((child (tf-settings-loc-new t)))
          (tf-settings-loc-input tf-settings-loc-example)
          (pcase how
            ('cancel (tf-settings-press traceforge-settings--buttons "Cancel"))
            ('cross (tf-settings-press traceforge-settings--title "×"))
            (_ (execute-kbd-macro how)))
          (should-not (frame-live-p child))
          (should (eq traceforge-settings--locations (selected-window)))
          (should (equal (traceforge-settings--trusted) (list dir)))))
      (traceforge-settings-cancel)
      (should-not (traceforge-trust-locations)))))

(ert-deftest tf-settings-loc-new-parent ()
  "直接關閉設定視窗時清除新增窗、專用緩衝區和按鍵攔截。"
  (tf-settings
    (tf-settings-loc-open)
    (let* ((child (tf-settings-loc-new t)) (buffers (mapcar #'window-buffer (window-list child 'no-minibuffer))))
      (tf-settings-loc-input tf-settings-loc-example)
      (delete-frame traceforge-settings--frame t)
      (should-not (frame-live-p child))
      (should-not traceforge-settings--dialog)
      (should-not (seq-some #'buffer-live-p buffers))
      (should (eq origin (selected-window)))
      (should-not (frame-focus home))
      (should-not (traceforge-trust-locations)))))

(ert-deftest tf-settings-loc-new-order ()
  "連續新增兩個位置，不預選，新列在前，按 Apply 才保存，重開順序不變。"
  (tf-settings
    (let ((a (tf-settings-loc-dir root "新增 a")) (b (tf-settings-loc-dir root "新增 b")))
      (tf-settings-loc-open)
      (tf-settings-loc-new)
      (tf-settings-loc-input a)
      (tf-settings-press traceforge-settings--buttons "OK")
      (should-not traceforge-settings--selected)
      (tf-settings-loc-submit b)
      (should-not traceforge-settings--selected)
      (should (equal (traceforge-settings--trusted) (list b a)))
      (should (string-search tf-settings-loc-revert (tf-settings-loc-head)))
      (should-not (traceforge-trust-locations))
      (tf-settings-press traceforge-settings--footer "Apply")
      (should-not (file-exists-p file))
      (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
      (traceforge-settings-cancel)
      (tf-settings-loc-open)
      (should (< (string-search "新增 b" (tf-settings-loc-rows)) (string-search "新增 a" (tf-settings-loc-rows))))
      (should (equal (traceforge-trust-locations) (list (cons b 'trusted) (cons a 'trusted)))))))

(ert-deftest tf-settings-loc-new-repeated ()
  "忽略斜線、大小寫與尾斜線差異，重複時定位原列，重加撤銷移除。"
  (tf-settings
    (let* ((a (tf-settings-loc-dir root "First")) (b (tf-settings-loc-dir root "Second"))
           (other (upcase (subst-char-in-string ?/ ?\\ (directory-file-name a)))))
      (traceforge-trust-update (list (cons a 'trusted) (cons b 'trusted)))
      (tf-settings-loc-open)
      (tf-settings-loc-submit other)
      (should (equal traceforge-settings--selected a))
      (should-not traceforge-settings--changes)
      (execute-kbd-macro (kbd "M-<delete>"))
      (should (equal (traceforge-settings--trusted) (list b)))
      (tf-settings-loc-submit other)
      (should (equal (traceforge-settings--trusted) (list b a)))
      (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
      (should-not traceforge-settings--changes))))

(ert-deftest tf-settings-loc-new-undo ()
  "移除新增位置後草稿恢復乾淨，新增後 Revert 也不寫入。"
  (tf-settings
    (let ((a (tf-settings-loc-dir root "新增")))
      (tf-settings-loc-open)
      (tf-settings-loc-submit a)
      (execute-kbd-macro (kbd "<down> M-<delete>"))
      (should-not (traceforge-settings--trusted))
      (should-not traceforge-settings--changes)
      (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
      (tf-settings-loc-submit a)
      (tf-settings-press traceforge-settings--pane tf-settings-loc-revert)
      (should-not (traceforge-settings--trusted))
      (should-not (traceforge-trust-locations)))))

(defun tf-settings-loc-invalid (path hint)
  "送出 PATH 後新增窗保留文字並顯示 HINT，未變更草稿。"
  (let ((child (tf-settings-loc-new)))
    (tf-settings-loc-input path)
    (execute-kbd-macro [return])
    (redisplay t)
    (should (eq child (selected-frame)))
    (should (eq traceforge-settings--path (selected-window)))
    (should (equal path (buffer-string)))
    (should (string-search hint (tf-settings-view traceforge-settings--buttons)))
    (should (string-search "Cancel" (tf-settings-view traceforge-settings--buttons)))
    (with-selected-window traceforge-settings--buttons
      (should (pos-visible-in-window-p (1- (point-max)))))
    (should-not traceforge-settings--changes)
    (execute-kbd-macro [escape])))

(ert-deftest tf-settings-loc-new-invalid ()
  "空白、相對、過大範圍、網路、雙向控制字元、不存在和檔案都有具體錯誤。"
  (tf-settings
    (tf-settings-loc-open)
    (with-temp-file file (insert "sample"))
    (tf-settings-loc-invalid "" "輸入")
    (tf-settings-loc-invalid "   " "輸入")
    (tf-settings-loc-invalid "relative" "完整")
    (tf-settings-loc-invalid "C:\\" "範圍")
    (tf-settings-loc-invalid "//server/share" "網路")
    (tf-settings-loc-invalid "C:/bad\u202eexe" "雙向")
    (tf-settings-loc-invalid (expand-file-name "不存在" root) "目錄")
    (tf-settings-loc-invalid file "目錄")
    (should-not (traceforge-trust-locations))))

(ert-deftest tf-settings-loc-new-io ()
  "鍵入路徑不查目錄，禁止範圍和網路共用不交給磁碟檢查。"
  (tf-settings
    (tf-settings-loc-open)
    (let ((native (symbol-function 'file-directory-p)) inspected
          (forbidden '("C:\\" "//server/share/")))
      (dolist (path (cons root forbidden))
        (tf-settings-loc-new)
        (setq inspected nil)
        (cl-letf (((symbol-function 'file-directory-p)
                   (lambda (name)
                     (if (or (string-prefix-p "//server" name)
                             (string-prefix-p "\\\\server" name)
                             (equal (subst-char-in-string ?\\ ?/ name) "C:/")
                             (string-prefix-p root name t))
                         (progn (push name inspected) nil)
                       (funcall native name)))))
          (tf-settings-loc-input path)
          (when (member path forbidden) (execute-kbd-macro [return])))
        (should-not inspected)
        (execute-kbd-macro [escape])))))

(ert-deftest tf-settings-loc-new-preview ()
  "明確預覽要確認完整路徑。否決或關窗不改輸入，移除提升草稿後仍是預覽。"
  (tf-settings
    (let* ((dir (tf-settings-loc-dir root "原本預覽"))
           (input (upcase dir)) question result)
      (traceforge-trust-update (list (cons dir 'preview)))
      (tf-settings-loc-open)
      (tf-settings-loc-new)
      (tf-settings-loc-input input)
      (cl-letf (((symbol-function 'traceforge-settings--confirm)
                 (lambda (text) (setq question text) (if (eq result 'quit) (signal 'quit nil) result))))
        (dolist (how '(nil quit))
          (setq result how)
          (execute-kbd-macro [return])
          (should (string-search (traceforge-settings--location-name dir) question))
          (should (eq traceforge-settings--path (selected-window)))
          (should (equal input (buffer-string)))
          (should-not traceforge-settings--changes))
        (setq result t)
        (execute-kbd-macro [return])
        (should (equal (traceforge-settings--trusted) (list dir)))
        (should (eq 'preview (car (traceforge-trust-choice dir))))
        (execute-kbd-macro (kbd "<down> M-<delete>"))
        (should-not traceforge-settings--changes)
        (should-not (string-search tf-settings-loc-revert (tf-settings-loc-head)))
        (should (equal (traceforge-settings--draft) (list (cons dir 'preview))))
        (tf-settings-loc-submit input)
        (traceforge-settings-ok)
        (should (equal (traceforge-trust-locations) (list (cons dir 'trusted))))))))

(ert-deftest tf-settings-loc-new-inherit ()
  "在預覽目錄下明確新增信任位置，不改上層也不詢問。"
  (tf-settings
    (let* ((parent (tf-settings-loc-dir root "Preview")) (dir (tf-settings-loc-dir parent "Trusted")) asked)
      (traceforge-trust-update (list (cons parent 'preview)))
      (tf-settings-loc-open)
      (cl-letf (((symbol-function 'traceforge-settings--confirm) (lambda (_) (setq asked t))))
        (tf-settings-loc-submit dir))
      (should-not asked)
      (traceforge-settings-ok)
      (should (equal (traceforge-trust-locations) (list (cons dir 'trusted) (cons parent 'preview)))))))

(ert-deftest tf-settings-loc-new-broken ()
  "信任記錄損壞時隱藏加號，Alt+Insert 不開窗。"
  (tf-settings
    (with-temp-file (expand-file-name "trust.json" root) (insert tf-settings-loc-broken))
    (tf-settings-loc-open)
    (should-not (string-search tf-settings-loc-add (tf-settings-loc-head)))
    (execute-kbd-macro (kbd "M-<insert>"))
    (should (eq traceforge-settings--frame (selected-frame)))
    (should-not traceforge-settings--changes)))

(ert-deftest tf-settings-loc-new-browser ()
  "原生目錄選擇從有效輸入或工作台根開始，選完回到路徑欄並全選。"
  (tf-settings
    (let ((project (tf-settings-loc-dir root "Repo")) (sub (tf-settings-loc-dir root "資料")) args)
      (tf-settings-loc-open)
      (tf-settings-loc-new t)
      (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () project))
                ((symbol-function 'x-file-dialog)
                 (lambda (&rest values) (setq args values) sub)))
        (execute-kbd-macro [backtab return])
        (should (equal (cdr args) (list project nil t t)))
        (should (eq traceforge-settings--path (selected-window)))
        (should (equal (traceforge-settings--location-name sub) (buffer-string)))
        (should (and (region-active-p) (= (region-beginning) (point-min)) (= (region-end) (point-max))))
        (execute-kbd-macro [tab 32])
        (should (equal (cdr args) (list sub nil t t)))
        (execute-kbd-macro [return])
        (should (equal (traceforge-settings--trusted) (list sub)))))))

(ert-deftest tf-settings-loc-new-browser-cancel ()
  "選擇器取消或中斷不改文字，返回時設定已關閉也不接受結果。"
  (tf-settings
    (tf-settings-loc-open)
    (tf-settings-loc-new)
    (tf-settings-loc-input tf-settings-loc-example)
    (dolist (result '(nil quit closed))
      (cl-letf (((symbol-function 'x-file-dialog)
                 (lambda (&rest _)
                   (pcase result
                     ('quit (signal 'quit nil))
                     ('closed (traceforge-settings-cancel) root)))))
        (execute-kbd-macro [tab return]))
      (unless (eq result 'closed)
        (should (eq traceforge-settings--path (selected-window)))
        (should (equal tf-settings-loc-example (buffer-string)))))
    (should-not traceforge-settings--dialog)
    (should (eq origin (selected-window)))
    (should-not (traceforge-trust-locations))))

(ert-deftest tf-settings-loc-new-edit ()
  "使用目前方案的複製與貼上、多行拒絕，保留選取，可復原替換。"
  (tf-settings
    (traceforge-actions-unregister tf-settings-action)
    (unwind-protect
        (let ((kill-ring nil) (kill-ring-yank-pointer nil)
              (interprogram-cut-function nil) (interprogram-paste-function nil))
          (traceforge-editing-mode 1)
          (traceforge-actions-copy tf-settings-profile)
          (traceforge-actions-bind "$Copy" '("C-k C-c"))
          (traceforge-actions-bind "$Paste" '("C-k C-v"))
          (tf-settings-loc-open)
          (tf-settings-loc-new t)
          (tf-settings-loc-input tf-settings-loc-example)
          (execute-kbd-macro (kbd "C-a C-k C-c"))
          (should (equal tf-settings-loc-example (current-kill 0)))
          (execute-kbd-macro (kbd "C-a"))
          (kill-new "不要\n分行")
          (should-error (call-interactively (key-binding (kbd "C-k C-v"))) :type 'user-error)
          (should (region-active-p))
          (should (equal tf-settings-loc-example (buffer-string)))
          (kill-new "另一個目錄\r\n")
          (undo-boundary)
          (execute-kbd-macro (kbd "C-k C-v"))
          (should (equal "另一個目錄" (buffer-string)))
          (undo-boundary)
          (execute-kbd-macro (kbd "C-z"))
          (should (equal tf-settings-loc-example (buffer-string)))
          (should (string-empty-p traceforge-settings--query)))
      (traceforge-settings-cancel)
      (traceforge-editing-mode -1)
      (traceforge-actions-register tf-settings-action #'ignore '(:context editor :keys ("C-d"))))))

(ert-deftest tf-settings-loc-new-long ()
  "淺色窄窗仍可編輯完整中文長路徑並用預設按鈕提交。"
  (tf-settings
    (let ((dir (tf-settings-loc-dir root (make-string 66 ?長)))
          (frame-resize-pixelwise t))
      (traceforge-appearance-apply tf-settings-light)
      (tf-settings-loc-open)
      (set-frame-size traceforge-settings--frame (traceforge-settings--px 562) (traceforge-settings--px 428) t)
      (redisplay t)
      (tf-settings-loc-new t)
      (tf-settings-loc-input dir)
      (redisplay t)
      (should truncate-lines)
      (should (pos-visible-in-window-p (point)))
      (execute-kbd-macro [tab tab return])
      (should (equal (traceforge-settings--trusted) (list dir)))
      (should (string-search (traceforge-settings--location-name dir) (tf-settings-loc-rows))))))

(ert-deftest tf-settings-loc-new-active ()
  "加入目前專案立即解除安全提示，移除後再出現，Apply 不移走設定焦點。"
  (tf-settings
    (let* ((project (tf-settings-loc-dir root "工作台"))
           (sample (expand-file-name "main.txt" project))
           (traceforge-trust-changed-hook nil))
      (with-temp-file sample (insert "abc"))
      (unwind-protect
          (progn
            (set-frame-size home 167 42)
            (traceforge-workbench-start project (find-file-noselect sample))
            (traceforge-trust-ui-mode 1)
            (tf-settings-loc-open)
            (tf-settings-loc-submit project)
            (should (window-parameter (traceforge-workbench-editor-window) 'header-line-format))
            (tf-settings-press traceforge-settings--footer "Apply")
            (should (eq traceforge-settings--frame (selected-frame)))
            (should-not (window-parameter (traceforge-workbench-editor-window) 'header-line-format))
            (tf-settings-press traceforge-settings--locations "工作台")
            (execute-kbd-macro (kbd "M-<delete>"))
            (tf-settings-press traceforge-settings--footer "Apply")
            (should (eq traceforge-settings--frame (selected-frame)))
            (should (window-parameter (traceforge-workbench-editor-window) 'header-line-format)))
        (traceforge-settings-cancel)
        (traceforge-trust-ui-mode -1)
        (traceforge-workbench-stop)
        (when-let* ((buffer (get-file-buffer sample))) (kill-buffer buffer))))))

(ert-deftest tf-settings-loc-new-damaged-show ()
  "顯示時出錯清理欄位與攔截，保留清單及設定視窗。"
  (tf-settings
    (tf-settings-loc-open)
    (let ((before (frame-list)) (keys emulation-mode-map-alists))
      (cl-letf (((symbol-function 'traceforge-popup-show)
                 (lambda (&rest _) (user-error "測試顯示失敗"))))
        (should-error (tf-settings-press traceforge-settings--pane tf-settings-loc-add) :type 'user-error))
      (should-not traceforge-settings--dialog)
      (should (equal before (frame-list)))
      (should (equal keys emulation-mode-map-alists))
      (should (eq traceforge-settings--frame (selected-frame)))
      (tf-settings-loc-submit (tf-settings-loc-dir root "重試")))))

(ert-deftest tf-settings-loc-fix-native ()
  "用 Enter 提交既有預覽目錄時，原生確認窗含完整目錄。"
  (tf-settings
    (let ((dir (tf-settings-loc-dir root "原生確認")) native question)
      (traceforge-trust-update (list (cons dir 'preview)))
      (tf-settings-loc-open)
      (tf-settings-loc-new)
      (tf-settings-loc-input dir)
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (text) (setq native (use-dialog-box-p) question text) nil)))
        (execute-kbd-macro [return]))
      (should (string-search (traceforge-settings--location-name dir) (string-replace "\n" "" question)))
      (should native))))

(ert-deftest tf-settings-loc-fix-plugin ()
  "手動置入外掛後用 Enter 啟用也要顯示原生信任確認。"
  (tf-settings
    (make-directory (expand-file-name "plugins" root))
    (copy-file (tf-settings-package "1.0") (expand-file-name "plugins/sample.el" root))
    (tf-settings-plugins)
    (select-window traceforge-settings--details)
    (goto-char (point-min))
    (search-forward "Enable")
    (backward-char)
    (let (native asked)
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (_) (setq asked t native (use-dialog-box-p)) nil)))
        (execute-kbd-macro [return]))
      (should asked)
      (should native))))

(ert-deftest tf-settings-loc-fix-dismiss ()
  "拒絕或關閉原生確認窗不改新增窗大小、焦點和輸入。"
  (tf-settings
    (let ((dir (tf-settings-loc-dir root "取消")))
      (traceforge-trust-update (list (cons dir 'preview)))
      (tf-settings-loc-open)
      (tf-settings-loc-new)
      (tf-settings-loc-input dir)
      (let ((height (frame-pixel-height traceforge-settings--dialog)))
        (dolist (result '(nil quit))
          (cl-letf (((symbol-function 'yes-or-no-p)
                     (lambda (_) (when result (signal 'quit nil)))))
            (execute-kbd-macro [return]))
          (should (eq traceforge-settings--path (selected-window)))
          (should (equal (buffer-string) dir))
          (should (= height (frame-pixel-height traceforge-settings--dialog)))
          (should-not traceforge-settings--changes))))))

(defun tf-settings-loc-blank ()
  "開窗後提交空白，回傳驗證視窗高度。"
  (tf-settings-loc-open)
  (tf-settings-loc-new)
  (execute-kbd-macro [return])
  (redisplay t)
  (should (string-search "請輸入目錄" (tf-settings-view traceforge-settings--buttons)))
  (frame-pixel-height traceforge-settings--dialog))

(defun tf-settings-loc-message (height present)
  "檢查高度 HEIGHT、焦點和是否仍應顯示提示 PRESENT。"
  (redisplay t)
  (should (= height (frame-pixel-height traceforge-settings--dialog)))
  (should (eq traceforge-settings--path (selected-window)))
  (should (eq present (not (null (string-search "請輸入目錄" (tf-settings-view traceforge-settings--buttons)))))))

(ert-deftest tf-settings-loc-fix-type ()
  "輸入清除舊錯誤，欄位與視窗不跳動。"
  (tf-settings
    (let ((height (tf-settings-loc-blank)))
      (execute-kbd-macro "C")
      (tf-settings-loc-message height nil))))

(ert-deftest tf-settings-loc-fix-paste ()
  "單行貼上清除舊錯誤，保留焦點。"
  (tf-settings
    (let ((height (tf-settings-loc-blank)) (interprogram-paste-function nil)
          (kill-ring (list tf-settings-loc-example)) (kill-ring-yank-pointer nil))
      (call-interactively (or (command-remapping #'traceforge-editing-paste) (ert-fail "沒有單行貼上")))
      (should (equal tf-settings-loc-example (buffer-string)))
      (tf-settings-loc-message height nil))))

(ert-deftest tf-settings-loc-fix-pick ()
  "目錄選擇器填入內容後清除舊錯誤。"
  (tf-settings
    (let ((height (tf-settings-loc-blank)))
      (cl-letf (((symbol-function 'x-file-dialog) (lambda (&rest _) root)))
        (execute-kbd-macro [tab return]))
      (should (region-active-p))
      (tf-settings-loc-message height nil))))

(ert-deftest tf-settings-loc-fix-cancel ()
  "取消選擇器仍顯示錯誤。"
  (tf-settings
    (let ((height (tf-settings-loc-blank)))
      (cl-letf (((symbol-function 'x-file-dialog) #'ignore))
        (execute-kbd-macro [tab return]))
      (tf-settings-loc-message height t))))

(defun tf-settings-loc-gap ()
  "按鈕與欄位保持間隔，整個按鈕列可見。"
  (redisplay t)
  (with-current-buffer (window-buffer traceforge-settings--buttons)
    (save-excursion
      (goto-char (point-min))
      (search-forward "OK")
      (should (pos-visible-in-window-p (point) traceforge-settings--buttons))
      ;; 字形本身在列內有上邊距，須檢查含按鈕底色與邊框的整列。
      (let ((row (window-line-height (1- (line-number-at-pos)) traceforge-settings--buttons)))
        (should (> (nth 2 row) 0))
        (should (zerop (nth 3 row))))
      (search-forward "Cancel")
      (should (pos-visible-in-window-p (point) traceforge-settings--buttons)))))

(ert-deftest tf-settings-loc-fix-gap ()
  "正常高度和驗證後的按鈕列都留有間隔。"
  (tf-settings
    (tf-settings-loc-open)
    (tf-settings-loc-new)
    (tf-settings-loc-gap)
    (execute-kbd-macro [return])
    (tf-settings-loc-gap)))

(defmacro tf-settings-loc-picked (&rest body)
  "以選擇器填入新路徑，再執行 BODY。"
  (declare (indent 0))
  `(tf-settings
     (let ((selection delete-selection-mode)
           (path (traceforge-settings--location-name (traceforge-trust-directory root))))
       (unwind-protect
           (cl-letf (((symbol-function 'x-file-dialog) (lambda (&rest _) root)))
             (delete-selection-mode 1)
             (tf-settings-loc-open)
             (tf-settings-loc-new)
             (execute-kbd-macro [backtab return])
             (should (region-active-p))
             (should (equal path (buffer-string)))
             ,@body)
         (delete-selection-mode (if selection 1 -1))))))

(ert-deftest tf-settings-loc-fix-end ()
  "選取目錄後按 End 可以直接續輸入反斜線。"
  (tf-settings-loc-picked
    (execute-kbd-macro [end ?\\])
    (should (equal (concat path "\\") (buffer-string)))))

(ert-deftest tf-settings-loc-fix-left ()
  "選取目錄後按 Left 解除全選並往前一個字。"
  (tf-settings-loc-picked
    (execute-kbd-macro [left])
    (should (= (point) (1- (point-max))))
    (should-not (region-active-p))))

(ert-deftest tf-settings-loc-fix-replace ()
  "不先移動時直接取代整段。"
  (tf-settings-loc-picked
    (execute-kbd-macro "X")
    (should (equal "X" (buffer-string)))))

(ert-deftest tf-settings-loc-fix-twice ()
  "連續選取兩次也可用 End 解除選取。"
  (tf-settings-loc-picked
    (execute-kbd-macro [tab return end])
    (should-not (region-active-p))
    (should-not (eq 'only (car-safe transient-mark-mode)))))

(defun tf-settings-loc-keyboard-question ()
  "以 Enter 提交，核對 Emacs 31.1 yes-or-no-p 在非選單操作的原生視窗條件。"
  (let (event native)
    (cl-letf (((symbol-function 'yes-or-no-p)
               (lambda (_)
                 (setq event last-input-event
                       native (and use-dialog-box event
                                   (or (consp last-nonmenu-event)
                                       (and (null last-nonmenu-event) (consp event)))))
                 nil)))
      (execute-kbd-macro [return]))
    (should event)
    (should-not (consp event))
    (should native)))

(ert-deftest tf-settings-loc-keyboard-promote ()
  "鍵盤提交安全預覽目錄時，確認窗不可落到工作台。"
  (tf-settings
    (let ((dir (tf-settings-loc-dir root "確認視窗")))
      (traceforge-trust-update (list (cons dir 'preview)))
      (tf-settings-loc-open)
      (tf-settings-loc-new)
      (tf-settings-loc-input dir)
      (tf-settings-loc-keyboard-question))))

(ert-deftest tf-settings-loc-keyboard-plugin ()
  "鍵盤啟用新外掛時，確認窗不可落到工作台。"
  (tf-settings
    (make-directory (expand-file-name "plugins" root))
    (copy-file (tf-settings-package "1.0") (expand-file-name "plugins/sample.el" root))
    (tf-settings-plugins)
    (select-window traceforge-settings--details)
    (goto-char (point-min))
    (search-forward "Enable")
    (backward-char)
    (tf-settings-loc-keyboard-question)))

(defmacro tf-settings-uninstall (&rest body)
  "開啟隔離的測試外掛頁，執行 BODY 並確認檔案內容未變。"
  (declare (indent 0))
  `(tf-settings
     (make-directory (expand-file-name "plugins" root))
     (let* ((source (tf-settings-package "1.0"))
            (target (expand-file-name "plugins/sample.el" root))
            (original-bytes (tf-settings-raw source)))
       (copy-file source target)
       (tf-settings-plugins)
       (select-window traceforge-settings--details)
       (goto-char (point-min))
       (search-forward "Uninstall")
       (backward-char)
       ,@body
       (should (equal original-bytes (tf-settings-raw target))))))

(ert-deftest tf-settings-uninstall-keyboard ()
  "以 Enter 觸發立即移除時不使用預設同意的原生確認窗。"
  (tf-settings-uninstall
    (let (event native)
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (_)
                   (setq event last-input-event
                         native (and use-dialog-box (consp last-nonmenu-event)))
                   nil)))
        (execute-kbd-macro [return]))
      (should event)
      (should-not (consp event))
      (should-not native))))

(ert-deftest tf-settings-uninstall-mouse ()
  "以滑鼠移除時仍使用原生確認窗，拒絕後保留檔案。"
  (tf-settings-uninstall
    (let ((last-input-event (list 'mouse-1 (list (selected-window) (point) '(1 . 1) 0)))
          native)
      (cl-letf (((symbol-function 'yes-or-no-p)
                 (lambda (_)
                   (setq native (and use-dialog-box
                                     (or (consp last-nonmenu-event)
                                         (and (null last-nonmenu-event) (consp last-input-event)))))
                   nil)))
        (button-activate (button-at (point))))
      (should native))))

(ert-deftest tf-settings-uninstall-quit ()
  "中止移除確認時，保留原始套件。"
  (tf-settings-uninstall
    (let (asked)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) (setq asked t) (signal 'quit nil))))
        (condition-case nil (button-activate (button-at (point))) (quit nil)))
      (should asked))))

(ert-deftest tf-settings-select-end ()
  "路徑欄 Ctrl+A 後可用 End 追加文字。"
  (tf-settings
    (traceforge-actions-unregister tf-settings-action)
    (unwind-protect
        (progn
          (traceforge-editing-mode 1)
          (tf-settings-loc-open)
          (tf-settings-loc-new)
          (tf-settings-loc-input tf-settings-loc-example)
          (execute-kbd-macro (kbd "C-a <end> x"))
          (should (equal (concat tf-settings-loc-example "x") (buffer-string))))
      (traceforge-settings-cancel)
      (traceforge-editing-mode -1)
      (traceforge-actions-register tf-settings-action #'ignore '(:context editor :keys ("C-d"))))))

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
