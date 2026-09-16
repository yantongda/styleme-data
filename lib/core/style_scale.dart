import 'package:flutter/widgets.dart';

/// 试衣镜 → 手机端的缩放基准（「以试衣镜为基准，手机端迁就适配」）。
///
/// 核心：试衣镜是等身长屏 9:20 竖屏，为**设计基准**（缩放系数 1.0x）；
/// 手机端按同一比例等比缩小（约 0.4x），布局、色彩、字体、动效完全一致。
///
/// 缩放系数按屏幕宽度分档（[scaleForWidth]）：
/// - < 600dp：手机（0.4x）
/// - 600~899dp：平板（0.7x）
/// - ≥ 900dp 竖屏：试衣镜（1.0x，基准）
///
/// 所有组件尺寸以「试衣镜基准值」定义，经 [scaled] 换算到当前端。
class StyleScale {
  StyleScale._();

  // -------------------- 缩放系数 --------------------

  /// 手机端缩放系数。
  static const double kPhoneScale = 0.4;

  /// 平板端缩放系数。
  static const double kTabletScale = 0.7;

  /// 试衣镜基准缩放系数。
  static const double kMirrorScale = 1.0;

  /// 屏宽分档断点（dp）。
  static const double kTabletBreakpoint = 600;
  static const double kMirrorBreakpoint = 900;

  /// 依据可用宽度返回缩放系数。
  static double scaleForWidth(double width) {
    if (width >= kMirrorBreakpoint) return kMirrorScale;
    if (width >= kTabletBreakpoint) return kTabletScale;
    return kPhoneScale;
  }

  /// 当前上下文的缩放系数（见 [scaleForWidth]）。
  static double scale(BuildContext context) =>
      scaleForWidth(MediaQuery.sizeOf(context).width);

  /// 是否处于试衣镜形态（≥900dp 竖屏）。
  static bool isMirror(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= kMirrorBreakpoint;

  // -------------------- 布局分区（屏高百分比，两端一致） --------------------

  /// 状态栏占屏高比例（5%）。
  static const double kStatusBarRatio = 0.05;

  /// 效果图区占屏高比例（60%）。
  static const double kEffectImageRatio = 0.60;

  /// 摘要 + 理由区占屏高比例（10%）。
  static const double kSummaryRatio = 0.10;

  /// 语音按钮区占屏高比例（15%）。
  static const double kVoiceAreaRatio = 0.15;

  /// 底部单品条占屏高比例（10%）。
  static const double kItemBarRatio = 0.10;

  // -------------------- 组件基准尺寸（试衣镜 1.0x） --------------------

  /// 语音按钮高（试衣镜基准）。
  static const double kMicButtonHeight = 120;

  /// 标题字号（试衣镜基准）。
  static const double kTitleFontSize = 48;

  /// 正文字号（试衣镜基准）。
  static const double kBodyFontSize = 32;

  /// 摘要字号（试衣镜基准）。
  static const double kSummaryFontSize = 36;

  /// 圆角（试衣镜基准）。
  static const double kRadius = 32;

  /// 间距（试衣镜基准）。
  static const double kSpacing = 48;

  // -------------------- 换算 --------------------

  /// 将试衣镜基准尺寸换算到当前端（乘以缩放系数）。
  ///
  /// 例：语音按钮高 `StyleScale.scaled(120, context)` 在手机上返回 48dp。
  static double scaled(double mirrorValue, BuildContext context) =>
      mirrorValue * scale(context);

  /// 依据屏宽换算（不依赖 BuildContext，便于纯函数测试）。
  static double scaledForWidth(double mirrorValue, double width) =>
      mirrorValue * scaleForWidth(width);
}
