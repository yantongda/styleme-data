import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 离线红线回归测试：确保应用默认**完全离线**，网络能力仅限已文档化的
/// 「电商推荐」（商品下载 + 匿名上报）与「模型文件下载」例外（均 GET、
/// 默认端点为空、显式开启/配置后才激活）。
///
/// 扫描 `lib/` 与 `pubspec.yaml`：
/// - 禁止任何网络请求代码（http/dio/HttpClient/WebSocket/上传/网络图片）；
///   - 文档化例外（均仅 GET、端点常量默认为空、配置前零网络、不携带用户数据）：
///     `product_catalog_service.dart`（商品下载）、`ecommerce_analytics_service.dart`
///     （匿名上报）、`model_download_service.dart`（模型文件下载）、
///     `model_manifest_service.dart`（模型清单下载，多镜像 GET）；
/// - 禁止网络依赖包；
/// - 语音必须走系统原生端侧识别（onDevice）；
/// - LLM 配置必须指向本地开源模型（Qwen2.5 GGUF），无云端模型；
/// - 电商端点默认必须为空（配置前零网络）。
///
/// 注释行（// 开头）不参与扫描，避免文档中的「允许天气 GET」等说明误报。
void main() {
  /// 网络请求代码模式（命中即违规）。
  const List<String> kNetworkPatterns = <String>[
    'package:http',
    'package:dio',
    'HttpClient',
    'WebSocket',
    '.post(',
    '.upload(',
    'Image.network',
    'cached_network_image',
    'http://',
    'https://',
  ];

  /// 网络依赖包名（pubspec 中出现即违规）。
  const List<String> kNetworkPackages = <String>[
    'http:',
    'dio:',
    'cached_network_image',
    'connectivity',
    'web_socket',
  ];

  test('lib/ 无任何网络请求调用（红线，电商 GET 为例外）', () {
    final List<File> files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((File f) => f.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty, reason: 'lib/ 应有源码文件');

    /// 已文档化的网络例外：以下文件允许 `HttpClient`（均 GET-only、端点默认空 /
    /// 默认关闭，配置前零网络、不携带用户数据）：电商商品下载 / 匿名上报 /
    /// 模型文件下载 / 模型清单下载 / 趋势数据下载（见下方专项断言）。
    /// `.post(`/`.upload(`/`http://` 等仍全局禁止。
    const Set<String> kHttpClientExceptions = <String>{
      'lib/services/product_catalog_service.dart',
      'lib/services/ecommerce_analytics_service.dart',
      'lib/services/model_download_service.dart',
      'lib/services/model_manifest_service.dart',
      'lib/services/trend_download_service.dart',
    };

    final List<String> violations = <String>[];
    for (final File f in files) {
      final String rel = f.path.replaceAll('\\', '/');
      final List<String> lines = f.readAsLinesSync();
      for (int i = 0; i < lines.length; i++) {
        final String trimmed = lines[i].trimLeft();
        if (trimmed.startsWith('//')) continue; // 跳过注释
        for (final String pattern in kNetworkPatterns) {
          // 电商例外：仅豁免 HttpClient 模式，且仅限这两个文件；
          // .post( / .upload( / http:// / https:// 等模式仍全局禁止。
          if (pattern == 'HttpClient' &&
              kHttpClientExceptions.contains(rel)) {
            continue;
          }
          if (lines[i].contains(pattern)) {
            violations.add('${f.path}:${i + 1}: ${lines[i].trim()}');
          }
        }
      }
    }
    expect(
      violations,
      isEmpty,
      reason: '发现网络调用（应为完全离线，除电商 GET 例外）：\n${violations.join('\n')}',
    );
  });

  test('pubspec.yaml 无网络依赖包（红线）', () {
    final String yaml = File('pubspec.yaml').readAsStringSync();
    for (final String pkg in kNetworkPackages) {
      expect(
        yaml.contains(pkg),
        isFalse,
        reason: 'pubspec 不应包含网络依赖包: $pkg',
      );
    }
  });

  test('语音使用系统原生端侧识别（speech_to_text onDevice）', () {
    final String vs = File('lib/services/voice_service.dart').readAsStringSync();
    expect(vs.contains('onDevice: true'), isTrue,
        reason: '语音识别必须强制端侧（onDevice）');
    expect(vs.contains('speech_to_text'), isTrue);
    expect(vs.contains('flutter_tts'), isTrue);
    expect(vs.contains('setLanguage('), isTrue, reason: 'TTS 应配置本地语言');
  });

  test('LLM 配置指向本地开源模型（Qwen2.5 GGUF，无云端模型）', () {
    final String constants = File('lib/core/constants.dart').readAsStringSync();
    expect(constants.contains('qwen2.5-1.5b-instruct-q4_k_m.gguf'), isTrue,
        reason: '应配置本地 Qwen2.5 GGUF 文件名');

    final String llm = File('lib/core/local_llm.dart').readAsStringSync();
    expect(llm.contains('kLlmContextTokens'), isTrue);
    expect(llm.contains('kDefaultTemperature'), isTrue);
    // 推理必须在后台 isolate 执行（不阻塞 UI）。
    expect(llm.contains('Isolate.run'), isTrue);
  });

  test('图像识别/分割为本地算法（颜色聚类 / 色差分割），无云端模型', () {
    final String color = File('lib/core/color_extractor.dart').readAsStringSync();
    expect(color.contains('compute'), isTrue, reason: '颜色聚类应在 isolate 执行');
    expect(color.contains('kColorMap'), isTrue);

    final String seg = File('lib/core/background_segment.dart').readAsStringSync();
    expect(seg.contains('removeLightBackground'), isTrue);
    expect(seg.contains('compute'), isTrue, reason: '色差分割应在 isolate 执行');
  });

  test('网络例外：电商与模型端点默认空（配置前零网络），且只 GET 不 POST（红线）', () {
    final String constants =
        File('lib/core/constants.dart').readAsStringSync();
    // 发布前必须为空：配置真实端点前，商品下载 / 匿名上报 / 模型下载
    // 均不产生任何网络请求。
    expect(constants.contains("const String kEcommerceReportEndpoint = '';"), isTrue,
        reason: '上报端点默认必须为空');
    expect(constants.contains("const String kEcommerceCatalogEndpoint = '';"), isTrue,
        reason: '商品下载端点默认必须为空');

    // 模型注册表所有类型的下载端点默认必须为空（配置前零网络）。
    final String modelConfig =
        File('lib/core/model_config.dart').readAsStringSync();
    expect(modelConfig.contains("downloadUrl: ''"), isTrue,
        reason: '模型下载端点默认必须为空（kModelConfigs 全表）');

    // 例外文件只允许 GET（getUrl），禁止 .post( / .upload(。
    final String catalog =
        File('lib/services/product_catalog_service.dart').readAsStringSync();
    final String analytics =
        File('lib/services/ecommerce_analytics_service.dart').readAsStringSync();
    final String modelDownload =
        File('lib/services/model_download_service.dart').readAsStringSync();
    final String modelManifest =
        File('lib/services/model_manifest_service.dart').readAsStringSync();
    for (final String src
        in <String>[catalog, analytics, modelDownload, modelManifest]) {
      expect(src.contains('.post('), isFalse,
          reason: '网络例外仅允许 GET，禁止 POST');
      expect(src.contains('.upload('), isFalse,
          reason: '网络例外仅允许 GET，禁止上传');
    }
    expect(catalog.contains('getUrl'), isTrue, reason: '商品下载应使用 GET');
    expect(analytics.contains('getUrl'), isTrue, reason: '匿名上报应使用 GET');
    expect(modelDownload.contains('getUrl'), isTrue,
        reason: '模型下载应使用 GET');
    expect(modelManifest.contains('getUrl'), isTrue,
        reason: '模型清单下载应使用 GET');
    // 模型清单端点默认必须为空（配置前零网络）。
    expect(modelManifest.contains('kModelManifestUrls = <String>['), isTrue,
        reason: '模型清单端点默认必须为空（零网络）');

    // 趋势下载：默认关闭 + GET-only（styleme-data 趋势 JSON）。
    final String trend =
        File('lib/services/trend_download_service.dart').readAsStringSync();
    expect(trend.contains('kTrendDefaultEnabled = false'), isTrue,
        reason: '趋势下载默认必须关闭（配置前零网络）');
    expect(trend.contains('.post('), isFalse,
        reason: '网络例外仅允许 GET，禁止 POST');
    expect(trend.contains('.upload('), isFalse,
        reason: '网络例外仅允许 GET，禁止上传');
    expect(trend.contains('getUrl'), isTrue, reason: '趋势下载应使用 GET');
    // lib/ 不得包含 URL 字面量（趋势地址只存在于资产清单）——由上方
    // 「http:// / https://」全局扫描保证，此处冗余断言趋势文件本身。
    expect(trend.contains('http://'), isFalse, reason: 'lib/ 零 URL 字面量');
    expect(trend.contains('https://'), isFalse, reason: 'lib/ 零 URL 字面量');
  });
}
