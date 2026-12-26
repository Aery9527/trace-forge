;;; traceforge-tests.el --- Run 測試結果樹與輸出 -*- lexical-binding: t; -*-

(require 'tab-line)
(require 'face-remap)
(require 'traceforge-actions)
(require 'traceforge-test-go-events)

(defvar-local traceforge-tests--view nil "兩個窗格共用的測試分頁。")

(defun traceforge-tests--empty (buffer)
  "確認 BUFFER 為可供接上的空緩衝區。"
  (and (buffer-live-p buffer)
       (with-current-buffer buffer
         (not (or buffer-file-name traceforge-tests--view (buffer-base-buffer)
                  (get-buffer-process buffer) (> (buffer-size) 0))))))

(defun traceforge-tests--validate (left right options)
  "檢查 LEFT、RIGHT 與 OPTIONS，在任何變更前拒絕無效分頁。"
  (unless (and (not (eq left right)) (traceforge-tests--empty left)
               (traceforge-tests--empty right) (proper-list-p options) (plistp options))
    (user-error "測試分頁需要兩個不同的空白專用緩衝區及有效設定"))
  (let ((name (plist-get options :name)))
    (unless (and (stringp name) (not (string-blank-p name)) (not (string-match-p "[\n\r]" name))
                 (functionp (plist-get options :notify))
                 (ignore-error wrong-type-argument
                   (traceforge-test-go-events-summary (plist-get options :events))))
      (user-error "請確認測試分頁名稱、事件狀態及通知函式"))))

(cl-defstruct (traceforge-ts (:constructor traceforge-ts-create))
  "一個測試分頁，與執行程序及視窗生命週期分離。"
  left right                 ; 只讀的測試樹與輸出緩衝區。
  name                       ; 執行組態顯示名稱。
  events                     ; 由呼叫端寫入的事件狀態。
  summary                    ; 最近一次更新的摘要。
  notify                     ; 動作通知，解除後為 nil。
  listener                   ; 本次分頁的鍵位更新函式。
  rows                       ; 含已摺疊項目的樹序清單。
  selected                   ; 已選取的測試全名，nil 表示根。
  manual                     ; 使用者已手動選取。
  highlight                  ; 標示目前選取列的覆蓋層。
  (folds (make-hash-table :test 'equal))) ; 收合的節點全名。

(defconst traceforge-tests--states
  '((running "Running" "…" font-lock-keyword-face)
    (passed "Tests passed" "✓" success) (failed "Tests failed" "×" error)
    (skipped "Tests ignored" "⊘" warning) (empty "No tests" "○" shadow)
    (build-failed "Build failed" "×" error) (tool-error "Tool error" "!" error)
    (stopped "Stopped" "■" shadow) (incomplete "Incomplete" "!" warning)
    (pass nil "✓" success) (fail nil "×" error) (skip nil "⊘" warning)
    (interrupted nil "!" warning))
  "整體狀態與節點的標示、圖示及字面。")

(defun traceforge-tests--summary (summary)
  "從 SUMMARY 產生右側標題，個別標示事件遺失與輸出淘汰。"
  (let ((style (assq (plist-get summary :status) traceforge-tests--states))
        (counts (plist-get summary :counts)))
    (concat (propertize " " 'display '(space :height 1.7 :ascent 68 :width 0.5))
            "  " (propertize (nth 1 style) 'face (nth 3 style))
            (when (plist-get summary :lost) "  結果可能不完整")
            (when (plist-get summary :truncated) "  較早輸出已移除")
            (format "    %d failed   %d passed   %d ignored"
                    (plist-get counts :fail) (plist-get counts :pass) (plist-get counts :skip)))))

(defun traceforge-tests--root (summary)
  "取得 SUMMARY 的套件標籤。"
  (or (plist-get summary :package) "Test Results"))

(defconst traceforge-tests--unsafe
  "[\x00-\x08\x0B-\x1F\x7F-\u009F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]"
  "輸出中須改成可見表示的控制字元。")

(defun traceforge-tests--escape (char)
  "將 CHAR 顯示為可複製的可見文字。"
  (let ((code (aref char 0)))
    (format (if (< code 256) "\\x%02X" "\\u%04X") code)))

(defconst traceforge-tests--unsafe-label
  (concat "[\n\t]\\|" traceforge-tests--unsafe)
  "測試名稱和套件標籤須轉義的字元。")

(defun traceforge-tests--plain (text)
  "移除 TEXT 的屬性，將名稱中的控制字元顯示為單行文字。"
  (let ((plain (substring-no-properties text)))
    (if (string-match-p traceforge-tests--unsafe-label plain)
        (replace-regexp-in-string traceforge-tests--unsafe-label #'traceforge-tests--escape plain t t)
      plain)))

(defun traceforge-tests--insert-output (parts)
  "依序插入 PARTS，先合併跨片段的 CRLF，再轉義其餘控制字元。"
  (dolist (part parts) (insert (plist-get part :text)))
  (set-text-properties (point-min) (point-max) nil)
  (save-match-data
    (goto-char (point-min))
    (while (search-forward "\r\n" nil t) (replace-match "\n" t t))
    (goto-char (point-min))
    (while (re-search-forward traceforge-tests--unsafe nil t)
      (replace-match (traceforge-tests--escape (match-string 0)) t t))))

(defun traceforge-tests--output (view changed)
  "顯示 VIEW 的純文字輸出。CHANGED 表示剛切換選取，從起點閱讀。"
  (with-current-buffer (traceforge-ts-right view)
    (let* ((window (get-buffer-window nil t))
           (start (and window (window-start window)))
           (pos (if window (window-point window) (point))) (follow (= pos (point-max)))
           (parts (traceforge-test-go-events-output (traceforge-ts-events view) (traceforge-ts-selected view)))
           (inhibit-read-only t))
      (erase-buffer)
      (traceforge-tests--insert-output parts)
      (goto-char (cond (changed (point-min)) (follow (point-max)) (t (min pos (point-max)))))
      (when window
        (set-window-point window (point))
        (cond (changed (set-window-start window (point-min)))
              ((not follow) (set-window-start window (min start (point-max)) t)))))))

(defvar traceforge-tests--passed nil "工作階段是否顯示通過的測試。")
(defvar traceforge-tests--ignored t "工作階段是否顯示略過的測試。")

(cl-defstruct (traceforge-ts-row (:constructor traceforge-ts-row-create))
  "一個測試項目的顯示資料。"
  name label                 ; 完整識別名稱與相對顯示文字。
  parent depth               ; 直接父項與縮排深度。
  status elapsed             ; 狀態及已知的秒數。
  show                       ; 此項或子孫符合篩選。
  branch                     ; 有符合篩選的子項。
  failed-below               ; 是否有失敗子孫。
  pos)                       ; 可見列的起點，隱藏時為 nil。

(defun traceforge-tests--row (data parent)
  "依事件項目 DATA 及 PARENT 建立一列。"
  (let ((status (plist-get data :status)))
    (traceforge-ts-row-create
     :parent parent :depth (1+ (traceforge-ts-row-depth parent))
     :name (plist-get data :name) :label (plist-get data :label)
     :status status :elapsed (plist-get data :elapsed)
     :show (pcase status ('pass traceforge-tests--passed) ('skip traceforge-tests--ignored) (_ t)))))

(defun traceforge-tests--mark (row)
  "由後往前將 ROW 的可見性及失敗狀態傳給父項。"
  (when-let* ((parent (traceforge-ts-row-parent row)))
    (when (traceforge-ts-row-show row)
      (setf (traceforge-ts-row-show parent) t (traceforge-ts-row-branch parent) t))
    (when (or (traceforge-ts-row-failed-below row) (eq (traceforge-ts-row-status row) 'fail))
      (setf (traceforge-ts-row-failed-below parent) t))))

(defun traceforge-tests--collect (view)
  "以堆疊走訪 VIEW 的各層測試，保留事件的同層順序。"
  (let* ((summary (traceforge-ts-summary view))
         (root (traceforge-ts-row-create :depth 0 :label (traceforge-tests--root summary)
                                         :status (plist-get summary :status) :show t
                                         :elapsed (plist-get summary :elapsed)))
         (stack (list root))
         rows)
    (while stack
      (let* ((row (pop stack))
             (children (traceforge-test-go-events-children (traceforge-ts-events view)
                                                          (traceforge-ts-row-name row))))
        (push row rows)
        (dolist (data (reverse children)) (push (traceforge-tests--row data row) stack))))
    (mapc #'traceforge-tests--mark rows)
    (nreverse rows)))

(defun traceforge-tests--folded (view row)
  "判斷 VIEW 是否收合 ROW。"
  (gethash (traceforge-ts-row-name row) (traceforge-ts-folds view)))

(defun traceforge-tests--visible (view row)
  "篩選並排除 VIEW 中祖先被收合的 ROW。"
  (let ((parent (traceforge-ts-row-parent row)))
    (and (traceforge-ts-row-show row)
         (or (not parent) (and (traceforge-ts-row-pos parent) (not (traceforge-tests--folded view parent)))))))

(defun traceforge-tests--line (view row prefixes)
  "組成 VIEW 中的 ROW，利用 PREFIXES 重用這次重畫的縮排、箭頭與狀態標記。"
  (let* ((status (traceforge-ts-row-status row))
         (depth (traceforge-ts-row-depth row))
         (arrow (cond ((not (traceforge-ts-row-branch row)) "  ")
                      ((traceforge-tests--folded view row) "▸ ") (t "▾ ")))
         (key (list depth arrow status))
         (prefix (or (gethash key prefixes)
                     (let ((style (assq status traceforge-tests--states)))
                       (puthash key
                                (concat (make-string (+ 1 (* 2 depth)) ?\s)
                                        (propertize arrow 'arrow (traceforge-ts-row-branch row))
                                        (propertize (concat (nth 2 style) " ") 'face (nth 3 style)))
                                prefixes))))
         (seconds (traceforge-ts-row-elapsed row))
         (text (concat prefix (traceforge-tests--plain (traceforge-ts-row-label row))
                       (if seconds (propertize (format "   %.3f s" seconds) 'face 'shadow) "") "\n")))
    (add-text-properties 0 (length text) (list 'row row 'mouse-face 'highlight) text)
    text))

(defun traceforge-tests--pick (view)
  "還原 VIEW 的手動選取或追蹤最後一個可見的執行中項目。"
  (let* ((rows (traceforge-ts-rows view))
         (match (if (traceforge-ts-manual view)
                    (cl-find (traceforge-ts-selected view) rows :key #'traceforge-ts-row-name :test #'equal)
                  (when (traceforge-tests--running view)
                    (cl-loop with current for row in rows
                             when (and (traceforge-ts-row-pos row) (eq (traceforge-ts-row-status row) 'running))
                             do (setq current row)
                             finally return current)))))
    (while (and match (not (traceforge-ts-row-pos match))) (setq match (traceforge-ts-row-parent match)))
    (or match (car rows))))

(defun traceforge-tests--highlight (view)
  "在樹上標記 VIEW 目前選取的列。"
  (unless (traceforge-ts-highlight view)
    (setf (traceforge-ts-highlight view) (make-overlay (point) (point)))
    (overlay-put (traceforge-ts-highlight view) 'face '(:inherit highlight :extend t)))
  (move-overlay (traceforge-ts-highlight view) (line-beginning-position) (line-beginning-position 2)))

(defun traceforge-tests--anchor (position)
  "記住 POSITION 所在列的全名，在列長變動後仍能定位。"
  (when-let* (position
              (row (get-text-property (max (point-min) (min position (1- (point-max)))) 'row)))
    (traceforge-ts-row-name row)))

(defun traceforge-tests--locate (view name)
  "找出 VIEW 中 NAME 列的起點，隱藏時優先取前一個可見列。"
  (let ((rows (traceforge-ts-rows view)) (last (point-min)))
    (while rows
      (let ((row (pop rows)))
        (setq last (or (traceforge-ts-row-pos row) last))
        (when (equal name (traceforge-ts-row-name row)) (setq rows nil))))
    last))

(defun traceforge-tests--tree (view)
  "重建 VIEW 的樹，保留閱讀位置，回傳是否換了選取項目。"
  (with-current-buffer (traceforge-ts-left view)
    (let* ((window (get-buffer-window nil t))
           (cursor (traceforge-tests--anchor (if window (window-point window) (point))))
           (start (traceforge-tests--anchor (and window (window-start window))))
           (prefixes (make-hash-table :test 'equal))
           (inhibit-read-only t))
      (erase-buffer)
      (setf (traceforge-ts-rows view) (traceforge-tests--collect view))
      (dolist (row (traceforge-ts-rows view))
        (when (traceforge-tests--visible view row)
          (setf (traceforge-ts-row-pos row) (point))
          (insert (traceforge-tests--line view row prefixes))))
      (let* ((pick (traceforge-tests--pick view))
             (name (traceforge-ts-row-name pick))
             (changed (not (equal name (traceforge-ts-selected view)))))
        (setf (traceforge-ts-selected view) name)
        (goto-char (traceforge-ts-row-pos pick))
        (traceforge-tests--highlight view)
        (unless changed (goto-char (traceforge-tests--locate view cursor)))
        (when window
          (set-window-point window (point))
          (unless changed (set-window-start window (traceforge-tests--locate view start) t)))
        changed))))

(defun traceforge-tests--render (view)
  "使用同一份 VIEW 摘要更新兩個窗格。"
  (let ((summary (traceforge-test-go-events-summary (traceforge-ts-events view))))
    (setf (traceforge-ts-summary view) summary)
    (traceforge-tests--output view (traceforge-tests--tree view))
    (force-mode-line-update t)))

(defun traceforge-tests--running (view)
  "確認 VIEW 最後一次更新時仍在執行。"
  (eq (plist-get (traceforge-ts-summary view) :status) 'running))

(defun traceforge-tests--send (view event)
  "只從現有 VIEW 的左窗格通知 EVENT。"
  (when (and view (traceforge-ts-notify view)
             (or (not (eq event 'stop)) (traceforge-tests--running view)))
    (with-current-buffer (traceforge-ts-left view)
      (funcall (traceforge-ts-notify view) event))))

(defun traceforge-tests--tool (view action)
  "處理 VIEW 的篩選與巡覽 ACTION，忽略已釋放的分頁。"
  (when (traceforge-ts-notify view)
    (pcase action
      ('passed (setq traceforge-tests--passed (not traceforge-tests--passed))
               (traceforge-tests--render view))
      ('ignored (setq traceforge-tests--ignored (not traceforge-tests--ignored))
                (traceforge-tests--render view))
      ('previous (traceforge-tests-previous-failure (traceforge-ts-left view)))
      ('next (traceforge-tests-next-failure (traceforge-ts-left view)))
      (_ (traceforge-tests--send view action)))))

(defun traceforge-tests--tools ()
  "依目前篩選狀態繪製樹上方的工具列。"
  (concat (propertize " " 'display '(space :height 1.5 :ascent 67 :width 1.5))
          (propertize (traceforge-tests--button " ✓ " "Show Passed" 'passed)
                      'face (if traceforge-tests--passed 'success 'shadow))
          (propertize (traceforge-tests--button " ⊘ " "Show Ignored" 'ignored)
                      'face (if traceforge-tests--ignored 'warning 'shadow))
          (propertize "  │  " 'face 'shadow)
          (traceforge-tests--button " ↑ " "Previous Failed Test" 'previous)
          (traceforge-tests--button " ↓ " "Next Failed Test" 'next)))

(defun traceforge-tests--button (label hint event)
  "為標題產生有 HINT 的 LABEL，按下後通知 EVENT。"
  (let* ((view traceforge-tests--view)
         (click (lambda () (interactive) (traceforge-tests--tool view event))))
    (propertize label 'help-echo hint 'mouse-face 'highlight 'pointer 'hand
                'local-map (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                          "<header-line> <mouse-1>" click
                                          "<tab-line> <down-mouse-1>" #'ignore
                                          "<tab-line> <mouse-1>" click))))

(defun traceforge-tests--tab (view)
  "產生 VIEW 的分頁標題與執行按鈕。"
  (let* ((name (traceforge-ts-name view))
         (width (max 6 (min 36 (- (window-width) 30))))
         (label (truncate-string-to-width name width nil nil "…"))
         (stop " ■ "))
    (concat (propertize " " 'display '(space :height 1.7 :ascent 68 :width 0.5))
            (propertize "  Run   " 'face 'bold)
            (propertize (string-replace "%" "%%" label) 'face 'tab-line-tab-current 'help-echo name)
            (traceforge-tests--button " × " "Close Tab" 'close)
            (propertize (traceforge-tests--button "  \ue72c  " "Rerun" 'rerun)
                        'face '(:inherit success :family "Segoe Fluent Icons" :height 110))
            (if (traceforge-tests--running view)
                (propertize (traceforge-tests--button stop "Stop" 'stop) 'face 'error)
              (propertize stop 'face 'shadow))
            (propertize " " 'display '(space :align-to (- right 5)))
            (traceforge-tests--button " − " "Hide" 'hide))))

(defun traceforge-tests--title ()
  "取得目前測試分頁標題。"
  (let ((view traceforge-tests--view))
    (if (eq (current-buffer) (traceforge-ts-left view))
        (traceforge-tests--tab view)
      (traceforge-tests--summary (traceforge-ts-summary view)))))

(defun traceforge-tests--current (view)
  "取得 VIEW 目前選取的列。"
  (cl-find (traceforge-ts-selected view) (traceforge-ts-rows view)
           :key #'traceforge-ts-row-name :test #'equal))

(defun traceforge-tests--source ()
  "要求呼叫端開啟已選取的測試。"
  (interactive)
  (when-let* ((view traceforge-tests--view) (name (traceforge-ts-selected view)))
    (traceforge-tests--send view (list 'source name))
    t))

(defun traceforge-tests--copy ()
  "複製選取的測試全名或輸出反白中的純文字。"
  (interactive)
  (let ((view traceforge-tests--view))
    (cond
     ((eq (current-buffer) (traceforge-ts-left view))
      (kill-new (traceforge-tests--plain (or (traceforge-ts-selected view)
                                            (traceforge-tests--root (traceforge-ts-summary view))))))
     ((use-region-p) (kill-new (buffer-substring-no-properties (region-beginning) (region-end)))))))

(defun traceforge-tests--bind (map id command)
  "在 MAP 依目前方案將 ID 綁定至 COMMAND。"
  (if (assoc id (traceforge-actions-catalog))
      (dolist (key (traceforge-actions-keys id)) (define-key map (kbd key) command))
    (when (equal id "EditSource") (define-key map [f4] command))))

(defun traceforge-tests--choose (view row)
  "在 VIEW 手動選取 ROW，讓所選列可見但不搶走焦點。"
  (when row
    (unless (equal (traceforge-ts-selected view) (traceforge-ts-row-name row))
      (setf (traceforge-ts-selected view) (traceforge-ts-row-name row))
      (traceforge-tests--output view t))
    (setf (traceforge-ts-manual view) t)
    (with-current-buffer (traceforge-ts-left view)
      (goto-char (traceforge-ts-row-pos row))
      (traceforge-tests--highlight view)
      (when-let* ((win (get-buffer-window nil t))) (set-window-point win (point))))))

(defun traceforge-tests--toggle (view row)
  "切換 VIEW 的 ROW，保留目前追蹤狀態。"
  (when (traceforge-ts-row-branch row)
    (let ((key (traceforge-ts-row-name row)) (folds (traceforge-ts-folds view)))
      (if (gethash key folds) (remhash key folds) (puthash key t folds)))
    (traceforge-tests--render view)))

(defun traceforge-tests--neighbor (row offset)
  "從 ROW 依可見順序移動 OFFSET 列，超出範圍時回傳 nil。"
  (save-excursion
    (goto-char (traceforge-ts-row-pos row))
    (when (zerop (forward-line offset)) (get-text-property (point) 'row))))

(defun traceforge-tests--move (key)
  "依 KEY 移動選取或切換目前節點。"
  (let* ((view traceforge-tests--view)
         (row (traceforge-tests--current view))
         (open (and (traceforge-ts-row-branch row) (not (traceforge-tests--folded view row)))))
    (pcase key
      ('home (traceforge-tests--choose view (car (traceforge-ts-rows view))))
      ('end (traceforge-tests--choose view (get-text-property (1- (point-max)) 'row)))
      ('up (traceforge-tests--choose view (traceforge-tests--neighbor row -1)))
      ('down (traceforge-tests--choose view (traceforge-tests--neighbor row 1)))
      ('left (if open (traceforge-tests--toggle view row)
               (traceforge-tests--choose view (traceforge-ts-row-parent row))))
      ('right (if open (traceforge-tests--choose view (traceforge-tests--neighbor row 1))
                (traceforge-tests--toggle view row))))))

(defun traceforge-tests--mouse (event)
  "以 EVENT 所在列決定選取、切換或開啟來源。"
  (interactive "e")
  (let* ((pos (event-end event)) (point (posn-point pos)) (window (posn-window pos)))
    (when (and (window-live-p window) (integerp point))
      (select-window window)
      (traceforge-tests--click-row point (memq 'double (event-modifiers event))))))

(defun traceforge-tests--click-row (pos double)
  "點擊 POS 的箭頭或列文字，DOUBLE 表示雙擊。"
  (when-let* ((row (get-text-property pos 'row)))
    (if (get-text-property pos 'arrow)
        (traceforge-tests--toggle traceforge-tests--view row)
      (traceforge-tests--choose traceforge-tests--view row)
      (when double (traceforge-tests--source)))))

(defun traceforge-tests--tree-map (map)
  "套用樹的固定操作與來源鍵位至 MAP。"
  (traceforge-tests--bind map "EditSource" #'traceforge-tests--source)
  (dolist (key '(home end up down left right))
    (let ((action key))
      (define-key map (vector key) (lambda () (interactive) (traceforge-tests--move action)))))
  (define-key map [down-mouse-1] #'ignore)
  (define-key map [mouse-1] #'traceforge-tests--mouse)
  (define-key map [double-mouse-1] #'traceforge-tests--mouse)
  (dolist (key '([return] [13] [kp-enter])) (define-key map key #'traceforge-tests--source)))

(defun traceforge-tests--keys (view)
  "更新 VIEW 兩個窗格的本機鍵位。"
  (dolist (buffer (list (traceforge-ts-left view) (traceforge-ts-right view)))
    (with-current-buffer buffer
      (let ((map (make-sparse-keymap)))
        (traceforge-tests--bind map "$Copy" #'traceforge-tests--copy)
        (when (eq buffer (traceforge-ts-left view)) (traceforge-tests--tree-map map))
        (define-key map [escape] (lambda () (interactive) (traceforge-tests--send view 'focus)))
        (define-key map [remap traceforge-workbench-close]
                    (lambda () (interactive) (traceforge-tests--send view 'close)))
        (use-local-map map)))))

(defun traceforge-tests--release-pane (buffer)
  "解除 BUFFER 的本機操作和通知。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (remove-hook 'kill-buffer-hook #'traceforge-tests--detach t)
      (remove-hook 'change-major-mode-hook #'traceforge-tests--detach t)
      (when (eq traceforge-actions-edit-source-function #'traceforge-tests--source)
        (kill-local-variable 'traceforge-actions-edit-source-function))
      (setq-local traceforge-tests--view nil header-line-format nil tab-line-format nil)
      (use-local-map nil))))

(defun traceforge-tests--detach ()
  "一次解除兩個窗格的操作和監聽。"
  (when-let* ((view traceforge-tests--view))
    (setf (traceforge-ts-notify view) nil)
    (remove-hook 'traceforge-actions-keymap-hook (traceforge-ts-listener view))
    (traceforge-tests--release-pane (traceforge-ts-left view))
    (traceforge-tests--release-pane (traceforge-ts-right view))))

(defun traceforge-tests--init (buffer view)
  "將 BUFFER 設為 VIEW 專用的唯讀窗格。"
  (with-current-buffer buffer
    (special-mode)
    (buffer-disable-undo)
    (face-remap-add-relative 'tab-line '(:family "Segoe UI" :height 102))
    (when (eq buffer (traceforge-ts-left view))
      (setq-local cursor-type nil line-spacing 5
                  traceforge-actions-edit-source-function #'traceforge-tests--source)
      (face-remap-add-relative 'default '(:family "Segoe UI" :height 105)))
    (add-hook 'kill-buffer-hook #'traceforge-tests--detach nil t)
    (add-hook 'change-major-mode-hook #'traceforge-tests--detach nil t)
    (setq-local cursor-in-non-selected-windows nil
                traceforge-tests--view view
                truncate-lines t display-line-numbers nil mode-line-format nil
                tab-line-format '(:eval (traceforge-tests--title))
                header-line-format (when (eq buffer (traceforge-ts-left view))
                                     '(:eval (traceforge-tests--tools))))))

(defun traceforge-tests-attach (left right options)
  "將 OPTIONS 指定的測試分頁接上 LEFT 與 RIGHT。"
  (traceforge-tests--validate left right options)
  (let ((view (traceforge-ts-create :left left :right right :name (plist-get options :name)
                                    :events (plist-get options :events) :notify (plist-get options :notify))))
    (setf (traceforge-ts-listener view) (lambda () (traceforge-tests--keys view)))
    (condition-case err
        (progn
          (traceforge-tests--init left view)
          (traceforge-tests--init right view)
          (traceforge-tests--keys view)
          (traceforge-tests--render view)
          (add-hook 'traceforge-actions-keymap-hook (traceforge-ts-listener view)))
      ((error quit)
       (with-current-buffer left (traceforge-tests--detach))
       (signal (car err) (cdr err))))))

(defun traceforge-tests-refresh (left)
  "從 LEFT 更新整個測試分頁，忽略已解除的分頁。"
  (when-let* (((buffer-live-p left))
              (view (buffer-local-value 'traceforge-tests--view left)))
    (traceforge-tests--render view)))

(defun traceforge-tests--failure (row)
  "只保留沒有失敗子孫的失敗項目 ROW。"
  (and (eq (traceforge-ts-row-status row) 'fail) (not (traceforge-ts-row-failed-below row))))

(defun traceforge-tests--navigate (left backward)
  "在 LEFT 的樹序中尋找下一個失敗，BACKWARD 為真時反向。"
  (let* ((view (buffer-local-value 'traceforge-tests--view left))
         (rows (traceforge-ts-rows view))
         (order (if backward (reverse rows) rows))
         (tail (cdr (memq (traceforge-tests--current view) order)))
         (target (cl-find-if #'traceforge-tests--failure tail)))
    (unless target (user-error "這個方向沒有其他失敗的測試"))
    (let ((parent (traceforge-ts-row-parent target)))
      (while parent
        (remhash (traceforge-ts-row-name parent) (traceforge-ts-folds view))
        (setq parent (traceforge-ts-row-parent parent))))
    (traceforge-tests--tree view)
    (traceforge-tests--choose view (cl-find (traceforge-ts-row-name target) (traceforge-ts-rows view)
                                            :key #'traceforge-ts-row-name :test #'equal))
    (traceforge-tests--send view (list 'source (traceforge-ts-row-name target)))))

(defun traceforge-tests-previous-failure (left)
  "在 LEFT 選取上一個失敗測試並要求開啟來源。"
  (traceforge-tests--navigate left t))

(defun traceforge-tests-next-failure (left)
  "在 LEFT 選取下一個失敗測試並要求開啟來源。"
  (traceforge-tests--navigate left nil))

(provide 'traceforge-tests)
;;; traceforge-tests.el ends here
