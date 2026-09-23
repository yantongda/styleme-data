"""构建 release AAB（Agent 沙盒专用入口）。

为什么需要这个脚本：
- 本会话的 bash shim 不完整（无 dirname/ls），多层嵌套引号会被 shell 破坏，
  因此把构建命令固化成文件，用 `python tool/build_aab.py` 调用。
- Release 出包需要 upload-key.jks 与密码（见 android/key.properties），
  绝不能进 CI；这是本机专属流程。
- 构建前必须终止腾讯管家（QQPCExternal.exe），它会拦截 Gradle 的
  文件写入与端口占用，导致随机构建失败。

用法：
    python tool/build_aab.py              # 构建 AAB
    python tool/build_aab.py --apk        # 构建 APK（按 ABI 拆包）
    python tool/build_aab.py --universal  # 构建通用 APK（单文件含全部 ABI，便于侧载）
"""

import os
import re
import subprocess
import sys
import time

ROOT = r"D:/StyleMe"
FLUTTER_ROOT = r"D:/flutter"
DART = os.path.join(FLUTTER_ROOT, "bin/cache/dart-sdk/bin/dart.exe")
SNAPSHOT = os.path.join(FLUTTER_ROOT, "bin/cache/flutter_tools.snapshot")
JAVA_HOME = r"C:\jdk\jdk-17"

# 会在构建期间锁文件/占端口的进程，构建前一律终止
BLOCKERS = ["QQPCExternal.exe"]


def _clean_env():
    """清掉代理变量。

    flutter_tester / Gradle 的环回连接会被 http_proxy 劫持，导致
    "Connection refused" 之类的假故障。构建环境必须是干净的。
    """
    env = {
        k: v
        for k, v in os.environ.items()
        if not k.upper().endswith("_PROXY") and k.upper() != "NO_PROXY"
    }
    env["FLUTTER_ROOT"] = FLUTTER_ROOT
    env["JAVA_HOME"] = JAVA_HOME
    env["PATH"] = JAVA_HOME + r"\bin;" + env.get("PATH", "")
    return env


def kill_blockers():
    """终止已知会干扰构建的进程。找不到就跳过（不是错误）。"""
    for name in BLOCKERS:
        r = subprocess.run(
            ["taskkill", "/F", "/IM", name], capture_output=True
        )
        out = (r.stdout or b"").decode("gbk", "replace")
        alive = subprocess.run(["tasklist"], capture_output=True)
        text = (alive.stdout or b"").decode("gbk", "replace")
        still = len([l for l in text.splitlines() if name.split(".")[0] in l])
        print("[kill] %s -> rc=%d, remaining=%d" % (name, r.returncode, still))
        if r.returncode != 0:
            print("       " + out.strip()[:200])


def build(kind="appbundle", split=True):
    args = [DART, "--disable-dart-dev", SNAPSHOT, "build", kind,
            "--release", "--no-pub"]
    if kind == "apk" and split:
        args += ["--split-per-abi"]
    log = os.path.join(ROOT, "build", "build_%s.log" % kind)
    print("[build] " + " ".join(args))
    t0 = time.time()
    p = subprocess.run(args, cwd=ROOT, env=_clean_env(), capture_output=True)
    out = (p.stdout or b"") + (p.stderr or b"")
    with open(log, "wb") as f:
        f.write(out)
    print("[build] exit=%d elapsed=%.1fs log=%s" % (p.returncode, time.time() - t0, log))
    print(out.decode("utf-8", "replace")[-2500:])
    return p.returncode


def report_artifacts():
    """打印产物路径、大小与 versionCode（从 AAB 内 AndroidManifest 无法直读，
    这里只报文件名与字节数；versionCode 由 pubspec.yaml 决定）。"""
    ver = re.search(
        r"^version: (.*)$",
        open(os.path.join(ROOT, "pubspec.yaml"), encoding="utf-8").read(),
        re.M,
    )
    print("[version] pubspec.yaml -> %s" % (ver.group(1) if ver else "?"))
    for rel in [
        "build/app/outputs/bundle/release/app-release.aab",
        "build/app/outputs/flutter-apk/app-release.apk",
        "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk",
        "build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk",
        "build/app/outputs/flutter-apk/app-x86_64-release.apk",
    ]:
        p = os.path.join(ROOT, rel)
        if os.path.exists(p):
            print("[artifact] %s  %.2f MB" % (rel, os.path.getsize(p) / 1048576))
        else:
            print("[artifact] %s  (missing)" % rel)


if __name__ == "__main__":
    kill_blockers()
    if "--universal" in sys.argv:
        rc = build("apk", split=False)
    elif "--apk" in sys.argv:
        rc = build("apk", split=True)
    else:
        rc = build("appbundle")
    report_artifacts()
    sys.exit(rc)
