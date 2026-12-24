#!/bin/bash
# Stops the daemon (which releases the fans back to the system) and removes it.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/Scripts/sudo-helper.sh"
LABEL="com.glassfan.fanctld"

echo "==> Stopping the daemon"
run_root launchctl bootout system/"$LABEL" 2>/dev/null || true
# bootout returns before the daemon has finished going.
for _ in $(seq 1 50); do
    launchctl print system/"$LABEL" >/dev/null 2>&1 || break
    sleep 0.2
done

echo "==> Making sure the fans are back under system control"
# Before the files go: with the binary gone nobody could give back what is still held.
# The first versions do not know the flag, and would start as a daemon instead.
DAEMON=/usr/local/libexec/glassfan/fanctld
{ grep -q -- --clear-lock "$DAEMON" 2>/dev/null && run_root "$DAEMON" --clear-lock; } \
    || echo "    Not checked: the installed daemon cannot do it."

echo "==> Removing files"
run_root rm -f "/Library/LaunchDaemons/${LABEL}.plist"
run_root rm -rf /usr/local/libexec/glassfan
run_root rm -f /var/run/glassfan.sock

echo "    (config is left at /Library/Application Support/GlassFan/config.json;"
echo "     delete it by hand if you want a clean slate)"
echo "Done."
