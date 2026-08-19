# Adobe Lightroom CC now runs on Linux under Wine

> **Note:** this is the original announcement post from the upstream repo
> ([sander110419/lightroom-cc-on-linux](https://github.com/sander110419/lightroom-cc-on-linux)),
> kept here for reference. It describes Lightroom CC 9.3.1 on a system wine
> install; this fork has moved on to 9.5 installed from the Creative Cloud
> apps panel on a root-free pixi setup — see the [README](README.md).

![Lightroom Edit panel running on Wine, Linux](screenshots/lightroom-edit-mode.png)

That's not a mock-up — it's Adobe Lightroom CC 9.3.1 (the *cloud*
desktop app, not Classic), opened on Linux, no virtual machine, no
Windows partition. The right-side panel is live: Light, Color, Effects,
Detail, Optics, Geometry. Slide a slider and the photo on the left
updates in real time. Cloud library syncs, edits go back.

It's running on Wine 11.8 staging plus a small pile of patches I'll
unpack below.

## The bug you'd assume it was

I started this expecting the blocker to be DRM, or licensing, or some
deep DRM/IMS thing that talks to Adobe servers and hates wine. That
turned out to be… completely fine. Sign-in worked first try. Adobe's
entitlement service happily reported `service_status = ACTIVE`, the
apps catalog refreshed, my subscription showed up.

## The bug it actually was

The thing that blew up the entire process tree the first dozen times:
**`AdobeGrowthSDK.dll`**. Which is — and I had to look this up — Adobe's
internal A/B testing framework. *That* DLL calls
`kernel32.SetThreadpoolTimerEx`, a Windows 8+ API that wine 11.8
*still* doesn't implement. The moment any node.exe process inside CC
loaded that DLL, wine aborted the whole tree:

```
wine: Call from 0x... to unimplemented function
      KERNEL32.dll.SetThreadpoolTimerEx, aborting
```

Cascade: node.exe dies → CC Helper dies → CC main UI dies → "Sorry, an
error occurred". For an hour I assumed this was a real CC code path I'd
need to work around. But it's *just the experimentation harness*.
Renaming the DLL to `.disabled` skipped the whole problem. CC came up,
fetched the catalog, let me install Lightroom.

This was bug #3 of about eight. The hit-list, in order discovered:

1. CC was rendering blank-white because DXVK didn't implement
   `IDXGIFactory2::CreateSwapChainForComposition` (WebView2 needs it).
   Fixed by one line in `dxvk.conf`:
   `dxgi.enableDummyCompositionSwapchain = True`.
2. The 2018 `CreativeCloudSet-Up.exe` mini-bootstrap is dead — fixed
   by using Adobe's current offline `ACCCx*.zip` package.
3. `AdobeGrowthSDK.dll` (above).
4. Lightroom static-links `NDFAPI.DLL`, `wkscli.dll`, and an api-set
   DLL `ext-ms-win-uiacore-l1-1-2.dll` that wine doesn't ship. I wrote
   tiny stub DLLs (mingw-w64, < 100 lines each) that satisfy the
   loader.
5. Lightroom's import table lists DLL names in lowercase
   (`agkernel.dll`); Adobe ships the files in MixedCase
   (`AgKernel.dll`). Real Windows doesn't care; wine on Linux is
   case-sensitive on disk. Symlink loop fixed it.
6. `lightroom.exe` shows "CreateD2DDeviceResources failed.
   HResult: 0x88990028" — wine's Direct2D is missing
   `CLSID_D2D1ColorManagement`. Out of 65 D2D builtin effects, wine
   implements 17; LR references exactly two of them statically — and
   yes, one of those two is the missing one.
7. The "What's New" splash dialog crashes wine's `mfplat.dll`. A
   minimal mfplat patch dodges it.
8. The Remove / Heal tool crashed mid-brush every time. Root cause
   took the longest to find: `winegstreamer` delay-loads
   `MFCreateSampleCopierMFT` from `mfplat.dll`, which wine 11.8
   doesn't export (it lives in `mf.dll`). A binary patch adds a
   forwarder entry. **But** — and this was the punchline — the
   patch had to be applied **twice**: once to `system32/mfplat.dll`
   and once to the *Adobe-bundled* `mfplat.dll` shipped inside the
   Lightroom install directory. Windows DLL search order finds the
   app-bundled copy first, so patching only `system32/` had no effect
   on LR. General lesson for anyone debugging Adobe-on-wine: always
   `find Program\ Files/Adobe -name '<dll>'` before assuming a wine
   fix took.

For fix #6 I scanned every Lightroom binary for the canonical 16-byte
on-disk form of each of D2D's 65 builtin effect GUIDs to find out
exactly which ones it uses. The result was surprising — LR only
references 2 builtin effects statically. Its heavy image work (RAW
decode, AI denoise, masking) goes through CameraRaw.dll's own
DirectX/CUDA/DirectML pipeline, not D2D. So I only needed to register
one new effect — a passthrough — and the whole D2D layer stopped
complaining.

## What works

- CC desktop signs in, fetches apps catalog.
- LR installs cleanly from the CC apps panel (~1.6 GB).
- LR Library view shows your cloud-synced photos.
- LR Edit module loads with the full right-side panel set.
- Edits are real-time.
- **The Remove / Heal tool works** — opens, accepts brush input,
  applies removes without crashing. Bit of a saga to land
  (see below); fixed as of 2026-05-16.

![Lightroom Remove tool, working under Wine on Linux](screenshots/lightroom-remove-tool-working.png)

## What doesn't (yet)

A short list:

- KANC prereq inside CC fails with HTTP 302 (cosmetic; LR installs
  anyway).
- Some advanced GPU effects may render wrong if LR invokes a D2D
  builtin dynamically that wine doesn't ship.
- Double-clicking a thumbnail can trigger a DXVK use-after-free in
  the loupe-zoom path. Workaround: single-click + Return/Enter to
  enter loupe view.
- Generative-AI Remove requires Adobe Sensei cloud credits + GPU
  compute; the call no longer crashes but won't actually fill the
  mask without an account-level entitlement.

Honest list of everything I found in `KNOWN_ISSUES.md`.

## The repo

Setup script, install scripts, the three stub DLL sources, the
`dxvk.conf` magic line, the registry tweaks, the d2d1.dll patch
recipe — everything's in one place. Idempotent setup; should take ~30
minutes on a moderately fast box.

<https://github.com/sander110419/lightroom-cc-on-linux>

## How this got built

The entire repo — patches, stubs, scripts, this post, the guide — was
researched, written and verified by **Claude Opus 4.7** (the
`claude-opus-4-7` model via Claude Code, running autonomously). I set
the goal and answered the occasional clarification, but the
multi-hour debugging session was the agent's: it read crash dumps,
diffed export tables across three different `mfplat.dll`s, wrote a
Python script to binary-patch the PE export directory of one of them,
then **screenshotted the running Lightroom**, found UI elements by
pixel detection (Pillow on the screenshot), drove `xdotool` to click
them, and decided whether each step worked by polling the Adobe
crash-log directory after each click. When the first patch silently
had no effect, the agent diagnosed that Adobe ships its own
`mfplat.dll` in the Lightroom install directory that wins the
Windows DLL search order — and fixed that too. All of the bit-for-bit
binaries in the repo are the ones that survived its verification loop.

It's the kind of multi-day grindy debugging that humans usually give
up on after a few sessions. An agent that doesn't get tired and can
take 18 different paths through the same binary in one afternoon
turns out to be quite good at it.

Tested on Pop!_OS 22.04, kernel 6.18, NVIDIA + Vulkan, wine-11.8
staging, Lightroom CC 9.3.1. Should work fine on AMD/Intel GPUs too
since DXVK is the renderer; haven't personally verified.

*Word count: ~620.*
