import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/services/zone_detection_service.dart';

/// 自动分区检测测试：合成图像验证水平/垂直分隔线检测与分区构建。
void main() {
  /// 生成测试图：浅色背景 + 若干**通宽**深色水平条（模拟衣柜层板，
  /// 通宽避免产生竖直边缘，纯测水平检测）。
  Uint8List imageWithHorizontalBars({
    int width = 100,
    int height = 140,
    List<(int, int)> bars = const <(int, int)>[(40, 6), (88, 6)],
  }) {
    final img.Image im = img.Image(width: width, height: height, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(245, 245, 245));
    for (final (int y, int h) in bars) {
      img.fillRect(
        im,
        x1: 0,
        y1: y,
        x2: width,
        y2: y + h,
        color: img.ColorRgb8(70, 70, 70),
      );
    }
    return img.encodePng(im);
  }

  /// 生成带竖直分隔的测试图（模拟抽屉柜两个门板，隔板 4px 宽）。
  Uint8List imageWithVerticalBar() {
    final img.Image im = img.Image(width: 140, height: 100, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(245, 245, 245));
    img.fillRect(
      im,
      x1: 66,
      y1: 10,
      x2: 70,
      y2: 90,
      color: img.ColorRgb8(70, 70, 70),
    );
    return img.encodePng(im);
  }

  test('水平条图像：检测到 2 条水平分隔线（归一化 y 与位置相符）', () {
    final ZoneDetectionResult r = ZoneDetectionService.detectLinesFromBytes(
      imageWithHorizontalBars(),
    );
    expect(r.horizontalLines.length, 2,
        reason: '两条层板应检出两条水平线，实际 ${r.horizontalLines}');
    // 条 1 位于 y=40..46 → 归一化 0.286~0.329；条 2 位于 88..94 → 0.629~0.671。
    final double l1 = r.horizontalLines[0];
    final double l2 = r.horizontalLines[1];
    expect(l1, inInclusiveRange(0.24, 0.36), reason: '第一条线应在 0.24~0.36');
    expect(l2, inInclusiveRange(0.59, 0.71), reason: '第二条线应在 0.59~0.71');
    expect(r.verticalLines, isEmpty, reason: '无竖直分隔');
  });

  test('竖直条图像：检测到 1 条垂直分隔线', () {
    final ZoneDetectionResult r = ZoneDetectionService.detectLinesFromBytes(
      imageWithVerticalBar(),
    );
    expect(r.verticalLines.length, 1,
        reason: '实际 ${r.verticalLines}');
    expect(r.verticalLines.first, inInclusiveRange(0.42, 0.56),
        reason: '竖线应位于 65/140≈0.46 附近');
  });

  test('纯色图像：无分隔线（空结果）', () {
    final img.Image im = img.Image(width: 80, height: 80, numChannels: 3);
    img.fill(im, color: img.ColorRgb8(240, 240, 240));
    final ZoneDetectionResult r =
        ZoneDetectionService.detectLinesFromBytes(img.encodePng(im));
    expect(r.horizontalLines, isEmpty);
    expect(r.verticalLines, isEmpty);
  });

  test('非法字节：返回空结果（不抛异常）', () {
    final ZoneDetectionResult r = ZoneDetectionService.detectLinesFromBytes(
      Uint8List.fromList(<int>[1, 2, 3, 4, 5]),
    );
    expect(r.horizontalLines, isEmpty);
  });

  test('buildZonesFromLines：2 横 1 竖 → 6 个分区，命名 A区~F区', () {
    final List<DetectedZone> zones = ZoneDetectionService.buildZonesFromLines(
      <double>[0.33, 0.66],
      <double>[0.5],
    );
    expect(zones.length, 6);
    expect(zones.map((DetectedZone z) => z.name).toList(),
        <String>['A区', 'B区', 'C区', 'D区', 'E区', 'F区']);
    // 首个分区 (0,0)-(0.5,0.33)。
    expect(zones.first.x1, 0);
    expect(zones.first.y1, 0);
    expect(zones.first.x2, 0.5);
    expect(zones.first.y2, closeTo(0.33, 0.001));
    // 默认类型为层板。
    expect(zones.every((DetectedZone z) => z.zoneType == 'shelf'), isTrue);
  });

  test('buildZonesFromLines：无分隔线 → 1 个整幅分区 A区', () {
    final List<DetectedZone> zones =
        ZoneDetectionService.buildZonesFromLines(const <double>[], const <double>[]);
    expect(zones.length, 1);
    expect(zones.first.name, 'A区');
    expect(zones.first.x1, 0);
    expect(zones.first.y1, 0);
    expect(zones.first.x2, 1);
    expect(zones.first.y2, 1);
  });

  test('边界线 0/1 被忽略、重复线去重', () {
    final List<DetectedZone> zones = ZoneDetectionService.buildZonesFromLines(
      <double>[0, 0.5, 0.5, 1],
      <double>[0.3, 1],
    );
    // 有效横线仅 0.5 → 2 band；竖线仅 0.3 → 2 cell → 4 分区。
    expect(zones.length, 4);
  });
}
