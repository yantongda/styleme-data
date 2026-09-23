import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/app_log.dart';

/// 启动日志：把启动期每一步的成败**落盘到应用沙盒**。
///
/// 为什么需要它：release 包看不到控制台输出，真机出现白屏时无现场可取。
/// 本类把「哪一步卡住 / 哪一步抛异常」写成文件，用户可直接从设备导出分析。
///
/// 设计约束（贴合项目红线）：
/// - **零网络**：只写本地文件；
/// - **不阻塞启动**：所有写盘都 best-effort，失败静默；
/// - **不申请权限**：写在 `getApplicationDocumentsDirectory()` 下。
class BootLog {
  BootLog._();

  /// 日志文件名（位于应用文档目录根部，便于用文件管理器找到）。
  static const String fileName = 'boot_log.txt';

  /// 内存缓冲（未落盘前的内容，异常时也一并写出）。
  static final List<String> _lines = <String>[];

  /// 启动时间基准（计算步骤耗时）。
  static final Stopwatch _watch = Stopwatch();

  /// 日志文件路径（首次写盘后缓存）。
  static String? _path;

  /// 单文件大小上限，超出后截断重写，避免长期运行撑爆沙盒。
  static const int _maxBytes = 64 * 1024;

  /// 是否已完成首次写盘（之后每次 append）。
  static bool _flushed = false;

  /// 记录一条带时间戳的启动事件。
  static void mark(String stage, [String? detail]) {
    if (!_watch.isRunning) _watch.start();
    final int ms = _watch.elapsedMilliseconds;
    final String line =
        '[${ms.toString().padLeft(6, ' ')}ms] $stage${detail == null ? '' : ' | $detail'}';
    _lines.add(line);
    // 同时走常规日志（debug 下可见）。
    AppLog.i('boot', line);
    unawaited(_write(line));
  }

  /// 执行一个启动步骤并记录成败（**异常被吞掉并记录**，不中断引导）。
  ///
  /// 返回值恒为 `null`；需要结果时请调用 [stepOf]。
  static Future<void> step(String stage, FutureOr<void> Function() action) async {
    final int t0 = _watch.elapsedMilliseconds;
    try {
      await action();
      mark(stage, 'ok (+${_watch.elapsedMilliseconds - t0}ms)');
    } catch (e, st) {
      // 关键：单步失败不冒泡 —— 启动流程必须继续走到 runApp。
      error(stage, e, st);
    }
  }

  /// 失败步骤的等级更高，单列一行并附堆栈首帧摘要。
  static void error(String stage, Object e, StackTrace st) {
    final String head = st.toString().split('\n').take(3).join(' <- ');
    mark(stage, 'FAILED: $e');
    _lines.add('        $head');
    AppLog.e('boot', '启动步骤失败 [$stage]', e, st);
    unawaited(_write('        $head'));
  }

  /// 安装全局错误处理器（**必须在 main 最前面调用**）。
  static void installGlobalHandlers() {
    // Flutter 框架内异常：默认会打红屏/日志，这里额外落盘。
    final FlutterExceptionHandler? prev = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      _lines.add(
        '[--] FlutterError: ${details.exception}'
        ' @ ${details.library ?? '-'}',
      );
      unawaited(_write(_lines.last));
      prev?.call(details);
    };

    // 平台侧/引擎侧错误（release 下白屏常见来源）。
    PlatformDispatcher.instance.onError = (Object e, StackTrace st) {
      error('platformDispatcher.onError', e, st);
      return true; // 已处理，不再冒泡
    };
  }

  /// 读取当前日志全文（调试页 / 导出用）。
  static Future<String> readAll() async {
    try {
      final String? p = _path ?? await _resolvePath();
      if (p == null) return _lines.join('\n');
      final File f = File(p);
      if (f.existsSync()) return await f.readAsString();
    } catch (_) {
      // 读失败回退内存缓冲。
    }
    return _lines.join('\n');
  }

  /// 清空日志（用户手动重置）。
  static Future<void> clear() async {
    _lines.clear();
    try {
      final String? p = await _resolvePath();
      if (p == null) return;
      final File f = File(p);
      if (await f.exists()) await f.delete();
      _flushed = false;
    } catch (_) {
      // 忽略。
    }
  }

  // -------------------- 内部：落盘 --------------------

  static Future<String?> _resolvePath() async {
    if (_path != null) return _path;
    try {
      final Directory dir = await getApplicationDocumentsDirectory();
      _path = '${dir.path}${Platform.pathSeparator}$fileName';
      return _path;
    } catch (e) {
      // 沙盒目录都拿不到：放弃落盘（不影响启动）。
      AppLog.w('boot', '无法解析沙盒目录，启动日志仅保留在内存：$e');
      return null;
    }
  }

  /// best-effort 写盘：首次覆盖写入，之后追加。
  static Future<void> _write(String line) async {
    try {
      final String? p = await _resolvePath();
      if (p == null) return;
      final File f = File(p);
      if (!_flushed) {
        // 首次：整块写出（含设备/版本头），并清掉上一次运行的残留。
        _flushed = true;
        final String header = '=== StyleMe 启动日志 ===\n'
            '写入时间: ${DateTime.now().toIso8601String()}\n'
            '模式: ${kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug')}\n'
            '平台: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}\n'
            '------------------------------------\n';
        await f.writeAsString('$header${_lines.join('\n')}\n',
            flush: true);
        return;
      }
      final int size = await f.length();
      if (size > _maxBytes) {
        // 超限：保留头部 + 最近内容，避免无限增长。
        await f.writeAsString('${_lines.join('\n')}\n', flush: true);
        return;
      }
      await f.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (e) {
      // 写盘失败绝不冒泡（可能只是存储满 / 无权限）。
      debugPrint('[boot] 写盘失败：$e');
    }
  }
}
