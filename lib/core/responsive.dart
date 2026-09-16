import 'package:flutter/material.dart';

import 'device_utils.dart';

// ==================== 组合预览渲染策略 ====================

/// 组合预览渲染策略。
///
/// - [ai]：AI 生成试穿图（自训扩散模型）。当前离线环境未集成模型，
///   与 [composite2d] 同样回退为 2D 贴图合成；模型接入后自动启用。
/// - [composite2d]：2D 贴图合成（固定竖版模板，重叠摆放单品）。
/// - [tiled]：平铺拼接（简单网格模板，无阴影/透明/重叠），最省算力与内存，
///   专供低端设备避免重绘与合成开销。
enum PreviewStrategy {
  /// AI 试穿（无模型时回退 2D）。
  ai,

  /// 2D 贴图合成。
  composite2d,

  /// 平铺拼接（轻量）。
  tiled,
}

/// 依据设备等级选择组合预览策略。
///
/// - high：优先 AI 试穿（[PreviewStrategy.ai]，无模型自动回退 2D）；
/// - medium：2D 贴图合成；
/// - low：平铺拼接（最省资源）。
PreviewStrategy previewStrategyForTier(DeviceTier tier) {
  switch (tier) {
    case DeviceTier.high:
      return PreviewStrategy.ai;
    case DeviceTier.medium:
      return PreviewStrategy.composite2d;
    case DeviceTier.low:
      return PreviewStrategy.tiled;
  }
}

/// 组合预览策略的可读中文名（设置页展示）。
String previewStrategyLabel(PreviewStrategy strategy) {
  switch (strategy) {
    case PreviewStrategy.ai:
      return 'AI 试穿图';
    case PreviewStrategy.composite2d:
      return '2D 贴图合成';
    case PreviewStrategy.tiled:
      return '平铺拼接（轻量）';
  }
}

/// 依据可用宽度计算网格列数，兼顾小屏不溢出与平板多列。
///
/// 断点：≥900dp → 4 列（平板）；≥600dp → 3 列（大屏手机/横屏）；
/// ≥360dp → 2 列（常规手机）；更窄仍取 2 列（卡片最小宽度约 150dp，
/// 1 列会浪费空间且放大单卡导致滚动过长）。
int gridColumnsForWidth(double width) {
  if (width >= 900) return 4;
  if (width >= 600) return 3;
  return 2;
}

// ==================== 屏幕形态（手机 / 平板 / 桌面 / 试衣镜） ====================

/// 屏幕形态分类（用于响应式布局切换）。
enum ScreenType {
  /// 手机（<600dp）：单列布局、小触控目标。
  phone,

  /// 平板 / 大屏手机横屏（600~899dp）：双列、中触控目标。
  tablet,

  /// 桌面 / 平板横屏（≥900dp）：多列、大触控目标。
  desktop,
}

/// 依据可用宽度推断屏幕形态。
///
/// 断点与 [gridColumnsForWidth] 保持一致：<600 手机；600~899 平板；
/// ≥900 桌面。试衣镜页面是独立的横屏优先形态，不走此分类。
ScreenType screenTypeForWidth(double width) {
  if (width >= 900) return ScreenType.desktop;
  if (width >= 600) return ScreenType.tablet;
  return ScreenType.phone;
}

/// 依据宽度计算动态字号缩放系数：以 360dp 为基准线性放大，封顶 1.35x，
/// 避免大屏上文字过度膨胀。试衣镜等远距离页面使用各自更大的显式字号。
double responsiveFontScaleForWidth(double width) {
  return (width / 360).clamp(1.0, 1.35);
}

/// 当前上下文的动态字号缩放系数（见 [responsiveFontScaleForWidth]）。
double responsiveFontScale(BuildContext context) {
  return responsiveFontScaleForWidth(MediaQuery.sizeOf(context).width);
}

/// 依据宽度计算触控目标尺寸：手机 48dp（Material 基线）、平板 56dp、
/// 桌面 64dp（远距离操作更容易点中）。
double touchTargetSizeForWidth(double width) {
  switch (screenTypeForWidth(width)) {
    case ScreenType.phone:
      return 48;
    case ScreenType.tablet:
      return 56;
    case ScreenType.desktop:
      return 64;
  }
}

/// 当前上下文的推荐触控目标尺寸（见 [touchTargetSizeForWidth]）。
double touchTargetSize(BuildContext context) {
  return touchTargetSizeForWidth(MediaQuery.sizeOf(context).width);
}

/// 依据宽度计算页面内边距：手机 16 / 平板 24 / 桌面 32。
EdgeInsets responsivePagePaddingForWidth(double width) {
  switch (screenTypeForWidth(width)) {
    case ScreenType.phone:
      return const EdgeInsets.all(16);
    case ScreenType.tablet:
      return const EdgeInsets.all(24);
    case ScreenType.desktop:
      return const EdgeInsets.all(32);
  }
}

/// 当前上下文的页面内边距（见 [responsivePagePaddingForWidth]）。
EdgeInsets responsivePagePadding(BuildContext context) {
  return responsivePagePaddingForWidth(MediaQuery.sizeOf(context).width);
}

/// 是否横屏（宽 > 高）。
bool isLandscape(BuildContext context) {
  final Size size = MediaQuery.sizeOf(context);
  return size.width > size.height;
}
