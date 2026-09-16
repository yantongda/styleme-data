import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/style_code_service.dart';
import 'package:styleme/models/style_profile.dart';

/// 加密风格码服务测试：generate/verify 往返 + QR PNG 渲染。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  StyleProfile sampleProfile() {
    return const StyleProfile(
      profile: StyleProfileSummary(
        height: 165,
        bodyShape: 'pear',
        skinTone: 'warm',
        stylePreferences: <String>['通勤', '极简'],
      ),
      summary: WardrobeSummary(
        totalItems: 14,
        categories: <String, int>{'top': 10, 'shoes': 4},
      ),
    );
  }

  test('generate → verify 往返一致', () async {
    final String code =
        await StyleCodeService.instance.generate(sampleProfile());
    expect(code, startsWith('SM1.'));
    expect(code.split('.').length, 3);

    final StyleProfile? decoded =
        await StyleCodeService.instance.verify(code);
    expect(decoded, isNotNull);
    expect(decoded!.profile.height, 165);
    expect(decoded.summary.totalItems, 14);
  });

  test('篡改短码 → verify 返回 null', () async {
    final String code =
        await StyleCodeService.instance.generate(sampleProfile());
    final List<String> parts = code.split('.');
    final String tamperedPayload =
        (parts[1].startsWith('A') ? 'B' : 'A') + parts[1].substring(1);
    final String tampered = '${parts[0]}.$tamperedPayload.${parts[2]}';
    expect(await StyleCodeService.instance.verify(tampered), isNull);
  });

  test('非法格式 → verify 返回 null', () async {
    expect(await StyleCodeService.instance.verify('not-a-code'), isNull);
    expect(await StyleCodeService.instance.verify(''), isNull);
  });

  test('renderQrImage 生成非空 PNG（含 PNG 魔数）', () async {
    expect(StyleCodeService.instance.qrSupported, isTrue);
    final String code =
        await StyleCodeService.instance.generate(sampleProfile());
    final bytes =
        await StyleCodeService.instance.renderQrImage(code, size: 256);
    expect(bytes, isNotEmpty);
    expect(bytes.length, greaterThan(8));
    // PNG 文件魔数：89 50 4E 47 0D 0A 1A 0A。
    expect(bytes.sublist(0, 8),
        <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  });
}
