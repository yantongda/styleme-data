# StyleMe 项目总结

> 端侧 AI 穿搭助手 · Flutter 3.47 / Dart 3.13 · **更新于 2026-12-26**
> 当前版本：**v1.1.2+3** ｜ 测试基线：**850 通过 / 5 跳过 / 0 失败**

## 权威文档索引

本文件只是「入口导航」。具体内容以 `docs/` 为准，避免两处维护互相矛盾：

| 主题 | 权威文档 |
|---|---|
| 需求基线（功能清单 + 验收标准 + 非目标） | `docs/PRD.md` |
| 架构分层、依赖规则、数据与网络边界 | `docs/architecture.md` |
| 测试报告与未覆盖项 | `docs/test_report.md` |
| 真机验收步骤（P5 卡点） | `docs/device_acceptance_guide.md` |
| 发布阻塞清单与轨道策略 | `docs/release_blockers.md` |
| 国内商店上架材料清单 | `docs/domestic_store_submission.md` |
| 打包发布构建指南 | `docs/build_release_guide.md` |
| 模型镜像与下载可靠性 | `docs/model_mirror.md` |
| UI 极简体系 | `docs/ui_polish_summary.md` |
| 按钮/交互统一体系 | `docs/button_interaction_fix.md` |
| 网状关联拓扑（穷尽） | `docs/topology.md` / `topology_core.mmd` / `topology_full.mmd` |
| 新主链路真机验收清单 | `docs/device_acceptance_v2.md` |

## 一、产品定位

面向 **50–00 年代居家带娃女性**的端侧 AI 穿搭参谋：
**让她一眼看清自己已有多少衣服、还能怎么穿，由她自己点头**（AI 参谋，不替她做主）。
主交互是端侧自然聊天（打字 + 语音输入 + 语音播报），输出是「中心人形轮廓 + 周边按身体锚点排布的授权单品图 + 右上角小数字（衣橱里有几件）+ 底部换一套/OK」；
拍照建档自动识主色、大类轻确认，不填表。
**一套产品与一套代码架构**：手机 / 桌面 / 网页共用同一 `ContourStage`，未来镜端只替换中心区域为真人实时镜像，其余全复用；推理后端按设备能力在 T0 端侧 LLM / T1 轻量 / T2 可选云端辅助 / T3 规则安全网之间无感升降级，核心在端侧。

## 二、技术栈（当前实际）

| 维度 | 选型 |
|---|---|
| 框架 | Flutter 3.47.0 + Dart 3.13.0 |
| 状态管理 | Riverpod 2.6.1 |
| 路由 | go_router 13.2.5 |
| 数据库 | sqflite + SQLCipher（**`kDatabaseVersion = 18`**，含 `conversation_history` 迁移） |
| 本地 LLM | 规则推理（`Isolate.run`）+ 预留 GGUF 通道 |
| 视觉 | 纯 Dart 算法（颜色聚类 / 背景分割）+ 本地 ONNX 模型 |
| 语音 | sherpa-onnx（ASR + TTS，全本地）；系统 TTS/ASR 兜底 |
| 个性化 | 纯 Dart MLP（Isolate 训练，数据不出设备） |
| UI | Material 3；自定义极简体系（`docs/ui_polish_summary.md`） |
| 全端共享层 | `lib/core/unified/` + `lib/widgets/unified/`（条件导入隔离 IO/Web，无原生插件依赖） |

## 三、隐私红线（已落地）

- `lib/` 零 URL 字面量（白名单仅 5 文件：product_catalog / ecommerce_analytics /
  model_download / model_manifest / trend_download）；URL 只进 `assets/`。
- 禁用 `connectivity_plus`（自研 `styleme.network`）。
- 用户照片、衣橱图、身体数据仅存 APP 沙盒；数据库 SQLCipher 加密。
- 无账号体系、无埋点/统计 SDK、无设备唯一标识采集。
- 网络仅允许：模型文件下载、趋势包 CDN、电商 GET（均可关闭）。
- 门禁：`test/offline_red_line_test.dart` 独立 gate（6/6 绿）。

## 四、已完成模块

衣橱管理、推荐引擎（规则 + LLM 双路径 + 组套放宽）、试穿与 AI 试穿图、试衣镜桥、
护理知识与语音、美妆、趋势（默认关）、语音包与商业化（付费包 + 兑换码）、
位置指引图片化、端侧个性化微调、低端设备降级、多端打包（Android / iOS / OHOS）。

完整清单见 `docs/PRD.md`。

## 五、当前阶段与卡点

处于 **P5 质量关卡 → P6 上架发布** 交界（最后功能提交 `649b26d`，2026-10-01）：

- ✅ P0–P4 已完成；单元测试与静态分析全绿。
- ❌ **P5-1 真机验收未执行**（唯一硬阻塞，需用户设备）。
- ⏳ P6：versionCode 已升至 `1.1.2+3`；商店截图待真机替换；本机无法访问 Play Console（B8），需用户手动上传。
- ⚠️ 华为 Pura 70 Pro+（HarmonyOS 4.x）ROM 屏蔽 ADB（B9），真机验收改走 MTP 侧载 `build/apk_fixed/StyleMe-1.1.2-universal-r18.apk`。
- ⚠️ 本地 `master` 领先 `origin/master` 16 个提交，尚未推送。

详见 `docs/release_blockers.md`。

## 六、质量指标（2026-12-26 实测）

- **测试**：850 通过 / 5 跳过 / 0 失败（`flutter test --no-pub`，2026-12-26 实测，含大字体 1.3x/1.5x/2.0x 布局回归）。
- **静态检查**：`flutter analyze` 0 error（0 issues，与 CI 门禁基线一致）。
- **红线**：`offline_red_line_test.dart` 6/6。
- **CI 门禁**：`.github/workflows/quality-gate.yml`（analyze / red-line / test / build-web）已在 GitHub 镜像 `yantongda/styleme` **4/4 全绿**；Android 出包由本机 `tool/build_aab.py` + `verify_apk.py` 把关（免费 runner 无法完成含 llama.cpp/sherpa-onnx 原生库的 debug APK）；Gitee 主仓需另开 Gitee Go。
- **最新侧载包**：`build/apk_fixed/StyleMe-1.1.2-universal-r20.apk`（158.70 MB，`verify_apk.py` PASS）。
- **Web 构建**：`flutter build web --no-pub` 成功；穷尽拓扑 190 节点 / 484 边。

## 七、改动记录

历史逐日工作记录在 `.workbuddy/memory/YYYY-MM-DD.md`。

> ⚠️ 本文件早期版本（2026-08-21）停留在 DB v5、174 项测试、单端 Android/iOS，
> 已全部过时，勿据其判断现状。
