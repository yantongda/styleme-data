import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/model_manager.dart';

/// 模型管理器单元测试：懒加载语义、状态机、低内存释放、预检。
///
/// 宿主环境无真实 GGUF / TFLite 模型文件，验证「无模型→规则兜底/不可用」的
/// 默认路径与状态机正确性；真实模型接入后同样的代码路径会走 isolate 加载。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ModelManager mgr = ModelManager.instance;

  setUp(() async {
    // 每个用例前卸载 LLM，保证状态可预测。
    await mgr.unloadLlm();
  });

  test('ensureLlm：无真实模型时规则推理兜底，标记就绪且不抛异常', () async {
    final bool ok = await mgr.ensureLlm();
    expect(ok, isTrue);
    expect(mgr.stateOf(ModelType.llm).loaded, isTrue);
    expect(mgr.stateOf(ModelType.llm).status, ModelLoadStatus.ready);
  });

  test('ensureLlm：已加载时幂等返回 true', () async {
    await mgr.ensureLlm();
    expect(await mgr.ensureLlm(), isTrue);
  });

  test('loadVision：无视觉模型返回 false 且不标记为就绪（用时加载语义）',
      () async {
    final bool ok = await mgr.loadVision();
    expect(ok, isFalse);
    expect(mgr.stateOf(ModelType.imageRecognition).loaded, isFalse);
  });

  test('loadVoiceprint：无声纹模型返回 false（仅锁定时加载）', () async {
    final bool ok = await mgr.loadVoiceprint();
    expect(ok, isFalse);
    expect(mgr.stateOf(ModelType.voiceprint).loaded, isFalse);
  });

  test('preflight：无模型文件时静默完成，isAvailable 全为 false', () async {
    await mgr.preflight();
    expect(mgr.isAvailable(ModelType.llm), isFalse);
    expect(mgr.isAvailable(ModelType.imageRecognition), isFalse);
    expect(mgr.isAvailable(ModelType.voiceprint), isFalse);
  });

  test('onMemoryPressure：低内存回调不抛异常（释放非核心资源 + 图片缓存）',
      () {
    expect(() => mgr.onMemoryPressure(), returnsNormally);
  });

  test('registerObserver：重复调用安全（幂等）', () {
    expect(() => mgr.registerObserver(), returnsNormally);
    expect(() => mgr.registerObserver(), returnsNormally);
  });
}
