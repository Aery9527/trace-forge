;;; code-mereology-leaf: lisp/sd-leaf-find-in-path.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-find-in-path)

(defconst tf-path-welcome "Welcome" "初始檔案的第一行。")
(defconst tf-path-hint "Type search query to find in files" "尚未輸入時的提示。")
(defconst tf-path-count "4 matches in 1 file" "預設單字的命中總數。")
(defconst tf-path-project "M-1" "聚焦專案樹。")
(defconst tf-path-paste "C-v" "貼上快捷鍵。")
(defconst tf-path-id "FindInPath" "跨檔搜尋入口。")
(defconst tf-path-key "C-S-f" "搜尋快捷鍵。")
(defconst tf-path-escape "<escape>" "取消快捷鍵。")
(defconst tf-path-enter "<return>" "開啟結果的按鍵。")
(defconst tf-path-down "<down>" "向下選取。")
(defconst tf-path-tab "<tab>" "前往下一欄。")
(defconst tf-path-word "orbit" "文字查詢。")
(defconst tf-path-line "第一行 orbit 和 orbit" "同一行有兩個命中的測試文字。")
(defconst tf-path-empty "Nothing found" "無結果提示。")
(defconst tf-path-filename "資料 甲.txt" "子目錄內的檔案名稱。")
(defconst tf-path-text (concat "開頭\n" tf-path-line "\norbital\nORBIT\n結尾\n") "命中分布在三行。")
(defconst tf-path-mask "*.txt" "只查文字檔。")
(defconst tf-path-missing "找不到的值" "無命中的查詢。")
(defconst tf-path-changed "已變更" "過期位置提示。")

(defun tf-path-create (path text)
  "以 UTF-8 在 PATH 寫入 TEXT。"
  (let ((coding-system-for-write 'utf-8-unix))
    (with-temp-file path (insert text)))
  path)

(defmacro tf-path (&rest body)
  "在具備工作台、初始文件和子目錄的臨時專案執行 BODY。"
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-搜尋 " t)))
          (folder (file-name-as-directory (expand-file-name "子 目錄" root)))
          (main (tf-path-create (expand-file-name "README.md" root) "Welcome\n第二行\n"))
          (file (expand-file-name tf-path-filename folder))
          (home (selected-frame)) (original (traceforge-actions-snapshot))
          (create-lockfiles nil) (make-backup-files nil) (transient-mark-mode t)
          (kill-ring nil) (kill-ring-yank-pointer nil) (last-command nil)
          (interprogram-cut-function nil) (interprogram-paste-function nil))
     (unwind-protect
         (progn
           (make-directory folder)
           (tf-path-create file tf-path-text)
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-editing-mode 1)
           (traceforge-workbench-start root (find-file-noselect main))
           (traceforge-find-in-path-mode 1)
           ,@body)
       (when traceforge-find-in-path-mode (traceforge-find-in-path-mode -1))
       (select-frame home)
       (let ((tabs (traceforge-workbench-tabs)))
         (traceforge-workbench-stop)
         (dolist (buffer tabs)
           (with-current-buffer buffer (set-buffer-modified-p nil))
           (kill-buffer buffer)))
       (traceforge-editing-mode -1)
       (traceforge-actions-restore original)
       (traceforge-actions-mode -1)
       (delete-directory root t))))

(defun tf-path-key (key)
  "在目前焦點執行 KEY。"
  (let ((this-command (key-binding (kbd key))))
    (should (commandp this-command))
    (undo-boundary)
    (call-interactively this-command)
    (setq last-command this-command)))

(defun tf-path-wait-for (predicate)
  "等候 PREDICATE 成立，同時處理 Windows 視窗事件。"
  (let ((until (+ (float-time) 6)))
    (while (and (not (funcall predicate)) (< (float-time) until))
      (read-event nil nil 0.02))
    (should (funcall predicate))
    (redisplay t)))

(defun tf-path-wait ()
  "等候查詢與預覽結束。"
  (tf-path-wait-for (lambda () (not (or traceforge-find-in-path--job traceforge-find-in-path--timer traceforge-find-in-path--preview-timer)))))

(defun tf-path-buffer (role)
  "取得 ROLE 的緩衝區。"
  (let ((buffer (alist-get role traceforge-find-in-path--buffers)))
    (should (buffer-live-p buffer))
    buffer))

(defun tf-path-text (role)
  "讀取 ROLE 的純文字。"
  (with-current-buffer (tf-path-buffer role)
    (buffer-substring-no-properties (point-min) (point-max))))

(defun tf-path-focused (role)
  "確認焦點在 ROLE 欄位。"
  (should (eq (selected-frame) traceforge-find-in-path--frame))
  (should (eq (window-buffer) (tf-path-buffer role))))

(defun tf-path-input (text)
  "直接替換目前輸入欄內容為 TEXT，不等待搜尋。"
  (deactivate-mark)
  (erase-buffer)
  (insert text)
  (undo-boundary))

(defun tf-path-search (&optional text)
  "開啟跨檔搜尋並查詢 TEXT，省略時搜尋預設單字。"
  (tf-path-key tf-path-key)
  (tf-path-input (or text tf-path-word))
  (tf-path-wait))

(defun tf-path-event (buffer pos key)
  "依 BUFFER 的 POS 位置實際鍵位表發送滑鼠 KEY。"
  (let* ((window (get-buffer-window buffer t))
         (event (list key (list window pos '(1 . 1) 0)))
         (cmd (with-current-buffer buffer (key-binding (vector key) nil nil pos)))
         (last-input-event event))
    (should window)
    (should (commandp cmd))
    (call-interactively cmd nil (vector event))))

(defun tf-path-click (control)
  "點擊畫面上標記為 CONTROL 的控制項。"
  (let ((target (cl-loop for (_ . buffer) in traceforge-find-in-path--buffers
                         for pos = (with-current-buffer buffer
                                     (text-property-any (point-min) (point-max)
                                                        'traceforge-control control))
                         when pos return (cons buffer pos))))
    (should target)
    (tf-path-event (car target) (cdr target) 'mouse-1)))

(defun tf-path-result (text &optional double)
  "點擊含有 TEXT 的結果，DOUBLE 指定雙擊。"
  (let* ((buffer (tf-path-buffer 'results))
         (pos (with-current-buffer buffer
                (save-excursion
                  (goto-char (point-min))
                  (let ((case-fold-search nil)) (1- (search-forward text)))))))
    (tf-path-event buffer pos 'mouse-1)
    (when double (tf-path-event buffer pos 'double-mouse-1))))

(defun tf-path-selected ()
  "回傳目前欄位中的選取文字。"
  (should (use-region-p))
  (buffer-substring-no-properties (region-beginning) (region-end)))

(defun tf-path-has (role text)
  "確認 ROLE 中出現 TEXT。"
  (should (string-search text (tf-path-text role))))

(ert-deftest tf-find-in-path-entry ()
  "預設入口能重複啟停，停用後清除上次輸入與子視窗。"
  (tf-path
    (traceforge-find-in-path-mode 1)
    (should (eq 'global (cdr (assoc tf-path-id (traceforge-actions-catalog)))))
    (should (equal (traceforge-actions-keys tf-path-id) (list tf-path-key)))
    (tf-path-key tf-path-key)
    (tf-path-focused 'query)
    (tf-path-has 'header "Find in Files")
    (tf-path-has 'results tf-path-hint)
    (should-not traceforge-find-in-path--job)
    (should-not traceforge-find-in-path--timer)
    (tf-path-input tf-path-word)
    (traceforge-find-in-path-mode -1)
    (traceforge-find-in-path-mode -1)
    (should-not traceforge-find-in-path--frame)
    (should-not (assoc tf-path-id (traceforge-actions-catalog)))
    (should-error (traceforge-find-in-path-open) :type 'user-error)
    (traceforge-find-in-path-mode 1)
    (tf-path-key tf-path-key)
    (should (string-empty-p (tf-path-text 'query)))))

(ert-deftest tf-find-in-path-conflict ()
  "啟用失敗不能移除他人的同名動作，也不能在沒有工作台時啟用。"
  (tf-path
    (traceforge-find-in-path-mode -1)
    (traceforge-actions-register tf-path-id #'ignore nil)
    (unwind-protect
        (progn
          (should-error (traceforge-find-in-path-mode 1) :type 'user-error)
          (should-not traceforge-find-in-path-mode)
          (should (assoc tf-path-id (traceforge-actions-catalog))))
      (traceforge-actions-unregister tf-path-id))
    (traceforge-workbench-stop)
    (kill-buffer (get-file-buffer main))
    (should-error (traceforge-find-in-path-mode 1) :type 'user-error)
    (should-not traceforge-find-in-path-mode)
    (should-not (assoc tf-path-id (traceforge-actions-catalog)))))

(ert-deftest tf-find-in-path-scheme ()
  "個人鍵位在主視窗與彈窗均生效，重按保留結果並全選查詢。"
  (tf-path
    (traceforge-actions-copy "自訂")
    (let ((key "C-S-<f7>"))
      (traceforge-actions-bind tf-path-id (list key))
      (tf-path-key key)
      (tf-path-input tf-path-word)
      (tf-path-wait)
      (let ((frame traceforge-find-in-path--frame) (results (tf-path-text 'results)))
        (should (string-search tf-path-line results))
        (tf-path-key key)
        (should (eq frame traceforge-find-in-path--frame))
        (tf-path-focused 'query)
        (should (equal (tf-path-selected) tf-path-word))
        (should (equal results (tf-path-text 'results)))
        (should-not traceforge-find-in-path--timer)))))

(ert-deftest tf-find-in-path-selection ()
  "單行選取優先，多行選取沿用上次查詢，取消保留原選取。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-key)
    (should (equal (tf-path-selected) tf-path-welcome))
    (tf-path-input tf-path-word)
    (tf-path-key tf-path-escape)
    (should (equal (tf-path-selected) tf-path-welcome))
    (push-mark (point-max) t t)
    (tf-path-key tf-path-key)
    (should (equal (tf-path-selected) tf-path-word))
    (tf-path-key tf-path-escape)
    (deactivate-mark)
    (tf-path-key tf-path-key)
    (should (equal (tf-path-selected) tf-path-word))))

(ert-deftest tf-find-in-path-editing ()
  "欄內保留單行剪貼與復原，攔截背景關檔和整行複製。"
  (tf-path
    (tf-path-key tf-path-key)
    (tf-path-input tf-path-word)
    (tf-path-key "C-a")
    (kill-new "甲\n乙")
    (should-error (tf-path-key tf-path-paste) :type 'user-error)
    (should (equal tf-path-word (tf-path-selected)))
    (tf-path-key "C-c")
    (tf-path-key "C-x")
    (should (string-empty-p (buffer-string)))
    (tf-path-key tf-path-paste)
    (should (equal tf-path-word (buffer-string)))
    (tf-path-key "C-z")
    (should (string-empty-p (buffer-string)))
    (tf-path-key "C-S-z")
    (tf-path-key "C-d")
    (tf-path-key "C-<f4>")
    (should (equal tf-path-word (buffer-string)))
    (should (equal (list (get-file-buffer main)) (traceforge-workbench-tabs)))))

(ert-deftest tf-find-in-path-project ()
  "從樹中的子目錄檔案開啟時用該目錄，回編輯器保留範圍和查詢。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-project)
    (tf-path-key tf-path-down)
    (tf-path-key "<right>")
    (tf-path-key tf-path-down)
    (tf-path-key tf-path-key)
    (should (string-empty-p (tf-path-text 'query)))
    (should (equal folder (tf-path-text 'directory)))
    (tf-path-input tf-path-word)
    (tf-path-key tf-path-escape)
    (should (equal folder (traceforge-workbench-selected-directory)))
    (tf-path-key tf-path-escape)
    (deactivate-mark)
    (tf-path-key tf-path-key)
    (should (equal tf-path-word (tf-path-selected)))
    (tf-path-key tf-path-tab)
    (tf-path-focused 'directory)
    (should (equal folder (tf-path-text 'directory)))
    (should-not (get-file-buffer file))))

(ert-deftest tf-find-in-path-folder ()
  "目錄瀏覽取消保留值，確認後接受含空白與繁中的路徑，兩次都回到目錄欄。"
  (tf-path
    (tf-path-key tf-path-key)
    (tf-path-click 'directory)
    (should (equal root (tf-path-text 'directory)))
    (cl-letf (((symbol-function 'x-file-dialog) (lambda (&rest _) (signal 'quit nil))))
      (tf-path-click 'browse))
    (tf-path-focused 'directory)
    (should (equal root (tf-path-text 'directory)))
    (cl-letf (((symbol-function 'x-file-dialog) (lambda (&rest args) (should (nth 4 args)) folder)))
      (tf-path-click 'browse))
    (tf-path-focused 'directory)
    (should (equal folder (tf-path-text 'directory)))))

(ert-deftest tf-find-in-path-options ()
  "選項送出正確條件，遮罩和路徑是獨立欄位，關窗再開保留各值。"
  (tf-path
    (let (requests)
      (cl-letf (((symbol-function 'traceforge-text-search-start)
                 (lambda (request done)
                   (push request requests)
                   (run-at-time 0 nil done '(:count 0 :skipped 0)))))
        (tf-path-search)
        (should (equal (car requests)
                       (make-traceforge-text-request :directory root :query tf-path-word :limit 100)))
        (dolist (name '(case word regexp directory recursive mask)) (tf-path-click name))
        (tf-path-focused 'mask)
        (should (equal "*.java" (tf-path-text 'mask)))
        (tf-path-input tf-path-mask)
        (tf-path-key tf-path-tab)
        (tf-path-focused 'query)
        (tf-path-key tf-path-tab)
        (tf-path-focused 'directory)
        (tf-path-input folder)
        (tf-path-key "<backtab>")
        (tf-path-focused 'query)
        (tf-path-wait)
        (should (equal (car requests)
                       (make-traceforge-text-request :directory folder :query tf-path-word :limit 100
                                                     :case-sensitive t :word t :regexp t
                                                     :top-only t :mask tf-path-mask)))
        (tf-path-key tf-path-escape)
        (tf-path-key tf-path-key)
        (tf-path-wait)
        (should (equal (car requests) (cadr requests)))
        (tf-path-click 'project)
        (tf-path-wait)
        (should (equal root (traceforge-text-request-directory (car requests))))
        (should-not (traceforge-text-request-top-only (car requests)))
        (dolist (name '(case word regexp mask)) (tf-path-click name))
        (tf-path-wait)
        (should (equal (car requests) (car (last requests))))))))

(ert-deftest tf-find-in-path-disabled ()
  "未支援的控制項說明停用，不改變查詢、條件或結果。"
  (tf-path
    (tf-path-search)
    (let ((results (tf-path-text 'results)))
      (dolist (key '(module scope newline filter pin new-tab find-window))
        (tf-path-click key)
        (tf-path-has 'footer "尚未支援"))
      (should (equal tf-path-word (tf-path-text 'query)))
      (should (equal results (tf-path-text 'results)))
      (should-not traceforge-find-in-path--timer)
      (tf-path-focused 'query))))

(ert-deftest tf-find-in-path-pending ()
  "延後查詢，更新期間舊結果只供檢視，錯誤不得留下舊清單或預覽。"
  (tf-path
    (tf-path-search)
    (let ((before (tf-path-text 'results)) (preview (tf-path-text 'preview)) callback)
      (cl-letf (((symbol-function 'traceforge-text-search-start)
                 (lambda (_request done) (setq callback done) 'pending)))
        (goto-char (point-max))
        (insert "x")
        (should (timerp traceforge-find-in-path--timer))
        (should-not callback)
        (should-not (string-search "matches" (tf-path-text 'header)))
        (tf-path-wait-for (lambda () callback))
        (should (equal before (tf-path-text 'results)))
        (should (equal preview (tf-path-text 'preview)))
        (tf-path-has 'footer "更新")
        (tf-path-key tf-path-enter)
        (tf-path-result tf-path-line t)
        (tf-path-focused 'query)
        (should-not (get-file-buffer file))
        (funcall callback '(:problem failed :message "讀取中斷" :skipped 0 :count 0))
        (tf-path-wait)
        (tf-path-has 'results "讀取中斷")
        (should-not (string-search tf-path-line (tf-path-text 'results)))
        (should (string-empty-p (tf-path-text 'preview)))))))

(ert-deftest tf-find-in-path-cancel ()
  "下一次編輯立刻停止上次工作，已取消和關閉後的回呼都不能改變新視窗。"
  (tf-path
    (let (callbacks stopped)
      (cl-letf (((symbol-function 'traceforge-text-search-start)
                 (lambda (_request done) (push done callbacks) (length callbacks)))
                ((symbol-function 'traceforge-text-search-cancel)
                 (lambda (job) (push job stopped))))
        (tf-path-key tf-path-key)
        (tf-path-input tf-path-word)
        (tf-path-wait-for (lambda () traceforge-find-in-path--job))
        (insert "s")
        (should (equal stopped '(1)))
        (tf-path-wait-for (lambda () (= (length callbacks) 2)))
        (funcall (cadr callbacks) '(:problem failed :message "過期任務"))
        (should (equal 2 traceforge-find-in-path--job))
        (tf-path-key tf-path-escape)
        (should (equal stopped '(2 1)))
        (tf-path-key tf-path-key)
        (tf-path-click 'clear)
        (funcall (car callbacks) '(:problem failed :message "已關閉"))
        (should-not traceforge-find-in-path--timer)
        (should-not traceforge-find-in-path--job)
        (should (string-empty-p (tf-path-text 'query)))
        (tf-path-has 'results tf-path-hint)
        (should (string-empty-p (tf-path-text 'preview)))))))

(ert-deftest tf-find-in-path-clear ()
  "清空立即清除計數、結果與預覽，單純空格則有意義。"
  (tf-path
    (tf-path-search " ")
    (tf-path-has 'results tf-path-line)
    (tf-path-click 'clear)
    (tf-path-focused 'query)
    (should-not (string-search "matches" (tf-path-text 'header)))
    (should-not (string-search tf-path-line (tf-path-text 'results)))
    (should-not traceforge-find-in-path--timer)
    (should (string-empty-p (tf-path-text 'preview)))))

(ert-deftest tf-find-in-path-release ()
  "被其他彈窗取代時撤銷待查詢計時器並清理所有緩衝區。"
  (tf-path
    (tf-path-key tf-path-key)
    (tf-path-input tf-path-word)
    (let ((timer traceforge-find-in-path--timer) (buffers (mapcar #'cdr traceforge-find-in-path--buffers)) other)
      (should (memq timer timer-list))
      (should (seq-every-p #'buffer-live-p buffers))
      (unwind-protect
          (progn
            (setq other (traceforge-popup-create "Test" #'ignore #'ignore))
            (should-not (memq timer timer-list))
            (should-not traceforge-find-in-path--frame)
            (should-not (seq-some #'buffer-live-p buffers)))
        (when (frame-live-p other) (traceforge-popup-close other))))))

(ert-deftest tf-find-in-path-build-error ()
  "建立第二個輸入欄中斷時無殘留，之後仍可重開。"
  (tf-path
    (let ((origin (selected-window)) (failure "第二欄失敗") fields)
      (let ((text-mode-hook
             (list (lambda ()
                     (push (current-buffer) fields)
                     (when (= 2 (length fields)) (error "%s" failure))))))
        (should (equal failure (error-message-string (should-error (traceforge-find-in-path-open))))))
      (should-not (seq-some #'buffer-live-p fields))
      (should-not traceforge-find-in-path--frame)
      (should (eq origin (selected-window)))
      (tf-path-key tf-path-key)
      (tf-path-focused 'query))))

(ert-deftest tf-find-in-path-errors ()
  "無結果、遮罩無效、正規式錯誤和缺少程式有不同提示，修正後可繼續。"
  (tf-path
    (tf-path-search tf-path-missing)
    (tf-path-has 'results tf-path-empty)
    (tf-path-click 'mask)
    (tf-path-input "[bad]")
    (tf-path-wait)
    (tf-path-has 'results "檔名篩選")
    (tf-path-click 'mask)
    (tf-path-click 'regexp)
    (tf-path-key tf-path-key)
    (tf-path-input "(")
    (tf-path-wait)
    (tf-path-has 'results "regex")
    (should (equal "(" (tf-path-text 'query)))
    (cl-letf (((symbol-function 'traceforge-text-search-program) #'ignore))
      (tf-path-input tf-path-word)
      (tf-path-wait)
      (tf-path-has 'results "找不到 rg"))
    (tf-path-click 'regexp)
    (tf-path-wait)
    (tf-path-has 'results tf-path-line)))

(ert-deftest tf-find-in-path-stale-directory ()
  "已刪除的 Project 目錄提示錯誤，不可改查整個專案。"
  (tf-path
    (tf-path-key tf-path-project)
    (tf-path-key tf-path-down)
    (delete-file file)
    (delete-directory folder)
    (tf-path-search)
    (tf-path-has 'results "目錄")
    (should-not (string-search tf-path-empty (tf-path-text 'results)))
    (should (equal folder (tf-path-text 'directory)))
    (tf-path-click 'project)
    (tf-path-wait)
    (tf-path-has 'results tf-path-empty)))

(ert-deftest tf-find-in-path-partial ()
  "部分檔案鎖定時保留可用的結果與預覽，底列提示原因，仍可跳轉。"
  (tf-path
    (let* ((message "檔案鎖定")
           (row (make-traceforge-text-row :file file :line 3 :text "orbital" :ranges '((0 . 5))))
           (partial (list :rows (list row) :count 1 :skipped 0 :problem 'failed :message message)))
      (cl-letf (((symbol-function 'traceforge-text-search-start)
                 (lambda (_request done) (run-at-time 0 nil done partial))))
        (tf-path-search)
        (tf-path-has 'header "1 match in 1 file")
        (tf-path-has 'results "orbital")
        (should-not (string-search tf-path-empty (tf-path-text 'results)))
        (tf-path-has 'preview "orbital")
        (tf-path-has 'footer "不完整")
        (tf-path-has 'footer message)
        (tf-path-key tf-path-enter)
        (should (equal buffer-file-name file))
        (should (= 3 (line-number-at-pos)))))))

(ert-deftest tf-find-in-path-skipped ()
  "略過兩行時即使沒有有效結果也須顯示數量。"
  (tf-path
    (cl-letf (((symbol-function 'traceforge-text-search-start)
               (lambda (_request done) (run-at-time 0 nil done '(:count 0 :skipped 2)))))
      (tf-path-search)
      (tf-path-has 'footer "略過 2")
      (should-not (string-search tf-path-empty (tf-path-text 'results))))))

(defun tf-path-preview-line ()
  "取得預覽窗格目前的行號。"
  (let* ((buffer (tf-path-buffer 'preview)) (window (get-buffer-window buffer t)))
    (should window)
    (with-current-buffer buffer (line-number-at-pos (window-point window)))))

(ert-deftest tf-find-in-path-results ()
  "同行合併並高亮兩個位置，預覽不開啟檔案，方向鍵及單擊移動選取。"
  (tf-path
    (tf-path-search)
    (tf-path-has 'header tf-path-count)
    (tf-path-has 'results tf-path-filename)
    (tf-path-has 'results tf-path-line)
    (should (= 3 (length (split-string (tf-path-text 'results) "\n" t))))
    (should-not (get-file-buffer file))
    (should (= 2 (tf-path-preview-line)))
    (with-current-buffer (tf-path-buffer 'preview)
      (should buffer-read-only)
      (should display-line-numbers)
      (should-not buffer-file-name)
      (should (or (string-search tf-path-filename (format "%s" header-line-format))
                  (string-search tf-path-filename (tf-path-text 'footer)))))
    (dolist (role '(results preview))
      (with-current-buffer (tf-path-buffer role)
        (save-excursion
          (goto-char (point-min))
          (search-forward "第一行")
          (let ((plain (get-char-property (1- (point)) 'face)))
            (dotimes (_ 2)
              (search-forward tf-path-word)
              (should-not (equal plain (get-char-property (1- (point)) 'face))))))))
    (tf-path-key tf-path-down)
    (tf-path-wait)
    (should (= 3 (tf-path-preview-line)))
    (tf-path-key "<up>")
    (tf-path-wait)
    (should (= 2 (tf-path-preview-line)))
    (tf-path-result "ORBIT")
    (tf-path-wait)
    (tf-path-focused 'query)
    (should (= 4 (tf-path-preview-line)))
    (should-not (get-file-buffer file))))

(defmacro tf-path-relabel (expected &rest body)
  "執行 BODY，核對只產生 EXPECTED 所列的結果列。"
  (declare (indent 1))
  `(let ((original-label (symbol-function 'traceforge-find-in-path--row-label)) rendered)
     (cl-letf (((symbol-function 'traceforge-find-in-path--row-label)
                (lambda (row index)
                  (push index rendered)
                  (funcall original-label row index))))
       ,@body)
     (should (equal (sort rendered #'<) ,expected))))

(defun tf-path-check-selection (index)
  "核對選取 INDEX 的可見位置，整份文字與樣式應和完整重畫一致。"
  (tf-path-wait)
  (tf-path-focused 'query)
  (let* ((buffer (tf-path-buffer 'results)) (window (get-buffer-window buffer t))
         (pos (window-point window)) (actual (with-current-buffer buffer (buffer-string))))
    (should (pos-visible-in-window-p pos window))
    (should (eq (get-text-property pos 'traceforge-row buffer) index))
    (should (memq 'highlight (ensure-list (get-text-property pos 'face buffer))))
    (traceforge-find-in-path--draw)
    (should (equal-including-properties actual (with-current-buffer buffer (buffer-string))))))

(ert-deftest tf-find-in-path-move-two ()
  "選取下一列時只產生兩列，舊列保留命中與檔名樣式，其餘列不變。"
  (tf-path
    (tf-path-search)
    (let ((last (with-current-buffer (tf-path-buffer 'results)
                  (save-excursion (goto-char (point-max)) (buffer-substring (line-beginning-position) (point))))))
      (tf-path-relabel '(0 1) (tf-path-key tf-path-down))
      (with-current-buffer (tf-path-buffer 'results)
        (save-excursion
          (goto-char (point-min))
          (should-not (get-text-property (point) 'face))
          (search-forward tf-path-word)
          (should (get-text-property (1- (point)) 'face))
          (search-forward tf-path-filename)
          (should (eq 'shadow (get-text-property (1- (point)) 'face)))
          (goto-char (point-max))
          (should (equal-including-properties last (buffer-substring (line-beginning-position) (point)))))))
    (tf-path-check-selection 1)
    (should (= 3 (tf-path-preview-line)))))

(ert-deftest tf-find-in-path-move-edges ()
  "首尾超出範圍不改寫清單，跳到畫面外的列後可見且能回到開頭。"
  (tf-path
    (let ((text (mapconcat (lambda (n) (format "%s %02d" tf-path-word n)) (number-sequence 1 60) "\n")))
      (tf-path-create file text))
    (tf-path-search)
    (tf-path-relabel nil (tf-path-key "<up>"))
    (tf-path-relabel '(0 59) (tf-path-result (concat tf-path-word " 60")))
    (tf-path-check-selection 59)
    (should (= 60 (tf-path-preview-line)))
    (tf-path-relabel nil (tf-path-key tf-path-down))
    (tf-path-relabel '(0 59) (tf-path-result (concat tf-path-word " 01")))
    (tf-path-check-selection 0)
    (should (= 1 (tf-path-preview-line)))))

(ert-deftest tf-find-in-path-move-only ()
  "只有一筆時不改寫清單，仍可重新預覽。"
  (tf-path
    (tf-path-create file tf-path-word)
    (tf-path-search)
    (let ((tick (buffer-chars-modified-tick (tf-path-buffer 'results))))
      (tf-path-create file (concat tf-path-word "\n重新載入"))
      (tf-path-relabel nil (tf-path-key tf-path-down))
      (tf-path-wait)
      (should (= tick (buffer-chars-modified-tick (tf-path-buffer 'results))))
      (tf-path-has 'preview "重新載入")
      (tf-path-check-selection 0))))

(ert-deftest tf-find-in-path-move-resize ()
  "視窗寬度改變後再移動，截短片段與檔名欄位置仍和完整重畫相同。"
  (tf-path
    (let ((width (frame-width home)) (height (frame-height home)))
      (unwind-protect
          (progn
            (tf-path-create file (concat tf-path-text tf-path-word (make-string 150 ?a)))
            (tf-path-search)
            (let ((before traceforge-find-in-path--width))
              (set-frame-size home (traceforge-popup-px 560) (traceforge-popup-px 500) t)
              (tf-path-wait-for (lambda () (and traceforge-find-in-path--width (< traceforge-find-in-path--width before)))))
            (tf-path-relabel '(0 3) (tf-path-result (concat tf-path-word "aaa")))
            (tf-path-check-selection 3))
        (set-frame-size home width height)))))

(ert-deftest tf-find-in-path-limit ()
  "剛好一百筆無加號，多一筆時兩個數字都標示截斷，末筆可捲動到。"
  (tf-path
    (let ((text (mapconcat (lambda (n) (format "%s %s" tf-path-word n)) (number-sequence 1 100) "\n")))
      (tf-path-create file text)
      (tf-path-search)
      (tf-path-has 'header "100 matches in 1 file")
      (tf-path-create file (concat text "\n" tf-path-word))
      (tf-path-input tf-path-word)
      (tf-path-wait)
      (tf-path-has 'header "100+ matches in 1+ file")
      (dotimes (_ 99) (tf-path-key tf-path-down))
      (tf-path-wait)
      (should (= 100 (tf-path-preview-line)))
      (tf-path-has 'results "orbit 100")
      (tf-path-focused 'query))))

(ert-deftest tf-find-in-path-preview-missing ()
  "檔案消失時標頭仍顯示所選檔名與目錄，檔案恢復後再次選取可預覽。"
  (tf-path
    (tf-path-create file (concat tf-path-word " A"))
    (tf-path-create (expand-file-name "other.txt" root) (concat tf-path-word " B"))
    (tf-path-search)
    (should (= 2 (length traceforge-find-in-path--rows)))
    (let* ((row (cadr traceforge-find-in-path--rows))
           (path (traceforge-text-row-file row))
           (text (traceforge-text-row-text row)))
      (delete-file path)
      (tf-path-key tf-path-down)
      (tf-path-wait)
      (tf-path-has 'preview "無法開啟檔案")
      (with-current-buffer (tf-path-buffer 'preview)
        (let ((header (format-mode-line header-line-format nil (get-buffer-window (current-buffer) t))))
          (should (string-search (file-name-nondirectory path) header))
          (should (string-search (file-name-directory path) header))))
      (tf-path-create path text)
      (tf-path-key "<up>")
      (tf-path-wait)
      (tf-path-key tf-path-down)
      (tf-path-wait)
      (should (equal text (tf-path-text 'preview))))))

(ert-deftest tf-find-in-path-preview-cache ()
  "同檔移動重用預覽，大小改變後重讀，過期行不顯示先前高亮。"
  (tf-path
    (let ((read (symbol-function 'insert-file-contents-literally)) (loads 0))
      (cl-letf (((symbol-function 'insert-file-contents-literally)
                 (lambda (path &rest args)
                   (when (equal path file) (cl-incf loads))
                   (apply read path args))))
        (tf-path-search)
        (tf-path-key tf-path-down)
        (tf-path-wait)
        (should (= loads 1))
        (tf-path-create file "新內容\n")
        (tf-path-key tf-path-down)
        (tf-path-wait)
        (should (= loads 2))
        (tf-path-has 'preview tf-path-changed)
        (should-not (string-search tf-path-line (tf-path-text 'preview)))))))

(ert-deftest tf-find-in-path-preview-safe ()
  "預覽以純文字顯示，不訪問檔案、不啟動檔案模式或區域變數。"
  (tf-path
    (let ((calls nil))
      (tf-path-create file (concat "-*- mode: emacs-lisp; eval: (error \"unexpected\") -*-\n" tf-path-line))
      (let ((emacs-lisp-mode-hook (list (lambda () (push 'mode calls))))
            (hack-local-variables-hook (list (lambda () (push 'local calls)))))
        (tf-path-search)
        (tf-path-has 'preview tf-path-line)
        (should-not (get-file-buffer file))
        (should-not calls)))))

(ert-deftest tf-find-in-path-large ()
  "超過四 MiB 顯示摘要，不讀整檔進預覽。"
  (tf-path
    (tf-path-create file (concat tf-path-line "\n" (make-string (* 4 1024 1024) ?a)))
    (let ((read (symbol-function 'insert-file-contents-literally)) loaded)
      (cl-letf (((symbol-function 'insert-file-contents-literally)
                 (lambda (path &rest args)
                   (when (equal path file) (setq loaded t))
                   (apply read path args))))
        (tf-path-search)
        (tf-path-has 'preview "4 MiB")
        (tf-path-has 'preview tf-path-line)
        (should-not loaded)))))

(ert-deftest tf-find-in-path-long-line ()
  "超長行摘要保留遠端命中，清單與預覽都不直接呈現整行。"
  (tf-path
    (tf-path-create file (concat (make-string 16385 ?a) tf-path-line))
    (tf-path-search)
    (dolist (role '(results preview))
      (tf-path-has role tf-path-word)
      (should (< (length (tf-path-text role)) 1024)))
    (tf-path-has 'preview "過長")))

(ert-deftest tf-find-in-path-dirty ()
  "未儲存提示依目錄深度計算，查詢與預覽仍使用磁碟。"
  (tf-path
    (insert tf-path-word)
    (traceforge-workbench-open file)
    (erase-buffer)
    (insert "臨時內容")
    (tf-path-search)
    (tf-path-has 'header tf-path-count)
    (tf-path-has 'preview tf-path-line)
    (tf-path-has 'footer "2 個未儲存")
    (tf-path-has 'footer "磁碟")
    (tf-path-click 'directory)
    (tf-path-click 'recursive)
    (tf-path-wait)
    (tf-path-has 'footer "1 個未儲存")
    (tf-path-has 'results tf-path-empty)
    (tf-path-click 'project)
    (tf-path-wait)
    (tf-path-has 'footer "2 個未儲存")
    (tf-path-has 'results tf-path-line)))

(ert-deftest tf-find-in-path-jump ()
  "Enter 開啟檔案時聚焦首個命中開頭，不選取文字，能處理混用的行尾。"
  (tf-path
    (tf-path-create file (concat "標頭\n" tf-path-line "\r\n尾\n"))
    (tf-path-search)
    (tf-path-has 'preview tf-path-line)
    (tf-path-key tf-path-enter)
    (should (eq home (selected-frame)))
    (should-not traceforge-find-in-path--frame)
    (should (eq (selected-window) (traceforge-workbench-editor-window)))
    (should (equal buffer-file-name file))
    (should (= 2 (line-number-at-pos)))
    (should (= 4 (- (point) (line-beginning-position))))
    (should (looking-at-p tf-path-word))
    (should-not (use-region-p))))

(ert-deftest tf-find-in-path-double ()
  "雙擊第二列跳至該行，不誤開第一列，從 Project 進入時焦點也回編輯器。"
  (tf-path
    (tf-path-key tf-path-project)
    (tf-path-search)
    (tf-path-result "orbital" t)
    (should (eq (selected-window) (traceforge-workbench-editor-window)))
    (should (equal file buffer-file-name))
    (should (= 3 (line-number-at-pos)))
    (should (bolp))))

(ert-deftest tf-find-in-path-utf16 ()
  "含 BOM 的首行與第二行都要正確解碼，不能把「上」的低位元組當成換行。"
  (dolist (coding '(utf-16le-with-signature-unix utf-16be-with-signature-unix utf-8-with-signature-unix))
    (dolist (line '(1 2))
      (tf-path
        ;; UTF-16 兩例的首批都在高代理後切開，首行案例還會切開 CRLF。
        (let* ((traceforge-text-preview--chunk-bytes (if (= line 1) 6 16))
               (prefix "上😀 ")
               (hit (concat prefix tf-path-word))
               (text (concat (when (= line 2) "上一行\r\n") hit "\r\n尾行\n")))
          (let ((coding-system-for-write coding))
            (with-temp-file file (insert text)))
          (tf-path-search)
          (tf-path-has 'results hit)
          (should-not (string-search tf-path-changed (tf-path-text 'preview)))
          (tf-path-has 'preview hit)
          (should (= line (tf-path-preview-line)))
          (let ((coding-system-for-write coding))
            (with-temp-file file (insert "上方異動\r\n")))
          (tf-path-key tf-path-enter)
          (tf-path-focused 'query)
          (tf-path-has 'footer tf-path-changed)
          (should-not (get-file-buffer file))
          (let ((coding-system-for-write coding))
            (with-temp-file file (insert text)))
          (tf-path-key tf-path-enter)
          (should (equal file buffer-file-name))
          (should (= line (line-number-at-pos)))
          (should (= (length prefix) (- (point) (line-beginning-position))))
          (should (looking-at-p tf-path-word)))))))

(ert-deftest tf-find-in-path-zero ()
  "零寬行尾命中可跳到沒有換行的最後一個位置。"
  (tf-path
    (tf-path-create file tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-click 'regexp)
    (tf-path-input "$")
    (tf-path-wait)
    (tf-path-result tf-path-filename t)
    (should (equal file buffer-file-name))
    (should (eobp))))

(ert-deftest tf-find-in-path-edited ()
  "未儲存分頁中相同行可開啟，保留其他行的修改以及以後的版本檢查。"
  (tf-path
    (traceforge-workbench-open file)
    (goto-char (point-max))
    (insert "尚未寫入")
    (traceforge-workbench-open main)
    (tf-path-search)
    (tf-path-key tf-path-enter)
    (should (eq (current-buffer) (get-file-buffer file)))
    (should (buffer-modified-p))
    (should (string-suffix-p "尚未寫入" (buffer-string)))
    (should (looking-at-p tf-path-word))))

(ert-deftest tf-find-in-path-edited-line ()
  "命中行已在記憶體中編輯時保留彈窗，不重載或覆寫分頁。"
  (tf-path
    (traceforge-workbench-open file)
    (goto-char (point-min))
    (forward-line)
    (insert "異動")
    (let ((before (buffer-string)))
      (tf-path-search)
      (tf-path-key tf-path-enter)
      (tf-path-focused 'query)
      (tf-path-has 'footer tf-path-changed)
      (with-current-buffer (get-file-buffer file)
        (should (buffer-modified-p))
        (should (equal before (buffer-string)))))))

(ert-deftest tf-find-in-path-disk-change ()
  "開檔前重新讀取，即使預覽已快取也須拒絕變更及刪除的檔案。"
  (tf-path
    (tf-path-search)
    (tf-path-create file "不一樣\n")
    (tf-path-key tf-path-enter)
    (tf-path-focused 'query)
    (tf-path-has 'footer tf-path-changed)
    (delete-file file)
    (tf-path-key tf-path-enter)
    (tf-path-focused 'query)
    (tf-path-has 'footer "無法開啟")
    (should-not (get-file-buffer file))))

(ert-deftest tf-find-in-path-after-open ()
  "開檔期間文字變更時保留分頁、提示重搜，不跳到錯誤位置。"
  (tf-path
    (tf-path-search)
    (let ((find-file-hook (list (lambda () (goto-char (point-min)) (insert "新增\n")))))
      (should (string-search "重新搜尋" (error-message-string (should-error (tf-path-key tf-path-enter)
                                                                            :type 'user-error)))))
    (should-not traceforge-find-in-path--frame)
    (should (equal file buffer-file-name))
    (should-not (looking-at-p tf-path-word))))

(ert-deftest tf-find-in-path-layout ()
  "深淺主題都置中，查詢、結果和預覽由上至下，查詢與遮罩分開編輯。"
  (tf-path
    (dolist (theme '("Islands Dark" "Islands Light"))
      (traceforge-appearance-apply (list :theme theme))
      (tf-path-search)
      (let* ((frame traceforge-find-in-path--frame) (width (frame-pixel-width frame)) (height (frame-pixel-height frame))
             (left (car (frame-position frame))) (top (cdr (frame-position frame)))
             (query (get-buffer-window (tf-path-buffer 'query) frame))
             (mask (get-buffer-window (tf-path-buffer 'mask) frame))
             (list-view (get-buffer-window (tf-path-buffer 'results) frame))
             (preview (get-buffer-window (tf-path-buffer 'preview) frame)))
        (should (eq (frame-parent frame) home))
        (should (< (abs (- width (traceforge-popup-px 635))) (traceforge-popup-px 5)))
        (should (< (abs (- height (traceforge-popup-px 578))) (traceforge-popup-px 5)))
        (should (< (abs (- (frame-pixel-width home) width (* 2 left))) (traceforge-popup-px 6)))
        (should (< (abs (- (frame-pixel-height home) height (* 2 top))) (traceforge-popup-px 6)))
        (should (< (window-pixel-top mask) (window-pixel-top query)
                   (window-pixel-top list-view) (window-pixel-top preview)))
        (should-not (eq query mask))
        (should (equal (face-background 'mode-line) (frame-parameter frame 'background-color))))
      (tf-path-key tf-path-escape))))

(ert-deftest tf-find-in-path-resize ()
  "縮小時隱藏預覽仍可選取，放大後恢復，再縮至無法輸入時關閉並拒絕重開。"
  (tf-path
    (let ((width (frame-width home)) (height (frame-height home)))
      (unwind-protect
          (progn
            (tf-path-search)
            (set-frame-size home (traceforge-popup-px 720) (traceforge-popup-px 245) t)
            (tf-path-wait-for (lambda () (not (get-buffer-window (tf-path-buffer 'preview) t))))
            (tf-path-focused 'query)
            (tf-path-key tf-path-down)
            (set-frame-size home width height)
            (tf-path-wait-for (lambda () (get-buffer-window (tf-path-buffer 'preview) t)))
            (tf-path-wait)
            (should (= 3 (tf-path-preview-line)))
            (set-frame-size home (traceforge-popup-px 340) (traceforge-popup-px 190) t)
            (tf-path-wait-for (lambda () (null traceforge-find-in-path--frame)))
            (should (string-search "放大" (error-message-string (should-error (traceforge-find-in-path-open) :type 'user-error))))
            (should-not traceforge-find-in-path--frame))
        (set-frame-size home width height)))))

(defconst tf-path-history-key "M-<down>" "顯示查詢歷史。")
(defconst tf-path-filter-keys '("M-c" "M-w" "M-x") "切換大小寫、單字及正規表示式。")
(defconst tf-path-mask-key "M-k" "切換檔名遮罩。")
(defconst tf-path-reset "M-S-<backspace>" "清除搜尋選項。")
(defconst tf-path-history-empty "No search history" "尚無查詢紀錄。")
(defconst tf-path-reset-label "Clear all options" "清除多個選項的連結。")
(defconst tf-path-recurse-label "Search recursively in subdirectories" "包含子目錄的連結。")

(defun tf-path-memorize (&rest queries)
  "逐項開啟並關閉視窗，保存 QUERIES 的文字。"
  (dolist (query queries)
    (tf-path-key tf-path-key)
    (tf-path-input query)
    (tf-path-key tf-path-escape)))

(defun tf-path-menu ()
  "回傳目前顯示歷史清單的窗格。"
  (get-buffer-window (tf-path-buffer 'history) t))

(defun tf-path-history-entries ()
  "讀取清單顯示的文字。"
  (should (tf-path-menu))
  (mapcar #'string-trim (split-string (tf-path-text 'history) "\n" nil)))

(defconst tf-path-window-close "M-<f4>" "Windows 關窗快捷鍵。")

(defun tf-path-only-close ()
  "按關窗快捷鍵只關閉搜尋，不向系統要求關閉主視窗。"
  (let ((frame traceforge-find-in-path--frame) sent)
    (should (frame-live-p frame))
    (cl-letf (((symbol-function 'w32-send-sys-command) (lambda (&rest args) (push args sent))))
      (tf-path-key tf-path-window-close))
    (should-not sent)
    (should-not (frame-live-p frame))
    (should-not traceforge-find-in-path--frame)
    (should-not traceforge-find-in-path--ticket)
    (should-not traceforge-find-in-path--buffers)))

(ert-deftest tf-find-in-path-window-close-fields ()
  "從三種輸入欄關閉搜尋都回原分頁，保留原選取。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (dolist (role '(query mask directory))
      (tf-path-key tf-path-key)
      (unless (eq role 'query) (tf-path-click role))
      (tf-path-focused role)
      (tf-path-only-close)
      (should (eq (selected-frame) home))
      (should (eq (selected-window) (traceforge-workbench-editor-window)))
      (should (equal tf-path-welcome (tf-path-selected))))))

(ert-deftest tf-find-in-path-window-close-history ()
  "開著歷史清單時一次關閉搜尋，焦點回到原來的 Project。"
  (tf-path
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-project)
    (let ((origin (selected-window)))
      (tf-path-key tf-path-key)
      (tf-path-key tf-path-history-key)
      (should (tf-path-menu))
      (tf-path-only-close)
      (should (eq origin (selected-window))))))

(ert-deftest tf-find-in-path-window-close-conflict ()
  "關窗鍵優先於方案對搜尋入口設定的完整鍵與連續按鍵前綴。"
  (tf-path
    (traceforge-actions-copy "關窗測試")
    (dolist (key (list tf-path-window-close (concat tf-path-window-close " C-k")))
      (traceforge-actions-bind tf-path-id (list tf-path-key key))
      (tf-path-search)
      (dolist (buffer (mapcar #'cdr traceforge-find-in-path--buffers))
        (with-current-buffer buffer
          (should (eq (key-binding (kbd tf-path-window-close)) #'traceforge-find-in-path-close))))
      (tf-path-only-close))))

(ert-deftest tf-find-in-path-history-order ()
  "包含空白查詢，區分大小寫，重複字串移到最上面，停用後清除。"
  (tf-path
    (tf-path-key tf-path-key)
    (tf-path-click 'history)
    (tf-path-has 'footer tf-path-history-empty)
    (tf-path-key tf-path-escape)
    (tf-path-memorize tf-path-word (upcase tf-path-word) tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-key tf-path-history-key)
    (should (equal (list tf-path-word (upcase tf-path-word) "") (tf-path-history-entries)))
    (traceforge-find-in-path-mode -1)
    (traceforge-find-in-path-mode 1)
    (tf-path-key tf-path-key)
    (tf-path-key tf-path-history-key)
    (tf-path-has 'footer tf-path-history-empty)
    (should-not (tf-path-menu))))

(ert-deftest tf-find-in-path-history-limit ()
  "只保留最近三十項，長文字只在顯示時截短，循環到末項也要可見。"
  (tf-path
    (let ((long (concat (make-string 900 ?查) "  " tf-path-word)))
      (tf-path-memorize tf-path-welcome long)
      (dotimes (n 29) (tf-path-memorize (number-to-string n)))
      (tf-path-key tf-path-key)
      (tf-path-click 'history)
      (let ((entries (tf-path-history-entries)))
        (should (= 30 (length entries)))
        (should (equal "28" (car entries)))
        (should (string-prefix-p "查" (car (last entries))))
        (should (< (length (car (last entries))) (length long))))
      (tf-path-key "<up>")
      (redisplay t)
      (let ((view (tf-path-menu)))
        (should (pos-visible-in-window-p (window-point view) view))
        (with-current-buffer (window-buffer view)
          (should (= 30 (line-number-at-pos (window-point view))))))
      (tf-path-key tf-path-enter)
      (tf-path-focused 'query)
      (should (equal long (tf-path-text 'query)))
      (should (= (point) (point-max)))
      (should-not (use-region-p)))))

(ert-deftest tf-find-in-path-history-select ()
  "鍵盤和單擊代入查詢，不開檔、不改選項，相同查詢不重查。"
  (tf-path
    (tf-path-memorize "" tf-path-welcome tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-click 'case)
    (tf-path-wait)
    (tf-path-click 'history)
    (should (tf-path-menu))
    (tf-path-key "<up>")
    (tf-path-key tf-path-down)
    (tf-path-key tf-path-enter)
    (should-not (tf-path-menu))
    (should-not traceforge-find-in-path--ticket)
    (tf-path-focused 'query)
    (should-not (use-region-p))
    (tf-path-key tf-path-history-key)
    (tf-path-key tf-path-down)
    (tf-path-key tf-path-history-key)
    (should (tf-path-menu))
    (tf-path-key tf-path-enter)
    (tf-path-wait)
    (tf-path-has 'results tf-path-welcome)
    (should (equal tf-path-welcome (tf-path-text 'query)))
    (should (memq 'case traceforge-find-in-path--options))
    (should (= 1 (length (traceforge-workbench-tabs))))
    (tf-path-click 'history)
    (tf-path-event (tf-path-buffer 'history) 2 'mouse-1)
    (tf-path-focused 'query)
    (should (equal tf-path-word (tf-path-text 'query)))
    (should-not (tf-path-menu))
    (tf-path-click 'history)
    (tf-path-key "<up>")
    (tf-path-key tf-path-enter)
    (tf-path-has 'results tf-path-hint)))

(ert-deftest tf-find-in-path-history-double ()
  "先點選首列再雙擊同查詢的歷史項目，第二擊不能開啟下方的原結果。"
  (tf-path
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-wait)
    (tf-path-result tf-path-line)
    (tf-path-click 'history)
    (tf-path-event (tf-path-buffer 'history) 2 'mouse-1)
    (should-not (tf-path-menu))
    (tf-path-event (tf-path-buffer 'results) 2 'double-mouse-1)
    (tf-path-focused 'query)
    (should (equal tf-path-word (tf-path-text 'query)))
    (should (= (point) (point-max)))
    (should-not (get-file-buffer file))
    (tf-path-result tf-path-line t)
    (should (equal file buffer-file-name))))

(ert-deftest tf-find-in-path-double-changed ()
  "兩次點擊之間換了查詢，即使同一列仍有命中也不可直接開啟。"
  (dolist (pending '(nil t))
    (tf-path
      (tf-path-search tf-path-welcome)
      (unless pending (tf-path-result tf-path-welcome))
      (goto-char (point-max))
      (insert "x")
      (should traceforge-find-in-path--ticket)
      (when pending (tf-path-result tf-path-welcome))
      (tf-path-input tf-path-word)
      (tf-path-wait)
      (tf-path-has 'results tf-path-line)
      (tf-path-event (tf-path-buffer 'results) 2 'double-mouse-1)
      (tf-path-focused 'query)
      (should-not (get-file-buffer file)))))

(ert-deftest tf-find-in-path-double-blank ()
  "單擊空白區域後，同一結果列不再是首次點擊的對象。"
  (tf-path
    (tf-path-search)
    (tf-path-result tf-path-line)
    (let ((results (tf-path-buffer 'results)))
      (tf-path-event results (with-current-buffer results (point-max)) 'mouse-1)
      (tf-path-event results 2 'double-mouse-1))
    (tf-path-focused 'query)
    (should-not (get-file-buffer file))))

(ert-deftest tf-find-in-path-history-replace ()
  "代入先前的非空查詢時，等待新結果期間保留舊結果和預覽。"
  (tf-path
    (tf-path-memorize tf-path-welcome)
    (tf-path-search)
    (let ((preview (get-buffer-window (tf-path-buffer 'preview) t))
          (results (tf-path-text 'results)) (content (tf-path-text 'preview))
          (changed (symbol-function 'traceforge-find-in-path--changed)) (calls 0))
      (should preview)
      (tf-path-key tf-path-history-key)
      (cl-letf (((symbol-function 'traceforge-find-in-path--changed)
                 (lambda (&rest args) (cl-incf calls) (apply changed args))))
        (tf-path-key tf-path-enter))
      (should (= calls 1))
      (should (equal tf-path-welcome (tf-path-text 'query)))
      (should traceforge-find-in-path--ticket)
      (should (equal results (tf-path-text 'results)))
      (should (equal content (tf-path-text 'preview)))
      (should-not (string-search tf-path-hint (tf-path-text 'results)))
      (tf-path-key tf-path-enter)
      (tf-path-focused 'query)
      (should-not (get-file-buffer file))
      (should (eq preview (get-buffer-window (tf-path-buffer 'preview) t)))
      (tf-path-has 'preview tf-path-line)
      (tf-path-wait)
      (tf-path-has 'results tf-path-welcome)
      (tf-path-has 'preview tf-path-welcome))))

(ert-deftest tf-find-in-path-history-pending ()
  "開啟歷史時仍完成背景搜尋，Esc 與再次點擊只關閉清單。"
  (tf-path
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-key)
    (let ((ticket traceforge-find-in-path--ticket))
      (should ticket)
      (tf-path-click 'history)
      (should (tf-path-menu))
      (should (eq ticket traceforge-find-in-path--ticket)))
    (tf-path-wait)
    (should (tf-path-menu))
    (tf-path-key tf-path-down)
    (tf-path-key tf-path-escape)
    (tf-path-focused 'query)
    (should-not (tf-path-menu))
    (tf-path-has 'results tf-path-line)
    (tf-path-has 'preview tf-path-line)
    (tf-path-click 'history)
    (tf-path-click 'history)
    (should-not (tf-path-menu))
    (should-not traceforge-find-in-path--ticket)
    (tf-path-click 'history)
    (tf-path-input tf-path-missing)
    (should-not (tf-path-menu))
    (tf-path-click 'history)
    (tf-path-click 'word)
    (should-not (tf-path-menu))
    (tf-path-wait)
    (tf-path-has 'results tf-path-empty)))

(ert-deftest tf-find-in-path-history-release ()
  "縮放時清單收起，被其他彈窗取代時完整釋放。"
  (tf-path
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-click 'history)
    (should (tf-path-menu))
    (let ((width (frame-width home)) (height (frame-height home))
          (buffer (tf-path-buffer 'history)) (frames (frame-list)) other)
      (unwind-protect
          (progn
            (set-frame-size home (traceforge-popup-px 720) (traceforge-popup-px 245) t)
            (tf-path-wait-for (lambda () (not (tf-path-menu))))
            (tf-path-wait)
            (tf-path-focused 'query)
            (tf-path-has 'results tf-path-line)
            (tf-path-click 'history)
            (should (tf-path-menu))
            (setq other (traceforge-popup-create "Test" #'ignore #'ignore))
            (should-not (buffer-live-p buffer))
            (should-not traceforge-find-in-path--frame)
            (should-not (seq-difference (frame-list) (cons other frames))))
        (when (frame-live-p other) (traceforge-popup-close other))
        (set-frame-size home width height)))))

(defun tf-path-verify-filter-keys (role)
  "在 ROLE 欄位切換三個選項，焦點與選取必須不變。"
  (tf-path-focused role)
  (let ((selected (tf-path-selected)) (pos (point)))
    (cl-mapc (lambda (key option)
               (tf-path-key key)
               (should (memq option traceforge-find-in-path--options))
               (tf-path-focused role)
               (should (= pos (point)))
               (should (equal selected (tf-path-selected))))
             tf-path-filter-keys '(case word regexp))
    (mapc #'tf-path-key tf-path-filter-keys)
    (should-not (seq-intersection '(case word regexp) traceforge-find-in-path--options))))

(ert-deftest tf-find-in-path-options-priority ()
  "已註冊的方案動作在彈窗內須讓位給區分大小寫。"
  (tf-path
    (let ((id "ActivateGitHubCopilotChatToolWindow") (key (car tf-path-filter-keys)))
      (traceforge-actions-register id #'ignore nil)
      (unwind-protect
          (progn
            (should (equal (traceforge-actions-keys id) (list key)))
            (tf-path-key tf-path-key)
            (tf-path-key key)
            (should (memq 'case traceforge-find-in-path--options)))
        (traceforge-actions-unregister id)))))

(ert-deftest tf-find-in-path-options-keys ()
  "視窗按鍵優先於個人方案，三欄都可切換選項。"
  (tf-path
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-verify-filter-keys 'query)
    (tf-path-key tf-path-mask-key)
    (tf-path-verify-filter-keys 'mask)
    (tf-path-key tf-path-mask-key)
    (tf-path-focused 'query)
    (should-not (memq 'mask traceforge-find-in-path--options))
    (tf-path-click 'directory)
    (tf-path-verify-filter-keys 'directory)
    (tf-path-key tf-path-mask-key)
    (tf-path-focused 'mask)
    (should (equal "*.java" (tf-path-selected)))))

(ert-deftest tf-find-in-path-options-clear ()
  "清除四項但保留遮罩文字與非遞迴目錄，重複按鍵不重查。"
  (tf-path
    (tf-path-search)
    (tf-path-click 'directory)
    (tf-path-input folder)
    (tf-path-click 'recursive)
    (mapc #'tf-path-click '(case word regexp mask))
    (tf-path-input tf-path-mask)
    (tf-path-key tf-path-reset)
    (tf-path-focused 'query)
    (tf-path-wait)
    (should (equal tf-path-word (tf-path-text 'query)))
    (should (equal tf-path-mask (tf-path-text 'mask)))
    (should (equal folder (tf-path-text 'directory)))
    (should (= 2 (length traceforge-find-in-path--options)))
    (should (memq 'directory traceforge-find-in-path--options))
    (should (memq 'top-only traceforge-find-in-path--options))
    (tf-path-has 'header tf-path-count)
    (tf-path-key tf-path-tab)
    (tf-path-focused 'directory)
    (tf-path-key tf-path-reset)
    (tf-path-focused 'query)
    (should-not traceforge-find-in-path--ticket)
    (tf-path-has 'header tf-path-count)))

(defun tf-path-result-link (text)
  "找出結果窗格中 TEXT 的點擊位置。"
  (with-current-buffer (tf-path-buffer 'results)
    (save-excursion
      (goto-char (point-min))
      (let ((pos (search-forward text nil t)))
        (and pos (get-text-property (1- pos) 'keymap) (1- pos))))))

(ert-deftest tf-find-in-path-options-links ()
  "無命中時列出單項或多項選項，子目錄開關與清除連結獨立。"
  (tf-path
    (tf-path-search)
    (tf-path-click 'mask)
    (tf-path-wait)
    (tf-path-has 'results "Search option used: File mask")
    (tf-path-has 'results "Clear option")
    (tf-path-has 'results "Alt+Shift+Backspace")
    (mapc #'tf-path-click '(case word regexp directory recursive))
    (tf-path-wait)
    (dolist (label (list "Search options used:" "Match case" "Alt+C" "Words" "Alt+W"
                         "Regex" "Alt+X" "File mask" "Alt+K" tf-path-reset-label tf-path-recurse-label))
      (tf-path-has 'results label))
    (tf-path-result tf-path-reset-label)
    (tf-path-wait)
    (tf-path-focused 'query)
    (should-not (tf-path-result-link tf-path-reset-label))
    (tf-path-result tf-path-recurse-label)
    (tf-path-wait)
    (tf-path-has 'header tf-path-count)
    (tf-path-has 'results tf-path-line)))

(ert-deftest tf-find-in-path-options-stale ()
  "更改條件後立即停用舊連結，無效正規式不顯示無結果建議。"
  (tf-path
    (tf-path-search tf-path-missing)
    (tf-path-click 'regexp)
    (tf-path-click 'word)
    (tf-path-wait)
    (should (tf-path-result-link tf-path-reset-label))
    (tf-path-input "[")
    (should traceforge-find-in-path--ticket)
    (should-not (tf-path-result-link tf-path-reset-label))
    (tf-path-wait)
    (should-not (string-search tf-path-empty (tf-path-text 'results)))
    (should-not (tf-path-result-link tf-path-reset-label))
    (should-not (tf-path-result-link tf-path-recurse-label))))

(require 'traceforge-find-window)

(defconst tf-path-send-key "C-<return>" "重新搜尋完整結果。")
(defconst tf-path-send-label "Open in Find Window" "底部的工具窗按鈕。")
(defconst tf-path-send-empty "No search text entered" "空字串錯誤。")
(defconst tf-path-send-error "Bad pattern" "模擬的搜尋失敗原因。")
(defconst tf-path-send-valid '(:count 0 :rows nil) "有效但未命中的查詢回覆。")
(defconst tf-path-send-bad (list :problem 'failed :message tf-path-send-error)
  "沒有命中且失敗的查詢回覆。")

(defmacro tf-path-dock (&rest body)
  "在工作台啟用工具窗，執行 BODY，收集每次送出時的條件與焦點。"
  (declare (indent 0))
  `(tf-path
     (let (calls)
       (unwind-protect
           (progn
             (traceforge-find-window-mode 1)
             (cl-letf (((symbol-function 'traceforge-find-window-search)
                        (lambda (request scope)
                          (push (list request scope (selected-window)
                                      traceforge-find-in-path--frame (car traceforge-find-in-path--history)
                                      (and (use-region-p) (tf-path-selected)))
                                calls))))
               ,@body))
         (traceforge-find-window-mode -1)))))

(defun tf-path-send (mouse)
  "用快捷鍵或 MOUSE 所指定的滑鼠操作開啟工具窗。"
  (if mouse (tf-path-click 'find-window) (tf-path-key tf-path-send-key)))

(defun tf-path-sent (calls)
  "確認 CALLS 中只出現一次還原焦點後的送出，傳回請求。"
  (should (= 1 (length calls)))
  (let ((call (car calls)))
    (should-not (nth 3 call))
    (should-not traceforge-find-in-path--frame)
    (should (equal (nth 4 call) (traceforge-text-request-query (car call))))
    (car call)))

(ert-deftest tf-find-in-path-send-off ()
  "未啟用工具窗時，快捷鍵與按鈕都只提示尚未支援。"
  (tf-path
    (tf-path-search)
    (dolist (mouse '(nil t))
      (tf-path-send mouse)
      (tf-path-focused 'query)
      (tf-path-has 'footer "尚未支援")
      (should (equal (tf-path-text 'query) tf-path-word)))))

(ert-deftest tf-find-in-path-send-shortcut ()
  "所有窗格優先使用工具窗快捷鍵，覆蓋既有動作與前綴。"
  (tf-path-dock
    (traceforge-actions-copy "送出測試")
    (dolist (key (list tf-path-send-key (concat tf-path-send-key " C-k")))
      (traceforge-actions-bind tf-path-id (list tf-path-key key))
      (tf-path-search)
      (dolist (buffer (mapcar #'cdr traceforge-find-in-path--buffers))
        (with-current-buffer buffer
          (should (eq (key-binding (kbd tf-path-send-key)) #'traceforge-find-in-path--send))))
      (tf-path-key tf-path-escape))))

(ert-deftest tf-find-in-path-send-project ()
  "以目前查詢送出，不使用反白歷史或目前命中。呼叫時窗格、選取和歷史已還原。"
  (dolist (mouse '(nil t))
    (tf-path-dock
      (tf-path-memorize tf-path-missing)
      (let ((origin (selected-window)))
        (goto-char (point-min))
        (push-mark (line-end-position) t t)
        (tf-path-search)
        (tf-path-key tf-path-down)
        (tf-path-key tf-path-history-key)
        (should (member tf-path-missing (tf-path-history-entries)))
        (tf-path-send mouse)
        (should (equal (tf-path-sent calls)
                       (make-traceforge-text-request :directory root :query tf-path-word :limit 100)))
        (should (eq 'project (cadar calls)))
        (should (eq origin (nth 2 (car calls))))
        (should (equal tf-path-welcome (nth 5 (car calls))))))))

(ert-deftest tf-find-in-path-send-directory ()
  "從目錄欄送出遮罩與全部篩選條件。"
  (dolist (mouse '(nil t))
    (tf-path-dock
      (tf-path-search)
      (dolist (name '(case word regexp directory recursive mask)) (tf-path-click name))
      (tf-path-input tf-path-mask)
      (tf-path-key tf-path-tab)
      (tf-path-key tf-path-tab)
      (tf-path-input folder)
      (tf-path-wait)
      (tf-path-focused 'directory)
      (tf-path-send mouse)
      (should (equal (tf-path-sent calls)
                     (make-traceforge-text-request :directory folder :query tf-path-word :limit 100
                                :case-sensitive t :word t :regexp t :top-only t :mask tf-path-mask)))
      (should (eq 'directory (cadar calls))))))

(ert-deftest tf-find-in-path-send-empty ()
  "空文字按鈕停用，歷史反白後按快捷鍵仍驗證查詢欄。"
  (tf-path-dock
    (tf-path-memorize tf-path-word)
    (tf-path-key tf-path-key)
    (tf-path-input "")
    (let ((before (tf-path-text 'footer)))
      (tf-path-send t)
      (should (equal before (tf-path-text 'footer))))
    (tf-path-key tf-path-history-key)
    (should (tf-path-menu))
    (tf-path-send nil)
    (should-not (tf-path-menu))
    (tf-path-focused 'query)
    (tf-path-has 'footer tf-path-send-empty)
    (should-not calls)))

(ert-deftest tf-find-in-path-send-known-error ()
  "已知失敗且無命中時按鈕不動作，快捷鍵提示後可修改。"
  (tf-path-dock
    (cl-letf (((symbol-function 'traceforge-text-search-start)
               (lambda (_ callback) (run-at-time 0 nil callback tf-path-send-bad))))
      (tf-path-search)
      (tf-path-has 'results tf-path-send-error)
      (let ((before (tf-path-text 'footer)))
        (tf-path-send t)
        (should (equal before (tf-path-text 'footer))))
      (tf-path-send nil)
      (should-not calls)
      (tf-path-focused 'query)
      (tf-path-has 'footer tf-path-send-error))
    (tf-path-input tf-path-missing)
    (tf-path-wait)
    (tf-path-send t)
    (should (equal (traceforge-text-request-query (tf-path-sent calls)) tf-path-missing))))

(ert-deftest tf-find-in-path-send-sync-error ()
  "立即送出會先檢查最新目錄，不能採用前一查詢。"
  (dolist (mouse '(nil t))
    (tf-path-dock
      (tf-path-search)
      (tf-path-click 'directory)
      (tf-path-focused 'directory)
      (tf-path-input (expand-file-name "missing" root))
      (should (timerp traceforge-find-in-path--timer))
      (tf-path-send mouse)
      (should-not calls)
      (should-not traceforge-find-in-path--timer)
      (tf-path-focused 'query)
      (tf-path-has 'footer "目錄"))))

(ert-deftest tf-find-in-path-send-literal ()
  "非正規式不等候清單，連續空格仍是有效的查詢。"
  (dolist (mouse '(nil t))
    (tf-path-dock
      (tf-path-key tf-path-key)
      (let ((query "   ") sent stopped)
        (cl-letf (((symbol-function 'traceforge-text-search-start)
                   (lambda (request _) (setq sent request) 'running))
                  ((symbol-function 'traceforge-text-search-cancel) (lambda (job) (setq stopped job))))
          (tf-path-input query)
          (when mouse (tf-path-wait-for (lambda () sent)))
          (tf-path-send mouse)
          (should (equal sent (tf-path-sent calls)))
          (should (equal (traceforge-text-request-query sent) query))
          (should (eq stopped 'running)))))))

(ert-deftest tf-find-in-path-send-complete ()
  "正常零筆、部分結果與略過內容都能重新送出。"
  (dolist (mouse '(nil t))
    (tf-path-dock
      (tf-path-search)
      (let* ((row (car traceforge-find-in-path--rows))
             (partial (list :rows (list row) :count 2 :problem 'failed :message tf-path-send-error)))
        (tf-path-key tf-path-escape)
        (dolist (reply (list tf-path-send-valid partial '(:count 0 :skipped 1)))
          (cl-letf (((symbol-function 'traceforge-text-search-start)
                     (lambda (_ callback) (run-at-time 0 nil callback reply))))
            (setq calls nil)
            (tf-path-search)
            (tf-path-send mouse)
            (should (equal (traceforge-text-request-query (tf-path-sent calls)) tf-path-word))))))))

(defmacro tf-path-regexp (&rest body)
  "以可控制回覆時機的正規式查詢執行 BODY。"
  (declare (indent 0))
  `(tf-path-dock
     (tf-path-memorize tf-path-missing)
     (let (answer stopped)
       (cl-letf (((symbol-function 'traceforge-text-search-start)
                  (lambda (_ callback) (setq answer callback) 'pending))
                 ((symbol-function 'traceforge-text-search-cancel)
                  (lambda (job) (setq stopped job))))
         (tf-path-key tf-path-key)
         (tf-path-input tf-path-word)
         (tf-path-click 'regexp)
         ,@body))))

(defun tf-path-reply (callback reply focused)
  "以 FOCUSED 指定視窗焦點狀態，將 REPLY 送到 CALLBACK。"
  (should (functionp callback))
  (cl-letf (((symbol-function 'frame-focus-state) (lambda (&optional _) focused)))
    (funcall callback reply)))

(defun tf-path-next-command (key)
  "執行 KEY，模擬命令迴圈的操作前通知。"
  (let ((this-command (key-binding (kbd key))) (last-input-event (aref (kbd key) 0)))
    (run-hooks 'pre-command-hook)
    (tf-path-key key)))

(ert-deftest tf-find-in-path-send-wait ()
  "等待正規式驗證，連按兩次也只送一次，不畫彈窗預覽。"
  (dolist (mouse '(nil t))
    (tf-path-regexp
      (when mouse (tf-path-wait-for (lambda () answer)))
      (tf-path-send mouse)
      (should answer)
      (should-not calls)
      (should-not stopped)
      (tf-path-has 'footer "等待")
      (tf-path-next-command tf-path-send-key)
      (let ((row (make-traceforge-text-row :file file :line 2 :text tf-path-line :ranges '((4 . 9))))
            rendered)
        (cl-letf (((symbol-function 'traceforge-text-preview-render) (lambda (&rest _) (setq rendered t))))
          (tf-path-reply answer (list :rows (list row) :count 1) t)
          (should-not rendered)))
      (should (traceforge-text-request-regexp (tf-path-sent calls)))
      (should-not stopped))))

(ert-deftest tf-find-in-path-send-invalid ()
  "正規式驗證失敗時保留查詢欄並提示原因。"
  (dolist (mouse '(nil t))
    (tf-path-regexp
      (tf-path-send mouse)
      (tf-path-reply answer tf-path-send-bad t)
      (should-not calls)
      (tf-path-focused 'query)
      (tf-path-has 'footer tf-path-send-error)
      (tf-path-has 'results tf-path-send-error))))

(ert-deftest tf-find-in-path-send-stale ()
  "修改條件或關閉彈窗後，舊查詢即使有回覆也不得再送出。"
  (dolist (change '(query option close))
    (tf-path-regexp
      (tf-path-send nil)
      (should (functionp answer))
      (pcase change
        ('query (tf-path-input tf-path-missing))
        ('option (tf-path-click 'word))
        ('close (tf-path-key tf-path-escape)))
      (should (eq stopped 'pending))
      (tf-path-reply answer tf-path-send-valid t)
      (should-not calls)
      (if (eq change 'close) (should-not traceforge-find-in-path--frame) (tf-path-focused 'query)))))

(ert-deftest tf-find-in-path-send-interrupted ()
  "其他命令、切換欄位、開啟歷史或離開應用程式時，只取消送出，保留搜尋。"
  (dolist (action (list tf-path-down tf-path-tab tf-path-history-key nil))
    (tf-path-regexp
      (when (equal action tf-path-tab)
        (tf-path-click 'mask)
        (tf-path-key tf-path-tab))
      (tf-path-send t)
      (should (functionp answer))
      (when action (tf-path-next-command action))
      (tf-path-reply answer tf-path-send-valid (and action t))
      (should-not calls)
      (should-not stopped)
      (should-not traceforge-find-in-path--job)
      (tf-path-has 'results tf-path-empty)
      (when (equal action tf-path-history-key) (should (tf-path-menu)))
      (tf-path-focused (if (equal action tf-path-tab) 'mask 'query)))))

(ert-deftest tf-find-in-path-send-failure ()
  "關窗後才發生的送出錯誤仍有診斷，不向行程回呼拋出錯誤。"
  (tf-path-regexp
    (tf-path-send nil)
    (cl-letf (((symbol-function 'traceforge-find-window-search)
               (lambda (&rest _) (user-error "%s" tf-path-send-error))))
      (tf-path-reply answer tf-path-send-valid t))
    (should-not traceforge-find-in-path--frame)
    (should (string-search tf-path-send-error (or (current-message) "")))))

(ert-deftest tf-find-in-path-send-live ()
  "用真實 rg 從彈窗的前一百筆重新查詢全部一百二十筆，聚焦首筆。"
  (tf-path
    (let ((lines (apply #'concat (make-list 120 (concat tf-path-word "\n")))))
      (tf-path-create file lines)
      (unwind-protect
          (progn
            (traceforge-find-window-mode 1)
            (tf-path-search)
            (should (= 100 (length traceforge-find-in-path--rows)))
            (tf-path-key tf-path-down)
            (tf-path-send nil)
            (should-not traceforge-find-in-path--frame)
            (tf-path-wait-for (lambda () (buffer-live-p traceforge-find-window--tree)))
            (should (eq (window-buffer (selected-window)) traceforge-find-window--tree))
            (with-current-buffer traceforge-find-window--tree (should (string-search "120 results" (buffer-string))))
            (with-current-buffer traceforge-find-window--preview
              (should (equal (buffer-string) lines))
              (should (= 1 (line-number-at-pos)))))
        (traceforge-find-window-mode -1)))))

(ert-deftest tf-find-in-path-send-button ()
  "按鈕與提示在不同區域，點擊灰色提示不送出。"
  (tf-path-dock
    (tf-path-search)
    (redisplay t)
    (let* ((buffer (tf-path-buffer 'footer)) (window (get-buffer-window buffer t))
           (hint (with-current-buffer buffer (goto-char (point-min)) (search-forward "Ctrl+Enter")
                                      (match-beginning 0)))
           (start (with-current-buffer buffer
                    (text-property-any (point-min) (point-max) 'traceforge-control 'find-window)))
           (label (with-current-buffer buffer (goto-char (point-min)) (search-forward tf-path-send-label)
                                       (match-beginning 0))))
      (should (get-text-property label 'mouse-face buffer))
      (should-not (get-text-property hint 'traceforge-control buffer))
      (dolist (pair (list (cons hint 393) (cons start 462)))
        (let* ((pos (posn-at-point (car pair) window))
               (left (car (posn-x-y pos))))
          (should (<= (abs (- left (traceforge-popup-px (cdr pair)))) (traceforge-popup-px 4)))))
      (tf-path-event buffer hint 'mouse-1)
      (should-not calls)
      (tf-path-focused 'query)
      (tf-path-event buffer label 'mouse-1)
      (tf-path-sent calls))))

(defun tf-path-plain-click (buffer pos)
  "確認 BUFFER 的 POS 在控制項外，以該區預設鍵位處理點擊。"
  (should (integerp pos))
  (with-current-buffer buffer
    (should-not (get-text-property pos 'traceforge-control))
    (should (eq (key-binding [mouse-1] nil nil pos)
                (lookup-key (current-local-map) [mouse-1]))))
  (tf-path-event buffer pos 'mouse-1))

(ert-deftest tf-find-in-path-send-margin ()
  "按鈕右側與下方的空白不能沿用按鈕的點擊動作。"
  (tf-path-dock
    (tf-path-search)
    (redisplay t)
    (let* ((buffer (tf-path-buffer 'footer)) (window (get-buffer-window buffer t))
           (width (window-pixel-width window)) (height (window-pixel-height window)))
      (dolist (offset '((11 . 20) (106 . 3)))
        (let* ((x (- width (traceforge-popup-px (car offset))))
               (y (- height (traceforge-popup-px (cdr offset))))
               (pos (posn-point (posn-at-x-y x y window))))
          (tf-path-plain-click buffer pos)
          (should-not calls)
          (tf-path-focused 'query)))
      (tf-path-click 'find-window)
      (tf-path-sent calls))))

(defun tf-path-blank (role)
  "點擊 ROLE 內容下方及右側的空白，條件、歷史、提示和焦點都不得改變。"
  (redisplay t)
  (let* ((buffer (tf-path-buffer role)) (window (get-buffer-window buffer t))
         (width (window-pixel-width window)) (height (window-pixel-height window))
         (options (copy-sequence traceforge-find-in-path--options))
         (query (tf-path-text 'query))
         (focus (selected-window)) (footer (tf-path-text 'footer)))
    (dolist (xy (list (cons (/ width 2) (- height 3)) (cons (- width 5) (/ height 2))))
      (let ((pos (posn-point (posn-at-x-y (car xy) (cdr xy) window))))
        (tf-path-plain-click buffer pos)
        (should (equal traceforge-find-in-path--options options))
        (should (equal query (tf-path-text 'query)))
        (should-not (tf-path-menu))
        (should (equal footer (tf-path-text 'footer)))
        (should (eq focus (selected-window)))
        (should-not traceforge-find-in-path--ticket)))))

(ert-deftest tf-find-in-path-margin-header ()
  "在檔名遮罩控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-search)
    (tf-path-blank 'header)
    (tf-path-click 'mask)
    (should (memq 'mask traceforge-find-in-path--options))))

(ert-deftest tf-find-in-path-margin-search ()
  "在查詢歷史控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-memorize tf-path-missing)
    (tf-path-search)
    (tf-path-blank 'search)
    (tf-path-click 'history)
    (should (tf-path-menu))))

(ert-deftest tf-find-in-path-margin-switches ()
  "在正規式控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-search)
    (tf-path-blank 'switches)
    (tf-path-click 'regexp)
    (should (memq 'regexp traceforge-find-in-path--options))))

(ert-deftest tf-find-in-path-margin-folders ()
  "在搜尋子目錄控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-search)
    (tf-path-click 'directory)
    (tf-path-wait)
    (tf-path-blank 'folders)
    (tf-path-click 'recursive)
    (should (memq 'top-only traceforge-find-in-path--options))))

(ert-deftest tf-find-in-path-margin-extra ()
  "在釘選控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-search)
    (tf-path-blank 'extra)
    (tf-path-click 'pin)
    (tf-path-has 'footer "尚未支援")))

(ert-deftest tf-find-in-path-margin-scopes ()
  "在範圍控制項旁點擊無作用，點擊控制項本身仍有回應。"
  (tf-path
    (tf-path-search)
    (tf-path-blank 'scopes)
    (tf-path-click 'scope)
    (tf-path-has 'footer "尚未支援")))

(ert-deftest tf-find-in-path-margin-recurse ()
  "無命中連結下方的空白不會把搜尋範圍擴大至子目錄。"
  (tf-path
    (tf-path-search tf-path-missing)
    (tf-path-click 'directory)
    (tf-path-click 'recursive)
    (tf-path-wait)
    (tf-path-has 'results tf-path-recurse-label)
    (tf-path-blank 'results)
    (tf-path-click 'recurse)
    (should-not (memq 'top-only traceforge-find-in-path--options))))

(defun tf-path-gap (role control &optional offset)
  "點擊 ROLE 的 CONTROL 右側 OFFSET 像素，預設緊鄰一像素。"
  (redisplay t)
  (let* ((buffer (tf-path-buffer role)) (window (get-buffer-window buffer t))
         (xy (with-current-buffer buffer
               (let* ((start (text-property-any (point-min) (point-max) 'traceforge-control control))
                      (end (next-single-property-change start 'traceforge-control nil (point-max))))
                 (posn-x-y (posn-at-point end window)))))
         (x (+ (car xy) (or offset 1))) (y (+ (cdr xy) (traceforge-popup-px 9)))
         (focus (selected-window)) (options (copy-sequence traceforge-find-in-path--options))
         (footer (tf-path-text 'footer)))
    (should (< x (window-pixel-width window)))
    (tf-path-plain-click buffer (posn-point (posn-at-x-y x y window)))
    (should (eq focus (selected-window)))
    (should-not (tf-path-menu))
    (should (equal options traceforge-find-in-path--options))
    (should (equal footer (tf-path-text 'footer)))
    (should-not traceforge-find-in-path--ticket)))

(ert-deftest tf-find-in-path-gap-mask ()
  "點擊檔名遮罩控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-gap 'header 'mask)))

(ert-deftest tf-find-in-path-gap-regexp ()
  "點擊正規式控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-gap 'switches 'regexp)))

(ert-deftest tf-find-in-path-gap-recursive ()
  "點擊遞迴搜尋控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-click 'directory)
    (tf-path-wait)
    (tf-path-gap 'folders 'recursive)))

(ert-deftest tf-find-in-path-gap-history ()
  "點擊查詢歷史控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-memorize tf-path-missing)
    (tf-path-search)
    (tf-path-gap 'search 'history)))

(ert-deftest tf-find-in-path-gap-pin ()
  "點擊釘選控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-gap 'extra 'pin)))

(ert-deftest tf-find-in-path-gap-scope ()
  "點擊搜尋範圍控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-gap 'scopes 'scope)))

(ert-deftest tf-find-in-path-gap-new-tab ()
  "點擊新分頁控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search)
    (tf-path-gap 'footer 'new-tab)
    (tf-path-gap 'footer 'new-tab 20)))

(ert-deftest tf-find-in-path-gap-find-window ()
  "點擊工具窗控制項緊鄰的空白處不執行動作。"
  (tf-path-dock
    (tf-path-search)
    (tf-path-gap 'footer 'find-window)
    (should-not calls)))

(ert-deftest tf-find-in-path-gap-recurse ()
  "點擊搜尋子目錄控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search tf-path-missing)
    (dolist (control '(directory recursive case)) (tf-path-click control))
    (tf-path-wait)
    (should (memq 'top-only traceforge-find-in-path--options))
    (should (memq 'case traceforge-find-in-path--options))
    (tf-path-gap 'results 'recurse)
    (tf-path-gap 'results 'recurse 20)))

(ert-deftest tf-find-in-path-gap-reset ()
  "點擊清除選項控制項緊鄰的空白處不執行動作。"
  (tf-path
    (tf-path-search tf-path-missing)
    (dolist (control '(directory recursive case)) (tf-path-click control))
    (tf-path-wait)
    (should (memq 'top-only traceforge-find-in-path--options))
    (should (memq 'case traceforge-find-in-path--options))
    (tf-path-gap 'results 'reset)))

(ert-deftest tf-find-in-path-occ-background ()
  "查詢彈窗攔截工具窗的上下跳轉，不將操作送到背景。"
  (tf-path-dock
    (tf-path-search)
    (dolist (key '("C-M-<up>" "C-M-<down>"))
      (should (eq (key-binding (kbd key)) #'ignore))
      (tf-path-key key)
      (tf-path-focused 'query)
      (should (equal (tf-path-text 'query) tf-path-word)))
    (should-not calls)))

(ert-deftest tf-find-in-path-select-auto ()
  "自動全選後按 End，再輸入會追加文字。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-key)
    (should (equal tf-path-welcome (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro [end ?x])
    (should (equal (concat tf-path-welcome "x") (buffer-string)))))

(ert-deftest tf-find-in-path-select-manual ()
  "查詢欄 Ctrl+A 後可按 End 追加文字。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-key)
    (should (equal tf-path-welcome (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (kbd "<end> C-a <end> x"))
    (should (equal (concat tf-path-welcome "x") (buffer-string)))))

(ert-deftest tf-find-in-path-select-switch ()
  "自動全選後切回工作台，接著輸入可直接取代查詢。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-key)
    (should (equal tf-path-welcome (buffer-string)))
    (should (use-region-p))
    (execute-kbd-macro (vector (list 'switch-frame home)))
    (should (use-region-p))
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))))

(ert-deftest tf-find-in-path-replace-undo ()
  "鍵入取代自動全選的查詢後，按一次復原可還原原文。"
  (tf-path
    (goto-char (point-min))
    (push-mark (line-end-position) t t)
    (tf-path-key tf-path-key)
    (should (equal tf-path-welcome (buffer-string)))
    (should (use-region-p))
    (undo-boundary)
    (execute-kbd-macro "x")
    (should (equal "x" (buffer-string)))
    (undo-boundary)
    (execute-kbd-macro (kbd "C-z"))
    (should (equal tf-path-welcome (buffer-string)))))

(defun tf-find-in-path-run ()
  "在原生 Windows 視窗執行跨檔搜尋測試。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 185 49)
  (let ((stats (ert-run-tests-batch "^tf-find-in-path-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-find-in-path-run 95)
