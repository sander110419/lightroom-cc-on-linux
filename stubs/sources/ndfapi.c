// ndfapi.c — stub for NDFAPI.DLL
//
// Wine 11.8 does not ship NDFAPI.DLL. On real Windows this DLL powers the
// "Network Diagnostics Framework" — the wizard that pops up when you click
// "Diagnose this connection" in a browser or sysapp. Adobe Lightroom CC
// static-imports NdfCreateConnectivityIncident / NdfExecuteDiagnosis /
// NdfCloseIncident from it, so the LR process won't even load without it.
//
// Lightroom only actually invokes these functions if the user explicitly
// asks it to diagnose a network problem (which we don't), so returning
// E_NOTIMPL (0x80004001) from every entry point is enough to satisfy the
// loader and let LR start.
//
// Build:
//   x86_64-w64-mingw32-gcc -shared -o NDFAPI.DLL ndfapi.c \
//     -Wl,--kill-at -nostartfiles -lkernel32
//
// Install:
//   copy into both wineprefix/drive_c/windows/system32/ and the LR install
//   directory (drive_c/Program Files/Adobe/Adobe Lightroom CC/).

#include <windows.h>

// Return E_NOTIMPL (0x80004001) -- callers should fall back gracefully.
__declspec(dllexport) HRESULT __stdcall NdfCreateConnectivityIncident(void *p, void **out) { (void)p; if (out) *out = NULL; return 0x80004001; }
__declspec(dllexport) HRESULT __stdcall NdfCreateWebIncident(const wchar_t *url, void **out) { (void)url; if (out) *out = NULL; return 0x80004001; }
__declspec(dllexport) HRESULT __stdcall NdfCreateWinSockIncident(void *p, const wchar_t *host, unsigned short port, const wchar_t *appid, void **out) { (void)p; (void)host; (void)port; (void)appid; if (out) *out = NULL; return 0x80004001; }
__declspec(dllexport) HRESULT __stdcall NdfExecuteDiagnosis(void *inc, void *hwnd) { (void)inc; (void)hwnd; return 0x80004001; }
__declspec(dllexport) HRESULT __stdcall NdfCloseIncident(void *inc) { (void)inc; return 0; }
__declspec(dllexport) HRESULT __stdcall NdfGetTraceFile(void *inc, wchar_t **out) { (void)inc; if (out) *out = NULL; return 0x80004001; }
__declspec(dllexport) HRESULT __stdcall NdfDiagnoseIncident(void *inc, DWORD secs, DWORD flags) { (void)inc; (void)secs; (void)flags; return 0x80004001; }

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) { (void)hinst; (void)reason; (void)reserved; return TRUE; }
