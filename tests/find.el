;;; code-mereology-leaf: lisp/sd-leaf-find.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-find)

(defconst tf-find-open "C-f" "開啟尋找。")
(defconst tf-find-replace "C-r" "開啟取代。")
(defconst tf-find-enter "<return>" "實體輸入鍵。")
(defconst tf-find-tab "<tab>" "實體定位鍵。")
(defconst tf-find-escape "<escape>" "關閉輸入列。")
(defconst tf-find-next "<f3>" "找下一筆。")
(defconst tf-find-undo "C-z" "復原。")
(defconst tf-find-all "C-a" "全選。")
(defconst tf-find-paste "C-v" "貼上。")
(defconst tf-find-sample "Hello, Hello!" "兩筆範例。")
(defconst tf-find-hello "Hello" "範例的查詢文字。")
(defconst tf-find-start "1/2" "兩筆中的第一筆。")
(defconst tf-find-end "2/2" "兩筆中的第二筆。")
(defconst tf-find-single "1/1" "單筆結果。")
(defconst tf-find-empty "0/0" "查無結果。")
(defconst tf-find-many 4000 "超出標記上限的文件筆數。")

(defmacro tf-find (text &rest body)
  "在獨立工作台開啟內容 TEXT，提供來源文件 FILE 後執行 BODY。"
  (declare (indent 1))
  `(let* ((root (make-temp-file "tf-find " t))
          (path (expand-file-name "檔案.txt" root))
          (create-lockfiles nil)
          (kill-ring nil) (kill-ring-yank-pointer nil)
          (interprogram-cut-function nil) (interprogram-paste-function nil)
          (transient-mark-mode t) (last-command nil) (file nil)
          (original (traceforge-actions-snapshot)))
     (unwind-protect
         (progn
           (with-temp-file path (insert ,text))
           (setq file (find-file-noselect path))
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-editing-mode 1)
           (traceforge-workbench-start root file)
           (traceforge-find-mode 1)
           ,@body)
       (when (bound-and-true-p traceforge-find-mode) (traceforge-find-mode -1))
       (dolist (buffer (traceforge-workbench-tabs))
         (with-current-buffer buffer (set-buffer-modified-p nil)))
       (let ((tabs (traceforge-workbench-tabs)))
         (traceforge-workbench-stop)
         (mapc #'kill-buffer tabs))
       (traceforge-editing-mode -1)
       (traceforge-actions-restore original)
       (traceforge-actions-mode -1)
       (delete-directory root t))))

(defun tf-find-key (key)
  "依目前焦點執行按鍵 KEY。"
  (let ((this-command (key-binding (kbd key))))
    (should (commandp this-command))
    (undo-boundary)
    (call-interactively this-command)
    (setq last-command this-command)))

(defun tf-find-write (value)
  "將目前欄位內容換成 VALUE，不假造按鍵結果。"
  (deactivate-mark)
  (erase-buffer)
  (insert value)
  (undo-boundary))

(defun tf-find-select (start end)
  "選取目前文件的 START 到 END。"
  (goto-char end)
  (push-mark start t t))

(defun tf-find-region (file)
  "取得 FILE 的選取邊界。"
  (with-current-buffer file
    (when mark-active (list (region-beginning) (region-end)))))

(defun tf-find-text (file)
  "取得 FILE 的純文字。"
  (with-current-buffer file (buffer-substring-no-properties (point-min) (point-max))))

(defun tf-find-pair (from to)
  "展開取代列，在查詢與取代欄分別輸入 FROM、TO。"
  (tf-find-key tf-find-replace)
  (tf-find-write from)
  (tf-find-key tf-find-tab)
  (tf-find-write to))

(ert-deftest tf-find-actions ()
  "編輯器提供 Windows 兩組按鍵，停用移除自己的動作。"
  (tf-find tf-find-sample
    (traceforge-find-mode 1)
    (dolist (entry '(("Find" "C-f" "M-<f3>") ("Replace" "C-r")
                     ("FindNext" "<f3>" "C-l") ("FindPrevious" "S-<f3>" "C-S-l")
                     ("FindWordAtCaret" "C-<f3>") ("ToggleFindInSelection" "C-M-e")))
      (should (equal (traceforge-actions-keys (car entry)) (cdr entry))))
    (traceforge-find-mode -1)
    (should-not (assoc "Find" (traceforge-actions-catalog)))
    (should (assoc "$Undo" (traceforge-actions-catalog)))))

(ert-deftest tf-find-open-close ()
  "輸入列聚焦且不修改文件。關閉按鈕與 Escape 都回到編輯區。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (should-not (eq file (current-buffer)))
    (should (equal (buffer-string) ""))
    (should (equal (traceforge-find--status) ""))
    (let ((field (current-buffer)))
      (tf-find-key tf-find-escape)
      (should-not (get-buffer-window field)))
    (should (eq file (current-buffer)))
    (tf-find-key tf-find-open)
    (traceforge-find-close)
    (should (eq file (current-buffer)))
    (should-not (buffer-modified-p))))

(ert-deftest tf-find-navigate ()
  "同方向第二次越界才循環，關閉保留選取，F3 在文件繼續。"
  (tf-find tf-find-sample
    (let ((before (overlays-at 8)) added)
      (tf-find-key tf-find-open)
      (tf-find-write tf-find-hello)
      (let ((field (current-buffer)))
        (should (equal (traceforge-find--status) tf-find-start))
        (should (equal (tf-find-region file) '(1 6)))
        (setq added (seq-difference (with-current-buffer file (overlays-at 8)) before))
        (should (seq-some (lambda (ov) (and (= (overlay-start ov) 8) (= (overlay-end ov) 13)
                                            (overlay-get ov 'face))) added))
        (tf-find-key tf-find-enter)
        (should (eq (current-buffer) field))
        (should (equal (traceforge-find--status) tf-find-end))
        (should (equal (tf-find-region file) '(8 13)))
        (tf-find-key tf-find-enter)
        (should (string-match-p "F3" (traceforge-find--status)))
        (should (equal (tf-find-region file) '(8 13)))
        (tf-find-key tf-find-next)
        (should (equal (traceforge-find--status) tf-find-start))
        (tf-find-key tf-find-escape)
        (should (eq file (current-buffer)))
        (should-not (seq-some #'overlay-buffer added))
        (should (equal (tf-find-region file) '(1 6)))
        (tf-find-key tf-find-next)
        (should (equal (tf-find-region file) '(8 13)))
        (should (eq (current-buffer) file))))))

(ert-deftest tf-find-previous ()
  "Shift+Enter 和 Shift+F3 往前，不能在欄位插入新行。"
  (tf-find tf-find-sample
    (goto-char 7)
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (should (equal (traceforge-find--status) tf-find-end))
    (tf-find-key "S-<return>")
    (should (equal (traceforge-find--status) tf-find-start))
    (tf-find-key "S-<f3>")
    (should (equal (tf-find-region file) '(1 6)))
    (tf-find-key "C-S-l")
    (should (equal (traceforge-find--status) tf-find-end))
    (should (equal (buffer-string) tf-find-hello))))

(ert-deftest tf-find-current-map ()
  "改綁巡覽鍵後，查詢欄使用新鍵。"
  (tf-find tf-find-sample
    (traceforge-actions-copy "找")
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (traceforge-actions-bind "FindNext" '("C-k C-j"))
    (tf-find-key "C-k C-j")
    (should (equal (traceforge-find--status) tf-find-end))
    (should-not (eq (key-binding (kbd tf-find-next)) (key-binding (kbd "C-k C-j"))))))

(ert-deftest tf-find-word-at-caret ()
  "以游標下的字為查詢，跳至下一個完整符合處。"
  (tf-find "red red_x red"
    (goto-char 2)
    (tf-find-key "C-<f3>")
    (should (eq (current-buffer) file))
    (should (equal (tf-find-region file) '(11 14)))))

(ert-deftest tf-find-not-found ()
  "無結果或清空查詢後回到原游標，不修改原文。"
  (tf-find "繁體中文與中文"
    (goto-char 5)
    (tf-find-key tf-find-open)
    (tf-find-write "中文")
    (should (equal (traceforge-find--status) tf-find-end))
    (tf-find-write "找不到")
    (should (equal (traceforge-find--status) tf-find-empty))
    (should-not (tf-find-region file))
    (erase-buffer)
    (should (equal (traceforge-find--status) ""))
    (tf-find-key tf-find-escape)
    (should (= (point) 5))
    (should-not (buffer-modified-p))))

(ert-deftest tf-find-options ()
  "切換大小寫與完整單字，底線、數字和字母不能當字界。"
  (tf-find "foo Foo fool foo_bar foo7"
    (tf-find-key tf-find-open)
    (tf-find-write "foo")
    (should (equal (traceforge-find--status) "1/5"))
    (traceforge-find-toggle-case)
    (should (equal (traceforge-find--status) "1/4"))
    (traceforge-find-toggle-word)
    (should (equal (traceforge-find--status) tf-find-single))
    (traceforge-find-toggle-case)
    (should (equal (traceforge-find--status) tf-find-start))))

(ert-deftest tf-find-selection ()
  "單行選取預填，選取範圍隨取代伸縮，不影響範圍外的字。"
  (tf-find "甲甲甲"
    (tf-find-select 1 3)
    (tf-find-key tf-find-replace)
    (should (equal (buffer-string) "甲甲"))
    (should (use-region-p))
    (tf-find-key "C-M-e")
    (tf-find-write "甲")
    (should (equal (traceforge-find--status) tf-find-start))
    (tf-find-key tf-find-tab)
    (tf-find-write "甲乙")
    (tf-find-key tf-find-enter)
    (should (equal (tf-find-text file) "甲乙甲甲"))
    (should (equal (tf-find-region file) '(3 4)))
    (should (equal (traceforge-find--status) tf-find-end))
    (tf-find-key "<backtab>")
    (should (equal (buffer-string) "甲"))))

(ert-deftest tf-find-multiline-scope ()
  "多行選取限制範圍，取消後恢復全文搜尋。"
  (tf-find "a\na\na"
    (tf-find-select 3 6)
    (tf-find-key tf-find-open)
    (tf-find-write "a")
    (should (equal (traceforge-find--status) tf-find-start))
    (traceforge-find-toggle-scope)
    (should (string-suffix-p "/3" (traceforge-find--status)))))

(ert-deftest tf-find-edit-field ()
  "欄位復原、剪貼與行命令均不修改文件。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (tf-find-key tf-find-all)
    (tf-find-key "C-x")
    (should (equal (buffer-string) ""))
    (tf-find-key tf-find-undo)
    (should (equal (buffer-string) tf-find-hello))
    (tf-find-key "C-S-z")
    (should (equal (buffer-string) ""))
    (kill-new "一行\r\n")
    (tf-find-key tf-find-paste)
    (should (equal (buffer-string) "一行"))
    (tf-find-key tf-find-all)
    (kill-new "甲\n乙")
    (should-error (tf-find-key tf-find-paste) :type 'user-error)
    (dolist (key '("C-d" "C-M-<return>" "C-S-j" "C-/"))
      (tf-find-key key))
    (should (equal (buffer-string) "一行"))
    (should-not (buffer-modified-p file))))

(ert-deftest tf-find-expand ()
  "展開與收合保留目前輸入，Tab 切換焦點。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (let ((field (current-buffer)))
      (tf-find-key tf-find-replace)
      (should (eq (current-buffer) field))
      (should (equal (buffer-string) tf-find-hello))
      (tf-find-key tf-find-tab)
      (should-not (eq (current-buffer) field))
      (tf-find-write "OK")
      (traceforge-find-toggle-replace)
      (should (eq (current-buffer) field))
      (traceforge-find-toggle-replace)
      (tf-find-key tf-find-tab)
      (should (equal (buffer-string) "OK")))))

(ert-deftest tf-find-literal ()
  "逐字取代不應解讀反斜線、改變大小寫或自動儲存。"
  (tf-find "ABC abc"
    (tf-find-pair "abc" "hello\\1")
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "hello\\1 hello\\1"))
    (should (buffer-modified-p file))
    (with-temp-buffer
      (insert-file-contents path)
      (should (equal (buffer-string) "ABC abc")))
    (tf-find-key tf-find-escape)
    (tf-find-key tf-find-undo)
    (should (equal (buffer-string) "ABC abc"))))

(ert-deftest tf-find-exclude ()
  "單次取代保留先前排除的項目，全部取代略過它。"
  (tf-find "A A A A"
    (tf-find-pair "A" "bb")
    (traceforge-find-exclude)
    (should (equal (tf-find-region file) '(3 4)))
    (traceforge-find-replace-one)
    (should (equal (tf-find-text file) "A bb A A"))
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "A bb bb bb"))
    (tf-find-key tf-find-escape)
    (tf-find-key tf-find-undo)
    (should (equal (buffer-string) "A bb A A"))))

(ert-deftest tf-find-regexp ()
  "支援 Emacs 群組引用，錯誤的查詢或取代不可改檔。"
  (tf-find "A1 B2"
    (tf-find-pair "[" "不寫入")
    (traceforge-find-toggle-regexp)
    (should (string-match-p "regexp" (traceforge-find--status)))
    (should-error (traceforge-find-replace-all) :type 'user-error)
    (tf-find-key tf-find-tab)
    (tf-find-write "\\([A-Z]\\)\\([0-9]\\)")
    (tf-find-key tf-find-tab)
    (tf-find-write "\\,(error \"不可執行\")")
    (should-error (traceforge-find-replace-all) :type 'user-error)
    (should-not (buffer-modified-p file))
    (tf-find-write "\\2\\1")
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "1A 2B"))))

(ert-deftest tf-find-zero-width ()
  "行首與檔尾的空符合都能結束，每個行首只插入一次。"
  (tf-find "one\ntwo"
    (tf-find-pair "^" "> ")
    (traceforge-find-toggle-regexp)
    (should (equal (traceforge-find--status) tf-find-start))
    (tf-find-key tf-find-next)
    (should (equal (traceforge-find--status) tf-find-end))
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "> one\n> two"))
    (tf-find-key tf-find-tab)
    (tf-find-write "$")
    (should (string-suffix-p "/2" (traceforge-find--status)))
    (tf-find-write "x*")
    (should (string-suffix-p "/12" (traceforge-find--status)))))

(ert-deftest tf-find-read-only ()
  "唯讀檔能巡覽，禁止取代。"
  (tf-find tf-find-sample
    (setq buffer-read-only t)
    (tf-find-pair tf-find-hello "A")
    (tf-find-key tf-find-next)
    (should (equal (tf-find-region file) '(8 13)))
    (should-error (traceforge-find-replace-one) :type 'user-error)
    (should-error (traceforge-find-replace-all) :type 'user-error)
    (should-not (buffer-modified-p file))))

(ert-deftest tf-find-stale ()
  "原文從外部變動，不得以舊位置覆寫。"
  (tf-find "abc"
    (tf-find-pair "abc" "")
    (with-current-buffer file (goto-char 2) (insert "Z"))
    (should-error (traceforge-find-replace-one) :type 'user-error)
    (should (equal (tf-find-text file) "aZbc"))
    (with-current-buffer file (insert "abc"))
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "aZbc"))))

(ert-deftest tf-find-rollback ()
  "整批套用中途遭拒或中斷，不能留下部分改動。"
  (dolist (reason '(error quit))
    (tf-find tf-find-sample
      (tf-find-pair tf-find-hello "A")
      (let ((count 0) caught)
        (with-current-buffer file
          (add-hook 'before-change-functions
                    (lambda (&rest _) (when (= (cl-incf count) 2) (signal reason nil))) nil t))
        (condition-case nil
            (traceforge-find-replace-all)
          ((error quit) (setq caught t)))
        (should caught)
        (should (>= count 2))
        (should (equal (tf-find-text file) tf-find-sample))
        (should-not (buffer-modified-p file))))))

(ert-deftest tf-find-large ()
  "全文取代超過標記上限的項目，不能再搜尋新插入的字。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-pair "a" "aa")
    (should (< (length (with-current-buffer file (overlays-in 1 (point-max)))) tf-find-many))
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) (make-string (* 2 tf-find-many) ?a)))
    (tf-find-key tf-find-escape)
    (tf-find-key tf-find-undo)
    (should (equal (buffer-string) (make-string tf-find-many ?a)))))

(ert-deftest tf-find-count-completes ()
  "背景計數在限時內完成並釋放計時器。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-key tf-find-open)
    (tf-find-write "a")
    (let ((limit (+ (float-time) 4)))
      (while (and (< (float-time) limit) (string-match-p "…" (traceforge-find--status)))
        (sit-for 0.03)))
    (should (equal (traceforge-find--status) (format "1/%s" tf-find-many)))
    (should-not traceforge-find--timer)))

(ert-deftest tf-find-reset-exclusion ()
  "改查詢或由外部修改文件，兩者都會清除排除項目。"
  (dolist (external '(nil t))
    (tf-find "1 1"
      (tf-find-pair "1" "2")
      (traceforge-find-exclude)
      (if external
          (with-current-buffer file (goto-char (point-max)) (insert "!"))
        (tf-find-key tf-find-tab)
        (tf-find-write "3")
        (tf-find-write "1"))
      (traceforge-find-replace-all)
      (should (equal (tf-find-text file) (if external "2 2!" "2 2"))))))

(ert-deftest tf-find-change-query ()
  "尚未完成計數時換查詢，舊計數不會覆寫新結果。"
  (tf-find (concat (make-string tf-find-many ?a) "b")
    (tf-find-key tf-find-open)
    (tf-find-write "a")
    (should (string-match-p "…" (traceforge-find--status)))
    (tf-find-write "b")
    (sit-for 0.2)
    (should (equal (traceforge-find--status) tf-find-single))
    (should (equal (tf-find-region file) (list (1+ tf-find-many) (+ 2 tf-find-many))))
    (tf-find-write "a")
    (tf-find-key tf-find-escape)
    (sit-for 0.1)
    (should (eq file (current-buffer)))
    (should-not traceforge-find--timer)))

(ert-deftest tf-find-tabs ()
  "文件切換保留查詢，清除原範圍，關閉最後分頁後結束。"
  (tf-find tf-find-sample
    (tf-find-select 1 6)
    (tf-find-key tf-find-open)
    (traceforge-find-toggle-scope)
    (let ((second (expand-file-name "第二份.txt" root))
          (query (current-buffer)))
      (with-temp-file second (insert "Hello Hello Hello"))
      (traceforge-workbench-open second)
      (should (get-buffer-window query))
      (should (equal (traceforge-find--status) "1/3"))
      (should (equal (tf-find-text query) tf-find-hello))
      (traceforge-workbench-close)
      (should (string-suffix-p "/2" (traceforge-find--status)))
      (traceforge-workbench-close)
      (should-not (get-buffer-window query))
      (should-not traceforge-find--timer))))

(ert-deftest tf-find-next-after-edit ()
  "焦點回文件後，巡覽依目前游標，Escape 仍可收合。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (let ((query (current-buffer)))
      (traceforge-workbench-focus)
      (deactivate-mark)
      (goto-char 7)
      (tf-find-key tf-find-next)
      (should (equal (tf-find-region file) '(8 13)))
      (tf-find-key tf-find-escape)
      (should-not (get-buffer-window query)))))

(ert-deftest tf-find-disable ()
  "停用時清除欄位、計數與按鍵。重新啟動不重複註冊。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (let ((field (current-buffer)))
      (traceforge-find-mode -1)
      (should-not (get-buffer-window field))
      (should-not traceforge-find--timer)
      (should (eq file (current-buffer)))
      (traceforge-find-mode 1)
      (should (= 1 (cl-count "Find" (traceforge-actions-catalog) :key #'car :test #'equal))))))

(defun tf-find-view ()
  "取得目前欄位實際附加的控制項，不含欄位文字。"
  (let ((overlays (overlays-in (point-min) (point-max))))
    (mapconcat (lambda (ov) (concat (overlay-get ov 'before-string)
                                    (overlay-get ov 'after-string)))
               overlays)))

(defun tf-find-button (label &optional disabled)
  "取出提示為 LABEL 的滑鼠動作，DISABLED 非空時要求不可按。"
  (let* ((row (tf-find-view))
         (pos (cl-loop for i below (length row)
                       when (equal (get-text-property i 'help-echo row) label) return i))
         (map (and pos (get-text-property pos 'keymap row)))
         (command (and map (lookup-key map [mouse-1]))))
    (should pos)
    (if disabled (should-not command) (should (commandp command)))
    command))

(defconst tf-find-clear "Clear" "清空按鈕提示。")
(defconst tf-find-expand-button "Toggle Replace" "取代列開關提示。")
(defconst tf-find-close "Close" "關閉按鈕提示。")
(defconst tf-find-previous-button "Previous" "上一筆提示。")
(defconst tf-find-next-button "Next" "下一筆提示。")
(defconst tf-find-replace-buttons '("Replace" "Replace All") "取代按鈕提示。")
(defconst tf-find-exclude-button "Exclude" "排除按鈕提示。")

(ert-deftest tf-find-ui-empty ()
  "空欄位有查詢提示與展開按鈕，沒有選取不能限制範圍。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (should (string-search "Search" (tf-find-view)))
    (tf-find-button "In Selection" t)
    (call-interactively (tf-find-button tf-find-expand-button))
    (tf-find-key tf-find-tab)
    (should (string-search "Replace" (tf-find-view)))
    (tf-find-key tf-find-tab)
    (call-interactively (tf-find-button tf-find-close))
    (should (eq file (current-buffer)))))

(ert-deftest tf-find-ui-controls ()
  "從實際控制項取得命令，按鈕會更新狀態並保留欄位焦點。"
  (tf-find "foo Foo"
    (tf-find-key tf-find-open)
    (tf-find-write "foo")
    (let ((query (current-buffer)))
      (should (string-search tf-find-start (tf-find-view)))
      (call-interactively (tf-find-button tf-find-next-button))
      (should (string-search tf-find-end (tf-find-view)))
      (call-interactively (tf-find-button tf-find-previous-button))
      (should (string-search tf-find-start (tf-find-view)))
      (call-interactively (tf-find-button "Match Case"))
      (should (eq (current-buffer) query))
      (should (string-search tf-find-single (tf-find-view)))
      (tf-find-button "Words")
      (tf-find-button "Emacs regexp")
      (call-interactively (tf-find-button tf-find-clear))
      (should (equal (buffer-string) "")))))

(ert-deftest tf-find-ui-long ()
  "長查詢保留控制項，複製內容沒有按鈕、狀態或省略號。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (let ((long (make-string 400 ?查)))
      (tf-find-write long)
      (redisplay t)
      (should (zerop (window-hscroll)))
      (should (<= (car (window-text-pixel-size nil nil nil t)) (window-body-width nil t)))
      (should (string-search tf-find-empty (tf-find-view)))
      (tf-find-button tf-find-previous-button t)
      (tf-find-button tf-find-next-button t)
      (tf-find-button tf-find-close)
      (tf-find-key tf-find-all)
      (tf-find-key "C-c")
      (should (equal (current-kill 0) long)))))

(ert-deftest tf-find-ui-count ()
  "背景計數完成後主動更新顯示。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-key tf-find-open)
    (tf-find-write "a")
    (should (string-search "…" (tf-find-view)))
    (let ((limit (+ (float-time) 4)))
      (while (and traceforge-find--timer (< (float-time) limit)) (sit-for 0.03)))
    (should (string-search (format "1/%s" tf-find-many) (tf-find-view)))))

(ert-deftest tf-find-ui-replace ()
  "唯一項目排除後立即出現刪除線和取消排除入口。"
  (tf-find "Only"
    (tf-find-pair "Only" "OK")
    (mapc #'tf-find-button tf-find-replace-buttons)
    (call-interactively (tf-find-button tf-find-exclude-button))
    (should (with-current-buffer file
              (seq-some (lambda (ov) (equal (overlay-get ov 'face) '(:strike-through t)))
                        (overlays-at 1))))
    (call-interactively (tf-find-button "Include"))
    (let ((commands (mapcar #'tf-find-button tf-find-replace-buttons)))
      (call-interactively (car commands)))
    (should (equal (tf-find-text file) "OK"))))

(ert-deftest tf-find-ui-read-only ()
  "唯讀檔的取代按鈕不可按。"
  (tf-find tf-find-sample
    (setq buffer-read-only t)
    (tf-find-pair tf-find-hello "x")
    (dolist (label tf-find-replace-buttons)
      (tf-find-button label t))))

(defconst tf-find-scope-lines "foo\nfoo\nfoo" "範圍切換用的文件。")
(defconst tf-find-scope-key "C-M-e" "切換搜尋範圍。")
(defconst tf-find-prev-key "S-<f3>" "往前找的按鍵。")

(defun tf-find-wait ()
  "等候實際排程完成，避免視窗事件提前結束等待。"
  (let ((deadline (+ (float-time) 4)))
    (while (and traceforge-find--timer (< (float-time) deadline))
      (accept-process-output nil 0.025)))
  (should-not traceforge-find--timer))

(ert-deftest tf-find-review-background ()
  "編輯後即使無查詢或格式錯誤，背景工作不得改變游標、選取、捲動位置。"
  (dolist (query '("" "[" "abc"))
    (tf-find (concat (make-string 90 ?\n) "start")
      (tf-find-key tf-find-open)
      (tf-find-write query)
      (traceforge-find-toggle-regexp)
      (let ((field (selected-window)))
        (traceforge-workbench-focus)
        (goto-char (point-max))
        (insert "abc")
        (tf-find-select 96 99)
        (recenter)
        (redisplay t)
        (let ((top (window-start)) (editor (selected-window)))
          (when (equal query "abc") (select-window field))
          (tf-find-wait)
          (should (= (window-point editor) 99))
          (should (equal (tf-find-region file) '(96 99)))
          (should (= (window-start editor) top)))))))

(ert-deftest tf-find-review-edit-anchor ()
  "編輯後的目前項目以現在游標為準，不得取代開啟時附近的項目。"
  (tf-find tf-find-scope-lines
    (tf-find-pair "foo" "Z")
    (traceforge-workbench-focus)
    (deactivate-mark)
    (goto-char 8)
    (insert "x")
    (tf-find-wait)
    (should (equal (traceforge-find--status) "3/3"))
    (traceforge-find-replace-one)
    (should (equal (tf-find-text file) "foo\nfoox\nZ"))))

(ert-deftest tf-find-review-during-count ()
  "尚在計數時移動選取，計數完成也不拉回原處。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-key tf-find-open)
    (tf-find-write "a")
    (traceforge-workbench-focus)
    (tf-find-select 25 30)
    (tf-find-wait)
    (should (equal (tf-find-region file) '(25 30)))
    (should (= (point) 30))))

(ert-deftest tf-find-review-select-again ()
  "尋找欄開啟後重新選多行再取代，不得誤改第一行。"
  (tf-find tf-find-scope-lines
    (tf-find-pair "foo" "Z")
    (traceforge-workbench-focus)
    (tf-find-select 5 12)
    (tf-find-key tf-find-replace)
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "foo\nZ\nZ"))))

(ert-deftest tf-find-review-new-scope ()
  "手選的新範圍取代先前限制，搜尋本身選取結果不縮小範圍。"
  (tf-find tf-find-scope-lines
    (tf-find-select 1 8)
    (tf-find-pair "foo" "bar")
    (traceforge-workbench-focus)
    (tf-find-select 5 12)
    (tf-find-key tf-find-scope-key)
    (should (equal (traceforge-find--status) tf-find-start))
    (tf-find-key tf-find-replace)
    (traceforge-find-replace-all)
    (should (equal (tf-find-text file) "foo\nbar\nbar"))))

(ert-deftest tf-find-review-prefill ()
  "重新選取另一個單字後開啟尋找即更新查詢。"
  (tf-find "aa bb"
    (tf-find-key tf-find-open)
    (tf-find-write "aa")
    (traceforge-workbench-focus)
    (tf-find-select 4 6)
    (tf-find-key tf-find-open)
    (should (equal (buffer-string) "bb"))))

(ert-deftest tf-find-review-zero-replace ()
  "在兩個行尾各插入一次，第三次不得再寫入，巡覽仍可循環。"
  (tf-find "one\ntwo"
    (tf-find-pair "$" ";")
    (traceforge-find-toggle-regexp)
    (tf-find-key tf-find-enter)
    (should (equal (traceforge-find--status) tf-find-end))
    (tf-find-key tf-find-enter)
    (should-error (tf-find-key tf-find-enter) :type 'user-error)
    (should (equal (tf-find-text file) "one;\ntwo;"))
    (tf-find-button "Replace All")
    (tf-find-key tf-find-tab)
    (tf-find-button tf-find-next-button)
    (tf-find-key tf-find-next)
    (should (string-match-p "F3" (traceforge-find--status)))
    (tf-find-key tf-find-next)
    (should (equal (traceforge-find--status) tf-find-start)))
  (tf-find "aaa"
    (tf-find-pair "a" "b")
    (dotimes (_ 3) (tf-find-key tf-find-enter))
    (should (equal (tf-find-text file) "bbb"))))

(ert-deftest tf-find-review-zero-navigation ()
  "在編輯器依序巡覽零長結果，收合後沿用位置，編輯後不得誤跳。"
  (dolist (pattern '("^" "x*"))
    (tf-find "a\nb\nc"
      (tf-find-key tf-find-open)
      (tf-find-write pattern)
      (traceforge-find-toggle-regexp)
      (traceforge-workbench-focus)
      (tf-find-key tf-find-next)
      (let ((second (if (equal pattern "^") 3 2)))
        (should (= (point) second))
        (tf-find-key tf-find-escape)
        (tf-find-key tf-find-prev-key)
        (should (= (point) 1))
        (tf-find-key tf-find-next)
        (should (= (point) second))
        (goto-char 1)
        (insert "Z")
        (deactivate-mark)
        (goto-char second)
        (tf-find-key tf-find-next)
        (should (= (point) (if (equal pattern "^") 4 second)))))))

(defun tf-find-fault (stage reason)
  "在 STAGE 的搜尋注入 REASON，實測延遲批次未阻止 Ctrl+G。"
  (tf-find (concat "a" (make-string tf-find-many ?a) "z")
    (tf-find-key tf-find-open)
    (unless (eq stage 'first) (tf-find-write "a"))
    (let (blocked)
      (cl-letf (((symbol-function 'traceforge-find--batch)
                 (lambda (&rest _)
                   (setq blocked inhibit-quit)
                   (signal reason '("計數錯誤")))))
        (pcase stage
          ('first (tf-find-write "aa"))
          ('timer (tf-find-wait))
          ('navigate (tf-find-key tf-find-next))))
      (should-not blocked))
    (should traceforge-find--problem)
    (should (zerop (length traceforge-find--hits)))
    (should-not traceforge-find--timer)
    (should (memq #'traceforge-find--changed after-change-functions))
    (tf-find-write "z")
    (should (equal (traceforge-find--status) tf-find-single))))

(ert-deftest tf-find-review-errors ()
  "初次輸入、背景及巡覽的執行錯誤與中斷不會使後續輸入失效。"
  (dolist (stage '(first timer navigate))
    (dolist (reason '(error quit))
      (tf-find-fault stage reason))))

(defconst tf-find-late 1000 "計數超出首批後的起點。")
(defconst tf-find-late-status "1000/4000" "後段符合項目的計數。")

(defun tf-find-late-text (middle)
  "建立第 1000 字起為 MIDDLE 的文件預期值。"
  (concat (make-string 999 ?a) middle (make-string (if (string-prefix-p "x" middle) 3000 2999) ?a)))

(ert-deftest tf-find-late-repeat ()
  "連按取代不得跳回檔首，計數完成後才可繼續取代或循環。"
  (tf-find (make-string tf-find-many ?a)
    (goto-char tf-find-late)
    (tf-find-pair "a" "b")
    (tf-find-wait)
    (should (equal (traceforge-find--status) tf-find-late-status))
    (tf-find-key tf-find-enter)
    (should traceforge-find--timer)
    (should-not traceforge-find--index)
    (should (= (window-point (traceforge-workbench-editor-window)) 1001))
    (should-not (tf-find-region file))
    (should-error (tf-find-key tf-find-enter) :type 'user-error)
    (should (equal (tf-find-text file) (tf-find-late-text "ba")))
    (tf-find-wait)
    (should (equal (traceforge-find--status) "1000/3999"))
    (should (equal (tf-find-region file) '(1001 1002)))
    (tf-find-key tf-find-enter)
    (should (equal (tf-find-text file) (tf-find-late-text "bb"))))
  (tf-find (make-string tf-find-many ?a)
    (goto-char (point-max))
    (tf-find-pair "a" "b")
    (should traceforge-find--timer)
    (should-not traceforge-find--index)
    (should (= (window-point (traceforge-workbench-editor-window)) 4001))
    (tf-find-wait)
    (should (equal (traceforge-find--status) "1/4000"))))

(ert-deftest tf-find-late-edit ()
  "在文件後段編輯，背景首批尚未到游標時禁止取代，完成後以游標為準。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-pair "a" "b")
    (tf-find-wait)
    (traceforge-workbench-focus)
    (deactivate-mark)
    (goto-char tf-find-late)
    (insert "x")
    (should (= (point) 1001))
    ;; 直接觸發已排程的重算，確保斷言落在第一批與第二批之間。
    (traceforge-find--refresh nil t)
    (should traceforge-find--timer)
    (should-not traceforge-find--index)
    (should (= (point) 1001))
    (should-error (traceforge-find-replace-one) :type 'user-error)
    (should (equal (tf-find-text file) (tf-find-late-text "xa")))
    (tf-find-wait)
    (should (equal (traceforge-find--status) tf-find-late-status))
    (should (= (point) 1001))
    (traceforge-find-replace-one)
    (should (equal (tf-find-text file) (tf-find-late-text "xb")))))

(defconst tf-find-reload-text "aa" "重新載入前的兩筆符合。")
(defconst tf-find-reload-query "a" "重新載入前後要搜尋的字元。")

(defun tf-find-reload-setup ()
  "在兩筆符合的文件開啟尋找並回到編輯區。"
  (tf-find-key tf-find-open)
  (tf-find-write tf-find-reload-query)
  (should (equal (traceforge-find--status) tf-find-start))
  (traceforge-workbench-focus))

(defun tf-find-reload-edit ()
  "只保留一個文件監聽，新增字元後須出現第三筆。"
  (tf-find-wait)
  (should (= 1 (cl-count #'traceforge-find--file-changed after-change-functions)))
  (should traceforge-find--active)
  (insert tf-find-reload-query)
  (tf-find-wait)
  (should (string-suffix-p "/3" (traceforge-find--status)))
  (should (= 3 (length traceforge-find--hits))))

(ert-deftest tf-find-reload-count ()
  "重新讀檔或切換模式後，計數仍會隨編輯更新。"
  (dolist (kind '(reload preserve mode))
    (tf-find tf-find-reload-text
      (tf-find-reload-setup)
      (pcase kind
        ('reload (revert-buffer t t))
        ('preserve (revert-buffer t t t))
        ('mode (emacs-lisp-mode)))
      (tf-find-reload-edit))))

(ert-deftest tf-find-reload-point ()
  "重載後以目前游標決定項目，不選取文字或移動文件游標。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (traceforge-workbench-focus)
    (should mark-active)
    (let ((before (point)))
      (revert-buffer t t)
      (tf-find-wait)
      (should (eq file (current-buffer)))
      (should (= before (point)))
      (should-not mark-active)
      (should (equal (traceforge-find--status) tf-find-end)))))

(ert-deftest tf-find-reload-query ()
  "焦點留在查詢欄，磁碟內容改變後更新計數。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-hello)
    (let ((query (current-buffer)) (window (selected-window)))
      (with-temp-file path (insert tf-find-hello))
      (with-current-buffer file (revert-buffer t t))
      (tf-find-wait)
      (should (eq query (current-buffer)))
      (should (eq window (selected-window)))
      (should (equal (tf-find-text query) tf-find-hello))
      (should (equal (traceforge-find--status) tf-find-single)))))

(ert-deftest tf-find-reload-replace ()
  "保留取代欄、焦點與選項，清除舊範圍、排除及標記。"
  (tf-find tf-find-sample
    (tf-find-select 1 6)
    (tf-find-pair tf-find-hello tf-find-reload-query)
    (traceforge-find-toggle-scope)
    (traceforge-find-toggle-case)
    (traceforge-find-toggle-word)
    (traceforge-find-toggle-regexp)
    (traceforge-find-exclude)
    (should traceforge-find--excluded)
    (should traceforge-find--scope)
    (let ((old traceforge-find--marks) (field (current-buffer)))
      (should old)
      (should (eq field traceforge-find--replacement))
      (with-current-buffer file (revert-buffer t t))
      (tf-find-wait)
      (should (eq field (current-buffer)))
      (should (equal (tf-find-text field) tf-find-reload-query))
      (should (equal (tf-find-text traceforge-find--query) tf-find-hello))
      (should (and traceforge-find--case traceforge-find--word traceforge-find--regexp))
      (should-not traceforge-find--selection)
      (should-not traceforge-find--scope)
      (should-not traceforge-find--excluded)
      (should-not (cl-some #'overlay-buffer old))
      (should (= 2 (length traceforge-find--hits))))))

(ert-deftest tf-find-reload-save-as ()
  "另存為不同副檔名，主模式切換後繼續監聽。"
  (tf-find tf-find-reload-text
    (tf-find-reload-setup)
    (write-file (expand-file-name "after.el" root))
    (should (derived-mode-p 'emacs-lisp-mode))
    (tf-find-reload-edit)))

(ert-deftest tf-find-reload-close ()
  "重載後關閉最後分頁，取消未完成的計數並清除標記。"
  (tf-find (make-string tf-find-many ?a)
    (tf-find-key tf-find-open)
    (tf-find-write tf-find-reload-query)
    (with-current-buffer file (revert-buffer t t))
    (should traceforge-find--timer)
    (let ((marks traceforge-find--marks))
      (should marks)
      (traceforge-workbench-close)
      (should-not traceforge-find--timer)
      (should-not traceforge-find--file)
      (should-not (cl-some #'overlay-buffer marks))
      (should-not (buffer-live-p file)))))

(defun tf-find-unmanaged-clean (buffer)
  "非工作台的 BUFFER 不可收到其他文件的監聽與標記。"
  (with-current-buffer buffer
    (should-not traceforge-find--active)
    (should (= (point) (point-max)))
    (should-not (memq #'traceforge-find--file-changed after-change-functions))
    (should-not (memq buffer (mapcar #'overlay-buffer traceforge-find--marks)))))

(ert-deftest tf-find-reload-native-switch ()
  "原生切換後在背景重讀，回到分頁時只監聽正確文件。"
  (tf-find tf-find-reload-text
    (tf-find-reload-setup)
    (let ((other (generate-new-buffer " tf-unmanaged")))
      (unwind-protect
          (progn
            (switch-to-buffer other)
            (insert tf-find-reload-text)
            (with-temp-file path (insert "a a"))
            (with-current-buffer file (revert-buffer t t))
            (tf-find-wait)
            (should (eq (window-buffer (traceforge-workbench-editor-window)) other))
            (tf-find-unmanaged-clean other)
            (traceforge-workbench-open path)
            (should (eq file (current-buffer)))
            (should (= 2 (length traceforge-find--hits)))
            (tf-find-reload-edit)
            (traceforge-find-close)
            (tf-find-unmanaged-clean other))
        (kill-buffer other)))))

(ert-deftest tf-find-select-auto ()
  "自動全選後按 End，再輸入會追加文字。"
  (tf-find tf-find-sample
    (tf-find-select 1 (1+ (length tf-find-hello)))
    (tf-find-key tf-find-open)
    (should (equal tf-find-hello (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-find-hello "x") (buffer-string)))))

(ert-deftest tf-find-select-manual ()
  "查詢欄 Ctrl+A 後可按 End 追加文字。"
  (tf-find tf-find-sample
    (tf-find-select 1 (1+ (length tf-find-hello)))
    (tf-find-key tf-find-open)
    (should (equal tf-find-hello (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (kbd "<end> C-a <end> x"))
    (should (equal (concat tf-find-hello "x") (buffer-string)))))

(ert-deftest tf-find-select-switch ()
  "自動全選後切回工作台，接著輸入可直接取代查詢。"
  (tf-find tf-find-sample
    (tf-find-select 1 (1+ (length tf-find-hello)))
    (tf-find-key tf-find-open)
    (should (equal tf-find-hello (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (vector (list 'switch-frame (selected-frame))))
    (should (use-region-p))
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-find-select-other ()
  "切換到另一個頂層視窗不搶回焦點，返回後直接取代原查詢。"
  (tf-find tf-find-sample
    (tf-find-select 1 (1+ (length tf-find-hello)))
    (tf-find-key tf-find-open)
    (let* ((home (selected-frame)) (query (current-buffer)) (other (make-frame)))
      (unwind-protect
          (progn
            (select-frame home)
            (should (use-region-p))
            (execute-kbd-macro (vector (list 'switch-frame other)))
            (should (eq other (selected-frame)))
            (should (with-current-buffer query (use-region-p)))
            (execute-kbd-macro (vector (list 'switch-frame home)))
            (should (eq home (selected-frame)))
            (should (eq query (current-buffer)))
            (execute-kbd-macro "x")
            (should (equal "x" (buffer-string))))
        (delete-frame other t)))))

(ert-deftest tf-find-select-empty ()
  "沒有反白時仍能切換視窗。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (let ((home (selected-frame)) (other (make-frame)))
      (unwind-protect
          (progn
            (select-frame home)
            (should-not (use-region-p))
            (execute-kbd-macro (vector (list 'switch-frame other)))
            (should (eq other (selected-frame)))
            (execute-kbd-macro (vector (list 'switch-frame home)))
            (should (eq home (selected-frame))))
        (delete-frame other t)))))

(defun tf-find-hit-close ()
  "尋找第一個 Hello，關閉尋找列並確認選取。"
  (tf-find-key tf-find-open)
  (tf-find-write tf-find-hello)
  (tf-find-key tf-find-escape)
  (should (use-region-p))
  (should (equal '(1 6) (tf-find-region (current-buffer)))))

(ert-deftest tf-find-hit-end ()
  "關閉尋找後按 End，輸入會接在行尾。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-find-sample "x") (tf-find-text file)))))

(ert-deftest tf-find-hit-next ()
  "關閉尋找後按 F3 選取下一筆，按 End 再輸入會保留原文。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (tf-find-key tf-find-next)
    (should (equal '(8 13) (tf-find-region file)))
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-find-sample "x") (tf-find-text file)))))

(ert-deftest tf-find-field-edges ()
  "尋找欄全選後可按左右鍵分別在開頭與結尾輸入。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (execute-kbd-macro "ab")
    (execute-kbd-macro (kbd tf-find-all))
    (execute-kbd-macro [left ?x])
    (should (equal "xab" (buffer-string)))
    (should (= 2 (point)))
    (execute-kbd-macro (kbd tf-find-all))
    (execute-kbd-macro [right ?y])
    (should (equal "xaby" (buffer-string)))
    (should (= 5 (point)))
    (should (equal tf-find-sample (tf-find-text file)))))

(ert-deftest tf-find-hit-left ()
  "關閉尋找後用向左鍵解除選取，再輸入只會多一個字。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (execute-kbd-macro [left ?x])
    (should (= (buffer-size) (1+ (length tf-find-sample))))
    (should (equal tf-find-sample (string-replace "x" "" (tf-find-text file))))))

(ert-deftest tf-find-hit-shift ()
  "關閉尋找後用 Shift 加向左鍵縮小第一筆選取。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (execute-kbd-macro (kbd "S-<left> x"))
    (should (equal "xo, Hello!" (tf-find-text file)))))

(ert-deftest tf-find-hit-replace ()
  "關閉尋找後直接輸入會取代第一筆。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (execute-kbd-macro "x")
    (should (equal "x, Hello!" (tf-find-text file)))))

(ert-deftest tf-find-hit-switch ()
  "關閉尋找後切回工作台，輸入會取代第一筆。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (execute-kbd-macro (vector (list 'switch-frame (selected-frame))))
    (execute-kbd-macro "x")
    (should (equal "x, Hello!" (tf-find-text file)))))

(ert-deftest tf-find-hit-zero ()
  "行首零長度命中後到行尾輸入，不會取代原文。"
  (tf-find tf-find-sample
    (tf-find-key tf-find-open)
    (traceforge-find-toggle-regexp)
    (tf-find-write "^")
    (should (equal tf-find-single (traceforge-find--status)))
    (tf-find-key tf-find-escape)
    (should (= 1 (point)))
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-find-sample "x") (tf-find-text file)))))

(ert-deftest tf-find-hit-ring ()
  "重複尋找下一筆不會向標記環加入項目。"
  (tf-find tf-find-sample
    (tf-find-hit-close)
    (let ((size (length mark-ring)))
      (dotimes (_ 4) (tf-find-key tf-find-next))
      (should (= size (length mark-ring))))))

(ert-deftest tf-find-replace-undo ()
  "鍵入取代自動全選的查詢後，按一次復原可還原原文。"
  (tf-find tf-find-sample
    (tf-find-select 1 (1+ (length tf-find-hello)))
    (tf-find-key tf-find-open)
    (should (equal tf-find-hello (buffer-string)))
    (should (use-region-p))
    (undo-boundary)
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))
    (undo-boundary)
    (execute-kbd-macro (kbd "C-z"))
    (should (equal tf-find-hello (buffer-string)))))

(defun tf-find-run ()
  "在原生 GUI 執行檔內尋找與取代測試。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 160 40)
  (let ((stats (ert-run-tests-batch "^tf-find-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-find-run 95)
