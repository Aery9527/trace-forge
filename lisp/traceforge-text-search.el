;;; traceforge-text-search.el --- 定位 ripgrep 與搜尋文字 -*- lexical-binding: t; -*-

(defun traceforge-text-search--target (shim)
  "讀取 Scoop 的 SHIM 路徑，只接受存在的本機 rg.exe。"
  (when (file-readable-p shim)
    (let ((coding-system-for-read 'utf-8))
      (with-temp-buffer
        (insert-file-contents shim nil 0 4096)
        (when (re-search-forward "^path[ \t]*=[ \t]*\"\\([a-zA-Z]:[/\\\\][^\"\n]+\\)\"[ \t]*$" nil t)
          (let ((path (expand-file-name (match-string 1))))
            (and (string-equal-ignore-case (file-name-nondirectory path) "rg.exe")
                 (file-regular-p path) path)))))))

(defun traceforge-text-search-program ()
  "取得 ripgrep 程式路徑，找不到時回傳 nil。"
  (when-let* ((program (executable-find "rg")))
    (or (traceforge-text-search--target (file-name-with-extension program "shim"))
        program)))

(provide 'traceforge-text-search)
;;; traceforge-text-search.el ends here
