import 'garment_keypoints.dart';

/// 各 POSE 的衣物变形**目标锚点**（归一化 0~1，原点左上，画布即
/// `garment_standardizer.dart` 的 800×1066 标准画布）。
///
/// 顺序与 [GarmentSkeleton.torsoAnchorNames] 严格一致：
/// `[neckMid, leftShoulder, rightShoulder, leftWaist, rightWaist,
///   leftHem, rightHem, leftCuff, rightCuff]`。
///
/// - 前 7 点为躯干必备锚点（无袖衣物也使用）；
/// - 后 2 点（袖口）仅在衣物有袖（[GarmentSkeleton.hasSleeves]）时参与变形；
/// - 坐标设计为**铺满画布**（领口贴顶、摆贴底），与标准化图的外接矩形拉正结果
///   对齐，保证变形后衣物不会莫名缩小；
/// - 这是一套**程序化近似模板**（与 `pose_template.dart` 的视图参数同一思路）：
///   纯数据零依赖，后续有真实 POSE 轮廓素材时只需替换本表。
///
/// 网格变形由 `mesh_warp.dart` 的 [warpMeshToPosePng] 消费：
/// 源锚点 = 衣物自身骨架 [GarmentSkeleton.torsoAnchors]，
/// 目标锚点 = [poseAnchorList]（长度必须一一对应）。
const Map<String, List<double>> _kPoseAnchorTable = <String, List<double>>{
  // 正面站姿：接近「标准化图原样」，仅把骨架统一到规范布局。
  'front': <double>[
    0.50, 0.02, // neckMid
    0.36, 0.07, // leftShoulder
    0.64, 0.07, // rightShoulder
    0.38, 0.42, // leftWaist
    0.62, 0.42, // rightWaist
    0.36, 0.97, // leftHem
    0.64, 0.97, // rightHem
    0.18, 0.25, // leftCuff（自然下垂微张）
    0.82, 0.25, // rightCuff
  ],
  // 单手叉腰：右袖口收到右腰侧，右半身略沉。
  'hand_on_hip': <double>[
    0.50, 0.02,
    0.35, 0.07,
    0.63, 0.08,
    0.37, 0.42,
    0.63, 0.44,
    0.35, 0.97,
    0.65, 0.98,
    0.17, 0.26,
    0.60, 0.46,
  ],
  // 微侧身：肩 / 腰 / 摆整体收窄（显瘦），双臂贴体。
  'side': <double>[
    0.50, 0.03,
    0.43, 0.08,
    0.57, 0.08,
    0.44, 0.43,
    0.56, 0.43,
    0.44, 0.97,
    0.56, 0.98,
    0.42, 0.36,
    0.58, 0.36,
  ],
  // 手插口袋：双袖口垂到胯部。
  'hand_in_pocket': <double>[
    0.50, 0.02,
    0.36, 0.07,
    0.64, 0.07,
    0.38, 0.42,
    0.62, 0.42,
    0.37, 0.97,
    0.63, 0.97,
    0.30, 0.58,
    0.70, 0.58,
  ],
  // 行走姿态：轻微转体，右臂后摆。
  'walking': <double>[
    0.50, 0.02,
    0.35, 0.08,
    0.65, 0.06,
    0.37, 0.43,
    0.63, 0.41,
    0.35, 0.97,
    0.65, 0.98,
    0.16, 0.28,
    0.84, 0.22,
  ],
  // 轻抚发丝：右袖口抬到头侧，左臂保持自然。
  'touch_hair': <double>[
    0.50, 0.02,
    0.36, 0.07,
    0.64, 0.06,
    0.38, 0.42,
    0.62, 0.43,
    0.37, 0.97,
    0.63, 0.98,
    0.18, 0.26,
    0.62, 0.06,
  ],
};

/// 未知 POSE 的回退 id（正面站姿，中性布局）。
const String kPoseNeutralAnchorId = 'front';

/// 已定义锚点的 POSE id 集合（与 `kPoseTemplates` 的 id 一一对应）。
Set<String> get kPoseAnchorIds => _kPoseAnchorTable.keys.toSet();

/// 取某 POSE 的衣物变形目标锚点（归一化 0~1）。
///
/// [withSleeves]：true 返回 9 点（含袖口），false 返回 7 点（仅躯干）；
/// 必须与衣物骨架 [GarmentSkeleton.torsoAnchors] 的长度保持一致。
/// 未知 [poseId] 回退为正面锚点，保证 UI 永远有锚点可用。
List<Keypoint> poseAnchorList(String poseId, {bool withSleeves = false}) {
  final List<double> raw =
      _kPoseAnchorTable[poseId] ?? _kPoseAnchorTable[kPoseNeutralAnchorId]!;
  final int count = withSleeves ? 9 : 7;
  return <Keypoint>[
    for (int i = 0; i + 1 < raw.length && i < count * 2; i += 2)
      Keypoint(raw[i], raw[i + 1]),
  ];
}
