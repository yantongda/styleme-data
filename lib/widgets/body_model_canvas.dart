import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/body_metrics.dart';
import '../models/user_profile.dart';
import '../services/fit_calculator.dart';
import 'body_silhouette_painter.dart';

/// 单件衣物图层（试穿贴图的最小描述）。
class GarmentLayer {
  /// 判断类型（决定贴图锚点：上衣/连衣裙锚 HPS，裤装锚腰线）。
  final FitGarmentType type;

  /// 衣物长度（cm）。
  final double lengthCm;

  /// 衣物宽度（cm，正面投影）。
  final double widthCm;

  /// 标准化图片路径（白底图最佳）；null 或加载失败时画色块兜底。
  final String? imagePath;

  /// 无图时的兜底色块颜色（建议用衣物主色）。
  final Color fallbackColor;

  const GarmentLayer({
    required this.type,
    required this.lengthCm,
    required this.widthCm,
    this.imagePath,
    this.fallbackColor = const Color(0xFFB7AEDB),
  });

  @override
  bool operator ==(Object other) =>
      other is GarmentLayer &&
      other.type == type &&
      other.lengthCm == lengthCm &&
      other.widthCm == widthCm &&
      other.imagePath == imagePath &&
      other.fallbackColor == fallbackColor;

  @override
  int get hashCode =>
      Object.hash(type, lengthCm, widthCm, imagePath, fallbackColor);
}

/// 参数化人体试穿画布。
///
/// 组成：
/// 1. **人体轮廓**：复用 [BodySilhouettePainter]，以 [BodyMetrics.fromProfile]
///    由UserProfile（身高 / 肩宽 / 胸围 / 腰围 / 臀围；腿长按人体比例推导）
///    构建，头部椭圆 + 圆滑躯干 + 四肢，全部尺寸随身高线性缩放；
/// 2. **衣物图层**：按 [GarmentLayer] 列表顺序叠放（建议：裤 → 上衣/连衣裙
///    → 外套），位置由几何锚点 + 真实物理尺寸换算（见 [_GarmentPainter]），
///    已加载的图片走 `Canvas.drawImageRect`，无图/加载失败画圆角色块兜底；
/// 3. **肤色**：默认按档案 skinTone 映射，可用 [skinColor] 直接覆盖。
///
/// 全部绘制为本地即时计算（无图片解码缓存之外的任何开销），身高滑块拖动时
/// 仅重绘矢量，流畅无卡顿。
class BodyModelCanvas extends StatefulWidget {
  /// 当前身高（cm，滑块值 140~190）。
  final double heightCm;

  /// 用户档案（围度来源；null 用典型身材）。
  final UserProfile? profile;

  /// 衣物图层（按绘制顺序：下装在前，外层在后）。
  final List<GarmentLayer> layers;

  /// 肤色覆盖（null 时按档案 skinTone / 默认暖色映射）。
  final Color? skinColor;

  /// 是否绘制辅助线（肩 / 腰 / 臀 / 膝），便于核对衣物落位。
  final bool showGuides;

  const BodyModelCanvas({
    super.key,
    required this.heightCm,
    this.profile,
    this.layers = const <GarmentLayer>[],
    this.skinColor,
    this.showGuides = false,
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
      final File file = File(path);
      if (!file.existsSync()) continue;
      _loading.add(path);
      unawaited(
        () async {
          try {
            final Uint8List bytes = await file.readAsBytes();
            final ui.Codec codec = await ui.instantiateImageCodec(
              bytes,
              targetWidth: 512, // 贴图降采样，防内存溢出。
              allowUpscaling: false,
            );
            final ui.FrameInfo frame = await codec.getNextFrame();
            if (!mounted) return;
            setState(() => _images[path] = frame.image);
          } catch (_) {
            // 解码失败：保持无缓存，绘制时走色块兜底。
          } finally {
            _loading.remove(path);
          }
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
    final Color fill = widget.skinColor ?? _skinColorOf(widget.profile);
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
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  /// 档案肤色基调 → 画布肤色。
  static Color _skinColorOf(UserProfile? profile) {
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
}

/// 人体 + 衣物图层绘制器。
///
/// 衣物落位规则（全部真实物理尺寸经 [BodyGeometry] 换算）：
/// - 上衣 / 外套 / 连衣裙：顶边对齐 **HPS（高肩点）**，高度 = 衣长/裙长，
///   宽度居中；
/// - 裤装：顶边对齐 **腰线**，高度 = 裤长，宽度居中；
/// - 裤长超过脚踝继续向下延伸（画布裁剪到地面线附近）——拖地可在视觉上
///   直接看到。
class _GarmentPainter extends CustomPainter {
  final BodyMetrics metrics;
  final BodySilhouetteStyle style;
  final List<GarmentLayer> layers;
  final Map<String, ui.Image> images;

  _GarmentPainter({
    required this.metrics,
    required this.style,
    required this.layers,
    required this.images,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final BodyGeometry geo = BodyGeometry.fit(metrics, size);

    // 1) 人体轮廓（复用既有绘制器）。
    BodySilhouettePainter(geometry: geo, style: style).paint(canvas, size);

    // 2) 衣物图层按传入顺序叠放。
    for (final GarmentLayer layer in layers) {
      final Rect rect = _garmentRect(geo, layer);
      final ui.Image? image =
          layer.imagePath == null ? null : images[layer.imagePath];
      if (image != null) {
        final Paint p = Paint()..filterQuality = FilterQuality.medium;
        canvas.drawImageRect(
          image,
          Rect.fromLTWH(
            0,
            0,
            image.width.toDouble(),
            image.height.toDouble(),
          ),
          rect,
          p,
        );
      } else {
        _drawFallbackBlock(canvas, rect, layer, geo);
      }
    }
  }

  /// 计算衣物落位矩形（像素）。
  Rect _garmentRect(BodyGeometry geo, GarmentLayer layer) {
    final double width = geo.len(layer.widthCm);
    final double height = geo.len(layer.lengthCm);
    final double left = geo.centerX - width / 2;
    switch (layer.type) {
      case FitGarmentType.top:
      case FitGarmentType.dress:
        return Rect.fromLTWH(left, geo.hpsY, width, height);
      case FitGarmentType.pant:
        return Rect.fromLTWH(left, geo.waistY, width, height);
    }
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
        text: _typeLabel(layer.type),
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

  String _typeLabel(FitGarmentType type) {
    switch (type) {
      case FitGarmentType.top:
        return '上衣';
      case FitGarmentType.dress:
        return '连衣裙';
      case FitGarmentType.pant:
        return '裤子';
    }
  }

  @override
  bool shouldRepaint(covariant _GarmentPainter oldDelegate) {
    if (oldDelegate.metrics.heightCm != metrics.heightCm ||
        oldDelegate.metrics.shoulderWidthCm != metrics.shoulderWidthCm ||
        oldDelegate.metrics.bustCm != metrics.bustCm ||
        oldDelegate.metrics.waistCm != metrics.waistCm ||
        oldDelegate.metrics.hipCm != metrics.hipCm ||
        oldDelegate.style.fill != style.fill ||
        oldDelegate.layers.length != layers.length) {
      return true;
    }
    for (int i = 0; i < layers.length; i++) {
      if (oldDelegate.layers[i] != layers[i]) return true;
    }
    return false;
  }
}
