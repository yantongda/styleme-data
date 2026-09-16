import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'constants.dart';
import 'model_config.dart';
import 'model_path_store.dart';
import 'model_type.dart';

/// 模型文件路径解析（**单一来源**）。
///
/// 所有模型路径解析（ModelManager / LocalLlm / LLMService / 下载服务）统一
/// 走本文件，避免三处重复的目录扫描逻辑。业务代码只关心「拿到当前模型
/// 路径」，具体文件从哪来（预置 / 下载 / 自训练替换）由本层与
/// [ModelPathStore] 决定。
class ModelPaths {
  ModelPaths._();

  /// 沙盒 models/ 目录（不存在则创建）。
  ///
  /// 测试可注入 [modelsDirOverride] 覆盖为临时目录。
  static Future<Directory> Function()? modelsDirOverride;

  static Future<Directory> modelsDirectory() async {
    final Future<Directory> Function()? ov = modelsDirOverride;
    if (ov != null) return ov();
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, kModelsDir));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 解析某类型模型的**默认**路径（未配置自定义路径时使用）：
  /// - 优先精确匹配注册表默认文件名（如 `qwen2.5-1.5b-instruct-q4_k_m.gguf`）；
  /// - 否则回退目录下同扩展名首个文件（按文件名排序）；
  /// - 无默认文件名（asr/tts 走系统原生）或目录无匹配文件返回 null。
  static Future<String?> resolveDefault(ModelType type) async {
    final ModelConfig cfg = type.config;
    final String ext = cfg.fileExtension;
    if (ext.isEmpty) return null; // asr/tts：系统原生能力，无独立模型文件。
    try {
      final Directory dir = await modelsDirectory();
      if (!await dir.exists()) return null;
      final List<File> files = (await dir.list().toList())
          .whereType<File>()
          .where((File f) => p.extension(f.path).toLowerCase() == '.$ext')
          .toList();
      if (files.isEmpty) return null;
      final String defName = cfg.defaultFileName.toLowerCase();
      if (defName.isNotEmpty) {
        for (final File f in files) {
          if (p.basename(f.path).toLowerCase() == defName) {
            return f.path;
          }
        }
        return null; // 默认名未命中：严格模式（不随意回退，避免误用其他模型）。
      }
      files.sort((File a, File b) => a.path.compareTo(b.path));
      return files.first.path;
    } catch (_) {
      return null;
    }
  }

  /// 统一取某类型的**当前生效路径**，优先级（仅 LLM 有开发模式层）：
  /// 1. **开发模式路径** `dev_model_path`（LLM 专用；文件必须真实存在，
  ///    否则视为未配置继续回退——开发者把 GGUF 放手机任意存储即可测试）；
  /// 2. 自定义路径（[ModelPathStore] `model_path_<type>`）；
  /// 3. 预置默认（沙盒 `models/`）。
  ///
  /// 都没有返回 null（调用方按注册表/能力兜底）。注意：LLM 在沙盒无精确名
  /// 但有其他 gguf 时仍回退首个 gguf；其余类型严格匹配默认名。任何异常
  /// （如测试环境无 SharedPreferences / path_provider）静默返回 null
  /// （视为无模型，由规则推理 / 系统原生能力兜底）。
  static Future<String?> currentPath(ModelType type) async {
    try {
      // 1) 开发模式路径（LLM 专用，文件存在性校验；不存在则回退）。
      if (type == ModelType.llm) {
        final String? dev =
            await ModelPathStore.instance.devModelPath();
        if (dev != null && dev.isNotEmpty && await File(dev).exists()) {
          return dev;
        }
      }
      // 2) 自定义路径。
      final String? custom = await ModelPathStore.instance.pathOf(type);
      if (custom != null && custom.isNotEmpty) return custom;
      // 3) 预置默认。
      if (type == ModelType.llm) return await _resolveLlmFallback();
      return await resolveDefault(type);
    } catch (_) {
      return null;
    }
  }

  /// LLM 专用：优先精确名，否则回退目录下任意 `.gguf`（既有行为）。
  static Future<String?> _resolveLlmFallback() async {
    try {
      final Directory dir = await modelsDirectory();
      if (!await dir.exists()) return null;
      final List<File> ggufs = (await dir.list().toList())
          .whereType<File>()
          .where((File f) => p.extension(f.path).toLowerCase() == '.gguf')
          .toList();
      if (ggufs.isEmpty) return null;
      for (final File f in ggufs) {
        if (p.basename(f.path).toLowerCase() == kLlmModelFileName) {
          return f.path;
        }
      }
      ggufs.sort((File a, File b) => a.path.compareTo(b.path));
      return ggufs.first.path;
    } catch (_) {
      return null;
    }
  }
}
