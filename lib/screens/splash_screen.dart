import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/database_helper.dart';
import '../core/model_manager.dart';
import '../core/performance_settings.dart';

/// 启动页。
///
/// 在 [initState] 中异步完成本地加密数据库的初始化（密钥从系统安全区读取），
/// 期间展示加载指示。初始化完成后跳转首页。数据库初始化失败时也不阻塞首屏，
/// 进入首页后由各页面自行处理（数据库操作均经过错误边界）。
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // 启动期并行完成两件耗时任务，互不阻塞：
    // 1) 预打开本地加密数据库（密钥从系统安全区读取），确保后续页面即时可用；
    // 2) 模型文件预检（仅检查存在性，不加载），让首屏即知本地模型就绪状态。
    // 两者任一失败都不阻塞首屏进入（进入首页后由各页面自行处理）。
    await Future.wait<void>(<Future<void>>[
      Future<void>(() async {
        try {
          await DatabaseHelper.instance.database;
        } catch (_) {
          // 静默：不暴露路径 / 密钥等内部细节。
        }
      }),
      Future<void>(() async {
        try {
          await ModelManager.instance.preflight();
        } catch (_) {
          // 无模型文件属正常（规则推理 / 系统原生能力兜底）。
        }
      }),
      Future<void>(() async {
        try {
          // 设备性能检测（幂等：main 已检测则直接返回）。
          await PerformanceSettings.instance.init();
        } catch (_) {
          // 检测失败不阻塞启动（保留默认 medium）。
        }
      }),
    ]);

    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.checkroom_rounded,
              size: 72,
              color: scheme.primary,
            ),
            const SizedBox(height: 20),
            Text(
              'StyleMe',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: scheme.primary,
                  ),
            ),
            const SizedBox(height: 24),
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              '正在初始化本地加密数据库…',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
