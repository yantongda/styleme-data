import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 趋势数据源定义（来自内置清单资产，URL 字面量只存在于资产文件，
/// lib/ 源码零 URL 字面量 —— 与模型清单同一红线策略）。
class TrendSource {
  /// 稳定标识（weekly / seasonal），同时作为本地缓存文件名。
  final String key;

  /// 中文展示名。
  final String label;

  /// 相对 [baseUrl] 的路径（如 trends/weekly.json）。
  final String path;

  const TrendSource({required this.key, required this.label, required this.path});

  factory TrendSource.fromJson(Map<String, Object?> json) => TrendSource(
        key: (json['key'] as String?) ?? '',
        label: (json['label'] as String?) ?? '',
        path: (json['path'] as String?) ?? '',
      );
}

/// 单条趋势（宽松 schema：title/summary/tags/season 均可选）。
class TrendItem {
  final String title;
  final String summary;
  final List<String> tags;
  final String season;

  const TrendItem({
    required this.title,
    required this.summary,
    required this.tags,
    required this.season,
  });

  factory TrendItem.fromJson(Map<String, Object?> json) {
    List<String> tagsOf(Object? v) =>
        (v as List<Object?>?)?.cast<String>() ?? const <String>[];
    final String summary = (json['summary'] as String?) ??
        (json['text'] as String?) ??
        '';
    return TrendItem(
      title: (json['title'] as String?) ?? '',
      summary: summary,
      tags: tagsOf(json['tags']),
      season: (json['season'] as String?) ?? '',
    );
  }
}

/// 一次数据源拉取结果。
class TrendFetchResult {
  final TrendSource source;
  final bool ok;
  final String message;

  const TrendFetchResult({
    required this.source,
    required this.ok,
    required this.message,
  });
}

/// 趋势数据下载服务（对接 styleme-data 仓库的公开趋势 JSON）。
///
/// **隐私红线（与电商/模型下载同一策略，红线测试强制）**：
/// - [kTrendDefaultEnabled] = false：默认关闭，配置前零网络；
/// - 只有用户在设置页显式开启（`trend_enabled`）后才可能发起请求；
/// - 请求仅限 GET（[getUrl]），不带任何用户数据 / 头信息 / Cookie；
/// - URL 字面量只存在于 `assets/trends/trend_manifest.json`，lib/ 零 URL。
class TrendDownloadService {
  TrendDownloadService._();

  static final TrendDownloadService instance = TrendDownloadService._();

  /// 红线常量：趋势下载默认关闭（offline_red_line_test 强制断言）。
  static const bool kTrendDefaultEnabled = false;

  /// 清单资产路径。
  static const String kAssetPath = 'assets/trends/trend_manifest.json';

  static const String kPrefEnabled = 'trend_enabled';
  static const String kPrefLastUpdated = 'trend_last_updated_at';
  static const String kPrefNoticeShown = 'trend_notice_shown';

  String _baseUrl = '';
  List<TrendSource> _sources = const <TrendSource>[];
  Future<void>? _loading;

  /// 清单 baseUrl（未加载为空串）。
  String get baseUrl => _baseUrl;

  /// 数据源列表（未加载为空）。
  List<TrendSource> get sources => _sources;

  bool get isLoaded => _loading != null;

  /// 加载清单（幂等）。
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final String raw = await rootBundle.loadString(kAssetPath);
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) return;
      _baseUrl = (decoded['baseUrl'] as String?) ?? '';
      _sources = (decoded['sources'] as List<Object?>? ?? const <Object?>[])
          .whereType<Map<Object?, Object?>>()
          .map((Map<Object?, Object?> e) =>
              TrendSource.fromJson(e.cast<String, Object?>()))
          .toList();
    } catch (e) {
      debugPrint('趋势清单加载失败：$e');
    }
  }

  /// 是否已启用（默认 [kTrendDefaultEnabled] = false）。
  Future<bool> isEnabled() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(kPrefEnabled) ?? kTrendDefaultEnabled;
  }

  Future<void> setEnabled(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kPrefEnabled, value);
  }

  /// 首次说明弹窗是否已展示过。
  Future<bool> noticeShown() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getBool(kPrefNoticeShown) ?? false;
  }

  Future<void> setNoticeShown() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kPrefNoticeShown, true);
  }

  /// 上次成功更新的 ISO 时间（null = 从未更新）。
  Future<String?> lastUpdatedAt() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(kPrefLastUpdated);
  }

  /// URL 拼接（纯函数可测）：规范化多余斜杠后以单斜杠连接。
  static String joinUrl(String base, String path) {
    final String b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final String p = path.startsWith('/') ? path : '/$path';
    return '$b$p';
  }

  /// 拉取全部数据源并落盘。
  ///
  /// 未启用（[isEnabled] false）时**不发起任何请求**，每个源返回
  /// 「未启用」结果 —— 保证配置前零网络。
  Future<List<TrendFetchResult>> fetchAll() async {
    await ensureLoaded();
    final List<TrendFetchResult> results = <TrendFetchResult>[];
    if (sources.isEmpty) {
      return results;
    }
    if (!await isEnabled()) {
      return <TrendFetchResult>[
        for (final TrendSource s in sources)
          TrendFetchResult(source: s, ok: false, message: '未启用趋势数据'),
      ];
    }
    if (_baseUrl.isEmpty) {
      return <TrendFetchResult>[
        for (final TrendSource s in sources)
          TrendFetchResult(source: s, ok: false, message: '清单缺少 baseUrl'),
      ];
    }

    bool anyOk = false;
    for (final TrendSource s in sources) {
      final Uint8List? bytes = await getUrl(joinUrl(_baseUrl, s.path));
      if (bytes == null) {
        results.add(TrendFetchResult(
          source: s,
          ok: false,
          message: '下载失败（网络不可用或地址无效）',
        ));
        continue;
      }
      try {
        await saveTrend(s.key, bytes);
        results.add(TrendFetchResult(source: s, ok: true, message: '已更新'));
        anyOk = true;
      } catch (e) {
        results.add(TrendFetchResult(source: s, ok: false, message: '保存失败：$e'));
      }
    }
    if (anyOk) {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          kPrefLastUpdated, DateTime.now().toIso8601String());
    }
    return results;
  }

  /// GET 一个 URL（**服务内唯一触网点**；仅 GET、不带任何用户数据）。
  ///
  /// 任何异常返回 null（调用方降级），不抛出。
  Future<Uint8List?> getUrl(String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final HttpClientRequest request =
          await client.getUrl(Uri.parse(url));
      final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      final BytesBuilder builder = BytesBuilder(copy: false);
      await for (final List<int> chunk in response) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } catch (e) {
      debugPrint('趋势下载失败：$e');
      return null;
    } finally {
      client.close();
    }
  }

  /// 沙盒趋势目录：docs/trends/。
  Future<Directory> trendsDirectory() async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory('${base.path}/trends');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  /// 保存一个数据源（key 做文件名，防路径穿越：只允许字母数字下划线）。
  Future<String> saveTrend(String key, Uint8List bytes) async {
    final String safeKey =
        key.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
    if (safeKey.isEmpty) throw ArgumentError('非法趋势 key');
    final Directory dir = await trendsDirectory();
    final File f = File('${dir.path}/$safeKey.json');
    await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  /// 读取本地已下载趋势：[(源 key, 条目列表)]。
  Future<List<(String, List<TrendItem>)>> loadLocal() async {
    await ensureLoaded();
    final List<(String, List<TrendItem>)> out = <(String, List<TrendItem>)>[];
    final Directory dir = await trendsDirectory();
    if (!dir.existsSync()) return out;
    for (final TrendSource s in _sources) {
      final File f = File('${dir.path}/${s.key}.json');
      if (!f.existsSync()) continue;
      try {
        out.add((s.key, parseTrendItems(f.readAsStringSync())));
      } catch (_) {
        // 坏文件跳过。
      }
    }
    return out;
  }

  /// 解析趋势 JSON（纯函数可测；宽松兼容数组 / {items|trends|data:[…]}）。
  ///
  /// 解析异常返回空列表（坏数据不抛异常）。
  static List<TrendItem> parseTrendItems(String raw) {
    try {
      final Object? decoded = jsonDecode(raw);
      List<Object?> list;
      if (decoded is List<Object?>) {
        list = decoded;
      } else if (decoded is Map<String, Object?>) {
        list = (decoded['items'] ?? decoded['trends'] ?? decoded['data'])
                as List<Object?>? ??
            const <Object?>[];
      } else {
        return const <TrendItem>[];
      }
      return <TrendItem>[
        for (final Object? e in list)
          if (e is Map<String, Object?>) TrendItem.fromJson(e),
      ];
    } catch (_) {
      return const <TrendItem>[];
    }
  }
}
