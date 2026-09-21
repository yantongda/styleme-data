import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../core/responsive.dart';
import '../core/standard_library.dart';
import '../models/location_history.dart';
import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';
import '../providers/wardrobe_provider.dart';
import '../services/location_service.dart';
import '../widgets/app_button.dart';
import '../widgets/empty_state.dart';
import '../widgets/standard_outfit_demos.dart';
import '../widgets/storage_zone_picker_sheet.dart';

/// 衣橱列表：搜索 + 分类筛选 + 网格展示，点击进入详情，长按进入**多选模式**。
///
/// 多选模式：
/// - 长按任意卡片进入（可跨筛选继续点选）；
/// - 「全选」按当前筛选条件全选（如当前筛选为「冬季」即全选冬季衣物）；
/// - 底部操作栏：「移动到」→ 图片版分区选择器 → 批量更新位置 + 写历史；
/// - 「退出」清空选择返回普通浏览。
class WardrobeScreen extends ConsumerStatefulWidget {
  const WardrobeScreen({super.key});

  @override
  ConsumerState<WardrobeScreen> createState() => _WardrobeScreenState();
}

class _WardrobeScreenState extends ConsumerState<WardrobeScreen> {
  final TextEditingController _searchController = TextEditingController();

  /// 多选模式下已选中的单品 id 集合（空 = 非多选模式）。
  final Set<String> _selectedIds = <String>{};

  bool get _multiSelectMode => _selectedIds.isNotEmpty;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<WardrobeItem>> items = ref.watch(wardrobeProvider);
    final List<WardrobeItem> filtered = ref.watch(filteredWardrobeProvider);
    final String? category = ref.watch(wardrobeCategoryFilterProvider);
    final bool showLost = ref.watch(wardrobeShowLostProvider);

    // 冷启动兜底触发标准图册复制（幂等，沙盒已存在则跳过；splash 已触发，
    // 此处二次触发无副作用，确保任意入口进衣橱都有示例内容）。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => StandardLibrary.instance.ensureCopied(),
    );

    return Scaffold(
      appBar: AppBar(
        title: _multiSelectMode
            ? Text('已选 ${_selectedIds.length} 件')
            : const Text('我的衣橱'),
        leading: _multiSelectMode
            ? AppIconButton(
                icon: Icons.close,
                tooltip: '退出多选',
                onPressed: () => setState(_selectedIds.clear),
              )
            : null,
        actions: _multiSelectMode
            ? <Widget>[
                // 按当前筛选条件全选（AppBar 内，紧凑高度避免挤压标题）。
                AppButton.compact(
                  label: '全选',
                  variant: AppButtonVariant.text,
                  isDisabled: filtered.isEmpty,
                  onPressed: () => setState(() {
                        _selectedIds
                          ..clear()
                          ..addAll(filtered.map((WardrobeItem e) => e.id));
                      }),
                ),
              ]
            : null,
      ),
      floatingActionButton: _multiSelectMode
          ? null
          : FloatingActionButton.extended(
              onPressed: () => context.push('/add'),
              icon: const Icon(Icons.add),
              label: const Text('添加单品'),
            ),
      body: Column(
        children: <Widget>[
          _buildSearchBar(theme),
          _buildFilterChips(category, showLost),
          Expanded(
            child: items.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (Object error, _) => Center(child: Text('加载失败：$error')),
              data: (List<WardrobeItem> _) => filtered.isEmpty
                  ? _buildEmptyStateWithDemos(theme)
                  : _buildGrid(filtered),
            ),
          ),
        ],
      ),
      // 多选底部操作栏：移动到 / 洗衣篮 / 临时位置。
      bottomNavigationBar: _multiSelectMode
          ? _buildBatchBar(theme)
          : null,
    );
  }

  /// 空状态文案：区分「衣橱为空」与「筛选无结果」。
  String get _isEmptyMessage {
    final String query = ref.read(wardrobeSearchQueryProvider).trim();
    final String? category = ref.read(wardrobeCategoryFilterProvider);
    if (query.isNotEmpty || category != null || ref.read(wardrobeShowLostProvider)) {
      return '没有找到匹配的单品，试试调整筛选条件';
    }
    return '衣橱还是空的，点击右下角添加第一件单品吧';
  }

  /// 空态增强：图标 + 提示 + 示例搭配横滑（仅在衣橱真正为空时显示）。
  /// 筛选无结果仍用通用 EmptyState。
  Widget _buildEmptyStateWithDemos(ThemeData theme) {
    final String query = ref.read(wardrobeSearchQueryProvider).trim();
    final String? category = ref.read(wardrobeCategoryFilterProvider);
    final bool hasFilter = query.isNotEmpty || category != null || ref.read(wardrobeShowLostProvider);
    if (hasFilter) {
      return EmptyState(
        icon: Icons.checkroom_outlined,
        message: _isEmptyMessage,
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.checkroom_outlined,
            size: 64,
            color: theme.colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              _isEmptyMessage,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '以下是示例搭配，参考后开始构建你的衣橱',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          const StandardOutfitDemos(),
        ],
      ),
    );
  }

  Widget _buildSearchBar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: TextField(
        controller: _searchController,
        onChanged: (String v) =>
            ref.read(wardrobeSearchQueryProvider.notifier).state = v,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索名称或颜色',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : AppIconButton(
                  icon: Icons.clear,
                  tooltip: '清除搜索',
                  onPressed: () {
                    _searchController.clear();
                    ref.read(wardrobeSearchQueryProvider.notifier).state = '';
                  },
                ),
          isDense: true,
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        ),
      ),
    );
  }

  /// 分类筛选 Chips（全部 + 5 分类）+「仅看已丢失」切换。
  Widget _buildFilterChips(String? category, bool showLost) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        children: <Widget>[
          _categoryChip('全部', null, category == null),
          for (final String code in kCategoryOrder) ...[
            const SizedBox(width: 8),
            _categoryChip(categoryLabel(code), code, category == code),
          ],
          const SizedBox(width: 12),
          FilterChip(
            label: const Text('仅看已丢失'),
            selected: showLost,
            onSelected: (bool v) =>
                ref.read(wardrobeShowLostProvider.notifier).state = v,
          ),
        ],
      ),
    );
  }

  Widget _categoryChip(String label, String? code, bool selected) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) =>
            ref.read(wardrobeCategoryFilterProvider.notifier).state = code,
      ),
    );
  }

  /// 网格：按可用宽度自适应列数（≥900→4 / ≥600→3 / 其余→2），小屏不溢出。
  Widget _buildGrid(List<WardrobeItem> list) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int columns = gridColumnsForWidth(constraints.maxWidth);
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 0.72,
          ),
          itemCount: list.length,
          itemBuilder: (BuildContext context, int i) {
            final WardrobeItem item = list[i];
            final bool selected = _selectedIds.contains(item.id);
            // 每个卡片独立 RepaintBoundary：滚动时单卡重绘不波及其余卡片，
            // 配合 Image.file 的 cacheWidth 降采样，保证列表滚动流畅。
            return RepaintBoundary(
              child: _ItemCard(
                item: item,
                selected: selected,
                selectionMode: _multiSelectMode,
                onTap: _multiSelectMode
                    ? () => setState(() {
                          if (!_selectedIds.add(item.id)) {
                            _selectedIds.remove(item.id);
                          }
                        })
                    : () => context.push('/item/${item.id}'),
                onLongPress: () {
                  if (_multiSelectMode) return;
                  // 长按进入多选并选中当前件。
                  setState(() {
                    _selectedIds.add(item.id);
                  });
                },
              ),
            );
          },
        );
      },
    );
  }

  // -------- 批量操作 --------

  /// 多选底部操作栏：移动到 / 放入洗衣篮 / 临时收纳。
  Widget _buildBatchBar(ThemeData theme) {
    final List<WardrobeItem> selected = _selectedItems();
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          border: Border(
            top: BorderSide(color: theme.colorScheme.outlineVariant),
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: AppButton(
                label: '移动到',
                icon: Icons.drive_file_move_outlined,
                isDisabled: selected.isEmpty,
                onPressedAsync: _batchMove,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: AppButton(
                label: '洗衣篮',
                variant: AppButtonVariant.outlined,
                icon: Icons.local_laundry_service_outlined,
                isDisabled: selected.isEmpty,
                onPressedAsync: () => _batchToLaundry(selected),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 当前选中的单品列表（保持衣橱列表顺序）。
  List<WardrobeItem> _selectedItems() {
    final List<WardrobeItem> all =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    return all
        .where((WardrobeItem e) => _selectedIds.contains(e.id))
        .toList();
  }

  /// 批量移动到：弹出图片版分区选择器 → 批量更新位置 + 写历史。
  Future<void> _batchMove() async {
    final List<WardrobeItem> selected = _selectedItems();
    if (selected.isEmpty) return;
    final (StorageFurniture, StorageZone)? target =
        await StorageZonePickerSheet.show(context, title: '批量移动到');
    if (target == null || !mounted) return;
    final StorageFurniture furniture = target.$1;
    final StorageZone zone = target.$2;

    final BulkMoveResult result = await LocationService.instance.moveItems(
      selected,
      toZoneId: zone.id,
      targetZoneName: zone.zoneName,
      targetFurnitureName: furniture.name,
      changeType: LocationChangeType.move,
      note: '批量移动',
    );
    if (!mounted) return;
    // 刷新衣橱列表（位置字段已更新）。
    ref.invalidate(wardrobeProvider);
    setState(_selectedIds.clear);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将 ${result.moved} 件移动到「$furniture.name > ${zone.zoneName}」')),
    );
  }

  /// 批量放入洗衣篮（待洗衣）。
  Future<void> _batchToLaundry(List<WardrobeItem> selected) async {
    for (final WardrobeItem it in selected) {
      await LocationService.instance.addToLaundryBasket(it);
    }
    if (!mounted) return;
    ref.invalidate(wardrobeProvider);
    setState(_selectedIds.clear);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已将 ${selected.length} 件放入洗衣篮，洗好说“衣服洗好了”归位')),
    );
  }

  /// 长按已改为进入多选模式；编辑 / 标记丢失 / 删除等功能在
  /// 单品详情页（/item/:id）提供完整入口。
}

/// 单品卡片：缩略图 + 名称 + 分类标签；丢失时置灰并显示角标。
/// 多选模式下：选中显示勾选遮罩与右上角圆圈对勾。
class _ItemCard extends StatelessWidget {
  final WardrobeItem item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// 是否处于多选模式（显示选择遮罩）。
  final bool selectionMode;

  /// 当前是否被选中。
  final bool selected;

  const _ItemCard({
    required this.item,
    required this.onTap,
    required this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? thumb = item.thumbPath.isNotEmpty
        ? item.thumbPath
        : (item.imagePath.isNotEmpty ? item.imagePath : null);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selected
            ? BorderSide(color: theme.colorScheme.primary, width: 2)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (thumb != null)
                    Image.file(
                      File(thumb),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      // 缩略图显示尺寸远小于 400px 源图，降采样解码防 OOM。
                      cacheWidth: 240,
                      errorBuilder: (_, __, ___) => _placeholder(theme),
                    )
                  else
                    _placeholder(theme),
                  // 丢失角标。
                  if (!item.isActive)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          '已丢失',
                          style: TextStyle(color: Colors.white, fontSize: 11),
                        ),
                      ),
                    ),
                  // 丢失置灰遮罩。
                  if (!item.isActive)
                    Positioned.fill(
                      child: Container(color: Colors.black38),
                    ),
                  // 多选选中遮罩 + 对勾。
                  if (selectionMode)
                    Positioned.fill(
                      child: Container(
                        color: selected
                            ? theme.colorScheme.primary.withValues(alpha: 0.25)
                            : Colors.black12,
                      ),
                    ),
                  if (selectionMode)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: selected
                              ? theme.colorScheme.primary
                              // 主题化半透明底（叠在图片缩略图上，描边兜底可辨）。
                              : theme.colorScheme.surface.withValues(
                                  alpha: 0.85,
                                ),
                          border: Border.all(
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline,
                          ),
                        ),
                        child: selected
                            ? const Icon(Icons.check, size: 16, color: Colors.white)
                            : null,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.name.isEmpty ? '未命名单品' : item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      // 颜色小圆点（有 hex 时展示）。
                      if (_parseHex(item.colorHex) != null) ...<Widget>[
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: _parseHex(item.colorHex),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Flexible(
                        child: Text(
                          categoryLabel(item.category),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(ThemeData theme) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      width: double.infinity,
      child: const Center(child: Icon(Icons.checkroom_outlined, size: 36)),
    );
  }

  /// 解析 '#RRGGBB' 为 Color；非法返回 null。
  Color? _parseHex(String hex) {
    if (hex.isEmpty) return null;
    final String cleaned = hex.replaceFirst('#', '');
    if (cleaned.length != 6) return null;
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }
}
