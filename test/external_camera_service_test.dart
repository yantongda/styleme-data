import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/services/external_camera_service.dart';

void main() {
  late Directory tmp;
  late Directory inbox;
  late ExternalCameraService svc;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('extcam_test');
    inbox = Directory('${tmp.path}/mirror_capture/inbox');
    svc = ExternalCameraService();
    svc.baseDirOverride = () => tmp;
  });
  tearDown(() {
    svc.baseDirOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('共享目录桥：检测与连接', () {
    test('inbox 为空：detectSource 返回 null（未接入）', () async {
      expect(await svc.detectSource(), isNull);
      expect(svc.isConnected, isFalse);
      expect(svc.connectedSource, isNull);
    });

    test('落入相机帧后：检测到试衣镜内嵌摄像头', () async {
      inbox.createSync(recursive: true);
      File('${inbox.path}/frame.jpg').writeAsBytesSync(<int>[1, 2, 3]);
      expect(await svc.detectSource(), CameraSource.mirrorCamera);
    });

    test('仅设备宣告标记（无帧）：也视为接入', () async {
      inbox.createSync(recursive: true);
      File('${inbox.path}/mirror_device.json').writeAsStringSync('{}');
      expect(await svc.detectSource(), CameraSource.mirrorCamera);
    });

    test('connect(mirrorCamera) 创建 inbox 并置已连接', () async {
      expect(
        await svc.connect(CameraSource.mirrorCamera),
        isTrue,
        reason: '共享目录桥就绪即可连接（inbox 自动创建作为落帧点）',
      );
      expect(svc.isConnected, isTrue);
      expect(svc.connectedSource, CameraSource.mirrorCamera);
      expect(inbox.existsSync(), isTrue);
    });

    test('USB / HDMI 原生桥接未接入：connect 返回 false（mock 契约保留）',
        () async {
      expect(await svc.connect(CameraSource.externalUsb), isFalse);
      expect(svc.isConnected, isFalse);
    });

    test('disconnect 后恢复未连接', () async {
      await svc.connect(CameraSource.mirrorCamera);
      await svc.disconnect();
      expect(svc.isConnected, isFalse);
    });

    test('kCameraSourceLabels 覆盖全部枚举', () {
      for (final CameraSource source in CameraSource.values) {
        expect(kCameraSourceLabels.containsKey(source), isTrue,
            reason: '$source 缺少中文标签');
        expect(kCameraSourceLabels[source], isNotEmpty);
      }
    });
  });

  group('共享目录桥：抓拍与帧流', () {
    test('inbox 为空：captureFrame 返回 null（不抛异常）', () async {
      expect(await svc.captureFrame(), isNull);
    });

    test('抓拍：复制最新帧到 frames/ 并保留原帧', () async {
      inbox.createSync(recursive: true);
      final File raw = File('${inbox.path}/frame.jpg')
        ..writeAsBytesSync(<int>[9, 9, 9, 9]);

      final File? shot = await svc.captureFrame();
      expect(shot, isNotNull);
      expect(shot!.parent.path, contains('mirror_capture/frames'));
      expect(shot.readAsBytesSync(), equals(<int>[9, 9, 9, 9]));
      expect(raw.existsSync(), isTrue, reason: '原帧保留，供下次抓拍');
    });

    test('previewFrames：监听后推送最新帧字节（变化驱动）', () async {
      inbox.createSync(recursive: true);
      File('${inbox.path}/a.png').writeAsBytesSync(<int>[7, 7, 7]);

      final List<int> first = await svc.previewFrames.first;
      expect(first, equals(<int>[7, 7, 7]));
    });
  });
}
