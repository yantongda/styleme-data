import 'package:permission_handler/permission_handler.dart';

/// 权限请求封装（仅申请最小必要权限）。
///
/// - 相机：仅「拍照」需要，通过 permission_handler 请求；
/// - 相册：**无需请求权限** —— image_picker 走系统选择器（Android 13+ 为
///   Photo Picker，低版本为系统相册 Intent），应用不声明额外运行时权限；
/// - 麦克风：预留，后续接入语音交互时使用。
///
/// 权限被拒时通过 [openSettings] 引导用户前往系统设置手动开启。
class PermissionService {
  PermissionService._();

  static final PermissionService instance = PermissionService._();

  /// 请求相机权限。
  Future<bool> requestCamera() async =>
      (await Permission.camera.request()).isGranted;

  /// 打开系统应用设置页（权限被拒后引导用户手动授权）。
  Future<bool> openSettings() async => openAppSettings();

  /// 请求麦克风权限（预留，当前未使用）。
  Future<bool> requestMicrophone() async =>
      (await Permission.microphone.request()).isGranted;
}
