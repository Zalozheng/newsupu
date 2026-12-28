#!/bin/bash
# fix_news.sh run：快捷指令无交互运行。只刷新设备地区，不重置 App 数据、代理、证书或模拟定位。
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$HOME"
LABEL="com.zalo.fixnews"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"
SUDOERS="/etc/sudoers.d/fix_news"
SCRIPT_PATH="$HOME/fix_news.sh"
UID_NUM="$(id -u)"

is_enabled() {
  [ -f "$PLIST" ] && launchctl print "gui/${UID_NUM}/${LABEL}" >/dev/null 2>&1
}

enable_boot() {
  mkdir -p "$HOME/Library/LaunchAgents"
  local staging
  staging=$(mktemp "$PLIST.tmp.XXXXXX")
  cat << PLIST_EOF > "$staging"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>${SCRIPT_PATH}</string>
        <string>--boot</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/tmp/fix_news.log</string>
    <key>StandardErrorPath</key>
    <string>/tmp/fix_news.log</string>
</dict>
</plist>
PLIST_EOF
  plutil -lint "$staging" >/dev/null
  launchctl bootout "gui/${UID_NUM}" "$PLIST" 2>/dev/null || true
  mv -f "$staging" "$PLIST"
  launchctl bootstrap "gui/${UID_NUM}" "$PLIST"
  echo "✅ 已开启开机自启（登录后延迟 15 秒后台执行，日志：/tmp/fix_news.log）"
}

disable_boot() {
  launchctl bootout "gui/${UID_NUM}" "$PLIST" 2>/dev/null || true
  rm -f "$PLIST"
  echo "🛑 已关闭开机自启"
}

mode=${1:-interactive}
case "$mode" in
  status) if is_enabled; then echo "开机自启：已开启"; else echo "开机自启：已关闭"; fi; exit 0 ;;
  on) enable_boot; exit 0 ;;
  off) disable_boot; exit 0 ;;
  --boot) sleep 15 ;;
  run|--check|--refresh-closed) ;;
  interactive)
    echo "只在地区异常时备份并刷新地区状态；将正常退出并重开 News 和地图。"
    read -r -p "按回车继续，Control-C 取消。" _ ;;
  *) echo "用法：$0 run | --check | status | on | off" >&2; exit 2 ;;
esac
if ! cc=$(curl -fsS --connect-timeout 5 --max-time 12 'https://gspe1-ssl.ls.apple.com/pep/gcc' | tr -d '[:space:]'); then
  echo "无法检查 Apple 出口，保留现状。请检查 Shadowrocket 的 applemap 分组。" >&2
  exit 1
fi
echo "Apple 出口地区：${cc:-无法读取}"
if [[ "$cc" != US ]]; then
  echo "未刷新。请在小火箭 → 代理分组 → applemap 选择实测为 US 的线路（首选 VLESS-美国08）。" >&2
  exit 1
fi
/usr/bin/python3 - "$mode" <<'PYREFRESH'
from pathlib import Path
from datetime import datetime
import os, fcntl, plistlib, shutil, subprocess as sp, sys, time
home=Path.home()
root=Path('/private/var/db/com.apple.countryd')
cache=root/'countryCodeCache.plist'
geo=home/'Library/Caches/GeoServices/DirectReadConfigStore.plist'
def regions():
    if not cache.is_file(): return {}
    d=plistlib.loads(cache.read_bytes())['$objects']
    return {k:[d[d[i.data]['CountryCode'].data] for i in d[v.data].get('NS.objects',[])]
            for k,v in d[1].items() if k in ('CombinedEstimate','LocalCountryEstimatesGeoIP','LocalCountryEstimatesWiFiAPs') and getattr(v,'data',0)}
def gcode():
    return plistlib.loads(geo.read_bytes()).get('DeviceCountryCodeSourced',{}).get('cc') if geo.exists() else None
base=home/'Library/Application Support/NewsMapsFix'
mode=sys.argv[1]
if mode!='--check':
    base.mkdir(parents=True,mode=0o700,exist_ok=True)
    lock=(base/'refresh.lock').open('a')
    try: fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    except BlockingIOError: sys.exit('另一次刷新仍在执行。')
r=regions()
print("系统地区：",r.get('CombinedEstimate'),"地图：",gcode(),"Wi-Fi：",r.get('LocalCountryEstimatesWiFiAPs'),flush=True)
if sys.argv[1]=='--check':sys.exit(0)
if r.get('CombinedEstimate')==['US'] and gcode() in ('US',None):
    print("系统已是 US，不需要重置缓存。");sys.exit(0)
def safe():
    if root.is_symlink() or root.stat().st_uid!=0 or list(root.iterdir())!=[cache] or cache.is_symlink() or not cache.is_file() or cache.stat().st_uid!=0:
        sys.exit('系统缓存结构已变化，停止刷新。')
safe()
stop=['/usr/bin/killall','-9','countryd','geod','locationd','eligibilityd']
clear=['/usr/bin/find',str(root),'-mindepth','1','-delete']
for cmd in (stop,clear):
    if sp.run(['/usr/bin/sudo','-nl',*cmd],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode:
        sys.exit('本机未配置原工具的刷新权限；没有改动系统权限。')
for folder in base.iterdir():
    if folder.name[:8].isdigit() and (folder/'countryCodeCache.plist').exists() and time.time()-folder.stat().st_mtime<120:
        sys.exit('两分钟内已刷新过，请稍后再试。')
def running(name):
    rc=sp.run(['/usr/bin/pgrep','-u',str(os.getuid()),'-x',name],stdout=sp.DEVNULL).returncode
    if rc not in (0,1):sys.exit('无法确认应用状态，已停止。')
    return rc==0
apps=('News','Maps')
for app in apps:
    if running(app):
        if mode=='--refresh-closed':sys.exit('请先退出 '+app)
        # 仅请求正常退出；若系统拒绝自动化或应用仍在工作，不强制终止。
        sp.run(['/usr/bin/osascript','-e','tell application "'+app+'" to quit'],check=True,timeout=16)
for _ in range(30):
    if not any(running(n) for n in apps):break
    time.sleep(0.2)
else:sys.exit('News 或地图未退出，保留现有数据。')
safe()
b=base/datetime.now().strftime('%Y%m%d-%H%M%S')
b.mkdir(mode=0o700)
for f in (cache,geo):
    if f.exists():
        if f.is_symlink() or not f.is_file():sys.exit('缓存文件类型异常。')
        shutil.copy2(f,b/f.name)
        if f.read_bytes()!=(b/f.name).read_bytes():sys.exit('缓存已变化，停止刷新。')
print('已备份：',b,flush=True)
sp.run(['/usr/bin/sudo','-n',*stop],check=True)
safe()
if cache.read_bytes()!=(b/cache.name).read_bytes():sys.exit('缓存已更新，停止清理。')
sp.run(['/usr/bin/sudo','-n',*clear],check=True)
# 只移动单一地区记录，发现其他键则原样保留整个文件。绝不清空 GeoServices 或 News 目录。
if (geo.exists() and not geo.is_symlink() and (b/geo.name).exists()
        and geo.read_bytes()==(b/geo.name).read_bytes()
        and set(plistlib.loads(geo.read_bytes()))=={'DeviceCountryCodeSourced'} and gcode()!='US'):
    geo.rename(b/'previous-geo.plist')
print('地区缓存已刷新。Wi-Fi 仍可能重新报告本地地区，须以 News 实际加载为准。')
if mode!='--refresh-closed':
    time.sleep(2)
    for app in ('Maps','News'):
        sp.run(['/usr/bin/open','-g','-a',app],check=True)
        time.sleep(3)
    for _ in range(12):
        if regions().get('CombinedEstimate')==['US'] and gcode()=='US':
            print('已确认：系统和地图地区均为 US。')
            break
        time.sleep(1)
    else:sys.exit('地区尚未确认 US；请稍后运行 /Users/zalo/fix_news.sh --check 检查。')
PYREFRESH
