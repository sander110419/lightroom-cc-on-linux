#!/usr/bin/env bash
# build-stubs.sh — compile the stub DLLs with mingw-w64.
#
# Outputs to stubs/binaries/:
#   NDFAPI.DLL
#   wkscli.dll
#   ext-ms-win-uiacore-l1-1-2.dll
#   hnetcfg-stub.dll
#   thumbcache-stub.dll
#   adobe_e26b366d-stub.dll
#
# Idempotent: if the .dll is newer than its .c source, the build is skipped.
#
# Prereqs: x86_64-w64-mingw32-gcc on PATH.
#   Ubuntu/Debian: sudo apt install mingw-w64
#   Fedora:        sudo dnf install mingw64-gcc
#   Arch:          sudo pacman -S mingw-w64-gcc

set -euo pipefail

REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC_DIR="$REPO_DIR/stubs/sources"
OUT_DIR="$REPO_DIR/stubs/binaries"

mkdir -p "$OUT_DIR"

CC=${CC:-x86_64-w64-mingw32-gcc}
CFLAGS="-shared -Wl,--kill-at -nostartfiles -O2 -s"

if ! command -v "$CC" >/dev/null 2>&1; then
  echo "ERROR: $CC not found on PATH."
  echo "  Ubuntu/Debian: sudo apt install mingw-w64"
  echo "  Fedora:        sudo dnf install mingw64-gcc"
  echo "  Arch:          sudo pacman -S mingw-w64-gcc"
  exit 1
fi

build() {
  local src=$1 out=$2
  local libs=$3
  if [ ! -f "$SRC_DIR/$src" ]; then
    echo "ERROR: $SRC_DIR/$src not found"; exit 1
  fi
  if [ -f "$OUT_DIR/$out" ] && [ "$OUT_DIR/$out" -nt "$SRC_DIR/$src" ]; then
    echo "==> $out is up to date"
    return
  fi
  echo "==> Building $out from $src"
  $CC $CFLAGS -o "$OUT_DIR/$out" "$SRC_DIR/$src" $libs
}

build ndfapi.c          "NDFAPI.DLL"                       "-lkernel32"
build wkscli.c          "wkscli.dll"                       "-lkernel32 -lnetapi32"
build uiacore_l1_1_2.c  "ext-ms-win-uiacore-l1-1-2.dll"    "-lkernel32"
build hnetcfg.c         "hnetcfg-stub.dll"                 "-lkernel32 -lole32 -luuid -ladvapi32 -loleaut32"
build thumbcache.c      "thumbcache-stub.dll"              "-lkernel32 -lole32 -luuid -ladvapi32"
build adobe_e26b366d.c  "adobe_e26b366d-stub.dll"          "-lkernel32 -lole32 -luuid -ladvapi32"

echo
echo "==> build-stubs.sh done. Binaries in $OUT_DIR"
ls -la "$OUT_DIR"
