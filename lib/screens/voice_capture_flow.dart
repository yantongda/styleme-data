import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/color_extractor.dart';
import '../core/constants.dart';
import '../core/image_processor.dart';
import '../core/voice_capture_parser.dart';
import '../models/wardrobe_item.dart';
import '../providers/voice_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/voiceprint_service.dart';
import '../widgets/app_button.dart';

/// 语音录入向导（**说一句话 + 拍照 + 说位置，自动保存**）。
///
/// 流程（全程语音，仅拍照一次屏幕操作）：
/// 1. 询问描述 → ASR 解析品类/颜色（如「白色T恤」）；
/// 2. 打开相机拍照 → 自动保存原图 + 生成缩略图 + 颜色聚类自动填充；
/// 3. 询问存放位置 → ASR 解析房间/家具/区域/层数；
/// 4. 自动保存到本地加密衣橱，返回首页。
///
/// 自动识别 / 抠图标准化 / 尺寸估算均为本地能力：
/// - 品类/颜色：关键词 + 颜色聚类（[ColorExtractor]）；
/// - 标准化：浅色背景色差分割（[BackgroundSegmenter]，预留接入，见
///   说明）；尺寸估算需 AR 能力，当前由档案身高体重间接支撑，暂不落库。
class VoiceCaptureFlowScreen extends ConsumerStatefulWidget {
  const VoiceCaptureFlowScreen({super.key});

  @override
  ConsumerState<VoiceCaptureFlowScreen> createState() =>
      _VoiceCaptureFlowScreenState();
}

class _VoiceCaptureFlowScreenState
    extends ConsumerState<VoiceCaptureFlowScreen> {
  int _step = 0; // 0 描述 → 1 拍照 → 2 处理 → 3 位置 → 4 保存
  ItemDescription? _desc;
  String _imagePath = '';
  String _thumbPath = '';
  StorageLocation? _location;
  bool _busy = false;

  static const List<String> _kSteps = <String>['描述', '拍照', '处理中', '位置', '保存'];

  /// 播报用的 notifier 引用：`dispose` 里**不能** `ref.read`
  /// （Riverpod 在 widget 销毁后使用 `ref` 会抛 `StateError:
  /// Cannot use "ref" after the widget was disposed.`），因此提前抓一份。
  VoiceNotifier? _voiceNotifier;

  @override
  void initState() {
    super.initState();
    _voiceNotifier = ref.read(voiceProvider.notifier);
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      if (mounted) _speakStep(0);
    });
  }

  @override
  void dispose() {
    // ⚠️ 必须取消播报兜底计时器：本页在 initState 后 400ms 自动播报，
    // 而兜底窗口是 8~35 秒；用户秒退（或测试结束）时它必然还挂着 →
    // `testWidgets` 的「无 pending timer」不变量失败，
    // 且真机上退出向导后计时器仍会空转一次。
    _voiceNotifier?.cancelSpeakGuard();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleText(next),
    );
    final ThemeData theme = Theme.of(context);
    final VoiceState voice = ref.watch(voiceProvider);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text('语音录入（${_step + 1}/${_kSteps.length}）'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消语音录入',
            variant: AppButtonVariant.text,
            onPressed: () => context.pop(),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: _buildStepBody(theme)),
              const SizedBox(height: 16),
              _buildMicBar(theme, voice),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 步骤体 ====================

  Widget _buildStepBody(ThemeData theme) {
    switch (_step) {
      case 0:
        return _iconText(
          theme,
          Icons.chat_bubble_outline,
          '这件衣服长什么样？',
          _desc == null
              ? '按住麦克风说，例如：\n「白色T恤」「蓝色牛仔裤」'
              : '已识别：${_desc!.name}'
                  '（${categoryLabel(_desc!.category)}'
                  '${_desc!.subcategory.isNotEmpty ? ' · ${subcategoryLabel(_desc!.category, _desc!.subcategory)}' : ''}'
                  '${_desc!.color.isNotEmpty ? ' · ${_desc!.color}' : ''}）',
        );
      case 1:
        return _iconText(
          theme,
          Icons.photo_camera_outlined,
          '请对准衣服拍照',
          _imagePath.isEmpty
              ? '保持光线充足，衣服放在纯色背景上'
              : '已拍摄，正在处理…',
        );
      case 2:
        return const Center(child: CircularProgressIndicator());
      case 3:
        return _iconText(
          theme,
          Icons.location_on_outlined,
          '这件衣服放哪里？',
          _location == null
              ? '按住麦克风说，例如：\n「挂在主卧衣柜的挂区」\n「放在玄关鞋柜」'
              : '已记录：${_location!.room}${_location!.furniture}'
                  '${_location!.zone.isEmpty ? '' : '·${_location!.zone}'}',
        );
      default:
        return _iconText(
          theme,
          Icons.check_circle_outline,
          '已保存到衣橱！',
          _desc?.name ?? '新单品',
        );
    }
  }

  Widget _iconText(ThemeData theme, IconData icon, String title, String body) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(icon, size: 72, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        Text(title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Text(body, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
        if (_step == 1 && _imagePath.isEmpty) ...<Widget>[
          const SizedBox(height: 20),
          AppButton(
            label: '拍照',
            icon: Icons.camera_alt_outlined,
            isDisabled: _busy,
            onPressedAsync: _capture,
          ),
        ],
        if (_step == 1 && _imagePath.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.file(
              File(_imagePath),
              height: 160,
              fit: BoxFit.cover,
              cacheWidth: 360,
            ),
          ),
        ],
        if (_step == 0 && _desc != null) ...<Widget>[
          const SizedBox(height: 20),
          AppButton(
            label: '继续',
            icon: Icons.arrow_forward,
            onPressed: () => _next(),
          ),
        ],
        if (_step == 3 && _location != null) ...<Widget>[
          const SizedBox(height: 20),
          AppButton(
            label: '保存',
            icon: Icons.check,
            isDisabled: _busy,
            onPressedAsync: _save,
          ),
        ],
        if (_step >= 4) ...<Widget>[
          const SizedBox(height: 20),
          AppButton(
            label: '返回首页',
            icon: Icons.home_outlined,
            onPressed: () => context.pop(),
          ),
        ],
      ],
    );
  }

  // ==================== 底部麦克风 ====================

  Widget _buildMicBar(ThemeData theme, VoiceState voice) {
    final bool listening = voice.status == VoiceStatus.listening;
    final bool speaking = voice.status == VoiceStatus.speaking;
    final bool vpRequired =
        ref.read(voiceProvider.notifier).voiceprintRequired;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                speaking
                    ? '正在播报…'
                    : (listening ? '正在聆听…' : '按住麦克风说话'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (vpRequired) ...<Widget>[
              AppIconButton(
                icon: Icons.verified_user_outlined,
                tooltip: voice.needsVerification ? '需验证声纹' : '验证声纹',
                logName: '验证声纹',
                color: voice.needsVerification
                    ? theme.colorScheme.error
                    : theme.colorScheme.primary,
                onPressedAsync: () => _verifyVoiceprint(context),
              ),
              const SizedBox(width: 4),
            ],
            GestureDetector(
              onLongPressDown: (_) =>
                  ref.read(voiceProvider.notifier).startListening(),
              onLongPressEnd: (_) =>
                  ref.read(voiceProvider.notifier).stopListening(),
              onLongPressCancel: () =>
                  ref.read(voiceProvider.notifier).stopListening(),
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: listening
                      ? theme.colorScheme.primary
                      : theme.colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.mic,
                  color: listening
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 触发声纹验证（会话级解锁）。
  Future<void> _verifyVoiceprint(BuildContext context) async {
    final VoiceprintVerifyResult result =
        await ref.read(voiceProvider.notifier).verifySession();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.reason),
        backgroundColor: result.accepted
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
    );
  }

  // ==================== 流程 ====================

  void _handleText(String text) {
    if (text.isEmpty) return;
    ref.read(voiceProvider.notifier).consumeFinalText();

    switch (_step) {
      case 0:
        final ItemDescription d = VoiceCaptureParser.parseItemDescription(text);
        if (d.category.isEmpty) {
          _speak('没听清，请再说一遍衣服的样子，比如：白色T恤。');
          return;
        }
        setState(() => _desc = d);
        _speak('好的，${d.name}。现在请对准衣服拍照。');
        _nextAfter(500);
        break;
      case 1:
        if (text.contains('拍')) _capture();
        break;
      case 3:
        final StorageLocation loc = VoiceCaptureParser.parseStorageLocation(text);
        if (loc.room.isEmpty && loc.furniture.isEmpty) {
          _speak('没听清位置，请再说一遍，比如：挂在主卧衣柜。');
          return;
        }
        setState(() => _location = loc);
        _speak('好的，${loc.room.isEmpty ? '' : loc.room}'
            '${loc.furniture.isEmpty ? '' : loc.furniture}'
            '${loc.zone.isEmpty ? '' : '·${loc.zone}'}。正在保存。');
        _nextAfter(500);
        break;
      default:
        break;
    }
  }

  /// 拍照 → 自动处理（保存/缩略图/颜色聚类）。
  Future<void> _capture() async {
    setState(() => _busy = true);
    final XFile? shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (!mounted) return;
    if (shot == null) {
      setState(() => _busy = false);
      return;
    }
    setState(() => _imagePath = shot.path);
    _speak('拍好了，正在为你处理。');
    // 步骤 1 → 2（处理中）。
    setState(() => _step = 2);
    await _process(File(shot.path));
  }

  /// 自动处理：保存原图 + 缩略图 + 颜色聚类（本地 isolate）。
  Future<void> _process(File picked) async {
    try {
      final (String imagePath, String thumbPath) =
          await ImageProcessor.instance.saveItemImage(
        picked,
        category: _desc?.category ?? 'top',
      );
      // 颜色自动填充：描述未给出颜色时用主色聚类。
      String color = _desc?.color ?? '';
      if (color.isEmpty) {
        final DominantColor? dominant =
            await ColorExtractor.instance.extractDominantColor(picked);
        if (dominant != null) color = dominant.name;
      }
      if (!mounted) return;
      setState(() {
        _imagePath = imagePath;
        _thumbPath = thumbPath;
        _desc = ItemDescription(
          category: _desc?.category ?? 'top',
          subcategory: _desc?.subcategory ?? '',
          color: color,
          name: _desc?.name ?? '新单品',
        );
        _step = 3;
        _busy = false;
      });
      _speak('处理好了。这件${_desc!.name}放哪里？比如：挂在主卧衣柜。');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _step = 1;
        _busy = false;
      });
      _speak('图片处理失败，请重新拍照。');
    }
  }

  /// 自动保存到本地衣橱。
  Future<void> _save() async {
    setState(() => _busy = true);
    final ItemDescription d = _desc!;
    final StorageLocation loc = _location!;
    final WardrobeItem item = WardrobeItem.create(
      name: d.name,
      category: d.category,
      subcategory: d.subcategory,
      color: d.color,
      colorHex: d.color.isEmpty ? '' : (kColorMap[d.color] ?? ''),
      imagePath: _imagePath,
      thumbPath: _thumbPath,
      storageRoom: loc.room,
      storageFurniture: loc.furniture,
      storageZone: loc.zone,
      storageLayer: loc.layer,
    );
    await ref.read(wardrobeProvider.notifier).add(item);
    if (!mounted) return;
    setState(() {
      _step = 4;
      _busy = false;
    });
    _speak('已保存到衣橱。${item.name.isEmpty ? '' : '${item.name}，'}'
        '${loc.room.isEmpty ? '' : loc.room}'
        '${loc.furniture.isEmpty ? '' : loc.furniture}'
        '${loc.zone.isEmpty ? '' : '·${loc.zone}'}。');
  }

  void _next() => setState(() => _step = _step + 1);

  void _nextAfter(int ms) {
    Future<void>.delayed(Duration(milliseconds: ms), () {
      if (mounted) setState(() => _step = _step + 1);
    });
  }

  void _speakStep(int step) {
    const List<String> texts = <String>[
      '告诉我这件衣服的样子，比如：白色T恤。',
      '请对准衣服拍照。',
      '正在处理。',
      '请告诉我存放位置，比如：挂在主卧衣柜。',
      '已保存。',
    ];
    if (step < texts.length) _speak(texts[step]);
  }

  void _speak(String text) {
    final VoiceNotifier notifier =
        _voiceNotifier ?? ref.read(voiceProvider.notifier);
    notifier.speakAndUpdate(text);
  }
}
