import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle, AssetBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 标准图册（**首次启动从 app bundle 复制到沙盒**）。
///
/// 预置资源位于 `assets/standard_library/`：
/// - 模特模板（合成图叠加层）
/// - 5 类标准单品参考图（top / bottom / outer / shoes / accessory）
/// - 3 张示例搭配图（冷启动衣橱空态展示）
///
/// **隐私**：所有资源随 App 安装包发布，仅本地使用，不发起任何网络请求。
/// **复制语义**：首次启动（或资源缺失时）将 bundle 资源复制到沙盒
/// `standard_library/` 目录；已存在且非空则跳过。复制是幂等的，单元测试
/// 可通过 [baseDirOverride] 注入临时目录。
class StandardLibrary {
  StandardLibrary._();

  static final StandardLibrary instance = StandardLibrary._();

  /// Bundle 侧资源根路径（直接用于 [Image.asset]）。
  static const String kBundlePrefix = 'assets/standard_library/';

  /// 沙盒目录覆盖（单元测试注入临时目录）；null 时使用 [getApplicationDocumentsDirectory]。
  static Future<Directory> Function()? baseDirOverride;

  /// AssetBundle 覆盖（单元测试注入自定义 Bundle，避免依赖 rootBundle 加载）；
  /// null 时使用 [rootBundle]（生产环境）。
  static AssetBundle? assetBundleOverride;

  /// 标准图册资源清单（与 tool/generate_standard_assets.dart 同步）。
  /// 每项为 (bundle 相对路径, 沙盒文件名)。
  static final List<String> _bundledFiles = <String>[
    'model_template.png',
    'item_top.png',
    'item_bottom.png',
    'item_outer.png',
    'item_shoes.png',
    'item_accessory.png',
    'outfit_demo_1.png',
    'outfit_demo_2.png',
    'outfit_demo_3.png',
  ];

  /// 沙盒目录（不存在则创建）。公开供 [ensureCopied] 与查询使用。
  Future<Directory> libraryDirectory() async {
    final Directory base =
        baseDirOverride != null ? await baseDirOverride!() : await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, 'standard_library'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 首次启动复制：遍历 [bundledFiles] 从 AssetBundle 读取并落盘到沙盒。
  ///
  /// 已存在且非空则跳过（幂等），便于重复调用与热启动。
  /// 复制完成返回成功数量；任何资源缺失也不抛异常（静默跳过），由
  /// 上层通过查询方法判断资源可用性。
  Future<int> ensureCopied() async {
    final Directory dir = await libraryDirectory();
    final AssetBundle bundle = assetBundleOverride ?? rootBundle;
    int written = 0;
    for (final String name in _bundledFiles) {
      final File out = File(p.join(dir.path, name));
      if (await out.exists() && (await out.length()) > 0) continue;
      try {
        final ByteData data = await bundle.load(kBundlePrefix + name);
        await out.writeAsBytes(data.buffer.asUint8List());
        written++;
      } catch (_) {
        // 单个资源缺失不影响整体（静默；上层通过查询兜底）。
      }
    }
    return written;
  }

  /// 模特模板的沙盒路径（首次启动复制后可用）；未复制返回 null。
  Future<String?> modelTemplatePath() async {
    final File f = File(p.join((await libraryDirectory()).path, 'model_template.png'));
    if (await f.exists() && (await f.length()) > 0) return f.path;
    return null;
  }

  /// 某品类标准参考图的沙盒路径。
  Future<String?> itemReferencePath(String category) async {
    final File f =
        File(p.join((await libraryDirectory()).path, 'item_$category.png'));
    if (await f.exists() && (await f.length()) > 0) return f.path;
    return null;
  }

  /// 全部示例搭配图的沙盒路径（按索引 1..N 顺序）。
  Future<List<String>> outfitDemoPaths() async {
    final Directory dir = await libraryDirectory();
    final List<String> out = <String>[];
    for (int i = 1; i <= 99; i++) {
      final File f = File(p.join(dir.path, 'outfit_demo_$i.png'));
      if (await f.exists() && (await f.length()) > 0) {
        out.add(f.path);
      } else {
        break;
      }
    }
    return out;
  }

  /// 示例搭配图的 bundle 资源路径（[Image.asset] 直接可用）。
  ///
  /// 在复制到沙盒前即可使用，UI 展示无需等待 [ensureCopied]。
  String outfitDemoBundlePath(int index) => '$kBundlePrefix' 'outfit_demo_$index.png';

  /// 模特模板的 bundle 资源路径（[Image.asset] 直接可用）。
  static String get modelTemplateBundlePath => '$kBundlePrefix' 'model_template.png';

  /// 某品类参考图的 bundle 资源路径。
  static String itemReferenceBundlePath(String category) =>
      '$kBundlePrefix' 'item_$category.png';

  /// 预置资源清单（仅用于测试 / 调试输出）。
  static List<String> get bundledFiles => List<String>.unmodifiable(_bundledFiles);
}
