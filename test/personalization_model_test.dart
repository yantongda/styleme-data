import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/personalization_model.dart';

void main() {
  test('模型参数规模远小于 1MB（约束验收）', () {
    expect(PersonalizationModel.weightCount, lessThan(20000));
    const double approxBytes = PersonalizationModel.weightCount * 8.0;
    expect(approxBytes, lessThan(1 * 1024 * 1024));
    // 网络结构：2 个隐层 + 1 输出层 = 3 层全连接。
    expect(PersonalizationModel.hidden1, greaterThan(0));
    expect(PersonalizationModel.hidden2, greaterThan(0));
  });

  test('前向输出在 0~1（sigmoid 得分）', () {
    final PersonalizationModel m = PersonalizationModel.fresh(seed: 7);
    final List<double> x = List<double>.filled(PersonalizationModel.inputDim, 0);
    for (int i = 0; i < x.length; i++) {
      x[i] = (i % 3) / 2.0;
    }
    for (int i = 0; i < 20; i++) {
      final double s = m.forward(x);
      expect(s, inInclusiveRange(0.0, 1.0));
      x[i % x.length] = 1.0;
    }
  });

  test('JSON 序列化往返：权重一致', () {
    final PersonalizationModel m = PersonalizationModel.fresh(seed: 11);
    final Map<String, dynamic> json = m.toJson();
    final PersonalizationModel? restored = PersonalizationModel.fromJson(json);
    expect(restored, isNotNull);
    for (int i = 0; i < PersonalizationModel.weightCount; i++) {
      expect(restored!.weights[i], closeTo(m.weights[i], 1e-9));
    }
    expect(restored!.approxBytes, lessThan(1 * 1024 * 1024));
  });

  test('fromJson 非法格式返回 null', () {
    expect(PersonalizationModel.fromJson(<String, dynamic>{'x': 1}), isNull);
    expect(
      PersonalizationModel.fromJson(<String, dynamic>{
        'weights': <double>[1.0, 2.0],
      }),
      isNull,
    );
  });

  test('训练收敛：正样本得分升高、负样本得分降低（loss 下降）', () {
    // 构造可学习特征：第 0 维 = 1 的样本标 1，第 0 维 = 0 的样本标 0。
    final List<PersonalizationSample> samples = <PersonalizationSample>[];
    final Random rnd = Random(3);
    for (int i = 0; i < 40; i++) {
      final double f0 = rnd.nextBool() ? 1.0 : 0.0;
      final List<double> feats =
          List<double>.filled(PersonalizationModel.inputDim, 0);
      feats[0] = f0;
      // 轻微噪声。
      feats[1] = rnd.nextDouble() * 0.2;
      samples.add(PersonalizationSample(features: feats, label: f0));
    }

    final PersonalizationModel before = PersonalizationModel.fresh(seed: 1);
    final List<double> trained = PersonalizationModel.trainWeights(
      startWeights: before.weights,
      samples: samples,
      epochs: 60,
      lr: 0.1,
    );
    final PersonalizationModel after =
        PersonalizationModel.fromWeights(trained);

    // 构造干净测试样本。
    final List<double> pos = List<double>.filled(PersonalizationModel.inputDim, 0)
      ..[0] = 1.0;
    final List<double> neg = List<double>.filled(PersonalizationModel.inputDim, 0);

    final double beforePos = before.forward(pos);
    final double afterPos = after.forward(pos);
    final double beforeNeg = before.forward(neg);
    final double afterNeg = after.forward(neg);

    // 训练后：正样本得分显著上升、负样本得分下降（或至少正 > 负）。
    expect(afterPos, greaterThan(beforePos),
        reason: '正样本得分应上升（$beforePos -> $afterPos）');
    expect(afterNeg, lessThan(beforeNeg),
        reason: '负样本得分应下降（$beforeNeg -> $afterNeg）');
    expect(afterPos, greaterThan(afterNeg),
        reason: '训练后正样本应高于负样本');
  });
}
