import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'constants.dart';
import 'secure_key_storage.dart';
import '../models/ecommerce_event.dart';
import '../models/ecommerce_product.dart';
import '../models/ecommerce_settings.dart';
import '../models/laundry_batch.dart';
import '../models/location_history.dart';
import '../models/model_version.dart';
import '../models/temporary_location.dart';
import '../models/storage_furniture.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';

/// 获取数据库密码的回调类型，便于单元测试时注入固定密码。
typedef PasswordProvider = Future<String> Function();

/// 解析数据库文件路径的回调类型，便于单元测试时覆盖路径。
typedef DatabasePathProvider = Future<String> Function();

/// 本地加密数据库单例。
///
/// 所有数据库读写都集中在此处封装（符合项目规范：数据库操作统一在
/// database_helper.dart 中）。底层使用 SQLCipher 加密，密码由
/// [SecureKeyStorage] 从 Android Keystore / iOS Keychain 提供；数据库文件
/// 仅存在于应用沙盒内，不上传、不联网，满足本地隐私红线。
///
/// 同时提供：
/// - 类型化 CRUD：[UserProfile] / [WardrobeItem]
/// - 通用 CRUD：对任意表执行 insert/update/delete/getById/getAll/queryByFilter
/// - 事务 / 批量：runInTransaction、batchWrite、batchInsert（sqflite batch + 事务）
///
/// 所有查询均使用参数化占位符 `?`，杜绝 SQL 注入。
class DatabaseHelper {
  DatabaseHelper._();

  /// 全局唯一实例。
  static final DatabaseHelper instance = DatabaseHelper._();

  Database? _database;

  /// 密码提供方：默认从 Android Keystore / iOS Keychain 读取。
  /// 单元测试时替换为返回固定测试密码的闭包即可（见 database_helper_test.dart）。
  static PasswordProvider passwordProvider = SecureKeyStorage.getDatabasePassword;

  /// 路径提供方：默认落在应用沙盒 Documents 目录。
  static DatabasePathProvider pathProvider = _defaultPath;

  /// 默认路径：应用沙盒 Documents 下的 [kDatabaseName]。
  static Future<String> _defaultPath() async {
    final Directory dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, kDatabaseName);
  }

  /// 当前数据库文件路径。
  ///
  /// 仅供测试清理使用（如删除文件后重建），**切勿打印到日志**，以免泄露沙盒布局。
  static Future<String> get resolvedPath async => pathProvider();

  /// 获取（并在首次时打开）加密数据库实例。
  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _openDb();
    return _database!;
  }

  /// 测试可注入的数据库工厂覆盖；生产环境保持 null（走 sqflite_sqlcipher
  /// 的 MethodChannel 原生实现，SQLCipher 加密）。
  ///
  /// 单元测试注入 sqflite_common_ffi 的 [databaseFactoryFfi]，在宿主环境用
  /// 真实 sqlite 引擎验证 CRUD / 事务 / 参数化逻辑；加密链路在真机验证。
  static DatabaseFactory? factoryOverride;

  /// 当前生效的工厂：测试覆盖优先，否则使用 sqflite_sqlcipher 默认工厂。
  static DatabaseFactory get _factory => factoryOverride ?? databaseFactory;

  /// 测试/调试用：暴露当前生效的数据库工厂（供测试直接以旧版本号开库，
  /// 验证增量迁移路径）。生产代码无需调用。
  static DatabaseFactory get activeFactory => _factory;

  Future<Database> _openDb() async {
    final String path = await pathProvider();
    final String password = await passwordProvider();
    // SqlCipherOpenDatabaseOptions 携带 password 参数以启用 SQLCipher 加密。
    // 数据库文件仅存于沙盒内，不上传、不联网。
    return _factory.openDatabase(
      path,
      options: SqlCipherOpenDatabaseOptions(
        password: password,
        version: kDatabaseVersion,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
        onConfigure: (Database db) async {
          // 开启外键约束（后续表间关联时生效，当前表暂未声明 FK）。
          await db.execute('PRAGMA foreign_keys = ON');
        },
      ),
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    // 1) 用户档案：单用户（id = 1），聚焦身材与穿搭偏好；列表以 JSON 文本存储。
    await _createUserProfileTable(db);

    // 2) 衣橱单品：id 为 UUID（TEXT），聚焦衣橱管理字段（见 _createWardrobeItemsTable）。
    await _createWardrobeItemsTable(db);

    // 3) 推荐历史：每次生成的搭配组合与时间。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recommendation_history (
        id TEXT PRIMARY KEY,
        user_id INTEGER NOT NULL DEFAULT 1,
        title TEXT,
        occasion TEXT,
        items_json TEXT,
        reason TEXT,
        score REAL,
        created_at TEXT NOT NULL
      )
    ''');

    // 4) 用户偏好（细分于 user_profile 的穿搭偏好）。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_preferences (
        id INTEGER PRIMARY KEY,
        avoid_colors TEXT,
        favorite_brands TEXT,
        preferred_styles TEXT,
        season_weight TEXT,
        notification_enabled INTEGER NOT NULL DEFAULT 0,
        language TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 5) 趋势缓存：从公开 CDN 下载的趋势 JSON，仅本地读取、不上传。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS trend_cache (
        id TEXT PRIMARY KEY,
        source TEXT,
        category TEXT,
        content_json TEXT,
        fetched_at TEXT NOT NULL,
        expires_at TEXT
      )
    ''');

    // 6) 护理知识库：面料/洗涤/收纳等本地知识。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS care_knowledge (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        category TEXT,
        content TEXT,
        tags TEXT,
        updated_at TEXT NOT NULL
      )
    ''');

    // 7) 美妆产品。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS beauty_products (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        brand TEXT,
        category TEXT,
        shade TEXT,
        color_hex TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 8) 妆容规则：基于肤色/场合的搭配规则（rule_json 存储规则内容）。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS makeup_rules (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        skin_tone TEXT,
        occasion TEXT,
        rule_json TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 9) 多轮对话记忆（可选）。
    await db.execute('''
      CREATE TABLE IF NOT EXISTS chat_sessions (
        id TEXT PRIMARY KEY,
        title TEXT,
        messages_json TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 10) 衣橱常用筛选索引：加速「按分类 / 季节筛选」「仅看在柜/已丢失」
    //     以及列表排序（updated_at DESC），避免全表扫描。
    await _createWardrobeIndexes(db);

    // 11) 家具照片 + 分区标注（位置指引图片化）。
    await _createStorageFurnitureTable(db);
    await _createStorageZoneTable(db);

    // 12) 位置历史（整理衣服：批量移动 / 临时位置 / 洗后归位 / 重新布置）。
    await _createLocationHistoryTable(db);

    // 13) 临时位置（衣橱生命周期管理：语音「X先放Y」/ 归位提醒）。
    await _createTemporaryLocationTable(db);

    // 14) 电商推荐（统一开关）：设置 / 商品 / 事件三张表。
    //     仅当开关开启时才记录与上报；关闭即停止，未上报事件保留本地。
    await _createEcommerceTables(db);

    // 15) 模型版本记录（统一模型接口：设置页「当前模型」展示 / 更新回滚）。
    await _createModelVersionTable(db);

    // 16) 本地偏好键值表（v12：衣橱「标签兜底系统」的「我的常用标签库」等）。
    await _createLocalPreferencesTable(db);

    // 17) 洗衣/晾晒批次表（v14：衣橱生命周期管理的批次归集）。
    await _createLaundryBatchTable(db);

    // 18) 语音包购买记录表（v17：语音包商业化的本地解锁依据）。
    await _createPurchasedVoicePacksTable(db);

    // 19) 对话记录表（v18：用户 ↔ App 对话历史）。
    await _createConversationHistoryTable(db);
  }

  /// 建电商推荐三张表（统一开关）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用：
  /// - ecommerce_settings：单行（id=1）总开关 + 品牌/品类偏好 + 时间戳；
  ///   不再有独立 anonymous_reporting 字段，由 enabled 统一控制；
  /// - ecommerce_products：从公开 CDN 下载的商品数据（仅存本地）；
  /// - ecommerce_events：展示/点击/跳转事件（reported 标记是否已上报）。
  Future<void> _createEcommerceTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecommerce_settings (
        id INTEGER PRIMARY KEY,
        enabled INTEGER NOT NULL DEFAULT 0,
        preferred_brands TEXT NOT NULL DEFAULT '[]',
        preferred_categories TEXT NOT NULL DEFAULT '[]',
        last_updated TEXT NOT NULL DEFAULT '',
        enabled_at TEXT NOT NULL DEFAULT '',
        last_reported_at TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecommerce_products (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        brand TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        price REAL NOT NULL DEFAULT 0,
        image_url TEXT NOT NULL DEFAULT '',
        product_url TEXT NOT NULL DEFAULT '',
        downloaded_at TEXT NOT NULL DEFAULT ''
      )
    ''');
    // 按品类筛选商品（推荐引擎读取）加速。
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ecommerce_products_category '
      'ON ecommerce_products(category)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ecommerce_events (
        id TEXT PRIMARY KEY,
        event_type TEXT NOT NULL,
        product_id TEXT NOT NULL,
        product_title TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        reported INTEGER NOT NULL DEFAULT 0
      )
    ''');
    // 按上报状态 + 时间取「未上报事件」（上报扫描）加速。
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ecommerce_events_reported '
      'ON ecommerce_events(reported, created_at)',
    );
  }

  /// 建 location_history 表（单品位置变更记录）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用。
  ///
  /// 语义：当前位置 = 该单品**最新一条**记录的 to_zone_id；历史用于
  /// 找回衣物（最近在哪）与洗后归位（恢复非临时原位置）。
  Future<void> _createLocationHistoryTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS location_history (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        from_zone_id TEXT NOT NULL DEFAULT '',
        to_zone_id TEXT NOT NULL DEFAULT '',
        change_type TEXT NOT NULL DEFAULT 'move',
        changed_at TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT ''
      )
    ''');
    // 按单品查询历史时间线；按变更时间排序（最新在前）。
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_location_history_item '
      'ON location_history(item_id, changed_at DESC)',
    );
  }

  /// 建立 wardrobe_items 的常用筛选索引（幂等，可重复执行）。
  ///
  /// - idx_wardrobe_category：按分类筛选（衣橱分类 Tab / 推荐按品类取件）；
  /// - idx_wardrobe_season：按季节筛选（规则过滤当前季节）；
  /// - idx_wardrobe_active：按是否在柜筛选（丢失标记）；
  /// - idx_wardrobe_updated：按更新时间排序（列表 ORDER BY updated_at DESC）。
  Future<void> _createWardrobeIndexes(Database db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_category '
      'ON wardrobe_items(category)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_season '
      'ON wardrobe_items(season)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_active '
      'ON wardrobe_items(is_active)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_updated '
      'ON wardrobe_items(updated_at)',
    );
  }

  /// v9 -> v10 增量迁移：user_profile 增加 gender / birth_date 两列。
  ///
  /// 幂等且容错：表不存在时先建表（部分旧库 / 测试 fixture 可能只有部分表），
  /// 列已存在时跳过 ALTER，保证任何起点升级都安全、不丢数据。
  Future<void> _migrateUserProfileV10(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='user_profile'",
    );
    if (tables.isEmpty) {
      await _createUserProfileTable(db);
      return;
    }
    final List<Map<String, Object?>> cols =
        await db.rawQuery("PRAGMA table_info('user_profile')");
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('gender')) {
      await db.execute(
        "ALTER TABLE user_profile ADD COLUMN gender TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!existing.contains('birth_date')) {
      await db.execute(
        "ALTER TABLE user_profile ADD COLUMN birth_date TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  /// 建 user_profile 表（聚焦字段：身材尺寸 + 肤色/发型 + 风格/场合偏好）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用，避免建表 SQL 重复。
  Future<void> _createUserProfileTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_profile (
        id INTEGER PRIMARY KEY,
        height REAL,
        weight REAL,
        shoulder REAL,
        bust REAL,
        waist REAL,
        hip REAL,
        skin_tone TEXT NOT NULL DEFAULT 'warm',
        hair_style TEXT NOT NULL DEFAULT '',
        style_preferences TEXT,
        occasions TEXT,
        gender TEXT NOT NULL DEFAULT '',
        birth_date TEXT NOT NULL DEFAULT '',
        appellation TEXT NOT NULL DEFAULT '小主',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// 建 wardrobe_items 表（v3 聚焦衣橱管理字段）。
  ///
  /// 枚举字段存枚举码（category/fit/pattern/season），颜色与存放位置存中文；
  /// 穿着/洗涤次数为整数，is_active 标记是否在柜（0=已丢失）。
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用。
  Future<void> _createWardrobeItemsTable(Database db) async {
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
        style TEXT NOT NULL DEFAULT '',
        custom_tags TEXT NOT NULL DEFAULT '[]',
        ai_suggested_category TEXT NOT NULL DEFAULT '',
        is_ai_verified INTEGER NOT NULL DEFAULT 0,
        measurements TEXT NOT NULL DEFAULT '',
        image_path TEXT NOT NULL DEFAULT '',
        thumb_path TEXT NOT NULL DEFAULT '',
        standardized_image_path TEXT NOT NULL DEFAULT '',
        garment_skeleton TEXT,
        storage_room TEXT NOT NULL DEFAULT '',
        storage_furniture TEXT NOT NULL DEFAULT '',
        storage_zone TEXT NOT NULL DEFAULT '',
        storage_layer TEXT NOT NULL DEFAULT '',
        zone_id TEXT NOT NULL DEFAULT '',
        wear_count INTEGER NOT NULL DEFAULT 0,
        wash_count INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        status TEXT NOT NULL DEFAULT 'clean',
        last_worn_date TEXT NOT NULL DEFAULT '',
        batch_id TEXT NOT NULL DEFAULT '',
        status_changed_at TEXT NOT NULL DEFAULT '',
        image_hash TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// 建 temporary_location 表（临时位置 + 归位提醒）。
  ///
  /// 语义：单品被语音放到临时位置（如「沙发」「椅子上」）时插入一行，
  /// 记录其**原位置** from_zone_id（供归位精确恢复），并保存提醒时间
  /// remind_at 与是否已归位 is_returned。归位后置 is_returned=1 并取消通知。
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用（幂等）。
  Future<void> _createTemporaryLocationTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS temporary_location (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        temp_location_name TEXT NOT NULL DEFAULT '',
        from_zone_id TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        remind_at TEXT NOT NULL DEFAULT '',
        is_returned INTEGER NOT NULL DEFAULT 0
      )
    ''');
    // 按单品查询未归位临时位置（归位提醒 / 待整理列表）。
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_temporary_location_item '
      'ON temporary_location(item_id, is_returned)',
    );
  }

  /// 建 storage_furniture 表（家具照片：衣柜/鞋柜/抽屉柜）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用。
  Future<void> _createStorageFurnitureTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS storage_furniture (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'wardrobe',
        photo_path TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// 建 storage_zone 表（家具照片上的分区，归一化坐标 0..1）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用。
  Future<void> _createStorageZoneTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS storage_zone (
        id TEXT PRIMARY KEY,
        furniture_id TEXT NOT NULL,
        zone_name TEXT NOT NULL,
        zone_type TEXT NOT NULL DEFAULT 'shelf',
        x1 REAL NOT NULL DEFAULT 0,
        y1 REAL NOT NULL DEFAULT 0,
        x2 REAL NOT NULL DEFAULT 0,
        y2 REAL NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    // 按家具查询分区（标注页 / 位置指引 / 录入选分区）。
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_storage_zone_furniture '
      'ON storage_zone(furniture_id)',
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // v1 -> v2：user_profile 表结构精简为聚焦字段（身高/体重/肩宽/胸围/腰围/臀围、
    // 肤色、发型、风格、场合）。早期版本无真实用户数据，直接重建。
    if (oldVersion < 2) {
      await db.execute('DROP TABLE IF EXISTS user_profile');
      await _createUserProfileTable(db);
    }
    // v2 -> v3：wardrobe_items 表重构为衣橱管理聚焦字段（子分类/色值/版型/图案/
    // 季节、存放位置四字段、穿着/洗涤次数、丢失标记）。开发期无真实数据，直接重建。
    if (oldVersion < 3) {
      await db.execute('DROP TABLE IF EXISTS wardrobe_items');
      await _createWardrobeItemsTable(db);
    }
    // v3 -> v4：补齐常用筛选索引（旧库增量迁移，不重建表、不丢数据）。
    if (oldVersion < 4) {
      await _createWardrobeIndexes(db);
    }
    // v4 -> v5：wardrobe_items 增加 zone_id 列（分区关联），
    // 并新建 storage_furniture / storage_zone 表（位置指引图片化）。
    if (oldVersion < 5) {
      // 兼容旧库：ALWAYS 增量加列（不重建表、不丢数据）。
      final List<Map<String, Object?>> cols = await db.rawQuery(
        "PRAGMA table_info('wardrobe_items')",
      );
      final bool hasZoneId =
          cols.any((Map<String, Object?> c) => c['name'] == 'zone_id');
      if (!hasZoneId) {
        await db.execute(
          "ALTER TABLE wardrobe_items ADD COLUMN zone_id TEXT NOT NULL DEFAULT ''",
        );
      }
      await _createStorageFurnitureTable(db);
      await _createStorageZoneTable(db);
    }
    // v5 -> v6：新建 location_history 表（整理衣服位置动态管理）。
    // 增量建表（IF NOT EXISTS 幂等），不重建表、不丢数据。
    if (oldVersion < 6) {
      await _createLocationHistoryTable(db);
    }
    // v6 -> v7：衣橱生命周期管理——
    // 1) wardrobe_items 增量加 status / last_worn_date / image_hash 三列；
    // 2) 新建 temporary_location 表。
    // 均为增量（ALTER / IF NOT EXISTS 幂等），不重建表、不丢数据。
    if (oldVersion < 7) {
      final List<Map<String, Object?>> cols = await db.rawQuery(
        "PRAGMA table_info('wardrobe_items')",
      );
      final Set<String> existing =
          cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
      if (!existing.contains('status')) {
        await db.execute(
          "ALTER TABLE wardrobe_items ADD COLUMN status TEXT NOT NULL DEFAULT 'clean'",
        );
      }
      if (!existing.contains('last_worn_date')) {
        await db.execute(
          "ALTER TABLE wardrobe_items ADD COLUMN last_worn_date TEXT NOT NULL DEFAULT ''",
        );
      }
      if (!existing.contains('image_hash')) {
        await db.execute(
          "ALTER TABLE wardrobe_items ADD COLUMN image_hash TEXT NOT NULL DEFAULT ''",
        );
      }
      await _createTemporaryLocationTable(db);
    }
    // v7 -> v8：电商推荐统一开关——新建 ecommerce_settings /
    // ecommerce_products / ecommerce_events 三张表（IF NOT EXISTS 幂等），
    // 不重建表、不丢数据。旧库无电商表，无字段迁移。
    if (oldVersion < 8) {
      await _createEcommerceTables(db);
    }
    // v8 -> v9：模型版本记录——新建 model_versions 表（IF NOT EXISTS 幂等），
    // 不重建表、不丢数据。旧库无此表，无字段迁移。
    if (oldVersion < 9) {
      await _createModelVersionTable(db);
    }
    // v9 -> v10：LLM 推荐 Prompt 的 [PROFILE] 段需要性别与年龄——
    // user_profile 增量加 gender / birth_date 两列（ALTER，不重建表、不丢数据）。
    // 表缺失时（如仅有部分表的旧库）先建表，保证迁移幂等不报错。
    if (oldVersion < 10) {
      await _migrateUserProfileV10(db);
    }
    // v10 -> v11：model_versions 主键由单列 model_type 改为复合
    // (model_type, file_path)，以支持同类型多版本共存（下载/自训练历史 +
    // 回滚）。重建表并保留已有数据。
    if (oldVersion < 11) {
      await _migrateModelVersionV11(db);
    }
    // v11 -> v12：衣橱「标签兜底系统」——
    // 1) wardrobe_items 增量加 style / custom_tags / ai_suggested_category /
    //    is_ai_verified 四列（ALTER，不重建表、不丢数据）；
    // 2) 新建 local_preferences 键值表（「我的常用标签库」等本地偏好）。
    if (oldVersion < 12) {
      await _migrateWardrobeTagsV12(db);
      await _createLocalPreferencesTable(db);
    }
    // v12 -> v13：参数化试穿预览——
    // wardrobe_items 增量加 measurements（衣物尺寸 JSON）与
    // standardized_image_path（标准化白底图路径）两列。
    if (oldVersion < 13) {
      await _migrateWardrobeMeasurementsV13(db);
    }
    // v13 -> v14：衣橱生命周期管理——
    // 1) wardrobe_items 增量加 batch_id（洗衣批次）与 status_changed_at（状态
    //    变更时间）两列，并把非 clean 旧数据的状态变更时间回填为 updated_at；
    // 2) 新建 laundry_batch 表（洗衣/晾晒批次）。
    if (oldVersion < 14) {
      await _migrateLifecycleV14(db);
      await _createLaundryBatchTable(db);
    }
    // v14 -> v15：AI 对用户的称呼——user_profile 增量加 appellation 列。
    // 表缺失时先建表（部分旧库 / 测试 fixture 可能只有部分表），列已存在跳过，
    // 保证任何起点升级都安全、不丢数据。
    if (oldVersion < 15) {
      await _migrateUserProfileAppellationV15(db);
    }
    // v15 -> v16：服装标准化——wardrobe_items 增量加 garment_skeleton 列
    // （TEXT/JSON，衣物骨架关键点）。表缺失时跳过（避免极简模拟库迁移报错），
    // 列已存在时跳过 ALTER，保证任何起点升级都安全、不丢数据。
    if (oldVersion < 16) {
      await _migrateGarmentSkeletonV16(db);
    }
    // v16 -> v17：语音包商业化——新建 purchased_voice_packs 购买记录表
    //（CREATE TABLE IF NOT EXISTS 幂等，极简模拟库 / 任意起点升级均安全）。
    if (oldVersion < 17) {
      await _createPurchasedVoicePacksTable(db);
    }
    // v17 -> v18：对话记录——新建 conversation_history 表
    //（CREATE TABLE IF NOT EXISTS 幂等，任意起点升级均安全）。
    if (oldVersion < 18) {
      await _createConversationHistoryTable(db);
    }
    // 后续版本在此按 oldVersion 分支继续追加迁移（如 ALTER TABLE / 建新表）。
  }

  /// v14 -> v15 增量迁移：user_profile 增加 appellation 列（AI 对用户的称呼）。
  ///
  /// 幂等且容错：表不存在时先建表（部分旧库可能无此表），列已存在时跳过
  /// ALTER，保证任何起点升级都安全、不丢数据。
  Future<void> _migrateUserProfileAppellationV15(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='user_profile'",
    );
    if (tables.isEmpty) {
      await _createUserProfileTable(db);
      return;
    }
    final List<Map<String, Object?>> cols =
        await db.rawQuery("PRAGMA table_info('user_profile')");
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('appellation')) {
      await db.execute(
        "ALTER TABLE user_profile ADD COLUMN appellation TEXT NOT NULL DEFAULT '小主'",
      );
    }
  }

  /// v15 -> v16 增量迁移：wardrobe_items 增加 garment_skeleton 列（衣物骨架
  /// 关键点的 JSON 序列化，供试穿预览网格变形复用）。
  ///
  /// 幂等且容错：表不存在时直接跳过（部分旧库 / 极简模拟库可能无此表，避免
  /// 迁移报错）；列已存在时跳过 ALTER；保证任何起点升级都安全、不丢数据。
  Future<void> _migrateGarmentSkeletonV16(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='wardrobe_items'",
    );
    if (tables.isEmpty) return;
    final List<Map<String, Object?>> cols =
        await db.rawQuery("PRAGMA table_info('wardrobe_items')");
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('garment_skeleton')) {
      await db.execute(
        'ALTER TABLE wardrobe_items ADD COLUMN garment_skeleton TEXT',
      );
    }
  }

  /// v11 -> v12：wardrobe_items 增量加标签相关四列。
  ///
  /// 幂等且容错：列已存在时跳过 ALTER；表不存在时直接跳过（避免极简模拟库
  /// 迁移报错，真实升级库 wardrobe_items 自 v2 起必存在，会正常加列）。
  Future<void> _migrateWardrobeTagsV12(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='wardrobe_items'",
    );
    if (tables.isEmpty) return;
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('style')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN style TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!existing.contains('custom_tags')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN custom_tags TEXT NOT NULL DEFAULT '[]'",
      );
    }
    if (!existing.contains('ai_suggested_category')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN ai_suggested_category TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!existing.contains('is_ai_verified')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN is_ai_verified INTEGER NOT NULL DEFAULT 0",
      );
    }
  }

  /// v12 -> v13：wardrobe_items 增量加试穿相关两列。
  ///
  /// 幂等且容错：列已存在时跳过 ALTER；表不存在时直接跳过（避免极简模拟库
  /// 迁移报错，真实升级库 wardrobe_items 自 v2 起必存在，会正常加列）。
  Future<void> _migrateWardrobeMeasurementsV13(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='wardrobe_items'",
    );
    if (tables.isEmpty) return;
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('measurements')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN measurements TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!existing.contains('standardized_image_path')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN standardized_image_path TEXT NOT NULL DEFAULT ''",
      );
    }
  }

  /// v13 -> v14：wardrobe_items 增量加生命周期两列。
  ///
  /// 幂等且容错：列已存在时跳过 ALTER；表不存在时直接跳过（避免极简模拟库
  /// 迁移报错，真实升级库 wardrobe_items 自 v2 起必存在，会正常加列）。
  /// 加列后把非 clean 旧数据的 status_changed_at 回填为 updated_at，
  /// 保证「最近一次状态变更时间」语义对存量数据成立。
  Future<void> _migrateLifecycleV14(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' "
      "AND name='wardrobe_items'",
    );
    if (tables.isEmpty) return;
    final List<Map<String, Object?>> cols = await db.rawQuery(
      "PRAGMA table_info('wardrobe_items')",
    );
    final Set<String> existing =
        cols.map((Map<String, Object?> c) => c['name'] as String).toSet();
    if (!existing.contains('batch_id')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN batch_id TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!existing.contains('status_changed_at')) {
      await db.execute(
        "ALTER TABLE wardrobe_items ADD COLUMN status_changed_at TEXT NOT NULL DEFAULT ''",
      );
      // 回填需 updated_at 列存在（极简模拟库可能没有该列，跳过不报错）。
      if (existing.contains('updated_at')) {
        await db.rawUpdate(
          "UPDATE wardrobe_items SET status_changed_at = updated_at "
          "WHERE status_changed_at = '' AND status != ?",
          <Object?>[kStatusClean],
        );
      }
    }
  }

  /// 建 laundry_batch 表（洗衣 / 晾晒批次）。
  ///
  /// 语义：一批衣物进入「洗涤中」时建 wash 批次，晾晒时升级/新增 dry 批次；
  /// 单品通过 wardrobe_items.batch_id 关联。抽为独立方法供 [_onCreate] 与
  /// [_onUpgrade] 复用（幂等，IF NOT EXISTS）。
  Future<void> _createLaundryBatchTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS laundry_batch (
        id TEXT PRIMARY KEY,
        batch_type TEXT NOT NULL DEFAULT 'wash',
        created_at TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT ''
      )
    ''');
  }

  /// 建 purchased_voice_packs 表（v17：语音包购买记录）。
  ///
  /// 语义：一条记录 = 一个语音包的有效解锁凭证（**仅存本地沙盒**，不上传）。
  /// - pack_id 唯一：同一包重复购买 / 恢复购买走 upsert 覆盖；
  /// - purchase_type：'iap'（应用内购买）/' redeem'（兑换码）；
  /// - order_id：渠道订单号（模拟网关为本地生成，正式渠道为商店订单）。
  /// 抽为独立方法供 [_onCreate] 与 [_onUpgrade] 复用（幂等，IF NOT EXISTS）。
  Future<void> _createPurchasedVoicePacksTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchased_voice_packs (
        id TEXT PRIMARY KEY,
        pack_id TEXT NOT NULL UNIQUE,
        purchase_type TEXT NOT NULL DEFAULT 'iap',
        order_id TEXT NOT NULL DEFAULT '',
        price REAL NOT NULL DEFAULT 0,
        purchase_time TEXT NOT NULL
      )
    ''');
  }

  /// 建对话记录表（v18）：用户 ↔ App 的每一轮对话，纯本地、零网络。
  Future<void> _createConversationHistoryTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conversation_history (
        id TEXT PRIMARY KEY,
        role TEXT NOT NULL DEFAULT 'user',
        text TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_conversation_created_at '
      'ON conversation_history (created_at)',
    );
  }

  // -------------------- 语音包购买记录（类型化 CRUD） --------------------

  /// 某语音包是否已购买（本地解锁判定）。
  Future<bool> isVoicePackPurchased(String packId) async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.query(
      'purchased_voice_packs',
      where: 'pack_id = ?',
      whereArgs: <Object?>[packId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// 写入 / 覆盖某语音包的购买记录（pack_id 唯一，upsert）。
  Future<void> upsertVoicePackPurchase({
    required String packId,
    required String purchaseType,
    String orderId = '',
    double price = 0,
  }) async {
    final Database db = await database;
    await db.insert(
      'purchased_voice_packs',
      <String, Object?>{
        'id': const Uuid().v4(),
        'pack_id': packId,
        'purchase_type': purchaseType,
        'order_id': orderId,
        'price': price,
        'purchase_time': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 全部购买记录（按购买时间倒序，最新在前）。
  Future<List<Map<String, Object?>>> listVoicePackPurchases() async {
    final Database db = await database;
    return db.query(
      'purchased_voice_packs',
      orderBy: 'purchase_time DESC',
    );
  }

  /// 撤销某语音包的购买记录（退款 / 测试清理）。返回是否删除了记录。
  Future<bool> revokeVoicePackPurchase(String packId) async {
    final Database db = await database;
    final int n = await db.delete(
      'purchased_voice_packs',
      where: 'pack_id = ?',
      whereArgs: <Object?>[packId],
    );
    return n > 0;
  }

  // -------------------- 洗衣批次（类型化 CRUD） --------------------

  /// 新建洗衣/晾晒批次并写入库，返回批次对象。
  Future<LaundryBatch> createLaundryBatch({
    String batchType = LaundryBatchType.wash,
    String note = '',
  }) async {
    final LaundryBatch batch = LaundryBatch.create(
      batchType: batchType,
      note: note,
    );
    final Database db = await database;
    await db.insert('laundry_batch', batch.toMap());
    return batch;
  }

  /// 全部洗衣批次（按创建时间倒序，最新在前）。
  Future<List<LaundryBatch>> listLaundryBatches() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'laundry_batch',
      orderBy: 'created_at DESC',
    );
    return maps.map(LaundryBatch.fromMap).toList();
  }

  /// 按 id 查批次；不存在返回 null。
  Future<LaundryBatch?> getLaundryBatch(String id) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'laundry_batch',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return LaundryBatch.fromMap(maps.first);
  }

  /// 删除批次：先清空关联单品的 batch_id，再删批次行（事务）。
  Future<void> deleteLaundryBatch(String id) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.update(
        'wardrobe_items',
        <String, Object?>{'batch_id': ''},
        where: 'batch_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete(
        'laundry_batch',
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  /// 发起洗衣批次：建批次记录并原子地把指定单品关联到该批次。
  ///
  /// 在单个事务内完成：写入 [laundry_batch] 批次行，并把 [itemIds] 对应单品的
  /// `batch_id` 写回，同时置生命周期状态为洗涤中、写入 `status_changed_at`。
  /// 返回新建批次的 id。空 [itemIds] 仅建批次、不关联任何单品，仍返回 id。
  ///
  /// 注：审计期望此处写 `status='laundry'`，但当前 schema / 常量中并不存在
  /// `laundry` 状态——该值会使单品脱离既有的 washing→drying→clean 链路而“悬空”，
  /// 后续「晾起来 / 收起来」无法接续。故复用 [kStatusWashing] 保持生命周期连贯，
  /// 同时完成 batch_id 关联（本修复核心）。[batchType] 默认为 wash，烘干预留 dry。
  Future<String> startLaundryBatch(
    List<String> itemIds, {
    String batchType = LaundryBatchType.wash,
    String note = '',
  }) async {
    final LaundryBatch batch = await createLaundryBatch(
      batchType: batchType,
      note: note,
    );
    if (itemIds.isEmpty) return batch.id;
    final DateTime now = DateTime.now();
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      for (final String id in itemIds) {
        await txn.update(
          'wardrobe_items',
          <String, Object?>{
            'batch_id': batch.id,
            'status': kStatusWashing,
            'status_changed_at': now.toIso8601String(),
            'updated_at': now.toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
      }
    });
    return batch.id;
  }

  /// 建 local_preferences 键值表（通用本地偏好；当前用于「我的常用标签库」）。
  ///
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用（幂等）。
  Future<void> _createLocalPreferencesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS local_preferences (
        id TEXT PRIMARY KEY,
        value TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// v10 -> v11：model_versions 复合主键迁移。
  ///
  /// 旧表以 model_type 为单列主键（每类型仅一行），改为 (model_type, file_path)
  /// 复合主键前需重建表。采用「改名旧表 → 建新表 → 回填数据 → 删旧表」，
  /// 保留已有版本记录（旧库每类型至多一行，无冲突）。
  Future<void> _migrateModelVersionV11(Database db) async {
    final List<Map<String, Object?>> tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='model_versions'",
    );
    if (tables.isEmpty) {
      await _createModelVersionTable(db);
      return;
    }
    await db.execute('ALTER TABLE model_versions RENAME TO model_versions_old');
    await _createModelVersionTable(db);
    await db.execute('''
      INSERT OR REPLACE INTO model_versions
        (model_type, version_label, display_name, file_name, file_path,
         md5, source, params_json, updated_at, is_active)
      SELECT model_type, version_label, display_name, file_name, file_path,
             md5, source, params_json, updated_at, is_active
      FROM model_versions_old
    ''');
    await db.execute('DROP TABLE model_versions_old');
  }

  /// 建 model_versions 表（模型版本记录）。
  ///
  /// 语义：复合主键 (model_type, file_path)，同类型可保留多行（当前生效 +
  /// 历史版本），便于下载更新 / 自训练替换 / 回滚追溯；
  /// [upsertModelVersion] 写入新行时自动将同类型其余行置为历史。
  /// 抽出为独立方法，供 [_onCreate] 与 [_onUpgrade] 复用（幂等）。
  Future<void> _createModelVersionTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS model_versions (
        model_type TEXT NOT NULL,
        version_label TEXT NOT NULL DEFAULT '',
        display_name TEXT NOT NULL DEFAULT '',
        file_name TEXT NOT NULL DEFAULT '',
        file_path TEXT NOT NULL DEFAULT '',
        md5 TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'preset',
        params_json TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (model_type, file_path)
      )
    ''');
  }

  // -------------------- 通用 CRUD（参数化，防注入） --------------------

  /// 插入一行；主键冲突时覆盖（upsert）。
  Future<int> insert(String table, Map<String, Object?> row) async {
    final Database db = await database;
    return db.insert(
      table,
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 按主键列更新一行。
  ///
  /// [idColumn] 为受信任的列名（代码常量，非外部输入），[id] 为参数化值。
  Future<int> update(
    String table,
    Map<String, Object?> row,
    String idColumn,
    Object id,
  ) async {
    final Database db = await database;
    return db.update(
      table,
      row,
      where: '$idColumn = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 删除行；可带 [where] 条件（参数化）。删除整表时省略 [where]。
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final Database db = await database;
    return db.delete(table, where: where, whereArgs: whereArgs);
  }

  /// 按主键查询单行；不存在返回 null。
  Future<Map<String, Object?>?> getById(
    String table,
    String idColumn,
    Object id,
  ) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      table,
      where: '$idColumn = ?',
      whereArgs: <Object?>[id],
    );
    return maps.isEmpty ? null : maps.first;
  }

  /// 查询整表（可指定 [orderBy]，如 'updated_at DESC'）。
  Future<List<Map<String, Object?>>> getAll(
    String table, {
    String? orderBy,
  }) async {
    final Database db = await database;
    return db.query(table, orderBy: orderBy);
  }

  /// 按条件过滤查询（参数化 [where] + [whereArgs]，杜绝注入）。
  Future<List<Map<String, Object?>>> queryByFilter(
    String table, {
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
  }) async {
    final Database db = await database;
    return db.query(
      table,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
    );
  }

  // -------------------- 事务 / 批量 --------------------

  /// 在事务中执行一组操作，全部成功才提交，任一异常则整体回滚。
  Future<T> runInTransaction<T>(
      Future<T> Function(Transaction txn) action) async {
    final Database db = await database;
    return db.transaction<T>(action);
  }

  /// 批量写入（insert/update/delete 均可），一次性提交，保证原子性并提升性能。
  Future<void> batchWrite(void Function(Batch batch) builder) async {
    final Database db = await database;
    final Batch batch = db.batch();
    builder(batch);
    await batch.commit(noResult: true);
  }

  /// 批量插入同一张表的多个行（主键冲突时覆盖）。
  Future<void> batchInsert(
    String table,
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return;
    await batchWrite((Batch batch) {
      for (final Map<String, Object?> row in rows) {
        batch.insert(
          table,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  // -------------------- 用户档案（类型化） --------------------

  /// 读取用户档案；若不存在则返回默认档案（id = 1）。
  Future<UserProfile> getUserProfile() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'user_profile',
      where: 'id = ?',
      whereArgs: <Object?>[kSingleUserId],
    );
    if (maps.isEmpty) return UserProfile.initial();
    return UserProfile.fromMap(maps.first);
  }

  /// 保存（覆盖）用户档案。以 id = 1 唯一存储。
  Future<void> saveUserProfile(UserProfile profile) async {
    final Database db = await database;
    final UserProfile toSave = profile.copyWith(updatedAt: DateTime.now());
    await db.insert(
      'user_profile',
      toSave.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // -------------------- 衣橱单品（类型化） --------------------

  /// 读取全部衣橱单品（按更新时间倒序）。
  Future<List<WardrobeItem>> getAllItems() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'wardrobe_items',
      orderBy: 'updated_at DESC',
    );
    return maps.map(WardrobeItem.fromMap).toList();
  }

  /// 按条件筛选衣橱单品（**走索引，避免全表扫描**）。
  ///
  /// 通过参数化 [where] 组合 category / season / is_active 筛选（对应
  /// idx_wardrobe_category / idx_wardrobe_season / idx_wardrobe_active），
  /// 可选 [search] 按名称 / 颜色 / 色值做 LIKE 匹配（已转义通配符），
  /// 结果按 updated_at DESC 返回。所有条件参数化，杜绝注入。
  ///
  /// 用于衣橱列表的 DB 侧筛选与推荐前候选预筛；与内存过滤互补。
  Future<List<WardrobeItem>> queryWardrobe({
    String? category,
    String? season,
    bool? isActive,
    String? search,
  }) async {
    final Database db = await database;
    final List<String> clauses = <String>[];
    final List<Object?> args = <Object?>[];

    if (category != null && category.isNotEmpty) {
      clauses.add('category = ?');
      args.add(category);
    }
    if (season != null && season.isNotEmpty) {
      clauses.add('season = ?');
      args.add(season);
    }
    if (isActive != null) {
      clauses.add('is_active = ?');
      args.add(isActive ? 1 : 0);
    }
    if (search != null && search.trim().isNotEmpty) {
      // 转义 LIKE 通配符（% _ \），用 ~ 作 ESCAPE，避免用户输入被当作通配。
      final String safe =
          search.trim().replaceAllMapped(RegExp(r'[%_~]'), (Match m) => '~${m[0]}');
      final String like = '%$safe%';
      clauses.add("(name LIKE ? ESCAPE '~' OR color LIKE ? ESCAPE '~' "
          "OR color_hex LIKE ? ESCAPE '~')");
      args.addAll(<Object?>[like, like, like]);
    }

    final List<Map<String, Object?>> maps = await db.query(
      'wardrobe_items',
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args,
      orderBy: 'updated_at DESC',
    );
    return maps.map(WardrobeItem.fromMap).toList();
  }

  /// 按 id 读取单品；不存在返回 null。
  Future<WardrobeItem?> getItem(String id) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    if (maps.isEmpty) return null;
    return WardrobeItem.fromMap(maps.first);
  }

  /// 新增单品。
  Future<void> insertItem(WardrobeItem item) async {
    final Database db = await database;
    await db.insert(
      'wardrobe_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 更新单品。
  Future<void> updateItem(WardrobeItem item) async {
    final Database db = await database;
    await db.update(
      'wardrobe_items',
      item.copyWith(updatedAt: DateTime.now()).toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[item.id],
    );
  }

  /// 仅更新单品的部分字段（不触碰 image_path / thumb_path）。
  ///
  /// 供「语音整理」等轻量维护使用：只改位置（storage_* / zone_id）或状态
  /// （wear_count / wash_count / is_active），保留原图与缩略图不变。始终刷新
  /// updated_at，保证列表排序与增量同步正确。
  Future<void> updateItemFields(String id, Map<String, Object?> fields) async {
    final Map<String, Object?> safe = <String, Object?>{
      for (final MapEntry<String, Object?> e in fields.entries)
        if (e.key != 'image_path' && e.key != 'thumb_path') e.key: e.value,
    };
    if (safe.isEmpty) return;
    safe['updated_at'] = DateTime.now().toIso8601String();
    final Database db = await database;
    await db.update(
      'wardrobe_items',
      safe,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 删除单品。
  Future<void> deleteItem(String id) async {
    final Database db = await database;
    await db.delete(
      'wardrobe_items',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  // -------------------- 家具与分区（类型化） --------------------

  /// 读取全部家具（按更新时间倒序）。
  Future<List<StorageFurniture>> getAllFurniture() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'storage_furniture',
      orderBy: 'updated_at DESC',
    );
    return maps.map(StorageFurniture.fromMap).toList();
  }

  /// 按 id 读取家具；不存在返回 null。
  Future<StorageFurniture?> getFurniture(String id) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'storage_furniture',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    if (maps.isEmpty) return null;
    return StorageFurniture.fromMap(maps.first);
  }

  /// 新增家具（主键冲突覆盖）。
  Future<void> insertFurniture(StorageFurniture furniture) async {
    final Database db = await database;
    await db.insert(
      'storage_furniture',
      furniture.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 更新家具（自动刷新 updated_at）。
  Future<void> updateFurniture(StorageFurniture furniture) async {
    final Database db = await database;
    await db.update(
      'storage_furniture',
      furniture.copyWith(updatedAt: DateTime.now()).toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[furniture.id],
    );
  }

  /// 删除家具及其全部分区（级联清理）。
  Future<void> deleteFurniture(String id) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'storage_zone',
        where: 'furniture_id = ?',
        whereArgs: <Object?>[id],
      );
      await txn.delete(
        'storage_furniture',
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
    });
  }

  /// 读取某家具的全部分区（按 sort_order 升序）。
  Future<List<StorageZone>> getZonesForFurniture(String furnitureId) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'storage_zone',
      where: 'furniture_id = ?',
      whereArgs: <Object?>[furnitureId],
      orderBy: 'sort_order ASC',
    );
    return maps.map(StorageZone.fromMap).toList();
  }

  /// 读取单个分区；不存在返回 null。
  Future<StorageZone?> getZone(String id) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'storage_zone',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
    if (maps.isEmpty) return null;
    return StorageZone.fromMap(maps.first);
  }

  /// 新增/覆盖分区。
  Future<void> insertZone(StorageZone zone) async {
    final Database db = await database;
    await db.insert(
      'storage_zone',
      zone.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 更新分区（自动刷新 updated_at）。
  Future<void> updateZone(StorageZone zone) async {
    final Database db = await database;
    await db.update(
      'storage_zone',
      zone.copyWith(updatedAt: DateTime.now()).toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[zone.id],
    );
  }

  /// 删除分区。
  Future<void> deleteZone(String id) async {
    final Database db = await database;
    await db.delete(
      'storage_zone',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 整体替换某家具的全部分区（先删后插，事务保证原子性）。
  /// 用于分区标注页保存：以 [zones]（已按 sort_order 排序）为准。
  Future<void> replaceZones(String furnitureId, List<StorageZone> zones) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'storage_zone',
        where: 'furniture_id = ?',
        whereArgs: <Object?>[furnitureId],
      );
      for (final StorageZone z in zones) {
        await txn.insert(
          'storage_zone',
          z.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  // -------------------- 位置历史（类型化） --------------------

  /// 新增一条位置变更记录。
  Future<void> insertLocationHistory(LocationHistory history) async {
    final Database db = await database;
    await db.insert(
      'location_history',
      history.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 批量写入位置变更记录（与单品位置批量更新同事务，见 LocationService）。
  Future<void> batchInsertLocationHistory(
    List<LocationHistory> histories,
  ) async {
    if (histories.isEmpty) return;
    await batchInsert(
      'location_history',
      histories.map((LocationHistory h) => h.toMap()).toList(),
    );
  }

  /// 按单品查询位置历史（按变更时间倒序，最新在前）。
  Future<List<LocationHistory>> getLocationHistoryForItem(
    String itemId,
  ) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'location_history',
      where: 'item_id = ?',
      whereArgs: <Object?>[itemId],
      orderBy: 'changed_at DESC',
    );
    return maps.map(LocationHistory.fromMap).toList();
  }

  /// 按单品查询**最新一条**位置记录；无记录返回 null。
  Future<LocationHistory?> getLatestLocationHistory(String itemId) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'location_history',
      where: 'item_id = ?',
      whereArgs: <Object?>[itemId],
      orderBy: 'changed_at DESC',
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return LocationHistory.fromMap(maps.first);
  }

  /// 批量查询全部单品的**最新一条**位置记录（item_id → 记录）。
  ///
  /// 供「重新布置」的智能预判：根据最近一次位置历史推荐该单品现在所在的
  /// 分区，把人工确认成本降到最低。单条 SQL GROUP BY，避免 N 次查询。
  Future<Map<String, LocationHistory>> latestLocationHistoryByItems() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.rawQuery('''
      SELECT h.* FROM location_history h
      JOIN (
        SELECT item_id, MAX(changed_at) AS max_at
        FROM location_history
        GROUP BY item_id
      ) m ON h.item_id = m.item_id AND h.changed_at = m.max_at
    ''');
    return <String, LocationHistory>{
      for (final Map<String, Object?> m in maps)
        m['item_id'] as String: LocationHistory.fromMap(m),
    };
  }

  /// 查询全部位置历史（按变更时间倒序），供诊断 / 未来全量分析。
  Future<List<LocationHistory>> getAllLocationHistory() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'location_history',
      orderBy: 'changed_at DESC',
    );
    return maps.map(LocationHistory.fromMap).toList();
  }

  /// 删除某单品的全部位置历史（单品删除时级联清理）。
  Future<void> deleteLocationHistoryForItem(String itemId) async {
    final Database db = await database;
    await db.delete(
      'location_history',
      where: 'item_id = ?',
      whereArgs: <Object?>[itemId],
    );
  }

  // -------------------- 临时位置（类型化） --------------------

  /// 写入一条临时位置记录（主键冲突覆盖）。
  Future<void> insertTemporaryLocation(TemporaryLocation record) async {
    final Database db = await database;
    await db.insert(
      'temporary_location',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 查询全部**未归位**的临时位置记录（按创建时间倒序，最新在前）。
  Future<List<TemporaryLocation>> getActiveTemporaryLocations() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'temporary_location',
      where: 'is_returned = ?',
      whereArgs: <Object?>[0],
      orderBy: 'created_at DESC',
    );
    return maps.map(TemporaryLocation.fromMap).toList();
  }

  /// 查询某单品**当前未归位**的临时位置记录；无则返回 null。
  Future<TemporaryLocation?> getActiveTemporaryLocationForItem(
    String itemId,
  ) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'temporary_location',
      where: 'item_id = ? AND is_returned = ?',
      whereArgs: <Object?>[itemId, 0],
      limit: 1,
    );
    return maps.isEmpty ? null : TemporaryLocation.fromMap(maps.first);
  }

  /// 标记某条临时位置记录为已归位（is_returned=1）。
  Future<void> markTemporaryLocationReturned(String recordId) async {
    final Database db = await database;
    await db.update(
      'temporary_location',
      <String, Object?>{'is_returned': 1},
      where: 'id = ?',
      whereArgs: <Object?>[recordId],
    );
  }

  /// 删除某单品的全部临时位置记录（单品删除时级联清理）。
  Future<void> deleteTemporaryLocationsForItem(String itemId) async {
    final Database db = await database;
    await db.delete(
      'temporary_location',
      where: 'item_id = ?',
      whereArgs: <Object?>[itemId],
    );
  }

  /// 删除某单品（含其位置历史与临时位置记录），用于彻底清理。
  Future<void> deleteItemCascade(String itemId) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.delete(
        'location_history',
        where: 'item_id = ?',
        whereArgs: <Object?>[itemId],
      );
      await txn.delete(
        'temporary_location',
        where: 'item_id = ?',
        whereArgs: <Object?>[itemId],
      );
      await txn.delete(
        'wardrobe_items',
        where: 'id = ?',
        whereArgs: <Object?>[itemId],
      );
    });
  }

  // -------------------- 电商推荐（类型化） --------------------

  /// 读取电商推荐设置；无记录时返回默认（关闭）并写入默认行。
  Future<EcommerceSettings> getEcommerceSettings() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'ecommerce_settings',
      where: 'id = ?',
      whereArgs: <Object?>[EcommerceSettings.kRowId],
      limit: 1,
    );
    if (maps.isEmpty) {
      const EcommerceSettings defaults = EcommerceSettings();
      await db.insert(
        'ecommerce_settings',
        defaults.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return defaults;
    }
    return EcommerceSettings.fromMap(maps.first);
  }

  /// 保存电商推荐设置（单行 upsert）。
  Future<void> saveEcommerceSettings(EcommerceSettings settings) async {
    final Database db = await database;
    await db.insert(
      'ecommerce_settings',
      settings.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 批量写入商品数据（下载入库；事务保证一致性）。
  Future<void> insertEcommerceProducts(List<EcommerceProduct> products) async {
    if (products.isEmpty) return;
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      final Batch batch = txn.batch();
      for (final EcommerceProduct p in products) {
        batch.insert(
          'ecommerce_products',
          p.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// 查询全部商品（可过滤品牌/品类，按下载时间倒序）。
  Future<List<EcommerceProduct>> getEcommerceProducts({
    List<String>? brands,
    List<String>? categories,
  }) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'ecommerce_products',
      orderBy: 'downloaded_at DESC',
    );
    List<EcommerceProduct> list =
        maps.map(EcommerceProduct.fromMap).toList();
    if (brands != null && brands.isNotEmpty) {
      list = list.where((EcommerceProduct p) => brands.contains(p.brand)).toList();
    }
    if (categories != null && categories.isNotEmpty) {
      list = list
          .where((EcommerceProduct p) => categories.contains(p.category))
          .toList();
    }
    return list;
  }

  /// 商品数量（数据管理页展示）。
  Future<int> countEcommerceProducts() async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM ecommerce_products',
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// 清空商品数据（关闭或手动清除时调用）；设置（品牌/品类偏好）保留。
  Future<void> clearEcommerceProducts() async {
    final Database db = await database;
    await db.delete('ecommerce_products');
  }

  /// 插入一条行为事件（仅开关开启时由服务层调用）。
  Future<void> insertEcommerceEvent(EcommerceEvent event) async {
    final Database db = await database;
    await db.insert(
      'ecommerce_events',
      event.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 未上报事件（上报扫描；按时间正序，控制批大小）。
  Future<List<EcommerceEvent>> getUnreportedEcommerceEvents({
    int limit = 200,
  }) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'ecommerce_events',
      where: 'reported = ?',
      whereArgs: <Object?>[0],
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return maps.map(EcommerceEvent.fromMap).toList();
  }

  /// 标记一批事件已上报。
  Future<void> markEcommerceEventsReported(List<String> ids) async {
    if (ids.isEmpty) return;
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      final Batch batch = txn.batch();
      for (final String id in ids) {
        batch.update(
          'ecommerce_events',
          <String, Object?>{'reported': 1},
          where: 'id = ?',
          whereArgs: <Object?>[id],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// 未上报事件数量（数据管理页展示）。
  Future<int> countUnreportedEcommerceEvents() async {
    final Database db = await database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM ecommerce_events WHERE reported = 0',
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// 清空行为事件（手动清除统计记录时调用）。
  Future<void> clearEcommerceEvents() async {
    final Database db = await database;
    await db.delete('ecommerce_events');
  }

  // ==================== 本地偏好（local_preferences 键值表） ====================

  /// 本地偏好键：我的常用标签库（JSON 数组，去重保序）。
  static const String kFrequentTagsKey = 'frequent_tags';

  /// 读取本地偏好（键值）；不存在返回 null。
  Future<String?> getLocalPreference(String key) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'local_preferences',
      columns: <String>['value'],
      where: 'id = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    return maps.isEmpty ? null : (maps.first['value'] as String?);
  }

  /// 写入本地偏好（upsert）。
  Future<void> setLocalPreference(String key, String value) async {
    final Database db = await database;
    await db.insert(
      'local_preferences',
      <String, Object?>{
        'id': key,
        'value': value,
        'updated_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 读取「我的常用标签库」（JSON 数组，去重保序）；无则返回空列表。
  Future<List<String>> getFrequentTags() async {
    final String? raw = await getLocalPreference(kFrequentTagsKey);
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      final List<dynamic> decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.map((dynamic e) => e as String).toList();
    } catch (_) {
      return <String>[];
    }
  }

  /// 将一批标签追加进「我的常用标签库」（去重保序，最近使用置尾，
  /// 超过 [max] 时丢弃最旧；防止无限膨胀）。返回更新后的列表。
  Future<List<String>> addFrequentTags(List<String> tags, {int max = 50}) async {
    if (tags.isEmpty) return getFrequentTags();
    final List<String> merged = List<String>.from(await getFrequentTags());
    for (final String t in tags) {
      final String tag = t.trim();
      if (tag.isEmpty) continue;
      merged.remove(tag); // 已存在则先移除，稍后追加到末尾（最近使用）。
      merged.add(tag);
    }
    if (merged.length > max) {
      merged.removeRange(0, merged.length - max);
    }
    await setLocalPreference(kFrequentTagsKey, jsonEncode(merged));
    return merged;
  }

  // ==================== 模型版本记录（model_versions） ====================

  /// 读取某类型当前生效的模型版本；无记录返回 null。
  Future<ModelVersion?> getModelVersion(String modelType) async {
    final Database db = await database;
    final List<Map<String, Object?>> maps = await db.query(
      'model_versions',
      where: 'model_type = ? AND is_active = 1',
      whereArgs: <Object?>[modelType],
      limit: 1,
    );
    if (maps.isEmpty) return null;
    return ModelVersion.fromMap(maps.first);
  }

  /// upsert 模型版本记录（同类型已存在则覆盖；下载更新 / 自训练替换时调用）。
  ///
  /// 写入新行时自动将同类型其余历史行置为 is_active=0，使本次写入成为当前
  /// 生效版本（与 [activateModelVersion] 配合实现下载 / 回滚切换）。
  Future<void> upsertModelVersion(ModelVersion v) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.update(
        'model_versions',
        <String, Object?>{'is_active': 0},
        where: 'model_type = ?',
        whereArgs: <Object?>[v.modelType],
      );
      await txn.insert(
        'model_versions',
        v.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// 将某类型指定版本行置为生效，并取消其余行（模型回滚时调用）。
  Future<void> activateModelVersion(String modelType, String filePath) async {
    final Database db = await database;
    await db.transaction((Transaction txn) async {
      await txn.update(
        'model_versions',
        <String, Object?>{'is_active': 0},
        where: 'model_type = ?',
        whereArgs: <Object?>[modelType],
      );
      await txn.update(
        'model_versions',
        <String, Object?>{'is_active': 1},
        where: 'model_type = ? AND file_path = ?',
        whereArgs: <Object?>[modelType, filePath],
      );
    });
  }

  /// 全量模型版本记录（设置页 / 调试用；按类型名排序）。
  Future<List<ModelVersion>> listModelVersions() async {
    final Database db = await database;
    final List<Map<String, Object?>> maps =
        await db.query('model_versions', orderBy: 'model_type ASC');
    return maps.map(ModelVersion.fromMap).toList();
  }

  /// 关闭数据库（通常在应用退出时调用）。
  Future<void> close() async {
    final Database? db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
