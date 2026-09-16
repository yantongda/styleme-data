import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/outfit.dart';
import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';
import '../providers/storage_provider.dart';
import '../providers/voice_provider.dart';
import '../widgets/outfit_preview_card.dart';
import '../widgets/zone_highlight_overlay.dart';

/// 穿戴顺序：上装 → 下装 → 外套 → 鞋子 → 配饰（编号与播报均按此顺序）。
const List<String> _wearOrder = <String>[
  'top',
  'bottom',
  'outer',
  'shoes',
  'accessory',
];

/// 编号圆点色板（与列表项一一对应）。
const List<Color> _numberColors = <Color>[
  Color(0xFFE53935),
  Color(0xFFFB8C00),
  Color(0xFF43A047),
  Color(0xFF1E88E5),
  Color(0xFF8E24AA),
];

/// 位置指引页（**图片化**）。
///
/// - 顶部：组合效果图 + 彩色编号圆点；
/// - 主体：按**家具分组**展示 —— 有照片与分区标注的家具显示照片，
///   衣物所在分区在照片上**高亮闪烁**（半透明填充 + 边框 + 标签）；
///   未关联分区的单品归入「其他」文字分组回退展示；
/// - 点击列表项 / 语音指令（「衬衫在哪」「下一个」「显示衣柜」）
///   切换高亮分区并语音播报。
class LocationScreen extends ConsumerStatefulWidget {
  final Outfit outfit;

  const LocationScreen({super.key, required this.outfit});

  @override
  ConsumerState<LocationScreen> createState() => _LocationScreenState();
}

/// 按家具分组的展示单元。
class _FurnitureGroup {
  /// 分组标题（家具名或「其他」）。
  final String title;

  /// 关联的家具（null = 文字兜底分组）。
  final StorageFurniture? furniture;

  /// 该家具的分区（id → 分区）。
  final Map<String, StorageZone> zonesById;

  /// 分组内单品（按穿戴顺序）。
  final List<OutfitItem> items;

  const _FurnitureGroup({
    required this.title,
    required this.furniture,
    required this.zonesById,
    required this.items,
  });

  /// 是否为「照片 + 分区」分组（可图片化高亮）。
  bool get isPhoto =>
      furniture != null && furniture!.photoPath.isNotEmpty && zonesById.isNotEmpty;
}

class _LocationScreenState extends ConsumerState<LocationScreen> {
  /// 按穿戴顺序排列的有效单品（含所在 OutfitItem）。
  late final List<OutfitItem> _ordered;

  /// 当前高亮/播报中的单品下标（-1 = 无）。
  int _activeIndex = -1;

  final ScrollController _scroll = ScrollController();
  final List<GlobalKey> _groupKeys = <GlobalKey>[];

  @override
  void initState() {
    super.initState();
    _ordered = _sortByWearOrder(widget.outfit.validItems);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 按穿戴顺序排序（未在顺序表中的品类排末尾，保持原相对顺序）。
  List<OutfitItem> _sortByWearOrder(List<OutfitItem> items) {
    final List<OutfitItem> result = <OutfitItem>[...items];
    result.sort((OutfitItem a, OutfitItem b) {
      final int ia = _orderIndex(a);
      final int ib = _orderIndex(b);
      return ia.compareTo(ib);
    });
    return result;
  }

  int _orderIndex(OutfitItem e) {
    final String category = e.item?.category ?? '';
    final int i = _wearOrder.indexOf(category);
    return i < 0 ? _wearOrder.length : i;
  }

  // -------------------- 分组 --------------------

  /// 构建分组：有 zone_id 且分区/家具存在的 → 照片分组；否则文字兜底。
  List<_FurnitureGroup> _buildGroups(
    List<StorageFurniture> furniture,
    List<StorageZone> allZones,
  ) {
    final Map<String, StorageFurniture> furnitureById =
        <String, StorageFurniture>{
      for (final StorageFurniture f in furniture) f.id: f,
    };
    final Map<String, StorageZone> zoneById = <String, StorageZone>{
      for (final StorageZone z in allZones) z.id: z,
    };

    final Map<String, _FurnitureGroup> groups = <String, _FurnitureGroup>{};
    for (final OutfitItem e in _ordered) {
      final WardrobeItem item = e.item!;
      final StorageZone? zone = zoneById[item.zoneId];
      final StorageFurniture? furn =
          zone == null ? null : furnitureById[zone.furnitureId];
      final String key = furn?.id ?? 'text';
      final String title = furn?.name ?? (furn != null ? '未命名家具' : '其他');

      final _FurnitureGroup existing = groups.putIfAbsent(
        key,
        () => _FurnitureGroup(
          title: title,
          furniture: furn,
          zonesById: <String, StorageZone>{},
          items: <OutfitItem>[],
        ),
      );
      if (furn != null && zone != null) {
        existing.zonesById[zone.id] = zone;
      }
      existing.items.add(e);
    }
    return groups.values.toList();
  }

  /// 当前高亮分区的 id（属于活动单品）。
  String? get _activeZoneId {
    if (_activeIndex < 0 || _activeIndex >= _ordered.length) return null;
    final String zoneId = _ordered[_activeIndex].item!.zoneId;
    return zoneId.isEmpty ? null : zoneId;
  }

  // -------------------- 语音播报 --------------------

  /// 单品位置播报文本：优先分区图片化话术，回退文字位置。
  String _locationText(WardrobeItem item) {
    final String name = item.name.isEmpty ? '这件单品' : item.name;
    final String path = item.storagePath;
    if (path.isEmpty) return '$name未设置存放位置';
    return '$name在$path，已在照片中标记';
  }

  /// 依次播报全部单品位置，播报中的单品高亮其分区。
  Future<void> _speakAll() async {
    if (_speaking) return; // 已在播报
    for (int i = 0; i < _ordered.length; i++) {
      if (!mounted) return;
      setState(() => _activeIndex = i);
      _scrollToGroupOf(i);
      await _speakActive(i);
    }
    if (mounted) setState(() => _activeIndex = -1);
  }

  bool _speaking = false;

  /// 激活单品：高亮分区 + 滚动到分组 + （可选）播报。
  void _activate(int index, {bool speak = false}) {
    if (index < 0 || index >= _ordered.length) return;
    setState(() => _activeIndex = index);
    _scrollToGroupOf(index);
    if (speak) {
      _speakActive(index);
    }
  }

  Future<void> _speakActive(int index) async {
    if (_speaking) return;
    _speaking = true;
    await ref
        .read(voiceProvider.notifier)
        .speakAndUpdate(_locationText(_ordered[index].item!));
    _speaking = false;
  }

  // -------------------- 滚动定位 --------------------

  void _scrollToGroupOf(int itemIndex) {
    final OutfitItem target = _ordered[itemIndex];
    // 找到目标单品所在分组的下标。
    final List<_FurnitureGroup> groups = _groups;
    for (int g = 0; g < groups.length; g++) {
      if (groups[g].items.any(
        (OutfitItem e) => e.item?.id == target.item?.id,
      )) {
        _scrollToGroup(g);
        return;
      }
    }
  }

  void _scrollToGroup(int groupIndex) {
    if (groupIndex < 0 || groupIndex >= _groupKeys.length) return;
    final BuildContext? ctx = _groupKeys[groupIndex].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        alignment: 0.1,
      );
    }
  }

  // -------------------- 语音指令 --------------------

  void _handleZoneGuideText(String text) {
    if (text.isEmpty) return;
    final VoiceNotifier voice = ref.read(voiceProvider.notifier);
    voice.consumeFinalText();
    if (!mounted) return;

    final List<_FurnitureGroup> groups = _groups;
    final ZoneGuideCommand? cmd = VoiceNotifier.resolveZoneGuideCommand(
      text,
      ordered: _ordered.map((OutfitItem e) => e.item!).toList(),
      furnitureNames: groups.map((_FurnitureGroup g) => g.title).toList(),
    );
    if (cmd == null) return;

    switch (cmd.action) {
      case ZoneGuideAction.locate:
        _activate(cmd.index, speak: true);
      case ZoneGuideAction.next:
        final int next = _activeIndex < 0
            ? 0
            : (_activeIndex + 1) % _ordered.length;
        _activate(next, speak: true);
      case ZoneGuideAction.prev:
        final int prev = _activeIndex <= 0
            ? _ordered.length - 1
            : _activeIndex - 1;
        _activate(prev, speak: true);
      case ZoneGuideAction.showFurniture:
        final String kw = cmd.furnitureKeyword ?? '';
        for (int g = 0; g < groups.length; g++) {
          if (groups[g].title.contains(kw)) {
            _scrollToGroup(g);
            return;
          }
        }
        // 未命中家具：显示第一组照片。
        if (groups.isNotEmpty) _scrollToGroup(0);
    }
  }

  late List<_FurnitureGroup> _groups;

  // -------------------- 构建 --------------------

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<StorageFurniture> furniture =
        ref.watch(storageProvider).value ?? const <StorageFurniture>[];
    final List<StorageZone> allZones =
        ref.watch(allZonesProvider).value ?? const <StorageZone>[];
    _groups = _buildGroups(furniture, allZones);
    _groupKeys
      ..clear()
      ..addAll(<GlobalKey>[
        for (int i = 0; i < _groups.length; i++) GlobalKey(),
      ]);

    // 位置指引语音：仅在当前路由为顶层时消费，避免与首页抢指令。
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) {
        if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
        _handleZoneGuideText(next);
      },
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('位置指引'),
        actions: <Widget>[
          IconButton(
            icon: const Icon(Icons.volume_up_outlined),
            tooltip: '重复播报',
            onPressed: _ordered.isEmpty ? null : _speakAll,
          ),
        ],
      ),
      body: _ordered.isEmpty
          ? const Center(child: Text('没有可指引的单品'))
          : Column(
              children: <Widget>[
                _buildPreview(theme),
                const SizedBox(height: 4),
                Expanded(
                  child: ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    children: <Widget>[
                      for (int g = 0; g < _groups.length; g++)
                        Padding(
                          key: _groupKeys[g],
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _buildGroupCard(theme, _groups[g]),
                        ),
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            onPressed: _ordered.isEmpty ? null : _speakAll,
            icon: _speaking
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.replay),
            label: Text(_speaking ? '播报中…' : '重复播报'),
          ),
        ),
      ),
    );
  }

  /// 顶部：组合效果图 + 编号圆点。
  Widget _buildPreview(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: SizedBox(
        height: 170,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints c) {
            final double w = c.maxWidth;
            const double h = 170.0;
            return Stack(
              children: <Widget>[
                OutfitPreviewCard(items: _ordered, height: h),
                for (int i = 0; i < _ordered.length; i++)
                  if (_slotOf(_ordered[i]) != null)
                    Positioned(
                      left: w * _slotOf(_ordered[i])!.left + 6,
                      top: h * _slotOf(_ordered[i])!.top + 6,
                      child: _NumberBadge(
                        number: i + 1,
                        color: _numberColors[i % _numberColors.length],
                      ),
                    ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 分组卡片：照片 + 分区高亮 + 单品列表（或文字兜底）。
  Widget _buildGroupCard(ThemeData theme, _FurnitureGroup group) {
    if (!group.isPhoto) {
      return Card(
        elevation: 0,
        color: theme.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.inventory_2_outlined,
                      size: 18, color: theme.colorScheme.outline),
                  const SizedBox(width: 6),
                  Text(group.title, style: theme.textTheme.titleSmall),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '未关联分区照片，以下为文字位置',
                style: theme.textTheme.bodySmall,
              ),
              for (final OutfitItem e in group.items)
                _buildItemTile(theme, group, e),
            ],
          ),
        ),
      );
    }

    final StorageFurniture furn = group.furniture!;
    final List<StorageZone> zoneList = group.zonesById.values.toList()
      ..sort((StorageZone a, StorageZone b) {
        if ((a.y1 - b.y1).abs() > 0.005) return a.y1.compareTo(b.y1);
        return a.x1.compareTo(b.x1);
      });

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 分组标题。
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Row(
              children: <Widget>[
                Icon(
                  furn.type == 'shoe_cabinet'
                      ? Icons.checkroom_outlined
                      : Icons.chair_outlined,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(group.title, style: theme.textTheme.titleSmall),
                ),
                Text(
                  '${group.items.length} 件',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          // 照片 + 分区高亮。
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: SizedBox(
              height: 220,
              child: ZoneHighlightOverlay(
                imagePath: furn.photoPath,
                zones: zoneList
                    .map(
                      (StorageZone z) => HighlightZone(
                        id: z.id,
                        name: z.zoneName,
                        x1: z.x1,
                        y1: z.y1,
                        x2: z.x2,
                        y2: z.y2,
                      ),
                    )
                    .toList(),
                highlightedIds: _activeZoneId == null
                    ? const <String>{}
                    : <String>{_activeZoneId!},
                blink: true,
                showAll: true,
              ),
            ),
          ),
          // 该家具内的单品列表。
          for (final OutfitItem e in group.items) _buildItemTile(theme, group, e),
        ],
      ),
    );
  }

  Widget _buildItemTile(ThemeData theme, _FurnitureGroup group, OutfitItem e) {
    final WardrobeItem item = e.item!;
    final int index = _ordered.indexOf(e);
    final bool active = index == _activeIndex;
    final StorageZone? zone = group.zonesById[item.zoneId];
    final String subtitle = zone != null
        ? '分区：${zone.zoneName}'
        : (item.storagePath.isEmpty ? '未设置存放位置' : item.storagePath);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      elevation: 0,
      color: active
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      child: ListTile(
        dense: true,
        onTap: () => _activate(index, speak: true),
        leading: Stack(
          children: <Widget>[
            _thumb(item, 40, 80),
            Positioned(
              left: -4,
              top: -4,
              child: _NumberBadge(
                number: index + 1,
                color: _numberColors[index % _numberColors.length],
              ),
            ),
          ],
        ),
        title: Text(
          item.name.isEmpty ? '未命名单品' : item.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Icon(
          active ? Icons.my_location : Icons.location_on_outlined,
          size: 18,
          color: active
              ? theme.colorScheme.primary
              : theme.colorScheme.outline,
        ),
      ),
    );
  }

  /// 单品在模板中的槽位（按品类匹配 [kOutfitSlots]）。
  OutfitSlot? _slotOf(OutfitItem e) {
    final String category = e.item?.category ?? '';
    for (final OutfitSlot slot in kOutfitSlots) {
      if (slot.category == category) return slot;
    }
    return null;
  }

  Widget _thumb(WardrobeItem it, double size, int cacheWidth) {
    final String? path = it.thumbPath.isNotEmpty
        ? it.thumbPath
        : (it.imagePath.isNotEmpty ? it.imagePath : null);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: path != null
            ? Image.file(
                File(path),
                fit: BoxFit.cover,
                cacheWidth: cacheWidth,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.checkroom_outlined),
              )
            : const Icon(Icons.checkroom_outlined),
      ),
    );
  }
}

/// 彩色编号圆点。
class _NumberBadge extends StatelessWidget {
  final int number;
  final Color color;

  const _NumberBadge({required this.number, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.5),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 3,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        '$number',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
