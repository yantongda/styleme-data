/// 手机 / 桌面 / 镜端中心画面：订阅共享目录桥的实时相机帧（零网络）。
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/external_camera_service.dart';

class _MirrorLiveCenter extends StatefulWidget {
  const _MirrorLiveCenter();

  @override
  State<_MirrorLiveCenter> createState() => _MirrorLiveCenterState();
}

class _MirrorLiveCenterState extends State<_MirrorLiveCenter> {
  Uint8List? _frame;
  StreamSubscription<Uint8List>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = ExternalCameraService.instance.previewFrames.listen(
      (frame) {
        if (!mounted) return;
        setState(() => _frame = frame);
      },
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    if (frame == null) return const SizedBox.shrink();
    return Image.memory(
      frame,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );
  }
}

Widget buildMirrorCenterStage() => const _MirrorLiveCenter();
