// [API 12+] 全局常量（对应原 Flutter core/constants.dart 的枚举码与标签）
// 衣橱枚举存枚举码，中文标签查此表；颜色存中文名 + colorHex。

export class WardrobeCategories {
  static readonly ALL: string = 'all';
  static readonly TOP: string = 'top';
  static readonly BOTTOM: string = 'bottom';
  static readonly OUTER: string = 'outer';
  static readonly DRESS: string = 'dress';
  static readonly SHOES: string = 'shoes';
  static readonly ACCESSORY: string = 'accessory';
  static readonly OTHER: string = 'other';

  static readonly LABELS: Record<string, string> = {
    'all': '全部',
    'top': '上装',
    'bottom': '下装',
    'outer': '外套',
    'dress': '连衣裙',
    'shoes': '鞋靴',
    'accessory': '配饰',
    'other': '其他'
  };
}

export class FitLabels {
  static readonly LABELS: Record<string, string> = {
    'slim': '修身', 'regular': '合身', 'loose': '宽松', 'oversize': 'oversize'
  };
}

export class PatternLabels {
  static readonly LABELS: Record<string, string> = {
    'solid': '纯色', 'striped': '条纹', 'plaid': '格纹', 'floral': '碎花',
    'print': '印花', 'other': '其他'
  };
}

export class SeasonLabels {
  static readonly LABELS: Record<string, string> = {
    'spring': '春', 'summer': '夏', 'autumn': '秋', 'winter': '冬', 'all': '四季'
  };
}

export class StyleMeConstants {
  static readonly DB_NAME: string = 'styleme.db';
  static readonly APP_VERSION: string = '1.0.0';
  static readonly BUNDLE_NAME: string = 'com.styleme.app';
}

// 推荐只推 status='clean' && is_active=true（与 Android 版一致）
export const ACTIVE_STATUS: string = 'clean';
