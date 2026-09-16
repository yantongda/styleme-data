import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/body_metrics.dart';
import '../models/user_profile.dart';
import '../services/fit_calculator.dart';
import '../utils/image_processor.dart';
import 'body_silhouette_painter.dart';

/// 归一化衣物画布的边长（`ImageProcessor.normalizeClothing` 的 `canvasSize` 默认值）。
const double kNormalizedCanvasSize = 300;

/// 归一化衣物图的**主体覆盖率**：主体长边只占画布的
/// `kNormalizeTargetLongEdge / kNormalizedCanvasSize`（200/300 = 2/3），
/// 四周是透明留边。
const double kNormalizedCoverage =
    kNormalizeTargetLongEdge / kNormalizedCanvasSize;

/// 归一化图的贴图矩形**补偿系数**（放大以抵消透明留边），
/// 使主体最终呈现为真实厘米尺寸。
const double kCoverageCompensation = 1 / kNormalizedCoverage;

/// 单件衣物图层（试穿贴图的最小描述）。
class GarmentLayer {
  /// 判断类型（决定贴图锚点：上衣/连衣裙锚 HPS，裤装锚腰线）。
  final FitGarmentType type;

  /// 衣物长度（cm）。
  final double lengthCm;

  /// 衣物宽度（cm，正面投影）。
  final double widthCm;

  /// 衣物分类码（`top` / `outer` / `bottom` / `shoes` / `accessory`）。
  ///
  /// 用于鞋与配饰的贴图定位——这两类不参与衣长判断（[type] 对其无意义），
  /// 但仍需贴到身体的正确部位。
  final String category;

  /// 子分类码（配饰定位到帽 / 眼镜 / 围巾 / 首饰 / 腰带 / 包时使用）。
  final String subcategory;

  /// 标准化图片路径（白底图最佳）；null 或加载失败时画色块兜底。
  final String? imagePath;

  /// [imagePath] 是否为 [normalizeClothing] 的产物（带透明留边的归一化图）。
  ///
  /// 为 true 时贴图矩形会按 [kCoverageCompensation] 放大，使主体呈现为真实
  /// 尺寸；原始照片（未归一化）必须为 false，否则会被错误放大 1.5 倍。
  final bool isNormalized;

  /// 无图时的兜底色块颜色（建议用衣物主色）。
  final Color fallbackColor;

  const GarmentLayer({
    required this.type,
    required this.lengthCm,
    required this.widthCm,
    this.category = '',
    this.subcategory = '',
    this.imagePath,
    this.isNormalized = false,
    this.fallbackColor = const Color(0xFFB7AEDB),
  });

  @override
  bool operator ==(Object other) =>
      other is GarmentLayer &&
      other.type == type &&
      other.lengthCm == lengthCm &&
      other.widthCm == widthCm &&
      other.category == category &&
      other.subcategory == subcategory &&
      other.imagePath == imagePath &&
      other.isNormalized == isNormalized &&
      other.fallbackColor == fallbackColor;

  @override
  int get hashCode => Object.hash(
        type,
        lengthCm,
        widthCm,
        category,
        subcategory,
        imagePath,
        isNormalized,
        fallbackColor,
      );
}

/// 配饰的默认贴图边长 / 身高（帽 / 眼镜 / 围巾等佩戴物的典型占比）。
const double kAccessorySizeRatio = 0.11;

/// 鞋的贴图框边长相对脚宽的比例。
const double kShoeWidthRatio = 1.0;

/// 双腿中轴的横向偏移系数（与 [BodySilhouettePainter] 的 `_drawLegs` 一致，
/// 保证鞋正好落在画出来的脚上）。
const double kLegOffsetRatio = 0.48;

/// 计算衣物图层在画布上的**贴图矩形**（**纯函数，可单测**）。
///
/// 返回 1 个矩形（上装 / 连衣裙 / 裤装 / 配饰）或 2 个（鞋：左右两只）。
///
/// 规则（全部经 [BodyGeometry] 从厘米换算到像素）：
/// - 上装 / 外套 / 连衣裙：主体顶边对齐 **HPS（高肩点）**；
/// - 裤装：主体顶边对齐 **腰线**；
/// - 鞋：两只并排贴地，横轴对齐 [BodySilhouettePainter] 画出的双腿中轴；
/// - 配饰：按子分类映射到头 / 眼 / 颈 / 胸 / 腰 / 髋侧；
/// - 归一化图（[GarmentLayer.isNormalized]）的矩形按 [kCoverageCompensation]
///   放大——因为归一化图里主体只占画布的 2/3，放大后主体才等于真实尺寸。
List<Rect> garmentRectsFor(GarmentLayer layer, BodyGeometry geo) {
  switch (layer.category) {
    case 'shoes':
      return _shoeRects(geo, layer.isNormalized);

    case 'accessory':
      return _accessoryRects(geo, layer.isNormalized, layer.subcategory);

    default:
      // 上装 / 外套 / 连衣裙 / 裤装 / 未知分类。
      final double anchorY =
          layer.type == FitGarmentType.pant ? geo.waistY : geo.hpsY;
      return <Rect>[_bodyRect(geo, layer, anchorY)];
  }
}

/// 躯干类衣物（上装 / 连衣裙 / 裤装 / 外套）的贴图矩形。
///
/// - **原始照片**：直接落进 `宽 × 长` 的**真实占地矩形**，绘制时等比内切 ——
///   衣服绝不会超出它真实的横向 / 纵向占位。（早期版本用正方形贴图框绘制，
///   会让窄长衣物（如牛仔裤 40×100cm）横向也铺到 100cm，把整个人体遮住。）
/// - **归一化图**：源图是正方形透明画布、主体长边只占 [kNormalizedCoverage]，
///   故贴图框取边长 `len(长边) / kNormalizedCoverage` 的正方形，并上移
///   `(框边 − 主体高) / 2`，使**主体顶边正好落在锚点**、且尺寸等于真实尺寸。
Rect _bodyRect(BodyGeometry geo, GarmentLayer layer, double anchorY) {
  final double w = geo.len(layer.widthCm);
  final double h = geo.len(layer.lengthCm);
  if (!layer.isNormalized) {
    return Rect.fromLTWH(geo.centerX - w / 2, anchorY, w, h);
  }
  final double side = math.max(w, h) * kCoverageCompensation;
  return Rect.fromLTWH(
    geo.centerX - side / 2,
    anchorY - (side - h) / 2,
    side,
    side,
  );
}

/// 鞋：左右两只，底边贴地，中轴对齐双腿。
///
/// 贴图框取正方形（边长 = 脚宽）；绘制时等比内切并**底边对齐地面**，因此无论
/// 鞋图是宽是窄，都不会离地或横向铺开。
List<Rect> _shoeRects(BodyGeometry geo, bool normalized) {
  final double side = geo.len(geo.metrics.footWidth) *
      kShoeWidthRatio *
      (normalized ? kCoverageCompensation : 1.0);
  final double legOffset = geo.hipHalf * kLegOffsetRatio;
  return <Rect>[
    for (final int dir in <int>[-1, 1])
      Rect.fromLTWH(
        geo.centerX + dir * legOffset - side / 2,
        geo.floorY - side,
        side,
        side,
      ),
  ];
}

/// 配饰：按子分类映射佩戴位置（与人体关键点对齐）。
///
/// 贴图框为正方形；归一化图同样按 [kCoverageCompensation] 放大，使主体
/// （只占归一化画布的 [kNormalizedCoverage]）到达预期佩戴尺寸。
List<Rect> _accessoryRects(
  BodyGeometry geo,
  bool normalized,
  String subcategory,
) {
  final BodyMetrics m = geo.metrics;
  final double side = geo.len(kAccessorySizeRatio * m.heightCm) *
      (normalized ? kCoverageCompensation : 1.0);

  double cx = geo.centerX;
  double cy;
  switch (subcategory) {
    case 'hat':
      cy = geo.headTopY + side * 0.18;
      break;
    case 'glasses':
      cy = geo.headCenterY;
      break;
    case 'scarf':
      cy = (geo.chinY + geo.shoulderY) / 2;
      break;
    case 'jewelry':
      cy = geo.bustY;
      break;
    case 'belt':
      cy = geo.waistY;
      break;
    case 'bag':
      cx = geo.xAt(m.hipWidth * 0.62);
      cy = geo.hipY;
      break;
    default:
      cy = geo.bustY;
  }
  return <Rect>[
    Rect.fromCenter(center: Offset(cx, cy), width: side, height: side),
  ];
}

// ==================== 绘制（可复用于 widget 与离屏渲染） ====================

/// 档案肤色基调 → 画布肤色。
Color skinColorFor(UserProfile? profile) {
  switch (profile?.skinTone) {
    case 'cool':
      return const Color(0xFFF6E3D5); // 冷白。
    case 'neutral':
      return const Color(0xFFE3C3A3); // 中性。
    case 'warm':
    default:
      return const Color(0xFFEAC5A5); // 暖黄（默认）。
  }
}

/// 把整套试穿场景画到 [canvas] 上（人体轮廓 + 衣物图层）。
///
/// **widget 与离屏渲染共用**此函数，保证屏幕所见与导出图完全一致。
///
/// [viewScaleX] / [viewLeanDeg]：POSE 的**视图近似**（横向缩放 / 整体倾斜，
/// 见 `models/pose_template.dart` 的 `kPoseViewProfiles`）。以**脚底**为支点，
/// 因此倾斜时人物不会离地；真实 POSE 轮廓落地后此段由网格变形取代。
void paintTryOnScene(
  Canvas canvas,
  Size size, {
  required BodyMetrics metrics,
  required BodySilhouetteStyle style,
  required List<GarmentLayer> layers,
  required Map<String, ui.Image> images,
  double viewScaleX = 1.0,
  double viewLeanDeg = 0.0,
}) {
  final BodyGeometry geo = BodyGeometry.fit(metrics, size);

  final bool posed = viewScaleX != 1.0 || viewLeanDeg != 0.0;
  if (posed) {
    canvas.save();
    canvas.translate(geo.centerX, geo.floorY);
    if (viewLeanDeg != 0.0) canvas.rotate(viewLeanDeg * math.pi / 180);
    if (viewScaleX != 1.0) canvas.scale(viewScaleX, 1.0);
    canvas.translate(-geo.centerX, -geo.floorY);
  }

  // 1) 人体轮廓。
  BodySilhouettePainter(geometry: geo, style: style).paint(canvas, size);

  // 2) 衣物图层按传入顺序叠放（鞋与配饰可能各占多个矩形）。
  for (final GarmentLayer layer in layers) {
    final ui.Image? image =
        layer.imagePath == null ? null : images[layer.imagePath];
    // 鞋必须底边贴地，其余居中。
    final Alignment align = layer.category == 'shoes'
        ? Alignment.bottomCenter
        : Alignment.center;
    for (final Rect rect in garmentRectsFor(layer, geo)) {
      if (image != null) {
        _drawImageContained(canvas, image, rect, align: align);
      } else {
        _drawFallbackBlock(canvas, rect, layer, geo);
      }
    }
  }

  if (posed) canvas.restore();
}

/// 等比绘制：把整张图按「内切」缩放到 [rect] 内，不拉伸变形。
///
/// [align] 决定内切后在框内的对齐方式（默认居中；鞋用底边对齐以贴地）。
void _drawImageContained(
  Canvas canvas,
  ui.Image image,
  Rect rect, {
  Alignment align = Alignment.center,
}) {
  final double iw = image.width.toDouble();
  final double ih = image.height.toDouble();
  if (iw <= 0 || ih <= 0 || rect.width <= 0 || rect.height <= 0) return;
  final double scale = math.min(rect.width / iw, rect.height / ih);
  final Rect dst = align.inscribe(Size(iw * scale, ih * scale), rect);
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, iw, ih),
    dst,
    Paint()..filterQuality = FilterQuality.medium,
  );
}

/// 无图兜底：半透明圆角色块 + 品类角标，保证功能可用的同时视觉可辨。
void _drawFallbackBlock(
  Canvas canvas,
  Rect rect,
  GarmentLayer layer,
  BodyGeometry geo,
) {
  final Paint fill = Paint()..color = layer.fallbackColor.withValues(alpha: 0.82);
  final RRect rrect = RRect.fromRectAndRadius(
    rect,
    Radius.circular(geo.len(2)),
  );
  canvas.drawRRect(rrect, fill);
  canvas.drawRRect(
    rrect,
    Paint()
      ..color = const Color(0x33000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1,
  );
  final TextPainter tp = TextPainter(
    text: TextSpan(
      text: _layerLabel(layer),
      style: TextStyle(
        color: Colors.black.withValues(alpha: 0.45),
        fontSize: (geo.len(4)).clamp(9.0, 14.0),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(
    canvas,
    Offset(rect.center.dx - tp.width / 2, rect.top + tp.height * 0.8),
  );
}

/// 兜底色块文字：优先子分类中文标签，其次判断类型中文名。
String _layerLabel(GarmentLayer layer) {
  if (layer.subcategory.isNotEmpty) return layer.subcategory;
  switch (layer.type) {
    case FitGarmentType.top:
      return '上衣';
    case FitGarmentType.dress:
      return '连衣裙';
    case FitGarmentType.pant:
      return '裤子';
  }
}

// ==================== 离屏渲染（导出 / 视觉回归 / 截图） ====================

/// 解码单张图片（本地文件 → `ui.Image`）；失败返回 null（走色块兜底）。
Future<ui.Image?> _decodeOneImage(String path, int targetWidth) async {
  final File file = File(path);
  if (!file.existsSync()) return null;
  try {
    final Uint8List bytes = await file.readAsBytes();
    final ui.Codec codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: targetWidth,
      allowUpscaling: false,
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    return frame.image;
  } catch (_) {
    return null;
  }
}

/// 批量解码图层图片（key = imagePath）。本地文件读取，**零网络**。
Future<Map<String, ui.Image>> decodeGarmentImages(
  Iterable<GarmentLayer> layers, {
  int targetWidth = 512,
}) async {
  final Map<String, ui.Image> out = <String, ui.Image>{};
  for (final GarmentLayer layer in layers) {
    final String? path = layer.imagePath;
    if (path == null || path.isEmpty || out.containsKey(path)) continue;
    final ui.Image? image = await _decodeOneImage(path, targetWidth);
    if (image != null) out[path] = image;
  }
  return out;
}

/// **离屏渲染**整套试穿场景为一张位图（不依赖 widget 树）。
///
/// 用途：导出试穿图、生成截图、视觉回归比图、以及在无设备环境下做渲染验收。
/// 与屏幕渲染共用 [paintTryOnScene]，因此结果与真机所见一致。
///
/// 全部为本地计算与本地文件读取，**零网络**。
Future<ui.Image> renderTryOnImage({
  required double heightCm,
  required Size size,
  UserProfile? profile,
  List<GarmentLayer> layers = const <GarmentLayer>[],
  Color? skinColor,
  bool showGuides = false,
  Map<String, ui.Image>? images,
  double viewScaleX = 1.0,
  double viewLeanDeg = 0.0,
}) async {
  final Map<String, ui.Image> decoded =
      images ?? await decodeGarmentImages(layers);
  final BodyMetrics metrics = BodyMetrics.fromProfile(
    profile ?? UserProfile.initial(),
    heightCm: heightCm,
  );
  final Color fill = skinColor ?? skinColorFor(profile);
  final BodySilhouetteStyle style = BodySilhouetteStyle(
    fill: fill,
    stroke: Color.lerp(fill, const Color(0xFF3D2E20), 0.45)!,
    showGuides: showGuides,
  );

  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final Canvas canvas = Canvas(recorder);
  paintTryOnScene(
    canvas,
    size,
    metrics: metrics,
    style: style,
    layers: layers,
    images: decoded,
    viewScaleX: viewScaleX,
    viewLeanDeg: viewLeanDeg,
  );
  final ui.Picture picture = recorder.endRecording();
  return picture.toImage(size.width.round(), size.height.round());
}

/// 离屏渲染并编码为 PNG 字节流（便于直接写文件 / 落盘归档）。
Future<Uint8List> renderTryOnPng({
  required double heightCm,
  required Size size,
  UserProfile? profile,
  List<GarmentLayer> layers = const <GarmentLayer>[],
  Color? skinColor,
  bool showGuides = false,
  Map<String, ui.Image>? images,
  double viewScaleX = 1.0,
  double viewLeanDeg = 0.0,
}) async {
  final ui.Image image = await renderTryOnImage(
    heightCm: heightCm,
    size: size,
    profile: profile,
    layers: layers,
    skinColor: skinColor,
    showGuides: showGuides,
    images: images,
    viewScaleX: viewScaleX,
    viewLeanDeg: viewLeanDeg,
  );
  final ByteData? data =
      await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) {
    throw StateError('试穿图 PNG 编码失败');
  }
  return data.buffer.asUint8List();
}

/// 参数化人体试穿画布。
///
/// 组成：
/// 1. **人体轮廓**：复用 [BodySilhouettePainter]，以 [BodyMetrics.fromProfile]
///    由 UserProfile（身高 / 肩宽 / 胸围 / 腰围 / 臀围；腿长按人体比例推导）
///    构建，头部椭圆 + 圆滑躯干 + 四肢，全部尺寸随身高线性缩放；
/// 2. **衣物图层**：按 [GarmentLayer] 列表顺序叠放（建议：裤 → 上衣/连衣裙
///    → 外套 → 鞋 → 配饰），位置由 [garmentRectsFor] 计算（几何锚点 + 真实物理
///    尺寸换算），已加载的图片走**等比**绘制，无图/加载失败画圆角色块兜底；
/// 3. **肤色**：默认按档案 skinTone 映射，可用 [skinColor] 直接覆盖。
///
/// 绘制逻辑与 [renderTryOnImage] 共用 [paintTryOnScene]，屏幕所见 = 导出图。
/// 全部绘制为本地即时计算（无图片解码缓存之外的任何开销），身高滑块拖动时
/// 仅重绘矢量，流畅无卡顿。
class BodyModelCanvas extends StatefulWidget {
  /// 当前身高（cm，滑块值 [BodyMetrics.kMinHeightCm] ~ [BodyMetrics.kMaxHeightCm]）。
  final double heightCm;

  /// 用户档案（围度来源；null 用典型身材）。
  final UserProfile? profile;

  /// 衣物图层（按绘制顺序：下装在前，外层与配饰在后）。
  final List<GarmentLayer> layers;

  /// 肤色覆盖（null 时按档案 skinTone / 默认暖色映射）。
  final Color? skinColor;

  /// 是否绘制辅助线（肩 / 腰 / 臀 / 膝），便于核对衣物落位。
  final bool showGuides;

  /// POSE 视图近似的**横向缩放**（1.0 = 原比例；侧身姿态收窄以显瘦）。
  final double viewScaleX;

  /// POSE 视图近似的**整体倾斜角度**（度，绕脚底旋转）。
  final double viewLeanDeg;

  const BodyModelCanvas({
    super.key,
    required this.heightCm,
    this.profile,
    this.layers = const <GarmentLayer>[],
    this.skinColor,
    this.showGuides = false,
    this.viewScaleX = 1.0,
    this.viewLeanDeg = 0.0,
  });

  @override
  State<BodyModelCanvas> createState() => _BodyModelCanvasState();
}

class _BodyModelCanvasState extends State<BodyModelCanvas> {
  /// 已解码图片缓存（key = imagePath）。
  final Map<String, ui.Image> _images = <String, ui.Image>{};

  /// 正在加载的路径（防重复解码）。
  final Set<String> _loading = <String>{};

  @override
  void initState() {
    super.initState();
    _loadLayerImages();
  }

  @override
  void didUpdateWidget(covariant BodyModelCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 图层集合变化（新增/换图）时补载缺失图片。
    _loadLayerImages();
  }

  @override
  void dispose() {
    // ui.Image 由引擎管理，不在此 dispose（短生命周期画布复用同一解码缓存）。
    super.dispose();
  }

  /// 异步解码图层图片；完成即 setState 触发一次重绘。
  void _loadLayerImages() {
    for (final GarmentLayer layer in widget.layers) {
      final String? path = layer.imagePath;
      if (path == null || path.isEmpty) continue;
      if (_images.containsKey(path) || _loading.contains(path)) continue;
      if (!File(path).existsSync()) continue;
      _loading.add(path);
      unawaited(
        () async {
          final ui.Image? image = await _decodeOneImage(path, 512);
          _loading.remove(path);
          if (image == null || !mounted) return;
          setState(() => _images[path] = image);
        }(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final BodyMetrics metrics = BodyMetrics.fromProfile(
      widget.profile ?? UserProfile.initial(),
      heightCm: widget.heightCm,
    );
    final Color fill = widget.skinColor ?? skinColorFor(widget.profile);
    final BodySilhouetteStyle style = BodySilhouetteStyle(
      fill: fill,
      stroke: Color.lerp(fill, const Color(0xFF3D2E20), 0.45)!,
      showGuides: widget.showGuides,
    );
    return ClipRect(
      child: CustomPaint(
        painter: _GarmentPainter(
          metrics: metrics,
          style: style,
          layers: widget.layers,
          images: _images,
          viewScaleX: widget.viewScaleX,
          viewLeanDeg: widget.viewLeanDeg,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 人体 + 衣物图层绘制器（屏幕渲染；绘制逻辑见 [paintTryOnScene]）。
class _GarmentPainter extends CustomPainter {
  final BodyMetrics metrics;
  final BodySilhouetteStyle style;
  final List<GarmentLayer> layers;
  final Map<String, ui.Image> images;
  final double viewScaleX;
  final double viewLeanDeg;

  _GarmentPainter({
    required this.metrics,
    required this.style,
    required this.layers,
    required this.images,
    this.viewScaleX = 1.0,
    this.viewLeanDeg = 0.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    paintTryOnScene(
      canvas,
      size,
      metrics: metrics,
      style: style,
      layers: layers,
      images: images,
      viewScaleX: viewScaleX,
      viewLeanDeg: viewLeanDeg,
    );
  }

  @override
  bool shouldRepaint(covariant _GarmentPainter oldDelegate) {
    if (oldDelegate.metrics.heightCm != metrics.heightCm ||
        oldDelegate.metrics.shoulderWidthCm != metrics.shoulderWidthCm ||
        oldDelegate.metrics.bustCm != metrics.bustCm ||
        oldDelegate.metrics.waistCm != metrics.waistCm ||
        oldDelegate.metrics.hipCm != metrics.hipCm ||
        oldDelegate.style.fill != style.fill ||
        oldDelegate.viewScaleX != viewScaleX ||
        oldDelegate.viewLeanDeg != viewLeanDeg ||
        oldDelegate.layers.length != layers.length) {
      return true;
    }
    for (int i = 0; i < layers.length; i++) {
      if (oldDelegate.layers[i] != layers[i]) return true;
    }
    return false;
  }
}
