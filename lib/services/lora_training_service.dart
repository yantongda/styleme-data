import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants.dart';
import '../core/personalization_model.dart';
import '../core/personalization_service.dart';

/// 个性化 LoRA 训练管线（端侧数据准备 + 适配器管理）。
///
/// **职责边界（诚实声明）**：
/// - llama.cpp 端侧**只支持 LoRA 推理加载**（`llama_adapter_lora`），不支持
///   端侧训练 —— 训练在端外完成（用户把导出的 JSONL 喂给任意 LoRA 训练
///   工具，再把产出的 adapter GGUF 导回本应用）；
/// - `llama_cpp_dart 0.2.2` 的 `ModelParams` **尚未封装** lora API，因此
///   [kLoraLoadSupported] = false：本服务完成「导出训练集 → 导入适配器 →
///   登记路径 → 下发到 [LlmEngineConfig.loraPath]」的全链路，待库升级封装
///   adapter API 后，LLM isolate 侧直接消费该字段即可生效（配置先行，接入
///   零改动）。
///
/// **隐私**：样本与适配器只存沙盒，导出由用户显式触发，数据不自动离开设备。
class LoraTrainingService {
  LoraTrainingService._();

  static final LoraTrainingService instance = LoraTrainingService._();

  /// llama_cpp_dart 0.2.2 未封装 lora adapter API（升级后置 true）。
  static const bool kLoraLoadSupported = false;

  /// SharedPreferences key：已导入适配器路径。
  static const String kPrefsAdapterPath = 'lora_adapter_path';

  /// 适配器落盘固定名（单适配器，导入即覆盖）。
  static const String kAdapterFileName = 'adapter.gguf';

  /// 沙盒根目录覆盖（单元测试注入临时目录）。
  static Future<Directory> Function()? baseDirOverride;

  Future<Directory> _base() async {
    final Directory base = baseDirOverride != null
        ? await baseDirOverride!()
        : await getApplicationDocumentsDirectory();
    return base;
  }

  /// lora 目录：docs/lora/（不存在则创建）。
  Future<Directory> loraDirectory() async {
    final Directory base = await _base();
    final Directory dir = Directory(p.join(base.path, 'lora'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  // ==================== 适配器管理 ====================

  /// 当前适配器路径（未导入或文件已丢失返回 null）。
  Future<String?> loraAdapterPath() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? path = prefs.getString(kPrefsAdapterPath);
    if (path == null || path.isEmpty) return null;
    if (!File(path).existsSync()) return null;
    return path;
  }

  /// 导入 LoRA 适配器（校验扩展名 + 非空 → 复制进沙盒 → 登记路径）。
  ///
  /// 返回落盘后的路径；校验失败抛 [ArgumentError]（UI 层转提示）。
  Future<String> importLoraAdapter(String sourcePath) async {
    final File src = File(sourcePath);
    if (p.extension(sourcePath).toLowerCase() != '.gguf') {
      throw ArgumentError('LoRA 适配器须为 .gguf 格式（llama.cpp adapter）');
    }
    if (!src.existsSync()) {
      throw ArgumentError('源文件不存在：$sourcePath');
    }
    if (src.lengthSync() == 0) {
      throw ArgumentError('源文件为空');
    }
    final Directory dir = await loraDirectory();
    final File dest = File(p.join(dir.path, kAdapterFileName));
    await src.copy(dest.path);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(kPrefsAdapterPath, dest.path);
    debugPrint('LoRA 适配器已导入：${dest.path}');
    return dest.path;
  }

  /// 清除适配器（删除沙盒文件 + 登记项）。
  Future<void> clearLoraAdapter() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? path = prefs.getString(kPrefsAdapterPath);
    if (path != null && path.isNotEmpty) {
      final File f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
    await prefs.remove(kPrefsAdapterPath);
  }

  // ==================== 训练数据导出 ====================

  /// 把个性化反馈样本导出为 JSONL（每行一个 chat 对话），供端外 LoRA 训练。
  ///
  /// 返回 (文件路径, 样本条数)；无样本时条数为 0 且不写文件。
  Future<(String, int)> exportTrainingJsonl() async {
    await PersonalizationService.instance.init();
    final List<PersonalizationSample> samples =
        PersonalizationService.instance.samples;
    if (samples.isEmpty) {
      return ('', 0);
    }
    final StringBuffer sb = StringBuffer();
    int count = 0;
    for (final PersonalizationSample s in samples) {
      final String? line = sampleToChatJsonl(s);
      if (line == null) continue;
      sb.writeln(line);
      count++;
    }
    if (count == 0) return ('', 0);
    final Directory base = await _base();
    final Directory dir = Directory(p.join(base.path, 'personalization'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final File out = File(p.join(dir.path, 'training_export.jsonl'));
    await out.writeAsString(sb.toString(), flush: true);
    return (out.path, count);
  }

  /// 把一条 48 维特征样本逆映射为 chat JSONL 行（纯函数可测）。
  ///
  /// 特征布局见 `personalization_service.dart` 的 `extractItemFeatures`：
  /// 0..4 品类 / 5..24 颜色 / 25..29 季节 / 30..33 版型 / 34..37 图案
  /// / 38..43 材质 hash 桶（不可逆，跳过）/ 44..46 场合匹配 / 47 穿次归一。
  /// 无法恢复语义（全零段）时返回 null。
  static String? sampleToChatJsonl(PersonalizationSample s) {
    final String? desc = _describeFeatures(s.features);
    if (desc == null) return null;
    final String occasion = _occasionFromFeatures(s.features);
    final String verdict = s.label >= 0.5 ? '我采纳了这套搭配' : '我不喜欢这套搭配';
    final Map<String, Object?> chat = <String, Object?>{
      'messages': <Object?>[
        <String, Object?>{
          'role': 'system',
          'content': '你是用户的私人穿搭助手，请根据用户的反馈学习其穿衣偏好，'
              '后续推荐时优先符合用户已接受的风格、避开被拒绝的风格。',
        },
        <String, Object?>{
          'role': 'user',
          'content': '$occasion，你给我推荐了：$desc。',
        },
        <String, Object?>{
          'role': 'assistant',
          'content': verdict,
        },
      ],
    };
    return jsonEncode(chat);
  }

  /// 从 one-hot 段恢复中文描述；全零（无有效语义）返回 null。
  static String? _describeFeatures(List<double> f) {
    if (f.length < PersonalizationModel.inputDim) return null;
    final List<String> parts = <String>[];

    String? oneHot(int start, int end, List<String> names) {
      for (int i = start; i < end && i - start < names.length; i++) {
        if (f[i] > 0.5) return names[i - start];
      }
      return null;
    }

    final String? category = oneHot(0, 5, kCategoryOrder);
    if (category != null) parts.add(categoryLabel(category));
    final String? color =
        oneHot(5, 25, kColorMap.keys.toList());
    if (color != null) parts.add('$color色系');
    final String? season = oneHot(
      25, 30, <String>['春夏', '夏季', '秋季', '冬季', '四季'],
    );
    if (season != null) parts.add('$season款');
    final String? fit = oneHot(
      30, 34, <String>['修身', '常规', '宽松', '其他版型'],
    );
    if (fit != null) parts.add('$fit剪裁');
    final String? pattern = oneHot(
      34, 38, <String>['纯色', '条纹', '格纹', '印花'],
    );
    if (pattern != null) parts.add(pattern);

    if (parts.isEmpty) return null;
    return parts.join('、');
  }

  /// 从场合匹配位粗略恢复场合（44=运动 / 45=正式类 / 46=通勤或日常）。
  static String _occasionFromFeatures(List<double> f) {
    if (f.length < 47) return '日常';
    if (f[44] >= 0.9) return '运动';
    if (f[45] >= 0.9) return '正式场合';
    if (f[46] >= 0.9) return '通勤';
    return '日常';
  }
}
