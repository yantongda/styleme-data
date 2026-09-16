import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/database_helper.dart';
import '../models/user_profile.dart';

/// 用户档案状态管理。
///
/// 使用 Riverpod 的 [AsyncNotifier]：build 时从本地加密数据库加载档案，
/// 天然覆盖 loading / error / data 三态；[save] 持久化到数据库并刷新状态。
final AsyncNotifierProvider<UserNotifier, UserProfile> userProvider =
    AsyncNotifierProvider<UserNotifier, UserProfile>(UserNotifier.new);

class UserNotifier extends AsyncNotifier<UserProfile> {
  @override
  Future<UserProfile> build() async => DatabaseHelper.instance.getUserProfile();

  /// 保存完整档案到本地数据库，并刷新状态。
  /// 保存期间保持当前界面（不进入 loading 全屏），避免表单闪退。
  Future<void> save(UserProfile profile) async {
    await DatabaseHelper.instance.saveUserProfile(profile);
    state = AsyncData<UserProfile>(profile.copyWith(updatedAt: DateTime.now()));
  }

  /// 从数据库重新加载档案。
  Future<void> reload() async {
    state = const AsyncLoading<UserProfile>();
    state = AsyncData<UserProfile>(await DatabaseHelper.instance.getUserProfile());
  }
}
