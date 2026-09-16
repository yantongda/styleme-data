import 'package:uuid/uuid.dart';

/// 洗衣批次类型常量。
class LaundryBatchType {
  /// 洗涤批次。
  static const String wash = 'wash';

  /// 晾晒批次。
  static const String dry = 'dry';
}

/// 洗衣/晾晒批次（laundry_batch 表）。
///
/// 一批衣物进入「洗涤中」时建 wash 批次，晾晒时新增 dry 批次；
/// 单品通过 wardrobe_items.batch_id 关联，批次删除时批量清空。
/// 所有数据仅存本地 SQLCipher 数据库，无任何网络上传。
class LaundryBatch {
  /// 唯一标识（UUID）。
  final String id;

  /// 批次类型：wash / dry（见 [LaundryBatchType]）。
  final String batchType;

  /// 创建时间（ISO8601）。
  final String createdAt;

  /// 备注（如「深色衣物」「第 3 批」；空串表示无）。
  final String note;

  const LaundryBatch({
    required this.id,
    required this.batchType,
    required this.createdAt,
    this.note = '',
  });

  /// 创建新批次（自动生成 UUID 与时间戳）。
  factory LaundryBatch.create({
    String batchType = LaundryBatchType.wash,
    String note = '',
  }) {
    return LaundryBatch(
      id: const Uuid().v4(),
      batchType: batchType,
      createdAt: DateTime.now().toIso8601String(),
      note: note,
    );
  }

  /// 由数据库行映射。
  factory LaundryBatch.fromMap(Map<String, Object?> map) {
    return LaundryBatch(
      id: map['id'] as String,
      batchType: (map['batch_type'] as String?) ?? LaundryBatchType.wash,
      createdAt: map['created_at'] as String? ?? '',
      note: (map['note'] as String?) ?? '',
    );
  }

  /// 转换为数据库行。
  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'batch_type': batchType,
        'created_at': createdAt,
        'note': note,
      };

  @override
  String toString() =>
      'LaundryBatch(id: $id, type: $batchType, note: $note)';
}
