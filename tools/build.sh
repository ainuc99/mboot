#!/bin/sh
# Build patched grub, mboot.efi and the initramfs payload.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
SRC="$ROOT/src/grub"
GB="$BUILD/grub"
mkdir -p "$BUILD" "$GB"

if [ ! -f "$GB/config.status" ]; then
  (cd "$GB" && "$SRC/configure" --target=x86_64 --with-platform=efi \
      --disable-werror --disable-nls --disable-device-mapper \
      --disable-libzfs --disable-sdl --disable-grub-emu-usb)
fi
touch "$SRC/grub-core/extra_deps.lst"
make -C "$GB" -j"$(nproc)"

MODS="normal linux echo test search search_fs_file search_label probe loopback \
configfile loadenv boot halt part_gpt part_msdos fat exfat ntfs udf ext2 iso9660 \
gzio regexp cat read sleep reboot serial terminal gfxterm gfxmenu font png jpeg \
all_video efi_gop efi_uga"
# shellcheck disable=SC2086
"$GB/grub-mkimage" -d "$GB/grub-core" -O x86_64-efi -p /grub \
  -c "$ROOT/hpr/grub/embedded.cfg" -o "$BUILD/mboot.efi" $MODS

chmod 755 "$ROOT/hpr/mboot-initrd/mboot/init" \
          "$ROOT/hpr/mboot-initrd/mboot/common.sh"
(cd "$ROOT/hpr/mboot-initrd" && find . | LC_ALL=C sort \
   | cpio -o -H newc --reproducible) > "$BUILD/initrd.cpio"

echo "built: $BUILD/mboot.efi $BUILD/initrd.cpio"