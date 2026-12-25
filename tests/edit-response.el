;;; code-mereology-leaf: lisp/sd-leaf-edit-response.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-edit-response)
(require 'eglot)

(defconst tf-er-source "file:///c%3A/%E6%B8%AC%E8%A9%A6/A.go" "來源 URI。")
(defconst tf-er-other "file:///C:/測試/B.go" "第二份文件。")
(defconst tf-er-alias "file:///C:/測試/a.go" "來源的另一個寫法。")
(defconst tf-er-file "C:/測試/A.go" "分頁使用的來源檔名。")
(defconst tf-er-second "C:/測試/B.go" "分頁使用的第二份檔名。")
(defconst tf-er-text "中😀a\nxyz\n" "含補充平面字元與末尾換行的全文。")
(defconst tf-er-new "改" "取代文字。")
(defconst tf-er-max 2147483647 "協定整數上限。")
(defconst tf-er-move #'eglot-move-to-utf-16-linepos "來源預設欄位移動函式。")

(defun tf-er-pos (pair)
  "將行欄數對 PAIR 換成回覆物件。"
  (list :line (car pair) :character (cdr pair)))

(defun tf-er-edit (start end &optional text)
  "用 START 和 END 建立一筆取代，TEXT 預設為測試新文字。"
  (list :range (list :start (tf-er-pos start) :end (tf-er-pos end))
        :newText (or text tf-er-new)))

(defconst tf-er-one (vector (tf-er-edit '(0 . 1) '(0 . 3))) "取代整個表情符號。")

(defun tf-er-entry (uri edits &optional version)
  "建立帶有 URI、EDITS 和 VERSION 的文件建議。"
  (list :textDocument (list :uri uri :version version) :edits edits))

(defun tf-er-work (&rest entries)
  "將 ENTRIES 組成工作區回覆。"
  (list :documentChanges (vconcat entries)))

(defun tf-er-parse (raw &optional coding)
  "使用測試來源與 CODING 解析 RAW。"
  (traceforge-edit-response-parse raw tf-er-source (or coding tf-er-move)))

(defun tf-er-files (raw)
  "直接取得 RAW 的目標檔名。"
  (traceforge-edit-response-files (tf-er-parse raw)))

(ert-deftest tf-er-documents ()
  "JDT LS 可同時回傳空 changes 與非空文件清單，保留輸入次序。"
  (let ((items (vector (tf-er-entry tf-er-other tf-er-one)
                       (tf-er-entry tf-er-source tf-er-one 0))))
    (should (equal (tf-er-files (list :changes nil :documentChanges items :changeAnnotations nil))
                   (list tf-er-second "c:/測試/A.go")))))

(ert-deftest tf-er-changes ()
  "從真實 JSON 物件解碼的 URI 鍵取出文件。"
  (let* ((json (json-serialize (list :changes (list (intern (concat ":" tf-er-other)) tf-er-one))))
         (raw (json-parse-string json :object-type 'plist)))
    (should (equal (tf-er-files raw) (list tf-er-second)))))

(ert-deftest tf-er-empty ()
  "空回覆、空清單和沒有任何修改的文件沒有目標。"
  (dolist (raw (list nil [] '(:changes nil :documentChanges []) (tf-er-work (tf-er-entry tf-er-source []))))
    (let ((parsed (tf-er-parse raw)))
      (should-not parsed)
      (should-not (traceforge-edit-response-files parsed))
      (should-not (traceforge-edit-response-documents parsed nil)))))

(defmacro tf-er-bad (name raw &optional message)
  "定義拒絕 RAW 的 NAME 案例，必要時核對 MESSAGE 片段。"
  (declare (indent 1))
  `(ert-deftest ,name ()
     (let ((err (should-error (tf-er-parse ,raw) :type 'user-error)))
       (when ,message (should (string-search ,message (error-message-string err)))))))

(tf-er-bad tf-er-conflict
  (list :changes (list :file:///C:/A.go tf-er-one)
        :documentChanges (vector (tf-er-entry tf-er-source tf-er-one))))
(tf-er-bad tf-er-annotated
  '(:changeAnnotations (:x (:label "確認"))))
(tf-er-bad tf-er-command
  '(:command "java.project.getSettings"))
(tf-er-bad tf-er-unknown
  '(:more []))
(tf-er-bad tf-er-odd
  '(:changes))
(tf-er-bad tf-er-duplicated-key
  '(:changes nil :changes nil))
(tf-er-bad tf-er-key-type
  (list :changes (list tf-er-other tf-er-one)))
(tf-er-bad tf-er-invalid-change
  (list :changes (list :file:///C:/A.go (list (aref tf-er-one 0)))))
(tf-er-bad tf-er-invalid-documents
  (list :documentChanges (list (tf-er-entry tf-er-source tf-er-one))))
(tf-er-bad tf-er-missing-edits
  (tf-er-work (list :textDocument (list :uri tf-er-source))))
(tf-er-bad tf-er-bad-nested
  (tf-er-work (list :textDocument (list :uri tf-er-source :uri tf-er-other) :edits tf-er-one)))
(tf-er-bad tf-er-file-twice
  (tf-er-work (tf-er-entry tf-er-source tf-er-one) (tf-er-entry tf-er-alias tf-er-one)) "重複")
(tf-er-bad tf-er-empty-twice
  (tf-er-work (tf-er-entry tf-er-source []) (tf-er-entry tf-er-alias [])) "a.go")
(tf-er-bad tf-er-invalid-empty
  (tf-er-work (tf-er-entry "file://host/E.java" [])))
(tf-er-bad tf-er-invalid-uri
  (tf-er-work (tf-er-entry "file:///C:/a/%2e%2e/b.go" tf-er-one)))
(tf-er-bad tf-er-negative-version
  (tf-er-work (tf-er-entry tf-er-source tf-er-one -1)))
(tf-er-bad tf-er-oversized-version
  (tf-er-work (tf-er-entry tf-er-source tf-er-one (1+ tf-er-max))))
(tf-er-bad tf-er-false-version
  (tf-er-work (tf-er-entry tf-er-source tf-er-one :json-false)))
(tf-er-bad tf-er-resource-rename
  (tf-er-work (tf-er-entry tf-er-source tf-er-one)
              (list :kind "rename" :oldUri tf-er-source :newUri tf-er-other)) "改名")
(tf-er-bad tf-er-resource-create
  (tf-er-work (list :kind "create" :uri tf-er-source)) "建立")
(tf-er-bad tf-er-resource-delete
  (tf-er-work (list :kind "delete" :uri tf-er-source)) "刪除")
(tf-er-bad tf-er-resource-other
  (tf-er-work '(:kind "unknown")))
(tf-er-bad tf-er-partial
  (vconcat tf-er-one (vector (tf-er-edit '(0 . 2) '(0 . 1)))) "A.go")
(tf-er-bad tf-er-invalid-text
  (vector (tf-er-edit '(0 . 1) '(0 . 1) t)))
(tf-er-bad tf-er-no-text
  (vector (list :range (plist-get (aref tf-er-one 0) :range))))
(tf-er-bad tf-er-annotation
  (vector (append (aref tf-er-one 0) '(:annotationId "a"))))
(tf-er-bad tf-er-invalid-pos
  (vector (tf-er-edit '(-1 . 0) '(1 . 1))))
(tf-er-bad tf-er-nested-duplicate
  (vector (list :range '(:start (:line 0 :line 1 :character 0) :end (:line 1 :character 0))
                :newText tf-er-new)))
(tf-er-bad tf-er-nul
  (vector (tf-er-edit '(0 . 0) '(0 . 0) "A\0B")))
(tf-er-bad tf-er-cr
  (vector (tf-er-edit '(0 . 0) '(0 . 0) "A\rB")))

(defun tf-er-fill (name)
  "為目前文件設定 NAME、測試內容和協商的編碼。"
  (setq-local buffer-file-name name eglot--docver 0
              eglot-move-to-linepos-function tf-er-move
              eglot-current-linepos-function #'eglot-utf-16-linepos)
  (insert tf-er-text)
  (goto-char 1)
  (set-buffer-modified-p nil))

(defmacro tf-er-test (&rest body)
  "在同一批兩份已接管文件的替身中執行 BODY。"
  (declare (indent 0))
  `(let ((create-lockfiles nil) (a (generate-new-buffer " A")) (b (generate-new-buffer " B")))
     (unwind-protect
         (progn
           (with-current-buffer b (tf-er-fill tf-er-second))
           (with-current-buffer a
             (tf-er-fill tf-er-file)
             ,@body))
       (dolist (buf (list a b))
         (when (buffer-live-p buf)
           (with-current-buffer buf (set-buffer-modified-p nil) (kill-buffer buf)))))))

(defun tf-er-snap ()
  "記錄目前分頁快照。"
  (traceforge-edit-response-snapshot (current-buffer)))

(defun tf-er-docs (raw snaps)
  "用 SNAPS 轉換 RAW，沿用目前文件的欄位編碼。"
  (traceforge-edit-response-documents (tf-er-parse raw eglot-move-to-linepos-function) snaps))

(defun tf-er-edits (edits)
  "解析目前文件的 EDITS，取出交給整批編輯的內容。"
  (let ((docs (tf-er-docs edits (list (tf-er-snap)))))
    (should (= (length docs) 1))
    (traceforge-batch-document-edits (car docs))))

(ert-deftest tf-er-vector ()
  "來源 URI 與快照的磁碟機代號大小寫不同，輸出使用快照的檔名。"
  (tf-er-test
    (let* ((extra (traceforge-edit-response-snapshot b))
           (expected (make-traceforge-batch-document
                      :buffer a :file tf-er-file :tick (buffer-chars-modified-tick)
                      :edits (list (list 2 3 "😀" tf-er-new)))))
      (should (= (char-after 2) #x1f600))
      (should (equal (tf-er-docs tf-er-one (list extra (tf-er-snap))) (list expected))))))

(ert-deftest tf-er-pair ()
  "兩份文件依回覆次序輸出，版本可缺省、為零或空值。"
  (tf-er-test
    (let ((raw (tf-er-work (list :textDocument (list :uri tf-er-other) :edits tf-er-one)
                           (tf-er-entry tf-er-source tf-er-one 0))))
      (should (equal (mapcar #'traceforge-batch-document-buffer
                             (tf-er-docs raw (list (tf-er-snap) (traceforge-edit-response-snapshot b))))
                     (list b a))))))

(ert-deftest tf-er-replacements ()
  "新文字換行統一用 LF，不含任何文字屬性，支援跨行取代與刪除。"
  (tf-er-test
    (let* ((text (propertize "abc\r\n中" 'face 'bold))
           (edits (vector (tf-er-edit '(0 . 3) '(1 . 1) text)
                          (tf-er-edit '(1 . 1) '(1 . 3) "")))
           (result (tf-er-edits edits)))
      (should (equal result '((3 6 "a\nx" "abc\n中") (6 8 "yz" ""))))
      (should-not (text-properties-at 0 (nth 3 (car result)))))))

(ert-deftest tf-er-ordered-end ()
  "末尾換行之後的空行允許多筆插入，保留次序。"
  (tf-er-test
    (let ((edits (vector (tf-er-edit '(2 . 0) '(2 . 0) "1")
                         (tf-er-edit '(2 . 0) '(2 . 0) "2"))))
      (should (equal (tf-er-edits edits) '((9 9 "" "1") (9 9 "" "2")))))))

(ert-deftest tf-er-restricted ()
  "在全文定位，不受欄位與縮小範圍影響，還原游標及顯示範圍。"
  (tf-er-test
    (put-text-property 1 2 'field 'label)
    (narrow-to-region 5 8)
    (goto-char 7)
    (let ((modified (buffer-modified-p)))
      (should (equal (tf-er-edits tf-er-one) (list (list 2 3 "😀" tf-er-new))))
      (should (equal (list (point-min) (point) (point-max) (buffer-modified-p)) (list 5 7 8 modified))))))

(ert-deftest tf-er-utf8 ()
  "UTF-8 按位元組換算。"
  (tf-er-test
    (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos
                eglot-current-linepos-function #'eglot-utf-8-linepos)
    (should (equal (tf-er-edits (vector (tf-er-edit '(0 . 3) '(0 . 7))))
                   (list (list 2 3 "😀" tf-er-new))))))

(ert-deftest tf-er-utf32 ()
  "UTF-32 按碼點換算。"
  (tf-er-test
    (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-32-linepos
                eglot-current-linepos-function #'eglot-utf-32-linepos)
    (should (equal (tf-er-edits (vector (tf-er-edit '(0 . 1) '(0 . 2))))
                   (list (list 2 3 "😀" tf-er-new))))))

(ert-deftest tf-er-unsaved ()
  "未儲存的內容是要求時的原文。"
  (tf-er-test
    (insert "ABC")
    (should (equal (tf-er-edits tf-er-one) (list (list 2 4 "BC" tf-er-new))))
    (should (buffer-modified-p))))

(ert-deftest tf-er-unversioned ()
  "快照與回覆皆無版本，文件仍符合快照就能換算。"
  (tf-er-test
    (setq-local eglot--docver nil)
    (should (tf-er-edits (tf-er-work (tf-er-entry tf-er-source tf-er-one))))))

(ert-deftest tf-er-max-version ()
  "接受協定內的最大版本。"
  (tf-er-test
    (setq-local eglot--docver tf-er-max)
    (should (tf-er-edits (tf-er-work (tf-er-entry tf-er-source tf-er-one tf-er-max))))))

(defmacro tf-er-reject (name &rest body)
  "定義案例 NAME，在取快照後以 BODY 設定異常，必須回報來源名稱。"
  (declare (indent 1))
  `(ert-deftest ,name ()
     (tf-er-test
       (let ((raw tf-er-one) (snaps (list (tf-er-snap))))
         ,@body
         (let* ((items (tf-er-parse raw))
                (err (should-error (traceforge-edit-response-documents items snaps) :type 'user-error)))
           (should (string-search "A.go" (error-message-string err))))))))

(tf-er-reject tf-er-missing-snapshot
  (setq snaps (list (traceforge-edit-response-snapshot b))))
(tf-er-reject tf-er-ambiguous
  (push (tf-er-snap) snaps))
(tf-er-reject tf-er-renamed
  (setq-local buffer-file-name "C:/測試/other.go"))
(tf-er-reject tf-er-closed
  (kill-buffer a))
(tf-er-reject tf-er-same-text
  (insert "x")
  (delete-char -1)
  (set-buffer-modified-p nil)
  (should (equal (buffer-string) tf-er-text)))
(tf-er-reject tf-er-version-changed
  (setq-local eglot--docver 1))
(tf-er-reject tf-er-stale-zero
  (setq-local eglot--docver 1)
  (setq raw (tf-er-work (tf-er-entry tf-er-source tf-er-one 0)) snaps (list (tf-er-snap))))
(tf-er-reject tf-er-unknown-version
  (setq-local eglot--docver nil)
  (setq raw (tf-er-work (tf-er-entry tf-er-source tf-er-one 0)) snaps (list (tf-er-snap))))
(tf-er-reject tf-er-different-coding
  (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-32-linepos))
(tf-er-reject tf-er-half-utf16
  (setq raw (vector (tf-er-edit '(0 . 2) '(0 . 3)))))
(tf-er-reject tf-er-overrun
  (setq raw (vector (tf-er-edit '(0 . 4) '(0 . 5)))))
(tf-er-reject tf-er-after-empty-line
  (setq raw (vector (tf-er-edit '(3 . 0) '(3 . 0)))))
(tf-er-reject tf-er-no-final-lf
  (goto-char (point-max))
  (delete-char -1)
  (setq raw (vector (tf-er-edit '(2 . 0) '(2 . 0))) snaps (list (tf-er-snap))))

(ert-deftest tf-er-half-utf8 ()
  "拒絕 UTF-8 字元中間的終點。"
  (tf-er-test
    (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos
                eglot-current-linepos-function #'eglot-utf-8-linepos)
    (should-error (tf-er-edits (vector (tf-er-edit '(0 . 0) '(0 . 2)))) :type 'user-error)))

(defun tf-er-state (buffer)
  "讀取 BUFFER 的內容、游標與修改狀態。"
  (with-current-buffer buffer (list (buffer-string) (point) (buffer-modified-p) (buffer-chars-modified-tick))))

(ert-deftest tf-er-last-invalid ()
  "第二份文件座標錯誤不得改動任何文件的文字、游標與修改狀態。"
  (tf-er-test
    (goto-char 4)
    (with-current-buffer b (goto-char 3) (set-buffer-modified-p t))
    (let* ((old (mapcar #'tf-er-state (list a b)))
           (bad (vector (tf-er-edit '(1 . 0) '(1 . 4))))
           (raw (tf-er-work (tf-er-entry tf-er-source tf-er-one) (tf-er-entry tf-er-other bad)))
           (snaps (mapcar #'traceforge-edit-response-snapshot (list a b)))
           (err (should-error (tf-er-docs raw snaps) :type 'user-error)))
      (should (string-search "B.go" (error-message-string err)))
      (should (equal old (mapcar #'tf-er-state (list a b)))))))

(defun tf-er-open (root name)
  "在 ROOT 建立測試文件 NAME。"
  (let ((file (expand-file-name name root)))
    (write-region tf-er-text nil file nil 'silent)
    (with-current-buffer (find-file-noselect file)
      (buffer-enable-undo)
      (setq-local eglot--docver 0)
      (current-buffer))))

(ert-deftest tf-er-apply ()
  "整批編輯可以直接套用驗證後的兩份文件，磁碟原文不變。"
  (let* ((root (make-temp-file "tf 編輯" t))
         (create-lockfiles nil) (make-backup-files nil) (auto-save-default nil)
         (vc-handled-backends nil) (enable-local-variables nil) (enable-dir-local-variables nil)
         (coding-system-for-write 'utf-8-unix)
         (a (tf-er-open root "甲.txt")) (b (tf-er-open root "乙.txt"))
         (files (mapcar #'buffer-file-name (list a b))))
    (unwind-protect
        (let* ((entries (mapcar (lambda (path) (tf-er-entry (eglot-path-to-uri path) tf-er-one 0)) files))
               (raw (apply #'tf-er-work entries))
               (snaps (mapcar #'traceforge-edit-response-snapshot (list a b)))
               (docs (traceforge-edit-response-documents (tf-er-parse raw) snaps)))
          (should (equal (traceforge-edit-batch-apply docs) '(2 . 2)))
          (dolist (buf (list a b))
            (should (equal (with-current-buffer buf (buffer-string)) "中改a\nxyz\n"))
            (should (buffer-modified-p buf)))
          (dolist (path files)
            (with-temp-buffer (insert-file-contents path) (should (equal (buffer-string) tf-er-text)))))
      (dolist (buf (list a b))
        (with-current-buffer buf (set-buffer-modified-p nil) (kill-buffer buf)))
      (dolist (path files) (delete-file path))
      (delete-directory root))))

(defconst tf-er-encoded "file:///C:/src/%E6%B8%AC%E8%A9%A6.go" "檔名經過 UTF-8 百分比編碼。")
(defconst tf-er-display "C:/src/測試.go" "使用者可辨識的完整檔名。")

(defun tf-er-error (entry)
  "取得含有 ENTRY 的回覆被拒絕時顯示的原因。"
  (error-message-string (should-error (tf-er-parse (tf-er-work entry)) :type 'user-error)))

(ert-deftest tf-er-name-decoded ()
  "版本錯誤附上可讀的本機檔名。"
  (let ((message (tf-er-error (tf-er-entry tf-er-encoded tf-er-one -1))))
    (should (string-search tf-er-display message))
    (should (string-search "版本" message))
    (should-not (string-search "%E6" message))))

(ert-deftest tf-er-name-resource ()
  "資源操作指出檔名，改名時使用原名。"
  (dolist (entry (list (list :kind "rename" :oldUri tf-er-encoded :newUri tf-er-other)
                       (list :kind "delete" :uri tf-er-encoded)
                       (list :kind "create" :uri tf-er-encoded)))
    (let ((message (tf-er-error entry)))
      (should (string-search tf-er-display message))
      (should (string-search "文字修改" message))
      (should-not (string-search tf-er-second message)))))

(ert-deftest tf-er-name-unknown ()
  "未知欄位也要指出是哪一份文件。"
  (let ((message (tf-er-error (append (tf-er-entry tf-er-encoded tf-er-one) '(:extra nil)))))
    (should (string-search "欄位" message))
    (should (string-search tf-er-display message))))

(ert-deftest tf-er-name-unsafe ()
  "不顯示未核准的原始 URI，保留本來的版本錯誤。"
  (dolist (uri '("file://remote/share/secret.go" "file:///C:/src/../secret.go"))
    (let ((message (tf-er-error (tf-er-entry uri tf-er-one -1))))
      (should (string-search "版本" message))
      (should-not (string-search uri message))
      (should-not (string-search "secret.go" message)))))

(ert-deftest tf-er-backwards ()
  "回覆由後往前排列也能依原順序取得實際文字。"
  (tf-er-test
    (let ((edits (vector (tf-er-edit '(1 . 1) '(1 . 2) "Y") (aref tf-er-one 0))))
      (should (equal (tf-er-edits edits) (list '(6 7 "y" "Y") (list 2 3 "😀" tf-er-new)))))))

(ert-deftest tf-er-not-managed ()
  "Eglot 還沒開啟或已關閉文件時，不得留下可用的快照。"
  (tf-er-test
    (setq-local eglot--docver -1)
    (let ((err (should-error (tf-er-snap) :type 'user-error)))
      (should (string-search "A.go" (error-message-string err))))))

(ert-deftest tf-er-lone-cr ()
  "即使單獨的 CR 在縮窄區之外，仍拒絕可能指向錯行的修改。"
  (tf-er-test
    (erase-buffer)
    (insert "a\rb\nfoo\nbar\n")
    (narrow-to-region 5 (point-max))
    (let* ((edits (vector (tf-er-edit '(2 . 0) '(2 . 3))))
           (err (should-error (tf-er-edits edits) :type 'user-error)))
      (should (string-search "A.go" (error-message-string err))))))

(defconst tf-er-crlf-text "a\r\nb" "記憶體仍保留兩個換行字元的文件。")

(ert-deftest tf-er-crlf-middle ()
  "不得把一對 CRLF 從中間拆開。"
  (tf-er-test
    (erase-buffer)
    (insert tf-er-crlf-text)
    (should-error (tf-er-edits (vector (tf-er-edit '(0 . 2) '(1 . 0)))) :type 'user-error)))

(ert-deftest tf-er-crlf-range ()
  "允許從 CR 前跨越到下一行，擷取未正規化的原文。"
  (tf-er-test
    (erase-buffer)
    (insert tf-er-crlf-text)
    (should (equal (tf-er-edits (vector (tf-er-edit '(0 . 1) '(1 . 1))))
                   (list (list 2 5 "\r\nb" tf-er-new))))))

(defun tf-er-range (start end)
  "建立由 START 到 END 的原始範圍。"
  (plist-get (tf-er-edit start end) :range))

(defun tf-er-name (raw)
  "依目前分頁的欄位編碼取得 RAW 的原文位置。"
  (traceforge-edit-response-name raw eglot-move-to-linepos-function))

(ert-deftest tf-er-name-plain ()
  "裸範圍接受游標在名稱開頭、內部或右端。"
  (tf-er-test
    (dolist (pos '(5 6 8))
      (goto-char pos)
      (should (equal (tf-er-name (tf-er-range '(1 . 0) '(1 . 3))) '(5 . 8)))
      (should (= pos (point))))))

(ert-deftest tf-er-name-placeholder ()
  "提示文字不同仍以實際原文定位，保留縮窄與游標。"
  (tf-er-test
    (goto-char 3)
    (narrow-to-region 3 4)
    (let* ((range (tf-er-range '(0 . 0) '(0 . 4)))
           (reply (list :range range :placeholder "another")))
      (should (equal (tf-er-name reply) '(1 . 4)))
      (should (= (point-min) 3 (point)))
      (should (= (point-max) 4))
      (should-not (buffer-modified-p)))))

(ert-deftest tf-er-name-coding ()
  "中文及表情符號之後的字母依協商的三種欄位編碼定位。"
  (tf-er-test
    (goto-char 3)
    (should (equal (tf-er-name (tf-er-range '(0 . 3) '(0 . 4))) '(3 . 4)))
    (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-8-linepos
                eglot-current-linepos-function #'eglot-utf-8-linepos)
    (should (equal (tf-er-name (tf-er-range '(0 . 7) '(0 . 8))) '(3 . 4)))
    (setq-local eglot-move-to-linepos-function #'eglot-move-to-utf-32-linepos
                eglot-current-linepos-function #'eglot-utf-32-linepos)
    (should (equal (tf-er-name (tf-er-range '(0 . 2) '(0 . 3))) '(3 . 4)))))

(ert-deftest tf-er-name-absent ()
  "空回覆明確告知此處無法重新命名。"
  (tf-er-test
    (let ((err (should-error (tf-er-name nil) :type 'user-error)))
      (should (string-search "無法重新命名" (error-message-string err))))))

(ert-deftest tf-er-name-shape ()
  "拒絕不支援的格式、重複鍵、錯誤型別、缺欄與未知欄位。"
  (tf-er-test
    (let ((range (tf-er-range '(0 . 0) '(0 . 1))))
      (dolist (bad (list [] 4 '(:defaultBehavior t)
                         (list :range range) (list :range range :placeholder nil)
                         (list :range range :placeholder 1)
                         (list :range range :placeholder "中" :other t)
                         (list :range range :placeholder "中" :placeholder "中")
                         (append range '(:other t)) (append range range)
                         (list :start (tf-er-pos '(0 . 0)))
                         (list :start '(:line 0 :character 0 :extra t) :end (tf-er-pos '(0 . 1)))))
        (should-error (tf-er-name bad) :type 'user-error)))))

(ert-deftest tf-er-name-position ()
  "拒絕空範圍、反向、跨行、欄位越界、無效座標和游標在外。"
  (tf-er-test
    (goto-char 2)
    (dolist (pair '(((0 . 1) (0 . 1)) ((0 . 3) (0 . 1)) ((0 . 0) (1 . 0))
                    ((0 . 1) (0 . 5)) ((0 . 0) (0 . 2147483648)) ((0 . -1) (0 . 3))
                    ((0 . 0) (0 . 1.5)) ((0 . 3) (0 . 4))))
      (should-error (tf-er-name (apply #'tf-er-range pair)) :type 'user-error))
    (goto-char 4)
    (should-error (tf-er-name (tf-er-range '(0 . 0) '(0 . 1))) :type 'user-error)))

(ert-deftest tf-er-name-split ()
  "落在代理對內必須拒絕，失敗後仍保留縮窄和原游標。"
  (tf-er-test
    (goto-char 2)
    (narrow-to-region 2 3)
    (should-error (tf-er-name (tf-er-range '(0 . 0) '(0 . 2))) :type 'user-error)
    (should (= 2 (point) (point-min)))
    (should (= 3 (point-max)))))

(ert-deftest tf-er-name-mismatch ()
  "不得使用另一種編碼解讀本次欄位。"
  (tf-er-test
    (should-error (traceforge-edit-response-name (tf-er-range '(0 . 0) '(0 . 1))
                                                 #'eglot-move-to-utf-32-linepos)
                  :type 'user-error)))

(ert-deftest tf-er-name-line-ending ()
  "拒絕單獨的 CR 與 CRLF 中間的位置。"
  (tf-er-test
    (dolist (text '("a\rb" "a\r\nb"))
      (erase-buffer)
      (insert text)
      (goto-char 1)
      (should-error (tf-er-name (tf-er-range '(0 . 0) '(0 . 2))) :type 'user-error))
    (should (equal (tf-er-name (tf-er-range '(0 . 0) '(0 . 1))) '(1 . 2)))))

(defun tf-er-run ()
  "在原生視窗驗證語言服務的編輯回應。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t)
  (let ((stats (ert-run-tests-batch "^tf-er-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-er-run 95)
