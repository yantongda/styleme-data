/// 全端共享的「轮廓锚点陈列 + 端侧对话」响应式页面骨架。
///
/// 仅依赖 Flutter 自身，不含 dart:io 或任何原生插件，
/// 因此手机 / 桌面 / 网页 / 未来镜端共用同一棵 Widget 树。
/// 中心区域通过 [center] 注入：手机画轮廓，镜端可换实时摄像头画面。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/unified/controller.dart';
import '../../core/unified/slot.dart';
import '../../core/unified/voice_input.dart';
import '../../core/unified/voice_output.dart';

/// 中心区域绘制器：立裁人台风格的柔光无脸人形，仅作视觉锚点，不遮挡。
///
/// 与授权平铺图共享 #F7F7F5 拍摄底与柔和底部投影；
/// 渐变体块 + 中轴/肩/腰裁剪线让形体有质感但不抢授权单品。
class _SilhouettePainter extends CustomPainter {
  const _SilhouettePainter({required this.fill, required this.stroke});

  final Color fill;
  final Color stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    // 柔和渐变体块（左上受光、右下微暗），与窗光拍摄层一致
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          fill,
          Color.lerp(fill, stroke, 0.35) ?? fill,
          Color.lerp(fill, stroke, 0.75) ?? stroke,
        ],
      ).createShader(Rect.fromLTWH(0, 0, w, h));
    final line = Paint()
      ..color = stroke.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final seam = Paint()
      ..color = stroke.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9;

    // 底部柔和椭圆投影（与授权图「极淡底部投影」呼应）
    final shadowPaint = Paint()
      ..color = stroke.withValues(alpha: 0.14)
      ..style = PaintingStyle.fill;
    canvas.drawOval(
      Rect.fromLTWH(cx - w * 0.34, h * 0.955, w * 0.68, h * 0.024),
      shadowPaint,
    );

    // 头：略收窄的柔和椭圆，无五官
    final head = Rect.fromLTWH(cx - w * 0.135, h * 0.035, w * 0.27, h * 0.098);
    canvas.drawOval(head, bodyPaint);
    canvas.drawOval(head, line);

    // 颈：自然收窄并过渡到肩
    final neck = Path()
      ..moveTo(cx - w * 0.055, h * 0.122)
      ..quadraticBezierTo(cx - w * 0.052, h * 0.155, cx - w * 0.085, h * 0.178)
      ..lineTo(cx + w * 0.085, h * 0.178)
      ..quadraticBezierTo(cx + w * 0.052, h * 0.155, cx + w * 0.055, h * 0.122)
      ..close();
    canvas.drawPath(neck, bodyPaint);

    // 躯干：自然肩线 → 收腰 → 缓和臀线（立裁人台比例）
    final torso = Path()
      ..moveTo(cx - w * 0.255, h * 0.215)
      ..quadraticBezierTo(cx - w * 0.22, h * 0.18, cx - w * 0.11, h * 0.178)
      ..lineTo(cx + w * 0.11, h * 0.178)
      ..quadraticBezierTo(cx + w * 0.22, h * 0.18, cx + w * 0.255, h * 0.215)
      ..quadraticBezierTo(cx + w * 0.225, h * 0.31, cx + w * 0.175, h * 0.395)
      ..quadraticBezierTo(cx + w * 0.155, h * 0.43, cx + w * 0.205, h * 0.545)
      ..lineTo(cx - w * 0.205, h * 0.545)
      ..quadraticBezierTo(cx - w * 0.155, h * 0.43, cx - w * 0.175, h * 0.395)
      ..quadraticBezierTo(cx - w * 0.225, h * 0.31, cx - w * 0.255, h * 0.215)
      ..close();
    canvas.drawPath(torso, bodyPaint);
    canvas.drawPath(torso, line);

    // 双臂：自然下垂、手腕略收
    for (final dir in [-1.0, 1.0]) {
      final arm = Path()
        ..moveTo(cx + dir * w * 0.25, h * 0.212)
        ..quadraticBezierTo(cx + dir * w * 0.325, h * 0.22, cx + dir * w * 0.335, h * 0.29)
        ..quadraticBezierTo(cx + dir * w * 0.32, h * 0.42, cx + dir * w * 0.295, h * 0.52)
        ..quadraticBezierTo(cx + dir * w * 0.27, h * 0.545, cx + dir * w * 0.25, h * 0.515)
        ..quadraticBezierTo(cx + dir * w * 0.255, h * 0.38, cx + dir * w * 0.25, h * 0.212)
        ..close();
      canvas.drawPath(arm, bodyPaint);
      canvas.drawPath(arm, line);
    }

    // 双腿：修长、自然微分开
    for (final dir in [-1.0, 1.0]) {
      final leg = Path()
        ..moveTo(cx + dir * w * 0.022, h * 0.545)
        ..lineTo(cx + dir * w * 0.185, h * 0.545)
        ..quadraticBezierTo(cx + dir * w * 0.17, h * 0.73, cx + dir * w * 0.145, h * 0.925)
        ..lineTo(cx + dir * w * 0.055, h * 0.925)
        ..quadraticBezierTo(cx + dir * w * 0.045, h * 0.73, cx + dir * w * 0.022, h * 0.545)
        ..close();
      canvas.drawPath(leg, bodyPaint);
      canvas.drawPath(leg, line);
    }

    // 脚：低调圆头
    for (final dir in [-1.0, 1.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            dir < 0 ? cx - w * 0.16 : cx + w * 0.045,
            h * 0.918,
            w * 0.115,
            h * 0.036,
          ),
          const Radius.circular(9),
        ),
        bodyPaint,
      );
    }

    // 立裁人台细节：领口弧、肩线、腰线、中轴缝（极淡，只增加质感）
    canvas.drawArc(
      Rect.fromLTWH(cx - w * 0.085, h * 0.155, w * 0.17, h * 0.055),
      0,
      math.pi,
      false,
      seam,
    );
    for (final dir in [-1.0, 1.0]) {
      canvas.drawLine(
        Offset(cx + dir * w * 0.055, h * 0.18),
        Offset(cx + dir * w * 0.245, h * 0.215),
        seam,
      );
    }
    canvas.drawLine(
      Offset(cx - w * 0.175, h * 0.395),
      Offset(cx + w * 0.175, h * 0.395),
      seam,
    );
    canvas.drawLine(
      Offset(cx, h * 0.19),
      Offset(cx, h * 0.54),
      seam..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _SilhouettePainter oldDelegate) =>
      oldDelegate.fill != fill || oldDelegate.stroke != stroke;
}

/// 单格授权图卡片：右上角整数 = 衣橱里有几件。
class SlotCard extends StatelessWidget {
  const SlotCard({
    super.key,
    required this.option,
    required this.slot,
    required this.highlighted,
    required this.width,
    this.onTap,
  });

  final OutfitOption option;
  final OutfitSlot slot;
  final bool highlighted;
  final double width;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final picHeight = width * 0.76;
    return Semantics(
      button: true,
      label: '${slot.label} ${option.label}，衣橱里有 ${option.countInWardrobe} 件，点一下只换这一件',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: width,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: highlighted ? const Color(0xFFC96A45) : const Color(0xFFE8E6E1),
              width: highlighted ? 2 : 1,
            ),
            boxShadow: highlighted
                ? const [BoxShadow(color: Color(0x22C96A45), blurRadius: 10, offset: Offset(0, 3))]
                : null,
          ),
          padding: const EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                children: [
                  Container(
                    height: picHeight,
                    width: double.infinity,
                    decoration: const BoxDecoration(
                      color: Color(0xFFF7F7F5),
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: option.assetPath != null
                        ? Image.asset(
                            option.assetPath!,
                            width: picHeight,
                            height: picHeight,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                _OptionArt(option: option, size: picHeight * 0.8),
                          )
                        : _OptionArt(option: option, size: picHeight * 0.8),
                  ),
                  Positioned(
                    right: 4,
                    top: 4,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 22, minHeight: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: const Color(0xFFC96A45),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${option.countInWardrobe}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 1),
                child: Text(
                  option.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 授权单品示意画（无外部图片依赖，真实版替换为授权平铺图）。
class _OptionArt extends StatelessWidget {
  const _OptionArt({required this.option, required this.size});

  final OutfitOption option;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Color(option.colorValue);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _OptionArtPainter(option: option, color: color)),
    );
  }
}

/// 授权图优先，未生成时回退色块示意图。
class _OptionThumb extends StatelessWidget {
  const _OptionThumb({required this.option, required this.size});

  final OutfitOption option;
  final double size;

  @override
  Widget build(BuildContext context) {
    final path = option.assetPath;
    if (path != null && path.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          path,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _OptionArt(option: option, size: size * 0.8),
        ),
      );
    }
    return _OptionArt(option: option, size: size * 0.8);
  }
}

class _OptionArtPainter extends CustomPainter {
  const _OptionArtPainter({required this.option, required this.color});

  final OutfitOption option;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = color.withValues(alpha: 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;
    switch (option.art) {
      case 'hat':
        canvas.drawArc(
          Rect.fromLTWH(cx - w * 0.3, cy - h * 0.3, w * 0.6, h * 0.5),
          pi,
          pi,
          true,
          fill,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(cx - w * 0.42, cy + h * 0.08, w * 0.84, h * 0.12),
            const Radius.circular(6),
          ),
          fill,
        );
        break;
      case 'jewel':
      case 'pearl':
      case 'scarf':
        canvas.drawCircle(Offset(cx, cy + h * 0.1), w * 0.11, fill);
        canvas.drawArc(
          Rect.fromLTWH(cx - w * 0.3, cy - h * 0.25, w * 0.6, h * 0.5),
          0.2,
          pi * 0.8,
          false,
          line..strokeWidth = 4,
        );
        break;
      case 'pants':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(cx - w * 0.24, cy - h * 0.36, w * 0.48, h * 0.16),
            const Radius.circular(3),
          ),
          fill,
        );
        canvas.drawRect(Rect.fromLTWH(cx - w * 0.24, cy - h * 0.2, w * 0.2, h * 0.56), fill);
        canvas.drawRect(Rect.fromLTWH(cx + w * 0.04, cy - h * 0.2, w * 0.2, h * 0.56), fill);
        break;
      case 'shoes':
        for (final dir in [-1.0, 1.0]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                cx + dir * w * 0.2 - w * 0.14,
                cy - h * 0.06,
                w * 0.28,
                h * 0.2,
              ),
              const Radius.circular(8),
            ),
            fill,
          );
        }
        break;
      default: // knit
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(cx - w * 0.26, cy - h * 0.34, w * 0.52, h * 0.68),
            const Radius.circular(6),
          ),
          fill,
        );
        canvas.drawPath(
          Path()
            ..moveTo(cx - w * 0.26, cy - h * 0.3)
            ..lineTo(cx - w * 0.42, cy - h * 0.12)
            ..lineTo(cx - w * 0.34, cy + h * 0.16)
            ..lineTo(cx - w * 0.24, cy + h * 0.08)
            ..close(),
          fill,
        );
        canvas.drawPath(
          Path()
            ..moveTo(cx + w * 0.26, cy - h * 0.3)
            ..lineTo(cx + w * 0.42, cy - h * 0.12)
            ..lineTo(cx + w * 0.34, cy + h * 0.16)
            ..lineTo(cx + w * 0.24, cy + h * 0.08)
            ..close(),
          fill,
        );
        canvas.drawRect(
          Rect.fromLTWH(cx - w * 0.26, cy - h * 0.34, w * 0.52, h * 0.68),
          line,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _OptionArtPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.option != option;
}

/// 全端共享页面骨架：轮廓/真人 + 周边授权图与小数字 + 端侧对话 + 两个大按钮。
class ContourStage extends StatefulWidget {
  const ContourStage({
    super.key,
    required this.controller,
    this.center,
    this.compact = true,
    this.onConfirm,
    this.onCapture,
    this.onMore,
    this.voiceInput,
    this.voiceOutput,
  });

  final UnifiedOutfitController controller;
  final Widget? center;

  /// true = 手机竖屏；false = 桌面 / 网页宽屏。
  final bool compact;
  final VoidCallback? onConfirm;
  final VoidCallback? onCapture;
  final VoidCallback? onMore;
  final VoiceInputPort? voiceInput;
  final VoiceOutputPort? voiceOutput;

  @override
  State<ContourStage> createState() => _ContourStageState();
}

class _ContourStageState extends State<ContourStage> {
  final TextEditingController _input = TextEditingController();
  OutfitSlot? _candidatesFor;
  bool _listening = false;
  String _partial = '';
  bool _voiceHandled = false;
  bool _speakEnabled = true;

  @override
  void dispose() {
    _input.dispose();
    widget.voiceInput?.cancel();
    widget.voiceOutput?.stop();
    super.dispose();
  }

  Future<void> _send() async {
    await _sendText(_input.text);
  }

  Future<void> _sendText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) return;
    _input.clear();
    _candidatesFor = null;
    final reply = await widget.controller.send(text);
    if (_speakEnabled && reply.text.isNotEmpty) {
      unawaited((widget.voiceOutput ?? unifiedVoiceOutput).speak(reply.text));
    }
    if (mounted) setState(() {});
  }

  void _showDetail() {
    final c = widget.controller;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFFFAF6F0),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('这一身明细', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _speakEnabled = !_speakEnabled),
                      tooltip: _speakEnabled ? '关闭语音播报' : '开启语音播报',
                      icon: Icon(
                        _speakEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                        color: const Color(0xFF6E655C),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text('由你自己定 · 数据只存在本机', style: TextStyle(fontSize: 14, color: Color(0xFF6E655C))),
                const SizedBox(height: 14),
                for (final slot in OutfitSlot.values) ...[
                  _DetailRow(slot: slot, option: c.optionOf(slot)),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  height: 50,
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: const Color(0xFFF1E9DE),
                      foregroundColor: const Color(0xFF2B2622),
                      side: const BorderSide(color: Color(0xFFE2D5C5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    ),
                    child: const Text('返回', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleVoice() async {
    final port = widget.voiceInput ?? unifiedVoiceInput;
    if (_listening) {
      final text = await port.stop();
      if (mounted) setState(() => _listening = false);
      if (_voiceHandled) return;
      _voiceHandled = true;
      await _sendText(text);
      return;
    }
    _partial = '';
    _voiceHandled = false;
    final ok = await port.start((text, isFinal) {
      if (!mounted) return;
      setState(() {
        _partial = text;
        if (isFinal) _listening = false;
      });
      if (isFinal) {
        _voiceHandled = true;
        _sendText(text);
      }
    });
    if (mounted) setState(() => _listening = ok);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('语音未就绪，可直接打字')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final cardWidth = widget.compact ? 96.0 : 124.0;
    final turns = c.turns.length > 2
        ? c.turns.sublist(c.turns.length - 2)
        : c.turns;

    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        return _buildBody(context, c, scheme, cardWidth, turns);
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    UnifiedOutfitController c,
    ColorScheme scheme,
    double cardWidth,
    List<ChatTurn> turns,
  ) {
    final stage = LayoutBuilder(
      builder: (context, constraints) {
        final stageHeight = constraints.maxHeight;
        // 宽屏时把陈列区限制在 560px 内居中，避免卡片离人形过远。
        final stageWidth = widget.compact
            ? constraints.maxWidth - 32
            : math.min(constraints.maxWidth - 32, 560.0);
        // 7 部位同侧最多 4 张：按可用高度自适应卡片宽度，避免小屏重叠或压到对话条。
        const maxPerSide = 4;
        final adaptiveWidth = ((stageHeight / maxPerSide - 46) / 0.76)
            .clamp(66.0, widget.compact ? 96.0 : 124.0);
        return Center(
          child: Container(
            width: stageWidth,
            decoration: BoxDecoration(
              color: widget.center == null ? const Color(0xFFF7F7F5) : Colors.black,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFFE8E6E1)),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: widget.center ??
                      Center(
                        child: SizedBox(
                          width: (stageWidth * 0.42).clamp(130.0, 220.0),
                          height: stageHeight * 0.9,
                          child: const CustomPaint(
                            painter: _SilhouettePainter(
                              fill: Color(0xFFF1F0EC),
                              stroke: Color(0xFFDDDAD2),
                            ),
                          ),
                        ),
                      ),
                ),
                for (final slot in OutfitSlot.values) ...[
                  _buildCard(slot, stageWidth, stageHeight, adaptiveWidth),
                  if (_candidatesFor == slot)
                    _buildCandidates(slot, stageWidth, stageHeight, adaptiveWidth),
                ],
              ],
            ),
          ),
        );
      },
    );
    final big = MediaQuery.textScalerOf(context).scale(14) > 1.6;
    return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text(
                '今天穿这套',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
              ),
            ),
            Expanded(child: stage),
            if (turns.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: turns.map((t) {
                    final mine = t.role == 'me';
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: mine ? const Color(0xFF2B2622) : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: mine ? null : Border.all(color: const Color(0xFFEDE4D8)),
                        ),
                        child: Text(
                          t.text,
                          style: TextStyle(
                            fontSize: 16,
                            color: mine ? Colors.white : const Color(0xFF2B2622),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, big ? 2 : 8, 16, 2),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(
                        hintText: _listening
                            ? (_partial.isEmpty ? '正在听…点一下结束' : _partial)
                            : '想怎么改？说一句就行…',
                        hintStyle: const TextStyle(fontSize: 16),
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        suffixIcon: IconButton(
                          onPressed: _toggleVoice,
                          tooltip: _listening ? '停止聆听并发送' : '点一下说话',
                          icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_none_rounded),
                          color: _listening ? const Color(0xFFC96A45) : const Color(0xFF6E655C),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: Color(0xFFE5D8C6)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: Color(0xFFE5D8C6)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, big ? 2 : 6, 16, 2),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 54,
                      child: OutlinedButton(
                        onPressed: widget.controller.swapSet,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF2B2622),
                          backgroundColor: const Color(0xFFF1E9DE),
                          side: const BorderSide(color: Color(0xFFE2D5C5)),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: const Text('换一套', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 54,
                      child: FilledButton(
                        onPressed: () {
                          widget.controller.confirm();
                          widget.onConfirm?.call();
                          _showDetail();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFC96A45),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        child: const Text('就穿这套', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.only(bottom: big ? 0 : 8, left: 16, right: 16),
              child: Row(
                children: [
                  if (!big)
                    Expanded(
                      child: Text(
                        '已按你的衣橱搭配 · ${c.ownedCategoryCount}/${OutfitSlot.values.length} 类有货',
                        style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
                      ),
                    ),
                  if (widget.onCapture != null)
                    TextButton.icon(
                      onPressed: widget.onCapture,
                      icon: const Icon(Icons.add_a_photo_outlined, size: 16),
                      label: const Text('拍一张加入', style: TextStyle(fontSize: 16)),
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFC96A45),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                      ),
                    ),
                  if (widget.onMore != null)
                    TextButton(
                      onPressed: widget.onMore,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 36),
                      ),
                      child: const Text('更多', style: TextStyle(fontSize: 16)),
                    ),
                ],
              ),
            ),
          ],
        );
  }

  Widget _buildCard(OutfitSlot slot, double w, double h, double cardWidth) {
    final anchor = SlotAnchor.anchors[slot]!;
    final top = _cardTop(slot, h, cardWidth);
    final left = anchor.side == 'left'
        ? anchor.dx * w
        : anchor.dx * w - cardWidth;
    return Positioned(
      left: left.clamp(0.0, (w - cardWidth).clamp(0.0, w)),
      top: top,
      child: SlotCard(
        slot: slot,
        option: widget.controller.optionOf(slot),
        highlighted: widget.controller.changed.contains(slot),
        width: cardWidth,
        onTap: () => setState(() {
          _candidatesFor = _candidatesFor == slot ? null : slot;
        }),
      ),
    );
  }

  double _cardTop(OutfitSlot slot, double h, double cardWidth) {
    final anchor = SlotAnchor.anchors[slot]!;
    final cardHeight = cardWidth * 0.76 + 46;
    final sameSide = OutfitSlot.values
        .where((s) => SlotAnchor.anchors[s]!.side == anchor.side)
        .toList();
    final idx = sameSide.indexOf(slot).clamp(0, sameSide.length - 1);
    final span = math.max(0.0, h - cardHeight - 4);
    return sameSide.length <= 1 ? 0.0 : span * idx / (sameSide.length - 1);
  }

  Widget _buildCandidates(OutfitSlot slot, double w, double h, double cardWidth) {
    final anchor = SlotAnchor.anchors[slot]!;
    final panelWidth = cardWidth + 24;
    final left = anchor.side == 'left'
        ? (anchor.dx * w + cardWidth + 4).clamp(0.0, (w - panelWidth).clamp(0.0, w))
        : (anchor.dx * w - cardWidth - panelWidth - 4).clamp(0.0, (w - panelWidth).clamp(0.0, w));
    final options = widget.controller.catalog[slot]!.options;
    return Positioned(
      left: left,
      top: _cardTop(slot, h, cardWidth),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFE5D8C6)),
          boxShadow: const [
            BoxShadow(color: Color(0x22000000), blurRadius: 14, offset: Offset(0, 6)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < options.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: GestureDetector(
                  onTap: () {
                    widget.controller.selectOption(slot, i);
                    setState(() => _candidatesFor = null);
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _OptionThumb(option: options[i], size: 34),
                      Text('${options[i].countInWardrobe} 件',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF6E655C))),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const double pi = 3.1415926535897932;

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.slot, required this.option});

  final OutfitSlot slot;
  final OutfitOption option;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFEDE4D8)),
      ),
      child: Row(
        children: [
          _OptionThumb(option: option, size: 52),
          if (option.detailAssetPath != null) ...[
            const SizedBox(width: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                option.detailAssetPath!,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(width: 8),
          ] else
            const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(option.label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text('${slot.label} · 衣柜 · 洗护与位置见明细',
                    style: const TextStyle(fontSize: 14, color: Color(0xFF6E655C))),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFF1E9DE),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text('${option.countInWardrobe} 件',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFFC96A45))),
          ),
        ],
      ),
    );
  }
}
