#!/bin/sh
# M2/M4 failure cases (R3: report, stop, wait for key; no auto-reboot).
# Usage: run-fail.sh [e02|e04|e08|e11]   (default e02)
#   e02: empty data partition + vdisk="missing.iso" -> GRUB E02, stays waiting
#   e04: Ubuntu ISO on exFAT (initrd has no exfat module) -> wrapper E04
#   e08: vdisk contains a space -> GRUB E08, stays waiting
#   e11: Windows helper without wimboot.x86_64 -> GRUB E11, stays waiting
# Env: HELPER_IMG=... for e11 (default build/helper-win11b.img)
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
CASE=${1:-e02}

case "$CASE" in
e02)
  IMG="$BUILD/fail-e02.img"

  rm -f "$IMG"
  truncate -s 512M "$IMG"
  sgdisk -Z "$IMG" >/dev/null
  sgdisk -n 1:2048:+100M -t 1:EF00 -c 1:MBOOT \
         -n 2:0:0 -t 2:0c00 -c 2:DATA "$IMG" >/dev/null
  LOOP=$(sudo -n losetup --find --show -P "$IMG")
  P2UUID=$(sudo -n blkid -s PARTUUID -o value "${LOOP}p2")

  "$ROOT/tools/build.sh"
  "$ROOT/tools/mkhpr.sh" "$P2UUID" "missing.iso" "$BUILD/MBT.HPR" 1
  sudo -n dd if="$BUILD/esp.img" of="${LOOP}p1" bs=512 conv=notrunc status=none
  sudo -n mkfs.vfat -F 32 -n EMPTY "${LOOP}p2" >/dev/null
  sudo -n losetup -d "$LOOP"

  VARS="$BUILD/OVMF_VARS.fd"
  cp /usr/share/OVMF/OVMF_VARS.fd "$VARS"
  chmod u+w "$VARS"
  rm -f "$BUILD/serial-e02.log"
  rc=0
  timeout 60 qemu-system-x86_64 -machine q35 -m 2048 -smp 2 \
    -accel kvm -cpu host,-vmx \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd \
    -drive if=pflash,format=raw,file="$VARS" \
    -drive if=none,id=disk,format=raw,file="$IMG" \
    -device ide-hd,drive=disk,bootindex=0 \
    -display none -serial file:"$BUILD/serial-e02.log" -no-reboot || rc=$?

  echo "--- E02 failure output ---"
  grep -aE "mboot: fail|press Enter" "$BUILD/serial-e02.log" | tail -5 || true
  grep -aq "fail code=E02" "$BUILD/serial-e02.log"
  grep -aq "press Enter to reboot" "$BUILD/serial-e02.log"
  ! grep -aq "Unknown command" "$BUILD/serial-e02.log"
  # Still waiting at timeout => R3 holds (a reboot would exit QEMU via -no-reboot).
  [ "$rc" = "124" ] || { echo "FAIL e02: qemu exited rc=$rc (auto-reboot?)"; exit 1; }
  echo "PASS e02"
  ;;
e04)
  UB=/mwdev/ISO/ubuntu-26.04.1-desktop-amd64.iso
  rc=0
  EXPECT=E04 E2E_TIMEOUT=${E2E_TIMEOUT:-420} "$ROOT/test/run-e2e.sh" "$UB" exfat || rc=$?
  cp "$BUILD/serial.log" "$BUILD/serial-e04.log"
  grep -aE "fail code=E04" "$BUILD/serial-e04.log" | tail -1 || true
  [ "$rc" = 0 ] || { echo "FAIL e04 (run-e2e rc=$rc)"; exit "$rc"; }
  echo "PASS e04"
  ;;
e08)
  IMG="$BUILD/fail-e08.img"
  rm -f "$IMG"
  truncate -s 512M "$IMG"
  sgdisk -Z "$IMG" >/dev/null
  sgdisk -n 1:2048:+100M -t 1:EF00 -c 1:MBOOT \
         -n 2:0:0 -t 2:0c00 -c 2:DATA "$IMG" >/dev/null
  LOOP=$(sudo -n losetup --find --show -P "$IMG")
  P2UUID=$(sudo -n blkid -s PARTUUID -o value "${LOOP}p2")
  "$ROOT/tools/build.sh"
  "$ROOT/tools/mkhpr.sh" "$P2UUID" "a b.iso" "$BUILD/MBT.HPR" 1
  sudo -n dd if="$BUILD/esp.img" of="${LOOP}p1" bs=512 conv=notrunc status=none
  sudo -n mkfs.vfat -F 32 -n EMPTY "${LOOP}p2" >/dev/null
  sudo -n losetup -d "$LOOP"

  VARS="$BUILD/OVMF_VARS.fd"
  cp /usr/share/OVMF/OVMF_VARS.fd "$VARS"
  chmod u+w "$VARS"
  rm -f "$BUILD/serial-e08.log"
  rc=0
  timeout 60 qemu-system-x86_64 -machine q35 -m 2048 -smp 2 \
    -accel kvm -cpu host,-vmx \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd \
    -drive if=pflash,format=raw,file="$VARS" \
    -drive if=none,id=disk,format=raw,file="$IMG" \
    -device ide-hd,drive=disk,bootindex=0 \
    -display none -serial file:"$BUILD/serial-e08.log" -no-reboot || rc=$?

  echo "--- E08 failure output ---"
  grep -aE "mboot: fail|press Enter" "$BUILD/serial-e08.log" | tail -5 || true
  grep -aq "fail code=E08" "$BUILD/serial-e08.log"
  grep -aq "whitespace" "$BUILD/serial-e08.log"
  grep -aq "press Enter to reboot" "$BUILD/serial-e08.log"
  ! grep -aq "Unknown command" "$BUILD/serial-e08.log"
  [ "$rc" = "124" ] || { echo "FAIL e08: qemu exited rc=$rc (auto-reboot?)"; exit 1; }
  echo "PASS e08"
  ;;
e11)
  HELPER=${HELPER_IMG:-$BUILD/helper-win11b.img}
  [ -f "$HELPER" ] || {
    echo "missing helper image: $HELPER (run test/run-win.sh first)" >&2
    exit 2
  }
  P1="$BUILD/helper-e11-p1.img"
  MOD="$BUILD/helper-e11-p1.mod"
  LOOP=$(sudo -n losetup --find --show -P "$HELPER")
  sudo -n dd if="${LOOP}p1" of="$P1" bs=512 status=none
  sudo -n losetup -d "$LOOP"
  cp "$P1" "$MOD"
  mdel -i "$MOD" ::/mboot/tools/wimboot-v2.8.0-1/wimboot.x86_64
  LOOP=$(sudo -n losetup --find --show -P "$HELPER")
  sudo -n dd if="$MOD" of="${LOOP}p1" bs=512 conv=notrunc status=none
  sudo -n losetup -d "$LOOP"

  restore() {
    LOOP=$(sudo -n losetup --find --show -P "$HELPER")
    sudo -n dd if="$P1" of="${LOOP}p1" bs=512 conv=notrunc status=none
    sudo -n losetup -d "$LOOP"
  }
  trap restore EXIT

  VARS="$BUILD/OVMF_VARS.fd"
  cp /usr/share/OVMF/OVMF_VARS.fd "$VARS"
  chmod u+w "$VARS"
  rm -f "$BUILD/serial-e11.log"
  rc=0
  timeout 60 qemu-system-x86_64 -machine q35 -m 2048 -smp 2 \
    -accel kvm -cpu host,-vmx \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd \
    -drive if=pflash,format=raw,file="$VARS" \
    -drive if=none,id=helper,format=raw,file="$HELPER" \
    -device ide-hd,drive=helper,bootindex=0 \
    -display none -serial file:"$BUILD/serial-e11.log" -no-reboot || rc=$?

  echo "--- E11 failure output ---"
  grep -aE "mboot: fail|press Enter" "$BUILD/serial-e11.log" | tail -5 || true
  grep -aq "fail code=E11" "$BUILD/serial-e11.log"
  grep -aq "wimboot.x86_64" "$BUILD/serial-e11.log"
  grep -aq "press Enter to reboot" "$BUILD/serial-e11.log"
  ! grep -aq "Unknown command" "$BUILD/serial-e11.log"
  [ "$rc" = "124" ] || { echo "FAIL e11: qemu exited rc=$rc (auto-reboot?)"; exit 1; }
  restore
  trap - EXIT
  echo "PASS e11"
  ;;
*)
  echo "usage: $0 [e02|e04|e08|e11]" >&2
  exit 2
  ;;
esac