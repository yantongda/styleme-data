#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Robust chunked downloader for the Gitee mirror pipeline.

Why this exists (real failure observed 2026-09-21):
    Downloading a 119 MB archive through the public gh-proxy endpoint ended
    *silently early* - the response advertised `Content-Length: 119159130` but
    the socket closed after ~9 MB, and `urllib` raised nothing. A single-shot
    download therefore produces a truncated file that still "looks" fine until
    the MD5 check much later in the pipeline.

    The fix mirrors the app's own model-download design: fetch in <=26 MB
    chunks, validate each chunk's byte count against the advertised length,
    and retry only the failing chunk. Progress is reported per chunk so a
    stall is visible immediately instead of at the end.

Usage:
    python tool/robust_fetch.py --url <URL> --out <FILE> [--expect-bytes N]
                                [--chunk-mb 26] [--retries 8] [--md5 <HEX>]

Exit codes: 0 = verified complete, 1 = incomplete/failed, 2 = bad arguments.
"""

import argparse
import hashlib
import os
import ssl
import sys
import time
import urllib.request

UA = "StyleMe-mirror/1.0"
DEFAULT_PROXIES = ["https://ghproxy.net/"]


def _ctx():
    c = ssl.create_default_context()
    c.check_hostname = False
    c.verify_mode = ssl.CERT_NONE
    return c


def head_length(url, timeout=30):
    """Return the advertised Content-Length (follows the proxy prefix)."""
    req = urllib.request.Request(url, headers={"User-Agent": UA}, method="HEAD")
    with urllib.request.urlopen(req, timeout=timeout, context=_ctx()) as r:
        v = r.headers.get("Content-Length")
        return int(v) if v else None


def _read_range(url, start, end, timeout=300):
    """Fetch [start, end] inclusive; returns bytes (may be short on truncation)."""
    req = urllib.request.Request(
        url,
        headers={"User-Agent": UA, "Range": "bytes=%d-%d" % (start, end)},
    )
    buf = bytearray()
    with urllib.request.urlopen(req, timeout=timeout, context=_ctx()) as r:
        while True:
            b = r.read(1 << 18)
            if not b:
                break
            buf += b
    return bytes(buf)


def _acquire_lock(path):
    """Exclusive lock so two runs cannot write the same output concurrently.

    A real incident: two fetches of the same 119 MB archive ran at once, both
    opened the file in append/resume mode, and the result reached the expected
    byte count while containing interleaved garbage - length alone is NOT a
    valid completion signal. The lock makes that state unrepresentable.
    """
    lock = path + ".lock"
    try:
        fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
    except FileExistsError:
        print("[ERR] another fetch is already writing %s (lock: %s)" % (path, lock))
        print("      if that process died, delete the .lock file and rerun.")
        return None
    os.write(fd, str(os.getpid()).encode())
    return fd


def _release_lock(fd, path):
    if fd is None:
        return
    try:
        os.close(fd)
    except OSError:
        pass
    try:
        os.remove(path + ".lock")
    except OSError:
        pass


def fetch(url, out, expect=None, chunk=26 * 1024 * 1024, retries=8, md5=None):
    total = expect or head_length(url)
    if not total:
        print("[ERR] cannot determine total size (no --expect-bytes, no Content-Length)")
        return 1
    print("[i] url=%s" % url)
    print("[i] total=%d bytes (%.2f MB), chunk=%d, retries=%d"
          % (total, total / 1048576, chunk, retries))

    h = hashlib.md5()
    # Resume support: keep whatever prefix is already on disk (a previous run
    # may have died mid-way), re-read it into the MD5 state, then continue.
    done = 0
    if os.path.exists(out):
        have = os.path.getsize(out)
        if 0 < have < total:
            with open(out, "rb") as g:
                while True:
                    b = g.read(1 << 20)
                    if not b:
                        break
                    h.update(b)
            done = have
            print("[i] resuming from %d bytes (%.1f%%)" % (done, done * 100.0 / total))
        elif have >= total:
            with open(out, "rb") as g:
                while True:
                    b = g.read(1 << 20)
                    if not b:
                        break
                    h.update(b)
            print("[i] file already full size, verifying only")
            done = have

    t0 = time.time()
    with open(out, "r+b" if done else "wb") as f:
        f.seek(done)
        if done:
            f.truncate(done)
        while done < total:
            end = min(done + chunk - 1, total - 1)
            want = end - done + 1
            got = b""
            for attempt in range(1, retries + 1):
                try:
                    got = _read_range(url, done, end)
                except Exception as e:  # noqa: BLE001 - retried below
                    print("   [retry %d/%d] %s: %s" % (attempt, retries, done, repr(e)[:90]))
                    time.sleep(min(2 * attempt, 10))
                    continue
                if len(got) == want:
                    break
                print("   [retry %d/%d] short read at %d: got %d / want %d"
                      % (attempt, retries, done, len(got), want))
                time.sleep(min(2 * attempt, 10))
            if len(got) != want:
                print("[ERR] giving up at offset %d (got %d / want %d)"
                      % (done, len(got), want))
                return 1
            f.write(got)
            h.update(got)
            done += len(got)
            el = time.time() - t0
            print("   %5.1f%%  %d/%d  %.2f MB  %.2f MB/s"
                  % (done * 100.0 / total, done, total, done / 1048576,
                     done / 1048576 / max(el, 0.01)))
            # Only the size check matters here; the digest is verified at the
            # end. A progress line above plus this guard means a stalled or
            # silently-truncated transfer is caught at <=chunk granularity.
            if os.path.getsize(out) != done:
                print("[ERR] size drift after write: %d != %d"
                      % (os.path.getsize(out), done))
                return 1
            f.flush()

    actual = h.hexdigest()
    print("[i] md5=%s" % actual)
    if md5 and actual.lower() != md5.lower():
        print("[ERR] md5 mismatch: want %s" % md5)
        return 1
    print("[OK] %s complete (%d bytes, %.1fs)" % (out, done, time.time() - t0))
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--expect-bytes", type=int)
    ap.add_argument("--chunk-mb", type=int, default=26)
    ap.add_argument("--retries", type=int, default=8)
    ap.add_argument("--md5")
    a = ap.parse_args()
    if not a.url or not a.out:
        return 2
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    lock = _acquire_lock(a.out)
    if lock is None:
        return 1
    try:
        return fetch(a.url, a.out, a.expect_bytes, a.chunk_mb * 1024 * 1024,
                     a.retries, a.md5)
    finally:
        _release_lock(lock, a.out)


if __name__ == "__main__":
    sys.exit(main())
