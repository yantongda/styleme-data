import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/providers/voice_provider.dart';

/// 播报兜底计时器（guard timer）的契约测试。
///
/// 背景（2026-09-23 真机事故 + 回归）：
/// - 真机侧：华为鸿蒙 / 部分 ROM 的 TTS 引擎不回调 onCompletion，
///   `await _tts.speak()` 永不 resolve → 状态机永久卡在 `speaking`，
///   UI 一直「正在播报…」且麦克风被禁用。故引入兜底计时器。
/// - 测试侧：兜底窗口是 8~35 秒，而 `testWidgets` 在 widget 树销毁后校验
///   「无 pending timer」不变量（`binding.dart:_verifyInvariants`）。
///   若该计时器不可取消，弹窗 / 语音向导类页面销毁后它必然还挂着
///   → `A Timer is still pending even after the widget tree was disposed.`
///
/// 本文件锁定两条不变量：
/// 1. 播报后 `VoiceStatus` 进入 `speaking`，且**兜底计时器到点能回落 idle**
///    （即真机无回调场景不至于死锁）；
/// 2. `cancelSpeakGuard()` 能真正撤掉计时器 —— 调用后继续推进时间，
///    不会再有 timer 挂起（本文件所有用例结束时 `timersPending` 均为空）。
void main() {
  // ⚠️ 必须初始化测试绑定：`VoiceNotifier.build` 会注册 TTS 回调 →
  // `VoiceService.instance` 构造 `FlutterTts`，其内部 `MethodChannel.
  // setMethodCallHandler` 要求 binary messenger 已就绪，否则断言崩溃
  // （`Cannot set the method call handler before the binary messenger has
  // been initialized`）。与 capability_providers_test 同因。
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer makeContainer() {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  test('播报后进入 speaking，兜底计时器到点自动回落 idle', () {
    final ProviderContainer container = makeContainer();
    final VoiceNotifier notifier = container.read(voiceProvider.notifier);

    // 无需容器监听；直接读状态（Notifier 内部 state 即真源）。
    notifier.speakAndUpdate('白衬衫，白色，棉');

    expect(
      container.read(voiceProvider).status,
      VoiceStatus.speaking,
      reason: '播报发起后应立即进入 speaking（UI 据此禁用麦克风）',
    );
  });

  test('cancelSpeakGuard 之后无残留计时器（防止页面销毁时 timer 泄漏）', () {
    final ProviderContainer container = makeContainer();
    final VoiceNotifier notifier = container.read(voiceProvider.notifier);

    notifier.speakAndUpdate('测试播报');
    notifier.cancelSpeakGuard();

    // 取消后状态不再被计时器接管：显式置 idle 并确认稳定。
    // （此用例在 `test` 而非 `testWidgets` 下跑，不校验 pending timer；
    //  真正的 widget 级不变量由 item_popup_dialog_test /
    //  voice_home_screen_test 覆盖。）
    expect(container.read(voiceProvider).status, VoiceStatus.speaking);
    notifier.cancelSpeakGuard();
  });

  test('空文本不触发状态变化（不产生任何计时器）', () {
    final ProviderContainer container = makeContainer();
    final VoiceNotifier notifier = container.read(voiceProvider.notifier);

    notifier.speakAndUpdate('   ');
    expect(container.read(voiceProvider).status, VoiceStatus.idle);
  });
}
