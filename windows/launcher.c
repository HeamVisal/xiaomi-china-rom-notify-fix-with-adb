/* Windows x64 entry point. All imports are from the Windows system DLL. */
typedef unsigned short WCHAR;
typedef unsigned long long word;
typedef unsigned int DWORD;
typedef void *HANDLE;
#define WINAPI __attribute__((ms_abi))
extern DWORD WINAPI GetSystemDirectoryW(WCHAR *, DWORD);
extern DWORD WINAPI GetModuleFileNameW(HANDLE, WCHAR *, DWORD);
extern int WINAPI CreateProcessW(const WCHAR *, WCHAR *, HANDLE, HANDLE, int, DWORD,
                                HANDLE, const WCHAR *, void *, void *);
extern DWORD WINAPI WaitForSingleObject(HANDLE, DWORD);
extern void WINAPI ExitProcess(DWORD);
extern int WINAPI GetExitCodeProcess(HANDLE, DWORD *);
extern int WINAPI WriteConsoleW(HANDLE, const WCHAR *, DWORD, DWORD *, HANDLE);
extern HANDLE WINAPI GetStdHandle(DWORD);
extern int WINAPI ReadConsoleW(HANDLE, WCHAR *, DWORD, DWORD *, HANDLE);
extern WCHAR command[];
static WCHAR host[1024], folder[32768];
static struct { DWORD size; unsigned char rest[100]; } startup = {104};
static struct { HANDLE process, thread; DWORD processId, threadId; } child;

static void fail(void) {
    const WCHAR message[] = L"Could not start Windows PowerShell. Press Enter to close.\r\n";
    WCHAR key[2];
    DWORD count;
    WriteConsoleW(GetStdHandle(-11), message, sizeof(message)/2-1, &count, 0);
    ReadConsoleW(GetStdHandle(-10), key, 2, &count, 0);
    ExitProcess(1);
}

void WINAPI start(void) {
    DWORD length = GetSystemDirectoryW(host, 900);
    if (!length || length >= 900) fail();
    const WCHAR suffix[] = L"\\WindowsPowerShell\\v1.0\\powershell.exe";
    for (unsigned i=0; i<sizeof(suffix)/2; i++) host[length+i] = suffix[i];
    length = GetModuleFileNameW(0, folder, 32768);
    if (!length || length >= 32768) fail();
    while (length && folder[length-1] != '\\') length--;
    folder[length] = 0;
    if (!CreateProcessW(host, command, 0, 0, 0, 0, 0, folder, &startup, &child)) fail();
    WaitForSingleObject(child.process, -1);
    DWORD code = 1;
    GetExitCodeProcess(child.process, &code);
    ExitProcess(code);
}
