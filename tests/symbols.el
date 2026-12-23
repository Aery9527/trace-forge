;;; code-mereology-leaf: lisp/sd-leaf-symbols.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-symbols)

(defconst tf-symbols-file "Sample.java" "測試文件名稱。")
(defconst tf-symbols-python "nested.py" "巢狀類別測試文件。")
(defconst tf-symbols-name "Sample" "測試型別名稱。")
(defconst tf-symbols-text "class Sample {}\n" "單一型別。")

(defmacro tf-symbols (file mode &rest body)
  "在 FILE 的暫存緩衝區設定 MODE 並執行 BODY。"
  (declare (indent 2))
  `(with-temp-buffer
     (let ((create-lockfiles nil))
       (setq buffer-file-name (expand-file-name ,file temporary-file-directory))
       (,mode)
       ,@body)))

(defun tf-symbols-read ()
  "讀取目前文件。"
  (traceforge-symbols-read (current-buffer)))

(defun tf-symbols-items ()
  "取得成功讀取的全部項目。"
  (let ((result (tf-symbols-read)))
    (should-not (plist-get result :problem))
    (plist-get result :items)))

(defun tf-symbols-rows ()
  "按位置列出名稱、種類、容器和行號。"
  (let ((items (sort (copy-sequence (tf-symbols-items))
                     :key #'traceforge-symbol-position :lessp #'<)))
    (mapcar (lambda (item)
              (list (traceforge-symbol-name item) (traceforge-symbol-kind item)
                    (traceforge-symbol-container item) (traceforge-symbol-line item)))
            items)))

(ert-deftest tf-symbols-input ()
  "拒絕無文件、已關閉的緩衝區和非緩衝區。"
  (let ((buffer (with-temp-buffer
                  (should-error (tf-symbols-read) :type 'user-error)
                  (current-buffer))))
    (dolist (value (list buffer nil tf-symbols-file))
      (should-error (traceforge-symbols-read value) :type 'user-error))
    (should-not (traceforge-symbols-valid-p nil))))

(ert-deftest tf-symbols-unsupported ()
  "純文字無索引能力。"
  (tf-symbols tf-symbols-file text-mode
    (should (eq (plist-get (tf-symbols-read) :problem) 'unsupported))))

(ert-deftest tf-symbols-empty ()
  "支援索引的空檔回傳空清單。"
  (tf-symbols tf-symbols-file java-mode
    (should (plist-member (tf-symbols-read) :items))
    (should-not (tf-symbols-items))))

(ert-deftest tf-symbols-failure ()
  "索引失敗保留錯誤，後續讀取可重試。"
  (tf-symbols tf-symbols-file text-mode
    (let ((fail t))
      (setq-local imenu-create-index-function
                  (lambda () (if fail (error "broken index") (list (cons tf-symbols-name 1)))))
      (let ((result (tf-symbols-read)))
        (should (eq (plist-get result :problem) 'failed))
        (should (string-match-p "broken index" (plist-get result :message))))
      (setq fail nil)
      (should (= 1 (length (tf-symbols-items)))))))

(ert-deftest tf-symbols-positions ()
  "接受本文件整數及標記，不執行選單命令，不採用無效位置或外部標記。"
  (let ((outer (point-marker)))
    (tf-symbols tf-symbols-file text-mode
      (insert "abc")
      (setq-local imenu-create-index-function
                  (lambda ()
                    (list '("begin" . 1) (cons "end" (point-marker))
                          (cons "elsewhere" outer) (cons "gone" (make-marker))
                          '("command" 2 error "invalid") '("before" . 0)
                          '("after" . 5) '("" . 2) '("*Rescan*" . -99))))
      (let ((items (tf-symbols-items)))
        (should (equal (sort (mapcar #'traceforge-symbol-position items) #'<) '(1 4)))
        (should (equal (sort (mapcar #'traceforge-symbol-name items) #'string<)
                       '("begin" "end")))
        (dolist (item items)
          (should (equal (traceforge-symbol-file item) buffer-file-name))
          (should (eq (traceforge-symbol-buffer item) (current-buffer)))
          (should (traceforge-symbols-valid-p item)))))))

(ert-deftest tf-symbols-generic ()
  "其他模式的巢狀選單保留一般符號，即使名稱像 Python 類別。"
  (tf-symbols tf-symbols-file text-mode
    (setq-local imenu-create-index-function
                (lambda () '(("group" ("Sample (class)" . 1)))))
    (should (equal (tf-symbols-rows) '(("Sample (class)" symbol nil 1))))))

(ert-deftest tf-symbols-java ()
  "Java 預設方法之外補五種宣告，忽略註解、字串，紀錄只列一次。"
  (tf-symbols tf-symbols-file java-mode
    (insert "public class Sample {\n public void run() {}\n"
            " String value = \"class Fake\";\n // class Ghost {}\n"
            " /* interface No {} */\n static class Nested {}\n}\n"
            "interface Reader {}\nenum State { OK }\nrecord Pair(int x) {}\n"
            "@interface Tag {}\n")
    (set-buffer-modified-p nil)
    (let ((rules (copy-tree imenu-generic-expression))
          (skip imenu-generic-skip-comments-and-strings)
          (fold imenu-case-fold-search))
      (should (equal (tf-symbols-rows)
                     '(("Sample" class nil 1) ("run" symbol nil 2) ("Nested" class nil 6)
                       ("Reader" class nil 8) ("State" class nil 9)
                       ("Pair" class nil 10) ("Tag" class nil 11))))
      (should-not (buffer-modified-p))
      (should (equal rules imenu-generic-expression))
      (should (eq skip imenu-generic-skip-comments-and-strings))
      (should (eq fold imenu-case-fold-search)))))

(ert-deftest tf-symbols-java-inline ()
  "類別與方法即使共用行首位置，名稱不同仍要保留。"
  (tf-symbols tf-symbols-file java-mode
    (insert "static class B { void f() {} }\nrecord Pair(int x) { int g() { return x; } }\n")
    (let ((rows (tf-symbols-rows)))
      (should (equal (sort rows :key #'car :lessp #'string<)
                     '(("B" class nil 1) ("Pair" class nil 2)
                       ("f" symbol nil 1) ("g" symbol nil 2)))))))

(ert-deftest tf-symbols-java-custom ()
  "Java 自訂索引完全沿用原規則。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text)
    (let ((rules imenu-generic-expression))
      (setq-local imenu-create-index-function
                  (lambda () (should (eq rules imenu-generic-expression)) '(("custom" . 1))))
      (should (equal (tf-symbols-rows) '(("custom" symbol nil 1)))))))

(ert-deftest tf-symbols-python ()
  "Python 巢狀類別、方法、函式與容器只列一次。"
  (dolist (body '("    def g(\n        self,\n    ):\n"
                  "    def g(self):\n        \"\"\"text\noutside\n\"\"\"\n"
                  "    def g(self):\n        value = 1 + \\\n    2\n"
                  "    def g(self):\n# comment\n"))
    (tf-symbols tf-symbols-python python-mode
      (insert "class A:\n" body "        def h():\n            pass\n")
      (let ((rows (tf-symbols-rows)))
        (should (equal (caar (last rows)) "h"))
        (should (equal (nth 2 (car (last rows))) "A.g")))))
  (tf-symbols tf-symbols-python python-mode
    (insert "class Outer:\n    class Inner:\n        def read(self):\n            pass\n"
            "    class Plain:\n        pass\n    async def write(self):\n        pass\n"
            "\ndef start():\n    def nested():\n        pass\n\nasync def go():\n    pass\n")
    (should (equal (tf-symbols-rows)
                   '(("Outer" class nil 1) ("Inner" class "Outer" 2)
                     ("read" symbol "Outer.Inner" 3) ("Plain" class "Outer" 5)
                     ("write" symbol "Outer" 7) ("start" symbol nil 10)
                     ("nested" symbol "start" 11) ("go" symbol nil 14))))))

(ert-deftest tf-symbols-state ()
  "讀取未存文字的全部範圍，還原游標、選取、限制與修改狀態。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text "  \n")
    (let ((text (buffer-string)) (tick (buffer-chars-modified-tick))
          (transient-mark-mode t))
      (narrow-to-region (- (point-max) 3) (point-max))
      (goto-char (point-min))
      (push-mark (point-max) t t)
      (let ((item (car (tf-symbols-items))))
        (should (traceforge-symbols-valid-p item))
        (should (equal (traceforge-symbol-name item) tf-symbols-name))
        (should (= (traceforge-symbol-position item) 1)))
      (should (= (point) (point-min) (1+ (length tf-symbols-text))))
      (should (= (mark) (point-max) (1+ (length text))))
      (should mark-active)
      (widen)
      (should (equal text (buffer-string)))
      (should (buffer-modified-p))
      (should (= tick (buffer-chars-modified-tick))))))

(ert-deftest tf-symbols-cache ()
  "只改文字屬性不重算，編輯後重新索引，舊位置失效。"
  (tf-symbols tf-symbols-file text-mode
    (insert tf-symbols-text)
    (let ((count 0))
      (setq-local imenu-create-index-function
                  (lambda () (cl-incf count) (list (cons (buffer-string) 1))))
      (let ((old (car (tf-symbols-items))))
        (put-text-property 1 2 'face 'bold)
        (should (traceforge-symbols-valid-p old))
        (tf-symbols-items)
        (should (= count 1))
        (insert "!")
        (should-not (traceforge-symbols-valid-p old))
        (should (equal (traceforge-symbol-name (car (tf-symbols-items)))
                       (concat tf-symbols-text "!")))
        (should (= count 2))))))

(ert-deftest tf-symbols-rename ()
  "改名使舊路徑失效。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text)
    (let ((old (car (tf-symbols-items))))
      (should (traceforge-symbols-valid-p old))
      (setq buffer-file-name (expand-file-name "Other.java" temporary-file-directory))
      (should-not (traceforge-symbols-valid-p old))
      (should (equal buffer-file-name (traceforge-symbol-file (car (tf-symbols-items))))))))

(ert-deftest tf-symbols-mode ()
  "同文字切到其他主模式，舊符號失效。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text)
    (let ((old (car (tf-symbols-items))))
      (should (traceforge-symbols-valid-p old))
      (text-mode)
      (should-not (traceforge-symbols-valid-p old))
      (should (eq (plist-get (tf-symbols-read) :problem) 'unsupported)))))

(ert-deftest tf-symbols-provider ()
  "只更換索引函式也要重算。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text)
    (let ((old (car (tf-symbols-items))))
      (should (traceforge-symbols-valid-p old))
      (setq-local imenu-create-index-function #'ignore)
      (should-not (traceforge-symbols-valid-p old))
      (should-not (tf-symbols-items)))))

(ert-deftest tf-symbols-closed ()
  "文件關閉後不可跳轉。"
  (let ((old (tf-symbols tf-symbols-file java-mode
               (insert tf-symbols-text)
               (prog1 (car (tf-symbols-items))
                 (should (traceforge-symbols-valid-p (car (tf-symbols-items))))))))
    (should-not (traceforge-symbols-valid-p old))))

(ert-deftest tf-symbols-python-conditional-method ()
  "同一類別的方法與條件區塊並列，條件內的定義仍屬於類別。"
  (tf-symbols tf-symbols-python python-mode
    (insert "class A:\n    def g(self):\n        pass\n    if X:\n        def f(self):\n            pass\n")
    (should (equal (tf-symbols-rows)
                   '(("A" class nil 1) ("g" symbol "A" 2) ("f" symbol "A" 5))))))

(ert-deftest tf-symbols-python-conditional-class ()
  "條件區塊內的定義不可讓所在類別被誤認為前一個類別的成員。"
  (tf-symbols tf-symbols-python python-mode
    (insert "class B:\n    pass\nclass A:\n    if X:\n        def f(self):\n            pass\n")
    (should (equal (tf-symbols-rows)
                   '(("B" class nil 1) ("A" class nil 3) ("f" symbol "A" 5)))))
  (tf-symbols tf-symbols-python python-mode
    (insert "class Z:\n    pass\nclass A:\n    if X:\n        class B:\n"
            "            def f(self):\n                pass\n")
    (should (equal (tf-symbols-rows)
                   '(("Z" class nil 1) ("A" class nil 3)
                     ("B" class "A" 5) ("f" symbol "A.B" 6))))))

(ert-deftest tf-symbols-java-record ()
  "變數 record 之後的運算子和條件不算類別，仍列出含型別參數的紀錄。"
  (tf-symbols tf-symbols-file java-mode
    (insert "class C {\n void check(Object record) {\n if (record instanceof Foo) {}\n }\n"
            " void guard(Object obj) {\n switch (obj) { case Foo record when (record.x() > 0) -> {} }\n }\n}\n"
            "record Pair(int x) {}\nrecord Box<T>(T x) {}\n")
    (should (equal (cl-loop for (name kind) in (tf-symbols-rows)
                            when (eq kind 'class) collect name)
                   '("C" "Pair" "Box")))))

(ert-deftest tf-symbols-timeout ()
  "預設索引超時須回報失敗，解除限制後可以重試。"
  (tf-symbols tf-symbols-file java-mode
    (insert tf-symbols-text)
    (let ((imenu-max-index-time 0))
      (should (eq (plist-get (tf-symbols-read) :problem) 'failed)))
    (let ((imenu-max-index-time 5))
      (should (equal (mapcar #'traceforge-symbol-name (tf-symbols-items)) (list tf-symbols-name))))))

(ert-deftest tf-symbols-interrupt ()
  "索引中斷不發布結果，下一次能再次計算。"
  (tf-symbols tf-symbols-file text-mode
    (let ((count 0))
      (setq-local imenu-create-index-function
                  (lambda ()
                    (when (= (cl-incf count) 1) (throw 'stop 'interrupted))
                    (list (cons tf-symbols-name 1))))
      (should (eq (catch 'stop (tf-symbols-read)) 'interrupted))
      (should (equal (traceforge-symbol-name (car (tf-symbols-items))) tf-symbols-name))
      (should (= count 2)))))
