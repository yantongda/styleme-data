/// 模特 POSE 模板定义（**纯数据、零依赖、零网络**）。
///
/// 每个 POSE 带三组**匹配度表**（0~1），供 [PoseScorer] 加权打分：
/// - `outfit`：搭配特征 → 适配度（键见 [kOutfitFeatureKeys]）；
/// - `occasion`：场合**关键词** → 适配度（中文串包含匹配，与推荐引擎的口径一致）；
/// - `body`：体型中文标签 → 适配度（见 `core/body_shape.dart` 的
///   `BodyShape.bodyShapeLabel`：梨型 / 苹果型 / 沙漏型 / 直筒型）。
///
/// 三张表都**只需覆盖自己有把握的键**；缺失键由打分器按中性值补齐，因此新增
/// POSE 时只写差异部分即可。
///
/// 说明：POSE 的**几何锚点**（把衣物网格变形到该姿态所需的肩/腰/摆/袖口位置）
/// 不属于本文件职责，留待网格变形阶段按 `services/mesh_warp.dart` 的锚点协议派生。
class PoseTemplate {
  /// 稳定标识（存入偏好数据，**改名会丢失历史学习结果**，用英文蛇形）。
  final String id;

  /// 中文展示名（UI 小字 / 语音播报）。
  final String displayName;

  /// 一句话说明（UI 提示 / 无障碍朗读）。
  final String hint;

  /// 搭配特征 → 适配度。
  final Map<String, double> outfit;

  /// 场合关键词 → 适配度。
  final Map<String, double> occasion;

  /// 体型标签 → 适配度。
  final Map<String, double> body;

  const PoseTemplate({
    required this.id,
    required this.displayName,
    required this.hint,
    this.outfit = const <String, double>{},
    this.occasion = const <String, double>{},
    this.body = const <String, double>{},
  });

  @override
  String toString() => 'PoseTemplate($id, $displayName)';
}

/// 搭配特征键（与 [PoseTemplate.outfit] 的键一致）。
///
/// 由单品列表推导：连衣裙 / 半身裙 / 裤装 / 外套 / 上装，全部**允许同时存在**
/// （如「衬衫 + 牛仔裤 + 大衣」同时含 pants / outer / top）。
const List<String> kOutfitFeatureKeys = <String>[
  'dress',
  'skirt',
  'pants',
  'outer',
  'top',
];

/// 六个 POSE 模板（顺序即**默认优先级**，也是同分时的稳定次序）。
///
/// 数值来源：以常见穿搭摄影经验给出的相对倾向（非精确测量），
/// 便于后续按真实用户反馈调整；调参只需改这里的表，不动评分逻辑。
const List<PoseTemplate> kPoseTemplates = <PoseTemplate>[
  PoseTemplate(
    id: 'front',
    displayName: '正面站姿',
    hint: '自然站立，展示整体轮廓',
    outfit: <String, double>{
      'dress': 0.55,
      'skirt': 0.70,
      'pants': 0.75,
      'outer': 0.85,
      'top': 0.80,
    },
    occasion: <String, double>{
      '通勤': 0.95,
      '上班': 0.95,
      '正式': 0.90,
      '日常': 0.85,
      '聚会': 0.65,
      '运动': 0.60,
      '约会': 0.55,
    },
    body: <String, double>{
      '梨型': 0.55,
      '苹果型': 0.45,
      '沙漏型': 0.80,
      '直筒型': 0.75,
    },
  ),
  PoseTemplate(
    id: 'hand_on_hip',
    displayName: '单手叉腰',
    hint: '强调腰线，利落有气场',
    outfit: <String, double>{
      'dress': 0.95,
      'skirt': 0.75,
      'pants': 0.70,
      'outer': 0.60,
      'top': 0.60,
    },
    occasion: <String, double>{
      '约会': 0.75,
      '聚会': 0.80,
      '日常': 0.70,
      '通勤': 0.55,
      '上班': 0.55,
      '正式': 0.50,
      '运动': 0.40,
    },
    body: <String, double>{
      '梨型': 0.60,
      '苹果型': 0.50,
      '沙漏型': 0.95,
      '直筒型': 0.70,
    },
  ),
  PoseTemplate(
    id: 'side',
    displayName: '微侧身',
    hint: '侧身收窄，视觉显瘦',
    outfit: <String, double>{
      'dress': 0.80,
      'skirt': 0.65,
      'pants': 0.75,
      'outer': 0.70,
      'top': 0.70,
    },
    occasion: <String, double>{
      '约会': 0.80,
      '正式': 0.75,
      '聚会': 0.75,
      '日常': 0.70,
      '通勤': 0.60,
      '上班': 0.60,
      '运动': 0.45,
    },
    body: <String, double>{
      '梨型': 0.90,
      '苹果型': 0.95,
      '沙漏型': 0.70,
      '直筒型': 0.60,
    },
  ),
  PoseTemplate(
    id: 'hand_in_pocket',
    displayName: '手插口袋',
    hint: '休闲随性，适合裤装',
    outfit: <String, double>{
      'pants': 0.95,
      'outer': 0.85,
      'top': 0.55,
      'skirt': 0.45,
      'dress': 0.40,
    },
    occasion: <String, double>{
      '日常': 0.90,
      '通勤': 0.75,
      '上班': 0.75,
      '运动': 0.65,
      '约会': 0.60,
      '聚会': 0.60,
      '正式': 0.45,
    },
    body: <String, double>{
      '梨型': 0.70,
      '苹果型': 0.72,
      '沙漏型': 0.65,
      '直筒型': 0.85,
    },
  ),
  PoseTemplate(
    id: 'walking',
    displayName: '行走姿态',
    hint: '迈步前行，裤装与鞋履更生动',
    outfit: <String, double>{
      'pants': 0.95,
      'outer': 0.70,
      'skirt': 0.60,
      'top': 0.60,
      'dress': 0.55,
    },
    occasion: <String, double>{
      '运动': 0.90,
      '通勤': 0.85,
      '上班': 0.85,
      '日常': 0.80,
      '聚会': 0.55,
      '约会': 0.50,
      '正式': 0.50,
    },
    body: <String, double>{
      '梨型': 0.75,
      '苹果型': 0.65,
      '沙漏型': 0.70,
      '直筒型': 0.80,
    },
  ),
  PoseTemplate(
    id: 'touch_hair',
    displayName: '轻抚发丝',
    hint: '抬手整理头发，柔和有氛围',
    outfit: <String, double>{
      'dress': 0.85,
      'skirt': 0.80,
      'top': 0.65,
      'pants': 0.50,
      'outer': 0.45,
    },
    occasion: <String, double>{
      '约会': 0.95,
      '聚会': 0.80,
      '日常': 0.70,
      '正式': 0.45,
      '通勤': 0.40,
      '上班': 0.40,
      '运动': 0.35,
    },
    body: <String, double>{
      '梨型': 0.70,
      '苹果型': 0.60,
      '沙漏型': 0.85,
      '直筒型': 0.65,
    },
  ),
];

/// 按 id 取 POSE；未找到返回 null（调用方决定回退策略）。
PoseTemplate? poseByIdOrNull(String id) {
  for (final PoseTemplate p in kPoseTemplates) {
    if (p.id == id) return p;
  }
  return null;
}

/// 按 id 取 POSE；未找到时回退到首个模板（保证 UI 永远有姿态可显示）。
PoseTemplate poseById(String id) => poseByIdOrNull(id) ?? kPoseTemplates.first;

/// POSE 的**视图近似参数**：横向缩放 + 整体倾斜（度）。
///
/// 为什么需要：真实 POSE 轮廓素材（每个姿态一套人体图）尚未落地，若切换 POSE
/// 只改名称而画面不变，用户会以为功能失效。故先给出**可验证、零素材依赖**的
/// 视觉近似 —— 侧身收窄宽度、叉腰轻微倾斜、走姿前倾等，让「换姿势」看得见。
///
/// 待真实 POSE 轮廓/锚点落地后，本表由「轮廓+网格变形」取代；
/// 届时只需改 [poseViewProfile] 的实现，UI 无需改动。
const Map<String, ({double scaleX, double leanDeg})> kPoseViewProfiles =
    <String, ({double scaleX, double leanDeg})>{
  'front': (scaleX: 1.00, leanDeg: 0.0),
  'hand_on_hip': (scaleX: 1.02, leanDeg: -1.5),
  'side': (scaleX: 0.68, leanDeg: 0.0), // 侧身：视觉收窄（显瘦）。
  'hand_in_pocket': (scaleX: 0.98, leanDeg: 0.8),
  'walking': (scaleX: 1.00, leanDeg: 1.6), // 行走：身体略前倾。
  'touch_hair': (scaleX: 0.97, leanDeg: -2.2),
};

/// 中性视图参数（未知 POSE 的回退值：不缩放、不倾斜）。
const ({double scaleX, double leanDeg}) kPoseNeutralViewProfile =
    (scaleX: 1.0, leanDeg: 0.0);

/// 取 POSE 的视图近似参数；未知 id 回退为中性值。
({double scaleX, double leanDeg}) poseViewProfile(String id) =>
    kPoseViewProfiles[id] ?? kPoseNeutralViewProfile;
