# 本地 LLM 推理链路（Qwen2.5-1.5B / llama.cpp）

> 目标：用沙盒中的 `models/qwen2.5-1.5b-instruct-q4_k_m.gguf` 替换原有规则引擎兜底逻辑，
> 由 LLM 作为**推荐主来源**，规则引擎退居**安全降级**；全部推理在 Dart Isolate 内异步执行。

## 一、端到端调用链

```
UI（首页 / 试衣镜 / 语音）
  └─ RecommendationEngine.recommend(request)
       ├─ ①  规则过滤 _ruleFilter（季节 / 天气 / 场合 / 干净可穿）
       ├─ ②  ModelManager.ensureLlm()            ← 懒加载（isolate 内，进度回传 UI）
       │       └─ _LlmBackend.load → LLMService.loadModel → LlmIsolateClient.load
       ├─ ③  RecommendationEngine.buildPrompt      ← 四段结构化 Prompt
       ├─ ④  ModelManager.runInference<String>(llm, prompt)
       │       └─ LLMService.generate
       │            ├─ 成功 → llama.cpp 输出（isolate 内）
       │            └─ 失败 → LocalLlm.generate（规则引擎，isolate 内）
       ├─ ⑤  RecommendationEngine.parseOutfits     ← JSON 解析 + 单品 ID 校验 + 备选方案
       ├─ ⑥  结果为空 → _ruleEngineRecommend（安全降级）
       └─ ⑦  PersonalizationService.rerank        ← 端侧个性化重排
```

**关键改动**：此前 `recommend()` 直接调用 `LocalLlm.generate`（纯规则，从不碰模型）。
现在统一走 `ModelManager.runInference`，真正路由到 llama.cpp。

## 二、Isolate 生命周期（`lib/core/llm_isolate.dart`）

llama_cpp_dart 自带的 `LlamaParent` 未暴露 `clear()`，连续多轮推荐会累积 KV cache
（1.5B 模型 n_ctx 仅 1024，几轮就会溢出）。因此自建**常驻 worker isolate**，
把完整生命周期收在一处：

| 阶段 | 命令 | worker 内动作 | 主线程 |
|:---|:---|:---|:---|
| 加载 | `_LoadCommand` | `Llama(modelPath, ...)`：后端初始化 → GGUF 加载 → 上下文 + 采样器创建 | 不阻塞，进度条平滑推进 |
| 推理 | `_GenerateCommand` | 水位检查 → `setPrompt`（tokenize+prefill）→ `generateCompleteText` | `Future` 等待 |
| 回收 | （自动） | `clear()`：KV cache 归零、batch 复位 | — |
| 释放 | `_DisposeCommand` | `dispose()`：释放模型/上下文/采样器/backend | 随后 `isolate.kill()` |

- **超时**：`LLMService.timeout`（默认 45s）到点即按异常降级并释放引擎；
- **取消**：FFI 同步循环无法安全中断，超时后直接 kill isolate 重建（唯一可靠手段）；
- **异常隔离**：worker 内所有异常转成 `error` 事件回传，主线程抛 `LlmInferenceException`，
  不会污染 UI isolate。

### 逐请求采样温度的现状

llama_cpp_dart 0.2.2 的采样器在 `Llama` 构造时创建且不暴露重建接口，逐请求改温度
等于重新加载 1GB 模型。故 `generate(temperature:)` 只记录（可观测），实际采样沿用
加载时配置；需要不同温度请重新 `load()`。

## 三、四段结构化 Prompt（`lib/core/llm_prompt.dart`）

```
[PROFILE]   性别女，年龄25-29岁，身高165cm，体重52kg，体型标准身材(BMI 19.1)，梨型，
            肤色冷白，发型长发，风格偏好通勤/法式，常去场合上班/约会
[WEATHER]   20°C，中雨，微风，体感温
[OCCASION]  办公
[WARDROBE]  1. t1 | 白色，棉，衬衫，修身，纯色，适合春，已穿3次
            2. b1 | 黑色，西装裤 …
[CANDIDATES] [{"id":"t1","category":"top",…}]   ← 供规则降级路径解析
```

- **上下文控制**：候选超过 `kMaxPromptCandidates = 12` 时按**分类轮转**截断
  （上装/下装/外套/鞋/配饰各有代表），避免单品类占满窗口；
- **隐私**：只上传**年龄区间**与**体型标签**，不上传精确生日与三围数值。

## 四、输出 JSON 契约

```json
{
  "outfits": [
    {
      "items": ["t1", "b1", "s1"],
      "reason": "推荐理由（≤40字）",
      "voice_text": "语音播报文本（≤25字）",
      "alternatives": [
        { "items": ["t1", "b1", "o1"], "reason": "备选理由" }
      ]
    }
  ]
}
```

解析与校验（`RecommendationEngine.parseOutfits`，已公开便于测试）：

| 防护 | 行为 |
|:---|:---|
| ```` ```json ```` 包裹 / 前后缀解释文字 | 自动剥离 |
| 括号配平扫描 | 跳过字符串内花括号，取第一个完整对象 |
| 输出被截断 | 退化截取 → `jsonDecode` 失败 → 抛异常 → 引擎降级 |
| 幻觉单品 ID | 不在衣橱中的 ID 直接丢弃 |
| 单套超 4 件 | 截断为 4 件 |
| 缺失 `voice_text` | 由单品颜色+子类自动补全（≤50 字，保证可播报） |
| 备选方案 | 最多 2 条；与主推完全相同的组合丢弃 |

## 五、安全降级矩阵

| 场景 | 行为 |
|:---|:---|
| 无 GGUF 模型文件 | `ensureLlm` 标记就绪（不报错），推理由 `LLMService` 自动下沉规则引擎 |
| 原生库缺失 / 加载失败 / 超时 | 记录 `lastError`，释放引擎，下沉规则引擎 |
| 推理中途异常 | 捕获 → 释放引擎 → 下沉规则引擎 |
| 输出非法 JSON / ID 全非法 | 解析结果为空 → `_ruleEngineRecommend` |
| 低端设备（`DeviceTier.low`） | **不加载模型**，直接规则引擎（1GB 模型会拖垮低端机） |
| 系统低内存 | `ModelManager.onMemoryPressure` 释放非核心模型，LLM 核心保留 |

## 六、数据模型变更（DB v9 → v10）

`user_profile` 增加两列（`ALTER TABLE` 增量迁移，不丢数据）：

| 列 | 类型 | 说明 |
|:---|:---|:---|
| `gender` | TEXT NOT NULL DEFAULT '' | 性别码：`female` / `male` / `''` |
| `birth_date` | TEXT NOT NULL DEFAULT '' | 生日 `yyyy-MM-dd`，用于推导年龄段 |

- `UserProfile` 新增 `gender` / `birthDate` 字段、`age`、`ageBracket`、`genderLabelText`；
- `UserProfile.fromMap` 对旧库缺列做容错回退；
- 档案编辑页新增「性别与年龄」卡片（性别分段按钮 + 生日选择器）。

配套新增：

- `lib/core/body_shape.dart`：`BMI / 体型（偏瘦·标准·微胖·丰满）/ 身形（梨型·苹果型·沙漏型·直筒型）` 纯函数推导；
- `lib/models/weather_info.dart`：天气结构化（温度 / 状况 / 风力 / 体感区间），支持从「中雨 20°C」自由文本解析。

## 七、上线前仍需完成的一步（关键）

**Android 需把 `libmtmd.so` 打进 APK**。llama_cpp_dart 0.2.2 是纯 Dart 包（无 Flutter
plugin 声明），其原生库不会自动入包；Android 端 `Llama.libraryPath` 固定为 `libmtmd.so`。

1. 用 NDK 编译 `tools/mtmd` 产物 `libmtmd.so`（ABI `arm64-v8a`）；
2. 放入 `android/app/src/main/jniLibs/arm64-v8a/libmtmd.so`；
3. 重新 `flutter build apk --release`，确认 APK 内含该 so；
4. 把 GGUF 放到沙盒 `models/qwen2.5-1.5b-instruct-q4_k_m.gguf`
   （设置页「关于与合规 → 长按版本号」可用开发模式路径指向任意存储）。

未完成本步时，App 行为：**不崩溃、不报错**，自动走规则引擎推荐（与改造前一致）。

## 八、测试

`test/llm_recommendation_pipeline_test.dart`（39 例）覆盖：

- 天气解析（温度 / 状况 / 风力 / 体感 / 长词优先 / 裸数字范围校验）
- 体型与身形推导（含数据缺失回退）
- 档案性别 / 年龄 / 年龄区间 / 旧库兼容 / toMap-fromMap 往返
- Prompt 五段完整性、候选轮转截断、隐私（不泄露精确生日）
- JSON 解析：标准输出 / ```json 包裹 / 截断 / 幻觉 ID / 超量截断 / voice_text 兜底 / 备选去重与上限
- **Isolate 管道**：真实 spawn → 握手 → 加载失败回传 → 请求不挂起 → dispose 幂等
- **端到端**：伪造后端验证「LLM 为主路径」「异常降级」「非法 ID 降级」「非 JSON 降级」
