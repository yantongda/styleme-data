import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/services/garment_keypoints.dart';

/// 衣物关键点提取测试（**纯几何、无 DB / 无模型依赖**）。
///
/// 用**合成掩码**验证各几何规则：矩形（无袖）、带突变的短袖、袖子向下外展的
/// 长袖、空掩码、JSON 往返、掩码推导（alpha / 背景差分）。
void main() {
  /// 按谓词生成二值前景掩码（1 = 前景）。
  Uint8List maskOf(int w, int h, bool Function(int x, int y) inside) {
    final Uint8List m = Uint8List(w * h);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        if (inside(x, y)) m[y * w + x] = 1;
      }
    }
    return m;
  }

  group('矩形掩码（无袖）', () {
    // 100×120，衣身 x∈[20,79]、y∈[10,109]。
    final Uint8List mask = maskOf(
      100,
      120,
      (int x, int y) => x >= 20 && x <= 79 && y >= 10 && y <= 109,
    );
    final GarmentSkeleton? s = extractGarmentKeypoints(mask, 100, 120);

    test('可提取到骨架', () {
      expect(s, isNotNull);
      expect(s!.hasSleeves, isFalse);
      expect(s.leftCuff, isNull);
      expect(s.rightCuff, isNull);
    });

    test('领口中点 = 前景最高行的跨度中点', () {
      expect(s!.neckMid.x, closeTo(0.5, 0.005));
      expect(s.neckMid.y, closeTo(10 / 119, 0.005));
    });

    test('肩点在宽度跳变/退化位置上，左右对称', () {
      expect(s!.leftShoulder.x, closeTo(20 / 99, 0.005));
      expect(s.rightShoulder.x, closeTo(79 / 99, 0.005));
      expect(s.leftShoulder.y, closeTo(s.rightShoulder.y, 0.001));
    });

    test('腰点落在肩摆之间且在衣身左右边界上', () {
      expect(s!.leftWaist.x, closeTo(20 / 99, 0.005));
      expect(s.rightWaist.x, closeTo(79 / 99, 0.005));
      expect(s.leftWaist.y, greaterThan(s.leftShoulder.y));
      expect(s.leftWaist.y, lessThan(s.leftHem.y));
    });

    test('摆点 = 最下缘两端', () {
      expect(s!.leftHem.x, closeTo(20 / 99, 0.005));
      expect(s.rightHem.x, closeTo(79 / 99, 0.005));
      expect(s.leftHem.y, closeTo(109 / 119, 0.005));
    });

    test('四角 = 对角极值点', () {
      expect(s!.topLeft.x, closeTo(20 / 99, 0.005));
      expect(s.topLeft.y, closeTo(10 / 119, 0.005));
      expect(s.topRight.x, closeTo(79 / 99, 0.005));
      expect(s.bottomRight.y, closeTo(109 / 119, 0.005));
      expect(s.bottomLeft.x, closeTo(20 / 99, 0.005));
    });
  });

  group('袖子向下外展（长袖）', () {
    // 衣身 x∈[30,69]；y=20 起出现袖子（突然变宽）；y≥45 后袖子继续外展。
    final Uint8List mask = maskOf(100, 120, (int x, int y) {
      if (y < 10 || y > 109) return false;
      final bool torso = x >= 30 && x <= 69;
      if (y < 20) return torso;
      double left = 20, right = 79; // y=20 处袖宽突变。
      if (y > 45) {
        final double grow = (y - 45) * 0.5;
        left = 20 - grow;
        right = 79 + grow;
      }
      return x >= left && x <= right;
    });
    final GarmentSkeleton? s = extractGarmentKeypoints(mask, 100, 120);

    test('检出袖子', () {
      expect(s, isNotNull);
      expect(s!.hasSleeves, isTrue);
      expect(s.leftCuff, isNotNull);
      expect(s.rightCuff, isNotNull);
    });

    test('袖口在最宽行两端，且低于肩线', () {
      expect(s!.leftCuff!.x, closeTo(0.0, 0.02));
      expect(s.rightCuff!.x, closeTo(1.0, 0.02));
      expect(s.leftCuff!.y, greaterThan(s.leftShoulder.y));
    });

    test('torsoAnchors 含袖口（9 个控制点）', () {
      expect(s!.torsoAnchors, hasLength(9));
    });
  });

  test('空掩码 → null（不抛异常）', () {
    final Uint8List empty = Uint8List(100 * 120);
    expect(extractGarmentKeypoints(empty, 100, 120), isNull);
  });

  test('单行前景 → null（无有效衣身高度）', () {
    final Uint8List oneRow = maskOf(
      20,
      20,
      (int x, int y) => y == 5 && x >= 3 && x <= 16,
    );
    expect(extractGarmentKeypoints(oneRow, 20, 20), isNull);
  });

  group('JSON 往返与手动微调', () {
    final Uint8List mask = maskOf(
      60,
      80,
      (int x, int y) => x >= 10 && x <= 49 && y >= 5 && y <= 74,
    );
    final GarmentSkeleton s = extractGarmentKeypoints(mask, 60, 80)!;

    test('toJson / fromJson 保持全部关键点', () {
      final GarmentSkeleton back =
          GarmentSkeleton.fromJson(s.toJson());
      expect(back.neckMid, s.neckMid);
      expect(back.leftShoulder, s.leftShoulder);
      expect(back.rightShoulder, s.rightShoulder);
      expect(back.leftWaist, s.leftWaist);
      expect(back.rightWaist, s.rightWaist);
      expect(back.leftHem, s.leftHem);
      expect(back.rightHem, s.rightHem);
      expect(back.topLeft, s.topLeft);
      expect(back.bottomRight, s.bottomRight);
      expect(back.hasSleeves, s.hasSleeves);
      expect(back.maskWidth, s.maskWidth);
      expect(back.maskHeight, s.maskHeight);
    });

    test('copyWith 支持用户手动微调单个关键点', () {
      final GarmentSkeleton adjusted = s.copyWith(
        leftShoulder: const Keypoint(0.1, 0.2),
      );
      expect(adjusted.leftShoulder, const Keypoint(0.1, 0.2));
      // 其余关键点不受影响。
      expect(adjusted.rightShoulder, s.rightShoulder);
      expect(adjusted.neckMid, s.neckMid);
    });

    test('toPixels 按尺寸换算', () {
      expect(s.neckMid.toPixels(60, 80).x, closeTo(s.neckMid.x * 60, 0.001));
      expect(s.neckMid.toPixels(60, 80).y, closeTo(s.neckMid.y * 80, 0.001));
    });
  });

  group('掩码推导', () {
    test('maskFromAlpha：alpha>阈值 视为前景', () {
      final img.Image im = img.Image(width: 10, height: 10, numChannels: 4);
      img.fill(im, color: img.ColorRgba8(0, 0, 0, 0));
      // 中心 2×2 为不透明。
      for (int y = 4; y < 6; y++) {
        for (int x = 4; x < 6; x++) {
          im.setPixelRgba(x, y, 200, 100, 50, 255);
        }
      }
      final Uint8List mask = maskFromAlpha(im);
      expect(mask[4 * 10 + 4], 1);
      expect(mask[0], 0);
      expect(mask.where((int v) => v == 1).length, 4);
    });

    test('maskFromBackgroundDiff：与背景色差异大的像素为前景', () {
      final img.Image im = img.Image(width: 20, height: 20, numChannels: 4);
      // 浅灰背景 + 中央红色方块。
      img.fill(im, color: img.ColorRgba8(230, 230, 230, 255));
      for (int y = 6; y < 14; y++) {
        for (int x = 6; x < 14; x++) {
          im.setPixelRgba(x, y, 200, 30, 30, 255);
        }
      }
      final Uint8List mask = maskFromBackgroundDiff(im);
      expect(mask[10 * 20 + 10], 1, reason: '红块中心应为前景');
      expect(mask[0], 0, reason: '角落背景不应为前景');
    });
  });
}
