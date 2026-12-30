#!/usr/bin/env python3
"""Check whether channels are truly LIVE or looping/recorded.

Works on EVERY http(s) URL in the playlist (not only URLs ending in .m3u8):
some portals expose their playlist through .php/.ts-looking endpoints (e.g.
`iptv.php?id=asam`), which used to be skipped completely.  Master playlists
(#EXT-X-STREAM-INF) are followed down to the media playlist first.

All reads are streamed and capped (a direct live TS stream never ends, so a
plain r.text would hang forever).  For each channel: sample twice, GAP
seconds apart.  A live stream advances its sequence / rolls segments (or its
direct-stream bytes change); a looping or recorded feed stays identical.

Usage: python3 check_live.py [input.m3u] [out.tsv]
"""
import hashlib
import re
import sys
import time
import urllib.parse
from concurrent.futures import ThreadPoolExecutor, as_completed

import requests

UA = "VLC/3.0.20 LibVLC/3.0.20"
TIMEOUT = (5, 8)
GAP = 3  # seconds between the two samples
CAP = 256 * 1024
READ_DEADLINE = 5.0


def _read_capped(r, limit=CAP, deadline=READ_DEADLINE) -> bytes:
    start = time.monotonic()
    buf = b""
    while len(buf) < limit:
        left = deadline - (time.monotonic() - start)
        if left <= 0:
            break
        chunk = r.raw.read(min(65536, limit - len(buf)), decode_content=True)
        if not chunk:
            break
        buf += chunk
    return buf


def _fetch_capped(url: str) -> tuple[str, bytes] | tuple[None, None]:
    try:
        with requests.get(url, headers={"User-Agent": UA}, timeout=TIMEOUT,
                          stream=True, allow_redirects=True) as r:
            if r.status_code not in (200, 206):
                return None, None
            return r.url, _read_capped(r)
    except Exception:
        return None, None


def _parse_playlist(text: str, base: str) -> tuple[int | None, list[str]]:
    seq = None
    segs = []
    for line in text.splitlines():
        line = line.strip()
        m = re.match(r"#EXT-X-MEDIA-SEQUENCE:(\d+)", line)
        if m:
            seq = int(m.group(1))
        elif line and not line.startswith("#"):
            segs.append(urllib.parse.urljoin(base, line).split("?")[0])
    return seq, segs


def sample(url: str) -> dict:
    cur = url
    for _ in range(3):
        final, buf = _fetch_capped(cur)
        if final is None:
            return {"kind": "error"}
        text = buf.decode("utf-8", "replace")
        if text.lstrip().startswith("#EXTM3U"):
            if "#EXT-X-STREAM-INF" in text:
                nxt = None
                for line in text.splitlines():
                    s = line.strip()
                    if s and not s.startswith("#"):
                        nxt = s
                        break
                if not nxt:
                    return {"kind": "error"}
                cur = urllib.parse.urljoin(final, nxt)
                continue
            seq, segs = _parse_playlist(text, final)
            return {"kind": "playlist", "seq": seq, "segs": segs}
        return {"kind": "direct", "hash": hashlib.md5(buf).hexdigest(), "size": len(buf)}
    return {"kind": "error"}


def classify(url: str) -> tuple[str, str]:
    a = sample(url)
    time.sleep(GAP)
    b = sample(url)
    if a["kind"] == "error" or b["kind"] == "error":
        return "unreadable", f"{a['kind']}/{b['kind']}"
    if a["kind"] == "playlist" and b["kind"] == "playlist":
        s1, s2 = a.get("seq"), b.get("seq")
        g1, g2 = a.get("segs") or [], b.get("segs") or []
        if not g1 or not g2:
            return "unreadable", "no segments"
        rolled = g1 != g2
        if s1 is not None and s2 is not None:
            if s2 < s1 and not rolled:
                return "rewind", f"{s1}->{s2}"
            if s2 > s1 or rolled:
                return "live", f"seq {s1}->{s2}, segs rolled" if rolled else f"seq {s1}->{s2}"
            return "same", f"seq {s1}=={s2}, segs identical ({len(g1)})"
        if rolled:
            return "live", f"segs rolled ({len(g1)}->{len(g2)})"
        return "same", f"no seq, segs identical ({len(g1)})"
    if a["kind"] == "direct" and b["kind"] == "direct":
        if a["hash"] == b["hash"]:
            return "same", f"direct hash identical ({a['size']}B)"
        return "live", f"direct changed {a['hash'][:8]}->{b['hash'][:8]}"
    return "unreadable", f"{a['kind']}/{b['kind']}"


def main() -> int:
    src = sys.argv[1] if len(sys.argv) > 1 else "../out/merged.m3u"
    out = sys.argv[2] if len(sys.argv) > 2 else "../out/live-check.tsv"
    urls: list[str] = []
    seen = set()
    with open(src, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.strip()
            if line and not line.startswith("#") and line.startswith(("http://", "https://")):
                if line not in seen:
                    seen.add(line)
                    urls.append(line)
    print(f"channels to check: {len(urls)}", flush=True)

    results = []
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=16) as pool:
        futs = {pool.submit(classify, u): u for u in urls}
        done = 0
        for fut in as_completed(futs):
            u = futs[fut]
            try:
                verdict, detail = fut.result()
            except Exception as e:
                verdict, detail = "error", type(e).__name__
            results.append((u, verdict, detail))
            done += 1
            if done % 100 == 0:
                print(f"  {done}/{len(urls)} ({time.time()-t0:.0f}s)", flush=True)

    with open(out, "w", encoding="utf-8") as fh:
        fh.write("url\tverdict\tdetail\n")
        for u, v, d in results:
            fh.write(f"{u}\t{v}\t{d}\n")

    from collections import Counter
    cnt = Counter(v for _, v, _ in results)
    print("verdicts:", dict(cnt))
    print(f"non-live: {sum(cnt.get(k,0) for k in ('same','rewind','unreadable'))}")
    for u, v, d in results:
        if v in ("same", "rewind"):
            print(f"  [{v}] {d}  {u}")
    print(f"written: {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
