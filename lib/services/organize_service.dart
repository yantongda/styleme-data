import '../core/database_helper.dart';
import '../core/constants.dart';
import '../models/temporary_location.dart';
import '../models/wardrobe_item.dart';
import 'temporary_location_service.dart';

/// 待整理汇总。
///
/// 待整理 = 今日已穿（status=worn_today）单品 + 未归位临时位置单品。
class OrganizeSummary {
  /// 今日已穿、待归位的单品。
  final List<WardrobeItem> wornToday;

  /// 未归位的临时位置（单品 + 记录）。
  final List<(WardrobeItem, TemporaryLocation)> tempLocations;

  const OrganizeSummary({
    this.wornToday = const <WardrobeItem>[],
    this.tempLocations = const <(WardrobeItem, TemporaryLocation)>[],
  });

  /// 待整理总数。
  int get total => wornToday.length + tempLocations.length;

  /// 是否为空（无待整理项）。
  bool get isEmpty => total == 0;
}

/// 全部归位结果。
class OrganizeReturnResult {
  /// 由「今日已穿」重置为「干净」的件数。
  final int cleanedCount;

  /// 临时位置归位的件数。
  final int returnedCount;

  const OrganizeReturnResult({
    this.cleanedCount = 0,
    this.returnedCount = 0,
  });

  /// 总处理件数。
  int get total => cleanedCount + returnedCount;
}

/// 整理聚合服务（衣橱生命周期 · 场景 C）。
///
/// 合并「待整理列表」= status=worn_today 单品 + 未归位临时位置；提供「全部归位」
/// （批量重置状态 / 批量归位）与单件归位。所有写库走 [DatabaseHelper]（本地加密）。
class OrganizeService {
  OrganizeService._();

  static final OrganizeService instance = OrganizeService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  /// 汇总待整理项。
  Future<OrganizeSummary> summarize() async {
    final List<WardrobeItem> all = await _db.getAllItems();
    final List<WardrobeItem> worn = all
        .where((WardrobeItem it) =>
            it.isActive && it.status == kStatusWornToday)
        .toList();
    final List<(WardrobeItem, TemporaryLocation)> temp =
        await TemporaryLocationService.instance.pendingItems();
    return OrganizeSummary(wornToday: worn, tempLocations: temp);
  }

  /// 单件「今日已穿」归位：status 重置为 clean。
  Future<void> returnWornItem(String itemId) async {
    await _db.updateItemFields(itemId, <String, Object?>{'status': kStatusClean});
  }

  /// 全部归位：
  /// - 所有 status=worn_today 且在柜单品 → 重置为 clean（清空待整理状态）；
  /// - 所有未归位临时位置 → 标记已归位 + 取消通知。
  /// 返回处理件数汇总。
  Future<OrganizeReturnResult> returnAll() async {
    final List<WardrobeItem> all = await _db.getAllItems();
    int cleaned = 0;
    for (final WardrobeItem it in all) {
      if (it.isActive && it.status == kStatusWornToday) {
        await _db.updateItemFields(
          it.id,
          <String, Object?>{'status': kStatusClean},
        );
        cleaned++;
      }
    }
    final int returned =
        await TemporaryLocationService.instance.returnAll();
    return OrganizeReturnResult(
      cleanedCount: cleaned,
      returnedCount: returned,
    );
  }
}
