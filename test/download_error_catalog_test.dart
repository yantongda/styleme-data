import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/download_error_catalog.dart';

/// 下载失败原因分类（纯逻辑、关键词启发式、可单测）。
void main() {
  group('空 / 无错误 → 兜底 unknown', () {
    test('null', () {
      final DownloadFailure f = classifyDownloadFailure(null);
      expect(f.kind, DownloadFailureKind.unknown);
      expect(f.canRetry, isTrue);
    });
    test('空串', () {
      final DownloadFailure f = classifyDownloadFailure('');
      expect(f.kind, DownloadFailureKind.unknown);
      expect(f.reason, contains('下载失败'));
    });
  });

  group('取消优先于其他', () {
    test('「下载已取消」→ cancelled', () {
      final DownloadFailure f = classifyDownloadFailure('下载已取消');
      expect(f.kind, DownloadFailureKind.cancelled);
      expect(f.reason, contains('已取消'));
    });
    test('英文 cancel 也命中', () {
      final DownloadFailure f =
          classifyDownloadFailure('Download cancelled by user');
      expect(f.kind, DownloadFailureKind.cancelled);
    });
  });

  group('校验失败', () {
    test('MD5 文案 → checksum', () {
      final DownloadFailure f =
          classifyDownloadFailure('MD5 校验失败（文件可能损坏）');
      expect(f.kind, DownloadFailureKind.checksum);
      expect(f.reason, contains('校验'));
    });
  });

  group('存储不足', () {
    test('「存储空间不足」→ storage', () {
      final DownloadFailure f = classifyDownloadFailure('存储空间不足');
      expect(f.kind, DownloadFailureKind.storage);
    });
    test('ENOSPC 系统文案 → storage', () {
      final DownloadFailure f =
          classifyDownloadFailure('FileSystemException: ... ENOSPC (No space)');
      expect(f.kind, DownloadFailureKind.storage);
    });
  });

  group('下载源不可用', () {
    test('「所有镜像均不可用」→ sourceUnavailable', () {
      final DownloadFailure f =
          classifyDownloadFailure('所有镜像均不可用');
      expect(f.kind, DownloadFailureKind.sourceUnavailable);
    });
    test('HTTP 404 → sourceUnavailable', () {
      final DownloadFailure f = classifyDownloadFailure(
          'Failed to load resource: 404 Not Found');
      expect(f.kind, DownloadFailureKind.sourceUnavailable);
    });
    test('镜像关键词 → sourceUnavailable', () {
      final DownloadFailure f = classifyDownloadFailure('镜像下载失败');
      expect(f.kind, DownloadFailureKind.sourceUnavailable);
    });
  });

  group('网络异常', () {
    test('「网络连接超时」→ network', () {
      final DownloadFailure f = classifyDownloadFailure('网络连接超时');
      expect(f.kind, DownloadFailureKind.network);
      expect(f.reason, contains('网络'));
    });
    test('SocketException → network', () {
      final DownloadFailure f =
          classifyDownloadFailure('SocketException: Connection reset by peer');
      expect(f.kind, DownloadFailureKind.network);
    });
    test('timeout（英文小写） → network', () {
      final DownloadFailure f =
          classifyDownloadFailure('request timed out after 15s');
      expect(f.kind, DownloadFailureKind.network);
    });
  });

  group('未知兜底', () {
    test('无法归类的业务文案 → unknown（仍可重试）', () {
      final DownloadFailure f = classifyDownloadFailure('某个意料之外的错误 xyz');
      expect(f.kind, DownloadFailureKind.unknown);
      expect(f.canRetry, isTrue);
    });
  });
}
