;;; traceforge-run-python.el --- Python 檔案執行設定 -*- lexical-binding: t; -*-

(require 'subr-x)

(defun traceforge-run-python--path (path source)
  "核對 SOURCE 提供的 PATH，回傳本機絕對路徑。"
  (unless (and (stringp path) (string-match-p "\\`[a-zA-Z]:[/\\\\]" path)
               (not (string-search "\0" path)))
    (user-error "%s 需要本機完整路徑 %s" source path))
  (expand-file-name path))

(defun traceforge-run-python--script (root file)
  "確認 FILE 是 ROOT 內的 Python 腳本。"
  (let ((script (traceforge-run-python--path file "Python 檔案")))
    (unless (and (string-suffix-p ".py" script t)
                 (string-prefix-p root script t)
                 (file-directory-p root)
                 (file-regular-p script))
      (user-error "請選擇專案內現有的 .py 檔案 %s" file))
    script))

(defun traceforge-run-python--venv (root folder)
  "從 FOLDER 向上找最近的虛擬環境目錄，包含 ROOT。"
  (let (found)
    (while (and folder (not found))
      (let ((candidate (expand-file-name ".venv" folder)))
        (when (file-directory-p candidate) (setq found candidate)))
      (setq folder (unless (string-equal-ignore-case folder root)
                     (file-name-parent-directory folder))))
    found))

(defun traceforge-run-python--interpreter (venv)
  "優先選用 VENV，否則按環境設定取得直譯器及來源。"
  (let* ((custom (getenv "TRACEFORGE_PYTHON"))
         (configured (and custom (not (string-empty-p custom))))
         (source (cond (venv ".venv") (configured "TRACEFORGE_PYTHON") (t "Python 3.12")))
         (program (cond
                   (venv (expand-file-name "Scripts/python.exe" venv))
                   (configured (traceforge-run-python--path custom source))
                   (t (expand-file-name "Programs/Python/Python312/python.exe"
                                        (traceforge-run-python--path (getenv "LOCALAPPDATA")
                                                                     "LOCALAPPDATA"))))))
    (unless (and (string-suffix-p ".exe" program t) (file-regular-p program))
      (user-error "%s 找不到可用的 Python 直譯器 %s" source program))
    (list :program program :source source)))

(defun traceforge-run-python--environment (root)
  "建立 UTF-8 主控台設定，在原有模組搜尋路徑之前加入 ROOT。"
  (when (string-search ";" root)
    (user-error "專案根目錄含分號，無法加入 PYTHONPATH %s" root))
  (let ((path (getenv "PYTHONPATH")))
    (list "PYTHONUNBUFFERED=1" "PYTHONIOENCODING=utf-8"
          (concat "PYTHONPATH=" (subst-char-in-string ?/ ?\\ (directory-file-name root))
                  (when (and path (not (string-empty-p path))) (concat ";" path))))))

(defun traceforge-run-python-configuration (root file)
  "為工作台 ROOT 內的 FILE 建立執行設定。由呼叫端確認信任和儲存。"
  (let* ((base (file-name-as-directory (traceforge-run-python--path root "專案")))
         (script (traceforge-run-python--script base file))
         (folder (file-name-directory script))
         (venv (traceforge-run-python--venv base folder)))
    (append (traceforge-run-python--interpreter venv)
            (list :directory folder :arguments (list (subst-char-in-string ?/ ?\\ script))
                  :environment (traceforge-run-python--environment base)))))

(provide 'traceforge-run-python)
;;; traceforge-run-python.el ends here
