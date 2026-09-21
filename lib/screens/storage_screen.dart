import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/constants.dart';
import '../core/image_processor.dart';
import '../models/storage_furniture.dart';
import '../providers/storage_provider.dart';
import '../services/permission_service.dart';
import '../widgets/app_button.dart';

/// 家具管理页：衣柜 / 鞋柜 / 抽屉柜的照片与分区标注入口。
///
/// - 列表展示已添加家具（照片缩略图 + 名称 + 类型 + 分区数）；
/// - 添加家具：拍照/选图 + 名称 + 类型，保存后自动进入分区标注页；
/// - 点击家具进入分区标注；支持编辑（改名 / 换照片 / 改类型）与删除。
class StorageScreen extends ConsumerWidget {
  const StorageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<StorageFurniture>> furniture =
        ref.watch(storageProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('我的家具')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddSheet(context, ref),
        icon: const Icon(Icons.add),
        label: const Text('添加家具'),
      ),
      body: furniture.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, _) => Center(child: Text('加载失败：$e')),
        data: (List<StorageFurniture> list) {
          if (list.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.chair_outlined,
                        size: 64, color: theme.colorScheme.outline),
                    const SizedBox(height: 12),
                    Text(
                      '还没有家具照片',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '拍摄衣柜 / 鞋柜 / 抽屉柜照片，'
                      '之后位置指引会在照片上高亮衣物所在分区',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            itemCount: list.length,
            itemBuilder: (BuildContext context, int i) =>
                _FurnitureCard(furniture: list[i]),
          );
        },
      ),
    );
  }

  /// 添加家具（底部弹层：名称 + 类型 + 拍照/选图）。
  Future<void> _showAddSheet(
    BuildContext context,
    WidgetRef ref, {
    StorageFurniture? existing,
  }) async {
    final TextEditingController nameCtrl =
        TextEditingController(text: existing?.name ?? '');
    String type = existing?.type ?? FurnitureType.wardrobe;
    String? photoPath = existing?.photoPath;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setSheet) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  16,
                  20,
                  MediaQuery.of(context).viewInsets.bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      existing == null ? '添加家具' : '编辑家具',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 16),
                    // 照片（拍照 / 相册）。
                    Center(
                      child: InkWell(
                        onTap: () async {
                          final String? path = await _pickFurniturePhoto(
                              sheetContext);
                          if (path != null) setSheet(() => photoPath = path);
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 160,
                          height: 120,
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: photoPath != null && photoPath!.isNotEmpty
                              ? Image.file(
                                  File(photoPath!),
                                  fit: BoxFit.cover,
                                )
                              : Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Icon(Icons.photo_camera_outlined,
                                        size: 32,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .outline),
                                    const SizedBox(height: 4),
                                    Text(
                                      '拍照 / 选图',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: '家具名称',
                        hintText: '如：主卧衣柜 / 玄关鞋柜',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: type,
                      decoration: const InputDecoration(
                        labelText: '类型',
                        isDense: true,
                      ),
                      items: kFurnitureTypeOptions
                          .map(
                            (String code) => DropdownMenuItem<String>(
                              value: code,
                              child: Text(kFurnitureTypeMap[code] ?? code),
                            ),
                          )
                          .toList(),
                      onChanged: (String? v) =>
                          setSheet(() => type = v ?? FurnitureType.wardrobe),
                    ),
                    const SizedBox(height: 20),
                    // 保存（新建时直接进入分区标注）。异步回调：保存期间自动禁用 +
                    // 转圈，避免连点创建多条家具记录。
                    AppButton(
                      label: existing == null ? '保存并标注分区' : '保存',
                      expand: true,
                      onPressedAsync: () async {
                        final String name = nameCtrl.text.trim();
                        if (name.isEmpty) {
                          ScaffoldMessenger.of(sheetContext).showSnackBar(
                            const SnackBar(content: Text('请填写家具名称')),
                          );
                          return;
                        }
                        final StorageNotifier notifier =
                            ref.read(storageProvider.notifier);
                        if (existing == null) {
                          final StorageFurniture created =
                              StorageFurniture.create(
                            name: name,
                            type: type,
                            photoPath: photoPath ?? '',
                          );
                          await notifier.add(created);
                          if (sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                          // 新家具直接进入分区标注。
                          if (context.mounted) {
                            context.push(
                              '/storage-annotation',
                              extra: created,
                            );
                          }
                        } else {
                          final StorageFurniture updated =
                              existing.copyWith(
                            name: name,
                            type: type,
                            photoPath: photoPath ?? existing.photoPath,
                          );
                          await notifier.save(updated);
                          if (sheetContext.mounted) {
                            Navigator.of(sheetContext).pop();
                          }
                        }
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 拍照 / 相册选择家具照片，返回保存到沙盒后的路径。
  Future<String?> _pickFurniturePhoto(BuildContext context) async {
    final bool? useCamera = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => SimpleDialog(
        title: const Text('选择照片来源'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const ListTile(
              leading: Icon(Icons.photo_camera_outlined),
              title: Text('拍照'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const ListTile(
              leading: Icon(Icons.photo_library_outlined),
              title: Text('从相册选择'),
            ),
          ),
        ],
      ),
    );
    if (useCamera == null) return null;

    if (useCamera) {
      final bool granted =
          await PermissionService.instance.requestCamera();
      if (!granted) return null;
    }
    final XFile? xfile = await ImagePicker().pickImage(
      source: useCamera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (xfile == null) return null;
    // 照片直接保存到沙盒 storage_photos/（不建临时家具记录）。
    return ImageProcessor.instance.saveFurniturePhoto(File(xfile.path));
  }
}

/// 家具卡片。
class _FurnitureCard extends ConsumerWidget {
  final StorageFurniture furniture;

  const _FurnitureCard({required this.furniture});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<StorageZone>> zones =
        ref.watch(zonesForFurnitureProvider(furniture.id));

    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/storage-annotation', extra: furniture),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: <Widget>[
              // 照片缩略图（无照片显示类型图标）。
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: furniture.photoPath.isNotEmpty
                      ? Image.file(
                          File(furniture.photoPath),
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, __, ___) => _typeIcon(theme),
                        )
                      : _typeIcon(theme),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      furniture.name,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${kFurnitureTypeMap[furniture.type] ?? furniture.type}'
                      ' · ${zones.value?.length ?? 0} 个分区',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              AppIconButton(
                icon: Icons.edit_outlined,
                iconSize: 20,
                tooltip: '编辑',
                onPressed: () => _edit(context, ref),
              ),
              AppIconButton(
                icon: Icons.delete_outline,
                iconSize: 20,
                tooltip: '删除',
                onPressed: () => _delete(context, ref),
              ),
              AppIconButton(
                icon: Icons.replay_circle_filled_outlined,
                iconSize: 20,
                tooltip: '重新布置（重拍 + 自动识别分区内衣物）',
                onPressed: () => context.push('/relayout', extra: furniture),
              ),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _typeIcon(ThemeData theme) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        furniture.type == FurnitureType.shoeCabinet
            ? Icons.checkroom_outlined
            : (furniture.type == FurnitureType.drawerCabinet
                ? Icons.vertical_shades_closed_outlined
                : Icons.chair_outlined),
        size: 28,
        color: theme.colorScheme.outline,
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    // 复用添加底部弹层（传入 existing）。
    const StorageScreen screen = StorageScreen();
    await screen._showAddSheet(context, ref, existing: furniture);
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除家具'),
        content: Text('删除「${furniture.name}」将同时删除其全部分区标注，'
            '已关联分区的衣物将回退为文字位置显示。确定删除？'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          AppButton.compact(
            label: '删除',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(storageProvider.notifier).remove(furniture);
    }
  }
}
