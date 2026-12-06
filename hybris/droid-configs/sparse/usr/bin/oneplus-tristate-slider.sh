#!/bin/sh
# =============================================================================
# oneplus-tristate-slider.sh
# OnePlus 7 Pro (guacamole) Tri-State Alert Slider -> Sailfish OS profile
# bridge (com.nokia.profiled on the session bus).
#
# Reads the soc:tri_state_key extcon cable states (active-LOW convention per
# kernel drivers/tri_state_key/tri_state_key.c):
#
#   0,1,1  MODE_MUTE (top)            -> Pure Silent (silent + vibra Off)
#   1,0,1  MODE_DO_NOT_DISTURB (mid)  -> Vibrate     (silent + vibra On)
#   1,1,0  MODE_NORMAL (bottom)      -> Ring        (general + vibra On)
#
# Transient combinations (1,1,1 etc.) are ignored without touching LAST_STATE.
# If dbus-send fails (profiled still starting), LAST_STATE is NOT locked so
# the bridge retries on the next poll.
#
# 100% POSIX sh / busybox ash compatible.
# =============================================================================
set -u

DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/dbus/user_bus_socket}"
export DBUS_SESSION_BUS_ADDRESS

log() { echo "[tristate] $*" >&2; }

# --- profiled helpers ---------------------------------------------------------
profiled_set_value() { # <profile> <vibrating.alert.enabled value>
    dbus-send --session --type=method_call --dest=com.nokia.profiled \
        /com/nokia/profiled com.nokia.profiled.set_value \
        string:"$1" string:"vibrating.alert.enabled" string:"$2" \
        >/dev/null 2>&1
}

profiled_set_profile() { # <profile>
    dbus-send --session --type=method_call --dest=com.nokia.profiled \
        /com/nokia/profiled com.nokia.profiled.set_profile \
        string:"$1" >/dev/null 2>&1
}

apply_mode() { # <mode>; returns 0 only when both dbus calls succeeded
    case "$1" in
        mute)    # Pure Silent: silent profile, vibrating alert Off
            profiled_set_value silent Off && profiled_set_profile silent ;;
        vibrate) # Vibrate: silent profile, vibrating alert On
            profiled_set_value silent On && profiled_set_profile silent ;;
        ring)    # Ring: general profile, vibrating alert On
            profiled_set_value general On && profiled_set_profile general ;;
        *) return 1 ;;
    esac
}

# --- locate the tri-state key state source ------------------------------------
find_extcon_dir() {
    e=""
    for e in /sys/devices/platform/soc/soc:tri_state_key/extcon/extcon*; do
        [ -d "$e" ] && { printf '%s' "$e"; return 0; }
    done
    for e in /sys/class/extcon/extcon*; do
        [ -d "$e" ] || continue
        if [ "$(cat "$e/name" 2>/dev/null)" = "soc:tri_state_key" ]; then
            printf '%s' "$e"; return 0
        fi
    done
    return 1
}

EXTCON_DIR=""
LEGACY_NODE=""

probe_nodes() {
    EXTCON_DIR="$(find_extcon_dir || true)"
    if [ -z "$EXTCON_DIR" ]; then
        if [ -r /sys/devices/virtual/switch/tri-state-key/state ]; then
            LEGACY_NODE=/sys/devices/virtual/switch/tri-state-key/state
        elif [ -r /proc/tri-state-key/key_state ]; then
            LEGACY_NODE=/proc/tri-state-key/key_state
        fi
    fi
}

read_state() { # prints "c0,c1,c2" (extcon) or raw value (legacy node)
    if [ -n "$EXTCON_DIR" ]; then
        c0="$(cat "$EXTCON_DIR/cable.0/state" 2>/dev/null | tr -d '[:space:]')"
        c1="$(cat "$EXTCON_DIR/cable.1/state" 2>/dev/null | tr -d '[:space:]')"
        c2="$(cat "$EXTCON_DIR/cable.2/state" 2>/dev/null | tr -d '[:space:]')"
        printf '%s,%s,%s' "${c0:-x}" "${c1:-x}" "${c2:-x}"
    elif [ -n "$LEGACY_NODE" ]; then
        cat "$LEGACY_NODE" 2>/dev/null | tr -d '[:space:]'
    else
        printf ''
    fi
}

probe_nodes
if [ -n "$EXTCON_DIR" ]; then
    log "extcon dir: $EXTCON_DIR"
elif [ -n "$LEGACY_NODE" ]; then
    log "extcon absent, using legacy node: $LEGACY_NODE"
else
    log "no tri-state node yet - will keep probing"
fi

LAST_STATE=""
while true; do
    # Re-probe until a node shows up (boot race with extcon driver init)
    if [ -z "$EXTCON_DIR" ] && [ -z "$LEGACY_NODE" ]; then
        probe_nodes
        if [ -z "$EXTCON_DIR" ] && [ -z "$LEGACY_NODE" ]; then
            sleep 1
            continue
        fi
    fi

    STATE="$(read_state)"
    if [ -n "$STATE" ] && [ "$STATE" != "$LAST_STATE" ]; then
        MODE=""
        case "$STATE" in
            # kernel active-LOW: exactly one cable LOW per stable position
            0,1,1) MODE=mute ;;    # MODE_MUTE (top)          -> Pure Silent
            1,0,1) MODE=vibrate ;; # MODE_DO_NOT_DISTURB (mid)-> Vibrate
            1,1,0) MODE=ring ;;    # MODE_NORMAL (bottom)     -> Ring
            1|2|3) # legacy switch/proc node values (1/2/3)
                case "$STATE" in
                    1) MODE=mute ;;
                    2) MODE=vibrate ;;
                    3) MODE=ring ;;
                esac ;;
            *) MODE="" ;;          # transient (1,1,1 ...) - ignore
        esac

        if [ -n "$MODE" ]; then
            if apply_mode "$MODE"; then
                log "state ${LAST_STATE:-<none>} -> ${STATE} (${MODE})"
                LAST_STATE="$STATE"
            else
                # profiled not ready yet (session still starting):
                # do NOT lock LAST_STATE, retry on the next poll
                log "dbus-send failed for ${STATE} (${MODE}) - retrying"
            fi
        fi
        # transient combinations never overwrite LAST_STATE
    fi
    sleep 0.25
done
