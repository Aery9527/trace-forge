;;; code-mereology-leaf: lisp/sd-leaf-actions.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-actions)

(defconst tf-action-base "IntelliJ (Windows)" "內建 Windows 鍵位。")
(defconst tf-action-idea "IDEA · Windows copy" "IDEA 個人方案。")
(defconst tf-action-go "GoLand · Windows copy" "GoLand 個人方案。")
(defconst tf-action-copy "測試方案" "在工作階段建立的複製品。")
(defconst tf-action-complete "CodeCompletion" "標準補全識別碼。")
(defconst tf-action-alt '("M-,") "個人補全鍵。")
(defconst tf-action-standard '("C-SPC") "Windows 標準補全鍵。")
(defconst tf-action-mouse "C-<mouse-1>" "按住 Ctrl 並按滑鼠左鍵。")

(defmacro tf-with-actions (&rest body)
  "在新的鍵位方案集合與文字編輯區內執行 BODY。"
  (declare (indent 0))
  `(with-temp-buffer
     (text-mode)
     (let ((traceforge-actions--registry nil)
           (traceforge-actions--copies nil)
           (traceforge-actions--profile tf-action-idea))
       (unwind-protect
           (progn (traceforge-actions-mode 1) ,@body)
         (traceforge-actions-mode -1)))))

(defun tf-actions-register-commit ()
  "登記開啟 Commit 的預設快捷鍵。"
  (traceforge-actions-register "CheckinProject" #'forward-char '(:keys ("C-k"))))

(ert-deftest tf-actions-commit-chord ()
  "既有個人方案可含連續鍵，未選用的內建方案仍保留單鍵。"
  (tf-with-actions
    (tf-actions-register-commit)
    (traceforge-actions-register "Prev" #'backward-char nil)
    (let ((state ["舊方案" [["舊方案" [] [["Prev" "C-k C-h"]]]]]))
      (traceforge-actions-restore state)
      (should (equal (traceforge-actions-snapshot) state))
      (should-not (traceforge-actions-keys "CheckinProject"))
      (should-not (traceforge-actions-find "C-k"))
      (should (eq (key-binding (kbd "C-k C-h")) #'backward-char))
      (traceforge-actions-select tf-action-base)
      (should (equal (traceforge-actions-name "CheckinProject") "Commit…"))
      (should (equal (traceforge-actions-find "C-k") '("CheckinProject")))
      (should (eq (key-binding (kbd "C-k")) #'forward-char))
      (traceforge-actions-select "舊方案")
      (traceforge-actions-copy "複製")
      (should-not (traceforge-actions-keys "CheckinProject"))
      (traceforge-actions-bind "Prev" nil)
      (should (equal (traceforge-actions-keys "CheckinProject") '("C-k")))
      (traceforge-actions-reset "Prev")
      (should (eq (key-binding (kbd "C-k C-h")) #'backward-char)))))

(ert-deftest tf-actions-commit-global ()
  "單鍵只讓給全域。明確的個人改鍵或解除照舊。"
  (tf-with-actions
    (traceforge-actions-register "Prev" #'backward-char nil)
    (traceforge-actions-restore ["舊方案" [["舊方案" [["Prev" "C-k"]] []]]])
    (tf-actions-register-commit)
    (should (equal (traceforge-actions-find "C-k") '("Prev")))
    (traceforge-actions-bind "CheckinProject" '("C-j"))
    (should (eq (key-binding (kbd "C-j")) #'forward-char))
    (should-error (traceforge-actions-bind "CheckinProject" '("C-k")) :type 'user-error)
    (should (eq (key-binding (kbd "C-k")) #'backward-char))
    (traceforge-actions-bind "CheckinProject" nil)
    (traceforge-actions-unregister "Prev")
    (should (eq (key-binding (kbd "C-k")) #'ignore))
    (traceforge-actions-reset "CheckinProject")
    (should (eq (key-binding (kbd "C-k")) #'forward-char))
    (traceforge-actions-register "Editor" #'backward-char '(:context editor :keys ("C-k")))
    (should (equal (traceforge-actions-find "C-k") '("Editor" "CheckinProject")))))

(ert-deftest tf-actions-commit-plugin ()
  "外掛預設的跨情境連續鍵隨註冊和解除生效。"
  (tf-with-actions
    (tf-actions-register-commit)
    (traceforge-actions-register "Plugin" #'backward-char '(:context editor :keys ("C-k C-p")))
    (should-not (traceforge-actions-keys "CheckinProject"))
    (should (eq (key-binding (kbd "C-k C-p")) #'backward-char))
    (traceforge-actions-set-tool 'commit)
    (should (eq (key-binding (kbd "C-k")) #'ignore))
    (traceforge-actions-unregister "Plugin")
    (should (eq (key-binding (kbd "C-k")) #'forward-char))))

(ert-deftest tf-actions-commit-plugin-first ()
  "外掛先註冊時也只讓出有衝突的預設鍵。"
  (tf-with-actions
    (traceforge-actions-register "Plugin" #'backward-char '(:keys ("C-j C-p")))
    (traceforge-actions-register "CheckinProject" #'forward-char '(:keys ("C-j" "C-u")))
    (should (equal (traceforge-actions-keys "CheckinProject") '("C-u")))
    (should (eq (key-binding (kbd "C-j C-p")) #'backward-char))
    (traceforge-actions-set-tool 'commit)
    (should (eq (key-binding (kbd "C-j C-p")) #'backward-char))
    (traceforge-actions-unregister "Plugin")
    (should (equal (traceforge-actions-keys "CheckinProject") '("C-j" "C-u")))))

(ert-deftest tf-actions-commit-unregistered ()
  "未登記的動作不占用鍵位，明確覆寫與其衝突時拒絕登記。"
  (tf-with-actions
    (tf-actions-register-commit)
    (traceforge-actions-restore ["舊方案" [["舊方案" [] [["Plugin" "C-k C-p"]]]]])
    (should (eq (key-binding (kbd "C-k")) #'forward-char))
    (traceforge-actions-bind "CheckinProject" '("C-k" "C-l"))
    (should-error (traceforge-actions-register "Plugin" #'backward-char nil) :type 'user-error)
    (should (equal (traceforge-actions-keys "CheckinProject") '("C-k" "C-l")))
    (traceforge-actions-reset "CheckinProject")
    (traceforge-actions-register "Plugin" #'backward-char nil)
    (should (eq (key-binding (kbd "C-k C-p")) #'backward-char))
    (should-not (traceforge-actions-keys "CheckinProject"))))

(defconst tf-action-git "ActivateVersionControlToolWindow")

(ert-deftest tf-actions-git-restore ()
  "既有方案可用 Alt+9 或由它開始的連續鍵，Git 預設鍵只在沒有衝突時生效。"
  (dolist (key '("M-9" "M-9 C-h"))
    (tf-with-actions
      (traceforge-actions-register "Prev" #'backward-char nil)
      (traceforge-actions-register tf-action-git #'forward-char '(:keys ("M-9")))
      (let ((state (vector "舊方案" (vector (vector "舊方案" [] (vector (vector "Prev" key)))))))
        (traceforge-actions-restore state)
        (should (equal (traceforge-actions-snapshot) state))
        (should (eq (key-binding (kbd key)) #'backward-char))
        (should-not (traceforge-actions-keys tf-action-git))
        (should-error (traceforge-actions-bind tf-action-git '("M-9")) :type 'user-error)
        (traceforge-actions-bind "Prev" nil)
        (should (equal (traceforge-actions-name tf-action-git) "Git"))
        (should (eq (key-binding (kbd "M-9")) #'forward-char))
        (traceforge-actions-bind tf-action-git nil)
        (traceforge-actions-unregister "Prev")
        (should-not (traceforge-actions-keys tf-action-git))
        (traceforge-actions-reset tf-action-git)
        (should (equal (traceforge-actions-find "M-9") (list tf-action-git)))))))

(ert-deftest tf-actions-git-register ()
  "較早登記的編輯區前綴不受影響，兩個版本控制預設鍵互不干擾。"
  (tf-with-actions
    (tf-actions-register-commit)
    (traceforge-actions-register "Plugin" #'backward-char '(:context editor :keys ("M-9 C-p")))
    (traceforge-actions-register tf-action-git #'beginning-of-buffer '(:keys ("M-9")))
    (should-not (traceforge-actions-keys tf-action-git))
    (should (eq (key-binding (kbd "M-9 C-p")) #'backward-char))
    (should (equal (traceforge-actions-keys "CheckinProject") '("C-k")))
    (traceforge-actions-unregister "Plugin")
    (should (equal (traceforge-actions-keys tf-action-git) '("M-9")))
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind "CheckinProject" '("M-9"))
    (should-not (traceforge-actions-keys tf-action-git))
    (traceforge-actions-reset "CheckinProject")
    (should (equal (traceforge-actions-keys tf-action-git) '("M-9")))))

(ert-deftest tf-actions-log-details-name ()
  (tf-with-actions
    (traceforge-actions-register "Vcs.Log.ShowDetailsAction" #'forward-char nil)
    (should (equal (traceforge-actions-name "Vcs.Log.ShowDetailsAction") "Show Details"))
    (should-not (traceforge-actions-keys "Vcs.Log.ShowDetailsAction"))))

(ert-deftest tf-actions-history-name ()
  (tf-with-actions
    (traceforge-actions-register "Vcs.ShowTabbedFileHistory" #'forward-char nil)
    (should (equal (traceforge-actions-name "Vcs.ShowTabbedFileHistory") "Show History"))
    (should-not (traceforge-actions-keys "Vcs.ShowTabbedFileHistory"))))

(ert-deftest tf-actions-log-name ()
  (tf-with-actions
    (traceforge-actions-register "Vcs.Show.Log" #'forward-char nil)
    (should (equal (traceforge-actions-name "Vcs.Show.Log") "Show Git Log"))
    (should-not (traceforge-actions-keys "Vcs.Show.Log"))))

(defconst tf-action-branches "Git.Branches")

(ert-deftest tf-actions-git-branches-name ()
  (tf-with-actions
    (traceforge-actions-register tf-action-branches #'forward-char '(:keys ("C-~")))
    (should (equal (traceforge-actions-name tf-action-branches) "Branches…"))
    (should (equal (traceforge-actions-keys tf-action-branches) '("C-~")))
    (should (equal (traceforge-actions-find "C-~") (list tf-action-branches)))
    (should (eq (key-binding (kbd "C-~")) #'forward-char))))

(ert-deftest tf-actions-git-branches-label ()
  (should (equal (traceforge-actions-key-name "C-~") "Ctrl+Shift+`"))
  (should (equal (traceforge-actions-key-name "C-k C-~") "Ctrl+K, Ctrl+Shift+`")))

(ert-deftest tf-actions-git-branches-other ()
  (should (equal (mapcar #'traceforge-actions-key-name '("~" "M-~" "C-M-~" "C-`"))
                 '("~" "Alt+~" "Ctrl+Alt+~" "Ctrl+`"))))

(ert-deftest tf-actions-git-branches-override ()
  (dolist (key '("C-~" "C-~ C-d"))
    (tf-with-actions
      (traceforge-actions-register "Prev" #'backward-char nil)
      (traceforge-actions-register tf-action-branches #'forward-char '(:keys ("C-~")))
      (let ((state (vector "舊方案" (vector (vector "舊方案" (vector (vector "Prev" key)) [])))))
        (traceforge-actions-restore state)
        (should (equal state (traceforge-actions-snapshot))))
      (should (eq (key-binding (kbd key)) #'backward-char))
      (should-not (traceforge-actions-keys tf-action-branches))
      (traceforge-actions-bind tf-action-branches '("C-j"))
      (should-error (traceforge-actions-bind tf-action-branches '("C-~")) :type 'user-error)
      (should (eq (key-binding (kbd "C-j")) #'forward-char))
      (traceforge-actions-bind tf-action-branches nil)
      (traceforge-actions-bind "Prev" nil)
      (should-not (traceforge-actions-keys tf-action-branches))
      (traceforge-actions-reset tf-action-branches)
      (should (eq (key-binding (kbd "C-~")) #'forward-char))
      (traceforge-actions-reset "Prev")
      (should-not (traceforge-actions-keys tf-action-branches))
      (traceforge-actions-unregister "Prev")
      (should (equal (traceforge-actions-find "C-~") (list tf-action-branches))))))

(defconst tf-action-add "ChangesView.AddUnversioned")

(ert-deftest tf-actions-git-add-occupied ()
  (dolist (scope '(global commit))
    (tf-with-actions
      (traceforge-actions-set-tool 'commit)
      (traceforge-actions-register "Other" #'backward-char (list :context scope))
      (traceforge-actions-copy tf-action-copy)
      (traceforge-actions-bind "Other" '("C-M-a"))
      (traceforge-actions-register tf-action-add #'forward-char '(:context commit :keys ("C-M-a")))
      (should-not (traceforge-actions-keys tf-action-add))
      (should (eq (key-binding (kbd "C-M-a")) #'backward-char))
      (if (eq scope 'commit)
          (should-error (traceforge-actions-bind tf-action-add '("C-M-a")) :type 'user-error)
        (traceforge-actions-bind tf-action-add '("C-M-a"))
        (should (eq (key-binding (kbd "C-M-a")) #'forward-char))
        (traceforge-actions-set-tool nil)
        (should (eq (key-binding (kbd "C-M-a")) #'backward-char))
        (traceforge-actions-set-tool 'commit)
        (traceforge-actions-reset tf-action-add)
        (should (eq (key-binding (kbd "C-M-a")) #'backward-char)))
      (traceforge-actions-bind "Other" nil)
      (should (eq (key-binding (kbd "C-M-a")) #'forward-char))
      (traceforge-actions-bind tf-action-add nil)
      (should (eq (key-binding (kbd "C-M-a")) #'ignore))
      (traceforge-actions-reset tf-action-add)
      (should (equal (traceforge-actions-keys tf-action-add) '("C-M-a"))))))

(ert-deftest tf-actions-git-add-chord ()
  (dolist (scope '(global commit diff editor))
    (tf-with-actions
      (traceforge-actions-register tf-action-add #'forward-char '(:context commit :keys ("C-M-a")))
      (traceforge-actions-register "Other" #'backward-char (list :context scope :keys '("C-M-a C-h")))
      (should-not (traceforge-actions-keys tf-action-add))
      (should (equal (traceforge-actions-find "C-M-a C-h") '("Other")))
      (traceforge-actions-unregister "Other")
      (should (equal (traceforge-actions-keys tf-action-add) '("C-M-a"))))))

(ert-deftest tf-actions-git-add-focus ()
  (tf-with-actions
    (traceforge-actions-register tf-action-add #'forward-char '(:context commit :keys ("C-M-a")))
    (traceforge-actions-register "Editor" #'backward-char '(:context editor :keys ("C-M-a")))
    (traceforge-actions-register "Diff.ApplyRightSide" #'next-line '(:context diff :keys ("C-M-a")))
    (should (equal (traceforge-actions-name tf-action-add) "Add to VCS"))
    (should (equal (traceforge-actions-find "C-M-a") (list "Editor" tf-action-add "Diff.ApplyRightSide")))
    (should (eq (key-binding (kbd "C-M-a")) #'backward-char))
    (traceforge-actions-set-tool 'commit)
    (should (eq (key-binding (kbd "C-M-a")) #'forward-char))
    (traceforge-actions-set-tool 'diff)
    (should (eq (key-binding (kbd "C-M-a")) #'next-line))))

(defun tf-register-completion ()
  "建立 Windows 版預設補全動作。"
  (traceforge-actions-register tf-action-complete #'completion-at-point
                               (list :context 'editor :keys tf-action-standard)))

(defconst tf-action-shift "<traceforge-double-shift>" "連按 Shift 事件。")

(ert-deftest tf-actions-double-shift ()
  "手勢顯示為單一命令，方案改綁、衝突、解除和還原共用動作表。"
  (tf-with-actions
    (should (equal (traceforge-actions-key-name tf-action-shift) "Double Shift"))
    (traceforge-actions-register "All" #'forward-char (list :keys (list tf-action-shift)))
    (traceforge-actions-register "Other" #'backward-char nil)
    (traceforge-actions-copy tf-action-copy)
    (should-error (traceforge-actions-bind "Other" (list tf-action-shift)) :type 'user-error)
    (should (equal (traceforge-actions-find tf-action-shift) '("All")))
    (traceforge-actions-bind "All" nil)
    (should (eq (key-binding (kbd tf-action-shift)) #'ignore))
    (traceforge-actions-bind "Other" (list tf-action-shift))
    (should (eq (key-binding (kbd tf-action-shift)) #'backward-char))
    (traceforge-actions-reset "Other")
    (traceforge-actions-reset "All")
    (should (eq (key-binding (kbd tf-action-shift)) #'forward-char))))

(ert-deftest tf-actions-reject-mixed-shift ()
  "手勢不得加修飾鍵，也不能當連續鍵的任何一段。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-copy tf-action-copy)
    (dolist (key (list (concat "C-" tf-action-shift) (concat "M-S-" tf-action-shift)
                       (concat "C-k " tf-action-shift) (concat tf-action-shift " C-j")))
      (should-error (traceforge-actions-bind tf-action-complete (list key)) :type 'user-error)
      (should-error (traceforge-actions-find key) :type 'user-error)
      (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt)))))

(defconst tf-action-next "第二份方案" "以個人方案為基礎的複製品。")
(defconst tf-action-changed '("C-k") "個人補全按鍵。")

(defconst tf-action-close "M-<f4>" "Windows 關閉視窗鍵。")
(defconst tf-action-close-chord (concat tf-action-close " C-k") "以關窗鍵作為前綴的連續按鍵。")

(ert-deftest tf-actions-close-mode ()
  "模式停用時還原原有鍵位，暫停動作時仍可關窗，不把系統鍵列為動作。"
  (let* ((key (kbd tf-action-close)) (original (key-binding key))
         (global (lookup-key global-map key)))
    (tf-with-actions
      (dotimes (_ 2)
        (traceforge-actions-mode 1)
        (should (eq (key-binding key) #'traceforge-actions-close-window))
        (should-not (traceforge-actions-catalog))
        (should-not (traceforge-actions-find tf-action-close))
        (traceforge-actions-suspend t)
        (should (eq (key-binding key) #'traceforge-actions-close-window))
        (traceforge-actions-mode -1)
        (should (equal original (key-binding key)))
        (should (equal global (lookup-key global-map key)))))))

(ert-deftest tf-actions-close-profile ()
  "目前方案指定的完整鍵、前綴與明確移除的原始鍵優先。"
  (tf-with-actions
    (traceforge-actions-select tf-action-base)
    (traceforge-actions-register tf-action-complete #'forward-char (list :keys (list tf-action-close)))
    (traceforge-actions-copy tf-action-copy)
    (should (eq (key-binding (kbd tf-action-close)) #'forward-char))
    (traceforge-actions-bind tf-action-complete (list tf-action-close-chord))
    (should (keymapp (key-binding (kbd tf-action-close))))
    (should (eq (key-binding (kbd tf-action-close-chord)) #'forward-char))
    (traceforge-actions-bind tf-action-complete nil)
    (should (eq (key-binding (kbd tf-action-close)) #'ignore))
    (traceforge-actions-unregister tf-action-complete)
    (should (eq (key-binding (kbd tf-action-close)) #'traceforge-actions-close-window))))

(ert-deftest tf-actions-close-restricted ()
  "批次環境和小緩衝區都不發出系統關閉要求。"
  (let* ((mini (window-buffer (minibuffer-window))) (key (kbd tf-action-close))
         (old (with-current-buffer mini (key-binding key))) sent)
    (tf-with-actions
      (cl-letf (((symbol-function 'w32-send-sys-command) (lambda (&rest args) (push args sent))))
        (call-interactively (key-binding key))
        (with-current-buffer mini (should (equal old (key-binding key))))
        (should-not sent)))))

(ert-deftest tf-actions-catalog ()
  "動作查詢只提供註冊中的識別碼和情境，修改結果不影響動作。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register "SaveAll" #'save-buffer nil)
    (let ((items (traceforge-actions-catalog)))
      (should (= (length items) 2))
      (should (eq (cdr (assoc tf-action-complete items)) 'editor))
      (should (eq (cdr (assoc "SaveAll" items)) 'global))
      (aset (caar items) 0 ?x))
    (traceforge-actions-unregister "SaveAll")
    (should (equal (traceforge-actions-catalog) (list (cons tf-action-complete 'editor))))))

(ert-deftest tf-actions-dialog ()
  "對話框暫停鍵位不影響其他緩衝區，重啟全域模式仍保留暫停。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register "SaveAll" #'ignore '(:keys ("C-s")))
    (with-temp-buffer
      (text-mode)
      (traceforge-actions-suspend t)
      (traceforge-actions-mode -1)
      (traceforge-actions-mode 1)
      (should-not (eq (key-binding (kbd "C-s")) #'ignore))
      (should-not (eq (key-binding (kbd "M-,")) #'completion-at-point))
      (should-error (traceforge-actions-execute "SaveAll") :type 'user-error)
      (traceforge-actions-suspend nil)
      (should (eq (key-binding (kbd "C-s")) #'ignore))
      (traceforge-actions-suspend t))
    (should (eq (key-binding (kbd "M-,")) #'completion-at-point))))

(ert-deftest tf-actions-commit-label ()
  "切換變更清單的動作顯示為 Commit。"
  (should (equal (traceforge-actions-name "ActivateCommitToolWindow") "Commit")))

(ert-deftest tf-actions-completion-label ()
  "搜尋與設定在註冊前也能顯示基本補全名稱。"
  (should (equal (traceforge-actions-name tf-action-complete) "Basic")))

(ert-deftest tf-actions-rename ()
  "改名保留鍵位，空白或現有名稱不得取代原方案。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete tf-action-changed)
    (traceforge-actions-rename tf-action-next)
    (should-not (member tf-action-copy (traceforge-actions-profiles)))
    (dolist (name (list " " tf-action-idea tf-action-next))
      (should-error (traceforge-actions-rename name) :type 'user-error))
    (should (equal (traceforge-actions-current) tf-action-next))
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-changed))))

(ert-deftest tf-actions-revert ()
  "還原整份方案同時撤銷改鍵和解除綁定，保留原來的方案名稱。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register "SaveAll" #'save-buffer '(:keys ("C-s")))
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete tf-action-changed)
    (traceforge-actions-bind "SaveAll" nil)
    (traceforge-actions-revert)
    (should (equal (traceforge-actions-current) tf-action-copy))
    (should (eq (key-binding (kbd "C-s")) #'save-buffer))
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt))))

(ert-deftest tf-actions-delete ()
  "刪除目前的複製品只移除該方案，並切回 IDEA。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete tf-action-changed)
    (traceforge-actions-copy tf-action-next)
    (traceforge-actions-delete)
    (should (equal (traceforge-actions-current) tf-action-idea))
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt))
    (should-not (member tf-action-next (traceforge-actions-profiles)))
    (traceforge-actions-select tf-action-copy)
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-changed))))

(ert-deftest tf-actions-readonly ()
  "所有內建方案都不可被修改或刪除。"
  (tf-with-actions
    (dolist (name (list tf-action-base tf-action-idea tf-action-go))
      (traceforge-actions-select name)
      (should-error (traceforge-actions-rename tf-action-copy) :type 'user-error)
      (should-error (traceforge-actions-delete) :type 'user-error)
      (should-error (traceforge-actions-revert) :type 'user-error)
      (should (equal (traceforge-actions-current) name)))))

(ert-deftest tf-actions-snapshot ()
  "快照分開繼承值和個人設定，包含明確移除，且匯出與匯入不共享字串。"
  (tf-with-actions
    (let ((name "Copy"))
      (tf-register-completion)
      (traceforge-actions-select tf-action-base)
      (traceforge-actions-copy name)
      (traceforge-actions-bind tf-action-complete nil)
      (let ((state (traceforge-actions-snapshot)))
        (should (equal state (vector name (vector (vector name []
                                                           (vector (vector tf-action-complete)))))))
        (aset (aref state 0) 0 ?x)
        (should (equal (traceforge-actions-current) name))
        (aset state 0 (copy-sequence name))
        (traceforge-actions-select tf-action-go)
        (traceforge-actions-restore state)
        (aset (aref state 0) 0 ?y)
        (aset (aref (aref (aref (aref (aref state 1) 0) 2) 0) 0) 0 ?z)
        (should (equal (traceforge-actions-current) name))
        (should-not (traceforge-actions-keys tf-action-complete))
        (should (eq (key-binding (kbd "C-SPC")) #'ignore))))))

(ert-deftest tf-actions-roundtrip ()
  "複製品再複製後，能以快照還原生效值與各自的重設起點。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete tf-action-changed)
    (traceforge-actions-copy tf-action-next)
    (let ((state (traceforge-actions-snapshot)))
      (traceforge-actions-restore (vector tf-action-base []))
      (should-not (member tf-action-next (traceforge-actions-profiles)))
      (traceforge-actions-restore state)
      (should (equal (traceforge-actions-current) tf-action-next))
      (should (equal (traceforge-actions-keys tf-action-complete) tf-action-changed))
      (traceforge-actions-bind tf-action-complete nil)
      (traceforge-actions-reset tf-action-complete)
      (should (equal (traceforge-actions-keys tf-action-complete) tf-action-changed))
      (traceforge-actions-select tf-action-copy)
      (traceforge-actions-reset tf-action-complete)
      (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt)))))

(ert-deftest tf-actions-dormant ()
  "尚未註冊的動作在匯入後仍不可執行，註冊後使用匯入的兩組按鍵。"
  (tf-with-actions
    (traceforge-actions-restore ["自訂" [["自訂" [] [["Jump" "C-k C-j" "C-<mouse-1>"]]]]])
    (should-error (traceforge-actions-execute "Jump") :type 'user-error)
    (traceforge-actions-register "Jump" #'xref-find-definitions nil)
    (should (equal (traceforge-actions-find tf-action-mouse) '("Jump")))
    (should (eq (key-binding (kbd "C-k C-j")) #'xref-find-definitions))))

(ert-deftest tf-actions-reject-snapshot ()
  "不完整的資料、重複名稱、無效按鍵及非使用中方案衝突都不可污染原狀。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register "Other" #'undo '(:context editor :keys ("C-j")))
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete tf-action-changed)
    (let ((original (traceforge-actions-snapshot)))
      (dolist (bad (list nil [] ["A" []] ["A" [["A" []]]] ["A" [["A" [] []] ["A" [] []]]]
                         (vector tf-action-base (vector (vector tf-action-base [] [])))
                         ["A" [["A" [] [["X"] ["X" "C-j"]]]]]
                         ["A" [["A" [["X" "Bad-key"]] []]]]
                         ["A" [["A" [] [["X" "C-d" "C-d"]]]]]
                         ["A" [["A" [] [["X" 5]]]]] ["A" [["A" [] [[]]]]] ["A" [["A" nil []]]]
                         (vector tf-action-idea [["B" [] [["CodeCompletion" "C-j"]]]])))
        (should-error (traceforge-actions-restore bad) :type 'user-error)
        (should (equal (traceforge-actions-snapshot) original))
        (should (eq (key-binding (kbd "C-k")) #'completion-at-point))))))

(ert-deftest tf-actions-windows ()
  "切換方案要同時影響查詢和實際按鍵。"
  (tf-with-actions
    (tf-register-completion)
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt))
    (should (eq (key-binding (kbd "M-,")) #'completion-at-point))
    (should (eq (key-binding (kbd "C-SPC")) #'ignore))
    (traceforge-actions-select tf-action-base)
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-standard))
    (should (eq (key-binding (kbd "C-SPC")) #'completion-at-point))))

(ert-deftest tf-actions-product-differences ()
  "分開處理兩套同名方案、額外按鍵及明確移除。"
  (tf-with-actions
    (let ((chat "ActivateGitHubCopilotChatToolWindow")
          (sync "Synchronize") (bookmarks "ActivateBookmarksToolWindow"))
      (traceforge-actions-register chat #'ignore nil)
      (traceforge-actions-register sync #'ignore '(:keys ("C-M-y")))
      (traceforge-actions-register bookmarks #'beginning-of-buffer '(:keys ("M-2")))
      (traceforge-actions-select tf-action-base)
      (should (eq (key-binding (kbd "M-2")) #'beginning-of-buffer))
      (traceforge-actions-select tf-action-idea)
      (should (equal (traceforge-actions-keys chat) '("M-c")))
      (traceforge-actions-select tf-action-go)
      (should-not (traceforge-actions-keys chat))
      (should (equal (traceforge-actions-keys sync) '("C-M-y" "M-d")))
      (should-not (traceforge-actions-keys bookmarks))
      (should (eq (key-binding (kbd "M-2")) #'ignore)))))

(ert-deftest tf-actions-mouse-and-chord ()
  "滑鼠和連續鍵都能反查並指向同一命令。"
  (tf-with-actions
    (let* ((id "GotoDeclaration") (chord "C-k C-b")
           (down (kbd "C-<down-mouse-1>")) (original (key-binding down)))
      (traceforge-actions-register id #'xref-find-definitions
                                   (list :keys (list tf-action-mouse chord)))
      (dolist (key (list tf-action-mouse chord))
        (should (equal (traceforge-actions-find key) (list id)))
        (should (eq (key-binding (kbd key)) #'xref-find-definitions)))
      (should-not (eq (key-binding down) #'mouse-buffer-menu))
      (traceforge-actions-mode -1)
      (should (eq (key-binding down) original)))))

(ert-deftest tf-actions-edit-copy ()
  "複製後改綁與重設互不污染，移除後不回到原生命令。"
  (tf-with-actions
    (tf-register-completion)
    (should-error (traceforge-actions-bind tf-action-complete nil) :type 'user-error)
    (traceforge-actions-copy tf-action-copy)
    (should (member tf-action-copy (traceforge-actions-profiles)))
    (traceforge-actions-bind tf-action-complete '("C-j"))
    (should (eq (key-binding (kbd "C-j")) #'completion-at-point))
    (traceforge-actions-copy "第二份")
    (traceforge-actions-bind tf-action-complete nil)
    (should (eq (key-binding (kbd "C-j")) #'ignore))
    (traceforge-actions-reset tf-action-complete)
    (should (equal (traceforge-actions-keys tf-action-complete) '("C-j")))
    (traceforge-actions-select tf-action-copy)
    (traceforge-actions-reset tf-action-complete)
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt))))

(defconst tf-action-duplicate "EditorDuplicate")
(defconst tf-action-refresh "Refresh")
(defconst tf-action-diff "Diff.ShowDiff")
(defconst tf-action-rerun "Rerun")
(defconst tf-action-f5 "C-<f5>")

(defconst tf-action-diff-next "NextDiff")
(defconst tf-action-diff-name "Diff Viewer")

(ert-deftest tf-actions-diff-names ()
  "名稱採本機 IDE 的 ActionsBundle。"
  (dolist (pair '(("Diff.ShowDiff" . "Show Diff")
                  ("NextDiff" . "Next Difference")
                  ("PreviousDiff" . "Previous Difference")
                  ("Diff.NextChange" . "Compare Next File")
                  ("Diff.PrevChange" . "Compare Previous File")
                  ("Diff.FocusOppositePane" . "Select Opposite Diff Pane")))
    (should (equal (cdr pair) (traceforge-actions-name (car pair))))))

(ert-deftest tf-actions-diff-context ()
  "四種情境的優先順序、切換與反查。"
  (tf-with-actions
    (traceforge-actions-register "Everything" #'forward-char '(:keys ("<f7>")))
    (traceforge-actions-register "Edit" #'backward-char '(:context editor :keys ("<f7>")))
    (traceforge-actions-register "CommitOnly" #'next-line '(:context commit :keys ("<f7>")))
    (traceforge-actions-register tf-action-diff-next #'previous-line '(:context diff :keys ("<f7>")))
    (should (equal (traceforge-actions-find "<f7>") '("Edit" "CommitOnly" "NextDiff" "Everything")))
    (should (eq (key-binding [f7]) #'backward-char))
    (traceforge-actions-set-tool 'commit)
    (should (eq (key-binding [f7]) #'next-line))
    (special-mode)
    (should (eq (key-binding [f7]) #'forward-char))
    (traceforge-actions-set-tool 'diff)
    (should (eq (key-binding [f7]) #'previous-line))
    (should (equal tf-action-diff-name (alist-get 'diff (traceforge-actions-groups))))
    (should (traceforge-actions-available-p tf-action-diff-next))
    (should-not (traceforge-actions-available-p "Edit"))
    (should-not (traceforge-actions-available-p "CommitOnly"))
    (traceforge-actions-suspend 'keys)
    (should-not (traceforge-actions-available-p tf-action-diff-next))
    (should (traceforge-actions-available-p "Everything"))
    (traceforge-actions-suspend nil)
    (should (eq (key-binding [f7]) #'previous-line))
    (traceforge-actions-set-tool nil)
    (should (eq (key-binding [f7]) #'forward-char))))

(ert-deftest tf-actions-diff-edit ()
  (tf-with-actions
    (traceforge-actions-register tf-action-diff-next #'ignore '(:context diff :keys ("<f7>")))
    (traceforge-actions-set-tool 'diff)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-diff-next '("<f6>"))
    (should-error (traceforge-actions-register "Other" #'ignore '(:context diff :keys ("<f6>")))
                  :type 'user-error)
    (should (equal (traceforge-actions-find "<f6>") (list tf-action-diff-next)))
    (traceforge-actions-bind tf-action-diff-next nil)
    (should-not (traceforge-actions-find "<f6>"))
    (traceforge-actions-reset tf-action-diff-next)
    (should (equal (traceforge-actions-find "<f7>") (list tf-action-diff-next)))))

(defun tf-register-commit ()
  "讓工具窗、編輯區和全域共用完整鍵位。"
  (traceforge-actions-register tf-action-refresh #'forward-char '(:context commit :keys ("C-<f5>")))
  (traceforge-actions-register tf-action-rerun #'backward-char '(:keys ("C-<f5>")))
  (traceforge-actions-register tf-action-duplicate #'beginning-of-buffer '(:context editor :keys ("C-d")))
  (traceforge-actions-register tf-action-diff #'end-of-buffer '(:context commit :keys ("C-d"))))

(ert-deftest tf-actions-git-changes ()
  "變更清單只取得 Show Diff 及全域動作。"
  (tf-with-actions
    (tf-register-commit)
    (traceforge-actions-register "ChangesView.AddUnversioned" #'forward-word '(:context commit :keys ("C-M-a")))
    (traceforge-actions-register "Submit" #'backward-word '(:context commit :keys ("C-<return>")))
    (should-error (traceforge-actions-register "Other" #'ignore '(:context git-changes)) :type 'user-error)
    (should-not (assq 'git-changes (traceforge-actions-groups)))
    (insert "text")
    (goto-char (point-min))
    (traceforge-actions-set-tool 'git-changes)
    (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))
    (should (eq (key-binding (kbd tf-action-f5)) #'backward-char))
    (should (eq t (traceforge-actions-available-p tf-action-diff)))
    (traceforge-actions-execute tf-action-diff)
    (should (eobp))
    (dolist (id (list tf-action-refresh tf-action-duplicate "Submit" "ChangesView.AddUnversioned"))
      (should-not (traceforge-actions-available-p id))
      (should-error (traceforge-actions-execute id) :type 'user-error))
    (should-not (eq (key-binding (kbd "C-M-a")) #'forward-word))
    (should-not (eq (key-binding (kbd "C-<return>")) #'backward-word))
    (traceforge-actions-set-tool nil)
    (should (eq (key-binding (kbd "C-d")) #'beginning-of-buffer))
    (should-not (traceforge-actions-available-p tf-action-diff))))

(ert-deftest tf-actions-git-changes-keys ()
  (tf-with-actions
    (tf-register-commit)
    (traceforge-actions-set-tool 'git-changes)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-diff '("C-j"))
    (should (eq (key-binding (kbd "C-j")) #'end-of-buffer))
    (should (eq (key-binding (kbd "C-d")) #'ignore))
    (traceforge-actions-bind tf-action-diff nil)
    (should (eq (key-binding (kbd "C-d")) #'ignore))
    (should (traceforge-actions-available-p tf-action-diff))
    (traceforge-actions-reset tf-action-diff)
    (dolist (state '(keys t))
      (traceforge-actions-suspend state)
      (should-not (traceforge-actions-available-p tf-action-diff))
      (should-error (traceforge-actions-execute tf-action-diff) :type 'user-error)
      (should-not (eq (key-binding (kbd "C-d")) #'end-of-buffer)))
    (traceforge-actions-suspend nil)
    (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))
    (traceforge-actions-register "Global" #'forward-word '(:keys ("C-d")))
    (should (eq (key-binding (kbd "C-d")) #'forward-word))
    (should (traceforge-actions-available-p tf-action-diff))
    (traceforge-actions-set-tool 'commit)
    (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))
    (traceforge-actions-set-tool 'diff)
    (should-not (traceforge-actions-available-p tf-action-diff))
    (should (eq (key-binding (kbd "C-d")) #'forward-word))))

(ert-deftest tf-actions-commit-focus ()
  "同一按鍵依所在緩衝區執行。查詢與直接執行都遵守情境限制。"
  (tf-with-actions
    (tf-register-commit)
    (should (eq (key-binding (kbd tf-action-f5)) #'backward-char))
    (should (eq (key-binding (kbd "C-d")) #'beginning-of-buffer))
    (should-not (traceforge-actions-available-p tf-action-diff))
    (should-error (traceforge-actions-execute tf-action-refresh) :type 'user-error)
    (with-temp-buffer
      (special-mode)
      (should-not (traceforge-actions-available-p tf-action-refresh))
      (traceforge-actions-set-tool 'commit)
      (should (eq (key-binding (kbd tf-action-f5)) #'forward-char))
      (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))
      (should (traceforge-actions-available-p tf-action-diff))
      (should (traceforge-actions-available-p tf-action-rerun))
      (should-not (traceforge-actions-available-p tf-action-duplicate))
      (should-error (traceforge-actions-execute tf-action-duplicate) :type 'user-error)
      (let ((inhibit-read-only t)) (insert "ab"))
      (goto-char (point-min))
      (traceforge-actions-execute tf-action-refresh)
      (should (= (point) 2)))
    (should (eq (key-binding (kbd tf-action-f5)) #'backward-char))))

(ert-deftest tf-actions-commit-profile ()
  "反查、改鍵、解除及還原不改寫全域動作。"
  (tf-with-actions
    (tf-register-commit)
    (traceforge-actions-set-tool 'commit)
    (should (equal (traceforge-actions-find tf-action-f5) (list tf-action-refresh tf-action-rerun)))
    (should (equal (traceforge-actions-find "C-d") (list tf-action-duplicate tf-action-diff)))
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-refresh '("C-j"))
    (should (eq (key-binding (kbd "C-j")) #'forward-char))
    (should (eq (key-binding (kbd tf-action-f5)) #'backward-char))
    (traceforge-actions-bind tf-action-diff nil)
    (should (eq (key-binding (kbd "C-d")) #'ignore))
    (traceforge-actions-reset tf-action-refresh)
    (should (eq (key-binding (kbd tf-action-f5)) #'forward-char))
    (traceforge-actions-select tf-action-idea)
    (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))))

(ert-deftest tf-actions-commit-conflict ()
  "拒絕同情境的完整衝突和跨情境的前綴衝突。"
  (tf-with-actions
    (tf-register-commit)
    (traceforge-actions-copy tf-action-copy)
    (should-error (traceforge-actions-bind tf-action-refresh '("C-d")) :type 'user-error)
    (should-error (traceforge-actions-register "Other" #'ignore '(:context editor :keys ("C-<f5> x")))
                  :type 'user-error)
    (should (equal (traceforge-actions-keys tf-action-refresh) (list tf-action-f5)))
    (traceforge-actions-bind tf-action-refresh '("C-j"))
    (traceforge-actions-select tf-action-base)
    (should-error (traceforge-actions-register "Other" #'ignore '(:context commit :keys ("C-j")))
                  :type 'user-error)
    (should-not (assoc "Other" (traceforge-actions-catalog)))))

(ert-deftest tf-actions-commit-suspend ()
  "暫停與恢復保留標記，切換主模式則清除。"
  (tf-with-actions
    (tf-register-commit)
    (traceforge-actions-set-tool 'commit)
    (should-error (traceforge-actions-set-tool 'unknown) :type 'user-error)
    (should (traceforge-actions-available-p tf-action-refresh))
    (dolist (state '(t keys))
      (traceforge-actions-suspend state)
      (should-not (traceforge-actions-available-p tf-action-refresh))
      (should (eq (traceforge-actions-available-p tf-action-rerun) (eq state 'keys)))
      (should-not (eq (key-binding (kbd tf-action-f5)) #'forward-char))
      (traceforge-actions-suspend nil)
      (should (eq (key-binding (kbd tf-action-f5)) #'forward-char)))
    (traceforge-actions-mode -1)
    (traceforge-actions-mode 1)
    (should (eq (key-binding (kbd "C-d")) #'end-of-buffer))
    (traceforge-actions-set-tool nil)
    (should (eq (key-binding (kbd "C-d")) #'beginning-of-buffer))
    (traceforge-actions-set-tool 'commit)
    (special-mode)
    (should-not (traceforge-actions-available-p tf-action-refresh))))

(ert-deftest tf-actions-context ()
  "編輯區優先，移除其綁定後可回到全域。"
  (tf-with-actions
    (traceforge-actions-register "Global" #'beginning-of-buffer '(:keys ("M-,")))
    (tf-register-completion)
    (should (eq (key-binding (kbd "M-,")) #'completion-at-point))
    (should (equal (traceforge-actions-find "M-,") (list tf-action-complete "Global")))
    (special-mode)
    (should (eq (key-binding (kbd "M-,")) #'beginning-of-buffer))
    (should-error (traceforge-actions-execute tf-action-complete) :type 'user-error)
    (text-mode)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete nil)
    (should (eq (key-binding (kbd "M-,")) #'beginning-of-buffer))))

(ert-deftest tf-actions-extensions ()
  "外掛停用後釋放按鍵，再次註冊仍沿用個人設定。"
  (tf-with-actions
    (let ((native (key-binding (kbd "C-j"))))
      (tf-register-completion)
      (traceforge-actions-copy tf-action-copy)
      (traceforge-actions-bind tf-action-complete '("C-j"))
      (traceforge-actions-unregister tf-action-complete)
      (should (equal (key-binding (kbd "C-j")) native))
      (should-error (traceforge-actions-execute tf-action-complete) :type 'user-error)
      (tf-register-completion)
      (should (equal (traceforge-actions-keys tf-action-complete) '("C-j"))))))

(ert-deftest tf-actions-atomic-conflict ()
  "拒絕同情境重複鍵或有歧義的前綴，舊方案仍可用。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register "First" #'undo '(:keys ("C-k C-u")))
    (traceforge-actions-copy tf-action-copy)
    (dolist (bad '(("C-k") ("C-k C-u C-s")))
      (should-error (traceforge-actions-bind tf-action-complete bad) :type 'user-error))
    (should-error (traceforge-actions-register "Other" #'ignore '(:context editor :keys ("M-,")))
                  :type 'user-error)
    (should-not (traceforge-actions-find "C-k"))
    (should (eq (key-binding (kbd "C-k C-u")) #'undo))
    (should (equal (traceforge-actions-keys tf-action-complete) tf-action-alt))))

(ert-deftest tf-actions-hidden-conflict ()
  "註冊時也檢查非使用中的內建方案。"
  (tf-with-actions
    (tf-register-completion)
    (let ((failure (should-error
                    (traceforge-actions-register "Other" #'undo '(:context editor :keys ("C-SPC")))
                    :type 'user-error)))
      (dolist (name (list tf-action-base tf-action-complete "Other"))
        (should (string-search name (error-message-string failure)))))
    (traceforge-actions-select tf-action-base)
    (should (equal (traceforge-actions-find "C-SPC") (list tf-action-complete)))))

(ert-deftest tf-actions-restore-conflict ()
  "外掛重啟須檢查已保存但未使用的個人方案。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-copy tf-action-copy)
    (traceforge-actions-bind tf-action-complete '("C-j"))
    (traceforge-actions-unregister tf-action-complete)
    (traceforge-actions-select tf-action-idea)
    (traceforge-actions-register "Other" #'undo '(:context editor :keys ("C-j")))
    (should-error (tf-register-completion) :type 'user-error)
    (should-error (traceforge-actions-keys tf-action-complete) :type 'user-error)
    (traceforge-actions-select tf-action-copy)
    (should (eq (key-binding (kbd "C-j")) #'undo))))

(ert-deftest tf-actions-minibuffer ()
  "全域和編輯區的鍵位均不可干擾小緩衝區。"
  (let ((mini (window-buffer (minibuffer-window)))
        (keys (mapcar #'kbd '("C-j" "C-i" "<tab>"))))
    (with-current-buffer mini
      (should (minibufferp))
      (let ((original (mapcar #'key-binding keys)))
        (tf-with-actions
          (traceforge-actions-register "Global" #'undo '(:keys ("C-j")))
          (traceforge-actions-register "Editor" #'undo '(:context editor :keys ("C-i")))
          (with-current-buffer mini
            (should (equal original (mapcar #'key-binding keys)))))))))

(ert-deftest tf-actions-validate ()
  "錯誤資料不可註冊或覆蓋現有方案。"
  (tf-with-actions
    (tf-register-completion)
    (dolist (args '((" " ignore nil) ("Bad" car nil) ("Bad" ignore (:context missing))
                    ("Bad" ignore (:keys ("not-a-key"))) ("Bad" ignore (:keys ("C-[")))
                    ("Bad" ignore (:keys ("C-s" "C-s")))))
      (should-error (apply #'traceforge-actions-register args) :type 'user-error))
    (should-error (tf-register-completion) :type 'user-error)
    (should-error (traceforge-actions-copy " ") :type 'user-error)
    (should-error (traceforge-actions-copy tf-action-base) :type 'user-error)
    (should-error (traceforge-actions-select "未註冊") :type 'user-error)
    (should-error (traceforge-actions-keys "未註冊") :type 'user-error)))

(ert-deftest tf-actions-physical-keys ()
  "控制字元綁定保留實體 Tab 和 Enter 的原功能。"
  (tf-with-actions
    (traceforge-actions-register "Implement" #'ignore '(:context editor :keys ("C-i" "C-m")))
    (should (eq (key-binding (kbd "C-i")) #'ignore))
    (should (eq (key-binding (kbd "C-m")) #'ignore))
    (dolist (key '("<tab>" "<return>"))
      (should (commandp (key-binding (kbd key))))
      (should-not (eq (key-binding (kbd key)) #'ignore)))))

(ert-deftest tf-actions-physical-command ()
  "實體 Tab 應交回 Python 原命令，實體 Enter 應取代選取。"
  (tf-with-actions
    (save-window-excursion
      (switch-to-buffer (current-buffer))
      (traceforge-actions-register "Control" #'ignore '(:context editor :keys ("C-m" "C-i")))
      (let ((transient-mark-mode t)
            (was-enabled delete-selection-mode))
        (unwind-protect
            (progn
              (delete-selection-mode 1)
              (insert "abc")
              (goto-char 1)
              (push-mark 3 t t)
              (execute-kbd-macro [return])
              (should (equal (buffer-string) "\nc"))
              (should (eq last-command #'newline))
              (erase-buffer)
              (python-mode)
              (insert "if True:\n    if True:\n        x = 1\n")
              (execute-kbd-macro [tab])
              (should (eq last-command #'indent-for-tab-command))
              (should (= (current-column) 8))
              ;; 連續按鍵須在同一巨集，分次執行會清除 last-command。
              (execute-kbd-macro [tab tab])
              (should (eq last-command #'indent-for-tab-command))
              (should (= (current-column) 4))
              (use-local-map (make-sparse-keymap))
              (local-set-key [tab] #'forward-char)
              (local-set-key [return] #'backward-char)
              (should (eq (key-binding [tab]) #'forward-char))
              (should (eq (key-binding [return]) #'backward-char))
              (should (eq (key-binding (kbd "C-m")) #'ignore)))
          (delete-selection-mode (if was-enabled 1 -1)))))))

(defconst tf-action-check "CheckAvailability" "只用來檢驗動作情境的識別碼。")

(ert-deftest tf-actions-available-file ()
  "檔案中的編輯動作回傳 t，不得回傳檔名或真的執行。"
  (tf-with-actions
    (let ((calls 0))
      (setq buffer-file-name (expand-file-name "sample.txt" temporary-file-directory))
      (traceforge-actions-suspend nil)
      (traceforge-actions-register tf-action-check (lambda () (interactive) (cl-incf calls))
                                   '(:context editor))
      (should (eq t (traceforge-actions-available-p tf-action-check)))
      (should (zerop calls))
      (traceforge-actions-execute tf-action-check)
      (should (= 1 calls)))))

(ert-deftest tf-actions-available-tool ()
  "工具視窗只允許全域動作。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register tf-action-check #'ignore nil)
    (special-mode)
    (should (eq t (traceforge-actions-available-p tf-action-check)))
    (should-not (traceforge-actions-available-p tf-action-complete))
    (should-error (traceforge-actions-execute tf-action-complete) :type 'user-error)))

(ert-deftest tf-actions-available-paused ()
  "暫停時兩種動作均不可用，恢復後依原情境判斷。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register tf-action-check #'ignore nil)
    (traceforge-actions-suspend t)
    (should-not (traceforge-actions-available-p tf-action-check))
    (should-not (traceforge-actions-available-p tf-action-complete))
    (traceforge-actions-suspend nil)
    (should (eq t (traceforge-actions-available-p tf-action-complete)))))

(ert-deftest tf-actions-keys-state ()
  "讓出鍵位時，只有全域動作可按識別碼查詢與執行。"
  (tf-with-actions
    (let ((calls 0))
      (traceforge-actions-select tf-action-base)
      (use-local-map (make-sparse-keymap))
      (local-set-key (kbd "C-d") #'forward-char)
      (local-set-key (kbd "C-SPC") #'backward-char)
      (tf-register-completion)
      (traceforge-actions-register tf-action-check (lambda () (interactive) (cl-incf calls)) '(:keys ("C-d")))
      (dolist (state '(keys t keys nil t nil keys))
        (traceforge-actions-suspend state)
        (should (eq (traceforge-actions-available-p tf-action-check) (not (eq state t))))
        (should (eq (traceforge-actions-available-p tf-action-complete) (null state)))
        (should (eq (key-binding (kbd "C-SPC")) (if state #'backward-char #'completion-at-point)))
        (if state
            (should (eq (key-binding (kbd "C-d")) #'forward-char))
          (should-not (eq (key-binding (kbd "C-d")) #'forward-char))))
      (should (zerop calls))
      (traceforge-actions-execute tf-action-check)
      (should (= 1 calls))
      (should-error (traceforge-actions-execute tf-action-complete) :type 'user-error))))

(ert-deftest tf-actions-keys-invalid ()
  "拒絕無效值且保留目前狀態。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register tf-action-check #'ignore '(:keys ("C-d")))
    (traceforge-actions-suspend 'keys)
    (dolist (bad '(1 "keys" editor (keys)))
      (should-error (traceforge-actions-suspend bad) :type 'user-error)
      (should (traceforge-actions-available-p tf-action-check))
      (should-not (traceforge-actions-available-p tf-action-complete))
      (should-not (eq (key-binding (kbd "C-d")) #'ignore)))))

(ert-deftest tf-actions-keys-restart ()
  "重新啟用快捷鍵模式仍讓出此緩衝區的鍵位，其他緩衝區不受影響。"
  (tf-with-actions
    (let ((source (current-buffer)))
      (traceforge-actions-register tf-action-check #'ignore '(:keys ("C-d")))
      (traceforge-actions-suspend 'keys)
      (with-temp-buffer
        (traceforge-actions-mode -1)
        (traceforge-actions-mode 1)
        (should (eq (key-binding (kbd "C-d")) #'ignore)))
      (should (eq source (current-buffer)))
      (should-not (eq (key-binding (kbd "C-d")) #'ignore))
      (should (traceforge-actions-available-p tf-action-check)))))

(ert-deftest tf-actions-keys-close ()
  "讓出一般動作鍵不影響 Windows 關窗鍵。"
  (tf-with-actions
    (special-mode)
    (traceforge-actions-suspend 'keys)
    (should (eq (key-binding (kbd "M-<f4>")) #'traceforge-actions-close-window))))

(ert-deftest tf-actions-keys-mini ()
  "小緩衝區即使讓出鍵位也不能用識別碼執行動作。"
  (tf-with-actions
    (traceforge-actions-register tf-action-check #'ignore nil)
    (with-current-buffer (window-buffer (minibuffer-window))
      (unwind-protect
          (progn
            (traceforge-actions-suspend 'keys)
            (should-not (traceforge-actions-available-p tf-action-check))
            (should-error (traceforge-actions-execute tf-action-check) :type 'user-error))
        (traceforge-actions-suspend nil)))))

(ert-deftest tf-actions-available-mini ()
  "小緩衝區不開放編輯及全域動作。"
  (tf-with-actions
    (tf-register-completion)
    (traceforge-actions-register tf-action-check #'ignore nil)
    (with-current-buffer (window-buffer (minibuffer-window))
      (should (minibufferp))
      (should-not (traceforge-actions-available-p tf-action-check))
      (should-not (traceforge-actions-available-p tf-action-complete)))))

(ert-deftest tf-actions-available-unknown ()
  "未註冊及已移除的動作與直接執行時產生相同錯誤。"
  (tf-with-actions
    (dotimes (_ 2)
      (should (equal (should-error (traceforge-actions-available-p tf-action-check) :type 'user-error)
                     (should-error (traceforge-actions-execute tf-action-check) :type 'user-error)))
      (traceforge-actions-register tf-action-check #'ignore nil)
      (traceforge-actions-unregister tf-action-check))))

(ert-deftest tf-actions-label-class ()
  "類別導覽名稱與預設鍵使用 IDEA 的表示方式。"
  (should (equal (traceforge-actions-name "GotoClass") "Go to Class…"))
  (should (equal (traceforge-actions-key-name "C-n") "Ctrl+N")))

(ert-deftest tf-actions-label-symbol ()
  "符號導覽名稱與預設鍵使用 IDEA 的表示方式。"
  (should (equal (traceforge-actions-name "GotoSymbol") "Go to Symbol…"))
  (should (equal (traceforge-actions-key-name "C-M-S-n") "Ctrl+Alt+Shift+N")))

(ert-deftest tf-actions-label-navigation ()
  "動作搜尋沿用 GoLand 的完整宣告名稱。"
  (should (equal (traceforge-actions-name "GotoDeclaration") "Go to Declaration or Usages"))
  (dolist (id '("Back" "Forward"))
    (should (equal (traceforge-actions-name id) id))))

(ert-deftest tf-actions-edit-source ()
  "來源函式隨緩衝區切換，未提供時為 nil。"
  (should (equal "Jump to Source" (traceforge-actions-name "EditSource")))
  (with-temp-buffer
    (should-not traceforge-actions-edit-source-function)
    (setq traceforge-actions-edit-source-function #'ignore)
    (with-temp-buffer (should-not traceforge-actions-edit-source-function))
    (should (eq traceforge-actions-edit-source-function #'ignore))))

(ert-deftest tf-actions-label-find-in-path ()
  "跨檔尋找動作沿用 Windows 版名稱和快捷鍵標籤。"
  (should (equal (traceforge-actions-name "FindInPath") "Find in Files…"))
  (should (equal (traceforge-actions-key-name "C-S-f") "Ctrl+Shift+F")))

(ert-deftest tf-actions-label-replace-in-path ()
  "跨檔取代動作沿用 Windows 版名稱和快捷鍵標籤。"
  (should (equal (traceforge-actions-name "ReplaceInPath") "Replace in Files…"))
  (should (equal (traceforge-actions-key-name "C-S-r") "Ctrl+Shift+R")))

(ert-deftest tf-actions-label-problems ()
  "Problems 沿用 Windows 版名稱與快捷鍵標籤。"
  (should (equal (traceforge-actions-name "ActivateProblemsViewToolWindow") "Problems"))
  (should (equal (traceforge-actions-key-name "M-6") "Alt+6")))

(ert-deftest tf-actions-label-find-tool ()
  "搜尋結果工具視窗的名稱不含省略號。"
  (should (equal (traceforge-actions-name "ActivateFindToolWindow") "Find"))
  (should (equal (traceforge-actions-key-name "M-3") "Alt+3")))

(ert-deftest tf-actions-label-previous-occurrence ()
  "工具窗上一筆顯示名稱及方向鍵標籤沿用 Windows 版 IDEA。"
  (should (equal (traceforge-actions-key-name "C-M-<up>") "Ctrl+Alt+Up"))
  (should (equal (traceforge-actions-name "PreviousOccurence") "Previous Occurrence")))

(ert-deftest tf-actions-label-next-occurrence ()
  "工具窗下一筆顯示名稱及方向鍵標籤沿用 Windows 版 IDEA。"
  (should (equal (traceforge-actions-key-name "C-M-<down>") "Ctrl+Alt+Down"))
  (should (equal (traceforge-actions-name "NextOccurence") "Next Occurrence")))

(ert-deftest tf-actions-trust-label ()
  "專案信任動作採用 Windows 版 IDEA 的名稱。"
  (should (equal (traceforge-actions-name "ShowTrustProjectDialog") "Trust Project…")))

(ert-deftest tf-actions-run-labels ()
  "區分執行目前檔案與開啟工具窗，保留既有動作名稱。"
  (dolist (pair '(("RunClass" . "Run Current File") ("ActivateRunToolWindow" . "Run Tool Window")
                  ("Run" . "Run") ("Rerun" . "Rerun") ("RerunTests" . "Rerun Tests") ("Stop" . "Stop")))
    (should (equal (traceforge-actions-name (car pair)) (cdr pair)))))

(ert-deftest tf-actions-label-names ()
  "搜尋與檔內尋找採本機 IDEA 動作資源的顯示名稱。"
  (dolist (pair '(("SearchEverywhere" . "Search Everywhere") ("GotoFile" . "Go to File…")
                  ("GotoAction" . "Find Action…") ("RecentFiles" . "Recent Files")
                  ("Find" . "Find…") ("Replace" . "Replace…")
                  ("FindNext" . "Find Next / Move to Next Occurrence")
                  ("FindPrevious" . "Find Previous / Move to Previous Occurrence")
                  ("FindWordAtCaret" . "Next Occurrence of the Word at Caret")
                  ("ToggleFindInSelection" . "Search in Selection Only")))
    (should (equal (traceforge-actions-name (car pair)) (cdr pair)))))

(ert-deftest tf-actions-label-isolated ()
  "顯示字串與原表和未登記的輸入各自獨立。"
  (let ((id "EditorDuplicate") (custom "Example.Plugin"))
    (aset (traceforge-actions-name id) 0 ?x)
    (aset (traceforge-actions-name custom) 0 ?x)
    (should (equal (traceforge-actions-name id) "Duplicate Line or Selection"))
    (should (equal (traceforge-actions-name custom) "Example.Plugin"))))

(ert-deftest tf-actions-find-usages ()
  "完整用法查詢的顯示名稱與預設鍵。"
  (should (equal "Find Usages" (traceforge-actions-name "FindUsages")))
  (should (equal "Alt+F7" (traceforge-actions-key-name "M-<f7>"))))

(ert-deftest tf-actions-maven-labels ()
  "無提供者時顯示通用同步名稱，保留 Maven 專用名稱與 Windows 快捷鍵。"
  (should (equal (traceforge-actions-key-name "C-S-o") "Ctrl+Shift+O"))
  (dolist (pair '(("ExternalSystem.ProjectRefreshAction" . "Sync Changes")
                  ("Maven.SyncIncrementally" . "Sync All Maven Projects")
                  ("Maven.Reimport" . "Reload All Maven Projects")))
    (should (equal (traceforge-actions-name (car pair)) (cdr pair)))))

(defconst tf-action-sync "ExternalSystem.ProjectRefreshAction" "建置系統共用的同步動作。")

(ert-deftest tf-actions-sync-maven ()
  "已知是 Maven 時採用 Maven 的同步名稱。"
  (let ((traceforge-actions-build-system-function (lambda () 'maven)))
    (should (equal "Sync Maven Changes" (traceforge-actions-name tf-action-sync)))))

(ert-deftest tf-actions-sync-gradle ()
  "已知是 Gradle 時採用 Gradle 的同步名稱。"
  (let ((traceforge-actions-build-system-function (lambda () 'gradle)))
    (should (equal "Sync Gradle Changes" (traceforge-actions-name tf-action-sync)))))

(ert-deftest tf-actions-sync-nil ()
  "已設定提供者但尚無工作區選項時，沿用共用名稱。"
  (let ((traceforge-actions-build-system-function #'ignore))
    (should (equal "Sync Changes" (traceforge-actions-name tf-action-sync)))))

(ert-deftest tf-actions-sync-other ()
  "不猜測未知建置系統的名稱。"
  (let ((traceforge-actions-build-system-function (lambda () 'other)))
    (should (equal "Sync Changes" (traceforge-actions-name tf-action-sync)))))

(ert-deftest tf-actions-sync-query ()
  "只在查詢共用動作名稱時讀取一次目前類型。"
  (let* ((systems '(maven gradle))
         (traceforge-actions-build-system-function (lambda () (pop systems))))
    (should (equal "Reload All Maven Projects" (traceforge-actions-name "Maven.Reimport")))
    (should (equal "Sync All Maven Projects" (traceforge-actions-name "Maven.SyncIncrementally")))
    (should (equal "Basic" (traceforge-actions-name tf-action-complete)))
    (should (equal systems '(maven gradle)))
    (should (equal "Sync Maven Changes" (traceforge-actions-name tf-action-sync)))
    (should (equal systems '(gradle)))
    (should (equal "Sync Gradle Changes" (traceforge-actions-name tf-action-sync)))
    (should-not systems)))

(ert-deftest tf-actions-sync-copy ()
  "改動顯示文字不影響下一次查詢。"
  (let ((traceforge-actions-build-system-function (lambda () 'gradle)))
    (aset (traceforge-actions-name tf-action-sync) 0 ?x)
    (should (equal "Sync Gradle Changes" (traceforge-actions-name tf-action-sync)))))

(ert-deftest tf-actions-sync-rebind ()
  "從 Maven 切換至 Gradle 時，改鍵與動作識別碼維持不變。"
  (tf-with-actions
    (let ((traceforge-actions-build-system-function (lambda () 'maven)))
      (traceforge-actions-register tf-action-sync #'ignore '(:keys ("C-S-o")))
      (traceforge-actions-copy tf-action-copy)
      (traceforge-actions-bind tf-action-sync '("C-S-r"))
      (should (equal "Sync Maven Changes" (traceforge-actions-name tf-action-sync)))
      (setq traceforge-actions-build-system-function (lambda () 'gradle))
      (should (equal "Sync Gradle Changes" (traceforge-actions-name tf-action-sync)))
      (should (equal (traceforge-actions-find "C-S-r") (list tf-action-sync)))
      (should-not (traceforge-actions-find "C-S-o"))
      (traceforge-actions-reset tf-action-sync)
      (should (equal (traceforge-actions-keys tf-action-sync) '("C-S-o"))))))

(ert-deftest tf-actions-info-labels ()
  "顯示快速文件和參數提示的選單名稱及 Windows 快捷鍵。"
  (should (equal (traceforge-actions-name "QuickJavaDoc") "Quick Documentation"))
  (should (equal (traceforge-actions-name "ParameterInfo") "Parameter Info"))
  (should (equal (mapcar #'traceforge-actions-key-name '("C-q" "M-<mouse-2>" "C-p"))
                 '("Ctrl+Q" "Alt+Middle-Click" "Ctrl+P"))))

(ert-deftest tf-actions-error-labels ()
  "在動作搜尋和鍵位設定顯示錯誤導覽的名稱與 Windows 鍵位。"
  (dolist (row '(("GotoNextError" "Next Highlighted Error" "<f2>" "F2")
                 ("GotoPreviousError" "Previous Highlighted Error" "S-<f2>" "Shift+F2")
                 ("ShowErrorDescription" "Error Description" "C-<f1>" "Ctrl+F1")))
    (should (equal (traceforge-actions-name (car row)) (nth 1 row)))
    (should (equal (traceforge-actions-key-name (nth 2 row)) (nth 3 row)))))

(ert-deftest tf-actions-rename-name ()
  "符號改名使用選單名稱和 Windows 鍵位。"
  (should (equal (traceforge-actions-name "RenameElement") "Rename…"))
  (should (equal (traceforge-actions-key-name "S-<f6>") "Shift+F6")))

(ert-deftest tf-actions-quick-fix-name ()
  "快速修正使用本機 IDE 的動作名稱和 Windows 鍵位。"
  (should (equal (traceforge-actions-name "ShowIntentionActions") "Show Context Actions"))
  (should (equal (traceforge-actions-key-name "M-<return>") "Alt+Enter")))

(ert-deftest tf-actions-reformat-name ()
  "格式化使用選單名稱和 Windows 鍵位，不影響未知的動作識別碼。"
  (should (equal (traceforge-actions-name "ReformatCode") "Reformat Code"))
  (should (equal (traceforge-actions-key-name "C-M-l") "Ctrl+Alt+L"))
  (should (equal (traceforge-actions-name "ReformatCode.Unknown") "ReformatCode.Unknown")))

(ert-deftest tf-actions-imports-name ()
  "整理匯入使用選單名稱和 Windows 鍵位，不影響未知的動作識別碼。"
  (should (equal (traceforge-actions-name "OptimizeImports") "Optimize Imports"))
  (should (equal (traceforge-actions-key-name "C-M-o") "Ctrl+Alt+O"))
  (should (equal (traceforge-actions-name "OptimizeImports.Unknown") "OptimizeImports.Unknown")))

(ert-deftest tf-actions-code-names ()
  "用法、實作和型別宣告的完整名稱與鍵位標籤。"
  (dolist (entry '(("ShowUsages" "Show Usages" "C-M-<f7>" "Ctrl+Alt+F7")
                   ("GotoImplementation" "Go to Implementation(s)" "C-M-b" "Ctrl+Alt+B")
                   ("GotoTypeDeclaration" "Go to Type Declaration" "C-S-b" "Ctrl+Shift+B")))
    (should (equal (traceforge-actions-name (car entry)) (nth 1 entry)))
    (should (equal (traceforge-actions-key-name (nth 2 entry)) (nth 3 entry)))))

(ert-deftest tf-actions-label-invalid-id ()
  "空白與非字串不是動作識別碼。"
  (dolist (id '(nil 9 "" " \t"))
    (should-error (traceforge-actions-name id) :type 'user-error)))

(ert-deftest tf-actions-label-modifiers ()
  "保留修飾鍵、兩段按鍵及滑鼠組合。"
  (should (equal (traceforge-actions-key-name "C-d") "Ctrl+D"))
  (should (equal (traceforge-actions-key-name "C-M-S-j") "Ctrl+Alt+Shift+J"))
  (should (equal (traceforge-actions-key-name "C-k C-j") "Ctrl+K, Ctrl+J"))
  (should (equal (traceforge-actions-key-name tf-action-mouse) "Ctrl+Click")))

(ert-deftest tf-actions-label-shift ()
  "英文大寫依實際事件補上 Shift 一次。Ctrl+A 兩種寫法為相同事件。"
  (dolist (pair '(("M-a" . "Alt+A") ("M-A" . "Alt+Shift+A") ("M-S-A" . "Alt+Shift+A")
                  ("C-A" . "Ctrl+A") ("C-S-a" . "Ctrl+Shift+A") ("Q" . "Shift+Q")))
    (should (equal (traceforge-actions-key-name (car pair)) (cdr pair)))))

(ert-deftest tf-actions-label-symbols ()
  "保留單一標點，不猜測實體按鍵位置。"
  (should (equal (traceforge-actions-key-name "M-<") "Alt+<"))
  (should (equal (traceforge-actions-key-name "C->") "Ctrl+>"))
  (should (equal (traceforge-actions-key-name "C--") "Ctrl+-")))

(ert-deftest tf-actions-label-special ()
  "常用鍵使用 Windows IDEA 標籤，顯示不受實體鍵保留限制。"
  (dolist (pair '(("C-<kp-divide>" . "Ctrl+NumPad /") ("<insert>" . "Insert")
                  ("<f3>" . "F3") ("SPC" . "Space")
                  ("<mouse-1>" . "Click") ("<mouse-2>" . "Middle-Click")
                  ("<mouse-3>" . "Right Click") ("<mouse-4>" . "Button 4 Click")
                  ("<mouse-5>" . "Button 5 Click")
                  ("<delete>" . "Delete") ("<backspace>" . "Backspace")
                  ("<escape>" . "Escape") ("S-<return>" . "Shift+Enter")
                  ("<left>" . "Left") ("<right>" . "Right")
                  ("<up>" . "Up") ("<down>" . "Down")))
    (should (equal (traceforge-actions-key-name (car pair)) (cdr pair)))))

(ert-deftest tf-actions-label-invalid-key ()
  "不顯示無效的按鍵語法。"
  (dolist (key '(nil 9 "" " " "C-S-M-j"))
    (should-error (traceforge-actions-key-name key) :type 'user-error)))

(defvar traceforge-actions-keymap-hook)

(ert-deftest tf-actions-keymap-hook ()
  "成功後才通知，個別監聽出錯或中斷不影響後續監聽。"
  (tf-with-actions
    (tf-register-completion)
    (let* (seen
           (traceforge-actions-keymap-hook
            (list (lambda () (error "測試失敗"))
                  (lambda () (signal 'quit nil))
                  (lambda () (push (traceforge-actions-keys tf-action-complete) seen)))))
      (traceforge-actions-select tf-action-base)
      (traceforge-actions-copy tf-action-copy)
      (traceforge-actions-bind tf-action-complete '("C-j"))
      (should-error (traceforge-actions-bind tf-action-complete '("C-j" "C-j")))
      (should-error (traceforge-actions-select "不存在"))
      (should (equal seen (list '("C-j") tf-action-standard))))))

(ert-deftest tf-actions-toggle ()
  "重複啟停可還原原生快捷鍵，按名稱執行會呼叫命令。"
  (tf-with-actions
    (let ((native (key-binding (kbd "C-d"))))
      (traceforge-actions-register "Mark" #'mark-whole-buffer '(:keys ("C-d")))
      (traceforge-actions-mode 1)
      (insert "文字")
      (traceforge-actions-execute "Mark")
      (should (equal (buffer-substring (region-beginning) (region-end)) "文字"))
      (traceforge-actions-mode -1)
      (traceforge-actions-mode -1)
      (should (equal native (key-binding (kbd "C-d")))))))
