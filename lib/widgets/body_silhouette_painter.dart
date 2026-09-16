import 'package:flutter/material.dart';

import '../core/body_metrics.dart';

/// 人体轮廓绘制样式。
class BodySilhouetteStyle {
  /// 躯干 / 四肢填充色。
  final Color fill;

  /// 轮廓描边色。
  final Color stroke;

  /// 描边宽度。
  final double strokeWidth;

  /// 地面参考线的颜色（null 为不画）。
  final Color? floorColor;

  /// 是否绘制辅助线（肩 / 腰 / 臀 / 膝），用于调试与「衣长判断」可视化。
  final bool showGuides;

  const BodySilhouetteStyle({
    this.fill = const Color(0xFFE9E4F5),
    this.stroke = const Color(0xFF8B7CC8),
    this.strokeWidth = 1.6,
    this.floorColor = const Color(0x33000000),
    this.showGuides = false,
  });
}

/// 参数化人体轮廓绘制器（CustomPainter）。
///
/// 以 [BodyGeometry]（由身高 + 围度推导的厘米→像素映射）为唯一输入，
/// 用对称 Path + 贝塞尔曲线绘制：
///
/// - 头部椭圆 + 颈部；
/// - 躯干：肩峰 → 胸 → 腰 → 臀，两侧对称；
/// - 双臂：自肩峰向外下方自然下垂至裆部高度；
/// - 双腿：自裆部向下收窄至脚踝 + 双脚。
///
/// 所有尺寸随 [BodyMetrics.heightCm] 线性变化，因此拖动身高滑块时
/// 轮廓会真实地变高 / 变矮。
class BodySilhouettePainter extends CustomPainter {
  /// 人体几何（厘米 → 像素）。
  final BodyGeometry geometry;

  /// 绘制样式。
  final BodySilhouetteStyle style;

  const BodySilhouettePainter({
    required this.geometry,
    this.style = const BodySilhouetteStyle(),
  });

  @override
  void paint(Canvas canvas, Size size) {
    _drawFloor(canvas, size);
    _drawLegs(canvas);
    _drawArms(canvas);
    _drawTorso(canvas);
    _drawNeck(canvas);
    _drawHead(canvas);
    if (style.showGuides) _drawGuides(canvas, size);
  }

  @override
  bool shouldRepaint(covariant BodySilhouettePainter oldDelegate) {
    // 身高 / 围度 / 样式任一变化都需重绘。
    return oldDelegate.geometry.metrics.heightCm !=
            geometry.metrics.heightCm ||
        oldDelegate.geometry.metrics.shoulderWidthCm !=
            geometry.metrics.shoulderWidthCm ||
        oldDelegate.geometry.metrics.bustCm != geometry.metrics.bustCm ||
        oldDelegate.geometry.metrics.waistCm != geometry.metrics.waistCm ||
        oldDelegate.geometry.metrics.hipCm != geometry.metrics.hipCm ||
        oldDelegate.geometry.pixelsPerCm != geometry.pixelsPerCm ||
        oldDelegate.style.fill != style.fill ||
        oldDelegate.style.stroke != style.stroke ||
        oldDelegate.style.strokeWidth != style.strokeWidth ||
        oldDelegate.style.showGuides != style.showGuides;
  }

  // -------------------- 各部位 --------------------

  void _drawFloor(Canvas canvas, Size size) {
    final Color? c = style.floorColor;
    if (c == null) return;
    final Paint p = Paint()
      ..color = c
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    canvas.drawLine(
      Offset(size.width * 0.18, geometry.floorY),
      Offset(size.width * 0.82, geometry.floorY),
      p,
    );
  }

  /// 头部：椭圆（垂直半径取下巴到头顶的一半）。
  void _drawHead(Canvas canvas) {
    final double rx = geometry.headHalf;
    final double ry = geometry.headRadiusY;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(geometry.centerX, geometry.headCenterY),
        width: rx * 2,
        height: ry * 2,
      ),
      _fillPaint(),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(geometry.centerX, geometry.headCenterY),
        width: rx * 2,
        height: ry * 2,
      ),
      _strokePaint(),
    );
  }

  /// 颈部：下巴到肩峰的梯形。
  void _drawNeck(Canvas canvas) {
    final Path path = Path()
      ..moveTo(geometry.xAt(-geometry.metrics.neckWidth / 2), geometry.chinY)
      ..lineTo(geometry.xAt(geometry.metrics.neckWidth / 2), geometry.chinY)
      ..lineTo(geometry.xAt(geometry.metrics.neckWidth * 0.62), geometry.shoulderY)
      ..lineTo(geometry.xAt(-geometry.metrics.neckWidth * 0.62), geometry.shoulderY)
      ..close();
    canvas.drawPath(path, _fillPaint());
    canvas.drawPath(path, _strokePaint());
  }

  /// 躯干：肩峰 → 胸 → 腰 → 臀 → 裆，左右对称（贝塞尔保证曲线平滑）。
  void _drawTorso(Canvas canvas) {
    final BodyMetrics m = geometry.metrics;
    final double shoulderY = geometry.shoulderY;
    final double bustY = geometry.bustY;
    final double waistY = geometry.waistY;
    final double hipY = geometry.hipY;
    final double crotchY = geometry.crotchY;

    final double bHalf = geometry.bustHalf;
    final double wHalf = geometry.waistHalf;
    final double hHalf = geometry.hipHalf;

    final Path path = Path()
      // 左肩峰
      ..moveTo(geometry.xAt(-m.shoulderWidthCm / 2), shoulderY)
      // 左肩 → 左胸（斜肩）
      ..quadraticBezierTo(
        geometry.xAt(-(m.shoulderWidthCm / 2 + bHalf) / 2 * 0.98),
        (shoulderY + bustY) / 2,
        geometry.xAt(-bHalf),
        bustY,
      )
      // 左胸 → 左腰
      ..quadraticBezierTo(
        geometry.xAt(-(bHalf + wHalf) / 2 * 0.96),
        (bustY + waistY) / 2,
        geometry.xAt(-wHalf),
        waistY,
      )
      // 左腰 → 左臀
      ..quadraticBezierTo(
        geometry.xAt(-(wHalf + hHalf) / 2 * 0.98),
        (waistY + hipY) / 2,
        geometry.xAt(-hHalf),
        hipY,
      )
      // 左臀 → 裆部中心
      ..quadraticBezierTo(
        geometry.xAt(-hHalf * 0.72),
        (hipY + crotchY) / 2,
        geometry.centerX,
        crotchY,
      )
      // 裆部中心 → 右臀
      ..quadraticBezierTo(
        geometry.xAt(hHalf * 0.72),
        (hipY + crotchY) / 2,
        geometry.xAt(hHalf),
        hipY,
      )
      // 右臀 → 右腰
      ..quadraticBezierTo(
        geometry.xAt((wHalf + hHalf) / 2 * 0.98),
        (waistY + hipY) / 2,
        geometry.xAt(wHalf),
        waistY,
      )
      // 右腰 → 右胸
      ..quadraticBezierTo(
        geometry.xAt((bHalf + wHalf) / 2 * 0.96),
        (bustY + waistY) / 2,
        geometry.xAt(bHalf),
        bustY,
      )
      // 右胸 → 右肩峰
      ..quadraticBezierTo(
        geometry.xAt((m.shoulderWidthCm / 2 + bHalf) / 2 * 0.98),
        (shoulderY + bustY) / 2,
        geometry.xAt(m.shoulderWidthCm / 2),
        shoulderY,
      )
      ..close();

    canvas.drawPath(path, _fillPaint());
    canvas.drawPath(path, _strokePaint());
  }

  /// 双臂：自肩峰外侧向下垂至裆部高度（自然贴身，略带弧度）。
  void _drawArms(Canvas canvas) {
    final BodyMetrics m = geometry.metrics;
    final double top = geometry.shoulderY;
    final double bottom = geometry.crotchY;
    final double armHalf = geometry.armHalf;

    for (final int side in <int>[-1, 1]) {
      final double outerX0 = geometry.xAt(side * m.shoulderWidthCm / 2);
      final double innerX0 = geometry.xAt(side * (m.shoulderWidthCm / 2 - m.armWidth));
      // 手臂略向外张，底部收窄。
      final double outerX1 = geometry.xAt(side * (m.shoulderWidthCm / 2 + m.armWidth * 0.10));
      final double innerX1 = geometry.xAt(side * (m.shoulderWidthCm / 2 - m.armWidth * 0.86));

      final Path path = Path()
        ..moveTo(innerX0, top)
        ..quadraticBezierTo(
          (innerX0 + innerX1) / 2 + side * armHalf * 0.25,
          (top + bottom) / 2,
          innerX1,
          bottom,
        )
        ..lineTo(outerX1, bottom)
        ..quadraticBezierTo(
          (outerX0 + outerX1) / 2 + side * armHalf * 0.30,
          (top + bottom) / 2,
          outerX0,
          top,
        )
        ..close();
      canvas.drawPath(path, _fillPaint());
      canvas.drawPath(path, _strokePaint());
    }
  }

  /// 双腿：裆部 → 膝 → 踝，逐渐收窄；脚踝处画两只脚。
  void _drawLegs(Canvas canvas) {
    final double crotchY = geometry.crotchY;
    final double kneeY = geometry.kneeY;
    final double ankleY = geometry.ankleY;
    final double thighHalf = geometry.thighHalf;
    final double kneeHalf = geometry.kneeHalf;
    final double ankleHalf = geometry.ankleHalf;
    final double hipHalf = geometry.hipHalf;

    for (final int side in <int>[-1, 1]) {
      final double cx = geometry.centerX + side * hipHalf * 0.48;
      final Path path = Path()
        ..moveTo(geometry.centerX + side * hipHalf * 0.16, crotchY)
        // 外侧：髋 → 膝 → 踝
        ..quadraticBezierTo(
          cx + side * thighHalf * 0.62,
          (crotchY + kneeY) / 2,
          cx + side * kneeHalf * 0.56,
          kneeY,
        )
        ..quadraticBezierTo(
          cx + side * kneeHalf * 0.62,
          (kneeY + ankleY) / 2,
          cx + side * ankleHalf * 0.58,
          ankleY,
        )
        // 脚：踝 → 脚尖方向延伸一小段
        ..lineTo(cx + side * ankleHalf * 0.58 + side * geometry.footHalf * 0.55,
            geometry.floorY)
        ..lineTo(cx - side * ankleHalf * 0.58, geometry.floorY)
        // 内侧：踝 → 膝 → 裆
        ..lineTo(cx - side * ankleHalf * 0.58, ankleY)
        ..quadraticBezierTo(
          cx - side * kneeHalf * 0.58,
          (kneeY + ankleY) / 2,
          cx - side * kneeHalf * 0.54,
          kneeY,
        )
        ..quadraticBezierTo(
          cx - side * thighHalf * 0.58,
          (crotchY + kneeY) / 2,
          geometry.centerX,
          crotchY,
        )
        ..close();
      canvas.drawPath(path, _fillPaint());
      canvas.drawPath(path, _strokePaint());
    }
  }

  /// 辅助线：肩 / 胸 / 腰 / 臀 / 膝 / 踝，便于核对衣物摆放位置。
  void _drawGuides(Canvas canvas, Size size) {
    final Paint p = Paint()
      ..color = const Color(0x558B7CC8)
      ..strokeWidth = 0.8;
    final List<double> ys = <double>[
      geometry.shoulderY,
      geometry.bustY,
      geometry.waistY,
      geometry.hipY,
      geometry.kneeY,
      geometry.ankleY,
    ];
    for (final double y in ys) {
      canvas.drawLine(Offset(4, y), Offset(size.width - 4, y), p);
    }
  }

  // -------------------- 画笔 --------------------

  Paint _fillPaint() => Paint()
    ..color = style.fill
    ..style = PaintingStyle.fill;

  Paint _strokePaint() => Paint()
    ..color = style.stroke
    ..style = PaintingStyle.stroke
    ..strokeWidth = style.strokeWidth
    ..strokeJoin = StrokeJoin.round;
}
