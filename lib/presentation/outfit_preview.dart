/// 服装拼贴预览（Stack + Positioned 百分比布局）。
///
/// 2026-08-20：以「Flutter 高级工程师 + UI/UX 设计师」身份实现。
///
/// 每件服装由 [ClothingPlacement] 描述：图片路径 + 归一化坐标（0~1）+
/// 旋转角度。[OutfitPreviewCanvas] 用 [LayoutBuilder] 获取父容器宽高，
/// 将百分比转成实际像素，用 [Stack] + [Positioned] + [Transform.rotate]
/// 渲染。图片 `fit: BoxFit.contain`，支持 `Image.asset`（bundle 资源）与
/// `Image.file`（沙盒绝对路径）两种来源。
///
/// 关联 Riverpod 状态：[outfitPlacementsProvider] 为当前画布列表，
/// 外部可通过 `ref.read(outfitPlacementsProvider.notifier).update(...)` 等
/// 方法更新；[OutfitPreviewCanvas] 未显式传入 `placements` 时自动读取该状态。
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// ---------------------------------------------------------------------------
// 模型
// ---------------------------------------------------------------------------

/// 服装放置描述：一张透明 PNG 在画布上的位置 / 大小 / 旋转。
@immutable
class ClothingPlacement {
  /// 图片路径。
  ///
  /// - 以 `assets/` 开头 → [Image.asset]（bundle 资源）。
  /// - 以 `/` 或盘符开头 → [Image.file]（沙盒文件）。
  /// - 空字符串 → 显示占位图标。
  final String imagePath;

  /// 左上角 X（归一化 0~1，0 = 画布左边缘，1 = 右边缘）。
  final double leftPercent;

  /// 左上角 Y（归一化 0~1，0 = 画布顶部，1 = 底部）。
  final double topPercent;

  /// 宽度（归一化 0~1，相对于画布宽度）。
  final double widthPercent;

  /// 旋转角度（度数，顺时针为正）。
  final double rotation;

  /// 层叠顺序（值越大越靠上；默认 0）。
  final int z;

  /// 品类标签（仅用于调试 / 测试断言，不影响渲染）。
  final String? label;

  const ClothingPlacement({
    required this.imagePath,
    required this.leftPercent,
    required this.topPercent,
    required this.widthPercent,
    this.rotation = 0,
    this.z = 0,
    this.label,
  });

  ClothingPlacement copyWith({
    String? imagePath,
    double? leftPercent,
    double? topPercent,
    double? widthPercent,
    double? rotation,
    int? z,
    String? label,
  }) {
    return ClothingPlacement(
      imagePath: imagePath ?? this.imagePath,
      leftPercent: leftPercent ?? this.leftPercent,
      topPercent: topPercent ?? this.topPercent,
      widthPercent: widthPercent ?? this.widthPercent,
      rotation: rotation ?? this.rotation,
      z: z ?? this.z,
      label: label ?? this.label,
    );
  }

  @override
  String toString() =>
      'ClothingPlacement($label, imagePath=$imagePath, '
      'L=${leftPercent.toStringAsFixed(2)}, '
      'T=${topPercent.toStringAsFixed(2)}, '
      'W=${widthPercent.toStringAsFixed(2)}, '
      'rot=${rotation.toStringAsFixed(1)}°)';
}

// ---------------------------------------------------------------------------
// Riverpod 状态
// ---------------------------------------------------------------------------

/// 当前拼贴画布上的服装放置列表。
///
/// 默认含 3 件硬编码测试数据（上衣 / 下装 / 配饰），使用标准图册中的
/// 程序化生成 PNG（`assets/standard_library/item_*.png`）。外部可通
/// 过 `ref.read(outfitPlacementsProvider.notifier)` 的 [OutfitPlacementNotifier]
/// 方法替换 / 追加 / 删除 / 重排。
final NotifierProvider<OutfitPlacementNotifier, List<ClothingPlacement>>
    outfitPlacementsProvider =
    NotifierProvider<OutfitPlacementNotifier, List<ClothingPlacement>>(
  OutfitPlacementNotifier.new,
);

class OutfitPlacementNotifier extends Notifier<List<ClothingPlacement>> {
  @override
  List<ClothingPlacement> build() {
    return _hardcodedDemo;
  }

  /// 替换整个放置列表（返回不可修改副本，保证状态不可被外部直接改）。
  void update(List<ClothingPlacement> placements) {
    state = List<ClothingPlacement>.unmodifiable(placements);
  }

  /// 在末尾追加一件服装。
  void add(ClothingPlacement placement) {
    state = List<ClothingPlacement>.unmodifiable(<ClothingPlacement>[
      ...state,
      placement,
    ]);
  }

  /// 删除指定索引的服装。
  void removeAt(int index) {
    if (index < 0 || index >= state.length) return;
    final List<ClothingPlacement> next = List<ClothingPlacement>.from(state)
      ..removeAt(index);
    state = List<ClothingPlacement>.unmodifiable(next);
  }

  /// 交换两个索引的顺序（用于前后层叠调整）。
  void swap(int a, int b) {
    if (a < 0 || b < 0 || a >= state.length || b >= state.length) return;
    final List<ClothingPlacement> next = List<ClothingPlacement>.from(state);
    final ClothingPlacement tmp = next[a];
    next[a] = next[b];
    next[b] = tmp;
    state = List<ClothingPlacement>.unmodifiable(next);
  }

  /// 清空画布。
  void clear() {
    state = const <ClothingPlacement>[];
  }
}

/// 3 件硬编码演示数据：上衣 / 下装 / 配饰，按画布百分比布局。
List<ClothingPlacement> get _hardcodedDemo => const <ClothingPlacement>[
      // 上衣：画布上部居中，占宽 50%。
      ClothingPlacement(
        imagePath: 'assets/standard_library/item_top.png',
        leftPercent: 0.25,
        topPercent: 0.04,
        widthPercent: 0.5,
        rotation: 0,
        z: 2,
        label: '上衣',
      ),
      // 下装：画布下部居中，占宽 50%。
      ClothingPlacement(
        imagePath: 'assets/standard_library/item_bottom.png',
        leftPercent: 0.25,
        topPercent: 0.46,
        widthPercent: 0.5,
        rotation: 0,
        z: 1,
        label: '下装',
      ),
      // 配饰：左上方小图，占宽 22%。
      ClothingPlacement(
        imagePath: 'assets/standard_library/item_accessory.png',
        leftPercent: 0.06,
        topPercent: 0.05,
        widthPercent: 0.22,
        rotation: 0,
        z: 3,
        label: '配饰',
      ),
    ];

// ---------------------------------------------------------------------------
// Widget
// ---------------------------------------------------------------------------

/// 服装拼贴画布。
///
/// 将 [ClothingPlacement] 列表按百分比坐标渲染到父容器内，支持旋转。
/// 不传 [placements] 时自动监听 [outfitPlacementsProvider]。
class OutfitPreviewCanvas extends ConsumerWidget {
  /// 显式传入的放置列表；为 null 时读取 Riverpod 状态。
  final List<ClothingPlacement>? placements;

  /// 画布背景色（默认透明，露出父容器背景）。
  final Color? backgroundColor;

  /// 图片填充方式（默认 [BoxFit.contain]）。
  final BoxFit fit;

  /// 当 [ClothingPlacement.imagePath] 为空时是否显示占位图标。
  final bool showPlaceholder;

  /// 父容器高度无限（未约束）时使用的画布宽高比（高 / 宽）。
  final double fallbackAspectRatio;

  const OutfitPreviewCanvas({
    super.key,
    this.placements,
    this.backgroundColor,
    this.fit = BoxFit.contain,
    this.showPlaceholder = true,
    this.fallbackAspectRatio = 4 / 3,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<ClothingPlacement> list =
        placements ?? ref.watch(outfitPlacementsProvider);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 父容器宽高：宽度必须有限；高度无限时退回宽高比推算。
        final double w = constraints.maxWidth;
        final double h = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : w * fallbackAspectRatio;

        // 按 z 升序渲染，值大者后绘（在上方）。
        final List<ClothingPlacement> ordered =
            List<ClothingPlacement>.from(list)
              ..sort((ClothingPlacement a, ClothingPlacement b) => a.z - b.z);

        final List<Widget> children = <Widget>[
          for (final ClothingPlacement p in ordered)
            _buildPlacement(p, w, h),
        ];

        return SizedBox(
          width: w,
          height: h,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: backgroundColor,
              border: Border.all(
                color: Theme.of(context)
                    .colorScheme
                    .outline
                    .withValues(alpha: 0.25),
                width: 1,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                clipBehavior: Clip.none,
                children: children,
              ),
            ),
          ),
        );
      },
    );
  }

  /// 将单件服装的百分比坐标转换为像素并渲染。
  Widget _buildPlacement(ClothingPlacement p, double canvasW, double canvasH) {
    final double px = p.leftPercent * canvasW;
    final double py = p.topPercent * canvasH;
    final double wp = p.widthPercent * canvasW;

    final Widget img = _buildImage(p, wp);

    // 旋转以图片中心为轴（默认 alignment = center）。
    final Widget rotated = Transform.rotate(
      angle: p.rotation * math.pi / 180,
      child: img,
    );

    // 仅约束 left / top / width，高度由图片自身宽高比决定。
    return Positioned(
      left: px,
      top: py,
      width: wp,
      child: rotated,
    );
  }

  /// 根据路径前缀选择 Image.asset / Image.file / 占位图标。
  Widget _buildImage(ClothingPlacement p, double width) {
    if (p.imagePath.isEmpty) {
      if (!showPlaceholder) return const SizedBox.shrink();
      return Center(
        child: Icon(
          Icons.checkroom_outlined,
          size: width * 0.5,
          color: Colors.grey,
        ),
      );
    }

    final Image image;
    if (p.imagePath.startsWith('assets/')) {
      image = Image.asset(
        p.imagePath,
        width: width,
        fit: fit,
        // 透明 PNG 无需背景。
        color: null,
        filterQuality: FilterQuality.high,
      );
    } else {
      image = Image.file(
        File(p.imagePath),
        width: width,
        fit: fit,
        filterQuality: FilterQuality.high,
      );
    }

    // 用 Semantics 暴露品类，便于测试断言与无障碍。
    return Semantics(
      label: p.label ?? '服装',
      child: image,
    );
  }
}
