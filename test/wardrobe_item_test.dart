import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/item_measurements.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// [WardrobeItem] 「标签兜底系统」新增字段的序列化 / 反序列化 / copyWith 测试。
///
/// 覆盖：style / customTags（JSON 列）/ aiSuggestedCategory（可空）/
/// isAiVerified（默认 false）的 round-trip 与缺省行为。纯模型测试，无 DB 依赖。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WardrobeItem 标签兜底字段 round-trip', () {
    test('create 默认 isAiVerified=false、customTags=[]', () {
      final WardrobeItem item = WardrobeItem.create(
        name: '蓝外套',
        category: 'outer',
        subcategory: 'jacket',
      );
      expect(item.isAiVerified, isFalse);
      expect(item.customTags, isEmpty);
      expect(item.aiSuggestedCategory, isNull);
      expect(item.style, isEmpty);
    });

    test('toMap -> fromMap 完整还原新增字段', () {
      final DateTime now = DateTime(2026, 8, 29, 12, 0, 0);
      final WardrobeItem item = WardrobeItem(
        id: 'id-1',
        name: '蓝色牛仔外套',
        category: 'outer',
        subcategory: 'jacket',
        color: '蓝色',
        colorHex: '#5B7C99',
        material: '牛仔',
        style: '通勤、休闲',
        customTags: <String>['薄款', '我的自定义标签'],
        aiSuggestedCategory: '外套',
        isAiVerified: true,
        measurements: const ItemMeasurements(
          lengthCm: 70,
          sleeveCm: 60,
          shoulderCm: 46,
        ),
        standardizedImagePath: '/docs/seg_1.jpg',
        createdAt: now,
        updatedAt: now,
      );

      final Map<String, Object?> map = item.toMap();
      expect(map['style'], '通勤、休闲');
      // custom_tags 以 JSON 文本存储。
      expect(map['custom_tags'], isA<String>());
      expect(jsonDecode(map['custom_tags'] as String),
          <String>['薄款', '我的自定义标签']);
      expect(map['ai_suggested_category'], '外套');
      expect(map['is_ai_verified'], 1);
      // measurements 以 JSON 文本存储，只含非空键。
      final Map<String, dynamic> m =
          jsonDecode(map['measurements'] as String) as Map<String, dynamic>;
      expect(m['length'], 70.0);
      expect(m.containsKey('pant'), isFalse);
      expect(map['standardized_image_path'], '/docs/seg_1.jpg');

      final WardrobeItem restored = WardrobeItem.fromMap(map);
      expect(restored.style, '通勤、休闲');
      expect(restored.customTags, <String>['薄款', '我的自定义标签']);
      expect(restored.aiSuggestedCategory, '外套');
      expect(restored.isAiVerified, isTrue);
      // 尺寸与标准化图路径完整还原。
      expect(restored.measurements.lengthCm, 70);
      expect(restored.measurements.sleeveCm, 60);
      expect(restored.measurements.shoulderCm, 46);
      expect(restored.measurements.pantCm, isNull);
      expect(restored.standardizedImagePath, '/docs/seg_1.jpg');
      // 其余字段不受影响。
      expect(restored.id, 'id-1');
      expect(restored.color, '蓝色');
      expect(restored.material, '牛仔');
    });

    test('v13 新列缺失的旧行安全回退（measurements 全空 / 路径空串）', () {
      final WardrobeItem oldRow = WardrobeItem.fromMap(
        <String, Object?>{'id': 'old', 'name': 'n'},
      );
      expect(oldRow.measurements.isEmpty, isTrue);
      expect(oldRow.standardizedImagePath, '');

      final WardrobeItem badJson = WardrobeItem.fromMap(
        <String, Object?>{'id': 'old2', 'name': 'n', 'measurements': 'not-json'},
      );
      expect(badJson.measurements.isEmpty, isTrue);
    });

    test('aiSuggestedCategory=null 与空串均反序列化为 null', () {
      final WardrobeItem fromNull =
          WardrobeItem.fromMap(<String, Object?>{'id': 'x', 'name': 'n',
            'ai_suggested_category': null});
      expect(fromNull.aiSuggestedCategory, isNull);

      final WardrobeItem fromEmpty =
          WardrobeItem.fromMap(<String, Object?>{'id': 'y', 'name': 'n',
            'ai_suggested_category': ''});
      expect(fromEmpty.aiSuggestedCategory, isNull);
    });

    test('custom_tags 列异常 / 空值时安全回退为空列表', () {
      final WardrobeItem badJson = WardrobeItem.fromMap(
        <String, Object?>{'id': 'z', 'name': 'n', 'custom_tags': 'not-json'},
      );
      expect(badJson.customTags, isEmpty);

      final WardrobeItem nullCol = WardrobeItem.fromMap(
        <String, Object?>{'id': 'w', 'name': 'n', 'custom_tags': null},
      );
      expect(nullCol.customTags, isEmpty);
    });

    test('copyWith 仅改目标字段，保持其余不变', () {
      final WardrobeItem base = WardrobeItem.create(
        name: '外套',
        category: 'outer',
        subcategory: 'jacket',
        style: '通勤',
        customTags: <String>['薄款'],
        isAiVerified: false,
      );
      final WardrobeItem updated = base.copyWith(
        style: '通勤、街头',
        isAiVerified: true,
      );
      expect(updated.style, '通勤、街头');
      expect(updated.isAiVerified, isTrue);
      // 未改字段保持。
      expect(updated.category, base.category);
      expect(updated.customTags, base.customTags);
      expect(updated.name, base.name);
    });
  });
}
