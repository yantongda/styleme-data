import 'package:shared_preferences/shared_preferences.dart';

import 'model_type.dart';

/// 模型路径配置（SharedPreferences 持久化）。
///
/// 每个模型类型存一个「当前路径」；**默认不存**（返回 null 即走
/// [ModelPaths.resolveDefault] 预置路径）。替换自训练模型时只需
/// `setPath(type, '.../llm_custom_v1.gguf')`，业务代码与统一接口零改动。
///
/// 另有**开发模式路径** `dev_model_path`（[ModelPaths] 中 LLM 加载优先
/// 于一切自定义/预置路径，且要求文件真实存在，方便开发者把 GGUF 放到
/// 手机任意存储位置直接测试）。设置页「长按版本号」可配置。
///
/// 隐私：仅存本地路径字符串，不涉及模型内容；无网络。
class ModelPathStore {
  ModelPathStore._();

  static final ModelPathStore instance = ModelPathStore._();

  static const String _kPrefix = 'model_path_';

  /// 开发模式路径 key（设置页长按版本号配置）。
  static const String kDevModelPathKey = 'dev_model_path';

  /// 读取某类型的自定义路径；未配置返回 null（使用预置默认）。
  Future<String?> pathOf(ModelType type) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString('$_kPrefix${type.name}');
  }

  /// 设置某类型的当前路径（指向自训练 / 下载的新模型文件）。
  ///
  /// 传空字符串等价于 [reset]（恢复预置默认）。
  Future<void> setPath(ModelType type, String path) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (path.isEmpty) {
      await prefs.remove('$_kPrefix${type.name}');
    } else {
      await prefs.setString('$_kPrefix${type.name}', path);
    }
  }

  /// 恢复预置默认（清除自定义路径）。
  Future<void> reset(ModelType type) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_kPrefix${type.name}');
  }

  /// 是否配置了自定义路径。
  Future<bool> hasCustom(ModelType type) async {
    final String? v = await pathOf(type);
    return v != null && v.isNotEmpty;
  }

  /// 开发模式 LLM 路径（`dev_model_path`）；未配置返回 null。
  ///
  /// 加载 LLM 时优先使用该路径（文件必须真实存在，否则回退默认沙盒路径）。
  Future<String?> devModelPath() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(kDevModelPathKey);
  }

  /// 设置开发模式 LLM 路径；传空字符串等价于 [clearDevModelPath]。
  Future<void> setDevModelPath(String path) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (path.isEmpty) {
      await prefs.remove(kDevModelPathKey);
    } else {
      await prefs.setString(kDevModelPathKey, path);
    }
  }

  /// 清除开发模式路径（恢复预置默认）。
  Future<void> clearDevModelPath() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.remove(kDevModelPathKey);
  }

  /// 是否已配置开发模式路径。
  Future<bool> hasDevModelPath() async {
    final String? v = await devModelPath();
    return v != null && v.isNotEmpty;
  }
}
