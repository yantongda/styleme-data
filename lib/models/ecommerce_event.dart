import 'package:uuid/uuid.dart';

import '../core/constants.dart';

/// 电商行为事件（展示 / 点击 / 跳转）。
///
/// 仅当电商推荐总开关开启时由 [EcommerceAnalyticsService] 记录；
/// 关闭后停止记录，已记录但未上报的保留在本地（reported=0），
/// 用户可清除，或重新开启后继续上报。
///
/// 上报载荷**仅含匿名信息**（商品 id / 品类 / 事件类型 / 时间），
/// 不含个人身份信息与设备标识，符合隐私红线。
class EcommerceEvent {
  /// 事件主键。
  final String id;

  /// 事件类型：[kEcommerceEventImpression] / [kEcommerceEventClick] /
  /// [kEcommerceEventJump]。
  final String eventType;

  /// 关联商品 id（ecommerce_products.id 或来源端商品 id）。
  final String productId;

  /// 商品标题快照（清除商品数据后事件仍可读，便于本地展示）。
  final String productTitle;

  /// 商品品类快照（匿名上报维度）。
  final String category;

  /// 发生时间（ISO8601）。
  final String createdAt;

  /// 是否已上报（0=未上报，1=已上报）。
  final bool reported;

  const EcommerceEvent({
    required this.id,
    required this.eventType,
    required this.productId,
    this.productTitle = '',
    this.category = '',
    this.createdAt = '',
    this.reported = false,
  });

  /// 新建（自动生成 UUID 与时间）。
  factory EcommerceEvent.create({
    required String eventType,
    required String productId,
    String productTitle = '',
    String category = '',
  }) {
    return EcommerceEvent(
      id: const Uuid().v4(),
      eventType: eventType,
      productId: productId,
      productTitle: productTitle,
      category: category,
      createdAt: DateTime.now().toIso8601String(),
      reported: false,
    );
  }

  /// 由数据库行映射（缺失字段回退默认值，兼容旧库）。
  factory EcommerceEvent.fromMap(Map<String, Object?> map) {
    return EcommerceEvent(
      id: map['id'] as String,
      eventType: (map['event_type'] as String?) ?? kEcommerceEventImpression,
      productId: (map['product_id'] as String?) ?? '',
      productTitle: (map['product_title'] as String?) ?? '',
      category: (map['category'] as String?) ?? '',
      createdAt: (map['created_at'] as String?) ?? '',
      reported: (map['reported'] as int?) == 1,
    );
  }

  /// 转换为数据库行。
  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'event_type': eventType,
        'product_id': productId,
        'product_title': productTitle,
        'category': category,
        'created_at': createdAt,
        'reported': reported ? 1 : 0,
      };
}
