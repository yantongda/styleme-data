import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../core/holidays_cn.dart';
import '../core/weather_prefs.dart';
import '../core/database_helper.dart';
import '../core/body_shape.dart';
import '../core/care_voice_parser.dart';
import '../core/lifecycle_command_parser.dart';
import '../core/local_llm.dart';
import '../core/model_manager.dart';
import '../core/pose_voice_parser.dart';
import '../core/personalization_service.dart';
import '../core/performance_settings.dart';
import '../core/style_scale.dart';
import '../core/voice_commands.dart';
import '../core/voice_prefs.dart';
import '../logic/maintenance_handler.dart';
import '../models/location_history.dart';
import '../models/outfit.dart';
import '../models/storage_furniture.dart';
import '../models/temporary_location.dart';
import '../models/user_profile.dart';
import '../models/wardrobe_item.dart';
import '../models/pose_template.dart';
import '../providers/location_history_provider.dart';
import '../providers/recommendation_provider.dart';
import '../providers/storage_provider.dart';
import '../providers/user_provider.dart';
import '../providers/voice_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../providers/model_scan_provider.dart';
import '../providers/pose_provider.dart';
import '../services/care_knowledge.dart';
import '../services/conversation_service.dart';
import '../services/location_service.dart';
import '../services/temporary_location_service.dart';
import '../services/organize_service.dart';
import '../services/recommendation_engine.dart';
import '../services/voice_service.dart';
import '../services/model_scan_service.dart';
import '../services/pose_auto_switcher.dart';
import '../services/shared_model_import_service.dart';
import '../services/sherpa_kws_service.dart';
import '../utils/app_log.dart';
import '../widgets/app_button.dart';
import '../widgets/outfit_preview_card.dart';
import '../widgets/storage_zone_picker_sheet.dart';
import '../widgets/trend_inspiration_section.dart';
import '../widgets/voice_input_bar.dart';

/// 极简语音首页（**语音优先交互主界面**）。
///
/// 布局（屏幕操作最少化）：
/// - 顶部状态栏：天气 + 温度 + 标题 + 设置入口（也可语音进入）；
/// - 中央 ~80%：组合效果图大图展示（推荐结果）或空态引导语；
/// - 底部：大麦克风按钮（按住说话，随时可用）。
///
/// 语音指令（见 [_handleFinalText]）：
/// - 「今天穿什么」→ 自动完成天气/档案/衣橱/趋势/推荐 + TTS 播报；
/// - 「换一套」「换成牛仔裤」「就这套」→ 反馈流转；
/// - 「帮我录入衣服」「打开衣橱」「设置」→ 导航；
/// - 识别失败/找不到单品/模型未就绪 → TTS 友好提示（错误语音化）。
///
/// 所有能力本地运行；天气/趋势为本地占位（隐私开关默认仅离线）。
class VoiceHomeScreen extends ConsumerStatefulWidget {
  const VoiceHomeScreen({super.key});

  @override
  ConsumerState<VoiceHomeScreen> createState() => _VoiceHomeScreenState();
}

class _VoiceHomeScreenState extends ConsumerState<VoiceHomeScreen> {
  /// 当前展示的推荐套索引（语音「换一套」切换）。
  int _selected = 0;

  /// 分享导入结果订阅（华为鸿蒙「分享 GGUF」入口）。
  StreamSubscription<SharedImportResult>? _sharedSub;

  /// 文本输入框是否展开（兜底：离线模型未下载 / 系统识别不可用时打字输入）。
  bool _textExpanded = false;

  /// 文本输入控制器（打字提交指令，语音识别不可用时的兜底通道）。
  final TextEditingController _textController = TextEditingController();

  /// 是否开启「语音唤醒」模式（前台 KWS 监听唤醒词，免提手）。
  bool _wakeMode = false;

  /// 是否正在监听唤醒词（KWS 录音中）。
  bool _kwsListening = false;

  /// 唤醒后免提手聆听的超时计时器（到点自动停止聆听、回到 KWS 待命）。
  Timer? _wakeListenTimer;

  @override
  void initState() {
    super.initState();
    // 预热 TTS（中文 / 语速等），**不申请任何权限**：保证首次点击播报
    // 立即发声，修复真机「语音播报不工作」（此前 TTS 未配置语言直接 speak）。
    Future<void>(() => VoiceService.instance.ensureTtsReady());
    // 首次使用引导：未完成则进入语音引导页。
    Future<void>(() async {
      final bool onboarded = await VoicePrefs.isOnboarded();
      if (!onboarded && mounted) {
        context.pushReplacement('/onboarding');
      }
    });
    // 启动后台扫描手机中已下载的模型（P0-5：发现即提示加载，零网络）。
    Future<void>(() async {
      try {
        final List<ScannedModelFile> found =
            await ModelScanService.instance.scanForModels();
        if (mounted) ref.read(discoveredModelsProvider.notifier).state = found;
      } catch (_) {
        // 扫描失败（无权限等）静默降级，不阻塞首页。
      }
    });
    // 分享导入桥接：初始化并订阅「系统分享 GGUF」的导入结果（华为鸿蒙入口）。
    SharedModelImportService.instance.init();
    _sharedSub = SharedModelImportService.instance.onImported
        .listen(_onSharedImported);
  }

  /// 处理系统分享导入的模型：提示结果并重新扫描，使发现列表刷新。
  void _onSharedImported(SharedImportResult r) {
    if (!mounted) return;
    if (r.success) {
      _toast('已通过分享导入：${r.fileName}');
      _rescanModels();
    } else {
      _toast('导入失败：${r.fileName}（${r.message}）');
    }
  }

  /// 重新扫描本地模型，刷新发现列表（分享导入后让新模型可见）。
  Future<void> _rescanModels() async {
    try {
      final List<ScannedModelFile> found =
          await ModelScanService.instance.scanForModels();
      if (mounted) ref.read(discoveredModelsProvider.notifier).state = found;
    } catch (_) {
      // 扫描失败静默降级。
    }
  }

  // ==================== 语音指令处理 ====================

  @override
  void dispose() {
    _sharedSub?.cancel();
    _textController.dispose();
    _wakeListenTimer?.cancel();
    // 退出页面时停止 KWS 唤醒监听，避免录音资源泄漏（fire-and-forget）。
    SherpaKwsService.instance.stop();
    super.dispose();
  }

  /// POSE 语音指令分发（POSE 功能最后的收口）：在推荐类解析**之前**调用。
  ///
  /// 命中则驱动全局 [poseSwitcherProvider]（与试穿预览页**共用同一实例**，
  /// 否则会出现「语音改了另一个对象」的幽灵状态），否则返回 false 交给后续解析。
  /// 支持：换个姿势 / 换个显瘦的姿势 / 别动了 / 继续。
  bool _tryPoseVoice(String text) {
    final PoseVoiceIntent intent = parsePoseVoiceCommand(text);
    if (intent == PoseVoiceIntent.none) return false;
    final PoseAutoSwitcher switcher = ref.read(poseSwitcherProvider);
    // 若切换器尚未被试穿页初始化（用户从首页直接说），先按全量 POSE 初始化，
    // 保证语音指令在任何入口都有效。
    if (switcher.currentId.isEmpty) {
      switcher.setRanked(
        <String>[for (final PoseTemplate p in kPoseTemplates) p.id],
      );
    }
    switch (intent) {
      case PoseVoiceIntent.next:
        switcher.next();
      case PoseVoiceIntent.slimming:
        // 跳到身材匹配度最高的 POSE：按用户体型标签查各 POSE 的 body 亲和表。
        final UserProfile? profile = ref.read(userProvider).value;
        final String shape = BodyShape.bodyShapeLabel(
          bust: profile?.bust,
          waist: profile?.waist,
          hip: profile?.hip,
        );
        String bestId = '';
        double best = -1;
        for (final PoseTemplate p in kPoseTemplates) {
          final double v = p.body[shape] ?? 0;
          if (v > best) {
            best = v;
            bestId = p.id;
          }
        }
        if (bestId.isNotEmpty) {
          switcher.jumpTo(bestId);
        } else {
          switcher.next();
        }
      case PoseVoiceIntent.stop:
        switcher.stopAuto();
      case PoseVoiceIntent.resume:
        switcher.resumeNow();
      case PoseVoiceIntent.none:
        return false;
    }
    _speak(poseVoiceFeedback(intent, poseName: switcher.state.currentName));
    return true;
  }

  Future<void> _handleFinalText(String text) async {
    if (text.isEmpty) return;
    // 记录用户对话（对话历史：语音/打字统一在此汇聚）。
    unawaited(ConversationService.instance.recordUser(text));
    // 仅当首页为当前顶层路由时消费语音指令：被位置指引等子页面覆盖时
    // 交由子页面处理，避免「衬衫在哪」等指令被首页抢走。
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final VoiceNotifier voice = ref.read(voiceProvider.notifier);
    voice.consumeFinalText();

    // 0) POSE 语音指令（必须在推荐类解析**之前**，否则「换」会被推荐流程吃掉）。
    if (_tryPoseVoice(text)) return;

    // 0') 语音退出：唤醒模式下说「退出/再见/关闭语音」退出唤醒（免提手结束）。
    if (_tryExitWakeCommand(text)) return;

    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    final List<Outfit> outfits =
        ref.read(recommendationProvider).value ?? const <Outfit>[];

    // 1) 导航类指令（无需推荐）。
    if (_tryNavigate(text)) return;

    // 1') 整理衣服类指令（位置管理，语音优先）。
    if (await _tryMaintenanceCommand(text, wardrobe)) return;

    // 1'') 护理语音（「这件怎么洗 / 毛衣怎么洗」）。必须在统一指令表之前：
    // 含「这件」的护理指令会被 itemCommand 的意图词吃掉而误入替换流程。
    if (await _tryCareVoice(text)) return;

    // 2~5) 统一指令表（与试衣镜两端零差异解析）。
    final VoiceCommand cmd = parseVoiceCommand(text);
    switch (cmd.intent) {
      case VoiceIntent.confirm:
        _confirmOutfit(outfits);
        return;
      case VoiceIntent.changeOutfit:
        _refreshRecommendation();
        return;
      case VoiceIntent.itemCommand:
        if (outfits.isNotEmpty) {
          final WardrobeItem? target = VoiceNotifier.resolveItemCommand(
            text,
            outfits: outfits,
            wardrobe: wardrobe,
          );
          if (target != null) {
            _replaceItemInCurrent(target);
            return;
          }
        }
        // 单品指令未命中单品：回退为推荐意图。
        _recommendByText(text);
        return;
      case VoiceIntent.navigate:
        // 已由 _tryNavigate 处理，此处兜底（新关键词）。
        _tryNavigate(text);
        return;
      case VoiceIntent.recommend:
        _recommendByText(text);
        return;
      case VoiceIntent.none:
        // 未识别：回退为推荐意图（宽松兜底）。
        _recommendByText(text);
        return;
    }
  }

  // -------- 护理语音（「这件怎么洗」） --------

  /// 护理语音分发：返回是否命中。
  ///
  /// - 点名材质 / 品类（如「毛衣怎么洗」）→ 直接播报该材质护理要点；
  /// - 未点名（如「这件怎么洗」）→ 播报洗衣篮最近一件的建议；
  /// - 洗衣篮为空 → 播报通用洗护三原则并引导用户点名材质。
  Future<bool> _tryCareVoice(String text) async {
    final CareVoiceIntent intent = parseCareVoiceCommand(text);
    if (!intent.matched) return false;

    final CareKnowledgeService care = CareKnowledgeService.instance;
    await care.ensureLoaded();

    // 1) 用户点名材质 / 品类 → 直接匹配知识库播报。
    if (intent.materialHint.isNotEmpty) {
      final List<CareMaterialEntry> hits = CareKnowledgeService.matchMaterials(
        care.data.materials,
        intent.materialHint,
      );
      if (hits.isNotEmpty) {
        _speak(_careSpeech(hits.first, topicLabel: intent.materialHint));
        return true;
      }
    }

    // 2) 未点名 → 洗衣篮最近一件（「这件」最常指准备洗的衣服）。
    final List<(WardrobeItem, String)> pending =
        await LocationService.instance.pendingLaundryItems();
    if (pending.isNotEmpty) {
      final WardrobeItem it = pending.first.$1;
      final List<CareMaterialEntry> hits =
          CareKnowledgeService.matchMaterials(care.data.materials, it.material);
      final String name = it.name.isEmpty ? '这件衣物' : it.name;
      if (hits.isNotEmpty) {
        _speak('洗衣篮里的$name：${_careSpeech(hits.first)}');
      } else {
        _speak('洗衣篮里的$name还没有材质信息，编辑时补上材质，'
            '或直接告诉我，比如「毛衣怎么洗」。');
      }
      return true;
    }

    // 3) 兜底：通用洗护三原则 + 引导点名材质。
    _speak('没有指定衣物时，记住三点：深浅色分开洗，水温不超四十度，'
        '彻底晾干再收纳。也可以说「毛衣怎么洗」，我告诉你具体洗法。');
    return true;
  }

  /// 把一条材质知识压缩成适合 TTS 播报的短句（要点各取前 1~2 条）。
  String _careSpeech(CareMaterialEntry m, {String? topicLabel}) {
    final String head = (topicLabel == null || topicLabel.isEmpty)
        ? '${m.label}衣物'
        : topicLabel;
    final String wash = m.wash.take(2).join('；');
    final String dry = m.dry.take(1).join();
    final String warn = m.warn.take(1).join();
    final String freq =
        m.washFrequency.isEmpty ? '' : '${m.washFrequency}。';
    return '$head的洗护要点：洗涤，$wash。晾晒，$dry。'
        '${warn.isEmpty ? '' : '注意，$warn。'}$freq';
  }

  /// 导航指令：衣橱 / 设置 / 档案 / 录入。返回是否命中。
  // -------- 语音唤醒（前台 KWS + 语音退出） --------

  /// 是否命中语音退出命令（唤醒模式下「退出/再见/关闭语音」）。
  bool _tryExitWakeCommand(String text) {
    if (!_wakeMode) return false;
    if (text.contains('退出') ||
        text.contains('再见') ||
        text.contains('关闭语音') ||
        text.contains('停止聆听') ||
        text.contains('退出唤醒')) {
      _exitWakeMode();
      _speak('已退出语音唤醒模式。');
      return true;
    }
    return false;
  }

  /// 开关语音唤醒模式。
  Future<void> _toggleWakeMode() async {
    if (_wakeMode) {
      await _exitWakeMode();
      _speak('已退出语音唤醒模式。');
      return;
    }
    setState(() => _wakeMode = true);
    await _startKwsListening();
  }

  /// 加载 KWS 模型并开始前台唤醒监听。
  Future<void> _startKwsListening() async {
    final String? dir = await SherpaKwsService.modelDirectory();
    if (dir == null) {
      if (mounted) setState(() => _wakeMode = false);
      _speak('语音唤醒需要先下载「唤醒模型」，请到「模型管理」下载后重试。');
      return;
    }
    final SherpaKwsService kws = SherpaKwsService.instance;
    if (!kws.isModelLoaded && !kws.loadModel(dir)) {
      if (mounted) setState(() => _wakeMode = false);
      _speak('唤醒模型加载失败，请重新下载唤醒模型。');
      return;
    }
    final bool ok = await kws.startListening(onWake: _onWake);
    if (!mounted) return;
    if (ok) {
      setState(() => _kwsListening = true);
      _speak('已开启语音唤醒，说「小衣小衣」呼叫我，说「退出」结束。');
    } else {
      setState(() => _wakeMode = false);
      _speak('唤醒监听启动失败，请检查麦克风权限后重试。');
    }
  }

  /// 命中唤醒词：停止 KWS，进入免提手聆听（超时自动结束回 KWS 待命）。
  void _onWake(String keyword) async {
    await SherpaKwsService.instance.stop();
    if (mounted) setState(() => _kwsListening = false);
    // 只用字幕提示，不 TTS 播报（避免 speaking 状态打断即将开始的聆听）。
    ref.read(voiceProvider.notifier).showReply('我在，请说。');
    await ref.read(voiceProvider.notifier).startListening();
    _wakeListenTimer?.cancel();
    _wakeListenTimer = Timer(const Duration(seconds: 8), () async {
      if (!mounted) return;
      await ref.read(voiceProvider.notifier).stopListening();
      // 处理完指令后回到 KWS 待命（除非已退出唤醒模式）。
      if (_wakeMode && !_kwsListening) {
        await _startKwsListening();
      }
    });
  }

  /// 退出唤醒模式：停止 KWS 与聆听，回到待机。
  Future<void> _exitWakeMode() async {
    _wakeListenTimer?.cancel();
    _wakeListenTimer = null;
    await SherpaKwsService.instance.stop();
    await ref.read(voiceProvider.notifier).cancelListening();
    if (mounted) {
      setState(() {
        _wakeMode = false;
        _kwsListening = false;
      });
    }
  }

  bool _tryNavigate(String text) {
    if (text.contains('帮我录入') ||
        text.contains('录衣服') ||
        text.contains('添加衣服') ||
        text.contains('录一件')) {
      context.push('/voice-capture');
      _speak('好的，我们来录一件新衣服。请说衣服的样子，比如“白色T恤”。');
      return true;
    }
    if (text.contains('打开衣橱') ||
        text.contains('看看衣橱') ||
        text.contains('衣橱')) {
      context.push('/wardrobe');
      return true;
    }
    if (text.contains('设置') || text.contains('打开设置')) {
      context.push('/settings');
      return true;
    }
    if (text.contains('档案') || text.contains('我的资料')) {
      context.push('/profile');
      return true;
    }
    if (text.contains('整理') ||
        text.contains('打开整理') ||
        text.contains('待整理') ||
        text.contains('归位列表') ||
        // 主界面临时位置入口（语音导航直达整理页的临时位置列表）；
        // 排除疑问句式（「临时位置里有什么」→ 生命周期查询，见 _tryMaintenanceCommand）。
        ((text.contains('临时位置') ||
              text.contains('临时放的') ||
              text.contains('随手放')) &&
            !text.contains('什么') &&
            !text.contains('哪些') &&
            !text.contains('在哪'))) {
      context.push('/organize');
      _speak('已打开整理页，可以看到待整理和临时放置的衣物。');
      return true;
    }
    return false;
  }

  // ==================== 整理衣服（位置管理）语音指令 ====================

  /// 衣橱生命周期管理专用指令分发（见 [parseLifecycleCommand]）。
  ///
  /// 覆盖：临时位置查询、「全部放回衣柜 / 全部归位」、按品类归位
  /// （外衣挂起来 / 内衣放抽屉 / 裤子叠起来）、洗衣晾晒状态流转
  /// （今天穿的都洗了 → washing；晾起来 → drying；晾干收起来 → clean）。
  /// 命中返回 true（已消费）。全部本地处理，零网络。
  Future<bool> _handleLifecycleCommand(
    String text,
    List<WardrobeItem> wardrobe,
  ) async {
    final LocationService svc = LocationService.instance;
    final LifecycleParseResult r = parseLifecycleCommand(text);
    switch (r.intent) {
      case LifecycleIntent.listTemporary:
        final List<(WardrobeItem, TemporaryLocation)> pending =
            await TemporaryLocationService.instance.pendingItems();
        if (pending.isEmpty) {
          _speak('当前没有临时放置的衣物');
        } else {
          final List<String> parts = pending
              .take(5)
              .map(((WardrobeItem, TemporaryLocation) e) {
                final WardrobeItem it = e.$1;
                final TemporaryLocation rec = e.$2;
                return '${it.name.isEmpty ? '这件' : it.name}在'
                    '${rec.tempLocationName}，已放${_durationLabel(rec.createdAt)}';
              })
              .toList();
          final String suffix =
              pending.length > 5 ? '，还有 ${pending.length - 5} 件' : '';
          _speak(parts.join('；') + suffix);
        }
        return true;

      case LifecycleIntent.restoreAll:
        final int n = await _restoreAllToWardrobe(wardrobe);
        _speak(n == 0 ? '没有需要放回的衣物' : '已把 $n 件衣物放回原位置');
        ref.invalidate(wardrobeProvider);
        return true;

      case LifecycleIntent.categoryAssign:
        // 复合指令（「外衣挂起来，内衣放抽屉」）逐句兑现，避免只处理首句。
        return await _assignByCategoryAll(text, wardrobe);

      case LifecycleIntent.toWashing:
        // 发起洗涤：建洗衣批次并把今天穿过的衣物关联到该批次
        // （写 batch_id + status=洗涤中 + status_changed_at），打通洗衣批次联动。
        final List<WardrobeItem> washing = wardrobe
            .where((WardrobeItem it) =>
                it.isActive && it.status == kStatusWornToday)
            .toList();
        if (washing.isEmpty) {
          _speak('没有今天穿过的衣物需要洗');
          return true;
        }
        final String batchId =
            await DatabaseHelper.instance.startLaundryBatch(
          washing.map((WardrobeItem it) => it.id).toList(),
          note: '语音发起洗涤',
        );
        ref.invalidate(wardrobeProvider);
        _speak('已把 ${washing.length} 件穿过的衣物送去洗涤'
            '（批次 $batchId）');
        return true;

      case LifecycleIntent.toDrying:
        final int n = await svc.batchUpdateStatus(
          fromStatus: kStatusWashing,
          toStatus: kStatusDrying,
        );
        ref.invalidate(wardrobeProvider);
        _speak(n == 0 ? '没有洗涤中的衣物' : '已把 $n 件洗好的衣物晾起来');
        return true;

      case LifecycleIntent.dryToClean:
        final int n = await svc.batchUpdateStatus(
          fromStatus: kStatusDrying,
          toStatus: kStatusClean,
        );
        ref.invalidate(wardrobeProvider);
        _speak(n == 0 ? '没有晾干的衣物' : '已把 $n 件晾干的衣物收进衣橱');
        return true;

      case LifecycleIntent.none:
        return false;
    }
  }

  /// 临时位置已放置时长的可读描述（分钟/小时/天）。
  String _durationLabel(String createdAtIso) {
    final DateTime? created = DateTime.tryParse(createdAtIso);
    if (created == null) return '一段时间';
    final Duration d = DateTime.now().difference(created);
    if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes}分钟';
    if (d.inHours < 24) return '${d.inHours}小时';
    return '${d.inDays}天';
  }

  /// 全部放回衣柜：worn_today + 临时位置未归位的衣物恢复到原位置。
  ///
  /// 恢复规则：优先临时位置的 from_zone_id；否则最近一次**非临时**位置历史。
  /// 返回恢复的件数。
  Future<int> _restoreAllToWardrobe(List<WardrobeItem> wardrobe) async {
    final LocationService svc = LocationService.instance;
    final TemporaryLocationService tempSvc = TemporaryLocationService.instance;
    int moved = 0;
    for (final WardrobeItem it in wardrobe) {
      if (!it.isActive) continue;
      // 1) 临时位置未归位 → 按 from_zone_id 归位（写 temporary_return 历史）。
      final bool tempReturned = await tempSvc.returnByItemId(it.id);
      if (tempReturned) {
        moved++;
        continue;
      }
      // 2) worn_today → 恢复最近非临时位置并清状态。
      if (it.status == kStatusWornToday) {
        final bool restored = await svc.restoreFromTemporary(it);
        if (restored) {
          await DatabaseHelper.instance.updateItemFields(it.id, <String, Object?>{
            'status': kStatusClean,
            'status_changed_at': DateTime.now().toIso8601String(),
          });
          moved++;
        }
      }
    }
    return moved;
  }

  /// 按品类归位（**复合指令入口**）。
  ///
  /// 「外衣挂起来，内衣放抽屉」这类并列指令逐句兑现，避免只处理首句而丢弃
  /// 后续品类（旧实现只取首个命中，第二件衣物被静默忽略）。
  /// 分句后仍拿不到完整「品类 + 动作」时（如带空格的「外衣 挂起来」），
  /// 回退为整句解析，保持与单句指令一致的行为。
  Future<bool> _assignByCategoryAll(
    String text,
    List<WardrobeItem> wardrobe,
  ) async {
    List<LifecycleParseResult> clauses = parseLifecycleCommands(text)
        .where((LifecycleParseResult r) =>
            r.intent == LifecycleIntent.categoryAssign &&
            r.category != null &&
            r.zoneType != null)
        .toList();
    if (clauses.isEmpty) {
      clauses = <LifecycleParseResult>[parseLifecycleCommand(text)];
    }
    final List<String> spoken = <String>[];
    for (final LifecycleParseResult r in clauses) {
      final String? msg = await _assignByCategory(r, wardrobe);
      if (msg != null) spoken.add(msg);
    }
    if (spoken.isNotEmpty) _speak(spoken.join('；'));
    return true;
  }

  /// 按品类归位单句：「外衣挂起来」→ outer→rail（挂杆）；「内衣放抽屉」→
  /// top→drawer；「裤子叠起来」→ bottom→shelf。按 zone_type 匹配分区
  /// （复用 [findZoneByType]），无匹配分区时给出提示；目标分区存在则批量移动。
  ///
  /// 返回播报文本（由调用方统一播报，便于复合指令合并为一句），无需播报时返回 null。
  Future<String?> _assignByCategory(
    LifecycleParseResult r,
    List<WardrobeItem> wardrobe,
  ) async {
    final LocationService svc = LocationService.instance;
    final String? category = r.category;
    final String? zoneType = r.zoneType;
    if (category == null || zoneType == null) {
      return '没听清要归位的品类或位置，比如「外衣挂起来」「内衣放抽屉」';
    }
    // 找 zone_type 匹配的分区（跨全部家具）。
    final List<StorageFurniture> furnitures =
        ref.read(storageProvider).value ?? const <StorageFurniture>[];
    StorageZone? target;
    StorageFurniture? targetFurniture;
    for (final StorageFurniture f in furnitures) {
      final List<StorageZone> zones =
          await DatabaseHelper.instance.getZonesForFurniture(f.id);
      final StorageZone? z = findZoneByType(zones, zoneType);
      if (z != null) {
        target = z;
        targetFurniture = f;
        break;
      }
    }
    if (target == null || targetFurniture == null) {
      return '还没有${r.actionLabel ?? zoneType}分区，先到「我的家具」添加分区，'
          '或告诉我具体分区名';
    }
    final List<WardrobeItem> targets = wardrobe
        .where((WardrobeItem it) =>
            it.isActive &&
            it.status == kStatusClean &&
            categoryMatches(it, category))
        .toList();
    if (targets.isEmpty) {
      return '没有需要归位的${categoryChineseLabel(category)}';
    }
    final BulkMoveResult result = await svc.moveItems(
      targets,
      toZoneId: target.id,
      targetZoneName: target.zoneName,
      targetFurnitureName: targetFurniture.name,
      changeType: LocationChangeType.move,
      note: '语音按品类归位',
    );
    ref.invalidate(wardrobeProvider);
    return '已把 ${result.moved} 件${categoryChineseLabel(category)}归位到'
        '${targetFurniture.name}${target.zoneName}';
  }

  /// 整理衣服指令分发。命中返回 true（已消费）。
  ///
  /// 优先级（从高到低）：
  /// 1) 换季批量移动（把 X 季衣服收起来 / 拿出来）；
  /// 2) 「衣服洗好了」列出待洗衣 → 逐件归位；
  /// 3) 场景 E 临时位置（X 先放 Y / 把 X 放在沙发）→ TemporaryLocationService；
  /// 4) 场景 C 归位（带主体→指定单件；「归位了」→ 全部 worn_today + 临时位置）；
  /// 5) 放入洗衣篮（待洗衣）；
  /// 6) 重新整理衣柜（进入重新布置页）；
  /// 7) 场景 A/B/D 位置 / 状态 / 复刻 → MaintenanceHandler。
  Future<bool> _tryMaintenanceCommand(
    String text,
    List<WardrobeItem> wardrobe,
  ) async {
    final LocationService svc = LocationService.instance;

    // 0) 衣橱生命周期管理专用指令（临时位置查询 / 全部放回 / 按品类归位 /
    //    洗衣晾晒状态流转）。命中即消费，避免被「归位」「收起来」等通用词抢先。
    if (await _handleLifecycleCommand(text, wardrobe)) return true;

    // 1) 换季批量移动：把 X 季衣服收起来 / 拿出来。
    final String? season = _parseSeasonWord(text);
    if (season != null && (text.contains('收起来') || text.contains('拿出来'))) {
      final bool takeOut = text.contains('拿出来');
      final List<WardrobeItem> targets = wardrobe
          .where((WardrobeItem it) => it.isActive && it.season == season)
          .toList();
      if (targets.isEmpty) {
        _speak('衣橱里没有${seasonLabel(season)}衣物，换季整理完成了。');
        return true;
      }
      // 询问 / 选择目标位置（图片版选择器兜底：语音场景直接问用户）。
      //
      // 收纳：自动路由到「收纳箱 / 储物箱」类分区（按名称识别，见
      // [findSeasonalBoxZone]）；没有此类分区则按「临时收纳」记录，**不再弹
      // 分区选择器**——语音场景应一问即成，阻塞式选择器会打断整个语音流程。
      // 取出：需要明确落点，仍用选择器兜底。
      if (!takeOut) {
        final List<StorageFurniture> furnitures =
            ref.read(storageProvider).value ?? const <StorageFurniture>[];
        StorageZone? box;
        StorageFurniture? boxFurniture;
        for (final StorageFurniture f in furnitures) {
          final List<StorageZone> zones =
              await DatabaseHelper.instance.getZonesForFurniture(f.id);
          final StorageZone? z = findSeasonalBoxZone(zones);
          if (z != null) {
            box = z;
            boxFurniture = f;
            break;
          }
        }
        if (box != null && boxFurniture != null) {
          final BulkMoveResult r = await svc.moveItems(
            targets,
            toZoneId: box.id,
            targetZoneName: box.zoneName,
            targetFurnitureName: boxFurniture.name,
            changeType: LocationChangeType.seasonal,
            note: '换季收纳',
          );
          ref.invalidate(wardrobeProvider);
          _speak('已把 ${r.moved} 件${seasonLabel(season)}衣物收纳到'
              '${boxFurniture.name}${box.zoneName}。');
          return true;
        }
        final BulkMoveResult r = await svc.placeTemporaryBulk(
          targets,
          placeName: '收纳箱',
          note: '换季收纳',
        );
        ref.invalidate(wardrobeProvider);
        _speak('已把 ${r.moved} 件${seasonLabel(season)}衣物收进收纳箱，'
            '说「拿出来」可取回。');
        return true;
      }
      // 交互联动加固：await 之后控件可能已卸载，先用 mounted 兜底再碰 context。
      if (!mounted) {
        return true;
      }
      final (StorageFurniture, StorageZone)? target =
          await StorageZonePickerSheet.show(context, title: '取出到');
      if (target == null) {
        _speak('已取消换季整理。');
        return true;
      }
      final BulkMoveResult r = await svc.moveItems(
        targets,
        toZoneId: target.$2.id,
        targetZoneName: target.$2.zoneName,
        targetFurnitureName: target.$1.name,
        changeType: LocationChangeType.seasonal,
        note: '换季取出',
      );
      ref.invalidate(wardrobeProvider);
      _speak('已把 ${r.moved} 件${seasonLabel(season)}衣物取出到'
          '${target.$1.name}${target.$2.zoneName}。');
      return true;
    }

    // 2) 衣服洗好了：列出待洗衣 → 逐件归位（一次归位当前一件，说「X归位了」继续）。
    if (text.contains('洗好了') || text.contains('洗完')) {
      final List<(WardrobeItem, String)> pending = await svc.pendingLaundryItems();
      if (pending.isEmpty) {
        _speak('洗衣篮是空的，没有待归位的衣物。');
      } else {
        final String names = pending
            .take(5)
            .map(((WardrobeItem, String) e) =>
                e.$1.name.isEmpty ? '这件' : e.$1.name)
            .join('、');
        _speak('共有 ${pending.length} 件待洗衣，包括 $names。'
            '请逐件说「衬衫归位了」，全部归位后我再确认。');
      }
      return true;
    }

    // 3) 场景 E：临时位置（X 先放 Y / 把 X 放在沙发）→ 仅标注元数据 + 调度提醒，
    //    单品真实位置不变，归位即清除（可逆、零副作用）。
    if (_isTempPlace(text)) {
      final WardrobeItem? item = _resolveWardrobeItem(text, wardrobe);
      if (item != null) {
        final String place = _extractTemporaryPlace(text);
        if (place.isNotEmpty) {
          await TemporaryLocationService.instance.place(item, placeName: place);
          ref.invalidate(wardrobeProvider);
          _speak('已把${item.name.isEmpty ? '这件' : item.name}先放到$place，'
              '已设置归位提醒，说「归位了」可恢复。');
          return true;
        }
      }
    }

    // 4) 场景 C：归位（带主体 → 指定单件；「归位了」→ 全部待归位）。
    if (text.contains('归位')) {
      final bool ok = await _restoreByVoice(text, wardrobe);
      return ok;
    }

    // 5) 放入洗衣篮。
    if (text.contains('洗衣篮') || text.contains('待洗衣')) {
      final WardrobeItem? item = _resolveWardrobeItem(text, wardrobe);
      if (item == null) {
        _speak('没听清是哪件衣服，请再说一次，比如“蓝色衬衫放进洗衣篮”。');
      } else {
        await svc.addToLaundryBasket(item);
        ref.invalidate(wardrobeProvider);
        ref.invalidate(locationHistoryProvider(item.id));
        _speak('已把${item.name.isEmpty ? '这件' : item.name}放进洗衣篮，'
            '洗好后对我说「衣服洗好了」。');
      }
      return true;
    }

    // 6) 重新整理衣柜：进入重新布置页（一键更新位置）。
    if (text.contains('重新整理') ||
        text.contains('重新布置') ||
        text.contains('重拍') ||
        text.contains('更新衣柜位置') ||
        text.contains('更新位置')) {
      final List<StorageFurniture> furniture = ref
              .read(storageProvider)
              .value ??
          const <StorageFurniture>[];
      if (furniture.isEmpty) {
        _speak('还没有添加家具照片，先去「我的家具」添加衣柜吧。');
      } else {
        if (!mounted) {
          return true;
        }
        context.push('/relayout', extra: furniture.first);
      }
      return true;
    }

    // 7) 场景 A/B/D：位置 / 状态 / 复刻 → 统一交给 MaintenanceHandler。
    //    过滤掉无衣物主体词的日常问句（如「今天穿什么」），避免误判为已穿。
    if (_hasMaintenanceKeyword(text) && _hasClothingWord(text)) {
      final String? msg = await MaintenanceHandler.handleMaintenance(
        text,
        db: DatabaseHelper.instance,
        speak: (String t) async => _speak(t),
      );
      // 命中即视为整理指令已消费（找不到单品时 Handler 内部已播报提示）。
      if (msg != null) {
        ref.invalidate(wardrobeProvider);
        final WardrobeItem? moved = _resolveWardrobeItem(text, wardrobe);
        if (moved != null) {
          ref.invalidate(locationHistoryProvider(moved.id));
        }
      }
      return true;
    }

    return false;
  }

  /// 是否为「临时位置」指令（场景 E）：显式「先放 / 放在 / 临时放 / 搁在」，
  /// 或「放 / 摆 / 搁」伴随常见临时位置名词（沙发、床上、阳台等）。
  bool _isTempPlace(String text) {
    if (text.contains('先放') ||
        text.contains('临时放') ||
        text.contains('放在') ||
        text.contains('搁在')) {
      return true;
    }
    const List<String> tempWords = <String>[
      '沙发', '床上', '阳台', '椅子上', '桌上', '地上', '飘窗',
      '晾衣架', '洗衣机旁', '门口',
    ];
    if ((text.contains('放') || text.contains('摆') || text.contains('搁')) &&
        tempWords.any((String w) => text.contains(w))) {
      return true;
    }
    return false;
  }

  /// 是否含状态 / 移动 / 复刻的触发关键词（供场景 A/B/D 路由判断）。
  bool _hasMaintenanceKeyword(String text) {
    const List<String> keywords = <String>[
      '删掉', '删除', '扔了', '扔掉',
      '损坏', '坏了', '破了', '丢了', '丢失',
      '捐了', '捐掉', '捐赠', '送人', '送给',
      '洗了', '清洗', '洗干净',
      '穿了', '今天穿', '穿过了',
      '复制', '再建一件', '再来一件', '复刻',
      '移到', '挪到', '放到', '搬到', '挂到', '收到', '放进',
    ];
    return keywords.any((String w) => text.contains(w));
  }

  /// 是否含可识别的衣物主体词（颜色 / 品类 / 子分类），用于避免把「今天穿什么」
  /// 等问句误判为「今日已穿」。
  bool _hasClothingWord(String text) {
    for (final Map<String, String> subs in kSubcategoryMap.values) {
      for (final String label in subs.values) {
        if (text.contains(label)) return true;
      }
    }
    const List<String> catWords = <String>[
      '上衣', '上装', 'T恤', '衬衫', '毛衣', '卫衣', '外套', '大衣',
      '裤子', '牛仔裤', '裙子', '鞋', '运动鞋', '皮鞋', '靴子',
      '配饰', '包', '帽子', '围巾', '腰带',
    ];
    return catWords.any((String w) => text.contains(w));
  }

  /// 解析季节词（春夏秋冬/换季）；未命中返回 null。
  String? _parseSeasonWord(String text) {
    if (text.contains('冬') || text.contains('冬天')) return 'winter';
    if (text.contains('夏') || text.contains('夏天')) return 'summer';
    if (text.contains('春') || text.contains('春天')) return 'spring';
    if (text.contains('秋') || text.contains('秋天')) return 'autumn';
    return null;
  }

  /// 从语音文本解析单品（颜色 + 品类名优先，其次名称 contains）。
  WardrobeItem? _resolveWardrobeItem(String text, List<WardrobeItem> wardrobe) {
    if (wardrobe.isEmpty) return null;
    // 1) 颜色 + 子分类精确匹配。
    String? color;
    for (final String c in kColorMap.keys) {
      if (text.contains(c)) {
        color = c;
        break;
      }
    }
    // 2) 品类词。
    String? subWord;
    for (final MapEntry<String, Map<String, String>> cat in kSubcategoryMap.entries) {
      for (final MapEntry<String, String> sub in cat.value.entries) {
        if (text.contains(sub.value)) {
          subWord = sub.value;
          break;
        }
      }
      if (subWord != null) break;
    }
    if (color != null && subWord != null) {
      for (final WardrobeItem it in wardrobe) {
        if (it.color == color && it.name.contains(subWord)) return it;
      }
      for (final WardrobeItem it in wardrobe) {
        if (it.color == color) return it;
      }
    }
    if (subWord != null) {
      for (final WardrobeItem it in wardrobe) {
        if (it.name.contains(subWord)) return it;
      }
    }
    return null;
  }

  /// 提取临时位置名（去掉动作词后取剩余片段，如「沙发」）。
  String _extractTemporaryPlace(String text) {
    String t = text
        .replaceAll('把', '')
        .replaceAll('这件', '')
        .replaceAll('这个', '')
        .replaceAll('先', ' ')
        .replaceAll('临时', ' ')
        .replaceAll('搁', ' ')
        .replaceAll('放', ' ')
        .replaceAll('到', ' ')
        .replaceAll('摆', ' ')
        .replaceAll('在', ' ')
        .replaceAll('归位', '');
    final String color = _firstColorWord(t);
    t = t.replaceAll(color, '');
    final String sub = _firstSubWord(t);
    t = t.replaceAll(sub, '');
    t = t.replaceAll(RegExp(r'\s+'), '').trim();
    // 兜底常见位置词。
    if (t.isEmpty) {
      for (final String w in const <String>[
        '沙发', '床上', '阳台', '椅子上', '洗衣机', '桌上', '地上', '飘窗', '晾衣架',
      ]) {
        if (text.contains(w)) return w;
      }
    }
    return t;
  }

  String _firstColorWord(String t) {
    for (final String c in kColorMap.keys) {
      if (t.contains(c)) return c;
    }
    return '';
  }

  String _firstSubWord(String t) {
    for (final MapEntry<String, Map<String, String>> cat in kSubcategoryMap.entries) {
      for (final MapEntry<String, String> sub in cat.value.entries) {
        if (t.contains(sub.value)) return sub.value;
      }
    }
    return '';
  }

  /// 语音归位：带主体（「衬衫归位了」）→ 指定单品；「归位了」→ 全部待归位。
  /// 覆盖场景 C 三类待归位：worn_today（重置 clean）、临时位置（标记已归位 +
  /// 取消通知）、旧机制洗衣篮/临时（LocationService 兼容）。返回是否消费指令。
  Future<bool> _restoreByVoice(
    String text,
    List<WardrobeItem> wardrobe,
  ) async {
    final LocationService svc = LocationService.instance;
    final WardrobeItem? item = _resolveWardrobeItem(text, wardrobe);
    if (item != null) {
      bool did = false;
      // 今日已穿 → 重置为干净（清空待整理状态）。
      if (item.status == kStatusWornToday) {
        await OrganizeService.instance.returnWornItem(item.id);
        did = true;
      }
      // 临时位置 → 标记已归位 + 取消通知。
      if (await TemporaryLocationService.instance.returnByItemId(item.id)) {
        did = true;
      }
      // 旧机制（location_history 临时 / 洗衣篮）兼容恢复。
      if (await svc.restoreFromTemporary(item)) did = true;
      ref.invalidate(wardrobeProvider);
      if (did) {
        _speak('已把${item.name.isEmpty ? '这件' : item.name}归位。');
      } else {
        _speak('${item.name.isEmpty ? '这件' : item.name}没有需要归位的记录。');
      }
      return true;
    }
    // 无主体：「归位了」→ 全部 worn_today + 临时位置 + 旧机制待归位。
    if (text.contains('归位')) {
      final OrganizeReturnResult r = await OrganizeService.instance.returnAll();
      final List<(WardrobeItem, String)> legacy = <(WardrobeItem, String)>[
        ...await svc.pendingTemporaryItems(),
        ...await svc.pendingLaundryItems(),
      ];
      int legacyOk = 0;
      final Set<String> seen = <String>{};
      for (final (WardrobeItem it, String _) in legacy) {
        if (!seen.add(it.id)) continue;
        if (await svc.restoreFromTemporary(it)) legacyOk++;
      }
      ref.invalidate(wardrobeProvider);
      final int total = r.total + legacyOk;
      if (total == 0) {
        _speak('没有需要归位的衣物。');
      } else {
        _speak('已归位 $total 件衣物。');
      }
      return true;
    }
    return false;
  }

  /// 确认当前套：接受反馈 + 进入位置指引。
  void _confirmOutfit(List<Outfit> outfits) {
    if (outfits.isEmpty) {
      _speak('还没有推荐，先对我说“今天穿什么”吧。');
      return;
    }
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
    // 个性化：接受反馈。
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
    context.push('/location', extra: outfit);
  }

  /// 换一套：重新生成并播报新结果。
  Future<void> _refreshRecommendation() async {
    final RecommendationNotifier n = ref.read(recommendationProvider.notifier);
    if (ref.read(recommendationProvider).value?.isEmpty ?? true) {
      _speak('还没有推荐，先对我说“今天穿什么”吧。');
      return;
    }
    // 个性化：拒绝当前推荐（弱反馈）。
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
    _speakCurrent();
  }

  /// 替换当前套中的单品（如「换成牛仔裤」）。
  void _replaceItemInCurrent(WardrobeItem target) {
    final List<Outfit> outfits =
        ref.read(recommendationProvider).value ?? const <Outfit>[];
    if (outfits.isEmpty) return;
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];

    // 找到当前套中与目标同品类的那件 → 替换。
    WardrobeItem? oldItem;
    for (final OutfitItem e in outfit.validItems) {
      final WardrobeItem? it = e.item;
      if (it != null && it.category == target.category) {
        oldItem = it;
        break;
      }
    }
    if (oldItem == null || oldItem.id == target.id) {
      _speak('当前这套里没有可以替换的同品类单品。');
      return;
    }
    // 个性化：旧负新正。
    PersonalizationService.instance.recordReplace(
      oldItem,
      target,
      ref.read(recommendationProvider.notifier).lastOccasion,
    );
    ref.read(recommendationProvider.notifier).replaceItem(
          outfit.id,
          oldItem.id,
          target,
        );
    setState(() {});
    _speak('已换成${target.name.isEmpty ? '同品类单品' : target.name}。');
  }

  /// 按文本推荐（今天穿什么 / 场合词）。
  Future<void> _recommendByText(String text) async {
    final UserProfile profile =
        ref.read(userProvider).value ?? UserProfile.initial();
    final List<WardrobeItem> wardrobe =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    if (wardrobe.isEmpty) {
      // 衣橱空：引导看趋势灵感 + 录入衣服（趋势灵感区在空态常驻展示）。
      _speak('衣橱还空着，先看看本周流行趋势吧；想录入衣服，对我说「帮我录入衣服」。');
      return;
    }
    // 即时反馈：让用户明确「指令已收到、正在搭配」，而非点了发送像没反应。
    // （推荐可能因 LLM 加载/推理耗时较长，此处先给确认字幕。）
    _speak('好的，正在为你搭配…');
    final RecommendationNotifier n = ref.read(recommendationProvider.notifier);
    // 模型未加载：语音友好提示（内部懒加载，进度条由面板展示）。
    await n.recommend(
      RecommendationRequest(
        profile: profile,
        weather: await WeatherPrefs.getWeather(),
        occasion: _parseOccasion(text),
        wardrobe: wardrobe,
      ),
    );
    setState(() => _selected = 0);
    final AsyncValue<List<Outfit>> state = ref.read(recommendationProvider);
    if (state.hasError) {
      _speak('抱歉，暂时没能生成搭配，请再说一次。');
    } else if (state.value?.isNotEmpty ?? false) {
      _speakCurrent();
    }
  }

  /// 从文本解析场合关键词（默认日常）。
  String _parseOccasion(String text) {
    if (text.contains('运动') || text.contains('健身') || text.contains('跑步')) {
      return '运动';
    }
    if (text.contains('约会') || text.contains('聚会') || text.contains('相亲')) {
      return '约会';
    }
    if (text.contains('旅行') || text.contains('出游')) return '旅行';
    if (text.contains('居家')) return '居家';
    if (text.contains('正式') || text.contains('婚礼') || text.contains('上班')) {
      return '正式';
    }
    if (text.contains('通勤')) return '通勤';
    return '日常';
  }

  // ==================== 播报 ====================

  /// TTS 播报（受「推荐播报」开关控制）+ **始终显示回复字幕**。
  ///
  /// ⚠️ 视觉兜底（2026-09-29「点发送不发送」根因）：华为/鸿蒙系统 TTS
  /// 无声时，若只靠播报反馈，用户会误以为「点发送没反应」。因此无论
  /// TTS 开关与声音如何，都先 [showReply] 显示文字字幕；播报仅在开关
  /// 开启时进行。
  void _speak(String text) {
    if (text.isEmpty) return;
    // 记录 App 回复（对话历史：App 回复统一出口）。
    unawaited(ConversationService.instance.recordAssistant(text));
    // 始终显示回复字幕（视觉兜底，无声也能看到 App 的回复内容）。
    ref.read(voiceProvider.notifier).showReply(text);
    // 开关异步读取后决定是否播报；为体验默认播报。
    Future<void>(() async {
      final bool enabled = await VoicePrefs.ttsReplyEnabled();
      if (enabled) {
        ref.read(voiceProvider.notifier).speakAndUpdate(text);
      }
    });
  }

  /// 播报当前第一套（推荐完成后的语音优先呈现）。
  void _speakCurrent() {
    final List<Outfit> outfits =
        ref.read(recommendationProvider).value ?? const <Outfit>[];
    if (outfits.isEmpty) return;
    final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
    final String base = outfit.voiceText.isNotEmpty
        ? outfit.voiceText
        : outfit.reason;
    // AI 以用户设定的称呼开场（默认『小主』）。
    final UserProfile? profile = ref.read(userProvider).value;
    final String content =
        profile == null ? base : profile.speakWithAppellation(base);
    _speak('$content。共有${outfits.length}套，说“换一套”可以切换，说“就这套”确认。');
  }

  // ==================== 构建 ====================

  @override
  Widget build(BuildContext context) {
    // 监听最终文本（语音指令）与错误（错误语音化）。
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleFinalText(next),
    );
    ref.listen<VoiceState>(voiceProvider, _handleVoiceError);

    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<Outfit>> reco = ref.watch(recommendationProvider);
    final VoiceState voice = ref.watch(voiceProvider);

    // 布局迁就试衣镜基准：底部语音区按屏高 15% 分区，中央效果图占剩余
    // （约 60% 屏高），状态栏约 5%。缩放由 StyleScale 统一换算，
    // 保证与试衣镜视觉层级一致（「以试衣镜为基准」§3.1 布局分区）。
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double voiceH =
                constraints.maxHeight * StyleScale.kVoiceAreaRatio;
            return Column(
              children: <Widget>[
                // 顶部状态栏：天气 + 温度 + 标题 + 设置（约 5%）。
                _buildStatusBar(theme),
                // 主界面「临时位置」入口：有未归位临时物品时显示角标条。
                _buildTempEntry(theme),
                // 本地模型发现提示条：扫描到已下载模型时显示，点击即加载。
                _buildModelDiscoveryBar(theme),
                // 模型未加载提示条：点击跳转模型管理页下载 / 启用。
                _buildModelMissingBanner(theme),
                // 中央：推荐效果图 / 空态引导（约 60%）。
                Expanded(
                  child: _buildMainArea(theme, reco, voice),
                ),
                // 回复字幕条：App 每次回复的文字（TTS 无声时的视觉兜底，
                // 2026-09-29「点发送不发送」修复）。有回复才占位显示。
                _buildReplySubtitle(theme, voice),
                // 底部：可折叠文本输入 + 极简语音输入（仅麦克风，约 15%）。
                SizedBox(
                  height: _textExpanded ? voiceH + 64 : voiceH,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      // 可折叠文本输入框（打字提交指令，语音不可用时的兜底）。
                      if (_textExpanded)
                        _buildTextInputRow(theme),
                      // 麦克风 + 键盘切换。
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          const Expanded(
                            child: VoiceInputBar(
                              showTextField: false,
                              centerMic: true,
                            ),
                          ),
                          AppIconButton(
                            tooltip: _textExpanded ? '收起键盘' : '打字输入',
                            icon: _textExpanded
                                ? Icons.keyboard_hide
                                : Icons.keyboard_outlined,
                            color: theme.colorScheme.onSurfaceVariant,
                            logName: '切换打字输入',
                            onPressed: () => setState(
                              () => _textExpanded = !_textExpanded,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _handleVoiceError(VoiceState? prev, VoiceState next) {
    if (next.error == null || next.error == prev?.error) return;
    // 错误语音化：识别失败 / 权限拒绝等 → TTS 友好提示。
    if (next.error!.contains('麦克风')) {
      _speak('需要麦克风权限才能使用语音，请在系统设置中开启。');
    } else {
      _speak('我没听清，请再说一遍。');
    }
  }

  /// 可折叠文本输入行（打字提交指令，语音识别不可用时的兜底通道）。
  Widget _buildTextInputRow(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _textController,
              // 展开即聚焦：真机上手点「打字输入」后若未聚焦，用户直接打字会
              // 落到别处，_textController 始终为空 → 发送空文本（「发不出去」）。
              autofocus: true,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _submitTextInput(),
              decoration: InputDecoration(
                hintText: '打字输入指令（如「今天穿什么」）',
                isDense: true,
                filled: true,
                fillColor: theme.colorScheme.surfaceContainerHighest,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: '发送',
            onPressed: _submitTextInput,
            icon: const Icon(Icons.send),
          ),
        ],
      ),
    );
  }

  /// 提交文本输入（经 voiceProvider 统一走指令解析，与语音一致）。
  void _submitTextInput() {
    final String text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    ref.read(voiceProvider.notifier).submitText(text);
  }

  /// 主界面「临时位置」入口：存在未归位临时物品时显示可点击角标条，
  /// 点击进入整理页（临时位置列表）。无则收起（SizedBox.shrink）。
  Widget _buildTempEntry(ThemeData theme) {
    return FutureBuilder<List<(WardrobeItem, TemporaryLocation)>>(
      future: TemporaryLocationService.instance.pendingItems(),
      builder: (BuildContext context,
          AsyncSnapshot<List<(WardrobeItem, TemporaryLocation)>> snap) {
        final int n = snap.data?.length ?? 0;
        if (n == 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Material(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          child: AppTapArea(
            semanticLabel: '临时位置待归位',
            logName: '临时位置入口',
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () => context.push('/organize'),
            child: Row(
              children: <Widget>[
                Icon(Icons.inventory_2_outlined,
                    size: 18, color: theme.colorScheme.onSecondaryContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '临时位置 · $n 件待归位',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right,
                    size: 18, color: theme.colorScheme.onSecondaryContainer),
              ],
            ),
          ),
        ),
      );
    },
  );
}

  /// 本地模型发现提示条：扫描到已下载的模型文件时展示，点击即加载并生效
  /// （推荐引擎随后自动走大模型）。零网络。
  Widget _buildModelDiscoveryBar(ThemeData theme) {
    final List<ScannedModelFile> found = ref.watch(discoveredModelsProvider);
    if (found.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
        child: AppTapArea(
          semanticLabel: '加载发现的模型',
          logName: '模型发现条',
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: () {
            ScannedModelFile? target;
            for (final ScannedModelFile x in found) {
              if (!x.loaded) {
                target = x;
                break;
              }
            }
            if (target != null) _loadDiscovered(target);
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(Icons.file_download_done_outlined,
                      size: 18, color: theme.colorScheme.onSecondaryContainer),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('发现已下载的模型，点击加载',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSecondaryContainer,
                        )),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
              const SizedBox(height: 8),
              for (final ScannedModelFile m in found)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${m.fileName} · ${m.sizeLabel}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSecondaryContainer,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      m.loaded
                          ? Text('已加载',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ))
                          : AppButton.compact(
                              label: '加载',
                              logName: '加载发现的模型',
                              variant: AppButtonVariant.text,
                              onPressedAsync: () => _loadDiscovered(m),
                            ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 主界面「模型未加载」提示条（任务 8）：AI 模型未激活时显示，
  /// 点击跳转模型管理页下载 / 启用，避免用户误以为推荐能力缺失。
  ///
  /// 判定以 [LocalLlm.instance.isLoaded] 为准：未加载即推荐引擎在走规则引擎兜底，
  /// 此时提示「点击下载」与事实一致（下载并启用后即切真实 LLM）。
  Widget _buildModelMissingBanner(ThemeData theme) {
    // ⚠️ 订阅 ModelManager（ChangeNotifier）：真实 LLM 在 ensureLlm 加载成功后
    // 会 notifyListeners，触发本方法重渲染，从而读到 LocalLlm.isLoaded 的最新值
    // 并自动隐藏横幅。旧实现只读 LocalLlm.instance.isLoaded（非响应式），
    // 加载完成后横幅不会自动消失（2026-09-29 真机「模型加载后不自动隐藏」）。
    ref.watch(modelManagerProvider);
    if (LocalLlm.instance.isLoaded) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => context.push('/model-management'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(Icons.cloud_download_outlined,
                    size: 18, color: theme.colorScheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('AI 模型未加载，点击下载以启用智能推荐',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onErrorContainer,
                      )),
                ),
                const Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 点击加载扫描到的模型：写入路径配置 + 统一后端加载；成功后标记载入状态
  /// 并语音播报「已切换到 AI 模型」（推荐引擎随后自动走大模型）。
  Future<void> _loadDiscovered(ScannedModelFile m) async {
    final bool ok = await ModelScanService.instance.loadScannedModel(m);
    if (!mounted) return;
    final List<ScannedModelFile> list = ref.read(discoveredModelsProvider);
    ref.read(discoveredModelsProvider.notifier).state = list
        .map((ScannedModelFile x) =>
            x.path == m.path ? x.copyWith(loaded: ok) : x)
        .toList();
    if (ok) {
      _toast('已加载：${m.fileName}');
      _speak('已加载模型：${m.fileName}，已切换到 AI 模型。');
    } else {
      _toast('加载失败：${m.fileName}');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 顶部状态栏：动态标题（日期 + 星期）+ 天气 + 节假日 + 设置入口。
  ///
  /// 主行：『8月30日 星期六』；副行：天气（手动录入，默认『晴 25°C』）；
  /// 若为节假日，在星期下方展示节日名。完全本地、零网络。
  Widget _buildStatusBar(ThemeData theme) {
    final DateTime now = DateTime.now();
    final String holiday = CnHolidays.nameOfToday() ?? '';
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: const BorderRadius.vertical(
          bottom: Radius.circular(20),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.wb_sunny_outlined,
              size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          // 天气（手动录入）：点击可编辑。
          _weatherChip(theme: theme),
          const SizedBox(width: 8),
          // 主标题：日期 + 星期；下方节假日。
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  CnHolidays.todayTitle(now),
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (holiday.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        holiday,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          AppIconButton(
            tooltip: _wakeMode ? '关闭语音唤醒' : '开启语音唤醒',
            icon: _kwsListening
                ? Icons.hearing
                : (_wakeMode
                    ? Icons.hearing_disabled
                    : Icons.record_voice_over_outlined),
            color: _wakeMode
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
            logName: _wakeMode ? '关闭语音唤醒' : '开启语音唤醒',
            onPressed: _toggleWakeMode,
          ),
          AppIconButton(
            tooltip: '设置（也可说“打开设置”）',
            icon: Icons.settings_outlined,
            logName: '打开设置',
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
    );
  }

  /// 天气 chip：展示当前手动天气；点击弹窗编辑并持久化到 [WeatherPrefs]。
  Widget _weatherChip({required ThemeData theme}) {
    return FutureBuilder<String>(
      future: WeatherPrefs.getWeather(),
      builder: (BuildContext context, AsyncSnapshot<String> snap) {
        final String weather = snap.data ?? WeatherPrefs.kDefaultWeather;
        return AppTapArea(
          semanticLabel: '编辑天气',
          logName: '编辑天气',
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          onTapAsync: () => _editWeather(context, theme),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Flexible(
                child: Text(
                  weather,
                  style: theme.textTheme.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.edit_outlined,
                  size: 14, color: theme.colorScheme.outline),
            ],
          ),
        );
      },
    );
  }

  /// 编辑天气文本（自由文本，如『多云 26°C』），保存到 [WeatherPrefs]。
  Future<void> _editWeather(BuildContext context, ThemeData theme) async {
    final String current = await WeatherPrefs.getWeather();
    if (!context.mounted) return;
    final TextEditingController controller =
        TextEditingController(text: current);
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('今天天气'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '天气',
            hintText: '如「多云 26°C」「中雨 20°C 微风」',
            isDense: true,
          ),
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c),
          ),
          AppButton.compact(
            label: '保存',
            logName: '保存天气',
            onPressed: () => Navigator.pop(c, controller.text.trim()),
          ),
        ],
      ),
    );
    if (result == null || !context.mounted) return;
    await WeatherPrefs.setWeather(result);
    if (mounted) setState(() {});
  }

  /// 中央主区：推荐大图 / 空态。
  Widget _buildMainArea(
    ThemeData theme,
    AsyncValue<List<Outfit>> reco,
    VoiceState voice,
  ) {
    return reco.when(
      loading: () => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 16),
            Text(
              voice.status == VoiceStatus.listening
                  ? '正在聆听…'
                  : '正在为你搭配…',
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
      error: (Object e, _) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(Icons.error_outline,
                  size: 56, color: theme.colorScheme.error),
              const SizedBox(height: 12),
              Text('搭配失败，请重试', style: theme.textTheme.bodyLarge),
              const SizedBox(height: 8),
              Text(
                '对我说「今天穿什么」再试一次',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      data: (List<Outfit> outfits) {
        if (outfits.isEmpty) return _buildEmpty(theme);
        final Outfit outfit = outfits[_selected.clamp(0, outfits.length - 1)];
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 组合效果图（占 ~80% 屏高，随设备等级降级模板）。
              Expanded(
                child: OutfitPreviewCard(
                  items: outfit.validItems,
                  strategy: ref.watch(previewStrategyProvider),
                  showSaveButton: true,
                  showTryonButton: true,
                  showBeautyButton: true,
                  showModelTemplate: true,
                  onItemTap: (WardrobeItem it) => _speak(
                    '${it.name.isEmpty ? '这件单品' : it.name}，'
                    '${it.color.isNotEmpty ? it.color : ''}'
                    '${it.material.isNotEmpty ? it.material : ''}'
                    '${it.storageRoom.isNotEmpty ? '，放在${it.storageRoom}' : ''}。',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                outfit.reason,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 4),
              Text(
                '共 ${outfits.length} 套 · 说「换一套」切换 · 说「就这套」确认',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }

  /// 回复字幕条：展示 App 最近一次回复的文字（视觉兜底）。
  ///
  /// 华为/鸿蒙 TTS 无声时，此条让用户始终能看到 App 的回复内容，
  /// 消除「点发送没反应」的错觉。无回复时收起（不占空间）。
  Widget _buildReplySubtitle(ThemeData theme, VoiceState voice) {
    if (voice.lastReply.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.chat_bubble_outline,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: Text(
                    voice.lastReply,
                    key: ValueKey<int>(voice.replySeq),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 空态：引导用户开始说话（无需阅读说明）。
  ///
  /// 用 [LayoutBuilder] + [SingleChildScrollView] 兜底：快捷指令改 48dp 触控目标后
  /// 整体变高，在小屏（如 360x640）会 RenderFlex 溢出；可滚动比溢出更安全，
  /// 且内容过高时用户仍能滚到底部的快捷入口。
  Widget _buildEmpty(ThemeData theme) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.mic_none,
                        size: 84, color: theme.colorScheme.primary),
                    const SizedBox(height: 24),
                    const Text(
                      '按住下方麦克风说话',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '例如：「今天穿什么」「帮我录入衣服」',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '「打开衣橱」「整理」「设置」「我的档案」',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    // 快捷示例：点击即模拟语音输入（不依赖 LLM，规则引擎也能处理）。
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        _quickPrompt(theme, '试试说：今天穿什么', '今天穿什么'),
                        _quickPrompt(theme, '试试说：帮我录入衣服', '帮我录入衣服'),
                        _quickPrompt(theme, '试试说：打开衣橱', '打开衣橱'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 趋势灵感区：衣橱空态展示流行趋势（纯本地读已下载趋势，
                    // 未开启时引导去设置开启，零网络）。
                    const TrendInspirationSection(),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 可点击的快捷示例文字（下划线 + 主色提示）：点击等价于说出该指令，
  /// 直接走规则引擎解析，无需 LLM / 网络。
  ///
  /// 命中区此前只有 Text 本身的面积（`InkWell` 的 `deferToChild` 会把 Padding
  /// 留白排除在外）→ 改 [AppTapArea] 兜到 ≥48dp，并补上日志与防重复点击。
  Widget _quickPrompt(ThemeData theme, String label, String command) {
    return AppTapArea(
      semanticLabel: label,
      logName: '快捷指令:$command',
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      onTap: () {
        AppLog.i('ui.tap', '快捷指令: $command');
        ref.read(voiceProvider.notifier).submitText(command);
      },
      child: Text(
        label,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.primary,
          decoration: TextDecoration.underline,
        ),
      ),
    );
  }
}
