import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../core/device_utils.dart';
import '../core/model_manager.dart';
import '../core/model_path_store.dart';
import '../providers/model_provider.dart';
import '../services/download_error_catalog.dart';
import '../services/model_download_service.dart';
import '../services/model_manifest_service.dart';
import '../services/model_scan_service.dart';
import '../utils/app_log.dart';
import '../utils/error_feedback.dart';
import '../widgets/app_button.dart';
import 'download_consent_flow.dart';

/// 模型管理页：查看 / 下载 / 使用 / 删除预置模型，支持分组、一键下载推荐、
/// 批量进度与已用空间展示。
///
/// 分组：
/// - 主模型（LLM）；
/// - 辅助模型（图像识别 / 分割 / 声纹 / 扩散）；
/// - 语音模型（离线 ASR / 自然 TTS，系统原生无需下载）。
///
/// 顶部「一键下载推荐」按设备内存自动勾选 priority ≤ 2 的模型批量下载。
class ModelManagementScreen extends ConsumerStatefulWidget {
  /// 首次引导「立即下载」时传入 true，进入后自动开始下载推荐模型。
  final bool autoDownload;

  const ModelManagementScreen({super.key, this.autoDownload = false});

  @override
  ConsumerState<ModelManagementScreen> createState() =>
      _ModelManagementScreenState();
}

class _ModelManagementScreenState extends ConsumerState<ModelManagementScreen> {
  bool _autoKicked = false;

  // ---- 本地模型扫描 / 手动加载 ----
  bool _scanning = false;
  bool _loading = false;
  List<ScannedModelFile> _scanned = const <ScannedModelFile>[];
  final TextEditingController _pathController = TextEditingController();

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // 延迟到首帧后触发自动下载，确保 manifest 已开始拉取。
    if (widget.autoDownload) {
      Future<void>.delayed(const Duration(milliseconds: 300), _maybeAutoDownload);
    }
    // 进入即自动扫描本地模型（P1-6：免去手动触发）。
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (mounted) _scanDevice();
    });
  }

  Future<void> _maybeAutoDownload() async {
    if (_autoKicked) return;
    _autoKicked = true;
    final ModelProvider mp = ref.read(modelProvider);
    // 等待清单就绪（已在 initState 前由 Provider 启动加载）。
    for (int i = 0; i < 20 && mp.models.isEmpty && mp.manifestError == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if (!mounted) return;
    if (mp.recommendedModels.isNotEmpty) {
      await mp.startBatchDownload();
    } else {
      final ModelInfo? rec =
          ModelManifestService.instance.pickRecommended(mp.models);
      if (rec != null && !mp.isDownloaded(rec) &&
          mp.statusOf(rec.id) != ModelDownloadStatus.downloading) {
        await mp.startDownload(rec);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ModelProvider mp = ref.watch(modelProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('模型管理'), actions: <Widget>[
        // 统一 48dp 触控目标 + 异步转圈（避免连点重复拉清单）。
        AppIconButton(
          icon: Icons.refresh,
          tooltip: '刷新列表',
          logName: '刷新列表',
          onPressedAsync: () => mp.loadManifest(force: true),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          _buildNoticeCard(theme, mp),
          const SizedBox(height: 16),
          // 本地模型扫描与手动加载（离线 .gguf/.tflite/.onnx 一键加载）。
          _buildLocalScanCard(theme),
          const SizedBox(height: 16),
          if (mp.batchActive) _buildBatchCard(theme, mp),
          if (mp.batchActive) const SizedBox(height: 16),
          _buildRamCard(theme, mp),
          const SizedBox(height: 16),
          _buildSpaceCard(theme, mp),
          const SizedBox(height: 16),
          _buildGroupedList(theme, mp),
        ],
      ),
    );
  }

  // ==================== 本地模型扫描与加载 ====================

  /// 扫描手机常见目录中的模型文件（委托 [ModelScanService]，零网络）。
  ///
  /// 扩展目录（Download / Download/Model / Documents / App 沙盒 / 存储根一级等）、
  /// 递归深度 3、按大小降序、含文件名 / 大小 / 修改时间，详见服务实现。
  Future<void> _scanDevice() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _scanned = const <ScannedModelFile>[];
    });
    try {
      final List<ScannedModelFile> found =
          await ModelScanService.instance.scanForModels();
      if (mounted) {
        setState(() {
          _scanning = false;
          _scanned = found;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _scanning = false);
    }
  }

  /// 校验并加载指定路径的模型文件（写入路径配置 + 尝试后端加载）。
  Future<void> _loadPath(String path, ModelType type) async {
    if (_loading) return;
    final File f = File(path);
    if (!await f.exists()) {
      _toast('文件不存在：$path');
      return;
    }
    final int size;
    try {
      size = await f.length();
    } catch (_) {
      _toast('无法读取文件（可能被其他应用占用或无权限）');
      return;
    }
    if (size < 1024 * 1024) {
      _toast('文件过小（${(size / 1024).round()} KB），可能不是有效模型');
      return;
    }
    setState(() => _loading = true);
    try {
      // 1) 写入自定义路径（后续 runInference 直接用该路径）。
      await ModelPathStore.instance.setPath(type, path);
      // 2) 尝试用统一后端加载（llama.cpp / 文件校验）。
      final bool ok = await ModelManager.instance.loadModel(type, path);
      _toast(ok
          ? '已加载：${p.basename(path)}'
          : '加载未完成：文件已登记，后端可能暂未接入该类型');
    } catch (e) {
      _toast('加载失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 手动路径入口：校验扩展名后走 [_loadPath]；校验失败直接提示（不抛异常，
  /// 交由按钮的正常「完成」路径，避免每次输入错误都触发错误 SnackBar）。
  Future<void> _loadManualPathSafe() async {
    final String t = _pathController.text.trim();
    if (t.isEmpty) {
      _toast('请输入模型文件完整路径');
      return;
    }
    final String ext = p.extension(t).toLowerCase();
    final ModelType? type = ModelScanService.typeOfExt(ext);
    if (type == null) {
      _toast('暂不支持该扩展名（支持 .gguf/.tflite/.onnx/.bin）');
      return;
    }
    await _loadPath(t, type);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _buildLocalScanCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.folder_open_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('本地模型扫描与加载',
                      style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '自动扫描手机 Download / Documents / App 模型目录中的模型文件'
              '（GGUF/TFLite/ONNX），发现后直接点按加载，无需联网下载。',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppButton(
                    label: _scanning ? '扫描中…' : '扫描手机中的模型',
                    logName: '扫描手机模型',
                    icon: Icons.search,
                    isLoading: _scanning,
                    // 异步回调：执行期间按钮自动禁用+转圈，杜绝重复触发扫描。
                    onPressedAsync: _scanDevice,
                  ),
                ),
              ],
            ),
            if (_scanned.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                '发现 ${_scanned.length} 个模型文件（点按加载）：',
                style: theme.textTheme.bodySmall,
              ),
              for (final ScannedModelFile m in _scanned)
                Card(
                  margin: const EdgeInsets.only(top: 4),
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: ListTile(
                    dense: true,
                    leading: Icon(Icons.smart_toy_outlined,
                        color: theme.colorScheme.primary),
                    title: Text(m.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12)),
                    subtitle: Text(
                      '${m.typeLabel} · ${m.sizeLabel}'
                      '${m.modifiedLabel.isNotEmpty ? ' · ${m.modifiedLabel}' : ''}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: m.loaded
                        ? const Text('已加载',
                            style: TextStyle(fontSize: 12, color: Colors.green))
                        : _loading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : AppButton.compact(
                                label: '加载',
                                logName: '加载扫描到的模型',
                                variant: AppButtonVariant.text,
                                isDisabled: _loading,
                                // `_loadPath` 内部已有 _loading 互斥，这里交给
                                // runGuarded 兜住异常并以 SnackBar 呈现（不静默失败）。
                                onPressedAsync: () => runGuarded(
                                  context,
                                  () => _loadPath(m.path, m.type),
                                  tag: 'download',
                                  failureMessage: '加载失败，请确认文件可读取',
                                  retry: () => _loadPath(m.path, m.type),
                                ),
                              ),
                  ),
                ),
            ] else if (!_scanning)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '尚未扫描到模型。常见位置：手机「下载」目录、App 模型目录。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            // 高级：手动输入路径（默认收起，避免遮挡主流程）。
            const SizedBox(height: 8),
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('高级：手动输入模型路径',
                    style: theme.textTheme.labelMedium),
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _pathController,
                          decoration: const InputDecoration(
                            hintText: '手动输入模型文件完整路径',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _loadManualPathSafe(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppButton(
                        label: '加载',
                        logName: '加载手动路径',
                        variant: AppButtonVariant.outlined,
                        isLoading: _loading,
                        onPressedAsync: () => runGuarded(
                          context,
                          _loadManualPathSafe,
                          tag: 'download',
                          failureMessage: '加载失败，请检查路径与文件格式',
                          retry: _loadManualPathSafe,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoticeCard(ThemeData theme, ModelProvider mp) {
    return Card(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.cloud_download_outlined,
                    color: theme.colorScheme.onPrimaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '模型在本地运行，全部下载到手机沙盒；建议 WiFi 下下载，'
                    '不会自动上传任何数据。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (mp.usingBuiltIn)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '当前使用内置模型清单（远程清单未配置）。端点配置后即可下载。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            AppButton(
              label: '一键下载推荐',
              logName: '一键下载推荐',
              icon: Icons.download_for_offline,
              expand: true,
              onPressedAsync: () => _oneClickDownload(mp),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _oneClickDownload(ModelProvider mp) async {
    final List<ModelInfo> targets = mp.recommendedModels
        .where((ModelInfo m) => mp.canDownload(m) && !mp.isDownloaded(m))
        .toList();
    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('推荐模型均已就绪')),
        );
      }
      return;
    }
    // 批量下载前同样过网络门禁（按合计体积；探测不可用 / 移动网络必须确认）。
    final int totalMb = targets.fold<int>(
      0,
      (int sum, ModelInfo m) => sum + m.sizeMb,
    );
    final DownloadGate gate = await confirmDownloadWithNetworkGate(
      context,
      modelId: targets.first.id,
      modelName: '推荐模型（共 ${targets.length} 个）',
      sizeMb: totalMb,
    );
    if (!mounted) return;
    if (gate != DownloadGate.proceed) {
      // 仅 WiFi：已入队，等连上 WiFi 自动开始（首个模型作为触发标识）。
      return;
    }
    await mp.startBatchDownload();
  }

  Widget _buildBatchCard(ThemeData theme, ModelProvider mp) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.sync),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '批量下载中：${mp.batchDone} / ${mp.batchTotal}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
                AppButton.compact(
                  label: '取消',
                  logName: '取消批量下载',
                  variant: AppButtonVariant.text,
                  onPressed: mp.cancelBatch,
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: mp.batchProgress),
            const SizedBox(height: 4),
            Text(
              '总进度 ${(mp.batchProgress * 100).toInt()}%',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRamCard(ThemeData theme, ModelProvider mp) {
    // <4GB 设备无可达标档位 → 明确提示走规则引擎（而非显示「null」）。
    final String tier =
        DeviceUtils.getRecommendedModelId() ?? '规则引擎（本机内存不跑 LLM）';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            Icon(Icons.memory_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('设备内存：${mp.ramGb.toStringAsFixed(1)} GB',
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 2),
                  Text('推荐 LLM 档位：$tier（Q4_K_M 量化）',
                      style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpaceCard(ThemeData theme, ModelProvider mp) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: <Widget>[
            Icon(Icons.storage_outlined, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('已下载模型总大小：${mp.totalDownloadedText}',
                      style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 2),
                  Text('模型文件仅存储于本机沙盒，随时可删除释放空间',
                      style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupedList(ThemeData theme, ModelProvider mp) {
    if (mp.loadingManifest) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (mp.manifestError != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: <Widget>[
              Text(mp.manifestError!, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 12),
              AppButton(
                label: '重试',
                logName: '重试加载清单',
                icon: Icons.refresh,
                onPressedAsync: () => mp.loadManifest(force: true),
              ),
            ],
          ),
        ),
      );
    }
    if (mp.models.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Center(
            child: Text('暂无可下载的模型（可能当前设备均不满足最低内存要求）'),
          ),
        ),
      );
    }

    final Map<ModelGroup, List<ModelInfo>> groups = mp.modelsByGroup;
    final List<ModelGroup> ordered = ModelGroup.values.toList()
      ..sort((ModelGroup a, ModelGroup b) => a.order.compareTo(b.order));

    // 组内推荐模型置顶（P1-8：推荐模型始终靠前并高亮）。
    for (final ModelGroup g in ordered) {
      groups[g]!.sort((ModelInfo a, ModelInfo b) {
        if (a.recommended != b.recommended) return a.recommended ? -1 : 1;
        return 0;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (final ModelGroup g in ordered)
          if (groups[g]!.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Text(
                g.label,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final ModelInfo info in groups[g]!)
              _ModelCard(info: info),
          ],
      ],
    );
  }
}

/// 单个模型卡片（横向布局：左图标 + 中名称/描述/标签 + 右状态操作）。
///
/// 点击卡片中部可展开详情（量化 / 上下文长度 / 最低内存 / 适用场景 / 下载大小 /
/// 预计下载时间）；推荐模型以浅金边框高亮；内置模型标记「已内置」且无需下载。
class _ModelCard extends ConsumerStatefulWidget {
  final ModelInfo info;

  const _ModelCard({required this.info});

  @override
  ConsumerState<_ModelCard> createState() => _ModelCardState();
}

class _ModelCardState extends ConsumerState<_ModelCard> {
  bool _expanded = false;

  ModelInfo get info => widget.info;

  IconData get _typeIcon {
    switch (info.type) {
      case ModelType.llm:
        return Icons.chat_bubble_outline;
      case ModelType.imageRecognition:
        return Icons.image_outlined;
      case ModelType.segmentation:
        return Icons.auto_fix_high_outlined;
      case ModelType.voiceprint:
        return Icons.fingerprint;
      case ModelType.asr:
        return Icons.mic;
      case ModelType.tts:
        return Icons.record_voice_over;
      case ModelType.diffusion:
        return Icons.blur_on;
      case ModelType.kws:
        return Icons.hearing;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ModelProvider mp = ref.watch(modelProvider);
    final bool suitable = mp.ramGb >= info.minRamGb || info.minRamGb <= 0;
    final ModelDownloadStatus status = mp.statusOf(info.id);
    final double progress = mp.progressOf(info.id);
    final bool downloaded = mp.isDownloaded(info);
    final bool active = mp.isActive(info);

    final Color? borderColor = info.recommended
        ? Colors.amber.shade300
        : (info.builtin
            ? theme.colorScheme.primary.withValues(alpha: 0.6)
            : null);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: borderColor != null
          ? RoundedRectangleBorder(
              side: BorderSide(color: borderColor, width: 1.5),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
                    borderRadius: BorderRadius.circular(8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        CircleAvatar(
                          radius: 22,
                          backgroundColor: theme.colorScheme.primaryContainer,
                          child: Icon(_typeIcon,
                              color: theme.colorScheme.onPrimaryContainer),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(info.name,
                                    style: theme.textTheme.titleMedium,
                                    maxLines: 1),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                info.description,
                                style: theme.textTheme.bodySmall,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _buildTrailing(mp, status, progress, downloaded, active, suitable),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: _infoChips(theme),
            ),
            if (info.builtin && !downloaded)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '内置模型待正式版附带（届时无需下载，自动启用）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ),
            if (status == ModelDownloadStatus.downloading ||
                status == ModelDownloadStatus.paused) ...<Widget>[
              const SizedBox(height: 8),
              _buildDownloadProgress(mp, status),
            ],
            if (_expanded) ..._detailRows(theme),
          ],
        ),
      ),
    );
  }

  /// 右侧状态操作区（下载 / 使用 / 删除 / 进度 / 内置）。
  Widget _buildTrailing(
    ModelProvider mp,
    ModelDownloadStatus status,
    double progress,
    bool downloaded,
    bool active,
    bool suitable,
  ) {
    if (info.isSystemNative) {
      return const SizedBox(
        width: 84,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.check_circle, size: 16, color: Colors.green),
            SizedBox(width: 4),
            Text('已就绪', style: TextStyle(fontSize: 12)),
          ],
        ),
      );
    }
    if (info.builtin && downloaded) {
      return SizedBox(
        // 108：容纳 ≥48dp 的「使用」按钮 + 边距，避免 RenderFlex 溢出。
        width: 108,
        child: active
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.check_circle, size: 16, color: Colors.green),
                  SizedBox(width: 4),
                  Text('使用中', style: TextStyle(fontSize: 12)),
                ],
              )
            : AppButton.compact(
                label: '使用',
                logName: '使用内置模型',
                labelStyle: const TextStyle(fontSize: 12),
                onPressedAsync: () => _use(mp),
              ),
      );
    }
    if (info.builtin && !downloaded) {
      return const SizedBox(
        width: 84,
        child: Text('内置待发布',
            style: TextStyle(fontSize: 12, color: Colors.grey),
            textAlign: TextAlign.right),
      );
    }
    if (status == ModelDownloadStatus.downloading) {
      return SizedBox(
        width: 92,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 2),
            Text(
              progress > 0 ? '${(progress * 100).toInt()}%' : '准备中',
              style: const TextStyle(fontSize: 11),
              textAlign: TextAlign.right,
            ),
          ],
        ),
      );
    }
    if (status == ModelDownloadStatus.paused) {
      return const SizedBox(
        width: 92,
        child: Text(
          '已暂停',
          style: TextStyle(fontSize: 12, color: Colors.orange),
          textAlign: TextAlign.right,
        ),
      );
    }
    if (status == ModelDownloadStatus.failed) {
      // 任务 8：明确失败原因 + 重试（而非静默退回「下载」按钮）。
      final DownloadFailure failure =
          classifyDownloadFailure(mp.errorOf(info.id));
      return SizedBox(
        width: 104,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Text(
              failure.reason,
              style: const TextStyle(fontSize: 11, color: Colors.red),
              textAlign: TextAlign.right,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            // ⚠️ 原实现用 `minimumSize: Size.zero + shrinkWrap`，把命中框压到
            // 文字本身（约 24×16），是「重试按钮点不中」的根因；改用 AppButton。
            AppButton.compact(
              label: '重试',
              logName: '重试下载',
              variant: AppButtonVariant.text,
              isDisabled: !suitable,
              labelStyle: const TextStyle(fontSize: 12),
              onPressedAsync: () => _download(mp),
            ),
          ],
        ),
      );
    }
    if (active) {
      return SizedBox(
        // 112：图标 + 文字 + 48dp 删除按钮，避免 RenderFlex 溢出。
        width: 112,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.check_circle, size: 16, color: Colors.green),
            const SizedBox(width: 4),
            const Text('使用中', style: TextStyle(fontSize: 12)),
            AppIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除',
              iconSize: 18,
              onPressed: () => _confirmDelete(mp),
            ),
          ],
        ),
      );
    }
    if (downloaded) {
      return SizedBox(
        // 132：「使用」按钮 + 48dp 删除按钮（均满足最小触控目标）。
        width: 132,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AppButton.compact(
              label: '使用',
              logName: '切换模型',
              labelStyle: const TextStyle(fontSize: 12),
              onPressedAsync: () => _use(mp),
            ),
            AppIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除',
              iconSize: 18,
              onPressed: () => _confirmDelete(mp),
            ),
          ],
        ),
      );
    }
    return SizedBox(
      width: 96,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          AppButton.compact(
            label: '下载',
            logName: '下载模型',
            labelStyle: const TextStyle(fontSize: 12),
            isDisabled: !suitable,
            // 内部网络门禁（移动网络/大文件确认）由 _download 处理。
            onPressedAsync: () => _download(mp),
          ),
          if (!suitable)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '需 ${info.minRamGb.toStringAsFixed(0)}GB RAM',
                style: const TextStyle(fontSize: 11, color: Colors.red),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _infoChips(ThemeData theme) {
    final List<Widget> chips = <Widget>[];
    if (info.sizeMb > 0) chips.add(_miniChip('${info.sizeMb} MB', theme));
    if (info.minRamGb > 0) {
      chips.add(_miniChip('需 ${info.minRamGb.toStringAsFixed(0)}GB RAM', theme));
    }
    if (info.recommended) {
      chips.add(Chip(
        label: const Text('推荐'),
        visualDensity: VisualDensity.compact,
        backgroundColor: Colors.amber.shade300,
        labelStyle: const TextStyle(fontSize: 12, color: Colors.black87),
      ));
    }
    if (info.builtin) {
      chips.add(Chip(
        label: const Text('已内置'),
        visualDensity: VisualDensity.compact,
        backgroundColor: theme.colorScheme.primaryContainer,
        labelStyle:
            TextStyle(fontSize: 12, color: theme.colorScheme.onPrimaryContainer),
      ));
    }
    if (info.isSystemNative) {
      chips.add(Chip(
        label: const Text('系统原生'),
        visualDensity: VisualDensity.compact,
        backgroundColor: theme.colorScheme.secondaryContainer,
        labelStyle: TextStyle(
            fontSize: 12, color: theme.colorScheme.onSecondaryContainer),
      ));
    }
    return chips;
  }

  Widget _miniChip(String label, ThemeData theme) => Chip(
        label: Text(label),
        visualDensity: VisualDensity.compact,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        labelStyle: const TextStyle(fontSize: 12),
      );

  /// 展开详情行（量化 / 上下文长度 / 最低内存 / 适用场景 / 下载大小 / 预计下载）。
  List<Widget> _detailRows(ThemeData theme) {
    final List<(String, String)> rows = <(String, String)>[
      if (info.quantization != null) ('量化', info.quantization!),
      if (info.contextLengthK != null)
        ('上下文长度', '${info.contextLengthK} tokens'),
      ('最低内存', info.minRamGb > 0 ? '${info.minRamGb.toStringAsFixed(0)} GB' : '无要求'),
      if (info.useCase != null) ('适用场景', info.useCase!),
      ('下载大小', info.sizeMb > 0 ? '${info.sizeMb} MB' : '无需下载'),
      ('预计下载', info.estimatedDownloadText),
    ];
    return <Widget>[
      const SizedBox(height: 8),
      const Divider(height: 1),
      const SizedBox(height: 8),
      for (final (String k, String v) in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 84,
                child: Text(k,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.outline)),
              ),
              Expanded(
                child: Text(v, style: theme.textTheme.bodySmall),
              ),
            ],
          ),
        ),
      const SizedBox(height: 4),
      Text('点击卡片收起详情',
          style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline)),
    ];
  }

  /// 下载进度明细：进度条 + 已下载/总量 + 速度 + 剩余时间 + 暂停/继续/取消。
  Widget _buildDownloadProgress(
    ModelProvider mp,
    ModelDownloadStatus status,
  ) {
    final double progress = mp.progressOf(info.id);
    final ModelDownloadProgress? detail = mp.progressDetailOf(info.id);
    final bool paused = status == ModelDownloadStatus.paused;
    final List<String> parts = <String>[
      if (detail != null) detail.progressText,
      if (detail != null && detail.speedText.isNotEmpty) detail.speedText,
      if (detail != null && detail.etaText.isNotEmpty)
        '剩余 ${detail.etaText}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        LinearProgressIndicator(value: progress > 0 ? progress : null),
        const SizedBox(height: 4),
        Text(
          parts.isEmpty
              ? (paused ? '已暂停，可继续下载' : '正在建立连接…')
              : parts.join(' · '),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.start,
          children: <Widget>[
            if (paused)
              AppButton.compact(
                label: '继续',
                logName: '继续下载',
                variant: AppButtonVariant.tonal,
                onPressedAsync: () => mp.resumeDownload(info),
              )
            else
              AppButton.compact(
                label: '暂停',
                logName: '暂停下载',
                variant: AppButtonVariant.outlined,
                onPressed: () => mp.pauseDownload(info.id),
              ),
            AppButton.compact(
              label: '取消',
              logName: '取消下载',
              variant: AppButtonVariant.text,
              onPressedAsync: () => mp.cancelDownload(info.id),
            ),
            if (paused)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  '已保留下载内容，可续传',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _download(ModelProvider mp) async {
    AppLog.i('download', '请求下载 ${info.name} (${info.sizeMb}MB)');
    // 下载前网络门禁：移动网络 / 探测不可用 / 大文件必须用户确认；
    // 选「仅 WiFi 下载」→ 入队（连上 WiFi 自动开始），本次不下载。
    final DownloadGate gate = await confirmDownloadWithNetworkGate(
      context,
      modelId: info.id,
      modelName: info.name,
      sizeMb: info.sizeMb,
    );
    if (!mounted) return;
    if (gate != DownloadGate.proceed) return;
    await runGuarded(
      context,
      () => mp.startDownload(info),
      tag: 'download',
      failureMessage: '下载启动失败，请重试',
      retry: () => mp.startDownload(info),
    );
    if (!mounted) return;
    final ModelDownloadStatus s = mp.statusOf(info.id);
    if (s == ModelDownloadStatus.completed) {
      // 任务 7：下载完成 → 模型已加载，提示用户可启用 AI 推荐。
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('模型已就绪，可以开始使用 AI 推荐了')),
      );
    } else if (s == ModelDownloadStatus.failed) {
      // 任务 8：失败也给出明确原因（与卡片内联重试一致）。
      final DownloadFailure failure = classifyDownloadFailure(mp.errorOf(info.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(failure.reason)),
      );
    }
  }

  Future<void> _use(ModelProvider mp) async {
    await mp.useModel(info);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已切换至 ${info.name}')),
      );
    }
  }

  Future<void> _confirmDelete(ModelProvider mp) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('删除模型'),
        content: Text('确定删除「${info.name}」？删除后需重新下载才能再次使用。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '删除',
            variant: AppButtonVariant.danger,
            logName: '删除模型',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await mp.deleteModel(info);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已删除模型')),
        );
      }
    }
  }
}

/// 扫描到的本地模型文件定义见 [ModelScanService]（lib/services/model_scan_service.dart）。
/// 本文件仅复用该类型，避免重复定义。

