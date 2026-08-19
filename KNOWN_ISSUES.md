# Known Issues

This is what we know is broken or rough as of Wine 11.8 staging,
Creative Cloud 6.10.0.252.3 and Lightroom CC 9.5. None of these prevent the
core workflow (browse, edit, export); they're rough edges around the
periphery.

Fixed problems and how they were fixed live in [FIXES.md](FIXES.md);
`pixi run doctor` checks for the ones that are detectable.

## Installer / Creative Cloud desktop

### KANC (Adobe Native Client) install fails with HTTP error 302

When the CC apps panel tries to install KANC_7.0.2 (a small prerequisite
component), the install fails with:

```
event.error_code = "302"
event.subtype = "error"
event.workflow = "Apps"
ccd.error_type = "resource"
```

Plus an earlier `ACCC_BROWSER_LOAD_ERROR` with `Error_Reason: timeout`.

Root cause: Adobe's "Hyperdrive" downloader uses
`useSecureUrlForBitsDownload=true` which goes through wine's BITS
implementation. Wine's iphlpapi doesn't implement the NetworkChange
notifier path, so BITS thinks the network is offline, and the redirect
on the secure URL isn't followed.

**Impact:** None we've observed. Lightroom installs successfully through
the CC apps panel despite this error, presumably because the LR
installer uses a different download code path. Other CC apps may or
may not be affected — we only tested Lightroom CC.

### Adobe Notification Client (KANC) always fails with error 505

KANC is delivered as a **UWP/Appx** package, and wine cannot install
Appx packages at all. The install reaches ~89% and then:

```
FATAL: Error (Code = 505) executing in command 'AddUWPAppxCommand' for package: 'KANC-mul'
ERROR: Privilege lowering failed! Could not get Shell window or any user window.
ERROR: Failed to launch hdhelper exe ... for install UWP with error code 0
```

CC triggers this automatically at startup, so the Apps panel shows a
permanent "Installation failed / Retry" tile for it. **Harmless** —
KANC only drives desktop notification toasts, it is marked
`isHidden: true` in the catalog, and nothing else depends on it.
Lightroom and every other regular (non-Appx) product install fine.
Not fixable without Appx support in wine.

Note the second line: HDHelper de-elevates by calling
`GetShellWindow()`, which returns NULL because no explorer shell runs
in the prefix. That only matters on the UWP path; regular HD packages
never take it.

### Apps panel spins forever / shows no apps (CCXProcess dead)

The CC window opens and sign-in works, but the Apps tab shows an
endless spinner or an empty list — while `ACC.log` proves the backend
is fine (`Sending message to UI observers` with the full catalog,
`Adding to show LRCC_x.y as it is latest and available to install`).
The tell is this line repeating every 15 s:

```
VulcanWrapper | Could not get CCXP endpoint, broadcasting!
```

Root cause chain:

1. The GrowthSDK native addon (`growthsdk.node`) calls
   `SetThreadpoolTimerEx`, which wine ≤ 11.x does not export, crashing
   `node.exe`. That's why `install-cc.sh` renames it to `.disabled`.
2. But with the addon file missing, the SDK's JS loader **throws at
   `require()` time** (`Error: Could not find Growth SDK Node Addon`),
   which kills `CCXProcess.exe` just as dead.
3. No CCXProcess → Adobe Desktop Service never gets a CCXP endpoint →
   the Apps panel UI (which is fed through CCX) never renders.

**Fix (automated):** `scripts/patch-growthsdk.py` (called from
`install-cc.sh` step 5) rewrites the loader's catch branch to return a
four-method stub instead of throwing. CCX then takes Adobe's own
designed failure path — `GrowthSDK > Failure to launch GrowthSDK` in
`CCX Process.log` — and keeps running. That log line is *expected and
harmless*; the success signal is `onCcxStartedUp :
ccxprocess.Initialized Message received` in `ACC.log`.

Verify CCXProcess is alive with `pgrep -f 'libs.node.exe'` or
`scripts/doctor.sh`.

### Apps catalog empty + `Error 68` (DNS-level ad blocker)

If your network runs AdGuard Home / Pi-hole / unbound with an ad
blocklist, Adobe's telemetry-ish domains are often blackholed — and CC
treats one of them as a *hard dependency*:

- `cc-api-data.adobe.io` — **required.** Blackholed → repeated
  `Error 68` (curl: connection refused) in `ACC.log` and the product
  catalog never loads. Whitelist it.
- `sstats.adobe.com`, `stats.adobe.com`, `adobe.demdex.net`,
  `dpm.demdex.net` — analytics; CC tolerates losing these (errors in
  the log, no functional impact observed).

Diagnose with `getent hosts cc-api-data.adobe.io` — an answer of
`0.0.0.0` or `::` means your resolver is blackholing it. Whitelist the
domain in the blocker; a temporary `/etc/hosts` entry with the current
ELB IP works in a pinch but will rot (the IPs rotate).

### `e26b366d-...` CLSID errors in CC's log

Adobe-internal CLSID. The error is logged at startup but has no observed
functional impact. Cosmetic.

### Adobe Edge Update keeps respawning

The WebView2 installer leaves an `MicrosoftEdgeUpdate.exe /c` watchdog
running. Killing it is fine but it respawns ~2 times before giving up.
No functional impact.

## Lightroom CC runtime

### "What's New" dialog can render weirdly on first run

The first-run intro-video player goes through Media Foundation /
`winegstreamer`, which delay-loads symbols the wine-shipped
`mfplat.dll` doesn't all export. Install the patched `mfplat.dll`
per GUIDE section 6.5 — both copies (system32 and the Adobe-bundled
one inside `Program Files/Adobe/Adobe Lightroom CC/`). After the
dialog has been dismissed once, LR never shows it again in that
profile.

### Double-clicking a thumbnail can lock LR's window (DXVK 2.7.1)

Double-clicking a Library thumbnail enters loupe view through the
`ag.organize.toggleZoom` codepath, which triggers a d3d11
use-after-free under DXVK 2.7.1. The main window stays mapped and
*looks* responsive (cursor changes, hover effects animate) but its
display freezes — the render thread is at 0% CPU and the message
loop is stuck holding a mutex post-crash.

**Workaround:** single-click the thumbnail and press
`Return` / `Enter` to enter loupe. Don't double-click. This avoids
the buggy codepath entirely. When the bug *does* trigger, recover
with `wineserver -k` and relaunch LR — your session state is
preserved.

### Local Thumbnail Cache CLSID `50ef4544-ac9f-4a8e-...` not implemented

Wine doesn't ship the
`HKCR\CLSID\{50ef4544-ac9f-4a8e-a4a7-e1f9d1c1d8e8}` registration that
LR queries to find a thumbnail-cache backing service. LR logs the
miss and falls back to its own internal cache. Cosmetic — your
thumbnails still generate and cache, just inside LR rather than via the
Windows shell service.

### GPU acceleration needs the launcher (`pixi run lightroom`)

Lightroom's "Use Graphics Processor" only works when Lightroom runs with
wine's builtin d3d11/dxgi instead of the prefix-wide DXVK — Camera Raw's
D3D12 init cannot enumerate an adapter through DXVK's dxgi. `run-lightroom.sh`
sets `WINEDLLOVERRIDES=d3d11,dxgi,d3d10core=b` for that reason. Launch
`lightroom.exe` with a bare `wine` command and the option goes grey again, and
Camera Raw **caches** that verdict — delete
`AppData/Roaming/Adobe/CameraRaw/GPU/Adobe Lightroom/Camera Raw GPU Config.txt`
after fixing it. Do not make the override prefix-wide: Creative Cloud needs
DXVK. Full story in FIXES.md section 10 and GUIDE section 6.8.

### AI / ML features fail: "ML model not loaded"  [open]

Subject / sky / object mask generation and the other on-device AI tools fail.
Camera Raw's log shows the models never load:

```
ML inference: default device (Auto Fastest)
WML: Try use GPU? yes
*** Error: ML model not loaded ***
```

The models ship with Lightroom (`Resources/ModelZoo/...`) so this is not a
download problem, and it is not caused by the DNS blocker either. They are
`winml` models executed through **DirectML on D3D12**, and several of the
important ones are fp16 (e.g.
`select_subject_v5_on_device/winml/ss__fp16__july15_2025__...`). Native 16-bit
shader ops require Shader Model 6.2, and wine's builtin `d3d12.dll` reports:

```
Native16BitShaderOpsSupported: NO
SupportsShaderModel_6_2_OrHigher: NO
HighestShaderModel: 0x60
```

**vkd3d-proton does fix the capability but breaks the app.** With
vkd3d-proton 3.0.1 installed, Camera Raw reports `Native16BitShaderOpsSupported:
YES` and `SupportsShaderModel_6_2_OrHigher: YES` — but Lightroom becomes
unusable:

- vkd3d-proton **+ DXVK** → hard deadlock on startup (~190 threads blocked on a
  single critical section, `err:sync:RtlpWaitForCriticalSection ... blocked by`,
  log stops growing).
- vkd3d-proton **+ wined3d** → Lightroom exits during startup, after Camera
  Raw's GPU init has already completed.

So the fix is reverted; `d3d12`/`d3d12core` are pinned back to `builtin`.
Re-test when wine or vkd3d-proton moves on.

Things that do **not** work around it:

- Disabling `DirectML.dll` to force ONNX Runtime onto its CPU provider.
  Lightroom will not start at all — `adobe_c2pa.dll` links against DirectML,
  giving `Unable to load adobe_c2pa library` / `Required C2PA Library could not
  be loaded`.
- Native `d3dcompiler_47` (installed, made no difference to either GPU init or
  ML; harmless to keep).

Non-AI editing is unaffected, and GPU display acceleration works — see the
GPU note above.

### Some advanced GPU features may render incorrectly

Wine's d2d1.dll registers 17 of D2D's ~65 builtin effects, plus our
passthrough for `CLSID_D2D1ColorManagement`. Lightroom only uses 2
builtin effects statically (`ColorManagement` and `Shadow`), but it
*may* invoke other effects dynamically at edit time when you apply
particular tools.

Specifically suspect:

- **AI Denoise / Super Resolution** — these go through CameraRaw's own
  CUDA/DirectML pipeline, not D2D, so they should be unaffected, but
  we've only verified Denoise on test images.
- **HDR edit mode** — `CLSID_D2D1HdrToneMap` is not in wine. If you
  enable HDR mode on a photo and the preview goes black, that's why.

(Remove / Heal turned out to be a Media Foundation issue, not D2D —
see the historical note at the bottom of this file.)

The full list of D2D builtin effects wine doesn't ship is in
`docs/d2d-effects-scan.txt`. None of the missing ones are referenced
*statically* in any LR binary, but dynamic invocation is harder to
audit.

### Tutorial videos don't play

The video player UI loads (mfplat patch makes the host stop crashing)
but the actual frame decode chain through wine's gstreamer plugins
isn't fully wired up — frames don't appear. The patched mfplat is
enough to stop the player from taking down its host dialog, but not
enough to actually play the clip. Skip 'em.

### "Sync with cloud" status is sometimes stuck

LR shows "syncing 0 of 0" indefinitely on a fresh install. Toggling the
cloud sync off and on in `File → Preferences → Cloud` resets it.
Underlying cause unknown — possibly related to the BITS / network
state issue that hits KANC.

### Lens Profile downloads are slow

The lens profile catalog uses the same Hyperdrive code path as KANC.
First time you apply a profile, expect a multi-second pause while wine
chews through the BITS redirects. Subsequent uses are cached and
instant.

### Citrix `libAppProtection.so` log spam

Not LR's fault — it's `/etc/ld.so.preload` system-wide preloading
into wine's 64-bit-launches-32-bit-helpers paths. Causes thousands of
log lines but no functional break. See GUIDE section 3.

## Host-side gotchas

### Wine's case-sensitive PE loader bites every CC app

The lowercase-symlink loop in GUIDE section 6.2 is needed for any CC
app you install, not just Lightroom. If you install Photoshop or
Premiere later, re-run the loop on their directories.

### Adobe ships its own copies of system DLLs — they preempt wine's

Whenever a wine-side fix doesn't seem to take effect, check
`Program Files/Adobe/Adobe Lightroom CC/` (and any other Adobe app
dir) for an app-bundled copy of the system DLL you patched. The
Windows DLL search order looks in the application directory **before**
`system32/`, so an Adobe-bundled DLL silently wins. We've confirmed
this with `mfplat.dll` — Adobe ships a stripped-down 2016 copy
inside the LR install dir that overrode our patched system32 build
until we replaced it too. There's no a-priori way to know which
DLLs Adobe will bundle (`find Program\ Files/Adobe -iname '*.dll'`
in your prefix will list them). Symptom is always the same:
"my patched system32 DLL has the symbol but LR still says it's
missing." Replace the Adobe-bundled copy too.

### NVIDIA driver < 535 may show DXVK validation errors

DXVK 2.7.1 wants Vulkan 1.3. Older NVIDIA drivers (< 535) have an
incomplete VK_KHR_dynamic_rendering implementation that produces
validation-layer warnings (not errors). Functionally fine; cosmetically
noisy. Update your NVIDIA driver.

### Pop!_OS / Wayland: import (ImageMagick) screenshotting is flaky

The `snap.sh` helper uses ImageMagick `import` to capture windows on
Xwayland `:1`. On native Wayland sessions it fails silently. If you
want screenshots, run wine inside an explicit `Xephyr` or use
`gnome-screenshot`/`spectacle`.

## Solved / historical

### Remove / Heal tool crashed mid brush-stroke (fixed 2026-05-16)

Earlier drafts of this guide listed the Remove tool as broken. It
now works end-to-end (open tool → brush selection → Add/Subtract →
Remove). The fix is the mfplat patch documented in GUIDE section
6.5, applied to **both** `system32/mfplat.dll` **and**
`Program Files/Adobe/Adobe Lightroom CC/mfplat.dll`. The missing
symbol was `MFCreateSampleCopierMFT`, which wine 11.8 puts in
`mf.dll` rather than `mfplat.dll`; the patch adds a forwarder
export so `winegstreamer`'s delay-load resolves at brush-init time.

The Generative-AI variant of Remove still requires Sensei cloud
credits + cloud GPU to actually produce output; the call no longer
crashes but Adobe returns a no-op without entitlement. Not a wine
bug.

## Not yet tested

- Intel GPUs (DXVK supports them, we just haven't tested). AMD is covered:
  this fork's verified run is a Radeon 890M on RADV.
- Wayland-native sessions (we run wine on Xwayland `:1`).
- Lightroom *Classic* (different app — uses GDI+ more heavily, may
  work with fewer fixes; tried but didn't fully validate).
- Multi-monitor setups inside wine.
- Tablet/Wacom pressure-sensitivity.
- Plugins (PluginManager wasn't loaded in our test).
- Print module (we didn't attach a printer).
