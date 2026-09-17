import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/services/garment_standardizer.dart';

/// 合成一件「阶梯状外展袖」的 T 形衣物（透明背景 + 不透明前景）。
///
/// 袖子分三级向下外扩（40→32→20），使最宽行明显低于肩线 —— 这正是
/// `extractGarmentKeypoints` 判定「袖子外展」的形态。
img.Image _syntheticTee() {
  const int w = 160;
  const int h = 213;
  final img.Image im = img.Image(width: w, height: h, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(0, 0, 0, 0));

  void rect(int x0, int y0, int x1, int y1) {
    for (int y = y0; y <= y1; y++) {
      for (int x = x0; x <= x1; x++) {
        if (x < 0 || y < 0 || x >= w || y >= h) continue;
        im.setPixelRgba(x, y, 200, 30, 30, 255);
      }
    }
  }

  rect(60, 40, 100, 200); // 躯干
  rect(40, 95, 60, 105); // 左袖第一级
  rect(100, 95, 120, 105); // 右袖第一级
  rect(32, 105, 60, 115); // 左袖第二级
  rect(100, 105, 128, 115); // 右袖第二级
  rect(20, 115, 60, 130); // 左袖第三级
  rect(100, 115, 140, 130); // 右袖第三级
  return im;
}

/// 建一个用后即删的临时目录（addTearDown 只能在 test 体内注册）。
Directory _newTmp() {
  final Directory tmp = Directory.systemTemp.createTempSync('garment_std_test');
  addTearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });
  return tmp;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('standardize 输出 800×1066 透明背景图 + 带袖骨架', () async {
    final Directory tmp = _newTmp();
    final File input = File('${tmp.path}/tee.png');
    input.writeAsBytesSync(img.encodePng(_syntheticTee()));

    final GarmentStandardizationResult result =
        await GarmentStandardizer.instance.standardize(input, outDir: tmp);

    // 1) 输出文件存在、可解码、尺寸为标准画布。
    final File out = File(result.standardizedImagePath);
    expect(out.existsSync(), isTrue, reason: '标准化图应落盘');
    final img.Image? decoded = img.decodeImage(out.readAsBytesSync());
    expect(decoded, isNotNull);
    expect(decoded!.width, kGarmentStdWidth);
    expect(decoded.height, kGarmentStdHeight);

    // 2) 骨架非空且判定为有袖（阶梯外展袖）。
    expect(result.hasSkeleton, isTrue);
    expect(result.skeleton!.hasSleeves, isTrue);

    // 3) 骨架相对标准画布：尺寸一致、领口在摆之上、关键点都在 0~1。
    expect(result.skeleton!.maskWidth, kGarmentStdWidth);
    expect(result.skeleton!.maskHeight, kGarmentStdHeight);
    expect(result.skeleton!.neckMid.y, lessThan(result.skeleton!.leftHem.y));
    expect(result.skeleton!.neckMid.x, closeTo(0.5, 0.1));
    for (final kp in result.skeleton!.all) {
      expect(kp.x, greaterThanOrEqualTo(0.0));
      expect(kp.x, lessThanOrEqualTo(1.0));
      expect(kp.y, greaterThanOrEqualTo(0.0));
      expect(kp.y, lessThanOrEqualTo(1.0));
    }
  });

  test('standardize 对不存在的文件优雅降级（不抛异常）', () async {
    final Directory tmp = _newTmp();
    final File missing = File('${tmp.path}/no_such_file.png');
    final GarmentStandardizationResult result =
        await GarmentStandardizer.instance.standardize(missing, outDir: tmp);
    expect(result.standardizedImagePath, isNotEmpty);
    expect(result.hasSkeleton, isFalse);
  });

  test('输出文件名带 _standardized 后缀且与输入同目录（缺省 outDir）', () async {
    final Directory tmp = _newTmp();
    final File input = File('${tmp.path}/plain_tee.png');
    input.writeAsBytesSync(img.encodePng(_syntheticTee()));

    final GarmentStandardizationResult result =
        await GarmentStandardizer.instance.standardize(input);

    expect(
      result.standardizedImagePath,
      endsWith('plain_tee_standardized.png'),
    );
    expect(File(result.standardizedImagePath).existsSync(), isTrue);
  });
}
