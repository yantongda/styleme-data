import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../core/constants.dart';
import '../core/database_helper.dart';
import '../core/image_processor.dart';
import '../models/storage_furniture.dart';
import '../providers/storage_provider.dart';
import '../services/permission_service.dart';
import '../services/zone_detection_service.dart';
import '../widgets/app_button.dart';
import '../widgets/zone_highlight_overlay.dart';

/// 分区标注页：在照片上叠加分区线（可拖拽调整 / 手动增删），
/// 点击分区重命名 / 选择类型，保存后写入 storage_zone 表（归一化坐标）。
///
/// - 首次进入：自动运行分区检测（isolate），检测不佳可手动调整；
/// - 照片 contain 布局与归一化坐标对齐，拖拽线实时更新分区；
/// - 保存为整体替换（replaceZones，事务原子）。
class ZoneAnnotationScreen extends ConsumerStatefulWidget {
  final StorageFurniture furniture;

  const ZoneAnnotationScreen({super.key, required this.furniture});

  @override
  ConsumerState<ZoneAnnotationScreen> createState() =>
      _ZoneAnnotationScreenState();
}

class _ZoneAnnotationScreenState extends ConsumerState<ZoneAnnotationScreen> {
  /// 水平分隔线（归一化 y，不含 0/1 边界）。
  List<double> _hLines = <double>[];

  /// 垂直分隔线（归一化 x，不含 0/1 边界）。
  List<double> _vLines = <double>[];

  /// 分区名/类型：key = 'b{i}_c{j}'。
  final Map<String, String> _names = <String, String>{};
  final Map<String, String> _types = <String, String>{};

  bool _detecting = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // 1) 读取已有分区（标注过则直接恢复，不重新检测）。
    final List<StorageZone> existing = await DatabaseHelper.instance
        .getZonesForFurniture(widget.furniture.id);
    if (existing.isNotEmpty && mounted) {
      _restoreFromZones(existing);
      return;
    }
    // 2) 首次标注：自动检测。
    if (widget.furniture.photoPath.isNotEmpty) {
      await _detect();
    } else {
      if (mounted) setState(() => _loaded = true);
    }
  }

  /// 从已保存分区恢复线结构与命名。
  void _restoreFromZones(List<StorageZone> zones) {
    final List<double> h = <double>[];
    final List<double> v = <double>[];
    for (final StorageZone z in zones) {
      if (z.y1 > 0.001 && z.y1 < 0.999 && !h.any((double e) => (e - z.y1).abs() < 0.005)) {
        h.add(z.y1);
      }
      if (z.y2 > 0.001 && z.y2 < 0.999 && !h.any((double e) => (e - z.y2).abs() < 0.005)) {
        h.add(z.y2);
      }
      if (z.x1 > 0.001 && z.x1 < 0.999 && !v.any((double e) => (e - z.x1).abs() < 0.005)) {
        v.add(z.x1);
      }
      if (z.x2 > 0.001 && z.x2 < 0.999 && !v.any((double e) => (e - z.x2).abs() < 0.005)) {
        v.add(z.x2);
      }
    }
    h.sort();
    v.sort();
    _hLines = h;
    _vLines = v;
    // 恢复命名：按 (band, cell) 匹配。
    final List<StorageZone> ordered = <StorageZone>[...zones]
      ..sort((StorageZone a, StorageZone b) {
        if ((a.y1 - b.y1).abs() > 0.005) return a.y1.compareTo(b.y1);
        return a.x1.compareTo(b.x1);
      });
    final List<double> yb = <double>[0, ...h, 1];
    final List<double> xb = <double>[0, ...v, 1];
    for (final StorageZone z in ordered) {
      final int i = _indexOf(yb, z.y1);
      final int j = _indexOf(xb, z.x1);
      if (i < 0 || j < 0) continue;
      _names['b${i}_c$j'] = z.zoneName;
      _types['b${i}_c$j'] = z.zoneType;
    }
    if (mounted) setState(() => _loaded = true);
  }

  int _indexOf(List<double> sorted, double v) {
    for (int i = 0; i < sorted.length; i++) {
      if ((sorted[i] - v).abs() < 0.005) return i;
    }
    return -1;
  }

  /// 自动检测分区线（isolate）。
  Future<void> _detect() async {
    final File f = File(widget.furniture.photoPath);
    if (!await f.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('家具还没有照片，请先拍摄')),
        );
      }
      return;
    }
    setState(() {
      _detecting = true;
      _loaded = false;
    });
    final Uint8List bytes = await f.readAsBytes();
    final ZoneDetectionResult result = await ZoneDetectionService.detect(bytes);
    if (!mounted) return;
    setState(() {
      _hLines = result.horizontalLines;
      _vLines = result.verticalLines;
      _names.clear();
      _types.clear();
      _detecting = false;
      _loaded = true;
    });
    if (result.horizontalLines.isEmpty && result.verticalLines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('未检测到清晰分隔，可手动添加分隔线调整'),
        ),
      );
    }
  }

  // -------------------- 分区结构 --------------------

  List<DetectedZone> _zones() {
    final List<DetectedZone> base =
        ZoneDetectionService.buildZonesFromLines(_hLines, _vLines);
    return base
        .map((DetectedZone z) => z.copyWith(
              name: _names[z.key] ?? z.name,
              zoneType: _types[z.key] ?? z.zoneType,
            ))
        .toList();
  }

  void _addHorizontalLine() {
    final List<double> gaps = <double>[0, ..._hLines, 1];
    double best = 0.5;
    double bestGap = -1;
    for (int i = 0; i < gaps.length - 1; i++) {
      final double gap = gaps[i + 1] - gaps[i];
      if (gap > bestGap) {
        bestGap = gap;
        best = (gaps[i] + gaps[i + 1]) / 2;
      }
    }
    setState(() {
      _hLines = <double>[..._hLines, best]..sort();
    });
  }

  void _addVerticalLine() {
    final List<double> gaps = <double>[0, ..._vLines, 1];
    double best = 0.5;
    double bestGap = -1;
    for (int i = 0; i < gaps.length - 1; i++) {
      final double gap = gaps[i + 1] - gaps[i];
      if (gap > bestGap) {
        bestGap = gap;
        best = (gaps[i] + gaps[i + 1]) / 2;
      }
    }
    setState(() {
      _vLines = <double>[..._vLines, best]..sort();
    });
  }

  void _dragH(int index, double deltaY, double photoH) {
    if (photoH <= 0) return;
    final List<double> next = <double>[..._hLines];
    next[index] = (next[index] + deltaY / photoH).clamp(0.02, 0.98);
    next.sort();
    setState(() => _hLines = next);
  }

  void _dragV(int index, double deltaX, double photoW) {
    if (photoW <= 0) return;
    final List<double> next = <double>[..._vLines];
    next[index] = (next[index] + deltaX / photoW).clamp(0.02, 0.98);
    next.sort();
    setState(() => _vLines = next);
  }

  void _deleteZone(DetectedZone z) {
    bool removed = false;
    final List<double> h = <double>[..._hLines];
    final List<double> v = <double>[..._vLines];
    // 优先移除底部边界线，其次右侧、顶部、左侧（保持分区可删）。
    if (z.y2 < 0.999) {
      final int i = _lineIndex(h, z.y2);
      if (i >= 0) {
        h.removeAt(i);
        removed = true;
      }
    }
    if (!removed && z.x2 < 0.999) {
      final int i = _lineIndex(v, z.x2);
      if (i >= 0) {
        v.removeAt(i);
        removed = true;
      }
    }
    if (!removed && z.y1 > 0.001) {
      final int i = _lineIndex(h, z.y1);
      if (i >= 0) {
        h.removeAt(i);
        removed = true;
      }
    }
    if (!removed && z.x1 > 0.001) {
      final int i = _lineIndex(v, z.x1);
      if (i >= 0) {
        v.removeAt(i);
        removed = true;
      }
    }
    if (removed) {
      setState(() {
        _hLines = h;
        _vLines = v;
      });
    }
  }

  int _lineIndex(List<double> lines, double v) {
    for (int i = 0; i < lines.length; i++) {
      if ((lines[i] - v).abs() < 0.005) return i;
    }
    return -1;
  }

  /// 编辑分区：重命名 / 选择类型 / 删除。
  Future<void> _editZone(DetectedZone z) async {
    final TextEditingController nameCtrl =
        TextEditingController(text: z.name);
    String type = z.zoneType;

    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialog) {
          return AlertDialog(
            title: Text('编辑分区 ${z.name}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '分区名称',
                    hintText: '如：挂区 / 抽屉 / B区',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(
                    labelText: '分区类型',
                    isDense: true,
                  ),
                  items: kZoneTypeOptions
                      .map(
                        (String code) => DropdownMenuItem<String>(
                          value: code,
                          child: Text(kZoneTypeMap[code] ?? code),
                        ),
                      )
                      .toList(),
                  onChanged: (String? v) =>
                      setDialog(() => type = v ?? z.zoneType),
                ),
              ],
            ),
            actions: <Widget>[
              AppButton.compact(
                label: '删除分区',
                variant: AppButtonVariant.danger,
                onPressed: () {
                  _deleteZone(z);
                  Navigator.of(dialogContext).pop(false);
                },
              ),
              AppButton.compact(
                label: '取消',
                logName: '取消编辑分区',
                variant: AppButtonVariant.text,
                onPressed: () => Navigator.of(dialogContext).pop(false),
              ),
              AppButton.compact(
                label: '保存',
                logName: '保存分区编辑',
                onPressed: () => Navigator.of(dialogContext).pop(true),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true) {
      setState(() {
        _names[z.key] = nameCtrl.text.trim().isEmpty ? z.name : nameCtrl.text.trim();
        _types[z.key] = type;
      });
    }
  }

  /// 保存分区（整体替换）并返回上一页。
  Future<void> _save() async {
    final List<DetectedZone> zones = _zones();
    if (zones.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请至少保留一个分区')),
      );
      return;
    }
    final List<StorageZone> rows = <StorageZone>[];
    for (int i = 0; i < zones.length; i++) {
      final DetectedZone z = zones[i];
      rows.add(
        StorageZone.create(
          furnitureId: widget.furniture.id,
          zoneName: z.name,
          zoneType: z.zoneType,
          x1: z.x1,
          y1: z.y1,
          x2: z.x2,
          y2: z.y2,
          sortOrder: i,
        ),
      );
    }
    await DatabaseHelper.instance.replaceZones(widget.furniture.id, rows);
    ref.read(storageProvider.notifier).refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已保存 ${rows.length} 个分区')),
      );
      Navigator.of(context).pop(true);
    }
  }

  /// 更换家具照片（拍照 / 相册）并重新检测。
  Future<void> _retakePhoto() async {
    final bool? useCamera = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => SimpleDialog(
        title: const Text('更换家具照片'),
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
      final bool granted = await PermissionService.instance.requestCamera();
      if (!granted) return;
    }
    final XFile? xfile = await ImagePicker().pickImage(
      source: useCamera ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 85,
    );
    if (xfile == null) return;
    final String newPath =
        await ImageProcessor.instance.saveFurniturePhoto(File(xfile.path));
    // 清理旧照片。
    await ImageProcessor.instance
        .deleteFurniturePhoto(widget.furniture.photoPath);
    final StorageFurniture updated =
        widget.furniture.copyWith(photoPath: newPath);
    await ref.read(storageProvider.notifier).save(updated);
    if (mounted) {
      setState(() {
        _hLines = <double>[];
        _vLines = <double>[];
        _names.clear();
        _types.clear();
      });
      await _detect();
    }
  }

  // -------------------- 构建 --------------------

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text('标注分区 · ${widget.furniture.name}'),
        actions: <Widget>[
          // 顶部小图标按钮 → AppIconButton：48dp 圆形热区 + 日志 + 防重复点击。
          AppIconButton(
            icon: Icons.photo_camera_outlined,
            tooltip: '更换照片',
            onPressedAsync: _retakePhoto,
          ),
          AppIconButton(
            icon: Icons.auto_awesome_outlined,
            tooltip: '重新自动检测',
            // 原 onPressed: null（无照片时静默）→ isDisabled 保留回调，点击有日志。
            isDisabled: widget.furniture.photoPath.isEmpty,
            onPressedAsync: _detect,
          ),
        ],
      ),
      body: _loaded ? _buildEditor(theme) : const Center(child: CircularProgressIndicator()),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: <Widget>[
              Expanded(
                child: AppButton.compact(
                  label: '加横线',
                  icon: Icons.horizontal_rule,
                  variant: AppButtonVariant.outlined,
                  expand: true,
                  onPressed: _addHorizontalLine,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppButton.compact(
                  label: '加竖线',
                  icon: Icons.vertical_align_center,
                  variant: AppButtonVariant.outlined,
                  expand: true,
                  onPressed: _addVerticalLine,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: AppButton.compact(
                  label: _detecting ? '检测中…' : '保存分区',
                  logName: '保存分区',
                  icon: Icons.check,
                  isLoading: _detecting,
                  expand: true,
                  onPressedAsync: _save,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEditor(ThemeData theme) {
    final List<DetectedZone> zones = _zones();
    if (widget.furniture.photoPath.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.photo_outlined, size: 56, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            const Text('请先拍摄家具照片'),
            const SizedBox(height: 8),
            AppButton(
              label: '拍摄照片',
              icon: Icons.photo_camera_outlined,
              onPressedAsync: _retakePhoto,
            ),
          ],
        ),
      );
    }

    return Column(
      children: <Widget>[
        // 提示条。
        Container(
          width: double.infinity,
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '拖动分隔线调整分区 · 点击分区重命名/选类型 · 共 ${zones.length} 个分区',
            style: theme.textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: _PhotoEditor(
              imagePath: widget.furniture.photoPath,
              zones: zones,
              hLines: _hLines,
              vLines: _vLines,
              onDragH: _dragH,
              onDragV: _dragV,
              onZoneTap: _editZone,
            ),
          ),
        ),
      ],
    );
  }
}

/// 照片编辑区：contain 布局 + 分区矩形（可点）+ 分隔线（可拖）。
///
/// 照片宽高比异步读取，布局与归一化坐标严格对齐。
class _PhotoEditor extends StatefulWidget {
  final String imagePath;
  final List<DetectedZone> zones;
  final List<double> hLines;
  final List<double> vLines;
  final void Function(int index, double deltaY, double photoH) onDragH;
  final void Function(int index, double deltaX, double photoW) onDragV;
  final void Function(DetectedZone zone) onZoneTap;

  const _PhotoEditor({
    required this.imagePath,
    required this.zones,
    required this.hLines,
    required this.vLines,
    required this.onDragH,
    required this.onDragV,
    required this.onZoneTap,
  });

  @override
  State<_PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<_PhotoEditor> {
  double? _aspect;

  @override
  void initState() {
    super.initState();
    _loadAspect();
  }

  Future<void> _loadAspect() async {
    final File f = File(widget.imagePath);
    if (!await f.exists()) return;
    try {
      final Uint8List bytes = await f.readAsBytes();
      final ui.Image im = await decodeImageFromList(bytes);
      final double aspect = im.width / im.height;
      im.dispose();
      if (mounted) setState(() => _aspect = aspect);
    } catch (_) {
      // 默认 3:4。
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final double aspect = _aspect ?? (3 / 4);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double w = c.maxWidth;
        final double h = c.maxHeight;
        double contentW = w;
        double contentH = h;
        if (aspect > w / h) {
          contentH = w / aspect;
        } else {
          contentW = h * aspect;
        }
        final double left = (w - contentW) / 2;
        final double top = (h - contentH) / 2;

        return Stack(
          clipBehavior: Clip.hardEdge,
          children: <Widget>[
            // 照片。
            Positioned(
              left: left,
              top: top,
              width: contentW,
              height: contentH,
              child: Image.file(
                File(widget.imagePath),
                fit: BoxFit.fill,
                errorBuilder: (_, __, ___) => Container(
                  color: theme.colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: Icon(Icons.broken_image_outlined,
                      color: theme.colorScheme.outline, size: 40),
                ),
              ),
            ),
            // 分区矩形（点击编辑）。
            for (int i = 0; i < widget.zones.length; i++)
              _zoneBox(widget.zones[i], left, top, contentW, contentH, i, theme),
            // 水平分隔线（可拖拽）。
            for (int i = 0; i < widget.hLines.length; i++)
              Positioned(
                left: left,
                top: top + widget.hLines[i] * contentH - 10,
                width: contentW,
                height: 20,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (DragUpdateDetails d) =>
                      widget.onDragH(i, d.delta.dy, contentH),
                  child: Center(
                    child: Container(
                      height: 3,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF7043),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            // 垂直分隔线（可拖拽）。
            for (int i = 0; i < widget.vLines.length; i++)
              Positioned(
                left: left + widget.vLines[i] * contentW - 10,
                top: top,
                width: 20,
                height: contentH,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: (DragUpdateDetails d) =>
                      widget.onDragV(i, d.delta.dx, contentW),
                  child: Center(
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF7043),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _zoneBox(
    DetectedZone z,
    double left,
    double top,
    double w,
    double h,
    int index,
    ThemeData theme,
  ) {
    final Color color = kZoneHighlightPalette[index % kZoneHighlightPalette.length];
    return Positioned(
      left: left + z.x1 * w,
      top: top + z.y1 * h,
      width: (z.x2 - z.x1) * w,
      height: (z.y2 - z.y1) * h,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onZoneTap(z),
        child: Container(
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            border: Border.all(color: color.withValues(alpha: 0.55), width: 1.2),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Stack(
            children: <Widget>[
              Positioned(
                left: 3,
                top: 1,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    z.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
