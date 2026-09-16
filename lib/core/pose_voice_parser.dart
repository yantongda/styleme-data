/// POSE 切换相关的语音意图（**纯函数解析，可单测**）。
enum PoseVoiceIntent {
  /// 「换个姿势」→ 切到下一个备选 POSE。
  next,

  /// 「换个显瘦的姿势」→ 切到**身材匹配度最高**的 POSE。
  slimming,

  /// 「别动了」→ 停止自动切换。
  stop,

  /// 「继续」→ 恢复自动切换。
  resume,

  /// 未命中（交给其他语音处理器）。
  none,
}

/// 解析 POSE 相关语音指令。
///
/// **匹配优先级（重要）**：`slimming > stop > resume > next`。
/// 因为「换个显瘦的姿势」同时含有「换」与「姿势」，若先判 [PoseVoiceIntent.next]
/// 会被误当成普通换姿势；故显瘦（更具体）必须优先。
///
/// **调用时机（同样重要）**：本解析器必须在既有「换一套 / 换一件」等推荐指令
/// **之前**调用 —— 否则「换个姿势」里的「换」会被推荐流程吃掉。
///
/// 为避免抢走其他指令，[PoseVoiceIntent.resume] 只认**单独一句「继续」**或
/// 「继续 + 切换/轮播/动」这类措辞；文本中若出现明确的推荐类动词则一律返回
/// [PoseVoiceIntent.none]。
PoseVoiceIntent parsePoseVoiceCommand(String text) {
  final String t = text.replaceAll(RegExp(r'\s'), '');
  if (t.isEmpty) return PoseVoiceIntent.none;

  // 明确属于「推荐 / 换装」的措辞：不归 POSE 管，直接让行。
  const List<String> otherCommandHints = <String>[
    '推荐',
    '穿什么',
    '搭配',
    '换一套',
    '换一件',
    '换条',
    '换成',
    '天气',
  ];
  for (final String hint in otherCommandHints) {
    if (t.contains(hint)) return PoseVoiceIntent.none;
  }

  final String lower = t.toLowerCase();
  final bool mentionsPose = t.contains('姿势') ||
      t.contains('姿态') ||
      lower.contains('pose') ||
      t.contains('动作');

  // 1) 显瘦（最具体，优先）。
  if (mentionsPose && (t.contains('显瘦') || t.contains('瘦'))) {
    return PoseVoiceIntent.slimming;
  }

  // 2) 停止。
  if (t.contains('别动') ||
      t.contains('不要动') ||
      t.contains('停止切换') ||
      t.contains('暂停切换') ||
      t.contains('别换')) {
    return PoseVoiceIntent.stop;
  }

  // 3) 恢复：单独一句「继续」，或「继续 + 切换/轮播/动」。
  if (t == '继续' ||
      t == '接着来' ||
      t == '恢复' ||
      (t.contains('继续') &&
          (t.contains('切换') || t.contains('轮播') || t.contains('动')))) {
    return PoseVoiceIntent.resume;
  }

  // 4) 下一个姿势。
  if (mentionsPose && (t.contains('换') || t.contains('下一個') || t.contains('下一个'))) {
    return PoseVoiceIntent.next;
  }

  return PoseVoiceIntent.none;
}

/// 意图 → 语音播报文案（供 TTS 反馈；未命中返回空串）。
String poseVoiceFeedback(PoseVoiceIntent intent, {String poseName = ''}) {
  switch (intent) {
    case PoseVoiceIntent.next:
      return poseName.isEmpty ? '换一个姿势' : '换成$poseName';
    case PoseVoiceIntent.slimming:
      return poseName.isEmpty ? '换成更显瘦的姿势' : '换成$poseName，更显瘦';
    case PoseVoiceIntent.stop:
      return '好，姿势不动了';
    case PoseVoiceIntent.resume:
      return '好的，继续自动换姿势';
    case PoseVoiceIntent.none:
      return '';
  }
}
