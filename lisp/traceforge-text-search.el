;;; traceforge-text-search.el --- 定位 ripgrep 與搜尋文字 -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'subr-x)

(cl-defstruct traceforge-text-request
  "搜尋目錄、單行查詢與命中上限必填。其餘開關、遮罩和保留容量限制預設關閉。"
  directory query limit case-sensitive word regexp mask top-only byte-limit no-ignore first-line)

(cl-defstruct traceforge-text-row
  "命中行的完整路徑、行號、無換行原文與從零起算的字元範圍。"
  file line text ranges)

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

(defun traceforge-text-search--validate (request callback)
  "在建立行程前檢查 REQUEST 的查詢欄位及 CALLBACK。"
  (unless (and (traceforge-text-request-p request) (functionp callback))
    (user-error "請提供文字搜尋條件和完成函式"))
  (let ((query (traceforge-text-request-query request)))
    (unless (and (stringp query) (not (string-empty-p query))
                 (not (string-match-p "[\r\n\0]" query)))
      (user-error "搜尋文字須為非空單行，不能包含 NUL")))
  (let ((limit (traceforge-text-request-limit request)))
    (unless (and (integerp limit) (> limit 0))
      (user-error "請指定正整數命中上限")))
  (let ((bytes (traceforge-text-request-byte-limit request)))
    (unless (or (null bytes) (and (integerp bytes) (> bytes 0)))
      (user-error "保留容量須為正整數位元組數")))
  (unless (cl-every #'booleanp (list (traceforge-text-request-case-sensitive request)
                                    (traceforge-text-request-regexp request)
                                    (traceforge-text-request-word request)
                                    (traceforge-text-request-top-only request)
                                    (traceforge-text-request-no-ignore request)
                                    (traceforge-text-request-first-line request)))
    (user-error "搜尋開關只接受 t 或 nil")))

(defun traceforge-text-search--masks (mask)
  "解析 MASK 內的檔名樣式，僅允許單層且可直接傳給 Windows 行程的字元。"
  (when mask
    (unless (and (stringp mask) (string-match-p (rx bos (* (in " -~")) eos) mask)
                 (not (string-match-p (rx (any "/\\:[]{}")) mask)))
      (user-error "檔名篩選只接受可列印的 ASCII，不可包含路徑、冒號或括號樣式"))
    (let ((patterns (mapcar #'string-trim (split-string mask "," nil))))
      (when (or (member "" patterns) (member "!" patterns))
        (user-error "檔名篩選不可包含空白項目"))
      patterns)))

(cl-defstruct (traceforge-text--job (:conc-name traceforge-text--))
  "一次查詢的目錄、命中上限、剩餘容量、回呼與行程。取消或完成後釋放回呼。"
  root limit bytes-left regexp filter excluded callback process stderr ready exit closed
  (fragment "") rows (count 0) (skipped 0) dropping truncated invalid (diagnostic "") write-error)

(defun traceforge-text-search--dispose (job)
  "解除 JOB 的回呼並關閉仍存在的行程與輸出管線。"
  (setf (traceforge-text--callback job) nil)
  (dolist (proc (list (traceforge-text--process job) (traceforge-text--stderr job)))
    (when (and proc (process-live-p proc)) (delete-process proc))))

(defconst traceforge-text-search--type "tfmask" "本次 ripgrep 行程的檔名包含類型。")
(defconst traceforge-text-search--skip-type "tfskip" "本次 ripgrep 行程的檔名排除類型。")

(defun traceforge-text-search--pattern (name)
  "將 NAME 中的英文字母轉為不分大小寫的檔名樣式。"
  ;; --type-add 不採用 --glob-case-insensitive，正向 --glob 又會蓋過忽略規則。
  (replace-regexp-in-string
   "[A-Za-z]" (lambda (s) (concat "[" (upcase s) (downcase s) "]")) name t t))

(defun traceforge-text-search--coarse (patterns)
  "將 PATTERNS 放寬為 ripgrep 可依位元組比對的條件，避免漏掉多位元組檔名。"
  (cl-loop for name in patterns
           unless (and (string-prefix-p "!" name) (string-search "?" name))
           collect (subst-char-in-string ?? ?* name)))

(defun traceforge-text-search--filter (patterns)
  "用 PATTERNS 建立以碼位比對的檔名條件。沒有問號時完全交給 ripgrep。"
  (when (cl-some (lambda (name) (string-search "?" name)) patterns)
    (let ((included (cl-loop for name in patterns unless (string-prefix-p "!" name)
                             collect (wildcard-to-regexp name)))
          (excluded (cl-loop for name in patterns when (string-prefix-p "!" name)
                             collect (wildcard-to-regexp (substring name 1)))))
      (lambda (name)
        (let ((case-fold-search t)
              (test (lambda (pattern) (string-match-p pattern name))))
          (and (or (not included) (cl-some test included))
               (not (cl-some test excluded))))))))

(defun traceforge-text-search--excluded-p (job data)
  "依 JOB 的檔名條件檢查 DATA，路徑無法以文字表示時不排除。"
  (when-let* ((filter (traceforge-text--filter job))
              (path (plist-get (plist-get data :path) :text)))
    (not (funcall filter (file-name-nondirectory (subst-char-in-string ?\\ ?/ path))))))

(defun traceforge-text-search--options (patterns)
  "將 PATTERNS 轉成遵守忽略規則的包含與排除參數。"
  ;; 正向 glob 會覆蓋忽略規則，負向 glob 也會略過同名目錄。兩者都改用檔案類型。
  (let (args included excluded)
    (dolist (name (traceforge-text-search--coarse patterns))
      (let* ((skip (string-prefix-p "!" name))
             (type (if skip (setq excluded traceforge-text-search--skip-type)
                     (setq included traceforge-text-search--type)))
             (pattern (traceforge-text-search--pattern (if skip (substring name 1) name))))
        (push "--type-add" args)
        (push (concat type ":" pattern) args)))
    ;; 同時符合時 ripgrep 採用最後指定的規則。
    (append (nreverse args) (when included (list "-t" included)) (when excluded (list "-T" excluded)))))

(defun traceforge-text-search--command (request patterns)
  "取得執行 REQUEST 和檔名條件 PATTERNS 的程式及獨立參數，保留標準輸入給查詢文字。"
  (let ((program (traceforge-text-search-program)))
    (unless program (user-error "找不到 rg"))
    (append (list program "--no-config" "--json" "--crlf"
                  (if (traceforge-text-request-case-sensitive request) "-s" "-i"))
            (unless (traceforge-text-request-regexp request) '("-F"))
            (when (traceforge-text-request-word request) '("-w"))
            '("--hidden" "--no-require-git" "--glob" "!.git")
            (when (traceforge-text-request-no-ignore request) '("--no-ignore"))
            (when (traceforge-text-request-first-line request) '("--max-count=1"))
            (when (traceforge-text-request-top-only request) '("--max-depth" "1"))
            (traceforge-text-search--options patterns)
            '("-f" "-" "--" "."))))

(defun traceforge-text-search--offset (byte)
  "將當行的 UTF-8 BYTE 位移換成字元位移，落在字元內部時回傳 nil。"
  (let ((pos (and (natnump byte) (byte-to-position (1+ byte)))))
    (unless pos (error "命中位置超出行文"))
    (when (= (position-bytes pos) (1+ byte)) (1- pos))))

(defun traceforge-text-search--range (text part)
  "核對 TEXT 內的 PART，略過 ripgrep 位於字元內部的零寬命中。"
  (let* ((first (plist-get part :start))
         (last (plist-get part :end))
         (start (traceforge-text-search--offset first))
         (end (traceforge-text-search--offset last))
         (match (plist-get (plist-get part :match) :text)))
    (cond
     ((and (not start) (= first last) (equal match "")) nil)
     ((and start end (<= start end) (equal (substring text start end) match))
      (cons start end))
     (t (error "命中位置與行文不符")))))

(defun traceforge-text-search--ranges (text matches available)
  "換算 TEXT 的 MATCHES，取得足以判斷是否超過 AVAILABLE 的有效命中。"
  (with-temp-buffer
    (insert text)
    (cl-loop for part across matches
             while (>= available 0)
             for range = (traceforge-text-search--range text part)
             when range do (cl-decf available) and collect range)))

(defun traceforge-text-search--eof (job raw matches)
  "處理 JOB 的末行 RAW，僅在 ripgrep 回傳空陣列 MATCHES 時補上行尾零寬命中。"
  (unless (and (traceforge-text--regexp job) (equal matches [])
               (not (string-empty-p raw)) (not (string-suffix-p "\n" raw)))
    (error "命中事件缺少命中範圍"))
  (list (cons (length raw) (length raw))))

(defun traceforge-text-search--keep (job row)
  "將 ROW 存入 JOB 並扣除可選的保留容量，放不下整列時標記截斷。"
  (let* ((left (traceforge-text--bytes-left job))
         (cost (when left (+ (string-bytes (traceforge-text-row-file row))
                             (string-bytes (traceforge-text-row-text row))))))
    (if (and left (> cost left))
        (setf (traceforge-text--truncated job) t)
      (when left (cl-decf (traceforge-text--bytes-left job) cost))
      (cl-incf (traceforge-text--count job) (length (traceforge-text-row-ranges row)))
      (push row (traceforge-text--rows job)))))

(defun traceforge-text-search--match (job data)
  "將一行命中事件 DATA 登記在 JOB。"
  (let* ((name (plist-get (plist-get data :path) :text))
         (path (subst-char-in-string ?\\ ?/ name))
         (line (plist-get data :line_number))
         (raw (plist-get (plist-get data :lines) :text))
         (text (string-remove-suffix (if (string-suffix-p "\r\n" raw) "\r\n" "\n") raw))
         (matches (plist-get data :submatches))
         (available (- (traceforge-text--limit job) (traceforge-text--count job)))
         (all (if (and (vectorp matches) (> (length matches) 0))
                  (traceforge-text-search--ranges text matches available)
                (traceforge-text-search--eof job raw matches)))
         (more (> (length all) available))
         (ranges (if more (take available all) all)))
    (unless (and (integerp line) (> line 0)
                 (not (string-empty-p path))
                 (not (string-match-p (rx (or (seq bos "/") ":" "\0"
                                              (seq (or bos "/") ".." (or "/" eos)))) path)))
      (error "命中項目缺少有效的來源或位置"))
    (when ranges
      (let ((file (concat (traceforge-text--root job) (string-remove-prefix "./" path))))
        (traceforge-text-search--keep
         job (make-traceforge-text-row :file file :line line :text text :ranges ranges))))
    (when more (setf (traceforge-text--truncated job) t))))

(defun traceforge-text-search--record (job data)
  "先比對 DATA 的檔名，再將符合的命中或略過數記入 JOB。"
  (unless (traceforge-text-search--excluded-p job data)
    (if (or (plist-get (plist-get data :lines) :bytes) (plist-get (plist-get data :path) :bytes))
        (cl-incf (traceforge-text--skipped job))
      (traceforge-text-search--match job data))))

(defun traceforge-text-search--event (job event)
  "將可表示為文字的命中 EVENT 交給 JOB，另計非文字命中。"
  (let ((data (plist-get event :data)))
    (pcase (plist-get event :type)
      ("match" (traceforge-text-search--record job data))
      ;; 超過長度上限的事件無法再讀取路徑，以檔案起始事件決定是否計數。
      ("begin" (setf (traceforge-text--excluded job) (traceforge-text-search--excluded-p job data)))
      ("end" (setf (traceforge-text--excluded job) nil))
      ("summary" nil)
      (_ (error "無效的文字搜尋事件")))))

(defun traceforge-text-search--parse (job)
  "解析 JOB 已收完的單行 JSON，格式錯誤時保留先前的結果。"
  (condition-case nil
      (traceforge-text-search--event
       job (json-parse-string (traceforge-text--fragment job) :object-type 'plist))
    (error (setf (traceforge-text--invalid job) t))))

(defconst traceforge-text-search--event-limit (* 1024 1024)
  "單行 JSON 事件的位元組上限。")

(defun traceforge-text-search--overflow (job)
  "丟棄 JOB 的超長事件，只計入符合檔名條件的略過數。"
  (unless (traceforge-text--excluded job)
    (cl-incf (traceforge-text--skipped job)))
  (setf (traceforge-text--dropping job) t (traceforge-text--fragment job) ""))

(defun traceforge-text-search--piece (job part complete)
  "將 PART 併入 JOB，COMPLETE 表示行尾。超限後只尋找換行，不保留內容。"
  (let ((prefix (traceforge-text--fragment job)))
    (unless (traceforge-text--dropping job)
      (if (> (+ (length prefix) (length part)) traceforge-text-search--event-limit)
          (traceforge-text-search--overflow job)
        (setf (traceforge-text--fragment job) (concat prefix part))))
    (when complete
      (unless (traceforge-text--dropping job)
        (traceforge-text-search--parse job))
      (setf (traceforge-text--dropping job) nil (traceforge-text--fragment job) ""))))

(defun traceforge-text-search--receive (job chunk)
  "以換行分隔 JOB 收到的 CHUNK，保留不完整事件至下一批。"
  (let ((start 0) end)
    (while (and (< start (length chunk)) (traceforge-text--callback job)
                (not (traceforge-text--truncated job)))
      (setq end (string-search "\n" chunk start))
      (traceforge-text-search--piece job (substring chunk start end) end)
      (setq start (1+ (or end (length chunk)))))
    (when (and (traceforge-text--truncated job) (process-live-p (traceforge-text--process job)))
      (delete-process (traceforge-text--process job)))))

(defconst traceforge-text-search--diagnostic-limit (* 16 1024)
  "保留標準錯誤前段的位元組上限。")

(defun traceforge-text-search--diagnostic (job chunk)
  "接收 JOB 的標準錯誤 CHUNK，不讓大量診斷佔滿記憶體。"
  (let* ((old (traceforge-text--diagnostic job))
         (left (- traceforge-text-search--diagnostic-limit (length old))))
    (when (and (> left 0) (traceforge-text--callback job))
      (setf (traceforge-text--diagnostic job) (concat old (substring chunk 0 (min left (length chunk))))))))

(defun traceforge-text-search--result (job)
  "整合 JOB 的有效命中與結束狀態，優先顯示 ripgrep 的診斷。"
  (let* ((code (traceforge-text--exit job))
         (diagnostic (string-trim-right (decode-coding-string (traceforge-text--diagnostic job) 'utf-8-dos)))
         (failure (traceforge-text--write-error job))
         (truncated (traceforge-text--truncated job))
         (problem (cond ((or failure (and (not (memq code '(0 1)))
                                         (not (and truncated (eq code 'signal))))) 'failed)
                        ((or (traceforge-text--invalid job)
                             (and (not truncated) (not (string-empty-p (traceforge-text--fragment job)))))
                         'invalid-output))))
    ;; 部分查詢也可能產生命中，無法證明這些行符合完整條件。
    (list :rows (unless failure (nreverse (traceforge-text--rows job)))
          :count (if failure 0 (traceforge-text--count job))
          :truncated (and (not failure) truncated)
          :skipped (if failure 0 (traceforge-text--skipped job))
          :problem problem
          :message (pcase problem
                     ('invalid-output "文字搜尋輸出格式錯誤")
                     ('failed (or (and (not (string-empty-p diagnostic)) diagnostic)
                                  failure (format "文字搜尋失敗，行程狀態 %s" code)))))))

(defun traceforge-text-search--finish (job)
  "在 JOB 的兩個串流都結束後交付一次結果。"
  (when (and (traceforge-text--callback job) (traceforge-text--ready job)
             (traceforge-text--exit job) (traceforge-text--closed job))
    (let ((callback (traceforge-text--callback job)))
      (setf (traceforge-text--callback job) nil)
      (funcall callback (traceforge-text-search--result job)))))

(defun traceforge-text-search--end (job process)
  "記錄 JOB 的 PROCESS 已結束並嘗試通知呼叫端。"
  (unless (process-live-p process)
    (if (eq process (traceforge-text--stderr job))
        (setf (traceforge-text--closed job) t)
      (setf (traceforge-text--exit job) (if (eq (process-status process) 'exit)
                                          (process-exit-status process) 'signal)))
    (traceforge-text-search--finish job)))

(defun traceforge-text-search--launch (job command directory)
  "在 DIRECTORY 啟動 COMMAND，將兩個輸出串流交給 JOB。"
  (let ((default-directory (file-name-as-directory directory))
        (end (lambda (process _) (traceforge-text-search--end job process))))
    (setf (traceforge-text--stderr job)
          (make-pipe-process :name "TraceForge rg diagnostics" :buffer nil :noquery t
                             :coding 'binary :sentinel end
                             :filter (lambda (_ text) (traceforge-text-search--diagnostic job text)))
          (traceforge-text--process job)
          (make-process :name "TraceForge rg" :command command :connection-type 'pipe
                        :noquery t :buffer nil :coding '(binary . utf-8-unix)
                        :stderr (traceforge-text--stderr job) :sentinel end
                        :filter (lambda (_ text) (traceforge-text-search--receive job text))))))

(defun traceforge-text-search--send (job query)
  "送出 JOB 的 QUERY。寫入失敗時也要關閉輸入，讓行程能結束並交付診斷。"
  (let ((process (traceforge-text--process job)))
    (condition-case err
        (process-send-string process (concat query "\n"))
      (error (setf (traceforge-text--write-error job) (error-message-string err))))
    (condition-case err
        (process-send-eof process)
      (error
       (unless (traceforge-text--write-error job)
         (setf (traceforge-text--write-error job) (error-message-string err)))
       (when (process-live-p process) (delete-process process))))))

(defun traceforge-text-search-start (request callback)
  "非同步執行 REQUEST，結束後通知 CALLBACK。"
  (traceforge-text-search--validate request callback)
  (let* ((patterns (traceforge-text-search--masks (traceforge-text-request-mask request)))
         (command (traceforge-text-search--command request patterns))
         (root (traceforge-text-request-directory request))
         (directory (traceforge-text-search-directory root))
         (job (make-traceforge-text--job :root (file-name-as-directory root)
                                         :limit (traceforge-text-request-limit request)
                                         :bytes-left (traceforge-text-request-byte-limit request)
                                         :regexp (traceforge-text-request-regexp request)
                                         :filter (traceforge-text-search--filter patterns)
                                         :callback callback))
         ready)
    (unless directory (user-error "系統字碼頁無法表示搜尋路徑，且沒有可用的短路徑"))
    (unwind-protect
        (progn
          (traceforge-text-search--launch job command directory)
          (traceforge-text-search--send job (traceforge-text-request-query request))
          (setf (traceforge-text--ready job) t)
          (run-at-time 0 nil #'traceforge-text-search--finish job)
          (setq ready job))
      (unless ready (traceforge-text-search--dispose job)))))

(defun traceforge-text-search-cancel (job)
  "取消 JOB，不再傳送結果。"
  (unless (traceforge-text--job-p job) (user-error "請指定文字搜尋工作"))
  (traceforge-text-search--dispose job))

(provide 'traceforge-text-search)
;;; traceforge-text-search.el ends here
