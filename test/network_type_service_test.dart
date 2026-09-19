import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/download_network_policy.dart';
import 'package:styleme/services/network_type_service.dart';

/// 网络类型探测测试（**自研平台通道，零第三方包**）。
///
/// 覆盖三层：
/// 1. 原生返回值 → 枚举映射（纯函数，含脏数据）；
/// 2. 通道可用 / 无实现 / 抛异常 / 超时 → 优雅回退 unknown（绝不假报 WiFi）；
/// 3. 跨文件契约：通道名与 Android / iOS 原生一致、main.dart 确实装配了探测。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = PlatformNetworkTypeProbe.channel;

  void mockChannel(Future<Object?>? Function(MethodCall call)? handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    networkTypeProbe = const UnavailableNetworkTypeProbe();
  });

  group('parseNetworkType 原始值映射', () {
    test('wifi / mobile / none 正确识别', () {
      expect(parseNetworkType('wifi'), DownloadNetworkType.wifi);
      expect(parseNetworkType('mobile'), DownloadNetworkType.mobile);
      expect(parseNetworkType('none'), DownloadNetworkType.none);
    });

    test('大小写与空白容错', () {
      expect(parseNetworkType('WiFi'), DownloadNetworkType.wifi);
      expect(parseNetworkType(' MOBILE '), DownloadNetworkType.mobile);
      expect(parseNetworkType('NONE'), DownloadNetworkType.none);
    });

    test('未知值一律 unknown（不猜、不假报 WiFi）', () {
      expect(parseNetworkType(null), DownloadNetworkType.unknown);
      expect(parseNetworkType(''), DownloadNetworkType.unknown);
      expect(parseNetworkType('vpn'), DownloadNetworkType.unknown);
      expect(parseNetworkType('4g'), DownloadNetworkType.unknown);
    });
  });

  group('PlatformNetworkTypeProbe 通道交互', () {
    test('原生返回 wifi → wifi', () async {
      mockChannel((MethodCall call) async {
        expect(call.method, 'currentNetworkType');
        return 'wifi';
      });
      expect(
        await const PlatformNetworkTypeProbe().current(),
        DownloadNetworkType.wifi,
      );
    });

    test('原生返回 mobile → mobile（移动网络据此强制提示）', () async {
      mockChannel((MethodCall call) async => 'mobile');
      expect(
        await const PlatformNetworkTypeProbe().current(),
        DownloadNetworkType.mobile,
      );
    });

    test('原生抛 PlatformException → 回退 unknown', () async {
      mockChannel((MethodCall call) async {
        throw PlatformException(code: 'denied');
      });
      expect(
        await const PlatformNetworkTypeProbe().current(),
        DownloadNetworkType.unknown,
      );
    });

    test('无原生实现（MissingPluginException）→ 回退 unknown', () async {
      mockChannel(null);
      expect(
        await const PlatformNetworkTypeProbe().current(),
        DownloadNetworkType.unknown,
      );
    });

    test('原生不响应 → 超时回退 unknown（不卡住下载按钮）', () async {
      // 不调用 result，模拟原生卡死。
      mockChannel((MethodCall call) => Completer<Object?>().future);
      expect(
        await const PlatformNetworkTypeProbe(timeout: Duration(milliseconds: 80))
            .current(),
        DownloadNetworkType.unknown,
      );
    });
  });

  group('装配与跨文件契约', () {
    test('main.dart 启动时装配平台探测（防止被静默移除）', () {
      final String main = File('lib/main.dart').readAsStringSync();
      expect(main.contains('installPlatformNetworkTypeProbe'), isTrue);
    });

    test('通道名与 Android / iOS 原生一致', () {
      const String name = 'styleme.network';
      final String kt = File(
        'android/app/src/main/kotlin/com/styleme/app/MainActivity.kt',
      ).readAsStringSync();
      final String swift =
          File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(kt.contains('"$name"'), isTrue, reason: 'Android 侧通道名不一致');
      expect(swift.contains('"$name"'), isTrue, reason: 'iOS 侧通道名不一致');
      expect(kt.contains('currentNetworkType'), isTrue);
      expect(swift.contains('currentNetworkType'), isTrue);
    });

    test('Android 已声明 ACCESS_NETWORK_STATE（读取网络类型的普通权限）', () {
      final String manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(
        manifest.contains('android.permission.ACCESS_NETWORK_STATE'),
        isTrue,
        reason: '缺少该权限时 ConnectivityManager 查询会失败，无法区分 WiFi/移动网络',
      );
    });

    test('未引入 connectivity 类插件（零网络红线）', () {
      final String yaml = File('pubspec.yaml').readAsStringSync();
      expect(yaml.contains('connectivity'), isFalse);
      expect(yaml.contains('sensors_plus'), isFalse);
    });
  });
}
