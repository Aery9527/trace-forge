;;; traceforge-quick-fix.el --- 在編輯器選取快速修正 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-workbench)
(require 'traceforge-actions)
(require 'traceforge-trust-ui)
(require 'traceforge-lsp)
(require 'traceforge-lsp-query)
(require 'traceforge-edit-response)
(require 'traceforge-edit-targets)
(require 'traceforge-popup)
(require 'traceforge-workspace-edit)
(require 'traceforge-fix-recheck)

(defconst traceforge-quick-fix--timeout 10 "首輪與補查合計等候秒數上限。")

(cl-defstruct (traceforge-quick-fix (:conc-name traceforge-qf-))
  "一次快速修正的來源、要求與清單。"
  scope source mark snapshot peers phase reply cancel coding keys supplement
  frame buffer all items (filter "") mouse anchor width available count (index 0) (top 0))

(defvar traceforge-quick-fix--job nil "目前尚未結束的快速修正。")

(defun traceforge-quick-fix-active-p ()
  "是否仍有進行中的快速修正。"
  (and traceforge-quick-fix--job t))

(defun traceforge-quick-fix--stop ()
  "工作台停用時結束尚未套用的操作。"
  (when (traceforge-quick-fix-cancel) (message "工作台已停用")))

(defun traceforge-quick-fix--trust ()
  "原信任期間結束時取消等待或選取。"
  (when (traceforge-quick-fix-cancel) (message "專案信任狀態已改變")))

(defun traceforge-quick-fix--finish (job reason)
  "撤銷 JOB 的專用等待或清單，釋放未移交的操作並提示 REASON。"
  (when (eq job traceforge-quick-fix--job)
    (setq traceforge-quick-fix--job nil)
    (remove-hook 'traceforge-workbench-stop-hook #'traceforge-quick-fix--stop)
    (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-quick-fix--trust)
    (unwind-protect
        (when-let* ((cancel (traceforge-qf-cancel job))) (funcall cancel))
      (when-let* ((scope (traceforge-qf-scope job))) (traceforge-edit-targets-release scope)))
    (if reason (message "%s" reason) (message nil))
    t))

(defun traceforge-quick-fix-cancel ()
  "取消等待或關閉清單，有操作可取消時回傳 t。"
  (interactive)
  (when-let* ((job traceforge-quick-fix--job)
              ((not (eq (traceforge-qf-phase job) 'applying))))
    (traceforge-quick-fix--finish job nil)))

(defun traceforge-quick-fix--error (reason)
  "只呈現 REASON 的文字訊息。"
  (when reason
    (let ((text (if (stringp reason) reason (and (plistp reason) (plist-get reason :message)))))
      (user-error "%s" (if (and (stringp text) (not (string-empty-p text)))
                           (substring-no-properties text) "無法取得快速修正")))))

(defun traceforge-quick-fix--prepare (job diagnostic)
  "送出 JOB 的查詢。僅在第一輪同步後記錄分頁快照，補查 DIAGNOSTIC 時沿用。"
  (setf (traceforge-qf-reply job) nil)
  (let* ((receive (lambda (raw coding reason)
                    (setf (traceforge-qf-reply job) (list raw coding reason))))
         (lost (lambda () (traceforge-quick-fix--finish job "快速修正查詢已失效")))
         (sent (if diagnostic
                   (traceforge-lsp-query-fix-error diagnostic #'traceforge-lsp-server receive)
                 (traceforge-lsp-query-request 'quickfix #'traceforge-lsp-server receive))))
    (unless (traceforge-qf-reply job)
      (setf (traceforge-qf-cancel job)
            (or (and sent (traceforge-lsp-query-watch receive lost))
                (user-error "快速修正查詢已失效"))))
    (when (and sent (not diagnostic))
      (let ((snapshots (traceforge-workspace-edit-snapshots (traceforge-qf-scope job))))
        (setf (traceforge-qf-snapshot job) (car snapshots)
              (traceforge-qf-peers job) (vconcat (cdr snapshots)))))))

(defun traceforge-quick-fix--query (job diagnostic until)
  "為 JOB 查詢游標或 DIAGNOSTIC，等到 UNTIL 為止。各輪按鍵依序累積。"
  (traceforge-quick-fix--prepare job diagnostic)
  (let ((keys (traceforge-popup-wait
               (lambda ()
                 (and (eq job traceforge-quick-fix--job) (not (traceforge-qf-reply job))
                      (< (float-time) until)))
               "正在查詢快速修正，Esc 取消")))
    (unless (eq job traceforge-quick-fix--job) (signal 'quit nil))
    (setf (traceforge-qf-keys job) (nconc (traceforge-qf-keys job) keys))
    ;; 到期時若查詢已被取代，不可開啟舊清單或撤銷接替者。
    (unless (or (traceforge-qf-reply job) (funcall (traceforge-qf-cancel job)))
      (user-error "快速修正查詢已失效"))
    (setf (traceforge-qf-cancel job) nil)
    (or (traceforge-qf-reply job) (list nil nil "快速修正查詢逾時"))))

(defun traceforge-quick-fix--verify (job)
  "核對 JOB 的來源、服務、有效選區和最初的文件版本。"
  (traceforge-edit-targets-verify (traceforge-qf-scope job))
  (unless (and (eq (current-buffer) (traceforge-qf-source job))
               (not buffer-read-only)
               (equal (traceforge-qf-mark job) (and (use-region-p) (mark)))
               (equal (traceforge-qf-snapshot job) (traceforge-edit-response-snapshot (current-buffer))))
    (user-error "來源、選區或文件版本已改變")))

(defun traceforge-quick-fix--supported-p (action resolve)
  "依解析能力 RESOLVE 與 ACTION 欄位決定是否顯示。"
  (when (traceforge-fix-recheck-plain-p action)
    (let ((title (plist-get action :title)) (kind (plist-get action :kind))
          (edit (plist-get action :edit)))
      (and (stringp title) (not (string-blank-p title)) (not (string-match-p "[\r\n]" title))
           (stringp kind)
           (let ((case-fold-search nil))
             (string-match-p "\\`quickfix\\(?:\\.[^.[:space:]]+\\)*\\'" kind))
           (if edit (plistp edit) resolve)))))

(defun traceforge-quick-fix--actions (raw)
  "把 RAW 中可用建議分成優先與一般兩組，維持組內原次序。"
  (unless (or (null raw) (vectorp raw)) (user-error "快速修正回覆格式錯誤"))
  (let ((resolve (traceforge-lsp-query-can-resolve-p)) preferred other)
    (seq-doseq (action raw)
      (cond
       ((not (traceforge-quick-fix--supported-p action resolve)) nil)
       ((eq (plist-get action :isPreferred) t) (push action preferred))
       (t (push action other))))
    (vconcat (nreverse preferred) (nreverse other))))

(defun traceforge-quick-fix--new-actions (raw original)
  "只保留 RAW 當中與 ORIGINAL 不同名的可用項目，保留同組的同名建議。"
  (let ((names (make-hash-table :test #'equal)))
    (seq-doseq (item original) (puthash (plist-get item :title) t names))
    (seq-remove (lambda (item) (gethash (plist-get item :title) names))
                (traceforge-quick-fix--actions raw))))

(defun traceforge-quick-fix--supplement (job diagnostic until)
  "補查 DIAGNOSTIC 至 UNTIL，前後都核對 JOB 最初快照。"
  (traceforge-quick-fix--verify job)
  (let* ((reply (if (< (float-time) until)
                    (traceforge-quick-fix--query job diagnostic until)
                  (list nil nil "快速修正查詢逾時")))
         (raw (car reply))
         (reason (or (caddr reply) (and raw (not (vectorp raw)) "快速修正回覆格式錯誤")))
         (original (traceforge-qf-all job)))
    (traceforge-quick-fix--verify job)
    (cond ((not reason) (traceforge-quick-fix--new-actions raw original))
          ((length> original 0) 'stop)
          (t (traceforge-quick-fix--error reason)))))

(defun traceforge-quick-fix--more (job errors until)
  "依序補查 ERRORS，取得第一組新項目。已有建議時最多再等一秒，仍受 UNTIL 限制。"
  (let ((original (traceforge-qf-all job)) diagnostic extra)
    (when (length> original 0)
      (setq until (min until (+ (float-time) 1))))
    (while errors
      (setq diagnostic (pop errors)
            extra (traceforge-quick-fix--supplement job diagnostic until))
      (when (or (eq extra 'stop) (length> extra 0)) (setq errors nil)))
    (if (or (eq extra 'stop) (length= extra 0)) original
      (setf (traceforge-qf-supplement job) (cons diagnostic extra))
      (vconcat original extra))))

(defun traceforge-quick-fix--collect (job)
  "取得 JOB 的清單。第一次回覆後才列出錯誤，讓同步後的診斷有機會送達。"
  (let* ((until (+ (float-time) traceforge-quick-fix--timeout))
         (reply (traceforge-quick-fix--query job nil until))
         (raw (car reply)))
    (traceforge-quick-fix--error (caddr reply))
    (traceforge-quick-fix--verify job)
    (setf (traceforge-qf-coding job) (cadr reply)
          (traceforge-qf-all job) (traceforge-quick-fix--actions raw))
    (let ((items (traceforge-quick-fix--more job (traceforge-lsp-query-line-errors) until)))
      (cond ((length> items 0) items)
            ((or (null raw) (equal raw [])) (user-error "沒有快速修正"))
            (t (user-error "服務有建議，但目前不支援"))))))

(defun traceforge-quick-fix--result (item counts)
  "依 ITEM 的實際改動和 COUNTS 提示復原位置。"
  (let* ((files (traceforge-source-edit-changed item))
         (source (traceforge-edit-snapshot-file (traceforge-source-edit-snapshot item)))
         (local (member-ignore-case source files)))
    (cond
     ((zerop (car counts)) "沒有變更")
     ((and local (= (car counts) 1)) (format "已套用快速修正，修改 %d 處" (cdr counts)))
     (t (format "已套用快速修正，修改 %d 份文件、%d 處%s" (car counts) (cdr counts)
                (if local "" (format "，請切換到 %s 復原" (car files))))))))

(defun traceforge-quick-fix--receiver-edit (job item)
  "編輯端釋放 JOB 的操作後，交付 ITEM 的結果或失敗原因。"
  (lambda (counts reason)
    (setf (traceforge-qf-scope job) nil (traceforge-qf-cancel job) nil)
    (traceforge-quick-fix--finish job (or reason (traceforge-quick-fix--result item counts)))))

(defun traceforge-quick-fix--before-apply (job)
  "開始最後核對後拒絕取消，確認 JOB 的選區與來源仍然有效。"
  (setf (traceforge-qf-phase job) 'applying)
  (traceforge-quick-fix--verify job))

(defun traceforge-quick-fix--suggestion (job edit)
  "以 JOB 的首次快照和選區核對函式建立 EDIT 建議。"
  (make-traceforge-source-edit
   :snapshot (traceforge-qf-snapshot job) :peers (traceforge-qf-peers job)
   :coding (traceforge-qf-coding job) :raw edit
   :guard (lambda () (traceforge-quick-fix--before-apply job))))

(defun traceforge-quick-fix--handoff (job suggestion)
  "移交 JOB 的 SUGGESTION，接手前失敗仍由本次操作負責釋放。"
  (setf (traceforge-qf-phase job) 'applying)
  (traceforge-workspace-edit-source (traceforge-qf-scope job) suggestion
                                   (traceforge-quick-fix--receiver-edit job suggestion))
  ;; 同步完成或拒絕時，結果已交付，不可再覆蓋提示。
  (when (eq job traceforge-quick-fix--job)
    (let ((scope (traceforge-qf-scope job)))
      (setf (traceforge-qf-phase job) 'checking
            (traceforge-qf-cancel job)
            (lambda ()
              (setf (traceforge-qf-scope job) nil)
              (traceforge-workspace-edit-cancel scope))))
    (message "正在檢查快速修正的檔案，Esc 取消")))

(defun traceforge-quick-fix--progress (phase)
  "提示背景開檔及重查的 PHASE。"
  (message "%s，Esc 取消"
           (pcase phase
             ('prepare "正在準備快速修正的檔案")
             ('query "正在重新查詢快速修正")
             ('resolve "正在重新解析快速修正"))))

(defun traceforge-quick-fix--rechecked (job)
  "接收 JOB 的重查結果，只移交核對過的建議。"
  (lambda (item reason)
    (when (eq job traceforge-quick-fix--job)
      (setf (traceforge-qf-cancel job) nil)
      (condition-case err
          (if reason (traceforge-quick-fix--finish job reason)
            (traceforge-quick-fix--handoff job item))
        ((error quit) (traceforge-quick-fix--finish job (error-message-string err)))))))

(defun traceforge-quick-fix--resolved (job action result)
  "核對 JOB 所選 ACTION 的解析結果 RESULT。原地重查或沿用補查診斷。"
  (traceforge-quick-fix--verify job)
  (unless (traceforge-fix-recheck-resolved-p action result)
    (user-error "快速修正解析結果不符或沒有可用的修改"))
  (let* ((scope (traceforge-qf-scope job))
         (group (traceforge-qf-supplement job))
         (request (make-traceforge-fix-request
                   :action action
                   :suggestion (traceforge-quick-fix--suggestion job (plist-get result :edit))
                   :diagnostic (and (seq-contains-p (cdr group) action #'eq) (car group))
                   :verify (lambda () (traceforge-quick-fix--verify job))
                   :progress #'traceforge-quick-fix--progress)))
    (setf (traceforge-qf-phase job) 'recheck
          (traceforge-qf-cancel job) (lambda () (traceforge-fix-recheck-cancel scope)))
    (traceforge-fix-recheck-start scope request (traceforge-quick-fix--rechecked job))))

(defun traceforge-quick-fix--receiver (job action)
  "建立 JOB 解析 ACTION 的接收函式。"
  (lambda (result _coding reason)
    (when (eq job traceforge-quick-fix--job)
      (setf (traceforge-qf-cancel job) nil)
      (condition-case err
          (progn
            (traceforge-quick-fix--error reason)
            (traceforge-quick-fix--resolved job action result))
        ((error quit) (traceforge-quick-fix--finish job (error-message-string err)))))))

(defun traceforge-quick-fix--resolve (job action)
  "只解析 JOB 選定的 ACTION，失效後不撤銷接續的查詢。"
  (setf (traceforge-qf-phase job) 'resolving)
  (let* ((receive (traceforge-quick-fix--receiver job action))
         (lost (lambda () (traceforge-quick-fix--finish job "快速修正解析已失效")))
         (sent (traceforge-lsp-query-resolve-action action #'traceforge-lsp-server receive)))
    (when (eq job traceforge-quick-fix--job)
      (setf (traceforge-qf-cancel job)
            (or (and sent (traceforge-lsp-query-watch receive lost))
                (user-error "快速修正解析已失效")))
      (message "正在解析快速修正，Esc 取消"))))

(defun traceforge-quick-fix--choose (job action)
  "關閉 JOB 清單後才在原編輯窗格驗證並處理 ACTION。"
  (setf (traceforge-qf-phase job) 'chosen)
  (traceforge-popup-close (traceforge-qf-frame job))
  (traceforge-quick-fix--verify job)
  (if-let* ((edit (plist-get action :edit)))
      (traceforge-quick-fix--handoff job (traceforge-quick-fix--suggestion job edit))
    (traceforge-quick-fix--resolve job action)))

(defun traceforge-quick-fix--accept ()
  "確認目前選取的建議。"
  (interactive)
  (when-let* ((job traceforge-quick-fix--job)
              ((eq (selected-frame) (traceforge-qf-frame job)))
              (items (traceforge-qf-items job)) ((length> items 0)))
    (condition-case err
        (traceforge-quick-fix--choose job (aref items (traceforge-qf-index job)))
      ((error quit) (traceforge-quick-fix--finish job (error-message-string err))))))

(defun traceforge-quick-fix--title (action)
  "取出 ACTION 的純文字標題。"
  (substring-no-properties (plist-get action :title)))

(defconst traceforge-quick-fix--height 26 "清單每列的邏輯高度。")
(defconst traceforge-quick-fix--page 10 "最多可見的建議列數。")
(defconst traceforge-quick-fix--padding 10 "標題左右的邏輯留白。")

(defun traceforge-quick-fix--pixels (text)
  "按工作台字型量測 TEXT。"
  (string-pixel-width (propertize text 'face 'traceforge-workbench-chrome)))

(defun traceforge-quick-fix--shorten (text width)
  "以二分搜尋保留 TEXT 在 WIDTH 像素內能顯示的前段。"
  (let ((low 0) (high (length text)))
    (while (< low high)
      (let* ((mid (/ (+ low high 1) 2))
             (short (concat (substring text 0 mid) "…")))
        (if (> (traceforge-quick-fix--pixels short) width)
            (setq high (1- mid))
          (setq low mid))))
    (concat (substring text 0 low) "…")))

(defun traceforge-quick-fix--fit (text width)
  "只在 TEXT 超過 WIDTH 像素時加上省略號。"
  (if (<= (traceforge-quick-fix--pixels text) width) text
    (traceforge-quick-fix--shorten text width)))

(defun traceforge-quick-fix--width (items)
  "依 ITEMS 最長標題決定清單邏輯寬度，保留篩選提示空間。"
  (let ((longest (cl-loop for item across items maximize
                          (traceforge-quick-fix--pixels (traceforge-quick-fix--title item)))))
    (max 180 (+ 4 (* 2 traceforge-quick-fix--padding)
                (ceiling (* 100 longest) (traceforge-popup-px 100))))))

(defun traceforge-quick-fix--line (job text index)
  "在 JOB 畫出 TEXT，只有建議列具有 INDEX。"
  (let ((start (point))
        (space (list 'space :width (list (traceforge-popup-px traceforge-quick-fix--padding))
                     :height (list (traceforge-popup-px traceforge-quick-fix--height)) :ascent 65)))
    (insert (propertize " " 'display space)
            (traceforge-quick-fix--fit text (traceforge-qf-available job)) "\n")
    (when index
      (add-text-properties start (point) (list 'traceforge-fix-index index 'pointer 'hand)))
    (when (equal index (traceforge-qf-index job))
      (add-face-text-property start (point) '(:inherit highlight :extend t)))))

(defun traceforge-quick-fix--draw (job)
  "只繪出 JOB 的可見列，固定清單起點。"
  (let ((inhibit-read-only t) (items (traceforge-qf-items job))
        (window (frame-root-window (traceforge-qf-frame job))))
    (with-current-buffer (traceforge-qf-buffer job)
      (erase-buffer)
      (unless (string-empty-p (traceforge-qf-filter job))
        (traceforge-quick-fix--line job (traceforge-qf-filter job) nil))
      (when (length= items 0)
        (traceforge-quick-fix--line job "沒有符合的快速修正" nil))
      (dotimes (n (traceforge-qf-count job))
        (let* ((index (+ (traceforge-qf-top job) n)) (item (aref items index)))
          (traceforge-quick-fix--line job (traceforge-quick-fix--title item) index)))
      (goto-char (point-min))
      (set-window-start window (point-min))
      (set-window-point window (point-min))
      (set-buffer-modified-p nil))))

(defun traceforge-quick-fix--reveal (job target)
  "將 JOB 的選取移到 TARGET，限制在首尾內且保持可見。"
  (let* ((count (traceforge-qf-count job)) (size (length (traceforge-qf-items job)))
         (to (max 0 (min (1- size) target)))
         (top (max 0 (1+ (- to (max 1 count))) (min (traceforge-qf-top job) to (- size count)))))
    (setf (traceforge-qf-index job) to (traceforge-qf-top job) top)
    (traceforge-quick-fix--draw job)))

(defun traceforge-quick-fix--move ()
  "以方向鍵、首尾鍵或翻頁移動選取。"
  (interactive)
  (let* ((job traceforge-quick-fix--job) (index (traceforge-qf-index job))
         (page (traceforge-qf-count job)) (last (1- (length (traceforge-qf-items job))))
         (to (pcase last-command-event
               ('home 0) ('end last) ('up (1- index)) ('down (1+ index))
               ('next (+ index page)) ('prior (- index page)))))
    (when (memq last-command-event '(next prior))
      (cl-incf (traceforge-qf-top job) (- to index)))
    (traceforge-quick-fix--reveal job to)))

(defun traceforge-quick-fix--layout (job)
  "依 JOB 的主視窗空間決定可見列數，優先放在游標下方。"
  (let* ((frame (traceforge-qf-frame job))
         (height (- (frame-pixel-height (frame-parent frame)) (* 2 (traceforge-popup-px 1))))
         (rows (/ height (traceforge-popup-px traceforge-quick-fix--height)))
         (extra (if (string-empty-p (traceforge-qf-filter job)) 0 1))
         (count (min (- rows extra) traceforge-quick-fix--page (length (traceforge-qf-items job)))))
    (unless (> rows extra) (user-error "視窗太小，無法顯示快速修正"))
    (let* ((units (+ 2 (* traceforge-quick-fix--height (+ extra (max 1 count)))))
           (size (traceforge-popup-size frame (cons (traceforge-qf-width job) units)))
           (available (- (car size) (* 2 (traceforge-popup-px traceforge-quick-fix--padding)))))
      (unless (> available 0) (user-error "視窗太窄，無法顯示快速修正"))
      (setf (traceforge-qf-available job) available (traceforge-qf-count job) count))
    (when-let* ((anchor (traceforge-qf-anchor job))) (traceforge-popup-place frame anchor))
    (traceforge-quick-fix--reveal job (traceforge-qf-index job))))

(defun traceforge-quick-fix--resize (job)
  "主視窗縮放後重新定位 JOB，無法顯示時取消。"
  (when (eq job traceforge-quick-fix--job)
    (condition-case err
        (let ((origin (traceforge-popup-origin (traceforge-qf-frame job))))
          (setf (traceforge-qf-anchor job) (traceforge-popup-anchor origin))
          (traceforge-quick-fix--layout job))
      ((error quit) (traceforge-quick-fix--finish job (error-message-string err))))))

(defun traceforge-quick-fix--wheel (event)
  "用 EVENT 垂直捲動清單，保留仍在畫面內的選取。"
  (interactive "e")
  (let* ((job traceforge-quick-fix--job) (count (traceforge-qf-count job))
         (last (- (length (traceforge-qf-items job)) count))
         (step (if (eq (event-basic-type event) 'wheel-up) -3 3))
         (top (max 0 (min last (+ (traceforge-qf-top job) step)))))
    (setf (traceforge-qf-top job) top)
    (traceforge-quick-fix--reveal job (max top (min (traceforge-qf-index job) (1- (+ top count)))))))

(defun traceforge-quick-fix--pointer (event)
  "用 EVENT 的位置選取，第一筆移動只記錄原點。"
  (interactive "e")
  (let* ((job traceforge-quick-fix--job) (pos (event-start event))
         (previous (traceforge-qf-mouse job)) (xy (posn-x-y pos))
         (click (eq (event-basic-type event) 'mouse-1)))
    (setf (traceforge-qf-mouse job) xy)
    (when-let* (((or click (and previous (not (equal previous xy)))))
                ((eq (posn-window pos) (frame-root-window (traceforge-qf-frame job))))
                (at (posn-point pos)) ((integerp at)) ((<= (point-min) at (point-max)))
                (index (get-text-property at 'traceforge-fix-index)))
      (setf (traceforge-qf-index job) index)
      (if click (traceforge-quick-fix--accept) (traceforge-quick-fix--draw job)))))

(defun traceforge-quick-fix--filter (job text)
  "用 TEXT 篩選 JOB 的原始清單，重設到首項。"
  (let* ((all (traceforge-qf-all job)) (folded (downcase text))
         (matches (lambda (item) (string-search folded (downcase (traceforge-quick-fix--title item))))))
    (setf (traceforge-qf-filter job) text (traceforge-qf-index job) 0 (traceforge-qf-top job) 0
          (traceforge-qf-items job) (if (string-empty-p text) all (vconcat (seq-filter matches all))))
    (condition-case err
        (traceforge-quick-fix--layout job)
      ((error quit) (traceforge-quick-fix--finish job (error-message-string err))))))

(defun traceforge-quick-fix--input ()
  "處理篩選輸入、退格及分兩階段的 Esc。"
  (interactive)
  (let* ((job traceforge-quick-fix--job) (text (traceforge-qf-filter job))
         (empty (string-empty-p text)) (key last-command-event))
    (cond
     ((eq key 'escape)
      (if empty (traceforge-quick-fix-cancel) (traceforge-quick-fix--filter job "")))
     ((memq key '(backspace 127))
      (unless empty (traceforge-quick-fix--filter job (substring text 0 -1))))
     ((and (characterp key) (>= key 32))
      (traceforge-quick-fix--filter job (concat text (string key)))))))

(defun traceforge-quick-fix--guard (command)
  "只讓 COMMAND 處理鍵盤和清單內的事件，保留外部操作。"
  (let ((event last-input-event))
    (when (or (and (not (consp event)) (not (memq event '(tab-bar menu-bar tool-bar))))
              (and (consp event) (consp (cadr event)) (eq (posn-window (event-start event)) (selected-window))
                   (null (posn-area (event-start event)))))
      command)))

(defun traceforge-quick-fix--keypad ()
  "清單攔截了預設轉譯，只採用數字鍵盤對應的單一文字或導覽事件。"
  (interactive)
  (let ((events (lookup-key function-key-map (vector last-command-event))))
    (when (and (vectorp events) (length= events 1))
      (let ((last-command-event (aref events 0)))
        (cond
         ((memq last-command-event '(home end up down next prior)) (traceforge-quick-fix--move))
         ((seq-contains-p "0123456789.+-*/" last-command-event) (traceforge-quick-fix--input)))))))

(defun traceforge-quick-fix--keys ()
  "建立清單專用鍵位。"
  (let ((map (traceforge-popup-guards nil)))
    (dolist (key '([wheel-up] [wheel-down] [double-wheel-up] [double-wheel-down]
                   [triple-wheel-up] [triple-wheel-down]))
      (define-key map key #'traceforge-quick-fix--wheel))
    (dolist (key '([mouse-1] [mouse-movement])) (define-key map key #'traceforge-quick-fix--pointer))
    (dolist (key '([down-mouse-1] [drag-mouse-1])) (define-key map key #'ignore))
    (dolist (key '([home] [end] [up] [down] [next] [prior]))
      (define-key map key #'traceforge-quick-fix--move))
    (dolist (key '([kp-0] [kp-1] [kp-2] [kp-3] [kp-4] [kp-5] [kp-6] [kp-7] [kp-8] [kp-9]
                   [kp-decimal] [kp-add] [kp-subtract] [kp-multiply] [kp-divide]
                   [kp-up] [kp-down] [kp-home] [kp-end] [kp-prior] [kp-next]))
      (define-key map key #'traceforge-quick-fix--keypad))
    (dolist (key '([kp-enter] [return] "\r")) (define-key map key #'traceforge-quick-fix--accept))
    (define-key map [t] '(menu-item "" traceforge-quick-fix--input :filter traceforge-quick-fix--guard))
    (define-key map [?\e t] #'ignore)
    (dolist (key '([escape] [backspace] "\177")) (define-key map key #'traceforge-quick-fix--input))
    (dolist (key '([M-f4] "\C-g")) (define-key map key #'traceforge-quick-fix-cancel))
    map))

(defun traceforge-quick-fix--setup (job)
  "建立 JOB 的唯讀清單，隱藏編輯游標並隔離背景操作。"
  (let ((buffer (generate-new-buffer " *TraceForge Quick Fix*")))
    (setf (traceforge-qf-buffer job) buffer)
    (with-current-buffer buffer
      (special-mode)
      (traceforge-actions-suspend t)
      (setq-local emulation-mode-map-alists
                  (cons (list (cons 'traceforge-quick-fix--job (traceforge-quick-fix--keys)))
                        emulation-mode-map-alists))
      (face-remap-add-relative 'default 'traceforge-workbench-chrome)
      (setq-local cursor-type nil track-mouse 'dropping truncate-lines t line-spacing 0
                  display-line-numbers nil mode-line-format nil header-line-format nil tab-line-format nil))
    (set-window-buffer (frame-root-window (traceforge-qf-frame job)) buffer)))

(defun traceforge-quick-fix--closed (job)
  "清除 JOB 的清單資源。確認時由後續操作接管。"
  (setf (traceforge-qf-frame job) nil (traceforge-qf-cancel job) nil)
  (when (buffer-live-p (traceforge-qf-buffer job)) (kill-buffer (traceforge-qf-buffer job)))
  (when (eq (traceforge-qf-phase job) 'list) (traceforge-quick-fix--finish job nil)))

(defun traceforge-quick-fix--show (job items)
  "核對 JOB，在顯示 ITEMS 前取得游標錨點。"
  (traceforge-quick-fix--verify job)
  (let* ((anchor (traceforge-popup-anchor (selected-window)))
         (frame (traceforge-popup-create "Show Context Actions"
                                         (lambda () (traceforge-quick-fix--closed job))
                                         (lambda () (traceforge-quick-fix--resize job)))))
    (setf (traceforge-qf-phase job) 'list (traceforge-qf-all job) items (traceforge-qf-items job) items
          (traceforge-qf-frame job) frame
          (traceforge-qf-cancel job) (lambda () (traceforge-popup-close frame)))
    (traceforge-quick-fix--setup job)
    (setf (traceforge-qf-anchor job) anchor (traceforge-qf-width job) (traceforge-quick-fix--width items))
    (traceforge-quick-fix--layout job)
    (traceforge-popup-show frame)))

(defun traceforge-quick-fix--begin (job)
  "保留 JOB 至確認、取消或失效。"
  (setq traceforge-quick-fix--job job)
  (add-hook 'traceforge-workbench-stop-hook #'traceforge-quick-fix--stop -100)
  (add-hook 'traceforge-trust-ui-session-hook #'traceforge-quick-fix--trust -100)
  (traceforge-quick-fix--show job (traceforge-quick-fix--collect job))
  (setq unread-command-events (append (traceforge-qf-keys job) unread-command-events))
  (setf (traceforge-qf-keys job) nil (traceforge-qf-reply job) nil))

(defun traceforge-quick-fix-start ()
  "查詢目前位置的快速修正，等待使用者選取。"
  (interactive)
  (when traceforge-quick-fix--job (user-error "仍在處理快速修正"))
  (when buffer-read-only (user-error "唯讀文件無法套用快速修正"))
  (let ((job (make-traceforge-quick-fix :source (current-buffer) :phase 'query
                                         :mark (and (use-region-p) (mark))
                                         :scope (traceforge-edit-targets-begin))))
    (condition-case err
        (traceforge-quick-fix--begin job)
      (quit (traceforge-quick-fix--finish job nil))
      (error (traceforge-quick-fix--finish job (error-message-string err))))))

(provide 'traceforge-quick-fix)
;;; traceforge-quick-fix.el ends here
