import 'dart:async';

import '../core/constants.dart';
import '../core/database_helper.dart';
import '../models/ecommerce_settings.dart';
import 'product_catalog_service.dart';

/// 电商推荐统一开关服务。
///
/// 一个总开关控制全部电商行为：商品下载、商品推荐、展示/点击事件记录、
/// 匿名上报。开启即全部激活；关闭即全部停止（未上报事件保留本地）。
///
/// - [enable]：enabled=1，记录首次开启时间 [EcommerceSettings.enabledAt]，
///   并触发商品下载（如已配置下载端点且有品牌偏好）；记录/上报闸门随之打开；
/// - [disable]：enabled=0，记录/上报闸门立即关闭；**不清除**商品数据
///   （默认保留，停止使用；用户可手动清除，见 [clearProductData]）；
/// - 设置（品牌/品类偏好）在关闭后保留，重新开启时按偏好重新下载商品。
class EcommerceService {
  EcommerceService._();

  static final EcommerceService instance = EcommerceService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  /// 内存缓存（避免每次读写都查库；单行数据量极小）。
  EcommerceSettings? _cache;

  /// 读取当前设置（首次自动建默认行并缓存）。
  Future<EcommerceSettings> load() async {
    return _cache ??= await _db.getEcommerceSettings();
  }

  /// 覆盖缓存（上报成功更新 last_reported_at 等场景使用）。
  void updateCache(EcommerceSettings settings) {
    _cache = settings;
  }

  /// 清空内存缓存（测试或数据库被外部重置后调用，避免读到陈旧设置）。
  void resetCache() {
    _cache = null;
  }

  /// 总开关当前是否开启（记录/上报的统一闸门）。
  Future<bool> isEnabled() async => (await load()).isEnabled;

  /// 是否曾经开启过（用于首次开启时展示隐私说明）。
  Future<bool> hasBeenEnabledBefore() async =>
      (await load()).hasBeenEnabledBefore;

  /// 开启电商推荐。
  ///
  /// - enabled=1；[enabledAt] 仅在**首次**开启时写入（隐私说明只需展示一次）；
  /// - 自动开始记录展示/点击事件、匿名上报（闸门打开）；
  /// - 若已配置商品下载端点且有偏好，自动下载商品数据（失败静默，下次重试）。
  Future<EcommerceSettings> enable() async {
    final String now = DateTime.now().toIso8601String();
    final EcommerceSettings current = await load();
    final EcommerceSettings updated = current.copyWith(
      enabled: kEcommerceEnabled,
      // 保留首次开启时间；重复开启不再更新。
      enabledAt: current.enabledAt.isEmpty ? now : current.enabledAt,
      lastUpdated: now,
    );
    await _db.saveEcommerceSettings(updated);
    _cache = updated;
    // 触发商品下载（后台执行，失败静默，不阻塞开关切换）。
    unawaited(ProductCatalogService.instance.downloadIfConfigured());
    return updated;
  }

  /// 关闭电商推荐。
  ///
  /// - enabled=0，立即停止记录事件与匿名上报（闸门关闭）；
  /// - 已记录未上报的事件**保留**在本地（用户可清除或重新开启后继续上报）；
  /// - 商品数据默认保留但停止使用（用户可手动清除）。
  Future<EcommerceSettings> disable() async {
    final String now = DateTime.now().toIso8601String();
    final EcommerceSettings current = await load();
    final EcommerceSettings updated =
        current.copyWith(enabled: kEcommerceDisabled, lastUpdated: now);
    await _db.saveEcommerceSettings(updated);
    _cache = updated;
    return updated;
  }

  /// 更新偏好品牌（关闭后保留；再次开启时按新偏好重新下载商品）。
  Future<EcommerceSettings> setPreferredBrands(List<String> brands) async {
    final EcommerceSettings current = await load();
    final EcommerceSettings updated = current.copyWith(
      preferredBrands: brands,
      lastUpdated: DateTime.now().toIso8601String(),
    );
    await _db.saveEcommerceSettings(updated);
    _cache = updated;
    return updated;
  }

  /// 更新偏好品类。
  Future<EcommerceSettings> setPreferredCategories(
    List<String> categories,
  ) async {
    final EcommerceSettings current = await load();
    final EcommerceSettings updated = current.copyWith(
      preferredCategories: categories,
      lastUpdated: DateTime.now().toIso8601String(),
    );
    await _db.saveEcommerceSettings(updated);
    _cache = updated;
    return updated;
  }

  /// 手动清除商品数据（关闭或数据管理时调用）。
  ///
  /// 商品数据清空；**设置保留**（品牌/品类偏好、开关状态不变）。
  /// 重新开启时按偏好重新下载。
  Future<void> clearProductData() => _db.clearEcommerceProducts();

  /// 清除全部行为事件（数据管理页「清除统计记录」）。
  ///
  /// 与商品数据相互独立：清除统计不影响商品与设置。
  Future<void> clearEvents() => _db.clearEcommerceEvents();

  /// 未上报事件数（数据管理页展示）。
  Future<int> unreportedEventCount() =>
      _db.countUnreportedEcommerceEvents();

  /// 商品数量（数据管理页展示）。
  Future<int> productCount() => _db.countEcommerceProducts();
}
