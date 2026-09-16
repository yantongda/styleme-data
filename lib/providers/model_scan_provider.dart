import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/model_scan_service.dart';

/// 启动后扫描到的本地模型文件列表（零网络）。
///
/// 由首页 / 模型管理页后台扫描写入；首页据此展示「发现已下载的模型，点击加载」
/// 提示条，点击即自动加载并生效。
final StateProvider<List<ScannedModelFile>> discoveredModelsProvider =
    StateProvider<List<ScannedModelFile>>((Ref ref) => const <ScannedModelFile>[]);
