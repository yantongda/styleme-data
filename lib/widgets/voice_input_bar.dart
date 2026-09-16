import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/responsive.dart';
import '../providers/voice_provider.dart';
import '../services/permission_service.dart';

/// 底部语音输入栏。
///
/// - 圆角输入框：实时识别文本自动填入，**可编辑后发送**；
/// - 右侧麦克风按钮：**长按说话、松开结束**；识别中显示波浪动画；
/// - 发送按钮：将输入框文本提交给上层（`finalText` 经 [voiceProvider]
///   暴露，由 home_screen 消费，如 Toast「已收到」）。
///
/// 所有识别与合成均在本地设备完成；TTS 播报（speaking）时麦克风禁用。
class VoiceInputBar extends ConsumerStatefulWidget {
  /// 极简模式：隐藏文本框，仅保留大麦克风按钮（按住说话）+ 聆听提示。
  /// 用于极简语音首页（屏幕操作最少化）。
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

class _VoiceInputBarState extends ConsumerState<VoiceInputBar>
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  late final AnimationController _waveController;
  bool _hasText = false;
  /// 最近一次聆听结束但未识别到文本（真机「没反应」体感）：提示「未听清」。
  bool _notHeard = false;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _controller.addListener(_onTextChanged);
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

  @override
  void dispose() {
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _waveController.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    final bool has = _controller.text.trim().isNotEmpty;
    if (has != _hasText) setState(() => _hasText = has);
  }

  /// 监听识别文本：实时（partial）与最终（final）结果自动填入输入框；
  /// 上层消费完最终文本（finalText 清空）后清空输入框。
  void _handleFinalText(String? prev, String next) {
    if (next.isNotEmpty) {
      _controller.text = next;
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    } else if (prev != null && prev.isNotEmpty) {
      _controller.clear();
    }
  }

  /// 监听实时（partial）识别文本：聆听中持续回填到输入框，用户可直观看到
  /// 识别进度；松开后由 finalText 覆盖为最终结果（可编辑）。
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
    if (!mounted) return;
    if (next == VoiceStatus.listening) {
      if (_notHeard) setState(() => _notHeard = false);
      return;
    }
    if (prev == VoiceStatus.listening &&
        (next == VoiceStatus.idle || next == VoiceStatus.processing)) {
      if (_controller.text.trim().isEmpty) {
        setState(() => _notHeard = true);
      }
    }
  }

  /// 监听错误：权限拒绝 / 识别出错时弹出友好提示（可跳转设置）。
  void _handleError(VoiceState? prev, VoiceState next) {
    if (next.error == null || next.error == prev?.error) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(next.error!),
        action: SnackBarAction(
          label: '去设置',
          onPressed: () => PermissionService.instance.openSettings(),
        ),
      ),
    );
    ref.read(voiceProvider.notifier).clearError();
  }

  void _send() {
    final String text = _controller.text.trim();
    if (text.isEmpty) return;
    if (_notHeard) setState(() => _notHeard = false);
    ref.read(voiceProvider.notifier).submitText(text);
  }

  /// 麦克风按钮（**单击或长按**说话 / 松开结束）。
  /// - 长按说话：按住开始、松开结束（onLongPressStart/End）；
  /// - 单击切换：未聆听时开始、聆听中单击停止（onTap 切换识别状态）；
  /// - 首次按下先确保麦克风权限，被拒则弹窗引导去设置，绝不进入聆听。
  /// 触控目标随屏幕形态放大（手机 48dp / 平板 56dp / 桌面 64dp），满足可点性。
  Widget _buildMic(ThemeData theme, bool listening, bool speaking) {
    final VoiceNotifier notifier = ref.read(voiceProvider.notifier);

    Future<void> begin() async {
      // 记录麦克风权限状态（定位「按了没反应」究竟卡在权限还是引擎）。
      debugPrint('[ASR] 权限状态: ${await Permission.microphone.status}');
      // 首次按下先确保麦克风权限（被拒则弹窗引导去设置，不进入聆听）。
      final bool granted = await PermissionService.instance.requestMicrophone();
      debugPrint('[ASR] 权限状态: ${await Permission.microphone.status}');
      if (!granted) {
        if (!mounted) return;
        _showMicDeniedDialog();
        return;
      }
      debugPrint('[ASR] 开始录音');
      notifier.startListening();
    }

    void end() {
      debugPrint('[ASR] 停止录音');
      notifier.stopListening();
    }

    // 单击切换识别状态：未聆听→开始；聆听中→停止（保证单击也能结束录音，
    // 不会出现「按下开始、松手不结束」卡在聆听的体感）。
    void toggle() {
      if (ref.read(voiceProvider).status == VoiceStatus.listening) {
        end();
      } else {
        begin();
      }
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: speaking ? null : (_) => begin(),
      onLongPressEnd: speaking ? null : (_) => end(),
      onTap: speaking ? null : toggle,
      child: _MicButton(
        listening: listening,
        speaking: speaking,
        pulse: _waveController,
      ),
    );
  }

  /// 麦克风权限被拒时弹窗提示（可一键跳转系统设置）。
  void _showMicDeniedDialog() {
    showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('需要麦克风权限'),
        content: const Text('语音功能需要麦克风权限才能聆听。'
            '请在系统设置中开启「StyleMe」的麦克风权限后重试。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              PermissionService.instance.openSettings();
            },
            child: const Text('去设置'),
          ),
        ],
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
    final bool listening = state.status == VoiceStatus.listening;
    final bool speaking = state.status == VoiceStatus.speaking;
    final bool processing = state.status == VoiceStatus.processing;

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
              if (widget.showTextField) ...<Widget>[
                Row(
                  children: <Widget>[
                    // 圆角输入框（可编辑）。
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        enabled: !speaking,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: listening
                              ? (state.partialText.isNotEmpty
                                  ? state.partialText
                                  : '正在聆听…')
                              : processing
                                  ? '正在理解…'
                                  : speaking
                                      ? '正在播报…'
                                      : (_notHeard
                                          ? '未听清，请重试'
                                          : '长按右侧麦克风说话，或直接输入'),
                          hintStyle: theme.textTheme.bodySmall?.copyWith(
                            color: _notHeard && !listening && !speaking
                                ? theme.colorScheme.error
                                : null,
                          ),
                          isDense: true,
                          filled: true,
                          fillColor: theme.colorScheme.surfaceContainerHighest,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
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
                    const SizedBox(width: 8),
                    // 麦克风按钮（长按说话 / 松开结束）。
                    _buildMic(theme, listening, speaking),
                  ],
                ),
              ] else
                // 极简模式：水平居中大麦克风 + 聆听/提示文案。
                Row(
                  mainAxisAlignment: widget.centerMic
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: <Widget>[
                    _buildMic(theme, listening, speaking),
                    if (!listening) ...<Widget>[
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          speaking
                              ? '正在播报…'
                              : processing
                                  ? '正在理解…'
                                  : '按住说话',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              // 识别中的波浪动画。
              if (listening) ...<Widget>[
                const SizedBox(height: 6),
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

/// 圆形麦克风按钮：聆听中脉冲 + 高亮；播报中禁用置灰。
class _MicButton extends StatelessWidget {
  final bool listening;
  final bool speaking;
  final Animation<double> pulse;

  const _MicButton({
    required this.listening,
    required this.speaking,
    required this.pulse,
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 播报中按钮变绿（明确的「正在说话」状态反馈）；聆听/空闲用主色高亮。
    final Color color =
        speaking ? Colors.green : theme.colorScheme.primary;
    // 触控目标随屏幕形态放大：手机 48dp，平板 56dp，桌面 64dp。
    final double base = touchTargetSize(context);
    final double core = base - 8;

    return AnimatedBuilder(
      animation: pulse,
      builder: (BuildContext context, Widget? child) {
        return SizedBox(
          width: base,
          height: base,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              // 聆听时扩散圆环。
              if (listening)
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
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: speaking
                      ? null
                      : <BoxShadow>[
                          BoxShadow(
                            color: color.withValues(alpha: 0.3),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                ),
                child: Icon(
                  speaking ? Icons.volume_up : Icons.mic,
                  size: core * 0.42,
                  color: theme.colorScheme.onPrimary,
                ),
              ),
            ],
          ),
        );
      },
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
