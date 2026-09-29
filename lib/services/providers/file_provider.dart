import '../../core/platform/platform_profile.dart';
import '../../utils/app_log.dart';
import '../model_scan_service.dart';
import '../shared_model_import_service.dart';
import 'capability.dart';

/// 模型文件导入能力抽象（**业务层只依赖本接口**）。
///
/// 四条实现，按平台可用性组装成降级链：
/// 1. [ScanFileProvider] 公共目录扫描（标准 Android 最快）；
/// 2. [SafFileProvider] 系统文件选择器（标准 Android / iOS 文档选择器）；
/// 3. [ShareImportFileProvider] 「分享 / 打开方式」导入（**鸿蒙主路径**）；
/// 4. [AdbPushFileProvider] adb 推送（开发者兜底，仅给出指引）。
abstract class FileProvider {
  /// 实现 id（如 `file.scan`）。
  String get id;

  /// 能力来源。
  CapabilityKind get kind;

  /// 当前可用性（含原因）。
  CapabilityAvailability checkAvailability();

  /// 让用户挑选一个模型文件；返回本地路径（取消 / 不可用返回 null）。
  Future<String?> pickModelFile();

  /// 扫描本地模型文件（无该能力时返回空列表）。
  Future<List<ScannedModelFile>> scanModels();
}

/// 公共目录扫描（标准 Android 的 Download / 文档目录）。
class ScanFileProvider implements FileProvider {
  /// 可注入后端。
  final ModelScanService backend;

  /// 平台画像。
  final PlatformProfile profile;

  ScanFileProvider({ModelScanService? backend, PlatformProfile? profile})
      : backend = backend ?? ModelScanService.instance,
        profile = profile ?? PlatformCapabilities.instance.profile;

  @override
  String get id => 'file.scan';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  CapabilityAvailability checkAvailability() => profile.supportsPublicDirScan
      ? const CapabilityAvailability.yes()
      : CapabilityAvailability.no('${profile.label} 公共目录受限');

  @override
  Future<String?> pickModelFile() async => null;

  @override
  Future<List<ScannedModelFile>> scanModels() async {
    if (!checkAvailability().available) return <ScannedModelFile>[];
    try {
      return await backend.scanForModels();
    } catch (e, st) {
      AppLog.e('file', '公共目录扫描失败', e, st);
      return <ScannedModelFile>[];
    }
  }
}

/// 系统文件选择器（Android SAF / iOS UIDocumentPicker）。
///
/// 经 MethodChannel 调用原生；鸿蒙上 SAF 支持不完整 → 直接判为不可用。
class SafFileProvider implements FileProvider {
  /// 原生通道（可注入替换，便于单测）。
  final Future<String?> Function() channel;

  /// 平台画像。
  final PlatformProfile profile;

  SafFileProvider({Future<String?> Function()? channel, PlatformProfile? profile})
      : channel = channel ?? _defaultChannel,
        profile = profile ?? PlatformCapabilities.instance.profile;

  static Future<String?> _defaultChannel() async => null;

  @override
  String get id => 'file.saf';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  CapabilityAvailability checkAvailability() => profile.supportsSaf
      ? const CapabilityAvailability.yes()
      : CapabilityAvailability.no('${profile.label} SAF 不可用');

  @override
  Future<String?> pickModelFile() async {
    if (!checkAvailability().available) return null;
    try {
      return await channel();
    } catch (e, st) {
      AppLog.e('file', 'SAF 文件选择器失败', e, st);
      return null;
    }
  }

  @override
  Future<List<ScannedModelFile>> scanModels() async => <ScannedModelFile>[];
}

/// 「分享 / 打开方式」导入（三端通用，**鸿蒙唯一可靠路径**）。
///
/// 由 `MainActivity` 收到 ACTION_VIEW / ACTION_SEND 后经
/// `com.styleme.app/shared_file` 通道推给 Dart；冷启动时暂存、就绪后拉取。
class ShareImportFileProvider implements FileProvider {
  /// 可注入后端。
  final SharedModelImportService backend;

  /// 平台画像。
  final PlatformProfile profile;

  ShareImportFileProvider(
      {SharedModelImportService? backend, PlatformProfile? profile})
      : backend = backend ?? SharedModelImportService.instance,
        profile = profile ?? PlatformCapabilities.instance.profile;

  @override
  String get id => 'file.share';

  @override
  CapabilityKind get kind => CapabilityKind.system;

  @override
  CapabilityAvailability checkAvailability() => profile.supportsShareImport
      ? const CapabilityAvailability.yes()
      : const CapabilityAvailability.no('不支持分享导入');

  @override
  Future<String?> pickModelFile() async {
    if (!checkAvailability().available) return null;
    backend.init();
    // 分享导入是「被动」路径：没有同步的文件选择结果，返回 null 由上层
    // 提示用户「在系统分享菜单里选择 StyleMe」。
    return null;
  }

  @override
  Future<List<ScannedModelFile>> scanModels() async => <ScannedModelFile>[];
}

/// adb 推送兜底：不直接选文件，只提供**可执行指引**（开发者 / 极端场景）。
class AdbPushFileProvider implements FileProvider {
  const AdbPushFileProvider();

  @override
  String get id => 'file.adb';

  @override
  CapabilityKind get kind => CapabilityKind.fallback;

  @override
  CapabilityAvailability checkAvailability() =>
      const CapabilityAvailability.yes();

  /// adb 推送指引（设置页 / 错误提示直接展示）。
  static const String guide =
      'adb push <本地模型目录> /sdcard/Android/data/com.styleme.app/files/models/';

  @override
  Future<String?> pickModelFile() async => null;

  @override
  Future<List<ScannedModelFile>> scanModels() async => <ScannedModelFile>[];
}

/// 文件导入降级链：扫描 → SAF → 分享导入 → adb。
class FileProviderChain extends CapabilityChain<FileProvider> {
  /// 候选实现（按平台顺序）。
  @override
  final List<FileProvider> providers;

  FileProviderChain({required this.providers});

  /// 按平台组装：**鸿蒙把「分享导入」提到首位**（SAF 与公共目录扫描
  /// 在鸿蒙上都不可靠），标准 Android 保持「扫描 → SAF」。
  factory FileProviderChain.forProfile(
    PlatformProfile profile, {
    ScanFileProvider? scan,
    SafFileProvider? saf,
    ShareImportFileProvider? share,
  }) {
    final ScanFileProvider s = scan ?? ScanFileProvider(profile: profile);
    final SafFileProvider f = saf ?? SafFileProvider(profile: profile);
    final ShareImportFileProvider sh =
        share ?? ShareImportFileProvider(profile: profile);
    final List<FileProvider> list = profile.isHarmonyOS
        ? <FileProvider>[sh, s, f, const AdbPushFileProvider()]
        : <FileProvider>[s, f, sh, const AdbPushFileProvider()];
    return FileProviderChain(providers: list);
  }

  @override
  String get logTag => 'file';

  @override
  String idOf(FileProvider provider) => provider.id;

  @override
  Future<CapabilityAvailability> availabilityOf(FileProvider provider) async =>
      provider.checkAvailability();

  /// 选文件：逐级尝试，首个返回非空路径者胜出。
  Future<CapabilityResult<String?>> pickModelFile() async {
    final List<String> trail = <String>[];
    for (final FileProvider p in providers) {
      final CapabilityAvailability a = p.checkAvailability();
      if (!a.available) {
        note(trail, p.id, false, a.reason ?? '不可用');
        continue;
      }
      final String? path = await p.pickModelFile();
      note(trail, p.id, path != null, path != null ? '已选文件' : '未选文件');
      if (path != null) {
        return CapabilityResult<String?>.success(path, p.id, trail);
      }
    }
    return CapabilityResult<String?>.failure(trail, '未获取到模型文件');
  }

  /// 聚合扫描：把链上所有具备扫描能力的实现结果合并去重。
  Future<List<ScannedModelFile>> scanModels() async {
    final List<ScannedModelFile> all = <ScannedModelFile>[];
    final Set<String> seen = <String>{};
    for (final FileProvider p in providers) {
      if (!p.checkAvailability().available) continue;
      try {
        for (final ScannedModelFile m in await p.scanModels()) {
          if (seen.add(m.path)) all.add(m);
        }
      } catch (e, st) {
        AppLog.e('file', '扫描实现 ${p.id} 失败', e, st);
      }
    }
    AppLog.i('file', '聚合扫描命中 ${all.length} 个模型文件');
    return all;
  }
}
