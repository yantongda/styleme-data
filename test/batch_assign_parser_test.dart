import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/batch_assign_parser.dart';
import 'package:styleme/models/storage_furniture.dart';
import 'package:styleme/models/wardrobe_item.dart';

/// [parseBatchAssignments] 批量归位语句解析测试。
///
/// 覆盖规格语句：「A区挂杆都是衬衫」「B区第2层是裤子」「鞋子都在鞋柜第2层」，
/// 以及泛指词、并列分句、去重、无效输入回退。纯 Dart 测试，无 DB 依赖。
StorageZone _zone(String id, String name) {
  final DateTime now = DateTime(2026, 8, 29);
  return StorageZone(
    id: id,
    furnitureId: 'f1',
    zoneName: name,
    zoneType: 'shelf',
    x1: 0,
    y1: 0,
    x2: 1,
    y2: 0.5,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
  );
}

WardrobeItem _item(String id, String name, String category, String subcategory,
    {List<String> tags = const <String>[]}) {
  final DateTime now = DateTime(2026, 8, 29);
  return WardrobeItem(
    id: id,
    name: name,
    category: category,
    subcategory: subcategory,
    customTags: tags,
    createdAt: now,
    updatedAt: now,
  );
}

/// 测试衣橱：衬衫 / 牛仔裤 / 运动鞋 / 连衣裙。
List<WardrobeItem> get _items => <WardrobeItem>[
      _item('i1', '蓝衬衫', 'top', 'shirt'),
      _item('i2', '直筒牛仔裤', 'bottom', 'jeans'),
      _item('i3', '白运动鞋', 'shoes', 'sneakers'),
      _item('i4', '', 'top', '连衣裙'),
    ];

void main() {
  group('分区在前的句式', () {
    test('「A区挂杆都是衬衫」→ A区 × 衬衫', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: 'A区挂杆都是衬衫',
        zones: <StorageZone>[_zone('z1', 'A区'), _zone('z2', 'B区')],
        items: _items,
      );
      expect(r, hasLength(1));
      expect(r.first.zoneId, 'z1');
      expect(r.first.keyword, '衬衫');
      expect(r.first.itemIds, <String>['i1']);
    });

    test('「B区第2层是裤子」→ 取最长命中的分区名（第2层），裤类全中', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: 'B区第2层是裤子',
        zones: <StorageZone>[
          _zone('z1', 'A区'),
          _zone('z2', 'B区'),
          _zone('z3', '第2层'),
        ],
        items: _items,
      );
      expect(r, hasLength(1));
      expect(r.first.zoneId, 'z3'); // 第2层 比 B区 更长、更具体。
      expect(r.first.itemIds, <String>['i2']); // 「裤子」→牛仔裤（子→裤剥离）。
    });
  });

  group('衣物在前的句式', () {
    test('「鞋子都在鞋柜第2层」→ 剔除家具名后命中运动鞋', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: '鞋子都在鞋柜第2层',
        zones: <StorageZone>[_zone('z1', '第1层'), _zone('z2', '第2层')],
        items: _items,
        furnitureName: '鞋柜',
      );
      expect(r, hasLength(1));
      expect(r.first.zoneId, 'z2');
      expect(r.first.itemIds, <String>['i3']);
    });
  });

  group('泛指与并列', () {
    test('「衣服都在A区」→ 全部单品归 A区', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: '衣服都在A区',
        zones: <StorageZone>[_zone('z1', 'A区')],
        items: _items,
      );
      expect(r, hasLength(1));
      expect(r.first.itemIds, hasLength(4));
    });

    test('「A区是衬衫，B区第2层放鞋子」→ 并列分配不重叠', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: 'A区是衬衫，B区第2层放鞋子',
        zones: <StorageZone>[
          _zone('z1', 'A区'),
          _zone('z2', 'B区'),
          _zone('z3', '第2层'),
        ],
        items: _items,
      );
      expect(r, hasLength(2));
      expect(r[0].zoneId, 'z1');
      expect(r[0].itemIds, <String>['i1']);
      expect(r[1].zoneId, 'z3');
      expect(r[1].itemIds, <String>['i3']);
    });
  });

  group('无效输入回退', () {
    test('未命中分区 → 空列表', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: '厨房都是衬衫',
        zones: <StorageZone>[_zone('z1', 'A区')],
        items: _items,
      );
      expect(r, isEmpty);
    });

    test('未命中衣物 → 空列表', () {
      final List<BatchAssignment> r = parseBatchAssignments(
        text: 'A区都是帽子',
        zones: <StorageZone>[_zone('z1', 'A区')],
        items: _items,
      );
      expect(r, isEmpty);
    });

    test('空文本 / 空分区 / 空衣橱 → 空列表', () {
      final List<StorageZone> zones = <StorageZone>[_zone('z1', 'A区')];
      expect(
        parseBatchAssignments(text: '', zones: zones, items: _items),
        isEmpty,
      );
      expect(
        parseBatchAssignments(text: 'A区是衬衫', zones: <StorageZone>[], items: _items),
        isEmpty,
      );
      expect(
        parseBatchAssignments(text: 'A区是衬衫', zones: zones, items: <WardrobeItem>[]),
        isEmpty,
      );
    });
  });
}
