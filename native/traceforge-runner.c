// 一次執行只啟動一個主程式。退出時由 Windows 回收所有控制代碼。
#define _WIN32_WINNT 0x0A00
#define NTDDI_VERSION 0x0A000006
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

#define PACKET_LIMIT 65536
#define COMMAND_LIMIT 32767

// 啟動後重用封包緩衝區轉送輸出。命令列的最後一格保留為零。
static char data[PACKET_LIMIT];
static WCHAR fields[PACKET_LIMIT], command[COMMAND_LIMIT], *directory;
static size_t used;
static HANDLE job, inherited[2], source, output;

// 主程式的錯誤另併入一般輸出，此處只寫入執行器診斷。
static int fail(const char *message) {
    DWORD written;
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), message, (DWORD)strlen(message), &written, NULL);
    return 1;
}

// 只讀指定長度，後續輸入留給主程式直接讀取。
static BOOL receive(char *dest, DWORD size) {
    while (size) {
        DWORD count;
        if (!ReadFile(inherited[0], dest, size, &count, NULL) || !count) return FALSE;
        dest += count;
        size -= count;
    }
    return TRUE;
}

// 限定以磁碟機開頭的完整路徑，區分執行檔與工作目錄。
static BOOL valid_path(const WCHAR *path, BOOL folder) {
    if (!((*path >= L'A' && *path <= L'Z') || (*path >= L'a' && *path <= L'z'))) return FALSE;
    if (path[1] != L':' || path[2] != L'\\') return FALSE;
    DWORD flags = GetFileAttributesW(path);
    if (flags == INVALID_FILE_ATTRIBUTES) return FALSE;
    if (flags & FILE_ATTRIBUTE_DIRECTORY) return folder;
    const WCHAR *suffix = wcsrchr(path, L'.');
    return !folder && suffix && !_wcsicmp(suffix, L".exe");
}

// 在執行器自己的環境內按順序取代同名項目。
static BOOL set_variable(WCHAR *field) {
    WCHAR *sep = wcschr(field, L'=');
    if (!sep || sep == field) return FALSE;
    *sep = 0;
    return SetEnvironmentVariableW(field, sep + 1);
}

// 寫入前先檢查 Windows 的命令列長度上限。
static BOOL append(WCHAR value) {
    if (used >= COMMAND_LIMIT - 1) return FALSE;
    command[used++] = value;
    return TRUE;
}

// 僅在引號之前加倍反斜線，內嵌引號本身另加一個反斜線。
static BOOL quote(const WCHAR *arg) {
    if (used && !append(L' ')) return FALSE;
    if (!append(L'"')) return FALSE;
    while (*arg) {
        const WCHAR *start = arg;
        while (*arg == L'\\') ++arg;
        size_t count = arg - start;
        if (!*arg || *arg == L'"') count *= 2;
        if (*arg == L'"') ++count;
        for (size_t i = 0; i < count; ++i) if (!append(L'\\')) return FALSE;
        if (*arg && !append(*arg++)) return FALSE;
    }
    return append(L'"');
}

// 最後一欄必須以零結束，確保每次尋找欄尾都在已解碼的範圍內。
static BOOL prepare(void) {
    DWORD size;
    if (!receive((char *)&size, sizeof(size)) || !size || size > PACKET_LIMIT) return FALSE;
    if (!receive(data, size) || data[size - 1]) return FALSE;
    int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, data, size, fields, PACKET_LIMIT);
    if (!length || !valid_path(fields, FALSE) || !quote(fields)) return FALSE;
    WCHAR *end = fields + length;
    directory = fields + wcslen(fields) + 1;
    if (directory >= end || !valid_path(directory, TRUE)) return FALSE;
    WCHAR *p = directory + wcslen(directory) + 1;
    while (p < end && *p) {
        WCHAR *next = p + wcslen(p) + 1;
        if (!set_variable(p)) return FALSE;
        p = next;
    }
    if (p == end) return FALSE;
    if (!SetEnvironmentVariableW(L"EM_PARENT_PROCESS_ID", NULL) && GetLastError() != ERROR_ENVVAR_NOT_FOUND)
        return FALSE;
    for (++p; p < end; p += wcslen(p) + 1) {
        if (!quote(p)) return FALSE;
    }
    return TRUE;
}

// 僅在主程式仍由執行器管理時，關閉工作物件才終止程序樹。
static BOOL terminate_on_close(BOOL enabled) {
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {0};
    limits.BasicLimitInformation.LimitFlags = enabled ? JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE : 0;
    return SetInformationJobObject(job, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
}

// 建立程序時即納入工作物件，只允許繼承輸入和合併輸出的管線。
static BOOL attributes(STARTUPINFOEXW *info) {
    SIZE_T bytes = 0;
    InitializeProcThreadAttributeList(NULL, 2, 0, &bytes);
    info->lpAttributeList = malloc(bytes);
    if (!info->lpAttributeList || !InitializeProcThreadAttributeList(info->lpAttributeList, 2, 0, &bytes))
        return FALSE;
    for (int i = 0; i < 2; ++i) {
        if (!SetHandleInformation(inherited[i], HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT)) return FALSE;
    }
    return UpdateProcThreadAttribute(info->lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                     &job, sizeof(job), NULL, NULL)
        && UpdateProcThreadAttribute(info->lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                     inherited, sizeof(inherited), NULL, NULL);
}

// 不建立主控台，保留主程式自行顯示視窗的能力。
static HANDLE launch(void) {
    STARTUPINFOEXW info = {0};
    PROCESS_INFORMATION child = {0};
    job = CreateJobObjectW(NULL, NULL);
    if (!job || !terminate_on_close(TRUE)) return NULL;
    if (!CreatePipe(&source, &inherited[1], NULL, PACKET_LIMIT) || !attributes(&info)) return NULL;
    // 寫入程序退出時，尚未完成的寫入可能在查詢之後被取消。
    DWORD mode = PIPE_NOWAIT;
    if (!SetNamedPipeHandleState(source, &mode, NULL, NULL)) return NULL;
    info.StartupInfo.cb = sizeof(info);
    info.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    info.StartupInfo.hStdInput = inherited[0];
    info.StartupInfo.hStdOutput = info.StartupInfo.hStdError = inherited[1];
    DWORD flags = EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW | CREATE_DEFAULT_ERROR_MODE;
    if (!CreateProcessW(fields, command, NULL, NULL, TRUE, flags, NULL, directory, &info.StartupInfo, &child))
        return NULL;
    CloseHandle(child.hThread);
    // 保留輸入讀端直到退出，避免主程式關閉輸入後，Emacs 再送資料時斷線。
    CloseHandle(inherited[1]);
    return child.hProcess;
}

// 原樣轉送目前已在管線中的資料，不等待下一次寫入。
static BOOL forward(DWORD remaining) {
    while (remaining) {
        DWORD count, written;
        DWORD size = remaining > sizeof(data) ? sizeof(data) : remaining;
        if (!ReadFile(source, data, size, &count, NULL)) {
            DWORD error = GetLastError();
            return error == ERROR_NO_DATA || error == ERROR_BROKEN_PIPE;
        }
        if (!count) return TRUE;
        if (!WriteFile(output, data, count, &written, NULL) || written != count) return FALSE;
        remaining -= count;
    }
    return TRUE;
}

// 沒有輸出時短暫等待主程式，寫入端全數關閉後直接等到主程式結束。
static BOOL relay(HANDLE child) {
    for (;;) {
        DWORD available = 0;
        BOOL open = PeekNamedPipe(source, NULL, 0, NULL, &available, NULL);
        if (!open && GetLastError() != ERROR_BROKEN_PIPE) return FALSE;
        DWORD delay = open ? 8 : INFINITE;
        DWORD status = WaitForSingleObject(child, available ? 0 : delay);
        if (status == WAIT_OBJECT_0) return TRUE;
        if (status != WAIT_TIMEOUT || !forward(available)) return FALSE;
    }
}

// 只讀取主程式退出後看到的剩餘資料，避免等候仍在執行的後代程序。
static BOOL drain(void) {
    DWORD available;
    if (!PeekNamedPipe(source, NULL, 0, NULL, &available, NULL)) return GetLastError() == ERROR_BROKEN_PIPE;
    return forward(available);
}

// Windows Emacs 只取得低八位元，由獨立管線回報完整的無號數值。
static BOOL report_exit(DWORD code) {
    char line[sizeof("EXIT=4294967295\n")];
    int size = snprintf(line, sizeof(line), "EXIT=%lu\n", code);
    DWORD written;
    return size > 0 && (size_t)size < sizeof(line)
        && WriteFile(GetStdHandle(STD_ERROR_HANDLE), line, (DWORD)size, &written, NULL)
        && written == (DWORD)size;
}

int main(void) {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX | SEM_NOOPENFILEERRORBOX);
    inherited[0] = GetStdHandle(STD_INPUT_HANDLE);
    output = GetStdHandle(STD_OUTPUT_HANDLE);
    if (!prepare()) return fail("執行器啟動資料無效\n");
    HANDLE child = launch();
    if (!child) return fail("無法啟動主程式\n");
    if (!relay(child)) return fail("等待主程式或轉送輸出失敗\n");
    if (!terminate_on_close(FALSE)) return fail("無法解除程序樹管理\n");
    if (!drain()) return fail("無法轉送剩餘輸出\n");
    DWORD code;
    if (!GetExitCodeProcess(child, &code)) return fail("無法讀取結束碼\n");
    if (!report_exit(code)) return 1;
    ExitProcess(code);
}
