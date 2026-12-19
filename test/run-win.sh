#!/bin/sh
# M4 Windows wimboot e2e (two disks):
#   disk 0 = blank target (default 80G), Windows Setup may partition it
#   disk 1 = helper disk (GPT p1 ESP + p2 NTFS holding the ISO), booted via bootindex
# Usage: run-win.sh [iso] [target-gb]
# Env:
#   HELPER_IMG=path   reuse an existing helper disk
#   REBUILD_HELPER=1  force rebuild even if HELPER_IMG exists
#   WIN_GUI=1         show a GTK window (otherwise headless + screendumps)
#   WIN_TIMEOUT=240   QEMU timeout seconds
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD="$ROOT/build"
ISO=${1:-/mwdev/ISO/zh-cn_windows_11_business_editions_version_26h2_x64_dvd_74d48a06.iso}
TARGET_GB=${2:-80}
HELPER=${HELPER_IMG:-$BUILD/helper-win.img}
TARGET=${TARGET_IMG:-$BUILD/target-win.img}
STAMP="$HELPER.stamp"
MON="$BUILD/win-mon.sock"
SERIAL="$BUILD/serial-win.log"

if [ ! -f "$ISO" ]; then
  echo "missing ISO: $ISO" >&2
  exit 2
fi

want="$ISO|$(stat -c%s "$ISO")"
have=$(cat "$STAMP" 2>/dev/null || true)
if [ "${REBUILD_HELPER:-0}" = 1 ] || [ ! -f "$HELPER" ] || [ "$want" != "$have" ]; then
  echo "=== building helper: $HELPER"
  "$ROOT/tools/build.sh"
  SZ=$(( $(stat -c%s "$ISO") / 1048576 * 105 / 100 + 512 ))
  rm -f "$HELPER"
  truncate -s "${SZ}M" "$HELPER"
  sgdisk -Z "$HELPER" >/dev/null
  sgdisk -n 1:2048:+100M -t 1:EF00 -c 1:MBOOT \
         -n 2:0:0 -t 2:0700 -c 2:ISO "$HELPER" >/dev/null
  LOOP=$(sudo -n losetup --find --show -P "$HELPER")
  trap 'sudo -n umount /mnt/mboot-data 2>/dev/null || true; \
        sudo -n losetup -d "$LOOP" 2>/dev/null || true' EXIT
  P2UUID=$(sudo -n blkid -s PARTUUID -o value "${LOOP}p2")
  "$ROOT/tools/mkhpr.sh" "$P2UUID" "$(basename "$ISO")" \
    "$BUILD/MBT.HPR" 1 windows >/dev/null
  sudo -n dd if="$BUILD/esp.img" of="${LOOP}p1" bs=512 conv=notrunc status=none
  sudo -n mkfs.ntfs -F -Q -L MBOOTDATA "${LOOP}p2" >/dev/null
  sudo -n mkdir -p /mnt/mboot-data
  sudo -n mount "${LOOP}p2" /mnt/mboot-data
  sudo -n cp "$ISO" /mnt/mboot-data/
  sudo -n umount /mnt/mboot-data
  sudo -n losetup -d "$LOOP"
  trap - EXIT
  echo "$want" > "$STAMP"
fi

echo "=== target: $TARGET (${TARGET_GB}G)"
rm -f "$TARGET"
truncate -s "${TARGET_GB}G" "$TARGET"

cp /usr/share/OVMF/OVMF_VARS.fd "$BUILD/OVMF_VARS.fd"
chmod u+w "$BUILD/OVMF_VARS.fd"
rm -f "$SERIAL" "$MON" "$BUILD"/win-[0-9]*.ppm

if [ "${WIN_GUI:-0}" = 1 ]; then
  DISP="-vga std -display gtk"
else
  DISP="-display none"
fi

shot() {
  python3 - "$1" "$MON" <<'EOF'
import os, socket, sys, time
path, mon = sys.argv[1], sys.argv[2]
if not os.path.exists(mon):
    raise SystemExit(0)
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(mon)
s.sendall(('screendump %s\n' % path).encode())
time.sleep(1)
s.close()
EOF
}

( sleep 60;  shot "$BUILD/win-060.ppm" || true
  sleep 60;  shot "$BUILD/win-120.ppm" || true
  sleep 60;  shot "$BUILD/win-180.ppm" || true ) &
SPID=$!

set +e
timeout "${WIN_TIMEOUT:-240}" qemu-system-x86_64 -name 'mboot Win11 Setup' \
  -machine q35 -m 4096 -smp 2 -accel kvm -cpu host,-vmx \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE.fd \
  -drive if=pflash,format=raw,file="$BUILD/OVMF_VARS.fd" \
  -drive if=none,id=target,format=raw,file="$TARGET" \
  -device ide-hd,drive=target,bus=ide.0 \
  -drive if=none,id=helper,format=raw,file="$HELPER" \
  -device ide-hd,drive=helper,bus=ide.1,bootindex=0 \
  $DISP -serial file:"$SERIAL" -monitor "unix:$MON,server,nowait" -no-reboot
RC=$?
set -e
kill "$SPID" 2>/dev/null || true
wait "$SPID" 2>/dev/null || true

echo "=== serial ($RC) ==="
grep -aE "wimboot v|Loading files|fail code|error:" "$SERIAL" | tail -10 || true

ok=1
grep -aq "wimboot v2.8.0" "$SERIAL" || { echo "FAIL: wimboot banner missing"; ok=0; }
grep -aq "Loading files" "$SERIAL" || { echo "FAIL: boot.wim loading missing"; ok=0; }
HLOOP=$(sudo -n losetup --find --show -P "$HELPER")
sudo -n dd if="${HLOOP}p1" of="$BUILD/helper-p1.check" bs=512 status=none
sudo -n losetup -d "$HLOOP"
if ! mdir -i "$BUILD/helper-p1.check" -/ ::/grub >/dev/null 2>&1; then
  echo "FAIL: helper ESP damaged"
  ok=0
fi
if [ "$ok" = 0 ]; then
  exit 1
fi
echo "PASS win (screenshots: build/win-*.ppm)"