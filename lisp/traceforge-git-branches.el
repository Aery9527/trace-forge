;;; traceforge-git-branches.el --- 瀏覽 Git 分支 -*- lexical-binding: t; -*-
(require 'traceforge-actions)
(require 'traceforge-editing)
(require 'traceforge-git-query)
(require 'traceforge-popup)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-git-branches--frame nil "分支彈窗。")
(defvar traceforge-git-branches--input nil "篩選欄。")
(defvar traceforge-git-branches--list nil "可見的分支與訊息。")
(defvar traceforge-git-branches--footer nil "選取項目的詳細資料。")
(defvar traceforge-git-branches--source nil "工作台 Lisp 來源目錄。")
(defvar traceforge-git-branches--root nil "開窗時的專案根目錄。")
(defvar traceforge-git-branches--token nil "開窗時的授權識別。")
(defvar traceforge-git-branches--callback nil "確認分支後的回呼。")
(defvar traceforge-git-branches--timer nil "等候空閒或偵測取代的計時器。")
(defvar traceforge-git-branches--request nil "本次查詢識別，完成後清除。")
(defvar traceforge-git-branches--job nil "本窗尚在等候交付的工作。")
(defvar traceforge-git-branches--notice nil "等候、載入或錯誤訊息。")
(defvar traceforge-git-branches--retry nil "失敗時顯示重新整理。")
(defvar traceforge-git-branches--current nil "目前分支，分離時為 nil。")
(defvar traceforge-git-branches--all nil "每個比對名與原始分支的配對，載入前為 nil。")
(defvar traceforge-git-branches--matches [] "符合篩選的分支。")
(defvar traceforge-git-branches--index 0 "選取項目在符合清單的位置。")
(defvar traceforge-git-branches--first 0 "畫面第一個分支的位置。")

(defun traceforge-git-branches--clear ()
  "清除先前的清單及選取。"
  (setq traceforge-git-branches--current nil traceforge-git-branches--all nil traceforge-git-branches--matches [] traceforge-git-branches--index 0 traceforge-git-branches--first 0))

(defun traceforge-git-branches--name (ref)
  "取得 REF 在群組中的名稱。"
  (let ((name (traceforge-git-ref-name ref)))
    (substring name (if (string-prefix-p "refs/heads/" name) (length "refs/heads/") (length "refs/remotes/")))))

(defun traceforge-git-branches--prepare (refs)
  "依 REFS 的名稱順序保留各列，將目前分支移至開頭。"
  (setq traceforge-git-branches--current (traceforge-git-refs-current refs))
  (let (current rest)
    (dolist (ref (traceforge-git-refs-rows refs))
      (let ((pair (cons (downcase (traceforge-git-branches--name ref)) ref)))
        (if (eq ref traceforge-git-branches--current) (setq current pair) (push pair rest))))
    (setq traceforge-git-branches--all (vconcat (and current (list current)) (nreverse rest)))))

(defun traceforge-git-branches--detail (ref)
  "將 REF 的詳細資料顯示於清單底部。"
  (with-current-buffer traceforge-git-branches--footer
    (let ((inhibit-read-only t))
      (erase-buffer)
      (if (not ref)
          (insert "   唯讀    ·    Esc 關閉")
        (let* ((oid (substring (traceforge-git-ref-oid ref) 0 8))
               (name (traceforge-git-ref-name ref))
               (reason (traceforge-git-ref-reason ref))
               (upstream (or (traceforge-git-ref-upstream ref) "—"))
               (hint (if (and traceforge-git-branches--callback (not reason)) "Enter 查看歷史" "唯讀"))
               (info (concat "   " hint "    ·    " oid (and reason (concat "    " reason)) "    上游   " upstream))
               (details (concat "   " name "\n" info)))
          (insert (propertize details 'help-echo details 'face 'shadow))))
      (goto-char (point-min)))))

(defun traceforge-git-branches--heading ()
  "標示分離 HEAD 或缺少目前分支的情形。"
  (when traceforge-git-branches--all
    (cond
     ((not traceforge-git-branches--current) "分離 HEAD")
     ((not (traceforge-git-ref-oid traceforge-git-branches--current))
      (concat "目前分支未列出    " (traceforge-git-ref-name traceforge-git-branches--current))))))

(defun traceforge-git-branches--group (index)
  "回傳篩選結果第 INDEX 筆的群組標題。"
  (let ((ref (aref traceforge-git-branches--matches index)))
    (if (string-prefix-p "refs/heads/" (traceforge-git-ref-name ref)) "Local Branches" "Remote Branches")))

(defun traceforge-git-branches--rows (capacity)
  "顯示至多 CAPACITY 行，群組標題不佔選取索引。"
  (let* ((count (length traceforge-git-branches--matches))
         (room (max 1 (1- capacity)))
         (i (max 0 (min traceforge-git-branches--index (max traceforge-git-branches--first (1+ (- traceforge-git-branches--index room))))))
         previous)
    ;; 本機分支在遠端追蹤分支之前。只有跨組且滿頁才需空出第二個標題。
    (when (and (= (1+ (- traceforge-git-branches--index i)) room)
               (not (equal (traceforge-git-branches--group i) (traceforge-git-branches--group traceforge-git-branches--index))))
      (cl-incf i))
    (setq traceforge-git-branches--first i)
    (cl-loop while (and (< i count) (> capacity 0)) do
      (let* ((ref (aref traceforge-git-branches--matches i))
             (group (traceforge-git-branches--group i)))
        (unless (equal group previous)
          (when (and previous (= capacity 1)) (cl-return))
          (setq previous group)
          (when (> capacity 1)
            (insert (propertize (concat "   " group "\n") 'face '(bold shadow)))
            (cl-decf capacity)))
        (let* ((name (traceforge-git-branches--name ref))
               (label (concat (if (eq ref traceforge-git-branches--current) "     ✓   " "          ") name))
               (face (when (= i traceforge-git-branches--index) 'highlight)))
          (insert (propertize (concat label (propertize " " 'display `(space :align-to (- right (,(traceforge-popup-px 1))))))
                              'traceforge-git-branches-index i 'face face 'mouse-face 'highlight
                              'help-echo (traceforge-git-ref-name ref)))
          (insert "\n")))
      (cl-incf i)
      (cl-decf capacity))))

(defun traceforge-git-branches--draw ()
  "繪製清單與詳細資料。"
  (with-current-buffer traceforge-git-branches--list
    (let ((inhibit-read-only t))
      (erase-buffer)
      (let ((heading (traceforge-git-branches--heading)))
        (when heading (insert (propertize (concat "   " heading "\n") 'help-echo heading)))
        (cond
         (traceforge-git-branches--notice (insert (propertize (concat "   " traceforge-git-branches--notice) 'help-echo traceforge-git-branches--notice)))
         ((zerop (length traceforge-git-branches--matches))
          (insert (if (length> traceforge-git-branches--all 0) "   無符合的分支" "   沒有分支")))
         (t
          (let* ((window (get-buffer-window traceforge-git-branches--list traceforge-git-branches--frame))
                 (lines (/ (window-body-height window t) (traceforge-popup-px 24))))
            (traceforge-git-branches--rows (max 1 (- lines (if heading 1 0))))))))
      (when traceforge-git-branches--retry
        (let ((key (car (traceforge-actions-keys "Refresh"))))
          (insert "\n" (propertize (concat "   重新整理" (when key (concat "   " (traceforge-actions-key-name key))))
                                   'traceforge-git-branches-retry t 'mouse-face 'highlight 'face 'link))))
      (goto-char (point-min))))
  (traceforge-git-branches--detail (and (length> traceforge-git-branches--matches 0) (aref traceforge-git-branches--matches traceforge-git-branches--index))))

(defun traceforge-git-branches--filter (&rest _)
  "依輸入文字重新篩選，重設選取。"
  (let ((query (with-current-buffer traceforge-git-branches--input (downcase (buffer-substring-no-properties (point-min) (point-max)))))
        matches)
    (mapc (lambda (pair)
            (when (string-search query (car pair)) (push (cdr pair) matches)))
          traceforge-git-branches--all)
    (setq traceforge-git-branches--matches (vconcat (nreverse matches)) traceforge-git-branches--index 0 traceforge-git-branches--first 0)
    (traceforge-git-branches--draw)))

(defun traceforge-git-branches--authorized ()
  "核對工作階段與信任，失效即關窗。"
  (when traceforge-git-branches--frame
    (condition-case nil
        (progn (traceforge-git-query-authorize traceforge-git-branches--root traceforge-git-branches--token) t)
      (error (traceforge-git-branches-close) nil))))

(defun traceforge-git-branches--stop ()
  "停止等候，只取消本窗持有且仍在進行的工作。"
  (let ((job traceforge-git-branches--job))
    (setq traceforge-git-branches--request nil traceforge-git-branches--job nil)
    (when traceforge-git-branches--timer (cancel-timer traceforge-git-branches--timer) (setq traceforge-git-branches--timer nil))
    (when (and job (traceforge-git-query-active-p job)) (traceforge-git-query-cancel job))))

(defun traceforge-git-branches--finish (request refs reason)
  "交付 REQUEST 的清單 REFS 或失敗原因 REASON。"
  (when (and (eq request traceforge-git-branches--request) (traceforge-git-branches--authorized))
    (setq traceforge-git-branches--job nil)
    (traceforge-git-branches--stop)
    (setq traceforge-git-branches--notice reason traceforge-git-branches--retry reason)
    (when refs (traceforge-git-branches--prepare refs))
    (traceforge-git-branches--filter)))

(defun traceforge-git-branches--waiting ()
  "只在開始等候時更新提示。"
  (unless (equal traceforge-git-branches--notice "等候 Git 空閒…")
    (setq traceforge-git-branches--notice "等候 Git 空閒…")
    (traceforge-git-branches--draw)))

(defun traceforge-git-branches--poll (request)
  "等候 REQUEST 可開始，或辨識進行中的工作已遭取代。"
  (when (eq request traceforge-git-branches--request)
    (cond
     (traceforge-git-branches--job
      (unless (traceforge-git-query-active-p traceforge-git-branches--job)
        (traceforge-git-branches--finish request nil "分支查詢已中止")))
     ((traceforge-git-query-busy-p) (traceforge-git-branches--waiting))
     ((traceforge-git-branches--authorized)
      (setq traceforge-git-branches--notice "正在載入分支…")
      (traceforge-git-branches--draw)
      (condition-case err
          (let* (delivered
                 (job (traceforge-git-query-branches
                       traceforge-git-branches--source
                       (lambda (refs reason)
                         (setq delivered t)
                         (traceforge-git-branches--finish request refs reason)))))
            ;; 同步交付會先清除識別。開窗失效時只清除尚在執行的工作。
            (if (eq request traceforge-git-branches--request)
                (setq traceforge-git-branches--job job)
              (when (and (not delivered) (traceforge-git-query-active-p job))
                (traceforge-git-query-cancel job))))
        (error
         (when (eq request traceforge-git-branches--request)
           (if (traceforge-git-query-busy-p) (traceforge-git-branches--waiting)
             (traceforge-git-branches--finish request nil (error-message-string err))))))))))

(defun traceforge-git-branches--refresh ()
  "保留篩選文字，重新讀取分支。"
  (interactive)
  (when (traceforge-git-branches--authorized)
    (traceforge-git-branches--stop)
    (traceforge-git-branches--clear)
    (setq traceforge-git-branches--request (list 'branches) traceforge-git-branches--retry nil traceforge-git-branches--notice "正在載入分支…")
    (traceforge-git-branches--draw)
    (setq traceforge-git-branches--timer (run-at-time 0 0.1 #'traceforge-git-branches--poll traceforge-git-branches--request))))

(defun traceforge-git-branches--move (amount)
  "選取相距 AMOUNT 筆的分支，停在首尾。"
  (when (length> traceforge-git-branches--matches 0)
    (setq traceforge-git-branches--index (min (1- (length traceforge-git-branches--matches)) (max 0 (+ traceforge-git-branches--index amount))))
    (traceforge-git-branches--draw)))

(defun traceforge-git-branches--focus ()
  "將鍵盤焦點留在篩選欄。"
  (interactive)
  (when traceforge-git-branches--frame (select-window (get-buffer-window traceforge-git-branches--input traceforge-git-branches--frame))))

(defun traceforge-git-branches--choose ()
  "關閉彈窗並交付有效選取。"
  (interactive)
  (let ((callback traceforge-git-branches--callback)
        (ref (when (length> traceforge-git-branches--matches 0)
               (aref traceforge-git-branches--matches traceforge-git-branches--index))))
    (if (and callback ref (not (traceforge-git-ref-reason ref)) (traceforge-git-branches--authorized))
        (progn
          (traceforge-git-branches-close)
          (condition-case err
              (funcall callback ref)
            (error (message "%s" (error-message-string err)))))
      (traceforge-git-branches--focus))))

(defun traceforge-git-branches--click (event)
  "處理清單中的點擊 EVENT。"
  (interactive "e")
  (let* ((pos (event-start event)) (window (posn-window pos)) (point (posn-point pos)))
    (when (and (window-live-p window) (eq (window-buffer window) traceforge-git-branches--list) (integerp point))
      (let ((index (get-text-property point 'traceforge-git-branches-index traceforge-git-branches--list)))
        (cond (index
               (traceforge-git-branches--move (- index traceforge-git-branches--index))
               (when (memq 'double (event-modifiers (car event))) (traceforge-git-branches--choose)))
              ((get-text-property point 'traceforge-git-branches-retry traceforge-git-branches--list) (traceforge-git-branches--refresh))))))
  (traceforge-git-branches--focus))

(defun traceforge-git-branches--keys (editable)
  "優先處理彈窗鍵位，EDITABLE 為真時允許單行編輯。"
  (let ((map (define-keymap "<escape>" #'traceforge-git-branches-close "M-<f4>" #'traceforge-git-branches-close
                            "<up>" (lambda () (interactive) (traceforge-git-branches--move -1))
                            "<down>" (lambda () (interactive) (traceforge-git-branches--move 1))
                            "<wheel-up>" (lambda () (interactive) (traceforge-git-branches--move -3))
                            "<wheel-down>" (lambda () (interactive) (traceforge-git-branches--move 3))
                            "RET" #'traceforge-git-branches--choose
                            "<return>" #'traceforge-git-branches--choose)))
    (if editable
        (set-keymap-parent map (traceforge-editing-single-line-map))
      (keymap-set map "<down-mouse-1>" #'ignore)
      (keymap-set map "<double-down-mouse-1>" #'ignore)
      (keymap-set map "<mouse-1>" #'traceforge-git-branches--click)
      (keymap-set map "<double-mouse-1>" #'traceforge-git-branches--click)
      (keymap-set map "<triple-mouse-1>" #'traceforge-git-branches--click)
      (keymap-set map "<drag-mouse-1>" #'traceforge-git-branches--focus))
    (list (cons t map)
          (cons t (traceforge-popup-guards '(("Refresh" . traceforge-git-branches--refresh)) editable)))))

(defun traceforge-git-branches--layout ()
  "依主視窗尺寸置中，保留上方輸入欄和底部兩行詳細資料。"
  (let* ((window-min-height 1) (window-resize-pixelwise t)
         (size (traceforge-popup-size traceforge-git-branches--frame '(508 . 462)))
         (field (frame-selected-window traceforge-git-branches--frame)))
    (when (or (< (car size) (traceforge-popup-px 280)) (< (cdr size) (traceforge-popup-px 200)))
      (user-error "請放大主視窗以瀏覽分支"))
    (delete-other-windows field)
    (set-window-buffer field traceforge-git-branches--input)
    (select-window field)
    (let ((rows (split-window field (traceforge-popup-px 60) 'below t)))
      (set-window-buffer rows traceforge-git-branches--list)
      (set-window-buffer (split-window rows (- (traceforge-popup-px 56)) 'below t) traceforge-git-branches--footer))))

(defun traceforge-git-branches--resize ()
  "隨主視窗調整，空間不足時收回彈窗。"
  (condition-case err
      (with-selected-frame traceforge-git-branches--frame (traceforge-git-branches--layout) (traceforge-git-branches--draw))
    (error (traceforge-git-branches-close) (message "%s" (error-message-string err)))))

(defun traceforge-git-branches--init (buffer editable)
  "為 BUFFER 套用工作台外觀，EDITABLE 允許單行編輯。"
  (with-current-buffer buffer
    (if editable (progn (text-mode) (buffer-enable-undo)) (special-mode))
    (setq-local emulation-mode-map-alists (cons (traceforge-git-branches--keys editable) emulation-mode-map-alists))
    (setq-local mode-line-format nil header-line-format (and editable "   Branches")
                cursor-type (and editable '(bar . 2)) truncate-lines t
                default-directory traceforge-git-branches--root
                bidi-paragraph-direction 'left-to-right)
    (when editable
      (setq-local left-margin-width 1)
      (let ((hint (make-overlay (point-min) (point-min)))
            (label (propertize "輸入分支名稱以篩選" 'face 'shadow)))
        (overlay-put hint 'after-string label)
        (add-hook 'after-change-functions
                  (lambda (&rest _)
                    (overlay-put hint 'after-string (when (zerop (buffer-size)) label)))
                  nil t)))
    (setq-local buffer-display-table (make-display-table))
    (set-display-table-slot buffer-display-table 'truncation ?\s)
    (face-remap-add-relative 'default '(:family "Segoe UI" :height 100 :box nil) 'mode-line)))

(defun traceforge-git-branches-close ()
  "關閉分支彈窗，重複關閉無影響。"
  (interactive)
  (when traceforge-git-branches--frame (traceforge-popup-close traceforge-git-branches--frame)))

(defun traceforge-git-branches--cleanup ()
  "釋放這次開窗的資源。"
  (setq traceforge-git-branches--frame nil traceforge-git-branches--callback nil traceforge-git-branches--token nil traceforge-git-branches--root nil traceforge-git-branches--source nil)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-git-branches--authorized)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-git-branches--authorized)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-git-branches-close)
  (traceforge-git-branches--stop)
  (traceforge-git-branches--clear)
  (setq traceforge-git-branches--notice nil traceforge-git-branches--retry nil)
  (dolist (buffer (list traceforge-git-branches--input traceforge-git-branches--list traceforge-git-branches--footer))
    (when (buffer-live-p buffer) (kill-buffer buffer)))
  (setq traceforge-git-branches--input nil traceforge-git-branches--list nil traceforge-git-branches--footer nil))

(defun traceforge-git-branches-open (source &optional callback)
  "以工作台 Lisp 目錄 SOURCE 開啟彈窗，可指定 CALLBACK 接收所選分支。"
  (let ((root (traceforge-workbench-root)) (token (traceforge-trust-ui-session)) ready)
    (traceforge-git-query-authorize root token)
    (setq traceforge-git-branches--frame (traceforge-popup-create "Branches" #'traceforge-git-branches--cleanup #'traceforge-git-branches--resize))
    (unwind-protect
        (progn
          (setq traceforge-git-branches--root root traceforge-git-branches--token token traceforge-git-branches--source source
                traceforge-git-branches--callback callback
                traceforge-git-branches--input (generate-new-buffer " *Branches Search*")
                traceforge-git-branches--list (generate-new-buffer " *Branches List*")
                traceforge-git-branches--footer (generate-new-buffer " *Branches Details*"))
          (select-frame traceforge-git-branches--frame)
          (traceforge-git-branches--init traceforge-git-branches--input t)
          (traceforge-git-branches--init traceforge-git-branches--list nil)
          (traceforge-git-branches--init traceforge-git-branches--footer nil)
          (traceforge-git-branches--layout)
          (with-current-buffer traceforge-git-branches--input (add-hook 'after-change-functions #'traceforge-git-branches--filter nil t))
          (add-hook 'traceforge-trust-changed-hook #'traceforge-git-branches--authorized)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-git-branches--authorized)
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-git-branches-close)
          (traceforge-git-branches--refresh)
          (traceforge-popup-show traceforge-git-branches--frame)
          (setq ready t))
      (unless ready (traceforge-git-branches-close)))))

(provide 'traceforge-git-branches)
;;; traceforge-git-branches.el ends here
