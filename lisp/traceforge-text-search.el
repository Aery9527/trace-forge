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

(defun traceforge-text-search--absolute-p (path)
  "判斷 PATH 是否為完整的 Windows 磁碟機或共用路徑。"
  (and (stringp path)
       (not (string-search "\0" path))
       (string-match-p (rx bos (or (seq (in "A-Za-z") ":/")
                                   (seq "//" (+ (not (any "/?:"))) "/" (+ (not (any "/:"))))))
                       (subst-char-in-string ?\\ ?/ path))
       (not (file-remote-p path))))

(defun traceforge-text-search--representable-p (path)
  "檢查 PATH 在建立 Windows 子行程時能否以系統字碼頁往返。"
  (let ((coding (intern (format "cp%d" w32-ansi-code-page))))
    (if (coding-system-p coding)
        (equal path (decode-coding-string (encode-coding-string path coding) coding))
      (string-match-p (rx bos (* ascii) eos) path))))

(defun traceforge-text-search-directory (directory)
  "取得可供子行程使用的 DIRECTORY，路徑無法表示時回傳 nil，目錄無效時拋出 file-error。"
  (unless (and (traceforge-text-search--absolute-p directory) (file-directory-p directory))
    (signal 'file-error (list "搜尋目錄無效或不存在" directory)))
  ;; 無法原樣編碼的字元可能被換成另一個有效檔名，不能等到啟動失敗才處理。
  (if (traceforge-text-search--representable-p directory)
      directory
    (let ((short (w32-short-file-name directory)))
      (and short (traceforge-text-search--representable-p short) short))))

(provide 'traceforge-text-search)
;;; traceforge-text-search.el ends here
