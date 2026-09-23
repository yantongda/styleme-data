import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/constants.dart';
import '../models/wardrobe_item.dart';
import '../providers/voice_provider.dart';
import 'app_button.dart';

/// 打开单品弹窗（全屏 Dialog）。
///
/// - 背景半透明黑色（opacity 0.7）；
/// - 弹窗卡片占屏宽 90%、高 80%，圆角 20dp；
/// - 顶部大图（60%）、中部属性、底部操作按钮；
/// - 打开后 **5 秒倒计时**（顶部进度条）自动关闭；
/// - 点击弹窗（除按钮外）暂停倒计时，再次点击继续；
/// - 打开时 TTS 播报单品信息（名称、属性、存放位置）。
///
/// [onReplace] 为「换一件」回调：由调用方实现同品类替换并刷新组合图。
Future<void> showItemPopup(
  BuildContext context,
  WardrobeItem item, {
  VoidCallback? onReplace,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.7),
    barrierDismissible: false,
    builder: (BuildContext context) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 64),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ItemPopupDialog(item: item, onReplace: onReplace),
    ),
  );
}

/// 单品弹窗内容。
class ItemPopupDialog extends ConsumerStatefulWidget {
  final WardrobeItem item;
  final VoidCallback? onReplace;

  const ItemPopupDialog({super.key, required this.item, this.onReplace});

  @override
  ConsumerState<ItemPopupDialog> createState() => _ItemPopupDialogState();
}

class _ItemPopupDialogState extends ConsumerState<ItemPopupDialog>
    with SingleTickerProviderStateMixin {
  static const Duration _autoCloseAfter = Duration(seconds: 5);

  late final AnimationController _timer;
  bool _paused = false;
  bool _closed = false;

  /// 播报用的 notifier 引用：`dispose` 里**不能** `ref.read`
  /// （Riverpod 在 widget 销毁后使用 `ref` 会抛 `StateError:
  /// Cannot use "ref" after the widget was disposed.`），因此提前抓一份。
  VoiceNotifier? _voiceNotifier;

  @override
  void initState() {
    super.initState();
    _voiceNotifier = ref.read(voiceProvider.notifier);
    _timer = AnimationController(vsync: this, duration: _autoCloseAfter)
      ..addStatusListener((AnimationStatus status) {
        if (status == AnimationStatus.completed && !_closed) {
          _autoClose();
        }
      })
      ..forward();
    // 弹窗打开后播报单品信息（TTS）。
    WidgetsBinding.instance.addPostFrameCallback((_) => _speakItemInfo());
  }

  @override
  void dispose() {
    // ⚠️ 必须取消播报兜底计时器：弹窗只显示 5 秒，而兜底窗口是 8~35 秒，
    // 页面销毁时它必然还在挂 → `testWidgets` 的「无 pending timer」不变量失败，
    // 且真机上弹窗关掉后计时器仍会空转一次。
    _voiceNotifier?.cancelSpeakGuard();
    _timer.dispose();
    super.dispose();
  }

  /// 播报单品信息：名称、颜色、材质、版型、存放位置。
  void _speakItemInfo() {
    final WardrobeItem item = widget.item;
    final List<String> parts = <String>[
      if (item.name.isNotEmpty) item.name,
      if (item.color.isNotEmpty) item.color,
      if (item.material.isNotEmpty) item.material,
      if (item.storagePath.isNotEmpty) '存放在${item.storagePath}',
    ];
    if (parts.isEmpty) return;
    _voiceNotifier?.speakAndUpdate(parts.join('，'));
  }

  void _togglePause() {
    setState(() {
      _paused = !_paused;
      if (_paused) {
        _timer.stop();
      } else {
        _timer.forward();
      }
    });
  }

  void _autoClose() {
    if (_closed) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  void _showLocation() {
    final String path = widget.item.storagePath;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(path.isEmpty ? '未设置存放位置' : '存放位置：$path'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final WardrobeItem item = widget.item;

    return GestureDetector(
      onTap: _togglePause,
      child: Column(
        children: <Widget>[
          // 顶部：倒计时进度条（暂停时冻结）。
          LinearProgressIndicator(
            value: _timer.value,
            minHeight: 3,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
          ),
          // 大图（占 60% 高度）。
          Expanded(
            flex: 6,
            child: _bigImage(theme),
          ),
          // 中部：名称 + 属性标签 + 存放位置。
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.name.isEmpty ? '未命名单品' : item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if (!_paused)
                        Text(
                          '${_timer.value.toStringAsFixed(1)}s',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _tag(theme, categoryLabel(item.category),
                              icon: Icons.category_outlined),
                          if (item.subcategory.isNotEmpty)
                            _tag(
                                theme,
                                subcategoryLabel(
                                    item.category, item.subcategory)),
                          if (item.color.isNotEmpty)
                            _colorTag(theme, item.color, item.colorHex),
                          if (item.material.isNotEmpty)
                            _tag(theme, item.material),
                          if (item.fit.isNotEmpty)
                            _tag(theme, fitLabel(item.fit)),
                          if (item.pattern.isNotEmpty)
                            _tag(theme, patternLabel(item.pattern)),
                          if (item.season.isNotEmpty)
                            _tag(theme, seasonLabel(item.season)),
                          if (item.storagePath.isNotEmpty)
                            _tag(theme, item.storagePath,
                                icon: Icons.inventory_2_outlined),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 底部：操作按钮。
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: Row(
              children: <Widget>[
                // 三个按钮并排 → 一律 compact（40dp），避免 48dp 命中框在窄屏
                // 互相挤压或横向溢出。
                Expanded(
                  child: AppButton.compact(
                    label: '返回整体',
                    variant: AppButtonVariant.outlined,
                    onPressed: _autoClose,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton.compact(
                    label: '换一件',
                    variant: AppButtonVariant.filled,
                    // 未提供替换回调时保持禁用，但点击仍有 ui.tap 日志。
                    isDisabled: widget.onReplace == null,
                    onPressed: () => widget.onReplace?.call(),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton.compact(
                    label: '看位置',
                    variant: AppButtonVariant.outlined,
                    onPressed: _showLocation,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bigImage(ThemeData theme) {
    final WardrobeItem item = widget.item;
    final String? path = item.imagePath.isNotEmpty
        ? item.imagePath
        : (item.thumbPath.isNotEmpty ? item.thumbPath : null);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surfaceContainerHighest,
      child: path != null
          ? Image.file(
              File(path),
              fit: BoxFit.cover,
              width: double.infinity,
              cacheWidth: 720,
              errorBuilder: (_, __, ___) => _placeholder(theme),
            )
          : _placeholder(theme),
    );
  }

  Widget _placeholder(ThemeData theme) {
    return Center(
      child: Icon(
        Icons.checkroom_outlined,
        size: 48,
        color: theme.colorScheme.outline,
      ),
    );
  }

  Widget _tag(ThemeData theme, String text, {IconData? icon}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 14, color: theme.colorScheme.onSecondaryContainer),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Widget _colorTag(ThemeData theme, String name, String hex) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: _hexToColor(hex),
              shape: BoxShape.circle,
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            name,
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  Color _hexToColor(String hex) {
    final String cleaned = hex.replaceFirst('#', '');
    final int? value = int.tryParse(cleaned, radix: 16);
    if (value == null) return Colors.grey;
    return Color(0xFF000000 | value);
  }
}
