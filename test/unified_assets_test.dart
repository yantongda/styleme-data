// 授权图鉴资产完整性：清单中每个 assetPath 必须真实存在且为有效 PNG。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/slot.dart';

void main() {
  test('已接入的授权图真实存在且为有效 PNG', () {
    final catalog = defaultDemoCatalog();
    final checked = <String>{};
    for (final slot in OutfitSlot.values) {
      for (final option in catalog[slot]!.options) {
        final path = option.assetPath;
        if (path == null || path.isEmpty) continue;
        final file = File(path);
        expect(file.existsSync(), isTrue, reason: '授权图缺失：$path');
        final bytes = file.readAsBytesSync();
        expect(
          bytes.length > 8 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4E &&
              bytes[3] == 0x47,
          isTrue,
          reason: '不是有效 PNG：$path',
        );
        checked.add(path);
      }
    }
    expect(checked.length, greaterThan(0), reason: '至少应接入一张授权图');
  });

  test('授权图目录在 pubspec.yaml 中已声明', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.contains('- assets/gallery/'), isTrue);
  });
}
