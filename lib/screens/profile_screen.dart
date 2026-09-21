import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/body_shape.dart';
import '../core/performance_settings.dart';
import '../models/user_profile.dart';
import '../providers/user_provider.dart';
import '../services/external_camera_service.dart';
import '../services/mic_array_service.dart';
import '../widgets/app_button.dart';
import '../widgets/section_card.dart';

/// 用户档案编辑界面（Material 3）。
///
/// - 使用 Riverpod [userProvider] 读取 / 保存档案；
/// - 表单以本地草稿（_draft）编辑，点击「保存」才落库；
/// - 完整覆盖 loading / error / data 三态；无网络请求。
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  // 数值字段（身高/体重/肩宽/胸围/腰围/臀围）使用独立控制器，便于解析与初始化。
  final TextEditingController _heightController = TextEditingController();
  final TextEditingController _weightController = TextEditingController();
  final TextEditingController _shoulderController = TextEditingController();
  final TextEditingController _bustController = TextEditingController();
  final TextEditingController _waistController = TextEditingController();
  final TextEditingController _hipController = TextEditingController();
  final TextEditingController _hairController = TextEditingController();
  final TextEditingController _birthController = TextEditingController();
  final TextEditingController _appellationController = TextEditingController();

  UserProfile _draft = UserProfile.initial();
  bool _initialized = false;
  bool _dirty = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 数据加载完成后，用数据库中的档案初始化草稿与输入框（仅一次）。
    final AsyncValue<UserProfile> value = ref.read(userProvider);
    if (value is AsyncData<UserProfile> && !_initialized) {
      _draft = value.value;
      _heightController.text = _draft.height?.toString() ?? '';
      _weightController.text = _draft.weight?.toString() ?? '';
      _shoulderController.text = _draft.shoulder?.toString() ?? '';
      _bustController.text = _draft.bust?.toString() ?? '';
      _waistController.text = _draft.waist?.toString() ?? '';
      _hipController.text = _draft.hip?.toString() ?? '';
      _hairController.text = _draft.hairStyle;
      _birthController.text = _draft.birthDate;
      _appellationController.text = _draft.appellation;
      _initialized = true;
    }
  }

  @override
  void dispose() {
    _heightController.dispose();
    _weightController.dispose();
    _shoulderController.dispose();
    _bustController.dispose();
    _waistController.dispose();
    _hipController.dispose();
    _hairController.dispose();
    _birthController.dispose();
    _appellationController.dispose();
    super.dispose();
  }

  void _markDirty() => setState(() => _dirty = true);

  void _update(UserProfile next) {
    setState(() {
      _draft = next;
      _dirty = true;
    });
  }

  /// 把带小数点的文本解析为 double；空串解析为 null（代表未填写）。
  double? _parse(String text) {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return null;
    return double.tryParse(trimmed);
  }

  Future<void> _onSave() async {
    final UserProfile profile = _draft.copyWith(
      height: _parse(_heightController.text),
      weight: _parse(_weightController.text),
      shoulder: _parse(_shoulderController.text),
      bust: _parse(_bustController.text),
      waist: _parse(_waistController.text),
      hip: _parse(_hipController.text),
      hairStyle: _hairController.text.trim(),
      birthDate: _birthController.text.trim(),
      appellation: _appellationController.text.trim().isEmpty
          ? kDefaultAppellation
          : _appellationController.text.trim(),
    );
    await ref.read(userProvider.notifier).save(profile);
    if (!mounted) return;
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存到本地')),
    );
    // 略作停留让用户看到提示，再返回上一页。
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    context.pop();
  }

  /// 选择生日（日期选择器；仅存本地，用于推导年龄段供推荐模型使用）。
  Future<void> _pickBirthDate() async {
    final DateTime now = DateTime.now();
    DateTime initial = DateTime.tryParse(_draft.birthDate) ??
        DateTime(now.year - 25, now.month, now.day);
    if (initial.isAfter(now)) initial = DateTime(now.year - 25, now.month, now.day);
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 100),
      lastDate: now,
      helpText: '选择生日',
    );
    if (picked == null) return;
    final String value =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    setState(() {
      _birthController.text = value;
      _draft = _draft.copyWith(birthDate: value);
      _dirty = true;
    });
  }

  void _toggleStyle(String option) {
    final List<String> current = List<String>.from(_draft.stylePreferences);
    current.contains(option) ? current.remove(option) : current.add(option);
    _update(_draft.copyWith(stylePreferences: current));
  }

  void _toggleOccasion(String option) {
    final List<String> current = List<String>.from(_draft.occasions);
    current.contains(option) ? current.remove(option) : current.add(option);
    _update(_draft.copyWith(occasions: current));
  }

  /// 构建一个数值输入 TextField（带单位后缀，decimal 键盘）。
  Widget _numberField({
    required String label,
    required String suffix,
    required TextEditingController controller,
  }) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        suffixText: suffix,
        isDense: true,
      ),
      onChanged: (_) => _markDirty(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<UserProfile> profileAsync = ref.watch(userProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的档案'),
        actions: <Widget>[
          AppButton.compact(
            label: '保存',
            icon: Icons.save_outlined,
            variant: AppButtonVariant.filled,
            // 原 `onPressed: null` 禁用 → 改 isDisabled（点击会落到 ui.tap 日志）。
            isDisabled: !(_initialized && _dirty),
            onPressedAsync: _onSave,
          ),
        ],
      ),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object error, _) => Center(child: Text('加载失败：$error')),
        data: (_) => _buildForm(theme),
      ),
    );
  }

  /// 性别与年龄卡片：LLM 推荐 Prompt 的 `[PROFILE]` 段输入来源。
  ///
  /// 隐私：生日仅存本地，送给模型的是**年龄区间**（如「25-29岁」）而非精确日期。
  Widget _buildGenderAgeCard() {
    final String bodyText = BodyShape.describe(
      heightCm: _draft.height,
      weightKg: _draft.weight,
      bust: _draft.bust,
      waist: _draft.waist,
      hip: _draft.hip,
    );
    final String ageText = _draft.ageBracket;
    return SectionCard(
      title: '性别与年龄（用于推荐）',
      children: <Widget>[
        const Text('性别', style: TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        SegmentedButton<String>(
          segments: const <ButtonSegment<String>>[
            ButtonSegment<String>(value: 'female', label: Text('女')),
            ButtonSegment<String>(value: 'male', label: Text('男')),
          ],
          selected: <String>{_draft.gender},
          emptySelectionAllowed: true,
          onSelectionChanged: (Set<String> selected) =>
              _update(_draft.copyWith(gender: selected.isEmpty ? '' : selected.first)),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _birthController,
          readOnly: true,
          decoration: InputDecoration(
            labelText: '生日（选填）',
            hintText: '用于推导年龄段',
            suffixIcon: _draft.birthDate.isEmpty
                ? const Icon(Icons.calendar_month_outlined)
                : AppIconButton(
                    icon: Icons.clear,
                    tooltip: '清除生日',
                    onPressed: () {
                      setState(() {
                        _birthController.text = '';
                        _draft = _draft.copyWith(birthDate: '');
                        _dirty = true;
                      });
                    },
                  ),
          ),
          onTap: _pickBirthDate,
          onChanged: (_) => _markDirty(),
        ),
        if (ageText.isNotEmpty || bodyText.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            <String>[
              if (ageText.isNotEmpty) ageText,
              if (bodyText.isNotEmpty) bodyText,
            ].join('，'),
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 2),
          const Text(
            '仅本地保存；推荐时只提交年龄段与体型标签',
            style: TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      ],
    );
  }

  Widget _buildForm(ThemeData theme) {    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SectionCard(
            title: '身材数据',
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: _numberField(
                      label: '身高',
                      suffix: 'cm',
                      controller: _heightController,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _numberField(
                      label: '体重',
                      suffix: 'kg',
                      controller: _weightController,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _numberField(
                      label: '肩宽',
                      suffix: 'cm',
                      controller: _shoulderController,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _numberField(
                      label: '胸围',
                      suffix: 'cm',
                      controller: _bustController,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _numberField(
                      label: '腰围',
                      suffix: 'cm',
                      controller: _waistController,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _numberField(
                      label: '臀围',
                      suffix: 'cm',
                      controller: _hipController,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildGenderAgeCard(),
          const SizedBox(height: 16),
          SectionCard(
            title: '肤色与发型',
            children: <Widget>[
              const Text('肤色基调', style: TextStyle(fontSize: 12)),
              const SizedBox(height: 4),
              SegmentedButton<String>(
                segments: kSkinToneOptions
                    .map((SkinToneOption o) => ButtonSegment<String>(
                          value: o.value,
                          label: Text(o.label),
                        ))
                    .toList(),
                selected: <String>{_draft.skinTone},
                onSelectionChanged: (Set<String> selected) =>
                    _update(_draft.copyWith(skinTone: selected.first)),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _hairController,
                decoration: const InputDecoration(labelText: '发型'),
                onChanged: (_) => _markDirty(),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _appellationController,
                decoration: const InputDecoration(
                  labelText: 'AI 对我的称呼',
                  hintText: '如「小主」「亲爱的」，留空默认『小主』',
                ),
                onChanged: (_) => _markDirty(),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '风格偏好（可多选）',
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: kStylePresets
                    .map((String opt) => ChoiceChip(
                          label: Text(opt),
                          selected: _draft.stylePreferences.contains(opt),
                          onSelected: (_) => _toggleStyle(opt),
                        ))
                    .toList(),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '常去场合（可多选）',
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: kOccasionPresets
                    .map((String opt) => ChoiceChip(
                          label: Text(opt),
                          selected: _draft.occasions.contains(opt),
                          onSelected: (_) => _toggleOccasion(opt),
                        ))
                    .toList(),
              ),
            ],
          ),
          const SizedBox(height: 24),
          AppButton(
            label: '保存到本地',
            icon: Icons.save_outlined,
            expand: true,
            isDisabled: !(_initialized && _dirty),
            onPressedAsync: _onSave,
          ),
          const SizedBox(height: 16),
          // 性能与兼容性设置入口。
          ListTile(
            leading: const Icon(Icons.tune_outlined),
            title: const Text('性能与兼容'),
            subtitle: Consumer(
              builder: (BuildContext context, WidgetRef ref, _) {
                final PerformanceSettings s =
                    ref.watch(performanceProvider);
                return Text(
                  '性能模式：${kPerformanceModeLabels[s.mode]}'
                  ' · 生效：${kDeviceTierLabels[s.effectiveTier]}',
                  style: theme.textTheme.bodySmall,
                );
              },
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/settings'),
          ),
          // 试衣镜设备（预留接口）：外接摄像头 / 麦克风阵列 / 试衣镜模式。
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.dry_cleaning_outlined),
            title: const Text('试衣镜模式'),
            subtitle: const Text('大屏试穿体验（横屏优先）'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/mirror'),
          ),
          ListTile(
            leading: const Icon(Icons.camera_indoor_outlined),
            title: const Text('外接摄像头'),
            subtitle: Text(
              ExternalCameraService.instance.isConnected
                  ? '已接入（${kCameraSourceLabels[ExternalCameraService.instance.connectedSource]}）'
                  : '未接入（接口已预留）',
              style: theme.textTheme.bodySmall,
            ),
            onTap: () async {
              // 硬件对接：实时检测（共享目录桥），命中即连接。
              final CameraSource? src =
                  await ExternalCameraService.instance.detectSource();
              if (src != null) {
                await ExternalCameraService.instance.connect(src);
              }
              if (!mounted) return;
              _showMirrorCapabilityDialog(
                context,
                title: '外接摄像头（试衣镜硬件）',
                message: src == null
                    ? '未接入外接摄像头。共享目录桥就绪后，试衣镜主板把相机帧'
                        '落入 mirror_capture/inbox（或放 mirror_device.json'
                        ' 宣告标记），USB / HDMI 原生桥接后续接入。'
                    : '已接入（${kCameraSourceLabels[src]}，共享目录桥）。'
                        '进入试衣镜模式即可硬件抓拍。',
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.graphic_eq_outlined),
            title: const Text('麦克风阵列（远场语音）'),
            subtitle: Text(
              MicArrayService.instance.isAvailable
                  ? '已接入'
                  : '未接入（接口已预留）',
              style: theme.textTheme.bodySmall,
            ),
            onTap: () => _showMirrorCapabilityDialog(
              context,
              title: '远场语音（试衣镜预留）',
              message: '未接入麦克风阵列。当前使用端侧识别；试衣镜硬件接入后'
                  '支持免按手的持续监听与唤醒词。',
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              '所有数据仅存储于本机，不会上传任何服务器。',
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// 试衣镜预留能力说明弹窗。
Future<void> _showMirrorCapabilityDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      icon: const Icon(Icons.auto_awesome_outlined),
      title: Text(title),
      content: Text(message),
      actions: <Widget>[
        AppButton.compact(
          label: '知道了',
          variant: AppButtonVariant.text,
          onPressed: () => Navigator.pop(c),
        ),
      ],
    ),
  );
}
