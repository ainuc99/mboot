#!/bin/sh
# Assemble MBT.HPR: GPT disk with a single FAT32 ESP holding mboot.efi,
# /grub/{grub.cfg,vd.cfg,windows-iso.cfg}, /mboot/{initrd.cpio,version}.
# Usage: mkhpr.sh <data-partuuid> <iso-filename> [out.hpr]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
PARTUUID=${1:?data partition PARTUUID}
VDISK=${2:?ISO filename}
OUT=${3:-$BUILD/MBT.HPR}
DEBUG=${4:-0}
ESP_MB=${ESP_MB:-96}
HPR_MB=${HPR_MB:-160}

ESP="$BUILD/esp.img"
rm -f "$ESP" "$OUT"
truncate -s "${ESP_MB}M" "$ESP"
mkfs.vfat -F 32 -n MBOOT "$ESP" >/dev/null
mmd -i "$ESP" ::/EFI ::/EFI/BOOT ::/grub ::/mboot
mcopy -i "$ESP" "$BUILD/mboot.efi" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$ESP" "$ROOT/hpr/grub/grub.cfg" ::/grub/grub.cfg
mcopy -i "$ESP" "$ROOT/hpr/grub/windows-iso.cfg" ::/grub/windows-iso.cfg
mcopy -i "$ESP" "$BUILD/initrd.cpio" ::/mboot/initrd.cpio
mcopy -i "$ESP" "$ROOT/hpr/mboot-initrd/mboot/version" ::/mboot/version

VD=$(mktemp)
printf 'vdir=""\nvdisk="%s"\nvpartuuid="%s"\nvostype="linux"\n' \
  "$VDISK" "$PARTUUID" > "$VD"
if [ "$DEBUG" = "1" ]; then
  printf 'mboot_debug=1\n' >> "$VD"
fi
mcopy -i "$ESP" "$VD" ::/grub/vd.cfg
rm -f "$VD"

truncate -s "${HPR_MB}M" "$OUT"
sgdisk -Z "$OUT" >/dev/null
sgdisk -n 1:2048:0 -t 1:EF00 -c 1:MBOOT "$OUT" >/dev/null
dd if="$ESP" of="$OUT" bs=512 seek=2048 conv=notrunc status=none
sync
echo "built: $OUT (vdisk=$VDISK partuuid=$PARTUUID)"