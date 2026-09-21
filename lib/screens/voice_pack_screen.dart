import 'dart:io';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;

import '../services/model_download_service.dart';
import '../services/piper_tts_service.dart';
import '../services/purchase_service.dart';
import '../services/sherpa_tts_service.dart';
import '../services/voice_pack_service.dart';
import '../widgets/app_button.dart';
import '../widgets/section_card.dart';

/// 语音包管理页（高德导航式多音色体验的入口）。
///
/// 功能：列表（名称 / 描述 / 大小 / 状态）→ 下载（进度 / 速度 / 取消）→
/// 试听 → 使用（当前包高亮）；付费包支持试用 / 购买 / 兑换码，赞助包免费；
/// 自定义导入（系统文件选择器，零新依赖）；删除确认。
///
/// 隐私：页面所有操作均为本地行为；下载复用 ModelDownloadService
/// （GET-only、多源降级），购买与解锁记录仅存本地。
class VoicePackScreen extends StatefulWidget {
  const VoicePackScreen({super.key});

  @override
  State<VoicePackScreen> createState() => _VoicePackScreenState();
}

class _VoicePackScreenState extends State<VoicePackScreen> {
  static const MethodChannel _sharedFileChannel =
      MethodChannel('com.styleme.app/shared_file');

  bool _loading = true;
  List<VoicePack> _packs = <VoicePack>[];

  /// 下载中状态（同一时刻只允许一个下载）。
  String? _downloadingId;
  double _fraction = 0;
  String _speedText = '';
  String _etaText = '';
  DownloadCancelToken? _cancelToken;

  String _currentName = '';

  bool _busy = false; // 试听 / 切换 / 导入等互斥操作。

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final List<VoicePack> packs =
        await PiperTtsService.instance.getAvailableVoicePacks();
    final String name = await VoicePackService.instance.currentPackDisplayName();
    if (!mounted) return;
    setState(() {
      _packs = packs;
      _currentName = name;
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  // -------------------- 下载 --------------------

  Future<void> _download(VoicePack pack) async {
    if (_downloadingId != null) {
      _toast('已有下载进行中，请先取消或等待完成');
      return;
    }
    final DownloadCancelToken token = DownloadCancelToken();
    setState(() {
      _downloadingId = pack.id;
      _fraction = 0;
      _speedText = '';
      _etaText = '';
      _cancelToken = token;
    });
    final bool ok = await VoicePackService.instance.downloadPack(
      pack.id,
      cancel: token,
      onProgress: (double f, String speed, String eta) {
        if (!mounted) return;
        setState(() {
          _fraction = f;
          _speedText = speed;
          _etaText = eta;
        });
      },
    );
    if (!mounted) return;
    setState(() => _downloadingId = null);
    if (!ok) {
      _toast(VoicePackService.instance.lastError ?? '下载失败');
    } else {
      _toast('「${pack.name}」下载完成');
      // 下载完成后，付费包引导试用 / 购买。
      final List<VoicePack> packs =
          await PiperTtsService.instance.getAvailableVoicePacks();
      final VoicePack fresh = packs.firstWhere(
        (VoicePack p) => p.id == pack.id,
        orElse: () => pack,
      );
      if (fresh.isPremium && !fresh.unlocked) {
        _showUnlockSheet(fresh);
      }
    }
    await _refresh();
  }

  Future<void> _cancelDownload() async {
    _cancelToken?.cancel();
    _toast('已取消下载');
  }

  // -------------------- 试听 --------------------

  Future<void> _preview(VoicePack pack) async {
    if (_busy) return;
    if (!pack.installed || (pack.dir == null && pack.type != 'system')) {
      _toast('先下载后才能试听真实音色');
      return;
    }
    setState(() => _busy = true);
    try {
      if (pack.type == 'system') {
        // 系统音色：临时卸载神经模型播报，随后恢复原模型。
        final String? prevDir = _currentPackDir();
        SherpaTtsService.instance.unload();
        await PiperTtsService.instance.speak(pack.sampleText);
        if (prevDir != null) SherpaTtsService.instance.loadModel(prevDir);
      } else if (pack.isCurrent) {
        await PiperTtsService.instance.speak(pack.sampleText);
      } else {
        // 临时加载该包音色播报（**不写持久化**，当前音色不变），播完恢复。
        final String? prevDir = _currentPackDir();
        final bool loaded =
            PiperTtsService.instance.loadVoicePack(pack.dir!);
        if (!loaded) {
          _toast('该语音包加载失败');
          return;
        }
        await PiperTtsService.instance.speak(pack.sampleText);
        if (prevDir != null) SherpaTtsService.instance.loadModel(prevDir);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _currentPackDir() {
    for (final VoicePack p in _packs) {
      if (p.isCurrent) return p.dir;
    }
    return null;
  }

  // -------------------- 使用（切换） --------------------

  Future<void> _apply(VoicePack pack) async {
    if (_busy) return;
    if (pack.isPremium && !pack.unlocked) {
      await _showUnlockSheet(pack);
      return;
    }
    setState(() => _busy = true);
    final bool ok = await PiperTtsService.instance.switchVoicePack(pack.id);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      _toast(VoicePackService.instance.lastError ?? '切换失败');
    } else {
      _toast('已切换音色：${pack.name}');
      await PiperTtsService.instance.speak('已为你切换音色。');
    }
    await _refresh();
  }

  // -------------------- 商业化 --------------------

  /// 解锁面板：试用 / 购买 / 兑换码（付费包未解锁时弹出）。
  Future<void> _showUnlockSheet(VoicePack pack) async {
    if (pack.trialDaysLeft > 0) {
      _toast('试用中，剩余 ${pack.trialDaysLeft} 天');
      return;
    }
    final bool? buy = await showModalBottomSheet<bool>(
      context: context,
      builder: (BuildContext c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('解锁「${pack.name}」',
                  style: Theme.of(c).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                '价格 ¥${pack.price.toStringAsFixed(1)}，'
                '或免费试用 ${pack.previewDays} 天（到期恢复付费态）。\n'
                '支付在本地记录解锁状态，不上传任何个人信息。',
                style: Theme.of(c).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              if (pack.previewDays > 0)
                AppButton(
                  label: '免费试用',
                  variant: AppButtonVariant.outlined,
                  expand: true,
                  onPressed: () => Navigator.pop(c, false),
                ),
              const SizedBox(height: 8),
              AppButton(
                label: '立即购买',
                expand: true,
                onPressed: () => Navigator.pop(c, true),
              ),
              const SizedBox(height: 8),
              AppButton(
                label: '使用兑换码',
                variant: AppButtonVariant.text,
                expand: true,
                onPressed: () => Navigator.pop(c, null),
              ),
            ],
          ),
        ),
      ),
    );
    if (buy == null) {
      await _redeemDialog();
      return;
    }
    if (!buy) {
      // 试用：记录起点（幂等）→ 下载 → 切换。
      await PurchaseService.instance
          .startTrial(pack.id, previewDays: pack.previewDays);
      _toast('已开始试用（${pack.previewDays} 天），开始下载…');
      if (!pack.installed) {
        await _download(pack);
      }
      final VoicePack refreshed = await _reloadPack(pack.id);
      if (refreshed.unlocked) await _apply(refreshed);
      return;
    }
    // 购买。
    final bool confirmed = await _confirmPay(pack);
    if (!confirmed) return;
    final (bool ok, String? error) =
        await PurchaseService.instance.purchase(
      packId: pack.id,
      price: pack.price,
      title: pack.name,
    );
    if (ok) {
      _toast('已解锁「${pack.name}」');
      await _refresh();
    } else if (error != null) {
      _toast(error);
    }
  }

  Future<bool> _confirmPay(VoicePack pack) async {
    final bool simulated =
        kDebugMode && PurchaseService.gateway is SimulatedPurchaseGateway;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('确认支付'),
        content: Text(
          '将以 ¥${pack.price.toStringAsFixed(1)} 解锁「${pack.name}」。'
          '${simulated ? '\n（开发构建：模拟支付，不会真实扣费）' : ''}',
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '确认支付',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// 兑换码输入对话框。
  Future<void> _redeemDialog() async {
    final TextEditingController ctrl = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('兑换语音包'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '例如 SM-MALE_MAGNETIC-XXXX-XXXXXXXX',
                labelText: '兑换码',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '兑换码本地校验，解锁记录仅保存在本机。',
              style: Theme.of(c).textTheme.bodySmall,
            ),
          ],
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '兑换',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final String? packId = await PurchaseService.instance.redeem(
      ctrl.text,
      onError: _toast,
    );
    if (packId != null) {
      _toast('兑换成功，语音包已解锁');
      await _refresh();
    }
  }

  // -------------------- 删除 / 导入 --------------------

  Future<void> _delete(VoicePack pack) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('删除语音包'),
        content: Text('确定删除「${pack.name}」吗？删除后可重新下载。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '删除',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final bool done = await VoicePackService.instance.deleteVoicePack(pack.id);
    if (!done) {
      _toast(VoicePackService.instance.lastError ?? '删除失败');
    } else {
      _toast('已删除「${pack.name}」');
    }
    await _refresh();
  }

  Future<void> _importPick() async {
    if (_busy) return;
    setState(() => _busy = true);
    String? stagingDir;
    try {
      stagingDir = await _sharedFileChannel.invokeMethod<String>(
        'pickVoicePackFiles',
      );
    } catch (_) {
      stagingDir = null;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (stagingDir == null || !Directory(stagingDir).existsSync()) {
      _toast('未选择文件或选择器不可用');
      return;
    }
    final String? packId =
        await VoicePackService.instance.importFromStaging(stagingDir);
    await _refresh();
    if (packId == null) {
      _toast(VoicePackService.instance.lastError ?? '导入失败');
    } else {
      _toast(VoicePackService.instance.lastError ?? '导入成功，可在列表中使用');
    }
  }

  // -------------------- UI --------------------

  Future<VoicePack> _reloadPack(String id) async {
    final List<VoicePack> packs =
        await PiperTtsService.instance.getAvailableVoicePacks();
    return packs.firstWhere(
      (VoicePack p) => p.id == id,
      orElse: () => _packs.firstWhere((VoicePack p) => p.id == id, orElse: () => packs.first),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('语音包（当前：$_currentName）'),
        actions: <Widget>[
          AppIconButton(
            icon: Icons.redeem_outlined,
            tooltip: '兑换码',
            logName: '兑换码',
            isDisabled: _busy,
            onPressedAsync: _redeemDialog,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: <Widget>[
                  for (final VoicePack pack in _packs)
                    _PackCard(
                      pack: pack,
                      downloading: _downloadingId == pack.id,
                      fraction: _fraction,
                      speedText: _speedText,
                      etaText: _etaText,
                      anyDownloading: _downloadingId != null,
                      busy: _busy,
                      onPreview: () => _preview(pack),
                      onApply: () => _apply(pack),
                      onDownload: () => _download(pack),
                      onCancel: _cancelDownload,
                      onDelete: () => _delete(pack),
                      onUnlock: () => _showUnlockSheet(pack),
                    ),
                  const SizedBox(height: 8),
                  SectionCard(
                    title: '自定义音色',
                    subtitle: '从文件导入 .onnx 音色（可分多次补齐 tokens.txt 等文件）',
                    children: <Widget>[
                      AppButton(
                        label: '选择文件导入',
                        icon: Icons.folder_open,
                        variant: AppButtonVariant.outlined,
                        expand: true,
                        isDisabled: _busy,
                        onPressedAsync: _importPick,
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
    );
  }
}

// ====================================================================
// 单个语音包卡片
// ====================================================================

class _PackCard extends StatelessWidget {
  final VoicePack pack;
  final bool downloading;
  final double fraction;
  final String speedText;
  final String etaText;
  final bool anyDownloading;
  final bool busy;
  // 改为异步回调：交给 AppButton 的 onPressedAsync 后，执行期间按钮自动
  // 进入加载态并忽略重复点击（此前连点会并发跑多个下载 / 试听）。
  final AppAsyncCallback onPreview;
  final AppAsyncCallback onApply;
  final AppAsyncCallback onDownload;
  final AppAsyncCallback onCancel;
  final AppAsyncCallback onDelete;
  final AppAsyncCallback onUnlock;

  const _PackCard({
    required this.pack,
    required this.downloading,
    required this.fraction,
    required this.speedText,
    required this.etaText,
    required this.anyDownloading,
    required this.busy,
    required this.onPreview,
    required this.onApply,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
    required this.onUnlock,
  });

  String get _sizeText {
    if (pack.type == 'system') return '无需下载';
    if (pack.sizeMb > 0) return '约 ${pack.sizeMb.toStringAsFixed(0)} MB';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool isCurrent = pack.isCurrent;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isCurrent
            ? BorderSide(color: theme.colorScheme.primary, width: 2)
            : BorderSide(color: theme.dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    pack.name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isCurrent ? theme.colorScheme.primary : null,
                    ),
                  ),
                ),
                if (isCurrent)
                  _badge(context, '使用中', theme.colorScheme.primary),
                if (pack.sponsored)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _badge(
                        context, '赞助 · 免费', theme.colorScheme.tertiary),
                  ),
                if (pack.isPremium && !pack.sponsored && !pack.unlocked)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _badge(
                        context, '¥${pack.price.toStringAsFixed(1)}',
                        theme.colorScheme.error),
                  ),
                if (pack.trialDaysLeft > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: _badge(
                        context, '试用剩 ${pack.trialDaysLeft} 天',
                        theme.colorScheme.tertiary),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(pack.description, style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Text(_sizeText, style: theme.textTheme.bodySmall),
                const Spacer(),
                if (pack.installed && !isCurrent && pack.deletable)
                  AppButton.compact(
                    label: '删除',
                    icon: Icons.delete_outline,
                    variant: AppButtonVariant.danger,
                    isDisabled: busy,
                    onPressedAsync: onDelete,
                  ),
              ],
            ),
            if (downloading) ...<Widget>[
              LinearProgressIndicator(value: fraction <= 0 ? null : fraction),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '下载中 ${(fraction * 100).toStringAsFixed(0)}%'
                      '${speedText.isNotEmpty ? ' · $speedText' : ''}'
                      '${etaText.isNotEmpty ? ' · 剩余 $etaText' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  AppButton.compact(
                    label: '取消',
                    logName: '取消下载',
                    onPressed: onCancel,
                  ),
                ],
              ),
            ] else ...<Widget>[
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  if (pack.incomplete)
                    const AppButton.compact(
                      label: '文件不全',
                      icon: Icons.warning_amber_outlined,
                      isDisabled: true,
                    ),
                  if (pack.installed && !pack.incomplete)
                    AppButton.compact(
                      label: '试听',
                      icon: Icons.play_circle_outline,
                      variant: AppButtonVariant.outlined,
                      isDisabled: busy,
                      onPressedAsync: onPreview,
                    ),
                  if (pack.installed && !pack.incomplete && !isCurrent)
                    AppButton.compact(
                      label: '使用',
                      icon: Icons.check_circle_outline,
                      isDisabled: busy,
                      onPressedAsync: onApply,
                    ),
                  if (pack.isPremium && pack.installed && !pack.unlocked)
                    AppButton.compact(
                      label: '解锁',
                      icon: Icons.lock_open,
                      isDisabled: busy,
                      onPressedAsync: onUnlock,
                    ),
                  if (!pack.installed && pack.type != 'system')
                    AppButton.compact(
                      label: pack.isPremium && !pack.sponsored
                          ? '下载（可试用）'
                          : '下载',
                      icon: Icons.download_outlined,
                      isDisabled: busy || anyDownloading,
                      onPressedAsync: onDownload,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _badge(BuildContext context, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: color,
            fontWeight: FontWeight.w600),
      ),
    );
  }
}
