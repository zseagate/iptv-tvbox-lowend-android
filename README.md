# IPTV / TVBox on 低版本安卓盒子（Android 4.4 / API 19）

在 **Android 4.4（API 19）、armeabi-v7a** 这类老电视盒子上稳定看 **直播 + 点播** 的方法与脚本。
这类盒子是存量最大的一批"报废边缘"设备：现代 IPTV/TVBox App 要么装不上，要么装上连不上源。
本仓库只讲**兼容性结论 + 脚本 + 方法论**，**不含任何实际节目源清单**（源请自备/自测）。

> 参考设备：小米盒子 MiBOX2（`dredd`），Android 4.4.2，SDK 19，armeabi-v7a，Amlogic Meson8，~755MB RAM。
> 方法对同代盒子（海思/晶晨/瑞芯微，4.4.x）通用。

## 为什么老盒子这么难

| 障碍 | 现象 | 根因 |
|---|---|---|
| **minSdk 门槛** | `adb install` 报 `INSTALL_FAILED_OLDER_SDK` | 新版 App（如 TiviMate 2.x）`minSdk 21`，4.4 装不上 |
| **系统 TLS 太旧** | App 内 `SSLHandshakeException` / `ssl3 alert handshake failure` / `SSL23_GET_SERVER_HELLO` | Android 4.4 自带 OpenSSL 1.0.1，默认只稳协商到 **TLS 1.0/1.1**，现代 CDN 要求 TLS 1.2/1.3 + 新密码套件 |
| **没有 toybox / busybox 不全** | `toybox: not found` | 4.4 时代多用 busybox，无 Android 6+ 的 toybox，盒内起服务方式不同 |
| **内存小（<1GB）** | 大 App 卡顿/被杀 | 优先选无原生 so、体积小、系统 TLS 可用的壳 |

## 方案总览（实测分工）

| 用途 | App | 包名 | 关键点 |
|---|---|---|---|
| **点播** | **TVBox4.1+**（Android 4.1+ 兼容版） | `com.tvbox.android44` | 2026 新构建、自带较新 SSL，HTTPS MacCMS 源可用；接口是 **MacCMS** 格式 |
| **直播** | **TVBox Q 版**（q215613905 分支） | `com.github.tvbox.osc(.jun)` | 系统 TLS 拉不动远程 HTTPS，**直播走本地文件** `clan://localhost/...` 规避 |
| 备用播放 | **VLC for Android** 3.7.x（armeabi-v7a） | `org.videolan.vlc` | 自带 LibVLC TLS，HTTPS 流可播；可开本地 m3u |
| ❌ 装不了 | TiviMate 2.x | `ar.tvplayer.tv` | `minSdk 21`，4.4 直接被安装器拒 |

核心思路：**能本地化就本地化**（直播源落成盒子本地文件，绕开 TLS），
**必须联网就挑老协议也收的服务器**（点播 MacCMS 源：TLS 1.2 + 直链 m3u8）。

## 目录

```
scripts/   gen_live.py  box_live_setup.sh  serve.sh  tls_probe.sh  vod_probe.sh
           iptv-refresh-lowend.sh (与高配仓库同款生成管线 -> TVBox 直播 txt)
configs/   macms_sources.md  tvbox_live.config.json
docs/      troubleshooting.md  persistence.md
playlist/  节目源生成方法(从 iptv-tvbox-highend-android 同步):
           merge_playlists.py(提取+去重+探活+死链过滤+黑名单+重分类+排序+校验)
           filter/verify/check_live/check_loop/check_content/remove_loop + box-dead.env
           snapshots/merged-1250-20261124-strict.m3u (严格档 1250 频道快照, 含柯南)
```

## 快速开始

### 0. ADB 连盒子

```bash
adb connect <盒子IP>:5555            # 需先在盒子"开发者/网络调试"里开 ADB
adb -s <盒子IP>:5555 shell getprop ro.build.version.sdk   # 期望 19
```

### 0.5 直播源生成(与高配仓库同款规则) + 一键刷新

低配盒子的直播源用与高配仓库**相同的生成方法**(提取/去重/探活/死链过滤/录播循环剔除/分组排序),
再经 `gen_live.py` 转成 TVBox 直播 txt 推送:

```bash
# 生成并推送(需能连到源; 也可直接用仓库里的严格档快照)
BOX=<盒子IP>:5555 ./scripts/iptv-refresh-lowend.sh

# 直接用 1250 频道严格档快照(2026-11-24, 含柯南)
BOX=<盒子IP>:5555 ./scripts/box_live_setup.sh playlist/snapshots/merged-1250-20261124-strict.m3u
```

**GitHub Actions 线上定时刷新**（无需本地定时任务）：`.github/workflows/iptv-live-refresh.yml`
每日 03:00 UTC 线上跑完整管线，产物 `playlists/merged.m3u` + `playlists/live.txt` 提交回仓库：

```
https://raw.githubusercontent.com/zseagate/iptv-tvbox-lowend-android/main/playlists/live.txt
```

本地跑不带 `BOX` 时只生成不推送（产物在 `playlists/`）。

**探活内置剔除规则**（2026-12-30）：
- **广告台**：`filter_playlist.probe/reachable` 跟随重定向检查最终地址，命中广告跳转农场（`mkt.m3u8`、`jsbt/jsbk` 签名跳转、黑名单 IP 等）直接判死；`box-dead.env` 已 `export` 并在探活前生效；DRM 加密流（如 `qtv.com.cn/drm/` 的 `ARCVIDEO-PROTECTED`）同样判死，避免播放器 ParseException。
- **补源**：TVBox4.1+ 内置直播源（`http://120.46.147.127/tvbox/result.txt`，镜像 `20.205.10.127:8787`，TVBox txt `#genre#` 格式）已作为最低优先级补源接入 `merge_playlists.py`，自动剥离 `$LR•...` 线路后缀，仅补齐现有清单缺失的 CCTV/卫视/少儿等频道；同样经过黑名单/广告/DRM/探活/录播过滤。
- **低并发复测**：高并发探活失败的 URL 自动以 ≤8 并发复测一次（跳过广告跳转/DRM/HTML 等确定性失败），避免瞬时 SSL/超时误杀健康源。
- **流媒体测试源**：`merge_playlists.py` 内置 `TEST_SOURCE_NAMES`，按台名精确剔除 metshop 的动漫/剧集轮播（名侦探柯南、中华小当家、海绵宝宝、三国演义等），电影频道保留。
- **CCTV 台标**：生成时统一为 `CCTV-1综合` / `CCTV-4K超高清` / `CCTV-5+体育赛事` 格式（`rename_cctv_names`，先改名再排序）。
- **录播/循环台**：`check_live` 对**所有** http(s) 地址（含 `iptv.php?id=...` 等非 `.m3u8` 入口）解析主播放列表后采样两次，序列号/分片不滚动判为疑似；`check_loop`（30s 复核）→ `check_content`（分片 MD5）确认后由 `remove_loop` 剔除；`remove_loop.py` 内置 `IPTV_KEEP_NAMES` 白名单，默认保留「春晚」系列录播。

### 1. 直播（TVBox Q 版，本地文件，重启有效）

把你自己的 m3u 转成 TVBox 直播 txt 并推到盒子：

```bash
python3 scripts/gen_live.py /你的路径/merged.m3u live.txt
adb -s <盒子IP>:5555 shell 'mkdir -p /sdcard/iptv'
adb -s <盒子IP>:5555 push live.txt /sdcard/iptv/live.txt
```

电视上：TVBox → 设置 → 配置地址 → **直播** 填：

```
clan://localhost/iptv/live.txt
```

或用网页下发（Q 版在 9978 提供 `/action`）：

```bash
curl -X POST -d 'do=liveApi' --data-urlencode 'url=clan://localhost/iptv/live.txt' \
  http://<盒子IP>:9978/action
```

> 走本地文件 = 不依赖主机 IP、不依赖 TLS、开机即在，最稳。
> 如果你的 Q 版只认 http：用 `scripts/serve.sh`（busybox `nc` 版，适配 4.4，无 toybox）。
>
> 注意：Q 版会把直播清单缓存到应用私有目录 `files/<md5(直播源地址)>`，
> 只替换 `/sdcard/iptv/live.txt` 不会刷新列表；`scripts/box_live_setup.sh`
> 推送后会自动用 `su` 清掉该缓存（`Q_PKG` 可覆盖包名）。

### 2. 点播（TVBox4.1+，MacCMS 源）

电视上：TVBox4.1+ → 设置 → 视频源 → **扫码添加接口**，屏幕显示 `http://<盒子IP>:9979/<token>`（约 5 分钟有效）。
主机侧直接 POST（token 从屏幕读，或 `uiautomator dump` 抓）：

```bash
TOKEN=***
curl -X POST -d 'name=暴风资源' --data-urlencode 'baseUrl=https://bfzyapi.com/api.php/provide/vod/' \
  "http://<盒子IP>:9979/$TOKEN"
```

先测一个 MacCMS 站对老盒子是否友好（直链 m3u8 + TLS1.2 可达）：

```bash
bash scripts/vod_probe.sh https://bfzyapi.com/api.php/provide/vod/
bash scripts/tls_probe.sh v.fengbao14.com        # 测播放域名 TLS
```

源挑选标准见 `configs/macms_sources.md`。

## 排障 & 持久化

- 遥控器方向键在部分授权/输入页无焦点、点不开内容：见 `docs/troubleshooting.md`（用 ADB `input tap`/`am` 兜底）。
- 重启后是否还在：直播走本地文件天然持久；8099 这类手起 HTTP 服务重启即失效，尽量别依赖；见 `docs/persistence.md`。

## 安全与合规

仅整理开源壳（TVBox 系）+ 兼容性诊断脚本，**不内置、不转载、不提供任何片源/接口清单**。
请仅用于播放你自有或已授权内容，遵守当地法规。
