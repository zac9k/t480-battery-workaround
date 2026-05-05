# ThinkPad T480 Battery Handoff Workaround (Linux)
## Overview

Some ThinkPad T480 laptops exhibit abrupt shutdowns when the internal battery reaches 0% instead of handing off to the external hot-swappable battery. This appears most commonly with aftermarket internal batteries but may affect OEM batteries as well.

This guide documents a safe, minimal workaround that prevents the abrupt shutdowns by instead forcing the system to hibernate when the internal battery transitions from any non-zero percentage to 0%.

This is a workaround, **not** a firmware fix. Recalibrating the internal battery via Lenovo Vantage on Windows may resolve the issue initially, but the abrupt shutdowns will still occur. Replacing the internal battery with a genuine Lenovo OEM battery is the recommended long-term solution. The model number of the Lenovo OEM internal battery for the T480 is `01AV421`. Other model numbers may be compatible.
 
---

## Background / Root Cause Analysis

The ThinkPad T480 uses a dual-battery Power Bridge design consisting of:
- an internal non-removable battery,
- an external hot-swappable battery

Battery selection and handoff is managed by the system's embedded controller (EC). Under normal conditions, the EC switches from the internal battery to the external battery before the internal battery is fully drained (typically at 5%), and before the internal battery voltage collapses.

### The Expected Behavior 

1. Internal battery drains to 5%
2. EC predicts depletion
3. EC hands off to external battery
4. System continues running uninterrupted

### Observed Failure

1. Internal battery drains to 5%
2. Battery percentage remains at 5% for longer than expected
3. Battery reports 0%
4. System abruptly shuts off

This failure point was observed on Debian 13 with the following command:

```bash
watch -n 5 upower -i /org/freedesktop/UPower/devices/battery_BAT0
```

---

## Design of the Workaround

### Design Requirements

This solution was designed to meet the following constraints:

1. Run automatically as a background service
2. Hibernate only when the battery transitions from any non-zero percentage to 0%
3. Never hibernate if the battery remains at 0%
4. Remain safe across:
	- shutdown,
	- suspend/resume,
	-  power loss

### Why Hibernation Was Chosen

Several possible actions could be taken when the internal battery reaches 0%, including shutdown or suspend. Hibernation was chosen because it is the only option that reliably preserves system state without requiring continued power.

- **Shutdown** safely powers off the system but terminates all running applications and loses any unsaved work.
- **Suspend (sleep)** keeps the system state in RAM, which requires continuous power. At the moment the battery reaches 0%, there is no guarantee that sufficient power remains to maintain RAM contents, making suspend unreliable in this scenario.
- **Hibernation** writes the full system state to disk and then powers off. This ensures:
  - No reliance on remaining battery power
  - Preservation of the user’s session
  - Reduced risk of data loss compared to abrupt shutdown

### Design Rationale

#### Key Ideas

- Poll the internal battery's reported capacity
- Store the previous value in `/run` (RAM-backed, cleared on reboot)
- Trigger hibernation only on a state transition
- Use `systemd` for supervision and lifecycle management

#### What This Avoids

- EC timing races
- Voltage jitter
- ACPI quirks
- Reliance on unreliable udev battery events

---

## Installation

> **Note:** Commands use `sudo`. The system user is assumed to ***not*** be root.

---

### 1. Create the Script

Create the script in `/usr/local/sbin` (administrator-only system scripts):

```bash
sudo nano /usr/local/sbin/internal-battery-hibernate.sh
```

Paste the following **exactly**:

```ini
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
```

Save and exit.

### 2. Make the Script Executable

```bash
sudo chmod +x /usr/local/sbin/internal-battery-hibernate.sh
```

### 3. Create the systemd Service

```bash
sudo nano /etc/systemd/system/internal-battery-hibernate.service
```

Paste:

```ini
[Unit]
Description=Hibernate on Internal Battery 0% Transition
After=multi-user.target

[Service]
Type=simple
ExecStart=/usr/local/sbin/internal-battery-hibernate.sh
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
```

Save and exit.

### 4. Enable and Start the Service

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now internal-battery-hibernate.service
```

### 5. Verifying Operation

To monitor logs:

```bash
sudo journalctl -u internal-battery-hibernate.service -f
```

Expected behavior:

- No output during normal operation
- A single log entry when triggered, for example:

```text
Internal battery transitioned 3% → 0% while discharging. Hibernating.
```

---

## Disabling or Removing the Workaround

To disable and remove everything cleanly:

```bash
sudo systemctl disable --now internal-battery-hibernate.service
sudo rm /etc/systemd/system/internal-battery-hibernate.service
sudo rm /usr/local/sbin/internal-battery-hibernate.sh
sudo systemctl daemon-reload
```

---

## Notes and Caveats

- This workaround **does not modify firmware**
- It does not “fix” the battery or EC behavior
- It simply attempts to prevent the system from reaching a known EC failure condition
- Suspend and hybrid sleep are not recommended while using this workaround
- Replacing the internal battery with a **genuine Lenovo OEM battery** is strongly recommended

---

## Why This Works

On affected systems, the internal battery voltage collapses faster than the EC can safely hand off power. Linux allows the battery to drain to `0%`, triggering a race condition that can result in sudden power loss.

By hibernating *at the exact transition point*, the EC is never forced to perform the handoff under unstable conditions.