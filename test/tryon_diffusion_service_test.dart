import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:styleme/services/tryon_diffusion_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tryon_export_test');
    TryOnDiffusionService.instance.outDirOverride = () => tmp;
  });
  tearDown(() {
    TryOnDiffusionService.instance.outDirOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('诚实契约', () {
    test('扩散运行时未接入：kDiffusionRunSupported 为 false', () {
      expect(TryOnDiffusionService.kDiffusionRunSupported, isFalse);
    });

    test('测试环境无扩散模型：hasDiffusionModel 优雅返回 false（不抛异常）',
        () async {
      expect(await TryOnDiffusionService.instance.hasDiffusionModel(), isFalse);
    });
  });

  group('generateTryOnImage 程序化合成兜底', () {
    test('生成合法 PNG 并落盘 tryon/ 目录，note 说明回退原因', () async {
      final TryOnImageResult result =
          (await TestWidgetsFlutterBinding.instance.runAsync(
        () => TryOnDiffusionService.instance.generateTryOnImage(),
      ))!;

      expect(result.usedDiffusionModel, isFalse);
      expect(result.note, contains('程序化合成'));

      final File file = File(result.imagePath);
      expect(file.existsSync(), isTrue);
      final List<int> bytes = file.readAsBytesSync();
      expect(bytes.length, greaterThan(100));
      // PNG 魔数：89 50 4E 47 0D 0A 1A 0A。
      expect(bytes.sublist(0, 8),
          equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]));

      final String name = p.basename(result.imagePath);
      expect(name, startsWith('tryon_'));
      expect(name, endsWith('.png'));
      expect(p.basename(p.dirname(result.imagePath)), 'tryon');
    });

    test('多次生成产出独立文件（时间戳命名不互相覆盖）', () async {
      final TryOnImageResult first =
          (await TestWidgetsFlutterBinding.instance.runAsync(
        () => TryOnDiffusionService.instance.generateTryOnImage(),
      ))!;
      final TryOnImageResult second =
          (await TestWidgetsFlutterBinding.instance.runAsync(
        () => TryOnDiffusionService.instance.generateTryOnImage(),
      ))!;
      expect(first.imagePath, isNot(equals(second.imagePath)));
      expect(File(first.imagePath).existsSync(), isTrue);
      expect(File(second.imagePath).existsSync(), isTrue);
    });
  });
}
