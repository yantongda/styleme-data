/// 网页平台适配。
///
/// 条件导入目标：Web 构建不引入 dart:io 与 sqflite 原生插件。
/// 首版用内存存储 + 空衣橱计数，拍照建档走浏览器文件选择并暂存内存，
/// 后续可替换为 IndexedDB / SQLite WASM。
library;

import 'dart:convert';
import 'package:image_picker/image_picker.dart';
// Web 端仅持久化少量 JSON 状态，沿用 SDK 自带 html 以避免新增依赖。
// ignore: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;

import 'chat_turn.dart';
import 'inference.dart';
import 'platform.dart';
import 'slot.dart';
import 'wardrobe_draft.dart';

class WebWardrobeStore {
  static const String _key = 'unified_web_wardrobe';

  WebWardrobeStore() {
    _load();
  }

  final List<WardrobeDraft> items = [];

  void _load() {
    final raw = html.window.localStorage[_key];
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      for (final item in decoded) {
        items.add(WardrobeDraft(
          name: item['name'] as String,
          category: item['category'] as String,
          color: item['color'] as String,
          colorHex: item['colorHex'] as String,
          imageBytes: const [],
        ));
      }
    } catch (_) {}
  }

  void _persist() {
    try {
      // 仅存结构化元数据，图片字节不落 localStorage（避免配额超限）。
      html.window.localStorage[_key] = jsonEncode([
        for (final item in items)
          {
            'name': item.name,
            'category': item.category,
            'color': item.color,
            'colorHex': item.colorHex,
          },
      ]);
    } catch (_) {}
  }

  void add(WardrobeDraft draft) {
    items.add(draft);
    _persist();
  }

  Map<OutfitSlot, int> counts() {
    final counts = {for (final s in OutfitSlot.values) s: 0};
    for (final item in items) {
      final slot = switch (item.category) {
        'outer' => OutfitSlot.outer,
        'top' => OutfitSlot.top,
        'bottom' => OutfitSlot.bottom,
        'shoes' => OutfitSlot.shoes,
        'bag' => OutfitSlot.bag,
        'accessory' => item.name.contains('包') || item.name.contains('袋')
            ? OutfitSlot.bag : OutfitSlot.jewel,
        _ => null,
      };
      if (slot != null) counts[slot] = (counts[slot] ?? 0) + 1;
    }
    return counts;
  }
}

/// Web 本地持久化（localStorage，零网络；后续可换 IndexedDB）。
class WebLocalStorage implements UnifiedStorage {
  static const String _stateKey = 'unified_outfit_state';
  static const String _turnsKey = 'unified_outfit_turns';
  static const String _wornKey = 'unified_outfit_worn_log';

  @override
  Future<void> saveState(OutfitState state) async {
    try {
      html.window.localStorage[_stateKey] = jsonEncode({
        for (final s in OutfitSlot.values) s.code: state.indexOf(s),
      });
    } catch (_) {}
  }

  @override
  Future<OutfitState?> loadState() async {
    final raw = html.window.localStorage[_stateKey];
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return OutfitState({
        for (final s in OutfitSlot.values) s: (decoded[s.code] as num?)?.toInt() ?? 0,
      });
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> appendTurn(ChatTurn turn) async {
    final turns = await loadTurns();
    turns.add(turn);
    try {
      html.window.localStorage[_turnsKey] = jsonEncode(
        turns.map((t) => {'role': t.role, 'text': t.text}).toList(),
      );
    } catch (_) {}
  }

  @override
  Future<List<ChatTurn>> loadTurns() async {
    final raw = html.window.localStorage[_turnsKey];
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return [
        for (final item in decoded)
          ChatTurn(role: item['role'] as String, text: item['text'] as String),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> saveWornLog(List<String> log) async {
    try {
      html.window.localStorage[_wornKey] = jsonEncode(log.take(60).toList());
    } catch (_) {}
  }

  @override
  Future<List<String>> loadWornLog() async {
    final raw = html.window.localStorage[_wornKey];
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>).map((e) => e as String).toList();
    } catch (_) {
      return const [];
    }
  }
}

class WebWardrobeCountSource implements WardrobeCountSource {
  const WebWardrobeCountSource(this.store);

  final WebWardrobeStore store;

  @override
  Future<Map<OutfitSlot, int>> countsBySlot() async => store.counts();
}

class WebPlatformPort implements UnifiedPlatformPort {
  WebPlatformPort({WebWardrobeStore? store}) : store = store ?? WebWardrobeStore();

  final WebWardrobeStore store;

  @override
  Future<DeviceCapabilities> detectCapabilities() async =>
      const DeviceCapabilities(ramGb: 2, web: true, localLlmReady: false);

  @override
  UnifiedStorage createStorage() => WebLocalStorage();

  @override
  WardrobeCountSource createCountSource() => WebWardrobeCountSource(store);

  @override
  Future<String?> pickImage() async => null;

  @override
  Future<List<int>?> pickImageBytes() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
        imageQuality: 80,
      );
      return x == null ? null : await x.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveWardrobeItem(WardrobeDraft draft) async {
    store.add(draft);
  }

  @override
  Future<Map<String, dynamic>> tagCounts() async {
    final byCategory = <String, int>{};
    final byColor = <String, int>{};
    const categories = {
      'top': '上衣', 'bottom': '下装', 'outer': '外套',
      'shoes': '鞋', 'bag': '包',
    };
    for (final item in store.items) {
      final cat = categories[item.category];
      if (cat != null) byCategory[cat] = (byCategory[cat] ?? 0) + 1;
      byColor[item.color] = (byColor[item.color] ?? 0) + 1;
    }
    return {
      'total': store.items.length,
      'by_style': <String, int>{},
      'by_category': byCategory,
      'by_color': byColor,
    };
  }

  @override
  Future<List<WardrobeEntry>> entriesForSlot(OutfitSlot slot) async {
    final out = <WardrobeEntry>[];
    for (var i = 0; i < store.items.length; i++) {
      final item = store.items[i];
      final found = switch (item.category) {
        'outer' => OutfitSlot.outer,
        'top' => OutfitSlot.top,
        'bottom' => OutfitSlot.bottom,
        'shoes' => OutfitSlot.shoes,
        'bag' => OutfitSlot.bag,
        'accessory' => item.name.contains('包') || item.name.contains('袋')
            ? OutfitSlot.bag : OutfitSlot.jewel,
        _ => null,
      };
      if (found == slot) {
        out.add(WardrobeEntry(
          id: 'web-$i',
          name: item.name,
          color: item.color,
          room: '',
          furniture: '',
          zone: '',
          layer: '',
        ));
      }
    }
    return out;
  }
}

UnifiedPlatformPort createPlatformPort() => WebPlatformPort();
