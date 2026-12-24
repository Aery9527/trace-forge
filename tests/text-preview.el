;;; code-mereology-leaf: lisp/sd-leaf-text-preview.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-text-preview)

(defconst tf-pv-first "one two one" "第一行有兩個命中。")
(defconst tf-pv-last "last hit" "末行沒有換行。")
(defconst tf-pv-text (concat tf-pv-first "\n" tf-pv-last) "預覽應顯示的純文字。")
(defconst tf-pv-size (* 4 1024 1024) "完整預覽的檔案大小上限。")
(defconst tf-pv-limit 16384 "完整預覽的單行上限。")
(defconst tf-pv-tag '(:background "#f7d46b" :foreground "#191b1c") "預設命中樣式。")
(defconst tf-pv-header '("保留標頭") "由呼叫端提供的預覽標頭。")

(defun tf-pv-write (file text &optional coding)
  "用 CODING 或 UTF-8 將 TEXT 寫到 FILE。"
  (let ((coding-system-for-write (or coding 'utf-8-unix)))
    (with-temp-file file (insert text)))
  file)

(defun tf-pv-row (file text &optional line)
  "建立 FILE 第 LINE 行的 TEXT，預設第一行命中前三個字元。"
  (make-traceforge-text-row :file file :text text :line (or line 1) :ranges '((0 . 3))))

(defmacro tf-pv (&rest body)
  "準備兩個檔案、兩個獨立預覽及預設命中，執行 BODY。"
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-預覽 " t)))
          (file (expand-file-name "預覽 1.txt" root))
          (other (expand-file-name "preview 2.txt" root))
          (top (make-traceforge-text-row :file file :text tf-pv-first :line 1 :ranges '((0 . 3) (8 . 11))))
          (bottom (make-traceforge-text-row :file file :text tf-pv-last :line 2 :ranges '((5 . 8))))
          (left (generate-new-buffer " tf-pv-left"))
          (right (generate-new-buffer " tf-pv-right"))
          (create-lockfiles nil) (make-backup-files nil) (transient-mark-mode t))
     (unwind-protect
         (progn
           (tf-pv-write file (concat tf-pv-first "\r\n" tf-pv-last))
           (tf-pv-write other "two")
           (dolist (pane (list left right))
             (with-current-buffer pane
               (special-mode)
               (setq-local header-line-format tf-pv-header display-line-numbers nil)))
           ,@body)
       (dolist (buf (list left right (get-file-buffer file) (get-file-buffer other)))
         (when (buffer-live-p buf)
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))
       (delete-directory root t))))

(defmacro tf-pv-workbench (&rest body)
  "在原生工作台開啟第二個檔案，執行 BODY。"
  (declare (indent 0))
  `(tf-pv
     (let ((original (traceforge-actions-snapshot)))
       (unwind-protect
           (progn
             (traceforge-appearance-apply (traceforge-appearance-defaults))
             (traceforge-actions-mode 1)
             (traceforge-workbench-start root (find-file-noselect other))
             ,@body)
         (traceforge-workbench-stop)
         (traceforge-actions-restore original)
         (traceforge-actions-mode -1)))))

(defmacro tf-pv-count (&rest body)
  "在 BODY 內以 READS 記錄目標檔案的實際讀取次數。"
  (declare (indent 0))
  `(let ((reads 0) (original-read (symbol-function 'insert-file-contents-literally)))
     (cl-letf (((symbol-function 'insert-file-contents-literally)
                (lambda (path &rest options)
                  (when (equal file path) (cl-incf reads))
                  (apply original-read path options))))
       ,@body)))

(defconst tf-pv-prefix (* 256 1024) "摘要最多採用的磁碟位元組數。")
(defconst tf-pv-lines '("甲😀" "" "尾" "") "含空行和結尾換行的原文。")
(defconst tf-pv-codings
  '(utf-8-unix utf-8-with-signature-unix utf-16le-with-signature-unix utf-16be-with-signature-unix)
  "指定行可接受的磁碟編碼。")

(ert-deftest tf-preview-line-encoding ()
  "不開分頁，逐行去除簽名和一個 CR，保留空行及後續行的 BOM 字元。"
  (tf-pv
    (let ((before (current-window-configuration)) (origin (point)))
      (dolist (coding tf-pv-codings)
        (tf-pv-write file "甲😀\r\n\n尾\r\n" coding)
        (cl-loop for line from 1 for text in tf-pv-lines
                 do (should (equal (traceforge-text-preview-line file line) text)))
        (should-error (traceforge-text-preview-line file 5) :type 'user-error)
        (tf-pv-write file "a\r\r\n\ufeffb" coding)
        (should (equal (traceforge-text-preview-line file 1) "a\r"))
        (should (equal (traceforge-text-preview-line file 2) "\ufeffb"))
        (tf-pv-write file "" coding)
        (should (equal (traceforge-text-preview-line file 1) "")))
      (should-not (get-file-buffer file))
      (should (compare-window-configurations before (current-window-configuration)))
      (should (= origin (point))))))

(ert-deftest tf-preview-line-buffer ()
  "忽略檔名大小寫，優先取未存的完整文件，保留範圍、選取、游標和修改。"
  (tf-pv
    (with-current-buffer (find-file-noselect file)
      (erase-buffer)
      (insert (make-string tf-pv-prefix ?x) "\n" (propertize "新😀" 'face 'bold))
      (narrow-to-region 1 4)
      (goto-char 2)
      (push-mark 3 t t)
      (tf-pv-count
        (let ((actual (traceforge-text-preview-line (upcase file) 2)))
          (should (equal-including-properties actual "新😀")))
        (should (zerop reads)))
      (should (and mark-active (= (point) 2) (= (mark) 3)))
      (should (= (point-max) 4))
      (should (buffer-modified-p))
      (should-error (traceforge-text-preview-line file 1) :type 'user-error)
      (delete-file file)
      (should-error (traceforge-text-preview-line file 2) :type 'user-error))))

(ert-deftest tf-preview-line-limits ()
  "移除 CR 後計算行長上限，末行無換行時下一行不存在。"
  (tf-pv
    (let ((text (make-string tf-pv-limit ?中)))
      (tf-pv-write file (concat text "\r\n" text "x"))
      (should (equal (traceforge-text-preview-line file 1) text))
      (should-error (traceforge-text-preview-line file 2) :type 'user-error))
    (tf-pv-write file "a")
    (should (equal (traceforge-text-preview-line file 1) "a"))
    (should-error (traceforge-text-preview-line file 2) :type 'user-error)
    (tf-pv-write file "a\n")
    (should (equal (traceforge-text-preview-line file 2) ""))))

(ert-deftest tf-preview-line-prefix ()
  "剛好填滿前綴的末行可讀，截斷時必須在前綴內讀到換行。"
  (tf-pv
    (let ((prefix (concat (make-string (- tf-pv-prefix 3) ?x) "\nab"))
          (read (symbol-function 'insert-file-contents-literally)) limits)
      (tf-pv-write file prefix)
      (should (equal (traceforge-text-preview-line file 2) "ab"))
      (tf-pv-write file (concat prefix "\n"))
      (should-error (traceforge-text-preview-line file 2) :type 'user-error)
      (tf-pv-write file (concat (substring prefix 0 -1) "\nb"))
      (cl-letf (((symbol-function 'insert-file-contents-literally)
                 (lambda (name &rest options)
                   (push (list (nth 1 options) (nth 2 options)) limits)
                   (apply read name options))))
        (should (equal (traceforge-text-preview-line file 2) "a")))
      (should (equal limits (list (list 0 (1+ tf-pv-prefix)))))
      (should-error (traceforge-text-preview-line file 3) :type 'user-error)
      (tf-pv-write file (concat (substring prefix 0 -1) "😀\n"))
      (should-error (traceforge-text-preview-line file 2) :type 'user-error))))

(ert-deftest tf-preview-line-prefix-utf16 ()
  "UTF-16 的前綴尾端若只有高代理，不提供該行，先前完整的行仍可讀。"
  (tf-pv
    (dolist (coding '(utf-16le-with-signature-unix utf-16be-with-signature-unix))
      (tf-pv-write file (concat "A\n" (make-string (- (/ tf-pv-prefix 2) 5) ?x) "\n😀") coding)
      (should (equal (traceforge-text-preview-line file 1) "A"))
      (should-error (traceforge-text-preview-line file 3) :type 'user-error))))

(ert-deftest tf-preview-line-unaligned ()
  "UTF-16 字元中含換行位元組或跨碼元組成的假換行都不影響行號。"
  (tf-pv
    (dolist (coding '(utf-16le-with-signature-unix utf-16be-with-signature-unix))
      (let ((text "\u0a05\u0100\u0a05"))
        (tf-pv-write file (concat text "\nB") coding)
        (should (equal (traceforge-text-preview-line file 1) text))
        (should (equal (traceforge-text-preview-line file 2) "B"))))))

(defconst tf-pv-invalid-bytes
  '((#xff) (#xed #xa0 #x80) (#xff #xfe 0 #xd8) (#xfe #xff #xd8 0)
    (#xff #xfe 0 #xdc) (#xfe #xff #xdc 0))
  "無效的 UTF-8 與 UTF-16 高低孤立代理。")

(ert-deftest tf-preview-line-invalid-bytes ()
  "拒絕損壞的目標行，避免孤立代理使另一行出現假的換行。"
  (tf-pv
    (tf-pv-write file (unibyte-string #xff #xfe 10 #xd8 65 0 10 0 66 0) 'binary)
    (should (equal (traceforge-text-preview-line file 2) "B"))
    (should-error (traceforge-text-preview-line file 1) :type 'user-error)
    (dolist (bytes tf-pv-invalid-bytes)
      (tf-pv-write file (apply #'unibyte-string bytes) 'binary)
      (should-error (traceforge-text-preview-line file 1) :type 'user-error))
    (tf-pv-write file (unibyte-string #xff #xfe 65 0 10 0 66) 'binary)
    (should (equal (traceforge-text-preview-line file 1) "A"))
    (should-error (traceforge-text-preview-line file 2) :type 'user-error)
    (tf-pv-write file (unibyte-string #xff 10 66) 'binary)
    (should (equal (traceforge-text-preview-line file 2) "B"))
    (dolist (bom '((#xfe #xff) (#xff #xfe) (#xef #xbb #xbf)))
      (tf-pv-write file (apply #'unibyte-string bom) 'binary)
      (should (equal (traceforge-text-preview-line file 1) "")))))

(ert-deftest tf-preview-line-invalid-input ()
  "先拒絕非本機路徑和錯誤型別，不讀取目錄、失效檔案或無效行號。"
  (tf-pv
    (should (equal (traceforge-text-preview-line file 1) tf-pv-first))
    (cl-letf (((symbol-function 'file-regular-p) (lambda (&rest _) (ert-fail "意外存取磁碟"))))
      (dolist (invalid '(nil 42 "" "dir/file.go" "C:/a/../b" "//server/share/a" "/ssh:x:/tmp/a"))
        (should-error (traceforge-text-preview-line invalid 1) :type 'user-error)))
    (dolist (invalid '(0 -1 "1" nil 1.5))
      (should-error (traceforge-text-preview-line file invalid) :type 'user-error))
    (should-error (traceforge-text-preview-line root 1) :type 'user-error)
    (delete-file file)
    (should-error (traceforge-text-preview-line file 1) :type 'user-error)))

(ert-deftest tf-preview-excerpt ()
  "以首個命中附近的文字作為摘要，雙側省略，保留定位符原文。"
  (tf-pv
    (let* ((text "0123456789ABC\tDEF0123456789")
           (row (make-traceforge-text-row :file file :line 1 :text text :ranges '((10 . 13) (14 . 17))))
           (part (traceforge-text-preview-excerpt row 12)))
      (should (equal part "…6789ABC DEF0…"))
      (should (equal (get-text-property 5 'face part) tf-pv-tag))
      (should-not (get-text-property 8 'face part))
      (should (equal (get-text-property 9 'face part) tf-pv-tag))
      (should (eq (get-text-property 0 'face (traceforge-text-preview-excerpt top 20 'success)) 'success))
      (should-not (text-properties-at 10 text))
      (should (= ?\t (aref text 13))))))

(ert-deftest tf-preview-render ()
  "首行與無換行的末行切換時清除舊樣式，標頭與行號維持原狀。"
  (tf-pv
    (with-current-buffer left
      (traceforge-text-preview-render top nil)
      (should (equal (buffer-string) tf-pv-text))
      (should (equal (get-text-property 1 'face) tf-pv-tag))
      (should (eq (get-text-property 6 'face) 'hl-line))
      (should (equal (get-text-property 9 'face) tf-pv-tag))
      (traceforge-text-preview-render bottom nil 'success)
      (should-not (get-text-property 1 'face))
      (should-not (get-text-property 6 'face))
      (should (eq (get-text-property (1- (point-max)) 'face) 'success))
      (should (equal header-line-format tf-pv-header))
      (should-not display-line-numbers)
      (should buffer-read-only)
      (should-not (get-file-buffer file)))))

(ert-deftest tf-preview-cache ()
  "重用同一檔案，大小或時間單獨變化都會重讀，換檔後不殘留舊內容。"
  (tf-pv
    (with-current-buffer left
      (tf-pv-count
        (traceforge-text-preview-render top nil)
        (traceforge-text-preview-render bottom nil)
        (should (= reads 1))
        (let ((time (file-attribute-modification-time (file-attributes file))))
          (tf-pv-write file (concat tf-pv-text "\nextra"))
          (set-file-times file time)
          (traceforge-text-preview-render top nil)
          (should (string-suffix-p "extra" (buffer-string)))
          (should (= reads 2))
          (set-file-times file (time-subtract time 60))
          (traceforge-text-preview-render top nil)
          (should (= reads 3)))
        (traceforge-text-preview-render (tf-pv-row other "two") nil)
        (should (equal (buffer-string) "two"))
        (traceforge-text-preview-render bottom nil)
        (should (= reads 4))))))

(ert-deftest tf-preview-independent ()
  "兩份預覽獨立讀取，清除一份後必須重讀，另一份仍有自己的原文和標記。"
  (tf-pv
    (tf-pv-count
      (with-current-buffer left (traceforge-text-preview-render top nil))
      (with-current-buffer right (traceforge-text-preview-render bottom nil))
      (should (= reads 2))
      (with-current-buffer left
        (traceforge-text-preview-clear)
        (should (zerop (buffer-size)))
        (should (equal header-line-format tf-pv-header)))
      (with-current-buffer right
        (should (equal (buffer-string) tf-pv-text))
        (should (equal (get-text-property (1- (point-max)) 'face) tf-pv-tag))
        (traceforge-text-preview-render top nil)
        (should (= reads 2)))
      (with-current-buffer left
        (traceforge-text-preview-render top nil)
        (should (= reads 3))))))

(ert-deftest tf-preview-limit-size ()
  "剛好 4 MiB 可顯示，超過時改用摘要，仍可核對檔尾命中。"
  (tf-pv
    (let* ((unit (concat (make-string 1023 ?a) "\n"))
           (count (/ tf-pv-size (length unit)))
           (text (mapconcat (lambda (_) unit) (number-sequence 1 count) ""))
           (row (tf-pv-row file tf-pv-last (1+ count))))
      (tf-pv-write file text)
      (with-current-buffer left
        (traceforge-text-preview-render (tf-pv-row file (substring unit 0 -1)) nil)
        (should (= (buffer-size) tf-pv-size))
        (tf-pv-write file (concat text tf-pv-last))
        (traceforge-text-preview-render row nil)
        (should (string-search "超過 4 MiB" (buffer-string)))
        (should (string-suffix-p tf-pv-last (buffer-string)))
        (should (eq t (traceforge-text-preview-verify row)))))))

(ert-deftest tf-preview-limit-line ()
  "單行達到上限仍可顯示，超過一字時只顯示摘要，不重用完整內容。"
  (tf-pv
    (with-current-buffer left
      (let ((text (concat tf-pv-first "\n" (make-string tf-pv-limit ?x))))
        (tf-pv-write file text)
        (traceforge-text-preview-render top nil)
        (should (equal text (buffer-string)))
        (tf-pv-write file (concat text "X"))
        (tf-pv-count
          (dotimes (_ 2) (traceforge-text-preview-render top nil 'success))
          (should (= reads 2)))
        (should (string-search "單行過長" (buffer-string)))
        (should (string-suffix-p tf-pv-first (buffer-string)))
        (should (eq (get-text-property (1- (point-max)) 'face) 'success))))))

(ert-deftest tf-preview-retry ()
  "過期時清除原文與快取，呼叫端寫入錯誤後可以重新載入同一份檔案。"
  (tf-pv
    (with-current-buffer left
      (tf-pv-count
        (traceforge-text-preview-render top nil)
        (should-error (traceforge-text-preview-render (tf-pv-row file "old") nil) :type 'user-error)
        (should (zerop (buffer-size)))
        (let ((inhibit-read-only t)) (insert "錯誤訊息"))
        (traceforge-text-preview-render bottom nil)
        (should (= reads 2))
        (should (equal (buffer-string) tf-pv-text))
        (should (equal (get-text-property (1- (point-max)) 'face) tf-pv-tag))))))

(ert-deftest tf-preview-encoding ()
  "含 BOM 檔案在代理對和換行附近切批，預覽和核對均符合原文字元位置。"
  (tf-pv
    (dolist (coding '(utf-8-with-signature-unix utf-16le-with-signature-unix utf-16be-with-signature-unix))
      (let* ((traceforge-text-preview--chunk-bytes 16)
             (line "上😀 hit")
             (row (make-traceforge-text-row :file file :text line :line 2 :ranges '((3 . 6)))))
        (tf-pv-write file (concat "上一行\r\n" line "\r\n") coding)
        (should (eq t (traceforge-text-preview-verify row)))
        (with-current-buffer left
          (traceforge-text-preview-clear)
          (traceforge-text-preview-render row nil)
          (should (equal (buffer-string) (concat "上一行\n" line "\n")))
          (should (looking-at-p "hit"))
          (should (equal (get-text-property (point) 'face) tf-pv-tag)))))))

(ert-deftest tf-preview-verify-disk ()
  "核對磁碟時不開分頁，也不移動視窗或游標，檔案異動和刪除時拒絕。"
  (tf-pv
    (let ((before (current-window-configuration)) (origin (point)))
      (should (eq t (traceforge-text-preview-verify bottom)))
      (tf-pv-write file "different")
      (should-error (traceforge-text-preview-verify top) :type 'user-error)
      (should-error (traceforge-text-preview-verify bottom) :type 'user-error)
      (delete-file file)
      (should-error (traceforge-text-preview-verify top) :type 'user-error)
      (should-not (get-file-buffer file))
      (should (compare-window-configurations before (current-window-configuration)))
      (should (= origin (point))))))

(ert-deftest tf-preview-verify-unsaved ()
  "核對已開啟文件以未儲存內容為準，不因核對解除縮限。"
  (tf-pv
    (with-current-buffer (find-file-noselect file)
      (goto-char (point-min))
      (insert "new ")
      (narrow-to-region (point) (point-max))
      (let ((start (point-min)))
        (should-error (traceforge-text-preview-verify top) :type 'user-error)
        (should (eq t (traceforge-text-preview-verify (tf-pv-row file (concat "new " tf-pv-first)))))
        (should (= start (point-min) (point)))
        (should (buffer-modified-p))))))

(ert-deftest tf-preview-visit ()
  "由工作台開啟核對過的命中，既有分頁跳轉時解除必要的縮限並保留修改。"
  (tf-pv-workbench
    (should (traceforge-text-preview-verify bottom))
    (traceforge-text-preview-visit bottom)
    (should (eq (selected-window) (traceforge-workbench-editor-window)))
    (should (equal file buffer-file-name))
    (should (looking-at-p "hit"))
    (goto-char (point-max))
    (insert "!")
    (narrow-to-region (line-beginning-position) (point-max))
    (set-mark (point-min))
    (activate-mark)
    (should (traceforge-text-preview-verify top))
    (traceforge-text-preview-visit top)
    (should-not (buffer-narrowed-p))
    (should-not mark-active)
    (should (= 1 (point)))
    (should (string-suffix-p "!" (buffer-string)))
    (should (buffer-modified-p))))

(ert-deftest tf-preview-visit-stale ()
  "核對後才變更時保留已開啟分頁，游標不跳到過期位置。"
  (tf-pv-workbench
    (should (traceforge-text-preview-verify bottom))
    (tf-pv-write file (concat tf-pv-first "\nlast new"))
    (should-error (traceforge-text-preview-visit bottom) :type 'user-error)
    (should (equal buffer-file-name file))
    (should (memq (current-buffer) (traceforge-workbench-tabs)))
    (should (bolp))
    (should (bobp))))

(ert-deftest tf-preview-zero ()
  "零寬範圍不加命中樣式或字元，但仍會捲動預覽並跳到目標。"
  (tf-pv-workbench
    (let* ((prefix (make-string 200 ?\n))
           (row (make-traceforge-text-row :file file :line 201 :text tf-pv-last :ranges '((5 . 5)))))
      (tf-pv-write file (concat prefix tf-pv-last))
      (should (equal-including-properties (traceforge-text-preview-excerpt row 20) tf-pv-last))
      (save-window-excursion
        (switch-to-buffer left)
        (traceforge-text-preview-render row (selected-window))
        (redisplay t)
        (should (pos-visible-in-window-p))
        (should (looking-at-p "hit"))
        (should (eq (get-text-property (point) 'face) 'hl-line))
        (should (> (window-start) 1)))
      (should (traceforge-text-preview-verify row))
      (traceforge-text-preview-visit row)
      (should (= (line-number-at-pos) 201))
      (should (looking-at-p "hit")))))

(ert-deftest tf-preview-invalid-rows ()
  "四個入口拒絕無效的命中資料，預覽在錯誤後必須重新讀取。"
  (tf-pv
    (with-current-buffer left
      (dolist (bad (list nil (tf-pv-row "partial.txt" "abc") (tf-pv-row file "abc" 0)
                         (tf-pv-row file nil) (tf-pv-row file "ab")
                         (make-traceforge-text-row :file file :line 1 :text tf-pv-first)
                         (make-traceforge-text-row :file file :line 1 :text tf-pv-first :ranges '((0 . 2) (5 . 3)))
                         (make-traceforge-text-row :file file :line 1 :text tf-pv-first :ranges '((-1 . 2)))))
        (should-error (traceforge-text-preview-excerpt bad 20) :type 'user-error)
        (should-error (traceforge-text-preview-verify bad) :type 'user-error)
        (should-error (traceforge-text-preview-visit bad) :type 'user-error)
        (traceforge-text-preview-render top nil)
        (should-error (traceforge-text-preview-render bad nil) :type 'user-error)
        (should (zerop (buffer-size)))
        (tf-pv-count
          (traceforge-text-preview-render bottom nil)
          (should (= reads 1)))))))

(ert-deftest tf-preview-invalid-target ()
  "拒絕一般緩衝區、可寫面板或檔案緩衝區，不變更內容及修改狀態。"
  (tf-pv
    (with-temp-buffer
      (insert "retain")
      (dolist (mode '(plain writable file))
        (pcase mode
          ('plain (setq buffer-read-only t))
          ('writable (special-mode) (setq buffer-read-only nil))
          ('file (special-mode) (setq buffer-file-name file)))
        (set-buffer-modified-p (eq mode 'writable))
        (let ((modified (buffer-modified-p)))
          (should-error (traceforge-text-preview-render top nil) :type 'user-error)
          (should-error (traceforge-text-preview-clear) :type 'user-error)
          (should (equal (buffer-string) "retain"))
          (should (eq modified (buffer-modified-p))))))))

(ert-deftest tf-preview-invalid-options ()
  "寬度須為正整數，樣式須合法，窗格必須顯示目標緩衝區。"
  (tf-pv
    (with-current-buffer left
      (dolist (width '(0 -1 nil 1.5))
        (should-error (traceforge-text-preview-excerpt top width) :type 'user-error))
      (dolist (face '(9 tf-preview-unknown-face (:foreground)))
        (should-error (traceforge-text-preview-excerpt top 20 face) :type 'user-error)
        (should-error (traceforge-text-preview-render top nil face) :type 'user-error))
      (should-error (traceforge-text-preview-render top (selected-window)) :type 'user-error)
      (should-error (traceforge-text-preview-render top t) :type 'user-error))))

(ert-deftest tf-preview-live-disk ()
  "未開啟檔案時讀取原始位元組，去除 BOM 和 CRLF，無效編碼不可作為來源。"
  (tf-pv
    (dolist (coding '(utf-8-unix utf-8-with-signature-unix utf-16le-with-signature-unix utf-16be-with-signature-unix))
      (tf-pv-write file "🧩工具\r\nHit\n" coding)
      (should (equal (traceforge-text-preview-snapshot file) "🧩工具\nHit\n"))
      (should-not (get-file-buffer file)))
    (tf-pv-write file (unibyte-string 255 254 0 216 10 0 65 0) 'no-conversion)
    (should-error (traceforge-text-preview-snapshot file) :type 'user-error)
    (tf-pv-write file (unibyte-string 192 128) 'no-conversion)
    (should-error (traceforge-text-preview-snapshot file) :type 'user-error)
    (should-error (traceforge-text-preview-snapshot "relative.txt") :type 'user-error)
    (delete-file file)
    (should-error (traceforge-text-preview-snapshot file) :type 'user-error)))

(ert-deftest tf-preview-live-source ()
  "預覽可改採未儲存的全文，保留限制和游標，與磁碟快取互不混用。"
  (tf-pv
    (let* ((doc (find-file-noselect file))
           (new (tf-pv-row file "Hit"))
           (full (concat "Hit\n" tf-pv-text)))
      (with-current-buffer doc
        (goto-char (point-min))
        (insert (propertize "Hit\n" 'display "隱藏"))
        (narrow-to-region (point) (point-max))
        (goto-char (point-max)))
      (should (equal full (traceforge-text-preview-snapshot file)))
      (should-not (text-properties-at 0 (traceforge-text-preview-snapshot file)))
      (with-current-buffer left
        (traceforge-text-preview-render top nil)
        (should (equal tf-pv-text (buffer-string)))
        (traceforge-text-preview-render-live new nil)
        (should (equal full (buffer-string)))
        (should (equal tf-pv-tag (get-text-property 1 'face)))
        (should-not (get-text-property 1 'display))
        (traceforge-text-preview-render top nil)
        (should (equal tf-pv-text (buffer-string)))
        (traceforge-text-preview-render-live new nil))
      (with-current-buffer doc
        (should (= (point-min) 5))
        (should (= (point) (point-max)))
        (should (buffer-modified-p))
        (widen)
        (goto-char (point-min))
        (insert "X"))
      (with-current-buffer left
        (should-error (traceforge-text-preview-render-live new nil) :type 'user-error)
        (should (zerop (buffer-size)))
        (should-error (traceforge-text-preview-render-live top (selected-window)) :type 'user-error))
      (with-current-buffer doc (set-buffer-modified-p nil))
      (kill-buffer doc)
      (with-current-buffer left
        (traceforge-text-preview-render-live top nil)
        (should (equal tf-pv-text (buffer-string)))))))

(ert-deftest tf-preview-live-limits ()
  "限制磁碟和未儲存內容的大小與行長，拒絕已消失的來源。"
  (tf-pv
    (tf-pv-write file (make-string tf-pv-limit ?a))
    (should (= tf-pv-limit (length (traceforge-text-preview-snapshot file))))
    (tf-pv-write file (make-string (1+ tf-pv-limit) ?a))
    (should-error (traceforge-text-preview-snapshot file) :type 'user-error)
    (let ((traceforge-text-preview--max-bytes 6))
      (tf-pv-write file "壹貳")
      (should (equal "壹貳" (traceforge-text-preview-snapshot file)))
      (tf-pv-write file "壹貳1")
      (should-error (traceforge-text-preview-snapshot file) :type 'user-error)
      (with-current-buffer (find-file-noselect file)
        (erase-buffer)
        (insert "壹貳")
        (should (equal "壹貳" (traceforge-text-preview-snapshot file)))
        (insert "1")
        (should-error (traceforge-text-preview-snapshot file) :type 'user-error)
        (erase-buffer)
        (insert "ok")))
    (delete-file file)
    (should-error (traceforge-text-preview-snapshot file) :type 'user-error)))

(defun tf-preview-run ()
  "在 Windows 原生圖形視窗執行命中預覽測試並輸出記錄。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 160 40)
  (let ((stats (ert-run-tests-batch "^tf-preview-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-preview-run 95)
