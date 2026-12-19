#!/bin/sh
# Build patched grub for X64/IA32/AARCH64, mboot EFIs and the initramfs payload.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
SRC="$ROOT/src/grub"
GB="$BUILD/grub"
GB32="$BUILD/grub-ia32"
GB64="$BUILD/grub-aa64"
BUILD_TRIPLE=$(gcc -dumpmachine)
mkdir -p "$BUILD" "$GB" "$GB32" "$GB64"

COMMON_OPTS="--with-platform=efi --disable-werror --disable-nls \
--disable-device-mapper --disable-libzfs --disable-sdl --disable-grub-emu-usb"

touch "$SRC/grub-core/extra_deps.lst"

# X64 (host compiler)
if [ ! -f "$GB/config.status" ]; then
  (cd "$GB" && "$SRC/configure" --target=x86_64 $COMMON_OPTS)
fi
make -C "$GB" -j"$(nproc)"

# IA32: keep host tools on x86_64, compile target with gcc -m32.
if ! printf 'int main(void){return 0;}\n' | gcc -m32 -x c - -o /tmp/mboot-m32-test 2>/dev/null; then
  echo "missing 32-bit gcc support (gcc -m32)" >&2
  exit 1
fi
rm -f /tmp/mboot-m32-test
if [ ! -f "$GB32/config.status" ]; then
  (cd "$GB32" && "$SRC/configure" --build="$BUILD_TRIPLE" --host="$BUILD_TRIPLE" \
    --target=i386 $COMMON_OPTS \
    TARGET_CC='gcc -m32' TARGET_OBJCOPY=objcopy TARGET_STRIP=strip \
    TARGET_NM=nm TARGET_RANLIB=ranlib)
fi
make -C "$GB32" -j"$(nproc)"

# AARCH64: cross compiler; host tools remain x86_64.
command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 || {
  echo "missing aarch64-linux-gnu-gcc" >&2
  exit 1
}
if [ ! -f "$GB64/config.status" ]; then
  (cd "$GB64" && "$SRC/configure" --build="$BUILD_TRIPLE" --host="$BUILD_TRIPLE" \
    --target=aarch64-linux-gnu $COMMON_OPTS \
    TARGET_CC=aarch64-linux-gnu-gcc \
    TARGET_OBJCOPY=aarch64-linux-gnu-objcopy \
    TARGET_STRIP=aarch64-linux-gnu-strip \
    TARGET_NM=aarch64-linux-gnu-nm \
    TARGET_RANLIB=aarch64-linux-gnu-ranlib)
fi
make -C "$GB64" -j"$(nproc)"

MODS_COMMON="normal linux echo test search search_fs_file search_label probe loopback \
configfile loadenv boot halt part_gpt part_msdos fat exfat ntfs ext2 iso9660 \
gzio regexp cat read sleep reboot serial terminal gfxterm gfxmenu font png jpeg \
all_video efi_gop"
MODS_X86="$MODS_COMMON efi_uga"

# shellcheck disable=SC2086
"$GB/grub-mkimage" -d "$GB/grub-core" -O x86_64-efi -p /grub \
  -c "$ROOT/hpr/grub/embedded.cfg" -o "$BUILD/mboot.efi" $MODS_X86
# shellcheck disable=SC2086
"$GB32/grub-mkimage" -d "$GB32/grub-core" -O i386-efi -p /grub \
  -c "$ROOT/hpr/grub/embedded.cfg" -o "$BUILD/mboot-ia32.efi" $MODS_X86
# shellcheck disable=SC2086
"$GB64/grub-mkimage" -d "$GB64/grub-core" -O arm64-efi -p /grub \
  -c "$ROOT/hpr/grub/embedded.cfg" -o "$BUILD/mboot-aa64.efi" $MODS_COMMON

chmod 755 "$ROOT/hpr/mboot-initrd/mboot/init" \
          "$ROOT/hpr/mboot-initrd/mboot/common.sh"
(cd "$ROOT/hpr/mboot-initrd" && find . | LC_ALL=C sort \
   | cpio -o -H newc --reproducible) > "$BUILD/initrd.cpio"

echo "built: $BUILD/mboot.efi $BUILD/mboot-ia32.efi $BUILD/mboot-aa64.efi $BUILD/initrd.cpio"