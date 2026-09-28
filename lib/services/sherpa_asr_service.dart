import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';

/// sherpa-onnx 离线流式 ASR 服务（**华为鸿蒙可用，零网络**）。
///
/// 彻底摆脱系统原生 ASR（speech_to_text 在华为无 Google 服务下不可用）：
/// - 用 [record] 采集 16kHz 单声道 PCM16 音频流；
/// - 转 Float32 归一化后实时喂入 sherpa-onnx 流式识别器（[OnlineRecognizer]）；
/// - 识别出中间结果即回调 partial 文本，供输入框实时显示。
///
/// 模型文件（Zipformer 中文流式，约 70MB 解压后）放在沙盒 `models/asr/` 目录：
/// `encoder.onnx` / `decoder.onnx` / `joiner.onnx` / `tokens.txt`。
///
/// 零网络红线：全程端侧 FFI 推理 + 本地录音，无任何网络请求。
class SherpaAsrService {
  SherpaAsrService._();

  static final SherpaAsrService instance = SherpaAsrService._();

  OnlineRecognizer? _recognizer;
  OnlineStream? _stream;
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _recSub;
  bool _bindingsInited = false;

  /// 模型是否已加载（未加载时上层回退系统原生 / 文本输入）。
  bool get isModelLoaded => _recognizer != null;

  /// sherpa-onnx 原生绑定是否已初始化。
  bool get isBindingsInited => _bindingsInited;

  /// 是否正在录音识别。
  bool get isListening => _recSub != null;

  // -------------------- 初始化 --------------------

  /// 初始化 sherpa-onnx 原生绑定（幂等）。
  ///
  /// Flutter 上自动经 `DynamicLibrary.process()` 解析平台库
  /// （sherpa_onnx_android_arm64 等 ffiPlugin 已随包分发 .so）。
  ///
  /// ⚠️ 必须 try/catch：`initBindings()` 在 .so 缺失 / ABI 不匹配时抛异常，
  /// 若任其冒泡会从 [loadModel] 的 try 块**外**逃逸 → 未捕获异常崩溃。
  /// 与 [SherpaTtsService.ensureBindings] 保持同一防御策略。
  void ensureBindings() {
    if (_bindingsInited) return;
    try {
      initBindings();
      _bindingsInited = true;
      debugPrint('[ASR] sherpa-onnx 绑定已初始化');
    } catch (e, st) {
      _bindingsInited = false;
      debugPrint('[ASR] sherpa-onnx 绑定初始化失败（将回退降级）：$e\n$st');
    }
  }

  // -------------------- 模型加载 --------------------

  /// 从 [dir] 目录加载流式中文识别模型（Zipformer）。
  ///
  /// [dir] 需含 `encoder.onnx` / `decoder.onnx` / `joiner.onnx` / `tokens.txt`。
  /// 返回是否加载成功（失败置 [isModelLoaded]=false，上层走降级）。
  ///
  /// [modelType] 由模型架构决定，**不可想当然**（2026-09-29 真机「按住说话
  /// 闪退」根因即此）：
  /// - `sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23` → **`zipformer`**
  ///   （第一代 Zipformer，2023-02 发布，encoder 输出多 cache 结构）；
  /// - 仅 `*-en-2023-06-26` / `chunk-16-left-128` 系列才是 `zipformer2`。
  /// 官方示例（iOS Model.swift / flutter streaming_asr online_model.dart）即
  /// 按此区分。填 `zipformer2` 会让 C++ 按 zipformer2 的 encoder 输出结构去
  /// 解析 zipformer 模型 → 读不存在的输出 tensor → native 段错误（SIGSEGV），
  /// 进程被系统直接杀掉，Dart 的 try/catch 与启动日志都来不及写 —— 这正是
  /// 用户「按住说话一按就闪退、且没有任何日志」的表现。
  bool loadModel(String dir) {
    ensureBindings();
    // 绑定初始化失败（.so 缺失 / ABI 不匹配）→ 直接降级，绝不进 native 构造。
    if (!_bindingsInited) {
      _recognizer = null;
      return false;
    }

    // ⚠️ 文件完整性预检：把「下载损坏 / 解压不完整」的模型挡在 native 之外。
    // 残缺的 onnx 喂给 ONNX Runtime 构造器会触发 native 崩溃（SIGSEGV），
    // 无法被下方 try/catch 捕获。这里先确认四个关键文件都非空，缺一即降级。
    for (final String name in <String>[
      'encoder.onnx',
      'decoder.onnx',
      'joiner.onnx',
      'tokens.txt',
    ]) {
      final File f = File('$dir/$name');
      if (!f.existsSync() || f.lengthSync() == 0) {
        debugPrint('[ASR] 模型文件缺失或为空：$name → 判定为未就绪，走降级');
        _recognizer = null;
        return false;
      }
    }

    try {
      final OnlineModelConfig model = OnlineModelConfig(
        transducer: OnlineTransducerModelConfig(
          encoder: '$dir/encoder.onnx',
          decoder: '$dir/decoder.onnx',
          joiner: '$dir/joiner.onnx',
        ),
        tokens: '$dir/tokens.txt',
        // 14M 小模型多线程是负优化（线程同步开销远超并行收益），官方用 1；
        // 同时降低华为麒麟芯片上 onnxruntime 多线程的兼容风险。
        numThreads: 1,
        provider: 'cpu',
        debug: false,
        modelType: 'zipformer',
      );
      _recognizer = OnlineRecognizer(OnlineRecognizerConfig(
        model: model,
        enableEndpoint: true,
        rule1MinTrailingSilence: 2.4,
        rule2MinTrailingSilence: 1.2,
        rule3MinUtteranceLength: 20,
      ));
      debugPrint('[ASR] sherpa-onnx 模型加载成功：$dir');
      return true;
    } catch (e, st) {
      // 注意：这里能捕获的只是 Dart 侧异常（构造器返回 nullptr 等）；
      // 若真机仍在此闪退且无日志，说明模型文件损坏触发了 native SIGSEGV，
      // 需重新下载语音识别模型（配合下方预检已大幅降低该概率）。
      debugPrint('[ASR] sherpa-onnx 模型加载失败：$e\n$st');
      _recognizer = null;
      return false;
    }
  }

  /// 卸载模型并释放原生资源。
  void unload() {
    _stream?.free();
    _stream = null;
    _recognizer?.free();
    _recognizer = null;
  }

  // -------------------- 流式识别 --------------------

  /// 开始录音并实时识别（按住说话）。
  ///
  /// [onResult] 实时回调：`isFinal=false` 为中间结果（输入框实时显示），
  /// `isFinal=true` 为最终结果（松开后交付）。
  ///
  /// 返回是否成功开始（权限拒绝 / 模型未加载 / 录音失败返回 false）。
  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    if (_recognizer == null) return false;
    // ⚠️ 防御性清理：上一次录音若未正常 stop（快速连按 / 手势竞态 / 切后台），
    // 旧的 _recorder / _stream / _recSub 会残留；直接再 createStream + startStream
    // 会导致资源叠加泄漏，连按多次后内存耗尽闪退（2026-09-29 真机「按住说话
    // 按多了闪退」）。这里在每次开始前先 cancel 释放旧资源（只清流，不动模型）。
    await cancel();
    try {
      _recorder = AudioRecorder();
      final bool perm = await _recorder!.hasPermission();
      if (!perm) {
        debugPrint('[ASR] sherpa-onnx 录音失败：麦克风权限被拒');
        _recorder?.dispose();
        _recorder = null;
        return false;
      }

      _stream = _recognizer!.createStream();

      final Stream<Uint8List> pcm = await _recorder!.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
        ),
      );

      _recSub = pcm.listen(
        (Uint8List chunk) {
          if (_stream == null) return;
          final Float32List samples = pcm16ToFloat32(chunk);
          _stream!.acceptWaveform(samples: samples, sampleRate: 16000);
          while (_recognizer!.isReady(_stream!)) {
            _recognizer!.decode(_stream!);
          }
          final String text = _recognizer!.getResult(_stream!).text.trim();
          if (text.isNotEmpty) {
            onResult(text, false); // 中间结果
          }
        },
        onError: (Object e) {
          debugPrint('[ASR] sherpa-onnx 录音流错误：$e');
        },
      );
      debugPrint('[ASR] sherpa-onnx 开始录音（16kHz PCM16 流式识别）');
      return true;
    } catch (e, st) {
      debugPrint('[ASR] sherpa-onnx 开始录音失败：$e\n$st');
      await cancel();
      return false;
    }
  }

  /// 停止录音并返回最终识别文本（无结果返回空串）。
  Future<String> stopListening() async {
    String finalText = '';
    try {
      if (_stream != null) {
        _stream!.inputFinished();
        finalText = _recognizer?.getResult(_stream!).text.trim() ?? '';
      }
    } catch (_) {
      // 最终结果取不到时回退空串。
    }
    await _recSub?.cancel();
    _recSub = null;
    try {
      await _recorder?.stop();
    } catch (_) {}
    await _recorder?.dispose();
    _recorder = null;
    _stream?.free();
    _stream = null;
    debugPrint('[ASR] sherpa-onnx 停止录音，最终结果：$finalText');
    return finalText;
  }

  /// 取消录音并丢弃结果。
  Future<void> cancel() async {
    await _recSub?.cancel();
    _recSub = null;
    try {
      await _recorder?.cancel();
    } catch (_) {}
    await _recorder?.dispose();
    _recorder = null;
    _stream?.free();
    _stream = null;
  }

  // -------------------- 工具 --------------------

  /// PCM16（Int16 小端）→ Float32（归一化到 [-1, 1]）。
  ///
  /// sherpa-onnx 的 [OnlineStream.acceptWaveform] 要求 mono float32 PCM，
  /// 归一化到 [-1, 1]；record 输出的是 16bit PCM 字节流，这里转换。
  static Float32List pcm16ToFloat32(Uint8List bytes) {
    final ByteData data = ByteData.sublistView(bytes);
    final int n = bytes.length ~/ 2;
    final Float32List out = Float32List(n);
    for (int i = 0; i < n; i++) {
      final int sample = data.getInt16(i * 2, Endian.little);
      out[i] = sample / 32768.0;
    }
    return out;
  }
}
