import 'dart:math';

/// 单条个性化训练样本（特征向量 + 标签）。
///
/// [features] 为固定长度 [PersonalizationModel.inputDim] 的特征向量；
/// [label] 为 0（拒绝）或 1（接受）。
class PersonalizationSample {
  final List<double> features;
  final double label;

  const PersonalizationSample({required this.features, required this.label});

  Map<String, dynamic> toJson() => <String, dynamic>{
        'f': features,
        'y': label,
      };

  factory PersonalizationSample.fromJson(Map<String, dynamic> json) {
    final List<dynamic> raw = (json['f'] as List<dynamic>?) ?? const <dynamic>[];
    return PersonalizationSample(
      features: raw.map((dynamic e) => (e as num).toDouble()).toList(),
      label: ((json['y'] as num?) ?? 0).toDouble(),
    );
  }
}

/// 端侧个性化**微型全连接网络**（纯 Dart 实现，<1KB 参数，满足 <1MB 约束）。
///
/// 结构：输入 [inputDim] → 隐层1 [hidden1]（ReLU）→ 隐层2 [hidden2]（ReLU）
/// → 输出 1（sigmoid 得分 0~1）。
///
/// **为什么不用 ONNX Runtime Training / TFLite on-device training**：
/// 当前离线构建环境无法引入这两个原生依赖（native-assets 构建钩子需联网编译，
/// 且依赖包在受限镜像不可达）。因此按「纯 Dart 推理 + 训练」实现等价能力：
/// 2-3 层全连接 + SGD（二进制交叉熵），训练在后台 isolate 执行，不阻塞 UI；
/// 模型以 JSON 序列化（扁平成 float 数组），接口与 ONNX/TFLite 训练对等，
/// 后续硬件 / 依赖条件满足时可无缝替换为原生训练后端。
///
/// 所有数据仅本地处理，不离开设备。
class PersonalizationModel {
  /// 输入特征维度（与特征提取器一致，见 PersonalizationFeatureExtractor）。
  static const int inputDim = 48;

  /// 隐层 1 神经元数。
  static const int hidden1 = 32;

  /// 隐层 2 神经元数。
  static const int hidden2 = 16;

  /// 输出层（1 个 sigmoid 得分）。
  static const int outputDim = 1;

  /// 扁平权重布局（顺序）：w1, b1, w2, b2, w3, b3。
  static const int _w1Len = inputDim * hidden1;
  static const int _b1Len = hidden1;
  static const int _w2Len = hidden1 * hidden2;
  static const int _b2Len = hidden2;
  static const int _w3Len = hidden2 * outputDim;
  static const int _b3Len = outputDim;

  /// 权重总数（约 2.1k 参数）。
  static const int weightCount =
      _w1Len + _b1Len + _w2Len + _b2Len + _w3Len + _b3Len;

  /// 扁平权重（[weightCount] 个 float）。
  final List<double> weights;

  const PersonalizationModel._(this.weights);

  /// 从扁平权重构造。
  factory PersonalizationModel.fromWeights(List<double> weights) {
    assert(weights.length == weightCount, '权重长度不匹配');
    return PersonalizationModel._(List<double>.from(weights));
  }

  /// 新建随机初始化模型（Xavier 近似：±1/sqrt(fan_in)）。
  factory PersonalizationModel.fresh({int seed = 42}) {
    final Random rnd = Random(seed);
    final List<double> w = List<double>.filled(weightCount, 0);
    final double scale1 = 1 / sqrt(inputDim);
    final double scale2 = 1 / sqrt(hidden1);
    final double scale3 = 1 / sqrt(hidden2);
    for (int i = 0; i < _w1Len; i++) {
      w[i] = (rnd.nextDouble() * 2 - 1) * scale1;
    }
    for (int i = 0; i < _b1Len; i++) {
      w[_w1Len + i] = 0.1;
    }
    for (int i = 0; i < _w2Len; i++) {
      w[_w1Len + _b1Len + i] = (rnd.nextDouble() * 2 - 1) * scale2;
    }
    for (int i = 0; i < _b2Len; i++) {
      w[_w1Len + _b1Len + _w2Len + i] = 0.1;
    }
    for (int i = 0; i < _w3Len; i++) {
      w[_w1Len + _b1Len + _w2Len + _b2Len + i] =
          (rnd.nextDouble() * 2 - 1) * scale3;
    }
    w[weightCount - 1] = 0.0;
    return PersonalizationModel._(w);
  }

  // ==================== 序列化 ====================

  Map<String, dynamic> toJson() => <String, dynamic>{
        'in': inputDim,
        'h1': hidden1,
        'h2': hidden2,
        'weights': weights,
      };

  /// 从 JSON 恢复；格式不匹配返回 null。
  static PersonalizationModel? fromJson(Map<String, dynamic> json) {
    final dynamic raw = json['weights'];
    if (raw is! List) return null;
    final List<double> w = raw
        .map((dynamic e) => (e as num).toDouble())
        .toList(growable: false);
    if (w.length != weightCount) return null;
    return PersonalizationModel.fromWeights(w);
  }

  /// 模型估计的 JSON 大小（字节，近似）。
  int get approxBytes => weightCount * 8 + 128;

  // ==================== 推理（forward） ====================

  /// 前向：输入特征 → 0~1 得分。
  double forward(List<double> x) {
    assert(x.length == inputDim, '特征维度不匹配');
    // L1: z1 = W1 x + b1, a1 = relu
    final List<double> a1 = List<double>.filled(hidden1, 0);
    for (int j = 0; j < hidden1; j++) {
      double z = weights[_w1Len + j];
      for (int i = 0; i < inputDim; i++) {
        z += weights[j * inputDim + i] * x[i];
      }
      a1[j] = z > 0 ? z : 0;
    }
    // L2: z2 = W2 a1 + b2, a2 = relu
    final List<double> a2 = List<double>.filled(hidden2, 0);
    for (int j = 0; j < hidden2; j++) {
      double z = weights[_w1Len + _b1Len + _w2Len + j];
      for (int i = 0; i < hidden1; i++) {
        z += weights[_w1Len + _b1Len + j * hidden1 + i] * a1[i];
      }
      a2[j] = z > 0 ? z : 0;
    }
    // L3: z3 = W3 a2 + b3, p = sigmoid
    double z3 = weights[weightCount - 1];
    for (int i = 0; i < hidden2; i++) {
      z3 += weights[_w1Len + _b1Len + _w2Len + _b2Len + i] * a2[i];
    }
    return 1 / (1 + exp(-z3));
  }

  // ==================== 训练（纯函数，isolate 内执行） ====================

  /// 训练一批样本（SGD + 二元交叉熵），返回新权重（不修改自身）。
  ///
  /// [startWeights] 为训练前权重（[PersonalizationModel.weights]）；
  /// [samples] 为样本集；[epochs] 为轮数；[lr] 为学习率。
  /// 纯函数、无 IO、可跨 isolate 发送 —— 训练全程在后台 isolate 执行。
  static List<double> trainWeights({
    required List<double> startWeights,
    required List<PersonalizationSample> samples,
    int epochs = 40,
    double lr = 0.05,
    void Function(double)? onProgress,
  }) {
    if (samples.isEmpty) return List<double>.from(startWeights);
    List<double> w = List<double>.from(startWeights);

    for (int e = 0; e < epochs; e++) {
      // 全批梯度累计（稳定收敛）。
      final List<double> grad = List<double>.filled(weightCount, 0);
      for (final PersonalizationSample s in samples) {
        final List<double> g = _gradient(w, s.features, s.label);
        for (int i = 0; i < weightCount; i++) {
          grad[i] += g[i];
        }
      }
      for (int i = 0; i < weightCount; i++) {
        w[i] -= lr * grad[i] / samples.length;
      }
      onProgress?.call((e + 1) / epochs);
    }
    return w;
  }

  /// 单个样本的梯度（扁平，与权重布局一致）。
  static List<double> _gradient(
    List<double> w,
    List<double> x,
    double y,
  ) {
    // ---- forward（保留中间值） ----
    final List<double> a1 = List<double>.filled(hidden1, 0);
    final List<double> z1 = List<double>.filled(hidden1, 0);
    for (int j = 0; j < hidden1; j++) {
      double z = w[_w1Len + j];
      for (int i = 0; i < inputDim; i++) {
        z += w[j * inputDim + i] * x[i];
      }
      z1[j] = z;
      a1[j] = z > 0 ? z : 0;
    }
    final List<double> a2 = List<double>.filled(hidden2, 0);
    final List<double> z2 = List<double>.filled(hidden2, 0);
    for (int j = 0; j < hidden2; j++) {
      double z = w[_w1Len + _b1Len + _w2Len + j];
      for (int i = 0; i < hidden1; i++) {
        z += w[_w1Len + _b1Len + j * hidden1 + i] * a1[i];
      }
      z2[j] = z;
      a2[j] = z > 0 ? z : 0;
    }
    double z3 = w[weightCount - 1];
    for (int i = 0; i < hidden2; i++) {
      z3 += w[_w1Len + _b1Len + _w2Len + _b2Len + i] * a2[i];
    }
    final double p = 1 / (1 + exp(-z3));

    // ---- backward ----
    final List<double> grad = List<double>.filled(weightCount, 0);
    final double dz3 = p - y; // BCE 梯度

    // w3, b3
    for (int i = 0; i < hidden2; i++) {
      grad[_w1Len + _b1Len + _w2Len + _b2Len + i] = dz3 * a2[i];
    }
    grad[weightCount - 1] = dz3;

    // dz2 = W3^T dz3 * relu'(z2)
    final List<double> dz2 = List<double>.filled(hidden2, 0);
    for (int j = 0; j < hidden2; j++) {
      final double d =
          w[_w1Len + _b1Len + _w2Len + _b2Len + j] * dz3 * (z2[j] > 0 ? 1 : 0);
      dz2[j] = d;
    }
    // w2, b2
    for (int j = 0; j < hidden2; j++) {
      grad[_w1Len + _b1Len + _w2Len + j] = dz2[j]; // b2
      for (int i = 0; i < hidden1; i++) {
        grad[_w1Len + _b1Len + j * hidden1 + i] = dz2[j] * a1[i];
      }
    }

    // dz1 = W2^T dz2 * relu'(z1)
    final List<double> dz1 = List<double>.filled(hidden1, 0);
    for (int i = 0; i < hidden1; i++) {
      double d = 0;
      for (int j = 0; j < hidden2; j++) {
        d += w[_w1Len + _b1Len + j * hidden1 + i] * dz2[j];
      }
      dz1[i] = d * (z1[i] > 0 ? 1 : 0);
    }
    // w1, b1
    for (int j = 0; j < hidden1; j++) {
      grad[_w1Len + j] = dz1[j]; // b1
      for (int i = 0; i < inputDim; i++) {
        grad[j * inputDim + i] = dz1[j] * x[i];
      }
    }
    return grad;
  }
}
