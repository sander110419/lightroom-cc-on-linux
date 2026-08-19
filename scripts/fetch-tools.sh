#!/usr/bin/env bash
# fetch-tools.sh — install wine-staging and winetricks into the repo, no root.
#
# Everything lands under tools/ inside the clone:
#   tools/wine/          -> relocatable wine-staging build (symlink to the
#                           extracted wine-<ver>-staging-amd64-wow64/ dir)
#   tools/bin/winetricks -> the winetricks script (it's pure bash)
#
# The wow64 build runs 32-bit Windows code without any i386 host libraries,
# which is what keeps this root-free — the usual `dpkg --add-architecture
# i386` dance is not needed.
#
# Idempotent: re-running skips anything already in place.
#
# The version matters. stubs/binaries/d2d1-patched.dll and mfplat-patched.dll
# are patched wine *builtins* compiled from the 11.8 tree (GUIDE.md 6.4/6.5),
# so the default pins 11.8 to match. Override with WINE_VERSION= at your own
# risk.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TOOLS="$REPO_DIR/tools"
DL="$REPO_DIR/installers"

WINE_VERSION=${WINE_VERSION:-11.8}
WINE_BUILD=${WINE_BUILD:-wine-${WINE_VERSION}-staging-amd64-wow64}
WINE_URL=${WINE_URL:-https://github.com/Kron4ek/Wine-Builds/releases/download/${WINE_VERSION}/${WINE_BUILD}.tar.xz}
WINETRICKS_URL=${WINETRICKS_URL:-https://raw.githubusercontent.com/Winetricks/winetricks/master/src/winetricks}

mkdir -p "$TOOLS/bin" "$DL"

# ---------------------------------------------------------------------------
# 1. wine-staging
# ---------------------------------------------------------------------------
if [ ! -x "$TOOLS/wine/bin/wine" ]; then
  TARBALL="$DL/${WINE_BUILD}.tar.xz"
  if [ ! -f "$TARBALL" ]; then
    echo "==> Downloading ${WINE_BUILD}.tar.xz (~80 MB)"
    curl -fL --progress-bar -o "$TARBALL.part" "$WINE_URL"
    mv "$TARBALL.part" "$TARBALL"
  else
    echo "==> Using cached $TARBALL"
  fi

  # Subshell so `set +o pipefail` stays local: `head` closing the pipe sends
  # tar a SIGPIPE, which pipefail would otherwise turn into a fatal 141.
  TOP=$(set +o pipefail; tar -tf "$TARBALL" | head -n1 | cut -d/ -f1)
  echo "==> Extracting $TOP into $TOOLS/"
  rm -rf "$TOOLS/${TOP:?}"
  tar -xf "$TARBALL" -C "$TOOLS"
  ln -sfn "$TOP" "$TOOLS/wine"
else
  echo "==> wine already extracted at $TOOLS/wine"
fi

WINE_BIN="$TOOLS/wine/bin/wine"
VER=$(WINEPREFIX=/dev/null WINEDEBUG=-all "$WINE_BIN" --version 2>/dev/null || true)
if [ -z "$VER" ]; then
  echo "ERROR: $WINE_BIN did not run. Missing host libraries?"
  echo "       Check with: ldd $TOOLS/wine/bin/wine* | grep 'not found'"
  exit 1
fi
echo "==> wine: $VER"
case "$VER" in
  *Staging*) ;;
  *) echo "WARN: this build does not report (Staging). The guide was verified"
     echo "      against wine-staging; expect surprises." ;;
esac

# ---------------------------------------------------------------------------
# 2. winetricks
# ---------------------------------------------------------------------------
if [ ! -x "$TOOLS/bin/winetricks" ]; then
  echo "==> Downloading winetricks"
  curl -fL -o "$TOOLS/bin/winetricks.part" "$WINETRICKS_URL"
  mv "$TOOLS/bin/winetricks.part" "$TOOLS/bin/winetricks"
  chmod +x "$TOOLS/bin/winetricks"
else
  echo "==> winetricks already present"
fi
echo "==> winetricks: $("$TOOLS/bin/winetricks" --version 2>/dev/null | head -n1)"

# ---------------------------------------------------------------------------
# 2b. Binary patches to the wine build
# ---------------------------------------------------------------------------
# Must run here, on the freshly extracted tree: the prefix copy of wow64.dll is
# cloned from this one by wineboot, so patching the master first makes the fix
# survive every later prefix update. setup.sh runs the same script again to
# catch the prefix copy.
"$REPO_DIR/scripts/patch-wine.sh"

# ---------------------------------------------------------------------------
# 3. Host libraries wine dlopen()s at runtime (not linked, so ldd won't catch
#    them). These come from the distro — pixi cannot supply them.
# ---------------------------------------------------------------------------
echo "==> Checking host runtime libraries"
# Snapshot the cache once. Piping ldconfig into `grep -q` per library races:
# grep exits on the first match, ldconfig takes SIGPIPE, and pipefail reports
# a false "missing".
LDCACHE=$(ldconfig -p 2>/dev/null || true)
MISSING=()
for lib in libvulkan.so.1 libgnutls.so.30 libfreetype.so.6 libX11.so.6 \
           libGL.so.1 libasound.so.2 libgstreamer-1.0.so.0; do
  case "$LDCACHE" in *"$lib"*) ;; *) MISSING+=("$lib") ;; esac
done
if [ ${#MISSING[@]} -gt 0 ]; then
  echo "WARN: not found via ldconfig: ${MISSING[*]}"
  echo "      These are distro packages (libvulkan1, libgnutls30, libfreetype6,"
  echo "      libgstreamer1.0-0, ...) and do need your package manager."
else
  echo "    all present"
fi

echo
echo "==> fetch-tools.sh complete."
echo "    Next: pixi run setup"
