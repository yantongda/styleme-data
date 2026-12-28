/// 全端共享的陈列与对话控制器。
///
/// 聊天、点单品、换一套、确认都走同一条状态通道，
/// 保证手机 / 桌面 / 网页 / 镜端的画面与对话始终同步。
library;

import 'package:flutter/foundation.dart';

import 'chat_turn.dart';
import 'inference.dart';
import 'platform.dart';
import 'slot.dart';

export 'chat_turn.dart' show ChatTurn;

/// 全端共享控制器。
class UnifiedOutfitController extends ChangeNotifier {
  UnifiedOutfitController({
    Map<OutfitSlot, SlotCandidates>? catalog,
    InferenceBackend? backend,
    this.storage,
  })  : catalog = catalog ?? defaultDemoCatalog(),
        backend = backend ?? const MockInferenceBackend(),
        _state = OutfitState.initial();

  Map<OutfitSlot, SlotCandidates> catalog;
  InferenceBackend backend;
  final UnifiedStorage? storage;

  OutfitState _state;
  final List<ChatTurn> _turns = [];
  final Set<OutfitSlot> _changed = {};
  final List<OutfitState> _history = [];
  final List<String> _wornLog = [];
  OutfitSlot? _requestedCandidate;
  Future<void> _persistChain = Future.value();

  /// 平台适配层载入真实衣橱小数字/目录后替换演示目录。
  void updateCatalog(Map<OutfitSlot, SlotCandidates> next) {
    catalog = next;
    notifyListeners();
  }

  /// 按设备能力升降级推理后端，UI 与对话契约不变。
  void setBackend(InferenceBackend next) {
    backend = next;
    notifyListeners();
  }

  /// 明细页请求「换一件」：返回陈列页后自动展开该格候选。
  void requestCandidate(OutfitSlot slot) {
    _requestedCandidate = slot;
    notifyListeners();
  }

  OutfitSlot? consumeRequestedCandidate() {
    final slot = _requestedCandidate;
    _requestedCandidate = null;
    return slot;
  }

  /// 从本地存储恢复上次陈列与对话（不触发监听副作用）。
  void restore({OutfitState? state, List<ChatTurn>? turns, List<String>? wornLog}) {
    if (state != null) _state = state;
    if (turns != null && turns.isNotEmpty) {
      _turns
        ..clear()
        ..addAll(turns);
    }
    if (wornLog != null) {
      _wornLog
        ..clear()
        ..addAll(wornLog);
    }
    notifyListeners();
  }

  OutfitState get state => _state;
  InferenceTier get tier => backend.tier;
  List<ChatTurn> get turns => List.unmodifiable(_turns);
  Set<OutfitSlot> get changed => Set.unmodifiable(_changed);
  List<String> get wornLog => List.unmodifiable(_wornLog);

  /// 今天点头确认过几次（同一套同日只记一次）。
  int get wearCountToday => _wornLog.where((e) => e.startsWith(_dayKey())).length;

  /// 按 60 维/单品轮换计算洗护周期：某部位累计换过 3 个不同单品即提醒清洗。
  static const int laundryThreshold = 3;
  bool get laundryDue => _wornLog.length >= laundryThreshold;
  String get laundryHint {
    if (!laundryDue) return '';
    return '已穿过 ${_wornLog.length} 次，换下的衣服该洗了';
  }

  String _dayKey() => DateTime.now().toIso8601String().substring(0, 10);
  String _entry(OutfitState s) =>
      '${_dayKey()}|${OutfitSlot.values.map((slot) => s.indexOf(slot)).join(",")}';

  OutfitOption optionOf(OutfitSlot slot) => _state.optionOf(slot, catalog);
  int countOf(OutfitSlot slot) => optionOf(slot).countInWardrobe;

  /// 这套里「衣橱至少有一件」的品类数（手机首屏汇总小数字）。
  int get ownedCategoryCount => OutfitSlot.values
      .where((s) => countOf(s) > 0)
      .length;

  /// 端侧聊天：模型回复 + 只改一两格。
  Future<ChatReply> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return const ChatReply(text: '');
    final meTurn = ChatTurn(role: 'me', text: trimmed, time: DateTime.now());
    _turns.add(meTurn);
    notifyListeners();
    _persist(meTurn);
    final reply = await backend.chat(
      trimmed,
      ChatContext(state: _state, catalog: catalog, recentMessages: _recentTexts()),
    );
    if (reply.undo) {
      undoLast(silent: true);
    } else {
      _apply(reply.patch);
    }
    final aiTurn = ChatTurn(role: 'ai', text: reply.text, time: DateTime.now());
    _turns.add(aiTurn);
    notifyListeners();
    _persist(aiTurn);
    return reply;
  }

  /// 点某张授权图 → 只换那一格的候选。
  void selectOption(OutfitSlot slot, int optionIndex) {
    _apply(OutfitPatch(slot: slot, optionIndex: optionIndex));
    final turn = ChatTurn(
      role: 'ai',
      text: '只换了${slot.label}，其余没动。',
      time: DateTime.now(),
    );
    _turns.add(turn);
    notifyListeners();
    _persist(turn);
  }

  /// 渐进式「换一套」：只换上衣、首饰、鞋三处，保留骨架。
  void swapSet() {
    const slots = [OutfitSlot.top, OutfitSlot.jewel, OutfitSlot.shoes];
    for (final slot in slots) {
      final len = catalog[slot]!.options.length;
      _apply(OutfitPatch(slot: slot, optionIndex: (_state.indexOf(slot) + 1) % len));
    }
    const turn = ChatTurn(role: 'ai', text: '换了上衣、首饰、鞋，其余没动。');
    _turns.add(turn);
    notifyListeners();
    _persist(turn);
  }

  /// 确认这一身（镜端 OK）。
  void confirm() {
    const turn = ChatTurn(role: 'me', text: 'OK，就穿这套');
    _turns.add(turn);
    final entry = _entry(_state);
    if (!_wornLog.contains(entry)) {
      _wornLog.add(entry);
      if (_wornLog.length > 60) _wornLog.removeAt(0);
      _persistWornLog();
    }
    notifyListeners();
    _persist(turn);
  }

  void markLaundryDone() {
    _wornLog.clear();
    _persistWornLog();
    const turn = ChatTurn(role: 'ai', text: '洗好了，新一轮从今天重新记。');
    _turns.add(turn);
    notifyListeners();
    _persist(turn);
  }

  void _persistWornLog() {
    final store = storage;
    if (store == null) return;
    final log = List<String>.from(_wornLog);
    _persistChain = _persistChain.then((_) async {
      await store.saveWornLog(log);
    }).catchError((_) {});
  }

  void _persist(ChatTurn? turn) {
    final store = storage;
    if (store == null) return;
    final state = _state;
    _persistChain = _persistChain.then((_) async {
      await store.saveState(state);
      if (turn != null) await store.appendTurn(turn);
    }).catchError((_) {});
  }

  /// 等待排队的本地持久化完成（页面暂停 / 测试断言时使用）。
  Future<void> flushPersistence() => _persistChain;

  void _apply(OutfitPatch patch) {
    if (patch.isEmpty) return;
    final next = _state.apply(patch, catalog);
    if (next == _state) return;
    _history.add(_state);
    if (_history.length > 20) _history.removeAt(0);
    _state = next;
    _changed.add(patch.slot);
  }

  /// 撤回上一次画面改动（她说「不是这个 / 撤回 / 换回去」）。
  void undoLast({bool silent = false}) {
    if (_history.isEmpty) {
      if (!silent) {
        _turns.add(const ChatTurn(role: 'ai', text: '还没有需要撤回的改动。'));
        notifyListeners();
      }
      return;
    }
    _state = _history.removeLast();
    if (!silent) {
      const turn = ChatTurn(role: 'ai', text: '撤回上一处，恢复刚才的样子。');
      _turns.add(turn);
      _persist(turn);
    }
    notifyListeners();
  }

  List<String> _recentTexts() => _turns
      .skip(_turns.length > 8 ? _turns.length - 8 : 0)
      .map((t) => '${t.role}: ${t.text}')
      .toList(growable: false);
}
