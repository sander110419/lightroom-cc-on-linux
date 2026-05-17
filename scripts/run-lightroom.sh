#!/usr/bin/env bash
# run-lightroom.sh — launch Adobe Lightroom CC under the configured wine prefix.
#
# Symlink or copy this anywhere (desktop file Exec=, panel launcher, etc).
# It's a single self-contained invocation.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

LD_PRELOAD= \
DXVK_CONFIG_FILE="$REPO_DIR/wineprefix/dxvk.conf" \
WINEPREFIX="$REPO_DIR/wineprefix" \
WINEARCH=win64 \
WINEDEBUG="${WINEDEBUG:--all,err+all,fixme-all}" \
DISPLAY="${DISPLAY:-:0}" \
exec "${WINE:-wine}" "C:\\Program Files\\Adobe\\Adobe Lightroom CC\\lightroom.exe" "$@"
