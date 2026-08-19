#!/usr/bin/env bash
# patch-wine.sh — apply this repo's wine binary patches to BOTH copies of
# every patched DLL.
#
# Wine keeps two copies of each PE builtin:
#   tools/wine/lib/wine/x86_64-windows/<dll>       the "master" in the build
#   wineprefix/drive_c/windows/system32/<dll>      the copy wine actually loads
#
# wineboot copies the master into the prefix when the prefix is created or
# updated, so the master must be patched too — otherwise the next prefix
# update silently reverts the fix. Patching only one copy was the single
# biggest source of confusing half-working results while debugging this.
#
# Currently applied:
#   wow64.dll — GetTokenInformation(TokenLinkedToken) size-probe status.
#               Without it Adobe's 32-bit elevation broker cannot launch
#               "Adobe Installer.exe" and NOTHING installs from the CC panel.
#               See scripts/patch-wow64-token.py for the full analysis.
#
# Idempotent and safe to re-run. Run it after fetch-tools.sh, after setup.sh,
# and any time you upgrade or re-extract wine.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PREFIX="${WINEPREFIX:-$REPO_DIR/wineprefix}"

LIB_WOW64="$REPO_DIR/tools/wine/lib/wine/x86_64-windows/wow64.dll"
PREFIX_WOW64="$PREFIX/drive_c/windows/system32/wow64.dll"

echo "==> Patching wow64.dll (TokenLinkedToken probe -> ERROR_BAD_LENGTH)"

if [ ! -f "$LIB_WOW64" ]; then
  echo "ERROR: $LIB_WOW64 not found. Run 'pixi run fetch-tools' first." >&2
  exit 1
fi

TARGETS=("$LIB_WOW64")
if [ -f "$PREFIX_WOW64" ]; then
  TARGETS+=("$PREFIX_WOW64")
else
  echo "    note: $PREFIX_WOW64 does not exist yet (prefix not created);"
  echo "          setup.sh re-runs this script after wineboot."
fi

# Fast path: everything already patched. Checked before the wineserver guard
# so this script stays callable from install-cc.sh / run-lightroom.sh, which
# may legitimately run with wine already up.
if python3 "$REPO_DIR/scripts/patch-wow64-token.py" --check "${TARGETS[@]}" \
     >/dev/null 2>&1; then
  echo "    all copies already patched"
  echo "==> patch-wine.sh complete."
  exit 0
fi

# Refuse to rewrite a DLL under a live wineserver: wine mmaps these files, so
# patching one underneath a running process gives inconsistent results.
if pgrep -f "$REPO_DIR/tools/wine.*wineserver" >/dev/null 2>&1; then
  echo "ERROR: wow64.dll needs patching but a wineserver is running on this" >&2
  echo "       prefix. Stop it first, then re-run:" >&2
  echo "         tools/wine/bin/wineserver -k && pixi run patch-wine" >&2
  exit 1
fi

python3 "$REPO_DIR/scripts/patch-wow64-token.py" "${TARGETS[@]}"

echo "==> patch-wine.sh complete."
