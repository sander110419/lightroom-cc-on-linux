#!/usr/bin/env bash
# run-lightroom.sh — launch Adobe Lightroom CC under the configured wine prefix.
#
# Symlink or copy this anywhere (desktop file Exec=, panel launcher, etc).
# It's a single self-contained invocation.
#
# GPU ACCELERATION: this script deliberately forces wine's BUILTIN d3d11/dxgi
# (wined3d) for Lightroom only, instead of the prefix-wide DXVK.
#
# Camera Raw's GPU pipeline is driven through D3D12. Wine's builtin d3d12.dll
# enumerates its adapter via dxgi, and it cannot do that through DXVK's dxgi —
# so with DXVK in place Camera Raw's GPU init dies before it starts:
#
#     Device 0: AMD Radeon 890M Graphics (RADV GFX1150)
#     GPU system count: 0
#     GPU Init Status (part 1): I1_Failed
#     GPU3 Hard Status Result (part 1): fail_no_gpu2
#
# Lightroom then writes gpuSupported=false / gpu4setting="off" into its prefs
# and greys out "Use Graphics Processor" in Preferences, permanently, until the
# cached verdict is cleared. With wined3d's dxgi the same probe succeeds:
#
#     GPU device count: 1
#     GPU Init Status (part 2): I4_GPU4
#     GPU3/GPU4 Hard Status Result (part 2): success
#
# The override is scoped to this launcher on purpose. Creative Cloud still
# needs DXVK prefix-wide (dxgi.enableDummyCompositionSwapchain, see setup.sh),
# so do NOT make this a global override.
#
# Do NOT install vkd3d-proton to "improve" D3D12 here. It does report
# ShaderModel 6.2 + native fp16 (which Camera Raw's ML models want), but it
# makes Lightroom unusable: paired with DXVK the app deadlocks (~190 threads
# blocked on one critical section), and paired with wined3d it exits during
# startup. Verified on wine 11.8 / vkd3d-proton 3.0.1. See KNOWN_ISSUES.md.

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

LD_PRELOAD= \
DXVK_CONFIG_FILE="$REPO_DIR/wineprefix/dxvk.conf" \
WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-d3d11,dxgi,d3d10core=b}" \
WINEPREFIX="$REPO_DIR/wineprefix" \
WINEARCH=win64 \
WINEDEBUG="${WINEDEBUG:--all,err+all,fixme-all}" \
DISPLAY="${DISPLAY:-:0}" \
exec "${WINE:-wine}" "C:\\Program Files\\Adobe\\Adobe Lightroom CC\\lightroom.exe" "$@"
