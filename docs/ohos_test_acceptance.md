# HarmonyOS 侧 ohosTest 验收指南（用户侧 DevEco 操作）

> 本机沙盒无 DevEco Studio / hvigor / HarmonyOS SDK（API 12），且华为下载站点被防火墙阻断，
> 因此 ohosTest 的**编译与执行验收只能在用户本地 DevEco 或云端 runner 完成**。
> 本文档给出逐步操作、预期结果与核验点。

## 0. 静态验收状态（已在无 SDK 环境完成，无需重做）

| 项 | 状态 |
|---|---|
| ArkTS 结构校验（`python tool/check_arkts_structure.py`） | ✅ 35 文件全绿（含 ohosTest 6 文件） |
| ohosTest 脚手架完整性 | ✅ `module.json5` + `testability/`（TestAbility、pages/Index）+ `testrunner/` + `resources/`（icon/startIcon/color/string/test_pages.json）+ `List.test.ets` 聚合 + `entry/build-profile.json5` 的 `ohosTest` 目标 |
| 测试用例 | ✅ 31 个 `it()`：`ModelMirrorService` 20 个、`SherpaTtsService` 11 个（分 2 个 describe） |
| hypium 依赖 | ✅ `@ohos/hypium 1.0.19`（ohpm 中心仓实存版本） |
| CI（GitHub Actions `build-ohos-hap.yml`） | ⚠️ SDK 安装步骤为占位骨架，已改为**仅手动触发**（避免 push 每次红叉）；激活方法见 §4 |

## 1. 前置条件

- DevEco Studio 5.x（API 12+，HarmonyOS NEXT）。
- 真机（推荐，验证模型下载链路需要网络切换）或 Emulator。
- 工程：`harmonyos/`（bundleName `com.styleme.app`）。

## 2. DevEco GUI 路径（推荐）

1. 打开 `harmonyos/` 工程，等待底部 Sync 完成（自动执行 `ohpm install`；若失败，检查 `oh-package.json5` 中 `@ohos/hypium` 1.0.19 与 `sherpa_onnx` 1.13.3 是否拉取成功）。
2. 菜单 **Build → Build Hap(s)/APP(s) → Build Hap(s)** 先确认主模块可编译（排开代码问题再跑测试）。
3. 运行测试：**右键 `entry/src/ohosTest` 源集 → Run 'ohosTest'**（或顶部运行配置下拉里选 ohosTest）。
4. 观察 Run 窗口输出：预期 **31 passed / 0 failed**：
   - `ModelMirrorService`（20 用例）：清单解析、分片规划、canonicalAsrName 规范化、int16ToFloat32、ASR 清单与配置；
   - `SherpaTtsService`（11 用例，2 组 describe：`SherpaTtsService` / `SherpaTtsService.injected`）：配置构造、注入与鸭子类型兜底路径。

## 3. 命令行路径（备选）

```bash
# 构建测试包
hvigorw --mode module -p module=entry@ohosTest assembleHap
# 产物：entry/build/ohosTest/outputs/entry-ohosTest-signed.hap
hdc install entry-ohosTest-signed.hap

# 全量执行
hdc shell aa test -b com.styleme.app -m entry_test \
  -s unittest /ets/testrunner/OpenHarmonyTestRunner \
  -s timeout 15000

# 只跑某一组（-s class 取 describe 名）
hdc shell aa test -b com.styleme.app -m entry_test \
  -s unittest /ets/testrunner/OpenHarmonyTestRunner \
  -s class ModelMirrorService -s timeout 15000
```

> `-s class` 可用值：`ModelMirrorService`、`canonicalAsrName（ASR 文件名规范化）`、
> `int16ToFloat32（16-bit PCM 归一化）`、`ASR 清单与配置`、`SherpaTtsService`、`SherpaTtsService.injected`。
> 中文 describe 名在 shell 引号内需保持原样；失败时可先只跑英文组验证链路。

## 4. sherpa_onnx 1.13.3 API 核验点（编译期即验证）

首次编译 ohosTest 包时，以下 API 若与实装 har 不符会直接编译失败——这是本验收的核心目的之一：

| 代码位置 | 核验内容 |
|---|---|
| `SherpaAsrService.ets` | `OnlineRecognizer` / `OnlineRecognizerConfig` 构造签名；`buildAsrConfigForDir` 的 16k/80 维/端点检测参数字段名 |
| `SherpaTtsService.ets` | `OfflineTts` 与 `OfflineTtsConfig`；本仓库采用 `configCtor` 反射注册模式（构造器可选注入，未注入时回退鸭子类型纯对象），确认 har 导出与之一致 |
| `ModelMirrorService.ets` | `@ohos.zlib.decompressFile`（仅 zip）、`@ohos.net.http.requestInStream`、`cryptoFramework.createMd('MD5')` |

若出现 API 不匹配：**不要改业务代码迁就测试**，先核对 har 实际导出（`oh_modules/.ohpm/sherpa_onnx*/...` 的 `.d.ts`），再决定改哪侧。

## 5. 真机附加验收（与模型下载链路合并做）

1. 设置页「国内镜像下载」→ TTS（117MB/5 分片）与 ASR（72MB/3 分片）各下一次；
2. 中途断网/杀进程后重进，确认**已完成分片跳过**、未完成片重下、合并后 MD5 校验通过；
3. TTS 安装后播报可用；ASR 安装后（四文件规范化命名）按住说话走 sherpa 识别，
   卸载模型目录后确认回退系统 CoreSpeechKit。

## 6. CI 路径（可选激活）

`.github/workflows/build-ohos-hap.yml` 当前**仅手动触发**，且 Setup 步骤是占位。激活步骤：

1. 在网页上确认一个真实可达的 commandline-tools 下载地址（候选见 workflow 注释：
   华为开发者官方下载页 / `repo.huaweicloud.com/openharmony/` / gitee 源码）；
2. 把下载+解压+`sdkmanager` 安装 HarmonyOS SDK(API 12) 的真实命令填进 Setup 步骤；
3. 恢复 `push` 触发（删去 `workflow_dispatch` 下方注释即可按需加回）；
4. 手动 Run 一次验证，产物为 `styleme-ohos-hap` artifact。

> CI 只能验证**编译**（含 ohosTest 编译）；hypium 执行仍需真机/模拟器（§2/§3）。
