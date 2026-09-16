import 'package:uuid/uuid.dart';

/// 电商商品（从公开 CDN 下载，仅存本地加密库）。
///
/// 开启电商推荐后由 [ProductCatalogService] 拉取；关闭或手动清除后清空。
/// 商品数据仅用于本地推荐与展示，绝不上传用户任何数据。
class EcommerceProduct {
  /// 商品主键（来源端商品 id 或本地 UUID）。
  final String id;

  /// 商品标题。
  final String title;

  /// 品牌。
  final String brand;

  /// 品类（中文或品类码，与 [EcommerceSettings.preferredCategories] 对应）。
  final String category;

  /// 价格（元）。
  final double price;

  /// 商品图 URL（展示用；离线时以占位色块兜底）。
  final String imageUrl;

  /// 购买跳转 URL（仅用户主动点击时跳转）。
  final String productUrl;

  /// 下载入库时间（ISO8601）。
  final String downloadedAt;

  const EcommerceProduct({
    required this.id,
    required this.title,
    this.brand = '',
    this.category = '',
    this.price = 0,
    this.imageUrl = '',
    this.productUrl = '',
    this.downloadedAt = '',
  });

  /// 由数据库行映射（缺失字段回退默认值，兼容旧库）。
  factory EcommerceProduct.fromMap(Map<String, Object?> map) {
    return EcommerceProduct(
      id: map['id'] as String,
      title: (map['title'] as String?) ?? '',
      brand: (map['brand'] as String?) ?? '',
      category: (map['category'] as String?) ?? '',
      price: ((map['price'] as num?) ?? 0).toDouble(),
      imageUrl: (map['image_url'] as String?) ?? '',
      productUrl: (map['product_url'] as String?) ?? '',
      downloadedAt: (map['downloaded_at'] as String?) ?? '',
    );
  }

  /// 转换为数据库行。
  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'title': title,
        'brand': brand,
        'category': category,
        'price': price,
        'image_url': imageUrl,
        'product_url': productUrl,
        'downloaded_at': downloadedAt,
      };

  /// 以来源 id 或新 UUID 创建（下载入库时用）。
  factory EcommerceProduct.create({
    required String title,
    String? id,
    String brand = '',
    String category = '',
    double price = 0,
    String imageUrl = '',
    String productUrl = '',
  }) {
    final String now = DateTime.now().toIso8601String();
    return EcommerceProduct(
      id: (id == null || id.isEmpty) ? const Uuid().v4() : id,
      title: title,
      brand: brand,
      category: category,
      price: price,
      imageUrl: imageUrl,
      productUrl: productUrl,
      downloadedAt: now,
    );
  }
}
