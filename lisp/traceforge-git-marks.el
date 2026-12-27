;;; traceforge-git-marks.el --- Commit 的檔案與整組勾選 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-git-query)

(cl-defstruct traceforge-git-group
  "單一分組的可勾選項與已勾選子集。"
  (available (make-hash-table :test #'equal))
  (checked (make-hash-table :test #'equal)))

(cl-defstruct (traceforge-git-marks (:constructor traceforge-git-marks-create (&optional include-new)))
  "清單順序與兩組獨立勾選。INCLUDE-NEW 開放未追蹤檔案。"
  include-new reverse-keys
  (changes (make-traceforge-git-group))
  (untracked (make-traceforge-git-group)))

(defun traceforge-git-marks-kind (row)
  "依 ROW 狀態判斷變更種類。"
  (pcase (traceforge-git-entry-xy row)
    ("??" 'untracked)
    ((or ".M" "M." "MM") 'modify)
    ((or "A." "AM") 'add)
    ((or ".D" "D.") 'delete)
    ((or "R." "RM") (and (traceforge-git-entry-original row) 'rename))))

(defun traceforge-git-marks-reason (row &optional include-new)
  "取得 ROW 不可勾選的原因。INCLUDE-NEW 非空時接受有效的未追蹤檔案。"
  (or (traceforge-git-entry-limited row)
      (pcase (traceforge-git-marks-kind row)
        ('untracked
         (let ((path (traceforge-git-entry-path row)))
           (cond ((not include-new) "尚未支援勾選未追蹤檔案")
                 ((or (traceforge-git-entry-original row) (not (stringp path))
                      (string-empty-p path) (string-search "\0" path) (string-suffix-p "/" path))
                  "未追蹤路徑無效"))))
        ('nil
         (if (member (traceforge-git-entry-xy row) '("DD" "AU" "UD" "UA" "DU" "AA" "UU"))
             "請先解決合併衝突"
           "尚未支援勾選此變更狀態")))))

(defun traceforge-git-marks--key (row)
  "取得 ROW 跨清單的識別資料，保留大小寫與更名前的名稱。"
  (list (traceforge-git-entry-path row)
        (traceforge-git-entry-original row)
        (traceforge-git-marks-kind row)))

(defsubst traceforge-git-marks--group (marks key)
  "依分組代號或檔案 KEY 取得 MARKS 內的分組。"
  (if (or (eq key 'untracked) (and (consp key) (eq (nth 2 key) 'untracked)))
      (traceforge-git-marks-untracked marks)
    (traceforge-git-marks-changes marks)))

(defun traceforge-git-marks-retained-p (before row)
  "依 BEFORE 判斷最新 ROW 能否沿用勾選，包含未追蹤列。"
  (unless (traceforge-git-marks-reason row t)
    (let ((key (traceforge-git-marks--key row)))
      (gethash key (traceforge-git-group-checked (traceforge-git-marks--group before key))))))

(defun traceforge-git-marks-add (marks row before)
  "將可勾選的 ROW 加入 MARKS，沿用 BEFORE 中相符的勾選。"
  (unless (traceforge-git-marks-reason row (traceforge-git-marks-include-new marks))
    (let* ((key (traceforge-git-marks--key row))
           (group (traceforge-git-marks--group marks key))
           (available (traceforge-git-group-available group)))
      (unless (gethash key available)
        (push key (traceforge-git-marks-reverse-keys marks)))
      (puthash key row available)
      (when (and before (gethash key (traceforge-git-group-checked (traceforge-git-marks--group before key))))
        (puthash key row (traceforge-git-group-checked group))))))

(defun traceforge-git-marks-count (marks)
  "回傳 MARKS 兩組的勾選總數。"
  (+ (hash-table-count (traceforge-git-group-checked (traceforge-git-marks-changes marks)))
     (hash-table-count (traceforge-git-group-checked (traceforge-git-marks-untracked marks)))))

(defun traceforge-git-marks-selected (marks)
  "依加入順序列出 MARKS 中已勾選的項目。"
  (let ((changes (traceforge-git-group-checked (traceforge-git-marks-changes marks)))
        (new (traceforge-git-group-checked (traceforge-git-marks-untracked marks))) rows)
    (dolist (key (traceforge-git-marks-reverse-keys marks) rows)
      (when-let* ((row (gethash key (if (eq (nth 2 key) 'untracked) new changes))))
        (push row rows)))))

(defun traceforge-git-marks-state (marks item)
  "取得 MARKS 的單筆或整組 ITEM 狀態，為 disabled、none、some 或 all。"
  (let* ((key (if (traceforge-git-entry-p item) (traceforge-git-marks--key item) item))
         (group (traceforge-git-marks--group marks key))
         (available (traceforge-git-group-available group))
         (checked (traceforge-git-group-checked group)))
    (cond
     ((memq item '(changes untracked))
      (let ((total (hash-table-count available)) (count (hash-table-count checked)))
        (cond ((zerop total) 'disabled) ((zerop count) 'none)
              ((= count total) 'all) (t 'some))))
     ((or (not (traceforge-git-entry-p item)) (not (eq item (gethash key available)))) 'disabled)
     ((gethash key checked) 'all)
     (t 'none))))

(defun traceforge-git-marks-toggle (marks item)
  "切換 MARKS 的 ITEM，部分勾選的分組改為全選。"
  (let* ((state (traceforge-git-marks-state marks item))
         (key (if (traceforge-git-entry-p item) (traceforge-git-marks--key item) item))
         (group (traceforge-git-marks--group marks key))
         (checked (traceforge-git-group-checked group)))
    (cond
     ((eq state 'disabled)
      (user-error "%s" (or (and (traceforge-git-entry-p item)
                                (traceforge-git-marks-reason item (traceforge-git-marks-include-new marks)))
                           "沒有可勾選的項目")))
     ((memq item '(changes untracked))
      (if (eq state 'all) (clrhash checked)
        (setf (traceforge-git-group-checked group)
              (copy-hash-table (traceforge-git-group-available group)))))
     ((eq state 'all) (remhash key checked))
     (t (puthash key item checked)))))

(provide 'traceforge-git-marks)
;;; traceforge-git-marks.el ends here
