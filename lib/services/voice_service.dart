import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../core/performance_settings.dart';
import '../core/device_utils.dart';
import '../core/platform/platform_profile.dart';
import 'mic_array_service.dart';
import 'permission_service.dart';

/// 语音识别与合成封装（全本地设备端，无网络请求）。
///
/// - 识别：speech_to_text，**onDevice: true** 强制端侧识别；中文（zh_CN）。
/// - 合成：flutter_tts 系统音色，中文、语速 0.5（适中）、音调 1.0（正常）。
/// - 权限：麦克风经 permission_handler 请求（Android RECORD_AUDIO /
///   iOS 麦克风；iOS 语音识别权限由 speech.initialize 首次触发）。
///
/// 说明：Android 个别机型的系统识别器可能回退云端，但**本应用代码不向任何
/// 第三方服务器发送数据**；onDevice:true 已尽可能请求端侧识别。
class VoiceService {
  VoiceService._();

  static final VoiceService instance = VoiceService._();

  stt.SpeechToText? _speech;
  final FlutterTts _tts = FlutterTts();

  /// 是否已初始化（权限 + 识别器 + TTS 配置）。
  bool _initialized = false;
  bool get isInitialized => _initialized;

  /// 识别进行中。
  bool get isListening => _speech?.isListening ?? false;

  /// 是否启用声纹锁定：低端设备（省资源模式）跳过声纹验证，仅按「按住说话」。
  /// 由 [PerformanceSettings.enableVoiceprint] 推导；语音锁定 UI 据此决定是否
  /// 展示声纹录入/验证入口，降级时直接走 push-to-talk。
  bool get useVoiceprint => PerformanceSettings.instance.enableVoiceprint;

  /// ASR 错误回调（识别失败日志 + 上层状态提示）。由 [VoiceNotifier.build]
  /// 注册；初始化时若已注册则随 initialize 的 onError 一并触发。
  void Function(String)? _asrErrorHandler;

  /// 注册 ASR 识别错误回调（识别失败时回调 [msg]）。
  void setAsrErrorHandler(void Function(String msg) handler) =>
      _asrErrorHandler = handler;

  /// 是否采纳一次识别结果：低端设备放宽置信度要求（接受任意非空结果），
  /// 高/中端设备要求至少 2 个字符，过滤极短噪声。
  ///
  /// 说明：speech_to_text 不直接暴露置信度分数，此处以结果长度近似置信度门槛，
  /// 与 [PerformanceSettings.asrConfidenceThreshold] 的档位语义一致。
  bool acceptsResult(String text) {
    final String t = text.trim();
    if (t.isEmpty) return false;
    if (PerformanceSettings.instance.effectiveTier == DeviceTier.low) {
      return true;
    }
    return t.length >= 2;
  }

  /// 中文识别 locale（探测失败回退空 = 系统默认）。
  String _localeId = 'zh_CN';

  // -------------------- 初始化 --------------------

  /// TTS 是否已配置（中文 / 语速 / 音调）。
  bool _ttsReady = false;
  bool get isTtsReady => _ttsReady;

  /// ASR 引擎是否已预热（仅初始化识别器 + 探测中文 locale，**不申请麦克风**）。
  bool _asrWarmed = false;

  /// 惰性配置 TTS：中文、语速适中（0.5）、音调正常（1.0）、音量满，
  /// 并开启「等待播报完成」模式。**不申请任何权限**，可安全预热。
  ///
  /// 幂等：多次调用只配置一次；失败（模拟器无 TTS）不抛出，静默降级。
  ///
  /// 真机「播报不工作」的常见根因：TTS 引擎尚未就绪就直接 [speak]，
  /// 部分机型下 [setLanguage] 会静默失败（返回 false），导致用系统默认
  /// 语言播报甚至无声。这里在配置前先确保引擎初始化的「onInit」已完成——
  /// 通过 [setStartHandler] 记录首帧播报开始作为引擎就绪信号，并在
  /// 配置失败时重试一次；iOS 额外将 AVAudioSession 设为 playback 分类，
  /// 保证锁屏/静音开关下仍能出声。
  Future<void> ensureTtsReady() async {
    if (_ttsReady) return;
    try {
      // 等待「首帧播报开始」回调：部分机型首条 speak 才真正完成引擎初始化。
      final Completer<void> ready = Completer<void>();
      bool started = false;
      _tts.setStartHandler(() {
        started = true;
        if (!ready.isCompleted) ready.complete();
      });
      await _tts.awaitSpeakCompletion(true);
      final bool langOk = await _tts.setLanguage('zh-CN') == true;
      await _tts.setSpeechRate(0.5);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      // iOS：设置 AVAudioSession 为 playback 类别（ocios 下仍可发声）。
      if (Platform.isIOS) {
        try {
          await _tts.setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            const <IosTextToSpeechAudioCategoryOptions>[],
          );
        } catch (_) {
          // 旧版 flutter_tts 无该 API 时忽略。
        }
      }
      // 语言设置失败时重试一次（部分机型需先 speak 一次才生效）。
      if (!langOk) {
        try {
          await _tts.setLanguage('zh-CN');
        } catch (_) {
          // 忽略：语言回退系统默认，不影响主流程。
        }
      }
      // 给引擎一个就绪窗口（最多 600ms），避免首条播报被吞。
      if (!started) {
        await ready.future.timeout(const Duration(milliseconds: 600));
      }
      _ttsReady = true;
    } catch (_) {
      // 个别模拟器 / 极低端机型无系统 TTS：静默降级，不阻塞主流程。
    }
  }

  /// 预热 ASR 引擎（**仅初始化识别器 + 探测中文 locale，不申请麦克风权限**）。
  ///
  /// 用于首次引导欢迎页等场景：先让识别引擎就绪、确定中文 locale，避免用户
  /// 首次按下麦克风时才冷启动；真正的麦克风权限延后到首次 [startListening]
  /// （用户主动按住说话）时再请求。失败（部分模拟器无识别器）静默降级。
  Future<void> warmUpAsr() async {
    if (_asrWarmed) return;
    _asrWarmed = true; // 已尝试，避免重复冷启动。
    try {
      final stt.SpeechToText speech = stt.SpeechToText();
      _speech = speech;
      final bool ok = await speech.initialize(
        onStatus: (_) {},
        onError: (dynamic err) {
          final String msg = err?.errorMsg?.toString() ?? err.toString();
          debugPrint('[ASR] 识别失败：$msg');
          _asrErrorHandler?.call(msg);
        },
        debugLogging: false,
      );
      if (!ok) return;
      try {
        final List<stt.LocaleName> locales = await speech.locales();
        final bool hasZh =
            locales.any((stt.LocaleName l) => l.localeId.startsWith('zh'));
        _localeId = hasZh ? 'zh_CN' : '';
      } catch (_) {
        _localeId = 'zh_CN';
      }
    } catch (_) {
      // 无识别器：静默降级，首次 listen 时会重试并请求权限。
    }
  }

  /// 幂等初始化：请求麦克风权限 → 初始化本地识别（含中文 locale 探测）→
  /// 配置 TTS（中文、语速 0.5、音调 1.0）。返回是否可用。
  ///
  /// [requestPermission] 为 false 时**不申请麦克风权限**，仅预热识别引擎与
  /// TTS 配置 —— 供启动期调用，避免「首帧未渲染就弹权限框」导致白屏
  /// （见 `lib/main.dart` 启动顺序铁律）。真正的权限申请延后到用户首次
  /// 主动说话（[startListening]）时进行。
  Future<bool> initialize({bool requestPermission = true}) async {
    if (_initialized) return true;

    // 1) 麦克风权限（静默预热时跳过；此时仅保证 TTS 与识别器就绪）。
    if (!requestPermission) {
      await ensureTtsReady();
      await warmUpAsr();
      return true;
    }

    final bool micGranted =
        await PermissionService.instance.requestMicrophone();
    if (!micGranted) return false;

    // 2) 初始化本地语音识别（iOS 首次会请求语音识别权限）。
    final stt.SpeechToText speech = stt.SpeechToText();
    _speech = speech;
    final bool ok = await speech.initialize(
      onStatus: (_) {
        // 状态变化由 Provider 层监听处理。
      },
      onError: (dynamic err) {
        // 识别失败（权限/超时/引擎）：打印完整错误，并回传上层回调。
        final String msg = err?.errorMsg?.toString() ?? err.toString();
        debugPrint('[ASR] 识别失败：$msg');
        _asrErrorHandler?.call(msg);
      },
      debugLogging: false,
    );
    if (!ok) return false;

    // 3) 探测中文 locale（不支持时回退系统默认）。
    try {
      final List<stt.LocaleName> locales = await speech.locales();
      final bool hasZh =
          locales.any((stt.LocaleName l) => l.localeId.startsWith('zh'));
      _localeId = hasZh ? 'zh_CN' : '';
    } catch (_) {
      _localeId = 'zh_CN';
    }

    // 4) 配置 TTS：中文、语速适中（0.5）、音调正常（1.0）、音量满。
    await ensureTtsReady();

    _initialized = true;
    return true;
  }

  // -------------------- 语音识别 --------------------

  /// 识别超时检测定时器：超过最长聆听时长仍在聆听且无最终结果 → 记「识别超时」。
  Timer? _listenTimer;
  /// 本次聆听是否已收到最终结果（用于超时判定）。
  bool _gotFinalResult = false;

  /// 开始聆听（按住说话）。[onResult] 实时回调（partial=true 为中间结果，
  /// partial=false 为最终结果）。未初始化时先初始化（含权限）。
  ///
  /// 返回是否成功开始（权限拒绝 / 初始化失败返回 false）。
  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    final bool ok = await initialize();
    if (!ok) return false;
    final stt.SpeechToText speech = _speech!;
    if (speech.isListening) return true;

    _gotFinalResult = false;
    _listenTimer?.cancel();
    await speech.listen(
      onResult: (dynamic result) {
        final bool isFinal = result?.finalResult == true;
        final String words = (result?.recognizedWords as String?) ?? '';
        if (isFinal) _gotFinalResult = true;
        onResult(words, isFinal);
      },
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        onDevice: true, // 强制端侧识别
        // 停顿 3 秒自动结束；最长 15 秒，防止空转。
        pauseFor: const Duration(seconds: 3),
        listenFor: const Duration(seconds: 15),
        localeId: _localeId.isEmpty ? null : _localeId,
      ),
    );
    debugPrint('[ASR] 开始录音');
    // 超时检测：超过最长聆听窗口 + 缓冲仍在聆听且无最终结果 → 记录「识别超时」，
    // 便于定位「按了没反应 / 一直转圈」是引擎卡死还是单纯没说话。
    _listenTimer = Timer(const Duration(seconds: 16), () {
      if (_speech?.isListening == true && !_gotFinalResult) {
        debugPrint('[ASR] 识别超时');
      }
      _listenTimer = null;
    });
    return true;
  }

  /// 停止聆听并返回最终识别文本（无结果返回空串）。
  Future<String> stopListening() async {
    _listenTimer?.cancel();
    _listenTimer = null;
    final stt.SpeechToText? speech = _speech;
    if (speech == null || !speech.isListening) return '';
    await speech.stop();
    // stop 后最后一次结果（finalResult=true）已通过 onResult 回调交付，
    // 此处兜底读取 lastRecognizedWords。
    return speech.lastRecognizedWords;
  }

  /// 持续监听（**远场语音 / 试衣镜预留**）。
  ///
  /// 与按住说话共用端侧识别，但参数面向「远场」调整：
  /// - 停顿更短自动收尾（1s），单次聆听最长 60s，配合唤醒词轮询实现类
  ///   「随时唤醒」体验；
  /// - 若 [MicArrayService.isAvailable]（麦克风阵列硬件已接入），此处是
  ///   波束成形 / 声源定位数据的接入点（当前为 mock，见 mic_array_service）。
  ///
  /// 手机形态下调用它等同于普通识别（端侧、无网络、不采集阵列数据）。
  Future<bool> startContinuousListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    final bool ok = await initialize();
    if (!ok) return false;
    final stt.SpeechToText speech = _speech!;
    if (speech.isListening) return true;

    // TODO(hardware): 麦克风阵列接入后，在此读取 MicArrayService 的
    // 波束方向 / 唤醒词状态，仅对锁定方向的声源做识别。
    final bool micArrayReady = MicArrayService.instance.isAvailable;

    _gotFinalResult = false;
    _listenTimer?.cancel();
    await speech.listen(
      onResult: (dynamic result) {
        final bool isFinal = result?.finalResult == true;
        final String words = (result?.recognizedWords as String?) ?? '';
        if (isFinal) _gotFinalResult = true;
        onResult(words, isFinal);
      },
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: true,
        onDevice: true, // 强制端侧识别
        // 远场：短停顿自动收尾 + 长聆听窗口（60s），等待下一次唤醒/说话。
        pauseFor: const Duration(seconds: 1),
        listenFor: const Duration(seconds: 60),
        localeId: _localeId.isEmpty ? null : _localeId,
      ),
    );
    debugPrint('[ASR] 开始录音（持续聆听）');
    _listenTimer = Timer(const Duration(seconds: 61), () {
      if (_speech?.isListening == true && !_gotFinalResult) {
        debugPrint('[ASR] 识别超时');
      }
      _listenTimer = null;
    });
    return micArrayReady; // 返回值语义：是否处于「阵列增强」监听状态。
  }

  /// 取消聆听并丢弃结果。
  Future<void> cancelListening() async {
    _listenTimer?.cancel();
    _listenTimer = null;
    final stt.SpeechToText? speech = _speech;
    if (speech != null && speech.isListening) {
      await speech.cancel();
    }
  }

  // -------------------- 语音合成 --------------------

  /// 显式初始化 TTS 引擎（配置中文 / 语速 / 音调 / 音量）。
  ///
  /// 语义同 [ensureTtsReady]：幂等、失败静默降级。暴露此方法以便上层在
  /// 需要「先确认 TTS 就绪再播报」的场景下显式等待（如 [speak] 内部）。
  Future<void> _initTts() => ensureTtsReady();

  /// 播报中文文本（已配置语速 0.5 / 音调 1.0 / 音量满）。
  ///
  /// 真机「播报不工作」的根因：TTS 引擎尚未就绪就直接 speak，或 [setLanguage]
  /// 在部分机型首次会静默失败（返回 false）导致用系统默认语言甚至无声。
  /// 此处每次播报前**重新固化**音量 / 语言 / 语速，并补齐全链路日志，便于
  /// 现场排查；iOS 额外确保 AVAudioSession 为 playback 分类（静音开关下仍出声）。
  ///
  /// 关键修复：
  /// - 调用前 `if (!_ttsReady) await _initTts()` 确保引擎初始化完成再播报；
  /// - `awaitSpeakCompletion(true)` 让 speak() 等待本句播报结束，避免被下一句打断；
  /// - **整段带超时兜底**（见 [_speakTimeout]）：华为鸿蒙 / 部分 ROM 的 TTS
  ///   引擎**不回调 onCompletion**，会导致 `await _tts.speak()` 永久挂起 →
  ///   上层 `finally` 里的完成回调永不触发 → 语音状态机卡在「正在播报…」，
  ///   麦克风被永久禁用（2026-09-23 真机「没有声音且一直显示正在播报」即此因）；
  /// - 超时后不再等待，交由调用方继续（宁可状态早落，不要死锁）。
  Future<void> speak(String text) async {
    final String content = text.trim();
    if (content.isEmpty) return;
    // ⚠️ 华为系设备系统 TTS 不稳定/不可用（无 GMS、无标准 TTS 引擎，
    // flutter_tts 静默无声却报告成功）。这里直接跳过，由上层
    // [SherpaTtsService] 走离线神经音色；神经也未就绪时如实「无声」，
    // 而不是假装播了（2026-09-28 华为 Pura 70 Pro+「点了播报没声音」根因之一）。
    if (!PlatformCapabilities.instance.profile.hasSystemTts) {
      debugPrint(
        '[TTS] 系统 TTS 不可用（${PlatformCapabilities.instance.profile.label}）→ 跳过，'
        '仅走离线神经音色',
      );
      return;
    }
    try {
      // 惰性确保 TTS 已配置（首条播报前完成引擎预热；未初始化则先初始化）。
      if (!_ttsReady) await _initTts();
      // 等待播报完成模式：保证 speak() 在播报结束后再返回，避免被下一句打断。
      await _tts.awaitSpeakCompletion(true);
      // 配置固化：部分机型 setLanguage 首次会静默失败，每次 speak 前重设以保稳。
      await _tts.setVolume(1.0);
      await _tts.setLanguage('zh-CN');
      await _tts.setSpeechRate(0.5);
      await _tts.setPitch(1.0);
      if (Platform.isIOS) {
        try {
          await _tts.setSharedInstance(true);
          await _tts.setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            const <IosTextToSpeechAudioCategoryOptions>[],
          );
        } catch (_) {
          // 旧版 flutter_tts 无该 API 时忽略。
        }
      }
      debugPrint('[TTS] 开始播报：$content');
      // ⚠️ 必须带超时：无回调机型下 `_tts.speak` 永不 resolve。
      await _tts.speak(content).timeout(
            _speakTimeout(content),
            onTimeout: () {
              debugPrint('[TTS] 播报超时（引擎无完成回调）→ 不再等待：$content');
              // 主动停一次，避免「超时了但音频还在播」时与新播报叠音。
              unawaited(stopSpeaking());
            },
          );
      debugPrint('[TTS] 播报完成：$content');
    } catch (e, st) {
      // 播报失败不抛给上层（由 Provider 处理状态回落），但打印完整堆栈便于排查。
      debugPrint('[TTS] 播报失败：$e\n$st');
    }
  }

  /// 播报等待上限：按文本长度估算（中文约 5 字/秒，另加握手余量），
  /// 下限 5 秒、上限 30 秒。超时即认为引擎不会给完成回调。
  static Duration _speakTimeout(String content) {
    final int seconds = 5 + (content.length / 5).ceil();
    return Duration(seconds: seconds.clamp(5, 30));
  }

  /// 停止播报。
  Future<void> stopSpeaking() async {
    await _tts.stop();
  }

  /// 播报完成回调（供 Provider 恢复 idle）。
  void setSpeakCompletionHandler(void Function() callback) {
    _tts.setCompletionHandler(callback);
  }

  /// 播报取消回调。
  void setSpeakCancelHandler(void Function() callback) {
    _tts.setCancelHandler(callback);
  }

  /// 播报开始回调。
  void setSpeakStartHandler(void Function() callback) {
    _tts.setStartHandler(callback);
  }

  /// 播报出错回调。
  void setSpeakErrorHandler(void Function(dynamic message) handler) {
    _tts.setErrorHandler(handler);
  }
}
