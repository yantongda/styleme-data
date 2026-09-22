"""Windows 上诊断 adb 看不到设备的原因（纯 Python，不依赖 wmic/powershell）。

背景：`adb devices` 列表为空有四种常见原因，需要分别定位：
  1. 设备未真正连接（USB 线只供电 / 数据线损坏 / 前置面板供电不足）
  2. 设备已连接但「USB 调试」未开启开发者选项
  3. 已连接但 adb 驱动未装（设备管理器显示未知设备 / 带感叹号）
  4. 已授权过但 RSA 指纹失效（`adb devices` 会显示 `unauthorized`，而非空）
  5. adb 服务被杀（每次调用都 `daemon not running` 是强信号）

本脚本用 SetupAPI 枚举 USB 设备，找出 Android 相关节点及其状态。
不用 wmic/schtasks/reg（本机安全策略禁用），也不用 powershell（无法取回 stdout）。

用法：
    python tool/diagnose_adb.py
"""

import ctypes
import ctypes.wintypes as wt
import subprocess
import sys
import time

ADB = r"D:\Android\platform-tools\adb.exe"

# SetupAPI
setupapi = ctypes.WinDLL("setupapi", use_last_error=True)
DIGCF_PRESENT = 0x02
DIGCF_ALLCLASSES = 0x04
SPDRP_DEVICEDESC = 0x00
SPDRP_HARDWAREID = 0x01
SPDRP_FRIENDLYNAME = 0x0C
SPDRP_CLASS = 0x07
SPDRP_MFG = 0x0B


class SP_DEVINFO_DATA(ctypes.Structure):
    _fields_ = [
        ("cbSize", wt.DWORD),
        ("ClassGuid", ctypes.c_byte * 16),
        ("DevInst", wt.DWORD),
        ("Reserved", ctypes.POINTER(wt.ULONG)),
    ]


def _prop(h, devinfo, prop):
    buf = ctypes.create_unicode_buffer(1024)
    req = wt.DWORD(0)
    ok = setupapi.SetupDiGetDeviceRegistryPropertyW(
        h, ctypes.byref(devinfo), prop, None, buf,
        ctypes.sizeof(buf), ctypes.byref(req))
    return buf.value if ok else ""


def enum_usb():
    """枚举当前已连接的全部设备（不限 USB 类），返回 Android 相关的。"""
    h = setupapi.SetupDiGetClassDevsW(
        None, None, None, DIGCF_PRESENT | DIGCF_ALLCLASSES)
    if h == -1:
        return []
    out = []
    devinfo = SP_DEVINFO_DATA()
    devinfo.cbSize = ctypes.sizeof(SP_DEVINFO_DATA)
    i = 0
    while setupapi.SetupDiEnumDeviceInfo(h, i, ctypes.byref(devinfo)):
        desc = _prop(h, devinfo, SPDRP_DEVICEDESC)
        friendly = _prop(h, devinfo, SPDRP_FRIENDLYNAME)
        hwid = _prop(h, devinfo, SPDRP_HARDWAREID) or _prop(h, devinfo, SPDRP_HARDWAREID)
        mfg = _prop(h, devinfo, SPDRP_MFG)
        blob = " ".join([desc, friendly, hwid, mfg]).lower()
        if any(k in blob for k in ("adb", "android", "google", "mtp", "composite")):
            out.append((desc, friendly, mfg, hwid))
        i += 1
    setupapi.SetupDiDestroyDeviceInfoList(h)
    return out


def run(cmd, timeout=60):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except Exception as e:
        return "[ERR] %s" % e


def main():
    print("=" * 78)
    print("adb 设备诊断")
    print("=" * 78)

    print("\n[1] adb version")
    print(run([ADB, "version"]).strip())

    print("\n[2] adb devices -l")
    print(run([ADB, "devices", "-l"]).strip() or "(空)")

    print("\n[3] adb 服务状态（连续两次调用，判断 daemon 是否被杀）")
    a = run([ADB, "devices"])
    time.sleep(1)
    b = run([ADB, "devices"])
    restarted = ("daemon not running" in b) or ("daemon not running" in a)
    print("第一次: %s" % a.strip().replace("\n", " | "))
    print("第二次: %s" % b.strip().replace("\n", " | "))
    print("→ daemon 是否被杀: %s" % ("是（异常）" if restarted else "否（正常）"))

    print("\n[4] USB / Android 相关设备枚举（SetupAPI）")
    devs = enum_usb()
    if not devs:
        print("  ⚠️ 未发现任何 ADB/Android/MTP 相关设备")
        print("     → 大概率是：数据线只供电 / USB 调试未开 / 驱动未装")
    else:
        for desc, friendly, mfg, hwid in devs:
            print("  ----------------------------------------")
            print("  描述    : %s" % (desc or "-"))
            print("  友好名  : %s" % (friendly or "-"))
            print("  厂商    : %s" % (mfg or "-"))
            print("  硬件ID  : %s" % (hwid or "-"))
            # 判断驱动是否装好：硬件ID 前缀 USB\ 后面应能解析，未装驱动常表现为
            # 友好名含「未知设备」或硬件ID 异常
            low = (friendly + desc).lower()
            if "未知" in low or "unknown" in low or "其他设备" in friendly:
                print("  ⚠️ 驱动可能未安装")

    print("\n[5] adb 服务器进程")
    text = run(["tasklist"])
    n = len([l for l in text.splitlines() if "adb.exe" in l.lower()])
    print("  adb.exe 进程数: %d" % n)
    if n == 0:
        print("  → adb daemon 未驻留（每次调用重建，通常意味着被安全软件或策略杀掉）")

    print("\n" + "=" * 78)
    print("请按以下顺序排查（最常见在前）：")
    print("  1. 手机上「设置 → 关于手机 → 连续点版本号 7 次」开启开发者选项")
    print("  2. 「开发者选项 → USB 调试」打开")
    print("  3. 换一根**数据线**（很多线只供电不传数据）+ 换 USB 口（避开前置面板/HUB）")
    print("  4. 插上后手机应弹「允许 USB 调试」→ 勾选「一律允许」")
    print("  5. 若手机显示已连接但 adb 仍空 → 设备管理器看是否「未知设备」，需装厂商 USB 驱动")
    print("=" * 78)
    return 0


if __name__ == "__main__":
    sys.exit(main())
