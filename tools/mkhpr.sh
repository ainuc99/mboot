#!/bin/sh
# Assemble MBT.HPR: GPT disk with a single FAT32 ESP holding mboot.efi,
# /grub/{grub.cfg,vd.cfg,windows-iso.cfg,grubenv}, /mboot/{initrd.cpio,version,tools/*}.
# Usage: mkhpr.sh <data-partuuid> <iso-filename> [out.hpr] [debug] [ostype]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
PARTUUID=${1:?data partition PARTUUID}
VDISK=${2:?ISO filename}
OUT=${3:-$BUILD/MBT.HPR}
DEBUG=${4:-0}
OSTYPE=${5:-linux}
ESP_MB=${ESP_MB:-7}
HPR_MB=${HPR_MB:-8}
ESP_START=${ESP_START:-128}
MBOOT_EFI=${MBOOT_EFI:-$BUILD/mboot.efi}
MBOOT_EFI_IA32=${MBOOT_EFI_IA32:-$BUILD/mboot-ia32.efi}
MBOOT_EFI_AA64=${MBOOT_EFI_AA64:-$BUILD/mboot-aa64.efi}

[ -f "$MBOOT_EFI" ] || { echo "missing mboot EFI: $MBOOT_EFI" >&2; exit 1; }
[ -f "$MBOOT_EFI_IA32" ] || { echo "missing IA32 EFI: $MBOOT_EFI_IA32" >&2; exit 1; }
[ -f "$MBOOT_EFI_AA64" ] || { echo "missing AA64 EFI: $MBOOT_EFI_AA64" >&2; exit 1; }

ESP="$BUILD/esp.img"
rm -f "$ESP" "$OUT"
truncate -s "${ESP_MB}M" "$ESP"
if [ "$ESP_MB" -ge 32 ]; then
  FAT_OPTS="-F 32"
else
  # 小 ESP（约 7MB）：FAT16 + 1KB 簇，避免默认簇导致簇数不足 4085
  FAT_OPTS="-F 16 -s 2"
fi
mkfs.vfat $FAT_OPTS -n MBOOT "$ESP" >/dev/null
mmd -i "$ESP" ::/EFI ::/EFI/BOOT ::/grub \
    ::/grub/x86_64-efi ::/grub/i386-efi ::/grub/arm64-efi ::/mboot
mmd -i "$ESP" ::/mboot/tools ::/mboot/tools/wimboot-v2.8.0-1 \
    ::/mboot/tools/mountiso ::/mboot/tools/windows
mcopy -i "$ESP" "$MBOOT_EFI" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$ESP" "$MBOOT_EFI_IA32" ::/EFI/BOOT/BOOTIA32.EFI
mcopy -i "$ESP" "$MBOOT_EFI_AA64" ::/EFI/BOOT/BOOTAA64.EFI
mcopy -i "$ESP" "$BUILD/grub/grub-core/udf.mod" ::/grub/x86_64-efi/udf.mod
mcopy -i "$ESP" "$BUILD/grub-ia32/grub-core/udf.mod" ::/grub/i386-efi/udf.mod
mcopy -i "$ESP" "$BUILD/grub-aa64/grub-core/udf.mod" ::/grub/arm64-efi/udf.mod
mcopy -i "$ESP" "$ROOT/hpr/grub/grub.cfg" ::/grub/grub.cfg
mcopy -i "$ESP" "$ROOT/hpr/grub/windows-iso.cfg" ::/grub/windows-iso.cfg
mcopy -i "$ESP" "$ROOT/hpr/grub/grubenv" ::/grub/grubenv
mcopy -i "$ESP" "$BUILD/initrd.cpio" ::/mboot/initrd.cpio
mcopy -i "$ESP" "$ROOT/hpr/mboot-initrd/mboot/version" ::/mboot/version
mcopy -i "$ESP" "$ROOT/hpr/tools/wimboot-v2.8.0-1/wimboot.x86_64" \
    ::/mboot/tools/wimboot-v2.8.0-1/wimboot.x86_64
mcopy -i "$ESP" "$ROOT/hpr/tools/mountiso/mountiso64.exe" \
    ::/mboot/tools/mountiso/mountiso64.exe
mcopy -i "$ESP" "$ROOT/hpr/tools/windows/Winpeshl.ini" \
    ::/mboot/tools/windows/Winpeshl.ini

VD=$(mktemp)
printf 'vdir=""\nvdisk="%s"\nvpartuuid="%s"\nvostype="%s"\n' \
  "$VDISK" "$PARTUUID" "$OSTYPE" > "$VD"
if [ "$DEBUG" = "1" ]; then
  printf 'mboot_debug=1\n' >> "$VD"
fi
mcopy -i "$ESP" "$VD" ::/grub/vd.cfg
rm -f "$VD"

truncate -s "${HPR_MB}M" "$OUT"
sgdisk -Z "$OUT" >/dev/null
sgdisk -a 1 -n 1:${ESP_START}:0 -t 1:EF00 -c 1:MBOOT "$OUT" >/dev/null
dd if="$ESP" of="$OUT" bs=512 seek=${ESP_START} conv=notrunc status=none
sync
echo "built: $OUT (vdisk=$VDISK partuuid=$PARTUUID)"