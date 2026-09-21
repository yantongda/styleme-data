#!/usr/bin/env python3
"""flutter analyze 的轻量封装（与 run_flutter_tests.py 同款 env 清理）。

用法：python tool/run_flutter_analyze.py [--summary-only]
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLUTTER_ROOT = r"D:\flutter"
DART = os.path.join(FLUTTER_ROOT, "bin", "cache", "dart-sdk", "bin", "dart.exe")
TOOLS = os.path.join(FLUTTER_ROOT, "bin", "cache", "flutter_tools.snapshot")

PROXY_KEYS = (
    "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY", "NO_PROXY",
    "http_proxy", "https_proxy", "all_proxy", "ftp_proxy", "no_proxy",
)


def main():
    env = dict(os.environ)
    for k in PROXY_KEYS:
        env.pop(k, None)
    env["NO_PROXY"] = "127.0.0.1,localhost"
    env["no_proxy"] = "127.0.0.1,localhost"
    env["FLUTTER_ROOT"] = FLUTTER_ROOT

    cmd = [DART, "--disable-dart-dev", "run", TOOLS, "analyze"]
    proc = subprocess.run(cmd, cwd=ROOT, env=env, text=True,
                          encoding="utf-8", errors="replace")
    out = proc.stdout or ""
    if "--summary-only" in sys.argv:
        keep = []
        for line in out.splitlines():
            if (" - " in line and ("error" in line or "warning" in line)) \
                    or line.startswith("Analyzing") or "issues found" in line:
                keep.append(line)
        print("\n".join(keep))
    else:
        print(out)
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
