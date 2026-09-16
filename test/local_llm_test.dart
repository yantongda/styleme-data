import 'package:flutter_test/flutter_test.dart';

import 'package:styleme/core/constants.dart';
import 'package:styleme/core/local_llm.dart';

/// LocalLlm 配置项测试：上下文长度、采样温度、模型文件名与推理后端枚举。
void main() {
  test('LLM 默认上下文长度 1024，后端默认 CPU', () {
    expect(kLlmContextTokens, 1024);
    final LocalLlm llm = LocalLlm.instance;
    expect(llm.contextTokens, 1024);
    expect(llm.backend, LlmBackend.cpu);
  });

  test('默认采样温度 0.7（任务确定参数）', () {
    expect(kDefaultTemperature, 0.7);
    final LocalLlm llm = LocalLlm.instance;
    expect(llm.temperature, 0.7);
    // generate 未显式传温度时沿用默认值。
    expect(llm.lastGenerateTemperature, 0.7);
  });

  test('默认 LLM 模型文件名指向 Qwen2.5-1.5B q4_k_m', () {
    expect(kLlmModelFileName, 'qwen2.5-1.5b-instruct-q4_k_m.gguf');
  });

  test('generate 支持显式温度透传（记录最近一次采样温度）', () async {
    final LocalLlm llm = LocalLlm.instance;
    // 规则推理忽略温度，但透传参数应被记录（真实 llama_cpp 接入时使用）。
    final String out = await llm.generate('test', temperature: 0.3);
    expect(out, isNotEmpty);
    expect(llm.lastGenerateTemperature, 0.3);
  });

  test('LlmBackend 枚举覆盖 cpu / vulkan / metal / coreml', () {
    expect(
      LlmBackend.values,
      containsAll(<LlmBackend>[
        LlmBackend.cpu,
        LlmBackend.vulkan,
        LlmBackend.metal,
        LlmBackend.coreml,
      ]),
    );
  });
}
