import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../core/color_extractor.dart';
import '../core/constants.dart';
import '../core/database_helper.dart';
import '../core/image_processor.dart';
import '../core/phash.dart';
import '../core/preset_tags.dart';
import '../models/item_measurements.dart';
import '../models/storage_furniture.dart';
import '../models/wardrobe_item.dart';
import '../providers/wardrobe_provider.dart';
import '../services/external_camera_service.dart';
import '../services/garment_keypoints.dart';
import '../services/garment_standardizer.dart';
import '../services/image_recognition_service.dart';
import '../services/offline_asr_service.dart';
import '../services/permission_helper.dart';
import '../services/piper_tts_service.dart';
import '../utils/app_log.dart';
import '../utils/error_feedback.dart';
import '../widgets/app_button.dart';
import '../widgets/section_card.dart';
import '../widgets/storage_photo_zone_picker.dart';

/// 添加 / 编辑单品。
///
/// [itemId] 为空表示新增；非空表示编辑（自动回填既有属性，保存时更新而非新建）。
/// 图片仅从相机 / 相册获取后经 [ImageProcessor] 存入应用沙盒，无任何网络请求。
class AddItemScreen extends ConsumerStatefulWidget {
  final String? itemId;

  const AddItemScreen({super.key, this.itemId});

  @override
  ConsumerState<AddItemScreen> createState() => _AddItemScreenState();
}

/// 拍照引导用的快速品类（与分类码对齐）。
const List<({String label, String category, String? subcategory})>
    _kQuickCats = <({String label, String category, String? subcategory})>[
  (label: '上衣', category: 'top', subcategory: null),
  (label: '下装', category: 'bottom', subcategory: null),
  (label: '连衣裙', category: 'top', subcategory: '连衣裙'),
  (label: '外套', category: 'outer', subcategory: null),
  (label: '鞋', category: 'shoes', subcategory: null),
  (label: '配饰', category: 'accessory', subcategory: null),
];

/// 拍照引导虚线框绘制器：按品类（连衣裙独立）绘制半透明虚线轮廓，
/// 对准后变绿，提示用户把衣物放在框内拍摄。
class _GarmentGuidePainter extends CustomPainter {
  _GarmentGuidePainter({
    required this.shape,
    required this.aligned,
    required this.baseColor,
    required this.alignedColor,
  });

  /// 'top' / 'outer' / 'dress' / 'bottom' / 'shoes' / 'accessory'。
  final String shape;
  final bool aligned;
  final Color baseColor;
  final Color alignedColor;

  @override
  void paint(Canvas canvas, Size size) {
    final Color color = aligned ? alignedColor : baseColor;
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;

    final Rect rect = _shapeRect(shape, size);
    final Path path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(16)));
    _drawDashedPath(canvas, paint, path);

    // 顶部中央的 small 提示三角（指向框内）。
    final Offset tip = Offset(size.width / 2, rect.top - 6);
    final Path arrow = Path()
      ..moveTo(tip.dx - 6, tip.dy - 8)
      ..lineTo(tip.dx + 6, tip.dy - 8)
      ..lineTo(tip.dx, tip.dy);
    arrow.close();
    canvas.drawPath(arrow, paint);
  }

  Rect _shapeRect(String shape, Size size) {
    final double w = size.width;
    final double h = size.height;
    switch (shape) {
      case 'top':
      case 'outer':
        return Rect.fromLTWH(w * 0.25, h * 0.08, w * 0.5, h * 0.84);
      case 'dress':
        return Rect.fromLTWH(w * 0.28, h * 0.05, w * 0.44, h * 0.9);
      case 'bottom':
        return Rect.fromLTWH(w * 0.2, h * 0.2, w * 0.6, h * 0.72);
      case 'shoes':
        return Rect.fromLTWH(w * 0.3, h * 0.45, w * 0.4, h * 0.45);
      case 'accessory':
        return Rect.fromLTWH(w * 0.35, h * 0.3, w * 0.3, h * 0.4);
      default:
        return Rect.fromLTWH(w * 0.25, h * 0.1, w * 0.5, h * 0.8);
    }
  }

  /// 沿路径画虚线（dash 8 / gap 6）。
  void _drawDashedPath(Canvas canvas, Paint paint, Path path) {
    for (final ui.PathMetric metric in path.computeMetrics()) {
      double distance = 0;
      const double dash = 8;
      const double gap = 6;
      while (distance < metric.length) {
        final double end = (distance + dash).clamp(distance, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GarmentGuidePainter old) =>
      old.shape != shape || old.aligned != aligned;
}

/// 标准参考样式线稿绘制器（矢量，绝不输出色块）。
/// 用于「标准参考样式」弹窗与录入页内联参考，避免依赖可能缺失/占位的标准图。
class _CategoryReferencePainter extends CustomPainter {
  _CategoryReferencePainter({required this.shape, required this.color});

  /// 'top' / 'outer' / 'dress' / 'bottom' / 'shoes' / 'accessory'。
  final String shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final double w = size.width;
    final double h = size.height;
    final Path path = Path();
    switch (shape) {
      case 'top':
      case 'outer':
        // 上衣 / 外套：带袖的躯干轮廓。
        path
          ..moveTo(w * 0.32, h * 0.12)
          ..lineTo(w * 0.18, h * 0.28) // 左袖
          ..lineTo(w * 0.26, h * 0.4)
          ..lineTo(w * 0.32, h * 0.34)
          ..lineTo(w * 0.32, h * 0.9)
          ..lineTo(w * 0.68, h * 0.9)
          ..lineTo(w * 0.68, h * 0.34)
          ..lineTo(w * 0.74, h * 0.4)
          ..lineTo(w * 0.82, h * 0.28) // 右袖
          ..lineTo(w * 0.68, h * 0.12)
          ..lineTo(w * 0.5, h * 0.18) // 领口
          ..close();
        if (shape == 'outer') {
          // 外套：加中线 + 翻领。
          canvas.drawPath(path, paint);
          canvas.drawLine(Offset(w * 0.5, h * 0.18), Offset(w * 0.5, h * 0.9), paint);
          return;
        }
      case 'dress':
        // 连衣裙：上窄下宽的裙形。
        path
          ..moveTo(w * 0.38, h * 0.1)
          ..lineTo(w * 0.62, h * 0.1)
          ..lineTo(w * 0.7, h * 0.34)
          ..lineTo(w * 0.86, h * 0.92)
          ..lineTo(w * 0.14, h * 0.92)
          ..lineTo(w * 0.3, h * 0.34)
          ..close();
      case 'bottom':
        // 裤装：腰头 + 两腿。
        path
          ..moveTo(w * 0.3, h * 0.12)
          ..lineTo(w * 0.7, h * 0.12)
          ..lineTo(w * 0.68, h * 0.5)
          ..lineTo(w * 0.6, h * 0.5)
          ..lineTo(w * 0.58, h * 0.9)
          ..lineTo(w * 0.44, h * 0.9)
          ..lineTo(w * 0.42, h * 0.5)
          ..lineTo(w * 0.32, h * 0.5)
          ..close();
      case 'shoes':
        // 鞋：侧视鞋形。
        path
          ..moveTo(w * 0.18, h * 0.6)
          ..lineTo(w * 0.62, h * 0.6)
          ..quadraticBezierTo(w * 0.9, h * 0.6, w * 0.86, h * 0.82)
          ..lineTo(w * 0.18, h * 0.82)
          ..close();
        canvas.drawLine(Offset(w * 0.2, h * 0.66), Offset(w * 0.6, h * 0.66), paint);
      case 'accessory':
        // 配饰：手提包形。
        path
          ..moveTo(w * 0.34, h * 0.34)
          ..quadraticBezierTo(w * 0.5, h * 0.2, w * 0.66, h * 0.34)
          ..lineTo(w * 0.7, h * 0.86)
          ..lineTo(w * 0.3, h * 0.86)
          ..close();
      default:
        path.addRect(Rect.fromLTWH(w * 0.3, h * 0.2, w * 0.4, h * 0.6));
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _CategoryReferencePainter old) =>
      old.shape != shape;
}

class _AddItemScreenState extends ConsumerState<AddItemScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _hexController = TextEditingController();

  // 编辑模式原单品（null = 新增模式）。
  WardrobeItem? _editing;
  bool _initialized = false;

  // 表单状态。
  String _category = kCategoryOrder.first;
  String? _subcategory;
  String? _color;
  String _colorHex = '';
  String? _material;
  String? _fit;
  String? _pattern;
  String? _season;
  String? _storageRoom;
  String? _storageFurniture;
  String? _storageZone;
  String? _storageLayer;
  String? _zoneId; // 图片选分区：storage_zone.id

  // 新选图片处理后的落盘路径（编辑模式未重新选图时为空，保存沿用原图）。
  String _imagePath = '';
  String _thumbPath = '';
  // 新选图片的感知哈希（phash），用于录入去重；空串表示未计算。
  String _imageHash = '';
  bool _processingImage = false;
  bool _saving = false;
  // 拍照引导框是否已对准（拍摄成功后变绿）。
  bool _guideAligned = false;
  // 服装标准化（v16 管线）：去背拉正的标准图 + 衣物骨架，
  // 供试穿预览做 POSE 网格变形；空值表示未生成（回退整图缩放）。
  String _standardizedImagePath = '';
  GarmentSkeleton? _garmentSkeleton;
  bool _standardizing = false;

  // -------- 标签兜底系统（AI 就位前快速录入）--------
  // 四个维度的选中集合：品类 / 颜色为单选，材质 / 风格为多选。
  final Set<String> _selCategory = <String>{};
  final Set<String> _selColor = <String>{};
  final Set<String> _selMaterial = <String>{};
  final Set<String> _selStyle = <String>{};
  // 自定义标签（无限扩展）。
  final List<String> _customTags = <String>[];
  final TextEditingController _customTagController = TextEditingController();

  // 衣物尺寸录入（选填，cm；试穿预览用）。
  final TextEditingController _mLenController = TextEditingController();
  final TextEditingController _mSleeveController = TextEditingController();
  final TextEditingController _mShoulderController = TextEditingController();
  final TextEditingController _mPantController = TextEditingController();
  final TextEditingController _mDressController = TextEditingController();
  // 我的常用标签库（录入页建议）。
  List<String> _frequentTags = <String>[];
  // 语音录入状态。
  bool _listening = false;
  String _voiceInterim = '';
  // 标签库 / 常用标签是否已触发加载（仅一次）。
  bool _tagLibLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    final String? id = widget.itemId;
    if (id == null) {
      _initialized = true; // 新增模式，无需回填。
      _ensureTagLibraryLoaded();
      return;
    }
    // 编辑模式：等待列表加载完成后回填一次。
    final List<WardrobeItem>? list = ref.watch(wardrobeProvider).value;
    if (list == null) return;
    for (final WardrobeItem e in list) {
      if (e.id == id) {
        _editing = e;
        break;
      }
    }
    if (_editing != null) _initFrom(_editing!);
    _initialized = true;
    _ensureTagLibraryLoaded();
  }

  /// 首次进入时加载预置标签库（bundle → 内置兜底）与我的常用标签。
  void _ensureTagLibraryLoaded() {
    if (_tagLibLoaded) return;
    _tagLibLoaded = true;
    unawaited(PresetTags.load());
    DatabaseHelper.instance.getFrequentTags().then((List<String> tags) {
      if (mounted) setState(() => _frequentTags = tags);
    });
  }

  /// 编辑模式回填表单。
  void _initFrom(WardrobeItem item) {
    _nameController.text = item.name;
    _category = item.category.isEmpty ? kCategoryOrder.first : item.category;
    _subcategory = item.subcategory.isEmpty ? null : item.subcategory;
    _color = item.color.isEmpty ? null : item.color;
    _colorHex = item.colorHex;
    _hexController.text = item.colorHex;
    _material = item.material.isEmpty ? null : item.material;
    _fit = item.fit.isEmpty ? null : item.fit;
    _pattern = item.pattern.isEmpty ? null : item.pattern;
    _season = item.season.isEmpty ? null : item.season;
    _storageRoom = item.storageRoom.isEmpty ? null : item.storageRoom;
    _storageFurniture =
        item.storageFurniture.isEmpty ? null : item.storageFurniture;
    _storageZone = item.storageZone.isEmpty ? null : item.storageZone;
    _storageLayer = item.storageLayer.isEmpty ? null : item.storageLayer;
    _zoneId = item.zoneId.isEmpty ? null : item.zoneId;
    // 标签兜底系统：由既有结构化字段回填选中集合。
    final String? catTag =
        PresetTags.categoryTagFor(item.category, item.subcategory);
    if (catTag != null) _selCategory.add(catTag);
    if (item.color.isNotEmpty && PresetTags.color.tags.contains(item.color)) {
      _selColor.add(item.color);
    }
    if (item.material.isNotEmpty &&
        PresetTags.kRealMaterials.contains(item.material)) {
      _selMaterial.add(item.material);
    }
    if (item.style.isNotEmpty) {
      _selStyle.addAll(item.style.split('、'));
    }
    _customTags.addAll(item.customTags);
    // 衣物尺寸回填（空值不填入，保持占位提示可见）。
    _mLenController.text = _fmtCm(item.measurements.lengthCm);
    _mSleeveController.text = _fmtCm(item.measurements.sleeveCm);
    _mShoulderController.text = _fmtCm(item.measurements.shoulderCm);
    _mPantController.text = _fmtCm(item.measurements.pantCm);
    _mDressController.text = _fmtCm(item.measurements.dressCm);
    // 标准化产物回填（旧数据可能为空）。
    _standardizedImagePath = item.standardizedImagePath;
    _garmentSkeleton = item.garmentSkeleton;
  }

  /// 尺寸显示格式：null → 空串；整数省小数（如 68 而非 68.0）。
  String _fmtCm(double? v) =>
      v == null ? '' : (v == v.roundToDouble() ? v.round().toString() : '$v');

  @override
  void dispose() {
    _nameController.dispose();
    _hexController.dispose();
    _customTagController.dispose();
    _mLenController.dispose();
    _mSleeveController.dispose();
    _mShoulderController.dispose();
    _mPantController.dispose();
    _mDressController.dispose();
    super.dispose();
  }

  // -------------------- 图片 --------------------

  Future<void> _pickImage(ImageSource source) async {
    AppLog.i('ui.tap', '选择图片 source=${source.name}');
    // 相机：先请求权限（统一走 PermissionHelper：区分「拒绝」与「永久拒绝」，
    // 后者必须引导去系统设置；插件不可用时不阻断流程，交由后续调用暴露）；
    // 相册：image_picker 走系统选择器（Android 13+ Photo Picker / 低版本系统
    // Intent），无需额外运行时权限。
    if (source == ImageSource.camera) {
      final bool granted = await PermissionHelper.instance.ensure(
        context,
        AppPermission.camera,
        showGuideOnDenied: false,
      );
      if (!granted) {
        AppLog.w('permission', '相机权限未授予 → 不启动拍照');
        if (mounted) await _showPermissionDeniedDialog();
        return;
      }
    }

    XFile? xfile;
    try {
      xfile = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
    } catch (e, st) {
      AppLog.e('error', '调用系统图片选择器失败', e, st);
      if (mounted) {
        showAppSnackBar(context, friendlyError(e));
      }
      return;
    }
    if (xfile == null || !mounted) return;
    await _processImage(File(xfile.path));
  }

  /// 选图后立即保存原图（>2MB 自动压缩）并生成缩略图，期间显示进度。
  /// 保存与缩略图生成均落盘到沙盒，保存表单时直接使用路径，不再二次处理。
  ///
  /// 保存成功后：
  /// 1) 计算感知哈希（phash）并与库内已有图片比对；相似度 ≥95% 弹窗确认
  ///    是否同一件，确认则丢弃本次图片（不重复录入）；
  /// 2) 自动执行**颜色聚类**（isolate，本地算法）识别主色并填充颜色字段。
  Future<void> _processImage(File picked) async {
    setState(() => _processingImage = true);
    try {
      // 清理本次会话内上一次未保存的临时图，避免沙盒孤儿文件。
      if (_imagePath.isNotEmpty || _thumbPath.isNotEmpty) {
        await ImageProcessor.instance.deleteItemImages(_imagePath, _thumbPath);
      }
      final (String imagePath, String thumbPath) =
          await ImageProcessor.instance.saveItemImage(
        picked,
        category: _category,
      );
      if (!mounted) return;
      setState(() {
        _imagePath = imagePath;
        _thumbPath = thumbPath;
        // 换新图：旧标准化产物作废，待下方重新生成。
        _standardizedImagePath = '';
        _garmentSkeleton = null;
      });

      // 录入去重：计算 phash 并比对，疑似重复则弹窗确认。
      final String? dupName = await _computeAndCheckDuplicate(picked);
      if (dupName != null && mounted) {
        final bool? same = await _confirmDuplicate(dupName);
        if (same == true) {
          // 确认为同一件：丢弃本次图片，不重复录入。
          await ImageProcessor.instance
              .deleteItemImages(_imagePath, _thumbPath);
          if (mounted) {
            setState(() {
              _imagePath = '';
              _thumbPath = '';
              _imageHash = '';
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('已取消重复录入，可改用编辑原单品')),
            );
          }
          return;
        }
      }

      // 颜色自动填充：本地颜色聚类提取主色（不联网）。
      await _autoFillColor(picked);
      // 图像识别自动填充：图案（纯色/条纹/格纹/印花）+ 必要时主色（不联网）。
      await _autoFillFromRecognition(picked);

      // 服装标准化：去背 + 外接矩形拉正到标准画布 + 提取衣物骨架
      // （全本地零网络，供试穿预览 POSE 网格变形；失败不阻断录入）。
      await _standardizePicked(picked);

      // 拍照引导：拍摄成功后标记对准（引导框变绿），并自动估算尺寸。
      if (_imagePath.isNotEmpty) {
        _autoFillMeasurementsFromCategory();
        if (mounted) {
          setState(() => _guideAligned = true);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('已按品类自动估算尺寸（可修改）'),
              duration: Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('图片处理失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _processingImage = false);
    }
  }

  /// 服装标准化：去背 + 拉正到 800×1066 标准画布 + 提取衣物骨架。
  ///
  /// 结果随保存写入 `standardized_image_path` / `garment_skeleton` 列；
  /// 任一步失败保持空值（试穿预览自动回退整图缩放），绝不阻断录入。
  Future<void> _standardizePicked(File picked) async {
    if (_imagePath.isEmpty) return;
    setState(() => _standardizing = true);
    try {
      final GarmentStandardizationResult result =
          await GarmentStandardizer.instance.standardize(
        picked,
        outDir: File(_imagePath).parent,
      );
      if (!mounted) return;
      setState(() {
        _standardizedImagePath = result.standardizedImagePath;
        _garmentSkeleton = result.skeleton;
      });
    } catch (_) {
      // 标准化失败不阻断录入；保持空值，试穿预览自动回退。
    } finally {
      if (mounted) setState(() => _standardizing = false);
    }
  }

  /// 计算所选图片 phash，并与库内已录入单品的哈希比对。
  ///
  /// 返回最相似且相似度 ≥95% 的单品名（疑似重复）；无则返回 null。
  /// 编辑模式下跳过正在编辑的单品自身。
  Future<String?> _computeAndCheckDuplicate(File picked) async {
    final Uint8List bytes;
    try {
      bytes = await picked.readAsBytes();
    } catch (_) {
      return null;
    }
    final String hash = PerceptualHash.compute(bytes);
    if (hash.isEmpty) return null;
    _imageHash = hash;
    final List<WardrobeItem> items =
        await DatabaseHelper.instance.getAllItems();
    String? bestName;
    double bestSim = 0;
    for (final WardrobeItem it in items) {
      if (it.id == _editing?.id) continue; // 跳过自身
      if (it.imageHash.isEmpty) continue;
      final double sim = PerceptualHash.similarity(hash, it.imageHash);
      if (sim > bestSim) {
        bestSim = sim;
        bestName = it.name.isEmpty ? '一件已录入的衣服' : it.name;
      }
    }
    return bestSim >= 0.95 && bestName != null ? bestName : null;
  }

  /// 疑似重复录入确认弹窗。
  Future<bool?> _confirmDuplicate(String matchedName) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        icon: const Icon(Icons.help_outline),
        title: const Text('疑似重复录入'),
        content: Text('这张照片与「$matchedName」非常相似（相似度≥95%），'
            '是否就是同一件？'),
        actions: <Widget>[
          AppButton.compact(
            label: '不是，继续录入',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '是同一件',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
  }

  /// 颜色聚类自动填充：在后台 isolate 提取主色并映射到色板中文名。
  Future<void> _autoFillColor(File picked) async {
    final DominantColor? dominant =
        await ColorExtractor.instance.extractDominantColor(picked);
    if (dominant == null || !mounted) return;
    // 若用户已手动选择过颜色则不覆盖（尊重手动输入）。
    if (_color != null && _color != '自定义' && _colorHex.isNotEmpty) return;
    setState(() {
      _color = dominant.name;
      _colorHex = dominant.hex;
      _hexController.text = dominant.hex;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已自动识别主色：${dominant.name}（可手动修改）'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 图像识别自动填充：调用 [ImageRecognitionService] 识别图案与主色。
  ///
  /// 仅在用户尚未手动选择时填充，尊重手动输入；图案库使用统一 [kPatternMap]
  /// 码表（solid/stripe/check/print），与表单下拉项一致。零网络（启发式兜底）。
  Future<void> _autoFillFromRecognition(File picked) async {
    try {
      final RecognitionResult result =
          await ImageRecognitionService.instance.analyze(picked);
      if (!mounted) return;
      setState(() {
        // 图案：未手动选择才填充。
        if (_pattern == null || _pattern!.isEmpty) {
          _pattern = result.patternCode;
        }
        // 主色：仅在现有色值完全为空时由识别补充（避免覆盖 ColorExtractor 结果）。
        if ((_color == null || _color!.isEmpty) && _colorHex.isEmpty) {
          _color = result.colorName;
          _colorHex = result.colorHex;
          _hexController.text = result.colorHex;
        }
      });
    } catch (_) {
      // 识别失败不影响录入主流程。
    }
  }

  /// 展示当前分类的标准参考样式（弹窗，bundle 资源直接显示）。
  ///
  /// 资源来自 `assets/standard_library/item_<category>.png`（程序化生成
  /// 的示意图），随分类切换自动展示对应参考；用户据此对照录入。
  /// 当前分类对应的线稿形状（连衣裙独立）。
  String get _referenceShape {
    final bool isDress = _subcategory == '连衣裙' || _subcategory == 'dress';
    return isDress ? 'dress' : _category;
  }

  /// 标准参考样式的矢量线稿（确定性生成，绝不输出色块）。
  Widget _buildReferenceArt({double? height, double? width}) {
    final Color color = Theme.of(context).colorScheme.onSurface;
    return CustomPaint(
      size: Size(width ?? 120, height ?? 200),
      painter: _CategoryReferencePainter(
        shape: _referenceShape,
        color: color,
      ),
    );
  }

  void _showCategoryReference() {
    showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: Text('${categoryLabel(_category)} 标准参考样式'),
        content: SizedBox(
          width: 200,
          height: 280,
          child: ColoredBox(
            color: Theme.of(c).colorScheme.surfaceContainerHighest,
            child: Center(child: _buildReferenceArt(height: 240, width: 160)),
          ),
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '关闭',
            logName: '关闭标准参考样式',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c),
          ),
        ],
      ),
    );
  }

  /// 相机权限被拒：友好提示 + 引导跳转系统设置。
  Future<void> _showPermissionDeniedDialog() async {
    final bool? open = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('需要相机权限'),
        content: const Text('拍摄衣橱照片需要相机权限。请在系统设置中开启后重试。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消相机权限弹窗',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '去设置',
            logName: '去设置（相机权限）',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (open == true) {
      await PermissionHelper.instance.openSettings();
    }
  }

  // -------- 外接摄像头（试衣镜预留接口） --------

  /// 调用外部摄像头（非手机前后摄）拍摄单品。
  ///
  /// **当前为接口预留**：手机形态下 [ExternalCameraService.detectSource]
  /// 恒返回 null，仅提示「接口已预留」；试衣镜硬件接入后，此处将直接
  /// 获取外接摄像头画面并走 [ImageProcessor] 落盘，流程与手机拍照一致。
  Future<void> _pickExternalCamera() async {
    final ExternalCameraService cam = ExternalCameraService.instance;
    final CameraSource? source = await cam.detectSource();
    if (!mounted) return;

    if (source == null) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          icon: const Icon(Icons.camera_indoor_outlined),
          title: const Text('外接摄像头（试衣镜预留）'),
          content: const Text(
            '当前设备未检测到外接摄像头。\n\n'
            '接口已预留：未来试衣镜硬件（USB / HDMI 采集 / 内嵌摄像头）接入后，'
            '这里将直接从外接摄像头拍摄并录入衣橱，无需手机拍照。',
          ),
          actions: <Widget>[
            AppButton.compact(
              label: '知道了',
              logName: '关闭外接摄像头说明',
              variant: AppButtonVariant.text,
              onPressed: () => Navigator.pop(c),
            ),
          ],
        ),
      );
      return;
    }

    // 已接入硬件：抓取一帧并走既有图片处理链路（mock 阶段不会到达）。
    final File? frame = await cam.captureFrame();
    if (frame != null && mounted) await _processImage(frame);
  }

  // -------------------- 自动命名 --------------------

  /// 按 颜色 + 子分类 生成名称（如「黑色T恤」）。
  String _autoName() {
    final String color = _color ?? '';
    final String sub = _subcategory == null
        ? ''
        : subcategoryLabel(_category, _subcategory!);
    final String joined = '$color$sub';
    return joined.isEmpty ? categoryLabel(_category) : joined;
  }

  // -------------------- 保存 --------------------

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    // 校验自定义色值格式（非空时必须为 #RRGGBB）。
    if (_colorHex.isNotEmpty && !_isValidHex(_colorHex)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('颜色值格式应为 #RRGGBB，请检查')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      // 图片已在选图时落盘（_imagePath / _thumbPath）；未重新选图则沿用原图。
      final bool hasNewImage = _imagePath.isNotEmpty;

      final String name = _nameController.text.trim().isEmpty
          ? _autoName()
          : _nameController.text.trim();
      final WardrobeNotifier notifier = ref.read(wardrobeProvider.notifier);

      // 标签兜底系统：解析选中 → item 字段 + 自定义标签列表。
      final List<String> customTags = _resolveCustomTags();
      final String styleValue = _selStyle.join('、');
      // 衣物尺寸（选填）：试穿预览用。
      final ItemMeasurements measurements = _collectMeasurements();

      if (_editing != null) {
        final WardrobeItem updated = _editing!.copyWith(
          name: name,
          category: _category,
          subcategory: _subcategory ?? '',
          color: _color ?? '',
          colorHex: _colorHex,
          material: _material ?? '',
          fit: _fit ?? '',
          pattern: _pattern ?? '',
          season: _season ?? '',
          style: styleValue,
          customTags: customTags,
          aiSuggestedCategory: null,
          isAiVerified: false,
          measurements: measurements,
          imagePath: hasNewImage ? _imagePath : _editing!.imagePath,
          thumbPath: hasNewImage ? _thumbPath : _editing!.thumbPath,
          standardizedImagePath: hasNewImage
              ? _standardizedImagePath
              : _editing!.standardizedImagePath,
          // 注：copyWith 无法显式置 null——新图标准化失败时旧骨架暂留，
          // 但试穿变形同时要求 standardizedImagePath 非空，不会误用；
          // 下次成功标准化会覆盖。
          garmentSkeleton:
              hasNewImage ? _garmentSkeleton : _editing!.garmentSkeleton,
          storageRoom: _storageRoom ?? '',
          storageFurniture: _storageFurniture ?? '',
          storageZone: _storageZone ?? '',
          storageLayer: _storageLayer ?? '',
          zoneId: _zoneId ?? '',
          imageHash: hasNewImage ? _imageHash : _editing!.imageHash,
          updatedAt: DateTime.now(),
        );
        await notifier.saveItem(updated);
        // 换图成功后再清理旧图，避免中途失败丢图。
        if (hasNewImage) {
          await ImageProcessor.instance
              .deleteItemImages(_editing!.imagePath, _editing!.thumbPath);
        }
      } else {
        final WardrobeItem item = WardrobeItem.create(
          name: name,
          category: _category,
          subcategory: _subcategory ?? '',
          color: _color ?? '',
          colorHex: _colorHex,
          material: _material ?? '',
          fit: _fit ?? '',
          pattern: _pattern ?? '',
          season: _season ?? '',
          style: styleValue,
          customTags: customTags,
          aiSuggestedCategory: null,
          isAiVerified: false,
          measurements: measurements,
          imagePath: _imagePath,
          thumbPath: _thumbPath,
          standardizedImagePath: _standardizedImagePath,
          garmentSkeleton: _garmentSkeleton,
          storageRoom: _storageRoom ?? '',
          storageFurniture: _storageFurniture ?? '',
          storageZone: _storageZone ?? '',
          storageLayer: _storageLayer ?? '',
          zoneId: _zoneId ?? '',
          imageHash: _imageHash,
        );
        await notifier.add(item);
      }

      // 自定义标签沉淀进「我的常用标签库」（不阻断主流程）。
      try {
        await DatabaseHelper.instance.addFrequentTags(customTags);
      } catch (_) {
        // 常用标签写入失败不影响已保存的单品。
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已保存到本地衣橱')),
        );
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // -------------------- 构建 --------------------

  @override
  Widget build(BuildContext context) {
    // 编辑模式且目标单品已被删除 / 不存在。
    if (widget.itemId != null && _initialized && _editing == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('编辑单品')),
        body: const Center(child: Text('未找到该单品')),
      );
    }

    final String title = widget.itemId == null ? '添加单品' : '编辑单品';

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _buildPhotoSection(),
            const SizedBox(height: 16),
            _buildTagSection(),
            const SizedBox(height: 16),
            _buildMeasurementSection(),
            const SizedBox(height: 16),
            _buildBasicSection(),
            const SizedBox(height: 16),
            _buildColorSection(),
            const SizedBox(height: 16),
            _buildAttributeSection(),
            const SizedBox(height: 16),
            _buildStorageSection(),
            const SizedBox(height: 24),
            AppButton(
              label: _saving ? '保存中…' : '保存到衣橱',
              logName: '保存到衣橱',
              icon: Icons.check,
              isLoading: _saving,
              expand: true,
              onPressedAsync: _save,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  // -------- 照片 --------

  Widget _buildPhotoSection() {
    final ThemeData theme = Theme.of(context);
    final String? previewPath = _imagePath.isNotEmpty
        ? _imagePath
        : (_editing != null && _editing!.imagePath.isNotEmpty
            ? _editing!.imagePath
            : null);

    return SectionCard(
      title: '照片',
      children: <Widget>[
        // 拍照引导：先选品类，下方虚线框提示取景位置。
        _buildCategoryChips(),
        const SizedBox(height: 12),
        // 拍照引导虚线框：无图时作取景目标，有图时叠加便于判断对准。
        Stack(
          children: <Widget>[
            if (previewPath != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(previewPath),
                  height: 200,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  // 解码降采样，避免大图占满内存。
                  cacheWidth: 720,
                  errorBuilder: (_, __, ___) => _photoPlaceholder(theme),
                ),
              )
            else
              _photoPlaceholder(theme),
            // 品类虚线引导框（对准后变绿）。
            Positioned.fill(child: _buildGuideOverlay()),
            // 选图后的处理 / 标准化进度遮罩。
            if (_processingImage || _standardizing)
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      const CircularProgressIndicator(color: Colors.white),
                      const SizedBox(height: 8),
                      Text(
                        _standardizing ? '生成标准化图…' : '处理中…',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: AppButton.compact(
                label: '拍照',
                icon: Icons.camera_alt_outlined,
                variant: AppButtonVariant.outlined,
                isDisabled: _processingImage || _standardizing,
                expand: true,
                onPressedAsync: () => _pickImage(ImageSource.camera),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppButton.compact(
                label: '从相册选择',
                icon: Icons.photo_library_outlined,
                variant: AppButtonVariant.outlined,
                isDisabled: _processingImage || _standardizing,
                expand: true,
                onPressedAsync: () => _pickImage(ImageSource.gallery),
              ),
            ),
          ],
        ),
        // 外接摄像头（试衣镜预留接口）：手机形态提示未接入。
        const SizedBox(height: 8),
        AppButton(
          label: '外接摄像头（试衣镜预留）',
          icon: Icons.camera_indoor_outlined,
          variant: AppButtonVariant.outlined,
          isDisabled: _processingImage,
          expand: true,
          onPressedAsync: _pickExternalCamera,
        ),
        const SizedBox(height: 8),
        AppButton(
          label: '查看标准参考样式（${categoryLabel(_category)}）',
          logName: '查看标准参考样式',
          icon: Icons.collections_outlined,
          variant: AppButtonVariant.outlined,
          expand: true,
          onPressed: _showCategoryReference,
        ),
        const SizedBox(height: 8),
        // 标准参考样式内联展示（与引导框并列，便于对照拍摄）。
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 64,
                height: 96,
                child: _buildReferenceArt(height: 96, width: 64),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '对照示意：把${categoryLabel(_category)}摆成左侧轮廓形状，'
                  '并尽量贴近虚线引导框，可提升识别与试穿效果。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 拍照引导：横向品类 Chips（上衣/下装/连衣裙/外套/鞋/配饰）。
  /// 选中后直接设置分类与默认子分类，引导框随品类变换形状。
  Widget _buildCategoryChips() {
    final ThemeData theme = Theme.of(context);
    final bool isDress = _subcategory == '连衣裙' || _subcategory == 'dress';
    final String currentLabel = isDress ? '连衣裙' : _category;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('先选品类，按虚线框拍摄', style: theme.textTheme.labelMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _kQuickCats.map((c) {
            final bool selected = c.label == currentLabel;
            return ChoiceChip(
              label: Text(c.label),
              selected: selected,
              onSelected: (_) => _selectQuickCategory(c),
            );
          }).toList(),
        ),
      ],
    );
  }

  void _selectQuickCategory(
      ({String label, String category, String? subcategory}) c) {
    setState(() {
      _category = c.category;
      _subcategory = c.subcategory;
      _guideAligned = false; // 切换品类后需重新拍摄对准。
    });
  }

  /// 拍照引导虚线框覆盖层（品类形状，对准后变绿）。
  Widget _buildGuideOverlay() {
    final ThemeData theme = Theme.of(context);
    final bool isDress = _subcategory == '连衣裙' || _subcategory == 'dress';
    final String shape = isDress ? 'dress' : _category;
    return IgnorePointer(
      child: CustomPaint(
        painter: _GarmentGuidePainter(
          shape: shape,
          aligned: _guideAligned,
          baseColor: theme.colorScheme.primary.withValues(alpha: 0.85),
          alignedColor: Colors.green,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  /// 拍照后按当前品类自动估算尺寸（仅当用户尚未手动填写时），
  /// 用于试穿预览的衣长判断；用户可在「衣物尺寸」区修改。
  void _autoFillMeasurementsFromCategory() {
    final ItemMeasurements d = defaultMeasurementsFor(_category, _subcategory ?? '');
    void setIfEmpty(TextEditingController c, double? v) {
      if (c.text.isEmpty && v != null) {
        c.text = v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
      }
    }

    setIfEmpty(_mLenController, d.lengthCm);
    setIfEmpty(_mSleeveController, d.sleeveCm);
    setIfEmpty(_mShoulderController, d.shoulderCm);
    setIfEmpty(_mPantController, d.pantCm);
    setIfEmpty(_mDressController, d.dressCm);
  }

  Widget _photoPlaceholder(ThemeData theme) {
    return Container(
      height: 160,
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Center(
        child: Icon(Icons.add_a_photo_outlined, size: 40),
      ),
    );
  }

  // -------- 标签兜底系统（AI 就位前快速录入） --------

  /// 标签总卡片：语音录入 + 四维度 Chip 选择器 + 自定义标签输入。
  Widget _buildTagSection() {
    return SectionCard(
      title: '标签（AI 就位前快速录入）',
      children: <Widget>[
        _buildVoiceBar(),
        const SizedBox(height: 12),
        _buildTagGroup(PresetTags.category, _selCategory,
            single: true, onCategory: true),
        const SizedBox(height: 12),
        _buildTagGroup(PresetTags.color, _selColor, single: true, isColor: true),
        const SizedBox(height: 12),
        _buildTagGroup(PresetTags.material, _selMaterial, single: false),
        const SizedBox(height: 12),
        _buildTagGroup(PresetTags.style, _selStyle, single: false),
        const SizedBox(height: 12),
        _buildCustomTagInput(),
      ],
    );
  }

  // -------- 衣物尺寸（选填，试穿预览用） --------

  /// 衣物尺寸区块：快捷长度标注 + 按品类显示的选填输入框。
  Widget _buildMeasurementSection() {
    final ThemeData theme = Theme.of(context);
    return SectionCard(
      title: '衣物尺寸（选填，cm）',
      children: <Widget>[
        Text(
          '用于试穿预览的衣长判断；未填写时按品类默认值（常规款）估算',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
        const SizedBox(height: 8),
        // 长度标注快捷选择：一键按品类默认值 × 系数填入主长度。
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: LengthPreset.values
              .map(
                (LengthPreset p) => ActionChip(
                  label: Text(p.label),
                  onPressed: () => _applyLengthPreset(p),
                ),
              )
              .toList(),
        ),
        const SizedBox(height: 12),
        _buildMeasurementFields(),
      ],
    );
  }

  /// 按品类显示对应的尺寸输入：上/外套 → 衣长/袖长/肩宽；下装 → 裤长（或
  /// 半身裙/连衣裙 → 裙长）。两列排布，紧凑不占屏。
  Widget _buildMeasurementFields() {
    final bool isDress =
        _subcategory == '连衣裙' || _subcategory == 'dress';
    final bool isSkirt =
        !isDress && (_subcategory == '半身裙' || _subcategory == 'skirt');
    final List<(String, TextEditingController)> fields;
    switch (_category) {
      case 'bottom':
        fields = isSkirt
            ? <(String, TextEditingController)>[('裙长', _mDressController)]
            : <(String, TextEditingController)>[('裤长', _mPantController)];
      case 'top':
      case 'outer':
        fields = isDress
            ? <(String, TextEditingController)>[
                ('裙长', _mDressController),
                ('肩宽', _mShoulderController),
              ]
            : <(String, TextEditingController)>[
                ('衣长', _mLenController),
                ('袖长', _mSleeveController),
                ('肩宽', _mShoulderController),
              ];
      default:
        return const SizedBox.shrink(); // 鞋 / 配饰不录尺寸。
    }
    return Column(
      children: <Widget>[
        for (int i = 0; i < fields.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _measurementField(fields[i].$1, fields[i].$2),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: i + 1 < fields.length
                      ? _measurementField(fields[i + 1].$1, fields[i + 1].$2)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 单个尺寸输入框（数字键盘，cm）。
  Widget _measurementField(String label, TextEditingController controller) {
    return TextField(
      controller: controller,
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        suffixText: 'cm',
        isDense: true,
      ),
    );
  }

  /// 应用长度标注快捷档位：主长度（衣长/裤长/裙长）= 品类默认值 × 档位系数。
  void _applyLengthPreset(LengthPreset preset) {
    final String sub = _subcategory ?? '';
    final ItemMeasurements d =
        defaultMeasurementsFor(_category, sub);
    double? base;
    TextEditingController target;
    if (_category == 'bottom' && !(sub == '半身裙' || sub == 'skirt')) {
      base = d.pantCm;
      target = _mPantController;
    } else if (sub == '连衣裙' || sub == 'dress' || sub == '半身裙' ||
        sub == 'skirt') {
      base = d.dressCm;
      target = _mDressController;
    } else {
      base = d.lengthCm;
      target = _mLenController;
    }
    if (base == null) return; // 该品类无默认长度（鞋/配饰）。
    final double v = base * preset.factor;
    setState(() {
      target.text = v == v.roundToDouble()
          ? v.round().toString()
          : v.toStringAsFixed(1);
    });
  }

  /// 汇总已填尺寸为 [ItemMeasurements]（空输入 → null）。
  ItemMeasurements _collectMeasurements() {
    double? parse(TextEditingController c) {
      final String s = c.text.trim();
      if (s.isEmpty) return null;
      return double.tryParse(s);
    }

    return ItemMeasurements(
      lengthCm: parse(_mLenController),
      sleeveCm: parse(_mSleeveController),
      shoulderCm: parse(_mShoulderController),
      pantCm: parse(_mPantController),
      dressCm: parse(_mDressController),
    );
  }

  /// 单个维度分组（Wrap 排布 Chip）。颜色维度用色块 Chip，其余用 FilterChip。
  Widget _buildTagGroup(
    PresetTagGroup group,
    Set<String> selected, {
    bool single = false,
    bool isColor = false,
    bool onCategory = false,
  }) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(group.label, style: theme.textTheme.labelMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: group.tags.map((String tag) {
            final bool sel = selected.contains(tag);
            if (isColor) {
              return _colorChip(tag, PresetTags.colorHex(tag), sel);
            }
            return FilterChip(
              label: Text(tag),
              selected: sel,
              onSelected: (_) => _toggleTag(group.key, tag, selected,
                  single: single, onCategory: onCategory),
            );
          }).toList(),
        ),
      ],
    );
  }

  /// 颜色色块 Chip（圆点 + 标签，选中打勾）。
  Widget _colorChip(String tag, String hex, bool selected) {
    final ThemeData theme = Theme.of(context);
    // 裸 GestureDetector 只命中 34dp 圆点本身，点下方文字没反应；
    // AppTapArea 补 ≥48dp 热区（圆点居中，视觉不变）+ 点击日志 + 防连点。
    return AppTapArea(
      semanticLabel: '颜色 $tag',
      onTap: () => _toggleTag('color', tag, _selColor, isColor: true),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _parseHex(hex),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
            child: selected
                ? const Icon(Icons.check, size: 18, color: Colors.white)
                : null,
          ),
          const SizedBox(height: 4),
          Text(tag, style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }

  /// 切换某标签选中态；按维度处理联动（颜色/品类单选，材质同步 _material）。
  void _toggleTag(
    String key,
    String tag,
    Set<String> selected, {
    bool single = false,
    bool isColor = false,
    bool onCategory = false,
  }) {
    setState(() {
      if (isColor) {
        if (_selColor.contains(tag)) {
          _selColor.clear();
          _color = null;
          _colorHex = '';
          _hexController.text = '';
        } else {
          _selColor.clear();
          _selColor.add(tag);
          _color = tag;
          _colorHex = PresetTags.colorHex(tag);
          _hexController.text = _colorHex;
        }
        return;
      }
      if (single) {
        if (selected.contains(tag)) {
          selected.clear();
          if (onCategory) {
            _category = kCategoryOrder.first;
            _subcategory = null;
          }
        } else {
          selected.clear();
          selected.add(tag);
          if (onCategory) {
            final CategoryMapping? m = PresetTags.kCategoryToCode[tag];
            if (m != null) {
              _category = m.broad;
              _subcategory = m.sub;
            }
          }
        }
      } else {
        if (selected.contains(tag)) {
          selected.remove(tag);
        } else {
          selected.add(tag);
        }
        if (key == 'material') _syncMaterialFromSelection();
      }
    });
  }

  /// 由材质选中集合同步 _material（取首个真实材质）。
  void _syncMaterialFromSelection() {
    final String? real = _selMaterial
        .where((String m) => PresetTags.kRealMaterials.contains(m))
        .cast<String?>()
        .firstOrNull;
    _material = real;
  }

  Color _parseHex(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    return value == null ? Colors.grey : Color(0xFF000000 | value);
  }

  /// 自定义标签输入区：当前自定义标签（可删）+ 我的常用建议 + 输入框。
  Widget _buildCustomTagInput() {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('自定义标签', style: theme.textTheme.labelMedium),
        const SizedBox(height: 8),
        if (_customTags.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _customTags.map((String t) {
              return InputChip(
                label: Text(t),
                onDeleted: () => setState(() => _customTags.remove(t)),
                deleteIcon: const Icon(Icons.close, size: 16),
              );
            }).toList(),
          ),
        if (_frequentTags.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Text('我的常用：', style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _frequentTags
                .where((String t) => !_customTags.contains(t))
                .map(
                  (String t) => ActionChip(
                    label: Text(t),
                    onPressed: () => setState(() {
                      if (!_customTags.contains(t)) _customTags.add(t);
                    }),
                  ),
                )
                .toList(),
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: TextFormField(
                controller: _customTagController,
                decoration: const InputDecoration(
                  labelText: '添加自定义标签',
                  hintText: '如：男友送的',
                  isDense: true,
                ),
                onFieldSubmitted: (_) => _addCustomTag(),
              ),
            ),
            // IconButton → AppIconButton：48dp 热区 + 点击日志 + 防重复点击。
            AppIconButton(
              icon: Icons.add,
              tooltip: '添加',
              onPressed: _addCustomTag,
            ),
          ],
        ),
      ],
    );
  }

  void _addCustomTag() {
    final String t = _customTagController.text.trim();
    if (t.isEmpty) return;
    setState(() {
      if (!_customTags.contains(t)) _customTags.add(t);
      _customTagController.clear();
    });
  }

  /// 语音录入条：麦克风按钮 + 实时/最终结果展示。
  Widget _buildVoiceBar() {
    final ThemeData theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              _listening
                  ? '聆听中…${_voiceInterim.isNotEmpty ? '（$_voiceInterim）' : ''}'
                  : (_voiceInterim.isNotEmpty
                      ? '识别：$_voiceInterim'
                      : '按麦克风说特征，如「蓝色牛仔外套，休闲风」'),
              style: theme.textTheme.bodySmall,
            ),
          ),
          AppIconButton(
            icon: _listening ? Icons.stop_circle : Icons.mic,
            tooltip: _listening ? '停止' : '语音录入',
            logName: '语音录入麦克风',
            color: _listening
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
            onPressed: _listening ? _stopVoice : _startVoice,
          ),
        ],
      ),
    );
  }

  Future<void> _startVoice() async {
    final bool ok = await OfflineAsrService.instance.initialize();
    if (!ok) {
      _showMsg('无法初始化语音识别，请检查麦克风权限');
      return;
    }
    setState(() => _listening = true);
    await OfflineAsrService.instance.startListening(
      onResult: (String text, bool isFinal) {
        if (!mounted) return;
        setState(() => _voiceInterim = text);
        if (isFinal) _applyVoiceResult(text);
      },
    );
  }

  Future<void> _stopVoice() async {
    final String text = await OfflineAsrService.instance.stopListening();
    if (!mounted) return;
    setState(() => _listening = false);
    if (text.isNotEmpty) _applyVoiceResult(text);
  }

  /// 将语音识别结果经 [PresetTags.parseTranscript] 解析后自动勾选对应标签，
  /// 未匹配片段填入自定义标签，并以离线 TTS 播报反馈。
  void _applyVoiceResult(String text) {
    final ParsedTags parsed = PresetTags.parseTranscript(text);
    if (parsed.isEmpty) {
      _showMsg('未识别到预置标签，可手动选择或补充自定义标签');
      return;
    }
    setState(() {
      if (parsed.color != null) {
        _selColor.clear();
        _selColor.add(parsed.color!);
        _color = parsed.color;
        _colorHex = parsed.colorHex ?? '';
        _hexController.text = _colorHex;
      }
      if (parsed.material != null) {
        _selMaterial.add(parsed.material!);
        _syncMaterialFromSelection();
      }
      for (final String s in parsed.styles) {
        _selStyle.add(s);
      }
      if (parsed.categoryTag != null) {
        _selCategory.clear();
        _selCategory.add(parsed.categoryTag!);
        _category = parsed.categoryBroad ?? _category;
        _subcategory = parsed.subcategory;
      }
      for (final String c in parsed.customTags) {
        if (!_customTags.contains(c)) _customTags.add(c);
      }
    });
    final List<String> spoken = <String>[
      if (parsed.color != null) parsed.color!,
      if (parsed.material != null) parsed.material!,
      ...parsed.styles,
      if (parsed.categoryTag != null) parsed.categoryTag!,
      ...parsed.customTags,
    ];
    if (spoken.isNotEmpty) {
      unawaited(PiperTtsService.instance
          .speak('已识别：${spoken.join('、')}'));
    }
  }

  void _showMsg(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
      );
    }
  }

  /// 解析选中 → 自定义标签列表（材质中的「厚度/季节」属性归入自定义，去重保序）。
  List<String> _resolveCustomTags() {
    final List<String> custom = List<String>.from(_customTags);
    for (final String m in _selMaterial) {
      if (!PresetTags.kRealMaterials.contains(m) && !custom.contains(m)) {
        custom.add(m);
      }
    }
    final List<String> dedup = <String>[];
    for (final String t in custom) {
      if (!dedup.contains(t)) dedup.add(t);
    }
    return dedup;
  }

  // -------- 基本信息（名称 / 分类 / 子分类） --------

  Widget _buildBasicSection() {
    return SectionCard(
      title: '基本信息',
      children: <Widget>[
        TextFormField(
          controller: _nameController,
          decoration: InputDecoration(
            labelText: '名称（可选）',
            hintText: '留空将自动生成',
            suffixIcon: TextButton(
              onPressed: () =>
                  setState(() => _nameController.text = _autoName()),
              child: const Text('自动生成'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _category,
          decoration: const InputDecoration(labelText: '分类', isDense: true),
          items: kCategoryOrder
              .map((String code) => DropdownMenuItem<String>(
                    value: code,
                    child: Text(categoryLabel(code)),
                  ))
              .toList(),
          onChanged: (String? v) => setState(() {
            if (v == null) return;
            _category = v;
            _subcategory = null; // 分类切换后子分类重置。
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _subcategory,
          decoration: const InputDecoration(labelText: '子分类（可选）', isDense: true),
          hint: const Text('请选择'),
          items: (kSubcategoryMap[_category] ?? const <String, String>{})
              .entries
              .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                    value: e.key,
                    child: Text(e.value),
                  ))
              .toList(),
          onChanged: (String? v) => setState(() => _subcategory = v),
        ),
      ],
    );
  }

  // -------- 颜色（20 色板 + 自定义 Hex） --------

  Widget _buildColorSection() {
    final ThemeData theme = Theme.of(context);

    return SectionCard(
      title: '颜色',
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: kColorMap.entries.map((MapEntry<String, String> e) {
            final bool selected = _color == e.key;
            return AppTapArea(
              semanticLabel: '颜色 ${e.key}',
              onTap: () => setState(() {
                _color = e.key;
                _colorHex = e.value;
                _hexController.text = e.value;
                _selColor.clear();
                _selColor.add(e.key);
              }),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: _hexToColor(e.value),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                    width: selected ? 3 : 1,
                  ),
                ),
                child: selected
                    ? const Icon(
                        Icons.check,
                        size: 18,
                        color: Colors.white,
                      )
                    : null,
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: TextFormField(
                controller: _hexController,
                decoration: const InputDecoration(
                  labelText: '自定义色值',
                  hintText: '#RRGGBB',
                  isDense: true,
                ),
                onChanged: (String v) {
                  final String hex = v.trim();
                  if (_isValidHex(hex)) {
                    setState(() {
                      _colorHex = hex;
                      // 命中色板则联动名称，否则归为「自定义」。
                      String? matched;
                      for (final MapEntry<String, String> e
                          in kColorMap.entries) {
                        if (e.value.toLowerCase() == hex.toLowerCase()) {
                          matched = e.key;
                          break;
                        }
                      }
                      _color = matched ?? '自定义';
                    });
                  }
                },
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: _isValidHex(_colorHex) ? _hexToColor(_colorHex) : null,
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // -------- 属性（材质 / 版型 / 图案 / 季节） --------

  Widget _buildAttributeSection() {
    return SectionCard(
      title: '属性',
      children: <Widget>[
        DropdownButtonFormField<String>(
          initialValue: _material,
          decoration: const InputDecoration(labelText: '材质（可选）', isDense: true),
          hint: const Text('请选择'),
          items: kMaterialOptions
              .map((String m) => DropdownMenuItem<String>(
                    value: m,
                    child: Text(m),
                  ))
              .toList(),
          onChanged: (String? v) => setState(() {
            _material = v;
            // 同步材质选中集：清除旧真实材质，加入新选（若有）。
            _selMaterial
                .removeWhere((String e) => PresetTags.kRealMaterials.contains(e));
            if (v != null && PresetTags.kRealMaterials.contains(v)) {
              _selMaterial.add(v);
            }
          }),
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _fit,
                decoration:
                    const InputDecoration(labelText: '版型（可选）', isDense: true),
                hint: const Text('请选择'),
                items: kFitMap.entries
                    .map((MapEntry<String, String> e) =>
                        DropdownMenuItem<String>(
                          value: e.key,
                          child: Text(e.value),
                        ))
                    .toList(),
                onChanged: (String? v) => setState(() => _fit = v),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _pattern,
                decoration:
                    const InputDecoration(labelText: '图案（可选）', isDense: true),
                hint: const Text('请选择'),
                items: kPatternMap.entries
                    .map((MapEntry<String, String> e) =>
                        DropdownMenuItem<String>(
                          value: e.key,
                          child: Text(e.value),
                        ))
                    .toList(),
                onChanged: (String? v) => setState(() => _pattern = v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _season,
          decoration: const InputDecoration(labelText: '季节（可选）', isDense: true),
          hint: const Text('请选择'),
          items: kSeasonMap.entries
              .map((MapEntry<String, String> e) => DropdownMenuItem<String>(
                    value: e.key,
                    child: Text(e.value),
                  ))
              .toList(),
          onChanged: (String? v) => setState(() => _season = v),
        ),
      ],
    );
  }

  // -------- 存放位置（房间 -> 家具 -> 区域 -> 层数，四级联动） --------

  Widget _buildStorageSection() {
    final List<String> furnitureOptions =
        _storageRoom == null ? const <String>[] : (kStorageFurnitureByRoom[_storageRoom] ?? const <String>[]);
    final List<String> zoneOptions = _storageFurniture == null
        ? const <String>[]
        : (kStorageZoneByFurniture[_storageFurniture] ?? const <String>[]);

    return SectionCard(
      title: '存放位置',
      children: <Widget>[
        // 图片选择模式：家具照片点分区（与下方文字模式可并存）。
        StoragePhotoZonePicker(
          selectedZoneId: _zoneId,
          onPicked: (StorageFurniture furniture, StorageZone zone) {
            setState(() {
              _zoneId = zone.id;
              // 自动回填文字字段（位置指引文字兜底展示）。
              _storageFurniture = furniture.name;
              _storageZone = zone.zoneName;
            });
          },
        ),
        const Divider(height: 20),
        const Align(
          alignment: Alignment.centerLeft,
          child: Text('或手动填写（语音说位置）'),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: _storageRoom,
          decoration:
              const InputDecoration(labelText: '房间（可选）', isDense: true),
          hint: const Text('请选择'),
          items: kStorageRoomOptions
              .map((String s) => DropdownMenuItem<String>(value: s, child: Text(s)))
              .toList(),
          onChanged: (String? v) => setState(() {
            _storageRoom = v;
            _storageFurniture = null;
            _storageZone = null;
            _storageLayer = null;
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _storageFurniture,
          decoration:
              const InputDecoration(labelText: '家具（可选）', isDense: true),
          hint: const Text('先选择房间'),
          items: furnitureOptions
              .map((String s) => DropdownMenuItem<String>(value: s, child: Text(s)))
              .toList(),
          onChanged: (String? v) => setState(() {
            _storageFurniture = v;
            _storageZone = null;
            _storageLayer = null;
          }),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _storageZone,
          decoration:
              const InputDecoration(labelText: '区域（可选）', isDense: true),
          hint: const Text('先选择家具'),
          items: zoneOptions
              .map((String s) => DropdownMenuItem<String>(value: s, child: Text(s)))
              .toList(),
          onChanged: (String? v) => setState(() => _storageZone = v),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _storageLayer,
          decoration:
              const InputDecoration(labelText: '层数（可选）', isDense: true),
          hint: const Text('请选择'),
          items: kStorageLayerOptions
              .map((String s) => DropdownMenuItem<String>(value: s, child: Text(s)))
              .toList(),
          onChanged: (String? v) => setState(() => _storageLayer = v),
        ),
      ],
    );
  }

  // -------------------- 工具 --------------------

  /// 校验 '#RRGGBB' 格式。
  bool _isValidHex(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    return cleaned.length == 6 && int.tryParse(cleaned, radix: 16) != null;
  }

  /// 色值转 [Color]（非法回退灰色）。
  Color _hexToColor(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) return Colors.grey;
    return Color(0xFF000000 | value);
  }
}
