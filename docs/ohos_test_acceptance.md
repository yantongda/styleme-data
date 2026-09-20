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
| ArkTS 结构校验复跑（2026-09-20） | ✅ 35 文件全绿（`python tool/check_arkts_structure.py`） |
| 清单对齐预检（2026-09-20） | ✅ `python tool/check_ohos_manifest.py` **35 检查 0 FAIL / 5 WARN**（WARN 为已知折中与真机验证点，逐条见 §7） |

## 1. 前置条件

- DevEco Studio 5.x（API 12+，HarmonyOS NEXT）。
- 真机（推荐，验证模型下载链路需要网络切换）或 Emulator。
- 工程：`harmonyos/`（bundleName `com.styleme.app`）。

## 1.5 DevEco 首次打开：常见坑位与处理（按发生顺序）

1. **信任并打开工程** → 底部自动 hvigor Sync（= `ohpm install`）。Sync 失败先查两处：
   - `harmonyos/.ohpmrc` 的 registry 应为 `https://ohpm.openharmony.cn/ohpm/`（华为中心仓）；
   - 依赖版本：根 `oh-package.json5` 的 `@ohos/hypium 1.0.19` + `@ohos/hamock 1.0.0`；
     `entry/oh-package.json5` 的 `sherpa_onnx 1.13.3`（**1.13.8 在 ohpm 不存在**，写了必失败）。
   网络抖动可在终端重跑 `ohpm install --all`；`oh_modules/` 不进 git，新机器需重新拉取。
2. **hvigor 版本冲突弹窗**（工程锁版本 ≠ IDE 内置）：选「Use recommended hvigor」以 IDE 为准。
3. **SDK 缺失**：首次启动在 SDK Manager 装 API 12+；默认落位 `%LOCALAPPDATA%\Huawei\Sdk`
   （`harmonyos/build_hap.bat` 会自动探测该位置，命令行出包无需手配 `DEVECO_SDK_HOME`）。
4. **签名（真机运行的前置）**：File → Project Structure → Signing Configs → 勾选
   「Automatically generate signature」，用已登录的华为账号完成自动签名。
   未签名 HAP 装不上真机；`build-profile.json5` 的 signingConfigs 生成后命令行出包同样受益。
5. **「重写 TestRunner」提示**：以 DevEco 向导产物为准；恢复时保持
   `List.test.ets` 聚合与各 `describe` 名不变（§3 的 `-s class` 过滤依赖这些名字）。
6. 打开后可直接双击 `harmonyos/build_hap.bat`（或 `check_deveco.bat`）做无 GUI 冒烟：
   脚本自动定位 hvigorw.js / SDK，产物 `entry/build/default/outputs/default/entry-default-signed.hap`。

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

### 6.1 2026-09-20 公开源可达性实测（结论：**无法仅凭公开源激活 CI**）

本机 HTTP HEAD 探测结果（代理 `127.0.0.1:1433` 出口）：

| 候选源 | 结果 | 说明 |
|---|---|---|
| `repo.huaweicloud.com/harmonyos/sdk/` | 200 但内容不符 | 目录仅 `SDK_2.1.1.22.rar`(+`.sha256`)，为 **OpenHarmony 2.x 老包**，无 HarmonyOS API 12 commandline-tools |
| `repo.huaweicloud.com/harmonyos/develop_tools/` | 200 但内容不符 | 仅 bpftool / pahole / `hapsigntoolv2.jar` 等零散工具，无 `sdkmanager` |
| `repo.huaweicloud.com/openharmony/` | 200（非 OHOS 侧工具链） | 与 HarmonyOS SDK(API 12) 不同产物 |
| `mirrors.aliyun.com/openharmony/` | **404** | 路径已失效 |
| `developer.huawei.com/consumer/cn/deveco-studio/` | **403** | 下载页对脚本 UA 拒绝，需在浏览器里人工确认真实下载链接 |

**处置建议（按优先级）**

1. **推荐维持在本地 DevEco + 手动触发**：本沙盒无 DevEco/hvigor/API 12 SDK，且无公开可用工具链源，强行造 CI 收益低、维护成本高；
2. 若确实要 CI：请在浏览器打开华为开发者下载页，复制**带鉴权/带版本号的真实直链**（通常是 `contentcenter-drcn.digitalcloudapi.cn` 之类域名，且有有效期），贴回 workflow Setup 步骤。注意这类直链常带时效，需在 workflow 注释里写明「过期后重新抓取」。

## 7. 联调预检结果与已知宽松点（2026-09-20，`tool/check_ohos_manifest.py`）

静态预检 **35 项：0 FAIL / 5 WARN**。两侧清单（OHOS zip 变体 / Flutter tar.bz2）分片和、
md5 格式、URL 基址（Gitee models-v1）、分片序号连续性、跨侧分片数（tts 5 / asr 3）全部一致。

### 已知宽松点（WARN，均有意为之或待真机验证，非阻塞）

| # | 项 | 说明 | 处置 |
|---|---|---|---|
| 1-3 | 三个可下载语音包 `md5` 为空 | 多源归档 md5 不一致（Gitee 重打包 ≠ GitHub 原文件）的折中：`ModelDownloadService` 仅在 md5 非空时校验（L235/L566），空 = 跳过校验，损坏由解压失败兜底 | 保持；若日后固定单一来源可回填 |
| 4-5 | `male-magnetic` / `lively-girl` 仅 GitHub 直链、无境内分片 | 大陆网络可达性存疑（**付费包买后可能下不了**） | **真机重点验证**；需境内镜像时用 `tool/publish_model_mirror.py` 现成流程重打包上传（§5 同款分片方案）→ 见 §7.1 |

### 7.1 付费语音包补境内镜像：可行性已确认（数据源层面 ✅，缺 Gitee token）

2026-09-20 对两个付费包的 GitHub 直链做了 HTTP HEAD 实测，**字节数与 `assets/models/manifest.json` 的 `size_bytes` 逐字节一致**：

| 语音包 | manifest `size_bytes` | 实测 `Content-Length` | 结论 |
|---|---|---|---|
| `male-magnetic`（`vits-zh-hf-fanchen-wnj.tar.bz2`） | 119,159,130 | **119,159,130** | ✅ 一致 |
| `lively-girl`（`vits-zh-hf-fanchen-C.tar.bz2`） | 119,326,431 | **119,326,431** | ✅ 一致 |

（对照基准：Gitee models-v1 现有分片 `Content-Length=27,262,976`，CDN 正常。）

即「源归档可完整拉取」这一前置条件成立，剩下的只是把它切片并推到 Gitee。拿到 token 后一键执行：

```bat
set GITEE_TOKEN=<你的令牌>
python tool/publish_model_mirror.py ^
  --token %%GITEE_TOKEN%% --repo yan-tongda/styleme-models --tag models-v1 ^
  --archive <本地路径>\vits-zh-hf-fanchen-wnj.tar.bz2 ^
  --archive <本地路径>\vits-zh-hf-fanchen-C.tar.bz2
```

脚本会自动完成：26MB 分片（Gitee 附件 ≤100MB 且 CDN 忽略 Range → 必须分片）、跳过已存在且大小一致的分片、
按**数字 release id** 调 `POST /repos/.../releases/{id}/attach_files` 上传、`--delete-stale` 清理旧附件。
Windows schannel 报 `CRYPT_E_REVOCATION_OFFLINE` 时加 `--ssl-no-revoke`（脚本已内置处理）。

上传完成后需回填两处：

1. `assets/models/manifest.json` 两个包的 `download_parts` / `part_sizes`，并把 `size_bytes` 改为**分片和**（口径见 §7 修复记录）；
2. `harmonyos/entry/src/main/resources/rawfile/models_manifest.json`（ArkTS 侧字段名是 `parts` 而非 `download_parts`）。

改完跑 `python tool/check_ohos_manifest.py`（应 0 FAIL）+ `flutter test test/voice_pack_test.dart`（应 24/24）。

> **本机无 Gitee token**：`publish_model_mirror.py` 的 `--token` 必填，本机环境变量与配置里均未存令牌，
> 需用户提供只读以上权限的私人令牌后本步骤方可执行。

### 本轮修复记录

- `builtin-female.size_bytes` 118810709 → **118840292**（对齐「有分片的包 size_bytes = 分片和」口径；
  旧值是 GitHub 直链文件字节，口径混用）。修后 `voice_pack_test.dart` **24/24 全过**。

## 8. ArkTS ↔ Dart 实现对照（排查「两侧行为不一致」用）

| 能力 | Flutter 侧 | OHOS 侧 | 一致性口径 |
|---|---|---|---|
| 清单来源 | `assets/models/manifest.json` | `rawfile/models_manifest.json` + 代码内兜底清单 | OHOS 是 **zip 变体**（md5 9da2a217/f217a928），勿与 tar.bz2 值（e3c2351c/2f038409）混用 |
| 清单解析 | `model_manifest_service.dart` | `ModelMirrorService.parseEntries` | 字段名：Dart `download_parts`/`part_sizes`；OHOS `parts`/`part_sizes` |
| 分片下载 | `ModelDownloadService.downloadParts` | `ModelMirrorService.downloadParts` | 已完成分片按 part_sizes 跳过；增量落盘；**不发 Range**（Gitee CDN 忽略） |
| MD5 | `crypto` 包流式 | `cryptoFramework.createMd('MD5')` | 拼接后归档级校验；`.merged` 先校验后 rename |
| 解压 | tar.bz2 | `@ohos.zlib.decompressFile`（仅 zip） | 同一发行版两种格式变体并列 |
| ASR 文件名规范化 | `normalizeAsrFileName` | `ModelMirrorService.canonicalAsrName` | `encoder-epoch-99-avg-1.onnx`→`encoder.onnx`；跳过 `.int8`（优先 fp32） |
| PCM 归一化 | —（端侧采集即 float） | `int16ToFloat32` | 16-bit / 32768 |
| TTS 引擎 | `PiperTtsService` | `SherpaTtsService`（`configCtor` 反射注册，f95a1ce 修复） | har 导出以 `oh_modules/.ohpm/sherpa_onnx*` 的 .d.ts 为准（§4） |
| ASR 回退 | — | `SherpaAsrService` 失败 → 系统 CoreSpeechKit | `loadModel`/`startListening` 返回 false 即回退 |

## 9. 联调结果回填表（DevEco 侧执行后填写）

| # | 验收项 | 预期 | 实际（✅/❌ + 备注） |
|---|---|---|---|
| 1 | §4 API 核验：`OnlineRecognizer*` / `OfflineTts` / `zlib` / `requestInStream` / `createMd` | 编译通过（不匹配会在 ohosTest 编译期暴露） |  |
| 2 | §2 GUI 或 §3 命令行跑 ohosTest | 31 passed / 0 failed |  |
| 3 | §5 TTS 镜像下载（117MB / 5 分片） | 分片跳过续传 + MD5 过 + 播报可用 |  |
| 4 | §5 ASR 镜像下载（72MB / 3 分片） | 四文件规范化齐备 + 识别可用 |  |
| 5 | 断网/杀进程恢复 | 已完成分片不重下 |  |
| 6 | ASR 模型目录删除 | 回退系统 CoreSpeechKit |  |
| 7 | 语音包 male/lively GitHub 直链（若真机在国内网络） | 记录可达性结果（预期可能失败） |  |
