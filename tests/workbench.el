;;; code-mereology-leaf: lisp/sd-leaf-workbench.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-plugins)
(require 'traceforge-workbench)

(defmacro tf-workspace (initial &rest body)
  "在原生視窗建立含兩個同名檔案的專案，INITIAL 決定是否開啟檔案，再執行 BODY。"
  (declare (indent 1))
  `(let* ((root (file-name-as-directory (make-temp-file "tf-工作台 " t)))
          (folder (expand-file-name "子目錄" root))
          (first (expand-file-name "檔案.txt" root))
          (other (expand-file-name "檔案.txt" folder))
          (menu-before menu-bar-mode) (top-before tab-bar-mode)
          (make-backup-files nil)
          (create-lockfiles nil))
     (unwind-protect
         (progn
           (make-directory folder)
           (with-temp-file first (insert "甲"))
           (with-temp-file other (insert "乙"))
           (traceforge-appearance-apply (traceforge-appearance-defaults))
           (traceforge-actions-mode 1)
           (traceforge-workbench-start root (and ,initial (find-file-noselect first)))
           ,@body)
       (traceforge-workbench-stop)
       (traceforge-actions-mode -1)
       (dolist (path (list first other))
         (when-let* ((buf (get-file-buffer path)))
           (with-current-buffer buf (set-buffer-modified-p nil))
           (kill-buffer buf)))
       (delete-directory root t))))

(defun tf-wb-key (key)
  "執行目前焦點下 KEY 的命令。"
  (let ((command (key-binding (kbd key))))
    (should (commandp command))
    (call-interactively command)))

(ert-deftest tf-workbench-layout ()
  "檔案啟動時焦點在中央，左右入口和專案樹可見。"
  (tf-workspace t
    (should (eq window-system 'w32))
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (equal buffer-file-name first))
    (should display-line-numbers)
    (should tab-line-mode)
    (should tab-bar-mode)
    (should (commandp (nth 3 (assq 'main-menu (tab-bar-format-list tab-bar-format)))))
    (should-not tool-bar-mode)
    (should-not menu-bar-mode)
    (should (equal (traceforge-workbench-tabs) (list (current-buffer))))
    (let ((windows (list traceforge-workbench--left traceforge-workbench--project
                         traceforge-workbench--editor traceforge-workbench--right)))
      (should (seq-every-p #'window-live-p windows))
      (should (apply #'< (mapcar (lambda (w) (car (window-pixel-edges w))) windows))))
    (should (string-search "檔案.txt" (format-mode-line mode-line-format)))))

(ert-deftest tf-workbench-focus ()
  "專案樹啟動、切換焦點與收合時保留工具入口。"
  (tf-workspace nil
    (should (eq major-mode 'traceforge-workbench-project-mode))
    (should (derived-mode-p 'special-mode))
    (should (equal (file-truename root) (file-truename default-directory)))
    (tf-wb-key "M-1")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (window-live-p traceforge-workbench--left))
    (should-not (window-live-p traceforge-workbench--project))
    (tf-wb-key "M-1")
    (should (eq (selected-window) traceforge-workbench--project))
    (tf-wb-key "<escape>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (window-live-p traceforge-workbench--project))
    (tf-wb-key "M-1")
    (tf-wb-key "S-<escape>")
    (should-not (window-live-p traceforge-workbench--project))))

(ert-deftest tf-workbench-project ()
  "未展開前不顯示子目錄內容，展開後以 Enter 開檔。"
  (tf-workspace nil
    (goto-char (point-min))
    (should (search-forward "子目錄" nil t))
    (should (= (how-many "檔案.txt" (point-min) (point-max)) 1))
    (tf-wb-key "<right>")
    (should (= (how-many "檔案.txt" (point-min) (point-max)) 2))
    (tf-wb-key "<down>")
    (tf-wb-key "<return>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should (equal buffer-file-name other))
    (should (equal (buffer-string) "乙"))))

(ert-deftest tf-workbench-tabs ()
  "同名檔案分開管理，重開原檔不重複，左右巡覽後可關閉至空白頁。"
  (tf-workspace t
    (let ((a (current-buffer)))
      (traceforge-workbench-open other)
      (let ((b (current-buffer)))
        (traceforge-workbench-open first)
        (should (eq a (current-buffer)))
        (should (equal (traceforge-workbench-tabs) (list a b)))
        (tf-wb-key "M-<right>")
        (should (eq b (current-buffer)))
        (tf-wb-key "M-<left>")
        (should (eq a (current-buffer)))
        (tf-wb-key "C-<f4>")
        (should-not (buffer-live-p a))
        (should (eq b (current-buffer)))
        (tf-wb-key "C-<f4>")
        (should-not (buffer-live-p b))
        (should-not (traceforge-workbench-tabs))
        (should (eq major-mode 'traceforge-workbench-welcome-mode))
        (should (string-search "Project" (buffer-string)))))))

(ert-deftest tf-workbench-close-cancel ()
  "取消或寫檔失敗時保留內容、焦點與分頁。"
  (tf-workspace t
    (goto-char (point-max))
    (insert "改")
    (let ((editor (selected-window)) (file (current-buffer)))
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'cancel)))
        (traceforge-workbench-close))
      (should (eq editor (selected-window)))
      (should (eq file (current-buffer)))
      (should (buffer-modified-p))
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'save))
                ((symbol-function 'save-buffer) (lambda (&rest _) (error "寫檔失敗"))))
        (should-error (traceforge-workbench-close)))
      (should (eq editor (selected-window)))
      (should (eq file (current-buffer)))
      (should (equal (traceforge-workbench-tabs) (list file)))
      (should (equal (buffer-string) "甲改"))
      (should (buffer-modified-p)))))

(ert-deftest tf-workbench-close-save ()
  "儲存後關閉會寫入正確檔案。"
  (tf-workspace t
    (goto-char (point-max))
    (insert "存")
    (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'save)))
      (traceforge-workbench-close))
    (should-not (traceforge-workbench-tabs))
    (with-temp-buffer
      (insert-file-contents first)
      (should (equal (string-trim-right (buffer-string)) "甲存")))))

(ert-deftest tf-workbench-close-discard ()
  "捨棄非目前分頁的修改不影響原焦點。"
  (tf-workspace t
    (let ((original (current-buffer)))
      (insert "改")
      (traceforge-workbench-open other)
      (cl-letf (((symbol-function 'traceforge-workbench--decision) (lambda (_) 'discard)))
        (traceforge-workbench-close original))
      (should-not (buffer-live-p original))
      (should (equal buffer-file-name other))
      (with-temp-buffer
        (insert-file-contents first)
        (should (equal (buffer-string) "甲"))))))

(ert-deftest tf-workbench-missing ()
  "目錄或檔案消失時顯示原因，不開啟空白新檔。"
  (tf-workspace t
    (delete-file other)
    (delete-directory folder)
    (should-error (traceforge-workbench-open other) :type 'user-error)
    (should-error (traceforge-workbench--children folder) :type 'user-error)
    (should (equal buffer-file-name first))
    (should (equal (traceforge-workbench-tabs) (list (current-buffer))))))

(ert-deftest tf-workbench-link ()
  "連結目錄不自動列舉，即使其目標為專案內的目錄。"
  (tf-workspace t
    (let ((original (symbol-function 'file-symlink-p)))
      (cl-letf (((symbol-function 'file-symlink-p)
                 (lambda (path)
                   (if (equal (directory-file-name path) folder) root (funcall original path)))))
        (should-error (traceforge-workbench--children folder) :type 'user-error)))
    (should (equal buffer-file-name first))))

(ert-deftest tf-workbench-rollback ()
  "第二個動作註冊失敗時還原版面、模式及已註冊的第一個動作。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (let ((file (get-file-buffer first))
          (register (symbol-function 'traceforge-actions-register))
          (count 0))
      (cl-letf (((symbol-function 'traceforge-actions-register)
                 (lambda (&rest args)
                   (if (= (cl-incf count) 2) (error "註冊中斷") (apply register args)))))
        (should-error (traceforge-workbench-start root file)))
      (should (= count 2))
      (should (one-window-p t))
      (should-not (traceforge-actions-find "M-1"))
      (should (eq menu-before menu-bar-mode))
      (should (eq top-before tab-bar-mode))
      (should (buffer-live-p file)))))

(ert-deftest tf-workbench-rail ()
  "左右入口都只能點擊圖示，不能點擊空白處觸發命令。"
  (tf-workspace t
    (dolist (pair (list (cons traceforge-workbench--left #'traceforge-workbench--project-button)
                        (cons traceforge-workbench--right #'traceforge-workbench--recent)))
      (with-current-buffer (window-buffer (car pair))
        (goto-char (point-min))
        (should (search-forward (if (eq (car pair) traceforge-workbench--left) "\ue8b7" "\ue8a5")))
        (should (eq (key-binding [mouse-1] nil nil (1- (point))) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point)) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point-max)) (cdr pair)))
        (should-not (eq (key-binding [mouse-1] nil nil (point-min)) (cdr pair)))))))

(ert-deftest tf-workbench-unicode-directory ()
  "一般目錄名稱超出系統字碼頁仍可展開。"
  (tf-workspace t
    (let* ((dir (expand-file-name (concat "dir" (string #x1f600)) root))
           (file (expand-file-name "a.txt" dir)))
      (make-directory dir)
      (with-temp-file file (insert "檔案"))
      (should (equal (traceforge-workbench--children dir) (list file))))))

(ert-deftest tf-workbench-junction ()
  "用暫存專案中的 Windows junction 驗證目錄邊界。"
  (tf-workspace t
    (let ((default-directory root)
          (link (expand-file-name (concat "junction" (string #x1f600)) root))
          (pwsh (or (getenv "TRACEFORGE_SHELL") (executable-find "pwsh"))))
      (should (= 0 (call-process pwsh nil nil nil "-NoProfile" "-NonInteractive" "-Command"
                                 (concat "$d=New-Item -ItemType Directory -Path target -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path ('junction'+[char]::ConvertFromUtf32(0x1f600)) -Target $d.FullName -ErrorAction Stop"))))
      (unwind-protect
          (progn
            (should (file-directory-p link))
            (should-error (traceforge-workbench--children link) :type 'user-error))
        (delete-directory link))
      (should (file-directory-p (expand-file-name "target" root)))
      (should (file-exists-p first)))))

(ert-deftest tf-workbench-compact ()
  "窄視窗保留檔案入口與可用編輯區。"
  (tf-workspace t
    (let ((width (frame-width)))
      (unwind-protect
          (progn
            (set-frame-width nil 78)
            (redisplay t)
            (should (window-live-p traceforge-workbench--left))
            (should (window-live-p traceforge-workbench--editor))
            (should (>= (window-body-width traceforge-workbench--editor) 30)))
        (set-frame-width nil width)))))

(ert-deftest tf-workbench-stop ()
  "重複停用仍保留修改並卸下按鍵與額外視窗。"
  (tf-workspace t
    (let ((file (current-buffer)))
      (insert "改")
      (traceforge-workbench-stop)
      (traceforge-workbench-stop)
      (should-not (traceforge-actions-find "M-1"))
      (should (one-window-p t))
      (should (eq menu-before menu-bar-mode))
      (should (eq top-before tab-bar-mode))
      (should (buffer-live-p file))
      (should (buffer-modified-p file))
      (should (equal (with-current-buffer file (buffer-string)) "改甲")))))

(ert-deftest tf-workbench-drive-root ()
  "磁碟機根使用完整路徑命名，建立後可用 Enter 收合和重新展開。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((drive (expand-file-name "/" root))
          (child (file-name-nondirectory (directory-file-name root)))
          (read (symbol-function 'directory-files))
          (calls 0))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (dir &rest args)
                   ;; file-equal-p 會比較存取時間，磁碟機根可能誤判。
                   (if (equal (file-name-as-directory dir) drive)
                       (progn (cl-incf calls) (list root))
                     (apply read dir args)))))
        (traceforge-workbench-start drive nil)
        (should (= calls 1))
        (should (string-search drive (buffer-string)))
        (should (string-search child (buffer-string)))
        (tf-wb-key "<return>")
        (should (= calls 1))
        (should (string-search drive (buffer-string)))
        (should-not (string-search child (buffer-string)))
        (tf-wb-key "<return>")
        (should (= calls 2))
        (should (= 1 (how-many (regexp-quote child) (point-min) (point-max))))
        (should (equal child (traceforge-workbench-display-name root)))
        (should (equal "100%" (traceforge-workbench-display-name (expand-file-name "100%" root))))
        (should (string-search child (buffer-string)))
        (should (equal drive (traceforge-workbench-display-name drive)))
        (should (string-search drive (nth 2 (assq 'project (traceforge-workbench--top)))))))))

(ert-deftest tf-workbench-root-junction ()
  "使用者指定的 junction 根可以顯示內容，有初始檔案時保持編輯焦點。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((default-directory root)
          (link (expand-file-name "root-link" root))
          (pwsh (or (getenv "TRACEFORGE_SHELL") (executable-find "pwsh"))))
      (unwind-protect
          (progn
            (should (= 0 (call-process pwsh nil nil nil "-NoProfile" "-NonInteractive" "-Command"
                                 (concat "$d=Get-ChildItem -Directory | Select-Object -First 1; "
                                         "New-Item -ItemType Junction -Path root-link -Target $d.FullName -ErrorAction Stop; "
                                         "$t=New-Item -ItemType Directory -Path target -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path root-link/other -Target $t.FullName -ErrorAction Stop; "
                                         "New-Item -ItemType Junction -Path root-link/loop -Target $d.FullName -ErrorAction Stop"))))
            (traceforge-workbench-start link nil)
            (should (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-visit)
            (should-not (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-visit)
            (dolist (name '("other" "loop"))
              (should-error (traceforge-workbench--children (expand-file-name name link))
                            :type 'user-error))
            (should (string-search "檔案.txt" (buffer-string)))
            (traceforge-workbench-stop)
            (let ((file (find-file-noselect (expand-file-name "檔案.txt" link))))
              (traceforge-workbench-start link file)
              (should (eq file (current-buffer)))
              (should (equal (buffer-string) "乙"))
              (should-not buffer-read-only)
              (traceforge-workbench-stop)
              (kill-buffer file)))
        (dolist (path (list (expand-file-name "other" folder) (expand-file-name "loop" folder) link))
          (when (file-directory-p path) (delete-directory path)))))))

(ert-deftest tf-workbench-root-unreadable ()
  "專案根無法列舉時顯示診斷，開檔仍可用。"
  (tf-workspace t
    (traceforge-workbench-stop)
    (let ((file (get-file-buffer first))
          (read (symbol-function 'directory-files)))
      (cl-letf (((symbol-function 'directory-files)
                 (lambda (dir &rest args)
                   (if (equal (file-name-as-directory dir) root) (signal 'file-error '("無權列舉"))
                     (apply read dir args)))))
        (traceforge-workbench-start root nil)
        (should (string-search "無權列舉" (buffer-string)))
        (should-not (string-search "檔案.txt" (buffer-string)))
        (traceforge-workbench-stop)
        (traceforge-workbench-start root file)
        (should (eq file (current-buffer)))
        (with-current-buffer traceforge-workbench--tree
          (should (string-search "無權列舉" (buffer-string)))
          (should-not (string-search "檔案.txt" (buffer-string)))))
      (traceforge-workbench-project)
      (traceforge-workbench-visit)
      (should (string-search "檔案.txt" (buffer-string)))
      (should-not (string-search "無權列舉" (buffer-string))))))

(ert-deftest tf-workbench-window-protection ()
  "工具視窗中的原生命令不能移除編輯區或入口，停用後還原原有參數。"
  (tf-workspace nil
    (let* ((editor traceforge-workbench--editor)
           (left traceforge-workbench--left)
           (right traceforge-workbench--right)
           (project traceforge-workbench--project))
      (execute-kbd-macro (kbd "C-x 1"))
      (should (window-live-p editor))
      (dolist (window (list project left right editor))
        (select-window window)
        (execute-kbd-macro (kbd "q"))
        (should (window-live-p window))
        (should-not (kill-buffer (window-buffer window))))
      (dolist (window (list left right editor))
        (select-window window)
        (execute-kbd-macro (kbd "C-x 0"))
        (should (window-live-p window)))
      (let ((extra (split-window editor nil 'below)))
        (select-window extra)
        (execute-kbd-macro (kbd "C-x 1"))
        (should (seq-every-p #'window-live-p (list editor left right))))
      (traceforge-workbench-focus)
      (tf-wb-key "M-1")
      (tf-wb-key "<escape>")
      (traceforge-workbench-open first)
      (traceforge-workbench-open other)
      (tf-wb-key "M-<left>")
      (should (equal buffer-file-name first))
      (tf-wb-key "C-<f4>")
      (should (equal buffer-file-name other))
      (should (eq editor (selected-window)))
      (traceforge-workbench-stop)
      (should-not (window-parameter (selected-window) 'delete-window)))))

(ert-deftest tf-workbench-parameters ()
  "正常停用和啟動失敗都還原原本視窗參數，並清除所有工具緩衝區。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let* ((editor (selected-window))
           (buffers (buffer-list))
           (original (symbol-function 'traceforge-actions-register)))
      (unwind-protect
          (progn
            (set-window-parameter editor 'delete-window #'identity)
            (set-window-parameter editor 'no-delete-other-windows 'original)
            (dolist (fail '(nil t))
              (cl-letf (((symbol-function 'traceforge-actions-register)
                         (if fail (lambda (&rest _) (error "中斷")) original)))
                (if fail (should-error (traceforge-workbench-start root nil))
                  (traceforge-workbench-start root nil)
                  (traceforge-workbench-stop)))
              (should (eq (window-parameter editor 'delete-window) #'identity))
              (should (eq (window-parameter editor 'no-delete-other-windows) 'original))
              (dolist (name '("*Project*" "*Tools*" "*Files*" "*TraceForge Home*"))
                (should (or (not (get-buffer name)) (memq (get-buffer name) buffers))))))
        (set-window-parameter editor 'delete-window nil)
        (set-window-parameter editor 'no-delete-other-windows nil)))))

(ert-deftest tf-workbench-percent ()
  "專案和檔名的百分號保留字面值。"
  (tf-workspace nil
    (traceforge-workbench-stop)
    (let ((dir (expand-file-name "100%" root)))
      (make-directory dir)
      (traceforge-workbench-start dir nil)
      (let ((label (nth 2 (assq 'project (traceforge-workbench--top)))))
        (should (string-search "100% " label)))
      (dolist (name '("a%b.md" "a%-b.md"))
        (let ((path (expand-file-name name dir)))
          (let ((coding-system-for-write 'utf-8-unix)) (with-temp-file path (insert "繁")))
          (traceforge-workbench-open path)
          (let ((status (format-mode-line mode-line-format)))
            (should (string-search (concat " " name " ") status))
            (should (string-search "1:1" status))
            (should (string-search "UTF-8" status)))
          (traceforge-workbench-close))))))

(ert-deftest tf-workbench-eol ()
  "空檔與無換行文字顯示 Windows 的預期換行，明確指定 LF 時尊重原值。"
  (tf-workspace t
    (dolist (content '("" "text" "text\n" "text\r\n"))
      (let* ((path (expand-file-name "eol.txt" root))
             (coding-system-for-write 'no-conversion)
             (lf (equal content "text\n"))
             (label (if lf " LF " " CRLF ")))
        (with-temp-file path (insert content))
        (let ((coding-system-for-write nil))
          (traceforge-workbench-open path)
          (should (string-search label (format-mode-line mode-line-format)))
          (goto-char (point-max))
          (insert "\n")
          (save-buffer)
          (should (string-search label (format-mode-line mode-line-format)))
          (with-temp-buffer
            (insert-file-contents-literally path)
            (should (equal (buffer-string) (concat content (if lf "\n" "\r\n")))))
          (traceforge-workbench-close))))))

(defun tf-workbench-settings-item ()
  "取得實際傳給原生 File 選單的設定入口，不執行動作。"
  (let (item)
    (cl-letf (((symbol-function 'x-popup-menu)
               (lambda (_ menu)
                 (setq item (assoc "Settings..." (cdr (assoc "File" (cdr menu)))))
                 nil)))
      (traceforge-workbench-menu))
    item))

(ert-deftest tf-workbench-settings ()
  "設定動作稍後才註冊時，頂欄與 File 同時出現並能開啟設定。"
  (tf-workspace t
    (let ((calls 0)
          (gear (lambda () (assq 'settings (tab-bar-format-list tab-bar-format)))))
      (should-not (funcall gear))
      (should-not (tf-workbench-settings-item))
      (unwind-protect
          (progn
            (traceforge-actions-register "ShowSettings" (lambda () (interactive) (cl-incf calls))
                                         '(:keys ("C-M-s")))
            (call-interactively (nth 3 (funcall gear)))
            (should (= calls 1))
            (cl-letf (((symbol-function 'x-popup-menu)
                       (lambda (_ menu) (cdr (assoc "Settings..." (cdr (assoc "File" (cdr menu))))))))
              (traceforge-workbench-menu))
            (should (= calls 2)))
        (traceforge-actions-unregister "ShowSettings"))
      (should-not (tf-workbench-settings-item))
      (should-not (funcall gear)))))

(defconst tf-wb-tools '(("Inspect" left "Sample.Inspect") ("Output" right "Sample.Output"))
  "測試用擴充工具入口。")

(defmacro tf-wb-extension (&rest body)
  "建立兩個外掛擁有的緩衝區並執行 BODY。"
  (declare (indent 0))
  `(tf-workspace t
     (let ((inspect (generate-new-buffer "*Inspect*"))
           (output (generate-new-buffer "*Output*")))
       (unwind-protect
           (cl-letf (((symbol-function 'traceforge-plugins-tools) (lambda () tf-wb-tools))
                     ((symbol-function 'traceforge-plugins-menu)
                      (lambda () '(("Inspect Here" "Sample.Inspect")))))
             (with-current-buffer inspect (special-mode))
             (with-current-buffer output (special-mode))
             (traceforge-actions-register
              "Sample.Inspect" (lambda () (interactive) (traceforge-workbench-toggle-tool "Inspect" inspect))
              '(:keys ("C-k C-j")))
             (traceforge-actions-register
              "Sample.Output" (lambda () (interactive) (traceforge-workbench-show-tool "Output" output)) nil)
             ,@body)
         (dolist (id '("Sample.Inspect" "Sample.Output"))
           (when (assoc id (traceforge-actions-catalog)) (traceforge-actions-unregister id)))
         (when (buffer-live-p inspect) (kill-buffer inspect))
         (when (buffer-live-p output) (kill-buffer output))))))

(defun tf-wb-rail-command (window label)
  "在 WINDOW 中依提示 LABEL 取得實際的滑鼠命令。"
  (with-current-buffer (window-buffer window)
    (save-excursion
      (goto-char (point-min))
      (when-let* ((match (text-property-search-forward 'help-echo label t)))
        (key-binding [mouse-1] nil nil (prop-match-beginning match))))))

(ert-deftest tf-workbench-plugin-left ()
  "左側入口取代 Project，Alt+1 切回專案樹，重按入口收合。"
  (tf-wb-extension
    (let ((left traceforge-workbench--left))
      (traceforge-workbench-refresh-tools)
      (traceforge-workbench-refresh-tools)
      (should (eq (selected-window) traceforge-workbench--editor))
      (should (tf-wb-rail-command left "Project"))
      (with-current-buffer (window-buffer left)
        (goto-char (point-min))
        (should (text-property-search-forward 'help-echo "Inspect" t))
        (should-not (text-property-search-forward 'help-echo "Inspect" t)))
      (should-not (tf-wb-rail-command traceforge-workbench--right "Inspect"))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (should (eq (current-buffer) inspect))
      (should-not (get-buffer-window traceforge-workbench--tree))
      (should (< (window-pixel-left) (window-pixel-left traceforge-workbench--editor)))
      (tf-wb-key "M-1")
      (should (eq (current-buffer) traceforge-workbench--tree))
      (should-not (get-buffer-window inspect))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (call-interactively (tf-wb-rail-command left "Inspect"))
      (should (eq (selected-window) traceforge-workbench--editor))
      (should-not (get-buffer-window inspect))
      (should (buffer-live-p inspect)))))

(ert-deftest tf-workbench-plugin-right ()
  "右側擴充不影響 Project，收合後焦點回到檔案。"
  (tf-wb-extension
    (traceforge-workbench-refresh-tools)
    (with-current-buffer output (setq-local header-line-format '("Fields")))
    (let ((formats (with-current-buffer output (list mode-line-format header-line-format tab-line-format))))
      (call-interactively (tf-wb-rail-command traceforge-workbench--right "Output"))
      (redisplay t)
      (should (= 0 (window-mode-line-height)))
      (should (> (window-tab-line-height) 0))
      (should (> (window-header-line-height) 0))
      (should (string-search "Output" (format-mode-line (window-parameter nil 'tab-line-format))))
      (tf-wb-key "S-<escape>")
      (should (equal formats (with-current-buffer output
                               (list mode-line-format header-line-format tab-line-format)))))
    (call-interactively (tf-wb-rail-command traceforge-workbench--right "Output"))
    (should (eq (current-buffer) output))
    (should (> (window-pixel-left) (window-pixel-left traceforge-workbench--editor)))
    (should (window-live-p traceforge-workbench--project))
    (traceforge-workbench-show-tool "Output" output)
    (should (eq (current-buffer) output))
    (tf-wb-key "S-<escape>")
    (should (eq (selected-window) traceforge-workbench--editor))
    (should-not (get-buffer-window output))
    (should (buffer-live-p output))
    (traceforge-workbench-toggle-tool "Output" output)
    (traceforge-workbench-focus)
    (traceforge-workbench-toggle-tool "Output" output)
    (should (eq (current-buffer) output))
    (traceforge-workbench-toggle-tool "Output" output)
    (should-not (get-buffer-window output))
    (should (eq traceforge-workbench--editor (selected-window)))
    (should (window-live-p traceforge-workbench--project))))

(ert-deftest tf-workbench-plugin-menu ()
  "選單與鍵盤執行同一動作，切換擴充工具時只顯示一個。"
  (tf-wb-extension
    (cl-letf (((symbol-function 'x-popup-menu)
               (lambda (_ menu) (cdr (assoc "Inspect Here" (cdr (assoc "Tools" (cdr menu))))))))
      (traceforge-workbench-menu))
    (should (eq (current-buffer) inspect))
    (traceforge-workbench-show-tool "Output" output)
    (should-not (get-buffer-window inspect))
    (should (eq (current-buffer) output))
    (tf-wb-key "C-k C-j")
    (should (eq (current-buffer) inspect))
    (should-not (get-buffer-window output))
    (traceforge-workbench-focus)
    (should (equal buffer-file-name first))))

(ert-deftest tf-workbench-plugin-invalid ()
  "未知工具和無效的內容不會改變畫面。"
  (tf-wb-extension
    (let ((windows (window-list)) (buffers (mapcar #'window-buffer (window-list))))
      (kill-buffer output)
      (should-error (traceforge-workbench-toggle-tool "Unknown" inspect) :type 'user-error)
      (should-error (traceforge-workbench-show-tool "Unknown" inspect) :type 'user-error)
      (should-error (traceforge-workbench-show-tool "Output" output) :type 'user-error)
      (should (equal windows (window-list)))
      (should (equal buffers (mapcar #'window-buffer (window-list)))))))

(ert-deftest tf-workbench-plugin-stop ()
  "工作台停用後保留外掛擁有的緩衝區。"
  (tf-wb-extension
    (traceforge-workbench-show-tool "Output" output)
    (traceforge-workbench-stop)
    (should-not (get-buffer-window output))
    (should (buffer-live-p output))
    (should-not (window-live-p traceforge-workbench--extension))))

(defun tf-workbench-run ()
  "在 Windows 原生 GUI 執行工作台測試並保存結果。"
  (prefer-coding-system 'utf-8)
  (set-frame-size nil 160 40)
  (let ((stats (ert-run-tests-batch "^tf-workbench-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-workbench-run 95)
