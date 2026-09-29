import '../../core/platform/platform_profile.dart';
import '../../utils/app_log.dart';
import '../offline_asr_service.dart';
import '../sherpa_asr_service.dart';
import '../voice_service.dart';
import 'capability.dart';

/// 识别结果回调：text 为文本，isFinal=true 表示最终结果。
typedef AsrResultHandler = void Function(String text, bool isFinal);

/// 语音识别能力抽象（**业务层只依赖本接口**）。
///
/// 三个实现：
/// - [OfflineAsrProvider]：端侧 sherpa-onnx，**零网络**，鸿蒙主路径；
/// - [SystemAsrProvider]：平台系统识别（iOS SFSpeech / Android
///   SpeechRecognizer），仅在 [PlatformProfile.hasSystemAsr] 为真时启用；
/// - [TextFallbackAsrProvider]：兜底，不发声只提示「请改用文字输入」。
abstract class AsrProvider {
  /// 实现 id（日志 / 降级轨迹用，如 `asr.offline`）。
  String get id;

  /// 能力来源。
  CapabilityKind get kind;

  /// 是否正在收音。
  bool get isListening;

  /// 当前可用性（含不可用原因）。
  Future<CapabilityAvailability> checkAvailability();

  /// 初始化（幂等）。返回是否可用。
  Future<bool> initialize();

  /// 预热（不申请麦克风权限）。
  Future<void> warmUp();

  /// 开始聆听。返回是否成功开始。
  Future<bool> startListening({required AsrResultHandler onResult});

  /// 持续聆听（远场 / 试衣镜）。
  Future<bool> startContinuousListening({required AsrResultHandler onResult});

  /// 停止聆听并返回最终文本。
  Future<String> stopListening();

  /// 取消并丢弃结果。
  Future<void> cancelListening();
}

/// 离线识别实现（sherpa-onnx，零网络）。
class OfflineAsrProvider implements AsrProvider {
  /// 可注入后端（单测用）。
  final SherpaAsrService backend;

  /// 模型目录解析函数（单测可替换）。
  final Future<String?> Function() modelDirResolver;

  OfflineAsrProvider({SherpaAsrService? backend, Future<String?> Function()? modelDirResolver})
      : backend = backend ?? SherpaAsrService.instance,
        modelDirResolver =
            modelDirResolver ?? OfflineAsrService.instance.asrModelDirectory;

  @override
  String get id => 'asr.offline';

  @override
  CapabilityKind get kind => CapabilityKind.offline;

  @override
  bool get isListening => backend.isListening;

  @override
  Future<CapabilityAvailability> checkAvailability() async {
    if (backend.isModelLoaded) {
      return const CapabilityAvailability.yes();
    }
    final String? dir = await modelDirResolver();
    if (dir == null) {
      return const CapabilityAvailability.no('离线模型未下载');
    }
    if (!backend.loadModel(dir)) {
      return const CapabilityAvailability.no('离线模型加载失败');
    }
    return const CapabilityAvailability.yes();
  }

  @override
  Future<bool> initialize() => checkAvailability().then((CapabilityAvailability a) {
        AppLog.i('asr', '$id 初始化 → $a');
        return a.available;
      });

  @override
  Future<void> warmUp() async {
    await checkAvailability();
  }

  @override
  Future<bool> startListening({required AsrResultHandler onResult}) =>
      backend.startListening(onResult: onResult);

  @override
  Future<bool> startContinuousListening({required AsrResultHandler onResult}) =>
      backend.startListening(onResult: onResult);

  @override
  Future<String> stopListening() => backend.stopListening();

  @override
  Future<void> cancelListening() => backend.cancel();
}

/// 系统原生识别实现（iOS / 标准 Android）。
///
/// **鸿蒙自动禁用**：[PlatformProfile.hasSystemAsr] 为 false 时
/// [checkAvailability] 直接返回不可用，链会跳过它，避免「点了没反应」。
class SystemAsrProvider implements AsrProvider {
  /// 可注入后端（单测用）。
  final VoiceService backend;

  /// 平台画像（决定是否启用）。
  final PlatformProfile profile;

  SystemAsrProvider({VoiceService? backend, PlatformProfile? profile})
      : backend = backend ?? VoiceService.instance,
        profile = profile ?? PlatformCapabilities.instance.profile;

  @override
  String get id => 'asr.system';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  bool get isListening => backend.isListening;

  @override
  Future<CapabilityAvailability> checkAvailability() async {
    if (!profile.hasSystemAsr) {
      return CapabilityAvailability.no('${profile.label} 无系统识别能力');
    }
    return const CapabilityAvailability.yes();
  }

  @override
  Future<bool> initialize() async {
    final CapabilityAvailability a = await checkAvailability();
    if (!a.available) {
      AppLog.i('asr', '$id 跳过初始化 → ${a.reason}');
      return false;
    }
    final bool ok = await backend.initialize();
    AppLog.i('asr', '$id 初始化 → ${ok ? '可用' : '不可用'}');
    return ok;
  }

  @override
  Future<void> warmUp() => backend.warmUpAsr();

  @override
  Future<bool> startListening({required AsrResultHandler onResult}) async {
    final CapabilityAvailability a = await checkAvailability();
    if (!a.available) return false;
    return backend.startListening(onResult: onResult);
  }

  @override
  Future<bool> startContinuousListening({required AsrResultHandler onResult}) {
    return backend.startContinuousListening(onResult: onResult);
  }

  @override
  Future<String> stopListening() => backend.stopListening();

  @override
  Future<void> cancelListening() => backend.cancelListening();
}

/// 文本输入兜底：不提供识别能力，但**永远「可用」**，让上层能明确
/// 「应当展示输入框」而不是吞掉点击。
class TextFallbackAsrProvider implements AsrProvider {
  const TextFallbackAsrProvider();

  @override
  String get id => 'asr.text';

  @override
  CapabilityKind get kind => CapabilityKind.fallback;

  @override
  bool get isListening => false;

  @override
  Future<CapabilityAvailability> checkAvailability() async =>
      const CapabilityAvailability.yes();

  @override
  Future<bool> initialize() async => true;

  @override
  Future<void> warmUp() async {}

  @override
  Future<bool> startListening({required AsrResultHandler onResult}) async {
    AppLog.i('asr', '走兜底：提示用户改用文字输入');
    onResult('', true);
    return false;
  }

  @override
  Future<bool> startContinuousListening({required AsrResultHandler onResult}) =>
      startListening(onResult: onResult);

  @override
  Future<String> stopListening() async => '';

  @override
  Future<void> cancelListening() async {}
}

/// ASR 选型策略。
enum AsrPolicy {
  /// 离线优先：有离线模型就用离线；没有再退系统；都没有退文本。
  ///
  /// **本项目默认**，理由：零网络隐私红线——Android 系统识别在多数国产 ROM
  /// 上会把音频上传云端，与「纯本地」定位冲突。
  offlineFirst,

  /// 系统优先：iOS / 标准 Android 想省模型体积时可选（需业务显式配置）。
  systemFirst,

  /// 仅离线：华为鸿蒙（无 GMS，系统识别不可用）。
  offlineOnly,
}

/// ASR 降级链：系统 ASR / 离线 ASR / 文本输入，逐级降级并全程记日志。
class AsrChain extends CapabilityChain<AsrProvider> implements AsrProvider {
  /// 候选实现（顺序由 [policy] 决定，兜底恒在最后）。
  @override
  final List<AsrProvider> providers;

  /// 选型策略。
  final AsrPolicy policy;

  AsrChain({required this.providers, required this.policy});

  /// 按策略组装候选顺序。
  factory AsrChain.forProfile(
    PlatformProfile profile, {
    OfflineAsrProvider? offline,
    SystemAsrProvider? system,
  }) {
    final OfflineAsrProvider o = offline ?? OfflineAsrProvider();
    final SystemAsrProvider s = system ?? SystemAsrProvider(profile: profile);
    final AsrPolicy policy = profile.isHarmonyOS
        ? AsrPolicy.offlineOnly
        : AsrPolicy.offlineFirst;
    final List<AsrProvider> list = <AsrProvider>[];
    if (policy == AsrPolicy.systemFirst) {
      list
        ..add(s)
        ..add(o);
    } else {
      list.add(o);
      if (policy != AsrPolicy.offlineOnly) {
        list.add(s);
      }
    }
    list.add(const TextFallbackAsrProvider());
    return AsrChain(providers: list, policy: policy);
  }

  @override
  String get logTag => 'asr';

  @override
  String get id => 'asr.chain';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  String idOf(AsrProvider provider) => provider.id;

  @override
  Future<CapabilityAvailability> availabilityOf(AsrProvider provider) =>
      provider.checkAvailability();

  @override
  bool get isListening =>
      providers.any((AsrProvider p) => p.isListening);

  @override
  Future<CapabilityAvailability> checkAvailability() async {
    final AsrProvider? p = await firstAvailable(action: '识别能力检查');
    if (p == null) return const CapabilityAvailability.no('无可用识别能力');
    return const CapabilityAvailability.yes();
  }

  /// 初始化：逐个尝试，首个成功即停。
  Future<CapabilityResult<bool>> initializeChain() async {
    final List<String> trail = <String>[];
    for (final AsrProvider p in providers) {
      final bool ok = await p.initialize();
      note(trail, p.id, ok, ok ? '就绪' : '不可用');
      if (ok) return CapabilityResult<bool>.success(true, p.id, trail);
    }
    return CapabilityResult<bool>.failure(trail, '无可用的语音识别能力');
  }

  @override
  Future<bool> initialize() =>
      initializeChain().then((CapabilityResult<bool> r) => r.ok);

  @override
  Future<void> warmUp() async {
    final AsrProvider? p = await firstAvailable(action: '预热');
    await p?.warmUp();
  }

  /// 开始聆听：逐级尝试，首个「真的开始收音」者胜出。
  Future<CapabilityResult<bool>> startListeningChain({
    required AsrResultHandler onResult,
    bool continuous = false,
  }) async {
    final List<String> trail = <String>[];
    for (final AsrProvider p in providers) {
      final CapabilityAvailability a = await p.checkAvailability();
      if (!a.available) {
        note(trail, p.id, false, a.reason ?? '不可用');
        continue;
      }
      final bool started = continuous
          ? await p.startContinuousListening(onResult: onResult)
          : await p.startListening(onResult: onResult);
      note(trail, p.id, started, started ? '已开始收音' : '启动失败');
      if (started) {
        return CapabilityResult<bool>.success(true, p.id, trail);
      }
    }
    return CapabilityResult<bool>.failure(trail, '语音识别不可用，请改用文字输入');
  }

  @override
  Future<bool> startListening({required AsrResultHandler onResult}) =>
      startListeningChain(onResult: onResult)
          .then((CapabilityResult<bool> r) => r.ok);

  @override
  Future<bool> startContinuousListening({required AsrResultHandler onResult}) =>
      startListeningChain(onResult: onResult, continuous: true)
          .then((CapabilityResult<bool> r) => r.ok);

  @override
  Future<String> stopListening() async {
    for (final AsrProvider p in providers) {
      if (p.isListening) return p.stopListening();
    }
    return '';
  }

  @override
  Future<void> cancelListening() async {
    for (final AsrProvider p in providers) {
      if (p.isListening) {
        await p.cancelListening();
        return;
      }
    }
  }
}
