;;; code-mereology-leaf: lisp/sd-leaf-appearance.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-appearance)

(defconst tf-test-light '(:theme "Islands Light" :scheme "Light")
  "淺色介面與編輯器。")
(defconst tf-test-dark '(:theme "Islands Dark" :scheme "Darcula-Aery")
  "IDEA 與 GoLand 的起始外觀。")
(defconst tf-test-editor-black "#000000" "個人配色的編輯器背景。")
(defconst tf-test-chrome "#26282c" "深色主視窗背景。")

(defun tf-test-appearance-state ()
  "取得實際套用的介面、編輯器和字型，供復原測試比較。"
  (list (traceforge-appearance-current)
        (face-background 'mode-line)
        (face-background 'default)
        (face-foreground 'font-lock-keyword-face)
        (face-attribute 'default :family)
        (face-attribute 'default :height)))

(ert-deftest tf-appearance-default ()
  "原生視窗的起始外觀符合本機參照值。"
  (should (eq window-system 'w32))
  (traceforge-appearance-apply (traceforge-appearance-defaults))
  (let ((fonts (font-family-list)))
    (should (equal (face-attribute 'default :family)
                   (cond ((member "JetBrains Mono" fonts) "JetBrains Mono")
                         ((member "Consolas" fonts) "Consolas")
                         (t (face-attribute 'default :family))))))
  (should (= (face-attribute 'default :height) 100))
  (should (equal (downcase (face-background 'default)) tf-test-editor-black))
  (should (equal (downcase (face-foreground 'default)) "#f9f9f9"))
  (should (equal (downcase (face-background 'mode-line)) tf-test-chrome))
  (should (equal (downcase (face-background 'header-line)) "#191a1c"))
  (should (equal (downcase (face-background 'tab-line-tab-current)) "#233558"))
  (should (equal (downcase (face-foreground 'font-lock-keyword-face)) "#ea9c77"))
  (should (equal (downcase (face-foreground 'font-lock-string-face)) "#76ba53"))
  (should (equal (downcase (face-background 'region)) "#ddf0ff"))
  (should (equal (downcase (face-foreground 'region)) tf-test-editor-black))
  (should (equal (downcase (face-background 'hl-line)) "#2f2f2f"))
  (should (char-displayable-p ?繁)))

(ert-deftest tf-appearance-options ()
  "設定介面可取得方案。"
  (let ((options (traceforge-appearance-options)))
    (should (equal (plist-get options :themes) '("Islands Dark" "Islands Light")))
    (should (equal (plist-get options :schemes) '("Darcula-Aery" "Islands Dark" "Light")))))

(ert-deftest tf-appearance-editor-only ()
  "編輯器配色不改變主視窗和字型。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((family (face-attribute 'default :family)))
    (traceforge-appearance-apply '(:scheme "Islands Dark"))
    (should (equal family (face-attribute 'default :family)))
    (should (equal (downcase (face-background 'default)) "#191a1c"))
    (should (equal (downcase (face-background 'mode-line)) tf-test-chrome))))

(ert-deftest tf-appearance-theme-only ()
  "只切換介面主題，保留編輯器配色。"
  (traceforge-appearance-apply tf-test-dark)
  (traceforge-appearance-apply '(:theme "Islands Light"))
  (should (equal (downcase (face-background 'mode-line)) "#e9eaee"))
  (should (equal (downcase (face-background 'default)) tf-test-editor-black)))

(ert-deftest tf-appearance-toolbar ()
  "頂欄與狀態列隨預覽切換，取消後還原。"
  (traceforge-appearance-apply tf-test-dark)
  (should (equal (downcase (face-background 'tab-bar)) tf-test-chrome))
  (unwind-protect
      (progn
        (traceforge-appearance-preview '(:theme "Islands Light"))
        (should (equal (downcase (face-background 'tab-bar)) "#e9eaee")))
    (traceforge-appearance-cancel))
  (should (equal (downcase (face-background 'tab-bar)) tf-test-chrome)))

(ert-deftest tf-appearance-font ()
  "編輯字型點數與色彩可獨立改變。"
  (traceforge-appearance-apply tf-test-light)
  (traceforge-appearance-apply '(:font "Consolas" :size 12))
  (should (equal (face-attribute 'default :family) "Consolas"))
  (should (= (face-attribute 'default :height) 120))
  (should (equal (downcase (face-background 'default)) "#ffffff")))

(ert-deftest tf-appearance-confirm ()
  "確認後重複取消、確認與套用同值均維持結果。"
  (traceforge-appearance-apply tf-test-dark)
  (traceforge-appearance-preview tf-test-light)
  (traceforge-appearance-confirm)
  (let ((state (tf-test-appearance-state)))
    (traceforge-appearance-cancel)
    (traceforge-appearance-confirm)
    (traceforge-appearance-apply tf-test-light)
    (should (equal state (tf-test-appearance-state)))))

(ert-deftest tf-appearance-cancel ()
  "取消累積的預覽後恢復原有外觀，預覽中禁止直接套用。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((state (tf-test-appearance-state)))
    (traceforge-appearance-preview tf-test-light)
    (traceforge-appearance-preview '(:size 15))
    (should (= (plist-get (traceforge-appearance-current) :size) 15))
    (should (= (face-attribute 'default :height) 150))
    (should (equal (downcase (face-background 'default)) "#ffffff"))
    (should-error (traceforge-appearance-apply tf-test-dark) :type 'user-error)
    (traceforge-appearance-cancel)
    (should (equal state (tf-test-appearance-state)))))

(ert-deftest tf-appearance-invalid ()
  "拒絕無效設定且不改變生效值。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((state (tf-test-appearance-state)))
    (dolist (bad '((:theme "不存在") (:scheme "不存在") (:size 0) (:size 1.5)
                   (:font "TraceForge-Missing-Font-000") (:unknown 1) (:size)))
      (should-error (traceforge-appearance-apply bad) :type 'user-error)
      (should (equal state (tf-test-appearance-state))))))

(ert-deftest tf-appearance-rollback ()
  "預覽中繪製失敗要保留前次預覽，取消後仍能回到起點。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((initial (tf-test-appearance-state))
        (real (symbol-function 'set-face-attribute))
        (calls 0))
    (traceforge-appearance-preview '(:size 14))
    (let ((before (tf-test-appearance-state)))
      (cl-letf (((symbol-function 'set-face-attribute)
                 (lambda (&rest args)
                   (when (= (cl-incf calls) 3) (error "測試中斷"))
                   (apply real args))))
        (should-error (traceforge-appearance-preview tf-test-light)))
      (should (>= calls 3))
      (should (equal before (tf-test-appearance-state))))
    (traceforge-appearance-cancel)
    (should (equal initial (tf-test-appearance-state)))))

(ert-deftest tf-appearance-frames ()
  "既有與新增視窗共用當前設定。"
  (traceforge-appearance-apply tf-test-light)
  (let ((existing (make-frame '((visibility . nil)))) added)
    (unwind-protect
        (progn
          (traceforge-appearance-apply tf-test-dark)
          (setq added (make-frame '((visibility . nil))))
          (dolist (frame (list existing added))
            (should (equal (downcase (face-background 'default frame)) tf-test-editor-black))
            (should (equal (downcase (face-background 'mode-line frame)) tf-test-chrome))))
      (delete-frame existing)
      (when added (delete-frame added)))))

(defun tf-test-appearance-run ()
  "在 GUI 執行 ERT，將結果寫到指定的測試紀錄並回傳程序結束碼。"
  (let ((stats (ert-run-tests-batch "^tf-appearance-"))
        (coding-system-for-write 'utf-8-unix))
    (with-current-buffer "*Messages*"
      (write-region (point-min) (point-max) (getenv "TF_ERT_LOG") nil 'silent))
    (kill-emacs (if (and (zerop (ert-stats-completed-unexpected stats))
                         (zerop (ert-stats-skipped stats))
                         (> (ert-stats-total stats) 0)) 0 1))))

(add-hook 'window-setup-hook #'tf-test-appearance-run 95)
