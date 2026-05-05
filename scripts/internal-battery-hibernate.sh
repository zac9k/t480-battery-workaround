#!/bin/bash

BAT="BAT0"
CAP="/sys/class/power_supply/$BAT/capacity"
STAT="/sys/class/power_supply/$BAT/status"
STATE="/run/internal-battery-prev"

# Exit quietly if battery not present
[ -r "$CAP" ] || exit 0
[ -r "$STAT" ] || exit 0

get_cap() {
    cat "$CAP" 2>/dev/null
}

get_status() {
    cat "$STAT" 2>/dev/null
}

# Initialize state on first run
if [ ! -f "$STATE" ]; then
    get_cap > "$STATE"
    sleep 5
fi

while true; do
    PREV=$(cat "$STATE")
    CURR=$(get_cap)
    STATUS=$(get_status)

    # Update state first to prevent loops after resume
    echo "$CURR" > "$STATE"

    # Only hibernate if battery is actively discharging
    if [ "$STATUS" = "Discharging" ]; then
        if [ "$PREV" -gt 0 ] && [ "$CURR" -eq 0 ]; then
            logger "Internal battery transitioned $PREV% → 0% while discharging. Hibernating."
            systemctl hibernate
            sleep 30
        fi
    fi

    sleep 5
done