@Tags(['loopback-http'])
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/model_download_service.dart';
import 'package:styleme/services/model_manifest_service.dart';

/// **真 HTTP** 下载测试：本机起受控 HTTP 服务器，让真实 [ModelDownloadService]
/// 走真实 socket 与真实 `Range` 请求。
///
/// 覆盖（都是用假实现测不出来的）：
/// 1. 暂停 → `.part` 保留；继续 → 请求带 `Range: bytes=N-`，服务器回 206 →
///    真的从断点接着下（而不是从 0 重下）；
/// 2. 主镜像 404 → 自动降级到备用镜像；
/// 3. MD5 不符 → 弃用该镜像并换下一个重下；
/// 4. 完成后 `.part` 落成目标文件（不残留临时文件）；
/// 5. 取消（非暂停）→ 分片被清理。
///
/// 说明：flutter_test 默认把 HttpClient 换成「拒绝一切请求」的假实现，
/// 因此这里用 [_DirectHttpOverrides] 打开真实网络栈，并强制直连回环地址
/// （避免 CI runner 的 HTTP_PROXY 劫持 127.0.0.1 导致测试超时）。
class _DirectHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final HttpClient client = super.createHttpClient(context);
    client.findProxy = (Uri uri) => 'DIRECT';
    return client;
  }
}

void main() {
  late HttpServer server;
  late String base;

  /// 1MB 确定性内容。
  final List<int> payload = List<int>.generate(1 << 20, (int i) => i % 251);

  /// 记录服务器收到的 Range 请求头（断言续传行为）。
  final List<String> rangeRequests = <String>[];

  /// 记录每个路径被请求的次数（断言镜像降级顺序）。
  final Map<String, int> hits = <String, int>{};

  setUpAll(() async {
    HttpOverrides.global = _DirectHttpOverrides();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';

    unawaited(() async {
      await for (final HttpRequest req in server) {
        final String path = req.uri.path;
        hits[path] = (hits[path] ?? 0) + 1;

        if (path == '/missing.bin') {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          continue;
        }

        List<int> body = payload;
        if (path == '/bad.bin') {
          // 内容与声明的 MD5 不符：用于验证「校验失败换镜像」。
          body = List<int>.filled(payload.length, 7);
        } else if (path.startsWith('/part')) {
          // 分片端点：/part1.bin 与 /part2.bin 各为负载的一半。
          final int idx =
              int.parse(path.replaceAll(RegExp(r'[^0-9]'), '')) - 1;
          const int half = 1 << 19; // 512 KB
          body = payload.sublist(idx * half, (idx + 1) * half);
        }

        final String? range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null) rangeRequests.add(range);

        int start = 0;
        if (range != null && range.startsWith('bytes=')) {
          start = int.tryParse(range.substring(6).split('-').first) ?? 0;
        }
        final bool partial = start > 0;
        final List<int> chunk = body.sublist(start);

        final HttpResponse res = req.response;
        res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (partial) {
          res.statusCode = HttpStatus.partialContent;
          res.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${body.length - 1}/${body.length}',
          );
        }
        res.headers.contentLength = chunk.length;

        // /slow.bin 分块慢发，便于在中途触发暂停。
        if (path == '/slow.bin') {
          const int step = 32 * 1024;
          for (int i = 0; i < chunk.length; i += step) {
            res.add(chunk.sublist(i, (i + step).clamp(0, chunk.length)));
            await res.flush();
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        } else {
          res.add(chunk);
        }
        await res.close();
      }
    }());
  });

  tearDownAll(() async {
    await server.close(force: true);
  });

  setUp(() {
    rangeRequests.clear();
    hits.clear();
  });

  ModelInfo infoWith(
    String id,
    List<String> urls, {
    String md5 = '',
    String fileName = 'test.bin',
  }) =>
      ModelInfo.fromJson(<String, dynamic>{
        'type': 'llm',
        'id': id,
        'name': id,
        'description': 'd',
        'size_mb': 1,
        'file_name': fileName,
        'download_urls': urls,
        'min_ram_gb': 0,
        'md5': md5,
      });

  group('真 HTTP：暂停 → 继续（断点续传）', () {
    test('暂停保留分片，继续时带 Range 且真的从断点接着下', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.bin';
      final File part = File('$dest.part');

      // —— 第一次：中途暂停 ——
      final DownloadCancelToken t1 = DownloadCancelToken();
      final ModelDownloadOutcome first =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('a', <String>['$base/slow.bin']),
        destPath: dest,
        cancel: t1,
        onProgress: (ModelDownloadProgress p) {
          if (p.received >= 256 * 1024 && !t1.isCancelled) t1.pause();
        },
      );

      expect(first.success, isFalse);
      expect(first.error, contains('暂停'));
      expect(part.existsSync(), isTrue, reason: '暂停必须保留分片，否则无法续传');
      final int kept = part.lengthSync();
      expect(kept, greaterThan(0));
      expect(kept, lessThan(payload.length), reason: '应当只下了一部分');
      expect(File(dest).existsSync(), isFalse, reason: '未完成不应产生目标文件');

      // —— 第二次：继续 ——
      rangeRequests.clear();
      double resumedFrom = -1;
      final ModelDownloadOutcome second =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('a', <String>['$base/slow.bin']),
        destPath: dest,
        onProgress: (ModelDownloadProgress p) {
          if (resumedFrom < 0) resumedFrom = p.received.toDouble();
        },
      );

      expect(second.success, isTrue, reason: '继续后应下载完成');
      expect(rangeRequests, isNotEmpty, reason: '续传必须发 Range 请求');
      final int requestedStart =
          int.parse(rangeRequests.first.substring(6).split('-').first);
      expect(
        requestedStart,
        greaterThanOrEqualTo(kept),
        reason: 'Range 起点应接在已下载分片之后',
      );
      expect(
        resumedFrom,
        greaterThanOrEqualTo(kept.toDouble()),
        reason: '进度应从断点继续，而不是从 0 重来（旧实现会从 0 开始）',
      );
      expect(File(dest).existsSync(), isTrue);
      expect(File(dest).lengthSync(), payload.length, reason: '续传后内容应完整');
      expect(part.existsSync(), isFalse, reason: '完成后分片应被提升为目标文件');
      expect(
        File(dest).readAsBytesSync().sublist(0, 64),
        payload.sublist(0, 64),
        reason: '续传拼接的内容必须与源一致（不能错位）',
      );
    });

    test('取消（非暂停）→ 分片被清理，不残留垃圾', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.bin';

      final DownloadCancelToken t = DownloadCancelToken();
      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('b', <String>['$base/slow.bin']),
        destPath: dest,
        cancel: t,
        onProgress: (ModelDownloadProgress p) {
          if (p.received >= 64 * 1024 && !t.isCancelled) t.cancel();
        },
      );

      expect(outcome.success, isFalse);
      expect(outcome.error, contains('取消'));
      expect(File('$dest.part').existsSync(), isFalse, reason: '取消要清理分片');
      expect(File(dest).existsSync(), isFalse);
    });
  });

  group('真 HTTP：镜像降级与校验', () {
    test('主镜像 404 → 自动切到备用镜像并成功', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.bin';

      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('c', <String>['$base/missing.bin', '$base/full.bin']),
        destPath: dest,
      );

      expect(outcome.success, isTrue);
      expect(hits['/missing.bin'], 1);
      expect(hits['/full.bin'], 1);
      expect(File(dest).lengthSync(), payload.length);
    });

    test('全部镜像不可用 → 明确失败（可归类为「源不可用」）', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('d', <String>['$base/missing.bin']),
        destPath: '${tmp.path}/model.bin',
      );

      expect(outcome.success, isFalse);
      expect(outcome.error, isNotNull);
    });

    test('MD5 不符 → 弃用该镜像换下一个，最终内容正确', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.bin';

      // 先算出正确 MD5（用 crypto 通过服务间接校验：这里直接引用同一实现）。
      final String goodMd5 = _md5Hex(payload);

      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith(
          'e',
          <String>['$base/bad.bin', '$base/full.bin'],
          md5: goodMd5,
        ),
        destPath: dest,
      );

      expect(outcome.success, isTrue, reason: '坏镜像应被跳过，好镜像应成功');
      expect(hits['/bad.bin'], 1);
      expect(hits['/full.bin'], 1);
      expect(File(dest).readAsBytesSync().sublist(0, 32), payload.sublist(0, 32));
    });

    test('MD5 不符且无备用镜像 → 失败且不留下损坏文件', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.bin';

      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith(
          'f',
          <String>['$base/bad.bin'],
          md5: _md5Hex(payload),
        ),
        destPath: dest,
      );

      expect(outcome.success, isFalse);
      expect(outcome.error, contains('MD5'));
      expect(File(dest).existsSync(), isFalse);
      expect(File('$dest.part').existsSync(), isFalse);
    });
  });

  group('真 HTTP：分片镜像（Gitee 风格：无 Range + 单文件上限）', () {
    const int half = 1 << 19;

    ModelInfo partsInfo({
      required List<String> urls,
      String md5 = '',
    }) =>
        ModelInfo.fromJson(<String, dynamic>{
          'type': 'tts',
          'id': 'parts',
          'name': 'parts',
          'description': 'd',
          'size_mb': 1,
          'file_name': 'parts.tar.bz2',
          'download_urls': <String>[],
          'download_parts': urls,
          'part_sizes': <int>[half, half],
          'size_bytes': payload.length,
          'md5': md5,
          'min_ram_gb': 0,
        });

    test('逐片下载 + 拼接 + MD5 校验 + 清理分片', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_parts_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.tar.bz2';

      final List<double> fractions = <double>[];
      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadParts(
        info: partsInfo(
          urls: <String>['$base/part1.bin', '$base/part2.bin'],
          md5: _md5Hex(payload),
        ),
        destPath: dest,
        onProgress: (ModelDownloadProgress p) {
          fractions.add(p.fraction);
          expect(p.total, payload.length, reason: '总长应来自分片声明之和');
        },
      );

      expect(outcome.success, isTrue);
      expect(File(dest).readAsBytesSync(), payload, reason: '拼接结果必须与源一致');
      expect(File('$dest.part').existsSync(), isFalse, reason: '合并后的临时文件应被提升');
      expect(File('$dest.part.0').existsSync(), isFalse, reason: '分片应被清理');
      expect(File('$dest.part.1').existsSync(), isFalse);
      expect(fractions, isNotEmpty);
      expect(fractions.last, 1.0, reason: '进度应走到 100%');
      expect(hits['/part1.bin'], 1);
      expect(hits['/part2.bin'], 1);
    });

    test('恢复时跳过已完成分片，只重下缺失片', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_parts_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.tar.bz2';

      // 预置：第 1 片完整（模拟上次已完成），第 2 片只有一半。
      File('$dest.part.0')
          .writeAsBytesSync(payload.sublist(0, half));
      File('$dest.part.1')
          .writeAsBytesSync(payload.sublist(half, half + (half ~/ 2)));

      rangeRequests.clear();
      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadParts(
        info: partsInfo(
          urls: <String>['$base/part1.bin', '$base/part2.bin'],
          md5: _md5Hex(payload),
        ),
        destPath: dest,
      );

      expect(outcome.success, isTrue);
      expect(hits['/part1.bin'], isNull,
          reason: '已完成的分片不应再发请求（省流量）');
      expect(hits['/part2.bin'], 1, reason: '只重下缺失的第 2 片');
      expect(rangeRequests, isNotEmpty, reason: '第 2 片应尝试断点续传');
      expect(File(dest).readAsBytesSync(), payload);
    });

    test('分片下载中途暂停：保留已完成片，可续传', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_parts_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/model.tar.bz2';

      // 用慢速端点模拟：第 2 片下载中被暂停。
      final DownloadCancelToken token = DownloadCancelToken();
      final ModelDownloadOutcome first =
          await ModelDownloadService.instance.downloadParts(
        info: partsInfo(
          urls: <String>['$base/part1.bin', '$base/slow.bin'],
        ),
        destPath: dest,
        cancel: token,
        onProgress: (ModelDownloadProgress p) {
          if (p.received > half && !token.isCancelled) token.pause();
        },
      );

      expect(first.success, isFalse);
      expect(first.error, contains('暂停'));
      expect(File('$dest.part.0').existsSync(), isTrue,
          reason: '暂停必须保留已完成的第 1 片');
      expect(File(dest).existsSync(), isFalse);
    });
  });

  group('真 HTTP：完整下载（一次到底）', () {
    test('单镜像完整下载：内容逐字节一致、无临时残留', () async {
      final Directory tmp = Directory.systemTemp.createTempSync('dl_http_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final String dest = '${tmp.path}/whole.bin';

      double lastFraction = 0;
      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: infoWith('g', <String>['$base/full.bin']),
        destPath: dest,
        onProgress: (ModelDownloadProgress p) {
          lastFraction = p.fraction;
          expect(p.total, payload.length, reason: '总大小应来自 Content-Length');
        },
      );

      expect(outcome.success, isTrue);
      expect(lastFraction, 1.0);
      expect(File(dest).readAsBytesSync(), payload);
      expect(File('$dest.part').existsSync(), isFalse);
    });
  });
}

/// 计算 MD5（与 ModelDownloadService 内部使用同一 crypto 实现）。
String _md5Hex(List<int> bytes) => crypto.md5.convert(bytes).toString();
