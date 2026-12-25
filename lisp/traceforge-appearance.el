;;; traceforge-appearance.el --- 介面與編輯器外觀 -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'hl-line)
(require 'tab-line)

(defface traceforge-appearance-warning-banner
  '((t)) "警告提示的底色與文字色。" :group 'frames)
(defface traceforge-appearance-warning-link
  '((t)) "警告提示的底色與連結色。" :group 'frames)

(defface traceforge-appearance-warning-icon
  '((t)) "警告圖示的前景色。" :group 'frames)

(dotimes (index 16)
  (custom-declare-face (intern (format "traceforge-appearance-ansi-%d" index))
                       '((t)) (format "終端索引 %d 的顏色。" index) :group 'frames))

(defconst traceforge-appearance--themes
  '(("Islands Dark" :window "#26282c" :panel "#191a1c" :text "#d1d3d9"
     :muted "#9fa2a8" :selected "#2a4371" :tab "#233558" :outline "#2e4d89"
     :warning "#44321d" :warning-link "#71a1fe" :warning-icon "#d59637")
    ("Islands Light" :window "#e9eaee" :panel "#ffffff" :text "#000000"
     :muted "#5f6269" :selected "#d0dffe" :tab "#e3ebfe" :outline "#a7c5ff"
     :warning "#fff6e9" :warning-link "#2f5eb9" :warning-icon "#a56906"))
  "介面配色，對應 Islands 介面主題的視窗與工具區。")

(defconst traceforge-appearance--schemes
  '(("Darcula-Aery" :paper "#000000" :ink "#f9f9f9" :cursor "#f9f9f9"
     :current "#2f2f2f" :line "#f9f9f9" :selection "#ddf0ff" :selected-text "#000000"
     :keyword "#ea9c77" :string "#76ba53" :comment "#a8a8a8" :doc "#a8a8a8"
     :constant "#3d9ad6" :variable "#4b9ce9" :number "#6897bb" :function "#f9f9f9"
     :ansi ("#000000" "#f27481" "#6bcc62" "#e0ce70" "#5594fa" "#c092fa" "#47ccbd" "#ced0d6"
            "#7f8186" "#ff6b7a" "#67ff59" "#ffec1a" "#3399ff" "#d970ff" "#40ffe9" "#ffffff"))
    ("Islands Dark" :paper "#191a1c" :ink "#bcbec4" :cursor "#ced0d6"
     :current "#1f2024" :line "#4b5059" :selection "#214283" :selected-text "#bcbec4"
     :keyword "#cf8e6d" :string "#6aab73" :comment "#7a7e85" :doc "#5f826b"
     :constant "#c77dbb" :variable "#bcbec4" :number "#2aacb8" :function "#56a8f5"
     :ansi ("#000000" "#f27481" "#6bcc62" "#e0ce70" "#5594fa" "#c092fa" "#47ccbd" "#ced0d6"
            "#8c8e93" "#ff6b7a" "#67ff59" "#ffec1a" "#3399ff" "#d970ff" "#40ffe9" "#ffffff"))
    ("Light" :paper "#ffffff" :ink "#080808" :cursor "#000000"
     :current "#f5f8fe" :line "#aeb3c2" :selection "#a6d2ff" :selected-text "#080808"
     :keyword "#0033b3" :string "#067d17" :comment "#8c8c8c" :doc "#8c8c8c"
     :constant "#871094" :variable "#080808" :number "#1750eb" :function "#00627a"
     :ansi ("#000000" "#c93645" "#357d1f" "#817600" "#225cd6" "#6e32e5" "#007a80" "#6e6f73"
            "#6c707e" "#ce434f" "#268426" "#7b6c00" "#0071b9" "#ac48ce" "#1f7f74" "#6e6e71")))
  "編輯器配色。沒有直接對應的語法分類沿用相近的文字色。")

(defvar traceforge-appearance--active nil "目前顯示的外觀，包含尚未確認的預覽。")
(defvar traceforge-appearance--original nil "首次預覽前的外觀，沒有預覽時為 nil。")

(defun traceforge-appearance-options ()
  "列出可用的介面主題與編輯器配色名稱。"
  (list :themes (mapcar #'car traceforge-appearance--themes)
        :schemes (mapcar #'car traceforge-appearance--schemes)))

(defun traceforge-appearance-defaults ()
  "取得本機可用的起始外觀。"
  (let ((fonts (font-family-list)))
    (list :theme (caar traceforge-appearance--themes)
          :scheme (caar traceforge-appearance--schemes)
          :font (or (cl-find-if (lambda (font) (member font fonts))
                                '("JetBrains Mono" "Consolas"))
                    (face-attribute 'default :family))
          :size 10)))

(defun traceforge-appearance-current ()
  "回傳目前可見的外觀，尚未套用時提供預設值。"
  (copy-sequence (or traceforge-appearance--active (traceforge-appearance-defaults))))

(defun traceforge-appearance--merge (changes)
  "合併 CHANGES 的指定欄位，無效輸入在更新介面之前報錯。"
  (unless (plistp changes) (user-error "外觀設定必須由欄位和值組成"))
  (let ((new (traceforge-appearance-current)))
    (cl-loop for (key value) on changes by #'cddr do
             (unless (plist-member new key) (user-error "未知外觀欄位 %s" key))
             (setq new (plist-put new key value)))
    (unless (assoc (plist-get new :theme) traceforge-appearance--themes)
      (user-error "找不到介面主題 %s" (plist-get new :theme)))
    (unless (assoc (plist-get new :scheme) traceforge-appearance--schemes)
      (user-error "找不到編輯器配色 %s" (plist-get new :scheme)))
    (unless (member (plist-get new :font) (font-family-list))
      (user-error "找不到字型 %s" (plist-get new :font)))
    (unless (and (integerp (plist-get new :size)) (> (plist-get new :size) 0))
      (user-error "字型點數必須是正整數"))
    new))

(defun traceforge-appearance--faces (settings)
  "將 SETTINGS 對應到原生 Emacs 介面與編輯器的顯示屬性。"
  (let ((ui (cdr (assoc (plist-get settings :theme) traceforge-appearance--themes)))
        (editor (cdr (assoc (plist-get settings :scheme) traceforge-appearance--schemes))))
    (cl-flet ((u (key) (plist-get ui key))
              (e (key) (plist-get editor key)))
      ;; Windows 在切換背景明暗時會重算字型高度，點數要在配色後套用。
      `((default :background ,(e :paper) :foreground ,(e :ink))
        (default :family ,(plist-get settings :font) :height ,(* 10 (plist-get settings :size)))
        ,@(cl-loop for color in (e :ansi) for i from 0
                   collect (list (intern (format "traceforge-appearance-ansi-%d" i)) :foreground color))
        (cursor :background ,(e :cursor))
        (fringe :background ,(e :paper) :foreground ,(e :line))
        (line-number :background ,(e :paper) :foreground ,(e :line))
        (line-number-current-line :background ,(e :current) :foreground ,(e :ink))
        (hl-line :background ,(e :current) :inherit nil)
        (region :background ,(e :selection) :foreground ,(e :selected-text))
        (font-lock-keyword-face :foreground ,(e :keyword))
        (font-lock-string-face :foreground ,(e :string))
        (font-lock-comment-face :foreground ,(e :comment))
        (font-lock-doc-face :foreground ,(e :doc))
        (font-lock-variable-name-face :foreground ,(e :variable))
        (font-lock-constant-face :foreground ,(e :constant))
        (font-lock-function-name-face :foreground ,(e :function))
        (font-lock-number-face :foreground ,(e :number))
        (tab-bar :background ,(u :window) :foreground ,(u :text) :box nil)
        (mode-line :background ,(u :window) :foreground ,(u :text) :box nil)
        (mode-line-inactive :background ,(u :window) :foreground ,(u :muted) :box nil)
        (header-line :background ,(u :panel) :foreground ,(u :text) :box nil)
        (traceforge-appearance-warning-banner :background ,(u :warning) :foreground ,(u :text))
        (traceforge-appearance-warning-icon :foreground ,(u :warning-icon))
        (traceforge-appearance-warning-link :background ,(u :warning) :foreground ,(u :warning-link))
        (tab-line :background ,(u :panel) :foreground ,(u :text) :box nil)
        (tab-line-tab-current :background ,(u :tab) :foreground ,(u :text)
                              :box (:line-width 1 :color ,(u :outline)))
        (tab-line-tab-inactive :background ,(u :panel) :foreground ,(u :muted) :box nil)
        (highlight :background ,(u :selected) :foreground ,(u :text))
        (minibuffer-prompt :foreground ,(u :muted))
        (vertical-border :foreground ,(u :window))))))

(defun traceforge-appearance--snapshot (faces frame)
  "保留 FRAME 上即將被 FACES 改寫的屬性。FRAME 為 t 時記錄新視窗預設。"
  (cl-loop for (face . attrs) in faces
           collect (cons face (cl-loop for (key _) on attrs by #'cddr
                                        append (list key (face-attribute face key frame))))))

(defun traceforge-appearance--paint (faces frame)
  "將 FACES 套用至 FRAME，nil 表示現有視窗與新視窗預設。"
  (dolist (face faces)
    (apply #'set-face-attribute (car face) frame (cdr face))))

(defvar traceforge-appearance--emoji-checked nil "本行程是否已檢查表情字型。")

(defun traceforge-appearance--emoji ()
  "在首次繪製前為表情字元補上字型，保留既有候選順序。"
  (when (and (eq window-system 'w32) (not traceforge-appearance--emoji-checked))
    (setq traceforge-appearance--emoji-checked t)
    (let ((before face-font-rescale-alist))
      (condition-case failure
          (when (member "Segoe UI Emoji" (font-family-list))
            (let ((font (font-spec :family "Segoe UI Emoji")))
              (push (cons font 0.81) face-font-rescale-alist)
              (set-fontset-font t 'emoji font nil 'append)))
        (error
         (setq face-font-rescale-alist before)
         (message "無法設定表情字型：%s" (error-message-string failure)))))))

(defun traceforge-appearance--show (settings)
  "讓現有及新建視窗共用 SETTINGS。"
  (unless (equal settings traceforge-appearance--active)
    (let* ((faces (traceforge-appearance--faces settings))
           (before (cl-loop for frame in (cons t (frame-list))
                            collect (cons frame (traceforge-appearance--snapshot faces frame))))
           (done nil))
      (unwind-protect
          (progn
            (traceforge-appearance--emoji)
            (traceforge-appearance--paint faces nil)
            (setq traceforge-appearance--active settings done t))
        (unless done (traceforge-appearance--restore before)))))
  (traceforge-appearance-current))

(defun traceforge-appearance--restore (before)
  "依 BEFORE 保留的預設值與各視窗設定復原未完成的更新。"
  (dolist (entry before)
    (traceforge-appearance--paint (cdr entry) (car entry))))

(defun traceforge-appearance-apply (changes)
  "套用 CHANGES 指定的主題、配色、字型或點數，省略的欄位維持原值。"
  (when traceforge-appearance--original (user-error "請先確認或取消預覽"))
  (traceforge-appearance--show (traceforge-appearance--merge changes)))

(defun traceforge-appearance-preview (changes)
  "暫時套用 CHANGES，連續預覽保留同一個取消起點。"
  (let ((start (or traceforge-appearance--original (traceforge-appearance-current))))
    (prog1 (traceforge-appearance--show (traceforge-appearance--merge changes))
      (setq traceforge-appearance--original start))))

(defun traceforge-appearance-confirm ()
  "保留當前外觀並結束預覽。"
  (setq traceforge-appearance--original nil)
  (traceforge-appearance-current))

(defun traceforge-appearance-cancel ()
  "還原第一次預覽前的外觀。"
  (when traceforge-appearance--original
    (traceforge-appearance--show traceforge-appearance--original))
  (traceforge-appearance-confirm))

(provide 'traceforge-appearance)
