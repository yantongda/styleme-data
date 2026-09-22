"""列出全部当前已连接设备，用于判断「USB 插入是否被系统感知」。

用途：当 `adb devices` 为空时，先确认操作系统是否**至少看到了一个新设备**。
- 若系统完全看不到 → 物理链路问题（线/口/供电），与 adb 无关
- 若系统看到但 adb 看不到 → 驱动或授权问题

对比方法：拔掉手机跑一次，插上再跑一次，比较差异。

用法：
    python tool/list_usb_devices.py            # 全部设备摘要
    python tool/list_usb_devices.py --all      # 含非 USB 类
    python tool/list_usb_devices.py --save a   # 存快照到 build/usb_a.txt
"""

import ctypes
import ctypes.wintypes as wt
import sys
import time

setupapi = ctypes.WinDLL("setupapi", use_last_error=True)
DIGCF_PRESENT = 0x02
DIGCF_ALLCLASSES = 0x04
SPDRP_DEVICEDESC = 0x00
SPDRP_HARDWAREID = 0x01
SPDRP_FRIENDLYNAME = 0x0C
SPDRP_MFG = 0x0B
SPDRP_CLASS = 0x07


class SP_DEVINFO_DATA(ctypes.Structure):
    _fields_ = [
        ("cbSize", wt.DWORD),
        ("ClassGuid", ctypes.c_byte * 16),
        ("DevInst", wt.DWORD),
        ("Reserved", ctypes.POINTER(wt.ULONG)),
    ]


def _prop(h, devinfo, prop):
    buf = ctypes.create_unicode_buffer(2048)
    req = wt.DWORD(0)
    ok = setupapi.SetupDiGetDeviceRegistryPropertyW(
        h, ctypes.byref(devinfo), prop, None, buf, ctypes.sizeof(buf), ctypes.byref(req))
    return buf.value if ok else ""


def enumerate_all():
    h = setupapi.SetupDiGetClassDevsW(None, None, None,
                                     DIGCF_PRESENT | DIGCF_ALLCLASSES)
    if h == -1:
        return []
    rows = []
    d = SP_DEVINFO_DATA()
    d.cbSize = ctypes.sizeof(SP_DEVINFO_DATA)
    i = 0
    while setupapi.SetupDiEnumDeviceInfo(h, i, ctypes.byref(d)):
        rows.append({
            "desc": _prop(h, d, SPDRP_DEVICEDESC),
            "friendly": _prop(h, d, SPDRP_FRIENDLYNAME),
            "mfg": _prop(h, d, SPDRP_MFG),
            "cls": _prop(h, d, SPDRP_CLASS),
            "hwid": _prop(h, d, SPDRP_HARDWAREID),
        })
        i += 1
    setupapi.SetupDiDestroyDeviceInfoList(h)
    return rows


ANDROID_HINTS = ("android", "adb", "mtp", "google", "honor", "huawei",
                 "hisuite", "composite")


def main():
    rows = enumerate_all()
    show_all = "--all" in sys.argv
    hits = []
    for r in rows:
        blob = " ".join([r["desc"], r["friendly"], r["mfg"], r["hwid"]]).lower()
        if any(k in blob for k in ANDROID_HINTS):
            hits.append(r)

    print("设备总数: %d" % len(rows))
    print("Android/HONOR/MTP 相关: %d" % len(hits))
    print()
    if hits:
        for r in hits:
            print("-" * 70)
            print("  描述  : %s" % (r["desc"] or "-"))
            print("  友好名: %s" % (r["friendly"] or "-"))
            print("  厂商  : %s" % (r["mfg"] or "-"))
            print("  类别  : %s" % (r["cls"] or "-"))
            print("  硬件ID: %s" % (r["hwid"] or "-"))
    else:
        print("⚠️ 未发现任何 Android/HONOR/MTP 相关设备。")
        print("   → 说明插入手机后，Windows 根本没有枚举出新设备。")
        print("   → 这是**物理链路**问题，不是 adb/驱动问题。")

    if "--all" in sys.argv:
        print("\n=== 全部设备（仅显示有友好名的）===")
        for r in sorted(rows, key=lambda x: x["friendly"] or x["desc"]):
            nm = r["friendly"] or r["desc"]
            if nm:
                print("  [%s] %s" % (r["cls"] or "?", nm))

    # 快照
    for i, a in enumerate(sys.argv):
        if a == "--save" and i + 1 < len(sys.argv):
            import os
            os.makedirs("build", exist_ok=True)
            fn = "build/usb_%s.txt" % sys.argv[i + 1]
            with open(fn, "w", encoding="utf-8") as f:
                f.write("# snapshot %s\n" % time.strftime("%Y-%m-%d %H:%M:%S"))
                for r in sorted(rows, key=lambda x: x["friendly"] or x["desc"]):
                    f.write("%s\t%s\t%s\t%s\n" % (r["desc"], r["friendly"],
                                                  r["mfg"], r["hwid"]))
            print("\n已保存快照: %s" % fn)
    return 0


if __name__ == "__main__":
    sys.exit(main())
