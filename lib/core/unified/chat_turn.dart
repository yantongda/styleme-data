/// 本地对话记录（纯数据，全端共用，无平台依赖）。
library;

class ChatTurn {
  const ChatTurn({required this.role, required this.text, this.time});

  final String role; // 'me' | 'ai'
  final String text;
  final DateTime? time;
}
