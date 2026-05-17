#!/usr/bin/env bash
# install-lightroom.sh — post-install fixups for Lightroom CC.
#
# Lightroom is installed from the Creative Cloud apps panel UI, not from
# this script (CC fetches the right manifest for your subscription and
# region — we can't replicate that). This script just applies the
# fixes that must happen AFTER LR is installed:
#
#   1. Rename Lightroom's bundled AdobeGrowthSDK.dll to .disabled (it
#      calls the unimplemented kernel32.SetThreadpoolTimerEx and would
#      crash LR on launch).
#   2. Create lowercase symlinks for every .dll/.exe in the LR install
#      dir so wine's case-sensitive PE loader can find them.
#   3. Replace Adobe's bundled mfplat.dll with our patched copy.
#      Adobe ships a stripped-down 2016 mfplat in the LR install dir
#      that preempts system32/mfplat.dll because of Windows DLL search
#      order. Without this step the Remove/Heal tool crashes mid
#      brush-stroke (winegstreamer delay-loads MFCreateSampleCopierMFT,
#      Adobe's bundled mfplat doesn't have it). See GUIDE 6.5.
#
# To install Lightroom:
#   1. Run scripts/install-cc.sh first.
#   2. In the CC window that opens, click "Apps" in the top bar.
#   3. Find "Lightroom" (not "Lightroom Classic") and click Install.
#   4. Wait for the download + install to complete (~1.6 GB).
#   5. Close CC.
#   6. Run this script.
#   7. Run scripts/run-lightroom.sh to launch.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX="$REPO_DIR/wineprefix"
LR_DIR="$PREFIX/drive_c/Program Files/Adobe/Adobe Lightroom CC"

if [ ! -d "$LR_DIR" ]; then
  echo "ERROR: $LR_DIR not found."
  echo
  echo "Install Lightroom from the Creative Cloud apps panel first."
  echo "Steps:"
  echo "  1. Run scripts/install-cc.sh"
  echo "  2. Sign in to Creative Cloud"
  echo "  3. Click Apps tab, find Lightroom (not Lightroom Classic), click Install"
  echo "  4. Wait for the install to complete"
  echo "  5. Re-run this script"
  exit 1
fi

# 1. Disable Lightroom's own AdobeGrowthSDK.dll
SDK="$LR_DIR/AdobeGrowthSDK.dll"
if [ -f "$SDK" ] && [ ! -f "$SDK.disabled" ]; then
  echo "==> Disabling $SDK"
  mv "$SDK" "$SDK.disabled"
else
  echo "==> AdobeGrowthSDK.dll already disabled (or never existed)"
fi

# 2. Lowercase symlinks
echo "==> Creating lowercase symlinks in $LR_DIR"
cd "$LR_DIR"
shopt -s nullglob
made=0
for f in *.dll *.exe; do
  lower=$(echo "$f" | tr '[:upper:]' '[:lower:]')
  if [ "$f" != "$lower" ] && [ ! -e "$lower" ]; then
    ln -s "$f" "$lower"
    made=$((made+1))
  fi
done
echo "    created $made symlinks"

# 3. Also drop the stub DLLs in LR's directory (belt + suspenders — LR's
#    own loader sometimes prefers the install dir over system32).
SYS32_STUBS="$PREFIX/drive_c/windows/system32"
for f in NDFAPI.DLL wkscli.dll ext-ms-win-uiacore-l1-1-2.dll; do
  if [ -f "$SYS32_STUBS/$f" ] && [ ! -f "$LR_DIR/$f" ]; then
    cp -v "$SYS32_STUBS/$f" "$LR_DIR/$f"
  fi
done

# 4. Replace Adobe's bundled mfplat.dll with our patched copy.
#    See GUIDE 6.5 and the header comment for why this is needed.
PATCHED_MFPLAT="$REPO_DIR/stubs/binaries/mfplat-patched.dll"
ADOBE_MFPLAT="$LR_DIR/mfplat.dll"
if [ -f "$PATCHED_MFPLAT" ]; then
  if [ -f "$ADOBE_MFPLAT" ] && [ ! -f "$ADOBE_MFPLAT.adobe-original" ]; then
    echo "==> Backing up Adobe's bundled mfplat.dll to mfplat.dll.adobe-original"
    cp -v "$ADOBE_MFPLAT" "$ADOBE_MFPLAT.adobe-original"
  fi
  echo "==> Installing patched mfplat.dll into LR install dir"
  cp -v "$PATCHED_MFPLAT" "$ADOBE_MFPLAT"
else
  echo "WARN: $PATCHED_MFPLAT missing — Remove/Heal tool will crash."
  echo "      Build/download stubs/binaries/mfplat-patched.dll and re-run."
fi

echo
echo "==> install-lightroom.sh done."
echo "    Launch with: scripts/run-lightroom.sh"
