import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/responsive.dart';
import '../providers/voice_provider.dart';
import '../services/permission_helper.dart';
import '../utils/app_log.dart';
import '../utils/error_feedback.dart';
import 'scale_tap.dart';

/// 底部语音输入栏。
///
/// - 圆角输入框：实时识别文本自动填入，**可编辑后发送**；
/// - 右侧麦克风按钮：**长按说话（松开结束）或单击切换**；识别中显示波浪动画；
/// - 发送按钮：将输入框文本提交给上层。
///
/// 麦克风按钮的五态视觉反馈（此前只有「有/没有在听」两态，用户不知道卡在哪）：
/// | 相位 | 图标 | 颜色 | 额外反馈 |
/// |---|---|---|---|
/// | [MicPhase.idle] | mic | 主色 | 输入框提示「长按说话」 |
/// | [MicPhase.requestingPermission] | hourglass/spinner | 灰 | 明确告诉用户在等权限弹窗 |
/// | [MicPhase.listening] | mic + 扩散圈 | 主色脉冲 | 波浪动画 + 实时文本回填 |
/// | [MicPhase.processing] | 转圈 | 主色 | 提示「正在理解…」 |
/// | [MicPhase.speaking] | volume_up | 绿 | 禁用，提示「正在播报…」 |
///
/// 麦克风权限在**首次按下时前置检查**（[PermissionHelper.ensure]）：被拒时弹引导去
/// 系统设置，绝不进入聆听状态（避免「按了半天没反应」）。
class VoiceInputBar extends ConsumerStatefulWidget {
  /// 极简模式：隐藏文本框，仅保留大麦克风按钮（按住说话）+ 聆听提示。
  final bool showTextField;

  /// 极简模式下是否水平居中麦克风按钮。
  final bool centerMic;

  const VoiceInputBar({
    super.key,
    this.showTextField = true,
    this.centerMic = false,
  });

  @override
  ConsumerState<VoiceInputBar> createState() => _VoiceInputBarState();
}

/// 麦克风按钮相位（比 VoiceStatus 多一个「权限请求中」的本地态）。
enum MicPhase {
  /// 空闲。
  idle,

  /// 正在请求麦克风权限（等待系统弹窗）。
  requestingPermission,

  /// 聆听中。
  listening,

  /// 识别完成，等待处理。
  processing,

  /// TTS 播报中（麦克风禁用）。
  speaking,
}

class _VoiceInputBarState extends ConsumerState<VoiceInputBar>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  late final AnimationController _waveController;
  bool _hasText = false;

  /// 最近一次聆听结束但未识别到文本（真机「没反应」体感）：提示「未听清」。
  bool _notHeard = false;

  /// 本地「权限请求中」标记（VoiceStatus 里没有这一态）。
  bool _requestingPermission = false;

  /// 防重复点击兜底：begin/end 是异步的，连点会重复开关录音。
  bool _handlingMic = false;

  @override
  void initState() {
    super.initState();
    AppLog.i('lifecycle', 'VoiceInputBar initState (showTextField='
        '${widget.showTextField}, centerMic=${widget.centerMic})');
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    AppLog.i('lifecycle', 'VoiceInputBar dispose');
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _waveController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 聆听时启动脉冲动画，停止后暂停（避免常驻 ticker 导致测试 settle 超时）。
    final bool listening =
        ref.read(voiceProvider).status == VoiceStatus.listening;
    if (listening && !_waveController.isAnimating) {
      _waveController.repeat();
    } else if (!listening && _waveController.isAnimating) {
      _waveController.stop();
    }
  }

  void _onTextChanged() {
    final bool has = _controller.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
  }

  /// 监听最终识别文本：自动填入输入框；上层消费完（finalText 清空）后清空输入框。
  void _handleFinalText(String? prev, String next) {
    AppLog.d('asr', '最终文本: "$next"（prev="${prev ?? ''}"）');
    if (next.isNotEmpty) {
      _controller.text = next;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    } else if (prev != null && prev.isNotEmpty) {
      _controller.clear();
    }
  }

  /// 监听实时（partial）识别文本：聆听中持续回填输入框，用户能直观看到识别进度。
  void _handlePartialText(String? prev, String next) {
    final bool listening =
        ref.read(voiceProvider).status == VoiceStatus.listening;
    if (listening && next.isNotEmpty && mounted) {
      _controller.text = next;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    }
  }

  /// 监听状态机：聆听结束但输入框为空 → 标记「未听清」，提示用户重试。
  void _handleStatus(VoiceStatus? prev, VoiceStatus next) {
    AppLog.i('asr', '状态迁移: ${prev?.name ?? '-'} -> ${next.name}');
    if (!mounted) return;
    if (next == VoiceStatus.listening) {
      if (_notHeard) setState(() => _notHeard = false);
      return;
    }
    if (prev == VoiceStatus.listening &&
        (next == VoiceStatus.idle || next == VoiceStatus.processing)) {
      if (_controller.text.trim().isEmpty) {
        AppLog.w('asr', '聆听结束但无文本 → 提示未听清');
        setState(() => _notHeard = true);
      }
    }
  }

  /// 监听错误：权限拒绝 / 识别出错时弹出友好提示（可跳转设置）。
  void _handleError(VoiceState? prev, VoiceState next) {
    if (next.error == null || next.error == prev?.error) return;
    AppLog.e('asr', '语音出错: ${next.error}');
    showAppSnackBar(
      context,
      next.error!,
      action: SnackBarAction(
        label: '去设置',
        onPressed: () => PermissionHelper.instance.openSettings(),
      ),
    );
    ref.read(voiceProvider.notifier).clearError();
  }

  void _send() {
    final String text = _controller.text.trim();
    if (text.isEmpty) {
      AppLog.d('ui.tap', '发送取消（输入框为空）');
      return;
    }
    AppLog.i('ui.tap', '发送文本: $text');
    if (_notHeard) setState(() => _notHeard = false);
    ref.read(voiceProvider.notifier).submitText(text);
  }

  // ==================== 麦克风 ====================

  /// 开始聆听：先过权限，再交给 notifier。
  Future<void> _begin() async {
    if (_handlingMic) {
      AppLog.d('ui.tap', '忽略重复开始录音');
      return;
    }
    _handlingMic = true;
    if (mounted) setState(() => _requestingPermission = true);
    try {
      AppLog.i('asr', '准备开始录音：先确保麦克风权限');
      final bool granted = await PermissionHelper.instance.ensure(
        context,
        AppPermission.microphone,
        rationale: '按下麦克风后需要通过它听到你的语音指令',
      );
      if (!mounted || !granted) {
        AppLog.w('permission', '麦克风权限未授予 → 不进入聆听');
        return;
      }
      AppLog.i('asr', '开始录音');
      ref.read(voiceProvider.notifier).startListening();
    } catch (e, st) {
      AppLog.e('asr', '开始录音异常', e, st);
      if (mounted) {
        showAppSnackBar(context, '录音启动失败，请重试');
      }
    } finally {
      _handlingMic = false;
      if (mounted && _requestingPermission) {
        setState(() => _requestingPermission = false);
      }
    }
  }

  /// 结束聆听。
  void _end() {
    if (_handlingMic) {
      AppLog.d('ui.tap', '忽略重复停止录音');
      return;
    }
    _handlingMic = true;
    AppLog.i('asr', '停止录音');
    ref.read(voiceProvider.notifier).stopListening().whenComplete(() {
      _handlingMic = false;
    });
  }

  /// 单击切换：未聆听→开始；聆听中→停止（避免「按下开始、松手不结束」卡在聆听）。
  void _toggle() {
    final VoiceStatus s = ref.read(voiceProvider).status;
    if (s == VoiceStatus.listening) {
      _end();
    } else if (s == VoiceStatus.speaking) {
      AppLog.d('ui.tap', '播报中点击麦克风被忽略');
    } else {
      _begin();
    }
  }

  MicPhase _currentPhase() {
    final VoiceStatus s = ref.watch(voiceProvider).status;
    if (_requestingPermission) return MicPhase.requestingPermission;
    switch (s) {
      case VoiceStatus.listening:
        return MicPhase.listening;
      case VoiceStatus.processing:
        return MicPhase.processing;
      case VoiceStatus.speaking:
        return MicPhase.speaking;
      case VoiceStatus.idle:
        return MicPhase.idle;
    }
  }

  Widget _buildMic(ThemeData theme) {
    final MicPhase phase = _currentPhase();
    final bool blocked =
        phase == MicPhase.requestingPermission || phase == MicPhase.speaking;
    // 触控目标随屏幕形态放大（手机 48 / 平板 56 / 桌面 64），且不低于 Material 基线 48。
    final double base = math.max<double>(48, touchTargetSize(context));

    // ScaleTap 触感反馈：按下缩放 + 松手弹性回弹（权限请求中/播报中禁用）。
    return ScaleTap(
      enabled: !blocked,
      child: GestureDetector(
        // 关键：opaque 让整个按钮方块（含图标四周留白）都能命中手势。
        behavior: HitTestBehavior.opaque,
        onLongPressStart: blocked ? null : (_) => _begin(),
        onLongPressEnd: blocked ? null : (_) => _end(),
        onTap: blocked ? null : _toggle,
        child: _MicButton(
          phase: phase,
          pulse: _waveController,
          size: base,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 一次性监听（错误提示 + 最终文本回填 + 实时文本 + 状态机）。
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      _handleFinalText,
    );
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.partialText),
      _handlePartialText,
    );
    ref.listen<VoiceStatus>(
      voiceProvider.select((VoiceState s) => s.status),
      _handleStatus,
    );
    ref.listen<VoiceState>(voiceProvider, _handleError);

    final VoiceState state = ref.watch(voiceProvider);
    final ThemeData theme = Theme.of(context);
    final MicPhase phase = _currentPhase();
    final bool listening = phase == MicPhase.listening;

    final String hint = switch (phase) {
      MicPhase.listening =>
        state.partialText.isNotEmpty ? state.partialText : '正在聆听…',
      MicPhase.requestingPermission => '正在获取麦克风权限…',
      MicPhase.processing => '正在理解…',
      MicPhase.speaking => '正在播报…',
      MicPhase.idle => _notHeard ? '未听清，请重试' : '长按右侧麦克风说话，或直接输入',
    };

    return Material(
      color: theme.colorScheme.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (widget.showTextField)
                Row(
                  children: <Widget>[
                    // 圆角输入框（可编辑；实时/最终结果都会回填到这里）。
                    Expanded(
                      child: Semantics(
                        label: '语音输入文本',
                        child: TextField(
                          controller: _controller,
                          enabled: phase != MicPhase.speaking,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: InputDecoration(
                            hintText: hint,
                            hintStyle: theme.textTheme.bodySmall?.copyWith(
                              color: _notHeard && !listening
                                  ? theme.colorScheme.error
                                  : null,
                            ),
                            isDense: true,
                            filled: true,
                            fillColor: theme.colorScheme.surfaceContainerHighest,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(20),
                              borderSide: BorderSide.none,
                            ),
                            suffixIcon: _hasText
                                ? IconButton(
                                    icon: const Icon(Icons.send),
                                    tooltip: '发送',
                                    onPressed: _send,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildMic(theme),
                  ],
                )
              else
                // 极简模式：水平居中大麦克风 + 五态提示文案。
                Row(
                  mainAxisAlignment: widget.centerMic
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: <Widget>[
                    _buildMic(theme),
                    if (!listening) ...<Widget>[
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          hint == '长按右侧麦克风说话，或直接输入'
                              ? '按住说话'
                              : hint,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: _notHeard && phase == MicPhase.idle
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              // 识别中的波浪动画。
              if (listening) ...<Widget>[
                const SizedBox(height: 4),
                AnimatedBuilder(
                  animation: _waveController,
                  builder: (BuildContext context, Widget? child) {
                    return CustomPaint(
                      size: const Size(double.infinity, 16),
                      painter: _WavePainter(
                        t: _waveController.value,
                        color: theme.colorScheme.primary,
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 圆形麦克风按钮：五态视觉反馈（见 [MicPhase]）。
class _MicButton extends StatelessWidget {
  final MicPhase phase;
  final Animation<double> pulse;
  final double size;

  const _MicButton({
    required this.phase,
    required this.pulse,
    required this.size,
  });

  IconData get _icon {
    switch (phase) {
      case MicPhase.idle:
        return Icons.mic;
      case MicPhase.requestingPermission:
        return Icons.hourglass_top;
      case MicPhase.listening:
        return Icons.mic;
      case MicPhase.processing:
        return Icons.sync;
      case MicPhase.speaking:
        return Icons.volume_up;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool dimmed =
        phase == MicPhase.speaking || phase == MicPhase.requestingPermission;
    final Color color = switch (phase) {
      MicPhase.speaking => Colors.green,
      MicPhase.requestingPermission => theme.colorScheme.outline,
      _ => theme.colorScheme.primary,
    };
    final double core = size - 8;

    return Semantics(
      button: true,
      label: switch (phase) {
        MicPhase.listening => '停止说话',
        MicPhase.requestingPermission => '正在获取权限',
        MicPhase.speaking => '正在播报',
        _ => '按住说话',
      },
      child: AnimatedBuilder(
        animation: pulse,
        builder: (BuildContext context, Widget? child) {
          return SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                // 聆听时扩散圆环。
                if (phase == MicPhase.listening)
                  Container(
                    width: core + 12 * pulse.value,
                    height: core + 12 * pulse.value,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: color.withValues(alpha: (1 - pulse.value) * 0.7),
                        width: 2,
                      ),
                    ),
                  ),
                Container(
                  width: core,
                  height: core,
                  decoration: BoxDecoration(
                    color: dimmed ? color.withValues(alpha: 0.55) : color,
                    shape: BoxShape.circle,
                  ),
                  child: phase == MicPhase.processing
                      ? Padding(
                          padding: EdgeInsets.all(core * 0.28),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: theme.colorScheme.onPrimary,
                          ),
                        )
                      : Icon(
                          _icon,
                          size: core * 0.42,
                          color: theme.colorScheme.onPrimary,
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 波浪动画画笔：双正弦波（相位随时间滚动）。
class _WavePainter extends CustomPainter {
  final double t; // 0~1 相位
  final Color color;

  _WavePainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final double h = size.height;
    final double w = size.width;
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 2; i++) {
      final double amplitude = 3.0 + i * 1.2;
      final double phaseShift = i * math.pi / 2;
      final Path path = Path();
      for (double x = 0; x <= w; x += 2) {
        final double y = h / 2 +
            amplitude *
                math.sin(2 * math.pi * (x / w) * 2 + 2 * math.pi * t + phaseShift);
        if (x == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      paint.color = color.withValues(alpha: 0.55 - i * 0.2);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.color != color;
}
