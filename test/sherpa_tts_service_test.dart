import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:styleme/services/sherpa_tts_service.dart';

/// 离线神经 TTS 配置构造的纯函数单测（不触碰原生绑定 / 不发起网络）。
///
/// 覆盖 [buildTtsConfigForDir] 的三条来源优先级：
///   1. overrideJson 参数（最高优先级，测试与未来远程下发配置）
///   2. `dir/tts_config.json` 文件
///   3. 自动探测 VITS / MeloTTS 布局（model.onnx + tokens.txt）
void main() {
  group('buildTtsConfigForDir', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('tts_cfg_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('overrideJson 优先级最高，返回其声明的 model 路径', () {
      const json = <String, dynamic>{
        'model': {
          'vits': {'model': 'custom.onnx', 'tokens': 'tokens.txt'},
        },
        'ruleFsts': '',
        'maxNumSenetences': 1,
        'ruleFars': '',
        'silenceScale': 0.2,
      };
      final config = buildTtsConfigForDir(tempDir.path, overrideJson: json);
      expect(config.model.vits.model, equals('custom.onnx'));
      expect(config.model.vits.tokens, equals('tokens.txt'));
    });

    test('自动探测：model.onnx + tokens.txt 拼出 VITS 配置', () {
      File(p.join(tempDir.path, 'model.onnx')).writeAsStringSync('');
      File(p.join(tempDir.path, 'tokens.txt')).writeAsStringSync('');

      final config = buildTtsConfigForDir(tempDir.path);

      expect(config.model.vits.model, equals(p.join(tempDir.path, 'model.onnx')));
      expect(config.model.vits.tokens, equals(p.join(tempDir.path, 'tokens.txt')));
      // lexicon / dataDir 不存在时回退为空串，不报错。
      expect(config.model.vits.lexicon, equals(''));
      expect(config.model.vits.dataDir, equals(''));
    });

    test('自动探测：多 onnx 时优先 model.onnx', () {
      File(p.join(tempDir.path, 'foo.onnx')).writeAsStringSync('');
      File(p.join(tempDir.path, 'model.onnx')).writeAsStringSync('');
      File(p.join(tempDir.path, 'tokens.txt')).writeAsStringSync('');

      final config = buildTtsConfigForDir(tempDir.path);
      expect(config.model.vits.model, equals(p.join(tempDir.path, 'model.onnx')));
    });

    test('tts_config.json 优先于自动探测', () {
      // 自动探测会命中 model.onnx；若正确读取 tts_config.json，model 应为配置内的值。
      File(p.join(tempDir.path, 'model.onnx')).writeAsStringSync('');
      File(p.join(tempDir.path, 'tokens.txt')).writeAsStringSync('');
      File(p.join(tempDir.path, 'tts_config.json'))
          .writeAsStringSync('{"model":{"vits":{"model":"from_config.onnx","tokens":"tokens.txt"}},"ruleFsts":"","maxNumSenetences":1,"ruleFars":"","silenceScale":0.2}');

      final config = buildTtsConfigForDir(tempDir.path);
      expect(config.model.vits.model, equals('from_config.onnx'));
    });

    test('缺少 onnx 模型文件时抛出 StateError', () {
      // 仅有 tokens.txt，无 *.onnx → 探测失败。
      File(p.join(tempDir.path, 'tokens.txt')).writeAsStringSync('');
      expect(
        () => buildTtsConfigForDir(tempDir.path),
        throwsA(isA<StateError>()),
      );
    });

    test('目录不存在也抛出 StateError', () {
      final missing = p.join(tempDir.path, 'no_such_dir');
      expect(
        () => buildTtsConfigForDir(missing),
        throwsA(isA<StateError>()),
      );
    });
  });
}
