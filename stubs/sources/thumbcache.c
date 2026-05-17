/*
 * Stub thumbcache.dll for Wine — registers CLSID_LocalThumbnailCache
 * {50ef4544-ac9f-4a8e-b21b-8a26180db13f} so apps (Adobe Lightroom CC)
 * that CoCreateInstance() it don't get REGDB_E_CLASSNOTREG and then
 * deref a NULL pointer.
 *
 * IThumbnailCache::GetThumbnail returns S_OK with NULL bitmap so callers
 * see "no cached thumbnail" and fall back to their own extraction path.
 * If the caller passed NULL out-pointers we just return S_OK.
 *
 * Built as a plain Win32 DLL with MinGW. No vtable provided by the SDK
 * because <thumbcache.h> doesn't ship one for C — we hand-roll the
 * IUnknown + IThumbnailCache vtables.
 */

#define COBJMACROS
#define INITGUID
#include <windows.h>
#include <objbase.h>
#include <shlobj.h>
#include <unknwn.h>

// ===== GUIDs =====
// CLSID_LocalThumbnailCache
static const GUID CLSID_LocalThumbnailCache_local =
    {0x50ef4544,0xac9f,0x4a8e,{0xb2,0x1b,0x8a,0x26,0x18,0x0d,0xb1,0x3f}};
// IID_IThumbnailCache
static const GUID IID_IThumbnailCache_local =
    {0xf676c15d,0x596a,0x4ce2,{0x82,0x34,0x33,0x99,0x6f,0x44,0x5d,0xb1}};

// ===== Types from thumbcache.idl =====
typedef struct WTS_THUMBNAILID { BYTE rgbKey[16]; } WTS_THUMBNAILID;
typedef enum { WTS_FLAGS_dummy = 0 } WTS_FLAGS;
typedef enum { WTS_CACHEFLAGS_dummy = 0 } WTS_CACHEFLAGS;

// Forward
typedef struct ISharedBitmap ISharedBitmap;
typedef struct IShellItem IShellItem;

// ===== IThumbnailCache vtable =====
typedef struct IThumbnailCache IThumbnailCache;
typedef struct IThumbnailCacheVtbl {
    HRESULT (STDMETHODCALLTYPE *QueryInterface)(IThumbnailCache *This, REFIID riid, void **ppv);
    ULONG   (STDMETHODCALLTYPE *AddRef)(IThumbnailCache *This);
    ULONG   (STDMETHODCALLTYPE *Release)(IThumbnailCache *This);
    HRESULT (STDMETHODCALLTYPE *GetThumbnail)(IThumbnailCache *This,
        IShellItem *pShellItem, UINT cxyRequestedThumbSize, WTS_FLAGS flags,
        ISharedBitmap **ppvThumb, WTS_CACHEFLAGS *pOutFlags, WTS_THUMBNAILID *pThumbnailID);
    HRESULT (STDMETHODCALLTYPE *GetThumbnailByID)(IThumbnailCache *This,
        WTS_THUMBNAILID thumbnailID, UINT cxyRequestedThumbSize,
        ISharedBitmap **ppvThumb, WTS_CACHEFLAGS *pOutFlags);
} IThumbnailCacheVtbl;

struct IThumbnailCache {
    const IThumbnailCacheVtbl *lpVtbl;
    LONG ref;
};

// ===== IThumbnailCache method implementations =====
static HRESULT STDMETHODCALLTYPE TC_QueryInterface(IThumbnailCache *This, REFIID riid, void **ppv) {
    if (!ppv) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IThumbnailCache_local)) {
        *ppv = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE TC_AddRef(IThumbnailCache *This) {
    return InterlockedIncrement(&This->ref);
}

static ULONG STDMETHODCALLTYPE TC_Release(IThumbnailCache *This) {
    LONG r = InterlockedDecrement(&This->ref);
    if (r == 0) HeapFree(GetProcessHeap(), 0, This);
    return r;
}

static HRESULT STDMETHODCALLTYPE TC_GetThumbnail(IThumbnailCache *This,
    IShellItem *pShellItem, UINT cxyRequestedThumbSize, WTS_FLAGS flags,
    ISharedBitmap **ppvThumb, WTS_CACHEFLAGS *pOutFlags, WTS_THUMBNAILID *pThumbnailID) {
    (void)This; (void)pShellItem; (void)cxyRequestedThumbSize; (void)flags;
    // Tell caller "no cached thumbnail; extract your own".
    if (ppvThumb) *ppvThumb = NULL;
    if (pOutFlags) *pOutFlags = 0; // WTS_DEFAULT
    if (pThumbnailID) ZeroMemory(pThumbnailID, sizeof(*pThumbnailID));
    return E_NOTIMPL; // Adobe checks HRESULT — let them know we can't help.
}

static HRESULT STDMETHODCALLTYPE TC_GetThumbnailByID(IThumbnailCache *This,
    WTS_THUMBNAILID thumbnailID, UINT cxyRequestedThumbSize,
    ISharedBitmap **ppvThumb, WTS_CACHEFLAGS *pOutFlags) {
    (void)This; (void)thumbnailID; (void)cxyRequestedThumbSize;
    if (ppvThumb) *ppvThumb = NULL;
    if (pOutFlags) *pOutFlags = 0;
    return E_NOTIMPL;
}

static const IThumbnailCacheVtbl g_TC_vtbl = {
    TC_QueryInterface, TC_AddRef, TC_Release,
    TC_GetThumbnail, TC_GetThumbnailByID
};

static IThumbnailCache *create_thumbnail_cache(void) {
    IThumbnailCache *obj = HeapAlloc(GetProcessHeap(), 0, sizeof(*obj));
    if (!obj) return NULL;
    obj->lpVtbl = &g_TC_vtbl;
    obj->ref = 1;
    return obj;
}

// ===== IClassFactory =====
typedef struct ThumbCacheCF {
    const IClassFactoryVtbl *lpVtbl;
    LONG ref;
} ThumbCacheCF;

static HRESULT STDMETHODCALLTYPE CF_QueryInterface(IClassFactory *This, REFIID riid, void **ppv) {
    if (!ppv) return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IClassFactory)) {
        *ppv = This;
        This->lpVtbl->AddRef(This);
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE CF_AddRef(IClassFactory *This) {
    return InterlockedIncrement(&((ThumbCacheCF*)This)->ref);
}
static ULONG STDMETHODCALLTYPE CF_Release(IClassFactory *This) {
    // Singleton — never freed.
    LONG r = InterlockedDecrement(&((ThumbCacheCF*)This)->ref);
    if (r < 1) ((ThumbCacheCF*)This)->ref = 1;
    return 1;
}
static HRESULT STDMETHODCALLTYPE CF_CreateInstance(IClassFactory *This, IUnknown *pUnkOuter, REFIID riid, void **ppv) {
    (void)This;
    if (!ppv) return E_POINTER;
    *ppv = NULL;
    if (pUnkOuter) return CLASS_E_NOAGGREGATION;
    IThumbnailCache *obj = create_thumbnail_cache();
    if (!obj) return E_OUTOFMEMORY;
    HRESULT hr = obj->lpVtbl->QueryInterface(obj, riid, ppv);
    obj->lpVtbl->Release(obj);
    return hr;
}
static HRESULT STDMETHODCALLTYPE CF_LockServer(IClassFactory *This, BOOL fLock) {
    (void)This; (void)fLock;
    return S_OK;
}

static const IClassFactoryVtbl g_CF_vtbl = {
    CF_QueryInterface, CF_AddRef, CF_Release,
    CF_CreateInstance, CF_LockServer
};
static ThumbCacheCF g_class_factory = { &g_CF_vtbl, 1 };

// ===== DLL entry points =====
__declspec(dllexport) HRESULT WINAPI DllGetClassObject(REFCLSID rclsid, REFIID riid, void **ppv) {
    if (!ppv) return E_POINTER;
    *ppv = NULL;
    if (IsEqualCLSID(rclsid, &CLSID_LocalThumbnailCache_local)) {
        return g_class_factory.lpVtbl->QueryInterface((IClassFactory*)&g_class_factory, riid, ppv);
    }
    return CLASS_E_CLASSNOTAVAILABLE;
}

__declspec(dllexport) HRESULT WINAPI DllCanUnloadNow(void) {
    return S_FALSE; // never unload
}

// Helper for writing the registry from DllRegisterServer.
static LONG set_reg_sz(HKEY root, const char *subkey, const char *value, const char *data) {
    HKEY h;
    LONG err = RegCreateKeyExA(root, subkey, 0, NULL, 0, KEY_WRITE, NULL, &h, NULL);
    if (err != ERROR_SUCCESS) return err;
    err = RegSetValueExA(h, value, 0, REG_SZ, (const BYTE*)data, (DWORD)(strlen(data) + 1));
    RegCloseKey(h);
    return err;
}

__declspec(dllexport) HRESULT WINAPI DllRegisterServer(void) {
    const char *clsid_key   = "Software\\Classes\\CLSID\\{50ef4544-ac9f-4a8e-b21b-8a26180db13f}";
    const char *inproc_key  = "Software\\Classes\\CLSID\\{50ef4544-ac9f-4a8e-b21b-8a26180db13f}\\InprocServer32";
    if (set_reg_sz(HKEY_LOCAL_MACHINE, clsid_key,  NULL,            "LocalThumbnailCache (wine stub)") != ERROR_SUCCESS) return E_FAIL;
    if (set_reg_sz(HKEY_LOCAL_MACHINE, inproc_key, NULL,            "thumbcache.dll")                 != ERROR_SUCCESS) return E_FAIL;
    if (set_reg_sz(HKEY_LOCAL_MACHINE, inproc_key, "ThreadingModel","Both")                           != ERROR_SUCCESS) return E_FAIL;
    return S_OK;
}

__declspec(dllexport) HRESULT WINAPI DllUnregisterServer(void) {
    // Best effort, don't fail.
    RegDeleteKeyA(HKEY_LOCAL_MACHINE,
        "Software\\Classes\\CLSID\\{50ef4544-ac9f-4a8e-b21b-8a26180db13f}\\InprocServer32");
    RegDeleteKeyA(HKEY_LOCAL_MACHINE,
        "Software\\Classes\\CLSID\\{50ef4544-ac9f-4a8e-b21b-8a26180db13f}");
    return S_OK;
}

BOOL WINAPI DllMain(HINSTANCE hinst, DWORD reason, LPVOID reserved) {
    (void)hinst; (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) DisableThreadLibraryCalls(hinst);
    return TRUE;
}
