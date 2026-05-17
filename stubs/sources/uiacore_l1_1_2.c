// uiacore_l1_1_2.c — stub for ext-ms-win-uiacore-l1-1-2.dll
//
// This is an API-set DLL — on real Windows it's a tiny forwarder whose
// import-name (ext-ms-win-uiacore-l1-1-2.dll) maps via apisetschema.dll to
// the real uiautomationcore.dll. Wine's apisetschema doesn't know about
// version 1.2 of this set, so the forwarder is effectively missing.
//
// Wine's uiautomationcore.dll implements every Uia* function Lightroom uses
// EXCEPT UiaDisconnectAllProviders, which is only in the 1.2 set. Lightroom
// happens to static-import just that one symbol from the api-set DLL, so
// the entire process fails to load.
//
// UiaDisconnectAllProviders is meant to detach all UI Automation providers
// the calling process has registered. Returning S_OK is safe here:
// Lightroom isn't actually being inspected by an Assistive Technology
// client under wine, so there's nothing to disconnect.
//
// Build:
//   x86_64-w64-mingw32-gcc -shared -o ext-ms-win-uiacore-l1-1-2.dll \
//     uiacore_l1_1_2.c -Wl,--kill-at -nostartfiles -lkernel32
//
// Install:
//   copy into both wineprefix/drive_c/windows/system32/ and the LR install
//   directory (drive_c/Program Files/Adobe/Adobe Lightroom CC/).
//   The on-disk filename MUST be "ext-ms-win-uiacore-l1-1-2.dll" (matching
//   the import-table name Lightroom hard-codes).

#include <windows.h>

__declspec(dllexport) HRESULT WINAPI UiaDisconnectAllProviders(void) {
    return 0;  // S_OK
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) { return TRUE; }
