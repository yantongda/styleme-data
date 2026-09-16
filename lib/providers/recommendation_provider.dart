import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/outfit.dart';
import '../models/wardrobe_item.dart';
import '../services/recommendation_engine.dart';

/// 推荐结果状态管理。
///
/// [AsyncNotifier] 天然覆盖 loading / error / data 三态：
/// - `build` 初始返回空列表（未触发推荐时不展示）；
/// - [recommend] 触发推荐：置 loading → 引擎执行（isolate，不阻塞 UI）→
///   成功存结果 / 失败置 error；
/// - [refresh] 换一套：用最近一次请求重新生成。
final AsyncNotifierProvider<RecommendationNotifier, List<Outfit>>
    recommendationProvider =
    AsyncNotifierProvider<RecommendationNotifier, List<Outfit>>(
  RecommendationNotifier.new,
);

class RecommendationNotifier extends AsyncNotifier<List<Outfit>> {
  /// 最近一次请求（供「换一套」复用）。
  RecommendationRequest? _lastRequest;

  /// 最近一次推荐的场合（供个性化反馈打标签）。
  String get lastOccasion => _lastRequest?.occasion ?? '日常';

  @override
  Future<List<Outfit>> build() async => const <Outfit>[];

  /// 触发推荐（接收用户输入 / 天气 / 场合，内部完成规则过滤 + 本地推理）。
  Future<void> recommend(RecommendationRequest request) async {
    _lastRequest = request;
    state = const AsyncLoading<List<Outfit>>();
    state = await AsyncValue.guard<List<Outfit>>(
      () => RecommendationEngine.instance.recommend(request),
    );
  }

  /// 换一套：复用最近一次请求重新生成。
  Future<void> refresh() async {
    final RecommendationRequest? request = _lastRequest;
    if (request == null) return;
    await recommend(request);
  }

  /// 清空推荐结果（如衣橱变更后）。
  void clear() {
    _lastRequest = null;
    state = const AsyncData<List<Outfit>>(<Outfit>[]);
  }

  /// 「换一件」：将 [outfitId] 组合中的 [oldItemId] 替换为 [replacement]，
  /// 仅更新内存中的推荐结果（不落库，推荐为临时产物）。
  void replaceItem(
    String outfitId,
    String oldItemId,
    WardrobeItem replacement,
  ) {
    final List<Outfit> current = state.value ?? const <Outfit>[];
    if (current.isEmpty) return;

    final List<Outfit> updated = current.map((Outfit o) {
      if (o.id != outfitId) return o;
      return Outfit(
        id: o.id,
        reason: o.reason,
        voiceText: o.voiceText,
        items: o.items
            .map((OutfitItem e) => e.itemId == oldItemId
                ? OutfitItem(itemId: replacement.id, item: replacement)
                : e)
            .toList(),
      );
    }).toList();
    state = AsyncData<List<Outfit>>(updated);
  }
}
