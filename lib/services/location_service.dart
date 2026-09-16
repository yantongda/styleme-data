import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../core/database_helper.dart';
import '../models/location_history.dart';
import '../models/wardrobe_item.dart';

/// 批量移动结果汇总（语音 / UI 播报用）。
class BulkMoveResult {
  /// 实际更新的单品数。
  final int moved;

  /// 目标分区名（无分区为空串）。
  final String targetZoneName;

  /// 是否命中「无目标」（如衣橱为空 / 筛选无结果）。
  final bool empty;

  const BulkMoveResult({
    required this.moved,
    this.targetZoneName = '',
    this.empty = false,
  });
}

/// 分区衣物识别结果：分区 id → 匹配到的单品 id 列表（按相似度降序）。
typedef ZoneItemAssignment = Map<String, List<String>>;

/// 整理衣服：位置动态管理服务（批量移动 / 临时位置 / 洗后归位 / 重新布置）。
///
/// 2026-08-21：以「Flutter 高级工程师 + 本地数据库专家」身份实现。
///
/// 核心语义（与 location_history 表配合）：
/// - **当前位置** = wardrobe_items.zone_id（分区）或 storage_* 文字字段；
/// - **位置历史** = location_history 每条记录（from_zone_id → to_zone_id）；
/// - **去往非常规位置**（临时 / 洗衣篮）：to_zone_id=''，去向写在 note，
///   **from_zone_id 保留原位置**，供「归位」精确恢复；
/// - **归位** = 取最近一条此类记录的 from_zone_id 恢复并写新记录。
///
/// 所有读写走 [DatabaseHelper]（SQLCipher 本地加密库），零网络。
class LocationService {
  LocationService._();

  static final LocationService instance = LocationService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  // ==================== 批量移动 ====================

  /// 批量移动单品到目标分区（或文字位置），并逐件写入位置历史。
  ///
  /// - [items]：被移动的单品（可为筛选结果）；
  /// - [toZoneId]：目标分区 id（空串 = 移出分区，仅更新文字位置）；
  /// - [targetZoneName]：目标分区名 / 文字位置（如「沙发」「洗衣篮」），
  ///   用于更新 wardrobe_items.storage_zone 并写入历史 note；
  /// - [targetFurnitureName]：目标家具名（写入 storage_furniture，可空）；
  /// - [changeType]：move / seasonal / relayout / temporary / wash_return。
  ///
  /// 单事务：单品位置更新 + 历史写入原子完成；任一失败整体回滚。
  Future<BulkMoveResult> moveItems(
    List<WardrobeItem> items, {
    required String toZoneId,
    required String targetZoneName,
    String targetFurnitureName = '',
    required String changeType,
    String note = '',
  }) async {
    if (items.isEmpty) {
      return const BulkMoveResult(moved: 0, empty: true);
    }
    final DateTime now = DateTime.now();
    await _db.runInTransaction((Transaction txn) async {
      for (final WardrobeItem it in items) {
        // 1) 更新单品位置字段（zone_id + 文字字段；不触碰图片）。
        await txn.update(
          'wardrobe_items',
          <String, Object?>{
            'zone_id': toZoneId,
            'storage_furniture': targetFurnitureName.isEmpty
                ? it.storageFurniture
                : targetFurnitureName,
            'storage_zone': targetZoneName.isEmpty
                ? it.storageZone
                : targetZoneName,
            'updated_at': now.toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: <Object?>[it.id],
        );
        // 2) 写入位置历史。
        await txn.insert(
          'location_history',
          LocationHistory.create(
            itemId: it.id,
            fromZoneId: it.zoneId,
            toZoneId: toZoneId,
            changeType: changeType,
            changedAt: now,
            note: note.isEmpty ? targetZoneName : note,
          ).toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    return BulkMoveResult(
      moved: items.length,
      targetZoneName: targetZoneName,
    );
  }

  /// 便捷：按筛选条件全选后批量移动（如「所有冬季衣物」）。
  ///
  /// [filter] 为空表示全部；返回实际移动数（含空筛选结果提示）。
  Future<BulkMoveResult> moveFiltered({
    String? season,
    String? category,
    bool isActive = true,
    String? search,
    required String toZoneId,
    required String targetZoneName,
    String targetFurnitureName = '',
    required String changeType,
    String note = '',
  }) async {
    final List<WardrobeItem> items = await _db.queryWardrobe(
      season: season,
      category: category,
      isActive: isActive,
      search: search,
    );
    return moveItems(
      items,
      toZoneId: toZoneId,
      targetZoneName: targetZoneName,
      targetFurnitureName: targetFurnitureName,
      changeType: changeType,
      note: note,
    );
  }

  // ==================== 临时位置 ====================

  /// 标记单品为临时位置（如「放在沙发」）。
  ///
  /// to_zone_id 置空（非常规位置无分区），去向写入 note，
  /// from_zone_id 保留原位置供 [restoreFromTemporary] 精确恢复。
  Future<void> placeTemporary(
    WardrobeItem item, {
    required String placeName,
    String note = '',
  }) async {
    await moveItems(
      <WardrobeItem>[item],
      toZoneId: '',
      targetZoneName: placeName,
      changeType: LocationChangeType.temporary,
      note: note.isEmpty ? placeName : note,
    );
  }

  /// 批量标记临时位置（用于「把冬天的衣服都收起来」→ 临时收纳箱）。
  Future<BulkMoveResult> placeTemporaryBulk(
    List<WardrobeItem> items, {
    required String placeName,
    String note = '',
  }) {
    return moveItems(
      items,
      toZoneId: '',
      targetZoneName: placeName,
      changeType: LocationChangeType.temporary,
      note: note.isEmpty ? placeName : note,
    );
  }

  /// 归位：把单品恢复到**最近一次非临时/非洗衣篮位置**。
  ///
  /// 规则：取最新一条「去向非常规位置」的记录（change_type 为 temporary 或
  /// wash_return 且 to_zone_id 为空）→ 用其 from_zone_id 恢复；
  /// 无此类记录返回 false（无可恢复位置）。
  Future<bool> restoreFromTemporary(
    WardrobeItem item, {
    String changeType = LocationChangeType.move,
    String note = '归位',
  }) async {
    final List<LocationHistory> history =
        await _db.getLocationHistoryForItem(item.id);
    for (final LocationHistory h in history) {
      final bool isIrregular =
          (h.changeType == LocationChangeType.temporary ||
              h.changeType == LocationChangeType.washReturn) &&
          h.toZoneId.isEmpty;
      if (isIrregular) {
        // 恢复 to_zone_id = 原位置；文字字段回退（zone 为空则清空）。
        final String restoreZoneId = h.fromZoneId;
        await _db.updateItemFields(item.id, <String, Object?>{
          'zone_id': restoreZoneId,
          'storage_furniture': restoreZoneId.isEmpty ? '' : item.storageFurniture,
          'storage_zone': restoreZoneId.isEmpty ? '' : item.storageZone,
        });
        await _db.insertLocationHistory(
          LocationHistory.create(
            itemId: item.id,
            fromZoneId: '',
            toZoneId: restoreZoneId,
            changeType: changeType,
            note: note,
          ),
        );
        return true;
      }
    }
    return false;
  }

  /// 当前处于临时位置的所有单品（最新历史为 temporary 且去向非常规）。
  ///
  /// 返回 (单品, 临时位置名)。用于归位提醒（「外套还在沙发，记得归位」）。
  Future<List<(WardrobeItem, String)>> pendingTemporaryItems() async {
    final List<WardrobeItem> all = await _db.getAllItems();
    final List<(WardrobeItem, String)> result =
        <(WardrobeItem, String)>[];
    for (final WardrobeItem it in all) {
      if (!it.isActive) continue;
      final LocationHistory? latest =
          await _db.getLatestLocationHistory(it.id);
      if (latest == null) continue;
      if (latest.changeType == LocationChangeType.temporary &&
          latest.toZoneId.isEmpty) {
        result.add((it, latest.note.isEmpty ? '临时位置' : latest.note));
      }
    }
    return result;
  }

  // ==================== 洗后归位 ====================

  /// 标记单品放入洗衣篮（待洗衣）。
  ///
  /// 与临时位置同构：to_zone_id=''、note='洗衣篮'、from_zone_id 保留原位置。
  Future<void> addToLaundryBasket(WardrobeItem item) async {
    await moveItems(
      <WardrobeItem>[item],
      toZoneId: '',
      targetZoneName: '洗衣篮',
      changeType: LocationChangeType.washReturn,
      note: '待洗衣',
    );
  }

  /// 列出所有**待洗衣**单品（最新历史 = 洗后归位且 note 为「待洗衣」）。
  ///
  /// 返回值附带原位置描述（storagePath 或分区），供逐件归位提示。
  Future<List<(WardrobeItem, String)>> pendingLaundryItems() async {
    final List<WardrobeItem> all = await _db.getAllItems();
    final List<(WardrobeItem, String)> result =
        <(WardrobeItem, String)>[];
    for (final WardrobeItem it in all) {
      final LocationHistory? latest =
          await _db.getLatestLocationHistory(it.id);
      if (latest == null) continue;
      if (latest.changeType == LocationChangeType.washReturn &&
          latest.note == '待洗衣') {
        result.add((it, it.storagePath.isEmpty ? '原位置' : it.storagePath));
      }
    }
    return result;
  }

  /// 逐件归位：从洗衣篮恢复到原位置（同 [restoreFromTemporary] 语义）。
  Future<bool> returnFromLaundry(WardrobeItem item) {
    return restoreFromTemporary(
      item,
      changeType: LocationChangeType.washReturn,
      note: '洗好归位',
    );
  }

  // ==================== 洗衣晾晒状态流转 ====================

  /// 批量更新衣物的生命周期状态（status + status_changed_at）。
  ///
  /// [fromStatus] 为 null 时不过滤（操作全部在柜单品）；返回受影响行数。
  /// 单事务原子写：status + status_changed_at + updated_at 同步更新，
  /// 不触碰图片 / 位置字段。
  Future<int> batchUpdateStatus({
    String? fromStatus,
    required String toStatus,
    String? category,
    String note = '',
  }) async {
    final DateTime now = DateTime.now();
    final List<WardrobeItem> items = await _db.queryWardrobe(
      category: category,
      isActive: true,
    );
    final List<WardrobeItem> targets = items
        .where((WardrobeItem it) =>
            (fromStatus == null || it.status == fromStatus) &&
            it.status != toStatus)
        .toList();
    if (targets.isEmpty) return 0;
    await _db.runInTransaction((Transaction txn) async {
      for (final WardrobeItem it in targets) {
        await txn.update(
          'wardrobe_items',
          <String, Object?>{
            'status': toStatus,
            'status_changed_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: <Object?>[it.id],
        );
      }
    });
    return targets.length;
  }

  // ==================== 重新布置：分区衣物识别 ====================

  /// 识别衣柜照片中**各分区内的衣物**（颜色直方图匹配，纯本地）。
  ///
  /// [photoBytes] 家具照片；[zones] 检测/微调后的分区（归一化坐标）；
  /// [items] 衣橱单品（用 colorHex 期望色参与匹配）。
  ///
  /// 算法：
  /// 1. 解码照片（缩小到 ≤320px 加速）；
  /// 2. 对每个分区矩形采样像素，构建 8 色桶量化直方图（RGB 各 2bit）；
  /// 3. 每个单品期望色（colorHex）映射到桶 → 计算各分区该桶占比为相似度；
  /// 4. 贪心分配：相似度最高且 ≥ 阈值的分区优先，每分区按分数降序收件。
  ///
  /// 纯函数 + compute 隔离执行；识别失败返回空映射（UI 回退手动拖拽）。
  static Future<ZoneItemAssignment> identifyItemsInZones({
    required Uint8List photoBytes,
    required List<DetectedZoneLike> zones,
    required List<WardrobeItem> items,
    double minSimilarity = 0.05,
  }) {
    // compute 需要可 sendable 入参：转简单结构。
    final List<Map<String, double>> zoneRects = zones
        .map((DetectedZoneLike z) => <String, double>{
              'x1': z.x1,
              'y1': z.y1,
              'x2': z.x2,
              'y2': z.y2,
            })
        .toList();
    final List<String> zoneKeys =
        zones.map((DetectedZoneLike z) => z.key).toList();
    final List<Map<String, dynamic>> itemMeta = items
        .map((WardrobeItem it) => <String, dynamic>{
              'id': it.id,
              'color_hex': it.colorHex,
              'color': it.color,
            })
        .toList();

    return compute<Map<String, Object?>, ZoneItemAssignment>(
      _identifyInIsolate,
      <String, Object?>{
        'bytes': photoBytes,
        'zone_rects': zoneRects,
        'zone_keys': zoneKeys,
        'items': itemMeta,
        'min_similarity': minSimilarity,
      },
    );
  }

  /// isolate 入口：解析入参并调用纯函数。
  static ZoneItemAssignment _identifyInIsolate(Map<String, Object?> args) {
    final Uint8List bytes = args['bytes'] as Uint8List;
    final List<Map<String, double>> rects =
        (args['zone_rects'] as List).cast<Map<String, double>>();
    final List<String> keys = (args['zone_keys'] as List).cast<String>();
    final List<Map<String, dynamic>> items =
        (args['items'] as List).cast<Map<String, dynamic>>();
    final double minSim = (args['min_similarity'] as num).toDouble();

    final List<DetectedZoneLike> zones = <DetectedZoneLike>[
      for (int i = 0; i < keys.length; i++)
        DetectedZoneLike(
          key: keys[i],
          x1: rects[i]['x1']!,
          y1: rects[i]['y1']!,
          x2: rects[i]['x2']!,
          y2: rects[i]['y2']!,
        ),
    ];
    final List<WardrobeItem> itemList = <WardrobeItem>[
      for (final Map<String, dynamic> m in items)
        WardrobeItem(
          id: m['id'] as String,
          name: '',
          category: 'top',
          color: (m['color'] as String?) ?? '',
          colorHex: (m['color_hex'] as String?) ?? '',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
    ];
    return identifyItemsInZonesSync(
      zones: zones,
      items: itemList,
      decoded: _decodeScaled(bytes),
      minSimilarity: minSim,
    );
  }

  /// 同步纯函数（可单测）：从已解码缩放图识别分区内衣物。
  static ZoneItemAssignment identifyItemsInZonesSync({
    required List<DetectedZoneLike> zones,
    required List<WardrobeItem> items,
    required img.Image? decoded,
    double minSimilarity = 0.05,
  }) {
    final ZoneItemAssignment result = <String, List<String>>{};
    if (decoded == null || zones.isEmpty || items.isEmpty) return result;

    final double W = decoded.width.toDouble();
    final double H = decoded.height.toDouble();

    // 1) 每个分区的 8 色桶直方图（归一化占比）。
    final Map<String, List<double>> zoneHist = <String, List<double>>{};
    for (final DetectedZoneLike z in zones) {
      final List<int> buckets = List<int>.filled(8, 0);
      int total = 0;
      final int x1 = (z.x1 * W).floor().clamp(0, decoded.width - 1);
      final int y1 = (z.y1 * H).floor().clamp(0, decoded.height - 1);
      final int x2 = (z.x2 * W).ceil().clamp(1, decoded.width);
      final int y2 = (z.y2 * H).ceil().clamp(1, decoded.height);
      for (int y = y1; y < y2; y += 2) {
        for (int x = x1; x < x2; x += 2) {
          final img.Pixel p = decoded.getPixel(x, y);
          final int r = p.r.toInt();
          final int g = p.g.toInt();
          final int b = p.b.toInt();
          // 8 色桶：RGB 各取 1bit（高 7 位），桶索引 0..7。
          buckets[((r >> 7) << 2) | ((g >> 7) << 1) | (b >> 7)]++;
          total++;
        }
      }
      if (total == 0) continue;
      zoneHist[z.key] = buckets
          .map((int c) => c / total)
          .toList(growable: false);
    }

    // 2) 单品期望色 → 桶索引（RGB 各取 1bit，与直方图一致）。
    final List<(WardrobeItem, int, String)> candidates =
        <(WardrobeItem, int, String)>[];
    for (final WardrobeItem it in items) {
      final (int, int, int)? rgb = _parseHex(it.colorHex);
      if (rgb == null) continue;
      final int bucket =
          ((rgb.$1 >> 7) << 2) | ((rgb.$2 >> 7) << 1) | (rgb.$3 >> 7);
      candidates.add((it, bucket, it.id));
    }
    if (candidates.isEmpty) return result;

    // 3) 贪心分配：对每个单品找相似度最高分区。
    final Set<String> assigned = <String>{};
    for (final (WardrobeItem _, int bucket, String id) in candidates) {
      if (assigned.contains(id)) continue;
      String? bestZone;
      double bestSim = 0;
      for (final MapEntry<String, List<double>> e in zoneHist.entries) {
        final double sim = e.value[bucket];
        if (sim > bestSim) {
          bestSim = sim;
          bestZone = e.key;
        }
      }
      if (bestZone != null && bestSim >= minSimilarity) {
        result.putIfAbsent(bestZone, () => <String>[]).add(id);
        assigned.add(id);
      }
    }
    return result;
  }

  /// 解码并缩放到最长边 ≤320px（加速直方图计算）。
  static img.Image? _decodeScaled(Uint8List bytes) {
    try {
      final img.Image? decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      final int longest =
          decoded.width >= decoded.height ? decoded.width : decoded.height;
      if (longest <= 320) return decoded;
      return decoded.width >= decoded.height
          ? img.copyResize(decoded, width: 320, interpolation: img.Interpolation.linear)
          : img.copyResize(decoded, height: 320, interpolation: img.Interpolation.linear);
    } catch (_) {
      return null;
    }
  }

  /// 解析 '#RRGGBB' → (r,g,b)；非法返回 null。
  static (int, int, int)? _parseHex(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    if (cleaned.length != 6) return null;
    final int? v = int.tryParse(cleaned, radix: 16);
    if (v == null) return null;
    return ((v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF);
  }
}

/// 轻量分区描述（跨 isolate 可发送；与 [DetectedZone] 字段对齐）。
class DetectedZoneLike {
  final String key;
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  const DetectedZoneLike({
    required this.key,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });
}
