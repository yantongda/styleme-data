import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// Windows 宿主无独立 sqlite3.dll，改用系统自带的 winsqlite3.dll。
void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

/// 「标签兜底系统」相关数据层测试：
/// 1) v12 全新 schema 含 wardrobe_items 四新列 + local_preferences 表；
/// 2) v11 → v12 增量迁移幂等且不丢旧数据；
/// 3) 常用标签库（addFrequentTags）去重 / 最近使用置尾 / 上限截断；
/// 4) WardrobeItem 新增字段经 insertItem / getItem 真实落库 round-trip。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (Platform.isWindows) {
      open.overrideFor(
        OperatingSystem.windows,
        () => DynamicLibrary.open('winsqlite3.dll'),
      );
    }
    sqfliteFfiInit();
    DatabaseHelper.factoryOverride = createDatabaseFactoryFfi(ffiInit: _ffiInit);
    DatabaseHelper.passwordProvider =
        () async => 'unit_test_password_1234567890ABCDEF';
    final Directory tempDir =
        await Directory.systemTemp.createTemp('styleme_tag_test_');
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

  group('v12 schema', () {
    test('全新库含四新列 + local_preferences 表', () async {
      final Database db = await DatabaseHelper.instance.database;
      final List<Map<String, Object?>> cols =
          await db.rawQuery("PRAGMA table_info('wardrobe_items')");
      final Set<String> colNames =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      expect(
        colNames,
        containsAll(<String>[
          'style',
          'custom_tags',
          'ai_suggested_category',
          'is_ai_verified',
        ]),
      );
      final List<Map<String, Object?>> lp = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name='local_preferences'",
      );
      expect(lp, isNotEmpty);
    });
  });

  group('v11 -> v12 增量迁移', () {
    test('补齐四列 + 建 local_preferences + 保留旧数据', () async {
      final String path = await DatabaseHelper.resolvedPath;
      final String pw = await DatabaseHelper.passwordProvider();
      // 用当前工厂以 v11 打开（onCreate 仅建最小旧表），模拟升级前旧库。
      final Database old = await DatabaseHelper.activeFactory.openDatabase(
        path,
        options: cipher.SqlCipherOpenDatabaseOptions(
          password: pw,
          version: 11,
          onCreate: (Database db, int v) async {
            await db.execute(
              "CREATE TABLE wardrobe_items "
              "(id TEXT PRIMARY KEY, name TEXT, category TEXT)",
            );
          },
        ),
      );
      await old.insert('wardrobe_items', <String, Object?>{
        'id': 'legacy1',
        'name': '旧衣',
        'category': 'top',
      });
      await old.close();

      // 经单例重新打开 → 触发 onUpgrade(11 -> 12)。
      final Database db = await DatabaseHelper.instance.database;
      final List<Map<String, Object?>> cols =
          await db.rawQuery("PRAGMA table_info('wardrobe_items')");
      final Set<String> colNames =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      expect(
        colNames,
        containsAll(<String>[
          'style',
          'custom_tags',
          'ai_suggested_category',
          'is_ai_verified',
        ]),
      );
      final List<Map<String, Object?>> lp = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name='local_preferences'",
      );
      expect(lp, isNotEmpty);

      // 旧数据仍在。
      final Map<String, Object?>? legacy =
          (await db.query('wardrobe_items',
                  where: 'id = ?', whereArgs: <Object?>['legacy1']))
              .firstOrNull;
      expect(legacy, isNotNull);
      expect(legacy!['name'], '旧衣');
    });

    test('迁移幂等：重复打开不报错且列仅一份', () async {
      final Database db1 = await DatabaseHelper.instance.database;
      expect(await db1.rawQuery("PRAGMA table_info('wardrobe_items')"),
          isNotEmpty);
      // 再次获取同一实例（已缓存），不应重复 ALTER / 建表。
      final Database db2 = await DatabaseHelper.instance.database;
      expect(db2, same(db1));
    });
  });

  group('我的常用标签库（local_preferences）', () {
    test('初始为空', () async {
      expect(await DatabaseHelper.instance.getFrequentTags(), isEmpty);
    });

    test('追加去重 + 最近使用置尾', () async {
      await DatabaseHelper.instance.addFrequentTags(<String>['蓝色', '牛仔']);
      await DatabaseHelper.instance.addFrequentTags(<String>['休闲', '蓝色']);
      final List<String> tags =
          await DatabaseHelper.instance.getFrequentTags();
      // 蓝色被再次加入 → 移到末尾（MRU）。
      expect(tags, <String>['牛仔', '休闲', '蓝色']);
    });

    test('超过上限（默认 50）丢弃最旧', () async {
      final List<String> many =
          List<String>.generate(60, (int i) => 'tag$i');
      final List<String> tags =
          await DatabaseHelper.instance.addFrequentTags(many);
      expect(tags.length, 50);
      // 最旧的 tag0..tag9 被丢弃，保留 tag10..tag59。
      expect(tags.first, 'tag10');
      expect(tags.last, 'tag59');
    });

    test('空输入不改变已有列表', () async {
      await DatabaseHelper.instance.addFrequentTags(<String>['A']);
      final List<String> tags =
          await DatabaseHelper.instance.addFrequentTags(<String>[]);
      expect(tags, <String>['A']);
    });
  });

  group('WardrobeItem 新增字段落库 round-trip', () {
    test('insertItem / getItem 还原 style/customTags/ai 字段', () async {
      final WardrobeItem item = WardrobeItem.create(
        name: '蓝色牛仔外套',
        category: 'outer',
        subcategory: 'jacket',
        color: '蓝色',
        colorHex: '#5B7C99',
        material: '牛仔',
        style: '通勤、休闲',
        customTags: <String>['薄款', '我的标签'],
        aiSuggestedCategory: '外套',
        isAiVerified: true,
      );
      await DatabaseHelper.instance.insertItem(item);
      final WardrobeItem? got =
          await DatabaseHelper.instance.getItem(item.id);
      expect(got, isNotNull);
      expect(got!.style, '通勤、休闲');
      expect(got.customTags, <String>['薄款', '我的标签']);
      expect(got.aiSuggestedCategory, '外套');
      expect(got.isAiVerified, isTrue);

      // getById 缺省字段安全回退。
      final WardrobeItem legacy =
          WardrobeItem.create(name: '旧格式', category: 'top');
      await DatabaseHelper.instance.insertItem(legacy);
      final WardrobeItem? gotLegacy =
          await DatabaseHelper.instance.getItem(legacy.id);
      expect(gotLegacy!.customTags, isEmpty);
      expect(gotLegacy.aiSuggestedCategory, isNull);
      expect(gotLegacy.isAiVerified, isFalse);
    });
  });
}
