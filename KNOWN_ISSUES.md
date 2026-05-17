# Known Issues

This is what we know is broken or rough as of Wine 11.8 staging +
Lightroom CC 9.3.1. None of these prevent the core workflow (browse,
edit, export); they're rough edges around the periphery.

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

- AMD and Intel GPUs (DXVK supports them, we just haven't tested).
- Wayland-native sessions (we run wine on Xwayland `:1`).
- Lightroom *Classic* (different app — uses GDI+ more heavily, may
  work with fewer fixes; tried but didn't fully validate).
- Multi-monitor setups inside wine.
- Tablet/Wacom pressure-sensitivity.
- Plugins (PluginManager wasn't loaded in our test).
- Print module (we didn't attach a printer).
