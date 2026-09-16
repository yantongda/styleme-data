#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 NOTICE.md：解析 pubspec.lock，输出全部依赖的开源许可证清单。

用法：python tool/gen_notice.py > NOTICE.md
说明：许可证归属来自维护者/项目约定；个别包标注「需核实」，上架前请对照
      pub 缓存中对应包的 LICENSE 文件逐一确认（见 NOTICE.md 顶部指引）。
"""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCK = ROOT / "pubspec.lock"

# 直接依赖（pubspec.yaml dependencies + dev_dependencies 顶层键）
def direct_deps():
    text = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^dependencies:\n(.*?)\n\ndev_dependencies:", text, re.S | re.M)
    m2 = re.search(r"^dev_dependencies:\n(.*?)\n\nflutter:", text, re.S | re.M)
    out = set()
    for block in (m.group(1) if m else "", m2.group(1) if m2 else ""):
        for line in block.splitlines():
            mm = re.match(r"^  ([a-zA-Z0-9_]+):", line)
            if mm:
                out.add(mm.group(1))
    return out

# 许可证映射（维护者/项目约定；标注「需核实」的包请上架前对照 LICENSE 文件确认）
LICENSE = {
    # Flutter / Dart 官方团队（BSD-3-Clause）
    "flutter": "BSD-3-Clause", "flutter_localizations": "BSD-3-Clause",
    "flutter_test": "BSD-3-Clause", "flutter_web_plugins": "BSD-3-Clause",
    "sky_engine": "BSD-3-Clause", "flutter_lints": "BSD-3-Clause",
    "lints": "BSD-3-Clause", "meta": "BSD-3-Clause", "collection": "BSD-3-Clause",
    "async": "BSD-3-Clause", "boolean_selector": "BSD-3-Clause",
    "characters": "BSD-3-Clause", "clock": "BSD-3-Clause",
    "fake_async": "BSD-3-Clause", "matcher": "BSD-3-Clause",
    "path": "BSD-3-Clause", "source_span": "BSD-3-Clause",
    "stack_trace": "BSD-3-Clause", "stream_channel": "BSD-3-Clause",
    "string_scanner": "BSD-3-Clause", "term_glyph": "BSD-3-Clause",
    "test_api": "BSD-3-Clause", "vector_math": "BSD-3-Clause",
    "typed_data": "BSD-3-Clause", "ffi": "BSD-3-Clause",
    "crypto": "BSD-3-Clause", "mime": "BSD-3-Clause", "args": "BSD-3-Clause",
    "logging": "BSD-3-Clause", "vm_service": "BSD-3-Clause",
    "win32": "BSD-3-Clause", "fixnum": "BSD-3-Clause",
    "material_color_utilities": "MIT",
    "leak_tracker": "BSD-3-Clause", "leak_tracker_testing": "BSD-3-Clause",
    "leak_tracker_flutter_testing": "BSD-3-Clause",
    "ffi_leak_tracker": "BSD-3-Clause",
    "code_assets": "BSD-3-Clause", "jni": "BSD-3-Clause",
    "jni_flutter": "BSD-3-Clause",
    "jni_util": "BSD-3-Clause", "objective_c": "BSD-3-Clause",
    "record_use": "BSD-3-Clause", "posix": "BSD-3-Clause",
    "plugin_platform_interface": "BSD-3-Clause",
    "platform": "BSD-3-Clause", "xdg_directories": "BSD-3-Clause",
    "web": "BSD-3-Clause", "package_config": "BSD-3-Clause",
    "pub_semver": "BSD-3-Clause", "yaml": "MIT", "xml": "MIT",
    "petitparser": "MIT",
    # Flutter 官方插件（BSD-3-Clause）
    "go_router": "BSD-3-Clause",
    "path_provider": "BSD-3-Clause", "path_provider_android": "BSD-3-Clause",
    "path_provider_foundation": "BSD-3-Clause", "path_provider_linux": "BSD-3-Clause",
    "path_provider_platform_interface": "BSD-3-Clause", "path_provider_windows": "BSD-3-Clause",
    "shared_preferences": "BSD-3-Clause", "shared_preferences_android": "BSD-3-Clause",
    "shared_preferences_foundation": "BSD-3-Clause", "shared_preferences_linux": "BSD-3-Clause",
    "shared_preferences_platform_interface": "BSD-3-Clause", "shared_preferences_web": "BSD-3-Clause",
    "shared_preferences_windows": "BSD-3-Clause",
    "image_picker": "BSD-3-Clause", "image_picker_android": "BSD-3-Clause",
    "image_picker_for_web": "BSD-3-Clause", "image_picker_ios": "BSD-3-Clause",
    "image_picker_linux": "BSD-3-Clause", "image_picker_macos": "BSD-3-Clause",
    "image_picker_platform_interface": "BSD-3-Clause", "image_picker_windows": "BSD-3-Clause",
    "file_selector_linux": "BSD-3-Clause", "file_selector_macos": "BSD-3-Clause",
    "file_selector_platform_interface": "BSD-3-Clause", "file_selector_windows": "BSD-3-Clause",
    "flutter_plugin_android_lifecycle": "BSD-3-Clause",
    "flutter_secure_storage": "BSD-3-Clause", "flutter_secure_storage_darwin": "BSD-3-Clause",
    "flutter_secure_storage_linux": "BSD-3-Clause", "flutter_secure_storage_platform_interface": "BSD-3-Clause",
    "flutter_secure_storage_web": "BSD-3-Clause", "flutter_secure_storage_windows": "BSD-3-Clause",
    "sqflite": "MIT", "sqflite_android": "MIT", "sqflite_common": "MIT",
    "sqflite_darwin": "MIT", "sqflite_platform_interface": "MIT",
    "sqflite_common_ffi": "MIT", "sqflite_sqlcipher": "MIT",
    "sqlite3": "MIT",
    # 社区包
    "flutter_riverpod": "MIT", "riverpod": "MIT", "hooks": "MIT",
    "state_notifier": "MIT",
    "image": "MIT",
    "uuid": "MIT",
    "intl": "BSD-3-Clause",
    "permission_handler": "MIT", "permission_handler_android": "MIT",
    "permission_handler_apple": "MIT", "permission_handler_html": "MIT",
    "permission_handler_platform_interface": "MIT", "permission_handler_windows": "MIT",
    "speech_to_text": "BSD-3-Clause", "speech_to_text_platform_interface": "BSD-3-Clause",
    "speech_to_text_windows": "BSD-3-Clause",
    "flutter_tts": "MIT",
    "flutter_local_notifications": "BSD-3-Clause",
    "flutter_local_notifications_linux": "BSD-3-Clause",
    "flutter_local_notifications_platform_interface": "BSD-3-Clause",
    "timezone": "Apache-2.0",
    "llama_cpp_dart": "MIT",
    "http": "BSD-3-Clause", "http_parser": "BSD-3-Clause",
    "archive": "MIT",
    "dbus": "BSD-3-Clause",
    "cross_file": "BSD-3-Clause",
    "js": "BSD-3-Clause",
    "synchronized": "MIT",
    "typed_isolate": "MIT",
    "process": "BSD-3-Clause",
    "file": "BSD-3-Clause",
    "json_annotation": "BSD-3-Clause",
}

def main():
    text = LOCK.read_text(encoding="utf-8")
    pkgs = {}
    cur = None
    for line in text.splitlines():
        m = re.match(r"^  ([a-zA-Z0-9_]+):$", line)
        if m:
            cur = m.group(1)
            pkgs.setdefault(cur, "")
            continue
        if cur:
            vm = re.match(r'^    version: "([^"]+)"', line)
            if vm:
                pkgs[cur] = vm.group(1)
    direct = direct_deps()
    lines = [
        "# StyleMe 第三方开源组件声明（NOTICE）",
        "",
        "本应用使用以下开源软件。感谢所有开源作者的贡献。各库的完整许可证文本见本机",
        "pub 缓存：`%LOCALAPPDATA%\\Pub\\Cache\\hosted\\pub.flutter-io.cn\\<包名>-<版本>\\LICENSE`",
        "（或 `flutter pub cache` 对应目录）。",
        "",
        "> 上架前核查提示：表中标注「需核实」的包，请对照 pub 缓存中的 LICENSE 文件",
        "> 确认许可证类型后更新本表。其余许可证类型来自各包发布信息/项目约定。",
        "",
        f"共 {len(pkgs)} 个包（直接依赖 {len(direct)} 个，传递依赖 {len(pkgs) - len(direct)} 个）。",
        "",
        "## 直接依赖",
        "",
        "| 包名 | 版本 | 许可证 | 用途 |",
        "| --- | --- | --- | --- |",
    ]
    for p in sorted(direct):
        v = pkgs.get(p, "?")
        lic = LICENSE.get(p, "需核实")
        lines.append(f"| {p} | {v} | {lic} | 见 pubspec.yaml 注释 |")
    lines += ["", "## 传递依赖（完整清单）", "",
              "| 包名 | 版本 | 许可证 |", "| --- | --- | --- |"]
    for p in sorted(pkgs):
        if p in direct:
            continue
        v = pkgs[p]
        lic = LICENSE.get(p, "需核实")
        lines.append(f"| {p} | {v} | {lic} |")
    print("\n".join(lines))

if __name__ == "__main__":
    main()
