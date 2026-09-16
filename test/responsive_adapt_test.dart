import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/responsive.dart';

void main() {
  group('screenTypeForWidth 断点', () {
    test('手机 <600', () {
      expect(screenTypeForWidth(320), ScreenType.phone);
      expect(screenTypeForWidth(599), ScreenType.phone);
    });

    test('平板 600~899', () {
      expect(screenTypeForWidth(600), ScreenType.tablet);
      expect(screenTypeForWidth(899), ScreenType.tablet);
    });

    test('桌面 ≥900', () {
      expect(screenTypeForWidth(900), ScreenType.desktop);
      expect(screenTypeForWidth(1280), ScreenType.desktop);
    });
  });

  group('responsiveFontScaleForWidth 动态字号', () {
    test('360dp 基准为 1.0', () {
      expect(responsiveFontScaleForWidth(360), closeTo(1.0, 0.001));
    });

    test('线性放大且封顶 1.35', () {
      expect(responsiveFontScaleForWidth(500), closeTo(1.35, 0.001));
      expect(responsiveFontScaleForWidth(720), closeTo(1.35, 0.001));
      expect(responsiveFontScaleForWidth(1280), closeTo(1.35, 0.001));
    });
  });

  group('touchTargetSizeForWidth 触控目标', () {
    test('手机 48 / 平板 56 / 桌面 64', () {
      expect(touchTargetSizeForWidth(360), 48);
      expect(touchTargetSizeForWidth(600), 56);
      expect(touchTargetSizeForWidth(900), 64);
      expect(touchTargetSizeForWidth(1280), 64);
    });
  });

  group('responsivePagePaddingForWidth 页面内边距', () {
    test('手机 16 / 平板 24 / 桌面 32', () {
      expect(responsivePagePaddingForWidth(360), const EdgeInsets.all(16));
      expect(responsivePagePaddingForWidth(600), const EdgeInsets.all(24));
      expect(responsivePagePaddingForWidth(900), const EdgeInsets.all(32));
    });
  });

  group('上下文版辅助函数（通过 MediaQuery 读取屏幕尺寸）', () {
    Future<void> pumpAt(WidgetTester tester, Size logical) async {
      tester.view.physicalSize = logical;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (BuildContext context) {
              final String report = <String>[
                'touch=${touchTargetSize(context).toStringAsFixed(0)}',
                'font=${responsiveFontScale(context).toStringAsFixed(2)}',
                'pad=${responsivePagePadding(context).top.toStringAsFixed(0)}',
                'landscape=${isLandscape(context)}',
              ].join('|');
              return Text(report);
            },
          ),
        ),
      );
    }

    testWidgets('大屏 1280x800：64dp 触控 / 字体 1.35 / 内边距 32 / 横屏',
        (WidgetTester tester) async {
      await pumpAt(tester, const Size(1280, 800));
      expect(find.textContaining('touch=64'), findsOneWidget);
      expect(find.textContaining('font=1.35'), findsOneWidget);
      expect(find.textContaining('pad=32'), findsOneWidget);
      expect(find.textContaining('landscape=true'), findsOneWidget);
    });

    testWidgets('手机 360x640：48dp 触控 / 字体 1.00 / 内边距 16 / 竖屏',
        (WidgetTester tester) async {
      await pumpAt(tester, const Size(360, 640));
      expect(find.textContaining('touch=48'), findsOneWidget);
      expect(find.textContaining('font=1.00'), findsOneWidget);
      expect(find.textContaining('pad=16'), findsOneWidget);
      expect(find.textContaining('landscape=false'), findsOneWidget);
    });
  });
}
