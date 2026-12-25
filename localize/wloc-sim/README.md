# macOS 系统级虚拟定位（wloc-sim）

macOS 27.3.1 起 Apple 封堵了 gs-loc MITM 路径（locationd 拒绝非 Apple CA、改用 tile/ARPC）。
本工具改用 macOS locationd 自带的「模拟定位」偏好（与 WLoc8 macOS 模式同一机制），
不依赖 MITM/CA，系统级生效，Apple 地图随之显示海外位置。

## 原理
向 locationd 写入（首次修改前备份原值到 `/var/db/wloc-manual-backup/`）：
- `LocationServicesEnabled = true`
- `AllowSimulatedLocations = true`
- `SimulatedLocationLatitude / SimulatedLocationLongitude / SimulatedLocationAccuracy`
- `SimulatedLocationType = 1`

写入位置：
- `/Library/Managed Preferences/com.apple.locationd.plist`（root）
- `_locationd` 的 ByHost 域 `com.apple.locationd`（launchctl asuser + defaults -currentHost）

随后重启 cfprefsd（root/_locationd）与 locationd，locationd 日志出现
`Using simulated location from defaults` / `@ClxSimulated, Fix, 1` 即生效。

## 用法（每次需管理员密码）
```bash
# 设定位置（默认 37.444786, -122.160670, 精度 25 → Palo Alto, CA）
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh set 37.444786 -122.160670 25" with administrator privileges'

# 查看
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh status" with administrator privileges'

# 还原真实定位
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh restore" with administrator privileges'
```

## 地图数据源
位置切到美国后，Apple 地图加载 Apple 国际瓦片（gspe*-ssl.ls.apple.com，海外数据 TomTom 等），
不再请求高德（autonavi.com）通道。
