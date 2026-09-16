import 'dart:convert';
import 'dart:io';

import '../core/constants.dart';
import '../core/database_helper.dart';
import '../models/ecommerce_product.dart';
import '../models/ecommerce_settings.dart';
import 'ecommerce_service.dart';

/// 商品数据下载服务（开启电商推荐后由 [EcommerceService.enable] 触发）。
///
/// 隐私约定（与项目零网络红线一致）：
/// - 仅**总开关开启**时才可能下载；未开启一律 no-op；
/// - 下载端点为公开 CDN（[kEcommerceCatalogEndpoint]，默认**空**，
///   配置前不下载任何数据）；
/// - 只**下载**商品数据到本地加密库，绝不上传用户任何数据；
/// - 失败静默（不抛异常、不打断开关切换），下次开启时自动重试。
class ProductCatalogService {
  ProductCatalogService._();

  static final ProductCatalogService instance = ProductCatalogService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  /// 是否已配置商品下载端点（配置后才真正下载）。
  bool get hasCatalogEndpoint => catalogEndpoint.isNotEmpty;

  /// 生效的商品下载端点（默认取 [kEcommerceCatalogEndpoint]，为空即不下载；
  /// 发布前配置为公开 CDN；测试可覆盖为假端点）。
  static String catalogEndpoint = kEcommerceCatalogEndpoint;

  /// 开启开关时调用：闸门（开关）+ 端点 + 偏好三重校验后拉取商品入库。
  ///
  /// 无下载端点或无偏好时直接返回 0（不产生任何网络请求）。
  /// 网络失败/解析失败静默返回 0，等待下次触发重试。
  Future<int> downloadIfConfigured() async {
    // 闸门：总开关未开启 → 不下载。
    if (!await EcommerceService.instance.isEnabled()) return 0;
    if (!hasCatalogEndpoint) return 0;

    final EcommerceSettings settings =
        await EcommerceService.instance.load();
    // 无偏好 → 无针对性商品，不下载。
    if (settings.preferredBrands.isEmpty &&
        settings.preferredCategories.isEmpty) {
      return 0;
    }

    try {
      final List<EcommerceProduct> products = await _fetchFromEndpoint();
      if (products.isEmpty) return 0;
      await _db.insertEcommerceProducts(products);
      return products.length;
    } catch (_) {
      // 网络失败 / JSON 解析失败：静默，等待下次开启或手动刷新重试。
      return 0;
    }
  }

  /// 从公开 CDN 端点 GET 商品列表（JSON 数组），解析为商品模型。
  ///
  /// 使用 dart:io HttpClient（GET，仅下载），不引入 http 包；
  /// 超时 10 秒，失败抛异常由调用方兜底。
  Future<List<EcommerceProduct>> _fetchFromEndpoint() async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final HttpClientRequest request =
          await client.getUrl(Uri.parse(catalogEndpoint));
      final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 10));
      final String body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'catalog download failed: ${response.statusCode}',
        );
      }
      return _parseCatalog(body);
    } finally {
      client.close(force: true);
    }
  }

  /// 解析目录 JSON（兼容两种形态：数组 / { "products": [...] }）。
  ///
  /// 单条字段：id / title / brand / category / price / image_url / product_url
  /// （缺省字段回退默认值）。解析失败抛 [FormatException] 由调用方兜底。
  List<EcommerceProduct> _parseCatalog(String body) {
    final dynamic decoded = jsonDecode(body);
    final List<dynamic> rawList;
    if (decoded is List<dynamic>) {
      rawList = decoded;
    } else if (decoded is Map<String, dynamic> &&
        decoded['products'] is List<dynamic>) {
      rawList = decoded['products'] as List<dynamic>;
    } else {
      throw const FormatException('unexpected catalog format');
    }
    final List<EcommerceProduct> result = <EcommerceProduct>[];
    for (final dynamic raw in rawList) {
      if (raw is! Map<String, dynamic>) continue;
      final String title =
          (raw['title'] as String?)?.trim() ?? '';
      if (title.isEmpty) continue; // 无标题视为脏数据，跳过。
      result.add(
        EcommerceProduct.create(
          id: (raw['id'] as String?)?.trim(),
          title: title,
          brand: (raw['brand'] as String?)?.trim() ?? '',
          category: (raw['category'] as String?)?.trim() ?? '',
          price: ((raw['price'] as num?) ?? 0).toDouble(),
          imageUrl: (raw['image_url'] as String?)?.trim() ?? '',
          productUrl: (raw['product_url'] as String?)?.trim() ?? '',
        ),
      );
    }
    return result;
  }
}
