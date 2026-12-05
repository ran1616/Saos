#!/bin/sh
# droid-hal-early-init.sh - ExecStartPre for droid-hal-init.service (guacamole).
# Prepares /apex, /linkerconfig and neutralized vendor USB .rc bind mounts so
# droid-hal-init can import Android 11 init .rc files cleanly.
# Always exits 0 - an ExecStartPre failure must never abort droid-hal-init.

rm -f /dev/kmsg_debug
rm -rf /dev/__properties__

mkdir -p /run/droid-hal /apex /linkerconfig /linkerconfig/bootstrap \
  /linkerconfig/default /system_root /system /vendor

# Partitions not mounted yet (first boot / service ordering)? mount them.
if [ ! -x /system/bin/linkerconfig ] || [ ! -f /vendor/build.prop ]; then
  /usr/bin/droid-mount-partitions.sh || true
fi

# rootfs may carry a stale userdata bind mount directly on /linkerconfig -
# drop it so linkerconfig can write its bootstrap output there.
if grep -qs ' /linkerconfig ' /proc/mounts; then
  umount /linkerconfig 2>/dev/null || true
fi
mkdir -p /linkerconfig/bootstrap /linkerconfig/default

# Re-ensure the neutralized USB/OEM .rc bind mounts (idempotent).
for _pair in \
  "/usr/libexec/droid-hybris/vendor/etc/init/hw/init.qcom.usb.rc /vendor/etc/init/hw/init.qcom.usb.rc" \
  "/usr/libexec/droid-hybris/vendor/etc/init/android.hardware.usb@1.0-service.rc /vendor/etc/init/android.hardware.usb@1.0-service.rc" \
  "/usr/libexec/droid-hybris/vendor/etc/init/hw/init.oem.debug.rc /vendor/etc/init/hw/init.oem.debug.rc"; do
  _src=${_pair%% *}
  _dst=${_pair##* }
  if [ -f "$_src" ] && [ -e "$_dst" ] && ! grep -qs " $_dst " /proc/mounts; then
    mount --bind "$_src" "$_dst" 2>/dev/null || true
  fi
done

# Generate linker configuration for hybris namespace layout.
if [ -x /system/bin/linkerconfig ]; then
  /system/bin/linkerconfig --target /linkerconfig/bootstrap || true
  CFG=/linkerconfig/bootstrap/ld.config.txt
  if [ -f "$CFG" ]; then
    cp "$CFG" /linkerconfig/default/ld.config.txt
    cp "$CFG" /linkerconfig/ld.config.txt
    chmod 644 "$CFG" /linkerconfig/default/ld.config.txt /linkerconfig/ld.config.txt
  fi
fi

# Add the hybris search/permitted paths to every known linker config
# (bootstrap/default/root) - idempotent, always exits 0.
/bin/sh /usr/bin/droid/droid-hal-linkerconfig.sh || true

# Keep subsystem SSR restarts scoped to "related" so a peripheral crash
# (modem/wlan/display) does not escalate to a kernel panic or a 900E
# CrashDump trap. NOTE: msm_poweroff download_mode is intentionally left
# untouched here.
for _s in /sys/bus/msm_subsys/devices/subsys*/restart_level; do
  [ -w "$_s" ] && echo related > "$_s" 2>/dev/null || true
done

exit 0
