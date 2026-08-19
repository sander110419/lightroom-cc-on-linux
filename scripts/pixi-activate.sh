# pixi-activate.sh — sourced by pixi on env activation. Not executable.
#
# Points every wine entry point at the repo-local tarball build from
# scripts/fetch-tools.sh, so nothing depends on a system-wide wine install.

_LR_ROOT="${PIXI_PROJECT_ROOT:-$(cd "${CONDA_PREFIX:-.}/../../.." && pwd)}"

# tools/wine/bin first so `wine`, `wineserver`, `wineboot` and `winepath` all
# resolve to the pinned build (setup.sh calls `winepath` unqualified).
export PATH="$_LR_ROOT/tools/wine/bin:$_LR_ROOT/tools/bin:$PATH"

export WINE="$_LR_ROOT/tools/wine/bin/wine"
export WINESERVER="$_LR_ROOT/tools/wine/bin/wineserver"
export WINETRICKS="$_LR_ROOT/tools/bin/winetricks"

export WINEPREFIX="$_LR_ROOT/wineprefix"
export WINEARCH=win64
export WINEDEBUG="${WINEDEBUG:--all,err+all,fixme-all}"
export DXVK_CONFIG_FILE="$_LR_ROOT/wineprefix/dxvk.conf"

# Keep winetricks' download cache in the repo instead of ~/.cache, so the
# whole install really is one deletable directory.
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$_LR_ROOT/.cache}"

unset _LR_ROOT
