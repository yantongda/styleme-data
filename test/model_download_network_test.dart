import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/model_download_service.dart';
import 'package:styleme/services/model_manifest_service.dart';

/// **真实网络下载验证**（默认跳过；`STYLEME_NET_TEST=1` 时运行）。
///
/// 与 `model_download_http_test.dart` 的分工：
/// - 那边用本机受控 HTTP 服务器做确定性验证（Range/降级/MD5 全路径）；
/// - 这边打**真实 CDN（ModelScope）**，验证「真的下载」：
///   1. 真实 Range 支持（206 + Content-Range）；
///   2. 清单声明的字节数与 CDN 实际总长一致（用户看到的体积不许骗人）；
///   3. 暂停 → 继续：真实从断点接着下，进度与字节数自洽（不重下整包）；
///   4. 下载完成后文件是真的 GGUF（魔数 + 头部可解析）；
///   5. 主镜像 404 → 真实切换到备用镜像并成功。
///
/// 之所以默认跳过：保持测试套件离线、快速、确定（零网络红线）。
final bool kNetEnabled = Platform.environment['STYLEME_NET_TEST'] == '1';
const String kSkipReason = '真实网络测试：设置 STYLEME_NET_TEST=1 后运行';

/// 从**真实资产清单**取条目（保证测的是发出去的那份 URL/体积）。
ModelInfo modelFromManifest(String id) {
  final dynamic decoded =
      jsonDecode(File('assets/models/manifest.json').readAsStringSync());
  for (final dynamic e in (decoded['models'] as List<dynamic>)) {
    if ((e as Map<String, dynamic>)['id'] == id) {
      return ModelInfo.fromJson(e);
    }
  }
  throw StateError('清单中找不到 $id');
}

/// 从资产清单读某条目的**实测字节数**（权威体积，size_mb 是取整值）。
int sizeBytesFromManifest(String id) {
  final dynamic decoded =
      jsonDecode(File('assets/models/manifest.json').readAsStringSync());
  for (final dynamic e in (decoded['models'] as List<dynamic>)) {
    if ((e as Map<String, dynamic>)['id'] == id) {
      return (e['size_bytes'] as num).toInt();
    }
  }
  throw StateError('清单中找不到 $id 的 size_bytes');
}

/// 读取 GGUF 头部（魔数 / 版本 / 张量数 / 元数据条目数）。
({String magic, int version, int tensors, int metadata}) readGgufHeader(
  File f,
) {
  final RandomAccessFile raf = f.openSync();
  try {
    final Uint8List head = raf.readSync(24);
    final ByteData bd = ByteData.sublistView(head);
    return (
      magic: String.fromCharCodes(head.sublist(0, 4)),
      version: bd.getUint32(4, Endian.little),
      tensors: bd.getUint64(8, Endian.little),
      metadata: bd.getUint64(16, Endian.little),
    );
  } finally {
    raf.closeSync();
  }
}

void main() {
  setUpAll(() {
    HttpOverrides.global = null; // flutter_test 默认禁用真实 socket
  });

  group('真实 CDN（ModelScope）', () {
    test('真实支持 Range：206 + Content-Range 总长与清单声明一致',
        () async {
      final ModelInfo info = modelFromManifest('qwen2.5-0.5b-q4_k_m');
      final HttpClient client = HttpClient();
      try {
        final HttpClientRequest req =
            await client.getUrl(Uri.parse(info.downloadUrls.first));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1023');
        final HttpClientResponse res =
            await req.close().timeout(const Duration(seconds: 30));

        expect(res.statusCode, 206, reason: '不支持 Range 就无法断点续传');
        final String? cr = res.headers.value(HttpHeaders.contentRangeHeader);
        expect(cr, isNotNull);
        // bytes 0-1023/491400032
        final int liveTotal = int.parse(cr!.split('/').last);
        final int declared = jsonDecode(
          File('assets/models/manifest.json').readAsStringSync(),
        )['models'].firstWhere((dynamic m) => m['id'] == info.id)['size_bytes'] as int;
        expect(
          liveTotal,
          declared,
          reason: '清单 size_bytes 必须等于 CDN 实际总长（用户看到的体积要真实）',
        );
        expect(info.sizeMb, (liveTotal / (1024 * 1024)).round());
        await res.drain<void>();
      } finally {
        client.close(force: true);
      }
    }, skip: kNetEnabled ? false : kSkipReason, timeout: const Timeout(Duration(minutes: 2)));

    test('真的下载：暂停 → 继续 → 完成，且文件是有效 GGUF',
        () async {
      final ModelInfo info = modelFromManifest('qwen2.5-0.5b-q4_k_m');
      final Directory tmp = Directory.systemTemp.createTempSync('styleme_net_');
      final String dest = '${tmp.path}/${info.fileName}';
      final File part = File('$dest.part');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      // —— 第一阶段：下到 ~8MB 主动暂停 ——
      const int pauseAt = 8 * 1024 * 1024;
      final DownloadCancelToken t1 = DownloadCancelToken();
      double speed1 = 0;
      final ModelDownloadOutcome first =
          await ModelDownloadService.instance.downloadModel(
        info: info,
        destPath: dest,
        cancel: t1,
        onProgress: (ModelDownloadProgress p) {
          speed1 = p.speedBps;
          if (p.received >= pauseAt && !t1.isCancelled) t1.pause();
        },
      );

      expect(first.success, isFalse);
      expect(first.error, contains('暂停'));
      expect(part.existsSync(), isTrue, reason: '暂停保留分片才可能续传');
      final int kept = part.lengthSync();
      expect(kept, greaterThanOrEqualTo(pauseAt));
      expect(kept, lessThan(sizeBytesFromManifest(info.id)),
          reason: '应只下了一部分');
      // ignore: avoid_print
      print('[真实下载] 暂停于 ${(kept / 1048576).toStringAsFixed(1)}MB，'
          '瞬时速度 ${(speed1 / 1048576).toStringAsFixed(2)}MB/s');

      // —— 第二阶段：继续下载到完成 ——
      double firstResumed = -1;
      ModelDownloadProgress? last;
      final Stopwatch sw = Stopwatch()..start();
      final ModelDownloadOutcome second =
          await ModelDownloadService.instance.downloadModel(
        info: info,
        destPath: dest,
        onProgress: (ModelDownloadProgress p) {
          if (firstResumed < 0) firstResumed = p.received.toDouble();
          last = p;
        },
      );
      sw.stop();

      expect(second.success, isTrue, reason: '继续后应下载完成');
      expect(firstResumed, greaterThanOrEqualTo(kept.toDouble()),
          reason: '续传应接在断点之后（从 0 重下会小于 kept）');
      final ModelDownloadProgress? lastSeen = last;
      if (lastSeen == null) fail('续传阶段未收到任何进度回调');
      expect(
        lastSeen.received,
        lastSeen.total,
        reason: '若服务端忽略 Range，进度会越过 total（重下整包），这里必须是自洽的',
      );
      expect(
        lastSeen.total,
        sizeBytesFromManifest(info.id),
        reason: '进度总长应精确等于清单登记的实测字节数',
      );

      final File out = File(dest);
      expect(out.existsSync(), isTrue);
      expect(part.existsSync(), isFalse, reason: '完成后分片应提升为目标文件');
      expect(out.lengthSync(), lastSeen.total, reason: '落盘大小应等于声明的总长');

      final ({String magic, int version, int tensors, int metadata}) h =
          readGgufHeader(out);
      expect(h.magic, 'GGUF', reason: '必须是真实 GGUF 文件（不是 HTML 错误页）');
      expect(h.version, anyOf(2, 3));
      expect(h.tensors, greaterThan(0), reason: '张量数为 0 说明文件不完整');
      expect(h.metadata, greaterThan(0));
      // ignore: avoid_print
      print('[真实下载] 完成：${(out.lengthSync() / 1048576).toStringAsFixed(1)}MB，'
          'GGUF v${h.version}，'
          '${h.tensors} 张量 / ${h.metadata} 元数据，'
          '本次续传耗时 ${sw.elapsed.inSeconds}s，'
          '末次速度 ${lastSeen.speedText}，剩余时间字段 ${lastSeen.etaText}');
    }, skip: kNetEnabled ? false : kSkipReason, timeout: const Timeout(Duration(minutes: 10)));

    test('主镜像 404 → 真实切换到备用镜像并下完', () async {
      final ModelInfo base = modelFromManifest('qwen2.5-0.5b-q4_k_m');
      // 真实存在的 404 路径 + 真实存在的小文件（README.md，约 4.8KB）。
      final String repoRoot =
          base.downloadUrls.first.substring(0, base.downloadUrls.first.lastIndexOf('/'));
      final ModelInfo info = ModelInfo.fromJson(<String, dynamic>{
        'type': 'llm',
        'id': 'real-fallback',
        'name': 'real-fallback',
        'description': 'd',
        'size_mb': 1,
        'file_name': 'readme.md',
        'download_urls': <String>[
          '$repoRoot/definitely-not-here.gguf',
          '$repoRoot/README.md',
        ],
        'min_ram_gb': 0,
      });

      final Directory tmp = Directory.systemTemp.createTempSync('styleme_net_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final String dest = '${tmp.path}/readme.md';

      final ModelDownloadOutcome outcome =
          await ModelDownloadService.instance.downloadModel(
        info: info,
        destPath: dest,
      );

      expect(outcome.success, isTrue, reason: '主镜像 404 后应自动降级到备用镜像');
      final String body = File(dest).readAsStringSync();
      expect(body.length, greaterThan(1000));
      expect(body.startsWith('---'), isTrue, reason: '应是真实 README 内容');
      // ignore: avoid_print
      print('[真实下载] 镜像降级成功，取回 ${body.length} 字节');
    }, skip: kNetEnabled ? false : kSkipReason, timeout: const Timeout(Duration(minutes: 3)));
  });
}
