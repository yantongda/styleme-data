import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'garment_keypoints.dart';
import 'image_segmentation_service.dart';
import 'perspective_correction.dart';

/// 标准化输出画布宽度（px）。
const int kGarmentStdWidth = 800;

/// 标准化输出画布高度（px）。
const int kGarmentStdHeight = 1066;

/// 服装标准化结果。
class GarmentStandardizationResult {
  /// 标准化图路径（[kGarmentStdWidth]×[kGarmentStdHeight] 透明背景 PNG；
  /// 解码失败时回退原图路径）。
  final String standardizedImagePath;

  /// 衣物骨架（相对标准化图的归一化关键点，含 hasSleeves 判定）；
  /// 提取失败为 null，调用方回退整图缩放。
  final GarmentSkeleton? skeleton;

  /// 去背是否使用真实神经网络后端。
  final bool usedNativeModel;

  const GarmentStandardizationResult({
    required this.standardizedImagePath,
    this.skeleton,
    this.usedNativeModel = false,
  });

  /// 是否拿到了可用骨架（试穿预览据此启用 POSE 网格变形）。
  bool get hasSkeleton => skeleton != null;
}

/// 服装标准化服务：把随手拍的衣物照片统一为标准画布上的
/// 「正面平铺、透明背景」图，并提取衣物骨架。
///
/// 产出供两处消费：
/// - 衣橱统一展示（`wardrobe_items.standardized_image_path`）；
/// - 试穿预览 POSE 网格变形（[GarmentSkeleton.torsoAnchors] 为源控制点，
///   `pose_anchors.dart` 为目标锚点，`mesh_warp.dart` 执行变形）。
///
/// 全流程纯本地计算（透明去背 → 外接矩形拉正 → 轻微白平衡 → 骨架提取），零网络。
class GarmentStandardizer {
  GarmentStandardizer._();

  static final GarmentStandardizer instance = GarmentStandardizer._();

  /// 把一张衣物照片标准化为 [kGarmentStdWidth]×[kGarmentStdHeight] 透明背景图。
  ///
  /// [outDir]：落盘目录；null 时与输入图同目录。输出文件名为
  /// `<原名>_standardized.png`（与去背中间产物 `_nobg.png` 区分）。
  ///
  /// 每一步失败都**降级继续**而不抛异常——录入流程绝不因标准化卡死：
  /// - 去背失败 → 用原图继续（要求原图本身带透明背景，否则掩码为全前景）；
  /// - 无前景 / 拉正失败 → 整体缩放到标准画布；
  /// - 全部失败 → 返回原图路径 + null 骨架（试穿预览回退整图缩放）。
  Future<GarmentStandardizationResult> standardize(
    File image, {
    Directory? outDir,
  }) async {
    final Directory dir = outDir ?? image.parent;
    final String base = _baseName(image.path);
    final String outPath =
        '${dir.path}/${base}_standardized.png';

    // 0) 解码原图（同时作为后续各步的兜底位图）。
    img.Image? src;
    try {
      final Uint8List bytes = await image.readAsBytes();
      src = img.decodeImage(bytes)?.convert(numChannels: 4);
    } catch (_) {
      src = null;
    }
    if (src == null) {
      return GarmentStandardizationResult(standardizedImagePath: image.path);
    }

    // 1) 透明去背。
    SegmentationResult seg;
    try {
      seg = await ImageSegmentationService.instance.removeBackground(
        image,
        fill: BackgroundFill.transparent,
      );
    } catch (_) {
      seg = SegmentationResult(outputPath: image.path);
    }

    img.Image working = _decode(seg.outputPath) ?? src;

    // 2) 前景外接矩形拉正到标准画布（整件衣物——含外展的袖子——零裁剪；
    //    平铺正视照片下等价于「去边 + 归一化位置与比例」）。
    working = _straighten(working);

    // 3) 轻微白平衡（仅前景，±10% 增益）统一光照，不改变衣物真实色相。
    working = _whiteBalance(working);

    // 4) 在标准画布上提取骨架（坐标即最终存储值，maskWidth/Height=标准画布）。
    final GarmentSkeleton? skeleton = _extractSkeleton(working);

    // 5) 落盘。
    try {
      File(outPath).writeAsBytesSync(img.encodePng(working));
    } catch (_) {
      // 落盘失败：退回去背图（仍可用），骨架照常返回。
      return GarmentStandardizationResult(
        standardizedImagePath: seg.outputPath,
        skeleton: skeleton,
        usedNativeModel: seg.usedNativeModel,
      );
    }
    return GarmentStandardizationResult(
      standardizedImagePath: outPath,
      skeleton: skeleton,
      usedNativeModel: seg.usedNativeModel,
    );
  }

  /// 拉正到标准画布：前景外接矩形 → 整幅画布。
  ///
  /// 用**外接矩形**而非骨架四角：外接矩形保证外展袖子等"超出躯干对角四边形"
  /// 的部分不被透视裁剪；正视平铺照片下二者等价，斜拍仅损失少量透视校正收益。
  img.Image _straighten(img.Image src) {
    final Uint8List mask = maskFromAlpha(src);
    final ({int minX, int minY, int maxX, int maxY})? bbox =
        _foregroundBBox(mask, src.width, src.height);
    if (bbox == null) return _scaledToStd(src);
    return warpQuadToRect(
      src,
      <Keypoint>[
        Keypoint(bbox.minX.toDouble(), bbox.minY.toDouble()),
        Keypoint(bbox.maxX.toDouble(), bbox.minY.toDouble()),
        Keypoint(bbox.maxX.toDouble(), bbox.maxY.toDouble()),
        Keypoint(bbox.minX.toDouble(), bbox.maxY.toDouble()),
      ],
      outWidth: kGarmentStdWidth,
      outHeight: kGarmentStdHeight,
    );
  }

  img.Image _scaledToStd(img.Image src) => img
      .copyResize(
        src,
        width: kGarmentStdWidth,
        height: kGarmentStdHeight,
        interpolation: img.Interpolation.linear,
      )
      .convert(numChannels: 4);

  GarmentSkeleton? _extractSkeleton(img.Image image) {
    try {
      final Uint8List mask = maskFromAlpha(image);
      return extractGarmentKeypoints(mask, image.width, image.height);
    } catch (_) {
      return null;
    }
  }

  img.Image? _decode(String path) {
    try {
      final File f = File(path);
      if (!f.existsSync()) return null;
      return img.decodeImage(f.readAsBytesSync())?.convert(numChannels: 4);
    } catch (_) {
      return null;
    }
  }

  /// 前景外接矩形（含端点）；无前景返回 null。
  ({int minX, int minY, int maxX, int maxY})? _foregroundBBox(
    Uint8List mask,
    int width,
    int height,
  ) {
    int minX = -1, minY = -1, maxX = -1, maxY = -1;
    for (int y = 0; y < height; y++) {
      final int rowBase = y * width;
      for (int x = 0; x < width; x++) {
        if (mask[rowBase + x] == 0) continue;
        if (minX < 0 || x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (minY < 0) minY = y;
        maxY = y;
      }
    }
    if (minX < 0) return null;
    return (minX: minX, minY: minY, maxX: maxX, maxY: maxY);
  }

  /// 轻微白平衡：以绿色通道均值为基准，对 R/B 通道施加 ±10% 上限的增益，
  /// 让不同光源下拍出的衣物亮度趋于一致；透明像素保持透明。
  img.Image _whiteBalance(img.Image src) {
    int sr = 0, sg = 0, sb = 0, n = 0;
    for (int y = 0; y < src.height; y++) {
      for (int x = 0; x < src.width; x++) {
        final img.Pixel p = src.getPixel(x, y);
        if (p.a.toInt() <= 8) continue;
        sr += p.r.toInt();
        sg += p.g.toInt();
        sb += p.b.toInt();
        n++;
      }
    }
    if (n == 0) return src;
    final double mr = sr / n, mg = sg / n, mb = sb / n;
    final double gr = (mr <= 0) ? 1.0 : (mg / mr).clamp(0.9, 1.1);
    final double gb = (mb <= 0) ? 1.0 : (mg / mb).clamp(0.9, 1.1);
    if (gr == 1.0 && gb == 1.0) return src;

    final img.Image out = img.Image(
      width: src.width,
      height: src.height,
      numChannels: 4,
    );
    for (int y = 0; y < src.height; y++) {
      for (int x = 0; x < src.width; x++) {
        final img.Pixel p = src.getPixel(x, y);
        if (p.a.toInt() <= 8) {
          out.setPixelRgba(x, y, 0, 0, 0, 0);
          continue;
        }
        out.setPixelRgba(
          x,
          y,
          (p.r * gr).round().clamp(0, 255),
          p.g.toInt(),
          (p.b * gb).round().clamp(0, 255),
          p.a.toInt(),
        );
      }
    }
    return out;
  }

  /// 去扩展名的文件名（兼容 / 与 \ 两种分隔符）。
  String _baseName(String path) {
    final String file = path.split(RegExp(r'[/\\]')).last;
    final int dot = file.lastIndexOf('.');
    return dot > 0 ? file.substring(0, dot) : file;
  }
}
