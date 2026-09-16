import 'package:uuid/uuid.dart';

/// 位置变更类型码常量。
class LocationChangeType {
  static const String move = 'move';
  static const String washReturn = 'wash_return';
  static const String seasonal = 'seasonal';
  static const String temporary = 'temporary';
  static const String relayout = 'relayout';

  /// 临时位置归位（从临时位置恢复到 from_zone_id）。
  static const String temporaryReturn = 'temporary_return';

  /// 类型码 → 中文（用于历史时间线展示 / 语音播报）。
  static String label(String code) {
    switch (code) {
      case move:
        return '移动';
      case washReturn:
        return '洗后归位';
      case seasonal:
        return '换季收纳';
      case temporary:
        return '临时放置';
      case relayout:
        return '重新布置';
      case temporaryReturn:
        return '临时归位';
      default:
        return '移动';
    }
  }
}

/// 单品位置变更记录（location_history 表）。
///
/// 「当前位置」以**最新一条记录**的 to_zone_id 为准；历史记录用于
/// 找回衣物（判断最近在哪）与洗后归位（恢复原位置）。
///
/// 所有数据仅存本地 SQLCipher 数据库，无任何网络上传。
class LocationHistory {
  /// 唯一标识（UUID）。
  final String id;

  /// 单品 id（wardrobe_items.id）。
  final String itemId;

  /// 变更前分区 id（可为空串 = 无分区 / 首条记录）。
  final String fromZoneId;

  /// 变更后分区 id（可为空串 = 移出分区，仅保留文字位置）。
  final String toZoneId;

  /// 变更类型：move / wash_return / seasonal / temporary / relayout。
  final String changeType;

  /// 变更时间（ISO 8601）。
  final DateTime changedAt;

  /// 备注（如「换季收纳」「洗衣机」）。
  final String note;

  const LocationHistory({
    required this.id,
    required this.itemId,
    required this.fromZoneId,
    required this.toZoneId,
    required this.changeType,
    required this.changedAt,
    this.note = '',
  });

  /// 创建新记录（自动生成 UUID 与时间戳）。
  factory LocationHistory.create({
    required String itemId,
    required String fromZoneId,
    required String toZoneId,
    required String changeType,
    DateTime? changedAt,
    String note = '',
  }) {
    return LocationHistory(
      id: const Uuid().v4(),
      itemId: itemId,
      fromZoneId: fromZoneId,
      toZoneId: toZoneId,
      changeType: changeType,
      changedAt: changedAt ?? DateTime.now(),
      note: note,
    );
  }

  LocationHistory copyWith({
    String? itemId,
    String? fromZoneId,
    String? toZoneId,
    String? changeType,
    DateTime? changedAt,
    String? note,
  }) {
    return LocationHistory(
      id: id,
      itemId: itemId ?? this.itemId,
      fromZoneId: fromZoneId ?? this.fromZoneId,
      toZoneId: toZoneId ?? this.toZoneId,
      changeType: changeType ?? this.changeType,
      changedAt: changedAt ?? this.changedAt,
      note: note ?? this.note,
    );
  }

  factory LocationHistory.fromMap(Map<String, Object?> map) {
    return LocationHistory(
      id: map['id'] as String,
      itemId: (map['item_id'] as String?) ?? '',
      fromZoneId: (map['from_zone_id'] as String?) ?? '',
      toZoneId: (map['to_zone_id'] as String?) ?? '',
      changeType: (map['change_type'] as String?) ?? LocationChangeType.move,
      changedAt: DateTime.parse(
        map['changed_at'] as String? ?? DateTime.now().toIso8601String(),
      ),
      note: (map['note'] as String?) ?? '',
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'item_id': itemId,
      'from_zone_id': fromZoneId,
      'to_zone_id': toZoneId,
      'change_type': changeType,
      'changed_at': changedAt.toIso8601String(),
      'note': note,
    };
  }

  /// 历史条目展示文本（如「从衣柜A区移到储物箱（换季收纳）」）。
  String describe({String fromZone = '', String toZone = ''}) {
    final String from = fromZone.isEmpty ? '原位置' : fromZone;
    final String to = toZone.isEmpty ? '无分区' : toZone;
    final String type = LocationChangeType.label(changeType);
    return '从$from移到$to（$type${note.isEmpty ? '' : ' · $note'}）';
  }
}
