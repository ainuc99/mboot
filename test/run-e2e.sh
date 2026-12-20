#!/bin/sh
# M1/M2 e2e (single-disk): GPT test disk = p1 ESP (mboot.efi + grub + payload)
# + p2 data partition (fat/ext4/exfat) holding the ISO. Boots OVMF directly.
# Usage: run-e2e.sh [iso] [fat|ext4|exfat]
# Env: MBOOT_DEBUG=1 (default), E2E_TIMEOUT=240, EXPECT=pass|E02|E04...
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
ISO=${1:-/mwdev/ISO/Fedora-Workstation-Live-45-1.4.x86_64.iso}
FS=${2:-fat}
IMG="$BUILD/test.img"

SZ=$(( $(stat -c%s "$ISO") / 1048576 * 105 / 100 + 512 ))
rm -f "$IMG"
truncate -s "${SZ}M" "$IMG"
sgdisk -Z "$IMG" >/dev/null
case "$FS" in
  ext4) PT=8300 ;;
  exfat) PT=0700 ;;
  ntfs) PT=0700 ;;
  *) PT=0c00 ;;
esac
sgdisk -n 1:2048:+100M -t 1:EF00 -c 1:MBOOT \
       -n 2:0:0 -t 2:"$PT" -c 2:ISO "$IMG" >/dev/null

LOOP=$(sudo -n losetup --find --show -P "$IMG")
P2UUID=$(sudo -n blkid -s PARTUUID -o value "${LOOP}p2")

"$ROOT/tools/build.sh"
"$ROOT/tools/mkhpr.sh" "$P2UUID" "$(basename "$ISO")" "$BUILD/MBT.HPR" \
  "${MBOOT_DEBUG:-1}" "${MBOOT_OSTYPE:-linux}"
sudo -n dd if="$BUILD/esp.img" of="${LOOP}p1" bs=512 conv=notrunc status=none
case "$FS" in
  ext4) sudo -n mkfs.ext4 -q -F -m 0 -O ^64bit,^metadata_csum,^metadata_csum_seed "${LOOP}p2" ;;
  exfat) sudo -n mkfs.exfat -n MBOOTDATA "${LOOP}p2" >/dev/null ;;
  ntfs) sudo -n mkfs.ntfs -F -Q -L MBOOTDATA "${LOOP}p2" >/dev/null ;;
  *) sudo -n mkfs.vfat -F 32 -n MBOOTDATA "${LOOP}p2" >/dev/null ;;
esac
sudo -n mkdir -p /mnt/mboot-data
sudo -n mount "${LOOP}p2" /mnt/mboot-data
sudo -n cp "$ISO" /mnt/mboot-data/
sudo -n umount /mnt/mboot-data
sudo -n losetup -d "$LOOP"

VARS="$BUILD/OVMF_VARS.fd"
cp /usr/share/OVMF/OVMF_VARS.fd "$VARS"
chmod u+w "$VARS"
rm -f "$BUILD/serial.log"

timeout "${E2E_TIMEOUT:-240}" qemu-system-x86_64 -machine q35 -m 4096 -smp 2 \
  -accel kvm -cpu host,-vmx \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd \
  -drive if=pflash,format=raw,file="$VARS" \
  -drive if=none,id=disk,format=raw,file="$IMG" \
  -device ide-hd,drive=disk,bootindex=0 \
  -display none -serial file:"$BUILD/serial.log" -no-reboot || true

echo "--- mboot / boot events ---"
grep -aE "mboot:|rdinit|loop_ready|dmsquash|Run /|Kernel panic|VFS" \
  "$BUILD/serial.log" | tail -40 || true
echo "--- assert (${EXPECT:-pass}) ---"
if [ "${EXPECT:-pass}" = "pass" ]; then
  grep -aq "evt=rdinit_done" "$BUILD/serial.log"
else
  grep -aq "fail code=${EXPECT}" "$BUILD/serial.log"
fi