import '../../utils/app_log.dart';

/// 能力来源（决定降级链里的层级）。
enum CapabilityKind {
  /// 平台系统原生能力（iOS SFSpeech / Android SpeechRecognizer / flutter_tts）。
  system,

  /// 端侧离线模型能力（sherpa-onnx ASR / Piper TTS）。
  offline,

  /// 兜底能力（文本输入 / 文字显示），永远可用。
  fallback,
}

/// 能力可用性检查结果。
class CapabilityAvailability {
  /// 是否可用。
  final bool available;

  /// 不可用原因（可用时为空）。
  final String? reason;

  const CapabilityAvailability({required this.available, this.reason});

  /// 可用。
  const CapabilityAvailability.yes() : available = true, reason = null;

  /// 不可用。
  const CapabilityAvailability.no(String why) : available = false, reason = why;

  @override
  String toString() => available ? '可用' : '不可用（${reason ?? '未知'}）';
}

/// 能力调用结果：成功与否 + 实际生效的实现 + 降级轨迹。
///
/// 统一返回该结构，业务层无需关心走了哪条实现，出问题只看 [trail] 即可。
class CapabilityResult<T> {
  /// 是否成功。
  final bool ok;

  /// 结果值（失败时为 null）。
  final T? value;

  /// 实际生效的实现 id（如 `asr.offline`）。
  final String? usedProviderId;

  /// 降级轨迹：每一步「实现 id → 结果」。
  final List<String> trail;

  /// 失败原因（成功时为 null）。
  final String? error;

  const CapabilityResult({
    required this.ok,
    this.value,
    this.usedProviderId,
    this.trail = const <String>[],
    this.error,
  });

  /// 成功。
  CapabilityResult.success(T v, String id, this.trail)
      : ok = true,
        value = v,
        usedProviderId = id,
        error = null;

  /// 全链路失败。
  CapabilityResult.failure(this.trail, String why)
      : ok = false,
        value = null,
        usedProviderId = null,
        error = why;

  /// 日志用的一行摘要。
  String get summary =>
      '${ok ? '成功' : '失败'}(via ${usedProviderId ?? '-'}) ${trail.join(' → ')}'
      '${error == null ? '' : ' | $error'}';
}

/// 降级链基类：按序尝试各实现，首个可用者胜出；全程记录轨迹。
///
/// 子类只需实现 [providers] 与每个实现的「尝试」逻辑。
abstract class CapabilityChain<P> {
  /// 日志标签（如 `asr` / `tts` / `file`）。
  String get logTag;

  /// 候选实现（按优先级排列，最后一个必须是兜底实现）。
  List<P> get providers;

  /// 实现 id（用于日志与轨迹）。
  String idOf(P provider);

  /// 该实现当前是否可用。
  Future<CapabilityAvailability> availabilityOf(P provider);

  /// 追加一条降级轨迹记录并写日志。
  void note(List<String> trail, String providerId, bool ok, String detail) {
    trail.add('$providerId=${ok ? 'ok' : 'fail:$detail'}');
    AppLog.i(logTag, '降级链[$providerId] ${ok ? '命中' : '未命中'}：$detail');
  }

  /// 遍历候选，返回首个可用的实现（找不到返回 null）。
  Future<P?> firstAvailable({String action = '调用'}) async {
    final List<String> trail = <String>[];
    for (final P p in providers) {
      final String id = idOf(p);
      final CapabilityAvailability a = await availabilityOf(p);
      note(trail, id, a.available, a.reason ?? '可用');
      if (a.available) return p;
    }
    AppLog.w(logTag, '$action：全链路无可用实现 → ${trail.join(' → ')}');
    return null;
  }
}
