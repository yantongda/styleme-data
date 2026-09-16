import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/body_metrics.dart';
import 'package:styleme/models/item_measurements.dart';
import 'package:styleme/services/fit_calculator.dart';

/// [FitCalculator] / [ItemMeasurements] 试穿长度计算引擎测试。
///
/// 覆盖：衣摆位置比例换算（上衣/连衣裙/裤装）、三组判断阈值边界、
/// 分类映射、整体结论、尺寸序列化与品类默认值。纯 Dart 测试，无 DB 依赖。
void main() {
  group('calculateHemPosition 衣摆位置比例', () {
    test('上衣：衣长 ÷ 身高', () {
      // 68cm 衣长 / 165cm 身高 ≈ 0.412（T 恤常规比例）。
      expect(
        calculateHemPosition(68, 165, type: FitGarmentType.top),
        closeTo(0.412, 0.001),
      );
    });

    test('连衣裙：裙长 ÷ 身高', () {
      // 95cm 裙长 / 165cm 身高 ≈ 0.576（膝盖下 ~ 小腿中部的常规连衣裙）。
      expect(
        calculateHemPosition(95, 165, type: FitGarmentType.dress),
        closeTo(0.576, 0.001),
      );
    });

    test('裤装：裤长 ÷ 腿长（腰到地 = 0.63 × 身高）', () {
      // 100cm 裤长 / (165 × 0.63 = 103.95cm 腿长) ≈ 0.962。
      expect(
        calculateHemPosition(100, 165, type: FitGarmentType.pant),
        closeTo(0.962, 0.001),
      );
    });

    test('非法输入返回 0（不抛异常）', () {
      expect(calculateHemPosition(0, 165), 0);
      expect(calculateHemPosition(68, 0), 0);
      expect(calculateHemPosition(-5, 165), 0);
    });
  });

  group('上衣判断：<0.35 偏短，0.35~0.48 合适，>0.48 偏长', () {
    test('边界与区间', () {
      expect(judgeTopLength(0.34).level, FitVerdictLevel.tooShort);
      expect(judgeTopLength(0.35).level, FitVerdictLevel.fit);
      expect(judgeTopLength(0.48).level, FitVerdictLevel.fit);
      expect(judgeTopLength(0.49).level, FitVerdictLevel.tooLong);
    });

    test('偏短结论带「可能露腰」提示', () {
      final FitVerdict v = judgeTopLength(0.28);
      expect(v.label, '偏短');
      expect(v.advice, '偏短，可能露腰');
    });
  });

  group('连衣裙判断：<0.50 偏短，0.50~0.75 合适，>0.75 偏长', () {
    test('边界与区间', () {
      expect(judgeDressLength(0.49).level, FitVerdictLevel.tooShort);
      expect(judgeDressLength(0.50).level, FitVerdictLevel.fit);
      expect(judgeDressLength(0.75).level, FitVerdictLevel.fit);
      expect(judgeDressLength(0.76).level, FitVerdictLevel.tooLong);
    });
  });

  group('裤装判断：<0.92 偏短，0.92~1.02 合适，>1.02 拖地', () {
    test('边界与区间', () {
      expect(judgePantLength(0.91).level, FitVerdictLevel.tooShort);
      expect(judgePantLength(0.92).level, FitVerdictLevel.fit);
      expect(judgePantLength(1.02).level, FitVerdictLevel.fit);
      expect(judgePantLength(1.03).level, FitVerdictLevel.tooLong);
    });

    test('超长裤装标签为「拖地」', () {
      final FitVerdict v = judgePantLength(1.10);
      expect(v.label, '拖地');
      expect(v.advice, contains('拖地'));
    });
  });

  group('fitGarmentTypeFor 分类映射', () {
    test('上装 / 外套 → top', () {
      expect(fitGarmentTypeFor('top', 'tshirt'), FitGarmentType.top);
      expect(fitGarmentTypeFor('outer', 'coat'), FitGarmentType.top);
    });

    test('连衣裙（任意分类，标签兜底归入 top）→ dress', () {
      expect(fitGarmentTypeFor('top', '连衣裙'), FitGarmentType.dress);
      expect(fitGarmentTypeFor('top', 'dress'), FitGarmentType.dress);
    });

    test('裤装 → pant；半身裙 / 鞋 / 配饰 → 不判断', () {
      expect(fitGarmentTypeFor('bottom', 'jeans'), FitGarmentType.pant);
      expect(fitGarmentTypeFor('bottom', '休闲裤'), FitGarmentType.pant);
      expect(fitGarmentTypeFor('bottom', '短裤'), FitGarmentType.pant);
      expect(fitGarmentTypeFor('bottom', '半身裙'), isNull);
      expect(fitGarmentTypeFor('shoes', 'sneakers'), isNull);
      expect(fitGarmentTypeFor('accessory', 'hat'), isNull);
    });
  });

  group('GarmentFit.compute 端到端', () {
    test('默认 T 恤在常规身高下合适', () {
      // 品类默认衣长 68cm @ 165cm → 0.412 → 合适。
      final GarmentFit f = GarmentFit.compute(
        category: 'top',
        subcategory: 'tshirt',
        heightCm: 165,
      );
      expect(f.lengthCm, 68);
      expect(f.verdict.level, FitVerdictLevel.fit);
    });

    test('同一条裤子，身高越高越容易「拖地」', () {
      // 默认裤长 100cm：165cm 合适，155cm 时裤长/腿长 ≈ 1.024 → 拖地。
      final GarmentFit tall = GarmentFit.compute(
        category: 'bottom',
        subcategory: 'jeans',
        heightCm: 165,
      );
      final GarmentFit short = GarmentFit.compute(
        category: 'bottom',
        subcategory: 'jeans',
        heightCm: 155,
      );
      expect(tall.verdict.level, FitVerdictLevel.fit);
      expect(short.verdict.level, FitVerdictLevel.tooLong);
      expect(short.verdict.label, '拖地');
    });

    test('录入尺寸优先于品类默认值', () {
      // 用户录入超短上衣 50cm @ 165cm → 0.303 → 偏短。
      final GarmentFit f = GarmentFit.compute(
        category: 'top',
        subcategory: 'tshirt',
        heightCm: 165,
        measurements: const ItemMeasurements(lengthCm: 50),
      );
      expect(f.lengthCm, 50);
      expect(f.verdict.level, FitVerdictLevel.tooShort);
      expect(f.verdict.advice, '偏短，可能露腰');
    });

    test('连衣裙按裙长判断', () {
      final GarmentFit f = GarmentFit.compute(
        category: 'top',
        subcategory: '连衣裙',
        heightCm: 165,
      );
      expect(f.type, FitGarmentType.dress);
      expect(f.lengthCm, 95); // 品类默认裙长。
      expect(f.verdict.level, FitVerdictLevel.fit);
    });
  });

  group('overallFitVerdict 整体结论', () {
    test('取最差一档：偏长 > 偏短 > 合适', () {
      final FitVerdict r = overallFitVerdict(<FitVerdict>[
        judgeTopLength(0.40), // 合适。
        judgePantLength(1.05), // 拖地（偏长档）。
        judgeTopLength(0.30), // 偏短。
      ])!;
      expect(r.level, FitVerdictLevel.tooLong);
    });

    test('无可判断单品返回 null', () {
      expect(overallFitVerdict(<FitVerdict>[]), isNull);
    });
  });

  group('ItemMeasurements 序列化与默认值', () {
    test('toMap 只写非空键；全空 toJson 为空串', () {
      const ItemMeasurements m = ItemMeasurements(lengthCm: 68, pantCm: 100);
      expect(m.toMap().keys, <String>['length', 'pant']);
      expect(const ItemMeasurements().toJson(), '');
    });

    test('JSON round-trip', () {
      const ItemMeasurements m = ItemMeasurements(
        lengthCm: 70,
        sleeveCm: 58.5,
        shoulderCm: 46,
        pantCm: 100,
        dressCm: 95,
      );
      final ItemMeasurements r = ItemMeasurements.fromJson(m.toJson());
      expect(r.lengthCm, 70);
      expect(r.sleeveCm, 58.5);
      expect(r.shoulderCm, 46);
      expect(r.pantCm, 100);
      expect(r.dressCm, 95);
    });

    test('损坏 JSON 安全回退全空', () {
      final ItemMeasurements r = ItemMeasurements.fromJson('not-json');
      expect(r.isEmpty, isTrue);
      expect(ItemMeasurements.fromJson(null).isEmpty, isTrue);
    });

    test('品类默认值：T 恤 / 牛仔裤 / 连衣裙', () {
      expect(
        defaultMeasurementsFor('top', 'tshirt').lengthCm,
        68,
      );
      expect(defaultMeasurementsFor('bottom', '牛仔裤').pantCm, 100);
      expect(defaultMeasurementsFor('top', '连衣裙').dressCm, 95);
    });

    test('effectiveLengthFor：录入优先，默认兜底', () {
      // 未录入 → 默认 68。
      expect(
        effectiveLengthFor(
          category: 'top',
          subcategory: 'tshirt',
        ),
        68,
      );
      // 录入 55 → 55。
      expect(
        effectiveLengthFor(
          category: 'top',
          subcategory: 'tshirt',
          measurements: const ItemMeasurements(lengthCm: 55),
        ),
        55,
      );
      // 鞋类不判断。
      expect(
        effectiveLengthFor(category: 'shoes', subcategory: 'sneakers'),
        isNull,
      );
    });

    test('LengthPreset 档位系数：短款 0.85 / 常规 1.0 / 长款 1.15 / 超长 1.3', () {
      expect(LengthPreset.short.factor, 0.85);
      expect(LengthPreset.regular.factor, 1.0);
      expect(LengthPreset.long.factor, 1.15);
      expect(LengthPreset.extraLong.factor, 1.30);
      expect(LengthPreset.short.label, '短款');
      expect(LengthPreset.extraLong.label, '超长款');
    });
  });

  test('clampPreviewHeight 限制在 150~190（与 BodyMetrics 一致）', () {
    expect(clampPreviewHeight(200), BodyMetrics.kMaxHeightCm);
    // 下限统一为 BodyMetrics.kMinHeightCm（150）——此前硬编码 140，与人体模型
    // 的合法区间不一致。
    expect(clampPreviewHeight(130), BodyMetrics.kMinHeightCm);
    expect(clampPreviewHeight(140), BodyMetrics.kMinHeightCm);
    expect(clampPreviewHeight(172.5), 172.5);
  });
}
