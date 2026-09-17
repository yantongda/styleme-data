import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show Size;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/model_paths.dart';
import '../core/model_type.dart';
import '../models/user_profile.dart';
import '../widgets/body_model_canvas.dart';

/// 一次试穿图生成的结果。
class TryOnImageResult {
  /// 生成图片的落盘绝对路径（PNG）。
  final String imagePath;

  /// 是否由真实扩散模型生成（当前恒为 false，见
  /// [TryOnDiffusionService.kDiffusionRunSupported]）。
  final bool usedDiffusionModel;

  /// 中文说明（告知用户本次走的是扩散生成还是程序化合成）。
  final String note;

  const TryOnImageResult({
    required this.imagePath,
    required this.usedDiffusionModel,
    required this.note,
  });
}

/// AI 试穿图生成服务（diffusion 后端的业务接入点）。
///
/// 三级策略（绝不阻断，全部零网络）：
/// 1. **扩散模型**：[kDiffusionRunSupported] 置 true 且模型文件已配置时，
///    由 [runDiffusion] 走端侧 ONNX Runtime 生成真实试穿图（待集成）；
/// 2. **程序化合成**（当前生效路径）：[renderTryOnPng] 离屏渲染参数化
///    人体 + 衣物贴图，与试穿预览屏幕所见完全一致；
/// 3. **落盘**：PNG 写入应用沙盒 `tryon/` 目录（测试可注入目录），
///    文件名 `tryon_<时间戳>.png`，可直接供商店截图管线复用
///    （tool/build_store_screenshots.py --ingest）。
///
/// 隐私：模型检测仅读本地文件存在性；生成全程本地计算，零网络。
class TryOnDiffusionService {
  TryOnDiffusionService._();

  /// 全局单例。
  static final TryOnDiffusionService instance = TryOnDiffusionService._();

  /// ONNX 扩散运行时是否已接入。
  ///
  /// 当前 **false（诚实声明）**：端侧 ONNX Runtime 尚未集成，扩散模型
  /// 文件（`diffusion.onnx`，见 kModelConfigs）就位后仅做存在性校验。
  /// 集成运行时后置 true 并实现 [runDiffusion]，本服务自动切换为真实
  /// 扩散生成；推理失败仍逐级回退程序化合成，UI 不阻断。
  static bool get kDiffusionRunSupported => false;

  /// 输出目录覆盖（测试注入；null 用应用沙盒 documents/tryon）。
  Directory Function()? outDirOverride;

  /// 扩散模型文件是否已配置就位。
  ///
  /// 读取失败（测试环境无 path_provider 等）按未配置处理，不抛异常。
  Future<bool> hasDiffusionModel() async {
    try {
      return await ModelPaths.currentPath(ModelType.diffusion) != null;
    } catch (_) {
      return false;
    }
  }

  /// 生成当前整套搭配的试穿图并落盘。
  ///
  /// [layers] 与试穿预览页共用 [GarmentLayer] 构建（衣物落位逻辑一致）；
  /// [viewScaleX]/[viewLeanDeg] 来自 POSE 视角参数，保持导出图与屏幕一致。
  Future<TryOnImageResult> generateTryOnImage({
    double heightCm = 165,
    Size outputSize = const Size(720, 1280),
    UserProfile? profile,
    List<GarmentLayer> layers = const <GarmentLayer>[],
    double viewScaleX = 1.0,
    double viewLeanDeg = 0.0,
  }) async {
    final bool hasModel = await hasDiffusionModel();

    Uint8List png;
    bool used = false;
    String note;
    if (kDiffusionRunSupported && hasModel) {
      try {
        png = await runDiffusion(
          heightCm: heightCm,
          outputSize: outputSize,
          profile: profile,
          layers: layers,
        );
        used = true;
        note = '扩散模型生成';
      } catch (_) {
        png = await _renderProcedural(
          heightCm: heightCm,
          outputSize: outputSize,
          profile: profile,
          layers: layers,
          viewScaleX: viewScaleX,
          viewLeanDeg: viewLeanDeg,
        );
        note = '扩散推理失败，已回退程序化合成';
      }
    } else if (hasModel) {
      png = await _renderProcedural(
        heightCm: heightCm,
        outputSize: outputSize,
        profile: profile,
        layers: layers,
        viewScaleX: viewScaleX,
        viewLeanDeg: viewLeanDeg,
      );
      note = '扩散模型已就位，ONNX 运行时未接入：本次程序化合成';
    } else {
      png = await _renderProcedural(
        heightCm: heightCm,
        outputSize: outputSize,
        profile: profile,
        layers: layers,
        viewScaleX: viewScaleX,
        viewLeanDeg: viewLeanDeg,
      );
      note = '未配置扩散模型：程序化合成（本地几何渲染）';
    }

    final Directory base =
        outDirOverride?.call() ?? await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, 'tryon'));
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final DateTime now = DateTime.now();
    final String mm = now.month.toString().padLeft(2, '0');
    final String dd = now.day.toString().padLeft(2, '0');
    final String hh = now.hour.toString().padLeft(2, '0');
    final String mi = now.minute.toString().padLeft(2, '0');
    final String ss = now.second.toString().padLeft(2, '0');
    final String ms = now.millisecond.toString().padLeft(3, '0');
    final File out = File(p.join(
      dir.path,
      'tryon_${now.year}$mm${dd}_$hh$mi${ss}_$ms.png',
    ));
    await out.writeAsBytes(png, flush: true);

    return TryOnImageResult(
      imagePath: out.path,
      usedDiffusionModel: used,
      note: note,
    );
  }

  /// 程序化合成：离屏渲染（与试穿预览共用同一套绘制，所见即所得）。
  Future<Uint8List> _renderProcedural({
    required double heightCm,
    required Size outputSize,
    UserProfile? profile,
    required List<GarmentLayer> layers,
    required double viewScaleX,
    required double viewLeanDeg,
  }) {
    return renderTryOnPng(
      heightCm: heightCm,
      size: outputSize,
      profile: profile,
      layers: layers,
      viewScaleX: viewScaleX,
      viewLeanDeg: viewLeanDeg,
    );
  }

  /// 真实扩散推理占位（接入 ONNX Runtime 后实现）。
  ///
  /// 约定：输入为参数化场景描述与衣物图层，输出为生成图 PNG 字节流。
  /// 实现前调用必抛 [UnsupportedError]，由调用方捕获并回退程序化合成。
  Future<Uint8List> runDiffusion({
    required double heightCm,
    required Size outputSize,
    UserProfile? profile,
    required List<GarmentLayer> layers,
  }) async {
    throw UnsupportedError(
      '扩散推理后端未接入：请集成端侧 ONNX Runtime 并放置 diffusion.onnx，'
      '随后将 kDiffusionRunSupported 置 true 并在本方法实现生成逻辑',
    );
  }
}
