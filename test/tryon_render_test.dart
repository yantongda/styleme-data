import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/core/body_metrics.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/services/fit_calculator.dart';
import 'package:styleme/widgets/body_model_canvas.dart';

/// 试穿画布**离屏渲染**测试：把渲染结果写入 `build/tryon_renders/*.png`，
/// 并对关键几何做**像素级断言**（不是「跑通即过」）。
///
/// 目的：
/// 1. 在本沙盒内产出**可查看、可归档**的渲染产物，补上「无设备无法视觉验收」的缺口；
/// 2. 用像素测量自动验证「归一化贴图覆盖率补偿」确实生效——同一件衣服，
///    用归一化图与用等比紧裁原图渲染，主体像素尺寸必须**一致**；
/// 3. 反向验证：若把归一化图标成 `isNormalized: false`，主体明显缩小 ——
///    这条回归断言锁死「补偿必须条件生效」这一设计。
/// 4. 验证原始照片按**真实占地矩形**渲染，不会横向铺开遮住人体。
///
/// 全部为本地计算与本地文件读写，**零网络**。
const Size kCanvas = Size(300, 600);

/// 像素测量用的标记色（品红）——不会与肤色 / 透明背景混淆。
const int _kMarkR = 255;
const int _kMarkG = 0;
const int _kMarkB = 255;

int _shortEdge(int longEdge, int wCm, int hCm, bool useWidth) {
  if (wCm >= hCm) {
    return useWidth ? longEdge : (longEdge * hCm / wCm).round();
  }
  return useWidth ? (longEdge * wCm / hCm).round() : longEdge;
}

/// 生成「归一化衣物图」：300×300 透明画布，主体按**衣物真实长宽比**缩放至
/// 长边 200 后居中（仅占画布 2/3），与 `ImageProcessor.normalizeClothing`
/// 的输出结构一致。
Uint8List normalizedGarmentPng({
  int r = _kMarkR,
  int g = _kMarkG,
  int b = _kMarkB,
  int wCm = 52,
  int hCm = 68,
}) {
  const int canvasSize = 300;
  const int longEdge = 200;
  final int sw = _shortEdge(longEdge, wCm, hCm, true);
  final int sh = _shortEdge(longEdge, wCm, hCm, false);
  final img.Image canvas =
      img.Image(width: canvasSize, height: canvasSize, numChannels: 4);
  img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
  final img.Image subject = img.Image(width: sw, height: sh, numChannels: 4);
  img.fill(subject, color: img.ColorRgba8(r, g, b, 255));
  img.compositeImage(
    canvas,
    subject,
    dstX: (canvasSize - sw) ~/ 2,
    dstY: (canvasSize - sh) ~/ 2,
  );
  return img.encodePng(canvas);
}

/// 生成「原始照片」：按衣物真实长宽比紧裁的纯色图（无透明留边）。
/// 用 realistic 的 400px 长边，模拟手机拍摄的紧裁衣物图。
Uint8List rawGarmentPng(
  int r,
  int g,
  int b, {
  int wCm = 52,
  int hCm = 68,
}) {
  const int longEdge = 400;
  final int sw = _shortEdge(longEdge, wCm, hCm, true);
  final int sh = _shortEdge(longEdge, wCm, hCm, false);
  final img.Image im = img.Image(width: sw, height: sh, numChannels: 4);
  img.fill(im, color: img.ColorRgba8(r, g, b, 255));
  return img.encodePng(im);
}

/// 测量图像中标记色的包围盒；未找到返回 null。
Future<Rect?> markBBox(ui.Image image) async {
  final ByteData? data =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return null;
  final int w = image.width;
  final int h = image.height;
  int minX = w, minY = h, maxX = -1, maxY = -1;
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int o = (y * w + x) * 4;
      final int r = data.getUint8(o);
      final int g = data.getUint8(o + 1);
      final int b = data.getUint8(o + 2);
      if (r > 200 && g < 80 && b > 200) {
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }
  if (maxX < 0) return null;
  return Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    (maxX + 1).toDouble(),
    (maxY + 1).toDouble(),
  );
}

/// 图像中非全透明像素的占比（用于确认「确实画了东西」）。
Future<double> opaqueRatio(ui.Image image) async {
  final ByteData? data =
      await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return 0;
  final int total = image.width * image.height;
  int opaque = 0;
  for (int i = 0; i < total; i++) {
    if (data.getUint8(i * 4 + 3) > 0) opaque++;
  }
  return opaque / total;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Directory outDir = Directory('build/tryon_renders');
  late Directory tmp;
  late String normTopPath; // 归一化上装图（52×68cm 比例）
  late String rawTopPath; // 紧裁原图上装（同比例）
  late String rawBottomPath; // 牛仔裤（40×100cm 比例）
  late String rawOuterPath; // 大衣（58×95cm 比例）
  late String rawShoePath;
  late String rawHatPath;
  late String rawBeltPath;

  final UserProfile profile = UserProfile.initial();

  String p(String name) => '${tmp.path}${Platform.pathSeparator}$name';

  setUpAll(() {
    // 清空历史产物：编号曾调整过，残留的旧 PNG 会与本次结果混淆、误导验收。
    if (outDir.existsSync()) {
      for (final FileSystemEntity e in outDir.listSync()) {
        if (e is File && e.path.endsWith('.png')) e.deleteSync();
      }
    }
    outDir.createSync(recursive: true);
    tmp = Directory.systemTemp.createTempSync('styleme_render_');
    normTopPath = p('norm_top.png');
    rawTopPath = p('raw_top.png');
    rawBottomPath = p('raw_bottom.png');
    rawOuterPath = p('raw_outer.png');
    rawShoePath = p('raw_shoe.png');
    rawHatPath = p('raw_hat.png');
    rawBeltPath = p('raw_belt.png');

    File(normTopPath).writeAsBytesSync(normalizedGarmentPng());
    File(rawTopPath).writeAsBytesSync(rawGarmentPng(_kMarkR, _kMarkG, _kMarkB));
    File(rawBottomPath).writeAsBytesSync(
      rawGarmentPng(63, 63, 70, wCm: 40, hCm: 100),
    );
    File(rawOuterPath).writeAsBytesSync(
      rawGarmentPng(194, 75, 75, wCm: 58, hCm: 95),
    );
    File(rawShoePath).writeAsBytesSync(
      rawGarmentPng(47, 47, 53, wCm: 26, hCm: 16),
    );
    File(rawHatPath).writeAsBytesSync(
      rawGarmentPng(139, 92, 246, wCm: 22, hCm: 16),
    );
    File(rawBeltPath).writeAsBytesSync(
      rawGarmentPng(124, 90, 46, wCm: 60, hCm: 16),
    );
  });

  tearDownAll(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<ui.Image> render({
    double height = 165,
    List<GarmentLayer> layers = const <GarmentLayer>[],
    bool guides = false,
  }) =>
      renderTryOnImage(
        heightCm: height,
        size: kCanvas,
        profile: profile,
        layers: layers,
        showGuides: guides,
      );

  Future<void> write(String name, ui.Image image) async {
    final ByteData? png =
        await image.toByteData(format: ui.ImageByteFormat.png);
    File('${outDir.path}${Platform.pathSeparator}$name')
        .writeAsBytesSync(png!.buffer.asUint8List());
  }

  /// 一套典型搭配：牛仔裤 + 衬衫 + 大衣 + 鞋 + 帽 + 腰带（全部用紧裁原图）。
  List<GarmentLayer> outfit() => <GarmentLayer>[
        GarmentLayer(
          type: FitGarmentType.pant,
          lengthCm: 100,
          widthCm: 40,
          category: 'bottom',
          subcategory: '牛仔裤',
          imagePath: rawBottomPath,
          fallbackColor: const Color(0xFF3F3F46),
        ),
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 68,
          widthCm: 52,
          category: 'top',
          subcategory: '衬衫',
          imagePath: rawTopPath,
          fallbackColor: const Color(0xFF4A7FD4),
        ),
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 95,
          widthCm: 58,
          category: 'outer',
          subcategory: '大衣',
          imagePath: rawOuterPath,
          fallbackColor: const Color(0xFFC24B4B),
        ),
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 0,
          widthCm: 0,
          category: 'shoes',
          imagePath: rawShoePath,
          fallbackColor: const Color(0xFF2F2F35),
        ),
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 0,
          widthCm: 0,
          category: 'accessory',
          subcategory: 'hat',
          imagePath: rawHatPath,
          fallbackColor: const Color(0xFF8B5CF6),
        ),
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 0,
          widthCm: 0,
          category: 'accessory',
          subcategory: 'belt',
          imagePath: rawBeltPath,
          fallbackColor: const Color(0xFF7C5A2E),
        ),
      ];

  group('渲染产物出图', () {
    test('人体轮廓（含辅助线）可离屏渲染并落盘', () async {
      final ui.Image image = await render(guides: true);
      expect(image.width, kCanvas.width.round());
      expect(image.height, kCanvas.height.round());
      expect(await opaqueRatio(image), greaterThan(0.05), reason: '轮廓应占据可观面积');
      await write('01_silhouette_165.png', image);
      image.dispose();
    });

    test('完整搭配（含鞋与配饰）可渲染并落盘', () async {
      final ui.Image image = await render(layers: outfit());
      expect(await opaqueRatio(image), greaterThan(0.1));
      await write('02_outfit_165.png', image);
      image.dispose();
    });

    test('完整搭配 + 辅助线（便于核对落位）', () async {
      final ui.Image image = await render(layers: outfit(), guides: true);
      await write('03_outfit_165_guides.png', image);
      image.dispose();
    });

    test('同一搭配在 155 / 190cm 下各出一张（衣长相对比例对比）', () async {
      final ui.Image short = await render(height: 155, layers: outfit());
      final ui.Image tall = await render(height: 190, layers: outfit());
      await write('04_outfit_155.png', short);
      await write('05_outfit_190.png', tall);
      short.dispose();
      tall.dispose();
    });

    test('仅上装（归一化图）近景，便于观察贴图边缘', () async {
      final ui.Image image = await render(
        layers: <GarmentLayer>[
          GarmentLayer(
            type: FitGarmentType.top,
            lengthCm: 68,
            widthCm: 52,
            category: 'top',
            subcategory: '衬衫',
            imagePath: normTopPath,
            isNormalized: true,
            fallbackColor: const Color(0xFF4A7FD4),
          ),
        ],
      );
      await write('06_single_top_normalized.png', image);
      image.dispose();
    });

    test('无图（色块兜底）也能出图，且不遮挡人体轮廓', () async {
      final ui.Image image = await render(
        layers: <GarmentLayer>[
          GarmentLayer(
            type: FitGarmentType.pant,
            lengthCm: 100,
            widthCm: 40,
            category: 'bottom',
            subcategory: '牛仔裤',
            fallbackColor: const Color(0xFF3F3F46),
          ),
          GarmentLayer(
            type: FitGarmentType.top,
            lengthCm: 68,
            widthCm: 52,
            category: 'top',
            subcategory: '衬衫',
            fallbackColor: const Color(0xFF4A7FD4),
          ),
        ],
      );
      expect(await opaqueRatio(image), greaterThan(0.1));
      await write('07_fallback_blocks.png', image);
      image.dispose();
    });
  });

  group('像素级验证：归一化贴图覆盖率补偿', () {
    GarmentLayer topLayer({required String path, required bool normalized}) =>
        GarmentLayer(
          type: FitGarmentType.top,
          lengthCm: 68,
          widthCm: 52,
          category: 'top',
          subcategory: '衬衫',
          imagePath: path,
          isNormalized: normalized,
        );

    test('归一化图(isNormalized=true) 与 紧裁原图 主体尺寸一致 → 补偿正确', () async {
      final ui.Image raw = await render(
        layers: <GarmentLayer>[topLayer(path: rawTopPath, normalized: false)],
      );
      final ui.Image norm = await render(
        layers: <GarmentLayer>[topLayer(path: normTopPath, normalized: true)],
      );

      final Rect? rawBox = await markBBox(raw);
      final Rect? normBox = await markBBox(norm);
      expect(rawBox, isNotNull, reason: '紧裁原图渲染应能找到标记色');
      expect(normBox, isNotNull, reason: '归一化图渲染应能找到标记色');

      // 主体像素尺寸必须一致（容差 4px 由抗锯齿与取整造成）。
      expect(normBox!.height, closeTo(rawBox!.height, 4.0),
          reason: '补偿后归一化图主体高度应等于紧裁原图');
      expect(normBox.width, closeTo(rawBox.width, 4.0),
          reason: '补偿后归一化图主体宽度应等于紧裁原图');

      await write('08_norm_compensated.png', norm);
      await write('09_raw_reference.png', raw);
      raw.dispose();
      norm.dispose();
    });

    test('归一化图误标为 isNormalized=false → 主体明显缩小（锁死条件补偿）', () async {
      final ui.Image reference = await render(
        layers: <GarmentLayer>[topLayer(path: rawTopPath, normalized: false)],
      );
      final ui.Image mismatch = await render(
        layers: <GarmentLayer>[topLayer(path: normTopPath, normalized: false)],
      );

      final Rect referenceBox = (await markBBox(reference))!;
      final Rect mismatchBox = (await markBBox(mismatch))!;

      expect(
        mismatchBox.height,
        lessThan(referenceBox.height * 0.7),
        reason: '漏标归一化标志会让主体明显偏小 —— 这正是必须条件补偿的原因',
      );

      await write('10_norm_mismatched.png', mismatch);
      reference.dispose();
      mismatch.dispose();
    });

    test('原始照片按真实占地渲染：上装宽度不超过 52cm 对应像素', () async {
      final ui.Image raw = await render(
        layers: <GarmentLayer>[topLayer(path: rawTopPath, normalized: false)],
      );
      final Rect box = (await markBBox(raw))!;
      final BodyGeometry geo = BodyGeometry.fit(
        BodyMetrics.fromProfile(profile, heightCm: 165),
        kCanvas,
      );
      // 宽度受真实衣宽约束（容差 4px）。
      expect(box.width, lessThanOrEqualTo(geo.len(52) + 4));
      // 高度接近真实衣长。
      expect(box.height, closeTo(geo.len(68), 6.0));
      // 顶边落在 HPS 附近。
      expect(box.top, closeTo(geo.hpsY, 6.0));
      raw.dispose();
    });
  });
}
