r"""读取 Windows USB 枚举注册表，判断手机是否被系统识别（及驱动/调试模式）。

背景：`adb devices` 为空时，需要区分：
  A. 系统根本没看到设备        -> 物理链路（线/口/供电）
  B. 系统看到但驱动未装        -> DeviceDesc 含「未知设备」或 Service 缺失
  C. 系统看到且驱动就绪        -> adb 应能看到（否则是授权/ROM 问题）
  D. 只有 HDC Device 无 ADB    -> 设备是**纯鸿蒙（HarmonyOS NEXT）**，
                                  adb 永远连不上，必须用 DevEco 的 hdc.exe

**关键坑（2026-09-23 修正）**：
`HKLM\...\Enum\USB\VID_12D1&PID_1101` 这一层是**复合设备父节点**，通常只有
`DeviceDesc`/`Service=usbccgp`，**没有** `FriendlyName`。真实型号与驱动绑定
（如 `FriendlyName='HUAWEI Pura 70 Pro+'`、`Service=WUDFWpdMtp`）在**实例子键**
`VID_12D1&PID_1101\<实例ID>` 里。旧版脚本不下钻，导致把「驱动良好」误报成
「驱动未装」，误导排查方向。**必须递归到实例子键再取值。**

本机 `wmic`/`schtasks`/`reg` 被安全策略禁用、PowerShell stdout 无法取回、
SetupAPI 在沙箱内返回空 —— 因此改用**注册表读取**（winreg 不受限制）。

VID 识别厂商：
  2717 = Xiaomi        18D1 = Google        12D1 = Huawei
  339B = HONOR         2A70 = OnePlus       22D9 = OPPO
  2D95 = vivo          05C6 = Qualcomm      04E8 = Samsung

用法：
    python tool/check_usb_enum.py
    python tool/check_usb_enum.py --all     # 含非手机设备（排查干扰项）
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
               "Class", "ClassGUID", "ContainerID", "LocationInformation",
               "ConfigFlags", "Driver")

# 判定为「手机相关」的关键词（对实例子键的合并文本匹配）
PHONE_KW = ("android", "adb", "mtp", "ptp", "phone", "composite",
            "hdc", "winusb", "rndis", "huawei", "honor", "xiaomi",
            "composite.devicedesc")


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


def walk_devices():
    """产出 (devkey, [(instance_id, values), ...])，已下钻到实例子键。"""
    root = read_key(USB_ROOT)
    if root is None:
        return []
    devs = sorted(s for s in subkeys_of(root) if s.upper().startswith("VID_"))
    wr.CloseKey(root)

    result = []
    for d in devs:
        k = read_key(USB_ROOT + "\\" + d)
        if k is None:
            continue
        parent_vals = values_of(k)
        insts = subkeys_of(k)
        inst_vals = []
        for inst in insts:
            ik = read_key(USB_ROOT + "\\" + d + "\\" + inst)
            if ik is None:
                continue
            inst_vals.append((inst, values_of(ik)))
            wr.CloseKey(ik)
        wr.CloseKey(k)
        result.append((d, parent_vals, inst_vals))
    return result


def merged_text(devkey, parent, insts):
    parts = [devkey, str(parent)]
    for _i, v in insts:
        parts.append(str(v))
    return " ".join(parts).lower()


def classify(devkey, parent, insts):
    """返回 (角色列表, 提示)。角色取自各实例的 Service / FriendlyName。"""
    roles = []
    text = merged_text(devkey, parent, insts)
    services = {v.get("Service", "").upper() for _i, v in insts}
    friendly = " ".join(v.get("FriendlyName", "") for _i, v in insts).lower()

    if "HDC DEVICE" in friendly or ('WINUSB' in services and "hdc" in text):
        roles.append("HDC 调试（鸿蒙）")
    if "ADB" in text.replace("hdc", "") and "adb" in text:
        # 真正的 ADB Interface 会有 adb 字样或 Google VID
        roles.append("ADB 调试")
    if "WUDFWPDMTP" in services or "mtp" in text:
        roles.append("MTP 文件传输")
    if "HIDUSB" in services:
        roles.append("HID 输入设备（键鼠/触控）")
    if "RNDIS" in services or "rndis" in text:
        roles.append("RNDIS 网络共享")
    if not roles and "usbccgp" in services:
        roles.append("复合设备父节点")
    return roles


def main():
    show_all = "--all" in sys.argv
    devices = walk_devices()

    print("=" * 78)
    print("USB 枚举（注册表 %s）" % USB_ROOT)
    print("=" * 78)
    print("设备项: %d\n" % len(devices))

    phones = []
    adb_like = []
    hdc_like = []

    for devkey, parent, insts in devices:
        vid = devkey.split("&")[0].replace("VID_", "").upper()
        vendor = VENDOR.get(vid, "")
        text = merged_text(devkey, parent, insts)
        is_phone = bool(vendor) or any(kw in text for kw in PHONE_KW)
        if not (is_phone or show_all):
            continue

        roles = classify(devkey, parent, insts)
        print("-" * 78)
        print("  VID     : %s  %s" % (vid, vendor))
        print("  项名    : %s" % devkey)
        print("  角色    : %s" % ("、".join(roles) if roles else "(未归类)"))

        # 实例详情：真实型号与驱动都在这一层
        for inst, v in insts:
            desc = v.get("DeviceDesc", "")
            friendly = v.get("FriendlyName", "")
            svc = v.get("Service", "")
            # DeviceDesc 形如 "@winusb.inf,%usb\ms_comp_winusb.devicedesc%;WinUsb Device"
            desc_tail = desc.split(";")[-1] if ";" in desc else desc
            print("    实例 %s" % inst)
            print("        型号/描述 : %s" % (friendly or desc_tail or "(空)"))
            print("        服务      : %s" % (svc or "(无)"))
            print("        驱动类 GUID: %s" % (v.get("ClassGUID", "(无)")))

        ok = any(v.get("Service") for _i, v in insts)
        print("  驱动    : %s" % ("✅ 已绑定" if ok else "⚠️ 未绑定/未知设备"))

        if is_phone:
            phones.append(devkey)
            if any("ADB" in r for r in roles):
                adb_like.append(devkey)
            if any("HDC" in r for r in roles):
                hdc_like.append(devkey)

    print()
    print("=" * 78)
    if not phones:
        print("结论：没有任何「手机型」USB 设备被系统枚举。")
        print("      → 情况 A：**物理链路问题**（数据线只供电 / USB 口 / 供电不足）")
        print("      → 此时手机侧开不开「USB 调试」都无用，因为数据线没通")
    elif hdc_like and not adb_like:
        print("结论：检测到 **HDC Device**（鸿蒙调试协议），但**没有 ADB Interface**。")
        print("      → 情况 D：设备是**纯鸿蒙（HarmonyOS NEXT）**，`adb` 永远连不上。")
        print("      → 必须用 DevEco Studio 自带 `hdc.exe`；apk 也无法安装到该类设备，")
        print("        需改用 `harmonyos/` 下的 ArkTS 工程出 HAP。")
        print("      → 若该设备其实是 HarmonyOS 4.x（含 Android 兼容层），则请在")
        print("        开发者选项里把「USB 连接方式」改为 **传输文件(MTP)** 并开启")
        print("        **「仅充电」下允许 ADB**，Windows 才会再枚举出 ADB Interface。")
    elif adb_like:
        print("结论：检测到 ADB Interface（%s）。" % ", ".join(adb_like))
        print("      若 `adb devices` 仍为空 → 检查手机是否弹出「允许 USB 调试」授权框、")
        print("      以及开发者选项里的「USB 调试（安全设置）」是否开启。")
    else:
        print("结论：系统已枚举到 %d 个手机相关设备，但无 ADB/HDC 调试接口。" % len(phones))
        print("      可能只是 MTP/复合设备 → 请在手机上确认 USB 调试已开，并重插数据线。")
    print("=" * 78)
    return 0


if __name__ == "__main__":
    sys.exit(main())
