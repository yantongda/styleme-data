import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/voice_capture_parser.dart';

/// 语音录入解析纯函数测试（描述 / 位置 / 身高体重）。
void main() {
  group('parseItemDescription 描述解析', () {
    test('「白色T恤」→ top/tshirt/白色', () {
      final ItemDescription d =
          VoiceCaptureParser.parseItemDescription('白色T恤');
      expect(d.category, 'top');
      expect(d.subcategory, 'tshirt');
      expect(d.color, '白色');
      expect(d.name, '白色T恤');
    });

    test('「蓝色牛仔裤」→ bottom/jeans/蓝色', () {
      final ItemDescription d =
          VoiceCaptureParser.parseItemDescription('蓝色牛仔裤');
      expect(d.category, 'bottom');
      expect(d.subcategory, 'jeans');
      expect(d.color, '蓝色');
    });

    test('「一件黑色的外套」→ outer/黑色（品类词兜底）', () {
      final ItemDescription d =
          VoiceCaptureParser.parseItemDescription('一件黑色的外套');
      expect(d.category, 'outer');
      expect(d.color, '黑色');
    });

    test('「运动鞋」→ shoes 品类词', () {
      final ItemDescription d =
          VoiceCaptureParser.parseItemDescription('运动鞋');
      expect(d.category, 'shoes');
    });

    test('无关键词 → 默认上衣', () {
      final ItemDescription d =
          VoiceCaptureParser.parseItemDescription('帮我看看');
      expect(d.category, 'top');
    });
  });

  group('parseStorageLocation 位置解析', () {
    test('「挂在主卧衣柜的挂区」→ 主卧/衣柜/挂区', () {
      final StorageLocation loc =
          VoiceCaptureParser.parseStorageLocation('挂在主卧衣柜的挂区');
      expect(loc.room, '主卧');
      expect(loc.furniture, '衣柜');
      expect(loc.zone, '挂区');
    });

    test('「放在玄关鞋柜」→ 玄关/鞋柜', () {
      final StorageLocation loc =
          VoiceCaptureParser.parseStorageLocation('放在玄关鞋柜');
      expect(loc.room, '玄关');
      expect(loc.furniture, '鞋柜');
    });

    test('「卧室衣柜」→ 主卧（口语映射）/衣柜', () {
      final StorageLocation loc =
          VoiceCaptureParser.parseStorageLocation('放卧室衣柜');
      expect(loc.room, '主卧');
      expect(loc.furniture, '衣柜');
    });

    test('「第三层」→ layer 第3层', () {
      final StorageLocation loc =
          VoiceCaptureParser.parseStorageLocation('挂在衣柜第三层');
      expect(loc.layer, '第3层');
    });

    test('无位置词 → 全部为空', () {
      final StorageLocation loc =
          VoiceCaptureParser.parseStorageLocation('随便放');
      expect(loc.room, '');
      expect(loc.furniture, '');
      expect(loc.zone, '');
    });
  });

  group('parseBodyNumbers 身高体重解析', () {
    test('「身高175体重65」→ (175, 65)', () {
      final (double?, double?) r =
          VoiceCaptureParser.parseBodyNumbers('身高175体重65');
      expect(r.$1, 175);
      expect(r.$2, 65);
    });

    test('「175，65」→ (175, 65)（裸数字）', () {
      final (double?, double?) r =
          VoiceCaptureParser.parseBodyNumbers('175，65');
      expect(r.$1, 175);
      expect(r.$2, 65);
    });

    test('无数字 → (null, null)', () {
      final (double?, double?) r =
          VoiceCaptureParser.parseBodyNumbers('我不知道');
      expect(r.$1, isNull);
      expect(r.$2, isNull);
    });
  });
}
