import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/model_paths.dart';
import '../core/model_type.dart';
import 'model_download_service.dart';
import 'model_manifest_service.dart';
import 'purchase_service.dart';
import 'sherpa_tts_service.dart';

/// manifest.json 内语音包清单的路径（与模型清单同源；URL 只在资产文件，
/// lib/ 零 URL 字面量，维持离线红线）。
const String kVoicePackManifestAsset = 'assets/models/manifest.json';

/// 当前语音包的 SharedPreferences 键（重启自动恢复）。
const String kVoicePackCurrentPrefsKey = 'voice_pack_current';

/// 系统原生音色包 id（manifest `type: system`；无模型文件，走 flutter_tts）。
const String kSystemVoicePackId = 'system-default';

/// 内置默认女声包 id（复用语音主模型 `models/tts/`，无需重复下载）。
const String kBuiltinFemalePackId = 'builtin-female';

/// 语音包落盘子目录名（`models/voice_packs/<pack_id>/`）。
const String kVoicePacksDirName = 'voice_packs';

// ====================================================================
// 数据模型
// ====================================================================

/// manifest `voice_packs` 数组中的一条（纯元数据，来自资产清单）。
class VoicePackManifestEntry {
  final String id;
  final String name;
  final String description;
  final String type; // piper / system
  final double sizeMb;
  final String sampleText;
  final bool recommended;
  final bool builtin;

  /// 价格（元；0 = 免费）。
  final double price;

  /// 是否付费包（true 时使用前需购买 / 兑换 / 试用 / 赞助）。
  final bool isPremium;

  /// 试用天数（manifest 下发，默认 7；0 = 不可试用）。
  final int previewDays;

  /// 品牌赞助方（非空 = 赞助包，免费向所有用户开放）。
  final String sponsor;

  /// 归档内的关键文件名（UI 展示用）。
  final List<String> files;

  /// 下载镜像（多源依次降级；支持 ModelScope / GitHub / Gitee 直链）。
  final List<String> downloadUrls;

  /// 分片下载地址（≤100MB 上限镜像用；与 [partSizes] 等长）。
  final List<String> downloadParts;
  final List<int?> partSizes;

  /// 归档类型（tar.bz2 / zip / none）。
  final String archiveType;

  /// 归档完整字节数（实测值；0 = 未知）。
  final int sizeBytes;

  /// 归档 MD5（空 = 跳过校验，靠解压关键文件兜底）。
  final String md5;

  const VoicePackManifestEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.type,
    required this.sizeMb,
    required this.sampleText,
    required this.recommended,
    required this.builtin,
    required this.price,
    required this.isPremium,
    required this.previewDays,
    required this.sponsor,
    required this.files,
    required this.downloadUrls,
    required this.downloadParts,
    required this.partSizes,
    required this.archiveType,
    required this.sizeBytes,
    required this.md5,
  });

  /// 从 manifest JSON 解析（缺字段给安全默认值）。
  factory VoicePackManifestEntry.fromJson(Map<String, dynamic> json) {
    List<String> strList(dynamic v) => v is List
        ? v.map((dynamic e) => e.toString()).where((String s) => s.isNotEmpty).toList()
        : const <String>[];
    List<int?> intList(dynamic v) => v is List
        ? v.map((dynamic e) => (e as num?)?.toInt()).toList()
        : const <int?>[];
    return VoicePackManifestEntry(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      type: (json['type'] as String?) ?? 'piper',
      sizeMb: (json['size_mb'] as num?)?.toDouble() ?? 0,
      sampleText: (json['sample_text'] as String?) ?? '你好，我是你的穿搭助手。',
      recommended: (json['recommended'] as bool?) ?? false,
      builtin: (json['builtin'] as bool?) ?? false,
      price: (json['price'] as num?)?.toDouble() ?? 0,
      isPremium: (json['is_premium'] as bool?) ?? false,
      previewDays: (json['preview_days'] as num?)?.toInt() ?? 7,
      sponsor: (json['sponsor'] as String?) ?? '',
      files: strList(json['files']),
      downloadUrls: strList(json['download_urls']),
      downloadParts: strList(json['download_parts']),
      partSizes: intList(json['part_sizes']),
      archiveType: (json['archive_type'] as String?) ?? 'none',
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      md5: (json['md5'] as String?) ?? '',
    );
  }

  /// 是否品牌赞助包（免费向所有用户开放）。
  bool get isSponsored => sponsor.isNotEmpty;
}

/// 语音包运行时视图（manifest 元数据 + 本地安装状态 + 商业化状态合成）。
class VoicePack {
  final String id;
  final String name;
  final String description;
  final String type; // piper / system / custom
  final double sizeMb;
  final String sampleText;
  final bool installed;

  /// 是否自定义导入包（无 manifest 条目）。
  final bool isCustom;
  final bool isCurrent;

  /// 沙盒内的模型目录（加载用；系统包为 null）。
  final String? dir;

  // 商业化字段。
  final double price;
  final bool isPremium;
  final bool sponsored;
  final int previewDays;
  final String? sponsorName;

  /// 是否已解锁（购买 / 兑换 / 赞助 / 试用中 / 免费）。
  final bool unlocked;

  /// 试用剩余天数（非付费包恒 0）。
  final int trialDaysLeft;

  /// 自定义包是否缺关键文件（true 时不可使用，可继续补文件）。
  final bool incomplete;

  const VoicePack({
    required this.id,
    required this.name,
    required this.description,
    required this.type,
    required this.sizeMb,
    required this.sampleText,
    required this.installed,
    required this.isCustom,
    required this.isCurrent,
    required this.dir,
    required this.price,
    required this.isPremium,
    required this.sponsored,
    required this.previewDays,
    required this.sponsorName,
    required this.unlocked,
    required this.trialDaysLeft,
    required this.incomplete,
    required this.builtinSafe,
    required this.installedInBuiltin,
  });

  /// 是否可删除（系统包不可删；内置包仅当用户单独下载过副本才可删）。
  bool get deletable => type != 'system' && !(builtinSafe && installedInBuiltin);

  /// 内置标记（manifest builtin，自定义包为 false）。
  final bool builtinSafe;

  /// 内置包是否正以「主模型目录」形态安装（models/tts；此时不可删）。
  final bool installedInBuiltin;
}

/// 自定义导入包的 meta.json 结构（存于包目录内，描述来源与完整性）。
class VoicePackMeta {
  final String id;
  final String name;
  final String type; // custom
  final String sampleText;
  final String source; // import / download
  final String modelDir; // 相对包目录的子路径（归档嵌套时非空）
  final bool incomplete;
  final String createdAt;

  const VoicePackMeta({
    required this.id,
    required this.name,
    required this.type,
    required this.sampleText,
    required this.source,
    required this.modelDir,
    required this.incomplete,
    required this.createdAt,
  });

  factory VoicePackMeta.fromJson(Map<String, dynamic> json) => VoicePackMeta(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        type: (json['type'] as String?) ?? 'custom',
        sampleText: (json['sample_text'] as String?) ?? '你好，我是你的穿搭助手。',
        source: (json['source'] as String?) ?? 'import',
        modelDir: (json['model_dir'] as String?) ?? '',
        incomplete: (json['incomplete'] as bool?) ?? false,
        createdAt: (json['created_at'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'id': id,
        'name': name,
        'type': type,
        'sample_text': sampleText,
        'source': source,
        'model_dir': modelDir,
        'incomplete': incomplete,
        'created_at': createdAt,
      };
}

// ====================================================================
// 服务
// ====================================================================

/// 语音包服务：清单解析 / 下载 / 导入 / 切换 / 删除 / 持久化恢复。
///
/// 下载复用 [ModelDownloadService]（流式 + 断点续传 + 多源降级 + 分片），
/// 本文件**不含任何网络代码**（离线红线：HttpClient 仅存在于白名单 5 文件）；
/// 切换与恢复经 [SherpaTtsService.loadModel] 立即生效（纯本地加载）。
class VoicePackService {
  VoicePackService._();

  static final VoicePackService instance = VoicePackService._();

  List<VoicePackManifestEntry>? _manifestCache;

  /// 最近一次操作错误文案（UI 展示）。
  String? lastError;

  // -------------------- 清单 --------------------

  /// 读取资产清单中的 voice_packs（幂等缓存；[force] 强制重读）。
  Future<List<VoicePackManifestEntry>> loadManifest({bool force = false}) async {
    if (!force && _manifestCache != null) return _manifestCache!;
    try {
      final String json = await rootBundle.loadString(kVoicePackManifestAsset);
      final dynamic decoded = jsonDecode(json);
      final List<dynamic> list = decoded is Map
          ? (decoded['voice_packs'] as List? ?? <dynamic>[])
          : const <dynamic>[];
      _manifestCache = <VoicePackManifestEntry>[
        for (final dynamic item in list)
          if (item is Map<String, dynamic>)
            VoicePackManifestEntry.fromJson(item),
      ];
    } catch (e) {
      debugPrint('[VoicePack] 清单解析失败：$e');
      _manifestCache = const <VoicePackManifestEntry>[];
    }
    return _manifestCache!;
  }

  // -------------------- 目录与状态 --------------------

  /// 沙盒语音包根目录 `models/voice_packs/`。
  Future<Directory> packsDirectory() async {
    final Directory models = await ModelPaths.modelsDirectory();
    final Directory dir = Directory(p.join(models.path, kVoicePacksDirName));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 目录是否含可加载的 TTS 关键文件：*.onnx 且（tokens.txt 或 tts_config.json）。
  static Future<bool> isDirLoadable(String dir) async {
    try {
      final Directory d = Directory(dir);
      if (!await d.exists()) return false;
      bool hasOnnx = false;
      await for (final FileSystemEntity e in d.list()) {
        if (e is File) {
          final String ext = p.extension(e.path).toLowerCase();
          if (ext == '.onnx') hasOnnx = true;
        }
      }
      if (!hasOnnx) return false;
      return await File(p.join(dir, 'tokens.txt')).exists() ||
          await File(p.join(dir, 'tts_config.json')).exists();
    } catch (_) {
      return false;
    }
  }

  /// 包目录内的真实模型目录（处理归档嵌套：meta.model_dir 优先）。
  Future<String?> resolvePackModelDir(String packId) async {
    final Directory root = await packsDirectory();
    final String packDir = p.join(root.path, packId);
    if (!await Directory(packDir).exists()) return null;
    final VoicePackMeta? meta = await _readMeta(packDir);
    final String sub = meta?.modelDir ?? '';
    final String dir = sub.isEmpty ? packDir : p.join(packDir, sub);
    if (await isDirLoadable(dir)) return dir;
    // meta 缺失 / model_dir 失效：目录内递归找一次。
    final String nested = await ModelDownloadService.resolveModelDir(packDir);
    return nested == packDir && !await isDirLoadable(packDir) ? null : nested;
  }

  Future<VoicePackMeta?> _readMeta(String packDir) async {
    try {
      final File f = File(p.join(packDir, 'meta.json'));
      if (!await f.exists()) return null;
      final dynamic decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) return VoicePackMeta.fromJson(decoded);
    } catch (_) {}
    return null;
  }

  Future<void> _writeMeta(String packDir, VoicePackMeta meta) async {
    final File f = File(p.join(packDir, 'meta.json'));
    await f.writeAsString(
      const JsonEncoder.withIndent('  ').convert(meta.toJson()),
      flush: true,
    );
  }

  // -------------------- 列表 --------------------

  /// 全部语音包（manifest 包 + 自定义包 + 安装/解锁/当前状态）。
  Future<List<VoicePack>> listPacks() async {
    final List<VoicePackManifestEntry> entries = await loadManifest();
    final Directory root = await packsDirectory();
    final String currentId = await currentPackId();

    // manifest 包安装状态。
    final Map<String, (String?, bool)> manifestState =
        <String, (String?, bool)>{}; // id -> (dir, installedInBuiltin)
    for (final VoicePackManifestEntry e in entries) {
      if (e.type == 'system') {
        manifestState[e.id] = (null, false);
        continue;
      }
      if (e.id == kBuiltinFemalePackId) {
        // 内置女声：优先独立下载副本，其次主模型目录 models/tts。
        final String? own = await resolvePackModelDir(e.id);
        if (own != null) {
          manifestState[e.id] = (own, false);
        } else {
          final Directory models = await ModelPaths.modelsDirectory();
          final String ttsDir = p.join(models.path, 'tts');
          manifestState[e.id] = (
            await isDirLoadable(ttsDir) ? ttsDir : null,
            await isDirLoadable(ttsDir),
          );
        }
        continue;
      }
      manifestState[e.id] = (await resolvePackModelDir(e.id), false);
    }

    // 自定义包扫描。
    final List<CustomPackMeta> customs = <CustomPackMeta>[];
    try {
      await for (final FileSystemEntity e in root.list()) {
        if (e is! Directory) continue;
        final String name = p.basename(e.path);
        if (!name.startsWith('custom_')) continue;
        final VoicePackMeta? meta = await _readMeta(e.path);
        final String? modelDir = await _customModelDir(e.path, meta);
        customs.add(CustomPackMeta(
          id: name,
          name: meta?.name ?? name,
          sampleText: meta?.sampleText ?? '你好，我是你的穿搭助手。',
          dir: modelDir,
          installed: modelDir != null,
          incomplete: meta?.incomplete ?? !(modelDir != null),
          sizeMb: await _dirSizeMb(e.path),
        ));
      }
    } catch (_) {}

    final String effCurrent = currentId.isEmpty
        ? (manifestState[kBuiltinFemalePackId]?.$1 != null
            ? kBuiltinFemalePackId
            : kSystemVoicePackId)
        : currentId;

    // 商业化状态（IO 侧算好再交给纯函数合成）：
    // 解锁 = 赞助 / 已购买（含兑换）/ 试用中；付费包逐个判定。
    final Map<String, int> trialLeft = <String, int>{};
    final Set<String> unlockedIds = <String>{};
    for (final VoicePackManifestEntry e in entries) {
      if (!e.isPremium || e.isSponsored) continue;
      final bool purchased =
          await PurchaseService.instance.isPurchased(e.id);
      final int left = purchased
          ? 0
          : await PurchaseService.instance.trialRemainingDays(
              e.id,
              previewDays: e.previewDays,
            );
      trialLeft[e.id] = left;
      if (purchased || left > 0) unlockedIds.add(e.id);
    }

    return composePacks(
      entries: entries,
      manifestDirs: <String, String?>{
        for (final MapEntry<String, (String?, bool)> m in manifestState.entries)
          m.key: m.value.$1,
      },
      installedInBuiltinIds: <String>{
        for (final MapEntry<String, (String?, bool)> m in manifestState.entries)
          if (m.value.$2) m.key,
      },
      customPacks: customs,
      currentId: effCurrent,
      unlockedIds: unlockedIds,
      trialDaysLeft: trialLeft,
    );
  }

  /// 自定义包的真实模型目录（model_dir 优先，嵌套兜底）。
  Future<String?> _customModelDir(String packDir, VoicePackMeta? meta) async {
    final String sub = meta?.modelDir ?? '';
    final String dir = sub.isEmpty ? packDir : p.join(packDir, sub);
    if (await isDirLoadable(dir)) return dir;
    if (meta?.incomplete == true) return null;
    final String nested = await ModelDownloadService.resolveModelDir(packDir);
    return nested == packDir && !await isDirLoadable(packDir) ? null : nested;
  }

  Future<double> _dirSizeMb(String dir) async {
    int total = 0;
    try {
      await for (final FileSystemEntity e
          in Directory(dir).list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    } catch (_) {}
    return total / (1024 * 1024);
  }

  /// 列表合成（**纯函数**，便于单测）：
  /// [manifestDirs] 为 manifest 包的模型目录（null = 未安装）；
  /// [installedInBuiltinIds] 为以主模型目录形态安装的内置包 id；
  /// [customPacks] 为自定义包；[currentId] 为当前生效包 id；
  /// [unlockedIds] 为已解锁（购买 / 兑换 / 试用中）的付费包 id；
  /// [trialDaysLeft] 为付费包剩余试用天数。
  static List<VoicePack> composePacks({
    required List<VoicePackManifestEntry> entries,
    required Map<String, String?> manifestDirs,
    required Set<String> installedInBuiltinIds,
    required List<CustomPackMeta> customPacks,
    required String currentId,
    Set<String> unlockedIds = const <String>{},
    Map<String, int> trialDaysLeft = const <String, int>{},
  }) {
    final List<VoicePack> out = <VoicePack>[];
    for (final VoicePackManifestEntry e in entries) {
      final String? dir = manifestDirs[e.id];
      final bool isSystem = e.type == 'system';
      final bool installed = isSystem || dir != null;
      final bool unlocked =
          !e.isPremium || e.isSponsored || unlockedIds.contains(e.id);
      out.add(VoicePack(
        id: e.id,
        name: e.name,
        description: e.description,
        type: e.type,
        sizeMb: e.sizeMb,
        sampleText: e.sampleText,
        installed: installed,
        isCustom: false,
        isCurrent: installed && e.id == currentId,
        dir: dir,
        price: e.price,
        isPremium: e.isPremium,
        sponsored: e.isSponsored,
        previewDays: e.previewDays,
        sponsorName: e.isSponsored ? e.sponsor : null,
        unlocked: unlocked,
        trialDaysLeft: e.isPremium ? (trialDaysLeft[e.id] ?? 0) : 0,
        incomplete: false,
        builtinSafe: e.builtin,
        installedInBuiltin: installedInBuiltinIds.contains(e.id) && dir != null,
      ));
    }
    for (final CustomPackMeta c in customPacks) {
      out.add(VoicePack(
        id: c.id,
        name: c.name,
        description: '自定义导入的语音包',
        type: 'custom',
        sizeMb: c.sizeMb,
        sampleText: c.sampleText,
        installed: c.installed,
        isCustom: true,
        isCurrent: c.installed && c.id == currentId,
        dir: c.dir,
        price: 0,
        isPremium: false,
        sponsored: false,
        previewDays: 0,
        sponsorName: null,
        unlocked: true,
        trialDaysLeft: 0,
        // 透传扫描结果：目录存在（installed）但缺关键文件（incomplete）时，
        // 两者可同时为 true，不可用 `!installed` 派生。
        incomplete: c.incomplete,
        builtinSafe: false,
        installedInBuiltin: false,
      ));
    }
    return out;
  }

  // -------------------- 下载 --------------------

  /// 下载语音包（复用 ModelDownloadService：流式 / 断点续传 / 多源降级 /
  /// 分片拼接 / MD5 校验），解压后记录 meta.json。返回是否成功。
  Future<bool> downloadPack(
    String packId, {
    void Function(double fraction, String speedText, String etaText)? onProgress,
    DownloadCancelToken? cancel,
  }) async {
    lastError = null;
    final List<VoicePackManifestEntry> entries = await loadManifest();
    final VoicePackManifestEntry? entry =
        entries.where((VoicePackManifestEntry e) => e.id == packId).firstOrNull;
    if (entry == null) {
      lastError = '清单中没有该语音包';
      return false;
    }
    if (entry.type == 'system') {
      lastError = '系统音色无需下载';
      return false;
    }
    final Directory root = await packsDirectory();
    final String destDir = p.join(root.path, entry.id);
    final ModelInfo info = modelInfoFor(entry);
    final bool ok = await ModelDownloadService.instance.downloadAndExtractArchive(
      info: info,
      destDir: destDir,
      asrMode: false,
      cancel: cancel,
      onProgress: (ModelDownloadProgress pr) =>
          onProgress?.call(pr.fraction, pr.speedText, pr.etaText),
    );
    if (!ok) {
      lastError = '下载或解压失败，请检查网络后重试（已完成分片会保留）';
      return false;
    }
    final String modelDir = await ModelDownloadService.resolveModelDir(destDir);
    final String sub =
        modelDir == destDir ? '' : p.relative(modelDir, from: destDir);
    await _writeMeta(
      destDir,
      VoicePackMeta(
        id: entry.id,
        name: entry.name,
        type: entry.type,
        sampleText: entry.sampleText,
        source: 'download',
        modelDir: sub,
        incomplete: false,
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    return true;
  }

  /// 由 manifest 条目构造 ModelInfo（**公开静态**，供单测校验字段映射）。
  static ModelInfo modelInfoFor(VoicePackManifestEntry e) => ModelInfo(
        type: ModelType.tts,
        id: e.id,
        name: e.name,
        description: e.description,
        sizeMb: e.sizeMb.toInt(),
        fileName: '${e.id}.tar.bz2',
        downloadUrls: e.downloadUrls,
        md5: e.md5,
        recommended: e.recommended,
        minRamGb: 0,
        archiveType: e.archiveType,
        downloadParts: e.downloadParts,
        partSizes: e.partSizes,
        sizeBytes: e.sizeBytes,
      );

  // -------------------- 删除 --------------------

  /// 删除语音包（系统包不可删；内置包仅当存在独立下载副本才可删；
  /// 当前使用中的包删除后自动切回默认女声 / 系统音色）。返回是否成功。
  Future<bool> deleteVoicePack(String packId) async {
    lastError = null;
    if (packId == kSystemVoicePackId) {
      lastError = '系统音色不可删除';
      return false;
    }
    final Directory root = await packsDirectory();
    final String packDir = p.join(root.path, packId);
    if (!await Directory(packDir).exists()) {
      // 内置女声以 models/tts 形态安装：删除语音包副本无意义（那是主模型）。
      lastError = packId == kBuiltinFemalePackId
          ? '默认女声随语音模型安装，请到「模型与离线」中删除语音模型'
          : '该语音包尚未下载';
      return false;
    }
    try {
      await Directory(packDir).delete(recursive: true);
    } catch (e) {
      lastError = '删除失败：$e';
      return false;
    }
    // 当前使用中的包被删：切回默认（builtin-female 若可用，否则系统音色）。
    final String cur = await currentPackId();
    if (cur == packId) {
      final String fallback =
          await resolvePackModelDir(kBuiltinFemalePackId) != null
              ? kBuiltinFemalePackId
              : kSystemVoicePackId;
      if (fallback == kSystemVoicePackId) {
        SherpaTtsService.instance.unload();
        await _setCurrent(kSystemVoicePackId);
      } else {
        await applyPack(fallback);
      }
    }
    return true;
  }

  // -------------------- 自定义导入 --------------------

  /// 从暂存目录导入自定义语音包（原生文件选择器已把选中文件复制到 [stagingDir]）。
  ///
  /// 校验：至少一个 .onnx；有 tokens.txt / tts_config.json 即视为完整，
  /// 否则记 incomplete（可后续继续补文件）。返回包 id，失败返回 null。
  Future<String?> importFromStaging(String stagingDir, {String? name}) async {
    lastError = null;
    final Directory staging = Directory(stagingDir);
    if (!await staging.exists()) {
      lastError = '暂存目录不存在';
      return null;
    }
    final List<File> files = <File>[];
    int onnxCount = 0;
    await for (final FileSystemEntity e in staging.list()) {
      if (e is File) {
        files.add(e);
        if (p.extension(e.path).toLowerCase() == '.onnx') onnxCount++;
      }
    }
    if (onnxCount == 0) {
      lastError = '未选择 .onnx 模型文件，无法导入';
      return null;
    }
    final Directory root = await packsDirectory();
    final String packId = 'custom_${const Uuid().v4().substring(0, 8)}';
    final String packDir = p.join(root.path, packId);
    await Directory(packDir).create(recursive: true);
    bool hasTokens = false;
    for (final File f in files) {
      final String base = p.basename(f.path); // 仅取文件名，防路径穿越。
      final String dest = p.join(packDir, base);
      await f.copy(dest);
      if (base.toLowerCase() == 'tokens.txt' ||
          base.toLowerCase() == 'tts_config.json') {
        hasTokens = true;
      }
    }
    final String display = (name?.trim().isNotEmpty == true
            ? name!.trim()
            : _onnxDisplayName(files))
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '');
    await _writeMeta(
      packDir,
      VoicePackMeta(
        id: packId,
        name: display.isEmpty ? packId : display,
        type: 'custom',
        sampleText: '你好，我是自定义音色。',
        source: 'import',
        modelDir: '',
        incomplete: !hasTokens,
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    try {
      await staging.delete(recursive: true);
    } catch (_) {}
    if (!hasTokens) {
      lastError = '已导入模型，但缺少 tokens.txt / tts_config.json，暂不可用；'
          '可继续分享或选择补齐文件';
    }
    return packId;
  }

  /// 首个 .onnx 的基础名（导入默认名）。
  static String _onnxDisplayName(List<File> files) {
    for (final File f in files) {
      if (p.extension(f.path).toLowerCase() == '.onnx') {
        return p.basenameWithoutExtension(f.path);
      }
    }
    return '';
  }

  /// 分享接收的单个语音包文件：优先补进最近一个未完整的自定义包，
  /// 否则新建（等待后续补文件）。返回包 id；文件类型不符返回 null。
  Future<String?> receiveSharedFile(String path) async {
    final String base = p.basename(path).toLowerCase();
    final bool isPackFile = base.endsWith('.onnx') ||
        base.endsWith('.onnx.json') ||
        base == 'tokens.txt' ||
        base == 'lexicon.txt' ||
        base.endsWith('.fst');
    if (!isPackFile) return null;

    final Directory root = await packsDirectory();
    String? targetId;
    // 找最近一个未完整的自定义包（按 meta.createdAt 倒序）。
    final List<Directory> customs = <Directory>[];
    try {
      await for (final FileSystemEntity e in root.list()) {
        if (e is Directory && p.basename(e.path).startsWith('custom_')) {
          customs.add(e);
        }
      }
    } catch (_) {}
    final Map<String, String> createdAtOf = <String, String>{};
    for (final Directory d in customs) {
      createdAtOf[d.path] = (await _readMeta(d.path))?.createdAt ?? '';
    }
    customs.sort((Directory a, Directory b) =>
        (createdAtOf[b.path] ?? '').compareTo(createdAtOf[a.path] ?? ''));
    for (final Directory d in customs) {
      final VoicePackMeta? meta = await _readMeta(d.path);
      if (meta?.incomplete == true) {
        targetId = p.basename(d.path);
        break;
      }
    }
    try {
      if (targetId != null) {
        final String packDir = p.join(root.path, targetId);
        final File dest = File(p.join(packDir, p.basename(path)));
        await File(path).copy(dest.path);
        final VoicePackMeta? meta = await _readMeta(packDir);
        final bool hasTokens = base == 'tokens.txt' ||
            base == 'tts_config.json' ||
            await File(p.join(packDir, 'tokens.txt')).exists() ||
            await File(p.join(packDir, 'tts_config.json')).exists();
        if (meta != null) {
          await _writeMeta(
            packDir,
            VoicePackMeta(
              id: meta.id,
              name: meta.name,
              type: meta.type,
              sampleText: meta.sampleText,
              source: meta.source,
              modelDir: meta.modelDir,
              incomplete: !hasTokens,
              createdAt: meta.createdAt,
            ),
          );
        }
        lastError = hasTokens ? null : '已补入文件，仍缺 tokens.txt / tts_config.json';
        return targetId;
      }
      // 新建暂存包目录。
      final String packId = 'custom_${const Uuid().v4().substring(0, 8)}';
      final String packDir = p.join(root.path, packId);
      await Directory(packDir).create(recursive: true);
      await File(path).copy(p.join(packDir, p.basename(path)));
      final bool hasTokens =
          base == 'tokens.txt' || base == 'tts_config.json';
      await _writeMeta(
        packDir,
        VoicePackMeta(
          id: packId,
          name: p.basenameWithoutExtension(path),
          type: 'custom',
          sampleText: '你好，我是自定义音色。',
          source: 'import',
          modelDir: '',
          incomplete: !hasTokens,
          createdAt: DateTime.now().toIso8601String(),
        ),
      );
      lastError = hasTokens
          ? null
          : '已收到模型文件，请继续分享 tokens.txt / tts_config.json 完成导入';
      return packId;
    } catch (e) {
      lastError = '导入失败：$e';
      return null;
    }
  }

  // -------------------- 切换 / 恢复 / 持久化 --------------------

  /// 当前语音包 id（prefs；空 = 未设置，展示层回退内置女声 / 系统音色）。
  Future<String> currentPackId() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(kVoicePackCurrentPrefsKey) ?? '';
  }

  /// 当前语音包显示名（设置页入口 / 语音包页顶栏用；未设置时回退语义名）。
  Future<String> currentPackDisplayName() async {
    final String id = await currentPackId();
    final List<VoicePack> packs = await listPacks();
    for (final VoicePack pack in packs) {
      if (pack.id == id) return pack.name;
    }
    return id.isEmpty ? '默认女声（内置）' : id;
  }

  Future<void> _setCurrent(String id) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(kVoicePackCurrentPrefsKey, id);
  }

  /// 切换语音包（**立即生效**：加载成功才写持久化；失败保持原状）。
  ///
  /// 付费门禁：付费包需已解锁（购买 / 兑换 / 赞助 / 试用中）才能启用。
  Future<bool> applyPack(String packId) async {
    lastError = null;
    if (packId == kSystemVoicePackId) {
      SherpaTtsService.instance.unload();
      await _setCurrent(kSystemVoicePackId);
      return true;
    }
    // 商业化门禁（仅 manifest 中的付费包；自定义包免费）。
    final List<VoicePackManifestEntry> entries = await loadManifest();
    final VoicePackManifestEntry? entry =
        entries.where((VoicePackManifestEntry e) => e.id == packId).firstOrNull;
    if (entry != null && entry.isPremium && !entry.isSponsored) {
      final bool unlocked = await PurchaseService.instance.isUnlocked(
        packId: entry.id,
        isPremium: entry.isPremium,
        sponsored: entry.isSponsored,
        previewDays: entry.previewDays,
      );
      if (!unlocked) {
        lastError = '该语音包尚未解锁（可试用 / 购买 / 兑换）';
        return false;
      }
    }
    final String? dir = await resolvePackModelDir(packId) ??
        (packId == kBuiltinFemalePackId
            ? await _builtinFemaleFallbackDir()
            : null);
    if (dir == null) {
      lastError = '语音包文件不存在或已损坏，请重新下载';
      return false;
    }
    final bool ok = SherpaTtsService.instance.loadModel(dir);
    if (!ok) {
      lastError = '语音包加载失败，已保持当前音色';
      return false;
    }
    await _setCurrent(packId);
    return true;
  }

  Future<String?> _builtinFemaleFallbackDir() async {
    final Directory models = await ModelPaths.modelsDirectory();
    final String ttsDir = p.join(models.path, 'tts');
    return await isDirLoadable(ttsDir) ? ttsDir : null;
  }

  /// 应用启动恢复（幂等，失败静默走系统音色兜底）。
  Future<void> restoreOnStartup() async {
    try {
      final String id = await currentPackId();
      if (id.isEmpty || id == kSystemVoicePackId) return; // 默认走主模型加载。
      final String? dir = await resolvePackModelDir(id);
      if (dir == null) return; // 包被清理：保持默认加载链路。
      SherpaTtsService.instance.loadModel(dir);
    } catch (_) {
      // 恢复失败不阻塞启动；speak 时自动回退系统 TTS。
    }
  }
}

// ====================================================================
// 辅助类型
// ====================================================================

/// 自定义包扫描结果（listPacks 内部装配用）。
class CustomPackMeta {
  final String id;
  final String name;
  final String sampleText;
  final String? dir;
  final bool installed;
  final bool incomplete;
  final double sizeMb;

  const CustomPackMeta({
    required this.id,
    required this.name,
    required this.sampleText,
    required this.dir,
    required this.installed,
    required this.incomplete,
    required this.sizeMb,
  });
}

extension _FirstOrNull<E> on Iterable<E> {
  E? get firstOrNull => isEmpty ? null : first;
}
