import 'dart:ui' show Size;

import '../models/user_profile.dart';

/// 参数化人体模型（**纯 Dart，可单元测试**）。
///
/// 设计要点：
/// - 一切几何量以**离地厘米（cm）**表示，与真实身高同量纲，因此调节身高时
///   衣物（固定物理尺寸）与身体的相对关系会真实变化——这正是「衣长判断」
///   随滑块变化的依据；
/// - 关键点比例取自成人人体测量学的常用近似（7.5 头身），按身高线性缩放；
/// - 围度（胸/腰/臀）缺省时按身高回退到典型值，用户填了则用真实值。
class BodyMetrics {
  /// 身高（cm）。滑块可调范围见 [kMinHeightCm] / [kMaxHeightCm]。
  final double heightCm;

  /// 肩宽（cm，两肩峰之间的距离）。
  final double shoulderWidthCm;

  /// 胸围（cm）。
  final double bustCm;

  /// 腰围（cm）。
  final double waistCm;

  /// 臀围（cm）。
  final double hipCm;

  const BodyMetrics({
    required this.heightCm,
    required this.shoulderWidthCm,
    required this.bustCm,
    required this.waistCm,
    required this.hipCm,
  });

  /// 身高滑块下限（cm）。
  static const double kMinHeightCm = 150;

  /// 身高滑块上限（cm）。
  static const double kMaxHeightCm = 190;

  /// 缺省身高（cm）：档案未填写时使用。
  static const double kDefaultHeightCm = 165;

  /// 围度 → 正面投影宽度的换算系数。
  ///
  /// 人体横截面近似椭圆，正面看到的宽度约为围度的 0.38 倍
  /// （如胸围 86cm → 正面宽约 32.7cm，略窄于肩宽，符合真实体形）。
  static const double kGirthToWidth = 0.38;

  /// 由档案构建：优先用档案真实值，缺失项按身高回退到典型值。
  ///
  /// [heightCm] 覆盖档案身高（试穿预览滑块调节时使用）。
  factory BodyMetrics.fromProfile(
    UserProfile profile, {
    double? heightCm,
  }) {
    final double h = heightCm ?? profile.height ?? kDefaultHeightCm;
    return BodyMetrics(
      heightCm: h,
      shoulderWidthCm: profile.shoulder ?? typicalShoulder(h),
      // 档案的 bust/waist/hip 是围度，直接作为围度使用。
      bustCm: profile.bust ?? typicalBust(h),
      waistCm: profile.waist ?? typicalWaist(h),
      hipCm: profile.hip ?? typicalHip(h),
    );
  }

  /// 典型身材：全部按身高比例推导。
  factory BodyMetrics.typical(double heightCm) => BodyMetrics(
        heightCm: heightCm,
        shoulderWidthCm: typicalShoulder(heightCm),
        bustCm: typicalBust(heightCm),
        waistCm: typicalWaist(heightCm),
        hipCm: typicalHip(heightCm),
      );

  /// 典型肩宽 ≈ 0.237 × 身高（165cm → 39.1cm）。
  static double typicalShoulder(double h) => 0.237 * h;

  /// 典型胸围 ≈ 0.521 × 身高（165cm → 86cm）。
  static double typicalBust(double h) => 0.521 * h;

  /// 典型腰围 ≈ 0.400 × 身高（165cm → 66cm）。
  static double typicalWaist(double h) => 0.400 * h;

  /// 典型臀围 ≈ 0.545 × 身高（165cm → 90cm）。
  static double typicalHip(double h) => 0.545 * h;

  // ==================== 关键点（离地高度，cm） ====================

  /// 头顶。
  double get headTop => heightCm;

  /// 下巴。
  double get chin => 0.870 * heightCm;

  /// 头高中心（用于画头部椭圆）。
  double get headCenter => (headTop + chin) / 2;

  /// 肩峰线（acromion），躯干绘制用。
  double get shoulder => 0.818 * heightCm;

  /// **高肩点 HPS**（颈侧点，后颈根）：服装长度的起量点，位于肩峰线略上方。
  double get hps => 0.845 * heightCm;

  /// 胸围线。
  double get bust => 0.720 * heightCm;

  /// 腰围线。
  double get waist => 0.630 * heightCm;

  /// 臀围线（臀部最宽处）。
  double get hip => 0.530 * heightCm;

  /// 裆部。
  double get crotch => 0.470 * heightCm;

  /// 膝盖。
  double get knee => 0.285 * heightCm;

  /// 脚踝。
  double get ankle => 0.039 * heightCm;

  // ==================== 宽度（正面投影，cm） ====================

  /// 头部宽度（≈0.13 身高）。
  double get headWidth => 0.130 * heightCm;

  /// 颈部宽度（≈0.055 身高）。
  double get neckWidth => 0.055 * heightCm;

  /// 胸部宽度（由胸围换算）。
  double get bustWidth => bustCm * kGirthToWidth;

  /// 腰部宽度（由腰围换算）。
  double get waistWidth => waistCm * kGirthToWidth;

  /// 臀部宽度（由臀围换算）。
  double get hipWidth => hipCm * kGirthToWidth;

  /// 大腿根部宽度（裆部，略窄于臀）。
  double get thighWidth => hipWidth * 0.92;

  /// 膝盖宽度。
  double get kneeWidth => hipWidth * 0.52;

  /// 脚踝宽度。
  double get ankleWidth => hipWidth * 0.34;

  /// 上臂宽度。
  double get armWidth => shoulderWidthCm * 0.30;

  /// 单只脚的鞋位宽度（两只并排，故取臀宽的 30%）。
  double get footWidth => hipWidth * 0.30;

  @override
  String toString() => 'BodyMetrics(h: $heightCm, shoulder: '
      '$shoulderWidthCm, bust: $bustCm, waist: $waistCm, hip: $hipCm)';
}

/// 人体几何：把 [BodyMetrics]（厘米）映射到画布像素坐标。
///
/// 映射规则：
/// - **垂直**：画布高度对应 [kCanvasHeightCm] 厘米，地面（floorY）贴在画布底部
///   （留 [kFloorPaddingPx] 余量），身高越高头顶越接近画布顶端——滑块因此
///   在视觉上真实可感；
/// - **水平**：身体中轴固定在画布中心；
/// - 缩放取「高、宽两个约束的较小值」，保证任何画布比例下人体都不出界。
class BodyGeometry {
  /// 人体参数（厘米）。
  final BodyMetrics metrics;

  /// 每厘米对应的像素数。
  final double pixelsPerCm;

  /// 身体中轴的画布 X 坐标。
  final double centerX;

  /// 地面的画布 Y 坐标（脚底）。
  final double floorY;

  const BodyGeometry({
    required this.metrics,
    required this.pixelsPerCm,
    required this.centerX,
    required this.floorY,
  });

  /// 画布垂直方向代表的厘米跨度（略高于最高身高 190cm，留出头顶余量）。
  static const double kCanvasHeightCm = 205;

  /// 画布水平方向至少要容纳的厘米宽度。
  ///
  /// 取 100cm：肩宽（约 39cm）+ 双臂 + 最宽外衣（大衣 58cm）的一半还有余量，
  /// 保证任何画布比例下身体与衣物主体都不被裁掉。
  static const double kCanvasWidthCm = 100;

  /// 地面距画布底部的内边距（像素）。
  static const double kFloorPaddingPx = 8;

  /// 按画布尺寸计算几何映射。
  ///
  /// [size] 为可用画布尺寸；[floorPadding] 可覆盖默认地面内边距。
  factory BodyGeometry.fit(
    BodyMetrics metrics,
    Size size, {
    double floorPadding = kFloorPaddingPx,
  }) {
    final double usableHeight = size.height - floorPadding;
    final double scale = <double>[
      usableHeight / kCanvasHeightCm,
      size.width / kCanvasWidthCm,
    ].reduce((double a, double b) => a < b ? a : b);
    return BodyGeometry(
      metrics: metrics,
      pixelsPerCm: scale,
      centerX: size.width / 2,
      floorY: size.height - floorPadding,
    );
  }

  // -------------------- 坐标换算 --------------------

  /// 离地 [cm] 处对应的画布 Y（离地越高，Y 越小）。
  double yAt(double cm) => floorY - cm * pixelsPerCm;

  /// 相对中轴水平偏移 [cm]（右为正）对应的画布 X。
  double xAt(double cm) => centerX + cm * pixelsPerCm;

  /// 将长度 [cm] 转为像素。
  double len(double cm) => cm * pixelsPerCm;

  /// 将半径/半宽 [cm] 转为像素。
  double half(double cm) => (cm / 2) * pixelsPerCm;

  // -------------------- 关键点（像素） --------------------

  double get headTopY => yAt(metrics.headTop);
  double get chinY => yAt(metrics.chin);
  double get headCenterY => yAt(metrics.headCenter);
  double get shoulderY => yAt(metrics.shoulder);
  double get hpsY => yAt(metrics.hps);
  double get bustY => yAt(metrics.bust);
  double get waistY => yAt(metrics.waist);
  double get hipY => yAt(metrics.hip);
  double get crotchY => yAt(metrics.crotch);
  double get kneeY => yAt(metrics.knee);
  double get ankleY => yAt(metrics.ankle);

  // -------------------- 半宽（像素） --------------------

  double get headHalf => half(metrics.headWidth);
  double get neckHalf => half(metrics.neckWidth);
  double get shoulderHalf => half(metrics.shoulderWidthCm);
  double get bustHalf => half(metrics.bustWidth);
  double get waistHalf => half(metrics.waistWidth);
  double get hipHalf => half(metrics.hipWidth);
  double get thighHalf => half(metrics.thighWidth);
  double get kneeHalf => half(metrics.kneeWidth);
  double get ankleHalf => half(metrics.ankleWidth);
  double get armHalf => half(metrics.armWidth);
  double get footHalf => half(metrics.footWidth);

  /// 头部椭圆的垂直半径（像素）。
  double get headRadiusY => len(metrics.headTop - metrics.chin) / 2;
}
