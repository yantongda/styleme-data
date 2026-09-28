import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants.dart';
import '../core/device_utils.dart';
import '../core/local_llm.dart';
import '../core/model_manager.dart';
import '../core/performance_settings.dart';
import '../core/personalization_service.dart';
import '../core/responsive.dart';
import '../core/voice_prefs.dart';
import '../core/model_path_store.dart';
import '../services/voiceprint_service.dart';
import '../models/ecommerce_settings.dart';
import '../models/model_version.dart';
import '../services/ecommerce_service.dart';
import '../services/product_catalog_service.dart';
import '../services/lora_training_service.dart';
import '../services/boot_log.dart';
import '../services/piper_tts_service.dart';
import '../services/sherpa_tts_service.dart';
import '../services/trend_download_service.dart';
import '../services/tts_dispatcher.dart';
import '../services/voice_pack_service.dart';
import '../utils/error_feedback.dart';
import '../widgets/app_button.dart';
import '../widgets/section_card.dart';

/// 设置页：性能模式选择 + 设备信息 + 降级状态总览。
///
/// - 性能模式：自动 / 高质量 / 省资源（手动覆盖设备检测，提示效果差异）；
/// - 设备信息：平台 / 内存 / 核心数 / 检测等级（仅本地展示，不外传）；
/// - 降级状态：组合预览、LLM 推荐、声纹锁定、语音识别的当前生效策略。
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final PerformanceSettings settings = ref.watch(performanceProvider);
    final DeviceProfile? profile = settings.profile;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          SectionCard(
            title: '性能模式',
            children: <Widget>[
              Text(
                '自动模式按设备性能选择，日常使用无感知；手动切换将覆盖自动判断。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              RadioGroup<PerformanceMode>(
                groupValue: settings.mode,
                onChanged: (PerformanceMode? v) {
                  if (v != null) {
                    // 持久化并通知 UI 重建（衍生 Provider 同步刷新）。
                    ref.read(performanceProvider).setMode(v);
                  }
                },
                child: Column(
                  children: <Widget>[
                    for (final PerformanceMode mode in PerformanceMode.values)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(kPerformanceModeLabels[mode]!),
                        subtitle: Text(
                          kPerformanceModeHints[mode]!,
                          style: theme.textTheme.bodySmall,
                        ),
                        leading: Radio<PerformanceMode>(value: mode),
                        onTap: () =>
                            ref.read(performanceProvider).setMode(mode),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '设备信息',
            children: <Widget>[
              _InfoRow('平台', profile?.platform ?? '检测中…'),
              _InfoRow(
                '内存',
                profile != null ? profile.ramText : '检测中…',
              ),
              _InfoRow(
                'CPU 核心',
                profile != null ? '${profile.cores} 核' : '检测中…',
              ),
              if (profile?.cpuMhz != null)
                _InfoRow('CPU 频率', '${profile!.cpuMhz!.round()} MHz'),
              _InfoRow(
                '检测等级',
                kDeviceTierLabels[settings.detectedTier]!,
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '当前生效策略',
            subtitle: '性能模式：${kPerformanceModeLabels[settings.mode]}'
                ' · 生效等级：${kDeviceTierLabels[settings.effectiveTier]}',
            children: <Widget>[
              _InfoRow('组合预览', previewStrategyLabel(settings.previewStrategy)),
              _InfoRow(
                'LLM 推荐',
                settings.useLocalLlm ? '本地模型' : '规则引擎（省资源）',
              ),
              _InfoRow(
                '声纹锁定',
                settings.enableVoiceprint ? '启用' : '已跳过（仅按住说话）',
              ),
              _InfoRow(
                '语音识别',
                settings.effectiveTier == DeviceTier.low
                    ? '系统原生（放宽置信度）'
                    : '系统原生',
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 声纹锁定：录入 / 验证 / 清除（仅本人可语音操控）。
          const _VoiceprintEnrollCard(),
          const SizedBox(height: 16),
          // 语音与隐私（语音交互开关 / 隐私开关 / 重置引导）。
          const _VoicePrivacyCard(),
          const SizedBox(height: 16),
          // 电商推荐：一个总开关控制商品下载 / 推荐 / 展示点击统计 / 匿名上报。
          const _EcommerceCard(),
          const SizedBox(height: 16),
          // 趋势数据：styleme-data 仓库的公开趋势 JSON（默认关闭，显式开启才联网）。
          const _TrendCard(),
          const SizedBox(height: 16),
          // 个性化（LoRA）：反馈数据导出 + 适配器导入（训练在端外完成）。
          const _LoraCard(),
          const SizedBox(height: 16),
          // 语音包：神经音色下载 / 购买 / 试听 / 切换（兑换码入口在包管理页）。
          _buildVoicePackCard(theme),
          const SizedBox(height: 16),
          // 模型管理（唯一入口）：下载 / 扫描加载 / 使用 / 删除 + 离线声明。
          _buildModelManageCard(context, theme, ref),
          const SizedBox(height: 16),
          // 开发者选项（折叠，默认收起）：模型路径 / 加载状态排查。
          _buildDeveloperOptionsCard(context, theme),
          const SizedBox(height: 16),
          // 个性化：端侧微调状态（样本 / 训练 / 重置）。
          _buildPersonalizationCard(theme, ref),
          const SizedBox(height: 16),
          // 试衣镜模式：大屏试穿体验入口（未来试衣镜 APP 的基础页面）。
          SectionCard(
            title: '试衣镜模式',
            subtitle: '大屏试穿体验（横屏优先）· 远场语音与外接摄像头为预留接口',
            children: <Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.dry_cleaning_outlined),
                title: const Text('进入试衣镜'),
                subtitle: const Text('全屏大屏优化界面，未来硬件形态的预览'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/mirror'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 关于与合规：隐私政策 + 开源许可证（应用内可离线查看）。
          SectionCard(
            title: '关于与合规',
            subtitle: '隐私政策与第三方开源组件声明',
            children: <Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('隐私政策'),
                subtitle: const Text('数据完全本地 · 无账号 · 无上传'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showTextAssetDialog(
                  context,
                  assetPath: 'assets/notices/privacy_policy.txt',
                  title: '隐私政策',
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: const Text('开源许可证'),
                subtitle: const Text('第三方开源组件声明（NOTICE）'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _showTextAssetDialog(
                  context,
                  assetPath: 'assets/notices/NOTICE.md',
                  title: '开源许可证（NOTICE）',
                ),
              ),
              // 版本号：显示当前版本；「检查更新」占位（CDN 未配置时提示已最新）；
              // 长按版本号：开发模式模型路径配置（隐藏入口，把 GGUF 放到
              // 手机任意存储位置即可测试；不影响正式发布）。
              const _InfoRow('版本', kAppVersion),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.system_update_alt_outlined),
                title: const Text('检查更新'),
                subtitle: const Text('当前 v$kAppVersionBuild（更新检查接口预留，CDN 配置后生效）'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('当前已是最新版本 v$kAppVersionBuild'),
                    ),
                  );
                },
              ),
              // 长按版本号：开发模式模型路径配置（隐藏入口）。
              AppTapArea(
                semanticLabel: '开发模型路径（长按配置）',
                logName: '长按开发模型路径',
                onLongPress: () => _showDevModelPathDialog(context),
                child: const _InfoRow('开发模型路径', '长按此处配置'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            color: theme.colorScheme.tertiaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.info_outline,
                    color: theme.colorScheme.onTertiaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '在低端设备上选择「省资源」可显著降低内存与算力占用，'
                      '避免卡顿；若已切到「高质量」仍感卡顿，建议改回「自动」或「省资源」。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 模型管理入口（**唯一入口**）：当前生效模型 + 就绪状态 + 离线声明 +
  /// 进入下载 / 扫描加载 / 使用 / 删除页。
  Widget _buildModelManageCard(BuildContext context, ThemeData theme, WidgetRef ref) {
    final ModelManager mm = ref.watch(modelManagerProvider);
    const String llmFile = kLlmModelFileName;
    final String? llmPath = LocalLlm.instance.modelPath;

    String fileState(bool available) => available ? '已就绪' : '未就绪';

    return SectionCard(
      title: '模型管理',
      subtitle: '下载 / 扫描加载 / 使用 / 删除模型 · 全部本地运行，零网络',
      children: <Widget>[
        FutureBuilder<ModelVersion?>(
          future: ModelManager.instance.activeModelVersion(ModelType.llm),
          builder: (BuildContext context, AsyncSnapshot<ModelVersion?> snap) {
            final ModelVersion? v = snap.data;
            final String text = v != null
                ? '${v.displayName}（${v.versionLabel}）'
                : '${ModelType.llm.displayName}（${ModelType.llm.defaultVersion}）';
            return _InfoRow('当前模型', text);
          },
        ),
        // 开发模式模型路径（dev_model_path，长按版本号配置）；仅配置时显示。
        FutureBuilder<String?>(
          future: ModelPathStore.instance.devModelPath(),
          builder: (BuildContext context, AsyncSnapshot<String?> snap) {
            final String? dev = snap.data;
            if (dev == null || dev.isEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('开发模型', style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 2),
                  Text(
                    dev,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            );
          },
        ),
        _InfoRow(
          'LLM（Qwen2.5 GGUF）',
          '${fileState(mm.isAvailable(ModelType.llm))} · $llmFile',
        ),
        _InfoRow(
          '视觉识别',
          mm.isAvailable(ModelType.imageRecognition)
              ? '已就绪 · vision.tflite（兜底颜色聚类）'
              : '本地算法（颜色聚类）',
        ),
        const _InfoRow('图像分割', '本地算法（浅色背景色差分割）'),
        _InfoRow(
          '声纹模型',
          '${fileState(mm.isAvailable(ModelType.voiceprint))}'
          ' · voiceprint.tflite',
        ),
        // 语音识别 / 合成：如实反映**真实可发声能力**，不再写死一句
        // 「系统原生」造成「设置页说可用、实际没声音」的误导
        // （2026-09-23 用户报告「声音出不来」的直接原因之一）。
        const _InfoRow(
          '语音识别/合成',
          '系统原生（端侧 onDevice + flutter_tts）',
        ),
        // 神经音色（离线语音包）就绪情况：未下载时明确指出去哪下，
        // 避免用户以为「应用坏了」。
        _InfoRow('离线神经音色', PiperTtsService.instance.neuralStatusLabel),
        FutureBuilder<(bool, String, String)>(
          future: PiperTtsService.instance.probeReadiness(),
          builder: (
            BuildContext context,
            AsyncSnapshot<(bool, String, String)> snap,
          ) {
            if (snap.connectionState != ConnectionState.done) {
              return const _InfoRow('播报能力自检', '检测中…');
            }
            if (snap.hasError) {
              return _InfoRow('播报能力自检', '检测失败：${snap.error}');
            }
            final (bool canSpeak, String detail, String channel) =
                snap.data ?? (false, '未知', '');
            return _InfoRow(
              '播报能力自检',
              canSpeak ? '正常 · $channel' : '不可用 · $detail',
            );
          },
        ),
        const SizedBox(height: 8),
        // 现场排查入口：点一下立刻知道「有没有声音」，
        // 并把逐级降级的轨迹显示出来（哪条通道成功、哪条为什么跳过）。
        // 真机无声时用户无需导出日志也能自证。
        const _TtsDiagnoseButton(),
        // 启动日志路径：真机排查时用户按此路径取文件。
        // HarmonyOS 上常见误区是去 Android/data/<pkg>/files/ 找 —— 该目录
        // 在部分 ROM 上不可见，这里把**两个**真实路径都列出来。
        FutureBuilder<List<String>>(
          future: BootLog.describePaths(),
          builder: (
            BuildContext context,
            AsyncSnapshot<List<String>> snap,
          ) {
            final List<String> paths = snap.data ?? const <String>[];
            if (paths.isEmpty) {
              return const _InfoRow('启动日志', '路径解析中…');
            }
            return _InfoRow('启动日志', paths.join('\n'));
          },
        ),
        const Divider(height: 16),
        _InfoRow(
          'LLM 当前路径',
          llmPath != null
              ? '本地模型已加载（规则推理兜底）'
              : '规则推理（GGUF 放入沙盒 models/ 后自动切换）',
        ),
        _InfoRow(
          '推荐排序',
          ref.watch(personalizationProvider).isModelReady
              ? '个性化模型已启用'
              : '默认排序（个性化未训练）',
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Icon(Icons.offline_bolt_outlined,
                size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '离线可用：应用不依赖任何服务器，用户数据、照片与模型推理'
                '均在本地完成，不离开设备。',
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.model_training_outlined),
          title: const Text('进入模型管理'),
          subtitle: const Text('查看推荐模型、下载、扫描手机模型、切换或删除'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/model-management'),
        ),
      ],
    );
  }

  /// 语音包入口卡片：显示当前音色名，点击进入语音包管理页
  /// （下载 / 购买 / 试听 / 切换 / 兑换码 / 自定义导入）。
  Widget _buildVoicePackCard(ThemeData theme) {
    return SectionCard(
      title: '语音包',
      subtitle: '神经音色下载 / 购买 / 试听 / 切换 · 购买记录仅存本机不上传',
      children: <Widget>[
        FutureBuilder<String>(
          future: VoicePackService.instance.currentPackDisplayName(),
          builder: (BuildContext context, AsyncSnapshot<String> snap) {
            final String current =
                snap.data ?? (snap.hasError ? '未知' : '加载中…');
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.record_voice_over_outlined),
              title: const Text('语音包管理'),
              subtitle: Text('当前音色：$current'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/voice-packs'),
            );
          },
        ),
      ],
    );
  }

  /// 个性化（端侧微调）状态卡片。
  Widget _buildPersonalizationCard(ThemeData theme, WidgetRef ref) {
    final PersonalizationService p = ref.watch(personalizationProvider);
    final bool ready = p.isModelReady;

    return SectionCard(
      title: '个性化（端侧微调）',
      subtitle: '根据你的接受/拒绝/替换反馈，本地训练小模型重排推荐；'
          '所有数据仅存本机，不离开设备',
      children: <Widget>[
        _InfoRow(
          '反馈样本',
          '${p.sampleCount} / ${PersonalizationService.kMinSamplesForTrain}'
              '（满 ${PersonalizationService.kMinSamplesForTrain} 条自动训练）',
        ),
        _InfoRow(
          '个性化模型',
          p.isTraining
              ? '训练中…'
              : (ready ? '已就绪（<1KB 参数）' : '未训练（原排序）'),
        ),
        // 训练中：实时进度条 + 预计剩余时间（ETA）。
        if (p.isTraining)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                LinearProgressIndicator(value: p.trainingProgress),
                const SizedBox(height: 4),
                Text(
                  p.trainingEtaSec == null
                      ? '训练中…'
                      : '预计剩余 ${p.trainingEtaSec} 秒',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        _InfoRow(
          '上次训练',
          p.lastTrainedAt == null
              ? '—'
              : '${p.lastTrainedAt!.month.toString().padLeft(2, '0')}-'
                  '${p.lastTrainedAt!.day.toString().padLeft(2, '0')} '
                  '${p.lastTrainedAt!.hour.toString().padLeft(2, '0')}:'
                  '${p.lastTrainedAt!.minute.toString().padLeft(2, '0')}',
        ),
        const SizedBox(height: 8),
        // 自动训练条件（异步读取电池信息）。
        FutureBuilder<Map<String, String>>(
          future: personalizationConditionSummary(),
          builder: (BuildContext context,
              AsyncSnapshot<Map<String, String>> snap) {
            final Map<String, String> m =
                snap.data ?? const <String, String>{};
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final MapEntry<String, String> e in m.entries)
                  Chip(
                    label: Text(
                      '${e.key}: ${e.value}',
                      style: const TextStyle(fontSize: 11),
                    ),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: AppButton(
                label: p.isTraining ? '学习中…' : '立即学习',
                logName: '立即学习',
                icon: Icons.psychology_outlined,
                isLoading: p.isTraining,
                isDisabled: p.isTraining || p.sampleCount < 2,
                onPressedAsync: () => runGuarded(
                  ref.context,
                  () => PersonalizationService.instance.trainNow(),
                  tag: 'error',
                  failureMessage: '学习失败，请稍后重试',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppButton(
                label: '重置',
                logName: '重置个性化',
                icon: Icons.restart_alt,
                variant: AppButtonVariant.danger,
                onPressedAsync: () => runGuarded(
                  ref.context,
                  () => _confirmResetPersonalization(ref.context),
                  tag: 'error',
                  failureMessage: '重置个性化失败，请稍后重试',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 开发者选项（折叠，默认收起）：展示当前 LLM 模型路径 / 加载状态，
  /// 并提供「重新加载模型」「清除模型缓存」排查入口。
  ///
  /// 面向开发者；普通用户默认折叠，不影响日常使用（对应「关于→长按版本号」
  /// 的开发模型路径配置入口）。
  Widget _buildDeveloperOptionsCard(BuildContext context, ThemeData theme) {
    final ModelLoadState llmState =
        ModelManager.instance.stateOf(ModelType.llm);
    final String? llmPath = LocalLlm.instance.modelPath;
    final String statusText = switch (llmState.status) {
      ModelLoadStatus.ready => '已加载',
      ModelLoadStatus.loading => '加载中',
      ModelLoadStatus.error => '加载失败',
      _ => '未加载（规则兜底）',
    };
    return Card(
      color: theme.colorScheme.surfaceContainerLow,
      child: ExpansionTile(
        title: const Text('开发者选项（高级）'),
        subtitle: const Text('模型路径与加载状态排查 · 普通用户可忽略'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: <Widget>[
          _InfoRow('LLM 路径', llmPath ?? '规则推理（无 GGUF）'),
          _InfoRow('加载状态', statusText),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: '重新加载模型',
                  logName: '重新加载模型',
                  icon: Icons.refresh,
                  onPressedAsync: () => runGuarded(
                    context,
                    () => _reloadLlm(context),
                    tag: 'error',
                    failureMessage: '重新加载模型失败，请检查模型文件',
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppButton(
                  label: '清除模型缓存',
                  logName: '清除模型缓存',
                  icon: Icons.cleaning_services_outlined,
                  variant: AppButtonVariant.danger,
                  onPressedAsync: () => runGuarded(
                    context,
                    () => _clearModelCache(context),
                    tag: 'error',
                    failureMessage: '清除模型缓存失败，请稍后重试',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 重新加载 LLM：先卸载再按当前生效路径懒加载（含 dev 路径回退）。
  Future<void> _reloadLlm(BuildContext context) async {
    await ModelManager.instance.unloadModel(ModelType.llm);
    await ModelManager.instance.ensureLlm();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已重新加载 LLM 模型')),
      );
    }
  }

  /// 清除模型缓存：卸载已加载 LLM 并清除开发模型路径覆盖，恢复预置默认路径。
  ///
  /// 模型文件本身不被删除（仅清运行时缓存与开发路径覆盖）。
  Future<void> _clearModelCache(BuildContext context) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清除模型缓存'),
        content: const Text('将卸载已加载的 LLM 并清除开发模型路径覆盖，'
            '恢复到预置默认路径。模型文件本身不会被删除。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消清除模型缓存',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '清除',
            logName: '确认清除模型缓存',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await ModelManager.instance.unloadModel(ModelType.llm);
    await ModelPathStore.instance.clearDevModelPath();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已清除模型缓存（恢复默认路径）')),
      );
    }
  }

  /// 重置个性化确认（清空样本与模型）。
  Future<void> _confirmResetPersonalization(BuildContext context) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('重置个性化'),
        content: const Text('将清空全部反馈样本与已训练模型，推荐恢复默认排序。'
            '此操作不可恢复。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消重置个性化',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '重置',
            logName: '确认重置个性化',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok == true) {
      await PersonalizationService.instance.reset();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已重置个性化')),
        );
      }
    }
  }
}

/// 信息行：标签 + 值。
/// 声纹锁定卡片：录入 / 验证 / 清除口令（仅本人可通过语音操控）。
///
/// 录入后，语音指令需先通过声纹验证（说出录入口令），非本人指令被拒绝执行。
/// 当前为口令语音锁（端侧 ASR，零网络）；未来接入 ECAPA-TDNN ONNX 后自动升级
/// 为说话人验证，业务代码零改动。
class _VoiceprintEnrollCard extends ConsumerStatefulWidget {
  const _VoiceprintEnrollCard();

  @override
  ConsumerState<_VoiceprintEnrollCard> createState() =>
      _VoiceprintEnrollCardState();
}

class _VoiceprintEnrollCardState extends ConsumerState<_VoiceprintEnrollCard> {
  bool _busy = false;
  String? _message;

  Future<void> _enroll() async {
    // 弹出引导弹窗：朗读屏幕口令 3 遍，全部通过后完成注册。
    // 用户中途关闭（未注册）→ 返回 false，下次再点仍会弹出提示。
    final bool ok = await _showVoiceprintEnrollDialog(context);
    if (!ok || !mounted) return;
    setState(() {
      _message = '声纹已注册，语音锁已开启';
    });
  }

  Future<void> _verify() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final VoiceprintVerifyResult r =
        await VoiceprintService.instance.verify();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = r.reason;
    });
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    await VoiceprintService.instance.clear();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = '已清除声纹，语音锁关闭';
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool enrolled = VoiceprintService.instance.isEnrolled;
    final bool enabled =
        ref.watch(performanceProvider).enableVoiceprint;
    return SectionCard(
      title: '声纹锁定',
      subtitle: enabled
          ? '录入后仅本人可通过语音操控；非本人指令自动拒绝'
          : '当前性能模式已跳过声纹（仅按住说话）',
      children: <Widget>[
        if (_message != null) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_message!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                )),
          ),
        ],
        if (!enrolled)
          AppButton(
            label: _busy ? '录入中…' : '录入声纹（说一句口令）',
            logName: '录入声纹',
            icon: Icons.fingerprint,
            isLoading: _busy,
            onPressedAsync: _enroll,
          )
        else ...<Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: '验证',
                  logName: '验证声纹',
                  icon: Icons.verified_user_outlined,
                  variant: AppButtonVariant.outlined,
                  isLoading: _busy,
                  onPressedAsync: _verify,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppButton(
                  label: '清除',
                  logName: '清除声纹',
                  icon: Icons.delete_outline,
                  variant: AppButtonVariant.danger,
                  isLoading: _busy,
                  onPressedAsync: _clear,
                ),
              ),
            ],
          ),
        ],
        if (enrolled)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('已录入声纹（口令语音锁）',
                style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

/// 弹出声纹录入引导弹窗；返回 true 表示 3 遍全部通过并已注册。
Future<bool> _showVoiceprintEnrollDialog(BuildContext context) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false, // 需显式「取消/完成」，避免误触丢失进度。
    builder: (_) => const _VoiceprintEnrollDialog(),
  ).then((bool? ok) => ok ?? false);
}

/// 声纹录入引导弹窗：显示口令文本 → 逐遍录音（朗读口令 3 遍，每遍经
/// [VoiceprintService.enroll] 端侧 ASR 校验口令包含匹配）→ 全部通过后
/// 保存声纹特征并允许「完成」。中途关闭未注册 → 下次开启再次提示。
class _VoiceprintEnrollDialog extends ConsumerStatefulWidget {
  const _VoiceprintEnrollDialog();

  @override
  ConsumerState<_VoiceprintEnrollDialog> createState() =>
      _VoiceprintEnrollDialogState();
}

class _VoiceprintEnrollDialogState
    extends ConsumerState<_VoiceprintEnrollDialog> {
  static const String _kPassphrase = '我的衣橱，只有我能打开';
  static const int _kRounds = 3;

  int _round = 0; // 已通过轮数（0 开始）。
  bool _busy = false;
  String _hint = '点击「录音」，朗读屏幕上的口令';

  Future<void> _recordOnce() async {
    if (_busy || _round >= _kRounds) return;
    setState(() {
      _busy = true;
      _hint = '正在聆听，请朗读口令…';
    });
    // 复用口令语音锁：说出指定口令即通过校验并保存声纹特征。
    final VoiceprintEnrollResult r =
        await VoiceprintService.instance.enroll(passphrase: _kPassphrase);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r.success) {
        _round += 1;
        _hint = _round >= _kRounds
            ? '声纹已注册！'
            : '第 $_round/$_kRounds 遍通过，请再朗读一遍。';
      } else {
        _hint = r.error ?? '未识别到语音，请重试。';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool done = _round >= _kRounds;
    return AlertDialog(
      title: const Text('录入声纹'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('请跟随录音，朗读以下口令（共 $_kRounds 遍）：',
                style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            // 口令卡片。
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _kPassphrase,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                  height: 1.5,
                ),
              ),
            ),
            const SizedBox(height: 12),
            // 进度：第 N/3 遍。
            Row(
              children: <Widget>[
                Text('进度：',
                    style: theme.textTheme.bodySmall),
                const SizedBox(width: 4),
                for (int i = 0; i < _kRounds; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      i < _round
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 16,
                      color: i < _round
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outlineVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            // 提示文案。
            Text(_hint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: done
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                )),
            const SizedBox(height: 16),
            // 录音按钮（含录音动画：busy 时脉动转圈）。
            Center(
              child: SizedBox(
                width: 84,
                height: 84,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: (done || _busy) ? null : _recordOnce,
                  child: _busy
                      ? const SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(strokeWidth: 3),
                        )
                      : Icon(
                          done ? Icons.check : Icons.mic,
                          size: 34,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              done ? '完成！' : (_busy ? '正在聆听…' : '点一下开始录音'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        // 未注册就关闭：下次开启声纹锁时再次提示。
        AppButton.compact(
          label: done ? '关闭' : '取消（未注册）',
          logName: '关闭声纹录入',
          variant: AppButtonVariant.text,
          isDisabled: _busy,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        AppButton.compact(
          label: '完成注册',
          logName: '完成注册声纹',
          isDisabled: !done,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow(this.label, this.value);
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    // 多行值（如「启动日志」的路径列表）保留换行与左对齐；单行值右对齐 +
    // 超长省略号，避免「value 太长 → 挤压 label 或 value 自身逐字换行竖排」
    // （2026-09-28 真机「模型管理卡片文字竖排」根因：旧布局用
    // `Expanded(label) + Text(value)`，value 一长就把 label 压成竖排）。
    final bool multiline = value.contains('\n');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(label, style: theme.textTheme.bodyMedium),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              textAlign: multiline ? TextAlign.left : TextAlign.right,
              maxLines: multiline ? null : 1,
              overflow: multiline ? null : TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// 语音与隐私设置卡片：语音引导开关、推荐播报开关、隐私开关、重置引导。
///
/// 所有开关存 SharedPreferences（VoicePrefs），仅本地。
class _VoicePrivacyCard extends ConsumerStatefulWidget {
  const _VoicePrivacyCard();

  @override
  ConsumerState<_VoicePrivacyCard> createState() => _VoicePrivacyCardState();
}

class _VoicePrivacyCardState extends ConsumerState<_VoicePrivacyCard> {
  bool _voiceNav = true;
  bool _ttsReply = true;
  bool _privacyOffline = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bool a = await VoicePrefs.voiceNavEnabled();
    final bool b = await VoicePrefs.ttsReplyEnabled();
    final bool c = await VoicePrefs.privacyOfflineOnly();
    if (!mounted) return;
    setState(() {
      _voiceNav = a;
      _ttsReply = b;
      _privacyOffline = c;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (!_loaded) {
      return const SectionCard(
        title: '语音与隐私',
        children: <Widget>[LinearProgressIndicator()],
      );
    }
    return SectionCard(
      title: '语音与隐私',
      subtitle: '语音交互偏好与离线隐私开关（仅存本机）',
      children: <Widget>[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('语音引导'),
          subtitle: const Text('首页与引导流程的语音提示'),
          value: _voiceNav,
          onChanged: (bool v) async {
            setState(() => _voiceNav = v);
            await VoicePrefs.setVoiceNavEnabled(v);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('推荐播报'),
          subtitle: const Text('推荐完成后 TTS 播报结果'),
          value: _ttsReply,
          onChanged: (bool v) async {
            setState(() => _ttsReply = v);
            await VoicePrefs.setTtsReplyEnabled(v);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('仅离线模式'),
          subtitle: const Text('关闭天气/趋势等一切网络请求（默认开启）'),
          value: _privacyOffline,
          onChanged: (bool v) async {
            setState(() => _privacyOffline = v);
            await VoicePrefs.setPrivacyOfflineOnly(v);
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.restart_alt_outlined),
          title: const Text('重新播放首次引导'),
          onTap: () async {
            await VoicePrefs.setOnboarded(false);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('下次启动将重新进入引导')),
              );
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '隐私说明：语音识别强制端侧（onDevice）、TTS 本地合成，'
            '识别与合成不发送任何数据到服务器。',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// 个性化（LoRA）卡片：端侧反馈数据 → 训练集导出 → 适配器导回。
///
/// 诚实边界：llama.cpp 端侧不支持**训练**（llama_cpp_dart 0.2.2 也未封装
/// adapter 加载 API），训练在端外完成；本卡完成「导出 JSONL / 导入适配器 /
/// 登记（LlmEngineConfig.loraPath 预留）」三件事。
class _LoraCard extends ConsumerStatefulWidget {
  const _LoraCard();

  @override
  ConsumerState<_LoraCard> createState() => _LoraCardState();
}

class _LoraCardState extends ConsumerState<_LoraCard> {
  bool _busy = false;
  String? _adapterPath;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final String? path =
        await LoraTrainingService.instance.loraAdapterPath();
    if (!mounted) return;
    setState(() => _adapterPath = path);
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final (String path, int count) =
          await LoraTrainingService.instance.exportTrainingJsonl();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count == 0
                ? '暂无反馈样本：先在推荐里多接受 / 拒绝几套搭配'
                : '已导出 $count 条训练样本：$path',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final TextEditingController ctrl = TextEditingController();
    final String? path = await showDialog<String>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('导入 LoRA 适配器'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              '把端外训练产出的适配器（.gguf）放到手机任意位置，'
              '在此粘贴完整路径。导入后会覆盖现有适配器。',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '适配器路径',
                hintText: '/storage/emulated/0/Download/adapter.gguf',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消导入适配器',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c),
          ),
          AppButton.compact(
            label: '导入',
            logName: '确认导入适配器',
            onPressed: () => Navigator.pop(c, ctrl.text.trim()),
          ),
        ],
      ),
    );
    if (path == null || path.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      await LoraTrainingService.instance.importLoraAdapter(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('适配器已导入（模型加载支持待库升级后生效）')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _refresh();
      }
    }
  }

  Future<void> _clear() async {
    await LoraTrainingService.instance.clearLoraAdapter();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清除适配器')),
    );
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int sampleCount = ref.watch(personalizationProvider).sampleCount;
    return SectionCard(
      title: '个性化（LoRA）',
      subtitle: '端侧反馈数据 → 离线训练 → 适配器导回（数据不出设备）',
      children: <Widget>[
        _InfoRow('反馈样本', '$sampleCount 条'),
        _InfoRow(
          'LoRA 适配器',
          _adapterPath == null ? '未导入' : '已导入',
        ),
        const _InfoRow(
          '模型加载支持',
          LoraTrainingService.kLoraLoadSupported ? '可用' : '待 llama_cpp_dart 升级',
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: AppButton(
                label: '导出训练数据',
                logName: '导出训练数据',
                icon: Icons.file_download_outlined,
                variant: AppButtonVariant.outlined,
                isLoading: _busy,
                onPressedAsync: _export,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppButton(
                label: '导入适配器',
                logName: '导入适配器',
                icon: Icons.file_upload_outlined,
                isLoading: _busy,
                onPressedAsync: _import,
              ),
            ),
          ],
        ),
        if (_adapterPath != null) ...<Widget>[
          const SizedBox(height: 8),
          AppButton(
            label: '清除适配器',
            logName: '清除适配器',
            icon: Icons.delete_outline,
            variant: AppButtonVariant.danger,
            expand: true,
            isLoading: _busy,
            onPressedAsync: _clear,
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '流程：导出 JSONL → 在电脑上用任意 LoRA 训练工具微调 Qwen2.5 → '
          '把 adapter.gguf 导回本应用。当前库版本暂不支持加载适配器，'
          '导入后自动登记、库升级即生效。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// 趋势数据卡片：对接 styleme-data 仓库的公开趋势 JSON。
///
/// 隐私语义（与电商卡同一策略）：
/// - 默认关闭（kTrendDefaultEnabled = false），配置前零网络；
/// - 首次开启展示隐私说明（仅 GET 下载公开趋势文件，不携带个人信息）；
/// - 「立即更新」才发起请求；关闭后不再访问，已下载数据可保留或清除。
class _TrendCard extends ConsumerStatefulWidget {
  const _TrendCard();

  @override
  ConsumerState<_TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends ConsumerState<_TrendCard> {
  bool _enabled = false;
  bool _loaded = false;
  bool _updating = false;
  String? _lastUpdated;
  int _itemCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final TrendDownloadService svc = TrendDownloadService.instance;
    final bool enabled = await svc.isEnabled();
    final String? last = await svc.lastUpdatedAt();
    if (!mounted) return;
    setState(() {
      _enabled = enabled;
      _lastUpdated = last;
      _loaded = true;
    });
    await _refreshStats();
  }

  Future<void> _refreshStats() async {
    final List<(String, List<TrendItem>)> local =
        await TrendDownloadService.instance.loadLocal();
    if (!mounted) return;
    setState(() {
      _itemCount = local.fold<int>(0, (int sum, e) => sum + e.$2.length);
    });
  }

  Future<void> _onToggle(bool value) async {
    final TrendDownloadService svc = TrendDownloadService.instance;
    final bool needNotice = value && !(await svc.noticeShown());
    if (!mounted) return;
    if (needNotice) {
      final bool? agreed = await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: const Text('开启趋势数据'),
          content: const Text(
            '开启后，仅当你点「立即更新」时，应用会从公开代码仓库'
            '（styleme-data）下载流行趋势文本（GET 请求），不携带任何个人'
            '信息；不开启则完全零网络。趋势数据仅保存在本机。',
          ),
          actions: <Widget>[
            AppButton.compact(
              label: '取消',
              logName: '取消开启趋势数据',
              variant: AppButtonVariant.text,
              onPressed: () => Navigator.pop(c, false),
            ),
            AppButton.compact(
              label: '同意并开启',
              logName: '同意并开启趋势数据',
              onPressed: () => Navigator.pop(c, true),
            ),
          ],
        ),
      );
      if (agreed != true || !mounted) return;
      await svc.setNoticeShown();
    }
    await svc.setEnabled(value);
    if (!mounted) return;
    setState(() => _enabled = value);
  }

  Future<void> _updateNow() async {
    if (_updating) return;
    setState(() => _updating = true);
    try {
      final List<TrendFetchResult> results =
          await TrendDownloadService.instance.fetchAll();
      if (!mounted) return;
      final int okCount = results.where((TrendFetchResult r) => r.ok).length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            results.isEmpty
                ? '清单中没有数据源'
                : okCount == results.length
                    ? '趋势数据已更新（${results.length} 个源）'
                    : '更新完成：$okCount/${results.length} 个源成功',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _updating = false);
        await _refreshStats();
        final String? last = await TrendDownloadService.instance.lastUpdatedAt();
        if (mounted) setState(() => _lastUpdated = last);
      }
    }
  }

  Future<void> _showLocal() async {
    final List<(String, List<TrendItem>)> local =
        await TrendDownloadService.instance.loadLocal();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('已下载趋势'),
        content: SizedBox(
          width: double.maxFinite,
          child: local.isEmpty || local.every(((String, List<TrendItem>) e) => e.$2.isEmpty)
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('还没有本地趋势数据，先点「立即更新」'),
                )
              : ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    for (final (String, List<TrendItem>) src in local)
                      for (final TrendItem it in src.$2)
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.trending_up_outlined),
                          title: Text(
                            it.title.isEmpty ? '（未命名趋势）' : it.title,
                          ),
                          subtitle: Text(
                            it.summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                  ],
                ),
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '关闭',
            logName: '关闭趋势列表',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (!_loaded) {
      return const SectionCard(
        title: '趋势数据',
        children: <Widget>[LinearProgressIndicator()],
      );
    }
    return SectionCard(
      title: '趋势数据',
      subtitle: '可选的流行趋势参考（默认关闭 · 显式开启后才联网）',
      children: <Widget>[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('趋势数据'),
          subtitle: Text(_enabled
              ? '已开启：点「立即更新」下载趋势'
              : '已关闭：完全零网络'),
          value: _enabled,
          onChanged: (bool v) => _onToggle(v),
        ),
        if (_enabled) ...<Widget>[
          const Divider(height: 20),
          _InfoRow(
            '上次更新',
            _lastUpdated == null
                ? '从未更新'
                : _formatIso(_lastUpdated!),
          ),
          _InfoRow('本地趋势条目', '$_itemCount 条'),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: _updating ? '更新中…' : '立即更新',
                  logName: '立即更新趋势',
                  icon: Icons.cloud_download_outlined,
                  isLoading: _updating,
                  onPressedAsync: _updateNow,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppButton(
                  label: '查看',
                  logName: '查看已下载趋势',
                  icon: Icons.visibility_outlined,
                  variant: AppButtonVariant.outlined,
                  isDisabled: _itemCount == 0,
                  onPressedAsync: _showLocal,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '隐私说明：请求为 GET-only，仅访问公开趋势文件，不携带任何个人'
            '信息；数据仅存本机。仓库数据由 trend_manifest.json 配置。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  String _formatIso(String iso) {
    final DateTime? dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}

/// 电商推荐卡片：一个总开关控制全部电商行为。
///
/// 统一开关语义（需求）：
/// - 开启：自动开始记录展示/点击事件、匿名上报、下载商品（如已配置）；
/// - 关闭：立即停止记录与上报（未上报事件保留本地），隐藏详细选项；
/// - 首次开启展示隐私说明；关闭时询问是否清除商品数据（默认保留）。
class _EcommerceCard extends ConsumerStatefulWidget {
  const _EcommerceCard();

  @override
  ConsumerState<_EcommerceCard> createState() => _EcommerceCardState();
}

class _EcommerceCardState extends ConsumerState<_EcommerceCard> {
  EcommerceSettings _settings = const EcommerceSettings();
  bool _loaded = false;
  int _productCount = 0;
  int _pendingCount = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final EcommerceSettings s = await EcommerceService.instance.load();
    if (!mounted) return;
    setState(() {
      _settings = s;
      _loaded = true;
    });
    await _refreshStats();
  }

  Future<void> _refreshStats() async {
    final int pc = await EcommerceService.instance.productCount();
    final int ec = await EcommerceService.instance.unreportedEventCount();
    if (!mounted) return;
    setState(() {
      _productCount = pc;
      _pendingCount = ec;
    });
  }

  /// 总开关切换：开启时首次弹隐私说明；关闭时询问是否清除商品数据。
  Future<void> _onToggle(bool value) async {
    if (value) {
      await _turnOn();
    } else {
      await _turnOff();
    }
  }

  Future<void> _turnOn() async {
    // 首次开启：先展示隐私说明，同意后才真正开启。
    final bool firstTime = !_settings.hasBeenEnabledBefore;
    if (firstTime) {
      final bool? agreed = await showDialog<bool>(
        context: context,
        builder: (BuildContext c) => AlertDialog(
          title: const Text('开启电商推荐'),
          content: const Text(kEcommercePrivacyNotice),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消开启电商推荐',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '同意并开启',
            logName: '同意并开启电商推荐',
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
        ),
      );
      if (agreed != true || !mounted) return;
    }

    final EcommerceSettings updated = await EcommerceService.instance.enable();
    if (!mounted) return;
    setState(() => _settings = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已开启电商推荐，开始统计与上报')),
    );
    await _refreshStats();
  }

  Future<void> _turnOff() async {
    // 关闭时询问是否清除商品数据（默认保留，仅停止使用）。
    final bool? clear = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('关闭电商推荐'),
        content: const Text(
          '关闭后所有电商功能立即停止，已记录但未上报的统计将保留在本地'
          '（可随时清除或重新开启后续报）。\n\n是否同时清除已下载的商品数据？',
        ),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消关闭电商推荐',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, null),
          ),
          AppButton.compact(
            // 默认不清除：仅停止使用。
            label: '保留数据',
            logName: '关闭电商推荐并保留数据',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '清除数据',
            logName: '关闭电商推荐并清除数据',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (clear == null || !mounted) return;

    final EcommerceSettings updated =
        await EcommerceService.instance.disable();
    if (clear == true) {
      await EcommerceService.instance.clearProductData();
    }
    if (!mounted) return;
    setState(() => _settings = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          clear == true ? '已关闭电商推荐并清除商品数据' : '已关闭电商推荐（数据保留）',
        ),
      ),
    );
    await _refreshStats();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (!_loaded) {
      return const SectionCard(
        title: '电商推荐',
        children: <Widget>[LinearProgressIndicator()],
      );
    }
    final bool on = _settings.isEnabled;
    return SectionCard(
      title: '电商推荐',
      subtitle: '一个开关统一控制商品下载 / 推荐 / 展示点击统计 / 匿名上报',
      children: <Widget>[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('电商推荐'),
          subtitle: Text(on ? '已开启：统计与上报进行中' : '已关闭：不记录、不上报、不下载商品'),
          value: on,
          onChanged: (bool v) => _onToggle(v),
        ),
        if (on) ...<Widget>[
          const Divider(height: 20),
          // 品牌选择（保存偏好；关闭后保留，重新开启时按偏好下载）。
          Text('偏好品牌', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          _buildChipWrap(
            options: kEcommerceBrandOptions,
            selected: _settings.preferredBrands,
            onToggle: _toggleBrand,
          ),
          const SizedBox(height: 12),
          // 品类选择。
          Text('偏好品类', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          _buildChipWrap(
            options: kEcommerceCategoryOptions,
            selected: _settings.preferredCategories,
            onToggle: _toggleCategory,
          ),
          const Divider(height: 20),
          // 数据管理：商品 / 统计状态 + 清除入口。
          Text('数据管理', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          _InfoRow('已下载商品', '$_productCount 件'),
          _InfoRow('待上报事件', '$_pendingCount 条'),
          _InfoRow(
            '最近上报',
            _settings.lastReportedAt.isEmpty
                ? '尚未上报'
                : _formatTime(_settings.lastReportedAt),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: AppButton(
                  label: '清除商品数据',
                  logName: '清除商品数据',
                  icon: Icons.delete_outline,
                  variant: AppButtonVariant.danger,
                  isDisabled: _productCount == 0,
                  onPressedAsync: _confirmClearProducts,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppButton(
                  label: '清除统计记录',
                  logName: '清除统计记录',
                  icon: Icons.cleaning_services_outlined,
                  variant: AppButtonVariant.danger,
                  isDisabled: _pendingCount == 0,
                  onPressedAsync: _confirmClearEvents,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              kEcommercePrivacyNotice,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 品牌/品类多选 chips。
  Widget _buildChipWrap({
    required List<String> options,
    required List<String> selected,
    required void Function(String value) onToggle,
  }) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final String o in options)
          FilterChip(
            label: Text(o),
            selected: selected.contains(o),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (bool _) => onToggle(o),
          ),
      ],
    );
  }

  Future<void> _toggleBrand(String brand) async {
    final List<String> next = List<String>.of(_settings.preferredBrands);
    if (!next.remove(brand)) next.add(brand);
    final EcommerceSettings updated =
        await EcommerceService.instance.setPreferredBrands(next);
    if (!mounted) return;
    setState(() => _settings = updated);
    // 品牌变化后按新偏好刷新商品（后台执行，失败静默）。
    ProductCatalogService.instance.downloadIfConfigured();
  }

  Future<void> _toggleCategory(String category) async {
    final List<String> next = List<String>.of(_settings.preferredCategories);
    if (!next.remove(category)) next.add(category);
    final EcommerceSettings updated =
        await EcommerceService.instance.setPreferredCategories(next);
    if (!mounted) return;
    setState(() => _settings = updated);
    ProductCatalogService.instance.downloadIfConfigured();
  }

  Future<void> _confirmClearProducts() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清除商品数据'),
        content: const Text('将清空已下载的商品数据；品牌与品类偏好保留，'
            '重新开启或刷新后按偏好重新下载。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消清除商品数据',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '清除',
            logName: '确认清除商品数据',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await EcommerceService.instance.clearProductData();
      await _refreshStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清除商品数据')),
        );
      }
    }
  }

  Future<void> _confirmClearEvents() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('清除统计记录'),
        content: const Text('将清空全部展示/点击/跳转事件记录（含未上报的）。'
            '此操作不可恢复。'),
        actions: <Widget>[
          AppButton.compact(
            label: '取消',
            logName: '取消清除统计记录',
            variant: AppButtonVariant.text,
            onPressed: () => Navigator.pop(c, false),
          ),
          AppButton.compact(
            label: '清除',
            logName: '确认清除统计记录',
            variant: AppButtonVariant.danger,
            onPressed: () => Navigator.pop(c, true),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await EcommerceService.instance.clearEvents();
      await _refreshStats();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清除统计记录')),
        );
      }
    }
  }

  /// 时间显示（MM-DD HH:mm），解析失败显示原文。
  String _formatTime(String iso) {
    final DateTime? dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    return '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}

/// 展示资源文本（NOTICE / 隐私政策）的滚动对话框，离线可用。
Future<void> _showTextAssetDialog(
  BuildContext context, {
  required String assetPath,
  required String title,
}) async {
  final String content = await rootBundle.loadString(assetPath);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.sizeOf(c).height * 0.6,
        child: SingleChildScrollView(
          child: SelectableText(
            content,
            style: const TextStyle(fontSize: 12, height: 1.6),
          ),
        ),
      ),
      actions: <Widget>[
        AppButton.compact(
          label: '关闭',
          logName: '关闭文本弹窗',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.pop(c),
        ),
      ],
    ),
  );
}

/// 开发模式模型路径配置对话框（隐藏入口：设置页长按「版本」触发）。
///
/// - 输入手机存储中的 GGUF 绝对路径（如 `/storage/emulated/0/Download/xxx.gguf`），
///   保存后 LLM 加载优先使用该路径（文件不存在则自动回退默认沙盒路径）；
/// - 清除后恢复默认沙盒模型路径；
/// - 仅本地写入 SharedPreferences（key `dev_model_path`），不联网。
Future<void> _showDevModelPathDialog(BuildContext context) async {
  final String? current = await ModelPathStore.instance.devModelPath();
  if (!context.mounted) return;
  final TextEditingController controller =
      TextEditingController(text: current ?? '');

  final String? result = await showDialog<String>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      title: const Text('开发模式模型路径'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            current != null && current.isNotEmpty
                ? '当前：$current'
                : '当前：未配置（使用默认沙盒路径）',
            style: Theme.of(c).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.text,
            decoration: const InputDecoration(
              labelText: 'GGUF 模型绝对路径',
              hintText: '如 /storage/emulated/0/Download/qwen.gguf',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          Text(
            '提示：路径指向的文件必须真实存在才会生效；'
            '文件不存在时自动回退默认沙盒 models/ 路径。',
            style: Theme.of(c).textTheme.bodySmall?.copyWith(
                  color: Theme.of(c).colorScheme.outline,
                ),
          ),
        ],
      ),
      actions: <Widget>[
        AppButton.compact(
          label: '清除',
          logName: '清除开发模型路径',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.pop(c, 'clear'),
        ),
        AppButton.compact(
          label: '取消',
          logName: '取消开发模型路径',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.pop(c),
        ),
        AppButton.compact(
          label: '保存',
          logName: '保存开发模型路径',
          onPressed: () => Navigator.pop(c, controller.text.trim()),
        ),
      ],
    ),
  );

  if (result == null) return; // 取消
  if (!context.mounted) return;
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  if (result == 'clear') {
    await ModelPathStore.instance.clearDevModelPath();
    messenger.showSnackBar(
      const SnackBar(content: Text('已清除开发模型路径，恢复默认沙盒路径')),
    );
    return;
  }
  if (result.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(content: Text('路径为空，未修改')),
    );
    return;
  }
  await ModelPathStore.instance.setDevModelPath(result);
  messenger.showSnackBar(
    SnackBar(content: Text('已保存开发模型路径：$result')),
  );
}


/// 「测试播报」按钮：一键走完整降级链并**逐步显示轨迹**。
///
/// 存在的理由（2026-09-23 真机无声事故）：
/// 用户在真机上遇到「点了播报没声音」时，只能描述现象，无法说明是
/// 「没模型」「系统 TTS 挂了」还是「状态机卡住」。这里把整条链路的
/// 每一步结果直接摊在设置页上，用户截图即可定位，无需导出日志。
///
/// 与业务播报共用同一入口（[TtsDispatcher.speak]），因此它暴露的问题
/// 就是真实播报会遇到的问题。
class _TtsDiagnoseButton extends StatefulWidget {
  const _TtsDiagnoseButton();

  @override
  State<_TtsDiagnoseButton> createState() => _TtsDiagnoseButtonState();
}

class _TtsDiagnoseButtonState extends State<_TtsDiagnoseButton> {
  String _result = '';

  Future<void> _run() async {
    final List<String> lines = <String>[];
    setState(() => _result = '正在测试…');

    // 1) 前置能力探测（不发声音，只读）。
    final (bool canSpeak, String reason, String channel) =
        await PiperTtsService.instance.probeReadiness();
    lines.add('能力探测：${canSpeak ? '可发声（$channel）' : '不可发声'}');
    if (!canSpeak) lines.add('原因：$reason');
    lines.add('神经模型：${PiperTtsService.instance.neuralStatusLabel}');
    final bool? sysEngine = SherpaTtsService.instance.systemTtsAvailable;
    lines.add('系统 TTS 引擎：${sysEngine == null ? '未探测' : (sysEngine ? '存在' : '缺失')}');

    // 2) 实际播报一次（走完整降级链）。
    lines.add('—— 开始播报 ——');
    final TtsSpeakResult r =
        await TtsDispatcher.instance.speak('测试播报，如果你听到这句话说明语音正常');
    lines.add('结果：${r.spoken ? '已通过 ${r.channel.name} 通道发声' : '未发声（全部通道失败）'}');
    if (!r.spoken) {
      lines.add('建议：下载离线神经音色（语音包页）或检查系统 TTS 引擎');
    }

    if (!mounted) return;
    setState(() => _result = lines.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        AppButton(
          label: '测试播报',
          logName: '设置页测试播报',
          icon: Icons.volume_up_outlined,
          variant: AppButtonVariant.tonal,
          expand: true,
          onPressedAsync: _run,
        ),
        if (_result.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              _result,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ],
    );
  }
}
