import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as cipher;
import 'package:sqlite3/open.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/database_helper.dart';
import 'package:styleme/models/ecommerce_product.dart';
import 'package:styleme/models/ecommerce_settings.dart';
import 'package:styleme/services/ecommerce_analytics_service.dart';
import 'package:styleme/services/ecommerce_service.dart';
import 'package:styleme/services/product_catalog_service.dart';

/// 电商推荐统一开关单元测试。
///
/// 覆盖（与需求验收标准对齐）：
/// 1. DB v7→v8 迁移：三张电商表新建 + 旧数据不丢；
/// 2. 设置默认关闭，且表内**无**独立 anonymous_reporting 字段；
/// 3. enable：enabled=1、首次记录 enabled_at、触发下载、闸门打开；
/// 4. disable：enabled=0、闸门关闭、不清除商品数据；
/// 5. 记录闸门：仅开启时记录 impression/click/jump，关闭静默拒绝；
/// 6. 上报闸门：仅开启时上报；成功才标记已上报并更新 last_reported_at；
///    失败不改标记；关闭后未上报事件保留本地；
/// 7. clearProductData 清商品但保留设置；clearEvents 只清统计；
/// 8. 品牌/品类偏好 JSON 往返。
///
/// 全部本地、零网络；数据库经 ffi 真实 sqlite 引擎驱动，无需设备；
/// 上报/下载传输层注入假实现，不产生任何真实网络请求。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ============================================================
  // 数据库基础设施（ffi 真实引擎 + 固定密码 + 临时目录）
  // ============================================================
  late Directory tempDir;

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
    tempDir = await Directory.systemTemp.createTemp('styleme_ecommerce_');
    DatabaseHelper.pathProvider = () async => p.join(tempDir.path, kDatabaseName);
  });

  setUp(() async {
    await DatabaseHelper.instance.close();
    final File dbFile = File(await DatabaseHelper.resolvedPath);
    if (await dbFile.exists()) await dbFile.delete();
    // 复位可注入的端点与传输层（避免测试间污染）。
    EcommerceAnalyticsService.reportEndpoint = kEcommerceReportEndpoint;
    EcommerceAnalyticsService.transport =
        EcommerceAnalyticsService.placeholderTransport;
    ProductCatalogService.catalogEndpoint = kEcommerceCatalogEndpoint;
    // 清空设置内存缓存（单例跨测试保留，数据库重建后必须失效，否则读到陈旧状态）。
    EcommerceService.instance.resetCache();
  });

  // ============================================================
  // 1. v7→v8 迁移
  // ============================================================
  test('v7→v8 增量迁移：新建三张电商表，旧数据不丢', () async {
    final String path = await DatabaseHelper.resolvedPath;
    final DatabaseFactory factory = DatabaseHelper.activeFactory;

    // 以「真实 v7 库」打开：建 wardrobe_items（含 status 三列，v7 末态）
    // 并插入一行旧数据；不建任何电商表。
    final Database v7 = await factory.openDatabase(
      path,
      options: cipher.SqlCipherOpenDatabaseOptions(
        password: 'unit_test_password_1234567890ABCDEF',
        version: 7,
        onCreate: (Database db, int v) async {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS wardrobe_items (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              category TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              status TEXT NOT NULL DEFAULT 'clean'
            )
          ''');
          await db.insert(
            'wardrobe_items',
            <String, Object?>{
              'id': 'v7shirt',
              'name': 'v7库里的衬衫',
              'category': 'top',
              'created_at': '2026-02-01T00:00:00.000',
              'updated_at': '2026-02-01T00:00:00.000',
              'status': 'clean',
            },
          );
        },
      ),
    );
    await v7.close();

    // 以当前版本（v8）重开 → onUpgrade(7->8) 幂等建三表。
    final Database db = await DatabaseHelper.instance.database;

    // 旧数据不丢。
    final List<Map<String, Object?>> rows = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>['v7shirt'],
    );
    expect(rows.length, 1);
    expect(rows.first['name'], 'v7库里的衬衫');

    // 三张电商表已建。
    final List<Map<String, Object?>> tables = await db
        .rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
    final Set<String> names =
        tables.map((Map<String, Object?> t) => t['name'] as String).toSet();
    expect(names, contains('ecommerce_settings'));
    expect(names, contains('ecommerce_products'));
    expect(names, contains('ecommerce_events'));
  });

  // ============================================================
  // 2. 设置默认关闭 + 无独立匿名统计字段
  // ============================================================
  test('默认设置：关闭、无偏好；表内无 anonymous_reporting 字段', () async {
    final EcommerceSettings s = await EcommerceService.instance.load();
    expect(s.enabled, kEcommerceDisabled);
    expect(s.isEnabled, isFalse);
    expect(s.preferredBrands, isEmpty);
    expect(s.preferredCategories, isEmpty);
    expect(s.hasBeenEnabledBefore, isFalse);

    // 表结构验证：仅需求指定的字段，不含独立匿名统计开关。
    final Database db = await DatabaseHelper.instance.database;
    final List<Map<String, Object?>> cols =
        await db.rawQuery("PRAGMA table_info('ecommerce_settings')");
    final Set<String> colNames =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    expect(colNames, contains('enabled'));
    expect(colNames, contains('preferred_brands'));
    expect(colNames, contains('preferred_categories'));
    expect(colNames, contains('last_updated'));
    expect(colNames, contains('enabled_at'));
    expect(colNames, contains('last_reported_at'));
    expect(colNames, isNot(contains('anonymous_reporting')));
  });

  // ============================================================
  // 3. enable / disable 语义
  // ============================================================
  test('enable：enabled=1、首次记录 enabled_at、再次开启不覆盖首次时间', () async {
    final EcommerceSettings first = await EcommerceService.instance.enable();
    expect(first.isEnabled, isTrue);
    expect(first.enabledAt, isNotEmpty);
    expect(first.hasBeenEnabledBefore, isTrue);

    final String firstEnabledAt = first.enabledAt;

    // 关闭后再次开启：enabled_at 保留首次时间（隐私说明只弹一次的依据）。
    await EcommerceService.instance.disable();
    final EcommerceSettings second = await EcommerceService.instance.enable();
    expect(second.isEnabled, isTrue);
    expect(second.enabledAt, firstEnabledAt);
  });

  test('disable：enabled=0，且不清除商品数据（默认保留，仅停止使用）', () async {
    await EcommerceService.instance.enable();
    await DatabaseHelper.instance.insertEcommerceProducts(<EcommerceProduct>[
      EcommerceProduct.create(title: '测试商品', brand: '优衣库'),
    ]);
    expect(await DatabaseHelper.instance.countEcommerceProducts(), 1);

    final EcommerceSettings s = await EcommerceService.instance.disable();
    expect(s.isEnabled, isFalse);
    // 关闭默认保留商品数据。
    expect(await DatabaseHelper.instance.countEcommerceProducts(), 1);
  });

  test('hasBeenEnabledBefore：开启前 false，开启后 true', () async {
    expect(await EcommerceService.instance.hasBeenEnabledBefore(), isFalse);
    await EcommerceService.instance.enable();
    expect(await EcommerceService.instance.hasBeenEnabledBefore(), isTrue);
  });

  // ============================================================
  // 4. 品牌 / 品类偏好 JSON 往返
  // ============================================================
  test('偏好品牌/品类：保存后重载一致（JSON 往返）', () async {
    await EcommerceService.instance
        .setPreferredBrands(<String>['优衣库', '李宁']);
    await EcommerceService.instance
        .setPreferredCategories(<String>['上衣', '鞋靴']);
    final EcommerceSettings s = await EcommerceService.instance.load();
    expect(s.preferredBrands, <String>['优衣库', '李宁']);
    expect(s.preferredCategories, <String>['上衣', '鞋靴']);
  });

  // ============================================================
  // 5. 记录闸门：仅开启时记录
  // ============================================================
  test('记录闸门：关闭时 record 返回 false 且不落库；开启后正常记录', () async {
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;

    // 关闭（默认）→ 拒绝记录。
    expect(
      await analytics.record(
        eventType: kEcommerceEventImpression,
        productId: 'p1',
      ),
      isFalse,
    );
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 0);

    // 开启 → 记录三类事件。
    await EcommerceService.instance.enable();
    expect(
      await analytics.record(
        eventType: kEcommerceEventImpression,
        productId: 'p1',
        productTitle: '白T恤',
        category: '上衣',
      ),
      isTrue,
    );
    expect(
      await analytics.record(
        eventType: kEcommerceEventClick,
        productId: 'p1',
        category: '上衣',
      ),
      isTrue,
    );
    expect(
      await analytics.record(
        eventType: kEcommerceEventJump,
        productId: 'p2',
        category: '鞋靴',
      ),
      isTrue,
    );
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 3);

    // 非法事件类型拒绝。
    expect(
      await analytics.record(eventType: 'unknown', productId: 'p3'),
      isFalse,
    );

    // 关闭后再次记录 → 拒绝，且未上报数不变（停止记录）。
    await EcommerceService.instance.disable();
    expect(
      await analytics.record(
        eventType: kEcommerceEventImpression,
        productId: 'p9',
      ),
      isFalse,
    );
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 3);
  });

  // ============================================================
  // 6. 上报闸门：仅开启时上报
  // ============================================================
  test('上报闸门：关闭时不发送；开启后发送，成功才标记已上报并更新最近上报时间',
      () async {
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;
    await EcommerceService.instance.enable();
    await analytics.record(
      eventType: kEcommerceEventImpression,
      productId: 'p1',
      category: '上衣',
    );
    await analytics.record(
      eventType: kEcommerceEventClick,
      productId: 'p1',
      category: '上衣',
    );

    // 假传输层：记录调用次数与载荷，返回 true（模拟上报成功）。
    int calls = 0;
    Uri? lastUrl;
    EcommerceAnalyticsService.transport =
        (Uri url, Map<String, String> params) async {
      calls++;
      lastUrl = url;
      return true;
    };
    EcommerceAnalyticsService.reportEndpoint = 'https://cdn.example.test/report';

    final int reported = await analytics.reportPending();
    expect(reported, 2);
    expect(calls, 1);
    expect(lastUrl, isNotNull);
    // 成功 → 未上报清空，last_reported_at 更新。
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 0);
    final EcommerceSettings s = await EcommerceService.instance.load();
    expect(s.lastReportedAt, isNotEmpty);

    // 再报一次：无未上报事件 → 不发请求。
    final int second = await analytics.reportPending();
    expect(second, 0);
    expect(calls, 1);
  });

  test('上报失败：不改标记、不更新最近上报时间，下次可重试', () async {
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;
    await EcommerceService.instance.enable();
    await analytics.record(
      eventType: kEcommerceEventImpression,
      productId: 'p1',
    );

    EcommerceAnalyticsService.transport =
        (Uri url, Map<String, String> params) async => false;
    EcommerceAnalyticsService.reportEndpoint = 'https://cdn.example.test/report';

    expect(await analytics.reportPending(), 0);
    // 事件保留未上报；last_reported_at 仍为空。
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 1);
    expect((await EcommerceService.instance.load()).lastReportedAt, isEmpty);
  });

  test('关闭后未上报事件保留本地：reportPending 直接返回 0，不发送', () async {
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;
    await EcommerceService.instance.enable();
    await analytics.record(
      eventType: kEcommerceEventImpression,
      productId: 'p1',
    );

    // 配置好端点与成功传输（若关闭后仍发送，会立即消费掉事件）。
    int calls = 0;
    EcommerceAnalyticsService.transport =
        (Uri url, Map<String, String> params) async {
      calls++;
      return true;
    };
    EcommerceAnalyticsService.reportEndpoint = 'https://cdn.example.test/report';

    // 关闭 → 停止上报（事件保留本地）。
    await EcommerceService.instance.disable();
    expect(await analytics.reportPending(), 0);
    expect(calls, 0);
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 1);

    // 重新开启 → 继续上报未上报事件。
    await EcommerceService.instance.enable();
    expect(await analytics.reportPending(), 1);
    expect(calls, 1);
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 0);
  });

  test('未配置上报端点：默认不发送，事件保留本地', () async {
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;
    await EcommerceService.instance.enable();
    await analytics.record(
      eventType: kEcommerceEventImpression,
      productId: 'p1',
    );
    // reportEndpoint 保持默认（空）→ 不上报。
    expect(await analytics.reportPending(), 0);
    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 1);
  });

  // ============================================================
  // 7. 数据管理：清除商品 / 清除统计
  // ============================================================
  test('clearProductData：清空商品，设置（开关/偏好）保留', () async {
    await EcommerceService.instance.enable();
    await EcommerceService.instance
        .setPreferredBrands(<String>['优衣库']);
    await DatabaseHelper.instance.insertEcommerceProducts(<EcommerceProduct>[
      EcommerceProduct.create(title: '商品A', brand: '优衣库'),
      EcommerceProduct.create(title: '商品B', brand: '李宁'),
    ]);
    expect(await DatabaseHelper.instance.countEcommerceProducts(), 2);

    await EcommerceService.instance.clearProductData();

    expect(await DatabaseHelper.instance.countEcommerceProducts(), 0);
    final EcommerceSettings s = await EcommerceService.instance.load();
    // 设置保留：开关仍开、偏好仍在。
    expect(s.isEnabled, isTrue);
    expect(s.preferredBrands, <String>['优衣库']);
  });

  test('clearEvents：清空事件但不动商品与设置', () async {
    await EcommerceService.instance.enable();
    await DatabaseHelper.instance.insertEcommerceProducts(<EcommerceProduct>[
      EcommerceProduct.create(title: '商品A'),
    ]);
    final EcommerceAnalyticsService analytics =
        EcommerceAnalyticsService.instance;
    await analytics.record(
      eventType: kEcommerceEventImpression,
      productId: 'p1',
    );

    await EcommerceService.instance.clearEvents();

    expect(await DatabaseHelper.instance.countUnreportedEcommerceEvents(), 0);
    expect(await DatabaseHelper.instance.countEcommerceProducts(), 1);
    expect((await EcommerceService.instance.load()).isEnabled, isTrue);
  });

  // ============================================================
  // 8. 商品数据模型 + 批量入库
  // ============================================================
  test('商品批量入库与查询（含品牌/品类过滤）', () async {
    await DatabaseHelper.instance.insertEcommerceProducts(<EcommerceProduct>[
      EcommerceProduct.create(
        title: '白T恤',
        brand: '优衣库',
        category: '上衣',
        price: 79,
      ),
      EcommerceProduct.create(
        title: '跑鞋',
        brand: '李宁',
        category: '鞋靴',
        price: 299,
      ),
    ]);

    final List<EcommerceProduct> all =
        await DatabaseHelper.instance.getEcommerceProducts();
    expect(all.length, 2);

    final List<EcommerceProduct> brandFiltered =
        await DatabaseHelper.instance
            .getEcommerceProducts(brands: <String>['李宁']);
    expect(brandFiltered.length, 1);
    expect(brandFiltered.first.title, '跑鞋');

    final List<EcommerceProduct> catFiltered =
        await DatabaseHelper.instance
            .getEcommerceProducts(categories: <String>['上衣']);
    expect(catFiltered.length, 1);
    expect(catFiltered.first.brand, '优衣库');
  });
}
