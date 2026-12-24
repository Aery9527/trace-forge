;;; code-mereology-leaf: lisp/sd-leaf-usages.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-usages)
(require 'eglot)

(defconst tf-use-name "Good" "來源符號。")
(defconst tf-use-line "🧩 Good(); Good()" "同一行的兩處用法。")
(defconst tf-use-source (concat "first\n" tf-use-line "\nend\n") "含末尾空行的原文。")
(defconst tf-use-code #'eglot-move-to-utf-16-linepos "用 UTF-16 換算欄位。")

(defun tf-use-at (file start &optional end)
  "組成 FILE 從 START 到 END 的用法，預設零寬。"
  (let ((to (or end start)))
    (list :uri (concat "file:///" file)
          :range (list :start (list :line (car start) :character (cdr start))
                       :end (list :line (car to) :character (cdr to))))))

(defun tf-use-wait (ready)
  "等到 READY 成立或測試逾時。"
  (let ((deadline (+ (float-time) 8)))
    (while (and (not (funcall ready)) (< (float-time) deadline)) (sleep-for 0.005))
    (should (funcall ready))))

(defmacro tf-use (&rest body)
  "使用臨時檔案與測試用的 Find 介面接收真實解析結果。"
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-用法 " t)))
          (file (expand-file-name "中文 😀.go" root))
          (other (expand-file-name "other.go" root))
          (session (make-symbol "trusted")) (job (make-symbol "job"))
          (req (make-traceforge-usages-request :name tf-use-name))
          (one (tf-use-at file '(1 . 3) '(1 . 7)))
          (two (tf-use-at file '(1 . 11) '(1 . 15)))
          (create-lockfiles nil) source cancel data result opened)
     (unwind-protect
         (progn
           (dolist (path (list file other)) (with-temp-file path (insert tf-use-source)))
           (cl-letf (((symbol-function 'traceforge-workbench-root) (lambda () root))
                     ((symbol-function 'traceforge-trust-ui-session) (lambda () session))
                     ((symbol-function 'traceforge-find-window-begin)
                      (lambda (from stop) (setq source from cancel stop) job))
                     ((symbol-function 'traceforge-find-window-deliver)
                      (lambda (id value) (push id result) (setq data value)))
                     ((symbol-function 'traceforge-navigation-jump)
                      (lambda (&rest args) (setq opened args))))
             ,@body))
       (when cancel (funcall cancel))
       (dolist (path (list file other))
         (when-let* ((doc (get-file-buffer path)))
           (with-current-buffer doc (set-buffer-modified-p nil))
           (kill-buffer doc)))
       (delete-directory root t))))

(defmacro tf-use-run (raw)
  "執行 RAW 並等待唯一交付，傳回命中列。"
  `(progn
     (setq data nil result nil)
     (traceforge-usages-show ,raw tf-use-code req)
     (should-not result)
     (tf-use-wait (lambda () result))
     (should (equal (list job) result))
     (plist-get data :rows)))

(ert-deftest tf-use-group ()
  "篩選專案、忽略大小寫去重、同檔分組且只讀一次，依編碼換算每處用法。"
  (tf-use
    (let ((snapshot (symbol-function 'traceforge-text-preview-snapshot)) reads)
      (cl-letf (((symbol-function 'traceforge-text-preview-snapshot)
                 (lambda (path) (push path reads) (funcall snapshot path))))
        (let ((rows (tf-use-run
                     (vector one (tf-use-at other '(2 . 0) '(3 . 0)) nil
                             (tf-use-at (concat (directory-file-name root) "2/x.go") '(0 . 0))
                             (tf-use-at (upcase file) '(1 . 3) '(1 . 7)) two))))
          (should (equal reads (list other file)))
          (should (equal (mapcar #'traceforge-text-row-file rows) (list file file other)))
          (should (equal (mapcar #'traceforge-text-row-line rows) '(2 2 3)))
          (should (equal (mapcar #'traceforge-find-row-column rows) '(4 12 1)))
          (should (equal (mapcar #'traceforge-text-row-ranges rows) '(((2 . 6)) ((10 . 14)) ((0 . 3)))))
          (should (equal (mapcar #'traceforge-text-row-text rows) (list tf-use-line tf-use-line "end")))
          (should (= 1 (plist-get data :skipped)))
          (should-not (plist-get data :truncated))
          (should (equal "Usages of 'Good'" (traceforge-find-source-title source)))
          (should (equal "Project Files" (traceforge-find-source-scope source)))
          (funcall (traceforge-find-source-visit source) (cadr rows))
          (should (equal opened (list file '(1 . 11) tf-use-code))))))))

(ert-deftest tf-use-live ()
  "優先採用未儲存的全文，目標行改變後不可跳轉。"
  (tf-use
    (with-current-buffer (find-file-noselect file)
      (goto-char (point-min))
      (insert "Good\n")
      (narrow-to-region (point) (point-max))
      (let ((row (car (tf-use-run (tf-use-at file '(0 . 0) '(0 . 4))))))
        (should (equal "Good" (traceforge-text-row-text row)))
        (should (= (point-min) 6))
        (widen)
        (goto-char (point-min))
        (insert "X")
        (should-error (funcall (traceforge-find-source-visit source) row) :type 'user-error)
        (should-not opened)))))

(defun tf-use-change (file doc change)
  "在建列前依 CHANGE 調整 FILE 與原先的 DOC。"
  (pcase change
    ('insert (with-current-buffer doc (goto-char (point-min)) (insert "new\n")))
    ('close (kill-buffer doc))
    ('rename (with-current-buffer doc (setq buffer-file-name (concat file ".new"))))
    ('replace (kill-buffer doc) (find-file-noselect file))
    ('edit (with-current-buffer (find-file-noselect file) (insert "new\n")))
    ('open (find-file-noselect file))))

(defun tf-use-changed (change)
  "檢查 CHANGE 在回覆到達後、第一個計時器前對兩份結果的影響。"
  (tf-use
    (let ((doc (unless (memq change '(open edit)) (find-file-noselect file))) work)
      (unwind-protect
          (progn
            (cl-letf (((symbol-function 'traceforge-usages--schedule)
                       (lambda (task) (setq work task))))
              (traceforge-usages-show (vector one (tf-use-at other '(0 . 0))) tf-use-code req))
            (tf-use-change file doc change)
            (traceforge-usages--schedule work)
            (tf-use-wait (lambda () result))
            (pcase-let ((`(,row ,valid) (plist-get data :rows)))
              (should (equal "first" (traceforge-text-row-text valid)))
              (should (= 2 (traceforge-text-row-line row)))
              (should (= 4 (traceforge-find-row-column row)))
              (if (eq change 'open)
                  (progn
                    (should (equal tf-use-line (traceforge-text-row-text row)))
                    (funcall (traceforge-find-source-visit source) row)
                    (should (equal opened (list file '(1 . 3) tf-use-code))))
                (should-not (traceforge-text-row-text row))
                (should-not (traceforge-find-row-position row))
                (should (string-search "重新查詢" (traceforge-find-row-reason row)))
                (should-error (funcall (traceforge-find-source-visit source) row) :type 'user-error)
                (should-not opened))
              (funcall (traceforge-find-source-visit source) valid)
              (should (equal opened (list other '(0 . 0) tf-use-code)))))
        (when (and (eq change 'rename) (buffer-live-p doc))
          (with-current-buffer doc (setq buffer-file-name file)))))))

(ert-deftest tf-use-document-insert ()
  "在命中行之前插入新行，舊座標不可使用。"
  (tf-use-changed 'insert))

(ert-deftest tf-use-document-close ()
  "關閉文件後不可直接採用磁碟內容跳轉。"
  (tf-use-changed 'close))

(ert-deftest tf-use-document-rename ()
  "文件改名後不使用舊檔名跳轉。"
  (tf-use-changed 'rename))

(ert-deftest tf-use-document-replace ()
  "關閉後重開同檔，修改計數相同也不可跳轉。"
  (tf-use-changed 'replace))

(ert-deftest tf-use-document-edit ()
  "收到回覆後才開啟並修改文件，不顯示錯位摘要。"
  (tf-use-changed 'edit))

(ert-deftest tf-use-document-open ()
  "收到回覆後開啟文件但未修改，仍可跳轉。"
  (tf-use-changed 'open))

(ert-deftest tf-use-missing ()
  "缺檔、無該行與超長行仍保留位置，反向行號與檔尾空行可用。"
  (tf-use
    (delete-file other)
    (let* ((missing (tf-use-at other '(10 . 15)))
           (rows (tf-use-run (vector missing (tf-use-at file '(99 . 0)) (tf-use-at file '(3 . 0))
                                     (tf-use-at file '(0 . 0)) two))))
      (should (= (length rows) 5))
      (should (stringp (traceforge-find-row-reason (car rows))))
      (should (stringp (traceforge-find-row-reason (cadr rows))))
      (should (equal '("" "first" "🧩 Good(); Good()") (mapcar #'traceforge-text-row-text (cddr rows))))
      (funcall (traceforge-find-source-visit source) (car rows))
      (should (equal opened (list other '(10 . 15) tf-use-code))))
    (with-temp-file other (insert (make-string 16385 ?x)))
    (should (traceforge-find-row-reason (car (tf-use-run (tf-use-at other '(0 . 0))))))))

(ert-deftest tf-use-empty ()
  "空回覆、專案外、重查、無名稱和全部無效都不誤報成功。"
  (tf-use
    (dolist (raw (list nil [] (tf-use-at "C:/outside.go" '(0 . 1))))
      (should-not (tf-use-run raw))
      (should (equal "No usages found in Project Files" (plist-get data :empty)))
      (should-not (plist-get data :rerun))
      (should-not (plist-get data :problem)))
    (setq req (make-traceforge-usages-request :repeat t))
    (should-not (tf-use-run []))
    (should (plist-get data :rerun))
    (should (equal "Usages" (traceforge-find-source-title source)))
    (should-not (traceforge-find-source-rerun source))
    (should-not (tf-use-run [nil bad]))
    (should (plist-get data :problem))
    (should (string-search "位置無效，共 2 筆" (plist-get data :message)))))

(ert-deftest tf-use-limit ()
  "顯示超過快速清單上限的每處用法，先截原始筆數再去重。"
  (tf-use
    (with-temp-file file (insert (make-string 551 ?a)))
    (let* ((raw (vconcat (cl-loop for i below 551 collect (tf-use-at file (cons 0 i)))))
           (rows (tf-use-run raw)))
      (should (= 551 (length rows)))
      (should (= 551 (traceforge-find-row-column (car (last rows)))))
      (should-not (plist-get data :truncated)))
    (let ((traceforge-find-window-limit 2))
      (should (= 1 (length (tf-use-run (vector one one two)))))
      (should (plist-get data :truncated))
      (should (= 2 (length (tf-use-run (vector one two)))))
      (should-not (plist-get data :truncated)))))

(ert-deftest tf-use-bytes ()
  "位元組包含每一列的路徑及原文。只保留放得下的前段。"
  (tf-use
    (let ((traceforge-find-window-byte-limit (+ (string-bytes file) (string-bytes tf-use-line))))
      (should (= 1 (length (tf-use-run (vector one two)))))
      (should (plist-get data :truncated))
      (cl-decf traceforge-find-window-byte-limit)
      (should-not (tf-use-run one))
      (should (plist-get data :truncated))
      (delete-file file)
      (setq traceforge-find-window-byte-limit (string-bytes file))
      (should (= 1 (length (tf-use-run one))))
      (should-not (plist-get data :truncated)))))

(ert-deftest tf-use-trust ()
  "沒有信任時不建立工作，信任期間改變後舊結果不能跳轉。"
  (tf-use
    (let ((row (car (tf-use-run one))))
      (setq session (make-symbol "other"))
      (should-error (funcall (traceforge-find-source-visit source) row) :type 'user-error)
      (should-not opened)
      (setq session nil source nil)
      (should-error (traceforge-usages-show one tf-use-code req) :type 'user-error)
      (should-not source))))

(ert-deftest tf-use-cancel ()
  "取消分批處理後不再讀檔或交付。"
  (tf-use
    (let (read)
      (cl-letf (((symbol-function 'traceforge-text-preview-snapshot)
                 (lambda (_) (setq read t) tf-use-source)))
        (traceforge-usages-show (make-vector 10000 one) tf-use-code req)
        (should (functionp cancel))
        (funcall cancel)
        (sleep-for 0.06)
        (should-not read)
        (should-not result)))))

(ert-deftest tf-use-yield ()
  "同一檔案大量位置時讓出命令迴圈，尚未讀檔前可取消。"
  (tf-use
    (let ((parse (symbol-function 'traceforge-lsp-query-locations)) (count 0) stopped)
      (cl-letf (((symbol-function 'traceforge-lsp-query-locations)
                 (lambda (raw coding)
                   (cl-incf count (if (vectorp raw) (length raw) 1))
                   (when (= count 1)
                     (run-at-time 0 nil (lambda () (funcall cancel) (setq stopped t))))
                   (funcall parse raw coding))))
        (traceforge-usages-show (make-vector 10000 one) tf-use-code req)
        (tf-use-wait (lambda () stopped))
        (should (< 0 count 10000))
        (should-not result)))))

(defun tf-use-tests ()
  "在原生視窗執行專案用法測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil
        enable-local-variables nil enable-dir-local-variables nil)
  (let ((stats (ert-run-tests-batch "^tf-use-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-use-tests 95)
