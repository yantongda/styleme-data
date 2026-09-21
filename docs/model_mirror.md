# StyleMe 模型国内镜像（Gitee）

> 目的：让端侧模型的下载在中国大陆网络下**真正可用**。上游 sherpa-onnx 的
> 模型只发布在 GitHub Releases，而 github.com 在大陆不可达，公共 gh-proxy 代理
> 实测极不稳定（0.07 MB/s 或 TLS 证书错误），因此自建 Gitee 镜像。

## 1. 镜像位置

- 仓库：<https://gitee.com/yan-tongda/styleme-models>（**公开**，App 匿名 GET）
- 发行版：`models-v1`
- 下载基址：`https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/`

| 模型 | 归档 | 原始大小 | 分片 | MD5 |
|---|---|---|---|---|
| ASR（流式 Zipformer zh 14M） | `sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23.tar.bz2` | 73,748,274 B | 3 片（26/26/18.33 MB） | `2f03840950c3d1aa859e3b21ade3441b` |
| TTS（VITS zh-ll） | `sherpa-onnx-vits-zh-ll.tar.bz2` | 118,840,292 B | 5 片（26×4 + 9.33 MB） | `e3c2351c7befe20e2050445bfc94c74f` |
| 语音包 `male-magnetic`（付费） | `vits-zh-hf-fanchen-wnj.tar.bz2` | 119,159,130 B | 5 片（26×4 + 9.64 MB） | `796fea9d738d65ea99e1ac99471dca5c` |
| 语音包 `lively-girl`（赞助免费） | `vits-zh-hf-fanchen-C.tar.bz2` | 119,326,431 B | 5 片（26×4 + 9.80 MB） | `2629ec8197d4d2c560e2596517a19880` |

清单（`assets/models/manifest.json`）中各项的 `download_parts` / `part_sizes` /
`size_bytes` / `md5` 即对应上表；`download_urls` 保留 GitHub 直链作为**境外**备用源。

## 2. 为什么必须「分片」

两个都是实测出来的硬约束：

1. **Gitee 单文件上限 100MB**。113.33MB 的 TTS 归档被直接拒绝：
   `{"message":"验证失败：文件大小已超出限制：100 MB"}`。
2. **Gitee 发行版附件的 CDN 不支持 Range**：带 `Range: bytes=0-4095` 的请求
   仍然返回 `200` + **完整文件**（实测 73,748,274 B 全量返回）。也就是说，单文件
   内部无法断点续传。

因此把归档切成 ≤26MB 的分片：既绕过 100MB 上限，又把**重试粒度降到单片**——
中断后只重下当前那一片（已完成片会被跳过，不再产生请求）。

## 3. App 侧实现

- `ModelDownloadService.downloadParts()`：按序下载到 `<dest>.part<i>` → 全部完成后
  流式拼接为 `<dest>.part` → MD5（流式校验，避免 GB 级文件读入内存）→ 提升为目标文件
  → 清理分片。
- 依据 `part_sizes` 判定「已完成分片」并在恢复时跳过；暂停保留已完成分片，取消全部清理。
- `ModelDownloadProvider` 无需感知：`downloadAndExtractArchive()` 在
  `ModelInfo.hasParts` 时自动走分片通道，之后照常解压。
- 归档解压仍走原逻辑（ASR 抽取 encoder/decoder/joiner + tokens；TTS 保留目录结构）。

## 4. 发布 / 更新镜像（重新上传）

```bash
# 1) 拿到新归档（例如从 hf-mirror 取原始文件后自行打包，见第 5 节）
# 2) 上传（自动分片 + 打印清单片段）
python tool/publish_model_mirror.py \
  --token <GITEE_TOKEN> \
  --repo yan-tongda/styleme-models --tag models-v1 \
  --archive sherpa-onnx-vits-zh-ll.tar.bz2
# 3) 把打印出的 download_parts / part_sizes / size_bytes / md5 贴回
#    assets/models/manifest.json（或先跑 python 脚本批量改再跑测试）
```

附件管理（清理历史文件 / 查看现状）：

```bash
# 列出附件（含 id；release 对象本身不返回 id）
python tool/publish_model_mirror.py --token <T> --repo yan-tongda/styleme-models \
  --tag models-v1 --list
# 按名称删除历史附件
python tool/publish_model_mirror.py --token <T> --repo yan-tongda/styleme-models \
  --tag models-v1 --delete-stale _probe.txt \
  --delete-stale sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23.tar.bz2
```

> 2026-09-20 已清理：早期上传的探针文件与「单文件 ASR 副本」均已删除，发行版只剩 8 个分片。
> 需要改发行版说明时**必须带上 `tag_name`**，否则 Gitee 会静默忽略 PATCH（返回体看似成功）。
> 权威清单同时写在发行版说明与仓库 README 里，避免有人误用非 `.00N` 文件。

脚本要点（踩过的坑）：
- 上传端点用**数字 release id**：`POST /repos/{owner}/{repo}/releases/{release_id}/attach_files`
  （用 tag 名会 404）。
- Windows 上 curl 必须 `--ssl-no-revoke`，否则 schannel 报
  `CRYPT_E_REVOCATION_OFFLINE`。
- **空仓库不能设为公开**（`空仓库不支持设置为公开仓库`）→ 先建首个提交（可用
  Contents API 写 README），再 `PATCH` 设为 `private=false`。

## 5. 上游归档怎么取（GitHub 不可达时）

hf-mirror 上有同一模型的**原始文件**（非归档），速度 5–13 MB/s：

- ASR：`https://hf-mirror.com/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23/resolve/main/<file>`
  （encoder/decoder/joiner 的 fp32 与 int8 版本 + `tokens.txt`）
- TTS：`https://hf-mirror.com/csukuangfj/sherpa-onnx-vits-zh-ll/resolve/main/<file>`
  （`model.onnx`、`tokens.txt`、`lexicon.txt`、`*.fst`、`dict/**`）

用 `tarfile` 打包为 `tar.bz2`（保持 `dict/` 等子目录结构）后即可上传。注意 TTS 官方
归档还含 `espeak-ng-data`（仅供中英混读），本镜像未包含；中文合成不受影响，
App 侧关键文件校验只要求 `tokens.txt` + `model.onnx`/`vits.onnx`。

### 5.1 付费语音包（fanchen 系列）的取法 —— 2026-09-21 实测

fanchen 系列（`male-magnetic` / `lively-girl`）**不在 hf-mirror 上**，只能从
GitHub Releases 取：`https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/<file>`。

**源可用性串行探测结果**（8 个候选，逐个试，避免并发触发进程被杀）：

| 源 | 结果 |
|---|---|
| `ghproxy.net` | ✅ 可用，0.03–0.10 MB/s（唯一的可用源） |
| `gh-proxy.com` / `ghfast.top` / `hub.gitmirror.com` / `ghproxy.cc` / `moeyy.xyz` 等 | ❌ 超时 / TLS 证书错误 / 403 |

0.03 MB/s 意味着 119MB 需 40+ 分钟 —— **必须支持断点重试**，不能靠单次长连接赌运气。

**两条硬教训（都是「长度对 ≠ 内容对」的变体）**：

1. **单发下载会静默截断**。响应头声明 `Content-Length: 119159130`，实际在 ~9MB 处
   静默关闭连接，而 `urllib` **不抛任何异常**。→ 下载完必须比对实际字节数，
   且**不能单发**，要分片（26MB）+ 逐片长度断言 + 重试。
2. **并发写污染（最隐蔽）**。两个进程同时写同一输出文件，各自从「已有字节数」续传，
   结果是**文件达到 119,159,130 字节、长度完全正确，内容却是交错垃圾**。
   → 长度正确**不是**完成信号。对策：
   - 输出文件加 `O_CREAT|O_EXCL` 锁，让「两进程写同一文件」这一状态**不可表示**；
   - 每次写入后断言 `os.path.getsize(out) == done`，漂移立刻报错退出。

**工具入口**：

```bash
# 单文件健壮下载（分片 + 续传 + 文件锁 + 漂移检测 + MD5）
python tool/robust_fetch.py --url <url> --out <path> --expect-bytes <n> --md5 <hex>

# 两个付费包顺序编排（单进程，日志写 build/fetch_<name>.log）
python tool/fetch_premium_voice_packs.py
```

**端到端验证结果（2026-09-21）**：从 Gitee 匿名下载 10 个分片 → 拼接 → MD5 双包
均 OK，速度 **~1.95 MB/s**（比 GitHub 代理快约 65 倍）；`tarfile.open(p,'r:bz2')`
解析两包各 23 个成员（含 `dict/` 子目录）全部正常。

## 6. HarmonyOS（OHOS）侧

### 6.1 为什么 OHOS 需要单独的 zip 变体

`@ohos.zlib.decompressFile` **只接受 `.zip`**（`inFile` 扩展名必须是 `.zip`，`outFile` 必须是已存在
目录；tar / tar.bz2 / gzip 一律不支持）。Flutter 侧用的 `.tar.bz2` 分片在 OHOS 上无法解压，
因此在同一发行版里**并列发布 zip 变体**（内容相同，仅打包格式不同）：

| 条目 | 文件 | 总字节 | MD5 | 分片 |
|---|---|---|---|---|
| TTS（OHOS 用） | `sherpa-onnx-vits-zh-ll-ohos.zip` | 117,134,735 | `9da2a21743634af0fc616d2fa3524d47` | 5 片（26×4 + 7.71MB） |
| ASR（OHOS 用） | `sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23-ohos.zip` | 72,116,543 | `f217a928ec3f208f159457108cef8045` | 3 片（26/26/16.78MB） |

清单位置：`harmonyos/entry/src/main/resources/rawfile/models_manifest.json`
（ArkTS 侧 `ModelMirrorService` 读取；rawfile 缺失时用内置兜底清单，仍可下载 TTS）。

> 两个变体都在同一发行版里：Flutter 侧用 `.tar.bz2` 分片（`.001/.002/...`），
> OHOS 侧用 `-ohos.zip` 分片。`tool/publish_model_mirror.py` 负责分片 + 上传。

### 6.2 ArkTS 实现

| 位置 | 职责 |
|---|---|
| `service/ModelMirrorService.ets` | 清单解析（`parseEntries`）、待下分片规划（`planParts`）、分片下载（`downloadParts`）、分片拼接、流式 MD5、十六进制转换 |
| `service/ModelService.ets` | `unzip`（共用）；`installZip`（TTS：解压 → 定位含 `model.onnx` 的目录 → rename 落盘）、`installAsrZip`（ASR：解压 → **文件名规范化** 为 encoder/decoder/joiner/tokens → 四文件齐备才算成功）、`downloadTtsModelFromMirror` / `downloadAsrModelFromMirror`、`mirrorTtsInfo` / `mirrorAsrInfo` |
| `service/SherpaAsrService.ets` | 流式识别：注入 `OnlineRecognizer`/`OnlineRecognizerConfig`；`buildAsrConfigForDir`（16k/80 维、greedy、端点检测）；`loadModel`（校验四文件）；`startListening`（AudioCapturer 16k 单声道 S16LE → Float32 → acceptWaveform → decode → 增量文本）；`stopListening` / `unload` |
| `pages/Settings.ets` | TTS 与 ASR 各自一节：「国内镜像下载」按钮 + 线性进度 + 状态行 |
| `entryability/EntryAbility.ets` | 动态 `import('sherpa_onnx')` 注册 TTS **与** ASR 构造器（ASR 导出名缺失则跳过、继续走系统识别），并启动时尝试自动加载已落盘的模型 |

三条与平台约束对应的实现决定：

1. **增量落盘**：`dataReceive` 里直接 `writeSync` 到 fd，**不在内存累积分片**。
   旧实现把所有 `ArrayBuffer` 收进数组再整体拼一份，占内存约为文件大小的 2 倍
   （110MB 模型 → 220MB+），低端机必然 OOM。
2. **不发 Range**：Gitee 附件 CDN 忽略 Range（带 Range 仍 200 全量），若按「续传」追加会写入
   重复数据导致分片损坏。因此**未完成分片整片重下**（≤26MB），已完成分片按 `part_sizes`
   跳过、不再发请求。
3. **流式 MD5**：`cryptoFramework.createMd('MD5')` 分块 `update`，避免整包读入内存。
   校验不过则丢弃合并产物，**保留分片**供重试。
4. **ASR 安装要改写文件名**：上游归档用训练期命名（`encoder-epoch-99-avg-1.onnx` 等），
   安装时按 `ModelMirrorService.canonicalAsrName` 统一成 `encoder.onnx` / `decoder.onnx` /
   `joiner.onnx` / `tokens.txt`（**跳过 `.int8.onnx`，优先 fp32**，与 Dart 侧
   `normalizeAsrFileName` 同口径），让识别器路径固定、不耦合上游命名。
5. **麦克风 PCM 转换**：AudioCapturer 用 `SAMPLE_FORMAT_S16LE`，需经
   `int16ToFloat32`（小端、`/32768`）才能喂给 `acceptWaveform`；该函数是纯函数并有单测。
6. **优雅回退**：模型未下载 / 原生模块未注入（`OnlineRecognizer` 导出名缺失）/ 麦克风失败时，
   `startListening` 一律返回 false，调用方继续用系统 CoreSpeechKit（`VoiceService`），行为与现状一致。

### 6.3 验证现状

- ✅ **纯逻辑**：`parseEntries` / `planParts` / `toHex` 已用 Node 逐条跑通（与 ArkTS 同名函数逐行对应），
  覆盖「已完成分片跳过」「大小不符视为未完成」「坏 JSON 返回空数组」。
- ✅ **镜像产物**：从 Gitee 真下 5 片 → 拼接 → MD5 == 清单声明 → 解压出 `model.onnx` / `tokens.txt` /
  `lexicon.txt` / `dict/jieba.dict.utf8`。
- ✅ **ASR 同样验证**：Node 跑 `canonicalAsrName` / `int16ToFloat32` 断言全过；从 Gitee 真下 3 片 →
  拼接 → MD5 与清单一致 → 按规范化规则能从 zip 凑齐 `encoder.onnx`/`decoder.onnx`/
  `joiner.onnx`/`tokens.txt`（即 `installAsrZip` 会成功）。
- ✅ **ArkTS 结构校验**：本仓库无 TS 编译器，用自研状态机词法器（跳过注释/字符串/模板）检查
  `main` + `ohosTest` 共 **35 个 .ets**：括号全部平衡、无未闭合构造。
- ✅ **ohosTest 脚手架已补齐**：`ohosTest/module.json5`、`testability/TestAbility.ets`、
  `testability/pages/Index.ets`、`testrunner/OpenHarmonyTestRunner.ets`、
  `resources/**`，且 `entry/build-profile.json5` 已声明 `ohosTest` 目标；
  测试用例在 `ets/test/`，聚合入口 `List.test.ets`；依赖 `@ohos/hypium 1.0.19` +
  `@ohos/hamock 1.0.0`（根 `oh-package.json5`，已在 ohpm 中心仓核实存在）。
- ⚠️ **ArkTS 代码仍未经过编译/真机运行**：本环境无 DevEco / hvigor / API 12 SDK（华为站点被封）。
  首次在 DevEco 打开时若向导提示重写 TestRunner，以向导产物为准（结构等价）；
  `OnlineRecognizer*` 的导出名与 `modelConfig.transducer.*` 字段以实际安装的
  `sherpa_onnx` 版本（oh-package.json5 pin 1.13.3）声明为准，如有差异只需调整
  `buildAsrConfigForDir`/注册处各一处。

### 6.4 重新打包 OHOS zip 变体（需要时）

```bash
# 1) 从 hf-mirror 取原始文件（见 §5），放到 <dir>/
# 2) 打包 zip（保持 dict/ 等子目录结构）
#    python -c "import zipfile,os; ..." 或直接压缩目录
# 3) 分片 + 上传（脚本会把每片作为发行版附件上传，并打印清单片段）
python tool/publish_model_mirror.py --token <T> --repo yan-tongda/styleme-models \
  --tag models-v1 --archive sherpa-onnx-vits-zh-ll-ohos.zip
# 4) 把打印出的 parts / part_sizes / size_bytes / md5 贴回
#    harmonyos/entry/src/main/resources/rawfile/models_manifest.json
#    （并同步更新 ModelMirrorService.ets 里的内置兜底清单）
```

## 7. 验证

- 本地确定性测试：`test/model_download_http_test.dart`（分片下载/跳过已完成片/暂停保留）。
- **真实镜像测试**（默认跳过）：

```bash
STYLEME_NET_TEST=1 flutter test test/model_download_network_test.dart --plain-name "真实 Gitee"
```

实测结果（2026-09-20）：ASR 3 片 70.3MB/36s、TTS 5 片 113.3MB/58s，两者 MD5 校验通过，
解压后 ASR 得 4 个关键文件、TTS 得 `model.onnx` + `tokens.txt`，即 App 真实链路全通。

实测结果（2026-09-21，追加镜像后的回归）：全量 `796 通过 / 5 跳过 / 0 失败`
（`build/test_after_mirror.log`）；`tool/check_ohos_manifest.py` **41 checks / 0 FAIL / 1 WARN**；
`test/voice_pack_test.dart` 24/24 通过。付费包境内镜像（分片回填 manifest）无回归。
