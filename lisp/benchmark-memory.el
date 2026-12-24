;;; benchmark-memory.el --- 等待 Go 量測工作集取樣 -*- lexical-binding: t; -*-
;;; code-mereology-leaf: lisp/sd-leaf-completion.md

(defun tf-benchmark-await-peak (report)
  "寫完 REPORT 後通知主控端讀取尖峰工作集，收到確認後才可正常退出。"
  (let ((deadline (+ (float-time) 10))
        (ack (concat report ".ack")))
    (write-region "" nil (concat report ".ready") nil 'silent)
    (while (not (file-exists-p ack))
      (when (> (float-time) deadline) (kill-emacs 1))
      (sleep-for 0.02))))
