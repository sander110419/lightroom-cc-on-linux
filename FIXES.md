# Fixes applied to get Lightroom CC installing via pixi (2026-08-18)

Everything that had to be fixed, in dependency order, to go from a fresh
clone to a working Creative Cloud Apps panel on a pixi-managed,
fully user-space install (no sudo, nothing outside the repo directory
except two lines in your DNS blocker's whitelist).

Verified against:

| Component | Version |
|---|---|
| Host | Ubuntu 24.04.4, kernel 6.17 |
| Wine | 11.8 (Staging), Kron4ek `amd64-wow64` tarball in `tools/` |
| Creative Cloud | 6.10.0.252.3 — `ACCCx6_10_0_252_3.zip`, the latest **Windows 10** package from Adobe's [direct-download links page](https://helpx.adobe.com/download-install/apps/download-install-apps/creative-cloud-apps/download-creative-cloud-desktop-app-using-direct-links.html) |
| Lightroom CC | 9.5, installed from the CC apps panel |
| GPU | AMD Radeon 890M Graphics (RADV GFX1150) |

The Windows 10 package is the one to take: the prefix reports Windows 10 22H2
(build 19045), which is also the minimum Adobe's installer accepts (see
section 3).

Status legend: **[scripted]** = fixed permanently in this repo's
scripts; **[host]** = one-time change on your machine/network;
**[open]** = known, deliberately not fixed.

## 1. User-space toolchain via pixi  [scripted]

Wine is not packaged in conda-forge, so `pixi.toml` gets everything
*around* wine (mingw cross-compiler for the stub DLLs, python, curl,
cabextract, p7zip for winetricks verbs), and `scripts/fetch-tools.sh`
downloads a repo-local `wine-11.8-staging-amd64-wow64` tarball from
Kron4ek/Wine-Builds into `tools/wine`. The WOW64 build runs 32-bit
Windows code through 64-bit host libs, so no i386 multilib packages —
and therefore no root — are needed. `scripts/pixi-activate.sh` exports
`WINE`, `WINEPREFIX=$repo/wineprefix`, and puts `tools/wine/bin` on
PATH (required because `setup.sh` calls bare `winepath`).

Version is pinned to 11.8 because the repo's patched `d2d1.dll` /
`mfplat.dll` come from that exact tree.

## 2. `set -o pipefail` + SIGPIPE bugs in the new scripts  [scripted]

Two classic shell traps found while writing `fetch-tools.sh`/`doctor.sh`:

- `tar -tf big.tar.xz | head -n1` — `head` closes the pipe, tar dies
  with SIGPIPE, pipefail turns that into exit 141. Fixed with a
  subshell that disables pipefail locally.
- `ldconfig -p | grep -q lib` in a loop — `grep -q` exits on first
  match, ldconfig takes SIGPIPE, pipefail reports a false "library
  missing". Fixed by snapshotting `ldconfig -p` output once.

## 3. "Unsupported OS" from the CC installer  [scripted]

`setup.sh` set the prefix to win10, **then** ran winetricks verbs.
`dotnet48` pulls in `dotnet40`, which flips the prefix to winxp64
during install and leaves it at **win7** (build 7601) afterwards.
Adobe's installer refuses anything older than Win10 22H2.

Fix: `setup.sh` now re-asserts `win10` *after* the verbs block and
verifies `CurrentBuild` ≥ 19045. If you hit this on an existing
prefix: `winetricks -q win10`.

## 4. Gecko (MSHTML) pointed both arches at the same DLL  [scripted]

`setup.sh` looped over `system32`/`syswow64` but wrote the same
registry key twice, so 64-bit MSHTML loaded the 32-bit `xul.dll` and
Gecko init failed. Fix: per-bitness keys —
`HKLM\Software\Wine\MSHTML\<ver>` → `system32`,
`HKLM\Software\Wow6432Node\Wine\MSHTML\<ver>` → `syswow64`.

Debugging lesson: query the registry live (`wine reg QUERY`), don't
parse `system.reg` — wineserver buffers writes.

## 5. DNS: ad blocker blackholing Adobe endpoints  [host]

AdGuard/unbound on the router blackholed `cc-api-data.adobe.io`
(→ `0.0.0.0`), producing 39× `Error 68` in `ACC.log` and an empty
product catalog. After whitelisting: 0 errors, 450 products fetched,
`LRCC` resolved as installable.

**Action for any new machine/network:** whitelist
`cc-api-data.adobe.io` (required). `sstats.adobe.com`,
`stats.adobe.com`, `*.demdex.net` may stay blocked (log noise only).
Remove any temporary `/etc/hosts` pin once whitelisted — the ELB IPs
rotate.

## 6. Apps panel spinner: GrowthSDK kills CCXProcess  [scripted]

Even with the catalog loaded, the Apps panel stayed empty:
`Could not get CCXP endpoint` every 15 s in `ACC.log`.

Chain: `install-cc.sh` disables `growthsdk.node` (its native code
calls `SetThreadpoolTimerEx`, which wine 11.8 doesn't export) → the
GrowthSDK JS loader then throws at `require()` time → `CCXProcess.exe`
(a node.exe app, "Creative Cloud Experience") dies on startup → the
Apps panel, which renders through CCX, never gets content.

Fix: `scripts/patch-growthsdk.py` (now `install-cc.sh` step 5)
patches the loader's catch branch to return a no-op stub for the four
methods the SDK JS actually calls (`startup`, `shutdown`,
`registerEventListener`, `dispatch`). `startup` rejects, which lands
in Adobe's own `.catch` ("Failure to launch GrowthSDK" — expected,
harmless) and CCXProcess keeps running. Success signal in `ACC.log`:
`onCcxStartedUp : ccxprocess.Initialized Message received`.

CCXProcess autostarts via the prefix's `Run` registry key
(`HKLM\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Run`);
wine executes it on prefix boot, so no extra launcher is needed.

## 7. Invisible mouse cursor in CC windows  [open]

Under `winex11.drv` the cursor is invisible over CC's CEF windows. The
Wayland driver (`winewayland.drv`) shows the cursor but renders CC as
a white window — worse. Current state: x11 driver, cursor invisible
but everything renders. Workaroundable with a wine virtual desktop
(`HKCU\Software\Wine\Explorer` → `Desktop`=`Default`;
`...\Explorer\Desktops` → `Default`=`1920x1080`), which we removed at
the user's request but may be worth re-enabling for Lightroom's
brush/heal tools.

## 8. `PackageFullNameFromId` crash popup  [open]

`HDHelper.exe --command=hduwpInstallPackage` crashes on wine's missing
UWP AppModel API. It's a fallback path (`--uwpFallback=true`); CC
installs fine around it. Ignore the crash dialog if it appears.

## 9. Nothing installs from the CC panel: wow64 TokenLinkedToken  [scripted]

**This was the blocker that made the whole repo useless on a fresh
machine.** The Apps panel rendered and the catalog loaded, but clicking
Install on *any* product did nothing. `ACC.log`:

```
In createProcessInUserSession.User Session ID found: 1
In launchProcessInUserSession | Error getting TokenLinkedToken. ErrorCode: (122)
AdobeUpdateService: ...\Adobe Installer.exe failed to launch ... error code = 122
[30s later] Handshake with AAMHelper failed retCode= 1
Going to fallback code, will ask for elevation prompt!   <- prompt disabled, dead end
```

Adobe installs through a **32-bit** elevation broker,
`AdobeUpdateService.exe`. Its `launchProcessInUserSession` runs

```
WTSQueryUserToken(session, &tok)
GetTokenInformation(tok, TokenLinkedToken, NULL, 0, &len)   <- size probe
buf = malloc(len); GetTokenInformation(tok, TokenLinkedToken, buf, len, &len)
DuplicateTokenEx(...) ; CreateEnvironmentBlock(...) ; CreateProcessAsUserW(...)
```

Disassembling the probe (VA `0x4155a0`) shows Adobe accepts **exactly
two** outcomes — error `0` or error **`24` (ERROR_BAD_LENGTH)**:

```
call GetTokenInformation ; call GetLastError
test eax,eax  ; je ok          <- 0 accepted
cmp  eax,0x18 ; je ok          <- 24 accepted
...log "Error getting TokenLinkedToken" and give up
```

Being 32-bit, the call goes through wine's wow64 thunk
(`dlls/wow64/security.c`), which has two bugs:

```c
case TokenLinkedToken:
    status = NtQueryInformationToken( handle, class, &link, sizeof(link), &ret );
    if (!status) *(ULONG *)info = HandleToLong( link.LinkedToken );  /* info==NULL! */
    if (retlen) *retlen = sizeof(ULONG);
    return status;
```

1. `len` is never checked, so the probe writes through a NULL pointer →
   `STATUS_ACCESS_VIOLATION` → Win32 **998**.
2. Adding the obvious length check is **not enough**: the natural
   status, `STATUS_BUFFER_TOO_SMALL`, maps to Win32 **122**, which
   Adobe also rejects. Windows returns ERROR_BAD_LENGTH for
   *fixed-size* token classes and reserves ERROR_INSUFFICIENT_BUFFER
   for variable-length ones (documented on the GetTokenInformation MSDN
   page). `TokenLinkedToken` is fixed-size, so the correct status is
   `STATUS_INFO_LENGTH_MISMATCH` (0xC0000004) → error **24**.

Fix: `scripts/patch-wow64-token.py` rewrites the compiled case to add
the length check and return `STATUS_INFO_LENGTH_MISMATCH`. It is a real
wine bug and the patch is upstreamable.

**Both copies must be patched.** Wine loads `wow64.dll` from the
*prefix* (`wineprefix/drive_c/windows/system32/`), while `wineboot`
clones it out of `tools/wine/lib/wine/x86_64-windows/`. Patching only
one gives confusing half-results, and an unpatched lib copy silently
reverts the fix on the next prefix update. `scripts/patch-wine.sh`
handles both and is wired into `fetch-tools.sh` (lib copy) and
`setup.sh` (prefix copy); `pixi run patch-wine` re-applies it manually
and `pixi run doctor` verifies it.

Success signal in `ACC.log`:

```
In launchProcessInUserSession | LinkedToken is elevated. Launch process in ADMIN context
In launchProcessInUserSession. Success in CreateProcess.
handShakeWithAAMHelper Succeeded!
Inside launchAAMHelper: Success Launching Adobe Installer via the Adobe Update Service!
```

**Debugging lesson:** the earlier session's token test programs were
built with the only mingw in the pixi env (`x86_64-w64-mingw32-gcc`),
so they were **64-bit** and never went through the wow64 thunk at all.
They "passed" while the 32-bit broker kept failing. When the bug is in
a wow64 thunk, the reproducer must be 32-bit — or just test against the
real binary and read its log.

## 10. "Use Graphics Processor" greyed out — DXVK's dxgi vs wine's d3d12  [scripted]

Lightroom's Preferences showed GPU acceleration unselectable, and its prefs
recorded a permanent verdict:

```
gpuSupported = false,
gpu4setting = "off",
useGPUforDisplayCB = false,
```

Camera Raw's own log (`AppData\Roaming\Adobe\CameraRaw\Logs\`) showed it
enumerating the adapter and then finding no usable GPU at all:

```
Safe load GPU
Device 0: AMD Radeon 890M Graphics (RADV GFX1150)
GPU system count: 0
GPU device count: 0
GPU Init Status (part 1): I1_Failed
GPU3 Hard Status Result (part 1): fail_no_gpu2
*** GPU Error: Invalid GPU system ***
```

Cause: **Camera Raw drives its GPU pipeline through D3D12.** Wine's builtin
`d3d12.dll` enumerates its adapter via `dxgi`, and it cannot do that through
DXVK's `dxgi` — the two are different implementations and do not interoperate.
The prefix installs DXVK globally (needed by Creative Cloud for
`dxgi.enableDummyCompositionSwapchain`), so Camera Raw's D3D12 init failed
before it ever created a device. Note the failure is silent from the UI's
point of view: the option is simply greyed out.

Fix: `scripts/run-lightroom.sh` forces wine's **builtin** d3d11/dxgi
(wined3d) for Lightroom only:

```sh
WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-d3d11,dxgi,d3d10core=b}"
```

Scoped deliberately — Creative Cloud still needs DXVK prefix-wide, so this
must NOT become a global override. With it, the same probe succeeds:

```
GPU device count: 1
GPU Init Status (part 1): I2_GPU2
GPU Init Status (part 2): I4_GPU4
GPU3 Hard Status Result (part 2): success
GPU4 Hard Status Result (part 2): success
```

and the prefs flip to `gpuSupported = true`, `gpu4setting = "auto"`,
`useGPUforDisplayCB = true`.

**Camera Raw caches its verdict.** After changing anything GPU-related, delete

```
wineprefix/drive_c/users/$USER/AppData/Roaming/Adobe/CameraRaw/GPU/Adobe Lightroom/Camera Raw GPU Config.txt
```

or Lightroom will keep the old `gpu_preferred_system=""` answer and stay
greyed out no matter what you fix underneath.

Not fixed by this: the on-device AI/ML features, which need Shader Model 6.2
that wine's d3d12 doesn't provide. See KNOWN_ISSUES.md — vkd3d-proton supplies
the capability but deadlocks or kills Lightroom.

**Debugging note:** wined3d reports a fake adapter ("ATI Radeon HD 5600
Series") rather than the real GPU. Camera Raw accepts it and the real GPU is
still what executes the work, via Vulkan/RADV underneath.
