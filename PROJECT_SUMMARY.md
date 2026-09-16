# StyleMe 项目总结

> 纯本地 AI 穿搭助手 · Flutter 3.47 / Dart 3.13 · 更新于 2026-08-21

## 一、产品定位

纯本地运行的 AI 穿搭助手 App（iOS / Android），**无后端服务器、无用户账号**，
所有数据存储与 AI 推理均在手机端完成。目标用户为注重隐私的普通消费者，核心场景：
录入衣橱 → AI 推荐搭配 → 试穿预览 → 语音交互 → 位置指引。

## 二、技术栈

| 维度 | 选型 |
|---|---|
| 框架 | Flutter 3.47.0 + Dart 3.13.0 |
| 状态管理 | Riverpod（`NotifierProvider` / `AsyncNotifierProvider` / `FutureProvider.family`） |
| 路由 | go_router（`/`、`/classic`、`/settings`、`/profile`、`/mirror`、衣橱/录入） |
| 数据库 | sqflite + SQLCipher（`kDatabaseVersion = 5`，11 表 + 4 索引 + zone_id） |
| 本地 LLM | 规则推理（`Isolate.run`）+ 预留 `models/qwen2.5-1.5b-instruct-q4_k_m.gguf`（llama_cpp_dart 未引入，离线约束） |
| 视觉模型 | 颜色聚类 / 背景分割降级为纯 Dart 算法（`color_extractor.dart` / `background_segment.dart`） |
| 语音 | speech_to_text（onDevice）+ flutter_tts（全本地）；远场/外接摄像头均为 mock 预留 |
| 个性化 | 纯 Dart 3 层 MLP（~2.1k 参数，Isolate 训练，数据不出设备） |
| UI | Material 3，圆角/阴影/流畅动画；三级设备降级（high/medium/low） |

## 三、隐私红线（已落地，全库核查 0 网络调用）

- 无 http/dio/HttpClient/WebSocket/Image.network；pubspec 无网络包。
- 用户照片、衣橱图、身体数据仅存 APP 沙盒；数据库 SQLCipher 加密。
- 无账号体系、无埋点/统计 SDK、无设备唯一标识采集。
- 网络仅允许（可选）：天气 API、趋势包 CDN、模型文件下载。

## 四、已完成模块（✅）

1. **项目初始化 + 数据库设计（v5）**：11 表 + 4 索引 + `zone_id` 增量迁移（ALTER，不丢数据）。
2. **用户档案模块**：身高/体重/BMI、风格偏好、引导存储。
3. **衣橱管理基础**：20 字段模型、列表搜索、分类筛选、丢失标记、双模式表单、详情页、图片 UUID + 400px 缩略图、四级存放联动。
4. **性能优化**：模型懒加载、内存管理、推理加速、启动加速、ImageCache 调优。
5. **推荐引擎**：规则 + LLM 双路径；个性化重排。
6. **组合预览卡**：平铺 / 2D 合成 / AI 三态（模特模板叠加）。
7. **单品弹窗 / 位置指引**（文字版）。
8. **语音链路**：ASR + 声纹 + 指令解析。
9. **低端设备降级策略**：设备等级检测 + `PreviewStrategy` 映射 + 设置页性能模式。
10. **试衣镜形态 UI 适配**：响应式分栏、横屏布局、远场语音/外接摄像头预留。
11. **预置模型集成**：标准图册（9 个程序化 PNG）随包 + 沙盒幂等复制 + 三处 UI 接入。
12. **端侧个性化微调**：MLP 训练 + 反馈收集 + 自动训练条件。
13. **离线红线核查 + 模型状态卡片**：5 例防回归测试。
14. **极简语音交互改造**：语音首页 + 首次引导 + 语音录入向导（日常 0 屏操、录入仅 1 次拍照）。
15. **位置指引图片化**：扫描照自动分区检测、标注页、录入选分区、指引页照片高亮闪烁、语音控制。
16. **服装拼贴预览（本次新增）**：`OutfitPreviewCanvas` 百分比拼贴 + 旋转 + Riverpod。

## 五、进行中 / 待开始

- ⏳ 进行中：衣橱模块真机验证（拍照/相册、SQLCipher 链路）；降级策略/试衣镜真机验收。
- 📋 待开始：护理知识、美妆推荐、趋势下载、个性化训练（LoRA）、组合预览 AI 试穿图（自训扩散模型）、试衣镜硬件对接。

## 六、本次交付：服装拼贴预览

**文件**：`lib/presentation/outfit_preview.dart`、`test/outfit_preview_test.dart`

- `ClothingPlacement`：图片路径 + `leftPercent/topPercent/widthPercent`（0~1）+ `rotation`（度）+ `z` 层序。
- `OutfitPreviewCanvas`：`LayoutBuilder` 取父容器宽高 → 百分比转像素 → `Stack` + `Positioned` + `Transform.rotate`；`Image.asset`/`Image.file` 双来源，`BoxFit.contain`。
- `outfitPlacementsProvider`：默认 3 件演示数据（上衣/下装/配饰），支持 `update/add/removeAt/swap/clear`。
- 测试 6 例全绿（模型/Provider/百分比换算/90° 旋转矩阵）；`dart analyze` 零问题。

## 七、质量指标

- **测试**：174 / 174 全绿（`flutter test` 需 `dangerouslyDisableSandbox`，运行前 `rm -f D:/flutter/bin/cache/lockfile`）。
- **静态检查**：`dart analyze` 零问题。
- **零新增依赖**：拼贴预览复用现有 Riverpod / image 资源。

## 八、下一步建议

1. 将 `OutfitPreviewCanvas` 接入试衣镜 / 推荐结果页，替换旧的 `OutfitPreviewCard` 平铺逻辑。
2. 衣橱真机联调（拍照录入 + SQLCipher 加密链路验证）。
3. 推进待开始模块（护理知识 / 美妆推荐 / 趋势下载）。
