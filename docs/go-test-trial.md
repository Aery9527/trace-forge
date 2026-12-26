# Go 測試執行試驗

2026-12-26 在 Windows x64 使用 `7876bae` 的[本機執行器](../native/sd-leaf-runner.md)協定與 Go 1.27.3。目的為確認怎麼選擇測試、如何從合併輸出建立結果樹，以及停止時需要處理的情況。試驗尚未接入工作台。

## IDE 操作依據

只讀本機安裝檔。四款 IDE 均為 2026.3.2，GoLand、IntelliJ IDEA Ultimate、PyCharm、DataGrip 的組建號分別為 263.9005.82、263.9005.84、263.9005.85、263.9005.88。各自的 `intellij.platform.resources.jar` 內 `keymaps/$default.xml` 有下列共同按鍵。不代表動作在每款產品的所有情境都可用。沒有讀取個人設定或啟動 IDE。

| 動作 | 預設按鍵 |
| --- | --- |
| RunClass | Ctrl+Shift+F10 |
| Run | Shift+F10 |
| Rerun | Ctrl+F5 |
| RerunTests | Alt+Shift+R |
| Stop | Ctrl+F2 |
| ActivateRunToolWindow | Alt+4 |
| PreviousOccurence、NextOccurence | Ctrl+Alt+↑、Ctrl+Alt+↓ |
| EditSource | F4 |

GoLand 的 `intellij.platform.execution.impl.actions.xml` 登記 RerunTests。測試外掛另登記 RerunFailedTests，英文動作名稱為 Rerun Failed Tests。上述預設鍵表中沒有這個識別子的直接綁定。

### 選擇測試

以 JDK 21 的 `javap` 查閱 GoLand 的 `intellij.go.impl.jar`。以下只說明可由安裝檔確認的路徑。

- `GoTestRunConfigurationProducerBase.setupConfigurationFromContext` 嘗試找出所在的測試函式。找到且框架支援時，可設置函式篩選條件。另有辨認表格測試和內層子測試的路徑。一般函式在可取得匯入路徑時可以套件為目標。工作目錄可設為檔案的父目錄。
- 在一般檔案情境，`hasSupportedFunctions` 檢查選取的檔案是否有框架支援的函式或方法，通過才建立檔案組態。無支援函式時，這條路徑不產生組態。尚未確認 IDE 最終顯示的選單或提示。
- `GoTestRunningState.getRunFilterParameter` 在檔案組態沒有指定樣式時另行計算。`buildFilterPatternForFiles` 列舉測試檔案的函式，選出測試或範例，組合名稱篩選條件。單一檔案若能取得匯入路徑，工具參數可使用該路徑。
- `GoTestRunConfiguration.suggestedName` 在套件組態有測試名稱時使用 `{0} in {1}`，例如 `TestBasic in example.org/sample`。檔案組態沒有測試名稱時，`GotestFramework.getFileConfigurationName` 原樣傳回檔名。這是組態的建議名稱，尚未核對最終分頁文字。
- `GoTestRunningState` 有建置測試執行檔、使用 `test2json` 和指定 `-json` 的路徑。這個類別的反組譯文字未見 `-count=1` 常值。不能據此推論 IDE 實際使用的完整命令列或快取策略。

### 結果樹

下列依據來自 GoLand 的 `intellij.platform.testRunner.jar`、`intellij.platform.smRunner.jar` 與 Go 測試外掛。

- `TestResultsPanel` 用分隔窗格排列結果和主控台。第一區的工具列在樹上方，第二區的狀態列在主控台上方。工具列可以合併動作。`ToolbarPanel` 提供顯示已通過、顯示已略過及透過 `FailedTestsNavigator` 巡覽失敗項目的控制。`GoTestConsoleProperties` 會取得 RerunFailedTests 動作。
- `TestConsoleProperties` 的初始值為隱藏已通過、顯示已略過、追蹤執行中項目、不自動跳到原始碼、不自動選取首個失敗。`SMTestRunnerResultsForm` 在追蹤開啟時會考慮先前選取的項目及篩選狀態。結束時若沒有保留選取，可選回根節點。`SMTRunnerUIActionsHandler` 是否選取首個失敗受設定控制。
- `ToolbarPanel` 將前後巡覽按鈕交給 `FailedTestsNavigator`。`FailedTestInfo` 使用 `Filter.DEFECTIVE_LEAF`。兩個巡覽方向都先呼叫 `selectAndNotify`，再以 `TestsUIUtil.getOpenFileDescriptor` 的結果建立 `OccurenceInfo`。`intellij.platform.ide.impl.jar` 的 `OccurenceNavigatorActionBase.actionPerformed` 在目標可導覽時呼叫 `navigate(true)`。這是主動巡覽，與一般追蹤時是否開啟原始碼分開。
- `TestTreeView` 安裝 Enter 和雙擊開啟來源的處理器。`TestRunnerBundle.properties` 包含失敗、通過、略過及未開始的摘要文字。實際根節點標題、狀態圖示、焦點、失敗巡覽鍵是否被其他情境攔截，以及停止、重跑、只重跑失敗等按鈕位置仍須並排驗收。

## 試驗方式

在暫存目錄建立含中文與空白的獨立模組 `example.org/sample`，只用標準庫。核對執行器符合 `native/runner.sha256`。以一般管線送入啟動封包，直接執行指定的 `go.exe`，讀取合併輸出並另查執行器的結束碼。工具、使用者目錄、Go 快取及暫存位置均明確指定。設定 `GOROOT` 為指定的 Go 1.27.3 目錄。使用 `GO111MODULE=on`、`GOOS=windows`、`GOARCH=amd64`、`GOENV=off`、`GOWORK=off`、`GOTOOLCHAIN=local`、`GOPROXY=off`、`GONOPROXY=none`、`GOSUMDB=off`、`GOVCS=*:off` 和 `GOFLAGS=-buildvcs=false`。沒有網路隔離或沙箱。

以下命令在套件目錄執行。樣本的 `TestKids` 以 `t.Run` 建立「比 對/甲+[1]」、「比 對/乙」與兩個「同名」。另一檔案的 `TestBasicMore` 若執行就會失敗。

```powershell
go test -json -count=1 -run '^TestBasic$|^TestKids$' .
go test -json -count=1 -run '^TestKids$/^比_對$/^甲\+\[1\]$' .
```

- 第一條只執行指定的兩個頂層測試及其子測試。第二條有父測試和指定子測試的 `run` 事件，沒有同層其他項目。名稱的空白變成底線，兩個同名分別為「同名」和「同名#01」。單次 `t.Run` 名稱內的斜線不一定對應實際父節點。記錄中沒有 `TestKids/比_對` 的 `run`。
- 對 `TestBasic` 連跑兩次，不加 `-count=1` 時第二次仍有單項事件，但套件輸出含 `(cached)`。加上此參數後，兩次均未見快取提示。另設 `GODEBUG=gocachetest=1` 可讀到停用快取的原因。
- `TestLong` 將 `漢😀` 重複 20,000 次後一次寫出，接著在標準錯誤寫入「不換行」，均不加換行。排除 `OutputType` 為 `frame` 的框架訊息後，該測試的 137 個輸出片段依序串接與原文相符。不得在每個片段後自行加換行。

## 結束判斷

下表略去一般輸出。套件事件沒有 `Test`，個別測試以完整名稱區分。結束碼指 `go test` 的結束碼。

| 案例 | 觀察結果 | 結束碼 |
| --- | --- | ---: |
| 兩個平行子測試，一個錯誤 | 先各有 run 和 pause，再各有 cont。一個 pass、另一個 fail，父測試與套件也 fail | 1 |
| 只選略過的子測試 | 子測試 skip，父測試和套件 pass | 0 |
| 沒有名稱符合 | 套件 start、pass，輸出含 no tests to run，沒有單項 run | 0 |
| 測試 panic | 單項及套件都 fail | 1 |
| 測試呼叫 `os.Exit(7)` | 有 run，只有套件 fail，沒有單項結束事件 | 1 |
| 測試等候五秒，指定 `-timeout=2s` | 有 run 和逾時文字，只有套件 fail | 1 |
| 測試檔呼叫未定義的函式 | 兩筆 build-output、build-fail、套件 start、output、fail。末筆 FailedBuild 對應前面的 ImportPath | 1 |
| 無效的 go.mod | 只有兩行純文字，無 JSON | 1 |

測試的失敗訊息可帶 `OutputType=error`。套件結束狀態、未完成的個別測試與執行器結束原因須分開判斷。零筆符合不能顯示成測試通過。

## 合併輸出與停止

- 開啟快取診斷時，合併管線中兩行非 JSON 訊息分別出現在套件 start 之前及 start 和單項 run 之間。使用 `-x` 執行長輸出案例的 228 行都能解析，套件 pass 後仍有 build-output。這些樣本未發現兩個來源切斷同一行 JSON，無法保證任意程式都不會發生。解析失敗時須保留可讀診斷，不能據此製造成功事件。
- `TestStop` 寫入自己的程序編號、父程序編號、工作目錄及執行檔路徑後等待 30 秒。核對執行器、Go 工具及測試程序的建立時間、命令列和父子關係。工作目錄分別依執行器的啟動設定、Go 工具的啟動封包與測試程序的回報核對。只停止該執行器。800 毫秒後查不到這三個程序。輸出僅有套件 start、單項 run 與一筆 output，沒有正常結束回報。專用暫存目錄仍有測試執行檔。停止與清理須分開處理。
