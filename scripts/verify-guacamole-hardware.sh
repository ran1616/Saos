#!/bin/sh
# =============================================================================
# verify-guacamole-hardware.sh
# OnePlus 7 Pro (guacamole) Sailfish OS Phase 7A/7B on-device hardware
# verification (read-only by default).
#
# Covers: T7.1 display/backlight/HWC2, T7.2 QMI/ofono dual-SIM,
#         T7.3 Wi-Fi + Bluetooth, T7.4 audio (pulseaudio-modules-droid-hidl),
#         T7.5 pop-up camera motor + IIO free-fall, T7.6 tri-state slider +
#         DT2W, T7.7 vibrator/sensorfw/GNSS/battery.
#
# 100% POSIX sh / busybox ash compatible (device /bin/bash is busybox ash):
# no bash arrays, no ${var//a/b}, no $'\n', no [[ ]].
#
# Runs ON THE DEVICE over RNDIS/SSH (192.168.2.15):
#   scp scripts/verify-guacamole-hardware.sh defaultuser@192.168.2.15:/tmp/
#   ssh defaultuser@192.168.2.15 'devel-su /bin/sh /tmp/verify-guacamole-hardware.sh'
#
# Options:
#   --json        machine-readable JSON on stdout (info messages on stderr)
#   --test-motor  ALSO exercise the pop-up camera motor ONCE (up then down).
#                 This is the ONLY mode that writes anything, and only to
#                 /run/oneplus-popup-motor.cmd (the daemon-protected command
#                 file, never the raw motor sysfs).
#
# Exit codes: 0 = no FAIL, 2 = at least one FAIL (WARN does not affect).
# =============================================================================
set -u

SCRIPT_NAME="verify-guacamole-hardware.sh"
OPT_JSON=0
OPT_TEST_MOTOR=0
RES_FILE="/tmp/verify-hw-$$.tsv"
PASS_N=0
WARN_N=0
FAIL_N=0

cleanup() { rm -f "$RES_FILE"; }
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

usage() {
    cat <<EOF
Usage: ${SCRIPT_NAME} [--json] [--test-motor] [-h|--help]

  --json        Emit machine-readable JSON (stdout); info goes to stderr.
  --test-motor  Additionally run one pop-up camera motor up/down cycle via
                /run/oneplus-popup-motor.cmd (daemon-supervised, 0.85s travel
                timeout per stroke). Requires root + oneplus-popup-camera.service.
                Without this flag the script is 100% read-only.
  -h, --help    Show this help.
EOF
}

for arg in "$@"; do
    case "$arg" in
        --json)       OPT_JSON=1 ;;
        --test-motor) OPT_TEST_MOTOR=1 ;;
        -h|--help)    usage; exit 0 ;;
        *)            printf 'unknown option: %s\n' "$arg" >&2; usage >&2; exit 2 ;;
    esac
done

msg()  { printf '[*] %s\n' "$*" >&2; }
warn() { printf '[!] %s\n' "$*" >&2; }

# --- escalate to root (journalctl/dmesg/dbus/pactl need it) -------------------
if [ "$(id -u)" -ne 0 ]; then
    if command -v devel-su >/dev/null 2>&1 && [ -f "$0" ]; then
        msg "not root - re-running via devel-su (password prompt may appear)"
        if devel-su /bin/sh "$0" "$@"; then
            exit 0
        fi
        warn "devel-su run failed - continuing unprivileged (partial results)"
    else
        warn "running as $(id -un) - dmesg/journalctl/pactl probes may be incomplete"
    fi
fi

# --- result store (TSV: id<TAB>subsys<TAB>check<TAB>status<TAB>detail<TAB>fix) --
sanitize() { # strip tabs/newlines so fields never break the TSV
    printf '%s' "$1" | tr '\t\r\n' '   '
}

record() { # <task-id> <subsystem> <check> <status> <detail> <fix-hint>
    _rid=$(sanitize "$1"); _rsub=$(sanitize "$2"); _rchk=$(sanitize "$3")
    _rst=$(sanitize "$4"); _rdet=$(sanitize "$5"); _rfix=$(sanitize "$6")
    [ -n "$_rdet" ] || _rdet="-"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$_rid" "$_rsub" "$_rchk" "$_rst" "$_rdet" "$_rfix" >> "$RES_FILE"
    case "$_rst" in
        PASS) PASS_N=$((PASS_N + 1)) ;;
        WARN) WARN_N=$((WARN_N + 1)) ;;
        *)     FAIL_N=$((FAIL_N + 1)) ;;
    esac
}

# --- small helpers --------------------------------------------------------------
catf() { cat "$1" 2>/dev/null; }

unit_active() { # <unit>
    command -v systemctl >/dev/null 2>&1 || return 1
    systemctl is-active --quiet "$1" 2>/dev/null
}

user_unit_active() { # <unit> (defaultuser user manager, XDG_RUNTIME_DIR=/run/user/100000)
    command -v systemctl >/dev/null 2>&1 || return 1
    command -v su >/dev/null 2>&1 || return 1
    if [ "$(id -u)" -eq 0 ] && getent passwd defaultuser >/dev/null 2>&1; then
        su - defaultuser -c "XDG_RUNTIME_DIR=/run/user/100000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/100000/dbus/user_bus_socket systemctl --user is-active --quiet '$1'" >/dev/null 2>&1
    else
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" \
            systemctl --user is-active --quiet "$1" 2>/dev/null
    fi
}

proc_grep() { # <pattern>
    ps aux 2>/dev/null | grep -E "$1" | grep -v grep >/dev/null 2>&1
}

mount_grep() { # <pattern>
    mount 2>/dev/null | grep -E "$1" >/dev/null 2>&1
}

dmesg_grep() { # <pattern>
    dmesg 2>/dev/null | grep -iE "$1" 2>/dev/null
}

json_escape() { # fields are already tab/newline-free via sanitize()
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

# pactl needs the user pulse socket even when run as root
pa_query() {
    if [ "$(id -u)" -eq 0 ]; then
        if getent passwd defaultuser >/dev/null 2>&1; then
            su - defaultuser -c "XDG_RUNTIME_DIR=/run/user/100000 pactl $*" 2>/dev/null
        else
            XDG_RUNTIME_DIR=/run/user/100000 \
            PULSE_SERVER=unix:/run/user/100000/pulse/native \
            pactl "$@" 2>/dev/null
        fi
    else
        pactl "$@" 2>/dev/null
    fi
}

ofono_modems() { # prints registered modem object paths, one per line
    if command -v dbus-send >/dev/null 2>&1; then
        dbus-send --system --print-reply --dest=org.ofono / \
            org.ofono.Manager.GetModems 2>/dev/null | \
            grep -o '"\/ril_[0-9]*"' | tr -d '"'
    elif [ -x /usr/lib64/ofono/test/list-modems ]; then
        /usr/lib64/ofono/test/list-modems 2>/dev/null | grep -o '/ril_[0-9]*'
    fi
}

mce_display_status() {
    dbus-send --system --print-reply --dest=com.nokia.mce \
        /com/nokia/mce/request com.nokia.mce.request.get_display_status \
        2>/dev/null | grep -o 'display [a-z]*'
}

find_motor_dir() {
    _d=""
    for _d in /sys/devices/platform/vendor/vendor:motor_pl /sys/class/motor; do
        if [ -e "$_d/direction" ] && [ -e "$_d/enable" ]; then
            printf '%s' "$_d"; return 0
        fi
    done
    for _d in /sys/bus/platform/devices/*motor*; do
        [ -e "$_d" ] || continue
        if [ -e "$_d/direction" ] && [ -e "$_d/enable" ]; then
            printf '%s' "$_d"; return 0
        fi
    done
    return 1
}

# =============================================================================
# T7.1 - Display / Lipstick / HWC2 / 90Hz / 10-bit backlight / mce
# =============================================================================
verify_display() {
    bl=/sys/class/backlight/panel0-backlight

    # 1. backlight node + 10-bit max_brightness
    if [ -r "${bl}/max_brightness" ]; then
        max="$(catf "${bl}/max_brightness" | tr -d '[:space:]')"
        case "$max" in
            1023) record T7.1 display "backlight node + max_brightness" PASS \
                    "max_brightness=${max} (10-bit panel as expected)" "" ;;
            4095) record T7.1 display "backlight node + max_brightness" WARN \
                    "max_brightness=${max} (4095 variant kernel - update mce map)" \
                    "If brightness steps feel coarse, adjust 90-guacamole-led.ini mapping" ;;
            *) record T7.1 display "backlight node + max_brightness" WARN \
                    "max_brightness=${max} (expected 1023, some kernels 4095)" \
                    "Confirm panel dts backing /sys/class/backlight/panel0-backlight" ;;
        esac
    else
        record T7.1 display "backlight node + max_brightness" FAIL \
                "missing ${bl}/max_brightness" \
                "Check panel driver bind (dmesg | grep -i dsi); mce cannot control brightness without it"
    fi

    # 2. current brightness not zero (near-black screen)
    if [ -r "${bl}/brightness" ] && [ -n "${max:-}" ]; then
        cur="$(catf "${bl}/brightness" | tr -d '[:space:]')"
        if [ -n "$cur" ] && [ "$cur" -gt 0 ] 2>/dev/null; then
            record T7.1 display "current brightness level" PASS \
                    "brightness=${cur}/${max}" ""
        elif [ -n "$cur" ]; then
            record T7.1 display "current brightness level" FAIL \
                    "brightness=${cur} - screen at minimum (near-black)" \
                    "echo 500 > ${bl}/brightness to recover, then fix mce mapping"
        else
            record T7.1 display "current brightness level" WARN \
                    "brightness node present but empty" \
                    "Re-read ${bl}/brightness after display init completes"
        fi
    else
        record T7.1 display "current brightness level" WARN \
                "cannot read ${bl}/brightness" ""
    fi

    # 3. mce service
    if unit_active mce; then
        ds="$(mce_display_status)"
        record T7.1 display "mce service" PASS "active, display status: ${ds:-unknown}" ""
    else
        record T7.1 display "mce service" FAIL "mce not active" \
                "systemctl restart mce; check journalctl -u mce"
    fi

    # 4. mce backlight config (top hidden cause of black screens)
    mceini=/etc/mce/90-guacamole-led.ini
    if [ -r "$mceini" ] && grep -q '^\[Display\]' "$mceini" 2>/dev/null \
            && grep -q 'BrightnessPath=.*panel0-backlight/brightness' "$mceini" 2>/dev/null; then
        record T7.1 display "mce backlight config (90-guacamole-led.ini)" PASS \
                "[Display] BrightnessPath maps panel0-backlight/brightness" ""
    else
        record T7.1 display "mce backlight config (90-guacamole-led.ini)" FAIL \
                "missing [Display] section or BrightnessPath not mapping panel0-backlight" \
                "Install sparse/etc/mce/90-guacamole-led.ini from droid-configs"
    fi

    # 5. HWC2 prerequisites: DRM + KGSL nodes
    if [ -e /dev/dri/card0 ] && [ -e /dev/kgsl-3d0 ]; then
        record T7.1 display "HWC2 nodes (/dev/dri/card0, /dev/kgsl-3d0)" PASS "present" ""
    else
        if [ ! -e /dev/dri/card0 ]; then
            record T7.1 display "HWC2 nodes (/dev/dri/card0, /dev/kgsl-3d0)" FAIL \
                "/dev/dri/card0 missing" "Check msm_drm in dmesg and udev rule 999-droid-system.rules"
        fi
        if [ ! -e /dev/kgsl-3d0 ]; then
            record T7.1 display "HWC2 nodes (/dev/dri/card0, /dev/kgsl-3d0)" FAIL \
                "/dev/kgsl-3d0 missing" "Check kgsl driver in dmesg; verify udev 0666 rule"
        fi
    fi

    # 6. Lipstick UI (user session)
    if unit_active user@100000.service; then
        record T7.1 display "Lipstick user session" PASS "user@100000 active" ""
    else
        record T7.1 display "Lipstick user session" FAIL "user@100000 not active" \
                "journalctl -b -u user@100000; run /usr/libexec/libhybris/test_hwcomposer to isolate hwcomposer vs UI"
    fi

    # 7. panel mode / 90Hz
    modes=""
    for m in /sys/class/drm/card0-DSI-1/modes \
             /sys/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/card0-DSI-1/modes; do
        if [ -r "$m" ]; then modes="$(catf "$m" | tr '\n' ' ')"; break; fi
    done
    if [ -z "$modes" ]; then
        modes="$(dmesg_grep '1440x3120' | head -n 1)"
    fi
    if printf '%s' "$modes" | grep -q '90'; then
        record T7.1 display "panel mode 1440x3120@90" PASS "90Hz mode available" ""
    elif [ -n "$modes" ]; then
        record T7.1 display "panel mode 1440x3120@90" WARN \
                "panel modes: ${modes} (no 90Hz seen yet)" \
                "Stabilize at 60Hz first, then enable 90Hz HWC2 composition (docs/06 T7.1.3)"
    else
        record T7.1 display "panel mode 1440x3120@90" WARN \
                "could not read DRM modes (dmesg needs root?)" \
                "Try: cat /sys/class/drm/card0-DSI-1/modes as root"
    fi

    # 8. 90Hz active config selector service
    if user_unit_active oneplus-display-90hz.service; then
        record T7.1 display "oneplus-display-90hz.service" PASS "active" ""
    elif [ -e /usr/lib/systemd/user/oneplus-display-90hz.service ]; then
        record T7.1 display "oneplus-display-90hz.service" WARN \
                "installed but not active (expected pre-wizard or before post-user-session.target)" \
                "systemctl --user status oneplus-display-90hz.service; journalctl --user -u oneplus-display-90hz.service -b"
    else
        record T7.1 display "oneplus-display-90hz.service" FAIL \
                "service not installed" \
                "Install sparse/usr/lib/systemd/user/oneplus-display-90hz.service from droid-configs"
    fi

    # 9. dynamic fps node (vendor display config runtime state)
    fps=/sys/class/drm/card0-DSI-1/dynamic_fps
    if [ -r "$fps" ]; then
        fpsval="$(catf "$fps" | tr -d '[:space:]')"
        case "$fpsval" in
            90) record T7.1 display "dynamic_fps node (90Hz active)" PASS \
                        "dynamic_fps=90" "" ;;
            "") record T7.1 display "dynamic_fps node (90Hz active)" WARN \
                        "dynamic_fps present but empty" \
                        "Re-read after display init completes" ;;
            *) record T7.1 display "dynamic_fps node (90Hz active)" WARN \
                        "dynamic_fps=${fpsval} (expected 90)" \
                        "Run /usr/bin/oneplus-set-90hz.py manually and check its output" ;;
        esac
    else
        record T7.1 display "dynamic_fps node (90Hz active)" WARN \
                "${fps} not present/readable" \
                "Kernel may not expose dynamic_fps; rely on oneplus-display-90hz.service result instead"
    fi
}

# =============================================================================
# T7.2 - Modem / QMI / ofono dual-SIM (ril_0 / ril_1)
# =============================================================================
verify_modem() {
    # 1. Qualcomm QMI daemon chain
    missing=""
    for p in qrtr-ns pd-mapper rmt_storage tftp_server per_mgr qcrild; do
        case "$p" in
            per_mgr) proc_grep 'pm-service|per_mgr' || missing="${missing} ${p}" ;;
            *)       proc_grep "$p" || missing="${missing} ${p}" ;;
        esac
    done
    if [ -z "$missing" ]; then
        record T7.2 modem "QMI daemons (qrtr-ns pd-mapper rmt_storage tftp_server per_mgr qcrild)" PASS \
                "all running" ""
    elif [ "$(printf '%s' "$missing" | wc -w)" -ge 3 ]; then
        record T7.2 modem "QMI daemons (qrtr-ns pd-mapper rmt_storage tftp_server per_mgr qcrild)" FAIL \
                "missing:${missing}" \
                "Check droid-hal-init spawned them: journalctl -u droid-hal-init | grep -iE 'qcrild|pd-mapper'"
    else
        record T7.2 modem "QMI daemons (qrtr-ns pd-mapper rmt_storage tftp_server per_mgr qcrild)" WARN \
                "missing:${missing}" "Investigate why droid-hal-init did not start these"
    fi

    # 2. critical firmware partitions mounted
    if mount_grep 'firmware_mnt'; then
        record T7.2 modem "firmware_mnt (modem_a/b) mounted" PASS "mounted" ""
    else
        record T7.2 modem "firmware_mnt (modem_a/b) mounted" FAIL "not mounted" \
                "qcrild crash-loops without it; check droid-mount-partitions.service / journalctl -u droid-hal-init"
    fi
    if mount_grep '/mnt/vendor/persist|persist'; then
        record T7.2 modem "persist mounted at /mnt/vendor/persist" PASS "mounted" ""
    else
        record T7.2 modem "persist mounted at /mnt/vendor/persist" FAIL "not mounted" \
                "Check droid-mount-partitions.sh; rmt_storage/pd-mapper need persist access"
    fi

    # 3. ofono service
    if unit_active ofono; then
        record T7.2 modem "ofono service" PASS "active" ""
    else
        record T7.2 modem "ofono service" FAIL "not active" \
                "systemctl status ofono; OFONO_RIL_TRACE=1 /usr/sbin/ofonod -n -d for foreground debug"
    fi

    # 3b. dummy_netd service (INetd@1.1 stub for Qualcomm netmgrd/DSI)
    if unit_active dummy_netd; then
        record T7.2 modem "dummy_netd service (INetd@1.1)" PASS "active" ""
    else
        record T7.2 modem "dummy_netd service (INetd@1.1)" FAIL "not active" \
                "Install dummy_netd in patterns-sailfish-device-adaptation-guacamole.inc; systemctl status dummy_netd"
    fi

    # 4. dual-SIM modem registration
    modems="$(ofono_modems)"
    if printf '%s\n' "$modems" | grep -q '^/ril_0$'; then
        record T7.2 modem "SIM slot 1 registered (/ril_0)" PASS "/ril_0 present" ""
    else
        record T7.2 modem "SIM slot 1 registered (/ril_0)" FAIL "/ril_0 not registered" \
                "Try /usr/lib64/ofono/test/online-modem /ril_0; check qcrild is up first"
    fi
    if printf '%s\n' "$modems" | grep -q '^/ril_1$'; then
        record T7.2 modem "SIM slot 2 registered (/ril_1)" PASS "/ril_1 present" ""
    else
        record T7.2 modem "SIM slot 2 registered (/ril_1)" FAIL "/ril_1 not registered" \
                "Verify binder.d/dual-sim.conf and ril_subscription.d/dual-sim.conf are installed"
    fi

    # 5. dual-SIM ofono config files
    cfg_missing=""
    for f in /etc/ofono/binder.conf \
             /etc/ofono/binder.d/dual-sim.conf \
             /etc/ofono/ril_subscription.d/dual-sim.conf; do
        [ -r "$f" ] || cfg_missing="${cfg_missing} ${f}"
    done
    if [ -z "$cfg_missing" ]; then
        record T7.2 modem "ofono dual-SIM config files" PASS "all three config files present" ""
    else
        record T7.2 modem "ofono dual-SIM config files" FAIL "missing:${cfg_missing}" \
                "Install sparse/etc/ofono/* from droid-configs (docs/06 T7.2.2)"
    fi

    # 6. SIM presence via SimManager.GetProperties (Present property)
    sim_present=""
    sim_probed=""
    for m in /ril_0 /ril_1; do
        props="$(dbus-send --system --print-reply --dest=org.ofono "$m" \
            org.ofono.SimManager.GetProperties 2>/dev/null)"
        if [ -n "$props" ]; then
            sim_probed="${sim_probed} ${m}"
            if printf '%s' "$props" | grep -A1 '"Present"' | grep -q 'boolean true'; then
                sim_present="${sim_present} ${m}"
            fi
        fi
    done
    if [ -n "$sim_present" ]; then
        record T7.2 modem "SIM present (SimManager.Present)" PASS \
                "SIM detected in:${sim_present}" ""
    elif [ -n "$sim_probed" ]; then
        record T7.2 modem "SIM present (SimManager.Present)" WARN \
                "no SIM detected in:${sim_probed} (not inserted or not ready)" \
                "Insert a SIM and re-run; if SIM never becomes Present check qcrild/ofono logs"
    else
        record T7.2 modem "SIM present (SimManager.Present)" WARN \
                "SimManager.GetProperties not reachable on /ril_0 /ril_1" \
                "Modems must register first; check ofono service and qcrild"
    fi
}

# =============================================================================
# T7.3 - Wi-Fi (qca_cld3_wlan / wlan0) + Bluetooth (bluebinder)
# =============================================================================
verify_wifi_bt() {
    # 1. wlan module source (module / sysfs trigger / built-in driver)
    modsrc="none"
    if [ -f /vendor/lib/modules/qca_cld3_wlan.ko ]; then
        modsrc="qca_cld3_wlan.ko"
    elif [ -e /sys/kernel/boot_wlan/boot_wlan ]; then
        modsrc="boot_wlan sysfs trigger"
    elif [ -d /sys/module/wlan ] || [ -e /dev/wlan ]; then
        modsrc="built-in qca_cld3_wlan driver"
    fi
    if [ "$modsrc" != "none" ]; then
        if unit_active wlan-module-load.service; then
            record T7.3 wifi "Wi-Fi module source + wlan-module-load.service" PASS \
                    "${modsrc}, service active" ""
        else
            record T7.3 wifi "Wi-Fi module source + wlan-module-load.service" WARN \
                    "${modsrc} present but wlan-module-load.service not active" \
                    "systemctl enable --now wlan-module-load.service"
        fi
    else
        record T7.3 wifi "Wi-Fi module source + wlan-module-load.service" FAIL \
                "no qca_cld3_wlan.ko, no boot_wlan sysfs, no built-in wlan driver found" \
                "Kernel must ship qca_cld3_wlan as module or built-in (docs/06 T7.3.1)"
    fi

    # 2. wlan0 interface
    if [ -d /sys/class/net/wlan0 ]; then
        record T7.3 wifi "wlan0 interface" PASS \
                "addr=$(catf /sys/class/net/wlan0/address), state=$(catf /sys/class/net/wlan0/operstate)" ""
    else
        record T7.3 wifi "wlan0 interface" FAIL "no wlan0 netdev" \
                "dmesg | grep -iE 'wlan|cnss|qca' - usually cnss_daemon/pd-mapper not ready caused firmware load timeout"
    fi

    # 3. wlan firmware status in dmesg
    fwready="$(dmesg_grep 'icnss: WLAN FW is ready' | head -n 1)"
    if [ -n "$fwready" ]; then
        record T7.3 wifi "wlan firmware load (dmesg)" PASS "icnss: WLAN FW is ready" ""
    else
        fwerr="$(dmesg_grep 'wlan|cnss|qca' | grep -iE 'fail|error|timeout' | head -n 2)"
        if [ -n "$fwerr" ]; then
            record T7.3 wifi "wlan firmware load (dmesg)" WARN "errors found: ${fwerr}" \
                    "Check cnss_daemon/pd-mapper are running before WLAN firmware verification times out"
        else
            record T7.3 wifi "wlan firmware load (dmesg)" PASS "no wlan/cnss/qca errors in dmesg" ""
        fi
    fi

    # 4. Bluetooth: bluebinder + firmware mount
    if unit_active bluebinder; then
        record T7.3 bluetooth "bluebinder service" PASS "active" ""
    else
        record T7.3 bluetooth "bluebinder service" FAIL "not active" \
                "systemctl status bluebinder; binder driver (/dev/binder) must be up first"
    fi
    if mount_grep 'bt_firmware' || [ -d /vendor/bt_firmware ]; then
        record T7.3 bluetooth "bt_firmware mounted (bluetooth_a/b)" PASS "available" ""
    else
        record T7.3 bluetooth "bt_firmware mounted (bluetooth_a/b)" FAIL "not mounted" \
                "Check droid-mount-partitions.service mounts bluetooth partition to /vendor/bt_firmware"
    fi

    # 5. BT HAL service process
    if proc_grep 'vendor\.qti\.hardware\.bluetooth|android\.hardware\.bluetooth@1\.[01]-service'; then
        record T7.3 bluetooth "BT HAL (vendor.qti.hardware.bluetooth@1.0)" PASS "service running" ""
    else
        record T7.3 bluetooth "BT HAL (vendor.qti.hardware.bluetooth@1.0)" FAIL "HAL process not found" \
                "Check droid-hal-init spawned vendor.qti.hardware.bluetooth@1.0-service-qti"
    fi
}

# =============================================================================
# T7.4 - Audio (pulseaudio-modules-droid-hidl)
# =============================================================================
verify_audio() {
    if ! command -v pactl >/dev/null 2>&1; then
        record T7.4 audio "pulseaudio droid card" FAIL "pactl not found" \
                "Install pulseaudio-modules-droid-hidl (docs/06 T7.4.1)"
        record T7.4 audio "pulseaudio droid sinks" FAIL "pactl not found" ""
        return
    fi
    cards="$(pa_query list cards short)"
    sinks="$(pa_query list sinks short)"
    if printf '%s' "$cards" | grep -q 'droid_card.primary'; then
        record T7.4 audio "pulseaudio droid card (droid_card.primary)" PASS "card loaded" ""
    else
        record T7.4 audio "pulseaudio droid card (droid_card.primary)" FAIL "droid card not loaded" \
                "Check arm_droid_default.pa module-droid-card line and quirks vs references/cepheus-droid-config"
    fi
    if printf '%s' "$sinks" | grep -qE 'sink\.primary_output|sink\.raw|sink\.deep_buffer'; then
        record T7.4 audio "pulseaudio droid sink (sink.primary_output)" PASS "sink loaded" ""
    else
        record T7.4 audio "pulseaudio droid sink (sink.primary_output)" FAIL "no droid sink" \
                "Same as above: verify module-droid-card loaded with matching voice_virtual_stream/quirks"
    fi
}

# =============================================================================
# T7.5 - Pop-up camera: helper service, motor sysfs, IIO free-fall
# =============================================================================
verify_popup_camera() {
    # 1. helper systemd unit
    if unit_active oneplus-popup-camera.service; then
        record T7.5 popup-camera "oneplus-popup-camera.service" PASS "active" ""
    else
        record T7.5 popup-camera "oneplus-popup-camera.service" FAIL "not active" \
                "systemctl enable --now oneplus-popup-camera; journalctl -u oneplus-popup-camera"
    fi

    # 2. motor sysfs nodes
    mdir="$(find_motor_dir)" || mdir=""
    if [ -n "$mdir" ]; then
        record T7.5 popup-camera "motor sysfs (direction/enable)" PASS "found at ${mdir}" ""
    else
        record T7.5 popup-camera "motor sysfs (direction/enable)" FAIL \
                "no motor node (vendor:motor_pl / /sys/class/motor)" \
                "Check guacamole motor driver in dmesg | grep -iE 'motor|hall'; kernel must export direction+enable"
    fi

    # 3. motor position feedback (hall sensor; "0" = raised/up, "1" = retracted/down)
    if [ -n "$mdir" ] && [ -r "${mdir}/position" ]; then
        _pos="$(catf "${mdir}/position" | tr -d '[:space:]')"
        case "$_pos" in
            0) _posdesc="position=0 (raised/up)" ;;
            1) _posdesc="position=1 (retracted/down)" ;;
            *) _posdesc="position=${_pos} (unknown)" ;;
        esac
        record T7.5 popup-camera "motor position feedback (hall)" PASS "$_posdesc" ""
    else
        record T7.5 popup-camera "motor position feedback (hall)" WARN \
                "no readable position node under ${mdir:-<missing>}" \
                "Position feedback optional but recommended for free-fall protection"
    fi

    # 4. IIO accelerometer (free-fall watchdog source)
    iio=""
    for d in /sys/bus/iio/devices/iio:device*; do
        if [ -e "$d/in_accel_x_raw" ] && [ -e "$d/in_accel_z_raw" ]; then iio="$d"; break; fi
    done
    if [ -n "$iio" ]; then
        record T7.5 popup-camera "IIO accelerometer (free-fall guard)" PASS \
                "found at ${iio}" ""
    else
        record T7.5 popup-camera "IIO accelerometer (free-fall guard)" FAIL \
                "no /sys/bus/iio/devices/iio:device* with in_accel_*_raw" \
                "Free-fall emergency retract cannot work; check accelerometer driver (bmi/lsm) in dmesg"
    fi

    # 5. droidmedia camera pipeline elements
    if command -v gst-inspect-1.0 >/dev/null 2>&1 && \
       gst-inspect-1.0 droidcamsrc >/dev/null 2>&1; then
        record T7.5 popup-camera "gst-droid droidcamsrc element" PASS "available" ""
    else
        record T7.5 popup-camera "gst-droid droidcamsrc element" WARN \
                "gst-inspect-1.0 droidcamsrc not usable" \
                "Install/verify droidmedia + gst-droid; test: gst-launch-1.0 droidcamsrc camera-device=0 ! fakesink"
    fi

    # 6. minimediaservice daemon (camera service; needs the [hybris] linker namespace)
    if proc_grep '/minimediaservice|bin/minimediaservice'; then
        record T7.5 camera "minimediaservice daemon" PASS "running" ""
    else
        record T7.5 camera "minimediaservice daemon" FAIL "not running" \
                "droid-hal-linkerconfig.sh must map minimediaservice into the [hybris] namespace (hybris libs first, /system/lib second); otherwise it loads the stock /system/lib/libcameraservice.so and SIGSEGV-loops"
    fi
}

# =============================================================================
# T7.5 optional: --test-motor (ONLY write path, daemon-supervised)
# =============================================================================
run_motor_test() {
    cmdfile=/run/oneplus-popup-motor.cmd
    msg "--test-motor: exercising pop-up motor via ${cmdfile} (daemon-supervised)"

    if ! unit_active oneplus-popup-camera.service; then
        record T7.5 popup-camera "motor self-test (--test-motor)" FAIL \
                "oneplus-popup-camera.service not running - refusing raw sysfs writes" \
                "Start the service first: systemctl start oneplus-popup-camera"
        return
    fi
    mdir="$(find_motor_dir)" || mdir=""
    pos_before="n/a"; pos_up="n/a"; pos_down="n/a"
    if [ -n "$mdir" ] && [ -r "${mdir}/position" ]; then
        pos_before="$(catf "${mdir}/position" | tr -d '[:space:]')"
    fi

    printf 'up\n' > "$cmdfile" 2>/dev/null || true
    sleep 2
    if [ -n "$mdir" ] && [ -r "${mdir}/position" ]; then
        pos_up="$(catf "${mdir}/position" | tr -d '[:space:]')"
    fi
    printf 'down\n' > "$cmdfile" 2>/dev/null || true
    sleep 2
    if [ -n "$mdir" ] && [ -r "${mdir}/position" ]; then
        pos_down="$(catf "${mdir}/position" | tr -d '[:space:]')"
    fi

    if [ "$pos_before" != "n/a" ] && [ "$pos_up" != "$pos_before" ] && [ "$pos_down" != "$pos_up" ]; then
        record T7.5 popup-camera "motor self-test (--test-motor)" PASS \
                "position ${pos_before} -> up ${pos_up} -> down ${pos_down}" ""
    else
        record T7.5 popup-camera "motor self-test (--test-motor)" WARN \
                "position ${pos_before} -> up ${pos_up} -> down ${pos_down} (no hall feedback or no movement)" \
                "Watch the camera physically; check journalctl -u oneplus-popup-camera for [motor] lines"
    fi
}

# =============================================================================
# T7.6 - Tri-state slider + DT2W
# =============================================================================
verify_slider_dt2w() {
    # 1. tri-state key node (extcon preferred, legacy switch/proc fallback)
    snode=""
    for e in /sys/devices/platform/soc/soc:tri_state_key/extcon/extcon*; do
        if [ -e "$e/state" ]; then snode="$e/state"; break; fi
    done
    if [ -z "$snode" ]; then
        for e in /sys/class/extcon/extcon*; do
            [ -e "$e/name" ] || continue
            if [ "$(catf "$e/name" | tr -d '[:space:]')" = "soc:tri_state_key" ] && [ -e "$e/state" ]; then
                snode="$e/state"; break
            fi
        done
    fi
    if [ -n "$snode" ]; then
        record T7.6 slider "tri-state-key node (extcon)" PASS "found at ${snode}" ""
    elif [ -r /sys/devices/virtual/switch/tri-state-key/state ] || [ -r /proc/tri-state-key/key_state ]; then
        record T7.6 slider "tri-state-key node (extcon)" WARN \
                "extcon node absent, legacy switch/proc node present" \
                "Kernel extcon driver preferred; bridge falls back to the legacy state node"
    else
        record T7.6 slider "tri-state-key node (extcon)" FAIL \
                "no extcon or legacy tri-state-key node readable" \
                "Check tri_state_key extcon driver in dmesg and udev tag in 999-droid-system.rules"
    fi

    # 2. slider bridge service running (process or defaultuser user unit)
    if pgrep -f oneplus-tristate-slider >/dev/null 2>&1; then
        record T7.6 slider "oneplus-tristate-slider bridge running" PASS "process alive" ""
    elif user_unit_active oneplus-tristate-slider.service; then
        record T7.6 slider "oneplus-tristate-slider bridge running" PASS "user unit active (defaultuser)" ""
    elif [ -x /usr/bin/oneplus-tristate-slider.sh ]; then
        record T7.6 slider "oneplus-tristate-slider bridge running" WARN \
                "script installed but not running" \
                "As defaultuser: systemctl --user enable --now oneplus-tristate-slider.service"
    else
        record T7.6 slider "oneplus-tristate-slider bridge running" FAIL \
                "/usr/bin/oneplus-tristate-slider.sh not installed" \
                "Install sparse/usr/bin/oneplus-tristate-slider.sh + user service from droid-configs"
    fi

    # 3. DT2W control node
    dnode=/proc/touchpanel/double_tap_enable
    if [ -r "$dnode" ]; then
        record T7.6 dt2w "DT2W control node (/proc/touchpanel/double_tap_enable)" PASS \
                "present, value=$(catf "$dnode" | tr -d '[:space:]')" ""
    else
        record T7.6 dt2w "DT2W control node (/proc/touchpanel/double_tap_enable)" FAIL \
                "node not readable" \
                "touchpanel kernel driver must expose double_tap_enable; check udev write permission for mce"
    fi

    # 4. mce DT2W config
    if [ -r /etc/mce/20-doubletap-guacamole.ini ]; then
        record T7.6 dt2w "mce DT2W config (20-doubletap-guacamole.ini)" PASS "installed" ""
    else
        record T7.6 dt2w "mce DT2W config (20-doubletap-guacamole.ini)" FAIL \
                "/etc/mce/20-doubletap-guacamole.ini missing" \
                "Install sparse/etc/mce/20-doubletap-guacamole.ini from droid-configs"
    fi
}

# =============================================================================
# T7.7 - Vibrator (AW8697), sensorfw, GNSS, battery/Warp charge
# =============================================================================
verify_misc() {
    # 1. vibrator node
    if [ -d /sys/class/leds/vibrator ]; then
        record T7.7 vibrator "AW8697 vibrator node (/sys/class/leds/vibrator)" PASS "present" ""
    else
        record T7.7 vibrator "AW8697 vibrator node (/sys/class/leds/vibrator)" FAIL \
                "missing" \
                "Check AW8697 driver in dmesg; ngfd cannot vibrate without it"
    fi

    # 2. ngfd (user service under user@100000.service on Sailfish 4.6)
    if unit_active ngfd || proc_grep '/usr/bin/ngfd'; then
        record T7.7 vibrator "ngfd (notification daemon)" PASS "active" ""
    else
        record T7.7 vibrator "ngfd (notification daemon)" FAIL "not active" \
                "systemctl status ngfd; test vibration with ngf-client"
    fi

    # 3. sensorfw
    if unit_active sensorfwd && [ -r /etc/sensorfw/sensord.conf ]; then
        record T7.7 sensors "sensorfw daemon + sensord.conf" PASS "active, config present" ""
    elif unit_active sensorfwd; then
        record T7.7 sensors "sensorfw daemon + sensord.conf" WARN \
                "daemon active but /etc/sensorfw/sensord.conf missing" \
                "sensorfw-qt5-hybris config not installed"
    else
        record T7.7 sensors "sensorfw daemon + sensord.conf" FAIL "sensorfwd not active" \
                "systemctl status sensorfwd; journalctl -u sensorfwd for HIDL sensors@2.0 binding errors"
    fi

    # 4. GNSS
    gpsconf=""
    for g in /vendor/etc/gps.conf /system/etc/gps.conf /etc/gps.conf; do
        if [ -r "$g" ]; then gpsconf="$g"; break; fi
    done
    if proc_grep 'vendor\.qti\.gnss' && [ -n "$gpsconf" ]; then
        record T7.7 gnss "GNSS HAL (vendor.qti.gnss) + gps.conf" PASS "service running, ${gpsconf}" ""
    elif [ -n "$gpsconf" ]; then
        record T7.7 gnss "GNSS HAL (vendor.qti.gnss) + gps.conf" WARN \
                "gps.conf at ${gpsconf} but no vendor.qti.gnss process seen" \
                "Check droid-hal-init started the gnss HAL service"
    else
        record T7.7 gnss "GNSS HAL (vendor.qti.gnss) + gps.conf" FAIL \
                "no gps.conf found and/or GNSS HAL not running" \
                "Provide gps.conf and ensure vendor.qti.gnss@* starts under droid-hal-init"
    fi

    # 5. battery / charge sysfs
    b=/sys/class/power_supply/battery
    cap="$(catf "${b}/capacity" | tr -d '[:space:]')"
    st="$(catf "${b}/status" | tr -d '[:space:]')"
    cur="$(catf "${b}/current_now" | tr -d '[:space:]')"
    if [ -n "$cap" ] && [ -n "$st" ]; then
        record T7.7 battery "battery sysfs (capacity/status/current_now)" PASS \
                "capacity=${cap}% status=${st} current_now=${cur}" ""
    else
        record T7.7 battery "battery sysfs (capacity/status/current_now)" FAIL \
                "cannot read ${b}/capacity|status|current_now" \
                "Check qcom,battery/power_supply driver nodes in dmesg"
    fi
}

# =============================================================================
# Output
# =============================================================================
emit_table() {
    printf '\n%-6s %-11s %-46s %-5s %s\n' "ID" "SUBSYS" "CHECK" "STATE" "DETAIL"
    printf '%s\n' "--------------------------------------------------------------------------------"
    while IFS='	' read -r rid rsub rchk rst rdet rfix; do
        printf '%-6s %-11s %-46s %-5s %s\n' "$rid" "$rsub" "$rchk" "$rst" "$rdet"
    done < "$RES_FILE"
    printf '%s\n' "--------------------------------------------------------------------------------"
    printf 'PASS: %d   WARN: %d   FAIL: %d\n' "$PASS_N" "$WARN_N" "$FAIL_N"
    if [ "$FAIL_N" -gt 0 ] || [ "$WARN_N" -gt 0 ]; then
        printf '\nRemediation hints (failed / warned checks only):\n'
        while IFS='	' read -r rid rsub rchk rst rdet rfix; do
            if { [ "$rst" = "FAIL" ] || [ "$rst" = "WARN" ]; } && [ -n "$rfix" ]; then
                printf '  [%s/%s] %s\n    FIX: %s\n' "$rid" "$rsub" "$rchk" "$rfix"
            fi
        done < "$RES_FILE"
    fi
}

emit_json() {
    total=$(wc -l < "$RES_FILE")
    i=0
    printf '{\n'
    printf '  "device": "guacamole",\n'
    printf '  "timestamp": "%s",\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    printf '  "results": [\n'
    while IFS='	' read -r rid rsub rchk rst rdet rfix; do
        i=$((i + 1))
        if [ "$i" -lt "$total" ]; then _c=','; else _c=''; fi
        printf '    {"id": "%s", "subsystem": "%s", "check": "%s", "status": "%s", "detail": "%s", "fix": "%s"}%s\n' \
            "$(json_escape "$rid")" \
            "$(json_escape "$rsub")" \
            "$(json_escape "$rchk")" \
            "$(json_escape "$rst")" \
            "$(json_escape "$rdet")" \
            "$(json_escape "$rfix")" \
            "$_c"
    done < "$RES_FILE"
    printf '  ],\n'
    printf '  "summary": {"pass": %d, "warn": %d, "fail": %d}\n' "$PASS_N" "$WARN_N" "$FAIL_N"
    printf '}\n'
}

# =============================================================================
# Main
# =============================================================================
msg "guacamole Phase 7A/7B hardware verification (read-only$( [ "$OPT_TEST_MOTOR" -eq 1 ] && printf ' + motor self-test' ))"
msg "subsystems: T7.1 display, T7.2 modem, T7.3 wifi/bt, T7.4 audio, T7.5 popup camera, T7.6 slider/dt2w, T7.7 misc"

verify_display
verify_modem
verify_wifi_bt
verify_audio
verify_popup_camera
if [ "$OPT_TEST_MOTOR" -eq 1 ]; then
    run_motor_test
fi
verify_slider_dt2w
verify_misc

if [ "$OPT_JSON" -eq 1 ]; then
    emit_json
else
    emit_table
fi

if [ "$FAIL_N" -gt 0 ]; then
    exit 2
fi
exit 0
