import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:styleme/core/device_utils.dart';
import 'package:styleme/core/local_llm.dart';
import 'package:styleme/core/performance_settings.dart';
import 'package:styleme/core/responsive.dart';
import 'package:styleme/models/outfit.dart';
import 'package:styleme/models/user_profile.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/recommendation_engine.dart';
import 'package:styleme/services/voice_service.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('effectiveTier 随性能模式变化', () async {
    final PerformanceSettings s = PerformanceSettings.instance;
    await s.setMode(PerformanceMode.auto);
    // 默认检测等级为 medium（无人调用 init 时）。
    expect(s.effectiveTier, DeviceTier.medium);
    await s.setMode(PerformanceMode.highQuality);
    expect(s.effectiveTier, DeviceTier.high);
    expect(s.useLocalLlm, isTrue);
    expect(s.enableVoiceprint, isTrue);
    await s.setMode(PerformanceMode.lowResource);
    expect(s.effectiveTier, DeviceTier.low);
    expect(s.useLocalLlm, isFalse);
    expect(s.enableVoiceprint, isFalse);
    expect(s.asrConfidenceThreshold, 0.4);
    await s.setMode(PerformanceMode.auto); // 还原
  });

  test('previewStrategy 随等级切换', () async {
    final PerformanceSettings s = PerformanceSettings.instance;
    await s.setMode(PerformanceMode.lowResource);
    expect(s.previewStrategy, PreviewStrategy.tiled);
    await s.setMode(PerformanceMode.highQuality);
    expect(s.previewStrategy, PreviewStrategy.ai);
    await s.setMode(PerformanceMode.auto);
  });

  test('性能模式持久化到 SharedPreferences', () async {
    await PerformanceSettings.instance.setMode(PerformanceMode.lowResource);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('performance_mode'), 'lowResource');
    await PerformanceSettings.instance.setMode(PerformanceMode.auto);
  });

  test('派生 Provider 反映当前策略', () {
    final ProviderContainer container = ProviderContainer();
    // 未手动切换时默认 auto → 检测等级 medium。
    expect(container.read(effectiveTierProvider), DeviceTier.medium);
    expect(container.read(previewStrategyProvider), PreviewStrategy.composite2d);
    expect(container.read(useLocalLlmProvider), isTrue);
    expect(container.read(enableVoiceprintProvider), isTrue);
    expect(container.read(asrConfidenceThresholdProvider), 0.6);
    // 注意：不调用 container.dispose()，以免销毁全局单例 PerformanceSettings。
  });

  test('低端模式：推荐走规则引擎且不加载 LLM', () async {
    await PerformanceSettings.instance.setMode(PerformanceMode.lowResource);
    final List<WardrobeItem> items = <WardrobeItem>[
      WardrobeItem.create(
        name: '白T',
        category: 'top',
        subcategory: 'tshirt',
        color: '白色',
      ),
      WardrobeItem.create(
        name: '牛仔裤',
        category: 'bottom',
        subcategory: 'jeans',
        color: '蓝色',
      ),
      WardrobeItem.create(
        name: '运动鞋',
        category: 'shoes',
        subcategory: 'sneakers',
        color: '白色',
      ),
    ];
    final List<Outfit> outfits =
        await RecommendationEngine.instance.recommend(
      RecommendationRequest(
        profile: UserProfile.initial(),
        wardrobe: items,
        occasion: '通勤',
      ),
    );
    expect(outfits, isNotEmpty);
    // 低端模式不得触发 LLM 加载。
    expect(LocalLlm.instance.isLoaded, isFalse);
    await PerformanceSettings.instance.setMode(PerformanceMode.auto);
  });

  testWidgets('语音采纳门槛：低端放宽、高/中端较严', (WidgetTester tester) async {
    // testWidgets 自动初始化 WidgetsFlutterBinding，使 VoiceService 内部
    // 的 FlutterTts（MethodChannel）可安全构造。
    await PerformanceSettings.instance.setMode(PerformanceMode.lowResource);
    expect(VoiceService.instance.acceptsResult('好'), isTrue);
    expect(VoiceService.instance.acceptsResult(''), isFalse);
    await PerformanceSettings.instance.setMode(PerformanceMode.highQuality);
    expect(VoiceService.instance.acceptsResult('裤子'), isTrue);
    expect(VoiceService.instance.acceptsResult('裤'), isFalse); // 单字被拒
    await PerformanceSettings.instance.setMode(PerformanceMode.auto);
  });
}
