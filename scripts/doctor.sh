#!/usr/bin/env bash
# doctor.sh — report the state of the user-space install. Read-only.

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX="${WINEPREFIX:-$REPO_DIR/wineprefix}"

ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$1"; }
info() { printf '    %s\n' "$1"; }

echo "Repo:   $REPO_DIR"
echo "Prefix: $PREFIX"
echo
echo "Host tooling"
for t in x86_64-w64-mingw32-gcc curl unzip cabextract 7z python3; do
  if command -v "$t" >/dev/null 2>&1; then ok "$t  ($(command -v "$t"))"; else bad "$t missing"; fi
done

echo
echo "Wine"
if [ -x "$REPO_DIR/tools/wine/bin/wine" ]; then
  ok "$(WINEPREFIX=/dev/null WINEDEBUG=-all "$REPO_DIR/tools/wine/bin/wine" --version 2>/dev/null)"
  info "$(readlink -f "$REPO_DIR/tools/wine")"
else
  bad "tools/wine not installed — run: pixi run fetch-tools"
fi
if [ -x "$REPO_DIR/tools/bin/winetricks" ]; then
  ok "winetricks $("$REPO_DIR/tools/bin/winetricks" --version 2>/dev/null | head -n1)"
else
  bad "tools/bin/winetricks missing — run: pixi run fetch-tools"
fi

echo
echo "Wine binary patches"
# Both copies matter: wine loads wow64.dll from the prefix, but wineboot clones
# it out of the lib tree, so an unpatched lib copy silently reverts the fix on
# the next prefix update. Without this patch nothing installs from the CC panel
# (Adobe's elevation broker aborts on ERROR_INSUFFICIENT_BUFFER).
WOW64_LIB="$REPO_DIR/tools/wine/lib/wine/x86_64-windows/wow64.dll"
WOW64_PFX="$PREFIX/drive_c/windows/system32/wow64.dll"
for f in "$WOW64_LIB" "$WOW64_PFX"; do
  label="wow64.dll TokenLinkedToken fix (${f#"$REPO_DIR/"})"
  if [ ! -f "$f" ]; then
    bad "$label — file missing"
  elif python3 "$REPO_DIR/scripts/patch-wow64-token.py" --check "$f" >/dev/null 2>&1; then
    ok "$label"
  else
    bad "$label — NOT applied; CC installs will fail with error 122"
    info "fix: tools/wine/bin/wineserver -k && pixi run patch-wine"
  fi
done

echo
echo "Distro libraries (pixi cannot provide these)"
LDCACHE=$(ldconfig -p 2>/dev/null || true)
for lib in libvulkan.so.1 libgnutls.so.30 libfreetype.so.6 libX11.so.6 \
           libGL.so.1 libasound.so.2 libgstreamer-1.0.so.0; do
  case "$LDCACHE" in *"$lib"*) ok "$lib" ;; *) bad "$lib" ;; esac
done

echo
echo "Prefix state"
[ -f "$PREFIX/system.reg" ]           && ok "prefix bootstrapped"      || bad "prefix not created — run: pixi run setup"
[ -f "$PREFIX/.setup-verbs-done" ]    && ok "winetricks verbs done"    || bad "winetricks verbs pending"
[ -f "$PREFIX/.setup-gecko-done" ]    && ok "wine-gecko installed"     || bad "wine-gecko pending"
[ -f "$PREFIX/dxvk.conf" ]            && ok "dxvk.conf written"        || bad "dxvk.conf missing"

echo
echo "Prefix identity"
BUILD=$(grep -aA14 'Windows NT\\\\CurrentVersion\]' "$PREFIX/system.reg" 2>/dev/null \
        | grep -am1 '"CurrentBuild"' | cut -d'"' -f4)
case "$BUILD" in
  19045|2[0-9][0-9][0-9][0-9]) ok "Windows build $BUILD (>= Win10 22H2)" ;;
  "") bad "could not read CurrentBuild" ;;
  *)  bad "Windows build $BUILD — Adobe rejects this as an unsupported OS"
      info "fix: pixi run bash -c 'winetricks -q win10'" ;;
esac
DRV=$(grep -aA3 '\[Software\\\\Wine\\\\Drivers\]' "$PREFIX/user.reg" 2>/dev/null \
      | grep -am1 '"Graphics"' | cut -d'"' -f4)
ok "graphics driver: ${DRV:-default (x11 when DISPLAY is set)}"

echo
echo "Stub / patched DLLs in system32"
SYS32="$PREFIX/drive_c/windows/system32"
for f in NDFAPI.DLL wkscli.dll ext-ms-win-uiacore-l1-1-2.dll hnetcfg.dll \
         thumbcache.dll adobe_e26b366d.dll d2d1.dll mfplat.dll; do
  [ -f "$SYS32/$f" ] && ok "$f" || bad "$f"
done

echo
echo "Adobe network access"
# CC needs cc-api-data.adobe.io. Ad blockers (AdGuard/pi-hole/unbound) commonly
# blackhole *.adobe.io, which gives "Error 68" and a permanently empty apps
# catalog with no useful message in the UI. An /etc/hosts pin papers over it
# but rots: the endpoint is a rotating ELB, and the pinned IP is often in the
# wrong region.
API_HOST=cc-api-data.adobe.io
RESOLVED=$(getent hosts "$API_HOST" 2>/dev/null | awk '{print $1; exit}')
HOSTS_PIN=$(grep -E "^[^#]*[[:space:]]$API_HOST([[:space:]]|$)" /etc/hosts 2>/dev/null \
            | awk '{print $1; exit}')
case "$RESOLVED" in
  ""|0.0.0.0|127.0.0.1|::1)
    bad "$API_HOST does not resolve to a real IP (got '${RESOLVED:-nothing}')"
    info "your DNS blocker is blackholing it — CC will show an empty apps"
    info "catalog and log Error 68. Whitelist $API_HOST on your router/resolver." ;;
  *)
    if [ -n "$HOSTS_PIN" ]; then
      bad "$API_HOST resolves only via an /etc/hosts pin ($HOSTS_PIN)"
      info "this is a temporary workaround and WILL break — the endpoint is a"
      info "rotating load balancer. Whitelist $API_HOST on your DNS blocker,"
      info "then remove the line from /etc/hosts."
      if command -v dig >/dev/null 2>&1; then
        REAL=$(dig +short @1.1.1.1 "$API_HOST" 2>/dev/null | grep -E '^[0-9.]+$' | head -1)
        [ -n "$REAL" ] && info "public DNS currently says $REAL (pin says $HOSTS_PIN)"
      fi
    else
      ok "$API_HOST resolves to $RESOLVED"
    fi ;;
esac

echo
echo "Adobe"
[ -d "$PREFIX/drive_c/Program Files/Adobe/Adobe Creative Cloud" ] \
  && ok "Creative Cloud installed" || bad "Creative Cloud not installed — run: pixi run install-cc"
CCXIDX="$PREFIX/drive_c/Program Files/Adobe/Adobe Creative Cloud Experience/js/node_modules/@growthsdk/growthsdk/public/binaries/js/index.js"
if [ -f "$CCXIDX" ]; then
  grep -q 'GrowthSDK native addon disabled under wine' "$CCXIDX" \
    && ok "GrowthSDK loader patched (CCXProcess can start)" \
    || bad "GrowthSDK loader NOT patched — Apps panel will spin; run: python3 scripts/patch-growthsdk.py wineprefix"
  pgrep -f 'Creative Cloud Experience.libs.node.exe' >/dev/null \
    && ok "CCXProcess (node.exe) running" \
    || echo "  -  CCXProcess not running (fine if CC is closed)"
fi
# Lightroom GPU acceleration. Camera Raw drives its GPU pipeline through
# D3D12, and wine's builtin d3d12 cannot enumerate an adapter through DXVK's
# dxgi -- so LR must launch with wined3d's d3d11/dxgi or "Use Graphics
# Processor" stays greyed out. Two things can regress this: the override
# disappearing from run-lightroom.sh, or vkd3d-proton being installed (which
# supplies ShaderModel 6.2 but deadlocks/kills Lightroom).
if grep -q 'WINEDLLOVERRIDES.*d3d11,dxgi' "$REPO_DIR/scripts/run-lightroom.sh" 2>/dev/null; then
  ok "run-lightroom.sh forces wined3d d3d11/dxgi (needed for GPU acceleration)"
else
  bad "run-lightroom.sh is missing the d3d11,dxgi=builtin override"
  info "without it Camera Raw logs 'GPU system count: 0' and Preferences"
  info "greys out 'Use Graphics Processor'. See FIXES.md section 10."
fi
# What matters is the DLL override, not whether winetricks left vkd3d-proton's
# files in system32: with "*d3d12"="builtin" wine loads its own d3d12 and the
# leftover files are inert.
D3D12_OVR=$(awk '/\[Software\\\\Wine\\\\DllOverrides\]/{f=1} f&&/^"/{print} f&&/^$/{f=0}' \
            "$PREFIX/user.reg" 2>/dev/null | grep -a '"\*d3d12"' | cut -d'"' -f4)
if [ "$D3D12_OVR" = "native" ]; then
  bad "d3d12 is overridden to native (vkd3d-proton) — Lightroom will deadlock or fail to start"
  info "fix: pixi run bash -c 'wine reg add \"HKCU\\Software\\Wine\\DllOverrides\" /v \"*d3d12\" /t REG_SZ /d builtin /f'"
  info "     (and the same for *d3d12core). See KNOWN_ISSUES.md."
else
  ok "d3d12 is wine builtin (vkd3d-proton correctly not in use)"
fi
GPUCFG="$PREFIX/drive_c/users/$USER/AppData/Roaming/Adobe/CameraRaw/GPU/Adobe Lightroom/Camera Raw GPU Config.txt"
if [ -f "$GPUCFG" ]; then
  # Note: gpu_preferred_system is "" in BOTH the working and broken states, so
  # it tells you nothing. The real discriminator is the compute self-test:
  #   working -> gpu_compute_digest + gpu_compute_quick_self_test_passed="True"
  #   broken  -> gpu_init_digest only
  if grep -q 'gpu_compute_quick_self_test_passed="True"' "$GPUCFG" 2>/dev/null; then
    ok "Camera Raw cached a working GPU system (compute self-test passed)"
  else
    bad "Camera Raw has cached 'no usable GPU'"
    info "delete this file and relaunch LR to force a re-probe:"
    info "  $GPUCFG"
  fi
fi

LR="$PREFIX/drive_c/Program Files/Adobe/Adobe Lightroom CC"
if [ -d "$LR" ]; then
  ok "Lightroom CC installed"
  [ -f "$LR/mfplat.dll" ] && ok "Adobe-bundled mfplat.dll overridden" \
                          || bad "mfplat.dll not overridden — run: pixi run install-lightroom"
else
  bad "Lightroom CC not installed — install it from the CC apps panel"
fi

echo
if [ -d "$PREFIX" ]; then
  echo "Disk: $(du -sh "$PREFIX" 2>/dev/null | cut -f1) in wineprefix/, $(du -sh "$REPO_DIR/installers" 2>/dev/null | cut -f1) in installers/"
fi
