#!/bin/sh
# mboot initramfs common helpers (POSIX sh).  Sourced by /mboot/init.

MBOOT_MNT=/tmp/mboot-src
MBOOT_PROBE=/tmp/mboot-probe

mboot_log() {
  echo "mboot: $*" > /dev/kmsg 2>/dev/null
  echo "mboot: $*" > /dev/console 2>/dev/null
}

mboot_cmdline_get() {
  _key="$1"; _val=""
  for _t in $(cat /proc/cmdline); do
    case "$_t" in
      "$_key"=*) _val=${_t#*=} ;;
    esac
  done
  printf '%s' "$_val"
}

mboot_bootstrap() {
  export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
  mkdir -p /dev /proc /sys /tmp /run "$MBOOT_MNT" "$MBOOT_PROBE" 2>/dev/null
  mount -t devtmpfs devtmpfs /dev 2>/dev/null
  mount -t sysfs sysfs /sys 2>/dev/null
  mount -t proc proc /proc 2>/dev/null
}

mboot_fail() {
  _code="$1"; _detail="$2"
  mboot_log "fail code=$_code detail=$_detail"
  echo "mboot: boot failed ($_code) $_detail" > /dev/console 2>/dev/null
  echo "mboot: 启动失败（$_code）$_detail，按回车重启" > /dev/console 2>/dev/null
  while :; do
    read -r _ < /dev/console && break
    sleep 1
  done
  reboot -f 2>/dev/null || systemctl reboot -f 2>/dev/null || echo b > /proc/sysrq-trigger
  while :; do sleep 60; done
}

mboot_ensure_loop() {
  [ -e /sys/module/loop ] && { mboot_log "evt=loop tier=1"; return 0; }
  modprobe loop 2>/dev/null && { mboot_log "evt=loop tier=2"; return 0; }
  for _m in /lib/modules/"$(uname -r)"/kernel/drivers/block/loop.ko \
            /usr/lib/modules/"$(uname -r)"/kernel/drivers/block/loop.ko; do
    [ -f "$_m" ] && insmod "$_m" 2>/dev/null && { mboot_log "evt=loop tier=2"; return 0; }
  done
  mboot_fail E03 "loop unavailable"
}

mboot_ensure_fs() {
  _t="$1"
  modprobe "$_t" 2>/dev/null && return 0
  for _m in /lib/modules/"$(uname -r)"/kernel/fs/"$_t"/"$_t".ko \
            /usr/lib/modules/"$(uname -r)"/kernel/fs/"$_t"/"$_t".ko; do
    [ -f "$_m" ] && insmod "$_m" 2>/dev/null && return 0
  done
  return 1
}

mboot_fs_types() {
  case "$1" in
    ntfs) echo "ntfs3 ntfs" ;;
    *) echo "$1" ;;
  esac
}

mboot_mount_fuse_ro() {
  _fdev="$1"; _fmnt="$2"; _ftype="$3"
  [ "$_ftype" = "ntfs" ] || return 1
  modprobe fuse 2>/dev/null
  [ -e /dev/fuse ] || return 1
  for _fh in /sbin/mount.ntfs /usr/sbin/mount.ntfs /usr/bin/ntfs-3g; do
    [ -x "$_fh" ] || continue
    "$_fh" -o ro "$_fdev" "$_fmnt" 2>/dev/null && { mboot_log "evt=fs type=ntfs-3g"; return 0; }
  done
  return 1
}

mboot_mount_source() {
  _dev="$1"; _mnt="$2"
  _type=$(blkid -o value -s TYPE "$_dev" 2>/dev/null)
  [ -n "$_type" ] || mboot_fail E04 "unknown fs on $_dev"
  for _t in $(mboot_fs_types "$_type"); do
    mboot_ensure_fs "$_t" || continue
    mount -t "$_t" -o ro "$_dev" "$_mnt" 2>/dev/null && { mboot_log "evt=fs type=$_t"; return 0; }
  done
  mboot_mount_fuse_ro "$_dev" "$_mnt" "$_type" && return 0
  mboot_fail E04 "mount $_type on $_dev failed"
}

mboot_wait_device() {
  _uuid="$1"; _tries="${2:-20}"; _i=0
  [ -n "$_uuid" ] || return 0
  while [ "$_i" -lt "$_tries" ]; do
    _d=$(blkid -U "$_uuid" 2>/dev/null)
    [ -n "$_d" ] && { printf '%s' "$_d"; return 0; }
    if [ -e "/dev/disk/by-uuid/$_uuid" ]; then
      readlink -f "/dev/disk/by-uuid/$_uuid" 2>/dev/null && return 0
    fi
    sleep 0.5; _i=$((_i + 1))
  done
  return 0
}

mboot_wait_block() {
  _tries="${1:-40}"; _i=0
  while [ "$_i" -lt "$_tries" ]; do
    for _d in /sys/class/block/*; do
      _n=${_d##*/}
      case "$_n" in loop*|ram*|fd*|sr*|zram*) continue ;; esac
      [ -b "/dev/$_n" ] && return 0
    done
    sleep 0.5; _i=$((_i + 1))
  done
  return 1
}

# On real hardware the distro initramfs's udev has not run yet when this
# rdinit wrapper executes.  Systemd-udevd coldplug loads the actual controller
# driver by modalias (VMD, USB UAS, RAID, MMC, ...), then we stop udevd so the
# distro's own init can start it normally later.
mboot_udev_coldplug() {
  _ua=""; _ud=""
  for _p in /usr/bin/udevadm /bin/udevadm /sbin/udevadm /usr/sbin/udevadm; do
    [ -x "$_p" ] && { _ua="$_p"; break; }
  done
  for _p in /usr/lib/systemd/systemd-udevd /lib/systemd/systemd-udevd \
            /sbin/udevd /usr/sbin/udevd; do
    [ -x "$_p" ] && { _ud="$_p"; break; }
  done
  if [ -z "$_ua" ] || [ -z "$_ud" ]; then
    mboot_log "evt=udev unavailable"
    return 1
  fi
  [ -w /sys/kernel/uevent_helper ] && echo > /sys/kernel/uevent_helper 2>/dev/null
  SYSTEMD_LOG_LEVEL=warning "$_ud" --daemon --resolve-names=never >/dev/null 2>&1
  _i=0
  while [ "$_i" -lt 30 ]; do
    [ -S /run/udev/control ] && break
    sleep 0.1; _i=$((_i + 1))
  done
  if [ ! -S /run/udev/control ]; then
    mboot_log "evt=udev start failed"
    return 1
  fi
  "$_ua" trigger --type=subsystems --action=add 2>/dev/null
  "$_ua" trigger --type=devices --action=add 2>/dev/null
  "$_ua" settle --timeout=15 2>/dev/null
  "$_ua" control --exit 2>/dev/null
  _i=0
  while [ "$_i" -lt 30 ] && [ -S /run/udev/control ]; do
    sleep 0.1; _i=$((_i + 1))
  done
  if [ -S /run/udev/control ]; then
    for _p in /proc/[0-9]*; do
      [ "$(cat "$_p/comm" 2>/dev/null)" = "systemd-udevd" ] && \
        kill -TERM "${_p##*/}" 2>/dev/null
    done
    sleep 0.5
  fi
  mboot_log "evt=udev coldplug done"
  return 0
}

mboot_diag() {
  _list=""
  for _d in /sys/class/block/*; do
    _n=${_d##*/}
    case "$_n" in loop*|ram*|fd*|sr*|zram*) continue ;; esac
    _list="$_list $_n"
  done
  mboot_log "evt=diag blocks=${_list# } uuid=$1 iso=$2"
  for _n in $_list; do
    [ -b "/dev/$_n" ] || continue
    _t=$(blkid -o value -s TYPE "/dev/$_n" 2>/dev/null)
    [ -n "$_t" ] || continue
    _u=$(blkid -o value -s UUID "/dev/$_n" 2>/dev/null)
    mboot_log "evt=diag dev=/dev/$_n type=$_t uuid=$_u"
  done
}

mboot_scan_by_file() {
  _path="$1"; _missing=""
  for _d in /sys/class/block/*; do
    _n=${_d##*/}
    case "$_n" in loop*|ram*|fd*|sr*) continue ;; esac
    [ -b "/dev/$_n" ] || continue
    _type=$(blkid -o value -s TYPE "/dev/$_n" 2>/dev/null)
    if [ -n "$_type" ]; then
      _types=$(mboot_fs_types "$_type")
      _ok=0
      for _t in $_types; do
        mboot_ensure_fs "$_t" >/dev/null 2>&1 && { _ok=1; break; }
      done
      if [ "$_ok" != 1 ]; then
        if mboot_mount_fuse_ro "/dev/$_n" "$MBOOT_PROBE" "$_type"; then
          if [ -f "$MBOOT_PROBE$_path" ]; then
            mboot_log "evt=scan hit dev=/dev/$_n type=ntfs-3g"
            umount "$MBOOT_PROBE" 2>/dev/null
            printf '%s' "/dev/$_n"; return 0
          fi
          umount "$MBOOT_PROBE" 2>/dev/null
        else
          _missing="$_type"
        fi
        continue
      fi
    else
      _types="ext4 vfat exfat ntfs3 ntfs"
    fi
    for _t in $_types; do
      mboot_ensure_fs "$_t" >/dev/null 2>&1 || continue
      mount -t "$_t" -o ro "/dev/$_n" "$MBOOT_PROBE" 2>/dev/null || continue
      if [ -f "$MBOOT_PROBE$_path" ]; then
        mboot_log "evt=scan hit dev=/dev/$_n type=$_t"
        umount "$MBOOT_PROBE" 2>/dev/null
        printf '%s' "/dev/$_n"; return 0
      fi
      umount "$MBOOT_PROBE" 2>/dev/null
    done
  done
  [ -n "$_missing" ] && mboot_fail E04 "fs module missing: $_missing"
  return 0
}

mboot_attach_iso() {
  _mnt="$1"; _path="$2"
  _f="${_mnt}${_path}"
  [ -f "$_f" ] || mboot_fail E02 "iso missing $_f"
  [ -e /dev/loop7 ] || mknod /dev/loop7 b 7 7 2>/dev/null
  [ -e /dev/loop7 ] || mboot_fail E03 "no /dev/loop7"
  losetup -r /dev/loop7 "$_f" 2>/dev/null || mboot_fail E05 "losetup failed"
  mboot_log "evt=loop_ready dev=/dev/loop7"
}

mboot_main() {
  _iso=$(mboot_cmdline_get mboot.iso)
  [ -n "$_iso" ] || { mboot_log "evt=rdinit_skip"; return 0; }
  _uuid=$(mboot_cmdline_get mboot.fs_uuid)
  _fam=$(mboot_cmdline_get mboot.family)
  mboot_log "evt=rdinit_start family=$_fam"

  # Storage drivers may be modules loaded later by udev (e.g. Ubuntu casper);
  # preload common ones, then use a bounded udev coldplug if needed for real
  # hardware controllers (VMD, USB UAS, RAID, MMC, ...).
  for _m in ahci libahci ata_piix ata_generic sd_mod scsi_mod \
            usb-storage uas xhci_pci xhci_hcd xhci_pci_renesas \
            ehci_pci ehci_hcd ohci_pci uhci_hcd \
            vmd nvme nvme_core virtio_blk virtio_pci virtio_scsi \
            megaraid_sas mpt3sas smartpqi hpsa isci pm80xx aacraid \
            sdhci sdhci_pci sdhci_acpi mmc_core mmc_block rtsx_pci_sdmmc; do
    modprobe "$_m" 2>/dev/null
  done

  mboot_ensure_loop
  _dev=""
  if [ -n "$_uuid" ]; then
    _dev=$(mboot_wait_device "$_uuid" 8)
  else
    _dev=$(mboot_scan_by_file "$_iso")
  fi
  if [ -z "$_dev" ]; then
    mboot_udev_coldplug
    if [ -n "$_uuid" ]; then
      _dev=$(mboot_wait_device "$_uuid" 60)
    fi
    if [ -z "$_dev" ]; then
      mboot_wait_block 40
      _dev=$(mboot_scan_by_file "$_iso")
    fi
  fi
  [ -n "$_dev" ] || { mboot_diag "$_uuid" "$_iso"; mboot_fail E12 "partition not found"; }
  mboot_mount_source "$_dev" "$MBOOT_MNT"
  mboot_attach_iso "$MBOOT_MNT" "$_iso"
  umount "$MBOOT_MNT" 2>/dev/null
  mboot_log "evt=rdinit_done"
}