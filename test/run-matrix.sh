#!/bin/sh
# M2 regression matrix: Fedora (dracut), Arch (archiso), Ubuntu (casper).
# Usage: run-matrix.sh [all|fedora|arch|ubuntu]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
SEL=${1:-all}
FED=/mwdev/ISO/Fedora-Workstation-Live-45-1.4.x86_64.iso
ARCH=/mwdev/ISO/archlinux-2026.11.01-x86_64.iso
UB=/mwdev/ISO/ubuntu-26.04.1-desktop-amd64.iso
rc=0

run_case() {
  name=$1; iso=$2; fs=$3; marker=$4
  out="$BUILD/e2e-$name.out"
  log="$BUILD/serial-$name.log"
  echo "=== $name ($fs) ==="
  E2E_TIMEOUT=${E2E_TIMEOUT:-300} "$ROOT/test/run-e2e.sh" "$iso" "$fs" \
    > "$out" 2>&1 || true
  cp "$BUILD/serial.log" "$log" 2>/dev/null || true
  if grep -q "evt=rdinit_done" "$out" && grep -q "$marker" "$log"; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    grep -aE "fail code|Kernel panic|VFS" "$log" | tail -5 || true
    rc=1
  fi
}

case "$SEL" in
  all|fedora) run_case fedora "$FED" fat "localhost-live login:" ;;
esac
case "$SEL" in
  all|arch) run_case arch "$ARCH" fat "archiso login:" ;;
esac
case "$SEL" in
  all|ubuntu) run_case ubuntu "$UB" ext4 "ubuntu login:" ;;
esac
exit $rc