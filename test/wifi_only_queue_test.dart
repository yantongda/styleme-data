import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/services/download_network_policy.dart';
import 'package:styleme/services/wifi_only_queue.dart';

/// 假探测实现（测试注入；真实实现走平台通道）。
class _FakeProbe implements NetworkTypeProbe {
  _FakeProbe(this.type);
  DownloadNetworkType type;

  @override
  Future<DownloadNetworkType> current() async => type;
}

/// 「仅 WiFi 下载」等待队列测试。
///
/// 关键语义（都是产品承诺，必须可验证）：
/// - 用户选「仅 WiFi」→ 意图**持久化**，不能只存在内存里；
/// - 非 WiFi（含探测不可用）时**绝不**假装能开始；
/// - 探测到 WiFi → 清除待办并回调自动开始，只触发一次。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeProbe probe;
  late WifiOnlyQueueService queue;
  late List<String> started;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    probe = _FakeProbe(DownloadNetworkType.unknown);
    networkTypeProbe = probe;
    queue = WifiOnlyQueueService.instance;
    queue.stopWatcher();
    queue.lastAutoStartNotice = '';
    started = <String>[];
    queue.onWifiAvailable = (String id) async => started.add(id);
  });

  tearDown(() {
    queue.stopWatcher();
    queue.onWifiAvailable = null;
    queue.lastAutoStartNotice = '';
    networkTypeProbe = const UnavailableNetworkTypeProbe();
  });

  group('入队 / 出队', () {
    test('初始无待办', () async {
      expect((await queue.pending()).isEmpty, isTrue);
      expect(await queue.hasPending, isFalse);
    });

    test('入队后待办持久化（含模型 id 与时间戳）', () async {
      await queue.enqueue('qwen2.5-1.5b-q4_k_m');
      final WifiOnlyPending p = await queue.pending();
      expect(p.modelId, 'qwen2.5-1.5b-q4_k_m');
      expect(p.requestedAt, isNotEmpty);
      expect(await queue.hasPending, isTrue);
      // 新实例（同一持久化后端）也能读到 → 进程重启不丢意图。
      expect(
        (await WifiOnlyQueueService.instance.pending()).modelId,
        'qwen2.5-1.5b-q4_k_m',
      );
    });

    test('空 id 不入队（避免无意义待办）', () async {
      await queue.enqueue('');
      expect(await queue.hasPending, isFalse);
    });

    test('clear 清空待办', () async {
      await queue.enqueue('m1');
      await queue.clear();
      expect(await queue.hasPending, isFalse);
      expect(queue.lastAutoStartNotice, isEmpty);
    });
  });

  group('自动开始时机（核心承诺）', () {
    test('移动网络：不开始、待办保留', () async {
      probe.type = DownloadNetworkType.mobile;
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isFalse);
      expect(started, isEmpty);
      expect(await queue.hasPending, isTrue, reason: '等 WiFi 的意图不能丢');
    });

    test('探测不可用（unknown）：不假装能开始', () async {
      probe.type = DownloadNetworkType.unknown;
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isFalse);
      expect(started, isEmpty);
      expect(await queue.hasPending, isTrue);
    });

    test('无网络：等待', () async {
      probe.type = DownloadNetworkType.none;
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isFalse);
      expect(started, isEmpty);
    });

    test('WiFi 可用：回调自动开始 + 清除待办 + 记录提示', () async {
      probe.type = DownloadNetworkType.wifi;
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isTrue);
      expect(started, <String>['m1']);
      expect(await queue.hasPending, isFalse, reason: '触发后不应重复下载');
      expect(queue.lastAutoStartNotice, contains('WiFi'));
    });

    test('已开始过则不再重复触发', () async {
      probe.type = DownloadNetworkType.wifi;
      await queue.enqueue('m1');
      await queue.checkNow();
      expect(await queue.checkNow(), isFalse);
      expect(started, hasLength(1));
    });

    test('无待办时：不触发且自动停表', () async {
      expect(await queue.checkNow(), isFalse);
      expect(started, isEmpty);
    });

    test('未注入回调时：保持待办（等 Provider 就绪后再触发）', () async {
      probe.type = DownloadNetworkType.wifi;
      queue.onWifiAvailable = null;
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isFalse);
      expect(await queue.hasPending, isTrue);
    });

    test('回调抛异常：待办已清但提示失败原因（不静默）', () async {
      probe.type = DownloadNetworkType.wifi;
      queue.onWifiAvailable = (String id) async => throw StateError('boom');
      await queue.enqueue('m1');
      expect(await queue.checkNow(), isFalse);
      expect(queue.lastAutoStartNotice, contains('失败'));
    });
  });

  group('监听器生命周期', () {
    test('startWatcher 幂等；stopWatcher 可停', () {
      expect(queue.watching, isFalse);
      queue.startWatcher();
      expect(queue.watching, isTrue);
      queue.startWatcher();
      expect(queue.watching, isTrue, reason: '重复启动不应产生多个定时器');
      queue.stopWatcher();
      expect(queue.watching, isFalse);
    });

    test('入队即启动监听（用户无需再手动操作）', () async {
      queue.stopWatcher();
      await queue.enqueue('m1');
      expect(queue.watching, isTrue);
    });
  });
}
