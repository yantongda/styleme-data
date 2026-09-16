import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:styleme/services/model_download_service.dart';

/// 模型下载服务中「与归档解析 / 目录探测」相关的纯函数单测。
///
/// 不涉及任何网络请求（下载路径不在本次测试范围），仅校验：
///   - [ModelDownloadService.normalizeAsrFileName] 文件名规范化
///   - [ModelDownloadService.resolveModelDir] 嵌套归档的模型目录定位
void main() {
  group('normalizeAsrFileName', () {
    test('识别 ASR 三类核心 onnx 并重命名为标准名', () {
      expect(
        ModelDownloadService.normalizeAsrFileName('encoder-epoch-99-avg-1.onnx'),
        equals('encoder.onnx'),
      );
      expect(
        ModelDownloadService.normalizeAsrFileName('decoder-epoch-99-avg-1.onnx'),
        equals('decoder.onnx'),
      );
      expect(
        ModelDownloadService.normalizeAsrFileName('joiner-epoch-99-avg-1.onnx'),
        equals('joiner.onnx'),
      );
    });

    test('tokens.txt 原样保留', () {
      expect(
        ModelDownloadService.normalizeAsrFileName('tokens.txt'),
        equals('tokens.txt'),
      );
    });

    test('跳过 .int8.onnx 量化版本，保留 float32', () {
      expect(
        ModelDownloadService.normalizeAsrFileName('encoder-epoch-99-avg-1.int8.onnx'),
        isNull,
      );
    });

    test('非 ASR 文件（VITS / 文档）返回 null', () {
      expect(
        ModelDownloadService.normalizeAsrFileName('vits.onnx'),
        isNull,
      );
      expect(
        ModelDownloadService.normalizeAsrFileName('README.md'),
        isNull,
      );
      expect(
        ModelDownloadService.normalizeAsrFileName('model.onnx'),
        isNull,
      );
    });
  });

  group('resolveModelDir', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('resolve_dir_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('目录直接含 tokens.txt 时原样返回', () async {
      File(p.join(tempDir.path, 'tokens.txt')).writeAsStringSync('');
      final result = await ModelDownloadService.resolveModelDir(tempDir.path);
      expect(result, equals(tempDir.path));
    });

    test('目录直接含 model.onnx 时原样返回', () async {
      File(p.join(tempDir.path, 'model.onnx')).writeAsStringSync('');
      final result = await ModelDownloadService.resolveModelDir(tempDir.path);
      expect(result, equals(tempDir.path));
    });

    test('目录直接含 vits.onnx 时原样返回', () async {
      File(p.join(tempDir.path, 'vits.onnx')).writeAsStringSync('');
      final result = await ModelDownloadService.resolveModelDir(tempDir.path);
      expect(result, equals(tempDir.path));
    });

    test('嵌套归档（顶层文件夹 + model.onnx）定位到子目录', () async {
      final sub = Directory(p.join(tempDir.path, 'sherpa-onnx-vits-zh-ll'))
        ..createSync(recursive: true);
      File(p.join(sub.path, 'model.onnx')).writeAsStringSync('');
      File(p.join(sub.path, 'tokens.txt')).writeAsStringSync('');

      final result = await ModelDownloadService.resolveModelDir(tempDir.path);
      expect(result, equals(sub.path));
    });

    test('空目录回退到原始目录（不崩溃）', () async {
      final result = await ModelDownloadService.resolveModelDir(tempDir.path);
      expect(result, equals(tempDir.path));
    });
  });
}
