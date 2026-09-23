import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/model_manager.dart';
import 'core/performance_settings.dart';
import 'core/personalization_service.dart';
import 'services/boot_log.dart';
import 'services/network_type_service.dart';
import 'services/notification_service.dart';
import 'services/piper_tts_service.dart';
import 'services/providers/provider_factory.dart';

/// 应用入口。
///
/// ## 启动顺序铁律（白屏修复，2026-09-23）
///
/// **`runApp` 必须尽早执行，且不得被任何 `await` 挡在前面。** 原因：
/// 首帧渲染前若发生「等待用户操作」的调用（典型：运行时权限对话框），
/// Activity 只有启动主题的空白窗口 → 用户看到**纯白屏**；若 ROM 在该
/// 时机不弹框或直接拒绝，`await` 便永久挂起，白屏不再恢复。
///
/// 历史缺陷：`await PiperTtsService.initialize()` →
/// `VoiceService.initialize()` → `requestMicrophone()` 曾直接写在 `main()`
/// 里、排在 `runApp` 之前。已授权设备（旧用户）不弹框故不显症；**全新安装
/// 或清数据后权限重置 → 首次启动必白屏**。
///
/// 现在的分工：
/// - `main()` 只做同步、无阻塞的准备工作，随即 `runApp`；
/// - 一切异步初始化（含权限申请）放 [_bootstrapAfterFirstFrame]，
///   在首帧提交后执行，此时 Activity 已就绪、对话框可正常显示。
Future<void> main() async {
  // 全局错误捕获必须在最前面：初始化期与运行期的任何未捕获异常
  // 都会写入启动日志，便于真机取回现场（release 下看不到控制台）。
  BootLog.installGlobalHandlers();

  final WidgetsFlutterBinding binding =
      WidgetsFlutterBinding.ensureInitialized() as WidgetsFlutterBinding;

  // 图片解码缓存调优：衣橱缩略图多，限制缓存张数与内存上限，
  // 列表滚动时不可见图片的解码结果可被及时回收，缓解低端机 OOM。
  binding.imageCache
    ..maximumSize = 200 // 最多常驻 200 张解码图
    ..maximumSizeBytes = 100 * 1024 * 1024; // 上限 100MB

  // 注册模型管理器（监听系统低内存回调）。纯同步注册，不阻塞。
  _safeSync('modelManager.registerObserver',
      ModelManager.instance.registerObserver);

  // 网络类型探测：装配平台通道实现。纯赋值 + 通道注册，不阻塞。
  _safeSync('networkType.installProbe', installPlatformNetworkTypeProbe);

  // ★ 先把 UI 挂起来：此后任何失败都只影响功能，不会白屏。
  runApp(const ProviderScope(child: StyleMeApp()));
  BootLog.mark('runApp.called');

  // 首帧后再做异步初始化（内部自行再等一帧，见该函数注释）。
  unawaited(_bootstrapAfterFirstFrame());
}

/// 首帧提交后执行的异步初始化（全部 best-effort，失败不影响 UI）。
Future<void> _bootstrapAfterFirstFrame() async {
  // 等待首帧真正上屏，避免与启动窗口切换竞争。
  await BootLog.step('wait.firstFrame', () async {
    final Completer<void> done = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!done.isCompleted) done.complete();
    });
    // 兜底：极端情况下 postFrameCallback 未触发也不至于永久等待。
    await done.future
        .timeout(const Duration(seconds: 3), onTimeout: () {});
  });

  // 设备性能检测（RAM / 核心数 → 等级），驱动自动降级策略；幂等，
  // 启动页会再次确保已完成。失败不阻塞（保留默认 medium）。
  await BootLog.step(
    'performanceSettings.init',
    () => PerformanceSettings.instance.init(),
  );

  // 端侧个性化：加载样本与模型，注册后台自动训练生命周期观察者。
  // 失败不阻塞（模型缺失时推荐引擎原样返回）。
  await BootLog.step(
    'personalizationService.init',
    () => PersonalizationService.instance.init(),
  );

  // 本地通知插件（仅注册通道，**不申请权限**）。失败不阻塞。
  await BootLog.step(
    'notificationService.init',
    () => NotificationService.instance.init(),
  );

  // 语音合成初始化：预热系统 TTS + 尝试加载沙盒离线神经模型。
  //
  // ⚠️ 这里传 `requestPermission: false`：启动期**绝不申请麦克风权限**。
  // 麦克风权限延后到用户首次主动说话时（startListening → initialize）再请求，
  // 那时 Activity 已在前台、对话框能正常显示。这是白屏修复的第二道防线。
  await BootLog.step(
    'piperTts.initialize',
    () => PiperTtsService.instance.initialize(requestPermission: false),
  );

  // 播报能力自检：把「到底能不能出声、走哪条通道」写进启动日志。
  // release 下用户报告「声音出不来」时，这一行就是第一现场证据
  // （此前只记 initialize 的成败，无法区分「没模型但系统 TTS 可用」与
  // 「两条通道都没有」）。
  await BootLog.step('tts.readiness', () async {
    final (bool canSpeak, String detail, String channel) =
        await PiperTtsService.instance.probeReadiness();
    BootLog.mark(
      'tts.readiness',
      canSpeak ? '可发声[$channel] | $detail' : '不可发声 | $detail',
    );
  });

  // 跨端能力画像：检测平台并归档功能可用性矩阵到日志，便于真机复核
  // 「哪一项走了降级」。纯本地读取，无网络、不阻塞。
  await BootLog.step('providerFactory.logMatrix',
      ProviderFactory.instance.logMatrix);

  BootLog.mark('bootstrap.done');
}

/// 同步步骤的容错包装：异常只记录，不冒泡。
void _safeSync(String stage, void Function() action) {
  try {
    action();
    BootLog.mark(stage, 'ok');
  } catch (e, st) {
    BootLog.error(stage, e, st);
  }
}
