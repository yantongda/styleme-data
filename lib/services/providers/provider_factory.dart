import '../../core/platform/platform_profile.dart';
import '../../utils/app_log.dart';
import 'asr_provider.dart';
import 'file_provider.dart';
import 'permission_provider.dart';
import 'tts_provider.dart';

/// 能力工厂：**运行时按平台选择实现，业务层只拿接口**。
///
/// 用法：
/// ```dart
/// final AsrProvider asr = ProviderFactory.instance.asr;
/// final bool ok = await asr.startListening(onResult: ...);
/// ```
///
/// 新增平台只需：① 扩展 [AppPlatform]；② 在 [PlatformProfileDetector] 里
/// 补判定；③ 在这里按需换实现。业务代码零改动。
class ProviderFactory {
  ProviderFactory._();

  static final ProviderFactory instance = ProviderFactory._();

  /// 测试用平台画像覆盖（置 null 恢复真实检测）。
  PlatformProfile? profileOverride;

  /// ASR 策略覆盖（置 null 由平台自动决定）。
  AsrPolicy? asrPolicyOverride;

  AsrChain? _asr;
  TtsChain? _tts;
  FileProviderChain? _file;
  PermissionProvider? _permission;

  /// 当前平台画像。
  PlatformProfile get profile =>
      profileOverride ?? PlatformCapabilities.instance.profile;

  /// 语音识别链。
  AsrChain get asr {
    final AsrChain? cached = _asr;
    if (cached != null) return cached;
    final AsrChain c = AsrChain.forProfile(profile);
    final AsrPolicy? forced = asrPolicyOverride;
    if (forced != null && forced != c.policy) {
      return _asr = _rebuildAsr(forced);
    }
    return _asr = c;
  }

  AsrChain _rebuildAsr(AsrPolicy policy) {
    final OfflineAsrProvider o = OfflineAsrProvider();
    final SystemAsrProvider s = SystemAsrProvider(profile: profile);
    final List<AsrProvider> list = <AsrProvider>[];
    if (policy == AsrPolicy.systemFirst) {
      list
        ..add(s)
        ..add(o);
    } else {
      list.add(o);
      if (policy != AsrPolicy.offlineOnly) list.add(s);
    }
    list.add(const TextFallbackAsrProvider());
    AppLog.i('capability', 'ASR 策略被覆盖为 $policy');
    return AsrChain(providers: list, policy: policy);
  }

  /// 语音播报链。
  TtsChain get tts => _tts ??= TtsChain.forProfile(profile);

  /// 文件导入链。
  FileProviderChain get file => _file ??= FileProviderChain.forProfile(profile);

  /// 权限实现。
  PermissionProvider get permission =>
      _permission ??= PlatformPermissionProvider(profile: profile);

  /// 测试用：注入权限实现。
  set permission(PermissionProvider p) => _permission = p;

  /// 清空缓存（平台不会变；仅测试与「强制重载」使用）。
  void reset() {
    _asr = null;
    _tts = null;
    _file = null;
    _permission = null;
  }

  /// 功能可用性矩阵（设置页展示 / 启动日志归档）。
  ///
  /// 每个能力给出三态：`yes` / `degraded`（需降级）/ `no`。
  Map<String, String> availabilityMatrix() {
    final PlatformProfile p = profile;
    final Map<String, String> base =
        PlatformCapabilities.instance.availabilityMatrix(p);
    // 用工厂实际选型补充「降级目标」。
    base['识别主通道'] = p.isHarmonyOS ? 'offline' : 'offline→system';
    base['播报主通道'] = 'neural→system';
    base['导入主通道'] = p.isHarmonyOS ? 'share' : 'scan→saf';
    return base;
  }

  /// 中文摘要（设置页直接展示）。
  String summary() {
    final PlatformProfile p = profile;
    final StringBuffer sb = StringBuffer();
    sb.writeln('平台：${p.label}'
        '${p.huaweiFamily ? '（华为系）' : ''}'
        '${p.hasGms ? ' · 有 GMS' : ' · 无 GMS'}');
    switch (p.backgroundPolicy) {
      case BackgroundPolicy.relaxed:
        sb.writeln('后台：宽松');
        break;
      case BackgroundPolicy.strict:
        sb.writeln('后台：严格（后台音频可能中断）');
        break;
      case BackgroundPolicy.veryStrict:
        sb.writeln('后台：极严格（建议关闭电池优化）');
        break;
    }
    sb.writeln(
        '语音识别：${p.hasSystemAsr ? '系统可用（默认仍走离线）' : '仅离线模型'}');
    sb.writeln('语音播报：${p.hasSystemTts ? '系统可用（默认仍走神经音色）' : '仅离线音色'}');
    sb.writeln('模型导入：${p.isHarmonyOS ? '分享导入优先' : '扫描 / 文件选择器优先'}');
    return sb.toString().trim();
  }

  /// 打印一次矩阵（建议在 `main()` 初始化后调用）。
  void logMatrix() {
    AppLog.i('capability', summary().replaceAll('\n', ' | '));
    availabilityMatrix().forEach((String k, String v) {
      AppLog.i('capability', '能力[$k] = $v');
    });
  }
}
