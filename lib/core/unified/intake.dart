/// 零录入建档：一张照片 → 端侧自动识主色与粗分类 → 本机衣橱 → 右上角小数字。
///
/// 纯 Dart 实现（package:image 跨手机 / 桌面 / Web），不给用户弹任何表单。
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'platform.dart';
import 'slot.dart';
import 'wardrobe_draft.dart';

/// 粗色系（对 50–00 后用户，米/白/浅灰不必死磕精确色号）。
class ColorGuess {
  const ColorGuess(this.name, this.hex);

  final String name;
  final String hex;
}

const List<ColorGuess> kCoarsePalette = [
  ColorGuess('黑', '#222222'),
  ColorGuess('白', '#F5F5F3'),
  ColorGuess('灰', '#9A9A9A'),
  ColorGuess('米', '#E8DFD0'),
  ColorGuess('红', '#C0392B'),
  ColorGuess('粉', '#E89AB0'),
  ColorGuess('橙', '#D97A45'),
  ColorGuess('黄', '#E8C65A'),
  ColorGuess('绿', '#5E9A6B'),
  ColorGuess('蓝', '#3B628F'),
  ColorGuess('紫', '#8B6BB0'),
  ColorGuess('棕', '#8B5A3C'),
];

/// 取中心区域均色并映射到粗色系，避免杂物背景干扰。
ColorGuess dominantColorOf(img.Image image) {
  final x0 = (image.width * 0.25).round();
  final x1 = (image.width * 0.75).round().clamp(x0 + 1, image.width);
  final y0 = (image.height * 0.2).round();
  final y1 = (image.height * 0.8).round().clamp(y0 + 1, image.height);
  double r = 0, g = 0, b = 0;
  int count = 0;
  for (int y = y0; y < y1; y += 2) {
    for (int x = x0; x < x1; x += 2) {
      final p = image.getPixel(x, y);
      r += p.r.toDouble();
      g += p.g.toDouble();
      b += p.b.toDouble();
      count++;
    }
  }
  if (count == 0) return kCoarsePalette[3];
  r /= count;
  g /= count;
  b /= count;
  ColorGuess best = kCoarsePalette[3];
  double bestDist = double.infinity;
  for (final c in kCoarsePalette) {
    final int v = int.parse(c.hex.substring(1), radix: 16);
    final dr = r - ((v >> 16) & 0xFF);
    final dg = g - ((v >> 8) & 0xFF);
    final db = b - (v & 0xFF);
    final d = dr * dr + dg * dg + db * db;
    if (d < bestDist) {
      bestDist = d;
      best = c;
    }
  }
  return best;
}

/// 拍照建档服务：端侧识色 → 本地保存 → 返回刷新后的小数字。
class WardrobeIntakeService {
  WardrobeIntakeService({UnifiedPlatformPort? port})
      : port = port ?? unifiedPlatform;

  final UnifiedPlatformPort port;

  Future<WardrobeDraft?> capture({String category = 'top'}) async {
    final draft = await captureDraft(category: category);
    if (draft == null) return null;
    await saveDraft(draft);
    return draft;
  }

  /// 只选图并端侧识色，不落库；供 UI 做「对 / 改一个词」的轻确认。
  Future<WardrobeDraft?> captureDraft({String category = 'top'}) async {
    final bytes = await port.pickImageBytes();
    if (bytes == null || bytes.isEmpty) return null;
    final decoded = img.decodeImage(Uint8List.fromList(bytes));
    final color = decoded == null ? kCoarsePalette[3] : dominantColorOf(decoded);
    return WardrobeDraft(
      name: '${color.name}单品',
      category: category,
      color: color.name,
      colorHex: color.hex,
      imageBytes: bytes,
    );
  }

  Future<void> saveDraft(WardrobeDraft draft) =>
      port.saveWardrobeItem(draft);

  Future<Map<OutfitSlot, int>> counts() =>
      port.createCountSource().countsBySlot();
}
