// [API 12+] 家具与模型版本模型
// 对应原 Flutter StorageFurniture / storage_furniture 表 与 ModelVersion / model_versions 表。

export class StorageFurniture {
  id: string = '';
  name: string = '';
  type: string = 'wardrobe';
  photoPath: string = '';
  createdAt: string = '';
  updatedAt: string = '';

  static fromRow(row: Record<string, Object | number | string | null>): StorageFurniture {
    const f = new StorageFurniture();
    f.id = String(row['id'] ?? '');
    f.name = String(row['name'] ?? '');
    f.type = String(row['type'] ?? 'wardrobe');
    f.photoPath = String(row['photo_path'] ?? '');
    f.createdAt = String(row['created_at'] ?? '');
    f.updatedAt = String(row['updated_at'] ?? '');
    return f;
  }

  toValues(): Record<string, string> {
    const v: Record<string, string> = {};
    v['id'] = this.id;
    v['name'] = this.name;
    v['type'] = this.type;
    v['photo_path'] = this.photoPath;
    v['created_at'] = this.createdAt;
    v['updated_at'] = this.updatedAt;
    return v;
  }
}

export class ModelVersion {
  modelType: string = '';
  versionLabel: string = '';
  displayName: string = '';
  fileName: string = '';
  filePath: string = '';
  md5: string = '';
  source: string = 'preset';
  paramsJson: string = '';
  updatedAt: string = '';
  isActive: boolean = true;

  static fromRow(row: Record<string, Object | number | string | null>): ModelVersion {
    const m = new ModelVersion();
    m.modelType = String(row['model_type'] ?? '');
    m.versionLabel = String(row['version_label'] ?? '');
    m.displayName = String(row['display_name'] ?? '');
    m.fileName = String(row['file_name'] ?? '');
    m.filePath = String(row['file_path'] ?? '');
    m.md5 = String(row['md5'] ?? '');
    m.source = String(row['source'] ?? 'preset');
    m.paramsJson = String(row['params_json'] ?? '');
    m.updatedAt = String(row['updated_at'] ?? '');
    m.isActive = (Number(row['is_active'] ?? 1)) === 1;
    return m;
  }

  toValues(): Record<string, string | number> {
    const v: Record<string, string | number> = {};
    v['model_type'] = this.modelType;
    v['version_label'] = this.versionLabel;
    v['display_name'] = this.displayName;
    v['file_name'] = this.fileName;
    v['file_path'] = this.filePath;
    v['md5'] = this.md5;
    v['source'] = this.source;
    v['params_json'] = this.paramsJson;
    v['updated_at'] = this.updatedAt;
    v['is_active'] = this.isActive ? 1 : 0;
    return v;
  }
}

// 家具照片上的分区（归一化坐标 0..1，对应原 Flutter StorageZone / storage_zone 表）
export class StorageZone {
  id: string = '';
  furnitureId: string = '';
  zoneName: string = '';
  zoneType: string = 'shelf';
  x1: number = 0;
  y1: number = 0;
  x2: number = 0;
  y2: number = 0;
  sortOrder: number = 0;
  createdAt: string = '';
  updatedAt: string = '';

  static fromRow(row: Record<string, Object | number | string | null>): StorageZone {
    const z = new StorageZone();
    z.id = String(row['id'] ?? '');
    z.furnitureId = String(row['furniture_id'] ?? '');
    z.zoneName = String(row['zone_name'] ?? '');
    z.zoneType = String(row['zone_type'] ?? 'shelf');
    z.x1 = Number(row['x1'] ?? 0);
    z.y1 = Number(row['y1'] ?? 0);
    z.x2 = Number(row['x2'] ?? 0);
    z.y2 = Number(row['y2'] ?? 0);
    z.sortOrder = Number(row['sort_order'] ?? 0);
    z.createdAt = String(row['created_at'] ?? '');
    z.updatedAt = String(row['updated_at'] ?? '');
    return z;
  }

  toValues(): Record<string, string | number> {
    const v: Record<string, string | number> = {};
    v['id'] = this.id;
    v['furniture_id'] = this.furnitureId;
    v['zone_name'] = this.zoneName;
    v['zone_type'] = this.zoneType;
    v['x1'] = this.x1;
    v['y1'] = this.y1;
    v['x2'] = this.x2;
    v['y2'] = this.y2;
    v['sort_order'] = this.sortOrder;
    v['created_at'] = this.createdAt;
    v['updated_at'] = this.updatedAt;
    return v;
  }
}
