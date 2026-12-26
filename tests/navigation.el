;;; code-mereology-leaf: lisp/sd-leaf-navigation.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-workbench)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-navigation)
(require 'traceforge-find)
(require 'traceforge-search)
(require 'traceforge-find-window)
(require 'traceforge-find-in-path)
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

(defun tf-nv-revisit (path other)
  "切到 OTHER，再用不同大小寫的 PATH 返回可編輯的原分頁。"
  (let ((original (current-buffer)))
    (should-not (equal path buffer-file-name))
    (traceforge-workbench-open other)
    (let ((start (with-current-buffer "*Messages*" (point-max))))
      (tf-nv-jump path tf-nv-chinese)
      (should (eq original (current-buffer)))
      (should (eq tf-nv-char (char-after)))
      (should-not buffer-read-only)
      (with-current-buffer "*Messages*"
        (should-not (string-search "are the same file" (buffer-substring start (point-max))))))))

(ert-deftest tf-nv-drive-case ()
  "專案內檔案只變更磁碟機代號大小寫，沿用原分頁且不提示。"
  (tf-nv
    (let* ((drive (substring src 0 1))
           (other (if (equal drive (upcase drive)) (downcase drive) (upcase drive))))
      (tf-nv-revisit (concat other (substring src 1)) peer))))

(ert-deftest tf-nv-path-case ()
  "專案外檔案的完整路徑改成大寫，沿用可編輯分頁且不提示。"
  (tf-nv
    (traceforge-workbench-open lib)
    (tf-nv-revisit (upcase lib) peer)))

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

(defconst tf-nv-first-char '(0 . 1) "第一行的第二個字元。")
(defconst tf-nv-third '(2 . 0) "第三行行首。")
(defconst tf-nv-limit 100 "每個方向的最大筆數。")

(defmacro tf-nv-history (&rest body)
  "在啟用導覽歷史的工作台執行 BODY。"
  (declare (indent 0))
  `(tf-nv
     (traceforge-navigation-mode 1)
     ,@body))

(defun tf-nv-at (path row column)
  "確認中央檔案 PATH 目前位在零起算的 ROW 行及 COLUMN 字元。"
  (should (eq (traceforge-workbench-editor-window) (selected-window)))
  (should (equal buffer-file-name path))
  (save-restriction
    (widen)
    (should (= (1+ row) (line-number-at-pos)))
    (should (= column (- (point) (line-beginning-position))))))

(ert-deftest tf-nv-history-roundtrip ()
  "按返回可依次還原不同檔案與同檔位置，前進回到實際離開位置。"
  (tf-nv-history
    (tf-nv-jump src tf-nv-first-char)
    (tf-nv-jump peer tf-nv-chinese)
    (forward-char)
    (traceforge-workbench-project)
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-forward)
    (tf-nv-at src 0 1)
    (traceforge-navigation-forward)
    (tf-nv-at peer 1 3)
    (should (= 2 (length (traceforge-workbench-tabs))))))

(ert-deftest tf-nv-history-branch ()
  "回到前一筆後，拒絕開檔或原地跳轉不影響前進，真正跳轉才清空。"
  (tf-nv-history
    (tf-nv-jump peer)
    (traceforge-navigation-back)
    (tf-nv-jump src)
    (let ((external (tf-nv-write (expand-file-name "側.txt" outside) tf-nv-text)))
      (should-error (tf-nv-jump external) :type 'user-error))
    (should-not traceforge-navigation--back)
    (traceforge-navigation-forward)
    (tf-nv-at peer 0 0)
    (traceforge-navigation-back)
    (tf-nv-jump src tf-nv-third)
    (traceforge-navigation-forward)
    (tf-nv-at src 2 0)))

(ert-deftest tf-nv-history-changed-row ()
  "跨檔才發現列失效時仍能回到來源；同檔失敗不新增一筆。"
  (tf-nv-history
    (forward-char)
    (should-error (tf-nv-jump peer '(10 . 1)) :type 'user-error)
    (should-error (tf-nv-jump peer '(20 . 1)) :type 'user-error)
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)
    (traceforge-navigation-forward)
    (tf-nv-at peer 0 0)))

(ert-deftest tf-nv-history-selection ()
  "依原本的方向還原選取，沒有選取時取消反白。"
  (tf-nv-history
    (goto-char (point-max))
    (push-mark (point) t t)
    (goto-char (point-min))
    (forward-char)
    (tf-nv-jump src tf-nv-chinese)
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)
    (should (use-region-p))
    (should (= (point-max) (mark)))
    (traceforge-navigation-forward)
    (tf-nv-at src 1 2)
    (should-not mark-active)))

(ert-deftest tf-nv-history-edits ()
  "插入兩行後回到原行欄，保留未存修改，不追蹤原字元。"
  (tf-nv-history
    (search-forward "a😀")
    (tf-nv-jump src)
    (insert "\n\n")
    (traceforge-navigation-back)
    (tf-nv-at src 1 0)
    (should (eolp))
    (should (buffer-modified-p))
    (should (string-prefix-p "\n\n" (buffer-string)))))

(ert-deftest tf-nv-history-shorter ()
  "換成較短內容後，游標與選取另一端都不超過檔尾。"
  (tf-nv-history
    (goto-char (point-max))
    (push-mark (point) t t)
    (goto-char 2)
    (tf-nv-jump peer)
    (with-current-buffer (get-file-buffer src)
      (erase-buffer)
      (insert "甲乙"))
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)
    (should (use-region-p))
    (should (= (point-max) (mark)))))

(ert-deftest tf-nv-history-view ()
  "長檔返回還原頂行。"
  (tf-nv-history
    (erase-buffer)
    (dotimes (i 180) (insert (format "%d\n" i)))
    (goto-char (point-min))
    (forward-line 60)
    (recenter 4)
    (redisplay t)
    (let ((start (window-start)))
      (tf-nv-jump src)
      (redisplay t)
      (traceforge-navigation-back)
      (redisplay t)
      (tf-nv-at src 60 0)
      (should (= start (window-start))))))

(ert-deftest tf-nv-history-view-shrunk ()
  "原頂行已被刪除時，返回檔尾仍看得到最後一行內容。"
  (tf-nv-history
    (erase-buffer)
    (dotimes (i 180) (insert (format "%d\n" i)))
    (goto-char (point-min))
    (forward-line 60)
    (recenter 4)
    (redisplay t)
    (should (> (line-number-at-pos (window-start)) 10))
    (tf-nv-jump peer)
    (with-current-buffer (get-file-buffer src)
      (erase-buffer)
      (dotimes (i 10) (insert (format "%d\n" i))))
    (traceforge-navigation-back)
    (redisplay t)
    (tf-nv-at src 10 0)
    (should (= (point) (point-max)))
    (should (< (window-start) (point-max)))
    (should (pos-visible-in-window-p (- (point-max) 2)))))

(ert-deftest tf-nv-history-range ()
  "游標與選取範圍都可見時維持限制，僅選取端越界也要放寬。"
  (tf-nv-history
    (tf-nv-select)
    (tf-nv-jump src tf-nv-chinese)
    (narrow-to-region 2 (point-max))
    (traceforge-navigation-back)
    (should-not (buffer-narrowed-p))
    (should (= (mark) 1))
    (narrow-to-region 2 (point-max))
    (traceforge-navigation-forward)
    (should (buffer-narrowed-p))
    (tf-nv-at src 1 2)))

(ert-deftest tf-nv-history-reopen ()
  "重開已關閉的外部 Go 分頁還原唯讀，仍開啟時尊重目前可編輯狀態。"
  (tf-nv-history
    (tf-nv-jump lib tf-nv-chinese)
    (traceforge-navigation-back)
    (traceforge-workbench-close (get-file-buffer lib))
    (traceforge-navigation-forward)
    (tf-nv-at lib 1 2)
    (should buffer-read-only)
    (tf-nv-jump src)
    (with-current-buffer (get-file-buffer lib) (read-only-mode -1))
    (traceforge-navigation-back)
    (tf-nv-at lib 1 2)
    (should-not buffer-read-only)))

(ert-deftest tf-nv-history-manual ()
  "歷史可以重開使用者原本在專案外開啟的非 Go 文件。"
  (tf-nv-history
    (let ((manual (tf-nv-write (expand-file-name "筆記.txt" outside) tf-nv-text)))
      (traceforge-workbench-open manual)
      (forward-char)
      (tf-nv-jump src)
      (traceforge-workbench-close (get-file-buffer manual))
      (traceforge-navigation-back)
      (tf-nv-at manual 0 1)
      (should-not buffer-read-only))))

(ert-deftest tf-nv-history-welcome ()
  "空工作台可返回，前進不會還原空頁。"
  (tf-nv-history
    (tf-nv-jump peer)
    (traceforge-workbench-close)
    (traceforge-workbench-close)
    (should-not (traceforge-workbench-tabs))
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (should-not traceforge-navigation--forward)
    (traceforge-navigation-forward)
    (tf-nv-at src 0 0)))

(ert-deftest tf-nv-history-missing ()
  "每次只移除一筆失效紀錄，不建立檔案或丟棄仍開啟的修改。"
  (tf-nv-history
    (tf-nv-jump peer)
    (insert tf-nv-unsaved)
    (tf-nv-jump lib)
    (delete-file peer)
    (traceforge-navigation-back)
    (tf-nv-at lib 0 0)
    (should-not (file-exists-p peer))
    (with-current-buffer (get-file-buffer peer)
      (should (buffer-modified-p))
      (should (string-prefix-p tf-nv-unsaved (buffer-string))))
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-forward)
    (tf-nv-at lib 0 0)))

(ert-deftest tf-nv-history-failure ()
  "工作台開檔失敗時保留兩向紀錄，之後可重試。"
  (tf-nv-history
    (tf-nv-jump peer)
    (tf-nv-jump lib)
    (traceforge-navigation-back)
    (cl-letf (((symbol-function 'traceforge-workbench-open)
               (lambda (_) (signal 'file-error '("開檔中斷")))))
      (should-error (traceforge-navigation-back) :type 'file-error))
    (tf-nv-at peer 0 0)
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-forward)
    (traceforge-navigation-forward)
    (tf-nv-at lib 0 0)))

(ert-deftest tf-nv-history-revoke ()
  "撤銷信任後仍能回到已瀏覽的分頁。"
  (tf-nv-history
    (let ((user-emacs-directory (expand-file-name "settings/" base))
          (traceforge-trust-changed-hook nil)
          (traceforge-trust-ui-session-hook nil))
      (make-directory user-emacs-directory)
      (traceforge-trust-update (list (cons root 'trusted)))
      (unwind-protect
          (progn
            (traceforge-trust-ui-mode 1)
            (should (traceforge-trust-ui-session))
            (tf-nv-jump lib)
            (traceforge-trust-update (list (cons root 'preview)))
            (should-not (traceforge-trust-ui-session))
            (traceforge-navigation-back)
            (tf-nv-at src 0 0))
        (traceforge-trust-ui-mode -1)))))

(ert-deftest tf-nv-history-limit ()
  "超過上限只保留最近的位置，連續返回與前進不重複記錄。"
  (tf-nv-history
    (erase-buffer)
    (insert (make-string (+ 3 tf-nv-limit) ?a))
    (dotimes (index (+ 2 tf-nv-limit))
      (tf-nv-jump src (cons 0 (1+ index))))
    (should (= (length traceforge-navigation--back) tf-nv-limit))
    (dotimes (_ (1+ tf-nv-limit)) (traceforge-navigation-back))
    (tf-nv-at src 0 2)
    (should (= (length traceforge-navigation--forward) tf-nv-limit))
    (dotimes (_ (1+ tf-nv-limit)) (traceforge-navigation-forward))
    (tf-nv-at src 0 (+ 2 tf-nv-limit))))

(ert-deftest tf-nv-history-reset ()
  "重複啟用保留紀錄，停用與關閉工作台則清除。"
  (tf-nv-history
    (tf-nv-jump peer)
    (traceforge-navigation-mode 1)
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-mode -1)
    (tf-nv-jump peer)
    (traceforge-navigation-mode 1)
    (should-not (or traceforge-navigation--back traceforge-navigation--forward))
    (traceforge-navigation-back)
    (tf-nv-at peer 0 0)
    (tf-nv-jump src)
    (traceforge-workbench-stop)
    (should-not traceforge-navigation-mode)
    (should-not (or traceforge-navigation--back traceforge-navigation--forward))))

(defconst tf-nv-end (kbd "C-<end>") "移到檔尾。")
(defconst tf-nv-home (kbd "C-<home>") "移到檔首。")
(defconst tf-nv-close (kbd "C-<f4>") "關閉分頁。")
(defconst tf-nv-matches "a a a" "三筆相同行內命中。")

(defconst tf-nv-hooks
  '((pre-command-hook . traceforge-navigation--before)
    (post-command-hook . traceforge-navigation--after)
    (kill-buffer-hook . traceforge-navigation--closing))
  "觀察命令與關閉文件的三個掛鉤。")

(defmacro tf-nv-input (&rest body)
  "在啟用編輯、尋找和導覽功能的工作台執行 BODY。"
  (declare (indent 0))
  `(tf-nv-history
     (unwind-protect
         (progn
           (traceforge-editing-mode 1)
           (traceforge-find-mode 1)
           ,@body)
       (traceforge-find-mode -1)
       (traceforge-editing-mode -1))))

(defun tf-nv-command (command &optional event)
  "依命令迴圈順序執行 COMMAND，滑鼠命令接收 EVENT。"
  (let ((this-command command) (real-this-command command) (last-command-event event))
    (run-hooks 'pre-command-hook)
    (unwind-protect
        (if event (funcall command event) (funcall command))
      (run-hooks 'post-command-hook))))

(defun tf-nv-tab (window)
  "從 WINDOW 分頁列的實際文字取得第一頁點擊命令。"
  (redisplay t)
  (let* ((y (/ (window-tab-line-height window) 2))
         (where (cl-loop for x from 1 to (window-body-width window t) by 4
                         for pos = (posn-at-x-y x y window)
                         for text = (car (posn-string pos))
                         when (and text (string-search "main.txt" text)) return pos))
         (command (and where (key-binding [tab-line down-mouse-1] nil nil where))))
    (should (eq command 'tab-line-select-tab))
    (tf-nv-command command (list 'down-mouse-1 where))))

(defun tf-nv-click (start &optional end)
  "在目前視窗按下與放開左鍵，從 START 拖曳到 END 或單擊。"
  (redisplay t)
  (let ((pos (posn-at-point start)))
    (execute-kbd-macro
     (vector (list 'down-mouse-1 pos)
             (if end (list 'drag-mouse-1 pos (posn-at-point end)) (list 'mouse-1 pos))))))

(ert-deftest tf-nv-input-project ()
  "從專案樹開檔後，返回原分頁離開時的行欄。"
  (tf-nv-input
    (forward-char)
    (traceforge-workbench-project)
    (goto-char (point-min))
    (search-forward (file-name-nondirectory peer))
    (execute-kbd-macro [return])
    (tf-nv-at peer 0 0)
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)))

(ert-deftest tf-nv-input-alt ()
  "左右快捷鍵每次切換都可返回，既有分頁不重新排列。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (forward-line)
    (execute-kbd-macro (kbd "M-<left> M-<right>"))
    (tf-nv-at peer 1 0)
    (should (= (length traceforge-navigation--back) 2))
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-back)
    (tf-nv-at peer 1 0)))

(ert-deftest tf-nv-input-native ()
  "焦點在專案樹時點擊原生分頁，返回中央文件。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (forward-char)
    (traceforge-workbench-project)
    (let ((editor (traceforge-workbench-editor-window)))
      (tf-nv-tab editor)
      (should (eq (window-buffer editor) (get-file-buffer src))))
    (traceforge-navigation-back)
    (tf-nv-at peer 0 1)))

(ert-deftest tf-nv-input-bar ()
  "尋找列的分頁切換只新增一筆。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (forward-char)
    (traceforge-find-open)
    (tf-nv-tab (selected-window))
    (should (eq (window-buffer (traceforge-workbench-editor-window)) (get-file-buffer src)))
    (should (= (length traceforge-navigation--back) 1))
    (traceforge-navigation-back)
    (tf-nv-at peer 0 1)))

(ert-deftest tf-nv-input-recent ()
  "從最近檔案彈窗開檔，只記錄一次來源位置。"
  (tf-nv-input
    (unwind-protect
        (progn
          (traceforge-search-mode 1)
          (traceforge-workbench-open peer)
          (forward-char)
          (traceforge-search-open 'recent)
          (execute-kbd-macro [return])
          (tf-nv-at src 0 0)
          (should (= (length traceforge-navigation--back) 1))
          (traceforge-navigation-back)
          (tf-nv-at peer 0 1))
      (traceforge-search-mode -1))))

(ert-deftest tf-nv-input-prompt ()
  "選檔命令內讀取名稱不覆蓋來源位置，取消不記錄。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (forward-char)
    (should (condition-case nil
                (minibuffer-with-setup-hook
                    (lambda () (setq unread-command-events (list ?\C-g)))
                  (tf-nv-command #'traceforge-workbench--open-files) nil)
              (quit t)))
    (should-not traceforge-navigation--back)
    (minibuffer-with-setup-hook
        (lambda ()
          (insert (buffer-name (get-file-buffer src)))
          (setq unread-command-events (list ?\r)))
      (tf-nv-command #'traceforge-workbench--open-files))
    (tf-nv-at src 0 0)
    (should (= (length traceforge-navigation--back) 1))
    (traceforge-navigation-back)
    (tf-nv-at peer 0 1)))

(ert-deftest tf-nv-input-close ()
  "關閉目前分頁後可以返回，復原被關閉的分頁位置。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (forward-line)
    (execute-kbd-macro tf-nv-close)
    (tf-nv-at src 0 0)
    (should-not (get-file-buffer peer))
    (traceforge-navigation-back)
    (tf-nv-at peer 1 0)))

(ert-deftest tf-nv-input-discard ()
  "關閉最後一頁並捨棄修改，返回時重開磁碟版本，游標截到檔尾。"
  (tf-nv-input
    (goto-char (point-max))
    (insert tf-nv-unsaved)
    (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'discard)))
      (execute-kbd-macro tf-nv-close))
    (should-not (traceforge-workbench-tabs))
    (traceforge-navigation-back)
    (tf-nv-at src 3 0)
    (should (equal (buffer-string) tf-nv-text))
    (should-not traceforge-navigation--forward)))

(ert-deftest tf-nv-input-refuse ()
  "取消、存檔失敗與背景關閉都不影響前進紀錄。"
  (tf-nv-input
    (tf-nv-jump peer)
    (traceforge-navigation-back)
    (insert tf-nv-unsaved)
    (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
      (execute-kbd-macro tf-nv-close))
    (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'save))
              ((symbol-function 'save-buffer) (lambda () (user-error "儲存失敗"))))
      (should-error (tf-nv-command #'traceforge-workbench-close) :type 'user-error))
    (tf-nv-command (lambda () (traceforge-workbench-close (get-file-buffer peer))))
    (should-not traceforge-navigation--back)
    (should (buffer-modified-p))
    (traceforge-navigation-forward)
    (tf-nv-at peer 0 0)))

(ert-deftest tf-nv-input-ends ()
  "檔首與檔尾依命令記錄，重複與重綁按鍵仍依實際移動判斷。"
  (tf-nv-input
    (execute-kbd-macro tf-nv-home)
    (should-not traceforge-navigation--back)
    (forward-char)
    (execute-kbd-macro tf-nv-end)
    (tf-nv-at src 3 0)
    (let ((overriding-local-map (define-keymap "<f12>" #'beginning-of-buffer)))
      (execute-kbd-macro [f12]))
    (tf-nv-at src 0 0)
    (should (= (length traceforge-navigation--back) 2))
    (traceforge-navigation-back)
    (tf-nv-at src 3 0)
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)))

(ert-deftest tf-nv-input-find ()
  "尋找欄的 F3 不記錄，文件的 F3 記錄原游標與選取。"
  (tf-nv-input
    (erase-buffer)
    (insert tf-nv-matches)
    (goto-char (point-min))
    (traceforge-find-open)
    (insert "a")
    (execute-kbd-macro [f3 escape])
    (tf-nv-at src 0 3)
    (should-not traceforge-navigation--back)
    (execute-kbd-macro [f3])
    (tf-nv-at src 0 5)
    (should (= (length traceforge-navigation--back) 1))
    (traceforge-navigation-back)
    (tf-nv-at src 0 3)
    (should (use-region-p))
    (should (= (mark) 3))))

(ert-deftest tf-nv-input-local ()
  "方向鍵、翻頁、輸入文字時不換算座標，保留前進紀錄。"
  (tf-nv-input
    (erase-buffer)
    (dotimes (_ 160) (insert tf-nv-text))
    (goto-char (point-min))
    (tf-nv-jump peer)
    (traceforge-navigation-back)
    (cl-letf (((symbol-function 'traceforge-navigation--coordinate) #'tf-nv-refuse))
      (execute-kbd-macro (kbd "<down> <right> <left> <up> <next> x")))
    (should (> (line-number-at-pos) 2))
    (should-not traceforge-navigation--back)
    (traceforge-navigation-forward)
    (tf-nv-at peer 0 0)))

(ert-deftest tf-nv-input-click ()
  "跨行點選保留按下前的位置並清空前進，同一行點選不新增。"
  (tf-nv-input
    (forward-char)
    (tf-nv-jump peer)
    (traceforge-navigation-back)
    (tf-nv-click 5)
    (tf-nv-at src 1 1)
    (should-not traceforge-navigation--forward)
    (tf-nv-click 7)
    (tf-nv-at src 1 3)
    (should (= (length traceforge-navigation--back) 1))
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)))

(ert-deftest tf-nv-input-drag ()
  "同行按下再跨行拖曳與點選專案樹不增加返回紀錄，前進可還原選取。"
  (tf-nv-input
    (traceforge-workbench-open peer)
    (tf-nv-jump src)
    (tf-nv-click 2 10)
    (should (use-region-p))
    (traceforge-navigation-back)
    (tf-nv-at peer 0 0)
    (traceforge-navigation-forward)
    (tf-nv-at src 2 1)
    (should (= (mark) 2))
    (traceforge-navigation-mode -1)
    (traceforge-navigation-mode 1)
    (should (use-region-p))
    (should-not traceforge-navigation--back)
    (traceforge-workbench-project)
    (goto-char (point-min))
    (search-forward (file-name-nondirectory peer))
    (tf-nv-click (1- (point)))
    (should-not traceforge-navigation--back)))

(ert-deftest tf-nv-input-travel ()
  "在命令中跳轉與往返不重複記錄。"
  (tf-nv-input
    (tf-nv-command (lambda () (tf-nv-jump peer)))
    (should (= (length traceforge-navigation--back) 1))
    (tf-nv-command #'traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (should-not traceforge-navigation--back)
    (tf-nv-command #'traceforge-navigation-forward)
    (tf-nv-at peer 0 0)
    (should (= (length traceforge-navigation--back) 1))
    (should-not traceforge-navigation--forward)))

(ert-deftest tf-nv-input-hooks ()
  "觀察命令時若出錯仍保留掛鉤，停用後完整移除。"
  (tf-nv-input
    (dolist (pair tf-nv-hooks)
      (should (memq (cdr pair) (default-value (car pair)))))
    (cl-letf (((symbol-function 'traceforge-navigation--coordinate)
               (lambda (_) (error "無法讀取座標"))))
      (execute-kbd-macro tf-nv-end))
    (should-not traceforge-navigation--back)
    (should (with-current-buffer "*Messages*"
              (save-excursion
                (goto-char (point-max))
                (search-backward "無法讀取座標" nil t))))
    (execute-kbd-macro tf-nv-home)
    (should (= (length traceforge-navigation--back) 1))
    (traceforge-navigation-mode -1)
    (dolist (pair tf-nv-hooks)
      (should-not (memq (cdr pair) (default-value (car pair)))))
    (execute-kbd-macro tf-nv-end)
    (should-not traceforge-navigation--back)))

(ert-deftest tf-nv-input-extend ()
  "向檔尾與檔首延伸選取不記錄。"
  (tf-nv-input
    (execute-kbd-macro (kbd "C-S-<end>"))
    (should (use-region-p))
    (tf-nv-at src 3 0)
    (execute-kbd-macro (kbd "<right> C-S-<home>"))
    (should (use-region-p))
    (tf-nv-at src 0 0)
    (should-not traceforge-navigation--back)))

(ert-deftest tf-nv-input-previous ()
  "編輯器內找上一筆保留出發時的選取，輸入列內的上一筆不記錄。"
  (tf-nv-input
    (erase-buffer)
    (insert tf-nv-matches)
    (goto-char (point-min))
    (traceforge-find-open)
    (insert "a")
    (execute-kbd-macro [f3 f3 S-f3 f3 escape])
    (tf-nv-at src 0 5)
    (should-not traceforge-navigation--back)
    (execute-kbd-macro [S-f3])
    (tf-nv-at src 0 3)
    (traceforge-navigation-back)
    (tf-nv-at src 0 5)
    (should (use-region-p))
    (should (= (mark) 5))))

(ert-deftest tf-nv-input-drag-away ()
  "在不同行按下後拖曳，返回原行，前進恢復整段選取。"
  (tf-nv-input
    (forward-char)
    (tf-nv-click 5 10)
    (should (use-region-p))
    (should (= 1 (length traceforge-navigation--back)))
    (traceforge-navigation-back)
    (tf-nv-at src 0 1)
    (should-not (use-region-p))
    (traceforge-navigation-forward)
    (tf-nv-at src 2 1)
    (should (use-region-p))
    (should (= 5 (mark)))))

(defconst tf-nv-hit "行" "在首行與第三行結尾的命中文字。")

(defun tf-nv-rows (file)
  "從 FILE 的範例原文建立兩筆搜尋結果。"
  (list (make-traceforge-text-row :file file :line 1 :text "首行" :ranges '((1 . 2)))
        (make-traceforge-text-row :file file :line 3 :text "第三行" :ranges '((2 . 3)))))

(defun tf-nv-confirm (file)
  "確認 Find in Files 中 FILE 的第二筆命中。"
  (let ((traceforge-find-in-path--rows (tf-nv-rows file))
        (traceforge-find-in-path--index 1))
    (tf-nv-command #'traceforge-find-in-path--confirm)))

(ert-deftest tf-nv-input-path ()
  "同一檔案的搜尋結果可返回。原地再次確認時保留前進。"
  (tf-nv-input
    (tf-nv-confirm src)
    (tf-nv-at src 2 2)
    (should (= 1 (length traceforge-navigation--back)))
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)
    (traceforge-navigation-forward)
    (tf-nv-jump peer)
    (traceforge-navigation-back)
    (tf-nv-confirm src)
    (should (= 1 (length traceforge-navigation--back)))
    (traceforge-navigation-forward)
    (tf-nv-at peer 0 0)))

(ert-deftest tf-nv-input-cross ()
  "跨檔搜尋結果只加入一筆返回位置。"
  (tf-nv-input
    (tf-nv-confirm peer)
    (tf-nv-at peer 2 2)
    (should (= 1 (length traceforge-navigation--back)))
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)))

(ert-deftest tf-nv-input-stopped ()
  "停用導覽後移除定位監聽，原本的搜尋跳轉仍能使用。"
  (tf-nv-input
    (should (memq #'traceforge-navigation--located traceforge-workbench-move-hook))
    (traceforge-navigation-mode -1)
    (should-not (memq #'traceforge-navigation--located traceforge-workbench-move-hook))
    (tf-nv-confirm src)
    (tf-nv-at src 2 2)
    (should-not traceforge-navigation--back)))

(ert-deftest tf-nv-input-symbol ()
  "跳至同一分頁的符號後可以返回。"
  (tf-nv-input
    (let ((item (make-traceforge-symbol :name "第三行" :line 3 :position 9 :file src
                                        :buffer (current-buffer) :version (traceforge-symbols--version))))
      (tf-nv-command (lambda () (traceforge-search--jump item))))
    (tf-nv-at src 2 0)
    (traceforge-navigation-back)
    (tf-nv-at src 0 0)))

(defun tf-nv-results (file)
  "在 Find 工具窗顯示 FILE 的兩筆搜尋結果。"
  (let ((request (make-traceforge-text-request :query tf-nv-hit :directory (traceforge-workbench-root)
                                               :limit 100 :byte-limit 10))
        receive)
    (cl-letf (((symbol-function 'traceforge-text-search-start)
               (lambda (_request callback) (setq receive callback))))
      (traceforge-find-window-search request 'project)
      (funcall receive (list :rows (tf-nv-rows file) :count 2)))
    (redisplay t)))

(ert-deftest tf-nv-input-results ()
  "只在結果樹移動不記錄，開啟、上一筆與下一筆各記錄一次。"
  (tf-nv-input
    (unwind-protect
        (progn
          (traceforge-find-window-mode 1)
          (tf-nv-results src)
          (should (eq (current-buffer) traceforge-find-window--tree))
          (execute-kbd-macro [down])
          (should-not traceforge-navigation--back)
          (execute-kbd-macro [return])
          (tf-nv-at src 2 2)
          (should (= 1 (length traceforge-navigation--back)))
          (tf-nv-command #'traceforge-find-window--previous)
          (tf-nv-at src 0 1)
          (should (= 2 (length traceforge-navigation--back)))
          (tf-nv-command #'traceforge-find-window--next)
          (tf-nv-at src 2 2)
          (should (= 3 (length traceforge-navigation--back)))
          (traceforge-navigation-back)
          (tf-nv-at src 0 1))
      (traceforge-find-window-mode -1))))

(ert-deftest tf-nv-input-global-results ()
  "全域命令回到 Find 巡覽時只記錄一次原位置。"
  (tf-nv-input
    (unwind-protect
        (progn
          (traceforge-find-window-mode 1)
          (tf-nv-results src)
          (traceforge-workbench-focus)
          (let* (asked (traceforge-find-window-occurrence-function
                        (lambda (direction) (setq asked direction) nil)))
            (execute-kbd-macro [C-M-down])
            (should (equal 1 asked)))
          (tf-nv-at src 2 2)
          (should (= 1 (length traceforge-navigation--back)))
          (traceforge-navigation-back)
          (tf-nv-at src 0 0))
      (traceforge-find-window-mode -1))))

(ert-deftest tf-nv-outside-py ()
  "外部 py 來源首次跳轉時成為唯讀分頁。"
  (tf-nv
    (let ((path (tf-nv-write (expand-file-name "external.py" outside) tf-nv-text)))
      (cl-letf (((symbol-function 'traceforge-lsp-source-p)
                 (lambda (file) (equal path file))))
        (tf-nv-jump path)
        (should (equal buffer-file-name path))
        (should buffer-read-only)))))

(ert-deftest tf-nv-outside-pyi ()
  "外部 PYI 來源首次跳轉時成為唯讀分頁。"
  (tf-nv
    (let ((path (tf-nv-write (expand-file-name "external.PYI" outside) tf-nv-text)))
      (cl-letf (((symbol-function 'traceforge-lsp-source-p)
                 (lambda (file) (equal path file))))
        (tf-nv-jump path)
        (should (equal buffer-file-name path))
        (should buffer-read-only)))))

(ert-deftest tf-nv-outside-java ()
  "專案外 Java 來源沿用協調器的實際判斷，首次跳轉時唯讀。"
  (tf-nv
    (let ((path (tf-nv-write (expand-file-name "External.java" outside) "class External {}\n")))
      (tf-nv-jump path)
      (should (equal buffer-file-name path))
      (should buffer-read-only))))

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
