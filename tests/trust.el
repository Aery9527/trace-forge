;;; code-mereology-leaf: lisp/sd-leaf-trust.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-trust)

(defconst tf-trust-base "C:/工作 [1]/" "共用的上層目錄。")
(defconst tf-trust-project "C:/工作 [1]/App A/" "測試專案目錄。")
(defconst tf-trust-child "C:/工作 [1]/App A/src/" "專案下的子目錄。")
(defconst tf-trust-file "C:/工作 [1]/App A/src/中.go" "子目錄的檔案。")
(defconst tf-trust-alias "c:\\工作 [1]\\APP a" "同一目錄的另一種寫法。")
(defconst tf-trust-unc "\\\\server\\share\\project" "不得存取的網路共用。")
(defconst tf-trust-test-file load-file-name "本測試檔，供獨立工作階段載入。")

(defconst tf-trust-home "D:/Homes/A/" "Emacs 的家目錄。")
(defconst tf-trust-profile "C:/Users/A/" "Windows 的家目錄。")
(defconst tf-trust-guard "trust.guard" "專用鎖對應的檔名。")

(defmacro tf-with-trust (&rest body)
  "在隔離的使用者資料夾內執行 BODY。"
  (declare (indent 0))
  `(let* ((user-emacs-directory (file-name-as-directory (make-temp-file "TF-Trust-" t)))
          (process-environment (copy-sequence process-environment))
          (traceforge-trust-changed-hook nil)
          (path (expand-file-name "trust.json" user-emacs-directory)))
     (setenv "HOME" tf-trust-home)
     (setenv "USERPROFILE" tf-trust-profile)
     (unwind-protect (progn ,@body)
       (delete-directory user-emacs-directory t))))

(defun tf-trust-put (dir state)
  "對 DIR 明確設定 STATE。"
  (traceforge-trust-update (list (cons dir state))))

(defun tf-trust-raw (file)
  "取得 FILE 未解碼的原始內容。"
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (buffer-string)))

(ert-deftest tf-trust-absent ()
  "未知位置不寫入任何選擇。"
  (tf-with-trust
    (should-not (traceforge-trust-choice tf-trust-project))
    (should-not (traceforge-trust-locations))
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-allowed ()
  "可記錄的範圍與實際更新一致，子目錄與名稱相似的同層目錄不受誤限。"
  (tf-with-trust
    (dolist (dir (list tf-trust-project tf-trust-alias "C:/Users/A/work" "D:\\Homes\\A\\src\\" "D:/Homes/AB"))
      (should (eq t (traceforge-trust-allowed-p dir)))
      (should (tf-trust-put dir 'trusted))
      (should (tf-trust-put dir nil)))
    (dolist (dir (list tf-trust-home tf-trust-profile tf-trust-unc "C:/" "D:\\"
                       "c:\\USERS\\a" "C:/users/" "D:/homes" "d:\\homes\\A"))
      (should-not (traceforge-trust-allowed-p dir))
      (should-error (tf-trust-put dir 'trusted) :type 'user-error))))

(ert-deftest tf-trust-allowed-invalid ()
  "不完整或非法的目錄須回報輸入錯誤。"
  (tf-with-trust
    (dolist (dir '(nil 3 "" "C:relative" "project" "C:/a/../b" "//server" "//?/C:/x" "\\\\.\\C:\\x" "C:/bad."))
      (should-error (traceforge-trust-allowed-p dir) :type 'user-error))
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-allowed-passive ()
  "判斷可否記錄只使用路徑與環境變數，不讀取記錄、探查目標或開啟行程。"
  (tf-with-trust
    (let ((reject (lambda (&rest args) (ert-fail args))))
      (cl-letf (((symbol-function 'traceforge-trust-locations) reject)
                ((symbol-function 'file-attributes) reject)
                ((symbol-function 'file-truename) reject)
                ((symbol-function 'file-exists-p) reject)
                ((symbol-function 'file-directory-p) reject)
                ((symbol-function 'insert-file-contents) reject)
                ((symbol-function 'insert-file-contents-literally) reject)
                ((symbol-function 'make-process) reject)
                ((symbol-function 'call-process) reject)
                ((symbol-function 'start-process) reject)
                ((symbol-function 'process-file) reject))
        (should (traceforge-trust-allowed-p tf-trust-project))
        (should-not (traceforge-trust-allowed-p tf-trust-unc))
        (should-not (traceforge-trust-allowed-p tf-trust-home))))
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-parent ()
  "只提供可獨立信任的上層目錄。"
  (tf-with-trust
    (should (equal tf-trust-base (traceforge-trust-parent tf-trust-project)))
    (should (equal "C:/Users/A/work/" (traceforge-trust-parent "C:\\Users\\A\\work\\proj")))
    (dolist (dir '("C:/" "C:/work" "C:/Users/A/proj/" "D:/Homes/A/Work/" "C:/Users/B/"))
      (should-not (traceforge-trust-parent dir)))))

(ert-deftest tf-trust-no-broad-grant ()
  "家目錄與其祖先只能選預覽，非法更新整批拒絕。"
  (tf-with-trust
    (dolist (dir (list tf-trust-home tf-trust-profile "c:/USERS/" "D:/Homes" "C:/"))
      (should-error (traceforge-trust-update (list (cons tf-trust-file 'preview)
                                                   (cons dir 'trusted))) :type 'user-error)
      (should-not (file-exists-p path))
      (should (tf-trust-put dir 'preview))
      (should (eq (car (traceforge-trust-choice dir)) 'preview))
      (should (tf-trust-put dir nil))
      (should-not (traceforge-trust-choice dir))
      (delete-file path))))

(ert-deftest tf-trust-independent-homes ()
  "任一個家目錄無效時仍採用另一個有效設定。"
  (tf-with-trust
    (dolist (value '(nil "" "abc" "C:relative" "/work/" "//server/share"))
      (setenv "HOME" value)
      (should-not (traceforge-trust-parent "C:/Users/A/proj/"))
      (should (equal tf-trust-home (traceforge-trust-parent "D:/Homes/A/sub"))))
    (setenv "HOME" tf-trust-home)
    (setenv "USERPROFILE" nil)
    (should-not (traceforge-trust-parent "D:/Homes/A/sub"))
    (should (equal tf-trust-profile (traceforge-trust-parent "C:/Users/A/proj")))))

(ert-deftest tf-trust-moved-home ()
  "舊記錄遇到新家目錄時不授權，仍可列出與移除。"
  (tf-with-trust
    (setenv "USERPROFILE" nil)
    (should (tf-trust-put tf-trust-profile 'trusted))
    (setenv "USERPROFILE" tf-trust-profile)
    (should-not (traceforge-trust-choice "C:/Users/A/proj"))
    (should (tf-trust-put tf-trust-base 'preview))
    (should (equal 'trusted (cdr (assoc tf-trust-profile (traceforge-trust-locations)))))
    (should (tf-trust-put tf-trust-profile nil))
    (should-not (assoc tf-trust-profile (traceforge-trust-locations)))))

(ert-deftest tf-trust-invalid ()
  "裝置、相對路徑與不合法的路徑區段在每個入口都拒絕。"
  (tf-with-trust
    (dolist (dir '(nil 3 "" "C:" "C:foo" "relative" "/a" "1:/x" "C:/a//b"
                   "//?/C:/x/" "//./C:/x/" "\\\\?\\C:\\x" "\\\\.\\C:\\x" "//server"
                   "C:/a/../b" "C:/./b" "C:/x." "C:/a /b" "C:/a:b" "C:/a?" "C:/*"
                   "C:/a|" "C:/a>" "C:/<" "C:/\"" "C:/a\n" "C:/\0b" "C:/a\177"))
      (should-error (traceforge-trust-choice dir) :type 'user-error)
      (should-error (traceforge-trust-parent dir) :type 'user-error)
      (should-error (tf-trust-put dir 'preview) :type 'user-error))
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-unc ()
  "網路共用只接受安全預覽查詢。"
  (tf-with-trust
    (should (equal '(preview) (traceforge-trust-choice tf-trust-unc)))
    (should-not (traceforge-trust-parent tf-trust-unc))
    (should-error (tf-trust-put tf-trust-unc 'preview) :type 'user-error)
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-nearest ()
  "最近的明確記錄優先，區分完整目錄邊界，移除後恢復繼承。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'preview))
    (should (tf-trust-put tf-trust-child 'trusted))
    (should (tf-trust-put tf-trust-base 'trusted))
    (should (equal (cons 'trusted tf-trust-base) (traceforge-trust-choice "C:/工作 [1]/App AB")))
    (should (equal (cons 'preview tf-trust-project) (traceforge-trust-choice tf-trust-alias)))
    (should (equal (cons 'trusted tf-trust-child) (traceforge-trust-choice tf-trust-file)))
    (should (tf-trust-put tf-trust-child nil))
    (should (equal (cons 'preview tf-trust-project) (traceforge-trust-choice tf-trust-file)))
    (should (tf-trust-put tf-trust-alias nil))
    (should (equal (cons 'trusted tf-trust-base) (traceforge-trust-choice tf-trust-file)))))

(defun tf-trust-watch-path (fn)
  "包裝 FN，若對測試專案或網路共用進行存取則記下違規。"
  (lambda (name &rest args)
    (when (and (stringp name) (or (string-match-p "工作 \\[1\\]" name)
                                  (string-match-p "server" name)))
      (ert-fail (list 'unexpected-access name)))
    (apply fn name args)))

(ert-deftest tf-trust-passive ()
  "讀取記錄時不探查目標位置或建立子行程。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (let ((reject (lambda (&rest args) (ert-fail args))))
      (cl-letf (((symbol-function 'file-attributes) (tf-trust-watch-path (symbol-function 'file-attributes)))
                ((symbol-function 'file-truename) (tf-trust-watch-path (symbol-function 'file-truename)))
                ((symbol-function 'file-exists-p) (tf-trust-watch-path (symbol-function 'file-exists-p)))
                ((symbol-function 'file-directory-p) (tf-trust-watch-path (symbol-function 'file-directory-p)))
                ((symbol-function 'make-process) reject)
                ((symbol-function 'call-process) reject)
                ((symbol-function 'start-process) reject)
                ((symbol-function 'process-file) reject))
        (should (equal '(preview) (traceforge-trust-choice tf-trust-unc)))
        (should (equal (cons 'trusted tf-trust-project) (traceforge-trust-choice tf-trust-file)))))))

(ert-deftest tf-trust-persistence ()
  "固定版本及 UTF-8 格式，外部更新與移除不受舊讀值影響。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (should (equal (vector 1 (vector (vector tf-trust-project "trusted")))
                   (json-parse-string (tf-trust-raw path))))
    (let ((coding-system-for-write 'utf-8-unix))
      (with-temp-file path (insert "[1,[[\"C:/工作 [1]/App A/\",\"preview\"]]]")))
    (should (equal (cons 'preview tf-trust-project) (traceforge-trust-choice tf-trust-file)))
    (delete-file path)
    (should-not (traceforge-trust-choice tf-trust-file))))

(ert-deftest tf-trust-noop ()
  "沒有異動時不寫入、不通知，保留原大小寫。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (let ((raw (tf-trust-raw path)) writes notifications)
      (push (lambda () (setq notifications t)) traceforge-trust-changed-hook)
      (cl-letf (((symbol-function 'rename-file) (lambda (&rest _) (setq writes t))))
        (should-not (tf-trust-put tf-trust-alias 'trusted))
        (should-not (tf-trust-put tf-trust-child nil))
        (should-not (traceforge-trust-update nil)))
      (should-not writes)
      (should-not notifications)
      (should (equal raw (tf-trust-raw path)))
      (should (equal (list (cons tf-trust-project 'trusted)) (traceforge-trust-locations))))))

(ert-deftest tf-trust-batch ()
  "整批驗證後更新，不接受重複路徑或格式錯誤的選擇。"
  (tf-with-trust
    (should (traceforge-trust-update (list (cons tf-trust-project 'trusted)
                                           (cons tf-trust-child 'preview))))
    (let ((raw (tf-trust-raw path)))
      (dolist (bad (list 'foo "path" '(nil) '(3) '(("C:/a" . "trusted"))
                         '(("C:/a" . other)) '(("C:/a" . preview) . 2)
                         (list (cons tf-trust-project nil) (cons tf-trust-alias 'trusted))
                         (list (cons tf-trust-project nil) (cons tf-trust-unc nil))))
        (should-error (traceforge-trust-update bad) :type 'user-error)
        (should (equal raw (tf-trust-raw path)))))
    (should (traceforge-trust-update (list (cons tf-trust-alias 'preview)
                                           (cons tf-trust-child nil))))
    (should (= 1 (length (traceforge-trust-locations))))
    (should (eq 'preview (car (traceforge-trust-choice tf-trust-file))))))

(defconst tf-trust-invalid-data
  (list "" "[1,[]] garbage" "[2,[]]" "[1.0,[]]" "[1,null]" "[1,{}]" "[1,[],[]]"
        "[1,[[\"C:/x/\",\"trusted\"],[\"c:/X/\",\"preview\"]]]"
        "[1,[[\"C:/x/\"]]]" "[1,[[\"C:/x/\",true]]]" "[1,[[null,\"preview\"]]]"
        "[1,[[\"C:/x/\",\"yes\"]]]" "[1,[[\"//host/share/\",\"trusted\"]]]"
        "[1,[[\"C:/../bad\",\"trusted\"]]]"
        (concat "[1,[[\"C:/" (unibyte-string 255) "/\",\"trusted\"]]]"))
  "損壞的內容、版本、記錄與錯誤編碼。")

(defun tf-trust-reject-disk (path)
  "不可用的 PATH 在每次查詢都提示，拒絕列舉與寫入。"
  (let (warnings)
    (cl-letf (((symbol-function 'message)
               (lambda (fmt &rest args) (push (apply #'format fmt args) warnings))))
      (dotimes (_ 2)
        (should (equal '(preview) (traceforge-trust-choice tf-trust-file)))))
    (should (= 2 (seq-count (lambda (s) (and (string-search path s)
                                             (string-match-p "修復.*移走" s))) warnings))))
  (should-error (traceforge-trust-locations) :type 'user-error)
  (let ((failure (should-error (tf-trust-put tf-trust-file 'trusted) :type 'user-error)))
    (should (string-search path (error-message-string failure)))))

(ert-deftest tf-trust-corrupt ()
  "損壞時不沿用上次信任，也不覆寫原檔。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'trusted))
    (dolist (raw tf-trust-invalid-data)
      (let ((coding-system-for-write 'no-conversion))
        (write-region raw nil path nil 'silent))
      (tf-trust-reject-disk path)
      (should (equal raw (tf-trust-raw path))))))

(ert-deftest tf-trust-unreadable ()
  "記錄不是一般檔案時不得當成未曾保存。"
  (tf-with-trust
    (make-directory path)
    (tf-trust-reject-disk path)
    (should (file-directory-p path))))

(defun tf-trust-unlocked ()
  "確認沒有殘留鎖及暫存檔。"
  (should-not (file-locked-p (expand-file-name tf-trust-guard user-emacs-directory)))
  (should (equal '("trust.json") (directory-files user-emacs-directory nil directory-files-no-dot-files-regexp))))

(defun tf-trust-save-error (path)
  "保存失敗時 PATH 的內容與通知狀態不變。"
  (let ((raw (tf-trust-raw path)) notified)
    (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
    (let ((failure (should-error (tf-trust-put tf-trust-base 'trusted) :type 'user-error)))
      (should (string-search user-emacs-directory (error-message-string failure))))
    (should-not notified)
    (should (equal raw (tf-trust-raw path)))
    (tf-trust-unlocked)))

(ert-deftest tf-trust-readonly ()
  "唯讀的原檔仍保留其屬性。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'preview))
    (let ((mode (file-modes path)))
      (unwind-protect
          (progn
            (set-file-modes path #o444)
            (should-not (file-writable-p path))
            (tf-trust-save-error path)
            (should-not (file-writable-p path)))
        (set-file-modes path mode)))))

(ert-deftest tf-trust-replace-error ()
  "同目錄改名失敗，保留原內容並清理暫存檔及鎖。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'preview))
    (let (attempt)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (from to &optional _)
                   (setq attempt (list (file-name-directory from) to))
                   (signal 'file-error '("寫入失敗")))))
        (tf-trust-save-error path))
      (should (equal (list user-emacs-directory path) attempt)))))

(ert-deftest tf-trust-notify ()
  "保存解鎖後通知，個別錯誤或中止仍會提示並繼續。"
  (tf-with-trust
    (let (result warnings)
      (setq traceforge-trust-changed-hook
            (list (lambda () (error "模擬錯誤")) (lambda () (signal 'quit nil))
                  (lambda () (tf-trust-unlocked)
                    (push (traceforge-trust-choice tf-trust-file) result))))
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args) (push (apply #'format fmt args) warnings))))
        (should (tf-trust-put tf-trust-project 'trusted)))
      (should (equal result (list (cons 'trusted tf-trust-project))))
      (should (>= (length warnings) 2)))))

(ert-deftest tf-trust-interrupted ()
  "替換成功後立即收到中止，撤銷仍保存、解鎖並通知。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (let ((replace (symbol-function 'rename-file)) notified requested)
      (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest args)
                   (prog1 (apply replace args) (setq requested t quit-flag t)))))
        ;; 讓延後的中止在處理範圍內送達，避免 ERT 跳過後面的斷言。
        (condition-case nil (progn (tf-trust-put tf-trust-project nil) (sit-for 0)) (quit nil)))
      (should requested)
      (should notified)
      (tf-trust-unlocked)
      (should-not (traceforge-trust-choice tf-trust-file)))))

(ert-deftest tf-trust-unlock-warning ()
  "解鎖失敗時仍回報保存成功並通知。"
  (tf-with-trust
    (let ((release (symbol-function 'unlock-file)) notified warnings)
      (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
      (cl-letf (((symbol-function 'unlock-file)
                 (lambda (guard) (funcall release guard) (error "模擬解鎖錯誤")))
                ((symbol-function 'message)
                 (lambda (fmt &rest args) (push (apply #'format fmt args) warnings))))
        (should (tf-trust-put tf-trust-base 'trusted)))
      (should notified)
      (should (seq-some (lambda (s) (string-search "模擬解鎖錯誤" s)) warnings))
      (should (file-exists-p path)))))

(ert-deftest tf-trust-relock ()
  "上次解鎖失敗後，本工作階段仍能撤銷信任並解鎖。"
  (tf-with-trust
    (let ((guard (expand-file-name tf-trust-guard user-emacs-directory)))
      (unwind-protect
          (progn
            (cl-letf (((symbol-function 'unlock-file) #'ignore))
              (should (tf-trust-put tf-trust-project 'trusted)))
            (should (eq t (file-locked-p guard)))
            (should (tf-trust-put tf-trust-project nil))
            (should-not (traceforge-trust-choice tf-trust-project))
            (tf-trust-unlocked))
        (when (eq t (file-locked-p guard)) (unlock-file guard))))))

(ert-deftest tf-trust-lost-target ()
  "改名失敗且舊檔已消失時保留完整暫存檔，不自動啟用。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-child 'preview))
    (let (recovery notified failure)
      (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (from to &optional _)
                   (setq recovery from)
                   (delete-file to)
                   (signal 'file-error '("模擬改名失敗")))))
        (setq failure (should-error (tf-trust-put tf-trust-base 'trusted) :type 'user-error)))
      (should-not (file-exists-p path))
      (should (file-exists-p recovery))
      (let ((rows (json-parse-string (tf-trust-raw recovery))))
        (should (equal 1 (aref rows 0)))
        (should (= 2 (length (aref rows 1))))
        (should (seq-contains-p (aref rows 1) (vector tf-trust-child "preview") #'equal))
        (should (seq-contains-p (aref rows 1) (vector tf-trust-base "trusted") #'equal)))
      (dolist (part (list recovery "模擬改名失敗" "尚未套用"))
        (should (string-search part (error-message-string failure))))
      (should-not notified)
      (should-not (file-locked-p (expand-file-name tf-trust-guard user-emacs-directory)))
      (should-not (traceforge-trust-choice tf-trust-child)))))

(ert-deftest tf-trust-nested ()
  "持鎖中拒絕巢狀更新，不影響外層保存或提前解鎖。"
  (tf-with-trust
    (let ((replace (symbol-function 'rename-file)) nested)
      (cl-letf (((symbol-function 'rename-file)
                 (lambda (&rest args)
                   (unless nested
                     (setq nested t)
                     (should-error (tf-trust-put tf-trust-child 'trusted) :type 'user-error)
                     (should (eq t (file-locked-p (expand-file-name tf-trust-guard user-emacs-directory)))))
                   (apply replace args))))
        (should (tf-trust-put tf-trust-project 'preview)))
      (should nested)
      (should (equal (list (cons tf-trust-project 'preview)) (traceforge-trust-locations)))
      (tf-trust-unlocked))))

(ert-deftest tf-trust-lock-limit ()
  "持續占用時限時報錯，不得搶鎖。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'preview))
    (let ((start (float-time)) touched failure)
      (cl-letf (((symbol-function 'file-locked-p) (lambda (_) "other"))
                ((symbol-function 'lock-file) (lambda (_) (setq touched t))))
        (setq failure (should-error (tf-trust-put tf-trust-base 'trusted) :type 'user-error)))
      (should-not touched)
      (should (string-search user-emacs-directory (error-message-string failure)))
      (should (< (- (float-time) start) 1.5))
      (should (eq 'preview (car (traceforge-trust-choice tf-trust-base))))
      (tf-trust-unlocked))))

(ert-deftest tf-trust-lock-error ()
  "非占用的取鎖錯誤只試一次。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'preview))
    (let ((calls 0))
      (cl-letf (((symbol-function 'lock-file)
                 (lambda (_) (cl-incf calls) (signal 'file-error '("鎖檔錯誤")))))
        (tf-trust-save-error path))
      (should (= calls 1)))))

(defun tf-trust-mark (name)
  "在共用測試目錄發布 NAME 訊號。"
  (write-region "" nil (expand-file-name name user-emacs-directory) nil 'silent))

(defun tf-trust-await (name)
  "等候另一工作階段發布 NAME 訊號。"
  (let ((file (expand-file-name name user-emacs-directory))
        (limit (+ 8 (float-time))))
    (while (and (not (file-exists-p file)) (< (float-time) limit))
      (sleep-for 0.01))
    (should (file-exists-p file))))

(defun tf-trust-worker ()
  "乙先讀取舊記錄，等甲持鎖後另加一筆，回報確實遇到鎖。"
  (let ((check (symbol-function 'file-locked-p)))
    (should (assoc tf-trust-base (traceforge-trust-locations)))
    (tf-trust-mark "ready")
    (tf-trust-await "commit")
    (cl-letf (((symbol-function 'file-locked-p)
               (lambda (file)
                 (let ((value (funcall check file)))
                   (when (stringp value) (tf-trust-mark "busy"))
                   value))))
      (should (tf-trust-put tf-trust-project 'trusted)))))

(defun tf-trust-launch-worker (log &optional worker)
  "用同一測試目錄另啟 Emacs 執行 WORKER 或預設更新，把輸出導向 LOG。"
  (let ((program (expand-file-name invocation-name invocation-directory))
        (library (file-name-directory (locate-library "traceforge-trust"))))
    (make-process :name "TF trust" :buffer log :connection-type 'pipe :coding 'utf-8-unix
                  :command (list program "-Q" "--batch" "--init-directory" user-emacs-directory
                                 "--eval" "(setq load-prefer-newer t locale-coding-system 'utf-8-unix)"
                                 "-L" library "-l" tf-trust-test-file
                                 "-f" (symbol-name (or worker 'tf-trust-worker))))))

(defun tf-trust-commit-while-busy ()
  "甲持鎖撤銷並新增另一筆，確知乙已等候才完成替換。"
  (let ((replace (symbol-function 'rename-file)) seen)
    (cl-letf (((symbol-function 'rename-file)
               (lambda (&rest args)
                 (tf-trust-mark "commit")
                 (tf-trust-await "busy")
                 (setq seen t)
                 (apply replace args))))
      (should (traceforge-trust-update (list (cons tf-trust-base nil)
                                             (cons tf-trust-child 'preview)))))
    (should seen)))

(ert-deftest tf-trust-concurrent ()
  "並行更新保留兩方不同的新目錄，乙不能復活甲撤銷的舊記錄。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'trusted))
    (with-temp-buffer
      (let ((child (tf-trust-launch-worker (current-buffer))))
        (unwind-protect
            (progn (tf-trust-await "ready") (tf-trust-commit-while-busy))
          (while (process-live-p child) (accept-process-output child 0.1)))
        (ert-info ((buffer-string))
          (should (eq 'exit (process-status child)))
          (should (zerop (process-exit-status child))))))
    (should-not (traceforge-trust-choice tf-trust-base))
    (should (equal (cons 'trusted tf-trust-project) (traceforge-trust-choice tf-trust-project)))
    (should (equal (cons 'preview tf-trust-child) (traceforge-trust-choice tf-trust-file)))))

(ert-deftest tf-trust-update-order ()
  "直接更新時逐筆加到最前，切換選擇不改變位置。"
  (tf-with-trust
    (should (traceforge-trust-update (list (cons tf-trust-project 'preview)
                                           (cons tf-trust-base 'trusted))))
    (should (tf-trust-put tf-trust-alias 'trusted))
    (should (equal (list (cons tf-trust-base 'trusted) (cons tf-trust-project 'trusted))
                   (traceforge-trust-locations)))))

(defconst tf-trust-invalid-lists
  (list (list (cons tf-trust-project nil))
        (list (cons tf-trust-project 'preview) (cons tf-trust-alias 'trusted))
        (list (cons tf-trust-unc 'preview))
        '(("relative" . trusted)) '(("C:/a" . other)) '(("C:/a" . preview) . 2))
  "不合法的快照或草稿。")

(ert-deftest tf-trust-directory ()
  "只轉換本機目錄，不排除需手動移除的過大範圍。"
  (tf-with-trust
    (should (equal "c:/工作 [1]/APP a/" (traceforge-trust-directory tf-trust-alias)))
    (should (equal tf-trust-home (traceforge-trust-directory tf-trust-home)))
    (should (equal "C:/" (traceforge-trust-directory "C:/")))
    (dolist (bad (list tf-trust-unc nil "relative" "C:/a//b" "C:/a./b"))
      (should-error (traceforge-trust-directory bad) :type 'user-error))
    (should-not (file-exists-p path))))

(ert-deftest tf-trust-match ()
  "從草稿取得最近一層選擇，忽略過大的信任範圍，不讀磁碟。"
  (tf-with-trust
    (let ((items (list (cons tf-trust-home 'trusted) (cons tf-trust-base 'trusted)
                       (cons tf-trust-project 'preview)))
          (reject (lambda (&rest args) (ert-fail args))))
      (cl-letf (((symbol-function 'traceforge-trust-locations) reject)
                ((symbol-function 'file-exists-p) reject)
                ((symbol-function 'file-directory-p) reject))
        (should (equal '(preview) (traceforge-trust-match tf-trust-unc items)))
        (should-not (traceforge-trust-match tf-trust-home items))
        (should-not (traceforge-trust-match tf-trust-child nil))
        (should (equal (cons 'trusted tf-trust-base) (traceforge-trust-match tf-trust-base items)))
        (dolist (file (list tf-trust-alias tf-trust-child tf-trust-file))
          (should (equal (cons 'preview tf-trust-project) (traceforge-trust-match file items))))))))

(ert-deftest tf-trust-match-invalid ()
  "即使查詢網路共用仍須拒絕錯誤的草稿。"
  (should-error (traceforge-trust-match "relative" nil) :type 'user-error)
  (dolist (bad tf-trust-invalid-lists)
    (should-error (traceforge-trust-match tf-trust-unc bad) :type 'user-error)))

(ert-deftest tf-trust-replace-empty ()
  "從空快照保存兩個目錄，依指定順序排列，解鎖後只通知一次。"
  (tf-with-trust
    (let ((changes (list (cons tf-trust-base 'preview) (cons tf-trust-project 'trusted)))
          notices)
      (push (lambda () (push (file-locked-p (expand-file-name tf-trust-guard user-emacs-directory))
                             notices))
            traceforge-trust-changed-hook)
      (should (traceforge-trust-replace nil changes))
      (should (equal changes (traceforge-trust-locations)))
      (should (equal '(nil) notices))
      (tf-trust-unlocked))))

(ert-deftest tf-trust-replace-order ()
  "切換預覽和新增依輸入順序置頂，忽略大小寫，不影響無關更新或傳入資料。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'preview))
    (let* ((before (traceforge-trust-locations))
           (changes (list (cons tf-trust-alias 'trusted) (cons tf-trust-child 'trusted)))
           (original (copy-tree (list before changes))))
      (should (tf-trust-put tf-trust-base 'trusted))
      (should (traceforge-trust-replace before changes))
      (should (equal original (list before changes)))
      (should (equal (list (cons tf-trust-project 'trusted) (cons tf-trust-child 'trusted)
                           (cons tf-trust-base 'trusted))
                     (traceforge-trust-locations))))))

(ert-deftest tf-trust-replace-invalid ()
  "壞快照或不合法的變更不得造成任何寫入。"
  (tf-with-trust
    (let ((valid (list (cons tf-trust-project 'trusted))))
      (dolist (bad tf-trust-invalid-lists)
        (should-error (traceforge-trust-replace bad valid) :type 'user-error))
      (dolist (bad (cdr tf-trust-invalid-lists))
        (should-error (traceforge-trust-replace nil bad) :type 'user-error))
      (should-not (file-exists-p path)))))

(ert-deftest tf-trust-replace-broad ()
  "快照可含禁止信任的舊記錄，仍只能移除或改為預覽。"
  (tf-with-trust
    (with-temp-file path (insert "[1,[[\"C:/\",\"trusted\"]]]"))
    (let ((before (traceforge-trust-locations)))
      (should-error (traceforge-trust-replace before before) :type 'user-error)
      (should (traceforge-trust-replace before '(("C:/"))))
      (should-not (traceforge-trust-locations)))))

(ert-deftest tf-trust-replace-corrupt ()
  "保存前若記錄已損壞，保留原檔並回報錯誤。"
  (tf-with-trust
    (with-temp-file path (insert "[bad"))
    (should-error (traceforge-trust-replace nil (list (cons tf-trust-base 'trusted))) :type 'user-error)
    (should (equal "[bad" (tf-trust-raw path)))
    (tf-trust-unlocked)))

(ert-deftest tf-trust-replace-noop ()
  "其他行程已完成刪除、新增和切換時，唯讀檔也不寫入、不重排、不通知。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (should (tf-trust-put tf-trust-base 'preview))
    (let ((mode (file-modes path)) (raw (tf-trust-raw path)) notified
          (before (list (cons tf-trust-child 'trusted) (cons tf-trust-base 'trusted)))
          (changes (list (cons tf-trust-child nil) (cons tf-trust-alias 'trusted)
                         (cons tf-trust-base 'preview))))
      (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
      (unwind-protect
          (progn
            (set-file-modes path #o444)
            (should-not (file-writable-p path))
            (should-not (traceforge-trust-replace before changes))
            (should-not (traceforge-trust-replace before nil))
            (should-not notified)
            (should (equal raw (tf-trust-raw path))))
        (set-file-modes path mode)))))

(defconst tf-trust-other "C:/工作 [1]/Lib/" "獨立的同層目錄。")

(ert-deftest tf-trust-replace-conflicts ()
  "衝突列出全部目錄，不套用其他選擇。重讀後可重新提交。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'trusted))
    (let ((before (traceforge-trust-locations))
          (changes (list (cons tf-trust-base 'trusted) (cons tf-trust-project nil)
                         (cons tf-trust-other 'trusted)))
          notified)
      (should (tf-trust-put tf-trust-alias 'preview))
      (should (tf-trust-put tf-trust-other 'preview))
      (push (lambda () (setq notified t)) traceforge-trust-changed-hook)
      (let* ((raw (tf-trust-raw path))
             (err (should-error (traceforge-trust-replace before changes) :type 'user-error))
             (message (error-message-string err)))
        (should (string-search tf-trust-project message))
        (should (string-search tf-trust-other message))
        (should (string-search "重新讀取" message))
        (should-not notified)
        (should (equal raw (tf-trust-raw path)))
        (tf-trust-unlocked))
      (should (traceforge-trust-replace (traceforge-trust-locations) changes))
      (should notified)
      (should (equal (list (cons tf-trust-base 'trusted) (cons tf-trust-other 'trusted))
                     (traceforge-trust-locations))))))

(ert-deftest tf-trust-replace-absent ()
  "空快照不等於無條件更新，即使目錄名稱的大小寫不同也會衝突。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-project 'preview))
    (should-error (traceforge-trust-replace nil (list (cons tf-trust-alias 'trusted))) :type 'user-error)
    (should (equal (cons 'preview tf-trust-project) (traceforge-trust-choice tf-trust-project)))))

(defun tf-trust-replace-worker ()
  "乙持有舊快照，等甲釋鎖後須看到子目錄的衝突。"
  (let ((before (traceforge-trust-locations))
        (check (symbol-function 'file-locked-p))
        (changes (list (cons tf-trust-child 'trusted))) busy)
    (should (equal before (list (cons tf-trust-base 'trusted))))
    (tf-trust-mark "ready")
    (tf-trust-await "commit")
    (cl-letf (((symbol-function 'file-locked-p)
               (lambda (file)
                 (let ((value (funcall check file)))
                   (when (stringp value)
                     (setq busy t)
                     (tf-trust-mark "busy"))
                   value))))
      (let ((err (should-error (traceforge-trust-replace before changes) :type 'user-error)))
        (should busy)
        (should (string-search tf-trust-child (error-message-string err)))
        (should (string-search "重新讀取" (error-message-string err)))))))

(ert-deftest tf-trust-replace-concurrent ()
  "兩個 Emacs 競爭同一目錄，舊快照不能覆蓋另一行程剛選擇的預覽。"
  (tf-with-trust
    (should (tf-trust-put tf-trust-base 'trusted))
    (with-temp-buffer
      (let ((child (tf-trust-launch-worker (current-buffer) 'tf-trust-replace-worker)) failure)
        (unwind-protect
            (condition-case err
                (progn (tf-trust-await "ready") (tf-trust-commit-while-busy))
              (error (setq failure err)))
          (while (process-live-p child) (accept-process-output child 0.1)))
        (ert-info ((buffer-string))
          (should (eq 'exit (process-status child)))
          (should (zerop (process-exit-status child)))
          (when failure (signal (car failure) (cdr failure))))))
    (should (equal (list (cons tf-trust-child 'preview)) (traceforge-trust-locations)))
    (should-not (file-locked-p (expand-file-name tf-trust-guard user-emacs-directory)))))
