import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/app_log.dart';
import 'scale_tap.dart';

/// 异步点击回调（等待其完成后按钮自动解除 busy，期间忽略重复点击）。
typedef AppAsyncCallback = Future<void> Function();

/// 按钮视觉变体（统一对应 Material 3 语义）。
enum AppButtonVariant {
  /// 主操作：实心填充。
  filled,

  /// 次级操作：浅色填充（FilledButton.tonal）。
  tonal,

  /// 描边次级操作。
  outlined,

  /// 纯文字（最低视觉权重）。
  text,

  /// 危险操作（删除/清空），使用 error 色。
  danger,
}

/// 全应用统一按钮。
///
/// 目标：**消灭「按了没反应」**。统一提供 5 件此前各处重复实现、且经常漏掉的事：
///
/// 1. **触控目标 ≥48dp**：由 [minimumSize] 强制（Material 默认仅 40dp 高），
///    并显式 `tapTargetSize: shrinkWrap`，使「视觉框 = 命中框」，不产生幽灵边距；
/// 2. **防重复点击**：异步执行中（`_busy`）与 350ms 抖动窗口内的重复点击被忽略并记日志；
/// 3. **加载态**：[isLoading] 或使用 [onPressedAsync] 时自动转圈并禁用，避免重复提交；
/// 4. **禁用态**：[isDisabled] 即灰掉且不触发回调（而非「点了没日志、不知道为什么」）；
/// 5. **统一日志**：每次点击落到 `ui.tap` 标签，含按钮名与忽略原因，便于定位。
///
/// 用法：
/// ```dart
/// AppButton(
///   label: '下载',
///   icon: Icons.download,
///   onPressedAsync: () => mp.startDownload(info),
/// )
/// ```
///
/// 密集列表行（如意愿相近的相邻按钮）用 [AppButton.compact]（高度 40dp），
/// 避免 48dp 命中框互相吞掉邻居点击。
class AppButton extends StatefulWidget {
  /// 文案（同时作为默认日志名与语义标签）。
  final String label;

  /// 同步回调。与 [onPressedAsync] 二选一。
  final VoidCallback? onPressed;

  /// 异步回调：执行期间按钮自动进入加载态，结束后自动恢复。
  final AppAsyncCallback? onPressedAsync;

  /// 前置按钮图标（加载态自动替换为转圈）。
  final IconData? icon;

  /// 视觉变体，默认 [AppButtonVariant.filled]。
  final AppButtonVariant variant;

  /// 外部控制的加载态（异步回调期间自动叠加）。
  final bool isLoading;

  /// 禁用态（灰掉且不响应）。
  final bool isDisabled;

  /// 是否撑满父容器宽度。
  final bool expand;

  /// 紧凑模式（高度 40dp），仅用于密集行。
  final bool compact;

  /// 无障碍提示（长按时朗读；缺省用 [label]）。
  final String? tooltip;

  /// 日志里的按钮名（缺省 [label]）。
  final String? logName;

  /// 文案样式（列表内的 12 号小按钮会用它）。
  final TextStyle? labelStyle;

  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.onPressedAsync,
    this.icon,
    this.variant = AppButtonVariant.filled,
    this.isLoading = false,
    this.isDisabled = false,
    this.expand = false,
    this.compact = false,
    this.tooltip,
    this.logName,
    this.labelStyle,
  }) : assert(onPressed != null || onPressedAsync != null || isDisabled,
            'onPressed / onPressedAsync 至少要给一个（除非传 isDisabled=true）');

  /// 紧凑变体（见 [compact]）。
  const AppButton.compact({
    super.key,
    required this.label,
    this.onPressed,
    this.onPressedAsync,
    this.icon,
    this.variant = AppButtonVariant.text,
    this.isLoading = false,
    this.isDisabled = false,
    this.expand = false,
    this.tooltip,
    this.logName,
    this.labelStyle,
  }) : compact = true;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  /// 抖动脉冲窗口：手抖/连点导致的重复触发在此窗口内被吞掉。
  static const Duration _kDebounce = Duration(milliseconds: 350);

  bool _busy = false;
  DateTime? _lastTapAt;

  bool get _hasCallback =>
      widget.onPressed != null || widget.onPressedAsync != null;

  String get _name => widget.logName ?? widget.label;

  @override
  void didUpdateWidget(AppButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 外部把 loading 收回后，确保内部 busy 不会卡死（防御：异步抛错未走 finally）。
    if (!widget.isLoading && oldWidget.isLoading && mounted && _busy) {
      setState(() => _busy = false);
    }
  }

  Future<void> _handleTap() async {
    // 1) 异步执行中 —— 连点/长按后快速再点都吞掉。
    if (_busy) {
      AppLog.d('ui.tap', '忽略重复点击（异步执行中）: $_name');
      return;
    }
    // 2) 抖动窗口内的重复点击。
    final DateTime now = DateTime.now();
    if (_lastTapAt != null && now.difference(_lastTapAt!) < _kDebounce) {
      AppLog.d('ui.tap', '忽略抖动重复点击: $_name');
      return;
    }
    _lastTapAt = now;

    AppLog.d('ui.tap', '点击: $_name');
    final AppAsyncCallback? async = widget.onPressedAsync;
    if (async == null) {
      widget.onPressed?.call();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await async();
    } catch (e, st) {
      AppLog.e('ui.tap', '点击 $_name 后回调抛异常', e, st);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool loading = widget.isLoading || _busy;
    final bool enabled = _hasCallback && !widget.isDisabled && !loading;
    final VoidCallback? handler = enabled ? _handleTap : null;

    final ThemeData theme = Theme.of(context);
    final double minHeight = widget.compact ? 40 : 48;
    final double minWidth = widget.compact ? 48 : 64;

    // ⚠️ 铁律：**不许给 `ButtonStyle.minimumSize` 传带宽度的尺寸**。
    //
    // `ButtonStyleButton` 渲染时算的是
    // `effectiveConstraints = constraints.enforce(visualDensityConstraints)`
    // 之后再 `constraints.constrain(minimumSize)` —— 也就是把 minimumSize
    // 当成 **tight 尺寸强制**，而不是「不小于」。
    //
    // 后果（2026-09-23 设置页真机实测）：`Expanded(child: AppButton(label:'立即学习'))`
    // 落在 Row 里 → 整行被压成 64dp 宽，右侧 `Text` 只剩零星空间，
    // 中文按字换行 → 设置页大面积「文字竖排成一列」。
    //
    // 正确做法：宽度交给父约束（`expand` 才显式撑满），高度靠
    // [ConstrainedBox] + [tapTargetSize] 撑到 ≥48dp —— 命中框不变，
    // 但不再反过来挟持父布局宽度。
    const ButtonStyle baseStyle = ButtonStyle(
      // 显式 shrinkWrap + 自管最小高度：既满足 ≥48dp 触控基线，
      // 又不让 Material 再叠一层 48dp padding 造成行高突变或溢出。
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 12),
      ),
    );

    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (loading) ...<Widget>[
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: _foregroundOf(context),
            ),
          ),
          const SizedBox(width: 8),
        ] else if (widget.icon != null) ...<Widget>[
          Icon(widget.icon, size: 18),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            widget.label,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: widget.labelStyle,
          ),
        ),
      ],
    );

    ButtonStyle style = baseStyle;
    if (widget.variant == AppButtonVariant.danger) {
      style = baseStyle.merge(
        ButtonStyle(
          backgroundColor:
              WidgetStatePropertyAll<Color>(theme.colorScheme.error),
          foregroundColor:
              WidgetStatePropertyAll<Color>(theme.colorScheme.onError),
        ),
      );
    }
    if (widget.labelStyle != null) {
      style = style.merge(
        ButtonStyle(
          textStyle: WidgetStatePropertyAll<TextStyle>(widget.labelStyle!),
        ),
      );
    }

    Widget button;
    switch (widget.variant) {
      case AppButtonVariant.filled:
      case AppButtonVariant.danger:
        button = FilledButton(onPressed: handler, style: style, child: content);
        break;
      case AppButtonVariant.tonal:
        button = FilledButton.tonal(
            onPressed: handler, style: style, child: content);
        break;
      case AppButtonVariant.outlined:
        button =
            OutlinedButton(onPressed: handler, style: style, child: content);
        break;
      case AppButtonVariant.text:
        button = TextButton(onPressed: handler, style: style, child: content);
        break;
    }

    if (widget.expand) {
      // 显式撑满父宽（`double.infinity` 在 Row/Column 里会触发无界错误，
      // 由调用方保证父约束有界，或改用 `Wrap`）。
      button = SizedBox(width: double.infinity, child: button);
    } else {
      // 非撑满：用「最小尺寸」表达 48dp 基线。见 [baseStyle] 注释 ——
      // 不能用 ButtonStyle.minimumSize（会被当成 tight 强制尺寸）。
      button = ConstrainedBox(
        constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
        child: button,
      );
    }
    if (widget.tooltip != null) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    // 触感反馈：按下缩放 + 松手弹性回弹（仅可点时，消除「点了没反应」体感）。
    if (enabled) {
      button = ScaleTap(child: button);
    }
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip ?? widget.label,
      child: button,
    );
  }

  /// 按钮内指示器/图标的前景色（danger 变体要用 onError，否则看不见）。
  Color _foregroundOf(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    switch (widget.variant) {
      case AppButtonVariant.filled:
        return theme.colorScheme.onPrimary;
      case AppButtonVariant.tonal:
        return theme.colorScheme.onSecondaryContainer;
      case AppButtonVariant.outlined:
      case AppButtonVariant.text:
        return theme.colorScheme.primary;
      case AppButtonVariant.danger:
        return theme.colorScheme.onError;
    }
  }
}

/// 纯图标按钮（返回/刷新/删除等）。
///
/// 与 [AppButton] 一致：48dp 命中框（Material IconButton 默认已是 padded 48，
/// 但多处调用点 `padding: EdgeInsets.zero + constraints: BoxConstraints()` 把它压成
/// 16dp，「看着有按钮、点不中」的典型来源），统一日志、加载/禁用、防重复点击。
class AppIconButton extends StatefulWidget {
  /// 图标。
  final IconData icon;

  /// 无障碍与 Tooltip 文案（必填：纯图标没有文字可读）。
  final String tooltip;

  /// 同步回调。
  final VoidCallback? onPressed;

  /// 异步回调（执行期间禁用 + 转圈替代图标）。
  final AppAsyncCallback? onPressedAsync;

  /// 禁用态。
  final bool isDisabled;

  /// 加载态。
  final bool isLoading;

  /// 图标尺寸（默认 22）。
  final double iconSize;

  /// 前景色（缺省按 onSurfaceVariant）。
  final Color? color;

  /// 日志名（缺省用 tooltip）。
  final String? logName;

  const AppIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.onPressedAsync,
    this.isDisabled = false,
    this.isLoading = false,
    this.iconSize = 22,
    this.color,
    this.logName,
  }) : assert(onPressed != null || onPressedAsync != null || isDisabled,
            'onPressed / onPressedAsync 至少要给一个（除非传 isDisabled=true）');

  @override
  State<AppIconButton> createState() => _AppIconButtonState();
}

class _AppIconButtonState extends State<AppIconButton> {
  static const Duration _kDebounce = Duration(milliseconds: 350);

  bool _busy = false;
  DateTime? _lastTapAt;

  String get _name => widget.logName ?? widget.tooltip;

  Future<void> _handleTap() async {
    if (_busy) {
      AppLog.d('ui.tap', '忽略重复点击（异步执行中）: $_name');
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastTapAt != null && now.difference(_lastTapAt!) < _kDebounce) {
      AppLog.d('ui.tap', '忽略抖动重复点击: $_name');
      return;
    }
    _lastTapAt = now;
    AppLog.d('ui.tap', '点击图标: $_name');
    final AppAsyncCallback? async = widget.onPressedAsync;
    if (async == null) {
      widget.onPressed?.call();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await async();
    } catch (e, st) {
      AppLog.e('ui.tap', '点击 $_name 后回调抛异常', e, st);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool loading = widget.isLoading || _busy;
    final bool enabled =
        !widget.isDisabled && !loading && (widget.onPressed != null ||
            widget.onPressedAsync != null);

    final Widget result = Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: loading || widget.isDisabled
                  ? Colors.transparent
                  : theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: enabled ? 1 : 0.4),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: enabled ? _handleTap : null,
              child: DecoratedBox(
                // 关键：InkWell 在 Flutter 3.47 里**没有 behavior 参数**（InkResponse
                // 不接受 HitTestBehavior），默认 deferToChild ⇒ 只有子组件真实
                // 覆盖的区域参与命中，48dp 方块里除图标外的空白点了毫无反应。
                // DecoratedBox 会走 RenderDecoratedBox.hitTestSelf 覆盖整块，从而
                // 让热区 = 视觉框。透明色不可省略（否则就不是 DecoratedBox 了）。
                decoration: const BoxDecoration(color: Color(0x00000000)),
                child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: loading
                      ? SizedBox(
                          width: widget.iconSize - 4,
                          height: widget.iconSize - 4,
                          child: const CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          widget.icon,
                          size: widget.iconSize,
                          color: (widget.color ??
                                  theme.colorScheme.onSurfaceVariant)
                              .withValues(alpha: enabled ? 1 : 0.38),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
    // 触感反馈：按下缩放 + 松手弹性回弹（仅可点时）。
    return enabled ? ScaleTap(child: result) : result;
  }
}

/// 通用可点击热区（覆盖此前直接裸用 InkWell 的地方）。
///
/// 裸 `InkWell` 在 Flutter 3.47 **没有 `behavior` 参数**（InkResponse 不接受
/// `HitTestBehavior`），内部 GestureDetector 固定 `deferToChild`：只命中子组件真实
/// 覆盖的区域。典型翻车：`InkWell(Padding(Text(...)))` —— padding 只是渲染留白，
/// 用户点在文字周围的留白上毫无反应。
///
/// 本组件的修法：给子组件套一层透明 [DecoratedBox]（走
/// `RenderDecoratedBox.hitTestSelf` 覆盖整块）+ 强制最小 48dp 尺寸，并补上
/// 日志与防重复点击。
class AppTapArea extends StatefulWidget {
  /// 子组件。
  final Widget child;

  /// 点击回调。
  final VoidCallback? onTap;

  /// 异步回调（执行期间吞掉重复点击）。
  final AppAsyncCallback? onTapAsync;

  /// 长按回调（如「按住说话」）。
  final VoidCallback? onLongPress;

  /// 圆角（水波纹裁剪，缺省 12）。
  final BorderRadius? borderRadius;

  /// 最小宽度（缺省 48）。
  final double minWidth;

  /// 最小高度（缺省 48）。
  final double minHeight;

  /// 语义标签（缺省无，建议给）。
  final String? semanticLabel;

  /// 日志名（缺省用 semanticLabel）。
  final String? logName;

  /// 内边距。
  final EdgeInsetsGeometry? padding;

  const AppTapArea({
    super.key,
    required this.child,
    this.onTap,
    this.onTapAsync,
    this.onLongPress,
    this.borderRadius,
    this.minWidth = 48,
    this.minHeight = 48,
    this.semanticLabel,
    this.logName,
    this.padding,
  }) : assert(onTap != null || onTapAsync != null || onLongPress != null,
            '至少给一个手势回调');

  @override
  State<AppTapArea> createState() => _AppTapAreaState();
}

class _AppTapAreaState extends State<AppTapArea> {
  static const Duration _kDebounce = Duration(milliseconds: 350);

  bool _busy = false;
  DateTime? _lastTapAt;

  String get _name => widget.logName ?? widget.semanticLabel ?? '(未命名)';

  Future<void> _handleTap() async {
    if (_busy) {
      AppLog.d('ui.tap', '忽略重复点击（异步执行中）: $_name');
      return;
    }
    final DateTime now = DateTime.now();
    if (_lastTapAt != null && now.difference(_lastTapAt!) < _kDebounce) {
      AppLog.d('ui.tap', '忽略抖动重复点击: $_name');
      return;
    }
    _lastTapAt = now;
    AppLog.d('ui.tap', '点击热区: $_name');
    final AppAsyncCallback? async = widget.onTapAsync;
    if (async == null) {
      widget.onTap?.call();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await async();
    } catch (e, st) {
      AppLog.e('ui.tap', '点击 $_name 后回调抛异常', e, st);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget result = Semantics(
      button: widget.semanticLabel != null,
      label: widget.semanticLabel,
      enabled: true,
      child: InkWell(
        borderRadius: widget.borderRadius ?? BorderRadius.circular(12),
        onTap: (widget.onTap == null && widget.onTapAsync == null)
            ? null
            : _handleTap,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                AppLog.d('ui.tap', '长按热区: $_name');
                widget.onLongPress?.call();
              },
        child: DecoratedBox(
          // 见类注释：透明 DecoratedBox 走 RenderDecoratedBox.hitTestSelf，
          // 使整块 ≥48dp 区域都参与命中（含子组件之间的留白）。
          decoration: const BoxDecoration(color: Color(0x00000000)),
          child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: widget.minWidth,
                minHeight: widget.minHeight,
              ),
              child: Padding(
                padding: widget.padding ?? EdgeInsets.zero,
                child: widget.child,
              ),
            ),
          ),
        ),
    );
    // 触感反馈：按下缩放 + 松手弹性回弹（仅有点击回调时）。
    return (widget.onTap != null || widget.onTapAsync != null)
        ? ScaleTap(child: result)
        : result;
  }
}
