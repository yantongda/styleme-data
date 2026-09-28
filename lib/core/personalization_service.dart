import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/outfit.dart';
import '../models/wardrobe_item.dart';
import '../services/battery_info.dart';
import 'constants.dart';
import 'personalization_model.dart';
import 'personalization_profile.dart';

/// 端侧个性化微调服务（单例，ChangeNotifier）。
///
/// 职责：
/// 1. **反馈收集**：接受 / 拒绝 / 替换 → 提取 48 维特征 + 标签，存沙盒 JSON；
/// 2. **端侧训练**：≥20 条样本且「后台 + 充电 + 电量>50%（Wi-Fi 未知放行）」
///    时，在后台 isolate 训练微型 MLP（[PersonalizationModel]，<1KB 参数），
///    模型 JSON 序列化存沙盒；
/// 3. **重排序**：推荐引擎产出候选后按模型打分重排（模型未就绪则跳过）；
/// 4. **状态**：样本数 / 最后训练时间 / 训练中 / 条件摘要，驱动设置页。
///
/// **隐私**：特征向量仅含单品枚举编码与场合上下文（无可识别个人信息），
/// 样本与模型只存沙盒，训练全本地，数据不离开设备。
class PersonalizationService extends ChangeNotifier {
  PersonalizationService._();

  static final PersonalizationService instance = PersonalizationService._();

  /// 沙盒根目录覆盖（单元测试注入临时目录）；null 时使用 [getApplicationDocumentsDirectory]。
  static Future<Directory> Function()? baseDirOverride;

  /// 触发自动训练所需的最少样本数。
  static const int kMinSamplesForTrain = 20;

  /// 样本存储上限（超出丢弃最旧）。
  static const int kMaxSamples = 500;

  /// 训练轮数与学习率（配合 [PersonalizationModel.trainWeights]）。
  static const int kTrainEpochs = 40;
  static const double kTrainLearningRate = 0.05;

  // ---------------- 状态 ----------------

  List<PersonalizationSample> _samples = <PersonalizationSample>[];
  PersonalizationModel? _model;
  PersonalizationProfile _profile = PersonalizationProfile.empty();
  DateTime? _lastTrainedAt;
  bool _training = false;
  bool _initialized = false;
  bool _lastAutoTrainGatePassed = false;

  /// 训练进度（0→1）与预计剩余秒数（ETA），供设置页展示。
  double _trainingProgress = 0;
  int? _trainingEtaSec;

  int get sampleCount => _samples.length;

  /// 全部样本（只读视图；供 LoRA 训练数据导出等消费方使用）。
  List<PersonalizationSample> get samples => List<PersonalizationSample>.unmodifiable(_samples);
  DateTime? get lastTrainedAt => _lastTrainedAt;
  bool get isTraining => _training;
  bool get isModelReady => _model != null;

  /// 用户画像（增量归纳的偏好摘要，见 [PersonalizationProfile]）。
  PersonalizationProfile get profile => _profile;

  /// 画像是否已有偏好（有任一有效反馈）。
  bool get isProfileReady => !_profile.isEmpty;
  bool get isInitialized => _initialized;
  bool get lastAutoTrainGatePassed => _lastAutoTrainGatePassed;

  /// 训练进度（0→1）；非训练中为 0。
  double get trainingProgress => _trainingProgress;

  /// 预计剩余训练时间（秒）；非训练中为 null。
  int? get trainingEtaSec => _trainingEtaSec;

  // ---------------- 初始化 ----------------

  /// 幂等初始化：加载沙盒样本与模型；注册生命周期观察者（后台触发自动训练）。
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _load();
    WidgetsBinding.instance.addObserver(_lifecycle);
  }

  Future<Directory> _dir() async {
    final Directory base = baseDirOverride != null
        ? await baseDirOverride!()
        : await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, 'personalization'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _load() async {
    try {
      final Directory dir = await _dir();
      final File sampleFile = File(p.join(dir.path, 'samples.json'));
      if (await sampleFile.exists()) {
        final dynamic raw = jsonDecode(await sampleFile.readAsString());
        if (raw is List) {
          _samples = raw
              .whereType<Map<String, dynamic>>()
              .map(PersonalizationSample.fromJson)
              .toList();
          if (_samples.length > kMaxSamples) {
            _samples = _samples.sublist(_samples.length - kMaxSamples);
          }
        }
      }
      final File modelFile = File(p.join(dir.path, 'model.json'));
      if (await modelFile.exists()) {
        final dynamic m = jsonDecode(await modelFile.readAsString());
        if (m is Map<String, dynamic>) {
          _model = PersonalizationModel.fromJson(m);
          _lastTrainedAt = DateTime.now(); // 展示性时间（模型存在即视为已训练）
        }
      }
      // 用户画像（增量归纳的偏好摘要，记忆文档）。
      final File profileFile = File(p.join(dir.path, 'profile.json'));
      if (await profileFile.exists()) {
        final dynamic pf = jsonDecode(await profileFile.readAsString());
        if (pf is Map<String, dynamic>) {
          _profile = PersonalizationProfile.fromJson(pf);
        }
      }
    } catch (_) {
      // 加载失败保持空状态（可自愈）。
    }
  }

  Future<void> _saveSamples() async {
    final Directory dir = await _dir();
    final File f = File(p.join(dir.path, 'samples.json'));
    await f.writeAsString(
      jsonEncode(_samples.map((PersonalizationSample s) => s.toJson()).toList()),
    );
  }

  // ---------------- 反馈收集 ----------------

  /// 记录「接受」：整组单品视为正向（label=1）。
  Future<void> recordAccept(List<WardrobeItem> items, String occasion) async {
    await _record(items, 1.0, occasion);
  }

  /// 记录「拒绝」：整组单品视为负向（label=0）。
  Future<void> recordReject(List<WardrobeItem> items, String occasion) async {
    await _record(items, 0.0, occasion);
  }

  /// 记录「替换」：被换掉的 [oldItem] 为负向，替换件 [newItem] 为正向。
  Future<void> recordReplace(
    WardrobeItem oldItem,
    WardrobeItem newItem,
    String occasion,
  ) async {
    await _record(<WardrobeItem>[oldItem], 0.0, occasion);
    await _record(<WardrobeItem>[newItem], 1.0, occasion);
  }

  Future<void> _record(
    List<WardrobeItem> items,
    double label,
    String occasion,
  ) async {
    for (final WardrobeItem it in items) {
      _samples.add(PersonalizationSample(
        features: extractItemFeatures(it, occasion),
        label: label,
      ));
      // 增量更新用户画像（O(1)，不重训）—— 服装越多也无需全量学习。
      _profile = _profile.update(it, occasion, label);
    }
    if (_samples.length > kMaxSamples) {
      _samples = _samples.sublist(_samples.length - kMaxSamples);
    }
    await _saveSamples();
    await _saveProfile();
    notifyListeners();
  }

  /// 画像落盘（记忆文档：profile.json，可读、可归纳）。
  Future<void> _saveProfile() async {
    try {
      final Directory dir = await _dir();
      final File f = File(p.join(dir.path, 'profile.json'));
      await f.writeAsString(jsonEncode(_profile.toJson()));
    } catch (_) {
      // 写盘失败不影响内存态。
    }
  }

  // ---------------- 训练 ----------------

  /// 立即训练（手动触发，**独立 isolate 执行，不阻塞 UI**）。
  ///
  /// 训练期间通过内部消息回报进度（[trainingProgress]）与预计剩余时间
  /// （[trainingEtaSec]），供设置页展示进度条与 ETA；无样本返回 false；
  /// 成功返回 true 并刷新状态。
  Future<bool> trainNow() async {
    if (_samples.length < 2 || _training) return false;
    _training = true;
    _trainingProgress = 0;
    _trainingEtaSec = null;
    notifyListeners();
    final Stopwatch sw = Stopwatch()..start();
    try {
      final List<double> start =
          _model?.weights ?? PersonalizationModel.fresh().weights;
      final List<PersonalizationSample> samples =
          List<PersonalizationSample>.from(_samples);

      // 在独立 isolate 训练，逐 epoch 回报进度（double 0→1），结束后回传权重。
      final ReceivePort port = ReceivePort();
      await Isolate.spawn(
        _trainIsolateEntry,
        _TrainRequest(
          startWeights: start,
          samples: samples,
          epochs: kTrainEpochs,
          lr: kTrainLearningRate,
          sendPort: port.sendPort,
        ),
      );
      List<double>? newWeights;
      await for (final dynamic msg in port) {
        if (msg is double) {
          _trainingProgress = msg.clamp(0.0, 1.0);
          // ETA：按已完成 epoch 的平均耗时外推剩余。
          final int done =
              (msg * kTrainEpochs).round().clamp(1, kTrainEpochs);
          final double perEpochMs = sw.elapsedMilliseconds / done;
          _trainingEtaSec =
              ((kTrainEpochs - done) * perEpochMs / 1000).ceil();
          notifyListeners();
        } else if (msg is List<double>) {
          newWeights = msg;
          break;
        }
      }
      if (newWeights == null) return false;

      _trainingProgress = 1;
      _trainingEtaSec = 0;
      _model = PersonalizationModel.fromWeights(newWeights);
      _lastTrainedAt = DateTime.now();
      // 模型落盘（沙盒，本地）。
      final Directory dir = await _dir();
      final File f = File(p.join(dir.path, 'model.json'));
      await f.writeAsString(jsonEncode(_model!.toJson()));
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    } finally {
      _training = false;
      _trainingProgress = 0;
      _trainingEtaSec = null;
      notifyListeners();
    }
  }

  /// 自动训练入口（生命周期空闲/后台时调用）：条件满足即训练。
  ///
  /// 条件（已放宽）：样本 ≥ [kMinSamplesForTrain] 且电量 >30%（电池未知放行）；
  /// 不再要求充电 / Wi-Fi / 严格后台（[autoTrainConditionsMet]）。
  Future<bool> maybeAutoTrain() async {
    final bool met = await autoTrainConditionsMet(background: true);
    _lastAutoTrainGatePassed = met;
    if (!met) {
      notifyListeners();
      return false;
    }
    return trainNow();
  }

  /// 自动训练条件判定（供 [maybeAutoTrain] 与设置页展示）。
  ///
  /// 策略（已放宽，P2-11 + 2026-09-29 充电时机）：
  /// - 样本 ≥ [kMinSamplesForTrain]；
  /// - 电量：充电中只需 >10%，未充电需 >30%（充电时更宽松，尽量趁充电训练）；
  /// - 电池信息未知放行（离线环境无检测亦放行）；
  /// - 不再要求 Wi-Fi；后台或空闲均可触发。
  Future<bool> autoTrainConditionsMet({bool background = false}) async {
    if (_samples.length < kMinSamplesForTrain) return false;
    final BatteryStatus? battery = await BatteryInfo.instance.read();
    if (battery != null && battery.capacity != null) {
      final int threshold = battery.charging == true ? 10 : 30;
      if (battery.capacity! <= threshold) return false;
    }
    return true;
  }

  // ---------------- 重排序 ----------------

  /// 用个性化画像对推荐结果重排（画像未归纳 / 无模型时原样返回）。
  ///
  /// 打分优先级：**用户画像**（增量归纳，O(1)，无需训练）优先；画像为空时
  /// 回退 MLP（历史训练产物）；两者皆无则原样返回。打分 = 每套内单品得分
  /// 均值，降序排列；同分保持原顺序（稳定排序）。
  List<Outfit> rerank(List<Outfit> outfits, String occasion) {
    if (outfits.length < 2) return outfits;
    final PersonalizationProfile profile = _profile;
    final PersonalizationModel? model = _model;
    if (profile.isEmpty && model == null) return outfits;

    double scoreOf(Outfit o) {
      final List<double> scores = <double>[];
      for (final OutfitItem e in o.validItems) {
        if (e.item == null) continue;
        if (!profile.isEmpty) {
          scores.add(profile.scoreOf(e.item!, occasion));
        } else {
          scores.add(model!.forward(extractItemFeatures(e.item!, occasion)));
        }
      }
      return scores.isEmpty
          ? 0
          : scores.reduce((double a, double b) => a + b) / scores.length;
    }

    final List<Outfit> sorted = List<Outfit>.from(outfits)
      ..sort((Outfit a, Outfit b) => scoreOf(b).compareTo(scoreOf(a)));
    return sorted;
  }

  // ---------------- 重置 ----------------

  /// 重置：清空样本、模型与画像（沙盒文件一并删除）。
  Future<void> reset() async {
    _samples = <PersonalizationSample>[];
    _model = null;
    _profile = PersonalizationProfile.empty();
    _lastTrainedAt = null;
    try {
      final Directory dir = await _dir();
      for (final String name in <String>[
        'samples.json',
        'model.json',
        'profile.json',
      ]) {
        final File f = File(p.join(dir.path, name));
        if (await f.exists()) await f.delete();
      }
    } catch (_) {
      // 清理失败不影响内存态。
    }
    notifyListeners();
  }

  // ---------------- 生命周期（后台自动训练） ----------------

  final WidgetsBindingObserver _lifecycle = _PersonalizationLifecycle();

  // 全局单例：生命周期与进程一致，不被 Riverpod ChangeNotifierProvider
  // 在 ProviderScope 卸载时销毁（否则报「used after being disposed」）。
  @override
  // ignore: must_call_super
  void dispose() {}
}

/// 训练 isolate 的请求载荷（需可跨 isolate 发送：各字段均为可克隆类型）。
class _TrainRequest {
  const _TrainRequest({
    required this.startWeights,
    required this.samples,
    required this.epochs,
    required this.lr,
    required this.sendPort,
  });
  final List<double> startWeights;
  final List<PersonalizationSample> samples;
  final int epochs;
  final double lr;
  final SendPort sendPort;
}

/// 训练 isolate 入口：在独立 isolate 内执行 [PersonalizationModel.trainWeights]，
/// 逐 epoch 经 [SendPort] 回报进度（double），结束后回传新权重（List<double>）。
void _trainIsolateEntry(_TrainRequest req) {
  final List<double> weights = PersonalizationModel.trainWeights(
    startWeights: req.startWeights,
    samples: req.samples,
    epochs: req.epochs,
    lr: req.lr,
    onProgress: (double p) => req.sendPort.send(p),
  );
  req.sendPort.send(weights);
}

/// 生命周期观察者：自动训练的触发时机。
///
/// - **退后台**（paused / hidden / inactive）：停掉前台充电轮询，并触发一次
///   自动训练（样本不够 / 电量不足时内部快速返回，无副作用）；
/// - **回到前台 + 充电中**：立即检查一次，随后每 5 分钟轮询充电状态，充电中
///   且条件满足即训练 —— 覆盖「边充边用」场景（2026-09-29 需求：闲置/待机/
///   充电时自动后台训练）。
class _PersonalizationLifecycle with WidgetsBindingObserver {
  Timer? _chargeCheckTimer;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      // 后台：停止前台充电轮询，触发一次自动训练。
      _chargeCheckTimer?.cancel();
      _chargeCheckTimer = null;
      PersonalizationService.instance.maybeAutoTrain();
    } else if (state == AppLifecycleState.resumed) {
      // 回到前台：立即查一次充电，并启动周期轮询。
      _maybeTrainIfCharging();
      _chargeCheckTimer ??= Timer.periodic(
        const Duration(minutes: 5),
        (_) => _maybeTrainIfCharging(),
      );
    }
  }

  /// 充电中才触发训练（不打扰非充电的正常使用）。
  Future<void> _maybeTrainIfCharging() async {
    final BatteryStatus? battery = await BatteryInfo.instance.read();
    if (battery?.charging == true) {
      PersonalizationService.instance.maybeAutoTrain();
    }
  }
}

/// 供设置页展示的自动训练条件摘要。
Future<Map<String, String>> personalizationConditionSummary() async {
  final PersonalizationService s = PersonalizationService.instance;
  final BatteryStatus? battery = await BatteryInfo.instance.read();
  return <String, String>{
    '样本数': '${s.sampleCount} / ${PersonalizationService.kMinSamplesForTrain}',
    '自动触发': '后台 / 充电中',
    '充电中': battery == null
        ? '未知（未检测）'
        : (battery.charging == true ? '是' : '否'),
    '电量': battery?.capacity == null
        ? '未知（未检测）'
        : '${battery!.capacity}%',
    'Wi-Fi': '未知（接口预留）',
    '模型': s.isModelReady ? '已就绪' : '未训练',
    '上次训练': s.lastTrainedAt == null ? '—' : _fmtTime(s.lastTrainedAt!),
  };
}

String _fmtTime(DateTime t) {
  final String mm = t.month.toString().padLeft(2, '0');
  final String dd = t.day.toString().padLeft(2, '0');
  final String hh = t.hour.toString().padLeft(2, '0');
  final String mi = t.minute.toString().padLeft(2, '0');
  return '$mm-$dd $hh:$mi';
}

// ==================== 特征提取（48 维） ====================

/// 单品 → 48 维特征向量（供 MLP 输入）。
///
/// 布局（与 [PersonalizationModel.inputDim] 一致）：
/// - 0..4    品类 one-hot（kCategoryOrder 顺序）
/// - 5..24   颜色 one-hot（kColorMap keys 顺序）
/// - 25..29  季节 one-hot（spring/summer/autumn/winter/all）
/// - 30..33  版型 one-hot（slim/regular/loose/其他）
/// - 34..37  图案 one-hot（纯色/条纹/格纹/其他）
/// - 38..43  材质 hash 桶（6 桶）
/// - 44..46  场合匹配（运动/正式/通勤 与品类是否契合）
/// - 47      wearCount 归一（0~1）
List<double> extractItemFeatures(WardrobeItem item, String occasion) {
  final List<double> f = List<double>.filled(PersonalizationModel.inputDim, 0);

  // 品类 one-hot。
  final int catIdx = kCategoryOrder.indexOf(item.category);
  if (catIdx >= 0) f[catIdx] = 1;

  // 颜色 one-hot（按 kColorMap keys 顺序；未命中 → 全 0）。
  final int colorIdx = kColorMap.keys.toList().indexOf(item.color);
  if (colorIdx >= 0) f[5 + colorIdx] = 1;

  // 季节 one-hot。
  final List<String> seasons = <String>['spring', 'summer', 'autumn', 'winter', 'all'];
  final int seasonIdx = seasons.indexOf(item.season.isEmpty ? 'all' : item.season);
  if (seasonIdx >= 0) f[25 + seasonIdx] = 1;

  // 版型 one-hot（slim/regular/loose/其他）。
  const List<String> fits = <String>['slim', 'regular', 'loose'];
  final int fitIdx = fits.indexOf(item.fit);
  if (fitIdx >= 0) {
    f[30 + fitIdx] = 1;
  } else if (item.fit.isNotEmpty) {
    f[33] = 1;
  }

  // 图案 one-hot（solid/stripe/check/其他）。
  const List<String> patterns = <String>['solid', 'stripe', 'check'];
  final int patternIdx = patterns.indexOf(item.pattern);
  if (patternIdx >= 0) {
    f[34 + patternIdx] = 1;
  } else if (item.pattern.isNotEmpty) {
    f[37] = 1;
  }

  // 材质 hash 桶（6 桶，稳定映射）。
  if (item.material.isNotEmpty) {
    f[38 + item.material.hashCode.abs() % 6] = 1;
  }

  // 场合匹配：运动排除高跟鞋/皮鞋；正式/通勤排除拖鞋/短裤（与规则引擎一致）。
  final String cat = item.category;
  final String sub = item.subcategory;
  if (occasion.contains('运动')) {
    if (sub != 'highheel' && sub != 'leather') f[44] = 1;
  } else if (occasion.contains('正式') || occasion.contains('约会') || occasion.contains('聚会')) {
    if (sub != 'slippers' && sub != 'shorts') f[45] = 1;
  } else if (occasion.contains('通勤') || occasion.contains('上班')) {
    if (sub != 'slippers' && sub != 'sandals' && sub != 'shorts') f[46] = 1;
  } else if (cat.isNotEmpty) {
    // 日常：不限制，给基础分。
    f[46] = 0.5;
  }

  // wearCount 归一（0~1，封顶 50 次）。
  f[47] = (item.wearCount / 50).clamp(0.0, 1.0);

  return f;
}

/// Riverpod Provider：暴露个性化服务（设置页监听）。
final ChangeNotifierProvider<PersonalizationService> personalizationProvider =
    ChangeNotifierProvider<PersonalizationService>(
  (Ref ref) => PersonalizationService.instance,
);
