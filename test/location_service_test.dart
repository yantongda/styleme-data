import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/models/location_history.dart';
import 'package:styleme/models/storage_furniture.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/location_service.dart';

/// Windows 宿主：系统 winsqlite3.dll（顶层函数，可跨 isolate）。
void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

/// 整理衣服（位置动态管理）单元测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DatabaseHelper helper;

  setUpAll(() async {
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    sqfliteFfiInit();
    DatabaseHelper.factoryOverride =
        createDatabaseFactoryFfi(ffiInit: _ffiInit);
    DatabaseHelper.passwordProvider =
        () async => 'unit_test_password_1234567890ABCDEF';
    final Directory tempDir =
        await Directory.systemTemp.createTemp('styleme_loc_');
    DatabaseHelper.pathProvider =
        () async => p.join(tempDir.path, kDatabaseName);
    helper = DatabaseHelper.instance;
  });

  setUp(() async {
    await helper.close();
    final String path = await DatabaseHelper.resolvedPath;
    final File dbFile = File(path);
    if (await dbFile.exists()) {
      await dbFile.delete();
    }
  });

  /// 创建测试家具 + 分区。
  Future<(StorageFurniture, StorageZone, StorageZone)> seedFurniture() async {
    final StorageFurniture furn = StorageFurniture.create(
      name: '主卧衣柜',
      photoPath: '',
    );
    await helper.insertFurniture(furn);
    final StorageZone a = StorageZone.create(
      furnitureId: furn.id,
      zoneName: 'A区',
      x1: 0,
      y1: 0,
      x2: 1,
      y2: 0.5,
      sortOrder: 0,
    );
    final StorageZone b = StorageZone.create(
      furnitureId: furn.id,
      zoneName: 'B区',
      x1: 0,
      y1: 0.5,
      x2: 1,
      y2: 1,
      sortOrder: 1,
    );
    await helper.insertZone(a);
    await helper.insertZone(b);
    return (furn, a, b);
  }

  /// 创建测试单品（可指定分区）。
  Future<WardrobeItem> seedItem({
    String name = '蓝色衬衫',
    String category = 'top',
    String season = '',
    String color = '蓝色',
    String colorHex = '#1E88E5',
    String zoneId = '',
  }) async {
    final WardrobeItem item = WardrobeItem.create(
      name: name,
      category: category,
      season: season,
      color: color,
      colorHex: colorHex,
      zoneId: zoneId,
    );
    await helper.insertItem(item);
    return item;
  }

  group('location_history DAO', () {
    test('插入与按单品查询（时间倒序）', () async {
      final WardrobeItem item = await seedItem();
      await helper.insertLocationHistory(
        LocationHistory.create(
          itemId: item.id,
          fromZoneId: '',
          toZoneId: 'z1',
          changeType: LocationChangeType.move,
          changedAt: DateTime(2026, 1, 10),
        ),
      );
      await helper.insertLocationHistory(
        LocationHistory.create(
          itemId: item.id,
          fromZoneId: 'z1',
          toZoneId: 'z2',
          changeType: LocationChangeType.seasonal,
          changedAt: DateTime(2026, 1, 20),
          note: '换季收纳',
        ),
      );
      final List<LocationHistory> history =
          await helper.getLocationHistoryForItem(item.id);
      expect(history.length, 2);
      expect(history.first.changeType, LocationChangeType.seasonal);
      expect(history.first.note, '换季收纳');
      expect(history.last.toZoneId, 'z1');

      final LocationHistory? latest =
          await helper.getLatestLocationHistory(item.id);
      expect(latest, isNotNull);
      expect(latest!.toZoneId, 'z2');
    });

    test('删除单品时级联清理历史', () async {
      final WardrobeItem item = await seedItem();
      await helper.insertLocationHistory(
        LocationHistory.create(
          itemId: item.id,
          fromZoneId: '',
          toZoneId: 'z1',
          changeType: LocationChangeType.move,
        ),
      );
      await helper.deleteLocationHistoryForItem(item.id);
      expect(await helper.getLocationHistoryForItem(item.id), isEmpty);
    });
  });

  group('批量移动', () {
    test('批量移动到分区：更新位置 + 写历史', () async {
      final (StorageFurniture furn, StorageZone a, StorageZone b) =
          await seedFurniture();
      final WardrobeItem i1 = await seedItem(name: '白色T恤', zoneId: a.id);
      final WardrobeItem i2 = await seedItem(name: '灰色卫衣', zoneId: a.id);

      final BulkMoveResult r = await LocationService.instance.moveItems(
        <WardrobeItem>[i1, i2],
        toZoneId: b.id,
        targetZoneName: b.zoneName,
        targetFurnitureName: furn.name,
        changeType: LocationChangeType.move,
        note: '批量移动',
      );
      expect(r.moved, 2);
      expect(r.empty, isFalse);

      final WardrobeItem? updated1 = await helper.getItem(i1.id);
      expect(updated1!.zoneId, b.id);
      expect(updated1.storageZone, 'B区');
      expect(updated1.storageFurniture, furn.name);
      expect(updated1.imagePath, i1.imagePath); // 图片字段不被触碰

      final List<LocationHistory> h1 =
          await helper.getLocationHistoryForItem(i1.id);
      expect(h1.length, 1);
      expect(h1.first.fromZoneId, a.id);
      expect(h1.first.toZoneId, b.id);
      expect(h1.first.changeType, LocationChangeType.move);
    });

    test('按季节筛选批量移动（换季收纳）', () async {
      final (_, StorageZone a, StorageZone b) = await seedFurniture();
      final WardrobeItem winter1 = await seedItem(
        name: '羽绒服',
        category: 'outer',
        season: 'winter',
        zoneId: a.id,
      );
      await seedItem(name: 'T恤', category: 'top', season: 'summer', zoneId: a.id);

      final BulkMoveResult r = await LocationService.instance.moveFiltered(
        season: 'winter',
        toZoneId: b.id,
        targetZoneName: b.zoneName,
        changeType: LocationChangeType.seasonal,
        note: '换季收纳',
      );
      expect(r.moved, 1);

      final WardrobeItem? updated = await helper.getItem(winter1.id);
      expect(updated!.zoneId, b.id);
      // 历史为 seasonal。
      final List<LocationHistory> h =
          await helper.getLocationHistoryForItem(winter1.id);
      expect(h.first.changeType, LocationChangeType.seasonal);
    });

    test('空筛选批量移动：返回 empty 提示', () async {
      await seedFurniture();
      final BulkMoveResult r = await LocationService.instance.moveFiltered(
        season: 'winter',
        toZoneId: 'z',
        targetZoneName: 'B区',
        changeType: LocationChangeType.seasonal,
      );
      expect(r.moved, 0);
      expect(r.empty, isTrue);
    });
  });

  group('临时位置与归位', () {
    test('标记临时位置 → 归位恢复原分区', () async {
      final (StorageFurniture furn, StorageZone a, _) = await seedFurniture();
      final WardrobeItem item = await seedItem(name: '黑色夹克', zoneId: a.id);

      // 放沙发。
      await LocationService.instance
          .placeTemporary(item, placeName: '沙发');
      final WardrobeItem? placed = await helper.getItem(item.id);
      expect(placed!.zoneId, '');
      expect(placed.storageZone, '沙发');

      // 历史：temporary 记录 from = A区。
      final List<LocationHistory> h =
          await helper.getLocationHistoryForItem(item.id);
      expect(h.first.changeType, LocationChangeType.temporary);
      expect(h.first.fromZoneId, a.id);
      expect(h.first.toZoneId, '');

      // 待归位提醒。
      final List<(WardrobeItem, String)> pending =
          await LocationService.instance.pendingTemporaryItems();
      expect(pending.length, 1);
      expect(pending.first.$2, '沙发');

      // 归位。
      final bool ok =
          await LocationService.instance.restoreFromTemporary(item);
      expect(ok, isTrue);
      final WardrobeItem? restored = await helper.getItem(item.id);
      expect(restored!.zoneId, a.id);
      // 待归位清空。
      expect(await LocationService.instance.pendingTemporaryItems(), isEmpty);
      // 写了一条归位历史。
      final List<LocationHistory> h2 =
          await helper.getLocationHistoryForItem(item.id);
      expect(h2.first.changeType, LocationChangeType.move);
      expect(h2.first.note, '归位');
    });

    test('无可恢复位置时归位返回 false', () async {
      final WardrobeItem item = await seedItem(); // 无任何历史
      final bool ok =
          await LocationService.instance.restoreFromTemporary(item);
      expect(ok, isFalse);
    });
  });

  group('洗后归位', () {
    test('洗衣篮 → 待洗衣列表 → 逐件归位', () async {
      final (_, StorageZone a, _) = await seedFurniture();
      final WardrobeItem shirt =
          await seedItem(name: '白色衬衫', zoneId: a.id);
      final WardrobeItem pants =
          await seedItem(name: '灰色长裤', category: 'bottom', zoneId: a.id);

      await LocationService.instance.addToLaundryBasket(shirt);
      await LocationService.instance.addToLaundryBasket(pants);

      final List<(WardrobeItem, String)> pending =
          await LocationService.instance.pendingLaundryItems();
      expect(pending.length, 2);

      // 逐件归位。
      expect(await LocationService.instance.returnFromLaundry(shirt), isTrue);
      final List<(WardrobeItem, String)> remaining =
          await LocationService.instance.pendingLaundryItems();
      expect(remaining.length, 1);
      expect(remaining.first.$1.id, pants.id);

      final WardrobeItem? restored = await helper.getItem(shirt.id);
      expect(restored!.zoneId, a.id);
    });

    test('洗好（无待洗衣）提示为空', () async {
      expect(await LocationService.instance.pendingLaundryItems(), isEmpty);
    });
  });

  group('重新布置：分区衣物识别', () {
    test('颜色直方图：红/蓝衣物分别匹配对应分区', () {
      // 构造 200x200 图：上半红色（分区1）、下半蓝色（分区2）。
      // 像素色与单品 colorHex 完全一致，保证桶索引对齐。
      final img.Image im = img.Image(width: 200, height: 200, numChannels: 3);
      img.fill(im, color: img.ColorRgb8(240, 240, 240));
      img.fillRect(
        im,
        x1: 0,
        y1: 0,
        x2: 200,
        y2: 100,
        color: img.ColorRgb8(229, 57, 53), // #E53935 红
      );
      img.fillRect(
        im,
        x1: 0,
        y1: 100,
        x2: 200,
        y2: 200,
        color: img.ColorRgb8(30, 136, 229), // #1E88E5 蓝
      );

      final WardrobeItem red = WardrobeItem.create(
        name: '红T恤',
        category: 'top',
        color: '红色',
        colorHex: '#E53935',
      );
      final WardrobeItem blue = WardrobeItem.create(
        name: '蓝衬衫',
        category: 'top',
        color: '蓝色',
        colorHex: '#1E88E5',
      );

      final ZoneItemAssignment result =
          LocationService.identifyItemsInZonesSync(
        zones: const <DetectedZoneLike>[
          DetectedZoneLike(key: 'z1', x1: 0, y1: 0, x2: 1, y2: 0.5),
          DetectedZoneLike(key: 'z2', x1: 0, y1: 0.5, x2: 1, y2: 1),
        ],
        items: <WardrobeItem>[red, blue],
        decoded: im,
        minSimilarity: 0.05,
      );

      expect(result['z1'], contains(red.id));
      expect(result['z2'], contains(blue.id));
    });

    test('期望色与分区主色差异大：不强制分配（避免误配）', () {
      // 全红色分区 vs 蓝色单品 → 蓝色桶占比 0，不分配。
      final img.Image im = img.Image(width: 100, height: 100, numChannels: 3);
      img.fill(im, color: img.ColorRgb8(229, 57, 53)); // 纯红

      final WardrobeItem blue = WardrobeItem.create(
        name: '蓝衬衫',
        category: 'top',
        color: '蓝色',
        colorHex: '#1E88E5',
      );
      final ZoneItemAssignment result =
          LocationService.identifyItemsInZonesSync(
        zones: const <DetectedZoneLike>[
          DetectedZoneLike(key: 'z1', x1: 0, y1: 0, x2: 1, y2: 1),
        ],
        items: <WardrobeItem>[blue],
        decoded: im,
        minSimilarity: 0.05,
      );
      expect(result['z1'], isNot(contains(blue.id)));
    });

    test('非法图片字节：识别返回空映射（不崩溃）', () {
      final ZoneItemAssignment result =
          LocationService.identifyItemsInZonesSync(
        zones: const <DetectedZoneLike>[
          DetectedZoneLike(key: 'z1', x1: 0, y1: 0, x2: 1, y2: 1),
        ],
        items: <WardrobeItem>[
          WardrobeItem.create(name: 'x', category: 'top', colorHex: '#000000'),
        ],
        decoded: null,
      );
      expect(result, isEmpty);
    });
  });
}
