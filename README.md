# Adobe Lightroom CC on Linux via Wine

**Status:** ✅ Working as of 2026-08-18, Wine 11.8 staging, Creative Cloud
6.10.0.252.3, Lightroom CC 9.5 — installed **from the Creative Cloud apps
panel**, on a **root-free, pixi-managed** prefix.

> This is [daenny](https://github.com/daenny)'s fork of
> [sander110419/lightroom-cc-on-linux](https://github.com/sander110419/lightroom-cc-on-linux).
> Upstream proved Lightroom CC *runs* under wine. This fork makes the whole
> thing reproducible from a fresh clone with no `sudo` and no system wine:
> everything lives in the clone, and installing apps **from the CC panel**
> works. See [What this fork adds](#what-this-fork-adds).

Installing from the Creative Cloud apps panel required a binary fix to
wine's wow64 `TokenLinkedToken` thunk — without it Adobe's elevation
broker aborts and **nothing** installs. It is applied automatically by
`pixi run fetch-tools` / `pixi run setup`; see [FIXES.md](FIXES.md)
section 9.

This repo documents how to install and run Adobe **Lightroom CC** (the
cloud-syncing photo app, sometimes called "Lightroom Desktop" — NOT Lightroom
Classic) on Linux with Wine.

![Lightroom Edit panel running on Wine](screenshots/lightroom-edit-mode.png)

## What you get

- The full Creative Cloud desktop app working under Wine (sign in, apps
  panel renders, catalog loads, **and Install actually installs**)
- Lightroom CC launching, showing the cloud-synced photo library, and the
  Edit module rendering with all the panels (Light, Color, Effects, Detail,
  Optics, Geometry, …), plus Assisted Culling
- **GPU display acceleration** ("Use Graphics Processor" in Preferences),
  via wine's own d3d11/dxgi for Lightroom while Creative Cloud keeps DXVK
- The **Remove / Heal tool** working — brush, mask, apply (needed an extra
  Media Foundation patch — see `GUIDE.md` section 6.5)
- A single deletable directory: wine, winetricks, the prefix, the download
  cache and the Adobe install all live inside the clone. No root, nothing
  in `/usr`, nothing in `~/.wine`.

## What still doesn't work

See [KNOWN_ISSUES.md](KNOWN_ISSUES.md). Short version: the on-device
**AI/ML features** (subject/sky masking, etc.) fail because wine's `d3d12`
lacks Shader Model 6.2, and vkd3d-proton fixes the capability but breaks the
app; the **Adobe Notification Client (KANC)** can't install because it's a
UWP/Appx package; tutorial videos don't decode; a couple of dialogs are
rough. The core browse → edit → export workflow works.

## Prereqs

- 64-bit Linux distro, kernel 6.x or newer
- [pixi](https://pixi.sh) (`curl -fsSL https://pixi.sh/install.sh | bash`) —
  it brings the mingw cross-compiler, python, curl, cabextract and p7zip
- **No system wine and no root.** `pixi run fetch-tools` downloads a
  relocatable `wine-11.8-staging-amd64-wow64` build from
  [Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds) into
  `tools/`. Being a WOW64 build it runs 32-bit Windows code through 64-bit
  host libs, so no i386 multilib packages — and therefore no
  `dpkg --add-architecture i386` — are needed.
- Distro runtime libraries that wine `dlopen()`s (these *do* come from your
  package manager): Vulkan drivers, `libgnutls`, `libfreetype`, `libX11`,
  `libGL`, `libasound`, `libgstreamer-1.0`. `pixi run fetch-tools` checks
  for them and names any that are missing.
- An NVIDIA, AMD or Intel GPU with Vulkan drivers (upstream tested NVIDIA;
  this fork's run is an AMD Radeon 890M / RADV)
- A valid Adobe Creative Cloud subscription that includes Lightroom CC
- About 15 GB of free disk for the prefix, the installers and the Adobe
  install
- If your network runs AdGuard Home / Pi-hole / unbound: **whitelist
  `cc-api-data.adobe.io`**. CC treats it as a hard dependency — blackholed,
  the apps catalog stays permanently empty with no useful error in the UI.
  See FIXES.md section 5.

## Quick start

```bash
git clone https://github.com/daenny/lightroom-cc-on-linux.git
cd lightroom-cc-on-linux

pixi run setup          # ~30 min: fetches wine, patches it, builds the prefix
```

Then get the Creative Cloud offline installer (Adobe gates it behind a
login, so this step is manual — see below), drop the ZIP into `installers/`,
and:

```bash
pixi run install-cc          # unzip + run Set-up.exe; sign in interactively
#   → then install Lightroom CC from the CC "Apps" panel
pixi run install-lightroom   # post-install DLL fixups (patched mfplat etc.)
pixi run lightroom           # launch Lightroom CC

pixi run doctor              # health check: wine, patches, prefix, DNS, CCX
```

### Getting `ACCCx*.zip` (the Creative Cloud offline installer)

Use Adobe's **direct download links** page:

<https://helpx.adobe.com/download-install/apps/download-install-apps/creative-cloud-apps/download-creative-cloud-desktop-app-using-direct-links.html>

Pick the **latest Windows 10** build (the page lists Windows 11 and Windows
10 packages separately; the wine prefix reports Windows 10 22H2, build
19045, so the Windows 10 package is the matching one). Verified here with
**`ACCCx6_10_0_252_3.zip`** (~330 MB). Then:

```bash
mv ~/Downloads/ACCCx*.zip installers/
```

Signing in to <https://creativecloud.adobe.com/apps/download/creative-cloud>
and clicking "Download Creative Cloud for Windows" gives you the same kind of
archive and also works.

**Do NOT** use the ~800 KB `CreativeCloudSet-Up.exe` mini-bootstrap — its CDN
endpoints are stale and it dies with "error code 72". The offline ZIP works.

## What this fork adds

| Area | Change |
|---|---|
| Install | `pixi.toml` + `scripts/fetch-tools.sh` + `scripts/pixi-activate.sh` — repo-local wine 11.8-staging and winetricks, **no root**, no system wine, no i386 multilib |
| **CC panel installs** | `scripts/patch-wine.sh` + `scripts/patch-wow64-token.py` — fixes wine's wow64 `GetTokenInformation(TokenLinkedToken)` size probe so Adobe's 32-bit elevation broker can launch `Adobe Installer.exe`. Without it clicking Install does nothing (FIXES.md 9) |
| Apps panel | `scripts/patch-growthsdk.py` — keeps `CCXProcess.exe` alive after `growthsdk.node` is disabled, so the Apps panel actually renders instead of spinning forever (FIXES.md 6) |
| Installer OS check | `setup.sh` re-asserts `win10` **after** the winetricks verbs (`dotnet48` → `dotnet40` leaves the prefix at win7, and Adobe then refuses to install) and verifies `CurrentBuild` ≥ 19045 (FIXES.md 3) |
| Gecko | `setup.sh` writes per-bitness `GeckoPath` keys; the old loop wrote one key twice, pointing 64-bit MSHTML at the 32-bit `xul.dll` (FIXES.md 4) |
| GPU | `run-lightroom.sh` forces wine's builtin d3d11/dxgi for Lightroom only — Camera Raw's D3D12 init cannot enumerate an adapter through DXVK's dxgi, which silently greys out "Use Graphics Processor" (FIXES.md 10) |
| Diagnostics | `scripts/doctor.sh` / `pixi run doctor` — verifies the whole chain end to end, including both wow64 copies, the GrowthSDK patch, and the `cc-api-data.adobe.io` DNS trap |
| Docs | [FIXES.md](FIXES.md) (every fix in dependency order), [HANDOVER.md](HANDOVER.md) (current state + open items), new KNOWN_ISSUES entries for CCXProcess, DNS blocking, KANC 505 and the AI/ML models |

## Documentation map

- **[GUIDE.md](GUIDE.md)** — the full manual walkthrough: every fix
  explained, what wine gap it works around, how to roll it back.
- **[FIXES.md](FIXES.md)** — this fork's fixes in dependency order, with the
  log lines that identify each failure and the success signal to look for.
- **[KNOWN_ISSUES.md](KNOWN_ISSUES.md)** — what's still broken, and why.
- **[HANDOVER.md](HANDOVER.md)** — current state, open items, useful commands.
- **[history_methodology.md](history_methodology.md)** — the full
  chronological build history of the upstream work.

## How it works

`GUIDE.md` has the full walkthrough. The non-obvious pieces:

1. **wow64 `TokenLinkedToken` patch** so Adobe's 32-bit elevation broker
   can start the installer. Adobe's size probe accepts only error 0 or
   error 24; wine's thunk faulted on the NULL write (998), and the obvious
   length check returns 122 — which Adobe also rejects. Both copies of
   `wow64.dll` (build tree *and* prefix) must be patched.
2. **DXVK dummy composition swapchain** so WebView2 (Adobe's Electron UI
   shell) can render at all.
3. **Disable `AdobeGrowthSDK.dll` / `growthsdk.node`** — Adobe's A/B
   testing library calls the unimplemented `SetThreadpoolTimerEx` and
   crashes the whole CC process tree — **and then patch the SDK's JS
   loader**, because with the addon gone it throws at `require()` time and
   takes `CCXProcess.exe` (and with it the Apps panel) down anyway.
4. **Patched `d2d1.dll`** that registers the
   `CLSID_D2D1ColorManagement` builtin effect that Lightroom needs.
   Build instructions in `stubs/sources/`.
5. **Patched `mfplat.dll`** with a `MFCreateSampleCopierMFT`
   forwarder so the Remove / Heal tool stops crashing. Note: the
   patched DLL must be dropped into **two** locations — `system32/`
   *and* the Adobe-bundled copy at
   `Program Files/Adobe/Adobe Lightroom CC/mfplat.dll`, because
   Adobe ships its own that preempts wine's.
6. **Tiny stub DLLs** for `NDFAPI.DLL`, `wkscli.dll`, and
   `ext-ms-win-uiacore-l1-1-2.dll` (wine 11.8 doesn't ship them but
   Lightroom static-imports them).
7. **Lowercase symlinks** for the Adobe-bundled DLLs so wine's
   case-sensitive PE loader can find them.
8. **Per-app d3d selection** — DXVK prefix-wide for Creative Cloud,
   wine's own d3d11/dxgi for Lightroom so Camera Raw's D3D12 GPU init
   succeeds.

## How this repo was built

**The upstream repository — the scripts, the stub DLL sources, the
patched DLLs, the docs, the guide — was researched, written, and verified by
[Claude Opus 4.7](https://www.anthropic.com/claude/opus) working
autonomously.** Specifically the model `claude-opus-4-7` via the
Claude Code CLI agent. The human contributor
([sander110419](https://github.com/sander110419))
set the goal ("get Lightroom CC working on Linux, then publish a
reproducible recipe") and answered occasional clarification questions;
Claude did the rest.

**This fork's work — the pixi packaging, the wow64 elevation fix, the
GrowthSDK loader patch, the GPU override, `doctor.sh` and the accompanying
docs — was likewise done by Claude Code sessions**, driven by
[daenny](https://github.com/daenny), who supplied the machine, the Adobe
subscription, and the verification at every step.

The agent's working loop:

1. **Read** crash dumps, Wine logs, Adobe binaries (with `winedump`,
   `objdump`, raw PE parsing in Python). Adobe's main log is UTF-16LE:
   `iconv -f UTF-16LE -t UTF-8`.
2. **Diff** export tables of every relevant `mfplat.dll` in the
   system — wine's builtin, Proton's, Adobe's bundled copy — against
   the imports winegstreamer delay-loads, to pinpoint the single
   missing function (`MFCreateSampleCopierMFT`).
3. **Patch** the binary directly (see `scripts/patch_mfplat.py`):
   appended a new PE section with a fresh export directory containing
   all original exports plus a forwarder to `mf.MFCreateSampleCopierMFT`.
4. **Disassemble the caller, not just the callee.** The wow64 blocker was
   solved by reading Adobe's error handling at VA `0x4155a0`
   (`test eax,eax` / `cmp eax,0x18`) and discovering it accepts exactly two
   status codes — which turned days of patch-variant guessing into a
   minutes-long answer.
5. **Verify in a running Lightroom** by taking screenshots with
   `import` from ImageMagick, locating UI elements algorithmically
   from pixel detection (Pillow), driving the mouse with `xdotool`
   to click the Remove tool, and observing whether the popup appeared
   vs. a crash dump showed up in
   `~/AppData/LocalLow/Adobe/CRLogs/`. When clicks missed by a few
   pixels, the agent re-took the screenshot, re-ran the detector,
   adjusted, and retried — all autonomously.
6. **Discover via failed verification** that the patched `system32/mfplat.dll`
   wasn't being loaded at all because Adobe ships its own `mfplat.dll`
   in the Lightroom install directory and Windows DLL search order
   prefers the app directory. Copied the patched DLL into Adobe's
   install directory, re-launched, clicked through the Remove tool flow,
   confirmed by screenshot that "Remove the way you want" appeared,
   "Try it now" clicked into the brush UI, brush stroke registered,
   "Remove" button applied without crashing.
7. **Document** what worked — including the dead ends. One script,
   `scripts/patch-wineserver-elevation.py`, is kept **deliberately
   unapplied**: it encodes a disproven hypothesis about wine's token
   elevation and would break a working install. Its header explains why.

There is no LLM hand-waving in the binaries themselves: every patched
DLL in `stubs/binaries/` is the actual bit-for-bit copy that the agent
verified works in the Lightroom prefix on disk at publish time. The
md5s in `GUIDE.md` match the bytes in this repo.

📖 **The full chronological build history** of the upstream work — every
step every Claude session took, every dead end, every diff, every
screenshot-driven UI verification — is in
[`history_methodology.md`](history_methodology.md). ~1750 lines, in two parts:
- **Part I** reconstructs the earlier sessions (DXVK setup, the
  SetThreadpoolTimerEx cascade, the D2D effect CLSID scan, the d2d1
  ColorManagement patch, three classes of missing-DLL fixes) from
  the live journal docs, screenshots, and wineprefix forensics. The
  earlier agents are gone, but they left enough records.
- **Part II** is the real-time account of the Remove/Heal tool fix
  and publishing pipeline, written by the agent as it happened.

Read it if you want to see what autonomous multi-day debugging
actually looks like from the inside.

## Credits

- [PhialsBasement](https://github.com/PhialsBasement/wine-adobe-installers)
  — wine fork with patches that fix the CC installer's mshtml/msxml3
  issues. We didn't end up needing the binary, but their work proved
  the installer path was tractable.
- The [Wine project](https://www.winehq.org/) for the d2d1, mfplat
  and mf implementations the patched DLLs are derived from
  (LGPL-2.1+).
- [Kron4ek](https://github.com/Kron4ek/Wine-Builds) for the relocatable
  wine-staging WOW64 builds that make the root-free install possible.
- [Proton GE](https://github.com/GloriousEggroll/proton-ge-custom) for
  the mfplat baseline with the additional MF function bodies that the
  patched copy inherits.
- [sander110419](https://github.com/sander110419) — set the goal,
  reviewed the agent's work, supplied the Adobe subscription, and
  hosts the upstream repo this is forked from.
- [daenny](https://github.com/daenny) — the pixi packaging and the
  CC-panel install work in this fork.
- **Claude** (via [Claude Code](https://claude.com/claude-code)) — did the
  multi-hour debugging, wrote the patches, ran the screenshot-driven
  UI verification, and authored every file in this repo.

## Upstreamable

The `wow64.dll` `TokenLinkedToken` fix is a genuine wine bug, not a
workaround: wine's thunk ignores the buffer length and then returns
`STATUS_BUFFER_TOO_SMALL` where Windows returns
`STATUS_INFO_LENGTH_MISMATCH` for fixed-size token classes. The analysis and
the compiled-case rewrite live in `scripts/patch-wow64-token.py`; the C-level
change belongs in `dlls/wow64/security.c`.

## License

MIT for our scripts and stubs. The patched `d2d1.dll` and
`mfplat.dll` are derivatives of wine and remain LGPL-2.1+ — full wine
sources are at <https://gitlab.winehq.org/wine/wine>. Adobe's
binaries remain Adobe's property; this repo doesn't redistribute
any of them.
