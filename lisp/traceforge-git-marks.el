;;; traceforge-git-marks.el --- Commit 的檔案與整組勾選 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'traceforge-git-query)

(cl-defstruct (traceforge-git-marks (:constructor traceforge-git-marks-create))
  "本次清單可勾選的項目及已勾選的子集。兩表都保留本次查詢的項目。"
  reverse-keys
  (available (make-hash-table :test #'equal))
  (checked (make-hash-table :test #'equal)))

(defun traceforge-git-marks--kind (row)
  "依 ROW 狀態判斷變更種類。"
  (pcase (traceforge-git-entry-xy row)
    ((or ".M" "M." "MM") 'modify)
    ((or "A." "AM") 'add)
    ((or ".D" "D.") 'delete)
    ((or "R." "RM") (and (traceforge-git-entry-original row) 'rename))))

(defun traceforge-git-marks-reason (row)
  "取得 ROW 不可勾選的原因，可勾選時回傳 nil。"
  (or (traceforge-git-entry-limited row)
      (unless (traceforge-git-marks--kind row)
        (pcase (traceforge-git-entry-xy row)
          ("??" "尚未支援勾選未追蹤檔案")
          ((or "DD" "AU" "UD" "UA" "DU" "AA" "UU") "請先解決合併衝突")
          (_ "尚未支援勾選此變更狀態")))))

(defun traceforge-git-marks--key (row)
  "取得 ROW 跨清單的識別資料，保留大小寫與更名前的名稱。"
  (list (traceforge-git-entry-path row)
        (traceforge-git-entry-original row)
        (traceforge-git-marks--kind row)))

(defun traceforge-git-marks-add (marks row before)
  "將可勾選的 ROW 加入 MARKS，沿用 BEFORE 中相符的勾選。"
  (unless (traceforge-git-marks-reason row)
    (let ((key (traceforge-git-marks--key row)))
      (unless (gethash key (traceforge-git-marks-available marks))
        (push key (traceforge-git-marks-reverse-keys marks)))
      (puthash key row (traceforge-git-marks-available marks))
      (when (and before (gethash key (traceforge-git-marks-checked before)))
        (puthash key row (traceforge-git-marks-checked marks))))))

(defun traceforge-git-marks-count (marks)
  "回傳 MARKS 的勾選數。"
  (hash-table-count (traceforge-git-marks-checked marks)))

(defun traceforge-git-marks-selected (marks)
  "依加入順序列出 MARKS 中已勾選的項目。"
  (let ((checked (traceforge-git-marks-checked marks)) rows)
    (dolist (key (traceforge-git-marks-reverse-keys marks) rows)
      (when-let* ((row (gethash key checked))) (push row rows)))))

(defun traceforge-git-marks-state (marks item)
  "取得 MARKS 的單筆或整組 ITEM 狀態，為 disabled、none、some 或 all。"
  (let ((available (traceforge-git-marks-available marks)))
    (cond
     ((eq item 'changes)
      (let ((total (hash-table-count available)) (count (traceforge-git-marks-count marks)))
        (cond ((zerop total) 'disabled) ((zerop count) 'none)
              ((= count total) 'all) (t 'some))))
     ((traceforge-git-entry-p item)
      (let ((key (traceforge-git-marks--key item)))
        (cond ((not (eq item (gethash key available))) 'disabled)
              ((gethash key (traceforge-git-marks-checked marks)) 'all)
              (t 'none))))
     (t 'disabled))))

(defun traceforge-git-marks-toggle (marks item)
  "切換 MARKS 的 ITEM，部分勾選的分組改為全選。"
  (let ((state (traceforge-git-marks-state marks item))
        (checked (traceforge-git-marks-checked marks)))
    (cond
     ((eq state 'disabled)
      (user-error "%s" (or (and (traceforge-git-entry-p item)
                                (traceforge-git-marks-reason item))
                           "沒有可勾選的項目")))
     ((eq item 'changes)
      (if (eq state 'all) (clrhash checked)
        (setf (traceforge-git-marks-checked marks)
              (copy-hash-table (traceforge-git-marks-available marks)))))
     ((eq state 'all) (remhash (traceforge-git-marks--key item) checked))
     (t (puthash (traceforge-git-marks--key item) item checked)))))

(provide 'traceforge-git-marks)
;;; traceforge-git-marks.el ends here
