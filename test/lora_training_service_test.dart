import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/personalization_model.dart';
import 'package:styleme/core/personalization_service.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/lora_training_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tmp = Directory.systemTemp.createTempSync('lora_test');
    Future<Directory> dir() async => tmp;
    LoraTrainingService.baseDirOverride = dir;
    PersonalizationService.baseDirOverride = dir;
  });
  tearDown(() {
    LoraTrainingService.baseDirOverride = null;
    PersonalizationService.baseDirOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('sampleToChatJsonl（特征逆向描述）', () {
    test('one-hot 逆映射为中文描述 + 场合推断 + 采纳文案', () {
      final List<double> f = List<double>.filled(48, 0);
      f[kCategoryOrder.indexOf('top')] = 1;
      final int colorIdx =
          kColorMap.keys.toList().indexOf(kColorMap.keys.first);
      f[5 + colorIdx] = 1;
      f[25 + 3] = 1; // 冬季
      f[30 + 0] = 1; // 修身
      f[34 + 1] = 1; // 条纹
      f[44] = 1; // 运动场合

      final String? line = LoraTrainingService.sampleToChatJsonl(
        PersonalizationSample(features: f, label: 1),
      );
      expect(line, isNotNull);
      final Object? decoded = jsonDecode(line!);
      expect(decoded, isA<Map<String, Object?>>());
      final List<Object?> messages =
          (decoded! as Map<String, Object?>)['messages'] as List<Object?>;
      expect(messages, hasLength(3));
      expect((messages[0] as Map<String, Object?>)['role'], 'system');
      final String user =
          (messages[1] as Map<String, Object?>)['content'] as String;
      expect(user, contains('运动'));
      expect(user, contains('上衣'));
      final String assistant =
          (messages[2] as Map<String, Object?>)['content'] as String;
      expect(assistant, contains('采纳'));
    });

    test('label=0 → 拒绝文案', () {
      final List<double> f = List<double>.filled(48, 0);
      f[kCategoryOrder.indexOf('top')] = 1;
      final String? line = LoraTrainingService.sampleToChatJsonl(
        PersonalizationSample(features: f, label: 0),
      );
      expect(line, isNotNull);
      expect(line!, contains('不喜欢'));
    });

    test('全零特征（无语义）返回 null', () {
      expect(
        LoraTrainingService.sampleToChatJsonl(
          PersonalizationSample(
            features: List<double>.filled(48, 0),
            label: 1,
          ),
        ),
        isNull,
      );
    });

    test('特征维度不足返回 null（容错）', () {
      expect(
        LoraTrainingService.sampleToChatJsonl(
          const PersonalizationSample(features: <double>[1, 0, 0], label: 1),
        ),
        isNull,
      );
    });
  });

  group('exportTrainingJsonl', () {
    test('无样本 → (空串, 0) 且不写文件；录入样本后再导出按行落盘', () async {
      await PersonalizationService.instance.init();

      // 1) 空样本：不导出。
      var (String path, int count) =
          await LoraTrainingService.instance.exportTrainingJsonl();
      expect(count, 0);
      expect(path, isEmpty);

      // 2) 录入两条样本（一条有效特征 + 一条全零跳过）。
      final WardrobeItem item = WardrobeItem.create(
        name: '测试上衣',
        category: 'top',
        color: kColorMap.keys.first,
      );
      await PersonalizationService.instance.recordAccept(
        <WardrobeItem>[item],
        '通勤',
      );
      // 直接经导出服务消费 samples（全零样本会被 sampleToChatJsonl 跳过）。
      (path, count) = await LoraTrainingService.instance.exportTrainingJsonl();
      expect(count, greaterThanOrEqualTo(1));
      expect(path, endsWith('training_export.jsonl'));

      final List<String> lines = File(path)
          .readAsLinesSync()
          .where((String l) => l.trim().isNotEmpty)
          .toList();
      expect(lines, hasLength(count));
      for (final String l in lines) {
        final Object? row = jsonDecode(l);
        expect(row, isA<Map<String, Object?>>());
        expect(
          ((row! as Map<String, Object?>)['messages'] as List<Object?>),
          hasLength(3),
        );
      }
    });
  });

  group('LoRA 适配器导入 / 清除', () {
    test('导入 .gguf → 登记路径且文件存在；clear 后为 null', () async {
      final File fake = File('${tmp.path}/fake.gguf');
      fake.writeAsBytesSync(<int>[1, 2, 3, 4]);
      final String dest =
          await LoraTrainingService.instance.importLoraAdapter(fake.path);
      expect(dest, endsWith('adapter.gguf'));
      expect(File(dest).existsSync(), isTrue);
      expect(await LoraTrainingService.instance.loraAdapterPath(), dest);

      await LoraTrainingService.instance.clearLoraAdapter();
      expect(await LoraTrainingService.instance.loraAdapterPath(), isNull);
      expect(File(dest).existsSync(), isFalse);
    });

    test('重复导入覆盖旧适配器', () async {
      final File a = File('${tmp.path}/a.gguf')..writeAsBytesSync(<int>[1]);
      final File b = File('${tmp.path}/b.gguf')..writeAsBytesSync(<int>[2, 3]);
      await LoraTrainingService.instance.importLoraAdapter(a.path);
      final String dest =
          await LoraTrainingService.instance.importLoraAdapter(b.path);
      expect(File(dest).lengthSync(), 2);
    });

    test('非 .gguf 扩展名 / 不存在文件 → ArgumentError', () async {
      final File bad = File('${tmp.path}/model.bin')
        ..writeAsBytesSync(<int>[1]);
      await expectLater(
        LoraTrainingService.instance.importLoraAdapter(bad.path),
        throwsArgumentError,
      );
      await expectLater(
        LoraTrainingService.instance.importLoraAdapter('${tmp.path}/no.gguf'),
        throwsArgumentError,
      );
    });
  });

  test('kLoraLoadSupported 为 false（llama_cpp_dart 0.2.2 预留声明）', () {
    expect(LoraTrainingService.kLoraLoadSupported, isFalse);
  });
}
