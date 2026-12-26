/// 镜端中心区域：真人实时镜像（只替换中心画面，其余陈列与对话全端共用）。
///
/// 条件导入隔离 IO 摄像头轮询与 Web；无画面时返回空组件，
/// 由 [ContourStage] 自动回退到静态轮廓，保证首屏永远不空。
library;

import 'package:flutter/widgets.dart';

import 'mirror_center_stage_io.dart' if (dart.library.html) 'mirror_center_stage_web.dart' as impl;

Widget buildMirrorCenterStage() => impl.buildMirrorCenterStage();
