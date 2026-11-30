#!/bin/sh
set -e

SLOT_SUFFIX=$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline | head -n1 | cut -d= -f2)
[ -z "$SLOT_SUFFIX" ] && SLOT_SUFFIX="_a"

BY_NAME="/dev/block/platform/soc/1d84000.ufshc/by-name"
[ -d "$BY_NAME" ] || BY_NAME="/dev/block/bootdevice/by-name"

mount_if_needed() {
  SRC="$1"
  DST="$2"
  OPTS="$3"
  if [ -e "$SRC" ] && ! mountpoint -q "$DST"; then
    mkdir -p "$DST"
    mount -o "$OPTS" "$SRC" "$DST"
  fi
}

# 方案 A：物理静态 A/B 分区挂载（含 vendor、modem、dsp、bluetooth 与只读/安全上下文 persist）
mount_if_needed "${BY_NAME}/vendor${SLOT_SUFFIX}" "/vendor" "ro,barrier=1"
mount_if_needed "${BY_NAME}/modem${SLOT_SUFFIX}" "/vendor/firmware_mnt" "ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337"
mount_if_needed "${BY_NAME}/dsp${SLOT_SUFFIX}" "/vendor/dsp" "ro,nosuid,nodev,barrier=1"
mount_if_needed "${BY_NAME}/bluetooth${SLOT_SUFFIX}" "/vendor/bt_firmware" "ro,shortname=lower,uid=1002,gid=3002,dmask=227,fmask=337"
mount_if_needed "${BY_NAME}/persist" "/mnt/vendor/persist" "rw,nosuid,nodev,noatime,barrier=1"
