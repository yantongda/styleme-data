import 'dart:io';

import 'package:flutter/services.dart';

/// 设备性能等级。
///
/// 用于驱动全链路功能降级（组合预览 / LLM 推荐 / 声纹锁定 / 语音置信度）。
/// 分级规则见 [DeviceUtils.tierForRam]。
enum DeviceTier {
  /// 高性能：充足内存与核心，可启用 AI 试穿、本地 LLM、声纹验证。
  high,

  /// 中端：可跑本地 LLM 与 2D 贴图合成，声纹验证启用。
  medium,

  /// 低端：内存/算力受限，禁用 LLM 与声纹，回退规则引擎 + 平铺模板。
  low,
}

/// 设备画像：检测到的硬件信息快照（仅用于设置页展示与分级，绝不外传）。
class DeviceProfile {
  /// 设备等级（分级结果）。
  final DeviceTier tier;

  /// 物理内存（MB）。
  final int ramMb;

  /// CPU 逻辑核心数。
  final int cores;

  /// CPU 频率（MHz，可选，best-effort，可能为 null）。
  final double? cpuMhz;

  /// 平台标识（android / ios / windows / ...）。
  final String platform;

  const DeviceProfile({
    required this.tier,
    required this.ramMb,
    required this.cores,
    this.cpuMhz,
    required this.platform,
  });

  /// 内存可读文本（GB/MB 自适应）。
  String get ramText {
    if (ramMb >= 1024) {
      return '${(ramMb / 1024).toStringAsFixed(1)} GB';
    }
    return '$ramMb MB';
  }
}

/// 设备性能检测。
///
/// **跨平台、无需第三方依赖**：
/// - **iOS**：经原生 [MethodChannel] `styleme.device/info` 的 `getRamMb`
///   读取 `ProcessInfo.physicalMemory`（需在 AppDelegate 中注册通道）；
/// - **Android**：读取 `/proc/meminfo` 的 `MemTotal`（无需任何原生代码）；
/// - **兜底**：以上均失败（如无原生通道、桌面开发环境）时，依据核心数粗估，
///   保守取 medium 以避免低端机被误判为 high。
///
/// 所有读取均在 try/catch 内，任何异常都不会导致应用崩溃（返回兜底值）。
class DeviceUtils {
  /// 原生通道：iOS 在此返回物理内存（MB）。
  static const MethodChannel _channel =
      MethodChannel('styleme.device/info');

  /// 检测设备画像（异步，仅读取本地信息，不涉及网络）。
  static Future<DeviceProfile> detect() async {
    final int ramMb = await _getRamMb();
    final int cores = Platform.numberOfProcessors;
    final double? cpuMhz = _readCpuMhz();
    final DeviceTier tier = tierForRam(ramMb, cores);
    return DeviceProfile(
      tier: tier,
      ramMb: ramMb,
      cores: cores,
      cpuMhz: cpuMhz,
      platform: _platformName(),
    );
  }

  /// 依据内存与核心数判定设备等级。
  ///
  /// 规则（自定义，符合常见移动设备档位）：
  /// - RAM ≥ 6GB → [DeviceTier.high]；
  /// - RAM ≥ 4GB → [DeviceTier.medium]；
  /// - RAM < 4GB → [DeviceTier.low]；
  /// - 边界保护：RAM 处于 3~4GB 且核心 ≥ 8 时上修为 medium，避免误伤
  ///   中高端但内存略紧的设备；其余 <4GB 严格判为 low（低端机优先降级保稳）。
  static DeviceTier tierForRam(int ramMb, int cores) {
    if (ramMb >= 6 * 1024) return DeviceTier.high;
    if (ramMb >= 4 * 1024) return DeviceTier.medium;
    if (ramMb >= 3 * 1024 && cores >= 8) return DeviceTier.medium;
    return DeviceTier.low;
  }

  /// 获取物理内存（MB）：优先原生通道（iOS），其次 /proc/meminfo（Android），
  /// 最后依据核心数兜底。
  static Future<int> _getRamMb() async {
    // 1) iOS 原生通道。
    try {
      final int? mb = await _channel.invokeMethod<int>('getRamMb');
      if (mb != null && mb > 0) return mb;
    } on PlatformException {
      // 通道未注册（如未接 iOS 原生 / 桌面环境）：继续兜底。
    } catch (_) {
      // 其他异常（MissingPlugin 等）：忽略。
    }

    // 2) Android /proc/meminfo。
    if (Platform.isAndroid) {
      final int? mem = _readMemInfo();
      if (mem != null && mem > 0) return mem;
    }

    // 3) 兜底：核心数粗估（保守 medium，避免误判 high）。
    return Platform.numberOfProcessors >= 8 ? 4 * 1024 : 3 * 1024;
  }

  /// 读取 /proc/meminfo 的 MemTotal（kB → MB）。失败返回 null。
  static int? _readMemInfo() {
    try {
      final File file = File('/proc/meminfo');
      if (!file.existsSync()) return null;
      for (final String line in file.readAsLinesSync()) {
        if (line.startsWith('MemTotal:')) {
          final RegExpMatch? m = RegExp(r'(\d+)\s*kB').firstMatch(line);
          if (m != null) {
            final int kb = int.parse(m.group(1)!);
            return (kb / 1024).round();
          }
        }
      }
    } catch (_) {
      // 无读取权限或格式异常：交还 null。
    }
    return null;
  }

  /// 读取 CPU 频率（MHz，可选）：Android /proc/cpuinfo 的 CPU MHz / BogoMIPS 均值。
  /// 桌面或非 Android 返回 null；读取失败亦返回 null。
  static double? _readCpuMhz() {
    if (!Platform.isAndroid) return null;
    try {
      final File file = File('/proc/cpuinfo');
      if (!file.existsSync()) return null;
      double sum = 0;
      int n = 0;
      for (final String line in file.readAsLinesSync()) {
        if (line.startsWith('CPU MHz') || line.startsWith('BogoMIPS')) {
          final RegExpMatch? m = RegExp(r':\s*([\d.]+)').firstMatch(line);
          if (m != null) {
            sum += double.parse(m.group(1)!);
            n++;
          }
        }
      }
      if (n > 0) return sum / n;
    } catch (_) {
      // 忽略。
    }
    return null;
  }

  /// 平台可读名。
  static String _platformName() {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isIOS) return 'iOS';
    if (Platform.isWindows) return 'Windows';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isLinux) return 'Linux';
    return 'unknown';
  }

  // ==================== 模型分级推荐（轻量模型分档） ====================

  /// 物理内存（GB，小数）。供模型推荐与上下文长度推导使用。
  ///
  /// 直接用 shell 读取系统真实内存，便于按设备能力分档；读取失败兜底 3GB。
  static Future<double> getRamGb() async => (await _getRamMb()) / 1024.0;

  /// 依据设备内存推荐模型档位 id（与 manifest 的模型档位对齐）。
  ///
  /// 三档模型（均 Q4_K_M 量化）：
  /// - RAM ≥ 8GB → `3b`（高配，可跑 3B）；
  /// - RAM ≥ 6GB → `1.5b`（中配，默认）；
  /// - RAM ≥ 4GB → `0.5b`（轻量）；
  /// - RAM < 4GB → null（**不推荐任何 LLM**，走规则引擎）。
  ///
  /// ⚠️ 门槛必须与 manifest.json 的 `min_ram_gb` 严格一致（0.5B→4 / 1.5B→6 /
  /// 3B→8）。此前 `≥4GB → 1.5b` 与清单「1.5B 需 6GB」矛盾：4GB 设备被推荐下载
  /// 1.5B，加载 1GB mmap 后必然内存压力激增 → 华为 LMK 查杀 → 闪退/白屏
  /// （2026-09-29 真机「时有白屏和自动退出」根因）。
  ///
  /// 返回 null 当且仅当设备极度受限（<4GB）：任何 GGUF 都不推荐。
  static String? getRecommendedModelId() {
    final int ramMb = _syncRamMb();
    if (ramMb >= 8 * 1024) return '3b';
    if (ramMb >= 6 * 1024) return '1.5b';
    if (ramMb >= 4 * 1024) return '0.5b';
    return null;
  }

  /// 解析模型文件名中的参数规模（单位 B，公开版）。
  ///
  /// `qwen2.5-1.5b-instruct-q4_k_m.gguf` → 1.5；`...0.5b...` → 0.5；
  /// 解析失败返回 null（未知档位按保守门槛处理，见 [llmMinRamGb]）。
  static double? parseModelParamsB(String fileName) =>
      _parseModelParamsB(fileName);

  /// 某参数规模的 LLM 在本机加载所需的最低内存（GB）。
  ///
  /// 与 manifest.json 各档位的 `min_ram_gb` 一致：
  /// - ≤ 0.5B → 4GB；
  /// - ≤ 1.5B → 6GB；
  /// - ≤ 3B（含更大）→ 8GB；
  /// - 未知档位 → 6GB（保守，宁降级不冒险）。
  ///
  /// 这是**加载门槛**（运行时判断用），与清单的**下载过滤门槛**同源，保证
  /// 「推荐下载的」与「实际会加载的」永远一致，杜绝 4GB 机加载 1.5B 的矛盾。
  static double llmMinRamGb(double? paramsB) {
    if (paramsB == null) return 6;
    if (paramsB <= 0.5) return 4;
    if (paramsB <= 1.5) return 6;
    return 8;
  }

  /// 依据设备内存推荐推理线程数（n_threads）。
  ///
  /// 原则：低端机少开线程避免调度抖动、高端机充分利用多核；结果夹紧在 [2, 8]。
  /// - 低端（<4GB）：2 线程；
  /// - 中端（4~8GB）：4 线程；
  /// - 高端（≥8GB）：min(核心数, 8)。
  static int getRecommendedThreads() {
    final int ramMb = _syncRamMb();
    final int cores = Platform.numberOfProcessors;
    if (ramMb >= 8 * 1024) return cores.clamp(4, 8);
    if (ramMb >= 4 * 1024) return 4;
    return 2;
  }

  /// 依据模型档位推荐上下文长度（n_ctx）。
  ///
  /// 解析模型 id 中的参数规模（如 `0.5b`/`1.5b`/`3b`），按规格分档：
  /// - ≤ 1.5B → 1024（推荐场景足够，控制显存/内存占用）；
  /// - > 1.5B → 2048（更长上下文，3B 容量更大）。
  ///
  /// [modelId] 形如 `0.5b` / `1.5b` / `3b`（忽略大小写与单位前缀）。
  static int getRecommendedContextLength(String modelId) {
    final double? size = _parseModelParamsB(modelId);
    if (size == null) return 1024;
    return size <= 1.5 ? 1024 : 2048;
  }

  /// 解析模型 id 中的参数规模（单位 B，百万）。失败返回 null。
  static double? _parseModelParamsB(String modelId) {
    final RegExpMatch? m = RegExp(r'(\d+(?:\.\d+)?)\s*[Bb]').firstMatch(modelId);
    return m == null ? null : double.tryParse(m.group(1)!);
  }

  /// 同步读取内存（MB）；失败兜底 3GB，避免离线/桌面环境异常。
  ///
  /// 优先 _getRamMb（异步原生 /proc/meminfo），失败时用核心数粗估兜底。
  static int _syncRamMb() {
    // _getRamMb 内部已含 try/catch 与兜底；此处直接同步调用其最终值。
    // 由于 _getRamMb 为 async（仅 iOS 通道 await），这里用宽松兜底避免阻塞。
    // 实际内存检测走 [detect]，本同步方法用于纯本地静态推导（无需 await）。
    try {
      final File f = File('/proc/meminfo');
      if (f.existsSync()) {
        for (final String line in f.readAsLinesSync()) {
          if (line.startsWith('MemTotal:')) {
            final RegExpMatch? m = RegExp(r'(\d+)\s*kB').firstMatch(line);
            if (m != null) return ((int.parse(m.group(1)!)) / 1024).round();
          }
        }
      }
    } catch (_) {}
    return Platform.numberOfProcessors >= 8 ? 4 * 1024 : 3 * 1024;
  }

  /// 设备是否低端（按内存）：用于「低端关闭 GPU 加速」降级判断。
  static bool isLowEnd() => tierForRam(_syncRamMb(), Platform.numberOfProcessors) == DeviceTier.low;
}
