import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/device_utils.dart';
import '../core/model_type.dart';
import '../core/voice_capture_parser.dart';
import '../core/voice_prefs.dart';
import '../models/user_profile.dart';
import '../providers/user_provider.dart';
import '../providers/voice_provider.dart';
import '../services/download_network_policy.dart';
import '../services/model_manifest_service.dart';
import '../services/offline_asr_service.dart';
import '../services/permission_service.dart';
import '../services/voice_service.dart';

/// 首次使用语音引导（**全程语音引导，无需阅读**）。
///
/// 步骤：
/// 1. 欢迎（TTS）；
/// 2. 询问身高体重（ASR 解析「身高175体重65」）；
/// 3. 引导拍摄全身照（相机）；
/// 4. 自动身材分析（BMI 估算，纯本地）；
/// 5. 完成 → 标记引导完成，进入极简语音首页。
///
/// 每步提供「按住说话」与兜底按钮（跳过 / 下一步），保证无阅读也能走完。
class FirstRunGuideScreen extends ConsumerStatefulWidget {
  const FirstRunGuideScreen({super.key});

  @override
  ConsumerState<FirstRunGuideScreen> createState() =>
      _FirstRunGuideScreenState();
}

class _FirstRunGuideScreenState extends ConsumerState<FirstRunGuideScreen> {
  int _step = 0;
  double? _height;
  double? _weight;
  final TextEditingController _heightController = TextEditingController();
  final TextEditingController _weightController = TextEditingController();
  String? _photoPath;
  bool _capturing = false;
  bool _downloadPromptShown = false;

  static const List<String> _kSteps = <String>['欢迎', '身高体重', '全身照', '身材分析', '完成'];

  @override
  void initState() {
    super.initState();
    // 预热 TTS（中文/语速，无麦克风权限）+ 预热 ASR 引擎（不申请麦克风权限）。
    // 同时初始化 OfflineAsrService（若可用）：保证首次播报立即出声、首次
    // 按住麦克风即就绪、语音按钮可用。任一环节失败均静默降级，不阻塞引导流程。
    Future<void>(() async {
      await VoiceService.instance.ensureTtsReady();
      await OfflineAsrService.instance.warmUp();
      if (mounted) _speakStep(0);
    });
  }

  @override
  void dispose() {
    _heightController.dispose();
    _weightController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(
      voiceProvider.select((VoiceState s) => s.finalText),
      (String? prev, String next) => _handleText(next),
    );
    final ThemeData theme = Theme.of(context);
    final VoiceState voice = ref.watch(voiceProvider);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: Text('引导 ${_kSteps[_step]}（${_step + 1}/5）'),
        actions: <Widget>[
          TextButton(
            onPressed: _skipGuide,
            child: const Text('跳过'),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(child: _buildStepBody(theme)),
              const SizedBox(height: 16),
              _buildMicBar(theme, voice),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== 步骤体 ====================

  Widget _buildStepBody(ThemeData theme) {
    switch (_step) {
      case 0:
        return _iconText(
          theme,
          Icons.waving_hand_outlined,
          '欢迎使用 StyleMe',
          '全程语音操作，无需阅读。\n按住下方麦克风，说「开始」即可。',
        );
      case 1:
        return _buildHeightWeightStep(theme);
      case 2:
        return _buildPhotoStep(theme);
      case 3:
        return _buildAnalysisStep(theme);
      default:
        return _iconText(
          theme,
          Icons.check_circle_outline,
          '全部完成！',
          '现在可以说「帮我录入衣服」开始使用，\n或「今天穿什么」获得推荐。',
        );
    }
  }

  Widget _buildPhotoStep(ThemeData theme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(Icons.photo_camera_outlined,
            size: 72, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        const Text('拍一张全身照',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        const Text('站直，手机离身体一臂远，\n拍全身照用于身材分析（仅本地使用）',
            textAlign: TextAlign.center),
        const SizedBox(height: 20),
        if (_photoPath != null) ...<Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.file(
              File(_photoPath!),
              height: 180,
              fit: BoxFit.cover,
              cacheWidth: 360,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => _next(),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('下一步（自动分析）'),
          ),
        ] else ...<Widget>[
          FilledButton.icon(
            onPressed: _captureFullBody,
            icon: _capturing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.camera_alt_outlined),
            label: Text(_capturing ? '打开相机…' : '拍照'),
          ),
          const SizedBox(height: 10),
          // 兜底：无相机 / 相机权限被拒时，可从相册选择。
          TextButton.icon(
            onPressed: _capturing ? null : _pickFullBodyFromGallery,
            icon: const Icon(Icons.photo_library_outlined, size: 18),
            label: const Text('从相册选择'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: _skipPhoto,
            child: const Text('跳过拍照，使用默认身材'),
          ),
          Text(
            '也可以直接退出引导（右上角「跳过」）',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  /// 跳过拍照步骤：不采集全身照，使用默认身材模板进入分析（不阻塞流程）。
  void _skipPhoto() => _next();

  Widget _buildAnalysisStep(ThemeData theme) {
    final double? bmi = _bmi();
    final String body = _bodyLabel(bmi);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(Icons.accessibility_new, size: 72, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        const Text('身材分析完成',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: <Widget>[
                Text('身高 ${(_height ?? 165).toStringAsFixed(0)}cm · '
                    '体重 ${(_weight ?? 55).toStringAsFixed(0)}kg'),
                const SizedBox(height: 8),
                Text(
                  '身形：$body',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '（基于身高体重的本地估算，后续可手动微调）',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _next,
          icon: const Icon(Icons.check),
          label: const Text('完成设置'),
        ),
      ],
    );
  }

  Widget _iconText(
    ThemeData theme,
    IconData icon,
    String title,
    String body,
  ) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(icon, size: 72, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        Text(title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        Text(body, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
        if (_step == 0) ...<Widget>[
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => _next(),
            icon: const Icon(Icons.arrow_forward),
            label: const Text('开始'),
          ),
        ],
      ],
    );
  }

  /// 第二步：身高体重（多模态输入）。
  ///
  /// 三种输入方式并存、互不排斥：
  /// 1) 语音：按住麦克风说「身高175，体重65」→ 正则解析自动填充并前进；
  /// 2) 数字输入：身高/体重 TextField（带单位后缀）；
  /// 3) 滑块：身高 140~200cm、体重 30~120kg。
  /// 任一步均可跳过：默认 165cm/55kg 进入下一步（绝不阻塞主界面）。
  Widget _buildHeightWeightStep(ThemeData theme) {
    final double h = (_height ?? 165).clamp(140, 200);
    final double w = (_weight ?? 55).clamp(30, 120);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Icon(Icons.straighten_outlined,
            size: 64, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        const Text('你的身高体重？',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        const Text(
          '可语音说「身高175，体重65」，也可直接输入或拖动滑块。',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 56,
                child: Text('身高', style: theme.textTheme.titleMedium),
              ),
              Expanded(
                child: TextField(
                  controller: _heightController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    hintText: '165',
                    suffixText: 'cm',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (String v) {
                    final double? val = double.tryParse(v);
                    if (val != null && val >= 100 && val <= 230) {
                      setState(() => _height = val);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        Slider(
          value: h,
          min: 140,
          max: 200,
          divisions: 60,
          label: '${h.round()} cm',
          onChanged: (double v) {
            setState(() {
              _height = v;
              _heightController.text = v.round().toString();
            });
          },
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 56,
                child: Text('体重', style: theme.textTheme.titleMedium),
              ),
              Expanded(
                child: TextField(
                  controller: _weightController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    hintText: '55',
                    suffixText: 'kg',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (String v) {
                    final double? val = double.tryParse(v);
                    if (val != null && val >= 25 && val <= 200) {
                      setState(() => _weight = val);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        Slider(
          value: w,
          min: 30,
          max: 120,
          divisions: 90,
          label: '${w.round()} kg',
          onChanged: (double v) {
            setState(() {
              _weight = v;
              _weightController.text = v.round().toString();
            });
          },
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _next,
          icon: const Icon(Icons.arrow_forward),
          label: const Text('下一步'),
        ),
        TextButton(
          onPressed: _skipHeightWeight,
          child: const Text('跳过（使用默认 165/55）'),
        ),
      ],
    );
  }

  /// 跳过身高体重步骤：应用默认 165/55 后前进（不阻塞流程）。
  void _skipHeightWeight() {
    setState(() {
      _height ??= 165;
      _weight ??= 55;
    });
    _next();
  }

  // ==================== 底部麦克风（按住说话） ====================

  /// 开始聆听：先确保麦克风权限（被拒则弹窗引导去设置），再启动识别。
  Future<void> _startGuideListening() async {
    debugPrint('[ASR] 开始录音');
    final PermissionStatus status = await Permission.microphone.status;
    if (status.isPermanentlyDenied) {
      if (!mounted) return;
      _showMicDeniedDialog();
      return;
    }
    final bool granted = await PermissionService.instance.requestMicrophone();
    if (!granted) {
      if (!mounted) return;
      _showMicDeniedDialog();
      return;
    }
    if (!mounted) return;
    ref.read(voiceProvider.notifier).startListening();
  }

  /// 停止聆听（松开 / 单击切换 / 手势取消时调用）。
  void _stopGuideListening() {
    debugPrint('[ASR] 停止录音');
    ref.read(voiceProvider.notifier).stopListening();
  }

  /// 麦克风权限被拒时弹窗（可一键跳转系统设置）。
  void _showMicDeniedDialog() {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('需要麦克风权限'),
        content: const Text('语音功能需要麦克风权限才能聆听。'
            '请在系统设置中开启「StyleMe」的麦克风权限后重试。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(c);
              PermissionService.instance.openSettings();
            },
            child: const Text('去设置'),
          ),
        ],
      ),
    );
  }

  Widget _buildMicBar(ThemeData theme, VoiceState voice) {
    final bool listening = voice.status == VoiceStatus.listening;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                listening ? '正在聆听…' : '按住麦克风说话',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 立即开始：onLongPressDown 在按下瞬间触发（无需等待长按阈值）。
              onLongPressDown: (_) => _startGuideListening(),
              // 松开结束（仅在识别到长按手势时触发）。
              onLongPressEnd: (_) => _stopGuideListening(),
              // 手势被系统中断（来电等）时兜底停止。
              onLongPressCancel: () => _stopGuideListening(),
              // 单击切换识别状态：未聆听→开始；聆听中→停止。
              // 解决「快速轻点：onLongPressEnd 不触发导致卡在聆听」的体感 bug。
              onTap: () {
                if (ref.read(voiceProvider).status == VoiceStatus.listening) {
                  _stopGuideListening();
                } else {
                  _startGuideListening();
                }
              },
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: listening
                      ? theme.colorScheme.primary
                      : theme.colorScheme.surfaceContainerHighest,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.mic,
                  color: listening
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 逻辑 ====================

  /// 语音文本处理：按当前步骤解析。
  void _handleText(String text) {
    if (text.isEmpty) return;
    ref.read(voiceProvider.notifier).consumeFinalText();

    switch (_step) {
      case 0:
        if (text.contains('开始') || text.contains('好')) _next();
        break;
      case 1:
        final (double? h, double? w) = VoiceCaptureParser.parseBodyNumbers(text);
        // 部分解析：听到身高或体重其一也先填充，避免「必须一次说全」的挫败；
        // 两项都齐才前进，否则语音提示补充另一项（手动/滑块同样可填，不阻塞）。
        if (h != null) setState(() => _height = h);
        if (w != null) setState(() => _weight = w);
        if (h != null && w != null) {
          _speak('好的，身高${h.round()}，体重${w.round()}。下一步请拍一张全身照。');
          _nextAfter(400);
        } else if (h != null) {
          _speak('已记录身高${h.round()}，还请告诉我体重，比如「体重65」；'
              '也可以直接输入或拖动滑块。');
        } else if (w != null) {
          _speak('已记录体重${w.round()}，还请告诉我身高，比如「身高175」；'
              '也可以直接输入或拖动滑块。');
        } else {
          _speak('没听清身高体重，请说「身高175，体重65」，'
              '或直接在下方输入、拖动滑块，也可点「跳过」使用默认。');
        }
        break;
      case 2:
        if (text.contains('拍') || text.contains('好')) _captureFullBody();
        break;
      case 3:
        if (text.contains('完成') || text.contains('好')) _next();
        break;
      default:
        if (text.contains('录入')) context.pushReplacement('/voice-capture');
        break;
    }
  }

  /// 拍摄全身照：**先按需申请相机权限**，再调系统相机；全程异常兜底，
  /// 失败给出提示与重试/相册兜底（修复真机「第二步崩溃」：未取权限直调
  /// 相机在部分机型抛 PlatformException）。
  Future<void> _captureFullBody() async {
    setState(() => _capturing = true);
    try {
      // 1) 按需申请相机权限（拒绝 → 提示去设置，避免直接调相机崩溃）。
      final bool granted = await PermissionService.instance.requestCamera();
      if (!granted) {
        if (!mounted) return;
        setState(() => _capturing = false);
        _speak('需要相机权限才能拍照，请在系统设置中开启，或从相册选择。');
        _showMessage('需要相机权限才能拍照', goSettings: true);
        return;
      }
      // 2) 调系统相机（image_picker 内部 intent，可能抛 PlatformException）。
      final XFile? shot;
      try {
        shot = await ImagePicker().pickImage(
          source: ImageSource.camera,
          maxWidth: 1200,
          imageQuality: 85,
        );
      } catch (e) {
        if (!mounted) return;
        setState(() => _capturing = false);
        _speak('打开相机失败，请重试或从相册选择。');
        _showMessage('打开相机失败：$e');
        return;
      }
      if (!mounted) return;
      setState(() {
        _capturing = false;
        if (shot != null) _photoPath = shot.path;
      });
      if (shot != null) {
        _speak('拍好了，开始为你分析身材。');
        _nextAfter(600);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _capturing = false);
      _speak('操作失败，请重试。');
    }
  }

  /// 从相册选择全身照（兜底：无相机 / 相机权限被拒时使用）。
  Future<void> _pickFullBodyFromGallery() async {
    setState(() => _capturing = true);
    try {
      final XFile? shot = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1200,
        imageQuality: 85,
      );
      if (!mounted) return;
      setState(() {
        _capturing = false;
        if (shot != null) _photoPath = shot.path;
      });
      if (shot != null) {
        _speak('已选择照片，开始为你分析身材。');
        _nextAfter(600);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _capturing = false);
      _speak('选择照片失败，请重试。');
    }
  }

  /// 底部提示：普通提示 or 引导去系统设置。
  void _showMessage(String msg, {bool goSettings = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        action: goSettings
            ? SnackBarAction(
                label: '去设置',
                onPressed: () => PermissionService.instance.openSettings(),
              )
            : null,
      ),
    );
  }

  double? _bmi() {
    final double h = _height ?? 165;
    final double w = _weight ?? 55;
    if (h <= 0) return null;
    final double m = h / 100;
    return w / (m * m);
  }

  String _bodyLabel(double? bmi) {
    if (bmi == null) return '未知';
    if (bmi < 18.5) return '偏瘦';
    if (bmi < 24) return '标准';
    if (bmi < 28) return '微胖';
    return '偏丰满';
  }

  Future<void> _next() async {
    if (_step == 3) {
      // 保存身高体重到档案（本地）。
      final UserProfile current =
          ref.read(userProvider).value ?? UserProfile.initial();
      await ref.read(userProvider.notifier).save(
            current.copyWith(
              height: _height ?? 165,
              weight: _weight ?? 55,
            ),
          );
      await VoicePrefs.setOnboarded(true);
      _promptModelDownload();
      return;
    }
    setState(() => _step = _step + 1);
    _speakStep(_step);
  }

  /// 首次引导完成后：询问是否下载 AI 模型（**绝不静默下载**）。
  ///
  /// 相比早期版本的三点实质改进：
  /// 1. 模型信息取自**内置清单**（真实名称 / 体积 / 描述），不再硬编码「1.1GB」；
  /// 2. 按**设备内存档位**推荐（复用 [DeviceUtils.getRecommendedModelId]）——
  ///    4GB 低端机推轻量版，避免推 1.1GB 后跑不动；
  /// 3. 点「立即下载」后按「网络类型 + 体积」走**下载同意策略**
  ///    （[evaluateDownloadConsent]），无法探测网络时保守提示。
  Future<void> _promptModelDownload() async {
    if (_downloadPromptShown) return;
    _downloadPromptShown = true;
    if (!mounted) return;

    final ModelInfo? recommended = await _recommendedModelForDevice();
    if (!mounted) return;

    final String name = recommended?.name ?? '标准版';
    final int sizeMb = recommended?.sizeMb ?? 1100;
    final String sizeText = _sizeText(sizeMb);
    final String desc = recommended?.description ?? '';

    final bool? download = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext c) => AlertDialog(
        title: const Text('下载 AI 模型'),
        content: Text(
          '智能推荐需要 AI 模型。\n\n'
          '为你的设备推荐：$name\n'
          '${desc.isEmpty ? '' : '$desc\n'}'
          '体积约 $sizeText，建议在 WiFi 下下载。\n\n'
          '选择「稍后下载」可先使用基础规则推荐，'
          '记录衣服与查看衣橱都不受影响。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('稍后下载'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('立即下载'),
          ),
        ],
      ),
    );
    if (!mounted) return;

    if (download != true) {
      // 稍后下载：走规则引擎兜底，后续可在模型管理页下载。
      context.pushReplacement('/');
      return;
    }

    // 按「网络类型 + 体积」判定是否需要二次确认。
    final DownloadNetworkType network = await detectDownloadNetworkType();
    final DownloadConsent consent = evaluateDownloadConsent(
      network: network,
      sizeMb: sizeMb,
    );
    if (!mounted) return;

    if (consent != DownloadConsent.notNeeded) {
      final _DownloadChoice? choice = await showDialog<_DownloadChoice>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext c) => AlertDialog(
          title: const Text('确认下载'),
          content: Text(
            downloadConsentMessage(consent, modelName: name, sizeMb: sizeMb),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(c, _DownloadChoice.cancel),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, _DownloadChoice.wifiOnly),
              child: const Text('仅 WiFi 下载'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, _DownloadChoice.proceed),
              child: const Text('继续下载'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == null || choice == _DownloadChoice.cancel) {
        context.pushReplacement('/');
        return;
      }
      if (choice == _DownloadChoice.wifiOnly) {
        // **如实告知**：联网类型检测当前不可用（项目红线禁止 connectivity 类插件），
        // 因此「等 WiFi 自动开始」无法兑现 —— 不做无法实现的承诺，
        // 改为提示稍后手动下载。
        _speak('已记录。当前无法自动检测 WiFi，请稍后在「模型管理」中开始下载。');
        if (!mounted) return;
        context.pushReplacement('/');
        return;
      }
    }

    // 立即下载：跳转模型管理页并自动开始（extra: true → autoDownload）。
    context.pushReplacement('/model-management', extra: true);
  }

  /// 按设备内存档位挑推荐模型：清单 → 内存档位 id 子串匹配 → 回退「推荐项」。
  ///
  /// 任一环节失败都返回 null（调用方用默认文案兜底），不影响引导流程继续。
  Future<ModelInfo?> _recommendedModelForDevice() async {
    try {
      final List<ModelInfo> all =
          await ModelManifestService.instance.fetchManifest();
      final List<ModelInfo> llms = all
          .where((ModelInfo m) => m.type == ModelType.llm)
          .toList();
      if (llms.isEmpty) return null;

      // 档位码（3b / 1.5b / 0.5b）是清单 id 的子串（如 qwen2.5-1.5b-q4_k_m）。
      final String tier = DeviceUtils.getRecommendedModelId();
      for (final ModelInfo m in llms) {
        if (m.id.toLowerCase().contains(tier)) return m;
      }

      // 档位没对上：退回「内存达标且标记推荐」的模型。
      final double ramGb = await DeviceUtils.getRamGb();
      final List<ModelInfo> suitable =
          ModelManifestService.instance.recommendedModelsForDevice(all, ramGb);
      return ModelManifestService.instance.pickRecommended(
        suitable.where((ModelInfo m) => m.type == ModelType.llm).toList(),
      );
    } catch (_) {
      return null;
    }
  }

  /// 体积文案（≥1024MB 显示 GB）。
  String _sizeText(int sizeMb) => sizeMb >= 1024
      ? '${(sizeMb / 1024).toStringAsFixed(1)}GB'
      : '${sizeMb}MB';

  Future<void> _skipGuide() async {
    await VoicePrefs.setOnboarded(true);
    if (mounted) context.pushReplacement('/');
  }

  void _nextAfter(int ms) {
    Future<void>.delayed(Duration(milliseconds: ms), () {
      if (mounted) _next();
    });
  }

  void _speakStep(int step) {
    const List<String> texts = <String>[
      '欢迎使用 StyleMe，全程语音操作，无需阅读。按住下方麦克风说“开始”。',
      '请告诉我你的身高和体重，可以说「身高175，体重65」，也可以直接输入或拖动滑块。',
      '第二步，请拍一张全身照，用于身材分析。',
      '分析完成。',
      '全部完成！',
    ];
    if (step < texts.length) _speak(texts[step]);
  }

  void _speak(String text) {
    ref.read(voiceProvider.notifier).speakAndUpdate(text);
  }
}

/// 下载确认弹窗的用户选择（对应「继续下载 / 仅 WiFi 下载 / 取消」三个按钮）。
enum _DownloadChoice {
  /// 继续下载（用户已知情，可能是移动网络）。
  proceed,

  /// 仅 WiFi 下载：当前不计流量，但需要另找时机手动开始。
  wifiOnly,

  /// 取消：保留模型管理页手动下载的可能性。
  cancel,
}
