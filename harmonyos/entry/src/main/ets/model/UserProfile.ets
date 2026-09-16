// [API 12+] 用户档案模型（对应原 Flutter UserProfile / user_profile 表，单用户 id=1）

export class UserProfile {
  id: number = 1;
  height: number = 0;
  weight: number = 0;
  shoulder: number = 0;
  bust: number = 0;
  waist: number = 0;
  hip: number = 0;
  skinTone: string = 'warm';
  hairStyle: string = '';
  stylePreferences: string = '';
  occasions: string = '';
  createdAt: string = '';
  updatedAt: string = '';

  static fromRow(row: Record<string, Object | number | string | null>): UserProfile {
    const p = new UserProfile();
    p.id = Number(row['id'] ?? 1);
    p.height = Number(row['height'] ?? 0);
    p.weight = Number(row['weight'] ?? 0);
    p.shoulder = Number(row['shoulder'] ?? 0);
    p.bust = Number(row['bust'] ?? 0);
    p.waist = Number(row['waist'] ?? 0);
    p.hip = Number(row['hip'] ?? 0);
    p.skinTone = String(row['skin_tone'] ?? 'warm');
    p.hairStyle = String(row['hair_style'] ?? '');
    p.stylePreferences = String(row['style_preferences'] ?? '');
    p.occasions = String(row['occasions'] ?? '');
    p.createdAt = String(row['created_at'] ?? '');
    p.updatedAt = String(row['updated_at'] ?? '');
    return p;
  }

  toValues(): Record<string, string | number> {
    const v: Record<string, string | number> = {};
    v['id'] = this.id;
    v['height'] = this.height;
    v['weight'] = this.weight;
    v['shoulder'] = this.shoulder;
    v['bust'] = this.bust;
    v['waist'] = this.waist;
    v['hip'] = this.hip;
    v['skin_tone'] = this.skinTone;
    v['hair_style'] = this.hairStyle;
    v['style_preferences'] = this.stylePreferences;
    v['occasions'] = this.occasions;
    v['created_at'] = this.createdAt;
    v['updated_at'] = this.updatedAt;
    return v;
  }
}
