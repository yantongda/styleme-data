import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/style_profile.dart';
import 'secure_key_storage.dart';

/// 加密风格码服务 —— 手机端生成、试衣镜扫码消费的短码。
///
/// 设计（「以试衣镜为基准」§四·风格码生成）：
/// - 手机端把 [StyleProfile] 序列化为统一 JSON；
/// - 用本地密钥做 HMAC-SHA256 签名，生成「内容 + 签名」的 Base64Url 短码；
/// - 试衣镜扫码后用同一密钥验签，防篡改、保完整性；
/// - QR 图片经 [renderQrImage] 生成（qr_flutter，纯本地渲染）。
///
/// 隐私红线：
/// - 全程端侧运算，零网络；
/// - 密钥仅存本机安全区（Keystore / Keychain），绝不外泄；
/// - 短码含**摘要**（身高 / 体型码 / 肤色码 / 风格标签 / 品类计数），
///   不含单品图片路径等敏感原始数据。
class StyleCodeService {
  StyleCodeService._();

  static final StyleCodeService instance = StyleCodeService._();

  /// 安全存储中的风格码签名密钥键名（仅索引，非密钥本身）。
  static const String _signKeyStorage = 'styleme_style_code_sign_key';

  /// 短码版本号（协议演进时区分解析方式）。
  static const String _versionPrefix = 'SM1';

  /// 内存缓存签名密钥（首次读取安全存储后缓存，避免反复 IO）。
  String? _signKey;

  // -------------------- 生成 --------------------

  /// 生成加密风格码。
  ///
  /// 返回 `SM1.<payload>.<signature>` 格式的 Base64Url 短码；
  /// [signKey] 为空时自动生成并持久化（幂等）。
  Future<String> generate(StyleProfile profile) async {
    final String key = await _ensureSignKey();
    final String payload =
        base64UrlEncode(utf8.encode(profile.toJsonString())).replaceAll('=', '');
    final String signature = _sign(key, payload);
    return '$_versionPrefix.$payload.$signature';
  }

  // -------------------- 校验 --------------------

  /// 校验风格码签名并解析出 [StyleProfile]。
  ///
  /// 返回 null 表示校验失败（签名不符 / 格式非法 / 版本不匹配）。
  Future<StyleProfile?> verify(String code) async {
    final String key = await _ensureSignKey();
    final List<String> parts = code.split('.');
    if (parts.length != 3 || parts[0] != _versionPrefix) return null;
    final String payload = parts[1];
    final String signature = parts[2];
    if (_sign(key, payload) != signature) return null;
    try {
      final String json =
          utf8.decode(base64Url.decode(base64Url.normalize(payload)));
      return StyleProfile.fromJsonString(json);
    } catch (_) {
      return null;
    }
  }

  // -------------------- QR 渲染（qr_flutter 4.1.0） --------------------

  /// 生成风格码对应的二维码 PNG 图像数据（[size] 像素，默认 512×512）。
  ///
  /// 用 [QrPainter] 绘制到离屏 [ui.PictureRecorder]，导出 PNG 字节。
  /// 全程端侧渲染，零网络；供手机端展示、试衣镜扫码。
  Future<Uint8List> renderQrImage(String code, {int size = 512}) async {
    final int px = size <= 0 ? 512 : size;
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder);
    // 先填充白色背景（qr_flutter 4.x 已废弃 emptyColor，需手动铺底）。
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, px.toDouble(), px.toDouble()),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    // 数据模块 / 眼睛默认黑色（eyeStyle + dataModuleStyle 默认 0xFF000000）。
    final QrPainter painter = QrPainter(
      data: code,
      version: QrVersions.auto,
      gapless: true,
    );
    painter.paint(canvas, ui.Size(px.toDouble(), px.toDouble()));
    final ui.Image image = await recorder.endRecording().toImage(px, px);
    final ByteData? data =
        await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  /// 当前环境是否支持 QR 图片渲染（已接入 qr_flutter，恒为 true）。
  bool get qrSupported => true;

  // -------------------- 内部 --------------------

  /// 读取或生成签名密钥（存安全存储，本机唯一）。
  Future<String> _ensureSignKey() async {
    final String? cached = _signKey;
    if (cached != null && cached.isNotEmpty) return cached;
    // 读安全存储；不可用（测试环境等）时回退内存随机密钥。
    String? stored;
    try {
      stored = await SecureKeyStorage.read(_signKeyStorage);
    } catch (_) {
      stored = null;
    }
    if (stored != null && stored.isNotEmpty) {
      _signKey = stored;
      return stored;
    }
    final String generated = _randomKey();
    try {
      await SecureKeyStorage.write(_signKeyStorage, generated);
    } catch (_) {
      // 安全存储不可用时仅内存缓存（测试环境），不阻断。
    }
    _signKey = generated;
    return generated;
  }

  /// 生成 32 字节高熵随机密钥（Base64Url 编码）。
  static String _randomKey() {
    final Random rnd = Random.secure();
    final Uint8List bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => rnd.nextInt(256)),
    );
    return base64UrlEncode(bytes);
  }

  /// HMAC-SHA256 签名，返回 Base64Url 编码的十六进制摘要。
  static String _sign(String key, String payload) {
    final Hmac hmac = Hmac(sha256, utf8.encode(key));
    final Digest digest = hmac.convert(utf8.encode(payload));
    return digest.toString();
  }
}
