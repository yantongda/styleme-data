import 'constants.dart';

/// 语音描述解析结果（录入向导用）。
class ItemDescription {
  final String category;
  final String subcategory;
  final String color;
  final String name;

  const ItemDescription({
    required this.category,
    required this.subcategory,
    required this.color,
    required this.name,
  });
}

/// 语音存放位置解析结果（四级联动字段）。
class StorageLocation {
  final String room;
  final String furniture;
  final String zone;
  final String layer;

  const StorageLocation({
    this.room = '',
    this.furniture = '',
    this.zone = '',
    this.layer = '',
  });
}

/// 语音录入解析纯函数（便于单元测试）：
/// - [parseItemDescription]：从一句话解析品类 / 子分类 / 颜色 / 名称；
/// - [parseStorageLocation]：从一句话解析存放位置（房间/家具/区域/层数）。
class VoiceCaptureParser {
  VoiceCaptureParser._();

  /// 解析单品描述，如「白色T恤」「蓝色牛仔裤」「一件黑色的外套」。
  ///
  /// 规则（按优先级）：
  /// 1. 颜色：命中 [kColorMap] 中文名；
  /// 2. 子分类：命中 [kSubcategoryMap] 中文（含分类与子分类码）；
  /// 3. 品类词兜底：上衣/下装/外套/鞋/配饰；
  /// 4. 全部未命中 → 默认上衣（top）。
  static ItemDescription parseItemDescription(String text) {
    final String t = text.trim();
    String color = '';
    String category = '';
    String subcategory = '';
    String name = '';

    // 1) 颜色。
    for (final String c in kColorMap.keys) {
      if (t.contains(c)) {
        color = c;
        break;
      }
    }

    // 2) 子分类（优先，更具体）。
    for (final MapEntry<String, Map<String, String>> cat
        in kSubcategoryMap.entries) {
      for (final MapEntry<String, String> sub in cat.value.entries) {
        if (t.contains(sub.value)) {
          category = cat.key;
          subcategory = sub.key;
          name = sub.value;
          break;
        }
      }
      if (category.isNotEmpty) break;
    }

    // 3) 品类词兜底。
    if (category.isEmpty) {
      const Map<String, String> catWords = <String, String>{
        '上衣': 'top',
        '上装': 'top',
        '下装': 'bottom',
        '裤子': 'bottom',
        '裙': 'bottom',
        '外套': 'outer',
        '大衣': 'outer',
        '鞋': 'shoes',
        '配饰': 'accessory',
        '包': 'accessory',
        '帽': 'accessory',
      };
      for (final MapEntry<String, String> e in catWords.entries) {
        if (t.contains(e.key)) {
          category = e.value;
          break;
        }
      }
    }

    if (category.isEmpty) category = 'top'; // 兜底默认上衣。

    // 名称：颜色 + 子分类（如「白色T恤」）。
    if (name.isEmpty) name = categoryLabel(category);
    final String full = '$color$name';
    return ItemDescription(
      category: category,
      subcategory: subcategory,
      color: color,
      name: full.trim().isEmpty ? categoryLabel(category) : full.trim(),
    );
  }

  /// 解析存放位置，如「挂在主卧衣柜的挂区」「放在玄关鞋柜」。
  ///
  /// 规则：按 [kStorageRoomOptions] / 家具词表 / 区域词表逐级匹配首个命中。
  static StorageLocation parseStorageLocation(String text) {
    final String t = text.trim();
    String room = '';
    String furniture = '';
    String zone = '';
    String layer = '';

    // 房间。
    for (final String r in kStorageRoomOptions) {
      if (t.contains(r)) {
        room = r;
        break;
      }
    }
    // 口语映射：卧室 → 主卧（默认）。
    if (room.isEmpty && t.contains('卧室')) room = '主卧';

    // 家具（跨房间词表）。
    final Set<String> allFurniture = <String>{
      for (final List<String> list in kStorageFurnitureByRoom.values) ...list,
    };
    for (final String f in allFurniture) {
      if (t.contains(f)) {
        furniture = f;
        break;
      }
    }
    // 家具未命中但房间已有时，取该房间第一个家具作为默认？不——保持为空更准确。

    // 区域（跨家具词表）。
    final Set<String> allZones = <String>{
      for (final List<String> list in kStorageZoneByFurniture.values) ...list,
    };
    for (final String z in allZones) {
      if (t.contains(z)) {
        zone = z;
        break;
      }
    }

    // 层数：第 N 层 / N 层 / 上层/中层/下层（支持中文数字一二三四五）。
    const Map<String, String> chineseDigits = <String, String>{
      '一': '1',
      '二': '2',
      '三': '3',
      '四': '4',
      '五': '5',
    };
    if (t.contains('第') && t.contains('层')) {
      final RegExpMatch? m =
          RegExp(r'第\s*([1-5一二三四五])\s*层').firstMatch(t);
      if (m != null) {
        final String d = m.group(1)!;
        layer = '第${chineseDigits[d] ?? d}层';
      }
    }
    if (layer.isEmpty && t.contains('上层')) layer = '第1层';
    if (layer.isEmpty && t.contains('中层')) layer = '第2层';
    if (layer.isEmpty && t.contains('下层')) layer = '第3层';

    return StorageLocation(
      room: room,
      furniture: furniture,
      zone: zone,
      layer: layer,
    );
  }

  /// 从一句话解析身高/体重，如「身高175体重65」「175，65」。
  ///
  /// 返回 (身高cm?, 体重kg?)；解析不到返回 null。
  static (double?, double?) parseBodyNumbers(String text) {
    final String t = text.trim();
    double? height;
    double? weight;

    // 带单位：标签「身高175 / 体重65」或显式单位「175厘米 / 65公斤」。
    final RegExpMatch? hMatch =
        RegExp(r'身高\s*(\d{2,3})').firstMatch(t) ??
            RegExp(r'(\d{2,3})\s*(?:厘米|公分|cm|CM)').firstMatch(t);
    final RegExpMatch? wMatch =
        RegExp(r'体重\s*(\d{2,3})').firstMatch(t) ??
            RegExp(r'(\d{2,3})\s*(?:公斤|千克|kg|KG)').firstMatch(t);
    if (hMatch != null) height = double.tryParse(hMatch.group(1)!);
    if (wMatch != null) weight = double.tryParse(wMatch.group(1)!);

    if (height == null || weight == null) {
      // 兜底：裸数字序列「175，65」（先高后重）。
      final List<double> nums = RegExp(r'\d{2,3}')
          .allMatches(t)
          .map((RegExpMatch m) => double.tryParse(m.group(0)!))
          .whereType<double>()
          .toList();
      if (nums.length >= 2) {
        height ??= nums[0];
        weight ??= nums[1];
      }
    }

    // 合理性约束：身高 100~230cm、体重 25~200kg。
    if (height != null && (height < 100 || height > 230)) height = null;
    if (weight != null && (weight < 25 || weight > 200)) weight = null;
    if (height == null && weight == null) return (null, null);
    return (height, weight);
  }
}
