;;; code-mereology-leaf: scripts/sd-leaf-launch.md -*- lexical-binding: t; -*-
(require 'json)
(run-at-time 30 nil #'kill-emacs)

(defun traceforge-test-font (appearance)
  "重繪後的字高受像素取整影響，先記錄實際值再用同一視窗校準。"
  (redisplay t)
  (let ((height (face-attribute 'default :height))
        (family (face-attribute 'default :family))
        (preset (face-attribute 'default :height t)))
    (set-face-attribute 'default (selected-frame) :family (plist-get appearance :font) :height 100)
    (redisplay t)
    (list :height height :family family :preset preset
          :reference (face-attribute 'default :height))))

(defun traceforge-test-plugin-entry ()
  "從右側工具列確認啟用後的實際入口。"
  (when (and (boundp 'traceforge-workbench--right) (window-live-p traceforge-workbench--right))
    (with-current-buffer (window-buffer traceforge-workbench--right)
      (save-excursion
        (goto-char (point-min))
        (and (text-property-search-forward 'help-echo "Sample Tool" t) t)))))

(defun traceforge-test-action-key (id key)
  "確認目前窗格的 KEY 確實執行 ID 登記的命令。"
  (let ((command (cadr (assoc id traceforge-actions--registry))))
    (and command (eq (key-binding (kbd key)) command))))

(defun traceforge-test-default-keys (entries)
  "逐項核對 ENTRIES 的預設鍵位與目前實際可用的命令。"
  (cl-every (lambda (entry)
              (and (equal (traceforge-actions-find (cadr entry)) (list (car entry)))
                   (traceforge-test-action-key (car entry) (cadr entry))))
            entries))

(defun traceforge-test-navigation ()
  "確認全域導覽登記、目前實際鍵位與外部工具狀態。"
  (when (bound-and-true-p traceforge-search-mode)
    (let ((defaults '(("GotoFile" "C-S-n") ("GotoAction" "C-S-a") ("RecentFiles" "C-e")))
          (symbols '(("GotoClass" "C-n") ("GotoSymbol" "C-M-S-n"))))
      (list :defaults
            (and (assoc "SearchEverywhere" (traceforge-actions-catalog))
                 (traceforge-test-default-keys defaults))
            :symbols (traceforge-test-default-keys symbols)
            :custom (and (equal (traceforge-actions-keys "GotoFile") '("C-k C-u"))
                         (not (traceforge-actions-keys "RecentFiles"))
                         (assoc "GotoClass" (traceforge-actions-catalog))
                         (assoc "GotoSymbol" (traceforge-actions-catalog))
                         (equal (traceforge-actions-keys "GotoClass") '("C-k C-l"))
                         (not (traceforge-actions-keys "GotoSymbol"))
                         (traceforge-test-action-key "GotoClass" "C-k C-l")
                         (eq (key-binding (kbd "C-n")) #'ignore)
                         (eq (key-binding (kbd "C-M-S-n")) #'ignore)
                         (traceforge-test-action-key "GotoFile" "C-k C-u")
                         (eq (key-binding (kbd "C-S-n")) #'ignore)
                         (eq (key-binding (kbd "C-e")) #'ignore))
            :hasRg (executable-find "rg")))))

(defun traceforge-test-find-in-path ()
  "核對跨檔搜尋是否啟用，以及改鍵後原鍵位是否已攔截。"
  (when (and (bound-and-true-p traceforge-find-in-path-mode)
             (assoc "FindInPath" (traceforge-actions-catalog)))
    (let ((keys (traceforge-actions-keys "FindInPath"))
          (blocked (eq (key-binding (kbd "C-S-f")) #'ignore)))
      (list :defaults (traceforge-test-default-keys '(("FindInPath" "C-S-f")))
            :custom (and blocked (equal keys '("C-k C-f"))
                         (traceforge-test-action-key "FindInPath" "C-k C-f"))
            :unbound (and blocked (null keys))))))

(defconst traceforge-test-initial-jit (bound-and-true-p native-comp-jit-compilation)
  "啟動前的即時原生編譯選擇，外掛應取得同一值。")

(defconst traceforge-test-core-functions
  '(traceforge-appearance-options traceforge-actions--name traceforge-editing--select
    traceforge-plugins--name traceforge-workbench--px traceforge-settings-enable
    traceforge-find--document traceforge-symbols--version traceforge-text-search--target
    traceforge-popup--make-frame traceforge-search--space traceforge-text-preview--range-p
    traceforge-find-in-path--buffer)
  "每個核心模組各選一個一般函式，核對載入後的執行形式。")

(defun traceforge-test-excerpt ()
  "由搜尋模組建立命中列，交給預覽模組讀取，以辨認跨模組欄位錯置。"
  (when (fboundp 'traceforge-text-preview-excerpt)
    (condition-case failure
        (traceforge-text-preview-excerpt
         (make-traceforge-text-row :file (expand-file-name "sample.txt")
                                   :line 9 :text "hello" :ranges '((1 . 2))) 8)
      (error (error-message-string failure)))))

(defun traceforge-test-core ()
  "回報載入紀錄、位元組碼抽查結果與啟動診斷。"
  (let (files)
    (dolist (entry load-history)
      (when (and (stringp (car entry))
                 (string-prefix-p "traceforge-" (file-name-nondirectory (car entry))))
        (push (car entry) files)))
    (list :files (vconcat files)
          :compiled (seq-count (lambda (fn) (byte-code-function-p (symbol-function fn)))
                               traceforge-test-core-functions)
          :excerpt (traceforge-test-excerpt)
          :jitOff (bound-and-true-p tf-core-jit-off)
          :jitRestored (bound-and-true-p tf-plugin-jit-restored)
          :log (with-current-buffer "*Messages*" (buffer-string)))))

(defun traceforge-test-observe ()
  "從實際 GUI 的選取視窗取得可驗收狀態，結束這個測試工作階段。"
  (when (equal (getenv "TF_APPLY") "yes")
    (traceforge-settings-open)
    (traceforge-settings-ok))
  (unwind-protect
      (with-current-buffer (window-buffer (selected-window))
        (let* ((coding-system-for-write 'utf-8-unix)
               (report (getenv "TF_PROBE"))
               (style (and (fboundp 'traceforge-appearance-current)
                           (traceforge-appearance-current)))
               (summary
                (json-encode
                 (list :pid (emacs-pid) :gui window-system
                       :core (traceforge-test-core)
                       :windows (length (window-list nil 'no-minibuffer))
                       :appearance style :navigation (traceforge-test-navigation)
                       :path (traceforge-test-find-in-path)
                       :message (current-message)
                       :ran (bound-and-true-p tf-ran)
                       :attempted (bound-and-true-p tf-attempted)
                       :skip (eq (bound-and-true-p traceforge-plugins--started) 'skipped)
                       :tool (traceforge-test-plugin-entry)
                       :sample (eq (key-binding (kbd "C-k C-h")) 'tf-sample)
                       :settings (eq (key-binding (kbd "C-M-s")) 'traceforge-settings-open)
                       :diagnostic (bound-and-true-p traceforge-settings--problem)
                       :remap (eq (key-binding (kbd "C-k C-d")) 'traceforge-editing-duplicate)
                       :find (eq (key-binding (kbd "C-f")) 'traceforge-find-open)
                       :next (eq (key-binding (kbd "<f3>")) 'traceforge-find-next)
                       :customNext (eq (key-binding (kbd "C-k C-n")) 'traceforge-find-next)
                       :duplicate (eq (key-binding (kbd "C-d")) 'traceforge-editing-duplicate)
                       :save (eq (key-binding (kbd "C-s")) 'traceforge-editing-save-all)
                       :paper (face-background 'default)
                       :font (and style (traceforge-test-font style))
                       :status (face-background 'mode-line)
                       :name (format-mode-line frame-title-format)
                       :root (bound-and-true-p traceforge-project-root)
                       :dir default-directory :file buffer-file-name
                       :mode major-mode :text (buffer-substring-no-properties
                                               (point-min) (min 512 (point-max)))
                       :personal (bound-and-true-p tf-personal)
                       :local (or enable-local-variables enable-dir-local-variables
                                  (bound-and-true-p tf-local))
                       :paths (vector user-emacs-directory package-user-dir
                                      custom-file (car native-comp-eln-load-path)
                                      auto-save-list-file-prefix
                                      (cdar backup-directory-alist)
                                      (cadar auto-save-file-name-transforms))))))
          (write-region summary nil (concat report ".part") nil 'silent)
          (rename-file (concat report ".part") report)))
    (kill-emacs)))

(defun traceforge-test-await-launcher ()
  "等啟動器先返回，避免自動關閉視窗掩蓋阻塞問題。"
  (when (file-exists-p (concat (getenv "TF_PROBE") ".go"))
    (traceforge-test-observe)))

(add-hook 'window-setup-hook
          (lambda () (run-at-time 0.25 0.1 #'traceforge-test-await-launcher)) 95)
