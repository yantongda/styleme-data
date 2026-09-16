import 'dart:async';

import '../core/constants.dart';
import '../core/database_helper.dart';
import '../core/voice_capture_parser.dart';
import '../models/location_history.dart';
import '../models/wardrobe_item.dart';
import '../services/voice_service.dart';

/// 语音整理意图。
///
/// - [move]：移动位置（如「把蓝色衬衫移到衣柜第二层」）；
/// - [moveLike]：复制到另一件的位置（如「把X放到和Z一起」→ 用 Z 的位置）；
/// - [markWorn]：标记为今日已穿（status=worn_today + 记录日期）；
/// - [markClean]：标记为已洗（status=clean）；
/// - [markDamaged]：标记为破损（status=damaged）；
/// - [donate]：捐赠（status=donated + is_active=false）；
/// - [duplicate]：复制一件（新增记录，换 id；可改色；图片复用原路径）；
/// - [remove]：删除一件（软删除，is_active=false）。
enum MaintenanceIntent {
  move,
  moveLike,
  markWorn,
  markClean,
  markDamaged,
  donate,
  duplicate,
  remove
}

/// 维护指令解析结果。
class MaintenanceCommand {
  /// 识别出的意图。
  final MaintenanceIntent intent;

  /// 主体描述（颜色 + 品类名，如「蓝色衬衫」）；用于匹配衣橱里的单品。
  final String subject;

  /// 主体颜色（如「蓝色」）；可能为空。
  final String color;

  /// 主体品类词（如「衬衫」）；可能为空。
  final String itemWord;

  /// 目标位置（仅 move 有效），已按四级联动字段拆分。
  final StorageLocation target;

  /// 复刻同款时指定的新颜色（如「颜色改成红色」→ '红色'）；可能为空。
  final String newColor;

  /// 「放到和Z一起」中作为参照的另一件单品描述（Z）；可能为空。
  final String likeSubject;

  const MaintenanceCommand({
    required this.intent,
    this.subject = '',
    this.color = '',
    this.itemWord = '',
    this.target = const StorageLocation(),
    this.newColor = '',
    this.likeSubject = '',
  });
}

/// 语音整理：解析 → 本地模糊匹配 → 仅更新位置/状态字段 → TTS 播报。
///
/// 设计约束（与隐私红线一致）：
/// - 纯本地模糊匹配（contains），暂不接 LLM；
/// - 更新走 [DatabaseHelper.updateItemFields]（**只改 position/status 字段，
///   绝不触碰 image_path / thumb_path**）；
/// - TTS 反馈经 [VoiceService.instance.speak]，全程端侧。
///
/// 位置字段映射（schema 无独立 position/status 列）：
/// - position → `storage_room / storage_furniture / storage_zone /
///   storage_layer / zone_id`；
/// - status → `wear_count / wash_count / is_active`。
class MaintenanceHandler {
  MaintenanceHandler._();

  /// 全局单例。
  static final MaintenanceHandler instance = MaintenanceHandler._();

  /// 动作关键词 → 意图（按优先级：先危险/破坏类，再状态类，最后移动）。
  static const List<(MaintenanceIntent, List<String>)> _intentRules =
      <(MaintenanceIntent, List<String>)>[
    (MaintenanceIntent.remove, <String>['删掉', '删除', '扔了', '扔掉']),
    (MaintenanceIntent.markDamaged, <String>['损坏', '坏了', '破了', '丢了', '丢失']),
    (MaintenanceIntent.donate, <String>['捐了', '捐掉', '捐赠', '送人', '送给']),
    (MaintenanceIntent.markClean, <String>['洗了', '清洗', '洗干净']),
    (MaintenanceIntent.markWorn, <String>['穿了', '今天穿', '穿过了']),
    (MaintenanceIntent.duplicate, <String>['复制', '再建一件', '再来一件', '复刻']),
    (MaintenanceIntent.move, <String>['移到', '挪到', '放到', '搬到', '挂到', '收到', '放进']),
  ];

  /// 「放到和Z一起」类连接词（用于 moveLike 识别）。
  static const List<String> _likeConnectors = <String>['和', '跟', '同', '与'];

  /// 解析一句话，提取（意图, 主体, 目标位置）。
  ///
  /// 示例：
  /// - 「把蓝色衬衫移到衣柜第二层」→ move，主体「蓝色衬衫」，目标「主卧>衣柜>第2层」；
  /// - 「把X放到和Z一起」→ moveLike，主体「X」，likeSubject「Z」；
  /// - 「白色T恤穿过了」→ markWorn，主体「白色T恤」；
  /// - 「洗了这件灰色牛仔裤」→ markClean，主体「灰色牛仔裤」；
  /// - 「黑色夹克丢了」→ markDamaged，主体「黑色夹克」；
  /// - 「复制这件X，颜色改成红色」→ duplicate，newColor「红色」。
  static MaintenanceCommand parseMaintenanceIntent(String transcript) {
    final String t = transcript.trim();
    if (t.isEmpty) {
      return const MaintenanceCommand(intent: MaintenanceIntent.move);
    }

    // 0) 复刻同款的新颜色（「颜色改成红色」/「换成蓝色」）。
    String newColor = '';
    for (final String c in kColorMap.keys) {
      if (t.contains(c) &&
          (t.contains('改成') || t.contains('换成') || t.contains('调成'))) {
        newColor = c;
        break;
      }
    }

    // 1) 意图：先识别 moveLike（「…和Z一起」），否则动作关键词 contains 匹配。
    MaintenanceIntent intent = MaintenanceIntent.move;
    String likeSubject = '';
    final bool isLike = t.contains('一起') &&
        _likeConnectors.any((String c) => t.contains(c));
    if (isLike) {
      intent = MaintenanceIntent.moveLike;
      // likeSubject = 连接词之后、『一起』之前的片段（参照单品 Z）。
      int connIdx = -1;
      for (final String c in _likeConnectors) {
        final int idx = t.indexOf(c);
        if (idx >= 0 && (connIdx < 0 || idx < connIdx)) connIdx = idx;
      }
      final int end = t.indexOf('一起');
      if (connIdx >= 0 && end > connIdx) {
        likeSubject = t.substring(connIdx + 1, end).trim();
      }
    } else {
      bool matched = false;
      for (final (MaintenanceIntent i, List<String> words) in _intentRules) {
        for (final String w in words) {
          if (t.contains(w)) {
            intent = i;
            matched = true;
            break;
          }
        }
        if (matched) break;
      }
    }

    // 2) 主体：先定位品类词，再取紧邻其前的颜色（如「蓝色衬衫」→ 蓝色），
    //    避免一句话含多个颜色时（如「把蓝色衬衫放到和黑色牛仔裤一起」）
    //    误把参照件颜色当作主体颜色，导致匹配到错误的单品。
    String itemWord = '';
    for (final Map<String, String> subs in kSubcategoryMap.values) {
      for (final String label in subs.values) {
        if (t.contains(label)) {
          itemWord = label;
          break;
        }
      }
      if (itemWord.isNotEmpty) break;
    }
    // 品类词兜底。
    if (itemWord.isEmpty) {
      const List<String> catWords = <String>[
        '上衣', '上装', 'T恤', '衬衫', '毛衣', '卫衣', '外套', '大衣',
        '裤子', '牛仔裤', '裙子', '鞋', '运动鞋', '皮鞋', '靴子',
        '配饰', '包', '帽子', '围巾', '腰带',
      ];
      for (final String w in catWords) {
        if (t.contains(w)) {
          itemWord = w;
          break;
        }
      }
    }
    final String color = _colorBeforeSubject(t, itemWord);
    final String subject = '$color$itemWord'.trim();

    // 3) 目标位置（仅 move 时解析）。
    StorageLocation target = const StorageLocation();
    if (intent == MaintenanceIntent.move) {
      target = VoiceCaptureParser.parseStorageLocation(t);
    }

    return MaintenanceCommand(
      intent: intent,
      subject: subject,
      color: color,
      itemWord: itemWord,
      target: target,
      newColor: newColor,
      likeSubject: likeSubject,
    );
  }

  /// 自增标记：buildUpdate 为 wear/wash 计数放置该哨兵，handleMaintenance
  /// 读取当前值 +1 后替换为真实整数。暴露为公开以便测试断言。
  static const String incrementMarker = '__INCREMENT__';

  /// 生成对应的 SQLCipher 更新语句（仅更新 position 或 status 字段）。
  ///
  /// 返回 (字段映射, 是否影响在柜状态)。位置字段在 [target] 为空时回退为
  /// 空串（表示不再绑定分区），但绝不动 image_path / thumb_path。
  ///
  /// 状态语义（显式 [WardrobeItem.status]，推荐引擎仅推 clean）：
  /// - markWorn  → status='worn_today' + last_worn_date=今天；
  /// - markClean → status='clean'；
  /// - markDamaged → status='damaged' 且 is_active=0（移出在柜，不参与推荐/穿搭）；
  /// - donate    → status='donated' + is_active=0（移出在柜/推荐）。
  static ({Map<String, Object?> fields, bool touchesActive}) buildUpdate(
    MaintenanceCommand cmd,
  ) {
    final Map<String, Object?> fields = <String, Object?>{
      // 任何状态变更都会把「今日已穿」清掉（除非本次正是 markWorn）。
    };
    bool touchesActive = false;
    switch (cmd.intent) {
      case MaintenanceIntent.move:
        fields['storage_room'] = cmd.target.room;
        fields['storage_furniture'] = cmd.target.furniture;
        fields['storage_zone'] = cmd.target.zone;
        fields['storage_layer'] = cmd.target.layer;
        break;
      case MaintenanceIntent.markWorn:
        fields['status'] = kStatusWornToday;
        fields['last_worn_date'] =
            DateTime.now().toIso8601String().substring(0, 10);
        fields['wear_count'] = incrementMarker;
        break;
      case MaintenanceIntent.markClean:
        fields['status'] = kStatusClean;
        fields['wash_count'] = incrementMarker;
        break;
      case MaintenanceIntent.markDamaged:
        // 损坏/丢失：移出在柜（is_active=0），不再参与推荐与穿搭；
        // 数据仍保留（软删除），可在「丢失/损坏」视图查看。
        fields['status'] = kStatusDamaged;
        fields['is_active'] = 0;
        touchesActive = true;
        break;
      case MaintenanceIntent.donate:
        fields['status'] = kStatusDonated;
        fields['is_active'] = 0;
        touchesActive = true;
        break;
      case MaintenanceIntent.moveLike:
      case MaintenanceIntent.duplicate:
      case MaintenanceIntent.remove:
        // moveLike 在 handleMaintenance 直接处理（需读取参照件位置）；
        // duplicate / remove 走 insertItem / 软删除，不在此生成字段。
        break;
    }
    // 任何状态变更都同步写入「状态变更时间」，保证 status_changed_at 语义成立
    // （此前 markWorn / markClean / markDamaged / donate 漏写该列，导致后续
    // 无法按最近状态变更时间排序 / 展示）。
    if (fields.containsKey('status')) {
      fields['status_changed_at'] = DateTime.now().toIso8601String();
    }
    return (fields: fields, touchesActive: touchesActive);
  }

  /// 处理一句话维护指令：解析 → 匹配单品 → 更新 DB → TTS 播报。
  ///
  /// 返回播报文本（供调用方/测试校验）；识别不到主体或匹配不到单品时，
  /// 播报对应提示并返回 null。
  ///
  /// [db] 可注入（测试用），默认 [DatabaseHelper.instance]；[speak] 可注入
  /// （测试用），默认走 [VoiceService.instance.speak]。
  static Future<String?> handleMaintenance(
    String transcript, {
    DatabaseHelper? db,
    Future<void> Function(String text)? speak,
  }) async {
    final DatabaseHelper helper = db ?? DatabaseHelper.instance;
    final Future<void> Function(String) tts =
        speak ?? VoiceService.instance.speak;

    final MaintenanceCommand cmd = parseMaintenanceIntent(transcript);

    // 复制：直接新增一条记录（新 id，复用图片路径；可改色）。
    if (cmd.intent == MaintenanceIntent.duplicate) {
      final List<WardrobeItem> items = await helper.getAllItems();
      final WardrobeItem? src = _match(items, cmd.subject, cmd.color, cmd.itemWord);
      if (src == null) {
        final String msg =
            '没找到要复制的${cmd.subject.isEmpty ? '衣服' : cmd.subject}。';
        await tts(msg);
        return msg;
      }
      // 复刻同款改色：newColor 非空时覆盖颜色与色值（色值取色板，未命中留空）。
      final String newColor = cmd.newColor;
      final String newColorHex =
          newColor.isNotEmpty ? (kColorMap[newColor] ?? '') : src.colorHex;
      final WardrobeItem copy = WardrobeItem.create(
        name: newColor.isNotEmpty
            ? newColor + (src.name.replaceFirst(src.color, ''))
            : src.name,
        category: src.category,
        subcategory: src.subcategory,
        color: newColor.isNotEmpty ? newColor : src.color,
        colorHex: newColorHex,
        material: src.material,
        fit: src.fit,
        pattern: src.pattern,
        season: src.season,
        imagePath: src.imagePath,
        thumbPath: src.thumbPath,
        storageRoom: src.storageRoom,
        storageFurniture: src.storageFurniture,
        storageZone: src.storageZone,
        storageLayer: src.storageLayer,
        zoneId: src.zoneId,
      );
      await helper.insertItem(copy);
      final String label = cmd.subject.isEmpty ? src.name : cmd.subject;
      final String msg = newColor.isNotEmpty
          ? '已复制一件$label，并改成$newColor。'
          : '已复制一件$label。';
      await tts(msg);
      return msg;
    }

    // 删除：仅标记为丢失（软删除，保留图片与数据）。
    if (cmd.intent == MaintenanceIntent.remove) {
      final List<WardrobeItem> items = await helper.getAllItems();
      final WardrobeItem? src = _match(items, cmd.subject, cmd.color, cmd.itemWord);
      if (src == null) {
        final String msg =
            '没找到要删除的${cmd.subject.isEmpty ? '衣服' : cmd.subject}。';
        await tts(msg);
        return msg;
      }
      await helper.updateItemFields(src.id, <String, Object?>{'is_active': 0});
      final String label = cmd.subject.isEmpty ? src.name : cmd.subject;
      final String msg = '已将$label标记为不在柜。';
      await tts(msg);
      return msg;
    }

    // 复制到另一件的位置（「把X放到和Z一起」→ 用 Z 的存放位置）。
    if (cmd.intent == MaintenanceIntent.moveLike) {
      final List<WardrobeItem> items = await helper.getAllItems();
      final WardrobeItem? src = _match(items, cmd.subject, cmd.color, cmd.itemWord);
      if (src == null) {
        final String msg =
            '没找到要移动的${cmd.subject.isEmpty ? '衣服' : cmd.subject}。';
        await tts(msg);
        return msg;
      }
      final (String likeColor, String likeItemWord) =
          _parseColorItemWord(cmd.likeSubject);
      final WardrobeItem? ref =
          _match(items, cmd.likeSubject, likeColor, likeItemWord);
      if (ref == null) {
        final String msg = '没找到「${cmd.likeSubject.isEmpty ? '参照衣服' : cmd.likeSubject}」'
            '的位置，无法复制。';
        await tts(msg);
        return msg;
      }
      await helper.updateItemFields(src.id, <String, Object?>{
        'storage_room': ref.storageRoom,
        'storage_furniture': ref.storageFurniture,
        'storage_zone': ref.storageZone,
        'storage_layer': ref.storageLayer,
        'zone_id': ref.zoneId,
      });
      await helper.insertLocationHistory(
        LocationHistory.create(
          itemId: src.id,
          fromZoneId: src.zoneId,
          toZoneId: ref.zoneId,
          changeType: LocationChangeType.move,
          note: '与${ref.name.isEmpty ? '参照件' : ref.name}同位置',
        ),
      );
      final String label = cmd.subject.isEmpty ? src.name : cmd.subject;
      final String msg = '已将$label放到和'
          '${ref.name.isEmpty ? '那件' : ref.name}一样的位置。';
      await tts(msg);
      return msg;
    }

    // 位置 / 状态更新。
    final List<WardrobeItem> items = await helper.getAllItems();
    final WardrobeItem? item =
        _match(items, cmd.subject, cmd.color, cmd.itemWord);
    if (item == null) {
      final String msg = '没找到${cmd.subject.isEmpty ? '你说的这件衣服' : cmd.subject}。';
      await tts(msg);
      return msg;
    }

    final ({Map<String, Object?> fields, bool touchesActive}) build =
        buildUpdate(cmd);

    // markWorn / markClean：对自增字段读当前值 +1。
    final Map<String, Object?> fields = <String, Object?>{...build.fields};
    for (final String key in <String>['wear_count', 'wash_count']) {
      if (fields[key] == MaintenanceHandler.incrementMarker) {
        final WardrobeItem? fresh = await helper.getItem(item.id);
        if (fresh == null) {
          const String msg = '更新失败，请重试。';
          await tts(msg);
          return msg;
        }
        final int current =
            key == 'wear_count' ? fresh.wearCount : fresh.washCount;
        fields[key] = current + 1;
      }
    }

    if (fields.isNotEmpty) {
      await helper.updateItemFields(item.id, fields);
    }

    // 位置变更写入位置历史（场景 A：把X移到Y 需记录 history）。
    if (cmd.intent == MaintenanceIntent.move) {
      final String note = <String>[
        if (cmd.target.furniture.isNotEmpty) cmd.target.furniture,
        if (cmd.target.zone.isNotEmpty) cmd.target.zone,
        if (cmd.target.layer.isNotEmpty) cmd.target.layer,
      ].join('');
      await helper.insertLocationHistory(
        LocationHistory.create(
          itemId: item.id,
          fromZoneId: item.zoneId,
          toZoneId: '',
          changeType: LocationChangeType.move,
          note: note.isEmpty ? '移动位置' : note,
        ),
      );
    }

    // 播报反馈。
    final String label = cmd.subject.isEmpty ? item.name : cmd.subject;
    final String msg = _feedback(cmd, label, item);
    await tts(msg);
    return msg;
  }

  /// 本地模糊匹配：优先「颜色+品类」完整命中；其次颜色；再其次品类词；
  /// 最后按名称 / 标签双向 contains（提升口语化描述的命中率）。
  static WardrobeItem? _match(
    List<WardrobeItem> items,
    String subject,
    String color,
    String itemWord,
  ) {
    if (items.isEmpty) return null;
    // 1) 完整「颜色+品类」或名称双向包含。
    if (subject.isNotEmpty) {
      for (final WardrobeItem it in items) {
        final String label = '${it.color}${_itemLabel(it)}';
        if (label.contains(subject) || subject.contains(label)) return it;
      }
      for (final WardrobeItem it in items) {
        if (it.name.contains(subject) || subject.contains(it.name)) return it;
      }
    }
    // 2) 颜色。
    if (color.isNotEmpty) {
      for (final WardrobeItem it in items) {
        if (it.color.contains(color) || color.contains(it.color)) return it;
      }
    }
    // 3) 品类词。
    if (itemWord.isNotEmpty) {
      for (final WardrobeItem it in items) {
        if (_itemLabel(it).contains(itemWord) ||
            itemWord.contains(_itemLabel(it))) {
          return it;
        }
      }
    }
    return null;
  }

  /// 从一句话解析颜色与品类词（供 moveLike 的参照件 Z 匹配）。
  static (String, String) _parseColorItemWord(String text) {
    String color = '';
    for (final String c in kColorMap.keys) {
      if (text.contains(c)) {
        color = c;
        break;
      }
    }
    String itemWord = '';
    for (final Map<String, String> subs in kSubcategoryMap.values) {
      for (final String label in subs.values) {
        if (text.contains(label)) {
          itemWord = label;
          break;
        }
      }
      if (itemWord.isNotEmpty) break;
    }
    return (color, itemWord);
  }

  /// 取主体颜色：优先取紧邻 [itemWord] 之前的颜色（如「蓝色衬衫」→ 蓝色），
  /// 否则取句中任意颜色；[itemWord] 为空时取句中首个颜色。
  ///
  /// 用于解决一句话含多个颜色时（如「把蓝色衬衫放到和黑色牛仔裤一起」）
  /// 主体颜色被误判为参照件颜色的问题——主体应取紧跟其品类词的颜色。
  static String _colorBeforeSubject(String text, String itemWord) {
    if (itemWord.isNotEmpty) {
      final int idx = text.indexOf(itemWord);
      if (idx > 0) {
        final String before = text.substring(0, idx);
        // 紧邻（endsWith）优先，符合口语「[颜色][品类]」结构。
        for (final String c in kColorMap.keys) {
          if (before.endsWith(c)) return c;
        }
        for (final String c in kColorMap.keys) {
          if (before.contains(c)) return c;
        }
      }
    }
    for (final String c in kColorMap.keys) {
      if (text.contains(c)) return c;
    }
    return '';
  }

  /// 单品的「品类中文」：优先子分类标签，回退分类标签。
  static String _itemLabel(WardrobeItem it) {
    final String sub =
        subcategoryLabel(it.category, it.subcategory);
    if (sub.isNotEmpty && sub != it.subcategory) return sub;
    return categoryLabel(it.category);
  }

  /// 生成播报文本。
  static String _feedback(
    MaintenanceCommand cmd,
    String label,
    WardrobeItem item,
  ) {
    switch (cmd.intent) {
      case MaintenanceIntent.move:
        final StorageLocation t = cmd.target;
        final List<String> parts = <String>[
          if (t.room.isNotEmpty) t.room,
          if (t.furniture.isNotEmpty) t.furniture,
          if (t.zone.isNotEmpty) t.zone,
          if (t.layer.isNotEmpty) t.layer,
        ];
        final String pos = parts.isEmpty ? item.storagePath : parts.join('');
        return pos.isEmpty
            ? '已将$label移至未指定位置。'
            : '已将$label移至$pos。';
      case MaintenanceIntent.markWorn:
        return '已记录$label穿了一次，共${item.wearCount + 1}次。';
      case MaintenanceIntent.markClean:
        return '已记录$label洗了一次，共${item.washCount + 1}次。';
      case MaintenanceIntent.markDamaged:
        return '已将$label标记为损坏或丢失。';
      case MaintenanceIntent.moveLike:
      case MaintenanceIntent.duplicate:
      case MaintenanceIntent.remove:
        return '';
      case MaintenanceIntent.donate:
        return '已将$label捐赠，已从衣橱移除。';
    }
  }
}
