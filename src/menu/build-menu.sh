#!/bin/bash
# build-menu.sh - Compiles menu-arranque (static ARMv7 binary, musl) with the Bootlin toolchain.
# Linux/WSL:  bash build-menu.sh      -> ../../device/data/local/prstux-menu/menu-arranque
# The repository already includes the compiled binary; this is only needed if you change menu-arranque.c.
# Reproducible: the included binary has SHA-256 f0033dd80933847121ec4a142127e3d2f5721fd211b489d75f76fb42f872bd26.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TCV=armv7-eabihf--musl--stable-2024.05-1
TCDIR=${TCDIR:-$HOME/toolchains}
URL=https://toolchains.bootlin.com/downloads/releases/toolchains/armv7-eabihf/tarballs/$TCV.tar.xz
mkdir -p "$TCDIR"
if [ ! -x "$TCDIR/$TCV/bin/arm-linux-gcc" ]; then
    curl -fL -o "$TCDIR/$TCV.tar.xz" "$URL"
    echo "5b34157a4c9f53064002f12f57c42836cd551c591a4be6a99b3ee201add506aa  $TCDIR/$TCV.tar.xz" | sha256sum -c -
    tar -C "$TCDIR" -xf "$TCDIR/$TCV.tar.xz"
fi
OUT=$HERE/../../device/data/local/prstux-menu/menu-arranque
"$TCDIR/$TCV/bin/arm-linux-gcc" -O2 -Wall -Wextra -static -mcpu=cortex-a8 -mfpu=neon -mfloat-abi=hard \
    -o "$OUT" "$HERE/menu-arranque.c"
"$TCDIR/$TCV/bin/arm-linux-strip" "$OUT"
file "$OUT" 2>/dev/null || true; ls -l "$OUT"
