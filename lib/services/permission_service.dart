import 'permission_helper.dart';

/// 权限请求封装（**历史 API，已降为薄封装**）。
///
/// 新代码请直接用 [PermissionHelper]：它区分「拒绝 / 永久拒绝 / 受限 / 插件不可用」，
/// 被拒时能弹统一引导对话框，并且**不会把平台通道异常抛给调用方**。
///
/// 保留本类是为了让未迁移的调用点（first_run_guide / relayout / storage /
/// zone_annotation / voice_service 等）自动获得上述能力 —— 行为语义不变：
/// `requestXxx()` 仍返回「是否已授权」。
class PermissionService {
  PermissionService._();

  static final PermissionService instance = PermissionService._();

  /// 请求相机权限（委派 [PermissionHelper]）。
  Future<bool> requestCamera() async {
    final PermissionResult r =
        await PermissionHelper.instance.request(AppPermission.camera);
    return r == PermissionResult.granted || r == PermissionResult.unsupported;
  }

  /// 请求麦克风权限（委派 [PermissionHelper]）。
  Future<bool> requestMicrophone() async {
    final PermissionResult r =
        await PermissionHelper.instance.request(AppPermission.microphone);
    return r == PermissionResult.granted || r == PermissionResult.unsupported;
  }

  /// 打开系统应用设置页（权限被拒后引导用户手动授权）。
  Future<bool> openSettings() => PermissionHelper.instance.openSettings();
}
