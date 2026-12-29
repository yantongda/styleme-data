// 由 tool/wardrobe_assets/gen_flutter_manifest.py 生成，勿手改。
// 仅收录 items.csv 中状态=已生成的授权图（512x512），其余品类回退色块示意图。
library;

const String kAsset01TopMain = 'assets/gallery/01-Top_main.png';
const String kAsset01BottomMain = 'assets/gallery/01-Bottom_main.png';
const String kAsset01BagMain = 'assets/gallery/01-Bag_main.png';
const String kAsset01OuterMain = 'assets/gallery/01-Outer_main.png';
const String kAsset01ShoesMain = 'assets/gallery/01-Shoes_main.png';
const String kAsset02TopMain = 'assets/gallery/02-Top_main.png';
const String kAsset02BottomMain = 'assets/gallery/02-Bottom_main.png';
const String kAsset02BagMain = 'assets/gallery/02-Bag_main.png';
const String kAsset02OuterMain = 'assets/gallery/02-Outer_main.png';
const String kAsset02ShoesMain = 'assets/gallery/02-Shoes_main.png';
const String kAsset03TopMain = 'assets/gallery/03-Top_main.png';
const String kAsset03BagMain = 'assets/gallery/03-Bag_main.png';
const String kAsset04TopMain = 'assets/gallery/04-Top_main.png';
const String kAsset04OuterMain = 'assets/gallery/04-Outer_main.png';

const String kAsset01TopDetail = 'assets/gallery/01-Top_detail.png';
const String kAsset01BottomDetail = 'assets/gallery/01-Bottom_detail.png';
const String kAsset01BagDetail = 'assets/gallery/01-Bag_detail.png';
const String kAsset01OuterDetail = 'assets/gallery/01-Outer_detail.png';
const String kAsset01ShoesDetail = 'assets/gallery/01-Shoes_detail.png';
const String kAsset02TopDetail = 'assets/gallery/02-Top_detail.png';
const String kAsset02BottomDetail = 'assets/gallery/02-Bottom_detail.png';
const String kAsset02BagDetail = 'assets/gallery/02-Bag_detail.png';
const String kAsset02OuterDetail = 'assets/gallery/02-Outer_detail.png';
const String kAsset02ShoesDetail = 'assets/gallery/02-Shoes_detail.png';
const String kAsset03TopDetail = 'assets/gallery/03-Top_detail.png';
const String kAsset03BagDetail = 'assets/gallery/03-Bag_detail.png';
const String kAsset04TopDetail = 'assets/gallery/04-Top_detail.png';

const Map<String, String> kAuthorizedMainImages = <String, String>{
  '01-上衣': kAsset01TopMain,
  '01-下装': kAsset01BottomMain,
  '01-包': kAsset01BagMain,
  '01-外套': kAsset01OuterMain,
  '01-鞋': kAsset01ShoesMain,
  '02-上衣': kAsset02TopMain,
  '02-下装': kAsset02BottomMain,
  '02-包': kAsset02BagMain,
  '02-外套': kAsset02OuterMain,
  '02-鞋': kAsset02ShoesMain,
  '03-上衣': kAsset03TopMain,
  '03-包': kAsset03BagMain,
  '04-上衣': kAsset04TopMain,
  '04-外套': kAsset04OuterMain,
};

const Map<String, String> kAuthorizedDetailImages = <String, String>{
  '01-上衣': kAsset01TopDetail,
  '01-下装': kAsset01BottomDetail,
  '01-包': kAsset01BagDetail,
  '01-外套': kAsset01OuterDetail,
  '01-鞋': kAsset01ShoesDetail,
  '02-上衣': kAsset02TopDetail,
  '02-下装': kAsset02BottomDetail,
  '02-包': kAsset02BagDetail,
  '02-外套': kAsset02OuterDetail,
  '02-鞋': kAsset02ShoesDetail,
  '03-上衣': kAsset03TopDetail,
  '03-包': kAsset03BagDetail,
  '04-上衣': kAsset04TopDetail,
};

// 60 维多标签核心（ml/attributes_schema.py）命中的显著标签
const Map<String, List<String>> kAuthorizedCoreLabels = <String, List<String>>{
  '01-上衣': <String>['灰', '通勤', '春', '羊毛', '上班', '无袖', '常规', '中性', '纯色'],
  '01-下装': <String>['灰', '通勤', '春', '羊毛', '上班', '无袖', '常规', '中性', '纯色'],
  '01-包': <String>['灰', '通勤', '皮革', '春', '上班', '长袖', '常规', '中性', '纯色'],
  '01-外套': <String>['灰', '通勤', '春', '羊毛', '上班', '长袖', '常规', '中性', '纯色'],
  '01-鞋': <String>['棕', '通勤', '皮革', '春', '上班', '无袖', '常规', '中性', '纯色'],
  '02-上衣': <String>['白', '春', '约会', '麻', '简约', '长袖', '常规', '中性', '纯色'],
  '02-下装': <String>['米', '春', '约会', '麻', '简约', '长袖', '常规', '中性', '纯色'],
  '02-包': <String>['白', '春', '棉', '简约', '日常', '长袖', '常规', '中性', '纯色'],
  '02-外套': <String>['白', '春', '棉', '简约', '日常', '长袖', '常规', '中性', '纯色'],
  '02-鞋': <String>['棕', '春', '约会', '麻', '简约', '长袖', '常规', '中性', '纯色'],
  '03-上衣': <String>['蓝', '复古', '短款', '春', '日常', '棉', '长袖', '中性', '纯色'],
  '03-下装': <String>['蓝', '复古', '日常', '棉', '冬', '长袖', '常规', '中性', '纯色'],
  '03-包': <String>['棕', '复古', '日常', '牛仔', '春', '长袖', '常规', '中性', '纯色'],
  '03-外套': <String>['白', '复古', '春', '日常', '棉', '长袖', '常规', '中性', '纯色'],
  '03-鞋': <String>['棕', '复古', '秋', '日常', '牛仔', '长袖', '常规', '中性', '纯色'],
  '04-上衣': <String>['黑', '通勤', '拼接', '短袖', '春', '涤纶', '上班', '常规', '中性'],
  '04-下装': <String>['黑', '街头', '短袖', '日常', '涤纶', '夏', '常规', '中性', '纯色'],
  '04-包': <String>['黑', '通勤', '涤纶', '冬', '上班', '长袖', '常规', '中性', '纯色'],
  '04-外套': <String>['黑', '街头', '春', '运动', '涤纶', '长袖', '常规', '中性', '纯色'],
  '04-鞋': <String>['黑', '街头', '日常', '涤纶', '冬', '长袖', '常规', '中性', '纯色'],
  '05-上衣': <String>['灰', '休闲', '春', '运动', '涤纶', '无袖', '常规', '中性', '纯色'],
  '05-下装': <String>['灰', '休闲', '春', '运动', '棉', '无袖', '常规', '中性', '纯色'],
  '05-包': <String>['灰', '休闲', '运动', '涤纶', '春', '长袖', '常规', '中性', '纯色'],
  '05-外套': <String>['灰', '通勤', '拼接', '春', '运动', '涤纶', '无袖', '常规', '中性'],
  '05-鞋': <String>['白', '休闲', '日常', '涤纶', '夏', '无袖', '常规', '中性', '纯色'],
  '06-上衣': <String>['白', '春', '丝', '简约', '日常', '长袖', '常规', '中性', '纯色'],
  '06-下装': <String>['白', '春', '丝', '简约', '日常', '长袖', '常规', '中性', '纯色'],
  '06-包': <String>['白', '简约', '丝', '春', '日常', '长袖', '常规', '中性', '纯色'],
  '06-外套': <String>['春', '棉', '蓝', '简约', '日常', '长袖', '常规', '中性', '纯色'],
  '06-鞋': <String>['黑', '日常', '棉', '简约', '春', '长袖', '常规', '中性', '纯色'],
  '07-上衣': <String>['绿', '长袖', '春', '休闲', '涤纶', '运动', '常规', '中性', '格子'],
  '07-下装': <String>['棕', '休闲', '棉', '冬', '运动', '无袖', '常规', '中性', '纯色'],
  '07-包': <String>['绿', '休闲', '涤纶', '冬', '运动', '长袖', '常规', '中性', '格子'],
  '07-外套': <String>['绿', '长袖', '秋', '休闲', '涤纶', '运动', '常规', '中性', '纯色'],
  '07-鞋': <String>['棕', '休闲', '皮革', '冬', '运动', '无袖', '常规', '中性', '纯色'],
  '08-上衣': <String>['红', '复古', '秋', '日常', '棉', '长袖', '常规', '中性', '格子'],
  '08-下装': <String>['红', '复古', '秋', '日常', '羊毛', '长袖', '常规', '中性', '格子'],
  '08-包': <String>['蓝', '复古', '秋', '日常', '皮革', '长袖', '常规', '中性', '纯色'],
  '08-外套': <String>['白', '通勤', '短款', '秋', '羊毛', '上班', '长袖', '中性', '格子'],
  '08-鞋': <String>['白', '复古', '秋', '日常', '皮革', '长袖', '常规', '中性', '纯色'],
};

/// 来自 taxonomy.json 的流行风格条目（active=已排期，planned=趋势候选）
class TrendStyle {
  const TrendStyle({required this.id, required this.name, required this.status,
      required this.segment, required this.color, required this.hex});
  final String id;
  final String name;
  final String status;
  final String segment;
  final String color;
  final String hex;
  bool get isTrend => status == 'planned';
}

// 当前流行趋势池（来自 taxonomy.json，改数据即改推荐）
const List<TrendStyle> kTrendCatalog = <TrendStyle>[
  TrendStyle(id: '01', name: '极简通勤', status: 'active', segment: '克制利落、低饱和、clean tailoring 质感', color: '燕麦灰', hex: '#B9B2A6'),
  TrendStyle(id: '02', name: '法式松弛', status: 'active', segment: '柔和慵懒、轻水洗、自然褶皱', color: '奶油白', hex: '#F1E9DA'),
  TrendStyle(id: '03', name: '美式复古', status: 'active', segment: '做旧水洗、重磅棉、工装车线', color: '靛蓝', hex: '#3C5473'),
  TrendStyle(id: '04', name: '街头机能', status: 'active', segment: '哑光防泼水、结构拼接、束带', color: '炭黑', hex: '#333436'),
  TrendStyle(id: '05', name: '运动休闲', status: 'active', segment: '弹力针织、透气网眼、轻量', color: '雾灰蓝', hex: '#9AAEBB'),
  TrendStyle(id: '06', name: '新中式', status: 'active', segment: '提花暗纹、立领盘扣、留白意境', color: '月白', hex: '#E4E8E6'),
  TrendStyle(id: '07', name: '户外山系', status: 'active', segment: '耐磨格纹、多口袋、大地色', color: '苔绿', hex: '#6F7A5E'),
  TrendStyle(id: '08', name: '复古学院', status: 'active', segment: '挺括呢料、格纹、金属徽章位(空白)', color: '酒红格', hex: '#7C3B45'),
  TrendStyle(id: '09', name: '静奢老钱', status: 'planned', segment: '低调质感、克制的贵气、天然纤维光泽', color: '驼色', hex: '#C6A982'),
  TrendStyle(id: '10', name: 'Clean Fit', status: 'planned', segment: '干净合身、无多余装饰、纯色利落', color: '象牙白', hex: '#F2EDE3'),
  TrendStyle(id: '11', name: '城市通勤', status: 'planned', segment: '挺括耐看、轻便好活动、低饱和', color: '石墨灰', hex: '#6F7175'),
  TrendStyle(id: '12', name: '多巴胺', status: 'planned', segment: '明快撞色、轻盈愉悦、高饱和点缀', color: '珊瑚橙', hex: '#E8835C'),
  TrendStyle(id: '13', name: '芭蕾风', status: 'planned', segment: '柔软薄纱、缎带、收腰蓬裙', color: '雾粉', hex: '#E6C9CE'),
  TrendStyle(id: '14', name: 'City Boy', status: 'planned', segment: '宽松层次、工装口袋、日系休闲', color: '橄榄绿', hex: '#6E7756'),
  TrendStyle(id: '15', name: '轻户外', status: 'planned', segment: '轻量防水、速干、城市到山野两穿', color: '鼠尾草绿', hex: '#9BA88F'),
  TrendStyle(id: '16', name: '复古港风', status: 'planned', segment: '高腰宽肩、水洗牛仔、浓烈配色', color: '酒红', hex: '#8C3B42'),
  TrendStyle(id: '17', name: '温柔知性', status: 'planned', segment: '柔和垂坠、浅色系、细针织', color: '藕粉', hex: '#D9B8B0'),
  TrendStyle(id: '18', name: 'Y2K 回潮', status: 'planned', segment: '金属光泽、低腰、机能配饰', color: '银灰', hex: '#BFC4C8'),
  TrendStyle(id: '19', name: '度假慵懒', status: 'planned', segment: '透气轻薄、宽松飘逸、自然褶皱', color: '海盐蓝', hex: '#A8C4D4'),
  TrendStyle(id: '20', name: '国风新锐', status: 'planned', segment: '改良立领、现代剪裁、暗纹提花', color: '黛青', hex: '#4F6472'),
];

const Map<String, String> kAuthorizedStyleByCode = <String, String>{
  '01-上衣': '极简通勤',
  '01-下装': '极简通勤',
  '01-包': '极简通勤',
  '01-外套': '极简通勤',
  '01-鞋': '极简通勤',
  '02-上衣': '法式松弛',
  '02-下装': '法式松弛',
  '02-包': '法式松弛',
  '02-外套': '法式松弛',
  '02-鞋': '法式松弛',
  '03-上衣': '美式复古',
  '03-包': '美式复古',
  '04-上衣': '街头机能',
  '04-外套': '街头机能',
};
