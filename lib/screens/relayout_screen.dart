import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../core/batch_assign_parser.dart';
import '../core/constants.dart';
import '../core/database_helper.dart';
import '../core/image_processor.dart';
import '../models/location_history.dart';
import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';
import '../providers/storage_provider.dart';
import '../providers/wardrobe_provider.dart';
import '../services/location_service.dart';
import '../services/offline_asr_service.dart';
import '../services/permission_service.dart';
import '../services/piper_tts_service.dart';
import '../services/zone_detection_service.dart';
import '../widgets/app_button.dart';
import '../widgets/zone_highlight_overlay.dart';

/// 语音入口模式：确认应用 vs 批量归位指派。
enum _VoiceMode {
  /// 「对 / 确认」→ 应用全部变更。
  confirm,

  /// 「A区都是衬衫」→ 批量指派。
  batch,
}

/// 重新布置衣柜（分区自动更新）。
///
/// 流程：
/// 1. 重新拍摄衣柜照片（也可沿用当前照片）；
/// 2. 自动检测分区（复用 [ZoneDetectionService]，isolate）；
/// 3. 特征匹配：照片各分区颜色直方图 vs 衣橱单品 colorHex → 自动识别分区内衣物；
/// 4. 识别未覆盖的单品按**最近一次位置历史智能预判**（绿色 ⚑ 标识）；
/// 5. 展示结果（分区 → 衣物列表）供确认/修正；支持语音批量归位
///    （「A区挂杆都是衬衫」「鞋子都在鞋柜第2层」）与手动调整；
/// 6. 确认后批量更新单品位置并写 location_history（relayout）——
///    可点「应用」，也可直接说「对」语音确认。
///
/// 所有处理本地完成，零网络。
class RelayoutScreen extends ConsumerStatefulWidget {
  final StorageFurniture furniture;

  const RelayoutScreen({super.key, required this.furniture});

  @override
  ConsumerState<RelayoutScreen> createState() => _RelayoutScreenState();
}

class _RelayoutScreenState extends ConsumerState<RelayoutScreen> {
  String _photoPath = '';
  bool _detecting = false;
  bool _identifying = false;
  bool _applying = false;
  String? _error;

  /// 当前分区（重新布置后替换 storage_zone 表）。
  List<StorageZone> _zones = <StorageZone>[];

  /// 分区识别结果：zoneId → itemId 列表。
  Map<String, List<String>> _assignments = <String, List<String>>{};

  /// 由**位置历史预判**（而非照片识别）得到的单品 id 集合，
  /// 用于绿色「预判」标识与照片高亮，用户可一键纠正。
  final Set<String> _predictedIds = <String>{};

  // ==================== 语音（确认 / 批量归位） ====================

  final OfflineAsrService _asr = OfflineAsrService.instance;
  _VoiceMode? _listeningMode;
  String _voiceInterim = '';

  /// 用于手动拖拽修正的选中项（zoneId → 暂存）。
  String? _manualZoneId;

  @override
  void initState() {
    super.initState();
    _photoPath = widget.furniture.photoPath;
    // 载入已有分区作为基线（用户可沿用或重拍）。
    Future<void>(() async {
      final List<StorageZone> existing = await DatabaseHelper.instance
          .getZonesForFurniture(widget.furniture.id);
      if (existing.isNotEmpty && mounted) {
        setState(() => _zones = existing);
      } else if (mounted) {
        await _detectZones();
      }
    });
  }

  // ==================== 拍摄 / 检测 ====================

  Future<void> _retakePhoto() async {
    final bool? useCamera = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => SimpleDialog(
        title: const Text('重新拍摄 / 选择照片'),
        children: <Widget>[
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const ListTile(
              leading: Icon(Icons.photo_camera_outlined),
              title: Text('拍照'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const ListTile(
              leading: Icon(Icons.photo_library_outlined),
              title: Text('从相册选择'),
            ),
          ),
        ],
      ),
    );
    if (useCamera == null) return;

    if (useCamera) {
      final bool granted =
          await PermissionService.instance.requestCamera();
      if (!granted) return;
    }
    final XFile? xfile = await ImagePicker().pickImage(
      source: useCamera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (xfile == null) return;
    final String path =
        await ImageProcessor.instance.saveFurniturePhoto(File(xfile.path));
    if (!mounted) return;
    setState(() {
      _photoPath = path;
      _error = null;
    });
    await _detectZones();
  }

  Future<void> _detectZones() async {
    if (_photoPath.isEmpty) return;
    setState(() {
      _detecting = true;
      _error = null;
    });
    try {
      final File f = File(_photoPath);
      final Uint8List bytes = await f.readAsBytes();
      final ZoneDetectionResult result =
          await ZoneDetectionService.detect(bytes);
      final List<DetectedZone> detected = ZoneDetectionService
          .buildZonesFromLines(result.horizontalLines, result.verticalLines)
          .where(ZoneDetectionService.isValidZone)
          .toList();
      if (!mounted) return;
      if (detected.isEmpty) {
        setState(() {
          _detecting = false;
          _error = '未能自动检测分区，请手动调整或用下方按钮沿用旧分区';
        });
        return;
      }
      // 检测分区 → StorageZone（临时 id 前缀，保存时生成正式 id）。
      final DateTime now = DateTime.now();
      setState(() {
        _zones = <StorageZone>[
          for (int i = 0; i < detected.length; i++)
            StorageZone(
              id: 'tmp_${widget.furniture.id}_$i',
              furnitureId: widget.furniture.id,
              zoneName: detected[i].name,
              zoneType: detected[i].zoneType,
              x1: detected[i].x1,
              y1: detected[i].y1,
              x2: detected[i].x2,
              y2: detected[i].y2,
              sortOrder: i,
              createdAt: now,
              updatedAt: now,
            ),
        ];
        _detecting = false;
      });
      await _identify();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _detecting = false;
        _error = '检测失败：$e';
      });
    }
  }

  // ==================== 分区衣物识别 ====================

  Future<void> _identify() async {
    if (_photoPath.isEmpty || _zones.isEmpty) return;
    final List<WardrobeItem> items =
        ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
    if (items.isEmpty) {
      setState(() => _assignments = <String, List<String>>{});
      return;
    }
    setState(() {
      _identifying = true;
      _error = null;
    });
    try {
      final File f = File(_photoPath);
      final Uint8List bytes = await f.readAsBytes();
      final ZoneItemAssignment raw = await LocationService.identifyItemsInZones(
        photoBytes: bytes,
        zones: <DetectedZoneLike>[
          for (final StorageZone z in _zones)
            DetectedZoneLike(
              key: z.id,
              x1: z.x1,
              y1: z.y1,
              x2: z.x2,
              y2: z.y2,
            ),
        ],
        items: items,
      );
      if (!mounted) return;
      setState(() {
        _assignments = raw;
        _identifying = false;
      });
      // 识别未覆盖的单品 → 按最近一次位置历史智能预判。
      await _prefillFromHistory(items);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _identifying = false;
        _error = '识别失败：$e（可手动拖拽分配）';
      });
    }
  }

  // ==================== 历史预判 ====================

  /// 基于**最近一次 location_history** 智能预判识别未覆盖的单品位置。
  ///
  /// 匹配链：单品 → 最新历史 to_zone_id → 当前分区（优先按 id 直接命中——
  /// 上次布置后未重拍的场景；重拍后分区 id 会变，回退按**分区名**匹配，
  /// 默认命名 A区/B区… 与用户自定义名通常跨布置保持一致）。
  /// 预判结果与识别结果合并展示，应用前均可手动纠正；失败静默跳过，
  /// 不影响识别 + 手动分配主流程。
  Future<void> _prefillFromHistory(List<WardrobeItem> items) async {
    if (_zones.isEmpty || items.isEmpty) return;
    try {
      final List<StorageZone> oldZones = await DatabaseHelper.instance
          .getZonesForFurniture(widget.furniture.id);
      final Map<String, String> oldNameById = <String, String>{
        for (final StorageZone z in oldZones) z.id: z.zoneName,
      };
      final Map<String, LocationHistory> latest =
          await DatabaseHelper.instance.latestLocationHistoryByItems();
      final Set<String> curZoneIds = <String>{
        for (final StorageZone z in _zones) z.id,
      };
      final Map<String, String> curZoneIdByName = <String, String>{
        for (final StorageZone z in _zones) z.zoneName: z.id,
      };
      final Set<String> assigned = <String>{
        for (final List<String> ids in _assignments.values) ...ids,
      };
      final Map<String, List<String>> merged =
          Map<String, List<String>>.of(_assignments);
      final Set<String> predicted = <String>{};
      for (final WardrobeItem it in items) {
        if (assigned.contains(it.id)) continue; // 照片识别已覆盖。
        final LocationHistory? h = latest[it.id];
        if (h == null || h.toZoneId.isEmpty) continue;
        // 1) 分区 id 直接命中（未重拍场景）。
        String? curZoneId =
            curZoneIds.contains(h.toZoneId) ? h.toZoneId : null;
        // 2) 回退：旧分区名 → 当前同名分区。
        curZoneId ??= curZoneIdByName[oldNameById[h.toZoneId]];
        if (curZoneId == null) continue;
        merged.putIfAbsent(curZoneId, () => <String>[]).add(it.id);
        predicted.add(it.id);
      }
      if (!mounted) return;
      setState(() {
        _assignments = merged;
        _predictedIds
          ..clear()
          ..addAll(predicted);
      });
    } catch (_) {
      // 预判失败不影响主流程。
    }
  }

  // ==================== 手动分配 ====================

  /// 把某件单品手动分配到指定分区（从其他分区移除）。
  void _manualAssign(String itemId, String zoneId) {
    setState(() {
      // 从所有分区移除该单品。
      for (final List<String> ids in _assignments.values) {
        ids.remove(itemId);
      }
      _assignments.putIfAbsent(zoneId, () => <String>[]).add(itemId);
      _predictedIds.remove(itemId); // 人工纠正后不再标记为预判。
    });
  }

  void _manualUnassign(String itemId) {
    setState(() {
      for (final List<String> ids in _assignments.values) {
        ids.remove(itemId);
      }
      _predictedIds.remove(itemId);
    });
  }

  // ==================== 语音交互 ====================

  @override
  void dispose() {
    _asr.cancelListening();
    super.dispose();
  }

  /// 按住/点击开始聆听（[mode] 决定语义：确认 or 批量归位）。
  Future<void> _startVoice(_VoiceMode mode) async {
    if (_listeningMode != null) return;
    final bool ok = await _asr.startListening(
      onResult: (String text, bool isFinal) {
        if (!mounted) return;
        setState(() => _voiceInterim = text);
        if (isFinal && text.trim().isNotEmpty) {
          _handleVoiceText(text.trim(), mode);
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _listeningMode = ok ? mode : null;
      _voiceInterim = '';
    });
  }

  Future<void> _stopVoice() async {
    await _asr.stopListening();
    if (mounted) setState(() => _listeningMode = null);
  }

  /// 语音结果分发：确认模式识别「对/取消」，批量模式走语句解析。
  Future<void> _handleVoiceText(String text, _VoiceMode mode) async {
    await _stopVoice();
    if (mode == _VoiceMode.confirm) {
      // 否定词优先判别（「不对」「取消」不能被「对」误吞）。
      final bool no = RegExp(r'不|取消|别|错|等一').hasMatch(text);
      final bool yes = !no &&
          (text.contains('对') ||
              text.contains('确认') ||
              text.contains('应用') ||
              text.contains('没错') ||
              RegExp(r'^(好的?|是|是的|嗯+|ok|okay)$', caseSensitive: false)
                  .hasMatch(text));
      if (yes) {
        unawaited(PiperTtsService.instance.speak('好的，正在应用'));
        await _apply();
      } else if (no) {
        unawaited(PiperTtsService.instance.speak('已取消，请继续调整'));
      } else {
        unawaited(PiperTtsService.instance.speak('没听清，可以说“对”应用，或“取消”'));
      }
      return;
    }
    // 批量归位：「A区挂杆都是衬衫」「鞋子都在鞋柜第2层」。
    final List<WardrobeItem> items = (ref.read(wardrobeProvider).value ??
            const <WardrobeItem>[])
        .where((WardrobeItem it) => it.isActive)
        .toList();
    final List<BatchAssignment> plan = parseBatchAssignments(
      text: text,
      zones: _zones,
      items: items,
      furnitureName: widget.furniture.name,
    );
    if (plan.isEmpty) {
      unawaited(PiperTtsService.instance
          .speak('没听清分区或衣物，例如“B区第2层是裤子”'));
      return;
    }
    setState(() {
      for (final BatchAssignment p in plan) {
        for (final String id in p.itemIds) {
          for (final List<String> ids in _assignments.values) {
            ids.remove(id);
          }
          _assignments.putIfAbsent(p.zoneId, () => <String>[]).add(id);
          _predictedIds.remove(id);
        }
      }
    });
    final String summary = plan
        .map((BatchAssignment p) =>
            '${p.itemIds.length}件${p.keyword}放到${p.zoneName}')
        .join('，');
    unawaited(PiperTtsService.instance.speak('好的，已把$summary，确认后点应用或说“对”'));
  }

  // ==================== 保存 ====================

  Future<void> _apply() async {
    if (_zones.isEmpty) return;
    setState(() => _applying = true);
    try {
      // 1) 替换家具照片与分区表（事务）。
      await DatabaseHelper.instance.updateFurniture(
        widget.furniture.copyWith(photoPath: _photoPath),
      );
      // 生成正式分区 id（替换 tmp_ 前缀），保持坐标/顺序。
      final DateTime now = DateTime.now();
      final Map<String, String> idMap = <String, String>{};
      final List<StorageZone> finalZones = <StorageZone>[
        for (int i = 0; i < _zones.length; i++)
          StorageZone.create(
            furnitureId: widget.furniture.id,
            zoneName: _zones[i].zoneName,
            zoneType: _zones[i].zoneType,
            x1: _zones[i].x1,
            y1: _zones[i].y1,
            x2: _zones[i].x2,
            y2: _zones[i].y2,
            sortOrder: i,
          ),
      ];
      for (int i = 0; i < _zones.length; i++) {
        idMap[_zones[i].id] = finalZones[i].id;
      }
      await DatabaseHelper.instance
          .replaceZones(widget.furniture.id, finalZones);

      // 2) 按识别结果批量更新单品位置 + 写历史。
      final List<WardrobeItem> all =
          ref.read(wardrobeProvider).value ?? const <WardrobeItem>[];
      final Map<String, WardrobeItem> byId = <String, WardrobeItem>{
        for (final WardrobeItem it in all) it.id: it,
      };
      final Map<String, StorageZone> zoneById = <String, StorageZone>{
        for (final StorageZone z in finalZones) z.id: z,
      };

      int moved = 0;
      await DatabaseHelper.instance.runInTransaction((Transaction txn) async {
        for (final MapEntry<String, List<String>> e in _assignments.entries) {
          final String finalZoneId = idMap[e.key] ?? e.key;
          final StorageZone? zone = zoneById[finalZoneId];
          if (zone == null) continue;
          for (final String itemId in e.value) {
            final WardrobeItem? it = byId[itemId];
            if (it == null) continue;
            await txn.update(
              'wardrobe_items',
              <String, Object?>{
                'zone_id': finalZoneId,
                'storage_furniture': widget.furniture.name,
                'storage_zone': zone.zoneName,
                'updated_at': now.toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: <Object?>[itemId],
            );
            await txn.insert(
              'location_history',
              LocationHistory.create(
                itemId: itemId,
                fromZoneId: it.zoneId,
                toZoneId: finalZoneId,
                changeType: LocationChangeType.relayout,
                changedAt: now,
                note: '重新布置',
              ).toMap(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            moved++;
          }
        }
      });

      // 3) 刷新状态并返回。
      ref.invalidate(storageProvider);
      ref.invalidate(wardrobeProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重新布置完成，已更新 $moved 件衣物的位置')),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _applying = false;
        _error = '保存失败：$e';
      });
    }
  }

  // ==================== 构建 ====================

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<WardrobeItem> all =
        ref.watch(wardrobeProvider).value ?? const <WardrobeItem>[];
    final Map<String, WardrobeItem> itemById = <String, WardrobeItem>{
      for (final WardrobeItem it in all) it.id: it,
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('重新布置衣柜'),
        actions: <Widget>[
          AppButton.compact(
            label: '应用',
            variant: AppButtonVariant.text,
            isDisabled:
                _detecting || _identifying || _applying || _zones.isEmpty,
            onPressedAsync: _apply,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 1) 照片 + 重拍。
            _buildPhotoSection(theme),
            const SizedBox(height: 16),
            // 2) 分区展示（高亮）+ 识别结果。
            if (_zones.isNotEmpty) _buildZonesSection(theme, itemById),
            // 3) 语音批量归位。
            if (_zones.isNotEmpty) _buildBatchVoiceSection(theme),
            const SizedBox(height: 16),
            // 4) 手动分配（未识别到的单品）。
            _buildManualSection(theme, all, itemById),
            // 5) 确认与应用（含语音「对」确认）。
            if (_zones.isNotEmpty) _buildConfirmSection(theme),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotoSection(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '1. 拍摄衣柜照片（自动检测分区）',
                style: theme.textTheme.titleMedium,
              ),
            ),
            AppButton(
              label: '重新拍摄',
              icon: Icons.photo_camera_outlined,
              variant: AppButtonVariant.outlined,
              onPressedAsync: _retakePhoto,
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 220,
            width: double.infinity,
            child: _photoPath.isEmpty
                ? Container(
                    color: theme.colorScheme.surfaceContainerHighest,
                    child: const Center(child: Icon(Icons.photo_outlined, size: 48)),
                  )
                : (_detecting
                    ? Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          Image.file(
                            File(_photoPath),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink(),
                          ),
                          const ColoredBox(
                            color: Colors.black38,
                            child: Center(
                              child: CircularProgressIndicator(),
                            ),
                          ),
                        ],
                      )
                    : Image.file(
                        File(_photoPath),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            const Icon(Icons.broken_image_outlined, size: 40),
                      )),
          ),
        ),
      ],
    );
  }

  Widget _buildZonesSection(
    ThemeData theme,
    Map<String, WardrobeItem> itemById,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                '2. 分区与识别结果',
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (_identifying)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            if (_identifying) const SizedBox(width: 8),
            if (_identifying)
              Text('识别中…', style: theme.textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 8),
        if (_photoPath.isNotEmpty)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              height: 220,
              width: double.infinity,
              child: Builder(
                builder: (BuildContext context) {
                  // 有「历史预判」结果的分区在照片上高亮（绿色系，不闪烁）。
                  final Set<String> predictedZoneIds = <String>{
                    for (final MapEntry<String, List<String>> e
                        in _assignments.entries)
                      if (e.value.any(_predictedIds.contains)) e.key,
                  };
                  return ZoneHighlightOverlay(
                    imagePath: _photoPath,
                    zones: <HighlightZone>[
                      for (final StorageZone z in _zones)
                        HighlightZone(
                          id: z.id,
                          name: z.zoneName,
                          x1: z.x1,
                          y1: z.y1,
                          x2: z.x2,
                          y2: z.y2,
                        ),
                    ],
                    highlightedIds: predictedZoneIds,
                    blink: false,
                    showAll: true,
                    onZoneTap: (String zoneId) {
                      // 点击分区：显示该分区识别到的衣物（底部列表）。
                      setState(() => _manualZoneId = zoneId);
                    },
                  );
                },
              ),
            ),
          ),
        const SizedBox(height: 8),
        // 每个分区一行：分区名 + 识别到的衣物 chips。
        for (final StorageZone z in _zones) _zoneResultRow(theme, z, itemById),
      ],
    );
  }

  Widget _zoneResultRow(
    ThemeData theme,
    StorageZone zone,
    Map<String, WardrobeItem> itemById,
  ) {
    final List<String> ids = _assignments[zone.id] ?? <String>[];
    final bool focused = _manualZoneId == zone.id;
    return Card(
      elevation: 0,
      color: focused
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.inventory_2_outlined,
                    size: 16, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '${zone.zoneName}（${kZoneTypeMap[zone.zoneType] ?? zone.zoneType}）',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '${ids.length} 件',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (ids.isEmpty)
              Text(
                '未识别到衣物，可在下方手动分配',
                style: theme.textTheme.bodySmall,
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String id in ids)
                    if (itemById[id] != null)
                      _itemChip(
                        theme,
                        itemById[id]!,
                        zone.id,
                        true,
                        predicted: _predictedIds.contains(id),
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _itemChip(
    ThemeData theme,
    WardrobeItem item,
    String zoneId,
    bool assigned, {
    bool predicted = false,
  }) {
    return InputChip(
      label: Text(
        '${item.name.isEmpty ? '${item.color}${subcategoryLabel(item.category, item.subcategory)}' : item.name}'
        '${predicted ? ' ⚑预判' : ''}',
        style: TextStyle(
          fontSize: 12,
          color: predicted ? const Color(0xFF2E7D32) : null,
        ),
      ),
      visualDensity: VisualDensity.compact,
      onDeleted: assigned ? () => _manualUnassign(item.id) : null,
      onPressed: assigned
          ? null
          : () => _manualAssign(item.id, zoneId),
      deleteIcon: const Icon(Icons.close, size: 14),
    );
  }

  /// 语音批量归位区块：说「A区挂杆都是衬衫」「鞋子都在鞋柜第2层」批量指派。
  Widget _buildBatchVoiceSection(ThemeData theme) {
    final bool listening = _listeningMode == _VoiceMode.batch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        Text('3. 语音批量归位', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            AppButton(
              label: listening ? '停止' : '说话指派',
              icon: listening ? Icons.stop : Icons.mic,
              variant: AppButtonVariant.tonal,
              isDisabled: _applying || (_listeningMode != null && !listening),
              onPressedAsync: listening
                  ? _stopVoice
                  : () => _startVoice(_VoiceMode.batch),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                listening
                    ? (_voiceInterim.isEmpty ? '聆听中，请说…' : _voiceInterim)
                    : '例：“A区挂杆都是衬衫”“鞋子都在鞋柜第2层”',
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 确认与应用区块：点「应用」或直接说「对」。
  Widget _buildConfirmSection(ThemeData theme) {
    final bool listening = _listeningMode == _VoiceMode.confirm;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(height: 16),
        Text('5. 确认与应用', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            AppButton(
              label: listening ? '停止' : '说“对”应用',
              icon: listening ? Icons.stop : Icons.mic_none,
              variant: AppButtonVariant.outlined,
              isDisabled: _applying || (_listeningMode != null && !listening),
              onPressedAsync: listening
                  ? _stopVoice
                  : () => _startVoice(_VoiceMode.confirm),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                listening
                    ? (_voiceInterim.isEmpty ? '聆听中…' : _voiceInterim)
                    : '说“对”应用全部变更，说“取消”放弃',
                style: theme.textTheme.bodySmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 手动分配：未识别的单品 → 点击分区分配。
  Widget _buildManualSection(
    ThemeData theme,
    List<WardrobeItem> all,
    Map<String, WardrobeItem> itemById,
  ) {
    final Set<String> assignedIds = <String>{
      for (final List<String> ids in _assignments.values) ...ids,
    };
    final List<WardrobeItem> unassigned = all
        .where((WardrobeItem it) => !assignedIds.contains(it.id))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('4. 手动分配（识别失败时）', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (_zones.isEmpty)
          Text('还没有分区，先拍摄照片或点击应用按钮', style: theme.textTheme.bodySmall)
        else if (unassigned.isEmpty)
          Text('全部单品已分配', style: theme.textTheme.bodySmall)
        else ...<Widget>[
          Text(
            '点击未分配单品，再点击上方分区完成分配：',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final WardrobeItem it in unassigned)
                ActionChip(
                  label: Text(
                    it.name.isEmpty
                        ? '${it.color}${subcategoryLabel(it.category, it.subcategory)}'
                        : it.name,
                    style: const TextStyle(fontSize: 12),
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: _manualZoneId == null
                      ? null
                      : () => _manualAssign(it.id, _manualZoneId!),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
