import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/standalone.dart' as tz;

/// 本地通知服务（临时位置归位提醒）。
///
/// 全部本地调度，**零网络**：用于「X先放Y」后按 remind_at 弹出「记得归位」
/// 提醒，以及「全部归位」时批量取消。通知内容只含本地衣橱元数据（单品名 /
/// 临时位置名），不携带也不上传任何用户数据，符合隐私红线。
///
/// 锁定 flutter_local_notifications 17.x：其传递依赖 timezone ^0.9.0 无 http
/// 依赖；新版 22.x 依赖 http，会触发离线红线检查，故不用。
class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;

  /// 是否已初始化成功（未初始化时所有调度静默失败，不抛异常）。
  bool get initialized => _initialized;

  /// 初始化通知插件（仅注册通道；**不在首启申请权限**，见 [ensurePermission]）。
  ///
  /// 失败（如无设备 / 权限未授予）仅记日志并置 _initialized=false，
  /// 不影响主流程（整理功能仍可用，只是不弹通知）。
  Future<void> init() async {
    if (_initialized) return;
    try {
      // 时区库：初始化默认时区数据库（UTC 位置内建，无需网络）。
      await tz.initializeTimeZone();
    } catch (_) {
      // 时区库初始化失败不阻塞（极端环境），UTC 位置仍可用。
    }
    const AndroidInitializationSettings android =
        AndroidInitializationSettings('ic_launcher');
    // 隐私最小化：iOS 初始化不请求任何权限（request* 全 false），
    // 待用户首次「临时放置 / 设置提醒」时经 [ensurePermission] 按需弹窗。
    const DarwinInitializationSettings ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const InitializationSettings settings =
        InitializationSettings(android: android, iOS: ios);
    try {
      _initialized = await _plugin.initialize(
            settings,
            onDidReceiveNotificationResponse: _onNotificationTapped,
          ) ??
          false;
    } catch (_) {
      _initialized = false;
    }
  }

  /// 按需申请通知权限（Android 13+ POST_NOTIFICATIONS / iOS 系统弹窗）。
  ///
  /// 隐私最小化：**仅**在用户主动触发「临时放置 / 设置提醒」等明确动作时调用，
  /// 不在应用启动时无条件申请。已授权时直接返回 true，不弹窗。
  Future<bool> ensurePermission() async {
    try {
      final PermissionStatus status = await Permission.notification.status;
      if (status.isGranted) return true;
      final PermissionStatus result = await Permission.notification.request();
      return result.isGranted;
    } catch (_) {
      return false;
    }
  }

  /// 通知点击回调（占位：整理页可用 extra 跳转，这里仅吞掉异常）。
  void _onNotificationTapped(NotificationResponse response) {
    // 当前无额外动作；未来可在此跳转「整理」页。
  }

  /// 由单品 id 生成稳定通知 id（int，非负）。
  static int _idFor(String itemId) => itemId.hashCode & 0x7FFFFFFF;

  /// 在 [at] 时刻调度一条归位提醒（覆盖同 id 旧提醒）。
  ///
  /// [itemId] 用于生成唯一 id；[title]/[body] 为提醒文案。返回是否调度成功。
  Future<bool> scheduleReminder({
    required String itemId,
    required String title,
    required String body,
    required DateTime at,
  }) async {
    if (!_initialized) return false;
    // 过去时间不调度（避免立即弹窗）；直接返回 false。
    if (at.isBefore(DateTime.now())) return false;
    final tz.TZDateTime scheduled;
    try {
      // [at] 为设备本地墙钟时间；转 UTC 位置对应的绝对时刻，保证按本地时间触发。
      scheduled = tz.TZDateTime.from(at.toUtc(), tz.getLocation('UTC'));
    } catch (_) {
      return false;
    }
    const AndroidNotificationDetails androidDetails =
        AndroidNotificationDetails(
      'wardrobe_organize',
      '整理提醒',
      channelDescription: '衣物临时位置归位提醒',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    );
    const DarwinNotificationDetails iosDetails = DarwinNotificationDetails();
    const NotificationDetails details =
        NotificationDetails(android: androidDetails, iOS: iosDetails);
    try {
      await _plugin.zonedSchedule(
        _idFor(itemId),
        title,
        body,
        scheduled,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 取消某单品的归位提醒。
  Future<void> cancelReminder(String itemId) async {
    if (!_initialized) return;
    try {
      await _plugin.cancel(_idFor(itemId));
    } catch (_) {
      // 忽略取消失败。
    }
  }

  /// 取消全部整理类提醒（退出 / 全部归位时调用）。
  Future<void> cancelAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {
      // 忽略。
    }
  }
}
