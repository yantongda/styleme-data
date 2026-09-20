import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/model_type.dart';
import 'model_scan_service.dart';
import 'voice_pack_service.dart';

/// 通过系统「分享 / 打开方式」导入模型文件的桥接服务（零网络、零新依赖）。
///
/// 原生侧（MainActivity）在收到 `ACTION_VIEW` / `ACTION_SEND` 的模型文件后，
/// 将解析出的本地路径经 MethodChannel（`com.styleme.app/shared_file`）推给本服务；
/// 冷启动时路径先暂存于原生侧，应用就绪后由 [init] 主动拉取一次。
///
/// 收到路径后按扩展名判断模型类型，复用 [ModelScanService.loadScannedModel]
/// 写入路径配置并交给统一后端加载，业务代码零改动。适用于华为鸿蒙等无法通过
/// 存储权限 / SAF 访问 Download 中 GGUF 的场景。
class SharedModelImportService {
  SharedModelImportService._();

  static final SharedModelImportService instance = SharedModelImportService._();

  static const String _kChannel = 'com.styleme.app/shared_file';

  final MethodChannel _channel = const MethodChannel(_kChannel);

  final StreamController<SharedImportResult> _controller =
      StreamController<SharedImportResult>.broadcast();

  /// 导入结果流（UI 可订阅展示 SnackBar / 刷新发现列表）。
  Stream<SharedImportResult> get onImported => _controller.stream;

  bool _initialized = false;

  /// 初始化：注册原生→Dart 回调，并拉取冷启动暂存的分享路径。幂等。
  void init() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleNativeCall);
    // 冷启动：原生侧已在 onCreate 暂存分享路径，这里主动拉取一次。
    _channel
        .invokeMethod<String?>('getPendingSharedFile')
        .then((String? path) {
      if (path != null && path.isNotEmpty) _importPath(path);
    }).catchError((Object _) {});
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onSharedFile') {
      final String? path = call.arguments as String?;
      if (path != null && path.isNotEmpty) _importPath(path);
    }
    return null;
  }

  void _importPath(String path) {
    // 语音包文件优先路由（.onnx / .onnx.json / tokens.txt / lexicon.txt /
    // *.fst → 自定义语音包导入；可分多次分享补齐一个包）。
    // 说明：.onnx 原先按扩展名映射为分割模型，但分割后端实际消费 .tflite，
    // 该路径此前不可用——改投语音包导入是净收益。
    if (_isVoicePackFile(p.basename(path).toLowerCase())) {
      _importVoicePackFile(path);
      return;
    }
    final String ext = p.extension(path).toLowerCase();
    final ModelType? type = ModelScanService.typeOfExt(ext);
    if (type == null) {
      _controller.add(SharedImportResult(
        success: false,
        fileName: p.basename(path),
        message: '不支持的模型格式：$ext',
      ));
      return;
    }
    _loadModel(path, type);
  }

  /// 是否语音包成员文件（按文件名判断，.onnx.json 的 extension 是 .json）。
  static bool _isVoicePackFile(String lowerBasename) {
    return lowerBasename.endsWith('.onnx') ||
        lowerBasename.endsWith('.onnx.json') ||
        lowerBasename == 'tokens.txt' ||
        lowerBasename == 'lexicon.txt' ||
        lowerBasename.endsWith('.fst');
  }

  /// 分享导入语音包成员文件（未识别为成员文件时回退不支持的格式提示）。
  Future<void> _importVoicePackFile(String path) async {
    final String? packId =
        await VoicePackService.instance.receiveSharedFile(path);
    _controller.add(SharedImportResult(
      success: packId != null,
      fileName: p.basename(path),
      message: packId != null
          ? (VoicePackService.instance.lastError ?? '已导入语音包文件')
          : (VoicePackService.instance.lastError ?? '语音包导入失败'),
    ));
  }

  Future<void> _loadModel(String path, ModelType type) async {
    try {
      final File f = File(path);
      if (!await f.exists()) {
        _controller.add(SharedImportResult(
          success: false,
          fileName: p.basename(path),
          message: '文件不存在',
        ));
        return;
      }
      final int size = await f.length();
      final modified = (await f.stat()).modified;
      final ScannedModelFile m = ScannedModelFile(
        path: path,
        fileName: p.basename(path),
        sizeBytes: size,
        type: type,
        modified: modified,
      );
      final bool ok = await ModelScanService.instance.loadScannedModel(m);
      _controller.add(SharedImportResult(
        success: ok,
        fileName: m.fileName,
        message: ok ? '已通过分享导入并加载' : '加载失败，请检查文件是否完整',
      ));
    } catch (e) {
      _controller.add(SharedImportResult(
        success: false,
        fileName: p.basename(path),
        message: '导入异常：$e',
      ));
    }
  }
}

/// 分享导入结果。
class SharedImportResult {
  final bool success;
  final String fileName;
  final String message;

  const SharedImportResult({
    required this.success,
    required this.fileName,
    required this.message,
  });
}
