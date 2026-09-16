import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'constants.dart';

/// 图片处理封装（仅本地沙盒，无任何网络请求）。
///
/// 统一收口衣橱图片的保存、压缩、缩略图生成、圆角处理与删除。源图片仅从
/// 相册/相机获取后写入应用沙盒，绝不离开设备。
///
/// **性能设计**：
/// - 原图超过 2MB 时先压缩（最长边 1600px + JPEG q85）再落盘；
/// - 缩略图按分类居中裁剪为 1:1 / 3:4 并缩放到 400px 以内；
/// - 所有**解码 / 缩放 / 编码**等 CPU 密集操作均放在**后台 isolate** 执行
///   （[Isolate.run]），避免阻塞 UI 线程导致列表滚动 / 推荐卡顿；
/// - 配合 UI 层 `cacheWidth` 解码降采样，进一步降低内存占用，避免低端机 OOM。
class ImageProcessor {
  ImageProcessor._();

  static final ImageProcessor instance = ImageProcessor._();

  final Uuid _uuid = const Uuid();

  /// 沙盒根目录覆盖（单元测试注入临时目录用）；null 时使用
  /// [getApplicationDocumentsDirectory]（生产路径）。
  static Future<Directory> Function()? baseDirOverride;

  /// 原图大小阈值：超过 2MB 先压缩再保存。
  static const int kMaxOriginalBytes = 2 * 1024 * 1024;

  /// 压缩时最长边限制（保留足够细节用于后续裁剪）。
  static const int kMaxOriginalDimension = 1600;

  /// 1:1 缩略图边长。
  static const int kThumbSizeSquare = 400;

  /// 3:4 缩略图宽高。
  static const int kThumbWidthPortrait = 300;
  static const int kThumbHeightPortrait = 400;

  Future<Directory> _baseDir() async {
    if (baseDirOverride != null) return baseDirOverride!();
    return getApplicationDocumentsDirectory();
  }

  Future<Directory> _ensureDir(String name) async {
    final Directory base = await _baseDir();
    final Directory dir = Directory(p.join(base.path, name));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  // -------------------- 原图保存（含压缩） --------------------

  /// 保存原图到沙盒 [kWardrobeImagesDir]（文件名 UUID），返回保存后路径。
  ///
  /// - 文件超过 2MB：**解码 / 缩放 / 编码**在后台 isolate 完成（不阻塞 UI），
  ///   最长边 1600px + JPEG q85；
  /// - 未超阈值：主线程直接文件拷贝（极轻量，保留原始格式与质量）。
  /// - 解码失败时回退为原样复制，不因压缩失败丢图。
  Future<String> saveImage(File image) async {
    final int size = await image.length();
    final String base = _uuid.v4();

    if (size > kMaxOriginalBytes) {
      final Uint8List bytes = await image.readAsBytes();
      final Directory dir = await _ensureDir(kWardrobeImagesDir);
      final String outName = '$base.jpg';
      // 后台 isolate 执行解码 + 缩放 + 编码，返回落盘路径。
      return compute<_SaveMsg, String>(
        _saveImageLargeInIsolate,
        (
          bytes: bytes,
          outDir: dir.path,
          outName: outName,
          maxDimension: kMaxOriginalDimension,
          quality: 85,
        ),
      );
    }

    // 小图或解码失败：原样复制，保留扩展名（主线程文件拷贝，开销极低）。
    final String ext = p.extension(image.path).toLowerCase();
    final Directory dir = await _ensureDir(kWardrobeImagesDir);
    final File out = File(p.join(dir.path, '$base$ext'));
    await image.copy(out.path);
    return out.path;
  }

  // -------------------- 缩略图生成（居中裁剪） --------------------

  /// 生成缩略图到沙盒 [kWardrobeThumbsDir]（文件名 UUID），返回缩略图路径。
  ///
  /// 根据 [category] 决定裁剪比例（衣物类竖版 3:4，鞋履/配饰 1:1），
  /// 均**居中裁剪**后等比缩放到 400px 以内，JPEG q82。整个解码/裁剪/编码过程
  /// 在后台 isolate 执行，避免列表批量生成缩略图时卡顿。
  /// 解码失败返回空串（调用方回退显示原图）。
  Future<String> generateThumbnail(
    String imagePath, {
    String category = '',
  }) async {
    final File srcFile = File(imagePath);
    if (!await srcFile.exists()) return '';
    final Uint8List bytes = await srcFile.readAsBytes();
    final Directory dir = await _ensureDir(kWardrobeThumbsDir);
    final String outName = '${_uuid.v4()}_thumb.jpg';

    final bool portrait = category == 'top' ||
        category == 'bottom' ||
        category == 'outer';
    final int w = portrait ? kThumbWidthPortrait : kThumbSizeSquare;
    final int h = portrait ? kThumbHeightPortrait : kThumbSizeSquare;

    return compute<_ThumbMsg, String>(
      _thumbnailInIsolate,
      (
        bytes: bytes,
        category: category,
        outDir: dir.path,
        outName: outName,
        width: w,
        height: h,
        quality: 82,
      ),
    );
  }

  // -------------------- 组合便捷方法 --------------------

  /// 组合便捷：保存原图 + 按分类生成缩略图，返回 (原图路径, 缩略图路径)。
  Future<(String, String)> saveItemImage(
    File source, {
    String category = '',
  }) async {
    final String imagePath = await saveImage(source);
    final String thumbPath =
        await generateThumbnail(imagePath, category: category);
    return (imagePath, thumbPath);
  }

  // -------------------- 家具照片 --------------------

  /// 保存家具照片到沙盒 [kStoragePhotosDir]（文件名 UUID）。
  ///
  /// 复用 [saveImage] 的压缩策略（>2MB 自动压缩到最长边 1600px），
  /// 仅本地落盘，供分区标注与位置指引图片化使用。
  Future<String> saveFurniturePhoto(File source) async {
    final int size = await source.length();
    final String base = _uuid.v4();
    if (size > kMaxOriginalBytes) {
      final Uint8List bytes = await source.readAsBytes();
      final Directory dir = await _ensureDir(kStoragePhotosDir);
      final String outName = '$base.jpg';
      return compute<_SaveMsg, String>(
        _saveImageLargeInIsolate,
        (
          bytes: bytes,
          outDir: dir.path,
          outName: outName,
          maxDimension: kMaxOriginalDimension,
          quality: 85,
        ),
      );
    }
    final String ext = p.extension(source.path).toLowerCase();
    final Directory dir = await _ensureDir(kStoragePhotosDir);
    final File out = File(p.join(dir.path, '$base$ext'));
    await source.copy(out.path);
    return out.path;
  }

  /// 删除家具照片（标注/删除家具时清理沙盒文件）。
  Future<void> deleteFurniturePhoto(String? photoPath) async {
    if (photoPath == null || photoPath.isEmpty) return;
    final File f = File(photoPath);
    if (await f.exists()) await f.delete();
  }

  // -------------------- 圆角处理（可选） --------------------

  /// 圆角处理：将图片四角裁剪为 [radius] 圆角，输出 PNG 文件（保留透明通道）。
  ///
  /// 解码 + 逐像素处理均在后台 isolate 完成，输入过大时先缩放到最长边 400px
  /// 再处理，控制耗时与内存。返回新文件路径；解码失败时原样返回输入文件。
  Future<File> applyRoundedCorners(File image, double radius) async {
    final Uint8List bytes = await image.readAsBytes();
    final Directory dir = await _ensureDir(kWardrobeImagesDir);
    final String outPath = p.join(dir.path, '${_uuid.v4()}_rounded.png');

    final String result = await compute<_RoundedMsg, String>(
      _roundedInIsolate,
      (
        bytes: bytes,
        inPath: image.path,
        outPath: outPath,
        radius: radius,
        max: kThumbSizeSquare,
      ),
    );
    return File(result);
  }

  // -------------------- 删除 --------------------

  /// 删除单品相关的本地图片（原图 + 缩略图）。
  Future<void> deleteItemImages(String? imagePath, String? thumbPath) async {
    if (imagePath != null && imagePath.isNotEmpty) {
      final File f = File(imagePath);
      if (await f.exists()) await f.delete();
    }
    if (thumbPath != null && thumbPath.isNotEmpty) {
      final File f = File(thumbPath);
      if (await f.exists()) await f.delete();
    }
  }
}

// ==================== isolate 内执行（顶层静态，可 sendable） ====================

/// 大图压缩消息（记录类型，跨 isolate 可序列化）。
typedef _SaveMsg = ({
  Uint8List bytes,
  String outDir,
  String outName,
  int maxDimension,
  int quality,
});

/// 缩略图生成消息。
typedef _ThumbMsg = ({
  Uint8List bytes,
  String category,
  String outDir,
  String outName,
  int width,
  int height,
  int quality,
});

/// 圆角处理消息。
typedef _RoundedMsg = ({
  Uint8List bytes,
  String inPath,
  String outPath,
  double radius,
  int max,
});

/// 按最长边缩放（保持纵横比）。
img.Image _resizeLongest(img.Image src, int max) {
  if (src.width >= src.height) return img.copyResize(src, width: max);
  return img.copyResize(src, height: max);
}

/// 居中裁剪为 [ratioW]:[ratioH] 比例（多出的部分从两侧均分裁掉）。
img.Image _centerCrop(img.Image src, int ratioW, int ratioH) {
  final double target = ratioW / ratioH;
  final double actual = src.width / src.height;
  if (actual > target) {
    final int newW = (src.height * target).round();
    final int x = (src.width - newW) ~/ 2;
    return img.copyCrop(src, x: x, y: 0, width: newW, height: src.height);
  }
  final int newH = (src.width / target).round();
  final int y = (src.height - newH) ~/ 2;
  return img.copyCrop(src, x: 0, y: y, width: src.width, height: newH);
}

/// 判断像素是否落在四角圆角裁剪区（仅四角）。
bool _inCorner(int x, int y, int w, int h, int r) {
  if (r <= 0) return false;
  if (x < r && y < r) {
    return (x - r) * (x - r) + (y - r) * (y - r) > r * r;
  }
  if (x >= w - r && y < r) {
    final int cx = w - r;
    return (x - cx) * (x - cx) + (y - r) * (y - r) > r * r;
  }
  if (x < r && y >= h - r) {
    final int cy = h - r;
    return (x - r) * (x - r) + (y - cy) * (y - cy) > r * r;
  }
  if (x >= w - r && y >= h - r) {
    final int cx = w - r;
    final int cy = h - r;
    return (x - cx) * (x - cx) + (y - cy) * (y - cy) > r * r;
  }
  return false;
}

/// isolate 内：解码 + 缩放 + 编码大图为 JPEG 并落盘，返回路径。
///
/// 解码失败时回退为原样写入字节（保证不丢图）。
String _saveImageLargeInIsolate(_SaveMsg msg) {
  final img.Image? decoded = img.decodeImage(msg.bytes);
  final File out = File(p.join(msg.outDir, msg.outName));
  if (decoded == null) {
    out.writeAsBytesSync(msg.bytes);
    return out.path;
  }
  final img.Image resized = _resizeLongest(decoded, msg.maxDimension);
  out.writeAsBytesSync(img.encodeJpg(resized, quality: msg.quality));
  return out.path;
}

/// isolate 内：解码 + 居中裁剪 + 缩放为缩略图并落盘，返回路径；解码失败返回空串。
String _thumbnailInIsolate(_ThumbMsg msg) {
  final img.Image? decoded = img.decodeImage(msg.bytes);
  if (decoded == null) return '';
  final bool portrait = msg.category == 'top' ||
      msg.category == 'bottom' ||
      msg.category == 'outer';
  final img.Image thumb = portrait
      ? img.copyResize(
          _centerCrop(decoded, 3, 4),
          width: msg.width,
          height: msg.height,
        )
      : img.copyResize(
          _centerCrop(decoded, 1, 1),
          width: msg.width,
          height: msg.height,
        );
  final File out = File(p.join(msg.outDir, msg.outName));
  out.writeAsBytesSync(img.encodeJpg(thumb, quality: msg.quality));
  return out.path;
}

/// isolate 内：解码 + 圆角处理 + 编码 PNG 并落盘，返回路径；解码失败返回原路径。
String _roundedInIsolate(_RoundedMsg msg) {
  final img.Image? decoded = img.decodeImage(msg.bytes);
  if (decoded == null) return msg.inPath; // 解码失败兜底原图

  final img.Image small = _resizeLongest(decoded, msg.max);
  final int r = msg.radius.round().clamp(0, small.width ~/ 2);
  // 显式构建 4 通道（RGBA）图像，四角 alpha 置 0，保证 PNG 保留透明圆角。
  final img.Image out = img.Image(
    width: small.width,
    height: small.height,
    numChannels: 4,
  );
  for (int y = 0; y < small.height; y++) {
    for (int x = 0; x < small.width; x++) {
      final img.Pixel px = small.getPixel(x, y);
      final bool transparent =
          r > 0 && _inCorner(x, y, small.width, small.height, r);
      out.setPixelRgba(x, y, px.r, px.g, px.b, transparent ? 0 : 255);
    }
  }
  final File outFile = File(msg.outPath);
  outFile.writeAsBytesSync(img.encodePng(out));
  return outFile.path;
}
