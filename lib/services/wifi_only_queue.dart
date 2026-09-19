import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import 'download_network_policy.dart';

/// 「仅 WiFi 下载」等待队列（**用户显式选择，绝不静默下载**）。
///
/// 用户在大文件 / 移动网络确认弹窗里选「仅 WiFi 下载」时，把待下载模型的 id
/// 持久化到本地；[startWatcher] 周期性查询网络类型（走
/// [detectDownloadNetworkType]，纯系统调用、**零流量**），一旦检测到 WiFi 即回
/// 调 [onWifiAvailable] 自动开始下载，并清除待办。
///
/// 隐私：只保存模型 id 与时间戳（无任何用户数据）；网络探测不产生请求。
class WifiOnlyQueueService {
  WifiOnlyQueueService._();

  /// 全局单例。
  static final WifiOnlyQueueService instance = WifiOnlyQueueService._();

  /// 待下载模型 id 的持久化键。
  static const String kModelIdKey = 'wifi_only_pending_model_id';

  /// 入队时间的持久化键。
  static const String kRequestedAtKey = 'wifi_only_pending_at';

  /// 轮询间隔：30s（探测为本地系统调用，开销可忽略；不产生任何流量）。
  static const Duration kPollInterval = Duration(seconds: 30);

  Timer? _timer;

  /// WiFi 可用时的回调（由 ModelProvider 注入：按 id 找模型并开始下载）。
  Future<void> Function(String modelId)? onWifiAvailable;

  /// 最近一次自动开始的提示文案（供 UI 展示；空串表示无）。
  String lastAutoStartNotice = '';

  /// 读取待办（无记录 / 读取异常均返回空待办）。
  Future<WifiOnlyPending> pending() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return WifiOnlyPending(
        modelId: prefs.getString(kModelIdKey) ?? '',
        requestedAt: prefs.getString(kRequestedAtKey) ?? '',
      );
    } catch (_) {
      return const WifiOnlyPending();
    }
  }

  /// 是否存在待办。
  Future<bool> get hasPending async => !(await pending()).isEmpty;

  /// 入队（用户选「仅 WiFi 下载」时调用）。空 id 不入队。
  ///
  /// 入队后立即启动监听，用户无需再回模型管理页操作。
  Future<void> enqueue(String modelId) async {
    if (modelId.isEmpty) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(kModelIdKey, modelId);
      await prefs.setString(kRequestedAtKey, DateTime.now().toIso8601String());
    } catch (_) {
      // 持久化失败：本次会话内仍可自动开始（下面 startWatcher 读不到记录时会
      // 立即停止），不影响主流程。
    }
    debugPrint('[WIFI-QUEUE] enqueued model=$modelId');
    startWatcher();
  }

  /// 出队（自动开始成功后 / 用户放弃排队时调用）。
  Future<void> clear() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(kModelIdKey);
      await prefs.remove(kRequestedAtKey);
    } catch (_) {}
    lastAutoStartNotice = '';
  }

  /// 启动监听（**幂等**）：已启动则直接返回。
  void startWatcher() {
    _timer ??= Timer.periodic(kPollInterval, (_) => unawaited(checkNow()));
  }

  /// 停止监听。
  void stopWatcher() {
    _timer?.cancel();
    _timer = null;
  }

  /// 是否正在监听（测试观察用）。
  bool get watching => _timer != null;

  /// 立即检查一次（定时器 tick / 应用回到前台 / 单测直接调用）。
  ///
  /// 逻辑：
  /// 1. 无待办 → 停表并返回 false；
  /// 2. 当前不是 WiFi → 继续等待（**不假装能开始**）；
  /// 3. 是 WiFi 且已注入回调 → 清除待办并回调（自动开始下载）。
  ///
  /// 返回是否真的触发了自动下载。
  Future<bool> checkNow() async {
    final WifiOnlyPending p = await pending();
    if (p.isEmpty) {
      stopWatcher();
      return false;
    }
    final DownloadNetworkType network = await detectDownloadNetworkType();
    debugPrint('[WIFI-QUEUE] check net=${network.name} '
        'pending=${p.modelId} canStart=${p.canStartNow(network)}');
    if (!p.canStartNow(network)) return false;

    final Future<void> Function(String)? handler = onWifiAvailable;
    if (handler == null) return false;

    await clear();
    try {
      debugPrint('[WIFI-QUEUE] auto-start model=${p.modelId} (wifi ready)');
      await handler(p.modelId);
      lastAutoStartNotice = '已连接 WiFi，正在自动下载模型…';
      return true;
    } catch (e) {
      lastAutoStartNotice = 'WiFi 已连接，但自动下载失败：$e';
      return false;
    }
  }
}
