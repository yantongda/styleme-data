/// Web 端推理后端适配（当前落到规则安全网，后续可接 WASM/WebGPU）。
library;

import 'backends.dart';
import 'inference.dart';

Future<InferenceBackend> createOnDeviceLlmBackend() async =>
    const RuleSafeBackend(tier: InferenceTier.onDeviceLite);
