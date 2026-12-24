/* TraceForge 工作台的 Windows 連按 Shift 通知。 */
#include <windows.h>
#include <imm.h>
#include <io.h>
#include <emacs-module.h>
#include "shift.h"

__declspec(dllexport) int plugin_is_GPL_compatible;

/* 只有 Emacs 端存取掛接代號。 */
static HHOOK hook;

/* 執行緒安全。Emacs 的啟用、取件和停用只等候短暫的狀態更新或單位元組寫入。
   GUI 執行緒遇到鎖定即略過。視窗查詢、解除掛接和 Lisp 呼叫都在鎖外。 */
static SRWLOCK lock = SRWLOCK_INIT;
static HWND target;                    /* 接受手勢的主視窗。 */
static int channel = -1;               /* 模組擁有的管道寫端。 */
static struct shift_sequence sequence; /* 主視窗目前的手勢進度。 */
static int pending;                    /* 管道未讀時禁止重複寫入。 */
static DWORD completed;                /* 第二次放開的訊息時間，毫秒。 */

/* 只詢問組字長度，沒有輸入內容時允許手勢。 */
static int composing(HWND window)
{
    HIMC context = ImmGetContext(window);
    if (!context)
        return 0;
    LONG length = ImmGetCompositionStringW(context, GCS_COMPSTR, NULL, 0);
    ImmReleaseContext(window, context);
    return length > 0 || length == IMM_ERROR_GENERAL;
}

/* 限定能接收獨立 Shift 按放的前景編輯狀態。 */
static int available(HWND window)
{
    GUITHREADINFO info = {.cbSize = sizeof(info)};
    DWORD modal = GUI_INMENUMODE | GUI_INMOVESIZE | GUI_POPUPMENUMODE | GUI_SYSTEMMENUMODE;
    if (!GetGUIThreadInfo(GetCurrentThreadId(), &info) || info.hwndFocus != window
        || (info.flags & modal) || GetForegroundWindow() != window)
        return 0;
    const int keys[] = {VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN, VK_LBUTTON,
                        VK_RBUTTON, VK_MBUTTON, VK_XBUTTON1, VK_XBUTTON2};
    for (size_t i = 0; i < sizeof(keys) / sizeof(*keys); ++i)
        if (GetKeyState(keys[i]) & 0x8000)
            return 0;
    return !composing(window);
}

/* 無關鍵的種類只區分是否要限制緊接著的手勢。 */
static enum shift_input classify(const MSG *message)
{
    UINT kind = message->message;
    if (kind >= WM_MOUSEFIRST || kind < WM_KEYFIRST)
        return INTERRUPT;
    if (message->wParam != VK_SHIFT)
        return message->wParam == VK_ESCAPE || message->wParam == VK_TAB ? ESC_OR_TAB : OTHER_KEY;
    if ((kind != WM_KEYDOWN && kind != WM_KEYUP) || !available(message->hwnd))
        return INTERRUPT;
    if (kind == WM_KEYUP)
        return RELEASE;
    return message->lParam & (1u << 30) ? INTERRUPT : PRESS;
}

/* 只處理取出的鍵盤、按鈕及滾輪訊息。 */
static int relevant(UINT kind)
{
    return kind == WM_KEYDOWN || kind == WM_KEYUP || kind == WM_SYSKEYDOWN
        || kind == WM_SYSKEYUP || (kind > WM_MOUSEFIRST && kind <= WM_MOUSELAST)
        || (kind >= WM_NCLBUTTONDOWN && kind <= WM_NCXBUTTONDBLCLK);
}

/* 不把一般輸入帶出 GUI 執行緒。 */
static void observe(const MSG *message)
{
    if (!relevant(message->message) || !TryAcquireSRWLockShared(&lock))
        return;
    HWND window = target;
    ReleaseSRWLockShared(&lock);
    if (!window)
        return;
    enum shift_input input = message->hwnd == window ? classify(message) : INTERRUPT;
    if (!TryAcquireSRWLockExclusive(&lock))
        return;
    if (window == target && shift_step(&sequence, input, message->time) && !pending) {
        completed = message->time;
        pending = _write(channel, ".", 1) == 1;
    }
    ReleaseSRWLockExclusive(&lock);
}

/* 不修改或吞掉 Windows 訊息。 */
static LRESULT CALLBACK on_message(int code, WPARAM mode, LPARAM data)
{
    if (code == HC_ACTION && mode == PM_REMOVE)
        observe((const MSG *)data);
    return CallNextHookEx(NULL, code, mode, data);
}

/* 只允許本行程的頂層視窗，絕不以零執行緒代號掛接。 */
static DWORD window_thread(HWND window)
{
    DWORD pid = 0;
    DWORD tid = GetWindowThreadProcessId(window, &pid);
    return tid && pid == GetCurrentProcessId() && GetAncestor(window, GA_ROOT) == window ? tid : 0;
}

/* 接受的兩個參數依序是主視窗代號和 Emacs 專用通知管道，重複啟用傳回 nil。 */
static emacs_value attach(emacs_env *env, ptrdiff_t count, emacs_value *args, void *data)
{
    (void)count;
    (void)data;
    emacs_value nil = env->intern(env, "nil");
    HWND window = (HWND)(intptr_t)env->extract_integer(env, args[0]);
    if (env->non_local_exit_check(env) || hook)
        return nil;
    DWORD tid = window_thread(window);
    if (!tid)
        return nil;
    int fd = env->open_channel(env, args[1]);
    if (fd < 0 || env->non_local_exit_check(env))
        return nil;
    hook = SetWindowsHookExW(WH_GETMESSAGE, on_message, NULL, tid);
    if (!hook) {
        _close(fd);
        return nil;
    }
    AcquireSRWLockExclusive(&lock);
    channel = fd;
    target = window;
    sequence = (struct shift_sequence){0};
    pending = 0;
    ReleaseSRWLockExclusive(&lock);
    return env->intern(env, "t");
}

/* 管道讀取後確認消費，回傳自放開至今的毫秒數，無通知傳回 nil。 */
static emacs_value take(emacs_env *env, ptrdiff_t count, emacs_value *args, void *data)
{
    (void)count;
    (void)args;
    (void)data;
    AcquireSRWLockExclusive(&lock);
    int ready = pending;
    DWORD stamp = completed;
    pending = 0;
    ReleaseSRWLockExclusive(&lock);
    return ready ? env->make_integer(env, GetTickCount() - stamp) : env->intern(env, "nil");
}

/* 先停止接受通知，確保卸下後仍在執行的回呼無法使用已關閉的管道。 */
static emacs_value detach(emacs_env *env, ptrdiff_t count, emacs_value *args, void *data)
{
    (void)count;
    (void)args;
    (void)data;
    AcquireSRWLockExclusive(&lock);
    int fd = channel;
    channel = -1;
    target = NULL;
    pending = 0;
    ReleaseSRWLockExclusive(&lock);
    if (fd >= 0)
        _close(fd);
    if (hook && !UnhookWindowsHookEx(hook))
        return env->intern(env, "nil");
    hook = NULL;
    return env->intern(env, "t");
}

/* 只有共用 msvcrt 檔案描述元表時，模組才可寫入並關閉 Emacs 的管道副本。 */
static int compatible_pipe(void)
{
    const BYTE *base = (const BYTE *)GetModuleHandleW(NULL);
    const IMAGE_DOS_HEADER *dos = (const IMAGE_DOS_HEADER *)base;
    const IMAGE_NT_HEADERS *nt = (const IMAGE_NT_HEADERS *)(base + dos->e_lfanew);
    DWORD offset = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress;
    if (!offset)
        return 0;
    const IMAGE_IMPORT_DESCRIPTOR *entry = (const IMAGE_IMPORT_DESCRIPTOR *)(base + offset);
    for (; entry->Name; ++entry) {
        if (_stricmp((const char *)(base + entry->Name), "msvcrt.dll"))
            continue;
        const IMAGE_THUNK_DATA *table = (const IMAGE_THUNK_DATA *)(base + entry->FirstThunk);
        HMODULE crt = GetModuleHandleW(L"msvcrt.dll");
        uintptr_t pipe_address = (uintptr_t)GetProcAddress(crt, "_pipe");
        uintptr_t dup_address = (uintptr_t)GetProcAddress(crt, "_dup");
        int uses_pipe = 0, uses_dup = 0;
        for (; table->u1.Function; ++table) {
            uses_pipe |= table->u1.Function == pipe_address;
            uses_dup |= table->u1.Function == dup_address;
        }
        return uses_pipe && uses_dup;
    }
    return 0;
}

/* 模組提供給 Emacs 的私有介面。 */
struct binding {
    const char *name;          /* Lisp 符號名稱。 */
    ptrdiff_t arity;           /* 必填參數個數。 */
    emacs_function function;   /* 只在 Emacs 呼叫期間使用。 */
    const char *description;   /* Lisp 說明。 */
};

/* 只登記呼叫介面，尚未啟用通知。 */
__declspec(dllexport) int emacs_module_init(struct emacs_runtime *runtime)
{
    if (runtime->size < (ptrdiff_t)sizeof(*runtime) || !compatible_pipe())
        return 1;
    emacs_env *env = runtime->get_environment(runtime);
    if (env->size < (ptrdiff_t)sizeof(*env))
        return 1;
    const struct binding bindings[] = {
        {"traceforge-shift--attach", 2, attach, "開始監看指定視窗，以管道通知。"},
        {"traceforge-shift--take", 0, take, "消費本次通知，傳回已過毫秒數或 nil。"},
        {"traceforge-shift--detach", 0, detach, "停止監看並關閉寫端。"}
    };
    emacs_value fset = env->intern(env, "fset");
    for (size_t i = 0; i < sizeof(bindings) / sizeof(*bindings); ++i) {
        const struct binding *item = &bindings[i];
        emacs_value args[] = {env->intern(env, item->name),
                              env->make_function(env, item->arity, item->arity,
                                                 item->function, item->description, NULL)};
        if (env->non_local_exit_check(env))
            return 1;
        env->funcall(env, fset, 2, args);
        if (env->non_local_exit_check(env))
            return 1;
    }
    return 0;
}
