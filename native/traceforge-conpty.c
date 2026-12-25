// 一個程序只承載一個終端。退出時由 Windows 回收管線及工作物件。
#define _WIN32_WINNT 0x0A00
#define NTDDI_VERSION 0x0A000006
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define MAX_PACKET 65536
#define PATH_CAPACITY 32768

// 只有主執行緒回報結果。各工作執行緒只回傳狀態。
enum Result {
    TF_OK, TF_END_INPUT, TF_READ_ERROR, TF_PARTIAL, TF_LENGTH, TF_START, TF_SIZE_ERROR, TF_FLAGS, TF_PATHS,
    TF_UTF8, TF_PROGRAM, TF_DIRECTORY, TF_UNAVAILABLE, TF_OPEN_ERROR, TF_LAUNCH, TF_DUPLICATE,
    TF_UNKNOWN, TF_RESIZE, TF_SEND, TF_OUTPUT, TF_WAIT_ERROR, TF_TIMEOUT_ERROR
};

static const char *const reasons[] = {
    [TF_READ_ERROR] = "標準輸入讀取失敗", [TF_PARTIAL] = "封包截斷",
    [TF_LENGTH] = "封包長度錯誤", [TF_START] = "需要啟動封包", [TF_SIZE_ERROR] = "尺寸錯誤",
    [TF_FLAGS] = "未知旗標", [TF_PATHS] = "路徑格式錯誤", [TF_UTF8] = "路徑不是有效 UTF-8",
    [TF_PROGRAM] = "執行檔無效", [TF_DIRECTORY] = "工作目錄無效",
    [TF_UNAVAILABLE] = "系統不支援 ConPTY", [TF_OPEN_ERROR] = "無法建立主控台",
    [TF_LAUNCH] = "無法啟動 PowerShell", [TF_DUPLICATE] = "重複啟動",
    [TF_UNKNOWN] = "封包種類錯誤", [TF_RESIZE] = "調整尺寸失敗",
    [TF_SEND] = "無法傳送終端輸入", [TF_OUTPUT] = "終端輸出失敗",
    [TF_WAIT_ERROR] = "等待終端失敗", [TF_TIMEOUT_ERROR] = "關閉終端逾時"
};

// 啟動封包只由主執行緒讀取。啟動後改由輸入執行緒獨占封包緩衝。
static HANDLE input, output, errors;
static BYTE kind, body[MAX_PACKET];
static DWORD length;
static WCHAR program[PATH_CAPACITY], directory[PATH_CAPACITY];

// 保留單行診斷，即使標準控制代碼已經清空。
static int finish(DWORD result) {
    if (result == TF_OK) return 0;
    char line[256];
    const char *message = reasons[result];
    size_t n = strlen(message);
    memcpy(line, message, n);
    line[n++] = '\n';
    DWORD written;
    WriteFile(errors, line, (DWORD)n, &written, NULL);
    return 1;
}

// 只在封包之間接受 EOF。
static DWORD read_exact(BYTE *dest, DWORD remaining, int boundary) {
    while (remaining) {
        DWORD count;
        BOOL received = ReadFile(input, dest, remaining, &count, NULL);
        if (!received && GetLastError() != ERROR_BROKEN_PIPE) return TF_READ_ERROR;
        if (!received || !count) return boundary ? TF_END_INPUT : TF_PARTIAL;
        boundary = 0;
        remaining -= count;
        dest += count;
    }
    return TF_OK;
}

// Windows x64 的 DWORD 與 COORD 和封包共用小端序。
static DWORD packet(void) {
    DWORD result = read_exact(&kind, 1, 1);
    if (result) return result;
    result = read_exact((BYTE *)&length, sizeof(length), 0);
    if (result) return result;
    if (!length || length > MAX_PACKET) return TF_LENGTH;
    return read_exact(body, length, 0);
}

// COORD 的兩個有號分量必須同時為正。
static int dimensions(COORD *size) {
    memcpy(size, body, sizeof(*size));
    return size->X > 0 && size->Y > 0;
}

// 拒絕內嵌 NUL。轉換時另留結尾字元的位置。
static DWORD decode(WCHAR *path, const BYTE *start, int bytes) {
    if (!bytes || memchr(start, 0, bytes)) return TF_PATHS;
    int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, (const char *)start,
                                bytes, path, PATH_CAPACITY - 1);
    if (!n) return GetLastError() == ERROR_NO_UNICODE_TRANSLATION ? TF_UTF8 : TF_PATHS;
    path[n] = 0;
    return TF_OK;
}

// 先檢查完整路徑，再查檔案。拒絕相對磁碟機路徑及裝置名稱空間。
static int exists(WCHAR *path, int folder) {
    if (!((path[0] >= L'A' && path[0] <= L'Z') || (path[0] >= L'a' && path[0] <= L'z'))) return 0;
    if (path[1] != L':' || (path[2] != L'\\' && path[2] != L'/')) return 0;
    for (WCHAR *p = path; *p; ++p) {
        if (*p == L'/') *p = L'\\';
    }
    DWORD attr = GetFileAttributesW(path);
    return attr != INVALID_FILE_ATTRIBUTES && !!(attr & FILE_ATTRIBUTE_DIRECTORY) == folder;
}

// 驗證全部啟動資料後才能建立主控台。
static DWORD startup(COORD *size) {
    DWORD result = packet();
    if (result == TF_END_INPUT) return TF_START;
    if (result) return result;
    if (kind != 'S') return TF_START;
    if (length < 5 || !dimensions(size)) return TF_SIZE_ERROR;
    if (body[4] > 1) return TF_FLAGS;
    const BYTE *sep = memchr(body + 5, 0, length - 5);
    if (!sep) return TF_PATHS;
    result = decode(program, body + 5, (int)(sep - body - 5));
    if (result) return result;
    result = decode(directory, sep + 1, (int)(body + length - sep - 1));
    if (result) return result;
    if (!exists(program, 0)) return TF_PROGRAM;
    const WCHAR *name = wcsrchr(program, L'\\') + 1;
    if (_wcsicmp(name, L"powershell.exe") && _wcsicmp(name, L"pwsh.exe")) return TF_PROGRAM;
    return exists(directory, 1) ? TF_OK : TF_DIRECTORY;
}

// 動態解析 API，舊版 Windows 也能從標準錯誤取得原因。
static __typeof__(&CreatePseudoConsole) create_console;
static __typeof__(&ResizePseudoConsole) resize_console;
static __typeof__(&ClosePseudoConsole) close_console;

// 啟動完成後各執行緒唯讀這些控制代碼。尺寸變更和關閉互斥。
static HPCON console;
static HANDLE feed, drain, job, shell;
static SRWLOCK console_lock = SRWLOCK_INIT;
static int closing;

// 只有三個操作都能使用才會啟動。
static int supported(void) {
    HMODULE kernel = GetModuleHandleW(L"kernel32.dll");
    FARPROC create = GetProcAddress(kernel, "CreatePseudoConsole");
    FARPROC resize = GetProcAddress(kernel, "ResizePseudoConsole");
    FARPROC close = GetProcAddress(kernel, "ClosePseudoConsole");
    if (!create || !resize || !close) return 0;
    memcpy(&create_console, &create, sizeof(create));
    memcpy(&resize_console, &resize, sizeof(resize));
    memcpy(&close_console, &close, sizeof(close));
    return 1;
}

// 建立兩條單向管線，主控台持有副本後立即放掉本端多餘的讀寫端。
static DWORD open_console(COORD size) {
    HANDLE reader, writer;
    if (!supported()) return TF_UNAVAILABLE;
    if (!CreatePipe(&reader, &feed, NULL, 0) || !CreatePipe(&drain, &writer, NULL, 0)) return TF_OPEN_ERROR;
    HRESULT result = create_console(size, reader, writer, 0, &console);
    CloseHandle(reader);
    CloseHandle(writer);
    return FAILED(result) ? TF_OPEN_ERROR : TF_OK;
}

// 工作物件只約束 shell。其他命令由主控台連線決定存續。
static int prepare_job(void) {
    job = CreateJobObjectW(NULL, NULL);
    if (!job) return 0;
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE |
                                             JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK;
    return SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
}

// 在子程序執行第一條指令前，同時指定主控台及工作物件。
static int prepare_start(STARTUPINFOEXW *info) {
    SIZE_T bytes = 0;
    info->StartupInfo.cb = sizeof(*info);
    InitializeProcThreadAttributeList(NULL, 2, 0, &bytes);
    LPPROC_THREAD_ATTRIBUTE_LIST attrs = malloc(bytes);
    if (!attrs || !InitializeProcThreadAttributeList(attrs, 2, 0, &bytes)) return 0;
    info->lpAttributeList = attrs;
    return UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
                                     console, sizeof(console), NULL, NULL) &&
           UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                     &job, sizeof(job), NULL, NULL);
}

// Windows PowerShell 啟動時會展開萬用字元。只用固定命令重新讀取程序的工作目錄。
static int build_command(WCHAR *command, size_t capacity) {
    const WCHAR *name = wcsrchr(program, L'\\') + 1;
    int literal = !_wcsicmp(name, L"powershell.exe") && wcspbrk(directory, L"[]`");
    const WCHAR *history = L"Set-PSReadLineOption -HistorySaveStyle SaveNothing -ErrorAction Stop";
    const WCHAR *location =
        L"Microsoft.PowerShell.Management\\Set-Location -LiteralPath ([Environment]::CurrentDirectory) -ErrorAction Stop";
    int count;
    if (body[4]) {
        count = swprintf(command, capacity, L"%ls -NoLogo -NoProfile -NoExit -Command \"%ls%ls%ls\"",
                         name, history, literal ? L"; " : L"", literal ? location : L"");
    } else if (literal) {
        count = swprintf(command, capacity, L"%ls -NoExit -Command \"%ls\"", name, location);
    } else {
        count = swprintf(command, capacity, L"%ls", name);
    }
    return count > 0 && (size_t)count < capacity;
}

// 只用固定參數。獨立的執行檔路徑由 CreateProcessW 的第一個參數傳入。
static int launch(void) {
    STARTUPINFOEXW info = {0};
    if (!prepare_job() || !prepare_start(&info)) return 0;
    if (!SetStdHandle(STD_INPUT_HANDLE, NULL) || !SetStdHandle(STD_OUTPUT_HANDLE, NULL) ||
        !SetStdHandle(STD_ERROR_HANDLE, NULL)) return 0;
    if (!SetEnvironmentVariableW(L"EM_PARENT_PROCESS_ID", NULL) && GetLastError() != ERROR_ENVVAR_NOT_FOUND)
        return 0;
    WCHAR command[512];
    if (!build_command(command, 512)) return 0;
    PROCESS_INFORMATION child = {0};
    BOOL started = CreateProcessW(program, command, NULL, NULL, FALSE, EXTENDED_STARTUPINFO_PRESENT,
                                  NULL, directory, &info.StartupInfo, &child);
    DeleteProcThreadAttributeList(info.lpAttributeList);
    free(info.lpAttributeList);
    if (!started) return 0;
    CloseHandle(child.hThread);
    shell = child.hProcess;
    return 1;
}

// 結束時不得再用已釋放的主控台。
static DWORD resize(void) {
    COORD size;
    if (length != sizeof(size) || !dimensions(&size)) return TF_SIZE_ERROR;
    AcquireSRWLockExclusive(&console_lock);
    BOOL failed = closing || FAILED(resize_console(console, size));
    ReleaseSRWLockExclusive(&console_lock);
    return failed ? TF_RESIZE : TF_OK;
}

// 傳送完整的位元組串，保留 Ctrl+C 和方向鍵等控制序列。
static DWORD transfer(void) {
    if (kind == 'S') return TF_DUPLICATE;
    if (kind == 'R') return resize();
    if (kind != 'D') return TF_UNKNOWN;
    DWORD written;
    if (!WriteFile(feed, body, length, &written, NULL) || written != length) return TF_SEND;
    return TF_OK;
}

// 輸入受阻時，主執行緒仍能處理 shell 結束與輸出失敗，但要等寫入返回後才會讀到輸入結尾。
static DWORD WINAPI read_input(void *unused) {
    (void)unused;
    for (;;) {
        DWORD result = packet();
        if (result == TF_END_INPUT) return TF_OK;
        if (result) return result;
        result = transfer();
        if (result) return result;
    }
}

// 從啟動前到關閉完成都必須持續讀取，否則主控台可能等候空間。
static DWORD WINAPI read_output(void *unused) {
    (void)unused;
    BYTE bytes[8192];
    DWORD n, written;
    for (;;) {
        if (!ReadFile(drain, bytes, sizeof(bytes), &n, NULL))
            return GetLastError() == ERROR_BROKEN_PIPE ? TF_OK : TF_OUTPUT;
        if (!n) return TF_OK;
        if (!WriteFile(output, bytes, n, &written, NULL) || written != n) return TF_OUTPUT;
    }
}

// 關閉本身也可能受阻，因此在主執行緒以外進行。
static DWORD WINAPI shutdown_console(void *unused) {
    (void)unused;
    AcquireSRWLockExclusive(&console_lock);
    closing = 1;
    ReleaseSRWLockExclusive(&console_lock);
    close_console(console);
    return TF_OK;
}

// 只查詢已結束的工作執行緒。
static DWORD status(HANDLE thread) {
    DWORD result;
    return GetExitCodeThread(thread, &result) ? result : TF_WAIT_ERROR;
}

// 留一秒給程序退出。主執行緒不等待可能停在 WriteFile 的輸入執行緒。
static DWORD complete(HANDLE out) {
    CloseHandle(job);
    HANDLE tasks[] = { CreateThread(NULL, 0, shutdown_console, NULL, 0, NULL), out };
    if (!tasks[0]) return TF_WAIT_ERROR;
    DWORD done = WaitForMultipleObjects(2, tasks, TRUE, 9000);
    if (done == WAIT_TIMEOUT) return TF_TIMEOUT_ERROR;
    if (done != WAIT_OBJECT_0) return TF_WAIT_ERROR;
    return status(out);
}

// 正常退出時讀完輸出。錯誤則立即退出程序，關閉所有剩餘控制代碼。
static DWORD run(COORD size) {
    DWORD result = open_console(size);
    if (result) return result;
    HANDLE out = CreateThread(NULL, 0, read_output, NULL, 0, NULL);
    if (!out || !launch()) return TF_LAUNCH;
    HANDLE in = CreateThread(NULL, 0, read_input, NULL, 0, NULL);
    if (!in) return TF_LAUNCH;
    HANDLE tasks[] = { shell, in, out };
    DWORD done = WaitForMultipleObjects(3, tasks, FALSE, INFINITE);
    if (done == WAIT_FAILED) return TF_WAIT_ERROR;
    if (done != WAIT_OBJECT_0) result = status(tasks[done - WAIT_OBJECT_0]);
    return result ? result : complete(out);
}

// 程式進入點。
int main(void) {
    input = GetStdHandle(STD_INPUT_HANDLE);
    output = GetStdHandle(STD_OUTPUT_HANDLE);
    errors = GetStdHandle(STD_ERROR_HANDLE);
    COORD size;
    DWORD result = startup(&size);
    return finish(result ? result : run(size));
}
