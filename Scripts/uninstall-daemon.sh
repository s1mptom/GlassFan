#!/bin/bash
# Stops and removes the fan daemon. Stopping it hands the fans back to the system.
set -euo pipefail
LABEL="com.glassfan.fanctld"

launchctl bootout system/"$LABEL" 2>/dev/null || true
# bootout returns before the daemon has finished going. Once it has, ask the SMC itself
# whether anything is still held: with the binary gone nobody could give it back.
for _ in $(seq 1 50); do
    launchctl print system/"$LABEL" >/dev/null 2>&1 || break
    sleep 0.2
done
/usr/local/libexec/glassfan/fanctld --clear-lock || true
rm -f "/Library/LaunchDaemons/${LABEL}.plist"
rm -rf /usr/local/libexec/glassfan
rm -f /var/run/glassfan.sock
rm -f "/Library/Application Support/GlassFan/history.json"

# Leftovers of the MacFans-era install, if any.
launchctl bootout system/com.macfans.fanctld 2>/dev/null || true
rm -f /Library/LaunchDaemons/com.macfans.fanctld.plist
rm -rf /usr/local/libexec/macfans
rm -f /var/run/macfans.sock
echo "removed"
