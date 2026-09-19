import 'package:flutter/material.dart';

import '../services/download_network_policy.dart';
import '../services/wifi_only_queue.dart';

/// 下载前的网络门禁结论。
enum DownloadGate {
  /// 允许开始下载。
  proceed,

  /// 用户选择「仅 WiFi 下载」→ 已写入等待队列，WiFi 可用时自动开始。
  queuedWifiOnly,

  /// 用户取消（本次不下载）。
  cancelled,
}

/// 下载前网络门禁：**先探测网络类型，再按体积决定是否必须征得同意**。
///
/// 三条出口：
/// - WiFi + 小文件（[DownloadConsent.notNeeded]）→ [DownloadGate.proceed]；
/// - 移动网络 / **探测不可用** / 大文件 → 弹「继续下载 / 仅 WiFi 下载 / 取消」；
/// - 选「仅 WiFi 下载」→ 写入 [WifiOnlyQueueService] 待办并返回
///   [DownloadGate.queuedWifiOnly]（连上 WiFi 后由队列自动开始）。
///
/// 设计原则：**绝不静默下载**。移动网络与「探测不可用」同等对待
/// （见 [evaluateDownloadConsent]），避免在计费网络下悄悄下载 GB 级模型。
Future<DownloadGate> confirmDownloadWithNetworkGate(
  BuildContext context, {
  required String modelId,
  required String modelName,
  required int sizeMb,
}) async {
  final DownloadNetworkType network = await detectDownloadNetworkType();
  final DownloadConsent consent = evaluateDownloadConsent(
    network: network,
    sizeMb: sizeMb,
  );
  if (consent == DownloadConsent.notNeeded) return DownloadGate.proceed;
  if (!context.mounted) return DownloadGate.cancelled;

  final _GateChoice? choice = await showDialog<_GateChoice>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext c) => AlertDialog(
      title: const Text('确认下载'),
      content: Text(
        '${downloadConsentMessage(consent, modelName: modelName, sizeMb: sizeMb)}\n\n'
        '选择「仅 WiFi 下载」会加入等待队列，'
        '连上 WiFi 后自动开始，无需再手动操作。',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(c, _GateChoice.cancel),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(c, _GateChoice.wifiOnly),
          child: const Text('仅 WiFi 下载'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, _GateChoice.proceed),
          child: const Text('继续下载'),
        ),
      ],
    ),
  );

  switch (choice) {
    case _GateChoice.proceed:
      return DownloadGate.proceed;
    case _GateChoice.wifiOnly:
      // 真实入队：持久化 + 启动监听（WiFi 可用时自动开始）。
      await WifiOnlyQueueService.instance.enqueue(modelId);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已加入等待队列：连上 WiFi 后将自动开始下载。'),
            duration: Duration(seconds: 3),
          ),
        );
      }
      return DownloadGate.queuedWifiOnly;
    case _GateChoice.cancel:
    case null:
      return DownloadGate.cancelled;
  }
}

/// 弹窗三选一。
enum _GateChoice { proceed, wifiOnly, cancel }
