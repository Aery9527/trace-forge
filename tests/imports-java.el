;;; code-mereology-leaf: lisp/sd-leaf-imports-java.md -*- lexical-binding: t; -*-
(require 'ert)
(require 'traceforge-imports-java)

(defun tf-ij-case (source preview expected)
  "比較 SOURCE 和 PREVIEW。EXPECTED 是預期的新增名稱清單或拒絕原因片段。"
  (with-temp-buffer
    (insert source)
    (let* ((case-fold-search t)
           (reply (traceforge-imports-java-check preview))
           (reason (plist-get reply :reason)))
      (should (plistp reply))
      (should-not (plist-get reply :pending))
      (if (stringp expected)
          (progn
            (should-not (plist-get reply :added))
            (should (stringp reason))
            (should (string-search expected reason)))
        (should-not reason)
        (should (equal-including-properties expected (plist-get reply :added)))))))

(ert-deftest tf-ij-empty ()
  (tf-ij-case ""
              ""
              nil))

(ert-deftest tf-ij-unchanged ()
  (tf-ij-case "import vendor.missing.Widget;\npublic class Main {}\n"
              "import vendor.missing.Widget;\npublic class Main {}\n"
              nil))

(ert-deftest tf-ij-added ()
  (tf-ij-case "public class Main {}\n"
              "import java.util.List;\nimport static java.lang.Math.PI;\nimport java.util.List;\nimport java.awt.*;\npublic class Main {}\n"
              '("java.util.List" "static java.lang.Math.PI" "java.awt.*")))

(ert-deftest tf-ij-widget ()
  (tf-ij-case "import vendor.missing.Widget;\nimport java.util.Set;\npublic class Main { Widget item; }\n"
              "public class Main { Widget item; }\n"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-star-unknown ()
  (tf-ij-case "import vendor.missing.*;\nimport java.util.Set;\npublic class Main { Widget item; }\n"
              "public class Main { Widget item; }\n"
              "vendor.missing.*"))

(ert-deftest tf-ij-see ()
  (tf-ij-case "import vendor.missing.Widget;\nimport java.util.Set;\n/** @see Widget */\npublic class Main {}\n"
              "/** @see Widget */\npublic class Main {}\n"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-link ()
  (tf-ij-case "import vendor.missing.Widget;\nimport java.util.Set;\n/** {@link Widget#open()} */\npublic class Main {}\n"
              "/** {@link Widget#open()} */\npublic class Main {}\n"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-comment ()
  (tf-ij-case "import java.util.Set;\nimport java.util.List;\n// Set the value\npublic class Main { List<String> names; }\n"
              "import java.util.List;\n// Set the value\npublic class Main { List<String> names; }\n"
              nil))

(ert-deftest tf-ij-qualified ()
  (tf-ij-case "import static java.lang.Math.max;\npublic class Main { int i = Math.max(1, 2); }\n"
              "public class Main { int i = Math.max(1, 2); }\n"
              nil))

(ert-deftest tf-ij-substitute ()
  (tf-ij-case "import nonexistent.ArrayList;\npublic class Main { ArrayList<String> names; }\n"
              "import java.util.ArrayList;\npublic class Main { ArrayList<String> names; }\n"
              "nonexistent.ArrayList"))

(ert-deftest tf-ij-same-line ()
  (tf-ij-case "import java.util.List; import java.util.List; import java.util.Set;\npublic class Main { List<String> names; }\n"
              "import java.util.List;\npublic class Main { List<String> names; }\n"
              nil))

(ert-deftest tf-ij-string-import ()
  (tf-ij-case "import java.util.List;\nimport java.util.Set;\npublic class Main { List<String> names; String test = \"import vendor.missing.Bad;\"; }\n"
              "import java.util.List;\npublic class Main { List<String> names; String test = \"import vendor.missing.Bad;\"; }\n"
              nil))

(ert-deftest tf-ij-text-use ()
  (tf-ij-case "import java.util.Set;\nimport java.util.List;\npublic class Main { List<String> names; String test = \"\"\"\nSet\nimport vendor.missing.Bad;\n\"\"\"; }\n"
              "import java.util.List;\npublic class Main { List<String> names; String test = \"\"\"\nSet\nimport vendor.missing.Bad;\n\"\"\"; }\n"
              "java.util.Set"))

(ert-deftest tf-ij-escaped ()
  (tf-ij-case "import vendor.missing.Widget;\npublic class Main { \\u0057idget item; }\n"
              "public class Main { \\u0057idget item; }\n"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-body ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { Widget item; }"
              "class Main { Widget item; }"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-see-args ()
  (tf-ij-case "import vendor.missing.Widget;\n/** @see Type#method(Widget) */ class Main {}"
              "/** @see Type#method(Widget) */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-see-lines ()
  (tf-ij-case "import vendor.missing.Widget;\n/** @see Type#method(String,\n * Widget) */ class Main {}"
              "/** @see Type#method(String,\n * Widget) */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-link-lines ()
  (tf-ij-case "import vendor.missing.Widget;\n/** {@link Type#method(List,\n * Widget)} */ class Main {}"
              "/** {@link Type#method(List,\n * Widget)} */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-linkplain ()
  (tf-ij-case "import vendor.missing.Widget;\n/** {@linkplain Widget} */ class Main {}"
              "/** {@linkplain Widget} */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-value ()
  (tf-ij-case "import vendor.missing.Widget;\n/** {@value Widget#FIRST} */ class Main {}"
              "/** {@value Widget#FIRST} */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-throws ()
  (tf-ij-case "import vendor.missing.Widget;\n/** @throws Widget on failure */ class Main {}"
              "/** @throws Widget on failure */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-exception ()
  (tf-ij-case "import vendor.missing.Widget;\n/** @exception Widget on failure */ class Main {}"
              "/** @exception Widget on failure */ class Main {}"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-open-string ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"abc;\nWidget item; }"
              "class Main { String s = \"abc;\nWidget item; }"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-end-string ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"Widget"
              "class Main { String s = \"Widget"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-open-char ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { char s = 'a;\nWidget w; }"
              "class Main { char s = 'a;\nWidget w; }"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-open-comment ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { /* Widget "
              "class Main { /* Widget "
              "vendor.missing.Widget"))

(ert-deftest tf-ij-block-quote ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"\"\"\n\"t\n\"\"\"; Widget w; }"
              "class Main { String s = \"\"\"\n\"t\n\"\"\"; Widget w; }"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-repeated-escape ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { \\uuu0057idget w; }"
              "class Main { \\uuu0057idget w; }"
              "vendor.missing.Widget"))

(ert-deftest tf-ij-ordinary-comment ()
  (tf-ij-case "import vendor.missing.Widget;\n// Widget\npublic class Main {}\n"
              "// Widget\npublic class Main {}\n"
              nil))

(ert-deftest tf-ij-case ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { int widget; }"
              "class Main { int widget; }"
              nil))

(ert-deftest tf-ij-part ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { int oldWidget, WidgetValue, Widget_Name, Widget$Id; }"
              "class Main { int oldWidget, WidgetValue, Widget_Name, Widget$Id; }"
              nil))

(ert-deftest tf-ij-string ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"Widget\"; }"
              "class Main { String s = \"Widget\"; }"
              nil))

(ert-deftest tf-ij-text-clear ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"\"\"\nimport foo.X;\n\"\"\"; }"
              "class Main { String s = \"\"\"\nimport foo.X;\n\"\"\"; }"
              nil))

(ert-deftest tf-ij-escape-clear ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { String s = \"\\u4e2d\"; }"
              "class Main { String s = \"\\u4e2d\"; }"
              nil))

(ert-deftest tf-ij-class ()
  (tf-ij-case "import vendor.missing.Widget;\nclass Main { vendor.missing.Widget w; }"
              "class Main { vendor.missing.Widget w; }"
              nil))

(ert-deftest tf-ij-unused ()
  (tf-ij-case "import vendor.missing.Widget;\npublic class Main {}\n"
              "public class Main {}\n"
              nil))

(ert-deftest tf-ij-throws-description ()
  (tf-ij-case "import java.util.Set;\n/** @throws IOException if the Set is empty */\npublic class Main {}\n"
              "/** @throws IOException if the Set is empty */\npublic class Main {}\n"
              nil))

(ert-deftest tf-ij-static-call ()
  (tf-ij-case "import static java.lang.Math.max;\nclass Main { int i = max(1, 2); }"
              "class Main { int i = max(1, 2); }"
              "static java.lang.Math.max"))

(ert-deftest tf-ij-chinese ()
  (tf-ij-case "import 公司.工具.元件;\nclass Main { 元件 物件; }"
              "class Main { 元件 物件; }"
              "公司.工具.元件"))

(ert-deftest tf-ij-dollar ()
  (tf-ij-case "import 公司.工具.$型別;\nclass Main { $型別 物件; }"
              "class Main { $型別 物件; }"
              "公司.工具.$型別"))

(ert-deftest tf-ij-collapse ()
  (tf-ij-case "import java.util.List;\nclass Main { List l; }"
              "import java.util.*;\nclass Main { List l; }"
              '("java.util.*")))

(ert-deftest tf-ij-expand ()
  (tf-ij-case "import java.util.*;\nclass Main { List l; }"
              "import java.util.List;\nclass Main { List l; }"
              '("java.util.List")))

(ert-deftest tf-ij-static-star ()
  (tf-ij-case "import static foo.C.List;\nclass Main { List l; }"
              "import static foo.C.*;\nclass Main { List l; }"
              '("static foo.C.*")))

(ert-deftest tf-ij-wrong-star ()
  (tf-ij-case "import foo.C.List;\nclass Main { List l; }"
              "import static foo.C.*;\nclass Main { List l; }"
              "foo.C.List"))

(ert-deftest tf-ij-wrong-static ()
  (tf-ij-case "import static foo.C.List;\nclass Main { List l; }"
              "import foo.C.List;\nclass Main { List l; }"
              "static foo.C.List"))

(ert-deftest tf-ij-different-package ()
  (tf-ij-case "import a.List;\nclass Main { List l; }"
              "import b.*;\nclass Main { List l; }"
              "a.List"))

(ert-deftest tf-ij-package ()
  (tf-ij-case "package a;\npublic class Main {}\n"
              "package b;\npublic class Main {}\n"
              "套件"))

(ert-deftest tf-ij-body-change ()
  (tf-ij-case "public class Main {}\n"
              "class Main {}"
              "正文"))

(ert-deftest tf-ij-move ()
  (tf-ij-case "package a;\nimport a.X; // X\nimport b.Y; // Y\npublic class Main {}\n"
              "package a;\nimport b.Y; // Y\nimport a.X; // X\n\npublic class Main {}\n"
              nil))

(ert-deftest tf-ij-lost ()
  (tf-ij-case "import vendor.missing.Widget;\n// 說明\npublic class Main {}\n"
              "public class Main {}\n"
              "註解"))

(ert-deftest tf-ij-duplicate-comment ()
  (tf-ij-case "// A\n// A\npublic class Main {}\n"
              "// A\npublic class Main {}\n"
              "註解"))

(ert-deftest tf-ij-order-block ()
  (tf-ij-case "import a.X;\nimport b.Y;\nclass Main { String t = \"\"\"\nimport bad.X;\n\"\"\"; }"
              "import b.Y;\nimport a.X;\nclass Main { String t = \"\"\"\nimport bad.X;\n\"\"\"; }"
              nil))

(ert-deftest tf-ij-bad-package ()
  (tf-ij-case "package a./* c */b;\npublic class Main {}\n"
              "package a./* c */b;\npublic class Main {}\n"
              "套件"))

(ert-deftest tf-ij-bad-import ()
  (tf-ij-case "import a./* c */b;\npublic class Main {}\n"
              "public class Main {}\n"
              "匯入"))

(ert-deftest tf-ij-escape-import ()
  (tf-ij-case "import a.\\u0057idget;\npublic class Main {}\n"
              "public class Main {}\n"
              "匯入"))

(ert-deftest tf-ij-bad-end ()
  (tf-ij-case "import a.X\npublic class Main {}\n"
              "public class Main {}\n"
              "匯入"))

(ert-deftest tf-ij-bad-comment ()
  (tf-ij-case "/* 未關閉\npublic class Main {}\n"
              "/* 未關閉\npublic class Main {}\n"
              "註解"))

(ert-deftest tf-ij-method ()
  (tf-ij-case "import a.Widget;\nclass Main { /** @see Widget */ void run() {} }"
              "class Main { /** @see Widget */ void run() {} }" "a.Widget"))

(ert-deftest tf-ij-see-limit ()
  (tf-ij-case "import a.Set;\n/** @see List\n * Set the value */ class Main {}"
              "/** @see List\n * Set the value */ class Main {}" nil))

(ert-deftest tf-ij-ordinary-block ()
  (tf-ij-case "import a.Widget;\n/* @see Widget */ class Main {}"
              "/* @see Widget */ class Main {}" nil))

(ert-deftest tf-ij-close-next-line ()
  (tf-ij-case "import a.Widget;\nclass M { String s = \"oops\nWidget item;\"; }"
              "class M { String s = \"oops\nWidget item;\"; }" "a.Widget"))

(ert-deftest tf-ij-missing-second ()
  (tf-ij-case "import a.Free; import b.Widget;\nclass M { Widget x; }"
              "class M { Widget x; }" "b.Widget"))

(ert-deftest tf-ij-local-case ()
  "來源已有區域設定時，副本也要區分大小寫。"
  (with-temp-buffer
    (setq-local case-fold-search t)
    (insert "import a.Widget;\nclass M { int widget; }")
    (should-not (plist-get (traceforge-imports-java-check "class M { int widget; }") :reason))
    (should case-fold-search)))

(ert-deftest tf-ij-annotation ()
  (tf-ij-case "import vendor.missing.Widget;\n@Widget class Main {}"
              "@Widget class Main {}" "vendor.missing.Widget"))

(ert-deftest tf-ij-original ()
  "原分頁縮限不影響檢查。失敗或成功都不改文字、選區、歷史與版本。"
  (with-temp-buffer
    (buffer-enable-undo)
    (insert "import a.X;\nclass M { X x; }\n")
    (narrow-to-region 14 20)
    (goto-char 15)
    (push-mark 18 t t)
    (let ((tick (buffer-modified-tick)) (history (copy-tree buffer-undo-list))
          (active mark-active) (modified (buffer-modified-p)))
      (should (string-search "a.X" (plist-get (traceforge-imports-java-check "class M { X x; }\n") :reason)))
      (let ((preview (propertize "import a.X;\nimport a.Y;\nclass M { X x; }\n" 'face 'bold)))
        (should (equal-including-properties '("a.Y")
                                            (plist-get (traceforge-imports-java-check preview) :added))))
      (should (equal (list (point-min) (point-max) (point) (mark)) '(14 20 15 18)))
      (should (eq mark-active active))
      (should (eq modified (buffer-modified-p)))
      (should (equal history buffer-undo-list))
      (should (= tick (buffer-modified-tick))))))
