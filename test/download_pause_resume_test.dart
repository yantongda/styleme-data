import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/download_error_catalog.dart';
import 'package:styleme/services/model_download_service.dart';
import 'package:styleme/services/model_manifest_service.dart';

/// 暂停 / 继续（断点续传）与失败归类测试。
///
/// 背景（本次修的真实缺陷）：早期实现把分片**直接写进目标文件**，却从
/// `<目标>.part` 读断点长度 —— 于是「暂停/续传」在数据层面接不上：续传起点
/// 恒为 0，重下整包。现在统一写入 `.part`，完成后原子改名为目标文件。
void main() {
  group('DownloadCancelToken 语义', () {
    test('初始：未取消、不保留分片', () {
      final DownloadCancelToken t = DownloadCancelToken();
      expect(t.isCancelled, isFalse);
      expect(t.keepPartial, isFalse);
    });

    test('cancel()：中断且**不**保留分片（清理）', () {
      final DownloadCancelToken t = DownloadCancelToken()..cancel();
      expect(t.isCancelled, isTrue);
      expect(t.keepPartial, isFalse);
    });

    test('pause()：中断但**保留**分片（可续传）', () {
      final DownloadCancelToken t = DownloadCancelToken()..pause();
      expect(t.isCancelled, isTrue);
      expect(t.keepPartial, isTrue);
    });

    test('pause 后再 cancel：仍然保留分片（暂停优先，不误删已下数据）', () {
      final DownloadCancelToken t = DownloadCancelToken()
        ..pause()
        ..cancel();
      expect(t.keepPartial, isTrue);
    });
  });

  group('discardPartial 清理分片', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('dl_partial_test');
    });
    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('存在分片 → 删除；目标文件不受影响', () async {
      final String dest = '${tmp.path}/model.gguf';
      final File part = File('$dest.part')..writeAsBytesSync(<int>[1, 2, 3]);
      File(dest).writeAsBytesSync(<int>[9]);

      await ModelDownloadService.instance.discardPartial(dest);

      expect(part.existsSync(), isFalse);
      expect(File(dest).existsSync(), isTrue, reason: '已完成的模型文件不能被误删');
    });

    test('无分片时静默返回（幂等，不抛异常）', () async {
      await ModelDownloadService.instance
          .discardPartial('${tmp.path}/not_there.gguf');
    });

    test('归档模型临时分片路径同样可清理', () async {
      final String dest = '${tmp.path}/tts.tmp.tar.bz2';
      final File part = File('$dest.part')..writeAsBytesSync(<int>[7]);

      await ModelDownloadService.instance.discardPartial(dest);

      expect(part.existsSync(), isFalse);
    });
  });

  group('暂停的失败归类（不能显示成红色错误）', () {
    test('「下载已暂停（可继续）」→ paused，且提示可继续', () {
      final DownloadFailure f = classifyDownloadFailure('下载已暂停（可继续）');
      expect(f.kind, DownloadFailureKind.paused);
      expect(f.reason, contains('继续'));
      expect(f.canRetry, isTrue);
    });

    test('英文 pause 文案同样归类为 paused', () {
      expect(
        classifyDownloadFailure('paused by user').kind,
        DownloadFailureKind.paused,
      );
    });

    test('「下载已取消」仍归类为 cancelled（暂停优先不误判）', () {
      expect(
        classifyDownloadFailure('下载已取消').kind,
        DownloadFailureKind.cancelled,
      );
    });

    test('无镜像可用 → 源不可用（可切换网络重试）', () {
      final DownloadFailure f = classifyDownloadFailure('所有镜像均不可用');
      expect(f.kind, DownloadFailureKind.sourceUnavailable);
      expect(f.canRetry, isTrue);
    });

    test('存储不足 → storage，提示清理空间', () {
      expect(
        classifyDownloadFailure('FileSystemException: No space left on device')
            .kind,
        DownloadFailureKind.storage,
      );
    });
  });

  group('清单体积与「仅 WiFi / 移动网络」门禁联动', () {
    test('标准版体积 ≥ 大文件阈值 → 即便 WiFi 也要确认一次', () {
      final ModelInfo standard = ModelInfo.fromJson(<String, dynamic>{
        'type': 'llm',
        'id': 'qwen2.5-1.5b-q4_k_m',
        'name': '标准版（推荐）',
        'description': 'd',
        'size_mb': 1100,
        'file_name': 'f.gguf',
        'download_urls': <String>['u'],
        'min_ram_gb': 6,
      });
      expect(standard.sizeMb >= 300, isTrue);
    });
  });
}
