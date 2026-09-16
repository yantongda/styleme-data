// [API 12+] 临时位置模型（对应原 Flutter TemporaryLocation / temporary_location 表）
// 单品被语音放到临时位置时插入一行，记录原位置 fromZoneId 供归位恢复。

export class TemporaryLocation {
  id: string = '';
  itemId: string = '';
  tempLocationName: string = '';
  fromZoneId: string = '';
  createdAt: string = '';
  remindAt: string = '';
  isReturned: boolean = false;

  static fromRow(row: Record<string, Object | number | string | null>): TemporaryLocation {
    const t = new TemporaryLocation();
    t.id = String(row['id'] ?? '');
    t.itemId = String(row['item_id'] ?? '');
    t.tempLocationName = String(row['temp_location_name'] ?? '');
    t.fromZoneId = String(row['from_zone_id'] ?? '');
    t.createdAt = String(row['created_at'] ?? '');
    t.remindAt = String(row['remind_at'] ?? '');
    t.isReturned = (Number(row['is_returned'] ?? 0)) === 1;
    return t;
  }

  toValues(): Record<string, string | number> {
    const v: Record<string, string | number> = {};
    v['id'] = this.id;
    v['item_id'] = this.itemId;
    v['temp_location_name'] = this.tempLocationName;
    v['from_zone_id'] = this.fromZoneId;
    v['created_at'] = this.createdAt;
    v['remind_at'] = this.remindAt;
    v['is_returned'] = this.isReturned ? 1 : 0;
    return v;
  }
}
