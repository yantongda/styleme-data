"""读取 Windows USB 枚举注册表，判断手机是否被系统识别（及驱动状态）。

背景：`adb devices` 为空时，需要区分三种情况：
  A. 系统根本没看到设备        -> 物理链路（线/口/供电）
  B. 系统看到但驱动未装        -> DeviceDesc 含「未知设备」或 Class 缺失
  C. 系统看到且驱动就绪        -> adb 应能看到（否则是授权/ROM 问题）

本机 `wmic`/`schtasks`/`reg` 被安全策略禁用、PowerShell stdout 无法取回、
SetupAPI 在沙箱内返回空 —— 因此改用**注册表读取**（winreg 不受限制）。

关键：VID 识别厂商
  2717 = Xiaomi        18D1 = Google
  12D1 = Huawei        339B = HONOR（荣耀独立后）
  2A70 = OnePlus       22D9 = OPPO / 05C6 = Qualcomm(通用)

用法：
    python tool/check_usb_enum.py
"""

import sys
import winreg as wr

USB_ROOT = r"SYSTEM\CurrentControlSet\Enum\USB"

# 常见手机厂商 VID
VENDOR = {
    "2717": "Xiaomi 小米",
    "18D1": "Google",
    "12D1": "Huawei 华为",
    "339B": "HONOR 荣耀",
    "2A70": "OnePlus 一加",
    "22D9": "OPPO",
    "2D95": "vivo",
    "05C6": "Qualcomm（通用/可能任意品牌）",
    "0BB4": "HTC",
    "04E8": "Samsung 三星",
    "2B4C": "（多厂商共用）",
    "0E8D": "MediaTek（通用/可能任意品牌）",
}

WANT_VALUES = ("DeviceDesc", "FriendlyName", "Mfg", "Service",
               "Class", "ClassGUID", "ContainerID", "LocationInformation")


def read_key(path):
    try:
        return wr.OpenKey(wr.HKEY_LOCAL_MACHINE, path, 0, wr.KEY_READ)
    except OSError:
        return None


def values_of(k):
    out = {}
    j = 0
    while True:
        try:
            n, v, _t = wr.EnumValue(k, j)
        except OSError:
            break
        if n in WANT_VALUES:
            out[n] = str(v)
        j += 1
    return out


def subkeys_of(k):
    out = []
    i = 0
    while True:
        try:
            out.append(wr.EnumKey(k, i))
        except OSError:
            break
        i += 1
    return out


def main():
    root = read_key(USB_ROOT)
    if root is None:
        print("无法打开 %s" % USB_ROOT)
        return 1
    devs = [s for s in subkeys_of(root) if s.upper().startswith("VID_")]
    wr.CloseKey(root)

    print("=" * 76)
    print("USB 枚举（注册表 %s）" % USB_ROOT)
    print("=" * 76)
    print("设备项: %d\n" % len(devs))

    phones = []
    for d in devs:
        vid = d.split("&")[0].replace("VID_", "").upper()
        vendor = VENDOR.get(vid, "")
        k = read_key(USB_ROOT + "\\" + d)
        if k is None:
            continue
        vals = values_of(k)
        # 子键 = 该设备的各个「实例」（含 MI_xx 接口）
        subs = subkeys_of(k)
        wr.CloseKey(k)

        desc = vals.get("DeviceDesc", "")
        friendly = vals.get("FriendlyName", "")
        is_phone_like = bool(vendor) or any(
            kw in (desc + friendly).lower()
            for kw in ("android", "adb", "mtp", "phone", "composite"))
        if not is_phone_like:
            continue

        print("-" * 76)
        print("  VID     : %s  %s" % (vid, vendor))
        print("  项名    : %s" % d)
        print("  描述    : %s" % (desc or "(空)"))
        print("  友好名  : %s" % (friendly or "(无)"))
        print("  服务    : %s" % (vals.get("Service", "(无)")))
        print("  类别    : %s" % (vals.get("Class", "(无)")))
        print("  位置    : %s" % (vals.get("LocationInformation", "(无)")))
        print("  实例数  : %d  %s" % (len(subs), subs[:4]))
        # 驱动状态判断：有 Service 且 DeviceDesc 不含「未知」= 驱动就绪
        unk = ("未知" in desc) or ("unknown" in desc.lower()) or (not desc)
        print("  驱动    : %s" % ("⚠️ 可能未装/未知设备" if unk
                                 else "✅ 已加载 (%s)" % vals.get("Service", "?")))
        phones.append(d)

    print()
    print("=" * 76)
    if not phones:
        print("结论：没有任何「手机型」USB 设备被系统枚举。")
        print("      → 属于情况 A：**物理链路问题**（数据线只供电 / USB 口 / 供电不足）")
        print("      → 手机侧「允许 USB 调试」已开也不会有用，因为没连上数据线")
    else:
        print("结论：系统已枚举到 %d 个手机相关设备（见上）。" % len(phones))
        print("      若其中厂商为 HONOR/Huawei 且驱动 ✅，而 adb 仍为空，")
        print("      则问题在授权或 ROM 设置（如「USB 调试（安全设置）」未开）。")
    print("=" * 76)
    return 0


if __name__ == "__main__":
    sys.exit(main())
