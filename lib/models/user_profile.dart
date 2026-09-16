import 'dart:convert';

import '../core/constants.dart';

/// 肤色基调（用于配色推荐）。
///
/// 以字符串存储（cool / warm / neutral），便于 JSON 直存与后续扩展，
/// [kSkinToneOptions] 提供可显示的候选与中文标签。
class SkinToneOption {
  final String value;
  final String label;
  const SkinToneOption(this.value, this.label);
}

/// 肤色候选（冷白 / 暖黄 / 中性）。
const List<SkinToneOption> kSkinToneOptions = <SkinToneOption>[
  SkinToneOption('cool', '冷白'),
  SkinToneOption('warm', '暖黄'),
  SkinToneOption('neutral', '中性'),
];

/// 风格偏好预设（多选）。
const List<String> kStylePresets = <String>[
  '通勤',
  '休闲',
  '街头',
  '法式',
  '运动',
  '约会',
];

/// 常去场合预设（多选）。
const List<String> kOccasionPresets = <String>[
  '上班',
  '约会',
  '运动',
  '旅行',
  '居家',
];

/// 将肤色字符串转为可读中文标签；未知值回退为原字符串。
String skinToneLabel(String value) {
  for (final SkinToneOption option in kSkinToneOptions) {
    if (option.value == value) return option.label;
  }
  return value;
}

/// AI 对用户的默认称呼（设置页可改；TTS 与 LLM Prompt 共用）。
///
/// 仅存本地，符合隐私红线；为空时回退本默认值。
const String kDefaultAppellation = '小主';

/// 用户档案。
///
/// 不可变数据类，所有修改通过 [copyWith] 生成新实例。
/// 列表类型（风格 / 场合）以 JSON 字符串存储；日期以 ISO8601 文本存储。
/// 数据库映射见 [toMap] / [fromMap]，详细结构见 core/database_helper.dart。
class UserProfile {
  final int id;
  final double? height; // 身高 (cm)
  final double? weight; // 体重 (kg)
  final double? shoulder; // 肩宽 (cm)
  final double? bust; // 胸围 (cm)
  final double? waist; // 腰围 (cm)
  final double? hip; // 臀围 (cm)
  final String skinTone; // cool / warm / neutral
  final String hairStyle; // 发型描述
  final List<String> stylePreferences; // 风格偏好（JSON 存储）
  final List<String> occasions; // 常去场合（JSON 存储）
  final String gender; // 性别码：female / male / ''（未填写）
  final String birthDate; // 生日（'yyyy-MM-dd'，空为未填写）
  final String appellation; // AI 对用户的称呼（默认『小主』，TTS/LLM 共用）
  final DateTime createdAt;
  final DateTime updatedAt;

  const UserProfile({
    this.id = kSingleUserId,
    this.height,
    this.weight,
    this.shoulder,
    this.bust,
    this.waist,
    this.hip,
    this.skinTone = 'warm',
    this.hairStyle = '',
    this.stylePreferences = const <String>[],
    this.occasions = const <String>[],
    this.gender = kGenderUnspecified,
    this.birthDate = '',
    this.appellation = kDefaultAppellation,
    required this.createdAt,
    required this.updatedAt,
  });

  /// 性别中文标签（女 / 男 / 未填写），供 UI 与 LLM Prompt 使用。
  String get genderLabelText => genderLabel(gender);

  /// AI 实际使用的称呼：用户未填写时回退默认『小主』。
  String get appellationOrDefault =>
      appellation.isEmpty ? kDefaultAppellation : appellation;

  /// 拼接 TTS 播报前缀：『<称呼>，<内容>』（如『小主，今天为你推荐…』）。
  String speakWithAppellation(String content) =>
      '$appellationOrDefault，$content';

  /// 年龄（由 [birthDate] 按当前日期推导）；未填写或格式非法返回 null。
  int? get age {
    if (birthDate.isEmpty) return null;
    final DateTime? born = DateTime.tryParse(birthDate);
    if (born == null) return null;
    final DateTime now = DateTime.now();
    int years = now.year - born.year;
    final bool beforeBirthday = now.month < born.month ||
        (now.month == born.month && now.day < born.day);
    if (beforeBirthday) years -= 1;
    return years < 0 || years > 120 ? null : years;
  }

  /// 年龄区间标签（如「25-29岁」），供 LLM Prompt 使用。
  ///
  /// 隐私：Prompt 只上传**区间**，不上传具体出生日期（最小化原则）。
  String get ageBracket {
    final int? a = age;
    if (a == null) return '';
    final int lower = (a ~/ 5) * 5;
    return '$lower-${lower + 4}岁';
  }

  /// 首次启动时的默认档案：身高 160、体重 50、暖肤色、通勤风格。
  factory UserProfile.initial() {
    final DateTime now = DateTime.now();
    return UserProfile(
      id: kSingleUserId,
      height: 160,
      weight: 50,
      skinTone: 'warm',
      hairStyle: '',
      stylePreferences: const <String>['通勤'],
      occasions: const <String>[],
      appellation: kDefaultAppellation,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// 生成修改后的副本。
  ///
  /// 以 `clearXxx = true` 将对应数值 / 文本字段置空，便于表单清空。
  UserProfile copyWith({
    int? id,
    double? height,
    bool clearHeight = false,
    double? weight,
    bool clearWeight = false,
    double? shoulder,
    bool clearShoulder = false,
    double? bust,
    bool clearBust = false,
    double? waist,
    bool clearWaist = false,
    double? hip,
    bool clearHip = false,
    String? skinTone,
    String? hairStyle,
    bool clearHairStyle = false,
    List<String>? stylePreferences,
    List<String>? occasions,
    String? gender,
    String? birthDate,
    String? appellation,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return UserProfile(
      id: id ?? this.id,
      height: clearHeight ? null : (height ?? this.height),
      weight: clearWeight ? null : (weight ?? this.weight),
      shoulder: clearShoulder ? null : (shoulder ?? this.shoulder),
      bust: clearBust ? null : (bust ?? this.bust),
      waist: clearWaist ? null : (waist ?? this.waist),
      hip: clearHip ? null : (hip ?? this.hip),
      skinTone: skinTone ?? this.skinTone,
      hairStyle: clearHairStyle ? '' : (hairStyle ?? this.hairStyle),
      stylePreferences: stylePreferences ?? this.stylePreferences,
      occasions: occasions ?? this.occasions,
      gender: gender ?? this.gender,
      birthDate: birthDate ?? this.birthDate,
      appellation: appellation ?? this.appellation,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 由数据库行映射为档案（字段容错，损坏数据回退默认值）。
  factory UserProfile.fromMap(Map<String, Object?> map) {
    return UserProfile(
      id: (map['id'] as int?) ?? kSingleUserId,
      height: (map['height'] as num?)?.toDouble(),
      weight: (map['weight'] as num?)?.toDouble(),
      shoulder: (map['shoulder'] as num?)?.toDouble(),
      bust: (map['bust'] as num?)?.toDouble(),
      waist: (map['waist'] as num?)?.toDouble(),
      hip: (map['hip'] as num?)?.toDouble(),
      skinTone: (map['skin_tone'] as String?) ?? 'warm',
      hairStyle: (map['hair_style'] as String?) ?? '',
      stylePreferences: _decodeList(map['style_preferences']),
      occasions: _decodeList(map['occasions']),
      // v10 新增列：旧库查询结果无此字段时回退默认（未填写），不阻断读取。
      gender: (map['gender'] as String?) ?? kGenderUnspecified,
      birthDate: (map['birth_date'] as String?) ?? '',
      // v15 新增列：AI 对用户的称呼（默认『小主』）。
      appellation: (map['appellation'] as String?) ?? kDefaultAppellation,
      createdAt: DateTime.parse(
        map['created_at'] as String? ?? DateTime.now().toIso8601String(),
      ),
      updatedAt: DateTime.parse(
        map['updated_at'] as String? ?? DateTime.now().toIso8601String(),
      ),
    );
  }

  /// 转换为数据库行（列表 → JSON 文本；日期 → ISO8601）。
  ///
  /// 所有值均为参数化写入（见 database_helper 的 insert），此处仅负责映射。
  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'height': height,
      'weight': weight,
      'shoulder': shoulder,
      'bust': bust,
      'waist': waist,
      'hip': hip,
      'skin_tone': skinTone,
      'hair_style': hairStyle,
      'style_preferences': jsonEncode(stylePreferences),
      'occasions': jsonEncode(occasions),
      'gender': gender,
      'birth_date': birthDate,
      'appellation': appellation,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// JSON 序列化（导出 / 调试用，切勿打印到日志以免泄露本地数据）。
  Map<String, Object?> toJson() => toMap();

  @override
  String toString() {
    return 'UserProfile(id: $id, height: $height, weight: $weight, '
        'skinTone: $skinTone, styles: $stylePreferences, occasions: $occasions)';
  }
}

/// 将 JSON 字符串解码为字符串列表（容错，损坏数据回退空列表）。
List<String> _decodeList(Object? value) {
  if (value == null) return const <String>[];
  if (value is String) {
    try {
      final dynamic decoded = jsonDecode(value);
      if (decoded is List<dynamic>) {
        return decoded.map((dynamic e) => e.toString()).toList();
      }
    } catch (_) {
      // 损坏数据回退为空列表，不阻断读取。
    }
  }
  return const <String>[];
}
