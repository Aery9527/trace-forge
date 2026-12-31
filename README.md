# TraceForge

**以 Windows 原生 GNU Emacs GUI 取代 IntelliJ IDEA、GoLand、PyCharm 與 DataGrip**

- **首要驗收條件是 UI 操作完全一致。** 從開啟專案、補全程式碼、執行測試到查詢資料庫，都要比對鍵盤、滑鼠、焦點、選取、彈窗、畫面配置及結果。
- [產品與版本基準](docs/bd-forest-ide.md#產品與版本基準) 分開列出各產品的介面主題、編輯器配色及鍵位。
- **開發中，尚未可取代原 IDE。** 下文描述目標。可用範圍和未驗證項目見 [Roadmap](#roadmap)。
- AI agent 的實作規則見 [LORE_ch.md](LORE_ch.md)（英文版 [LORE.md](LORE.md)）。

<a id="quick-navigation"></a>

## Table of Contents

- [專案定位](#專案定位)
- [執行平台](#執行平台)
- [系統架構](#系統架構)
- [多語言 Symbol Navigation](#多語言-symbol-navigation)
- [Java 注意事項](#java-注意事項)
- [Repository 瀏覽與搜尋](#repository-瀏覽與搜尋)
- [Git 整合](#git-整合)
- [Markdown 與 Mermaid 預覽](#markdown-與-mermaid-預覽)
- [Windows GUI 操作](#windows-gui-操作)
- [依賴](#依賴)
- [安裝與啟動](#安裝與啟動)
  - [Run 工具窗與 Python 檔案](#run-工具窗與-python-檔案)
  - [執行 Python unittest](#執行-python-unittest)
  - [執行 Go 套件](#執行-go-套件)
  - [執行 Go 測試](#執行-go-測試)
  - [執行 Java 檔案](#執行-java-檔案)
- [目錄結構](#目錄結構)
- [診斷](#診斷)
- [安全與相容性](#安全與相容性)
- [Roadmap](#roadmap)
- [驗收標準](#驗收標準)

## 專案定位

### 開發與閱讀

1. 快速瀏覽本機 Git Repository。
2. 支援多種程式語言的原始碼閱讀。
3. 自動識別程式語言並連接對應的 Language Server。
4. 支援 Definition、References、Implementation 等 Symbol Navigation。
5. 提供快速的 Repository 全文搜尋。
6. 檢視 Git Commit、Diff、Blame 與檔案歷史。
7. 顯示渲染後的 Markdown 文件。
8. 支援 Markdown 中的 Mermaid Diagram。
9. 提供 Windows 原生 GUI 操作體驗。
10. 讓所有設定可透過 Git 管理、備份與還原。

### IDE 工作流程

- 使用 Project、編輯分頁、搜尋、Run、Debug、Terminal、Git 和 Database 等工具視窗。依產品還原位置、收合、焦點轉移及鍵盤操作。
- 支援 Java、Go、Python 的專案匯入、SDK、依賴、補全、診斷、重構、建置、測試、執行及偵錯，包含對應的框架與部署操作。
- 在 Database Explorer 管理資料來源，查看結構、編輯 SQL、執行選取範圍、篩選與編輯結果、提交或回滾交易。
- 在 Settings 搜尋設定、管理鍵位、選擇介面主題、編輯器色彩與字型。可預覽、套用、取消及還原預設。
- 可在 Emacs 內安裝、啟停及診斷本機擴充套件。外掛能註冊動作、選單、設定與工具視窗。不提供 Plugin Marketplace。

[Back to top](#quick-navigation)

---

## 執行平台

### 支援環境

| 項目 | 規格 |
| --- | --- |
| 作業系統 | Windows 11 x64 |
| 主程式 | GNU Emacs GUI |
| Emacs 版本 | 30 以上正式版本 |
| 設定語言 | Emacs Lisp |
| 啟動腳本 | PowerShell 7.6 以上 |
| Git | Git for Windows |
| 搜尋工具 | ripgrep |
| Markdown | Pandoc |
| 預覽瀏覽器 | Microsoft Edge / Chrome |
| Language Protocol | LSP |

### 平台限制

- 必須使用 Windows 原生 GNU Emacs GUI。
- 首版不支援：WSL / WSL2、Linux、macOS、Terminal-only Emacs、Docker-based Emacs。
- 嚴禁以 WSL 作為核心功能的替代實作。

[Back to top](#quick-navigation)

---

## 系統架構

完整的[工作台組合設計](docs/bd-forest-ide.md)涵蓋各開發流程。下圖只列出程式碼閱讀和文件預覽的規劃元件。

```mermaid
flowchart TD
    TraceForge["TraceForge on GNU Emacs GUI"]

    subgraph RepoMgmt["Repository Management"]
        ProjectEl["project.el"]
        Vertico["Vertico + Consult"]
    end

    subgraph Navigation["Code Navigation"]
        ModeDetect["Major Mode Detection"]
        Eglot["Eglot LSP Client"]
        Xref["xref + Imenu"]
    end

    subgraph Servers["Language Servers"]
        Gopls["gopls"]
        Jdtls["jdtls"]
        Pyright["basedpyright"]
    end

    subgraph Search["Repository Search"]
        Ripgrep["ripgrep"]
        Orderless["Consult + Orderless"]
    end

    subgraph Docs["Documentation"]
        MarkdownMode["markdown-mode"]
        Pandoc["Pandoc HTML"]
        MermaidJs["Mermaid.js"]
        Ondine["Ondine"]
    end

    TraceForge --> RepoMgmt
    TraceForge --> Navigation
    TraceForge --> Search
    TraceForge -->|"Git"| Magit["Magit"]
    TraceForge --> Docs
    ModeDetect -->|"select server"| Eglot
    Eglot -->|"LSP"| Servers
    Eglot -->|"results"| Xref
    MarkdownMode -->|"render"| Pandoc
    Pandoc -->|"diagrams"| MermaidJs
    Pandoc -.->|"optional backend"| Ondine

    classDef optional stroke:#a37000,stroke-width:2px,stroke-dasharray:4 2
    class Ondine optional
```

- 虛線框為可選元件（Ondine，首版不依賴）。

[Back to top](#quick-navigation)

---

## 多語言 Symbol Navigation

這是 TraceForge 最重要的功能之一。

### 設計理念

- 採用 **Language-Agnostic Navigation** 架構：使用者不需要手動指定目前操作的是 Go、Java 或 Python。
- 系統依目前檔案的 Emacs Major Mode，判斷應使用的 Language Server。
- 無論開啟哪種語言，都使用相同的導航操作：Go to Definition、Find References、Find Implementations、Jump Back。

### Language Server 啟動流程

目前會對已信任專案中的 Go、Python 與 Java 來源檔自動連線。未信任或尚未決定時仍可閱讀及編輯，不自動連線。下圖是各語言的設計目標。

```mermaid
flowchart TD
    OpenFile["Open source file"] -->|"detect"| MajorMode["Major mode identified"]
    MajorMode --> Trust{"Trusted and auto-start enabled?"}
    Trust -->|"no"| Read["Read without auto-start"]
    Trust -->|"yes"| HasServer{"Matching language server installed?"}
    HasServer -->|"no"| Hint["Show install hint, file stays readable"]
    HasServer -->|"yes"| Start["Start on demand"]
    Start --> Session{"Same project and language session exists?"}
    Session -->|"yes"| Reuse["Reuse LSP session"]
    Session -->|"no"| NewSession["Start new LSP session"]
    Reuse --> Xref["Navigate via xref"]
    NewSession --> Xref
    NewSession -.->|"server fails"| Isolated["Other languages and plain reading unaffected"]
```

1. 使用者開啟 Source File，Emacs 識別 Major Mode。
2. 先檢查專案是否已信任及是否開啟自動啟動。
3. 兩項條件都符合才檢查是否有對應的語言服務，並按需連線。
4. 同一 Project、相同語言模式的 Buffer 儘量共用 LSP Session；不同程式語言使用各自的 Session。
5. Language Server 異常時，不影響其他語言與一般檔案閱讀。

`traceforge-lsp-auto-start` 預設為 `t`，可在啟用 `traceforge-lsp-mode` 前設為 `nil`。從 PowerShell 啟動時可加 `-NoLsp` 略過本次自動連線。

- 自動啟動不會在 Emacs 啟動時立即載入所有 Language Server。

### 支援語言

工作台已接入以下語言。Java 目前支援[純原始碼專案](#使用-java-語言服務)。

| 語言 | 檔案類型 | Language Server |
| --- | --- | --- |
| Go | `.go` | gopls |
| Java | `.java` | Eclipse JDT LS |
| Python | `.py`、`.pyi` | basedpyright |

- 未來可擴充：TypeScript / JavaScript、Rust、C / C++、C#、Kotlin。
- 新增語言時，原則上只需增加對應的 Major Mode 與 Language Server 設定。

### Eglot 與相關元件

以 Eglot 作為唯一 LSP Client，首版不同時引入 `lsp-mode`。

| 元件 | 職責 |
| --- | --- |
| `eglot` | LSP Session Management |
| `xref` | Definition / References |
| `imenu` | Document Symbols |
| `eldoc` | Symbol Documentation |
| `flymake` | Diagnostics |

### 多語言 Repository

- 同一個 Repository 可以包含多種程式語言，例如 `gateway/main.go` 使用 gopls、`backend/.../UserService.java` 使用 jdtls、`scripts/deploy.py` 使用 basedpyright。
- 不同 Language Server 可在相同的 Emacs GUI Session 內共存。

### Workspace Root

LSP Workspace Root 不一定等於 Git Repository Root。在 Monorepo 中，TraceForge 優先尊重 Language Server 自身與 Emacs Project API 的 Workspace Detection，避免大型 Monorepo 被重複索引。各語言常見的 Project Metadata：

| 語言 | 常見 Project Marker |
| --- | --- |
| Go | `go.mod`，目前遇到 `go.work` 停止自動連線 |
| Java | 純 Java 使用工作台根。根目錄有 `pom.xml` 時需確認[離線載入 Maven 專案](#離線載入-maven-專案)。根目錄有 `settings.gradle` 或 `settings.gradle.kts` 時需確認[離線載入 Gradle 專案](#離線載入-gradle-專案)。不支援 Eclipse 專案 |
| Python | `pyrightconfig.json` / `pyproject.toml`，找不到時用工作台根 |

### 導航功能

首版必須支援：

| 功能 | 說明 |
| --- | --- |
| Go to Definition | 跳轉 Symbol 定義 |
| Find References | 尋找所有引用 |
| Find Implementations | 尋找介面實作 |
| Document Symbols | 搜尋目前檔案 Symbol |
| Workspace Symbols | 搜尋 Project Symbol |
| Jump Back | 返回原本位置 |
| Hover Information | 顯示 Symbol 資訊 |
| LSP Status | 顯示目前連線狀態 |

- 部分功能取決於 Language Server 是否支援；不支援時會顯示提示，不會讓整個導航功能失敗。

### 跨語言限制

- 標準 LSP 不保證支援跨語言呼叫追蹤。例如不能假設 `gopls` 可以直接找到 Go HTTP Client 呼叫的 Java REST Controller。
- 跨語言 Call Graph、API Relationship 與 Distributed Service Trace 屬於未來功能，不納入首版。

[Back to top](#quick-navigation)

---

## Java 注意事項

工作台使用 [Eclipse JDT LS](#安裝-java-語言服務) 提供 Java 的補全、診斷和導覽。

- 另備 JDK 21 以上供 JDT LS 1.61.0 使用。
- 工作台用 Emacs Lisp 組合 `java.exe`、啟動 jar 和 Windows 共用設定的完整路徑，無須 `jdtls.exe`。
- [Maven 離線匯入](#離線載入-maven-專案)已用兩個子模組驗證載入、更新相依、跨模組查詢和[主類別執行](#maven-主類別)。[Gradle 離線匯入](#離線載入-gradle-專案)與[主類別執行](#gradle-主類別)限 JDK 21、Gradle 8.5 和已開啟的 Java 來源檔。Lombok 支援待實作。
- [服務快取](#java-快取與重連)依工作區和 JDK 位置區分。Maven 另依儲存庫與鏡像識別區分，Gradle 另依分發目錄、相依快取和根檔名區分。同一快取一次只供一個 TraceForge 使用。

[Back to top](#quick-navigation)

---

## Repository 瀏覽與搜尋

### 瀏覽

採用 Emacs 內建的 `project.el`，可使用 Consult 提供互動式檔案選擇：

- 開啟本機 Repository。
- 搜尋 Project File。
- 最近使用的 Repository。
- 快速切換 Buffer。
- 分割視窗閱讀程式碼。
- 在多個 Repository 間切換。
- 支援 Windows 路徑與繁體中文路徑。

Project 工具視窗須提供可展開的檔案樹、選取同步、鍵盤導覽與右鍵操作。

### 搜尋

目前以 ripgrep 列舉檔案，再用 Emacs 內建補全篩選。Find in Files 也使用 ripgrep 搜尋磁碟內容。後續可搭配 Consult、Vertico、Orderless、Marginalia 等成熟套件。

- Current Buffer Search。
- Repository-wide Text Search。
- File Name Search。
- Symbol Search。
- 搜尋結果跳轉。
- 遵循 `.gitignore`。
- 支援搜尋結果即時篩選。

[Back to top](#quick-navigation)

---

## Git 整合

### 查看工作樹變更

1. 安裝 [Git for Windows](https://gitforwindows.org/) 和[本機程式執行器](#安裝本機程式執行器)。已驗證 Git 2.56.0.windows.4。預設使用 `%ProgramFiles%\Git\cmd\git.exe`。安裝在其他位置時，啟動前將 `TRACEFORGE_GIT` 設為專案外可信任的本機執行檔完整路徑。
2. 以含 `.git` 的工作樹根目錄開啟專案。只有在信任專案且專案內沒有安全預覽目錄時才能查詢。查詢可能執行儲存庫設定的內容過濾器。
3. 按 Alt+0 或點左側 Commit 開啟變更清單。焦點在清單或訊息欄時，再按 Alt+0 可收合。Changes 列出已追蹤檔案的變更與衝突，Unversioned Files 列出未追蹤檔案。將滑鼠停在檔案上可看暫存區和工作樹狀態。清單反映磁碟內容，未儲存的編輯不會列入。標頭顯示上次查詢時的分支名稱，若 HEAD 分離則顯示版本前八碼。滑鼠停留可看完整資訊。
4. 用上下鍵選取檔案，左右鍵展開或收合分組，按 F4 開啟來源。Esc 回到編輯區。清單只在首次開啟時自動查詢，之後在變更清單按 Ctrl+F5 重新整理。重新整理時若分支或 HEAD 改變，標頭會提示變更並保留草稿。編輯區的 Ctrl+F5 仍是重跑。可在 Settings 的 Keymap 修改 `CheckinProject`、`ActivateCommitToolWindow` 與 `Refresh`。
5. 按空白鍵或點核取方塊切換勾選。分組可一次勾選所有可用檔案，再按一次清空。收合時也能操作。重新整理會保留相同路徑、原名及變更種類的勾選。從修改變成刪除時會取消勾選。

6. 在清單按 Tab 進入下方的[提交訊息欄](lisp/sd-leaf-git-message.md)，按 Shift+Tab 回到清單。也可按 Ctrl+K 直接開啟 Commit 並全選草稿。此時輸入會取代全文，按 Ctrl+Z 可復原。若視窗太矮或訊息欄載入失敗，會只顯示清單。

訊息欄支援多行輸入，Ctrl+D 複製行或選取內容，Esc 回到編輯區。安全預覽中也可寫草稿。收合、重新整理和切換工具都會保留草稿。Ctrl+S 會儲存已修改的檔案，不會儲存草稿。

停用 Git 模式、停止工作台或正常關閉最後一個主視窗時，會自動保存有變動的草稿。重開同一專案的 Commit 即可繼續編輯。每個專案只有一份草稿，以純文字存放在 `%LOCALAPPDATA%\TraceForge\commit-drafts\`，安全預覽也會保存。清空已還原的訊息並正常關閉可刪除舊稿。若保存失敗，會保留編輯內容並阻止關閉。請修正問題後重試，或先複製到別處再清空。

如果無法讀取舊稿，TraceForge 會阻止新稿覆蓋它。此時清空訊息可關閉，舊檔仍會保留。用 `write-file` 另存後，該文件由 Emacs 管理。下次開啟 Commit 會還原上次保存的草稿。

同一專案開多個工作階段時，最後一次成功保存的修改會覆蓋前一份。只關閉其中一個主視窗而未結束該 Emacs 行程、異常結束或強制執行 `kill-emacs` 都不會觸發退出前保存。

若其他全域動作已占用 Ctrl+K，或其他動作用它作為連續鍵的第一鍵，Commit… 會讓出這個預設鍵。可改用 Alt+0 或 Find Action。對方解除快捷鍵後，預設鍵會恢復。自行改過 Commit… 鍵位時，以個人設定為準。Git 工具窗的 Alt+9 也遵循這項規則。沒有可用的預設鍵時，可從 Find Action 搜尋 `Show Git Log`。

若升級後提示 Alt+0 與舊方案中的全域動作衝突，本次啟動使用預設設定，原設定檔會保留。請先在原檔調整衝突的鍵位，再重新啟動。

### 瀏覽分支

1. 在受信任的工作樹根目錄按 Ctrl+Shift+反引號，或按 Ctrl+Shift+A 搜尋 `Branches`，選取 **Branches…**。
2. [分支彈窗](lisp/sd-leaf-git-branches.md) 分成 Local Branches 和 Remote Branches。目前分支排在最上方並打勾。清單只讀取本機資料，不會向遠端更新。
3. 輸入部分名稱即可篩選，不分大小寫。例如 `FIX/修正` 能找到 `origin/fix/修正`。用上下鍵、滾輪或滑鼠點擊選取。底部顯示完整引用名、短版本號和上游，過長時可將滑鼠停在詳細資料上查看。
4. 按 Enter 或雙擊分支，彈窗會關閉並在 **Log** 顯示該分支的提交歷史。工作樹仍在原來的分支。按 Esc 關閉並回到原窗格。

若 Commit 正在查詢或提交，彈窗會等候 Git 空閒。查詢被取代或失敗時，點「重新整理」或按 Ctrl+F5 重試，篩選文字會保留。

在 Settings 的 Keymap 可修改 `Git.Branches` 和 `Refresh`。若其他全域動作占用分支的預設鍵或把它當成連續鍵的第一鍵，Branches… 會讓出預設鍵，仍可從 Find Action 開啟。

### 查看提交歷史

1. 在受信任的工作樹根目錄按 Alt+9。Git 工具窗預設開啟 **Log**，從 HEAD 開始列出本機提交。按 Ctrl+Shift+A 搜尋 **Show Git Log** 可直接開啟這一頁。
2. 在[歷史清單](lisp/sd-leaf-git-log.md)點選一列，或用上下鍵移動。每頁最多 100 筆，捲到底部會接著載入。按 Ctrl+F5 重新整理。開啟過清單後，本機提交成功或加入、提交結果不明時也會更新，方便檢查提交紀錄。若清單隱藏，等下次顯示才更新。
3. 在右上查看這次提交的檔案變更，右下查看訊息、作者與完整版本號。右上每次顯示 200 筆，捲到底部會繼續顯示。合併提交只列出相對第一父版本的變更。若 Git 只回傳提交詳情，變更清單會顯示失敗原因。
4. 點變更標頭的 **Show Details** 切換右下詳情，或從 Find Action 執行同名動作。這項選擇會保留到停用 Git 或關閉工作台。空間不足時先省略詳情，再省略變更。放大後重新開啟 Log 會重試。三個窗格都能按 Ctrl+F5 重新整理歷史。
5. 點 **Output** 查看最近一次加入或提交的輸出，點 **Log** 回清單。Esc 回編輯區，Alt+9 聚焦已顯示的分頁，再按一次收合。點 Git 圖示可開啟或收合工具窗。
6. 重新開啟時會記住本次工作階段上次手動選的分頁。加入或提交期間，Alt+9 會優先顯示 Output，不改變記憶。已聚焦 Output 時再按一次仍會收合。

在右上選取檔案，按 Ctrl+D、雙擊檔案或從 Find Action 執行 **Show Diff**，即可比較這次提交前後的內容。左側是第一父版本，初始提交顯示空樹。右側是這次提交。即使本機同名檔案已刪除，仍能比較。兩側各限 1 MiB 的 UTF-8 文字，無法比較二進位檔、Git LFS 指標、符號連結及子模組。

按 F7 或 Shift+F7 在差異間移動，Ctrl+Shift+Tab 切換左右側，Alt+Shift+→ 或 Alt+Shift+← 切換檔案，Ctrl+F4 關閉預覽。收合 Git 工具窗後仍可換檔。改選提交後，舊預覽會保留，請在新提交的變更清單重新開啟比較。歷史預覽無法用 F4 跳到磁碟檔案。

從[分支彈窗](#瀏覽分支)開啟的歷史會保留所選分支。將滑鼠停在標頭的分支名稱可查看完整引用名。按 Ctrl+F5 會重新查詢該分支在本機的最新版本。點「顯示 HEAD」可回到目前工作樹的歷史。

在 Settings 的 Keymap 可修改 `ActivateVersionControlToolWindow`（Alt+9）、`Vcs.Show.Log`（無預設鍵）、`Vcs.Log.ShowDetailsAction`（無預設鍵）和 `Refresh`（Ctrl+F5）。

### 查看檔案歷史

1. 在編輯區開啟檔案，或在 Project 選取檔案。按 Ctrl+Shift+A，執行 **Show History**。這個動作沒有預設快捷鍵，可在 Settings 的 Keymap 自訂。
2. 在 Log 選取一筆提交。若能辨識對應的檔案，右上變更清單會把它排到第一列並選取。更名前的提交使用當時的名稱。其餘檔案仍按 Git 順序列出。在變更清單按 Ctrl+D 可比較該次變更。
3. 按 Ctrl+F5 從目前 HEAD 重新查詢此檔案。點「顯示 HEAD」回到整個工作樹的歷史。

限受信任專案內現存的檔案。已刪除的檔案無法從這個動作開啟。查詢依據是專案內的路徑與 Git 提交，不含未儲存的編輯。若只在檔案總管變更檔名大小寫，磁碟名稱與 Git 紀錄不一致時可能查不到歷史。依 Git 的 `--follow` 追溯更名，最多顯示最近 1,000 筆。合併、更名和淺層儲存庫都可能影響可見的紀錄。

### 加入未追蹤檔案

在 Commit 清單反白未追蹤檔案，按 Ctrl+Alt+A，或按右鍵選 Add to VCS。Windows 請使用左 Alt，右 Alt 可能被辨識為 AltGr。選 Unversioned Files 標題會加入整組，包含收合的檔案。只要其中一筆受限就不啟動。可在 Keymap 修改 `ChangesView.AddUnversioned`。預設鍵遇到全域、同情境或連續鍵前綴衝突時會讓出。

**加入前會儲存全部已修改的檔案，包括專案外的檔案。** 加入會更新 Git 暫存區，保留訊息草稿。單獨使用 Add to VCS 後，需重新勾選已加入的檔案才能提交。若 Git 把新檔與已勾選的刪除合併成更名，請重新核對並勾選。Git 過濾器可能執行程式。加入前會檢查專案內的路徑，無法阻止檢查後的檔案替換。

檢查期間可按 Cancel。開始加入後可按 Terminate… 並確認終止。失敗或終止時可能已寫入部分檔案，請檢查暫存區和索引鎖。結果不明時，下次加入或提交前會再次詢問。

### 提交勾選的變更

1. 在 [Commit 清單](lisp/sd-leaf-git.md)確認分支、勾選檔案，填寫提交訊息。勾選本身不修改暫存區。若看不到訊息欄，請放大視窗後重新開啟 Commit。
2. 在清單或訊息欄按 Ctrl+Enter，或點訊息欄下方的 Commit。這只會建立本機提交。Ctrl+Enter 是這兩個窗格的區域快捷鍵，若個人鍵位已占用，可改用按鈕。
3. 點 Show Output 直接查看最近一次加入或提交的輸出，也可按 Alt+9 開啟 [Git 工具窗](#查看提交歷史)並選 Output。訊息欄較窄時，Show Output 會顯示成 Git 圖示。

可以直接勾選 Unversioned Files 的新檔，也可以和 Changes 的變更一起提交。送出時會先把勾選的新檔加入暫存區。**失敗或取消後，已加入的檔案會留在暫存區。** 草稿會保留。若能確認加入後的檔案，面板會保留勾選，方便重試。若 Git 把新檔與未勾選的刪除合併成更名，提交會停止，請核對後重新勾選。

**送出會先儲存所有已修改的檔案，包括專案外的檔案。** 只提交勾選路徑的磁碟版本。若同一檔案只有部分暫存，磁碟內容會取代先前的暫存內容。未勾選檔案原有的暫存內容會保留。Git 掛鉤和內容過濾器仍可能執行程式或修改檔案。外部程式也可能在核對後變更分支或檔案。

檢查與試跑時可點 Cancel，正式加入或提交時可點 Terminate… 並確認終止，也可以點清單標頭的進度。儲存與重查期間不能直接取消。確認終止加入時，若新檔已加入且仍在重查，會等重查結束後停止後續提交。若已開始提交，會另問是否終止提交。**終止後請先檢查索引鎖，並依終止的操作檢查暫存區或提交紀錄。** 終止時 Git 可能已寫入。結果不明時，下次送出前會詢問是否已檢查，預選取消。確認成功才清除未改動的原草稿。

尚未提供 Push、Amend 或 IDE 的提交前檢查選項。互動式簽章未驗證。衝突、連結、子模組等項目也不能勾選。F4 無法保證辨識上層目錄的接合點。清單上限為 10,000 筆及 4 MiB，查詢限時 30 秒。清單查詢不顯示 Git 的非致命警告，權限不足時可能漏列檔案。詳見[查詢限制](lisp/sd-leaf-git-query.md#限制與失敗)。

### 比較 Git 變更

在 Commit 的檔案列按 Ctrl+D、Enter 或雙擊，開啟[左右差異](lisp/sd-leaf-git-diff.md)。左邊是列出清單時的 HEAD 版本，更名沿用原名，衝突使用索引第 2 階段（ours）。右邊是已儲存的磁碟檔案。未儲存編輯與一般暫存區內容不在比較內。重新整理清單會關閉預覽。

| 操作 | 預設鍵 |
| --- | --- |
| 下一處、上一處差異 | F7、Shift+F7 |
| 下一個、上一個檔案 | Alt+Shift+→、Alt+Shift+← |
| 切換左右側 | Ctrl+Shift+Tab |
| 開啟磁碟檔案的對應行 | F4 |
| 複製、全選目前一側 | Ctrl+C、Ctrl+A |
| 關閉預覽 | Ctrl+F4 |

可在 Settings 的 Keymap 以 Commit、Diff Viewer 分類調整比較動作。複製與全選沿用編輯區鍵位。複製選取範圍時會排除對齊用的空白列。水平捲動後行號可能隱藏。

兩側各限 UTF-8 文字 1 MiB、50,000 行，每行最多 32,768 字元。支援 BOM。二進位檔、Git LFS 指標、子模組及不支援的路徑只顯示狀態。需要比較不同文字時會在 TraceForge 資料目錄的 `cache/diff` 暫存兩側內容。異常結束或清理失敗可能留下原始碼副本。詳見[檔案比較限制](lisp/sd-leaf-git-query.md#檔案比較)。

### Git 功能規劃

目前的清單直接使用 Windows 原生 Git，不依賴 WSL、Git Bash 或 Magit。下表為整體目標，規劃以 Magit 延伸歷史追查功能。

| 功能 | 說明 |
| --- | --- |
| Status | 查看工作目錄變更 |
| Diff | 查看新增、刪除與修改 |
| Log | [查看本機提交歷史](#查看提交歷史) |
| Blame | 追蹤每行程式碼來源 |
| Branch | [唯讀瀏覽分支](#瀏覽分支) |
| Commit | 查看 Commit 詳細內容 |
| File History | 查看檔案變更歷史 |
| Revision Comparison | 比較不同版本 |

典型的追查流程：

```mermaid
flowchart LR
    Read["Read code"] -->|"spot suspicious logic"| Blame["Git Blame"]
    Blame -->|"find"| Commit["Commit"]
    Commit -->|"inspect"| Diff["Diff"]
    Diff -->|"understand"| Context["Change context"]
```

[Back to top](#quick-navigation)

---

## Markdown 與 Mermaid 預覽

### 支援內容

TraceForge 可閱讀 Repository 中的 Markdown 文件（例如 `README.md`、`docs/architecture.md`、`docs/adr/001.md`），支援 GitHub Flavored Markdown 常用內容：

- Headings、Paragraphs、Tables、Task Lists
- Code Blocks 與 Syntax Highlighting
- Links、Images
- Mermaid Diagrams

Markdown Preview 是閱讀功能，不是完整的 Markdown 編輯平台。

### 預覽管線

首版以 Pandoc 產生 HTML，再交給 Windows 預設瀏覽器（Edge / Chrome）渲染，不要求安裝特殊版本的 Emacs 或 WebKit。

```mermaid
flowchart LR
    Buffer["Markdown buffer"] -->|"convert"| Pandoc["Pandoc"]
    Pandoc -->|"mermaid fences"| Renderer{"traceforge-mermaid-engine"}
    Renderer -->|"mermaid, default"| MermaidJs["Mermaid.js renders in page"]
    Renderer -.->|"ondine, optional"| Ondine["Ondine compiles SVG"]
    MermaidJs --> Html["HTML preview with GitHub-style CSS"]
    Ondine -.-> Html
    Html -->|"open"| Browser["Default browser"]

    classDef optional stroke:#a37000,stroke-width:2px,stroke-dasharray:4 2
    class Ondine optional
```

### 預覽指令（規劃）

`M-x traceforge-markdown-preview`：

1. 讀取目前 Markdown Buffer。
2. 產生 HTML Preview。
3. 套用基本 GitHub-style CSS。
4. 處理相對連結與圖片路徑。
5. 處理 Mermaid Code Fence。
6. 透過 Windows 預設瀏覽器顯示。
7. 儲存 Markdown 後可刷新預覽。

- 首版不要求逐字即時同步。
- 應避免將 Repository 原始文件複製到公開伺服器。

### Emacs 內部預覽

Emacs 內部渲染是後續擴充方向，可研究 EWW、HTML-to-Text Rendering、預先編譯 Mermaid SVG 或其他 Windows GUI 相容的顯示方案。

- 必須明確區分兩種方式：在 Emacs Buffer 內顯示基本渲染內容，以及在瀏覽器顯示完整 HTML / CSS / JavaScript。
- 嚴禁假設 EWW 支援完整瀏覽器的 JavaScript Rendering。

### Mermaid

首版使用 Mermaid.js 將 Mermaid Code Fence 渲染為 SVG，必要支援：

- Flowchart。
- Sequence Diagram。
- 同一份文件中的多個 Diagram。
- 渲染錯誤提示。
- 離線使用已安裝的渲染資源。
- 固定依賴版本。

### Ondine（可選）

[Ondine](https://ondine.sh/)（[GitHub](https://github.com/wevm/ondine)）可將 Mermaid 語法編譯為 SVG，未來可作為可選的 Renderer Backend（規劃）：

```elisp
(setq traceforge-mermaid-engine 'mermaid) ; Mermaid.js
(setq traceforge-mermaid-engine 'ondine)  ; Ondine
```

- 首版不強制依賴 Ondine。
- 整合前應驗證其 Windows 可用性、Mermaid 語法相容性及所需 Runtime。

[Back to top](#quick-navigation)

---

## Windows GUI 操作

TraceForge 不應要求使用者熟悉大量 Emacs 指令才能完成基本操作，應提供：

- GUI 視窗。
- 滑鼠點擊與捲動。
- 檔案開啟。
- 搜尋與跳轉。
- 基本選單與狀態提示。
- 可調整字型大小。
- 行號與語法上色。
- UTF-8 / 繁體中文支援。
- 深色與淺色 Theme。

### 快捷鍵

依各產品的 Windows 預設鍵位套用個人覆寫。移除綁定、第二組按鍵、滑鼠組合及情境衝突都要保留。Settings → Keymap 須能搜尋動作、依按鍵反查、複製方案、改鍵和重設。

| 操作 | Windows 基準 | IDEA 與 GoLand 的 Windows copy |
| --- | --- | --- |
| Search Everywhere | 連按兩次 Shift | 同預設 |
| Go to Class | Ctrl+N | 同預設 |
| Go to File | Ctrl+Shift+N | 同預設 |
| Go to Symbol | Ctrl+Alt+Shift+N | 同預設 |
| Find Action | Ctrl+Shift+A | 同預設 |
| Recent Files | Ctrl+E | 同預設 |
| Settings | Ctrl+Alt+S | 同預設 |
| Project | Alt+1 | 同預設 |
| Save All | Ctrl+S | 同預設 |
| Go to Declaration or Usages | Ctrl+B 或 Ctrl+左鍵 | 同預設，GoLand 鍵位頁另列中鍵 |
| Show Usages | Ctrl+Alt+F7 | 同預設 |
| Rename… | Shift+F6 | 同預設 |
| Show Context Actions | Alt+Enter | 同預設 |
| Reformat Code | Ctrl+Alt+L | 同預設 |
| Optimize Imports | Ctrl+Alt+O | 同預設 |
| Go to Implementation(s) | Ctrl+Alt+B 或 Ctrl+Alt+左鍵 | 同預設 |
| Go to Type Declaration | Ctrl+Shift+B 或 Ctrl+Shift+左鍵 | 同預設 |
| Back / Forward | Ctrl+Alt+← / → 或側鍵 4 / 5 | 同預設 |
| Find Usages | Alt+F7 | 同預設 |
| Code Completion | Ctrl+Space | Alt+, |
| Smart Type Completion | Ctrl+Shift+Space | Alt+Shift+, |
| Run / Debug | Shift+F10 / Shift+F9 | 同預設 |

### 狀態顯示

GUI 應能顯示目前的 Project、語言、Major Mode、LSP 狀態與 Git Branch，可利用 Emacs Mode Line 顯示：

```text
Project: enterprise-system
Language: Java
Major Mode: java-mode
LSP: jdtls [Connected]
Git Branch: feature/auth
```

[Back to top](#quick-navigation)

---

## 依賴

### Emacs Packages

優先使用 Emacs 內建套件；非內建套件透過 `package.el` 與 `use-package` 管理。

| Package | 用途 |
| --- | --- |
| project.el | Project Management |
| eglot | LSP Client |
| xref | Symbol Navigation |
| imenu | Document Symbols |
| go-mode 1.6.0 | Go 編輯套件 |
| Company 1.3.1、Posframe 1.5.4 | Go、Python 與 Java 基本補全清單 |
| magit | Git |
| consult | 搜尋與導航 |
| vertico | Completion UI |
| orderless | Completion Matching |
| marginalia | Completion Metadata |
| markdown-mode | Markdown Support |

### Windows 外部依賴（含後續規劃）

| 工具 | 用途 | 必要性 |
| --- | --- | --- |
| GNU Emacs GUI | 主程式 | 必須 |
| PowerShell 7.6+ | 啟動器 | 必須 |
| Git for Windows | Git 操作 | 必須 |
| ripgrep | 專案檔案列舉與跨檔文字搜尋 | 兩種搜尋都需要，啟動不需要 |
| Pandoc | Markdown HTML Rendering | 文件預覽必要 |
| Node.js LTS | Mermaid.js / Preview 工具 | 文件預覽必要 |
| Go + gopls | Go Symbol Navigation | 按需 |
| JDK 21 以上、JDT LS 1.61.0 | Java 語言服務 | 按需 |
| basedpyright 1.40.3、Node.js 20.13.1 以上與 Python | Python 語言服務 | 按需 |

- Language Server 可以分別安裝；缺少某一個 Language Server（例如 jdtls）不會讓其他語言（例如 Go）的導航失效。

[Back to top](#quick-navigation)

---

## 安裝與啟動

### 目前可用的啟動方式

1. 在 Windows 11 x64 安裝 [PowerShell 7.6 以上](https://github.com/PowerShell/PowerShell/releases)。
2. 從 [GNU Emacs for Windows](https://ftp.gnu.org/gnu/emacs/windows/) 取得 30 以上正式版。將 31.1 解壓至 `%LOCALAPPDATA%\TraceForge\emacs-31.1`，確認其下有 `bin\emacs.exe`。其他版本可使用 `-EmacsHome` 指定安裝目錄，或將包含原生 `emacs.exe` 的目錄加入 PATH。
3. 在 TraceForge 儲存庫根目錄開啟 PowerShell 7。若要以 Git 取得專案，可先安裝 [Git for Windows](https://gitforwindows.org/)。

TraceForge 安裝目錄和 `LOCALAPPDATA` 路徑須能用 Windows 系統字碼頁表示。Emacs 安裝目錄超出字碼頁的情況尚未驗證，建議也遵循此限制。開啟的專案與檔案可包含字碼頁以外的字元。啟動 Go、Python 或 Java 語言服務時，工作區、工具與資料路徑，以及傳給工具的命令列參數都須能以系統字碼頁表示。不符合時仍可編輯，但不啟動語言服務。若專案路徑無法以系統字碼頁完整表示，列舉檔案時會嘗試 Windows 短路徑。短路徑也不可用時，Files 和 All 會提示原因並停止列舉，避免誤查其他目錄。此時仍可查動作和最近檔案。

直接開啟目前目錄，或同時開啟專案內的檔案。

```powershell
.\scripts\start.ps1
.\scripts\start.ps1 -Project . -File README.md
```

每次執行會開啟獨立的工作台視窗，預設為 Islands Dark 介面配色和 Darcula-Aery 編輯器配色。未指定檔案時聚焦 Project，指定檔案時聚焦編輯區。

TraceForge 目前停用 Emacs 內建版本控制後端，開檔時不會透過它自動查詢 Git 狀態。日後整合 Git 時會依專案信任狀態開放。這項設定不限制使用者自行啟用的外掛。

### 安裝連按 Shift 模組

適用於 Windows x64 官方 GNU Emacs 31.1。需要含 `include\emacs-module.h` 的安裝目錄與使用 msvcrt.dll 的 GCC 15.2.0。已驗證 [MinGW 發行版](https://nuwen.net/mingw.html) 的 Scoop gcc 15.2.0。若 GCC 安裝在其他位置，可用 `-Gcc` 指定可信任的 `gcc.exe` 完整路徑。`-EmacsHome` 可指定 Emacs 安裝目錄的完整路徑。

在 TraceForge 儲存庫根目錄執行下列命令。安裝器以本機原始碼建立模組，核對 SHA-256 後複製至 `%LOCALAPPDATA%\TraceForge\native\<摘要>\traceforge-shift.dll`。若編譯結果不符，請核對工具鏈與 Emacs 版本。已安裝的檔案內容不符時會保留原檔並停止。

```powershell
pwsh -NoProfile -File .\native\install-shift.ps1
```

安裝後重新啟動工作台即可。使用 `-NoPlugins` 時仍會載入。未安裝時只在 `*Messages*` 留下記錄，鍵位方案仍保留這個手勢。若要移除，先關閉所有已載入模組的 TraceForge 視窗，再刪除安裝器列出的 DLL。安裝器不變更個人 Emacs、PATH 或防毒設定。

[連按 Shift 模組](native/sd-leaf-shift.md) 只在本行程的工作台主視窗辨識手勢，不記錄按鍵內容。輸入法組字、原生選單、小緩衝區和未完成的連續快捷鍵期間不派送。版本 `757c4f5` [實測](native/sd-leaf-shift-perf.md)連按至開窗的 P95 約 58 毫秒，使用既有核心快取時，安裝後的啟動 P95 增加約 40 毫秒。

### 使用本機終端機

先安裝[本機終端連線程式](native/sd-leaf-conpty.md)與[畫面套件](scripts/sd-leaf-eat-install.md)。信任專案後，按 `Alt+F12` 或選 View → Tool Windows → Terminal，在專案根目錄開啟 Windows PowerShell 5.1。若要使用啟動器的 PowerShell 7，可在開啟終端前將 Lisp 變數 `traceforge-terminal-session-shell` 設為 `pwsh`。一般啟動會依 shell 設定載入個人設定與保存歷史。專案信任不提供沙箱，shell 可存取專案外的檔案。

- 目前同時提供一個終端。焦點在編輯區時，`Alt+F12` 會切回終端。在終端內按 `Alt+F12` 或 `Shift+Esc` 可收合並保留工作階段。可在 Settings 的 Keymap 修改 Terminal 快捷鍵。
- 選取文字後按 `Ctrl+C` 複製。未選取時，`Ctrl+C` 送出中斷。按 `Ctrl+V` 貼上。按 `Ctrl+F4` 關閉時，只要仍有連線就會要求確認。撤銷專案信任或退出工作台會直接結束連線。
- 切換配色後，程式再次指定基本色碼時才使用新色，舊文字保留原色。深色背景上的黑字等組合仍可能難以辨識。詳見[顯示與限制](lisp/sd-leaf-terminal-session.md#顯示與限制)。
- 注音輸入、實體鍵盤、個人 PowerShell 設定與四款 IDE 的實際畫面對照仍待驗收。

#### 安裝與測試

開發與測試需要支援 ConPTY 的 Windows x64、PowerShell 7.6 和 x86_64-w64-mingw32 GCC 15.2.0。使用與連按 Shift 模組相同的 Scoop GCC 發行版，可用 `-Gcc` 指定可信任的 `gcc.exe` 完整路徑。在儲存庫根目錄執行下列命令。第一行在暫存目錄測試安裝和連線，需要 Windows PowerShell 5.1 及 PowerShell 7。第二行才會安裝到專用目錄。

```powershell
pwsh -NoProfile -File .\tests\conpty.ps1
pwsh -NoProfile -File .\native\install-conpty.ps1
```

安裝器核對[發行摘要](native/conpty.sha256)，將程式放在 `%LOCALAPPDATA%\TraceForge\native\<摘要>\traceforge-conpty.exe`。若摘要不符，會保留既有檔案並停止。連線結束時會關閉 PowerShell 和虛擬主控台，獨立啟動且未附掛此主控台的程式可繼續執行。

畫面使用 [eat 0.9.4](https://codeberg.org/akib/emacs-eat)，採用 GNU GPL 第 3 版或後續版本。安裝專用的 GNU Emacs 31.1 後，在儲存庫根目錄執行下列命令。

```powershell
pwsh -NoProfile -File .\scripts\install-eat.ps1
```

安裝器從 [NonGNU ELPA](https://elpa.nongnu.org/nongnu/eat-0.9.4.tar) 下載固定版本，驗證 SHA-256 後交給 Emacs 安裝及編譯。目標為 `%LOCALAPPDATA%\TraceForge\packages\eat-0.9.4`。重跑時會離線檢查既有版本，若檢查失敗會停止，保留原檔。

兩項元件安裝完成後，可在 Windows 原生 Emacs 視窗測試[終端工作階段](lisp/sd-leaf-terminal-session.md)。下列命令會在暫存目錄編譯並測試，使用 Windows PowerShell 5.1 和 PowerShell 7，不載入個人設定或儲存命令歷史。若先前已安裝舊版連線程式，請先重跑 `native/install-conpty.ps1`。

```powershell
pwsh -NoProfile -File .\tests\terminal-session.ps1 -Compile
pwsh -NoProfile -File .\tests\terminal-view.ps1 -Compile
pwsh -NoProfile -File .\tests\terminal-view.ps1 -ToolWindow -Compile
```

終端不改變 shell 的輸出編碼。例如程式以 CP950 輸出時，畫面無法還原已轉成問號的 emoji。Windows PowerShell 5.1 在目錄含方括號或反引號時，可能先進入其他目錄。連線程式會在個人設定載入後依程序工作目錄重新定位。個人設定中依賴目前目錄的命令仍受影響。

### 安裝本機程式執行器

[執行器](native/sd-leaf-runner.md)透過一般管線啟動 Windows 程式。查詢 Git 變更或使用 Run 工具窗執行 Python、Go、純 Java、Maven 或 Gradle 主類別前須先安裝。執行器不提供沙箱，只應執行受信任的程式。

使用與終端連線程式相同的 Windows x64、PowerShell 7.6 及 GCC 15.2.0。兩個命令均可用 `-Gcc` 指定可信任的編譯器完整路徑。第一行在暫存目錄測試，預設使用 `%LOCALAPPDATA%\Programs\Python\Python312\python.exe`，可用 `-Python` 指定 Python 3.12 的完整路徑。第二行才安裝到 `%LOCALAPPDATA%\TraceForge\native\<摘要>\traceforge-runner.exe`。建置與安裝結果都須符合[發行摘要](native/runner.sha256)。

```powershell
pwsh -NoProfile -File .\tests\runner.ps1
pwsh -NoProfile -File .\native\install-runner.ps1
```

安裝執行器後，可單獨測試[執行主控台](lisp/sd-leaf-run-console.md)。測試用 Python 3.12 在暫存專案建立腳本，並以隔離的 Windows Emacs 31.1 原生視窗測試互動、輸出和停止。加上 `-Empty` 可在不啟動執行器的情況下測試 Run 空窗。加上 `-ToolWindow` 可測試執行控制與工具窗，需要 Python、Go、[go-mode 1.6.0](#安裝-go-編輯套件) 和 JDK 21 以上。可用 `-GoMode` 指定摘要相符的 `go-mode.el` 完整路徑。可用 `-Go` 指定 `go.exe` 完整路徑，用 `-JavaHome` 指定 JDK 完整目錄路徑。測試會隔離 Go 快取與模組目錄。Maven 執行控制案例以替身模擬服務和建置，真實 JDT LS 的驗證另見 [Run 接入驗證](scripts/sd-leaf-launch.md#run-接入驗證)。加上 `-View` 可單獨測試 [Run 操作介面](lisp/sd-leaf-run-view.md) 的按鍵、標題列與待送文字編輯。可用 `-Python` 指定直譯器完整路徑。主控台每次執行累計接受 1 MiB 的 UTF-8 輸入，包含換行，保留最近 1,048,576 個輸出與已送出字元。

```powershell
pwsh -NoProfile -File .\tests\run-console.ps1
pwsh -NoProfile -File .\tests\run-console.ps1 -Compile
pwsh -NoProfile -File .\tests\run-console.ps1 -View
pwsh -NoProfile -File .\tests\run-console.ps1 -View -Compile
pwsh -NoProfile -File .\tests\run-console.ps1 -Empty
pwsh -NoProfile -File .\tests\run-console.ps1 -Empty -Compile
pwsh -NoProfile -File .\tests\run-console.ps1 -ToolWindow
pwsh -NoProfile -File .\tests\run-console.ps1 -ToolWindow -Compile
```

### Run 工具窗與 Python 檔案

在受信任的專案開啟 `hello.py`，輸入 `print("Hello")`，按 `Ctrl+Shift+F10`。工作台會先儲存所有已修改的檔案。下方 [Run 工具窗](lisp/sd-leaf-run.md)會顯示執行命令、`Hello` 和 `Process finished with exit code 0`。焦點留在編輯區。下表的快捷鍵也適用於 Go 套件、純 Java 與已載入的 Maven、Gradle 主類別。安全預覽可開啟 Run 提示，不能執行。開啟專案或選擇信任都不會自動執行。

| 操作 | 預設鍵 | 行為 |
| --- | --- | --- |
| Run Current File | Ctrl+Shift+F10 | 執行目前的 Python 腳本、[Python 測試](#執行-python-unittest)、Go 套件、[Go 測試](#執行-go-測試)、純 Java 或已載入的 Maven、Gradle 主類別。也可按右鍵選 Run 'hello'、Run 'go build server' 或 Run 'Main'。 |
| Run | Shift+F10 | 沿用上次成功啟動的檔案與執行方式。第一次依中央編輯區的檔案與游標判斷。主選單位置為 Run → Run。 |
| Rerun | Ctrl+F5 | 預設按鍵在 Commit 清單與 Git 的 Log 分頁優先重新整理，在 Find 內重查，編輯區則重跑現有分頁。略過停止舊程序的詢問。Maven 準備成功才停止舊程序。Gradle 取得許可並完成預檢後，先停止舊程序再建置。 |
| Rerun Tests | Alt+Shift+R | 只重跑目前測試分頁原先選取的單項、類別或整檔。沒有測試分頁時提示原因。 |
| Stop | Ctrl+F2 | 等待 Gradle 執行確認或準備 Maven 執行時，先取消確認或準備。再按一次才停止舊程序。沒有準備工作時，直接停止程序及其子程序，保留輸出。 |
| Run Tool Window | Alt+4 | 開啟並聚焦，已聚焦時收合。也可選 View → Tool Windows → Run。 |

- 可用 `Ctrl+Shift+A` 搜尋表內名稱，或在 Settings → Keymap 改鍵。為區分執行與切換工具窗，搜尋和設定中的工具窗名稱使用 Run Tool Window。在終端內，表中的預設鍵只有 `Alt+4` 會交給工作台。
- Go、Gradle 建置或純 Java 編譯時可先輸入文字，須等主程式啟動後才能送出。程式執行時，在 Run 分頁按 Enter 送出，`Ctrl+D` 結束輸入，上下鍵切換輸入歷史。`Esc` 回編輯區，`Shift+Esc` 收合但不中止程式。`Ctrl+F4` 關閉分頁，若仍在執行會先詢問。
- [Python 執行設定](lisp/sd-leaf-run-python.md)只接受專案內已存在的本機 `.py`，以腳本所在目錄為工作目錄，將專案根目錄加入 `PYTHONPATH` 開頭。從腳本目錄逐層向上到專案根目錄，使用最近的 `.venv\Scripts\python.exe`。沒有 `.venv` 目錄才取用 `TRACEFORGE_PYTHON`，未設定或空白時使用 `%LOCALAPPDATA%\Programs\Python\Python312\python.exe`。環境不完整或指定的路徑無效時停止。環境變數中的非系統字碼頁字元可能變成問號。
- 目前只有一個執行分頁。程式仍在執行時，再用 Run 或 Run Current File 會先詢問是否替換。尚無自訂引數、持久化執行組態、並行執行或偵錯。尚未驗收實體 Shift+F10 是否同時觸發 Windows 右鍵選單，以及原生選單是否正確顯示檔名中的 `&`。

### 執行 Python unittest

1. 安裝[本機程式執行器](#安裝本機程式執行器)，依[執行設定](#run-工具窗與-python-檔案)準備 Python。在受信任的專案內用 `python-mode` 開啟 `ledger.py`。例如在檔案內加入以下測試。

   ```python
   import unittest

   class Ledger(unittest.TestCase):
       def test_fee(self):
           self.assertEqual(25, 30, "手續費與預期不符")
   ```

2. 在編輯區按右鍵或按 `Ctrl+Shift+F10`。工作台會儲存所有修改，再用 Python 標準庫 unittest 執行所選測試。匯入模組與執行測試都會執行專案程式碼。
   - **方法**　在斷言那一行選 **Run 'Unittests for ledger.Ledger.test_fee'**，只執行這個方法。
   - **類別**　在 `class Ledger` 那一行選 **Run 'Unittests for ledger.Ledger'**，執行整個類別。
   - **整檔**　在 `import unittest` 那一行選 **Run 'Unittests in ledger.py'**。整檔允許模組自訂的 `load_tests` 改變測試集合。
3. 按 `Alt+4` 聚焦 Run，在左側選取失敗的 `test_fee`，右側可看到「手續費與預期不符」。按 `F4` 回到方法宣告，將 25 改成 30，再按 `Alt+Shift+R` 重跑原先選取的範圍。執行期間可按 `Ctrl+F2` 停止並保留現有輸出。通過項目預設隱藏，可用 **Show Passed** 顯示。
4. `Shift+F10` 沿用原選擇。先跑整檔，跳到方法後仍會跑整檔。重跑測試時須開啟原檔。原選擇失效時會提示原因。先執行腳本再加入測試時，請用 `Ctrl+Shift+F10` 重新選取。

- **辨認範圍**　[Python 測試設定](lisp/sd-leaf-test-python.md)依頂層測試類別及名稱以 `test` 開頭的方法判斷。靜態判定不解析匯入別名或跨檔繼承。尚未支援 pytest 和只重跑失敗項目。沒有辨認到測試類別時會執行一般腳本。請先看右鍵選單確認範圍。
- **檔案限制**　[執行腳本](scripts/traceforge-unittest.py)要求模組名稱可供 Python 匯入。檔名可用 `test_ledger.py`，請避開 `test-ledger.py` 或已載入的模組名稱。`__init__.py` 只提供一般腳本操作。
- **驗證範圍**　在 Windows Emacs 31.1、Python 3.12.10 的隔離專案以 `-NoPlugins -NoLsp` 啟動。已在深淺兩種 Islands 主題以 Emacs 鍵盤巨集驗證整檔執行、收合、跳轉、前後失敗巡覽、重跑和停止。右鍵名稱以合成事件確認，顯示通過項目以函式切換。實體鍵鼠操作和 PyCharm 並排比對仍待驗收。
- **操作延遲**　[1,000 個方法的測試檔](lisp/sd-leaf-run-perf.md#2026-12-27-只檢查游標相鄰的方法後)在修改檔首或檔尾後，建立右鍵選單的 P95 分別為 40.356、38.175 毫秒，不含原生選單顯示時間。暖機後執行單一方法至窗格重畫的 P95 為 118.185 毫秒。

### 執行 Go 套件

例如在專案根目錄建立 `go.mod`，寫入 `module example.test/hello`。接著建立 `cmd/server/main.go`，內容如下。

```go
package main

import "fmt"

func main() {
    fmt.Println("Hello")
}
```

在受信任的專案中開啟 `main.go`，按 `Ctrl+Shift+F10` 或按右鍵選 `Run 'go build server'`。工作台儲存所有已修改的檔案，在 `cmd/server` 執行 `go build -o <暫存執行檔> .`。建置整個套件成功後，才以工作台根目錄為工作目錄啟動程式。Run 分頁顯示 `Hello` 和 `Process finished with exit code 0`。建置失敗時顯示編譯錯誤和結束碼，修正後可按 `Ctrl+F5` 重跑。

- [Go 執行設定](lisp/sd-leaf-run-go.md)先用 `TRACEFORGE_GO` 指定的完整 `bin\go.exe` 路徑，指定無效時停止。未設定或空白時，先找 `%ProgramFiles%\Go\bin\go.exe`，位置不存在才由 `%USERPROFILE%\scoop\apps\go\current` 找出實際版本目錄。請使用專案外可信任的 Windows x64 Go 發行版。
- 執行主程式只支援專案內有 `go.mod` 的 `package main`。`_test.go` 改走[測試流程](#執行-go-測試)。主程式排除以點或底線開頭的檔案和專案內沿途有 `go.work` 的套件。若有 `//go:build`，只接受單一 `windows` 條件。模組根目錄及其上層可使用中文。模組根目錄以下的套件目錄會成為匯入路徑，Go 1.27.3 不接受其中的中文字元。
- 建置停用工具鏈及相依模組自動下載，不讀取 `go env -w` 儲存的設定，並以 `-buildvcs=false` 取代個人 `GOFLAGS`。請先備妥模組快取或 `vendor`。這些限制只用於建置。專案工具和程式仍可存取網路，執行時沒有沙箱。
- 同目錄的 Go 檔案共用一個執行項目，重跑時會重新檢查上次選用的來源檔。每次建置使用不同的暫存執行檔，結束後清理。強制停止時，Go 可能在 `%TEMP%` 留下暫存目錄。尚未驗收需要開啟網路連接埠的程式是否會重複觸發防火牆詢問。

### 執行 Go 測試

1. 安裝[本機程式執行器](#安裝本機程式執行器)與 [Go 編輯套件](#安裝-go-編輯套件)，依[執行 Go 套件](#執行-go-套件)設定 Windows x64 Go。在受信任的專案內開啟 `ledger/ledger_test.go`，確認使用 `go-mode`。從檔案所在目錄到專案根目錄之間必須有 `go.mod`，且不能有 `go.work`。
2. 用 `Ctrl+Shift+F10` 或在編輯區按右鍵執行。工作台會先儲存所有修改，再於套件目錄執行 `go test -json -count=1 -run <名稱樣式> .`。測試程式可存取網路和本機檔案。
   - **單項**　在 `TestWithdraw` 函式內，選單顯示 **Run 'TestWithdraw in ledger'**。游標在 `t.Run("Overdraft", …)` 內也會執行整個 `TestWithdraw`。
   - **整檔**　在 `package` 那一行，選單顯示 **Run 'ledger_test.go'**。工作台依檔案內可辨認的頂層測試名稱建立篩選條件。找不到測試時不執行。
3. 按 `Alt+4` 聚焦 Run。左側選取測試後，右側顯示該項及其子項的輸出。選取根節點可查看所有項目保留下來的輸出。整次執行最多保留 1,048,576 個字元，每段另占 32 個字元的額度。超限時從最舊的整段開始移除，標題會顯示「較早輸出已移除」。

| 操作 | 方法與結果 |
| --- | --- |
| 查看結果 | 上下鍵移動，左右鍵收合或展開。預設隱藏通過項目、顯示略過項目。用 **Show Passed** 和 **Show Ignored** 切換，本次工作階段會保留選擇。 |
| 開啟來源 | 在測試列按 `Enter`、`F4` 或雙擊。選取 `TestWithdraw/Overdraft` 時會跳到原檔的 `func TestWithdraw`，目前無法直接跳到失敗行。 |
| 巡覽失敗 | 點工具列的上下箭頭，或按 `Ctrl+Alt+↑`、`Ctrl+Alt+↓` 開啟上一個或下一個失敗測試的來源。測試樹可見時，在編輯區也能使用。 |
| 重跑 | 按 `Alt+Shift+R` 重跑目前測試分頁。整檔會重新列舉測試，單項沿用原名。先前跑整檔，跳到 `TestWithdraw` 後重跑仍跑整檔。來源分頁已關閉時，請先重新開啟。 |
| 停止 | 按 `Ctrl+F2` 停止，保留結果與輸出。按 `Esc` 回到編輯區。 |

- **選取限制**　[Go 測試設定](lisp/sd-leaf-test-go.md)排除 `TestMain`，不支援單獨執行子測試、Benchmark、Fuzz、Example 或只重跑失敗項目。Go 按名稱篩選，同目錄內外測試套件中的同名測試都可能執行。若建置條件排除目前檔案，仍可能跑到另一檔的同名測試。
- **驗證範圍**　在 Windows Emacs 31.1 與 Go 1.27.3 的隔離專案中，啟動時指定 `-NoPlugins -NoLsp`，以 Emacs 鍵盤巨集驗證整檔執行、收合、跳轉、失敗巡覽、重跑和停止。深淺兩種 Islands 主題都核對過執行中、失敗、停止、長輸出和選取列。顯示通過項目使用函式切換。實體鍵鼠與 GoLand 並排比對仍待驗收。
- **效能限制**　[4,096 項全部顯示的量測](lisp/sd-leaf-tests-perf.md)中，選取帶有長輸出的測試時，三輪中有一輪的更新延遲 P95 超過 50 毫秒。

### 執行 Java 檔案

#### 純 Java

在不使用建置工具的專案中建立 `src/sample/Main.java`。套件名稱須與來源根下的目錄相符。

```java
package sample;

public class Main {
    public static void main(String[] args) {
        System.out.println("Hello");
    }
}
```

信任專案後開啟這份檔案，按 `Ctrl+Shift+F10` 或按右鍵選 `Run 'Main'`。工作台先儲存所有修改，在 `src` 編譯，再以工作台根目錄為工作目錄執行 `sample.Main`。Run 分頁顯示 `Hello` 和 `Process finished with exit code 0`。編譯失敗時不啟動主程式，修正後按 `Ctrl+F5` 重新編譯並執行。

- [純 Java 執行設定](lisp/sd-leaf-run-java.md)需要專案外可信任的 JDK 21 以上。可用 `TRACEFORGE_JAVA_HOME` 指定 JDK 完整目錄路徑，指定無效時停止。未指定時先查 `JAVA_HOME`，不合用才從 `%USERPROFILE%\.jdks` 第一層選版本最高的 JDK 21。
- 只執行與檔名相同的頂層類別。檔案副檔名須為小寫 `.java`，排除 `module-info.java` 和 `package-info.java`。右鍵選單只檢查檔名，沒有主方法時仍會顯示，執行時由 Java 回報。有專案標記時也會顯示選項。Maven 和 Gradle 須先載入。Eclipse 和 Java 模組專案目前不支援執行。
- 使用 UTF-8 原始碼，只編譯本檔及編譯器需要的同一來源根下的相依類別。不執行註解處理器、不複製資源檔，也不讀取 `.iml` 或外部函式庫設定。只透過反射使用的類別可能不會編譯。
- 專案根目錄可含中文和表情符號。從來源根算起的相對檔名、主類別全名與暫存目錄須能以 Windows 系統字碼頁表示。JDK 和暫存路徑不可含分號。
- 編譯時排除使用者的 Java 選項與 `CLASSPATH`。主程式保留 Java 環境選項，沒有沙箱。每次執行使用獨立的暫存目錄，結束時清理類別檔。提前停止或檔案遭占用時可能留下暫存檔。

#### Maven 主類別

1. [安裝執行器](#安裝本機程式執行器)並備妥[離線匯入所需的 Java 服務與本機儲存庫](#離線載入-maven-專案)。信任專案後，開啟模組的 `src/main/java/sample/Main.java`，內容可用上面的範例。
2. 按 **Load Maven Project** 並確認載入。等服務就緒後，按 `Ctrl+Shift+F10` 或在編輯區按右鍵選 **Run 'Main'**。請保持來源分頁開啟，直到新程序啟動。
3. 首次執行會顯示 **Build and Run Maven Project**。核對專案與 JDK 後，按 `Tab` 從預選的 **Cancel** 切到 **Build and Run**，等視窗開啟滿一秒再按 `Enter`。按 `Esc` 可取消。成功後 Run 分頁會顯示 `Hello`。

**只執行可信任的專案。** 每次執行通過預檢後，工作台會儲存全部修改，取得許可後同步 POM 並要求 JDT LS 增量建置。過程可能執行外掛和註解處理器，寫入 `target` 與本機儲存庫。離線匯入不提供沙箱。主程式使用 Java 服務的 JDK，工作目錄是工作台根目錄。

- **重跑與取消**　準備時，文件狀態列顯示「取消  ·  正在準備 Maven 執行…」。點「取消」或按 `Ctrl+F2` 只撤回準備。舊 Run 分頁的紅色停止按鈕只停止舊程序，準備會繼續。已送出的同步或建置仍可能繼續，若提示「Maven 同步中」，等同步完成再試。
- **編譯失敗**　取消準備或建置失敗都保留舊程序和輸出。測試來源的編譯錯誤也可能阻止啟動。修正 Java 程式碼後按 `Ctrl+Shift+F10` 再執行目前檔案。`Ctrl+F5` 重跑的是現有 Run 分頁的檔案。
- **匯入失敗**　若 POM 或外掛錯誤阻擋匯入，Run 會在儲存和同步前停止。先排除錯誤、儲存 POM，保留 Java 分頁並按 `Ctrl+Shift+O` 重新同步，等服務就緒後再執行。快捷鍵無反應時，可按 `Ctrl+Shift+A` 搜尋 **Sync Maven Changes**。
- **再次確認**　只保留最近一次[執行許可](lisp/sd-leaf-maven-prepare.md)。同一信任期間內，服務、匯入選項、執行所需的模組及這些模組到專案根的 POM 均未變時，不再詢問。其他模組或範圍外的父 POM 也可能執行外掛，單獨變更這些檔案不會觸發確認。新增模組後若同步結果與先前不同，須再執行一次。其他視窗撤權在重新核對時才會發現，兩次核對之間撤權又恢復則無法偵測。
- **支援範圍**　[執行路徑](lisp/sd-leaf-maven-paths.md)只接受標準的 `src/main/java` 與 `target/classes`，不支援測試來源、自訂輸出目錄或非空的 Java 模組路徑。主類別全名和類別路徑須能用 Windows 系統字碼頁表示。啟動前會確認主類別的 `.class` 存在，無法判定它是否由本次建置更新。

#### Gradle 主類別

1. [安裝執行器](#安裝本機程式執行器)，以 JDK 21 和 Gradle 8.5 [離線載入 Gradle 專案](#離線載入-gradle-專案)。在套用 Java 外掛的模組開啟 `src/main/java/sample/Main.java`，內容可用上面的範例。
2. 等匯入或同步完成，按 `Ctrl+Shift+F10`。工作台會先儲存所有修改。首次執行時，在 **Build and Run Gradle Project** 核對專案、JDK、Gradle 和相依快取。按 `Esc` 可取消本次建置，已儲存的修改會保留。
3. 要執行時，按 `Tab` 從 **Cancel** 切到 **Build and Run**，等視窗開啟滿一秒再按 `Enter`。工作台要求 Gradle 建置，成功後從工作台根目錄啟動 Java。Run 分頁會顯示 `Hello` 和結束碼 0。

**建置與執行另需許可。** 許可涵蓋專案內所有主類別。本次信任期間沿用同一份匯入選項時，修改腳本、外掛或程式後重跑不會再詢問。離線模式沒有沙箱。腳本、外掛和主程式仍可連網、讀寫專案內外的檔案及啟動其他程式。其他視窗在兩次核對間撤銷又恢復信任，工作台無法偵測。

- **重跑與停止**　保持來源分頁開啟。`Ctrl+F5` 會停止舊程序再建置。若編譯失敗，修正後再按 `Ctrl+F5`。建置期間要重跑，須先按 `Ctrl+F2` 停止。已送出的工作仍可能繼續，執行用的 Gradle daemon 在關窗後可能再存留 10 分鐘。
- **支援範圍**　[執行設定](lisp/sd-leaf-run-gradle.md)只接受能對應唯一主要來源集的 Java 來源根。不支援測試來源或主要 Java 目錄含 `module-info.java` 的模組。專案根、工具和類別路徑不可含分號，路徑須能用 Windows 系統字碼頁表示。只驗證過字碼頁 950。快取路徑含中文時，`Picked up JAVA_TOOL_OPTIONS` 提示可能出現亂碼。
- **同步與建置**　同一工作台會阻止兩者同時開始。未實測匯入與建置重疊，也無法阻止其他工作台、IDEA 或命令列同時建置。詳見[工作台執行量測](lisp/sd-leaf-run-gradle-perf.md)。

### 安裝 Go 編輯套件

先依上方步驟安裝專用的 GNU Emacs 31.1，再於儲存庫根目錄執行一次。啟動工作台不會自動下載。

```powershell
pwsh -NoProfile -File .\scripts\install-go-mode.ps1
```

- 來源為 [MELPA Stable 的 go-mode 1.6.0](https://stable.melpa.org/packages/go-mode-1.6.0.tar)，[上游版本](https://github.com/dominikh/go-mode.el/tree/3273fcece5d9ab7edd4f15b2d6bce61f4e5a0666)採用 BSD-3-Clause 授權。封裝 SHA-256 為 `FEE5B3200E267EC1D4B4F7D0ABC5940E1826414F80F53AAA72FDB5837F88B752`。驗證通過後，Emacs 的 `package.el` 會在暫存目錄啟用並編譯套件。
- 安裝位置為 `%LOCALAPPDATA%\TraceForge\packages\go-mode-1.6.0`。重跑時只核對 `go-mode.el` 摘要及必要檔案是否存在且非空，不驗證編譯內容。符合時不連網，衝突時停止。請只在自己管理的本機目錄使用。
- 若要移除，關閉使用該套件的 TraceForge 視窗，將上述版本目錄移出 `packages`。要修復損壞的安裝，可先移出並保留原目錄，再執行安裝指令。
- 安裝過程無需 C 或 C++ 編譯器，也不會一併安裝 Go 或 gopls。
- 可執行 `pwsh -NoProfile -File .\tests\go-install.ps1` 驗證安裝流程。測試使用本機回送位址和替身封裝，需要專用的 GNU Emacs 31.1。

### 安裝 Java 語言服務

使用 [Eclipse JDT LS 安裝器](scripts/sd-leaf-jdtls-install.md) 安裝固定版本。請保留相鄰的 [tool-install.ps1](scripts/tool-install.ps1)，從儲存庫根目錄執行。

```powershell
pwsh -NoProfile -File .\scripts\install-jdtls.ps1
```

採用 [1.61.0](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.61.0/README.md)，須另備 JDK 21 以上。已在 JDK 21.0.13.1 的隔離環境實測初始化、跨檔定義和型別診斷。工作台尚無個別指定專案編譯目標的介面。安裝器不下載 JDK、不執行 Java，也不修改 `PATH` 或 `JAVA_HOME`。

工作區檢查先採用 `TRACEFORGE_JAVA_HOME` 指定的 JDK。指定後若不合格會提示原因。未指定時檢查 `JAVA_HOME`。兩者皆接受 21 以上。若 `JAVA_HOME` 缺少或不合格，只在 `%USERPROFILE%\.jdks` 的第一層目錄中選版本最高的 JDK 21。工具須放在專案外，使用本機完整長檔名，避免分號、接合點與符號連結。

[工作區檢查](lisp/sd-leaf-java-workspace.md)從檔案所在目錄往上查到工作台根。遇到 Eclipse 標記時不啟動服務。Maven 或 Gradle 的設定若只在子目錄，請另開該目錄作為專案根。

[1.62.0](https://download.eclipse.org/jdtls/milestones/1.62.0/) 與 [1.63.0](https://download.eclipse.org/jdtls/milestones/1.63.0/) 的官方封裝含有要求 Java 25 的必要套件 `org.eclipse.core.filesystem`。1.63.0 在 JDK 21 實測無法啟動。[1.64.0](https://github.com/eclipse-jdtls/eclipse.jdt.ls/blob/v1.64.0/README.md) 也要求 Java 25。若先前裝過 `jdtls-1.63.0`，請重新執行安裝命令。TraceForge 不再使用舊目錄，確認不需保留後可自行刪除。

- 從 Eclipse 直接下載[官方封裝](https://download.eclipse.org/jdtls/milestones/1.61.0/jdt-language-server-1.61.0-202609031315.tar.gz)，核對固定的 [SHA-256](https://download.eclipse.org/jdtls/milestones/1.61.0/jdt-language-server-1.61.0-202609031315.tar.gz.sha256) 及展開後的完整目錄，保留封裝內的授權文件。摘要與封裝來自同一網站，只能核對版本與內容是否一致。
- 安裝在 `%LOCALAPPDATA%\TraceForge\tools\jdtls-1.61.0`。再次執行時只核對本機目錄。若安裝內容不符，請先檢查並移走該目錄，再執行安裝命令。請勿在安裝位置存放其他檔案或目錄。

### 使用 Java 語言服務

**更新後會沿用既有的專案信任選擇。** 在已信任的專案開啟 `.java` 檔，工作台會使用內建的 `java-mode`，純 Java 通過檢查後啟動 [Java 服務](lisp/sd-leaf-java-lsp.md)。Maven 與 Gradle 另需確認載入。只想編輯時可執行 `.\scripts\start.ps1 -Project . -File Main.java -NoLsp`。請只信任了解其內容的專案，服務未在沙箱內執行。

- 例如在 `Helper.hello(4)` 的 `hello` 上按 `Ctrl+B` 跳到定義，按 `Ctrl+Alt+←` 返回。用 `Ctrl+Q` 查看說明，在括號內按 `Ctrl+P` 查看參數。若已安裝[基本補全套件](#基本補全)，可在 `Helper.he` 後要求補全，選擇 `hello` 再按 Enter。
- 補全和快速修正新增匯入時，由 JDT LS 決定插入位置。分組順序為其他一般匯入、`javax`、`java`、靜態匯入。一般匯入同一套件達 5 項、靜態匯入同一類別達 3 項時，服務可合併為 `*`。與本機 IDEA 預設相比，`javax` 和 `java` 之間多一個空行，未套用 `java.awt` 和 `javax.swing` 的萬用匯入例外。
- 純 Java 已實測補全 `ArrayList` 和快速修正 `List`，各按一次 `Ctrl+Z` 可復原。合併門檻以服務回傳的整理建議驗證。Maven 與 Gradle 僅驗證送出的匯入設定。在編輯區按 `Ctrl+Alt+O` 可[整理匯入](#整理匯入)。
- 在 `String` 上按 `Ctrl+B` 可開啟唯讀的 `String.java`。`Ctrl+Alt+←` 回到原處，`Ctrl+Alt+→` 再次前往。用 JDK 21.0.13.1 實測，有 `src.zip` 時開啟原始碼，缺少時顯示 JDT LS 提供的 FernFlower 反編譯內容。首次反編譯較慢，等候時可按 `Esc` 取消。
- 用 `F2` 跳到下一個問題，`Alt+6` 顯示目前檔案的 Problems。`Alt+F7` 在 Find 列出用法，`Ctrl+Alt+F7` 在游標旁列出。兩種用法查詢都只搜尋專案原始碼，不含類別庫。
- **用法可能漏列其他來源目錄，畫面不會提示。** 例如只開過 `src/main/java` 的檔案時，實測未列出 `src/test/java` 的呼叫。請在每個來源目錄各開一份 Java 檔案，等候服務就緒後重新查詢。實測重用快取重新啟動兩次，兩次都需要重做。
- 不匯入 Eclipse 專案。純 Java 不自動載入 `lib` 裡的 jar。使用這些相依套件或 Lombok 時，可能出現找不到類別或成員的診斷。外部程式修改檔案後，服務不保證立即更新。
- 查詢宣告、型別宣告或實作時，若服務只回傳一個類別庫位置，可開啟唯讀的[類別原始碼](lisp/sd-leaf-java-source.md)，內容上限為 2 MiB。多筆位置全部來自類別庫時會提示。混合結果先排除類別庫位置，顯示略過筆數，再處理其餘位置的前 500 筆。實測在 `Comparable` 上按 `Ctrl+Alt+B`，專案內的 `Job` 排在第 1,231 筆，清單仍可選取 `Job.java`，並顯示 `1,286 library results skipped`。類別庫分頁無法繼續查詢或補全。大型類別開啟時可能短暫停頓，約 476 KB 的 `Character.java` 首次開啟時，處理回覆到重繪曾耗時約 175 毫秒。

#### 離線載入 Maven 專案

**請只載入你信任的專案**。即使離線，匯入仍可能執行專案指定的外掛、建立 `target`、寫入本機儲存庫。詳見 [Maven 匯入](lisp/sd-leaf-java-lsp.md#maven-匯入)。離線設定不提供沙箱。

1. 先安裝上方的 Java 服務，備妥已有相依套件、父 POM 和外掛的本機儲存庫。預設使用 `%USERPROFILE%\.m2\repository`，不代為建立或下載缺件。匯入使用 JDT LS 內附的 Maven，不呼叫 `mvn` 或 `mvnw`。
2. 如需自訂，請在**啟動 TraceForge 前**設定下表的環境變數。工作台只檢查個人 `settings.xml` 是否存在，不讀取內容。
3. 以含 `pom.xml` 的根目錄開啟專案，信任後開啟一份專案內的 `.java` 來源檔。按提示列的 **Load Maven Project**。選 **Skip** 可以略過，之後仍可按 `Ctrl+Shift+O` 載入。
4. 核對專案、儲存庫與鏡像識別。長路徑可用方向鍵或滾輪捲閱。預設選取 **Cancel**。按 `Tab` 切到載入，再按 `Enter`。視窗剛開啟或上次按下確認鍵後一秒內會忽略 `Enter` 和空白鍵。`Esc` 或 `Alt+F4` 取消。每次重開視窗或重新信任專案，都需重新確認。
5. 修改 POM 後請先儲存，保留至少一份 Java 分頁，再按 `Ctrl+Shift+O`。匯入中會顯示進度。若回報缺件，請核對本機儲存庫、鏡像識別與套件版本。若無法確認來源歸屬，請檢查根 POM 是否已列入該模組。

| 環境變數 | 用途 |
| --- | --- |
| `TRACEFORGE_MAVEN_REPOSITORY` | 專案外、本機固定磁碟上已存在的儲存庫。使用完整長檔名。不可含分號、`${`、接合點或符號連結。指定無效位置時不回退。 |
| `TRACEFORGE_MAVEN_MIRROR_ID` | 套件來自鏡像時，填入原本的識別，大小寫須相同。長度 1 到 128，以英數開頭，其餘可用英數、點、底線和連字號。只供離線比對來源，不提供公司鏡像連線與認證。 |

若 `Ctrl+Shift+O` 沒有反應，按 `Ctrl+Shift+A` 搜尋 **Sync Maven Changes**，尚無有效選項時搜尋 **Sync Changes**。也可以在 Settings → Keymap 改鍵。IDEA 只在有待同步通知時啟用此動作。TraceForge 保留手動入口，操作條件不符時會提示原因。也可搜尋 **Sync All Maven Projects** 或 **Reload All Maven Projects**。已有 Maven 連線時，三個動作目前都通知服務更新根 POM，尚未區分增量同步和完整重新載入，也沒有 Maven 工具窗。

[離線整合與效能量測](lisp/sd-leaf-maven-perf.md)使用含兩個子模組的測試專案，已驗證更新相依、跨模組查詢、撤銷信任及服務中斷後的恢復。首次開窗含載入 Java 模組約 1.4 秒，首次匯入另需約 7.5 秒。首次開窗曾有 157.997 毫秒的計時器間隔，未達 150 毫秒目標。後續 20 次開窗 P95 為 53.532 毫秒。實體 `Ctrl+Shift+O`、實體滾輪、Emacs 30、大型專案、公司鏡像、認證及增刪模組尚未驗證。

#### 離線載入 Gradle 專案

**只載入你願意在這台電腦上執行的專案。** Gradle 會執行建置腳本和外掛。它們可讀寫專案內外的檔案、連網、啟動其他程式。離線模式不提供沙箱。撤銷信任或停止服務後，已開始的工作仍可能繼續。

1. 安裝上方的 Java 服務，指定 JDK 21。從 [Gradle 官方發行頁](https://gradle.org/releases/) 下載 8.5 的 **Binary-only** ZIP。官方已將此版列為停止支援，目前只驗證此版本。
2. 在下載目錄執行 `Get-FileHash -Algorithm SHA256 .\gradle-8.5-bin.zip`，與[官方 8.5 校驗碼](https://gradle.org/release-checksums/#8.5)逐字核對。應為 `9d926787066a081739e8200858338b4a69e837c3a821a33aca9db09dd4a41026`（不分大小寫）。相符後才解壓到專案外的專用目錄。
3. 在啟動 TraceForge 的 PowerShell 設定 `$env:TRACEFORGE_GRADLE_HOME` 為解壓後含 `lib` 的 `gradle-8.5` 完整路徑。使用本機固定磁碟的長檔名，避開接合點與符號連結。請保留原始檔案。工作台只核對部分結構，無法驗明來源。匯入不採用專案的 Wrapper。
4. 如需外部相依或外掛，另備一份已含所需項目的 8.5 快取副本。設定 `$env:TRACEFORGE_GRADLE_DEPENDENCY_CACHE` 為專案外含 `modules-2` 的目錄。副本必須有 `modules-2/files-2.1` 和 `modules-2/metadata-2.106`，不含 `modules-2/modules-2.lock` 或 `modules-2/gc.properties`。請勿指定其他行程仍在寫入的快取。這是 Gradle 的唯讀相依來源，不會調整 Windows 存取權限。未設定時不附加此來源。
5. 以含 `settings.gradle` 或 `settings.gradle.kts` 的目錄開啟專案。可有一份根建置檔，不能混用根 POM。信任後開啟一份 Java 來源檔，按 **Load Gradle Project**。若按 **Skip**，可用 `Ctrl+Shift+O` 重新開啟。
6. 核對風險、工具與專案路徑。預設選取 **Cancel**。用方向鍵或滾輪捲動內文，按 `Tab` 切到載入，再按 `Enter`。剛開窗或按過確認鍵後一秒內會忽略 `Enter` 和空白鍵。`Esc` 或 `Alt+F4` 取消。
7. 修改建置設定後，先儲存工作台內的 `*.gradle`、`*.gradle.kts`、`gradle.properties` 和 `libs.versions.toml`，保留至少一份 Java 分頁。按 `Ctrl+Shift+O` 或按 `Ctrl+Shift+A` 搜尋 **Sync Gradle Changes**。尚無有效選項時搜尋 **Sync Changes**。缺件時請確認快取副本含有對應版本及來源的套件。

本視窗持續信任，且專案根、Java、Gradle、相依快取路徑與根檔名相同時，**同步或重啟服務會直接執行修改後的腳本，不再詢問**。即使沒有修改也會執行。手動同步才會檢查未儲存的建置檔。若切換建置系統，請關閉並重新開啟 Java 文件，再同步。

匯入與[執行主類別](#gradle-主類別)使用不同的 Gradle 使用者目錄，兩者的 daemon 閒置時限分別為 15 秒與 10 分鐘。JDT LS 暫存目錄若含空白，必須能取得指向同一目錄且不含空白的 Windows 短名，否則不啟動。透過 `JAVA_TOOL_OPTIONS` 設定的使用者目錄、暫存目錄與主機名稱解析檔也會傳給繼承環境的 Java 子行程。詳見 [Gradle 匯入](lisp/sd-leaf-java-lsp.md#gradle-匯入)。尚無 Gradle 工具窗，Android、Kotlin 原始碼、複合建置與大型專案未驗證。

[小型專案量測](lisp/sd-leaf-maven-perf.md)中，首次開窗約 1.44 秒，首次匯入另需約 12.33 秒。20 次連續同步後，查詢確認新來源目錄的 P95 為 1.05 秒。背景行程退出後的單次同步，畫面在 2.28 秒顯示檔案已納入，查詢到新來源目錄則用了 4.56 秒。若同步後一時查不到新相依，請稍候再查。見 [IDEA 操作差異](docs/bd-forest-ide/bd-tree-languages.md#idea-操作對照)。

#### Java 快取與重連

- **Java 服務的連線限制**。舊版即使停用 Gradle 匯入，內附的 Buildship 仍會在新快取中向 `services.gradle.org` 查詢 Gradle 版本。實測記錄到 TLS 交握，未確認傳送內容。目前以工作區專用的 `offline.hosts` 將 JVM 內建的主機名稱解析限制為 `localhost`，不改 Windows 設定。無法建立該檔案時不啟動服務。限制不涵蓋直接 IP、原生網路或子行程。以 JDK 21.0.13.1 在純 Java 和隔離的 Maven 匯入試驗各測首次與重開，[四次各 25 秒的記錄](lisp/sd-leaf-java-lsp.md#名稱解析)均未見外部連線。
- 同一份 Java 工作區快取一次只供一個 TraceForge 使用。關閉分頁或撤銷信任都不會釋放鎖。請退出原先的 TraceForge，若剛才異常結束，請先等一分鐘。請先儲存另一個視窗中要保留的編輯，再用 `Alt+X` 執行 `revert-buffer` 重新載入。
- `%LOCALAPPDATA%\TraceForge\cache\java\1.61.0\` 下按工作區與 JDK 路徑建立專用目錄。Maven 另區分儲存庫與鏡像識別。Gradle 另區分分發目錄、相依快取及兩個根檔名。目錄包含索引、行程記錄、使用者和暫存目錄。快取由使用者管理，工作台不會自動清除或檢查其中的連結。若要重建，請先退出使用該快取的 TraceForge，確認對應的 Java 行程已結束，再刪除該專用目錄。
- 類別內容另存於 `%LOCALAPPDATA%\TraceForge\cache\java-source\`，依內容摘要分目錄。工作台不會覆寫內容不符的檔案。若提示快取不符，請退出使用該快取的工作台，刪除提示中的檔案後再試。

### 安裝 Python 語言服務

在儲存庫根目錄安裝 [basedpyright 1.40.3](https://pypi.org/project/basedpyright/1.40.3/)。請將安裝命令和相鄰的 [tool-install.ps1](scripts/tool-install.ps1) 保留在同一目錄。

```powershell
pwsh -NoProfile -File .\scripts\install-basedpyright.ps1
```

[安裝器](scripts/sd-leaf-basedpyright-install.md) 從 PyPI 下載固定版本的 wheel，核對 SHA-256 後將檔案放在 `%LOCALAPPDATA%\TraceForge\tools\basedpyright-1.40.3`。已有安裝時只在本機逐檔核對。若檔案不符，會停止並保留原目錄。請先確認並移走有衝突的目錄，再執行安裝。

安裝命令不執行 Node.js、Python、pip 或 npm。執行服務時，請另備 [Node.js](https://nodejs.org/en/download) 20.13.1 以上與 [Python](https://www.python.org/downloads/windows/) 直譯器。已在隔離目錄以 Node.js 26.13.0 啟動 `basedpyright/langserver.index.js --stdio`，指定 Python 3.12.10，確認服務能初始化、回報診斷、補全及查詢定義與用法。

### 使用 Python 語言服務

**更新後，先前已信任的專案會沿用信任選擇。** 開啟專案內的 `.py`、`.pyi` 時，工作台使用內建的 `python-mode`，通過檢查後會用 Node.js 啟動 basedpyright。服務可執行指定的 Python 直譯器。只想編輯時，可用 `.\scripts\start.ps1 -Project . -File main.py -NoLsp` 略過本次自動連線。`-NoPlugins` 不會停用語言服務。

| 工具 | 預設位置 | 另指定完整路徑的環境變數 |
| --- | --- | --- |
| Node.js | `%ProgramFiles%\nodejs\node.exe` | `TRACEFORGE_NODE` |
| Python | `%LOCALAPPDATA%\Programs\Python\Python312\python.exe` | `TRACEFORGE_PYTHON` |

- `TRACEFORGE_PYTHON` 和 `LOCALAPPDATA` 的內容須能由系統字碼頁表示。Windows Emacs 31.1 在 CP950 讀取外部環境變數時，會把 `😀` 讀成 `??`。
- 工具須在專案外，使用本機完整長檔名。路徑不能含分號、接合點或符號連結。指定無效路徑會停止連線，不搜尋 PATH。缺少工具仍可編輯。
- [工作區檢查](lisp/sd-leaf-python-workspace.md)從檔案所在目錄往上找，取最近含 `pyrightconfig.json` 或 `pyproject.toml` 的目錄。找不到就使用工作台根。檢查到工作台根為止，不採用 `setup.py`。同一工作區的 Python 分頁共用連線。Go 另用 gopls。
- 從工作區根往上到工作台根，會取第一個可用的 `.venv\Lib\site-packages` 作為額外套件目錄。略過含連結的候選目錄。`TRACEFORGE_PYTHON` 不能指向專案內的 `.venv`。服務停用使用者套件目錄，僅用 `pip install --user` 安裝的套件無法從該處解析。
- 以 basedpyright 1.40.3 實測無專案設定檔的工作區。服務查詢 `python` 和 `basedpyright` 兩個設定區段。在 `basedpyright` 回覆的 `analysis.extraPaths` 提供上述目錄後，僅安裝於專案 `.venv` 的測試套件可正常匯入，按 `Ctrl+B` 可跳到套件的 `__init__.py`。只從回覆移除該路徑，服務就回報 `reportMissingImports`。
- [Python 語言服務](lisp/sd-leaf-python-lsp.md)預設只回報已開啟文件的診斷，檢查等級為 `standard`。服務採用的專案設定優先。空的 JSON 設定檔也可能讓 1.40.3 使用 `recommended`。自訂 `extraPaths` 可能取代工作台提供的套件目錄。`venvPath` 請用完整路徑，實測 `~/.venvs` 中的 `~` 被當成專案下的目錄名稱。
- **信任後，服務可以讀取專案外的設定、相依套件與原始碼。** 例如 `pyproject.toml` 未指定工具設定時，服務可能繼續往上找。若上層設定明列相鄰目錄，查詢結果可能包含該處的符號。工作區檢查不限制服務的檔案存取。
- 工作台核准 Python 分頁並開始連線時，會移除該分頁的內建 `python-flymake` 檢查。服務停止後不會自動改用它。其他分頁與全域設定不受影響。
- 目前不支援 `.pyw`，也未啟用用戶端檔案監看。其他程式修改檔案後，若查詢仍顯示舊內容，請重新啟動工作台。

### Python 編輯與導覽

在已信任的專案開啟 `main.py`。假設 `helper.py` 定義了 `greet`，在 `main.py` 寫入 `import helper` 和 `helper.greet()`。等服務就緒後，在 `greet` 上按 `Ctrl+B` 跳到定義，按 `Ctrl+Alt+←` 返回。按 `Alt+F7` 在 Find 查看用法，或按 `Ctrl+Alt+F7` 在游標旁查詢。按 `Alt+6` 查看目前檔案的問題，按 `F2` 巡覽。

Python 的 `Alt+F7` 和 `Ctrl+Alt+F7` 會保留服務回傳的定義，避免漏掉目前的呼叫。例如 `helper.py` 有一個 `greet` 定義，`main.py` 有兩處呼叫。以 basedpyright 1.40.3 實測，從這三個位置按 `Ctrl+Alt+F7` 都會列出三筆。若只想看兩處呼叫，可在定義上按 `Ctrl+B`。

先[安裝補全套件組](#基本補全)。在 `helper.` 之後輸入 `gr`，停頓 120 毫秒會自動查詢，也可用 Code → Code Completion → Basic 手動查詢。接受附帶匯入的候選後，可用一次 `Ctrl+Z` 同時復原匯入與名稱。

### 編輯 Go 程式

安裝後重新開啟工作台。開啟 `.go` 時才載入編輯模式，可用 `Ctrl+/` 切換行註解，在函式左大括號後按 Enter 自動縮排，用 `Ctrl+Alt+Shift+N` 在已開啟的檔案中找函式與型別。`go.mod` 有獨立語法標色。`go.work` 維持純文字。上游也會將 `mango.mod` 這類檔名辨識為模組定義。

- 安全預覽和 `-NoPlugins` 都可使用 Go 編輯功能。工作台保留自己的快捷鍵及套件的 Index 選單，移除套件的 Go 選單與專屬快捷鍵。使用者仍可透過 Emacs 主動執行套件命令。
- 未安裝、描述檔損壞或無法登記模式時，仍可閱讀原文。每次啟動只在首次開啟 `.go` 時提示安裝方式。主程式載入錯誤可在 `*Messages*` 查閱。請只使用可信的套件目錄。
- 可按 `Ctrl+Alt+L` 手動[格式化整份 Go 檔案](#格式化程式碼)。尚未提供儲存時自動格式化，重構功能仍與 GoLand 有差異。為避免開檔時呼叫編譯器，TraceForge 中的 `ffap` 不自動偵測 C、C++ 系統標頭目錄，需要時可自行設定 `ffap-c-path` 與 `ffap-c++-path`。

### Go 語言服務

要使用語言服務，請先[安裝 Go 編輯套件](#安裝-go-編輯套件)，依 [Go 安裝說明](https://go.dev/doc/install) 安裝 Windows x64 版，另開 PowerShell 執行 `go version`，再依 [gopls 安裝說明](https://go.dev/gopls/) 指定已驗證的版本。

```powershell
go install golang.org/x/tools/gopls@v0.22.0
```

- 目前只在 Windows x64 的 Emacs 31.1 以 Go 1.27.3 和 gopls v0.22.0 實測。工具位置與限制見[模組目錄檢查](lisp/sd-leaf-go-workspace.md)。
- **更新後，先前已信任的專案也會沿用信任選擇。** 開啟專案內的 `.go` 檔案時，工作台會自動檢查模組與工具。通過檢查後由 [Go 語言服務](lisp/sd-leaf-go-lsp.md) 連線到 gopls，同一模組的檔案可共用服務。若工具缺失，仍可編輯。
- 只想略過本次自動連線時，可執行 `.\scripts\start.ps1 -Project . -File main.go -NoLsp`。`-NoPlugins` 只略過外掛。若要撤銷信任，請在 Settings → Appearance & Behavior → Trusted Locations 移除適用的信任位置，也要檢查上層目錄。
- 服務只處理已信任的單一模組。停用 cgo，略過 `go env -w` 的設定，使用預設 GOPATH，不自動下載相依模組。`GOTOOLCHAIN=local` 只使用本機工具鏈。缺少依賴或 Go 版本太舊時，即使已連線也可能無法分析。外部檔案監看採用實驗性的 `fsnotify`。
- 服務沒有沙箱。工具可以讀取其他原始檔、連結目標、專案外的 `replace` 依賴及本機快取。停止時會結束該 gopls 行程，無法保證它啟動的所有子行程同時結束。

### 基本補全

先完成上方的 Go、Python 或純 Java 語言服務設定，再於儲存庫根目錄安裝[補全套件組](scripts/sd-leaf-completion-install.md)。

```powershell
pwsh -NoProfile -File .\scripts\install-completion.ps1
```

腳本從 GNU ELPA 下載 [Posframe 1.5.4](https://elpa.gnu.org/packages/posframe-1.5.4.tar) 和 [Company 1.3.1](https://elpa.gnu.org/packages/company-1.3.1.tar)，核對固定 SHA-256，離線編譯後一起放到 `%LOCALAPPDATA%\TraceForge\packages\completion-1.3.1-1.5.4`。重跑時檢查必要檔案和指定原始檔的摘要，不驗證位元組碼內容。安裝不符時停止。若要修復，關閉使用中的工作台，移出並保留該目錄，再執行安裝。工作台不會自行下載。

在已信任且 gopls 已就緒的 Go 分頁，直接鍵入 `fmt.Pr`，停頓 120 毫秒後就會查詢候選。若要手動查詢，選 **Code → Code Completion → Basic**，或在動作搜尋輸入 `CodeCompletion`。IDEA 與 GoLand 的 Windows copy 方案用 `Alt+,`，IntelliJ (Windows) 用 `Ctrl+Space`。若輸入法攔截按鍵，可改用選單或在 Settings → Keymap 改綁 Basic。

| 操作 | 結果 |
| --- | --- |
| ↑、↓、Page Up、Page Down 或單擊 | 移動選取，繼續打字可更新候選 |
| Enter 或雙擊 | 插入選取項目。在 `fmt.Pr│TAIL` 選 Print，結果為 `fmt.PrintTAIL`，其中 │ 表示游標 |
| Tab | 按服務指定範圍取代，上例得到 `fmt.Print` |
| Esc 或 Ctrl+G | 關閉清單，保留已輸入的文字 |
| Ctrl+Z | 一次撤回補全與一併加入的 import |

- 自動查詢只由英文字母、數字、底線或點號觸發。貼上、復原、註解、字串和以數字開頭的詞不觸發。非 ASCII 識別字可手動查詢。註解和字串內的行為尚未和 GoLand 比對。若在等待期間開始組字，先前的查詢仍可能顯示清單。
- 只有伺服器提供不同的插入與取代範圍時，Enter 和 Tab 的結果才有差異。補全沿用現有服務，查詢等待上限三秒。續打時若新按鍵中斷查詢，就隱藏舊清單，Enter、Tab 與方向鍵交回編輯區。手動查詢會顯示服務拋出的錯誤。Eglot 對錯誤碼 0 只送出訊息，仍可能顯示沒有候選。開著清單仍可用 Ctrl+S 儲存、Ctrl+N 搜尋類別。
- [補全模組](lisp/sd-leaf-completion.md) 使用 Company 子視窗。Windows 版 Emacs 31.1 在目前焦點設定下無法同時接收點擊和滾輪，保留點擊，捲動請用鍵盤。候選排序、圖示、尺寸與 GoLand 仍待逐項對照。Type-Matching、循環展開、文件側欄、自動括號與片段展開尚未提供。

### 快速文件與參數提示

在已信任的 Go、Python 或純 Java 專案中，等語言服務就緒後，在編輯區使用下列操作。也可從動作搜尋執行，或在 Settings → Keymap 改鍵。

| 操作 | 預設鍵位 | 選單 |
| --- | --- | --- |
| 查詢游標處的符號說明 | Ctrl+Q | View → Quick Documentation |
| 在點擊處查詢符號說明 | Alt+滑鼠中鍵 | 同上，從選單執行時查詢游標處 |
| 查看目前呼叫的簽章 | Ctrl+P | View → Parameter Info |

在 `add(1, 2)` 的 `add` 上按 `Ctrl+Q`，快速文件優先顯示在游標下方。在第二個引數按 `Ctrl+P`，參數提示優先顯示在游標上方，並以粗體標出對應參數。多個簽章時先列目前簽章。實測 basedpyright 1.40.3 對只有兩個參數的函式呼叫 `add(1, 2, 3)`，在第三個引數回報索引 2。依 [LSP 3.17](https://raw.githubusercontent.com/microsoft/language-server-protocol/gh-pages/_specifications/lsp/3.17/language/signatureHelp.md) 的越界處理規則，此時會標示第一個參數。

- 編輯區按 `Esc` 取消等待或收起提示，保留檔內尋找。文件及參數提示最多保留 30 秒，執行下一個命令前收起。輸入後要再按 `Ctrl+P`。Windows 若提前隱藏提示，下一次 Esc 仍會先清除提示狀態，直到執行其他命令或逾時。
- 文件以純文字顯示，最多 20 行，空間不足時縮至 10 行。參數提示最多 10 行。截斷處標示 `…`。無法放置時改用訊息區。
- 尚無自動彈出、滑鼠懸停、隨輸入更新、文件側欄或連按兩次開啟工具窗。Alt+中鍵會移動游標，實體滑鼠與各產品的行為尚未逐一比對。

### 跳到 Go 宣告

在已信任的 Go 專案開啟 `.go` 檔案。等 gopls 就緒後，把游標放在 `main.go` 的 `println(Good())` 裡的 `Good` 上，按 `Ctrl+B` 跳到 `second.go` 的函式宣告。再按一次 `Ctrl+B` 就能查詢專案內的用法。若有兩處呼叫，按向下鍵和 Enter 可跳到第二處。按 `Ctrl+Alt+←` 回到宣告，再按 `Ctrl+Alt+→` 前進。

| 操作 | Windows 預設 | 主選單 |
| --- | --- | --- |
| 查詢宣告或用法 | Ctrl+B、Ctrl+左鍵或中鍵 | Navigate → Declaration or Usages |
| 在 Find 工具窗查詢用法 | Alt+F7 | Edit → Find Usages → Find Usages |
| 在游標旁查詢用法 | Ctrl+Alt+F7 | Edit → Find Usages → Show Usages |
| 查詢實作 | Ctrl+Alt+B 或 Ctrl+Alt+左鍵 | Navigate → Implementation(s) |
| 查詢型別宣告 | Ctrl+Shift+B 或 Ctrl+Shift+左鍵 | Navigate → Type Declaration |
| 返回 | Ctrl+Alt+← 或滑鼠側鍵 4 | Navigate → Back |
| 前進 | Ctrl+Alt+→ 或滑鼠側鍵 5 | Navigate → Forward |

- 在 Settings → Keymap 或 `Ctrl+Shift+A` 搜尋 `Go to Declaration or Usages`、`Find Usages`、`Show Usages`、`Go to Implementation(s)` 或 `Go to Type Declaration`。點擊正文會先移動游標，返回時回到點擊處。正文中鍵取代 Emacs 的貼上操作。分頁列保留原本的中鍵關閉與側鍵水平捲動。編輯區左右邊緣的側鍵仍綁定捲動。
- 用 `Ctrl+B` 或 `Ctrl+Alt+F7` 查用法，回覆完整且只有一處時直接跳轉並提示。多個候選位置會在游標旁列出。用上下鍵、Page Up、Page Down、Home、End 移動，按 Enter 或單擊結果跳轉。也可用數字鍵盤的導覽鍵與 Enter。滾輪只捲動清單。按 Esc 取消，返回紀錄不變。
- 游標旁的清單最多處理服務回傳的前 500 筆，再依範圍過濾並去重。用法限目前專案。若截斷或略過無效項目，保留一筆也會顯示清單。摘要優先使用已開啟文件，翻頁不重讀。大型檔案後段或過長的行可能只能顯示檔名和行欄。
- 按 `Alt+F7` 將用法依檔案分組列在 Find 工具窗。即使只有一筆也會顯示結果樹。選取結果可預覽，按 Enter 跳轉。首次查無用法時保留舊結果。在樹或預覽執行 Rerun（預設 `Ctrl+F5`）會回到原分頁的符號位置重查。若因此移動了游標，可用 `Ctrl+Alt+←` 返回重查前的編輯位置。若分頁已關閉、改名或該處符號名稱已不同，會提示重新查詢。重查的完整結果為零筆時，會清空舊結果。
- Find 最多處理前 10,000 個原始位置，所有結果逐筆累計路徑與該行原文，上限為 16 MiB。超限或略過無效位置會標示結果不完整。原文優先取自已開啟的文件。若檔案無法讀取，仍可依原座標嘗試跳轉。
- 收到回覆到讀取各檔之間，若原文件有修改、改名、關閉或重開，或新開文件有未儲存的修改，結果只保留行欄與原因，須重查才能跳轉。已取得摘要的列在跳轉前會核對該行原文。這些檢查無法辨識回覆之前的異動或讀取該檔之前的磁碟變更，包括整理期間才開啟並存檔或另存到該路徑。若透過別名開啟的未儲存文件持續被判定為新開啟，請儲存後再重查。尚未依讀寫分類。
- 等待回覆時移動游標會使查詢失效。收到用法回覆後，Find 分批建立結果，此時可以繼續編輯。在編輯區按 Esc 可取消等待或建樹。若尋找列仍開著，再按一次 Esc 才關閉尋找列。未信任專案、服務尚未就緒或以 `-NoLsp` 啟動時，訊息區會說明原因。返回和前進不需要語言服務。
- 新開的專案外 Go、Python 與 Java 來源檔（例如 SDK 的 `builtin.go`）設為唯讀，已開啟的分頁維持原狀。無法從專案外的檔案繼續查詢。沒有宣告時在游標上方提示，無法顯示時改用訊息區。查詢實作時，gopls 可以從介面查到具體型別，也可以反向查詢。
- 位置清單的數字鍵盤操作已用合成事件測試，實體按鍵待驗收。和 GoLand 相比，用法清單標題省略符號種類與套件路徑，尚未提供 Find Options。實作清單、型別宣告提示與清單尚待比對。尚未提供 Ctrl 懸停底線，測試電腦的主選單仍採 Windows 淺色樣式，沒有歷史紀錄時也尚未灰化返回與前進。在 GoLand 未出現提示的 `goto` 關鍵字位置，這裡會顯示 gopls 回報的 `undefined label`。
- 在 Windows Emacs 31.1 用桌面工具確認 Ctrl+B 跨檔、進入 SDK、返回與前進。從動作搜尋及主選單點選宣告也能開啟中文檔名。以有兩處呼叫的 `Good` 為例，在宣告處按 Ctrl+B 和在呼叫處按 Ctrl+Alt+F7 都會列出這兩處用法。已驗證上下鍵、翻頁、選取、取消、切到 Settings 再返回、從 Edit 選單查用法、從動作搜尋查實作，以及 Ctrl+Alt+B 與 Ctrl+Shift+B。Ctrl+左鍵、Ctrl+Alt+左鍵、Ctrl+Shift+左鍵、中鍵與側鍵以合成事件測試，實體滑鼠與不同螢幕縮放比例待驗收。

### 格式化程式碼

在已信任的專案開啟 Java 或 Go 檔案，等語言服務就緒。

1. 要格式化整份文件時，先取消文字選取。只想調整幾行 Java 程式碼時，選取那些行。
2. 按 `Ctrl+Alt+L`，或選 **Code → Reformat Code**。也可以按 `Ctrl+Shift+A` 搜尋 `Reformat Code`。等待回覆時按 Esc 可取消。
3. 檢查目前分頁的修改。例如，Java 方法中的 `int a=  1;` 會變成 `int a = 1;`，並依所在區塊縮排。按 `Ctrl+Z` 可一次復原、`Ctrl+Shift+Z` 重做。確認後按 `Ctrl+S` 儲存。

選段格式化可以調整同一行中未選取的縮排或空格。若選到下一行行首，該行不計入範圍。只要有一筆修改超出這些行，整批都不套用。只選一個換行時請重新選取。

- Java 使用 JDT LS。全檔格式化預設使用 4 個空格。局部選段會比較前 500 行的行首縮排，Tab 較多時要求使用 Tab。這項判斷未涵蓋 IDEA 的語法區塊分析、專案設定或空格寬度偵測。格式化結果會與 IDEA 有差異。
- Go 的 gopls 0.22.0 只支援全檔格式化。選取文字時會提示不支援，不會改為格式化全檔。Python 的 basedpyright 1.40.3 不提供格式化。
- 語言服務遇到語法錯誤時仍可能只調整部分內容。沒有提供修改也不代表程式正確。尚未提供專案樹批次格式化、格式化選項視窗、只格式化變更行或儲存時自動格式化。

### 整理匯入

1. 在受信任的專案開啟 Java 或 Go 檔，等語言服務就緒。按 `Ctrl+Alt+O`，或選 **Code → Optimize Imports**。也可以按 `Ctrl+Shift+A` 搜尋 `Optimize Imports`。
2. 即使有選區，也會整理整份文件，包含尚未儲存的草稿。等待時按 Esc 可取消。切換分頁、編輯或移動游標也會使要求失效。
3. 檢查目前分頁和提示列出的新增名稱。服務可能選到非預期的套件或類別。按 `Ctrl+Z` 一次復原、`Ctrl+Shift+Z` 重做。確認後再按 `Ctrl+S` 儲存。

例如，Go 程式只有 `fmt.Println(42)` 用到套件時，gopls 可以補上 `fmt`，也可以移除未使用的 `os`。工作台只套用目前文件的文字修改，拒絕多個動作、附帶命令及跨檔修改。

- **Java** 使用 JDT LS 的[分組及合併設定](#使用-java-語言服務)。純 Java 實測會為 `ArrayList<String> items;` 補上 `java.util.ArrayList`，但沒有為 `List<String> items;` 補上匯入。靜態檢查本機 IDEA 2026.3.2 顯示 Java 自動新增無歧義匯入的設定預設關閉，尚未比對實際操作。
- [Java 檢查](lisp/sd-leaf-imports-java.md)會攔下可能仍在使用的名稱。即使 `java.util.Set` 不再需要，正文若有同名變數 `int Set;`，也可能拒絕整批修改。未支援 `///` 形式的 Javadoc，若類別只在這類註解出現，請特別檢查結果。
- [Go 檢查](lisp/sd-leaf-imports-go.md)需要目前文件版本與匯入位置相符的未使用診斷。證據不足時最多等待兩秒，仍無法確認就整批不套用。重連或重開檔案時，版本號可回到 0，同一版本號無法區分新舊文件。兩種情境各 10 輪試驗未重現誤准。
- **Python** 的 basedpyright 1.40.3 在試驗中沒有提供整理動作。工作台會提示原因，保留原文。尚未提供專案樹批次整理或儲存時自動整理。

### 重新命名符號

在已信任的 Go、Python 或 Java 專案中，等語言服務就緒。假設另一份文件定義了 `Greet()`，目前文件有一處呼叫。

1. 把游標放在 `Greet` 上，按 `Shift+F6`。也可選 **Refactor → Rename…**，或按 `Ctrl+Shift+A` 搜尋 `RenameElement`。
2. 原地輸入欄會選取舊名稱。輸入 `Hello` 後按 Enter，套用語言服務辨認的修改。等待查詢或編輯名稱時可按 Esc 取消，開始同步寫入分頁後無法中止。
3. 檢查各分頁。操作不會自動存檔。可按 `Ctrl+Z` 整批復原、`Ctrl+Shift+Z` 重做。確認後按 `Ctrl+S` 儲存。

目前只支援文字修改，同一次操作合計最多準備 32 份不同文件。需要改檔名或目錄時會拒絕整批，例如連同檔名改 Java 公開類別。Python 服務剛連線時曾回傳空的名稱範圍，等候幾秒後重試可用。純 Java 會先核對來源目錄，首次操作可能需要數秒。詳見[限制與驗收紀錄](#roadmap)。

### 套用快速修正

在已信任且語言服務就緒的 Go、Python 或 Java 編輯分頁中操作。以 Java 檔案缺少 `List` 的匯入為例。

1. 把游標放在 `List` 上，按 `Alt+Enter`。也可在 `List` 上按右鍵選 `Show Context Actions`，或按 `Ctrl+Shift+A` 搜尋同名動作。
2. 輸入 `java.util` 篩選。用上下鍵選取 `Import 'List' (java.util)`，按 Enter 或按一下該項。即使只有一項也須確認。
3. 檢查新增的 `import java.util.List;`。按 `Ctrl+Z` 復原，`Ctrl+Shift+Z` 重做。確認後按 `Ctrl+S` 存檔。

Esc 會先清除篩選，再按一次關閉清單。等候清單或解析選項時按 Esc 可取消。清單內的 Ctrl+G 或 Alt+F4 可直接關閉。快捷鍵可在 Settings → Keymap 調整。

若未選取文字，游標處也沒有錯誤，TraceForge 會依位置順序補查從這一行開始的錯誤，最多查 3 個。找到第一組標題不同的可用建議後就停止，新增項目列在原建議後面。首輪與補查合計最多等候 10 秒。已有可用建議時，補查合計最多等候 1 秒。補查失敗時仍可使用原建議。

剛開檔或剛修改文字時，請等錯誤標示出現再按 `Alt+Enter`。IDEA 執行部分修正時會先把游標移到錯誤位置，之後視情況移回。TraceForge 查詢時保留游標，套用前也不會先跳到錯誤處。

快速修正也能修改其他檔案。例如，`Main.java` 呼叫 `new More().missing()`，而 `More.java` 還沒有這個方法。開啟兩份檔案，等同一個 Java 語言服務接管後，在 `missing` 上按 `Alt+Enter`，選取 `Create method 'missing()' in type 'More'`。修改會留在 `More.java`，焦點仍在 `Main.java`。切換到提示的 `More.java` 分頁，按 `Ctrl+Z` 復原。

- 有些建議在選取後，語言服務才會提供修改內容。若目標尚未開啟，TraceForge 會先檢查路徑，再於背景開檔，重新查詢並解析同一項建議。只有一項同標題、同種類的候選，且兩次修改完全相同時才繼續。即使只差文件版本也會拒絕。若修正成功，可在新開的目標分頁檢查未儲存的修改。
- 若服務一開始就附上修改，請先開啟所有目標分頁。若提示缺少文件，請開啟所列檔案，等同一服務接管後再按 `Alt+Enter`。
- 跨檔時會檢查整批路徑，最多 32 份目標文件。等候開檔、重查、解析或最後一次路徑檢查時可按 Esc 取消。取消時會清理暫開的分頁，保留你已修改的內容。開始最後的內容核對後無法取消。若檢查未通過，整批都不套用。
- 修改只留在分頁中，不自動存檔。若同時變更多份文件，可從其中一個已修改的分頁一起復原或重做。

建議由語言服務提供。需要執行命令、建立、刪除或重新命名檔案的選項無法套用。篩選採不分大小寫的連續子字串，與 JetBrains 的速度搜尋有差異。尚未提供完整意圖動作、子選單與預覽。

### 編輯器右鍵選單

- 在編輯分頁的正文按右鍵，可選 Show Context Actions、Cut、Copy 或 Paste。Python、Go 和 Java 來源檔另有 Run 項目。[Python 測試](#執行-python-unittest)依游標顯示方法、類別或整檔名稱。例如 `hello.py` 顯示 Run 'hello'，`Main.java` 顯示 Run 'Main'，`server/main.go` 顯示 Run 'go build server'。選單會顯示目前鍵位方案的第一組快捷鍵。唯讀分頁會停用剪下和貼上。
- Go 會排除以點或底線開頭及副檔名非小寫的檔案。`_test.go` 依游標位置顯示[單項或整檔測試](#執行-go-測試)，找不到測試就不顯示 Run。其他 Go 檔案先依檔名顯示，執行前才檢查是否為 `package main`。

- 在選取範圍內按右鍵，會保留選取方向與游標。點在選區終點或範圍外，會解除選取並移動游標。取消選單後，游標留在點選後的位置。
- 例如，選取 `List` 後在字母 `i` 上按右鍵，選 Show Context Actions，即可針對整個選區查詢快速修正。
- 如果開啟選單後切換分頁、移動游標、改變選區或修改文字，請重新開啟選單再執行。

目前使用 Windows 原生淺色選單。鍵盤選單鍵、尋找欄與彈窗輸入欄尚未接入這個選單。右鍵測試使用 Windows Emacs 的合成事件，模擬原生選單的選擇與取消，實體滑鼠與選單外觀待驗收。

### 在目前檔案巡覽問題

| 操作 | Windows 預設 | 主選單 |
| --- | --- | --- |
| 下一個問題 | F2 | Navigate → Next Highlighted Error |
| 上一個問題 | Shift+F2 | Navigate → Previous Highlighted Error |
| 查看游標所在位置的說明 | Ctrl+F1 | View → Error Description |

在編輯區按 `F2` 跳至下一個問題並顯示說明。若有兩個錯誤和一個警告，會先在兩個錯誤間環繞。清除錯誤後才跳到警告。按 `Ctrl+Alt+←` 可返回原位。按 `Ctrl+F1` 查看說明會保留游標與選取。說明最多顯示 10 行，下次操作或 30 秒後收起。無法在游標旁顯示時改用訊息區。

這三個動作讀取 Flymake 現有的診斷，不會啟動語言服務、修改或儲存文件。有可用的檢查後端但尚未收到回報時會顯示 `Error analysis is in progress`。編輯後到下次回報之前，仍可巡覽原有的診斷。Eglot 可能在 gopls 首次分析完成前先回報空清單，此時 F2 會暫時顯示沒有錯誤。若服務停止後只剩已移除後端的空回報，會顯示服務狀態。快捷鍵可在 Settings → Keymap 調整。

已核對本機四款 2026.3.2 安裝檔的鍵位、動作名稱與選單相對順序。對照 [GoLand 的問題巡覽](https://www.jetbrains.com/help/go/file-and-project-wide-analysis.html)與[錯誤說明](https://www.jetbrains.com/help/go/code-editing.html)，目前只區分 Flymake 的錯誤、警告、提示三個等級。依位置巡覽的設定和右上角問題統計尚未提供。環繞順序、返回紀錄、提示外觀與停留時間尚未逐產品實機比對。

### Problems 工具窗

按 `Alt+6`、點左側警告圖示或選 View → Tool Windows → Problems。這個選單也能開啟 Project、Find、Run 與 Terminal。File 顯示目前分頁的問題數。切換分頁或收到新的檢查結果時，清單會更新。收合時暫停更新，重開時再讀取。

- 用上下鍵、Page Up、Page Down 或單擊選取。按 `Enter`、`F4` 或雙擊跳到問題所在位置，按 `Ctrl+Alt+←` 返回。可在 Settings → Keymap 搜尋 **Jump to Source** 變更 `F4`。
- 按 `Ctrl+C` 或 `Ctrl+Insert` 複製完整訊息，即使畫面只顯示部分文字。更改 Keymap 的 `$Copy` 後，清單跟著使用新鍵位。
- 按 `Esc` 回到編輯區並保留清單。焦點在清單時再按 `Alt+6`、按 `Shift+Esc` 或點標題右側的減號可收合。
- 等候檢查時顯示 `Analyzing`，檢查無法使用時顯示原因。收到空結果會顯示 `No problems`，初次分析時也可能收到暫時的空結果。

已核對本機四款 IDE 的預設快捷鍵，以及 GoLand 安裝檔中 Enter 和雙擊的處理。對照 [GoLand 的 Problems 工具窗](https://www.jetbrains.com/help/go/problems-tool-window.html)，目前只列當前檔案。Project Errors、多選、分組、排序選項、嚴重度過濾、預覽、右鍵選單、快速修正與尺寸記憶待實作。外觀與操作尚未逐產品實機比對。

### 專案信任與安全模式

首次開啟可記錄的專案時，若該目錄和上層都沒有適用的選擇，工作台會詢問如何開啟。已有選擇時自動沿用最接近專案的記錄。家目錄等禁止信任的範圍，以及無法讀取信任記錄的專案，會直接進入安全模式。

- Trust Project 信任目前專案。勾選 Trust all projects in … folder 後，改為信任上層目錄，適用於其中沒有更近選擇的子專案。請先確認範圍。可將指標停在名稱上或按 `?` 查看完整路徑。
- Preview in Safe Mode 只將目前專案記為安全預覽，忽略上層核取框。保存失敗也保留預覽，並提示原因。
- **Don't Open 會退出整個工作階段。** 首次詢問頁的 Esc 和兩頁的 Alt+F4 也會要求退出。這些操作都不寫入選擇。取消退出可留在安全預覽。
- 用左右鍵切換三個決定，用 Tab 或 Shift+Tab 移至其他控制項。Enter 和空白鍵只執行焦點所在的操作。開窗、切換勾選或按下這兩鍵後，請停按一秒再以鍵盤確認信任。

未信任時，Project 根節點會顯示 `[untrusted]`。開啟文件後，分頁下方還會顯示安全模式提示。按 Read more 可查看本機說明。允許信任時，按 Trust project… 或用 `Ctrl+Shift+A` 搜尋 Trust Project… 可開啟確認窗。此動作沒有預設快捷鍵，可在 Keymap 設定。小緩衝區等待輸入時不開啟確認窗或說明，須先完成或取消輸入。

- 左右鍵切換 Trust Project 與 Stay in Safe Mode，Tab 也會移到說明。按 Esc 取消，從說明頁按 Esc 回上一頁。取消不改變記錄。
- 從鍵盤開窗後，請停按 Enter 和空白鍵一秒，再以其中一鍵確認信任。每次按這兩鍵都會重新計時，滑鼠與取消不受影響。從信任連結或動作開窗時，只能確認目前專案。長訊息可用上下鍵、Page Up、Page Down、Home 或 End 捲動，尚不支援滾輪。
- 安全模式仍可編輯檔案。已啟用的本機外掛另行授權。選擇信任後，符合條件的 Go、Python 與 Java 分頁會自動連線。選擇安全預覽時不自動連線。可在 [Settings](#在-settings-調整並保存設定) 新增或移除信任位置。若記錄損壞且無法修復，請關閉所有 TraceForge 工作階段，再移走 `%LOCALAPPDATA%\TraceForge\trust.json`。此操作會清除**全部專案**的選擇。

### 瀏覽專案與分頁

- 按 `Alt+1` 聚焦 Project，再按一次收合。也可以點左側資料夾圖示切換顯示。
- 用方向鍵瀏覽、展開或收合。按 Enter 或雙擊開啟檔案。選取檔案後也可按 `F4`（Jump to Source），選取資料夾時這個動作不會展開或收合。按 Escape 回到編輯區，按 `Shift+Escape` 收合有焦點的 Project。
- 用 `Alt+←` 和 `Alt+→` 切換分頁，按 `Ctrl+F4` 關閉分頁。若有修改，請選擇儲存、捨棄或取消。新分頁緊接目前分頁，關閉目前分頁時優先選取左鄰，沒有左鄰時選右鄰。
- 主視窗按 `Alt+F4` 等同點標題列的 X。若有未儲存檔案，可以取消關閉。焦點在 Settings 時只關閉設定視窗，還原未套用的變更。錄製快捷鍵時則會記下 `Alt+F4`。這組 Windows 預設鍵不列在 Keymap 的動作目錄，主視窗內會優先採用目前方案已指定的按鍵。
- 左上角主選單可開啟檔案和儲存全部。選單列出目前方案的第一組快捷鍵，包含外掛的連續鍵。按 Esc 可逐層返回。右上角鍵盤圖示可暫時切換鍵位方案，齒輪可開啟 Settings。右側文件圖示開啟最近檔案。

專案樹僅在展開目錄時讀取下一層。明確指定的根目錄可以是連結。展開其下的子目錄時，工作台會呼叫啟動器使用的 PowerShell 檢查目錄，遇到目錄連結、junction 或無法確認屬性的目錄就停止展開。根目錄無法列舉時，專案樹顯示原因，仍可開啟指定的檔案。這項檢查不限制使用者直接開啟專案外檔案。

### 全域導覽與最近檔案

要搜尋專案檔名或跨檔搜尋文字，請下載 [ripgrep 的 Windows x64 版](https://github.com/BurntSushi/ripgrep/releases)，解壓後把含 `rg.exe` 的目錄加入 PATH。在新開的 PowerShell 執行 `rg --version` 確認，再啟動工作台。列舉包含隱藏檔，遵守忽略規則並排除 `.git`。缺少 rg 時仍可搜尋已開啟檔案的符號、搜尋動作和瀏覽最近檔案。

- 在工作台連按兩次 Shift（須先[安裝模組](#安裝連按-shift-模組)），或點右上角放大鏡開啟 Search Everywhere。All 預設列出目前檔案以外的最近檔案，輸入後搜尋檔案、已開啟文件的符號和動作。同級結果先列類別，再列其他符號和檔案，動作在最後。
- 按 `Ctrl+N` 開啟 Classes。例如已開啟的 Java 文件含有 `public class Hello`，輸入 `hel` 後按 Enter 會跳到 `Hello` 的開頭。Classes 支援 Java 和 Python 的類別。
- 按 `Ctrl+Shift+N` 開啟 Files。可用檔名或相對路徑，例如輸入 `中文` 找到 `src/中文搜尋.txt`。
- 按 `Ctrl+Alt+Shift+N` 開啟 Symbols。輸入函式、方法或類別的名稱，例如 `greet`。符號只比對名稱，不支援 `Hello.main` 形式的限定名稱。
- 按 `Ctrl+Shift+A` 開啟 Actions。搜尋 `Find` 可查看目前快捷鍵。在原窗格無法執行的動作會標示為停用。
- 用 Tab、Shift+Tab 或點擊切換分頁，保留輸入。重新開啟時會全選該分頁上次的查詢。
- 按 `Ctrl+E` 開啟 Recent Files。再按一次或點 Show edited only，只顯示本次編輯過的檔案。用左右鍵切換左側工具視窗與右側最近檔案。
- 工具清單依序列出 Project、已登記的下方工具和啟用中的外掛工具。按 Enter 或點擊整列可聚焦工具。右側顯示目前方案的第一組快捷鍵，解除綁定後仍能開啟。寬度不足時先隱藏鍵位，再視需要截短名稱。
- 在清單用上下鍵循環選取，按 Enter 或點擊開啟。按 Esc 取消並回到原窗格。查詢及最近檔案紀錄只保留在本次工作階段。
- 在 Search Everywhere 或 Recent Files 按 `Alt+F4` 會關閉導覽並要求關閉主視窗，優先於個人鍵位。若取消退出，未儲存的修改會保留，導覽不會重開。只想回到原窗格請按 Esc。

Classes 與 Symbols 的 Open Files 範圍只包含工作台已開啟的檔案，包含專案外分頁和未存內容。跳轉以分頁內容為準，不會自動載入磁碟上的新版本。確認前若分頁內容已變更，請在更新後的清單重新選擇。切換分頁途中若內容又變更，請重新搜尋。符號來自 Emacs 的 imenu，可能漏列或誤判。不支援的文件與索引失敗會分別顯示數量。在 Java 合成案例中，註解與字串含連續 20,200 個 `x` 時索引逾時，改為 130,000 個時，進入 `java-mode` 就發生正規表示式堆疊溢位。尚未支援全專案與 JDK 符號、All Places 或 Go 語法。

在版本 `bd8185b` 的[導覽量測](lisp/sd-leaf-search-perf.md)中，Files 輸入 `u` 命中五萬個檔案，首次完整結果 P95 為 804 毫秒，清空後再次輸入為 132 毫秒。版本 `6598a4d` 在 50 份合成文件都經過編輯後，Symbols 首查一萬個符號的 P95 為 549 毫秒，沿用索引再次查詢為 70 毫秒。畫面尚無選取時，請等結果出現再按 Enter。Text、跨檔取代及 Recent Files 即時篩選尚未提供。

按 `Alt+Tab` 切換應用程式再返回，搜尋彈窗會保留原欄位和選取。按 Esc 或點主視窗的內容可關閉彈窗，點擊仍會生效。拖曳主視窗標題列或按最大化時，本機的 IDEA 2026.3.2 會關閉搜尋彈窗，TraceForge 會保留，尺寸有變動時重新配置。

### 跨檔搜尋

- 按 `Ctrl+Shift+F` 開啟 Find in Files。編輯區已選取的單行文字會帶入查詢欄，否則沿用上次查詢。從 Project 開啟時，Directory 會帶入選取的資料夾或檔案所在目錄。點 In Project 可切回整個專案。
- 例如輸入 `hello`，勾選 File mask，填入 `*.java,*.py,!Test*` 可搜尋 Java 和 Python 檔案並排除檔名以 Test 開頭的檔案。遮罩只接受 ASCII，忽略大小寫。`Cc` 區分查詢大小寫，`W` 限制完整單字，`.*` 使用 ripgrep 的 Rust 正規表示式。
- 在查詢欄按 `Alt+↓` 或點放大鏡可查看最近 30 項查詢，包含空字串。用上下鍵選擇，按 Enter 或單擊套用，游標會移到文字末端。雙擊歷史也只會套用查詢。按 Esc 只收起清單。歷史會暫時占用結果窗格，與 IDEA 的浮動清單不同。
- 在輸入欄按 `Alt+C`、`Alt+W`、`Alt+X`、`Alt+K`，依序切換大小寫、完整單字、正規表示式、檔名遮罩。視窗內這些按鍵優先於個人鍵位。按 `Alt+Shift+Backspace` 可一次關閉四個選項，保留查詢、遮罩文字和搜尋範圍。無命中時也可點清除連結。只搜尋目錄本層時可點連結改搜子目錄。
- 用上下鍵或單擊結果預覽，等結果更新完成後按 Enter 或雙擊跳到該行第一筆命中，按 Esc 取消。查詢和條件只保留在本次工作階段。
- 按 `Ctrl+Enter` 或點 Open in Find Window，會關閉搜尋視窗並依相同條件重新搜尋。工具窗最多保留 10,000 處命中，原文與路徑合計上限為 16 MiB。上下鍵可切換預覽，按 Enter 跳到選取的命中。在結果樹按 `F4`（Jump to Source）可跳到命中位置或開啟選取的檔案。在結果樹或預覽執行 Rerun（預設 `Ctrl+F5`）可重查，改鍵後使用新鍵。
- `Ctrl+Alt+↑` 跳到上一筆，`Ctrl+Alt+↓` 跳到下一筆，以結果樹的選取列為起點，到達首尾不循環。收合 Find 後仍能跳轉，關閉結果分頁後停止。
- [測試結果樹](#執行-go-測試)可見時，這兩個快捷鍵優先巡覽失敗測試。即使沒有失敗項目、到達首尾或定位失敗，也不會改跳搜尋結果。收合測試工具窗後恢復巡覽 Find。可在 Keymap 搜尋 `Previous Occurrence` 與 `Next Occurrence` 改鍵。
- 按 `Alt+3` 聚焦 Find 工具窗，在工具窗內再按一次會收合。首次開啟後，左下方和 `Ctrl+E` 的工具清單會加入 Find。點結果分頁的 × 會取消搜尋並移除入口。可在 Settings 的 Keymap 搜尋 Find 來改鍵。
- 在 Find in Files 按 `Alt+F4` 只關閉這個搜尋視窗。即使歷史清單已展開，也會一次回到原窗格。此鍵優先於個人方案。
- 只搜尋磁碟，請先按 `Ctrl+S` 儲存要納入搜尋的修改。最多列出 100 筆命中，同一行合併顯示，數量後的 `+` 表示還有其他命中。若提示結果不完整，請依底列訊息檢查。檔案超過 4 MiB 或有一行超過 16,384 字元時只預覽命中摘要。

### 在目前檔案尋找與取代

- 按 `Ctrl+F` 或 `Alt+F3` 開啟尋找，`Ctrl+R` 開啟取代。單行選取會填入查詢，多行選取會限制範圍。`Ctrl+Alt+E` 切換選取範圍。
- 在查詢欄按 Enter 或 Shift+Enter 找下一筆或上一筆。到達邊界後依提示再次巡覽才會循環。按 Escape 關閉並回到檔案。也可用 `F3`、`Shift+F3` 或 `Ctrl+L`、`Ctrl+Shift+L` 繼續巡覽。`Ctrl+F3` 尋找游標下的完整單字。
- 點 `Cc` 區分大小寫，`W` 限制完整單字，`.*` 使用 Emacs 正規表示式。例如查詢 `\([0-9]+\)`，取代為 `[\1]`，會把 `42` 改成 `[42]`。不執行取代運算式。
- 展開取代列後，用 Tab 或 Shift+Tab 切換欄位。在取代欄按 Enter 取代目前項目，按 Exclude 排除，按 Include 取消排除。變更搜尋條件、切換文件或在編輯區修改文字會清除排除記錄。重新載入同一檔案或切換主模式時會清除舊選取、範圍和排除記錄，保留查詢、取代文字和焦點，從目前游標重新計數。若用 Emacs 原生命令切到其他文件，請經工作台分頁或 Project 返回重載過的檔案，以恢復尋找列。
- Replace All 會重新檢查整個範圍並略過排除項目。按 Escape 回到編輯區後按一次 `Ctrl+Z` 可復原整批變更。按 `Ctrl+S` 才會儲存全部檔案。
- 兩欄目前只接受單行貼上。長查詢會省略游標兩側的部分文字，全選複製可取得完整內容。計數期間顯示 `…`。背景標記最多顯示前 200 筆，另標示目前項目，取代不受此限制。

### 在 Settings 調整並保存設定

按 `Ctrl+Alt+S`、點右上角齒輪，或從左上角主選單選 File → Settings。左欄可直接輸入英文搜尋字，按 Backspace 退格。右側提供以下設定。

- **Appearance** 可分別選擇 Theme 和 Editor color scheme。切換後立即預覽。
- **Appearance & Behavior → Trusted Locations** 列出已信任的位置。按 Apply 或設定視窗的 OK 才會保存變更。用 Revert changes 捨棄這一頁的變更並重讀磁碟。
  - 點加號或在清單按 `Alt+Insert` 開啟 New Trusted Location。起始焦點在 OK。按兩次 Tab 可輸入完整目錄，按 Shift+Tab 再按 Enter 可用 Windows 選擇器。選好後會全選路徑，直接輸入可取代整段，按 End 可接續輸入。按 Esc 或 Alt+F4 只關閉新增窗。
  - 只接受存在且允許信任的磁碟目錄。這一頁不顯示安全預覽記錄。若新增的目錄曾明確選擇安全預覽，會先詢問是否改為信任。信任範圍包括沒有更近選擇的子目錄。此頁不辨識映射磁碟或接合點，離線磁碟可能使視窗短暫無回應。
  - 點擊或用上下鍵選取一列，以減號或 `Alt+Delete` 移除。移除後若上層仍受信任，專案會繼承該選擇。
- **Editor** 下的 Font 可調整已安裝的字型與點數，Color Scheme 可選編輯器配色。
- **Keymap** 可切換方案。方案旁的齒輪提供 Duplicate，個人副本還可 Rename、Restore Defaults 和 Delete。還原會回到複製時的按鍵。刪除後選用 IDEA 內建方案。
- 點動作搜尋欄後輸入名稱或動作識別碼。點鍵盤圖示可依快捷鍵反查。反查與 Add Keyboard Shortcut 均可從選單直接選擇 Double Shift，無法在按鍵擷取畫面直接連按。雙擊動作列可增加鍵盤或滑鼠組合、移除按鍵或重設。修改唯讀方案前會要求建立個人副本。
- 例如搜尋 `du`，雙擊 Duplicate Line or Selection，選 Add Keyboard Shortcut → Second stroke。依序按 `Ctrl+K`、`Ctrl+D`，為新方案命名，按 OK。重開後這組連續鍵和原本的 `Ctrl+D` 都能複製行。

Apply 會保存設定並保持視窗開啟，OK 會保存並關閉。一般設定頁的 Cancel、Escape 及關閉按鈕會捨棄上次套用以後的變更。擷取按鍵時按 Escape 只取消擷取。

信任位置另存於 `%LOCALAPPDATA%\TraceForge\trust.json`。只變更信任位置時不會寫入一般設定檔。同時修改兩者時，先保存一般設定。若信任保存失敗，視窗會保留草稿並顯示原因。一般設定已保存的部分仍然有效。若有其他視窗變更同一位置，請核對衝突目錄，再按 Revert changes 重新讀取後編輯。

設定保存在 `%LOCALAPPDATA%\TraceForge\settings.json`。載入失敗會顯示原因，保留原檔並使用原有鍵位和外觀。若載入失敗或其他工作階段改過設定，下一次保存前會先在同目錄建立 `settings.json.*.bak`。備份失敗時不寫入。多個工作階段的設定不會自動合併。保存時使用 Emacs 檔案鎖。若其他行程仍占用鎖，會提示位置並保留編輯。持鎖行程結束後可重試。

若舊方案已把 `Ctrl+F`、`Ctrl+E`、`Ctrl+N`、`Ctrl+Shift+N`、`Ctrl+Alt+Shift+N`、`Ctrl+Shift+A`、`Ctrl+Shift+F`、`Alt+3`、`Ctrl+Alt+↑`、`Ctrl+Alt+↓`、`Ctrl+B`、`Ctrl+左鍵`、中鍵、`Alt+F7`、`Ctrl+Alt+F7`、`Ctrl+Alt+B`、`Ctrl+Alt+左鍵`、`Ctrl+Shift+B`、`Ctrl+Shift+左鍵`、`Ctrl+Alt+←`、`Ctrl+Alt+→`、側鍵 4 或側鍵 5 等按鍵指派給同情境的其他動作，啟動會顯示衝突動作與按鍵，保留原設定檔，使用預設方案並略過外掛。請先關閉 TraceForge 並備份設定檔，再移除或改綁衝突的覆寫後重開。也可從預設方案重新設定，保存會取代原有偏好。

### 管理本機外掛

1. 按 `Ctrl+Alt+S`，開啟 Plugins。按搜尋欄旁的齒輪，選 Install Plugin from Disk，指定本機 UTF-8 單檔 `.el` 套件。只接受目前的 Emacs 與內建套件能滿足的相依項目。
2. 檢查來源與版本，確認信任後立即安裝到 `%LOCALAPPDATA%\TraceForge\plugins`。安裝不會執行該程式。外掛啟用後與 Emacs 共用使用者權限，可以讀寫檔案及執行程式，請只安裝信任的內容。
3. 在 Installed 依名稱搜尋。用開關或 Enable、Disable 改變選擇，按 Apply 或 OK，關閉工作台再重新啟動。已啟用的檔案若變動，啟動時會略過，請重新確認信任。載入錯誤可在右側查看。檔案缺失或內容變更時，也能按 Disable 並套用來清除原本的啟用記錄。欄位值變更也須保存後重開。
4. 確認 Uninstall 後會立即移除檔案。用鍵盤觸發時，請在 Settings 底部輸入 `yes` 再按 Enter，按 `Ctrl+G` 可取消。用滑鼠點擊時，請在原生確認窗回答。取消設定會還原上次套用時的偏好，安裝、取代與移除過的檔案不會復原。已載入的程式會保留至本次工作階段結束。
5. 如果外掛導致無法正常啟動，執行 `.\scripts\start.ps1 -NoPlugins`，進入 Plugins 停用有問題的套件。此參數只略過本次載入，單獨使用不更動啟用清單。

外掛在載入時呼叫一次 `traceforge-plugins-register`。以下範例存成 `inspector.el`。啟用後，可從主選單 Tools → Inspector、右側工具入口或 `Ctrl+K` 接 `Ctrl+J` 開啟。按 `Shift+Escape` 收合。到 Plugins 選 inspector 可修改 Title。

```elisp
;;; inspector.el --- 顯示自訂標題 -*- lexical-binding: t; -*-
;; Version: 1.0
;; Package-Requires: ((emacs "30"))
;;; Code:
(defun inspector-open ()
  "切換右側的範例工具窗。"
  (interactive)
  (let ((buffer (get-buffer-create "*Inspector*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (traceforge-plugins-value "inspector" "Title"))
        (special-mode)))
    (traceforge-workbench-toggle-tool "Inspector" buffer)))

(traceforge-plugins-register
 '(:actions (("Inspector.Open" inspector-open (:keys ("C-k C-j"))))
   :menu (("Inspector" "Inspector.Open"))
   :tools (("Inspector" right "Inspector.Open"))
   :fields (("Title" string "Inspector"))))
;;; inspector.el ends here
```

動作識別碼與快捷鍵必須避開同情境的衝突。選單與工具窗只能引用同一外掛登記的動作。工具窗可選 `left` 或 `right`，一次顯示一個，左側與 Project 共用位置。要更新內容並保持顯示時用 `traceforge-workbench-show-tool`。欄位可用 `string`、`boolean`（`t` 或 `:false`）及 `choice`（預設字串後面列出可選字串）。

### 使用與調整快捷鍵

編輯檔案時，`Ctrl+C/X/V` 複製、剪下、貼上，`Ctrl+A` 全選，`Ctrl+Z` 復原，`Ctrl+Shift+Z` 重做，`Ctrl+D` 複製行或選取，`Ctrl+Y` 刪除行。

若模組使用[整批編輯](lisp/sd-leaf-edit-batch.md)修改多份文件，可在其中任一份用復原或重做一起處理。若另一份文件還有後續修改，先到那份文件撤回後續修改。關閉、重新載入文件或清除復原紀錄後，該批次無法再一起復原。

Java 分頁預設一層縮排 4 個空格，Tab 顯示寬度為 4 欄。檔案前 500 行中，以 Tab 開頭的縮排行比空格多時，按 Enter 或 Tab 縮排會使用 Tab。空白行和去掉縮排後以星號開頭的行不計。狀態列顯示 `Spaces` 或 `Tab`。開檔前模式掛鉤或外掛已設定的區域值優先。

工作台在重讀檔案、格式化改動文字，或成功復原與重做後，會重新判斷目前 Java 分頁的縮排方式。開檔本身不轉換縮排。尚未偵測空格寬度或讀取專案縮排設定，續行縮排也尚未與 IDEA 預設的 8 欄核對。

同一份文件一次實際修改達 32 處時，整批編輯會合併變更通知。連續做大量修改時，復原紀錄可能占用更多記憶體。TraceForge 會在復原與重做期間暫時放寬紀錄大小限制，結束後恢復原值。已清除的紀錄無法找回。

載入整批編輯後，單檔復原或重做若遇到變更掛鉤報錯，會先完成該次操作，再顯示錯誤。請先確認畫面內容，再決定是否繼續。跨檔操作遇到相同錯誤時，會撤回這次操作。

`Shift+Enter` 和 `Ctrl+Alt+Enter` 在目前行下方或上方插入新行，`Ctrl+Shift+J` 合併下一行，`Ctrl+/` 切換行註解。Java 採第一欄註解，其他語言依 Emacs 主模式處理。
`Ctrl+S` 會儲存這個工作階段所有已修改的檔案，包含專案外開啟的檔案。

全選後直接打字會取代反白，按 End 解除反白後再輸入可接續原文。搜尋欄自動選取上次的查詢時也適用。

選取文字後，按 Left 跳到選取開頭，按 Right 跳到結尾，兩者都會解除反白。從哪一端開始選都一樣。以 Ctrl+F 的查詢欄為例，全選 `ab` 後按 Left，再輸入 `x`，會得到 `xab`。按住 Shift 再按左右鍵則會調整選取。已用 Windows 桌面工具驗證跨行選取、Ctrl+F、Files 與 Trusted Locations 的路徑欄。Recent Files 的左右鍵仍切換欄位。由右至左文字尚未驗證。已在 Windows 桌面實測，從 Settings 回到編輯區，或按 Alt+Tab 回到 Files，輸入文字仍會取代原選取。

檔內尋找命中後按 Esc，直接輸入會取代命中。先按 End 再輸入會保留原文。已在 Windows 桌面實測，在 `isolated first open test` 尋找 `is`，按 Esc、End 再輸入 `x`，結果為 `isolated first open testx`。

在預設選取設定下，用一般字元、原生換行或 Java 模式的 `# { } / * ; , : ( )` 取代反白後，按一次 Ctrl+Z 即可還原原文。已在 Windows 桌面實測全選後連續輸入 `xyz`、按 Enter 換行、注音一次提交「中文」、滑鼠選取後輸入，以及 Files 查詢欄改寫 `ch`。連續輸入依 Emacs 的合併上限分組，不同輸入命令分開復原。例如在 Java 全選後輸入 `x(`，第一次復原剩下 `x`，第二次還原原文。其他主模式自訂的輸入命令沿用原生行為。復原後不保證恢復原反白，本機 IDEA 在全選後輸入再復原時會恢復反白。

本機 IDEA 在編輯區全選或複製整行後會保留原來的游標位置。TraceForge 使用 Emacs 的文字選取，游標會移到選取末端，畫面可能隨之捲動。按 End 時兩者所在的行可能不同。沒有選取時按 Ctrl+C 複製整行，再按 Left，TraceForge 會移到行首。這個連續操作在本機 IDEA 的結果尚未確認。

尚未保存設定時使用 IDEA · Windows copy。以 `M-x traceforge-actions-select` 切換方案。也可以用 `M-:` 逐行執行以下範例。Emacs 的 `M` 對應 Alt，`C` 對應 Ctrl。直接修改不會自動寫入設定檔。若要保留，開啟 Settings 後按 OK。

```elisp
(traceforge-actions-copy "我的方案")
(traceforge-actions-bind "EditorDuplicate" '("C-d" "C-k C-d"))
(traceforge-actions-find "C-k C-d")
(traceforge-actions-reset "EditorDuplicate")
```

已註冊的動作才會套用方案。基本補全已套用個人覆寫。Git 等功能須等對應命令註冊後才生效。編輯區內原生 `C-x`、`C-c` 前綴會被取代。用 `M-x traceforge-actions-mode` 暫時關閉或重新開啟整個鍵位層。

### 預覽外觀

目前可在 Emacs 用 `M-:` 執行下列任一行。前兩行可連續預覽。確認會保留當次工作階段的選擇，取消會還原最初的設定。重新啟動後以最後保存的設定為準。

```elisp
(traceforge-appearance-preview '(:theme "Islands Light" :scheme "Light"))
(traceforge-appearance-preview '(:font "Consolas" :size 12))
(traceforge-appearance-confirm)
(traceforge-appearance-cancel)
```

介面主題可選 Islands Dark 或 Islands Light。編輯器另可獨立選擇 Darcula-Aery、Islands Dark 或 Light。起始字型依序選用已安裝的 JetBrains Mono、Consolas 或 Emacs 預設字型。

### 啟動選項

- `-Project` 接受既有目錄，預設為目前目錄。`-File` 接受既有檔案。專案外的檔案請用完整絕對路徑。
- 指定 `-EmacsHome` 時只使用該安裝。省略時先找專用的 31.1，再找 PATH。啟動器檢查檔案主版本，請自行確認來源為正式版。
- 請在 PATH 使用可信的完整目錄。啟動器尋找 Emacs 和工作台初始化 Emacs 的 `exec-path` 時，只保留含磁碟機與根分隔符或完整 UNC 共用名稱的目錄，順序不變。空項目、`.` 和相對目錄都會略過。若你直接指定專案內的完整目錄，仍會使用該目錄。此限制不改寫 PATH，也不控制子程式自行尋找工具的方式。
- 結束碼 0 表示已建立行程。初始化錯誤會顯示在 Emacs 視窗。
- 使用 `-Q` 與專用初始化目錄，不載入既有 Emacs 設定。啟動時停用專案目錄和檔案區域設定。這不提供執行不可信程式碼的沙箱。
- 首次啟動、快取涵蓋的原始碼或 Emacs 版本變更時，會先編譯 26 個核心模組、兩個測試模組及五個 Git 模組，啟動時間較長。後續啟動會驗證並重用同一組位元組碼。啟動時載入 Git 查詢介面，勾選和提交相關模組、Go 測試事件與結果樹等到需要時才載入。工作階段中若安裝檔或快取失效，請依提示重新啟動。安裝與快取目錄都必須可信。
- 位元組碼快取位於 `%LOCALAPPDATA%\TraceForge\cache\byte-code\`。編譯失敗、逾時或快取損壞時會改用整組原始碼，可在 `*Messages*` 查看原因。舊版本快取會保留。如需釋放空間或重建損壞的快取，請先關閉所有 TraceForge 視窗，再刪除 `byte-code` 資料夾。

### 驗證啟動

[Java 語言服務安裝測試](tests/jdtls-install.ps1) 已通過 18 項，[Python 語言服務安裝測試](tests/basedpyright-install.ps1) 已通過 15 項。重跑時只用本機測試封裝，暫存目錄須允許建立接合點。

```powershell
pwsh -NoProfile -File .\tests\workspace-paths.ps1
pwsh -NoProfile -File .\tests\edit-paths.ps1
pwsh -NoProfile -File .\tests\jdtls-install.ps1
pwsh -NoProfile -File .\tests\basedpyright-install.ps1
```

先依[安裝 Go 編輯套件](#安裝-go-編輯套件)準備 go-mode 1.6.0。Run 工具窗測試、啟動測試、Go 編輯測試、Go 模組目錄測試、語言服務測試、自動啟動測試與啟動量測都需要這份本機套件。請在桌面工作階段執行下列指令。測試會在暫存目錄建立專案，開啟原生視窗並自動退出。若使用其他安裝目錄，請加入 `-EmacsHome`。

```powershell
pwsh -NoProfile -File .\tests\launch.ps1
```

以批次模式驗證鍵位、文字編輯、本機擴充、專案信任選擇、文件符號和文字搜尋。文字搜尋測試需要 PATH 中的 rg.exe。系統字碼頁為 950 時，若暫存目錄所在磁碟區無法為含 `😀` 的測試目錄提供可用短名，會略過對應的實機搜尋案例。

```powershell
& "$env:LOCALAPPDATA\TraceForge\emacs-31.1\bin\emacs.exe" -Q --batch --eval "(setq load-prefer-newer t)" -L lisp -l tests/actions.el -l tests/editing.el -l tests/edit-batch.el -l tests/imports-java.el -l tests/imports-go.el -l tests/plugins.el -l tests/trust.el -l tests/symbols.el -l tests/text-search.el -f ert-run-tests-batch-and-exit
```

若採用上述 31.1 專用安裝目錄，可在儲存庫根目錄執行外觀、工作台、Go 編輯、Go 模組目錄、語言服務、自動啟動、語言服務查詢、文件跳轉、位置清單、專案用法、程式開發、問題清單、專案信任提示、Find 工具窗、檔內尋找、共用彈窗、全域導覽、命中預覽、跨檔搜尋和設定測試。全域導覽、Find 工具窗、跨檔搜尋和純 Java 來源目錄涵蓋測試需要 PATH 中的 rg.exe。兩項實機路徑案例需要 Windows 系統字碼頁 950，並分別要求暫存目錄所在磁碟區可為含 `😀` 與 `𠮷` 的目錄提供可用短名，或短名仍含 `caféx`。環境不符時會略過對應案例，整組回傳非零結束碼。測試會另開原生視窗，完成後自動關閉。測試紀錄會寫到暫存目錄。

請使用 PowerShell 7.6 以上版本。編輯路徑、共用及各語言的工作區測試會使用目前版本的 PowerShell 查詢路徑。編輯路徑測試還需要暫存磁碟支援硬連結。Java 工作區與服務測試使用模擬檔案及 PowerShell 測試伺服器，無須安裝 JDK 或 JDT LS。Go 服務測試使用 PowerShell 模擬伺服器，無須安裝 gopls。Python 工作區、Python 服務及自動啟動測試需要 `%ProgramFiles%\nodejs\node.exe` 20.13.1 以上。測試使用本機模擬服務，無須安裝 basedpyright。暫存目錄須允許建立接合點。若磁碟區未提供短檔名，相關案例會略過，整組回傳非零結束碼。

```powershell
$env:TRACEFORGE_SHELL = Join-Path $PSHOME 'pwsh.exe'
foreach ($suite in 'appearance', 'workbench', 'workspace', 'edit-paths', 'go', 'go-workspace', 'go-lsp', 'service', 'python-workspace', 'python-lsp', 'java-workspace', 'java-lsp', 'java-source', 'maven', 'maven-prepare', 'lsp', 'lsp-query', 'edit-response', 'edit-targets', 'workspace-edit', 'reformat', 'optimize-imports', 'java-coverage', 'rename', 'navigation', 'locations', 'usages', 'code', 'problems', 'trust-ui', 'find-window', 'find', 'popup', 'search', 'text-preview', 'find-in-path', 'settings') {
    $env:TF_ERT_LOG = Join-Path $env:TEMP ("TraceForge-ert-" + [guid]::NewGuid() + ".txt")
    & "$env:LOCALAPPDATA\TraceForge\emacs-31.1\bin\emacs.exe" -Q --eval "(setq load-prefer-newer t)" --init-directory "$env:LOCALAPPDATA\TraceForge\test-user" -L lisp -l "tests/$suite.el"
    Get-Content -LiteralPath $env:TF_ERT_LOG -Encoding utf8
}
```

[Back to top](#quick-navigation)

---

## 目錄結構

- [工作台設計](docs/bd-forest-ide.md) 列出各主題、程式範圍與對照版本。
- [工作區啟動](scripts/sd-leaf-launch.md) 說明啟動器與初始化的責任。
- [設定](lisp/sd-leaf-settings.md) 管理設定頁、預覽、還原與保存。[設定測試](tests/settings.el) 使用暫存目錄。
- [本機擴充](lisp/sd-leaf-plugins.md) 管理安裝、權限確認、啟用選擇及登記。[外掛測試](tests/plugins.el) 使用隔離的套件目錄。
- [專案信任選擇](lisp/sd-leaf-trust.md) 已通過 [41 項測試](tests/trust.el)，包含可記錄的目錄範圍、兩個 Emacs 行程同時保存、唯讀檔案、撤銷後中止及損壞記錄。模組提供依原始記錄核對變更的介面，若另一個工作階段已為相同目錄選擇不同結果，會拒絕整批變更並列出衝突目錄。模組在專用目錄的 `trust.json` 記錄目錄選擇，子目錄的選擇優先。工作台會在首次詢問流程開始後啟用語言服務協調器。記錄只表示使用者的選擇，執行程式前仍需檢查實際路徑。已啟用的本機外掛另行授權，可使用目前的使用者權限。
  - 上次解鎖失敗時，同一工作階段仍可再保存或撤銷。Windows 改名覆寫時不保證原子性，其他工作階段可能短暫讀不到記錄。若改名失敗且舊檔已消失，會提示含未套用變更的完整暫存檔路徑。行程中斷時可能只留下暫存檔而沒有提示。模組不會自動載入暫存檔，手動復原前請先比對後續保存的內容，以免覆蓋新記錄。
- [專案信任提示](lisp/sd-leaf-trust-ui.md) 已通過 [60 項 GUI 測試](tests/trust-ui.el)。確認窗保存信任期間及報錯時，不提供本次信任的識別子。撤銷後重新信任會產生新識別子。在 Windows 獨立工作台以滑鼠和鍵盤驗證兩種主題、窄窗、最小化還原、說明與模擬的長錯誤。從取代欄開窗，取消或成功保存後都能繼續輸入。從動作搜尋連續送出六次 Enter，確認窗仍在且沒有寫入選擇，未做實體長按驗收。圖示、按鈕形狀、焦點框和內文仍與 IDEA 有差異。

  啟動器在還原設定和處理本機外掛後才要求首次詢問。用獨立設定目錄實測損壞的設定不妨礙首次詢問，Esc 退出沒有寫入選擇。另以淺色主題選擇安全預覽後，用方向鍵和 Enter 從 Project 開檔。重開後能用自訂雙段快捷鍵叫出確認窗，信任該專案後再重開，警告與首次詢問都不再出現。在獨立的工作階段以桌面工具核對 637 × 180 的三個選項、上層勾選、兩種主題的焦點外框、長中文路徑和模擬保存失敗。已確認重開後沿用上層信任或目前專案的安全預覽。從說明頁按 Alt+F4 可退出，點 Don't Open 後取消存檔詢問可保留未存文件和安全提示。Tab 略過 IDEA 實測中兩處看不到焦點的位置。未提供 Defender 選項或單獨信任外部檔案的操作。
- [工作台](lisp/sd-leaf-workbench.md) 管理工具列、專案樹、分頁與焦點。背景開檔保留原分頁和尋找列，暫開分頁第一次顯示後不再自動清理。在 Windows Emacs 31.1 上，工作台的原始碼與嚴格編譯版均通過[原生視窗測試](tests/workbench.el)。
  模組可用 `traceforge-workbench-set-notice` 設定專案根後綴與文件提示列，傳入兩個 `nil` 即清除。已在隔離的 IDEA 2026.3.2 安全模式與 Windows Emacs 測試視窗核對順序，從上到下依序為分頁、提示、尋找或取代欄、正文。已實測拖曳提示空白處不會改變欄高，點擊測試按鈕可清除提示。自動測試核對重繪前的空間、最終欄高與捲動位置。另以桌面實測在切離文件期間新增或調整提示，切回後無需按鍵，取代欄沒有重疊或殘影。視窗過小時收合輸入列並保留提示。[啟動量測](scripts/sd-leaf-launch-perf.md)包含沿用安全預覽的情況，未單獨量測提示列或首次詢問窗。
- [位置清單](lisp/sd-leaf-locations.md) 提供游標旁的候選位置和程式碼摘要。[清單測試](tests/locations.el) 核對範圍、欄位編碼、選取和焦點。
- [專案用法](lisp/sd-leaf-usages.md) 將語言服務回覆分批轉為 Find 結果。[用法測試](tests/usages.el) 核對去重、範圍、截斷、預覽與跳轉。
- [程式開發](lisp/sd-leaf-code.md) 提供符號重新命名、快速修正、格式化、整理匯入、基本補全、快速文件、參數提示、宣告、用法、實作、型別宣告、錯誤導覽、返回與前進。[程式導覽測試](tests/code.el) 核對動作、選單、按鍵、取消和提示。
- [Problems 工具窗](lisp/sd-leaf-problems.md) 利用 Flymake 現有的診斷列出目前分頁的問題。[問題清單測試](tests/problems.el) 核對更新、複製、定位和收合。
- [語言服務查詢](lisp/sd-leaf-lsp-query.md) 發送非同步查詢並略過過期回覆。呼叫端可觀察查詢是否失效，也能只取消自己的查詢。已通過 [156 項查詢測試](tests/lsp-query.el)，涵蓋服務狀態、位置編碼、路徑格式、取消與失效通知。已在 Windows Emacs 31.1 以 Go、Python、純 Java 範例查詢改名範圍與跨檔修改建議。另以 JDT LS 查詢 Java 來源目錄。這些查詢均未改動已開分頁的文字與修改狀態。
- [文件跳轉](lisp/sd-leaf-navigation.md) 管理導覽紀錄與分頁定位。[導覽測試](tests/navigation.el) 核對游標、選取、捲動和唯讀狀態。
- [文件符號](lisp/sd-leaf-symbols.md) 讀取已開啟檔案的 imenu 索引。[符號測試](tests/symbols.el) 核對位置與快取。
- [文字搜尋](lisp/sd-leaf-text-search.md) 使用 ripgrep 非同步搜尋磁碟檔案。支援單行查詢、完整單字、Rust 正規式與 ASCII 檔名篩選。呼叫端可選擇納入遭忽略的檔案或每檔只取首個命中行。預設遵守忽略規則並傳回所有命中行。查詢可限制保留的原文與完整路徑總容量，放不下整列時停止並回報截斷。[文字搜尋測試](tests/text-search.el) 核對路徑、命中範圍、取消、截斷與錯誤回報。
- [命中預覽](lisp/sd-leaf-text-preview.md) 顯示唯讀原文或摘要，開檔前後核對命中位置。[預覽測試](tests/text-preview.el) 驗證獨立快取、檔案編碼、大小限制與未儲存修改。
- [共用彈窗](lisp/sd-leaf-popup.md) 管理導覽、跨檔搜尋與信任提示的大小、焦點和按鍵攔截。一般彈窗與保留編輯模式在切換視窗時都會保留欄位中的反白。保留編輯模式還能讓輸入欄在點擊背景或最小化時維持開啟。[彈窗測試](tests/popup.el) 驗證開關、按鍵轉送、替換、縮放及錯誤清理。
  終端機的關閉確認使用共用的雙按鈕彈窗，可用方向鍵切換選項、Enter 確認或 Esc 取消。
  需要明確回應時，可在顯示時提供專用鍵位表。此時同一 Emacs 終端的其他視窗暫停一般操作，仍可回應存檔詢問。已在 Windows 以測試命令確認背景點擊無效，最小化後還原可立即按 Enter，取消退出會保留彈窗和未存內容。信任確認窗已使用此模式。一般模式下，兩種搜尋彈窗仍能快速輸入、互相取代、點外關閉及最小化收合。
- [Find 工具窗](lisp/sd-leaf-find-window.md) 提供 Alt+3、空白頁的搜尋連結、結果樹、工具列、重查與唯讀預覽。可接收其他模組的查詢結果，分批建樹。外部結果優先預覽已開啟文件的未儲存內容，文字搜尋仍預覽磁碟內容。由啟動器在 Find in Files 之前啟用，使用 `-NoPlugins` 時仍可使用。[工具窗測試](tests/find-window.el) 驗證入口、焦點、按鍵、欄位對齊、縮放、非同步回覆、跳轉及資源清理。
- [跨檔搜尋](lisp/sd-leaf-find-in-path.md) 提供 Find in Files 視窗。按 `Ctrl+Shift+F` 可在專案或指定目錄搜尋、預覽與跳轉。[跨檔搜尋測試](tests/find-in-path.el) 驗證查詢歷史、篩選、取消、部分結果、鍵鼠操作與開檔前後的文字核對。
- [全域導覽](lisp/sd-leaf-search.md) 管理 Search Everywhere 和 Recent Files。[導覽測試](tests/search.el) 在原生視窗執行。
- [檔內尋找](lisp/sd-leaf-find.md) 管理搜尋、選取與取代。[尋找測試](tests/find.el) 在原生視窗執行。
- [動作與快捷鍵](lisp/sd-leaf-actions.md) 管理工作階段的按鍵與情境，已通過 [92 項測試](tests/actions.el)。[文字編輯](lisp/sd-leaf-editing.md) 提供剪貼、行操作與儲存。
- [整批編輯](lisp/sd-leaf-edit-batch.md) 在記憶體中核對、修改及復原多份文件。[測試](tests/edit-batch.el) 涵蓋中途取消、跨檔復原與重做。
- [編輯回應驗證](lisp/sd-leaf-edit-response.md) 核對語言服務回覆的目標、版本與修改範圍。[測試](tests/edit-response.el) 涵蓋不同欄位編碼、混合換行與過期快照。
- [背景目標準備](lisp/sd-leaf-edit-targets.md) 在工作台背景開啟文件，核對同一服務並清理暫開分頁。[測試](tests/edit-targets.el) 涵蓋分批準備、逾時、取消與保留草稿。
- [語言服務編輯](lisp/sd-leaf-workspace-edit.md) 依分頁快照決定是否重查修改建議，在記憶體中整批套用。[測試](tests/workspace-edit.el) 涵蓋跨檔修改、失效、取消和復原。
- [整理匯入](lisp/sd-leaf-optimize-imports.md)通過 25 項[原生視窗測試](tests/optimize-imports.el)、65 項 [Java 檢查](tests/imports-java.el)及 61 項 [Go 檢查](tests/imports-go.el)。以隔離的 Windows Emacs 31.1 工作台模擬 [Ctrl+Alt+O](#整理匯入)，確認 gopls 和 JDT LS 都能取消後重試，保留正文選區，一次復原與重做。basedpyright 未提供修改。三者的磁碟原文均未變動。[200 筆匯入只留 1 筆的量測](lisp/sd-leaf-optimize-imports-perf.md)共 10 輪，工作台最長單次處理為 29.507 毫秒，等待服務另計。
- [程式碼格式化](lisp/sd-leaf-reformat.md) 已通過 34 項[原生視窗測試](tests/reformat.el)。在 Windows Emacs 31.1 的隔離工作台以模擬按鍵驗證 [Ctrl+Alt+L](#格式化程式碼)。gopls 和 JDT LS 都能取消後重試全檔格式化。純 Java 另測試整行、從行中開始及 Tab 縮排選段。五例都能一次復原、重做，磁碟原文不變。Go 選段和 Python 全檔、選段都會提示不支援，未送出格式化要求。主選單和動作搜尋保留選區的測試使用模擬服務。[2,000 行格式化量測](lisp/sd-leaf-reformat-perf.md)共 52 輪，全部能復原、重做及再次復原。111 個受限區間最長 146.387 毫秒，出現在合成選段套用。實體鍵盤和四款 IDE 的並排操作尚未驗收。
- [快速修正重查](lisp/sd-leaf-fix-recheck.md) 可在背景準備未開啟的目標，再向語言服務確認完整修改是否相同。[54 項原生視窗測試](tests/fix-recheck.el) 使用模擬服務回覆。
- [符號改名效能](lisp/sd-leaf-rename-perf.md) 在 Windows Emacs 31.1、Go 1.27.3 與 gopls 0.22.0，以 [PowerShell 腳本](lisp/benchmark-rename.ps1) 指定 `-Go`、`-Gopls` 完整路徑執行。版本 `3a908c7` 的 25 輪測試每輪修改 32 份文件共 96 處。最大同步停頓 106.563 毫秒，從按鍵到完成最長 2.420 秒。每檔 300 行且大多是註解，結果不能推及大型文件、Python 或 Java。
- [純 Java 來源目錄涵蓋](lisp/sd-leaf-java-coverage.md) 在改名前搜尋含舊名稱的文件，必要時讓服務在背景辨認其他來源目錄。[測試](tests/java-coverage.el) 涵蓋多個來源目錄、未儲存分頁、搜尋不完整及中止清理。
- [快速修正](lisp/sd-leaf-quick-fix.md) 在游標旁列出語言服務的建議。[102 輪量測](lisp/sd-leaf-quick-fix-perf.md)中，已開啟目標的合成跨檔修正最長同步區間為 65.512 毫秒，背景開檔為 124.541 毫秒。實際 Java 背景開檔只量一次，最長同步區間為 89.928 毫秒。完整操作還須等候服務及路徑檢查。[98 項測試](tests/quick-fix.el) 核對背景開檔與重查、跨檔修改、補查、篩選、鍵盤與滑鼠選取、取消、逾時、過期回覆與修改。另在三種語言的錯誤標示出現後，從行首按下模擬的 Alt+Enter，均能選取同一行其他位置的建議，套用後可復原及重做。Windows Emacs 31.1 以啟動器副本和合成按鍵驗證 Go 補上 `fmt` 匯入、Python 加入指定診斷的忽略註解、純 Java 解析並匯入 `java.util.List`。三者都通過連按、查詢期間取消、復原、重做及磁碟原文核對。另以 Shift 加方向鍵及模擬拖曳事件選取文字，確認可保留未儲存內容。Go 驗證動作搜尋，Java 驗證解析期間取消。在 Go 與純 Java 合成專案，另以模擬按鍵要求在另一個分頁新增方法。兩者都能在檢查路徑時按 Esc 取消，再重新查詢並套用同一建議。修改後焦點和游標留在來源，切到提示的分頁後可復原、重做，保留原有草稿，磁碟內容不變。另測試目標尚未開啟的情況。Go 和純 Java 都能在背景開檔後重查時按 Esc 取消，暫開分頁隨即關閉。再次選取後兩次修改相同，Go 版本均為 0，Java 均未指定版本。套用後焦點仍在來源，新開的目標分頁有未儲存的修改，可復原與重做，磁碟原文不變。以上跨檔實測都只改另一份文件。Python 尚未以實際服務驗證跨檔快速修正。快速修正同時修改兩份文件的案例僅以原生視窗自動測試和模擬服務回覆驗證。實體鍵盤（含數字鍵盤）、實體滑鼠與四款 IDE 的並排操作尚未驗收。
- [符號重新命名](lisp/sd-leaf-rename.md) 提供原地名稱欄與整批套用流程。[43 項測試](tests/rename.el) 核對連續按鍵、焦點、取消與修改。可從[工作台](#重新命名符號)按 Shift+F6 啟動。在 Windows Emacs 31.1 以啟動器副本、隔離範例及合成按鍵驗證 Go、Python、純 Java、離線 Maven 與 Gradle 的跨檔改名。五組都確認整批復原、重做及磁碟原文不變。另以 Go 確認選單事件和動作搜尋可開啟改名欄，等候修改時按 Esc 可取消。在改名欄輸入後，向主視窗送出合成側鍵 4 事件，已確認欄位關閉並返回上一份檔案。尚待實機目視確認深淺主題的邊框與裁切、欄位加寬是否閃動，以及實體鍵盤注音選字的 Enter 是否會誤送改名。輸入期間不會同步預覽其他用法。沒有候選名稱、預覽與衝突選項，不額外更新註解或字串。需要同時改檔名的 Java 公開類別會遭拒。純 Java 在核對來源目錄時可能取代快速文件查詢。三個來源目錄、四份文件的隔離樣本中，從開始核對到套用完成首次約 10.8 秒，其中約 7.8 秒用於核對目錄。
- [外觀模組](lisp/sd-leaf-appearance.md) 管理字型、配色與預覽。警告圖示、文字與連結採用本機 IDEA Islands 主題的配色。已在 Windows 測試提示列上確認三者跟隨介面主題預覽與取消，編輯器仍保留原配色。[外觀測試](tests/appearance.el) 以原生視窗驗證 Emacs 顯示屬性。
- [語言服務自動啟動](lisp/sd-leaf-lsp.md) 已通過 [137 項測試](tests/lsp.el)。已連線的來源分頁可要求核對指定背景分頁是否由同一服務接管。第一次需要服務時會分次載入相依套件。切換分頁後等候 0.2 秒，優先檢查目前的 Go、Python 或 Java 分頁，再相隔 0.5 秒逐一檢查未儲存的其他支援分頁。本視窗信任狀態或位置記錄變更時立即停止服務，再依新選擇重新檢查。其他視窗的變更不保證即時生效。
- [編輯路徑檢查](lisp/sd-leaf-edit-paths.md) 每批最多核對 32 份文件，遇到接合點、硬連結或遺失檔案時拒絕整批。重新命名經背景目標準備及語言服務編輯核對路徑。實測 32 檔、編碼後 29,940 字元的清單通過路徑檢查，但本機 Emacs 31.1 無法讀取其中一個完整路徑長 270 字元的檔案。背景開檔會再核對讀寫能力。
- [工作區檢查](lisp/sd-leaf-workspace.md)可在文件忙碌時保留既有檢查，並讓呼叫端只取消自己的要求。[測試](tests/workspace.el)涵蓋忙碌、重試和跨分頁取消。
- [共用服務](lisp/sd-leaf-service.md)按語言與工作區管理 Eglot 連線。[服務測試](tests/service.el)核對同一目錄的兩種語言分別取得已核准的工具，信任結束後不再提供工具資料。
- [Python 工作區](lisp/sd-leaf-python-workspace.md)與 [Python 服務](lisp/sd-leaf-python-lsp.md)按需載入。[工作區測試](tests/python-workspace.el)核對設定檔、套件目錄、版本與工具路徑。[服務測試](tests/python-lsp.el)核對環境、設定回覆、診斷與共用連線。
- [Maven 與 Gradle 操作](lisp/sd-leaf-maven.md)通過 [124 項 GUI 測試](tests/maven.el)，以替身模擬工作區檢查與 Java 服務，核對提示、確認、滾輪捲動、信任變更、動作搜尋和鍵位。
- [Run 工具窗](lisp/sd-leaf-run.md)在手動執行 Maven 主類別時才載入[執行準備](lisp/sd-leaf-maven-prepare.md)、[建置請求](lisp/sd-leaf-maven-requests.md)與[執行路徑](lisp/sd-leaf-maven-paths.md)。[準備測試](tests/maven-prepare.el)涵蓋許可、同步、撤權、取消和啟動前檢查，原始碼與嚴格編譯版各通過 37 項。
- [Python 測試設定](lisp/sd-leaf-test-python.md)與 [Go 測試設定](lisp/sd-leaf-test-go.md)選取測試並定位來源。[測試分頁](lisp/sd-leaf-test-tab.md)接收程序輸出，交給 [Go 測試事件](lisp/sd-leaf-test-go-events.md)解析，再更新[結果樹與輸出](lisp/sd-leaf-tests.md)。
- [Java 工作區](lisp/sd-leaf-java-workspace.md)與 [Java 服務](lisp/sd-leaf-java-lsp.md)按需載入。[工作區測試](tests/java-workspace.el)核對建置標記與工具位置。[服務測試](tests/java-lsp.el)核對啟動命令、設定封包、診斷、快取互斥及重連。[類別原始碼測試](tests/java-source.el)核對位置辨識、檔名、容量限制、快取與失敗處理。
- [Go 編輯](lisp/sd-leaf-go.md) 在開檔時啟用指定套件。[編輯測試](tests/go.el) 核對語法、鍵位與外部程式呼叫。
- [Go 模組目錄檢查](lisp/sd-leaf-go-workspace.md) 已接入開檔流程。只在已信任的工作台處理專案內的本機 Go 檔案，查詢期間可繼續編輯。專案內有安全預覽記錄，或來源目錄到專案根之間有 `go.work` 時，不提供模組目錄。透過接合點、符號連結或替代磁碟機記錄的預覽，不會自動套用到其實際位置。檢查範圍不含其他來源檔與外部相依套件。
- 檢查成功時，回呼結果依序包含模組目錄、gopls 及 Go 完整路徑。檢查不執行工具。預設先找 `%USERPROFILE%\go\bin\gopls.exe` 和 `%ProgramFiles%\Go\bin\go.exe`。後者或其上層目錄不存在時才查 `%USERPROFILE%\scoop\apps\go\current`，只接受指向同層數字版本目錄的接合點。
- 可用 `TRACEFORGE_GOPLS` 與 `TRACEFORGE_GO` 指定 `gopls.exe` 和 `bin\go.exe` 的完整長路徑。非空值不合規時會停止查詢。不從 PATH 搜尋，不接受工具路徑中的分號、短名、連結或專案內的工具。開啟 Go 發行目錄作為專案時，須另備外部的 Go。僅支援 Windows x64 的發行配置，會檢查 `src` 目錄與 `pkg\tool\windows_amd64\compile.exe`。不驗證程式內容或來源，請只使用自己信任的安裝目錄。
- [啟動測試](tests/launch.ps1)已通過，測試使用 [GUI 探針](tests/launch-probe.el)核對原生視窗。已確認啟動時不載入 Gradle 執行設定、Go 測試事件與結果樹。
- 本機設定、套件、備份與快取在 `%LOCALAPPDATA%\TraceForge\` 下。

Git Repository 不儲存：

- Language Server Workspace Cache。
- Emacs 自動產生的暫存檔。
- Markdown Preview 暫存輸出。
- 使用者本機絕對路徑。
- Token、Credential 或其他機密資料。

[Back to top](#quick-navigation)

---

## 診斷

規劃提供 `.\scripts\doctor.ps1` 與 `M-x traceforge-doctor`，檢查核心依賴與 LSP 狀態。輸出範例：

```text
TraceForge Environment Check

Platform
[OK] Windows 11
[OK] Emacs GUI

Core
[OK] Git
[OK] ripgrep
[OK] Eglot
[OK] Magit

Language Servers
[OK] Go / gopls
[OK] Java / jdtls
[WARN] Python / basedpyright missing

Documentation
[OK] Pandoc
[OK] Node.js
[OK] Mermaid.js

Status: Ready
```

- 診斷結果應區分：Critical Error、Optional Dependency Missing、Language Server Missing、LSP Connection Failed、Workspace Initialization Failed。
- Language Server 不存在時，提供可讀的安裝建議。

[Back to top](#quick-navigation)

---

## 安全與相容性

以下是設計要求，實作完成前不代表已具備。

### Windows 路徑

支援含空白與繁體中文的路徑，例如：

```text
C:\Projects\My Application\
C:\Users\User\Documents\程式專案\
```

所有外部工具應支援 Windows Unicode 路徑。

### Markdown 預覽

預覽不可信任的 Repository 時，必須避免：

- 任意 JavaScript 執行。
- 不必要的外部資源載入。
- 任意本機檔案存取。
- 將 Repository 文件上傳到外部服務。

若建立本機預覽伺服器：

- 僅監聽 `127.0.0.1`。
- 使用動態可用 Port。
- 限制檔案存取範圍，防止 Path Traversal。
- 提供停止機制。
- 不公開 `.git` 或使用者機密檔案。

[Back to top](#quick-navigation)

---

## Roadmap

每一階段分別記錄能操作的項目、測試結果和未驗證差異。先交付共用操作，再按各產品的實際工作流程比對。

### 待辦順序

下表依開發順序排列。既有模組的變更記在同名 `-plan.md`，[主題樹](docs/bd-forest-ide.md)的 `(planned)` 連結指向尚未建立的設計或程式。設計完成後仍須實作與驗收。完成後移除對應的待辦連結，驗收結果更新在[階段狀態](#階段狀態)。

| 順序 | 待完成工作 |
| --- | --- |
| 1 | [Git Blame，從行追到提交](lisp/sd-leaf-git-plan.md) |
| 2 | [工具列分支選擇](lisp/sd-leaf-git-branches-plan.md)、[提交前檢查與 Amend](lisp/sd-leaf-git-submit-plan.md)、[Push](lisp/sd-leaf-git-plan.md)、[Git 查詢、工作樹差異與重畫停頓](lisp/sd-leaf-git-query-plan.md) |
| 3 | [全域搜尋與最近檔案](lisp/sd-leaf-search-plan.md)、[跨檔搜尋與取代](lisp/sd-leaf-find-in-path-plan.md)、[重新命名](lisp/sd-leaf-rename-plan.md)、[格式化](lisp/sd-leaf-reformat-plan.md) |
| 4 | [工具鏈與建置](docs/bd-forest-ide/bd-tree-run.md)、[Maven 與 Gradle 同步](lisp/sd-leaf-maven-plan.md)、[JUnit 5](lisp/sd-leaf-run-plan.md)、[pytest](lisp/sd-leaf-test-python-plan.md)、[只重跑失敗測試](lisp/sd-leaf-run-plan.md) |
| 5 | [終端分頁、分割與還原](lisp/sd-leaf-terminal-plan.md)、[環境診斷](docs/bd-forest-ide/bd-tree-doctor.md)與[語言服務失敗分類](lisp/sd-leaf-service-plan.md) |
| 6 | [Markdown 與離線 Mermaid 預覽](docs/bd-forest-ide/bd-tree-workbench.md) |
| 7 | [資料庫工作流程](docs/bd-forest-ide/bd-tree-workbench.md) |
| 8 | [框架啟動設定](docs/bd-forest-ide/bd-tree-run.md#框架啟動)與 [Run 入口選擇](lisp/sd-leaf-run-plan.md)、[部署](docs/bd-forest-ide/bd-tree-deploy.md) |
| 9 | [Debug](docs/bd-forest-ide/bd-tree-run.md) 最後實作，涵蓋斷點、變數與工作階段 |

驗收隨各項工作進行。尚待補驗的有 Emacs 30 相容性、冷啟動與大型專案效能、Windows 實體鍵鼠、中文輸入法和焦點。最後依[驗收標準](#驗收標準)逐一比對四款產品的操作、外觀、設定持久化與錯誤恢復。

### 階段狀態

| 階段 | 交付目標 | 狀態 |
| --- | --- | --- |
| 1 | 隔離啟動、專案與檔案、繁中路徑 | 已在 Emacs 31.1 原生視窗通過[啟動測試](tests/launch.ps1)。在隔離專案中實測 PATH 含空項目、`.` 與相對目錄時，略過專案內的空白同名檔案，以完整路徑啟動 Emacs，並將 ripgrep 解析為完整路徑。工作台啟動時將記憶體回收門檻設為至少 32 MiB，保留更高的值。版本 `5bb4351` 的小型專案啟動量測涵蓋已有快取和首次編譯，兩者都只載入 26 個核心模組。可用 `git show 9b47d6a:scripts/sd-leaf-launch-perf.md` 查看第 54 至 76 行。[近期啟動量測](scripts/sd-leaf-launch-perf.md)另列分支瀏覽接入前後的對照。另以 `22a13de` 在已信任的 Go 模組開啟一個分頁，工作台就緒 P95 為 1,468 毫秒。從就緒到診斷取樣，最長取樣間隔的 P95 為 126 毫秒，通過 150 毫秒上限，尚未達到 100 毫秒目標。若上層目錄有數萬個項目，連線時處理其他分頁仍可能停頓。UNC、行程建立失敗、Emacs 30、冷啟動與大型專案效能未驗證 |
| 2 | 動作、鍵盤與滑鼠、主題、字型與配色 | 已通過 23 個 GUI 外觀、92 個動作與 100 個文字編輯測試。兩種介面主題與三種編輯器配色的六種搭配皆已確認目前行只設底色。在淺色介面搭配 Darcula-Aery 的 Java 檔實測移動游標，關鍵字、字串和註解保留原色，跨檔搜尋預覽仍可讀。已用桌面工具送出 Alt+F4，確認主視窗取消關閉會保留修改、無修改時可退出、Settings 關閉會撤銷未套用的主題預覽。實體鍵盤操作尚未驗證。已實測剪貼、復原、重做、連續鍵、Tab 與 Enter。Ctrl+Space 和 Ctrl+左鍵僅確認 Emacs 內的快捷鍵事件，未確認 Windows 實體輸入。用桌面工具送出 Ctrl+Space 時，本機微軟注音會切換中英輸入。已在 Windows Emacs 31.1 的安全預覽實測連按 Shift 開啟 All、注音組字抑制、專案樹焦點、設定反查、解除快捷鍵與重啟。Ctrl+[、完整鍵位與視覺比對尚未完成 |
| 3 | 工具列、工具視窗、專案樹、分頁、狀態列、Settings 與擴充 | 已通過[工作台](tests/workbench.el)、[設定](tests/settings.el)與[本機擴充](tests/plugins.el)測試。在獨立的 Windows Emacs 視窗實測停用工作台，一個模組清理失敗後，另一個仍能在工具窗卸下前收到通知並註銷入口。重開後聚焦原文件，測試入口未殘留。底部工具窗已用暫存工具測試兩欄顯示、深淺主題、入口聚焦與收合、最大化與還原、拖曳調高、退出搜尋後恢復焦點，以及與雙列取代欄和 Project 共用畫面。重開時高度回到主區約 35%，尚未比對 IDEA 是否記住手動高度。狀態列仍在編輯區下方。已確認預覽淺色介面及取消時，失焦的入口底色跟著介面變化。Find 的測試結果與差異列在[工具窗比對](#find-工具窗比對)。已實測展開目錄、雙擊開檔、開啟主選單、關閉分頁並取消、捨棄或儲存。已實測 Ctrl+Alt+S、雙擊動作、設定連續鍵、重啟後使用、切換主題與取消。Settings 開啟時關閉主視窗，已確認會提示儲存，取消後保留兩個視窗與未儲存內容。已實測兩種主題下的外掛開關、重啟後的欄位、Tools 選單、側欄、連續鍵與收合。已實測磁碟安裝、滑鼠與 Enter 確認、移除後取消、缺檔停用及重裝相同版本。已在 Emacs 31.1 實測重載、切換主模式和背景分頁重載。分頁列仍可見，插入文字後檔內計數更新，背景重載不改最近順序。Emacs 30 的重載相容性尚未實測。尚未逐項比對全部控制項和鍵盤焦點 |
| 4 | Search Everywhere、搜尋取代、多語言編輯、導覽、重構、診斷 | 編輯路徑通過 30 項[原生視窗測試](tests/edit-paths.el)及 5 項[模擬屬性測試](tests/edit-paths.ps1)。[工作區檢查](lisp/sd-leaf-workspace.md)通過 9 項[要求與取消測試](tests/workspace.el)。[整批編輯](lisp/sd-leaf-edit-batch.md) 已通過 72 項原生視窗測試。已接上工作台的復原與重做動作。已在 Windows Emacs 視窗用 gopls、basedpyright、JDT LS 核對指定的背景檔案可加入來源的同一服務，另一個 Go 模組的檔案未獲通過。在離線 Maven 範例中，新分頁等待原服務確認來源後才回報就緒。在純 Java 範例中，依序在背景開啟另外兩個來源目錄的檔案後，JDT LS 回報的來源目錄由 1 個增至 3 個，重新命名建議由 2 檔增至 4 檔。只開啟主檔時會漏掉這兩個目錄的用法。[編輯回應驗證](lisp/sd-leaf-edit-response.md) 已通過 77 項[原生視窗測試](tests/edit-response.el)，包括將兩份合成文件的修改交給整批編輯。[背景目標準備](lisp/sd-leaf-edit-targets.md) 已通過 49 項原生視窗測試。[語言服務編輯](lisp/sd-leaf-workspace-edit.md) 已通過 104 項原生視窗測試。以真實服務將範例中的 Greet 改成 Hello，Go 修改 2 檔 2 處、Python 2 檔 3 處、純 Java 4 檔 4 個範圍。三者都通過單輪與開檔後重查、整批復原與重做，磁碟原文不變。純 Java 測試先指定另外兩個來源目錄的檔案。目前已接入[工作台 Shift+F6 重新命名](#重新命名符號)，純 Java 會自動檢查來源目錄。另已接入 [Alt+Enter 快速修正](#套用快速修正)，可修改同一服務已接管的其他工作台分頁，部分建議支援背景開檔重查。已在含中文、空白及方括號的暫存目錄與預設位置安裝 [JDT LS 1.61.0](#安裝-java-語言服務)，再次執行均核對通過。通過 10 項[共用工具路徑](tests/workspace-paths.ps1)及 171 項[Java 工作區](tests/java-workspace.el)測試。已接入[Java 語言服務](#使用-java-語言服務)，通過 233 項[服務測試](tests/java-lsp.el)。純 Java 在 Windows Emacs 31.1 原生視窗以合成按鍵驗證跨檔宣告、實作、型別宣告、返回、兩種用法清單、快速文件、參數提示、手動補全、F2 與 Problems。已確認撤銷信任會停止服務。在工作台內以測試程式建立並儲存新類別後，其他分頁可查到定義。未開過的來源目錄有漏列用法的情況。已通過 20 項[Java 類別原始碼測試](tests/java-source.el)，用合成按鍵確認 JDK 原始碼與反編譯內容的唯讀跳轉、返回及前進，並在向服務要求原始碼後按 Esc 取消。版本 `44cc264` 的[Java 量測](lisp/sd-leaf-java-lsp-perf.md)通過 60 輪導覽與補全、20 輪混合實作清單。專案跨檔、JDK 首次寫入與重開的回應 P95 分別為 43.057、137.471 和 127.682 毫秒。`Character.java` 兩次回應均超過 165 毫秒。補全十種操作達標。在 `Comparable` 上按 Ctrl+Alt+B，等待服務的 P95 為 6.252 秒，收到回覆到重繪的 P95 為 93.391 毫秒。每輪都能選取 `Job` 並返回。混合清單預熱時服務啟動最大間隔為 154.065 毫秒，超過 150 毫秒，正式各輪均在上限內。版本 `f2d069a` 限制 Java 服務的主機名稱解析後，20 輪正式導覽均達標，啟動最大取樣間隔為 146.492 毫秒，另有預熱輪為 155.085 毫秒。[Maven 離線匯入](#離線載入-maven-專案)已在兩個子模組驗證相依更新與跨模組查詢。首次開窗計時器間隔 157.997 毫秒，未達 150 毫秒目標。實體 Ctrl+Shift+O 與滾輪、Emacs 30、大型專案、公司鏡像、認證、增刪模組與 IDEA 操作比對尚未驗收。[Gradle 匯入](lisp/sd-leaf-java-lsp.md#gradle-匯入)已核對跨模組導覽、快取與錯誤恢復。工作區測試在 Emacs 31.1 的原始碼版與位元組編譯版均通過，涵蓋 Gradle 8.5、JDK 21、相依快取與許可撤銷。[Java 語言服務](lisp/sd-leaf-java-lsp.md#gradle-匯入)已接入 Gradle，已驗證匯入與建置的互斥檢查。已在隔離 GUI 驗證重啟同步、子模組相依更新及保留未儲存內容的診斷恢復。已接入工作台載入與共用同步動作。[小型專案量測](lisp/sd-leaf-maven-perf.md)的 Gradle 連續同步至查詢命中 P95 為 1045.180 毫秒。已核對[IDEA 資源與文件](docs/bd-forest-ide/bd-tree-languages.md#idea-操作對照)，實體輸入與並排操作尚未驗收。已接入[Python 語言服務](#使用-python-語言服務)。通過 6 項共用服務、30 項 Python 工作區與 10 項 Python 服務測試。以中文、空白與方括號的工具路徑啟動 basedpyright 時，修正前行程以結束碼 1 退出。修正後在 Windows 字碼頁 950 收到含「中文測試」的型別診斷。另以模擬服務確認 UTF-8 設定可傳送 `套件😀`。以已收到診斷的 Python 分頁實測，撤銷信任或通知服務直接退出後，F2 與 Alt+6 都顯示對應原因。已模擬 `.venv` 帶有不改指其他位置的重解析標記，並以實際接合點確認會略過改指其他位置的目錄。在 Windows Emacs 31.1 原生視窗用合成按鍵實測 basedpyright 1.40.3。已確認 Problems、F2、跨檔定義、用法、實作、型別宣告和 `.pyi` 跳轉。自動補全列出 `greet`，手動選取 `my_unique_func` 同時插入匯入，按一次 Ctrl+Z 可恢復原文。在 `helper.py` 開頭加入兩行後儲存並關閉，回到 `main.py` 按 Ctrl+B 會跳到新的第 3 行。切換到 Go 分頁可收到 gopls 診斷，回到 Python 仍使用原連線。[Python 量測](lisp/sd-leaf-python-lsp-perf.md)中，版本 `7f60997` 的跨檔宣告回應 P95 為 31.596 毫秒。版本 `c04b6a5` 的首次手動與自動補全 P95 分別為 628.470 和 772.944 毫秒。Go 導覽達標。與 PyCharm 的視覺、操作、候選順序及檢查結果尚未逐一比對。已實測安裝 go-mode 1.6.0 與重跑略過，通過 16 項安裝測試。已通過 10 項 Go GUI 測試與 89 項[模組目錄與工具路徑測試](tests/go-workspace.el)。調整共用路徑檢查後，Go 工作區原始碼測試首次通過 80／89 項。清除 `TRACEFORGE_GO` 並保留 `TRACEFORGE_GOPLS` 的 9 項均回報找不到 gopls。同一份測試重跑及嚴格編譯版均通過 89／89 項。另以兩個變數有無設定的四種組合各跑 35 項工具測試，均未重現，原因未明。另以獨立工作台確認可查得 gopls v0.22.0 和 Scoop 的 Go 1.27.3 實際位置。已實測長短檔名、接合點、巢狀模組、改名、撤銷與逾時。已通過 77 項 [Go 語言服務測試](tests/go-lsp.el)。已用 gopls 實測另一分頁的未儲存定義可供查詢，該分頁改為純文字後，原分頁恢復缺少定義的診斷。在獨立工作台手動呼叫連線和停止介面，確認真實 gopls 能回報與清除型別錯誤、查詢跨檔定義、反映外部檔案異動、重新連線，並在模組要求 Go 1.99.0 時回報版本不足。已用 `start.ps1 -NoPlugins` 在中文路徑的隔離專案確認自動啟動。首次詢問時選擇信任，或沿用信任記錄後，gopls 都能回報型別錯誤。兩個分頁共用連線，重新載入後仍共用。撤銷信任後停止服務並清除診斷，重新信任和檔案改名後恢復連線。啟動工作區檢查後立即關窗，未觀察到檢查行程殘留。已接入[程式導覽快捷鍵](#跳到-go-宣告)。已通過 156 項語言服務查詢、61 項文件跳轉、39 項位置清單、15 項專案用法、176 項程式開發測試和 18 項問題清單測試。已接入 [Ctrl+Alt+L 格式化](#格式化程式碼)。已在 Windows Emacs 31.1 原生視窗以合成按鍵驗證[快速文件與參數提示](#快速文件與參數提示)，深色 Python 與淺色 Go 均確認只有第二個參數加粗。版本 `38c7b79` 的 [Go 短文件量測](lisp/sd-leaf-code-perf.md)中，快速文件與參數提示的回應 P95 各為 42.937 與 39.803 毫秒，按 Esc 收起各為 9.371 與 9.262 毫秒。等待服務另計。已在隔離工作台指定不存在的 gopls 路徑，清單在同一分頁依序顯示準備中、檢查中和找不到工具的原因。已在獨立工作台以桌面工具實測 Alt+6、單擊選取、雙擊跳轉、返回、F4、Enter、標題收合及左側重開。在未儲存的 Go 檔案修正兩處錯誤後，問題數從 2 降至 1，再降至 0。版本 `f116569` 的[問題清單量測](lisp/sd-leaf-problems-perf.md)使用 500 筆合成診斷，首次開啟、更新和切換分頁的 P95 分別為 67.394、13.470 和 22.349 毫秒。另通過 7 項[補全安裝測試](tests/completion-install.ps1)與 18 項[基本補全測試](tests/completion.el)，包含切換主題與配色後重新開啟清單。以隔離工作台實測 `fmt.` 自動顯示 29 筆，續打 `Pri` 後剩 3 筆。已確認候選開啟時微軟注音能輸入「你」，在註解末尾按 Enter 仍會換行。版本 `c04b6a5` 的 [Go 逐鍵量測](lisp/sd-leaf-completion-perf.md)中，首次與再次手動補全的 P95 各為 110.053 和 18.895 毫秒，首次與再次自動補全含 120 毫秒停頓，P95 各為 245.722 和 155.401 毫秒。Go 與 Python 的續打 P95 各為 22.238 和 31.397 毫秒，移動、翻頁與取消也都低於 50 毫秒。記憶體回收發生的時點會影響結果。在 Windows Emacs 31.1 透過 gopls 實測兩處未儲存的錯誤，F2 依序到第 4、6、4 行，Shift+F2 回到第 6 行。確認 Ctrl+F1、返回、Navigate 選單及復原兩次編輯後的空結果。[錯誤導覽](#在目前檔案巡覽問題)尚待逐產品比對。已透過查詢介面實測 gopls 回傳零筆、單筆、多筆及另一分頁未儲存的用法，並核對介面與具體型別雙向的實作位置、變數及內建型別的宣告位置。Go 的 `Ctrl+B` 可跳到宣告，在宣告處改查用法。用法、實作及型別宣告已接入動作搜尋、按鍵和選單。已用桌面工具確認 Find 空白頁的 Find Usages、編輯區 Alt+F7 和 Edit 選單都能列出兩處呼叫。選取第二筆後按 Enter 跳到第 13 行第 13 欄，返回第 12 行第 16 欄，再用 Alt+F7、Ctrl+F5 和 Esc 查詢、重查並回到編輯區。另以真實 gopls 查詢 551 筆用法，跳到末筆後返回，插入一行未儲存的呼叫，重查得到 552 筆並預覽新內容。分批整理時按 Esc 後仍可輸入。用法標題仍有差異，Find Options、Ctrl 懸停和實體滑鼠驗收尚未完成。版本 `c04b6a5` 的[程式導覽量測](lisp/sd-leaf-code-perf.md)中，首次跨檔、重訪同一分頁與首次進入 SDK 的回應 P95 各為 25.581、19.111 和 59.441 毫秒。以 Ctrl+Alt+F7 查詢 551 筆用法，顯示前 500 筆的回應 P95 為 87.764 毫秒，向下移動與翻頁各為 3.302 和 22.197 毫秒。各組另計語言服務等待時間。另在 `b278122` 以 500 個不同檔案的臨時探針量測首次開啟，回應 P95 為 151.10 毫秒，超過 150 毫秒上限，此情境尚未重測。缺少建立符號連結的權限。符號連結、網路磁碟和替代磁碟機只測試模擬回報，尚未實機驗證。在安全預覽與 `-NoPlugins` 下實測深淺主題、行註解、符號跳轉、換行縮排及開啟 `go.mod`，未安裝時顯示原文與提示。本機未提供原生編譯，尚未實測排除 Go 背景原生編譯。已在 200% 縮放的 Windows 視窗測試彈窗依指定錨點定位、邊界和調整視窗大小後重排，其他顯示縮放比例尚未驗證。已通過 98 個共用彈窗、100 個全域導覽、51 個文字搜尋、21 個文件符號和 65 個檔內尋找與取代測試。在 IDEA 2026.3.2 的安全模式暫存專案，用桌面工具確認 Alt+F4 在 All、Classes、Files、Symbols、Actions 和 Recent Files 都會關閉專案視窗，在 Find in Files 和 Settings 則只關閉各自的視窗。TraceForge 已實測在空白 Files、點擊結果區空白處、滑鼠切到 Actions 和開啟 Recent Files 後按 Alt+F4，取消退出均保留未儲存文字。左鍵點擊 Files 底部路徑後可繼續輸入，在 Files 與 Recent Files 點擊路徑後也能按 Alt+F4 叫出儲存提示。用桌面工具拖曳 Files 結果後可繼續輸入，拖曳結果或兩種導覽的標頭後也能用 Alt+F4 關窗並取消。在 Windows Emacs 31.1 以桌面工具測試跨檔搜尋，快速按 Esc、Ctrl+Shift+F 重開 40 輪、用 Alt+Tab 返回 20 輪，接著輸入的 `he` 全部進入查詢欄，原文件未變動。以實體滑鼠直接點擊背景查詢欄尚未驗證。跨檔搜尋視窗已通過 96 項測試，共用命中預覽已通過 27 項。檔案消失時標頭仍顯示所選檔名與目錄，檔案恢復後重新選取即可預覽。已用桌面工具在查詢欄及歷史清單展開時按 Alt+F4，確認原分頁選取和未儲存內容均保留。預覽與開檔前核對支援 UTF-8 及帶 BOM 的 UTF-16LE、UTF-16BE。在暫存專案另行載入模組後，實測 Ctrl+Shift+F、從 Project 帶入目錄、遮罩、大小寫、正規式錯誤、Windows 目錄選擇、清單與預覽各自捲動、雙擊跳到 Python 檔第 2 行，以及 Enter 跳到文字檔第 1,501 行。已接入啟動器。用 `start.ps1` 開啟 Java 檔後實測 Ctrl+Shift+F 搜尋 `greet`，更新完成後按 Enter 跳到 Python 檔第 1 行第 5 欄。共用預覽接入後，以啟動器另開隔離專案，在相同查詢按向下鍵切到第二筆，預覽移到第 4 行，按 Enter 跳到 `問候.py` 第 4 行第 7 欄。只查磁碟內容，預覽無語法上色。在 Windows 桌面實測用鍵盤及滑鼠套用查詢歷史、切換四個篩選及一次清除。以注音輸入「中」時亦確認歷史清單收起。Find 工具窗另設 10,000 處命中和 16 MiB 的原文與路徑上限，超限時會標明截斷。尚未支援逐批顯示、繼續搜尋確認、按註解、字串與方法分類。未儲存的內容、進階篩選及跨檔取代待實作。查詢框與圖示間距、歷史清單位置、空查詢啟用正規式時的提示與 IDEA 不同。版本 `c04b6a5` 的[跨檔搜尋量測](lisp/sd-leaf-find-in-path-perf.md)在五萬個小檔查常見文字與唯一文字，首筆預覽 P95 分別為 227.909 和 1388.545 毫秒。連續選取 99 步，每步重繪 P95 為 2.397 毫秒。跨檔搜尋的輸入法候選與取消、極長路徑、跨螢幕縮放與實際大型專案效能尚未驗收。在 Windows 繁體中文配置（zh-TW，1028）以桌面工具送鍵驗證 Ctrl+N 和 Ctrl+Alt+Shift+N，並實測滑鼠切換分頁和開著尋找列跨檔跳轉。Ctrl+Alt+Shift+N 的人工實體鍵盤操作及 AltGr 配置尚未驗證。已在 Files 實測注音組字、候選窗、取消和確認。含 `😀` 的專案可經短路徑列舉並用原名開檔，本機已在專案樹、頂端專案名稱、檔案分頁、編輯區與終端確認 `😀` 的字形。使用 Segoe UI Emoji 回退，在 200% 縮放下以 Consolas 9、10、14 點驗證。其他編輯字型、螢幕縮放、組合字元與連續表情字元的欄位對齊尚未完整驗收。[十萬行合成文件](lisp/sd-leaf-find-perf.md)一萬筆符合時，首批重繪 P95 為 27.70 毫秒，完整計數重繪為 474.60 毫秒。已實測深淺主題、按鈕巡覽、長查詢游標移動、跳至第 1,501 行、全部取代後一次復原、分頁與視窗縮放。檔內尋找的中文輸入法組字、跨省略區滑鼠選取、多行輸入、歷史、篩選、保留大小寫、欄框與焦點細節尚未驗收。其餘功能待實作 |
| 5 | 工具鏈、建置、執行、測試、偵錯、終端機、框架與部署 | 本機終端連線通過 44 項[安裝及通訊測試](tests/conpty.ps1)，畫面套件通過 25 項[安裝測試](tests/eat-install.ps1)，工作階段通過 22 項[原生視窗測試](tests/terminal-session.el)，[終端操作介面](lisp/sd-leaf-terminal-view.md)通過 22 項[按鍵與關閉確認測試](tests/terminal-view.el)。[終端機工具窗](lisp/sd-leaf-terminal.md)通過 13 項[信任、切換、設定與清理測試](tests/terminal.el)，已接入啟動流程。終端機的注音輸入、實體鍵盤、個人 PowerShell 設定與四款 IDE 畫面對照待驗收。尚未支援多分頁、分割及工作階段還原。[Python 執行設定](lisp/sd-leaf-run-python.md)在原始碼與嚴格編譯版各通過 32 項[路徑、虛擬環境與引數測試](tests/run-python.el)。本機程式執行器通過 39 項[安裝、管線、結束碼與程序樹測試](tests/runner.ps1)。已驗證透過獨立管線取得完整 32 位元結束碼，包含 Emacs 會截短的 256 和 3221225477。已從隔離的 Windows Emacs 31.1 視窗核對含中文及表情字元的路徑、輸入、結束碼、圖形視窗、持續輸出時停止和正常結束時保留背景程序。在 Windows Emacs 31.1 驗證，執行主控台在原始碼及嚴格編譯版各通過 72 項[原生視窗測試](tests/run-console.el)。Run 操作介面在兩種模式下各通過 28 項[分頁與輸入測試](tests/run-view.el)及 9 項[空窗測試](tests/run-empty.el)。[Go 執行設定](lisp/sd-leaf-run-go.md)在兩種模式各通過 56 項[套件、工具與清理測試](tests/run-go.el)。[純 Java 執行設定](lisp/sd-leaf-run-java.md)在兩種模式各通過 49 項[編譯設定與清理測試](tests/run-java.el)。[Run 工具窗](lisp/sd-leaf-run.md)使用本機 Python 3.12、Go 1.27.3 與 JDK 21，原始碼及嚴格編譯版各通過 165 項[執行控制測試](tests/run.el)。先前指定 IDEA 隨附的 JDK 25，嚴格編譯版通過當時的 91 項。[Gradle 執行設定](lisp/sd-leaf-run-gradle.md)兩種模式各通過 [22 項測試](tests/run-gradle.el)，含指定本機 Gradle 8.5 才執行的整合案例。另用 JDK 21 和真實 JDT LS 驗證[雙模組 Maven 與 Gradle 執行、重跑與取消](scripts/sd-leaf-launch.md#run-接入驗證)。尚未與 IDEA 並排比對。尚待實體鍵盤驗證執行與停止快捷鍵，並用滑鼠驗證點擊及拖曳狀態列的取消按鈕。建置專案匯入及同步見第 4 階段。[Go 測試](#執行-go-測試)已接入 Run，通過 34 項[結果樹測試](tests/tests.el)與 17 項[分頁測試](tests/test-tab.el)。[Python unittest](#執行-python-unittest)已接入 Run，通過 32 項[選取與設定測試](tests/test-python.el)及 40 項[執行腳本測試](tests/test_unittest.py)。[JUnit 5 測試](docs/bd-forest-ide/bd-tree-run.md#java-測試驗證條件)待實作。驗證前需要 Maven 與 Gradle 的離線樣本，且測試類別路徑須包含 Jupiter API、引擎及 JUnit Platform 啟動器。pytest、框架、部署及偵錯待實作。 |
| 6 | Git、Markdown、Mermaid 與資料庫工作流程 | [Commit 變更清單](#查看工作樹變更)、[單檔差異檢視](#比較-git-變更)、[加入未追蹤檔案](#加入未追蹤檔案)、[本機提交與輸出](#提交勾選的變更)、[歷史清單](#查看提交歷史)與[提交檢視](lisp/sd-leaf-git-inspector.md)已接入工作台。在 Windows 原生視窗以桌面工具驗證 Ctrl+Shift+Tab 和 F7，實體鍵盤、滑鼠及與四款 IDE 的並排操作仍待驗收，包括提交按鈕的位置和外觀、分支顯示位置與分離 HEAD 的寫法。已在隔離專案用桌面工具驗證[分支彈窗](#瀏覽分支)的預設鍵、Find Action、深淺主題與長名稱。[首次分支查詢的同步時間超過目標](lisp/sd-leaf-git-branches-perf.md)，注音輸入仍待驗收。[歷史清單首次重畫超過目標](lisp/sd-leaf-git-log-perf.md)。[Git Log 三窗格量測](lisp/sd-leaf-git-perf.md#git-log-三窗格)中，每筆提交修改 200 檔，暖機後從選取到兩窗重畫的 P95 為 369.693 毫秒。Git 首次分頁與外觀仍待並排驗收。[提交內檔案差異](lisp/sd-leaf-git-diff-perf.md#2026-12-27-git-log-的提交內差異)已在 Windows 桌面驗證，暖機開啟 P95 為 615.589 毫秒。顯示前同步工作最長 61.788 毫秒，超過 50 毫秒目標，待改善及並排驗收。[檔案歷史](#查看檔案歷史)已接入 Log。在 Windows 原生視窗內，以鍵位命令搭配真實 Git 驗證 Project 與編輯區、改名前的版本比較、收合重開、重新整理和未追蹤檔案。深淺主題均可執行，桌面送鍵、滑鼠、外觀、注音、實體鍵盤與四款並排仍待驗收。[萬筆提交量測](lisp/sd-leaf-git-query-perf.md#2026-12-28-檔案歷史)的暖機首頁 P95 為 206.742 毫秒。首次同步最長 67.709 毫秒，與其他 Git 查詢的首次停頓一併待改善。主工具列分支選擇、Blame、Push、Amend、Markdown、Mermaid 與資料庫功能待實作。 |
| 7 | 逐產品比對全部操作、視覺、設定持久化、相容性及錯誤恢復 | 待驗收 |

### 從 Find in Files 送到工具窗

在 Find in Files 按 `Ctrl+Enter` 或點右下角的 Open in Find Window，就會用目前的條件重新搜尋。鍵位提示本身不可點擊。彈窗最多列 100 處命中，工具窗最多保留 10,000 處，另受 16 MiB 內容與路徑上限限制。使用正規式時，若查詢仍在進行，會先等待驗證。執行其他命令會取消自動送出。

在 Windows Emacs 31.1 另載入模組後，實測深色主題用按鈕從前 100 筆開啟 120 筆結果。輸入無效正規式 `[` 並按快捷鍵後，搜尋視窗保留，改成 `row 1$` 再送出可取得一筆。淺色主題查詢五萬個檔案，等待驗證時切到另一個 Emacs 行程，切回後新查詢仍在彈窗內，原工具窗結果保留。按鈕右側、下方及顯示更新訊息時的下方空白都不會送出。

在 IDEA 2026.3.2 暫存專案，空查詢或無效正規式按 Ctrl+Enter 會開啟錯誤對話框，有效但零命中時則關閉搜尋視窗並顯示氣泡。TraceForge 目前以彈窗底列顯示查詢錯誤，以主視窗訊息提示零命中。

在 Windows Emacs 31.1 用 `start.ps1 -NoPlugins` 開啟隔離專案，分別測試深色的 IDEA · Windows copy 與淺色的 IntelliJ (Windows)。兩者都能用 `Alt+3` 開啟 Find，在 Settings → Keymap 搜尋 `Find` 時可見 `Alt+3`。按 `Ctrl+Shift+F` 搜尋 `echo`，按 `Ctrl+Enter` 開啟 120 筆結果。按 `Ctrl+F5` 重查，再按向下鍵和 Enter，編輯區都定位在第 2 行第 1 欄。

版本 `e440ece` 的[Find 工具窗量測](lisp/sd-leaf-find-window-perf.md)中，`Alt+3` 開啟空白頁的 P95 為 41 毫秒。從 `Ctrl+Enter` 到首筆預覽的 P95，單檔一萬筆為 880 毫秒，一萬個檔案各一筆為 1,364 毫秒。連續移動時每步重繪 P95 分別為 4.70 和 5.14 毫秒，最慢一步分別為 48 和 62 毫秒。四組最高尖峰工作集為 226.77 MiB。

同版以 `Alt+F7` 查詢兩個檔案中共 [5,000 筆 Go 用法](lisp/sd-leaf-usages-perf.md)。按鍵命令、每輪最慢的一批、接入結果至首次預覽重繪和向下移動的 P95 依序為 35.53、45.47、68.09 和 6.05 毫秒。從按鍵到首次預覽重繪的總時間 P95 為 1,276 毫秒。20 輪均能在建樹完成前用方向鍵移動游標，完成後焦點仍在原文件。

### Find 工具窗比對

Find 工具窗已通過 110 項 GUI 測試。實測 Settings 保持在前景時，切換至 IntelliJ (Windows) 會讓後方 Find 顯示 Ctrl+Shift+F，按 Cancel 會還原原本的自訂連續鍵。在隔離工作台另行載入模組後，用桌面工具驗證 Alt+3、從 Ctrl+E 切回 Find、點擊兩個搜尋連結、左下入口和標題減號。以 1000×700 邏輯像素實測深淺主題，連續鍵 Ctrl+F9, Ctrl+Shift+F9 與說明分欄對齊。Search Everywhere 說明只列已支援的項目。

另行呼叫 `traceforge-find-window-search` 搜尋純文字 `echo`，5 處命中列成 4 筆。已實測展開、收合、同列兩處命中的預覽、F4 與雙擊跳到第 4 行第 6 欄、End 後按 Enter 跳到第 8 行第 1 欄，以及關閉查詢分頁。深淺主題都已核對選取列與編輯區、預覽的行距。

加入頂端工具列前，在 IDEA 2026.3.2 安全模式與 TraceForge 各搜尋有 100 行命中的純文字檔。結果樹可容納 11 個完整列時，連按兩次 Page Down，選取與預覽依序為第 1、9、17 行。用滾輪捲到第 17 行離開畫面，再按 Enter，兩者都跳到第 17 行第 1 欄並保留樹的捲動位置。再按 Alt+3 和向下鍵，兩者都選取並預覽第 18 行。雙擊收合檔名右側空白會展開檔案，從第 2 行拖到第 3 行只選取並預覽第 2 行。尚未比對其他高度、Page Up、翻頁邊界、滾輪步距及開啟檔案節點後的捲動位置。

只有一筆命中時，在 IDEA 和 TraceForge 選取檔案節點並按 Esc，單擊或雙擊樹下方空白都只聚焦結果樹，保留原選取。另在 TraceForge 雙擊末列右側空白，確認跳到第 100 行。雙擊只露出上半部的第 6 筆也能開啟第 6 行。部分可見列、兩次點擊落在不同列及兩擊間更換結果樹的行為尚未與 IDEA 比對。

結果樹上方工具列提供 Rerun、上一筆、下一筆、全部展開和全部收合。深淺主題都已實測連按兩次下一筆，從第 2 行跳到第 6 行。到達末筆後再按下一筆不循環。在 IDEA 與修正後的 TraceForge 都確認點擊停用的下一筆不會移走編輯區焦點。另在 TraceForge 確認按上一筆回到前一列、收合至 Unclassified、全部展開保留選取，以及拖曳標題列調整高度。

在文字搜尋結果點擊 Rerun 或在樹及預覽按 Ctrl+F5，可沿用查詢條件搜尋磁碟。已實測修改並儲存檔案後重查，原有 4 筆結果會更新為 0 筆。復原檔案並再次重查可恢復 4 筆。重查 0 筆的處理尚未與 IDEA 比對。結果樹和預覽跟隨 Rerun 的鍵位設定，解除後仍可點按鈕。在 Find 用動作搜尋執行 Rerun 也會重查。空白頁、來源不支援重查或重查失敗時都不會重跑程式。前後跳轉的按鈕提示會顯示目前方案的第一組按鍵，解除綁定時只顯示名稱。

本機 IDEA、GoLand、PyCharm 與 DataGrip 的預設鍵位都將 Ctrl+Alt+Up 和 Ctrl+Alt+Down 指派給 `PreviousOccurence` 和 `NextOccurence`。在 IDEA 安全模式與 TraceForge 的三行暫存檔中，用桌面工具從結果樹、編輯區、Project 和預覽送鍵。首筆往前不移動，從末筆繼續往後也不循環。收合後仍能跳轉，按 Alt+3 重開時選取列和預覽都停在第 3 行。另以 `-NoPlugins` 載入將 Ctrl+Alt+Down 指派給 ShowSettings 的舊設定副本，已確認啟動時列出兩個衝突動作與按鍵，略過淺色主題，結束後設定檔內容不變。

目前工具列在樹頂端，IDEA 在左側。同樣高度約少一列，翻頁步距會受影響。收合節點及最末列的選取底色未橫跨整欄，查詢分頁尚未做成圓角。已在 Find 空白頁核對 Search Everywhere 的 Double Shift 標籤。Find Usages 只有一筆時仍開啟結果樹，重查時會切回原分頁，這兩項行為尚未與 GoLand 比對。

[Back to top](#quick-navigation)

---

## 驗收標準

在本機 200% 縮放、最大化的 Emacs 31.1 視窗中，頂欄及分頁各高 42、Project 寬 315、左右入口各寬 37.5、編輯區狀態列高 31，單位為邏輯像素。仍有 Windows 標題列、原生選單與對話框、Emacs 輸入區。圖示、分頁樣式及狀態列範圍與 IDE 仍有差異。其他縮放倍率和螢幕待驗證。

Recent Files 標準尺寸為 500 × 659。以暫存工具實測深淺主題，左欄選取底色延伸至鍵位右側，點名稱、鍵位或兩者之間的空白均會聚焦工具。IDEA 與 GoLand 在安全模式的單一暫存檔分別量到 500 × 635 和 500 × 587。工具圖示、Recent Locations 和依環境變化的視窗高度尚未實作。

本機 IDEA 的 Settings 為 889 × 695，TraceForge 的初始視窗實測為 891 × 696，左欄同為 245 邏輯像素。設定頁僅含上述功能。與 IDEA 相比，控制項樣式、搜尋輸入、按鍵擷取、設定視窗開啟時主視窗仍可操作等行為還有差異。

在本機 IDEA 與 TraceForge 以桌面工具操作 Trusted Locations，兩者皆可用 Alt+Insert 新增、Alt+Delete 移除、Revert changes 捨棄變更。新增窗均為 361 × 117，Tab 依序從 OK 移到 Cancel、路徑欄、資料夾和 OK。TraceForge 的清單限單選，未提供排序按鈕。框線、圖示及間距也有差異。IDEA 可暫留空白和重複的草稿，TraceForge 會提示修正無效目錄，重複時選取現有列。

在 TraceForge 的隔離專案實測，新增目前專案並按 Apply 後，安全提示與專案樹標記立即消失。移除後再按 Apply，兩者立即恢復，設定視窗仍在前景。另已測試原生目錄選擇與取消、用鍵盤及滑鼠開啟確認窗、深色主題的長路徑、淺色主題的微軟注音候選窗與提交「中」至草稿。中文路徑未套用。在深色主題選擇目錄後，分別最小化再還原，以及切至工作台再返回，兩次都能用第一個字元取代整段路徑。

各階段需以相同輸入在對照產品和 TraceForge 操作。逐項檢查視窗位置與尺寸、圖示和文字、焦點、滑鼠與鍵盤效果、取消和重開後的結果。尚有差異或缺少證據時，保留未驗收狀態。

| 項目 | 預期結果 |
| --- | --- |
| 操作與設定 | 各產品預設與個人鍵位、介面主題、配色及設定操作符合對照基準 |
| 擴充 | 本機外掛可獨立安裝、啟用、停用和診斷 |
| 開發 | 三種語言各自完成編輯、重構、建置、執行、測試與斷點偵錯 |
| 資料庫 | 以隔離測試資料庫驗證連線、查詢、結果編輯、提交與回滾 |
| Windows GUI | 可正常啟動 |
| 設定隔離 | 不修改既有 Emacs 設定 |
| Repository | 可開啟本機 Git Repository |
| Go Symbol | 可跳轉 Definition / References |
| Java Symbol | 可跳轉 Definition / References |
| Python Symbol | 可跳轉 Definition / References |
| 多語言切換 | 不需手動修改 LSP 設定 |
| 同時開啟 | 多個 Language Server 可共存 |
| Workspace Root | Monorepo 能正確識別專案範圍 |
| LSP Error | 單一語言錯誤不影響其他語言 |
| Repository Search | 可透過 ripgrep 搜尋 |
| Git | 可使用 Magit 查看 Log / Diff / Blame |
| Markdown | 可顯示渲染後的文件 |
| Mermaid | 可顯示 Flowchart / Sequence Diagram |
| Windows 路徑 | 支援中文與空白 |
| Doctor | 可檢查核心依賴與 LSP 狀態 |

- 必須使用實際 Windows 原生環境驗證。
- Emacs Batch Mode 可以作為自動化測試，但嚴禁取代 GUI Smoke Test。

[Back to top](#quick-navigation)
