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

(defconst tf-test-current-line
  '(("Darcula-Aery" . "#2f2f2f") ("Islands Dark" . "#1f2024") ("Light" . "#f5f8fe"))
  "各編輯器配色的目前行底色。")

(defun tf-test-line-face (scheme &optional frame)
  "核對 FRAME 的目前行使用 SCHEME 底色並保留文字原色。"
  (should (equal (downcase (face-background 'hl-line frame t))
                 (cdr (assoc scheme tf-test-current-line))))
  (should (eq t (face-attribute 'hl-line :extend frame t)))
  (should-not (face-foreground 'hl-line frame t)))

(ert-deftest tf-appearance-line-colors ()
  "六組配色中，工具選取跟隨介面，編輯器目前行只改背景。"
  (pcase-dolist (`(,theme ,background ,ink)
                 '(("Islands Dark" "#2a4371" "#d1d3d9")
                   ("Islands Light" "#d0dffe" "#000000")))
    (dolist (scheme (mapcar #'car tf-test-current-line))
      (traceforge-appearance-apply (list :theme theme :scheme scheme))
      (should (equal background (downcase (face-background 'highlight nil t))))
      (should (equal ink (downcase (face-foreground 'highlight nil t))))
      (tf-test-line-face scheme))))

(ert-deftest tf-appearance-line-preview ()
  "先預覽介面再預覽編輯器，取消時目前行的配色回到起點。"
  (traceforge-appearance-apply tf-test-dark)
  (unwind-protect
      (progn
        (traceforge-appearance-preview '(:theme "Islands Light"))
        (tf-test-line-face "Darcula-Aery")
        (traceforge-appearance-preview '(:scheme "Light"))
        (tf-test-line-face "Light"))
    (traceforge-appearance-cancel))
  (tf-test-line-face "Darcula-Aery"))

(ert-deftest tf-appearance-line-frames ()
  "在套用混合配色前後建立視窗，均保留目前行原有文字色。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((existing (make-frame '((visibility . nil)))) added)
    (unwind-protect
        (progn
          (traceforge-appearance-apply '(:theme "Islands Light"))
          (setq added (make-frame '((visibility . nil))))
          (dolist (frame (list existing added))
            (tf-test-line-face "Darcula-Aery" frame)))
      (delete-frame existing)
      (when added (delete-frame added)))))

(ert-deftest tf-appearance-line-retry ()
  "在目前行繪製後失敗，還原先前繼承和背景，再試時套用新的目前行色。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((frame (selected-frame)) (paint (symbol-function 'set-face-attribute))
        (original (face-attribute 'hl-line :inherit)) failed)
    (unwind-protect
        (progn
          (set-face-attribute 'hl-line frame :inherit 'highlight)
          (cl-letf (((symbol-function 'set-face-attribute)
                     (lambda (face target &rest attrs)
                       (prog1 (apply paint face target attrs)
                         (when (and (eq face 'hl-line) (not failed))
                           (setq failed t)
                           (error "目前行繪製中斷"))))))
            (should-error (traceforge-appearance-apply tf-test-light)))
          (should failed)
          (should (eq 'highlight (face-attribute 'hl-line :inherit)))
          (should (equal "#2f2f2f" (downcase (face-background 'hl-line))))
          (traceforge-appearance-apply tf-test-light)
          (tf-test-line-face "Light"))
      (set-face-attribute 'hl-line frame :inherit original))))

(defconst tf-test-warning-dark '("#44321d" "#d1d3d9" "#71a1fe")
  "Islands Dark 警告底色、文字與連結。")
(defconst tf-test-warning-light '("#fff6e9" "#000000" "#2f5eb9")
  "Islands Light 警告底色、文字與連結。")

(defun tf-test-warning-colors (expected &optional frame)
  "確認 FRAME 的警告文字與連結共用 EXPECTED 的底色，並分別使用指定前景色。"
  (cl-loop for face in '(traceforge-appearance-warning-banner traceforge-appearance-warning-link)
           for ink in (cdr expected) do
           (should (facep face))
           (should (equal (car expected) (downcase (or (face-background face frame) ""))))
           (should (equal ink (downcase (or (face-foreground face frame) ""))))))

(ert-deftest tf-appearance-warning-colors ()
  "警告色只跟隨介面主題，與編輯器配色無關。"
  (dolist (scheme (mapcar #'car tf-test-current-line))
    (traceforge-appearance-apply (list :theme "Islands Dark" :scheme scheme))
    (tf-test-warning-colors tf-test-warning-dark)
    (traceforge-appearance-apply '(:theme "Islands Light"))
    (tf-test-warning-colors tf-test-warning-light)))

(ert-deftest tf-appearance-warning-frames ()
  "預覽期間建立的子視窗也跟著預覽、復原失敗的更新並取消預覽。"
  (traceforge-appearance-apply tf-test-dark)
  (let ((parent (selected-frame))
        (paint (symbol-function 'set-face-attribute))
        child failed)
    (unwind-protect
        (progn
          (traceforge-appearance-preview '(:theme "Islands Light"))
          (setq child (make-frame `((visibility . nil) (parent-frame . ,parent))))
          (dolist (frame (list parent child t))
            (tf-test-warning-colors tf-test-warning-light frame))
          (cl-letf (((symbol-function 'set-face-attribute)
                     (lambda (face target &rest attrs)
                       (prog1 (apply paint face target attrs)
                         (when (and (eq face 'traceforge-appearance-warning-link) (not failed))
                           (setq failed t)
                           (error "警告連結繪製中斷"))))))
            (should-error (traceforge-appearance-preview tf-test-dark)))
          (should failed)
          (dolist (frame (list parent child t))
            (tf-test-warning-colors tf-test-warning-light frame))
          (traceforge-appearance-cancel)
          (dolist (frame (list parent child t))
            (tf-test-warning-colors tf-test-warning-dark frame)))
      (traceforge-appearance-cancel)
      (when (frame-live-p child) (delete-frame child)))))

(ert-deftest tf-appearance-warning-icon ()
  "警告圖示只有前景色，隨介面主題預覽和復原，不跟隨編輯器配色。"
  (let ((face 'traceforge-appearance-warning-icon)
        (dark "#d59637"))
    (dolist (scheme (mapcar #'car tf-test-current-line))
      (traceforge-appearance-apply (list :theme "Islands Dark" :scheme scheme))
      (should-not (face-background face))
      (should (equal dark (downcase (or (face-foreground face) ""))))
      (unwind-protect
          (progn
            (traceforge-appearance-preview '(:theme "Islands Light"))
            (should-not (face-background face))
            (should (equal "#a56906" (downcase (face-foreground face)))))
        (traceforge-appearance-cancel))
      (should (equal dark (downcase (face-foreground face)))))))

(defconst tf-test-ansi
  '(("Light"
     "#000000" "#c93645" "#357d1f" "#817600" "#225cd6" "#6e32e5" "#007a80" "#6e6f73"
     "#6c707e" "#ce434f" "#268426" "#7b6c00" "#0071b9" "#ac48ce" "#1f7f74" "#6e6e71")
    ("Islands Dark"
     "#000000" "#f27481" "#6bcc62" "#e0ce70" "#5594fa" "#c092fa" "#47ccbd" "#ced0d6"
     "#8c8e93" "#ff6b7a" "#67ff59" "#ffec1a" "#3399ff" "#d970ff" "#40ffe9" "#ffffff")
    ("Darcula-Aery"
     "#000000" "#f27481" "#6bcc62" "#e0ce70" "#5594fa" "#c092fa" "#47ccbd" "#ced0d6"
     "#7f8186" "#ff6b7a" "#67ff59" "#ffec1a" "#3399ff" "#d970ff" "#40ffe9" "#ffffff"))
  "三種編輯器配色的普通及高亮終端色。")

(defun tf-test-ansi-colors ()
  "讀取目前套用的終端色。"
  (cl-loop for i below 16 collect
           (face-foreground (intern (format "traceforge-appearance-ansi-%d" i)))))

(defun tf-test-ansi-luminance (color)
  "以 sRGB 計算 COLOR 的相對亮度。"
  (cl-loop for component in (color-values color)
           for weight in '(0.2126 0.7152 0.0722)
           for value = (/ component 65535.0)
           sum (* weight (if (<= value 0.04045) (/ value 12.92)
                           (expt (/ (+ value 0.055) 1.055) 2.4)))))

(ert-deftest tf-appearance-ansi ()
  "核對三組色盤和預設底色的對比，深色配色保留純黑。"
  (pcase-dolist (`(,scheme . ,expected) tf-test-ansi)
    (traceforge-appearance-apply (list :scheme scheme))
    (let ((colors (tf-test-ansi-colors))
          (bg (tf-test-ansi-luminance (face-background 'default))))
      (should (equal colors expected))
      (dolist (color (if (equal scheme "Light") colors (cdr colors)))
        (let ((fg (tf-test-ansi-luminance color)))
          (should (>= (/ (+ 0.05 (max fg bg)) (+ 0.05 (min fg bg))) 4.5)))))))

(ert-deftest tf-appearance-ansi-preview ()
  "終端色跟隨編輯器配色，預覽取消時復原。"
  (traceforge-appearance-apply '(:theme "Islands Dark" :scheme "Light"))
  (unwind-protect
      (progn
        (should (equal (tf-test-ansi-colors) (cdr (assoc "Light" tf-test-ansi))))
        (traceforge-appearance-preview '(:theme "Islands Light" :scheme "Islands Dark"))
        (should (equal (tf-test-ansi-colors) (cdr (assoc "Islands Dark" tf-test-ansi))))
        (traceforge-appearance-preview '(:theme "Islands Dark"))
        (should (equal (tf-test-ansi-colors) (cdr (assoc "Islands Dark" tf-test-ansi)))))
    (traceforge-appearance-cancel))
  (should (equal (tf-test-ansi-colors) (cdr (assoc "Light" tf-test-ansi)))))

(defvar traceforge-appearance--emoji-checked)

(defun tf-test-emoji-rules ()
  "回傳專為 Segoe UI Emoji 設定的縮放規則。"
  (cl-remove-if-not
   (lambda (item)
     (and (fontp (car item))
          (equal "Segoe UI Emoji" (format "%s" (font-get (car item) :family)))))
   face-font-rescale-alist))

(defun tf-test-emoji-line ()
  "比較一般行與含表情字元的行，回傳對照字元的字型。"
  (redisplay t)
  (let ((font (font-at 5)))
    (should font)
    (should (equal "Segoe UI Emoji" (format "%s" (font-get font :family))))
    (should (font-has-char-p font ?😀)))
  (should (= (car (window-line-height 0)) (car (window-line-height 1))))
  (let ((first (car (posn-x-y (posn-at-point 3))))
        (second (car (posn-x-y (posn-at-point 6)))))
    (should (<= (abs (- first second)) 2)))
  (mapcar (lambda (pos) (font-get (font-at pos) :family)) '(8 9 10 11)))

(ert-deftest tf-appearance-emoji ()
  "有字型時在一般文字中顯示表情字元，預覽後還原且規則不重複。"
  (let ((frame-inhibit-implied-resize t)
        (fonts (font-family-list)))
    (traceforge-appearance-apply (traceforge-appearance-defaults))
    (if (not (member "Segoe UI Emoji" fonts))
        (progn
          (should-not (tf-test-emoji-rules))
          (should (= 100 (face-attribute 'default :height))))
      (when (member "Consolas" fonts) (traceforge-appearance-apply '(:font "Consolas")))
      (save-window-excursion
        (with-temp-buffer
          (set-window-buffer nil (current-buffer))
          (insert "ww|\n😀|\n中A1#")
          (goto-char 1)
          (let ((original (tf-test-emoji-line)))
            (unwind-protect
                (progn
                  (traceforge-appearance-preview '(:size 14))
                  (should (equal original (tf-test-emoji-line))))
              (traceforge-appearance-cancel))
            (should (equal original (tf-test-emoji-line)))
            (should (equal '(0.81) (mapcar #'cdr (tf-test-emoji-rules))))))))))

(defun tf-test-emoji-fallback (missing)
  "模擬 MISSING 缺字型或設定錯誤，兩種情況都不能破壞外觀。"
  (let* ((traceforge-appearance--emoji-checked nil)
         (face-font-rescale-alist '(("Test" . 1.1)))
         (before face-font-rescale-alist)
         (fonts (remove "Segoe UI Emoji" (font-family-list)))
         (calls 0) (shown nil))
    (cl-letf (((symbol-function 'font-family-list) (lambda (&optional _) (if missing fonts (cons "Segoe UI Emoji" fonts))))
              ((symbol-function 'set-fontset-font) (lambda (&rest _) (cl-incf calls) (error "試驗字型回退失敗")))
              ((symbol-function 'message)
               (lambda (fmt &rest args)
                 (when (and fmt (string-search "試驗字型回退失敗" (apply #'format fmt args)))
                   (setq shown t)))))
      (traceforge-appearance-apply '(:size 11))
      (should traceforge-appearance--emoji-checked)
      (should (= 110 (face-attribute 'default :height)))
      (traceforge-appearance-apply '(:size 10))
      (should (= calls (if missing 0 1)))
      (should (eq shown (not missing)))
      (should (eq before face-font-rescale-alist)))))

(ert-deftest tf-appearance-emoji-missing ()
  "無字型時不安裝回退規則。"
  (tf-test-emoji-fallback t))

(ert-deftest tf-appearance-emoji-error ()
  "設定字型失敗時提示一次並保留原有縮放。"
  (tf-test-emoji-fallback nil))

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
