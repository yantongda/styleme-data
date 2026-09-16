import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/external_camera_service.dart';

void main() {
  test('手机形态未检测到外接摄像头', () async {
    final ExternalCameraService cam = ExternalCameraService();
    expect(await cam.detectSource(), isNull);
    expect(cam.isConnected, isFalse);
    expect(cam.connectedSource, isNull);
  });

  test('connect mock：未接入硬件时保持未连接', () async {
    final ExternalCameraService cam = ExternalCameraService();
    expect(await cam.connect(CameraSource.externalUsb), isFalse);
    expect(cam.isConnected, isFalse);
    await cam.disconnect();
  });

  test('captureFrame mock：未接入时返回 null', () async {
    final ExternalCameraService cam = ExternalCameraService();
    expect(await cam.captureFrame(), isNull);
  });

  test('previewFrames 为空流（未接入硬件）', () async {
    final ExternalCameraService cam = ExternalCameraService();
    expect(cam.previewFrames, isA<Stream<List<int>>>());
    await expectLater(cam.previewFrames, emitsDone);
  });

  test('kCameraSourceLabels 覆盖全部枚举', () {
    for (final CameraSource source in CameraSource.values) {
      expect(
        kCameraSourceLabels.containsKey(source),
        isTrue,
        reason: '$source 缺少中文标签',
      );
      expect(kCameraSourceLabels[source], isNotEmpty);
    }
  });
}
