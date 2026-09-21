# StyleMe 架构文档

> 版本：v1.0 | 编制：2026-09-21 | 对应代码：lib/ 156 文件 · test/ 77 文件
> 状态：**回溯补建**（据实描述已落地架构，非设计意图）
> 上游文档：`docs/PRD.md`

---

## 一、架构总览

Flutter 单体应用，feature-first 分层，Riverpod 单向数据流。**无后端、无网络服务层**。

```
┌─────────────────────────────────────────────┐
│  UI 层   lib/screens/  lib/widgets/         │  页面与复用组件（全中文文案）
│          lib/app.dart (主题/路由)            │
├─────────────────────────────────────────────┤
│  状态层  lib/providers/                     │  Riverpod Notifier / AsyncNotifier
├─────────────────────────────────────────────┤
│  业务层  lib/services/                      │  各领域服务（唯一业务入口）
├─────────────────────────────────────────────┤
│  核心层  lib/core/                          │  模型定义、设备能力、常量
├─────────────────────────────────────────────┤
│  数据层  lib/database/  database_helper     │  sqflite + SQLCipher（v17）
│          lib/utils/                         │  日志、错误反馈、格式化
└─────────────────────────────────────────────┘
        全部数据落 getApplicationDocumentsDirectory() 沙盒
```

## 二、目录结构与职责

| 路径 | 职责 | 约束 |
|---|---|---|
| `lib/app.dart` | Material 3 主题（seed 紫 `0xFF6D5BD0`）、go_router 路由表、全局 48dp 热区兜底 | 唯一主题定义处；UI 体系权威见 `docs/ui_polish_summary.md` |
| `lib/screens/` | 页面级 widget | 不得直接引用 `lib/database/`；业务一律经 `lib/services/` |
| `lib/widgets/` | 复用组件 | **新按钮一律用 `lib/widgets/app_button.dart`** |
| `lib/providers/` | Riverpod provider | 不写业务逻辑，只做状态装配 |
| `lib/services/` | 领域服务（见 §四） | 出网逻辑只允许出现在白名单文件 |
| `lib/core/` | `model_type.dart`（ModelType 7 值）、`device_utils.dart`、衣物模型 | 无副作用纯定义 |
| `lib/utils/` | `app_log.dart`（禁 `print`）、`error_feedback.dart` | 全库日志统一走 `AppLog` |
| `lib/database/` | `database_helper.dart` | **DB 操作统一在此封装** |

## 三、依赖规则（强制）

1. **UI → Services → Database**，禁止跨层反向或跳跃。UI 不得 import `database_helper.dart`。
2. **业务层只调 `ModelManager`**，不得直接触碰模型文件路径；模型目录唯一来源 `ModelPaths.modelsDirectory()`。
3. **`lib/` 内零 URL 字面量**（唯一例外：`lib/services/model_manifest_service.dart`，仅作清单 asset 路径）。
   所有下载 URL 只存在于 `assets/models/manifest.json`。
4. **禁止 `print`**（`analysis_options.yaml` 开 `avoid_print`），一律 `AppLog`（tag: `ui.tap` / `permission` / `asr` / `tts` / `download` / `lifecycle` / `error`）。
5. **禁 `connectivity_plus`**，网络类型判断走自研 `lib/services/network_type_service.dart`。
6. **`http` 包禁止 POST**；出网仅 GET。

## 四、关键服务清单

| 服务 | 文件 | 职责 |
|---|---|---|
| 数据库 | `database_helper.dart` | sqflite + SQLCipher，**kDatabaseVersion = 17**，幂等迁移 |
| 模型管理 | `model_manager.dart` / `model_manifest_service.dart` | ModelType 分发、清单解析、状态查询 |
| 模型下载 | `model_download_service.dart` | 单文件流式 / 分片 `downloadParts()`、`.part` → `_promote`、暂停取消、流式 MD5 |
| 下载网络策略 | `download_network_policy.dart` / `network_type_service.dart` | 网络门禁 `confirmDownloadWithNetworkGate`、WiFi-only 队列 |
| 推荐 | `recommendation_engine.dart` + LLM 管线 | 规则优先，端侧模型可选重排 |
| 试穿 | `fit_calculator.dart` / 试穿渲染 | 参数化贴图合成（自研 2D 为主） |
| ASR / TTS | `sherpa_asr_service.dart` / `sherpa_tts_service.dart` | ONNX Runtime 离线推理 |
| 语音包 | `voice_pack_service.dart` / `tts_dispatcher.dart` | 4 包管理、回退链 neural→system→textOnly |
| 购买 | `purchase_service.dart` | `PurchaseGateway`（debug = Simulated，release = NativeIap 桩）+ 本地兑换码 |
| 权限 | `permission_helper.dart` | `ensure()` + 拒绝引导 + 跳设置 |
| 日志 | `app_log.dart` | 统一 tag，禁 print |

## 五、数据与存储

- **数据库**：sqflite + SQLCipher，**v17**，`purchased_voice_packs` 为最新增表。
- **迁移规则**：新增列/表必须同步 `onUpgrade`；`ALTER` 前查 `sqlite_master`；新表用 `CREATE TABLE IF NOT EXISTS`；同时更新「新建库」路径，并补测试。
- **文件存储**：全部位于 `getApplicationDocumentsDirectory()`：
  - `models/` — 模型（唯一入口 `ModelPaths.modelsDirectory()`）
  - 衣物图片（UUID 命名）+ 400px 缩略图
  - `tryon/` — 生成的试穿图
  - `mirror_capture/frames/` — 试衣镜抓拍
- **轻量偏好**：`shared_preferences`（如试用标记 `voice_pack_trial_<id>`）；敏感项走 `flutter_secure_storage`。

## 六、状态管理与路由

- **状态**：Riverpod 2.6.1（`NotifierProvider` / `AsyncNotifierProvider` / `FutureProvider.family`）。异步一律显式 loading/error 态。
- **路由**：go_router 13.2.5；路由表在 `lib/app.dart`：`/`、`/classic`、`/settings`、`/profile`、`/mirror`、`/voice-packs`、衣橱/录入等。

## 七、网络面（红线边界，白名单）

| 通道 | 文件 | 默认状态 |
|---|---|---|
| 模型下载 | `model_download_service.dart` | 端点来自清单；**绝不静默下载**，必经 `confirmDownloadWithNetworkGate` |
| 清单/元数据 | `model_manifest_service.dart` | 优先本地 asset，远程为兜底 |
| 趋势包 | `trend_download_service.dart` | **默认关闭** |
| 电商 | `ecommerce_analytics_service.dart` | 默认空端点 = 零出网；仅 GET |

CI 由 `test/offline_red_line_test.dart` 强制扫描网络调用面（当前 6/6 绿）。

## 八、UI 体系（跨端一致）

权威定义：`docs/ui_polish_summary.md` 与 `docs/button_interaction_fix.md`。

- 主色 seed 紫 + 中性灰阶；圆角 `8 / 12 / 20 / 999`；字号 `11 / 12 / 14 / 16 / 20`；字重统一 `w600`；间距 4/8 网格。
- 按钮统一 `AppButton`（48dp）/ `AppButton.compact`（40dp）/ `AppIconButton` / `AppTapArea`。
- 全局 `_minTapTargetStyle`（48×48）兜底存量按钮。
- 异步按钮用 `onPressedAsync`（自动加载态 + 防连点）；禁用用 `isDisabled`。

## 九、多端策略

| 端 | 目录 | 状态 |
|---|---|---|
| Android | `android/` | ✅ 可出 AAB（124.33MB，1.1.1+2） |
| iOS | `ios/` | 🟡 工程就绪（含 `PrivacyInfo.xcprivacy`），需 Apple 账号签名构建 |
| HarmonyOS NEXT | `harmonyos/` | 🟡 ArkTS 工程，ASR/TTS + 镜像下载已实装，**本环境无法编译**（缺 DevEco/hvigor），需用户本地或 CI |
| Web / Windows / macOS / Linux | `web/` `windows/` … | 非目标（脚手架残留） |

## 十、已知技术债

| # | 项 | 影响 | 处置 |
|---|---|---|---|
| 1 | `PROJECT_SUMMARY.md` 停留在 2026-08-21（写 DB v5、模块「待开始」） | 文档误导 | 需重写或标记废弃 |
| 2 | `docs/build_release_guide.md` 头部仍写 v0.1.0+1 | 误导发版 | 改为引用 pubspec 当前值 |
| 3 | 付费语音包（male-magnetic / lively-girl）仅 GitHub 直链，**大陆可能下不了** | 付费功能不可用 | 需 Gitee token 补境内分片镜像 |
| 4 | CI 无 Android 构建 + 质量 gate job；OHOS workflow 仅手动触发 | 回归靠本地 | P5 阶段补 |
| 5 | 商店截图为程序绘制设计稿 | 正式轨道素材不合格 | P5 真机截图后替换 |
| 6 | `test/` 有 1 个既有失败（日期用例「夏季不推荐羽绒服」） | 遮住真回归 | P5 修复或明确挂账 |

## 十一、变更记录

| 日期 | 版本 | 说明 |
|---|---|---|
| 2026-09-21 | v1.0 | 回溯补建，固化 1.1.1+2 架构基线 |
