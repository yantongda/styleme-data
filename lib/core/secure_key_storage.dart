import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 数据库加密密钥的安全存储。
///
/// 密钥只存在于 **Android Keystore / iOS Keychain**，绝不以明文出现在二进制、
/// 代码或日志中（符合隐私红线）。首次运行时生成 32 位高熵随机密钥并持久化，
/// 后续运行直接读取，保证每次安装后数据库可被稳定打开。
///
/// 注意：本类不向任何地方输出密钥内容，调用方（[DatabaseHelper]）也不得在
/// 日志中打印密钥或数据库路径。
class SecureKeyStorage {
  SecureKeyStorage._();

  /// 安全存储中的键名（仅作为查找索引，非密钥本身）。
  static const String _storageKey = 'styleme_db_password';

  /// v11 起 Android 默认即 AES-GCM 加密存储（Keystore 硬件密钥包装），
  /// 无需再传已移除的 encryptedSharedPreferences；resetOnError 在密钥异常时
  /// 自动重置避免致命错误。iOS 端使用 Keychain，并锁定在当前设备、禁止
  /// 备份/跨设备同步，进一步降低泄露面。
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      resetOnError: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  /// 读取数据库密码。
  ///
  /// 若尚未生成（首次运行），则生成高熵随机密钥并写入安全存储后返回。
  static Future<String> getDatabasePassword() async {
    final String? existing = await _storage.read(key: _storageKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final String generated = _generatePassword();
    await _storage.write(key: _storageKey, value: generated);
    return generated;
  }

  /// 读取任意键名的安全存储值（供风格码签名密钥等复用）。
  ///
  /// 与 [getDatabasePassword] 共用同一 [FlutterSecureStorage] 实例，
  /// 返回 null 表示尚未写入或读取失败。
  static Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  /// 写入任意键名的安全存储值。
  static Future<void> write(String key, String value) async {
    await _storage.write(key: key, value: value);
  }

  /// 生成 32 位高熵随机密钥（仅含字母数字，便于作为 SQLCipher 密码）。
  static String _generatePassword() {
    const String chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final Random secureRandom = Random.secure();
    return List<String>.generate(
      32,
      (_) => chars[secureRandom.nextInt(chars.length)],
    ).join();
  }
}
