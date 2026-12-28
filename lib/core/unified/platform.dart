/// 全端平台抽象层：核心契约在端侧，存储 / 能力 / 目录按平台适配。
///
/// 通过条件导入，Web 构建不会拉入 dart:io 与原生数据库插件；
/// 手机 / 桌面 / 网页对上层的 [UnifiedPlatformPort] 接口完全一致。
library;

import 'chat_turn.dart';
import 'inference.dart';
import 'slot.dart';
import 'wardrobe_draft.dart';
import 'platform_io.dart' if (dart.library.html) 'platform_web.dart' as impl;

/// 收纳照片上的归一化分区矩形（0..1），与旧 ZoneHighlightOverlay 坐标一致。
class ZoneRect {
  const ZoneRect({
    required this.id,
    required this.name,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  final String id;
  final String name;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
}

/// 本机衣橱中某一件单品的精简视图（用于「件数 → 单品 → 位置」下钻）。
class WardrobeEntry {
  const WardrobeEntry({
    required this.id,
    required this.name,
    required this.color,
    required this.room,
    required this.furniture,
    required this.zone,
    required this.layer,
    this.imagePath,
    this.status = 'clean',
    this.zoneId = '',
    this.photoPath = '',
    this.zones = const [],
  });

  final String id;
  final String name;
  final String color;
  final String room;
  final String furniture;
  final String zone;
  final String layer;
  final String? imagePath;
  final String status;
  final String zoneId;
  final String photoPath;
  final List<ZoneRect> zones;

  String get locationSummary {
    final parts = [room, furniture, zone, layer].where((s) => s.isNotEmpty);
    return parts.isEmpty ? '尚未记录位置' : parts.join(' · ');
  }
}

/// 统一状态持久化接口（无账号、仅设备本地）。
abstract class UnifiedStorage {
  Future<void> saveState(OutfitState state);
  Future<OutfitState?> loadState();
  Future<void> appendTurn(ChatTurn turn);
  Future<List<ChatTurn>> loadTurns();

  /// 穿着/洗护周期记录（本机，格式 "yyyy-MM-dd|slotIndexes"）。
  Future<void> saveWornLog(List<String> log) async {}
  Future<List<String>> loadWornLog() async => const [];
}

/// 内存实现：Web 首版与单元测试兜底，零平台依赖。
class InMemoryUnifiedStorage implements UnifiedStorage {
  OutfitState? _state;
  final List<ChatTurn> _turns = [];
  List<String> _wornLog = [];

  @override
  Future<void> saveState(OutfitState state) async {
    _state = state;
  }

  @override
  Future<OutfitState?> loadState() async => _state;

  @override
  Future<void> appendTurn(ChatTurn turn) async {
    _turns.add(turn);
  }

  @override
  Future<List<ChatTurn>> loadTurns() async => List.unmodifiable(_turns);

  @override
  Future<void> saveWornLog(List<String> log) async {
    _wornLog = List.unmodifiable(log);
  }

  @override
  Future<List<String>> loadWornLog() async => List.unmodifiable(_wornLog);
}

/// 真实衣橱「小数字」数据源：返回每个部位在衣橱中的件数。
abstract class WardrobeCountSource {
  Future<Map<OutfitSlot, int>> countsBySlot();
}

/// 空数据源（Web / 测试）：全部返回 0，由演示目录提供初始值。
class EmptyWardrobeCountSource implements WardrobeCountSource {
  const EmptyWardrobeCountSource();

  @override
  Future<Map<OutfitSlot, int>> countsBySlot() async => {
        for (final slot in OutfitSlot.values) slot: 0,
      };
}

/// 平台能力端口：能力探测、存储、目录数据源、图片选择。
abstract class UnifiedPlatformPort {
  Future<DeviceCapabilities> detectCapabilities();
  UnifiedStorage createStorage();
  WardrobeCountSource createCountSource();

  /// 拍照 / 选图入口；各端实现自己的 picking 方式，返回本地路径。
  Future<String?> pickImage();

  /// 拍照 / 选图字节（跨手机 / 桌面 / Web 的统一入口，供端侧识色建档）。
  Future<List<int>?> pickImageBytes();

  /// 保存一件自动建档单品到本机衣橱。
  Future<void> saveWardrobeItem(WardrobeDraft draft);

  /// 按标签分组统计本机衣橱件数（风格 / 品类 / 色系），供图鉴页显示。
  Future<Map<String, dynamic>> tagCounts() async => const {
        'total': 0,
        'by_style': <String, int>{},
        'by_category': <String, int>{},
        'by_color': <String, int>{},
      };

  /// 按部位查询本机衣橱单品明细（含位置），供「小数字 → 件数 → 位置」下钻。
  Future<List<WardrobeEntry>> entriesForSlot(OutfitSlot slot) async => const [];
}

/// 当前平台的适配实现（条件导入解析）。
UnifiedPlatformPort get unifiedPlatform => impl.createPlatformPort();

/// 把真实衣橱件数合并进授权目录，生成「衣橱里有几件」小数字。
///
/// 仅替换小数字与可用选项，不改动授权图与推荐语义；
/// 无本地数据时原样保留演示目录，保证零录入首屏仍完整可用。
Map<OutfitSlot, SlotCandidates> mergeWardrobeCounts(
  Map<OutfitSlot, SlotCandidates> base,
  Map<OutfitSlot, int> counts,
) {
  final result = <OutfitSlot, SlotCandidates>{};
  for (final slot in OutfitSlot.values) {
    final candidates = base[slot]!;
    final count = counts[slot] ?? 0;
    result[slot] = SlotCandidates(
      slot: slot,
      options: [
        for (var i = 0; i < candidates.options.length; i++)
          candidates.options[i].copyWith(
            countInWardrobe: count > 0 ? count : candidates.options[i].countInWardrobe,
          ),
      ],
    );
  }
  return result;
}
