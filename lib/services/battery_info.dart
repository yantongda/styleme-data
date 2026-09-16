import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;

/// 电池状态（自动训练条件判定用）。
class BatteryStatus {
  /// 是否充电中（null = 未知，检测不到）。
  final bool? charging;

  /// 电量百分比 0~100（null = 未知）。
  final int? capacity;

  const BatteryStatus({this.charging, this.capacity});
}

/// 电池信息读取（充电状态 / 电量）。
///
/// **离线实现**（不依赖 battery_plus 等原生插件）：
/// - Android：读取 `/sys/class/power_supply/battery/status`（Charging/Full/Not
///   charging）与 `capacity`（0~100）。大多数 Android 设备可读（无需权限）。
/// - iOS / 其他：暂无原生通道，返回 null（未知）——自动训练对未知条件放行，
///   设置页如实展示「未知」。
///
/// 后续可替换为 battery_plus 官方插件实现，接口不变。
class BatteryInfo {
  BatteryInfo._();

  static final BatteryInfo instance = BatteryInfo._();

  /// 读取电池状态；任何异常返回 null（未知）。
  Future<BatteryStatus?> read() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return _readAndroidSysfs();
      }
    } catch (_) {
      // 读取失败 → 未知。
    }
    return null;
  }

  BatteryStatus? _readAndroidSysfs() {
    bool? charging;
    int? capacity;

    final String? status = _readText('/sys/class/power_supply/battery/status');
    if (status != null) {
      final String s = status.trim().toLowerCase();
      charging = s == 'charging' || s == 'full';
    }
    final String? cap = _readText('/sys/class/power_supply/battery/capacity');
    if (cap != null) {
      capacity = int.tryParse(cap.trim());
    }
    if (charging == null && capacity == null) return null;
    return BatteryStatus(charging: charging, capacity: capacity);
  }

  String? _readText(String path) {
    try {
      final File f = File(path);
      if (!f.existsSync()) return null;
      return f.readAsStringSync().trim();
    } catch (_) {
      return null;
    }
  }
}
