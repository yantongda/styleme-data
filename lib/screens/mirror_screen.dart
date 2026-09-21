import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../core/performance_settings.dart';
import '../core/personalization_service.dart';
import '../core/style_scale.dart';
import '../core/voice_commands.dart';
import '../models/outfit.dart';
import '../models/style_profile.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import '../providers/recommendation_provider.dart';
import '../providers/user_provider.dart';
import '../providers/voice_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/external_camera_service.dart';
import '../services/mic_array_service.dart';
import '../services/recommendation_engine.dart';
import '../widgets/app_button.dart';
import '../widgets/item_popup_dialog.dart';
import '../widgets/outfit_preview_card.dart';

/// 试衣镜模式页面（**等身长屏 9:20 竖屏**，设计基准）。
///
/// 定位（「以试衣镜为基准」）：试衣镜是**完整功能终端**，非纯展示——
/// 推荐展示 / 换一套 / 确认 / 单品详情 / 位置指引等能力与手机端一致。
/// 但因**镜面不可触控**，交互通过两条通道：
/// 1. **远场语音**（用户直接对镜说话，[MicArrayService] + 持续监听）；
/// 2. **手机端遥控**（手机发 [StyleProfile] / 遥控指令 → 试衣镜执行并同步）。
///
/// 布局按 [StyleScale] 分区（屏高占比，两端一致）：
/// - 状态栏 5% / 效果图 60% / 摘要 10% / 语音 15% / 单品条 10%。
///
/// 预留接口（硬件接入后启用）：
/// - 远场语音：麦克风阵列 [MicArrayService]（mock）+ 唤醒词；
/// - 外接摄像头：[ExternalCameraService]（共享目录桥已实装，抓拍叠加
///   真实镜像；USB / HDMI 原生桥接预留）。
///
/// 所有能力本地运行，无任何网络请求。
class MirrorScreen extends ConsumerStatefulWidget {
  const MirrorScreen({super.key});

  @override
  ConsumerState<MirrorScreen> createState() => _MirrorScreenState();
}

class _MirrorScreenState extends ConsumerState<MirrorScreen> {
  /// 当前选中的推荐套装（语音「换一套」/ 手机遥控切换）。
  int _selected = 0;

  /// 硬件试衣镜最近一次抓拍的照片路径（null = 未抓拍）。
  String? _hardwareShotPath;

  /// 深色镜面配色（独立于系统亮暗主题，营造试衣镜氛围）。
  ColorScheme get _dark => ColorScheme.fromSeed(
        seedColor: const Color(0xFF6D5BD0),
        brightness: Brightness.dark,
      );

  @override
  void initState() {
    super.initState();
    // 试衣镜硬件对接：进入镜面模式即尝试连接（共享目录桥，零网络）。
    _connectMirrorHardware();
  }

  /// 尝试连接试衣镜硬件（外接摄像头）。连接成功后刷新镜面状态文案。
  Future<void> _connectMirrorHardware() async {
    try {
      if (ExternalCameraService.instance.isConnected) return;
      final CameraSource? src =
          await ExternalCameraService.instance.detectSource();
      if (src == null) return;
      final bool ok = await ExternalCameraService.instance.connect(src);
      if (ok && mounted) setState(() {});
    } catch (_) {
      // 检测失败按未接入处理（与 mock 行为兼容）。
    }
  }

  /// 硬件抓拍：从试衣镜摄像头取一帧，叠加显示在镜面中。
  Future<void> _captureFromMirror() async {
    try {
      final File? shot = await ExternalCameraService.instance.captureFrame();
      if (shot == null) {
        _speak('暂未抓拍到画面，请确认硬件已就绪');
        return;
      }
      setState(() => _hardwareShotPath = shot.path);
      _speak('已抓拍');
    } catch (_) {
      _speak('抓拍失败，请重试');
    }
  }

  // -------------------- 语音 + 遥控消费（与首页一致的指令表） --------------------

  Future<void> _handleFinalText(String text) async {
    if (text.isEmpty) return;
    final VoiceNotifier voice = ref.read(voiceProvider.notifier);
    voice.consumeFinalText();

    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    final List<Outfit> outfits =
        ref.read(recommendationProvider).value ?? const <Outfit>[];

    // 统一指令表（两端零差异解析）。
    final VoiceCommand cmd = parseVoiceCommand(text);

    switch (cmd.intent) {
      case VoiceIntent.confirm:
        _confirmOutfit(outfits);
        return;
      case VoiceIntent.changeOutfit:
        _refreshRecommendation();
        return;
      case VoiceIntent.itemCommand:
        _handleItemCommand(text, outfits, wardrobe);
        return;
      case VoiceIntent.navigate:
        // 试衣镜形态下「录入/设置/整理」等导航交由手机端完成；
        // 试衣镜仅语音提示（镜面不可操作）。
        _speak('请在手机端完成此操作');
        return;
      case VoiceIntent.recommend:
        await _recommendByText(text, cmd.occasion);
        return;
      case VoiceIntent.none:
        // 未识别：回退为推荐意图（旧行为兼容）。
        await _recommendByText(text, _parseOccasion(text));
        return;
    }
  }

  /// 确认当前套：接受反馈 + 进入位置指引。
  void _confirmOutfit(List<Outfit> outfits) {
    if (outfits.isEmpty) {
      _speak('还没有推荐，先试试「给我搭配」');
      return;
    }
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
    final List<WardrobeItem> items = outfit.validItems
        .map((OutfitItem e) => e.item)
        .whereType<WardrobeItem>()
        .toList();
    if (items.isNotEmpty) {
      PersonalizationService.instance.recordAccept(
        items,
        ref.read(recommendationProvider.notifier).lastOccasion,
      );
    }
    if (mounted) context.push('/location', extra: outfit);
  }

  /// 换一套：重新生成并播报。
  Future<void> _refreshRecommendation() async {
    final RecommendationNotifier n = ref.read(recommendationProvider.notifier);
    if (ref.read(recommendationProvider).value?.isEmpty ?? true) {
      _speak('还没有推荐，先对我说「今天穿什么」吧。');
      return;
    }
    final List<WardrobeItem> items = <WardrobeItem>[
      for (final Outfit o in ref.read(recommendationProvider).value ?? const <Outfit>[])
        for (final OutfitItem e in o.validItems)
          if (e.item != null) e.item!,
    ];
    if (items.isNotEmpty) {
      PersonalizationService.instance.recordReject(
        items,
        ref.read(recommendationProvider.notifier).lastOccasion,
      );
    }
    await n.refresh();
    setState(() => _selected = 0);
  }

  /// 单品指令：「看看外套」→ 弹窗；「换成牛仔裤」→ 替换。
  void _handleItemCommand(
    String text,
    List<Outfit> outfits,
    List<WardrobeItem> wardrobe,
  ) {
    if (outfits.isEmpty) return;
    final WardrobeItem? target = VoiceNotifier.resolveItemCommand(
      text,
      outfits: outfits,
      wardrobe: wardrobe,
    );
    if (target == null) return;
    final Outfit current = outfits[_selected.clamp(0, outfits.length - 1)];
    if (text.contains('换成') || text.contains('换件')) {
      _replaceInOutfit(current, target);
    } else {
      if (mounted) {
        showItemPopup(
          context,
          target,
          onReplace: () => _replaceInOutfit(current, target),
        );
      }
    }
  }

  /// 按文本推荐。
  Future<void> _recommendByText(String text, String occasion) async {
    final UserProfile profile =
        ref.read(userProvider).value ?? UserProfile.initial();
    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    if (wardrobe.isEmpty) {
      _speak('你的衣橱还是空的，请在手机端「帮我录入衣服」开始添加吧。');
      return;
    }
    final RecommendationNotifier n = ref.read(recommendationProvider.notifier);
    await n.recommend(
      RecommendationRequest(
        profile: profile,
        weather: '晴 25°C',
        occasion: occasion.isEmpty ? _parseOccasion(text) : occasion,
        wardrobe: wardrobe,
      ),
    );
    setState(() => _selected = 0);
  }

  /// 从用户输入解析场合关键词（默认通勤）。
  String _parseOccasion(String text) {
    if (text.contains('运动') || text.contains('健身') || text.contains('跑步')) {
      return '运动';
    }
    if (text.contains('约会') || text.contains('聚会') || text.contains('相亲')) {
      return '约会';
    }
    if (text.contains('旅行') || text.contains('出游')) return '旅行';
    if (text.contains('居家')) return '居家';
    if (text.contains('正式') || text.contains('婚礼')) return '正式';
    return '通勤';
  }

  /// 「换一件」：随机替换同品类在柜单品，并记录个性化反馈（旧负新正）。
  void _replaceInOutfit(Outfit outfit, WardrobeItem oldItem) {
    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    final List<WardrobeItem> same = wardrobe
        .where((WardrobeItem e) =>
            e.category == oldItem.category &&
            e.id != oldItem.id &&
            e.isActive)
        .toList();
    if (same.isEmpty) {
      _speak('没有同品类的其他单品可以替换');
      return;
    }
    final WardrobeItem replacement = same[Random().nextInt(same.length)];
    PersonalizationService.instance.recordReplace(
      oldItem,
      replacement,
      ref.read(recommendationProvider.notifier).lastOccasion,
    );
    ref
        .read(recommendationProvider.notifier)
        .replaceItem(outfit.id, oldItem.id, replacement);
  }

  /// 播报（试衣镜走远场 TTS）。
  void _speak(String text) {
    if (text.isEmpty) return;
    ref.read(voiceProvider.notifier).speakAndUpdate(text);
  }

  // -------------------- 构建 --------------------

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleFinalText(next),
    );

    final AsyncValue<List<Outfit>> reco = ref.watch(recommendationProvider);
    final VoiceState voice = ref.watch(voiceProvider);
    final double scale = StyleScale.scale(context);

    return Theme(
      data: ThemeData(
        useMaterial3: true,
        colorScheme: _dark,
      ),
      child: Scaffold(
        backgroundColor: _dark.surface,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double h = constraints.maxHeight;
              // 分区（屏高占比，两端一致）：状态栏 5% / 效果图 60% /
              // 摘要 10% / 语音 15% / 单品条 10%。
              final double statusH = h * StyleScale.kStatusBarRatio;
              final double effectH = h * StyleScale.kEffectImageRatio;
              final double summaryH = h * StyleScale.kSummaryRatio;
              final double voiceH = h * StyleScale.kVoiceAreaRatio;
              final double itemH = h * StyleScale.kItemBarRatio;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(height: statusH, child: _buildStatusBar(scale)),
                  SizedBox(height: effectH, child: _buildEffectArea(reco, scale)),
                  SizedBox(
                    height: summaryH,
                    child: _buildSummaryArea(reco, scale),
                  ),
                  SizedBox(
                    height: voiceH,
                    child: _buildVoiceArea(voice, scale),
                  ),
                  SizedBox(height: itemH, child: _buildItemBar(reco, scale)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // -------- 状态栏（5%）：标题 + 试衣镜状态 --------

  Widget _buildStatusBar(double scale) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: StyleScale.scaled(32, context)),
      decoration: BoxDecoration(
        color: _dark.surfaceContainerLow,
        borderRadius: BorderRadius.vertical(
          bottom: Radius.circular(StyleScale.scaled(32, context)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.checkroom, color: _dark.primary, size: StyleScale.scaled(32, context)),
          SizedBox(width: StyleScale.scaled(16, context)),
          Text(
            '试衣镜',
            style: TextStyle(
              fontSize: StyleScale.scaled(28, context),
              fontWeight: FontWeight.w600,
              color: _dark.onSurface,
            ),
          ),
          const Spacer(),
          _capabilityDot(MicArrayService.instance.isAvailable, '远场语音'),
        ],
      ),
    );
  }

  Widget _capabilityDot(bool ready, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: ready ? Colors.greenAccent : _dark.outline,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: _dark.onSurfaceVariant),
        ),
      ],
    );
  }

  // -------- 效果图区（60%）：等身大图 --------

  Widget _buildEffectArea(AsyncValue<List<Outfit>> reco, double scale) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(StyleScale.scaled(32, context)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            _dark.surfaceContainerHigh,
            _dark.surfaceContainerLow,
          ],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: reco.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object e, _) => Center(
          child: Text('搭配失败：$e',
              textAlign: TextAlign.center,
              style: TextStyle(color: _dark.onSurface)),
        ),
        data: (List<Outfit> outfits) {
          if (outfits.isEmpty) return _buildMirrorEmpty(scale);
          final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
          return Padding(
            padding: EdgeInsets.all(StyleScale.scaled(20, context)),
            child: OutfitPreviewCard(
              items: outfit.validItems,
              strategy: ref.watch(previewStrategyProvider),
              showSaveButton: true,
              showTryonButton: true,
              showBeautyButton: true,
              showModelTemplate: true,
              onItemTap: (WardrobeItem it) => showItemPopup(
                context,
                it,
                onReplace: () => _replaceInOutfit(outfit, it),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMirrorEmpty(double scale) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.checkroom, size: StyleScale.scaled(96, context), color: _dark.primary),
          SizedBox(height: StyleScale.scaled(20, context)),
          Text(
            '说句话开始搭配',
            style: TextStyle(
              fontSize: StyleScale.scaled(32, context),
              fontWeight: FontWeight.w600,
              color: _dark.onSurface,
            ),
          ),
          SizedBox(height: StyleScale.scaled(12, context)),
          Text(
            '例如：「给我搭配」「运动场合」',
            style: TextStyle(
              fontSize: StyleScale.scaled(20, context),
              color: _dark.onSurfaceVariant,
            ),
          ),
          SizedBox(height: StyleScale.scaled(24, context)),
          Text(
            ExternalCameraService.instance.isConnected
                ? '外接摄像头：已接入'
                : '外接摄像头：接口已预留',
            style: TextStyle(fontSize: 14, color: _dark.onSurfaceVariant),
          ),
          if (ExternalCameraService.instance.isConnected) ...<Widget>[
            SizedBox(height: StyleScale.scaled(16, context)),
            AppButton(
              label: '硬件抓拍',
              icon: Icons.photo_camera_outlined,
              variant: AppButtonVariant.outlined,
              onPressedAsync: _captureFromMirror,
            ),
          ],
          if (_hardwareShotPath != null) ...<Widget>[
            SizedBox(height: StyleScale.scaled(12, context)),
            Flexible(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: StyleScale.scaled(32, context),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(
                    File(_hardwareShotPath!),
                    fit: BoxFit.contain,
                    errorBuilder: (_, Object e, StackTrace? st) => Text(
                      '抓拍图已失效',
                      style: TextStyle(color: _dark.onSurfaceVariant),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // -------- 摘要区（10%）：理由 + 语音文本 --------

  Widget _buildSummaryArea(AsyncValue<List<Outfit>> reco, double scale) {
    final List<Outfit> outfits = reco.value ?? const <Outfit>[];
    if (outfits.isEmpty) {
      return Center(
        child: Text(
          '还没有推荐结果，对镜说「给我搭配」',
          style: TextStyle(fontSize: StyleScale.scaled(18, context), color: _dark.onSurfaceVariant),
        ),
      );
    }
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: StyleScale.scaled(32, context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            outfit.reason,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: StyleScale.scaled(24, context),
              fontWeight: FontWeight.w600,
              color: _dark.onSurface,
            ),
          ),
          if (outfit.voiceText.isNotEmpty)
            Text(
              outfit.voiceText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: StyleScale.scaled(18, context),
                color: _dark.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  // -------- 语音区（15%）：远场语音大按钮（免按手） --------

  Widget _buildVoiceArea(VoiceState voice, double scale) {
    final bool listening = voice.status == VoiceStatus.listening;
    final bool micArray = MicArrayService.instance.isAvailable;
    final double btn = StyleScale.scaled(StyleScale.kMicButtonHeight, context);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        // 远场语音状态 + 大按钮（试衣镜免按手；手机端此处为按住说话）。
        GestureDetector(
          onTap: () {
            final VoiceNotifier notifier = ref.read(voiceProvider.notifier);
            if (listening) {
              notifier.stopContinuousListening();
            } else {
              notifier.startContinuousListening();
            }
          },
          child: Container(
            width: btn,
            height: btn,
            decoration: BoxDecoration(
              color: listening ? _dark.primary : _dark.surfaceContainerHighest,
              shape: BoxShape.circle,
              border: Border.all(
                color: listening ? _dark.primary : _dark.outlineVariant,
                width: 2,
              ),
              boxShadow: listening
                  ? <BoxShadow>[
                      BoxShadow(
                        color: _dark.primary.withValues(alpha: 0.4),
                        blurRadius: StyleScale.scaled(16, context),
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              listening ? Icons.graphic_eq : Icons.mic,
              size: btn * 0.5,
              color: listening ? _dark.onPrimary : _dark.onSurface,
            ),
          ),
        ),
        SizedBox(height: StyleScale.scaled(12, context)),
        Text(
          listening
              ? '聆听中…'
              : (micArray ? '远场语音 · 免按手' : '接口已预留 · 当前点按识别'),
          style: TextStyle(fontSize: 14, color: _dark.onSurfaceVariant),
        ),
      ],
    );
  }

  // -------- 单品条（10%）：当前套单品缩略图 --------

  Widget _buildItemBar(AsyncValue<List<Outfit>> reco, double scale) {
    final List<Outfit> outfits = reco.value ?? const <Outfit>[];
    if (outfits.isEmpty) return const SizedBox.shrink();
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
    final List<WardrobeItem> items = outfit.validItems
        .map((OutfitItem e) => e.item)
        .whereType<WardrobeItem>()
        .toList();
    if (items.isEmpty) return const SizedBox.shrink();

    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.symmetric(horizontal: StyleScale.scaled(24, context)),
      itemCount: items.length,
      separatorBuilder: (_, __) => SizedBox(width: StyleScale.scaled(16, context)),
      itemBuilder: (BuildContext context, int i) {
        final WardrobeItem it = items[i];
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            GestureDetector(
              onTap: () => showItemPopup(context, it),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(StyleScale.scaled(12, context)),
                child: it.thumbPath.isNotEmpty
                    ? Image.file(
                        File(it.thumbPath),
                        width: StyleScale.scaled(64, context),
                        height: StyleScale.scaled(64, context),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _itemPlaceholder(it),
                      )
                    : _itemPlaceholder(it),
              ),
            ),
            SizedBox(height: StyleScale.scaled(4, context)),
            Text(
              it.name.isEmpty ? categoryLabel(it.category) : it.name,
              style: TextStyle(fontSize: 12, color: _dark.onSurfaceVariant),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        );
      },
    );
  }

  Widget _itemPlaceholder(WardrobeItem it) {
    return Container(
      width: StyleScale.scaled(64, context),
      height: StyleScale.scaled(64, context),
      color: _dark.surfaceContainerHighest,
      child: Icon(Icons.checkroom, color: _dark.onSurfaceVariant),
    );
  }
}
