# code-mereology-leaf: scripts/sd-leaf-unittest.md
"""以獨立的 Windows Python 程序驗證 unittest 事件。"""

from contextlib import redirect_stdout
import io
import json
import runpy
from unittest.mock import Mock, patch
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "traceforge-unittest.py"
SOURCE = "checks.py"
CASE = "Ledger"
METHOD = "test_balance"
ITEM = "Ledger/test_balance"
OK = "pass"
BAD = "fail"
SKIP = "skip"
UNICODE = "存款😀"
LINE_LIMIT = 65536
IMPORT = "import unittest\n"
CLASS = "class Ledger(unittest.TestCase):\n"
SAMPLE = IMPORT + CLASS + """\
    def test_balance(self): print("balance")
    def test_more(self): print("more")
class Other(unittest.TestCase):
    def test_other(self): self.fail("unexpected target")
def load_tests(loader, suite, pattern):
    raise ValueError("wrong scope")
"""


def method(body):
    """將測試正文放入單一方法。"""
    return IMPORT + CLASS + "    def test_balance(self):\n" + textwrap.indent(body, "        ")


class Bridge(unittest.TestCase):
    """逐案隔離專案、直譯器與事件串流。"""

    def setUp(self):
        """每個案例使用不同的含空白與中文路徑。"""
        temp = tempfile.TemporaryDirectory(prefix="TF 測試 [A] ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.events = []

    def write(self, name, body):
        """建立測試用的 Python 來源。"""
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body, encoding="utf-8")
        return path

    def launch(self, body, *selection, name=SOURCE, code=0, raw=b"", complete=True):
        """核對程序結束碼、逐行傳輸與套件邊界。"""
        source = self.write(name, body)
        env = dict(os.environ, PYTHONPATH=str(self.root), PYTHONIOENCODING="utf-8",
                   PYTHONUNBUFFERED="1", PYTHONDONTWRITEBYTECODE="1")
        result = subprocess.run([sys.executable, SCRIPT, self.root, source, *selection],
                                cwd=source.parent, env=env, capture_output=True, check=False, timeout=30)
        self.assertEqual(result.stderr, b"")
        self.assertEqual(result.returncode, code)
        self.lines = result.stdout
        self.events = []
        for line in result.stdout.splitlines():
            if line and line != raw:
                self.assertLessEqual(len(line), LINE_LIMIT)
                self.events.append(json.loads(line))
        self.assertEqual(self.events[0]["Action"], "start")
        if complete:
            self.assertEqual(self.events[-1]["Action"], BAD if code else OK)
            self.assertNotIn("Test", self.events[-1])

    def actions(self, name):
        """取得指定節點有順序的狀態變化。"""
        return [e["Action"] for e in self.events
                if e.get("Test") == name and e["Action"] != "output"]

    def text(self, name=ITEM):
        """串接指定節點的文字事件。"""
        return "".join(e["Output"] for e in self.events
                       if e.get("Test") == name and e["Action"] == "output")

    def test_file(self):
        """整檔執行的父節點包住方法，兩者都附耗時。"""
        self.launch(method("pass"))
        self.assertEqual(self.events[0]["Package"], "checks")
        self.assertEqual([(e["Action"], e["Test"]) for e in self.events if "Test" in e],
                         [("run", CASE), ("run", ITEM), (OK, ITEM), (OK, CASE)])
        for e in self.events[-3:]:
            self.assertGreaterEqual(e["Elapsed"], 0)

    def test_class(self):
        """指定類別避開其他類別及模組自訂載入器。"""
        self.launch(SAMPLE, CASE)
        self.assertEqual(self.actions("Ledger/test_more"), ["run", OK])
        self.assertEqual(self.actions(ITEM), ["run", OK])
        self.assertFalse(self.actions("Other"))

    def test_method(self):
        """指定方法只執行該方法。"""
        self.launch(SAMPLE, CASE, METHOD)
        self.assertEqual(self.text(), "balance\n")
        self.assertFalse(self.actions("Ledger/test_more"))

    def test_bad_selection(self):
        """無效的選擇不可退回執行或呼叫輔助方法。"""
        body = SAMPLE.replace("def test_more", "def helper")
        for selection in [("Missing",), (CASE, "missing"), (CASE, "helper")]:
            with self.subTest(selection=selection):
                self.launch(body, *selection, code=1)
                self.assertFalse(self.actions(ITEM))
                self.assertNotIn(b"more", self.lines)
                self.assertEqual(self.actions("checks"), ["run", BAD])

    def test_package(self):
        """多層套件支援相對匯入、根目錄匯入和原檔引數。"""
        self.write("top.py", "VALUE = 2")
        self.write("pkg/__init__.py", "")
        self.write("pkg/子/__init__.py", "")
        self.write("pkg/extra.py", "VALUE = 1")
        body = "from .. import extra\nimport top, sys\n" + method(
            "self.assertEqual(sys.argv, [__file__])\nprint(top.VALUE + extra.VALUE)")
        self.launch(body, name="pkg/子/checks.py")
        self.assertEqual(self.events[0]["Package"], "pkg.子.checks")
        self.assertEqual(self.text(), "3\n")

    def test_bad_path(self):
        """無效模組名和套件入口不得匯入。"""
        for name in ["one-two.py", "if.py", "__init__.py", "checks.txt"]:
            with self.subTest(name=name):
                self.launch("print('not allowed')", name=name, code=1)
                self.assertNotIn(b"not allowed", self.lines)

    def test_stdlib(self):
        """測試根目錄的同名檔案不能替換腳本所需的標準庫。"""
        self.write("json.py", "raise RuntimeError('not stdlib')")
        self.launch(method("import json\nprint(json.loads('12'))"))
        self.assertEqual(self.text(), "12\n")

    def test_occupied(self):
        """來源名稱已被標準庫占用時不得執行該檔。"""
        self.launch("print('not allowed')", name="unittest.py", code=1)
        self.assertEqual(self.actions("unittest"), ["run", BAD])
        self.assertNotIn(b"not allowed", self.lines)

    def test_origin(self):
        """同名套件優先於來源檔時，匯入前就應拒絕。"""
        self.write("checks/__init__.py", "print('not allowed')")
        self.launch(method("pass"), code=1)
        self.assertNotIn(b"not allowed", self.lines)

    def test_changed_origin(self):
        """匯入後來源位置改變時停止執行。"""
        self.launch("__file__ = 'other.py'\n" + method("pass"), code=1)
        self.assertFalse(self.actions(ITEM))

    def test_outcomes(self):
        """核對失敗、略過及預期失敗的訊息與最終狀態。"""
        cases = [
            ("self.fail('balance')", BAD, "AssertionError"),
            ("raise ValueError('failed')", BAD, "ValueError"),
            ("self.skipTest('offline')", SKIP, "offline"),
            ("self.fail('expected')", SKIP, "expected"),
            ("pass", BAD, "unexpected success"),
        ]
        for index, (body, status, message) in enumerate(cases):
            with self.subTest(body=body):
                source = method(body)
                if index >= 3:
                    source += "\nLedger.test_balance = unittest.expectedFailure(Ledger.test_balance)"
                self.launch(source, code=int(status == BAD))
                self.assertEqual(self.actions(ITEM), ["run", status])
                self.assertEqual(self.actions(CASE), ["run", status])
                self.assertIn(message, self.text().lower() if index == 4 else self.text())

    def test_teardown(self):
        """同一方法內的斷言和收尾錯誤各自保留，方法只結算一次。"""
        self.launch(method("self.fail('first')") +
                    "\n    def tearDown(self): raise ValueError('second')", code=1)
        self.assertEqual(self.actions(ITEM), ["run", BAD])
        self.assertIn("AssertionError: first", self.text())
        self.assertIn("ValueError: second", self.text())

    def test_subtests(self):
        """同名子測試逐次顯示，略過不蓋過失敗。"""
        self.launch(method("""for i in (1, 2, 2, 3):
    with self.subTest(n=i):
        if i == 3: self.skipTest("later")
        self.assertEqual(i, 1)"""), code=1)
        self.assertIn("(n=1)", self.text())
        self.assertGreaterEqual(self.text().count("(n=2)"), 2)
        self.assertIn("later", self.text())
        self.assertEqual(self.actions(ITEM), ["run", BAD])
        self.assertEqual(sum(e["Action"] == "run" for e in self.events), 2)

    def test_skipped_subtest(self):
        """一個通過和一個略過不算整項通過。"""
        self.launch(method("with self.subTest(n=1): pass\nwith self.subTest(n=2): self.skipTest('late')"))
        self.assertEqual(self.actions(ITEM), ["run", SKIP])

    def test_async(self):
        """非同步測試使用標準事件迴圈。"""
        self.launch(method("import asyncio\nawait asyncio.sleep(0)").replace(
            "unittest.TestCase", "unittest.IsolatedAsyncioTestCase").replace("def test_", "async def test_"))
        self.assertEqual(self.actions(ITEM), ["run", OK])

    def test_fixtures(self):
        """類別及模組的前置或收尾錯誤歸屬各自節點。"""
        for hook in ("setUpClass", "tearDownClass", "setUpModule", "tearDownModule"):
            with self.subTest(hook=hook):
                is_class = hook.endswith("Class")
                header = "\n    @classmethod\n    def " if is_class else "\ndef "
                args = "cls" if is_class else ""
                body = method("pass") + f"{header}{hook}({args}): raise RuntimeError('oops')"
                self.launch(body, code=1)
                name = CASE if is_class else "checks"
                self.assertEqual(self.actions(name), ["run", BAD])
                self.assertIn("RuntimeError: oops", self.text(name))
                self.assertEqual(self.actions(ITEM), [] if hook.startswith("set") else ["run", OK])

    def test_skipped_group(self):
        """沒有方法啟動的略過仍須呈現。"""
        self.launch(IMPORT + CLASS + "    @classmethod\n    def setUpClass(cls): "
                    "raise unittest.SkipTest('late')\n    def test_one(self): pass")
        self.assertEqual(self.actions(CASE), ["run", SKIP])
        self.launch(IMPORT + "raise unittest.SkipTest('late')")
        self.assertEqual(self.actions("checks"), ["run", SKIP])

    def test_import_errors(self):
        """匯入例外包含提前退出，都保留追蹤資料。"""
        for body, error in [("if", "SyntaxError"), ("raise SystemExit(0)", "SystemExit"),
                            ("import tf_missing_91238", "ModuleNotFoundError")]:
            with self.subTest(error=error):
                self.launch(body, code=1)
                self.assertEqual(self.actions("checks"), ["run", BAD])
                self.assertIn(error, self.text("checks"))
                self.assertIn("Traceback", self.text("checks"))

    def test_external(self):
        """外部同名類別使用模組前綴。"""
        self.write("foreign.py", method("pass"))
        self.launch("from foreign import Ledger as Foreign\n" + method("pass"))
        self.assertEqual(self.actions("foreign.Ledger/test_balance"), ["run", OK])
        self.assertEqual(self.actions(ITEM), ["run", OK])

    def test_duplicates(self):
        """自訂載入器可重複同一方法。"""
        self.launch(method("pass") + """
def load_tests(loader, suite, pattern):
    return unittest.TestSuite(Ledger('test_balance') for _ in range(3))
""")
        for suffix in ("", "#01", "#02"):
            self.assertEqual(self.actions(ITEM + suffix), ["run", OK])

    def test_function(self):
        """函式測試依識別名稱顯示為獨立項目。"""
        self.launch(IMPORT + """
def sample(): pass
def load_tests(loader, suite, pattern):
    return unittest.TestSuite([unittest.FunctionTestCase(sample)])
""")
        self.assertEqual(self.actions("sample"), ["run", OK])

    def test_doctest(self):
        """文件測試使用自身識別名稱。"""
        self.launch('""">>> 1 + 1\\n2\\n"""\n'.replace("\\n", "\n") +
                    "import doctest\ndef load_tests(loader, suite, pattern): return doctest.DocTestSuite()")
        self.assertEqual(self.actions("checks"), ["run", OK])

    def test_output(self):
        """文字、二進位及錯誤輸出保持順序且不偽裝成測試事件。"""
        self.launch("print('root')\n" + method(
            "import sys\nprint('存款😀')\nsys.stderr.buffer.write(b'abc\\xff')\n"
            "sys.stdout.buffer.write(b'end')\nsys.stderr.write('\\ud800')\n"
            "print('{\"Action\":\"fail\"}')"))
        self.assertEqual(self.text(None), "root\n")
        self.assertEqual(self.text(), UNICODE + '\nabc�end�{"Action":"fail"}\n')

    def test_long(self):
        """大段補充平面文字分行後可無損還原。"""
        self.launch(method("print('😀' * 65537, end='')"))
        self.assertEqual(self.text(), "😀" * 65537)
        self.assertTrue(all(len(e.get("Output", "")) <= 4096 for e in self.events))

    def test_raw(self):
        """底層半行與後續事件分開。"""
        self.launch(method("import os\nos.write(1, b'raw')\nprint('done')"), raw=b"raw")
        self.assertIn(b"raw", self.lines.splitlines())
        self.assertEqual(self.text(), "done\n")

    def test_empty(self):
        """空模組只有套件事件。"""
        self.launch("")
        self.assertEqual([e["Action"] for e in self.events], ["start", OK])

    def test_exit(self):
        """提前退出不能留下假完成。"""
        self.launch(method("import os\nos._exit(0)"), complete=False)
        self.assertEqual(self.actions(ITEM), ["run"])
        self.assertEqual(self.actions(None), ["start"])

    def test_spawn(self):
        """Windows 子程序重新載入入口時不執行測試。"""
        self.launch(method("import multiprocessing\np = multiprocessing.get_context('spawn').Process()\n"
                           "p.start()\np.join()\nself.assertEqual(p.exitcode, 0)"))
        self.assertEqual(self.actions(None), ["start", OK])

    def test_hook_error(self):
        """自訂載入器的例外回報到模組。"""
        self.launch(IMPORT + "def load_tests(*args): raise ValueError('bad hook')", code=1)
        self.assertEqual(self.actions("checks"), ["run", BAD])
        self.assertIn("Traceback", self.text("checks"))
        self.assertIn("ValueError: bad hook", self.text("checks"))
        self.assertNotIn(b"unittest.loader.", self.lines)

    def test_large_id(self):
        """過長的識別名稱在執行第一個測試前就拒絕。"""
        self.launch(IMPORT + """
def first(): print("started early")
def large(): pass
large.__name__ = "😀" * 6000
def load_tests(*args):
    return unittest.TestSuite(map(unittest.FunctionTestCase, [first, large]))
""", code=1)
        self.assertNotIn(b"started early", self.lines)
        self.assertEqual(self.actions("checks"), ["run", BAD])
        self.assertIn("1024", self.text("checks"))

    def test_suffix_limit(self):
        """名稱可達上限，但重複後綴也要計入。"""
        body = IMPORT + """
def go(): print("started early")
go.__name__ = "a" * 1024
def load_tests(*args):
    return unittest.TestSuite([unittest.FunctionTestCase(go)] * COUNT)
"""
        self.launch(body.replace("COUNT", "1"))
        self.assertEqual(self.actions("a" * 1024), ["run", OK])
        self.launch(body.replace("COUNT", "2"), code=1)
        self.assertNotIn(b"started early", self.lines)
        self.assertIn("1024", self.text("checks"))

    def test_event_size(self):
        """最壞的跳脫長度不會讓每一行超出解析器上限。"""
        bridge = runpy.run_path(str(SCRIPT))
        name = "😀" * 1024
        with redirect_stdout(io.StringIO()) as sink:
            bridge["Events"](name).output(name, "😀" * 8193)
        lines = [s for s in sink.getvalue().splitlines() if s]
        self.assertLessEqual(max(map(len, lines)), LINE_LIMIT)
        self.assertEqual("".join(json.loads(s)["Output"] for s in lines), "😀" * 8193)

    def test_bad_module_length(self):
        """模擬長目錄，不依賴 Windows 的長路徑政策。"""
        bridge = runpy.run_path(str(SCRIPT))
        source = self.write(SOURCE, "print('started early')")
        args = [str(SCRIPT), str(self.root), str(source)]
        values = dict(module_location=lambda *_: (self.root, "a" * 1025))
        with patch.object(sys, "argv", args), patch.dict(bridge["main"].__globals__, values), \
                redirect_stdout(io.StringIO()) as sink, patch.object(sys, "path", sys.path[:]):
            self.assertEqual(bridge["main"](), 1)
        self.events = [json.loads(s) for s in sink.getvalue().splitlines() if s]
        self.assertEqual(self.events[0]["Package"], "checks")
        self.assertIn("1024", self.text("checks"))
        self.assertNotIn("started early", sink.getvalue())

    def test_outside(self):
        """範圍外的來源不應觸發套件目錄查詢。"""
        bridge = runpy.run_path(str(SCRIPT))
        source = self.write(SOURCE, "print('started early')")
        args = [str(SCRIPT), str(self.root / "nested"), str(source)]
        values = dict(module_location=Mock(side_effect=AssertionError("unexpected lookup")))
        with patch.object(sys, "argv", args), patch.dict(bridge["main"].__globals__, values), \
                redirect_stdout(io.StringIO()) as sink:
            self.assertEqual(bridge["main"](), 1)
        values["module_location"].assert_not_called()
        self.assertNotIn("started early", sink.getvalue())

    def test_reconfigure(self):
        """Windows 模組可要求使用 UTF-8。"""
        self.launch("import sys\nsys.stdout.reconfigure(encoding='utf-8')\n"
                    "sys.stderr.reconfigure(encoding='utf-8')\n" + method("print('存款😀')"))
        self.assertEqual(self.text(), UNICODE + "\n")

    def test_fileno(self):
        """需要底層描述元的工具取得各自原始串流。"""
        self.launch(method("import sys\n"
                           "self.assertEqual(sys.stdout.fileno(), sys.__stdout__.fileno())\n"
                           "self.assertEqual(sys.stderr.fileno(), sys.__stderr__.fileno())"))
        self.assertEqual(self.actions(ITEM), ["run", OK])

    def test_duration(self):
        """以合成時鐘模擬下一類別初始化延遲，排除實機負載干擾。"""
        self.launch(method("pass") + """
import time
class Next(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        clock = time.monotonic
        time.monotonic = lambda: clock() + 60
    def test_next(self): pass
""")
        elapsed = next(e["Elapsed"] for e in self.events if e.get("Test") == CASE and e["Action"] == OK)
        self.assertLess(elapsed, 30)
        self.assertGreaterEqual(self.events[-1]["Elapsed"], 60)

    def test_fixture_exit(self):
        """前置或收尾中止時不將最後一個類別誤報通過。"""
        for hook in ("tearDownClass", "setUpClass"):
            with self.subTest(hook=hook):
                body = method("pass") + "\n"
                if hook == "setUpClass":
                    body += "class Next(unittest.TestCase):\n    def test_next(self): pass\n"
                self.launch(body + f"    @classmethod\n    def {hook}(cls): raise SystemExit(0)", code=1)
                self.assertEqual(self.actions(ITEM), ["run", OK])
                self.assertEqual(self.actions(CASE), ["run"])
                self.assertEqual(self.actions("checks"), ["run", BAD])
                self.assertIn("SystemExit", self.text("checks"))

    def test_direct_case(self):
        """載入器直接回傳單一測試時仍檢查名稱與執行。"""
        self.launch(method("pass") + "\ndef load_tests(*args): return Ledger('test_balance')")
        self.assertEqual(self.actions(ITEM), ["run", OK])

    def test_emacs(self):
        """實際解析器能讀取父子關係、通過、失敗、略過且無遺失。"""
        self.launch(method("pass") + """
    def test_error(self): self.fail('negative')
    def test_skip(self): self.skipTest('skip')
""", code=1)
        log = self.root / "events"
        log.write_bytes(self.lines)
        emacs = os.environ.get("TF_EMACS") or str(
            Path(os.environ["LOCALAPPDATA"]) / "TraceForge/emacs-31.1/bin/emacs.exe")
        result = subprocess.run([emacs, "-Q", "--batch", "-L", ROOT / "lisp", "-l",
                                 ROOT / "tests/unittest-events.el"], cwd=self.root,
                                capture_output=True, check=False, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
