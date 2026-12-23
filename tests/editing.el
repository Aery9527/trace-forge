;;; code-mereology-leaf: lisp/sd-leaf-editing.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-editing)

(defmacro tf-edit (text &rest body)
  "在啟用編輯動作的文字緩衝區放入 TEXT，再執行 BODY。"
  (declare (indent 1))
  `(with-temp-buffer
     (text-mode)
     (insert ,text)
     (goto-char 1)
     (buffer-enable-undo)
     (let ((kill-ring nil) (kill-ring-yank-pointer nil)
           (interprogram-cut-function nil) (interprogram-paste-function nil)
           (transient-mark-mode t) (last-command nil))
       (unwind-protect
           (progn
             (traceforge-actions-mode 1)
             (traceforge-editing-mode 1)
             ,@body)
         (traceforge-editing-mode -1)
         (traceforge-actions-mode -1)))))

(defun tf-edit-key (key)
  "依照按鍵 KEY 的實際綁定執行一個獨立編輯。"
  (let ((this-command (key-binding (kbd key))))
    (undo-boundary)
    (call-interactively this-command)
    (setq last-command this-command)))

(defun tf-edit-select (start end)
  "選取 START 至 END 的範圍。"
  (goto-char start)
  (push-mark (point) t t)
  (goto-char end))

(ert-deftest tf-edit-keys ()
  "Windows 主鍵與次鍵均可查到指定動作。"
  (tf-edit ""
    (dolist (entry '(("$Copy" "C-c" "C-<insert>") ("$Cut" "C-x" "S-<delete>")
                     ("$Paste" "C-v" "S-<insert>") ("$SelectAll" "C-a")
                     ("$Undo" "C-z" "M-<backspace>") ("$Redo" "C-S-z" "M-S-<backspace>")
                     ("EditorDuplicate" "C-d") ("EditorDeleteLine" "C-y")
                     ("EditorStartNewLine" "S-<return>") ("EditorStartNewLineBefore" "C-M-<return>")
                     ("EditorJoinLines" "C-S-j") ("CommentByLineComment" "C-/" "C-<kp-divide>")
                     ("SaveAll" "C-s")))
      (should (equal (traceforge-actions-keys (car entry)) (cdr entry)))
      (dolist (key (cdr entry))
        (should (eq (key-binding (kbd key)) (key-binding (kbd (cadr entry)))))))))

(ert-deftest tf-edit-whole-line ()
  "複製後選取整行，剪下後無選取並停在下一行行首。"
  (tf-edit "    int sample;\n    int second;\n"
    (goto-char 11)
    (tf-edit-key "C-c")
    (should (use-region-p))
    (should (equal (list (region-beginning) (region-end)) '(1 17)))
    (should (equal (current-kill 0) "    int sample;\n"))
    (deactivate-mark)
    (goto-char 11)
    (tf-edit-key "C-x")
    (should (= 1 (point)))
    (should-not (use-region-p))
    (should (equal (buffer-string) "    int second;\n"))
    (tf-edit-key "C-v")
    (should (equal (buffer-string) "    int sample;\n    int second;\n"))
    (should (= 17 (point)))))

(ert-deftest tf-edit-last-line ()
  "末行無換行仍能整行貼上，之後只複製兩字不會沿用整行標記。"
  (tf-edit "xyz\nabc"
    (goto-char (point-max))
    (tf-edit-key "C-c")
    (deactivate-mark)
    (goto-char 2)
    (tf-edit-key "C-v")
    (should (equal (buffer-string) "abc\nxyz\nabc"))
    (should-not (text-properties-at 1))
    (tf-edit-select 1 3)
    (tf-edit-key "C-c")
    (deactivate-mark)
    (goto-char 6)
    (tf-edit-key "C-v")
    (should (equal (buffer-string) "abc\nxabyz\nabc"))))

(ert-deftest tf-edit-selection ()
  "貼上取代選取，剪下只移除選取，外部文字依原樣插入。"
  (tf-edit "甲乙丙丁"
    (tf-edit-select 1 3)
    (tf-edit-key "C-c")
    (tf-edit-select 3 5)
    (tf-edit-key "C-v")
    (should (equal (buffer-string) "甲乙甲乙"))
    (should-not (region-active-p))
    (tf-edit-select 2 4)
    (tf-edit-key "C-x")
    (should (equal (current-kill 0) "乙甲"))
    (let ((interprogram-paste-function (lambda () "外\n部")))
      (tf-edit-key "C-v"))
    (should (equal (buffer-string) "甲外\n部乙"))))

(ert-deftest tf-edit-read-only ()
  "唯讀或無剪貼內容時保留原文和選取。"
  (tf-edit "abc"
    (tf-edit-select 1 3)
    (should-error (tf-edit-key "C-v"))
    (let ((buffer-read-only t))
      (tf-edit-key "C-c")
      (should (equal (current-kill 0) "ab"))
      (dolist (key '("C-x" "C-v" "C-y" "C-d"))
        (should-error (tf-edit-key key) :type 'buffer-read-only)
        (should (use-region-p))
        (should (equal (buffer-string) "abc"))))))

(ert-deftest tf-edit-undo ()
  "複製後選中副本，復原與重做跨越選取。"
  (tf-edit "abcd"
    (tf-edit-select 2 4)
    (tf-edit-key "C-d")
    (should (equal (buffer-string) "abcbcd"))
    (should (use-region-p))
    (should (equal (list (region-beginning) (region-end)) '(4 6)))
    (tf-edit-key "C-z")
    (should (equal (buffer-string) "abcd"))
    (tf-edit-key "C-S-z")
    (should (equal (buffer-string) "abcbcd"))
    (tf-edit-key "C-a")
    (should (= 6 (- (region-end) (region-beginning))))
    (tf-edit-key "C-z")
    (should (equal (buffer-string) "abcd"))))

(ert-deftest tf-edit-undo-unrelated ()
  "選取別處後仍能復原最近變更。"
  (tf-edit "abc\ndef"
    (tf-edit-key "C-d")
    (tf-edit-select 1 2)
    (tf-edit-key "C-z")
    (should (equal (buffer-string) "abc\ndef"))))

(ert-deftest tf-edit-lines ()
  "無選取時複製整行並保留欄位，刪除最後一行不動剪貼簿。"
  (tf-edit "xyz\nabc"
    (kill-new "保留")
    (goto-char 6)
    (tf-edit-key "C-d")
    (should (equal (buffer-string) "xyz\nabc\nabc"))
    (should (= (point) 10))
    (should-not (use-region-p))
    (tf-edit-key "C-y")
    (should (equal (buffer-string) "xyz\nabc"))
    (should (equal (current-kill 0) "保留"))
    (tf-edit-select 1 5)
    (tf-edit-key "C-y")
    (should (equal (buffer-string) "abc"))))

(ert-deftest tf-edit-newline ()
  "在游標所在行的前後加空行，合併行保留一個空格。"
  (tf-edit "ab\n   cd"
    (goto-char 2)
    (tf-edit-key "C-S-j")
    (should (equal (buffer-string) "ab cd"))
    (tf-edit-key "S-<return>")
    (should (equal (buffer-string) "ab cd\n"))
    (should (= (point) (point-max)))
    (goto-char 2)
    (tf-edit-key "C-M-<return>")
    (should (equal (buffer-string) "\nab cd\n"))
    (should (= (point) 1))))

(ert-deftest tf-edit-comment ()
  "IDEA Java 在第一欄加入註解符號並移到下一行。"
  (tf-edit "    int sample;\n    int second;"
    (should-error (tf-edit-key "C-/") :type 'user-error)
    (java-mode)
    (goto-char 9)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "//    int sample;\n    int second;"))
    (should (= 2 (line-number-at-pos)))
    (goto-char 9)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "    int sample;\n    int second;"))
    (should (= 2 (line-number-at-pos)))
    (should (= 6 (current-column)))))

(ert-deftest tf-edit-comment-selection ()
  "兩行混合選取加一層，重按還原，行首終點不計入。"
  (tf-edit "    int sample;\n//    int second;"
    (java-mode)
    (tf-edit-select 9 25)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "//    int sample;\n////    int second;"))
    (should (use-region-p))
    (should (equal (list (mark) (point)) '(11 29)))
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "    int sample;\n//    int second;"))
    (should (equal (list (mark) (point)) '(9 25)))
    (tf-edit-select 1 17)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "//    int sample;\n//    int second;"))
    (should (equal (list (region-beginning) (region-end)) '(1 19)))))

(ert-deftest tf-edit-join-end ()
  "最後一個空行沒有下一行，不可刪除最後的換行。"
  (tf-edit "x\n"
    (goto-char (point-max))
    (tf-edit-key "C-S-j")
    (should (equal (buffer-string) "x\n"))
    (should (= (point) 3))))

(ert-deftest tf-edit-comment-blank ()
  "取消 Java 註解時略過空白行，新增時包含空白行。"
  (tf-edit "//a\n\n//b"
    (java-mode)
    (tf-edit-select 1 9)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "a\n\nb"))
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "//a\n//\n//b"))))

(ert-deftest tf-edit-comment-spaces ()
  "全為空白時也要新增註解，還原時保留縮排。"
  (tf-edit "  \n "
    (java-mode)
    (tf-edit-select 1 5)
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "//  \n// "))
    (tf-edit-key "C-/")
    (should (equal (buffer-string) "  \n "))))

(ert-deftest tf-edit-save ()
  "儲存全部時跳過無檔名和未修改的內容，單檔錯誤不阻擋後續儲存。"
  (tf-edit "未命名"
    (let ((buffers (mapcar #'generate-new-buffer '("bad" "ok" "unchanged")))
          (anonymous (current-buffer)) saved)
      (unwind-protect
          (progn
            (dolist (buf buffers)
              (with-current-buffer buf
                (setq buffer-file-name (buffer-name))
                (set-buffer-modified-p (not (eq buf (nth 2 buffers))))))
            (cl-letf (((symbol-function 'buffer-list) (lambda (&rest _) (cons anonymous buffers)))
                      ((symbol-function 'save-buffer)
                       (lambda (&rest _)
                         (push (current-buffer) saved)
                         (if (eq (current-buffer) (car buffers))
                             (error "無法寫入")
                           (set-buffer-modified-p nil)))))
              (should (string-search "bad" (error-message-string (should-error (tf-edit-key "C-s"))))))
            (should (equal saved (list (cadr buffers) (car buffers))))
            (should (buffer-modified-p (car buffers)))
            (should-not (buffer-modified-p (cadr buffers))))
        (dolist (buf buffers)
          (with-current-buffer buf (set-buffer-modified-p nil))
          (kill-buffer buf))))))

(defconst tf-edit-field-paste "C-v" "單行欄位預設貼上按鍵。")
(defconst tf-edit-field-text "甲乙丙" "單行輸入的原文。")

(defmacro tf-edit-field (&rest body)
  "以獨立的單行鍵位表執行欄位操作 BODY。"
  (declare (indent 0))
  `(tf-edit tf-edit-field-text
     (let* ((map (traceforge-editing-single-line-map))
            (emulation-mode-map-alists (cons (list (cons t map)) emulation-mode-map-alists)))
       ,@body)))

(ert-deftest tf-edit-field-independent ()
  "呼叫端可獨立設定 Enter、Tab 和 Escape，不污染其他欄位。"
  (tf-edit-field
    (let ((other (traceforge-editing-single-line-map)))
      (dolist (key '("<return>" "<tab>" "<escape>"))
        (keymap-set map key #'forward-char)
        (should (eq (key-binding (kbd key)) #'forward-char))
        (should-not (lookup-key other (kbd key)))))))

(ert-deftest tf-edit-field-paste ()
  "貼上純文字移除尾端換行，復原可一次回到原文。"
  (tf-edit-field
    (tf-edit-select 2 3)
    (kill-new (propertize "新\r\n\n" 'face 'bold))
    (tf-edit-key tf-edit-field-paste)
    (should (equal (buffer-string) "甲新丙"))
    (should-not (get-text-property 2 'face))
    (tf-edit-key "C-z")
    (should (equal (buffer-string) tf-edit-field-text))))

(ert-deftest tf-edit-field-reject ()
  "多行貼上不刪除原有文字和選取。"
  (tf-edit-field
    (tf-edit-select 1 3)
    (dolist (text '("一\n二" "一\r二" "一\r\n二\n"))
      (kill-new text)
      (should-error (tf-edit-key tf-edit-field-paste) :type 'user-error)
      (should (equal (buffer-string) tf-edit-field-text))
      (should (use-region-p))
      (should (equal (list (region-beginning) (region-end)) '(1 3))))))

(ert-deftest tf-edit-field-remapped ()
  "使用個人方案改綁貼上後仍遵守單行規則。"
  (tf-edit-field
    (let ((snapshot (traceforge-actions-snapshot)) (key "C-k C-v"))
      (unwind-protect
          (progn
            (traceforge-actions-copy "單行輸入")
            (traceforge-actions-bind "$Paste" (list key))
            (kill-new "多\n行")
            (should-error (tf-edit-key key) :type 'user-error)
            (kill-new "字\n")
            (tf-edit-key key)
            (should (equal (buffer-string) (concat "字" tf-edit-field-text))))
        (traceforge-actions-restore snapshot)))))

(ert-deftest tf-edit-field-lines ()
  "停用行動作與原生換行，不影響一般編輯鍵。"
  (tf-edit-field
    (dolist (key '("C-d" "C-y" "S-<return>" "C-M-<return>" "C-S-j" "C-/"
                   "C-j" "C-o" "C-m" "M-j"))
      (should (eq (key-binding (kbd key)) #'ignore))
      (tf-edit-key key))
    (tf-edit-key "C-a")
    (should (use-region-p))
    (should (equal (buffer-string) tf-edit-field-text))))

(defconst tf-edit-word "abcde" "操作選取與移動的測試文字。")

(defmacro tf-edit-visible (&rest body)
  "將編輯區顯示在目前視窗，以便用鍵盤巨集執行 BODY。"
  (declare (indent 0))
  `(tf-edit tf-edit-word
     (save-window-excursion
       (switch-to-buffer (current-buffer))
       (goto-char (point-max))
       ,@body)))

(defun tf-edit-follow (keys)
  "執行 KEYS，確認解除反白後鍵入 x 只插入一字。"
  (let ((before (buffer-string)) (mode transient-mark-mode))
    (execute-kbd-macro (kbd keys))
    (should-not (region-active-p))
    (should (eq mode transient-mark-mode))
    (execute-kbd-macro "x")
    (should (= (buffer-size) (1+ (length before))))
    (should (equal before (string-replace "x" "" (buffer-string))))))

(ert-deftest tf-edit-temporary-forward ()
  "暫時反白保留正向選取的兩端，一般移動可解除。"
  (tf-edit-visible
    (tf-edit-select 2 4)
    (traceforge-editing-temporary-selection)
    (should (equal '(2 4) (list (mark) (point))))
    (should (use-region-p))
    (execute-kbd-macro [end])
    (should-not (region-active-p))))

(ert-deftest tf-edit-temporary-backward ()
  "暫時反白保留反向選取，按 Shift 加方向鍵可以縮小範圍。"
  (tf-edit-visible
    (tf-edit-select 4 2)
    (traceforge-editing-temporary-selection)
    (should (equal '(4 2) (list (mark) (point))))
    (should (use-region-p))
    (execute-kbd-macro (kbd "S-<right>"))
    (should (equal '(4 3) (list (mark) (point))))))

(ert-deftest tf-edit-temporary-repeat ()
  "多次設定暫時選取後只需移動一次，即可解除並還原模式。"
  (tf-edit-visible
    (let ((mode transient-mark-mode))
      (tf-edit-select 2 4)
      (traceforge-editing-temporary-selection)
      (traceforge-editing-temporary-selection)
      (should (use-region-p))
      (execute-kbd-macro [end])
      (should-not (region-active-p))
      (should (eq mode transient-mark-mode)))))

(ert-deftest tf-edit-select-end ()
  "全選後按 End 再輸入，保留原文。"
  (tf-edit-visible (tf-edit-follow "C-a <end>")))

(ert-deftest tf-edit-select-left ()
  "全選後按左鍵再輸入，保留原文。"
  (tf-edit-visible (tf-edit-follow "C-a <left>")))

(ert-deftest tf-edit-select-repeat ()
  "連續全選後移動能解除反白並還原選取模式。"
  (tf-edit-visible (tf-edit-follow "C-a C-a <end>")))

(ert-deftest tf-edit-select-copy ()
  "複製目前行，移動後再輸入不取代原行。"
  (tf-edit-visible (tf-edit-follow "C-c <left>")))

(ert-deftest tf-edit-select-duplicate ()
  "複製選取內容，在副本中移動後輸入不取代副本。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a C-d"))
    (should (use-region-p))
    (should (equal (buffer-string) (concat tf-edit-word tf-edit-word)))
    (execute-kbd-macro [left])
    (should-not (region-active-p))
    (execute-kbd-macro "x")
    (should (equal (string-replace "x" "" (buffer-string)) (concat tf-edit-word tf-edit-word)))))

(ert-deftest tf-edit-select-shrink ()
  "從末端全選，再用 Shift 加向左鍵將反白縮短一字。此例不涵蓋 IDEA 從行中全選的行為。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a S-<left>"))
    (should (use-region-p))
    (should (equal "abcd" (buffer-substring (region-beginning) (region-end))))
    (execute-kbd-macro "x")
    (should (equal "xe" (buffer-string)))))

(ert-deftest tf-edit-select-after-shift ()
  "從 Shift 反白再全選，移動後仍能解除。"
  (tf-edit-visible (tf-edit-follow "S-<left> C-a <end>")))

(ert-deftest tf-edit-select-replace ()
  "全選後直接輸入會取代整段。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a x"))
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-edit-select-paste-undo ()
  "貼上取代全部後按一次復原可取回原文。"
  (tf-edit-visible
    (kill-new "x")
    (execute-kbd-macro (kbd "C-a C-v"))
    (should (equal "x" (buffer-string)))
    (undo-boundary)
    (execute-kbd-macro (kbd "C-z"))
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-select-clipboard ()
  "全選後複製、剪下再貼上能取回原文。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a C-c"))
    (should (equal tf-edit-word (current-kill 0)))
    (execute-kbd-macro (kbd "C-x"))
    (should (zerop (buffer-size)))
    (execute-kbd-macro (kbd "C-v"))
    (should (equal tf-edit-word (buffer-string)))))

(defun tf-edit-switch ()
  "以切換事件回到目前視窗，再輸入一字。"
  (should (use-region-p))
  (execute-kbd-macro (vector (list 'switch-frame (selected-frame))))
  (should (use-region-p))
  (execute-kbd-macro "x"))

(ert-deftest tf-edit-switch-all ()
  "全選後切換視窗仍可取代反白。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a"))
    (tf-edit-switch)
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-edit-switch-copy ()
  "整行複製後切換視窗仍可取代反白。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-c"))
    (tf-edit-switch)
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-edit-switch-mouse ()
  "滑鼠選取後切換視窗仍可取代原選取。"
  (tf-edit-visible
    (mouse-set-region (list 'drag-mouse-1
                            (list (selected-window) 2 '(10 . 0) 0)
                            (list (selected-window) 4 '(30 . 0) 0)))
    (tf-edit-switch)
    (should (equal "axde" (buffer-string)))))

(ert-deftest tf-edit-switch-lifecycle ()
  "切窗命令只在編輯模式成功啟用後變更。"
  (let ((original (key-binding [switch-frame])))
    (unwind-protect
        (progn
          (traceforge-actions-mode 1)
          (traceforge-editing-mode 1)
          (let ((active (key-binding [switch-frame])))
            (traceforge-editing-mode -1)
            (should (eq original (key-binding [switch-frame])))
            (traceforge-actions-register "Other" #'ignore '(:context editor :keys ("C-y")))
            (should-error (traceforge-editing-mode 1) :type 'user-error)
            (should (eq original (key-binding [switch-frame])))
            (should-not (eq original active))))
      (traceforge-editing-mode -1)
      (traceforge-actions-unregister "Other")
      (traceforge-actions-mode -1))))

(ert-deftest tf-edit-lifecycle ()
  "啟停須還原原生選取模式，衝突時不可殘留先前註冊的動作。"
  (tf-edit ""
    (traceforge-editing-mode -1)
    (let ((original delete-selection-mode))
      (traceforge-editing-mode 1)
      (traceforge-editing-mode 1)
      (should delete-selection-mode)
      (traceforge-editing-mode -1)
      (traceforge-editing-mode -1)
      (should (eq original delete-selection-mode))
      (traceforge-actions-register "Other" #'ignore '(:context editor :keys ("C-y")))
      (unwind-protect
          (progn
            (should-error (traceforge-editing-mode 1) :type 'user-error)
            (should-not (traceforge-actions-find "C-c"))
            (should-not (traceforge-actions-find "C-s"))
            (should (eq original delete-selection-mode)))
        (traceforge-actions-unregister "Other")))))
