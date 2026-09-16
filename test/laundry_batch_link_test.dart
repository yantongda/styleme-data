import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/models/laundry_batch.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// 洗衣批次联动（P0）+ 品类归位分区类型 单元测试。
///
/// 背景：`laundry_batch` 表与 `wardrobe_items.batch_id` 列早已建好，CRUD 也齐全，
/// 但**没有任何业务代码创建批次或回写 batch_id** —— `createLaundryBatch` 长期零
/// 调用者，批次功能处于「有表无数据」状态。本测试锁定 [DatabaseHelper
/// .startLaundryBatch] 的原子联动行为：建批次 + 回写 batch_id + 置洗涤中 +
/// 写 status_changed_at，防止再次退化成死代码。
///
/// 全部本地、零网络；数据库经 ffi 真实 sqlite 引擎驱动，无需设备。
void _ffiInit() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
}

WardrobeItem _item(String id, {String status = kStatusWornToday}) {
  final DateTime now = DateTime(2026, 9, 16);
  return WardrobeItem(
    id: id,
    name: '衬衫$id',
    category: 'top',
    subcategory: 'shirt',
    status: status,
    createdAt: now,
    updatedAt: now,
  );
}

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
    DatabaseHelper.factoryOverride =
        createDatabaseFactoryFfi(ffiInit: _ffiInit);
    DatabaseHelper.passwordProvider =
        () async => 'unit_test_password_1234567890ABCDEF';
    final Directory tempDir =
        await Directory.systemTemp.createTemp('styleme_laundry_');
    DatabaseHelper.pathProvider =
        () async => p.join(tempDir.path, kDatabaseName);
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final String path = await DatabaseHelper.resolvedPath;
    final File dbFile = File(path);
    if (await dbFile.exists()) {
      await dbFile.delete();
    }
  });

  group('P0 洗衣批次联动（startLaundryBatch）', () {
    test('建批次 + 回写 batch_id + 置洗涤中 + 写 status_changed_at', () async {
      final DatabaseHelper db = DatabaseHelper.instance;
      await db.insertItem(_item('i1'));
      await db.insertItem(_item('i2'));

      final String batchId = await db.startLaundryBatch(
        <String>['i1', 'i2'],
        note: '语音发起洗涤',
      );
      expect(batchId, isNotEmpty);

      // 1) 批次行已真实写入 laundry_batch 表。
      final LaundryBatch? batch = await db.getLaundryBatch(batchId);
      expect(batch, isNotNull);
      expect(batch!.batchType, LaundryBatchType.wash);
      expect(batch.note, '语音发起洗涤');

      // 2) 单品已关联批次，状态与变更时间同步更新（P0 核心）。
      final List<WardrobeItem> items = await db.getAllItems();
      expect(items, hasLength(2));
      for (final WardrobeItem it in items) {
        expect(it.batchId, batchId, reason: 'batch_id 必须回写单品');
        expect(it.status, kStatusWashing);
        expect(it.statusChangedAt, isNotEmpty,
            reason: 'status_changed_at 必须写入');
      }
    });

    test('空 itemIds 仅建批次，不关联也不改状态', () async {
      final DatabaseHelper db = DatabaseHelper.instance;
      await db.insertItem(_item('i1'));

      final String batchId = await db.startLaundryBatch(<String>[]);
      expect(await db.getLaundryBatch(batchId), isNotNull);

      final WardrobeItem it = (await db.getAllItems()).single;
      expect(it.batchId, isEmpty);
      expect(it.status, kStatusWornToday, reason: '空批次不应改动单品状态');
    });

    test('删批次时清空关联单品的 batch_id（不残留悬空引用）', () async {
      final DatabaseHelper db = DatabaseHelper.instance;
      await db.insertItem(_item('i1'));
      final String batchId = await db.startLaundryBatch(<String>['i1']);

      await db.deleteLaundryBatch(batchId);
      expect(await db.getLaundryBatch(batchId), isNull);

      final WardrobeItem it = (await db.getAllItems()).single;
      expect(it.batchId, isEmpty, reason: '删批次后 batch_id 必须清空');
    });

    test('批次类型可指定 dry（烘干预留）', () async {
      final DatabaseHelper db = DatabaseHelper.instance;
      final String batchId = await db.startLaundryBatch(
        <String>[],
        batchType: LaundryBatchType.dry,
      );
      final LaundryBatch? b = await db.getLaundryBatch(batchId);
      expect(b?.batchType, LaundryBatchType.dry);
    });
  });
}
