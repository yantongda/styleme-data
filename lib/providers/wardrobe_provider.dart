import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database_helper.dart';
import '../core/image_processor.dart';
import '../models/wardrobe_item.dart';

/// 衣橱单品状态管理。
///
/// [WardrobeNotifier] 以 [AsyncNotifier] 管理**全量**单品列表：build 时从本地
/// 加密数据库加载，所有写操作（增/改/删/标记丢失找回）先落地数据库再刷新内存，
/// 保证界面与本地数据一致。
///
/// 界面层筛选（分类 / 搜索 / 丢失）通过独立 StateProvider + 派生 Provider
/// [filteredWardrobeProvider] 完成，符合 Riverpod 单向数据流。
final AsyncNotifierProvider<WardrobeNotifier, List<WardrobeItem>>
    wardrobeProvider =
    AsyncNotifierProvider<WardrobeNotifier, List<WardrobeItem>>(
  WardrobeNotifier.new,
);

/// 当前选中的分类筛选（null = 全部）。
final StateProvider<String?> wardrobeCategoryFilterProvider =
    StateProvider<String?>((Ref ref) => null);

/// 搜索关键词（按名称 / 颜色）。
final StateProvider<String> wardrobeSearchQueryProvider =
    StateProvider<String>((Ref ref) => '');

/// 是否仅显示已丢失单品（false = 显示在柜单品）。
final StateProvider<bool> wardrobeShowLostProvider =
    StateProvider<bool>((Ref ref) => false);

/// 派生：按 分类 + 搜索 + 丢失标记 过滤后的单品列表。
final Provider<List<WardrobeItem>> filteredWardrobeProvider =
    Provider<List<WardrobeItem>>((Ref ref) {
  final List<WardrobeItem> all =
      ref.watch(wardrobeProvider).value ?? const <WardrobeItem>[];
  final String? category = ref.watch(wardrobeCategoryFilterProvider);
  final String query = ref.watch(wardrobeSearchQueryProvider).trim().toLowerCase();
  final bool showLost = ref.watch(wardrobeShowLostProvider);

  return all.where((WardrobeItem e) {
    // 丢失标记筛选。
    if (showLost != !e.isActive) return false;
    // 分类筛选。
    if (category != null && e.category != category) return false;
    // 搜索：按名称 / 颜色（中文与色值均可命中）。
    if (query.isNotEmpty) {
      final bool hit = e.name.toLowerCase().contains(query) ||
          e.color.toLowerCase().contains(query) ||
          e.colorHex.toLowerCase().contains(query);
      if (!hit) return false;
    }
    return true;
  }).toList();
});

class WardrobeNotifier extends AsyncNotifier<List<WardrobeItem>> {
  @override
  Future<List<WardrobeItem>> build() => DatabaseHelper.instance.getAllItems();

  /// 新增单品并刷新列表。
  Future<void> add(WardrobeItem item) async {
    await DatabaseHelper.instance.insertItem(item);
    state = AsyncData<List<WardrobeItem>>(
      <WardrobeItem>[item, ...(state.value ?? <WardrobeItem>[])],
    );
  }

  /// 更新单品并刷新列表。
  Future<void> saveItem(WardrobeItem item) async {
    final WardrobeItem updated = item.copyWith(updatedAt: DateTime.now());
    await DatabaseHelper.instance.updateItem(updated);
    final List<WardrobeItem> list = state.value ?? <WardrobeItem>[];
    state = AsyncData<List<WardrobeItem>>(
      list.map((WardrobeItem e) => e.id == updated.id ? updated : e).toList(),
    );
  }

  /// 删除单品（仅数据库；图片清理见 [removeWithImages]）。
  Future<void> remove(String id) async {
    await DatabaseHelper.instance.deleteItem(id);
    state = AsyncData<List<WardrobeItem>>(
      (state.value ?? <WardrobeItem>[])
          .where((WardrobeItem e) => e.id != id)
          .toList(),
    );
  }

  /// 删除单品并连带清理本地图片（原图 + 缩略图）。
  Future<void> removeWithImages(WardrobeItem item) async {
    await ImageProcessor.instance
        .deleteItemImages(item.imagePath, item.thumbPath);
    await remove(item.id);
  }

  /// 标记为丢失（isActive = false）。
  Future<void> markLost(String id) async {
    final WardrobeItem? target = _find(id);
    if (target == null) return;
    await saveItem(target.copyWith(isActive: false));
  }

  /// 标记为找回（isActive = true）。
  Future<void> markFound(String id) async {
    final WardrobeItem? target = _find(id);
    if (target == null) return;
    await saveItem(target.copyWith(isActive: true));
  }

  /// 在内存列表中按 id 查找（不触库）。
  WardrobeItem? _find(String id) {
    for (final WardrobeItem e in state.value ?? <WardrobeItem>[]) {
      if (e.id == id) return e;
    }
    return null;
  }
}
