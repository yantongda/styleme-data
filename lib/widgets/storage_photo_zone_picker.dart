import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../models/storage_furniture.dart';
import '../providers/storage_provider.dart';
import 'app_button.dart';
import 'zone_highlight_overlay.dart';

/// 录入衣物时的「图片选分区」控件。
///
/// - 展示已添加的家具列表（横向 chips）；无家具时引导去「我的家具」添加；
/// - 选中家具后展示其照片（带分区标注），点击分区回调；
/// - 兼容原来的文字录入模式（两者可并存，点击分区自动回填文字字段）。
class StoragePhotoZonePicker extends ConsumerStatefulWidget {
  /// 当前已选分区 id（外部状态，用于展示「已选」）。
  final String? selectedZoneId;

  /// 点击分区回调（返回家具 + 分区）。
  final void Function(StorageFurniture furniture, StorageZone zone) onPicked;

  const StoragePhotoZonePicker({
    super.key,
    this.selectedZoneId,
    required this.onPicked,
  });

  @override
  ConsumerState<StoragePhotoZonePicker> createState() =>
      _StoragePhotoZonePickerState();
}

class _StoragePhotoZonePickerState
    extends ConsumerState<StoragePhotoZonePicker> {
  String? _furnitureId;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<StorageFurniture>> furniture =
        ref.watch(storageProvider);
    final List<StorageFurniture> list =
        furniture.value ?? const <StorageFurniture>[];

    // 若当前选中的家具已被删除，重置。
    if (_furnitureId != null &&
        list.isNotEmpty &&
        !list.any((StorageFurniture f) => f.id == _furnitureId)) {
      _furnitureId = null;
    }

    if (furniture.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '还没有家具照片，先添加家具并标注分区，之后就能点照片选位置',
                style: theme.textTheme.bodySmall,
              ),
            ),
            // 与左侧说明文字紧邻 → compact（40dp），不占用照片手势区。
            AppButton.compact(
              label: '去添加',
              variant: AppButtonVariant.text,
              onPressed: () => context.push('/storage'),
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
                    onSelected: (bool sel) =>
                        setState(() => _furnitureId = sel ? f.id : null),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (current == null)
          Text(
            '选择上面的家具，然后在照片上点击衣物所在分区',
            style: theme.textTheme.bodySmall,
          )
        else
          _buildPhotoPicker(theme, current, list),
      ],
    );
  }

  Widget _buildPhotoPicker(
    ThemeData theme,
    StorageFurniture current,
    List<StorageFurniture> all,
  ) {
    final AsyncValue<List<StorageZone>> zones =
        ref.watch(zonesForFurnitureProvider(current.id));
    final List<StorageZone> zoneList = zones.value ?? const <StorageZone>[];

    if (current.photoPath.isEmpty) {
      return Text(
        '「${current.name}」还没有照片，请先在「我的家具」中拍摄并标注分区',
        style: theme.textTheme.bodySmall,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 180,
            width: double.infinity,
            child: zoneList.isEmpty
                ? Image.file(
                    File(current.photoPath),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(
                      Icons.broken_image_outlined,
                      size: 40,
                    ),
                  )
                : ZoneHighlightOverlay(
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
                    highlightedIds: widget.selectedZoneId == null
                        ? const <String>{}
                        : <String>{widget.selectedZoneId!},
                    blink: false,
                    showAll: true,
                    onZoneTap: (String zoneId) {
                      final StorageZone? zone = zoneList
                          .where((StorageZone z) => z.id == zoneId)
                          .firstOrNull;
                      if (zone != null) widget.onPicked(current, zone);
                    },
                  ),
          ),
        ),
        if (widget.selectedZoneId != null && zoneList.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Builder(builder: (BuildContext context) {
              final StorageZone? selected = zoneList
                  .where((StorageZone z) => z.id == widget.selectedZoneId)
                  .firstOrNull;
              if (selected == null) return const SizedBox.shrink();
              return Text(
                '已选：${current.name} > ${selected.zoneName}'
                '（${kZoneTypeMap[selected.zoneType] ?? selected.zoneType}）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              );
            }),
          )
        else if (zoneList.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '该家具还没有分区标注，点右上角「去标注」添加',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
