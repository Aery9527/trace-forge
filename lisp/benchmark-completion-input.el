;;; benchmark-completion-input.el --- 經由命令迴圈量測補全操作 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-completion.md

(cl-defstruct tf-input
  "各欄皆必填。BEGIN 接收階段，RECORD 核對選取索引，FINISH 可帶錯誤說明。"
  begin record finish)

(defvar tf-input-probe nil "本次量測的回呼。")
(defvar tf-input-steps nil "尚未送出的操作。")
(defvar tf-input-active nil "目前的階段、單一事件、目標命令及預期選取索引。")
(defvar tf-input-waiting nil "目標命令已完成，正在等候自動補全。")

(defun tf-input-complete ()
  "在實際操作完成後取樣，讓命令迴圈處理下一項。"
  (let ((step tf-input-active))
    (setq tf-input-active nil tf-input-waiting nil)
    (if (eq (car step) 'reset)
        (progn
          (when company-candidates (error "清單未關閉"))
          (redisplay t))
      (funcall (tf-input-record tf-input-probe) (nth 3 step)))
    (run-at-time 0 nil #'tf-input-next)))

(defun tf-input-fail (failure)
  "回報量測 FAILURE，不再送出按鍵。"
  (funcall (tf-input-finish tf-input-probe) (error-message-string failure)))

(defun tf-input-shown (_state)
  "等工作台的自動查詢返回後才檢查候選並取樣。"
  (when tf-input-waiting
    (condition-case failure
        (tf-input-complete)
      ((error quit) (tf-input-fail failure)))))

(defun tf-input-after ()
  "在編輯區最後一個命令完成掛鉤核對命令與事件。"
  (when tf-input-active
    (condition-case failure
        (progn
          (unless (and (eq this-command (nth 2 tf-input-active))
                       (eq last-command-event (nth 1 tf-input-active)))
            (error "非預期的命令或事件 %S %S" this-command last-command-event))
          (when (and (eq (car tf-input-active) 'firstAuto) (featurep 'company))
            (error "輸入時過早載入補全"))
          (if (memq (car tf-input-active) '(firstAuto auto))
              (setq tf-input-waiting t)
            (tf-input-complete)))
      ((error quit) (tf-input-fail failure)))))

(defun tf-input-send (step)
  "開始計時後只排入 STEP 的單一事件，不以鍵盤巨集重複執行前一命令的掛鉤。"
  (unless (and (not unread-command-events) (not tf-input-active)
               (frame-focus-state) (eq (selected-window) (traceforge-workbench-editor-window)))
    (error "編輯區未就緒或仍有輸入待處理"))
  (when (memq (car step) '(firstAuto auto))
    (delete-char -1)
    (redisplay t))
  (let ((events (list (nth 1 step))))
    (setq tf-input-active step)
    (funcall (tf-input-begin tf-input-probe) (car step))
    (setq unread-command-events events)))

(defun tf-input-next ()
  "回到命令迴圈後才送下一鍵或回報結果。"
  (condition-case failure
      (if tf-input-steps (tf-input-send (pop tf-input-steps))
        (funcall (tf-input-finish tf-input-probe)))
    ((error quit) (tf-input-fail failure))))

(defun tf-input-manual (character)
  "手動開啟兩次後移動選取，續打 CHARACTER 並取消。"
  (let ((key (aref (kbd "M-,") 0)))
    `((firstManual ,key traceforge-code-complete 0)
      (reset escape company-abort)
      (manual ,key traceforge-code-complete 0)
      (down down company-select-next 1)
      (up up company-select-previous 0)
      (pageDown next company-next-page 2)
      (pageUp prior company-previous-page 0)
      (type ,character self-insert-command 0)
      (cancel escape company-abort nil))))

(defun tf-input-run (probe auto character)
  "以 PROBE 量測 AUTO 指定的自動或手動流程。CHARACTER 為自動觸發或續打字元。"
  (setq tf-input-probe probe
        tf-input-steps (if auto
                           `((firstAuto ,character self-insert-command 0)
                             (reset escape company-abort)
                             (auto ,character self-insert-command 0))
                         (tf-input-manual character)))
  (when auto (advice-add 'traceforge-code--auto :after #'tf-input-shown))
  (add-hook 'post-command-hook #'tf-input-after 100 t)
  (tf-input-next))
