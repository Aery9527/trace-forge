# 純 Java 執行設定

- `parts`:
- `depends`:
- `tags`:

## 職責與邊界

[Java 執行設定](traceforge-run-java.el)為純 Java 來源檔準備編譯及執行資料。呼叫端只在使用者手動要求且專案受信任時使用，儲存後重新取得設定。建立設定不啟動程序、不查詢語言服務、不讀取 IDE 設定。執行沒有沙箱。

```mermaid
flowchart TD
    File[專案及 Java 來源檔] --> Type[排除建置工具與模組專案]
    Type --> Package[核對套件與來源根目錄]
    Package --> JDK[選擇本機 JDK]
    JDK --> Output[建立本次專用的空目錄]
    Output --> Config[回傳編譯與執行設定]
    Config -->|使用完畢| Cleanup[清理類別檔與空目錄]
```

## 介面與資料

`traceforge-run-java-configuration` 接受工作台根目錄和來源檔的本機完整路徑，回傳屬性清單。無法建立時以 `user-error` 指出原因。

- `:name` 為去掉副檔名的檔名。例如 `src/example/Main.java` 宣告 `package example;`，名稱為 `Main`，來源根目錄為 `src`，主類別為 `example.Main`。未宣告套件時來源根目錄為檔案所在目錄。
- `:before` 以來源根目錄為工作目錄，執行 `javac -J-Dstdout.encoding=UTF-8 -J-Dstderr.encoding=UTF-8 -encoding UTF-8 -proc:none -implicit:class -d <產物目錄> -classpath <產物目錄> -sourcepath . <相對檔名>`。只編譯該檔與編譯器所需的相依來源，不執行註解處理器。此階段以 `:unset-environment` 移除 `CLASSPATH`、`JAVA_TOOL_OPTIONS`、`_JAVA_OPTIONS`、`JDK_JAVAC_OPTIONS`、`JDK_JAVA_OPTIONS`。
- `:program`、`:directory`、`:arguments` 指定以工作台根目錄執行 `java -Dfile.encoding=UTF-8 -Dstdin.encoding=UTF-8 -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8 -cp <產物目錄> <主類別>`。保留使用者的 Java 環境選項，會影響執行並可能顯示 `Picked up` 訊息。交由 Java 判斷主類別及主方法能否執行。
- `:cleanup` 是無參數函式。每次取得設定後，呼叫端在不再使用時呼叫，包含未啟動、編譯失敗與中途停止。重複呼叫不影響其他執行。

### 共用的 Java 主類別與命令列

- `traceforge-run-java-main` 接受有無結尾斜線的工作台根和來源檔完整路徑，依下節規則核對檔名、讀取套件並核對目錄。回傳 `:name`（不含副檔名）、`:class`（完整主類別名）和 `:source`（帶結尾斜線的來源根）。與 Maven 執行路徑比對前，呼叫端須先統一結尾斜線。此入口不排除建置專案，不選 JDK、不建立產物目錄。讀取失敗以 `user-error` 回報。
- `traceforge-run-java-check-encoding` 接受文字和欄位名稱，確認可用系統字碼頁無損往返，失敗時指出欄位。`traceforge-run-java-command` 接受已確認的類別路徑和完整主類別名，回傳含上述四個編碼選項、`-cp`、類別路徑與主類別的新引數清單。只組合引數，不改寫或驗證路徑。

## 來源檔與工具

- 只處理工作台內現有的小寫 `.java` 檔案，排除 `package-info.java` 和 `module-info.java`。純 Java 設定入口另從檔案所在目錄往上查到工作台根，遇到 `pom.xml`、`build.gradle`、`build.gradle.kts`、`settings.gradle`、`settings.gradle.kts`、`.project`、`.classpath`、`.factorypath` 或 `module-info.java` 就拒絕。
- 優先讀取已開啟文件的開頭，即使有修改或縮小編輯範圍。磁碟讀取 UTF-8 前 64 KiB，編輯中的文件讀取前 65,536 個字元。略過開頭的空白和註解，接受一般的套件宣告。套件各段與目錄名稱須完全相符，不可超出工作台。名稱只接受英文字母、數字、底線、錢號及其他字母，首字不可為數字。不完整解析 Unicode 跳脫、註解穿插的套件宣告或其他 Java 語法。
- JDK 先取 `TRACEFORGE_JAVA_HOME`，明確指定無效時停止。未指定或空白才查 `JAVA_HOME`，兩者接受 21 以上。系統設定不合格再由 `%USERPROFILE%\.jdks` 第一層選最高版本的 JDK 21，同版取目錄名稱排序較前者。要求 `release` 中的 `JAVA_VERSION` 為以點分隔的十進位整數，並有 `bin/java.exe`、`bin/javac.exe` 和 `lib/modules`。不搜尋 PATH。
- 路徑以正規化後的本機磁碟機路徑比對，工作台範圍不分大小寫。JDK 須在工作台外，工具及產物目錄不可含分號。不提供工作區安全檢查的完整轉向與短檔名防護。相對檔名、主類別名與暫存目錄須可用 Windows 系統字碼頁無損往返。專案路徑只作為工作目錄，不受這項檢查限制。

## 暫存產物

- 每個工作階段建立專用目錄，每份設定建立獨立的空子目錄。只處理該次目錄下的 `.class` 檔與空目錄。其他檔案和所在目錄保留。清理每層時先嘗試非遞迴移除，只有明確回報 `Directory not empty` 才進入。接合點能直接移除時不碰目標。清理假設工作階段目錄在使用期間未被其他程序替換，不防範以相同使用者權限刻意改動該目錄的程式。
- 遭占用等無法清理的產物於下次取得設定及離開工作台時重試。退出清理在停止程序之後，額外等待不超過半秒。中途停止、權限不足或系統錯誤訊息不同時可能留下檔案。

## 標準輸入驗證

[JDK 25 的 IO.readln](https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/lang/IO.html) 使用 [stdin.encoding](https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/lang/System.html#stdin.encoding) 解碼。2026-12-25 以本機 IDEA 隨附的 JetBrains Runtime 25.0.5.1 在隔離目錄透過管線輸入 UTF-8 的 `中文😀`，未指定時 `stdin.encoding` 為 MS950，讀回亂碼。只在主程式補上 `-Dstdin.encoding=UTF-8` 後，讀回內容與輸入相同。

## 與 IDEA 的差異

本機 IDEA 2026.3.2 的 AbstractApplicationConfigurationProducer 依程式碼情境查找主方法，ApplicationCommandLineState 可依模組建立類別路徑。ProgramParametersUtil.getWorkingDirectoryByModule 優先使用子專案路徑，否則取專案根。JdkCommandLineSetup.appendEncoding 依既有選項、字元集與 JDK 版本設定編碼。這裡統一使用 UTF-8 與單一來源根，僅執行與檔名相同的頂層類別，不讀取模組及外部函式庫設定、不複製資源。只透過反射載入的類別可能未編譯。未與 IDEA 實機逐項比對。
