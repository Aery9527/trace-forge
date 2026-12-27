;;; benchmark-git-content.el --- 提交前的勾選核對與資料整理 -*- lexical-binding: t; -*-
(require 'traceforge-git-content)

(defun tf-content-bench--rows ()
  "建立 8,000 筆修改與 2,000 筆更名。"
  (cl-loop for i from 1 to 10000
           for rename = (zerop (% i 5))
           collect (make-traceforge-git-entry
                    :path (format "專案/來源/檔案 %05d.txt" i)
                    :original (and rename (format "專案/來源/原檔 %05d.txt" i))
                    :xy (if rename "R." ".M"))))

(defun tf-content-bench--report (name samples)
  "列出 NAME 的首次與正式 SAMPLES 的最小、P95、最大毫秒數。"
  (let* ((values (nreverse samples))
         (sorted (sort (cddr values) #'<)))
    (unless (length= values 22) (error "樣本不足"))
    (princ (format "%s %.3f %.3f %.3f %.3f\n" name (car values)
                   (car sorted) (nth 18 sorted) (nth 19 sorted)))))

(defun tf-content-bench--check (paths expected)
  "檢查 PATHS 的位元組數、路徑數與完整輸出 EXPECTED。"
  (unless (and (not (multibyte-string-p paths)) (= 12000 (cl-count 0 paths))
               (= (length paths) (length expected)) (equal paths expected))
    (error "路徑輸出不符")))

(defun tf-content-bench--run ()
  "先量整體，另量各階段以觀察耗時分布。"
  (let* ((gc-cons-threshold (* 32 1024 1024))
         (marks (traceforge-git-marks-create))
         (rows (tf-content-bench--rows))
         (message "修正\r\n#12")
         (expected
          (encode-coding-string
           (mapconcat (lambda (row)
                        (concat (when-let* ((old (traceforge-git-entry-original row)))
                                  (concat ":(top,literal)" old "\0"))
                                ":(top,literal)" (traceforge-git-entry-path row) "\0")) rows "")
           'utf-8-unix))
         full refresh check encode)
    (dolist (row (tf-content-bench--rows)) (traceforge-git-marks-add marks row nil))
    (traceforge-git-marks-toggle marks 'changes)
    (princ (format "%s %s %s %s %s\n" emacs-version (length expected)
                   (byte-code-function-p (symbol-function 'traceforge-git-marks-add))
                   (byte-code-function-p (symbol-function 'traceforge-git-content-prepare))
                   (/ (alist-get 'rss (process-attributes (emacs-pid))) 1024.0)))
    (dotimes (_ 22)
      (let* ((start (float-time))
             (result (traceforge-git-content-prepare marks rows message)))
        (push (* 1000.0 (- (float-time) start)) full)
        (tf-content-bench--check (car result) expected)
        (unless (equal (cdr result) (encode-coding-string "修正\n#12\n" 'utf-8-unix))
          (error "訊息不符"))))
    (dotimes (_ 22)
      (let* ((start (float-time))
             (selected (traceforge-git-content--refresh marks rows))
             (a (float-time))
             (paths (traceforge-git-content--paths selected rows))
             (b (float-time))
             (bytes (traceforge-git-content--encode paths))
             (c (float-time)))
        (push (* 1000.0 (- a start)) refresh)
        (push (* 1000.0 (- b a)) check)
        (push (* 1000.0 (- c b)) encode)
        (tf-content-bench--check bytes expected)))
    (tf-content-bench--report 'prepare full)
    (tf-content-bench--report 'refresh refresh)
    (tf-content-bench--report 'paths check)
    (tf-content-bench--report 'encode encode)))

(defun tf-content-bench--add ()
  "量測一萬筆未追蹤檔案，核對每一條包含及排除規格。"
  (let* ((gc-cons-threshold (* 32 1024 1024))
         (rows (cl-loop for i from 1 to 10000
                        collect (make-traceforge-git-entry :path (format "專案/來源/檔案 %05d.txt" i) :xy "??")))
         (before (reverse (mapcar #'copy-sequence rows)))
         (expected
          (encode-coding-string
           (mapconcat (lambda (row)
                        (let ((name (traceforge-git-entry-path row)))
                          (format ":(top,literal)%s\0:(top,exclude,literal)%s/\0" name name)))
                      rows "")
           'utf-8-unix))
         samples)
    (princ (format "add-bytes %d\n" (length expected)))
    (dotimes (_ 22)
      (let* ((start (float-time))
             (bytes (traceforge-git-content-add before rows)))
        (push (* 1000.0 (- (float-time) start)) samples)
        (unless (and (not (multibyte-string-p bytes)) (equal bytes expected))
          (error "加入路徑輸出不符"))))
    (tf-content-bench--report 'add samples)))

(tf-content-bench--run)
(tf-content-bench--add)
;;; benchmark-git-content.el ends here
