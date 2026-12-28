/// 全端共享的「轮廓锚点陈列」契约。
///
/// 手机、桌面、网页乃至未来镜端共用同一套部位、同一套单品选项、
/// 同一套相对锚点坐标与同一套「衣橱里有几件」小数字语义；
/// 各端只替换中心区域（[CenterStage]）的渲染来源，不复制产品逻辑。
library;

import 'generated_asset_manifest.dart';

/// 围绕人体轮廓的推荐部位（顺序自上而下）。
enum OutfitSlot {
  hat('帽子', 'hat'),
  jewel('首饰', 'jewel'),
  outer('外套', 'outer'),
  top('上衣', 'top'),
  bottom('下装', 'bottom'),
  shoes('鞋', 'shoes'),
  bag('包', 'bag');

  const OutfitSlot(this.label, this.code);

  final String label;
  final String code;
}

/// 某一格的一个授权推荐单品。
///
/// [countInWardrobe] 是显示在授权图右上角的小数字，语义严格为
/// 「用户衣橱里这类衣服有几件」（0 表示没有，仅作灵感推荐）。
class OutfitOption {
  const OutfitOption({
    required this.label,
    required this.countInWardrobe,
    required this.colorValue,
    this.art = 'rect',
    this.assetPath,
    this.detailAssetPath,
    this.code,
  });

  final String label;
  final int countInWardrobe;
  final int colorValue;
  final String art;

  /// 已生成的授权平铺图路径；null 时回退色块示意图。
  final String? assetPath;

  /// 同款纯微距特写路径；有则在明细页展示细节小窗。
  final String? detailAssetPath;

  /// 对应图鉴编号（如 01-上衣），用于查 60 维核心标签。
  final String? code;

  OutfitOption copyWith({int? countInWardrobe}) => OutfitOption(
        label: label,
        countInWardrobe: countInWardrobe ?? this.countInWardrobe,
        colorValue: colorValue,
        art: art,
        assetPath: assetPath,
        detailAssetPath: detailAssetPath,
        code: code,
      );
}

/// 一个部位的候选列表（全端同一份结构）。
class SlotCandidates {
  const SlotCandidates({required this.slot, required this.options});

  final OutfitSlot slot;
  final List<OutfitOption> options;
}

/// 一次对话或点击产生的画面变更：只更新指定部位，其余不动。
class OutfitPatch {
  const OutfitPatch({required this.slot, required this.optionIndex});

  final OutfitSlot slot;
  final int optionIndex;

  /// 空补丁表示「不动画面」，例如纯问答。
  static const OutfitPatch none = OutfitPatch(slot: OutfitSlot.hat, optionIndex: -1);

  bool get isEmpty => optionIndex < 0;
}

/// 整套陈列的状态：每个部位当前选中第几个候选。
class OutfitState {
  OutfitState(this._selected)
      : assert(_selected.length == OutfitSlot.values.length);

  final Map<OutfitSlot, int> _selected;

  int indexOf(OutfitSlot slot) => _selected[slot] ?? 0;

  OutfitOption optionOf(OutfitSlot slot, Map<OutfitSlot, SlotCandidates> catalog) {
    final list = catalog[slot]!.options;
    final i = indexOf(slot);
    return list[i >= 0 && i < list.length ? i : 0];
  }

  OutfitState apply(OutfitPatch patch, Map<OutfitSlot, SlotCandidates> catalog) {
    if (patch.isEmpty) return this;
    final list = catalog[patch.slot]!.options;
    if (patch.optionIndex < 0 || patch.optionIndex >= list.length) return this;
    final next = Map<OutfitSlot, int>.from(_selected);
    next[patch.slot] = patch.optionIndex;
    return OutfitState(next);
  }

  static OutfitState initial() => OutfitState({
        for (final s in OutfitSlot.values) s: 0,
      });
}

/// 部位在容器中的相对锚点（0..1），由 0..1 归一化坐标驱动响应式排布。
///
/// 手机竖屏、桌面宽屏、网页与镜端共用同一组锚点，
/// 仅按容器宽高缩放，保证「帽子在头侧、鞋在脚侧」的语义一致。
class SlotAnchor {
  const SlotAnchor({required this.dx, required this.dy, required this.side});

  /// 卡片左上角或右上角的相对横坐标。
  final double dx;

  /// 卡片顶部的相对纵坐标。
  final double dy;

  /// 'left' 表示以 dx 为左边界，'right' 表示以 dx 为右边界。
  final String side;

  static const Map<OutfitSlot, SlotAnchor> anchors = {
    OutfitSlot.hat: SlotAnchor(dx: 0.04, dy: 0.05, side: 'left'),
    OutfitSlot.jewel: SlotAnchor(dx: 0.96, dy: 0.16, side: 'right'),
    // 7 部位：左 3 / 右 4，具体纵向位置由 ContourStage 按同侧均分，避免重叠。
    OutfitSlot.outer: SlotAnchor(dx: 0.96, dy: 0.02, side: 'right'),
    OutfitSlot.top: SlotAnchor(dx: 0.03, dy: 0.28, side: 'left'),
    OutfitSlot.bottom: SlotAnchor(dx: 0.97, dy: 0.45, side: 'right'),
    OutfitSlot.shoes: SlotAnchor(dx: 0.04, dy: 0.76, side: 'left'),
    OutfitSlot.bag: SlotAnchor(dx: 0.96, dy: 0.78, side: 'right'),
  };
}

/// 默认演示目录：授权推荐单品 + 「衣橱里有几件」小数字。
///
/// 真实版本由端侧 AI 建档与推荐引擎填充，结构与本契约完全一致。
Map<OutfitSlot, SlotCandidates> defaultDemoCatalog() => {
      OutfitSlot.hat: const SlotCandidates(
        slot: OutfitSlot.hat,
        options: [
          OutfitOption(label: '米色遮阳帽', countInWardrobe: 2, colorValue: 0xFFC9A87C, art: 'hat'),
          OutfitOption(label: '浅灰针织帽', countInWardrobe: 1, colorValue: 0xFF9A9A96, art: 'hat'),
          OutfitOption(label: '深蓝渔夫帽', countInWardrobe: 0, colorValue: 0xFF2E405B, art: 'hat'),
        ],
      ),
      OutfitSlot.jewel: const SlotCandidates(
        slot: OutfitSlot.jewel,
        options: [
          OutfitOption(label: '细金项链', countInWardrobe: 1, colorValue: 0xFFC9A24B, art: 'jewel'),
          OutfitOption(label: '珍珠耳钉', countInWardrobe: 2, colorValue: 0xFFE8E2D6, art: 'pearl'),
          OutfitOption(label: '暖橙丝巾', countInWardrobe: 3, colorValue: 0xFFC96A45, art: 'scarf'),
        ],
      ),
      OutfitSlot.outer: const SlotCandidates(
        slot: OutfitSlot.outer,
        options: [
          OutfitOption(label: '单排扣廓形西装外套', countInWardrobe: 1, colorValue: 0xFFBDB1A0, art: 'knit'),
          OutfitOption(label: '压胶冲锋衣', countInWardrobe: 0, colorValue: 0xFF333436, art: 'knit', assetPath: kAsset04OuterMain),
          OutfitOption(label: '抓绒拼色马甲', countInWardrobe: 1, colorValue: 0xFF6F7A5E, art: 'knit'),
        ],
      ),
      OutfitSlot.top: const SlotCandidates(
        slot: OutfitSlot.top,
        options: [
          OutfitOption(label: '羊毛混纺西装马甲', countInWardrobe: 2, colorValue: 0xFFF6EFE3, art: 'knit', assetPath: kAsset01TopMain, detailAssetPath: kAsset01TopDetail, code: '01-上衣'),
          OutfitOption(label: '亚麻方领衬衫', countInWardrobe: 3, colorValue: 0xFFF1E9DA, art: 'knit', assetPath: kAsset02TopMain, detailAssetPath: kAsset02TopDetail, code: '02-上衣'),
          OutfitOption(label: '重磅水洗牛仔夹克', countInWardrobe: 1, colorValue: 0xFF3C5473, art: 'knit', assetPath: kAsset03TopMain, code: '03-上衣'),
        ],
      ),
      OutfitSlot.bottom: const SlotCandidates(
        slot: OutfitSlot.bottom,
        options: [
          OutfitOption(label: '高腰阔腿西裤', countInWardrobe: 1, colorValue: 0xFFB9B2A6, art: 'pants', assetPath: kAsset01BottomMain, detailAssetPath: kAsset01BottomDetail, code: '01-下装'),
          OutfitOption(label: '卡其休闲裤', countInWardrobe: 2, colorValue: 0xFFBFA47A, art: 'pants'),
          OutfitOption(label: '灰色运动裤', countInWardrobe: 2, colorValue: 0xFF8C8C8C, art: 'pants'),
        ],
      ),
      OutfitSlot.shoes: const SlotCandidates(
        slot: OutfitSlot.shoes,
        options: [
          OutfitOption(label: '圆头玛丽珍平底鞋', countInWardrobe: 2, colorValue: 0xFFB98A63, art: 'shoes', assetPath: kAsset02ShoesMain, detailAssetPath: kAsset02ShoesDetail, code: '02-鞋'),
          OutfitOption(label: '米白平底鞋', countInWardrobe: 1, colorValue: 0xFFDDD3C3, art: 'shoes'),
          OutfitOption(label: '黑色短靴', countInWardrobe: 1, colorValue: 0xFF33302E, art: 'shoes'),
        ],
      ),
      OutfitSlot.bag: const SlotCandidates(
        slot: OutfitSlot.bag,
        options: [
          OutfitOption(label: '复古皮革邮差包', countInWardrobe: 1, colorValue: 0xFF8B5A3C, art: 'bag', assetPath: kAsset03BagMain, detailAssetPath: kAsset03BagDetail, code: '03-包'),
          OutfitOption(label: '褶皱帆布手拎包', countInWardrobe: 1, colorValue: 0xFFF1E9DA, art: 'bag'),
          OutfitOption(label: '结构感托特包', countInWardrobe: 0, colorValue: 0xFFB9B2A6, art: 'bag'),
        ],
      ),
    };
