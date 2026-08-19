#!/usr/bin/env python3
"""DEAD END — DO NOT APPLY. Kept only to document a disproven hypothesis.

*** APPLYING THIS SCRIPT WILL BREAK A WORKING INSTALL. ***

It was written while chasing "Error getting TokenLinkedToken. ErrorCode:
(122)", on the theory that Adobe only queried the linked token because
wine's session token reports Limited elevation. That theory was wrong. The
122 came from a bug in wine's wow64 thunk; the real fix is
scripts/patch-wow64-token.py (see FIXES.md section 9).

Worse, this patch now works *against* the fix. wineserver's
create_linked_token inverts the elevation type:

    Limited token -> linked token is Full   (elevated)
    Full token    -> linked token is Limited (NOT elevated)

Adobe requires the *linked* token to be elevated -- the working install logs
"launchProcessInUserSession | LinkedToken is elevated. Launch process in
ADMIN context". Wine's default Limited process token is exactly what
produces that. Flipping the default to Full inverts the linked token and
sends Adobe down the non-admin branch.

Original description follows.

Make wine's default process token report Full elevation instead of Limited.

Wine's server (server/process.c) creates the first process's primary token as

    token_create_admin( TRUE, -1, TokenElevationTypeLimited, default_session_id )

and every child duplicates its parent's token, so *every* process in the prefix
runs with a Limited (split) token: TokenElevationType == TokenElevationTypeLimited
and TokenIsElevated == 0.

Adobe's install broker (AdobeUpdateService.createProcessInUserSession) branches
on that: because the session token is Limited, it tries to fetch the *linked*
elevated token via GetTokenInformation(TokenLinkedToken) before launching
Adobe Installer.exe. Under wine that call goes through a buggy wow64 thunk and
fails, so the installer never launches ("Adobe Installer.exe failed to launch",
"Handshake with AAMHelper failed") and nothing installs. (See
scripts/patch-wow64-token.py for the thunk crash itself.)

If the token instead reports Full elevation, Adobe skips the linked-token step
and launches the installer with the token directly -- and wine still elevates
Adobe Installer.exe on its own because that binary's manifest already requests
requireAdministrator. So flipping the default token to Full removes the whole
fragile broker dance.

This is also just closer to how wine historically behaved (every process an
elevated admin); in a single-user Adobe prefix that is exactly what we want,
equivalent to always choosing "Run as administrator".

The patch flips the one immediate that sets the elevation argument for the
initial-process token from 3 (Limited) to 2 (Full):

    mov $0x1,%ecx        b9 01 00 00 00     ; session_id
    mov $0x3,%edx        ba 03 00 00 00     ; elevation = Limited  -> Full (02)
    mov $0xffffffff,%esi be ff ff ff ff     ; impersonation = -1

The two other token_create_admin call sites (grant_process_admin_token, which
passes Default, and create_linked_token, which passes Full) have different
surrounding bytes and are left untouched.

Idempotent; verifies a unique match; keeps a .orig backup.
"""
import sys
import shutil
from pathlib import Path

#                    mov $1,%ecx    | mov $3,%edx    | mov $-1,%esi
ORIG    = bytes.fromhex("b901000000" "ba03000000" "beffffffff")
PATCHED = bytes.fromhex("b901000000" "ba02000000" "beffffffff")


def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <path-to-wineserver>", file=sys.stderr)
        return 2
    ws = Path(sys.argv[1])
    if ws.is_symlink():
        ws = ws.resolve()
    if not ws.is_file():
        print(f"    SKIP: {ws} not found")
        return 0
    data = ws.read_bytes()
    if PATCHED in data:
        print("    already patched, nothing to do")
        return 0
    n = data.count(ORIG)
    if n != 1:
        print(f"    ERROR: expected exactly 1 match of the initial-process token "
              f"setup, found {n}. wine build differs; not patching.",
              file=sys.stderr)
        return 1
    backup = ws.with_name(ws.name + ".orig")
    if not backup.exists():
        shutil.copy2(ws, backup)
    ws.write_bytes(data.replace(ORIG, PATCHED))
    print(f"    patched: {ws}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
