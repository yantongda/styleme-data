#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""OHOS 与 Flutter 两侧模型清单对齐校验（DevEco 联调预检，纯离线零网络）。

校验内容：
1. harmonyos/entry/src/main/resources/rawfile/models_manifest.json：
   分片字节和 == size_bytes、md5 为 32 位 hex、parts 数量 == part_sizes 数量、
   URL 基址为 Gitee models-v1、分片序号 .zip.00N 连续、key_files 非空。
2. Flutter assets/models/manifest.json 的 models（asr/tts）：
   分片字节和 == size_bytes、md5 为 32 位 hex。
3. Flutter voice_packs（语音包，v1.1.1+2）：
   有分片的包：分片和 == size_bytes；md5 为空 → WARN（宽松校验，多源归档
   md5 不一致的折中，靠解压失败兜底）；仅 GitHub 直链无境内分片 → WARN
   （大陆网络可达性需真机验证）。
4. 交叉一致：asr/tts 的分片数 Flutter(tar.bz2) vs OHOS(zip 变体) 相同。

退出码：存在 FAIL → 2；仅 WARN/OK → 0。
用法：python tool/check_ohos_manifest.py
"""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "harmonyos", "entry", "src", "main",
                   "resources", "rawfile", "models_manifest.json")
FLT = os.path.join(ROOT, "assets", "models", "manifest.json")

HEX32 = re.compile(r"^[0-9a-fA-F]{32}$")
results = []  # (level, tag, msg)


def add(level, tag, msg):
    results.append((level, tag, msg))
    mark = {"PASS": "[PASS]", "WARN": "[WARN]", "FAIL": "[FAIL]"}[level]
    print("%s %-12s %s" % (mark, tag, msg))


def check_archive(tag, md5, size, part_sizes, urls, url_prefix, ext):
    """归档条目通用校验，返回无严重错误。"""
    ok = True
    if part_sizes and size:
        s = sum(part_sizes)
        if s == size:
            add("PASS", tag, "part_sizes sum == size_bytes (%d B)" % s)
        else:
            add("FAIL", tag, "part_sizes sum %d != size_bytes %d (diff %d)"
                % (s, size, s - size))
            ok = False
    if md5:
        if HEX32.match(md5):
            add("PASS", tag, "md5 format ok (%s...)" % md5[:8])
        else:
            add("FAIL", tag, "md5 not 32-hex: %r" % md5)
            ok = False
    else:
        add("WARN", tag, "md5 empty -> download skips integrity check "
                         "(by design for multi-source archives?)")
    if urls is not None and part_sizes:
        if len(urls) == len(part_sizes):
            add("PASS", tag, "parts count == part_sizes count (%d)"
                % len(part_sizes))
        else:
            add("FAIL", tag, "parts count %d != part_sizes %d"
                % (len(urls), len(part_sizes)))
            ok = False
        bad = [u for u in urls if url_prefix not in u]
        if bad:
            add("FAIL", tag, "%d URL(s) missing prefix %s" % (len(bad), url_prefix))
            ok = False
        else:
            add("PASS", tag, "all URLs on %s" % url_prefix)
        seq = [u.rsplit(".", 1)[-1] for u in urls]
        want = ["%03d" % i for i in range(1, len(urls) + 1)]
        if seq == want:
            add("PASS", tag, "part suffix sequence .%s ok" % ext)
        else:
            add("FAIL", tag, "part suffixes %r != %r" % (seq, want))
            ok = False
    return ok


def main():
    raw = json.load(open(RAW, encoding="utf-8"))
    flt = json.load(open(FLT, encoding="utf-8"))

    print("== 1. OHOS rawfile manifest ==", os.path.relpath(RAW, ROOT))
    raw_parts = {}
    for m in raw.get("models", []):
        tag = "ohos:" + m.get("id", "?")
        if not m.get("key_files"):
            add("FAIL", tag, "key_files empty")
        check_archive(tag, m.get("md5", ""), m.get("size_bytes"),
                      m.get("part_sizes"), m.get("parts"),
                      "gitee.com/yan-tongda/styleme-models/releases/download/models-v1",
                      "zip")
        raw_parts[m["id"]] = len(m.get("part_sizes") or [])

    print("== 2. Flutter models (asr/tts) ==", os.path.relpath(FLT, ROOT))
    flt_parts = {}
    for m in flt.get("models", []):
        mid = m.get("id", "?")
        if m.get("type") in ("asr", "tts"):
            tag = "flt:" + mid
            check_archive(tag, m.get("md5", ""), m.get("size_bytes"),
                          m.get("part_sizes"), m.get("download_parts"),
                          "gitee.com/yan-tongda/styleme-models/releases/download/models-v1",
                          "tar.bz2")
            flt_parts[mid] = len(m.get("part_sizes") or [])
        else:
            # LLM 等其他模型：有 URL 属预期（manifest GET 白名单）；仅记录。
            n = len(m.get("download_urls") or [])
            add("PASS", "flt:" + mid,
                "type=%s download_urls=%d (manifest GET whitelist)"
                % (m.get("type"), n))

    print("== 3. Flutter voice_packs ==")
    for vp in flt.get("voice_packs", []):
        tag = "vp:" + vp.get("id", "?")
        parts = vp.get("part_sizes") or []
        urls = vp.get("download_parts") or []
        if vp.get("type") == "system" or vp.get("id") == "system-default":
            add("PASS", tag, "system voice, zero download by design")
            continue
        check_archive(tag, vp.get("md5", ""), vp.get("size_bytes"),
                      parts, urls if parts else None,
                      "gitee.com/yan-tongda/styleme-models/releases/download/models-v1",
                      "tar.bz2")
        if not parts and (vp.get("download_urls") or []):
            add("WARN", tag, "GitHub-direct-link only (no CN mirror parts) "
                             "-> verify reachability on real device")

    print("== 4. Cross-check part counts (tar.bz2 vs zip variant) ==")
    for mid in sorted(set(flt_parts) & set(raw_parts)):
        if flt_parts[mid] == raw_parts[mid]:
            add("PASS", "x:" + mid, "part counts agree: %d" % flt_parts[mid])
        else:
            add("FAIL", "x:" + mid, "flutter %d vs ohos %d"
                % (flt_parts[mid], raw_parts[mid]))

    fails = [r for r in results if r[0] == "FAIL"]
    warns = [r for r in results if r[0] == "WARN"]
    print("\nSummary: %d checks, %d FAIL, %d WARN"
          % (len(results), len(fails), len(warns)))
    return 2 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
