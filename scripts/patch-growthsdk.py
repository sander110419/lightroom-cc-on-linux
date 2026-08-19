#!/usr/bin/env python3
"""Patch the GrowthSDK JS loader so CCXProcess survives without the native addon.

install-cc.sh renames growthsdk.node -> growthsdk.node.disabled because the
native addon calls SetThreadpoolTimerEx, which wine (<= 11.x) does not export,
crashing node.exe. But with the addon missing, the SDK's JS loader *throws at
require() time* ("Could not find Growth SDK Node Addon"), which kills
CCXProcess.exe just as dead. A dead CCXProcess means Adobe Desktop Service
never gets a CCXP endpoint and the Apps panel spins forever with an empty list.

This script rewrites the loader's catch branch to return a stub implementing
the only four methods the SDK JS ever calls on the addon (startup, shutdown,
registerEventListener, dispatch). startup() rejects, which routes CCX into
Adobe's own designed failure path ("Failure to launch GrowthSDK") and the
process carries on. GrowthSDK is a marketing/analytics SDK; losing it costs
nothing functional.

Idempotent: running it twice is a no-op.
"""
import sys
from pathlib import Path

OLD = 'catch(t){throw t instanceof Error?t:new Error(JSON.stringify(t))}})();'
NEW = ('catch(t){return{startup:async()=>{throw new Error('
       '"GrowthSDK native addon disabled under wine")},'
       'shutdown:()=>{},registerEventListener:()=>{},'
       'dispatch:async()=>({data:{}})}}})();')

def main() -> int:
    if len(sys.argv) != 2:
        print(f"usage: {sys.argv[0]} <wineprefix>", file=sys.stderr)
        return 2
    idx = (Path(sys.argv[1]) / "drive_c/Program Files/Adobe"
           / "Adobe Creative Cloud Experience/js/node_modules/@growthsdk"
           / "growthsdk/public/binaries/js/index.js")
    if not idx.is_file():
        print(f"    SKIP: {idx} not found (CC Experience not installed yet?)")
        return 0
    text = idx.read_text(encoding="utf-8")
    if NEW in text:
        print("    already patched, nothing to do")
        return 0
    if text.count(OLD) != 1:
        print(f"    ERROR: expected exactly 1 loader catch block, found "
              f"{text.count(OLD)} — GrowthSDK version changed? Not touching it.",
              file=sys.stderr)
        return 1
    idx.with_suffix(".js.orig").write_text(text, encoding="utf-8")
    idx.write_text(text.replace(OLD, NEW), encoding="utf-8")
    print(f"    patched: {idx}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
