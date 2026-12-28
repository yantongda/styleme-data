/// 收纳照片 + 分区闪烁高亮（IO 复用 ZoneHighlightOverlay，Web 安全降级）。
library;

import 'package:flutter/material.dart';

import '../../core/unified/platform.dart';
import 'storage_photo_view_io.dart'
    if (dart.library.html) 'storage_photo_view_web.dart' as impl;

class StoragePhotoView extends StatelessWidget {
  const StoragePhotoView({
    super.key,
    required this.photoPath,
    required this.zones,
    required this.highlightedIds,
  });

  final String photoPath;
  final List<ZoneRect> zones;
  final Set<String> highlightedIds;

  @override
  Widget build(BuildContext context) {
    if (photoPath.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: impl.buildStoragePhotoView(photoPath, zones, highlightedIds),
    );
  }
}
