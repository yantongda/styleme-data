import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// 摄像头来源枚举。
///
/// 手机形态默认使用 [phoneFront] / [phoneRear]（系统相机）；
/// 试衣镜形态预留 [externalUsb]（USB 摄像头）、[externalHdmi]（HDMI
/// 采集卡输入）、[mirrorCamera]（试衣镜内嵌摄像头）。
enum CameraSource {
  /// 手机前置摄像头。
  phoneFront,

  /// 手机后置摄像头。
  phoneRear,

  /// 外接 USB 摄像头（试衣镜预留）。
  externalUsb,

  /// HDMI 采集卡输入（试衣镜预留）。
  externalHdmi,

  /// 试衣镜内嵌摄像头（预留）。
  mirrorCamera,
}

/// 摄像头来源中文名（UI 展示）。
const Map<CameraSource, String> kCameraSourceLabels = <CameraSource, String>{
  CameraSource.phoneFront: '手机前置',
  CameraSource.phoneRear: '手机后置',
  CameraSource.externalUsb: '外接 USB 摄像头',
  CameraSource.externalHdmi: 'HDMI 采集输入',
  CameraSource.mirrorCamera: '试衣镜内嵌摄像头',
};

/// 外部摄像头服务（**mock 预留**，暂不实现硬件对接）。
///
/// 职责边界：
/// - 提供统一的「非手机前后摄」取流接口（检测 / 连接 / 单帧 / 预览流），
///   试衣镜硬件接入时替换内部实现（USB/HDMI 原生桥接），上层代码零改动；
/// - 手机形态下 [detectSource] 恒返回 null、[isConnected] 恒为 false，
///   UI 依据返回状态展示「接口已预留」提示；
/// - **隐私红线**：摄像头画面仅在本地处理与展示，绝不外传。
class ExternalCameraService {
  /// 公开构造：测试 / 自定义实例可独立创建，避免共享单例状态。
  ExternalCameraService();

  ExternalCameraService._();

  /// 全局单例（生产代码统一使用）。
  static final ExternalCameraService instance = ExternalCameraService._();

  /// 当前已连接的摄像头来源（null = 未连接）。
  CameraSource? _connected;
  CameraSource? get connectedSource => _connected;
  bool get isConnected => _connected != null;

  /// 检测当前可用的外部摄像头。
  ///
  /// mock 阶段恒返回 null（手机无外接）；试衣镜硬件接入后由桥接层
  /// 枚举 USB / HDMI 设备并返回首个可用来源。
  Future<CameraSource?> detectSource() async {
    // TODO(hardware): 原生枚举 USB 摄像头 / HDMI 采集设备。
    return null;
  }

  /// 连接指定来源的外部摄像头。mock 阶段不做真实连接。
  Future<bool> connect(CameraSource source) async {
    // TODO(hardware): 建立原生取流会话。
    _connected = null; // 未接入硬件时保持未连接。
    return false;
  }

  /// 断开连接。
  Future<void> disconnect() async {
    _connected = null;
  }

  /// 实时预览帧流（YUV/RGBA 裸流）。mock 阶段为空流，硬件接入后推送。
  Stream<Uint8List> get previewFrames => const Stream<Uint8List>.empty();

  /// 抓取单帧保存为本地文件（供衣橱录入 / 档案头像使用）。
  ///
  /// mock 阶段恒返回 null（未接入）；硬件接入后返回沙盒内图片路径。
  Future<File?> captureFrame() async {
    // TODO(hardware): 从 [previewFrames] 抓取一帧，经 ImageProcessor 落盘。
    return null;
  }
}
