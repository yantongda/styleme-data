// 由 tool/wardrobe_assets/gen_flutter_manifest.py 生成，勿手改。
// 仅收录 items.csv 中状态=已生成的授权图（512x512），其余品类回退色块示意图。
library;

const String kAsset01TopMain = 'assets/gallery/01-Top_main.png';
const String kAsset01BottomMain = 'assets/gallery/01-Bottom_main.png';
const String kAsset02TopMain = 'assets/gallery/02-Top_main.png';
const String kAsset02ShoesMain = 'assets/gallery/02-Shoes_main.png';
const String kAsset03TopMain = 'assets/gallery/03-Top_main.png';
const String kAsset03BagMain = 'assets/gallery/03-Bag_main.png';
const String kAsset04TopMain = 'assets/gallery/04-Top_main.png';
const String kAsset04OuterMain = 'assets/gallery/04-Outer_main.png';

const String kAsset01TopDetail = 'assets/gallery/01-Top_detail.png';
const String kAsset01BottomDetail = 'assets/gallery/01-Bottom_detail.png';
const String kAsset02TopDetail = 'assets/gallery/02-Top_detail.png';
const String kAsset02ShoesDetail = 'assets/gallery/02-Shoes_detail.png';
const String kAsset03TopDetail = 'assets/gallery/03-Top_detail.png';
const String kAsset03BagDetail = 'assets/gallery/03-Bag_detail.png';
const String kAsset04TopDetail = 'assets/gallery/04-Top_detail.png';

const Map<String, String> kAuthorizedMainImages = <String, String>{
  '01-上衣': kAsset01TopMain,
  '01-下装': kAsset01BottomMain,
  '02-上衣': kAsset02TopMain,
  '02-鞋': kAsset02ShoesMain,
  '03-上衣': kAsset03TopMain,
  '03-包': kAsset03BagMain,
  '04-上衣': kAsset04TopMain,
  '04-外套': kAsset04OuterMain,
};

const Map<String, String> kAuthorizedDetailImages = <String, String>{
  '01-上衣': kAsset01TopDetail,
  '01-下装': kAsset01BottomDetail,
  '02-上衣': kAsset02TopDetail,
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
