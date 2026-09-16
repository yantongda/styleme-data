import 'package:uuid/uuid.dart';

/// 临时位置记录。
///
/// 语音「把X先放Y」时由 [TemporaryLocationService] 写入一行：记录单品当前
/// 的**原位置** [fromZoneId]（供「X归位了」精确恢复），保存临时位置名
/// [tempLocationName] 与提醒时间 [remindAt]；归位后置 [isReturned]=true
/// 并取消通知。全程本地，零网络。
class TemporaryLocation {
  /// 主键。
  final String id;

  /// 关联单品 id（wardrobe_items.id）。
  final String itemId;

  /// 临时位置名（如「沙发」「椅子上」）。
  final String tempLocationName;

  /// 单品被放到临时位置前的原位置（分区 id 或文字位置），供归位恢复。
  final String fromZoneId;

  /// 创建时间（ISO8601）。
  final String createdAt;

  /// 提醒时间（ISO8601）；空串表示未设置提醒。
  final String remindAt;

  /// 是否已归位（0=在临时位置，1=已归位）。
  final bool isReturned;

  const TemporaryLocation({
    required this.id,
    required this.itemId,
    this.tempLocationName = '',
    this.fromZoneId = '',
    this.createdAt = '',
    this.remindAt = '',
    this.isReturned = false,
  });

  /// 新建（自动生成 UUID 与创建时间）。
  factory TemporaryLocation.create({
    required String itemId,
    required String tempLocationName,
    String fromZoneId = '',
    String remindAt = '',
  }) {
    final String now = DateTime.now().toIso8601String();
    return TemporaryLocation(
      id: const Uuid().v4(),
      itemId: itemId,
      tempLocationName: tempLocationName,
      fromZoneId: fromZoneId,
      createdAt: now,
      remindAt: remindAt,
      isReturned: false,
    );
  }

  /// 由数据库行映射（缺失字段回退默认值，兼容旧库）。
  factory TemporaryLocation.fromMap(Map<String, Object?> map) {
    return TemporaryLocation(
      id: map['id'] as String,
      itemId: map['item_id'] as String,
      tempLocationName: (map['temp_location_name'] as String?) ?? '',
      fromZoneId: (map['from_zone_id'] as String?) ?? '',
      createdAt: (map['created_at'] as String?) ?? '',
      remindAt: (map['remind_at'] as String?) ?? '',
      isReturned: (map['is_returned'] as int?) == 1,
    );
  }

  /// 转换为数据库行。
  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'item_id': itemId,
        'temp_location_name': tempLocationName,
        'from_zone_id': fromZoneId,
        'created_at': createdAt,
        'remind_at': remindAt,
        'is_returned': isReturned ? 1 : 0,
      };

  TemporaryLocation copyWith({
    String? tempLocationName,
    String? fromZoneId,
    String? remindAt,
    bool? isReturned,
  }) {
    return TemporaryLocation(
      id: id,
      itemId: itemId,
      tempLocationName: tempLocationName ?? this.tempLocationName,
      fromZoneId: fromZoneId ?? this.fromZoneId,
      createdAt: createdAt,
      remindAt: remindAt ?? this.remindAt,
      isReturned: isReturned ?? this.isReturned,
    );
  }
}
