import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/core/device_utils.dart';

void main() {
  group('DeviceUtils.tierForRam 分级规则', () {
    test('high: RAM ≥ 6GB', () {
      expect(DeviceUtils.tierForRam(8 * 1024, 8), DeviceTier.high);
      expect(DeviceUtils.tierForRam(6 * 1024, 4), DeviceTier.high);
    });
    test('medium: 4GB ≤ RAM < 6GB；或 3~4GB 且核心 ≥ 8', () {
      expect(DeviceUtils.tierForRam(4096, 4), DeviceTier.medium);
      expect(DeviceUtils.tierForRam(3072, 8), DeviceTier.medium);
    });
    test('low: RAM < 4GB（或 3~4GB 但核心少）', () {
      expect(DeviceUtils.tierForRam(3072, 4), DeviceTier.low);
      expect(DeviceUtils.tierForRam(2048, 4), DeviceTier.low);
      expect(DeviceUtils.tierForRam(1024, 2), DeviceTier.low);
    });
  });

  test('detect() 返回有效画像且不崩溃（含兜底路径）', () async {
    final DeviceProfile profile = await DeviceUtils.detect();
    expect(profile, isA<DeviceProfile>());
    expect(profile.ramMb, greaterThan(0));
    expect(profile.cores, greaterThan(0));
    expect(profile.tier, isIn(DeviceTier.values));
    expect(profile.ramText, isNotEmpty);
  });
}
