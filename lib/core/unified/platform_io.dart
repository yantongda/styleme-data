/// 手机 / 桌面（IO）平台适配。
///
/// 复用现有 SQLCipher 加密库与 `local_preferences` 表，不新增表、不升 DB 版本；
/// Web 构建由条件导入切换到 platform_web.dart，不会编译本文件。
library;

import 'dart:convert';
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../database_helper.dart';
import 'chat_turn.dart';
import 'inference.dart';
import 'platform.dart';
import 'slot.dart';
import 'wardrobe_draft.dart';

/// 基于已有 `local_preferences` 表的本地状态存储（JSON，无迁移）。
class SqlitePreferencesStorage implements UnifiedStorage {
  const SqlitePreferencesStorage();

  static const String _stateKey = 'unified_outfit_state';
  static const String _turnsKey = 'unified_outfit_turns';
  static const String _wornKey = 'unified_outfit_worn_log';

  Future<Map<String, String>> _read() async {
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'local_preferences',
        columns: ['id', 'value'],
        where: "id IN ('$_stateKey', '$_turnsKey', '$_wornKey')",
      );
      return {for (final r in rows) r['id'] as String: r['value'] as String};
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.insert(
        'local_preferences',
        {'id': key, 'value': value, 'updated_at': DateTime.now().toIso8601String()},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {
      // 存储未就绪时静默降级为内存态，不阻断首屏。
    }
  }

  @override
  Future<void> saveState(OutfitState state) async {
    final map = {for (final s in OutfitSlot.values) s.code: state.indexOf(s)};
    await _write(_stateKey, jsonEncode(map));
  }

  @override
  Future<OutfitState?> loadState() async {
    final raw = (await _read())[_stateKey];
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
    await _write(
      _turnsKey,
      jsonEncode(turns.map((t) => {'role': t.role, 'text': t.text}).toList()),
    );
  }

  @override
  Future<List<ChatTurn>> loadTurns() async {
    final raw = (await _read())[_turnsKey];
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return [
        for (final item in decoded)
          ChatTurn(
            role: item['role'] as String,
            text: item['text'] as String,
          ),
      ];
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> saveWornLog(List<String> log) async {
    await _write(_wornKey, jsonEncode(log.take(60).toList()));
  }

  @override
  Future<List<String>> loadWornLog() async {
    final raw = (await _read())[_wornKey];
    if (raw == null || raw.isEmpty) return const [];
    try {
      return (jsonDecode(raw) as List<dynamic>).map((e) => e as String).toList();
    } catch (_) {
      return const [];
    }
  }
}

/// 从真实衣橱表统计每个部位件数（用于右上角小数字）。
class SqliteWardrobeCountSource implements WardrobeCountSource {
  const SqliteWardrobeCountSource();

  /// 现有分类码 -> 共享部位。
  static OutfitSlot? slotOf(String category, String subcategory, String name) {
    if (category == 'outer') return OutfitSlot.outer;
    if (category == 'top') return OutfitSlot.top;
    if (category == 'bottom') return OutfitSlot.bottom;
    if (category == 'shoes') return OutfitSlot.shoes;
    if (category == 'accessory') {
      if (subcategory.contains('帽') || name.contains('帽')) return OutfitSlot.hat;
      if (subcategory.contains('包') ||
          name.contains('包') ||
          subcategory.contains('袋') ||
          name.contains('袋')) {
        return OutfitSlot.bag;
      }
      return OutfitSlot.jewel;
    }
    return null;
  }

  @override
  Future<Map<OutfitSlot, int>> countsBySlot() async {
    final counts = {for (final s in OutfitSlot.values) s: 0};
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'wardrobe_items',
        columns: ['category', 'subcategory', 'name'],
        where: 'is_active = 1',
      );
      for (final row in rows) {
        final slot = slotOf(
          row['category'] as String? ?? '',
          row['subcategory'] as String? ?? '',
          row['name'] as String? ?? '',
        );
        if (slot != null) counts[slot] = (counts[slot] ?? 0) + 1;
      }
    } catch (_) {
      // 数据库未就绪时返回全 0，由演示目录兜底。
    }
    return counts;
  }
}

/// IO 平台实现。
class IoPlatformPort implements UnifiedPlatformPort {
  const IoPlatformPort();

  @override
  Future<DeviceCapabilities> detectCapabilities() async {
    // 保守默认：T1 端侧轻量档；真实内存与模型就绪状态由
    // PerformanceSettings / ModelManager 在下一步接入后精调。
    final ram = Platform.isAndroid || Platform.isIOS ? 4.0 : 8.0;
    return DeviceCapabilities(ramGb: ram, web: false, localLlmReady: false);
  }

  @override
  UnifiedStorage createStorage() => const SqlitePreferencesStorage();

  @override
  WardrobeCountSource createCountSource() => const SqliteWardrobeCountSource();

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
    try {
      final db = await DatabaseHelper.instance.database;
      final now = DateTime.now().toIso8601String();
      await db.insert('wardrobe_items', {
        'id': const Uuid().v4(),
        'name': draft.name,
        'category': draft.category,
        'subcategory': '',
        'color': draft.color,
        'color_hex': draft.colorHex,
        'material': '',
        'fit': '',
        'pattern': 'solid',
        'season': '',
        'style': '',
        'custom_tags': '[]',
        'ai_suggested_category': draft.category,
        'is_ai_verified': 1,
        'measurements': '',
        'image_path': '',
        'thumb_path': '',
        'standardized_image_path': '',
        'storage_room': '',
        'storage_furniture': '',
        'storage_zone': '',
        'storage_layer': '',
        'zone_id': '',
        'wear_count': 0,
        'wash_count': 0,
        'is_active': 1,
        'status': 'clean',
        'last_worn_date': '',
        'batch_id': '',
        'status_changed_at': '',
        'image_hash': '',
        'created_at': now,
        'updated_at': now,
      });
    } catch (_) {
      // 存储未就绪时静默降级，不阻断拍照反馈。
    }
  }

  @override
  Future<Map<String, dynamic>> tagCounts() async {
    final byStyle = <String, int>{};
    final byCategory = <String, int>{};
    final byColor = <String, int>{};
    int total = 0;
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'wardrobe_items',
        columns: ['style', 'category', 'color', 'is_active'],
        where: 'is_active = 1',
      );
      const categories = {
        'top': '上衣', 'bottom': '下装', 'outer': '外套',
        'shoes': '鞋', 'bag': '包', 'accessory': '配饰',
      };
      for (final row in rows) {
        total++;
        final style = (row['style'] as String?)?.trim();
        if (style != null && style.isNotEmpty) {
          byStyle[style] = (byStyle[style] ?? 0) + 1;
        }
        final cat = categories[row['category']];
        if (cat != null) byCategory[cat] = (byCategory[cat] ?? 0) + 1;
        final color = (row['color'] as String?)?.trim();
        if (color != null && color.isNotEmpty) {
          byColor[color] = (byColor[color] ?? 0) + 1;
        }
      }
    } catch (_) {}
    return {
      'total': total,
      'by_style': byStyle,
      'by_category': byCategory,
      'by_color': byColor,
    };
  }

  @override
  Future<List<WardrobeEntry>> entriesForSlot(OutfitSlot slot) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'wardrobe_items',
        columns: [
          'id', 'name', 'category', 'subcategory', 'color', 'status',
          'image_path', 'thumb_path', 'standardized_image_path',
          'storage_room', 'storage_furniture', 'storage_zone', 'storage_layer', 'zone_id',
        ],
        where: 'is_active = 1',
      );
      final out = <WardrobeEntry>[];
      for (final r in rows) {
        final found = SqliteWardrobeCountSource.slotOf(
          r['category'] as String? ?? '',
          r['subcategory'] as String? ?? '',
          r['name'] as String? ?? '',
        );
        if (found != slot) continue;
        final zid = r['zone_id'] as String? ?? '';
        String photo = '';
        final zones = <ZoneRect>[];
        if (zid.isNotEmpty) {
          try {
            final zrows = await db.query('storage_zone', where: 'id = ?', whereArgs: [zid]);
            if (zrows.isNotEmpty) {
              final fid = zrows.first['furniture_id'] as String;
              final frows = await db.query('storage_furniture', where: 'id = ?', whereArgs: [fid]);
              if (frows.isNotEmpty) photo = frows.first['photo_path'] as String? ?? '';
              final all = await db.query('storage_zone', where: 'furniture_id = ?', whereArgs: [fid]);
              for (final z in all) {
                zones.add(ZoneRect(
                  id: z['id'] as String,
                  name: z['zone_name'] as String,
                  x1: (z['x1'] as num?)?.toDouble() ?? 0,
                  y1: (z['y1'] as num?)?.toDouble() ?? 0,
                  x2: (z['x2'] as num?)?.toDouble() ?? 0,
                  y2: (z['y2'] as num?)?.toDouble() ?? 0,
                ));
              }
            }
          } catch (_) {}
        }
        out.add(WardrobeEntry(
          id: r['id'] as String,
          name: r['name'] as String,
          color: r['color'] as String? ?? '',
          room: r['storage_room'] as String? ?? '',
          furniture: r['storage_furniture'] as String? ?? '',
          zone: r['storage_zone'] as String? ?? '',
          layer: r['storage_layer'] as String? ?? '',
          imagePath: (r['standardized_image_path'] as String?)?.isNotEmpty == true
              ? r['standardized_image_path'] as String
              : (r['thumb_path'] as String?)?.isNotEmpty == true
                  ? r['thumb_path'] as String
                  : r['image_path'] as String?,
          status: r['status'] as String? ?? 'clean',
          zoneId: zid,
          photoPath: photo,
          zones: zones,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}

UnifiedPlatformPort createPlatformPort() => const IoPlatformPort();
