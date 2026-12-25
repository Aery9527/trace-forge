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

(defun tf-edit-edge (keys position text)
  "執行 KEYS 到 POSITION，確認解除反白後輸入 x 得到 TEXT。"
  (should (use-region-p))
  (execute-kbd-macro keys)
  (should (= position (point)))
  (should-not (region-active-p))
  (should (eq t transient-mark-mode))
  (execute-kbd-macro "x")
  (should (equal text (buffer-string)))
  (should (= (1+ position) (point))))

(ert-deftest tf-edit-edge-all-left ()
  "全選後按左鍵，輸入文字會插在文件開頭。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a"))
    (tf-edit-edge [left] 1 "xabcde")))

(ert-deftest tf-edit-edge-all-right ()
  "全選後按右鍵，不越過文件末端。"
  (tf-edit-visible
    (execute-kbd-macro (kbd "C-a"))
    (tf-edit-edge [right] 6 "abcdex")))

(ert-deftest tf-edit-edge-forward-left ()
  "正向選取後按左鍵回到選取開頭。"
  (tf-edit-visible
    (tf-edit-select 2 5)
    (tf-edit-edge [left] 2 "axbcde")))

(ert-deftest tf-edit-edge-forward-right ()
  "正向選取後按右鍵停在選取結尾。"
  (tf-edit-visible
    (tf-edit-select 2 5)
    (tf-edit-edge [right] 5 "abcdxe")))

(ert-deftest tf-edit-edge-reverse-left ()
  "反向選取後按左鍵停在選取開頭。"
  (tf-edit-visible
    (tf-edit-select 5 2)
    (tf-edit-edge [left] 2 "axbcde")))

(ert-deftest tf-edit-edge-reverse-right ()
  "反向選取後按右鍵回到選取結尾。"
  (tf-edit-visible
    (tf-edit-select 5 2)
    (tf-edit-edge [right] 5 "abcdxe")))

(defun tf-edit-edge-lines (start end)
  "將測試文字分為兩行，再暫時反白 START 到 END。"
  (goto-char 3)
  (insert "\n")
  (tf-edit-select start end)
  (traceforge-editing-temporary-selection))

(ert-deftest tf-edit-edge-lines-forward-left ()
  "正向跨行後按左鍵移至第一行選取開頭。"
  (tf-edit-visible
    (tf-edit-edge-lines 2 6)
    (tf-edit-edge [left] 2 "axb\ncde")))

(ert-deftest tf-edit-edge-lines-forward-right ()
  "正向跨行後按右鍵停在第二行選取結尾。"
  (tf-edit-visible
    (tf-edit-edge-lines 2 6)
    (tf-edit-edge [right] 6 "ab\ncdxe")))

(ert-deftest tf-edit-edge-lines-reverse-left ()
  "反向跨行後按左鍵停在第一行選取開頭。"
  (tf-edit-visible
    (tf-edit-edge-lines 6 2)
    (tf-edit-edge [left] 2 "axb\ncde")))

(ert-deftest tf-edit-edge-lines-reverse-right ()
  "反向跨行後按右鍵移至第二行選取結尾。"
  (tf-edit-visible
    (tf-edit-edge-lines 6 2)
    (tf-edit-edge [right] 6 "ab\ncdxe")))

(ert-deftest tf-edit-edge-repeat-left ()
  "第二次按左鍵才向左移動一字。"
  (tf-edit-visible
    (tf-edit-select 2 5)
    (tf-edit-edge [left left] 1 "xabcde")))

(ert-deftest tf-edit-edge-repeat-right ()
  "第二次按右鍵才向右移動一字。"
  (tf-edit-visible
    (tf-edit-select 5 2)
    (tf-edit-edge [right right] 6 "abcdex")))

(ert-deftest tf-edit-edge-read-only ()
  "唯讀文件仍可解除反白並移到兩端。"
  (tf-edit-visible
    (let ((buffer-read-only t))
      (tf-edit-select 2 5)
      (execute-kbd-macro [left])
      (should (= 2 (point)))
      (should-not (region-active-p))
      (tf-edit-select 5 2)
      (execute-kbd-macro [right])
      (should (= 5 (point)))
      (should-not (region-active-p))
      (should (equal tf-edit-word (buffer-string))))))

(ert-deftest tf-edit-edge-shift ()
  "按住 Shift 時兩個方向都以同一個起點調整選取。"
  (tf-edit-visible
    (tf-edit-select 2 5)
    (traceforge-editing-temporary-selection)
    (execute-kbd-macro (kbd "S-<left>"))
    (should (use-region-p))
    (should (equal '(2 4) (list (mark) (point))))
    (execute-kbd-macro (kbd "S-<right>"))
    (should (use-region-p))
    (should (equal '(2 5) (list (mark) (point))))))

(ert-deftest tf-edit-edge-word ()
  "按住 Ctrl 時仍依單字移動。"
  (tf-edit-visible
    (tf-edit-select 2 5)
    (traceforge-editing-temporary-selection)
    (execute-kbd-macro (kbd "C-<left>"))
    (should (= 1 (point)))
    (tf-edit-select 5 2)
    (traceforge-editing-temporary-selection)
    (execute-kbd-macro (kbd "C-<right>"))
    (should (= 6 (point)))))

(ert-deftest tf-edit-edge-empty ()
  "沒有選取時仍一次移動一字。"
  (tf-edit-visible
    (goto-char 3)
    (execute-kbd-macro [left])
    (should (= 2 (point)))
    (execute-kbd-macro [right])
    (should (= 3 (point)))))

(ert-deftest tf-edit-edge-disabled ()
  "停用編輯動作後保留原生左鍵。"
  (tf-edit-visible
    (traceforge-editing-mode -1)
    (tf-edit-select 2 5)
    (traceforge-editing-temporary-selection)
    (tf-edit-edge [left] 4 "abcxde")))

(ert-deftest tf-edit-edge-outside ()
  "沒有檔名的基本模式緩衝區沿用原生右鍵。"
  (tf-edit-visible
    (fundamental-mode)
    (should-not (traceforge-actions-available-p "$SelectAll"))
    (tf-edit-select 5 2)
    (traceforge-editing-temporary-selection)
    (tf-edit-edge [right] 3 "abxcde")))

(ert-deftest tf-edit-edge-rebound ()
  "左右方向鍵改綁其他命令時執行新命令。"
  (tf-edit-visible
    (use-local-map (define-keymap "<left>" #'end-of-line "<right>" #'beginning-of-line))
    (tf-edit-select 2 5)
    (execute-kbd-macro [left])
    (should (= 6 (point)))
    (tf-edit-select 5 2)
    (execute-kbd-macro [right])
    (should (= 1 (point)))))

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

(defun tf-edit-stroke (keys)
  "把 KEYS 作為同一組輸入，與前一組隔開。"
  (undo-boundary)
  (execute-kbd-macro (kbd keys)))

(defun tf-edit-roundtrip (keys expected)
  "輸入 KEYS 取得 EXPECTED，確認一次復原與重做的結果。"
  (let ((before (buffer-string)))
    (tf-edit-stroke keys)
    (should (equal expected (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal before (buffer-string)))
    (tf-edit-stroke "C-S-z")
    (should (equal expected (buffer-string)))))

(defun tf-edit-sample (file)
  "建立含一個字元的暫存文件 FILE。"
  (write-region "A" nil file nil 'silent)
  (find-file-noselect file))

(defun tf-edit-sample-change (buffer)
  "在 BUFFER 目前版本中以 B 取代 A。"
  (with-current-buffer buffer
    (make-traceforge-batch-document :buffer buffer :file buffer-file-name
                                   :tick (buffer-chars-modified-tick) :edits '((1 2 "A" "B")))))

(defmacro tf-edit-batch (&rest body)
  "以兩份已整批修改的暫存文件執行 BODY，保留原有按鍵與畫面。
BODY 開頭可用 :type-first 在整批修改前先輸入 x。"
  (declare (indent 0))
  `(tf-edit ""
     (require 'traceforge-edit-batch)
     (let* ((vc-handled-backends nil) (auto-save-default nil) (create-lockfiles nil)
            (a (tf-edit-sample (make-temp-file "tf-edit-a" nil ".txt")))
            (b (tf-edit-sample (make-temp-file "tf-edit-b" nil ".txt")))
            (profile (traceforge-actions-snapshot)))
       (unwind-protect
           (save-window-excursion
             (switch-to-buffer a)
             ,@(when (eq (car body) :type-first)
                 (setq body (cdr body))
                 '((goto-char (point-max)) (tf-edit-stroke "x")))
             (should (equal '(2 . 2) (traceforge-edit-batch-apply
                                      (mapcar #'tf-edit-sample-change (list a b)))))
             ,@body)
         (traceforge-actions-restore profile)
         (dolist (buf (list a b))
           (with-current-buffer buf
             (let ((path buffer-file-name))
               (set-buffer-modified-p nil)
               (kill-buffer buf)
               (delete-file path))))))))

(defun tf-edit-batch-text (a b)
  "依序取得 A、B 的完整內容。"
  (list (with-current-buffer a (buffer-string)) (with-current-buffer b (buffer-string))))

(defun tf-edit-limits ()
  "目前的三個復原門檻。"
  (list undo-limit undo-strong-limit undo-outer-limit))

(defvar traceforge-editing-after-replay-hook)

(ert-deftest tf-edit-after-replay ()
  "單檔復原、重做只在成功時通知一次。"
  (tf-edit ""
    (let ((pending-undo-list nil) seen)
      (let ((traceforge-editing-after-replay-hook (list (lambda () (push (buffer-string) seen)))))
        (should-error (tf-edit-key "C-z"))
        (insert "a")
        (tf-edit-key "C-z")
        (tf-edit-key "C-S-z")
        (should-error (tf-edit-key "C-S-z"))
        (should (equal seen '("a" "")))))))

(ert-deftest tf-edit-after-replay-batch ()
  "跨檔復原與重做只在發起操作的分頁通知，受阻不通知。"
  (tf-edit-batch
    (let* (seen (traceforge-editing-after-replay-hook (list (lambda () (push (current-buffer) seen)))))
      (with-current-buffer b (setq buffer-read-only t))
      (should-error (tf-edit-key "C-z"))
      (with-current-buffer b (setq buffer-read-only nil))
      (tf-edit-key "C-z")
      (switch-to-buffer b)
      (tf-edit-key "C-S-z")
      (should (equal seen (list b a))))))

(ert-deftest tf-edit-replay-limits ()
  "原生復原與重做的保護僅涵蓋單次操作，成功、出錯與中止時都會復原門檻。"
  (dolist (kind '(nil error quit))
    (dolist (op '((traceforge-editing-undo undo-only) (traceforge-editing-redo undo-redo)))
      (tf-edit ""
        (let* ((undo-limit 128) (undo-strong-limit 256) (undo-outer-limit 512)
               (limits (tf-edit-limits)) inside)
          (cl-letf (((symbol-function (cadr op))
                     (lambda (_count)
                       (setq inside (tf-edit-limits))
                       (when kind (signal kind '("中止重播"))))))
            (should (eq kind (condition-case err (funcall (car op)) ((error quit) (car err))))))
          (should (equal limits (tf-edit-limits)))
          (should (equal inside (list most-positive-fixnum most-positive-fixnum nil))))))))

(defun tf-edit-replay-gc (key)
  "執行 KEY。在合併修改重播途中回收，檢查紀錄未被截斷。"
  (let* ((original (symbol-function 'undo--wrap-and-run-primitive-undo))
        (undo-limit 128) (undo-strong-limit 256) (undo-outer-limit nil)
        (message-log-max t) (log (get-buffer-create "*Messages*"))
        (start (with-current-buffer log (point-max))) called)
    (cl-letf (((symbol-function 'undo--wrap-and-run-primitive-undo)
               (lambda (beg end items)
                 (let* ((copy (copy-sequence items)) (tail (nthcdr (/ (length copy) 2) copy)))
                   (push (list 'apply (lambda () (setq called t) (garbage-collect))) (cdr tail))
                   (funcall original beg end copy)))))
      (tf-edit-key key))
    (should called)
    (with-current-buffer log
      (save-excursion
        (goto-char start)
        (should-not (search-forward "buffer-undo-list has been truncated" nil t))))
    (should (equal '(128 256 nil) (tf-edit-limits)))))

(ert-deftest tf-edit-replay-history ()
  "原生合併編輯反覆重播與回收後，仍能復原更早的草稿。"
  (tf-edit ""
    (let ((pending-undo-list nil) (file (make-temp-file "tf-undo" nil ".txt" "程式"))
          (vc-handled-backends nil) (create-lockfiles nil) source)
      (unwind-protect
          (save-window-excursion
            (switch-to-buffer (setq source (find-file-noselect file)))
            (goto-char (point-max))
            (insert "草稿")
            (undo-boundary)
            (combine-change-calls 1 1
              (dotimes (_ 64) (goto-char 1) (insert-before-markers " ")))
            (undo-boundary)
            (garbage-collect)
            (tf-edit-replay-gc "C-z")
            (should (equal "程式草稿" (buffer-string)))
            (garbage-collect)
            (tf-edit-replay-gc "C-S-z")
            (should (equal (concat (make-string 64 ?\s) "程式草稿") (buffer-string)))
            (tf-edit-replay-gc "C-z")
            (should (equal "程式草稿" (buffer-string)))
            (tf-edit-key "C-z")
            (should (equal "程式" (buffer-string))))
        (when (buffer-live-p source)
          (with-current-buffer source (set-buffer-modified-p nil))
          (kill-buffer source))
        (delete-file file)))))

(defun tf-edit-replay-failure (kind)
  "在每次變更後發出 KIND，連續復原與重做各兩筆。"
  (tf-edit-batch
    (let* ((pending-undo-list nil) (limits (tf-edit-limits)) (initial inhibit-quit)
           (fail (lambda (&rest _) (signal kind '("拒絕重播"))))
           (text (concat (make-string 32 ?x) "B草稿"))
           seen)
      (goto-char (point-max))
      (insert "草稿")
      (undo-boundary)
      (traceforge-edit-batch-apply
       (list (make-traceforge-batch-document
              :buffer a :file buffer-file-name :tick (buffer-chars-modified-tick)
              :edits (make-list 32 '(1 1 "" "x")))))
      (add-hook 'after-change-functions (lambda (&rest _) (push (buffer-string) seen)) nil t)
      (add-hook 'after-change-functions fail nil t)
      (let ((hooks (copy-sequence after-change-functions)))
        (dolist (step (list '("C-z" "B草稿") '("C-z" "B") '("C-S-z" "B草稿") (list "C-S-z" text)))
          (setq seen nil)
          (should (equal (condition-case err (tf-edit-key (car step)) ((error quit) err))
                         (list kind "拒絕重播")))
          (should (equal (cadr step) (buffer-string)))
          (should (equal (car seen) (buffer-string)))
          (should (equal hooks after-change-functions))
          (should (equal limits (tf-edit-limits)))
          (should (eq initial inhibit-quit))))
      (remove-hook 'after-change-functions fail t)
      (tf-edit-key "C-z")
      (should (equal "B草稿" (buffer-string)))
      (tf-edit-key "C-S-z")
      (should (equal text (buffer-string)))
      (should (equal "B" (with-current-buffer b (buffer-string)))))))

(ert-deftest tf-edit-replay-persistent-error ()
  "持續報錯時，單檔仍按原順序復原與重做。"
  (tf-edit-replay-failure 'error))

(ert-deftest tf-edit-replay-persistent-quit ()
  "掛鉤持續發出中止時，單檔仍按原順序復原與重做。"
  (tf-edit-replay-failure 'quit))

(ert-deftest tf-edit-batch-undo ()
  "選取第一份文件的文字，從目前編輯區復原整批。"
  (tf-edit-batch
    (tf-edit-select 1 2)
    (tf-edit-stroke "C-z")
    (should (equal '("A" "A") (tf-edit-batch-text a b)))
    (should (eq a (window-buffer)))
    (should-not (use-region-p))))

(ert-deftest tf-edit-batch-redo ()
  "從另一份文件重做整批修改。"
  (tf-edit-batch
    (should (traceforge-edit-batch-replay 'undo))
    (switch-to-buffer b)
    (tf-edit-stroke "C-S-z")
    (should (equal '("B" "B") (tf-edit-batch-text a b)))
    (should (eq b (window-buffer)))))

(ert-deftest tf-edit-batch-alternate ()
  "第二組預設鍵同樣處理整批。"
  (tf-edit-batch
    (tf-edit-key "M-<backspace>")
    (should (equal '("A" "A") (tf-edit-batch-text a b)))
    (tf-edit-key "M-S-<backspace>")
    (should (equal '("B" "B") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-batch-rebind ()
  "副本上的個人鍵位沿用 Undo 和 Redo 動作。"
  (tf-edit-batch
    (traceforge-actions-copy "Batch test")
    (traceforge-actions-bind "$Undo" '("C-<f8>"))
    (traceforge-actions-bind "$Redo" '("C-<f9>"))
    (tf-edit-key "C-<f8>")
    (should (equal '("A" "A") (tf-edit-batch-text a b)))
    (tf-edit-key "C-<f9>")
    (should (equal '("B" "B") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-batch-block-undo ()
  "其他文件唯讀，不得只復原目前文件。"
  (tf-edit-batch
    (with-current-buffer b (setq buffer-read-only t))
    (should-error (traceforge-actions-execute "$Undo") :type 'user-error)
    (should (equal '("B" "B") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-batch-block-redo ()
  "復原後其他文件已編輯，不得只重做目前文件。"
  (tf-edit-batch
    (should (traceforge-edit-batch-replay 'undo))
    (with-current-buffer b (goto-char (point-max)) (insert "!"))
    (should-error (traceforge-actions-execute "$Redo") :type 'user-error)
    (should (equal '("A" "A!") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-batch-prior-typing ()
  "先整批復原，再撤銷先前輸入，反向重做恢復兩份文字。"
  (tf-edit-batch
    :type-first
    (tf-edit-stroke "C-z")
    (should (equal '("Ax" "A") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-z")
    (should (equal '("A" "A") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-S-z")
    (should (equal '("Ax" "A") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-S-z")
    (should (equal '("Bx" "B") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-batch-local-first ()
  "先撤銷後續修改，再復原整批，重做亦保留順序。"
  (tf-edit-batch
    (goto-char (point-max))
    (tf-edit-stroke "x")
    (tf-edit-stroke "C-z")
    (should (equal '("B" "B") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-z")
    (should (equal '("A" "A") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-S-z")
    (should (equal '("B" "B") (tf-edit-batch-text a b)))
    (tf-edit-stroke "C-S-z")
    (should (equal '("Bx" "B") (tf-edit-batch-text a b)))))

(ert-deftest tf-edit-undo-single ()
  "全選後輸入單字元，一次復原即可還原原文。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "x" "x")))

(ert-deftest tf-edit-undo-multi ()
  "全選後輸入連續文字，一次復原即可還原原文。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "x y z" "xyz")))

(ert-deftest tf-edit-undo-chinese ()
  "全選後輸入中文字元，一次復原即可還原原文。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "中" "中")))

(ert-deftest tf-edit-undo-newline ()
  "全選後輸入換行，一次復原即可還原原文。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "<return>" "\n")))

(ert-deftest tf-edit-undo-count ()
  "全選後輸入指定重複次數的字元，一次復原即可還原原文。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "M-3 x" "xxx")))

(ert-deftest tf-edit-undo-reverse ()
  "反向選取後連續輸入可以一次復原。"
  (tf-edit-visible
    (tf-edit-stroke "S-<left> S-<left>")
    (tf-edit-roundtrip "x y" "abcxy")))

(ert-deftest tf-edit-undo-mouse ()
  "滑鼠選取後直接輸入可以一次復原。"
  (tf-edit-visible
    (mouse-set-region (list 'drag-mouse-1
                            (list (selected-window) 2 '(10 . 0) 0)
                            (list (selected-window) 4 '(30 . 0) 0)))
    (tf-edit-roundtrip "x" "axde")))

(ert-deftest tf-edit-undo-separate ()
  "取代與之前的連續輸入分兩次復原。"
  (tf-edit-visible
    (tf-edit-stroke "x y")
    (tf-edit-stroke "C-a")
    (tf-edit-stroke "z")
    (should (equal "z" (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal "abcdexy" (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-insert ()
  "未選取時仍可一次復原連續輸入。"
  (tf-edit-visible (tf-edit-roundtrip "x y" "abcdexy")))

(ert-deftest tf-edit-undo-paste ()
  "貼上取代反白仍可一次復原及重做。"
  (tf-edit-visible
    (kill-new "xy")
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "C-v" "xy")))

(defun tf-edit-undo-writable ()
  "解除唯讀後確認仍可正常輸入。"
  (should (equal tf-edit-word (buffer-string)))
  (tf-edit-stroke "C-a")
  (tf-edit-stroke "x")
  (should (equal "x" (buffer-string))))

(ert-deftest tf-edit-undo-readonly ()
  "唯讀文件不刪除原文，解除唯讀後仍可輸入。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (let ((hooks (copy-sequence pre-command-hook)) (buffer-read-only t))
      (should-error (tf-edit-stroke "x") :type 'buffer-read-only)
      (should (equal hooks pre-command-hook)))
    (tf-edit-undo-writable)))

(ert-deftest tf-edit-undo-protected ()
  "全文設為唯讀時保留原文和命令掛鉤。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (with-silent-modifications (put-text-property (point-min) (point-max) 'read-only t))
    (let ((hooks (copy-sequence pre-command-hook)))
      (should-error (tf-edit-stroke "x") :type 'text-read-only)
      (should (equal hooks pre-command-hook)))
    (with-silent-modifications (remove-text-properties (point-min) (point-max) '(read-only nil)))
    (tf-edit-undo-writable)))

(ert-deftest tf-edit-undo-electric ()
  "原命令需要自行處理選取時，不預先刪除原文。"
  (tf-edit-visible
    (add-hook 'self-insert-uses-region-functions #'always nil t)
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "x" "abcdex")))

(ert-deftest tf-edit-undo-overwrite ()
  "覆寫模式只插入一次。"
  (tf-edit-visible
    (overwrite-mode 1)
    (tf-edit-stroke "C-a")
    (tf-edit-roundtrip "x" "x")))

(ert-deftest tf-edit-undo-disabled ()
  "停用復原紀錄的欄位仍可取代反白。"
  (tf-edit-visible
    (buffer-disable-undo)
    (tf-edit-stroke "C-a")
    (tf-edit-stroke "x")
    (should (equal "x" (buffer-string)))
    (should (eq t buffer-undo-list))))

(ert-deftest tf-edit-undo-direct ()
  "直接叫用內部取代命令不會遞迴或修改文件。"
  (tf-edit-visible
    (tf-edit-stroke "C-a")
    (let ((real-this-command #'traceforge-editing--replace))
      (call-interactively #'traceforge-editing--replace))
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-lifecycle ()
  "重複啟用只安裝一次掛鉤，停用或啟用失敗後都不殘留。"
  (tf-edit-visible
    (traceforge-editing-mode 1)
    (let* ((hook #'traceforge-editing--prepare) (active (cl-count hook pre-command-hook)))
      (traceforge-editing-mode -1)
      (should-not (memq hook pre-command-hook))
      (traceforge-actions-register "Other" #'ignore '(:context editor :keys ("C-y")))
      (unwind-protect
          (progn
            (should-error (traceforge-editing-mode 1) :type 'user-error)
            (should-not (memq hook pre-command-hook))
            (should (= 1 active)))
        (traceforge-actions-unregister "Other")))))

(ert-deftest tf-edit-undo-java-punctuation ()
  "Java 模式的標點命令也只需復原一次。"
  (dolist (key (string-to-list "#{}/*;,:()"))
    (tf-edit-visible
      (java-mode)
      (tf-edit-stroke "C-a")
      (tf-edit-roundtrip (char-to-string key) (char-to-string key)))))

(ert-deftest tf-edit-undo-java-mixed ()
  "取代後輸入另一種命令，分別復原標點和整次取代。"
  (tf-edit-visible
    (java-mode)
    (tf-edit-stroke "C-a")
    (tf-edit-stroke "x (")
    (should (equal "x(" (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal "x" (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-java-indent ()
  "Java 大括號取代部分選取，一次復原也還原自動調整的縮排。"
  (tf-edit-visible
    (java-mode)
    (erase-buffer)
    (insert "class A {\n    void f() {\n                 abc\n    }\n}")
    (goto-char (point-min))
    (search-forward "abc")
    (tf-edit-select (match-beginning 0) (match-end 0))
    (tf-edit-roundtrip "}" "class A {\n    void f() {\n    }\n    }\n}")))

(ert-deftest tf-edit-undo-edge ()
  "選取前方有唯讀文字時，插入失敗也可復原。"
  (tf-edit-visible
    (with-silent-modifications (put-text-property 1 2 'read-only t))
    (tf-edit-select 2 5)
    (should-error (tf-edit-stroke "x") :type 'text-read-only)
    (unless (equal tf-edit-word (buffer-string)) (tf-edit-stroke "C-z"))
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-partial-readonly ()
  "選取中有唯讀文字時中止，不在末尾額外輸入。"
  (tf-edit-visible
    (with-silent-modifications (put-text-property 2 3 'read-only t))
    (tf-edit-stroke "C-a")
    (should-error (tf-edit-stroke "x") :type 'text-read-only)
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-java-overwrite ()
  "Java 覆寫模式下取代選取時不會再覆寫下一字。"
  (tf-edit-visible
    (java-mode)
    (overwrite-mode 1)
    (tf-edit-select 2 4)
    (tf-edit-roundtrip "(" "a(de")))

(defun tf-edit-undo-prompt (keys expected)
  "模擬刪除時提示讀取其他按鍵，KEYS 仍應輸入 EXPECTED。"
  (let (called)
    (tf-edit-stroke "C-a")
    (add-hook 'before-change-functions
              (lambda (_start _end)
                (unless called
                  (setq called t real-this-command 'ignore
                        current-prefix-arg 2 last-command-event ?y)))
              nil t)
    (tf-edit-stroke keys)
    (should called)
    (should (equal expected (buffer-string)))
    (tf-edit-stroke "C-z")
    (should (equal tf-edit-word (buffer-string)))))

(ert-deftest tf-edit-undo-prompt-key ()
  "回答提示後保留原本的輸入按鍵。"
  (tf-edit-visible (tf-edit-undo-prompt "x" "x")))

(ert-deftest tf-edit-undo-prompt-count ()
  "回答提示後仍按前置參數指定的次數輸入。"
  (tf-edit-visible (tf-edit-undo-prompt "M-3 x" "xxx")))

(ert-deftest tf-edit-undo-prompt-java ()
  "Java 標點不會被提示的回答取代。"
  (tf-edit-visible
    (java-mode)
    (tf-edit-undo-prompt ";" ";")))

(ert-deftest tf-edit-undo-prompt-refuse ()
  "拒絕編輯外部已改動的文件時只問一次，原文不變。"
  (unless (get 'file-supersession 'error-conditions) (load "userlock" nil t))
  (tf-edit-visible
    (let ((count 0))
      (tf-edit-stroke "C-a")
      (add-hook 'before-change-functions
                (lambda (_start _end)
                  (setq count (1+ count) real-this-command 'ignore
                        current-prefix-arg 2 last-command-event ?n)
                  (signal 'file-supersession '("測試用外部改動")))
                nil t)
      (should-error (tf-edit-stroke "x") :type 'file-supersession)
      (should (= 1 count))
      (should (equal tf-edit-word (buffer-string))))))

(ert-deftest tf-edit-undo-sticky ()
  "選取起點不能插入時不刪除原文或解除選取。"
  (tf-edit-visible
    (with-silent-modifications (put-text-property 1 2 'read-only t))
    (tf-edit-select 2 5)
    (should-error (tf-edit-stroke "x") :type 'text-read-only)
    (should (equal tf-edit-word (buffer-string)))
    (should (use-region-p))
    (should (equal '(2 5) (list (region-beginning) (region-end))))))

(ert-deftest tf-edit-undo-nonsticky ()
  "唯讀文字的屬性不向後延伸時，後方選取仍可取代。"
  (tf-edit-visible
    (with-silent-modifications
      (add-text-properties 1 2 '(read-only t rear-nonsticky t)))
    (tf-edit-select 2 5)
    (tf-edit-roundtrip "x" "axe")))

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
