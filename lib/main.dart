import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/model_manager.dart';
import 'core/performance_settings.dart';
import 'core/personalization_service.dart';
import 'services/network_type_service.dart';
import 'services/notification_service.dart';
import 'services/piper_tts_service.dart';

Future<void> main() async {
  // 确保 Flutter 绑定初始化（数据库等异步插件需要）。
  final WidgetsFlutterBinding binding =
      WidgetsFlutterBinding.ensureInitialized() as WidgetsFlutterBinding;

  // 图片解码缓存调优：衣橱缩略图多，限制缓存张数与内存上限，
  // 列表滚动时不可见图片的解码结果可被及时回收，缓解低端机 OOM。
  binding.imageCache
    ..maximumSize = 200 // 最多常驻 200 张解码图
    ..maximumSizeBytes = 100 * 1024 * 1024; // 上限 100MB

  // 注册模型管理器（监听系统低内存回调，自动释放非核心模型与图片缓存）。
  ModelManager.instance.registerObserver();

  // 网络类型探测：装配平台通道实现（Android ConnectivityManager /
  // iOS NWPathMonitor，零第三方包、零网络请求）。用于「移动网络必须提示」
  // 与「仅 WiFi 下载 → 连上 WiFi 自动开始」；通道不可用时按未知处理（保守提示）。
  installPlatformNetworkTypeProbe();

  // 设备性能检测（RAM / 核心数 → 等级），驱动自动降级策略；幂等，
  // 启动页会再次确保已完成。失败不阻塞启动（保留默认 medium）。
  await PerformanceSettings.instance.init();

  // 端侧个性化：加载样本与模型，注册后台自动训练生命周期观察者。
  // 失败不阻塞启动（模型缺失时推荐引擎原样返回）。
  await PersonalizationService.instance.init();

  // 本地通知（临时位置归位提醒）：初始化插件 + 申请 Android 13+ 运行时权限。
  // 失败不阻塞启动（整理功能仍可用，仅不弹通知）。
  await NotificationService.instance.init();

  // 语音合成初始化：预热系统原生 TTS（中文 / 语速 / 音调），并尝试加载沙盒
  // `models/tts/` 离线神经模型（sherpa-onnx VITS）。模型缺失时自动回退系统原生，
  // 不阻塞启动、不产生任何网络请求。
  await PiperTtsService.instance.initialize();

  // 数据库的实际异步初始化与模型文件预检放在启动页（SplashScreen）中完成，
  // 以便展示加载界面；此处仅挂载应用根组件。
  runApp(const ProviderScope(child: StyleMeApp()));
}
