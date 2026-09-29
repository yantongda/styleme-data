import 'package:uuid/uuid.dart';

/// 对话消息角色。
class ConversationRole {
  static const String user = 'user';
  static const String assistant = 'assistant';

  /// 角色中文标签（对话历史页展示用）。
  static String label(String role) => role == user ? '我' : 'App';
}

/// 单条对话消息（conversation_history 表）。
///
/// 记录「用户对 App 说了什么」与「App 回复了什么」，让用户随时回看
/// 自己与 App 的完整对话。所有数据仅存本地 SQLCipher 数据库，零网络，
/// 符合隐私红线（2026-09-29「要知道跟 app 聊了什么」需求）。
class ConversationMessage {
  /// 唯一标识（UUID）。
  final String id;

  /// 角色：`user`（用户）或 `assistant`（App）。
  final String role;

  /// 消息正文。
  final String text;

  /// 发送/回复时间。
  final DateTime createdAt;

  const ConversationMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
  });

  /// 创建新消息（自动生成 UUID 与时间戳）。
  factory ConversationMessage.create({
    required String role,
    required String text,
  }) {
    return ConversationMessage(
      id: const Uuid().v4(),
      role: role,
      text: text.trim(),
      createdAt: DateTime.now(),
    );
  }

  factory ConversationMessage.fromMap(Map<String, Object?> map) {
    return ConversationMessage(
      id: map['id'] as String,
      role: (map['role'] as String?) ?? ConversationRole.user,
      text: (map['text'] as String?) ?? '',
      createdAt: DateTime.tryParse(
            map['created_at'] as String? ?? '',
          ) ??
          DateTime.now(),
    );
  }

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'id': id,
      'role': role,
      'text': text,
      'created_at': createdAt.toIso8601String(),
    };
  }

  /// 是否来自用户。
  bool get isUser => role == ConversationRole.user;
}
