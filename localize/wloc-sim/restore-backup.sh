#!/bin/bash
set -u
exec >> /tmp/wloc_restore.log 2>&1
echo "== $(date) restore"
BK="/var/db/wloc-manual-backup"
UUID=$(ioreg -rd1 -c IOPlatformExpertDevice | awk -F'"' '/IOPlatformUUID/{print toupper($4)}')
BYHOST="/private/var/db/locationd/Library/Preferences/ByHost"
HOSTFILE="$BYHOST/com.apple.locationd.$UUID.plist"
MANAGED="/Library/Managed Preferences/com.apple.locationd.plist"
if [ -f "$BK/$(basename "$HOSTFILE")" ]; then cp -p "$BK/$(basename "$HOSTFILE")" "$HOSTFILE"; else rm -f "$HOSTFILE"; fi
if [ -f "$BK/com.apple.locationd.managed.plist" ]; then cp -p "$BK/com.apple.locationd.managed.plist" "$MANAGED"; else rm -f "$MANAGED"; fi
chown _locationd "$HOSTFILE" 2>/dev/null; chmod 600 "$HOSTFILE" 2>/dev/null
chown root:wheel "$MANAGED" 2>/dev/null; chmod 644 "$MANAGED" 2>/dev/null
for p in $(pgrep -x cfprefsd); do u=$(ps -o user= -p $p | tr -d ' '); [ "$u" = root ] || [ "$u" = _locationd ] && kill -TERM $p 2>/dev/null; done
old=$(pgrep -x locationd | head -1); kill -TERM "$old" 2>/dev/null
for i in $(seq 1 40); do sleep 0.25; new=$(pgrep -x locationd | head -1); [ -n "$new" ] && [ "$new" != "$old" ] && break; done
echo "restored; new locationd pid=${new:-NONE}"; echo DONE
