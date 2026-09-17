#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Store screenshot pipeline for StyleMe.
#
# Pure standard library + optional Pillow. ASCII-only console output.
#
# Usage:
#   python tool/build_store_screenshots.py                 # build store assets
#   python tool/build_store_screenshots.py --check         # validate only
#   python tool/build_store_screenshots.py --ingest FILE SLOT
#                                                          # pull an app artifact
#                                                          # (try-on export or
#                                                          # mirror capture)
#                                                          # into the raw pool
#
# Directory conventions:
#   screenshots_raw/<slot>.png|.jpg     real-device screenshots (gitignored
#                                       content, one file per slot)
#   docs/store_assets/screenshots/      processed store-ready output +
#                                       manifest.json
#
# Interconnection with in-app features:
#   - Fit preview "generate try-on image" writes sandbox tryon/*.png
#     (adb pull the file, then: --ingest tryon_xxx.png 04_tryon)
#   - Mirror hardware capture writes sandbox mirror_capture/frames/*.jpg
#     (adb pull, then: --ingest frame_xxx.jpg 06_mirror)

import argparse
import hashlib
import io
import json
import os
import struct
import sys
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW_DIR = os.path.join(ROOT, "screenshots_raw")
OUT_DIR = os.path.join(ROOT, "docs", "store_assets", "screenshots")

# slot key -> (human label, CN caption used in release notes)
SLOTS = {
    "01_wardrobe": ("Wardrobe", "衣橱总览"),
    "02_recommend": ("Outfit recommendation", "今日推荐"),
    "03_voice": ("Voice assistant", "语音搭配"),
    "04_tryon": ("Parametric try-on", "参数化试穿"),
    "05_care": ("Care advice", "护理建议"),
    "06_mirror": ("Smart mirror mode", "试衣镜模式"),
}

# Google Play image constraints (px).
MIN_SHORT_SIDE = 320
MAX_LONG_SIDE = 3840
# Default store target (9:20 portrait, matches mirror design baseline).
TARGET_W, TARGET_H = 1080, 2400

PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
JPEG_MAGIC = b"\xff\xd8"


def png_size(data):
    if not data.startswith(PNG_MAGIC):
        return None
    if len(data) < 33:
        return None
    w, h = struct.unpack(">II", data[16:24])
    return w, h


def jpeg_size(data):
    if not data.startswith(JPEG_MAGIC):
        return None
    i = 2
    n = len(data)
    while i + 9 < n:
        if data[i] != 0xFF:
            i += 1
            continue
        marker = data[i + 1]
        if marker in (0xD8, 0xD9, 0x01) or 0xD0 <= marker <= 0xD7:
            i += 2
            continue
        seg_len = struct.unpack(">H", data[i + 2:i + 4])[0]
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            h, w = struct.unpack(">HH", data[i + 5:i + 9])
            return w, h
        i += 2 + seg_len
    return None


def probe(path):
    with open(path, "rb") as f:
        data = f.read()
    fmt = None
    size = png_size(data)
    if size:
        fmt = "png"
    else:
        size = jpeg_size(data)
        if size:
            fmt = "jpeg"
    # PNG alpha: IHDR colour type at byte offset 25 (4=grey+alpha, 6=RGBA).
    has_alpha = fmt == "png" and len(data) > 25 and data[25] in (4, 6)
    return fmt, size, has_alpha, data


def find_raw(slot):
    for ext in (".png", ".jpg", ".jpeg"):
        cand = os.path.join(RAW_DIR, slot + ext)
        if os.path.isfile(cand):
            return cand
    return None


def cmd_ingest(args):
    src_arg, slot = args.ingest
    src = os.path.abspath(src_arg)
    if not os.path.isfile(src):
        print("[ERR] file not found: %s" % src)
        return 2
    if slot not in SLOTS:
        print("[ERR] unknown slot: %s (known: %s)"
              % (slot, ", ".join(sorted(SLOTS))))
        return 2
    fmt, size, _, _ = probe(src)
    if fmt is None:
        print("[ERR] not a PNG/JPEG file: %s" % src)
        return 2
    os.makedirs(RAW_DIR, exist_ok=True)
    dst = os.path.join(RAW_DIR, slot + ("." + fmt))
    if os.path.abspath(src) != os.path.abspath(dst):
        # Never copy a file onto itself (same-path open 'wb' truncates it).
        with open(src, "rb") as f, open(dst, "wb") as g:
            g.write(f.read())
    print("[OK] ingested %s -> %s (%dx%d %s)"
          % (os.path.basename(src), os.path.relpath(dst, ROOT),
             size[0], size[1], fmt))
    return 0


def cmd_build(args):
    os.makedirs(OUT_DIR, exist_ok=True)
    entries = []
    missing = []
    problems = []

    for slot in sorted(SLOTS):
        label = SLOTS[slot][0]
        raw = find_raw(slot)
        if raw is None:
            missing.append(slot)
            print("[--] %-12s missing (put a real-device shot at "
                  "screenshots_raw/%s.png)" % (slot, slot))
            continue
        fmt, size, has_alpha, data = probe(raw)
        if fmt is None:
            problems.append("%s: not PNG/JPEG" % slot)
            print("[ERR] %-12s not PNG/JPEG" % slot)
            continue
        w, h = size
        short, long_ = min(w, h), max(w, h)
        if short < MIN_SHORT_SIDE:
            problems.append("%s: short side %d < %d" %
                            (slot, short, MIN_SHORT_SIDE))
        if long_ > MAX_LONG_SIDE:
            problems.append("%s: long side %d > %d" %
                            (slot, long_, MAX_LONG_SIDE))
        if has_alpha:
            print("[WARN] %-12s PNG has alpha (Play prefers opaque JPEG/24bit)"
                  % slot)

        out_path = os.path.join(OUT_DIR, slot + ".png")
        resized = False
        if (w, h) != (TARGET_W, TARGET_H):
            try:
                from PIL import Image  # optional dependency
                img = Image.open(io.BytesIO(data)).convert("RGB")
                # cover-crop to target aspect, then resize
                scale = max(TARGET_W / w, TARGET_H / h)
                nw, nh = round(w * scale), round(h * scale)
                img = img.resize((nw, nh), Image.LANCZOS)
                left = (nw - TARGET_W) // 2
                top = (nh - TARGET_H) // 2
                img = img.crop((left, top, left + TARGET_W, top + TARGET_H))
                buf = io.BytesIO()
                img.save(buf, "PNG")
                data = buf.getvalue()
                resized = True
            except ImportError:
                print("[WARN] %-12s kept original %dx%d "
                      "(install Pillow for %dx%d normalization)"
                      % (slot, w, h, TARGET_W, TARGET_H))
        with open(out_path, "wb") as f:
            f.write(data)
        entries.append({
            "slot": slot,
            "label": label,
            "source": os.path.relpath(raw, ROOT).replace("\\", "/"),
            "format": fmt,
            "width": w,
            "height": h,
            "bytes": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
            "normalized_to": "%dx%d" % (TARGET_W, TARGET_H) if resized else None,
        })
        print("[OK] %-12s %dx%d %s %7d bytes -> %s"
              % (slot, w, h, fmt, len(data),
                 os.path.relpath(out_path, ROOT)))

    manifest = {
        "generated_at": datetime.now(timezone.utc)
                        .strftime("%Y-%m-%dT%H:%M:%SZ"),
        "target": "%dx%d" % (TARGET_W, TARGET_H),
        "count": len(entries),
        "shots": entries,
    }
    with open(os.path.join(OUT_DIR, "manifest.json"), "w",
              encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    print()
    print("Summary: %d ready, %d missing, %d invalid"
          % (len(entries), len(missing), len(problems)))
    for p in problems:
        print("[ERR] %s" % p)
    if missing:
        print("[HINT] real-device capture tips:")
        print("  adb exec-out screencap -p > screenshots_raw/<slot>.png")
        print("  try-on export: sandbox tryon/*.png -> --ingest ... 04_tryon")
        print("  mirror shot:   sandbox mirror_capture/frames/*.jpg "
              "-> --ingest ... 06_mirror")
    if args.check:
        return 0 if not problems else 1
    return 0 if not problems and not missing else 1


def main():
    ap = argparse.ArgumentParser(description="StyleMe store screenshot tool")
    ap.add_argument("--check", action="store_true",
                    help="validate only, do not write output")
    ap.add_argument("--ingest", nargs=2, metavar=("FILE", "SLOT"),
                    help="copy an app artifact into screenshots_raw as SLOT")
    args = ap.parse_args()
    if args.ingest:
        return cmd_ingest(args)
    return cmd_build(args)


if __name__ == "__main__":
    sys.exit(main())
