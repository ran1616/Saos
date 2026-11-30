#!/bin/sh
# OnePlus 7 Pro Tri-State Alert Slider -> Sailfish OS Profile Bridge
STATE_NODE="/sys/devices/virtual/switch/tri-state-key/state"
[ -r "$STATE_NODE" ] || STATE_NODE="/proc/tri-state-key/key_state"

SILENT_VAL="1"
VIBRATE_VAL="2"
RING_VAL="3"

LAST_VAL=""
while true; do
  if [ -r "$STATE_NODE" ]; then
    CUR_VAL=$(cat "$STATE_NODE" 2>/dev/null)
    if [ -n "$CUR_VAL" ] && [ "$CUR_VAL" != "$LAST_VAL" ]; then
      case "$CUR_VAL" in
        "$SILENT_VAL")
          profileclient -p silent
          ;;
        "$VIBRATE_VAL")
          profileclient -p meeting
          ;;
        "$RING_VAL")
          profileclient -p general
          ;;
      esac
      LAST_VAL="$CUR_VAL"
    fi
  fi
  sleep 0.3
done
