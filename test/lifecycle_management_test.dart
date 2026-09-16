import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/core/phash.dart';
import 'package:styleme/logic/maintenance_handler.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/temporary_location.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/recommendation_engine.dart';
import 'package:styleme/services/temporary_location_service.dart';

/// 衣橱生命周期管理单元测试。
///
/// 覆盖：
/// 1. phash 图像去重（感知哈希 / 相似度 / 阈值判定）；
/// 2. DB v6→v7 迁移（status / last_worn_date / image_hash 三列增量补齐 +
///    temporary_location 表新建，数据不丢）；
/// 3. status 字段入库与更新；
/// 4. temporary_location 表类型化 CRUD（写入 / 查询未归位 / 按单品查询 / 标记归位）；
/// 5. MaintenanceHandler 新场景：donate / moveLike（与Z同位置）/ 复刻改色；
/// 6. 推荐引擎仅推 clean 且在柜单品。
///
/// 全部本地、零网络；数据库经 ffi 真实 sqlite 引擎驱动，无需设备。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ============================================================
  // 数据库基础设施（ffi 真实引擎 + 固定密码 + 临时目录）
  // ============================================================
  setUpAll(() async {
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    sqfliteFfiInit();
    DatabaseHelper.factoryOverride = createDatabaseFactoryFfi(
      ffiInit: () {
        if (Platform.isWindows) {
          open.overrideFor(
            OperatingSystem.windows,
            () => DynamicLibrary.open('winsqlite3.dll'),
          );
        }
      },
    );
    DatabaseHelper.passwordProvider =
        () async => 'unit_test_password_1234567890ABCDEF';
    final Directory tempDir =
        await Directory.systemTemp.createTemp('styleme_lifecycle_');
    DatabaseHelper.pathProvider =
        () async => p.join(tempDir.path, kDatabaseName);
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final String path = await DatabaseHelper.resolvedPath;
    final File dbFile = File(path);
    if (await dbFile.exists()) await dbFile.delete();
  });

  // ============================================================
  // 1. phash 图像去重
  // ============================================================
  group('PerceptualHash 图像去重', () {
    Uint8List makePng(int r, int g, int b) {
      final img.Image image = img.Image(width: 32, height: 32);
      for (int y = 0; y < 32; y++) {
        for (int x = 0; x < 32; x++) {
          image.setPixel(x, y, img.ColorRgb8(r, g, b));
        }
      }
      final Uint8List encoded = img.encodePng(image);
      return encoded;
    }

    test('相同图片 → 相似度 1.0，疑似同一件', () {
      final Uint8List a = makePng(255, 255, 255);
      final Uint8List b = makePng(255, 255, 255);
      final String ha = PerceptualHash.compute(a);
      final String hb = PerceptualHash.compute(b);
      expect(ha, isNotEmpty);
      expect(ha.length, 64);
      expect(PerceptualHash.similarity(ha, hb), 1.0);
      expect(PerceptualHash.isSameItem(ha, hb), isTrue);
    });

    test('黑白对比图 → 相似度 0，不判重', () {
      final String white = PerceptualHash.compute(makePng(255, 255, 255));
      final String black = PerceptualHash.compute(makePng(0, 0, 0));
      expect(PerceptualHash.similarity(white, black), 0.0);
      expect(PerceptualHash.isSameItem(white, black), isFalse);
    });

    test('空输入 → 空哈希，相似度 0', () {
      expect(PerceptualHash.compute(Uint8List(0)), isEmpty);
      expect(PerceptualHash.similarity('', '1111'), 0.0);
      expect(PerceptualHash.isSameItem('', '1111'), isFalse);
    });

    test('汉明距离与相似度数学正确', () {
      // 1 位不同 → 距离 1 → 相似度 1 - 1/4 = 0.75。
      expect(PerceptualHash.hamming('1111', '1110'), 1);
      expect(PerceptualHash.similarity('1111', '1110'), 0.75);
    });
  });

  // ============================================================
  // 2. v6→v7 迁移
  // ============================================================
  test('v6→v7 增量迁移：status/last_worn_date/image_hash 列 + temporary_location 表',
      () async {
    final String path = await DatabaseHelper.resolvedPath;
    final DatabaseFactory factory = DatabaseHelper.activeFactory;

    // 以「真实 v6 库」打开：wardrobe_items 含 zone_id 但无 status 三列，
    // 已建 location_history（v6 末态），未建 temporary_location（v7 新表）。
    final Database v6 = await factory.openDatabase(
      path,
      options: cipher.SqlCipherOpenDatabaseOptions(
        password: 'unit_test_password_1234567890ABCDEF',
        version: 6,
        onCreate: (Database db, int v) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS wardrobe_items (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              category TEXT NOT NULL,
              subcategory TEXT NOT NULL DEFAULT '',
              color TEXT NOT NULL DEFAULT '',
              color_hex TEXT NOT NULL DEFAULT '',
              material TEXT NOT NULL DEFAULT '',
              fit TEXT NOT NULL DEFAULT '',
              pattern TEXT NOT NULL DEFAULT '',
              season TEXT NOT NULL DEFAULT '',
              image_path TEXT NOT NULL DEFAULT '',
              thumb_path TEXT NOT NULL DEFAULT '',
              storage_room TEXT NOT NULL DEFAULT '',
              storage_furniture TEXT NOT NULL DEFAULT '',
              storage_zone TEXT NOT NULL DEFAULT '',
              storage_layer TEXT NOT NULL DEFAULT '',
              wear_count INTEGER NOT NULL DEFAULT 0,
              wash_count INTEGER NOT NULL DEFAULT 0,
              is_active INTEGER NOT NULL DEFAULT 1,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              zone_id TEXT NOT NULL DEFAULT ''
            )
          ''');
          await db.insert(
            'wardrobe_items',
            <String, Object?>{
              'id': 'v6shirt',
              'name': 'v6库里的衬衫',
              'category': 'top',
              'created_at': '2026-02-01T00:00:00.000',
              'updated_at': '2026-02-01T00:00:00.000',
              'zone_id': 'zone_old',
            },
          );
          // v6 末态已含 location_history 表。
          await db.execute('''
            CREATE TABLE IF NOT EXISTS location_history (
              id TEXT PRIMARY KEY,
              item_id TEXT NOT NULL,
              from_zone_id TEXT NOT NULL DEFAULT '',
              to_zone_id TEXT NOT NULL DEFAULT '',
              change_type TEXT NOT NULL DEFAULT '',
              note TEXT NOT NULL DEFAULT '',
              created_at TEXT NOT NULL
            )
          ''');
        },
      ),
    );
    await v6.close();

    // 以当前版本（v7）重开 → onUpgrade(6->7) 增量补列 + 建新表。
    final Database db = await DatabaseHelper.instance.database;

    // 旧数据不丢。
    final List<Map<String, Object?>> rows = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['v6shirt'],
    );
    expect(rows.length, 1);
    expect(rows.first['name'], 'v6库里的衬衫');

    // 三列补齐。
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    final Set<String> colNames =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    expect(colNames, containsAll(<String>[
      'status',
      'last_worn_date',
      'image_hash',
    ]));
    // 旧行补列后默认值正确（status 默认 clean）。
    expect(rows.first['status'], kStatusClean);

    // temporary_location 新表存在。
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='temporary_location'",
    );
    expect(tables.length, 1);
  });

  // ============================================================
  // 3. status 字段入库与更新
  // ============================================================
  group('status 字段入库', () {
    test('新建单品默认 status=clean，可更新为 worn_today', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final WardrobeItem shirt = WardrobeItem.create(
        name: '灰衬衫',
        category: 'top',
        color: '灰色',
        colorHex: '#9E9E9E',
      );
      await h.insertItem(shirt);

      final WardrobeItem? fetched = await h.getItem(shirt.id);
      expect(fetched, isNotNull);
      expect(fetched!.status, kStatusClean);

      final String today = DateTime.now().toIso8601String().substring(0, 10);
      await h.updateItemFields(shirt.id, <String, Object?>{
        'status': kStatusWornToday,
        'last_worn_date': today,
      });
      final WardrobeItem? updated = await h.getItem(shirt.id);
      expect(updated!.status, kStatusWornToday);
      expect(updated.lastWornDate, today);
    });
  });

  // ============================================================
  // 4. temporary_location 表类型化 CRUD
  // ============================================================
  group('temporary_location CRUD', () {
    test('写入 → 查询未归位 → 按单品查询 → 标记归位后不再出现', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final WardrobeItem item = WardrobeItem.create(
        name: '蓝外套',
        category: 'outer',
        color: '蓝色',
        colorHex: '#1E88E5',
        zoneId: 'zone_a',
      );
      await h.insertItem(item);

      final TemporaryLocation rec = TemporaryLocation.create(
        itemId: item.id,
        tempLocationName: '沙发',
        fromZoneId: item.zoneId,
        remindAt: TemporaryLocationService.defaultRemindAt().toIso8601String(),
      );
      await h.insertTemporaryLocation(rec);

      // 全局未归位列表含该记录。
      final List<TemporaryLocation> active =
          await h.getActiveTemporaryLocations();
      expect(active, isNotEmpty);
      expect(active.any((TemporaryLocation r) => r.id == rec.id), isTrue);

      // 按单品查询命中。
      final TemporaryLocation? byItem =
          await h.getActiveTemporaryLocationForItem(item.id);
      expect(byItem, isNotNull);
      expect(byItem!.tempLocationName, '沙发');
      expect(byItem.isReturned, isFalse);

      // 标记归位。
      await h.markTemporaryLocationReturned(rec.id);
      final TemporaryLocation? after =
          await h.getActiveTemporaryLocationForItem(item.id);
      expect(after, isNull);
      final List<TemporaryLocation> stillActive =
          await h.getActiveTemporaryLocations();
      expect(stillActive.any((TemporaryLocation r) => r.id == rec.id), isFalse);
    });
  });

  // ============================================================
  // 5. MaintenanceHandler 新场景
  // ============================================================
  group('MaintenanceHandler 新场景', () {
    late DatabaseHelper db;
    late WardrobeItem shirt;
    late WardrobeItem jeans;

    setUp(() async {
      db = DatabaseHelper.instance;
      shirt = WardrobeItem.create(
        name: '蓝色衬衫',
        category: 'top',
        subcategory: 'shirt',
        color: '蓝色',
        colorHex: '#1E88E5',
        imagePath: '/data/wardrobe_images/shirt.png',
        thumbPath: '/data/wardrobe_thumbs/shirt.png',
        storageRoom: '主卧',
        storageFurniture: '衣柜',
        storageZone: '挂区',
        storageLayer: '第1层',
        zoneId: 'zone_shirt',
      );
      jeans = WardrobeItem.create(
        name: '黑色牛仔裤',
        category: 'bottom',
        subcategory: 'jeans',
        color: '黑色',
        colorHex: '#000000',
        imagePath: '/data/wardrobe_images/jeans.png',
        thumbPath: '/data/wardrobe_thumbs/jeans.png',
        storageRoom: '次卧',
        storageFurniture: '斗柜',
        storageZone: '抽屉',
        storageLayer: '第3层',
        zoneId: 'zone_jeans',
      );
      await db.insertItem(shirt);
      await db.insertItem(jeans);
    });

    test('捐掉 → status=donated 且 is_active=0，图片不变', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '捐掉蓝色衬衫',
        db: db,
        speak: (_) async {},
      );
      expect(msg, anyOf(contains('捐赠'), contains('捐')));

      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      expect(updated!.status, kStatusDonated);
      expect(updated.isActive, isFalse);
      expect(updated.imagePath, shirt.imagePath);
    });

    test('穿了 → status=worn_today 且 last_worn_date 已记录', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '蓝色衬衫穿过了',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('穿'));

      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      expect(updated!.status, kStatusWornToday);
      expect(updated.lastWornDate, isNotEmpty);
      expect(updated.wearCount, 1);
    });

    test('把X放到和Z一起 → X 复制 Z 的存放位置', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '把蓝色衬衫放到和黑色牛仔裤一起',
        db: db,
        speak: (_) async {},
      );
      expect(msg, anyOf(contains('一样的位置'), contains('位置')));

      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      // X 的位置应等于 Z（牛仔裤）的位置。
      expect(updated!.storageRoom, jeans.storageRoom);
      expect(updated.storageFurniture, jeans.storageFurniture);
      expect(updated.storageZone, jeans.storageZone);
      expect(updated.storageLayer, jeans.storageLayer);
      expect(updated.zoneId, jeans.zoneId);
      // 图片不变。
      expect(updated.imagePath, shirt.imagePath);
    });

    test('复刻并改色 → 新增一件、颜色更新、图片复用、不重拍', () async {
      final before = await db.getAllItems();
      expect(before.length, 2);

      final msg = await MaintenanceHandler.handleMaintenance(
        '复刻蓝色衬衫改成红色',
        db: db,
        speak: (_) async {},
      );
      expect(msg, allOf(contains('复制'), contains('红色')));

      final List<WardrobeItem> after = await db.getAllItems();
      expect(after.length, 3);

      final WardrobeItem? copy = after
          .where((WardrobeItem it) => it.id != shirt.id && it.id != jeans.id)
          .firstOrNull;
      expect(copy, isNotNull);
      expect(copy!.color, '红色');
      expect(copy.name, '红色衬衫');
      // 图片复用，绝不重拍。
      expect(copy.imagePath, shirt.imagePath);
      expect(copy.thumbPath, shirt.thumbPath);
    });
  });

  // ============================================================
  // 6. 推荐引擎仅推 clean 且在柜
  // ============================================================
  group('推荐引擎仅推 clean', () {
    WardrobeItem make(String id, String category, String subcategory,
        {String status = kStatusClean, bool isActive = true}) {
      return WardrobeItem.create(
        name: id,
        category: category,
        subcategory: subcategory,
        color: '黑',
      ).copyWith(status: status, isActive: isActive);
    }

    test('worn_today / dirty / donated 单品均不进入推荐', () async {
      final WardrobeItem cleanTop = make('ct', 'top', 'tshirt');
      final WardrobeItem cleanBottom = make('cb', 'bottom', 'trousers');
      final WardrobeItem cleanShoes = make('cs', 'shoes', 'sneakers');
      final WardrobeItem wornTop =
          make('wt', 'top', 'shirt', status: kStatusWornToday);
      final WardrobeItem dirtyTop =
          make('dt', 'top', 'shirt', status: kStatusDirty);
      final WardrobeItem donatedTop = make('nt', 'top', 'shirt',
          status: kStatusDonated, isActive: false);

      final List<WardrobeItem> wardrobe = <WardrobeItem>[
        cleanTop,
        cleanBottom,
        cleanShoes,
        wornTop,
        dirtyTop,
        donatedTop,
      ];

      final List<Outfit> outfits = await RecommendationEngine.instance.recommend(
        RecommendationRequest(
          profile: UserProfile.initial(),
          weather: '晴 25°C',
          occasion: '日常',
          wardrobe: wardrobe,
        ),
      );

      expect(outfits, isNotEmpty);
      final Set<String> excluded = <String>{
        wornTop.id,
        dirtyTop.id,
        donatedTop.id,
      };
      for (final Outfit outfit in outfits) {
        for (final OutfitItem e in outfit.items) {
          expect(excluded.contains(e.itemId), isFalse,
              reason: '非 clean / 非在柜单品不应被推荐');
        }
      }
      // 至少有一件 clean 单品被推荐。
      final Set<String> recommendedIds = <String>{
        for (final Outfit o in outfits)
          for (final OutfitItem e in o.items) e.itemId,
      };
      expect(recommendedIds, contains(cleanTop.id));
    });
  });
}
