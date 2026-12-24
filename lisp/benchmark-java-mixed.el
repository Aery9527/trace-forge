;;; benchmark-java-mixed.el --- Java 專案與類別庫混合實作清單量測 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-java-lsp.md

(defvar tf-bj-mixed-from nil "查詢實作前在來源分頁中的位置。")

(defun tf-bj-mixed-count (total)
  "核對可見候選與回覆總數 TOTAL，從略過提示讀出類別庫筆數。"
  (unless (and (frame-parent) (eq t (frame-visible-p (selected-frame))))
    (error "實作清單未顯示"))
  (let ((text (with-current-buffer (window-buffer) (buffer-string))))
    (unless (and (string-search "Choose Implementation of Comparable (1 shown)" text)
                 (string-search "Job.java" text)
                 (string-match "\\([0-9,]+\\) library results? skipped" text))
      (error "實作清單不符 %s" text))
    (let ((count (string-to-number (string-replace "," "" (match-string 1 text)))))
      (unless (and (> count 0) (= total (1+ count)))
        (error "回覆共 %d 筆，略過 %d 筆" total count))
      count)))

(defun tf-bj-mixed-select ()
  "確認 Enter 到 Job 宣告，再以 Ctrl+Alt+左返回原分頁原位置。"
  (condition-case failure
      (let ((this-command #'ignore))
        (execute-kbd-macro [return])
        (set-buffer (window-buffer))
        (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                     (string-equal-ignore-case
                      buffer-file-name (expand-file-name "src/demo/Job.java" (traceforge-workbench-root)))
                     (= (line-number-at-pos) 2) (= (current-column) 6)
                     (equal "Job" (thing-at-point 'symbol)))
          (error "未到 Job 宣告"))
        (execute-kbd-macro (kbd "C-M-<left>"))
        (unless (and (eq (selected-window) (traceforge-workbench-editor-window))
                     (eq (window-buffer) tf-bj-source) (= (window-point) tf-bj-mixed-from))
          (error "未返回原分頁與游標位置"))
        (tf-bj-finish))
    ((error quit) (tf-bj-finish (error-message-string failure)))))

(defun tf-bj-mixed-record (raw)
  "記錄 RAW 至清單重繪的分段時間，另排程驗證選取和返回。"
  (let ((cycles (- gcs-done tf-bj-cycles)) (gc (* 1000.0 (- gc-elapsed tf-bj-gc))))
    (tf-bj-stop)
    (unless (and (= tf-bj-requests 1) (vectorp raw))
      (error "實作回覆次數或格式不符"))
    (push (list :group "mixed" :class tf-bj-class :total (length raw)
                :libraries (tf-bj-mixed-count (length raw))
                :keyMs (tf-bj-ms tf-bj-start tf-bj-key-end)
                :waitMs tf-bj-wait :responseMs tf-bj-response :gapMs tf-bj-gap
                :collections cycles :gcMs gc)
          tf-bj-samples)
    (run-at-time 0 nil #'tf-bj-mixed-select)))
