// [API 12+] 本地数据库单例（RDB 对应原 Flutter sqflite_sqlcipher）
// 全部 17 张表建表 + 类型化 CRUD。数据仅存于应用沙盒，不上传不联网，
// 与 Android 版隐私红线一致（鸿蒙 RDB 无 SQLCipher，由沙盒 + S1 安全等级保证）。
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { WardrobeItem } from '../model/WardrobeItem';
import { UserProfile } from '../model/UserProfile';
import { TemporaryLocation } from '../model/TemporaryLocation';
import { StorageFurniture, ModelVersion, StorageZone } from '../model/StorageModels';

const TAG: string = 'StyleMeDb';
const DB_NAME: string = 'styleme.db';
const DB_VERSION: number = 9;

export class DbHelper {
  private static instance_: DbHelper;
  private store_: relationalStore.RdbStore | null = null;

  static getInstance(): DbHelper {
    if (DbHelper.instance_ === undefined) {
      DbHelper.instance_ = new DbHelper();
    }
    return DbHelper.instance_;
  }

  // 获取（并在首次时创建）数据库。调用前需 context（EntryAbility 传入）。
  async getStore(context: common.Context): Promise<relationalStore.RdbStore> {
    if (this.store_ !== null) {
      return this.store_;
    }
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1,
    };
    const store: relationalStore.RdbStore =
      await relationalStore.getRdbStore(context, config);
    await this.migrate(store);
    this.store_ = store;
    return store;
  }

  // 建表 + 版本迁移（幂等）
  private async migrate(store: relationalStore.RdbStore): Promise<void> {
    const creates: string[] = [
      // 1) 用户档案（单用户 id=1）
      `CREATE TABLE IF NOT EXISTS user_profile (
        id INTEGER PRIMARY KEY,
        height REAL, weight REAL, shoulder REAL, bust REAL, waist REAL, hip REAL,
        skin_tone TEXT NOT NULL DEFAULT 'warm',
        hair_style TEXT NOT NULL DEFAULT '',
        style_preferences TEXT, occasions TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 2) 衣橱单品
      `CREATE TABLE IF NOT EXISTS wardrobe_items (
        id TEXT PRIMARY KEY, name TEXT NOT NULL,
        category TEXT NOT NULL, subcategory TEXT NOT NULL DEFAULT '',
        color TEXT NOT NULL DEFAULT '', color_hex TEXT NOT NULL DEFAULT '',
        material TEXT NOT NULL DEFAULT '', fit TEXT NOT NULL DEFAULT '',
        pattern TEXT NOT NULL DEFAULT '', season TEXT NOT NULL DEFAULT '',
        image_path TEXT NOT NULL DEFAULT '', thumb_path TEXT NOT NULL DEFAULT '',
        storage_room TEXT NOT NULL DEFAULT '', storage_furniture TEXT NOT NULL DEFAULT '',
        storage_zone TEXT NOT NULL DEFAULT '', storage_layer TEXT NOT NULL DEFAULT '',
        zone_id TEXT NOT NULL DEFAULT '',
        wear_count INTEGER NOT NULL DEFAULT 0, wash_count INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1, status TEXT NOT NULL DEFAULT 'clean',
        last_worn_date TEXT NOT NULL DEFAULT '', image_hash TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 3) 推荐历史
      `CREATE TABLE IF NOT EXISTS recommendation_history (
        id TEXT PRIMARY KEY, user_id INTEGER NOT NULL DEFAULT 1,
        title TEXT, occasion TEXT, items_json TEXT, reason TEXT, score REAL,
        created_at TEXT NOT NULL)`,
      // 4) 用户偏好
      `CREATE TABLE IF NOT EXISTS user_preferences (
        id INTEGER PRIMARY KEY,
        avoid_colors TEXT, favorite_brands TEXT, preferred_styles TEXT,
        season_weight TEXT, notification_enabled INTEGER NOT NULL DEFAULT 0,
        language TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 5) 趋势缓存（公开 CDN 下载，仅本地）
      `CREATE TABLE IF NOT EXISTS trend_cache (
        id TEXT PRIMARY KEY, source TEXT, category TEXT, content_json TEXT,
        fetched_at TEXT NOT NULL, expires_at TEXT)`,
      // 6) 护理知识库
      `CREATE TABLE IF NOT EXISTS care_knowledge (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, category TEXT,
        content TEXT, tags TEXT, updated_at TEXT NOT NULL)`,
      // 7) 美妆产品
      `CREATE TABLE IF NOT EXISTS beauty_products (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, brand TEXT, category TEXT,
        shade TEXT, color_hex TEXT, notes TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 8) 妆容规则
      `CREATE TABLE IF NOT EXISTS makeup_rules (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, skin_tone TEXT,
        occasion TEXT, rule_json TEXT, created_at TEXT NOT NULL)`,
      // 9) 对话记忆
      `CREATE TABLE IF NOT EXISTS chat_sessions (
        id TEXT PRIMARY KEY, title TEXT, messages_json TEXT,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 10) 家具照片
      `CREATE TABLE IF NOT EXISTS storage_furniture (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, type TEXT NOT NULL DEFAULT 'wardrobe',
        photo_path TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 11) 家具分区（归一化坐标 0..1）
      `CREATE TABLE IF NOT EXISTS storage_zone (
        id TEXT PRIMARY KEY, furniture_id TEXT NOT NULL, zone_name TEXT NOT NULL,
        zone_type TEXT NOT NULL DEFAULT 'shelf',
        x1 REAL NOT NULL DEFAULT 0, y1 REAL NOT NULL DEFAULT 0,
        x2 REAL NOT NULL DEFAULT 0, y2 REAL NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL)`,
      // 12) 位置历史
      `CREATE TABLE IF NOT EXISTS location_history (
        id TEXT PRIMARY KEY, item_id TEXT NOT NULL,
        from_zone_id TEXT NOT NULL DEFAULT '', to_zone_id TEXT NOT NULL DEFAULT '',
        change_type TEXT NOT NULL DEFAULT 'move', changed_at TEXT NOT NULL,
        note TEXT NOT NULL DEFAULT '')`,
      // 13) 临时位置（语音归位提醒）
      `CREATE TABLE IF NOT EXISTS temporary_location (
        id TEXT PRIMARY KEY, item_id TEXT NOT NULL,
        temp_location_name TEXT NOT NULL DEFAULT '', from_zone_id TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL, remind_at TEXT NOT NULL DEFAULT '',
        is_returned INTEGER NOT NULL DEFAULT 0)`,
      // 14) 电商设置（统一开关，单行 id=1）
      `CREATE TABLE IF NOT EXISTS ecommerce_settings (
        id INTEGER PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 0,
        preferred_brands TEXT NOT NULL DEFAULT '[]',
        preferred_categories TEXT NOT NULL DEFAULT '[]',
        last_updated TEXT NOT NULL DEFAULT '', enabled_at TEXT NOT NULL DEFAULT '',
        last_reported_at TEXT NOT NULL DEFAULT '')`,
      // 15) 电商商品（CDN 下载，仅本地）
      `CREATE TABLE IF NOT EXISTS ecommerce_products (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, brand TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '', price REAL NOT NULL DEFAULT 0,
        image_url TEXT NOT NULL DEFAULT '', product_url TEXT NOT NULL DEFAULT '',
        downloaded_at TEXT NOT NULL DEFAULT '')`,
      // 16) 电商事件（reported 标记是否已上报）
      `CREATE TABLE IF NOT EXISTS ecommerce_events (
        id TEXT PRIMARY KEY, event_type TEXT NOT NULL, product_id TEXT NOT NULL,
        product_title TEXT NOT NULL DEFAULT '', category TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL, reported INTEGER NOT NULL DEFAULT 0)`,
      // 17) 模型版本记录
      `CREATE TABLE IF NOT EXISTS model_versions (
        model_type TEXT PRIMARY KEY, version_label TEXT NOT NULL,
        display_name TEXT NOT NULL, file_name TEXT NOT NULL DEFAULT '',
        file_path TEXT NOT NULL DEFAULT '', md5 TEXT NOT NULL DEFAULT '',
        source TEXT NOT NULL DEFAULT 'preset', params_json TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL, is_active INTEGER NOT NULL DEFAULT 1)`,
    ];
    for (const sql of creates) {
      await store.executeSql(sql);
    }
    // 索引（幂等）
    const indexes: string[] = [
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_category ON wardrobe_items(category)',
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_season ON wardrobe_items(season)',
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_active ON wardrobe_items(is_active)',
      'CREATE INDEX IF NOT EXISTS idx_wardrobe_updated ON wardrobe_items(updated_at)',
      'CREATE INDEX IF NOT EXISTS idx_storage_zone_furniture ON storage_zone(furniture_id)',
      'CREATE INDEX IF NOT EXISTS idx_location_history_item ON location_history(item_id, changed_at DESC)',
      'CREATE INDEX IF NOT EXISTS idx_temporary_location_item ON temporary_location(item_id, is_returned)',
      'CREATE INDEX IF NOT EXISTS idx_ecommerce_products_category ON ecommerce_products(category)',
      'CREATE INDEX IF NOT EXISTS idx_ecommerce_events_reported ON ecommerce_events(reported, created_at)',
    ];
    for (const sql of indexes) {
      await store.executeSql(sql);
    }
    hilog.info(0x0000, TAG, 'migrate done, version=%{public}d', DB_VERSION);
  }

  // ==================== 衣橱单品 CRUD ====================

  async insertWardrobeItem(context: common.Context, item: WardrobeItem): Promise<void> {
    const store = await this.getStore(context);
    await store.insert('wardrobe_items', item.toValues());
  }

  async updateWardrobeItem(context: common.Context, item: WardrobeItem): Promise<void> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('wardrobe_items');
    predicates.equalTo('id', item.id);
    await store.update(item.toValues(), predicates);
  }

  async deleteWardrobeItem(context: common.Context, id: string): Promise<void> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('wardrobe_items');
    predicates.equalTo('id', id);
    await store.delete(predicates);
  }

  async getWardrobeItem(context: common.Context, id: string): Promise<WardrobeItem | null> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('wardrobe_items');
    predicates.equalTo('id', id);
    const result = await store.query(predicates);
    try {
      if (result.rowCount === 0) {
        return null;
      }
      result.goToFirstRow();
      return WardrobeItem.fromRow(result.getRow());
    } finally {
      result.close();
    }
  }

  // 在柜 + 干净的单品（推荐只推这些）；按更新时间倒序
  async queryActiveItems(context: common.Context): Promise<WardrobeItem[]> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('wardrobe_items');
    predicates.equalTo('is_active', 1).equalTo('status', 'clean');
    predicates.orderByDesc('updated_at');
    const result = await store.query(predicates);
    const items: WardrobeItem[] = [];
    try {
      while (result.goToNextRow()) {
        items.push(WardrobeItem.fromRow(result.getRow()));
      }
    } finally {
      result.close();
    }
    return items;
  }

  // 按分类筛选
  async queryItemsByCategory(context: common.Context, category: string): Promise<WardrobeItem[]> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('wardrobe_items');
    predicates.equalTo('category', category).orderByDesc('updated_at');
    const result = await store.query(predicates);
    const items: WardrobeItem[] = [];
    try {
      while (result.goToNextRow()) {
        items.push(WardrobeItem.fromRow(result.getRow()));
      }
    } finally {
      result.close();
    }
    return items;
  }

  // ==================== 用户档案 ====================

  async getProfile(context: common.Context): Promise<UserProfile | null> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('user_profile');
    predicates.equalTo('id', 1);
    const result = await store.query(predicates);
    try {
      if (result.rowCount === 0) {
        return null;
      }
      result.goToFirstRow();
      return UserProfile.fromRow(result.getRow());
    } finally {
      result.close();
    }
  }

  async saveProfile(context: common.Context, profile: UserProfile): Promise<void> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('user_profile');
    predicates.equalTo('id', 1);
    const count = await store.update(profile.toValues(), predicates);
    if (count === 0) {
      await store.insert('user_profile', profile.toValues());
    }
  }

  // ==================== 临时位置 ====================

  async insertTemporaryLocation(context: common.Context, t: TemporaryLocation): Promise<void> {
    const store = await this.getStore(context);
    await store.insert('temporary_location', t.toValues());
  }

  async queryPendingTempLocations(context: common.Context): Promise<TemporaryLocation[]> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('temporary_location');
    predicates.equalTo('is_returned', 0).orderByDesc('created_at');
    const result = await store.query(predicates);
    const list: TemporaryLocation[] = [];
    try {
      while (result.goToNextRow()) {
        list.push(TemporaryLocation.fromRow(result.getRow()));
      }
    } finally {
      result.close();
    }
    return list;
  }

  // ==================== 家具 ====================

  async queryFurniture(context: common.Context): Promise<StorageFurniture[]> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('storage_furniture');
    predicates.orderByDesc('created_at');
    const result = await store.query(predicates);
    const list: StorageFurniture[] = [];
    try {
      while (result.goToNextRow()) {
        list.push(StorageFurniture.fromRow(result.getRow()));
      }
    } finally {
      result.close();
    }
    return list;
  }

  // ==================== 模型版本 ====================

  async getActiveModelVersion(context: common.Context, modelType: string): Promise<ModelVersion | null> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('model_versions');
    predicates.equalTo('model_type', modelType).equalTo('is_active', 1);
    const result = await store.query(predicates);
    try {
      if (result.rowCount === 0) {
        return null;
      }
      result.goToFirstRow();
      return ModelVersion.fromRow(result.getRow());
    } finally {
      result.close();
    }
  }

  // ==================== 家具与分区（位置指引） ====================

  async insertFurniture(context: common.Context, f: StorageFurniture): Promise<void> {
    const store = await this.getStore(context);
    await store.insert('storage_furniture', f.toValues());
  }

  async insertZone(context: common.Context, z: StorageZone): Promise<void> {
    const store = await this.getStore(context);
    await store.insert('storage_zone', z.toValues());
  }

  async queryZonesByFurniture(context: common.Context, furnitureId: string): Promise<StorageZone[]> {
    const store = await this.getStore(context);
    const predicates = new relationalStore.RdbPredicates('storage_zone');
    predicates.equalTo('furniture_id', furnitureId).orderByAsc('sort_order');
    const result = await store.query(predicates);
    const list: StorageZone[] = [];
    try {
      while (result.goToNextRow()) {
        list.push(StorageZone.fromRow(result.getRow()));
      }
    } finally {
      result.close();
    }
    return list;
  }
}
