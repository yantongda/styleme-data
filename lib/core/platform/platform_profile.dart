import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

import '../../utils/app_log.dart';

/// 运行平台大类。
///
/// 说明：**HarmonyOS NEXT（纯鸿蒙，非 Android 兼容）不在此列** —— 它由
/// `harmonyos/` 下的独立 ArkTS 工程承载，Flutter 侧永远探测不到。
/// 这里识别的是 **HarmonyOS 4.x（基于 Android 的兼容层）**，即本 APK 直接
/// 安装在华为鸿蒙 4 设备上的场景。
enum AppPlatform {
  /// iOS 14+。
  ios,

  /// 标准 Android 8+（小米 / OPPO / vivo 等，含 GMS）。
  android,

  /// 华为鸿蒙 4+（Android 兼容层，无 GMS）。
  harmony,

  /// 桌面 / Web / 未知（仅用于开发预览与单测）。
  other,
}

/// 后台执行宽松度（决定 TTS/ASR 退到后台后的行为）。
enum BackgroundPolicy {
  /// 宽松：后台基本可用（标准 Android）。
  relaxed,

  /// 严格：后台音频受限（iOS）。
  strict,

  /// 极严格：需引导用户关闭电池优化（华为鸿蒙）。
  veryStrict,
}

/// 平台能力画像：一次检测，全应用复用。
///
/// **零新依赖、零网络**：不引入 `device_info_plus`，改为直接读取 Android 的
/// `/system/build.prop`（世界可读）与几个特征目录；iOS 与其它平台走
/// `defaultTargetPlatform` 直接判定。所有原生探测都可被注入的 [PlatformProbe]
/// 替换，单测中用假数据即可覆盖三端分支。
class PlatformProfile {
  /// 平台大类。
  final AppPlatform os;

  /// 华为系设备（含荣耀）：不一定是鸿蒙，但一定没有 GMS。
  final bool huaweiFamily;

  /// 是否具备 Google 移动服务（决定系统 ASR 可用性）。
  final bool hasGms;

  /// 探测依据（写日志 / 设置页展示，便于真机复核）。
  final List<String> evidence;

  /// 探测置信度：high（命中鸿蒙特征串）/ medium（仅华为系）/ low（默认推断）。
  final String confidence;

  const PlatformProfile({
    required this.os,
    this.huaweiFamily = false,
    this.hasGms = false,
    this.evidence = const <String>[],
    this.confidence = 'low',
  });

  /// 兜底画像（探测失败时使用：按最保守能力集合处理）。
  factory PlatformProfile.fallback(AppPlatform os) => PlatformProfile(
        os: os,
        huaweiFamily: os == AppPlatform.harmony,
        hasGms: false,
        evidence: <String>['探测失败 → 使用保守兜底画像'],
        confidence: 'low',
      );

  bool get isHarmonyOS => os == AppPlatform.harmony;

  bool get isIOS => os == AppPlatform.ios;

  bool get isAndroidCompatible =>
      os == AppPlatform.android || os == AppPlatform.harmony;

  /// 系统原生 ASR 是否可用。
  ///
  /// - iOS：`SFSpeechRecognizer` 可用；
  /// - 标准 Android：`SpeechRecognizer` 通常依赖 GMS 语音服务，可用；
  /// - 华为鸿蒙：**无 GMS → 系统识别不可用**，必须走离线 sherpa-onnx。
  ///
  /// ⚠️ **必须同时排除华为系**（与 [hasSystemTts] 同因）：华为系
  /// `huaweiFamily=true` 但 `harmonyHit=false` 时 `os` 落在 android，
  /// 只看 `os` 会把华为误判为「有系统识别」，走 speech_to_text 静默失败，
  /// 导致「按住说话没反应」却提示「需要麦克风权限」（2026-09-28 真机）。
  bool get hasSystemAsr =>
      os == AppPlatform.ios || (os == AppPlatform.android && !huaweiFamily);

  /// 系统原生 TTS 是否可用。
  ///
  /// 鸿蒙虽带华为 TTS，但可用性不稳定（无声音/时机不定），按「不可用」处理，
  /// 直接走离线 Piper，避免用户遇到「点了播报没声音」。
  ///
  /// ⚠️ **必须同时排除华为系**：`huaweiFamily=true` 但 `harmonyHit=false`
  /// （build.prop 只命中 `huawei`/`honor`，未命中 `harmony`/`hmos`）时，
  /// [os] 会落在 `AppPlatform.android` —— 若只看 `os`，华为设备会被误判为
  /// 「有系统 TTS」，走 flutter_tts 静默无声却报告「已发声」
  /// （2026-09-28 华为 Pura 70 Pro+ 真机「测试播报显示已发声但没听到」即此因）。
  bool get hasSystemTts =>
      os == AppPlatform.ios || (os == AppPlatform.android && !huaweiFamily);

  /// 是否支持 SAF（系统文件选择器 ACTION_OPEN_DOCUMENT）。
  ///
  /// 鸿蒙 4 对 SAF 的支持不完整（部分机型返回空 / 直接崩溃），按方案走
  /// 「分享导入」优先。iOS 用 UIDocumentPicker，不走 SAF 概念。
  bool get supportsSaf => os == AppPlatform.android;

  /// 是否支持「分享 / 打开方式」导入（三端通用，鸿蒙主路径）。
  bool get supportsShareImport =>
      os == AppPlatform.android ||
      os == AppPlatform.harmony ||
      os == AppPlatform.ios;

  /// 公共目录扫描是否可用（鸿蒙公共目录受限 → 不可用）。
  bool get supportsPublicDirScan => os == AppPlatform.android;

  /// 后台执行策略。
  BackgroundPolicy get backgroundPolicy {
    switch (os) {
      case AppPlatform.ios:
        return BackgroundPolicy.strict;
      case AppPlatform.harmony:
        return BackgroundPolicy.veryStrict;
      case AppPlatform.android:
        return BackgroundPolicy.relaxed;
      case AppPlatform.other:
        return BackgroundPolicy.relaxed;
    }
  }

  /// 是否需要引导用户关闭电池优化（鸿蒙后台极严格）。
  bool get needsBatteryOptimizationGuide => os == AppPlatform.harmony;

  /// 中文名（设置页 / 日志展示）。
  String get label {
    switch (os) {
      case AppPlatform.ios:
        return 'iOS';
      case AppPlatform.android:
        return 'Android';
      case AppPlatform.harmony:
        return '华为鸿蒙';
      case AppPlatform.other:
        return '未知平台';
    }
  }

  @override
  String toString() =>
      'PlatformProfile($label, huawei=$huaweiFamily, gms=$hasGms, '
      'confidence=$confidence, evidence=${evidence.length})';
}

/// 平台探测探针（抽象掉 `dart:io`，便于单测注入假数据）。
abstract class PlatformProbe {
  /// 文件是否存在。
  bool fileExists(String path);

  /// 读取文本文件内容（失败返回 null）。
  String? readFile(String path);

  /// 目录是否存在。
  bool dirExists(String path);
}

/// 真实探针：直接访问文件系统。
class IoPlatformProbe implements PlatformProbe {
  const IoPlatformProbe();

  @override
  bool fileExists(String path) {
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  @override
  String? readFile(String path) {
    try {
      final File f = File(path);
      if (!f.existsSync()) return null;
      return f.readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  @override
  bool dirExists(String path) {
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }
}

/// 内存探针：单测注入 `path -> 内容`，未登记的路径视为不存在。
class FakePlatformProbe implements PlatformProbe {
  /// 文件内容表（含在表中的路径即视为「文件存在」）。
  final Map<String, String> files;

  /// 目录集合。
  final Set<String> dirs;

  const FakePlatformProbe({this.files = const <String, String>{}, this.dirs = const <String>{}});

  @override
  bool fileExists(String path) => files.containsKey(path);

  @override
  String? readFile(String path) => files[path];

  @override
  bool dirExists(String path) => dirs.contains(path);
}

/// 平台检测器。
///
/// 判定顺序：
/// 1. 先看 `defaultTargetPlatform` 定大类（iOS / Android / 其它）；
/// 2. Android 再读 build.prop，按特征串判定「是否为鸿蒙」与「是否有 GMS」；
/// 3. 任何异常 → [PlatformProfile.fallback]（保守：按鸿蒙对待，走离线能力）。
class PlatformProfileDetector {
  /// Android 系统属性文件候选（按优先级，全部 best-effort）。
  static const List<String> kBuildPropPaths = <String>[
    '/system/build.prop',
    '/vendor/build.prop',
    '/product/build.prop',
    '/odm/etc/build.prop',
    '/system/etc/build.prop',
  ];

  /// 鸿蒙 / 华为特征串。
  static const List<String> kHuaweiTokens = <String>['huawei', 'honor'];

  /// 鸿蒙显式特征串（命中即 high 置信度）。
  static const List<String> kHarmonyTokens = <String>[
    'harmony',
    'harmonyos',
    'hmos',
    'hongmeng',
  ];

  final PlatformProbe probe;

  const PlatformProfileDetector({this.probe = const IoPlatformProbe()});

  /// 检测当前平台画像。
  PlatformProfile detect({TargetPlatform? target}) {
    final TargetPlatform tp = target ?? defaultTargetPlatform;
    final AppPlatform base = _baseOs(tp);
    if (base != AppPlatform.android) {
      final PlatformProfile p = PlatformProfile(
        os: base,
        huaweiFamily: false,
        hasGms: false,
        evidence: <String>['defaultTargetPlatform=$tp'],
        confidence: 'high',
      );
      AppLog.i('platform', '平台检测：$p');
      return p;
    }
    return _detectAndroid();
  }

  static AppPlatform _baseOs(TargetPlatform tp) {
    switch (tp) {
      case TargetPlatform.android:
        return AppPlatform.android;
      case TargetPlatform.iOS:
        return AppPlatform.ios;
      default:
        return AppPlatform.other;
    }
  }

  PlatformProfile _detectAndroid() {
    try {
      final Map<String, String> props = _readBuildProps();
      final List<String> evidence = <String>[
        'build.prop 命中 ${props.length} 条属性',
      ];

      final bool harmonyHit = _valueHits(props, kHarmonyTokens);
      final bool huaweiHit = _valueHits(props, kHuaweiTokens) ||
          props.containsKey('ro.build.hw_emui_api_level') ||
          props.containsKey('ro.build.version.emui');
      final bool gms = props.containsKey('ro.com.google.gmsversion') ||
          probe.dirExists('/system/priv-app/GmsCore') ||
          probe.dirExists('/system/app/GmsCore');

      if (harmonyHit) {
        evidence.add('命中鸿蒙特征串');
      }
      if (huaweiHit) {
        evidence.add('华为系设备（无 GMS 语音服务）');
      }
      if (gms) {
        evidence.add('检测到 GMS');
      }

      final AppPlatform os = harmonyHit ? AppPlatform.harmony : AppPlatform.android;
      final PlatformProfile p = PlatformProfile(
        os: os,
        huaweiFamily: huaweiHit || harmonyHit,
        hasGms: gms && !harmonyHit,
        evidence: evidence,
        confidence: harmonyHit
            ? 'high'
            : (huaweiHit ? 'medium' : 'low'),
      );
      AppLog.i('platform', '平台检测：$p');
      return p;
    } catch (e, st) {
      AppLog.e('platform', '平台检测异常 → 保守兜底（按鸿蒙对待）', e, st);
      return PlatformProfile.fallback(AppPlatform.harmony);
    }
  }

  /// 逐个候选路径读取 key=value，合并为一个 Map（后者不覆盖前者）。
  Map<String, String> _readBuildProps() {
    final Map<String, String> props = <String, String>{};
    for (final String path in kBuildPropPaths) {
      final String? text = probe.readFile(path);
      if (text == null) continue;
      for (final String raw in text.split('\n')) {
        final String line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final int eq = line.indexOf('=');
        if (eq <= 0) continue;
        final String k = line.substring(0, eq).trim();
        final String v = line.substring(eq + 1).trim();
        if (k.isEmpty) continue;
        props.putIfAbsent(k, () => v);
      }
    }
    return props;
  }

  /// 任一属性「键或值」包含给定特征串（忽略大小写）。
  bool _valueHits(Map<String, String> props, List<String> tokens) {
    for (final MapEntry<String, String> e in props.entries) {
      final String hay = '${e.key}=${e.value}'.toLowerCase();
      for (final String t in tokens) {
        if (hay.contains(t)) return true;
      }
    }
    return false;
  }
}

/// 全应用平台画像单例（带缓存 + 测试可覆盖）。
class PlatformCapabilities {
  PlatformCapabilities._();

  static final PlatformCapabilities instance = PlatformCapabilities._();

  static const String _kTag = 'platform';

  PlatformProfile? _cached;

  /// 测试用：强制指定画像（置 null 恢复真实检测）。
  PlatformProfile? overrideProfile;

  /// 当前画像（首次调用触发检测并缓存）。
  PlatformProfile get profile {
    final PlatformProfile? forced = overrideProfile;
    if (forced != null) return forced;
    return _cached ??= const PlatformProfileDetector().detect();
  }

  /// 异步版本（保持与既有 async 初始化风格一致；结果同样缓存）。
  Future<PlatformProfile> ensureProfile() async => profile;

  /// 清空缓存（平台不会变，仅测试 / 手动复核用）。
  void reset() => _cached = null;

  /// 是否鸿蒙。
  bool get isHarmonyOS => profile.isHarmonyOS;

  /// 功能可用性矩阵（设置页展示 / 日志归档）。
  ///
  /// 键为能力名，值为三态：`yes` 可用 / `degraded` 需降级 / `no` 不可用。
  Map<String, String> availabilityMatrix([PlatformProfile? override]) {
    final PlatformProfile p = override ?? profile;
    return <String, String>{
      '平台': p.label,
      '系统语音识别': p.hasSystemAsr ? 'yes' : 'degraded',
      '系统语音播报': p.hasSystemTts ? 'yes' : 'degraded',
      '离线语音识别': p.isAndroidCompatible || p.isIOS ? 'yes' : 'degraded',
      '离线语音播报': 'yes',
      '模型下载': 'yes',
      'SAF 文件选择器': p.supportsSaf ? 'yes' : 'degraded',
      '分享导入': p.supportsShareImport ? 'yes' : 'no',
      '公共目录扫描': p.supportsPublicDirScan ? 'yes' : 'degraded',
      '后台播报': p.backgroundPolicy == BackgroundPolicy.relaxed
          ? 'yes'
          : 'degraded',
      '本地通知': p.isIOS ? 'degraded' : 'yes',
    };
  }

  /// 打印一次可用性矩阵（启动时调用，便于真机抓日志核对）。
  void logMatrix() {
    final PlatformProfile p = profile;
    AppLog.i(_kTag, '平台=${p.label} 华为系=${p.huaweiFamily} '
        'GMS=$p.hasGms 置信度=${p.confidence}');
    availabilityMatrix().forEach((String k, String v) {
      AppLog.i(_kTag, '能力[$k] = $v');
    });
  }
}
