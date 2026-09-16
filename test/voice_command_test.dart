import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/providers/voice_provider.dart';

/// VoiceNotifier.resolveItemCommand 语音指令解析测试（纯函数）。
void main() {
  WardrobeItem make(
    String name,
    String category,
    String subcategory, {
    String color = '',
  }) {
    return WardrobeItem.create(
      name: name,
      category: category,
      subcategory: subcategory,
      color: color,
    );
  }

  List<Outfit> outfitsOf(List<WardrobeItem> items) {
    return <Outfit>[
      Outfit(
        id: 'o1',
        items: items
            .map((WardrobeItem e) => OutfitItem(itemId: e.id, item: e))
            .toList(),
        reason: '理由',
        voiceText: '播报',
      ),
    ];
  }

  test('「看看裤子」命中下装品类', () {
    final WardrobeItem tshirt = make('白T恤', 'top', 'tshirt', color: '白');
    final WardrobeItem trousers = make('黑色休闲裤', 'bottom', 'trousers');
    final WardrobeItem sneakers = make('运动鞋', 'shoes', 'sneakers');

    final WardrobeItem? hit = VoiceNotifier.resolveItemCommand(
      '看看裤子',
      outfits: outfitsOf(<WardrobeItem>[tshirt, trousers, sneakers]),
      wardrobe: const <WardrobeItem>[],
    );
    expect(hit, isNotNull);
    expect(hit!.id, trousers.id);
  });

  test('「风衣什么样」命中子分类（推荐组合中）', () {
    final WardrobeItem windbreaker = make('灰色风衣', 'outer', 'windbreaker');
    final WardrobeItem shirt = make('蓝衬衫', 'top', 'shirt');

    final WardrobeItem? hit = VoiceNotifier.resolveItemCommand(
      '风衣什么样',
      outfits: outfitsOf(<WardrobeItem>[windbreaker, shirt]),
      wardrobe: const <WardrobeItem>[],
    );
    expect(hit, isNotNull);
    expect(hit!.id, windbreaker.id);
  });

  test('推荐组合未命中时回退全衣橱搜索', () {
    final WardrobeItem hoodie = make('卫衣', 'top', 'hoodie');

    final WardrobeItem? hit = VoiceNotifier.resolveItemCommand(
      '找找卫衣',
      outfits: const <Outfit>[],
      wardrobe: <WardrobeItem>[hoodie],
    );
    expect(hit, isNotNull);
    expect(hit!.id, hoodie.id);
  });

  test('颜色词「白色」命中白色单品', () {
    final WardrobeItem white = make('白T恤', 'top', 'tshirt', color: '白');
    final WardrobeItem black = make('黑裤子', 'bottom', 'trousers', color: '黑');

    final WardrobeItem? hit = VoiceNotifier.resolveItemCommand(
      '白色那件',
      outfits: outfitsOf(<WardrobeItem>[white, black]),
      wardrobe: const <WardrobeItem>[],
    );
    expect(hit, isNotNull);
    expect(hit!.id, white.id);
  });

  test('无关文本返回 null', () {
    final WardrobeItem tshirt = make('白T恤', 'top', 'tshirt');

    final WardrobeItem? hit = VoiceNotifier.resolveItemCommand(
      '今天天气怎么样',
      outfits: outfitsOf(<WardrobeItem>[tshirt]),
      wardrobe: const <WardrobeItem>[],
    );
    expect(hit, isNull);
  });
}
