#!/bin/bash
# Installs the fan daemon. Runs as root, launched by the app through the system
# authorisation dialog.
#
# Lives inside the app bundle on purpose: a root script must not sit anywhere the
# user (or anything running as the user) can rewrite between the write and the run.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
LABEL="com.glassfan.fanctld"
DEST="/usr/local/libexec/glassfan"
PLIST="/Library/LaunchDaemons/${LABEL}.plist"
MFC_LABEL="com.crystalidea.macsfancontrol.smcwrite"

# Another utility holding the same SMC keys would fight this daemon.
if pgrep -f "$MFC_LABEL" >/dev/null 2>&1; then
    echo "stopping $MFC_LABEL"
    launchctl bootout system/"$MFC_LABEL" 2>/dev/null || true
fi

# The app used to be MacFans. Take its daemon down and carry its config over,
# so an upgrade is not a second daemon fighting the first over the same fans.
OLD_LABEL="com.macfans.fanctld"
if [[ -f "/Library/LaunchDaemons/${OLD_LABEL}.plist" ]]; then
    echo "removing the MacFans daemon"
    launchctl bootout system/"$OLD_LABEL" 2>/dev/null || true
    rm -f "/Library/LaunchDaemons/${OLD_LABEL}.plist"
    rm -rf /usr/local/libexec/macfans
    rm -f /var/run/macfans.sock
fi
if [[ -f "/Library/Application Support/MacFans/config.json" && ! -f "/Library/Application Support/GlassFan/config.json" ]]; then
    echo "carrying the MacFans config over"
    mkdir -p "/Library/Application Support/GlassFan"
    mv "/Library/Application Support/MacFans/config.json" "/Library/Application Support/GlassFan/config.json"
fi

mkdir -p "$DEST"
# -X leaves the app's extended attributes behind. An app downloaded from a release
# carries the quarantine flag on every file inside it; opening the app clears it for
# the app, not for a copy of its daemon, and a quarantined binary launched by launchd
# is refused. The daemon is installed as a file of our own, not a download.
#
# Under another name first, then moved over: the old daemon is still running from this
# file, and written over in place it keeps its old signature in the kernel, which can
# then kill every start of the new one.
cp -X "$HERE/fanctld" "$DEST/fanctld.new"
xattr -c "$DEST/fanctld.new" 2>/dev/null || true
chown root:wheel "$DEST/fanctld.new"
chmod 755 "$DEST/fanctld.new"
mv -f "$DEST/fanctld.new" "$DEST/fanctld"

cp -X "$HERE/com.glassfan.fanctld.plist" "$PLIST"
xattr -c "$PLIST" 2>/dev/null || true
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

launchctl bootout system/"$LABEL" 2>/dev/null || true
# bootout returns before the old daemon has finished going - on the way out it
# hands the fans back and saves its history - and bootstrapping the label while
# it is still leaving fails with "Bootstrap failed: 5: Input/output error". That
# is what an update ran into. Wait for it to be gone, then give bootstrap a few
# tries in case launchd is still tidying up after it.
for _ in $(seq 1 50); do
    launchctl print system/"$LABEL" >/dev/null 2>&1 || break
    sleep 0.2
done
for attempt in 1 2 3 4 5; do
    if launchctl bootstrap system "$PLIST"; then
        break
    fi
    if [[ $attempt -eq 5 ]]; then
        echo "launchctl bootstrap failed"
        exit 1
    fi
    sleep 1
done

echo "installed"
