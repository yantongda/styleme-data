import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel;

import 'download_network_policy.dart';

/// 平台网络类型探测（**自研 MethodChannel：零第三方包、零网络请求**）。
///
/// 为什么不用 `connectivity_plus`：项目零网络红线明令禁止 connectivity 类插件
/// （`test/offline_red_line_test.dart` 的 `kNetworkPackages` 含 `'connectivity'`），
/// 因此这里直接调用系统能力：
/// - **Android**：`ConnectivityManager` + `NetworkCapabilities`
///   （TRANSPORT_WIFI / TRANSPORT_CELLULAR；需 `ACCESS_NETWORK_STATE` 普通权限，
///   无运行时弹窗、不涉及用户数据）；
/// - **iOS**：`NWPathMonitor`（Network.framework，`usesInterfaceType`）。
///
/// 通道不可用（单元测试环境 / 原生未注册 / 超时 / 异常）时**一律回退
/// [DownloadNetworkType.unknown]**，交由 [evaluateDownloadConsent] 按「可能计费」
/// 处理 —— 宁可多问一次，也绝不静默走流量。
class PlatformNetworkTypeProbe implements NetworkTypeProbe {
  const PlatformNetworkTypeProbe({this.timeout = const Duration(seconds: 2)});

  /// 原生通道名（与 MainActivity.kt / AppDelegate.swift 一致）。
  static const MethodChannel channel = MethodChannel('styleme.network');

  /// 单次查询超时。原生侧正常为毫秒级；超时按未知处理，避免卡住下载按钮。
  final Duration timeout;

  @override
  Future<DownloadNetworkType> current() async {
    try {
      final String? raw = await channel
          .invokeMethod<String>('currentNetworkType')
          .timeout(timeout);
      final DownloadNetworkType type = parseNetworkType(raw);
      // 真机验证可观测性：`adb logcat | grep '\[NET\]'`。
      debugPrint('[NET] raw=$raw type=${type.name}');
      return type;
    } catch (e) {
      debugPrint('[NET] probe failed ($e) -> unknown');
      return DownloadNetworkType.unknown;
    }
  }
}

/// 原生返回值 → 网络类型（纯函数，便于单测）。
///
/// 原生约定：`wifi` / `mobile` / `none`；其余（含 null、空串、未识别）→ unknown。
DownloadNetworkType parseNetworkType(String? raw) {
  switch ((raw ?? '').toLowerCase().trim()) {
    case 'wifi':
      return DownloadNetworkType.wifi;
    case 'mobile':
      return DownloadNetworkType.mobile;
    case 'none':
      return DownloadNetworkType.none;
    default:
      return DownloadNetworkType.unknown;
  }
}

/// 安装平台探测实现（在 [main] 启动时调用一次）。
///
/// 保持显式装配的原因：避免 `download_network_policy.dart` 反向依赖本文件形成
/// 循环导入；同时在单元测试里默认探测仍为 unknown（无原生通道），行为确定。
void installPlatformNetworkTypeProbe() {
  networkTypeProbe = const PlatformNetworkTypeProbe();
}
