#!/bin/bash
# =============================================================================
# collect-firstboot-diagnostics.sh
# OnePlus 7 Pro (guacamole) Sailfish OS first-boot diagnostics collector.
#
# Implements T6.6 of docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md.
#
# Run ON THE DEVICE (Sailfish OS) via RNDIS/SSH (device IP 192.168.2.15):
#   scp scripts/collect-firstboot-diagnostics.sh defaultuser@192.168.2.15:/tmp/
#   ssh defaultuser@192.168.2.15
#   devel-su
#   bash /tmp/collect-firstboot-diagnostics.sh
#
# Produces: /tmp/guacamole-firstboot-diag-<timestamp>.tar.gz
# Pull back to host:
#   scp defaultuser@192.168.2.15:/tmp/guacamole-firstboot-diag-*.tar.gz .
#
# Redlines: strictly read-only collection. This script never writes to any
# block device and never modifies system state.
# =============================================================================
set -u
export LC_ALL=C

TS="$(date +%Y%m%d-%H%M%S)"
NAME="guacamole-firstboot-diag-${TS}"
DIR="/tmp/${NAME}"
TARBALL="/tmp/${NAME}.tar.gz"

log()  { printf '[*] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
ok()   { printf '[+] %s\n' "$*"; }

mkdir -p "$DIR" || { warn "cannot create $DIR"; exit 1; }

# capture <output-file> <shell-command...>
# Appends the command line, then its stdout+stderr, to $DIR/<output-file>.
# Never aborts the whole collection on a single probe failure.
capture() {
    fname="$1"; shift
    {
        printf '$ %s\n' "$*"
        sh -c "$*"
    } >"$DIR/$fname" 2>&1
    log "captured: $fname"
}

if [ "$(id -u)" != "0" ]; then
    warn "not running as root (use: devel-su) - dmesg/journalctl/pstore probes may fail"
fi

log "collecting first-boot diagnostics into $DIR"

# --- 1. Kernel / boot info ---------------------------------------------------
capture 00-uname.txt   "uname -a"
capture 01-cmdline.txt "cat /proc/cmdline"
capture 02-uptime.txt  "uptime"

# --- 2. dmesg (full) ----------------------------------------------------------
capture 03-dmesg.txt "dmesg"

# --- 3. pstore / ramoops (previous boot crash records) -------------------------
PSTORE_SRC="/sys/fs/pstore"
mkdir -p "$DIR/04-pstore"
{
    printf '$ ls -la %s\n' "$PSTORE_SRC"
    ls -la "$PSTORE_SRC" 2>&1
} >"$DIR/04-pstore/listing.txt"
pstore_found=0
for f in "$PSTORE_SRC"/*; do
    [ -f "$f" ] || continue
    pstore_found=1
    cp "$f" "$DIR/04-pstore/$(basename "$f")" 2>/dev/null
done
if [ "$pstore_found" -eq 0 ]; then
    echo "(no pstore records - clean boot, or previous crash ramoops already consumed)" \
        >"$DIR/04-pstore/EMPTY"
fi
log "captured: 04-pstore/"

# --- 4. Storage / mounts --------------------------------------------------------
capture 05-mounts.txt     "cat /proc/mounts"
capture 06-lsblk.txt      "lsblk 2>/dev/null || cat /proc/partitions"
capture 07-partitions.txt "cat /proc/partitions"

# --- 5. by-name partition mapping (UFS 3.0 controller on SDM855) ----------------
BYNAME="/dev/block/platform/soc/1d84000.ufshc/by-name"
if [ ! -d "$BYNAME" ]; then
    warn "$BYNAME not found, falling back to /dev/block/bootdevice/by-name"
    BYNAME="/dev/block/bootdevice/by-name"
fi
{
    printf '$ ls -la %s\n' "$BYNAME"
    ls -la "$BYNAME" 2>&1
} >"$DIR/08-byname-listing.txt"
log "captured: 08-byname-listing.txt"

# --- 6. systemd state --------------------------------------------------------------
capture 09-failed-units.txt "systemctl --failed --no-pager"
capture 10-journal-tail.txt "journalctl -b --no-pager | tail -n 800"

# --- 7. logcat (if available) --------------------------------------------------------
LOGCAT_BIN=""
if command -v logcat >/dev/null 2>&1; then
    LOGCAT_BIN="logcat"
elif [ -x /usr/libexec/droid-hybris/system/bin/logcat ]; then
    LOGCAT_BIN="/usr/libexec/droid-hybris/system/bin/logcat"
fi
if [ -n "$LOGCAT_BIN" ]; then
    capture 11-logcat.txt "$LOGCAT_BIN -d"
else
    echo "logcat not found on this system" >"$DIR/11-logcat.txt"
    log "captured: 11-logcat.txt (not available)"
fi

# --- 8. Per-subsystem health ----------------------------------------------------------
# ofono (cellular)
capture 20-ofono.txt "systemctl status ofono --no-pager; systemctl is-active ofono"

# QMI / modem data link
capture 21-qmi.txt "ls -la /dev/cdc-wdm* /dev/qcqmi* 2>/dev/null; dmesg | grep -iE 'qmi|wwan|rmnet'"

# hwcomposer (display)
capture 22-hwcomposer.txt "systemctl status hwcomposer --no-pager 2>&1; ps -ef 2>/dev/null | grep -i hwcomposer | grep -v grep"

# backlight
{
    echo '$ for b in /sys/class/backlight/*: brightness, max_brightness'
    for b in /sys/class/backlight/*; do
        [ -d "$b" ] || continue
        echo "== $b"
        printf 'brightness=';     cat "$b/brightness"     2>/dev/null
        printf 'max_brightness='; cat "$b/max_brightness" 2>/dev/null
    done
} >"$DIR/23-backlight.txt" 2>&1
log "captured: 23-backlight.txt"

# popup camera motor
{
    echo '$ dmesg | grep -iE "motor|popup"'
    dmesg 2>&1 | grep -iE 'motor|popup'
    echo
    echo '$ oneplus/motor related sysfs + proc nodes'
    ls /sys/class/ 2>/dev/null | grep -iE 'oneplus|motor|camera'
    ls /proc/ 2>/dev/null | grep -iE 'oneplus|motor'
} >"$DIR/24-popup-motor.txt" 2>&1
log "captured: 24-popup-motor.txt"

# tristate alert slider
{
    echo '$ cat /proc/bus/input/devices'
    cat /proc/bus/input/devices 2>&1
    echo
    echo '$ dmesg | grep -iE "tri.?state|slider|slide"'
    dmesg 2>&1 | grep -iE 'tri.?state|slider|slide'
    echo
    echo '$ ls -la /sys/class/switch/'
    ls -la /sys/class/switch/ 2>&1
} >"$DIR/25-tristate-slider.txt" 2>&1
log "captured: 25-tristate-slider.txt"

# network interfaces (RNDIS debugging aid)
capture 26-network.txt "ip addr 2>/dev/null || ifconfig -a"

# --- 9. Package the bundle ------------------------------------------------------------
if tar -czf "$TARBALL" -C /tmp "$NAME"; then
    ok "bundle: $TARBALL"
    ok "size:   $(du -h "$TARBALL" 2>/dev/null | cut -f1)"
    ok "pull it from the host with:"
    ok "  scp defaultuser@192.168.2.15:$TARBALL ."
else
    warn "tar failed - raw files kept in $DIR for manual retrieval"
    exit 1
fi
