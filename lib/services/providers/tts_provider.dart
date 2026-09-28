import '../../core/platform/platform_profile.dart';
import '../../utils/app_log.dart';
import '../piper_tts_service.dart';
import '../tts_dispatcher.dart' show TtsOutputChannel, TtsSpeakResult;
import '../voice_service.dart';
import 'capability.dart';

/// 语音播报能力抽象（**业务层只依赖本接口**）。
///
/// 三个实现，逐级降级：**神经音色 → 系统 TTS → 文字显示**。
/// 每个 [speak] 都返回 [TtsSpeakResult]，调用方只需看 `spoken` 决定
/// 是否要把文本显示在气泡里。
abstract class TtsProvider {
  /// 实现 id（如 `tts.neural`）。
  String get id;

  /// 能力来源。
  CapabilityKind get kind;

  /// 当前可用性（含原因）。
  Future<CapabilityAvailability> checkAvailability();

  /// 初始化（幂等）。
  Future<bool> initialize();

  /// 播报；返回是否真的发声。
  Future<TtsSpeakResult> speak(String text);

  /// 停止播报。
  Future<void> stop();
}

/// 离线神经音色（sherpa-onnx / Piper，语音包体系）。
class NeuralTtsProvider implements TtsProvider {
  /// 可注入后端。
  final PiperTtsService backend;

  NeuralTtsProvider({PiperTtsService? backend})
      : backend = backend ?? PiperTtsService.instance;

  @override
  String get id => 'tts.neural';

  @override
  CapabilityKind get kind => CapabilityKind.offline;

  @override
  Future<CapabilityAvailability> checkAvailability() async =>
      backend.isNeuralReady
          ? const CapabilityAvailability.yes()
          : const CapabilityAvailability.no('神经音色模型未就绪');

  @override
  Future<bool> initialize() =>
      checkAvailability().then((CapabilityAvailability a) => a.available);

  @override
  Future<TtsSpeakResult> speak(String text) async {
    final String content = text.trim();
    if (content.isEmpty) {
      return TtsSpeakResult(
        spoken: false,
        channel: TtsOutputChannel.textOnly,
        text: content,
      );
    }
    // ⚠️ 必须如实报告「是否真的通过神经通道发声」：
    // 旧实现无条件返回 spoken=true，导致「神经合成失败/MediaPlayer 播放失败
    // 回退到无声的系统 TTS」也被当成「已发声」，真机「测试播报显示已发声
    // 但没听到」（2026-09-28 华为 Pura 70 Pro+）。
    // speakNeural 只走神经、不回退，返回真实的「合成 + 播放」结果，
    // 让 [TtsChain.speakChain] 能据此继续降级到 system / text。
    final bool spoken = await backend.speakNeural(content);
    return TtsSpeakResult(
      spoken: spoken,
      channel: TtsOutputChannel.neural,
      text: content,
    );
  }

  @override
  Future<void> stop() => backend.stop();
}

/// 系统 TTS（iOS AVSpeechSynthesizer / Android flutter_tts）。
///
/// 鸿蒙上 [PlatformProfile.hasSystemTts] 为 false → 自动跳过（华为 TTS
/// 表现不稳定，直接走离线避免出现「点了播报没声音」）。
class SystemTtsProvider implements TtsProvider {
  /// 可注入后端。
  final VoiceService backend;

  /// 平台画像。
  final PlatformProfile profile;

  SystemTtsProvider({VoiceService? backend, PlatformProfile? profile})
      : backend = backend ?? VoiceService.instance,
        profile = profile ?? PlatformCapabilities.instance.profile;

  @override
  String get id => 'tts.system';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  Future<CapabilityAvailability> checkAvailability() async {
    if (!profile.hasSystemTts) {
      return CapabilityAvailability.no('${profile.label} 系统 TTS 不稳定/不可用');
    }
    if (!backend.isTtsReady) {
      await backend.ensureTtsReady();
    }
    return backend.isTtsReady
        ? const CapabilityAvailability.yes()
        : const CapabilityAvailability.no('系统 TTS 引擎未就绪');
  }

  @override
  Future<bool> initialize() =>
      checkAvailability().then((CapabilityAvailability a) => a.available);

  @override
  Future<TtsSpeakResult> speak(String text) async {
    final String content = text.trim();
    if (content.isEmpty) {
      return TtsSpeakResult(
        spoken: false,
        channel: TtsOutputChannel.textOnly,
        text: content,
      );
    }
    await backend.speak(content);
    return TtsSpeakResult(
      spoken: true,
      channel: TtsOutputChannel.system,
      text: content,
    );
  }

  @override
  Future<void> stop() async => backend.stopSpeaking();
}

/// 文字显示兜底：**永远可用**，明确告知调用方「用气泡展示文本」。
class TextOnlyTtsProvider implements TtsProvider {
  const TextOnlyTtsProvider();

  @override
  String get id => 'tts.text';

  @override
  CapabilityKind get kind => CapabilityKind.fallback;

  @override
  Future<CapabilityAvailability> checkAvailability() async =>
      const CapabilityAvailability.yes();

  @override
  Future<bool> initialize() async => true;

  @override
  Future<TtsSpeakResult> speak(String text) {
    final String content = text.trim();
    AppLog.i('tts', '兜底：无声卡/无 TTS → 文字显示「${content.length} 字」');
    return Future<TtsSpeakResult>.value(TtsSpeakResult(
      spoken: false,
      channel: TtsOutputChannel.textOnly,
      text: content,
    ));
  }

  @override
  Future<void> stop() async {}
}

/// TTS 降级链：神经音色 → 系统 TTS → 文字显示。
class TtsChain extends CapabilityChain<TtsProvider> implements TtsProvider {
  /// 候选实现（兜底恒在最后）。
  @override
  final List<TtsProvider> providers;

  TtsChain({required this.providers});

  /// 按平台组装。
  factory TtsChain.forProfile(
    PlatformProfile profile, {
    NeuralTtsProvider? neural,
    SystemTtsProvider? system,
  }) =>
      TtsChain(providers: <TtsProvider>[
        neural ?? NeuralTtsProvider(),
        system ?? SystemTtsProvider(profile: profile),
        const TextOnlyTtsProvider(),
      ]);

  @override
  String get logTag => 'tts';

  @override
  String get id => 'tts.chain';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  String idOf(TtsProvider provider) => provider.id;

  @override
  Future<CapabilityAvailability> availabilityOf(TtsProvider provider) =>
      provider.checkAvailability();

  @override
  Future<CapabilityAvailability> checkAvailability() async {
    for (final TtsProvider p in providers) {
      final CapabilityAvailability a = await p.checkAvailability();
      if (a.available) return a;
    }
    return const CapabilityAvailability.no('无可用播报能力');
  }

  @override
  Future<bool> initialize() =>
      checkAvailability().then((CapabilityAvailability a) => a.available);

  /// 播报：逐级尝试，返回首个「真的发声」的结果；全失败则文字兜底。
  Future<CapabilityResult<TtsSpeakResult>> speakChain(String text) async {
    final String content = text.trim();
    if (content.isEmpty) {
      return CapabilityResult<TtsSpeakResult>.success(
        TtsSpeakResult(
          spoken: false,
          channel: TtsOutputChannel.textOnly,
          text: content,
        ),
        'tts.skip',
        <String>['空文本 → 无需播报'],
      );
    }
    final List<String> trail = <String>[];
    for (final TtsProvider p in providers) {
      final CapabilityAvailability a = await p.checkAvailability();
      if (!a.available) {
        note(trail, p.id, false, a.reason ?? '不可用');
        continue;
      }
      try {
        final TtsSpeakResult r = await p.speak(content);
        note(trail, p.id, r.spoken, r.spoken ? '已发声' : '未发声');
        if (r.spoken) {
          return CapabilityResult<TtsSpeakResult>.success(r, p.id, trail);
        }
      } catch (e, st) {
        note(trail, p.id, false, e.toString());
        AppLog.e('tts', '播报实现 ${p.id} 抛异常', e, st);
      }
    }
    AppLog.w('tts', '全部播报通道失败 → 文字兜底：${trail.join(' → ')}');
    return CapabilityResult<TtsSpeakResult>.failure(trail, '无可用播报通道');
  }

  @override
  Future<TtsSpeakResult> speak(String text) async {
    final CapabilityResult<TtsSpeakResult> r = await speakChain(text);
    final TtsSpeakResult? v = r.value;
    if (v != null) return v;
    // 兜底：明确告知上层用文字显示。
    return TtsSpeakResult(
      spoken: false,
      channel: TtsOutputChannel.textOnly,
      text: text.trim(),
    );
  }

  @override
  Future<void> stop() async {
    for (final TtsProvider p in providers) {
      await p.stop();
    }
  }
}
