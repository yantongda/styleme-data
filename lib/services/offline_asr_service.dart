import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

import '../core/device_utils.dart';
import '../core/model_paths.dart';
import 'providers/asr_provider.dart';
import 'providers/provider_factory.dart';
import 'sherpa_asr_service.dart';
import 'voice_service.dart';

/// 离线语音识别（ASR）服务 —— 统一入口。
///
/// **降级链（优先离线模型，摆脱系统原生依赖）**：
/// 1. **sherpa-onnx 离线流式识别**（华为鸿蒙可用，零网络）：模型文件
///    （Zipformer 中文）解压到沙盒 `models/asr/`，加载成功后走 [SherpaAsrService]；
/// 2. **系统原生端侧识别**（[VoiceService] → speech_to_text）：sherpa 模型
///    未下载 / 加载失败时回退，仅在支持的系统（非华为）可用；
/// 3. **文本输入**（由上层 voice_input_bar 兜底）：两者都不可用时用户打字。
///
/// 业务代码只依赖本服务，替换后端零改动。
class OfflineAsrService {
  OfflineAsrService._();

  static final OfflineAsrService instance = OfflineAsrService._();

  /// 是否优先使用离线 sherpa-onnx 模型（默认 true）。
  ///
  /// 模型未下载 / 加载失败时自动回退系统原生；置 false 强制走系统原生。
  bool useNativeModel = true;

  /// 是否低端设备（低端设备 sherpa 推理较慢，可据此回退系统）。
  bool get isLowEnd => DeviceUtils.isLowEnd();

  /// 当前是否已启用 sherpa-onnx 离线识别（模型已加载）。
  bool get nativeActive => SherpaAsrService.instance.isModelLoaded;

  // -------------------- 能力抽象层（跨端统一入口） --------------------

  /// 降级链实现（缓存）。
  AsrProvider? _chain;

  /// 当前生效的识别实现。
  ///
  /// 由 [ProviderFactory] 按平台装配：
  /// - 鸿蒙 → 离线 only（系统识别不可用）；
  /// - iOS / 标准 Android → 离线优先，未下载时才退系统；
  /// - [useNativeModel] 置 false → 只用系统实现（保留旧语义）。
  AsrProvider get provider {
    final AsrProvider? c = _chain;
    if (c != null) return c;
    if (useNativeModel) {
      return _chain = ProviderFactory.instance.asr;
    }
    return _chain = AsrChain(
      providers: <AsrProvider>[
        SystemAsrProvider(),
        const TextFallbackAsrProvider(),
      ],
      policy: AsrPolicy.systemFirst,
    );
  }

  // -------------------- 初始化 --------------------

  /// 幂等初始化：优先尝试加载 sherpa-onnx 离线模型；失败回退系统原生。
  ///
  /// 返回「是否有可用识别能力」（sherpa 已加载 或 系统原生可用）。
  Future<bool> initialize() async {
    if (useNativeModel && await _tryLoadNativeModel()) {
      debugPrint('[ASR] OfflineAsrService → sherpa-onnx 离线识别已就绪');
      return true;
    }
    debugPrint('[ASR] OfflineAsrService → 回退系统原生识别');
    return provider.initialize();
  }

  /// 预热 ASR（不申请麦克风权限）：优先 sherpa 绑定，回退系统引擎预热。
  Future<void> warmUp() async {
    if (useNativeModel && await _tryLoadNativeModel()) {
      debugPrint('[ASR] OfflineAsrService.warmUp → sherpa-onnx 已预热');
      return;
    }
    debugPrint('[ASR] OfflineAsrService.warmUp → 预热系统端侧识别引擎');
    await provider.warmUp();
  }

  /// 尝试加载 sherpa-onnx 模型（幂等：已加载直接返回 true）。
  ///
  /// 模型目录为沙盒 `models/asr/`，需含 encoder/decoder/joiner.onnx + tokens.txt。
  Future<bool> _tryLoadNativeModel() async {
    final SherpaAsrService native = SherpaAsrService.instance;
    if (native.isModelLoaded) return true;
    final String? dir = await asrModelDirectory();
    if (dir == null) return false;
    return native.loadModel(dir);
  }

  /// 解析 sherpa-onnx 模型目录（沙盒 `models/asr/`），文件齐全返回路径，否则 null。
  Future<String?> asrModelDirectory() async {
    try {
      final Directory models = await ModelPaths.modelsDirectory();
      final Directory dir = Directory(p.join(models.path, 'asr'));
      if (!await dir.exists()) return null;
      for (final String name in <String>[
        'encoder.onnx',
        'decoder.onnx',
        'joiner.onnx',
        'tokens.txt',
      ]) {
        final File f = File(p.join(dir.path, name));
        if (!await f.exists()) return null;
      }
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  // -------------------- 识别 --------------------

  /// 开始聆听（按住说话）。[onResult] 实时回调（partial=true 中间结果，
  /// partial=false 最终结果）。返回是否成功开始。
  Future<bool> startListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    final SherpaAsrService native = SherpaAsrService.instance;
    if (native.isModelLoaded) {
      return native.startListening(onResult: onResult);
    }
    // 回退系统原生（鸿蒙上由 AsrChain 自动跳过 → 直接提示文字输入）。
    return provider.startListening(onResult: onResult);
  }

  /// 开始持续聆听（远场语音 / 试衣镜预留）。
  Future<bool> startContinuousListening({
    required void Function(String text, bool isFinal) onResult,
  }) async {
    final SherpaAsrService native = SherpaAsrService.instance;
    if (native.isModelLoaded) {
      return native.startListening(onResult: onResult);
    }
    return provider.startContinuousListening(onResult: onResult);
  }

  /// 停止聆听并返回最终识别文本（无结果返回空串）。
  Future<String> stopListening() async {
    final SherpaAsrService native = SherpaAsrService.instance;
    if (native.isModelLoaded && native.isListening) {
      return native.stopListening();
    }
    return provider.stopListening();
  }

  /// 取消聆听并丢弃结果。
  Future<void> cancelListening() async {
    final SherpaAsrService native = SherpaAsrService.instance;
    if (native.isListening) {
      await native.cancel();
      return;
    }
    await provider.cancelListening();
  }
}
