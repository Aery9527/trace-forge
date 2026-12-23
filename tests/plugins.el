;;; code-mereology-leaf: lisp/sd-leaf-plugins.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-plugins)

(defconst tf-plugin-name "demo" "一般套件的名稱。")
(defconst tf-plugin-ok "(traceforge-plugins-register '(:actions ((\"Demo.Run\" ignore (:keys (\"C-k C-d\"))))
 :menu ((\"Run Demo\" \"Demo.Run\")) :tools ((\"Demo\" right \"Demo.Run\"))
 :fields ((\"title\" string \"Hello\") (\"show\" boolean t) (\"color\" choice \"red\" \"red\" \"blue\"))))"
  "包含四種登記項目的套件。")
(defconst tf-plugin-run "Demo.Run" "範例動作。")
(defvar tf-plugin-count 0 "套件執行次數。")

(defmacro tf-with-plugins (&rest body)
  "在專用目錄以全新登記狀態執行 BODY。"
  (declare (indent 0))
  `(let ((user-emacs-directory (file-name-as-directory (make-temp-file "TF擴充 " t)))
         (traceforge-plugins--saved nil) (traceforge-plugins--preferences nil) (traceforge-plugins--installed nil)
         (traceforge-plugins--active nil) (traceforge-plugins--issues nil)
         (traceforge-plugins--attempted nil) (traceforge-plugins--started nil) (tf-plugin-count 0)
         (traceforge-actions--registry nil) (traceforge-actions--copies nil)
         (traceforge-actions--maps nil))
     (unwind-protect (progn ,@body) (delete-directory user-emacs-directory t))))

(defun tf-plugin-source (name code &optional header)
  "寫入套件 NAME 的 CODE，HEADER 可覆寫版本及相依宣告。"
  (let ((file (expand-file-name "測試 [1].el" user-emacs-directory))
        (coding-system-for-write 'utf-8-unix))
    (with-temp-file file
      (insert ";;; " name ".el --- 示範 -*- lexical-binding: t; -*-\n"
              (or header ";; Version: 1.0") "\n;;; Code:\n" code "\n;;; " name ".el ends here\n"))
    file))

(defun tf-plugin-add (&optional name code)
  "安裝 NAME 與 CODE，預設採用完整範例。"
  (traceforge-plugins-install (tf-plugin-source (or name tf-plugin-name) (or code tf-plugin-ok))
                             #'always))

(defun tf-plugin-info (&optional name)
  "找出 NAME 的顯示資料。"
  (seq-find (lambda (row) (equal (plist-get row :name) (or name tf-plugin-name)))
            (traceforge-plugins-list)))

(defun tf-plugin-file ()
  "取得已安裝的範例路徑。"
  (expand-file-name "plugins/demo.el" user-emacs-directory))

(ert-deftest tf-plugin-install-offline ()
  "安裝和清單不執行任何程式，顯示版本與信任警告。"
  (tf-with-plugins
    (let ((file (tf-plugin-source "Demo" "(eval-when-compile (cl-incf tf-plugin-count))"
                                  ";; Version: 1.0\n;; Package-Requires: ((emacs \"30\"))"))
          prompt)
      (should (equal (traceforge-plugins-install file (lambda (msg) (setq prompt msg))) tf-plugin-name))
      (dolist (word '("1.0" "信任" "測試")) (should (string-match-p word prompt)))
      (should (file-exists-p (tf-plugin-file)))
      (should (equal "示範" (plist-get (tf-plugin-info) :summary)))
      (should (plist-get (tf-plugin-info) :enabled))
      (should-not (plist-get (tf-plugin-info) :active))
      (should (zerop tf-plugin-count)))))

(ert-deftest tf-plugin-bad-path ()
  "拒絕路徑、裝置名稱、遠端、目錄、其他格式及損壞的檔案。"
  (tf-with-plugins
    (dolist (name '("../../evil" "a:b" "CON" "lPt1" "a.b" "1abc"))
      (should-error (tf-plugin-add name) :type 'user-error))
    (copy-file (tf-plugin-source tf-plugin-name tf-plugin-ok)
               (expand-file-name "bad.tar" user-emacs-directory))
    (dolist (path (list user-emacs-directory "/ssh:host:a.el" "//server/share/file.el"
                        (expand-file-name "bad.tar" user-emacs-directory)
                        (tf-plugin-source tf-plugin-name "nil" ";; Header")))
      (should-error (traceforge-plugins-install path #'always) :type 'user-error))
    (should-not (traceforge-plugins-list))))

(ert-deftest tf-plugin-dependency ()
  "所有未滿足的相依都有提示，不讀取遠端索引。"
  (tf-with-plugins
    (let* ((file (tf-plugin-source tf-plugin-name "nil"
                                   ";; Version: 1.0\n;; Package-Requires: ((emacs \"99\") (tf-missing \"1\"))"))
           (failure (should-error (traceforge-plugins-install file #'always) :type 'user-error)))
      (dolist (word '("emacs" "tf-missing"))
        (should (string-match-p word (error-message-string failure)))))))

(ert-deftest tf-plugin-replace ()
  "拒絕安裝或取代不改變檔案。寫入取代失敗時保留原版。"
  (tf-with-plugins
    (let ((file (tf-plugin-source tf-plugin-name tf-plugin-ok ";; Version: 2.0")) prompt)
      (should-not (traceforge-plugins-install file #'ignore))
      (should-not (file-exists-p (tf-plugin-file)))
      (tf-plugin-add)
      (setq file (tf-plugin-source tf-plugin-name tf-plugin-ok ";; Version: 2.0"))
      (should-not (traceforge-plugins-install file (lambda (msg) (setq prompt msg) nil)))
      (should (and (string-match-p "1.0" prompt) (string-match-p "2.0" prompt)))
      (cl-letf (((symbol-function 'rename-file) (lambda (&rest _) (error "唯讀"))))
        (should-error (traceforge-plugins-install file #'always)))
      (should (equal (plist-get (tf-plugin-info) :version) "1.0"))
      (traceforge-plugins-install file #'always)
      (should (equal (plist-get (tf-plugin-info) :version) "2.0")))))

(ert-deftest tf-plugin-changed ()
  "確認之後來源檔被改仍安裝原內容。已安裝檔被改後不執行。"
  (tf-with-plugins
    (let ((file (tf-plugin-source tf-plugin-name tf-plugin-ok)))
      (traceforge-plugins-install file (lambda (_) (with-temp-file file (insert "bad")) t))
      (should (equal (plist-get (tf-plugin-info) :version) "1.0")))
    (write-region "(cl-incf tf-plugin-count)\n" nil (tf-plugin-file) t 'silent)
    (let ((traceforge-plugins--started nil))
      (traceforge-plugins-start t)
      (should (plist-get (tf-plugin-info) :requested))
      (should (string-search "內容已變更" (plist-get (tf-plugin-info) :problem)))
      (should-not (traceforge-plugins-diagnostics)))
    (traceforge-plugins-start)
    (should (zerop tf-plugin-count))
    (should (plist-get (tf-plugin-info) :problem))
    (should-not (plist-get (tf-plugin-info) :enabled))
    (should-not (traceforge-actions-catalog))
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should-not (plist-get (tf-plugin-info) :enabled))
    (traceforge-plugins-enable tf-plugin-name t #'always)
    (should (plist-get (tf-plugin-info) :enabled))))

(ert-deftest tf-plugin-trust ()
  "本次明確安裝者可重勾，停用後新工作階段及手動置入的需確認。"
  (tf-with-plugins
    (tf-plugin-add)
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should (plist-get (tf-plugin-info) :enabled))
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (setq traceforge-plugins--installed nil)
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should-not (plist-get (tf-plugin-info) :enabled))
    (traceforge-plugins-start)
    (should-not (traceforge-actions-catalog))))

(ert-deftest tf-plugin-saved-trust ()
  "同一份已保存的啟用記錄不重問。保存停用後需重新確認。"
  (tf-with-plugins
    (tf-plugin-add)
    (setq traceforge-plugins--installed nil)
    (traceforge-plugins-restore (traceforge-plugins-snapshot))
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should (plist-get (tf-plugin-info) :enabled))
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (traceforge-plugins-restore (traceforge-plugins-snapshot))
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should-not (plist-get (tf-plugin-info) :enabled))))

(ert-deftest tf-plugin-corrupt-remove ()
  "損壞的套件可以移除，取消不更動磁碟。"
  (tf-with-plugins
    (tf-plugin-add)
    (with-temp-file (tf-plugin-file) (insert "bad"))
    (should (plist-get (tf-plugin-info) :problem))
    (traceforge-plugins-remove tf-plugin-name #'ignore)
    (should (file-exists-p (tf-plugin-file)))
    (traceforge-plugins-remove tf-plugin-name #'always)
    (should-not (file-exists-p (tf-plugin-file)))
    (should-not (traceforge-plugins-list))
    (should-error (traceforge-plugins-remove "../bad" #'always) :type 'user-error)))

(ert-deftest tf-plugin-restart ()
  "比對執行中與下次啟動的有效值、套件內容與啟用狀態。"
  (tf-with-plugins
    (tf-plugin-add)
    (traceforge-plugins-start)
    (should-not (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-install
     (tf-plugin-source tf-plugin-name tf-plugin-ok ";; Version: 2.0") #'always)
    (should (plist-get (tf-plugin-info) :restart))
    (tf-plugin-add)
    (should-not (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-set tf-plugin-name "title" "New")
    (should (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-set tf-plugin-name "title" "Hello")
    (should-not (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (should (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-enable tf-plugin-name t #'ignore)
    (should-not (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-remove tf-plugin-name #'always)
    (should (plist-get (tf-plugin-info) :restart))))

(ert-deftest tf-plugin-diagnostics ()
  "診斷只含這一輪的結果，失敗內容未變時只提示原因。"
  (tf-with-plugins
    (tf-plugin-add nil "(error \"broken\")")
    (tf-plugin-add "another" "(error \"first\")")
    (traceforge-plugins-start)
    (should (plist-get (tf-plugin-info) :problem))
    (should-not (plist-get (tf-plugin-info) :restart))
    (let ((result (traceforge-plugins-diagnostics)))
      (should (equal result '(("another" . "first") ("demo" . "broken"))))
      (aset (caar result) 0 ?z)
      (aset (cdar result) 0 ?z)
      (delete-file (tf-plugin-file))
      (should (equal (traceforge-plugins-diagnostics)
                     '(("another" . "first") ("demo" . "broken")))))))

(ert-deftest tf-plugin-recover-missing ()
  "缺檔後裝回原內容可在下次啟動，清單不再提示缺檔。"
  (tf-with-plugins
    (tf-plugin-add)
    (delete-file (tf-plugin-file))
    (traceforge-plugins-start)
    (tf-plugin-add)
    (should-not (plist-get (tf-plugin-info) :problem))
    (should (plist-get (tf-plugin-info) :restart))
    (should (string-search "找不到外掛檔案" (cdar (traceforge-plugins-diagnostics))))))

(ert-deftest tf-plugin-recover-changed ()
  "內容變更後停用或重新信任，清單更新，啟動紀錄保留。"
  (tf-with-plugins
    (tf-plugin-add)
    (write-region "\n;; v2\n" nil (tf-plugin-file) t 'silent)
    (traceforge-plugins-start)
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (should-not (plist-get (tf-plugin-info) :problem))
    (should-not (plist-get (tf-plugin-info) :restart))
    (traceforge-plugins-enable tf-plugin-name t #'always)
    (should-not (plist-get (tf-plugin-info) :problem))
    (should (plist-get (tf-plugin-info) :restart))
    (should (string-search "內容已變更" (cdar (traceforge-plugins-diagnostics))))))

(ert-deftest tf-plugin-recover-failed ()
  "載入失敗原因只對同一份內容有效。"
  (tf-with-plugins
    (let ((bad "(error \"failed\")"))
      (tf-plugin-add nil bad)
      (traceforge-plugins-start)
      (tf-plugin-add)
      (should-not (plist-get (tf-plugin-info) :problem))
      (should (plist-get (tf-plugin-info) :restart))
      (tf-plugin-add nil bad)
      (should (equal "failed" (plist-get (tf-plugin-info) :problem)))
      (should-not (plist-get (tf-plugin-info) :restart))
      (should (equal "failed" (cdar (traceforge-plugins-diagnostics)))))))

(ert-deftest tf-plugin-live ()
  "啟動只執行一次。啟停變更不會卸載當前命令。"
  (tf-with-plugins
    (tf-plugin-add nil (concat "(cl-incf tf-plugin-count)\n" tf-plugin-ok))
    (let ((state (traceforge-plugins-snapshot)))
      (traceforge-plugins-restore [])
      (traceforge-plugins-restore (json-parse-string (json-serialize state))))
    (traceforge-plugins-start)
    (traceforge-plugins-start)
    (should (= tf-plugin-count 1))
    (should (plist-get (tf-plugin-info) :active))
    (should (equal (traceforge-actions-keys tf-plugin-run) '("C-k C-d")))
    (should (equal (traceforge-plugins-menu) '(("Run Demo" "Demo.Run"))))
    (should (equal (traceforge-plugins-tools) '(("Demo" right "Demo.Run"))))
    (should (= 3 (length (plist-get (tf-plugin-info) :fields))))
    (traceforge-plugins-enable tf-plugin-name nil #'ignore)
    (should (plist-get (tf-plugin-info) :active))
    (should-not (plist-get (tf-plugin-info) :enabled))))

(ert-deftest tf-plugin-safe-mode ()
  "略過外掛時不執行程式碼，也不重設偏好。"
  (tf-with-plugins
    (tf-plugin-add nil "(cl-incf tf-plugin-count)")
    (let ((before (traceforge-plugins-snapshot)))
      (with-temp-file (expand-file-name "plugins/damaged.el" user-emacs-directory) (insert "bad"))
      (traceforge-plugins-start t)
      (should (plist-get (tf-plugin-info) :restart))
      (should-not (traceforge-plugins-diagnostics))
      (traceforge-plugins-start)
      (should (zerop tf-plugin-count))
      (should (equal before (traceforge-plugins-snapshot)))
      (should (plist-get (tf-plugin-info) :enabled))
      (should-not (plist-get (tf-plugin-info) :active)))))

(ert-deftest tf-plugin-rollback ()
  "部分註冊後衝突時保留既有動作、成功套件和視窗。"
  (tf-with-plugins
    (traceforge-actions-register "Core" #'ignore '(:keys ("C-j")))
    (tf-plugin-add "a" "(traceforge-plugins-register '(:actions ((\"First\" ignore nil)
                         (\"Other\" ignore (:keys (\"C-j\")))) :menu ((\"Bad\" \"First\"))))")
    (tf-plugin-add "b" "(traceforge-plugins-register '(:actions ((\"Core\" ignore nil))))")
    (tf-plugin-add)
    (let ((windows (window-list)))
      (traceforge-plugins-start)
      (should (equal windows (window-list))))
    (dolist (name '("a" "b")) (should (plist-get (tf-plugin-info name) :problem)))
    (should-not (assoc "First" (traceforge-actions-catalog)))
    (should (equal (traceforge-actions-keys "Core") '("C-j")))
    (should (equal (traceforge-plugins-menu) '(("Run Demo" "Demo.Run"))))
    (should (plist-get (tf-plugin-info) :active))))

(ert-deftest tf-plugin-registration-errors ()
  "欠缺、重複、非法登記與載入中途錯誤只影響單一套件。"
  (tf-with-plugins
    (should-error (traceforge-plugins-register nil) :type 'user-error)
    (cl-loop for code in (list "nil" (concat tf-plugin-ok "\n" tf-plugin-ok)
                               (concat tf-plugin-ok "\n(split-window-below) (error \"失敗\")")
                               "(traceforge-plugins-register '(:menu ((\"Open\" \"Core\"))))"
                               "(traceforge-plugins-register '(:fields ((\"x\" path nil))))"
                               "(traceforge-plugins-register '(:fields ((\"x\" boolean 1))))"
                               "(traceforge-plugins-register '(:fields ((\"x\" choice \"a\" \"b\"))))"
                               "(traceforge-plugins-register '(:actions ((\"Open\" ignore nil))
                                :tools ((\"Tool\" top \"Open\"))))")
             for i from 1 do (tf-plugin-add (format "bad%s" i) code))
    (let ((windows (window-list)))
      (traceforge-plugins-start)
      (should (equal windows (window-list))))
    (should (= 8 (length (traceforge-plugins-list))))
    (dolist (row (traceforge-plugins-list))
      (should (plist-get row :problem))
      (should-not (plist-get row :active)))
    (should-not (traceforge-actions-catalog))
    (should-not (traceforge-plugins-tools))
    (should-not (traceforge-plugins-menu))))

(ert-deftest tf-plugin-field-draft ()
  "布林、文字及單選須符合型別。偏好在下一次啟動生效。"
  (tf-with-plugins
    (tf-plugin-add)
    (traceforge-plugins-start)
    (dolist (pair '(("title" "繁中") ("show" :false) ("color" "blue")))
      (traceforge-plugins-set tf-plugin-name (car pair) (cadr pair))
      (should (equal (traceforge-plugins-value tf-plugin-name (car pair) t) (cadr pair))))
    (should (equal (traceforge-plugins-value tf-plugin-name "title") "Hello"))
    (should (eq (traceforge-plugins-value tf-plugin-name "show") t))
    (dolist (pair '(("title" t) ("color" "black") ("show" "yes") ("unknown" t)))
      (should-error (traceforge-plugins-set tf-plugin-name (car pair) (cadr pair)) :type 'user-error))
    (let ((state (json-parse-string (json-serialize (traceforge-plugins-snapshot))))
          (traceforge-plugins--started nil) (traceforge-plugins--active nil)
          (traceforge-actions--registry nil))
      (traceforge-plugins-restore state)
      (traceforge-plugins-start)
      (should (eq (traceforge-plugins-value tf-plugin-name "show") :false))
      (should (equal (traceforge-plugins-value tf-plugin-name "title") "繁中"))
      (should (equal (traceforge-plugins-value tf-plugin-name "color") "blue")))))

(ert-deftest tf-plugin-invalid-field ()
  "舊欄位值不適用時提示並採預設，仍啟用此套件。"
  (tf-with-plugins
    (tf-plugin-add)
    (let ((state (traceforge-plugins-snapshot)))
      (aset (aref state 0) 2 [["color" "black"]])
      (traceforge-plugins-restore state))
    (traceforge-plugins-start)
    (should (plist-get (tf-plugin-info) :active))
    (should (string-match-p "color" (plist-get (tf-plugin-info) :problem)))
    (should (string-match-p "color" (cdar (traceforge-plugins-diagnostics))))
    (should (equal (traceforge-plugins-value tf-plugin-name "color") "red"))))

(ert-deftest tf-plugin-missing ()
  "停用或缺少檔案均保留欄位，缺失的啟用項目有提示。"
  (tf-with-plugins
    (tf-plugin-add)
    (let ((state (traceforge-plugins-snapshot)))
      (aset (aref state 0) 2 [["title" "custom"]])
      (traceforge-plugins-restore state)
      (traceforge-plugins-enable tf-plugin-name nil #'ignore)
      (should (equal (traceforge-plugins-snapshot) [["demo" "" [["title" "custom"]]]]))
      (traceforge-plugins-remove tf-plugin-name #'always)
      (traceforge-plugins-restore state)
      (traceforge-plugins-start)
      (should (plist-get (tf-plugin-info) :requested))
      (should (string-search "找不到外掛檔案" (plist-get (tf-plugin-info) :problem)))
      (should (equal (traceforge-plugins-snapshot) state)))))

(ert-deftest tf-plugin-invalid-state ()
  "拒絕格式錯誤、重複和不安全的快照，不改變現況或共用字串。"
  (tf-with-plugins
    (tf-plugin-add)
    (let ((original (traceforge-plugins-snapshot)))
      (dolist (state '(nil ["x"] [[".." "" []]] [["demo" "yes" []]]
                       [["x" "" []] ["X" "" []]] [["x" "" [["a" 1]]]]
                       [["x" "" [["a" t] ["a" :false]]]]))
        (should-error (traceforge-plugins-restore state) :type 'user-error))
      (aset (aref (aref (traceforge-plugins-snapshot) 0) 1) 0 ?x)
      (should (equal original (traceforge-plugins-snapshot)))
      (traceforge-plugins-restore original)
      (aset (aref (aref original 0) 1) 0 ?x)
      (should-not (equal original (traceforge-plugins-snapshot))))))
