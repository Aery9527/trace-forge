;;; code-mereology-leaf: lisp/sd-leaf-edit-paths.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-edit-paths)
(require 'traceforge-appearance)

(defconst tf-ep-check
  (expand-file-name "../scripts/check-edit-paths.ps1" (file-name-directory load-file-name))
  "受測腳本的完整檔名。")
(defconst tf-ep-env "TRACEFORGE_EDIT_TARGETS" "只在啟動檢查時傳入的變數。")
(defconst tf-ep-format "格式" "回報內容不合規的提示。")
(defconst tf-ep-count 32 "每次檢查的目標數量上限。")
(defconst tf-ep-expired "失效" "底層作廢且無回呼時的原因。")

(defvar tf-ep-script nil "本例傳回固定資料的本機 PowerShell 腳本。")
(defvar tf-ep-timeout 12 "本機行程逾時秒數。")

(defconst tf-ep-plan
  (make-traceforge-workspace-plan
   :label "測試" :validate #'ignore :script 'tf-ep-script :timeout 'tf-ep-timeout
   :variable "TF_EP_OTHER" :reason #'ignore :tools (lambda (_root data) (append data nil)))
  "共用檢查規格，回報一個固定的結果。")

(defun tf-ep-write (root &optional fields)
  "為 ROOT 產生模擬回報的腳本。FIELDS 指定深度和問題，預設用於模擬其他要求。"
  (let* ((count (1- (length (split-string root "/" t))))
         (reply (json-serialize (vector "ok" (or (car fields) 0) (make-vector count "")
                                        (or (cadr fields) "done"))))
         (coding-system-for-write 'utf-8-with-signature))
    (with-temp-file tf-ep-script
      (insert "#requires -Version 7.6\n[Console]::Write('" reply "')\n"))))

(defmacro tf-ep (&rest body)
  "在隔離的受信任工作台測試 BODY。"
  (declare (indent 0))
  `(let* ((base (file-name-as-directory (make-temp-file "tf-ep-" t)))
          (root (expand-file-name "測試 [A]/" base))
          (user-emacs-directory (expand-file-name "data/" base))
          (tf-ep-script (expand-file-name "檢查.ps1" base))
          (src (expand-file-name "src/" root))
          (file (expand-file-name "A.txt" src))
          (second (expand-file-name "資料 [測試] 😀.txt" root))
          (third (expand-file-name "Another Name.txt" root))
          (files (list file second third))
          (traceforge-edit-paths-script tf-ep-check)
          (process-environment (copy-sequence process-environment))
          (traceforge-trust-changed-hook nil)
          (create-lockfiles nil) (make-backup-files nil)
          events
          (receive (lambda (value reason) (push (list value reason) events)))
          buf)
     (unwind-protect
         (progn
           (setenv tf-ep-env nil)
           (make-directory src t)
           (make-directory user-emacs-directory)
           (tf-ep-write root)
           (dolist (path files) (with-temp-file path (insert "A")))
           (setq buf (find-file-noselect file))
           (traceforge-trust-update (list (cons root 'trusted)))
           (traceforge-workbench-start root buf)
           (traceforge-trust-ui-mode 1)
           (should (traceforge-trust-ui-session))
           (with-current-buffer buf ,@body))
       (when (buffer-live-p buf) (with-current-buffer buf (traceforge-workspace-cancel)))
       (traceforge-trust-ui-mode -1)
       (traceforge-workbench-stop)
       (when (buffer-live-p buf) (kill-buffer buf))
       (delete-directory base t))))

(defun tf-ep-wait (ready)
  "等待非同步結果滿足 READY，逾時視為測試失敗。"
  (let ((end (+ (float-time) 15)))
    (while (and (not (funcall ready)) (< (float-time) end))
      (accept-process-output nil 0.05))
    (should (funcall ready))))

(defun tf-ep-reject (paths &rest hints)
  "檢查 PATHS 時應只回報一次拒絕，並包含所有 HINTS。"
  (let* (replies
         (id (traceforge-edit-paths-check
              paths (lambda (items why) (push (list items why) replies)))))
    (should (or id replies))
    (tf-ep-wait (lambda () replies))
    (should (equal (mapcar #'car replies) '(nil)))
    (dolist (hint hints)
      (should (string-search hint (cadar replies))))
    (should-not (traceforge-edit-paths-cancel id))))

(ert-deftest tf-ep-callback ()
  "回呼不是函式時在查詢前報錯。"
  (should-error (traceforge-edit-paths-check nil nil) :type 'user-error))

(ert-deftest tf-ep-valid ()
  "三份合格檔案含中文、非 BMP、反斜線及不同大小寫，依序交付。"
  (tf-ep
    (let* ((input (list (subst-char-in-string ?/ ?\\ file) second (upcase third)))
           (id (traceforge-edit-paths-check input receive)))
      (should id)
      (should-not events)
      (should-not (getenv tf-ep-env))
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list (list file second (upcase third)) nil))))
      (should-not (traceforge-edit-paths-cancel id)))))

(ert-deftest tf-ep-snapshot ()
  "傳入的目標清單或字串隨後改動也不得核准未檢查的檔案。"
  (tf-ep
    (let ((input (mapcar #'copy-sequence files)))
      (should (traceforge-edit-paths-check input receive))
      (aset (car input) 0 ?X)
      (setcdr input nil)
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list files nil)))))))

(ert-deftest tf-ep-limit ()
  "接受剛好 32 份文件。"
  (tf-ep
    (let ((targets (cl-loop for i below tf-ep-count collect (format "%s%d.txt" root i))))
      (dolist (path targets) (with-temp-file path (insert "A")))
      (should (traceforge-edit-paths-check targets receive))
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list targets nil)))))))

(ert-deftest tf-ep-over ()
  "超過 32 份時指出實際數量及上限。"
  (tf-ep
    (tf-ep-reject (cl-loop for i to tf-ep-count collect (format "%s%d.txt" root i))
                  "33" (number-to-string tf-ep-count))))

(ert-deftest tf-ep-empty ()
  "空清單沒有可核准的文件。"
  (tf-ep (tf-ep-reject nil "至少")))

(ert-deftest tf-ep-invalid ()
  "檔名字串以外的元素使整批失敗。"
  (tf-ep (tf-ep-reject (list file 7) "路徑")))

(ert-deftest tf-ep-duplicate ()
  "大小寫和斜線不同仍是重複路徑。"
  (tf-ep
    (tf-ep-reject (list second (upcase (subst-char-in-string ?/ ?\\ second))) "重複")))

(ert-deftest tf-ep-large ()
  "編碼後的目標清單超出上限就不啟動行程。"
  (tf-ep
    (should-not (traceforge-edit-paths-check (list (concat root (make-string 10000 ?檔))) receive))
    (should (and (equal (mapcar #'car events) '(nil)) (string-search "長度" (cadar events))))))

(ert-deftest tf-ep-junction-and-missing ()
  "第二份經過接合點，第三份不存在，一併列出檔名與各自原因。"
  (tf-ep
    (let ((default-directory root)
          (link (concat root "alt"))
          (target (concat root "alt/A.txt"))
          (missing (concat root "gone.txt")))
      (should (zerop (call-process (getenv "TRACEFORGE_SHELL") nil nil nil
                                   "-NoProfile" "-NonInteractive" "-Command"
                                   "New-Item -Path alt -ItemType Junction -Target ([IO.DirectoryInfo]::new('src').FullName) -ErrorAction Stop")))
      (unwind-protect
          (tf-ep-reject (list file target missing) target "連結" missing "不存在")
        (delete-directory link)))))

(ert-deftest tf-ep-hard-link ()
  "目標另有專案外硬連結時整批拒絕。"
  (tf-ep
    (add-name-to-file third (expand-file-name "other.txt" base))
    (tf-ep-reject files third "硬連結")))

(ert-deftest tf-ep-source ()
  "來源不在目標清單時也要檢查。"
  (tf-ep
    (let ((buffer-file-name (concat root "absent.txt")))
      (tf-ep-reject (list third) "不存在"))))

(ert-deftest tf-ep-short ()
  "拒絕目標最後一段的實際短名。"
  (tf-ep
    (let* ((short (w32-short-file-name third))
           (part (and short (file-name-nondirectory (subst-char-in-string ?\\ ?/ short)))))
      (unless (and part (not (string-equal-ignore-case part (file-name-nondirectory third))))
        (ert-skip "測試磁碟沒有提供短檔名"))
      (tf-ep-reject (list (concat root part)) part "長檔名"))))

(ert-deftest tf-ep-unsafe ()
  "一次指出所有越界、穿越、網路、裝置、資料流及類型錯誤。"
  (tf-ep
    (let ((paths (list (concat (directory-file-name root) "2/A.txt") (concat root "../A.txt")
                       "//server/share/A.txt" "//?/C:/A.txt" (concat root "NUL.txt")
                       (concat file ":stream") (concat root "directory") "relative.txt")))
      (make-directory (concat root "directory"))
      (apply #'tf-ep-reject paths paths))))

(ert-deftest tf-ep-preview ()
  "專案內有安全預覽位置時即使不編輯該位置也不能核准。"
  (tf-ep
    (traceforge-trust-update (list (cons (concat root "private/") 'preview)))
    (tf-ep-reject files "預覽")))

(ert-deftest tf-ep-busy ()
  "一般檢查進行中立即回報忙碌，保留原檢查。"
  (tf-ep
    (traceforge-workspace-check tf-ep-plan receive)
    (let (busy)
      (should-not (traceforge-edit-paths-check
                   files (lambda (result why) (setq busy (list result why)))))
      (should (and (not (car busy)) (stringp (cadr busy)) (string-search "忙碌" (cadr busy))))
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list (list root "done") nil)))))))

(ert-deftest tf-ep-retry ()
  "同步失敗回呼可重試，無殘留環境變數及錯誤的識別物件。"
  (tf-ep
    (let ((traceforge-edit-paths-script nil) retry failures)
      (should-not
       (traceforge-edit-paths-check
        files (lambda (value why)
                (push (list value why (getenv tf-ep-env)) failures)
                (setq traceforge-edit-paths-script tf-ep-check
                      retry (traceforge-edit-paths-check files receive)))))
      (should (and retry (= (length failures) 1) (not (caar failures))
                   (string-search "腳本" (cadar failures)) (not (caddar failures))))
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list files nil)))))))

(ert-deftest tf-ep-cancel ()
  "從其他分頁取消後可再次要求，舊識別物件不能取消新檢查。"
  (tf-ep
    (let ((old (traceforge-edit-paths-check files receive)))
      (should old)
      (with-temp-buffer (should (eq t (traceforge-edit-paths-cancel old))))
      (should (traceforge-edit-paths-check (list third) receive))
      (should-not (traceforge-edit-paths-cancel old))
      (should-not (traceforge-edit-paths-cancel nil))
      (should-not (traceforge-edit-paths-cancel 'other))
      (tf-ep-wait (lambda () events))
      (should (equal events (list (list (list third) nil)))))))

(ert-deftest tf-ep-replaced ()
  "被一般檢查取代時，原要求也會得到一次失敗通知。"
  (tf-ep
    (let ((traceforge-edit-paths--timeout 2) other)
      (should (traceforge-edit-paths-check files receive))
      (traceforge-workspace-check tf-ep-plan (lambda (data _) (setq other data)))
      (tf-ep-wait (lambda () (and events other)))
      (should (equal other (list root "done")))
      (should (equal (mapcar #'car events) '(nil)))
      (should (string-search tf-ep-expired (cadar events))))))

(ert-deftest tf-ep-cancel-after-replace ()
  "被取代後仍能取消失效通知，不會取消後來的檢查。"
  (tf-ep
    (let* ((traceforge-edit-paths--timeout 1)
           (id (traceforge-edit-paths-check files receive)) other)
      (should id)
      (traceforge-workspace-check tf-ep-plan (lambda (data _) (setq other data)))
      (should (eq t (traceforge-edit-paths-cancel id)))
      (tf-ep-wait (lambda () other))
      (should (equal other (list root "done")))
      (sleep-for 2.1)
      (should-not events))))

(ert-deftest tf-ep-revoke ()
  "信任撤銷後不可交付成功，也不可無限等待。"
  (tf-ep
    (let ((traceforge-edit-paths--timeout 3))
      (should (traceforge-edit-paths-check files receive))
      (traceforge-trust-update (list (cons root 'preview)))
      (tf-ep-wait (lambda () events))
      (should (equal (mapcar #'car events) '(nil)))
      (should (string-search tf-ep-expired (cadar events))))))

(ert-deftest tf-ep-close ()
  "關閉來源後仍交付一次失敗。"
  (tf-ep
    (let ((traceforge-edit-paths--timeout 1))
      (should (traceforge-edit-paths-check files receive))
      (kill-buffer buf)
      (tf-ep-wait (lambda () events))
      (should (equal (mapcar #'car events) '(nil)))
      (should (string-search tf-ep-expired (cadar events))))))

(ert-deftest tf-ep-timeout ()
  "腳本逾時回報後，外層期限不得重複通知。"
  (tf-ep
    (let ((traceforge-edit-paths--timeout 0.1)
          (traceforge-edit-paths-script tf-ep-script))
      (with-temp-file tf-ep-script (insert "Start-Sleep -Seconds 5"))
      (should (traceforge-edit-paths-check files receive))
      (tf-ep-wait (lambda () events))
      (sleep-for 1.2)
      (should (equal (mapcar #'car events) '(nil)))
      (should (string-search "逾時" (cadar events))))))

(defmacro tf-ep-report (name depth issues)
  "為 NAME 建立拒絕測試，驗證 DEPTH 及 ISSUES 的格式。"
  `(ert-deftest ,name ()
     "收到不合規的檢查結果即拒絕整批。"
     (tf-ep
       (tf-ep-write root (list ,depth ,issues))
       (let ((traceforge-edit-paths-script tf-ep-script))
         (tf-ep-reject files tf-ep-format)))))

(tf-ep-report tf-ep-depth 1 [])
(tf-ep-report tf-ep-unknown 0 [[0 "unrecognized"]])
(tf-ep-report tf-ep-repeat 0 [[1 "missing"] [1 "type"]])
(tf-ep-report tf-ep-range 0 [[3 "missing"]])
(tf-ep-report tf-ep-negative 0 [[-1 "missing"]])
(tf-ep-report tf-ep-shape 0 [[2 "link" 1]])
(tf-ep-report tf-ep-type 0 "bad")


(defun tf-ep-run ()
  "在 Windows 原生 GUI 執行編輯路徑檢查測試。"
  (prefer-coding-system 'utf-8)
  (setq message-log-max t vc-handled-backends nil)
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (set-frame-size nil 150 42)
  (let ((stats (ert-run-tests-batch "^tf-ep-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-ep-run 95)
