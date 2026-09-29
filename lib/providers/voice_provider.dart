import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../core/performance_settings.dart';
import '../models/outfit.dart';
import '../models/wardrobe_item.dart';
import '../services/voice_service.dart';
import '../services/voiceprint_service.dart';
import '../services/offline_asr_service.dart';
import '../services/piper_tts_service.dart';
import '../utils/app_log.dart';

/// 语音交互状态机。
enum VoiceStatus {
  /// 空闲（可说话 / 可发送）。
  idle,

  /// 正在聆听（按住说话，实时识别中）。
  listening,

  /// 识别完成 / 文本已提交，等待上层处理。
  processing,

  /// TTS 播报中（麦克风禁用）。
  speaking,
}

/// 语音交互状态。
class VoiceState {
  final VoiceStatus status;

  /// 实时（部分）识别文本，聆听时持续更新。
  final String partialText;

  /// 最终识别文本：一次完整识别的结果，或用户编辑后发送的文本。
  /// 上层消费后调用 [VoiceNotifier.consumeFinalText] 清空，避免重复处理。
  final String finalText;

  /// 错误信息（权限拒绝 / 初始化失败 / 识别出错等），展示后自动清空。
  final String? error;

  /// 是否已初始化（避免重复请求权限）。
  final bool initialized;

  /// 是否处于「持续监听」（远场语音 / 试衣镜预留）：
  /// true 表示本次聆听由 [VoiceNotifier.startContinuousListening] 发起，
  /// 配合唤醒词 / 麦克风阵列实现免按手的远场语音（硬件接入后启用）。
  final bool continuous;

  /// 是否需要进行声纹验证（已录入声纹且开启锁定时，未通过验证的命令被拒）。
  final bool needsVerification;

  /// App 最近一次回复的文字（**视觉字幕兜底**）。
  ///
  /// 华为/鸿蒙的系统 TTS 无声时，若只靠播报反馈，用户会误以为「点发送
  /// 没反应、没结果」。此字段让 App 的每次回复都以文字形式显示在首页
  /// 字幕条上，无论有没有声音都能看到（2026-09-29「点发送不发送」根因）。
  final String lastReply;

  /// 回复序号（每次回复自增，确保连续相同文本也能触发字幕刷新）。
  final int replySeq;

  const VoiceState({
    this.status = VoiceStatus.idle,
    this.partialText = '',
    this.finalText = '',
    this.error,
    this.initialized = false,
    this.continuous = false,
    this.needsVerification = false,
    this.lastReply = '',
    this.replySeq = 0,
  });

  VoiceState copyWith({
    VoiceStatus? status,
    String? partialText,
    String? finalText,
    bool clearFinal = false,
    String? error,
    bool clearError = false,
    bool? initialized,
    bool? continuous,
    bool? needsVerification,
    String? lastReply,
    int? replySeq,
  }) {
    return VoiceState(
      status: status ?? this.status,
      partialText: partialText ?? this.partialText,
      finalText: clearFinal ? '' : (finalText ?? this.finalText),
      error: clearError ? null : (error ?? this.error),
      initialized: initialized ?? this.initialized,
      continuous: continuous ?? this.continuous,
      needsVerification: needsVerification ?? this.needsVerification,
      lastReply: lastReply ?? this.lastReply,
      replySeq: replySeq ?? this.replySeq,
    );
  }

  @override
  String toString() {
    return 'VoiceState($status, partial: "$partialText", final: "$finalText", '
        'continuous: $continuous)';
  }
}

/// 语音交互 Provider（Riverpod Notifier）。
///
/// 识别与合成能力由 [VoiceService] 提供（全本地、无网络）；本 Provider 负责
/// 状态机流转与结果透传。识别结果通过 [VoiceState.finalText] 暴露，
/// 上层用 `ref.listen(voiceProvider.select((s) => s.finalText))` 消费。
final NotifierProvider<VoiceNotifier, VoiceState> voiceProvider =
    NotifierProvider<VoiceNotifier, VoiceState>(VoiceNotifier.new);

class VoiceNotifier extends Notifier<VoiceState> {
  /// 可注入的语音服务（默认单例；测试可替换）。
  VoiceService? serviceOverride;

  VoiceService get _service => serviceOverride ?? VoiceService.instance;

  // -------------------- 声纹锁定（非本人拒绝执行） --------------------

  /// 是否已预热声纹录入缓存。
  bool _warmedUp = false;

  /// 本次会话是否已通过声纹验证（通过前命令一律拒绝）。
  bool _sessionVerified = false;

  /// 是否需要声纹验证（未通过且已锁定）。
  bool _needsVerification = false;

  /// 是否启用声纹锁定：已录入声纹且设置开启。
  bool get voiceprintRequired =>
      VoiceprintService.instance.isEnrolled &&
      PerformanceSettings.instance.enableVoiceprint;

  /// 当前是否已通过声纹验证。
  bool get sessionVerified => _sessionVerified;

  /// 是否需要声纹验证（UI 据此展示验证入口）。
  bool get needsVerification => _needsVerification;

  /// 声纹验证（会话级）：通过则解锁本会话语音指令；失败则保持锁定并提示。
  Future<VoiceprintVerifyResult> verifySession() async {
    if (!VoiceprintService.instance.isEnrolled) {
      return const VoiceprintVerifyResult(
        accepted: false,
        score: 0,
        reason: '尚未录入声纹',
      );
    }
    final VoiceprintVerifyResult result = await VoiceprintService.instance.verify();
    if (result.accepted) {
      _sessionVerified = true;
      _needsVerification = false;
      state = state.copyWith(needsVerification: false, clearError: true);
    } else {
      _sessionVerified = false;
      _needsVerification = true;
      state = state.copyWith(needsVerification: true, error: result.reason);
    }
    return result;
  }

  /// 重置声纹验证会话（应用进入后台 / 锁屏时调用，下次指令需重新验证）。
  void resetVoiceprintSession() {
    _sessionVerified = false;
    _needsVerification = false;
  }

  @override
  VoiceState build() {
    // 预热声纹录入缓存（仅读取本地 SharedPreferences，零网络）。
    if (!_warmedUp) {
      _warmedUp = true;
      VoiceprintService.instance.warmUp();
    }
    // 注册 TTS 回调（幂等）：播报开始/完成/取消/出错 → 状态流转。
    // 注册到统一入口 PiperTtsService，它会同时转发到系统原生（VoiceService）
    // 与神经（SherpaTtsService）两个后端，保证任一后端发声时状态机都正确。
    final PiperTtsService tts = PiperTtsService.instance;
    tts.setSpeakStartHandler(() {
      state = state.copyWith(status: VoiceStatus.speaking);
    });
    tts.setSpeakCompletionHandler(() {
      state = state.copyWith(status: VoiceStatus.idle);
    });
    tts.setSpeakCancelHandler(() {
      state = state.copyWith(status: VoiceStatus.idle);
    });
    tts.setSpeakErrorHandler((dynamic message) {
      state = state.copyWith(
        status: VoiceStatus.idle,
        error: '语音播报出错，请重试',
      );
    });
    // 注册 ASR 错误回调：识别失败打印「识别失败：$error」（状态回落由
    // startListening 的失败分支与麦克风权限提示统一处理，此处仅记录日志）。
    _service.setAsrErrorHandler((String msg) {
      debugPrint('[ASR] 识别失败：$msg');
    });
    return const VoiceState();
  }

  // -------------------- 语音识别 --------------------

  /// 识别结果回调：partial=true 为中间结果（进 partialText），
  /// partial=false 为最终结果（进 finalText，供上层消费）。
  void _onResult(String words, bool isFinal) {
    if (isFinal) {
      debugPrint('[ASR] 录音结束，最终结果: $words');
    } else {
      debugPrint('[ASR] 录音中，收到中间结果: $words');
    }
    state = state.copyWith(
      partialText: isFinal ? '' : words,
      finalText: isFinal ? words : state.finalText,
    );
  }

  /// 开始聆听（按住说话）。未初始化时先请求麦克风权限并初始化识别器。
  Future<void> startListening() => _startListening(continuous: false);

  /// 开始持续聆听（**远场语音 / 试衣镜预留**）：免按手、长聆听窗口，
  /// 硬件麦克风阵列接入后自动启用波束成形与唤醒词（见 VoiceService /
  /// MicArrayService）。手机形态下与按住说话行为一致。
  Future<void> startContinuousListening() =>
      _startListening(continuous: true);

  Future<void> _startListening({required bool continuous}) async {
    if (state.status == VoiceStatus.speaking) return; // 播报中禁用

    state = state.copyWith(
      status: VoiceStatus.listening,
      partialText: '',
      finalText: '',
      clearError: true,
      continuous: continuous,
    );

    final bool ok = continuous
        ? await OfflineAsrService.instance.startContinuousListening(onResult: _onResult)
        : await OfflineAsrService.instance.startListening(onResult: _onResult);
    if (!ok) {
      debugPrint('[ASR] 识别启动失败：离线模型未下载或系统识别不可用');
      // ⚠️ 真机「没法按住说话」的根因通常是**离线语音识别模型未下载**
      // （华为无 GMS，系统识别不可用），而非权限问题。旧文案误导用户去
      // 开权限（早已授予），此处明确指向「下载语音识别模型」。
      state = state.copyWith(
        status: VoiceStatus.idle,
        error: '语音识别暂不可用：请先到「模型管理」下载「语音识别」模型，'
            '或改用打字输入',
        continuous: false,
      );
    }
  }

  /// 停止聆听并取最终结果（松开按钮 / 持续监听收尾时调用）。
  Future<void> stopListening() async {
    if (state.status != VoiceStatus.listening) return;
    final String finalWords = await _service.stopListening();
    // 最终结果优先取回调值；兜底取 service 返回。
    if (state.finalText.isEmpty && finalWords.isNotEmpty) {
      // 按设备等级采纳识别结果：高/中端过滤极短噪声，低端放宽接受。
      if (_service.acceptsResult(finalWords)) {
        state = state.copyWith(finalText: finalWords);
      } else {
        state = state.copyWith(
          status: VoiceStatus.idle,
          finalText: '',
          partialText: '',
          continuous: false,
        );
        return;
      }
    }
    state = state.copyWith(
      status: state.finalText.isEmpty
          ? VoiceStatus.idle
          : VoiceStatus.processing,
      partialText: '',
      continuous: false,
    );

    // 声纹锁定：已录入且开启时，未通过验证的指令一律拒绝执行。
    if (voiceprintRequired && !_sessionVerified && state.finalText.isNotEmpty) {
      state = state.copyWith(
        status: VoiceStatus.idle,
        finalText: '',
        partialText: '',
        needsVerification: true,
      );
      await _service.speak('声纹验证未通过，请先验证声纹');
    }
  }

  /// 停止持续聆听（远场语音收尾，语义同 [stopListening]）。
  Future<void> stopContinuousListening() => stopListening();

  /// 取消聆听并丢弃当前结果。
  Future<void> cancelListening() async {
    await _service.cancelListening();
    state = state.copyWith(
      status: VoiceStatus.idle,
      partialText: '',
      finalText: '',
      clearError: true,
      continuous: false,
    );
  }

  /// 供上层消费最终识别文本后清空，防止 ref.listen 重复触发。
  void consumeFinalText() {
    state = state.copyWith(
      status: VoiceStatus.idle,
      finalText: '',
      partialText: '',
    );
  }

  /// 提交文本（用户点击发送 / 编辑后发送）：作为最终结果交给上层处理。
  void submitText(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(
      status: VoiceStatus.processing,
      finalText: trimmed,
      partialText: '',
    );
  }

  /// 清空错误信息（提示已展示）。
  void clearError() {
    state = state.copyWith(clearError: true);
  }

  /// 记录 App 的回复文字（视觉字幕兜底，与 TTS 播报解耦）。
  ///
  /// 无论 TTS 是否开启 / 是否有声，都调用本方法，保证首页字幕条始终
  /// 展示回复内容。replySeq 自增确保连续相同文本也能触发 UI 刷新。
  void showReply(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(
      lastReply: trimmed,
      replySeq: state.replySeq + 1,
    );
  }

  // -------------------- 语音合成 --------------------

  /// 当前在跑的播报兜底计时器（每次播报只有一个，新的播报会顶掉旧的）。
  ///
  /// ⚠️ **必须可取消**：`testWidgets` 在 widget 树销毁后校验「无 pending
  /// timer」不变量（binding.dart `_verifyInvariants`）。若兜底计时器在页面
  /// 销毁后仍挂着（真机无 completion 回调时它必然还要等满 8~35 秒），
  /// 测试会以 `A Timer is still pending even after the widget tree was
  /// disposed` 失败 —— 2026-09-23 的 item_popup_dialog / voice_capture_flow
  /// 共 4 例即此因。因此 [cancelSpeakGuard] 必须被页面 `dispose` 调用。
  Timer? _speakGuardTimer;

  /// 取消播报兜底计时器（页面销毁时调用，避免 timer 泄漏）。
  void cancelSpeakGuard() {
    _speakGuardTimer?.cancel();
    _speakGuardTimer = null;
  }

  /// 播报文字并更新状态（speaking → 播报完成自动回 idle）。
  ///
  /// ⚠️ **状态机保险（2026-09-23 真机事故）**：正常路径靠
  /// [PiperTtsService] 的 completion / cancel / error 回调把状态拉回 idle。
  /// 但只要回调链任何一环断掉（华为鸿蒙 TTS 无完成回调、原生通道异常、
  /// service 内部早退），状态就会**永久卡在 speaking** —— 表现为 UI 一直
  /// 显示「正在播报…」且麦克风被禁用，用户既听不到声音也无法再说话。
  ///
  /// 因此这里**不依赖 `await speak()` 是否返回**，而是：
  /// 并发跑一个兜底计时器，到点无条件落回 idle。宁可早一点放开麦克风，
  /// 也不能让语音功能整体锁死。
  ///
  /// 实现要点（两条都踩过坑）：
  /// 1. **不 `await` 播报**：`speak()` 内部依次尝试神经音色 → 系统 TTS，
  ///    测试环境两者都要走插件通道（无宿主 → 挂起 / 抛错），整条链可能
  ///    几十秒才回来。若在此 `await` 并在 `finally` 里取消计时器，
  ///    等于「测试里永远等不到取消」→ 计时器必然泄漏。改为
  ///    `unawaited(...)` + `then/catchError` 收尾，函数立即返回。
  /// 2. **旧计时器先取消**：连续播报时避免多个计时器并存（旧的那个到点
  ///    会把新播报的状态误置 idle）。
  Future<void> speakAndUpdate(String text) async {
    final String content = text.trim();
    if (content.isEmpty) return;
    state = state.copyWith(status: VoiceStatus.speaking);

    // 旧播报的计时器先撤掉，避免它在本次播报中途把状态误落 idle。
    _speakGuardTimer?.cancel();
    // 兜底计时器：按文本长度估算 + 3 秒余量（与 VoiceService 的超时口径一致）。
    final Duration guard = Duration(
      seconds: (5 + (content.length / 5).ceil() + 3).clamp(8, 35),
    );
    _speakGuardTimer = Timer(guard, () {
      _speakGuardTimer = null;
      if (state.status == VoiceStatus.speaking) {
        AppLog.w('tts', '播报状态兜底回落（未收到完成回调）：$guard');
        state = state.copyWith(status: VoiceStatus.idle);
      }
    });

    // ⚠️ 故意不 await：见上文要点 1。播报是「发射后不管」，
    // 状态回落完全由 completion/cancel/error 回调或兜底计时器负责。
    unawaited(
      PiperTtsService.instance
          .speak(content)
          .then<void>((_) {
            cancelSpeakGuard();
            // speak 返回即视为播报结束（正常路径 completion 已把状态置 idle，
            // 此处幂等；异常路径则由此兜底恢复）。
            if (state.status == VoiceStatus.speaking) {
              state = state.copyWith(status: VoiceStatus.idle);
            }
          })
          .catchError((Object e, StackTrace st) {
            cancelSpeakGuard();
            AppLog.e('tts', '播报异常', e, st);
            if (state.status == VoiceStatus.speaking) {
              state = state.copyWith(status: VoiceStatus.idle);
            }
          }),
    );
  }

  /// 停止播报（用户主动打断）。
  Future<void> stopSpeaking() async {
    cancelSpeakGuard();
    await _service.stopSpeaking();
    state = state.copyWith(status: VoiceStatus.idle);
  }

  // ==================== 语音指令解析（关键词匹配，MVP） ====================

  /// 子分类中文名 → (分类码, 子分类码)，如「风衣」→ (outer, windbreaker)。
  static final Map<String, (String, String)> _subcategoryKeywords =
      <String, (String, String)>{
    for (final MapEntry<String, Map<String, String>> cat
        in kSubcategoryMap.entries)
      for (final MapEntry<String, String> sub in cat.value.entries)
        sub.value: (cat.key, sub.key),
  };

  /// 品类中文词 → 分类码（「裤子」等偏口语词）。
  static const Map<String, String> _categoryKeywords = <String, String>{
    '上衣': 'top',
    '上装': 'top',
    '下装': 'bottom',
    '裤子': 'bottom',
    '裙子': 'bottom',
    '外套': 'outer',
    '鞋子': 'shoes',
    '鞋': 'shoes',
    '配饰': 'accessory',
    '包': 'accessory',
    '帽子': 'accessory',
  };

  /// 解析语音指令，从推荐搭配（优先）与衣橱中定位目标单品。
  ///
  /// 支持「看看裤子 / 风衣什么样 / 白色T恤 / 找找外套」等关键词指令；
  /// 未命中返回 null（调用方回退为普通推荐请求）。
  /// 纯函数（static），便于单元测试。
  static WardrobeItem? resolveItemCommand(
    String text, {
    required List<Outfit> outfits,
    required List<WardrobeItem> wardrobe,
  }) {
    final String t = text.trim();
    if (t.isEmpty) return null;

    // 推荐组合中的单品优先（含每套的全部有效单品，可跨套匹配）。
    final List<WardrobeItem> recommended = <WardrobeItem>[
      for (final Outfit o in outfits)
        for (final OutfitItem e in o.validItems)
          if (e.item != null) e.item!,
    ];
    // 去重。
    final List<WardrobeItem> pool = <WardrobeItem>[
      ...recommended,
      for (final WardrobeItem it in wardrobe)
        if (!recommended.any((WardrobeItem r) => r.id == it.id)) it,
    ];

    WardrobeItem? matchBy(String keyword) {
      for (final WardrobeItem it in pool) {
        if (it.name.contains(keyword) ||
            it.color.contains(keyword) ||
            // 宽容匹配：颜色词（「白色」）与单品色值（「白」）互相包含。
            (keyword.contains(it.color) && it.color.isNotEmpty) ||
            it.subcategory == keyword) {
          return it;
        }
      }
      return null;
    }

    // 1) 子分类中文名（「风衣」「牛仔裤」「运动鞋」…）。
    for (final MapEntry<String, (String, String)> entry
        in _subcategoryKeywords.entries) {
      if (t.contains(entry.key)) {
        final (String category, String code) = entry.value;
        final WardrobeItem? hit = matchBy(code) ?? matchBy(entry.key);
        if (hit != null) return hit;
      }
    }
    // 2) 品类词（「看看裤子」「找件外套」…）。
    for (final MapEntry<String, String> entry
        in _categoryKeywords.entries) {
      if (t.contains(entry.key)) {
        for (final WardrobeItem it in pool) {
          if (it.category == entry.value) return it;
        }
      }
    }
    // 3) 颜色词（「白色T恤」…）。
    for (final String color in kColorMap.keys) {
      if (t.contains(color)) {
        final WardrobeItem? hit = matchBy(color);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  // ==================== 位置指引图片化语音指令 ====================

  /// 家具类型关键词（匹配「显示衣柜」中的类型词与家具名的包含关系）。
  static const List<String> _furnitureTypeKeywords = <String>[
    '衣柜',
    '鞋柜',
    '抽屉',
    '五斗柜',
    '收纳箱',
    '挂架',
    '床头柜',
    '衣帽架',
  ];

  /// 文本是否指向某家具名（精确包含或类型词互相包含）。
  static bool _textMatchesFurniture(String text, String name) {
    if (name.isEmpty) return false;
    if (text.contains(name)) return true;
    for (final String kw in _furnitureTypeKeywords) {
      if (text.contains(kw) && name.contains(kw)) return true;
    }
    return false;
  }

  /// 解析位置指引语音指令（纯函数，可单测）。
  ///
  /// [ordered] 为按穿戴顺序排列的单品；[furnitureNames] 为分组标题列表
  /// （用于「显示衣柜」等家具关键词匹配）。
  static ZoneGuideCommand? resolveZoneGuideCommand(
    String text, {
    required List<WardrobeItem> ordered,
    required List<String> furnitureNames,
  }) {
    final String t = text.trim();
    if (t.isEmpty) return null;

    // 1) 下一个 / 上一个。
    if (t.contains('下一个') || t.contains('下一件') || t.contains('继续')) {
      return const ZoneGuideCommand(action: ZoneGuideAction.next);
    }
    if (t.contains('上一个') || t.contains('上一件')) {
      return const ZoneGuideCommand(action: ZoneGuideAction.prev);
    }

    // 2) 显示家具照片（「显示衣柜」「看看鞋柜」…）。
    final bool wantsShow = t.contains('显示') ||
        t.contains('看看') ||
        t.contains('打开') ||
        t.contains('找');
    // 「在哪」优先按单品定位；若未命中单品再尝试家具。
    if (wantsShow && !t.contains('在哪') && !t.contains('哪里') && !t.contains('在哪儿')) {
      for (final String name in furnitureNames) {
        if (_textMatchesFurniture(t, name)) {
          return ZoneGuideCommand(
            action: ZoneGuideAction.showFurniture,
            furnitureKeyword: name,
          );
        }
      }
    }

    // 3) 定位单品（「衬衫在哪」「T恤在哪里」…）。
    final bool locateIntent = t.contains('在哪') ||
        t.contains('哪里') ||
        t.contains('在哪儿') ||
        t.contains('在哪个') ||
        t.contains('在什么地方');
    if (locateIntent) {
      for (int i = 0; i < ordered.length; i++) {
        final WardrobeItem it = ordered[i];
        if (it.name.isNotEmpty && t.contains(it.name)) {
          return ZoneGuideCommand(action: ZoneGuideAction.locate, index: i);
        }
      }
      // 兜底：子分类 / 品类 / 颜色词匹配。
      final WardrobeItem? hit = resolveItemCommand(
        t,
        outfits: const <Outfit>[],
        wardrobe: ordered,
      );
      if (hit != null) {
        final int idx =
            ordered.indexWhere((WardrobeItem e) => e.id == hit.id);
        if (idx >= 0) {
          return ZoneGuideCommand(action: ZoneGuideAction.locate, index: idx);
        }
      }
      // 家具关键词（「衣柜在哪」→ 显示衣柜分组）。
      for (final String name in furnitureNames) {
        if (_textMatchesFurniture(t, name)) {
          return ZoneGuideCommand(
            action: ZoneGuideAction.showFurniture,
            furnitureKeyword: name,
          );
        }
      }
    }

    // 4) 纯家具名（无方位词）也按显示处理。
    for (final String name in furnitureNames) {
      if (_textMatchesFurniture(t, name)) {
        return ZoneGuideCommand(
          action: ZoneGuideAction.showFurniture,
          furnitureKeyword: name,
        );
      }
    }
    return null;
  }
}

/// 位置指引页语音动作。
enum ZoneGuideAction {
  /// 定位某件单品（如「衬衫在哪」）→ 高亮其分区并播报。
  locate,

  /// 下一个单品（如「下一个」）。
  next,

  /// 上一个单品。
  prev,

  /// 显示某家具照片（如「显示衣柜」）→ 滚动到对应分组。
  showFurniture,
}

/// 位置指引语音指令。
class ZoneGuideCommand {
  final ZoneGuideAction action;

  /// locate：在穿戴顺序中的单品下标。
  final int index;

  /// showFurniture：家具关键词（含名称与类型词）。
  final String? furnitureKeyword;

  const ZoneGuideCommand({
    required this.action,
    this.index = 0,
    this.furnitureKeyword,
  });
}
