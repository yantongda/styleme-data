import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/storage_furniture.dart';
import '../providers/storage_provider.dart';
import 'zone_highlight_overlay.dart';

/// 批量移动目标选择器（底部弹层，图片版家具/分区选择）。
///
/// 交互：
/// 1. 顶部横向家具 chips（无家具时引导去「我的家具」添加）；
/// 2. 选中家具后展示照片（带分区高亮），**点击分区确认目标**；
/// 3. 也支持「仅文字位置」（无分区兜底，如临时收纳箱名）。
///
/// 返回 (家具, 分区)；两者均可空（空 = 取消）。
class StorageZonePickerSheet extends ConsumerStatefulWidget {
  /// 弹层标题（如「批量移动到」）。
  final String title;

  const StorageZonePickerSheet({super.key, this.title = '选择目标位置'});

  /// 弹出底部弹层并等待结果。
  ///
  /// 返回 (家具, 分区)；取消返回 null。
  static Future<(StorageFurniture, StorageZone)?> show(
    BuildContext context, {
    String title = '选择目标位置',
  }) {
    return showModalBottomSheet<(StorageFurniture, StorageZone)>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext context) => FractionallySizedBox(
        heightFactor: 0.8,
        child: StorageZonePickerSheet(title: title),
      ),
    );
  }

  @override
  ConsumerState<StorageZonePickerSheet> createState() =>
      _StorageZonePickerSheetState();
}

class _StorageZonePickerSheetState extends ConsumerState<StorageZonePickerSheet> {
  String? _furnitureId;
  StorageZone? _picked;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<StorageFurniture>> furniture =
        ref.watch(storageProvider);
    final List<StorageFurniture> list =
        furniture.value ?? const <StorageFurniture>[];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(widget.title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Expanded(child: _buildBody(theme, furniture, list)),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _picked == null
                    ? null
                    : () => Navigator.of(context).pop(_result()),
                icon: const Icon(Icons.drive_file_move_outlined),
                label: Text(
                  _picked == null
                      ? '请选择分区'
                      : '移动到「${_targetLabel()}」',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    ThemeData theme,
    AsyncValue<List<StorageFurniture>> furniture,
    List<StorageFurniture> list,
  ) {
    if (furniture.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.chair_outlined, size: 48),
            const SizedBox(height: 12),
            const Text('还没有家具照片'),
            const SizedBox(height: 4),
            Text(
              '先添加家具并标注分区，就能在照片上选择移动目标',
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: () {
                Navigator.of(context).pop();
                context.push('/storage');
              },
              child: const Text('去添加家具'),
            ),
          ],
        ),
      );
    }

    final StorageFurniture? current = list
        .where((StorageFurniture f) => f.id == _furnitureId)
        .firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // 家具 chips。
        SizedBox(
          height: 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: <Widget>[
              for (final StorageFurniture f in list)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f.name),
                    selected: f.id == _furnitureId,
                    onSelected: (bool sel) => setState(() {
                      _furnitureId = sel ? f.id : null;
                      _picked = null;
                    }),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: current == null
              ? Center(
                  child: Text(
                    '选择上面的家具，然后在照片上点击目标分区',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : _buildPhotoPicker(theme, current),
        ),
      ],
    );
  }

  Widget _buildPhotoPicker(ThemeData theme, StorageFurniture current) {
    final AsyncValue<List<StorageZone>> zones =
        ref.watch(zonesForFurnitureProvider(current.id));
    final List<StorageZone> zoneList = zones.value ?? const <StorageZone>[];

    if (current.photoPath.isEmpty) {
      return Center(
        child: Text(
          '「${current.name}」还没有照片，请先在「我的家具」中拍摄并标注分区',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    if (zoneList.isEmpty) {
      return Center(
        child: Text(
          '「${current.name}」还没有分区标注，点右上角「去标注」添加',
          style: theme.textTheme.bodySmall,
        ),
      );
    }

    return Center(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: double.infinity,
          height: double.infinity,
          child: ZoneHighlightOverlay(
            imagePath: current.photoPath,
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
            highlightedIds: _picked == null
                ? const <String>{}
                : <String>{_picked!.id},
            blink: false,
            showAll: true,
            onZoneTap: (String zoneId) {
              final StorageZone? zone = zoneList
                  .where((StorageZone z) => z.id == zoneId)
                  .firstOrNull;
              if (zone != null) {
                setState(() => _picked = zone);
              }
            },
          ),
        ),
      ),
    );
  }

  String _targetLabel() {
    final StorageFurniture? f = _furnitureId == null
        ? null
        : (ref.read(storageProvider).value ?? const <StorageFurniture>[])
            .where((StorageFurniture e) => e.id == _furnitureId)
            .firstOrNull;
    final String furnitureName = f?.name ?? '';
    final String zoneName = _picked?.zoneName ?? '';
    if (furnitureName.isEmpty) return zoneName;
    if (zoneName.isEmpty) return furnitureName;
    return '$furnitureName > $zoneName';
  }

  (StorageFurniture, StorageZone)? _result() {
    final StorageZone? zone = _picked;
    final StorageFurniture? f = _furnitureId == null
        ? null
        : (ref.read(storageProvider).value ?? const <StorageFurniture>[])
            .where((StorageFurniture e) => e.id == _furnitureId)
            .firstOrNull;
    if (zone == null) return null;
    return (f ?? StorageFurniture.create(name: ''), zone);
  }
}
