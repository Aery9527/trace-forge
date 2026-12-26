"""將 unittest 的執行結果傳送給 TraceForge。"""

import os
import sys


def _stdlib_path():
    """暫時避開腳本與專案提供的搜尋位置，保護事件回報所需的標準庫。"""
    entries = os.environ.get("PYTHONPATH", "").split(os.pathsep)
    entries.append(os.path.dirname(__file__))
    exclude = {os.path.normcase(os.path.abspath(p)) for p in entries}
    return [p for p in sys.path if os.path.normcase(os.path.abspath(p)) not in exclude]


_search = sys.path[:]
sys.path[:] = _stdlib_path()
try:
    import importlib.util
    import io
    import json
    import re
    from contextlib import redirect_stdout, redirect_stderr
    import keyword
    from pathlib import Path
    import time
    import traceback
    import unittest
finally:
    sys.path[:] = _search


NAME_LIMIT = 1024  # 事件接收端可接受的項目全名長度。


def check_length(name):
    """完整名稱必須能被事件接收端保留。"""
    if len(name) > NAME_LIMIT:
        raise ValueError(f"測試或模組名稱超過 {NAME_LIMIT} 字元")


def clean(text):
    """孤立的代理字元會使接收端拒絕整筆 JSON。"""
    return re.sub(r"[\ud800-\udfff]", "\ufffd", text)


class Events:
    """向原始輸出送出完整事件，每筆先與前一段原生輸出隔行。"""

    def __init__(self, package):
        """每個程序只服務一個測試模組。"""
        self.package = clean(package)
        self.stream = sys.stdout

    def send(self, action, name=None, **fields):
        """具名事件歸對應項目，其餘歸套件。"""
        if name is not None:
            fields["Test"] = clean(name)
        packet = json.dumps(dict(Action=action, Package=self.package, **fields))
        self.stream.write("\n" + packet + "\n")
        self.stream.flush()

    def output(self, name, text):
        """保留原文換行並限制跳脫後的單行大小。"""
        size = 3072  # 兩個最長名稱和文字都跳脫為代理對仍不超過行長限制。
        for i in range(0, len(text), size):
            self.send("output", name, Output=clean(text[i:i + size]))


class BinaryOutput(io.RawIOBase):
    """將每次二進位寫入解為獨立的 UTF-8 片段。"""

    def __init__(self, stream):
        """二進位和文字使用相同的歸屬規則。"""
        self.stream = stream

    def writable(self):
        """允許寫入。"""
        return True

    def write(self, data):
        """回傳已接受的原始位元組數。"""
        raw = memoryview(data).tobytes()
        self.stream.write(raw.decode("utf-8", errors="replace"))
        return len(raw)


class Output(io.TextIOBase):
    """將 Python 標準輸出及錯誤歸入當前測試。"""

    encoding = "utf-8"

    def __init__(self, result, original):
        """繫結本次執行的結果。"""
        self.result = result
        self.buffer = BinaryOutput(self)
        self.original = original  # 供需要原生描述元的工具使用。

    def fileno(self):
        """直接寫入這個描述元的資料不會轉成事件。"""
        return self.original.fileno()

    def reconfigure(self, **_options):
        """接受串流設定請求，事件管線維持固定編碼與換行。"""
        self.flush()

    def writable(self):
        """允許文字寫入。"""
        return True

    def write(self, text):
        """保留原始字元數，不自行加換行。"""
        self.result.events.output(self.result.item, text)
        return len(text)


class Result(unittest.TestResult):
    """以方法為最小結算單位，類別保留到收尾結束。"""

    def __init__(self, events):
        """接收單次循序執行的所有回呼。"""
        super().__init__()
        self.events = events
        self.group = None  # 尚未結算的類別。
        self.item = None  # 執行中方法或獨立測試。
        self.repeats = {}  # 同一識別名稱的出現次數。

    def group_for(self, name):
        """類別更換時，前一類別的收尾已完成。"""
        if self.group == name:
            return
        if self.group:
            self.events.send(self.group_status, self.group, Elapsed=self.last_activity - self.group_start)
        self.group = name
        if name:
            self.group_status = "skip"  # 第一次通過才解除全數略過。
            self.group_start = self.last_activity = time.monotonic()
            self.events.send("run", name)

    def class_name(self, full):
        """本檔類別省略模組前綴，匯入的類別保留來源。"""
        return full.removeprefix(self.events.package + ".")

    def identify(self, test):
        """函式與文件測試沒有可供巡覽的類別。"""
        if type(test).__module__ == "unittest.loader":
            return None, self.events.package
        if isinstance(test, unittest.FunctionTestCase) or type(test).__module__ == "doctest":
            return None, test.id()
        cls = type(test)
        group = self.class_name(cls.__module__ + "." + cls.__qualname__)
        return group, group + "/" + test._testMethodName

    def unique_name(self, test):
        """預檢和實際執行使用相同的重複編號。"""
        group, name = self.identify(test)
        count = self.repeats.get(name, 0)
        self.repeats[name] = count + 1
        return group, name if not count else f"{name}#{count:02d}"

    def validate(self, suite):
        """整份套件預檢完成後才允許執行第一個方法。"""
        if isinstance(suite, unittest.BaseTestSuite):
            for test in suite:
                self.validate(test)
        else:
            check_length(self.unique_name(suite)[1])

    def startTest(self, test):
        """父項先於方法出現，重複執行的名稱各自唯一。"""
        super().startTest(test)
        self.current_id = test.id()  # 供子測試訊息判斷歸屬。
        group, name = self.unique_name(test)
        self.group_for(group)
        self.item = name
        self.status = "pass"  # 未收到略過或失敗。
        self.started = time.monotonic()
        self.events.send("run", self.item)

    def stopTest(self, test):
        """方法與其清理步驟合併為一份結果。"""
        self.last_activity = time.monotonic()  # 不把下一類別的初始化算進來。
        self.events.send(self.status, self.item, Elapsed=self.last_activity - self.started)
        if self.group and (self.status == "fail" or self.group_status == "skip"):
            self.group_status = self.status
        self.item = None
        super().stopTest(test)

    def record(self, test, status, text):
        """同一方法的所有結果合併，沒有開始回呼時歸給類別或模組。"""
        if not self.item:
            self.fixture(test.id(), status, text)
            return
        if self.status != "fail":
            self.status = status
        label = "" if test.id() == self.current_id else test.id() + " "
        self.events.output(self.item, label + text)

    def fixture(self, identifier, status, text):
        """標準庫以特殊識別名稱回報類別與模組的前置及收尾結果。"""
        match = re.fullmatch(r"(?:setUp|tearDown)Class \((.+)\)", identifier)
        if match:
            self.group_for(self.class_name(match[1]))
            self.last_activity = time.monotonic()
            if self.group_status != "fail":
                self.group_status = status
            self.events.output(self.group, text)
            return
        self.group_for(None)
        name = self.events.package
        self.events.send("run", name)
        self.events.output(name, text)
        self.events.send(status, name)

    def addFailure(self, test, err):
        """保留斷言失敗及堆疊。"""
        super().addFailure(test, err)
        self.record(test, "fail", format_error(err))

    def addError(self, test, err):
        """保留方法與前置或收尾的例外。"""
        super().addError(test, err)
        self.record(test, "fail", format_error(err))

    def addSkip(self, test, reason):
        """略過原因也屬於測試輸出。"""
        super().addSkip(test, reason)
        self.record(test, "skip", f"Skipped: {reason}\n")

    def addExpectedFailure(self, test, err):
        """預期失敗保留追蹤並按略過呈現。"""
        super().addExpectedFailure(test, err)
        self.record(test, "skip", "Expected failure\n" + format_error(err))

    def addUnexpectedSuccess(self, test):
        """意外成功仍屬失敗。"""
        super().addUnexpectedSuccess(test)
        self.record(test, "fail", "Unexpected success\n")

    def addSubTest(self, test, subtest, err):
        """子測試可重複使用同一名稱，逐次保留在方法輸出。"""
        super().addSubTest(test, subtest, err)
        if err:
            self.record(subtest, "fail", format_error(err))
        else:
            self.events.output(self.item, subtest.id() + " passed\n")


def format_error(err):
    """將 unittest 的例外三元組轉為可閱讀的追蹤。"""
    return "".join(traceback.format_exception(*err))


def module_location(root, file):
    """在專案邊界內依連續的套件初始化檔找出搜尋根和匯入名稱。"""
    folder = file.parent
    names = [file.stem]
    while folder != root and folder != folder.parent and (folder / "__init__.py").is_file():
        names.insert(0, folder.name)
        folder = folder.parent
    return folder, ".".join(names)


def import_source(file, name):
    """拒絕同名模組、非預期來源與匯入後改寫來源的情況。"""
    if file.suffix.lower() != ".py" or file.stem == "__init__" or not file.is_file():
        raise ValueError("需要一般 Python 模組")
    if "." in file.stem or any(not p.isidentifier() or keyword.iskeyword(p) for p in name.split(".")):
        raise ValueError("無效的 Python 模組名稱 " + name)
    if name in sys.modules:
        raise ImportError("模組名稱已被使用 " + name)
    spec = importlib.util.find_spec(name)
    if not spec or not spec.origin or Path(spec.origin) != file:
        raise ImportError("找到的模組來源與指定檔案不同 " + name)
    module = importlib.import_module(name)
    if Path(module.__file__) != file:
        raise ImportError("載入後的模組來源與指定檔案不同 " + name)
    return module


def load_suite(module, selection):
    """整檔接受自訂載入規則，指定類別或方法不得擴大範圍。"""
    loader = unittest.TestLoader()
    if not selection:
        return loader.loadTestsFromModule(module)
    cls = vars(module).get(selection[0])
    if not isinstance(cls, type) or not issubclass(cls, unittest.TestCase):
        raise ValueError("找不到測試類別 " + selection[0])
    if cls.__module__ != module.__name__:
        raise ValueError("所選類別並非來自原檔")
    if len(selection) == 1:
        return loader.loadTestsFromTestCase(cls)
    if len(selection) != 2 or selection[1] not in loader.getTestCaseNames(cls):
        raise ValueError("找不到測試方法 " + selection[1])
    return unittest.TestSuite([cls(selection[1])])


def execute(events, file, selection):
    """讓匯入、測試與模組清理的輸出都經過同一條事件管線。"""
    result = Result(events)
    output = Output(result, sys.stdout)
    errors = Output(result, sys.stderr)
    with redirect_stdout(output), redirect_stderr(errors):
        module = import_source(file, events.package)
        suite = load_suite(module, selection)
        result.validate(suite)
        result.repeats.clear()
        suite.run(result)
    result.group_for(None)
    return result.wasSuccessful()


def main():
    """執行呼叫端已授權的本機測試，只有完整執行才送出結束事件。"""
    root, source, *selection = sys.argv[1:]
    file = Path(source)
    sys.argv[:] = [source]
    root = Path(root)
    started = time.monotonic()
    events = None
    try:
        if not root.is_absolute() or not file.is_absolute() or not file.is_relative_to(root):
            raise ValueError("來源檔必須在專案內")
        if ".." in file.parts or not file.resolve().is_relative_to(root.resolve()):
            raise ValueError("來源路徑超出專案範圍")
        folder, name = module_location(root, file)
        check_length(name)
        events = Events(name)
        events.send("start")
        if sys.path and Path(sys.path[0]) == Path(__file__).parent:
            sys.path.pop(0)
        sys.path.insert(0, str(folder))
        success = execute(events, file, selection)
    except (Exception, SystemExit) as error:
        if events is None:
            events = Events(file.stem[:NAME_LIMIT])
            events.send("start")
        success = isinstance(error, unittest.SkipTest)
        events.send("run", events.package)
        events.output(events.package, traceback.format_exc())
        events.send("skip" if success else "fail", events.package)
    events.send("pass" if success else "fail", Elapsed=time.monotonic() - started)
    return int(not success)


if __name__ == "__main__":
    sys.exit(main())
