#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# StyleMe on-device verification helper for the model-download feature.
#
# ASCII-only console output. Requires adb (D:/Android/platform-tools/adb.exe or
# adb on PATH) and a USB-connected device with USB debugging enabled.
#
# Subcommands:
#   status              show device, install state, wifi/mobile switches
#   install [apk]       install (or reinstall) the APK
#   launch              start the app
#   wifi                wifi ON, mobile data OFF
#   mobile              wifi OFF, mobile data ON   (metered: dialog must appear)
#   off                 both OFF                    (drives DownloadNetworkType.none)
#   shot <name>         screenshot -> verify_shots/<name>.png
#   logs [name]         dump flutter/相关 logcat -> verify_shots/<name>.txt
#   clear               clear the pending wifi-only queue state (app data reset)
#   guidance            print the manual checklist with pass criteria

import os
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHOT_DIR = os.path.join(ROOT, "verify_shots")
PKG = "com.styleme.app"
APK = os.path.join(
    ROOT, "build", "app", "outputs", "flutter-apk", "app-release.apk")
ADB_CANDIDATES = [
    r"D:/Android/platform-tools/adb.exe",
    r"C:/Android/Sdk/platform-tools/adb.exe",
    "adb",
]


def adb_path():
    for c in ADB_CANDIDATES:
        if c == "adb" or os.path.exists(c):
            return c
    return None


def run(args, timeout=60, binary=False):
    exe = adb_path()
    if exe is None:
        print("[ERR] adb not found; set the path in ADB_CANDIDATES")
        sys.exit(2)
    try:
        r = subprocess.run([exe] + args, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        print("[ERR] adb timeout:", " ".join(args))
        return None
    if binary:
        return r.stdout
    out = (r.stdout + r.stderr).decode("utf-8", "replace")
    return out


def shell(cmd, timeout=60):
    return run(["shell"] + cmd.split(), timeout=timeout)


def device_ready():
    """严格解析 `adb devices` 的设备行（忽略 daemon 启动信息与空行）。

    注意：daemon 启动提示走 stderr，若与 stdout 混在一起会被误判为「已连接」。
    """
    exe = adb_path()
    if exe is None:
        print("[ERR] adb not found; set the path in ADB_CANDIDATES")
        return False
    try:
        r = subprocess.run([exe, "devices"], capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        print("[ERR] adb devices timeout")
        return False
    out = r.stdout.decode("utf-8", "replace")
    found = []
    for line in out.splitlines()[1:]:
        line = line.strip()
        if not line or line.startswith("*"):
            continue
        parts = line.split()
        if len(parts) >= 2:
            found.append((parts[0], parts[1]))
    if not found:
        print("[ERR] no device attached. Steps:")
        print("      1) connect the phone via USB (data cable, not charge-only)")
        print("      2) Settings -> Developer options -> USB debugging ON")
        print("      3) accept the 'Allow USB debugging?' prompt on the phone")
        return False
    ok = True
    for serial, state in found:
        print("      device: %s (%s)" % (serial, state))
        if state != "device":
            print("      [WARN] state is '%s' - unlock the phone / accept the "
                  "USB debugging prompt" % state)
            ok = False
    return ok


def cmd_status():
    if not device_ready():
        return 1
    print("[OK] device attached")
    out = shell("pm list packages %s" % PKG) or ""
    print("      installed:", "yes" if PKG in out else "no")
    wifi = (shell("settings get global wifi_on") or "").strip()
    data = (shell("settings get global mobile_data") or "").strip()
    print("      wifi_on =", wifi, "(1=on, 0=off)")
    print("      mobile_data =", data)
    return 0


def cmd_install(apk=None):
    if not device_ready():
        return 1
    path = apk or APK
    if not os.path.exists(path):
        print("[ERR] APK not found:", path)
        print("      build first: flutter build apk --release")
        return 2
    print("[..] installing", os.path.basename(path),
          "(%.1f MB)" % (os.path.getsize(path) / 1048576.0))
    out = run(["install", "-r", path], timeout=600) or ""
    ok = "Success" in out
    print("[OK] install success" if ok else "[ERR] install failed")
    if not ok:
        print(out[-800:])
    return 0 if ok else 1


def cmd_launch():
    if not device_ready():
        return 1
    out = shell("am start -n %s/.MainActivity" % PKG) or ""
    print("[OK] launch requested" if "Error" not in out else "[ERR] " + out)
    return 0


def _toggle(kind):
    """kind: wifi | mobile | off"""
    if not device_ready():
        return 1
    if kind in ("wifi", "off"):
        shell("svc wifi disable" if kind == "off" else "svc wifi enable")
    if kind in ("mobile", "off"):
        shell("svc data disable" if kind == "off" else "svc data enable")
    time.sleep(6)  # 等系统网络状态切换稳定
    wifi = (shell("settings get global wifi_on") or "").strip()
    data = (shell("settings get global mobile_data") or "").strip()
    print("[OK] requested:", kind)
    print("      wifi_on =", wifi, "| mobile_data =", data)
    print("      NOTE: some OEM ROMs block 'svc' from adb shell; if the values")
    print("            did not change, toggle manually on the phone.")
    return 0


def cmd_shot(name="shot"):
    if not device_ready():
        return 1
    os.makedirs(SHOT_DIR, exist_ok=True)
    path = os.path.join(SHOT_DIR, "%s.png" % name)
    data = run(["exec-out", "screencap", "-p"], timeout=120, binary=True)
    if not data or len(data) < 1000:
        print("[ERR] screencap returned no data")
        return 1
    with open(path, "wb") as f:
        f.write(data)
    print("[OK] screenshot ->", os.path.relpath(path, ROOT),
          "(%.0f KB)" % (len(data) / 1024.0))
    return 0


def cmd_logs(name="logs"):
    if not device_ready():
        return 1
    os.makedirs(SHOT_DIR, exist_ok=True)
    out = run(["logcat", "-d", "-v", "time"], timeout=180) or ""
    keep = [
        l for l in out.splitlines()
        if ("flutter" in l.lower() or "[NET]" in l or "[DL]" in l
            or "styleme" in l.lower())
    ]
    path = os.path.join(SHOT_DIR, "%s.txt" % name)
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(keep))
    print("[OK] %d related log lines ->" % len(keep),
          os.path.relpath(path, ROOT))
    for l in keep[-25:]:
        print("      ", l)
    return 0


def cmd_clear():
    if not device_ready():
        return 1
    run(["shell", "pm", "clear", PKG], timeout=120)
    print("[OK] app data cleared (onboarding + wifi-only queue reset)")
    return 0


def cmd_guidance():
    print(GUIDANCE)
    return 0


GUIDANCE = """\
=== StyleMe 真机验证清单（模型下载） ===

准备：手机 USB 连接 + 开启 USB 调试；python tool/verify_download_device.py status

[A] WiFi 下不弹窗、直接下载
    1) wifi            切到 WiFi（数据关闭）
    2) launch          启动 App（已下载过模型则先在 App 内删除）
    3) 在「模型管理」点标准版「下载」
    4) shot a_wifi_confirm ; logs a_wifi
    期望：WiFi + 大文件 → 出现「体积较大，建议 WiFi」确认框（≥300MB 一律确认）
    通过判据：弹窗出现；选「继续下载」后开始下载

[B] 移动网络必须提示（核心承诺）
    1) mobile          切到移动网络（WiFi 关闭）
    2) 再次点「下载」
    3) shot b_mobile_dialog ; logs b_mobile
    期望：文案含「当前是移动网络」，三个按钮：[取消]/[仅 WiFi 下载]/[继续下载]
    通过判据：弹窗出现且含「移动网络」字样（日志中 [NET] type=mobile）

[C] 选「仅 WiFi 下载」→ 连上 WiFi 后自动开始
    1) 在 [B] 的弹窗里点「仅 WiFi 下载」
    2) shot c_queued ; logs c_queued
    期望：提示「已加入等待队列：连上 WiFi 后将自动开始下载」；
          此时**不应**有下载流量
    3) 保持 App 在前台，执行：wifi
    4) 等 35s（队列 30s 轮询一次）
    5) shot c_autostart ; logs c_autostart
    期望：日志出现 [WIFI-QUEUE] auto-start；界面进入下载中（进度条/速度/剩余）
    通过判据：无需任何手动点击，下载自行开始

[D] 暂停 → 继续 真的接着下（不重下整包）
    1) 下载进行到约 20-50MB 时点「暂停」
    2) shot d_paused ; logs d_paused
    期望：显示「已暂停，可继续」+ [继续] 按钮；不显示红色错误
    3) 记录已下载量，点「继续」
    4) shot d_resumed ; logs d_resumed
    通过判据：已下载量从暂停处继续增长（不回到 0）；
              日志可见 [DL] resume with Range 或 .part 继续增长
    5) 也可用 adb 复核分片：
       adb shell run-as com.styleme.app ls -l files/models   (debug 包)

[E] 下载完成 → 自动加载 → 走真实 LLM
    1) 等下载完成（约 469MB / 1066MB，视机型选择）
    2) shot e_done ; logs e_done
    期望：提示「模型已就绪，可以开始使用 AI 推荐了」；
          推荐页顶部「AI 模型未加载」提示条消失
    通过判据：提示条消失 + 推荐可用

注意：release 包不能 run-as，[D] 的分片复核请用 debug 包
      （flutter build apk --debug）。
"""


def main():
    args = sys.argv[1:]
    cmd = args[0] if args else "guidance"
    rest = args[1:]
    if cmd == "status":
        return cmd_status()
    if cmd == "install":
        return cmd_install(rest[0] if rest else None)
    if cmd == "launch":
        return cmd_launch()
    if cmd in ("wifi", "mobile", "off"):
        return _toggle(cmd)
    if cmd == "shot":
        return cmd_shot(rest[0] if rest else "shot")
    if cmd == "logs":
        return cmd_logs(rest[0] if rest else "logs")
    if cmd == "clear":
        return cmd_clear()
    if cmd in ("guidance", "help", "-h", "--help"):
        return cmd_guidance()
    print("[ERR] unknown subcommand:", cmd)
    print("      see: python tool/verify_download_device.py guidance")
    return 2


if __name__ == "__main__":
    sys.exit(main())
