// IO 端：复用旧 ZoneHighlightOverlay 渲染收纳照片与分区高亮。
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/unified/platform.dart';
import '../zone_highlight_overlay.dart';

Widget buildStoragePhotoView(
  String photoPath,
  List<ZoneRect> zones,
  Set<String> highlightedIds,
) {
  if (!File(photoPath).existsSync()) return const SizedBox.shrink();
  return ZoneHighlightOverlay(
    imagePath: photoPath,
    zones: [
      for (final z in zones)
        HighlightZone(id: z.id, name: z.name, x1: z.x1, y1: z.y1, x2: z.x2, y2: z.y2),
    ],
    highlightedIds: highlightedIds,
    showAll: zones.length > 1,
    height: 240,
  );
}
