import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/core/voice_capture_parser.dart';
import 'package:styleme/logic/maintenance_handler.dart';
import 'package:styleme/models/wardrobe_item.dart';

void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

/// 语音整理（状态/位置变更）单元测试。
///
/// 覆盖：
/// 1. parseMaintenanceIntent：6 种意图 + 主体（颜色+品类）+ 目标位置解析；
/// 2. buildUpdate：仅生成 position/status 字段，不含 image_path/thumb_path；
/// 3. handleMaintenance：DB 实际更新 + TTS 反馈文本 + 图片路径不变。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DatabaseHelper db;
  late WardrobeItem shirt;
  late WardrobeItem jeans;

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
        await Directory.systemTemp.createTemp('styleme_maint_');
    DatabaseHelper.pathProvider = () async =>
        p.join(tempDir.path, kDatabaseName);
  });

  setUp(() async {
    db = DatabaseHelper.instance;
    await db.close();
    final String path = await DatabaseHelper.resolvedPath;
    final File dbFile = File(path);
    if (await dbFile.exists()) await dbFile.delete();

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
    );
    jeans = WardrobeItem.create(
      name: '黑色牛仔裤',
      category: 'bottom',
      subcategory: 'jeans',
      color: '黑色',
      colorHex: '#000000',
      imagePath: '/data/wardrobe_images/jeans.png',
      thumbPath: '/data/wardrobe_thumbs/jeans.png',
      storageRoom: '主卧',
      storageFurniture: '衣柜',
      storageZone: '叠放区',
      storageLayer: '第2层',
    );
    await db.insertItem(shirt);
    await db.insertItem(jeans);
  });

  group('parseMaintenanceIntent', () {
    test('移动位置', () {
      final cmd = MaintenanceHandler.parseMaintenanceIntent(
          '把蓝色衬衫移到玄关鞋柜第2层');
      expect(cmd.intent, MaintenanceIntent.move);
      expect(cmd.color, '蓝色');
      expect(cmd.itemWord, '衬衫');
      expect(cmd.target.room, '玄关');
      expect(cmd.target.furniture, '鞋柜');
      expect(cmd.target.layer, '第2层');
    });

    test('穿了', () {
      final cmd =
          MaintenanceHandler.parseMaintenanceIntent('蓝色衬衫穿过了');
      expect(cmd.intent, MaintenanceIntent.markWorn);
      expect(cmd.color, '蓝色');
      expect(cmd.itemWord, '衬衫');
    });

    test('洗了', () {
      final cmd =
          MaintenanceHandler.parseMaintenanceIntent('洗了黑色牛仔裤');
      expect(cmd.intent, MaintenanceIntent.markClean);
      expect(cmd.itemWord, '牛仔裤');
    });

    test('丢了（损坏）', () {
      final cmd =
          MaintenanceHandler.parseMaintenanceIntent('黑色牛仔裤丢了');
      expect(cmd.intent, MaintenanceIntent.markDamaged);
    });

    test('删掉', () {
      final cmd =
          MaintenanceHandler.parseMaintenanceIntent('删掉蓝色衬衫');
      expect(cmd.intent, MaintenanceIntent.remove);
    });

    test('复制', () {
      final cmd =
          MaintenanceHandler.parseMaintenanceIntent('再来一件蓝色衬衫');
      expect(cmd.intent, MaintenanceIntent.duplicate);
    });

    test('空输入兜底', () {
      final cmd = MaintenanceHandler.parseMaintenanceIntent('');
      expect(cmd.intent, MaintenanceIntent.move);
      expect(cmd.subject, isEmpty);
    });
  });

  group('buildUpdate', () {
    test('move 仅含位置字段，不含 image_path', () {
      const cmd = MaintenanceCommand(
        intent: MaintenanceIntent.move,
        subject: '蓝色衬衫',
        color: '蓝色',
        itemWord: '衬衫',
        target: StorageLocation(
          room: '玄关',
          furniture: '鞋柜',
          zone: '下层',
          layer: '第2层',
        ),
      );
      final result = MaintenanceHandler.buildUpdate(cmd);
      expect(result.fields['storage_room'], '玄关');
      expect(result.fields['storage_furniture'], '鞋柜');
      expect(result.fields['storage_zone'], '下层');
      expect(result.fields['storage_layer'], '第2层');
      expect(result.fields.containsKey('image_path'), isFalse);
      expect(result.fields.containsKey('thumb_path'), isFalse);
      expect(result.touchesActive, isFalse);
    });

    test('markWorn 含 wear_count 自增标记', () {
      const cmd = MaintenanceCommand(
        intent: MaintenanceIntent.markWorn,
        subject: '蓝色衬衫',
      );
      final result = MaintenanceHandler.buildUpdate(cmd);
      expect(result.fields['wear_count'], MaintenanceHandler.incrementMarker);
      expect(result.fields.containsKey('image_path'), isFalse);
    });

    test('markDamaged 设 is_active=0', () {
      const cmd = MaintenanceCommand(
        intent: MaintenanceIntent.markDamaged,
        subject: '黑色牛仔裤',
      );
      final result = MaintenanceHandler.buildUpdate(cmd);
      expect(result.fields['is_active'], 0);
      expect(result.touchesActive, isTrue);
    });

    test('remove 不生成字段', () {
      const cmd = MaintenanceCommand(
        intent: MaintenanceIntent.remove,
        subject: '蓝色衬衫',
      );
      final result = MaintenanceHandler.buildUpdate(cmd);
      expect(result.fields, isEmpty);
    });

    test('状态变更类意图均写入 status_changed_at（P1 修复）', () {
      for (final MaintenanceIntent intent in <MaintenanceIntent>[
        MaintenanceIntent.markWorn,
        MaintenanceIntent.markClean,
        MaintenanceIntent.markDamaged,
        MaintenanceIntent.donate,
      ]) {
        final result =
            MaintenanceHandler.buildUpdate(MaintenanceCommand(intent: intent));
        expect(result.fields.containsKey('status'), isTrue,
            reason: '$intent 应写 status');
        final Object? changedAt = result.fields['status_changed_at'];
        expect(changedAt, isA<String>(), reason: '$intent 必须写 status_changed_at');
        expect((changedAt! as String).isNotEmpty, isTrue,
            reason: '$intent 的 status_changed_at 不能为空串');
      }
    });

    test('非状态变更意图不写 status_changed_at', () {
      final move = MaintenanceHandler.buildUpdate(
        const MaintenanceCommand(intent: MaintenanceIntent.move),
      );
      expect(move.fields.containsKey('status_changed_at'), isFalse);
      final remove = MaintenanceHandler.buildUpdate(
        const MaintenanceCommand(intent: MaintenanceIntent.remove),
      );
      expect(remove.fields.containsKey('status_changed_at'), isFalse);
    });
  });

  group('handleMaintenance（DB 实际更新）', () {
    test('移动 → 位置更新 + 图片不变 + TTS 播报', () async {
      final List<String> spoken = <String>[];
      final msg = await MaintenanceHandler.handleMaintenance(
        '把蓝色衬衫移到玄关鞋柜下层',
        db: db,
        speak: (t) async => spoken.add(t),
      );

      // TTS 反馈包含主体与目标。
      expect(msg, contains('蓝色衬衫'));
      expect(msg, contains('玄关'));
      expect(spoken.last, msg);

      // DB：位置已更新。
      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      expect(updated!.storageRoom, '玄关');
      expect(updated.storageFurniture, '鞋柜');
      expect(updated.storageLayer, '第3层');

      // 图片路径不变（核心约束）。
      expect(updated.imagePath, shirt.imagePath);
      expect(updated.thumbPath, shirt.thumbPath);
    });

    test('穿了 → wear_count +1 + 图片不变', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '蓝色衬衫穿过了',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('穿了'));
      expect(msg, contains('1次'));

      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      expect(updated!.wearCount, 1);
      expect(updated.imagePath, shirt.imagePath);
    });

    test('洗了 → wash_count +1', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '洗了黑色牛仔裤',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('洗'));

      final WardrobeItem? updated = await db.getItem(jeans.id);
      expect(updated, isNotNull);
      expect(updated!.washCount, 1);
    });

    test('丢了 → is_active=0 + 图片不变', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '黑色牛仔裤丢了',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('黑色牛仔裤'));
      expect(msg, contains('丢失'));

      final WardrobeItem? updated = await db.getItem(jeans.id);
      expect(updated, isNotNull);
      expect(updated!.isActive, isFalse);
      expect(updated.imagePath, jeans.imagePath);
    });

    test('删掉 → 软删除（is_active=0）', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '删掉蓝色衬衫',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('不在柜'));

      final WardrobeItem? updated = await db.getItem(shirt.id);
      expect(updated, isNotNull);
      expect(updated!.isActive, isFalse);
    });

    test('复制 → 新增一条 + 原图片路径复用', () async {
      final List<WardrobeItem> before = await db.getAllItems();
      expect(before.length, 2);

      final msg = await MaintenanceHandler.handleMaintenance(
        '再来一件蓝色衬衫',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('复制'));

      final List<WardrobeItem> after = await db.getAllItems();
      expect(after.length, 3);

      // 新增的记录复用原图路径。
      final WardrobeItem? copy =
          after.where((WardrobeItem it) => it.id != shirt.id && it.id != jeans.id).firstOrNull;
      expect(copy, isNotNull);
      expect(copy!.imagePath, shirt.imagePath);
      expect(copy.name, shirt.name);
    });

    test('匹配不到 → TTS 提示', () async {
      final msg = await MaintenanceHandler.handleMaintenance(
        '把红色外套移到阳台',
        db: db,
        speak: (_) async {},
      );
      expect(msg, contains('没找到'));
    });
  });
}
