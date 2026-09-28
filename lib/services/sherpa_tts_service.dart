import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';

import '../core/model_paths.dart';
import 'tts_audio_player.dart';
import 'voice_service.dart';

/// 离线神经语音合成（TTS）服务（**华为鸿蒙可用，零网络**）。
///
/// 复用 [sherpa_onnx] 的 [OfflineTts]（与 ASR 同一依赖，无需额外 onnxruntime）：
/// - 加载 VITS / MeloTTS 等中文音色模型（沙盒 `models/tts/` 目录）；
/// - [generate] 产出 16/22/24kHz Float32 PCM；
/// - 经 [writeWave] 落盘 WAV，由 [video_player]（ExoPlayer / AVPlayer，无 GMS 依赖）
///   本地播放，全程端侧，无任何网络请求。
///
/// 零网络红线：合成与播放全部本地完成；模型下载端点默认空（见
/// assets/models/manifest.json），未配置不发起请求。
///
/// 降级：模型未下载 / 加载失败 / 播放异常时自动回退系统原生 [VoiceService]
/// （flutter_tts），保证「始终能发声」。
class SherpaTtsService {
  SherpaTtsService._();

  static final SherpaTtsService instance = SherpaTtsService._();

  OfflineTts? _tts;
  String? _modelDir;
  bool _bindingsInited = false;

  /// 系统 TTS 引擎探测结果缓存（`null` = 尚未探测）。
  bool? _systemTtsAvailable;

  /// 说话人 id（多音色模型用；中文 VITS / MeloTTS 多为单说话人，默认 0）。
  final int _sid = 0;

  /// 语速（1.0 = 原速）。
  ///
  /// ⚠️ 2026-09-29 真机反馈「语速过快」：sherpa-onnx VITS 原速（1.0）对中文
  /// 播报偏快，取 0.7 更接近真人语速（与系统 TTS 的 0.5 档位拉开但更自然）。
  final double _speed = 0.7;

  /// 模型是否已加载（未加载时上层回退系统原生 TTS）。
  bool get isModelLoaded => _tts != null;

  /// 当前模型目录（调试 / UI 展示用）。
  String? get modelDir => _modelDir;

  // -------------------- 回调（驱动 VoiceStatus 状态机） --------------------

  void Function()? _onStart;
  void Function()? _onComplete;
  void Function()? _onCancel;
  void Function(dynamic)? _onError;

  void setSpeakStartHandler(void Function() cb) => _onStart = cb;
  void setSpeakCompletionHandler(void Function() cb) => _onComplete = cb;
  void setSpeakCancelHandler(void Function() cb) => _onCancel = cb;
  void setSpeakErrorHandler(void Function(dynamic message) cb) => _onError = cb;

  void _fireStart() => _onStart?.call();
  void _fireComplete() => _onComplete?.call();
  void _fireCancel() => _onCancel?.call();
  void _fireError(dynamic e) => _onError?.call(e);

  // -------------------- 初始化 --------------------

  /// 初始化 sherpa-onnx 原生绑定（幂等）。
  ///
  /// Flutter 上自动经 `DynamicLibrary.process()` 解析平台库（sherpa_onnx_android_arm64
  /// 等 ffiPlugin 已随包分发 .so / .framework）。
  void ensureBindings() {
    if (_bindingsInited) return;
    try {
      initBindings();
      _bindingsInited = true;
      debugPrint('[TTS] sherpa-onnx 绑定已初始化');
    } catch (e, st) {
      debugPrint('[TTS] sherpa-onnx 绑定初始化失败（将回退系统 TTS）：$e\n$st');
    }
  }

  // -------------------- 模型加载 --------------------

  /// 从 [dir] 目录加载离线 TTS 模型。
  ///
  /// 配置来源优先级：
  /// 1. `dir/tts_config.json`（权威，完整 [OfflineTtsConfig] JSON）；
  /// 2. 自动探测 VITS / MeloTTS 布局（model.onnx + tokens.txt + 可选
  ///    lexicon.txt / espeak-ng-data / rule.fst）→ 自动拼出 VITS 配置。
  ///
  /// 返回是否加载成功（失败置 [isModelLoaded]=false，上层走降级）。
  bool loadModel(String dir) {
    ensureBindings();
    if (!_bindingsInited) return false;
    try {
      final OfflineTtsConfig config = buildTtsConfigForDir(dir);
      _tts?.free();
      _tts = OfflineTts(config);
      _modelDir = dir;
      debugPrint('[TTS] sherpa-onnx TTS 模型加载成功：$dir');
      return true;
    } catch (e, st) {
      debugPrint('[TTS] sherpa-onnx TTS 模型加载失败：$e\n$st');
      _tts?.free();
      _tts = null;
      _modelDir = null;
      return false;
    }
  }

  /// 尝试从沙盒默认目录 `models/tts/` 加载模型（应用启动时调用）。
  ///
  /// 目录不存在 / 缺 tokens.txt 视为未下载，返回 false（不报错，走系统 TTS）。
  Future<bool> tryLoadFromDefaultDir() async {
    try {
      final Directory models = await ModelPaths.modelsDirectory();
      final Directory ttsDir = Directory(p.join(models.path, 'tts'));
      if (!await ttsDir.exists()) return false;
      if (!await File(p.join(ttsDir.path, 'tokens.txt')).exists()) return false;
      return loadModel(ttsDir.path);
    } catch (_) {
      return false;
    }
  }

  /// 神经 TTS 的真实可发声性自检：模拟一次最短合成，验证「模型已加载」
  /// **且能真正产出音频样本**。
  ///
  /// 为什么不能只看 [isModelLoaded]：`OfflineTts(config)` 构造成功只说明
  /// 模型文件语法可读；缺少 `tokens.txt` / `lexicon.txt` / `espeak-ng-data`
  /// 等配套时，[generate] 会静默返回空样本 → 表现为「设置页显示已加载，
  /// 但点了播报没声音」。本方法把这种「假就绪」识别出来。
  ///
  /// 返回 (是否可发声, 原因)。**不抛异常**，任何失败都转成原因字符串。
  (bool, String) selfCheck() {
    if (_tts == null) {
      return (false, '神经 TTS 模型未加载（models/tts/ 缺失或加载失败）');
    }
    try {
      final GeneratedAudio audio = generate('测试');
      if (audio.samples.isEmpty) {
        return (false, '神经 TTS 合成返回空音频（模型配套文件不完整）');
      }
      return (true, '神经 TTS 可发声（采样率 ${audio.sampleRate}Hz）');
    } catch (e) {
      return (false, '神经 TTS 自检异常：$e');
    }
  }

  // -------------------- 能力探测（设置页 / 启动日志共用） --------------------

  /// 系统原生 TTS 引擎是否可用（读取 `flutter_tts.getEngines` 的平台列表）。
  ///
  /// 说明：`FlutterTts` 的 `isLanguageAvailable` 在部分 ROM 上恒返回 true，
  /// 不可靠；`getEngines` 返回空列表才是「设备根本没有 TTS 引擎」的硬证据。
  /// 该调用是**只读查询**，不申请权限、不发声。
  ///
  /// 结果缓存（引擎不会在运行期增减）。失败一律返回 false（保守）。
  ///
  /// ⚠️ 并发安全：置位顺序必须是「先算出结果、再写缓存」。
  /// 若先置位再 await，则 await 期间若有第二次调用进来，会读到
  /// 已置位的标志而结果仍为 null → 空断言崩溃
  /// （2026-09-23 由 `ui_responsiveness_test` 捕获）。
  Future<bool> probeSystemTtsEngine() async {
    final bool? cached = _systemTtsAvailable;
    if (cached != null) return cached;
    bool available;
    try {
      final dynamic engines = await FlutterTts().getEngines;
      available = engines is List && engines.isNotEmpty;
    } catch (_) {
      available = false;
    }
    _systemTtsAvailable = available;
    return available;
  }

  /// 最近一次系统 TTS 探测的结论（未探测过返回 null）。
  bool? get systemTtsAvailable => _systemTtsAvailable;

  /// 卸载模型并释放原生资源。
  void unload() {
    _tts?.free();
    _tts = null;
    _modelDir = null;
  }

  // -------------------- 合成与播放 --------------------

  /// 仅合成（不播放）：返回 PCM 音频（Float32，[GeneratedAudio.sampleRate] Hz）。
  ///
  /// 模型未加载返回空样本（调用方据此回退）。
  GeneratedAudio generate(String text, {int? sid, double? speed}) {
    if (_tts == null) {
      return GeneratedAudio(samples: Float32List(0), sampleRate: 0);
    }
    try {
      return _tts!.generate(
        text: text,
        sid: sid ?? _sid,
        speed: speed ?? _speed,
      );
    } catch (e, st) {
      debugPrint('[TTS] 合成失败：$e\n$st');
      return GeneratedAudio(samples: Float32List(0), sampleRate: 0);
    }
  }

  /// 播报文本（神经合成 + 本地播放；失败自动回退系统 TTS）。
  ///
  /// 状态机：开始播放前触发 [_onStart]（VoiceStatus → speaking），
  /// 播放完成触发 [_onComplete]（→ idle），异常触发 [_onError] 并仍回退发声。
  Future<void> speak(String text) async {
    final String content = text.trim();
    if (content.isEmpty) return;

    if (_tts == null) {
      // 未加载神经模型 → 回退系统原生合成（flutter_tts）。
      _fireStart();
      await VoiceService.instance.speak(content);
      _fireComplete();
      return;
    }

    try {
      _fireStart();
      final GeneratedAudio audio = generate(content);
      if (audio.samples.isEmpty) {
        await VoiceService.instance.speak(content);
        return;
      }
      final String wavPath = await _writeWav(audio);
      final bool played = await _playWav(wavPath);
      if (!played) {
        // 原生 WAV 播放不可用（未接入 / 测试环境）：用系统 TTS 朗读文本兜底；
        // 此时 WAV 尚未实际播放，不会产生双重声音。
        await VoiceService.instance.speak(content);
      }
    } catch (e, st) {
      debugPrint('[TTS] 神经合成/播放异常，回退系统 TTS：$e\n$st');
      _fireError(e);
      try {
        await VoiceService.instance.speak(content);
      } catch (_) {
        // 连系统 TTS 也失败：仅记录，不抛给上层。
      }
    } finally {
      _fireComplete();
    }
  }

  /// 停止播报（用户主动打断）：中断神经播放并停止系统 TTS。
  Future<void> stop() async {
    await TtsAudioPlayer.stop();
    await VoiceService.instance.stopSpeaking();
    _fireCancel();
  }

  /// 仅走**神经通道**播报（**不回退系统 TTS**），返回是否真的发声。
  ///
  /// 供能力降级链 [NeuralTtsProvider] 使用：链自己负责「神经 → 系统 → 文字」
  /// 逐级降级，神经这一步必须**如实报告**是否真的合成并播放成功。否则会把
  /// 「回退到无声的系统 TTS」误当成「已发声」，导致真机「测试播报显示已发声
  /// 但没听到」（2026-09-28 华为 Pura 70 Pro+ 即此因）。
  ///
  /// 返回：
  /// - `true`：神经合成出**非空样本**且 MediaPlayer 播放成功；
  /// - `false`：模型未加载 / 合成空样本（假就绪）/ 播放失败。
  Future<bool> speakNeural(String text) async {
    final String content = text.trim();
    if (content.isEmpty) return false;
    if (_tts == null) return false;
    try {
      _fireStart();
      final GeneratedAudio audio = generate(content);
      if (audio.samples.isEmpty) {
        return false; // 假就绪：模型加载了但产不出音频。
      }
      final String wavPath = await _writeWav(audio);
      final bool played = await _playWav(wavPath);
      return played;
    } catch (e, st) {
      debugPrint('[TTS] 神经合成/播放失败：$e\n$st');
      _fireError(e);
      return false;
    } finally {
      _fireComplete();
    }
  }

  /// 将合成音频写成 16-bit PCM WAV 文件（临时目录），返回路径。
  Future<String> _writeWav(GeneratedAudio audio) async {
    final Directory tmp = await getTemporaryDirectory();
    final String name =
        'styleme_tts_${DateTime.now().microsecondsSinceEpoch}.wav';
    final String path = p.join(tmp.path, name);
    writeWave(
      filename: path,
      samples: audio.samples,
      sampleRate: audio.sampleRate,
    );
    return path;
  }

  /// 用原生层播放 WAV（端侧，无 GMS 依赖）。
  ///
  /// 返回是否成功播放；失败（原生未接入 / 异常）由调用方决定回退系统 TTS。
  /// 播放完成后删除临时 WAV 文件。
  Future<bool> _playWav(String path) async {
    final bool ok = await TtsAudioPlayer.playWav(path);
    try {
      await File(path).delete();
    } catch (_) {
      // 临时文件清理失败不阻塞。
    }
    return ok;
  }
}

/// 为 [dir] 构造 [OfflineTtsConfig]（纯函数，便于单测；不触碰原生绑定）。
///
/// - 若 [overrideJson] 提供，直接据此构建（用于测试与未来远程下发配置）；
/// - 否则优先读 `dir/tts_config.json`；
/// - 否则自动探测 VITS / MeloTTS 布局（model.onnx / tokens.txt / 可选
///   lexicon.txt / espeak-ng-data / rule.fst）→ 拼出 VITS 配置。
OfflineTtsConfig buildTtsConfigForDir(
  String dir, {
  Map<String, dynamic>? overrideJson,
}) {
  if (overrideJson != null) {
    return OfflineTtsConfig.fromJson(overrideJson);
  }

  final File jsonFile = File(p.join(dir, 'tts_config.json'));
  if (jsonFile.existsSync()) {
    final dynamic decoded = jsonDecode(jsonFile.readAsStringSync());
    if (decoded is Map<String, dynamic>) {
      return OfflineTtsConfig.fromJson(decoded);
    }
  }

  // 自动探测：找一个模型 onnx（优先 model.onnx）。
  final String? modelOnnx = _findModelOnnx(dir);
  if (modelOnnx == null) {
    throw StateError('未找到 TTS 模型文件（model.onnx 或 *.onnx）于 $dir');
  }
  final String tokens = p.join(dir, 'tokens.txt');
  final String lexicon = p.join(dir, 'lexicon.txt');
  final String espeakDir = p.join(dir, 'espeak-ng-data');
  final String? fst = _findFile(dir, 'rule.fst') ?? _findGlob(dir, '.fst');

  return OfflineTtsConfig(
    model: OfflineTtsModelConfig(
      vits: OfflineTtsVitsModelConfig(
        model: modelOnnx,
        tokens: tokens,
        lexicon: File(lexicon).existsSync() ? lexicon : '',
        dataDir: Directory(espeakDir).existsSync() ? espeakDir : '',
      ),
    ),
    ruleFsts: fst ?? '',
  );
}

/// 在 [dir] 中查找模型 onnx：优先 `model.onnx`，否则首个 `*.onnx`。
String? _findModelOnnx(String dir) {
  final Directory d = Directory(dir);
  if (!d.existsSync()) return null;
  final List<String> onnx = <String>[];
  for (final FileSystemEntity e in d.listSync()) {
    if (e is File && p.extension(e.path).toLowerCase() == '.onnx') {
      onnx.add(e.path);
    }
  }
  if (onnx.isEmpty) return null;
  onnx.sort((String a, String b) => a.compareTo(b));
  final String modelNamed = onnx.firstWhere(
    (String f) => p.basename(f).toLowerCase() == 'model.onnx',
    orElse: () => onnx.first,
  );
  return modelNamed;
}

/// 在 [dir] 中精确匹配 [name] 文件，存在返回完整路径，否则 null。
String? _findFile(String dir, String name) {
  final File f = File(p.join(dir, name));
  return f.existsSync() ? f.path : null;
}

/// 在 [dir] 中查找首个以 [ext] 结尾的文件（不含子目录）。
String? _findGlob(String dir, String ext) {
  final Directory d = Directory(dir);
  if (!d.existsSync()) return null;
  for (final FileSystemEntity e in d.listSync()) {
    if (e is File && p.extension(e.path).toLowerCase() == ext) {
      return e.path;
    }
  }
  return null;
}
