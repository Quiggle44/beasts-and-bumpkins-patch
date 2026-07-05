/* BeastsLauncher.exe - tiny native launcher for the Beasts and Bumpkins patch.
   Runs data\bb_launcher.ps1 (the GUI launcher) under Windows PowerShell 5.1
   with no console window. Ship it next to the data\ folder:

     BeastsLauncher.exe
     data\bb_launcher.ps1
     data\...                                              */
#include <windows.h>

int WINAPI WinMain(HINSTANCE hInst, HINSTANCE hPrev, LPSTR lpCmd, int nShow) {
    char exePath[MAX_PATH];
    GetModuleFileNameA(NULL, exePath, MAX_PATH);

    /* strip filename -> directory */
    char dir[MAX_PATH];
    lstrcpynA(dir, exePath, MAX_PATH);
    for (int i = lstrlenA(dir) - 1; i >= 0; i--) {
        if (dir[i] == '\\' || dir[i] == '/') { dir[i] = '\0'; break; }
    }

    /* the GUI launcher lives in data\bb_launcher.ps1 next to this exe */
    char ps1[MAX_PATH];
    wsprintfA(ps1, "%s\\data\\bb_launcher.ps1", dir);
    if (GetFileAttributesA(ps1) == INVALID_FILE_ATTRIBUTES) {
        MessageBoxA(NULL,
            "Could not find data\\bb_launcher.ps1 next to BeastsLauncher.exe.\n"
            "Keep BeastsLauncher.exe and the data folder together.",
            "Beasts and Bumpkins", MB_ICONERROR);
        return 1;
    }

    char cmdline[MAX_PATH * 2];
    wsprintfA(cmdline,
        "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File \"%s\"", ps1);

    STARTUPINFOA si; ZeroMemory(&si, sizeof(si)); si.cb = sizeof(si);
    PROCESS_INFORMATION pi;
    if (!CreateProcessA(NULL, cmdline, NULL, NULL, FALSE,
                        CREATE_NO_WINDOW, NULL, dir, &si, &pi)) {
        MessageBoxA(NULL, "Failed to start the PowerShell launcher.",
                    "Beasts and Bumpkins", MB_ICONERROR);
        return 1;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return 0;
}
