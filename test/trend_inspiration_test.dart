import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/trend_inspiration_service.dart';

/// 趋势灵感服务的纯逻辑测试（季节判断 + 灵感排序不涉及文件系统）。
void main() {
  group('TrendInspirationService.currentSeason', () {
    test('月份映射季节', () {
      expect(TrendInspirationService.currentSeason(1), '冬');
      expect(TrendInspirationService.currentSeason(2), '冬');
      expect(TrendInspirationService.currentSeason(3), '春');
      expect(TrendInspirationService.currentSeason(5), '春');
      expect(TrendInspirationService.currentSeason(6), '夏');
      expect(TrendInspirationService.currentSeason(8), '夏');
      expect(TrendInspirationService.currentSeason(9), '秋');
      expect(TrendInspirationService.currentSeason(11), '秋');
      expect(TrendInspirationService.currentSeason(12), '冬');
    });

    test('缺省取系统当前月份（不抛异常且合法）', () {
      final String s = TrendInspirationService.currentSeason();
      expect(<String>['春', '夏', '秋', '冬'], contains(s));
    });
  });
}
