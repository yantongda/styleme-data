import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/models/laundry_batch.dart';
import 'package:styleme/models/location_history.dart';
import 'package:styleme/models/storage_furniture.dart';
import 'package:styleme/models/temporary_location.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/garment_keypoints.dart';
import 'package:styleme/services/temporary_location_service.dart';

/// Windows 宿主无独立 sqlite3.dll，改用系统自带的 winsqlite3.dll。
/// 该函数需为顶层/静态函数，才能被 sqflite_common_ffi 传入后台 isolate 执行。
void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

/// 数据库 CRUD 单元测试。
///
/// 测试不依赖 Android Keystore / iOS Keychain：通过覆盖 [DatabaseHelper.passwordProvider]
/// 注入固定测试密码，并覆盖 [DatabaseHelper.pathProvider] 使用临时目录，保证用例独立可重复。
/// 宿主环境通过注入 sqflite_common_ffi 的 [databaseFactoryFfi]（真实 sqlite 引擎）
/// 运行，无需 Android 设备；加密链路在真机上验证。
/// 每个用例前删除已有数据库文件，避免相互污染。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // Windows 下优先加载系统 winsqlite3.dll（主 isolate 也要覆盖，供 ffiInit 探活）。
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    // 宿主环境：ffi 真实 sqlite 引擎，避免 MethodChannel 无原生实现。
    // ffiInit 会传入后台 isolate，保证子 isolate 同样使用 winsqlite3.dll。
    sqfliteFfiInit();
    DatabaseHelper.factoryOverride =
        createDatabaseFactoryFfi(ffiInit: _ffiInit);
    // 注入固定密码，绕过系统安全存储。
    DatabaseHelper.passwordProvider =
        () async => 'unit_test_password_1234567890ABCDEF';
    // 固定临时目录（仅创建一次）：避免每次调用生成新路径导致用例间错位，
    // 尤其是「旧库升级」用例需保证 v3 与 v4 打开的是同一文件。
    final Directory tempDir =
        await Directory.systemTemp.createTemp('styleme_test_');
    final String dbPath = p.join(tempDir.path, kDatabaseName);
    DatabaseHelper.pathProvider = () async => dbPath;
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final String path = await DatabaseHelper.resolvedPath;
    final File dbFile = File(path);
    if (await dbFile.exists()) {
      await dbFile.delete();
    }
  });

  test('数据库初始化并创建全部 12 张表', () async {
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master "
      "WHERE type='table' AND name NOT LIKE 'sqlite_%' "
      "AND name NOT LIKE 'android_%'",
    );
    final Set<String> names =
        tables.map((Map<String, Object?> m) => m['name'] as String).toSet();

    expect(
      names,
      containsAll(<String>[
        'user_profile',
        'wardrobe_items',
        'recommendation_history',
        'user_preferences',
        'trend_cache',
        'care_knowledge',
        'beauty_products',
        'makeup_rules',
        'chat_sessions',
        'storage_furniture',
        'storage_zone',
        'location_history',
        'model_versions',
        'ecommerce_settings',
        'ecommerce_products',
        'ecommerce_events',
        'temporary_location',
        'local_preferences',
      ]),
    );
  });

  test('家具与分区 CRUD + replaceZones + 级联删除', () async {
    final DatabaseHelper h = DatabaseHelper.instance;

    // 新增家具。
    final StorageFurniture furn = StorageFurniture.create(
      name: '主卧衣柜',
      type: FurnitureType.wardrobe,
      photoPath: '/sandbox/storage_photos/a.jpg',
    );
    await h.insertFurniture(furn);
    final List<StorageFurniture> all = await h.getAllFurniture();
    expect(all.length, 1);
    expect(all.first.name, '主卧衣柜');

    // 分区写入。
    final StorageZone z1 = StorageZone.create(
      furnitureId: furn.id,
      zoneName: 'A区',
      zoneType: ZoneType.rail,
      x1: 0.0,
      y1: 0.0,
      x2: 1.0,
      y2: 0.4,
      sortOrder: 0,
    );
    final StorageZone z2 = StorageZone.create(
      furnitureId: furn.id,
      zoneName: 'B区',
      zoneType: ZoneType.shelf,
      x1: 0.0,
      y1: 0.4,
      x2: 1.0,
      y2: 1.0,
      sortOrder: 1,
    );
    await h.insertZone(z1);
    await h.insertZone(z2);
    List<StorageZone> zones = await h.getZonesForFurniture(furn.id);
    expect(zones.length, 2);
    expect(zones.map((StorageZone z) => z.zoneName).toList(), <String>['A区', 'B区']);

    // 整体替换（先删后插）。
    final StorageZone z3 = StorageZone.create(
      furnitureId: furn.id,
      zoneName: '挂区',
      zoneType: ZoneType.rail,
      x1: 0.0,
      y1: 0.1,
      x2: 1.0,
      y2: 0.7,
      sortOrder: 0,
    );
    await h.replaceZones(furn.id, <StorageZone>[z3]);
    zones = await h.getZonesForFurniture(furn.id);
    expect(zones.length, 1);
    expect(zones.first.zoneName, '挂区');

    // 更新家具。
    await h.updateFurniture(furn.copyWith(name: '主卧大衣柜'));
    final StorageFurniture? updated = await h.getFurniture(furn.id);
    expect(updated!.name, '主卧大衣柜');

    // 删除家具 → 分区级联删除。
    await h.deleteFurniture(furn.id);
    expect(await h.getFurniture(furn.id), isNull);
    expect(await h.getZonesForFurniture(furn.id), isEmpty);
  });

  test('wardrobe_items 含 zone_id 列（v5 schema）', () async {
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    final bool hasZoneId =
        cols.any((Map<String, Object?> c) => c['name'] == 'zone_id');
    expect(hasZoneId, isTrue, reason: 'v5 应包含 zone_id 列');
  });

  test('通用 CRUD：insert / getById / getAll / queryByFilter / update / delete',
      () async {
    // insert
    await DatabaseHelper.instance.insert('trend_cache', <String, Object?>{
      'id': 't1',
      'source': 'cdn',
      'category': 'color',
      'content_json': '{}',
      'fetched_at': '2026-01-01T00:00:00.000',
      'expires_at': null,
    });

    // getById
    final Map<String, Object?>? one =
        await DatabaseHelper.instance.getById('trend_cache', 'id', 't1');
    expect(one, isNotNull);
    expect(one!['source'], 'cdn');

    // getAll
    expect((await DatabaseHelper.instance.getAll('trend_cache')).length, 1);

    // queryByFilter（参数化条件）
    final List<Map<String, Object?>> filtered =
        await DatabaseHelper.instance.queryByFilter(
      'trend_cache',
      where: 'category = ?',
      whereArgs: <Object?>['color'],
    );
    expect(filtered.length, 1);

    // update
    await DatabaseHelper.instance.update(
      'trend_cache',
      <String, Object?>{...one, 'category': 'style'},
      'id',
      't1',
    );
    final Map<String, Object?>? updated =
        await DatabaseHelper.instance.getById('trend_cache', 'id', 't1');
    expect(updated!['category'], 'style');

    // delete（参数化条件）
    await DatabaseHelper.instance.delete(
      'trend_cache',
      where: 'id = ?',
      whereArgs: <Object?>['t1'],
    );
    expect((await DatabaseHelper.instance.getAll('trend_cache')).length, 0);
  });

  test('queryByFilter 防注入：条件仅按参数匹配，不影响其他行', () async {
    await DatabaseHelper.instance.batchInsert('care_knowledge', <Map<String, Object?>>[
      {
        'id': 'c1',
        'title': '棉质洗涤',
        'category': 'wash',
        'content': 'x',
        'tags': '[]',
        'updated_at': '2026-01-01T00:00:00.000',
      },
      {
        'id': 'c2',
        'title': '羊毛收纳',
        'category': 'store',
        'content': 'y',
        'tags': '[]',
        'updated_at': '2026-01-01T00:00:00.000',
      },
    ]);

    // 即便传入看似恶意的字符串，参数化也只按字面匹配，不会执行注入。
    final List<Map<String, Object?>> result =
        await DatabaseHelper.instance.queryByFilter(
      'care_knowledge',
      where: 'category = ?',
      whereArgs: <Object?>["wash' OR '1'='1"],
    );
    expect(result.length, 0); // 无 category 等于该字面串的行

    final List<Map<String, Object?>> normal =
        await DatabaseHelper.instance.queryByFilter(
      'care_knowledge',
      where: 'category = ?',
      whereArgs: <Object?>['wash'],
    );
    expect(normal.length, 1);
  });

  test('事务批量写入：batchInsert 原子性', () async {
    final List<Map<String, Object?>> rows =
        List<Map<String, Object?>>.generate(5, (int i) => <String, Object?>{
      'id': 'r$i',
      'title': '知识$i',
      'category': 'c',
      'content': 'x',
      'tags': '[]',
      'updated_at': '2026-01-01T00:00:00.000',
    });
    await DatabaseHelper.instance.batchInsert('care_knowledge', rows);
    expect((await DatabaseHelper.instance.getAll('care_knowledge')).length, 5);
  });

  test('runInTransaction：回滚保证原子性', () async {
    // 先插入一行作为基准。
    await DatabaseHelper.instance.insert('chat_sessions', <String, Object?>{
      'id': 's0',
      'title': '基准',
      'messages_json': '[]',
      'created_at': '2026-01-01T00:00:00.000',
      'updated_at': '2026-01-01T00:00:00.000',
    });

    // 事务内插入 3 行后故意抛异常，应整体回滚（基准行仍在，新行不落库）。
    try {
      await DatabaseHelper.instance.runInTransaction((Transaction txn) async {
        for (int i = 1; i <= 3; i++) {
          await txn.insert('chat_sessions', <String, Object?>{
            'id': 's$i',
            'title': '会话$i',
            'messages_json': '[]',
            'created_at': '2026-01-01T00:00:00.000',
            'updated_at': '2026-01-01T00:00:00.000',
          });
        }
        throw Exception('模拟失败');
      });
    } catch (_) {
      // 预期异常，忽略。
    }

    expect((await DatabaseHelper.instance.getAll('chat_sessions')).length, 1);
  });

  test('类型化 CRUD：UserProfile 与 WardrobeItem', () async {
    // 用户档案（聚焦字段：身材尺寸 / 肤色 / 风格 / 场合）
    final UserProfile profile = UserProfile.initial().copyWith(
      height: 168,
      weight: 55,
      shoulder: 38,
      bust: 88,
      waist: 68,
      hip: 92,
      skinTone: 'cool',
      hairStyle: '锁骨发',
      stylePreferences: const <String>['通勤', '法式'],
      occasions: const <String>['上班', '约会'],
    );
    await DatabaseHelper.instance.saveUserProfile(profile);
    final UserProfile loaded = await DatabaseHelper.instance.getUserProfile();
    expect(loaded.height, 168);
    expect(loaded.weight, 55);
    expect(loaded.skinTone, 'cool');
    expect(loaded.hairStyle, '锁骨发');
    expect(loaded.stylePreferences, containsAll(<String>['通勤', '法式']));
    expect(loaded.occasions, containsAll(<String>['上班', '约会']));

    // 衣橱单品（v3 聚焦字段：子分类/色值/版型/图案/季节/存放位置/计数/丢失标记）
    final WardrobeItem item = WardrobeItem.create(
      name: '白衬衫',
      category: 'top',
      subcategory: 'shirt',
      color: '白色',
      colorHex: '#FFFFFF',
      material: '棉',
      fit: 'regular',
      pattern: 'solid',
      season: 'spring',
      storageRoom: '主卧',
      storageFurniture: '衣柜',
      storageZone: '挂区',
      storageLayer: '第2层',
    );
    await DatabaseHelper.instance.insertItem(item);
    expect((await DatabaseHelper.instance.getAllItems()).length, 1);

    final WardrobeItem? fetched =
        await DatabaseHelper.instance.getItem(item.id);
    expect(fetched, isNotNull);
    expect(fetched!.name, '白衬衫');
    expect(fetched.category, 'top');
    expect(fetched.color, '白色');
    expect(fetched.colorHex, '#FFFFFF');
    expect(fetched.fit, 'regular');
    expect(fetched.wearCount, 0);
    expect(fetched.isActive, isTrue);
    expect(fetched.storagePath, '主卧 > 衣柜 > 挂区 > 第2层');

    final WardrobeItem updated = fetched.copyWith(
      color: '米色',
      colorHex: '#F5F5DC',
      wearCount: 3,
      isActive: false,
      updatedAt: DateTime.now(),
    );
    await DatabaseHelper.instance.updateItem(updated);
    final WardrobeItem? afterUpdate =
        await DatabaseHelper.instance.getItem(item.id);
    expect(afterUpdate!.color, '米色');
    expect(afterUpdate.colorHex, '#F5F5DC');
    expect(afterUpdate.wearCount, 3);
    expect(afterUpdate.isActive, isFalse);

    await DatabaseHelper.instance.deleteItem(item.id);
    expect((await DatabaseHelper.instance.getAllItems()).length, 0);
  });

  test('v4 索引：idx_wardrobe_category/season/active/updated 均已建立',
      () async {
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' "
      "AND name LIKE 'idx_wardrobe_%'",
    );
    final Set<String> names =
        indexes.map((Map<String, Object?> m) => m['name'] as String).toSet();
    expect(
      names,
      containsAll(<String>[
        'idx_wardrobe_category',
        'idx_wardrobe_season',
        'idx_wardrobe_active',
        'idx_wardrobe_updated',
      ]),
    );
  });

  test('queryWardrobe 走索引筛选：category / season / isActive / search',
      () async {
    // 准备 4 件不同条件的单品（含一件已标记丢失、一件名称含 LIKE 通配符 %）。
    await DatabaseHelper.instance.insertItem(WardrobeItem.create(
      name: '白衬衫',
      category: 'top',
      color: '白色',
      colorHex: '#FFFFFF',
      material: '棉',
      fit: 'regular',
      pattern: 'solid',
      season: 'spring',
    ));
    await DatabaseHelper.instance.insertItem(WardrobeItem.create(
      name: '牛仔裤',
      category: 'bottom',
      color: '蓝色',
      colorHex: '#0000FF',
      material: '牛仔',
      fit: 'regular',
      pattern: 'solid',
      season: 'summer',
    ));
    await DatabaseHelper.instance.insertItem(WardrobeItem.create(
      name: '羽绒服',
      category: 'outer',
      color: '黑色',
      colorHex: '#000000',
      material: '羽绒',
      fit: 'loose',
      pattern: 'solid',
      season: 'winter',
    ).copyWith(isActive: false));
    await DatabaseHelper.instance.insertItem(WardrobeItem.create(
      name: '连衣裙%特价',
      category: 'dress',
      color: '红色',
      colorHex: '#FF0000',
      material: '雪纺',
      fit: 'slim',
      pattern: 'floral',
      season: 'summer',
    ));

    // 1) 按 category 精确筛选
    final List<WardrobeItem> tops =
        await DatabaseHelper.instance.queryWardrobe(category: 'top');
    expect(tops.length, 1);
    expect(tops.first.name, '白衬衫');

    // 2) 按 season 筛选（命中 2 件）
    final List<WardrobeItem> summer =
        await DatabaseHelper.instance.queryWardrobe(season: 'summer');
    expect(summer.length, 2);
    expect(summer.map((WardrobeItem e) => e.name),
        containsAll(<String>['牛仔裤', '连衣裙%特价']));

    // 3) 仅看在柜
    final List<WardrobeItem> active =
        await DatabaseHelper.instance.queryWardrobe(isActive: true);
    expect(active.length, 3);
    expect(active.map((WardrobeItem e) => e.name), isNot(contains('羽绒服')));

    // 4) 仅看已丢失
    final List<WardrobeItem> lost =
        await DatabaseHelper.instance.queryWardrobe(isActive: false);
    expect(lost.length, 1);
    expect(lost.first.name, '羽绒服');

    // 5) search 按名称 LIKE，含 % 通配符须按字面匹配（不触发通配）
    final List<WardrobeItem> exact = await DatabaseHelper.instance.queryWardrobe(
      search: '连衣裙%特价',
    );
    expect(exact.length, 1);
    expect(exact.first.name, '连衣裙%特价');

    // 6) search 部分匹配（白 → 白衬衫）
    final List<WardrobeItem> fuzzy =
        await DatabaseHelper.instance.queryWardrobe(search: '衬衫');
    expect(fuzzy.length, 1);
    expect(fuzzy.first.name, '白衬衫');

    // 7) 组合筛选：category + season
    final List<WardrobeItem> combo =
        await DatabaseHelper.instance.queryWardrobe(
      category: 'bottom',
      season: 'summer',
    );
    expect(combo.length, 1);
    expect(combo.first.name, '牛仔裤');
  });

  test('v3->v4 增量迁移：旧库升级后索引存在且数据不丢', () async {
    // 以低版本号（v3）建表并写入一行，随后关闭，模拟「开发期旧库」。
    final String path = await DatabaseHelper.resolvedPath;
    final DatabaseFactory factory = DatabaseHelper.activeFactory;
    final Database v3 = await factory.openDatabase(
      path,
      options: cipher.SqlCipherOpenDatabaseOptions(
        password: 'unit_test_password_1234567890ABCDEF',
        version: 3,
        onCreate: (Database db, int v) async {
          // 模拟「真实的 v3 库」：wardrobe_items 采用 v3 重构后的完整字段
          // （含 category / season / is_active / updated_at），v4 仅增量补索引。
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
              updated_at TEXT NOT NULL
            )
          ''');
          await db.insert(
            'wardrobe_items',
            <String, Object?>{
              'id': 'legacy1',
              'name': '旧库衬衫',
              'category': 'top',
              'created_at': '2026-01-01T00:00:00.000',
              'updated_at': '2026-01-01T00:00:00.000',
            },
          );
        },
      ),
    );
    await v3.close();

    // 以当前版本（v4）重新打开，触发 _onUpgrade（v3->v4 补索引，不重建表）。
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['legacy1'],
    );
    expect(rows.length, 1);
    expect(rows.first['name'], '旧库衬衫');

    final List<Map<String, Object?>> indexes = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='index' "
      "AND name LIKE 'idx_wardrobe_%'",
    );
    expect(
      indexes.map((Map<String, Object?> m) => m['name'] as String),
      containsAll(<String>[
        'idx_wardrobe_category',
        'idx_wardrobe_season',
        'idx_wardrobe_active',
        'idx_wardrobe_updated',
      ]),
    );

    // v5 迁移：zone_id 列补齐 + 新表建立（数据不丢）。
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    expect(
      cols.any((Map<String, Object?> c) => c['name'] == 'zone_id'),
      isTrue,
      reason: 'v3->v5 升级应补 zone_id 列',
    );
    final List<Map<String, Object?>> newTables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name IN ('storage_furniture','storage_zone')",
    );
    expect(newTables.length, 2, reason: 'v5 应新建 storage_furniture/storage_zone');
  });

  test('v4->v5 增量迁移：旧 v4 库升级后 zone_id 列存在、数据不丢、可写', () async {
    final String path = await DatabaseHelper.resolvedPath;
    final DatabaseFactory factory = DatabaseHelper.activeFactory;
    // 用当前 onCreate 建库后强制降版本号不可行，改为直接以 v4 打开：
    // 先以 v5 建库拿到 schema，再手动构造「v4 库」（无 zone_id）。
    final Database v4 = await factory.openDatabase(
      path,
      options: cipher.SqlCipherOpenDatabaseOptions(
        password: 'unit_test_password_1234567890ABCDEF',
        version: 4,
        onCreate: (Database db, int v) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS wardrobe_items (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              category TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.insert(
            'wardrobe_items',
            <String, Object?>{
              'id': 'v4item',
              'name': 'v4库里的白衬衫',
              'category': 'top',
              'created_at': '2026-02-01T00:00:00.000',
              'updated_at': '2026-02-01T00:00:00.000',
            },
          );
        },
      ),
    );
    await v4.close();

    // 以当前版本（v5）重开 → onUpgrade(4->5) 增量补列 + 建新表。
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> rows = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['v4item'],
    );
    expect(rows.length, 1);
    expect(rows.first['name'], 'v4库里的白衬衫');

    // zone_id 可写。
    await db.update(
      'wardrobe_items',
      <String, Object?>{'zone_id': 'zone_abc'},
      where: 'id = ?',
      whereArgs: <Object?>['v4item'],
    );
    final List<Map<String, Object?>> after = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['v4item'],
    );
    expect(after.first['zone_id'], 'zone_abc');
  });

  test('v5->v6 增量迁移：旧 v5 库升级后 location_history 表存在且可写', () async {
    final String path = await DatabaseHelper.resolvedPath;
    final DatabaseFactory factory = DatabaseHelper.activeFactory;
    // 先以 v5 打开建库（模拟旧库），再以当前版本（v6）重开触发 onUpgrade。
    final Database v5 = await factory.openDatabase(
      path,
      options: cipher.SqlCipherOpenDatabaseOptions(
        password: 'unit_test_password_1234567890ABCDEF',
        version: 5,
        onCreate: (Database db, int v) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS wardrobe_items (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              category TEXT NOT NULL,
              zone_id TEXT NOT NULL DEFAULT '',
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
          await db.insert(
            'wardrobe_items',
            <String, Object?>{
              'id': 'v5item',
              'name': 'v5库里的牛仔裤',
              'category': 'bottom',
              'zone_id': 'zone_x',
              'created_at': '2026-02-01T00:00:00.000',
              'updated_at': '2026-02-01T00:00:00.000',
            },
          );
        },
      ),
    );
    await v5.close();

    // 以当前版本（v6）重开 → onUpgrade(5->6) 新建 location_history。
    final Database db = await DatabaseHelper.instance.database;
    // 数据不丢。
    final List<Map<String, Object?>> rows = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['v5item'],
    );
    expect(rows.length, 1);
    expect(rows.first['name'], 'v5库里的牛仔裤');

    // location_history 存在且可写。
    final DatabaseHelper h = DatabaseHelper.instance;
    await h.insertLocationHistory(
      LocationHistory.create(
        itemId: 'v5item',
        fromZoneId: '',
        toZoneId: 'zone_y',
        changeType: LocationChangeType.move,
        note: '迁移后可写',
      ),
    );
    final List<LocationHistory> hist =
        await h.getLocationHistoryForItem('v5item');
    expect(hist.length, 1);
    expect(hist.first.toZoneId, 'zone_y');
    expect(hist.first.changeType, LocationChangeType.move);
  });

  group('latestLocationHistoryByItems 批量最新位置', () {
    test('每件单品只返回最新一条（多历史 / 多单品）', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final DateTime t1 = DateTime(2026, 8, 29, 9, 0);
      final DateTime t2 = DateTime(2026, 8, 29, 10, 0);
      final DateTime t3 = DateTime(2026, 8, 29, 11, 0);

      // 单品 a：两条历史，最新一条指向 zone_a2。
      await h.insertLocationHistory(
        LocationHistory.create(
          itemId: 'a',
          fromZoneId: '',
          toZoneId: 'zone_a1',
          changeType: LocationChangeType.move,
          changedAt: t1,
        ),
      );
      await h.insertLocationHistory(
        LocationHistory.create(
          itemId: 'a',
          fromZoneId: 'zone_a1',
          toZoneId: 'zone_a2',
          changeType: LocationChangeType.move,
          changedAt: t2,
        ),
      );
      // 单品 b：一条历史。
      await h.insertLocationHistory(
        LocationHistory.create(
          itemId: 'b',
          fromZoneId: '',
          toZoneId: 'zone_b1',
          changeType: LocationChangeType.temporary,
          changedAt: t3,
        ),
      );

      final Map<String, LocationHistory> latest =
          await h.latestLocationHistoryByItems();
      expect(latest.keys.toSet(), <String>{'a', 'b'});
      expect(latest['a']!.toZoneId, 'zone_a2');
      expect(latest['b']!.toZoneId, 'zone_b1');
      expect(latest['b']!.changeType, LocationChangeType.temporary);
    });

    test('无历史记录 → 空映射', () async {
      final Map<String, LocationHistory> latest =
          await DatabaseHelper.instance.latestLocationHistoryByItems();
      expect(latest, isEmpty);
    });
  });

  group('v13→v14 生命周期迁移 + 洗衣批次 CRUD', () {
    test('新建库含 batch_id / status_changed_at 列与 laundry_batch 表', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final Database db = await h.database;
      final List<Map<String, Object?>> cols = await db.rawQuery(
        "PRAGMA table_info('wardrobe_items')",
      );
      final Set<String> names =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      expect(names, containsAll(<String>['batch_id', 'status_changed_at']));

      final List<Map<String, Object?>> tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name='laundry_batch'",
      );
      expect(tables, hasLength(1), reason: '新建库应建 laundry_batch 表');
    });

    test('洗衣批次 CRUD：建 → 查 → 关联单品 → 删（事务清 batch_id）', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      // 建两个批次。
      final LaundryBatch wash =
          await h.createLaundryBatch(batchType: LaundryBatchType.wash, note: '深色');
      final LaundryBatch dry =
          await h.createLaundryBatch(batchType: LaundryBatchType.dry, note: '第1批');
      expect(dry.batchType, LaundryBatchType.dry);

      final List<LaundryBatch> list = await h.listLaundryBatches();
      expect(list.length, 2);
      // 最新在前（dry 后建）。
      expect(list.first.id, dry.id);

      final LaundryBatch? byId = await h.getLaundryBatch(wash.id);
      expect(byId, isNotNull);
      expect(byId!.note, '深色');

      // 建一个单品关联 wash 批次，删除批次后 batch_id 被清空。
      final WardrobeItem item = WardrobeItem.create(
        name: '批次衬衫',
        category: 'top',
        subcategory: 'shirt',
        batchId: wash.id,
      );
      await h.insertItem(item);
      await h.deleteLaundryBatch(wash.id);
      final WardrobeItem? after = await h.getItem(item.id);
      expect(after, isNotNull);
      expect(after!.batchId, '', reason: '删批次应清空关联单品 batch_id');
      expect(await h.getLaundryBatch(wash.id), isNull);
    });
  });

  group('v16 服装标准化：garment_skeleton 列', () {
    test('新建库（v16）含 garment_skeleton 列', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final Database db = await h.database;
      final List<Map<String, Object?>> cols = await db.rawQuery(
        "PRAGMA table_info('wardrobe_items')",
      );
      final Set<String> names =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      expect(names, contains('garment_skeleton'),
          reason: 'v16 应新增 garment_skeleton 列');
    });

    test('v15→v16 迁移：为旧库 wardrobe_items 追加 garment_skeleton 列',
        () async {
      // 以旧版本号 manual 建一个最小 v15 库（wardrobe_items 不含 garment_skeleton）。
      await DatabaseHelper.instance.close();
      final String path = await DatabaseHelper.resolvedPath;
      final File f = File(path);
      if (await f.exists()) await f.delete();
      final DatabaseFactory factory = DatabaseHelper.activeFactory;
      final String pwd = await DatabaseHelper.passwordProvider();
      final Database old = await factory.openDatabase(
        path,
        options: cipher.SqlCipherOpenDatabaseOptions(
          password: pwd,
          version: 15,
          onCreate: (Database db, int v) async {
            await db.execute(
              'CREATE TABLE wardrobe_items (id TEXT PRIMARY KEY, name TEXT)',
            );
          },
        ),
      );
      await old.close();

      // 以当前版本号重新打开，触发 15→16 迁移。
      final Database opened = await DatabaseHelper.instance.database;
      final List<Map<String, Object?>> cols = await opened.rawQuery(
        "PRAGMA table_info('wardrobe_items')",
      );
      final Set<String> names =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      expect(names, contains('garment_skeleton'),
          reason: '旧库升级应追加 garment_skeleton 列');
      await opened.close();
    });

    test('garment_skeleton round-trip 保留骨架（insert→get 不丢锚点）',
        () async {
      const GarmentSkeleton sk = GarmentSkeleton(
        neckMid: Keypoint(0.50, 0.05),
        leftShoulder: Keypoint(0.30, 0.10),
        rightShoulder: Keypoint(0.70, 0.10),
        leftWaist: Keypoint(0.32, 0.50),
        rightWaist: Keypoint(0.68, 0.50),
        leftHem: Keypoint(0.35, 0.95),
        rightHem: Keypoint(0.65, 0.95),
        topLeft: Keypoint(0.10, 0.10),
        topRight: Keypoint(0.90, 0.10),
        bottomRight: Keypoint(0.90, 0.90),
        bottomLeft: Keypoint(0.10, 0.90),
        maskWidth: 800,
        maskHeight: 1066,
        hasSleeves: false,
      );
      final WardrobeItem item = WardrobeItem.create(
        name: '骨架T恤',
        category: 'top',
        standardizedImagePath: '/tmp/standardized.png',
        garmentSkeleton: sk,
      );
      await DatabaseHelper.instance.insertItem(item);
      final WardrobeItem? got =
          await DatabaseHelper.instance.getItem(item.id);
      expect(got, isNotNull);
      expect(got!.garmentSkeleton, isNotNull);
      expect(got.garmentSkeleton!.neckMid.x, closeTo(0.5, 1e-9));
      expect(got.garmentSkeleton!.maskWidth, 800);
      expect(got.garmentSkeleton!.hasSleeves, isFalse);

      // copyWith / toMap / fromMap 一致性。
      final WardrobeItem copied = item.copyWith(name: '骨架T恤改');
      expect(copied.garmentSkeleton!.rightHem.y, closeTo(0.95, 1e-9));
    });
  });

  group('临时位置归位写 temporary_return 历史', () {
    test('returnRecord 后 is_returned=1 且写 LocationChangeType.temporaryReturn', () async {
      final DatabaseHelper h = DatabaseHelper.instance;
      final WardrobeItem item = WardrobeItem.create(
        name: '沙发外套',
        category: 'outer',
        subcategory: 'jacket',
        zoneId: 'zone_origin',
      );
      await h.insertItem(item);

      final TemporaryLocation record = TemporaryLocation.create(
        itemId: item.id,
        tempLocationName: '沙发',
        fromZoneId: 'zone_origin',
        remindAt: DateTime(2026, 8, 30, 20, 0).toIso8601String(),
      );
      await h.insertTemporaryLocation(record);

      // 归位（服务内会写历史；通知未初始化静默失败，不影响断言）。
      await TemporaryLocationService.instance.returnRecord(record);

      final TemporaryLocation? active =
          await h.getActiveTemporaryLocationForItem(item.id);
      expect(active, isNull, reason: '归位后不应再有未归位临时位置');

      final LocationHistory? latest =
          await h.getLatestLocationHistory(item.id);
      expect(latest, isNotNull);
      expect(latest!.changeType, LocationChangeType.temporaryReturn);
      expect(latest.toZoneId, 'zone_origin', reason: '归位目标为原分区');
      expect(latest.note, '临时位置归位');
    });
  });
}
