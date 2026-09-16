import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_utils.dart';
import 'responsive.dart';

/// 性能模式（用户可在设置中选择）。
///
/// - [auto]：按设备检测结果自动选择（默认，推荐）；
/// - [highQuality]：强制高质量（即便低端设备也尝试启用 LLM/声纹，可能卡顿）；
/// - [lowResource]：强制省资源（跳过 LLM 与声纹，组合预览用平铺）。
enum PerformanceMode {
  /// 自动（按设备等级）。
  auto,

  /// 高质量（强制启用全部能力）。
  highQuality,

  /// 省资源（强制降级）。
  lowResource,
}

/// 性能模式可读中文名。
const Map<PerformanceMode, String> kPerformanceModeLabels =
    <PerformanceMode, String>{
  PerformanceMode.auto: '自动',
  PerformanceMode.highQuality: '高质量',
  PerformanceMode.lowResource: '省资源',
};

/// 性能模式说明（设置页效果差异提示）。
const Map<PerformanceMode, String> kPerformanceModeHints =
    <PerformanceMode, String>{
  PerformanceMode.auto: '根据设备性能自动选择，日常使用无感知。',
  PerformanceMode.highQuality: '启用本地 AI 模型与声纹验证，效果最佳，但低端设备可能卡顿或耗电增加。',
  PerformanceMode.lowResource: '跳过 AI 模型与声纹，组合预览用平铺图，最省电省内存，适合老设备。',
};

/// 设备等级中文名（设置页 / 档案页展示）。
const Map<DeviceTier, String> kDeviceTierLabels = <DeviceTier, String>{
  DeviceTier.high: '高性能',
  DeviceTier.medium: '中端',
  DeviceTier.low: '低端',
};

/// 性能设置（全局单例 + ChangeNotifier，供 Riverpod 监听）。
///
/// 同时被 UI（[performanceProvider]）与非 Riverpod 代码（推荐引擎、模型管理器、
/// 语音服务）读取，采用与 [ModelManager] 一致的单例 + ChangeNotifier 模式。
///
/// 状态：
/// - [mode]：用户选择的性能模式（默认 [PerformanceMode.auto]，持久化）；
/// - [detectedTier]：启动检测到的设备等级（[PerformanceMode.auto] 时生效）；
/// - [effectiveTier]：最终生效等级（[mode] 覆盖 [detectedTier]）。
class PerformanceSettings extends ChangeNotifier {
  PerformanceSettings._();

  /// 全局唯一实例。
  static final PerformanceSettings instance = PerformanceSettings._();

  static const String _kPrefKey = 'performance_mode';

  PerformanceMode _mode = PerformanceMode.auto;
  DeviceTier _detectedTier = DeviceTier.medium;
  DeviceProfile? _profile;
  bool _initialized = false;

  /// 用户选择的性能模式。
  PerformanceMode get mode => _mode;

  /// 启动检测到的设备等级。
  DeviceTier get detectedTier => _detectedTier;

  /// 检测到的设备画像（展示用，可能为 null 直至 [init] 完成）。
  DeviceProfile? get profile => _profile;

  /// 是否已初始化（检测 + 读取持久化完成）。
  bool get initialized => _initialized;

  /// 最终生效的设备等级：
  /// - [PerformanceMode.auto] → [detectedTier]；
  /// - [PerformanceMode.highQuality] → [DeviceTier.high]；
  /// - [PerformanceMode.lowResource] → [DeviceTier.low]。
  DeviceTier get effectiveTier {
    switch (_mode) {
      case PerformanceMode.highQuality:
        return DeviceTier.high;
      case PerformanceMode.lowResource:
        return DeviceTier.low;
      case PerformanceMode.auto:
        return _detectedTier;
    }
  }

  /// 组合预览策略（由 [effectiveTier] 推导）。
  PreviewStrategy get previewStrategy =>
      previewStrategyForTier(effectiveTier);

  /// 是否使用本地 LLM 推荐：low 等级跳过（走规则引擎）。
  bool get useLocalLlm => effectiveTier != DeviceTier.low;

  /// 是否启用声纹锁定：low 等级跳过（仅按住说话）。
  bool get enableVoiceprint => effectiveTier != DeviceTier.low;

  /// 语音识别置信度阈值：high/medium 较严格（0.6），low 放宽（0.4）。
  /// 当前 speech_to_text 不直接暴露置信度，[VoiceService.acceptsResult]
  /// 据此决定采纳门槛（low 接受更短/更不确定的结果）。
  double get asrConfidenceThreshold =>
      effectiveTier == DeviceTier.low ? 0.4 : 0.6;

  /// 初始化：检测设备 → 读取持久化模式。幂等，重复调用安全（并发也只跑一次）。
  Future<void> init() async {
    if (_initialized) return;
    // 标记初始化中，避免并发重复检测。
    _initialized = true;
    try {
      _profile = await DeviceUtils.detect();
      _detectedTier = _profile!.tier;
    } catch (_) {
      // 检测异常：保留默认 medium，不影响启动。
    }
    await _loadPersisted();
    notifyListeners();
  }

  /// 读取持久化的性能模式（失败静默回退默认 auto）。
  Future<void> _loadPersisted() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? v = prefs.getString(_kPrefKey);
      if (v != null) {
        for (final PerformanceMode m in PerformanceMode.values) {
          if (m.name == v) {
            _mode = m;
            break;
          }
        }
      }
    } catch (_) {
      // 存储不可用时忽略。
    }
  }

  /// 设置并持久化性能模式。
  Future<void> setMode(PerformanceMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPrefKey, mode.name);
    } catch (_) {
      // 持久化失败不影响本次会话生效。
    }
  }

  /// 全局单例：生命周期与进程一致，不被 Riverpod [ChangeNotifierProvider]
  /// 在 ProviderScope 卸载时销毁（否则会导致「used after being disposed」，
  /// 且后续测试/页面无法复用）。进程退出由系统回收资源，无需手动释放。
  @override
  // ignore: must_call_super
  void dispose() {}
}

/// Riverpod 提供者：暴露 [PerformanceSettings] 以监听模式/等级变化。
final ChangeNotifierProvider<PerformanceSettings> performanceProvider =
    ChangeNotifierProvider<PerformanceSettings>(
  (Ref ref) => PerformanceSettings.instance,
);

/// 派生：最终生效设备等级。
final Provider<DeviceTier> effectiveTierProvider = Provider<DeviceTier>(
  (Ref ref) => ref.watch(performanceProvider).effectiveTier,
);

/// 派生：组合预览策略。
final Provider<PreviewStrategy> previewStrategyProvider =
    Provider<PreviewStrategy>(
  (Ref ref) => ref.watch(performanceProvider).previewStrategy,
);

/// 派生：是否使用本地 LLM 推荐。
final Provider<bool> useLocalLlmProvider = Provider<bool>(
  (Ref ref) => ref.watch(performanceProvider).useLocalLlm,
);

/// 派生：是否启用声纹锁定。
final Provider<bool> enableVoiceprintProvider = Provider<bool>(
  (Ref ref) => ref.watch(performanceProvider).enableVoiceprint,
);

/// 派生：语音识别置信度阈值。
final Provider<double> asrConfidenceThresholdProvider = Provider<double>(
  (Ref ref) => ref.watch(performanceProvider).asrConfidenceThreshold,
);
