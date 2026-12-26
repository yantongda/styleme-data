/// Web 端暂无实时镜面摄像头，返回空组件由 ContourStage 回退轮廓。
library;

import 'package:flutter/widgets.dart';

Widget buildMirrorCenterStage() => const SizedBox.shrink();
