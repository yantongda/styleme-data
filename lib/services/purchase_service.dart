import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/database_helper.dart';

/// 语音包商业化服务（购买 / 试用 / 兑换码 / 品牌赞助解锁判定）。
///
/// 设计要点（与项目隐私红线一致）：
/// - **购买信息只存本地**：解锁记录写入本地加密库 `purchased_voice_packs`
///   （DB v17），试用状态写入 SharedPreferences，全程零网络、不上传任何数据；
/// - **支付网关可插拔**（[PurchaseGateway]）：生产默认走 [NativeIapGateway]
///   （原生应用内购买桩，当前未接商店账单，`isAvailable=false`；接入
///   in_app_purchase / HMS IAP 时只改原生实现，业务零改动）；
///   debug 构建默认用 [SimulatedPurchaseGateway]（本地模拟支付，完整演示
///   购买闭环，UI 明确标注「模拟支付」）；测试可注入假网关；
/// - **兑换码本地校验**（[RedemptionCode]）：纯算法校验（SHA-256 摘要 +
///   盐），离线可验、无需服务端；正式运营若需防大规模碰撞，可扩展为
///   CDN 校验（需扩展离线白名单，当前不做）；
/// - **试用**（[VoicePackTrial]）：付费包可免费试用 `preview_days` 天
///   （manifest 下发，默认 7 天），试用起点记本地，到期自动恢复付费态。
class PurchaseService {
  PurchaseService._();

  static final PurchaseService instance = PurchaseService._();

  /// 当前支付网关（测试可注入假实现；debug 默认模拟支付，release 默认原生桩）。
  static PurchaseGateway gateway = kDebugMode
      ? SimulatedPurchaseGateway()
      : NativeIapGateway();

  /// 测试 / 演示用：复位网关为默认值。
  static void resetGateway() {
    gateway = kDebugMode
        ? SimulatedPurchaseGateway()
        : NativeIapGateway();
  }

  // -------------------- 解锁判定 --------------------

  /// 语音包是否已解锁（购买 / 兑换记录在库）。
  Future<bool> isPurchased(String packId) =>
      DatabaseHelper.instance.isVoicePackPurchased(packId);

  /// 语音包当前是否可使用（综合判定）。
  ///
  /// 顺序：免费 → 已购买 → 品牌赞助（免费向所有用户开放）→ 试用中。
  Future<bool> isUnlocked({
    required String packId,
    required bool isPremium,
    required bool sponsored,
    required int previewDays,
  }) async {
    if (!isPremium || sponsored) return true;
    if (await isPurchased(packId)) return true;
    return VoicePackTrial.isTrialActive(
      startIso: await VoicePackTrial.trialStart(packId),
      totalDays: previewDays,
    );
  }

  // -------------------- 应用内购买 --------------------

  /// 购买付费语音包。返回是否购买成功（成功即已写本地解锁记录）。
  ///
  /// 网关不可用 / 用户取消 / 支付失败均返回 false，[error] 携带文案。
  Future<(bool ok, String? error)> purchase({
    required String packId,
    required double price,
    required String title,
  }) async {
    if (!gateway.isAvailable) {
      return (false, '当前设备暂不支持应用内购买，可使用兑换码解锁');
    }
    try {
      final IapPurchaseResult r = await gateway.purchase(
        IapProduct(id: packId, price: price, title: title),
      );
      if (r.cancelled) return (false, null);
      if (!r.ok) return (false, r.error ?? '支付未完成，请稍后重试');
      await DatabaseHelper.instance.upsertVoicePackPurchase(
        packId: packId,
        purchaseType: 'iap',
        orderId: r.orderId,
        price: price,
      );
      // 已购买则不再处于试用态：清理试用起点（幂等）。
      await VoicePackTrial.clearTrial(packId);
      return (true, null);
    } catch (e) {
      debugPrint('[IAP] 购买异常：$e');
      return (false, '支付出现异常，请稍后重试');
    }
  }

  /// 恢复购买（换机 / 重装后重建本地解锁记录）。
  ///
  /// 返回恢复成功的包 id 列表（空 = 没有可恢复的购买）。
  Future<List<String>> restorePurchases() async {
    if (!gateway.isAvailable) return const <String>[];
    try {
      final List<String> restored = await gateway.restore();
      for (final String packId in restored) {
        await DatabaseHelper.instance.upsertVoicePackPurchase(
          packId: packId,
          purchaseType: 'iap',
          orderId: 'restore',
        );
      }
      return restored;
    } catch (e) {
      debugPrint('[IAP] 恢复购买异常：$e');
      return const <String>[];
    }
  }

  // -------------------- 兑换码 --------------------

  /// 兑换码兑换：本地校验通过即写解锁记录。返回兑换到的包 id；失败返回 null。
  ///
  /// [onError] 可选，携带失败文案（格式错误 / 校验不符 / 已兑换过）。
  Future<String?> redeem(String rawCode, {void Function(String)? onError}) async {
    final String? packId = RedemptionCode.verify(rawCode);
    if (packId == null) {
      onError?.call('兑换码格式不正确或已被篡改，请检查后重试');
      return null;
    }
    if (await isPurchased(packId)) {
      onError?.call('该语音包已解锁，无需重复兑换');
      return packId;
    }
    await DatabaseHelper.instance.upsertVoicePackPurchase(
      packId: packId,
      purchaseType: 'redeem',
      orderId: 'redeem:${RedemptionCode.normalize(rawCode)}',
    );
    await VoicePackTrial.clearTrial(packId);
    return packId;
  }

  // -------------------- 试用 --------------------

  /// 开始试用（记录起点；已在试用 / 已购买则幂等）。
  Future<void> startTrial(String packId, {required int previewDays}) async {
    if (previewDays <= 0) return;
    if (await isPurchased(packId)) return;
    final String? existing = await VoicePackTrial.trialStart(packId);
    if (existing != null) return; // 试用起点只能记录一次，防反复续期。
    await VoicePackTrial.startTrial(packId);
  }

  /// 试用剩余天数（未试用 / 已到期为 0）。
  Future<int> trialRemainingDays(String packId,
      {required int previewDays}) async {
    return VoicePackTrial.trialRemainingDays(
      startIso: await VoicePackTrial.trialStart(packId),
      totalDays: previewDays,
    );
  }
}

// ====================================================================
// 支付网关抽象
// ====================================================================

/// 应用内购买商品（一个付费语音包对应一条）。
class IapProduct {
  final String id;
  final double price;
  final String title;

  const IapProduct({
    required this.id,
    required this.price,
    required this.title,
  });
}

/// 购买结果。
class IapPurchaseResult {
  final bool ok;
  final bool cancelled;
  final String orderId;
  final String? error;

  const IapPurchaseResult({
    required this.ok,
    this.cancelled = false,
    this.orderId = '',
    this.error,
  });
}

/// 支付网关抽象（可插拔：原生商店账单 / 模拟支付 / 测试假实现）。
abstract class PurchaseGateway {
  /// 网关是否可用（不可用时 UI 回退兑换码 / 试用）。
  bool get isAvailable;

  /// 发起购买（由平台商店收银台承接）。
  Future<IapPurchaseResult> purchase(IapProduct product);

  /// 恢复购买：返回该设备账号下已购的语音包 id 列表。
  Future<List<String>> restore();
}

/// 原生应用内购买网关桩（MethodChannel `styleme.iap`）。
///
/// 当前原生侧未接商店账单：`isAvailable` 恒为 false，UI 自动回退
/// 「兑换码 / 试用」。**正式接入点**：在 MainActivity.kt（或独立插件）实现
/// `styleme.iap` 通道并返回真实商品与收银台流程——接入 in_app_purchase
/// 包（Google Play）或 HMS IAP（华为，本项目主力机型无 GMS，HMS 优先）。
/// 业务层只认 [PurchaseGateway] 接口，接入后零改动。
class NativeIapGateway implements PurchaseGateway {
  static const MethodChannel _channel = MethodChannel('styleme.iap');

  @override
  bool get isAvailable => _nativeAvailable;

  bool _nativeAvailable = false;
  bool _probed = false;

  /// 探测原生是否已实现（懒探测一次，失败视为不可用）。
  Future<void> _probe() async {
    if (_probed) return;
    _probed = true;
    try {
      _nativeAvailable = await _channel.invokeMethod<bool>('available') == true;
    } catch (_) {
      _nativeAvailable = false;
    }
  }

  @override
  Future<IapPurchaseResult> purchase(IapProduct product) async {
    await _probe();
    if (!_nativeAvailable) {
      return const IapPurchaseResult(
        ok: false,
        error: '应用内购买尚未在此设备启用',
      );
    }
    try {
      final String? orderId = await _channel.invokeMethod<String>(
        'purchase',
        <String, dynamic>{'packId': product.id, 'price': product.price},
      );
      return IapPurchaseResult(ok: orderId != null, orderId: orderId ?? '');
    } on PlatformException catch (e) {
      return IapPurchaseResult(ok: false, error: e.message);
    }
  }

  @override
  Future<List<String>> restore() async {
    await _probe();
    if (!_nativeAvailable) return const <String>[];
    try {
      final List<Object?>? ids = await _channel.invokeMethod<List<Object?>>(
        'restore',
      );
      return ids?.whereType<String>().toList() ?? const <String>[];
    } catch (_) {
      return const <String>[];
    }
  }
}

/// 本地模拟支付网关（**仅 debug / 测试**）：立即成功，订单号本地生成。
///
/// UI 在确认弹窗中明确标注「模拟支付（开发模式）」，避免误以为真实扣费。
class SimulatedPurchaseGateway implements PurchaseGateway {
  @override
  bool get isAvailable => true;

  @override
  Future<IapPurchaseResult> purchase(IapProduct product) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return IapPurchaseResult(
      ok: true,
      orderId: 'SIM-${DateTime.now().millisecondsSinceEpoch}',
    );
  }

  @override
  Future<List<String>> restore() async => const <String>[];
}

// ====================================================================
// 兑换码（本地算法校验）
// ====================================================================

/// 离线兑换码：`SM-<包标识>-<随机串>-<校验和>`。
///
/// - 包标识：packId 大写、`-`→`_`（如 `male-magnetic` → `MALE_MAGNETIC`）；
/// - 校验和：`sha256(packId|rand|salt)` 前 8 位十六进制（小写不敏感比较）；
/// - 盐 [kRedeemSalt] 编译进应用——离线校验能防普通篡改与碰撞猜测，但**不
///   等同服务端校验**；正式运营如需强防伪，可升级为 CDN 校验（端点默认空，
///   需扩展离线白名单后另做）。
class RedemptionCode {
  RedemptionCode._();

  /// 校验盐（修改后所有已发兑换码失效；换盐 = 换码批次）。
  static const String kRedeemSalt = 'styleme-redeem-v1-2026';

  /// 规整输入：去空白、转大写。
  static String normalize(String raw) =>
      raw.trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();

  /// packId → 兑换码包标识（大写、连字符转下划线）。
  static String packKey(String packId) =>
      packId.toUpperCase().replaceAll('-', '_');

  /// 兑换码包标识 → packId（与 [packKey] 互逆）。
  static String packIdFromKey(String key) =>
      key.toLowerCase().replaceAll('_', '-');

  /// 计算校验和（纯函数）。
  static String checksumFor(String packId, String rand) {
    final crypto.Digest d = crypto.sha256
        .convert(utf8.encode('$packId|$rand|$kRedeemSalt'));
    return d.toString().substring(0, 8);
  }

  /// 生成兑换码（运营 / 测试用：本地即可出码）。
  static String generate(String packId, String rand) =>
      'SM-${packKey(packId)}-${normalize(rand).toLowerCase()}-'
      '${checksumFor(packId, normalize(rand).toLowerCase())}';

  /// 校验兑换码：通过返回对应 packId，失败返回 null（纯函数，可单测）。
  static String? verify(String raw) {
    final String code = normalize(raw);
    final List<String> parts = code.split('-');
    if (parts.length != 4 || parts[0] != 'SM') return null;
    final String key = parts[1];
    final String rand = parts[2].toLowerCase();
    final String sum = parts[3].toLowerCase();
    if (key.isEmpty || rand.isEmpty || sum.length != 8) return null;
    // 包标识只允许大写字母 / 数字 / 下划线（防注入与畸形输入）。
    if (!RegExp(r'^[A-Z0-9_]+$').hasMatch(key)) return null;
    if (!RegExp(r'^[0-9a-z]+$').hasMatch(rand)) return null;
    final String packId = packIdFromKey(key);
    return checksumFor(packId, rand) == sum ? packId : null;
  }
}

// ====================================================================
// 试用（preview_days）
// ====================================================================

/// 付费语音包试用状态（SharedPreferences 持久化，仅存本地）。
class VoicePackTrial {
  VoicePackTrial._();

  static const String _kPrefix = 'voice_pack_trial_';

  static SharedPreferences? _prefs;

  static Future<SharedPreferences> _ensurePrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  /// 试用起点（ISO 时间；未试用返回 null）。
  static Future<String?> trialStart(String packId) async {
    final SharedPreferences prefs = await _ensurePrefs();
    return prefs.getString('$_kPrefix$packId');
  }

  /// 记录试用起点（只记一次；重复调用幂等，防反复续期）。
  static Future<void> startTrial(String packId) async {
    final SharedPreferences prefs = await _ensurePrefs();
    if (prefs.getString('$_kPrefix$packId') != null) return;
    await prefs.setString(
      '$_kPrefix$packId',
      DateTime.now().toIso8601String(),
    );
  }

  /// 清除试用态（购买成功后调用；幂等）。
  static Future<void> clearTrial(String packId) async {
    final SharedPreferences prefs = await _ensurePrefs();
    await prefs.remove('$_kPrefix$packId');
  }

  /// 试用剩余天数（纯函数，[now] 供测试注入）。
  ///
  /// 未试用返回 0；已到期返回 0；试用中返回剩余整天数（≥1 表示可用）。
  static int trialRemainingDays({
    required String? startIso,
    required int totalDays,
    DateTime? now,
  }) {
    if (startIso == null || totalDays <= 0) return 0;
    final DateTime? start = DateTime.tryParse(startIso);
    if (start == null) return 0;
    final DateTime n = now ?? DateTime.now();
    final int elapsedDays = n.difference(start).inDays;
    return (totalDays - elapsedDays).clamp(0, totalDays);
  }

  /// 试用是否仍有效（纯函数）。
  static bool isTrialActive({
    required String? startIso,
    required int totalDays,
    DateTime? now,
  }) =>
      trialRemainingDays(startIso: startIso, totalDays: totalDays, now: now) >
      0;
}
