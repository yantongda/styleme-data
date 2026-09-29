import '../core/database_helper.dart';
import '../models/conversation_message.dart';

/// 对话记录服务：本地持久化「用户 ↔ App」的每一轮对话。
///
/// - [recordUser]：记录用户输入（语音 finalText / 打字 submitText 汇聚处）；
/// - [recordAssistant]：记录 App 回复（[_speak] 统一出口）；
/// - [recent]：按时间倒序回看最近对话；
/// - [clear]：清空历史。
///
/// 所有数据仅存本地 SQLCipher 数据库（conversation_history 表），零网络，
/// 符合隐私红线。
class ConversationService {
  ConversationService._();

  /// 全局唯一实例。
  static final ConversationService instance = ConversationService._();

  static const String tableName = 'conversation_history';

  /// 记录一条用户消息。
  Future<void> recordUser(String text) =>
      record(ConversationRole.user, text);

  /// 记录一条 App 回复。
  Future<void> recordAssistant(String text) =>
      record(ConversationRole.assistant, text);

  /// 记录一条消息（角色 + 正文，自动去空白，空文本忽略）。
  Future<void> record(String role, String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    try {
      await DatabaseHelper.instance.insert(
        tableName,
        ConversationMessage.create(role: role, text: trimmed).toMap(),
      );
    } catch (_) {
      // 记录失败不阻塞主流程（对话历史是辅助功能）。
    }
  }

  /// 回看最近 [limit] 条对话（按时间倒序，最新的在前）。
  Future<List<ConversationMessage>> recent({int limit = 200}) async {
    try {
      final List<Map<String, Object?>> rows =
          await DatabaseHelper.instance.queryByFilter(
        tableName,
        orderBy: 'created_at DESC',
        limit: limit,
      );
      return rows.map(ConversationMessage.fromMap).toList();
    } catch (_) {
      return const <ConversationMessage>[];
    }
  }

  /// 清空全部对话历史。
  Future<void> clear() async {
    try {
      await DatabaseHelper.instance.delete(tableName);
    } catch (_) {
      // 忽略清空失败。
    }
  }
}
