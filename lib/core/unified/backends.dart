/// 全端推理后端工厂与无感降级包装。
///
/// T0 端侧 LLM 仅存在于 IO 适配（llama.cpp 依赖 dart:ffi）；
/// Web 与低能力设备自动落到 T1/T3，同一句话仍产出同格式的
/// 「一句回复 + OutfitPatch」，用户感知不到后端切换。
library;

import 'dart:async';

import 'inference.dart';
import 'slot.dart';

import 'backends_io.dart' if (dart.library.html) 'backends_web.dart' as impl;

/// 规则安全网（T1 轻量 / T3 兜底）：零依赖、零网络、永不抛异常。
class RuleSafeBackend extends InferenceBackend {
  const RuleSafeBackend({super.tier = InferenceTier.safeFallback});

  @override
  Future<ChatReply> chat(String text, ChatContext context) async {
    final t = text.trim();
    if (t.isEmpty) return const ChatReply(text: '想怎么改？说一句就行。');
    if (RegExp(r'不是这个|撤回|换回去|不对|还原').hasMatch(t)) {
      return const ChatReply(text: '撤回上一处，恢复刚才的样子。', undo: true);
    }
    if (RegExp(r'亮|素|精神|颜色|鲜艳').hasMatch(t)) {
      return const ChatReply(
        text: '加条暖橙丝巾、换浅蓝上衣，亮一点但不张扬，其余没动。',
        patch: OutfitPatch(slot: OutfitSlot.jewel, optionIndex: 2),
      );
    }
    if (RegExp(r'舒服|好走|走路|软|累|接娃|孩子|鞋|脚').hasMatch(t)) {
      return const ChatReply(
        text: '换双米白平底鞋，蹲起跑动都方便，其余不动。',
        patch: OutfitPatch(slot: OutfitSlot.shoes, optionIndex: 1),
      );
    }
    if (RegExp(r'帽|头').hasMatch(t)) {
      return const ChatReply(
        text: '帽子换成深蓝渔夫帽试试，其余不动。',
        patch: OutfitPatch(slot: OutfitSlot.hat, optionIndex: 2),
      );
    }
    if (RegExp(r'项链|首饰|围巾').hasMatch(t)) {
      return const ChatReply(
        text: '给你配条暖橙丝巾，衣橱里有 3 件，其余不动。',
        patch: OutfitPatch(slot: OutfitSlot.jewel, optionIndex: 2),
      );
    }
    if (RegExp(r'正式|开会|家长会').hasMatch(t)) {
      return const ChatReply(
        text: '家长会换浅蓝上衣和短靴，稳重一点，帽子先不动。',
        patch: OutfitPatch(slot: OutfitSlot.top, optionIndex: 1),
      );
    }
    if (RegExp(r'换一套|再来|另一套').hasMatch(t)) {
      final idx = (context.state.indexOf(OutfitSlot.top) + 1) %
          context.catalog[OutfitSlot.top]!.options.length;
      return ChatReply(
        text: '换了上衣一处，骨架留着，你看这身行不行？',
        patch: OutfitPatch(slot: OutfitSlot.top, optionIndex: idx),
      );
    }
    return const ChatReply(
      text: '这身先不动。你说想亮一点、舒服点，或直接说换哪件，我一次只改一两处。',
    );
  }
}

/// 无感降级包装：超时或任何异常自动回落到规则安全网。
class ResilientBackend extends InferenceBackend {
  ResilientBackend({
    required this.primary,
    this.timeout = const Duration(seconds: 15),
    this.fallback = const RuleSafeBackend(),
  }) : super(tier: primary.tier);

  final InferenceBackend primary;
  final Duration timeout;
  final InferenceBackend fallback;

  @override
  Future<ChatReply> chat(String text, ChatContext context) async {
    try {
      return await primary.chat(text, context).timeout(timeout);
    } catch (_) {
      return fallback.chat(text, context);
    }
  }
}

/// 按档位创建后端；T2 云端辅助在产品边界确定前不发起网络请求。
Future<InferenceBackend> createBackendForTier(InferenceTier tier) async {
  switch (tier) {
    case InferenceTier.onDeviceLlm:
      return ResilientBackend(primary: await impl.createOnDeviceLlmBackend());
    case InferenceTier.onDeviceLite:
      return ResilientBackend(
        primary: const RuleSafeBackend(tier: InferenceTier.onDeviceLite),
      );
    case InferenceTier.cloudAssist:
      return const RuleSafeBackend(tier: InferenceTier.cloudAssist);
    case InferenceTier.safeFallback:
      return const RuleSafeBackend(tier: InferenceTier.safeFallback);
  }
}
