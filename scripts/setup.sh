#!/usr/bin/env bash
# setup.sh — prepare the wine prefix for Adobe Creative Cloud + Lightroom.
#
# Idempotent: re-running it is safe — each step detects "already done" and
# skips. It does NOT install Creative Cloud or Lightroom; for those run
# install-cc.sh and then install Lightroom from the CC apps panel UI.
#
# What it does, in order:
#   1. Creates wineprefix/ (WINEARCH=win64, version=win10)
#   2. Installs winetricks verbs: corefonts vcrun2019 ucrtbase2019 msxml6
#      gdiplus dotnet48 atmlib fontsmooth=rgb dxvk
#   3. Installs Wine Gecko 2.47.4 (x86_64 + x86 MSI), patches the
#      MSHTML\2.47.4\GeckoPath registry entry to match disk reality.
#   4. Writes dxvk.conf with dxgi.enableDummyCompositionSwapchain=True.
#   5. Applies adobe-fixes.reg (NLA active probing keys).
#   6. Builds stubs (if not already built) and installs NDFAPI.DLL,
#      wkscli.dll, ext-ms-win-uiacore-l1-1-2.dll into system32/.
#   7. Installs the patched d2d1.dll and mfplat.dll if present in stubs/.
#
# Prereqs (see GUIDE.md section 1):
#   wine 11.8 staging or newer, winetricks 20240105+, mingw-w64, curl, unzip.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX="$REPO_DIR/wineprefix"
DXVK_CONF="$PREFIX/dxvk.conf"
WINE=${WINE:-wine}
WINETRICKS=${WINETRICKS:-winetricks}

export WINEPREFIX="$PREFIX"
export WINEARCH=win64
export WINEDEBUG=${WINEDEBUG:--all,err+all,fixme-all}

mkdir -p "$REPO_DIR/installers" "$REPO_DIR/stubs/binaries" "$REPO_DIR/wineprefix"

echo "==> Wine: $($WINE --version)"
echo "==> Prefix: $PREFIX"

# ---------------------------------------------------------------------------
# 1. Initial prefix bootstrap
# ---------------------------------------------------------------------------
if [ ! -f "$PREFIX/system.reg" ]; then
  echo "==> Bootstrapping wineprefix (this can take a minute)"
  $WINE wineboot --init
else
  echo "==> Prefix already exists, skipping wineboot"
fi

# Patch the prefix's copy of wow64.dll. wineboot clones it out of
# tools/wine/lib/wine/x86_64-windows/ (already patched by fetch-tools.sh), but
# a prefix created before the patch existed still carries a pristine copy — and
# a pristine copy means the Creative Cloud panel can never install anything.
# Re-run after every wineboot; the script is idempotent.
"$REPO_DIR/scripts/patch-wine.sh"

# Set Windows version to 10 (Adobe checks for >= win8). Applied again after
# the verbs below — see the note there.
$WINETRICKS -q win10 || true

# ---------------------------------------------------------------------------
# 2. Winetricks verbs
# ---------------------------------------------------------------------------
VERBS_DONE_MARKER="$PREFIX/.setup-verbs-done"
if [ ! -f "$VERBS_DONE_MARKER" ]; then
  echo "==> Installing winetricks verbs (this can take 20+ minutes)"
  $WINETRICKS -q \
    corefonts \
    ucrtbase2019 \
    vcrun2019 \
    msxml6 \
    gdiplus \
    dotnet48 \
    atmlib \
    fontsmooth=rgb \
    dxvk
  touch "$VERBS_DONE_MARKER"
else
  echo "==> Winetricks verbs already installed"
fi

# Re-assert win10 AFTER the verbs. dotnet48 pulls in dotnet40, which flips the
# prefix to winxp64 while installing and leaves it at win7 when it finishes —
# so the win10 set in step 1 gets clobbered. Adobe's installer then refuses to
# run at all ("unsupported OS"), because the prefix reports Windows 7 SP1
# build 7601. This must stay after the verbs block, not before it.
echo "==> Re-asserting Windows version = 10 (dotnet40 resets it to win7)"
$WINETRICKS -q win10 || true
WINVER_BUILD=$(WINEDEBUG=-all $WINE reg QUERY \
  'HKLM\Software\Microsoft\Windows NT\CurrentVersion' /v CurrentBuild 2>/dev/null \
  | awk '/CurrentBuild/ {print $NF}')
echo "    prefix now reports Windows build ${WINVER_BUILD:-unknown}"
case "$WINVER_BUILD" in
  19045|2[0-9][0-9][0-9][0-9]) ;;
  "") echo "    WARN: could not read CurrentBuild" ;;
  *)  echo "    WARN: build $WINVER_BUILD is older than 19045 (Win10 22H2);"
      echo "          Lightroom CC requires 22H2 or newer and may refuse to install." ;;
esac

# ---------------------------------------------------------------------------
# 3. Wine Gecko 2.47.4 (both arches)
# ---------------------------------------------------------------------------
GECKO_VER=2.47.4
GECKO_DIR="$REPO_DIR/installers/gecko"
mkdir -p "$GECKO_DIR"

for arch in x86_64 x86; do
  msi="wine-gecko-${GECKO_VER}-${arch}.msi"
  if [ ! -f "$GECKO_DIR/$msi" ]; then
    echo "==> Downloading $msi"
    curl -L -o "$GECKO_DIR/$msi" \
      "https://dl.winehq.org/wine/wine-gecko/${GECKO_VER}/$msi"
  fi
done

GECKO_DONE_MARKER="$PREFIX/.setup-gecko-done"
if [ ! -f "$GECKO_DONE_MARKER" ]; then
  echo "==> Installing Wine Gecko"
  for arch in x86_64 x86; do
    $WINE msiexec /i "$GECKO_DIR/wine-gecko-${GECKO_VER}-${arch}.msi" /qn || true
  done
  # Repair the GeckoPath registry value to match where the MSI actually put
  # the files. Wine's MSHTML otherwise can't find them.
  #
  # The two bitnesses read DIFFERENT registry views and each needs the gecko
  # build matching its own bitness:
  #   64-bit mshtml -> HKLM\Software\Wine\MSHTML             -> C:\windows\system32
  #   32-bit mshtml -> HKLM\Software\Wow6432Node\Wine\MSHTML -> C:\windows\syswow64
  # Looping over both paths while writing the SAME key (as this script used to)
  # lets the syswow64 pass clobber the system32 one, leaving 64-bit MSHTML
  # pointed at the 32-bit xul.dll. Adobe CC then floods the log with
  #   err:mshtml:create_document_object Failed to init Gecko
  # and its embedded web views come up blank.
  $WINE reg ADD "HKLM\\Software\\Wine\\MSHTML\\${GECKO_VER}" \
    /v GeckoPath /t REG_SZ \
    /d "C:\\windows\\system32\\gecko\\${GECKO_VER}\\wine_gecko\\" /f || true
  $WINE reg ADD "HKLM\\Software\\Wow6432Node\\Wine\\MSHTML\\${GECKO_VER}" \
    /v GeckoPath /t REG_SZ \
    /d "C:\\windows\\syswow64\\gecko\\${GECKO_VER}\\wine_gecko\\" /f || true
  touch "$GECKO_DONE_MARKER"
else
  echo "==> Wine Gecko already installed"
fi

# ---------------------------------------------------------------------------
# 4. DXVK config
# ---------------------------------------------------------------------------
if [ ! -f "$DXVK_CONF" ] || ! grep -q "enableDummyCompositionSwapchain = True" "$DXVK_CONF"; then
  echo "==> Writing $DXVK_CONF"
  cat > "$DXVK_CONF" <<'EOF'
# Adobe CC (Electron + WebView2) calls
# IDXGIFactory2::CreateSwapChainForComposition. DXVK normally returns
# E_NOTIMPL for that path. This option exposes a dummy non-DComp
# swapchain so the renderer proceeds and the UI paints.
dxgi.enableDummyCompositionSwapchain = True
EOF
else
  echo "==> dxvk.conf already configured"
fi

# ---------------------------------------------------------------------------
# 5. Apply Adobe registry fixes (NLA active probing)
# ---------------------------------------------------------------------------
REG_FILE="$REPO_DIR/wineprefix/adobe-fixes.reg"
if [ ! -f "$REG_FILE" ]; then
  echo "==> Writing $REG_FILE"
  cat > "$REG_FILE" <<'EOF'
REGEDIT4

; Force network state to "online" so Adobe CC stops falling back to
; local-server-data (a broken code path under wine).

[HKEY_LOCAL_MACHINE\System\CurrentControlSet\Services\NlaSvc\Parameters\Internet]
"EnableActiveProbing"=dword:00000001
"ActiveDnsProbeHost"="dns.msftncsi.com"
"ActiveDnsProbeContent"="131.107.255.255"
"ActiveWebProbeHost"="www.msftncsi.com"
"ActiveWebProbePath"="/ncsi.txt"
"ActiveWebProbeContent"="Microsoft NCSI"
EOF
fi
echo "==> Importing $REG_FILE"
$WINE reg IMPORT "$(winepath -w "$REG_FILE" 2>/dev/null || echo "$REG_FILE")" || \
  $WINE regedit "$REG_FILE" || true

# ---------------------------------------------------------------------------
# 6. Build & install stub DLLs
# ---------------------------------------------------------------------------
"$REPO_DIR/scripts/build-stubs.sh"

SYS32="$PREFIX/drive_c/windows/system32"
mkdir -p "$SYS32"

for f in NDFAPI.DLL wkscli.dll ext-ms-win-uiacore-l1-1-2.dll; do
  if [ -f "$REPO_DIR/stubs/binaries/$f" ]; then
    cp -v "$REPO_DIR/stubs/binaries/$f" "$SYS32/$f"
  else
    echo "WARN: $REPO_DIR/stubs/binaries/$f missing — build-stubs.sh failed?"
  fi
done

# These stubs install with destination names different from the build output
# (so we can keep the build output named *-stub.dll for clarity).
for pair in "hnetcfg-stub.dll:hnetcfg.dll" "thumbcache-stub.dll:thumbcache.dll" "adobe_e26b366d-stub.dll:adobe_e26b366d.dll"; do
  src=${pair%%:*}
  dst=${pair##*:}
  if [ -f "$REPO_DIR/stubs/binaries/$src" ]; then
    cp -v "$REPO_DIR/stubs/binaries/$src" "$SYS32/$dst"
  else
    echo "WARN: $REPO_DIR/stubs/binaries/$src missing — build-stubs.sh failed?"
  fi
done

# Register the CLSID overrides that point to the new stubs.
# adobe_e26b366d-stub: Adobe-internal CLSID — when LR probes it, return S_FALSE.
# thumbcache-stub:     CLSID_LocalThumbnailCache — return a no-op IThumbnailCache.
# hnetcfg-stub:        firewall rules iterator — returns an empty enumerator.
$WINE reg ADD 'HKLM\Software\Classes\CLSID\{e26b366d-3c1d-451f-9e09-43cb6e3a8fcc}\InProcServer32' \
  /ve /t REG_SZ /d "C:\\windows\\system32\\adobe_e26b366d.dll" /f || true
$WINE reg ADD 'HKLM\Software\Classes\CLSID\{50ef4544-ac9f-4a8e-b21b-8a26180db13f}\InProcServer32' \
  /ve /t REG_SZ /d "C:\\windows\\system32\\thumbcache.dll" /f || true
$WINE reg ADD 'HKCU\Software\Wine\DllOverrides' /v hnetcfg /t REG_SZ /d "native,builtin" /f || true

# ---------------------------------------------------------------------------
# 7. Patched d2d1.dll and mfplat.dll (optional but recommended for LR)
# ---------------------------------------------------------------------------
for pair in "d2d1-patched.dll:d2d1.dll" "mfplat-patched.dll:mfplat.dll"; do
  src=${pair%%:*}
  dst=${pair##*:}
  if [ -f "$REPO_DIR/stubs/binaries/$src" ]; then
    cp -v "$REPO_DIR/stubs/binaries/$src" "$SYS32/$dst"
    $WINE reg ADD "HKCU\\Software\\Wine\\DllOverrides" \
      /v "${dst%.dll}" /t REG_SZ /d "native" /f || true
  else
    echo "INFO: $REPO_DIR/stubs/binaries/$src not present — skipping (see GUIDE 6.4/6.5)"
  fi
done

# Note: the patched mfplat.dll also needs to land in
# Program Files/Adobe/Adobe Lightroom CC/ to override Adobe's bundled
# copy. That step lives in scripts/install-lightroom.sh because the
# Adobe dir doesn't exist until LR is installed.

echo
echo "==> setup.sh complete."
echo "    Next: drop ACCCx*.zip (latest Windows 10 build -- see README) into"
echo "          installers/ and run: pixi run install-cc"
