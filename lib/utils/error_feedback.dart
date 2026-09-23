import 'package:flutter/material.dart';

import 'app_log.dart';

/// 统一的错误呈现：**绝不静默失败**。
///
/// 之前各页面风格不一：有的不处理（回调抛异常直接无反馈 → 「按了没反应」），
/// 有的 SnackBar 文案自造。这里统一两种出口：
/// - [showAppSnackBar]：轻量反馈（成功/提示/失败）；
/// - [runGuarded]：包住异步业务，自动 try/catch + 失败弹 SnackBar + 「重试」入口。
///
/// SnackBar 统一先 hideCurrentSnackBar，避免连续操作时后一条排到 4 秒后才出现，
/// 用户以为没反应。
void showAppSnackBar(
  BuildContext context,
  String message, {
  Duration duration = const Duration(seconds: 3),
  SnackBarAction? action,
}) {
  if (!context.mounted) return;
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: duration,
      action: action,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

/// 执行 [task]，失败时用 [failureMessage]（缺省取异常文案）弹 SnackBar，
/// 并在给了 [retry] 时附上「重试」按钮；成功且给了 [successMessage] 时提示。
///
/// 返回值：成功 true；失败 false（已自行呈现错误，调用方无需再处理）。
Future<bool> runGuarded(
  BuildContext context,
  Future<void> Function() task, {
  String tag = 'error',
  String? successMessage,
  String? failureMessage,
  Future<void> Function()? retry,
}) async {
  try {
    await task();
    if (successMessage != null && context.mounted) {
      showAppSnackBar(context, successMessage, duration: const Duration(seconds: 2));
    }
    return true;
  } catch (e, st) {
    AppLog.e(tag, '操作失败', e, st);
    if (!context.mounted) return false;
    showAppSnackBar(
      context,
      failureMessage ?? friendlyError(e),
      duration: const Duration(seconds: 4),
      action: retry == null
          ? null
          : SnackBarAction(
              label: '重试',
              onPressed: () => runGuarded(
                context,
                retry,
                tag: tag,
                successMessage: successMessage,
                failureMessage: failureMessage,
                retry: retry,
              ),
            ),
    );
    return false;
  }
}

/// 把常见异常翻成用户能看懂的中文（技术异常不该直接甩给用户）。
String friendlyError(Object e) {
  final String s = e.toString();
  if (s.contains('SocketException') || s.contains('Connection')) {
    return '网络连接失败，请检查网络后重试';
  }
  if (s.contains('TimeoutException') || s.contains('Timeout')) {
    return '操作超时，请稍后重试';
  }
  if (s.contains('Permission') || s.contains('permission')) {
    return '缺少必要权限，请在系统设置中开启';
  }
  if (s.contains('FileSystemException') || s.contains('No such file')) {
    return '文件读取失败（可能被移动或占用）';
  }
  if (s.contains('MissingPluginException')) {
    return '该能力在当前平台尚未接入';
  }
  return '操作失败：$e';
}

/// 需要用户确认的危险操作（删除/清空）统一弹窗。
///
/// 之前各处自己拼 AlertDialog，标题/按钮顺序不一致（左右手 Vegas 问题）。
/// 统一：取消在左、危险操作在右且用 error 色。
Future<bool> confirmDangerAction(
  BuildContext context, {
  required String title,
  required String content,
  String confirmLabel = '删除',
  String cancelLabel = '取消',
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      title: Text(title),
      content: Text(content),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(c).colorScheme.error,
            // ⚠️ 不要在这里设 minimumSize —— ButtonStyle.minimumSize 是
            // **强制尺寸**而非下限，会把按钮宽度锁死并挟持父布局
            // （详见 lib/widgets/app_button.dart 内的铁律注释）。
            // 高度基线由全局 filledButtonTheme 的 minimumSize.height 兜底，
            // 宽度由父约束 / 文案自然撑开。
          ),
          onPressed: () => Navigator.pop(c, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}
