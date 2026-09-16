/// 家具（衣柜 / 鞋柜 / 抽屉柜等）与分区标注模型。
///
/// - [StorageFurniture]：一件可拍照的收纳家具，照片用于位置指引时高亮分区；
/// - [StorageZone]：家具照片上的一个分区（归一化坐标 0..1），衣物存放落点。
///
/// 所有数据仅存本地 SQLCipher 数据库与沙盒照片，无任何网络上传。
library;

import 'package:uuid/uuid.dart';

/// 家具类型码常量（与 kFurnitureTypeMap 对应）。
class FurnitureType {
  static const String wardrobe = 'wardrobe';
  static const String shoeCabinet = 'shoe_cabinet';
  static const String drawerCabinet = 'drawer_cabinet';
  static const String other = 'other';
}

/// 分区类型码常量（与 kZoneTypeMap 对应）。
class ZoneType {
  static const String rail = 'rail';
  static const String shelf = 'shelf';
  static const String drawer = 'drawer';
  static const String other = 'other';
}

/// 收纳家具。
class StorageFurniture {
  /// 唯一标识（UUID）。
  final String id;

  /// 名称（如「主卧衣柜」「玄关鞋柜」）。
  final String name;

  /// 类型码：wardrobe / shoe_cabinet / drawer_cabinet / other。
  final String type;

  /// 家具照片路径（沙盒 storage_photos/ 下）；空串表示未拍照。
  final String photoPath;

  final DateTime createdAt;
  final DateTime updatedAt;

  const StorageFurniture({
    required this.id,
    required this.name,
    this.type = FurnitureType.wardrobe,
    this.photoPath = '',
    required this.createdAt,
    required this.updatedAt,
  });

  /// 创建新家具（自动生成 UUID 与时间戳）。
  factory StorageFurniture.create({
    required String name,
    String type = FurnitureType.wardrobe,
    String photoPath = '',
  }) {
    final DateTime now = DateTime.now();
    return StorageFurniture(
      id: const Uuid().v4(),
      name: name,
      type: type,
      photoPath: photoPath,
      createdAt: now,
      updatedAt: now,
    );
  }

  StorageFurniture copyWith({
    String? name,
    String? type,
    String? photoPath,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return StorageFurniture(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      photoPath: photoPath ?? this.photoPath,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory StorageFurniture.fromMap(Map<String, Object?> map) {
    return StorageFurniture(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      type: (map['type'] as String?) ?? FurnitureType.wardrobe,
      photoPath: (map['photo_path'] as String?) ?? '',
      createdAt: DateTime.parse(
          map['created_at'] as String? ?? DateTime.now().toIso8601String()),
      updatedAt: DateTime.parse(
          map['updated_at'] as String? ?? DateTime.now().toIso8601String()),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'type': type,
      'photo_path': photoPath,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

/// 家具照片上的一个分区。
///
/// 坐标均为**归一化**值（0..1，相对照片宽高），与照片实际尺寸解耦：
/// 展示时乘以控件尺寸即可，缩放 / 换机不失效。
class StorageZone {
  /// 唯一标识（UUID）。
  final String id;

  /// 所属家具 id（storage_furniture.id）。
  final String furnitureId;

  /// 分区名（如「A区」「挂区」「第2层」）。
  final String zoneName;

  /// 类型码：rail / shelf / drawer / other。
  final String zoneType;

  /// 归一化坐标（0..1）。
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  /// 排序序号（自上而下 / 自左而右）。
  final int sortOrder;

  final DateTime createdAt;
  final DateTime updatedAt;

  const StorageZone({
    required this.id,
    required this.furnitureId,
    required this.zoneName,
    this.zoneType = ZoneType.shelf,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  /// 创建新分区（自动生成 UUID 与时间戳）。
  factory StorageZone.create({
    required String furnitureId,
    required String zoneName,
    String zoneType = ZoneType.shelf,
    required double x1,
    required double y1,
    required double x2,
    required double y2,
    int sortOrder = 0,
  }) {
    final DateTime now = DateTime.now();
    return StorageZone(
      id: const Uuid().v4(),
      furnitureId: furnitureId,
      zoneName: zoneName,
      zoneType: zoneType,
      x1: x1.clamp(0.0, 1.0),
      y1: y1.clamp(0.0, 1.0),
      x2: x2.clamp(0.0, 1.0),
      y2: y2.clamp(0.0, 1.0),
      sortOrder: sortOrder,
      createdAt: now,
      updatedAt: now,
    );
  }

  StorageZone copyWith({
    String? furnitureId,
    String? zoneName,
    String? zoneType,
    double? x1,
    double? y1,
    double? x2,
    double? y2,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return StorageZone(
      id: id,
      furnitureId: furnitureId ?? this.furnitureId,
      zoneName: zoneName ?? this.zoneName,
      zoneType: zoneType ?? this.zoneType,
      x1: x1 ?? this.x1,
      y1: y1 ?? this.y1,
      x2: x2 ?? this.x2,
      y2: y2 ?? this.y2,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory StorageZone.fromMap(Map<String, Object?> map) {
    return StorageZone(
      id: map['id'] as String,
      furnitureId: (map['furniture_id'] as String?) ?? '',
      zoneName: (map['zone_name'] as String?) ?? '',
      zoneType: (map['zone_type'] as String?) ?? ZoneType.shelf,
      x1: ((map['x1'] as num?) ?? 0).toDouble(),
      y1: ((map['y1'] as num?) ?? 0).toDouble(),
      x2: ((map['x2'] as num?) ?? 0).toDouble(),
      y2: ((map['y2'] as num?) ?? 0).toDouble(),
      sortOrder: (map['sort_order'] as int?) ?? 0,
      createdAt: DateTime.parse(
          map['created_at'] as String? ?? DateTime.now().toIso8601String()),
      updatedAt: DateTime.parse(
          map['updated_at'] as String? ?? DateTime.now().toIso8601String()),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'furniture_id': furnitureId,
      'zone_name': zoneName,
      'zone_type': zoneType,
      'x1': x1,
      'y1': y1,
      'x2': x2,
      'y2': y2,
      'sort_order': sortOrder,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// 分区完整描述（用于语音播报，如「衣柜B区 层板」）。
  String describe(String furnitureName) {
    return '$furnitureName$zoneName';
  }
}
