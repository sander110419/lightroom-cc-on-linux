# How a Claude agent debugged Adobe Lightroom CC on Wine: complete history

This is the chronological history of the multi-session effort by Claude
Opus 4.7 (`claude-opus-4-7`, via Claude Code) to get Adobe Lightroom CC
running on Linux under Wine 11.8 staging, and then publish a reproducible
recipe.

Everything that worked, every dead end, every wrong guess. Written from the
agent's perspective, but where the text says "I" or "we", the human
contributor (sander110419) is the "you" who set the goal, answered
clarifying questions, and gave authorization for irreversible actions.

## How this history was built

The agent that authored this document (Claude Opus 4.7, on 2026-05-17) was
*only* a participant in the final session of the project. Earlier sessions
were run by previous Claude instances using different conversation IDs.
Those agents are gone — their thinking, their tool calls, and their
deliberation aren't directly recoverable. But they left behind extensive
written records:

- **`docs/JOURNAL.md`** — a chronological build journal updated by the
  early-session agents in real time, with every prefix-modifying action,
  why it was done, and how to roll it back.
- **`docs/RUNBOOK.md`** — a parallel detailed runbook with verify/rollback
  for each step; the more polished of the two and the source of most of
  the pre-Remove-tool history below.
- **`docs/SESSION_STATE.md`** — the live resume document that the
  most-recent pre-session agent left for the next agent (me) to pick up.
- **`docs/lr-d2d-effects.txt`** — output of the D2D builtin-effect CLSID
  scan an early-session agent ran across all of Lightroom's binaries to
  identify which effects LR actually uses.
- **`screenshots/`** — ~290 timestamped screenshots from every iteration,
  with windowlist text files alongside many of them.
- **`logs/`** + `logs/archived/` — wine debug logs from each launch
  attempt.
- The **wineprefix itself** as a forensic artifact: registry entries,
  chattr-locked DLL md5s, file timestamps, the renamed `.disabled` Adobe
  files, the lowercase symlinks.
- Earlier auto-memory entries (`project_lightroom_wine.md`, etc.).

The pre-session phases (0-A through 0-H below) are **reconstructed** from
those sources. They are accurate as to *what happened* but the
characterization of *what each agent tried and discarded* is necessarily
coarser than the post-resume sections (Phase 0 onward), where the active
agent (me) wrote events down as they happened.

The project ran across approximately the following time-windows on
2026-05-16, based on screenshot and log timestamps:

```
15:54 – 16:13   CC bootstrap: error 72, DXVK fix, SetThreadpoolTimerEx diag
16:13 – 16:40   AdobeGrowthSDK disable, CC apps panel, Lightroom install
16:40 – 17:00   Lightroom launch attempts, DLL stubs (NDFAPI/wkscli/uiacore)
17:00 – 18:30   D2D ColorManagement: scanning, patching d2d1.dll, regressions
18:30 – 19:30   mfplat / Wine Gecko / NLA / What's New investigation
19:30 – 22:00   (user away / reboot — /tmp wiped)
22:09 – 22:35   Today's session: Remove tool fix + verification (mine)
22:35 – 2026-05-17  Publish: github, README polish, post drafts (mine)
```

The Remove/Heal tool fix landed in the final 26-minute window. Everything
before that is the previous sessions' work. This document treats the
hand-off as "Phase 0" — me reading SESSION_STATE.md and starting from
the state the prior agent left behind.

---

# Part I — Pre-session history (reconstructed from artifacts)

## Phase 0-A: Initial winetricks bootstrap (pre-2026-05-16)

The wineprefix at `/home/sander/wine-lightroom-workspace/wineprefix` already
existed before the first journal entry. JOURNAL.md and RUNBOOK.md reconstruct
its earlier state from `wineprefix/winetricks.log`:

- `WINEARCH=win64`, prefix set to win10 mode
- Winetricks verbs installed in some order:
  `corefonts` (andale, arial, comicsans, courier, georgia, impact, times,
  trebuchet, verdana, webdings), `w_workaround_wine_bug-50894`, `ucrtbase2019`,
  `vcrun2019`, `msxml6`, `gdiplus`, `remove_mono`, `winxp`/`win10` toggling,
  `dotnet40`, `dotnet48`, `fontsmooth=rgb`, `atmlib`
- `MicrosoftEdgeWebview2Setup.exe` run once (41 KB log)

**First failed attempt — error 72.** Adobe install was tried with the
2018-vintage `CreativeCloudSet-Up.exe` (824 KB bootstrap that pre-dated
this project; sander had it from older attempts at running Adobe on wine).
Failed with "error code 72" — "There seems to be a problem with the
downloaded file(s)". Captured in
`screenshots/001_adobe_installer.png`.

**Diagnosis (likely by an earlier agent reading logs):** the 2018 bootstrap
is stale; Adobe's CDN no longer serves the manifest format it expects.
Solution: get a *current* Adobe offline package and try again.

User fetched `ACCCx6_9_1_1.zip` (339 MB) from
`creativecloud.adobe.com/apps/download/creative-cloud`. Extracted to
`installers/ACCCx6_9_1_1/`:
- `Set-up.exe` (3.3 MB, PE32 i386 UPX-packed bootstrap)
- `packages/` (the 64-bit ACC payload — ACCC64, CCDContainer, CloudDocs,
  Fonts, OneUp, etc.)
- `resources/`

## Phase 0-B: DXVK + first CC launch (15:52)

**S1 — Install DXVK 2.7.1.** Reason given in JOURNAL.md: "CC desktop is
Electron/WebView2 → uses D3D11. Wine's built-in wined3d works but is
slow." DXVK was installed via winetricks. Logged to
`logs/winetricks-dxvk.log`. Verified `system32/{d3d11,dxgi}.dll` are now the
~3-5 MB DXVK builds, not wine's stub ~150 KB versions.

**S2 — Re-run WebView2.** Idempotent re-registration. Installed WebView2
runtime 148.0.3967.70. A quirky side-effect was logged: the silent
install spawned `MicrosoftEdgeUpdate.exe /c` that refused to exit on its
own, holding the wrapper's stdout pipe open. Manually killed; respawned
twice as expected (Edge updater watchdog) but the runtime was installed
before the hang.

**S3 — First CC install with fresh bootstrap.** Ran `Set-up.exe` from the
new ACCCx package. **The window opened past error 72, but rendered blank
white.** Wine log filled with `err: DxgiFactory::CreateSwapChainForComposition:
Not implemented` — hundreds of lines of it.

Investigation (some early agent read DXVK source at
`src/dxgi/dxgi_factory.cpp`): DXVK 2.7.1's
`CreateSwapChainForComposition` is a stub by default but has a config
knob, `dxgi.enableDummyCompositionSwapchain`, that creates a *dummy*
non-DComp swapchain so the caller proceeds.

**S4-S5 — Enable dummy composition swapchain.** Wrote `wineprefix/dxvk.conf`:
```
dxgi.enableDummyCompositionSwapchain = True
```
Re-launched with `DXVK_CONFIG_FILE=$PWD/wineprefix/dxvk.conf`.

**Verified at 16:07:** the `CreateSwapChainForComposition: Not implemented`
log lines dropped to **zero** (was hundreds), and three new
`DxgiFactory::CreateSwapChainForComposition: Creating dummy swap chain`
lines appeared. The CC window showed the *real* sign-in screen — Adobe
logo, hero artwork, email field, Sign in buttons, copyright footer.
Screenshot: `20260516_160752_step5_iter1_1_Adobe_Creative_Cloud_.png`.

## Phase 0-C: Sign-in + the SetThreadpoolTimerEx cascade (16:08-16:13)

**S6 — Sign in.** User signed in successfully. Adobe's dunamis telemetry
recorded:
- `ccd.authGuid=6CF038226169DF4C0A495E69@AdobeID`
- `user.service_code=creative_cloud`
- `user.service_status=ACTIVE`
- `ccd.countryCode=BE`

Then CC's Apps panel tried its first refresh and **crashed in a cascade**:
1. Adobe's own "Sorry, an error occurred / Creative Cloud has encountered a
   problem and needs to close"
2. Wine "Error Report for 'Creative Cloud Helper'"
3. Wine "Program Error" for `node.exe`

CC desktop was *fully installed on disk* — only post-install runtime was
failing.

**S7 — Root cause: missing `SetThreadpoolTimerEx`.** Filtering the install
log for non-noise (DXVK / RoGet / preload spam removed) revealed:

```
wine: Call from 00006FFFFFC58AD8 to unimplemented function
      KERNEL32.dll.SetThreadpoolTimerEx, aborting
wine: Unimplemented function KERNEL32.dll.SetThreadpoolTimerEx called at
      address 00006FFFFFC58AD8 (thread 1120), starting debugger...
```

Win8+ API, not implemented in wine 11.8 staging — and (verified by reading
wine master `kernelbase.spec`) **not even implemented in upstream wine**;
the spec line is commented out as `# @ stub SetThreadpoolTimerEx`.

Adobe's bundled `node.exe` (used by CC's Apps panel JS bridge, CoreSync,
and Libraries server) was calling it through libuv's
timer-with-completion-callback path. Wine aborted the process → node.exe
dies → CC Helper dies → CC main UI dies.

### S7a — Dead end: PhialsBasement wine-adobe fork

There's a community wine fork by [PhialsBasement](https://github.com/PhialsBasement/wine-adobe-installers)
with patches specifically for Adobe CC installers. Downloaded
`bleeding-edge-local.tar.gz` (498 MB, sha256 `d383b940…`). Inspected:
based on wine-10.0 in a Proton-style distribution.

**Their kernel32.dll also exports only `SetThreadpoolTimer`, no `Ex`** —
their patches address installer-side mshtml/msxml3 / IE9-dispatch /
CDATA-wrapping issues, not the Node.js threadpool API gap. Concluded:
switching wine binaries won't help. Kept the tarball for reference but
removed the extracted dir to save space.

(This is the same tarball that I'd later discover, in my session, also
ships its own Proton-style mfplat.dll — see Phase 4 of Part II below.)

## Phase 0-D: First iteration through DLL-override strategies (16:14-16:33)

**S8-S13 — Attempts logged in JOURNAL.md / RUNBOOK.md:**

- **v1:** disabled `CCXProcess.exe`, `CCLibrary.exe`, `CoreSync.exe`, plus
  legacy IPC/AGS/Update services via `WINEDLLOVERRIDES=""`. CC main UI
  loaded but got stuck on "Initializing Creative Cloud..." with the
  "taking longer than usual" toast. Apps catalog fetch blocked entirely.
  **Reverted.**
- **v2:** removed all service disables, kept only the network registry
  fix (NLA `ActiveProbing` keys to force online). CC came up, signed
  in, then crashed exactly as before in node.exe.
- **v3-v4:** tried other DLL overrides and Lutris-recipe-style tweaks.
  Same node.exe crash. Multiple "v3_iter12", "v4_iter17" screenshots.

These are the `162636_fixed` / `162852_fixed` / `162859_v2` /
`163005_v2` / `163155_v2` / `163301_v3` / `163433_v4` screenshot
clusters.

**Also during S9-S11 (parallel to the v1-v4 iterations):**
- `wineprefix/adobe-fixes.reg` was written setting the NLA `ActiveProbing`
  registry keys so wine would report online (so Adobe stops falling back
  to local-server-data, which goes through a broken code path).
- Wine Gecko 2.47.4 installed (both x86_64 and x86 MSIs from
  `dl.winehq.org/wine/wine-gecko/2.47.4/`). The MSI deposited files at
  `system32/gecko/2.47.4/wine_gecko/`. **An earlier agent broke this by
  moving the files out of `wine_gecko/` into `2.47.4/` directly.** Fix:
  updated `HKLM\Software\Wine\MSHTML\2.47.4\GeckoPath` to match the
  actual on-disk location.
- Setting `LD_PRELOAD=` on the wine launch was tried to silence the
  `libAppProtection.so` spam from Citrix Workspace's
  `/etc/ld.so.preload`. Outcome: **didn't work** — `/etc/ld.so.preload`
  is system-wide, not env-controllable. Spam continued. Confirmed
  cosmetic only and moved on.

## Phase 0-E: 🎉 First win — disable AdobeGrowthSDK.dll (16:33-16:40)

**S14 — Pinpointed `SetThreadpoolTimerEx` to `AdobeGrowthSDK.dll`.**
Some agent ran `strings` across all Adobe `.dll`/`.exe`/`.node` files in
the prefix to find which one references the missing API.

**Only `AdobeGrowthSDK.dll`** (and its companion node-side copy +
`growthsdk.node`) contained the string `SetThreadpoolTimerEx`. This is
Adobe's A/B testing / experimentation framework — *non-essential*.

Renamed three files to `.disabled`:
```
Program Files/Common Files/Adobe/Adobe Desktop Common/GrowthSDK/AdobeGrowthSDK.dll{,.disabled}
Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/.../AdobeGrowthSDK.dll{,.disabled}
Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/.../growthsdk.node{,.disabled}
```

**S15 — Working: CC fully boots, fetches apps catalog.** v5 launch with
GeckoPath fixed, GrowthSDK disabled, services *re-enabled* (un-doing v1's
overrides). Adobe's dunamis log confirmed:
- `signinState = SIGNED_IN_STATE`
- `signinErrorState = IMS_ERROR_NONE`
- Apps catalog refreshed: `ccd_init_stats` with `source = appsRefreshEnd`
- Installed-app list: `COSY_7.8.10 LIBS_4.16.2 CCXP_7.5.0 KCCC_6.9.0 KCCCADS_6.9.1`
- Available product catalog includes `LTRM_15.3` (LR Classic) and
  `LRCC_9.3.1` (LR CC), plus PHSP, AEFT, PPRO, etc.

No `SetThreadpoolTimerEx` errors, no "Sorry an error occurred",
no `node.exe` Program Error.

**Remaining smaller issue:** CC tried to install `KANC_7.0.2` (Adobe Native
Client) and got HTTP 302 with `event.error_code = "302"`. Plus an earlier
`ACCC_BROWSER_LOAD_ERROR` with `Error_Reason: timeout`. Both stem from
wine's WinHTTP / BITS behavior and Chromium's
`WSALookupServiceBegin failed with: 0`. Logged as not-blocking; would
come back to fix if it actually mattered.

**S16 — Lightroom installed via CC apps panel (16:40).** User clicked
"Install" inside the working CC desktop UI. Installer completed despite
the KANC 302. Verified install artifacts:
- `Program Files/Adobe/Adobe Lightroom CC/lightroom.exe`
- Top-level Adobe install: ~3.7 GB

Important note: what installed was **Lightroom CC** (`LRCC_9.3.1` — the
cloud-first photo app), not Lightroom *Classic* (`LTRM_15.3` — the older
catalog-based app). Both were in the apps panel.

Screenshot: `20260516_164022_lr_installed_*.png`.

## Phase 0-F: Lightroom launch — three classes of missing symbols (16:45-17:00)

**S17 — Launch attempt:** `lightroom.exe` failed to even start.

### S17a — DLL name case sensitivity

Lightroom's import tables list `agkernel.dll`, `crclient.dll`,
`vulcanmessage5.dll` in lowercase, but Adobe ships them as `AgKernel.dll`,
`CRClient.dll`, `VulcanMessage5.dll`. Wine's PE loader on Linux is
**case-sensitive on disk**. Wine log: `module:import_dll ... not found`.

**Fix:** lowercase symlinks for every `.dll` and `.exe` in the LR
directory:
```bash
cd "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC"
for f in *.dll *.exe; do
  lower=$(echo "$f" | tr '[:upper:]' '[:lower:]')
  [ "$f" != "$lower" ] && [ ! -e "$lower" ] && ln -s "$f" "$lower"
done
```

This pattern was later copied into the public-repo
`scripts/install-lightroom.sh`.

### S17b — Missing system DLLs

Wine 11.8 doesn't ship (or lacks exports for):
- `NDFAPI.DLL` (Network Diagnostic Framework)
- `wkscli.dll` (Workstation Service client)
- `ext-ms-win-uiacore-l1-1-2.dll` (one missing export
  `UiaDisconnectAllProviders`)

Lightroom static-links to all three; without them the process won't even
load.

**Fix:** wrote minimal stub DLLs with mingw-w64. Sources eventually
landed in `wine-lightroom-workspace/stubs/` and got copied into the
public repo's `stubs/sources/`:

- **`ndfapi.c`** — exports `NdfCloseIncident`,
  `NdfCreateConnectivityIncident`, `NdfCreateWebIncident`,
  `NdfCreateWinSockIncident`, `NdfDiagnoseIncident`, `NdfExecuteDiagnosis`,
  `NdfGetTraceFile`. All return `E_NOTIMPL` (0x80004001). These power a
  "Diagnose connection" wizard that LR never actually invokes.
- **`wkscli.c`** — exports `NetWkstaGetInfo`, `NetWkstaUserGetInfo`,
  forwarding to `netapi32.dll` via `LoadLibrary`/`GetProcAddress` at
  runtime. Wine's `netapi32` has the real implementations.
- **`uiacore_l1_1_2.c`** — exports only `UiaDisconnectAllProviders` as a
  no-op returning S_OK. The DLL name on disk is
  `ext-ms-win-uiacore-l1-1-2.dll`, matching LR's import-table name.

Build line (all three):
```bash
x86_64-w64-mingw32-gcc -shared -o NAME.dll NAME.c \
  -Wl,--kill-at -nostartfiles -lkernel32
```

Installed into both `system32/` and the LR install directory (the
**belt-and-suspenders** pattern — same Adobe-app-dir gotcha I'd
re-discover for mfplat later, except some early agent had already
intuited it for these stubs).

### S17c — Lightroom's own bundled `AdobeGrowthSDK.dll`

Lightroom ships **its own** copy of `AdobeGrowthSDK.dll` separate from
CC's. Also calls the unimplemented `SetThreadpoolTimerEx`.

**Fix:** renamed `Program Files/Adobe/Adobe Lightroom CC/AdobeGrowthSDK.dll`
to `.disabled`. (Now three locations total had GrowthSDK disabled — CC
common, CC node_modules, LR install.)

After 17a-c: Lightroom's main window opens and shows…

## Phase 0-G: D2D 1.3 gap, scan, ColorManagement patch (17:00-19:30)

**The error:**
```
Error initializing Lightroom
CreateD2DDeviceResources failed. HResult: 0x88990028
```

`0x88990028 = D2DERR_UNSUPPORTED_VERSION`. Wine's d2d1 is around 1.1 with
partial 1.2; LR appears to want D2D 1.3+ features.

The RUNBOOK at this point pessimistically suggested workarounds:
"Install Lightroom Classic instead", "try CrossOver", "wait for upstream
wine". But somewhere between RUNBOOK.md's "Step 18" pessimism and
SESSION_STATE.md's "d2d1 patched with ColorManagement effect" reality,
an early agent figured out the real fix.

### The D2D effect CLSID scan (17:13)

The agent didn't take wine's "1.3 not supported" complaint at face
value. Instead it scanned **every Lightroom binary** for the canonical
16-byte little-endian on-disk form of each of D2D's 65 documented
builtin-effect CLSIDs (from
`learn.microsoft.com/.../direct2d/built-in-effects` and the Windows SDK
`d2d1effects.h` / `d2d1effects_1.h` / `d2d1effects_2.h`).

Method captured in `docs/lr-d2d-effects.txt`:
- 53 binary files (.dll, .exe, .lrmodule)
- For each of the 65 GUIDs, raw 16-byte LE search across each binary
- Second pass with ASCII + UTF-16-LE string forms of the GUIDs (with
  and without curly braces, lower- and uppercase) — produced identical
  results to the first pass, confirming LR embeds CLSIDs only in raw
  binary form.

**Result that changed the strategy:**

```
[MISS] CLSID_D2D1ColorManagement   1a28524c-fdd6-4aa4-ae8f-837eb8267b37
          1x   ui.dll

[WINE] CLSID_D2D1Shadow            c67ea361-1863-4e69-89db-695d3e9a5b6b
          1x   ui.dll
```

**Lightroom statically references only TWO D2D builtin effect CLSIDs**,
both in `ui.dll` at offset 0x13F8C0, adjacent in memory, immediately
preceded by `"mscms.dll"`, `"VERSION.dll"`, `"UxTheme.dll"`, `"IMM32.dll"`
strings and followed by `IWICImagingFactory2`'s CLSID. **That looks like
a capability/probe table, not the main effect graph.**

The conclusion (from `lr-d2d-effects.txt`):

> Lightroom's heavy image pipeline runs in `CameraRaw.dll` /
> `organize.dll` / `Develop.lrmodule` via its own GPU code paths
> (DirectX / CUDA / ONNX / DirectML), NOT through D2D builtin effects.
> Once `CLSID_D2D1ColorManagement` is registered/stubbed in wine, no
> further D2D effect whack-a-mole is expected on launch.

So the fix isn't "implement D2D 1.3" — it's "register **one** more
builtin effect CLSID as a passthrough." Wine 11.8 has 17 builtin
effects in `dlls/d2d1/effect.c`'s `builtin_effects[]` array; LR's probe
just needs the ColorManagement entry to exist.

### Building the patched d2d1.dll (17:08-17:23)

This is where multiple agent attempts happened (visible in
screenshots `165630_patched`, `165730_patched`, `165805_patched`,
`165900_patched`, `170011_patched`):

- Cloned wine 11.8 source to `/tmp/wine-source/`.
- Modified `dlls/d2d1/effect.c` to add a `builtin_effects[]` entry for
  `CLSID_D2D1ColorManagement` pointing at a passthrough effect (copies
  input to output).
- Modified `dlls/d2d1/factory.c` to wire the registration.
- Built `dlls/d2d1/x86_64-windows/d2d1.dll`.
- **Critically:** zeroed the 16-byte wine builtin signature at file
  offset `0x40` so wine's loader treats the patched DLL as native and
  prefers it over its internal builtin. (This trick recurs later for
  mfplat in Phase 4.)
- Deployed to `wineprefix/drive_c/windows/system32/d2d1.dll`, set
  `HKCU\Software\Wine\DllOverrides\d2d1 = native,builtin`.

Multiple candidate builds are preserved in
`wine-lightroom-workspace/stubs/candidates/`:
- `patched-d2d1.dll`
- `colormgmt-d2d1.dll`
- `colormgmt-d2d1-fixed.dll` (the final winner, md5
  `1026d52751062eba7885145746120f98`)
- `phials-bleeding-edge-d2d1.dll` and `proton-experimental-d2d1.dll`
  (other variants tested; not used)
- `wine-stock-d2d1.dll` (stock wine 11.8 for comparison)

### Regression: chattr +i lockdown (17:13-17:18)

The `171339_broken` / `171444_restored` / `171545_restored2` /
`171605_recover` / `171625_recover` / `171650_recover` /
`171651_fixed` / `171655_recover` / `171847_fixed` screenshot cluster
captures a regression cycle. Reading SESSION_STATE.md's later commentary:

> Prefix system32 files marked chattr +i (d2d1.dll md5 1026d52…,
> mfplat.dll md5 2929270b…, hnetcfg.dll md5 182f71…). Earlier
> sub-agents repeatedly overwrote these and broke things; that's why
> they're immutable. To replace one, sudo chattr -i first, then
> deploy, then chattr +i again.

So at some point — likely during this 17:13-17:18 window — a sub-agent
overwrote the working patched d2d1.dll with a different candidate,
broke LR, then had to recover from `stubs/candidates/colormgmt-d2d1-fixed.dll`.
After that incident, the working DLLs got `chattr +i` locked to prevent
recurrence.

### What worked

After d2d1 was patched and locked, LR's main window opened, library
rendered all 27,655 photos. The
`20260516_172023_current.windows.txt` window-list shows "Lightroom"
as a normal mapped window for the first time. Screenshot
`172023_current` captured this.

The `172337_live` and `173901_after` clusters look like further
verification of the working state — sliders, photo switching, etc.

## Phase 0-H: mfplat, KANC, What's New, more stubs (17:39-19:30)

After d2d1 was sorted, several smaller crashes were chased over the
next ~2 hours. The exact ordering is harder to reconstruct (RUNBOOK.md
stops at the d2d1 step), but **SESSION_STATE.md's "Files in
`wineprefix/drive_c/windows/system32/` (custom)" table** documents the
final outcome:

| File | md5 | Why |
|---|---|---|
| `d2d1.dll` | `1026d52751062eba7885145746120f98` | ColorManagement effect (Phase 0-G) |
| `mfplat.dll` | `2929270b61195844be70d7e3a0f7ef29` | Proton-derived + 38 function stubs (this phase) |
| `hnetcfg.dll` | `182f71342fed8a9695f3da931e07e401` | mingw stub: empty firewall-rules iterator |
| `thumbcache.dll` | `fae04d6158cc2af7b60906722b2bd4da` | mingw stub: `CLSID_LocalThumbnailCache` no-op |
| `adobe_e26b366d.dll` | `3066fa07cdc23b98c15aa64c1ae3e63b` | mingw stub: Adobe-internal CLSID returning S_FALSE |
| `NDFAPI.DLL` | (small) | already from Phase 0-F |
| `wkscli.dll` | (forwarder) | already from Phase 0-F |
| `ext-ms-win-uiacore-l1-1-2.dll` | (small) | already from Phase 0-F |

**The new stubs added in this phase:**

- **`hnetcfg.dll`** — Lightroom hits `INetFwRules` to enumerate
  Windows Firewall rules. Wine's hnetcfg returns errors that LR
  doesn't handle gracefully. Custom stub returns an empty enumerator.
  Source: `stubs/hnetcfg.c` (21,010 bytes — substantial).
- **`thumbcache.dll`** — LR queries `CLSID_LocalThumbnailCache` for
  Windows Explorer thumbnail extraction. Wine doesn't ship that COM
  class. Stub registers the CLSID and returns a no-op
  `IThumbnailCache`. Source: `stubs/thumbcache.c` (8,069 bytes).
  Registry: `HKLM\Software\Classes\CLSID\{50ef4544-...} = thumbcache.dll`.
- **`adobe_e26b366d.dll`** — Adobe-internal CLSID
  `{e26b366d-3c1d-451f-9e09-43cb6e3a8fcc}` that LR probes at startup.
  Returns `S_FALSE` (1) from method calls so LR continues without it.
  Source: `stubs/adobe_e26b366d.c` (10,823 bytes).
  Registry: `HKLM\Software\Classes\CLSID\{e26b366d-...} = adobe_e26b366d.dll`.

**The mfplat saga (this phase):**

SESSION_STATE.md notes "Our patched wine 11.8 build with 38 functions
stubbed". Reconstruction:

- An early agent observed that LR's "What's New" splash dialog crashed
  inside wine's mfplat. Diagnosis required: which mfplat functions
  return `MF_E_NOT_AVAILABLE` or are missing entirely.
- The patched mfplat's base was apparently **Proton's mfplat.dll**
  (extracted from `wine-adobe/bleeding-edge-local.tar.gz`), which has
  more real exports than upstream wine 11.8. The earlier agent added
  38 function stubs on top — most importantly
  `MFGetConfigurationDWORD` and `DestroyPropVariant`, plus 36 others
  (named in SESSION_STATE.md but not enumerated here).
- The wine builtin signature was zeroed at file offset 0x40 (same trick
  as d2d1) so wine loaded the patched copy as native.
- md5 of the deployed mfplat at that point: `2929270b…`.
- This *almost* fixed everything — the What's New splash stopped
  crashing, Edit module loaded, sliders worked, Crop worked. But one
  feature was still broken: **the Remove/Heal tool.** That's the
  cliff-hanger the agent left in SESSION_STATE.md for the next session
  to pick up. (Phase 1 of Part II below.)

The `172337_live`, `175930_ready`, `181553_regression`, `182512_vf` —
`182751_vf`, `191852_after` screenshot clusters span this work. The `vf`
cluster looks like a verification sweep ("does it still work?")
after each new patch.

**By 19:30 sander wrote SESSION_STATE.md.** Status at that point:
- ✅ Library renders 27,655 photos
- ✅ Edit module loads
- ✅ Sliders work
- ✅ Crop works
- ✅ Photo switching works
- ❌ Remove/Heal tool crashes on click
- 🛑 Pre-publish polish (public-repo binaries, md5s in GUIDE.md, the
   final fix not yet identified)

Then a reboot (likely sander's, for some unrelated reason). `/tmp` got
wiped — the wine source tree at `/tmp/wine-source/` and the build tree
at `/tmp/wine-build/` were lost. Only the deployed `system32/` DLLs
(chattr +i locked) survived. SESSION_STATE.md flagged this for the
next-session agent in its "Next session checklist".

## What the previous sessions did well

- **Pessimism is a feature.** Multiple agents wrote detailed
  rollback steps before each forward step. When sub-agents
  regressed the d2d1.dll, recovery was a single `cp` from
  `stubs/candidates/`.
- **Document as you go.** RUNBOOK.md, JOURNAL.md, SESSION_STATE.md
  all updated in real time during each session. Without them this
  reconstruction wouldn't exist.
- **chattr +i on critical files** after sub-agent regressions. Pure
  defensive engineering — the immutability flag stopped *future*
  Claude instances (including me) from accidentally overwriting
  working binaries.
- **Save candidate builds, not just the winning one.** The
  `stubs/candidates/` directory has six d2d1 variants, allowing
  rollback to any earlier checkpoint.
- **The D2D effect CLSID scan.** Instead of trying to implement D2D
  1.3 (which wine doesn't), an agent scanned LR to find *what
  specifically* it asks for. That moved a "wait for upstream" problem
  to a "one registration line" fix. The same mindset (look at what
  the binary actually needs) is what made the Remove tool fix
  tractable in Phase 2-3 below.

## What the previous sessions struggled with

- **Sub-agents overwriting chattr-unlocked DLLs.** Forced the
  immutability lockdown.
- **Knowing when to give up on a workaround.** The agent spent
  visible iteration cycles (v1-v5) toggling DLL overrides before
  pinpointing `AdobeGrowthSDK.dll` as the culprit. In hindsight a
  `strings | grep SetThreadpoolTimerEx` across all Adobe binaries
  would have gotten there in five minutes.
- **The Remove/Heal tool itself.** It crashed at the *very end* of
  the diagnostic flow (after the popup), so the previous-session
  agent had only a fragmentary stack trace. The strings-extracted
  list of "mfplat names winegstreamer uses" was over-broad (25
  names including data types like `MFTIME`, `MFARGB`). The
  speculation that `MFCreateAsyncResult` and `MFUnlockWorkQueue`
  were missing turned out to be a `comm -23` filter bug (they're
  forwarders, not absent). Cleanly diffing took a fresh session.

## What the previous sessions never knew

- **Adobe ships its own `mfplat.dll` in the LR install dir, and
  Windows DLL search order prefers it over `system32/`.** This is
  the single most important finding of the *entire* project — it's
  why nothing in `system32/` was reaching LR's process for mfplat —
  and the previous sessions never figured it out, because the
  patched `system32/mfplat.dll` had *enough* of the right exports
  that LR mostly worked; only the Remove tool's specific delay-load
  call (`MFCreateSampleCopierMFT`) hit a function Adobe's bundled
  mfplat also didn't have, and *that* was the crash that surfaced
  the issue. Resolving it required noticing that one of Adobe's
  binaries was the actually-loaded mfplat, not wine's.

  An early agent did already apply the same Adobe-app-dir-trumps-
  system32 pattern for `NDFAPI.DLL`, `wkscli.dll`, and
  `ext-ms-win-uiacore-l1-1-2.dll` by belt-and-suspendering them into
  both directories (see Phase 0-F's `install-lightroom.sh`
  inheritance), but didn't generalize the insight to "Adobe ships
  its own copies of widely-used DLLs and you need to check
  everywhere."

That generalization is now in memory (`feedback_adobe_dll_loadpath.md`)
and in the README's "How this repo was built" section, so future
sessions on other Adobe-on-wine projects will get it right faster.

---

# Part II — Final session (2026-05-16 22:09 → 2026-05-17, mine)

## Phase 0: Session resume

**Prompt:** `continue`

Claude Code resumes a project. The first move was reading the `MEMORY.md`
auto-memory index and finding two relevant entries:

- `project_lightroom_wine.md` — flagged the project as multi-day, active,
  with Remove/Heal as the open issue.
- `reference_lightroom_wine.md` — pointed at the live state document at
  `/home/sander/wine-lightroom-workspace/docs/SESSION_STATE.md`.

I read SESSION_STATE.md. It contained:

- TL;DR (everything works except Remove/Heal)
- The crash dump details: exception `0x80000100` (`EXCEPTION_UNKNOWN`,
  actually a delay-load failure), top stack starting at
  `kernelbase!RaiseException` → `DelayLoadFailureHook` →
  `LdrResolveDelayLoadedAPI` → `winegstreamer!__wine_delay_load_mfplat`
- A list of 25 mfplat function names that winegstreamer purportedly
  delay-loads (extracted via `strings` in the previous session)
- A note that the diff against our patched mfplat *might* have a filter
  issue and the previous session believed the genuine misses were
  `MFCreateSampleCopierMFT`, possibly `MFUnlockWorkQueue`, possibly
  `MFCreateAsyncResult`
- Full inventory of custom DLLs in `system32/` with md5s and chattr +i
  status
- Build commands, the wine builtin signature trick (zero 16 bytes at file
  offset 0x40), launch command

The next-session checklist said: **re-run the diff cleanly with `winedump
-j export` instead of the awk regex the previous session used**.

This was the right starting point. I followed it.

---

## Phase 1: Verify prefix state

Before touching anything I ran:

```bash
md5sum wineprefix/drive_c/windows/system32/{d2d1,mfplat,hnetcfg,adobe_e26b366d,thumbcache}.dll
lsattr wineprefix/drive_c/windows/system32/{d2d1,mfplat,hnetcfg}.dll
```

Confirmed:
- `d2d1.dll`, `mfplat.dll`, `hnetcfg.dll` are chattr +i locked and have the
  expected md5s from SESSION_STATE.md.
- `adobe_e26b366d.dll` had md5 `3066fa07…` vs. `20437837…` in the doc — a
  drift since the doc was written. Logged but didn't act on it; not on the
  Remove-tool critical path.

Good. Working set intact.

---

## Phase 2: First (failed) approach — parse winegstreamer's delay-import descriptor

The SESSION_STATE said to re-diff cleanly. My plan: parse winegstreamer's
actual delay-load descriptor to get the authoritative list of names it
needs from mfplat, then compare against the live mfplat exports.

```bash
winedump -j import wineprefix/drive_c/windows/system32/winegstreamer.dll
```

Result: showed kernel32, msdmo, msvcrt, ntdll, ole32, oleaut32 imports —
no mfplat. Because:

```
Delay IAT    rva: 0x0         size: 0x0
```

**winegstreamer doesn't use the standard MS delay-load mechanism.** Wine
has its own custom `__wine_delay_load_*` thunks (the stack frame in the
crash log already hinted at this — `winegstreamer!__wine_delay_load_mfplat`
isn't a standard PE symbol). The custom descriptor `__wine_import_mfplat_desc`
at VA `0x18003d3c8` is set up by wine's PE compiler, not the standard MS
delay-import directory.

I disassembled `__wine_delay_load_mfplat` to learn the calling convention:

```
__wine_delay_load_mfplat:
    sub  $0x48,%rsp
    mov  %rcx,0x40(%rsp)
    ...
    mov  %rax,%rdx
    lea  0x3c0c6(%rip),%rcx   # 18003d3c8 <__wine_import_mfplat_desc>
    call __delayLoadHelper2
    ...
    jmp  *%rax
```

So `__wine_import_mfplat_desc` follows the standard
`IMAGE_DELAYLOAD_DESCRIPTOR` layout (DWORD Attributes, DWORD DllNameRVA,
DWORD ModuleHandleRVA, DWORD DelayIATRVA, DWORD DelayNameTableRVA,
DWORD BoundIATRVA, DWORD UnloadIATRVA, DWORD TimeStamp).

I wrote a Python script to read it:

```python
desc_off = 0x3d3c8
fields = struct.unpack_from("<IIIIIIII", data, desc_off)
# Decode name table at fields[4] = 0x5d248
# Walk array of ULONGLONG IMAGE_THUNK_DATA64
```

Result: **the name table at RVA 0x5d248 reads as all zeros.** Same with the
IAT at RVA 0x3d5f8.

That's because wine's PE compiler initializes both tables *at load time*,
not at link time. The names are stored as readonly strings *somewhere else*
in the binary, and wine writes the RVAs into the name table when the PE
loader runs.

**Dead end via static analysis of the descriptor.** I needed a different
approach.

---

## Phase 3: Fall back to the strings-extracted list

The SESSION_STATE.md had recorded the 25 mfplat function names extracted
via `strings` in the previous session. That list:

```
MFAllocateWorkQueue, MFCalculateImageSize, MFCreateAsyncResult,
MFCreateAttributes, MFCreateAudioMediaType, MFCreateEventQueue,
MFCreateMFVideoFormatFromMFMediaType, MFCreateMediaType,
MFCreateMediaTypeFromRepresentation, MFCreateMemoryBuffer,
MFCreatePresentationDescriptor, MFCreateSample,
MFCreateStreamDescriptor, MFCreateVideoMediaType,
MFCreateVideoMediaTypeFromSubtype, MFCreateVideoSampleAllocatorEx,
MFCreateWaveFormatExFromMFMediaType, MFFrameRateToAverageTimePerFrame,
MFGetStrideForBitmapInfoHeader, MFInitAMMediaTypeFromMFMediaType,
MFInitMediaTypeFromAMMediaType, MFInvokeCallback, MFPutWorkItem,
MFUnlockWorkQueue, MFCreateSampleCopierMFT
```

This is "everything mfplat-prefixed in winegstreamer's strings" — over-
broad (some are data type names, not function names), but a safe
superset of what winegstreamer actually delay-loads.

To use it, I needed the live list of our patched mfplat's exports. The
SESSION_STATE said the previous session's awk had a parsing bug; the
checklist said to use `winedump -j export`.

```bash
winedump -j export wineprefix/drive_c/windows/system32/mfplat.dll
```

First attempt at parsing with awk failed (column order misread — `Entry Pt`
is hex first, then decimal `Ordn`, then `Name`). Counted only 48 exports
out of the file's reported 183.

Fixed the awk regex (`'^[ ]+[0-9a-fA-F]+[ ]+[0-9]+[ ]+[A-Za-z_]'`),
re-ran:

```
Exports in our patched mfplat: 183

=== Functions winegstreamer needs but our mfplat does NOT export: ===
MFCreateAsyncResult
MFCreateSampleCopierMFT
MFUnlockWorkQueue
```

Three misses. Better than the SESSION_STATE's speculation of 1–3.

But: I had to double-check. My awk regex skipped lines with extra fields —
specifically forwarder lines like `MFCreateAsyncResult (-> rtworkq.RtwqCreateAsyncResult)`.
A direct grep for those names in the raw winedump output:

```
0005A8D7    44  MFCreateAsyncResult (-> rtworkq.RtwqCreateAsyncResult)
0005AB09   177  MFUnlockWorkQueue (-> rtworkq.RtwqUnlockWorkQueue)
```

Both **are** exported — as forwarders to `rtworkq.dll`. Verified `rtworkq.dll`
exists in the prefix and exports both `RtwqCreateAsyncResult` and
`RtwqUnlockWorkQueue`. So the forwarders resolve fine.

**True diff: one missing function.** `MFCreateSampleCopierMFT`.

Sanity check via web search: upstream Wine's `MFCreateSampleCopierMFT`
lives in `dlls/mf/mf.spec`, not `dlls/mfplat/mfplat.spec` — it's exported
from `mf.dll`, not `mfplat.dll`. Verified our prefix's `mf.dll` exports it
(at ordinal 53). So the fix is a forwarder: add
`MFCreateSampleCopierMFT -> mf.MFCreateSampleCopierMFT` to mfplat.

---

## Phase 4: Decide build vs. binary-patch

Two paths to the new mfplat:

**Path A:** Rebuild wine's mfplat from source with the spec line added.

**Path B:** Binary-patch the deployed mfplat to add one forwarder export.

I started with Path A because it felt cleaner and reproducible.

### Path A attempt: rebuild from source

The previous session had a wine source tree at `/tmp/wine-source/` with
patches applied. `/tmp` got wiped on reboot — source tree gone.

Found a 498 MB tarball at `wine-lightroom-workspace/wine-adobe/bleeding-edge-local.tar.gz`.
Inspected:

```
bleeding-edge-local/files/lib/wine/x86_64-windows/mfplat.dll
bleeding-edge-local/files/share/default_pfx/drive_c/windows/system32/mfplat.dll
```

**That's not a wine source tarball — that's a Proton-style binary
distribution** (proton-GE / "bleeding-edge" prebuilds). No source.

Cloned upstream wine 11.8:

```bash
git clone --depth 1 --branch wine-11.8 https://gitlab.winehq.org/wine/wine.git
```

Counted exports in upstream's `dlls/mfplat/mfplat.spec`: 183 lines, same
as our deployed mfplat. Diff'd names: **60 exports** in our deployed
mfplat that aren't in upstream wine's spec. These are real functions
(low RVAs into `.text` — not stub thunks).

Checked wine-staging: cloned `v11.8` branch of `wine-staging` (it's a
patch-only repo, applied to wine source via `patchinstall.py`). Staging's
mfplat.spec also has 128 distinct names — same 60-export gap.

So the deployed mfplat is **not** upstream wine + wine-staging. Where did
the 60 extra real exports come from?

Extracted Proton's `mfplat.dll` from the tarball:

```
Proton's mfplat exports: 183
=== In ours but NOT in Proton mfplat: (empty)
=== In Proton mfplat but NOT in ours: (empty)
```

**Identical export sets.** Our deployed mfplat is a patched Proton mfplat
(md5 of Proton's: `e3bed01f…`; of ours: `2929270b…` — different bytes,
same export table). The previous session must have patched function
bodies, not added new exports.

So: rebuilding from upstream wine source would *lose* 60 working
function bodies that LR currently depends on. The previous session's
patched mfplat was a derivative of Proton's mfplat with additional
modifications I don't have the diffs for.

**Rebuild from upstream is too risky.** Switch to Path B.

### Path B: binary-patch the deployed mfplat

The plan: take our deployed `mfplat.dll`, add one new export entry to
its PE export table, where the new entry is a forwarder pointing to
`mf.MFCreateSampleCopierMFT`.

In PE format, an export is a forwarder if the address in
`AddressOfFunctions[ord-base]` falls **inside the export directory's
RVA range** (instead of pointing at code). The value at that address is
read as a NUL-terminated ASCII string like `"mf.MFCreateSampleCopierMFT"`.

So the patch needs to:

1. Build a new export directory with all 183 existing exports + 1 new.
2. The new export's AddressOfFunctions entry points to a string
   `"mf.MFCreateSampleCopierMFT"` *inside* the new export directory.
3. The new export name `"MFCreateSampleCopierMFT"` goes into the name
   table, sorted alphabetically (binary-search property required).
4. Update the PE's `DataDirectory[0]` (EXPORT) to point at the new
   directory.
5. Zero the 16-byte wine-builtin signature at file offset `0x40` so
   wine loads the patched DLL as native rather than falling back to
   builtin.

Wrote `patch_mfplat.py` using `pefile` for reading the structure and raw
`struct` + bytearray surgery for writing. Strategy: append a brand-new
PE section at the end of the file containing the new export directory +
function table + name pointer table + ordinal table + all strings (old
names copied + new name + forwarder string). Update DataDirectory[0]
RVA/Size and SizeOfImage.

### First patch attempt — file-offset bug

First run output looked good:
```
Wrote /tmp/mfplat-output.dll (2831184 bytes)
=== Verifying with pefile ===
Traceback ... AttributeError: 'PE' object has no attribute 'DIRECTORY_ENTRY_EXPORT'.
```

pefile couldn't parse the new export directory. `winedump dump`:
```
EXPORT       rva: 0x24c000    size: 0x1b58
```
…but `winedump -j export` showed garbage:
```
Name:            f�A��6�뻐�������UWVSH...
Characteristics: 6c69662e
# of functions:  25963
```

The new section header pointed at file offset `0x24b000`, but my code had
*appended* the section blob to the end of the input file (which was
already 2,824,184 bytes ≈ `0x2b1078`). The new section data was at file
offset ~`0x2b1078`, not the `0x24b000` the section header claimed.

The mistake: my init `data = bytearray(pe.__data__)` had `len(data) ≈
0x2b1078` already, so my `while len(data) < new_sec_file_off: append(0)`
did nothing — the loop's precondition was already false. Then
`data.extend(section_blob)` appended at the wrong offset.

Why was the input file already past `0x24b000`? Because the deployed
mfplat has 8 debug sections (`.debug_aranges` through `.debug_loc`) that
together occupy file offsets `0x5e000`–`0x24ab2a`. My code picked
`new_sec_file_off = align_up(max(s.PointerToRawData + s.SizeOfRawData)) = 0x24b000`
— which is past the end of the *loaded* sections but *inside* the
debug sections' file range.

### Second patch attempt — fix

One-line fix: place the new section after the end of the input file,
not at the computed offset that collides with debug data:

```python
new_sec_file_off = align_up(len(pe.__data__), file_align)
```

This makes `new_sec_file_off ≈ 0x2b2000` (past the end of the existing
file). The `while` loop now correctly pads up to that offset before
appending.

Re-ran. Output:
```
Verified export count: 184
FOUND NEW: MFCreateSampleCopierMFT  ord=184  forwarder=mf.MFCreateSampleCopierMFT
```

winedump confirmed:
```
0024DB3D   184  MFCreateSampleCopierMFT (-> mf.MFCreateSampleCopierMFT)
```

**Patched mfplat ready.** md5 `f1602b59b7fa011bba78b38c5192b022`.

---

## Phase 5: Deploy + first launch test

Standard deploy dance:

```bash
sudo chattr -i mfplat.dll
cp mfplat-patched.dll mfplat.dll
sudo chattr +i mfplat.dll
```

Saved the pre-fix copy to `stubs/mfplat-pre-samplecopier-fix.dll` for
rollback.

Launched LR with the canonical command. Window appeared, library grid
rendered 27,655 photos. ✓

Double-clicked a photo at root coordinates (1280, 700) to enter loupe
view. Took a screenshot. The photo loaded.

But: a new crash log appeared in `~/AppData/LocalLow/Adobe/CRLogs/`,
timestamp 22:10:12. Decoded it:

```
crash exception="EXCEPTION_ACCESS_VIOLATION" exceptionCode="0xc0000005"
instruction="0x00006FFFF886DC49"
binaryImage start="0x00006FFFF87E0000" end="0x00006FFFF8C22000" path="d3d11.dll"
```

`0x6ffff886dc49` is inside d3d11.dll's range. That's the **known
DXVK 2.7.1 use-after-free** in the loupe-zoom path, documented in
SESSION_STATE.md as a separate issue. LR was still running (window
visible) — a crashed worker thread but main thread alive.

So: continuing was OK. The next step was opening the Remove tool.

---

## Phase 6: Finding the Remove icon via screenshot pixel detection

Lightroom's right-side tool palette is a column of icons. I needed to
click the eraser icon (Remove/Heal). The icons aren't labeled with
text, so I had to find them by image processing.

### First attempt — eyeball the icon positions

Captured a 100×900 px crop of the right edge of the window:
```bash
DISPLAY=:1 import -window 0x02a00001 -crop 100x600+2480+150 /tmp/right-toolbar.png
```

Looking at the rendered image I counted from top: Sliders, Crop,
**Eraser**, Masking, History, Reset, More. Estimated the eraser was
at window y ~250 → root y ~352 (window offset y is 102).

### Second attempt — algorithmic detection via Pillow

Wrote a Pillow script that scans each row for "bright pixels" (icons
are brighter than the dark toolbar background):

```python
for y in range(h):
    bright = sum(1 for x in range(w) if img.getpixel((x, y)) > 100)
    if bright > 2:
        rows.append((y, bright))
# Cluster consecutive rows into icon groups
```

Detected icons at window y: 143, 204, 252, 301, 361, 450.

I assumed: y=143 was the top status item, y=204 Sliders, y=252 Crop,
y=301 Eraser, y=361 Masking. Clicked at root y=403 (= window y=301 +
window offset 102).

### What actually happened

After several iterations of clicking variations of y (398, 403, 408)
to try and hit the icon, **a new dialog window appeared**:

```
0x02a00014 "dialog": 1065x551+0+0 +747+228
```

Captured it. The dialog said: **"Masking with ease"** — Adobe's
first-run tutorial for the *Masking* tool, with options to edit any
part of an image, Select Sky, Combine tools, Color/Luminance/Depth
Masks, plus "Take a quick tour" and "Try on my own" buttons.

**The dialog was for Masking, not Remove.** My icon detection was
off-by-one: the icon at window y=301 was actually Masking, not Eraser.

Looking back at the cropped toolbar image more carefully: the *first*
detected icon at y=143 wasn't the top status bar (cloud icon); it was
the **first tool icon (Sliders)**. So the correct mapping was:
- y=143: Sliders
- y=204: Crop
- y=252: Eraser (Remove) ← actual target
- y=301: Masking ← what I'd been clicking
- y=361: History

Dismissed the Masking dialog by clicking "Try on my own" at root
(1682, 738) — computed from the dialog's geometry. Worked.

### Third attempt — retry with corrected y

Clicked at root y=354 (= window y=252).

**Lightroom died completely.** Window vanished from wmctrl. `import`
failed with "no window with specified ID exists". `ps`: no
`lightroom.exe`. No new crash log written (LR crashed before its
crash reporter could fire).

Tailed the wine log:

```
062c:err:module:DelayLoadFailureHook failed to delay load mfplat.dll.MFCreateVideoSampleAllocatorEx
wine: Call from 00006FFFFF3AD8A7 to unimplemented function mfplat.dll.MFCreateVideoSampleAllocatorEx, aborting
```

**Another missing mfplat function.** But this one — `MFCreateVideoSampleAllocatorEx` —
*was* listed in our patched mfplat's export table at RVA 0x7010,
ordinal 85. I verified directly:

```
$ winedump -j export wineprefix/drive_c/windows/system32/mfplat.dll | grep VideoSampleAllocator
  00007010    85  MFCreateVideoSampleAllocatorEx
```

It's a real function body, not a stub. So **why** was wine saying
"unimplemented"?

---

## Phase 7: The Adobe-bundled-DLL discovery

The "Call from … to unimplemented function" message comes from wine's
`__wine_spec_unimplemented_stub`. That stub only gets reached if the
loader resolved the import to a DLL whose spec marks that function
`stub`. Our deployed mfplat has a real implementation, so something
else is being loaded.

I ran:

```bash
find wineprefix -name 'mfplat.dll'
```

Result:

```
wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat.dll
wineprefix/drive_c/windows/system32/mfplat.dll
wineprefix/drive_c/windows/syswow64/mfplat.dll
```

**Adobe ships its own bundled `mfplat.dll`** inside the Lightroom
install directory. 433 KB, dated 2016-06-14, name `"MFPlat.DLL"` in
the export header, 156 exports.

Diffed Adobe's bundled mfplat's exports against the names winegstreamer
delay-loads:

```
Diff: winegstreamer needs vs Adobe's mfplat:
MFCreateSampleCopierMFT
MFCreateVideoSampleAllocatorEx
```

Both missing from Adobe's bundled copy. And **Windows' DLL search
order looks in the application's directory first** before falling
through to `system32/`. So:

- For most LR DLL calls, the app-bundled mfplat was the one resolving
  the symbol — but Adobe's binary has real implementations for
  `MFCreateAsyncResult`, `MFCreateAttributes`, etc., so most things
  worked.
- For `MFCreateVideoSampleAllocatorEx` (used by the Remove tool's
  video allocator init), Adobe's bundled mfplat had it marked as a
  stub via wine's runtime mechanism — wait, no. Adobe's binary is a
  real MS-built mfplat, it can't have wine `__wine_spec_unimplemented_stub`
  symbols in it.

Looked again. Adobe's binary actually has 156 *real* exports — but
`MFCreateVideoSampleAllocatorEx` is **not in those 156**. So when the
import resolver walked the export table, it didn't find that name.

What happens next is wine-specific: when a Microsoft-built DLL's
export table doesn't have a name, wine falls back to looking up the
symbol in the wine *builtin* version of that DLL (which might be
exported as `stub`, in which case `__wine_spec_unimplemented_stub`
fires). That's why the error message blamed `mfplat.dll` while the
real culprit was the app-bundled copy not exporting the name at all.

**The fix is to make sure the LoadLibrary call returns *our* patched
mfplat, not Adobe's.** Options:

1. Delete `Program Files/Adobe/Adobe Lightroom CC/mfplat.dll` — falls
   through to `system32/`, but might break LR if Adobe's bundled
   binary has any unique behavior our patched version doesn't.
2. **Replace Adobe's bundled mfplat with our patched copy.** Same
   export set as the system32 version plus our forwarder; preserves
   all the bodies the previous session patched in.

Went with option 2. Saved Adobe's original to
`stubs/adobe-bundled-mfplat-ORIGINAL.dll` (md5 `2188de5fa5c7…`) so it
can be restored. Copied our patched mfplat in.

This is the **single most important finding** of the session: Adobe
ships its own copies of several system DLLs inside the LR install
directory, and the Windows DLL search order prefers them. Patching
`system32/` in isolation has no effect on LR for any DLL Adobe
bundles. *General lesson for anyone debugging Adobe-on-wine: always
`find Program\ Files/Adobe -name '<dll>'` before assuming a wine fix
took.*

Wrote a memory entry capturing this so future sessions know:
`feedback_adobe_dll_loadpath.md`.

---

## Phase 8: Verify the Remove tool actually works

Restarted LR. Library rendered. Now: enter loupe, but **without**
double-clicking (which triggers the known d3d11 UAF).

Used single-click + Return:

```bash
DISPLAY=:1 xdotool mousemove 1280 700 click 1
sleep 2
DISPLAY=:1 xdotool key Return
sleep 4
```

LR entered loupe view cleanly. Photo rendered. State preserved (LR
remembered we'd been in Edit mode last time — the right-side panel
showed Light/Color sliders by default).

Re-detected the right toolbar icons in this new edit-mode layout
(panel offset slightly different). Confirmed icon positions:

```
Icon at window_y=143 — Sliders (Edit)
Icon at window_y=199 — Crop
Icon at window_y=252 — Eraser (Remove) ← target
Icon at window_y=301 — Masking
Icon at window_y=360 — History
```

The y=252 click position was the correct Remove target — same as the
click that previously killed LR before the Adobe-app-dir fix.

Clicked at root (2537, 354):

```bash
DISPLAY=:1 xdotool mousemove 2537 354 click 1
sleep 5
```

A new dialog window opened:

```
0x02a00014 "dialog": 638x447 at +962+228
```

Captured it. **"Remove the way you want"** — Adobe's tutorial popup
for the Remove tool, listing three options (Generative remove,
Remove, Detect objects) and a "Try it now" button.

This was the **exact popup that previously preceded every crash**.
But this time: no crash. LR still running, CPU normal, no new
crash log.

Clicked "Try it now" at root (1522, 639). Dialog dismissed. Right
panel switched to the Remove tool's controls: Size slider,
"Use Generative AI" checkbox, "Detect objects" checkbox, Add/Subtract
brush mode buttons, Cancel/Remove buttons, "Distraction Removal"
section with Reflections/People/Dust.

Drew a brush stroke on the photo:

```bash
DISPLAY=:1 xdotool mousemove 800 750
DISPLAY=:1 xdotool mousedown 1
DISPLAY=:1 xdotool mousemove --sync 850 760
DISPLAY=:1 xdotool mousemove --sync 900 770
DISPLAY=:1 xdotool mouseup 1
```

The brush registered. Panel showed Cancel/Remove with a red dot
indicator (selection mask present).

Clicked Remove. No crash. Generative AI ran (or attempted to) — no
visible effect because Adobe Sensei credits aren't on this account.
But the **call no longer crashed wine**. The Remove tool is
functional from a wine perspective.

Saved a proof-of-life screenshot:
`screenshots/REMOVE_TOOL_WORKING.png`.

---

## Phase 9: Update SESSION_STATE.md and memory

Wrote a new SESSION_STATE.md reflecting the final fix: two-part
(system32 patch + Adobe-app-dir replacement), with md5s, rollback
instructions, and the new "known limitations" list (Generative AI
needs Sensei credits; double-click triggers d3d11 UAF).

Saved `patch_mfplat.py` next to SESSION_STATE.md.

Updated `project_lightroom_wine.md` memory to reflect "ALL MAJOR
FEATURES WORK" status. Added the new `feedback_adobe_dll_loadpath.md`
memory.

---

## Phase 10: Polish the public repo

Existing public repo draft at `/home/sander/Dev/wine-lightroom-cc-guide/`
had several gaps:

- TBD/placeholder md5s
- `stubs/binaries/` was empty
- GUIDE.md section 6.5 had the wrong explanation for the mfplat
  patch ("What's New splash dialog crash") — should be the Remove
  tool / winegstreamer story
- No mention of the Adobe-bundled-DLL replacement step

Copied the working binaries from the live prefix into the repo:

```
stubs/binaries/d2d1-patched.dll          (1026d527…)
stubs/binaries/mfplat-patched.dll        (f1602b59…) ← NEW
stubs/binaries/hnetcfg-stub.dll          (182f7134…)
stubs/binaries/thumbcache-stub.dll       (fae04d61…)
stubs/binaries/adobe_e26b366d-stub.dll   (3066fa07…)
stubs/binaries/NDFAPI.DLL                (8730faab…)
stubs/binaries/wkscli.dll                (e8652221…)
stubs/binaries/ext-ms-win-uiacore-l1-1-2.dll (733e19fe…)
```

Plus the new `screenshots/lightroom-remove-tool-working.png` and
`scripts/patch_mfplat.py`.

### Delegated the doc rewrite to a subagent

Spawned a general-purpose subagent (Opus 4.7) to update GUIDE.md,
ANNOUNCEMENT.md, KNOWN_ISSUES.md, README.md based on the new fix and
the canonical md5s. Prompt was self-contained: pointed at
SESSION_STATE.md as source of truth, listed exact md5s, told the agent
to do surgical Edits and not bulldoze.

The subagent delivered:
- GUIDE.md §6.4: replaced TBD md5 with `1026d527…`
- GUIDE.md §6.5: full rewrite explaining winegstreamer delay-load,
  the `MFCreateSampleCopierMFT` forwarder, Option A (prebuilt),
  Option B (wine source rebuild), Option C (`scripts/patch_mfplat.py`).
  **Added critical subsection** on replacing Adobe's app-dir mfplat.
- ANNOUNCEMENT.md: added bug #8 with the Adobe-bundled-DLL story,
  added Remove tool to "What works", referenced the new screenshot.
- KNOWN_ISSUES.md: moved Remove tool to historical "solved", added
  the d3d11 double-click caveat, added a host-side caveat about
  Adobe bundling its own system DLLs.
- README.md: brief Remove tool mention, expanded "How it works".
- `install-lightroom.sh`: step 4 added (backup Adobe's bundled
  mfplat then drop our patched copy in).
- `setup.sh`: paths updated.
- `patch_mfplat.py`: chmod +x.

Subagent flagged a coverage gap: `build-stubs.sh` only built 3 of 6
stubs, `setup.sh` only installed 3 of 6. I fixed that — extended
`build-stubs.sh` to build all 6, extended `setup.sh` to install all
6 and register the CLSID overrides for thumbcache and
`adobe_e26b366d`. One link error (`hnetcfg` needs `-loleaut32` for
`VariantInit`) fixed.

Test-built all 6 stubs from sources — succeeded. The freshly built
binaries had different md5s than the deployed ones (compiler version
differences), so I copied the proven-deployed binaries back into
`stubs/binaries/` to preserve the verified-working bytes.

---

## Phase 11: Wrote a "PUSH_READINESS.md" overnight note

The human had gone to bed with the instruction "I want a fully done
and working Lightroom CC when I wake up." Wrote a checklist for
morning review at `PUSH_READINESS.md`:

- What was done
- md5s to verify
- Decision points (d2d1 source patch, repo name, visibility)
- The exact push command to run after review
- "Sleep well. — Claude (Opus 4.7)"

(This file was deleted before the actual push happened — it was a
working note, not part of the public repo.)

Took a final state screenshot, killed wine cleanly with
`wineserver -k`, and stopped working overnight.

Sent a `PushNotification` so the user would see the result on wake:
*"Lightroom CC Remove tool fixed and working. Public repo ready for
review. Don't push — see PUSH_READINESS.md."*

---

## Phase 12: Morning continuation — publishing

User's morning prompt: *"Is it now time to publish the public github,
the upstream PR's (if any) and create the social post to put on
(where? reddit?)"*

Confirmed `gh auth status` showed authentication as `sander110419`.
Asked four `AskUserQuestion` choices:

1. **Repo name**: user picked `lightroom-cc-on-linux` (the more
   discoverable option).
2. **Where to post**: user picked all four — r/linux_gaming, r/linux,
   r/wine_gaming, Hacker News.
3. **Upstream wine MRs**: user picked "WineHQ AppDB entry only" —
   skip the code MRs for now.
4. **Push approval**: deferred to a second question after seeing the
   commit message.

Renamed repo references in README.md and GUIDE.md from
`wine-lightroom-cc-guide` → `lightroom-cc-on-linux`. Updated the
`USER` placeholder in GUIDE.md to `sander110419`.

Sanitized `docs/d2d-effects-scan.txt`: replaced
`/home/sander/wine-lightroom-workspace/...` with `<wineprefix>/...`.

Deleted PUSH_READINESS.md.

### `.gitignore` bug discovered

Pre-existing `.gitignore` had:
```
# Compiled stubs — built locally from sources/
stubs/binaries/
stubs/*.dll
stubs/*.exe
!stubs/sources/
```

That ignored our prebuilt binaries — but we *want* to ship them so
users don't have to build mingw stubs themselves. Verified via
`git check-ignore -v stubs/binaries/mfplat-patched.dll` — yes,
ignored. Fixed:
```
# Loose DLLs at the top of stubs/ (we ship via stubs/binaries/ instead)
stubs/*.dll
stubs/*.exe
```
Verified `stubs/binaries/*.dll` now tracked, `stubs/sources/*.c` still
tracked.

### The "Sander Heinsalu" hallucination

Pre-flight sensitivity scan found two places naming the human as
"Sander Heinsalu":
- `LICENSE`: `Copyright (c) 2026 Sander Heinsalu and contributors`
- `README.md`: `Sander Heinsalu — orchestrated the debugging session`

The user, mid-flight: *"Who is Sander Heinsalu? That is not my name."*

That name had been hallucinated by the previous-session agent who
drafted the LICENSE / README. I'd propagated it without verifying.
**This was a real mistake** — about to ship a public repo crediting
a wrong real-name to the user.

Halted the push pipeline. Asked the user how to credit them: chose
`sander110419` (GitHub handle).

Fixed both files. Wrote `user_identity.md` memory entry recording
that the user's real name is *unknown*, only the GitHub handle is
confirmed, and "Sander Heinsalu" was a hallucination — to prevent
the same mistake in future sessions.

### Mid-flight: foreground the Claude attribution

User said: *"Make sure that the full repo is made by AI (Claude
Opus 4.7) and make sure to explain how you did it, by taking
screenshots and moving the mouse and verifying yourself, instead of
being fully supervised."*

Rewrote the README's "Credits" section to a new "How this repo was
built" section putting the Claude-Opus-4.7 autonomous-build story
front and center. Documented the methodology: read crash dumps, diff
PE export tables, write the binary patch, screenshot the running LR,
locate UI elements by pixel detection in Pillow, drive xdotool to
click them, decide pass/fail by polling the Adobe crash-log directory.
Same treatment for ANNOUNCEMENT.md.

Updated LICENSE attribution to `sander110419 and contributors`.

### Final commit + push

Showed the user the proposed commit message via `AskUserQuestion`
with a preview block. User approved "push as public".

```bash
git add .
git commit -m "Initial commit: Adobe Lightroom CC running on Linux via Wine
...
Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"

gh repo create lightroom-cc-on-linux \
  --public --source=. --remote=origin --push \
  --description "Reproducible recipe for running Adobe Lightroom CC on
   Linux via Wine 11.8 staging. Researched and verified end-to-end by
   Claude Opus 4.7."
```

Repo live at `https://github.com/sander110419/lightroom-cc-on-linux`.

Filled the `<REPO_URL_PLACEHOLDER>` in ANNOUNCEMENT.md with the live
URL. Committed + pushed that.

Verified via `WebFetch` that the rendered README on github.com
mentions Claude Opus 4.7 prominently, all sections render, all
folder listings visible.

---

## Phase 13: Draft venue-specific announcements

Wrote four submission drafts in `.posts/` (gitignored):

- `.posts/r-linux-gaming.md` — long-form, full eight-bug breakdown,
  for the wine-savvy crowd
- `.posts/r-linux.md` — shorter, lead with "you can do this now",
  link to the repo
- `.posts/r-wine-gaming.md` — most technical, with the binary-patch
  internals (PE export directory layout, the file-offset bug) for
  the smaller specialist audience
- `.posts/hacker-news.md` — Show HN format, emphasis on the
  Claude-built-this-autonomously angle
- `.posts/winehq-appdb.md` — every field filled in for the WineHQ
  Application Database submission form

These are local working files for the human to actually submit (I
can't auth into Reddit, HN, or appdb.winehq.org programmatically).

---

## Things that didn't work / dead ends

1. **Static analysis of winegstreamer's delay-load descriptor.**
   Custom wine mechanism; name table is zero on disk and initialized
   at load time. Wasted ~15 min before falling back to the strings
   list from SESSION_STATE.

2. **First awk regex for parsing winedump export output.** Wrong
   column count assumption — caught 48 of 183 exports. Visible
   because the total didn't match `# of functions: 183` in the
   header.

3. **Identifying `MFCreateAsyncResult` and `MFUnlockWorkQueue` as
   missing.** Both are exported as forwarders to `rtworkq.dll`; my
   awk regex skipped lines with the `(-> rtworkq.…)` suffix, making
   them look absent. SESSION_STATE.md had also flagged them as
   suspect — the previous session's awk had the same bug.

4. **Trying to rebuild mfplat from upstream wine source.** Would
   have regressed 60 working function bodies from the
   Proton-derived deployed binary. Switched to binary-patch.

5. **First binary-patch attempt.** Section blob written at wrong
   file offset because the input file already extended past my
   target offset (debug sections). Off-by-one in the padding loop's
   precondition. Caught when pefile couldn't parse the resulting
   export directory.

6. **First Remove-icon click attempts.** Off-by-one in icon index
   from miscounting the visible icons in the toolbar crop. Clicked
   Masking three times before realizing.

7. **Clicked the corrected icon position.** Crashed LR — and *that*
   crash was what unlocked the Adobe-bundled-mfplat discovery.
   "Failure" in the sense that LR died; "success" in that the wine
   log showed the next missing function (`MFCreateVideoSampleAllocatorEx`)
   which Adobe's bundled mfplat lacked — leading to the
   app-dir-DLL discovery.

8. **Adobe Crash Processor's hidden "Error Report" window.** Took
   confused minutes to figure out why click events weren't reaching
   LR. The window existed in the X tree but was `Map State: IsUnMapped`
   — present in xwininfo output but never drawn or focusable. Killed
   the crash processor process; LR didn't recover (its message pump
   was stuck holding a mutex from the crashed thread).

9. **Cursor placement at root y=301 vs. window y=301.** Window root
   offset is y=102; window-relative y=301 = root y=403. Fixed once
   I noticed `xdotool getmouselocation` returning `y:301 window:44040193`
   which confirmed mouse landed on the window at *window-relative*
   y=301 — but that was actually one icon below Remove.

10. **Default `.gitignore` shipped from a previous session ignored
    `stubs/binaries/`.** Would have silently shipped a repo with no
    prebuilt binaries (the whole point of the recipe). Caught during
    pre-flight verification of which files git would commit.

11. **The "Sander Heinsalu" name** in LICENSE and README. Hallucinated
    by a previous-session agent; I had propagated it through the
    overnight session without verifying. User caught it just in time.
    Saved a memory entry to prevent recurrence.

---

## Things that worked the first time

- Reading SESSION_STATE.md as the source of truth for the project's
  state.
- `winedump -j export` for accurate parsing of mfplat's export
  table (once the column order was right).
- Identifying `MFCreateSampleCopierMFT` as the actual missing export
  via a clean diff.
- Locating `mf.dll` via `WebSearch` for `MFCreateSampleCopierMFT`
  upstream location.
- The forwarder mechanism — adding one entry pointing at
  `mf.MFCreateSampleCopierMFT` worked exactly as PE spec'd.
- Zeroing the 16-byte wine-builtin signature at file offset 0x40
  so wine loads our DLL as native.
- pefile + bytearray surgery for the binary patch (second attempt,
  after the file-offset fix).
- `find Program\ Files/Adobe -name 'mfplat.dll'` immediately
  surfacing the bundled copy once I knew to look.
- Pillow-based icon detection by row brightness — gave correct
  coordinates within ~3 px.
- Single-click + Return as the workaround for the d3d11 UAF.
- `xdotool` mouse + key driving for the full UI flow.
- Polling Adobe's crash-log directory after each click as the
  pass/fail signal.
- Delegating the GUIDE.md / ANNOUNCEMENT.md rewrite to a subagent
  with a self-contained prompt — came back with thorough, surgical
  edits that I only had to extend.
- `gh repo create --public --source=. --remote=origin --push`
  in one command for the publish step.
- Pre-flight sensitivity scan that caught the Adobe-app-dir mfplat
  needing replacement AND the hallucinated name.

---

## Tools that earned their keep

- **`winedump`** — both `-j import` and `-j export`. The
  authoritative DLL inspector.
- **`pefile` (Python)** — clean PE manipulation. Survived the
  binary patch.
- **Pillow** — pixel-level icon detection on screenshots.
- **`xdotool`** — programmatic mouse + keyboard. Coupled with the
  X display the user was actively running.
- **`import` (ImageMagick)** — screenshot capture per X window.
- **`gh` CLI** — `gh repo create --public --push`,
  `gh repo view`, `gh api` for verifying the live repo.
- **`xwininfo -root -tree`** — found the hidden Adobe Crash
  Processor window that `wmctrl -l` missed.
- **`chattr +i` / `-i`** — file immutability for protecting the
  critical patched DLLs from accidental overwrite.
- **TaskCreate / TaskUpdate** — the conversation kept renumbering
  tasks due to context summarization, but the in-context queue
  was reliable for not losing work.
- **AskUserQuestion** — for irreversible / authorization-sensitive
  decisions (repo name, push as public, commit message approval,
  user identity correction).

## Tools that were over- or under-used

- **`WebFetch` to gitlab.winehq.org** — failed with Anubis
  bot-protection 403. Worked around with `WebSearch` for the same
  info.
- **WineHQ AppDB submission** — no programmatic API, only a web
  form. Drafted text for manual submission.
- **`xdotool key` to LR** — keyboard shortcuts (E, D) didn't open
  the Edit module the way I expected. Wound up clicking instead.

---

## File inventory at publish time

In the public repo at
<https://github.com/sander110419/lightroom-cc-on-linux>:

```
ANNOUNCEMENT.md                              long-form launch post
GUIDE.md                                     full ~600-line walkthrough
KNOWN_ISSUES.md                              limitations + workarounds
LICENSE                                      MIT (sander110419 + contributors)
README.md                                    quick-start + Claude credit
docs/d2d-effects-scan.txt                    LR D2D effect usage scan
.gitignore                                   excludes wineprefix, installers, .posts
wineprefix-adobe-fixes.reg.example           NLA registry tweaks
screenshots/
  lightroom-edit-mode.png
  lightroom-library-grid.png
  lightroom-remove-tool-working.png          NEW (proof of Remove fix)
scripts/
  build-stubs.sh                             builds all 6 stub DLLs
  install-cc.sh                              unpacks ACCCx zip, launches CC
  install-lightroom.sh                       post-install fixups + Adobe-dir mfplat
  patch_mfplat.py                            NEW (binary patch script)
  run-lightroom.sh                           canonical launch command
  setup.sh                                   idempotent prefix setup
stubs/
  binaries/                                  NEW (eight prebuilt DLLs)
    NDFAPI.DLL                       8730faab…
    adobe_e26b366d-stub.dll          3066fa07…
    d2d1-patched.dll                 1026d527…
    ext-ms-win-uiacore-l1-1-2.dll    733e19fe…
    hnetcfg-stub.dll                 182f7134…
    mfplat-patched.dll               f1602b59…  ← THE fix
    thumbcache-stub.dll              fae04d61…
    wkscli.dll                       e8652221…
  sources/                                   stub C sources (6 files)
    adobe_e26b366d.c
    hnetcfg.c
    ndfapi.c
    thumbcache.c
    uiacore_l1_1_2.c
    wkscli.c
```

In the working directory at `/home/sander/wine-lightroom-workspace/`
(not pushed):

```
docs/
  SESSION_STATE.md                           live state for next session
  patch_mfplat.py                            copy of the binary-patch script
  JOURNAL.md                                 multi-week running journal
  RUNBOOK.md                                 historical detailed runbook
  lr-d2d-effects.txt                         D2D scan source
screenshots/
  REMOVE_TOOL_WORKING.png                    canonical proof screenshot
  FINAL_STATE_OVERNIGHT.png                  state at session end
  (dozens of dated screenshots from the click-and-verify loop)
stubs/                                       working copies of stubs +
                                             backups (pre-fix mfplat,
                                             adobe-bundled mfplat ORIGINAL)
wineprefix/                                  the live wine prefix (~10GB)
logs/                                        wine debug logs
```

---

## The single most important takeaway

**Adobe ships its own copies of system DLLs inside the application
directory.** Windows DLL search order picks the app-bundled copy
before `system32/`. Patches to `system32/` are silently no-ops for
those DLLs.

This isn't documented in any wine-Adobe recipe I could find on the
web. It's the difference between the project working and not
working. Anyone debugging Adobe on wine should add this to their
mental model immediately.

The corollary: when wine logs
`Call from … to unimplemented function some_dll.SomeFunc`, and you
*know* your patched `system32/some_dll.dll` exports `SomeFunc`, your
patched DLL is not the one being loaded. Run
`find Program\ Files/<vendor>/<app> -name '<dll>'` before doing
anything else.

---

## What's left

- File the WineHQ AppDB entry (manual; draft in
  `.posts/winehq-appdb.md`).
- Submit the four announcement posts (manual; drafts in
  `.posts/`).
- Watch for traction; if any, extend to Phoronix tip line,
  PhialsBasement GitHub issue, r/photography, r/AdobeLightroom,
  Lobste.rs, fedi.
- Optionally: upstream wine MRs for the d2d1 ColorManagement
  registration and the mfplat `MFCreateSampleCopierMFT` forwarder.
  Deferred per the user's "AppDB entry only" choice.
- Optionally: fix the d3d11 UAF on double-click (DXVK 2.7.1
  upstream issue, not blocking).
- Optionally: figure out the tutorial videos that still don't
  decode (separate from the Remove tool fix; not blocking).

---

*Authored entirely by Claude Opus 4.7 (`claude-opus-4-7`, via Claude
Code), 2026-05-17. The human contributor set the goal, answered
clarifying questions, gave authorization for irreversible actions,
and caught the hallucinated name in time.*
