import 'dart:async';

import 'package:flutter/services.dart';

/// 端侧 WAV 播放器（零网络、零额外依赖）。
///
/// 通过 `MethodChannel('styleme.ttsAudio')` 调用原生层播放 WAV：
/// - Android：`MediaPlayer` 直接播放本地文件（ExoPlayer/AVPlayer 之外的轻量方案，
///   无 GMS 依赖，华为可用）；
/// - iOS：`AVAudioPlayer` 加载本地文件播放。
///
/// 设计要点：
/// - **零额外 pub 依赖**：仅用 Flutter 自带的 `services.dart`，离线可解析、不触发
///   零网络红线（无 `http`/网络包）；
/// - **优雅降级**：原生层未接入（测试环境 / 尚未集成原生分支）或播放失败时返回
///   `false`，由上层 TTS 服务自动回退系统原生 `flutter_tts`，保证「始终能发声」；
/// - WAV 由 `sherpa_onnx.writeWave` 在本地临时目录生成，播放完成后由调用方删除。
class TtsAudioPlayer {
  TtsAudioPlayer._();

  static const MethodChannel _channel =
      MethodChannel('styleme.ttsAudio');

  /// 播放本地 WAV 文件（端侧，无网络）。
  ///
  /// 返回是否成功播放：
  /// - `true`：原生层已成功播放（或开始播放并正常结束）；
  /// - `false`：原生层不可用（未注册 / 测试环境）/ 播放异常 / 超时 —— 上层应回退
  ///   系统 TTS 朗读文本。
  ///
  /// 任何异常（[MissingPluginException] / [PlatformException] / 超时）均被吞掉并
  /// 返回 `false`，不向上抛，避免影响主流程。
  static Future<bool> playWav(String path) async {
    try {
      final bool? ok = await _channel
          .invokeMethod<bool>('playWav', <String, dynamic>{'path': path})
          .timeout(const Duration(seconds: 30));
      return ok == true;
    } on MissingPluginException {
      // 原生层未注册（测试环境 / 尚未集成原生分支）：上层回退系统 TTS。
      return false;
    } on TimeoutException {
      return false;
    } catch (_) {
      // 其他平台异常（参数错误等）：安全降级。
      return false;
    }
  }

  /// 停止当前播放（用户主动打断）。原生层未接入时静默忽略。
  ///
  /// 不抛异常：原生未注册 / 已停止 / 超时均安全吞掉。
  static Future<void> stop() async {
    try {
      await _channel
          .invokeMethod<void>('stopWav')
          .timeout(const Duration(seconds: 3));
    } catch (_) {
      // 忽略：原生未接入或已停止。
    }
  }
}
