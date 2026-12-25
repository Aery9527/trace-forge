;;; traceforge-maven.el --- Maven 與 Gradle 載入及同步 -*- lexical-binding: t; -*-
(require 'face-remap)
(require 'traceforge-actions)
(require 'traceforge-appearance)
(require 'traceforge-lsp)
(require 'traceforge-popup)
(require 'traceforge-trust)
(require 'traceforge-trust-ui)
(require 'traceforge-workbench)

(defvar traceforge-maven--timeout 15 "手動要求後等待工作區選項的秒數。")

(declare-function traceforge-java-workspace-maven-enable "traceforge-java-workspace" (enabled))
(declare-function traceforge-java-workspace-gradle-enable "traceforge-java-workspace" (enabled))
(declare-function traceforge-java-lsp-import-stop "traceforge-java-lsp" ())
(declare-function traceforge-gradle-option-p "traceforge-java-workspace" (item))

(defvar traceforge-maven-mode nil)
(defvar traceforge-maven--installed nil "本次啟用已成功登記的動作。")

(defconst traceforge-maven--commands
  '(("ExternalSystem.ProjectRefreshAction" traceforge-maven--sync :keys ("C-S-o"))
    ("Maven.SyncIncrementally" traceforge-maven--maven-only)
    ("Maven.Reimport" traceforge-maven--maven-only))
  "同步與重新載入共用的工作台入口及 Windows 預設鍵。")

(defun traceforge-maven--enable-import ()
  "在工作區模組與工作台均已啟用後開放兩種建置專案。"
  (when (and traceforge-maven-mode (featurep 'traceforge-java-workspace))
    (let (done)
      (unwind-protect
          (progn
            (traceforge-java-workspace-maven-enable t)
            (traceforge-java-workspace-gradle-enable t)
            (setq done t))
        (unless done (traceforge-maven-mode -1))))))

(with-eval-after-load 'traceforge-java-workspace
  (traceforge-maven--enable-import))

(declare-function traceforge-java-lsp-import-status "traceforge-java-lsp" ())

(defconst traceforge-maven--pom "pom.xml" "Maven 專案設定檔名。")

(defun traceforge-maven--active-p ()
  "操作前與處理延後通知時都須有有效工作台和信任。"
  (and traceforge-maven-mode traceforge-lsp-mode traceforge-lsp-auto-start
       (traceforge-workbench-editor-window) (traceforge-trust-ui-session)))

(defun traceforge-maven--source-p (buffer)
  "只接受專案內以 Java 模式開啟的 BUFFER。"
  (with-current-buffer buffer
    (and (eq major-mode 'java-mode) buffer-file-name
         (string-suffix-p ".java" buffer-file-name t)
         (string-prefix-p (traceforge-workbench-root) buffer-file-name t))))

(defun traceforge-maven--status (buffer)
  "取得 BUFFER 的建置專案狀態，不載入 Java。"
  (when (featurep 'traceforge-java-lsp)
    (with-current-buffer buffer (traceforge-java-lsp-import-status))))

(defun traceforge-maven--editor ()
  "取得目前編輯區的文件。"
  (when-let* ((window (traceforge-workbench-editor-window)))
    (window-buffer window)))

(defun traceforge-maven--source ()
  "優先選擇已有連線的文件，其次是目前文件及其他 Java 分頁。"
  (let ((tabs (seq-filter #'traceforge-maven--source-p (traceforge-workbench-tabs)))
        (current (traceforge-maven--editor)))
    (when (memq current tabs) (setq tabs (cons current (remq current tabs))))
    (or (seq-find #'traceforge-maven--status tabs) (car tabs))))

(defun traceforge-maven--root-system ()
  "依根目錄標記判斷操作對象，路徑與內容的核對留給工作區檢查。"
  (let* ((root (traceforge-workbench-root))
         (file (lambda (name) (expand-file-name name root)))
         (pom (funcall file traceforge-maven--pom))
         (settings (seq-filter #'file-exists-p
                               (mapcar file '("settings.gradle" "settings.gradle.kts"))))
         (builds (seq-filter #'file-exists-p (mapcar file '("build.gradle" "build.gradle.kts")))))
    (cond
     ((and (or settings builds) (file-exists-p pom))
      (user-error "不能混用 Maven 和 Gradle，請另開專案根目錄"))
     ((file-regular-p pom) 'maven)
     ((cdr settings) (user-error "根目錄的 Gradle 設定檔重複"))
     ((cdr builds) (user-error "根目錄的 Gradle 建置檔重複"))
     ((and settings (file-regular-p (car settings))) 'gradle)
     (t (user-error "請開啟含 pom.xml、settings.gradle 或 settings.gradle.kts 的專案根目錄")))))

(defun traceforge-maven--dirty-p (system buffer)
  "判斷工作台分頁 BUFFER 是否為 SYSTEM 尚未儲存的建置設定。"
  (when-let* ((file (buffer-file-name buffer))
              ((buffer-modified-p buffer))
              (name (downcase (file-name-nondirectory file))))
    (if (eq system 'gradle)
        (or (string-suffix-p ".gradle" name) (string-suffix-p ".gradle.kts" name)
            (member name '("gradle.properties" "libs.versions.toml")))
      (equal traceforge-maven--pom name))))

(defun traceforge-maven--check (&optional expected maven-only)
  "確認操作條件並回傳建置系統。MAVEN-ONLY 限定 Maven 入口，後續須符合原要求 EXPECTED。"
  (unless (traceforge-trust-ui-session) (user-error "請先信任目前專案"))
  (unless (traceforge-maven--active-p) (user-error "請先啟用建置專案操作和語言服務自動啟動"))
  (let ((system (traceforge-maven--root-system))
        (known (traceforge-maven--system)))
    (when (and maven-only (eq system 'gradle))
      (user-error "請改用 Sync Gradle Changes"))
    (when (or (and expected (not (eq expected system))) (and known (not (eq known system))))
      (user-error "專案的建置系統已變更，請關閉並重新開啟 Java 文件，再同步"))
    (when (seq-some (lambda (tab) (traceforge-maven--dirty-p system tab)) (traceforge-workbench-tabs))
      (user-error "請先儲存變更的 %s" (if (eq system 'gradle) "Gradle 建置設定" traceforge-maven--pom)))
    system))

(defun traceforge-maven--label (system)
  "取得操作對象 SYSTEM 的介面名稱。"
  (if (eq system 'gradle) "Gradle" "Maven"))

(declare-function traceforge-java-lsp-import-reload "traceforge-java-lsp" ())
(declare-function traceforge-java-lsp-status "traceforge-java-lsp" ())

(defvar traceforge-maven--epoch nil "監聽啟用或信任記錄異動後的操作期間。")
(cl-defstruct traceforge-maven-operation
  "記住要求的文件與當時的操作環境。選項與時限只供後續確認及等待使用。"
  buffer file origin session epoch system option timer run reply)

(defun traceforge-maven--valid-p (op)
  "檢查 OP 所屬分頁與授權環境是否仍成立。"
  (let ((buffer (traceforge-maven-operation-buffer op)))
    (and (traceforge-maven--active-p)
         (eq (traceforge-maven-operation-session op) (traceforge-trust-ui-session))
         (eq (traceforge-maven-operation-epoch op) traceforge-maven--epoch)
         (memq buffer (traceforge-workbench-tabs))
         (equal (traceforge-maven-operation-file op) (buffer-file-name buffer))
         (traceforge-maven--source-p buffer))))

(declare-function traceforge-java-workspace-option "traceforge-java-workspace" ())
(declare-function traceforge-java-workspace-allowed-p "traceforge-java-workspace" (option))

(defvar traceforge-maven--waiting nil "已主動要求重新檢查，尚待接續確認的操作。")
(defvar traceforge-maven--restarting nil "停止舊服務時的通知不能作為本次檢查的結果。")
(defvar traceforge-maven--timer nil "合併目前待處理的狀態更新。")

(defun traceforge-maven--option ()
  "只取得已載入模組的有效選項。"
  (when (featurep 'traceforge-java-workspace)
    (traceforge-java-workspace-option)))

(defun traceforge-maven--kind (item)
  "回傳工作區建置選項 ITEM 的類型。"
  (if (traceforge-gradle-option-p item) 'gradle 'maven))

(defun traceforge-maven--system ()
  "依記憶中的有效選項提供動作名稱所需的建置類型。"
  (when-let* ((item (traceforge-maven--option)))
    (traceforge-maven--kind item)))

(defun traceforge-maven--pending ()
  "只傳回尚未核准的選項。"
  (when-let* ((item (traceforge-maven--option))
              ((not (traceforge-java-workspace-allowed-p item))))
    item))

(defun traceforge-maven--finish ()
  "解除這次主動操作的等待與時限。"
  (when-let* ((op traceforge-maven--waiting))
    (setq traceforge-maven--waiting nil)
    (cancel-timer (traceforge-maven-operation-timer op))))

(defun traceforge-maven--expire (op)
  "只讓原本的等待操作 OP 逾時，不影響新要求。"
  (when (eq op traceforge-maven--waiting)
    (traceforge-maven--finish)
    (message "等待建置工作區檢查逾時，請重新操作")))

(defun traceforge-maven--title (item)
  "取得匯入選項 ITEM 的載入命令文字。"
  (if (traceforge-gradle-option-p item) "Load Gradle Project" "Load Maven Project"))

(defconst traceforge-maven--skip "Skip" "略過這組選項的主動提示。")
(defconst traceforge-maven--hide "Hide This Notification" "不再顯示這一筆訊息。")
(defconst traceforge-maven--font '(:family "Segoe UI" :height 98) "工作台提示的文字樣式。")

(declare-function traceforge-maven-option-root "traceforge-java-workspace" (item))
(declare-function traceforge-maven-option-repository "traceforge-java-workspace" (item))
(declare-function traceforge-maven-option-mirror "traceforge-java-workspace" (item))
(declare-function traceforge-maven-option-settings "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-root "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-session "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-java "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-home "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-settings "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-build "traceforge-java-workspace" (item))
(declare-function traceforge-gradle-option-cache "traceforge-java-workspace" (item))

(defvar traceforge-maven--dialog nil "目前顯示確認的操作。")
(defvar traceforge-maven--frame nil "強制回應的確認視窗。")
(defvar traceforge-maven--buffer nil "專供確認視窗顯示的緩衝區。")
(defvar traceforge-maven--focus nil "目前選取的確認按鈕。")
(defvar traceforge-maven--last nil "顯示或上次按下確認鍵的時間。")
(defvar traceforge-maven--lines nil "按目前視窗寬度排好的內文。")
(defvar traceforge-maven--offset 0 "確認內文的第一個可見行。")
(defvar traceforge-maven--count 0 "可見行數上限。")

(defun traceforge-maven--dialog-title (op)
  "依 OP 的執行資料或原本的匯入選項顯示標題。"
  (if (traceforge-maven-operation-run op)
      (format "Build and Run %s Project" (traceforge-maven--label (traceforge-maven-operation-system op)))
    (traceforge-maven--title (traceforge-maven-operation-option op))))

(defun traceforge-maven--literal (text)
  "避免 TEXT 中的控制字元改變提示的閱讀順序。"
  (replace-regexp-in-string "[[:cntrl:]\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]"
                            (lambda (match) (format "[U+%04X]" (aref match 0)))
                            (substring-no-properties text) t t))

(defun traceforge-maven--maven-details (item)
  "Maven 選項 ITEM 的實際來源和執行風險。"
  (append
   '("即使離線匯入，Maven 仍可能執行專案外掛、建立 target 目錄"
     "並寫入本機儲存庫。離線模式不提供沙箱隔離。")
   (when (traceforge-maven-option-settings item)
     '("未讀取個人 settings.xml。若要自訂，請在啟動前設定"
       "儲存庫  TRACEFORGE_MAVEN_REPOSITORY"
       "鏡像識別  TRACEFORGE_MAVEN_MIRROR_ID"))
   (list (propertize "專案" 'face '(:weight semi-bold))
         (traceforge-maven--literal (traceforge-maven-option-root item))
         (propertize "本機儲存庫" 'face '(:weight semi-bold))
         (traceforge-maven--literal (traceforge-maven-option-repository item))
         (concat (propertize "鏡像    " 'face '(:weight semi-bold))
                 (traceforge-maven--literal (or (traceforge-maven-option-mirror item) "未設定"))))))

(defun traceforge-maven--gradle-fields (item)
  "列出 ITEM 的工作區與工具，供載入和執行確認共用。"
  (list (propertize "專案" 'face '(:weight semi-bold))
        (traceforge-maven--literal (traceforge-gradle-option-root item))
        (concat (propertize "根設定檔    " 'face '(:weight semi-bold))
                (traceforge-maven--literal (traceforge-gradle-option-settings item)))
        (concat (propertize "根建置檔    " 'face '(:weight semi-bold))
                (traceforge-maven--literal (or (traceforge-gradle-option-build item) "無")))
        (propertize "Java" 'face '(:weight semi-bold))
        (traceforge-maven--literal (traceforge-gradle-option-java item))
        (propertize "Gradle 8.5" 'face '(:weight semi-bold))
        (traceforge-maven--literal (traceforge-gradle-option-home item))
        (propertize "唯讀相依快取" 'face '(:weight semi-bold))
        (traceforge-maven--literal (or (traceforge-gradle-option-cache item) "未設定"))))

(defun traceforge-maven--gradle-details (item)
  "列出載入 ITEM 與後續同步的風險。"
  (append
   '("Gradle 會執行建置腳本和外掛，可讀寫專案內外的檔案、"
     "連網及啟動其他程式。離線模式不提供沙箱隔離。"
     "本視窗持續信任且設定相同時，同步或重啟服務會直接執行"
     "修改後的腳本，不再詢問。即使沒有修改也會執行。"
     "停止服務後，已開始的 Gradle 工作仍可能繼續。")
   (traceforge-maven--gradle-fields item)))

(defun traceforge-maven--gradle-run (item)
  "說明 ITEM 的建置及執行許可範圍。"
  (append
   '("每次執行都會要求 Gradle 建置。建置腳本、外掛和主程式可讀寫專案內外的檔案、連網及啟動其他程式。離線模式不提供沙箱隔離。"
     "本次信任期間，即使建置腳本、外掛或程式已修改，也會直接執行，不再詢問。"
     "許可適用於本專案的所有主類別。專案、Java、Gradle、相依快取或根檔名改變時，會重新詢問。"
     "停止後，已開始的 Gradle 工作仍可能繼續。工作台關閉後，背景程序可能再存留 10 分鐘。")
   (traceforge-maven--gradle-fields item)))

(defun traceforge-maven--run-details (info)
  "依 INFO 說明 Maven 執行的影響與再次詢問的條件。"
  (append
   (when (plist-get info :changed)
     (list (propertize "執行模組或 POM 已變更，請重新確認。" 'face '(:weight semi-bold))))
   '("每次執行前會重新同步 POM 並增量建置，可能執行 Maven 外掛和註解處理器，並寫入 target 和本機儲存庫。沒有沙箱隔離。"
     "本次信任期間，服務、匯入設定、執行模組，以及這些模組到專案根的 POM 都不變時，不再詢問。"
     "範圍外的其他模組或父 POM 也可能執行外掛，其變更不會觸發詢問。")
   (list (propertize "專案" 'face '(:weight semi-bold))
         (traceforge-maven--literal (plist-get info :root))
         (propertize "JDK 執行檔" 'face '(:weight semi-bold))
         (traceforge-maven--literal (plist-get info :java)))))

(defun traceforge-maven--details ()
  "只顯示本次將授權的選項和執行風險。"
  (if-let* ((info (traceforge-maven-operation-run traceforge-maven--dialog)))
      (if-let* ((item (plist-get info :gradle)))
          (traceforge-maven--gradle-run item)
        (traceforge-maven--run-details info))
    (let ((item (traceforge-maven-operation-option traceforge-maven--dialog)))
      (if (traceforge-gradle-option-p item)
          (traceforge-maven--gradle-details item)
        (traceforge-maven--maven-details item)))))

(defun traceforge-maven--measure (text)
  "以介面字型量測 TEXT，保留粗體、按鈕外框和原有屬性。"
  (let ((copy (copy-sequence text)))
    (add-face-text-property 0 (length copy) traceforge-maven--font t copy)
    (string-pixel-width copy)))

(defun traceforge-maven--break (text width)
  "依實體寬度 WIDTH 找出 TEXT 能顯示的第一行長度。"
  (let ((low 1) (high (min width (length text))))
    (while (< low high)
      (let ((mid (/ (+ low high 1) 2)))
        (if (<= (traceforge-maven--measure (substring text 0 mid)) width)
            (setq low mid)
          (setq high (1- mid)))))
    low))

(defun traceforge-maven--wrap (width)
  "依 WIDTH 分行，不捨棄路徑內的空白。"
  (let (rows)
    (dolist (line (traceforge-maven--details))
      (while (> (length line) 0)
        (let ((end (traceforge-maven--break line width)))
          (push (substring line 0 end) rows)
          (setq line (substring line end)))))
    (nreverse rows)))

(defun traceforge-maven--space (width height)
  "確認視窗中寬 WIDTH、高 HEIGHT 的邏輯像素留白。"
  (propertize " " 'display `(space :width (,(traceforge-popup-px width))
                                   :height (,(traceforge-popup-px height)) :ascent 66)))

(defun traceforge-maven--button (id text)
  "為 ID 畫出按鈕文字 TEXT 與目前的焦點框。"
  (let* ((dark (equal (plist-get (traceforge-appearance-current) :theme) "Islands Dark"))
         (focus (eq traceforge-maven--focus id))
         (edge (if focus (if dark "#f7f8f9" "#191a1c") (if dark "#4e5157" "#c9ccd2")))
         (side (traceforge-maven--space 14 28))
         (face `(:box (:line-width ,(- (traceforge-popup-px (if focus 2 1))) :color ,edge)
                      ,@(when (eq id 'load) '(:foreground "#ffffff" :background "#3574f0")))))
    (propertize (concat side text side) 'face face 'traceforge-maven-button id
                'pointer 'hand 'mouse-face '(:underline t))))

(defun traceforge-maven--choices (text)
  "將主按鈕 TEXT 和取消按鈕組合為一列。"
  (concat (traceforge-maven--button 'load text)
          (traceforge-maven--space 10 28)
          (traceforge-maven--button 'cancel "Cancel")))

(defun traceforge-maven--run-buttons (width)
  "依可用像素 WIDTH 決定是否縮寫執行按鈕。"
  (let ((buttons (traceforge-maven--choices "Build and Run")))
    (if (<= (traceforge-maven--measure buttons) width) buttons
      (traceforge-maven--choices "Run"))))

(defun traceforge-maven--footer ()
  "窄視窗使用縮寫，保留確認和取消。"
  (let* ((width (frame-pixel-width traceforge-maven--frame))
         (buttons (if (traceforge-maven-operation-run traceforge-maven--dialog)
                      (traceforge-maven--run-buttons (1- (window-body-width
                                                        (frame-selected-window traceforge-maven--frame) t)))
                    (traceforge-maven--choices
                     (if (< width (traceforge-popup-px 300)) "Load"
                       (traceforge-maven--dialog-title traceforge-maven--dialog)))))
         (pad (max 1 (- width (traceforge-maven--measure buttons) (traceforge-popup-px 24)))))
    (insert (propertize " " 'display `(space :width (,pad))) buttons)))

(defun traceforge-maven--paint-dialog ()
  "標題和按鈕位置固定，過長的內文可上下捲動。"
  (with-current-buffer traceforge-maven--buffer
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert (traceforge-maven--space 24 44)
              (propertize "\ue7ba" 'face '(traceforge-appearance-warning-icon
                                         (:family "Segoe Fluent Icons" :height 130)))
              (traceforge-maven--space 10 44)
              (propertize (traceforge-maven--dialog-title traceforge-maven--dialog) 'face '(:weight semi-bold :height 114)))
      (when (> (length traceforge-maven--lines) traceforge-maven--count)
        (insert "      ↑ ↓  捲動"))
      (insert "\n")
      (dotimes (index traceforge-maven--count)
        (insert (traceforge-maven--space 24 24)
                (or (nth (+ traceforge-maven--offset index) traceforge-maven--lines) "") "\n"))
      (insert (traceforge-maven--space 1 16) "\n")
      (traceforge-maven--footer)
      (goto-char (point-min))
      (set-buffer-modified-p nil))))

(defun traceforge-maven--height ()
  "量出確認內容實際高度，包括超出視窗的行。"
  (cdr (window-text-pixel-size (frame-selected-window traceforge-maven--frame)
                              (point-min) (point-max) t most-positive-fixnum)))

(defun traceforge-maven--dialog-size (op)
  "依 OP 的操作選取視窗尺寸。"
  (cond
   ((eq (traceforge-maven-operation-system op) 'gradle) '(620 . 500))
   ((or (traceforge-maven-operation-run op)
        (traceforge-maven-option-settings (traceforge-maven-operation-option op)))
    '(620 . 390))
   (t '(620 . 320))))

(defun traceforge-maven--render ()
  "主視窗尺寸改變時，重新計算內文行數與按鈕空間。"
  (with-current-buffer traceforge-maven--buffer
    (let* ((size (traceforge-maven--dialog-size traceforge-maven--dialog))
           (room (traceforge-popup-size traceforge-maven--frame size))
           (width (max 1 (- (car room) (traceforge-popup-px 48))))
           (height (- (cdr room) (traceforge-popup-px 12))))
      (setq traceforge-maven--lines (traceforge-maven--wrap width)
            traceforge-maven--offset 0
            traceforge-maven--count (max 0 (/ (- height (traceforge-popup-px 88))
                                              (traceforge-popup-px 24))))
      (traceforge-maven--paint-dialog)
      (while (and (> traceforge-maven--count 0) (> (traceforge-maven--height) height))
        (cl-decf traceforge-maven--count)
        (traceforge-maven--paint-dialog)))))

(defvar traceforge-maven--deferred nil "建立或確認中的操作，由呼叫端決定是否答覆。")

(defun traceforge-maven--reply (op accepted)
  "只答覆一次 OP 的執行許可。ACCEPTED 為非 nil 時仍須核對分頁。"
  (when-let* ((reply (traceforge-maven-operation-reply op)))
    (setf (traceforge-maven-operation-reply op) nil)
    (condition-case err
        (funcall reply (and accepted (traceforge-maven--valid-p op) t))
      ((error quit) (message "接收執行確認失敗。%s" (error-message-string err))))))

(defun traceforge-maven--cleanup ()
  "回收本次確認資料，外部關閉也不授權。"
  (let ((buffer traceforge-maven--buffer) (op traceforge-maven--dialog))
    (setq traceforge-maven--frame nil traceforge-maven--dialog nil traceforge-maven--buffer nil
          traceforge-maven--focus nil traceforge-maven--lines nil traceforge-maven--last nil)
    (when (buffer-live-p buffer) (kill-buffer buffer))
    (when (and op (not (eq op traceforge-maven--deferred)))
      (traceforge-maven--reply op nil))))

(defun traceforge-maven--close ()
  "取消本次確認並恢復原焦點。"
  (interactive)
  (when traceforge-maven--frame (traceforge-popup-close traceforge-maven--frame)))

(declare-function traceforge-java-workspace-allow "traceforge-java-workspace" (option))

(defun traceforge-maven--grant (op)
  "確認視窗關閉後，重驗 OP 當時的選項與文件。"
  (traceforge-maven--check (traceforge-maven-operation-system op))
  (unless (traceforge-maven--current-p op)
    (user-error "專案選項或文件已變更，請重新確認"))
  (traceforge-java-workspace-allow (traceforge-maven-operation-option op))
  (traceforge-maven--schedule)
  (traceforge-lsp-restart-java (traceforge-maven-operation-buffer op)))

(defun traceforge-maven--act (button)
  "回應明確選取的 BUTTON。只有主按鈕可提出授權。"
  (when-let* ((op traceforge-maven--dialog))
    (if (traceforge-maven-operation-run op)
        (traceforge-maven--answer-run op button)
      (traceforge-maven--close)
      (traceforge-maven--answer-load op button))))

(defun traceforge-maven--answer-load (op button)
  "關窗後只為確認載入的 BUTTON 處理 OP。"
  (when (eq button 'load)
    (condition-case err
        (traceforge-maven--grant op)
      ((error quit) (message "專案載入失敗。%s" (error-message-string err))))))

(defun traceforge-maven--answer-run (op button)
  "關窗成功後依 BUTTON 答覆 OP，關窗失敗時仍須答覆取消。"
  (let (closed)
    (unwind-protect
        (let ((traceforge-maven--deferred op))
          (traceforge-maven--close)
          (setq closed t))
      (traceforge-maven--reply op (and closed (eq button 'load))))))

(defun traceforge-maven--press ()
  "忽略開窗後或上次確認鍵後一秒內的連按。"
  (interactive)
  (let ((last traceforge-maven--last))
    (setq traceforge-maven--last (float-time))
    (when (and last (>= (- traceforge-maven--last last) 1))
      (traceforge-maven--act traceforge-maven--focus))))

(defun traceforge-maven--move ()
  "切換鍵盤焦點，不直接執行。"
  (interactive)
  (setq traceforge-maven--focus (if (eq traceforge-maven--focus 'load) 'cancel 'load))
  (traceforge-maven--paint-dialog))

(defun traceforge-maven--scroll ()
  "在標題與按鈕之間捲動確認文字。"
  (interactive)
  (let* ((end (max 0 (- (length traceforge-maven--lines) traceforge-maven--count)))
         (line traceforge-maven--offset)
         (next (pcase (event-basic-type last-input-event)
                 ('home 0) ('end end)
                 ('prior (- line traceforge-maven--count)) ('next (+ line traceforge-maven--count))
                 ((or 'up 'wheel-up) (1- line)) (_ (1+ line)))))
    (setq traceforge-maven--offset (max 0 (min next end)))
    (traceforge-maven--paint-dialog)))

(defun traceforge-maven--target (position)
  "取得滑鼠 POSITION 下的按鈕，空白區回傳 nil。"
  (with-current-buffer traceforge-maven--buffer
    (let ((point (posn-point position)))
      (when (and (integerp point) (<= (point-min) point) (< point (point-max)))
        (get-text-property point 'traceforge-maven-button)))))

(defun traceforge-maven--click (event)
  "只回應在同一個按鈕上按下與放開的 EVENT。"
  (interactive "e")
  (let ((button (traceforge-maven--target (event-start event))))
    (when (and button (eq button (traceforge-maven--target (event-end event))))
      (traceforge-maven--act button))))

(defconst traceforge-maven--map
  (define-keymap "<escape>" #'traceforge-maven--close "M-<f4>" #'traceforge-maven--close
                 "<tab>" #'traceforge-maven--move "<backtab>" #'traceforge-maven--move
                 "S-<tab>" #'traceforge-maven--move "<left>" #'traceforge-maven--move
                 "<right>" #'traceforge-maven--move "<return>" #'traceforge-maven--press
                 "SPC" #'traceforge-maven--press "<mouse-1>" #'traceforge-maven--click
                 "<up>" #'traceforge-maven--scroll "<down>" #'traceforge-maven--scroll
                 "<prior>" #'traceforge-maven--scroll "<next>" #'traceforge-maven--scroll
                 "<home>" #'traceforge-maven--scroll "<end>" #'traceforge-maven--scroll
                 "<wheel-up>" #'traceforge-maven--scroll "<wheel-down>" #'traceforge-maven--scroll
                 "<double-wheel-up>" #'traceforge-maven--scroll "<double-wheel-down>" #'traceforge-maven--scroll
                 "<triple-wheel-up>" #'traceforge-maven--scroll "<triple-wheel-down>" #'traceforge-maven--scroll)
  "確認視窗接受的實體按鍵。")

(defun traceforge-maven--show (op)
  "顯示 OP 的強制回應視窗，預設選取取消。"
  (let* ((traceforge-maven--deferred op)
         (title (traceforge-maven--dialog-title op))
         (frame (traceforge-popup-create title #'traceforge-maven--cleanup #'traceforge-maven--render))
         done)
    (unwind-protect
        (progn
          (setq traceforge-maven--frame frame traceforge-maven--dialog op
                traceforge-maven--focus 'cancel
                traceforge-maven--buffer (generate-new-buffer (concat " *" title "*")))
          (with-current-buffer traceforge-maven--buffer
            (special-mode)
            (setq-local mode-line-format nil header-line-format nil truncate-lines t
                        cursor-type nil display-line-numbers nil bidi-display-reordering nil)
            (face-remap-add-relative 'default traceforge-maven--font 'mode-line))
          (set-window-buffer (frame-selected-window frame) traceforge-maven--buffer)
          (traceforge-maven--render)
          (traceforge-popup-show frame traceforge-maven--map)
          (setq done t)
          (if (eq op traceforge-maven--dialog)
              (setq traceforge-maven--last (float-time))
            (traceforge-maven--reply op nil)))
      (unless done (traceforge-maven--withdraw op)))))

(defun traceforge-maven--withdraw (op)
  "撤回 OP。外部取消或顯示失敗時不答覆，不影響後來的視窗。"
  (setf (traceforge-maven-operation-reply op) nil)
  (when (eq traceforge-maven--dialog op) (traceforge-maven--close)))

(defun traceforge-maven--run-window ()
  "執行確認不得取代其他操作或彈窗。"
  (when (or traceforge-maven--waiting traceforge-maven--dialog)
    (user-error "請先完成目前的建置操作，再重新執行"))
  (when (active-minibuffer-window)
    (user-error "請先完成小緩衝區的操作，再重新執行"))
  (when (or (not (eq (selected-frame) (window-frame (traceforge-workbench-editor-window))))
            (seq-some (lambda (frame) (ignore-error user-error (traceforge-popup-origin frame)))
                      (frame-list)))
    (user-error "請先關閉目前的彈窗，再重新執行")))

(defun traceforge-maven--run-system (info)
  "確認 INFO 的 Gradle 選項與工作台、工具及信任期間相符。"
  (if (not (plist-member info :gradle)) 'maven
    (let ((item (plist-get info :gradle)))
      (unless (and (featurep 'traceforge-java-workspace)
                   (traceforge-gradle-option-p item)
                   (equal (traceforge-gradle-option-root item) (plist-get info :root))
                   (equal (traceforge-gradle-option-java item) (plist-get info :java))
                   (eq (traceforge-gradle-option-session item) (traceforge-trust-ui-session)))
        (user-error "請核對 Gradle 執行設定與本次信任期間"))
      'gradle)))

(defun traceforge-maven-confirm-run (info reply)
  "為已開啟的 Java 分頁要求執行許可。INFO 提供 :root、:java。
Gradle 須附 :gradle 選項，只有 Maven 使用 :changed。
REPLY 只收到是否同意，呼叫端仍須重驗許可。回傳撤回本視窗的函式。"
  (let ((op (make-traceforge-maven-operation
             :buffer (current-buffer) :file buffer-file-name :session (traceforge-trust-ui-session)
             :epoch traceforge-maven--epoch :system (traceforge-maven--run-system info) :run info :reply reply)))
    (unless (and (traceforge-maven--valid-p op)
                 (equal (traceforge-workbench-root) (plist-get info :root))
                 (stringp (plist-get info :java)) (not (string-blank-p (plist-get info :java)))
                 (functionp reply))
      (user-error "請核對目前專案、Java 分頁及 %s 執行設定"
                  (traceforge-maven--label (traceforge-maven-operation-system op))))
    (traceforge-maven--run-window)
    (traceforge-maven--show op)
    (lambda () (traceforge-maven--withdraw op))))

(defun traceforge-maven--current-p (op)
  "只在 OP 仍有效且編輯區仍是原來的文件時允許確認。"
  (and (traceforge-maven--valid-p op)
       (eq (traceforge-maven-operation-origin op) (traceforge-maven--editor))
       (eq (traceforge-maven-operation-option op) (traceforge-maven--pending))))

(defun traceforge-maven--confirm (op item)
  "要求確認 OP 取得的 ITEM，不取代其他視窗或小緩衝區。"
  (setf (traceforge-maven-operation-option op) item)
  (traceforge-maven--schedule)
  (when (and (not traceforge-maven--dialog) (traceforge-maven--current-p op) (not (active-minibuffer-window))
             (eq (selected-frame) (window-frame (traceforge-workbench-editor-window))))
    (condition-case err
        (progn
          (traceforge-maven--check (traceforge-maven-operation-system op))
          (traceforge-maven--show op))
      ((error quit) (message "無法顯示載入確認視窗。%s" (error-message-string err))))))

(defun traceforge-maven--resume (op)
  "檢查等待中 OP 所在文件的服務結果。"
  (let ((item (traceforge-maven--pending))
        (status (traceforge-java-lsp-status)))
    (cond
     (item
      (traceforge-maven--finish)
      (traceforge-maven--confirm op item))
     ((stringp status)
      (traceforge-maven--finish)
      (message "%s" status))
     ((memq status '(starting ready)) (traceforge-maven--finish)))))

(defvar traceforge-maven--notice nil "已接管的提示列內容、分頁、選項與寬度。")
(defvar traceforge-maven--skipped nil "本次信任期間略過的選項。")

(defun traceforge-maven--link (text command)
  "在提示列以 TEXT 顯示 COMMAND 的滑鼠入口。"
  (propertize text 'face (list 'traceforge-appearance-warning-link traceforge-maven--font)
              'mouse-face '(:underline t) 'pointer 'hand
              'keymap (define-keymap "<header-line> <down-mouse-1>" #'ignore
                                     "<header-line> <drag-mouse-1>" #'ignore
                                     "<header-line> <mouse-1>" command)))

(defun traceforge-maven--buttons (item width)
  "依實體寬度 WIDTH 選擇 ITEM 的載入按鈕，先保留略過按鈕。"
  (let* ((skip (traceforge-maven--link traceforge-maven--skip #'traceforge-maven--dismiss))
         (load (traceforge-maven--link (traceforge-maven--title item) #'traceforge-maven--sync))
         (wide (concat load "     " skip)))
    (if (< (traceforge-maven--measure wide) width) wide
      (concat (traceforge-maven--link "Load" #'traceforge-maven--sync) "   " skip))))

(defun traceforge-maven--fit (text width)
  "依可用實體像素 WIDTH 縮短 TEXT，保留完整提示。"
  (let* ((clean (replace-regexp-in-string "[[:cntrl:]]" " " text))
         (line (propertize clean 'face traceforge-maven--font 'help-echo text))
         (size (string-pixel-width line)))
    (cond
     ((< width 32) "")
     ((<= size width) line)
     (t (traceforge-maven--shorten line width size)))))

(defun traceforge-maven--shorten (line width size)
  "把寬度為 SIZE 的 LINE 縮到 WIDTH 以內，保留省略號的位置。"
  (let ((end (floor (* (length line) width) size)))
    (while (and (> end 0) (> (+ 20 (string-pixel-width (substring line 0 end))) width))
      (setq end (1- end)))
    (concat (substring line 0 end) "…")))

(defun traceforge-maven--line (text buttons width)
  "保留 BUTTONS 的空間，再依 WIDTH 放入 TEXT。"
  (let* ((height (round (* 2.5 (aref (font-info "Segoe UI-12") 2))))
         (pad (min (/ height 2) (/ width 16)))
         (space (- width pad pad (traceforge-maven--measure buttons)))
         (title (traceforge-maven--fit text (- space pad)))
         (gap (max 1 (- space (traceforge-maven--measure title))))
         (line (concat
                (propertize " " 'display `(space :width (,pad) :height (,height) :ascent 64))
                title (propertize " " 'display `(space :width (,gap)))
                buttons (propertize " " 'display '(space :align-to (+ right-fringe (12)))))))
    (add-face-text-property 0 (length line)
                            (list 'traceforge-appearance-warning-banner traceforge-maven--font) t line)
    line))

(defun traceforge-maven--clear ()
  "只收起自己在受信任工作台顯示的提示，不清除安全警告。"
  (when (and traceforge-maven--notice (traceforge-trust-ui-session)
             (traceforge-workbench-editor-window))
    (traceforge-workbench-set-notice nil nil))
  (setq traceforge-maven--notice nil))

(defconst traceforge-maven--included
  '(("已納入 Maven 專案" . "正在匯入 Maven") ("已納入 Gradle 專案" . "正在匯入 Gradle"))
  "來源檔已通過確認的狀態及對應的匯入進度。")
(defvar-local traceforge-maven--state nil "上次顯示狀態的信任期間與訊息。")
(defvar-local traceforge-maven--hidden nil "本文件目前的錯誤訊息已關閉。")

(defun traceforge-maven--dismiss ()
  "略過目前選項或關閉錯誤。保留手動載入的入口。"
  (interactive)
  (pcase-let ((`(,source ,_ ,item ,_) traceforge-maven--notice))
    (cond (item (cl-pushnew item traceforge-maven--skipped :test #'equal))
          ((buffer-live-p source)
           (with-current-buffer source (setq traceforge-maven--hidden t)))))
  (traceforge-maven--clear))

(defun traceforge-maven--paint (source text item)
  "為 SOURCE 顯示 TEXT。ITEM 非空時提供載入和略過按鈕。"
  (let* ((width (window-pixel-width (traceforge-workbench-editor-window)))
         (key (list source text item width)))
    (unless (equal key traceforge-maven--notice)
      (let* ((buttons (cond (item (traceforge-maven--buttons item (- width 80)))
                            ((rassoc text traceforge-maven--included) "")
                            (t (traceforge-maven--link traceforge-maven--hide
                                                      #'traceforge-maven--dismiss))))
             (line (traceforge-maven--line text buttons width)))
        (traceforge-workbench-set-notice nil line)
        (setq traceforge-maven--notice key)))))

(defun traceforge-maven--changed (status)
  "文件進入 STATUS 時，重設已關閉的提示並顯示完整錯誤或完成訊息。"
  (let ((session (traceforge-trust-ui-session))
        (loading (cdr (assoc status traceforge-maven--included))))
    (cond
     (loading
      (when (equal traceforge-maven--state (cons session loading))
        (message "%s" status)))
     ((and status (not (rassoc status traceforge-maven--included))) (message "%s" status)))
    (setq traceforge-maven--state (cons session status) traceforge-maven--hidden nil)))

(defun traceforge-maven--progress (source)
  "進度優先取編輯中的 Java 文件，其他文件才沿用 SOURCE。"
  (let* ((editor (traceforge-maven--editor))
         (buffer (if (traceforge-maven--source-p editor) editor source))
         (status (traceforge-maven--status buffer)))
    (with-current-buffer buffer
      (unless (equal traceforge-maven--state (cons (traceforge-trust-ui-session) status))
        (traceforge-maven--changed status))
      (if (or (not status) traceforge-maven--hidden (assoc status traceforge-maven--included))
          (traceforge-maven--clear)
        (traceforge-maven--paint buffer status nil)))))

(defun traceforge-maven--display ()
  "在任一檔案分頁上提示尚未載入的專案，否則顯示目前匯入狀態。"
  (if-let* (((traceforge-maven--active-p))
            (source (traceforge-maven--source)))
      (if-let* ((item (traceforge-maven--pending))
                ((not (member item traceforge-maven--skipped)))
                (name (file-name-nondirectory (directory-file-name (traceforge-workbench-root)))))
          (traceforge-maven--paint
           source (format "%s '%s' build scripts found" (traceforge-maven--label (traceforge-maven--kind item))
                          (traceforge-maven--literal name)) item)
        (traceforge-maven--progress source))
    (traceforge-maven--clear)))

(defun traceforge-maven--window (frame)
  "編輯區顯示或 FRAME 大小變動時更新提示。"
  (when-let* ((editor (traceforge-workbench-editor-window))
              ((eq frame (window-frame editor))))
    (traceforge-maven--schedule)))

(defun traceforge-maven--file ()
  "在文件模式或存活狀態變更後更新提示。"
  (when buffer-file-name (traceforge-maven--schedule)))

(defun traceforge-maven--update ()
  "在通知返回後檢查原文件，放棄已失效的操作。"
  (setq traceforge-maven--timer nil)
  (when-let* ((op traceforge-maven--waiting)
              ((not traceforge-maven--restarting)))
    (if (traceforge-maven--valid-p op)
        (with-current-buffer (traceforge-maven-operation-buffer op)
          (traceforge-maven--resume op))
      (traceforge-maven--finish)))
  (when traceforge-maven-mode (traceforge-maven--display)))

(defun traceforge-maven--schedule ()
  "延後處理通知，避免在信任或語言服務回呼內操作畫面。"
  (when (and traceforge-maven-mode (not traceforge-maven--timer))
    (setq traceforge-maven--timer (run-at-time 0 nil #'traceforge-maven--update))))

(defun traceforge-maven--trust ()
  "作廢信任記錄異動前的要求。"
  (setq traceforge-maven--epoch (make-symbol "maven"))
  (unless (traceforge-trust-ui-session)
    (setq traceforge-maven--notice nil traceforge-maven--skipped nil))
  (when (or traceforge-maven--waiting traceforge-maven--dialog)
    (traceforge-maven--close)
    (traceforge-maven--finish)
    (message "信任記錄已變更，建置操作已取消"))
  (traceforge-maven--schedule))

(defun traceforge-maven--restart (op)
  "要求工作區重查，返回後馬上核對 OP，避免漏接同步回覆。"
  (setf (traceforge-maven-operation-timer op)
        (run-at-time traceforge-maven--timeout nil #'traceforge-maven--expire op))
  (setq traceforge-maven--waiting op)
  (let ((traceforge-maven--restarting t) done)
    (unwind-protect
        (progn
          (traceforge-lsp-restart-java (traceforge-maven-operation-buffer op))
          (setq done t))
      (when (and (not done) (eq op traceforge-maven--waiting))
        (traceforge-maven--finish))))
  (when (and (eq op traceforge-maven--waiting) (traceforge-maven--valid-p op))
    (traceforge-maven--resume op)))

(defun traceforge-maven--proceed (op)
  "依 OP 目前連線與許可選擇操作。"
  (let ((item (traceforge-maven--option)))
    (cond
     ((traceforge-java-lsp-import-status) (traceforge-maven--reload (traceforge-maven-operation-system op)))
     ((not item) (traceforge-maven--restart op))
     ((traceforge-java-workspace-allowed-p item)
      (traceforge-lsp-restart-java (traceforge-maven-operation-buffer op)))
     (t (traceforge-maven--confirm op item)))))

(defun traceforge-maven--ready (op)
  "在 OP 的分頁準備完成後再核對工作台，不能採用過期的要求。"
  (when (traceforge-maven--valid-p op)
    (condition-case err
        (progn
          (traceforge-maven--check (traceforge-maven-operation-system op))
          (traceforge-maven--proceed op))
      ((error quit) (message "建置操作失敗。%s" (error-message-string err))))))

(defun traceforge-maven--reload (system)
  "通知目前服務重新載入 SYSTEM，不把送出要求當成匯入成功。"
  (let ((label (traceforge-maven--label system)))
    (if (eq (traceforge-java-lsp-status) 'starting)
        (message "正在匯入 %s" label)
      (message "已要求重新載入 %s" label)
      (traceforge-java-lsp-import-reload))))

(defun traceforge-maven--sync (&optional maven-only)
  "由共用動作同步目前專案。MAVEN-ONLY 限定從 Maven 專用動作進入。"
  (interactive)
  (let ((system (traceforge-maven--check nil maven-only)))
    (when traceforge-maven--waiting (user-error "正在核對建置工作區"))
    (let* ((buffer (or (traceforge-maven--source) (user-error "請先開啟專案內的 Java 來源檔")))
           (op (make-traceforge-maven-operation
                :buffer buffer :file (buffer-file-name buffer) :origin (traceforge-maven--editor)
                :session (traceforge-trust-ui-session) :epoch traceforge-maven--epoch :system system)))
      (traceforge-lsp-prepare-java buffer (lambda () (traceforge-maven--ready op))))))

(defun traceforge-maven--maven-only ()
  "只同步 Maven 專案。"
  (interactive)
  (traceforge-maven--sync t))

(defun traceforge-maven--stop ()
  "在工作台關閉前撤回所有入口。"
  (traceforge-maven-mode -1))

(defun traceforge-maven--remove ()
  "只撤銷本次登記成功的動作。"
  (while traceforge-maven--installed
    (traceforge-actions-unregister (pop traceforge-maven--installed))))

(defun traceforge-maven--enable ()
  "在既有工作台中登記動作和監聽，不載入 Java 模組。"
  (let (done)
    (unwind-protect
        (progn
          (unless (traceforge-workbench-root) (user-error "請先啟用工作台"))
          (dolist (row traceforge-maven--commands)
            (traceforge-actions-register (car row) (cadr row) (cddr row))
            (push (car row) traceforge-maven--installed))
          (setq traceforge-maven--epoch (make-symbol "maven"))
          (add-hook 'window-buffer-change-functions #'traceforge-maven--window)
          (add-hook 'window-size-change-functions #'traceforge-maven--window)
          (add-hook 'kill-buffer-hook #'traceforge-maven--file)
          (add-hook 'after-change-major-mode-hook #'traceforge-maven--file)
          (add-hook 'after-set-visited-file-name-hook #'traceforge-maven--file)
          (add-hook 'traceforge-lsp-state-hook #'traceforge-maven--schedule)
          (add-hook 'traceforge-trust-ui-session-hook #'traceforge-maven--trust)
          (add-hook 'traceforge-trust-changed-hook #'traceforge-maven--trust)
          (add-hook 'traceforge-workbench-stop-hook #'traceforge-maven--stop -95)
          (setq traceforge-actions-build-system-function #'traceforge-maven--system)
          (traceforge-maven--enable-import)
          (setq done t))
      (unless done (traceforge-maven-mode -1)))))

(defun traceforge-maven--disable ()
  "撤除自己的入口與監聽，先撤銷兩種許可，再停止建置專案連線。"
  (when (eq traceforge-actions-build-system-function #'traceforge-maven--system)
    (setq traceforge-actions-build-system-function nil))
  (setq traceforge-maven--epoch nil)
  (traceforge-maven--close)
  (traceforge-maven--clear)
  (setq traceforge-maven--skipped nil)
  (remove-hook 'window-buffer-change-functions #'traceforge-maven--window)
  (remove-hook 'window-size-change-functions #'traceforge-maven--window)
  (remove-hook 'kill-buffer-hook #'traceforge-maven--file)
  (remove-hook 'after-change-major-mode-hook #'traceforge-maven--file)
  (remove-hook 'after-set-visited-file-name-hook #'traceforge-maven--file)
  (remove-hook 'traceforge-lsp-state-hook #'traceforge-maven--schedule)
  (remove-hook 'traceforge-trust-ui-session-hook #'traceforge-maven--trust)
  (remove-hook 'traceforge-trust-changed-hook #'traceforge-maven--trust)
  (traceforge-maven--finish)
  (when traceforge-maven--timer (cancel-timer traceforge-maven--timer))
  (setq traceforge-maven--timer nil)
  (remove-hook 'traceforge-workbench-stop-hook #'traceforge-maven--stop)
  (traceforge-maven--remove)
  (when (featurep 'traceforge-java-workspace)
    (traceforge-java-workspace-gradle-enable nil)
    (traceforge-java-workspace-maven-enable nil))
  (when (featurep 'traceforge-java-lsp)
    (traceforge-java-lsp-import-stop)))

(define-minor-mode traceforge-maven-mode
  "在工作台提供 Maven 及 Gradle 離線載入與同步操作。"
  :global t :group 'tools
  (cond ((and traceforge-maven-mode (not traceforge-maven--installed)) (traceforge-maven--enable))
        ((and (not traceforge-maven-mode) traceforge-maven--installed) (traceforge-maven--disable))))

(provide 'traceforge-maven)
;;; traceforge-maven.el ends here
