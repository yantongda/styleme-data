import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

import '../core/database_helper.dart';
import '../core/model_manager.dart';
  // 同时支持原有 ModelType 关联（legacy 路径）。
import '../core/model_paths.dart';
import '../core/model_path_store.dart';
import '../models/model_version.dart';
import 'download_speed_estimator.dart';
import 'model_manifest_service.dart';

/// 进度回调：已接收 / 总字节（-1 表示未知）。
typedef ProgressCallback = void Function(ModelDownloadProgress progress);

/// legacy 传输层类型（签名固定为 Uri + 目标路径 → 成功与否）。
typedef ModelDownloadTransport = Future<bool> Function(Uri url, String destPath);

/// 下载结果（legacy 自动更新路径）。
class ModelDownloadResult {
  final bool success;
  final String? path; // 新模型文件完整路径（成功时）
  final String? versionLabel; // 如 v1 / v2（成功时）
  final bool rolledBack; // 新模型加载失败是否已自动回滚
  final String? error;

  const ModelDownloadResult({
    required this.success,
    this.path,
    this.versionLabel,
    this.rolledBack = false,
    this.error,
  });

  /// 失败且未回滚（网络 / 校验失败）。
  bool get failed => !success && !rolledBack;
}

/// 模型下载进度（用于 UI 进度条 与 下载速度 / 剩余时间展示）。
class ModelDownloadProgress {
  /// 已接收字节数。
  final int received;

  /// 总字节数（-1 表示未知，如 chunked 传输）。
  final int total;

  /// 当前下载速度（字节 / 秒）；采样不足时为 0。
  final double speedBps;

  /// 预计剩余秒数；速度或总量未知时为 0。
  final int etaSeconds;

  const ModelDownloadProgress({
    required this.received,
    required this.total,
    this.speedBps = 0,
    this.etaSeconds = 0,
  });

  /// 完成比例 0~1；total<=0 时返回 0。
  double get fraction => total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;

  /// 是否已知总大小。
  bool get known => total > 0;

  /// 速度文案（未知返回空串）。
  String get speedText => formatSpeed(speedBps);

  /// 剩余时间文案（未知返回空串）。
  String get etaText => formatEta(etaSeconds);

  /// 「已下载 / 总量」文案。
  String get progressText => total > 0
      ? '${formatBytes(received)} / ${formatBytes(total)}'
      : formatBytes(received);
}

/// 下载取消令牌：调用 [cancel] 即可中断进行中的下载（中断后清理临时文件）。
class DownloadCancelToken {
  bool _cancelled = false;
  bool _keepPartial = false;

  /// 是否已请求取消 / 暂停。
  bool get isCancelled => _cancelled;

  /// 中断后是否保留已下载分片（暂停=true → 可断点续传；取消=false → 清理）。
  bool get keepPartial => _keepPartial;

  /// 请求取消（UI 「取消」按钮触发）：中断并清理临时分片。
  void cancel() => _cancelled = true;

  /// 请求暂停（UI 「暂停」按钮触发）：中断但**保留分片**，便于接着下。
  void pause() {
    _keepPartial = true;
    _cancelled = true;
  }
}

/// 取消异常：下载被用户取消。
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => '下载已取消';
}

/// 模型下载结果（manifest 下发路径）。
class ModelDownloadOutcome {
  final bool success;
  final String? path;
  final String? error;

  const ModelDownloadOutcome({required this.success, this.path, this.error});

  factory ModelDownloadOutcome.failure(String e) =>
      ModelDownloadOutcome(success: false, error: e);
}

/// 批量下载整体进度（UI 顶部总进度条）。
class BatchDownloadProgress {
  /// 已完成模型个数。
  final int completedCount;

  /// 总模型个数。
  final int totalCount;

  /// 整体完成比例 0~1（按各模型 sizeMb 加权）。
  final double overallFraction;

  const BatchDownloadProgress({
    required this.completedCount,
    required this.totalCount,
    required this.overallFraction,
  });

  /// 是否全部完成。
  bool get done => totalCount > 0 && completedCount >= totalCount;

  /// 是否进行中。
  bool get inProgress => completedCount < totalCount;
}

/// 批量下载汇总结果。
class BatchDownloadOutcome {
  /// 各模型下载结果（与入参顺序一致）。
  final List<ModelDownloadOutcome> results;

  /// 成功个数。
  final int successCount;

  /// 失败个数。
  final int failedCount;

  const BatchDownloadOutcome({
    required this.results,
    required this.successCount,
    required this.failedCount,
  });

  /// 是否全部成功。
  bool get allSuccess => failedCount == 0 && results.isNotEmpty;
}

/// 模型下载与更新服务。
///
/// 两套能力并存：
/// 1. **manifest 下发路径**（本特性新增）：[downloadModel] 走 HttpClient 流式下载，
///    支持**断点续传**（Range）/ **进度回调** / **多镜像降级** / **MD5 校验**，
///    仅 GET、不携带用户信息；
/// 2. **legacy 自动更新路径**：[downloadAndActivate] 保留既有传输层抽象
///    （[transport]，供测试注入），用于「替换自训练模型」场景。
///
/// 隐私红线：仅下载模型文件到沙盒 `models/`，绝不上传用户数据；端点默认占位，
/// 未配置不产生任何网络请求。
class ModelDownloadService {
  ModelDownloadService._();

  static final ModelDownloadService instance = ModelDownloadService._();

  /// legacy 传输层（测试注入假实现；生产默认走 GET）。
  static ModelDownloadTransport transport = _defaultTransport;

  /// 复位传输层为生产默认（测试 tearDown 用）。
  static void resetTransport() => transport = _defaultTransport;

  /// 下载超时（单次连接）。
  Duration timeout = const Duration(seconds: 30);

  /// 某类型是否配置了下载端点（legacy）。
  bool hasDownloadEndpoint(ModelType type) => type.config.downloadUrl.isNotEmpty;

  // ==================== manifest 流式下载（新） ====================

  /// 流式下载模型（多镜像降级 + 断点续传 + 进度 + 取消 + MD5）。
  ///
  /// - [info]：清单中的模型元数据；[destPath]：沙盒内目标完整路径；
  /// - 先尝试从已存在的部分文件（`.part`）断点续传（发送 `Range`）；
  /// - 依次尝试 [ModelInfo.downloadUrls]，任一成功即停；全部失败返回失败；
  /// - 下载完成后若配置了 [ModelInfo.md5] 则校验，不符则删除并重试下一个镜像；
  /// - [cancel] 触发后立即清理 `.part` 临时文件并抛出 [DownloadCancelledException]。
  ///
  /// 返回 [ModelDownloadOutcome]：成功含最终路径，失败含错误文案。
  Future<ModelDownloadOutcome> downloadModel({
    required ModelInfo info,
    required String destPath,
    ProgressCallback? onProgress,
    DownloadCancelToken? cancel,
  }) async {
    final String partPath = '$destPath.part';
    int start = 0;
    final File part = File(partPath);
    if (await part.exists()) start = await part.length();

    String? lastError;
    for (final String url in info.downloadUrls) {
      try {
        // 关键：所有分片先写 `.part`，完成后原子改名为目标文件。
        // 这样「读 .part 长度 → Range 续传」才真的接得上（早期版本把数据
        // 直接写进目标文件，却从 .part 读断点，续传恒为 0）。
        final bool ok = await _downloadOne(
          url: url,
          destPath: partPath,
          start: start,
          onProgress: onProgress,
          cancel: cancel,
        );
        if (ok) {
          // MD5 校验（配置了才校验，作用于完整分片）。
          if (info.md5.isNotEmpty) {
            final String actual = await _md5Of(partPath);
            if (!_equalsIgnoreCase(actual, info.md5)) {
              await _safeDelete(partPath);
              lastError = 'MD5 校验失败（文件可能损坏）';
              // 校验失败：重置断点，尝试下一个镜像重新下载。
              start = 0;
              continue;
            }
          }
          await _promote(partPath, destPath);
          return ModelDownloadOutcome(success: true, path: destPath);
        }
        // 该镜像中途失败：保留已下分片，下一个镜像接着续传。
        start = await File(partPath).exists()
            ? await File(partPath).length()
            : start;
      } on DownloadCancelledException {
        // 暂停：保留分片，用户可随时「继续」；取消：清理分片。
        if (cancel?.keepPartial == true) {
          return ModelDownloadOutcome.failure('下载已暂停（可继续）');
        }
        await _safeDelete(partPath);
        return ModelDownloadOutcome.failure('下载已取消');
      } catch (e) {
        lastError = '下载失败：$e';
      }
    }
    await _safeDelete(partPath);
    return ModelDownloadOutcome.failure(lastError ?? '所有镜像均不可用');
  }

  /// 将完整分片提升为目标文件（优先 rename，跨设备时退化为复制）。
  Future<void> _promote(String partPath, String destPath) async {
    final File part = File(partPath);
    try {
      final File dest = File(destPath);
      if (await dest.exists()) await dest.delete();
      await part.rename(destPath);
    } catch (_) {
      await File(destPath).writeAsBytes(await part.readAsBytes(), flush: true);
      await _safeDelete(partPath);
    }
  }

  /// 丢弃某目标的未完成分片（「取消」或清理空间时调用）。
  Future<void> discardPartial(String destPath) => _safeDelete('$destPath.part');

  /// 单镜像下载（支持 Range 续传 / 进度 / 取消）。
  Future<bool> _downloadOne({
    required String url,
    required String destPath,
    required int start,
    ProgressCallback? onProgress,
    DownloadCancelToken? cancel,
    int expectedTotal = -1,
  }) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(url))
          .timeout(timeout);
      if (start > 0) request.headers.set('Range', 'bytes=$start-');
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      // 断点续传取证：206 表示服务端接受了 Range（真机可 grep '\[DL\] GET'）。
      debugPrint('[DL] GET start=$start -> ${response.statusCode}');

      // 200（从头）或 206（续传）均可接受；其他状态码视为失败。
      if (response.statusCode != 200 && response.statusCode != 206) {
        return false;
      }
      final bool append = response.statusCode == 206;
      final int? contentLength = response.contentLength;
      // 200：total = 文件总大小；206：total = 已传 + 剩余。
      // Content-Length 缺失时退化为调用方声明的 expectedTotal（分片大小）。
      int total = (append ? start : 0) + (contentLength ?? 0);
      if (contentLength == null && expectedTotal > 0) total = expectedTotal;

      final FileMode mode = append ? FileMode.append : FileMode.write;
      final IOSink sink = File(destPath).openWrite(mode: mode);
      int received = start;
      // 速度/剩余时间估算：持续喂采样点（内部按 300ms 节流 + 6s 滑窗）。
      final DownloadSpeedEstimator speed = DownloadSpeedEstimator();
      final int reportedTotal = total > 0 ? total : -1;
      speed.sample(received, reportedTotal);
      try {
        await for (final List<int> chunk in response) {
          if (cancel?.isCancelled == true) {
            await sink.close();
            client.close(force: true);
            throw const DownloadCancelledException();
          }
          sink.add(chunk);
          received += chunk.length;
          speed.sample(received, reportedTotal);
          onProgress?.call(
            ModelDownloadProgress(
              received: received,
              total: reportedTotal,
              speedBps: speed.speedBps,
              etaSeconds: speed.etaSeconds,
            ),
          );
        }
      } finally {
        await sink.close();
      }
      client.close();
      final File f = File(destPath);
      return await f.exists() && await f.length() > 0;
    } catch (e) {
      client.close(force: true);
      if (e is DownloadCancelledException) rethrow;
      return false;
    }
  }

  // ==================== manifest 批量下载（一键推荐） ====================

  /// 批量下载多个模型（一键下载推荐）：顺序执行，逐模型进度 + 整体总进度。
  ///
  /// - [infos]：待下载模型（通常为 [ModelManifestService.recommendedModelsForDevice]）；
  /// - [destPathFor]：由调用方提供每个模型落盘完整路径（沙盒 models/）；
  /// - [onEachProgress]：单模型进度回调（基于该模型 sizeMb 占比）；
  /// - [onAggregate]：整体总进度（0~1，按各模型 sizeMb 加权；sizeMb 全 0 时按个数均分）；
  /// - [cancel]：统一取消令牌（任一时点取消即中断剩余模型）。
  ///
  /// 单个模型失败不中断其余模型；返回 [BatchDownloadOutcome] 汇总各模型结果。
  Future<BatchDownloadOutcome> downloadBatch({
    required List<ModelInfo> infos,
    required String Function(ModelInfo info) destPathFor,
    String Function(ModelInfo info)? destDirFor,
    void Function(ModelInfo info, double fraction)? onEachProgress,
    void Function(BatchDownloadProgress progress)? onAggregate,
    DownloadCancelToken? cancel,
  }) async {
    final int total = infos.length;
    final int totalWeight =
        infos.fold<int>(0, (int s, ModelInfo m) => s + m.sizeMb.clamp(0, 1 << 30));
    int completedWeight = 0;
    int completedCount = 0;
    final List<ModelDownloadOutcome> results = <ModelDownloadOutcome>[];

    void reportAggregate() {
      final double overall = totalWeight > 0
          ? (completedWeight / totalWeight).clamp(0.0, 1.0)
          : (total > 0 ? completedCount / total : 0.0);
      onAggregate?.call(BatchDownloadProgress(
        completedCount: completedCount,
        totalCount: total,
        overallFraction: overall,
      ));
    }

    reportAggregate();
    for (final ModelInfo info in infos) {
      if (cancel?.isCancelled == true) {
        results.add(ModelDownloadOutcome.failure('下载已取消'));
        continue;
      }
      final ModelDownloadOutcome r;
      if (destDirFor != null && info.archiveType != 'none') {
        // 归档模型：下载并解压到 destDirFor(info)，返回真实模型目录。
        final String destDir = destDirFor(info);
        final bool ok = await downloadAndExtractArchive(
          info: info,
          destDir: destDir,
          asrMode: info.type == ModelType.asr,
          cancel: cancel,
          onProgress: (ModelDownloadProgress p) {
            onEachProgress?.call(info, p.fraction);
          },
        );
        r = ok
            ? ModelDownloadOutcome(
                success: true, path: await resolveModelDir(destDir))
            : ModelDownloadOutcome.failure('归档下载/解压失败');
      } else {
        r = await downloadModel(
          info: info,
          destPath: destPathFor(info),
          cancel: cancel,
          onProgress: (ModelDownloadProgress p) {
            // 单模型进度按比例映射到该模型权重区间，便于整体进度平滑。
            onEachProgress?.call(info, p.fraction);
          },
        );
      }
      results.add(r);
      if (r.success) {
        completedCount++;
        completedWeight += info.sizeMb;
      }
      reportAggregate();
    }
    return BatchDownloadOutcome(
      results: results,
      successCount: results.where((ModelDownloadOutcome r) => r.success).length,
      failedCount: results.where((ModelDownloadOutcome r) => !r.success).length,
    );
  }

  // ==================== 分片下载（单文件上限 / 无 Range CDN） ====================

  /// 分片下载：按序下载 [ModelInfo.downloadParts] 到 `<destPath>.part<i>`，
  /// 全部完成后按序拼接为 `<destPath>.part`，校验 MD5 后提升为目标文件。
  ///
  /// 设计依据（Gitee 发行版附件实测）：
  /// - 单文件上限 100MB → 大模型必须拆片；
  /// - 附件 CDN **不支持 Range**（带 Range 仍返回 200 全量）→ 片内续传不保证
  ///   生效，于是把重试粒度降到单片（≤30MB），失败只重下当前片；
  /// - 已完整的分片（按 [ModelInfo.partSizes] 判定）恢复时直接跳过，不再请求；
  /// - 暂停保留已完成分片与当前片的部分数据；取消则全部清理。
  Future<ModelDownloadOutcome> downloadParts({
    required ModelInfo info,
    required String destPath,
    ProgressCallback? onProgress,
    DownloadCancelToken? cancel,
  }) async {
    final List<String> urls = info.downloadParts;
    if (urls.isEmpty) {
      return downloadModel(
        info: info,
        destPath: destPath,
        onProgress: onProgress,
        cancel: cancel,
      );
    }
    final String partPath = '$destPath.part';
    final List<int?> sizes = info.partSizes;
    final bool sizesKnown = sizes.length == urls.length &&
        sizes.every((int? s) => s != null && s > 0);
    int total = 0;
    if (sizesKnown) {
      for (final int? s in sizes) {
        total += s!;
      }
    } else if (info.sizeBytes > 0) {
      total = info.sizeBytes;
    }

    final List<String> partFiles = <String>[];
    int completed = 0;
    for (int i = 0; i < urls.length; i++) {
      final String pf = '$partPath.$i';
      partFiles.add(pf);
      final int? want = i < sizes.length ? sizes[i] : null;
      int have = await _lengthOf(pf);
      if (want != null && have > want) {
        // 残留的超长分片（上次中断时被追加过）：重下该片。
        await _safeDelete(pf);
        have = 0;
      }
      if (want != null && have == want) {
        completed += want;
        debugPrint('[DL] part ${i + 1}/${urls.length} already complete, skip');
        continue;
      }
      debugPrint('[DL] part ${i + 1}/${urls.length} GET start=$have');
      // 注意：_downloadOne 在用户中断时是**抛 DownloadCancelledException**
      // （与 downloadModel 一致），这里必须捕获并翻译成「暂停 / 取消」结论，
      // 否则异常会逃逸到调用方。
      final bool ok;
      try {
        ok = await _downloadOne(
          url: urls[i],
          destPath: pf,
          start: have,
          expectedTotal: want ?? -1,
          cancel: cancel,
          onProgress: (ModelDownloadProgress p) {
            onProgress?.call(ModelDownloadProgress(
              received: completed + p.received,
              total: total > 0 ? total : -1,
              speedBps: p.speedBps,
              etaSeconds: p.etaSeconds,
            ));
          },
        );
      } on DownloadCancelledException {
        if (cancel?.keepPartial == true) {
          return ModelDownloadOutcome.failure('下载已暂停（可继续）');
        }
        for (final String f in partFiles) {
          await _safeDelete(f);
        }
        await _safeDelete(partPath);
        return ModelDownloadOutcome.failure('下载已取消');
      }
      if (cancel?.isCancelled == true) {
        if (cancel?.keepPartial == true) {
          return ModelDownloadOutcome.failure('下载已暂停（可继续）');
        }
        for (final String f in partFiles) {
          await _safeDelete(f);
        }
        await _safeDelete(partPath);
        return ModelDownloadOutcome.failure('下载已取消');
      }
      if (!ok) {
        if (cancel?.keepPartial != true) {
          for (final String f in partFiles) {
            await _safeDelete(f);
          }
        }
        return ModelDownloadOutcome.failure(
          '第 ${i + 1}/${urls.length} 个分片下载失败'
          '（已完成分片已保留，可直接重试）',
        );
      }
      have = await _lengthOf(pf);
      completed += have;
    }

    // 拼接为完整归档文件（流式，避免整体读入内存）。
    try {
      final IOSink sink = File(partPath).openWrite();
      for (final String f in partFiles) {
        final File src = File(f);
        if (!await src.exists()) continue;
        await for (final List<int> chunk in src.openRead()) {
          sink.add(chunk);
        }
      }
      await sink.close();
    } catch (e) {
      return ModelDownloadOutcome.failure('分片拼接失败：$e');
    }

    if (info.md5.isNotEmpty) {
      final String actual = await _md5Of(partPath);
      if (!_equalsIgnoreCase(actual, info.md5)) {
        await _safeDelete(partPath);
        return ModelDownloadOutcome.failure('MD5 校验失败（分片可能不完整，可重试）');
      }
    }
    await _promote(partPath, destPath);
    for (final String f in partFiles) {
      await _safeDelete(f);
    }
    debugPrint('[DL] parts merged -> $destPath (${completed} bytes)');
    return ModelDownloadOutcome(success: true, path: destPath);
  }

  /// 文件长度（不存在或读取失败返回 0）。
  Future<int> _lengthOf(String path) async {
    try {
      final File f = File(path);
      return await f.exists() ? await f.length() : 0;
    } catch (_) {
      return 0;
    }
  }

  // ==================== 归档模型下载 + 解压（ASR 多文件模型） ====================

  /// 下载并解压归档模型到 [destDir] 目录。
  ///
  /// 支持两类归档（见 [ModelInfo.archiveType]）：
  /// - `tar.bz2`：bzip2 解压 → tar 提取；
  /// - `zip`：zip 解压。
  ///
  /// [asrMode] 控制文件落地方式：
  /// - `true`（ASR）：仅抽取 encoder/decoder/joiner.onnx + tokens.txt，
  ///   并按标准名重命名（[normalizeAsrFileName]），忽略其余文件；
  /// - `false`（TTS 等）：保留归档内完整目录结构（如 `espeak-ng-data/` 子目录），
  ///   逐文件写出，便于 VITS / MeloTTS 多文件模型直接使用。
  ///
  /// 返回是否成功（解压后 [destDir] 含关键文件：ASR 的 encoder.onnx /
  /// TTS 的 tokens.txt 或 model.onnx）。
  Future<bool> downloadAndExtractArchive({
    required ModelInfo info,
    required String destDir,
    ProgressCallback? onProgress,
    bool asrMode = false,
    DownloadCancelToken? cancel,
  }) async {
    final String ext = info.archiveType == 'zip' ? 'zip' : 'tar.bz2';
    final String tempPath = '$destDir.tmp.$ext';
    // 有分片清单则走分片下载（镜像单文件上限 100MB + CDN 不支持 Range）；
    // 否则沿用单文件多镜像下载。
    final ModelDownloadOutcome outcome = info.hasParts
        ? await downloadParts(
            info: info,
            destPath: tempPath,
            onProgress: onProgress,
            cancel: cancel,
          )
        : await downloadModel(
            info: info,
            destPath: tempPath,
            onProgress: onProgress,
            cancel: cancel,
          );
    if (!outcome.success) return false;

    try {
      // ⚠️ 流式解压 + isolate：tar.bz2 模型（如 TTS vits-zh-ll 113MB）若用
      // `readAsBytes` + `decodeBytes` 整体解压，内存峰值可到数百 MB → OOM
      // 闪退（2026-09-28 真机「语音合成下载到 99% 闪退」根因）；且 bzip2
      // 解压是 CPU 密集操作，放主线程会卡 UI / ANR 被杀。故移到 isolate 内
      // 流式逐文件写盘。
      final ({int extracted, bool rootOk}) r =
          await Isolate.run(() => _extractArchiveSync(
                tempPath: tempPath,
                destDir: destDir,
                ext: ext,
                asrMode: asrMode,
              ));

      // 关键文件校验：ASR 需 encoder.onnx（≥4 文件）；TTS 需 tokens.txt 或
      // model.onnx。归档常带嵌套顶层目录（如 k2-fsa tar.bz2），根目录没有
      // 关键文件时再尝试 resolveModelDir 定位嵌套模型目录，避免误报失败。
      final bool keyOk = asrMode
          ? r.extracted >= 4
          : r.rootOk || (await resolveModelDir(destDir)) != destDir;
      return keyOk;
    } catch (e) {
      debugPrint('[MODEL] 归档解压失败：$e');
      return false;
    } finally {
      await _safeDelete(tempPath);
    }
  }

  /// 将 tar 内的 sherpa-onnx 文件名规范化为标准名：
  /// `encoder-epoch-99-avg-1.onnx` → `encoder.onnx` 等；非 ASR 文件返回 null。
  /// 跳过 `.int8.onnx` 量化版本（用 float32 版本，兼容性最好）。
  static String? normalizeAsrFileName(String name) {
    final String base = p.basename(name);
    if (base == 'tokens.txt') return 'tokens.txt';
    if (base.endsWith('.onnx') && !base.contains('.int8.onnx')) {
      final String lower = base.toLowerCase();
      if (lower.contains('encoder')) return 'encoder.onnx';
      if (lower.contains('decoder')) return 'decoder.onnx';
      if (lower.contains('joiner')) return 'joiner.onnx';
    }
    return null;
  }

  /// 归档解压后定位真正的模型目录。
  ///
  /// 某些 TTS 归档解压出来带顶层文件夹（如 `sherpa-onnx-vits-zh-ll/vits.onnx`），
  /// 而配置探测只在 [rootDir] 直接子级找 `tokens.txt` / `*.onnx`。本方法：
  /// - 若 [rootDir] 直接含关键文件则原样返回；
  /// - 否则向下找到首个含关键文件的子目录返回（避免嵌套导致加载失败）。
  ///
  /// 纯函数（仅做文件系统探测），便于单测；无原生依赖。
  static Future<String> resolveModelDir(String rootDir) async {
    if (await _dirHasTtsKey(rootDir)) return rootDir;
    try {
      final Directory dir = Directory(rootDir);
      if (await dir.exists()) {
        await for (final FileSystemEntity e in dir.list(recursive: true)) {
          if (e is File) {
            final String base = p.basename(e.path).toLowerCase();
            if (base == 'tokens.txt' || p.extension(e.path).toLowerCase() == '.onnx') {
              final String parent = p.dirname(e.path);
              if (await _dirHasTtsKey(parent)) return parent;
            }
          }
        }
      }
    } catch (_) {
      // 遍历异常：回退到原始目录。
    }
    return rootDir;
  }

  /// 目录是否含 TTS 关键文件（tokens.txt / model.onnx / vits.onnx）。
  static Future<bool> _dirHasTtsKey(String dir) async {
    return await File(p.join(dir, 'tokens.txt')).exists() ||
        await File(p.join(dir, 'model.onnx')).exists() ||
        await File(p.join(dir, 'vits.onnx')).exists();
  }

  /// 删除已下载的归档模型目录（如 `models/tts/`），返回是否成功。
  Future<bool> deleteDownloadedDir(String dirName) async {
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      final Directory sub = Directory(p.join(dir.path, dirName));
      if (await sub.exists()) {
        await sub.delete(recursive: true);
        return true;
      }
    } catch (_) {}
    return false;
  }

  // ==================== 已下载模型查询 ====================

  /// 沙盒内已下载的模型文件（按文件名存在性判断）。
  ///
  /// 用于「模型管理」页展示「已下载」列表：扫描 `models/` 目录匹配扩展名，
  /// 返回相对信息（仅文件名 + 大小）。
  Future<List<DownloadedModel>> listDownloaded() async {
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      if (!await dir.exists()) return const <DownloadedModel>[];
      final List<File> files = <File>[];
      final List<FileSystemEntity> top = await dir.list().toList();
      for (final FileSystemEntity e in top) {
        if (e is File) {
          if (const <String>['.gguf', '.tflite', '.onnx']
              .contains(p.extension(e.path).toLowerCase())) {
            files.add(e);
          }
        } else if (e is Directory) {
          // 归档模型目录（asr/tts 等）：递归一层收集内部模型文件。
          for (final FileSystemEntity inner in await e.list().toList()) {
            if (inner is File &&
                const <String>['.gguf', '.tflite', '.onnx']
                    .contains(p.extension(inner.path).toLowerCase())) {
              files.add(inner);
            }
          }
        }
      }
      return files
          .map((File f) => DownloadedModel(
                fileName: p.basename(f.path),
                sizeBytes: f.lengthSync(),
                path: f.path,
              ))
          .toList();
    } catch (_) {
      return const <DownloadedModel>[];
    }
  }

  /// 已下载模型总大小（字节）。
  Future<int> totalDownloadedBytes() async {
    int sum = 0;
    for (final DownloadedModel m in await listDownloaded()) {
      sum += m.sizeBytes;
    }
    return sum;
  }

  /// 删除已下载模型文件（清理）。返回是否成功。
  Future<bool> deleteDownloaded(String fileName) async {
    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      final File f = File(p.join(dir.path, fileName));
      if (await f.exists()) {
        await f.delete();
        return true;
      }
    } catch (_) {}
    return false;
  }

  // ==================== legacy 自动更新路径（保留） ====================

  /// 下载并激活新模型（下载 → 校验 → 路径切换 → 试加载 → 回滚兜底 → 记录版本）。
  ///
  /// [urlOverride] / [md5Override] 可覆盖注册表配置（测试注入假端点用）。
  Future<ModelDownloadResult> downloadAndActivate(
    ModelType type, {
    String? urlOverride,
    String? md5Override,
  }) async {
    final String url = urlOverride ?? type.config.downloadUrl;
    if (url.isEmpty) {
      return const ModelDownloadResult(success: false, error: '未配置下载端点');
    }
    final String expectedMd5 = md5Override ?? type.config.expectedMd5;

    try {
      final Directory dir = await ModelPaths.modelsDirectory();
      final int next = await _nextVersionNumber(type, dir);
      final String fileName = type.customFileName(next);
      final String finalPath = p.join(dir.path, fileName);

      final bool ok = await transport(Uri.parse(url), finalPath);
      if (!ok) {
        await _safeDelete(finalPath);
        return const ModelDownloadResult(
          success: false,
          error: '下载失败',
        );
      }

      if (expectedMd5.isNotEmpty) {
        final String actual = await _md5Of(finalPath);
        if (!_equalsIgnoreCase(actual, expectedMd5)) {
          await _safeDelete(finalPath);
          return const ModelDownloadResult(
            success: false,
            error: 'MD5 校验失败（文件可能损坏）',
          );
        }
      }

      final String? oldPath = await ModelPathStore.instance.pathOf(type);
      final bool loadOk = await ModelManager.instance.loadModel(type, finalPath);
      if (!loadOk) {
        await ModelPathStore.instance.setPath(type, oldPath ?? '');
        if (oldPath != null && oldPath.isNotEmpty) {
          await DatabaseHelper.instance.activateModelVersion(type.name, oldPath);
        }
        await _safeDelete(finalPath);
        return const ModelDownloadResult(
          success: false,
          rolledBack: true,
          error: '新模型加载失败，已回滚到原模型',
        );
      }

      final String now = DateTime.now().toIso8601String();
      await DatabaseHelper.instance.upsertModelVersion(
        ModelVersion(
          modelType: type.name,
          versionLabel: 'v$next',
          displayName: type.config.displayName,
          fileName: fileName,
          filePath: finalPath,
          md5: expectedMd5,
          source: 'download',
          paramsJson: jsonEncode(type.config.loadParams),
          updatedAt: now,
        ),
      );
      await DatabaseHelper.instance.activateModelVersion(type.name, finalPath);

      return ModelDownloadResult(
        success: true,
        path: finalPath,
        versionLabel: 'v$next',
      );
    } catch (e) {
      return ModelDownloadResult(success: false, error: e.toString());
    }
  }

  Future<int> _nextVersionNumber(ModelType type, Directory dir) async {
    final RegExp re = RegExp(
      '^${type.name}_custom_v(\\d+)\\.${type.fileExtension}\$',
      caseSensitive: false,
    );
    int max = 0;
    try {
      if (await dir.exists()) {
        final List<File> files = (await dir.list().toList())
            .whereType<File>()
            .toList();
        for (final File f in files) {
          final RegExpMatch? m = re.firstMatch(p.basename(f.path));
          if (m != null) {
            final int n = int.tryParse(m.group(1) ?? '') ?? 0;
            if (n > max) max = n;
          }
        }
      }
    } catch (_) {}
    return max + 1;
  }

  /// MD5（**流式**计算：GB 级模型整体读入内存会 OOM，必须分块喂）。
  Future<String> _md5Of(String path) async {
    final crypto.Digest digest =
        await crypto.md5.bind(File(path).openRead()).first;
    return digest.toString();
  }

  bool _equalsIgnoreCase(String a, String b) => a.toLowerCase() == b.toLowerCase();

  Future<void> _safeDelete(String path) async {
    try {
      final File f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 默认传输层：GET 下载到 [destPath]，2xx 视为成功（仅 legacy 路径使用）。
  static Future<bool> _defaultTransport(Uri url, String destPath) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final HttpClientRequest request = await client.getUrl(url);
      final HttpClientResponse response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }
      final File out = File(destPath);
      await out.create(recursive: true);
      final IOSink sink = out.openWrite();
      await response.pipe(sink);
      await sink.close();
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

// ==================== 归档流式解压（isolate 内执行） ====================

/// 归档解压结果（isolate 返回值，字段须可 sendable）。
typedef _ArchiveExtractResult = ({int extracted, bool rootOk});

/// 在 isolate 内**流式**解压归档并逐文件写盘。
///
/// 顶层函数（供 [Isolate.run] 调用），`@pragma('vm:entry-point')` 防 AOT 摇树。
/// 全程同步 IO（[InputFileStream] / [OutputFileStream] 以 64KB 缓冲流式读写），
/// 内存峰值 ≈ 缓冲大小，不随模型体积增长；避免主线程 OOM / ANR。
@pragma('vm:entry-point')
_ArchiveExtractResult _extractArchiveSync({
  required String tempPath,
  required String destDir,
  required String ext,
  required bool asrMode,
}) {
  final Directory dir = Directory(destDir);
  if (!dir.existsSync()) dir.createSync(recursive: true);

  final Archive archive;
  final InputStream input;
  String? tarTmp;
  if (ext == 'zip') {
    input = InputFileStream(tempPath);
    archive = ZipDecoder().decodeStream(input);
  } else {
    // tar.bz2：先流式 bzip2 解压到临时 .tar，再流式 tar 解码。
    tarTmp = '$tempPath.tar';
    final InputStream bzIn = InputFileStream(tempPath);
    final OutputStream tarOut = OutputFileStream(tarTmp);
    BZip2Decoder().decodeStream(bzIn, tarOut);
    bzIn.closeSync();
    tarOut.closeSync();
    input = InputFileStream(tarTmp);
    archive = TarDecoder().decodeStream(input);
  }

  int extracted = 0;
  try {
    for (final ArchiveFile file in archive) {
      final String name = file.name;
      if (asrMode) {
        final String? normalized =
            ModelDownloadService.normalizeAsrFileName(name);
        if (normalized == null) continue;
        _writeStreamSync(file, p.join(destDir, normalized));
        extracted++;
      } else {
        if (!file.isFile) {
          Directory(p.join(destDir, name)).createSync(recursive: true);
          continue;
        }
        _writeStreamSync(file, p.join(destDir, name));
        extracted++;
      }
    }
  } finally {
    input.closeSync();
    if (tarTmp != null) {
      try {
        File(tarTmp).deleteSync();
      } catch (_) {}
    }
  }

  final bool rootOk = File(p.join(destDir, 'tokens.txt')).existsSync() ||
      File(p.join(destDir, 'model.onnx')).existsSync();
  return (extracted: extracted, rootOk: rootOk);
}

/// 流式写单个归档条目到磁盘（不整体读入内存）。
void _writeStreamSync(ArchiveFile file, String outPath) {
  final OutputStream out = OutputFileStream(outPath);
  try {
    file.writeContent(out);
  } finally {
    out.closeSync();
  }
}

/// 已下载模型（轻量本地信息）。
class DownloadedModel {
  final String fileName;
  final int sizeBytes;
  final String path;

  const DownloadedModel({
    required this.fileName,
    required this.sizeBytes,
    required this.path,
  });

  /// 大小可读文本（MB/KB）。
  String get sizeText {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
  }
}
