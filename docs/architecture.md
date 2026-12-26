# StyleMe 架构文档

> 版本：v2.0 ｜ 编制：2026-09-21 ｜ **重写：2026-12-26** ｜ 对应代码：190 个 `lib/**/*.dart`、DB v18
> 上游文档：`docs/PRD.md` ｜ 穷尽依赖拓扑：`docs/topology.md`

---

## 一、架构总览

Flutter 单体应用，**一套产品与一套代码架构**：手机 / 桌面 / 网页共用同一棵 `ContourStage` 与同一套对话/陈列契约，未来镜端只替换中心区域为真人实时镜像；推理后端按设备能力在 T0–T3 之间无感升降级。

```
┌────────────────────────────────────────────────────────────┐
│ 共享 UI  lib/widgets/unified/  ContourStage + SlotCard      │  仅依赖 Flutter，无 dart:io/原生插件
│          lib/screens/unified_today_screen.dart              │
├────────────────────────────────────────────────────────────┤
│ 共享契约 lib/core/unified/                                  │
│   slot.dart (OutfitSlot/OutfitPatch/SlotAnchor)             │
│   inference.dart + backends*.dart (T0–T3 + 降级)            │
│   controller.dart (UnifiedOutfitController)                 │
│   platform*.dart / intake.dart / voice_*.dart               │
├────────────────────────────────────────────────────────────┤
│ 状态层   lib/providers/  Riverpod（含 unified_provider）    │
├────────────────────────────────────────────────────────────┤
│ 业务层   lib/services/  54 个领域服务（推荐/语音/下载等）    │
│ 核心层   lib/core/      37 个核心模块（DB/模型/个性化等）    │
├────────────────────────────────────────────────────────────┤
│ 数据层   lib/core/database_helper.dart                      │  sqflite + SQLCipher（v18，21 张表）
│          Web: localStorage（结构化元数据，不存图片字节）     │
└────────────────────────────────────────────────────────────┘
```

## 二、平台抽象（条件导入）

`dart.library.html` 决定编译期分支，保证 Web 构建不引入 `dart:ffi` 与原生插件：

| 契约 | IO（手机 / 桌面 / 镜端） | Web |
|---|---|---|
| `UnifiedPlatformPort` | `platform_io.dart`：`local_preferences` JSON 持久化、`wardrobe_items` 件数统计、`image_picker` 建档 | `platform_web.dart`：localStorage 持久化、建档元数据计数 |
| `InferenceBackend` | `backends_io.dart`：桥接 `ModelManager.runInference` + JSON `reply/OutfitPatch/undo` | `backends_web.dart`：规则安全网 |
| `VoiceInputPort` | `voice_input_io.dart`：`OfflineAsrService` / sherpa-onnx | 桩 → 打字输入 |
| `VoiceOutputPort` | `voice_output_io.dart`：`VoiceService.speak` 离线 TTS | 桩 → 纯文字 |
| `CenterStage` | `mirror_center_stage_io.dart`：`ExternalCameraService.previewFrames` 实时帧 | 空组件 → 回退轮廓 |
| `LlmIsolateClient` | `llm_isolate.dart`（llama.cpp FFI） | `llm_isolate_web.dart` 桩 |

新增平台相关代码时**必须**同时维护两端实现，CI `build-web` job 会拦截破坏。

## 三、推理后端升降级（T0–T3）

所有后端实现 `InferenceBackend.chat(text, context) -> ChatReply(text, patch, undo)`，对用户无感：

| 档 | 实现 | 说明 |
|---|---|---|
| T0 | `OnDeviceLlmBackend` | 端侧 GGUF 0.5B 起，prompt 带当前陈列与最近对话；解析 JSON 动作 |
| T1 | `RuleSafeBackend` | 轻量/低内存/Web；零网络 |
| T2 | 预留云端辅助 | 边界未定，当前不发请求 |
| T3 | `RuleSafeBackend` | 超时（15s）/异常 / 离线兜底 |

`ResilientBackend` 包装主后端并在超时或异常时自动降级；`DeviceCapabilities.selectTier()` 由 `unifiedTierProvider` 按端选档。

## 四、数据与存储

- **数据库**：`kDatabaseVersion = 18`（21 张表），核心表 `wardrobe_items`（单品主图/缩略图/标准化图/骨架/AI 建议分类/尺寸/位置/状态）、`user_profile`、`recommendation_history`、`conversation_history`、`chat_sessions`、`storage_furniture` / `storage_zone`、`laundry_batch`、`model_versions`、`local_preferences` 等。
- **迁移规则**：新增列/表必须同步 `onUpgrade` 与新建库路径，并补测试；新共享层不升 DB 版本，复用 `local_preferences`。
- **文件**：全部在应用沙盒；图片压缩存储、标准化图/试穿图按 LRU 清理，日志与缓存设上限。
- **小数字口径**：`SqliteWardrobeCountSource` 按 `category/subcategory/name` 映射五部位，统计 `is_active=1` 的件数；零录入时保留演示目录值。

## 五、依赖规则（强制）

1. `lib/core/unified/` 与 `lib/widgets/unified/` **不得**引入 `dart:io` 或原生插件；平台差异一律条件导入。
2. UI → Services → Database；UI 不得直接 import `database_helper.dart`（共享层通过 `UnifiedPlatformPort` 间接访问）。
3. `lib/` 零 URL 字面量（白名单 5 文件）；URL 只进 `assets/`。`test/offline_red_line_test.dart` 6/6 绿。
4. 禁 `print`（`avoid_print`），统一 `AppLog`；禁 `connectivity_plus`，网络探测走 `styleme.network`。
5. 出网仅 GET 且默认关闭；`http` 包禁 POST。

## 六、路由与入口

`lib/app.dart` 的 `appRouter`（go_router 13.2.5）：
- `/` → `UnifiedTodayScreen`（新主入口，全端共享陈列 + 端侧对话）
- `/today-mirror` → `UnifiedMirrorTodayScreen`（镜端预览，中心换实时镜像）
- `/voice-home` → 原 `VoiceHomeScreen`（语音与全部既有能力收进二级入口）
- `/wardrobe` `/add` `/fit-preview` `/settings` `/model-management` `/mirror` 等保持不变

## 七、多端状态

| 端 | 状态 |
|---|---|
| Android | ✅ `flutter build apk --release` 成功；最新侧载包 `StyleMe-1.1.2-universal-r18.apk`，`verify_apk.py` PASS |
| Web | ✅ `flutter build web` 成功，Chrome 实测主链路通过；CI `build-web` 守护 |
| Windows / macOS / Linux | 共享层与条件导入已就绪；本机缺 Visual Studio 工具链，未做桌面构建验证 |
| iOS | 工程就绪，需 Apple 签名 |
| HarmonyOS NEXT | ArkTS 工程，需 DevEco/API 12 |

## 八、变更记录

| 日期 | 版本 | 说明 |
|---|---|---|
| 2026-09-21 | v1.0 | 回溯补建，固化 1.1.1+2 架构基线 |
| 2026-12-26 | v2.0 | 重写为全端共享契约 + 条件导入平台抽象 + T0–T3 后端升降级 + DB v18 |
