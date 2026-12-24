;;; code-mereology-leaf: lisp/sd-leaf-navigation.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-workbench)
(require 'traceforge-trust)
(require 'traceforge-navigation)
(require 'eglot)

(defconst tf-nv-text "首行\na😀中b\n第三行\n" "用於核對行號和欄位編碼的文件。")
(defconst tf-nv-unsaved "未儲存\n" "僅存在緩衝區的首行。")
(defconst tf-nv-top '(0 . 0) "第一行開頭。")
(defconst tf-nv-chinese '(1 . 3) "以 UTF-16 指向中文字的位置。")
(defconst tf-nv-disk '(1 0) "模擬早於磁碟版本的時間。")
(defconst tf-nv-utf16 #'eglot-move-to-utf-16-linepos "以 UTF-16 定位。")
(defconst tf-nv-char ?中 "在表情符號之後的中文字。")

(defun tf-nv-write (path content)
  "將 CONTENT 寫入 PATH，不影響同名分頁。"
  (let ((coding-system-for-write 'utf-8-dos))
    (with-temp-file path (insert content)))
  path)

(defun tf-nv-clean (base)
  "卸下工作台，清除僅屬於測試目錄 BASE 的文件。"
  (traceforge-workbench-stop)
  (dolist (buf (buffer-list))
    (let ((file (buffer-file-name buf)))
      (when (and file (string-prefix-p base file t))
        (with-current-buffer buf (set-buffer-modified-p nil))
        (kill-buffer buf))))
  (delete-directory base t))

(defmacro tf-nv (&rest body)
  "在包含同名前綴相鄰目錄的工作台執行 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-nv-" t)))
          (root (expand-file-name "測試 A/" base))
          (outside (expand-file-name "測試 A-old/" base))
          (src (expand-file-name "main.txt" root))
          (peer (expand-file-name "中文 甲.txt" root))
          (lib (expand-file-name "external.go" outside))
          (create-lockfiles nil) (make-backup-files nil))
     (unwind-protect
         (progn
           (make-directory root)
           (make-directory outside)
           (tf-nv-write peer tf-nv-text)
           (tf-nv-write lib tf-nv-text)
           (traceforge-workbench-start root (find-file-noselect (tf-nv-write src tf-nv-text)))
           (redisplay t)
           ,@body)
       (tf-nv-clean base))))

(defun tf-nv-jump (file &optional pos)
  "以 UTF-16 跳到 FILE 的 POS，預設為檔首。"
  (traceforge-navigation-jump file (or pos tf-nv-top) tf-nv-utf16))

(defun tf-nv-select ()
  "選取目前檔案的前兩個字。"
  (goto-char (point-min))
  (push-mark (point) t t)
  (forward-char 2)
  (should (use-region-p)))

(defun tf-nv-refuse (&rest _)
  "測試期間禁止詢問使用者。"
  (ert-fail "意外的互動提示"))

(ert-deftest tf-nv-coordinates ()
  "使用呼叫端指定的編碼，將三種欄位值換成相同位置。"
  (tf-nv
    (dolist (item '((5 . eglot-move-to-utf-8-linepos)
                    (3 . eglot-move-to-utf-16-linepos)
                    (2 . eglot-move-to-utf-32-linepos)))
      (tf-nv-select)
      (traceforge-navigation-jump src (cons 1 (car item)) (cdr item))
      (should (eq (char-after) tf-nv-char))
      (should-not mark-active)
      (should (equal (traceforge-workbench-tabs) (list (current-buffer)))))))

(ert-deftest tf-nv-line-ends ()
  "UTF-16 半個字元停在字元之後，欄超長時停行尾，尾端空行有效。"
  (tf-nv
    (tf-nv-jump src '(1 . 2))
    (should (eq (char-after) tf-nv-char))
    (tf-nv-jump src '(1 . 2147483647))
    (should (eolp))
    (should (= 2 (line-number-at-pos)))
    (tf-nv-jump src '(3 . 0))
    (should (eobp))
    (should (bolp))))

(ert-deftest tf-nv-empty ()
  "空檔第零行有效。"
  (tf-nv
    (tf-nv-jump (tf-nv-write peer ""))
    (should (equal buffer-file-name peer))
    (should (and (bobp) (eobp)))))

(ert-deftest tf-nv-missing-row ()
  "無尾換行時不能跳到下一行。失敗後目標分頁仍開啟，位置和選取不變。"
  (tf-nv
    (tf-nv-write peer "沒有換行")
    (let ((err (should-error (tf-nv-jump peer '(1 . 0)) :type 'user-error)))
      (should (string-search "變更" (error-message-string err))))
    (should (equal buffer-file-name peer))
    (should (bobp))
    (tf-nv-select)
    (should-error (tf-nv-jump peer '(2147483647 . 0)) :type 'user-error)
    (should (use-region-p))
    (should (= 1 (mark)))
    (should (= 3 (point)))
    (should (equal (buffer-string) "沒有換行"))))

(ert-deftest tf-nv-narrow ()
  "行號以完整文件為準，只有跳出限制區時才放寬。"
  (tf-nv
    (forward-line 1)
    (let ((low (point)) (high (line-end-position)))
      (narrow-to-region low high)
      (tf-nv-jump src tf-nv-chinese)
      (should (eq (char-after) tf-nv-char))
      (should (= (point-min) low))
      (should (= (point-max) high))
      (tf-nv-jump src)
      (should-not (buffer-narrowed-p))
      (should (= 1 (point))))))

(ert-deftest tf-nv-scroll ()
  "可見的目標不捲動，不可見的目標移到視窗中間。"
  (tf-nv
    (erase-buffer)
    (dotimes (n 220) (insert (format "row %d\n" n)))
    (goto-char (point-min))
    (redisplay t)
    (let ((start (window-start)))
      (tf-nv-jump src '(4 . 0))
      (redisplay t)
      (should (= start (window-start))))
    (should-not (pos-visible-in-window-p (point-max)))
    (tf-nv-jump src '(120 . 0))
    (redisplay t)
    (should (= 121 (line-number-at-pos)))
    (should (pos-visible-in-window-p))
    (let* ((pos (posn-at-point))
           (height (cdr (window-text-pixel-size nil (line-beginning-position)
                                                (line-beginning-position 2)))))
      (should pos)
      (let ((middle (+ (cdr (posn-x-y pos)) (/ height 2.0))))
        (should (<= (abs (- middle (/ (window-body-height nil t) 2.0))) height))))))

(ert-deftest tf-nv-open ()
  "在 Project 觸發時回到中央，在原分頁右邊開啟專案內資源檔。"
  (tf-nv
    (traceforge-workbench-open lib)
    (traceforge-workbench-open src)
    (traceforge-workbench-project)
    (should-not (eq (selected-window) (traceforge-workbench-editor-window)))
    (tf-nv-jump peer tf-nv-chinese)
    (should (eq (selected-window) (traceforge-workbench-editor-window)))
    (should (equal (mapcar #'buffer-file-name (traceforge-workbench-tabs)) (list src peer lib)))
    (should (eq (char-after) tf-nv-char))
    (should-not buffer-read-only)))

(ert-deftest tf-nv-existing ()
  "磁碟已改動時保留既有分頁，以未存版本定位，不要求重新載入。"
  (tf-nv
    (let ((original (current-buffer)))
      (insert tf-nv-unsaved)
      (traceforge-workbench-open peer)
      (tf-nv-write src "已被另一程式取代")
      (with-current-buffer original (set-visited-file-modtime tf-nv-disk))
      (cl-letf (((symbol-function 'yes-or-no-p) #'tf-nv-refuse)
                ((symbol-function 'y-or-n-p) #'tf-nv-refuse))
        (tf-nv-jump (upcase src) '(2 . 3)))
      (should (eq (current-buffer) original))
      (should (eq (char-after) tf-nv-char))
      (should (buffer-modified-p))
      (should (equal (buffer-string) (concat tf-nv-unsaved tf-nv-text)))
      (should (= 2 (length (traceforge-workbench-tabs)))))))

(ert-deftest tf-nv-changed ()
  "未修改的已開啟分頁也不自動重新讀取磁碟版本。"
  (tf-nv
    (tf-nv-write src "磁碟")
    (set-visited-file-modtime tf-nv-disk)
    (let ((revert-without-query '(".")))
      (cl-letf (((symbol-function 'yes-or-no-p) #'tf-nv-refuse)
                ((symbol-function 'y-or-n-p) #'tf-nv-refuse))
        (tf-nv-jump src)))
    (should (equal (buffer-string) tf-nv-text))
    (should-not (buffer-modified-p))))

(ert-deftest tf-nv-external ()
  "相鄰目錄即使具有相同前綴，新開的 Go 檔仍為唯讀。"
  (tf-nv
    (tf-nv-jump lib)
    (should (equal buffer-file-name lib))
    (should buffer-read-only)
    (should-error (insert "禁止寫入") :type 'buffer-read-only)))

(ert-deftest tf-nv-editable ()
  "原本開啟的專案外分頁保留編輯狀態與未存內容。"
  (tf-nv
    (traceforge-workbench-open lib)
    (insert tf-nv-unsaved)
    (traceforge-workbench-open src)
    (tf-nv-jump lib)
    (should-not buffer-read-only)
    (should (equal (buffer-string) (concat tf-nv-unsaved tf-nv-text)))))

(ert-deftest tf-nv-rejected ()
  "不開啟專案外文字檔、網路、裝置、目錄、相對或不存在的路徑。"
  (tf-nv
    (let ((external (tf-nv-write (expand-file-name "other.txt" outside) "專案外"))
          (tabs (traceforge-workbench-tabs))
          (editor (selected-window)))
      (dolist (path (list external "//server/share/f.go" "//?/C:/test.go" "//./NUL"
                          "x.go" (expand-file-name "not-found.go" root) root
                          (expand-file-name "NUL" root) (expand-file-name "CON.go" root)))
        (let ((before (seq-filter #'buffer-file-name (buffer-list))))
          (should-error (tf-nv-jump path) :type 'user-error)
          (should (equal before (seq-filter #'buffer-file-name (buffer-list)))))
        (should (equal tabs (traceforge-workbench-tabs)))
        (should (eq editor (selected-window)))
        (should (equal buffer-file-name src))))))

(ert-deftest tf-nv-arguments ()
  "拒絕無效的座標或欄位函式，不開啟目標檔。"
  (tf-nv
    (dolist (pos '(1 (-1 . 0) (0 . -1) (0 . 1.5) (0 1)))
      (should-error (tf-nv-jump peer pos) :type 'wrong-type-argument))
    (should-error (traceforge-navigation-jump peer tf-nv-top nil) :type 'wrong-type-argument)
    (should-not (get-file-buffer peer))))

(ert-deftest tf-nv-stopped ()
  "工作台未啟動時說明原因。"
  (tf-nv
    (traceforge-workbench-stop)
    (let ((err (should-error (tf-nv-jump peer) :type 'user-error)))
      (should (string-search "工作台" (error-message-string err))))
    (should-not (get-file-buffer peer))))

(defun tf-nv-run ()
  "在原生視窗執行工作台導覽測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (set-frame-size nil 160 40)
  (traceforge-actions-mode 1)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((stats (ert-run-tests-batch "^tf-nv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-nv-run 95)
