import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database_helper.dart';
import '../models/location_history.dart';

/// 单品位置历史（时间线，最新在前）。
///
/// family：按单品 id 查询；数据变更后通过 invalidate
/// （`ref.invalidate(locationHistoryProvider(item.id))`）刷新。
final locationHistoryProvider = FutureProvider.family<List<LocationHistory>, String>(
  (ref, String itemId) =>
      DatabaseHelper.instance.getLocationHistoryForItem(itemId),
);
