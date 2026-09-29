import 'package:flutter/material.dart';

import '../../core/platform/platform_profile.dart';
import '../../utils/app_log.dart';
import '../permission_helper.dart';
import 'capability.dart';

/// 权限能力抽象（**业务层只依赖本接口**）。
///
/// 屏蔽三端差异：鸿蒙后台极严格（需引导关电池优化）、iOS 首次弹窗只有一次机会、
/// 单测里平台通道不可用（按「不阻断」处理）。
abstract class PermissionProvider {
  /// 实现 id。
  String get id;

  /// 能力来源。
  CapabilityKind get kind;

  /// 是否已授权。
  Future<bool> isGranted(PermissionKind kind);

  /// 查询状态（区分拒绝 / 永久拒绝 / 受限 / 插件不可用）。
  Future<PermissionState> check(PermissionKind kind);

  /// 请求授权（已授权则不打扰用户）。
  Future<PermissionState> request(PermissionKind kind);

  /// 确保授权：查 → 请求 → 必要时弹引导（需要 [context]）。
  Future<bool> ensure(
    BuildContext context,
    PermissionKind kind, {
    bool showGuideOnDenied = true,
  });

  /// 打开系统设置页。
  Future<bool> openSettings();
}

/// 与 UI 解耦的权限类别（映射 [AppPermission]，避免抽象层依赖具体插件）。
enum PermissionKind {
  /// 麦克风。
  microphone,

  /// 相机。
  camera,

  /// 相册 / 存储。
  storage,

  /// 通知。
  notification,
}

/// 与 UI 解耦的权限状态（映射 [PermissionResult]）。
enum PermissionState {
  /// 已授权。
  granted,

  /// 被拒绝（可再弹框）。
  denied,

  /// 永久拒绝（只能去设置页）。
  permanentlyDenied,

  /// 系统受限。
  restricted,

  /// 平台通道不可用（单测 / 桌面预览）→ 按「不阻断」处理。
  unsupported,
}

AppPermission _fromKind(PermissionKind k) {
  switch (k) {
    case PermissionKind.microphone:
      return AppPermission.microphone;
    case PermissionKind.camera:
      return AppPermission.camera;
    case PermissionKind.storage:
      return AppPermission.storage;
    case PermissionKind.notification:
      return AppPermission.notification;
  }
}

PermissionState _toState(PermissionResult r) {
  switch (r) {
    case PermissionResult.granted:
      return PermissionState.granted;
    case PermissionResult.denied:
      return PermissionState.denied;
    case PermissionResult.permanentlyDenied:
      return PermissionState.permanentlyDenied;
    case PermissionResult.restricted:
      return PermissionState.restricted;
    case PermissionResult.unsupported:
      return PermissionState.unsupported;
  }
}

/// 平台权限实现（委派既有的 [PermissionHelper]）。
class PlatformPermissionProvider implements PermissionProvider {
  /// 可注入后端。
  final PermissionHelper backend;

  /// 平台画像（用于日志与后台策略提示）。
  final PlatformProfile profile;

  PlatformPermissionProvider(
      {PermissionHelper? backend, PlatformProfile? profile})
      : backend = backend ?? PermissionHelper.instance,
        profile = profile ?? PlatformCapabilities.instance.profile;

  @override
  String get id => 'permission.platform';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  Future<bool> isGranted(PermissionKind kind) =>
      backend.isGranted(_fromKind(kind));

  @override
  Future<PermissionState> check(PermissionKind kind) =>
      backend.check(_fromKind(kind)).then(_toState);

  @override
  Future<PermissionState> request(PermissionKind kind) async {
    final PermissionState s = await backend.request(_fromKind(kind)).then(_toState);
    AppLog.i('permission', '请求 ${kind.name} → $s（${profile.label}）');
    return s;
  }

  @override
  Future<bool> ensure(
    BuildContext context,
    PermissionKind kind, {
    bool showGuideOnDenied = true,
  }) =>
      backend.ensure(
        context,
        _fromKind(kind),
        showGuideOnDenied: showGuideOnDenied,
      );

  @override
  Future<bool> openSettings() => backend.openSettings();
}

/// 空实现（单测 / 桌面预览 / 平台无权限概念时使用）。
///
/// 一律「授权」，不阻断业务流程 —— 与 [PermissionResult.unsupported] 的
/// 处理策略保持一致（真实问题由后续真实调用暴露）。
class StubPermissionProvider implements PermissionProvider {
  /// 固定返回值（测试可设为 denied 验证降级）。
  final PermissionState state;

  const StubPermissionProvider({this.state = PermissionState.granted});

  @override
  String get id => 'permission.stub';

  @override
  CapabilityKind get kind => CapabilityKind.fallback;

  @override
  Future<bool> isGranted(PermissionKind kind) async =>
      state == PermissionState.granted || state == PermissionState.unsupported;

  @override
  Future<PermissionState> check(PermissionKind kind) async => state;

  @override
  Future<PermissionState> request(PermissionKind kind) async => state;

  @override
  Future<bool> ensure(
    BuildContext context,
    PermissionKind kind, {
    bool showGuideOnDenied = true,
  }) async =>
      isGranted(kind);

  @override
  Future<bool> openSettings() async => false;
}
