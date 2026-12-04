#!/bin/bash
# =============================================================================
# collect-firstboot-diagnostics.sh
# OnePlus 7 Pro (guacamole) Sailfish OS first-boot diagnostics (Phase 6 / T6.6)
#
# Runs ON THE DEVICE. Entry points (docs/05 T6.5-T6.7, docs/09):
#   ssh:    ssh defaultuser@192.168.2.15 'bash -s' < scripts/collect-firstboot-diagnostics.sh
#   telnet: telnet 192.168.2.15 2323    (init-debug rescue shell, paste content)
#   local:  copy the script to the device and run it directly
#
# Output: /tmp/sfos-diag-guacamole-<timestamp>.tar.gz (+ .sha256)
# Every probe fails soft - a missing tool or an empty sysfs node never aborts
# the run.
# =============================================================================
set -u

TS="$(date +%Y%m%d-%H%M%S)"
OUT="/tmp/sfos-diag-guacamole-${TS}"
TARBALL="${OUT}.tar.gz"
TAR_ERR="/tmp/.sfos-diag-tar-err-${TS}"

msg()  { printf '[*] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*"; }

# --- escalate to root when possible (dmesg / journalctl / pstore need it) ----
if [ "$(id -u)" -ne 0 ]; then
    if command -v devel-su >/dev/null 2>&1; then
        if [ -f "$0" ]; then
            msg "not root - re-running this script via devel-su (password prompt may appear)"
            if devel-su /bin/bash "$0" "$@"; then
                exit 0
            fi
            warn "devel-su run failed - continuing unprivileged (partial data)"
        else
            warn "running as $(id -un) from stdin - journalctl/dmesg/pstore may be incomplete"
        fi
    else
        warn "running as $(id -un) without devel-su - some probes will be incomplete"
    fi
fi

mkdir -p "${OUT}/pstore"
msg "collecting into ${OUT}"

# --- helper -------------------------------------------------------------------
collect() {
    _f="$1"; shift
    {
        printf '$ %s\n' "$*"
        "$@"
    } >"${OUT}/${_f}" 2>&1 || warn "probe failed: $*"
}

# --- 1. kernel / boot basics ---------------------------------------------------
collect uname.txt              uname -a
collect cmdline.txt            cat /proc/cmdline
collect uptime.txt             cat /proc/uptime
collect os-release.txt         cat /etc/os-release
if [ -f /etc/sailfish-release ]; then
    collect sailfish-release.txt cat /etc/sailfish-release
fi

# --- 2. storage / mounts ------------------------------------------------------
collect mount.txt              mount
collect df.txt                 df -h
collect partitions.txt          cat /proc/partitions
collect byname-ufshc.txt        ls -la /dev/block/platform/soc/1d84000.ufshc/by-name/
collect byname-bootdevice.txt   ls -la /dev/block/bootdevice/by-name/

# --- 3. network / RNDIS -------------------------------------------------------
if command -v ip >/dev/null 2>&1; then
    collect net.txt            ip -o addr
    collect net-links.txt      ip -s link
else
    collect net.txt            ifconfig -a
fi

# --- 4. kernel ring buffer -----------------------------------------------------
dmesg > "${OUT}/dmesg.txt" 2>&1 || warn 'dmesg failed (needs root?)'

# --- 5. pstore / ramoops from failed boots ------------------------------------
pstore_n=0
if [ -d /sys/fs/pstore ]; then
    for f in /sys/fs/pstore/*; do
        [ -f "$f" ] || continue
        cp "$f" "${OUT}/pstore/" >/dev/null 2>&1 || warn "cannot copy $f"
        pstore_n=$((pstore_n + 1))
    done
fi
if [ "${pstore_n}" -eq 0 ]; then
    warn 'no pstore/ramoops records captured (empty dir or not root)'
fi

# --- 6. systemd journal -------------------------------------------------------
if command -v journalctl >/dev/null 2>&1; then
    journalctl -b --no-pager > "${OUT}/journal.txt" 2>&1 || warn 'journalctl failed'
    journalctl -b --no-pager -p err > "${OUT}/journal-errors.txt" 2>&1 || true
    if command -v systemctl >/dev/null 2>&1; then
        systemctl --failed --no-pager > "${OUT}/systemd-failed.txt" 2>&1 || true
        systemctl status droid-hal-init --no-pager > "${OUT}/droid-hal-init.txt" 2>&1 || true
    fi
else
    warn 'journalctl not available'
fi

# --- 7. Android logcat (if the hybris chroot exposes it) ----------------------
LOGCAT_BIN=''
if command -v logcat >/dev/null 2>&1; then
    LOGCAT_BIN="$(command -v logcat)"
elif [ -x /usr/libexec/droid-hybris/system/bin/logcat ]; then
    LOGCAT_BIN=/usr/libexec/droid-hybris/system/bin/logcat
elif [ -x /system/bin/logcat ]; then
    LOGCAT_BIN=/system/bin/logcat
fi
if [ -n "${LOGCAT_BIN}" ]; then
    if command -v timeout >/dev/null 2>&1; then
        timeout 30 "${LOGCAT_BIN}" -d > "${OUT}/logcat.txt" 2>&1 || warn 'logcat -d failed or timed out'
    else
        "${LOGCAT_BIN}" -d > "${OUT}/logcat.txt" 2>&1 || warn 'logcat -d failed'
    fi
else
    warn 'no logcat binary found (expected /usr/libexec/droid-hybris/system/bin/logcat)'
fi

# --- 8. ofono -----------------------------------------------------------------
if command -v systemctl >/dev/null 2>&1; then
    systemctl status ofono --no-pager > "${OUT}/ofono-status.txt" 2>&1 || true
fi
if [ -d /var/lib/ofono ]; then
    ls -la /var/lib/ofono > "${OUT}/ofono-varlib.txt" 2>&1 || true
fi

# --- 9. qmi / modem -----------------------------------------------------------
{
    echo '--- /dev/cdc-wdm* ---'
    ls -la /dev/cdc-wdm* 2>/dev/null
    echo '--- /sys/class/net ---'
    ls -la /sys/class/net 2>/dev/null
    echo '--- qmi/qrtr/rmtfs/ipa related dmesg ---'
    dmesg 2>/dev/null | grep -iE 'qmi|qrtr|rmtfs|wwan|cdc-wdm|ipa'
} > "${OUT}/qmi.txt" 2>&1

if [ -d /sys/bus/msm_subsys/devices ]; then
    {
        echo '--- modem subsystem states ---'
        for s in /sys/bus/msm_subsys/devices/*/; do
            [ -d "$s" ] || continue
            printf '%s name=%s state=%s\n' "$s" \
                "$(cat "${s}name" 2>/dev/null)" "$(cat "${s}state" 2>/dev/null)"
        done
    } > "${OUT}/modem-subsys.txt" 2>&1
fi

# --- 10. wlan -----------------------------------------------------------------
{
    echo '--- wlan netdevs ---'
    for p in /sys/class/net/wlan*/; do
        [ -d "$p" ] || continue
        printf '%s: addr=%s state=%s\n' "$p" \
            "$(cat "${p}address" 2>/dev/null)" "$(cat "${p}operstate" 2>/dev/null)"
    done
    echo '--- /sys/module/wlan/parameters ---'
    if [ -d /sys/module/wlan/parameters ]; then
        for prm in /sys/module/wlan/parameters/*; do
            [ -f "$prm" ] || continue
            printf '%s=%s\n' "$(basename "$prm")" "$(cat "$prm" 2>/dev/null)"
        done
    else
        echo '(not present)'
    fi
    if command -v iw >/dev/null 2>&1; then
        echo '--- iw dev ---'
        iw dev 2>&1
    fi
} > "${OUT}/wlan.txt" 2>&1

# --- 11. display backlight ----------------------------------------------------
{
    found=0
    for bl in /sys/class/backlight/*/; do
        [ -d "$bl" ] || continue
        found=1
        echo "--- ${bl} ---"
        for f in brightness max_brightness actual_brightness bl_power; do
            [ -f "${bl}${f}" ] || continue
            printf '%s=%s\n' "$f" "$(cat "${bl}${f}" 2>/dev/null)"
        done
    done
    if [ "$found" -eq 0 ]; then
        echo '(no /sys/class/backlight entries)'
    fi
} > "${OUT}/display-backlight.txt" 2>&1

# --- 12. pop-up camera motor ---------------------------------------------------
{
    echo '--- candidate motor nodes ---'
    ls -la /sys/class/motor 2>/dev/null
    ls -la /sys/bus/platform/devices/*motor* 2>/dev/null
    ls -la /sys/devices/platform/*motor* 2>/dev/null
    echo '--- hall sensor ---'
    ls -la /sys/class/hall 2>/dev/null
    echo '--- motor/popup/hall related dmesg ---'
    dmesg 2>/dev/null | grep -iE 'motor|pop.?up|hall'
    echo '(missing sections above simply mean the node is absent on this build)'
} > "${OUT}/popup-motor.txt" 2>&1

# --- 13. pack ------------------------------------------------------------------
if ! tar -czf "${TARBALL}" -C /tmp "$(basename "${OUT}")" 2>"${TAR_ERR}"; then
    cat "${TAR_ERR}" >&2
    rm -f "${TAR_ERR}"
    warn "tar failed - raw files remain under ${OUT}"
    exit 1
fi
rm -f "${TAR_ERR}"

if command -v sha256sum >/dev/null 2>&1; then
    ( cd /tmp && sha256sum "$(basename "${TARBALL}")" ) > "${TARBALL}.sha256" 2>&1 || true
fi
chmod 644 "${TARBALL}" "${TARBALL}.sha256" 2>/dev/null || true

msg '=== collection complete ==='
ls -la "${TARBALL}" "${TARBALL}.sha256" 2>/dev/null
msg 'retrieve it from the PC host with e.g.:'
printf '    scp defaultuser@192.168.2.15:%s .\n' "${TARBALL}"
msg 'or via the init-debug rescue shell: telnet 192.168.2.15 2323'
