#!/usr/bin/env bash
# 低配盒子直播源一键刷新 —— 与高配仓库相同的生成方法:
#   merge_playlists.py (提取+去重+探活+死链过滤+黑名单+重分类+排序+校验)
#   -> check_live/loop/content + remove_loop (录播/循环剔除)
#   -> gen_live.py (m3u -> TVBox 直播 txt, 组,#genre# 格式)
#   -> 推送盒子 /sdcard/iptv/live.txt (TVBox Q 版 clan://localhost 本地文件)
#
# 用法: BOX=<IP>:5555 ./iptv-refresh-lowend.sh [--no-loop]   # 本地生成+推送盒子
#       CI=true bash iptv-refresh-lowend.sh                  # GitHub Actions 线上只生成
# Env: BOX(可选), ADB, IPTV_OUT, IPTV_CACHE, SKIP_LOOP
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(dirname "$here")"
ADB="${ADB:-$(command -v adb || echo /home/mac/tools/platform-tools/adb)}"
BOX="${BOX:-}"   # 可选：无 BOX（线上 CI）时只生成不推送
PL="$repo/playlist"
# 产物目录（committed）：merged.m3u + live.txt 提交仓库，缓存/报告不提交
export IPTV_OUT="${IPTV_OUT:-$repo/playlists}"
export IPTV_CACHE="${IPTV_CACHE:-$repo/playlists/.probe-cache.json}"
export IPTV_UA="${IPTV_UA:-ExoPlayerLib/2.19.1}"
export IPTV_REFERER="${IPTV_REFERER:-auto}"
export PYTHONUNBUFFERED=1
DO_LOOP=1
[[ "${1:-}" == "--no-loop" ]] && DO_LOOP=0

[[ -f "$PL/box-dead.env" ]] && . "$PL/box-dead.env"
mkdir -p "$IPTV_OUT"

echo "[refresh] $(date '+%F %T') merge+probe+filter ..."
python3 "$PL/merge_playlists.py" 2>&1 | tail -6 || { echo "[refresh] merge failed, keep old" >&2; exit 0; }

if [[ "$DO_LOOP" == "1" ]]; then
  echo "[refresh] live/loop detection ..."
  python3 "$PL/check_live.py" "$IPTV_OUT/merged.m3u" "$IPTV_OUT/live-check.tsv" 2>/dev/null || true
  python3 "$PL/check_loop.py" "$IPTV_OUT/live-check.tsv" "$IPTV_OUT/loop-check.tsv" 2>/dev/null || true
  python3 "$PL/check_content.py" "$IPTV_OUT/loop-check.tsv" "$IPTV_OUT/content-check.tsv" 2>/dev/null || true
  python3 "$PL/remove_loop.py" "$IPTV_OUT/merged.m3u" "$IPTV_OUT/content-check.tsv" "$IPTV_OUT/merged.clean.m3u" 2>/dev/null || true
  [[ -s "$IPTV_OUT/merged.clean.m3u" ]] && mv "$IPTV_OUT/merged.clean.m3u" "$IPTV_OUT/merged.m3u"
fi

echo "[refresh] m3u -> TVBox live.txt ..."
python3 "$here/gen_live.py" "$IPTV_OUT/merged.m3u" "$repo/playlists/live.txt"

# 推送盒子（CI=true / SKIP_PUSH=1 / 无 BOX 时跳过——线上只生成）
if [[ -n "$BOX" && "${CI:-}" != "true" && "${SKIP_PUSH:-}" != "1" ]]; then
  echo "[refresh] push to $BOX ..."
  "$ADB" connect "$BOX" >/dev/null 2>&1 || true
  "$ADB" -s "$BOX" shell 'mkdir -p /sdcard/iptv' || true
  "$ADB" -s "$BOX" push "$repo/playlists/live.txt" /sdcard/iptv/live.txt || echo "[refresh] push skipped" >&2
else
  echo "[refresh] push skipped (CI/SKIP_PUSH/无BOX)"
fi

echo "[refresh] done. TVBox 直播地址: clan://localhost/iptv/live.txt"
