import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/core/device_utils.dart';
import 'package:styleme/core/responsive.dart';

void main() {
  group('gridColumnsForWidth 自适应列数', () {
    test('极窄/常规手机 → 2 列', () {
      expect(gridColumnsForWidth(320), 2);
      expect(gridColumnsForWidth(360), 2);
      expect(gridColumnsForWidth(599), 2);
    });
    test('大屏手机/横屏 → 3 列', () {
      expect(gridColumnsForWidth(600), 3);
      expect(gridColumnsForWidth(899), 3);
    });
    test('平板 → 4 列', () {
      expect(gridColumnsForWidth(900), 4);
      expect(gridColumnsForWidth(1400), 4);
    });
  });

  group('previewStrategyForTier 映射', () {
    test('high → ai、medium → 2D、low → 平铺', () {
      expect(previewStrategyForTier(DeviceTier.high), PreviewStrategy.ai);
      expect(
        previewStrategyForTier(DeviceTier.medium),
        PreviewStrategy.composite2d,
      );
      expect(previewStrategyForTier(DeviceTier.low), PreviewStrategy.tiled);
    });
  });

  test('previewStrategyLabel', () {
    expect(previewStrategyLabel(PreviewStrategy.ai), 'AI 试穿图');
    expect(previewStrategyLabel(PreviewStrategy.composite2d), '2D 贴图合成');
    expect(previewStrategyLabel(PreviewStrategy.tiled), '平铺拼接（轻量）');
  });
}
