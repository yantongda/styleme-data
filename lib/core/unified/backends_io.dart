/// 手机 / 桌面端侧 LLM 后端（桥接现有 ModelManager / llama.cpp）。
///
/// 输出协议与全端一致：一句自然语言 + 一个只改一两格的 OutfitPatch。
/// Web 构建由条件导入切到 backends_web.dart，不会编译本文件。
library;

import 'dart:convert';

import '../model_manager.dart';
import 'backends.dart';
import 'inference.dart';
import 'slot.dart';

class OnDeviceLlmBackend extends InferenceBackend {
  const OnDeviceLlmBackend() : super(tier: InferenceTier.onDeviceLlm);

  static String buildPrompt(String text, ChatContext context) {
    final desc = OutfitSlot.values.map((s) {
      final o = context.state.optionOf(s, context.catalog);
      return '${s.label}:${o.label}(衣橱${o.countInWardrobe}件)';
    }).join('；');
    return '你是本地穿搭参谋。当前这一身：$desc。\n'
        '用户说：$text\n'
        '最近对话：${context.recentMessages.join(' / ')}\n'
        '只输出 JSON：{"reply":"一句自然回复","slot":"hat|jewel|top|bottom|shoes","optionIndex":0..2,"undo":false}；'
        '若用户说「不是这个 / 撤回 / 换回去」则输出 "undo": true；'
        '若不需改动画面则 slot 为空字符串。不要输出其他文字。';
  }

  static ChatReply parse(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start < 0 || end <= start) {
      return ChatReply(text: raw.trim());
    }
    try {
      final map = jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;
      final reply = (map['reply'] as String?)?.trim() ?? '';
      final slotName = map['slot'] as String?;
      final idx = (map['optionIndex'] as num?)?.toInt() ?? -1;
      final undo = map['undo'] == true;
      OutfitSlot? slot;
      for (final s in OutfitSlot.values) {
        if (s.code == slotName || s.label == slotName) {
          slot = s;
          break;
        }
      }
      final patch = undo || slot == null || idx < 0
          ? OutfitPatch.none
          : OutfitPatch(slot: slot, optionIndex: idx);
      return ChatReply(
        text: reply.isEmpty ? (undo ? '撤回上一处。' : '好，我记下了。') : reply,
        patch: patch,
        undo: undo,
      );
    } catch (_) {
      return ChatReply(text: raw.trim());
    }
  }

  @override
  Future<ChatReply> chat(String text, ChatContext context) async {
    final raw = await ModelManager.instance.runInference<String>(
      ModelType.llm,
      buildPrompt(text, context),
    );
    final reply = parse(raw);
    if (!reply.patch.isEmpty || reply.undo) return reply;
    // 模型未就绪或输出不含结构化动作时，回落同契约的规则安全网，
    // 保证 UI 与小数字不因模型缺失而分叉。
    return const RuleSafeBackend().chat(text, context);
  }
}

Future<InferenceBackend> createOnDeviceLlmBackend() async =>
    const OnDeviceLlmBackend();
