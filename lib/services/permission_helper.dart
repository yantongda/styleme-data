import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../utils/app_log.dart';

/// 统一权限类别（屏蔽 permission_handler 的 API 差异与平台差异）。
enum AppPermission {
  /// 麦克风（语音录入 / 离线识别）。
  microphone,

  /// 相机（拍照录入单品）。
  camera,

  /// 相册/存储读取（从相册选图、导入本地模型文件）。
  storage,

  /// 通知（洗衣完成提醒等，可选能力）。
  notification,
}

/// 权限查询/请求结果。
enum PermissionResult {
  /// 已授权。
  granted,

  /// 被拒绝（仍可再次弹框请求）。
  denied,

  /// 被永久拒绝（须用户自己去系统设置开）。
  permanentlyDenied,

  /// 系统层面受限（如家长控制、隐私策略限制），请求不会再弹。
  restricted,

  /// 平台通道不可用（典型：单元测试 / 桌面预览未实现插件）。
  /// 处理策略同 granted —— 不阻断 UI 流程，由后续真实调用暴露问题。
  unsupported,
}

/// 权限前置检查的统一入口。
///
/// 之前的问题：各页面自己调 `Permission.xx.request()`，**不区分「拒绝了」和
/// 「永久拒绝」**，也不处理 `MissingPluginException`，用户点了按钮后常常没有任何反馈
/// （==「按了没反应」）。本类统一：
/// 1. 先 `check` 再 `request`（已授权不打扰用户）；
/// 2. 区分永久拒绝 → 必须引导去系统设置（再弹系统框也无效）；
/// 3. 平台通道异常被吞掉并记录日志，不炸 NU；
/// 4. [ensure] 把「查 + 请求 + 引导弹窗」三步合成一次调用。
class PermissionHelper {
  PermissionHelper._();

  static final PermissionHelper instance = PermissionHelper._();

  /// 各权限的默认用途说明（弹窗 rationale 缺省值）。
  static const Map<AppPermission, String> _rationale = <AppPermission, String>{
    AppPermission.microphone: '语音录入需要通过麦克风聆听你的指令',
    AppPermission.camera: '拍照录入需要通过相机拍摄单品照片',
    AppPermission.storage: '导入本地模型需要读取手机存储中的文件',
    AppPermission.notification: '洗衣完成等提醒需要通过通知送达',
  };

  /// 把统一类别映射到 permission_handler 的权限。
  Permission _target(AppPermission kind) {
    switch (kind) {
      case AppPermission.microphone:
        return Permission.microphone;
      case AppPermission.camera:
        return Permission.camera;
      case AppPermission.storage:
        // Android 13+ 走 Photo Picker/READ_MEDIA_*，权限由系统选择器托管；
        // 这里保留 storage 权限以兼容低版本导入模型文件的场景。
        return Permission.storage;
      case AppPermission.notification:
        return Permission.notification;
    }
  }

  /// 权限的中文名（提示文案用）。
  String labelOf(AppPermission kind) {
    switch (kind) {
      case AppPermission.microphone:
        return '麦克风';
      case AppPermission.camera:
        return '相机';
      case AppPermission.storage:
        return '存储';
      case AppPermission.notification:
        return '通知';
    }
  }

  /// 当前是否已授权（不打扰用户）。
  Future<bool> isGranted(AppPermission kind) async =>
      await check(kind) == PermissionResult.granted;

  /// 查询当前状态（不弹任何系统框）。
  Future<PermissionResult> check(AppPermission kind) async {
    try {
      return _map(await _target(kind).status);
    } catch (e, st) {
      AppLog.e('permission', '查询${labelOf(kind)}权限失败（插件不可用？）', e, st);
      return PermissionResult.unsupported;
    }
  }

  /// 请求权限（已授权时直接返回，不再弹框）。
  Future<PermissionResult> request(AppPermission kind) async {
    final PermissionResult before = await check(kind);
    AppLog.d('permission', '请求前 ${labelOf(kind)} 状态: $before');
    if (before == PermissionResult.granted ||
        before == PermissionResult.unsupported) {
      return before;
    }
    try {
      final PermissionResult after = _map(await _target(kind).request());
      AppLog.i('permission', '请求后 ${labelOf(kind)} 状态: $after');
      return after;
    } catch (e, st) {
      AppLog.e('permission', '请求${labelOf(kind)}权限异常', e, st);
      return PermissionResult.unsupported;
    }
  }

  PermissionResult _map(PermissionStatus status) {
    if (status.isGranted) return PermissionResult.granted;
    if (status.isPermanentlyDenied) return PermissionResult.permanentlyDenied;
    if (status.isRestricted) return PermissionResult.restricted;
    if (status.isLimited) return PermissionResult.granted;
    return PermissionResult.denied;
  }

  /// 确保权限可用：已授权 → true；否则请求；被拒/永久拒绝 → 弹引导对话框。
  ///
  /// 返回 true 表示可以继续后续业务。
  Future<bool> ensure(
    BuildContext context,
    AppPermission kind, {
    String? rationale,
    bool showGuideOnDenied = true,
  }) async {
    PermissionResult result = await check(kind);
    if (result == PermissionResult.granted ||
        result == PermissionResult.unsupported) {
      return true;
    }
    result = await request(kind);
    if (result == PermissionResult.granted ||
        result == PermissionResult.unsupported) {
      return true;
    }
    if (!context.mounted) return false;
    AppLog.w('permission', '${labelOf(kind)}权限未授予: $result');
    if (!showGuideOnDenied) return false;
    await showPermissionGuideDialog(context, kind, result, rationale: rationale);
    return false;
  }

  /// 权限引导对话框（解释用途 + 一键去系统设置）。
  Future<void> showPermissionGuideDialog(
    BuildContext context,
    AppPermission kind,
    PermissionResult result, {
    String? rationale,
  }) async {
    final String name = labelOf(kind);
    final bool permanent = result == PermissionResult.permanentlyDenied ||
        result == PermissionResult.restricted;
    final String defaults = _rationale[kind]!;
    await showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: Text('需要$name权限'),
        content: Text(
          '${rationale ?? defaults}。\n\n'
          '${permanent ? '该权限此前已被拒绝，需在系统设置中手动开启：' : '请在接下来的系统弹窗中选择「允许」。'}'
          '设置 → 应用 → StyleMe → 权限。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              openSettings();
            },
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }

  /// 打开系统应用设置页。
  Future<bool> openSettings() async {
    try {
      return await openAppSettings();
    } catch (e, st) {
      AppLog.e('permission', '打开系统设置失败', e, st);
      return false;
    }
  }
}
