import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// 归一化关键点（坐标 0~1，原点 = 图像左上角）。
class Keypoint {
  /// 归一化 X（0 = 左边缘，1 = 右边缘）。
  final double x;

  /// 归一化 Y（0 = 上边缘，1 = 下边缘）。
  final double y;

  const Keypoint(this.x, this.y);

  Map<String, Object?> toJson() => <String, Object?>{'x': x, 'y': y};

  /// 由 JSON 还原（容错：接受 num）。
  static Keypoint fromJson(Object? json) {
    final Map<Object?, Object?> m = (json as Map<Object?, Object?>?) ?? const <Object?, Object?>{};
    return Keypoint(
      (m['x'] as num?)?.toDouble() ?? 0,
      (m['y'] as num?)?.toDouble() ?? 0,
    );
  }

  /// 映射到像素坐标。
  Keypoint toPixels(int width, int height) =>
      Keypoint(x * width, y * height);

  @override
  String toString() => '(${x.toStringAsFixed(3)}, ${y.toStringAsFixed(3)})';

  @override
  bool operator ==(Object other) =>
      other is Keypoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// 衣物骨架：从掩码轮廓提取的关键点集合（归一化坐标）。
///
/// 用途：
/// - 作为**网格变形的源控制点**（[mesh_warp] 把衣物从平铺骨架变形到目标 POSE 锚点）；
/// - 作为**透视校正的角点来源**（[topLeft]/[topRight]/[bottomRight]/[bottomLeft]）；
/// - 可序列化为 JSON 存入 `wardrobe_items.garment_skeleton`，供用户手动微调。
///
/// 全部由 [extractGarmentKeypoints] 以**纯几何算法**得出，无模型依赖、零网络。
class GarmentSkeleton {
  /// 领口中点（衣物的最高点）。
  final Keypoint neckMid;

  /// 左肩点 / 右肩点（衣物宽度突增处，即袖窿线）。
  final Keypoint leftShoulder;
  final Keypoint rightShoulder;

  /// 左袖口 / 右袖口；仅为 null 表示未检出袖（短袖 / 无袖 / 袖子贴体）。
  final Keypoint? leftCuff;
  final Keypoint? rightCuff;

  /// 左腰点 / 右腰点（肩与摆之间的最窄处）。
  final Keypoint leftWaist;
  final Keypoint rightWaist;

  /// 左摆点 / 右摆点（衣物最下缘）。
  final Keypoint leftHem;
  final Keypoint rightHem;

  /// 四角（对角极值点），用于透视校正的单应矩阵。
  final Keypoint topLeft;
  final Keypoint topRight;
  final Keypoint bottomRight;
  final Keypoint bottomLeft;

  /// 是否检出袖子（决定袖口点是否可用）。
  final bool hasSleeves;

  /// 掩码来源尺寸（便于把归一化坐标映回像素）。
  final int maskWidth;
  final int maskHeight;

  const GarmentSkeleton({
    required this.neckMid,
    required this.leftShoulder,
    required this.rightShoulder,
    required this.leftWaist,
    required this.rightWaist,
    required this.leftHem,
    required this.rightHem,
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
    required this.maskWidth,
    required this.maskHeight,
    this.leftCuff,
    this.rightCuff,
    this.hasSleeves = false,
  });

  /// 全部关键点（含可空的袖口），供网格变形统一遍历。
  List<Keypoint> get all => <Keypoint>[
        neckMid,
        leftShoulder,
        rightShoulder,
        leftWaist,
        rightWaist,
        leftHem,
        rightHem,
        topLeft,
        topRight,
        bottomRight,
        bottomLeft,
        if (leftCuff != null) leftCuff!,
        if (rightCuff != null) rightCuff!,
      ];

  /// 躯干控制点（不含四角，供「把衣服套到模特身上」的变形使用）。
  ///
  /// 顺序固定，与 POSE 模板锚点一一对应：
  /// `[neckMid, leftShoulder, rightShoulder, leftWaist, rightWaist, leftHem, rightHem]`
  /// 若 [hasSleeves]，其后追加 `leftCuff, rightCuff`。
  List<Keypoint> get torsoAnchors => <Keypoint>[
        neckMid,
        leftShoulder,
        rightShoulder,
        leftWaist,
        rightWaist,
        leftHem,
        rightHem,
        if (hasSleeves && leftCuff != null && rightCuff != null) ...<Keypoint>[
          leftCuff!,
          rightCuff!,
        ],
      ];

  /// 与 [torsoAnchors] 对应的语义名（便于调试与手动微调 UI 标注）。
  static const List<String> torsoAnchorNames = <String>[
    'neckMid',
    'leftShoulder',
    'rightShoulder',
    'leftWaist',
    'rightWaist',
    'leftHem',
    'rightHem',
    'leftCuff',
    'rightCuff',
  ];

  Map<String, Object?> toJson() => <String, Object?>{
        'neckMid': neckMid.toJson(),
        'leftShoulder': leftShoulder.toJson(),
        'rightShoulder': rightShoulder.toJson(),
        'leftCuff': leftCuff?.toJson(),
        'rightCuff': rightCuff?.toJson(),
        'leftWaist': leftWaist.toJson(),
        'rightWaist': rightWaist.toJson(),
        'leftHem': leftHem.toJson(),
        'rightHem': rightHem.toJson(),
        'topLeft': topLeft.toJson(),
        'topRight': topRight.toJson(),
        'bottomRight': bottomRight.toJson(),
        'bottomLeft': bottomLeft.toJson(),
        'hasSleeves': hasSleeves,
        'maskWidth': maskWidth,
        'maskHeight': maskHeight,
      };

  static GarmentSkeleton fromJson(Map<String, Object?> json) {
    Keypoint k(String key) => Keypoint.fromJson(json[key]);
    Keypoint? kn(String key) =>
        json[key] == null ? null : Keypoint.fromJson(json[key]);
    return GarmentSkeleton(
      neckMid: k('neckMid'),
      leftShoulder: k('leftShoulder'),
      rightShoulder: k('rightShoulder'),
      leftCuff: kn('leftCuff'),
      rightCuff: kn('rightCuff'),
      leftWaist: k('leftWaist'),
      rightWaist: k('rightWaist'),
      leftHem: k('leftHem'),
      rightHem: k('rightHem'),
      topLeft: k('topLeft'),
      topRight: k('topRight'),
      bottomRight: k('bottomRight'),
      bottomLeft: k('bottomLeft'),
      hasSleeves: json['hasSleeves'] == true,
      maskWidth: (json['maskWidth'] as num?)?.toInt() ?? 0,
      maskHeight: (json['maskHeight'] as num?)?.toInt() ?? 0,
    );
  }

  /// 深拷贝并替换部分关键点（用户手动微调用）。
  GarmentSkeleton copyWith({
    Keypoint? neckMid,
    Keypoint? leftShoulder,
    Keypoint? rightShoulder,
    Keypoint? leftCuff,
    Keypoint? rightCuff,
    Keypoint? leftWaist,
    Keypoint? rightWaist,
    Keypoint? leftHem,
    Keypoint? rightHem,
    Keypoint? topLeft,
    Keypoint? topRight,
    Keypoint? bottomRight,
    Keypoint? bottomLeft,
    bool? hasSleeves,
  }) =>
      GarmentSkeleton(
        neckMid: neckMid ?? this.neckMid,
        leftShoulder: leftShoulder ?? this.leftShoulder,
        rightShoulder: rightShoulder ?? this.rightShoulder,
        leftCuff: leftCuff ?? this.leftCuff,
        rightCuff: rightCuff ?? this.rightCuff,
        leftWaist: leftWaist ?? this.leftWaist,
        rightWaist: rightWaist ?? this.rightWaist,
        leftHem: leftHem ?? this.leftHem,
        rightHem: rightHem ?? this.rightHem,
        topLeft: topLeft ?? this.topLeft,
        topRight: topRight ?? this.topRight,
        bottomRight: bottomRight ?? this.bottomRight,
        bottomLeft: bottomLeft ?? this.bottomLeft,
        hasSleeves: hasSleeves ?? this.hasSleeves,
        maskWidth: maskWidth,
        maskHeight: maskHeight,
      );
}

/// 由「透明背景」的抠图结果推导前景掩码：`alpha > threshold` 即前景。
///
/// 与 [ImageSegmentationService.removeBackground] 的
/// [BackgroundFill.transparent] 输出配套使用。
///
/// 返回长度为 `width * height` 的掩码，`1` = 前景、`0` = 背景。
Uint8List maskFromAlpha(img.Image image, {int alphaThreshold = 8}) {
  final Uint8List mask = Uint8List(image.width * image.height);
  for (int y = 0; y < image.height; y++) {
    for (int x = 0; x < image.width; x++) {
      if (image.getPixel(x, y).a.toInt() > alphaThreshold) {
        mask[y * image.width + x] = 1;
      }
    }
  }
  return mask;
}

/// 由图片亮度与背景色的差异推导前景掩码（不依赖 alpha 的兜底通道）。
///
/// 取四边像素均值为背景色，逐像素与背景色的 RGB 欧氏距离 > [threshold] 即前景。
/// 适用于不透明输入（如用户直接拍的照片）。
Uint8List maskFromBackgroundDiff(
  img.Image image, {
  double threshold = 38.0,
}) {
  final int w = image.width;
  final int h = image.height;
  int br = 0, bg = 0, bb = 0, n = 0;
  void acc(int x, int y) {
    final img.Pixel p = image.getPixel(x, y);
    br += p.r.toInt();
    bg += p.g.toInt();
    bb += p.b.toInt();
    n++;
  }

  for (int x = 0; x < w; x += 2) {
    acc(x, 0);
    acc(x, h - 1);
  }
  for (int y = 0; y < h; y += 2) {
    acc(0, y);
    acc(w - 1, y);
  }
  final double mr = br / n, mg = bg / n, mb = bb / n;

  final Uint8List mask = Uint8List(w * h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final img.Pixel p = image.getPixel(x, y);
      final double d = math.sqrt(
        math.pow(p.r - mr, 2) + math.pow(p.g - mg, 2) + math.pow(p.b - mb, 2),
      );
      if (d > threshold) mask[y * w + x] = 1;
    }
  }
  return mask;
}

/// 单行前景跨度（含左右端点，闭区间）。
typedef RowSpan = ({int minX, int maxX});

/// 扫描掩码得到逐行前景跨度（无前景的行返回 null）。
List<RowSpan?> rowSpans(Uint8List mask, int width, int height) {
  final List<RowSpan?> spans = List<RowSpan?>.filled(height, null);
  for (int y = 0; y < height; y++) {
    int minX = -1, maxX = -1;
    final int base = y * width;
    for (int x = 0; x < width; x++) {
      if (mask[base + x] != 0) {
        if (minX < 0) minX = x;
        maxX = x;
      }
    }
    if (minX >= 0) spans[y] = (minX: minX, maxX: maxX);
  }
  return spans;
}

/// 从前景掩码提取衣物骨架（**纯几何算法，无模型依赖、零网络**）。
///
/// 算法（极值点检测 + 轮廓曲率/宽度梯度分析）：
/// 1. **逐行跨度**：得到 `minX(y) / maxX(y)`，作为后续一切几何量的基础；
/// 2. **领口中点**：前景最高行的跨度中点（「最高点」即领口）；
/// 3. **肩点**：在上部 45% 内，取 `宽度(y) − 宽度(y−1)` **正向跳变最大**的行
///    —— 衣身从领口骤然张宽处即袖窿线；无跳变时退化为上缘下 5%；
/// 4. **腰点**：肩线以下 25%~75% 区间内**最窄**的行（收腰位置）；
/// 5. **摆点**：前景最低行的跨度两端；
/// 6. **袖口**：整件**最宽行**若明显低于肩线（> 10% 衣高）且宽于肩宽 ×
///    [sleeveWidthRatio]，判为「袖子外展」，该行两端即左右袖口；
///    否则返回 null（短袖 / 无袖 / 袖子贴体）；
/// 7. **四角**：对角极值点 `min(x+y)`、`max(x−y)`、`max(x+y)`、`min(x−y)`，
///    即左上 / 右上 / 右下 / 左下，供透视校正使用。
///
/// 掩码为空（无前景）时返回 null。坐标为归一化 0~1。
///
/// 说明：这是**启发式几何估计**，对平铺拍摄的衣物效果最好；对褶皱严重 /
/// 复杂版型会有偏差，故 [GarmentSkeleton.copyWith] 支持用户手动微调。
GarmentSkeleton? extractGarmentKeypoints(
  Uint8List mask,
  int width,
  int height, {
  double sleeveWidthRatio = 1.05,
}) {
  if (width <= 0 || height <= 0 || mask.length < width * height) return null;

  final List<RowSpan?> spans = rowSpans(mask, width, height);

  int topY = -1, bottomY = -1;
  for (int y = 0; y < height; y++) {
    if (spans[y] != null) {
      if (topY < 0) topY = y;
      bottomY = y;
    }
  }
  if (topY < 0 || bottomY <= topY) return null;

  int spanWidth(int y) {
    final RowSpan? s = spans[y];
    return s == null ? 0 : s.maxX - s.minX + 1;
  }

  final int garmentH = bottomY - topY;

  // 2) 领口中点 = 最高行跨度中点。
  final RowSpan topSpan = spans[topY]!;
  final double neckX = (topSpan.minX + topSpan.maxX) / 2;
  final Keypoint neckMid = _norm(neckX, topY.toDouble(), width, height);

  // 3) 肩线：上部 45% 内宽度正向跳变最大处。
  final int shoulderSearchEnd = topY + math.max(1, (garmentH * 0.45).round());
  int shoulderY = topY + math.max(1, (garmentH * 0.05).round());
  int bestJump = 0;
  for (int y = topY + 1; y <= math.min(shoulderSearchEnd, bottomY); y++) {
    final int jump = spanWidth(y) - spanWidth(y - 1);
    if (jump > bestJump) {
      bestJump = jump;
      shoulderY = y;
    }
  }
  shoulderY = shoulderY.clamp(topY, bottomY);
  final RowSpan shoulderSpan = spans[shoulderY]!;

  final Keypoint leftShoulder =
      _norm(shoulderSpan.minX.toDouble(), shoulderY.toDouble(), width, height);
  final Keypoint rightShoulder =
      _norm(shoulderSpan.maxX.toDouble(), shoulderY.toDouble(), width, height);

  // 4) 腰部：肩线以下 25%~75% 区间内最窄行。
  final int waistFrom = shoulderY + ((bottomY - shoulderY) * 0.25).round();
  final int waistTo = shoulderY + ((bottomY - shoulderY) * 0.75).round();
  int waistY = waistFrom;
  int waistW = spanWidth(waistFrom);
  for (int y = waistFrom; y <= math.min(waistTo, bottomY); y++) {
    final int w = spanWidth(y);
    if (w > 0 && w < waistW) {
      waistW = w;
      waistY = y;
    }
  }
  final RowSpan waistSpan = spans[waistY] ?? shoulderSpan;
  final Keypoint leftWaist =
      _norm(waistSpan.minX.toDouble(), waistY.toDouble(), width, height);
  final Keypoint rightWaist =
      _norm(waistSpan.maxX.toDouble(), waistY.toDouble(), width, height);

  // 5) 摆点：最低行的跨度两端。
  final RowSpan hemSpan = spans[bottomY]!;
  final Keypoint leftHem =
      _norm(hemSpan.minX.toDouble(), bottomY.toDouble(), width, height);
  final Keypoint rightHem =
      _norm(hemSpan.maxX.toDouble(), bottomY.toDouble(), width, height);

  // 6) 袖口：**整件最宽行**若明显低于肩线（> 10% 衣高）且宽于肩宽，判为
  //    「袖子外展」（长袖平铺拍照的常见形态），该行两端即左右袖口；
  //    否则视为短袖 / 无袖 / 袖子贴体（不输出袖口点）。
  //    注：完全水平的 T 型平铺中袖口与肩点重合，此时不区分也不影响变形。
  int widestY = shoulderY;
  int widestW = 0;
  for (int y = shoulderY; y <= bottomY; y++) {
    final int w = spanWidth(y);
    if (w > widestW) {
      widestW = w;
      widestY = y;
    }
  }
  final int shoulderWidth = spanWidth(shoulderY);
  final bool belowShoulder = widestY > shoulderY + (garmentH * 0.10).round();
  final bool hasSleeves =
      belowShoulder && widestW >= shoulderWidth * sleeveWidthRatio;
  Keypoint? leftCuff;
  Keypoint? rightCuff;
  if (hasSleeves) {
    final RowSpan s = spans[widestY]!;
    leftCuff = _norm(s.minX.toDouble(), widestY.toDouble(), width, height);
    rightCuff = _norm(s.maxX.toDouble(), widestY.toDouble(), width, height);
  }

  // 7) 四角：对角极值点。
  int tlIdx = -1, trIdx = -1, brIdx = -1, blIdx = -1;
  double tlV = double.infinity, trV = -double.infinity;
  double brV = -double.infinity, blV = double.infinity;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (mask[y * width + x] == 0) continue;
      final double sx = x.toDouble(), sy = y.toDouble();
      final double sum = sx + sy;
      final double diff = sx - sy;
      if (sum < tlV) {
        tlV = sum;
        tlIdx = y * width + x;
      }
      if (sum > brV) {
        brV = sum;
        brIdx = y * width + x;
      }
      if (diff > trV) {
        trV = diff;
        trIdx = y * width + x;
      }
      if (diff < blV) {
        blV = diff;
        blIdx = y * width + x;
      }
    }
  }
  Keypoint at(int idx) => _norm(
        (idx % width).toDouble(),
        (idx ~/ width).toDouble(),
        width,
        height,
      );

  return GarmentSkeleton(
    neckMid: neckMid,
    leftShoulder: leftShoulder,
    rightShoulder: rightShoulder,
    leftCuff: leftCuff,
    rightCuff: rightCuff,
    leftWaist: leftWaist,
    rightWaist: rightWaist,
    leftHem: leftHem,
    rightHem: rightHem,
    topLeft: at(tlIdx < 0 ? 0 : tlIdx),
    topRight: at(trIdx < 0 ? 0 : trIdx),
    bottomRight: at(brIdx < 0 ? 0 : brIdx),
    bottomLeft: at(blIdx < 0 ? 0 : blIdx),
    hasSleeves: hasSleeves,
    maskWidth: width,
    maskHeight: height,
  );
}

Keypoint _norm(double x, double y, int width, int height) => Keypoint(
      (x / (width - 1).clamp(1, width)).clamp(0.0, 1.0),
      (y / (height - 1).clamp(1, height)).clamp(0.0, 1.0),
    );
