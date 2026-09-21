import 'package:flutter/material.dart';

import '../core/standard_library.dart';
import 'app_button.dart';

/// 标准示例搭配横滑预览（用于衣橱空态/冷启动示例内容）。
///
/// 直接使用 bundle 资源（无需等待 [StandardLibrary.ensureCopied]），资源
/// 来自 `assets/standard_library/outfit_demo_1..3.png`。每张卡片展示一个
/// 示例搭配，点击可在全屏弹窗中放大查看。
class StandardOutfitDemos extends StatelessWidget {
  /// 预设示例数量（与 StandardLibrary 中 _demoPalettes 一致）。
  static const int kCount = 3;

  /// 卡片宽度（px）。
  final double cardWidth;

  /// 卡片高度（px）。
  final double cardHeight;

  /// 是否启用点击放大（默认开）。
  final bool enableZoom;

  const StandardOutfitDemos({
    super.key,
    this.cardWidth = 130,
    this.cardHeight = 200,
    this.enableZoom = true,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      height: cardHeight + 28,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        itemCount: kCount,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (BuildContext context, int i) {
          final int index = i + 1;
          final String bundlePath = StandardLibrary.instance.outfitDemoBundlePath(index);
          return _DemoCard(
            index: index,
            bundlePath: bundlePath,
            width: cardWidth,
            height: cardHeight,
            enableZoom: enableZoom,
            theme: theme,
          );
        },
      ),
    );
  }
}

class _DemoCard extends StatelessWidget {
  final int index;
  final String bundlePath;
  final double width;
  final double height;
  final bool enableZoom;
  final ThemeData theme;

  const _DemoCard({
    required this.index,
    required this.bundlePath,
    required this.width,
    required this.height,
    required this.enableZoom,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final Widget card = Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: width,
        height: height,
        child: Image.asset(
          bundlePath,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Center(
            child: Icon(
              Icons.checkroom_outlined,
              color: theme.colorScheme.outline,
            ),
          ),
        ),
      ),
    );
    if (!enableZoom) return card;
    return InkWell(
      onTap: () => _showFullscreen(context, bundlePath, index),
      child: card,
    );
  }

  void _showFullscreen(BuildContext context, String bundlePath, int index) {
    showDialog<void>(
      context: context,
      builder: (BuildContext c) => Dialog(
        backgroundColor: Colors.black87,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          alignment: Alignment.topRight,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(8),
              child: Image.asset(bundlePath, fit: BoxFit.contain),
            ),
            AppIconButton(
              icon: Icons.close,
              tooltip: '关闭',
              color: Colors.white,
              onPressed: () => Navigator.pop(c),
            ),
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Center(
                child: Text(
                  '示例搭配 $index',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
