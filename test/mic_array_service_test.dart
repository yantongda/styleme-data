import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/services/mic_array_service.dart';

void main() {
  test('默认未接入麦克风阵列（手机形态）', () {
    final MicArrayService svc = MicArrayService();
    expect(svc.isAvailable, isFalse);
  });

  test('setAvailable 后可标记为已接入（硬件桥接层调用）', () {
    final MicArrayService svc = MicArrayService();
    svc.setAvailable(true);
    expect(svc.isAvailable, isTrue);
    svc.setAvailable(false);
    expect(svc.isAvailable, isFalse);
  });

  test('唤醒词 mock：未接入硬件时返回 false', () async {
    final MicArrayService svc = MicArrayService();
    expect(await svc.armWakeWord(), isFalse);
    await svc.disarmWakeWord();
  });

  test('frames 流可推送麦克风阵列帧数据', () async {
    final MicArrayService svc = MicArrayService();
    final List<MicArrayFrame> frames = <MicArrayFrame>[];
    final dynamic sub = svc.frames.listen(frames.add);

    svc.pushFrame(
      const MicArrayFrame(channelCount: 6, directionDeg: 30, rmsLevel: 0.6),
    );
    svc.pushFrame(const MicArrayFrame(wakeWordDetected: true));

    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    svc.dispose();

    expect(frames, hasLength(2));
    expect(frames[0].channelCount, 6);
    expect(frames[0].directionDeg, 30);
    expect(frames[0].rmsLevel, closeTo(0.6, 0.001));
    expect(frames[1].wakeWordDetected, isTrue);
  });
}
