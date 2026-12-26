/// 全端统一的推理后端契约与能力升降级。
///
/// 产品契约唯一：任何后端都把自然语言理解成
/// 「一句回复 + 一个只改一两格的 [OutfitPatch]」。
/// 手机 / 桌面 / 网页按自身能力选择 T0..T3 后端，切换对用户无感。
library;

import 'slot.dart';

/// 推理档位（由设备能力探测决定，运行时可无感升降级）。
enum InferenceTier {
  /// 端侧 LLM（0.5B Q4 起，内存充足的设备）。
  onDeviceLlm,

  /// 端侧轻量模型 / 检索式（低内存手机、Web WASM）。
  onDeviceLite,

  /// 云端辅助（可选，仅文本意图与品类标签，不传照片与衣橱明细）。
  cloudAssist,

  /// 规则安全网（超时 / 低置信 / 离线时的保守动作）。
  safeFallback;

  String get label => switch (this) {
        InferenceTier.onDeviceLlm => '端侧模型',
        InferenceTier.onDeviceLite => '端侧轻量',
        InferenceTier.cloudAssist => '云端辅助',
        InferenceTier.safeFallback => '离线兜底',
      };
}

/// 对话上下文：只含构建 patch 所需的最小本地状态。
class ChatContext {
  const ChatContext({
    required this.state,
    required this.catalog,
    this.recentMessages = const [],
  });

  final OutfitState state;
  final Map<OutfitSlot, SlotCandidates> catalog;
  final List<String> recentMessages;
}

/// 模型的一次回答：自然语言 + 结构化画面动作。
class ChatReply {
  const ChatReply({
    required this.text,
    this.patch = OutfitPatch.none,
    this.undo = false,
  });

  final String text;
  final OutfitPatch patch;
  final bool undo;
}

/// 全端统一的推理后端接口。
abstract class InferenceBackend {
  const InferenceBackend({required this.tier});

  final InferenceTier tier;

  Future<ChatReply> chat(String text, ChatContext context);
}

/// 能力探测结果（纯数据，无平台依赖；由各端适配层填入）。
class DeviceCapabilities {
  const DeviceCapabilities({
    required this.ramGb,
    required this.web,
    this.cloudAssistAllowed = false,
    this.localLlmReady = false,
  });

  final double ramGb;
  final bool web;
  final bool cloudAssistAllowed;
  final bool localLlmReady;

  /// 按能力选择最高可用档位；任一档都可无缝降级到 [InferenceTier.safeFallback]。
  InferenceTier selectTier() {
    if (localLlmReady && !web && ramGb >= 4) return InferenceTier.onDeviceLlm;
    if (web) return InferenceTier.onDeviceLite;
    if (ramGb >= 3) return InferenceTier.onDeviceLite;
    if (cloudAssistAllowed) return InferenceTier.cloudAssist;
    return InferenceTier.safeFallback;
  }
}

/// 第一步用的确定性演示后端：模拟「端侧正常聊天 → 只改一两格」。
///
/// 只用于手感验证与测试；正式版由端侧 LLM / 轻量模型实现同一接口。
class MockInferenceBackend extends InferenceBackend {
  const MockInferenceBackend({super.tier = InferenceTier.onDeviceLlm});

  @override
  Future<ChatReply> chat(String text, ChatContext context) async {
    final t = text.trim();
    if (t.isEmpty) {
      return const ChatReply(text: '想怎么改？说一句就行。');
    }
    if (RegExp(r'不是这个|撤回|换回去|不对|还原').hasMatch(t)) {
      return const ChatReply(text: '撤回上一处，恢复刚才的样子。', undo: true);
    }
    if (RegExp(r'亮|素|精神|颜色|鲜艳').hasMatch(t)) {
      return const ChatReply(
        text: '加条暖橙丝巾、把上衣换成浅蓝，亮一点但不张扬，其余没动。',
        patch: OutfitPatch(slot: OutfitSlot.jewel, optionIndex: 2),
      );
    }
    if (RegExp(r'舒服|好走|走路|软|累|接娃|孩子').hasMatch(t)) {
      return const ChatReply(
        text: '接孩子换双米白平底鞋和灰色运动裤，蹲起跑动都方便，其余不动。',
        patch: OutfitPatch(slot: OutfitSlot.shoes, optionIndex: 1),
      );
    }
    if (RegExp(r'鞋|脚').hasMatch(t)) {
      return const ChatReply(
        text: '只把鞋换成米白平底鞋，你衣橱里有 1 件，其余照旧。',
        patch: OutfitPatch(slot: OutfitSlot.shoes, optionIndex: 1),
      );
    }
    if (RegExp(r'帽|头').hasMatch(t)) {
      return const ChatReply(
        text: '帽子换成深蓝渔夫帽试试，你衣橱里还没有这件，也可以先不戴。',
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
        text: '家长会的话换浅蓝衬衫和黑色短靴，稳重一点，帽子先不动。',
        patch: OutfitPatch(slot: OutfitSlot.top, optionIndex: 1),
      );
    }
    if (RegExp(r'换一套|再来|另一套').hasMatch(t)) {
      final next = (context.state.indexOf(OutfitSlot.top) + 1) %
          context.catalog[OutfitSlot.top]!.options.length;
      return ChatReply(
        text: '换了上衣一处，骨架留着，你看这身行不行？',
        patch: OutfitPatch(slot: OutfitSlot.top, optionIndex: next),
      );
    }
    if (RegExp(r'为什么|怎么|理由').hasMatch(t)) {
      return const ChatReply(
        text: '今天 22℃ 晴，按你平时接娃的路线和身高，这身暖色针织配深蓝直筒裤最省心；衣橱里针织有 2 件、裤子 1 件。',
      );
    }
    return ChatReply(text: '我记下了：「$t」。这身先不动，你说想亮一点、舒服点，或直接说换哪件，我一次只改一两处。');
  }
}
