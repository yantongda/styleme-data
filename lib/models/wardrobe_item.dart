import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../services/garment_keypoints.dart';
import 'item_measurements.dart';

/// 衣橱单品。
///
/// 不可变数据类，所有修改通过 [copyWith] 生成新实例。
/// 枚举字段（category / subcategory / fit / pattern / season）存储**枚举码**，
/// 展示时经 core/constants.dart 的 label 函数转为中文；颜色与存放位置
/// 直接存储中文（面向用户，且无歧义）。
class WardrobeItem {
  /// 唯一标识（UUID）。
  final String id;

  /// 名称（可为空，保存时自动生成）。
  final String name;

  /// 分类：top / bottom / outer / shoes / accessory。
  final String category;

  /// 子分类：tshirt / shirt / jeans / dress / sneakers 等（见常量表）。
  final String subcategory;

  /// 颜色（中文名，如 '黑色'）。
  final String color;

  /// 颜色十六进制色值（如 '#000000'），用于色板展示。
  final String colorHex;

  /// 材质（中文，如 '棉'）。
  final String material;

  /// 版型：slim / regular / loose / oversize。
  final String fit;

  /// 图案：solid / stripe / check / print。
  final String pattern;

  /// 季节：spring / summer / autumn / winter / all。
  final String season;

  /// 风格标签（中文，逗号拼接，如 '通勤、极简'）；离线标签兜底系统的维度之一。
  final String style;

  /// 自定义 / 未匹配标签（无限扩展），JSON 序列化存于 custom_tags 列。
  final List<String> customTags;

  /// AI 识别建议品类（可空）：待模型就位后由识别结果回填，供用户确认。
  final String? aiSuggestedCategory;

  /// AI 结果是否经用户确认（默认 false）。
  final bool isAiVerified;

  /// 衣物物理尺寸（cm，选填），JSON 序列化存于 measurements 列；
  /// 试穿预览按此摆放衣物与判断衣长，未填项由品类默认值兜底。
  final ItemMeasurements measurements;

  /// 原图路径（沙盒 wardrobe_images/ 下）。
  final String imagePath;

  /// 缩略图路径（沙盒 wardrobe_thumbs/ 下）。
  final String thumbPath;

  /// 标准化白底图路径（BackgroundSegmenter 输出），试穿贴图优先使用；
  /// 空串表示未生成，回退用缩略图 / 原图。
  final String standardizedImagePath;

  /// 衣物骨架（由 [extractGarmentKeypoints] 从标准化图提取），JSON 序列化存于
  /// `garment_skeleton` 列。v16 新增；为 null 表示未标准化或提取失败，试穿
  /// 预览回退为整图缩放。提供肩/腰/摆/袖口与四角关键点，供网格变形复用。
  final GarmentSkeleton? garmentSkeleton;

  /// 存放位置：房间。
  final String storageRoom;

  /// 存放位置：家具。
  final String storageFurniture;

  /// 存放位置：区域。
  final String storageZone;

  /// 存放位置：层数。
  final String storageLayer;

  /// 关联分区 id（storage_zone.id，位置指引图片化用）。
  /// 为空时回退到 [storagePath] 文字位置展示。
  final String zoneId;

  /// 穿着次数。
  final int wearCount;

  /// 洗涤次数。
  final int washCount;

  /// 是否在柜（false 表示已标记丢失）。
  final bool isActive;

  /// 生命周期状态：clean / worn_today / dirty / washing / drying /
  /// damaged / donated。推荐引擎仅推 clean 且在柜的单品。
  final String status;

  /// 最近穿着日期（ISO8601，仅记录到天），穿过的当天写入。
  final String lastWornDate;

  /// 所属洗衣批次 id（laundry_batch.id）；空串表示不在任何批次。
  final String batchId;

  /// 最近一次状态变更时间（ISO8601；空串 = 未记录）。
  final String statusChangedAt;

  /// 图片感知哈希（phash），用于录入去重；空串表示未计算。
  final String imageHash;

  final DateTime createdAt;
  final DateTime updatedAt;

  const WardrobeItem({
    required this.id,
    required this.name,
    required this.category,
    this.subcategory = '',
    this.color = '',
    this.colorHex = '',
    this.material = '',
    this.fit = '',
    this.pattern = '',
    this.season = '',
    this.style = '',
    this.customTags = const <String>[],
    this.aiSuggestedCategory,
    this.isAiVerified = false,
    this.measurements = const ItemMeasurements(),
    this.imagePath = '',
    this.thumbPath = '',
    this.standardizedImagePath = '',
    this.garmentSkeleton,
    this.storageRoom = '',
    this.storageFurniture = '',
    this.storageZone = '',
    this.storageLayer = '',
    this.zoneId = '',
    this.wearCount = 0,
    this.washCount = 0,
    this.isActive = true,
    this.status = 'clean',
    this.lastWornDate = '',
    this.batchId = '',
    this.statusChangedAt = '',
    this.imageHash = '',
    required this.createdAt,
    required this.updatedAt,
  });

  /// 创建新单品（自动生成 UUID 与时间戳）。
  factory WardrobeItem.create({
    required String name,
    required String category,
    String subcategory = '',
    String color = '',
    String colorHex = '',
    String material = '',
    String fit = '',
    String pattern = '',
    String season = '',
    String style = '',
    List<String> customTags = const <String>[],
    String? aiSuggestedCategory,
    bool isAiVerified = false,
    ItemMeasurements measurements = const ItemMeasurements(),
    String imagePath = '',
    String thumbPath = '',
    String standardizedImagePath = '',
    GarmentSkeleton? garmentSkeleton,
    String storageRoom = '',
    String storageFurniture = '',
    String storageZone = '',
    String storageLayer = '',
    String zoneId = '',
    String status = 'clean',
    String lastWornDate = '',
    String batchId = '',
    String statusChangedAt = '',
    String imageHash = '',
  }) {
    final DateTime now = DateTime.now();
    return WardrobeItem(
      id: const Uuid().v4(),
      name: name,
      category: category,
      subcategory: subcategory,
      color: color,
      colorHex: colorHex,
      material: material,
      fit: fit,
      pattern: pattern,
      season: season,
      style: style,
      customTags: customTags,
      aiSuggestedCategory: aiSuggestedCategory,
      isAiVerified: isAiVerified,
      measurements: measurements,
      imagePath: imagePath,
      thumbPath: thumbPath,
      standardizedImagePath: standardizedImagePath,
      garmentSkeleton: garmentSkeleton,
      storageRoom: storageRoom,
      storageFurniture: storageFurniture,
      storageZone: storageZone,
      storageLayer: storageLayer,
      zoneId: zoneId,
      status: status,
      lastWornDate: lastWornDate,
      batchId: batchId,
      statusChangedAt: statusChangedAt,
      imageHash: imageHash,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// 生成新实例；未传字段保持原值。
  WardrobeItem copyWith({
    String? name,
    String? category,
    String? subcategory,
    String? color,
    String? colorHex,
    String? material,
    String? fit,
    String? pattern,
    String? season,
    String? style,
    List<String>? customTags,
    String? aiSuggestedCategory,
    bool? isAiVerified,
    ItemMeasurements? measurements,
    String? imagePath,
    String? thumbPath,
    String? standardizedImagePath,
    GarmentSkeleton? garmentSkeleton,
    String? storageRoom,
    String? storageFurniture,
    String? storageZone,
    String? storageLayer,
    String? zoneId,
    int? wearCount,
    int? washCount,
    bool? isActive,
    String? status,
    String? lastWornDate,
    String? batchId,
    String? statusChangedAt,
    String? imageHash,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return WardrobeItem(
      id: id,
      name: name ?? this.name,
      category: category ?? this.category,
      subcategory: subcategory ?? this.subcategory,
      color: color ?? this.color,
      colorHex: colorHex ?? this.colorHex,
      material: material ?? this.material,
      fit: fit ?? this.fit,
      pattern: pattern ?? this.pattern,
      season: season ?? this.season,
      style: style ?? this.style,
      customTags: customTags ?? this.customTags,
      aiSuggestedCategory: aiSuggestedCategory ?? this.aiSuggestedCategory,
      isAiVerified: isAiVerified ?? this.isAiVerified,
      measurements: measurements ?? this.measurements,
      imagePath: imagePath ?? this.imagePath,
      thumbPath: thumbPath ?? this.thumbPath,
      standardizedImagePath: standardizedImagePath ?? this.standardizedImagePath,
      garmentSkeleton: garmentSkeleton ?? this.garmentSkeleton,
      storageRoom: storageRoom ?? this.storageRoom,
      storageFurniture: storageFurniture ?? this.storageFurniture,
      storageZone: storageZone ?? this.storageZone,
      storageLayer: storageLayer ?? this.storageLayer,
      zoneId: zoneId ?? this.zoneId,
      wearCount: wearCount ?? this.wearCount,
      washCount: washCount ?? this.washCount,
      isActive: isActive ?? this.isActive,
      status: status ?? this.status,
      lastWornDate: lastWornDate ?? this.lastWornDate,
      batchId: batchId ?? this.batchId,
      statusChangedAt: statusChangedAt ?? this.statusChangedAt,
      imageHash: imageHash ?? this.imageHash,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 由数据库行映射为单品。
  ///
  /// 兼容旧库可能缺失的列：缺失字段回退为空串 / 0 / true，不阻断读取。
  factory WardrobeItem.fromMap(Map<String, Object?> map) {
    return WardrobeItem(
      id: map['id'] as String,
      name: (map['name'] as String?) ?? '',
      category: (map['category'] as String?) ?? '',
      subcategory: (map['subcategory'] as String?) ?? '',
      color: (map['color'] as String?) ?? '',
      colorHex: (map['color_hex'] as String?) ?? '',
      material: (map['material'] as String?) ?? '',
      fit: (map['fit'] as String?) ?? '',
      pattern: (map['pattern'] as String?) ?? '',
      season: (map['season'] as String?) ?? '',
      style: (map['style'] as String?) ?? '',
      customTags: _decodeTags(map['custom_tags']),
      aiSuggestedCategory: _decodeAiCategory(map['ai_suggested_category']),
      isAiVerified: (map['is_ai_verified'] as int?) == 1,
      // v13 新增列：旧库缺失时回退默认（全空尺寸 / 空路径），不阻断读取。
      measurements: ItemMeasurements.fromJson(map['measurements'] as String?),
      imagePath: (map['image_path'] as String?) ?? '',
      thumbPath: (map['thumb_path'] as String?) ?? '',
      standardizedImagePath:
          (map['standardized_image_path'] as String?) ?? '',
      // v16 新增列：缺失或解析失败回退 null（试穿预览回退整图缩放）。
      garmentSkeleton: _decodeSkeleton(map['garment_skeleton']),
      storageRoom: (map['storage_room'] as String?) ?? '',
      storageFurniture: (map['storage_furniture'] as String?) ?? '',
      storageZone: (map['storage_zone'] as String?) ?? '',
      storageLayer: (map['storage_layer'] as String?) ?? '',
      zoneId: (map['zone_id'] as String?) ?? '',
      wearCount: (map['wear_count'] as int?) ?? 0,
      washCount: (map['wash_count'] as int?) ?? 0,
      isActive: (map['is_active'] as int?) == 0 ? false : true,
      status: (map['status'] as String?) ?? 'clean',
      lastWornDate: (map['last_worn_date'] as String?) ?? '',
      // v14 新增列：旧库缺失时回退空串，不阻断读取。
      batchId: (map['batch_id'] as String?) ?? '',
      statusChangedAt: (map['status_changed_at'] as String?) ?? '',
      imageHash: (map['image_hash'] as String?) ?? '',
      createdAt: DateTime.parse(
          map['created_at'] as String? ?? DateTime.now().toIso8601String()),
      updatedAt: DateTime.parse(
          map['updated_at'] as String? ?? DateTime.now().toIso8601String()),
    );
  }

  /// 转换为数据库行。
  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'category': category,
      'subcategory': subcategory,
      'color': color,
      'color_hex': colorHex,
      'material': material,
      'fit': fit,
      'pattern': pattern,
      'season': season,
      'style': style,
      'custom_tags': jsonEncode(customTags),
      'ai_suggested_category': aiSuggestedCategory ?? '',
      'is_ai_verified': isAiVerified ? 1 : 0,
      'measurements': measurements.toJson(),
      'image_path': imagePath,
      'thumb_path': thumbPath,
      'standardized_image_path': standardizedImagePath,
      'garment_skeleton':
          garmentSkeleton == null ? null : jsonEncode(garmentSkeleton!.toJson()),
      'storage_room': storageRoom,
      'storage_furniture': storageFurniture,
      'storage_zone': storageZone,
      'storage_layer': storageLayer,
      'zone_id': zoneId,
      'wear_count': wearCount,
      'wash_count': washCount,
      'is_active': isActive ? 1 : 0,
      'status': status,
      'last_worn_date': lastWornDate,
      'batch_id': batchId,
      'status_changed_at': statusChangedAt,
      'image_hash': imageHash,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  /// 将 custom_tags 列的 JSON 文本安全解码为字符串列表。
  static List<String> _decodeTags(Object? value) {
    if (value == null) return const <String>[];
    if (value is String && value.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(value) as List<dynamic>;
        return decoded.map((dynamic e) => e as String).toList();
      } catch (_) {
        return const <String>[];
      }
    }
    return const <String>[];
  }

  /// 将 ai_suggested_category 列（可空、默认空串）解析为可空字符串。
  static String? _decodeAiCategory(Object? value) {
    final String? v = value as String?;
    return (v == null || v.isEmpty) ? null : v;
  }

  /// 将 garment_skeleton 列的 JSON 文本安全解码为 [GarmentSkeleton]。
  ///
  /// 列缺失、为空或解析失败均返回 null（视为未标准化）。
  static GarmentSkeleton? _decodeSkeleton(Object? value) {
    if (value == null) return null;
    if (value is! String || value.isEmpty) return null;
    try {
      return GarmentSkeleton.fromJson(
        jsonDecode(value) as Map<String, Object?>,
      );
    } catch (_) {
      return null;
    }
  }

  /// 存放位置完整路径（如「主卧 > 衣柜 > 挂区 > 第2层」）。
  String get storagePath {
    final List<String> parts = <String>[
      if (storageRoom.isNotEmpty) storageRoom,
      if (storageFurniture.isNotEmpty) storageFurniture,
      if (storageZone.isNotEmpty) storageZone,
      if (storageLayer.isNotEmpty) storageLayer,
    ];
    return parts.join(' > ');
  }

  @override
  String toString() {
    return 'WardrobeItem(id: $id, name: $name, category: $category)';
  }
}
