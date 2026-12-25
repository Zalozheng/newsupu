#!/bin/bash
# macOS 27.3.1+ 系统级虚拟定位（等同 WLoc8 macOS「虚拟定位」）
# 用法（需 root；macOS 可用 osascript 提权）：
#   ./sim-location.sh set [lat] [lon] [acc]   # 默认 37.444786 -122.160670 25（Palo Alto）
#   ./sim-location.sh restore                  # 还原为真实定位
#   ./sim-location.sh status                   # 查看当前模拟状态（root 可读）
set -u
BK="/var/db/wloc-manual-backup"
UUID=$(ioreg -rd1 -c IOPlatformExpertDevice | awk -F'"' '/IOPlatformUUID/{print toupper($4)}')
BYHOST="/private/var/db/locationd/Library/Preferences/ByHost"
HOSTFILE="$BYHOST/com.apple.locationd.$UUID.plist"
MANAGED="/Library/Managed Preferences/com.apple.locationd.plist"
UIDL=$(dscl . -read /Users/_locationd UniqueID | awk '{print $2}')
as_loc() { launchctl asuser "$UIDL" /usr/bin/sudo -n -H -u _locationd /usr/bin/defaults -currentHost "$@"; }
restart_loc() {
  for p in $(pgrep -x cfprefsd); do
    u=$(ps -o user= -p "$p" | tr -d ' ')
    if [ "$u" = root ] || [ "$u" = _locationd ]; then kill -TERM "$p" 2>/dev/null; fi
  done
  old=$(pgrep -x locationd | head -1); echo "old locationd=$old"
  kill -TERM "$old" 2>/dev/null
  for i in $(seq 1 40); do
    sleep 0.25; new=$(pgrep -x locationd | head -1)
    [ -n "$new" ] && [ "$new" != "$old" ] && { echo "new locationd=$new"; return 0; }
  done
  echo "locationd did not restart" >&2; return 1
}
cmd="${1:-status}"
case "$cmd" in
  set)
    LAT="${2:-37.444786}"; LON="${3:--122.160670}"; ACC="${4:-25}"
    [ "$(id -u)" = 0 ] || { echo "need root" >&2; exit 1; }
    mkdir -p "$BK"; chmod 700 "$BK"
    if [ ! -f "$BK/.saved" ]; then
      cp -p "$HOSTFILE" "$BK/$(basename "$HOSTFILE")" 2>/dev/null || echo absent > "$BK/$(basename "$HOSTFILE").absent"
      cp -p "$MANAGED" "$BK/com.apple.locationd.managed.plist" 2>/dev/null || echo absent > "$BK/com.apple.locationd.managed.plist.absent"
      date > "$BK/.saved"
    fi
    /usr/bin/python3 - "$MANAGED" "$LAT" "$LON" "$ACC" <<'PY' || exit 1
import sys, os, plistlib
managed, lat, lon, acc = sys.argv[1:5]
vals = {"LocationServicesEnabled": True, "AllowSimulatedLocations": True,
        "SimulatedLocationLatitude": float(lat), "SimulatedLocationLongitude": float(lon),
        "SimulatedLocationAccuracy": float(acc), "SimulatedLocationType": 1}
cur = {}
if os.path.exists(managed):
    with open(managed, 'rb') as f:
        try: cur = plistlib.load(f)
        except Exception: cur = {}
cur.update(vals)
os.makedirs(os.path.dirname(managed), exist_ok=True)
with open(managed, 'wb') as f: plistlib.dump(cur, f, fmt=plistlib.FMT_BINARY)
os.chown(managed, 0, 0); os.chmod(managed, 0o644)
print("managed ok:", {k: cur[k] for k in vals})
PY
    ok=1
    as_loc write com.apple.locationd LocationServicesEnabled -bool true || ok=0
    as_loc write com.apple.locationd AllowSimulatedLocations -bool true || ok=0
    as_loc write com.apple.locationd SimulatedLocationLatitude -float "$LAT" || ok=0
    as_loc write com.apple.locationd SimulatedLocationLongitude -float "$LON" || ok=0
    as_loc write com.apple.locationd SimulatedLocationAccuracy -float "$ACC" || ok=0
    as_loc write com.apple.locationd SimulatedLocationType -int 1 || ok=0
    [ "$ok" = 1 ] || { echo "defaults write failed" >&2; exit 1; }
    restart_loc || exit 3
    sleep 1
    as_loc read com.apple.locationd
    ;;
  restore)
    [ "$(id -u)" = 0 ] || { echo "need root" >&2; exit 1; }
    if [ -f "$BK/$(basename "$HOSTFILE")" ]; then cp -p "$BK/$(basename "$HOSTFILE")" "$HOSTFILE"; else as_loc delete com.apple.locationd AllowSimulatedLocations 2>/dev/null; as_loc delete com.apple.locationd SimulatedLocationLatitude 2>/dev/null; as_loc delete com.apple.locationd SimulatedLocationLongitude 2>/dev/null; as_loc delete com.apple.locationd SimulatedLocationAccuracy 2>/dev/null; as_loc delete com.apple.locationd SimulatedLocationType 2>/dev/null; fi
    if [ -f "$BK/com.apple.locationd.managed.plist" ]; then cp -p "$BK/com.apple.locationd.managed.plist" "$MANAGED"; else rm -f "$MANAGED"; fi
    restart_loc || exit 3
    echo restored
    ;;
  status)
    as_loc read com.apple.locationd 2>&1
    ;;
  *) echo "usage: $0 set [lat lon acc] | restore | status" >&2; exit 2 ;;
esac
