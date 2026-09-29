import 'package:flutter/material.dart';

import '../models/conversation_message.dart';
import '../services/conversation_service.dart';

/// 对话记录页：回看「我 ↔ App」的每一轮对话。
///
/// 数据来自本地 SQLCipher 数据库（conversation_history 表），零网络，
/// 符合隐私红线。按时间正序展示（最早在上、最新在下），支持一键清空。
class ConversationHistoryScreen extends StatefulWidget {
  const ConversationHistoryScreen({super.key});

  @override
  State<ConversationHistoryScreen> createState() =>
      _ConversationHistoryScreenState();
}

class _ConversationHistoryScreenState extends State<ConversationHistoryScreen> {
  List<ConversationMessage>? _messages;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<ConversationMessage> msgs =
        await ConversationService.instance.recent();
    if (!mounted) return;
    // recent() 返回倒序（最新在前），这里反转为正序（最早在上）。
    setState(() => _messages = msgs.reversed.toList());
  }

  Future<void> _confirmClear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清空对话记录？'),
        content: const Text('清空后不可恢复。所有记录仅存于本机，不涉及任何上传。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ConversationService.instance.clear();
    if (!mounted) return;
    setState(() => _messages = <ConversationMessage>[]);
  }

  String _timeOf(DateTime t) {
    final String h = t.hour.toString().padLeft(2, '0');
    final String m = t.minute.toString().padLeft(2, '0');
    final String d = '${t.month}月${t.day}日';
    final DateTime now = DateTime.now();
    final bool sameDay = t.year == now.year &&
        t.month == now.month &&
        t.day == now.day;
    return sameDay ? '$h:$m' : '$d $h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<ConversationMessage> msgs = _messages ?? const <ConversationMessage>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('对话记录'),
        actions: <Widget>[
          if (msgs.isNotEmpty)
            IconButton(
              tooltip: '清空',
              icon: const Icon(Icons.delete_outline),
              onPressed: _confirmClear,
            ),
        ],
      ),
      body: _messages == null
          ? const Center(child: CircularProgressIndicator())
          : msgs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(Icons.forum_outlined,
                            size: 64, color: theme.colorScheme.outline),
                        const SizedBox(height: 16),
                        const Text(
                          '还没有对话记录',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '回到首页对我说「今天穿什么」，就能在这里回看对话了。',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  itemCount: msgs.length,
                  itemBuilder: (BuildContext context, int i) {
                    final ConversationMessage msg = msgs[i];
                    return _MessageBubble(message: msg, timeLabel: _timeOf(msg.createdAt));
                  },
                ),
    );
  }
}

/// 单条对话气泡（用户靠右主色、App 靠左浅色）。
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.timeLabel});

  final ConversationMessage message;
  final String timeLabel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool isUser = message.isUser;
    final Color bubble = isUser
        ? theme.colorScheme.primary
        : theme.colorScheme.surfaceContainerHighest;
    final Color textColor =
        isUser ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment:
                isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: <Widget>[
              if (!isUser) ...[
                Text(
                  'App',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                timeLabel,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              ),
              if (isUser) ...[
                const SizedBox(width: 6),
                Text(
                  '我',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Align(
            alignment:
                isUser ? Alignment.centerRight : Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.8,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: bubble,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  message.text,
                  style: theme.textTheme.bodyMedium?.copyWith(color: textColor),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
