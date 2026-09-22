"""读取 AAB / APK 内的 versionCode 与 versionName。

为什么需要：
- AAB 的 `base/manifest/AndroidManifest.xml` 是 **protobuf 编码**（不是文本 XML，
  也不是传统 AXML）。
- APK 的是 **AXML（二进制 XML）**。
- 本机 `aapt`/`aapt2`/`bundletool` 不可用，`wmic`/`reg`/`schtasks` 被安全策略禁用，
  所以自己解析。

AAB protobuf 的实际编码（实测）：
  manifest.pb 是 aapt 的 XmlNode 序列，属性形如
    <name bytes> 0x1a <len> <rawValue bytes>
  其中 `0x1a` = field 3 (rawValue)。
  例如 `versionCode` 后紧跟 `1a 01 33` → rawValue = b'3' → versionCode = 3。

用法：
    python tool/read_aab_version.py [path.aab|path.apk]
"""

import re
import struct
import sys
import zipfile

DEFAULT = r"D:\StyleMe\build\app\outputs\bundle\release\app-release.aab"


def _pb_attr(buf, attr_name):
    """从 protobuf manifest 里取属性 rawValue。找不到返回 None。

    布局：<name> 0x1a <len> <value>。<name> 是 UTF-8 明文（protobuf string field）。
    """
    key = attr_name.encode()
    i = buf.find(key)
    if i < 0:
        return None
    after = buf[i + len(key):]
    if not after or after[0] != 0x1A:
        return None
    ln = after[1]
    return after[2:2 + ln]


def _axml_versions(buf):
    """解析传统 AXML（APK 用）。返回 (versionCode, versionName)。

    StartElement 的属性表每项 20 字节：ns(4) name(4) rawValue(4)
    typedValueSize(2) res0(1) dataType(1) data(4)。
    """
    # StringPool 在 offset 8
    def read_pool(off):
        ctype, hsize, csize = struct.unpack_from("<HHI", buf, off)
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
                n = buf[p]
                p += 2 if n & 0x80 else 1
                m = buf[p]
                p += 2 if m & 0x80 else 1
                out.append(buf[p:p + m].decode("utf-8", "replace"))
            else:
                n = struct.unpack_from("<H", buf, p)[0]
                p += 4 if n & 0x8000 else 2
                out.append(buf[p:p + n * 2].decode("utf-16-le", "replace"))
        return out, off + csize

    strings, off = read_pool(8)
    vc = vn = None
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
            n = struct.unpack_from("<H", buf, off + 0x1C)[0]
            for k in range(n):
                a = off + 0x24 + k * 20
                if a + 20 > len(buf):
                    break
                # 属性项固定 20 字节：
                #   +0 ns(u32) +4 name(u32) +8 rawValue(u32)
                #   +12 size(u16) +14 res0(u8) +15 dataType(u8) +16 data(u32)
                # 用 "<IIIIHB" 会因缺 1 字节对齐导致 dataType 读错，
                # 必须按显式偏移取。
                _ns, ni, raw = struct.unpack_from("<III", buf, a)
                dt = buf[a + 15]
                data = struct.unpack_from("<I", buf, a + 16)[0]
                nm = strings[ni] if ni < len(strings) else ""
                if nm == "versionCode":
                    # 整型：dataType=0x10，值在 data
                    if dt == 0x10:
                        vc = data
                    elif raw != 0xFFFFFFFF and raw < len(strings):
                        try:
                            vc = int(strings[raw].strip())
                        except ValueError:
                            vc = None
                elif nm == "versionName":
                    # 字符串：rawValue 是字符串池索引
                    if raw != 0xFFFFFFFF and raw < len(strings):
                        vn = strings[raw]
                    elif dt == 0x03 and data < len(strings):
                        vn = strings[data]
        off += csize
    return vc, vn


def read(path=DEFAULT):
    with zipfile.ZipFile(path) as z:
        names = z.namelist()
        # AAB: base/manifest/AndroidManifest.xml ; APK: 顶层同名
        target = None
        for cand in ("base/manifest/AndroidManifest.xml", "AndroidManifest.xml"):
            if cand in names:
                target = cand
                break
        if target is None:
            target = next((n for n in names if n.endswith("AndroidManifest.xml")), None)
        if target is None:
            return None, None
        buf = z.read(target)

    vc, vn = _axml_versions(buf) if buf[:4] == b"\x03\x00\x08\x00" else (None, None)
    if vc is None:
        rv_c = _pb_attr(buf, "versionCode")
        rv_n = _pb_attr(buf, "versionName")
        if rv_c:
            try:
                vc = int(rv_c.decode().strip())
            except ValueError:
                vc = rv_c.decode()
        if rv_n:
            vn = rv_n.decode()
        pkg = _pb_attr(buf, "package")
        return vc, vn, (pkg.decode() if pkg else None), target
    return vc, vn, None, target


if __name__ == "__main__":
    p = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    r = read(p)
    vc, vn = r[0], r[1]
    pkg = r[2] if len(r) > 2 else None
    print("file       : %s" % p)
    print("versionCode: %s" % vc)
    print("versionName: %s" % vn)
    if pkg:
        print("package    : %s" % pkg)
    if vc is None:
        sys.exit(2)
