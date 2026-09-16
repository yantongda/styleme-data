import 'dart:convert';
import 'dart:io';

import '../core/constants.dart';
import '../core/database_helper.dart';
import '../models/ecommerce_event.dart';
import '../models/ecommerce_settings.dart';
import 'ecommerce_service.dart';

/// 上报传输层签名：向 [url] 发送匿名载荷 [params]，返回是否成功。
///
/// 默认实现走 dart:io HttpClient **GET**（不引入 http 包、不发 POST）；
/// 测试可注入假传输层验证「仅开启时上报 / 成功后才标记已上报」。
typedef EcommerceReportTransport =
    Future<bool> Function(Uri url, Map<String, String> params);

/// 电商行为记录与匿名上报服务（统一开关联动）。
///
/// 与 [EcommerceService] 的总开关**强联动**：
/// - [record]：仅 enabled=1 时落库（impression/click/jump）；关闭时静默拒绝；
/// - [reportPending]：仅 enabled=1 且已配置上报端点时才发送；关闭后即使有
///   未上报事件也**停止上报**，事件保留在本地（可清除或重新开启后续报）；
/// - 上报成功才标记 reported=1 并更新 last_reported_at；
/// - 载荷**仅含匿名信息**（事件类型/商品 id/品类/时间），无个人身份信息
///   与设备标识，符合隐私红线。
class EcommerceAnalyticsService {
  EcommerceAnalyticsService._();

  static final EcommerceAnalyticsService instance =
      EcommerceAnalyticsService._();

  DatabaseHelper get _db => DatabaseHelper.instance;

  /// 上报传输层（测试注入假实现；生产默认走 GET）。
  static EcommerceReportTransport transport = _defaultTransport;

  /// 生效的上报端点（默认取 [kEcommerceReportEndpoint]，为空即不上报；
  /// 发布前配置为公开端点；测试可覆盖为假端点）。
  static String reportEndpoint = kEcommerceReportEndpoint;

  /// 占位传输层：始终失败（不产生任何网络请求）。
  ///
  /// 测试复位用；语义与「未配置端点」一致——事件保留本地待重试。
  static Future<bool> placeholderTransport(
    Uri url,
    Map<String, String> params,
  ) async {
    return false;
  }

  /// 记录一条行为事件（展示/点击/跳转）。
  ///
  /// 总开关关闭时返回 false 且**不落库**；开启时落库并返回 true。
  Future<bool> record({
    required String eventType,
    required String productId,
    String productTitle = '',
    String category = '',
  }) async {
    // 闸门：总开关未开启 → 不记录（关闭时立即停止记录）。
    if (!await EcommerceService.instance.isEnabled()) return false;
    if (eventType != kEcommerceEventImpression &&
        eventType != kEcommerceEventClick &&
        eventType != kEcommerceEventJump) {
      return false;
    }
    await _db.insertEcommerceEvent(
      EcommerceEvent.create(
        eventType: eventType,
        productId: productId,
        productTitle: productTitle,
        category: category,
      ),
    );
    return true;
  }

  /// 上报未上报事件（最多 [kEcommerceReportBatchSize] 条）。
  ///
  /// - 总开关关闭 → 直接返回 0（立即停止上报，事件保留本地）；
  /// - 未配置上报端点（默认）→ 返回 0（本地队列保留，不产生网络请求）；
  /// - 上报成功 → 标记 reported=1 并更新 last_reported_at，返回上报条数；
  /// - 上报失败 → 不改标记，下次调用重试。
  Future<int> reportPending() async {
    final EcommerceSettings settings = await EcommerceService.instance.load();
    // 闸门一：总开关关闭 → 停止上报。
    if (!settings.isEnabled) return 0;
    // 闸门二：未配置端点 → 不上报（本地保留）。
    if (reportEndpoint.isEmpty) return 0;

    final List<EcommerceEvent> pending =
        await _db.getUnreportedEcommerceEvents(
      limit: kEcommerceReportBatchSize,
    );
    if (pending.isEmpty) return 0;

    // 构造匿名载荷：仅事件类型 / 商品 id / 品类 / 时间，无 PII。
    final Map<String, String> params = <String, String>{
      'v': '1',
      'ts': DateTime.now().millisecondsSinceEpoch.toString(),
      'events': jsonEncode(
        pending
            .map(
              (EcommerceEvent e) => <String, String>{
                't': e.eventType,
                'pid': e.productId,
                if (e.category.isNotEmpty) 'cat': e.category,
                'at': e.createdAt,
              },
            )
            .toList(),
      ),
    };

    final bool ok = await transport(
      Uri.parse(reportEndpoint),
      params,
    );
    if (!ok) return 0;

    // 上报成功：标记已上报 + 更新最近上报时间。
    await _db.markEcommerceEventsReported(
      pending.map((EcommerceEvent e) => e.id).toList(),
    );
    final String now = DateTime.now().toIso8601String();
    final EcommerceSettings updated = settings.copyWith(
      lastReportedAt: now,
      lastUpdated: now,
    );
    await _db.saveEcommerceSettings(updated);
    EcommerceService.instance.updateCache(updated);
    return pending.length;
  }

  /// 未上报事件数（数据管理页展示）。
  Future<int> pendingCount() => _db.countUnreportedEcommerceEvents();

  /// 清除全部事件记录（数据管理页「清除统计记录」）。
  Future<void> clearEvents() => _db.clearEcommerceEvents();

  /// 默认传输层：GET 匿名载荷，2xx 视为成功。
  ///
  /// 使用 dart:io HttpClient（不引入 http 包、不发 POST）；8 秒超时；
  /// 任何异常返回 false（静默，不抛给上层）。
  static Future<bool> _defaultTransport(
    Uri url,
    Map<String, String> params,
  ) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final Uri full = url.replace(queryParameters: params);
      final HttpClientRequest request = await client.getUrl(full);
      final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 8));
      final int code = response.statusCode;
      await response.drain<void>();
      return code >= 200 && code < 300;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
