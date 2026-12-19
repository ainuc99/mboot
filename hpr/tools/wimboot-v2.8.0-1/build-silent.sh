#!/bin/sh
# Rebuild the silent wimboot fork from the bundled modified source.
# Requires: make, gcc, ld, ar, objcopy (same toolchain as upstream wimboot).
set -eu
cd "$(dirname "$0")"

rm -rf build-src
mkdir build-src
tar -xzf wimboot-v2.8.0-silent-src.tar.gz -C build-src
make -C build-src/src clean >/dev/null 2>&1 || true
make -C build-src/src wimboot.x86_64.unsigned
cp build-src/src/wimboot.x86_64.unsigned wimboot.x86_64
echo "built: $(pwd)/wimboot.x86_64"
sha256sum wimboot.x86_64