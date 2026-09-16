import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 归一化分区矩形（0..1，相对照片宽高）。
class HighlightZone {
  final String id;
  final String name;
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  const HighlightZone({
    required this.id,
    required this.name,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });
}

/// 照片 + 分区高亮叠加层。
///
/// - 输入：家具照片路径 + 分区坐标列表（归一化）；
/// - 用 [LayoutBuilder] + [Positioned] 在照片实际显示区域上叠加高亮矩形
///   （半透明填充 + 边框 + 名称标签）；
/// - 高亮分区支持**闪烁动画**（[AnimationController] repeat reverse）；
/// - 多分区同时高亮时自动分配不同颜色；
/// - 可选 [onZoneTap]（录入时点选分区）。
class ZoneHighlightOverlay extends StatefulWidget {
  final String imagePath;

  /// 全部分区（标注页 / 录入页 / 指引页共用一份坐标）。
  final List<HighlightZone> zones;

  /// 需要高亮（闪烁）的分区 id 集合。
  final Set<String> highlightedIds;

  /// 是否开启闪烁动画（仅当存在高亮分区时生效）。
  final bool blink;

  /// 是否渲染全部分区（未高亮的以淡色描边 + 小标签展示）。
  final bool showAll;

  /// 点击分区回调（录入页点选分区；null = 不可点击）。
  final ValueChanged<String>? onZoneTap;

  /// 固定高度（null = 撑满父约束）。
  final double? height;

  /// 测试/调试：照片宽高比覆盖（解码前先用此值布局）。
  static double? debugAspectOverride;

  const ZoneHighlightOverlay({
    super.key,
    required this.imagePath,
    required this.zones,
    this.highlightedIds = const <String>{},
    this.blink = true,
    this.showAll = false,
    this.onZoneTap,
    this.height,
  });

  @override
  State<ZoneHighlightOverlay> createState() => _ZoneHighlightOverlayState();
}

/// 多分区高亮色板（与指引页编号色系区分，避免视觉混淆）。
const List<Color> kZoneHighlightPalette = <Color>[
  Color(0xFFF9A825), // amber
  Color(0xFF43A047), // green
  Color(0xFF1E88E5), // blue
  Color(0xFFE53935), // red
  Color(0xFF8E24AA), // purple
  Color(0xFFFB8C00), // orange
];

class _ZoneHighlightOverlayState extends State<ZoneHighlightOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _blinkController;
  double? _aspect; // 照片宽高比（width / height）

  @override
  void initState() {
    super.initState();
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _loadAspect();
    if (widget.highlightedIds.isNotEmpty && widget.blink) {
      _blinkController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant ZoneHighlightOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool shouldBlink =
        widget.highlightedIds.isNotEmpty && widget.blink;
    if (shouldBlink && !_blinkController.isAnimating) {
      _blinkController.repeat(reverse: true);
    } else if (!shouldBlink && _blinkController.isAnimating) {
      _blinkController.stop();
      _blinkController.value = 1;
    }
  }

  /// 读取照片真实宽高比（contain 布局对齐归一化坐标用）。
  Future<void> _loadAspect() async {
    final File f = File(widget.imagePath);
    if (!await f.exists()) return;
    try {
      final Uint8List bytes = await f.readAsBytes();
      final ui.Image im = await decodeImageFromList(bytes);
      final double aspect = im.width / im.height;
      im.dispose();
      if (mounted) setState(() => _aspect = aspect);
    } catch (_) {
      // 解码失败保留默认 3:4。
    }
  }

  @override
  void dispose() {
    _blinkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double aspect =
        _aspect ?? ZoneHighlightOverlay.debugAspectOverride ?? (3 / 4);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = c.maxWidth;
        final double h = widget.height ?? c.maxHeight;
        if (w <= 0 || h <= 0) return const SizedBox.shrink();

        // 照片 contain 显示区域（居中，保持纵横比）。
        double contentW = w;
        double contentH = h;
        if (aspect > w / h) {
          contentH = w / aspect;
        } else {
          contentW = h * aspect;
        }
        final double left = (w - contentW) / 2;
        final double top = (h - contentH) / 2;

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: <Widget>[
            // 照片（含失败占位）。
            Positioned(
              left: left,
              top: top,
              width: contentW,
              height: contentH,
              child: Image.file(
                File(widget.imagePath),
                fit: BoxFit.fill,
                errorBuilder: (_, __, ___) => Container(
                  color: theme.colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.photo_outlined,
                    size: 40,
                    color: theme.colorScheme.outline,
                  ),
                ),
              ),
            ),
            // 分区叠加。
            for (int i = 0; i < widget.zones.length; i++)
              _buildZone(
                widget.zones[i],
                i,
                left,
                top,
                contentW,
                contentH,
                theme,
              ),
          ],
        );
      },
    );
  }

  Widget _buildZone(
    HighlightZone zone,
    int index,
    double left,
    double top,
    double contentW,
    double contentH,
    ThemeData theme,
  ) {
    final bool highlighted = widget.highlightedIds.contains(zone.id);
    if (!highlighted && !widget.showAll) return const SizedBox.shrink();

    final Color color = kZoneHighlightPalette[index % kZoneHighlightPalette.length];

    final Widget box = Container(
      decoration: BoxDecoration(
        color: highlighted
            ? color.withValues(alpha: 0.35)
            : Colors.black.withValues(alpha: 0.05),
        border: Border.all(
          color: highlighted ? color : Colors.black38,
          width: highlighted ? 2.5 : 1,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Stack(
        children: <Widget>[
          // 名称标签（高亮时醒目，未高亮时半透明小字）。
          Positioned(
            left: 4,
            top: 2,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: highlighted
                    ? color.withValues(alpha: 0.85)
                    : Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                zone.name,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: highlighted ? 11 : 9,
                  fontWeight: highlighted ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    Widget content = box;
    if (highlighted && widget.blink) {
      content = FadeTransition(
        opacity: Tween<double>(begin: 0.45, end: 1).animate(
          CurvedAnimation(parent: _blinkController, curve: Curves.easeInOut),
        ),
        child: box,
      );
    }

    return Positioned(
      left: left + zone.x1 * contentW,
      top: top + zone.y1 * contentH,
      width: (zone.x2 - zone.x1) * contentW,
      height: (zone.y2 - zone.y1) * contentH,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onZoneTap == null
            ? null
            : () => widget.onZoneTap!(zone.id),
        child: content,
      ),
    );
  }
}
