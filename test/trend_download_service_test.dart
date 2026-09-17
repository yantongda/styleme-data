import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/services/trend_download_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('joinUrl', () {
    test('规范化多余斜杠', () {
      expect(
        TrendDownloadService.joinUrl(
          'https://example.com/base/',
          'trends/weekly.json',
        ),
        'https://example.com/base/trends/weekly.json',
      );
      expect(
        TrendDownloadService.joinUrl(
          'https://example.com/base',
          '/trends/weekly.json',
        ),
        'https://example.com/base/trends/weekly.json',
      );
    });
  });

  group('parseTrendItems', () {
    test('数组 schema', () {
      final List<TrendItem> items = TrendDownloadService.parseTrendItems('''
[
  {"title": "静奢风", "summary": "低调面料与剪裁", "tags": ["米色", "大衣"], "season": "秋冬"},
  {"title": "多巴胺", "summary": "高饱和撞色", "tags": ["彩色"]}
]
''');
      expect(items, hasLength(2));
      expect(items.first.title, '静奢风');
      expect(items.first.tags, contains('大衣'));
      expect(items.first.season, '秋冬');
    });

    test('对象 schema（items / trends / data 键）', () {
      expect(
        TrendDownloadService.parseTrendItems('{"items":[{"title":"A"}]}'),
        hasLength(1),
      );
      expect(
        TrendDownloadService.parseTrendItems('{"trends":[{"title":"B"}]}'),
        hasLength(1),
      );
      expect(
        TrendDownloadService.parseTrendItems('{"data":[{"title":"C"}]}'),
        hasLength(1),
      );
    });

    test('缺 title 用兜底、坏 JSON 返回空（不抛异常）', () {
      final List<TrendItem> items =
          TrendDownloadService.parseTrendItems('[{"summary":"只有摘要"}]');
      expect(items, hasLength(1));
      expect(items.first.title, isEmpty);
      expect(items.first.summary, '只有摘要');

      expect(TrendDownloadService.parseTrendItems('not json'), isEmpty);
      expect(TrendDownloadService.parseTrendItems('42'), isEmpty);
      expect(TrendDownloadService.parseTrendItems('{}'), isEmpty);
    });
  });

  group('隐私红线行为', () {
    test('kTrendDefaultEnabled 必须为 false（默认零网络）', () {
      expect(TrendDownloadService.kTrendDefaultEnabled, isFalse);
    });

    test('未启用时 fetchAll 不发起请求（返回「未启用」结果）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final List<TrendFetchResult> results =
          await TrendDownloadService.instance.fetchAll();
      // 本沙盒无资产清单（rootBundle 无该资产时 sources 可能为空），
      // 但只要返回了结果，必须全部是「未启用」且 ok=false。
      for (final TrendFetchResult r in results) {
        expect(r.ok, isFalse);
        expect(r.message, '未启用趋势数据');
      }
    });

    test('启用开关持久化', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(await TrendDownloadService.instance.isEnabled(), isFalse);
      await TrendDownloadService.instance.setEnabled(true);
      expect(await TrendDownloadService.instance.isEnabled(), isTrue);
      await TrendDownloadService.instance.setEnabled(false);
      expect(await TrendDownloadService.instance.isEnabled(), isFalse);
    });
  });

  group('saveTrend 防路径穿越', () {
    test('key 清洗后为空 → ArgumentError（不触达目录创建）', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      // '../..' 清洗后为空串：必须先校验再 IO，否则纯穿越 key 会漏。
      await expectLater(
        TrendDownloadService.instance.saveTrend(
          '../..',
          Uint8List.fromList(<int>[120]),
        ),
        throwsArgumentError,
      );
    });
  });
}
