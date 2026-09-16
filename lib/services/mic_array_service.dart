import 'dart:async';

/// 麦克风阵列单帧数据（远场语音预留接口）。
///
/// 未来试衣镜 / 智能音箱形态下，由硬件麦克风阵列（如 4/6/8 麦克风）提供：
/// - [channelCount]：物理麦克风通道数（mock 阶段为 0 表示未接入）；
/// - [directionDeg]：声源方位角（度，正前为 0，顺时针）；未锁定为 null；
/// - [rmsLevel]：波束成形后的信号能量（0~1），用于「声源在说话」判断；
/// - [wakeWordDetected]：本地唤醒词是否命中（如「小美小美」）。
class MicArrayFrame {
  final int channelCount;
  final double? directionDeg;
  final double rmsLevel;
  final bool wakeWordDetected;

  const MicArrayFrame({
    this.channelCount = 0,
    this.directionDeg,
    this.rmsLevel = 0,
    this.wakeWordDetected = false,
  });

  @override
  String toString() {
    return 'MicArrayFrame(ch=$channelCount, dir=$directionDeg, '
        'rms=${rmsLevel.toStringAsFixed(2)}, wake=$wakeWordDetected)';
  }
}

/// 麦克风阵列服务（**mock 预留**，暂不实现硬件对接）。
///
/// 职责边界：
/// - 提供统一的「远场语音」数据接口，UI 与 [VoiceService] 只依赖本类，
///   后续硬件接入时替换内部实现（原生桥接），上层代码零改动；
/// - [isAvailable] / [armWakeWord] / [frames] 均为预留接口：手机形态下
///   返回「未接入」，试衣镜硬件接入后由原生侧推送帧数据；
/// - **隐私红线**：麦克风阵列音频仅在本地处理，绝不外传。
class MicArrayService {
  /// 公开构造：测试 / 自定义实例可独立创建，避免共享单例状态。
  MicArrayService();

  MicArrayService._();

  /// 全局单例（生产代码统一使用）。
  static final MicArrayService instance = MicArrayService._();

  /// 麦克风阵列是否已接入（手机默认 false；硬件接入后置 true）。
  bool _available = false;
  bool get isAvailable => _available;

  /// 硬件接入时由桥接层调用（TODO(hardware): 原生 USB/串口/网络取流后置 true）。
  void setAvailable(bool value) => _available = value;

  /// 波束成形 / 声源定位帧流：mock 阶段不自动推送，硬件接入后由原生侧
  /// 调用 [emitMockFrame] 的等价实现（真实数据源）推帧。
  final StreamController<MicArrayFrame> _framesController =
      StreamController<MicArrayFrame>.broadcast();

  Stream<MicArrayFrame> get frames => _framesController.stream;

  /// 推送一帧数据（mock / 硬件桥接共用出口）。
  void pushFrame(MicArrayFrame frame) {
    if (_framesController.isClosed) return;
    _framesController.add(frame);
  }

  /// 关闭帧流（应用退出时调用，释放资源）。
  void dispose() {
    _framesController.close();
  }

  /// 启用唤醒词监听（如「小美小美」）。mock 阶段恒返回 false（未接入硬件）；
  /// 硬件接入后返回 true 表示已进入唤醒监听状态。
  Future<bool> armWakeWord() async {
    // TODO(hardware): 接入本地唤醒词模型（KWS，TFLite）后返回真实结果。
    return false;
  }

  /// 停止唤醒词监听（mock 阶段无操作）。
  Future<void> disarmWakeWord() async {
    // TODO(hardware): 释放唤醒词模型资源。
  }
}
