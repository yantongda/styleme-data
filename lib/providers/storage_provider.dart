import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../core/database_helper.dart';
import '../core/image_processor.dart';
import '../models/storage_furniture.dart';

/// 家具与分区状态管理。
///
/// [StorageNotifier] 以 [AsyncNotifier] 管理**全量家具列表**（storage_furniture）：
/// build 时从本地加密数据库加载，增/改/删先落库再刷新内存。
/// 分区（storage_zone）通过 [zonesForFurnitureProvider]（family）按家具查询，
/// 标注页保存后由 [StorageNotifier.refresh] / invalidate 保持最新。
final AsyncNotifierProvider<StorageNotifier, List<StorageFurniture>>
    storageProvider =
    AsyncNotifierProvider<StorageNotifier, List<StorageFurniture>>(
  StorageNotifier.new,
);

/// 某家具的分区列表（按 sort_order 升序）。
final zonesForFurnitureProvider =
    FutureProvider.autoDispose.family<List<StorageZone>, String>(
  (Ref ref, String furnitureId) {
    return DatabaseHelper.instance.getZonesForFurniture(furnitureId);
  },
);

/// 全部分区（位置指引页按单品 zone_id 反查家具与分区）。
final allZonesProvider = FutureProvider.autoDispose<List<StorageZone>>(
  (Ref ref) async {
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> maps = await db.query('storage_zone');
    return maps.map(StorageZone.fromMap).toList();
  },
);

class StorageNotifier extends AsyncNotifier<List<StorageFurniture>> {
  @override
  Future<List<StorageFurniture>> build() =>
      DatabaseHelper.instance.getAllFurniture();

  /// 强制重载（标注页保存 / 删除后调用，刷新 zonesForFurnitureProvider 缓存）。
  void refresh() {
    ref.invalidate(zonesForFurnitureProvider);
    ref.invalidate(allZonesProvider);
    ref.invalidateSelf();
  }

  /// 新增家具并刷新列表。
  Future<void> add(StorageFurniture furniture) async {
    await DatabaseHelper.instance.insertFurniture(furniture);
    state = AsyncData<List<StorageFurniture>>(
      <StorageFurniture>[furniture, ...(state.value ?? <StorageFurniture>[])],
    );
  }

  /// 更新家具并刷新列表。
  Future<void> save(StorageFurniture furniture) async {
    final StorageFurniture updated =
        furniture.copyWith(updatedAt: DateTime.now());
    await DatabaseHelper.instance.updateFurniture(updated);
    final List<StorageFurniture> list = state.value ?? <StorageFurniture>[];
    state = AsyncData<List<StorageFurniture>>(
      list
          .map((StorageFurniture e) => e.id == updated.id ? updated : e)
          .toList(),
    );
  }

  /// 删除家具（连带分区），并清理本地照片。
  Future<void> remove(StorageFurniture furniture) async {
    await DatabaseHelper.instance.deleteFurniture(furniture.id);
    await ImageProcessor.instance.deleteFurniturePhoto(furniture.photoPath);
    state = AsyncData<List<StorageFurniture>>(
      (state.value ?? <StorageFurniture>[])
          .where((StorageFurniture e) => e.id != furniture.id)
          .toList(),
    );
  }

  /// 保存家具照片并更新家具记录（新照片或替换照片）。
  Future<StorageFurniture> attachPhoto(
    StorageFurniture furniture,
    File source,
  ) async {
    final String photoPath =
        await ImageProcessor.instance.saveFurniturePhoto(source);
    final StorageFurniture updated =
        furniture.copyWith(photoPath: photoPath, updatedAt: DateTime.now());
    await save(updated);
    return updated;
  }

  /// 在内存列表中按 id 查找（不触库）。
  StorageFurniture? find(String id) {
    for (final StorageFurniture e in state.value ?? <StorageFurniture>[]) {
      if (e.id == id) return e;
    }
    return null;
  }
}
