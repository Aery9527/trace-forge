;;; code-mereology-leaf: lisp/sd-leaf-git-diff.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-git-query)
(require 'traceforge-git-patch)
(require 'traceforge-git-diff nil t)

(defconst tf-dv-path "dir/新 %b 😀.txt")
(defconst tf-dv-old "dir/原名 %f.txt")
(defconst tf-dv-disk "Disk (saved)")
(defconst tf-dv-a "甲\n乙\n丙\n丁\n戊\n己\n庚")
(defconst tf-dv-b "甲\n丁\n改\n增\n己")
(defconst tf-dv-changes '((1 2 1 0) (4 1 2 2) (6 1 5 0)))
(defvar tf-dv-releases 0)

(defun tf-dv-pair (a b &optional hunks)
  "準備兩側為 A、B 的範例。HUNKS 直接提供已核對的區塊。"
  (let ((pair (traceforge-git-patch-prepare
               (when a (encode-coding-string a 'utf-8-unix))
               (when b (encode-coding-string b 'utf-8-unix)))))
    (when hunks
      (setf (traceforge-git-patch-state pair) 'changed
            (traceforge-git-patch-hunks pair) hunks))
    pair))

(defun tf-dv-show (pair &optional xy release)
  "用狀態 XY 開啟 PAIR，清理時呼叫 RELEASE。"
  (traceforge-git-diff-show
   (make-traceforge-git-entry :path tf-dv-path :original (when (equal xy "R.") tf-dv-old)
                              :xy (or xy ".M"))
   pair (or release (lambda () (cl-incf tf-dv-releases)))))

(defmacro tf-dv (&rest body)
  "在原生工作台執行 BODY。"
  (declare (indent 0))
  `(let ((root (make-temp-file "tf-dv-" t)) (tf-dv-releases 0))
     (unwind-protect
         (progn
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-workbench-start root nil)
           ,@body)
       (traceforge-workbench-stop)
       (delete-directory root t))))

(defun tf-dv-header (buffer)
  "取得 BUFFER 實際顯示的表頭。"
  (with-current-buffer buffer
    (format-mode-line header-line-format nil (get-buffer-window buffer))))

(defun tf-dv-copy (buffer)
  "依使用者選取複製途徑取得 BUFFER 的整份文字。"
  (with-current-buffer buffer
    (let (kill-ring kill-ring-yank-pointer interprogram-cut-function interprogram-paste-function)
      (kill-ring-save 1 (point-max))
      (current-kill 0))))

(defmacro tf-dv-open (pair &rest body)
  "開啟 PAIR，為 BODY 提供識別物件和兩側緩衝區。"
  (declare (indent 1))
  `(tf-dv
     (let* ((id (tf-dv-show ,pair))
            (left (window-buffer (traceforge-workbench-editor-window)))
            (right (window-buffer (selected-window))))
       (should (traceforge-git-diff-current-p id))
       (should-not (eq left right))
       ,@body)))

(ert-deftest tf-dv-rows ()
  (tf-dv-open (tf-dv-pair tf-dv-a tf-dv-b tf-dv-changes)
    (dolist (b (list left right))
      (with-current-buffer b
        (should-not buffer-file-name)
        (should buffer-read-only)
        (should (eq t buffer-undo-list))
        (should-not (buffer-modified-p))
        (should (= 8 (count-lines 1 (point-max))))
        (should-error (insert "x") :type 'buffer-read-only)))
    (should-not (traceforge-workbench-tabs))
    (should (equal tf-dv-a (tf-dv-copy left)))
    (should (equal tf-dv-b (tf-dv-copy right)))
    (with-current-buffer right
      (should (equal "甲\n\n\n丁\n改\n增\n己\n\n" (buffer-string)))
      (should (equal "\n丁" (filter-buffer-substring 2 6))))))

(ert-deftest tf-dv-format ()
  (tf-dv
    (dolist (sample '(("a" "a" ".M" "相同") ("a" "a" "MM" "暫存")
                      ("\ufeffa\r\n" "a\n" ".M" "格式") (nil nil "AD" "不存在")
                      (nil "" "??" "空檔") ("" nil ".D" "不存在")))
      (tf-dv-show (tf-dv-pair (car sample) (cadr sample)) (nth 2 sample))
      (let ((header (tf-dv-header (current-buffer))))
        (should (string-search tf-dv-disk header))
        (should (string-search (nth 3 sample) header))))))

(ert-deftest tf-dv-headers ()
  (tf-dv
    (dolist (xy '("R." "UU" "AA" "DD" "DU" "AU" "UD" "UA"))
      (tf-dv-show (tf-dv-pair "\ufeffa\r\n" "a\n") xy)
      (let* ((rename (equal xy "R."))
             (a (tf-dv-header (window-buffer (traceforge-workbench-editor-window))))
             (b (tf-dv-header (current-buffer)))
             (help (get-text-property 1 'help-echo a)))
        (should (string-search (if rename "HEAD" "ours") a))
        (should (string-search (if rename "%f" "%b") a))
        (should (string-search "%b" b))
        (should (string-search "CRLF" a))
        (should (string-search "LF" b))
        (should-not (string-search "\n" a))
        (should (string-search (if rename tf-dv-old tf-dv-path) help))
        (should (string-search "BOM" help))
        (should (string-search "未儲存" help))
        (unless rename (should (string-search "第 2 階段" help)))))))

(ert-deftest tf-dv-control ()
  (let ((text "😀\t%b\f\037\nשלום\nنهاية"))
    (tf-dv-open (tf-dv-pair text text)
      (dolist (b (list left right))
        (should (equal text (tf-dv-copy b)))
        (with-current-buffer b
          (should truncate-lines)
          (should (eq bidi-paragraph-direction 'left-to-right))
          (should (= 3 (count-lines 1 (point-max))))
          (should (string-search "末尾" (get-text-property 1 'help-echo (tf-dv-header b)))))))))

(ert-deftest tf-dv-lines ()
  (tf-dv-open (tf-dv-pair tf-dv-a tf-dv-b tf-dv-changes)
    (dolist (b (list left right))
      (select-window (get-buffer-window b))
      (goto-char 1)
      (dolist (line '(1 2 2 2 3 4 5 5 5))
        (should (= line (traceforge-git-diff-right-line)))
        (forward-line 1)))))

(ert-deftest tf-dv-empty ()
  (tf-dv
    (tf-dv-show (tf-dv-pair "old" ""))
    (should (= 1 (traceforge-git-diff-right-line)))
    (tf-dv-show (tf-dv-pair "old" nil))
    (should-error (traceforge-git-diff-right-line) :type 'user-error)
    (tf-dv-show (tf-dv-pair "" ""))
    (should (= 1 (traceforge-git-diff-right-line)))
    (should-not (traceforge-git-diff-move 1))))

(ert-deftest tf-dv-move ()
  (tf-dv-open (tf-dv-pair tf-dv-a tf-dv-b tf-dv-changes)
    (should (= 2 (line-number-at-pos)))
    (should-not (traceforge-git-diff-move -1))
    (dolist (step '((1 5) (1 8) (-1 5) (-1 2)))
      (should (traceforge-git-diff-move (car step)))
      (should (= (cadr step) (line-number-at-pos)))
      (let ((old (current-buffer)))
        (traceforge-git-diff-focus)
        (should-not (eq old (current-buffer)))
        (should (= (cadr step) (line-number-at-pos)))))
    (goto-char (point-max))
    (should-not (traceforge-git-diff-move 1))))

(ert-deftest tf-dv-replace ()
  (tf-dv-open (tf-dv-pair "a" "a")
    (let ((other (tf-dv-show (tf-dv-pair nil "b"))))
      (should (= 1 tf-dv-releases))
      (should-not (traceforge-git-diff-current-p id))
      (should-not (traceforge-git-diff-close id))
      (should-not (buffer-live-p left))
      (should-not (buffer-live-p right))
      (should (traceforge-git-diff-current-p other))
      (traceforge-git-diff-close other)
      (should (= 2 tf-dv-releases))
      (should-not (traceforge-git-diff-current-p other)))))

(ert-deftest tf-dv-automatic-scroll ()
  "只移動一次游標，重繪後不再送出任何命令，另一側仍須同步。"
  (let ((a (make-string 400 ?a)))
    (tf-dv-open (tf-dv-pair a "ab" '((0 1 0 1)))
      (let ((x (get-buffer-window left)) (y (get-buffer-window right)))
        (select-window x)
        (tf-dv-wait)
        (move-to-column 350)
        (run-hooks 'post-command-hook)
        (dotimes (_ 3) (redisplay t) (accept-process-output nil 0.06))
        (should (> (window-hscroll x) 0))
        (should (= (window-hscroll x) (window-hscroll y)))))))

(ert-deftest tf-dv-conflict ()
  (tf-dv
    (dolist (xy '("AA" "AU" "UU" "UD"))
      (tf-dv-show (tf-dv-pair "ours" "ours") xy)
      (let ((header (tf-dv-header (current-buffer))))
        (should (string-search "相同" header))
        (should-not (string-search "暫存" header))))))

(ert-deftest tf-dv-reenter ()
  "釋放時另開比較，只有內層成功的預覽仍能操作。"
  (tf-dv
    (let (inner)
      (tf-dv-show (tf-dv-pair nil "old") nil
                  (lambda () (setq inner (tf-dv-show (tf-dv-pair nil "inner")))))
      (should-error (tf-dv-show (tf-dv-pair nil "outer")) :type 'user-error)
      (should (traceforge-git-diff-current-p inner))
      (should (= 0 tf-dv-releases))
      (should (= 1 (traceforge-git-diff-right-line)))
      (should (equal (tf-dv-copy (current-buffer)) "inner"))
      (should (traceforge-git-diff-close inner))
      (should (= 1 tf-dv-releases)))))

(ert-deftest tf-dv-release-error ()
  (tf-dv
    (tf-dv-show (tf-dv-pair nil "a") nil (lambda () (error "測試")))
    (let ((id (tf-dv-show (tf-dv-pair nil "b"))))
      (should (traceforge-git-diff-current-p id))
      (traceforge-workbench-stop)
      (should-not (traceforge-git-diff-current-p id))
      (should (= 1 tf-dv-releases)))))

(ert-deftest tf-dv-external-kill ()
  (dolist (side '(left right))
    (tf-dv-open (tf-dv-pair nil "new")
      (kill-buffer (if (eq side 'left) left right))
      (should-not (buffer-live-p left))
      (should-not (buffer-live-p right))
      (should-not (traceforge-git-diff-current-p id))
      (should (= 1 tf-dv-releases)))))

(ert-deftest tf-dv-narrow ()
  (tf-dv-open (tf-dv-pair "a" "a")
    (let ((before (buffer-list)))
      (cl-letf (((symbol-function 'traceforge-workbench--preview-space-p) #'ignore))
        (should-error (tf-dv-show (tf-dv-pair nil "b")) :type 'user-error))
      (should-not (seq-difference (buffer-list) before))
      (should (traceforge-git-diff-current-p id))
      (should (= 0 tf-dv-releases)))))

(defun tf-dv-top (w)
  "取得 W 的首列及水平捲動量。"
  (with-current-buffer (window-buffer w)
    (list (line-number-at-pos (window-start w)) (window-hscroll w))))

(defun tf-dv-wait ()
  "給重繪及單次排程執行的機會。"
  (run-hooks 'post-command-hook)
  (redisplay t)
  ;; 原生視窗仍有輸入事件時 sit-for 會直接返回，計時器尚未到期。
  (accept-process-output nil 0.06)
  (redisplay t))

(defun tf-dv-scroll (source target row column)
  "在 SOURCE 設定 ROW 與 COLUMN，確認 TARGET 不會反向改動。"
  (select-window source)
  (tf-dv-wait)
  (goto-char 1)
  (forward-line (1- row))
  (set-window-start source (point))
  (move-to-column (+ column 24))
  (set-window-hscroll source column)
  (dotimes (_ 2)
    (tf-dv-wait)
    (should (equal (list row column) (tf-dv-top source)))
    (should (equal (tf-dv-top source) (tf-dv-top target)))))

(ert-deftest tf-dv-sync ()
  (let ((a (mapconcat #'identity (make-list 160 (make-string 220 ?a)) "\n"))
        (b (mapconcat #'identity (make-list 160 (make-string 250 ?b)) "\n")))
    (tf-dv-open (tf-dv-pair a b '((0 160 0 160)))
      (let ((x (get-buffer-window left)) (y (get-buffer-window right)))
        (tf-dv-scroll y x 74 49)
        (tf-dv-scroll x y 100 25)
        (tf-dv-scroll y x 1 0)
        (goto-char (point-max))
        (recenter -1)
        (tf-dv-wait)
        (tf-dv-wait)
        (should (> (car (tf-dv-top y)) 100))
        (should (equal (tf-dv-top x) (tf-dv-top y)))))))

(ert-deftest tf-dv-wheel ()
  "模擬滑鼠滾輪只捲動非焦點側。"
  (let ((text (apply #'concat (make-list 180 "line\n"))))
    (tf-dv-open (tf-dv-pair text text)
      (dolist (b (list left right))
        (let ((source (get-buffer-window b))
              (target (get-buffer-window (if (eq b left) right left))))
          (select-window target)
          (tf-dv-wait)
          (with-selected-window source
            (forward-line 55)
            (set-window-start source (point)))
          (tf-dv-wait)
          (tf-dv-wait)
          (should (eq target (selected-window)))
          (should (equal (tf-dv-top source) (tf-dv-top target)))
          (should (> (car (tf-dv-top target)) 40)))))))

(defun tf-dv-pixel (buffer row)
  "回傳 BUFFER 在 ROW 的像素座標與邊界行號。"
  (with-current-buffer buffer
    (save-excursion
      (goto-char 1)
      (forward-line (1- row))
      (let* ((w (get-buffer-window buffer))
             (p (posn-at-point (point) w))
             (y (+ (cdr (posn-x-y p)) (window-header-line-height w) (window-tab-line-height w)))
             (m (posn-at-x-y (+ (car (window-fringes w)) 20) (+ 5 y) w t)))
        (list y (string-trim (or (car (posn-string m)) "")))))))

(ert-deftest tf-dv-pixels ()
  (let ((a (concat (apply #'concat (make-list 18 "中文😀\n")) "end")))
    (tf-dv-open (tf-dv-pair a "end" '((0 18 0 0)))
      (dolist (scheme '("Islands Dark" "Light"))
        (traceforge-appearance-apply (list :scheme scheme))
        (tf-dv-wait)
        (let ((x (tf-dv-pixel left 19)) (y (tf-dv-pixel right 19)))
          (should (= (car x) (car y)))
          (should (equal (cadr x) "19"))
          (should (equal (cadr y) "1"))
          (should (equal (cadr (tf-dv-pixel right 2)) "")))))))

(ert-deftest tf-dv-faces ()
  (tf-dv-open (tf-dv-pair tf-dv-a tf-dv-b tf-dv-changes)
    (let ((faces (list (get-text-property 3 'face left)
                       (get-text-property 3 'face right)
                       (get-text-property 9 'face left)
                       (get-text-property 9 'face right))))
      (should (= 4 (length (delete-dups (copy-sequence faces)))))
      (dolist (face faces) (should (face-attribute face :extend)))
      (let ((dark (mapcar #'face-background faces)))
        (traceforge-appearance-preview '(:scheme "Light"))
        (unwind-protect
            (cl-mapc (lambda (color face) (should-not (equal color (face-background face)))) dark faces)
          (traceforge-appearance-cancel))
        (should (equal dark (mapcar #'face-background faces)))))))

(ert-deftest tf-dv-tabs ()
  (tf-dv
    (let ((path (expand-file-name "a.txt" root)))
      (with-temp-file path (insert "safe"))
      (traceforge-workbench-open path)
      (let* ((file (current-buffer))
             (id (tf-dv-show (tf-dv-pair nil "a")))
             (right (current-buffer)))
        (traceforge-workbench-previous)
        (tf-dv-wait)
        (should (eq file (current-buffer)))
        (should (traceforge-git-diff-current-p id))
        (should-not (get-buffer-window right))
        (traceforge-workbench-next)
        (tf-dv-wait)
        (should (eq right (current-buffer)))
        (traceforge-git-diff-close id)
        (should (eq file (current-buffer)))
        (should (equal "safe" (buffer-string)))))))

(defun tf-dv-run ()
  "在隔離的原生工作台驗證 差異預覽。"
  (setq vc-handled-backends nil message-log-max t)
  (set-frame-size nil 160 45)
  (let ((stats (ert-run-tests-batch "^tf-dv-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-dv-run 95)
