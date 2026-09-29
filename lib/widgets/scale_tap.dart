import 'package:flutter/material.dart';

/// 按压缩放触感反馈（「游戏般丝滑」的核心之一）。
///
/// 用 [Listener] 监听 pointer 按下/抬起，配合 [AnimatedScale] 在按下瞬间缩放到
/// [pressedScale]、松手用 `easeOutBack` 弹性回弹（带轻微 overshoot，模拟弹簧物理）。
///
/// 设计要点：
/// - **只动 `transform`**（GPU 合成属性），全程 60fps，不触发重排/重绘；
/// - 按下缩放快（~70ms），松手回弹稍慢且带弹性（~260ms），产生「跟手 + 有弹性」
///   的游戏手感，远胜 Material 默认的淡涟漪；
/// - [Listener] 只监听不拦截，不破坏子组件（InkWell / GestureDetector）自身的
///   点击/长按/涟漪；
/// - 尊重 `MediaQuery.disableAnimations`（无障碍「减弱动态效果」），关闭时不平移缩放。
///
/// 用法：包在任意可点组件外层即可。
/// ```dart
/// ScaleTap(child: AppButton(label: '下载', onPressed: ...))
/// ```
class ScaleTap extends StatefulWidget {
  /// 被包装的可点击内容。
  final Widget child;

  /// 按下时的缩放系数（0.92~0.98 之间为宜，越小越「软」）。
  final double pressedScale;

  /// 按下缩放的时长（宜短，跟手）。
  final Duration pressDuration;

  /// 松手回弹的时长（宜略长，带弹性）。
  final Duration releaseDuration;

  /// 是否启用（禁用时不缩放，仍透传手势）。
  final bool enabled;

  const ScaleTap({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
    this.pressDuration = const Duration(milliseconds: 70),
    this.releaseDuration = const Duration(milliseconds: 260),
    this.enabled = true,
  });

  @override
  State<ScaleTap> createState() => _ScaleTapState();
}

class _ScaleTapState extends State<ScaleTap> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final bool reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!widget.enabled || reduceMotion) {
      return widget.child;
    }
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        // 按下快、松手慢且带 overshoot：形成「按下去→弹回来」的弹簧手感。
        duration: _pressed ? widget.pressDuration : widget.releaseDuration,
        curve: _pressed ? Curves.easeOutCubic : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}
