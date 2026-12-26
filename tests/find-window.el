;;; code-mereology-leaf: lisp/sd-leaf-find-window.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-find-window)
(require 'traceforge-run)
(require 'traceforge-appearance)

(defconst tf-fw-id "ActivateFindToolWindow" "Find 的動作識別碼。")
(defconst tf-fw-name "Find" "工具窗名稱。")
(defconst tf-fw-key "M-3" "切換工具的按鍵。")
(defconst tf-fw-esc "<escape>" "回編輯區。")
(defconst tf-fw-hide "S-<escape>" "收合目前工具。")
(defconst tf-fw-all "SearchEverywhere" "全域搜尋動作識別碼。")
(defconst tf-fw-path "FindInPath" "跨檔搜尋動作識別碼。")
(defconst tf-fw-all-name "Search Everywhere" "全域搜尋標籤。")
(defconst tf-fw-path-name "Find in Files" "跨檔搜尋標籤。")
(defconst tf-fw-usage "Find Usages" "尋找用法標籤。")
(defconst tf-fw-shortcut "Ctrl+Shift+F" "跨檔搜尋的鍵位顯示。")
(defconst tf-fw-info "Text strings across the project." "跨檔搜尋說明。")
(defconst tf-fw-profile "自訂搜尋" "測試用的鍵位方案名稱。")
(defvar tf-fw-calls nil "測試替身收到的動作與窗格。")

(defmacro tf-fw (&rest body)
  "在隔離的工作台執行 BODY，預設未啟用 Find。"
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-fw" t)))
          (file (expand-file-name "main.txt" root))
          (original (traceforge-actions-snapshot)) (tf-fw-calls nil) editor
          (traceforge-actions--registry nil))
     (unwind-protect
         (progn
           (with-temp-file file (insert "保留原文"))
           (setq editor (find-file-noselect file))
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-workbench-start root editor)
           ,@body)
       (when traceforge-find-window-mode (traceforge-find-window-mode -1))
       (traceforge-workbench-stop)
       (traceforge-actions-restore original)
       (traceforge-actions-mode -1)
       (when (buffer-live-p editor) (kill-buffer editor))
       (delete-directory root t))))

(defun tf-fw-key (&optional key)
  "透過目前鍵位執行 KEY，省略時按 Alt+3。"
  (let ((cmd (key-binding (kbd (or key tf-fw-key)))))
    (should (commandp cmd))
    (call-interactively cmd))
  (redisplay t))

(defun tf-fw-rail ()
  "在工作台左側入口找出 Find 的滑鼠命令。"
  (with-current-buffer (window-buffer traceforge-workbench--left)
    (save-excursion
      (goto-char (point-min))
      (when-let* ((match (text-property-search-forward 'help-echo tf-fw-name t)))
        (key-binding [mouse-1] nil nil (prop-match-beginning match))))))

(defun tf-fw-absent ()
  "確認工具清單及左下入口都沒有 Find。"
  (should-not (assoc tf-fw-name (traceforge-workbench-tools)))
  (should-not (tf-fw-rail)))

(defun tf-fw-open ()
  "啟用並開啟 Find，傳回其主窗格。"
  (traceforge-find-window-mode 1)
  (tf-fw-key)
  (should-not (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (derived-mode-p 'special-mode))
  (should buffer-read-only)
  (selected-window))

(defun tf-fw-stubs ()
  "只登記暫時的替身，不載入任何搜尋彈窗。"
  (traceforge-actions-register tf-fw-all
                (lambda () (interactive) (push (cons tf-fw-all (selected-window)) tf-fw-calls)) nil)
  (traceforge-actions-register tf-fw-path
                (lambda () (interactive) (push (cons tf-fw-path (selected-window)) tf-fw-calls))
                '(:keys ("C-S-f" "<f8>"))))

(defun tf-fw-pos (text)
  "在目前工具內取得 TEXT 開頭。"
  (save-excursion
    (goto-char (point-min))
    (search-forward text)
    (match-beginning 0)))

(ert-deftest tf-find-window-enable ()
  "啟用只登記全域動作與預設鍵，重複啟停不留下額外入口。"
  (tf-fw
    (dotimes (_ 2) (traceforge-find-window-mode 1))
    (should (eq (cdr (assoc tf-fw-id (traceforge-actions-catalog))) 'global))
    (should (equal (traceforge-actions-keys tf-fw-id) (list tf-fw-key)))
    (tf-fw-absent)
    (dotimes (_ 2) (traceforge-find-window-mode -1))
    (should-not (assoc tf-fw-id (traceforge-actions-catalog)))
    (should-error (traceforge-find-window-toggle) :type 'user-error)
    (tf-fw-absent)))

(ert-deftest tf-find-window-conflict ()
  "動作或鍵位已被占用時保留原設定，啟用失敗不遺留模式。"
  (tf-fw
    (dolist (id (list tf-fw-id "occupied"))
      (traceforge-actions-register id #'ignore (list :keys (list tf-fw-key)))
      (let ((old (traceforge-actions-catalog)) (key (key-binding (kbd tf-fw-key))))
        (should-error (traceforge-find-window-mode 1) :type 'user-error)
        (should-not traceforge-find-window-mode)
        (should (equal (traceforge-actions-catalog) old))
        (should (eq key (key-binding (kbd tf-fw-key))))
        (tf-fw-absent))
      (traceforge-actions-unregister id))))

(ert-deftest tf-find-window-no-workbench ()
  "工作台未啟動時拒絕啟用且不變更動作與鍵位。"
  (let ((old (traceforge-actions-catalog)) (key (key-binding (kbd tf-fw-key))))
    (should-error (traceforge-find-window-mode 1) :type 'user-error)
    (should-not traceforge-find-window-mode)
    (should (equal old (traceforge-actions-catalog)))
    (should (eq key (key-binding (kbd tf-fw-key))))))

(ert-deftest tf-find-window-toggle ()
  "首次開啟新增左下入口，Escape 移焦，Alt+3 依焦點聚焦或收合。"
  (tf-fw
    (let* ((window (tf-fw-open)) (page (current-buffer)))
      (should (equal (mapcar #'car (traceforge-workbench-tools)) (list "Project" tf-fw-name)))
      (should (equal (cdr (assoc tf-fw-name (traceforge-workbench-tools))) tf-fw-id))
      (should (commandp (tf-fw-rail)))
      (tf-fw-key tf-fw-esc)
      (should (eq editor (current-buffer)))
      (should (eq page (window-buffer window)))
      (tf-fw-key)
      (should (eq window (selected-window)))
      (tf-fw-key)
      (should-not (window-live-p window))
      (should (eq editor (current-buffer)))
      (call-interactively (tf-fw-rail))
      (should (eq page (current-buffer)))
      (tf-fw-key tf-fw-hide)
      (should (eq editor (current-buffer)))
      (should-not (get-buffer-window page))
      (should (commandp (tf-fw-rail)))
      (tf-fw-key)
      (call-interactively (tf-fw-rail))
      (should-not (get-buffer-window page)))))

(ert-deftest tf-find-window-close ()
  "顯示中或收合後均可關閉，移除入口與內容，保留動作供再次開啟。"
  (tf-fw
    (dolist (hide '(nil t))
      (let* ((window (tf-fw-open)) (page (current-buffer)))
        (when hide (tf-fw-key))
        (dotimes (_ 2) (traceforge-find-window-close))
        (should-not (window-live-p window))
        (should-not (buffer-live-p page))
        (should (eq editor (current-buffer)))
        (should (assoc tf-fw-id (traceforge-actions-catalog)))
        (tf-fw-absent)))
    (tf-fw-key)
    (let ((page (current-buffer)))
      (traceforge-find-window-mode -1)
      (should-not (buffer-live-p page))
      (should-not (assoc tf-fw-id (traceforge-actions-catalog)))
      (tf-fw-absent))))

(ert-deftest tf-find-window-minus ()
  "標題減號只收合工具窗，保留入口。"
  (tf-fw
    (let* ((window (tf-fw-open)) (title (format-mode-line tab-line-format))
           (pos (string-search "−" title)) (map (and pos (get-text-property pos 'keymap title))))
      (should (string-search tf-fw-name title))
      (should (keymapp map))
      (call-interactively (lookup-key map [tab-line mouse-1]))
      (should-not (window-live-p window))
      (should (eq editor (current-buffer)))
      (should (tf-fw-rail)))))

(ert-deftest tf-find-window-content ()
  "空白頁按順序列出操作、第一組鍵位與說明，停用尋找用法。"
  (tf-fw
    (tf-fw-stubs)
    (tf-fw-open)
    (save-excursion
      (goto-char (point-min))
      (dolist (label (list tf-fw-all-name "Classes, files, symbols, and actions."
                           tf-fw-path-name tf-fw-shortcut tf-fw-info
                           tf-fw-usage "Usages of code elements across the project."))
        (should (search-forward label nil t))))
    (should-not (string-match-p "Shift Shift\\|Alt+F7\\|F8\\|…" (buffer-string)))
    (should-not (button-at (tf-fw-pos tf-fw-usage)))))

(ert-deftest tf-find-window-links ()
  "點擊入口時先聚焦 Find，兩個連結各執行一次，未登記與停用項目不可點。"
  (tf-fw
    (let* ((window (tf-fw-open)) (page (current-buffer)))
      (dolist (label (list tf-fw-all-name tf-fw-path-name tf-fw-usage))
        (should-not (button-at (tf-fw-pos label))))
      (tf-fw-stubs)
      (redisplay t)
      (dolist (label (list tf-fw-all-name tf-fw-path-name))
        (traceforge-workbench-focus)
        (with-current-buffer page
          (let ((button (button-at (tf-fw-pos label))))
            (should button)
            (button-activate button)))
        (should (eq (selected-window) window)))
      (should (equal tf-fw-calls (list (cons tf-fw-path window) (cons tf-fw-all window))))
      (with-current-buffer page
        (should-not (button-at (tf-fw-pos tf-fw-usage)))))))

(ert-deftest tf-find-window-update ()
  "顯示中改鍵、解除綁定、切換方案和卸下動作，重繪即反映新狀態。"
  (tf-fw
    (tf-fw-stubs)
    (tf-fw-open)
    (let ((default (traceforge-actions-current)))
      (traceforge-actions-copy tf-fw-profile)
      (traceforge-actions-bind tf-fw-path '("C-<f9>" "<f7>"))
      (redisplay t)
      (should (string-search "Ctrl+F9" (buffer-string)))
      (should-not (string-search "F7" (buffer-string)))
      (should-not (string-search tf-fw-shortcut (buffer-string)))
      (traceforge-actions-bind tf-fw-path nil)
      (redisplay t)
      (should-not (string-search "Ctrl+F9" (buffer-string)))
      (should (button-at (tf-fw-pos tf-fw-path-name)))
      (traceforge-actions-select default)
      (redisplay t)
      (should (string-search tf-fw-shortcut (buffer-string)))
      (traceforge-actions-unregister tf-fw-path)
      (redisplay t)
      (should-not (button-at (tf-fw-pos tf-fw-path-name)))
      (should-not (string-search tf-fw-shortcut (buffer-string))))))

(defun tf-fw-redisplay (focus)
  "重繪後確認 FOCUS 與所屬視窗都保有焦點。"
  (redisplay t)
  (should (eq (selected-frame) (window-frame focus)))
  (should (eq (selected-window) focus)))

(defun tf-fw-inactive (page)
  "在 PAGE 失焦時切換鍵位與動作，確認內容更新，保留焦點。"
  (let ((focus (selected-window)) (default (traceforge-actions-current)))
    (tf-fw-redisplay focus)
    (should-not (eq (window-buffer focus) page))
    (traceforge-actions-copy tf-fw-profile)
    (tf-fw-redisplay focus)
    (traceforge-actions-bind tf-fw-path '("C-<f9>"))
    (tf-fw-redisplay focus)
    (with-current-buffer page (should (string-search "Ctrl+F9" (buffer-string))))
    (traceforge-actions-select default)
    (tf-fw-redisplay focus)
    (with-current-buffer page (should (string-search tf-fw-shortcut (buffer-string))))
    (traceforge-actions-unregister tf-fw-path)
    (tf-fw-redisplay focus)
    (with-current-buffer page
      (should-not (button-at (tf-fw-pos tf-fw-path-name)))
      (should-not (string-search tf-fw-shortcut (buffer-string))))
    (should (eq focus (selected-window)))))

(ert-deftest tf-find-window-editor-focus ()
  "焦點在編輯區時，Find 仍反映鍵位與動作。"
  (tf-fw
    (tf-fw-stubs)
    (let ((page (window-buffer (tf-fw-open))))
      (traceforge-workbench-focus)
      (tf-fw-inactive page)
      (traceforge-find-window-close)
      (should-not (advice-function-member-p #'traceforge-find-window--before-display pre-redisplay-function))
      (tf-fw-key)
      (traceforge-find-window-mode -1)
      (should-not (advice-function-member-p #'traceforge-find-window--before-display pre-redisplay-function)))))

(ert-deftest tf-find-window-other-frame ()
  "焦點在獨立視窗時，Find 仍反映鍵位與動作。"
  (tf-fw
    (tf-fw-stubs)
    (let ((page (window-buffer (tf-fw-open))) (home (selected-frame)))
      (traceforge-workbench-focus)
      (let ((other (make-frame '((width . 40) (height . 12)))))
        (unwind-protect
            (progn
              (select-frame other)
              (should (eq t (frame-visible-p other)))
              (tf-fw-inactive page))
          (select-frame home)
          (delete-frame other))))))

(defun tf-fw-xy (text)
  "取得 TEXT 起點相對工具窗格的邏輯像素。"
  (let ((scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
        (xy (posn-x-y (posn-at-point (tf-fw-pos text) (selected-window)))))
    (cons (/ (car xy) scale) (/ (cdr xy) scale))))

(defconst tf-fw-chord "Ctrl+F9, Ctrl+Shift+F9" "較長的自訂鍵位顯示。")

(ert-deftest tf-find-window-chord ()
  "連續鍵末端到說明至少留八個邏輯像素，三列說明對齊。"
  (tf-fw
    (tf-fw-stubs)
    (traceforge-actions-copy tf-fw-profile)
    (traceforge-actions-bind tf-fw-path '("C-<f9> C-S-<f9>"))
    (tf-fw-open)
    (let* ((scale (/ (aref (font-info "Segoe UI-12") 2) 16.0))
           (end (+ (tf-fw-pos tf-fw-chord) (length tf-fw-chord)))
           (right (/ (car (posn-x-y (posn-at-point end))) scale))
           (info (car (tf-fw-xy tf-fw-info))))
      (should (>= (- info right) 8))
      (should (= info (car (tf-fw-xy "Classes, files, symbols, and actions."))
                 (car (tf-fw-xy "Usages of code elements across the project.")))))))

(ert-deftest tf-find-window-vertical ()
  "中間列在內容中央上方約三十個邏輯像素，矮窗從頂端顯示完整名稱。"
  (tf-fw
    (let ((width (frame-width)) (height (frame-height))
          (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)))
      (unwind-protect
          (progn
            (tf-fw-stubs)
            (tf-fw-open)
            (let* ((top (cdr (tf-fw-xy tf-fw-path-name)))
                   (bottom (cdr (tf-fw-xy tf-fw-usage)))
                   (offset (/ (- (/ (window-body-height nil t) scale) top bottom) 2)))
              (should (<= (abs (- offset 30)) 4)))
            (set-frame-size nil (round (* 1000 scale)) (round (* 610 scale)) t)
            (sit-for 0.2)
            (redisplay t)
            (should (< (/ (window-body-height nil t) scale) 183))
            (should (= 0 (cdr (tf-fw-xy tf-fw-all-name))))
            (dolist (label (list tf-fw-all-name tf-fw-path-name tf-fw-usage))
              (should (pos-visible-in-window-p (+ (tf-fw-pos label) (1- (length label)))))))
        (set-frame-size nil width height)
        (sit-for 0.1)))))

(ert-deftest tf-find-window-small-gap ()
  "頂部留白不足一行時不會被一般文字的行高撐開。"
  (tf-fw
    (let ((width (frame-width)) (height (frame-height))
          (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)))
      (unwind-protect
          (progn
            (tf-fw-stubs)
            (tf-fw-open)
            (set-frame-size nil (round (* 1000 scale)) (round (* 730 scale)) t)
            (sit-for 0.2)
            (redisplay t)
            (let* ((h (/ (window-body-height nil t) scale))
                   (expected (max 0 (- (/ (- h 123) 2) 30)))
                   (first (cdr (tf-fw-xy tf-fw-all-name))))
              (should (< 0 expected 14))
              (should (< (abs (- first expected)) 4))))
        (set-frame-size nil width height)
        (sit-for 0.1)))))

(ert-deftest tf-find-window-layout ()
  "寬螢幕中央三列的高度及鍵位、說明欄間距比照 IDEA。"
  (tf-fw
    (tf-fw-stubs)
    (tf-fw-open)
    (let* ((first (tf-fw-xy tf-fw-all-name)) (second (tf-fw-xy tf-fw-path-name))
           (last (tf-fw-xy tf-fw-usage)) (key (tf-fw-xy tf-fw-shortcut))
           (info (tf-fw-xy tf-fw-info)) (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)))
      (should (< (abs (- (car first) (/ (- (/ (window-body-width nil t) scale) 536) 2))) 4))
      (should (= (car first) (car second) (car last)))
      (should (< (abs (- (cdr second) (cdr first) 41)) 4))
      (should (< (abs (- (cdr last) (cdr second) 41)) 4))
      (should (< (abs (- (car key) (car second) 121)) 4))
      (should (< (abs (- (car info) (car second) 208)) 4)))))

(ert-deftest tf-find-window-narrow ()
  "窄窗先省略說明，再省略鍵位，仍可見三個名稱。"
  (tf-fw
    (let ((width (frame-width)) (height (frame-height))
          (scale (/ (aref (font-info "Segoe UI-12") 2) 16.0)))
      (unwind-protect
          (progn
            (tf-fw-stubs)
            (tf-fw-open)
            (dolist (w '(480 245))
              (set-frame-size nil (round (* w scale)) (round (* 650 scale)) t)
              (sit-for 0.2)
              (redisplay t)
              (should-not (string-search tf-fw-info (buffer-string)))
              (should (eq (not (null (string-search tf-fw-shortcut (buffer-string)))) (> w 300)))
              (dolist (label (list tf-fw-all-name tf-fw-path-name tf-fw-usage))
                (should (pos-visible-in-window-p (+ (tf-fw-pos label) (1- (length label))))))))
        (set-frame-size nil width height)
        (sit-for 0.1)))))

(ert-deftest tf-find-window-failure ()
  "首次失敗清除新入口與內容，重開失敗保留既有入口與原版面。"
  (tf-fw
    (traceforge-find-window-mode 1)
    (dolist (again '(nil t))
      (let ((before (current-window-configuration)) (selected (selected-window)) content)
        (cl-letf (((symbol-function 'traceforge-workbench-toggle-bottom)
                   (lambda (_id page &optional _right)
                     (setq content page)
                     (user-error "測試開窗失敗"))))
          (should-error (traceforge-find-window-toggle) :type 'user-error))
        (should (bufferp content))
        (should (compare-window-configurations before (current-window-configuration)))
        (should (eq selected (selected-window)))
        (if again
            (progn (should (buffer-live-p content)) (should (tf-fw-rail)))
          (should-not (buffer-live-p content))
          (tf-fw-absent))
        (tf-fw-key)
        (tf-fw-key)))))

(ert-deftest tf-find-window-restart ()
  "手動刪除內容後可重開，工作台重啟後可重新登記與開啟。"
  (tf-fw
    (tf-fw-open)
    (let ((page (current-buffer)))
      (kill-buffer page)
      (should-not (buffer-live-p page)))
    (tf-fw-key)
    (should (tf-fw-pos tf-fw-path-name))
    (traceforge-workbench-stop)
    (should-error (traceforge-find-window-toggle) :type 'user-error)
    (traceforge-workbench-start root editor)
    (tf-fw-absent)
    (tf-fw-key)
    (should (tf-fw-pos tf-fw-path-name))
    (should (tf-fw-rail))))

(defconst tf-fw-word "echo" "測試搜尋文字。")
(defconst tf-fw-other "world" "替代查詢文字。")
(defconst tf-fw-lines "start\necho world alpha\nskip\nmore echo! echo again\nskip\necho and world\nlast\necho end\n"
  "純文字搜尋範例。")
(defconst tf-fw-short "echo end" "最後一列文字。")
(defconst tf-fw-first "echo world alpha" "第一列文字。")
(defconst tf-fw-double "more echo! echo again" "同一行有兩個命中的文字。")
(defconst tf-fw-empty "Select item to preview" "未選取命中列時的提示。")
(defconst tf-fw-title "Occurrences of 'echo'" "查詢標題。")
(defconst tf-fw-results "4 results" "五處命中對應的列數。")
(defconst tf-fw-partial "不完整" "有部分結果的提示。")
(defconst tf-fw-main "main.txt" "預設檔名。")
(defconst tf-fw-enter "<return>" "開啟目前項目。")
(defconst tf-fw-down "<down>" "下一個可見節點。")
(defconst tf-fw-up "<up>" "上一個可見節點。")
(defconst tf-fw-left "<left>" "收合或回上層。")
(defconst tf-fw-right "<right>" "展開或進入。")
(defconst tf-fw-home "<home>" "移至第一個節點。")
(defconst tf-fw-end "<end>" "移至最後一個節點。")
(defconst tf-fw-delay 0.15 "等待預覽的秒數。")
(defvar tf-fw-job nil "測試用的最近一次請求與回覆函式。")
(defvar tf-fw-stopped nil "已被取消的工作，依取消順序反向排列。")

(defun tf-fw-request (&optional query directory)
  "以 QUERY 與 DIRECTORY 建立請求，預設搜尋專案內的範例文字。"
  (make-traceforge-text-request :query (copy-sequence (or query tf-fw-word))
             :directory (or directory (traceforge-workbench-root)) :limit 100 :byte-limit 10))

(defun tf-fw-row (file line)
  "從範例 FILE 的 LINE 產生文字命中。"
  (let ((text (nth (1- line) (split-string tf-fw-lines "\n"))) (start 0) ranges)
    (while (string-search tf-fw-word text start)
      (let ((at (string-search tf-fw-word text start)))
        (setq start (+ at (length tf-fw-word)))
        (push (cons at start) ranges)))
    (make-traceforge-text-row :file file :line line :text text :ranges (nreverse ranges))))

(defun tf-fw-rows ()
  "專案根目錄內四列共五次命中。"
  (let ((path (expand-file-name tf-fw-main (traceforge-workbench-root))))
    (mapcar (lambda (line) (tf-fw-row path line)) '(2 4 6 8))))

(defun tf-fw-submit (&optional query)
  "送出 QUERY，預設使用範例文字。"
  (traceforge-find-window-search (tf-fw-request query) 'project))

(defun tf-fw-reply (data &optional job)
  "交付 DATA 給 JOB，預設使用目前工作。"
  (funcall (cdr (or job tf-fw-job)) data)
  (redisplay t))

(defun tf-fw-show ()
  "交付標準的四列結果。"
  (tf-fw-submit)
  (tf-fw-reply (list :rows (tf-fw-rows) :count 5)))

(defun tf-fw-text (buffer)
  "取得 BUFFER 的可讀文字。"
  (with-current-buffer buffer (buffer-substring-no-properties (point-min) (point-max))))

(defun tf-fw-line ()
  "目前選取的結果樹文字。"
  (with-current-buffer traceforge-find-window--tree
    (buffer-substring-no-properties (line-beginning-position) (line-end-position))))

(defun tf-fw-fill ()
  "把測試檔設為純文字範例並歸位。"
  (erase-buffer)
  (insert tf-fw-lines)
  (let ((make-backup-files nil)) (save-buffer))
  (goto-char (point-min)))

(defmacro tf-fw-search (&rest body)
  "在模擬搜尋引擎上執行 BODY，可自行控制回覆順序。"
  (declare (indent 0))
  `(tf-fw
     (tf-fw-fill)
     (traceforge-find-window-mode 1)
     (let ((tf-fw-job nil) (tf-fw-stopped nil))
       (cl-letf (((symbol-function 'traceforge-text-search-start)
                  (lambda (request reply) (setq tf-fw-job (cons request reply))))
                 ((symbol-function 'traceforge-text-search-cancel)
                  (lambda (job) (push job tf-fw-stopped))))
         (unwind-protect (progn ,@body)
           (traceforge-find-window-mode -1))))))

(ert-deftest tf-find-window-result-request ()
  "請求副本保留篩選與文字，覆蓋兩個上限，專案範圍錯誤及啟動失敗保留工作。"
  (tf-fw-search
    (let ((request (tf-fw-request)) (mask "*.txt"))
      (setf (traceforge-text-request-mask request) (copy-sequence mask)
            (traceforge-text-request-case-sensitive request) t (traceforge-text-request-regexp request) t
            (traceforge-text-request-top-only request) t (traceforge-text-request-word request) t)
      (traceforge-find-window-search request 'project)
      (let ((job tf-fw-job) (sent (car tf-fw-job)))
        (should (= (traceforge-text-request-limit request) 100))
        (should (= (traceforge-text-request-byte-limit request) 10))
        (aset (traceforge-text-request-query request) 0 ?X)
        (aset (traceforge-text-request-directory request) 0 ?X)
        (aset (traceforge-text-request-mask request) 0 ?X)
        (should (equal sent (make-traceforge-text-request :query tf-fw-word :directory root :mask mask
                                          :case-sensitive t :word t :regexp t :top-only t
                                          :limit 10000 :byte-limit 16777216)))
        (let ((wrong (tf-fw-request nil temporary-file-directory)))
          (should-error (traceforge-find-window-search wrong 'project) :type 'user-error)
          (should-error (traceforge-find-window-search wrong 'other) :type 'user-error))
        (should-error (traceforge-find-window-search nil 'project) :type 'user-error)
        (cl-letf (((symbol-function 'traceforge-text-search-start) (lambda (&rest _) (user-error "測試啟動失敗"))))
          (should-error (tf-fw-submit) :type 'user-error))
        (should (eq job tf-fw-job))
        (should-not tf-fw-stopped)
        (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
        (should (string-search tf-fw-title (format-mode-line tab-line-format)))))))

(ert-deftest tf-find-window-result-directory ()
  "可搜尋專案外的指定目錄，標題與範圍不誤稱為專案。"
  (tf-fw-search
    (let* ((folder (file-name-directory (directory-file-name root)))
           (file (concat (directory-file-name root) "-outside.txt"))
           (request (tf-fw-request nil folder)))
      (traceforge-find-window-search request 'directory)
      (should (equal (traceforge-text-request-directory (car tf-fw-job)) folder))
      (tf-fw-reply (list :rows (list (tf-fw-row file 2)) :count 1))
      (should (string-search folder (tf-fw-text traceforge-find-window--tree)))
      (should-not (string-search "in Project" (tf-fw-text traceforge-find-window--tree))))))

(ert-deftest tf-find-window-result-latest ()
  "啟動成功才取消舊查詢，最後回覆即使較早抵達也不被舊工作覆蓋。"
  (tf-fw-search
    (tf-fw-submit tf-fw-other)
    (let ((old tf-fw-job))
      (tf-fw-show)
      (should (equal tf-fw-stopped (list old)))
      (let ((tree traceforge-find-window--tree) (config (current-window-configuration)) (notice (current-message)))
        (tf-fw-reply '(:problem failed :message "late") old)
        (tf-fw-reply (list :rows (last (tf-fw-rows)) :count 1) old)
        (should (equal notice (current-message)))
        (should (eq tree traceforge-find-window--tree))
        (should (compare-window-configurations config (current-window-configuration)))
        (should (string-search tf-fw-first (tf-fw-line)))
        (should (tf-fw-rail))))))

(ert-deftest tf-find-window-result-late ()
  "關閉、停用或工作台重啟後，舊查詢回覆不能再加入入口或顯示提示。"
  (tf-fw-search
    (dolist (operation '(close disable stop restart))
      (traceforge-find-window-mode 1)
      (tf-fw-submit)
      (let ((reply (list :rows (tf-fw-rows) :count 5)) (job tf-fw-job))
        (pcase operation
          ('close (traceforge-find-window-close))
          ('disable (traceforge-find-window-mode -1))
          ('stop (traceforge-workbench-stop))
          ('restart (traceforge-workbench-stop) (traceforge-workbench-start root editor)))
        (should (eq (car tf-fw-stopped) job))
        (redisplay t)
        (let ((config (current-window-configuration)) (notice (current-message)))
          (tf-fw-reply reply job)
          (should (equal notice (current-message)))
          (should (compare-window-configurations config (current-window-configuration))))
        (unless (traceforge-workbench-editor-window) (traceforge-workbench-start root editor))
        (tf-fw-absent)))))

(defun tf-fw-await-preview ()
  "等滿預覽延遲再重繪，不受待處理輸入影響。"
  (sleep-for tf-fw-delay)
  (redisplay t))

(defun tf-fw-wait (ready)
  "等到 READY 傳回非空值，最多五秒。"
  (let ((end (+ (float-time) 5)))
    (while (and (not (funcall ready)) (< (float-time) end))
      (accept-process-output nil 0.01))
    (redisplay t)
    (should (funcall ready))))

(ert-deftest tf-find-window-result-live ()
  "使用原生 rg 搜尋五處文字，聚焦、計數及預覽首列，保留原文件選取。"
  (tf-fw
    (tf-fw-fill)
    (traceforge-find-window-mode 1)
    (goto-char 4)
    (push-mark 2 t t)
    (let ((tick (buffer-chars-modified-tick)))
      (tf-fw-submit)
      (tf-fw-wait (lambda () (buffer-live-p traceforge-find-window--tree)))
      (should (eq (window-buffer (selected-window)) traceforge-find-window--tree))
      (should (get-buffer-window traceforge-find-window--preview))
      (should (tf-fw-rail))
      (should (string-search tf-fw-first (tf-fw-line)))
      (should (string-search tf-fw-results (tf-fw-text traceforge-find-window--tree)))
      (should (equal tf-fw-lines (tf-fw-text traceforge-find-window--preview)))
      (with-current-buffer traceforge-find-window--preview
        (should buffer-read-only)
        (should (= (line-number-at-pos) 2))
        (should (get-text-property (point) 'face)))
      (with-current-buffer editor
        (should mark-active)
        (should (= 2 (mark)))
        (should (= 4 (point)))
        (should (= tick (buffer-chars-modified-tick)))))))

(ert-deftest tf-find-window-result-focus ()
  "等待搜尋時移動、修改、切換分頁或聚焦專案，完成後仍保留目前操作位置。"
  (tf-fw-search
    (let ((other (expand-file-name "second.txt" root)))
      (unwind-protect
          (progn
            (with-temp-file other (insert "第二份"))
            (dolist (operation '(point edit file window))
              (traceforge-workbench-open file)
              (tf-fw-submit)
              (pcase operation
                ('point (forward-char))
                ('edit (save-excursion (goto-char (point-max)) (insert "修改")))
                ('file (traceforge-workbench-open other))
                ('window (tf-fw-key "M-1")))
              (let ((target (selected-window)) (buffer (current-buffer)) (pos (point)))
                (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
                (should (get-buffer-window traceforge-find-window--tree))
                (should (eq target (selected-window)))
                (should (eq buffer (window-buffer target)))
                (should (= pos (window-point target))))
              (traceforge-find-window-close)))
        (when-let* ((buf (get-file-buffer other))) (kill-buffer buf))
        (with-current-buffer editor (set-buffer-modified-p nil))))))

(defun tf-fw-replace-later ()
  "交付替換結果，確認目前輸入與版面未被替換。"
  (redisplay t)
  (let* ((main (window-frame (traceforge-workbench-editor-window)))
         (home (current-window-configuration main))
         (old traceforge-find-window--tree) (text (buffer-string)) (focus (selected-window)) (pos (point))
        (config (current-window-configuration)))
    (should (string-search "就緒" (tf-fw-log-reply (list :rows (last (tf-fw-rows)) :count 1))))
    (should (eq old traceforge-find-window--tree))
    (should (eq focus (selected-window)))
    (should (eq (window-frame focus) (selected-frame)))
    (should (equal text (buffer-string)))
    (should (= pos (point)))
    (should (compare-window-configurations home (current-window-configuration main)))
    (should (compare-window-configurations config (current-window-configuration)))))

(defun tf-fw-reveal-pending (old)
  "經 Alt+3 開啟新結果並確認 OLD 已經釋放。"
  (tf-fw-key)
  (should-not (buffer-live-p old))
  (should (eq (window-buffer (selected-window)) traceforge-find-window--tree))
  (should (string-search tf-fw-short (tf-fw-line))))

(ert-deftest tf-find-window-result-frame ()
  "切至另一個視窗只提示就緒，回到原視窗後按 Alt+3 顯示待開的結果。"
  (tf-fw-search
    (tf-fw-submit)
    (let ((home (selected-frame)) (other (make-frame '((width . 40) (height . 12)))))
      (unwind-protect
          (progn
            (select-frame other)
            (tf-fw-replace-later))
        (select-frame home)
        (delete-frame other)))
    (should (tf-fw-rail))
    (tf-fw-reveal-pending nil)))

(ert-deftest tf-find-window-result-minibuffer ()
  "小緩衝區輸入時不替換原樹，結束後即使焦點在原樹 Alt+3 仍顯示新樹。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-submit)
    (let ((old traceforge-find-window--tree) (text "輸入中") failure)
      (should (equal text
                     (minibuffer-with-setup-hook
                         (lambda ()
                           (condition-case err
                               (progn (insert text) (tf-fw-replace-later))
                             (error (setq failure err)))
                           (push ?\r unread-command-events))
                       (read-string "測試 "))))
      (should-not failure)
      (should (eq old (window-buffer (selected-window))))
      (should (string-search tf-fw-first (tf-fw-line)))
      (tf-fw-reveal-pending old))))

(ert-deftest tf-find-window-result-frame-old ()
  "另一視窗收到新結果後關閉 Find，不可在下次開啟時顯示待開內容。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-submit)
    (let ((home (selected-frame)) (other (make-frame '((width . 40) (height . 12)))))
      (unwind-protect
          (progn
            (select-frame other)
            (tf-fw-replace-later))
        (select-frame home)
        (delete-frame other)))
    (traceforge-find-window-close)
    (tf-fw-absent)
    (tf-fw-key)
    (should-not (buffer-live-p traceforge-find-window--tree))
    (should (tf-fw-pos tf-fw-path-name))))

(defun tf-fw-log-reply (data)
  "交付 DATA 並取得當次提示。"
  (let* ((log (messages-buffer)) (start (with-current-buffer log (point-max))))
    (tf-fw-reply data)
    (with-current-buffer log (buffer-substring-no-properties start (point-max)))))

(ert-deftest tf-find-window-result-none ()
  "零列、查詢失敗、截斷或略過時各自提示，不加入口也不清除舊樹。"
  (tf-fw-search
    (dolist (existing '(nil t))
      (when existing (tf-fw-show))
      (let ((old traceforge-find-window--tree))
        (pcase-dolist (`(,data ,text)
                       '(((:rows nil :count 0) "Nothing found")
                         ((:problem failed :message "invalid expression") "invalid expression")
                         ((:truncated t) "截斷")
                         ((:skipped 2) "略過")))
          (tf-fw-submit)
          (let ((log (tf-fw-log-reply data)))
            (should (string-search text log))
            (unless (equal text "Nothing found") (should-not (string-search "Nothing found" log))))
          (should (eq old traceforge-find-window--tree))
          (if existing (should (get-buffer-window old)) (tf-fw-absent)))))))

(ert-deftest tf-find-window-result-partial ()
  "部分資料仍可瀏覽，註明原因，只有超限時加上加號。"
  (tf-fw-search
    (pcase-dolist (`(,data ,reason)
                   '(((:truncated t) "截斷")
                     ((:problem failed :message "denied") "denied")
                     ((:skipped 2) "略過")))
      (tf-fw-submit)
      (tf-fw-reply (append data (list :rows (tf-fw-rows) :count 5)))
      (let ((text (tf-fw-text traceforge-find-window--tree)))
        (should (string-search tf-fw-partial text))
        (should (string-search reason text))
        (should (eq (not (null (string-search "4+ results" text))) (plist-get data :truncated)))
        (should (string-search tf-fw-first (tf-fw-line)))))))

(ert-deftest tf-find-window-result-group ()
  "路徑、同名檔與不連續命中按第一筆順序分組，每列只出現一次。"
  (tf-fw-search
    (let* ((dir (expand-file-name "folder" root))
           (extra (expand-file-name tf-fw-main dir))
           (rows (tf-fw-rows)))
      (make-directory dir)
      (with-temp-file extra (insert tf-fw-lines))
      (tf-fw-submit)
      (tf-fw-reply (list :rows (list (car rows) (tf-fw-row extra 8) (cadr rows)) :count 4))
      (should (derived-mode-p 'special-mode))
      (should buffer-read-only)
      (save-excursion
        (goto-char (point-min))
        (dolist (label (list "Targets" tf-fw-title "in Project" "Found occurrences in Project"
                             "3 results" "Unclassified" "3 results" (directory-file-name root)
                             "2 results" tf-fw-main "2 results" tf-fw-first tf-fw-double
                             dir "1 result" tf-fw-main "1 result" tf-fw-short))
          (should (search-forward label nil t)))
        (should (= 2 (how-many (regexp-quote tf-fw-main) (point-min) (point-max))))
        (should (= 1 (how-many tf-fw-double (point-min) (point-max)))))
      (should (string-search tf-fw-title (format-mode-line tab-line-format)))
      (should (tf-fw-rail)))))

(defun tf-fw-hidden-p (text)
  "判斷 TEXT 所在的列是否已收合。"
  (invisible-p (tf-fw-pos text)))

(ert-deftest tf-find-window-result-navigation ()
  "方向鍵與首尾鍵依可見列移動，單一路徑自動展開且能用 Enter 切換。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-down)
    (should (string-search tf-fw-double (tf-fw-line)))
    (tf-fw-key tf-fw-up)
    (should (string-search tf-fw-first (tf-fw-line)))
    (tf-fw-key tf-fw-left)
    (should (string-search tf-fw-main (tf-fw-line)))
    (tf-fw-key tf-fw-left)
    (should (tf-fw-hidden-p tf-fw-first))
    (tf-fw-key tf-fw-end)
    (should (string-search tf-fw-main (tf-fw-line)))
    (tf-fw-key tf-fw-down)
    (should (string-search tf-fw-main (tf-fw-line)))
    (tf-fw-key tf-fw-left)
    (should (string-search (directory-file-name root) (tf-fw-line)))
    (tf-fw-key tf-fw-enter)
    (should (tf-fw-hidden-p tf-fw-main))
    (tf-fw-key tf-fw-right)
    (should-not (tf-fw-hidden-p tf-fw-main))
    (should-not (tf-fw-hidden-p tf-fw-first))
    (tf-fw-key tf-fw-right)
    (should (string-search tf-fw-main (tf-fw-line)))
    (tf-fw-key tf-fw-right)
    (should (string-search tf-fw-first (tf-fw-line)))
    (tf-fw-key tf-fw-end)
    (should (string-search tf-fw-short (tf-fw-line)))
    (tf-fw-key tf-fw-home)
    (should (string-search "Targets" (tf-fw-line)))
    (tf-fw-key tf-fw-up)
    (should (string-search "Targets" (tf-fw-line)))
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-down)
    (should (string-search "Found occurrences" (tf-fw-line)))
    (tf-fw-key tf-fw-up)
    (should (string-search "Targets" (tf-fw-line)))))

(defun tf-fw-mouse (key pos &optional end)
  "在樹的 POS 位置依實際滑鼠鍵位 KEY 執行，可指定拖曳終點 END。"
  (let* ((window (get-buffer-window traceforge-find-window--tree))
         (event (append (list key (list window pos '(1 . 1) 0))
                        (when end (list (list window end '(4 . 54) 100)))))
         (cmd (with-current-buffer traceforge-find-window--tree (key-binding (vector key) nil nil pos)))
         (last-input-event event))
    (should window)
    (should (commandp cmd))
    (call-interactively cmd nil (vector event))))

(ert-deftest tf-find-window-result-mouse ()
  "點擊展開圖示可切換，單擊命中列只移動預覽，雙擊跳到該列第一處。"
  (tf-fw-search
    (tf-fw-show)
    (let ((arrow (save-excursion
                   (goto-char (tf-fw-pos tf-fw-main))
                   (beginning-of-line)
                   (skip-chars-forward " ")
                   (point))))
      (tf-fw-mouse 'mouse-1 arrow)
      (should (tf-fw-hidden-p tf-fw-double))
      (tf-fw-mouse 'mouse-1 arrow)
      (should-not (tf-fw-hidden-p tf-fw-double)))
    (let ((pos (+ 13 (tf-fw-pos tf-fw-double))))
      (tf-fw-mouse 'mouse-1 pos)
      (should (string-search tf-fw-double (tf-fw-line)))
      (tf-fw-await-preview)
      (should (eq (current-buffer) traceforge-find-window--tree))
      (should (= 1 (window-point (traceforge-workbench-editor-window))))
      (with-current-buffer traceforge-find-window--preview
        (should (= 4 (line-number-at-pos)))
        (let ((at (line-beginning-position)))
          (should (get-text-property (+ at 5) 'face))
          (should-not (eq (get-text-property (+ at 5) 'face) 'hl-line))
          (should (equal (get-text-property (+ at 5) 'face) (get-text-property (+ at 11) 'face)))))
      (tf-fw-mouse 'double-mouse-1 pos)
      (should (eq editor (current-buffer)))
      (should (= (line-number-at-pos) 4))
      (should (= (current-column) 5))
      (should (get-buffer-window traceforge-find-window--tree)))))

(ert-deftest tf-find-window-result-visit ()
  "Enter 及 F4 都核對命中並取消選取，檔案節點只聚焦檔案，不覆寫游標。"
  (tf-fw-search
    (dolist (key (list tf-fw-enter "<f4>"))
      (goto-char 2)
      (push-mark 1 t t)
      (tf-fw-show)
      (tf-fw-key tf-fw-down)
      (tf-fw-key key)
      (should (eq editor (current-buffer)))
      (should-not mark-active)
      (should (= 4 (line-number-at-pos)))
      (should (= 5 (current-column)))
      (should (get-buffer-window traceforge-find-window--tree))
      (goto-char 3)
      (tf-fw-key)
      (tf-fw-key tf-fw-left)
      (should (string-search tf-fw-main (tf-fw-line)))
      (tf-fw-key tf-fw-enter)
      (should (eq editor (current-buffer)))
      (should (= 3 (point))))))

(ert-deftest tf-find-window-edit-source ()
  "來源動作遵循改鍵和解除，沒有來源的節點不摺疊。"
  (tf-fw-search
    (let ((id "EditSource") (key "<f8>"))
      (tf-fw-show)
      (should (functionp traceforge-actions-edit-source-function))
      (traceforge-actions-copy tf-fw-profile)
      (traceforge-actions-bind id (list key))
      (should-not (local-key-binding [f4]))
      (should (eq (key-binding [f4]) #'ignore))
      (tf-fw-key tf-fw-down)
      (tf-fw-key key)
      (should (eq editor (current-buffer)))
      (should (= 4 (line-number-at-pos)))
      (tf-fw-key)
      (tf-fw-key tf-fw-left)
      (should (string-search tf-fw-main (tf-fw-line)))
      (traceforge-actions-bind id nil)
      (should-not (local-key-binding [f4]))
      (should-not (traceforge-actions-find key))
      (traceforge-actions-execute id)
      (should (eq editor (current-buffer)))
      (tf-fw-key)
      (tf-fw-key tf-fw-home)
      (let ((pos (point)) (next (save-excursion (forward-line) (point))))
        (should-not (invisible-p next))
        (traceforge-actions-execute id)
        (should (equal "目前沒有可開啟的來源" (current-message)))
        (should (eq (current-buffer) traceforge-find-window--tree))
        (should (= pos (point)))
        (should-not (invisible-p next))))))

(ert-deftest tf-find-window-result-stale ()
  "未儲存內容與來源不符時拒絕舊位置，不離開樹。"
  (tf-fw-search
    (tf-fw-show)
    (unwind-protect
        (progn
          (with-current-buffer editor (goto-char (tf-fw-pos tf-fw-first)) (insert "修改"))
          (should-error (tf-fw-key tf-fw-enter) :type 'user-error)
          (should (eq (current-buffer) traceforge-find-window--tree))
          (should (string-search "修改" (tf-fw-text editor))))
      (with-current-buffer editor (set-buffer-modified-p nil)))))

(ert-deftest tf-find-window-result-preview ()
  "連續移動僅預覽最後一列，選到檔案清除標記，再換列出錯時可以繼續導覽。"
  (tf-fw-search
    (tf-fw-show)
    (let ((render (symbol-function 'traceforge-text-preview-render)) calls)
      (cl-letf (((symbol-function 'traceforge-text-preview-render)
                 (lambda (row window &optional face)
                   (push (traceforge-text-row-line row) calls)
                   (funcall render row window face))))
        (dotimes (_ 3) (tf-fw-key tf-fw-down))
        (should (string-search tf-fw-short (tf-fw-line)))
        (should-not calls)
        (tf-fw-await-preview)
        (should (equal calls '(8)))
        (tf-fw-key tf-fw-left)
        (tf-fw-await-preview)
        (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))
        (should-not (buffer-local-value 'traceforge-text-preview--marked traceforge-find-window--preview)))
      (let ((reason "預覽測試失敗"))
        (cl-letf (((symbol-function 'traceforge-text-preview-render)
                   (lambda (&rest _) (user-error "%s" reason))))
          (tf-fw-key tf-fw-down)
          (tf-fw-await-preview)
          (should (string-search reason (tf-fw-text traceforge-find-window--preview)))))
      (tf-fw-key tf-fw-down)
      (tf-fw-await-preview)
      (should (= 4 (with-current-buffer traceforge-find-window--preview (line-number-at-pos)))))))

(ert-deftest tf-find-window-result-replace ()
  "替換完成前保留舊樹，成功後釋放並取消先前的預覽。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tree traceforge-find-window--tree) (preview traceforge-find-window--preview)
          (render (symbol-function 'traceforge-text-preview-render)) calls)
      (cl-letf (((symbol-function 'traceforge-text-preview-render)
                 (lambda (row window &optional face)
                   (push (traceforge-text-row-line row) calls)
                   (funcall render row window face))))
        (tf-fw-key tf-fw-down)
        (tf-fw-submit)
        (should (eq tree (current-buffer)))
        (should (buffer-live-p preview))
        (tf-fw-reply (list :rows (last (tf-fw-rows)) :count 1))
        (tf-fw-await-preview)
        (should (equal calls '(8)))
        (should-not (buffer-live-p tree))
        (should-not (buffer-live-p preview))
        (should (string-search tf-fw-short (tf-fw-line)))))))

(ert-deftest tf-find-window-result-reopen ()
  "收合後重開保留選取、展開狀態及預覽，兩個窗格的 Escape 行為相同。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-down)
    (tf-fw-await-preview)
    (let ((preview traceforge-find-window--preview))
      (tf-fw-key tf-fw-esc)
      (should (eq editor (current-buffer)))
      (select-window (get-buffer-window preview))
      (tf-fw-key tf-fw-esc)
      (should (eq editor (current-buffer)))
      (select-window (get-buffer-window preview))
      (tf-fw-key tf-fw-hide)
      (should-not (get-buffer-window traceforge-find-window--tree))
      (tf-fw-key)
      (should (string-search tf-fw-double (tf-fw-line)))
      (should (eq preview traceforge-find-window--preview))
      (should (= 4 (with-current-buffer preview (line-number-at-pos))))
      (tf-fw-key tf-fw-left)
      (tf-fw-key tf-fw-left)
      (tf-fw-key tf-fw-hide)
      (tf-fw-key)
      (should (string-search tf-fw-main (tf-fw-line)))
      (should (tf-fw-hidden-p tf-fw-double)))))

(ert-deftest tf-find-window-result-split ()
  "右欄分割失敗時不增加入口，也不替換既有空白頁與收合的舊結果。"
  (tf-fw-search
    (let ((split (symbol-function 'split-window)) (reason "測試分割失敗"))
      (dolist (state '(first empty tree))
        (pcase state
          ('empty (tf-fw-key))
          ('tree (tf-fw-show) (tf-fw-key tf-fw-left) (tf-fw-key tf-fw-left) (tf-fw-key)))
        (let ((windows (window-list)) (focus (current-buffer)) (old traceforge-find-window--tree)
              (data (list :rows (tf-fw-rows) :count 5)))
          (tf-fw-submit)
          (cl-letf (((symbol-function 'split-window)
                     (lambda (window size side &optional pixel)
                       (if (eq side 'right) (error "%s" reason)
                         (funcall split window size side pixel)))))
            (should (string-search reason (tf-fw-log-reply data))))
          (should (equal (window-list) windows))
          (should (eq focus (current-buffer)))
          (should (eq old traceforge-find-window--tree))
          (if (eq state 'first) (tf-fw-absent) (should (tf-fw-rail)))
          (when (eq state 'tree)
            (tf-fw-key)
            (should (string-search tf-fw-main (tf-fw-line)))
            (should (tf-fw-hidden-p tf-fw-first))))))))

(ert-deftest tf-find-window-result-small ()
  "高度不足以開啟結果樹時保留原畫面，沒有多餘入口。"
  (tf-fw-search
    (redisplay t)
    (let ((width (frame-width)) (height (frame-height)))
      (unwind-protect
          (progn
            (set-frame-size nil (frame-pixel-width) (+ (- (frame-pixel-height) (window-body-height nil t))
                                         (* 5 (frame-char-height))) t)
            (sit-for 0.2)
            (let ((windows (window-list)))
              (tf-fw-submit)
              (should (string-search "高度不足" (tf-fw-log-reply (list :rows (tf-fw-rows) :count 5))))
              (should (equal windows (window-list)))
              (should (eq editor (current-buffer)))
              (tf-fw-absent)))
        (set-frame-size nil width height)
        (sit-for 0.2)))))

(ert-deftest tf-find-window-result-external-kill ()
  "刪除樹或預覽一方會釋放另一方並保留入口，重開回空白頁。"
  (tf-fw-search
    (dolist (target '(tree preview))
      (tf-fw-show)
      (let ((tree traceforge-find-window--tree) (preview traceforge-find-window--preview))
        (kill-buffer (if (eq target 'tree) tree preview))
        (should-not (buffer-live-p tree))
        (should-not (buffer-live-p preview))
        (should (tf-fw-rail))
        (tf-fw-key)
        (should (tf-fw-pos tf-fw-path-name))))))

(defun tf-fw-tab-close ()
  "執行查詢分頁關閉鈕。"
  (let* ((title (format-mode-line tab-line-format))
         (pos (string-search "×" title))
         (map (and pos (get-text-property pos 'keymap title))))
    (should (keymapp map))
    (call-interactively (lookup-key map [tab-line mouse-1]))))

(ert-deftest tf-find-window-result-cleanup ()
  "關閉查詢、停用模組與工作台都釋放內容、停止預覽並移除重繪檢查。"
  (tf-fw-search
    (dolist (operation '(tab disable stop))
      (traceforge-find-window-mode 1)
      (tf-fw-key)
      (let ((page (current-buffer)) calls)
        (tf-fw-show)
        (let ((tree traceforge-find-window--tree) (preview traceforge-find-window--preview))
          (cl-letf (((symbol-function 'traceforge-text-preview-render)
                     (lambda (&rest _) (push (current-buffer) calls))))
            (tf-fw-key tf-fw-down)
            (pcase operation
              ('tab (tf-fw-tab-close))
              ('disable (traceforge-find-window-mode -1))
              ('stop (traceforge-workbench-stop)))
            (tf-fw-await-preview)
            (should-not calls))
          (dolist (item (list page tree preview)) (should-not (buffer-live-p item)))
          (should-not (advice-function-member-p #'traceforge-find-window--before-display pre-redisplay-function))
          (unless (traceforge-workbench-editor-window) (traceforge-workbench-start root editor))
          (tf-fw-absent))))))

(ert-deftest tf-find-window-result-disabled ()
  "模組或工作台停用時拒絕搜尋。"
  (tf-fw
    (let ((request (tf-fw-request)))
      (should-error (traceforge-find-window-search request 'project) :type 'user-error)
      (traceforge-find-window-mode 1)
      (traceforge-workbench-stop)
      (should-error (traceforge-find-window-search request 'project) :type 'user-error))))

(defconst tf-fw-busy "Searching" "搜尋中的提示片段。")

(ert-deftest tf-find-window-result-message ()
  "完成或取消時只清除本次搜尋的等待提示。"
  (tf-fw-search
    (let ((other "其他操作的訊息"))
      (tf-fw-submit)
      (let ((prior tf-fw-job))
        (tf-fw-submit)
        (tf-fw-reply '(:count 0) prior)
        (should (string-search tf-fw-busy (current-message))))
      (dolist (operation '(complete cancel))
        (dolist (replace '(nil t))
          (tf-fw-submit)
          (should (string-search tf-fw-busy (current-message)))
          (when replace (message "%s" other))
          (if (eq operation 'complete)
              (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
            (traceforge-find-window-close))
          (should-not (string-search tf-fw-busy (or (current-message) "")))
          (when replace (should (equal other (current-message)))))))))

(defun tf-fw-step-height (buffer)
  "取得 BUFFER 前兩行之間的實體像素距離。"
  (with-current-buffer buffer
    (save-excursion
      (goto-char (point-min))
      (let* ((window (get-buffer-window buffer))
             (y (cdr (posn-x-y (posn-at-point (point) window)))))
        (forward-line 1)
        (- (cdr (posn-x-y (posn-at-point (point) window))) y)))))

(ert-deftest tf-find-window-result-line-height ()
  "相同純文字在編輯區與預覽區有相同的行距。"
  (tf-fw-search
    (tf-fw-show)
    (should (<= (abs (- (tf-fw-step-height editor) (tf-fw-step-height traceforge-find-window--preview))) 1))))

(ert-deftest tf-find-window-result-selection ()
  "深淺主題與聚焦狀態改變時，選中列前景仍使用面板文字顏色。"
  (tf-fw-search
    (tf-fw-show)
    (dolist (theme '("Islands Light" "Islands Dark"))
      (traceforge-appearance-apply (list :theme theme))
      (dolist (base '(highlight mode-line))
        (if (eq base 'highlight)
            (select-window (get-buffer-window traceforge-find-window--tree))
          (traceforge-workbench-focus))
        (redisplay t)
        (with-current-buffer traceforge-find-window--tree
          (let ((style (overlay-get hl-line-overlay 'face)) (pos (tf-fw-pos tf-fw-first)))
            (should (equal (plist-get style :foreground) (face-foreground 'traceforge-workbench-panel nil t)))
            (should (eq 'bold (plist-get (get-text-property pos 'face) :weight)))
            (should-not (eq 'bold (plist-get (get-text-property (+ 5 pos) 'face) :weight)))
            (should (equal (plist-get style :background) (face-background base nil t)))))))))

(defun tf-fw-edge (label pos)
  "在收合的 LABEL 右側空白 POS 單擊及雙擊，仍須留在該節點。"
  (should (invisible-p (1- pos)))
  (tf-fw-mouse 'mouse-1 pos)
  (tf-fw-await-preview)
  (should (string-search label (tf-fw-line)))
  (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))
  (should (tf-fw-hidden-p tf-fw-first))
  (tf-fw-mouse 'double-mouse-1 pos)
  (should (eq (current-buffer) traceforge-find-window--tree))
  (should (string-search label (tf-fw-line)))
  (should-not (tf-fw-hidden-p tf-fw-first))
  (should (= 1 (window-point (traceforge-workbench-editor-window)))))

(ert-deftest tf-find-window-fold-end ()
  "收合位於樹尾的檔案或目錄時，右側空白仍屬於該節點。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (tf-fw-edge tf-fw-main (point-max))
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (tf-fw-edge (directory-file-name root) (point-max))
    (tf-fw-mouse 'mouse-1 (tf-fw-pos tf-fw-main))
    (tf-fw-mouse 'double-mouse-1 (tf-fw-pos tf-fw-main))
    (should (tf-fw-hidden-p tf-fw-first))
    (should (eq (current-buffer) traceforge-find-window--tree))))

(ert-deftest tf-find-window-fold-middle ()
  "後面還有別的檔案時，點擊收合檔案的可見行尾仍選擇檔案。"
  (tf-fw-search
    (let ((extra (expand-file-name "extra.txt" root)))
      (with-temp-file extra (insert tf-fw-lines))
      (tf-fw-submit)
      (tf-fw-reply (list :rows (append (tf-fw-rows) (list (tf-fw-row extra 2))) :count 6))
      (tf-fw-key tf-fw-left)
      (tf-fw-key tf-fw-left)
      (tf-fw-edge tf-fw-main (save-excursion (goto-char (tf-fw-pos tf-fw-short)) (pos-eol))))))

(defconst tf-fw-page-down "<next>" "向後翻頁。")
(defconst tf-fw-page-up "<prior>" "向前翻頁。")
(defconst tf-fw-pages 100 "足以讓原選取列捲出畫面的測試行數。")

(defun tf-fw-many ()
  "送出每行一筆的多頁文字查詢，回傳第一筆的選取位置。"
  (let ((rows nil) (path buffer-file-name))
    (erase-buffer)
    (dotimes (i tf-fw-pages)
      (let ((text (format "%s row %d" tf-fw-word (1+ i))))
        (insert text "\n")
        (push (make-traceforge-text-row :file path :text text :line (1+ i)
                        :ranges (list (cons 0 (length tf-fw-word)))) rows)))
    (let ((make-backup-files nil)) (save-buffer))
    (goto-char (point-max))
    (tf-fw-submit)
    (tf-fw-reply (list :rows (nreverse rows) :count tf-fw-pages))
    (point)))

(defun tf-fw-selected (line)
  "確認高亮的命中及預覽均指向 LINE。"
  (tf-fw-await-preview)
  (with-current-buffer traceforge-find-window--tree
    (let* ((pos (overlay-start hl-line-overlay))
           (data (get-text-property pos 'traceforge-find-window-data)))
      (should (traceforge-text-row-p data))
      (should (= line (traceforge-text-row-line data)))))
  (with-current-buffer traceforge-find-window--preview (should (= line (line-number-at-pos)))))

(ert-deftest tf-find-window-scroll-page ()
  "連續翻頁後，反向翻頁會回到前次選取，按 Enter 跳到預覽行。"
  (tf-fw-search
    (tf-fw-many)
    (let* ((height (tf-fw-step-height traceforge-find-window--tree))
           (step (max 1 (- (/ (window-body-height nil t) height) 3))))
      (tf-fw-key tf-fw-page-down)
      (tf-fw-selected (1+ step))
      (tf-fw-key tf-fw-page-down)
      (tf-fw-selected (1+ (* 2 step)))
      (tf-fw-key tf-fw-page-up)
      (tf-fw-selected (1+ step))
      (tf-fw-key tf-fw-enter)
      (should (eq (current-buffer) editor))
      (should (= (1+ step) (line-number-at-pos))))))

(ert-deftest tf-find-window-scroll-bounds ()
  "翻頁超出首末列時停在可見邊界，不會選取收合的內容。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-end)
    (tf-fw-key tf-fw-page-down)
    (tf-fw-selected 8)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-page-down)
    (should (string-search tf-fw-main (tf-fw-line)))
    (tf-fw-key tf-fw-home)
    (tf-fw-key tf-fw-page-up)
    (should (string-search "Targets" (tf-fw-line)))))

(defun tf-fw-away ()
  "選取第 17 行，再用滾輪的垂直捲動命令讓選取捲出畫面。"
  (tf-fw-mouse 'mouse-1 (tf-fw-pos "echo row 17"))
  (redisplay t)
  (tf-fw-selected 17)
  (let ((at (point)))
    (funcall mwheel-scroll-up-function 31)
    (run-hooks 'post-command-hook)
    (redisplay t)
    (should-not (pos-visible-in-window-p at))
    (should (/= (pos-bol) at))))

(ert-deftest tf-find-window-scroll-selected ()
  "捲動後保留選取與預覽。"
  (tf-fw-search
    (tf-fw-many)
    (tf-fw-away)
    (tf-fw-selected 17)))

(ert-deftest tf-find-window-scroll-open ()
  "捲離後 Enter 與 F4 都開啟原選取。"
  (tf-fw-search
    (tf-fw-many)
    (dolist (key (list tf-fw-enter "<f4>"))
      (tf-fw-away)
      (tf-fw-key key)
      (should (eq editor (current-buffer)))
      (should (= 17 (line-number-at-pos)))
      (should (= 0 (current-column)))
      (tf-fw-key))))

(ert-deftest tf-find-window-scroll-step ()
  "捲離後從原選取繼續移動，讓新選取再次可見。"
  (tf-fw-search
    (tf-fw-many)
    (tf-fw-away)
    (tf-fw-key tf-fw-down)
    (tf-fw-selected 18)
    (should (pos-visible-in-window-p (overlay-start hl-line-overlay)))
    (tf-fw-away)
    (tf-fw-key tf-fw-left)
    (should (string-search tf-fw-main (tf-fw-line)))
    (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))))

(ert-deftest tf-find-window-scroll-drag ()
  "拖曳選取起點，不切換展開狀態或建立文字選取。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-mouse 'drag-mouse-1 (tf-fw-pos tf-fw-double) (tf-fw-pos "echo and world"))
    (tf-fw-selected 4)
    (should-not mark-active)
    (let ((arrow (save-excursion
                   (goto-char (tf-fw-pos tf-fw-main))
                   (beginning-of-line)
                   (skip-chars-forward " ")
                   (point))))
      (tf-fw-mouse 'drag-mouse-1 arrow (tf-fw-pos tf-fw-double))
      (should (string-search tf-fw-main (tf-fw-line)))
      (should-not (tf-fw-hidden-p tf-fw-first))
      (should-not mark-active))))

(ert-deftest tf-find-window-scroll-preserve ()
  "捲離後跳轉到原本的命中，不改變結果樹的可見範圍。"
  (tf-fw-search
    (tf-fw-many)
    (dolist (key (list tf-fw-enter "<f4>"))
      (tf-fw-away)
      (let ((tree (selected-window)) (start (window-start)))
        (tf-fw-key key)
        (should (eq editor (current-buffer)))
        (should (= 17 (line-number-at-pos)))
        (should (= 0 (current-column)))
        (should (eq (window-buffer tree) traceforge-find-window--tree))
        (should (= start (window-start tree)))
        (tf-fw-selected 17))
      (tf-fw-key))))

(ert-deftest tf-find-window-scroll-directory ()
  "目錄捲離後按 Enter 仍選取並收合該目錄。"
  (tf-fw-search
    (tf-fw-many)
    (tf-fw-mouse 'mouse-1 (tf-fw-pos (directory-file-name root)))
    (let ((at (overlay-start hl-line-overlay)))
      (should (string-search (directory-file-name root) (tf-fw-line)))
      (funcall mwheel-scroll-up-function 31)
      (run-hooks 'post-command-hook)
      (redisplay t)
      (should-not (pos-visible-in-window-p at))
      (tf-fw-key tf-fw-enter)
      (should (= at (overlay-start hl-line-overlay)))
      (should (tf-fw-hidden-p tf-fw-main))
      (should (eq (current-buffer) traceforge-find-window--tree)))))

(defun tf-fw-pixel (key window y)
  "在 WINDOW 內容區距頂端 Y 像素的右側空白，依當下畫面送出 KEY。"
  (let* ((x (/ (* 2 (window-body-width window t)) 3))
         (top (+ (window-tab-line-height window) (window-header-line-height window)))
         (where (posn-at-x-y x (+ top y) window))
         (event (append (list key where)
                        (when (eq key 'drag-mouse-1) (list (posn-at-x-y x (+ top 25) window)))))
         (cmd (with-current-buffer (window-buffer window) (key-binding (vector key))))
         (last-input-event event))
    (should (eq window (posn-window where)))
    (should (integerp (posn-point where)))
    (should (= y (cdr (posn-x-y where))))
    (with-current-buffer (window-buffer window)
      (when (>= y (cdr (window-text-pixel-size window (window-start window) (point-max))))
        (should (= (posn-point where) (point-max)))))
    (should (commandp cmd))
    (call-interactively cmd nil (vector event))
    (redisplay t)))

(defun tf-fw-one ()
  "顯示單一命中，從編輯區準備測試樹的點擊範圍。"
  (tf-fw-submit)
  (tf-fw-reply (list :rows (list (car (tf-fw-rows))) :count 1))
  (tf-fw-key tf-fw-left)
  (tf-fw-key tf-fw-esc)
  (get-buffer-window traceforge-find-window--tree))

(ert-deftest tf-find-window-pixel-below ()
  "下方空白只聚焦樹，不選取或開啟最後一筆。"
  (tf-fw-search
    (let* ((tree (tf-fw-one))
           (y (1- (window-body-height tree t))) (start (window-start tree)))
      (should (> y (* 7 (tf-fw-step-height traceforge-find-window--tree))))
      (dolist (key '(mouse-1 double-mouse-1))
        (tf-fw-pixel key tree y)
        (tf-fw-await-preview)
        (should (eq (selected-window) tree))
        (should (= start (window-start tree)))
        (should-not (tf-fw-hidden-p tf-fw-first))
        (should (string-search tf-fw-main (tf-fw-line)))
        (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))
        (should (= 1 (window-point (traceforge-workbench-editor-window))))))))

(ert-deftest tf-find-window-pixel-right ()
  "最後一筆右側空白仍能單擊預覽、雙擊開啟。"
  (tf-fw-search
    (let* ((tree (tf-fw-one))
           (y (1- (* 7 (tf-fw-step-height traceforge-find-window--tree)))))
      (tf-fw-pixel 'mouse-1 tree y)
      (tf-fw-selected 2)
      (tf-fw-pixel 'double-mouse-1 tree y)
      (should (eq (current-buffer) editor))
      (should (= 2 (line-number-at-pos))))))

(ert-deftest tf-find-window-pixel-partial ()
  "部分可見的命中列在第一擊重畫後，第二擊仍能開啟同一列。"
  (tf-fw-search
    (tf-fw-many)
    (let* ((tree (selected-window)) (height (tf-fw-step-height traceforge-find-window--tree))
           (bottom (window-body-height tree t)) (visible (% bottom height))
           (y (- bottom 1)) (start (window-start))
           (line (- (/ bottom height) 5)))
      (should (> visible 0))
      (should (> line 1))
      (let* ((where (posn-at-x-y 225 (+ y (window-tab-line-height tree) (window-header-line-height tree)) tree))
             (pos (posn-point where)))
        (should (= line (traceforge-text-row-line (get-text-property pos 'traceforge-find-window-data))))
        (should (> (nth 3 (pos-visible-in-window-p pos tree t)) 0)))
      (tf-fw-pixel 'mouse-1 tree y)
      (tf-fw-selected line)
      (should (= start (window-start tree)))
      (tf-fw-pixel 'double-mouse-1 tree y)
      (should (eq editor (current-buffer)))
      (should (= line (line-number-at-pos))))))

(ert-deftest tf-find-window-pixel-other ()
  "兩擊位於不同節點時只選取第二列，不開檔或切換。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-mouse 'mouse-1 (tf-fw-pos tf-fw-first))
    (tf-fw-mouse 'double-mouse-1 (tf-fw-pos tf-fw-double))
    (should (eq (current-buffer) traceforge-find-window--tree))
    (tf-fw-selected 4)
    (tf-fw-mouse 'mouse-1 (tf-fw-pos tf-fw-first))
    (tf-fw-mouse 'double-mouse-1 (tf-fw-pos tf-fw-main))
    (should (string-search tf-fw-main (tf-fw-line)))
    (should-not (tf-fw-hidden-p tf-fw-double))))

(ert-deftest tf-find-window-pixel-replaced ()
  "兩擊間換樹，即使點擊同樣的位置也不跨樹開啟命中。"
  (tf-fw-search
    (tf-fw-show)
    (let ((pos (tf-fw-pos tf-fw-double)))
      (tf-fw-submit)
      (tf-fw-mouse 'mouse-1 pos)
      (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
      (should (= pos (tf-fw-pos tf-fw-double)))
      (tf-fw-mouse 'double-mouse-1 pos)
      (should (eq (current-buffer) traceforge-find-window--tree))
      (tf-fw-selected 4)
      (should (= 1 (window-point (traceforge-workbench-editor-window)))))))

(ert-deftest tf-find-window-pixel-drag ()
  "從下方空白開始拖曳不改變選取。"
  (tf-fw-search
    (let ((tree (tf-fw-one)))
      (tf-fw-pixel 'drag-mouse-1 tree (1- (window-body-height tree t)))
      (should (eq (selected-window) tree))
      (should (string-search tf-fw-main (tf-fw-line)))
      (should-not mark-active))))

(ert-deftest tf-find-window-pixel-blank-first ()
  "空白的第一擊不可讓後來的命中列被當成雙擊而開啟。"
  (tf-fw-search
    (let* ((tree (tf-fw-one))
           (y (1- (* 7 (tf-fw-step-height traceforge-find-window--tree)))))
      (tf-fw-pixel 'mouse-1 tree y)
      (tf-fw-pixel 'mouse-1 tree (1- (window-body-height tree t)))
      (tf-fw-pixel 'double-mouse-1 tree y)
      (should (eq (selected-window) tree))
      (tf-fw-selected 2))))

(ert-deftest tf-find-window-pixel-horizontal ()
  "水平捲動後，即使行首不可見仍可雙擊命中。"
  (tf-fw-search
    (let ((tree (tf-fw-one)))
      (set-window-hscroll tree 12)
      (redisplay t)
      (dolist (key '(mouse-1 double-mouse-1))
        (with-current-buffer traceforge-find-window--tree
          (let* ((start (tf-fw-pos tf-fw-first))
                 (pos (save-excursion (goto-char start) (pos-bol)))
                 (xy (pos-visible-in-window-p pos tree t)))
            (when (eq key 'mouse-1) (should (< (car xy) 0)))
            (tf-fw-pixel key tree (- (+ 10 (cadr xy)) (window-tab-line-height tree)
                                    (window-header-line-height tree))))))
      (should (eq (window-buffer (selected-window)) editor))
      (should (= 2 (with-current-buffer editor (line-number-at-pos)))))))

(ert-deftest tf-find-window-pixel-third ()
  "第三擊沿用雙擊鍵位時不再次切換檔案節點。"
  (tf-fw-search
    (tf-fw-show)
    (dolist (key '(mouse-1 double-mouse-1 double-mouse-1))
      (tf-fw-mouse key (tf-fw-pos tf-fw-main)))
    (should (tf-fw-hidden-p tf-fw-first))
    (should (string-search tf-fw-main (tf-fw-line)))))

(ert-deftest tf-find-window-pixel-branch ()
  "雙擊部分可見的檔案節點只切換該節點，不捲動或開啟其他項目。"
  (tf-fw-search
    (tf-fw-many)
    (let* ((tree (selected-window)) (height (tf-fw-step-height traceforge-find-window--tree))
           (bottom (window-body-height tree t)) (y (1- bottom))
           (before (- (/ bottom height) 6))
           (name "second.txt") (path (expand-file-name name root))
           (rows (cl-loop for i from 1 to before collect
                          (make-traceforge-text-row :file file :line i :text (format "echo row %d" i)
                                    :ranges '((0 . 4))))))
      (should (> before 0))
      (with-temp-file path (insert tf-fw-lines))
      (tf-fw-submit)
      (tf-fw-reply (list :rows (append rows (list (tf-fw-row path 8))) :count (1+ before)))
      (let ((pos (tf-fw-pos name)) (start (window-start tree)))
        (should (> (nth 3 (pos-visible-in-window-p pos tree t)) 0))
        (tf-fw-pixel 'mouse-1 tree y)
        (should (= start (window-start tree)))
        (tf-fw-pixel 'double-mouse-1 tree y)
        (should (eq (selected-window) tree))
        (should (= start (window-start tree)))
        (should (tf-fw-hidden-p tf-fw-short))))))

(defconst tf-fw-run-label "Rerun" "重查按鈕名稱。")
(defconst tf-fw-prev-label "Previous Occurrence" "上一筆按鈕名稱。")
(defconst tf-fw-next-label "Next Occurrence" "下一筆按鈕名稱。")
(defconst tf-fw-expand-label "Expand All" "全部展開按鈕名稱。")
(defconst tf-fw-collapse-label "Collapse All" "全部收合按鈕名稱。")
(defconst tf-fw-run-key "C-<f5>" "只在結果樹及預覽重查的按鍵。")
(defconst tf-fw-zero "0 results" "重查後沒有命中列。")
(defconst tf-fw-group "Unclassified" "收合時選取的分類。")

(defun tf-fw-controls (&optional shortcuts)
  "取得按鈕名稱與命令，停用時命令為 nil。SHORTCUTS 非空時保留提示中的鍵位。"
  (with-current-buffer traceforge-find-window--tree
    (let* ((window (get-buffer-window (current-buffer)))
           (line (format-mode-line header-line-format 'header-line window))
           (pos 0) controls)
      (should (> (window-header-line-height window) 0))
      (while (< pos (length line))
        (let ((label (get-text-property pos 'help-echo line))
              (map (get-text-property pos 'keymap line)))
          (when (functionp label) (setq label (funcall label window line pos)))
          (when label
            (unless shortcuts (setq label (replace-regexp-in-string " (.*)\\'" "" label)))
            (push (cons label (and map (lookup-key map [header-line mouse-1]))) controls)))
        (setq pos (next-single-property-change pos 'help-echo line (length line))))
      (nreverse controls))))

(defun tf-fw-button (label)
  "讀取標示為 LABEL 的按鈕命令，停用時為 nil。"
  (let ((pair (assoc label (tf-fw-controls))))
    (should pair)
    (cdr pair)))

(defun tf-fw-press (label)
  "按下結果工具列中的 LABEL，依使用者操作重畫。"
  (let ((command (tf-fw-button label)))
    (should (commandp command))
    (call-interactively command)
    (redisplay t)))

(defconst tf-fw-buttons
  (list tf-fw-run-label tf-fw-prev-label tf-fw-next-label tf-fw-expand-label tf-fw-collapse-label)
  "工具列由左至右的提示。")

(ert-deftest tf-find-window-tools-order ()
  "五鈕在水平與垂直捲動後固定在同一列，兩端停用對應按鈕。"
  (tf-fw-search
    (tf-fw-many)
    (should (equal tf-fw-buttons (mapcar #'car (tf-fw-controls))))
    (should-not (tf-fw-button tf-fw-prev-label))
    (should (commandp (tf-fw-button tf-fw-next-label)))
    (let ((line (format-mode-line header-line-format))
          (height (window-header-line-height)))
      (funcall mwheel-scroll-up-function 25)
      (set-window-hscroll nil 3)
      (redisplay t)
      (should (> (window-start) 1))
      (should (> (window-hscroll) 0))
      (should (equal tf-fw-buttons (mapcar #'car (tf-fw-controls))))
      (should (equal line (format-mode-line header-line-format)))
      (should (= height (window-header-line-height))))
    (tf-fw-key tf-fw-end)
    (should-not (tf-fw-button tf-fw-next-label))
    (should (commandp (tf-fw-button tf-fw-prev-label)))))

(defun tf-fw-jump (label line col)
  "按 LABEL 跳轉後，編輯區、選取及預覽必須指向 LINE，游標欄為 COL。"
  (tf-fw-press label)
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (should (= (line-number-at-pos) line))
  (should (= (current-column) col))
  (should-not mark-active)
  (tf-fw-selected line)
  (with-current-buffer traceforge-find-window--tree
    (should (pos-visible-in-window-p (overlay-start hl-line-overlay) (get-buffer-window (current-buffer))))))

(ert-deftest tf-find-window-tools-navigate ()
  "從不同層級找最近命中，跳到編輯區且可繼續跳轉。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-home)
    (should-not (tf-fw-button tf-fw-prev-label))
    (tf-fw-jump tf-fw-next-label 2 0)
    (push-mark 1 t t)
    (tf-fw-jump tf-fw-next-label 4 5)
    (tf-fw-jump tf-fw-prev-label 2 0)
    (tf-fw-key)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (tf-fw-key tf-fw-left)
    (should (string-search (directory-file-name root) (tf-fw-line)))
    (tf-fw-jump tf-fw-next-label 2 0)
    (tf-fw-key)
    (tf-fw-key tf-fw-end)
    (tf-fw-jump tf-fw-prev-label 6 0)
    (tf-fw-jump tf-fw-next-label 8 0)
    (should-not (tf-fw-button tf-fw-next-label))))

(ert-deftest tf-find-window-tools-away ()
  "焦點在編輯區時從已捲離的樹選取前進，目標必須回到可見範圍。"
  (tf-fw-search
    (tf-fw-many)
    (tf-fw-away)
    (tf-fw-key tf-fw-esc)
    (should (eq editor (current-buffer)))
    (tf-fw-jump tf-fw-next-label 18 0)))

(ert-deftest tf-find-window-tools-stale ()
  "已變更的命中無法跳轉，仍選取該列並可再前進。"
  (tf-fw-search
    (tf-fw-show)
    (unwind-protect
        (progn
          (with-current-buffer editor
            (goto-char (tf-fw-pos tf-fw-double))
            (insert "changed "))
          (should-error (tf-fw-press tf-fw-next-label) :type 'user-error)
          (tf-fw-selected 4)
          (tf-fw-jump tf-fw-next-label 6 0))
      (with-current-buffer editor (set-buffer-modified-p nil)))))

(defun tf-fw-chosen-text ()
  "即使樹已失焦也從實際選取底色讀出文字。"
  (with-current-buffer traceforge-find-window--tree
    (save-excursion
      (goto-char (overlay-start hl-line-overlay))
      (tf-fw-line))))

(ert-deftest tf-find-window-tools-fold ()
  "收合和展開保留任一焦點，保留根節點展開，選取與預覽同步。"
  (tf-fw-search
    (tf-fw-show)
    (dolist (buffer (list traceforge-find-window--tree traceforge-find-window--preview editor))
      (select-window (get-buffer-window traceforge-find-window--tree))
      (tf-fw-key tf-fw-end)
      (select-window (get-buffer-window buffer))
      (tf-fw-press tf-fw-expand-label)
      (should (eq buffer (current-buffer)))
      (tf-fw-selected 8)
      (tf-fw-press tf-fw-collapse-label)
      (should (eq buffer (current-buffer)))
      (should (string-search tf-fw-group (tf-fw-chosen-text)))
      (tf-fw-await-preview)
      (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))
      (with-current-buffer traceforge-find-window--tree
        (should-not (tf-fw-hidden-p tf-fw-title))
        (should-not (tf-fw-hidden-p tf-fw-group))
        (should (tf-fw-hidden-p tf-fw-main)))
      (tf-fw-press tf-fw-expand-label)
      (should (eq buffer (current-buffer)))
      (should (string-search tf-fw-group (tf-fw-chosen-text)))
      (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview)))
      (with-current-buffer traceforge-find-window--tree (should-not (tf-fw-hidden-p tf-fw-short))))))

(ert-deftest tf-find-window-tools-cross-file ()
  "跨檔前進與後退只展開目標路徑，其他已收合的檔案保持不動。"
  (tf-fw-search
    (let* ((next (expand-file-name "next.txt" root)) (other (expand-file-name "last.txt" root)))
      (dolist (path (list next other)) (with-temp-file path (insert tf-fw-lines)))
      (unwind-protect
          (progn
            (tf-fw-submit)
            (tf-fw-reply (list :rows (list (tf-fw-row file 2) (tf-fw-row next 4) (tf-fw-row other 8))
                               :count 4))
            (tf-fw-press tf-fw-collapse-label)
            (tf-fw-jump tf-fw-next-label 2 0)
            (should (eq editor (current-buffer)))
            (with-current-buffer traceforge-find-window--tree
              (should-not (tf-fw-hidden-p tf-fw-first))
              (should (tf-fw-hidden-p tf-fw-double))
              (should (tf-fw-hidden-p tf-fw-short)))
            (tf-fw-jump tf-fw-next-label 4 5)
            (should (file-equal-p next buffer-file-name))
            (with-current-buffer traceforge-find-window--tree
              (should-not (tf-fw-hidden-p tf-fw-double))
              (should (tf-fw-hidden-p tf-fw-short)))
            (tf-fw-jump tf-fw-prev-label 2 0)
            (should (eq editor (current-buffer))))
        (when-let* ((extra (find-buffer-visiting next))) (kill-buffer extra))))))

(ert-deftest tf-find-window-tools-global-key ()
  "全域動作已使用 Ctrl+F5 時，優先執行全域動作。"
  (tf-fw-search
    (traceforge-actions-register "GlobalRerun" (lambda () (interactive) (push t tf-fw-calls))
                  (list :keys (list tf-fw-run-key)))
    (tf-fw-show)
    (let ((old tf-fw-job))
      (tf-fw-key tf-fw-run-key)
      (should (eq tf-fw-job old))
      (should (equal '(t) tf-fw-calls))
      (tf-fw-press tf-fw-run-label)
      (should-not (eq tf-fw-job old)))))

(ert-deftest tf-find-window-tools-rerun ()
  "按鈕沿用原始目錄、篩選及範圍，完成前保留舊畫面。"
  (tf-fw-search
    (let* ((request (tf-fw-request)) (mask "*.txt"))
      (setf (traceforge-text-request-mask request) (copy-sequence mask)
            (traceforge-text-request-case-sensitive request) t (traceforge-text-request-regexp request) t
            (traceforge-text-request-top-only request) t (traceforge-text-request-word request) t)
      (traceforge-find-window-search request 'directory)
      (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
      (tf-fw-key tf-fw-down)
      (tf-fw-selected 4)
      (let ((old tf-fw-job) (tree traceforge-find-window--tree))
        (aset (traceforge-text-request-query request) 0 ?X)
        (aset (traceforge-text-request-directory request) 0 ?X)
        (aset (traceforge-text-request-mask request) 0 ?X)
        (tf-fw-press tf-fw-run-label)
        (should-not (eq old tf-fw-job))
        (should-not (eq (car old) (car tf-fw-job)))
        (should (equal (car old) (car tf-fw-job)))
        (should (eq tree traceforge-find-window--tree))
        (tf-fw-selected 4)
        (tf-fw-reply (list :rows (last (tf-fw-rows)) :count 1))
        (should-not (buffer-live-p tree))
        (should (eq (current-buffer) traceforge-find-window--tree))
        (should-not (string-search "in Project" (tf-fw-text traceforge-find-window--tree)))
        (should-not (string-search tf-fw-first (tf-fw-text traceforge-find-window--tree)))
        (tf-fw-selected 8)))))

(ert-deftest tf-find-window-tools-shortcut ()
  "Ctrl+F5 只在樹與預覽重查，連按只接受最後一筆回覆。"
  (tf-fw-search
    (let ((editor-key (key-binding (kbd tf-fw-run-key))))
      (tf-fw-show)
      (let ((first tf-fw-job))
        (tf-fw-key tf-fw-run-key)
        (should-not (eq first tf-fw-job))
        (let ((old tf-fw-job))
          (select-window (get-buffer-window traceforge-find-window--preview))
          (tf-fw-key tf-fw-run-key)
          (should (equal tf-fw-stopped (list old)))
          (should (equal (car first) (car tf-fw-job)))
          (tf-fw-reply (list :rows (last (tf-fw-rows)) :count 1))
          (tf-fw-reply (list :rows (tf-fw-rows) :count 5) old)
          (tf-fw-selected 8)))
      (tf-fw-key tf-fw-esc)
      (should (eq editor (current-buffer)))
      (should (eq editor-key (key-binding (kbd tf-fw-run-key)))))))

(ert-deftest tf-find-window-tools-zero ()
  "確認零命中後移除舊列，保留查詢供再次重查。"
  (tf-fw-search
    (tf-fw-show)
    (let ((old tf-fw-job))
      (tf-fw-press tf-fw-run-label)
      (tf-fw-reply '(:count 0))
      (let ((contents (tf-fw-text traceforge-find-window--tree)))
        (should (string-search tf-fw-title contents))
        (should (string-search "Found occurrences in Project" (tf-fw-line)))
        (should (string-search tf-fw-zero (tf-fw-line)))
        (should-not (text-property-not-all (pos-bol) (pos-eol) 'traceforge-find-window-arrow nil))
        (should-not (string-search tf-fw-group contents))
        (should-not (string-search tf-fw-first contents))
        (should (string-search tf-fw-empty (tf-fw-text traceforge-find-window--preview))))
      (dolist (label (list tf-fw-prev-label tf-fw-next-label tf-fw-expand-label tf-fw-collapse-label))
        (should-not (tf-fw-button label)))
      (tf-fw-key tf-fw-right)
      (tf-fw-key tf-fw-enter)
      (should (string-search tf-fw-zero (tf-fw-line)))
      (tf-fw-press tf-fw-run-label)
      (should (equal (car old) (car tf-fw-job)))
      (tf-fw-reply (list :rows (tf-fw-rows) :count 5))
      (tf-fw-selected 2))))

(ert-deftest tf-find-window-tools-failure ()
  "無有效列且有錯、略過或截斷時保留既有結果，部分命中則使用新內容。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tree traceforge-find-window--tree))
      (dolist (reason '((:problem failed :message "failed") (:skipped 1) (:truncated t)))
        (tf-fw-press tf-fw-run-label)
        (should-not (string-empty-p (tf-fw-log-reply reason)))
        (should (eq traceforge-find-window--tree tree))
        (tf-fw-selected 2))
      (tf-fw-press tf-fw-run-label)
      (tf-fw-reply (list :problem 'failed :message "failed" :rows (last (tf-fw-rows)) :count 1))
      (should-not (buffer-live-p tree))
      (should (string-search tf-fw-partial (tf-fw-text traceforge-find-window--tree)))
      (tf-fw-selected 8))))

(ert-deftest tf-find-window-tools-new-empty ()
  "一般新查詢零筆仍保留分頁，不能套用重查的零筆更新規則。"
  (tf-fw-search
    (tf-fw-show)
    (let ((old traceforge-find-window--tree))
      (tf-fw-submit tf-fw-other)
      (tf-fw-reply '(:count 0))
      (should (eq old traceforge-find-window--tree))
      (tf-fw-selected 2))))

(ert-deftest tf-find-window-tools-cancel ()
  "新查詢與重查互相取代時，只有最後的回覆有效。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-submit tf-fw-other)
    (let ((other tf-fw-job))
      (tf-fw-press tf-fw-run-label)
      (should (equal tf-fw-stopped (list other)))
      (should (equal tf-fw-word (traceforge-text-request-query (car tf-fw-job))))
      (tf-fw-reply (list :rows (last (tf-fw-rows)) :count 1) other)
      (tf-fw-selected 2)
      (let ((rerun tf-fw-job))
        (tf-fw-submit tf-fw-other)
        (should (equal tf-fw-stopped (list rerun other)))
        (tf-fw-reply (list :rows (list (car (tf-fw-rows))) :count 1))
        (tf-fw-reply '(:count 0) rerun)
        (tf-fw-selected 2)
        (should (string-search tf-fw-other (format-mode-line tab-line-format)))))))

(ert-deftest tf-find-window-tools-start-failure ()
  "重查啟動失敗不取消前次工作或替換原樹。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tree traceforge-find-window--tree))
      (tf-fw-submit tf-fw-other)
      (cl-letf (((symbol-function 'traceforge-text-search-start) (lambda (&rest _) (user-error "啟動失敗"))))
        (should-error (tf-fw-press tf-fw-run-label) :type 'user-error))
      (should-not tf-fw-stopped)
      (should (eq tree traceforge-find-window--tree))
      (tf-fw-reply (list :rows (list (car (tf-fw-rows))) :count 1))
      (should-not (buffer-live-p tree))
      (should (string-search tf-fw-other (format-mode-line tab-line-format))))))

(defun tf-fw-defer (data)
  "切到另一個視窗後交付 DATA，必須提示就緒且保持原樹。"
  (let ((home (selected-frame)) (other (make-frame '((width . 40) (height . 12))))
        (old traceforge-find-window--tree))
    (unwind-protect
        (progn
          (select-frame other)
          (should (string-search "就緒" (tf-fw-log-reply data)))
          (should (eq old traceforge-find-window--tree)))
      (select-frame home)
      (delete-frame other))))

(ert-deftest tf-find-window-tools-pending ()
  "重查依照顯示中的分頁，捨棄待開結果，重查零筆也會等候開啟。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-submit tf-fw-other)
    (tf-fw-defer (list :rows (last (tf-fw-rows)) :count 1))
    (tf-fw-press tf-fw-run-label)
    (should (equal tf-fw-word (traceforge-text-request-query (car tf-fw-job))))
    (tf-fw-key)
    (should-not (get-buffer-window traceforge-find-window--tree))
    (tf-fw-key)
    (tf-fw-selected 2)
    (tf-fw-defer '(:count 0))
    (tf-fw-key)
    (should (string-search tf-fw-zero (tf-fw-line)))
    (should (string-search tf-fw-title (tf-fw-text traceforge-find-window--tree)))))

(ert-deftest tf-find-window-tools-live ()
  "使用原生 rg 重查已變更的磁碟內容。"
  (tf-fw
    (tf-fw-fill)
    (traceforge-find-window-mode 1)
    (tf-fw-submit)
    (tf-fw-wait (lambda () (buffer-live-p traceforge-find-window--tree)))
    (let ((old traceforge-find-window--tree))
      (with-current-buffer editor
        (goto-char (point-min))
        (erase-buffer)
        (insert tf-fw-short)
        (let ((make-backup-files nil)) (save-buffer)))
      (tf-fw-press tf-fw-run-label)
      (tf-fw-wait (lambda () (not (eq old traceforge-find-window--tree))))
      (should-not (string-search tf-fw-first (tf-fw-text traceforge-find-window--tree)))
      (should (string-search tf-fw-short (tf-fw-line)))
      (tf-fw-selected 1))))

(defun tf-fw-disabled (labels)
  "檢查 LABELS 不可操作，工具列也不將按鍵交給原生視窗切換。"
  (should (eq (selected-window) (traceforge-workbench-editor-window)))
  (dolist (label labels) (should-not (tf-fw-button label)))
  (with-current-buffer traceforge-find-window--tree
    (should (eq #'ignore (key-binding [header-line down-mouse-1])))
    (should (eq #'ignore (key-binding [header-line mouse-1])))))

(ert-deftest tf-find-window-tools-disabled ()
  "首末筆與零筆的停用按鈕不搶編輯區焦點。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-esc)
    (tf-fw-disabled (list tf-fw-prev-label))
    (tf-fw-key)
    (tf-fw-key tf-fw-end)
    (tf-fw-key tf-fw-enter)
    (tf-fw-disabled (list tf-fw-next-label))
    (tf-fw-press tf-fw-run-label)
    (tf-fw-reply '(:count 0))
    (tf-fw-key tf-fw-esc)
    (tf-fw-disabled (cdr tf-fw-buttons))))

(ert-deftest tf-find-window-tools-closed ()
  "工具窗關閉後不讓舊的五個按鈕誤操作編輯區或啟動搜尋。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-down)
    (let ((buttons (tf-fw-controls)) (old tf-fw-job))
      (traceforge-find-window-close)
      (let ((content (buffer-string)) (at (point)) (focus (selected-window)))
        (dolist (pair buttons)
          (should (commandp (cdr pair)))
          (call-interactively (cdr pair))
          (should (eq old tf-fw-job))
          (should (eq focus (selected-window)))
          (should (eq editor (current-buffer)))
          (should (equal content (buffer-string)))
          (should (= at (point)))
          (tf-fw-absent))))))

(defconst tf-fw-prev-id "PreviousOccurence" "前一筆的原廠動作識別碼。")
(defconst tf-fw-next-id "NextOccurence" "下一筆的原廠動作識別碼。")
(defconst tf-fw-prev-key "C-M-<up>" "前一筆的全域快捷鍵。")
(defconst tf-fw-next-key "C-M-<down>" "下一筆的全域快捷鍵。")
(defconst tf-fw-prev-tip "Previous Occurrence (Ctrl+Alt+Up)" "上一筆預設提示。")
(defconst tf-fw-next-tip "Next Occurrence (Ctrl+Alt+Down)" "下一筆預設提示。")
(defconst tf-fw-jump-chord "C-k C-p" "改綁上一筆的連續鍵。")
(defconst tf-fw-jump-tip "Previous Occurrence (Ctrl+K, Ctrl+P)" "改綁上一筆的提示。")

(defun tf-fw-check-jump (key line)
  "按 KEY 跳至 LINE，核對編輯區、樹的選取及預覽。"
  (tf-fw-key key)
  (should (eq (traceforge-workbench-editor-window) (selected-window)))
  (should (= line (line-number-at-pos)))
  (tf-fw-selected line))

(ert-deftest tf-find-window-occ-register ()
  "兩個預設跳轉動作在工具尚未開啟時已登記，停用後完整撤回。"
  (tf-fw
    (let ((catalog (traceforge-actions-catalog)) (old (key-binding (kbd tf-fw-prev-key))))
      (traceforge-find-window-mode 1)
      (dolist (pair (list (cons tf-fw-prev-id tf-fw-prev-key) (cons tf-fw-next-id tf-fw-next-key)))
        (should (eq 'global (cdr (assoc (car pair) (traceforge-actions-catalog)))))
        (should (equal (list (cdr pair)) (traceforge-actions-keys (car pair)))))
      (tf-fw-absent)
      (let ((commands (mapcar (lambda (key) (key-binding (kbd key))) (list tf-fw-next-key tf-fw-prev-key))))
        (traceforge-find-window-mode -1)
        (should (equal catalog (traceforge-actions-catalog)))
        (should (eq old (key-binding (kbd tf-fw-prev-key))))
        (dolist (cmd commands) (call-interactively cmd))
        (should (eq (current-buffer) editor))
        (tf-fw-absent)))))

(defun tf-fw-check-conflict (id key)
  "以 ID 或 KEY 製造占用，確保原有動作、鍵位、工具不受影響。"
  (tf-fw
    (traceforge-actions-register id #'ignore (list :keys (list key)))
    (let ((catalog (traceforge-actions-catalog)) (hook (copy-sequence traceforge-workbench-stop-hook)))
      (should-error (traceforge-find-window-mode 1) :type 'user-error)
      (should-not traceforge-find-window-mode)
      (should (equal catalog (traceforge-actions-catalog)))
      (should (eq #'ignore (key-binding (kbd key))))
      (should (equal hook traceforge-workbench-stop-hook))
      (tf-fw-absent))))

(ert-deftest tf-find-window-occ-prev-conflict ()
  "上一筆的識別碼或按鍵已占用都不得留下部分登記。"
  (tf-fw-check-conflict tf-fw-prev-id tf-fw-jump-chord)
  (tf-fw-check-conflict "OtherPrevious" tf-fw-prev-key))

(ert-deftest tf-find-window-occ-next-conflict ()
  "下一筆的識別碼或按鍵已占用都不得留下部分登記。"
  (tf-fw-check-conflict tf-fw-next-id tf-fw-jump-chord)
  (tf-fw-check-conflict "OtherNext" tf-fw-next-key))

(ert-deftest tf-find-window-occ-focus ()
  "樹、編輯區、Project 及預覽都以樹的選取為準，成功後聚焦編輯區。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-check-jump tf-fw-next-key 4)
    (should (= 5 (current-column)))
    (goto-char (point-min))
    (tf-fw-check-jump tf-fw-next-key 6)
    (tf-fw-key "M-1")
    (should (derived-mode-p 'traceforge-workbench-project-mode))
    (tf-fw-check-jump tf-fw-prev-key 4)
    (select-window (get-buffer-window traceforge-find-window--preview))
    (tf-fw-check-jump tf-fw-prev-key 2)))

(defun tf-fw-stay (key)
  "按 KEY 後焦點與游標不動，原選取也不變。"
  (let ((window (selected-window)) (pos (point))
        (choice (and traceforge-find-window--tree (buffer-local-value 'traceforge-find-window--choice traceforge-find-window--tree))))
    (tf-fw-key key)
    (should (eq window (selected-window)))
    (should (= pos (point)))
    (should (equal choice (and traceforge-find-window--tree (buffer-local-value 'traceforge-find-window--choice traceforge-find-window--tree))))))

(ert-deftest tf-find-window-occ-delegate ()
  "全域動作先詢問回呼。按鈕只操作 Find，回呼拒絕時仍可跳轉。"
  (tf-fw-search
    (tf-fw-show)
    (let* (directions
           (traceforge-find-window-occurrence-function
            (lambda (direction) (push direction directions) 'handled)))
      (tf-fw-stay tf-fw-next-key)
      (tf-fw-press tf-fw-next-label)
      (tf-fw-selected 4)
      (traceforge-actions-copy tf-fw-profile)
      (traceforge-actions-bind tf-fw-prev-id (list tf-fw-jump-chord))
      (tf-fw-stay tf-fw-jump-chord)
      (tf-fw-press tf-fw-prev-label)
      (tf-fw-selected 2)
      (should (equal directions '(-1 1)))
      (setq traceforge-find-window-occurrence-function
            (lambda (direction) (push direction directions) nil))
      (tf-fw-check-jump tf-fw-next-key 4)
      (should (equal directions '(1 -1 1))))))

(ert-deftest tf-find-window-occ-delegate-error ()
  "其他窗格回報邊界時不能改跳 Find，停用後舊命令也不可再詢問。"
  (tf-fw-search
    (tf-fw-show)
    (let ((traceforge-find-window-occurrence-function (lambda (_) (user-error "已是最後一筆")))
          (cmd (key-binding (kbd tf-fw-next-key))))
      (should (equal "已是最後一筆"
                     (error-message-string (should-error (traceforge-actions-execute tf-fw-next-id)
                                                         :type 'user-error))))
      (tf-fw-selected 2)
      (traceforge-find-window-mode -1)
      (call-interactively cmd))))

(ert-deftest tf-find-window-occ-edge ()
  "首尾不循環，邊界不轉移焦點。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-stay tf-fw-prev-key)
    (tf-fw-key tf-fw-end)
    (tf-fw-stay tf-fw-next-key)
    (tf-fw-key tf-fw-esc)
    (tf-fw-stay tf-fw-next-key)))

(ert-deftest tf-find-window-occ-hidden ()
  "隱藏後持續前進不重開工具窗，重開後選取列可見，預覽到達該列。"
  (tf-fw-search
    (tf-fw-many)
    (tf-fw-key)
    (dotimes (i 29)
      (tf-fw-key tf-fw-next-key)
      (should-not (get-buffer-window traceforge-find-window--tree))
      (should (eq editor (current-buffer)))
      (should (= (line-number-at-pos) (+ i 2))))
    (tf-fw-key tf-fw-prev-key)
    (should (= 29 (line-number-at-pos)))
    (should-not (get-buffer-window traceforge-find-window--tree))
    (tf-fw-key)
    (tf-fw-selected 29)
    (should (eq (current-buffer) traceforge-find-window--tree))
    (should (pos-visible-in-window-p traceforge-find-window--choice))
    (should (= traceforge-find-window--choice (point)))
    (let ((window (get-buffer-window traceforge-find-window--preview)))
      (should (pos-visible-in-window-p (window-point window) window)))))

(ert-deftest tf-find-window-occ-stale ()
  "核對失敗保留編輯區焦點和游標，樹仍更新，按鍵可繼續前往下一筆。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-key tf-fw-esc)
    (unwind-protect
        (progn
          (goto-char (tf-fw-pos tf-fw-double))
          (insert "changed ")
          (let ((pos (point)))
            (should-error (tf-fw-key tf-fw-next-key) :type 'user-error)
            (should (eq (selected-window) (traceforge-workbench-editor-window)))
            (should (= pos (point))))
          (tf-fw-selected 4)
          (tf-fw-check-jump tf-fw-next-key 6))
      (with-current-buffer editor (set-buffer-modified-p nil)))))

(ert-deftest tf-find-window-occ-empty ()
  "空白頁、零筆結果或關閉結果後都不能跳轉。"
  (tf-fw-search
    (tf-fw-key)
    (tf-fw-stay tf-fw-next-key)
    (tf-fw-stay tf-fw-prev-key)
    (traceforge-find-window-close)
    (tf-fw-show)
    (tf-fw-press tf-fw-run-label)
    (tf-fw-reply '(:count 0))
    (tf-fw-stay tf-fw-next-key)
    (tf-fw-stay tf-fw-prev-key)
    (traceforge-find-window-close)
    (tf-fw-stay tf-fw-next-key)
    (tf-fw-stay tf-fw-prev-key)
    (tf-fw-absent)))

(ert-deftest tf-find-window-occ-pending ()
  "有待開啟的結果時仍巡覽目前的樹，切換至 Find 時才顯示新樹。"
  (tf-fw-search
    (tf-fw-show)
    (tf-fw-submit tf-fw-other)
    (tf-fw-defer (list :rows (last (tf-fw-rows)) :count 1))
    (tf-fw-check-jump tf-fw-next-key 4)
    (tf-fw-key)
    (tf-fw-selected 8)))

(ert-deftest tf-find-window-occ-keys ()
  "按鈕提示反映目前第一組鍵位，改鍵和解除不必先移動選取。"
  (tf-fw-search
    (tf-fw-show)
    (let ((base (traceforge-actions-current)))
      (should (assoc tf-fw-prev-tip (tf-fw-controls t)))
      (should (assoc tf-fw-next-tip (tf-fw-controls t)))
      (traceforge-actions-copy tf-fw-profile)
      (traceforge-actions-bind tf-fw-prev-id (list tf-fw-jump-chord "<f8>"))
      (traceforge-actions-bind tf-fw-next-id nil)
      (should (assoc tf-fw-jump-tip (tf-fw-controls t)))
      (should (assoc tf-fw-next-label (tf-fw-controls t)))
      (should (eq #'ignore (key-binding (kbd tf-fw-next-key))))
      (should (eq #'ignore (key-binding (kbd tf-fw-prev-key))))
      (tf-fw-press tf-fw-next-label)
      (tf-fw-selected 4)
      (tf-fw-check-jump tf-fw-jump-chord 2)
      (traceforge-actions-select base)
      (should (assoc tf-fw-prev-tip (tf-fw-controls t)))
      (should (assoc tf-fw-next-tip (tf-fw-controls t)))
      (tf-fw-check-jump tf-fw-next-key 4))))

(defconst tf-fw-ex-title "Usages of 'echo'" "外部結果的標題。")
(defconst tf-fw-ex-scope "Project Files" "外部搜尋範圍。")
(defconst tf-fw-ex-note "原文超過限制" "只有位置可用的原因。")
(defconst tf-fw-ex-empty "No usages found in Project Files" "外部查詢的空結果提示。")
(defvar tf-fw-ex-calls nil "外部來源的開啟、重查與取消紀錄。")

(defun tf-fw-ex-begin (&optional no-rerun)
  "取得一次外部工作的識別，NO-RERUN 表示不支援重查。"
  (traceforge-find-window-begin
   (make-traceforge-find-source
    :title tf-fw-ex-title :scope tf-fw-ex-scope
    :visit (lambda (row) (push (traceforge-find-row-position row) tf-fw-ex-calls))
    :rerun (unless no-rerun (lambda () (push 'rerun tf-fw-ex-calls))))
   (lambda () (push 'cancel tf-fw-ex-calls))))

(defun tf-fw-ex-rows ()
  "同一行兩處不同命中和一處無法預覽的命中。"
  (let ((path (expand-file-name tf-fw-main (traceforge-workbench-root))))
    (list (make-traceforge-find-row :file path :line 4 :column 6 :text tf-fw-double
                                    :ranges '((5 . 9)) :position 'a)
          (make-traceforge-find-row :file path :line 4 :column 12 :text tf-fw-double
                                    :ranges '((11 . 15)) :position 'b)
          (make-traceforge-find-row :file path :line 9 :column 8 :position 'c :reason tf-fw-ex-note))))

(defun tf-fw-ex-wait ()
  "等待分批建樹結束。"
  (let ((end (+ (float-time) 5)))
    (while (and (traceforge-find-window-external-p) (< (float-time) end)) (sleep-for 0.01))
    (should-not (traceforge-find-window-external-p))
    ;; 計時器會還原目前緩衝區，下一個命令依實際選取窗格查鍵。
    (set-buffer (window-buffer (selected-window)))
    (redisplay t)))

(defun tf-fw-ex-show (&optional no-rerun)
  "顯示三筆外部結果，依 NO-RERUN 決定是否支援重查。"
  (let ((job (tf-fw-ex-begin no-rerun)))
    (traceforge-find-window-deliver job (list :rows (tf-fw-ex-rows)))
    (should (traceforge-find-window-external-p))
    (tf-fw-ex-wait)))

(ert-deftest tf-find-window-external-tree ()
  "兩處用法分列，預覽未儲存的上下文，工具列及開啟按鍵都交給來源。"
  (tf-fw-search
    (let ((tf-fw-ex-calls nil) (changed "未儲存 👋"))
      (unwind-protect
          (progn
            (save-excursion (goto-char (point-max)) (insert changed))
            (tf-fw-ex-show)
            (should (eq (current-buffer) traceforge-find-window--tree))
            (should (string-search (concat tf-fw-ex-title " in " tf-fw-ex-scope) (buffer-string)))
            (should (string-search "3 results" (buffer-string)))
            (should (string-search changed (tf-fw-text traceforge-find-window--preview)))
            (tf-fw-key tf-fw-enter)
            (tf-fw-key tf-fw-next-key)
            (tf-fw-key tf-fw-prev-key)
            (tf-fw-key tf-fw-down)
            (tf-fw-key "<f4>")
            (tf-fw-key tf-fw-down)
            (sleep-for tf-fw-delay)
            (should (string-search "9:8" (tf-fw-line)))
            (should (string-search tf-fw-ex-note (tf-fw-line)))
            (should (string-search tf-fw-ex-note (tf-fw-text traceforge-find-window--preview)))
            (tf-fw-key tf-fw-enter)
            (should (equal tf-fw-ex-calls '(c b a b a)))
            (tf-fw-press tf-fw-run-label)
            (select-window (get-buffer-window traceforge-find-window--preview))
            (tf-fw-key tf-fw-run-key)
            (should (equal tf-fw-ex-calls '(rerun rerun c b a b a)))
            (should-not tf-fw-job))
        (with-current-buffer editor (set-buffer-modified-p nil))))))

(ert-deftest tf-find-window-external-unavailable ()
  "沒有重查函式時不執行文字查詢，無效參數不取代進行中的工作。"
  (tf-fw-search
    (let ((tf-fw-ex-calls nil))
      (should (= traceforge-find-window-limit 10000))
      (should (= traceforge-find-window-byte-limit (* 16 1024 1024)))
      (tf-fw-ex-show t)
      (should-not (tf-fw-button tf-fw-run-label))
      (tf-fw-key tf-fw-run-key)
      (should-not tf-fw-job)
      (tf-fw-submit)
      (should-error (traceforge-find-window-begin nil #'ignore) :type 'user-error)
      (should-error (traceforge-find-window-begin (make-traceforge-find-source :title "多\n行") #'ignore)
                    :type 'user-error)
      (should-not tf-fw-stopped)
      (traceforge-find-window-clear-external)
      (should-not traceforge-find-window--tree)
      (should-not tf-fw-stopped)
      (tf-fw-reply (list :rows (tf-fw-rows)))
      (tf-fw-selected 2)
      (traceforge-find-window-clear-external)
      (tf-fw-selected 2)
      (should-not tf-fw-ex-calls))))

(ert-deftest tf-find-window-external-latest ()
  "兩種來源共用工作識別，遲到和重複交付都不應改變新結果。"
  (tf-fw-search
    (let ((tf-fw-ex-calls nil))
      (tf-fw-submit)
      (let ((old tf-fw-job) (work (tf-fw-ex-begin)) (data (list :rows (tf-fw-ex-rows))))
        (should (equal tf-fw-stopped (list old)))
        (tf-fw-reply (list :rows (tf-fw-rows)) old)
        (tf-fw-absent)
        (tf-fw-submit)
        (should (equal tf-fw-ex-calls '(cancel)))
        (traceforge-find-window-deliver work data)
        (tf-fw-reply (list :rows (tf-fw-rows)))
        (tf-fw-selected 2)
        (setq work (tf-fw-ex-begin))
        (traceforge-find-window-deliver work data)
        (traceforge-find-window-deliver work '(:rerun t))
        (tf-fw-ex-wait)
        (should (string-search "3 results" (buffer-string)))
        (traceforge-find-window-deliver work '(:rerun t))
        (should (string-search "3 results" (buffer-string)))
        (should (equal tf-fw-ex-calls '(cancel)))))))

(ert-deftest tf-find-window-external-empty ()
  "空結果、重查和不完整的回覆各自處理，沒有假零筆。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tree (current-buffer)) (tf-fw-ex-calls nil))
      (dolist (data (list (list :empty tf-fw-ex-empty) '(:rerun t :truncated t)
                          '(:skipped 2 :rerun t) '(:problem t :message "錯誤" :rerun t)))
        (traceforge-find-window-deliver (tf-fw-ex-begin) data)
        (tf-fw-ex-wait)
        (should (eq tree traceforge-find-window--tree)))
      (traceforge-find-window-deliver (tf-fw-ex-begin) (list :rows (tf-fw-ex-rows) :truncated t))
      (tf-fw-ex-wait)
      (should (string-search "3+" (buffer-string)))
      (should (string-search tf-fw-partial (buffer-string)))
      (traceforge-find-window-deliver (tf-fw-ex-begin) '(:rerun t))
      (tf-fw-ex-wait)
      (should (string-search tf-fw-zero (tf-fw-line)))
      (should (tf-fw-button tf-fw-run-label))
      (should-not tf-fw-ex-calls))))

(ert-deftest tf-find-window-external-cancel ()
  "未交付或建樹時取消，舊樹可用，工作只取消一次，關閉後無回覆。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tree (current-buffer)) (tf-fw-ex-calls nil) (before (buffer-list))
          (data (list :rows (make-list 2000 (car (tf-fw-ex-rows))))))
      (tf-fw-ex-begin)
      (traceforge-find-window-deliver (tf-fw-ex-begin) data)
      (should (equal tf-fw-ex-calls '(cancel)))
      (traceforge-find-window-cancel-external)
      (traceforge-find-window-cancel-external)
      (should (equal tf-fw-ex-calls '(cancel cancel)))
      (should (eq tree traceforge-find-window--tree))
      (let ((work (tf-fw-ex-begin)))
        (traceforge-find-window-deliver work data)
        (traceforge-find-window-close)
        (traceforge-find-window-deliver work data)
        (tf-fw-ex-wait)
        (should (equal tf-fw-ex-calls '(cancel cancel cancel)))
        (tf-fw-absent)
        (should-not (seq-find (lambda (buf) (and (not (memq buf before))
                                                 (string-prefix-p " *TraceForge Find" (buffer-name buf))))
                              (buffer-list)))))))

(ert-deftest tf-find-window-external-focus ()
  "編輯區在分批處理中移動游標，結果不搶焦點，延後的結果可開啟和清除。"
  (tf-fw-search
    (let ((tf-fw-ex-calls nil))
      (traceforge-find-window-deliver (tf-fw-ex-begin) (list :rows (tf-fw-ex-rows)))
      (forward-char 1)
      (tf-fw-ex-wait)
      (should (eq editor (current-buffer)))
      (should (= 2 (point)))
      (should (get-buffer-window traceforge-find-window--tree))
      (tf-fw-show)
      (let ((tree (current-buffer)) (home (selected-frame)) (other (make-frame '((width . 40) (height . 12)))))
        (unwind-protect
            (progn
              (select-frame other)
              (tf-fw-ex-show)
              (should (eq tree traceforge-find-window--tree))
              (traceforge-find-window-clear-external)
              (should-not traceforge-find-window--pending)
              (tf-fw-ex-show)
              (should (eq tree traceforge-find-window--tree)))
          (select-frame home)
          (delete-frame other))
        (tf-fw-key)
        (should-not (buffer-live-p tree))
        (should (string-search "3 results" (buffer-string)))
        (should-not tf-fw-ex-calls)))))

(ert-deftest tf-find-window-external-error ()
  "外部結果無法顯示時保留舊頁，關閉與停用後不能再交付。"
  (tf-fw-search
    (tf-fw-show)
    (let ((tf-fw-ex-calls nil) (tree (current-buffer)))
      (cl-letf (((symbol-function 'traceforge-workbench-show-bottom)
                 (lambda (&rest _) (user-error "測試顯示失敗"))))
        (tf-fw-ex-show))
      (should (eq tree traceforge-find-window--tree))
      (tf-fw-selected 2)
      (let ((work (tf-fw-ex-begin)))
        (traceforge-find-window-mode -1)
        (should (eq 'cancel (car tf-fw-ex-calls)))
        (traceforge-find-window-deliver work (list :rows (tf-fw-ex-rows)))
        (should-error (tf-fw-ex-begin) :type 'user-error)
        (tf-fw-absent)))))

(ert-deftest tf-find-window-usages-link ()
  "空白頁僅讓已登記的編輯區 Find Usages 執行，沿用當前鍵位和編輯位置。"
  (tf-fw
    (goto-char 3)
    (tf-fw-open)
    (let ((id "FindUsages") (page (current-buffer)) target)
      (traceforge-actions-register id #'ignore nil)
      (redisplay t)
      (should-not (button-at (tf-fw-pos tf-fw-usage)))
      (traceforge-actions-unregister id)
      (traceforge-actions-register
       id (lambda () (interactive) (setq target (list (current-buffer) (point) (selected-window))))
       '(:context editor :keys ("M-<f7>")))
      (redisplay t)
      (should (string-search "Alt+F7" (buffer-string)))
      (button-activate (should (button-at (tf-fw-pos tf-fw-usage))))
      (should (equal target (list editor 3 (traceforge-workbench-editor-window))))
      (traceforge-actions-unregister id)
      (redisplay t)
      (with-current-buffer page (should-not (button-at (tf-fw-pos tf-fw-usage)))))))

(ert-deftest tf-find-window-usages-reset ()
  "開始新的工作或關閉、停用工具時通知等待中的查詢，開始失敗不通知。"
  (tf-fw-search
    (let ((calls 0) (tf-fw-ex-calls nil))
      (let ((listen (lambda () (cl-incf calls))))
        (add-hook 'traceforge-find-window-reset-hook listen)
        (unwind-protect
            (progn
              (should-error (traceforge-find-window-search nil nil))
              (should (zerop calls))
              (tf-fw-submit)
              (should (= 1 calls))
              (tf-fw-ex-begin)
              (should (= 2 calls))
              (traceforge-find-window-close)
              (should (= 3 calls))
              (traceforge-find-window-mode -1)
              (should (= 4 calls)))
          (remove-hook 'traceforge-find-window-reset-hook listen))))))

(defmacro tf-fw-with-run (&rest body)
  "同時啟用 Find 與 Run，只記錄執行要求，不啟動程式。"
  (declare (indent 0))
  `(tf-fw-search
     (traceforge-run-mode 1)
     (unwind-protect
         (let ((traceforge-run--file file) requests)
           (cl-letf (((symbol-function 'traceforge-run--request)
                      (lambda (target rerun &optional previous)
                        (should-not previous)
                        (push (list target rerun) requests))))
             ,@body))
       (traceforge-run-mode -1))))

(ert-deftest tf-find-window-run-context ()
  "樹和預覽各自重查，回到編輯區才能重跑。"
  (tf-fw-with-run
    (tf-fw-show)
    (dolist (buffer (list traceforge-find-window--tree traceforge-find-window--preview))
      (select-window (get-buffer-window buffer))
      (let ((old tf-fw-job))
        (tf-fw-key tf-fw-run-key)
        (should (equal (list (eq old tf-fw-job) requests) '(nil nil)))))
    (let ((old tf-fw-job))
      (traceforge-workbench-focus)
      (tf-fw-key tf-fw-run-key)
      (should (eq old tf-fw-job))
      (should (equal requests (list (list file t)))))))

(ert-deftest tf-find-window-run-action ()
  "動作表直接執行 Rerun 也依所在窗格處理。"
  (tf-fw-with-run
    (tf-fw-show)
    (let ((old tf-fw-job))
      (traceforge-actions-execute "Rerun")
      (should-not (eq tf-fw-job old))
      (should-not requests))
    (traceforge-workbench-focus)
    (traceforge-actions-execute "Rerun")
    (should (equal requests (list (list file t))))))

(ert-deftest tf-find-window-run-empty ()
  "空白頁不可重跑程式，沒有執行分頁時結果樹仍可重查。"
  (tf-fw-with-run
    (tf-fw-key)
    (should (eq (current-buffer) traceforge-find-window--page))
    (tf-fw-key tf-fw-run-key)
    (should-not (or requests tf-fw-job))
    (tf-fw-show)
    (let ((traceforge-run--file nil) (old tf-fw-job))
      (tf-fw-key tf-fw-run-key)
      (should-not (eq old tf-fw-job)))))

(ert-deftest tf-find-window-run-external ()
  "外部重查可用、不可用或失敗都不會執行程式。"
  (tf-fw-with-run
    (let (tf-fw-ex-calls)
      (tf-fw-ex-show t)
      (tf-fw-key tf-fw-run-key)
      (should-not (or requests tf-fw-ex-calls tf-fw-job))
      (tf-fw-ex-show)
      (tf-fw-key tf-fw-run-key)
      (should (equal tf-fw-ex-calls '(rerun)))
      (setf (traceforge-find-source-rerun traceforge-find-window--source)
            (lambda () (user-error "原分頁已關閉")))
      (should (equal "原分頁已關閉" (error-message-string (should-error (tf-fw-key tf-fw-run-key)
                                                                   :type 'user-error))))
      (should-not requests))))

(ert-deftest tf-find-window-run-keymap ()
  "改鍵後只用新鍵，解除後仍可從按鈕重查。"
  (tf-fw-with-run
    (tf-fw-show)
    (traceforge-actions-copy tf-fw-profile)
    (let ((key "C-<f9>") (old tf-fw-job))
      (traceforge-actions-bind "Rerun" (list key))
      (tf-fw-key tf-fw-run-key)
      (should (eq tf-fw-job old))
      (tf-fw-key key)
      (should-not (eq tf-fw-job old)))
    (traceforge-actions-bind "Rerun" nil)
    (let ((old tf-fw-job))
      (tf-fw-key tf-fw-run-key)
      (should (eq tf-fw-job old))
      (tf-fw-press tf-fw-run-label)
      (should-not (eq tf-fw-job old))
      (should-not requests))))

(defun tf-find-window-run ()
  "在 Windows GUI 執行 Find 工具窗測試，將結果寫入指定檔案。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 185 49)
  (let ((stats (ert-run-tests-batch "^tf-find-window-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-find-window-run 95)
