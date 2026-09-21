#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Download the two premium voice-pack archives for mirror publication.

Both archives live only on GitHub Releases, which mainland China cannot reach
reliably. Publishing them to the Gitee mirror needs the raw bytes once, fetched
through the public gh-proxy endpoint (the only route measured to work from this
host). Transfers through that proxy are slow (~0.05-0.10 MB/s) and are
frequently truncated mid-response, so this script relies on
`tool/robust_fetch.py`'s chunked + validated + resumable downloader.

Run it in ONE process only. A concurrent second run against the same output
file produced a byte-count-correct but content-corrupt archive once; the
downloader now refuses to start if a lock file is present.

Usage:
    python tool/fetch_premium_voice_packs.py [--only wnj|C]
"""

import argparse
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, ".models_upload")

GH_BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/"
PROXY = "https://ghproxy.net/"

# (manifest id, archive name, exact byte size)
PACKS = [
    ("male-magnetic", "vits-zh-hf-fanchen-wnj.tar.bz2", 119159130),
    ("lively-girl", "vits-zh-hf-fanchen-C.tar.bz2", 119326431),
]


def run_one(name, size, retries):
    out = os.path.join(OUT_DIR, name)
    have = os.path.getsize(out) if os.path.exists(out) else 0
    print("\n===== %s : %d bytes, have %d (%.1f%%) ====="
          % (name, size, have, have * 100.0 / size), flush=True)
    if have == size:
        print("   already complete - verifying by rerun (md5 printed at end)", flush=True)
    cmd = [
        sys.executable, os.path.join(HERE, "robust_fetch.py"),
        "--url", PROXY + GH_BASE + name,
        "--out", out,
        "--expect-bytes", str(size),
        "--chunk-mb", "4",
        "--retries", str(retries),
    ]
    t0 = time.time()
    with open(os.path.join(ROOT, "build", "fetch_%s.log" % name.split(".")[0]),
              "w", encoding="utf-8") as log:
        p = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT)
    print("   exit=%d  %.1f min" % (p.returncode, (time.time() - t0) / 60.0), flush=True)
    final = os.path.getsize(out) if os.path.exists(out) else 0
    print("   size on disk: %d / %d %s"
          % (final, size, "OK" if final == size else "INCOMPLETE"), flush=True)
    return p.returncode == 0 and final == size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", choices=["wnj", "C"], help="fetch just one archive")
    ap.add_argument("--retries", type=int, default=40)
    a = ap.parse_args()
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(os.path.join(ROOT, "build"), exist_ok=True)

    todo = PACKS
    if a.only == "wnj":
        todo = [p for p in PACKS if "wnj" in p[1]]
    elif a.only == "C":
        todo = [p for p in PACKS if p[1].endswith("-C.tar.bz2")]

    results = {}
    for _id, name, size in todo:
        results[name] = run_one(name, size, a.retries)

    print("\n===== summary =====")
    for name, ok in results.items():
        print("  %-40s %s" % (name, "OK" if ok else "FAILED"))
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())
