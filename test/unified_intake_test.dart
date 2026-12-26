// 零录入建档：照片自动识色 → 本地衣橱 → 右上角小数字测试。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/inference.dart';
import 'package:styleme/core/unified/intake.dart';
import 'package:styleme/core/unified/platform.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/core/unified/wardrobe_draft.dart';
import 'package:styleme/widgets/unified/contour_stage.dart';
import 'package:styleme/widgets/unified/mirror_center_stage.dart';

class _FakePort extends UnifiedPlatformPort {
  final List<WardrobeDraft> items = [];

  @override
  Future<DeviceCapabilities> detectCapabilities() async =>
      const DeviceCapabilities(ramGb: 4, web: false);

  @override
  UnifiedStorage createStorage() => InMemoryUnifiedStorage();

  @override
  WardrobeCountSource createCountSource() => _FakeCountSource(items);

  @override
  Future<String?> pickImage() async => null;

  @override
  Future<List<int>?> pickImageBytes() async {
    final image = img.Image(width: 40, height: 40);
    img.fill(image, color: img.ColorRgb8(59, 98, 143)); // 蓝色
    return img.encodeJpg(image);
  }

  @override
  Future<void> saveWardrobeItem(WardrobeDraft draft) async {
    items.add(draft);
  }
}

class _FakeCountSource implements WardrobeCountSource {
  const _FakeCountSource(this.items);

  final List<WardrobeDraft> items;

  @override
  Future<Map<OutfitSlot, int>> countsBySlot() async {
    final counts = {for (final s in OutfitSlot.values) s: 0};
    for (final item in items) {
      final slot = switch (item.category) {
        'top' || 'outer' => OutfitSlot.top,
        'bottom' => OutfitSlot.bottom,
        'shoes' => OutfitSlot.shoes,
        _ => OutfitSlot.jewel,
      };
      counts[slot] = (counts[slot] ?? 0) + 1;
    }
    return counts;
  }
}

void main() {
  test('中心区域均色映射到粗色系', () {
    final image = img.Image(width: 60, height: 60);
    img.fill(image, color: img.ColorRgb8(59, 98, 143)); // 蓝
    expect(dominantColorOf(image).name, '蓝');
    img.fill(image, color: img.ColorRgb8(232, 223, 208)); // 米
    expect(dominantColorOf(image).name, '米');
  });

  test('拍照建档无表单：自动识色、保存、小数字更新', () async {
    final port = _FakePort();
    final service = WardrobeIntakeService(port: port);
    final draft = await service.capture(category: 'top');
    expect(draft, isNotNull);
    expect(draft!.color, '蓝');
    expect(draft.imageBytes, isNotEmpty);
    expect(port.items.length, 1);

    final catalog = mergeWardrobeCounts(
      defaultDemoCatalog(),
      await service.counts(),
    );
    expect(catalog[OutfitSlot.top]!.options.first.countInWardrobe, 1);
    expect(catalog[OutfitSlot.shoes]!.options.first.countInWardrobe, 2);
  });

  test('轻确认：拍照先猜大类，点一下改成下装后再落库', () async {
    final port = _FakePort();
    final service = WardrobeIntakeService(port: port);
    final draft = await service.captureDraft();
    expect(draft, isNotNull);
    expect(draft!.category, 'top');
    expect(port.items, isEmpty);

    final confirmed = draft.copyWith(category: 'bottom');
    await service.saveDraft(confirmed);
    expect(port.items.length, 1);
    final counts = await service.counts();
    expect(counts[OutfitSlot.bottom], 1);
    expect(counts[OutfitSlot.top], 0);
  });

  testWidgets('首屏有「拍一张加入」入口', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ContourStage(
          controller: UnifiedOutfitController(),
          onCapture: () => tapped = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('拍一张加入'), findsOneWidget);
    await tester.tap(find.text('拍一张加入'));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });

  testWidgets('镜端只替换中心画面，锚点卡片与小数字不变', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ContourStage(
          controller: UnifiedOutfitController(),
          compact: false,
          center: buildMirrorCenterStage(),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('今天穿这套'), findsOneWidget);
    expect(find.text('换一套'), findsOneWidget);
    expect(find.text('就穿这套'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
