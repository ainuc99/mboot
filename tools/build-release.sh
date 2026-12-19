#!/bin/sh
# Build, sign (optional) and pack MBT.HPR.
# Signing signs mboot.efi inside the HPR ESP; the HPR container itself is not signed.
# Usage: build-release.sh [partuuid] [vdisk] [out.hpr] [debug] [ostype]
# Env:
#   MBOOT_SIGN=1            sign mboot.efi (default); 0 = unsigned test build
#   MBOOT_DB_KEY=...        DB private key (required when MBOOT_SIGN=1)
#   MBOOT_DB_CERT=...       DB certificate (required when MBOOT_SIGN=1)
#   MBOOT_INSTALL_DIR=...   optional directory to copy the finished HPR into
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
PARTUUID=${1:-00000000-0000-0000-0000-000000000000}
VDISK=${2:-Win10.iso}
OUT=${3:-$BUILD/MBT.HPR}
DEBUG=${4:-0}
OSTYPE=${5:-windows}
SIGN=${MBOOT_SIGN:-1}

"$ROOT/tools/build.sh"

if [ "$SIGN" = "1" ]; then
  : "${MBOOT_DB_KEY:?set MBOOT_DB_KEY to the DB private key}"
  : "${MBOOT_DB_CERT:?set MBOOT_DB_CERT to the DB certificate}"
  [ -f "$MBOOT_DB_KEY" ]  || { echo "missing key: $MBOOT_DB_KEY" >&2; exit 1; }
  [ -f "$MBOOT_DB_CERT" ] || { echo "missing cert: $MBOOT_DB_CERT" >&2; exit 1; }
  command -v sbsign  >/dev/null 2>&1 || { echo "missing sbsign" >&2; exit 1; }
  command -v sbverify >/dev/null 2>&1 || { echo "missing sbverify" >&2; exit 1; }

  sign_one() {
    src=$1 out=$2
    rm -f "$out"
    sbsign --key "$MBOOT_DB_KEY" --cert "$MBOOT_DB_CERT" \
      --output "$out" "$src"
    sbverify --cert "$MBOOT_DB_CERT" "$out"
  }
  sign_one "$BUILD/mboot.efi"       "$BUILD/mboot.signed.efi"
  sign_one "$BUILD/mboot-ia32.efi"  "$BUILD/mboot-ia32.signed.efi"
  sign_one "$BUILD/mboot-aa64.efi"  "$BUILD/mboot-aa64.signed.efi"
  EFI="$BUILD/mboot.signed.efi"
  EFI_IA32="$BUILD/mboot-ia32.signed.efi"
  EFI_AA64="$BUILD/mboot-aa64.signed.efi"
else
  EFI="$BUILD/mboot.efi"
  EFI_IA32="$BUILD/mboot-ia32.efi"
  EFI_AA64="$BUILD/mboot-aa64.efi"
fi

MBOOT_EFI="$EFI" MBOOT_EFI_IA32="$EFI_IA32" MBOOT_EFI_AA64="$EFI_AA64" \
  "$ROOT/tools/mkhpr.sh" "$PARTUUID" "$VDISK" "$OUT" "$DEBUG" "$OSTYPE"

if [ "$SIGN" = "1" ]; then
  # Verify the copies actually packed into the HPR ESP, not just the source files.
  for pair in "BOOTX64.EFI:mboot" "BOOTIA32.EFI:mboot-ia32" "BOOTAA64.EFI:mboot-aa64"; do
    name=${pair%%:*}; stem=${pair##*:}
    mcopy -i "$BUILD/esp.img" "::/EFI/BOOT/$name" "$BUILD/$stem.esp.check.efi"
    sbverify --cert "$MBOOT_DB_CERT" "$BUILD/$stem.esp.check.efi"
    rm -f "$BUILD/$stem.esp.check.efi"
  done
fi

if [ -n "${MBOOT_INSTALL_DIR:-}" ]; then
  cp -f "$OUT" "$MBOOT_INSTALL_DIR/"
  echo "installed: $MBOOT_INSTALL_DIR/$(basename "$OUT")"
fi
echo "built: $OUT"