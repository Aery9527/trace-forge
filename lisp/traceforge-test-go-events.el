;;; traceforge-test-go-events.el --- Go 測試事件與結果 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'json)
(require 'subr-x)

(cl-defstruct (traceforge-tge-node (:constructor traceforge-tge-node (name parent)))
  "套件根或一次測試，包括有子測試的父項。"
  name                       ; 完整名稱，如 TestKids/甲。根為 nil。
  parent                     ; 首次出現時已知的直接父項。
  children                   ; 最新建立的直接子項在前。
  (status 'running)          ; 此項的執行狀態。
  elapsed                    ; 回報的秒數。
  failed-below)              ; 已有失敗子孫，計數時略過本項。

(cl-defstruct (traceforge-tge (:constructor traceforge-test-go-events-create))
  "一次執行的獨立記錄，只在目前執行緒存取。"
  (root (traceforge-tge-node nil nil))   ; 以根記錄套件的結束事件。
  (nodes (make-hash-table :test 'equal)) ; 全名對應的測試，不含根。
  package                    ; 首次確認的套件名稱。
  result                     ; 結算後的整體狀態，執行中為 nil。
  lost                       ; 未能完整處理測試事件。
  truncated                  ; 已淘汰過舊輸出。
  parts                      ; 目前未換行的片段，最新在前。
  (size 0)                   ; 尚未處理的行長。
  oversized                  ; 超長行持續到 LF，區分等待非空白、診斷與丟棄。
  build-failed               ; 建置失敗，不依賴套件狀態。
  failed                     ; 套件或測試失敗。
  interrupted                ; 有任一測試未完成，包括非末端項目。
  tail                       ; 佇列末端的 cons，常數時間追加。
  (cost 0)                   ; 已用的保留額度。
  output)                    ; 按到達順序保留的輸出。

(defun traceforge-tge--counts (state)
  "計算 STATE 的末端測試，以及失敗未出現在子孫的父測試。"
  (let ((counts (list :running 0 :pass 0 :fail 0 :skip 0 :stopped 0 :interrupted 0)))
    (maphash
     (lambda (_ node)
       (when (traceforge-tge--counted-p node)
         (cl-incf (plist-get counts (traceforge-tge--key node)))))
     (traceforge-tge-nodes state))
    counts))

(defun traceforge-tge--counted-p (node)
  "判斷 NODE 是否應單獨列入摘要。"
  (or (not (traceforge-tge-node-children node))
      (and (eq (traceforge-tge-node-status node) 'fail)
           (not (traceforge-tge-node-failed-below node)))))

(defun traceforge-tge--key (node)
  "取得 NODE 狀態對應的計數欄位。"
  (intern (concat ":" (symbol-name (traceforge-tge-node-status node)))))

(defun traceforge-test-go-events-summary (state)
  "取得 STATE 的唯讀套件資料、整體狀態與計數。"
  (list :status (or (traceforge-tge-result state) 'running)
        :package (traceforge-tge-package state)
        :elapsed (traceforge-tge-node-elapsed (traceforge-tge-root state))
        :lost (traceforge-tge-lost state) :truncated (traceforge-tge-truncated state)
        :counts (traceforge-tge--counts state)))

(defun traceforge-tge--lookup (state name)
  "從 STATE 找出 NAME，nil 指套件根。"
  (if name (gethash name (traceforge-tge-nodes state)) (traceforge-tge-root state)))

(defun traceforge-tge--item (node)
  "回傳 NODE 的唯讀欄位，標籤只省略已知父項的前綴。"
  (let ((name (traceforge-tge-node-name node))
        (parent (traceforge-tge-node-name (traceforge-tge-node-parent node))))
    (list :name name :label (if parent (substring name (1+ (length parent))) name)
          :status (traceforge-tge-node-status node) :elapsed (traceforge-tge-node-elapsed node))))

(defun traceforge-test-go-events-children (state &optional name)
  "依建立順序列出 STATE 內 NAME 的直接子項，省略 NAME 查詢根。"
  (when-let* ((node (traceforge-tge--lookup state name)))
    (mapcar #'traceforge-tge--item (reverse (traceforge-tge-node-children node)))))

(defun traceforge-test-go-events-output (state &optional name)
  "依原順序查詢 STATE 內 NAME 及子孫的輸出，省略 NAME 查詢根。"
  (let ((parent (traceforge-tge--lookup state name)))
    (when parent
      (cl-loop for part in (traceforge-tge-output state)
               when (or (not name) (traceforge-tge--under-p state parent (plist-get part :name)))
               collect (copy-sequence part)))))

(defun traceforge-tge--under-p (state parent name)
  "檢查 STATE 中 NAME 是否屬於 PARENT 的子樹。"
  (let ((node (traceforge-tge--lookup state name)))
    (while (and node (not (eq node parent)))
      (setq node (traceforge-tge-node-parent node)))
    (eq parent node)))

(defconst traceforge-tge--block 8192 "單一輸出片段最多字元數。")
(defconst traceforge-tge--quota 1048576 "整次執行保留的輸出額度。")
(defconst traceforge-tge--overhead 32 "每段除了文字以外占用的固定額度。")

(defun traceforge-tge--trim (state)
  "從 STATE 的佇列頭移除整段最舊輸出，保留額度內的最近文字。"
  (while (> (traceforge-tge-cost state) traceforge-tge--quota)
    (let ((part (pop (traceforge-tge-output state))))
      (cl-decf (traceforge-tge-cost state)
               (+ traceforge-tge--overhead (length (plist-get part :text))))
      (setf (traceforge-tge-truncated state) t))))

(defun traceforge-tge--tail (state owner)
  "為 STATE 取得可寫的末段，OWNER 是測試全名和輸出類型的配對。"
  (let* ((tail (traceforge-tge-tail state)) (last (car tail)))
    (if (and last (equal (car owner) (plist-get last :name))
             (equal (cdr owner) (plist-get last :type))
             (< (length (plist-get last :text)) traceforge-tge--block))
        last
      (let ((next (list (list :name (car owner) :type (cdr owner) :text ""))))
        (if tail (setcdr tail next) (setf (traceforge-tge-output state) next))
        (setf (traceforge-tge-tail state) next)
        (cl-incf (traceforge-tge-cost state) traceforge-tge--overhead)
        (car next)))))

(defun traceforge-tge--write (state owner text)
  "將 OWNER 的 TEXT 分段加入 STATE，保留換行與片段順序。"
  (let ((start 0))
    (while (< start (length text))
      (let* ((part (traceforge-tge--tail state owner))
             (old (plist-get part :text))
             (end (min (length text) (+ start (- traceforge-tge--block (length old))))))
        (setf (plist-get part :text) (concat old (substring text start end)))
        (cl-incf (traceforge-tge-cost state) (- end start))
        (setq start end)
        (traceforge-tge--trim state)))
    (> start 0)))

(defun traceforge-tge--lose (state)
  "標示 STATE 有事件遺失，只在首次變更時回傳 t。"
  (unless (traceforge-tge-lost state) (setf (traceforge-tge-lost state) t)))

(defun traceforge-tge--diagnostic (state text)
  "將 TEXT 歸入 STATE 的整體診斷。"
  (traceforge-tge--write state '(nil . diagnostic) text))

(defconst traceforge-tge--object "\\`[ \t\r]*{" "看似事件物件的行首。")

(defun traceforge-tge--json (line)
  "解析 LINE 的 JSON 物件，保留非物件或格式錯誤的原文供診斷。"
  (condition-case nil
      (let ((data (json-parse-string line)))
        (if (hash-table-p data) data 'other))
    (json-error nil)))

(defun traceforge-tge--line (state line newline)
  "將一整行 LINE 交付 STATE，NEWLINE 表示有換行符號。"
  (let* ((text (if newline (string-remove-suffix "\r" line) line))
         (event (and (string-match-p traceforge-tge--object text) (traceforge-tge--json text))))
    (cond
     ((string-blank-p text) nil)
     ((and (hash-table-p event) (stringp (gethash "Action" event)))
      (traceforge-tge--event state event))
     (t
      (when (and (not event) (string-match-p traceforge-tge--object text))
        (traceforge-tge--lose state))
      (traceforge-tge--diagnostic state (if newline (concat text "\n") text))))))

(defconst traceforge-tge--line-limit 65536 "不含 LF 的單行字元上限。")

(defun traceforge-tge--take (state)
  "取出 STATE 暫存的片段，按原順序組成一行。"
  (prog1 (mapconcat #'identity (nreverse (traceforge-tge-parts state)) "")
    (setf (traceforge-tge-parts state) nil (traceforge-tge-size state) 0)))

(defun traceforge-tge--overflow (state text newline)
  "處理 STATE 的超長行 TEXT，直到 NEWLINE 才解除此行的分類。"
  (let* ((old (traceforge-tge-oversized state))
         (mode (cond ((memq old '(diagnostic drop)) old)
                     ((string-blank-p text) 'blank)
                     ((string-match-p traceforge-tge--object text) 'drop)
                     (t 'diagnostic))))
    (setf (traceforge-tge-oversized state) (unless newline mode))
    (pcase mode
      ('drop (traceforge-tge--lose state))
      ('diagnostic (traceforge-tge--diagnostic state (if newline (concat text "\n") text)))
      (_ nil))))

(defun traceforge-tge--fragment (state text newline)
  "累積 STATE 的片段 TEXT，NEWLINE 表示到達行尾。"
  (cond
   ((traceforge-tge-oversized state)
    (traceforge-tge--overflow state text newline))
   ((> (+ (traceforge-tge-size state) (length text)) traceforge-tge--line-limit)
    (traceforge-tge--overflow state (concat (traceforge-tge--take state) text) newline))
   (t
    (unless (string-empty-p text)
      (cl-incf (traceforge-tge-size state) (length text))
      (push text (traceforge-tge-parts state)))
    (when newline (traceforge-tge--line state (traceforge-tge--take state) t)))))

(defun traceforge-test-go-events-feed (state text)
  "依序送入 STATE 已解碼的 TEXT，若有可見更新回傳 t。結算後忽略。"
  (unless (traceforge-tge-result state)
    (let ((start 0) end changed)
      (while (setq end (string-search "\n" text start))
        (setq changed (or (traceforge-tge--fragment state (substring text start end) t) changed)
              start (1+ end)))
      (or (traceforge-tge--fragment state (substring text start) nil) changed))))

(defun traceforge-tge--parent (state name)
  "找出 STATE 已知的 NAME 最長祖先，名稱中的斜線也可能只是字面內容。"
  (let ((end (length name)) node)
    (while (and (not node) (setq end (cl-position ?/ name :end end :from-end t)))
      (setq node (gethash (substring name 0 end) (traceforge-tge-nodes state))))
    (or node (traceforge-tge-root state))))

(defun traceforge-tge--new (state name action)
  "為 STATE 中第一次出現的 NAME 建立節點，若 ACTION 不是開始則標記遺失。"
  (let* ((parent (traceforge-tge--parent state name))
         (node (traceforge-tge-node name parent)))
    (unless (equal action "run") (traceforge-tge--lose state))
    (push node (traceforge-tge-node-children parent))
    (puthash name node (traceforge-tge-nodes state))))

(defun traceforge-tge--terminal (node status event)
  "將 NODE 的 STATUS 及 EVENT 提供的耗時固定在首次結束或首次失敗。"
  (let ((elapsed (gethash "Elapsed" event))
        (old (traceforge-tge-node-status node)))
    (when (or (eq old 'running) (and (eq status 'fail) (not (eq old 'fail))))
      (setf (traceforge-tge-node-status node) status
            (traceforge-tge-node-elapsed node) (and (numberp elapsed) (>= elapsed 0) elapsed))
      t)))

(defun traceforge-tge--fail (state node event)
  "記錄 STATE 中 NODE 的失敗 EVENT，祖先不重複計數。"
  (setf (traceforge-tge-failed state) t)
  (when (and (not (traceforge-tge-node-name node)) (stringp (gethash "FailedBuild" event)))
    (setf (traceforge-tge-build-failed state) t))
  (let ((ancestor (traceforge-tge-node-parent node)))
    (while (and ancestor (not (traceforge-tge-node-failed-below ancestor)))
      (setf (traceforge-tge-node-failed-below ancestor) t)
      (setq ancestor (traceforge-tge-node-parent ancestor))))
  (traceforge-tge--terminal node 'fail event))

(defconst traceforge-tge--actions
  '("start" "run" "pause" "cont" "pass" "skip" "fail" "output" "build-output" "build-fail")
  "可處理的動作。外部名稱不轉為 Lisp 符號。")
(defconst traceforge-tge--node-limit 4096 "每次執行最多記錄的具名測試數。")
(defconst traceforge-tge--name-limit 1024 "測試全名的字元上限。")

(defun traceforge-tge--valid-p (action name event)
  "檢查 ACTION 必須具備的 NAME 和 EVENT 欄位。"
  (and (stringp name) (<= (length name) traceforge-tge--name-limit)
       (pcase action
         ((or "run" "pause" "cont") (not (string-empty-p name)))
         ((or "output" "build-output") (stringp (gethash "Output" event)))
         (_ t))))

(defconst traceforge-tge--type-limit 64 "可選輸出類型的字元上限。")

(defun traceforge-tge--record (state node event)
  "處理 STATE 中 NODE 收到的 EVENT，回傳可見內容是否改變。"
  (pcase (gethash "Action" event)
    ("output"
     (let* ((type (gethash "OutputType" event))
            (kind (and (stringp type) (<= (length type) traceforge-tge--type-limit) type)))
       (traceforge-tge--write state (cons (traceforge-tge-node-name node) kind)
                              (gethash "Output" event))))
    ("build-output" (traceforge-tge--diagnostic state (gethash "Output" event)))
    ("build-fail" (setf (traceforge-tge-build-failed state) t) nil)
    ("pass" (traceforge-tge--terminal node 'pass event))
    ("fail" (traceforge-tge--fail state node event))
    ("skip" (traceforge-tge--terminal node 'skip event))))

(defun traceforge-tge--accept (state event name)
  "將已檢查的 EVENT 記入 STATE，NAME 為 nil 時屬套件根。"
  (let* ((old (traceforge-tge--lookup state name))
         (node (or old (traceforge-tge--new state name (gethash "Action" event)))))
    (or (traceforge-tge--record state node event) (not old))))

(defun traceforge-tge--event (state event)
  "依 STATE 的範圍檢查 EVENT，略過未知動作與其他套件。"
  (let* ((action (gethash "Action" event))
         (test (gethash "Test" event ""))
         (raw (gethash "Package" event))
         (package (and (stringp raw) (not (string-empty-p raw)) raw))
         (known (traceforge-tge-package state))
         (nodes (traceforge-tge-nodes state)))
    (cond
     ((not (member action traceforge-tge--actions)) nil)
     ((or (not (traceforge-tge--valid-p action test event))
          (and known package (not (equal known package)))
          (and (not (string-empty-p test)) (not (gethash test nodes))
               (>= (hash-table-count nodes) traceforge-tge--node-limit)))
      (traceforge-tge--lose state))
     (t
      (when (and package (not known)) (setf (traceforge-tge-package state) package))
      (or (traceforge-tge--accept state event (unless (string-empty-p test) test))
          (and package (not known)))))))

(defun traceforge-tge--settle (state reason)
  "依 REASON 結束 STATE 中未完成的節點，不把中斷當成解析遺失。"
  (let ((status (if (eq reason 'stopped) 'stopped 'interrupted)))
    (maphash
     (lambda (_ node)
       (when (eq (traceforge-tge-node-status node) 'running)
         (setf (traceforge-tge-node-status node) status
               (traceforge-tge-interrupted state) t)))
     (traceforge-tge-nodes state))))

(defun traceforge-tge--result (state reason)
  "以 STATE 的套件結果和 REASON 判定整體狀態。"
  (let ((status (traceforge-tge-node-status (traceforge-tge-root state))))
    (cond
     ((eq reason 'stopped) 'stopped)
     ((traceforge-tge-build-failed state) 'build-failed)
     ((traceforge-tge-failed state) 'failed)
     ((and (integerp reason) (/= reason 0)) 'tool-error)
     ((or (not (integerp reason)) (traceforge-tge-lost state)
          (traceforge-tge-interrupted state) (eq status 'running)) 'incomplete)
     ((zerop (hash-table-count (traceforge-tge-nodes state))) 'empty)
     ((zerop (plist-get (traceforge-tge--counts state) :pass)) 'skipped)
     ((eq status 'pass) 'passed)
     (t 'incomplete))))

(defun traceforge-test-go-events-finish (state reason)
  "依 REASON 結算 STATE，重複呼叫只回傳首次結果。
REASON 為整數結束碼、診斷字串、nil 表示沒有回報，或 stopped 表示停止。"
  (unless (traceforge-tge-result state)
    (when (traceforge-tge-parts state)
      (traceforge-tge--line state (traceforge-tge--take state) nil))
    (when (stringp reason) (traceforge-tge--diagnostic state reason))
    (traceforge-tge--settle state reason)
    (setf (traceforge-tge-result state) (traceforge-tge--result state reason)))
  (traceforge-tge-result state))


(provide 'traceforge-test-go-events)
;;; traceforge-test-go-events.el ends here
