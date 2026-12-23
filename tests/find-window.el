;;; code-mereology-leaf: lisp/sd-leaf-find-window.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-find-window)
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
