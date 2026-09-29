/// 应用级常量与全局配置。
///
/// 隐私说明：本应用无后端、无账号体系，所有数据仅存于设备沙盒。
/// SQLCipher 用于加密本地数据库文件。数据库密码不再硬编码（此前为演示常量），
/// 现统一由 [SecureKeyStorage] 从 Android Keystore / iOS Keychain 读取，
/// 符合隐私红线（密钥不上传、不进二进制、不打印到日志）。
library;

/// 数据库文件名（位于应用沙盒 Documents 目录）。
const String kDatabaseName = 'styleme.db';

/// 数据库版本（后续升级通过 onUpgrade 做迁移）。
///
/// v2：user_profile 表结构精简为聚焦字段（身高/体重/肩宽/胸围/腰围/臀围、肤色、
/// 发型、风格、场合），见 database_helper 的 _onUpgrade。
/// v3：wardrobe_items 表重构为衣橱管理聚焦字段（子分类/色值/版型/图案/季节、
/// 存放位置四字段、穿着/洗涤次数、丢失标记），旧 schema 无真实数据直接重建。
/// v4：为 wardrobe_items 增加常用筛选索引（category / season / is_active /
/// updated_at），加速按分类 / 季节筛选并避免全表扫描。
/// v5：新增家具与分区表（storage_furniture / storage_zone），wardrobe_items
/// 增加 zone_id 列（指向 storage_zone.id），支撑位置指引图片化。
/// v6：新增位置历史表（location_history：item_id/from_zone_id/to_zone_id/
/// change_type/changed_at/note），支撑整理衣服（批量移动/临时位置/洗后归位/
/// 重新布置）与位置历史时间线。
/// v7：衣橱生命周期管理——
///   - wardrobe_items 新增 status（clean/worn_today/dirty/damaged/donated）、
///     last_worn_date、image_hash 三列；
///   - 新建 temporary_location 表（临时位置 + 归位提醒），支撑语音「X先放Y」
///     /「X归位了」/ 归位提醒通知。
/// v8：电商推荐统一开关——
///   - 新建 ecommerce_settings 表（单行 id=1：总开关 enabled + 品牌/品类偏好 +
///     时间戳；不再有独立 anonymous_reporting 字段，由 enabled 统一控制）；
///   - 新建 ecommerce_products 表（商品数据：标题/品牌/品类/价格/图片/链接）；
///   - 新建 ecommerce_events 表（展示/点击/跳转事件 + reported 标记）。
///     开启开关才记录与上报；关闭立即停止并保留本地未上报事件。
/// v9：模型版本记录——
///   - 新建 model_versions 表（model_type 唯一：版本标签/显示名/文件名/路径/
///     MD5/来源/加载参数快照/更新时间/是否生效），支撑设置页「当前模型」
///     展示与模型下载更新回滚。
/// 数据库版本。
///
/// v10：user_profile 增加 `gender`（性别码）与 `birth_date`（生日，用于推导年龄）
/// 两列——LLM 推荐 Prompt 的 [PROFILE] 段需要「性别 / 年龄 / 体型」信息。
/// 迁移方式：ALTER TABLE 增量加列（见 database_helper `_onUpgrade`），不丢数据。
/// v11：model_versions 主键由单列 model_type 改为复合 (model_type, file_path)，
/// 支持同类型多版本共存（下载/自训练历史 + 回滚）。
///
/// v12：衣橱「标签兜底系统」——
///   - wardrobe_items 增量加 `style`（风格，中文逗号拼接）、`custom_tags`
///     （JSON 数组，自定义/未匹配标签，无限扩展）、`ai_suggested_category`
///     （AI 识别建议品类，可空，待模型就位后回填）、`is_ai_verified`
///     （AI 结果是否经用户确认，默认 0）；
///   - 新建 `local_preferences` 键值表（id TEXT PRIMARY KEY / value TEXT /
///     updated_at TEXT），用于「我的常用标签库」等本地偏好存储。
///   均为增量迁移（ALTER / 建表），不重建表、不丢数据。
///
/// v13：参数化试穿预览——wardrobe_items 增量加 `measurements`
///   （衣物尺寸 JSON：衣长/袖长/肩宽/裤长/裙长）与 `standardized_image_path`
///   （标准化白底图路径，试穿贴图优先使用）两列。增量迁移（ALTER），不丢数据。
///
/// v14：衣橱生命周期管理——
///   - wardrobe_items 增量加 `batch_id`（所属洗衣批次）与 `status_changed_at`
///     （状态变更时间）两列；
///   - 新建 `laundry_batch` 表（洗衣/晾晒批次：batch_type wash|dry / created_at
///     / note）。均为增量迁移（ALTER / 建表），不重建表、不丢数据。
///
/// v15：AI 对用户的称呼——user_profile 增量加 `appellation` 列（默认『小主』，
/// TTS 播报与 LLM 推荐 Prompt 的 [PROFILE] 段共用）。增量迁移（ALTER），不丢数据。
///
/// v16：服装标准化——wardrobe_items 增量加 `garment_skeleton` 列（TEXT/JSON，
/// 衣物骨架关键点的序列化结果，含肩/腰/摆/袖口与四角）。该列供试穿预览的
/// 网格变形（MLS mesh-warp）复用，免去重复提取；缺失时（旧图 / 未标准化）回退
/// 为整图缩放。增量迁移（ALTER），不丢数据。
///
/// v17：语音包商业化——新建 `purchased_voice_packs` 表（语音包购买记录：
/// pack_id 唯一 / purchase_type（iap / redeem）/ order_id / price /
/// purchase_time）。购买信息仅存本地沙盒，不上传；付费语音包的解锁、
/// 兑换码兑换结果与恢复购买都以本表为准。增量迁移（新建表），不丢数据。
///
/// v18：对话记录——新建 `conversation_history` 表（用户 ↔ App 的对话历史：
/// role（user/assistant）/ text / created_at）。纯本地、零网络，供「对话记录」
/// 页回看。增量迁移（新建表），不丢数据。
const int kDatabaseVersion = 18;

/// 应用版本号（展示用；与 pubspec.yaml `version` 保持同步）。
///
/// 零网络约束下未引入 package_info_plus，统一在此维护；后续若需运行时读取
/// 安装包版本，可换用 package_info_plus（纯本地 API，不触发网络红线）。
const String kAppVersion = '1.0.0';

/// 版本号（含 build，如 `1.0.0+1`），用于「检查更新」占位展示。
const String kAppVersionBuild = '1.0.0+1';

/// 衣物生命周期状态：码 -> 中文标签。
/// 推荐引擎仅推 [kStatusClean] 且 is_active=true 的单品。
const String kStatusClean = 'clean';
const String kStatusWornToday = 'worn_today';
const String kStatusDirty = 'dirty';
const String kStatusWashing = 'washing';
const String kStatusDrying = 'drying';
const String kStatusDamaged = 'damaged';
const String kStatusDonated = 'donated';

/// 状态中文标签（展示用）。
const Map<String, String> kStatusMap = <String, String>{
  kStatusClean: '干净可穿',
  kStatusWornToday: '今日已穿',
  kStatusDirty: '待洗',
  kStatusWashing: '洗涤中',
  kStatusDrying: '晾晒中',
  kStatusDamaged: '已破损',
  kStatusDonated: '已捐赠',
};

/// 状态中文标签（未知码原样返回）。
String statusLabel(String code) => kStatusMap[code] ?? code;

/// 单用户固定主键。
/// 本应用无账号体系，用户档案始终以 id = 1 存储，保证全局唯一且可被稳定读写。
const int kSingleUserId = 1;

// ==================== 用户性别 ====================
//
// 性别仅用于穿搭推荐（版型 / 单品品类建议），存枚举码，展示经
// [genderLabel] 转中文；用户不填写时为 [kGenderUnspecified]，Prompt 中省略。

const String kGenderFemale = 'female';
const String kGenderMale = 'male';
const String kGenderUnspecified = '';

/// 性别：码 -> 中文。
const Map<String, String> kGenderMap = <String, String>{
  kGenderFemale: '女',
  kGenderMale: '男',
};

/// 可选性别列表（档案编辑页下拉）。
const List<String> kGenderOptions = <String>[
  kGenderFemale,
  kGenderMale,
];

/// 性别中文标签（未填写返回 '未填写'）。
String genderLabel(String code) => kGenderMap[code] ?? '未填写';

/// 衣橱原图存储子目录（位于应用沙盒 Documents 下）。
const String kWardrobeImagesDir = 'wardrobe_images';

/// 衣橱缩略图存储子目录。
const String kWardrobeThumbsDir = 'wardrobe_thumbs';

/// 家具照片存储子目录（衣柜/鞋柜/抽屉柜照片，仅本地沙盒）。
const String kStoragePhotosDir = 'storage_photos';

/// 缩略图宽度（像素），等比缩放，保证列表加载流畅。
const int kThumbWidth = 400;

/// 本地模型文件存储子目录（GGUF / TFLite / ONNX）。
const String kModelsDir = 'models';

/// 默认 LLM 模型文件名（Qwen2.5-1.5B-Instruct，q4_k_m 量化）。
///
/// 模型文件放于沙盒 `models/` 目录，路径为 `models/qwen2.5-1.5b-instruct-q4_k_m.gguf`；
/// 加载时**优先匹配该文件名**，未找到时回退目录下任意 `.gguf`。
const String kLlmModelFileName = 'qwen2.5-1.5b-instruct-q4_k_m.gguf';

// ==================== 衣橱单品枚举与中文标签 ====================
//
// 约定：数据库与模型字段存储**枚举码**（如 'top' / 'slim' / 'solid'），
// 界面展示时经下方 label 函数转为中文；颜色因直接面向用户，存储中文名
// （如 '黑色'），辅以 [kColorMap] 提供的十六进制色值。

/// 单品分类：码 -> 中文。
const Map<String, String> kCategoryMap = <String, String>{
  'top': '上衣',
  'bottom': '下装',
  'outer': '外套',
  'shoes': '鞋子',
  'accessory': '配饰',
};

/// 分类顺序（筛选栏 / 下拉框按此排序）。
const List<String> kCategoryOrder = <String>[
  'top',
  'bottom',
  'outer',
  'shoes',
  'accessory',
];

/// 子分类：分类码 -> (子分类码 -> 中文)。
const Map<String, Map<String, String>> kSubcategoryMap =
    <String, Map<String, String>>{
  'top': <String, String>{
    'tshirt': 'T恤',
    'shirt': '衬衫',
    'polo': 'Polo衫',
    'sweater': '毛衣',
    'hoodie': '卫衣',
    'vest': '背心',
    'blouse': '雪纺衫',
  },
  'bottom': <String, String>{
    'jeans': '牛仔裤',
    'trousers': '休闲裤',
    'shorts': '短裤',
    'skirt': '半身裙',
    'leggings': '打底裤',
  },
  'outer': <String, String>{
    'jacket': '夹克',
    'coat': '大衣',
    'windbreaker': '风衣',
    'down': '羽绒服',
    'suit': '西装',
    'cardigan': '开衫',
  },
  'shoes': <String, String>{
    'sneakers': '运动鞋',
    'leather': '皮鞋',
    'casual': '休闲鞋',
    'highheel': '高跟鞋',
    'boots': '靴子',
    'sandals': '凉鞋',
    'slippers': '拖鞋',
  },
  'accessory': <String, String>{
    'hat': '帽子',
    'scarf': '围巾',
    'belt': '腰带',
    'bag': '包袋',
    'jewelry': '首饰',
    'glasses': '眼镜',
  },
};

/// 版型：码 -> 中文。
const Map<String, String> kFitMap = <String, String>{
  'slim': '修身',
  'regular': '常规',
  'loose': '宽松',
  'oversize': 'Oversize',
};

/// 图案：码 -> 中文。
const Map<String, String> kPatternMap = <String, String>{
  'solid': '纯色',
  'stripe': '条纹',
  'check': '格纹',
  'print': '印花',
};

/// 季节：码 -> 中文。
const Map<String, String> kSeasonMap = <String, String>{
  'spring': '春',
  'summer': '夏',
  'autumn': '秋',
  'winter': '冬',
  'all': '四季',
};

/// 常用颜色：中文名 -> 十六进制色值（20 色 + 预置标签库补充色）。
const Map<String, String> kColorMap = <String, String>{
  '黑色': '#000000',
  '白色': '#FFFFFF',
  '灰色': '#9E9E9E',
  '银色': '#C0C0C0',
  '红色': '#E53935',
  '酒红': '#880E4F',
  '粉色': '#F48FB1',
  '玫红': '#E91E63',
  '橙色': '#FB8C00',
  '黄色': '#FDD835',
  '米色': '#F5F5DC',
  '杏色': '#F7E7CE',
  '棕色': '#795548',
  '驼色': '#A1887F',
  '绿色': '#43A047',
  '墨绿': '#1B5E20',
  '蓝色': '#1E88E5',
  '藏蓝': '#1A237E',
  '紫色': '#8E24AA',
  '青色': '#00ACC1',
  // —— 预置标签库补充（preset_tags.json 的颜色维度）——
  '卡其': '#C3B091',
  '牛仔蓝': '#5B7C99',
};

/// 材质选项（直接存中文，无码表）。
const List<String> kMaterialOptions = <String>[
  '棉',
  '麻',
  '羊毛',
  '羊绒',
  '丝绸',
  '涤纶',
  '锦纶',
  '牛仔',
  '皮革',
  '针织',
  '混纺',
  '其他',
];

/// 存放位置（三级联动模板）：可选房间。
const List<String> kStorageRoomOptions = <String>[
  '主卧',
  '次卧',
  '玄关',
  '阳台',
  '衣帽间',
  '客厅',
];

/// 存放位置（三级联动模板）：房间 -> 可选家具。
const Map<String, List<String>> kStorageFurnitureByRoom =
    <String, List<String>>{
  '主卧': <String>['衣柜', '五斗柜', '床头柜'],
  '次卧': <String>['衣柜', '收纳箱'],
  '玄关': <String>['鞋柜', '衣帽架', '收纳箱'],
  '阳台': <String>['收纳箱', '挂架'],
  '衣帽间': <String>['衣柜', '挂架', '衣帽架'],
  '客厅': <String>['五斗柜', '收纳箱', '挂架'],
};

/// 存放位置（三级联动模板）：家具 -> 可选区域。
const Map<String, List<String>> kStorageZoneByFurniture =
    <String, List<String>>{
  '衣柜': <String>['挂区', '叠放区', '抽屉', '顶部搁板', '底部搁板'],
  '五斗柜': <String>['抽屉区', '中间区', '顶部区'],
  '床头柜': <String>['抽屉', '上层'],
  '鞋柜': <String>['上层', '中层', '下层'],
  '收纳箱': <String>['上层', '下层'],
  '挂架': <String>['左段', '中段', '右段'],
  '衣帽架': <String>['上层', '下层'],
};

/// 存放位置：层级选项（第 1~5 层）。
const List<String> kStorageLayerOptions = <String>[
  '第1层',
  '第2层',
  '第3层',
  '第4层',
  '第5层',
];

/// 家具类型码 -> 中文标签（storage_furniture.type）。
const Map<String, String> kFurnitureTypeMap = <String, String>{
  'wardrobe': '衣柜',
  'shoe_cabinet': '鞋柜',
  'drawer_cabinet': '抽屉柜',
  'other': '其他',
};

/// 分区类型码 -> 中文标签（storage_zone.zone_type）。
const Map<String, String> kZoneTypeMap = <String, String>{
  'rail': '挂杆',
  'shelf': '层板',
  'drawer': '抽屉',
  'other': '其他',
};

/// 分区类型中文标签（供标注页选择）。
const List<String> kZoneTypeOptions = <String>['rail', 'shelf', 'drawer', 'other'];

/// 家具类型中文标签（供录入选择）。
const List<String> kFurnitureTypeOptions = <String>[
  'wardrobe',
  'shoe_cabinet',
  'drawer_cabinet',
  'other',
];

/// 分类码 -> 中文标签（未知码原样返回）。
String categoryLabel(String code) => kCategoryMap[code] ?? code;

/// 子分类码 -> 中文标签（未知码原样返回）。
String subcategoryLabel(String category, String code) =>
    kSubcategoryMap[category]?[code] ?? code;

/// 版型码 -> 中文标签。
String fitLabel(String code) => kFitMap[code] ?? code;

/// 图案码 -> 中文标签。
String patternLabel(String code) => kPatternMap[code] ?? code;

/// 季节码 -> 中文标签。
String seasonLabel(String code) => kSeasonMap[code] ?? code;

// ==================== 电商推荐（统一开关） ====================
//
// 电商推荐由**一个总开关**控制全部相关行为：商品下载、商品推荐、展示/点击
// 事件记录、匿名上报。开启即全部激活；关闭即全部停止。不设独立的匿名统计
// 开关（由 enabled 自动控制），设置页只展示一个开关。

/// 电商推荐默认关闭；开启后才允许下载商品数据、记录展示/点击事件与匿名上报。
/// 数据库字段 ecommerce_settings.enabled（INTEGER，0/1）。
const int kEcommerceDisabled = 0;
const int kEcommerceEnabled = 1;

/// 电商事件类型：展示 / 点击 / 跳转（点击商品后跳转到购买页）。
const String kEcommerceEventImpression = 'impression';
const String kEcommerceEventClick = 'click';
const String kEcommerceEventJump = 'jump';

/// 电商事件类型中文标签（数据管理页展示）。
const Map<String, String> kEcommerceEventTypeMap = <String, String>{
  kEcommerceEventImpression: '展示',
  kEcommerceEventClick: '点击',
  kEcommerceEventJump: '跳转',
};

/// 可选品牌（展示用中文名，存 JSON 列表）。
const List<String> kEcommerceBrandOptions = <String>[
  '优衣库',
  'ZARA',
  'H&M',
  '无印良品',
  '太平鸟',
  '江南布衣',
  'URBAN REVIVO',
  '李宁',
  '安踏',
  '斐乐',
  '阿迪达斯',
  '耐克',
  '波司登',
  '鄂尔多斯',
  '之禾',
];

/// 可选品类（存 JSON 列表；与衣橱分类解耦，面向电商选品）。
const List<String> kEcommerceCategoryOptions = <String>[
  '上衣',
  '裤装',
  '裙装',
  '外套',
  '内衣',
  '鞋靴',
  '包袋',
  '配饰',
  '家居服',
  '运动户外',
];

/// 首次开启电商推荐时展示的隐私说明（需求指定文案）。
const String kEcommercePrivacyNotice =
    '电商推荐会匿名统计商品展示和点击数据，用于优化推荐和结算广告费。\n'
    '数据不包含任何个人身份信息。你可以随时在设置中关闭。';

/// 匿名上报端点（GET）。
///
/// 隐私约定：默认**为空**（不上报任何数据，事件仅留在本地队列）；
/// 发布前由开发者配置为公开 CDN/统计端点后，开启开关才会真正发送。
/// 上报载荷仅含商品 id / 品类 / 事件类型 / 时间，不含个人身份信息与设备标识。
const String kEcommerceReportEndpoint = '';

/// 上报批大小（单次最多合并的事件数，避免单请求过大）。
const int kEcommerceReportBatchSize = 50;

/// 商品数据下载端点（GET，返回 JSON 商品列表）。
///
/// 与 [kEcommerceReportEndpoint] 同理：默认为空（不下载），配置后才在
/// 开启开关时拉取商品。商品数据仅存本地加密库，绝不上传用户数据。
const String kEcommerceCatalogEndpoint = '';
