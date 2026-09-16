import '../core/database_helper.dart';
import '../models/location_history.dart';
import '../models/temporary_location.dart';
import '../models/wardrobe_item.dart';
import 'notification_service.dart';

/// 临时位置服务（衣橱生命周期 · 场景 E）。
///
/// 「把X先放Y」记录一条临时位置，保存其**原位置**（供归位恢复）并按需调度
/// 归位提醒通知；「X归位了」标记已归位并取消通知。单品真实存放位置
/// （storage_*）始终保持不变——临时位置只是元数据标注，归位即清除标注，
/// 天然可逆、零副作用。
///
/// 所有读写走 [DatabaseHelper]（SQLCipher 本地加密库），通知走
/// [NotificationService]（全部本地调度，零网络）。
class TemporaryLocationService {
  TemporaryLocationService._();

  static final TemporaryLocationService instance =
      TemporaryLocationService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  /// 默认提醒时间：现在 < 20:00 则今天 20:00，否则次日 08:00。
  static DateTime defaultRemindAt() {
    final DateTime now = DateTime.now();
    final DateTime tonight20 = DateTime(now.year, now.month, now.day, 20, 0);
    if (now.isBefore(tonight20)) return tonight20;
    final DateTime tomorrow08 = DateTime(
      now.year, now.month, now.day, 8, 0,
    ).add(const Duration(days: 1));
    return tomorrow08;
  }

  /// 记录单品临时位置。
  ///
  /// [fromZoneId] 默认取单品当前分区 id；分区为空则用文字位置字符串兜底，
  /// 供归位时展示「原位置」。返回新建的 [TemporaryLocation] 记录。
  /// [remindAt] 非 null 时调度本地通知（默认 [defaultRemindAt]）。
  Future<TemporaryLocation> place(
    WardrobeItem item, {
    required String placeName,
    DateTime? remindAt,
  }) async {
    final String from =
        item.zoneId.isNotEmpty ? item.zoneId : item.storagePath;
    final DateTime remind = remindAt ?? defaultRemindAt();
    final TemporaryLocation record = TemporaryLocation.create(
      itemId: item.id,
      tempLocationName: placeName,
      fromZoneId: from,
      remindAt: remind.toIso8601String(),
    );
    await _db.insertTemporaryLocation(record);
    // 隐私最小化：用户首次「临时放置」时才按需申请通知权限（见 R1）。
    await NotificationService.instance.ensurePermission();
    await NotificationService.instance.scheduleReminder(
      itemId: item.id,
      title: '整理提醒',
      body: '「${item.name.isEmpty ? '这件衣服' : item.name}」还在$placeName，记得归位',
      at: remind,
    );
    return record;
  }

  /// 按记录 id 归位（标记已归位 + 取消通知 + 写「临时位置归位」历史）。
  Future<void> returnRecord(TemporaryLocation record) async {
    await _db.markTemporaryLocationReturned(record.id);
    await NotificationService.instance.cancelReminder(record.itemId);
    // 审计链路：from = 临时位置名（此刻所在），to = 原位置（恢复点）。
    await _db.insertLocationHistory(
      LocationHistory.create(
        itemId: record.itemId,
        fromZoneId: record.tempLocationName,
        toZoneId: record.fromZoneId,
        changeType: LocationChangeType.temporaryReturn,
        changedAt: DateTime.now(),
        note: '临时位置归位',
      ),
    );
  }

  /// 按单品 id 归位其当前未归位的临时位置；无则返回 false。
  Future<bool> returnByItemId(String itemId) async {
    final TemporaryLocation? record =
        await _db.getActiveTemporaryLocationForItem(itemId);
    if (record == null) return false;
    await returnRecord(record);
    return true;
  }

  /// 全部归位：逐条归位所有未归位记录（含取消提醒 + 写历史）。
  Future<int> returnAll() async {
    final List<TemporaryLocation> active =
        await _db.getActiveTemporaryLocations();
    for (final TemporaryLocation r in active) {
      await returnRecord(r);
    }
    return active.length;
  }

  /// 当前未归位的临时位置列表（单品 + 记录）。
  Future<List<(WardrobeItem, TemporaryLocation)>> pendingItems() async {
    final List<TemporaryLocation> active =
        await _db.getActiveTemporaryLocations();
    if (active.isEmpty) return const <(WardrobeItem, TemporaryLocation)>[];
    final List<WardrobeItem> all = await _db.getAllItems();
    final Map<String, WardrobeItem> byId =
        <String, WardrobeItem>{for (final WardrobeItem it in all) it.id: it};
    final List<(WardrobeItem, TemporaryLocation)> result =
        <(WardrobeItem, TemporaryLocation)>[];
    for (final TemporaryLocation r in active) {
      final WardrobeItem? it = byId[r.itemId];
      if (it != null) result.add((it, r));
    }
    return result;
  }

  /// 延后某条临时位置的提醒（重新调度到默认提醒时间）。
  Future<void> postpone(TemporaryLocation record) async {
    final DateTime remind = defaultRemindAt();
    // 更新记录中的提醒时间。
    final TemporaryLocation updated =
        record.copyWith(remindAt: remind.toIso8601String());
    await _db.insertTemporaryLocation(updated);
    await NotificationService.instance.scheduleReminder(
      itemId: record.itemId,
      title: '整理提醒',
      body: '「记得把衣服归位」提醒已延后', // 文案占位，具体单品由调用方提供
      at: remind,
    );
  }

  /// 更新某条记录的提醒时间（用户自定义）。
  Future<void> reschedule(TemporaryLocation record, DateTime remindAt) async {
    final TemporaryLocation updated =
        record.copyWith(remindAt: remindAt.toIso8601String());
    await _db.insertTemporaryLocation(updated);
    await NotificationService.instance.scheduleReminder(
      itemId: record.itemId,
      title: '整理提醒',
      body: '「记得把衣服归位」', // 文案占位
      at: remindAt,
    );
  }
}
