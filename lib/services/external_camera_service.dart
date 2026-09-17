import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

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

/// 外部摄像头服务（试衣镜硬件对接）。
///
/// **当前实装：共享目录桥（零网络）**——试衣镜主板（或调试时手动）把相机
/// 帧图片落入应用沙盒 `mirror_capture/inbox/`，本服务轮询取最新帧：
/// - [detectSource]：inbox 内有帧或存在 `mirror_device.json` 宣告标记
///   → 返回 [CameraSource.mirrorCamera]；否则 null（未接入）；
/// - [connect]：为 [mirrorCamera] 准备 inbox（不存在则创建，作为主板
///   落帧点）并置已连接；USB / HDMI 需原生桥接，仍返回 false；
/// - [captureFrame]：取 inbox 最新帧复制到 `mirror_capture/frames/`
///   留档（时间戳命名），供试衣镜抓拍 / 衣橱录入 / 档案头像使用；
/// - [previewFrames]：500ms 轮询 inbox，最新帧变化时推送字节流。
///
/// 职责边界：USB / HDMI 原生桥接（platform channel）预留——接入后仅替换
/// 本类内部实现，枚举与接口（上层代码）零改动。
///
/// **隐私红线**：摄像头画面仅在本地处理与展示，绝不外传、零网络。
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

  /// 共享目录桥根目录覆盖（测试注入；null 用应用沙盒 documents）。
  Directory Function()? baseDirOverride;

  /// 识别为相机帧的图片扩展名（小写，含点）。
  static const List<String> _kImageExts = <String>[
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
  ];

  /// inbox 目录：试衣镜主板把相机帧图片落入此目录（落帧点）。
  Future<Directory> _inboxDir() async {
    final Directory base =
        baseDirOverride?.call() ?? await getApplicationDocumentsDirectory();
    return Directory('${base.path}/mirror_capture/inbox');
  }

  /// frames 目录：抓拍留档目录。
  Future<Directory> _framesDir() async {
    final Directory base =
        baseDirOverride?.call() ?? await getApplicationDocumentsDirectory();
    return Directory('${base.path}/mirror_capture/frames');
  }

  /// inbox 内最新的相机帧（按修改时间；无则 null，异常按 null 处理）。
  Future<File?> latestInboxFrame() async {
    try {
      final Directory inbox = await _inboxDir();
      if (!inbox.existsSync()) return null;
      File? newest;
      DateTime newestTime = DateTime.fromMillisecondsSinceEpoch(0);
      await for (final FileSystemEntity e in inbox.list(followLinks: false)) {
        if (e is! File) continue;
        final String lower = e.path.toLowerCase();
        if (!_kImageExts.any(lower.endsWith)) continue;
        final DateTime m = e.lastModifiedSync();
        if (m.isAfter(newestTime)) {
          newestTime = m;
          newest = e;
        }
      }
      return newest;
    } catch (_) {
      return null;
    }
  }

  /// 检测当前可用的外部摄像头。
  ///
  /// 共享目录桥：inbox 内已有相机帧，或存在 `mirror_device.json`
  /// （主板宣告标记）→ [CameraSource.mirrorCamera]；否则 null。
  Future<CameraSource?> detectSource() async {
    try {
      final Directory inbox = await _inboxDir();
      if (await latestInboxFrame() != null) {
        return CameraSource.mirrorCamera;
      }
      final File marker = File('${inbox.path}/mirror_device.json');
      if (marker.existsSync()) return CameraSource.mirrorCamera;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 连接指定来源的外部摄像头。
  ///
  /// [CameraSource.mirrorCamera]：创建 inbox（若缺失）作为主板落帧点并
  /// 置已连接；USB / HDMI 原生桥接未接入，返回 false（行为与 mock 一致）。
  Future<bool> connect(CameraSource source) async {
    try {
      if (source != CameraSource.mirrorCamera) {
        // TODO(hardware): USB / HDMI 原生桥接（platform channel）接入后启用。
        _connected = null;
        return false;
      }
      final Directory inbox = await _inboxDir();
      if (!inbox.existsSync()) inbox.createSync(recursive: true);
      _connected = source;
      return true;
    } catch (_) {
      _connected = null;
      return false;
    }
  }

  /// 断开连接。
  Future<void> disconnect() async {
    _connected = null;
  }

  /// 实时预览帧流（PNG/JPEG 字节流）。
  ///
  /// 共享目录桥实现：500ms 轮询 inbox，最新帧变化时推送其字节。
  /// 每个监听者独立轮询（inbox 为空则静默等待，不报错）。
  Stream<Uint8List> get previewFrames async* {
    String? lastPath;
    while (true) {
      final File? f = await latestInboxFrame();
      if (f != null && f.path != lastPath) {
        lastPath = f.path;
        yield await f.readAsBytes();
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  /// 抓取最新一帧保存为本地文件（供试衣镜抓拍 / 衣橱录入 / 档案头像）。
  ///
  /// 从 inbox 取最新帧，复制到 `mirror_capture/frames/`（时间戳命名，
  /// 原帧保留供下次抓拍）。inbox 为空返回 null；异常按 null 处理。
  Future<File?> captureFrame() async {
    try {
      final File? frame = await latestInboxFrame();
      if (frame == null) return null;
      final Directory frames = await _framesDir();
      if (!frames.existsSync()) frames.createSync(recursive: true);
      final int dot = frame.path.lastIndexOf('.');
      final String ext =
          dot >= 0 ? frame.path.substring(dot).toLowerCase() : '.jpg';
      final DateTime now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      String three(int v) => v.toString().padLeft(3, '0');
      final String stamp = '${now.year}${two(now.month)}${two(now.day)}'
          '_${two(now.hour)}${two(now.minute)}${two(now.second)}'
          '_${three(now.millisecond)}';
      final File out = File('${frames.path}/frame_$stamp$ext');
      return await frame.copy(out.path);
    } catch (_) {
      return null;
    }
  }
}
