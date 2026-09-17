import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/preset_tags.dart';
import 'package:styleme/services/care_knowledge.dart';

const String _sampleJson = '''
{
  "version": 2,
  "materials": [
    {
      "key": "cotton", "label": "棉", "aliases": ["棉", "纯棉"],
      "summary": "亲肤好打理", "washFrequency": "穿 2~3 次洗",
      "wash": ["30℃ 机洗"], "dry": ["抖平晾晒"], "iron": ["垫布中温熨"],
      "store": ["干透收纳"], "warn": ["深色先过水"]
    },
    {
      "key": "hemp", "label": "麻", "aliases": ["麻", "亚麻"],
      "summary": "怕暴晒", "washFrequency": "穿 1~2 次洗",
      "wash": ["30℃ 以下轻柔"], "dry": ["阴干"], "iron": ["高温喷水熨"],
      "store": ["宽松折叠"], "warn": ["暴晒发脆"]
    },
    {
      "key": "silk", "label": "丝绸", "aliases": ["丝绸", "真丝"],
      "summary": "娇贵", "washFrequency": "贴身穿 1 次即洗",
      "wash": ["冷水手洗"], "dry": ["阴干"], "iron": ["低温垫布"],
      "store": ["挂存"], "warn": ["香水伤料"]
    }
  ],
  "general": {
    "wash": ["看洗标", "深浅色分开"],
    "dry": ["翻面阴干"]
  },
  "categoryTips": {
    "outer": ["外套不必每穿必洗"],
    "shoes": ["鞋不可整只浸泡"]
  }
}
''';

void main() {
  group('CareKnowledgeData.parse', () {
    test('解析字段完整且类型正确', () {
      final CareKnowledgeData data = CareKnowledgeService.parse(_sampleJson);
      expect(data.version, 2);
      expect(data.materials.length, 3);
      final CareMaterialEntry cotton = data.materials.first;
      expect(cotton.key, 'cotton');
      expect(cotton.label, '棉');
      expect(cotton.aliases, contains('纯棉'));
      expect(cotton.wash, hasLength(1));
      expect(cotton.dry, isNotEmpty);
      expect(cotton.iron, isNotEmpty);
      expect(cotton.store, isNotEmpty);
      expect(cotton.warn, isNotEmpty);
      expect(data.general['wash'], contains('看洗标'));
      expect(data.categoryTips['outer'], isNotEmpty);
    });

    test('坏 JSON 与空数据降级为 empty（不抛异常）', () {
      expect(CareKnowledgeService.parse('not json at all').materials, isEmpty);
      expect(CareKnowledgeService.parse('[]').general, isEmpty);
      expect(CareKnowledgeService.parse('null').materials, isEmpty);
    });
  });

  group('材质匹配 matchMaterials', () {
    final List<CareMaterialEntry> materials =
        CareKnowledgeService.parse(_sampleJson).materials;

    test('精确命中（含同义词）', () {
      expect(CareKnowledgeService.matchMaterials(materials, '纯棉'), hasLength(1));
      expect(
        CareKnowledgeService.matchMaterials(materials, '真丝').first.key,
        'silk',
      );
    });

    test('子串多命中：棉麻混纺同时命中棉与麻（按声明顺序）', () {
      final List<CareMaterialEntry> hits =
          CareKnowledgeService.matchMaterials(materials, '棉麻混纺');
      expect(hits.map((CareMaterialEntry e) => e.key).toList(),
          <String>['cotton', 'hemp']);
    });

    test('未知材质与空材质均不命中', () {
      expect(CareKnowledgeService.matchMaterials(materials, '玻璃'), isEmpty);
      expect(CareKnowledgeService.matchMaterials(materials, ''), isEmpty);
      expect(CareKnowledgeService.matchMaterials(materials, '   '), isEmpty);
    });
  });

  group('CareAdvice', () {
    final CareKnowledgeData data = CareKnowledgeService.parse(_sampleJson);

    test('命中：headline 为材质名、generalGroups 为空', () {
      final List<CareMaterialEntry> hits =
          CareKnowledgeService.matchMaterials(data.materials, '棉');
      final CareAdvice advice = CareAdvice(
        materials: hits,
        generalGroups: const <String, List<String>>{},
        categoryTips: data.categoryTips['outer'] ?? const <String>[],
      );
      expect(advice.matched, isTrue);
      expect(advice.headline, '棉');
      expect(advice.primary!.wash, isNotEmpty);
      expect(advice.generalGroups, isEmpty);
      expect(advice.categoryTips, contains('外套不必每穿必洗'));
    });

    test('未命中：headline 为通用建议、generalGroups 非空', () {
      final CareAdvice advice = CareAdvice(
        materials: const <CareMaterialEntry>[],
        generalGroups: data.general,
        categoryTips: const <String>[],
      );
      expect(advice.matched, isFalse);
      expect(advice.headline, '通用建议');
      expect(advice.generalGroups['wash'], isNotEmpty);
      expect(advice.primary, isNull);
    });
  });

  group('内置资产完整性', () {
    test('assets/care/care_knowledge.json 存在且可解析', () {
      final File f = File('assets/care/care_knowledge.json');
      expect(f.existsSync(), isTrue, reason: '护理知识资产文件应存在');
      final CareKnowledgeData data = CareKnowledgeService.parse(f.readAsStringSync());
      expect(data.version, greaterThanOrEqualTo(1));
      expect(data.materials, isNotEmpty);
      expect(data.general['wash'], isNotEmpty);
    });

    test('覆盖标签兜底系统的全部真实材质', () {
      final CareKnowledgeData data = CareKnowledgeService.parse(
        File('assets/care/care_knowledge.json').readAsStringSync(),
      );
      for (final String m in PresetTags.kRealMaterials) {
        final List<CareMaterialEntry> hits =
            CareKnowledgeService.matchMaterials(data.materials, m);
        expect(hits, isNotEmpty, reason: '材质「$m」应有对应护理知识');
      }
    });

    test('五大品类均有补充提示', () {
      final CareKnowledgeData data = CareKnowledgeService.parse(
        File('assets/care/care_knowledge.json').readAsStringSync(),
      );
      for (final String category in <String>['top', 'bottom', 'outer', 'shoes', 'accessory']) {
        expect(
          data.categoryTips[category],
          isNotEmpty,
          reason: '品类「$category」应有护理补充提示',
        );
      }
    });
  });
}
