import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/model_type.dart';
import 'package:styleme/services/download_network_policy.dart';
import 'package:styleme/services/model_manifest_service.dart';

/// 内置模型清单资源 + 下载确认策略测试。
///
/// 关键点：**直接读真实的 `assets/models/manifest.json`** 并断言解析结果 ——
/// 这样才能抓到「清单用简写 `type`/`quant`/`context_length`，而解析器只认
/// `model_type`/`quantization`/`context_length_k`，导致字段被静默忽略」这类 bug。
void main() {
  List<Map<String, dynamic>> manifestEntries() {
    final File f = File('assets/models/manifest.json');
    expect(f.existsSync(), isTrue, reason: '内置清单资源必须存在');
    final dynamic decoded = jsonDecode(f.readAsStringSync());
    expect(decoded, isA<Map<String, dynamic>>());
    final Map<String, dynamic> map = decoded as Map<String, dynamic>;
    expect(decoded.containsKey('version'), isTrue);
    return <Map<String, dynamic>>[
      for (final dynamic e in (map['models'] as List<dynamic>))
        e as Map<String, dynamic>,
    ];
  }

  List<ModelInfo> parsedManifest() =>
      <ModelInfo>[for (final Map<String, dynamic> e in manifestEntries()) ModelInfo.fromJson(e)];

  group('内置清单资源（assets/models/manifest.json）', () {
    test('资源存在、含 version 与 models', () {
      final File f = File('assets/models/manifest.json');
      expect(f.existsSync(), isTrue);
      final Map<String, dynamic> map =
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      expect(map['version'], '2026-09-16');
      expect(map['models'], isA<List<dynamic>>());
    });

    test('pubspec 已注册 assets/models/（否则运行时读不到）', () {
      final String yaml = File('pubspec.yaml').readAsStringSync();
      expect(yaml.contains('assets/models/'), isTrue);
      // 旧的单文件路径必须已移除，避免两份清单并存、各说各话。
      expect(yaml.contains('assets/model_manifest.json'), isFalse);
    });

    test('解析出 6 个模型（3 个 LLM + asr + tts + kws）', () {
      final List<ModelInfo> all = parsedManifest();
      expect(all, hasLength(6));
      expect(all.where((ModelInfo m) => m.type == ModelType.llm), hasLength(3));
      expect(all.where((ModelInfo m) => m.type == ModelType.asr), hasLength(1));
      expect(all.where((ModelInfo m) => m.type == ModelType.tts), hasLength(1));
      expect(all.where((ModelInfo m) => m.type == ModelType.kws), hasLength(1));
    });

    test('简写字段被正确解析（quant / context_length 未丢失）', () {
      final List<ModelInfo> llms = parsedManifest()
          .where((ModelInfo m) => m.type == ModelType.llm)
          .toList();
      for (final ModelInfo m in llms) {
        expect(m.quantization, 'Q4_K_M', reason: '${m.id} 的 quant 简写未被解析');
        expect(m.contextLengthK, isNotNull, reason: '${m.id} 的 context_length 未被解析');
      }
      final Map<String, int?> byId = <String, int?>{
        for (final ModelInfo m in llms) m.id: m.contextLengthK,
      };
      expect(byId['qwen2.5-1.5b-q4_k_m'], 1024);
      expect(byId['qwen2.5-0.5b-q4_k_m'], 1024);
      expect(byId['qwen2.5-3b-q4_k_m'], 2048);
    });

    test('LLM 条目带 ModelScope 下载链接与体积/内存要求', () {
      final List<ModelInfo> llms = parsedManifest()
          .where((ModelInfo m) => m.type == ModelType.llm)
          .toList();
      final Map<String, ModelInfo> byId = <String, ModelInfo>{
        for (final ModelInfo m in llms) m.id: m,
      };

      final ModelInfo standard = byId['qwen2.5-1.5b-q4_k_m']!;
      // 体积按**实测字节数**登记（HTTP Content-Range 真实总长 ÷ 1024²）。
      expect(standard.sizeMb, 1066);
      expect(standard.minRamGb, 6);
      expect(standard.priority, ModelPriority.required);
      expect(standard.recommended, isTrue, reason: '标准版应标记为推荐');
      expect(standard.fileName, 'qwen2.5-1.5b-instruct-q4_k_m.gguf');
      expect(standard.downloadUrls, isNotEmpty);
      expect(standard.downloadUrls.first, contains('modelscope.cn'));

      final ModelInfo light = byId['qwen2.5-0.5b-q4_k_m']!;
      expect(light.sizeMb, 469, reason: '轻量版真实约 469MB（旧值 400MB 低估 17%）');
      expect(light.minRamGb, 4);
      expect(light.recommended, isFalse);

      final ModelInfo plus = byId['qwen2.5-3b-q4_k_m']!;
      expect(plus.sizeMb, 2008, reason: '增强版真实约 2008MB（旧值 2200MB 高估）');
      expect(plus.minRamGb, 8);
      expect(plus.recommended, isFalse);
    });

    test('asr / tts 保留可用镜像（死链已清理）', () {
      final List<ModelInfo> all = parsedManifest();
      final ModelInfo asr = all.firstWhere((ModelInfo m) => m.type == ModelType.asr);
      final ModelInfo tts = all.firstWhere((ModelInfo m) => m.type == ModelType.tts);
      // hf-mirror 上这两个仓库**不含归档**（实测 404），死链已移除；
      // 归档仅 GitHub Releases 提供，备用镜像待补。
      expect(asr.downloadUrls, hasLength(1));
      expect(tts.downloadUrls, hasLength(1));
      expect(asr.downloadUrls.single, contains('github.com'));
      expect(tts.downloadUrls.single, contains('github.com'));
      expect(asr.archiveType, 'tar.bz2');
      expect(asr.isSystemNative, isFalse);
    });

    test('asr / tts 走 Gitee 国内镜像分片（单文件限 100MB + CDN 无 Range）', () {
      final List<ModelInfo> all = parsedManifest();
      final ModelInfo asr = all.firstWhere((ModelInfo m) => m.type == ModelType.asr);
      final ModelInfo tts = all.firstWhere((ModelInfo m) => m.type == ModelType.tts);

      expect(asr.hasParts, isTrue, reason: 'ASR 必须走分片镜像');
      expect(tts.hasParts, isTrue, reason: 'TTS 必须走分片镜像');
      expect(asr.downloadParts, hasLength(3));
      expect(tts.downloadParts, hasLength(5));
      expect(asr.downloadParts.first, contains('gitee.com'));
      expect(tts.downloadParts.first, contains('gitee.com'));

      // 分片大小必须与总字节数自洽（进度与「已完成片跳过」都依赖它）。
      int sumOf(List<int?> sizes) =>
          sizes.fold<int>(0, (int a, int? b) => a + (b ?? 0));
      expect(sumOf(asr.partSizes), asr.sizeBytes);
      expect(sumOf(tts.partSizes), tts.sizeBytes);
      expect(asr.partSizes.length, asr.downloadParts.length);
      expect(tts.partSizes.length, tts.downloadParts.length);

      // Gitee 单文件上限 100MB：每片必须留有余量。
      for (final int? s in <int?>[...asr.partSizes, ...tts.partSizes]) {
        expect(s, isNotNull);
        expect(s!, lessThan(100 * 1024 * 1024));
      }

      // 完整性校验：归档较大，必须带 MD5（下载后流式校验）。
      expect(asr.md5, hasLength(32));
      expect(tts.md5, hasLength(32));
      expect(asr.sizeBytes, greaterThan(0));
      expect(tts.sizeBytes, greaterThan(0));
    });

    test('LLM 体积与实测字节数一致（避免用户看到的数字与实际不符）', () {
      final List<Map<String, dynamic>> entries = manifestEntries();
      for (final Map<String, dynamic> e in entries) {
        if (e['type'] != 'llm') continue;
        final num? bytes = e['size_bytes'] as num?;
        final num mb = e['size_mb'] as num;
        expect(bytes, isNotNull, reason: '${e['id']} 缺少实测字节数');
        final double mib = bytes! / (1024 * 1024);
        expect(
          (mib - mb).abs(),
          lessThanOrEqualTo(1.0),
          reason: '${e['id']} size_mb($mb) 与实测 ${mib.toStringAsFixed(1)}MiB 不符',
        );
      }
    });

    test('每条记录都有 id / 名称 / 文件名（UI 依赖）', () {
      for (final ModelInfo m in parsedManifest()) {
        expect(m.id, isNotEmpty);
        expect(m.name, isNotEmpty);
        expect(m.fileName, isNotEmpty);
      }
    });

    test('按 6GB 内存过滤：0.5B/1.5B 保留、3B 被剔除，推荐项置顶', () {
      final List<ModelInfo> filtered =
          ModelManifestService.instance.filterByDevice(parsedManifest(), 6.0);
      final List<String> ids = filtered.map((ModelInfo m) => m.id).toList();
      expect(ids, contains('qwen2.5-0.5b-q4_k_m'));
      expect(ids, contains('qwen2.5-1.5b-q4_k_m'));
      expect(ids, isNot(contains('qwen2.5-3b-q4_k_m')));
      // 推荐项排在最前。
      expect(filtered.first.recommended, isTrue);
    });

    test('设备推荐模型 = 内存达标且 recommended 的那一个', () {
      final List<ModelInfo> rec = ModelManifestService.instance
          .recommendedModelsForDevice(parsedManifest(), 6.0);
      expect(rec.map((ModelInfo m) => m.id), contains('qwen2.5-1.5b-q4_k_m'));
      expect(rec.map((ModelInfo m) => m.id), isNot(contains('qwen2.5-3b-q4_k_m')));
      // 低端机（4GB）应退到轻量版。
      final List<ModelInfo> low =
          ModelManifestService.instance.recommendedModelsForDevice(
        parsedManifest(),
        4.0,
      );
      expect(low.map((ModelInfo m) => m.id), contains('qwen2.5-0.5b-q4_k_m'));
    });
  });

  group('fromJson 字段别名兼容', () {
    test('简写 type / quant / context_length', () {
      final ModelInfo m = ModelInfo.fromJson(<String, dynamic>{
        'type': 'llm',
        'id': 'x',
        'name': 'n',
        'description': 'd',
        'size_mb': 100,
        'file_name': 'f.gguf',
        'quant': 'Q5_K_M',
        'context_length': 4096,
        'download_urls': <String>['u'],
      });
      expect(m.type, ModelType.llm);
      expect(m.quantization, 'Q5_K_M');
      expect(m.contextLengthK, 4096);
      expect(m.sizeMb, 100);
    });

    test('旧写法 model_type / quantization / context_length_k 仍可解析', () {
      final ModelInfo m = ModelInfo.fromJson(<String, dynamic>{
        'model_type': 'asr',
        'id': 'a',
        'name': 'n',
        'description': 'd',
        'size_mb': 71,
        'file_name': 'f.tar.bz2',
        'quantization': 'INT8',
        'context_length_k': 2048,
        'download_url': 'single-url',
      });
      expect(m.type, ModelType.asr);
      expect(m.quantization, 'INT8');
      expect(m.contextLengthK, 2048);
      expect(m.downloadUrls, <String>['single-url']);
    });

    test('两种写法得到相同结果（确保别名不是单向补丁）', () {
      ModelInfo build(Map<String, dynamic> extra) => ModelInfo.fromJson(
            <String, dynamic>{
              'id': 'x',
              'name': 'n',
              'description': 'd',
              'size_mb': 10,
              'file_name': 'f',
              'download_urls': <String>['u'],
              ...extra,
            },
          );
      final ModelInfo viaAlias = build(<String, dynamic>{
        'type': 'tts',
        'quant': 'Q4_0',
        'context_length': 512,
      });
      final ModelInfo viaLegacy = build(<String, dynamic>{
        'model_type': 'tts',
        'quantization': 'Q4_0',
        'context_length_k': 512,
      });
      expect(viaAlias.type, viaLegacy.type);
      expect(viaAlias.quantization, viaLegacy.quantization);
      expect(viaAlias.contextLengthK, viaLegacy.contextLengthK);
    });

    test('未知 type 回退 llm；priority 缺省由 recommended 推导', () {
      final ModelInfo m = ModelInfo.fromJson(<String, dynamic>{
        'type': 'not_a_type',
        'id': 'x',
        'name': 'n',
        'description': 'd',
        'size_mb': 1,
        'file_name': 'f',
        'download_urls': <String>['u'],
        'recommended': false,
      });
      expect(m.type, ModelType.llm);
      expect(m.priority, ModelPriority.optional);
      expect(m.recommended, isFalse);
    });
  });

  group('下载前确认策略（任务 5，无 connectivity 依赖）', () {
    test('测试环境无原生通道 → 优雅回退 unknown（绝不假报 WiFi）', () async {
      // 真实实现走自研平台通道（Android ConnectivityManager / iOS NWPathMonitor，
      // 见 lib/services/network_type_service.dart，零第三方包）；单测环境没有原生
      // 实现，必须回退 unknown，由策略层按「可能计费」保守处理 —— 否则等价于
      // 在移动网络下静默下载 GB 级模型。
      expect(await detectDownloadNetworkType(), DownloadNetworkType.unknown);
    });

    test('WiFi + 小文件 → 无需确认', () {
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.wifi,
          sizeMb: 20,
        ),
        DownloadConsent.notNeeded,
      );
    });

    test('WiFi + 大文件 → 仅提示体积', () {
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.wifi,
          sizeMb: 1100,
        ),
        DownloadConsent.largeFile,
      );
    });

    test('移动网络 → 必须提示（小文件也不静默）', () {
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.mobile,
          sizeMb: 20,
        ),
        DownloadConsent.meteredOrUnknown,
      );
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.mobile,
          sizeMb: 1100,
        ),
        DownloadConsent.meteredAndLarge,
      );
    });

    test('**unknown 与 mobile 同等对待**（无法探测时绝不静默走流量）', () {
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.unknown,
          sizeMb: 1100,
        ),
        DownloadConsent.meteredAndLarge,
        reason: '探测不可用时按可能计费处理，否则等价于移动网络静默下载 GB 级模型',
      );
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.unknown,
          sizeMb: 10,
        ),
        DownloadConsent.meteredOrUnknown,
      );
    });

    test('阈值边界：300MB 起算大文件', () {
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.wifi,
          sizeMb: kLargeDownloadConfirmMb - 1,
        ),
        DownloadConsent.notNeeded,
      );
      expect(
        evaluateDownloadConsent(
          network: DownloadNetworkType.wifi,
          sizeMb: kLargeDownloadConfirmMb,
        ),
        DownloadConsent.largeFile,
      );
    });

    test('提示文案含模型名与体积，且 GB/MB 自动换算', () {
      final String gb = downloadConsentMessage(
        DownloadConsent.meteredAndLarge,
        modelName: '标准版',
        sizeMb: 1100,
      );
      expect(gb, contains('标准版'));
      expect(gb, contains('1.1GB'));
      expect(gb, contains('移动网络'));

      final String mb = downloadConsentMessage(
        DownloadConsent.largeFile,
        modelName: '轻量版',
        sizeMb: 400,
      );
      expect(mb, contains('400MB'));

      expect(
        downloadConsentMessage(
          DownloadConsent.notNeeded,
          modelName: 'x',
          sizeMb: 1,
        ),
        isEmpty,
      );
    });

    test('「仅 WiFi 下载」待办：仅在探测到 wifi 时才可自动开始', () {
      const WifiOnlyPending p = WifiOnlyPending(
        modelId: 'qwen2.5-1.5b-q4_k_m',
        requestedAt: '2026-09-16T22:00:00',
      );
      expect(p.isEmpty, isFalse);
      expect(p.canStartNow(DownloadNetworkType.wifi), isTrue);
      expect(p.canStartNow(DownloadNetworkType.mobile), isFalse);
      // 探测不可用时**不会**假装能开始（如实反映平台能力缺失）。
      expect(p.canStartNow(DownloadNetworkType.unknown), isFalse);

      const WifiOnlyPending empty = WifiOnlyPending();
      expect(empty.isEmpty, isTrue);
      expect(empty.canStartNow(DownloadNetworkType.wifi), isFalse);
    });

    test('待办记录 JSON 往返', () {
      const WifiOnlyPending p = WifiOnlyPending(
        modelId: 'm',
        requestedAt: 't',
      );
      final WifiOnlyPending back = WifiOnlyPending.fromJson(p.toJson());
      expect(back.modelId, 'm');
      expect(back.requestedAt, 't');
    });
  });
}
