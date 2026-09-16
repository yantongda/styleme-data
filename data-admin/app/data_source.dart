// StyleMe 数据多源下载器（拷入 APP 工程 lib/services/ 使用）
//
// 设计要点（与项目隐私红线一致）：
// - 仅 GET；端点默认空 => 零网络；显式配置/开启才激活。
// - 多源顺序：jsDelivr(GitHub 加速) -> Gitee raw -> 腾讯云 COS -> GitHub raw（兜底）。
// - 超时降级：单源超时/404/非 200 自动切换下一源；全部失败返回 null。
// - 文本与二进制通用：fetchText / fetchBytes / downloadToFile。
//
// 用法：
//   final fetcher = MultiSourceFetcher();
//   final text = await fetcher.fetchText([
//     'https://cdn.jsdelivr.net/gh/yantongda/styleme-data@main/trends/2026/trends_2026_w34.json',
//     'https://gitee.com/yantongda/styleme-data/raw/main/trends/2026/trends_2026_w34.json',
//     'https://styleme-data-1250000000.cos.ap-guangzhou.myqcloud.com/trends/2026/trends_2026_w34.json',
//     'https://raw.githubusercontent.com/yantongda/styleme-data/main/trends/2026/trends_2026_w34.json',
//   ]);
//
// 与现有服务集成：
//   - ProductCatalogService._fetchFromEndpoint：把单一 endpoint 换成
//     MultiSourceFetcher.multiSourceFor('products/products.json')。
//   - ModelDownloadService.downloadAndActivate(urlOverride:)：
//     urlOverride 传 MultiSourceFetcher 依次解析后的 COS URL（模型走 COS 主分发，
//     GitHub Release 兜底），下载逻辑不变。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 多源抓取器：依次尝试候选 URL，返回第一个成功的结果。
class MultiSourceFetcher {
  MultiSourceFetcher({this.timeoutSeconds = 10, this.httpClient});

  /// 单源超时（秒），超时即降级下一源。
  final int timeoutSeconds;

  /// 测试可注入的 HttpClient（生产走默认）。
  final HttpClient? httpClient;

  static const String owner = 'yantongda'; // TODO: 改为实际 GitHub/Gitee 用户名
  static const String repo = 'styleme-data';
  static const String cosBucket = 'styleme-data-1250000000'; // TODO: 改为实际 COS 桶
  static const String cosRegion = 'ap-guangzhou';

  /// 为仓库内相对路径生成四源候选 URL（按优先级排列）。
  static List<String> multiSourceFor(String repoPath) {
    return [
      // 1) jsDelivr（GitHub 国内加速，JSON 小文件首选）
      'https://cdn.jsdelivr.net/gh/$owner/$repo@main/$repoPath',
      // 2) Gitee raw（仓库镜像后可用）
      'https://gitee.com/$owner/$repo/raw/main/$repoPath',
      // 3) 腾讯云 COS（主分发，模型等大文件首选；需要 COS 已同步）
      'https://$cosBucket.cos.$cosRegion.myqcloud.com/$repoPath',
      // 4) GitHub raw（兜底）
      'https://raw.githubusercontent.com/$owner/$repo/main/$repoPath',
    ];
  }

  HttpClient _newClient() {
    if (httpClient != null) {
      return httpClient!;
    }
    return HttpClient()
      ..connectionTimeout = Duration(seconds: timeoutSeconds)
      ..userAgent = 'StyleMe/1.0';
  }

  /// 抓取文本（JSON 等）；全部源失败返回 null。
  Future<String?> fetchText(List<String> urls) async {
    final bytes = await fetchBytes(urls);
    if (bytes == null) {
      return null;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// 抓取字节；全部源失败返回 null。
  Future<Uint8List?> fetchBytes(List<String> urls) async {
    final client = _newClient();
    try {
      for (final url in urls) {
        try {
          final request = await client
              .getUrl(Uri.parse(url))
              .timeout(Duration(seconds: timeoutSeconds));
          final response = await request.close()
              .timeout(Duration(seconds: timeoutSeconds));
          if (response.statusCode == 200) {
            final bytes = await consolidateHttpClientResponseBytes(response);
            return bytes;
          }
          debugPrint('[MultiSource] ${response.statusCode} -> $url');
        } on Exception catch (e) {
          debugPrint('[MultiSource] fail $url: $e');
        }
      }
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// 下载到本地文件；成功返回文件路径，全部源失败返回 null。
  Future<String?> downloadToFile(List<String> urls, String destPath) async {
    final bytes = await fetchBytes(urls);
    if (bytes == null) {
      return null;
    }
    final file = File(destPath);
    await file.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return destPath;
  }
}
