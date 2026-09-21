import 'package:flutter/foundation.dart';

/// 统一日志输出（排查「按了没反应」类问题的第一现场）。
///
/// 为什么不用 `print`：
/// - 项目 `analysis_options.yaml` 开了 `avoid_print` 规则，`print` 直接报错；
/// - `debugPrint` 有节流，长日志不会被控制台截断成两半。
///
/// 统一格式：`HH:mm:ss.mmm [等级/标签] 消息`，便于用 `tag` 过滤整条链路：
/// ```text
/// 12:03:11.482 [D/ui.tap] 点击 下载 (model=qwen2.5-1.5b)
/// 12:03:11.510 [E/permission] 麦克风权限被拒
/// ```
///
/// 约定标签（新增时请沿用前缀，便于 grep）：
/// - `ui.tap` —— 所有用户点击/长按（含被忽略的重复点击）；
/// - `permission` —— 权限查询与请求；
/// - `asr` / `tts` —— 语音识别与播报状态机；
/// - `download` —— 模型/语音包下载；
/// - `lifecycle` —— 页面初始化与销毁；
/// - `error` —— 异常兜底。
class AppLog {
  AppLog._();

  /// 全局开关。测试里可关掉以避免噪声（生产构建默认保留，便于抓现场日志）。
  static bool enabled = true;

  static String _time() {
    final DateTime now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    String three(int v) => v.toString().padLeft(3, '0');
    return '${two(now.hour)}:${two(now.minute)}:${two(now.second)}'
        '.${three(now.millisecond)}';
  }

  static void _emit(String level, String tag, String msg) {
    if (!enabled) return;
    debugPrint('${_time()} [$level/$tag] $msg');
  }

  /// 调试级（默认流程埋点）。
  static void d(String tag, String msg) => _emit('D', tag, msg);

  /// 信息级（关键状态迁移）。
  static void i(String tag, String msg) => _emit('I', tag, msg);

  /// 警告级（可恢复的异常路径）。
  static void w(String tag, String msg) => _emit('W', tag, msg);

  /// 错误级（含异常对象与堆栈）。
  static void e(String tag, String msg, [Object? error, StackTrace? stack]) {
    final String tail = error == null ? '' : ' err=$error';
    _emit('E', tag, '$msg$tail');
    if (stack != null) debugPrint('$stack');
  }
}
