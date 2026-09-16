// [API 12+] 衣橱单品数据模型（对应原 Flutter WardrobeItem / wardrobe_items 表）
// 枚举字段存枚举码（category/fit/pattern/season），颜色与存放位置存中文；
// isActive 标记是否在柜（false=已丢失）；status: clean | dirty。

export class WardrobeItem {
  id: string = '';
  name: string = '';
  category: string = '';
  subcategory: string = '';
  color: string = '';
  colorHex: string = '';
  material: string = '';
  fit: string = '';
  pattern: string = '';
  season: string = '';
  imagePath: string = '';
  thumbPath: string = '';
  storageRoom: string = '';
  storageFurniture: string = '';
  storageZone: string = '';
  storageLayer: string = '';
  zoneId: string = '';
  wearCount: number = 0;
  washCount: number = 0;
  isActive: boolean = true;
  status: string = 'clean';
  lastWornDate: string = '';
  imageHash: string = '';
  createdAt: string = '';
  updatedAt: string = '';

  // 从 RDB 行记录构造（字段名与表列名一致）
  static fromRow(row: Record<string, Object | number | string | null>): WardrobeItem {
    const item = new WardrobeItem();
    item.id = String(row['id'] ?? '');
    item.name = String(row['name'] ?? '');
    item.category = String(row['category'] ?? '');
    item.subcategory = String(row['subcategory'] ?? '');
    item.color = String(row['color'] ?? '');
    item.colorHex = String(row['color_hex'] ?? '');
    item.material = String(row['material'] ?? '');
    item.fit = String(row['fit'] ?? '');
    item.pattern = String(row['pattern'] ?? '');
    item.season = String(row['season'] ?? '');
    item.imagePath = String(row['image_path'] ?? '');
    item.thumbPath = String(row['thumb_path'] ?? '');
    item.storageRoom = String(row['storage_room'] ?? '');
    item.storageFurniture = String(row['storage_furniture'] ?? '');
    item.storageZone = String(row['storage_zone'] ?? '');
    item.storageLayer = String(row['storage_layer'] ?? '');
    item.zoneId = String(row['zone_id'] ?? '');
    item.wearCount = Number(row['wear_count'] ?? 0);
    item.washCount = Number(row['wash_count'] ?? 0);
    item.isActive = (Number(row['is_active'] ?? 1)) === 1;
    item.status = String(row['status'] ?? 'clean');
    item.lastWornDate = String(row['last_worn_date'] ?? '');
    item.imageHash = String(row['image_hash'] ?? '');
    item.createdAt = String(row['created_at'] ?? '');
    item.updatedAt = String(row['updated_at'] ?? '');
    return item;
  }

  // 转为 RDB 可写对象（键为表列名）
  toValues(): Record<string, string | number | boolean> {
    const v: Record<string, string | number | boolean> = {};
    v['id'] = this.id;
    v['name'] = this.name;
    v['category'] = this.category;
    v['subcategory'] = this.subcategory;
    v['color'] = this.color;
    v['color_hex'] = this.colorHex;
    v['material'] = this.material;
    v['fit'] = this.fit;
    v['pattern'] = this.pattern;
    v['season'] = this.season;
    v['image_path'] = this.imagePath;
    v['thumb_path'] = this.thumbPath;
    v['storage_room'] = this.storageRoom;
    v['storage_furniture'] = this.storageFurniture;
    v['storage_zone'] = this.storageZone;
    v['storage_layer'] = this.storageLayer;
    v['zone_id'] = this.zoneId;
    v['wear_count'] = this.wearCount;
    v['wash_count'] = this.washCount;
    v['is_active'] = this.isActive ? 1 : 0;
    v['status'] = this.status;
    v['last_worn_date'] = this.lastWornDate;
    v['image_hash'] = this.imageHash;
    v['created_at'] = this.createdAt;
    v['updated_at'] = this.updatedAt;
    return v;
  }
}
