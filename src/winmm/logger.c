/* Diagnostic winmm.dll proxy: logs all mciSendString calls, returns success
   so the game's music thread proceeds through open->set->play. All other
   winmm exports are forwarded to winmm_orig.dll (a copy of the real winmm)
   via the .def file. */
#include <windows.h>
#include <stdio.h>

static FILE* lg = NULL;
static CRITICAL_SECTION cs;
static volatile LONG inited = 0;

static void logline(const char* prefix, const char* cmd) {
    if (InterlockedCompareExchange(&inited, 1, 0) == 0) {
        InitializeCriticalSection(&cs);
    }
    EnterCriticalSection(&cs);
    if (!lg) lg = fopen("H:\\games_nvme\\bb-dev\\work\\mci.log", "a");
    if (lg) { fprintf(lg, "%s%s\n", prefix, cmd ? cmd : "(null)"); fflush(lg); }
    LeaveCriticalSection(&cs);
}

MCIERROR WINAPI mciSendStringA(LPCSTR cmd, LPSTR ret, UINT cch, HWND h) {
    logline("A: ", cmd);
    if (ret && cch) ret[0] = 0;
    return 0;
}

MCIERROR WINAPI mciSendStringW(LPCWSTR cmd, LPWSTR ret, UINT cch, HWND h) {
    char buf[1024];
    if (cmd) WideCharToMultiByte(CP_ACP, 0, cmd, -1, buf, sizeof(buf), NULL, NULL);
    else buf[0] = 0;
    logline("W: ", buf);
    if (ret && cch) ret[0] = 0;
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE h, DWORD reason, LPVOID p) {
    (void)h; (void)p;
    if (reason == DLL_PROCESS_ATTACH) logline("", "=== DLL_PROCESS_ATTACH (logging proxy active) ===");
    return TRUE;
}
