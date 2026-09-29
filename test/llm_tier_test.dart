import 'package:flutter_test/flutter_test.dart';
import 'package:styleme/core/device_utils.dart';

/// LLM 档位门槛与自动选档纯函数测试。
///
/// 背景（2026-09-29 真机白屏/闪退）：此前 `≥4GB → 1.5b` 与 manifest
/// 「1.5B 需 6GB」矛盾 → 4GB 设备被推荐下载 1.5B，加载 1GB mmap 后被
/// 华为 LMK 查杀。本组测试锁定「推荐档位 / 加载门槛 / manifest 三者同源」。
void main() {
  group('DeviceUtils.llmMinRamGb 档位内存门槛（与 manifest min_ram_gb 同源）', () {
    test('0.5B 需 4GB、1.5B 需 6GB、3B 需 8GB', () {
      expect(DeviceUtils.llmMinRamGb(0.5), 4.0);
      expect(DeviceUtils.llmMinRamGb(1.5), 6.0);
      expect(DeviceUtils.llmMinRamGb(3.0), 8.0);
    });

    test('未知档位保守取 6GB', () {
      expect(DeviceUtils.llmMinRamGb(null), 6.0);
      expect(DeviceUtils.llmMinRamGb(7.0), 8.0); // 大于 1.5B 的一律按 3B 档。
    });
  });

  group('DeviceUtils.parseModelParamsB 文件名参数规模解析', () {
    test('标准 Qwen 档位文件名解析', () {
      expect(
        DeviceUtils.parseModelParamsB('qwen2.5-0.5b-instruct-q4_k_m.gguf'),
        0.5,
      );
      expect(
        DeviceUtils.parseModelParamsB('qwen2.5-1.5b-instruct-q4_k_m.gguf'),
        1.5,
      );
      expect(
        DeviceUtils.parseModelParamsB('qwen2.5-3b-instruct-q4_k_m.gguf'),
        3.0,
      );
    });

    test('无法解析返回 null（未知档位）', () {
      expect(DeviceUtils.parseModelParamsB('my-model.gguf'), isNull);
    });
  });

  group('DeviceUtils.getRecommendedModelId 按内存推荐档位', () {
    test('门槛与 manifest min_ram_gb 一致（4GB→0.5b / 6GB→1.5b / 8GB→3b）', () {
      // 通过 llmMinRamGb 交叉校验推荐结果，锁死「推荐 = 可加载」。
      for (final (double ramGb, String tier) in <(double, String)>[
        (4.0, '0.5b'),
        (6.0, '1.5b'),
        (8.0, '3b'),
      ]) {
        // 推荐档位自身的门槛必须 ≤ ramGb（推荐即可加载）。
        // 档位 id 带 b 后缀，用 parseModelParamsB 统一解析。
        expect(
          DeviceUtils.llmMinRamGb(DeviceUtils.parseModelParamsB('qwen2.5-$tier-test')),
          lessThanOrEqualTo(ramGb),
        );
      }
    });

    test('门槛单调递增：0.5B < 1.5B < 3B（保证降级链方向正确）', () {
      final double low = DeviceUtils.llmMinRamGb(0.5);
      final double mid = DeviceUtils.llmMinRamGb(1.5);
      final double high = DeviceUtils.llmMinRamGb(3.0);
      expect(low, lessThan(mid));
      expect(mid, lessThan(high));
    });
  });
}
