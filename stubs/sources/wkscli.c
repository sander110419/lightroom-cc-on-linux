// wkscli.c — stub for WKSCLI.DLL
//
// On real Windows, wkscli.dll contains the actual workstation-service client
// implementation that netapi32.dll forwards to. Wine inverts this: wine's
// netapi32 has the real NetWkstaGetInfo / NetWkstaUserGetInfo, and wine
// doesn't ship wkscli.dll at all. Adobe Lightroom CC imports those two
// symbols directly from wkscli (it walked the real-Windows DLL chain when
// it was compiled), so the LR process fails to load.
//
// This stub re-forwards the two calls back to netapi32 at runtime, so wine's
// own implementation is what actually runs. Net result: LR sees the symbols
// it expects, and the workstation info it gets is real.
//
// Build:
//   x86_64-w64-mingw32-gcc -shared -o wkscli.dll wkscli.c \
//     -Wl,--kill-at -nostartfiles -lkernel32
//
// Install:
//   copy into both wineprefix/drive_c/windows/system32/ and the LR install
//   directory (drive_c/Program Files/Adobe/Adobe Lightroom CC/).

#include <windows.h>
#include <lm.h>

// Forward declarations -- types from <lm.h>
typedef DWORD (WINAPI *PFN_NetWkstaGetInfo)(LPWSTR, DWORD, LPBYTE*);
typedef DWORD (WINAPI *PFN_NetWkstaUserGetInfo)(LPWSTR, DWORD, LPBYTE*);

__declspec(dllexport) DWORD WINAPI NetWkstaGetInfo(LPWSTR servername, DWORD level, LPBYTE *bufptr) {
    HMODULE h = LoadLibraryA("netapi32.dll");
    if (!h) return ERROR_NOT_SUPPORTED;
    PFN_NetWkstaGetInfo fn = (PFN_NetWkstaGetInfo)GetProcAddress(h, "NetWkstaGetInfo");
    if (!fn) return ERROR_NOT_SUPPORTED;
    return fn(servername, level, bufptr);
}

__declspec(dllexport) DWORD WINAPI NetWkstaUserGetInfo(LPWSTR reserved, DWORD level, LPBYTE *bufptr) {
    HMODULE h = LoadLibraryA("netapi32.dll");
    if (!h) return ERROR_NOT_SUPPORTED;
    PFN_NetWkstaUserGetInfo fn = (PFN_NetWkstaUserGetInfo)GetProcAddress(h, "NetWkstaUserGetInfo");
    if (!fn) return ERROR_NOT_SUPPORTED;
    return fn(reserved, level, bufptr);
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) { return TRUE; }
