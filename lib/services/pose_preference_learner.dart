import 'package:shared_preferences/shared_preferences.dart';

import '../models/pose_template.dart';

/// POSE 偏好存储抽象。
///
/// 抽出接口的目的：让 [PosePreferenceLearner] 可被**纯内存实现**驱动测试，
/// 生产环境用 [SharedPreferencesPosePreferenceStore]（**仅本地**，零网络）。
abstract class PosePreferenceStore {
  /// 读数值（键不存在返回 [fallback]）。
  Future<double> read(String key, double fallback);

  /// 写数值。
  Future<void> write(String key, double value);

  /// 清空本模块写入的全部键。
  Future<void> clear();
}

/// 生产实现：`SharedPreferences`（本地轻量键值，无网络、非敏感数据）。
class SharedPreferencesPosePreferenceStore implements PosePreferenceStore {
  /// 本模块写入的键前缀（[clear] 只清自己的键，不动其他设置）。
  static const String keyPrefix = 'pose_pref_';

  /// 全部键名（供 [clear] 遍历；POSE 集合是固定的常量表）。
  static List<String> get _keys => <String>[
        for (final PoseTemplate p in kPoseTemplates) ...<String>[
          '${keyPrefix}dwell_${p.id}',
          '${keyPrefix}switches_${p.id}',
        ],
      ];

  @override
  Future<double> read(String key, double fallback) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(key) ?? fallback;
  }

  @override
  Future<void> write(String key, double value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(key, value);
  }

  @override
  Future<void> clear() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    for (final String k in _keys) {
      await prefs.remove(k);
    }
  }
}

/// 内存实现（测试 / 单元验证用）。
class InMemoryPosePreferenceStore implements PosePreferenceStore {
  /// 键值表（测试可直接检查）。
  final Map<String, double> values = <String, double>{};

  @override
  Future<double> read(String key, double fallback) async =>
      values[key] ?? fallback;

  @override
  Future<void> write(String key, double value) async {
    values[key] = value;
  }

  @override
  Future<void> clear() async => values.clear();
}

/// POSE 偏好学习（**全部本地**，不上传、不联网）。
///
/// 学习信号：
/// 1. **停留时长**：用户实际看了多久（越长越说明不排斥）；
/// 2. **主动切换**：用户主动切到的 POSE（是明确的偏好表达）。
///
/// 输出 `poseId → 0~1` 的权重，交给 [PoseScorer] 的 `preference` 项（权重 0.20）。
///
/// 计算方式：分别把「累计停留时长」与「主动切换次数」按各自最大值归一化，
/// 再按 0.7 / 0.3 加权 —— 停留是隐式弱信号，主动切换是显式强信号，
/// 但停留样本量远大得多，故给停留更高基础权重。
class PosePreferenceLearner {
  PosePreferenceLearner({PosePreferenceStore? store})
      : _store = store ?? SharedPreferencesPosePreferenceStore();

  final PosePreferenceStore _store;

  /// 停留时长权重（隐式信号）。
  static const double kDwellWeight = 0.7;

  /// 主动切换权重（显式信号）。
  static const double kSwitchWeight = 0.3;

  /// 单次停留记账上限：超过视为「用户切后台 / 锁屏」，不计入（防污染偏好）。
  static const Duration kMaxCountedDwell = Duration(minutes: 5);

  /// 未积累任何数据时的中性权重。
  static const double kNeutralWeight = 0.5;

  String _dwellKey(String poseId) => '${SharedPreferencesPosePreferenceStore.keyPrefix}dwell_$poseId';
  String _switchKey(String poseId) =>
      '${SharedPreferencesPosePreferenceStore.keyPrefix}switches_$poseId';

  /// 记录在某 POSE 上的停留时长（累加毫秒）。
  ///
  /// 负数或超过 [kMaxCountedDwell] 的时长会被截断（防异常值污染）。
  Future<void> recordDwell(String poseId, Duration dwell) async {
    if (poseId.isEmpty) return;
    int ms = dwell.inMilliseconds;
    if (ms <= 0) return;
    if (ms > kMaxCountedDwell.inMilliseconds) {
      ms = kMaxCountedDwell.inMilliseconds;
    }
    final String key = _dwellKey(poseId);
    final double current = await _store.read(key, 0);
    await _store.write(key, current + ms);
  }

  /// 记录一次**用户主动**切换到该 POSE（自动轮播不计入）。
  Future<void> recordManualSwitch(String poseId) async {
    if (poseId.isEmpty) return;
    final String key = _switchKey(poseId);
    final double current = await _store.read(key, 0);
    await _store.write(key, current + 1);
  }

  /// 累计停留时长（测试与调试用）。
  Future<Duration> totalDwell(String poseId) async {
    final double ms = await _store.read(_dwellKey(poseId), 0);
    return Duration(milliseconds: ms.round());
  }

  /// 主动切换次数（测试与调试用）。
  Future<int> manualSwitchCount(String poseId) async {
    final double n = await _store.read(_switchKey(poseId), 0);
    return n.round();
  }

  /// 计算全部 POSE 的偏好权重（`poseId → 0~1`）。
  ///
  /// 无任何数据时全部返回 [kNeutralWeight]，使评分回到「不偏不倚」。
  Future<Map<String, double>> weights() async {
    final Map<String, double> dwell = <String, double>{};
    final Map<String, double> switches = <String, double>{};
    double maxDwell = 0, maxSwitch = 0;

    for (final PoseTemplate p in kPoseTemplates) {
      final double d = await _store.read(_dwellKey(p.id), 0);
      final double s = await _store.read(_switchKey(p.id), 0);
      dwell[p.id] = d;
      switches[p.id] = s;
      if (d > maxDwell) maxDwell = d;
      if (s > maxSwitch) maxSwitch = s;
    }

    final Map<String, double> out = <String, double>{};
    for (final PoseTemplate p in kPoseTemplates) {
      final double dwellShare = maxDwell <= 0 ? 0 : dwell[p.id]! / maxDwell;
      final double switchShare = maxSwitch <= 0 ? 0 : switches[p.id]! / maxSwitch;
      if (maxDwell <= 0 && maxSwitch <= 0) {
        out[p.id] = kNeutralWeight;
        continue;
      }
      out[p.id] = (kDwellWeight * dwellShare + kSwitchWeight * switchShare)
          .clamp(0.0, 1.0);
    }
    return out;
  }

  /// 清空全部学习数据（设置页「重置偏好」用）。
  Future<void> reset() => _store.clear();
}
