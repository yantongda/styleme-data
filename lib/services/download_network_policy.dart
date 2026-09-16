/// 下载前的网络类型与用户确认策略（**纯逻辑 + 可插拔探测**，零网络）。
enum DownloadNetworkType {
  /// WiFi（不计流量）。
  wifi,

  /// 移动网络（计费）。
  mobile,

  /// 无网络。
  none,

  /// 探测不可用 / 未知。
  unknown,
}

/// 网络类型探测接口（**可插拔**）。
abstract class NetworkTypeProbe {
  /// 当前网络类型。
  Future<DownloadNetworkType> current();
}

/// 默认探测实现：**恒返回 [DownloadNetworkType.unknown]**。
///
/// 为什么恒为 unknown（**必须如实告知使用者**）：项目零网络红线明令禁止引入
/// connectivity 类插件 —— `test/offline_red_line_test.dart` 的 `kNetworkPackages`
/// 含 `'connectivity'`，而该检查是 `yaml.contains('connectivity')`，
/// 因此 `connectivity_plus` 会被判为红线违规。
///
/// 结论：**当前无法区分 WiFi 与移动网络**。接入平台侧能力（Android
/// `ConnectivityManager` / iOS `NWPathMonitor` 的自研 MethodChannel）后，
/// 换成真实实现即可，[evaluateDownloadConsent] 无需改动。
class UnavailableNetworkTypeProbe implements NetworkTypeProbe {
  const UnavailableNetworkTypeProbe();

  @override
  Future<DownloadNetworkType> current() async => DownloadNetworkType.unknown;
}

/// 探测实现注入点（测试注入假实现；未来接入平台能力时替换）。
NetworkTypeProbe networkTypeProbe = const UnavailableNetworkTypeProbe();

/// 探测当前网络类型。
Future<DownloadNetworkType> detectDownloadNetworkType() =>
    networkTypeProbe.current();

/// 「大文件」阈值（MB）：达到即使用户在 WiFi 下也先确认一次。
const int kLargeDownloadConfirmMb = 300;

/// 下载前的确认结论。
enum DownloadConsent {
  /// 无需确认（小文件 + 已知非计费网络）。
  notNeeded,

  /// 可能计费网络（移动网络，或无法探测）→ 必须提示。
  meteredOrUnknown,

  /// 大文件（但网络非计费）→ 提示体积。
  largeFile,

  /// 既可能计费又是大文件 → 最强提示。
  meteredAndLarge,
}

/// 判定是否需要用户确认。
///
/// **保守策略（关键设计决策）**：把 [DownloadNetworkType.unknown] 与
/// [DownloadNetworkType.mobile] **同等对待**。
/// 理由：项目无法探测网络类型，若对 unknown 放行，就等价于「在移动网络下静默
/// 下载 GB 级模型」，直接违反「移动网络必须提示」「不静默下载」两条产品要求。
/// 宁可多问一次，也不冒静默走流量的风险。
DownloadConsent evaluateDownloadConsent({
  required DownloadNetworkType network,
  required int sizeMb,
}) {
  final bool metered = network == DownloadNetworkType.mobile ||
      network == DownloadNetworkType.unknown;
  final bool large = sizeMb >= kLargeDownloadConfirmMb;
  if (metered && large) return DownloadConsent.meteredAndLarge;
  if (metered) return DownloadConsent.meteredOrUnknown;
  if (large) return DownloadConsent.largeFile;
  return DownloadConsent.notNeeded;
}

/// 确认弹窗正文（中文，含体积与「仅 WiFi 下载」选项说明）。
String downloadConsentMessage(
  DownloadConsent consent, {
  required String modelName,
  required int sizeMb,
}) {
  final String size = sizeMb >= 1024
      ? '${(sizeMb / 1024).toStringAsFixed(1)}GB'
      : '${sizeMb}MB';
  switch (consent) {
    case DownloadConsent.notNeeded:
      return '';
    case DownloadConsent.meteredOrUnknown:
      return '当前可能处于移动网络，$modelName（$size）较大，是否继续下载？';
    case DownloadConsent.largeFile:
      return '$modelName 体积为 $size，建议在 WiFi 环境下下载，是否继续？';
    case DownloadConsent.meteredAndLarge:
      return '当前是移动网络，$modelName 体积较大（$size），是否继续？';
  }
}

/// 「仅 WiFi 下载」的待办记录：用户选择等 WiFi 时，把意图**持久化**下来，
/// 待 WiFi 可用（探测实现接入后）再自动开始。
///
/// 当前探测恒为 unknown，因此[canStartNow] 恒为 false —— 这是**如实反映**
/// 平台能力缺失，而不是假装排队能用。UI 应据此提示用户「可稍后在模型管理页
/// 手动开始」，避免给出无法兑现的承诺。
class WifiOnlyPending {
  /// 待下载的模型 id（空串表示无待办）。
  final String modelId;

  /// 用户做出选择的时间（ISO8601）。
  final String requestedAt;

  const WifiOnlyPending({this.modelId = '', this.requestedAt = ''});

  /// 是否无待办。
  bool get isEmpty => modelId.isEmpty;

  /// 现在是否可以开始（需要 WiFi 且探测确实报告 wifi）。
  bool canStartNow(DownloadNetworkType network) =>
      !isEmpty && network == DownloadNetworkType.wifi;

  Map<String, Object?> toJson() => <String, Object?>{
        'model_id': modelId,
        'requested_at': requestedAt,
      };

  static WifiOnlyPending fromJson(Map<Object?, Object?> json) => WifiOnlyPending(
        modelId: (json['model_id'] as String?) ?? '',
        requestedAt: (json['requested_at'] as String?) ?? '',
      );
}
