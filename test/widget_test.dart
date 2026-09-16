// StyleMe 应用冒烟测试：验证应用可正常构建。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/app.dart';

void main() {
  setUp(() {
    // SharedPreferences 内存 mock（极简语音首页首次引导检查等使用）。
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('StyleMe 应用可正常构建', (WidgetTester tester) async {
    // 构建应用并触发首帧：启动页展示标题 StyleMe。
    await tester.pumpWidget(const StyleMeApp());
    await tester.pump();
    expect(find.text('StyleMe'), findsWidgets);
    expect(find.byType(MaterialApp), findsOneWidget);

    // 让启动异步任务（DB 打开 + 模型预检）在真实事件循环中跑完：
    // 其内部创建的定时器得以触发，且 _init 完成后跳转首页、启动页的
    // 加载动画（含无限 ticker）被卸载，测试结束时不再遗留 pending timer。
    await tester.runAsync(() async {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    });
    // 跳转后根 MaterialApp 仍存在，且未抛异常。
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
