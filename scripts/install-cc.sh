#!/usr/bin/env bash
# install-cc.sh — unzip the offline CC installer and run it under wine.
#
# Prereqs: ./scripts/setup.sh has been run, and ACCCx*.zip is in installers/.
#
# What it does:
#   1. Unzips installers/ACCCx*.zip into installers/ACCCx*/ (idempotent).
#   2. Silently installs Microsoft Edge WebView2 if not already present.
#   3. Launches Set-up.exe (the CC bootstrap) with all the right env vars.
#   4. After CC is installed, automatically disables the AdobeGrowthSDK.dll
#      copies that ship with CC desktop (they crash node.exe under wine).
#   5. Patches the GrowthSDK JS loader so CCXProcess.exe survives the missing
#      native addon (otherwise the Apps panel never renders — see
#      scripts/patch-growthsdk.py).
#
# You complete the sign-in interactively. After signing in, CC will fetch
# your apps catalog. Use the CC UI to install Lightroom (or any other CC
# app) into the prefix.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX="$REPO_DIR/wineprefix"
WINE=${WINE:-wine}
DISPLAY=${DISPLAY:-:0}

export WINEPREFIX="$PREFIX"
export WINEARCH=win64
export DXVK_CONFIG_FILE="$PREFIX/dxvk.conf"
export WINEDEBUG=${WINEDEBUG:--all,err+all,fixme-all}
export DISPLAY

# ---------------------------------------------------------------------------
# 1. Unzip the offline installer
# ---------------------------------------------------------------------------
ZIP=$(ls "$REPO_DIR"/installers/ACCCx*.zip 2>/dev/null | head -n1 || true)
if [ -z "$ZIP" ]; then
  echo "ERROR: no installers/ACCCx*.zip found."
  echo "Get the Creative Cloud offline installer -- pick the latest WINDOWS 10"
  echo "package (the prefix reports Win10 22H2) from Adobe's direct links page:"
  echo "  https://helpx.adobe.com/download-install/apps/download-install-apps/creative-cloud-apps/download-creative-cloud-desktop-app-using-direct-links.html"
  echo "Signing in at https://creativecloud.adobe.com/apps/download/creative-cloud"
  echo "and clicking 'Download Creative Cloud for Windows' works too."
  echo "Then drop the ZIP in $REPO_DIR/installers/"
  exit 1
fi

UNZIP_DIR="${ZIP%.zip}"
if [ ! -d "$UNZIP_DIR" ]; then
  echo "==> Unzipping $(basename "$ZIP")"
  unzip -q "$ZIP" -d "$UNZIP_DIR"
fi

SETUP="$UNZIP_DIR/Set-up.exe"
if [ ! -f "$SETUP" ]; then
  echo "ERROR: $SETUP not found after unzipping. Wrong archive?"
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. Microsoft Edge WebView2
# ---------------------------------------------------------------------------
WV2_INSTALLER="$REPO_DIR/installers/MicrosoftEdgeWebview2Setup.exe"
if [ ! -f "$WV2_INSTALLER" ]; then
  echo "==> Downloading MicrosoftEdgeWebview2Setup.exe"
  curl -L -o "$WV2_INSTALLER" \
    "https://go.microsoft.com/fwlink/p/?LinkId=2124703"
fi

if [ ! -d "$PREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView" ]; then
  echo "==> Installing WebView2 runtime"
  $WINE "$WV2_INSTALLER" /silent /install || true
else
  echo "==> WebView2 already installed"
fi

# ---------------------------------------------------------------------------
# 3. Launch the Adobe CC installer
# ---------------------------------------------------------------------------
echo "==> Launching Adobe Creative Cloud installer"
echo "    Sign in with your Adobe ID when the window appears."
echo "    Once CC's apps panel shows up, click Install on Lightroom."
echo
echo "    Window should appear on DISPLAY=$DISPLAY"

LD_PRELOAD= $WINE "$SETUP" || true

# ---------------------------------------------------------------------------
# 4. Disable AdobeGrowthSDK (post-install)
# ---------------------------------------------------------------------------
echo "==> Disabling AdobeGrowthSDK copies bundled with CC"
cd "$PREFIX/drive_c"
for f in \
  "Program Files/Common Files/Adobe/Adobe Desktop Common/GrowthSDK/AdobeGrowthSDK.dll" \
  "Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/growthsdk/public/binaries/win.x64/Release/AdobeGrowthSDK.dll" \
  "Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/growthsdk/public/binaries/win.x64/Release/growthsdk.node"; do
  if [ -f "$f" ] && [ ! -f "$f.disabled" ]; then
    mv "$f" "$f.disabled"
    echo "    disabled: $f"
  fi
done

# With growthsdk.node gone, the SDK's JS loader throws at require() time and
# takes CCXProcess.exe down with it -- and without CCXProcess the Apps panel
# never renders. Patch the loader to fail soft instead (see the script header
# for the full story).
echo "==> Patching GrowthSDK JS loader so CCXProcess survives"
python3 "$REPO_DIR/scripts/patch-growthsdk.py" "$PREFIX"

echo
echo "==> install-cc.sh done."
echo "    If CC isn't already open, run:"
echo "      $WINE 'C:\\Program Files\\Adobe\\Adobe Creative Cloud\\ACC\\Creative Cloud.exe'"
echo "    Then click Apps > Install on Lightroom."
echo "    After LR is installed, run scripts/install-lightroom.sh."
