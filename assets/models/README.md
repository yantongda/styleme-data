# assets/models 说明

放置本地 LLM 推理所需的 GGUF 模型文件（如 Qwen2.5-1.5B）。

> 注意：模型文件体积大（Q4 量化约 1GB），不建议直接打进安装包 assets。
> 推荐方式：把模型下载到应用沙盒 `models/` 目录（由 `LocalLlm.modelsDirectory()`
> 解析），运行时 `LLMService` 优先使用沙盒模型，本目录仅作为打包预置的备选来源。
>
> 若确实需要随包预置，请将 `qwen2.5-1.5b-instruct-q4_k_m.gguf` 放入本目录，
> 并在 pubspec.yaml 的 flutter.assets 中登记（如 `assets/models/`），
> 首次启动由 `LLMService` 复制到沙盒再加载。

## 模型文件约定

- 文件名：`qwen2.5-1.5b-instruct-q4_k_m.gguf`（对应 `kLlmModelFileName`）
- 格式：GGUF（llama.cpp 原生格式）
- 推理：`llama_cpp_dart 0.2.2`（`LlamaParent` + `ChatMLFormat`）
