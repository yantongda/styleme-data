import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/preset_tags.dart';

/// 预置标签库 + 离线语音解析（[PresetTags.parseTranscript]）测试。
///
/// 不依赖网络 / 资源加载：[PresetTags.load] 在 bundle 缺失时回退内置常量，
/// 解析逻辑完全一致。重点验证需求示例「蓝色牛仔外套，休闲风」的拆解，以及
/// 颜色 → 色值、品类 → 既有分类体系、未匹配片段 → 自定义标签 的兜底行为。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    // 资源缺失（测试环境）时回退内置常量，保证解析可用。
    await PresetTags.load();
  });

  group('预置标签库结构', () {
    test('四个维度分组齐备且顺序正确', () {
      final List<String> keys =
          PresetTags.groups.map((PresetTagGroup g) => g.key).toList();
      expect(keys, <String>['category', 'style', 'color', 'material']);
    });

    test('品类含全部 17 个预设标签', () {
      expect(
        PresetTags.category.tags,
        <String>[
          'T恤', '衬衫', '针织衫', '卫衣', '外套', '风衣', '棉服',
          '牛仔裤', '休闲裤', '短裤', '半身裙', '连衣裙',
          '运动鞋', '皮鞋', '靴子', '凉鞋', '配饰',
        ],
      );
    });

    test('颜色含卡其 / 牛仔蓝，且能映射十六进制', () {
      expect(PresetTags.color.tags, containsAll(<String>['卡其', '牛仔蓝']));
      expect(PresetTags.colorHex('卡其'), isNot(equals('#9E9E9E')));
      expect(PresetTags.colorHex('牛仔蓝'), isNot(equals('#9E9E9E')));
      // 与全局色板一致。
      expect(PresetTags.colorHex('蓝色'), kColorMap['蓝色']);
    });
  });

  group('语音解析 parseTranscript', () {
    test('示例「蓝色牛仔外套，休闲风」拆解正确', () {
      final ParsedTags r = PresetTags.parseTranscript('这件是蓝色牛仔外套，休闲风');
      expect(r.color, '蓝色');
      expect(r.colorHex, kColorMap['蓝色']);
      expect(r.material, '牛仔');
      expect(r.categoryTag, '外套');
      expect(r.categoryBroad, 'outer');
      expect(r.subcategory, 'jacket');
      expect(r.styles, contains('休闲'));
      // 所有片段均被命中，无残留 → 自定义标签为空。
      expect(r.customTags, isEmpty);
      expect(r.isEmpty, isFalse);
    });

    test('连衣裙映射到 top / 连衣裙（中文 sub）', () {
      final ParsedTags r = PresetTags.parseTranscript('红色连衣裙');
      expect(r.color, '红色');
      expect(r.categoryTag, '连衣裙');
      expect(r.categoryBroad, 'top');
      expect(r.subcategory, '连衣裙');
    });

    test('未匹配片段回填为自定义标签（不丢信息）', () {
      final ParsedTags r = PresetTags.parseTranscript('这是一件限量版外套');
      // 「限量版」无法匹配任何预置维度，作为整体进入自定义标签（确定性解析
      // 不做分词，仅剔除已命中标签与填充词，剩余完整片段保留）。
      expect(r.categoryTag, '外套');
      expect(r.customTags, contains('限量版'));
      expect(r.styles, isEmpty);
    });

    test('厚度/季节属性（薄款）不落入 material，而归入自定义', () {
      final ParsedTags r = PresetTags.parseTranscript('薄款白色T恤');
      expect(r.color, '白色');
      // T恤 非材质；薄款 属「厚度/季节」属性 → 不写入 material，归自定义。
      expect(r.material, isNull);
      expect(r.categoryTag, 'T恤');
      expect(r.customTags, contains('薄款'));
    });

    test('空文本返回空结果', () {
      final ParsedTags r = PresetTags.parseTranscript('');
      expect(r.isEmpty, isTrue);
      expect(r.customTags, isEmpty);
    });

    test('categoryTagFor 反查（编辑回填）', () {
      expect(PresetTags.categoryTagFor('outer', 'jacket'), '外套');
      expect(PresetTags.categoryTagFor('shoes', 'sneakers'), '运动鞋');
      expect(PresetTags.categoryTagFor('top', '无此子分类'), isNull);
    });
  });
}
