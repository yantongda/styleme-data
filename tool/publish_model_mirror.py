#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Publish StyleMe model archives to the Gitee mirror (China-accessible fallback).
#
# Why Gitee, and why parts:
#   * GitHub Releases are unreachable from mainland China (and the public
#     gh-proxy endpoints were verified unreliable: ~0.07 MB/s or TLS errors).
#   * Gitee rejects release attachments larger than 100 MB
#     ("验证失败：文件大小已超出限制：100 MB").
#   * Gitee's attachment CDN does NOT honour Range requests (a request with
#     Range: bytes=... still returns 200 with the full body), so resuming
#     inside a single file is impossible.
#   Therefore archives are split into <=26 MB parts: this both stays under the
#   100 MB limit and reduces the retry granularity to one part. The app
#   (ModelDownloadService.downloadParts) downloads the parts listed in
#   assets/models/manifest.json, concatenates them, verifies MD5 and removes
#   the part files.
#
# Usage:
#   python tool/publish_model_mirror.py --token <GITEE_TOKEN> \
#       --repo yan-tongda/styleme-models --tag models-v1 \
#       --archive sherpa-onnx-vits-zh-ll.tar.bz2
#   (repeat --archive per file; parts are built next to each archive)
#
# The script prints a ready-to-paste manifest fragment (download_parts /
# part_sizes / size_bytes / md5).
#
# Notes:
#   * curl is used so that large multipart uploads stay robust; it must run
#     with --ssl-no-revoke on Windows hosts whose CRL server is unreachable
#     (otherwise schannel fails with CRYPT_E_REVOCATION_OFFLINE).
#   * Gitee's release-attachment endpoint takes the numeric release id:
#     POST /repos/{owner}/{repo}/releases/{release_id}/attach_files
#     (using the tag name returns 404).

import argparse
import hashlib
import json
import os
import subprocess
import sys
import time
import urllib.parse

CURL = os.environ.get("CURL", r"C:\Windows\system32\curl.EXE")
API = "https://gitee.com/api/v5"
UA = "User-Agent: StyleMe-mirror/1.0"
CHUNK = 26 * 1024 * 1024


def curl(args, timeout=3600, data=None, token=None):
    cmd = [CURL, "-sS", "--ssl-no-revoke", "-H", UA] + args
    r = subprocess.run(cmd, input=data, capture_output=True, timeout=timeout)
    out = r.stdout.decode("utf-8", "replace")
    err = r.stderr.decode("utf-8", "replace")
    if token:
        out, err = out.replace(token, "***"), err.replace(token, "***")
    return out, err


def api(token, path, method="GET", fields=None):
    url = API + path + ("&" if "?" in path else "?") + "access_token=" + urllib.parse.quote(token)
    if method == "GET":
        out, err = curl([url], token=token)
    else:
        body = urllib.parse.urlencode(fields or {}).encode()
        out, err = curl(["-X", method, url,
                         "-H", "Content-Type: application/x-www-form-urlencoded",
                         "--data-binary", "@-"], data=body, token=token)
    try:
        return json.loads(out)
    except Exception:
        return {"_raw": out[:300], "_err": err[:200]}


def md5_of(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def split_archive(path, chunk=CHUNK):
    parts = []
    i = 0
    with open(path, "rb") as f:
        while True:
            data = f.read(chunk)
            if not data:
                break
            i += 1
            p = "%s.%03d" % (path, i)
            if not (os.path.exists(p) and os.path.getsize(p) == len(data)):
                with open(p, "wb") as g:
                    g.write(data)
            parts.append(p)
    return parts


def ensure_release(token, owner, repo, tag):
    rels = api(token, "/repos/%s/%s/releases" % (owner, repo))
    if isinstance(rels, list):
        for r in rels:
            if r.get("tag_name") == tag:
                print("   release %s exists (id=%s)" % (tag, r.get("id")))
                return r
    created = api(token, "/repos/%s/%s/releases" % (owner, repo), "POST",
                  {"tag_name": tag, "name": "StyleMe model mirror " + tag,
                   "body": "StyleMe 端侧模型国内镜像，仅供 App 内置清单下载。",
                   "target_commitish": "master", "prerelease": "false"})
    print("   created release:", json.dumps(created, ensure_ascii=False)[:160])
    rels = api(token, "/repos/%s/%s/releases" % (owner, repo))
    for r in rels:
        if r.get("tag_name") == tag:
            return r
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", required=True, help="Gitee access token")
    ap.add_argument("--repo", required=True, help="owner/name, e.g. yan-tongda/styleme-models")
    ap.add_argument("--tag", default="models-v1")
    ap.add_argument("--archive", action="append", required=True,
                    help="local archive to publish (repeatable)")
    ap.add_argument("--chunk-mb", type=int, default=26)
    args = ap.parse_args()

    owner, repo = args.repo.split("/", 1)
    chunk = args.chunk_mb * 1024 * 1024
    rel = ensure_release(args.token, owner, repo, args.tag)
    if rel is None:
        print("[ERR] could not resolve the release")
        return 2
    rel_id = rel["id"]

    base = "https://gitee.com/%s/%s/releases/download/%s/" % (owner, repo, args.tag)
    print("\n=== publishing %d archive(s) ===" % len(args.archive))
    for arch in args.archive:
        if not os.path.exists(arch):
            print("   [ERR] missing:", arch)
            return 2
        name = os.path.basename(arch)
        total = os.path.getsize(arch)
        parts = split_archive(arch, chunk)
        print("\n%s\n   %.2f MB -> %d parts, md5=%s" % (name, total / 1048576,
                                                        len(parts), md5_of(arch)))
        for p in parts:
            url = ("%s/repos/%s/%s/releases/%s/attach_files?access_token=%s"
                   % (API, owner, repo, rel_id, urllib.parse.quote(args.token)))
            t0 = time.time()
            out, err = curl(["-X", "POST", url, "-F", "file=@%s" % p], token=args.token)
            try:
                d = json.loads(out)
                print("   %-56s %6.2f MB %4.0fs -> %s"
                      % (os.path.basename(p), os.path.getsize(p) / 1048576,
                         time.time() - t0, "OK" if d.get("browser_download_url") else
                         json.dumps(d, ensure_ascii=False)[:100]))
            except Exception:
                print("   %-56s -> %s | %s" % (os.path.basename(p), out[:120], err[:80]))
        sizes = [os.path.getsize(p) for p in parts]
        print("\n   --- manifest fragment ---")
        print('   "size_mb": %d,' % round(total / 1048576))
        print('   "size_bytes": %d,' % total)
        print('   "md5": "%s",' % md5_of(arch))
        print('   "download_parts": [')
        for i in range(len(parts)):
            print('     "%s%s.%03d"%s' % (base, name, i + 1,
                                          "," if i + 1 < len(parts) else ""))
        print('   ],')
        print('   "part_sizes": %s' % json.dumps(sizes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
