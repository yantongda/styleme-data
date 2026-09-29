import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/model_manager.dart';
import '../core/model_path_store.dart';
import '../core/model_paths.dart';

/// 扫描到的本地模型文件（零网络：纯本地目录扫描，不上传任何数据）。
class ScannedModelFile {
  final String path;
  final String fileName;
  final int sizeBytes;
  final ModelType type;

  /// 文件修改时间（展示用）。
  final DateTime? modified;

  /// 是否已加载（首页提示条标记载入状态）。
  final bool loaded;

  const ScannedModelFile({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    required this.type,
    this.modified,
    this.loaded = false,
  });

  ScannedModelFile copyWith({bool? loaded}) => ScannedModelFile(
        path: path,
        fileName: fileName,
        sizeBytes: sizeBytes,
        type: type,
        modified: modified,
        loaded: loaded ?? this.loaded,
      );

  /// 大小可读文本（MB）。
  String get sizeLabel => '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  /// 修改时间可读文本（如「08-29 14:30」），无则空串。
  String get modifiedLabel {
    final DateTime? m = modified;
    if (m == null) return '';
    final String mm = m.month.toString().padLeft(2, '0');
    final String dd = m.day.toString().padLeft(2, '0');
    final String hh = m.hour.toString().padLeft(2, '0');
    final String mi = m.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$mi';
  }

  String get typeLabel {
    switch (type) {
      case ModelType.llm:
        return 'LLM';
      case ModelType.imageRecognition:
        return '图像识别';
      case ModelType.segmentation:
        return '图像分割';
      case ModelType.asr:
        return '语音识别';
      case ModelType.tts:
        return '语音合成';
      case ModelType.voiceprint:
        return '声纹';
      case ModelType.diffusion:
        return '扩散模型';
      case ModelType.kws:
        return '语音唤醒';
    }
  }
}

/// 本地模型扫描与加载服务（零网络）。
///
/// 扫描手机常见目录（Download / Documents / App 沙盒 / 存储根一级等）中的模型
/// 文件（GGUF / TFLite / ONNX / BIN），递归深度 3，按大小降序，展示文件名 /
/// 大小 / 修改时间；发现后由 [loadScannedModel] 写入路径配置并交给统一后端加载。
///
/// 业务代码只依赖此服务，不感知具体目录细节；模型管理页与首页共用同一套扫描。
class ModelScanService {
  ModelScanService._();

  static final ModelScanService instance = ModelScanService._();

  /// 支持的模型扩展名。
  static const Set<String> _kModelExts = <String>{
    '.gguf', '.tflite', '.onnx', '.bin',
  };

  /// 常见模型存放目录（越靠前越常见；不可访问目录会被跳过）。
  static const List<String> _kScanRoots = <String>[
    '/storage/emulated/0/Download',
    '/storage/emulated/0/Download/Model',
    '/storage/emulated/0/Download/model',
    '/storage/emulated/0/Documents',
    '/storage/emulated/0/models',
    '/storage/emulated/0/Android/data/com.styleme.app/files',
    '/storage/emulated/0/Android/data/com.styleme.app/files/models',
    // 存储根一级目录（仅扫描顶层文件 + 各一级子目录的直系文件，不深递归，
    // 避免遍历整个存储造成卡顿）。
    '/storage/emulated/0',
  ];

  /// 根据文件扩展名推断模型类型（.gguf→LLM，.tflite→图像识别，
  /// .onnx→分割，.bin→声纹）；不匹配返回 null。供扫描与手动路径加载共用。
  static ModelType? typeOfExt(String ext) {
    switch (ext) {
      case '.gguf':
        return ModelType.llm;
      case '.tflite':
        return ModelType.imageRecognition;
      case '.onnx':
        return ModelType.segmentation;
      case '.bin':
        return ModelType.voiceprint;
      default:
        return null;
    }
  }

  /// 扫描手机常见目录中的模型文件（递归深度 3，按大小降序）。
  ///
  /// - 存储根 `/storage/emulated/0` 仅扫描一级（顶层文件 + 各一级子目录直系文件），
  ///   其余目录递归至深度 3；
  /// - 过滤 < 1MB 的文件（模型至少应大于 1MB）；
  /// - 去重（同路径）+ 过滤已生效的 LLM 路径（已加载的不重复提示）；
  /// - 失败（无权限 / 目录不存在）静默跳过，不阻塞。
  Future<List<ScannedModelFile>> scanForModels({int maxDepth = 3}) async {
    final List<ScannedModelFile> found = <ScannedModelFile>[];
    try {
      for (final String root in _kScanRoots) {
        try {
          final Directory dir = Directory(root);
          if (!await dir.exists()) continue;
          // 存储根只扫一级，避免遍历全机。
          final int rootMax = root == '/storage/emulated/0' ? 1 : maxDepth;
          await _collect(dir, found, depth: 0, maxDepth: rootMax);
        } catch (_) {
          // 无权限 / 目录不存在：跳过该根目录。
        }
      }
      // 应用沙盒 models/（必然可访问）。
      try {
        final Directory sandbox = await ModelPaths.modelsDirectory();
        if (await sandbox.exists()) {
          await _collect(sandbox, found, depth: 0, maxDepth: maxDepth);
        }
      } catch (_) {}
    } catch (_) {
      // 扫描整体兜底（极端环境）。
    }

    // 去重 + 过滤已生效的 LLM 路径。
    final Set<String> seen = <String>{};
    final String? activeLlm = await ModelPaths.currentPath(ModelType.llm);
    found.retainWhere((ScannedModelFile m) {
      if (!seen.add(m.path)) return false;
      if (m.type == ModelType.llm && activeLlm != null && m.path == activeLlm) {
        return false; // 已加载的 LLM 不再提示。
      }
      return true;
    });
    // 按大小降序（大文件通常是主模型，优先展示）。
    found.sort((ScannedModelFile a, ScannedModelFile b) =>
        b.sizeBytes.compareTo(a.sizeBytes));
    return found;
  }

  /// 递归收集模型文件（深度 ≤ maxDepth，跳过隐藏目录）。
  Future<void> _collect(
    Directory dir,
    List<ScannedModelFile> out, {
    required int depth,
    required int maxDepth,
  }) async {
    if (depth > maxDepth) return;
    await for (final FileSystemEntity e in dir.list()) {
      try {
        if (e is Directory) {
          if (p.basename(e.path).startsWith('.')) continue;
          await _collect(e, out, depth: depth + 1, maxDepth: maxDepth);
        } else if (e is File) {
          final String ext = p.extension(e.path).toLowerCase();
          if (!_kModelExts.contains(ext)) continue;
          final FileStat stat = await e.stat();
          final int size = stat.size;
          // 过滤过小文件（模型至少应 > 1MB）。
          if (size < 1024 * 1024) continue;
          final ModelType? type = typeOfExt(ext);
          if (type == null) continue;
          out.add(ScannedModelFile(
            path: e.path,
            fileName: p.basename(e.path),
            sizeBytes: size,
            type: type,
            modified: stat.modified,
          ));
        }
      } catch (_) {
        // 单个文件读取失败跳过。
      }
    }
  }

  /// 加载扫描到的模型：写入路径配置 + 调用统一后端加载（llama.cpp / 文件校验）。
  /// 返回是否加载成功（成功即生效，推荐引擎后续自动走大模型）。
  Future<bool> loadScannedModel(ScannedModelFile m) async {
    final File f = File(m.path);
    if (!await f.exists()) return false;
    try {
      // 1) 写入自定义路径（后续 runInference 直接用该路径）。
      await ModelPathStore.instance.setPath(m.type, m.path);
      // 2) 尝试用统一后端加载。
      final bool ok = await ModelManager.instance.loadModel(m.type, m.path);
      return ok;
    } catch (_) {
      return false;
    }
  }
}
