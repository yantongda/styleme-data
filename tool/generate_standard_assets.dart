// 标准图册预置资源生成脚本（开发期运行一次，产物提交进仓库）。
//
// 运行：dart run tool/generate_standard_assets.dart
// 输出：assets/standard_library/ 下 PNG（模特模板 / 5 类标准单品参考图 /
//       3 张示例搭配图）。
//
// 说明：当前离线环境无真实模特照片版权资源，本脚本用 image 包以程序化
// 方式生成「示意图」级资源（人体剪影 + 单品色块），仅用于本地功能演示与
// 参考；后续可替换为真实拍摄素材（保持文件名不变即可无缝升级）。
// 隐私：资源仅打包进 App 本地使用，无任何网络上传。

import 'dart:io';

import 'package:image/image.dart' as img;

/// 输出目录（相对项目根）。
const String _outDir = 'assets/standard_library';

/// 人体剪影主色（中性灰，避免肤色争议）。
final img.Color _body = img.ColorRgba8(216, 216, 216, 255);
final img.Color _bodyEdge = img.ColorRgba8(158, 158, 158, 255);

/// 标准单品参考图配色（分类 -> 主色）。
const Map<String, (int, int, int)> _itemColors = <String, (int, int, int)>{
  'top': (30, 136, 229), // 蓝 T 恤
  'bottom': (26, 35, 126), // 藏蓝裤子
  'outer': (27, 94, 32), // 墨绿外套
  'shoes': (121, 85, 72), // 棕色鞋
  'accessory': (229, 57, 53), // 红色包
};

/// 示例搭配图配色（3 套：上装 / 下装 / 鞋）。
const List<(int, int, int, int, int, int)> _demoPalettes =
    <(int, int, int, int, int, int)>[
  (30, 136, 229, 26, 35, 126), // 蓝T + 藏蓝裤
  (229, 57, 53, 33, 33, 33), // 红T + 黑裤
  (67, 160, 71, 245, 245, 220), // 绿T + 米裤
];

void main() {
  final Directory dir = Directory(_outDir);
  dir.createSync(recursive: true);

  final List<String> written = <String>[];
  void save(String name, img.Image image) {
    final File f = File('${dir.path}/$name');
    f.writeAsBytesSync(img.encodePng(image));
    written.add(f.path);
    stdout.writeln('  -> ${f.path} (${f.lengthSync()} bytes)');
  }

  stdout.writeln('Generating standard library assets...');
  save('model_template.png', _modelTemplate());
  for (final MapEntry<String, (int, int, int)> e in _itemColors.entries) {
    save('item_${e.key}.png', _itemImage(e.key, e.value));
  }
  for (int i = 0; i < _demoPalettes.length; i++) {
    save('outfit_demo_${i + 1}.png', _demoImage(_demoPalettes[i]));
  }
  stdout.writeln('Done: ${written.length} files.');
}

/// 新建透明 RGBA 画布。
img.Image _canvas(int w, int h) =>
    img.Image(width: w, height: h, numChannels: 4);

/// 在画布上画「描边 + 填充」的人体剪影（先深灰放大一圈，再浅灰覆盖）。
void _drawBody(img.Image im, {bool edge = true}) {
  void rect(int x1, int y1, int x2, int y2, img.Color c) =>
      img.fillRect(im, x1: x1, y1: y1, x2: x2, y2: y2, color: c);
  void circle(int x, int y, int r, img.Color c) =>
      img.fillCircle(im, x: x, y: y, radius: r, color: c);

  // 若需要描边：整体外扩一圈深灰。
  if (edge) {
    // 头 + 身体各部外扩 4px。
    const int e = 4;
    circle(300, 120, 55 + e, _bodyEdge);
    rect(281 - e, 171 - e, 319 + e, 199 + e, _bodyEdge);
    rect(226 - e, 191 - e, 374 + e, 324 + e, _bodyEdge);
    rect(246 - e, 296 - e, 354 + e, 424 + e, _bodyEdge);
    rect(201 - e, 196 - e, 244 + e, 334 + e, _bodyEdge);
    rect(356 - e, 196 - e, 399 + e, 334 + e, _bodyEdge);
    rect(251 - e, 416 - e, 349 + e, 704 + e, _bodyEdge);
    rect(246 - e, 690 - e, 354 + e, 744 + e, _bodyEdge);
  }

  // 主体。
  circle(300, 120, 55, _body); // 头
  rect(285, 175, 315, 195, _body); // 颈
  rect(230, 195, 370, 320, _body); // 躯干上部（肩）
  rect(250, 300, 350, 420, _body); // 躯干下部（腰）
  rect(205, 200, 240, 330, _body); // 左臂
  rect(360, 200, 395, 330, _body); // 右臂
  rect(255, 420, 295, 700, _body); // 左腿
  rect(305, 420, 345, 700, _body); // 右腿
  rect(250, 700, 300, 740, _body); // 左脚
  rect(300, 700, 350, 740, _body); // 右脚
}

/// 在画布上叠加「衣物色块」（模拟 2D 贴图合成效果）。
void _dress(img.Image im, (int, int, int) top, (int, int, int) bottom) {
  img.fillRect(
    im,
    x1: 235,
    y1: 195,
    x2: 365,
    y2: 335,
    color: img.ColorRgba8(top.$1, top.$2, top.$3, 255),
  );
  img.fillRect(
    im,
    x1: 252,
    y1: 420,
    x2: 348,
    y2: 660,
    color: img.ColorRgba8(bottom.$1, bottom.$2, bottom.$3, 255),
  );
  img.fillRect(
    im,
    x1: 244,
    y1: 690,
    x2: 356,
    y2: 742,
    color: img.ColorRgba8(121, 85, 72, 255),
  );
}

/// 模特模板（600×900，透明底剪影）。
img.Image _modelTemplate() {
  final img.Image im = _canvas(600, 900);
  _drawBody(im);
  return im;
}

/// 品类标准参考图（300×400，透明底单品示意图）。
img.Image _itemImage(String category, (int, int, int) rgb) {
  final img.Image im = _canvas(300, 400);
  final img.Color c = img.ColorRgba8(rgb.$1, rgb.$2, rgb.$3, 255);
  switch (category) {
    case 'top': // T 恤：衣身 + 两袖
      img.fillRect(im, x1: 90, y1: 120, x2: 210, y2: 300, color: c);
      img.fillRect(im, x1: 55, y1: 120, x2: 100, y2: 250, color: c);
      img.fillRect(im, x1: 200, y1: 120, x2: 245, y2: 250, color: c);
    case 'bottom': // 裤子：腰 + 两腿
      img.fillRect(im, x1: 100, y1: 90, x2: 200, y2: 120, color: c);
      img.fillRect(im, x1: 105, y1: 120, x2: 150, y2: 330, color: c);
      img.fillRect(im, x1: 150, y1: 120, x2: 195, y2: 330, color: c);
    case 'outer': // 外套：开襟轮廓（两片 + 领）
      img.fillRect(im, x1: 70, y1: 100, x2: 150, y2: 320, color: c);
      img.fillRect(im, x1: 150, y1: 100, x2: 230, y2: 320, color: c);
      img.fillRect(im, x1: 125, y1: 70, x2: 175, y2: 130, color: c);
    case 'shoes': // 鞋：侧视
      img.fillRect(im, x1: 60, y1: 260, x2: 240, y2: 310, color: c);
      img.fillRect(im, x1: 230, y1: 230, x2: 260, y2: 310, color: c);
    case 'accessory': // 包：主体 + 提手
      img.fillRect(im, x1: 90, y1: 200, x2: 210, y2: 330, color: c);
      img.fillRect(im, x1: 105, y1: 150, x2: 195, y2: 210, color: c);
  }
  return im;
}

/// 示例搭配图（600×900：模特 + 上装/下装/鞋色块）。
img.Image _demoImage((int, int, int, int, int, int) palette) {
  final img.Image im = _canvas(600, 900);
  _drawBody(im, edge: false);
  _dress(
    im,
    (palette.$1, palette.$2, palette.$3),
    (palette.$4, palette.$5, palette.$6),
  );
  return im;
}
