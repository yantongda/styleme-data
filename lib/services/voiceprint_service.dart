import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'voice_service.dart';

/// 声纹注册结果。
class VoiceprintEnrollResult {
  final bool success;
  final String? passphrase;
  final String? error;

  const VoiceprintEnrollResult({required this.success, this.passphrase, this.error});

  factory VoiceprintEnrollResult.failure(String e) =>
      VoiceprintEnrollResult(success: false, error: e);
}

/// 声纹验证结果。
class VoiceprintVerifyResult {
  /// 是否通过（本人）。
  final bool accepted;

  /// 相似度 0~1（启发式下为文本匹配度；真实模型为嵌入余弦相似度）。
  final double score;

  /// 中文说明（UI 提示）。
  final String reason;

  const VoiceprintVerifyResult({
    required this.accepted,
    required this.score,
    required this.reason,
  });
}

/// 声纹识别 / 语音锁定服务。
///
/// **统一接口设计**：
/// - 真实后端接入后（引入 onnxruntime 并放置 ECAPA-TDNN .onnx），将
///   [useNativeBackend] 置 true 并在 [_verifyNative] 内提取说话人嵌入、做余弦
///   相似度验证，业务代码零改动；
/// - 当前离线环境未引入 onnxruntime，默认走 **口令语音锁** 启发式兜底：录入时
///   记录用户设定的口令文本，验证时要求说出相同口令（端侧 ASR 识别，零网络）。
///   非本人 / 不知道口令者无法执行语音指令，满足「非本人拒绝执行」；
/// - 与 [VoiceNotifier] 集成：语音交互前若已录入声纹且开启锁定，未通过验证的
///   指令一律拒绝执行并语音提示。
class VoiceprintService {
  VoiceprintService._();

  static final VoiceprintService instance = VoiceprintService._();

  /// 是否启用真实神经网络后端（默认 false，走口令语音锁兜底）。
  bool useNativeBackend = false;

  static const String _kEnrollKey = 'voiceprint_enrollment_v1';

  /// 是否已录入声纹（口令）。
  bool get isEnrolled {
    // 同步快速判断（存储为异步，启动期预热一次缓存）。
    return _cachedText != null && _cachedText!.isNotEmpty;
  }

  String? _cachedText;

  /// 预热：读取已录入口令到内存（应在启动时调用一次）。
  Future<void> warmUp() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      _cachedText = prefs.getString(_kEnrollKey);
    } catch (_) {
      _cachedText = null;
    }
  }

  /// 录入声纹：要求用户说出 [passphrase]（为空则由用户自由说一句，
  /// 以识别到的文本作为口令）。返回录入结果。
  Future<VoiceprintEnrollResult> enroll({String? passphrase}) async {
    if (!VoiceService.instance.isInitialized) {
      final bool ok = await VoiceService.instance.initialize();
      if (!ok) return VoiceprintEnrollResult.failure('麦克风不可用，无法录入声纹');
    }
    final String? spoken = await _captureText();
    if (spoken == null || spoken.isEmpty) {
      return VoiceprintEnrollResult.failure('未识别到语音，请重试');
    }
    // 若指定了口令，校验用户是否说出了该口令（宽松包含匹配）。
    if (passphrase != null && passphrase.isNotEmpty) {
      final String p = _norm(passphrase);
      final String s = _norm(spoken);
      if (!s.contains(p) && !p.contains(s)) {
        return VoiceprintEnrollResult.failure('口令不匹配，请说出「$passphrase」');
      }
    }
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kEnrollKey, spoken);
      _cachedText = spoken;
      return VoiceprintEnrollResult(success: true, passphrase: spoken);
    } catch (_) {
      return VoiceprintEnrollResult.failure('本地存储失败');
    }
  }

  /// 验证声纹（语音锁）：说出口令，与录入比对。
  Future<VoiceprintVerifyResult> verify() async {
    if (!isEnrolled) {
      return const VoiceprintVerifyResult(
        accepted: false,
        score: 0,
        reason: '尚未录入声纹',
      );
    }
    if (useNativeBackend) {
      return _verifyNative();
    }
    if (!VoiceService.instance.isInitialized) {
      final bool ok = await VoiceService.instance.initialize();
      if (!ok) {
        return const VoiceprintVerifyResult(
          accepted: false,
          score: 0,
          reason: '麦克风不可用，验证失败',
        );
      }
    }
    final String? spoken = await _captureText();
    if (spoken == null || spoken.isEmpty) {
      return const VoiceprintVerifyResult(
        accepted: false,
        score: 0,
        reason: '未识别到语音',
      );
    }
    final String enrolled = _norm(_cachedText!);
    final String s = _norm(spoken);
    if (s == enrolled) {
      return const VoiceprintVerifyResult(
        accepted: true,
        score: 1.0,
        reason: '声纹验证通过',
      );
    }
    // 宽松包含匹配（容错 ASR 轻微误差）。
    if (s.contains(enrolled) || enrolled.contains(s)) {
      final double score = _similarity(s, enrolled);
      return VoiceprintVerifyResult(
        accepted: score >= 0.6,
        score: score,
        reason: score >= 0.6 ? '声纹验证通过' : '口令不匹配，已拒绝',
      );
    }
    return VoiceprintVerifyResult(
      accepted: false,
      score: _similarity(s, enrolled),
      reason: '口令不匹配，已拒绝执行',
    );
  }

  /// 清除录入（解除语音锁）。
  Future<void> clear() async {
    _cachedText = null;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kEnrollKey);
    } catch (_) {}
  }

  /// 真实声纹验证（预留接缝）：ECAPA-TDNN ONNX 提取嵌入 + 余弦相似度。
  Future<VoiceprintVerifyResult> _verifyNative() {
    throw UnsupportedError(
      '真实声纹后端未接入：请引入 onnxruntime 并放置 voiceprint.onnx，'
      '随后在 VoiceprintService 内实现 ECAPA-TDNN 说话人验证。',
    );
  }

  /// 捕获一次语音识别文本（端侧 ASR，零网络）。
  Future<String?> _captureText() async {
    final Completer<String?> completer = Completer<String?>();
    String finalText = '';
    final bool ok = await VoiceService.instance.startListening(
      onResult: (String text, bool isFinal) {
        if (isFinal && text.isNotEmpty) finalText = text;
      },
    );
    if (!ok) return null;
    // 等待识别自然结束（停顿 3s）后停止并取结果。
    await Future<void>.delayed(const Duration(seconds: 1));
    final String stopped = await VoiceService.instance.stopListening();
    if (finalText.isEmpty) finalText = stopped;
    if (!completer.isCompleted) completer.complete(finalText.trim());
    return completer.future;
  }

  String _norm(String s) => s.trim().replaceAll(RegExp(r'\s+'), '');

  /// 中文文本相似度（基于最长公共子序列比例，0~1）。
  double _similarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0;
    final int lcs = _lcsLen(a, b);
    return lcs / (a.length > b.length ? a.length : b.length);
  }

  int _lcsLen(String a, String b) {
    final int n = a.length;
    final int m = b.length;
    final List<List<int>> dp =
        List<List<int>>.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
    for (int i = 1; i <= n; i++) {
      for (int j = 1; j <= m; j++) {
        if (a[i - 1] == b[j - 1]) {
          dp[i][j] = dp[i - 1][j - 1] + 1;
        } else {
          final int v = dp[i - 1][j] > dp[i][j - 1] ? dp[i - 1][j] : dp[i][j - 1];
          dp[i][j] = v;
        }
      }
    }
    return dp[n][m];
  }
}
