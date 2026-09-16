import 'dart:math' as math;

import '../models/pose_template.dart';

/// 每个 POSE 的停留时长（产品规格：5 秒）。
const Duration kPoseDwellDuration = Duration(seconds: 5);

/// 用户交互结束后多久恢复自动切换（产品规格：3 秒）。
const Duration kPoseResumeGrace = Duration(seconds: 3);

/// 切换过渡时长（UI 交叉淡入淡出，产品规格：0.5 秒）。
const Duration kPoseCrossfadeDuration = Duration(milliseconds: 500);

/// 自动切换状态快照（UI 只读，避免直接摸内部可变状态）。
class PoseSwitchState {
  /// 当前 POSE id。
  final String currentId;

  /// 当前 POSE 展示名。
  final String currentName;

  /// 是否处于自动轮播（未停止且未暂停）。
  final bool autoPlaying;

  /// 是否因用户交互而暂停（含交互后 3 秒宽限期）。
  final bool paused;

  /// 是否被用户明确停止（语音「别动了」）。
  final bool stopped;

  /// 当前 POSE 已展示时长。
  final Duration elapsedOnCurrent;

  const PoseSwitchState({
    required this.currentId,
    required this.currentName,
    required this.autoPlaying,
    required this.paused,
    required this.stopped,
    required this.elapsedOnCurrent,
  });

  @override
  String toString() => 'PoseSwitchState($currentId, auto=$autoPlaying, '
      'paused=$paused, stopped=$stopped, elapsed=${elapsedOnCurrent.inMilliseconds}ms)';
}

/// POSE 自动切换控制器（**纯状态机**）。
///
/// 设计要点：
/// - **时间由外部注入**（[advance]），内部不持有 `Timer` —— 因此可被单测精确
///   驱动，不存在「等 5 秒」这类不稳定测试；UI 侧用 `Timer.periodic` 调 [advance]。
/// - **播放顺序每轮重新洗牌**（[math.Random]，可注入种子以便复现），且保证
///   「不立刻重复上一个」——避免固定循环带来的机械感。
/// - **交互优先级**：交互期间冻结计时；交互结束后经 [resumeGrace] 宽限期再恢复；
///   语音「别动了」则彻底停止（需 [resumeNow] 或 [next] 才继续）。
class PoseAutoSwitcher {
  PoseAutoSwitcher({
    this.dwell = kPoseDwellDuration,
    this.resumeGrace = kPoseResumeGrace,
    int? seed,
  }) : _rng = math.Random(seed);

  /// 单个 POSE 停留时长。
  final Duration dwell;

  /// 交互结束后恢复自动切换的宽限期。
  final Duration resumeGrace;

  final math.Random _rng;

  List<String> _all = <String>[];
  List<String> _queue = <String>[];
  String _current = '';
  String _lastShown = '';
  Duration _elapsed = Duration.zero;
  Duration _graceRemaining = Duration.zero;
  bool _interactionActive = false;
  bool _stopped = false;

  /// 当前 POSE id（未初始化时为空串）。
  String get currentId => _current;

  /// 当前 POSE 已展示时长（供偏好学习记账）。
  Duration get elapsedOnCurrent => _elapsed;

  /// 是否因交互（或宽限期）暂停。
  bool get paused => _interactionActive || _graceRemaining > Duration.zero;

  /// 是否被明确停止。
  bool get stopped => _stopped;

  /// 是否正在自动轮播。
  bool get autoPlaying => !_stopped && !paused;

  /// 当前状态快照。
  PoseSwitchState get state => PoseSwitchState(
        currentId: _current,
        currentName: poseById(_current).displayName,
        autoPlaying: autoPlaying,
        paused: paused,
        stopped: _stopped,
        elapsedOnCurrent: _elapsed,
      );

  /// 设定 POSE 候选（**按评分从高到低**）：首个即「最适合的 POSE」，立即展示。
  ///
  /// 重复调用会重置计时与停止状态（例如换了一套搭配重新推荐）。
  void setRanked(List<String> rankedIds) {
    _all = <String>[
      for (final String id in rankedIds)
        if (id.isNotEmpty) id,
    ];
    if (_all.isEmpty) _all = <String>[for (final PoseTemplate p in kPoseTemplates) p.id];
    _current = _all.first;
    _lastShown = _current;
    _queue = <String>[];
    _elapsed = Duration.zero;
    _graceRemaining = Duration.zero;
    _interactionActive = false;
    _stopped = false;
  }

  /// 推进时间（UI 侧定时调用，建议 100~250ms 一次）。
  void advance(Duration delta) {
    if (delta <= Duration.zero || _stopped || _current.isEmpty) return;

    // 1) 交互中：完全冻结（不计停留、不切换）。
    if (_interactionActive) return;

    // 2) 交互后的宽限期：先消耗宽限，期间不计停留；用尽后**结转剩余时间**。
    if (_graceRemaining > Duration.zero) {
      if (delta < _graceRemaining) {
        _graceRemaining -= delta;
        return;
      }
      final Duration leftover = delta - _graceRemaining;
      _graceRemaining = Duration.zero;
      _elapsed += leftover;
      if (_elapsed >= dwell) {
        _elapsed = Duration.zero;
        _stepToNext();
      }
      return;
    }

    // 3) 正常轮播计时。
    _elapsed += delta;
    if (_elapsed >= dwell) {
      _elapsed = Duration.zero;
      _stepToNext();
    }
  }

  /// 用户开始交互（说话 / 点击 / 查看单品）→ 立即暂停。
  void beginInteraction() {
    _interactionActive = true;
    _graceRemaining = Duration.zero;
  }

  /// 用户交互结束 → 进入 [resumeGrace] 宽限期，之后自动恢复。
  void endInteraction() {
    if (!_interactionActive) return;
    _interactionActive = false;
    _graceRemaining = _stopped ? Duration.zero : resumeGrace;
  }

  /// 手动切到下一个备选 POSE（语音「换个姿势」/ 点按钮）。
  ///
  /// 手动切换**会清除停止状态**并重置停留计时 —— 用户既然主动要求换，
  /// 就说明希望继续看到变化。
  void next() {
    _stopped = false;
    _graceRemaining = Duration.zero;
    _elapsed = Duration.zero;
    _stepToNext();
  }

  /// 手动跳到指定 POSE（语音「换个显瘦的姿势」/ 点击某个 POSE）。
  void jumpTo(String id) {
    if (id.isEmpty || poseByIdOrNull(id) == null) return;
    _stopped = false;
    _graceRemaining = Duration.zero;
    _elapsed = Duration.zero;
    _current = id;
    _lastShown = id;
    // 从队列中剔除，避免紧接着又切回同一姿态。
    _queue = <String>[
      for (final String q in _queue)
        if (q != id) q,
    ];
  }

  /// 停止自动切换（语音「别动了」）。
  void stopAuto() {
    _stopped = true;
    _graceRemaining = Duration.zero;
    _elapsed = Duration.zero;
  }

  /// 恢复自动切换（语音「继续」）。
  void resumeNow() {
    _stopped = false;
    _interactionActive = false;
    _graceRemaining = Duration.zero;
    _elapsed = Duration.zero;
  }

  /// 内部：推进到下一个 POSE（必要时重新洗牌本轮顺序）。
  void _stepToNext() {
    if (_all.length <= 1) return;
    if (_queue.isEmpty) _refillOrder();
    if (_queue.isEmpty) return;
    _current = _queue.removeAt(0);
    _lastShown = _current;
  }

  /// 重新生成本轮播放顺序：**全量洗牌**，并排除「上一个刚展示的」，
  /// 从而既遍历全部 POSE，又不会连续两次出现同一姿态。
  void _refillOrder() {
    final List<String> pool = <String>[
      for (final String id in _all)
        if (id != _lastShown) id,
    ];
    pool.shuffle(_rng);
    _queue = pool;
  }
}
