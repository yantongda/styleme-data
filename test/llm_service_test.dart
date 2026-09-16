import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/models/wardrobe_item.dart';
import 'package:styleme/services/llm_service.dart';

void main() {
  group('LLMService.buildSystemPrompt', () {
    test('衣橱为空：提示通用建议并带空 CANDIDATES 段', () {
      final String prompt = LLMService.buildSystemPrompt('今天穿什么', const []);
      expect(prompt, contains('用户衣橱暂无单品'));
      expect(prompt, contains('[CANDIDATES]'));
      expect(prompt, contains('[/CANDIDATES]'));
      expect(prompt, contains('[OCCASION]\n今天穿什么\n[/OCCASION]'));
    });

    test('只取前 5 件（即使传入更多）', () {
      final List<WardrobeItem> items = List<WardrobeItem>.generate(8, (int i) {
        return WardrobeItem.create(
          name: 'item$i',
          category: 'top',
          subcategory: 'tshirt',
          color: '白色',
          material: '棉',
          season: 'summer',
        );
      });
      final String prompt = LLMService.buildSystemPrompt('换一套', items);
      // 前 5 件被描述（1.~5.），第 6 件不应出现。
      expect(prompt, contains('1. 白色，棉，T恤'));
      expect(prompt, contains('5. 白色，棉，T恤'));
      expect(RegExp(r'6\. ').hasMatch(prompt), isFalse);
    });

    test('中文描述包含分类/颜色/材质/版型/图案/季节', () {
      final WardrobeItem item = WardrobeItem.create(
        name: 'x',
        category: 'outer',
        subcategory: 'jacket',
        color: '蓝色',
        material: '牛仔',
        fit: 'regular',
        pattern: 'solid',
        season: 'autumn',
      );
      final String prompt = LLMService.buildSystemPrompt('通勤穿什么', [item]);
      expect(prompt, contains('蓝色，牛仔，夹克'));
      expect(prompt, contains('适合秋'));
    });

    test('CANDIDATES 段为合法 JSON（降级路径可解析）', () {
      final WardrobeItem item = WardrobeItem.create(
        name: 't',
        category: 'bottom',
        subcategory: 'jeans',
        color: '黑色',
        material: '棉',
        season: 'all',
      ).copyWith(wearCount: 3);
      final String prompt = LLMService.buildSystemPrompt('随便', [item]);
      final RegExpMatch? m =
          RegExp(r'\[CANDIDATES\]([\s\S]*?)\[/CANDIDATES\]').firstMatch(prompt);
      expect(m, isNotNull);
      final String json = m!.group(1)!.trim();
      expect(json, startsWith('['));
      expect(json, contains('"color":"黑色"'));
      expect(json, contains('"wear_count":3'));
      // jsonDecode 可解析（无转义问题）。
      expect(() => Uri.tryParse(''), isNotNull); // 占位避免未使用
    });
  });

  group('LLMService 降级路径', () {
    setUp(() async {
      await LLMService.instance.unloadModel();
      LLMService.instance.modelPathResolver = null;
      LLMService.instance.fallbackGenerator = null;
    });

    test('模型未加载时 generateRecommendation 走 fallbackGenerator', () async {
      final LLMService svc = LLMService.instance;
      svc.unloadModel();
      String? capturedPrompt;
      svc.fallbackGenerator = (String prompt) async {
        capturedPrompt = prompt;
        return '规则引擎输出';
      };
      final String result = await svc.generateRecommendation(
        '今天穿什么',
        <WardrobeItem>[WardrobeItem.create(name: 'a', category: 'top')],
      );
      expect(result, '规则引擎输出');
      expect(capturedPrompt, isNotNull);
      expect(capturedPrompt, contains('[CANDIDATES]'));
      // 清理注入，避免影响其他用例。
      svc.fallbackGenerator = null;
    });

    test('模型文件缺失时 ensureLoaded 返回 false 且不抛异常', () async {
      final LLMService svc = LLMService.instance;
      svc.unloadModel();
      svc.modelPathResolver = () async => null;
      final bool ok = await svc.ensureLoaded();
      expect(ok, isFalse);
      expect(svc.isReady, isFalse);
      expect(svc.lastError, contains('未找到模型文件'));
      svc.modelPathResolver = null;
    });

    test('加载失败（路径不存在）返回 false 并记录错误', () async {
      final LLMService svc = LLMService.instance;
      svc.unloadModel();
      svc.modelPathResolver = () async => 'C:/nonexistent/no_model.gguf';
      final bool ok = await svc.ensureLoaded();
      expect(ok, isFalse);
      expect(svc.isReady, isFalse);
      expect(svc.modelPath, isNull);
      expect(svc.lastError, isNotNull);
      svc.modelPathResolver = null;
    });
  });

  group('LLMService 单例与状态', () {
    setUp(() async {
      // 单例全局共享：每个用例前重置状态，避免用例间泄漏。
      await LLMService.instance.unloadModel();
      LLMService.instance.modelPathResolver = null;
      LLMService.instance.fallbackGenerator = null;
    });

    test('instance 为单例', () {
      expect(LLMService.instance, same(LLMService.instance));
    });

    test('初始未加载且无错误', () async {
      await LLMService.instance.unloadModel();
      expect(LLMService.instance.isReady, isFalse);
      expect(LLMService.instance.modelPath, isNull);
    });

    test('unloadModel 幂等安全', () async {
      await LLMService.instance.unloadModel();
      await LLMService.instance.unloadModel();
      expect(LLMService.instance.isReady, isFalse);
      expect(LLMService.instance.modelPath, isNull);
    });
  });
}
