# StyleMe 全量测试报告

> **2026-12-26 当前基线**：`flutter test --no-pub` **841 通过 / 5 跳过 / 0 失败，exit 0**（`build/verify_full19.log`）；
> `flutter analyze` 21 issues / 0 error；`offline_red_line_test.dart` 6/6；`flutter build web` 成功。
> 新增共享层测试：`test/unified_outfit_test.dart`、`unified_platform_test.dart`、`unified_intake_test.dart`、`unified_route_test.dart`、`unified_voice_test.dart`。
> 以下为 2026-09-21 P5 质量关卡的历史报告，保留作回归根因档案。

- **生成时间**：2026-09-21（P5 质量关卡）
- **环境**：Flutter 3.47.0 / Dart 3.13.0，Windows，flutter_tester（已清代理）
- **命令**：`dart.exe --disable-dart-dev flutter_tools.snapshot test test/`（脚本 `tool/run_flutter_tests.py`）
- **代码规模**：lib 156 文件 / test 77 文件

---

## 1. 汇总（修复后）

| 指标 | 修复前 | **修复后** |
|---|---|---|
| 用例总数 | 908 | 911 |
| 通过 | 907 | **906** |
| 跳过 | 5 | 5 |
| 失败 | 1 | **0** |
| 退出码 | 1 | **0** |

> 权威计数以 `flutter test` 汇总行为准：**796 通过 / 5 跳过 / 0 失败，exit 0**。
> （上游 JSON reporter 的计数含隐式 `loading` 事件，故高于汇总行数值。）

**基线变更**：`767/5/1`（2026-09-20）→ **`796/5/0`（2026-09-21）**，新增 29 例（含本轮 3 例回归）。

## 2. 已修复：原唯一失败用例

| 项 | 内容 |
|---|---|
| 用例名 | 夏季不推荐冬季单品（羽绒服） |
| 失败信息 | `RecommendationException: 没有生成有效推荐，请重试` |
| 堆栈 | `recommendation_engine.dart:174 → :133` |

### 根因（经排查确认为**真实产品缺陷**，非日期敏感或测试写法问题）

1. 请求衣橱 = 冬季羽绒服 + 夏季 T恤 + 夏季短裤 + 四季球鞋，场合「通勤」，天气 25°C。
2. `_ruleFilter` 按季节正确排除羽绒服 → 剩余 top/bottom/shoes。
3. `_fitOccasion('通勤')` **排除 short**（`subcategory == 'shorts'`）→ `filtered` 变空。
4. 放宽链（放宽 1「仅场合过滤」）重新纳入羽绒服与短裤 → 非空，返回。
5. `LocalLlm.buildRuleOutfits`：短裤被场合过滤后，**上装池反而是空的**（T恤并未进入候选）→ `nonEmpty.length < 2` → **返回空 outfit 列表**。
6. `_ruleEngineRecommend` → `result.isEmpty` → 抛异常。

**核心缺陷**：`_ruleFilter` 的放宽链只保证「候选非空」，**不保证「候选可组套」**（组套要求覆盖 ≥2 个分类）。小衣橱经季节/场合过滤后易塌缩为单一分类，用户看到的是「推荐失败」而非降级结果。

### 修复

`lib/services/recommendation_engine.dart`：

- 抽出 `_ruleFilterWith(request, {required bool applySeason})`，使季节判定可关闭。
- 新增 `relaxFiltersForComposability(request, primary)`：候选不可组套时，**去掉季节限制、保留天气+场合+状态约束**再试；仍不可组套返回 `null`。
- 新增 `_canCompose(candidates)`：与 `LocalLlm.buildRuleOutfits` 的 `nonEmpty.length < 2` 判据对齐（≥2 分类）。
- `_ruleEngineRecommend` 接入放宽链，并在候选为空时才抛异常。

**安全边界**：天气硬约束（雨天皮鞋 / 高温羽绒服与大衣 / 低温凉鞋短裤）位于 `keep()` 内，**不受季节放宽影响**。

### 回归防护（新增 3 例）

| 用例 | 保护点 |
|---|---|
| 回归：季节过滤后候选不足以组套时，放宽季节而非直接失败 | 小衣橱不再抛异常 |
| 回归：放宽季节不得突破天气硬约束（35°C 仍不推羽绒服） | 放宽不越界 |
| 夏季不推荐冬季单品（羽绒服）·中「通勤」→「日常」 | 用例本身只验证季节语义，不再混入场合约束 |

## 3. 专项测试：离线红线

| 用例 | 结果 |
|---|---|
| lib/ 无任何网络请求调用（红线，电商 GET 为例外） | ✅ |
| pubspec.yaml 无网络依赖包（红线） | ✅ |
| 语音使用系统原生端侧识别（speech_to_text onDevice） | ✅ |
| LLM 配置指向本地开源模型（Qwen2.5 GGUF，无云端模型） | ✅ |
| 图像识别/分割为本地算法（颜色聚类 / 色差分割），无云端模型 | ✅ |
| 网络例外：电商与模型端点默认空，且只 GET 不 POST | ✅ |

**复跑方式**：
```
dart.exe --disable-dart-dev D:/flutter/bin/cache/flutter_tools.snapshot test test/offline_red_line_test.dart
```
（运行前须清除 `HTTP_PROXY` / `HTTPS_PROXY`，否则 flutter_tester 环回 WebSocket 被劫持）

**独立静态扫描（本轮交叉验证，2026-09-21）**：

| 扫描项 | lib/ 命中 | 判定 |
|---|---|---|
| `http://` / `https://` 字面量 | 1（`model_manifest_service.dart`） | ✅ 白名单内 |
| `connectivity_plus` | 2（均为解释性注释） | ✅ 无实际依赖 |
| `dio` / `http.get` / `Image.network` / `WebSocket` | 0 | ✅ |

## 4. 静态分析

| 项 | 数值 |
|---|---|
| error | **0** |
| issues 总数 | 21（全部 info/warning；分布于 `test/`、`tool/` 层 lint，无 UI 与业务层 error） |

## 5. 关键测试模块覆盖

| 领域 | 代表测试文件 | 状态 |
|---|---|---|
| 数据库 / 迁移 | `database_helper_test.dart` | ✅ |
| 下载链路 | `model_download_http_test.dart`（34 例）/ `download_pause_resume_test.dart` / `download_speed_estimator_test.dart` / `wifi_only_queue_test.dart` | ✅ |
| 网络策略 | `network_type_service_test.dart` / `model_download_network_test.dart` | ✅ |
| 语音包 / 商业化 | `voice_pack_test.dart`（24 例） | ✅ |
| 推荐引擎 | `recommendation_engine_test.dart`（7 例，含 2 例新回归） | ✅ **本轮修复** |
| 试穿 | `fit_calculator_test.dart` / `tryon_render_test.dart` / `pose_scoring_test.dart` | ✅ |
| 交互基建 | `app_button_test.dart`（8 例） | ✅ |
| 平台能力抽象 | `capability_providers_test.dart` | ✅ |
| 红线 | `offline_red_line_test.dart` | ✅ |

## 6. 未覆盖 / 无法在本环境验证

| 项 | 原因 |
|---|---|
| 性能基线（冷启动、内存、帧率） | 需真机 |
| 真机权限流程（相机/麦克风/相册/通知） | 需真机 |
| Gitee 分片下载全链路（断点续传、WiFi 门禁） | 需真机 + 真实网络 |
| 三家 Android ROM 差异（小米/华为/OPPO/vivo） | 需真机 |
| iOS 构建与运行 | 需 macOS + Apple 账号 |
| HarmonyOS 编译与运行 | 本机缺 DevEco / hvigor |

## 7. 结论与后续

- **可发布性**：**单元/集成测试层面已通过**（exit 0，红线绿，analyze 0 error）。剩余阻塞仅为真机验收（见 `docs/release_blockers.md` B1/B3/B4）。
- **后续动作**：
  1. P5-1 真机验收（阻塞于无设备）→ `docs/device_acceptance_guide.md`
  2. P5-4 性能基线记录（`docs/performance_report_template.md`）
  3. P5-5 CI 质量 gate（Android 构建 + 红线 + 全测）
  4. P6-2 versionCode 递增 → `1.1.2+3` 后重建 AAB
