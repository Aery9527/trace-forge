;;; code-mereology-leaf: lisp/sd-leaf-git-patch.md -*- lexical-binding: t; -*-
(require 'traceforge-git-patch)

(defconst tf-gp-bench--header "Git 文字核對，單位為毫秒")
(defconst tf-gp-bench--width 20)
(defconst tf-gp-bench--runs 20)
(defconst tf-gp-bench--warm 2)
(defconst tf-gp-bench--large 50000)

(defun tf-gp-bench--input (kind n)
  "產生 KIND 組 N 行原始位元組。每行含換行共二十位元組。"
  (let* ((small (eq kind 'small))
         (fmt (if small "行%05d----------a\n" "行%05d---------a\r\n"))
         (left (with-temp-buffer
                 (dotimes (i n) (insert (format fmt (1+ i))))
                 (encode-coding-string (buffer-string) 'utf-8-unix)))
         (right (copy-sequence left))
         (offset (if small 2 3)))
    (unless (= (length left) (* tf-gp-bench--width n)) (error "位元組數錯誤"))
    (dotimes (i n)
      (when (pcase kind
              ('small (memq i '(4999 9998)))
              ('spread (= (% i 10) 9))
              ('all t))
        (aset right (- (* tf-gp-bench--width (1+ i)) offset) ?b)))
    (list left right)))

(defun tf-gp-bench--diff (left right)
  "使用 Git 產生 LEFT 和 RIGHT 的真實回覆，不計入量測。"
  (let ((coding-system-for-write 'no-conversion) (coding-system-for-read 'no-conversion))
    (write-region (string-replace "\r\n" "\n" left) nil "base" nil 'silent)
    (write-region (string-replace "\r\n" "\n" right) nil "current" nil 'silent)
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (unless (eq 1 (call-process (getenv "TRACEFORGE_GIT") nil t nil
                                  "--no-pager" "-c" "core.autocrlf=false" "diff" "--no-index"
                                  "--no-color" "--no-ext-diff" "--no-textconv" "--text" "--no-renames"
                                  "--diff-algorithm=myers" "--inter-hunk-context=0" "--unified=0"
                                  "--" "base" "current"))
        (error "產生 Git 差異失敗"))
      (buffer-string))))

(defun tf-gp-bench--verify (kind n result)
  "按 KIND 的預期區塊、N 行及狀態檢查 RESULT。"
  (pcase-let* ((blocks (traceforge-git-patch-hunks result))
               (`(,count ,first ,final)
                (pcase kind
                  ('small '(2 (4999 1 4999 1) (9998 1 9998 1)))
                  ('spread '(5000 (9 1 9 1) (49999 1 49999 1)))
                  ('all '(1 (0 50000 0 50000) (0 50000 0 50000))))))
    (unless (and (eq (traceforge-git-patch-state result) 'changed)
                 (= n (traceforge-git-side-lines (traceforge-git-patch-left result)))
                 (= n (traceforge-git-side-lines (traceforge-git-patch-right result)))
                 (= count (length blocks)) (equal first (car blocks)) (equal final (car (last blocks))))
      (error "差異不符 %s" kind))))

(defun tf-gp-bench--measure (kind)
  "量測 KIND 的每輪準備、解析和實際總時間，包含垃圾回收。"
  (pcase-let* ((n (if (eq kind 'small) 10000 tf-gp-bench--large))
               (`(,a ,b) (tf-gp-bench--input kind n))
               (bytes (tf-gp-bench--diff a b))
               (rows nil))
    (dotimes (_ (+ tf-gp-bench--warm tf-gp-bench--runs))
      (let* ((gc gcs-done) (spent gc-elapsed)
             (start (float-time))
             (pair (traceforge-git-patch-prepare a b))
             (mid (float-time))
             (result (traceforge-git-patch-parse pair bytes))
             (end (float-time))
             (record (list (- mid start) (- end mid) (- end start)
                           (- gcs-done gc) (- gc-elapsed spent))))
        (tf-gp-bench--verify kind n result)
        (push record rows)))
    (message "%s %d 位元組，差異 %d 位元組" kind (length a) (length bytes))
    (tf-gp-bench--report (nreverse rows))))

(defun tf-gp-bench--report (rows)
  "依 ROWS 的實測順序分開顯示兩次暖機與正式結果。"
  (let ((runs (nthcdr tf-gp-bench--warm rows)))
    (cl-loop for i from 0 for phase in '(prepare parse total) do
             (let ((values (sort (mapcar (lambda (row) (nth i row)) runs) #'<)))
               (message "%s %.3f %.3f %.3f %.3f" phase
                        (* 1000 (nth i (car rows))) (* 1000 (nth i (cadr rows)))
                        (* 1000 (nth 18 values)) (* 1000 (car (last values))))))
    (message "GC %d %.3f" (cl-loop for row in runs sum (nth 3 row))
             (* 1000 (cl-loop for row in runs sum (nth 4 row))))))

(defun tf-gp-bench--run ()
  "在隔離的原生視窗量測，使用新目錄產生兩份合成檔案。"
  (setq gc-cons-threshold (* 32 1024 1024) create-lockfiles nil message-log-max t)
  (let ((default-directory (file-name-as-directory (make-temp-file "TF-Git-Patch-" t)))
        (coding-system-for-write 'utf-8-unix)
        (code 0))
    (condition-case err
        (progn
          (message "%s" tf-gp-bench--header)
          (mapc #'tf-gp-bench--measure '(small spread all)))
      (error (message "量測失敗 %s" (error-message-string err)) (setq code 1)))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs code)))

(add-hook 'window-setup-hook #'tf-gp-bench--run 95)
