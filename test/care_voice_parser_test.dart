import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/care_voice_parser.dart';
import 'package:styleme/services/care_knowledge.dart';

void main() {
  group('parseCareVoiceCommand', () {
    test('「这件怎么洗」命中且不点名材质', () {
      final CareVoiceIntent r = parseCareVoiceCommand('这件怎么洗');
      expect(r.matched, isTrue);
      expect(r.materialHint, isEmpty);
    });

    test('点名材质 / 品类 → 映射到知识库材质 label', () {
      expect(parseCareVoiceCommand('毛衣怎么洗').materialHint, '针织');
      expect(parseCareVoiceCommand('羽绒服怎么护理').materialHint, '羽绒');
      expect(parseCareVoiceCommand('牛仔裤怎么洗').materialHint, '牛仔');
      expect(parseCareVoiceCommand('皮鞋怎么保养').materialHint, '皮革');
      expect(parseCareVoiceCommand('真丝衬衫怎么洗').materialHint, '丝绸');
      expect(parseCareVoiceCommand('纯棉T恤怎么洗').materialHint, '棉');
    });

    test('长词优先：「羽绒服」不被「羽绒」截胡、「牛仔裤」不被「牛仔」截胡', () {
      // 词表本身按长词优先排列；此处验证映射结果为具体材质而非中间词。
      expect(parseCareVoiceCommand('羽绒服怎么洗').materialHint, '羽绒');
      expect(parseCareVoiceCommand('牛仔裤怎么洗').materialHint, '牛仔');
    });

    test('触发词变体均可命中', () {
      expect(parseCareVoiceCommand('这件衣服怎么洗').matched, isTrue);
      expect(parseCareVoiceCommand('羊绒衫如何保养').matched, isTrue);
      expect(parseCareVoiceCommand('这件怎么熨').matched, isTrue);
      expect(parseCareVoiceCommand('丝绸怎么收纳').matched, isTrue);
    });

    test('生命周期 / 维护类指令让路（不双响应）', () {
      expect(parseCareVoiceCommand('衣服洗好了').matched, isFalse);
      expect(parseCareVoiceCommand('衬衫洗完了，归位了').matched, isFalse);
      expect(parseCareVoiceCommand('蓝色衬衫放进洗衣篮').matched, isFalse);
      expect(parseCareVoiceCommand('把衣服送去洗').matched, isFalse);
    });

    test('非护理指令不命中', () {
      expect(parseCareVoiceCommand('今天穿什么').matched, isFalse);
      expect(parseCareVoiceCommand('给我搭配一套通勤').matched, isFalse);
      expect(parseCareVoiceCommand('打开衣橱').matched, isFalse);
      expect(parseCareVoiceCommand('换个姿势').matched, isFalse);
      expect(parseCareVoiceCommand('').matched, isFalse);
    });
  });

  group('解析器与知识库一致性', () {
    final CareKnowledgeData data = CareKnowledgeService.parse(
      File('assets/care/care_knowledge.json').readAsStringSync(),
    );

    test('kCareMaterialHints 的每个映射值都能在知识库命中', () {
      final Set<String> labels = kCareMaterialHints.values.toSet();
      for (final String label in labels) {
        final List<CareMaterialEntry> hits =
            CareKnowledgeService.matchMaterials(data.materials, label);
        expect(
          hits,
          isNotEmpty,
          reason: '口语词映射到「$label」，但知识库没有该材质条目',
        );
      }
    });

    test('每个口语词经映射后都能得到非空护理要点', () {
      kCareMaterialHints.forEach((String word, String label) {
        final List<CareMaterialEntry> hits =
            CareKnowledgeService.matchMaterials(data.materials, label);
        expect(hits.first.wash, isNotEmpty, reason: '口语词「$word」应能播报洗涤要点');
      });
    });
  });
}
