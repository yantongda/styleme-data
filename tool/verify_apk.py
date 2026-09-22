"""校验 release APK：版本号 / 权限 / 签名 / 体积 / sha256。

为什么需要：
- 本机 `aapt`/`aapt2`/`bundletool` 不可用，`wmic`/`reg`/`schtasks` 被安全策略禁用。
- APK 的 AndroidManifest.xml 是 AXML（二进制 XML），必须自己解析。
- 出包后逐项核对是上架前的硬门禁，绝不能只看 Flutter 打印的 "√ Built"。

用法：
    python tool/verify_apk.py                       # 校验 arm64-v8a
    python tool/verify_apk.py path/to/app.apk
"""

import hashlib
import os
import struct
import sys
import zipfile

ROOT = r"D:\StyleMe"
DEFAULT = os.path.join(
    ROOT, "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk"
)

# AXML 中的权限字符串（AndroidManifest.xml 里 uses-permission 的 name）
EXPECTED_PERMS = [
    "android.permission.INTERNET",
    "android.permission.RECORD_AUDIO",
    "android.permission.CAMERA",
    "android.permission.MODIFY_AUDIO_SETTINGS",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.READ_MEDIA_IMAGES",
    "android.permission.READ_EXTERNAL_STORAGE",
    "android.permission.VIBRATE",
]

# pubspec 里的 buildNumber（`version: x.y.z+N`）
BUILD_NUMBER = 3
VERSION_NAME = "1.1.2"

# `--split-per-abi` 会按 ABI 叠加 versionCode 偏移（实测 2026-09-22）：
#   armeabi-v7a +1000, arm64-v8a +2000, x86_64 +4000
ABI_VC_OFFSET = {
    "armeabi-v7a": 1000,
    "arm64-v8a": 2000,
    "x86_64": 4000,
}


def _read_string_pool(buf, off):
    """读取 AXML StringPool chunk，返回 (strings, next_offset)。

    注意：StringPool 的 `stringsStart` 是相对 **chunk 起点** 的偏移，
    不是相对 header 结束处。UTF-8 与 UTF-16 的 length 前缀都是
    2 字节（高字节决定是否需要再读一个额外的 2 字节扩展）。
    """
    ctype, _hs, csize = struct.unpack_from("<HHI", buf, off)
    if ctype != 0x0001:
        return [], off
    count, _sc, flags, sstart, _st = struct.unpack_from("<IIIII", buf, off + 8)
    utf8 = bool(flags & (1 << 8))
    offs = struct.unpack_from("<%dI" % count, buf, off + 28)
    base = off + sstart
    out = []
    for o in offs:
        p = base + o
        if utf8:
            # UTF-8: u8 字符数 + u8 字节数，最高位为扩展标志
            n1 = buf[p]
            p += 2 if n1 & 0x80 else 1
            n2 = buf[p]
            p += 2 if n2 & 0x80 else 1
            out.append(buf[p:p + n2].decode("utf-8", "replace"))
        else:
            # UTF-16: u16 字符数，最高位为扩展标志
            n1 = struct.unpack_from("<H", buf, p)[0]
            p += 4 if n1 & 0x8000 else 2
            out.append(buf[p:p + n1 * 2].decode("utf-16-le", "replace"))
    return out, off + csize


def parse_axml(buf):
    """遍历 AXML，返回 dict：versions / package / permissions / label。"""
    strings, off = _read_string_pool(buf, 8)
    res = {
        "versionCode": None,
        "versionName": None,
        "package": None,
        "permissions": [],
        "sdkMin": None,
        "sdkTarget": None,
    }
    cur_tag = None
    while off < len(buf) - 8:
        try:
            ctype, _hs, csize = struct.unpack_from("<HHI", buf, off)
        except struct.error:
            break
        if csize == 0:
            break
        if ctype == 0x0102:  # START_ELEMENT
            # 布局（实测）：chunk 头 8 + lineNumber 4 + comment 4 = 0x10，
            # ns 4 -> 0x10，name 4 -> 0x14，
            # attributeStart(u16) 0x18 / attributeSize(u16) 0x1A
            # / attributeCount(u16) 0x1C，属性表起点 = 0x24。
            name_idx = struct.unpack_from("<I", buf, off + 0x14)[0]
            cur_tag = strings[name_idx] if name_idx < len(strings) else ""
            n = struct.unpack_from("<H", buf, off + 0x1C)[0]
            for k in range(n):
                a = off + 0x24 + k * 20
                if a + 20 > len(buf):
                    break
                # 属性项固定 20 字节，布局：
                #   +0  ns(u32)   +4  name(u32)  +8  rawValue(u32)
                #   +12 size(u16) +14 res0(u8)   +15 dataType(u8)
                #   +16 data(u32, 按 dataType 解释)
                # 注意：不要用 "<IIIIHB" 一次性解，那样 dataType 会落在
                # +18（少了 1 字节对齐），值永远是错的。
                _ns, ni, raw = struct.unpack_from("<III", buf, a)
                dt = buf[a + 15]
                data = struct.unpack_from("<I", buf, a + 16)[0]
                nm = strings[ni] if ni < len(strings) else ""

                # 取值规则（实测 aapt 产出）：
                # - 字符串属性（versionName/package/name）：
                #     rawValue = 字符串池索引；dataType=0x03，data 同值。
                # - 整型属性（versionCode/minSdkVersion/...）：
                #     rawValue = 0xFFFFFFFF；dataType=0x10，真实值在 data。
                # 所以必须先按 dataType 分流，不能一律优先 rawValue。
                if dt == 0x10:
                    val = data
                elif raw != 0xFFFFFFFF and raw < len(strings):
                    val = strings[raw]
                elif dt == 0x03 and data < len(strings):
                    val = strings[data]
                else:
                    val = None

                if nm == "versionCode" and val is not None:
                    try:
                        res["versionCode"] = int(str(val).strip())
                    except ValueError:
                        res["versionCode"] = val
                elif nm == "versionName" and val is not None:
                    res["versionName"] = str(val)
                elif nm == "package" and val is not None:
                    res["package"] = str(val)
                elif nm == "minSdkVersion" and val is not None:
                    try:
                        res["sdkMin"] = int(str(val).strip())
                    except ValueError:
                        pass
                elif nm == "targetSdkVersion" and val is not None:
                    try:
                        res["sdkTarget"] = int(str(val).strip())
                    except ValueError:
                        pass
                elif nm == "name" and val is not None:
                    sv = str(val)
                    if cur_tag == "uses-permission" and sv.startswith(
                        "android.permission"
                    ):
                        res["permissions"].append(sv)
        off += csize
    return res


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for blk in iter(lambda: f.read(1 << 20), b""):
            h.update(blk)
    return h.hexdigest()


def verify(path=DEFAULT):
    if not os.path.exists(path):
        print("!! 文件不存在: %s" % path)
        return 1
    size = os.path.getsize(path)
    print("=" * 76)
    print("APK 校验: %s" % os.path.basename(path))
    print("=" * 76)
    print("路径   : %s" % path)
    print("体积   : %.2f MB (%d bytes)" % (size / 1048576.0, size))
    print("sha256 : %s" % sha256(path))

    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        buf = z.read("AndroidManifest.xml")
        sigs_v1 = [n for n in names if n.startswith("META-INF/") and
                   n.upper().endswith((".RSA", ".DSA", ".EC", ".SF"))]
        model_json = [n for n in names if n.endswith("models/manifest.json")]

    # v2/v3 签名块在 ZIP 结构里（magic "APK Sig Block 42"），不在 META-INF。
    with open(path, "rb") as f:
        raw = f.read()
    has_v2v3 = b"APK Sig Block 42" in raw

    info = parse_axml(buf)

    # 由文件名推断 ABI，得出该 ABI 的期望 versionCode
    base = os.path.basename(path)
    abi = next((a for a in ABI_VC_OFFSET if a in base), None)
    exp_vc = (ABI_VC_OFFSET[abi] + BUILD_NUMBER) if abi else BUILD_NUMBER
    exp_vn = VERSION_NAME

    print()
    print("--- 版本 ---")
    vc_ok = info["versionCode"] == exp_vc
    vn_ok = info["versionName"] == exp_vn
    print("versionCode: %s  %s" % (
        info["versionCode"],
        "OK (ABI %s 偏移 +%d)" % (abi, ABI_VC_OFFSET[abi])
        if vc_ok and abi
        else ("OK" if vc_ok else "MISMATCH(exp %s)" % exp_vc),
    ))
    print("versionName: %s  %s" % (info["versionName"], "OK" if vn_ok else "MISMATCH(exp %s)" % exp_vn))
    print("package    : %s" % info["package"])
    print("minSdk     : %s / targetSdk: %s" % (info["sdkMin"], info["sdkTarget"]))

    print()
    print("--- 权限 ---")
    perms = info["permissions"]
    allperm = [p for p in perms if p.startswith("android.permission")]
    leak = [p for p in allperm if p not in EXPECTED_PERMS]
    missing = [p for p in EXPECTED_PERMS if p not in allperm]
    for p in EXPECTED_PERMS:
        print("  %s  %s" % ("OK  " if p in allperm else "MISS", p))
    if leak:
        print("  !! 超出白名单权限（隐私红线违规）:")
        for p in leak:
            print("     - %s" % p)
    if missing:
        print("  !! 缺失必需权限:")
        for p in missing:
            print("     - %s" % p)
    print("  合计声明权限: %d 项" % len(allperm))

    print()
    print("--- 签名 ---")
    if has_v2v3:
        print("  OK  APK Signature Scheme v2/v3（APK Sig Block 42）")
    if sigs_v1:
        for s in sorted(sigs_v1):
            print("  OK  v1: %s" % s)
    if not has_v2v3 and not sigs_v1:
        print("  !! 未找到任何签名（release 包必须有）")
    sig_ok = has_v2v3 or bool(sigs_v1)

    print()
    print("--- 模型资产 ---")
    print("  models/manifest.json : %s" % ("OK" if model_json else "MISS"))

    ok = vc_ok and vn_ok and not leak and not missing and sig_ok
    print()
    print("=" * 76)
    print("结论: %s" % ("PASS" if ok else "FAIL"))
    print("=" * 76)
    return 0 if ok else 2


def verify_all():
    """批量校验 app/outputs/flutter-apk 下全部 ABI 分包。"""
    apk_dir = os.path.join(ROOT, "build/app/outputs/flutter-apk")
    files = sorted(
        os.path.join(apk_dir, f)
        for f in os.listdir(apk_dir)
        if f.endswith("-release.apk")
    )
    if not files:
        print("!! 未找到任何 release APK（先跑 tool/build_aab.py --apk）")
        return 1
    rc = 0
    for f in files:
        rc |= verify(f)
        print()
    print("=" * 76)
    print("批量校验: %d 个包，%s" % (len(files), "全部 PASS" if rc == 0 else "存在 FAIL"))
    print("=" * 76)
    return rc


if __name__ == "__main__":
    if "--all" in sys.argv:
        sys.exit(verify_all())
    p = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    sys.exit(verify(p))
