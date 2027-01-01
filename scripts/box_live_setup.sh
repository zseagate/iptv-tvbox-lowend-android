#!/usr/bin/env bash
# 一次性把 TVBox 直播源装到低版本盒子（本地文件方式，重启有效）。
# 用法: BOX=192.168.10.148:5555 ./box_live_setup.sh /你的源.m3u
#
# 说明: 只做直播。Q 版 TVBox 用 clan://localhost 本地文件规避老系统 TLS 问题，
#      不经此脚本下发任何点播/MacCMS 源。
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ADB="${ADB:-$(command -v adb || echo adb)}"
BOX="${BOX:?请指定 BOX=<IP>:5555}"
SRC_M3U="${1:?用法: box_live_setup.sh <你的.m3u>}"
DST="/sdcard/iptv/live.txt"

python3 "$here/gen_live.py" "$SRC_M3U" "$here/live.txt"

"$ADB" connect "$BOX" >/dev/null 2>&1 || true
"$ADB" -s "$BOX" shell 'mkdir -p /sdcard/iptv'
"$ADB" -s "$BOX" push "$here/live.txt" "$DST"

# 清 Q 版 TVBox 的直播清单缓存 (应用私有目录 files/<md5(直播源地址)>)，
# 否则只推 /sdcard 上的 live.txt 时 App 仍会显示旧列表。
Q_PKG="${Q_PKG:-com.github.tvbox.osc.jun}"
LIVE_URL="${LIVE_URL:-clan://localhost/iptv/live.txt}"
h="$(printf '%s' "$LIVE_URL" | md5sum | cut -d' ' -f1)"
old_h="$(printf '%s' 'http://127.0.0.1:8099/live.txt' | md5sum | cut -d' ' -f1)"
if "$ADB" -s "$BOX" shell "echo 'rm -f /data/data/$Q_PKG/files/$h /data/data/$Q_PKG/files/$old_h' | su" >/dev/null 2>&1; then
  echo "已清 Q 版直播缓存 ($Q_PKG/files/${h:0:8}...)，下次进入直播自动重载"
else
  echo "警告: 清 Q 版缓存失败 (su 不可用或包名不同, 可用 Q_PKG= 覆盖)" >&2
fi

cat <<EOF
完成。现在在电视上：
  TVBox → 设置 → 配置地址 → 直播 填: clan://localhost/$DST
或网页下发:
  curl -X POST -d 'do=liveApi' \\
    --data-urlencode 'url=clan://localhost/$DST' http://${BOX%:*}:9978/action
EOF
