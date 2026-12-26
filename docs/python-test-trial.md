# Python unittest 執行試驗

- 本文區分 PyCharm 安裝檔的靜態判讀與 Python 的實際回報。試驗使用獨立的暫存專案，未在 PyCharm 開啟專案，也未驗收選單或鍵盤操作。

## Table of Contents

- [PyCharm 如何選取測試](#pycharm-如何選取測試)
- [方法與結果的對應](#方法與結果的對應)
- [匯入與中斷](#匯入與中斷)

## PyCharm 如何選取測試

- 本機 PyCharm 組建號為 `PY-263.9005.85`。用 JDK 21 的 `javap -c -p` 核對 Python 社群版外掛的 `intellij.python.community.impl.jar` 和 `intellij.python.psi.impl.jar`。
- `TestRunnerService.ServiceState` 預設選自動偵測。`PyAutoDetectionConfigurationFactory.getFactory` 取第一個回報已安裝的候選，找不到才選 `PyUnitTestFactory`。這不能用來斷定個別專案會選哪一套框架。
- 以下以已取得 SDK、選定 unittest、名稱可解析且沒有 doctest 的一般 Python 模組為例。
  - `PyUnitTestFactory.onlyClassesAreSupported` 回傳真。`PythonUnitTestDetectorsBasedOnSettings` 和 `PythonUnitTestDetectorsKt` 檢查類別是否繼承 `unittest.TestCase` 或 `unittest.case.TestCase`。方法名要以小寫 `test` 開頭，辨識到的 pytest fixture 會排除。
  - `PyTestsSharedKt.getTargetForConfig` 從來源元素向上尋找可建立的測試目標。`PyTestsConfigurationProducer.shouldReplace` 讓測試組態優先於一般 Python 執行組態。沒有測試目標時，能否直接執行腳本仍受 `PythonRunConfigurationProducer.isAvailable` 等條件限制。
  - `PyAbstractTestConfiguration.suggestedName` 與英文資源 `PyBundle` 對路徑和 Python 名稱分別使用 `{0} in {1}` 和 `{0} for {1}`。unittest 的框架名稱是 `Unittests`。

| 游標所在位置 | 從安裝檔推得的選擇 |
| --- | --- |
| `Ledger(unittest.TestCase)` 的 `test_deposit` 內 | 該方法 |
| 同一類別的 `setUp` 內 | 整個類別 |
| 類別外的匯入行，檔內有頂層的 `Ledger` | 整個測試檔，檔名不必以 `test_` 開頭 |
| 只有頂層 `def test_deposit()`，沒有測試類別 | 即使檔名以 `test_` 開頭，僅憑這些條件仍不會成為 unittest 目標 |

[回到目錄](#table-of-contents)

---

## 方法與結果的對應

- Windows Python 3.12.10 透過[本機程式執行器](../native/sd-leaf-runner.md)執行暫存觀測程式。直譯器選項為 `-I -B -X utf8 -u`。觀測程式將工作目錄加到搜尋路徑最前方，以 `TestLoader.loadTestsFromName` 載入指定名稱，用 `TestResult` 子類記錄回呼後呼叫原實作。
- 單獨執行 `ledger_checks.Ledger.test_deposit` 收到一次開始、成功與結束，中文輸出「存款正常」完整，執行器回報 `EXIT=0`。
- 執行整個 `ledger_checks` 模組時，`testsRun` 為 10，記錄 4 筆失敗、3 筆錯誤、2 筆略過、1 筆預期失敗和 1 筆意外成功。觀測程式依 `wasSuccessful()` 決定結束碼，本例為 1。這些計數不能相加當作方法數。

| 測試情境 | 觀察到的回報 |
| --- | --- |
| 斷言失敗或拋出 `ValueError` | 前者收到 `addFailure`，後者收到 `addError` |
| 標示略過 | 在開始和結束之間收到 `addSkip`，附原因 |
| 標示預期失敗 | 斷言失敗收到 `addExpectedFailure`，正常返回收到 `addUnexpectedSuccess` |
| 三個 `subTest` 依序帶入 1、2、2，只有 1 通過 | 收到三次 `addSubTest`。兩筆失敗的識別字串相同，最後收到方法的 `stopTest`，沒有另外的 `addFailure` |
| 只有一個通過的子測試 | 先收到 `addSubTest`，再收到方法的 `addSuccess` |
| 只有一個略過的子測試 | 帶參數的子測試收到 `addSkip`，方法直接進入 `stopTest` |
| `Setup.setUpClass` 拋出例外 | 收到 `addError`，識別字串為 `setUpClass (ledger_checks.Setup)`，沒有對應的 `startTest` |

- `Teardown.test_two` 先斷言失敗，接著 `tearDown` 再拋出例外。以下四次回呼都指向同一個方法。

```mermaid
flowchart TB
    accTitle: Two outcomes for one method
    accDescr: A failed assertion and a tearDown error belong to the same test method.
    Start["startTest"] -->|Assertion failure| Fail["addFailure"]
    Fail -->|tearDown error| Error["addError"]
    Error -->|Method ends| Stop["stopTest"]
```

[回到目錄](#table-of-contents)

---

## 匯入與中斷

| 輸入 | 觀測程式與執行器的回報 |
| --- | --- |
| 匯入不存在的模組 | 載入器建立 `_FailedTest`，回報一次 `ImportError`，`EXIT=1` |
| 語法錯誤或模組頂層拋出 `ValueError` | 載入階段直接拋出例外，有堆疊，沒有測試摘要，`EXIT=1` |
| 模組沒有測試 | `testsRun` 為 0，`wasSuccessful()` 為真，`EXIT=0` |
| 方法內執行 `os._exit(0)` | 只收到 `startTest`，沒有摘要，仍收到 `EXIT=0` |
| 方法輸出 `ready` 後等待，從外部停止該次執行器 | 收到開始與 `ready`，沒有結束回呼、摘要或 `EXIT` 回報 |

- 這些結果顯示，只看程序結束碼無法區分正常通過、沒有測試和提早退出。[現有事件結算規則](../lisp/sd-leaf-test-go-events.md#整體狀態)另看主動停止、未結束項目與整體結束事件。

[回到目錄](#table-of-contents)

---
