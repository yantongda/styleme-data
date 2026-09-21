#!/usr/bin/env python3
"""在本地 Windows 沙盒里跑 flutter test 的可靠封装。

背景（踩过的坑，勿「优化」掉）：
1. 本机 shell 带 HTTP_PROXY/HTTPS_PROXY=http://127.0.0.1:1433，会劫持 flutter_tester
   的环回 WebSocket，报 `WebSocketException: Invalid WebSocket upgrade request`。
   → 必须在子进程 env 里剔除 *_PROXY，并显式设 NO_PROXY=127.0.0.1,localhost。
2. 并行 flutter_tools 会争 bin/cache/lockfile → 启动前删掉本地 lockfile。
3. bash shim 缺 env/tail/head/dirname → 一切交给 python subprocess。

用法：
  python tool/run_flutter_tests.py                    # 全量
  python tool/run_flutter_tests.py test/a_test.dart   # 指定文件
  python tool/run_flutter_tests.py --filter xxx       # 按用例名过滤
  python tool/run_flutter_tests.py --json --filter yyy # JSON reporter（便于脚本定位失败用例）
"""

import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FLUTTER_ROOT = r"D:\flutter"
DART = os.path.join(FLUTTER_ROOT, "bin", "cache", "dart-sdk", "bin", "dart.exe")
TOOLS = os.path.join(FLUTTER_ROOT, "bin", "cache", "flutter_tools.snapshot")
LOCKFILE = os.path.join(FLUTTER_ROOT, "bin", "cache", "lockfile")

PROXY_KEYS = (
    "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "FTP_PROXY", "NO_PROXY",
    "http_proxy", "https_proxy", "all_proxy", "ftp_proxy", "no_proxy",
)


def clean_env():
    env = dict(os.environ)
    for k in PROXY_KEYS:
        env.pop(k, None)
    env["NO_PROXY"] = "127.0.0.1,localhost"
    env["no_proxy"] = "127.0.0.1,localhost"
    env["FLUTTER_ROOT"] = FLUTTER_ROOT
    return env


def main():
    args = [a for a in sys.argv[1:]]
    use_json = "--json" in args
    args = [a for a in args if a != "--json"]
    cmd = [DART, "--disable-dart-dev", "run", TOOLS, "test"]
    if not args:
        pass
    elif args[0] == "--filter":
        cmd.extend(["--plain-name", args[1]])
    else:
        cmd.extend(args)
    cmd.append("--reporter=json" if use_json else "--reporter=compact")

    if os.path.exists(LOCKFILE):
        try:
            os.remove(LOCKFILE)
        except OSError:
            pass

    t0 = time.time()
    proc = subprocess.run(cmd, cwd=ROOT, env=clean_env(), text=True,
                          encoding="utf-8", errors="replace")
    print("\n== exited %d in %.1fs ==" % (proc.returncode, time.time() - t0))
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
