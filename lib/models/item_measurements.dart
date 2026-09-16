import 'dart:convert';

/// 单件衣物的物理尺寸（cm，全部选填）。
///
/// - 用户在录入页可选择性填写；未填项由 [defaultMeasurementsFor]
///   按**品类默认值**兜底（常规款 M 码的近似成衣尺寸）；
/// - 以 JSON 字符串存入 wardrobe_items.measurements 列；
/// - 试穿预览据此把衣物按真实物理长度摆放 / 判断衣长（零网络，纯本地计算）。
class ItemMeasurements {
  /// 衣长（高肩点 HPS 至下摆）。
  final double? lengthCm;

  /// 袖长（肩缝至袖口）。
  final double? sleeveCm;

  /// 肩宽（两肩缝之间）。
  final double? shoulderCm;

  /// 裤长（腰头至裤脚）。
  final double? pantCm;

  /// 裙长（腰头至裙摆；连衣裙 / 半身裙共用）。
  final double? dressCm;

  const ItemMeasurements({
    this.lengthCm,
    this.sleeveCm,
    this.shoulderCm,
    this.pantCm,
    this.dressCm,
  });

  /// 是否全部未填写。
  bool get isEmpty =>
      lengthCm == null &&
      sleeveCm == null &&
      shoulderCm == null &&
      pantCm == null &&
      dressCm == null;

  /// 是否至少填写了一项。
  bool get isNotEmpty => !isEmpty;

  /// 转数据库 JSON 映射（只写非空键，节省存储）。
  Map<String, Object?> toMap() => <String, Object?>{
        if (lengthCm != null) 'length': lengthCm,
        if (sleeveCm != null) 'sleeve': sleeveCm,
        if (shoulderCm != null) 'shoulder': shoulderCm,
        if (pantCm != null) 'pant': pantCm,
        if (dressCm != null) 'dress': dressCm,
      };

  /// 序列化为 JSON 字符串（全空返回空串，对应 DB 默认值）。
  String toJson() => isEmpty ? '' : jsonEncode(toMap());

  /// 由 JSON 字符串反序列化；空串 / null / 损坏数据回退全空实例。
  factory ItemMeasurements.fromJson(String? value) {
    if (value == null || value.isEmpty) return const ItemMeasurements();
    try {
      final dynamic decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic>) {
        return ItemMeasurements.fromMap(decoded);
      }
    } catch (_) {
      // 损坏数据回退全空，不阻断读取。
    }
    return const ItemMeasurements();
  }

  /// 由映射构造（键容错：非法数值忽略）。
  factory ItemMeasurements.fromMap(Map<String, dynamic> map) {
    return ItemMeasurements(
      lengthCm: _numOrNull(map['length']),
      sleeveCm: _numOrNull(map['sleeve']),
      shoulderCm: _numOrNull(map['shoulder']),
      pantCm: _numOrNull(map['pant']),
      dressCm: _numOrNull(map['dress']),
    );
  }

  /// 生成修改后的副本（`clearXxx = true` 清空对应项）。
  ItemMeasurements copyWith({
    double? lengthCm,
    bool clearLength = false,
    double? sleeveCm,
    bool clearSleeve = false,
    double? shoulderCm,
    bool clearShoulder = false,
    double? pantCm,
    bool clearPant = false,
    double? dressCm,
    bool clearDress = false,
  }) {
    return ItemMeasurements(
      lengthCm: clearLength ? null : (lengthCm ?? this.lengthCm),
      sleeveCm: clearSleeve ? null : (sleeveCm ?? this.sleeveCm),
      shoulderCm: clearShoulder ? null : (shoulderCm ?? this.shoulderCm),
      pantCm: clearPant ? null : (pantCm ?? this.pantCm),
      dressCm: clearDress ? null : (dressCm ?? this.dressCm),
    );
  }

  @override
  String toString() => 'ItemMeasurements(len: $lengthCm, sleeve: $sleeveCm, '
      'shoulder: $shoulderCm, pant: $pantCm, dress: $dressCm)';
}

/// 容错读取数值字段。
double? _numOrNull(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

/// 长度标注快捷档位（录入页的「长度标注」快捷选择）。
enum LengthPreset {
  /// 短款。
  short,

  /// 常规款。
  regular,

  /// 长款。
  long,

  /// 超长款。
  extraLong,
}

/// 档位的显示标签。
extension LengthPresetLabel on LengthPreset {
  String get label {
    switch (this) {
      case LengthPreset.short:
        return '短款';
      case LengthPreset.regular:
        return '常规款';
      case LengthPreset.long:
        return '长款';
      case LengthPreset.extraLong:
        return '超长款';
    }
  }

  /// 相对品类默认值的缩放系数。
  double get factor {
    switch (this) {
      case LengthPreset.short:
        return 0.85;
      case LengthPreset.regular:
        return 1.00;
      case LengthPreset.long:
        return 1.15;
      case LengthPreset.extraLong:
        return 1.30;
    }
  }
}

/// 品类默认尺寸表（常规款 M 码近似值，cm）。
///
/// 键为子分类码 / 中文子分类名（两套别名都收录，兼容标签兜底系统写入的
/// 中文子分类与既有英文码）。值：`[衣长, 袖长, 肩宽, 裤长, 裙长]`，null 表示
/// 该品类不适用。
const Map<String, List<double?>> _kGarmentDefaults = <String, List<double?>>{
  // -------------------- 上装 --------------------
  'tshirt': <double?>[68, 20, 44, null, null],
  'T恤': <double?>[68, 20, 44, null, null],
  'shirt': <double?>[72, 60, 44, null, null],
  '衬衫': <double?>[72, 60, 44, null, null],
  'polo': <double?>[68, 22, 44, null, null],
  'polo衫': <double?>[68, 22, 44, null, null],
  'sweater': <double?>[66, 57, 43, null, null],
  '针织衫': <double?>[66, 57, 43, null, null],
  'hoodie': <double?>[70, 59, 46, null, null],
  '卫衣': <double?>[70, 59, 46, null, null],
  'vest': <double?>[60, null, 42, null, null],
  '背心': <double?>[60, null, 42, null, null],
  'blouse': <double?>[64, 58, 42, null, null],
  '雪纺衫': <double?>[64, 58, 42, null, null],

  // -------------------- 外套 --------------------
  'jacket': <double?>[70, 60, 46, null, null],
  '外套': <double?>[70, 60, 46, null, null],
  'coat': <double?>[95, 60, 47, null, null],
  '风衣': <double?>[95, 60, 47, null, null],
  'down': <double?>[82, 61, 48, null, null],
  '棉服': <double?>[82, 61, 48, null, null],
  'suit': <double?>[74, 60, 46, null, null],
  '西装': <double?>[74, 60, 46, null, null],
  'cardigan': <double?>[72, 58, 44, null, null],
  '开衫': <double?>[72, 58, 44, null, null],

  // -------------------- 下装（裤） --------------------
  'jeans': <double?>[null, null, null, 100, null],
  '牛仔裤': <double?>[null, null, null, 100, null],
  'trousers': <double?>[null, null, null, 100, null],
  '休闲裤': <double?>[null, null, null, 100, null],
  'shorts': <double?>[null, null, null, 45, null],
  '短裤': <double?>[null, null, null, 45, null],
  'leggings': <double?>[null, null, null, 95, null],
  '打底裤': <double?>[null, null, null, 95, null],

  // -------------------- 下装（裙） --------------------
  'skirt': <double?>[null, null, null, null, 55],
  '半身裙': <double?>[null, null, null, null, 55],

  // -------------------- 连衣裙 --------------------
  'dress': <double?>[95, null, 40, null, 95],
  '连衣裙': <double?>[95, null, 40, null, 95],
};

/// 分类兜底默认值（子分类未命中时使用）。
/// `[衣长, 袖长, 肩宽, 裤长, 裙长]`。
const Map<String, List<double?>> _kCategoryFallback = <String, List<double?>>{
  'top': <double?>[68, 22, 44, null, null],
  'outer': <double?>[78, 60, 47, null, null],
  'bottom': <double?>[null, null, null, 100, null],
  'shoes': <double?>[null, null, null, null, null],
  'accessory': <double?>[null, null, null, null, null],
};

/// 查品类默认尺寸：先按子分类（含中文别名），再按分类兜底。
List<double?> _defaultsFor(String category, String subcategory) {
  final List<double?>? exact = _kGarmentDefaults[subcategory];
  if (exact != null) return exact;
  // 子分类码大小写归一（如 'TShirt'）。
  final List<double?>? ci = _kGarmentDefaults[subcategory.toLowerCase()];
  if (ci != null) return ci;
  return _kCategoryFallback[category] ??
      const <double?>[null, null, null, null, null];
}

/// 品类默认尺寸（未录入时的兜底值）。
ItemMeasurements defaultMeasurementsFor(String category, String subcategory) {
  final List<double?> d = _defaultsFor(category, subcategory);
  return ItemMeasurements(
    lengthCm: d[0],
    sleeveCm: d[1],
    shoulderCm: d[2],
    pantCm: d[3],
    dressCm: d[4],
  );
}

/// 品类默认的**判断用长度**（cm）：
/// - 上装 / 外套 → 衣长；
/// - 连衣裙 → 裙长（连衣裙按裙长判断）；
/// - 裤装 → 裤长；
/// - 半身裙 → 裙长。
///
/// 返回 null 表示该品类不做长度判断（鞋 / 配饰等）。
double? defaultLengthFor(String category, String subcategory) {
  return effectiveLengthFor(
    category: category,
    subcategory: subcategory,
    measurements: const ItemMeasurements(),
  );
}

/// 衣物**实际生效**的判断用长度（cm）：用户录入值优先，品类默认值兜底。
///
/// - [category] / [subcategory]：衣物分类码；
/// - [measurements]：用户录入的尺寸（可空）。
double? effectiveLengthFor({
  required String category,
  required String subcategory,
  ItemMeasurements? measurements,
}) {
  final ItemMeasurements m = measurements ?? const ItemMeasurements();
  final ItemMeasurements d = defaultMeasurementsFor(category, subcategory);

  // 连衣裙：优先裙长，其次衣长。
  if (subcategory == '连衣裙' || subcategory == 'dress') {
    return m.dressCm ?? m.lengthCm ?? d.dressCm ?? d.lengthCm;
  }
  switch (category) {
    case 'bottom':
      // 裤类优先裤长；半身裙用裙长。
      if (subcategory == '半身裙' || subcategory == 'skirt') {
        return m.dressCm ?? d.dressCm;
      }
      return m.pantCm ?? d.pantCm;
    case 'top':
    case 'outer':
      return m.lengthCm ?? d.lengthCm;
    default:
      return null; // 鞋 / 配饰不做长度判断。
  }
}

/// 衣物默认展示宽度（cm，正面投影），试穿贴图横向定位用。
double defaultGarmentWidth({
  required String category,
  required String subcategory,
}) {
  if (subcategory == '连衣裙' || subcategory == 'dress') return 55;
  switch (category) {
    case 'outer':
      return 58;
    case 'bottom':
      return subcategory == '短裤' || subcategory == 'shorts' ? 42 : 40;
    case 'top':
      return 52;
    default:
      return 50;
  }
}
