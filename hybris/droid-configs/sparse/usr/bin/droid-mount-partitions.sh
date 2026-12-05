#!/bin/sh
# Slot-aware partition mounter for OnePlus 7 Pro (guacamole) Sailfish OS port.
# Static A/B device: all flashable partitions carry _a/_b suffixes; the active
# slot is taken from /proc/cmdline (fallback _a).
# NOTE: no `set -e` on purpose — a failing secondary mount must never abort
# local-fs.target; failures are logged as [warn] and the script still exits 0.

SLOT_SUFFIX=$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline | head -n1 | cut -d= -f2)
[ -z "$SLOT_SUFFIX" ] && SLOT_SUFFIX="_a"

# Settle pending udev events first so the platform by-name symlinks exist.
udevadm settle --timeout=10 2>/dev/null || true

# Wait up to 15s for the by-name directory and the system/vendor partition
# nodes to appear (udev coldplug on first boot can be slow).
_wait=0
while [ "$_wait" -lt 15 ]; do
  BY_NAME="/dev/block/platform/soc/1d84000.ufshc/by-name"
  [ -d "$BY_NAME" ] || BY_NAME="/dev/block/bootdevice/by-name"
  if [ -e "${BY_NAME}/system${SLOT_SUFFIX}" ] && [ -e "${BY_NAME}/vendor${SLOT_SUFFIX}" ]; then
    break
  fi
  sleep 1
  _wait=$((_wait + 1))
done
if [ ! -e "${BY_NAME}/system${SLOT_SUFFIX}" ] || [ ! -e "${BY_NAME}/vendor${SLOT_SUFFIX}" ]; then
  echo "[warn] by-name partition nodes not ready after ${_wait}s: ${BY_NAME} (mounting anyway)" >&2
fi

mount_if_needed() {
  SRC="$1"
  DST="$2"
  OPTS="$3"
  if [ -e "$SRC" ] && ! mountpoint -q "$DST"; then
    mkdir -p "$DST"
    mount -o "$OPTS" "$SRC" "$DST" || echo "[warn] mount failed: $SRC -> $DST" >&2
  fi
}

# Idempotent bind-mount: never double-binds (checked via /proc/mounts).
bind_if_needed() {
  SRC="$1"
  DST="$2"
  if [ -f "$SRC" ] && [ -e "$DST" ] && ! grep -qs " $DST " /proc/mounts; then
    mount --bind "$SRC" "$DST" || echo "[warn] bind mount failed: $SRC -> $DST" >&2
  fi
}

# Slot-aware physical partition mounts (system-as-root + vendor + firmware)
mount_if_needed "${BY_NAME}/system${SLOT_SUFFIX}" "/system_root" "ro,barrier=1"
if [ -d /system_root/system ] && ! mountpoint -q /system; then
  mkdir -p /system
  mount --bind /system_root/system /system
fi
mount_if_needed "${BY_NAME}/vendor${SLOT_SUFFIX}" "/vendor" "ro,barrier=1"
mount_if_needed "${BY_NAME}/modem${SLOT_SUFFIX}" "/vendor/firmware_mnt" "ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337"
mount_if_needed "${BY_NAME}/dsp${SLOT_SUFFIX}" "/vendor/dsp" "ro,nosuid,nodev,barrier=1"
mount_if_needed "${BY_NAME}/bluetooth${SLOT_SUFFIX}" "/vendor/bt_firmware" "ro,shortname=lower,uid=1002,gid=3002,dmask=227,fmask=337"
mount_if_needed "${BY_NAME}/persist" "/mnt/vendor/persist" "rw,nosuid,nodev,noatime,barrier=1"

# Neutralize vendor USB init .rc files so usb-moded owns a600000.dwc3
bind_if_needed \
  "/usr/libexec/droid-hybris/vendor/etc/init/hw/init.qcom.usb.rc" \
  "/vendor/etc/init/hw/init.qcom.usb.rc"
bind_if_needed \
  "/usr/libexec/droid-hybris/vendor/etc/init/android.hardware.usb@1.0-service.rc" \
  "/vendor/etc/init/android.hardware.usb@1.0-service.rc"

# Neutralize the OEM debug init .rc (EDL/900E CrashDump triggers) with the
# comment-only stub.
bind_if_needed \
  "/usr/libexec/droid-hybris/vendor/etc/init/hw/init.oem.debug.rc" \
  "/vendor/etc/init/hw/init.oem.debug.rc"

exit 0
