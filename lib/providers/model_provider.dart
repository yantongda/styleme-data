import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/device_utils.dart';
import '../core/database_helper.dart';
import '../core/model_manager.dart';
import '../core/model_paths.dart';
import '../models/model_version.dart';
import '../services/model_download_service.dart';
import '../services/model_manifest_service.dart';
import '../services/sherpa_asr_service.dart';
import '../services/sherpa_kws_service.dart';
import '../services/sherpa_tts_service.dart';
import '../services/wifi_only_queue.dart';

/// 单个模型的下载/使用状态。
enum ModelDownloadStatus {
  /// 未下载（可下载）。
  notDownloaded,

  /// 下载中（[progress] 0~1）。
  downloading,

  /// 已下载可用。
  completed,

  /// 下载失败。
  failed,

  /// 已暂停（**保留分片**，可继续）。
  paused,
}

/// 模型管理状态（Riverpod）：清单、下载进度、当前模型、切换与删除。
///
/// 串联：下载完成 → [ModelManager] 加载（有后端）/ 记录版本（无后端）→ 生效；
/// 删除 → 若当前在用则卸载并回退规则引擎；切换 → 释放旧模型加载新模型。
/// 覆盖全部 6 类预置模型（LLM / 图像识别 / 分割 / 声纹 / ASR / TTS），其中
/// ASR / TTS 为系统原生能力（fileName 为空，标记「系统原生」，无需下载）。
class ModelProvider extends ChangeNotifier {
  ModelProvider() {
    _init();
  }

  /// 设备内存（GB）。
  double _ramGb = 0;
  double get ramGb => _ramGb;

  /// 设备推荐 LLM 档位 id（[DeviceUtils.getRecommendedModelId]）。
  /// <4GB 设备返回 null（本机内存不跑 LLM，走规则引擎）。
  String? get recommendedId => DeviceUtils.getRecommendedModelId();

  /// 过滤后的模型清单（已按内存过滤、推荐置顶、系统原生保留）。
  List<ModelInfo> _models = const <ModelInfo>[];
  List<ModelInfo> get models => _models;

  /// 按分组聚合的模型清单（UI 分组展示；组内保持过滤后顺序）。
  Map<ModelGroup, List<ModelInfo>> get modelsByGroup =>
      ModelGroupUtils.groupModels(_models);

  /// 一键下载推荐集（priority ≤ 2 且内存达标、非系统原生）。
  List<ModelInfo> get recommendedModels =>
      ModelManifestService.instance.recommendedModelsForDevice(_models, _ramGb);

  /// 清单加载状态。
  bool _loadingManifest = false;
  bool get loadingManifest => _loadingManifest;

  /// 清单错误信息（拉取失败）。
  String? _manifestError;
  String? get manifestError => _manifestError;

  /// 清单是否来自内置回退（远程不可用时）。
  bool get usingBuiltIn => ModelManifestService.instance.usingBuiltIn;

  /// 各模型下载状态（按 id）。
  final Map<String, ModelDownloadStatus> _status =
      <String, ModelDownloadStatus>{};
  final Map<String, double> _progress = <String, double>{};
  final Map<String, String?> _errors = <String, String?>{};

  /// 当前生效（已加载）模型的文件名（启动期即可从版本记录获得，无需清单）。
  String? _activeFileName;
  String? get activeFileName => _activeFileName;

  /// 某模型是否当前在用。
  bool isActive(ModelInfo info) => _activeFileName == info.fileName;

  /// 已下载模型文件名集合（用于「已下载」判定，避免逐行异步查询）。
  final Set<String> _downloaded = <String>{};

  /// 已下载的归档模型（asr/tts）id 集合：其文件在 `models/<type>/` 子目录，
  /// 不能用顶层文件名判定，单独维护。
  final Set<String> _archiveDownloaded = <String>{};

  /// 查询某模型是否已下载（同步，基于本地扫描缓存）。
  ///
  /// 系统原生（asr/tts 无独立模型文件时）视为未下载；内置模型文件已拷贝到沙盒即视为可用；
  /// 归档模型（asr/tts 多文件）以 `models/<type>/` 子目录关键文件判定。
  bool isDownloaded(ModelInfo info) {
    if (info.isSystemNative) return false;
    if (info.archiveType != 'none') {
      return _archiveDownloaded.contains(info.id);
    }
    return (info.builtin && _downloaded.contains(info.fileName)) ||
        _downloaded.contains(info.fileName);
  }

  /// 某模型是否需要/可下载（系统原生 / 内置模型无需下载）。
  bool canDownload(ModelInfo info) => !info.isSystemNative && !info.builtin;

  /// 各模型的取消令牌（用于「取消」下载）。
  final Map<String, DownloadCancelToken> _tokens =
      <String, DownloadCancelToken>{};

  /// 各模型最近一次进度明细（速度 / 剩余时间 / 已下载字节）。
  final Map<String, ModelDownloadProgress> _progressDetail =
      <String, ModelDownloadProgress>{};

  ModelDownloadStatus statusOf(String id) =>
      _status[id] ?? ModelDownloadStatus.notDownloaded;
  double progressOf(String id) => _progress[id] ?? 0.0;
  String? errorOf(String id) => _errors[id];

  /// 进度明细（速度 / 剩余时间 / 已下载量）；无记录返回 null。
  ModelDownloadProgress? progressDetailOf(String id) => _progressDetail[id];

  // ==================== 批量下载（一键推荐） ====================

  /// 批量下载进行中。
  bool _batchActive = false;
  bool get batchActive => _batchActive;

  /// 批量下载整体进度 0~1。
  double _batchProgress = 0.0;
  double get batchProgress => _batchProgress;

  /// 批量下载已完成 / 总个数。
  int _batchDone = 0;
  int _batchTotal = 0;
  int get batchDone => _batchDone;
  int get batchTotal => _batchTotal;

  /// 批量下载统一取消令牌。
  DownloadCancelToken? _batchToken;

  /// 已下载模型总大小（字节），用于「已用空间」展示。
  int _totalDownloadedBytes = 0;
  int get totalDownloadedBytes => _totalDownloadedBytes;

  /// 已下载总大小可读文本（MB / GB）。
  String get totalDownloadedText {
    final int b = _totalDownloadedBytes;
    if (b >= 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// 初始化：读取内存 + 本地已生效模型 + 拷贝内置模型 + 尝试拉取清单。
  Future<void> _init() async {
    _ramGb = await DeviceUtils.getRamGb();
    await _syncActiveFromVersions();
    await _copyBuiltinModels();
    await loadManifest();
    _wireWifiOnlyQueue();
  }

  /// 装配「仅 WiFi 下载」队列：注册自动开始回调并启动监听（幂等）。
  ///
  /// 队列只在**探测到 WiFi** 时触发；探测不可用时不会假装能开始。
  void _wireWifiOnlyQueue() {
    WifiOnlyQueueService.instance.onWifiAvailable = _autoStartQueuedDownload;
    unawaited(WifiOnlyQueueService.instance.checkNow());
    WifiOnlyQueueService.instance.startWatcher();
  }

  /// 队列回调：按 id 找到模型并自动开始下载（用户此前已明确同意）。
  Future<void> _autoStartQueuedDownload(String modelId) async {
    // 清单可能尚未就绪：确保拿到最新清单再找。
    if (_models.isEmpty) await loadManifest();
    for (final ModelInfo m in _models) {
      if (m.id == modelId) {
        await startDownload(m);
        return;
      }
    }
  }

  /// 是否存在「仅 WiFi 下载」待办（UI 提示用）。
  Future<bool> get hasQueuedWifiDownload =>
      WifiOnlyQueueService.instance.hasPending;

  /// 最近一次队列自动开始的提示（空串表示无）。
  String get wifiQueueNotice =>
      WifiOnlyQueueService.instance.lastAutoStartNotice;

  /// 首次启动将随 App 内置的模型资源（assets/models/*.tflite/.onnx）拷贝到沙盒
  /// models/ 目录，使其可被统一后端直接加载，标记「已内置」。
  ///
  /// 资源未打包（待正式版附带）时静默跳过，不阻断启动；UI 显示占位提示。
  Future<void> _copyBuiltinModels() async {
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      await dir.create(recursive: true);
      for (final ModelInfo m
          in kDefaultModelManifest.where((ModelInfo x) => x.builtin)) {
        if (m.fileName.isEmpty) continue;
        try {
          final ByteData data =
              await rootBundle.load('assets/models/${m.fileName}');
          final File out = File('${dir.path}/${m.fileName}');
          if (!await out.exists()) {
            await out.writeAsBytes(data.buffer.asUint8List());
          }
        } catch (_) {
          // 内置资源未打包：跳过，UI 显示占位提示。
        }
      }
    } catch (_) {
      // 沙盒不可写等极端情况：忽略，不影响主流程。
    }
  }

  /// 从 model_versions 记录同步当前生效模型文件名（启动期无需清单）。
  Future<void> _syncActiveFromVersions() async {
    try {
      final v = await DatabaseHelper.instance.getModelVersion(ModelType.llm.name);
      _activeFileName = v?.fileName;
    } catch (_) {}
    notifyListeners();
  }

  /// 拉取并过滤清单（多源降级；失败不抛异常，仅置错误提示）。
  Future<void> loadManifest({bool force = false}) async {
    _loadingManifest = true;
    _manifestError = null;
    notifyListeners();
    try {
      final List<ModelInfo> all =
          await ModelManifestService.instance.fetchManifest(force: force);
      _models = ModelManifestService.instance.filterByDevice(all, _ramGb);
      await _refreshDownloaded();
    } catch (e) {
      _manifestError = '无法获取模型列表：$e';
    } finally {
      _loadingManifest = false;
      notifyListeners();
    }
  }

  /// 扫描沙盒，刷新已下载文件名集合与总大小。
  ///
  /// 除顶层文件外，对清单中的归档模型（asr/tts）检查 `models/<type>/` 子目录是否
  /// 含关键文件（asr 的 encoder.onnx+tokens.txt；tts 的 tokens.txt/model.onnx/
  /// vits.onnx），命中则记入 [_archiveDownloaded]。
  Future<void> _refreshDownloaded() async {
    _downloaded.clear();
    _archiveDownloaded.clear();
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      if (await dir.exists()) {
        for (final File f in (await dir.list().toList()).whereType<File>()) {
          _downloaded.add(p.basename(f.path));
        }
        for (final ModelInfo m in _models) {
          if (m.archiveType == 'none') continue;
          final String sub = p.join(dir.path, m.type.name);
          if (await _archiveDirReady(sub, m.type)) {
            _archiveDownloaded.add(m.id);
          }
        }
      }
    } catch (_) {}
    await _refreshTotalBytes();
    notifyListeners();
  }

  /// 归档模型子目录是否含关键文件（用于「已下载」判定）。
  Future<bool> _archiveDirReady(String dir, ModelType type) async {
    switch (type) {
      case ModelType.asr:
        return await File(p.join(dir, 'encoder.onnx')).exists() &&
            await File(p.join(dir, 'tokens.txt')).exists();
      case ModelType.tts:
        return await File(p.join(dir, 'tokens.txt')).exists() ||
            await File(p.join(dir, 'model.onnx')).exists() ||
            await File(p.join(dir, 'vits.onnx')).exists();
      case ModelType.kws:
        // KWS 模型 onnx 带 epoch 前缀 + 可能嵌套顶层目录，递归找关键文件。
        try {
          final Directory d = Directory(dir);
          if (!await d.exists()) return false;
          await for (final FileSystemEntity e in d.list(recursive: true)) {
            if (e is File) {
              final String b = p.basename(e.path).toLowerCase();
              if (b == 'tokens.txt' ||
                  p.extension(e.path).toLowerCase() == '.onnx') {
                return true;
              }
            }
          }
        } catch (_) {}
        return false;
      default:
        return false;
    }
  }

  /// 将归档语音模型（asr/tts）加载到对应神经引擎。返回是否成功。
  bool _loadVoiceModel(ModelType type, String dir) {
    switch (type) {
      case ModelType.asr:
        return SherpaAsrService.instance.loadModel(dir);
      case ModelType.tts:
        return SherpaTtsService.instance.loadModel(dir);
      case ModelType.kws:
        return SherpaKwsService.instance.loadModel(dir);
      default:
        return false;
    }
  }

  /// 卸载归档语音模型（删除 / 切换时调用）。
  void _unloadVoiceModel(ModelType type) {
    switch (type) {
      case ModelType.asr:
        SherpaAsrService.instance.unload();
      case ModelType.tts:
        SherpaTtsService.instance.unload();
      case ModelType.kws:
        SherpaKwsService.instance.unload();
      default:
        break;
    }
  }

  /// 刷新已下载模型总字节数。
  Future<void> _refreshTotalBytes() async {
    _totalDownloadedBytes =
        await ModelDownloadService.instance.totalDownloadedBytes();
  }

  /// 开始下载（断点续传 + 进度）；完成后自动加载并生效。
  ///
  /// - 单文件模型：下载到 `models/<fileName>`，有推理后端则加载并生效；
  /// - 归档模型（asr/tts）：下载并解压到 `models/<type>/`，加载到对应神经引擎
  ///   （SherpaAsr / SherpaTts），始终走端侧，零网络。
  Future<void> startDownload(ModelInfo info) async {
    if (!canDownload(info)) return;
    if (statusOf(info.id) == ModelDownloadStatus.downloading) return;
    debugPrint('[DL] start id=${info.id} size=${info.sizeMb}MB');
    _status[info.id] = ModelDownloadStatus.downloading;
    _progress[info.id] = 0.0;
    _progressDetail.remove(info.id);
    _errors[info.id] = null;
    notifyListeners();

    final token = DownloadCancelToken();
    _tokens[info.id] = token;

    final ModelDownloadOutcome outcome = await _downloadResolved(
      info,
      token,
      (ModelDownloadProgress p) {
        _progress[info.id] = p.fraction;
        // 明细供 UI 展示「已下载/总量 · 速度 · 剩余时间」。
        _progressDetail[info.id] = p;
        notifyListeners();
      },
    );

    final bool paused = token.keepPartial;
    _tokens.remove(info.id);
    if (!outcome.success) {
      // 暂停：状态可继续（保留分片）；其余：失败（可重试）。
      _status[info.id] = paused
          ? ModelDownloadStatus.paused
          : ModelDownloadStatus.failed;
      _errors[info.id] = outcome.error;
      debugPrint("[DL] ${paused ? 'paused' : 'failed'} "
          'id=${info.id} error=${outcome.error}');
      if (!paused) _progressDetail.remove(info.id);
      notifyListeners();
      return;
    }

    // 归档模型（asr/tts）已解压到目录：加载到对应神经引擎。
    if (info.archiveType != 'none') {
      final bool loadOk = _loadVoiceModel(info.type, outcome.path!);
      if (!loadOk) {
        _status[info.id] = ModelDownloadStatus.failed;
        _errors[info.id] = '模型加载失败，已回退系统原生能力';
        notifyListeners();
        return;
      }
    } else {
      // 单文件模型：有推理后端则加载并生效，否则仅记版本。
      final ModelManager mm = ModelManager.instance;
      if (mm.hasBackend(info.type)) {
        final bool ok = await mm.loadModel(info.type, outcome.path!);
        if (!ok) {
          _status[info.id] = ModelDownloadStatus.failed;
          _errors[info.id] = '模型加载失败，已回退规则引擎';
          notifyListeners();
          return;
        }
      }
    }

    await _recordVersion(info, outcome.path!);
    _status[info.id] = ModelDownloadStatus.completed;
    if (info.archiveType != 'none') {
      _archiveDownloaded.add(info.id);
    } else {
      _downloaded.add(info.fileName);
    }
    if (info.type == ModelType.llm) _activeFileName = info.fileName;
    debugPrint('[DL] done id=${info.id} path=${outcome.path}');
    await _refreshTotalBytes();
    notifyListeners();
  }

  /// 下载并（对归档模型）解压，返回最终本地路径（文件或目录）。
  ///
  /// - 归档模型：下载到临时归档 → 解压到 `models/<type>/`（asr 仅抽核心 onnx，
  ///   tts 保留完整结构）→ 定位真实模型目录（兼容嵌套顶层文件夹）；
  /// - 单文件模型：下载到 `models/<fileName>`。
  Future<ModelDownloadOutcome> _downloadResolved(
    ModelInfo info,
    DownloadCancelToken? token,
    void Function(ModelDownloadProgress) onProgress,
  ) async {
    final Directory modelsDir = await ModelPaths.modelsDirectory();
    if (info.archiveType != 'none') {
      final String destDir = p.join(modelsDir.path, info.type.name);
      final bool ok = await ModelDownloadService.instance.downloadAndExtractArchive(
        info: info,
        destDir: destDir,
        onProgress: onProgress,
        asrMode: info.type == ModelType.asr,
        cancel: token,
      );
      if (!ok) {
        return ModelDownloadOutcome.failure('归档解压失败（文件可能损坏或模型不匹配）');
      }
      final String finalDir =
          await ModelDownloadService.resolveModelDir(destDir);
      return ModelDownloadOutcome(success: true, path: finalDir);
    }
    final String destPath = p.join(modelsDir.path, info.fileName);
    return ModelDownloadService.instance.downloadModel(
      info: info,
      destPath: destPath,
      cancel: token,
      onProgress: onProgress,
    );
  }

  /// 取消下载（**清理临时分片**，不保留断点）。
  Future<void> cancelDownload(String id) async {
    _tokens[id]?.cancel();
    _tokens.remove(id);
    _progressDetail.remove(id);
    _progress[id] = 0.0;
    _status[id] = ModelDownloadStatus.notDownloaded;
    _errors[id] = null;
    notifyListeners();
    await _discardPartialFor(id);
  }

  /// 暂停下载（**保留已下载分片**，随后可 [resumeDownload] 续传）。
  void pauseDownload(String id) {
    debugPrint('[DL] pause id=$id');
    _tokens[id]?.pause();
    if (_status[id] == ModelDownloadStatus.downloading) {
      _status[id] = ModelDownloadStatus.paused;
      _errors[id] = '下载已暂停（可继续）';
      notifyListeners();
    }
  }

  /// 继续下载（复用 `.part` 分片做断点续传）。
  Future<void> resumeDownload(ModelInfo info) async {
    if (_status[info.id] == ModelDownloadStatus.downloading) return;
    debugPrint('[DL] resume id=${info.id}');
    _errors[info.id] = null;
    await startDownload(info);
  }

  /// 删除某模型未完成的分片（按文件或归档临时路径）。
  Future<void> _discardPartialFor(String id) async {
    for (final ModelInfo m in _models) {
      if (m.id != id) continue;
      try {
        final Directory dir = await ModelPaths.modelsDirectory();
        if (m.archiveType != 'none') {
          final String ext = m.archiveType == 'zip' ? 'zip' : 'tar.bz2';
          await ModelDownloadService.instance.discardPartial(
            '${p.join(dir.path, m.type.name)}.tmp.$ext',
          );
        } else {
          await ModelDownloadService.instance
              .discardPartial(p.join(dir.path, m.fileName));
        }
      } catch (_) {}
      return;
    }
  }

  /// 切换到某已下载模型（释放旧模型 → 加载新模型 → 生效）。
  Future<void> useModel(ModelInfo info) async {
    if (!isDownloaded(info)) return;
    final Directory dir = await ModelPaths.modelsDirectory();
    final String fullPath = info.archiveType != 'none'
        ? await ModelDownloadService.resolveModelDir(
            p.join(dir.path, info.type.name))
        : p.join(dir.path, info.fileName);
    if (info.archiveType != 'none') {
      _loadVoiceModel(info.type, fullPath);
    } else {
      await ModelManager.instance.loadModel(info.type, fullPath);
    }
    await _recordVersion(info, fullPath);
    if (info.type == ModelType.llm) _activeFileName = info.fileName;
    notifyListeners();
  }

  /// 删除模型文件：若当前在用则卸载并回退规则引擎。
  Future<void> deleteModel(ModelInfo info) async {
    if (!canDownload(info)) return;
    final bool wasActive = _activeFileName == info.fileName;
    if (info.archiveType != 'none') {
      // 归档模型：删除整个 `models/<type>/` 目录。
      await ModelDownloadService.instance.deleteDownloadedDir(info.type.name);
      _archiveDownloaded.remove(info.id);
      _status[info.id] = ModelDownloadStatus.notDownloaded;
      _progress[info.id] = 0.0;
      if (wasActive) {
        _activeFileName = null;
        _unloadVoiceModel(info.type);
      }
    } else {
      await ModelDownloadService.instance.deleteDownloaded(info.fileName);
      _status[info.id] = ModelDownloadStatus.notDownloaded;
      _progress[info.id] = 0.0;
      _downloaded.remove(info.fileName);
      if (wasActive) {
        _activeFileName = null;
        await ModelManager.instance.unloadModel(info.type);
      }
    }
    await _refreshTotalBytes();
    notifyListeners();
  }

  /// 一键下载推荐集（按设备自动选择，顺序下载并汇总进度）。
  ///
  /// 仅下载 [recommendedModels] 中尚未下载的模型；已下载跳過。
  Future<void> startBatchDownload([List<ModelInfo>? explicit]) async {
    if (_batchActive) return;
    final List<ModelInfo> targets = (explicit ?? recommendedModels)
        .where((ModelInfo m) => canDownload(m) && !isDownloaded(m))
        .toList();
    if (targets.isEmpty) return;

    _batchActive = true;
    _batchProgress = 0.0;
    _batchDone = 0;
    _batchTotal = targets.length;
    _batchToken = DownloadCancelToken();
    notifyListeners();

    final Directory dir = await ModelPaths.modelsDirectory();
    final BatchDownloadOutcome outcome =
        await ModelDownloadService.instance.downloadBatch(
      infos: targets,
      destPathFor: (ModelInfo m) => '${dir.path}/${m.fileName}',
      destDirFor: (ModelInfo m) => p.join(dir.path, m.type.name),
      cancel: _batchToken,
      onAggregate: (BatchDownloadProgress p) {
        _batchProgress = p.overallFraction;
        _batchDone = p.completedCount;
        _batchTotal = p.totalCount;
        notifyListeners();
      },
      onEachProgress: (ModelInfo m, double frac) {
        // 单模型进度映射到其状态（便于卡片展示），整体进度由 onAggregate 驱动。
        if (statusOf(m.id) != ModelDownloadStatus.completed) {
          _status[m.id] = ModelDownloadStatus.downloading;
          _progress[m.id] = frac;
        }
      },
    );

    // 收尾：成功的标记 completed 并记录版本；失败的标记 failed。
    for (int i = 0; i < targets.length; i++) {
      final ModelInfo info = targets[i];
      final ModelDownloadOutcome r = outcome.results[i];
      if (r.success && r.path != null) {
        if (info.archiveType != 'none') {
          _loadVoiceModel(info.type, r.path!);
          _archiveDownloaded.add(info.id);
        } else {
          final ModelManager mm = ModelManager.instance;
          if (mm.hasBackend(info.type)) {
            await mm.loadModel(info.type, r.path!);
          }
          _downloaded.add(info.fileName);
        }
        await _recordVersion(info, r.path!);
        _status[info.id] = ModelDownloadStatus.completed;
        if (info.type == ModelType.llm) _activeFileName = info.fileName;
      } else {
        _status[info.id] = ModelDownloadStatus.failed;
        _errors[info.id] = r.error;
      }
    }

    _batchActive = false;
    _batchProgress = 1.0;
    await _refreshTotalBytes();
    notifyListeners();
  }

  /// 取消批量下载。
  void cancelBatch() {
    _batchToken?.cancel();
    if (_batchActive) {
      _batchActive = false;
      _batchProgress = 0.0;
      notifyListeners();
    }
  }

  /// 记录/激活版本（source = download）；按 [info.type] 分类记录。
  Future<void> _recordVersion(ModelInfo info, String path) async {
    try {
      final String now = DateTime.now().toIso8601String();
      await DatabaseHelper.instance.upsertModelVersion(
        ModelVersion(
          modelType: info.type.name,
          versionLabel: info.id,
          displayName: info.name,
          fileName: info.fileName,
          filePath: path,
          md5: info.md5,
          source: 'download',
          paramsJson: '{}',
          updatedAt: now,
        ),
      );
      await DatabaseHelper.instance.activateModelVersion(
        info.type.name,
        path,
      );
    } catch (_) {}
  }
}

/// 暴露 [ModelProvider] 供 UI 监听（驱动进度与状态刷新）。
final ChangeNotifierProvider<ModelProvider> modelProvider =
    ChangeNotifierProvider<ModelProvider>((Ref ref) => ModelProvider());
