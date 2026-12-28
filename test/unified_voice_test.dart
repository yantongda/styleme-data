// 语音输入 → 端侧对话 → 只改一格 测试。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/unified/controller.dart';
import 'package:styleme/core/unified/slot.dart';
import 'package:styleme/core/unified/voice_input.dart';
import 'package:styleme/core/unified/voice_output.dart';
import 'package:styleme/widgets/unified/contour_stage.dart';

class _FakeVoiceInput implements VoiceInputPort {
  void Function(String, bool)? _cb;
  bool listening = false;

  @override
  Future<bool> start(void Function(String text, bool isFinal) onResult) async {
    _cb = onResult;
    listening = true;
    return true;
  }

  @override
  Future<String> stop() async {
    listening = false;
    _cb?.call('换双鞋', true);
    return '换双鞋';
  }

  @override
  Future<void> cancel() async {
    listening = false;
  }
}

class _FakeVoiceOutput implements VoiceOutputPort {
  final List<String> spoken = [];

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets('点一下说话 → 自然语言进入对话并只改鞋那一格', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final controller = UnifiedOutfitController();
    final voice = _FakeVoiceInput();
    final output = _FakeVoiceOutput();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ContourStage(
          controller: controller,
          voiceInput: voice,
          voiceOutput: output,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('点一下说话'));
    await tester.pumpAndSettle();
    expect(voice.listening, isTrue);

    await tester.tap(find.byTooltip('停止聆听并发送'));
    await tester.pumpAndSettle();
    expect(voice.listening, isFalse);
    expect(controller.state.indexOf(OutfitSlot.shoes), 1);
    expect(controller.state.indexOf(OutfitSlot.top), 0);
    expect(controller.turns.where((t) => t.text == '换双鞋').length, 1);
    expect(output.spoken, isNotEmpty);

    // 就穿这套 → 明细页
    await tester.tap(find.text('就穿这套'));
    await tester.pumpAndSettle();
    expect(find.text('这一身明细'), findsOneWidget);
    expect(find.text('按你点头定下的这一身'), findsOneWidget);
    // 明细页就地「换一件」：展开候选 → 点一个 → 该行立即更新，仍留在明细页
    await tester.tap(find.text('换一件').first);
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    await tester.tap(find.text('浅灰针织帽'));
    await tester.pumpAndSettle();
    expect(find.text('这一身明细'), findsOneWidget);
    expect(find.textContaining('浅灰针织帽'), findsWidgets);
  });
}
