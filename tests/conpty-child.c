// code-mereology-leaf: native/sd-leaf-conpty.md
#define UNICODE
#include <windows.h>
#include <stdio.h>
#include <string.h>

// 以不同檔名區分連著主控台的命令和獨立視窗程式。
static int wait_for_release(const char *name) {
    DWORD mode;
    int attached = GetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), &mode) != 0;
    if (attached != (strcmp(name, "attached") == 0)) return 1;
    FILE *file = fopen(name, "w");
    if (!file) return 2;
    fprintf(file, "%lu", GetCurrentProcessId());
    if (fclose(file)) return 3;
    for (int i = 0; i < 600; ++i) {
        if (GetFileAttributesW(L"release") != INVALID_FILE_ATTRIBUTES) return 0;
        Sleep(50);
    }
    return 4;
}

// 子程序各自確認是否附掛主控台，再向測試端回報 PID。
static int start_child(WCHAR *command) {
    STARTUPINFOW info = {0};
    info.cb = sizeof(info);
    PROCESS_INFORMATION child;
    if (!CreateProcessW(NULL, command, NULL, NULL, FALSE, 0, NULL, NULL, &info, &child)) return 0;
    CloseHandle(child.hThread);
    CloseHandle(child.hProcess);
    return 1;
}

// 以測試執行檔代替會載入個人設定的 shell。僅接受測試專用的控制指令。
int main(int argc, char **argv) {
    if (argc == 2 && (!strcmp(argv[1], "attached") || !strcmp(argv[1], "detached")))
        return wait_for_release(argv[1]);
    if (GetFileAttributesW(L"report-args") != INVALID_FILE_ATTRIBUTES) {
        FILE *args = fopen("args", "wb");
        if (!args) return 11;
        fputs(GetCommandLineA(), args);
        if (fclose(args)) return 12;
        puts("ARGS-DONE");
        return 0;
    }
    if (argc != 1) return 5;
    FILE *report = fopen("shell", "w");
    if (!report) return 6;
    fprintf(report, "%lu", GetCurrentProcessId());
    if (fclose(report)) return 7;
    puts("SHELL-READY");
    fflush(stdout);
    char line[32];
    if (!fgets(line, sizeof(line), stdin)) return 8;
    if (strncmp(line, "children", 8) == 0) {
        WCHAR console[] = L".\\child.exe attached";
        WCHAR window[] = L".\\window.exe detached";
        if (!start_child(console) || !start_child(window)) return 9;
        if (!fgets(line, sizeof(line), stdin)) return 10;
    }
    puts("SHELL-DONE");
    return 0;
}
