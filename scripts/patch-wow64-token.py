#!/usr/bin/env python3
"""Fix the wine wow64 bug that blocks every Adobe install: the 32-bit
GetTokenInformation(TokenLinkedToken) size-probe returns the wrong status.

WHAT ADOBE DOES
---------------
Adobe installs apps through a 32-bit elevation broker,
`AdobeUpdateService.exe`. Its `launchProcessInUserSession` runs

    WTSQueryUserToken(session, &tok)
    GetTokenInformation(tok, TokenLinkedToken, NULL, 0, &len)   <-- size probe
    buf = malloc(len); GetTokenInformation(tok, TokenLinkedToken, buf, len, &len)
    DuplicateTokenEx(*(HANDLE*)buf, ...)
    CreateProcessAsUserW(...)                                   <-- Adobe Installer.exe

Disassembly of the probe (VA 0x4155a0, verified against CC 6.x):

    push &len ; push 0 ; push 0 ; push 0x13 ; push tok
    call GetTokenInformation
    call GetLastError
    test eax,eax ; je ok          <- error 0 accepted
    cmp  eax,0x18 ; je ok         <- error 24 (ERROR_BAD_LENGTH) accepted
    ...log "Error getting TokenLinkedToken. ErrorCode: (%d)" and give up

So Adobe accepts exactly two outcomes from the probe: success, or
**ERROR_BAD_LENGTH (24)**. Anything else aborts the install.

THE TWO WINE BUGS
-----------------
`dlls/wow64/security.c`, `wow64_NtQueryInformationToken`:

    case TokenLinkedToken:
        status = NtQueryInformationToken( handle, class, &link, sizeof(link), &ret );
        if (!status) *(ULONG *)info = HandleToLong( link.LinkedToken );  /* info==NULL! */
        if (retlen) *retlen = sizeof(ULONG);
        return status;

1. `len` is never checked, so the probe writes through a NULL `info` pointer.
   That faults -> STATUS_ACCESS_VIOLATION -> Win32 error **998**, and Adobe
   logs "ErrorCode: (998)".

2. Adding the obvious length check is not enough. The natural status,
   STATUS_BUFFER_TOO_SMALL, maps to Win32 error **122**
   (ERROR_INSUFFICIENT_BUFFER) -- which Adobe also rejects. Windows returns
   ERROR_BAD_LENGTH for *fixed-size* token classes and only uses
   ERROR_INSUFFICIENT_BUFFER for variable-length ones (documented on the
   GetTokenInformation MSDN page). TokenLinkedToken is fixed-size, so the
   correct status is **STATUS_INFO_LENGTH_MISMATCH (0xC0000004)** -> error 24.

THE PATCH
---------
Rewrites the compiled TokenLinkedToken case to:

    ebp = status
    if status != 0   -> set *retlen = 4, return status          (no write)
    else if len < 4  -> ebp = STATUS_INFO_LENGTH_MISMATCH, set *retlen, return
    else             -> *(ULONG*)info = low32(linked), set *retlen, return 0

The rewrite reuses the case body plus the alignment padding that follows it,
so nothing outside the case moves.

Idempotent, and self-healing: if the file carries a *stale* variant of this
patch from an earlier attempt, it is restored from the .orig backup first.
Refuses to touch a wine build it does not recognise.

Usage: patch-wow64-token.py <wow64.dll> [<wow64.dll> ...]

IMPORTANT: wine loads wow64.dll from the PREFIX
(wineprefix/drive_c/windows/system32/), not only from
tools/wine/lib/wine/x86_64-windows/. BOTH copies must be patched --
scripts/patch-wine.sh does that for you.
"""
import sys
import shutil
from pathlib import Path

# The TokenLinkedToken case tail as emitted by wine 11.8's build:
#   0x11213  mov %eax,%ebp                 89 c5
#   0x11215  test %eax,%eax                85 c0
#   0x11217  jne  +7                       75 07
#   0x11219  mov 0x50(%rsp),%rax           48 8b 44 24 50
#   0x1121e  mov %eax,(%rdi)               89 07          <-- unchecked write
#   0x11220  test %r12d,%r12d              45 85 e4
#   0x11223  je   epilogue                 0f 84 b3 fd ff ff
#   0x11229  movl $0x4,(%r12d)             67 41 c7 04 24 04 00 00 00
#   0x11232  jmp  epilogue                 e9 a5 fd ff ff
#   0x11237  nopw ... (alignment padding)  66 0f 1f 84 00 00 00 00 00
ORIG = bytes.fromhex(
    "89c5"
    "85c0"
    "7507"
    "488b442450"
    "8907"
    "4585e4"
    "0f84b3fdffff"
    "6741c7042404000000"
    "e9a5fdffff"
    "660f1f840000000000"
)

# Same entry (ebp=status) and exit (jmp epilogue) with the len>=4 guard added.
#   0x11213  mov %eax,%ebp                 89 c5
#   0x11215  test %eax,%eax                85 c0
#   0x11217  jne  setret(0x1122c)          75 13
#   0x11219  cmp $0x4,%r13d                41 83 fd 04
#   0x1121d  jb   badlen(0x11227)          72 08
#   0x1121f  mov 0x50(%rsp),%eax           8b 44 24 50
#   0x11223  mov %eax,(%rdi)               89 07
#   0x11225  jmp  setret(0x1122c)          eb 05
#   0x11227  mov $0xC0000004,%ebp          bd 04 00 00 c0   STATUS_INFO_LENGTH_MISMATCH
#   0x1122c  test %r12d,%r12d              45 85 e4
#   0x1122f  jz   done(0x1123a)            74 09
#   0x11231  movl $0x4,(%r12d)             67 41 c7 04 24 04 00 00 00
#   0x1123a  jmp  epilogue                 e9 9d fd ff ff
#   0x1123f  nop                           90
PATCHED = bytes.fromhex(
    "89c5"
    "85c0"
    "7513"
    "4183fd04"
    "7208"
    "8b442450"
    "8907"
    "eb05"
    "bd040000c0"
    "4585e4"
    "7409"
    "6741c7042404000000"
    "e99dfdffff"
    "90"
)

# Patch shapes this repo produced before the ERROR_BAD_LENGTH finding. If one
# of these is in the file it is a stale experiment, not a good state -- restore
# from .orig and re-apply the current patch.
STALE = [
    # STATUS_BUFFER_TOO_SMALL variant (Win32 122; Adobe rejects it)
    bytes.fromhex("89c5" "85c0" "7513" "4183fd04" "7208" "8b442450" "8907"
                  "eb05" "bd230000c0" "4585e4" "7409" "6741c7042404000000"
                  "e99dfdffff" "90"),
    # "succeed on NULL probe" experiment
    bytes.fromhex("89c5" "85c0" "750b" "4885ff" "7406" "8b442450" "8907"
                  "4585e4" "7409" "6741c7042404000000" "e9a5fdffff"),
    # forced STATUS_INVALID_PARAMETER diagnostic
    bytes.fromhex("bd0d0000c0" "e9bffdffff"),
]


def patch_one(dll: Path) -> int:
    if not dll.is_file():
        print(f"    SKIP: {dll} not found")
        return 0

    backup = dll.with_suffix(".dll.orig")
    data = dll.read_bytes()

    if PATCHED in data:
        print(f"    already patched: {dll}")
        return 0

    if ORIG not in data:
        stale = next((s for s in STALE if s in data), None)
        if stale is None:
            print(f"    ERROR: {dll} matches neither the pristine wine 11.8 "
                  f"TokenLinkedToken case nor any known patch variant. "
                  f"Different wine build? Not patching.", file=sys.stderr)
            return 1
        if not backup.is_file():
            print(f"    ERROR: {dll} carries a stale patch but {backup.name} "
                  f"is missing, so it cannot be restored. Re-extract wine "
                  f"(rm -rf tools/wine* && pixi run fetch-tools).",
                  file=sys.stderr)
            return 1
        print(f"    stale patch found, restoring from {backup.name}")
        shutil.copy2(backup, dll)
        data = dll.read_bytes()

    n = data.count(ORIG)
    if n != 1:
        print(f"    ERROR: expected exactly 1 match of the TokenLinkedToken "
              f"case in {dll}, found {n}. Not patching.", file=sys.stderr)
        return 1

    if not backup.exists():
        shutil.copy2(dll, backup)
    dll.write_bytes(data.replace(ORIG, PATCHED))
    print(f"    patched: {dll}")
    return 0


def check_one(dll: Path) -> int:
    """Report only: 0 if this copy carries the current patch, 1 otherwise."""
    if not dll.is_file():
        print(f"    MISSING: {dll}")
        return 1
    data = dll.read_bytes()
    if PATCHED in data:
        print(f"    OK (patched): {dll}")
        return 0
    if ORIG in data:
        print(f"    UNPATCHED: {dll}")
    else:
        print(f"    UNKNOWN/STALE: {dll}")
    return 1


def main() -> int:
    args = sys.argv[1:]
    check = "--check" in args
    paths = [a for a in args if a != "--check"]
    if not paths:
        print(f"usage: {sys.argv[0]} [--check] <wow64.dll> [<wow64.dll> ...]",
              file=sys.stderr)
        return 2
    assert len(ORIG) == 45, len(ORIG)
    assert len(PATCHED) == 45, len(PATCHED)
    rc = 0
    for p in paths:
        rc |= (check_one if check else patch_one)(Path(p))
    return rc


if __name__ == "__main__":
    sys.exit(main())
