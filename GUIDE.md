# Adobe Lightroom CC on Linux via Wine — Full Guide

This is the step-by-step recipe for installing and running **Adobe Lightroom
CC** (the cloud-syncing photo app, sometimes called "Lightroom Desktop" —
not Lightroom *Classic*) on Linux using Wine 11.8 staging.

It assumes:

- You're comfortable opening a terminal and running `apt`/`dnf`/`pacman`.
- You've installed wine before, even if just `winetricks corefonts`.
- You have a valid Adobe Creative Cloud subscription that includes
  Lightroom CC.
- You can read shell scripts well enough to know whether you trust them
  before running.

It does **not** assume you know anything about DXVK, D2D, or the Adobe
binary stack — those will be explained as we go.

> **Shortcut:** this fork ships a `pixi` setup that does sections 1–5
> for you, with **no root and no system wine** — `pixi run setup`,
> `pixi run install-cc`, `pixi run install-lightroom`, `pixi run lightroom`.
> See the [README](README.md) quick start. Read this guide when you want to
> know *why* each step exists, or to do it by hand.

Tested combinations:

| Component       | Upstream run                               | This fork's run                                  |
|-----------------|--------------------------------------------|--------------------------------------------------|
| Host OS         | Pop!_OS 22.04 (Ubuntu jammy base)          | Ubuntu 24.04.4 LTS                               |
| Kernel          | 6.18.7                                     | 6.17.0 (tuxedo)                                  |
| Wine            | 11.8 (Staging), from winehq.org repo       | 11.8 (Staging), Kron4ek amd64-wow64 tarball in `tools/` |
| Winetricks      | 20240105                                   | latest from git (fetched by `fetch-tools.sh`)    |
| DXVK            | 2.7.1 (installed via winetricks)           | 2.7.1 (prefix-wide; overridden for Lightroom)    |
| Wine Gecko      | 2.47.4 (both x86 and x86_64)               | 2.47.4 (both, per-bitness registry keys)         |
| WebView2        | 148.0.3967.70                              | 148.0.3967.70                                    |
| Adobe CC        | 6.9.1.1 (ACCCx6_9_1_1.zip, April 2026)     | 6.10.0.252.3 (`ACCCx6_10_0_252_3.zip`, Win10 build) |
| Lightroom CC    | 9.3.1                                      | 9.5 (installed from the CC apps panel)           |
| GPU             | NVIDIA, Vulkan working                     | AMD Radeon 890M Graphics (RADV GFX1150)          |

So it works on both NVIDIA and AMD; Intel is untested but DXVK supports all
three.

---

## 1. Prereqs

Install the packages your distro needs. Pick the section that matches:

### Ubuntu / Pop!_OS / Debian

```bash
sudo dpkg --add-architecture i386
sudo apt update
sudo apt install -y \
  curl wget unzip git xz-utils ca-certificates \
  build-essential pkg-config \
  mingw-w64 \
  winbind cabextract \
  mesa-vulkan-drivers libvulkan1 vulkan-tools \
  wmctrl imagemagick
```

Wine 11.8 staging itself comes from the WineHQ repo (next section).

### Fedora

```bash
sudo dnf install -y \
  curl wget unzip git xz \
  @development-tools \
  mingw64-gcc mingw32-gcc \
  samba-winbind cabextract \
  mesa-vulkan-drivers vulkan-tools \
  wmctrl ImageMagick
```

### Arch / Manjaro

```bash
sudo pacman -S --needed \
  curl wget unzip git \
  base-devel \
  mingw-w64-gcc \
  samba cabextract \
  vulkan-icd-loader vulkan-tools \
  wmctrl imagemagick
```

Arch's `wine-staging` package is fine if it's at 11.8 or newer; on Ubuntu
and Fedora you almost certainly need the WineHQ repo.

You also need `winetricks` ≥ 20240105 — your distro's package manager
usually has it, but if it doesn't, fetch the latest:

```bash
curl -L https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks \
  -o ~/.local/bin/winetricks
chmod +x ~/.local/bin/winetricks
```

---

## 2. Install Wine 11.8 Staging

**Root-free alternative (what this fork actually uses):**
`pixi run fetch-tools` downloads the relocatable
`wine-11.8-staging-amd64-wow64` build from
[Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds) into
`tools/wine/`, drops `winetricks` into `tools/bin/`, and applies this repo's
binary wine patches (section 6.6). Because it is a **WOW64** build it runs
32-bit Windows code through 64-bit host libraries, so the
`dpkg --add-architecture i386` step in section 1 is not needed either.
`scripts/pixi-activate.sh` then points `wine`, `wineserver`, `wineboot`,
`winepath`, `WINEPREFIX` and `DXVK_CONFIG_FILE` at the repo-local copies.
Skip the rest of this section if you go that route.

Otherwise, follow WineHQ's per-distro instructions:
<https://wiki.winehq.org/Download>

The packages you want are `winehq-staging` (Ubuntu/Debian) or
`wine-staging`/`wine-staging-common` (Fedora), version **11.8 or newer**.

Verify:

```bash
wine --version
# expected: wine-11.8 (Staging)   (or higher)
```

If you have a system `wine` already and want this install to be isolated,
WineHQ also publishes a portable tarball you can extract to e.g.
`/opt/wine-staging/` and reference by absolute path (`/opt/wine-staging/bin/wine`).
The rest of this guide just says `wine`; substitute as needed.

---

## 3. Set up the wine prefix

A wine *prefix* is a self-contained C: drive plus registry — it's where
all Windows binaries live. We keep ours separate from `~/.wine` so
breaking it can't break other wine apps you have.

Clone this repo somewhere, then run the setup script:

```bash
git clone https://github.com/daenny/lightroom-cc-on-linux.git
cd lightroom-cc-on-linux
pixi run setup          # or: ./scripts/setup.sh, if you installed wine yourself
```

(`pixi run setup` runs `fetch-tools` first, so the repo-local wine exists
before the prefix is built. Plain `./scripts/setup.sh` expects `wine`,
`winetricks` and `winepath` to already be on your `PATH`.)

That script (see `scripts/setup.sh`) does the following, idempotently:

1. Creates `wineprefix/` (WINEARCH=win64, WINDOWSVERSION=win10), then
   re-applies the `wow64.dll` patch to the prefix copy (`patch-wine.sh` —
   `wineboot` clones an unpatched copy in, see section 6.6).
2. Runs `winetricks` to install: `corefonts vcrun2019 ucrtbase2019 msxml6
   gdiplus dotnet48 atmlib fontsmooth=rgb dxvk`, then **re-asserts `win10`**
   and checks `CurrentBuild` ≥ 19045 — `dotnet48` pulls in `dotnet40`,
   which leaves the prefix reporting Windows 7 SP1, and Adobe's installer
   then refuses to run at all ("unsupported OS"). See FIXES.md section 3.
3. Downloads Wine Gecko 2.47.4 (both x86_64 and x86 MSIs) and installs
   them, then writes **per-bitness** `GeckoPath` registry values
   (`HKLM\Software\Wine\MSHTML\2.47.4` → `system32`,
   `HKLM\Software\Wow6432Node\Wine\MSHTML\2.47.4` → `syswow64`).
   Pointing both at one path leaves 64-bit MSHTML loading the 32-bit
   `xul.dll` and CC's web views come up blank — FIXES.md section 4.
4. Writes `wineprefix/dxvk.conf` with the magic
   `dxgi.enableDummyCompositionSwapchain = True` option.
5. Applies `wineprefix/adobe-fixes.reg` — the NLA "active probing"
   registry keys that make CC report itself as online.
6. Copies the prebuilt stub DLLs (`NDFAPI.DLL`, `wkscli.dll`,
   `ext-ms-win-uiacore-l1-1-2.dll`) into `system32/`.

It takes about 30 minutes the first time, mostly waiting for
`dotnet48` and font downloads. Re-running it is fine — every step
detects "already done" and skips.

If you'd rather do each step by hand, the script is short and
commented. Read it.

### If you have Citrix Workspace installed: opt out of LD preload

If `/etc/ld.so.preload` exists and includes a Citrix or any
`libAppProtection.so`-style library, wine will spam thousands of
"`could not inject 32-bit lib into 64-bit process`" lines during
startup. They're cosmetic — wine works around them — but they bloat
logs and slow startup.

Check:

```bash
cat /etc/ld.so.preload 2>/dev/null
```

If you see entries, you have three choices:

- Live with the spam. (Easiest. Wine recovers.)
- Comment out the line for your wine session only by editing
  `/etc/ld.so.preload` temporarily.
- Use `firejail` or `unshare` to launch wine in a mount namespace
  where `/etc/ld.so.preload` is bind-mounted to `/dev/null`. Out of
  scope for this guide.

**Note:** `LD_PRELOAD=` on the command line **does not** help here —
`/etc/ld.so.preload` is system-wide and unaffected by env vars.
Don't waste time trying.

---

## 4. Download the Creative Cloud offline installer

You have to fetch this yourself — we can't redistribute it.

**Recommended: Adobe's direct-download links page** (no sign-in needed for
the download itself):

1. Open Adobe's
   [direct links page](https://helpx.adobe.com/download-install/apps/download-install-apps/creative-cloud-apps/download-creative-cloud-desktop-app-using-direct-links.html).
2. Pick the **latest Windows 10** package. The page lists Windows 11 and
   Windows 10 builds separately; our prefix reports Windows 10 22H2
   (build 19045), so the Windows 10 build is the matching one.
3. You get a ZIP named like `ACCCx6_10_0_252_3.zip` (~330 MB — the digits
   are the version). Verified with exactly that build; newer is fine, do
   not go older than 6.9.1.x.
4. Move it into the repo's `installers/` directory:

```bash
mv ~/Downloads/ACCCx*.zip installers/
```

**Alternative:** sign in at
<https://creativecloud.adobe.com/apps/download/creative-cloud> and click
**Download Creative Cloud for Windows**. That gives you the same kind of
offline `ACCCx*.zip` archive and works too — it's just gated behind a login.

**Do NOT** use the 800 KB `CreativeCloudSet-Up.exe` mini-bootstrap that
Adobe used to ship — it dates from 2018, its CDN endpoints are stale,
and it dies with "**error code 72** — there seems to be a problem with
the downloaded files". The offline ZIP works; the mini-bootstrap doesn't.

We also need Microsoft Edge WebView2, which we'll grab automatically:

```bash
mkdir -p installers
curl -L -o installers/MicrosoftEdgeWebview2Setup.exe \
  https://go.microsoft.com/fwlink/p/?LinkId=2124703
```

---

## 5. Install the CC desktop app

```bash
pixi run install-cc        # == ./scripts/install-cc.sh
```

What the script does (see source for exact env vars):

1. Unzips `installers/ACCCx*.zip` into `installers/ACCCx*/`.
2. Runs WebView2's silent installer into the prefix.
3. Launches `Set-up.exe` with:
   ```
   WINEPREFIX=$PWD/wineprefix
   WINEARCH=win64
   DISPLAY=:0                  (or whatever you're on)
   DXVK_CONFIG_FILE=$PWD/wineprefix/dxvk.conf
   WINEDEBUG=-all,err+all,fixme-all
   ```
4. Waits for it to finish (a CC window will pop up).
5. Disables the `AdobeGrowthSDK.dll` / `growthsdk.node` copies CC ships
   (section 6.1) and patches the GrowthSDK JS loader (section 6.7), both of
   which have to happen after the installer has put the files on disk.

You'll see the **Creative Cloud sign-in screen** with the Adobe logo
and the email/password fields. Sign in with your Adobe account. The CC
desktop UI then fetches your apps catalog.

> If the CC window comes up **blank white**, your DXVK config isn't being
> picked up. Verify `wineprefix/dxvk.conf` exists and contains
> `dxgi.enableDummyCompositionSwapchain = True`, and that
> `DXVK_CONFIG_FILE` points at it when you launch.

> If CC signs in and then shows a "Sorry, an error occurred" dialog,
> you forgot to disable `AdobeGrowthSDK.dll`. See section 6 below — the
> setup script handles the bundled-with-CC copy automatically, but if
> you skipped that step it'll bite you here.

---

## 6. Apply the fixes (most are already done; one is post-install)

`scripts/setup.sh` applies most of the fixes up front, but two **have to
wait until CC is installed** because the relevant files don't exist
until the CC installer puts them there.

Sections 6.1–6.5 are the original upstream fixes. Sections 6.6–6.8 were
added in this fork: the wine binary patch that makes the CC apps panel able
to install anything at all (6.6), the GrowthSDK loader patch that keeps the
panel rendering (6.7), and the per-app d3d choice that gets Lightroom's GPU
acceleration back (6.8). `FIXES.md` covers the same ground in dependency
order with the exact log lines to look for.

### 6.1 Disable AdobeGrowthSDK (CC's copy + Lightroom's copy)

**What it is:** Adobe's in-house A/B-testing / experimentation framework.
Two copies on disk: one shipped with CC desktop, one shipped with each
CC app (including Lightroom). Both copies call
`kernel32.SetThreadpoolTimerEx` — a Windows 8+ API that wine 11.8 does
not implement. When CC's `node.exe` or LR loads either DLL, wine aborts
the process with `wine: Call from ... to unimplemented function
KERNEL32.dll.SetThreadpoolTimerEx`.

**The fix:** rename both copies so they don't load. CC and LR both have
fallback code paths that work fine without the SDK.

```bash
cd wineprefix/drive_c

# Copy 1: bundled with CC desktop
for f in \
  "Program Files/Common Files/Adobe/Adobe Desktop Common/GrowthSDK/AdobeGrowthSDK.dll" \
  "Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/growthsdk/public/binaries/win.x64/Release/AdobeGrowthSDK.dll" \
  "Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/growthsdk/public/binaries/win.x64/Release/growthsdk.node"; do
  [ -f "$f" ] && mv "$f" "$f.disabled"
done

# Copy 2: bundled with Lightroom CC (only after LR install — see section 7)
[ -f "Program Files/Adobe/Adobe Lightroom CC/AdobeGrowthSDK.dll" ] \
  && mv "Program Files/Adobe/Adobe Lightroom CC/AdobeGrowthSDK.dll" \
        "Program Files/Adobe/Adobe Lightroom CC/AdobeGrowthSDK.dll.disabled"
```

Rollback: rename them back without the `.disabled` suffix.

### 6.2 Lowercase symlinks for Adobe-bundled DLLs

**What's wrong:** Lightroom's `lightroom.exe` import table lists DLLs in
lowercase (e.g. `agkernel.dll`, `crclient.dll`, `vulcanmessage5.dll`),
but Adobe ships the files in MixedCase (`AgKernel.dll`, `CRClient.dll`,
`VulcanMessage5.dll`). On real Windows that doesn't matter because the
PE loader is case-insensitive. Wine on Linux is case-sensitive on disk,
so the imports fail with `module:import_dll ... not found` even though
the files are right there.

**The fix:** create lowercase symlinks alongside every Adobe DLL/EXE.

```bash
cd "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC"
for f in *.dll *.exe; do
  lower=$(echo "$f" | tr '[:upper:]' '[:lower:]')
  [ "$f" != "$lower" ] && [ ! -e "$lower" ] && ln -s "$f" "$lower"
done
```

`scripts/install-lightroom.sh` does this for you after the LR install
completes. If you install other CC apps later (Photoshop, etc), re-run
the loop on each app's directory.

### 6.3 Stub DLLs (from `scripts/setup.sh`)

Three small DLLs are needed because wine 11.8 doesn't ship them and
Lightroom static-imports symbols from them:

| Stub                              | Why                                          |
|-----------------------------------|----------------------------------------------|
| `NDFAPI.DLL`                      | Network Diagnostics framework — LR static-imports it, only really used by the "diagnose connection" wizard. All entry points return E_NOTIMPL. |
| `wkscli.dll`                      | LR imports `NetWkstaGetInfo` / `NetWkstaUserGetInfo` from here. Wine has the real implementations in `netapi32.dll`. Stub forwards to netapi32 at runtime. |
| `ext-ms-win-uiacore-l1-1-2.dll`  | API-set DLL containing `UiaDisconnectAllProviders` — wine's `uiautomationcore` doesn't export it. Stub returns S_OK. |

Source in `stubs/sources/`. You can either:

- **Use the prebuilt PE32+ binaries** from `stubs/binaries/` (after
  running `scripts/build-stubs.sh` once, or after downloading a release
  tarball that includes them).
- **Rebuild from source** with `scripts/build-stubs.sh` (needs
  `mingw-w64`).

The setup script copies them into both `system32/` and the Lightroom
install dir.

### 6.4 Patched `d2d1.dll` (the one fix that actually matters for LR)

**What's wrong:** When Lightroom CC opens its main window it asks Direct2D
to give it a rendering context that supports the
`CLSID_D2D1ColorManagement` builtin effect (Microsoft GUID
`{1a28524c-fdd6-4aa4-ae8f-837eb8267b37}`). Wine 11.8's
`d2d1.dll` ships 17 of D2D's 65 builtin effects, and
`ColorManagement` isn't one of them. LR's startup probe sees
`D2DERR_UNSUPPORTED_VERSION` (0x88990028) and shows:

> Error initializing Lightroom
> CreateD2DDeviceResources failed. HResult: 0x88990028

We scanned every LR binary for D2D builtin-effect CLSIDs (see
[`docs/d2d-effects-scan.txt`](docs/d2d-effects-scan.txt)). Result:
Lightroom only references **two** builtin effects statically —
`ColorManagement` (missing in wine) and `Shadow` (already in wine).
Everything else LR does to images goes through CameraRaw's own
GPU pipeline (DirectX / CUDA / DirectML), not through D2D effects.

So one missing effect registration is the only thing in the way.

**The fix:** drop in a patched `d2d1.dll` that registers
`CLSID_D2D1ColorManagement` as a no-op effect. Two options:

#### Option A — Use our prebuilt binary

`stubs/binaries/d2d1-patched.dll` in this repo (md5:
`1026d52751062eba7885145746120f98`). Install with:

```bash
cp stubs/binaries/d2d1-patched.dll wineprefix/drive_c/windows/system32/d2d1.dll
WINEDLLOVERRIDES="d2d1=n" wine reg ADD \
  "HKCU\Software\Wine\DllOverrides" /v d2d1 /d "native" /f
```

The override forces wine to load our patched DLL instead of falling back
to the built-in.

#### Option B — Build from wine source

If you don't trust our binary or your distro packages a newer wine:

```bash
git clone https://gitlab.winehq.org/wine/wine.git /tmp/wine-source
cd /tmp/wine-source
git checkout wine-11.8
# Apply the d2d1 ColorManagement effect patch <!-- TODO: not yet
# included in the repo; for now, diff our prebuilt against upstream
# wine 11.8's dlls/d2d1 to see the EFFECT_REG entry that needs adding -->

./configure --enable-win64 --disable-tests
make -j$(nproc) dlls/d2d1
cp dlls/d2d1/d2d1.dll /path/to/wineprefix/drive_c/windows/system32/d2d1.dll
```

The patch adds one `EFFECT_REG()` entry for the ColorManagement CLSID,
pointing at a passthrough effect (just copies input to output).
Lightroom never actually invokes the effect at edit time — it only
needs the registration to satisfy its startup probe.

### 6.5 Patched `mfplat.dll` (Remove/Heal tool fix)

**What's wrong:** When Lightroom's Remove/Heal tool initializes, it
instantiates a video decoder factory through `winegstreamer`. That
factory delay-loads several functions from `mfplat.dll`, including
`MFCreateSampleCopierMFT`. Wine 11.8's `mfplat.dll` does not export
`MFCreateSampleCopierMFT` — that symbol lives in `mf.dll` upstream.
The delay-load hook hits a missing import and the process aborts mid
brush-stroke, with a stack trace like:

```
0x... winegstreamer.dll  <video decoder factory init>
0x... mfplat.dll          __wine_delay_load_mfplat
0x... ntdll.dll           DelayLoadFailureHook
0x... ntdll.dll           RtlRaiseStatus  (STATUS_DLL_NOT_FOUND)
```

LR then dies before the brush mask is committed and you lose the
session. (Before this fix, hovering the Remove icon was fine, but
*using* the tool reliably crashed the process.)

**The fix:** add `MFCreateSampleCopierMFT` to `mfplat.dll` as a
**forwarder export** that redirects calls to `mf.MFCreateSampleCopierMFT`.
The wine `mf.dll` does export the real implementation, so the forwarder
resolves cleanly at delay-load time.

Our prebuilt `stubs/binaries/mfplat-patched.dll`
(md5 `f1602b59b7fa011bba78b38c5192b022`) is a binary patch of wine
11.8's `mfplat.dll`: 184 exports, identical to upstream except for
the one added forwarder and a zeroed wine-builtin signature at file
offset 0x40 (so wine treats the override as native instead of falling
back to its own builtin copy).

#### Option A — Use our prebuilt binary

```bash
cp stubs/binaries/mfplat-patched.dll \
   wineprefix/drive_c/windows/system32/mfplat.dll
WINEDLLOVERRIDES="mfplat=n" wine reg ADD \
  "HKCU\Software\Wine\DllOverrides" /v mfplat /d "native" /f
```

#### Option B — Build from wine source

Same recipe as section 6.4: clone wine, check out 11.8, add a one-line
`MFCreateSampleCopierMFT` forwarder to `dlls/mfplat/mfplat.spec`
(`@ stdcall MFCreateSampleCopierMFT(ptr) mf.MFCreateSampleCopierMFT`),
rebuild `dlls/mfplat`, copy the resulting `mfplat.dll` into the
prefix's `system32/`.

#### Option C — Patch your existing mfplat with `scripts/patch_mfplat.py`

If you'd rather start from a different baseline `mfplat.dll`
(Proton's, your distro's wine, a newer wine build, etc.), the script
`scripts/patch_mfplat.py` performs the same binary patch we used to
build the prebuilt:

```bash
# Requires python3 + pefile (pip install pefile)
scripts/patch_mfplat.py /path/to/source/mfplat.dll /path/to/output/mfplat.dll
```

The script reads the input PE, copies every original export, appends a
new PE section containing a fresh export directory with all originals
plus a forwarder entry `MFCreateSampleCopierMFT -> mf.MFCreateSampleCopierMFT`,
rewrites `DataDirectory[0]` to point at the new directory, and zeroes
the wine-builtin signature at file offset 0x40. Output DLL is a drop-in
replacement.

#### **Critical: also replace Adobe's bundled `mfplat.dll`**

Adobe ships its own stripped-down `mfplat.dll` inside the Lightroom
install directory:

```
wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat.dll
```

(433 KB, dated 2016-06-14, only 156 exports, md5
`2188de5fa5c741fb2b81eb9f37d26ba7`). The Windows DLL search order looks
in the application directory **before** `system32/`, so this bundled
copy preempts your patched system32 mfplat every time. Patching only
`system32/mfplat.dll` has zero effect on LR — earlier drafts of this
guide missed this, which is why the Remove tool stayed broken even
with the `system32/` patch in place.

You **must** replace the bundled copy too:

```bash
# Back up Adobe's bundled mfplat first (in case you want to roll back)
cp "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat.dll" \
   "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat-ADOBE-ORIGINAL.dll"

# Then drop the patched copy on top
cp stubs/binaries/mfplat-patched.dll \
   "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat.dll"
```

Verify both copies match:

```bash
md5sum wineprefix/drive_c/windows/system32/mfplat.dll \
       "wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/mfplat.dll"
# Both lines should read f1602b59b7fa011bba78b38c5192b022
```

This is a general lesson for Adobe-on-wine work: **whenever a wine
fix doesn't seem to take effect, check the application directory
for an app-bundled copy of the same DLL**. Adobe ships several
(`mfplat`, `mf`, various media stack pieces) and any of them can
preempt the wine builtin.

`scripts/install-lightroom.sh` performs both the `system32/` install
and the `Program Files/Adobe/Adobe Lightroom CC/` replacement for you.

### 6.6 Patched `wow64.dll` — without this, nothing installs from CC

**What's wrong:** click **Install** on any product in the CC apps panel and
nothing happens. `ACC.log`
(`wineprefix/drive_c/users/$USER/AppData/Local/Temp/CreativeCloud/ACC/ACC.log`,
UTF-16LE — pipe it through `iconv -f UTF-16LE -t UTF-8`) says:

```
In createProcessInUserSession.User Session ID found: 1
In launchProcessInUserSession | Error getting TokenLinkedToken. ErrorCode: (122)
AdobeUpdateService: ...\Adobe Installer.exe failed to launch ... error code = 122
[30s later] Handshake with AAMHelper failed retCode= 1
```

Adobe installs through a **32-bit** elevation broker
(`AdobeUpdateService.exe`), which probes
`GetTokenInformation(tok, TokenLinkedToken, NULL, 0, &len)` for the buffer
size. Disassembling its error handling shows it accepts **exactly two**
outcomes — error `0` or error **24** (`ERROR_BAD_LENGTH`).

Being 32-bit, the call goes through wine's wow64 thunk
(`dlls/wow64/security.c`), which has two bugs: it never checks the incoming
length (so the probe writes through a `NULL` pointer → error 998), and the
obvious length check returns `STATUS_BUFFER_TOO_SMALL` → error **122**, which
Adobe rejects too. Windows returns `STATUS_INFO_LENGTH_MISMATCH` (→ error 24)
for *fixed-size* token classes, and `TokenLinkedToken` is fixed-size.

**The fix:** `scripts/patch-wow64-token.py` rewrites the compiled case to add
the length check and return `STATUS_INFO_LENGTH_MISMATCH`. Driver script:

```bash
pixi run patch-wine        # == scripts/patch-wine.sh
```

**Both copies of `wow64.dll` must be patched**, and this trips everyone up:

| where | patched by |
|---|---|
| `tools/wine/lib/wine/x86_64-windows/wow64.dll` | `scripts/fetch-tools.sh` |
| `wineprefix/drive_c/windows/system32/wow64.dll` | `scripts/setup.sh` |

Wine loads the prefix copy, but `wineboot` clones it out of the lib tree — so
an unpatched lib copy silently reverts the fix on the next prefix update, and
a half-patched state looks exactly like "the fix didn't work". `patch-wine.sh`
is idempotent, keeps `.orig` backups, refuses to touch an unrecognised wine
build, and refuses to rewrite a DLL under a live `wineserver`.

Success signal in `ACC.log`:

```
In launchProcessInUserSession | LinkedToken is elevated. Launch process in ADMIN context
In launchProcessInUserSession. Success in CreateProcess.
handShakeWithAAMHelper Succeeded!
```

Verify with `pixi run doctor`. Rollback: restore the `.orig` backups.

This is a genuine wine bug, not a workaround — the change belongs upstream in
`dlls/wow64/security.c`. Full analysis in FIXES.md section 9 and in the
script's header.

> Also in `scripts/`: `patch-wineserver-elevation.py`. **Do not run it.** It
> encodes a disproven hypothesis from this same investigation (that wine's
> Limited process token was the problem) and would *break* a working install,
> because wine's `create_linked_token` inverts the elevation type. It is kept
> only as documentation of the dead end; its header explains the trap.

### 6.7 Patched GrowthSDK JS loader — the Apps panel needs CCXProcess alive

**What's wrong:** CC signs in, but the Apps tab spins forever or shows an
empty list, while `ACC.log` proves the catalog loaded fine. The tell repeats
every 15 s:

```
VulcanWrapper | Could not get CCXP endpoint, broadcasting!
```

Chain: section 6.1 renames `growthsdk.node` away (its native code calls the
unimplemented `SetThreadpoolTimerEx`) → the SDK's JS loader then **throws at
`require()` time** (`Could not find Growth SDK Node Addon`) → `CCXProcess.exe`
dies on startup → Adobe Desktop Service never gets a CCXP endpoint → the Apps
panel, which renders through CCX, never gets content.

**The fix:** `scripts/patch-growthsdk.py` (run automatically as step 5 of
`install-cc.sh`) rewrites the loader's catch branch to return a no-op stub for
the four methods the SDK JS actually calls (`startup`, `shutdown`,
`registerEventListener`, `dispatch`). `startup` rejects, which lands in
Adobe's own `.catch` — `GrowthSDK > Failure to launch GrowthSDK` in
`CCX Process.log` is **expected and harmless** — and CCXProcess keeps running.

Success signal in `ACC.log`:
`onCcxStartedUp : ccxprocess.Initialized Message received`. Check the process
is alive with `pgrep -f 'libs.node.exe'`, or just `pixi run doctor`.

Re-apply by hand after a CC update:

```bash
python3 scripts/patch-growthsdk.py wineprefix
```

### 6.8 Wine's own d3d11/dxgi for Lightroom (GPU acceleration)

**What's wrong:** Lightroom's Preferences shows "Use Graphics Processor"
greyed out. Camera Raw's log
(`AppData/Roaming/Adobe/CameraRaw/Logs/`) shows it enumerating the adapter and
then finding no usable GPU:

```
Device 0: AMD Radeon 890M Graphics (RADV GFX1150)
GPU system count: 0
GPU Init Status (part 1): I1_Failed
*** GPU Error: Invalid GPU system ***
```

**Why:** Camera Raw drives its GPU pipeline through **D3D12**. Wine's builtin
`d3d12.dll` enumerates its adapter via `dxgi`, and it cannot do that through
**DXVK's** `dxgi` — different implementations, no interoperation. The prefix
installs DXVK globally because Creative Cloud needs
`dxgi.enableDummyCompositionSwapchain`, so Camera Raw's init failed before it
ever created a device.

**The fix:** `scripts/run-lightroom.sh` forces wine's builtin d3d for
Lightroom *only*:

```sh
WINEDLLOVERRIDES="d3d11,dxgi,d3d10core=b"
```

Scoped deliberately — CC still needs DXVK prefix-wide, so this must **not**
become a global override. With it, the same probe reports
`GPU device count: 1` / `GPU4 Hard Status Result (part 2): success`, and the
prefs flip to `gpuSupported = true`.

**Camera Raw caches its verdict.** After changing anything GPU-related, delete

```
wineprefix/drive_c/users/$USER/AppData/Roaming/Adobe/CameraRaw/GPU/Adobe Lightroom/Camera Raw GPU Config.txt
```

or Lightroom keeps the old answer and stays greyed out no matter what you fix
underneath.

**Do not install vkd3d-proton to "improve" this.** It does report Shader
Model 6.2 and native fp16 (which Camera Raw's ML models want), but it makes
Lightroom unusable: with DXVK the app hard-deadlocks on startup (~190 threads
on one critical section), and with wined3d it exits during startup. Verified
on wine 11.8 / vkd3d-proton 3.0.1 — so the AI/ML features stay broken. See
KNOWN_ISSUES.md.

---

## 7. Install Lightroom CC from the CC apps panel

Open the CC desktop app — either re-launch with `./scripts/install-cc.sh`
(it'll detect the install is done and just run the UI), or:

```bash
LD_PRELOAD= \
DXVK_CONFIG_FILE=$PWD/wineprefix/dxvk.conf \
WINEPREFIX=$PWD/wineprefix WINEARCH=win64 \
  wine "C:\\Program Files\\Adobe\\Adobe Creative Cloud\\ACC\\Creative Cloud.exe"
```

1. The CC window opens. You should already be signed in from step 5.
2. Click **Apps** in the top tab bar.
3. Scroll to **Lightroom** (NOT Lightroom Classic — different app).
4. Click **Install**.
5. CC downloads ~1.6 GB and installs to
   `wineprefix/drive_c/Program Files/Adobe/Adobe Lightroom CC/`.

You may see **KANC** (Adobe Notification Client) fail — HTTP error 302 on
download, or error 505 (`AddUWPAppxCommand`) at ~89%, leaving a permanent
"Installation failed / Retry" tile in the Apps panel. **Expected and
harmless** — KANC is a UWP/Appx package, wine cannot install Appx at all, and
nothing depends on it. See KNOWN_ISSUES.md. Lightroom installs fine alongside
it.

If **nothing at all** happens when you click Install, the `wow64.dll` patch
isn't in place on both copies — see section 6.6 and run `pixi run doctor`.

When the install finishes, **don't click "Open" inside CC** (it sometimes
hangs on the post-install handoff). Close CC and use the dedicated
launcher in step 8 instead.

Before running LR for the first time, complete section 6.1's second
half (disable LR's own copy of `AdobeGrowthSDK.dll`) and section 6.2
(lowercase symlinks):

```bash
pixi run install-lightroom     # == ./scripts/install-lightroom.sh
```

That script does those steps and the patched-`mfplat.dll` drop-in
(section 6.5), and nothing else.

---

## 8. Run Lightroom

```bash
pixi run lightroom             # == ./scripts/run-lightroom.sh
```

Use the launcher rather than a bare `wine` invocation: it sets the
`WINEDLLOVERRIDES` from section 6.8, without which Lightroom loses GPU
acceleration. If you do call wine directly, carry that variable over:

```bash
cd /path/to/lightroom-cc-on-linux
LD_PRELOAD= \
DXVK_CONFIG_FILE=$PWD/wineprefix/dxvk.conf \
WINEPREFIX=$PWD/wineprefix WINEARCH=win64 \
  wine "C:\\Program Files\\Adobe\\Adobe Lightroom CC\\lightroom.exe"
```

Expected behaviour:

- Lightroom's loading splash appears.
- A few error lines in stderr about CLSIDs `e26b366d-…` and
  `50ef4544-…` — these are cosmetic, see KNOWN_ISSUES.md.
- The Library / All Photos view appears with your cloud-synced photos.
- Click any photo → **Edit** in the top right → the full Develop panel
  set (Light, Color, Effects, Detail, Optics, Geometry) loads on the
  right. Sliders work. Edits apply in real time.

Make a desktop file if you want it in your launcher:

```ini
[Desktop Entry]
Name=Lightroom CC (Wine)
Exec=/path/to/lightroom-cc-on-linux/scripts/run-lightroom.sh
Icon=/path/to/lightroom-cc-on-linux/screenshots/lightroom-edit-mode.png
Type=Application
Categories=Graphics;Photography;
```

---

## 9. Troubleshooting

Fastest first step: `pixi run doctor`. It checks the host tooling, both
`wow64.dll` copies, the prefix's Windows build, DXVK, the stub DLLs, the
patched d2d1/mfplat copies, whether CCXProcess is alive, and whether your
resolver is blackholing `cc-api-data.adobe.io` — most of the entries below
show up there first.

### Clicking **Install** in the CC apps panel does nothing

The `wow64.dll` `TokenLinkedToken` patch is missing from one or both copies.
`ACC.log` shows `Error getting TokenLinkedToken. ErrorCode: (122)` (or 998).

```bash
tools/wine/bin/wineserver -k       # patching needs wine stopped
pixi run patch-wine
pixi run doctor                    # both copies must report patched
```

See section 6.6.

### Apps panel spins forever / shows no apps

`CCXProcess.exe` is dead — `ACC.log` repeats
`Could not get CCXP endpoint, broadcasting!` every 15 s. Re-apply the
GrowthSDK loader patch (section 6.7):

```bash
python3 scripts/patch-growthsdk.py wineprefix
pgrep -f 'libs.node.exe'          # should print a pid after CC restarts
```

### Apps catalog is empty and `ACC.log` is full of `Error 68`

Your DNS is blackholing `cc-api-data.adobe.io`, which CC treats as a hard
dependency. Common with AdGuard Home / Pi-hole / unbound on the router.

```bash
getent hosts cc-api-data.adobe.io   # 0.0.0.0 or :: means it's blocked
```

Whitelist the domain in the blocker. An `/etc/hosts` pin with the current ELB
IP works in a pinch but rots — the IPs rotate. `sstats.adobe.com`,
`stats.adobe.com` and `*.demdex.net` may stay blocked; those are analytics
only.

### "Unsupported OS" from the Adobe installer

The prefix drifted back to Windows 7 — `dotnet40` (pulled in by `dotnet48`)
does that. Re-assert and check:

```bash
winetricks -q win10
wine reg QUERY 'HKLM\Software\Microsoft\Windows NT\CurrentVersion' /v CurrentBuild
# want 19045 or newer
```

### "Use Graphics Processor" is greyed out in Lightroom's Preferences

Camera Raw's D3D12 init can't enumerate an adapter through DXVK's dxgi.
Launch through `pixi run lightroom` (it sets
`WINEDLLOVERRIDES=d3d11,dxgi,d3d10core=b`), and delete Camera Raw's cached
verdict at
`wineprefix/drive_c/users/$USER/AppData/Roaming/Adobe/CameraRaw/GPU/Adobe Lightroom/Camera Raw GPU Config.txt`
before relaunching. Section 6.8.

### CC's web views (sign-in, Apps tab) render blank, log says "Failed to init Gecko"

The `GeckoPath` registry values are wrong for one bitness. Both of these must
exist and point at *different* directories:

```bash
wine reg QUERY 'HKLM\Software\Wine\MSHTML\2.47.4' /v GeckoPath              # -> system32
wine reg QUERY 'HKLM\Software\Wow6432Node\Wine\MSHTML\2.47.4' /v GeckoPath # -> syswow64
```

Re-run `pixi run setup` (or write them by hand). Query the registry live —
don't read `system.reg`, wineserver buffers writes. Section 3, step 3.

### "CC window opens but is blank white"

DXVK isn't loading the dummy-composition swapchain option. Confirm:

```bash
cat wineprefix/dxvk.conf
# must contain: dxgi.enableDummyCompositionSwapchain = True
echo "DXVK_CONFIG_FILE=$DXVK_CONFIG_FILE"
# must point at the above file when wine is launched
```

If those are right and the window is still blank, look in the wine
stderr for `CreateSwapChainForComposition: Not implemented` — if it's
still there, the option string is being silently rejected (typo? case
matters: `True`, not `true`).

### "Error code 72 / problem with the downloaded files" during CC install

You're using the legacy 2018 `CreativeCloudSet-Up.exe` mini-bootstrap.
Switch to the `ACCCx*.zip` offline package per section 4.

### CC signs in then crashes with "Sorry, an error occurred"

`AdobeGrowthSDK.dll` is still active. Check:

```bash
find wineprefix -name 'AdobeGrowthSDK.dll' -not -name '*.disabled'
```

That should return nothing. If it returns paths, rename each to
`.disabled` (section 6.1).

### CC is stuck on "Initializing Creative Cloud…"

You probably set `CCXProcess.exe=""` / `CCLibrary.exe=""` /
`CoreSync.exe=""` in DllOverrides — that disables the apps catalog
fetch. Remove those overrides:

```bash
wine reg DELETE "HKCU\Software\Wine\DllOverrides" /v CCXProcess.exe /f
wine reg DELETE "HKCU\Software\Wine\DllOverrides" /v CCLibrary.exe /f
wine reg DELETE "HKCU\Software\Wine\DllOverrides" /v CoreSync.exe /f
# and any other Adobe service .exe overrides that have value=""
```

### KANC install fails with HTTP error 302 inside CC

Cosmetic. Lightroom installs anyway. See KNOWN_ISSUES.md.

### Lightroom shows "CreateD2DDeviceResources failed. HResult: 0x88990028"

Wine's d2d1.dll is missing the `ColorManagement` builtin effect. Install
the patched d2d1.dll (section 6.4) and verify the DllOverride is set:

```bash
wine reg QUERY "HKCU\Software\Wine\DllOverrides" /v d2d1
# expected: d2d1   REG_SZ   native
```

### "module:import_dll ... not found" listing an Adobe DLL

Case sensitivity. Re-run section 6.2's symlink loop on the relevant
Adobe directory.

### `wine: Unimplemented function KERNEL32.dll.SetThreadpoolTimerEx`

You missed one of the three AdobeGrowthSDK copies. Run the find command
in the "Sorry, an error occurred" section above.

### LR launches, library shows, but clicking Edit gives a blank panel

The patched `d2d1.dll` is installed but the `ColorManagement` effect
isn't being found. Check the registration path inside the DLL with
`strings stubs/binaries/d2d1-patched.dll | grep -i colormanagement`. If
that returns nothing, you grabbed the wrong build — verify the md5 is
`1026d52751062eba7885145746120f98`.

### Lots of `libAppProtection.so could not be injected` lines

Citrix `/etc/ld.so.preload`. Cosmetic. See section 3 ("If you have
Citrix Workspace installed").

### LR crashes when you use the Remove / Heal tool

`winegstreamer` delay-loads `MFCreateSampleCopierMFT` from `mfplat.dll`
and wine 11.8 doesn't export it. Install the patched `mfplat.dll` per
section 6.5 — and **don't forget to replace the Adobe-bundled copy in
`Program Files/Adobe/Adobe Lightroom CC/mfplat.dll`** as well. Verify
both copies hash to `f1602b59b7fa011bba78b38c5192b022`.

### LR's "What's New" splash dialog renders weirdly or refuses to dismiss

Same mfplat fix as the Remove tool — section 6.5. The tutorial-video
player inside the dialog goes through the same Media Foundation code
path. With the patched mfplat in place (both copies) it draws and
dismisses normally.

### Lightroom's AI features say "ML model not loaded"

Not fixable today: the models are fp16 winml/DirectML models needing Shader
Model 6.2, and wine's `d3d12` reports `SupportsShaderModel_6_2_OrHigher: NO`.
vkd3d-proton supplies the capability but breaks Lightroom outright. Details
and the things that *don't* work around it in KNOWN_ISSUES.md.

### Adobe's log is unreadable / looks like binary

It's UTF-16LE:

```bash
iconv -f UTF-16LE -t UTF-8 \
  "wineprefix/drive_c/users/$USER/AppData/Local/Temp/CreativeCloud/ACC/ACC.log" | less
```
