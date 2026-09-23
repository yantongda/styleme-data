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

  /// 已完成首次写入（含头部）的路径集合（双写时主/副位置各自判定）。
  static final Set<String> _flushedPaths = <String>{};

  /// Android 外部副路径缓存（`getExternalStorageDirectory()` 较慢，只解析一次）。
  static String? _externalPathCache;
  static bool _externalPathResolved = false;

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
      _flushedPaths.clear();
    } catch (_) {
      // 忽略。
    }
  }

  // -------------------- 内部：落盘 --------------------

  /// 解析日志文件路径。
  ///
  /// ⚠️ 真机排查坑（2026-09-23）：`getApplicationDocumentsDirectory()` 在
  /// Android 上返回的是 **应用私有目录**
  /// （`/data/user/0/<pkg>/app_flutter/`），**不是**
  /// `Android/data/<pkg>/files/`。用户在文件管理器里按后者找永远找不到。
  ///
  /// 因此这里做**双写**：
  /// 1. 主位置：`getApplicationDocumentsDirectory()`（应用私有，始终可写）；
  /// 2. 副位置：`Android/data/<pkg>/files/`（外部可访问，用户能直接拿到），
  ///    仅在 Android 且目录可写时写入 —— 失败静默，不影响主流程。
  ///
  /// 两处内容一致，用户从任一路径都能取到。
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

  /// 用户可直接访问的副路径（`Android/data/<pkg>/files/boot_log.txt`）。
  ///
  /// 通过 `getExternalStorageDirectory()` 定位（Android 上即
  /// `/storage/emulated/0/Android/data/<pkg>/files`），无需任何存储权限。
  /// 非 Android 平台返回 null。结果缓存。
  static Future<String?> _externalPath() async {
    if (_externalPathResolved) return _externalPathCache;
    _externalPathResolved = true;
    if (!Platform.isAndroid) return null;
    try {
      final Directory? dir = await getExternalStorageDirectory();
      if (dir == null) return null;
      _externalPathCache =
          '${dir.path}${Platform.pathSeparator}$fileName';
      return _externalPathCache;
    } catch (_) {
      return null;
    }
  }

  /// 当前日志文件的**全部**落盘路径（供设置页展示给用户）。
  static Future<List<String>> describePaths() async {
    final List<String> out = <String>[];
    final String? main = await _resolvePath();
    if (main != null) out.add(main);
    final String? ext = await _externalPath();
    if (ext != null) out.add(ext);
    return out;
  }

  /// best-effort 写盘：首次覆盖写入，之后追加（主位置 + Android 外部副位置）。
  static Future<void> _write(String line) async {
    await _writeTo(await _resolvePath(), line);
    // 副位置：让用户能在文件管理器里直接找到（HarmonyOS 上报「找不到」的高频原因）。
    final String? ext = await _externalPath();
    if (ext != null) await _writeTo(ext, line);
  }

  static Future<void> _writeTo(String? p, String line) async {
    if (p == null) return;
    try {
      final File f = File(p);
      // 每个路径各自判定「是否首次写入」——双写时主/副位置都要有头部。
      if (!_flushedPaths.contains(p)) {
        _flushedPaths.add(p);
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
        // 超限：只保留内存里最近的记录，避免无限增长。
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
