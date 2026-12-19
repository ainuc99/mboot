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

  rm -f "$BUILD/mboot.signed.efi"
  sbsign --key "$MBOOT_DB_KEY" --cert "$MBOOT_DB_CERT" \
    --output "$BUILD/mboot.signed.efi" "$BUILD/mboot.efi"
  sbverify --cert "$MBOOT_DB_CERT" "$BUILD/mboot.signed.efi"
  EFI="$BUILD/mboot.signed.efi"
else
  EFI="$BUILD/mboot.efi"
fi

MBOOT_EFI="$EFI" "$ROOT/tools/mkhpr.sh" "$PARTUUID" "$VDISK" "$OUT" "$DEBUG" "$OSTYPE"

if [ "$SIGN" = "1" ]; then
  # Verify the copy actually packed into the HPR ESP, not just the source file.
  mcopy -i "$BUILD/esp.img" ::/EFI/BOOT/BOOTX64.EFI "$BUILD/mboot.esp.check.efi"
  sbverify --cert "$MBOOT_DB_CERT" "$BUILD/mboot.esp.check.efi"
  rm -f "$BUILD/mboot.esp.check.efi"
fi

if [ -n "${MBOOT_INSTALL_DIR:-}" ]; then
  cp -f "$OUT" "$MBOOT_INSTALL_DIR/"
  echo "installed: $MBOOT_INSTALL_DIR/$(basename "$OUT")"
fi
echo "built: $OUT"