# macOS 虚拟定位 + Apple Maps 美国数据源（wloc-sim）

> 适用：本机 macOS 27.3.1（26C91）。2026-12-25 实测可用。
> 当前状态：系统级定位在 **Palo Alto, CA（37.444786, -122.160670，精度 25m）**；
> Apple Maps 蓝点显示在美国，加载 Apple **国际瓦片**（`gspe19-ssl.ls.apple.com` 等，Apple/TomTom 系），不再走中国区高德通道。

![Apple Maps 美国 Palo Alto（国际瓦片）](maps-palo-alto.png)

## 两个部分（缺一不可）

| 部分 | 作用 | 依赖 |
| --- | --- | --- |
| **1. locationd 模拟定位** | 让系统定位（蓝点）变成美国坐标 | 无第三方依赖，不靠 MITM |
| **2. Apple Maps 国别改写** | 让地图使用美国/国际图源，而不是中国区高德 | Shadowrocket 的 HTTPS 解密 + 1 张自签 CA |

> **为什么定位好了还要第 2 部分？**
> macOS 27.3.1 已封堵旧 wloc 的 `gs-loc` MITM 路线；改用系统模拟定位后定位虽成功，
> 但 Apple Maps 仍会按设备国别拉取中国区瓦片。实测：**关闭 Shadowrocket「HTTPS 解密」并删掉 CA 后**，
> Maps 立刻回退高德（请求 `gspe19-cn-ssl.ls.apple.com` 等）、地图瓦片空白。
> 所以保留了 Shadowrocket 的 HTTPS 解密，但只用于把
> `gspe35-ssl.ls.apple.com/geo_manifest/dynamic/config` 的 `country_code=CN` 改写为 `US`
> （配置里的 302 重写 + GeoManifest 脚本），不用于定位。定位完全由 locationd 模拟。

## 当前配置快照（2026-12-25 23:49）

- 模拟定位坐标：`37.444786, -122.160670`，精度 `25`，`SimulatedLocationType=1`
- 备份原始定位偏好：`/var/db/wloc-manual-backup/`（root only）
- Shadowrocket 当前配置：`autossr_local.conf`
  - 「HTTPS 解密」：**开启**
  - 证书：`Shadowrocket 2026-12-25 23:48:39`（login.keychain，用户信任域 trustRoot）
  - 这是钥匙串里**唯一一张** Shadowrocket CA；旧 CA（00:27:00、23:18:55、23:19:08）已清理
  - MITM 域名：`gs-loc.apple.com`、`gsp-ssl.ls.apple.com`、`gspe35-ssl.ls.apple.com`
  - 地图改写规则：`template.conf` 第 100 行（302 重写 CN→US）；第 103 行 GeoManifest 脚本
    （脚本 URL 指向 `https://raw.githubusercontent.com/Zalozheng/newsupu/main/geo_manifest.js`，
    须能访问该地址，当前经代理正常；若失效可改成本地 `Scripts/geo_manifest.js` 的 `script-path`）
  - `autossr_local.conf` 里对应规则在文件内自动生成，改 `template.conf` 后重跑
    `一键更新规则与脚本.command` 再在 Shadowrocket 里「更新配置/编译配置」
- Tunnel 日志（`~/Library/Group Containers/group.com.liguangming.Shadowrocket/Library/Caches/DebugLogs/PacketTunnel-*.log`）验证点：
  - `rule manager mitm cert trusted => 1`
  - `gspe35-ssl.ls.apple.com` 命中 `mitm ssl host`
  - `~/Library/Caches/GeoServices/DirectReadConfigStore.plist` 中 `cc = US`
  - 瓦片基线请求：`gspe19-ssl`、`gspe19-2-ssl`、`gspe12-ssl` 等（非 `-cn-`）

## 用法

所有 `set/restore` 需要管理员权限（会弹一次密码框）。

```bash
# 1) 设置位置（不写参数 = 默认 Palo Alto 37.444786, -122.160670, 25）
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh set 37.444786 -122.160670 25" with administrator privileges'
#    例：纽约
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh set 40.7128 -74.0060 25" with administrator privileges'

# 2) 查看当前 locationd 写入的模拟值
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh status" with administrator privileges'

# 3) 还原真实定位（恢复首次运行前备份的原值）
osascript -e 'do shell script "/Users/zalo/newsupu/localize/wloc-sim/sim-location.sh restore" with administrator privileges'
```

- 改完坐标后系统定位立即生效（脚本会重启 `locationd`）；**Maps 需要退出重开**才刷新蓝点。
- 模拟定位写入 `/Library/Managed Preferences/` 和 `_locationd` 的 ByHost 偏好，**重启后仍然有效**，无需重新执行。
- 若 Maps 仍显示中国或空白：先确认 Shadowrocket 当前连的是 `autossr_local.conf`、HTTPS 解密开启、
  证书状态「系统已信任」；必要时重连一次 VPN（切断→重连），再退出重开 Maps。

## 原理

### A. 定位（locationd 原生模拟定位，与 WLoc8 macOS 模式同机制）

向以下位置写入：

- `/Library/Managed Preferences/com.apple.locationd.plist`（root）
- `/private/var/db/locationd/Library/Preferences/ByHost/com.apple.locationd.<UUID>.plist`
  （通过 `launchctl asuser <_locationd uid> sudo -n -H -u _locationd defaults -currentHost write ...` 写入）

键值：

- `LocationServicesEnabled = true`
- `AllowSimulatedLocations = true`
- `SimulatedLocationLatitude / SimulatedLocationLongitude / SimulatedLocationAccuracy`
- `SimulatedLocationType = 1`

随后重启 `cfprefsd`（root 与 `_locationd`）和 `locationd`。
日志出现 `Using simulated location from defaults` 与 `@ClxSimulated, Fix, 1 ... acc 25.00` 即生效（`log stream --predicate 'process == "locationd"'` 可实时看）。

首次 `set` 前会把原始偏好备份到 `/var/db/wloc-manual-backup/`（含 `.saved` 标记）。

### B. 地图国别（Shadowrocket geo_manifest 改写）

- 302 重写（`template.conf` 第 100 行）：
  `gspe35-ssl.ls.apple.com/geo_manifest/dynamic/config?...country_code=CN...` → `country_code=US`
- 响应侧脚本：`geo_manifest.js` 把 config 响应中的国别强制为 US（备用）。
- 结果：Maps 获取美国 tile group（`gspe19-ssl...`），由 Apple/TomTom 数据提供；高德通道不再请求。
- 该机制**必须**有 HTTPS 解密与受信任 CA。**不要**在还需要 TomTom 地图时删掉
  `Shadowrocket 2026-12-25 23:48:39` 证书或关闭 HTTPS 解密。

## 文件

- `sim-location.sh`：设置 / 查看 / 还原模拟定位（自动备份）
- `restore-backup.sh`：从 `/var/db/wloc-manual-backup/` 恢复原始 `locationd` 偏好并重启（等价于 `restore`，应急用）
- `README.md`：本文件
- `maps-palo-alto.png`：当前生效截图（Apple Maps 美国 Palo Alto，国际瓦片）

## 清理记录（2026-12-25）

- 已删除排查过程中生成的 CA：`Shadowrocket 2026-12-25 23:18:55`、`23:19:08`
- 已清理早前遗留 CA：`Shadowrocket 2026-12-25 00:27:00`（System keychain + 管理员信任域）
- 当前保留的唯一 Shadowrocket CA：`Shadowrocket 2026-12-25 23:48:39`（`login.keychain`，用户信任域）
- 已删除 `/tmp` 下的诊断文件与旧 CA 导出文件

## 已知限制

- 旧 MITM wloc 方案（拦截 `gs-loc` 改写定位响应）在 27.3.1 已不可用，不再使用；本方案靠 locationd 模拟定位。
- 若断开/失效地图改写，Apple Maps 会回退中国区高德；这是 Apple 按设备国别选择图源的行为。
- 系统更新（大版本或 27.x）后，若 `AllowSimulatedLocations` 被重置，重新运行一次 `set` 即可。
