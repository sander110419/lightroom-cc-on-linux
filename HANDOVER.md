# Handover — Lightroom CC via the Creative Cloud panel under wine

Date: 2026-08-18. **Goal achieved.** Lightroom CC 9.5 installs from the
Creative Cloud apps panel and runs, on a pixi-managed, fully user-space
install (no sudo, nothing outside the repo directory).

## State

- Creative Cloud desktop app: launches, signs in, apps panel renders,
  catalog loads.
- **Install from the CC panel works.** This was the last blocker; see below.
- Lightroom CC 9.5 installed (3.4 GB) and launching: cloud library syncs,
  albums, filmstrip, Edit panels and Assisted Culling all render.

Everything needed is scripted in this repo and survives a reboot or a fresh
clone. `pixi run doctor` verifies the whole chain.

## The blocker that was solved: wow64 TokenLinkedToken

Clicking Install did nothing, and `ACC.log` showed Adobe's 32-bit elevation
broker failing:

```
In launchProcessInUserSession | Error getting TokenLinkedToken. ErrorCode: (122)
```

Root cause: a genuine wine bug in the wow64 thunk for
`GetTokenInformation(TokenLinkedToken)`. Adobe does a `NULL,0` size probe and
accepts **only** error 0 or error 24 (`ERROR_BAD_LENGTH`); wine's thunk
faulted on the NULL write (error 998), and the obvious length-check fix
returns `STATUS_BUFFER_TOO_SMALL` (error 122), which Adobe also rejects.
Windows returns `STATUS_INFO_LENGTH_MISMATCH` → error 24 for *fixed-size*
token classes. Full analysis in **FIXES.md section 9** and in the header of
`scripts/patch-wow64-token.py`.

Success signal in `ACC.log`:

```
In launchProcessInUserSession | LinkedToken is elevated. Launch process in ADMIN context
In launchProcessInUserSession. Success in CreateProcess.
handShakeWithAAMHelper Succeeded!
```

### How the fix is kept applied

`wow64.dll` exists in **two** places and both must be patched — wine loads
the prefix copy, but `wineboot` clones it out of the lib tree, so an
unpatched lib copy silently reverts the fix on the next prefix update.

| where | patched by |
|---|---|
| `tools/wine/lib/wine/x86_64-windows/wow64.dll` | `scripts/fetch-tools.sh` |
| `wineprefix/drive_c/windows/system32/wow64.dll` | `scripts/setup.sh` |

Both call `scripts/patch-wine.sh`, which is idempotent, keeps `.orig`
backups, restores automatically if it finds a stale patch variant from an
earlier debugging attempt, and refuses to touch an unrecognised wine build.
Re-apply manually with `pixi run patch-wine`; verify with `pixi run doctor`.

## Open items

### 1. DNS: an `/etc/hosts` pin is load-bearing and will break  [host]

On this machine the network's AdGuard still blackholes
`cc-api-data.adobe.io` (upstream DNS returns `0.0.0.0`), and the only reason
CC works is a hard-coded line in `/etc/hosts`:

```
<some-elb-ip> cc-api-data.adobe.io
```

Any such IP goes stale — the endpoint is a rotating load balancer — so this
*will* stop working. **Real fix: whitelist `cc-api-data.adobe.io` in the DNS
blocker, then delete the `/etc/hosts` line.** Without a working resolve, CC
logs Error 68 and shows a permanently empty apps catalog with no useful
message in the UI.
`pixi run doctor` now detects and reports this exact situation.

### 2. Adobe Notification Client (KANC) fails with error 505  [wontfix]

CC shows a permanent "Installation failed / Retry" tile, and the CC UI
reports it as a Creative Cloud error. KANC ships as a **UWP/Appx** package
and wine cannot install Appx at all. Harmless — KANC only drives
notification toasts, it is `isHidden: true` in the catalog, and nothing
depends on it. Documented in KNOWN_ISSUES.md.

### 3. Cosmetic / previously known

Invisible mouse cursor over CC's CEF windows under `winex11.drv`, and the
`PackageFullNameFromId` crash popup — both pre-existing, see FIXES.md 7–8.

## Debugging lessons worth keeping

- **A wow64 bug needs a 32-bit reproducer.** The previous session's token
  test programs were built with the only mingw in the pixi env
  (`x86_64-w64-mingw32-gcc`), so they were 64-bit, never went through the
  wow64 thunk, and "passed" while the 32-bit broker kept failing.
- **Read the caller's error handling, not just the error.** The 122 was not
  a wrong value in the abstract — it was a value Adobe's `cmp eax,0x18`
  specifically rejected. Disassembling the probe took minutes and answered
  what days of patch-variant guessing could not.
- **Patch both wow64 copies.** Half-patched states produce results that look
  like the fix "didn't help" and send you down the wrong path.
- Adobe's main log is UTF-16LE: `iconv -f UTF-16LE -t UTF-8`.

## Useful commands

```bash
pixi run doctor            # full health check, including the wow64 patch + DNS
pixi run patch-wine        # re-apply the wow64 fix (stop wineserver first)
pixi run cc                # Creative Cloud desktop
pixi run lightroom         # Lightroom CC
pixi run install-lightroom # post-install DLL fixups (after installing LR)
```

Main Adobe log:
`wineprefix/drive_c/users/$USER/AppData/Local/Temp/CreativeCloud/ACC/ACC.log`

Note: `Creative Cloud.exe` is a launcher — it hands off to Adobe Desktop
Service and exits, leaving the UI window unmapped. Run `pixi run cc` again to
bring the window back; the background services keep running either way.
