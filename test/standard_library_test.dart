import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart'
    show AssetBundle, ByteData, CachingAssetBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:styleme/core/standard_library.dart';

/// 从项目内 `assets/standard_library/` 读取资源的 [AssetBundle]，
/// 用于单测环境（替代 rootBundle 避免对 build 产物的依赖）。
class _DevAssetBundle extends CachingAssetBundle {
  final String rootDir;
  _DevAssetBundle(this.rootDir);

  @override
  Future<ByteData> load(String key) async {
    // key 形如 'assets/standard_library/model_template.png'。
    final String name = p.basename(key);
    final File f = File(p.join(rootDir, name));
    if (!await f.exists()) {
      throw FlutterError('Asset not found in test dev bundle: $key');
    }
    final Uint8List bytes = await f.readAsBytes();
    return ByteData.view(bytes.buffer, bytes.offsetInBytes, bytes.length);
  }
}

/// 标准图册（StandardLibrary）单元测试：复制到临时目录 + 查询 API。
///
/// 资源来自 `assets/standard_library/`（pubspec 已声明）。测试环境注入
/// 自定义 AssetBundle 从项目根直接读文件，绕开 rootBundle 对 build 产物的依赖。
void main() {
  late Directory tempRoot;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 自定义 AssetBundle：直接读项目根 assets/standard_library/。
    final String projectRoot = Directory.current.path;
    StandardLibrary.assetBundleOverride = _DevAssetBundle(
      p.join(projectRoot, 'assets', 'standard_library'),
    );
  });

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('styleme_stdlib_');
    StandardLibrary.baseDirOverride = () async => tempRoot;
  });

  tearDown(() async {
    StandardLibrary.baseDirOverride = null;
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
  });

  test('ensureCopied 复制 9 个预置资源到沙盒（幂等）', () async {
    final int n1 = await StandardLibrary.instance.ensureCopied();
    expect(n1, 9, reason: '首次应复制全部 9 个资源');
    final int n2 = await StandardLibrary.instance.ensureCopied();
    expect(n2, 0, reason: '已存在则跳过（幂等）');
    for (final String name in StandardLibrary.bundledFiles) {
      final File f = File(p.join(tempRoot.path, 'standard_library', name));
      expect(await f.exists(), isTrue, reason: '缺少资源 $name');
      expect(await f.length(), greaterThan(0), reason: '资源 $name 为空');
    }
  });

  test('modelTemplatePath / itemReferencePath / outfitDemoPaths 查询 API', () async {
    await StandardLibrary.instance.ensureCopied();

    final String? model = await StandardLibrary.instance.modelTemplatePath();
    expect(model, isNotNull);
    expect(p.basename(model!), 'model_template.png');

    final String? top = await StandardLibrary.instance.itemReferencePath('top');
    expect(top, isNotNull);
    expect(p.basename(top!), 'item_top.png');

    expect(
      await StandardLibrary.instance.itemReferencePath('not_a_category'),
      isNull,
    );

    final List<String> demos = await StandardLibrary.instance.outfitDemoPaths();
    expect(demos, hasLength(3));
    expect(
      demos.map(p.basename).toList(),
      <String>['outfit_demo_1.png', 'outfit_demo_2.png', 'outfit_demo_3.png'],
    );
  });

  test('bundle 路径常量：直接用于 Image.asset（无需等待复制）', () {
    expect(StandardLibrary.modelTemplateBundlePath,
        'assets/standard_library/model_template.png');
    expect(StandardLibrary.itemReferenceBundlePath('shoes'),
        'assets/standard_library/item_shoes.png');
    expect(StandardLibrary.instance.outfitDemoBundlePath(2),
        'assets/standard_library/outfit_demo_2.png');
  });

  test('bundledFiles 资源清单完整（9 个：1 模特 + 5 单品 + 3 搭配）', () {
    final List<String> all = StandardLibrary.bundledFiles;
    expect(all, hasLength(9));
    expect(all, contains('model_template.png'));
    for (final String cat in <String>['top', 'bottom', 'outer', 'shoes', 'accessory']) {
      expect(all, contains('item_$cat.png'),
          reason: '缺少 $cat 参考图');
    }
    for (int i = 1; i <= 3; i++) {
      expect(all, contains('outfit_demo_$i.png'),
          reason: '缺少示例搭配 $i');
    }
  });
}
