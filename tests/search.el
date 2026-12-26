;;; code-mereology-leaf: lisp/sd-leaf-search.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-editing)
(require 'traceforge-workbench)
(require 'traceforge-popup)

(require 'traceforge-search)
(require 'traceforge-symbols)
(require 'traceforge-find)

(defconst tf-search-shift "<traceforge-double-shift>" "連按 Shift 開啟 All。")
(defconst tf-search-all "SearchEverywhere" "全域搜尋動作。")
(defconst tf-search-files "C-S-n" "依檔名搜尋。")
(defconst tf-search-actions "C-S-a" "搜尋動作。")
(defconst tf-search-recent "C-e" "最近檔案。")
(defconst tf-search-escape "<escape>" "關閉搜尋。")
(defconst tf-search-enter "<return>" "確認項目。")
(defconst tf-search-down "<down>" "下一筆。")
(defconst tf-search-up "<up>" "上一筆。")
(defconst tf-search-tab "<tab>" "下一個分頁。")
(defconst tf-search-main "README.md" "啟動時開啟的檔名。")
(defconst tf-search-other "src/資料 甲.txt" "最近使用的第二個檔案。")
(defconst tf-search-third "test/資料 甲.txt" "不同資料夾內的同名檔案。")
(defconst tf-search-query "資料 甲" "含空白的中文查詢。")
(defconst tf-search-copy "Duplicate Line or Selection" "複製行動作的顯示名稱。")

(defun tf-search-create (root relative)
  "在 ROOT 內建立 RELATIVE，以路徑為內容。"
  (let ((path (expand-file-name relative root)))
    (make-directory (file-name-directory path) t)
    (with-temp-file path (insert relative))
    path))

(defconst tf-search-plugin "Sample.Tool" "測試外掛的動作識別碼。")
(defconst tf-search-profile "Custom" "個人方案。")
(defconst tf-search-recent-id "RecentFiles" "最近檔案的識別碼。")
(defconst tf-search-left "<left>" "移至工具欄。")
(defconst tf-search-paste "C-v" "貼上命令。")

(defmacro tf-search (&rest body)
  "建立獨立工作台，在主檔、兩個同名檔案和初始視窗可用時執行 BODY。"
  (declare (indent 0))
  `(let* ((root (make-temp-file "tf-search " t))
          (main (tf-search-create root tf-search-main))
          (other (tf-search-create root tf-search-other))
          (third (tf-search-create root tf-search-third))
          (create-lockfiles nil) (kill-ring nil) (kill-ring-yank-pointer nil)
          (interprogram-cut-function nil) (interprogram-paste-function nil)
          (transient-mark-mode t) (last-command nil) (home (selected-frame))
          (file (find-file-noselect main))
          (original (traceforge-actions-snapshot)))
     (unwind-protect
         (progn
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-editing-mode 1)
           (traceforge-workbench-start root file)
           (traceforge-search-mode 1)
           ,@body)
       (when (bound-and-true-p traceforge-search-mode) (traceforge-search-mode -1))
       (select-frame home)
       (dolist (buffer (traceforge-workbench-tabs))
         (with-current-buffer buffer (set-buffer-modified-p nil)))
       (let ((tabs (traceforge-workbench-tabs)))
         (traceforge-workbench-stop)
         (mapc #'kill-buffer tabs))
       (traceforge-editing-mode -1)
       (traceforge-actions-restore original)
       (traceforge-actions-mode -1)
       (delete-directory root t))))

(defun tf-search-key (key)
  "從目前視窗查詢並執行 KEY。"
  (let ((this-command (key-binding (kbd key))))
    (should (commandp this-command))
    (undo-boundary)
    (call-interactively this-command)
    (setq last-command this-command)))

(defun tf-search-wait ()
  "等待本次列舉與查詢完成。"
  (let ((until (+ (float-time) 5)))
    (while (and (or traceforge-search--process traceforge-search--timer)
                (< (float-time) until))
      ;; 延遲抵達的視窗切換事件也須取走，否則篩選會一直等候輸入處理。
      (read-event nil nil 0.02))
    (should-not traceforge-search--process)
    (should-not traceforge-search--timer)
    (redisplay t)))

(defun tf-search-paths ()
  "只取目前結果中的檔案路徑。"
  (cl-loop for (kind . value) in traceforge-search--items when (eq kind 'file) collect value))

(defun tf-search-settle ()
  "等待已到達的資料完成篩選，不等待列舉行程。"
  (let ((until (+ (float-time) 5)))
    (while (and traceforge-search--timer (< (float-time) until))
      (accept-process-output nil 0.02))
    (should-not traceforge-search--timer)))

(defun tf-search-input (query)
  "取代查詢為 QUERY，不等畫面更新。"
  (deactivate-mark)
  (erase-buffer)
  (insert query)
  (undo-boundary))

(defun tf-search-write (query)
  "取代查詢為 QUERY，等待畫面更新。"
  (tf-search-input query)
  (tf-search-wait))

(defun tf-search-screen ()
  "擷取結果窗格內的文字。"
  (with-current-buffer traceforge-search--results
    (buffer-substring-no-properties (point-min) (point-max))))

(defun tf-search-history (other third main)
  "先編輯 OTHER，再開啟 THIRD，最後回主檔 MAIN。"
  (traceforge-workbench-open other)
  (goto-char (point-max))
  (insert "!")
  (traceforge-workbench-open third)
  (traceforge-workbench-open main))

(defconst tf-search-classes "C-n" "依類別搜尋。")
(defconst tf-search-symbols "C-M-S-n" "依符號搜尋。")
(defconst tf-search-class-id "GotoClass" "類別搜尋動作。")
(defconst tf-search-symbol-id "GotoSymbol" "符號搜尋動作。")
(defconst tf-search-python-file "Worker.py" "含有未存定義的檔案。")
(defconst tf-search-type "Worker" "類別名稱。")
(defconst tf-search-method "run_job" "方法名稱。")
(defconst tf-search-scope "Open Files" "文件符號範圍。")
(defconst tf-search-unsupported "1 個已開啟檔案不支援符號" "無法建立索引時的提示。")

(defconst tf-search-window-close "M-<f4>" "Windows 系統關窗鍵。")
(defconst tf-search-close-command #xf060 "系統關閉要求。")

(defun tf-search-expect-close (parent origin)
  "驗證關閉導覽後只向 PARENT 送一次關閉要求，送出時焦點已回到 ORIGIN。"
  (let ((frame traceforge-search--frame) sent)
    (should (frame-live-p frame))
    (cl-letf (((symbol-function 'w32-send-sys-command)
               (lambda (&rest args)
                 (should-not traceforge-search--frame)
                 (should-not (frame-live-p frame))
                 (should-not traceforge-search--timer)
                 (should-not traceforge-search--process)
                 (should (eq (selected-window) origin))
                 (push args sent))))
      (tf-search-key tf-search-window-close))
    (should (equal sent (list (list tf-search-close-command parent))))))

(ert-deftest tf-search-window-close-tabs ()
  "空白查詢的各個搜尋分頁都先收合，再要求關閉主視窗。"
  (tf-search
    (let ((origin (selected-window)))
      (dolist (tab '(files all actions symbols classes))
        (traceforge-search-open tab)
        (should (zerop (buffer-size)))
        (tf-search-expect-close home origin)))))

(ert-deftest tf-search-window-close-files ()
  "Files 有結果時同樣要求關閉主視窗，取消後原分頁修改仍在。"
  (tf-search
    (let ((origin (selected-window)))
      (goto-char (point-min))
      (insert tf-search-query)
      (tf-search-key tf-search-files)
      (tf-search-write tf-search-query)
      (should (tf-search-paths))
      (tf-search-expect-close home origin)
      (should (buffer-modified-p file))
      (should (string-prefix-p tf-search-query (buffer-string))))))

(ert-deftest tf-search-window-close-recent ()
  "在 Recent Files 左右清單都保留發起操作的窗格。"
  (tf-search
    (tf-search-key "M-1")
    (let ((origin (selected-window)))
      (dolist (tools '(nil t))
        (tf-search-key tf-search-recent)
        (when tools (tf-search-key tf-search-left))
        (tf-search-expect-close home origin)))))

(ert-deftest tf-search-window-close-switched ()
  "收合時若已選取別的頂層視窗，不對任何視窗送出關閉命令。"
  (tf-search
    (let ((other-frame (make-frame '((visibility . nil))))
          (close (symbol-function 'traceforge-search-close)) sent)
      (unwind-protect
          (progn
            (select-frame home)
            (tf-search-key tf-search-files)
            (cl-letf (((symbol-function 'traceforge-search-close)
                       (lambda () (funcall close) (select-frame other-frame)))
                      ((symbol-function 'w32-send-sys-command) (lambda (&rest args) (push args sent))))
              (tf-search-key tf-search-window-close))
            (should-not traceforge-search--frame)
            (should (eq (selected-frame) other-frame))
            (should-not sent))
        (select-frame home)
        (delete-frame other-frame t)))))

(defconst tf-search-auxiliary '(results header recent) "檔名結果、檔名頁標頭與最近檔案標頭。")

(defun tf-search-select-panel (panel)
  "開啟並選取 PANEL，回傳原本接收輸入的窗格。"
  (if (eq panel 'recent)
      (tf-search-key tf-search-recent)
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query))
  (prog1 (selected-window)
    (select-window (get-buffer-window (if (eq panel 'results)
                                         traceforge-search--results
                                       traceforge-search--header)))))

(ert-deftest tf-search-window-close-drag ()
  "拖曳結果或標頭後回到操作窗格，關窗鍵仍有效。"
  (tf-search
    (let ((origin (selected-window)))
      (dolist (panel tf-search-auxiliary)
        (let* ((target (tf-search-select-panel panel))
               (window (selected-window))
               (pos (point-min))
               (event (list 'drag-mouse-1 (list window pos '(1 . 1) 0)
                            (list window (point-max) '(50 . 5) 1)))
               (last-input-event event)
               (drag (key-binding [drag-mouse-1] nil nil pos)))
          (should-not (eq drag #'mouse-set-region))
          (call-interactively drag nil (vector event))
          (should (eq (selected-window) target))
          (tf-search-expect-close home origin))))))

(ert-deftest tf-search-window-close-panel ()
  "焦點停留在輔助面板時，預設與個人方案都只關閉原主視窗一次。"
  (tf-search
    (let ((origin (selected-window)))
      (dolist (panel tf-search-auxiliary)
        (tf-search-select-panel panel)
        (tf-search-expect-close home origin))
      (traceforge-actions-copy tf-search-profile)
      (dolist (key (list tf-search-window-close (concat tf-search-window-close " C-k")))
        (traceforge-actions-bind tf-search-recent-id (list tf-search-recent key))
        (dolist (panel tf-search-auxiliary)
          (tf-search-select-panel panel)
          (tf-search-expect-close home origin))))))

(ert-deftest tf-search-window-close-profile ()
  "導覽視窗內的關窗鍵優先於相同的動作鍵及連續鍵前綴。"
  (tf-search
    (traceforge-actions-copy tf-search-profile)
    (let ((origin (selected-window)))
      (dolist (key (list tf-search-window-close (concat tf-search-window-close " C-k")))
        (traceforge-actions-bind tf-search-recent-id (list tf-search-recent key))
        (dolist (entry (list tf-search-files tf-search-recent))
          (tf-search-key entry)
          (tf-search-expect-close home origin))))))

(ert-deftest tf-search-double-shift ()
  "所有內建方案由手勢進入 All，個人方案可移除、替換並還原手勢。"
  (tf-search
    (dolist (profile (traceforge-actions-profiles))
      (traceforge-actions-select profile)
      (should (equal (traceforge-actions-keys tf-search-all) (list tf-search-shift)))
      (tf-search-key tf-search-shift)
      (should (eq traceforge-search--tab 'all))
      (tf-search-key tf-search-escape)
      (should (eq home (selected-frame))))
    (traceforge-actions-copy "測試 All")
    (traceforge-actions-bind tf-search-all nil)
    (tf-search-key tf-search-shift)
    (should-not traceforge-search--frame)
    (traceforge-actions-bind tf-search-all '("C-k C-j"))
    (tf-search-key "C-k C-j")
    (should (eq traceforge-search--tab 'all))
    (tf-search-key tf-search-escape)
    (traceforge-actions-reset tf-search-all)
    (tf-search-key tf-search-shift)
    (should (eq traceforge-search--tab 'all))))

(ert-deftest tf-search-bindings ()
  "Windows 預設鍵只註冊一次，停用時撤回本模組的動作。"
  (tf-search
    (traceforge-search-mode 1)
    (should (assoc tf-search-all (traceforge-actions-catalog)))
    (should (equal (traceforge-actions-keys tf-search-all) (list tf-search-shift)))
    (dolist (pair `((,tf-search-class-id . ,tf-search-classes) (,tf-search-symbol-id . ,tf-search-symbols)
                    ("GotoFile" . ,tf-search-files) ("GotoAction" . ,tf-search-actions)
                    (,tf-search-recent-id . ,tf-search-recent)))
      (should (equal (traceforge-actions-keys (car pair)) (list (cdr pair)))))
    (traceforge-search-mode -1)
    (traceforge-search-mode -1)
    (dolist (id (list tf-search-all tf-search-class-id tf-search-symbol-id
                      "GotoFile" "GotoAction" tf-search-recent-id))
      (should-not (assoc id (traceforge-actions-catalog))))
    (should (assoc "$Copy" (traceforge-actions-catalog)))))

(ert-deftest tf-search-abort-registration ()
  "中途遇到既有動作時回復登記前的動作清單。"
  (tf-search
    (traceforge-search-mode -1)
    (traceforge-actions-register tf-search-recent-id #'ignore nil)
    (let ((before (traceforge-actions-catalog)))
      (unwind-protect
          (progn
            (should-error (traceforge-search-mode 1) :type 'user-error)
            (should-not traceforge-search-mode)
            (should (equal before (traceforge-actions-catalog))))
        (traceforge-actions-unregister tf-search-recent-id)))))

(ert-deftest tf-search-escape-selection ()
  "Escape 保留來源文件的選取，並釋放彈窗資源。"
  (tf-search
    (goto-char 4)
    (push-mark 2 t t)
    (let ((origin (selected-window)))
      (tf-search-key tf-search-files)
      (let ((popup (selected-frame)) (query (current-buffer))
            (results traceforge-search--results))
        (should (eq home (frame-parent popup)))
        (tf-search-write "readme")
        (tf-search-key tf-search-escape)
        (should-not (frame-live-p popup))
        (should-not (buffer-live-p query))
        (should-not (buffer-live-p results)))
      (should (eq (selected-window) origin))
      (should (eq file (current-buffer)))
      (should (equal (buffer-string) tf-search-main))
      (should mark-active)
      (should (= (mark) 2))
      (should (= (point) 4)))))

(ert-deftest tf-search-action-context ()
  "從專案樹進入時停用編輯命令，Enter 提示原因並留在彈窗。"
  (tf-search
    (traceforge-workbench-project)
    (let ((origin (selected-window)))
      (tf-search-key tf-search-actions)
      (tf-search-write tf-search-copy)
      (should (string-search tf-search-copy (tf-search-screen)))
      (should (string-search "Disabled" (tf-search-screen)))
      (should-error (tf-search-key tf-search-enter) :type 'user-error)
      (should (eq home (frame-parent)))
      (tf-search-key tf-search-escape)
      (should (eq origin (selected-window)))
      (should-not (buffer-modified-p file)))))

(ert-deftest tf-search-action-execute ()
  "按動作名稱搜尋時顯示已改綁的快捷鍵，確認後作用於原文件。"
  (tf-search
    (traceforge-actions-copy tf-search-profile)
    (traceforge-actions-bind "EditorDuplicate" '("C-k C-d"))
    (tf-search-key tf-search-actions)
    (tf-search-write "duplicate line")
    (should (string-search tf-search-copy (tf-search-screen)))
    (should (string-search "Ctrl+K, Ctrl+D" (tf-search-screen)))
    (tf-search-key tf-search-enter)
    (should (eq home (selected-frame)))
    (should (eq file (current-buffer)))
    (should (equal (buffer-string) (concat tf-search-main "\n" tf-search-main)))))

(ert-deftest tf-search-all-empty ()
  "All 空查詢顯示最近檔案，跳過目前檔案。"
  (tf-search
    (tf-search-history other third main)
    (traceforge-actions-execute tf-search-all)
    (tf-search-wait)
    (should (eq traceforge-search--tab 'all))
    (should (equal (tf-search-paths) (list third other)))
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name third))))

(ert-deftest tf-search-all-contents ()
  "All 可同時顯示檔案和動作。"
  (tf-search
    (let ((path (tf-search-create root "Duplicate.txt")))
      (traceforge-actions-execute tf-search-all)
      (tf-search-write "duplica")
      (should (member path (tf-search-paths)))
      (should (string-search tf-search-copy (tf-search-screen))))))

(ert-deftest tf-search-files-order ()
  "不分大小寫，檔名相同、開頭、包含、目錄、flex 依序排列。"
  (tf-search
    (let ((paths (mapcar (lambda (s) (tf-search-create root s))
                         '("Z/Needle" "b/needle.txt" "c/needle.txt" "a/Needles"
                           "a/xNeedle" "Needle/test.txt" "a/needLittleExample"))))
      (tf-search-key tf-search-files)
      (tf-search-write "NEEDLE")
      (should (equal (tf-search-paths) (list (nth 0 paths) (nth 3 paths) (nth 1 paths)
                                             (nth 2 paths) (nth 4 paths) (nth 5 paths)
                                             (nth 6 paths)))))))

(ert-deftest tf-search-files-cycle ()
  "同名檔案列出所在目錄。上鍵到最後一筆，下鍵回第一筆，再按下鍵開第二筆。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (should (equal (tf-search-paths) (list other third)))
    (dolist (dir '("src" "test")) (should (string-search dir (tf-search-screen))))
    (should (equal (traceforge-search--selected) (cons 'file other)))
    (tf-search-key tf-search-up)
    (should (equal (traceforge-search--selected) (cons 'file third)))
    (tf-search-key tf-search-down)
    (should (equal (traceforge-search--selected) (cons 'file other)))
    (tf-search-key tf-search-down)
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name third))))

(ert-deftest tf-search-explicit-paths ()
  "支援本機絕對路徑與反斜線相對路徑，變更查詢時預選第一筆。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-down)
    (tf-search-write "src\\資料")
    (should (equal (traceforge-search--selected) (cons 'file other)))
    (tf-search-write (convert-standard-filename third))
    (should (equal (tf-search-paths) (list third)))))

(ert-deftest tf-search-unsaved ()
  "開啟尚未儲存的分頁時保留內容與分頁數。"
  (tf-search
    (tf-search-history other third main)
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name other))
    (should (equal (buffer-string) (concat tf-search-other "!")))
    (should (buffer-modified-p))
    (should (= (length (traceforge-workbench-tabs)) 3))))

(ert-deftest tf-search-missing-file ()
  "結果消失時原文件和彈窗保留，提示開檔失敗。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (delete-file other)
    (should-error (tf-search-key tf-search-enter) :type 'user-error)
    (should (eq home (frame-parent)))
    (tf-search-key tf-search-escape)
    (should (eq file (current-buffer)))))

(ert-deftest tf-search-ignore ()
  "遵守忽略規則、排除 .git，其他隱藏檔案可查。"
  (tf-search
    (tf-search-create root ".git/sample.txt")
    (tf-search-create root "ignore/sample.txt")
    (with-temp-file (expand-file-name ".gitignore" root) (insert "ignore/\n"))
    (let ((hidden (tf-search-create root ".hidden/.sample.txt")))
      (tf-search-key tf-search-files)
      (tf-search-write "sample")
      (should (equal (tf-search-paths) (list hidden))))))

(ert-deftest tf-search-recent-open ()
  "最近清單含目前檔案，預選第二筆，已關閉檔案可再開啟。"
  (tf-search
    (traceforge-workbench-open other)
    (traceforge-workbench-close)
    (should-not (get-file-buffer other))
    (tf-search-key tf-search-recent)
    (should (equal (tf-search-paths) (list main other)))
    (should (equal (traceforge-search--selected) (cons 'file other)))
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name other))))

(ert-deftest tf-search-recent-toggle ()
  "再次執行最近檔案切換 Show edited only，不重建彈窗。"
  (tf-search
    (tf-search-history other third main)
    (tf-search-key tf-search-recent)
    (let ((popup (selected-frame)))
      (tf-search-key tf-search-recent)
      (should (eq popup (selected-frame)))
      (should (equal (tf-search-paths) (list other)))
      (tf-search-key tf-search-recent)
      (should (equal (tf-search-paths) (list main third other))))))

(ert-deftest tf-search-recent-tools ()
  "左右方向鍵切換最近清單與工具列，按 Enter 聚焦 Project。"
  (tf-search
    (traceforge-workbench-project)
    (let ((project (selected-window)))
      (traceforge-workbench-focus)
      (tf-search-key tf-search-recent)
      (should (equal (traceforge-search--selected) (cons 'file main)))
      (tf-search-key tf-search-left)
      (should (string-search "Project" (tf-search-screen)))
      (tf-search-key "<right>")
      (should (equal (traceforge-search--selected) (cons 'file main)))
      (tf-search-key tf-search-left)
      (tf-search-key tf-search-enter)
      (should (eq (selected-frame) home))
      (should-not (eq (selected-window) (traceforge-workbench-editor-window)))
      (should (eq (selected-window) project)))))

(ert-deftest tf-search-recent-plugin ()
  "啟用中的外掛工具可藉最近清單左欄叫用。"
  (tf-search
    (let (called)
      (traceforge-actions-register tf-search-plugin (lambda () (interactive) (setq called (current-buffer))) nil)
      (unwind-protect
          (cl-letf (((symbol-function 'traceforge-plugins-tools)
                     (lambda () (list (list "Extra Pane" 'right tf-search-plugin)))))
            (tf-search-key tf-search-recent)
            (should (string-search "Extra Pane" (tf-search-screen)))
            (tf-search-key tf-search-left)
            (tf-search-key tf-search-down)
            (tf-search-key tf-search-enter)
            (should (eq called file)))
        (traceforge-actions-unregister tf-search-plugin)))))

(ert-deftest tf-search-local-keys ()
  "工具窗自行處理快捷鍵，仍可搜尋並執行全域動作。"
  (tf-search
    (traceforge-workbench-project)
    (let ((origin (current-buffer)) called)
      (traceforge-actions-register tf-search-plugin (lambda () (interactive) (setq called (current-buffer))) nil)
      (unwind-protect
          (progn
            (traceforge-actions-suspend 'keys)
            (traceforge-actions-execute "GotoAction")
            (tf-search-write tf-search-plugin)
            (should (string-search tf-search-plugin (tf-search-screen)))
            (should-not (string-search "Disabled" (tf-search-screen)))
            (tf-search-key tf-search-enter)
            (should (eq called origin))
            (should (eq origin (current-buffer)))
            (should-not (traceforge-actions-available-p "EditorDuplicate")))
        (when (buffer-live-p origin)
          (with-current-buffer origin (traceforge-actions-suspend nil)))
        (traceforge-actions-unregister tf-search-plugin)))))

(ert-deftest tf-search-edit-source ()
  "從 Project 搜尋開啟來源時，以原窗格的選取為準。"
  (tf-search
    (tf-search-key "M-1")
    (goto-char (point-min))
    (search-forward tf-search-main)
    (tf-search-key tf-search-actions)
    (tf-search-write "Jump to Source")
    (should (string-search "F4" (tf-search-screen)))
    (tf-search-key tf-search-enter)
    (should (eq (selected-window) (traceforge-workbench-editor-window)))
    (should (eq file (current-buffer)))))

(ert-deftest tf-search-action-plugin ()
  "動作搜尋可經外掛識別碼找出命令並在來源執行。"
  (tf-search
    (let (called)
      (traceforge-actions-register tf-search-plugin (lambda () (interactive) (setq called (current-buffer))) nil)
      (unwind-protect
          (progn
            (tf-search-key tf-search-actions)
            (tf-search-write tf-search-plugin)
            (should (string-search tf-search-plugin (tf-search-screen)))
            (tf-search-key tf-search-enter)
            (should (eq called file)))
        (traceforge-actions-unregister tf-search-plugin)))))

(ert-deftest tf-search-switch ()
  "相同彈窗切換各入口，切換用途時不留下多個彈窗。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-key tf-search-actions)
    (should (eq traceforge-search--tab 'actions))
    (tf-search-key tf-search-recent)
    (should (eq traceforge-search--tab 'recent))
    (should (= 1 (cl-count home (frame-list) :key #'frame-parent)))
    (tf-search-key tf-search-escape)
    (should-not (cl-find home (frame-list) :key #'frame-parent))))

(ert-deftest tf-search-remap ()
  "使用者改綁最近檔案後，新按鍵也能篩選已編輯的檔案。"
  (tf-search
    (let ((key "C-k C-e"))
      (traceforge-actions-copy tf-search-profile)
      (traceforge-actions-bind tf-search-recent-id (list key))
      (tf-search-key key)
      (should (equal (tf-search-paths) (list main)))
      (tf-search-key key)
      (should-not (tf-search-paths)))))

(ert-deftest tf-search-editing ()
  "只編輯查詢，剪貼、復原與單行限制保留。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key "C-a")
    (tf-search-key "C-x")
    (should (zerop (buffer-size)))
    (tf-search-key tf-search-paste)
    (should (equal (buffer-string) tf-search-query))
    (tf-search-key "C-z")
    (should (zerop (buffer-size)))
    (kill-new "a\nb")
    (should-error (tf-search-key tf-search-paste) :type 'user-error)
    (should-not (buffer-modified-p file))))

(ert-deftest tf-search-memory ()
  "各分頁都有上次查詢，重開即全選，停用後清空。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-actions)
    (should (zerop (buffer-size)))
    (tf-search-write tf-search-copy)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-files)
    (should (use-region-p))
    (should (equal (buffer-substring (region-beginning) (region-end)) tf-search-query))
    (traceforge-search-mode -1)
    (should (eq (selected-frame) home))
    (traceforge-search-mode 1)
    (tf-search-key tf-search-files)
    (should (zerop (buffer-size)))))

(ert-deftest tf-search-tabs ()
  "Tab 和 Shift+Tab 循環切換並保留文字。"
  (tf-search
    (traceforge-actions-execute tf-search-all)
    (tf-search-write tf-search-query)
    (dolist (tab '(classes files symbols actions all))
      (tf-search-key tf-search-tab)
      (should (eq traceforge-search--tab tab))
      (should (equal (buffer-string) tf-search-query)))
    (tf-search-key "<backtab>")
    (should (eq traceforge-search--tab 'actions))
    (should (equal (buffer-string) tf-search-query))))

(defun tf-search-click (buffer label)
  "透過滑鼠鍵位點擊 BUFFER 中的 LABEL。"
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (should (search-forward label nil t))
      (let* ((pos (1- (point)))
             (window (get-buffer-window buffer t))
             (event (list 'mouse-1 (list window pos '(1 . 1) 0)))
             (cmd (key-binding [mouse-1] nil nil pos))
             (last-input-event event))
        (should window)
        (should (commandp cmd))
        (call-interactively cmd nil (vector event))))))

(ert-deftest tf-search-click-tabs ()
  "點擊分頁沿用輸入，點擊第二筆結果直接開檔。"
  (tf-search
    (traceforge-actions-execute tf-search-all)
    (tf-search-write tf-search-query)
    (tf-search-click traceforge-search--header "Files")
    (tf-search-wait)
    (should (eq traceforge-search--tab 'files))
    (should (equal (buffer-string) tf-search-query))
    (tf-search-click traceforge-search--results "test")
    (should (eq home (selected-frame)))
    (should (equal (window-buffer (selected-window)) (get-file-buffer third)))))

(ert-deftest tf-search-click-recent ()
  "核取方塊可反覆切換編輯過的檔案。"
  (tf-search
    (tf-search-history other third main)
    (tf-search-key tf-search-recent)
    (let ((label "Show edited only"))
      (tf-search-click traceforge-search--header label)
      (should (equal (tf-search-paths) (list other)))
      (tf-search-click traceforge-search--header label)
      (should (equal (tf-search-paths) (list main third other))))))

(ert-deftest tf-search-click-away ()
  "在主視窗按下滑鼠會關閉彈窗。"
  (tf-search
    (let ((window (selected-window)))
      (tf-search-key tf-search-actions)
      (let ((popup (selected-frame))
            (last-input-event (list 'down-mouse-1 (list window 1 '(0 . 0) 0))))
        (run-hooks 'pre-command-hook)
        (should-not (frame-live-p popup))
        (should (eq (selected-frame) home))))))

(defun tf-search-dimension (actual logical)
  "確認 ACTUAL 在 LOGICAL 邏輯像素的容許誤差內。"
  (let ((scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)))
    (should (<= (abs (- (/ actual scale) logical)) 4))))

(defun tf-search-centered (home)
  "彈窗須完整落在 HOME 內且維持置中。"
  (pcase-let ((`(,x ,y ,right ,bottom) (frame-edges home 'native-edges))
              (`(,a ,b ,c ,d) (frame-edges nil 'outer-edges)))
    (should (<= x a c right))
    (should (<= y b d bottom))
    (tf-search-dimension (- (+ x right) (+ a c)) 0)
    (tf-search-dimension (- (+ y bottom) (+ b d)) 0)))

(ert-deftest tf-search-layout ()
  "標準大小下置中，分頁列高 42，兩筆結果的行距為 24。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-centered home)
    (tf-search-dimension (frame-outer-width) 700)
    (tf-search-dimension (frame-outer-height) 600)
    (tf-search-dimension (window-pixel-height (get-buffer-window traceforge-search--header)) 42)
    (let ((window (get-buffer-window traceforge-search--results)))
      (with-current-buffer traceforge-search--results
        (goto-char (point-min))
        (search-forward tf-search-query)
        (let ((first (cdr (posn-x-y (posn-at-point (point) window)))))
          (search-forward tf-search-query)
          (tf-search-dimension (- (cdr (posn-x-y (posn-at-point (point) window))) first) 24))))))

(ert-deftest tf-search-recent-layout ()
  "最近檔案彈窗置中，標準為 500 × 659。"
  (tf-search
    (tf-search-key tf-search-recent)
    (redisplay t)
    (tf-search-centered home)
    (tf-search-dimension (frame-outer-width) 500)
    (tf-search-dimension (frame-outer-height) 659)))

(ert-deftest tf-search-resize ()
  "主視窗縮小時彈窗一併縮小且保持置中。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (unwind-protect
        (progn
          (set-frame-size home 78 23)
          (redisplay t)
          (tf-search-wait)
          (tf-search-centered home))
      (set-frame-size home 185 49)
      (redisplay t))))

(ert-deftest tf-search-more ()
  "長清單提示尚有結果。移動到下一頁仍可確認。"
  (tf-search
    (dotimes (i 50) (tf-search-create root (format "many/item%02d.txt" i)))
    (tf-search-key tf-search-files)
    (tf-search-write "item")
    (should (string-search "more" (tf-search-screen)))
    (dotimes (_ 25) (tf-search-key tf-search-down))
    (should (string-search "item25" (tf-search-screen)))
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name (expand-file-name "many/item25.txt" root)))))

(defconst tf-search-missing "找不到 rg" "未安裝列舉工具的提示。")
(defconst tf-search-failed "檔案列舉失敗" "啟動或執行失敗的提示。")

(defconst tf-search-empty "No matches" "查無結果時的提示。")

(ert-deftest tf-search-no-files ()
  "找不到任何檔案時顯示空結果，查詢中的特殊符號視為文字。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write "[none].txt")
    (should-not (tf-search-paths))
    (should (string-search tf-search-empty (tf-search-screen)))
    (should-error (tf-search-key tf-search-enter) :type 'user-error)
    (should (eq home (frame-parent)))
    (should-not (buffer-modified-p file))))

(ert-deftest tf-search-no-program ()
  "沒有 rg 時仍可用 All 查動作和最近檔案。"
  (tf-search
    (tf-search-history other third main)
    (cl-letf (((symbol-function 'traceforge-text-search-program) (lambda () nil)))
      (traceforge-actions-execute tf-search-all)
      (tf-search-wait)
      (should (equal (tf-search-paths) (list third other)))
      (tf-search-write tf-search-copy)
      (should (string-search tf-search-missing (tf-search-screen)))
      (should (string-search tf-search-copy (tf-search-screen)))
      (tf-search-key tf-search-enter)
      (should (buffer-modified-p file)))))

(ert-deftest tf-search-cannot-start ()
  "工具存在但無法啟動，彈窗仍能取消。"
  (tf-search
    (cl-letf (((symbol-function 'make-process) (lambda (&rest _) (signal 'file-error '("拒絕啟動")))))
      (tf-search-key tf-search-files)
      (tf-search-write tf-search-query)
      (should (string-search tf-search-failed (tf-search-screen)))
      (tf-search-key tf-search-escape)
      (should (eq home (selected-frame))))))

(defun tf-search-command (start args options)
  "保留 ARGS 內的原程式與回呼，以 START 啟動，僅改用 OPTIONS。"
  (let ((program (car (plist-get args :command))))
    (apply start (plist-put args :command (cons program options)))))

(ert-deftest tf-search-program-error ()
  "工具回傳非零失敗代碼時與查無結果區分。"
  (tf-search
    (let ((start (symbol-function 'make-process)))
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (tf-search-command start args '("--no-config" "--nonexistent-tf-option")))))
        (tf-search-key tf-search-files)
        (tf-search-write tf-search-query)
        (should (string-search tf-search-failed (tf-search-screen)))
        (should-not (tf-search-paths))))))

(defmacro tf-search-stream (&rest body)
  "讓 rg 等待標準輸入，BODY 以 FILTER 控制非同步輸出。"
  (declare (indent 0))
  `(let ((start (symbol-function 'make-process)) args proc filter)
     (cl-letf (((symbol-function 'make-process)
                (lambda (&rest props)
                  (setq args (plist-get props :command))
                  (tf-search-command start props '("--no-config" "-F" "tf-control" "-")))))
       (tf-search-key tf-search-files)
       (tf-search-input tf-search-query)
       (setq proc traceforge-search--process)
       (should (process-live-p proc))
       (setq filter (process-filter proc))
       ,@body)))

(ert-deftest tf-search-late-output ()
  "確認程序與參數，取消時結束行程。遲到的片段不得寫入新彈窗。"
  (tf-search
    (tf-search-stream
      (should (member "--no-config" args))
      (should (member "--files" args))
      (should-not (member tf-search-query args))
      (tf-search-key tf-search-escape)
      (should-not (process-live-p proc))
      (tf-search-key tf-search-actions)
      (tf-search-wait)
      (let ((before (tf-search-screen)))
        (funcall filter proc "src/遲到.txt\0")
        (tf-search-wait)
        (should (equal before (tf-search-screen)))))))

(ert-deftest tf-search-more-files ()
  "處理分段路徑，插入排序更前的項目時保留使用者移到的結果。"
  (tf-search
    (tf-search-stream
      (funcall filter proc (concat tf-search-other "\0test/資"))
      (funcall filter proc "料 甲.txt\0")
      (tf-search-settle)
      (should (equal (tf-search-paths) (list other third)))
      (tf-search-key tf-search-down)
      (let ((first (tf-search-create root "a/資料 甲.txt")))
        (funcall filter proc "a/資料 甲.txt\0")
        (tf-search-settle)
        (should (equal (tf-search-paths) (list first other third)))
        (should (equal (traceforge-search--selected) (cons 'file third))))
      (traceforge-search-mode -1)
      (should-not (process-live-p proc))
      (should-not traceforge-search--timer))))

(ert-deftest tf-search-latest ()
  "快速變更查詢只繪製最後一次的結果，過期查詢不覆蓋新清單。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-input tf-search-query)
    (tf-search-write tf-search-main)
    (should (equal (tf-search-paths) (list main)))))

(ert-deftest tf-search-invalid-tab ()
  "指定未知分頁時不留下子視窗。"
  (tf-search
    (should-error (traceforge-search-open 'unknown) :type 'user-error)
    (should-not (cl-find home (frame-list) :key #'frame-parent))))

(ert-deftest tf-search-highlight ()
  "兩列結果都標示符合部分，選取列背景與其他列有別，底部顯示路徑。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (with-current-buffer traceforge-search--results
      (goto-char (point-min))
      (search-forward tf-search-query)
      (let ((first (get-char-property (1- (point)) 'face)))
        (should first)
        (should-not (equal first (get-char-property (point) 'face)))
        (search-forward tf-search-query)
        (should (get-char-property (1- (point)) 'face))
        (should-not (equal first (get-char-property (1- (point)) 'face))))
      (should (string-search tf-search-query
                             (format-mode-line mode-line-format nil (get-buffer-window (current-buffer))))))))

(ert-deftest tf-search-minimize ()
  "最小化主視窗時收起彈窗，還原後可正常再開。"
  (tf-search
    (tf-search-key tf-search-actions)
    (let ((popup (selected-frame)))
      (unwind-protect
          (progn
            (iconify-frame home)
            (let ((until (+ (float-time) 3)))
              (while (and (frame-live-p popup) (< (float-time) until))
                (accept-process-output nil 0.05)
                (redisplay t))))
        (make-frame-visible home)
        (select-frame-set-input-focus home))
      (should-not (frame-live-p popup))
      (tf-search-key tf-search-actions)
      (should (eq home (frame-parent))))))

(ert-deftest tf-search-current-project ()
  "從 Project 開啟最近清單，再選 Project 仍顯示並聚焦該窗格。"
  (tf-search
    (traceforge-workbench-project)
    (let ((project (selected-window)))
      (tf-search-key tf-search-recent)
      (tf-search-key tf-search-left)
      (tf-search-key tf-search-enter)
      (should (window-live-p project))
      (should (eq project (selected-window))))))

(ert-deftest tf-search-empty-project ()
  "rg 沒有列出任何檔案時會回傳 1，應顯示查無結果。"
  (tf-search
    (let ((start (symbol-function 'make-process)))
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (tf-search-command start args '("--no-config" "--files" "-g" "absent-*" "--" ".")))))
        (tf-search-key tf-search-files)
        (tf-search-write tf-search-query)
        (should (string-search tf-search-empty (tf-search-screen)))
        (should-not (string-search tf-search-failed (tf-search-screen)))))))

(ert-deftest tf-search-partial-project ()
  "rg 部分失敗回傳 2，保留有效結果並提示。"
  (tf-search
    (let ((start (symbol-function 'make-process)))
      (cl-letf (((symbol-function 'make-process)
                 (lambda (&rest args)
                   (tf-search-command start args '("--no-config" "--files" "--null" "--" "src" "missing")))))
        (tf-search-key tf-search-files)
        (tf-search-write tf-search-query)
        (should (string-search tf-search-failed (tf-search-screen)))
        (should (equal (tf-search-paths) (list other)))
        (tf-search-key tf-search-enter)
        (should (equal buffer-file-name other))))))

(defconst tf-search-close-key "C-<f4>" "關閉分頁的預設按鍵。")
(defconst tf-search-save "C-s" "儲存全部的預設按鍵。")

(defun tf-search-blocked (key)
  "確認 KEY 被攔截，執行後仍停在目前彈窗。"
  (let ((popup (selected-frame)))
    (should (eq (key-binding (kbd key)) #'ignore))
    (tf-search-key key)
    (should (eq (selected-frame) popup))))

(ert-deftest tf-search-modal-background ()
  "Files 和 Recent 的左右兩欄不允許關閉或儲存背景分頁。"
  (tf-search
    (insert "!")
    (tf-search-key tf-search-files)
    (dolist (key (list nil tf-search-recent tf-search-left))
      (when key (tf-search-key key))
      (tf-search-blocked tf-search-close-key)
      (tf-search-blocked tf-search-save)
      (should (buffer-modified-p file))
      (should (equal (traceforge-workbench-tabs) (list file))))))

(ert-deftest tf-search-modal-personal ()
  "攔截改綁後的關閉鍵，原關閉和已解除的儲存鍵也不回落。"
  (tf-search
    (let ((new "C-k C-w"))
      (traceforge-actions-copy tf-search-profile)
      (traceforge-actions-bind "CloseContent" (list new))
      (traceforge-actions-bind "SaveAll" nil)
      (tf-search-key tf-search-files)
      (tf-search-blocked new)
      (tf-search-blocked tf-search-close-key)
      (tf-search-blocked tf-search-save))))

(ert-deftest tf-search-modal-clipboard ()
  "改綁的貼上鍵可貼上與復原重做，保留單行限制，在最近清單中停用。"
  (tf-search
    (let ((key "C-k C-v"))
      (traceforge-actions-copy tf-search-profile)
      (traceforge-actions-bind "$Paste" (list key))
      (tf-search-key tf-search-files)
      (kill-new tf-search-query)
      (tf-search-key key)
      (should (equal (buffer-string) tf-search-query))
      (tf-search-key "C-z")
      (should (zerop (buffer-size)))
      (tf-search-key "C-S-z")
      (should (equal (buffer-string) tf-search-query))
      (kill-new "one\ntwo")
      (should-error (tf-search-key key) :type 'user-error)
      (tf-search-key tf-search-recent)
      (tf-search-blocked key))))

(ert-deftest tf-search-modal-context ()
  "外掛編輯動作與導覽同鍵時，搜尋欄內執行導覽。"
  (tf-search
    (let (called)
      (traceforge-actions-register tf-search-plugin (lambda () (interactive) (setq called t))
                                   (list :keys (list tf-search-recent) :context 'editor))
      (unwind-protect
          (progn
            (tf-search-key tf-search-files)
            (tf-search-key tf-search-recent)
            (should-not called)
            (should (eq traceforge-search--tab 'recent)))
        (traceforge-actions-unregister tf-search-plugin)))))

(ert-deftest tf-search-modal-empty-area ()
  "點擊結果區空白處，焦點回查詢欄並可按 Esc 離開。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (let* ((query (current-buffer))
           (window (get-buffer-window traceforge-search--results))
           (pos (with-current-buffer traceforge-search--results (point-max)))
           (event (list 'mouse-1 (list window pos '(12 . 212) 0)))
           (last-input-event event))
      (select-window window)
      (call-interactively (key-binding [mouse-1] nil nil pos) nil (vector event))
      (should (eq (window-buffer) query))
      (let ((last-command-event ?a))
        (call-interactively (key-binding "a")))
      (should (equal (buffer-string) (concat tf-search-query "a")))
      (tf-search-key tf-search-escape)
      (should (eq file (current-buffer))))))

(defun tf-search-footer ()
  "取得目前結果的底部顯示文字。"
  (with-current-buffer traceforge-search--results
    (let ((window (get-buffer-window (current-buffer))))
      (string-trim (format-mode-line mode-line-format nil window)))))

(ert-deftest tf-search-window-close-footer ()
  "點擊路徑列後可繼續輸入，關窗仍只送出一次要求。"
  (tf-search
    (let ((origin (selected-window)))
      (tf-search-key tf-search-files)
      (tf-search-write tf-search-query)
      (should (tf-search-paths))
      (should-not (string-empty-p (tf-search-footer)))
      (let* ((query (current-buffer))
             (window (get-buffer-window traceforge-search--results))
             (event (list 'mouse-1 (list window 'mode-line '(12 . 2) 0)))
             (last-input-event event))
        (with-current-buffer traceforge-search--results
          (let ((down (key-binding [mode-line down-mouse-1])))
            (should (eq down #'ignore))
            (call-interactively down)))
        (select-window window)
        (call-interactively (key-binding [mode-line mouse-1]) nil (vector event))
        (should (eq (window-buffer) query))
        (let ((last-command-event ?a))
          (call-interactively (key-binding "a")))
        (should (equal (buffer-string) (concat tf-search-query "a")))
        (tf-search-expect-close home origin)))))

(ert-deftest tf-search-footer-resize ()
  "縮小後從前端省略路徑，保留中文檔名與百分號，放大後還原。"
  (tf-search
    (let* ((name "項目100%.txt")
           (path (tf-search-create root (concat "deep/dir/extra/folder/" name))))
      (tf-search-key tf-search-files)
      (tf-search-write name)
      (should (equal (tf-search-footer) path))
      (unwind-protect
          (progn
            (set-frame-size home 58 29)
            (redisplay t)
            (tf-search-wait)
            (let ((short (tf-search-footer))
                  (window (get-buffer-window traceforge-search--results)))
              (should (string-prefix-p "…" short))
              (should (string-suffix-p name short))
              (should (< (string-pixel-width short) (window-body-width window t)))))
        (set-frame-size home 185 49)
        (redisplay t))
      (tf-search-wait)
      (should (equal (tf-search-footer) path)))))

(defconst tf-search-folded 87 "沒有查詢與結果時的邏輯高度。")
(defconst tf-search-full 600 "展開結果時的邏輯高度。")

(ert-deftest tf-search-fold-height ()
  "沒有查詢及項目時收合，頂端固定。重開有上次查詢時直接展開。"
  (tf-search
    (tf-search-key tf-search-files)
    (let ((top (nth 1 (frame-edges nil 'outer-edges))))
      (tf-search-dimension (frame-outer-height) tf-search-folded)
      (tf-search-write tf-search-query)
      (tf-search-dimension (frame-outer-height) tf-search-full)
      (should (= top (nth 1 (frame-edges nil 'outer-edges))))
      (tf-search-write "")
      (tf-search-dimension (frame-outer-height) tf-search-folded)
      (should (= top (nth 1 (frame-edges nil 'outer-edges))))
      (tf-search-write "no-such-file")
      (tf-search-dimension (frame-outer-height) tf-search-full)
      (tf-search-key tf-search-escape)
      (tf-search-key tf-search-files)
      (tf-search-dimension (frame-outer-height) tf-search-full))))

(ert-deftest tf-search-fold-resize ()
  "收合期間縮放主視窗，隨後展開仍在主視窗內。"
  (tf-search
    (tf-search-key tf-search-files)
    (unwind-protect
        (progn
          (set-frame-size home 82 25)
          (redisplay t)
          (tf-search-wait)
          (tf-search-dimension (frame-outer-height) tf-search-folded)
          (tf-search-write tf-search-query)
          (tf-search-centered home))
      (set-frame-size home 185 49)
      (redisplay t))))

(ert-deftest tf-search-long-input ()
  "長查詢按 Home 和 End 不捲走搜尋框，游標可見，完整文字不變。"
  (tf-search
    (tf-search-key tf-search-files)
    (let ((text (make-string 400 ?資)))
      (tf-search-write text)
      (dolist (key '("<home>" "<end>"))
        (tf-search-key key)
        (run-hooks 'post-command-hook)
        (redisplay t)
        (should (= (point) (if (equal key "<home>") (point-min) (point-max))))
        (should (zerop (window-hscroll)))
        (should (pos-visible-in-window-p (point)))
        (should (equal text (buffer-string)))))))

(ert-deftest tf-search-bar-outside ()
  "頂欄放開放大鏡時保留搜尋，再次按下頂欄才收合。"
  (tf-search
    (traceforge-actions-execute tf-search-all)
    (let* ((origin traceforge-search--origin)
           (position (list home '(tab-bar) '(0 . 0) 0))
           (popup (selected-frame))
           (last-input-event (list 'mouse-1 position)))
      (run-hooks 'pre-command-hook)
      (should (frame-live-p popup))
      (setq last-input-event (list 'down-mouse-1 position))
      (run-hooks 'pre-command-hook)
      (should-not (frame-live-p popup))
      (should (eq home (selected-frame)))
      (should (eq origin (selected-window))))))

(defun tf-search-large-update ()
  "選取第二個同名檔案後加入一批未篩選的路徑。"
  (traceforge-actions-execute tf-search-all)
  (tf-search-write tf-search-query)
  (tf-search-key tf-search-down)
  (setq traceforge-search--paths
        (nconc (cl-loop for i below 2000 collect (format "item%d.txt" i))
               traceforge-search--paths)))

(ert-deftest tf-search-interrupt-current ()
  "同一分頁和查詢仍可用 Enter 開啟更新前已選取的項目。"
  (tf-search
    (tf-search-large-update)
    (let ((unread-command-events (list 'return))
          (screen (tf-search-screen)))
      (traceforge-search--update)
      (should traceforge-search--timer)
      (should (equal screen (tf-search-screen)))
      (should (equal (traceforge-search--selected) (cons 'file third))))
    (tf-search-key tf-search-enter)
    (should (equal buffer-file-name third))
    (should-not traceforge-search--timer)))

(defun tf-search-retry ()
  "確認過期列不可選後，處理視窗切換事件並等新結果。"
  (should traceforge-search--timer)
  (should-not (traceforge-search--selected))
  (should-not (string-search tf-search-query (tf-search-screen)))
  (should-error (tf-search-key tf-search-enter) :type 'user-error)
  (should (frame-live-p traceforge-search--frame))
  (while (read-event nil nil 0.01))
  (tf-search-wait))

(ert-deftest tf-search-interrupt-input ()
  "輸入變更時篩選被中斷，不得打開舊結果。"
  (tf-search
    (tf-search-large-update)
    (let ((unread-command-events (list ?z)))
      (insert "z"))
    (tf-search-retry)
    (should (string-search tf-search-empty (tf-search-screen)))))

(ert-deftest tf-search-interrupt-tab ()
  "文字相同但換了分頁時篩選被中斷，不得打開舊結果。"
  (tf-search
    (tf-search-large-update)
    (let ((unread-command-events (list 'return)))
      (tf-search-click traceforge-search--header "Files")
      (should traceforge-search--timer)
      (should (eq traceforge-search--tab 'files)))
    (tf-search-retry)
    (should (equal (tf-search-paths) (list other third)))
    (should (equal (traceforge-search--selected) (cons 'file other)))))

(defun tf-search-entry (key)
  "確認 KEY 已登記後才執行，避免執行其他原生命令。"
  (should (traceforge-actions-find key))
  (tf-search-key key))

(defun tf-search-source (relative text)
  "開啟 RELATIVE，以 TEXT 取代內容但不儲存。"
  (let ((path (tf-search-create (traceforge-workbench-root) relative)))
    (traceforge-workbench-open path)
    (erase-buffer)
    (insert text)
    (goto-char (point-min))
    (current-buffer)))

(defun tf-search-python ()
  "開啟含有一個類別和方法的未儲存 Python 文件。"
  (tf-search-source tf-search-python-file "class Worker:\n    def run_job(self):\n        pass\n"))

(defun tf-search-symbol-rows ()
  "列出每筆符號的名稱、檔名和行號。"
  (cl-loop for (kind . item) in traceforge-search--items
           when (eq kind 'symbol)
           collect (list (traceforge-symbol-name item)
                         (file-name-nondirectory (traceforge-symbol-file item))
                         (traceforge-symbol-line item))))

(defun tf-search-tab-appearance (active)
  "檢查每個分頁的獨立滑鼠範圍與 ACTIVE 分頁的底色、描邊。"
  (with-current-buffer traceforge-search--header
    (goto-char (point-min))
    (dolist (name '("All" "Classes" "Files" "Symbols" "Actions"))
      (should (search-forward name nil t))
      (let* ((pos (1- (point)))
             (face (get-text-property pos 'face))
             (from (previous-single-property-change (point) 'mouse-face))
             (end (next-single-property-change pos 'mouse-face)))
        (should (get-text-property pos 'mouse-face))
        (should (and from end (< from (- (point) (length name))) (> end (point))))
        (should (equal name (string-trim (buffer-substring-no-properties from end))))
        (should-not (get-text-property end 'mouse-face))
        (should-not (get-text-property end 'keymap))
        (if (equal name active)
            (progn
              (should (plist-get face :background))
              (should (plist-get face :box)))
          (should-not (and (listp face) (or (plist-get face :background) (plist-get face :box)))))))))

(ert-deftest tf-search-tab-hover ()
  "滑鼠一次只突出一個分頁，點擊切換時一併移動底色與描邊。"
  (tf-search
    (tf-search-entry tf-search-classes)
    (tf-search-tab-appearance "Classes")
    (tf-search-click traceforge-search--header "Symbols")
    (tf-search-tab-appearance "Symbols")))

(ert-deftest tf-search-class-entry ()
  "兩個入口與滑鼠切頁都使用已開啟文件範圍，支援未存檔的類別與方法。"
  (tf-search
    (text-mode)
    (tf-search-python)
    (tf-search-entry tf-search-classes)
    (should (eq traceforge-search--tab 'classes))
    (tf-search-dimension (frame-outer-height) tf-search-folded)
    (should (string-search tf-search-scope (with-current-buffer traceforge-search--header (buffer-string))))
    (tf-search-write "wKr")
    (should (equal (tf-search-symbol-rows) (list (list tf-search-type tf-search-python-file 1))))
    (should-not traceforge-search--started)
    (tf-search-write tf-search-method)
    (should-not traceforge-search--items)
    (tf-search-click traceforge-search--header "Symbols")
    (tf-search-wait)
    (should (eq traceforge-search--tab 'symbols))
    (should (string-search tf-search-scope (with-current-buffer traceforge-search--header (buffer-string))))
    (should (equal (tf-search-symbol-rows) (list (list tf-search-method tf-search-python-file 2))))
    (should (string-search "run_job of Worker" (tf-search-screen)))
    (should (string-search "Worker.py:2" (tf-search-screen)))
    (should-not traceforge-search--started)
    (tf-search-write tf-search-type)
    (should (equal (tf-search-symbol-rows) (list (list tf-search-type tf-search-python-file 1))))
    (tf-search-write "Worker.run_job")
    (should-not traceforge-search--items)))

(ert-deftest tf-search-symbol-history ()
  "符號與類別分開記憶，重開時全選，空查詢不解析文件。"
  (tf-search
    (let ((count 0))
      (setq-local imenu-create-index-function (lambda () (cl-incf count) nil))
      (tf-search-entry tf-search-symbols)
      (should (eq traceforge-search--tab 'symbols))
      (tf-search-dimension (frame-outer-height) tf-search-folded)
      (tf-search-wait)
      (should (zerop count))
      (tf-search-write tf-search-method)
      (should (= count 1))
      (tf-search-entry tf-search-classes)
      (should (zerop (buffer-size)))
      (tf-search-write tf-search-type)
      (tf-search-key tf-search-escape)
      (tf-search-entry tf-search-symbols)
      (should (equal (buffer-string) tf-search-method))
      (should (use-region-p))
      (tf-search-entry tf-search-classes)
      (should (equal (buffer-string) tf-search-type))
      (should (use-region-p))
      (tf-search-write "")
      (tf-search-dimension (frame-outer-height) tf-search-folded))))

(ert-deftest tf-search-symbol-problems ()
  "不支援和索引失敗分開計數，仍可讀取其他檔案。All 不顯示兩種提示。"
  (tf-search
    (text-mode)
    (traceforge-workbench-open other)
    (setq-local imenu-create-index-function (lambda () (error "broken")))
    (tf-search-python)
    (tf-search-entry tf-search-symbols)
    (should (eq traceforge-search--tab 'symbols))
    (let ((failed "1 個已開啟檔案索引失敗"))
      (tf-search-write tf-search-method)
      (should (string-search tf-search-unsupported (tf-search-screen)))
      (should (string-search failed (tf-search-screen)))
      (should (string-search tf-search-method (tf-search-screen)))
      (tf-search-click traceforge-search--header "Classes")
      (tf-search-wait)
      (should (string-search tf-search-unsupported (tf-search-screen)))
      (should (string-search failed (tf-search-screen)))
      (should (string-search tf-search-empty (tf-search-screen)))
      (tf-search-click traceforge-search--header "All")
      (tf-search-wait)
      (should-not (string-search tf-search-unsupported (tf-search-screen)))
      (should-not (string-search failed (tf-search-screen)))
      (should (string-search tf-search-method (tf-search-screen))))))

(ert-deftest tf-search-symbol-ranking ()
  "All 同級先列類別與符號再列檔案，動作排最後。"
  (tf-search
    (tf-search-source "Z.java" "class Worker {}\nclass WorkerMore {}\nclass AWorker {}\n")
    (tf-search-source "A.java" "class Worker {}\nclass WorkerAlso {}\n")
    (tf-search-source tf-search-python-file
                      "def Worker():\n    pass\ndef Worker():\n    pass\ndef Wo_r_k_e_r():\n    pass\n")
    (tf-search-create root tf-search-type)
    (tf-search-create root "Worker.txt")
    (tf-search-create root "WorkerFolder/note")
    (unwind-protect
        (progn
          (traceforge-actions-register tf-search-type #'ignore nil)
          (traceforge-actions-execute tf-search-all)
          (tf-search-write "worker")
          (should (equal (mapcar #'car traceforge-search--items)
                         '(symbol symbol symbol symbol file symbol symbol file file symbol file symbol action)))
          (should (equal (tf-search-symbol-rows)
                         '(("Worker" "A.java" 1) ("Worker" "Z.java" 1)
                           ("Worker" "Worker.py" 1) ("Worker" "Worker.py" 3)
                           ("WorkerAlso" "A.java" 2) ("WorkerMore" "Z.java" 2)
                           ("AWorker" "Z.java" 3) ("Wo_r_k_e_r" "Worker.py" 5)))))
      (traceforge-actions-unregister tf-search-type))))

(ert-deftest tf-search-symbol-defer ()
  "重開有查詢的分頁時先顯示彈窗，空查詢和其他入口不解析文件。"
  (tf-search
    (let (states)
      (setq-local imenu-create-index-function
                  (lambda ()
                    (push (frame-visible-p traceforge-search--frame) states)
                    (list (cons tf-search-method 1))))
      (tf-search-key tf-search-files)
      (tf-search-write tf-search-query)
      (tf-search-key tf-search-actions)
      (tf-search-write tf-search-copy)
      (tf-search-key tf-search-escape)
      (traceforge-actions-execute tf-search-all)
      (tf-search-wait)
      (should-not states)
      (tf-search-entry tf-search-symbols)
      (should (eq traceforge-search--tab 'symbols))
      (tf-search-write tf-search-method)
      (tf-search-key tf-search-escape)
      (insert "!")
      (tf-search-entry tf-search-symbols)
      (tf-search-wait)
      (should (equal states '(t t)))
      (should (= 1 (length (tf-search-symbol-rows)))))))

(ert-deftest tf-search-symbol-interrupt ()
  "第一份索引完成後已有輸入時先讓出操作權，重試沿用第一份索引。"
  (tf-search
    (let ((a 0) (b 0) (unread-command-events nil))
      (setq-local imenu-create-index-function
                  (lambda ()
                    (cl-incf a)
                    (setq unread-command-events (list ?x))
                    (list (cons tf-search-method 1))))
      (traceforge-workbench-open other)
      (setq-local imenu-create-index-function
                  (lambda () (cl-incf b) (list (cons tf-search-method 1))))
      (tf-search-entry tf-search-symbols)
      (should (eq traceforge-search--tab 'symbols))
      (while (read-event nil nil 0.03))
      (tf-search-input tf-search-method)
      (let ((until (+ (float-time) 5)))
        (while (and (zerop a) (< (float-time) until))
          ;; 在第一份索引前排除遲到的視窗事件，不取走索引期間送出的測試輸入。
          (traceforge-search--unschedule)
          (while (read-event nil nil 0.01))
          (traceforge-search--update)))
      (should (= a 1))
      (should (zerop b))
      (should traceforge-search--timer)
      (should-not traceforge-search--items)
      (should (= ?x (read-event nil nil 1)))
      (tf-search-wait)
      (should (= a b 1))
      (should (= 2 (length (tf-search-symbol-rows)))))))

(defun tf-search-disk-change (automatic)
  "檢查外部變更，AUTOMATIC 非 nil 時原本會自動重讀，否則詢問。"
  (tf-search
    (let ((path (expand-file-name tf-search-python-file root))
          (original "# first\n# second\nclass Worker:\n    pass\n")
          (external "a=0\n")
          (query-about-changed-file t)
          (revert-without-query (and automatic (list (regexp-quote tf-search-python-file))))
          (asked 0))
      (with-temp-file path (insert original))
      (traceforge-workbench-open path)
      (let ((target (current-buffer)))
        (traceforge-workbench-open main)
        (tf-search-entry tf-search-classes)
        (tf-search-write tf-search-type)
        (should (= (caddar (tf-search-symbol-rows)) 3))
        (with-temp-file path (insert external))
        (set-file-times path (time-subtract (current-time) 120))
        (should-not (buffer-modified-p target))
        (should-not (verify-visited-file-modtime target))
        (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) (cl-incf asked) t)))
          (tf-search-key tf-search-enter))
        (should (eq target (current-buffer)))
        (should (equal original (buffer-string)))
        (should (zerop asked))
        (should-not (verify-visited-file-modtime target))
        (should (= (point) 24))
        (should (looking-at-p tf-search-type))
        (should-not (buffer-modified-p))
        (should (equal external (with-temp-buffer (insert-file-contents path) (buffer-string))))))))

(defun tf-search-during-open ()
  "切換分頁期間若有其他程式改寫文件，提示重新搜尋且不用過期位置。"
  (tf-search
    (let ((target (tf-search-python)) (open (symbol-function 'traceforge-workbench-open)))
      (traceforge-workbench-open main)
      (tf-search-entry tf-search-classes)
      (tf-search-write tf-search-type)
      (cl-letf (((symbol-function 'traceforge-workbench-open)
                 (lambda (path)
                   (funcall open path)
                   (goto-char (point-max))
                   (insert "!"))))
        (let ((error (should-error (tf-search-key tf-search-enter) :type 'user-error)))
          (should (string-search "重新搜尋" (error-message-string error)))))
      (should-not traceforge-search--frame)
      (should (eq (current-buffer) target))
      (should (= (point) (point-max))))))

(ert-deftest tf-search-symbol-on-disk ()
  "跳轉不載入或覆蓋磁碟上的新版本，開檔中途也須注意文件變動。"
  (tf-search-disk-change nil)
  (tf-search-disk-change t)
  (tf-search-during-open))

(ert-deftest tf-search-symbol-stale ()
  "確認前檔案有新編輯時不跳轉，保留彈窗與查詢並更新結果。"
  (tf-search
    (let ((target (tf-search-python)))
      (traceforge-workbench-open main)
      (tf-search-entry tf-search-classes)
      (should (eq traceforge-search--tab 'classes))
      (tf-search-write tf-search-type)
      (should (= (caddar (tf-search-symbol-rows)) 1))
      (with-current-buffer target (goto-char (point-min)) (insert "\n"))
      (should-error (tf-search-key tf-search-enter) :type 'user-error)
      (should (frame-live-p traceforge-search--frame))
      (should (eq file (window-buffer (traceforge-workbench-editor-window))))
      (tf-search-wait)
      (should (equal (buffer-string) tf-search-type))
      (should (= (caddar (tf-search-symbol-rows)) 2))
      (tf-search-key tf-search-enter)
      (should (eq target (current-buffer)))
      (should (looking-at-p tf-search-type))
      (should-not mark-active))))

(ert-deftest tf-search-symbol-narrow ()
  "點擊類別時解除遮住目標的範圍限制，定位至 Java 類別名稱。"
  (tf-search
    (let ((target (tf-search-source "Sample.java" "public class Worker {\n}\n")))
      (forward-line 1)
      (narrow-to-region (point) (point-max))
      (traceforge-workbench-open main)
      (tf-search-entry tf-search-classes)
      (should (eq traceforge-search--tab 'classes))
      (tf-search-write tf-search-type)
      (should (with-current-buffer target (buffer-narrowed-p)))
      (tf-search-click traceforge-search--results tf-search-type)
      (should (eq home (selected-frame)))
      (should (eq target (window-buffer (selected-window))))
      (with-current-buffer target
        (should-not (buffer-narrowed-p))
        (should (= (point) 14))
        (should (looking-at-p tf-search-type))
        (should (buffer-modified-p))))))

(ert-deftest tf-search-symbol-location ()
  "名稱定位區分大小寫、使用符號邊界、視為純文字，找不到時留在索引位置。"
  (tf-search
    (text-mode)
    (erase-buffer)
    (insert "Read read_all read\naxb a.b\nother\nmissing\n")
    (goto-char (point-min))
    (setq-local imenu-create-index-function
                (lambda () '(("read" . 1) ("a.b" . 20) ("missing" . 30))))
    (dolist (pair '(("read" . 15) ("a.b" . 24) ("missing" . 30)))
      (tf-search-entry tf-search-symbols)
      (should (eq traceforge-search--tab 'symbols))
      (tf-search-write (car pair))
      (tf-search-key tf-search-enter)
      (should (eq file (current-buffer)))
      (should (= (point) (cdr pair))))))

(ert-deftest tf-search-symbol-find ()
  "尋找列跨檔重新選取及後續計數都不得蓋過符號定位。"
  (tf-search
    (let ((target (tf-search-python)))
      (goto-char (point-max))
      (dotimes (_ 1100) (insert "# needle\n"))
      (goto-char (point-min))
      (traceforge-workbench-open main)
      (traceforge-find-mode 1)
      (unwind-protect
          (progn
            (traceforge-find-open)
            (insert "needle")
            (traceforge-workbench-focus)
            (tf-search-entry tf-search-symbols)
            (should (eq traceforge-search--tab 'symbols))
            (tf-search-write tf-search-method)
            (tf-search-key tf-search-enter)
            (should (eq target (current-buffer)))
            (should (looking-at-p tf-search-method))
            (should-not mark-active)
            (should traceforge-find--timer)
            (let ((until (+ (float-time) 5)))
              (while (and traceforge-find--timer (< (float-time) until))
                (read-event nil nil 0.02)))
            (should-not traceforge-find--timer)
            (should (= (length traceforge-find--hits) 1100))
            (should (looking-at-p tf-search-method))
            (should-not mark-active))
        (traceforge-find-mode -1)))))

(ert-deftest tf-search-symbol-no-rg ()
  "檔案列舉失敗不影響符號，切換到符號分頁不再顯示列舉錯誤。"
  (tf-search
    (tf-search-python)
    (cl-letf (((symbol-function 'traceforge-text-search-program) (lambda () nil)))
      (traceforge-actions-execute tf-search-all)
      (tf-search-write tf-search-method)
      (should (string-search tf-search-missing (tf-search-screen)))
      (should (string-search tf-search-method (tf-search-screen)))
      (tf-search-click traceforge-search--header "Symbols")
      (tf-search-wait)
      (should-not (string-search tf-search-missing (tf-search-screen)))
      (should (string-search tf-search-method (tf-search-screen))))))

(ert-deftest tf-search-symbol-external ()
  "專案外的分頁也能跳轉，缺少檔案時保留彈窗與原分頁。"
  (tf-search
    (let ((outside (make-temp-file "tf-other-" nil ".py" "class Worker:\n    pass\n")))
      (unwind-protect
          (progn
            (traceforge-workbench-open outside)
            (traceforge-workbench-open main)
            (tf-search-entry tf-search-classes)
            (should (eq traceforge-search--tab 'classes))
            (tf-search-write tf-search-type)
            (should (equal (tf-search-symbol-rows)
                           (list (list tf-search-type (file-name-nondirectory outside) 1))))
            (delete-file outside)
            (should-error (tf-search-key tf-search-enter) :type 'user-error)
            (should (frame-live-p traceforge-search--frame))
            (should (eq file (window-buffer (traceforge-workbench-editor-window)))))
        (when (file-exists-p outside) (delete-file outside))))))

(ert-deftest tf-search-symbol-actions ()
  "由 Actions 找到預設鍵並執行名稱對應的入口。"
  (tf-search
    (tf-search-key tf-search-actions)
    (tf-search-write tf-search-symbol-id)
    (should (string-search "Go to Symbol…" (tf-search-screen)))
    (should (string-search "Ctrl+Alt+Shift+N" (tf-search-screen)))
    (tf-search-key tf-search-enter)
    (should (eq traceforge-search--tab 'symbols))))

(defconst tf-search-page 950 "繁體中文系統字碼頁。")
(defconst tf-search-path-error "系統字碼頁" "路徑無法表示的診斷。")
(defconst tf-search-unicode-dir "目錄 😀 𠮷" "需要短名的目錄。")
(defconst tf-search-accent "caféx" "不能在繁中系統字碼頁往返的短目錄名。")

(defun tf-search-check-fallback (diagnostic)
  "驗證列舉未執行且顯示 DIAGNOSTIC，動作和最近檔案仍可用。"
  (let ((started nil))
    (cl-letf (((symbol-function 'make-process)
               (lambda (&rest _) (setq started t) (signal 'file-error '("不該啟動")))))
      (tf-search-key tf-search-files)
      (tf-search-write tf-search-query)
      (should-not started)
      (should (frame-live-p traceforge-search--frame))
      (should-not (tf-search-paths))
      (should (string-search diagnostic (tf-search-screen)))
      (tf-search-key tf-search-actions)
      (tf-search-write tf-search-copy)
      (should (string-search tf-search-copy (tf-search-screen)))
      (tf-search-key tf-search-recent)
      (tf-search-wait)
      (should (tf-search-paths)))))

(ert-deftest tf-search-directory-missing ()
  "目錄已消失時保留彈窗並提示列舉失敗。"
  (tf-search
    (tf-search-history other third main)
    (let ((missing (file-name-as-directory (expand-file-name "gone" root))))
      (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () missing)))
        (tf-search-check-fallback tf-search-failed)))))

(ert-deftest tf-search-directory-unavailable ()
  "無短名或短名仍無法往返時，不啟動行程。"
  (tf-search
    (tf-search-history other third main)
    (let* ((w32-ansi-code-page tf-search-page)
           (folder (file-name-as-directory (expand-file-name tf-search-accent root))))
      (make-directory folder)
      (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () folder)))
        (dolist (name (list nil folder))
          (cl-letf (((symbol-function 'w32-short-file-name) (lambda (_) name)))
            (tf-search-check-fallback tf-search-path-error)
            (tf-search-key tf-search-escape)))))))

(ert-deftest tf-search-directory-neighbor ()
  "實際的 caféx 旁有 cafex 時，不允許查錯專案。"
  (skip-unless (= w32-ansi-code-page tf-search-page))
  (tf-search
    (tf-search-history other third main)
    (let ((folder (file-name-as-directory (expand-file-name tf-search-accent root))))
      (make-directory folder)
      (tf-search-create root (concat "cafex/" tf-search-other))
      (skip-unless (string-search tf-search-accent (or (w32-short-file-name folder) "")))
      (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () folder)))
        (tf-search-check-fallback tf-search-path-error)))))

(ert-deftest tf-search-directory-long ()
  "Windows 提供可用的短名時，搜尋、顯示和開啟仍使用完整原名。"
  (skip-unless (= w32-ansi-code-page tf-search-page))
  (let ((outer (make-temp-file "tf-name-" t)))
    (unwind-protect
        (let ((temporary-file-directory (file-name-as-directory (expand-file-name tf-search-unicode-dir outer))))
          (make-directory temporary-file-directory)
          (let ((short (w32-short-file-name temporary-file-directory)))
            (skip-unless (and short (equal short (decode-coding-string
                                                   (encode-coding-string short 'cp950) 'cp950)))))
          (tf-search
            (tf-search-key tf-search-files)
            (tf-search-write tf-search-query)
            (should (equal (tf-search-paths) (list other third)))
            (should (string-search tf-search-query (tf-search-screen)))
            (tf-search-key tf-search-enter)
            (should (equal buffer-file-name other))
            (should (string-search tf-search-unicode-dir buffer-file-name))))
      (delete-directory outer t))))

(ert-deftest tf-search-setup-failure ()
  "查詢欄啟用模式失敗時釋放全部內容，仍可重開。"
  (tf-search
    (let ((origin (selected-window)) (failure "查詢欄初始化中斷") input header results)
      (let ((text-mode-hook
             (list (lambda ()
                     (when (string-prefix-p " *Search Input*" (buffer-name))
                       (setq input (current-buffer) header traceforge-search--header
                             results traceforge-search--results)
                       (error "%s" failure))))))
        (should (equal failure (error-message-string (should-error (traceforge-search-open 'files))))))
      (should (eq origin (selected-window)))
      (should-not traceforge-search--frame)
      (dolist (buffer (list input header results))
        (should (bufferp buffer))
        (should-not (buffer-live-p buffer)))
      (traceforge-search-open 'all)
      (should (frame-live-p traceforge-search--frame))
      (should (eq traceforge-search--query (current-buffer))))))

(ert-deftest tf-search-replaced ()
  "另一個共用彈窗取代導覽時，立刻停止列舉和重繪，清除內容但保留上次查詢。"
  (tf-search
    (tf-search-key tf-search-files)
    (cl-letf (((symbol-function 'traceforge-search--enumerate)
               (lambda (_program _directory)
                 (make-pipe-process :name "tf-enumeration" :buffer nil :noquery t))))
      (tf-search-input tf-search-query))
    (traceforge-search--schedule)
    (let ((buffers (list traceforge-search--header traceforge-search--query traceforge-search--results))
          (timer traceforge-search--timer) (process traceforge-search--process)
          (frame (selected-frame)) replacement)
      (should (process-live-p process))
      (should (memq timer timer-list))
      (should (cl-every #'buffer-live-p buffers))
      (unwind-protect
          (progn
            (setq replacement (traceforge-popup-create "Other" #'ignore #'ignore))
            (should-not (frame-live-p frame))
            (should (eq home (frame-parent replacement)))
            (should-not (process-live-p process))
            (should-not (memq timer timer-list))
            (should-not (seq-some #'buffer-live-p buffers))
            (should-not traceforge-search--frame)
            (should-not traceforge-search--origin)
            (traceforge-search-open 'files)
            (should-not (frame-live-p replacement))
            (should (equal tf-search-query (buffer-string))))
        (when (frame-live-p replacement) (traceforge-popup-close replacement))))))

(defconst tf-search-tool-id "ActivateFindToolWindow" "測試下方工具的動作。")
(defconst tf-search-tool-name "Find" "測試下方工具顯示名稱。")
(defconst tf-search-tool-key "M-3" "下方工具預設鍵。")
(defconst tf-search-tool-label "Alt+3" "下方工具預設按鍵標籤。")

(defmacro tf-search-tool (name &rest body)
  "在獨立工作台登記兩欄工具 NAME，執行 BODY。"
  (declare (indent 1))
  `(tf-search
     (let ((panel (generate-new-buffer " tf-results"))
           (preview (generate-new-buffer " tf-preview")))
       (unwind-protect
           (progn
             (dolist (pane (list panel preview))
               (with-current-buffer pane
                 (insert "first\nsecond")
                 (special-mode)))
             (traceforge-actions-register
              tf-search-tool-id
              (lambda () (interactive) (traceforge-workbench-toggle-bottom tf-search-tool-id panel preview))
              (list :keys (list tf-search-tool-key)))
             (traceforge-workbench-register-bottom tf-search-tool-id ,name "Q")
             ,@body)
         (traceforge-search-close)
         (traceforge-workbench-unregister-bottom tf-search-tool-id)
         (traceforge-actions-unregister tf-search-tool-id)
         (kill-buffer panel)
         (kill-buffer preview)))))

(defun tf-search-tool-select ()
  "在最近清單中用鍵盤選取第二個工具。"
  (tf-search-key tf-search-recent)
  (tf-search-key tf-search-left)
  (tf-search-key tf-search-down)
  (should (equal (traceforge-search--selected) (cons 'tool tf-search-tool-id))))

(ert-deftest tf-search-recent-bottom-list ()
  "收合後下方工具位於 Project 與外掛之間，篩選不移除工具，註銷後不再列出。"
  (tf-search-tool tf-search-tool-name
    (traceforge-actions-register tf-search-plugin #'ignore nil)
    (unwind-protect
        (cl-letf (((symbol-function 'traceforge-plugins-tools)
                   (lambda () (list (list "Extra Pane" 'right tf-search-plugin)))))
          (tf-search-key tf-search-tool-key)
          (tf-search-key tf-search-tool-key)
          (should-not (get-buffer-window panel))
          (tf-search-key tf-search-recent)
          (dotimes (_ 2)
            (let ((screen (tf-search-screen)))
              (should (string-search tf-search-tool-name screen))
              (should (< (string-search "Project" screen) (string-search tf-search-tool-name screen)
                         (string-search "Extra Pane" screen))))
            (tf-search-key tf-search-recent))
          (tf-search-key tf-search-escape)
          (traceforge-workbench-unregister-bottom tf-search-tool-id)
          (tf-search-key tf-search-recent)
          (should-not (string-search tf-search-tool-name (tf-search-screen)))
          (should (string-search "Extra Pane" (tf-search-screen)))
          (tf-search-key tf-search-escape))
      (traceforge-actions-unregister tf-search-plugin))))

(ert-deftest tf-search-recent-bottom-focus ()
  "從主欄或預覽再選同一工具都會聚焦主欄，保留游標位置。"
  (tf-search-tool tf-search-tool-name
    (tf-search-key tf-search-tool-key)
    (goto-char (point-min))
    (forward-line 1)
    (let ((position (point)))
      (dolist (pane (list panel preview))
        (select-window (get-buffer-window pane))
        (tf-search-tool-select)
        (tf-search-key tf-search-enter)
        (should (eq home (selected-frame)))
        (should (eq panel (current-buffer)))
        (should (get-buffer-window preview))
        (should (= position (point)))))))

(ert-deftest tf-search-recent-bottom-keys ()
  "左側列出目前第一組鍵位，改綁後重開立即反映，點鍵位會開啟工具。"
  (tf-search-tool tf-search-tool-name
    (tf-search-key tf-search-recent)
    (should (string-search "Alt+1" (tf-search-screen)))
    (should (string-search tf-search-tool-label (tf-search-screen)))
    (tf-search-key tf-search-escape)
    (traceforge-actions-copy tf-search-profile)
    (traceforge-actions-bind tf-search-tool-id '("C-k C-j" "M-3"))
    (tf-search-key tf-search-recent)
    (should-not (string-search tf-search-tool-label (tf-search-screen)))
    (tf-search-click traceforge-search--results "Ctrl+K, Ctrl+J")
    (should (eq home (selected-frame)))
    (should (eq panel (current-buffer)))))

(ert-deftest tf-search-recent-bottom-unbound ()
  "解除鍵位後仍可用滑鼠和 Enter 開啟。"
  (tf-search-tool tf-search-tool-name
    (traceforge-actions-copy tf-search-profile)
    (traceforge-actions-bind tf-search-tool-id nil)
    (tf-search-key tf-search-recent)
    (should-not (string-search tf-search-tool-label (tf-search-screen)))
    (tf-search-click traceforge-search--results tf-search-tool-name)
    (should (eq panel (current-buffer)))
    (traceforge-workbench-hide-bottom tf-search-tool-id)
    (tf-search-tool-select)
    (tf-search-key tf-search-enter)
    (should (eq panel (current-buffer)))))

(defun tf-search-tool-x (label end)
  "取得 LABEL 的起始實體像素位置，END 非 nil 時取文字結束位置。"
  (redisplay t)
  (with-current-buffer traceforge-search--results
    (save-excursion
      (goto-char (point-min))
      (should (search-forward label nil t))
      (car (posn-x-y (posn-at-point (if end (point) (match-beginning 0))
                                    (get-buffer-window (current-buffer))))))))

(defun tf-search-tool-styles (label)
  "讀取結果清單中 LABEL 第一個字的樣式。"
  (with-current-buffer traceforge-search--results
    (save-excursion
      (goto-char (point-min))
      (should (search-forward label nil t))
      (ensure-list (get-text-property (match-beginning 0) 'face)))))

(ert-deftest tf-search-recent-bottom-selection ()
  "按鍵標籤靠右、選取時與名稱同色，底部提示跟著工具和檔案切換。"
  (tf-search-tool tf-search-tool-name
    (tf-search-key tf-search-recent)
    (tf-search-dimension (tf-search-tool-x tf-search-tool-label t) 188)
    (should (memq 'shadow (tf-search-tool-styles tf-search-tool-label)))
    (tf-search-key tf-search-left)
    (tf-search-key tf-search-down)
    (should (equal "Activate tool window: Find" (tf-search-footer)))
    (let ((keys (tf-search-tool-styles tf-search-tool-label)))
      (should (memq 'highlight keys))
      (should-not (memq 'shadow keys))
      (should (equal keys (tf-search-tool-styles tf-search-tool-name))))
    (tf-search-key "<right>")
    (should (equal main (tf-search-footer)))))

(ert-deftest tf-search-recent-bottom-wide-key ()
  "過寬的快捷鍵不顯示，完整保留工具名稱和右欄位置。"
  (tf-search-tool tf-search-tool-name
    (traceforge-workbench-open other)
    (traceforge-actions-copy tf-search-profile)
    (traceforge-actions-bind tf-search-tool-id '("C-M-S-<f10> C-M-S-<f11>"))
    (tf-search-key tf-search-recent)
    (should (string-search tf-search-tool-name (tf-search-screen)))
    (should-not (string-search "Ctrl+" (tf-search-screen)))
    (tf-search-dimension (tf-search-tool-x tf-search-main nil) 211)))

(ert-deftest tf-search-recent-bottom-wide-name ()
  "名稱過寬時省略末端，右欄位置不變，點擊截短名稱仍可開啟。"
  (let ((name (make-string 36 ?W)))
    (tf-search-tool name
      (traceforge-workbench-open other)
      (tf-search-key tf-search-recent)
      (should (string-search "WWW…" (tf-search-screen)))
      (should-not (string-search name (tf-search-screen)))
      (should-not (string-search tf-search-tool-label (tf-search-screen)))
      (should (<= (tf-search-tool-x "WWW…" t) (traceforge-popup-px 195)))
      (tf-search-dimension (tf-search-tool-x tf-search-main nil) 211)
      (tf-search-click traceforge-search--results "WWW…")
      (should (eq panel (current-buffer))))))

(ert-deftest tf-search-recent-plugin-name ()
  "外掛名稱去除樣式並排成單行，不改動作、鍵位、底部文字和檔案欄位置。"
  (tf-search
    (let* ((style '(:height 500 :foreground "red"))
           (name (propertize "Foo\n\tBar" 'face style))
           (entries (list (list name 'right tf-search-plugin)))
           (calls 0))
      (traceforge-workbench-open other)
      (traceforge-actions-register tf-search-plugin (lambda () (interactive) (cl-incf calls))
                                   '(:keys ("M-5")))
      (unwind-protect
          (cl-letf (((symbol-function 'traceforge-plugins-tools) (lambda () entries)))
            (tf-search-key tf-search-recent)
            (should (string-search "Foo Bar" (tf-search-screen)))
            (should (= (cl-count ?\n (tf-search-screen)) 2))
            (should-not (tf-search-tool-styles "Foo Bar"))
            (tf-search-dimension (tf-search-tool-x "Alt+5" t) 188)
            (tf-search-dimension (tf-search-tool-x tf-search-main nil) 211)
            (tf-search-key tf-search-left)
            (tf-search-key tf-search-down)
            (should (equal "Activate tool window: Foo Bar" (tf-search-footer)))
            (tf-search-key tf-search-enter)
            (should (= calls 1))
            (tf-search-key tf-search-recent)
            (tf-search-click traceforge-search--results "Foo Bar")
            (should (= calls 2))
            (should (equal "Foo\n\tBar" (caar entries)))
            (should (equal style (get-text-property 0 'face (caar entries)))))
        (traceforge-actions-unregister tf-search-plugin)))))

(ert-deftest tf-search-select-auto ()
  "自動全選後按 End，再輸入會追加文字。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-files)
    (should (equal tf-search-query (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-search-query "x") (buffer-string)))))

(ert-deftest tf-search-select-manual ()
  "查詢欄 Ctrl+A 後可按 End 追加文字。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-files)
    (should (equal tf-search-query (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (kbd "<end> C-a <end> x"))
    (should (equal (concat tf-search-query "x") (buffer-string)))))

(ert-deftest tf-search-select-switch ()
  "自動全選後切回工作台，接著輸入可直接取代查詢。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-files)
    (should (equal tf-search-query (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (vector (list 'switch-frame home)))
    (should (use-region-p))
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-search-replace-undo ()
  "鍵入取代自動全選的查詢後，按一次復原可還原原文。"
  (tf-search
    (tf-search-key tf-search-files)
    (tf-search-write tf-search-query)
    (tf-search-key tf-search-escape)
    (tf-search-key tf-search-files)
    (should (equal tf-search-query (buffer-string)))
    (should (use-region-p))
    (undo-boundary)
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))
    (undo-boundary)
    (execute-kbd-macro (kbd "C-z"))
    (should (equal tf-search-query (buffer-string)))))

(defun tf-search-run ()
  "在原生視窗執行全域導覽測試。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 185 49)
  (let ((stats (ert-run-tests-batch "^tf-search-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-search-run 95)
