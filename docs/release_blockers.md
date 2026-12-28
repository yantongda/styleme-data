# P6 上架发布 · 发布阻塞清单（Release Blocker）

> 生成：2026-09-21 ｜ 更新：2026-12-25 ｜ 目标版本：**v1.1.2+3**
> 红线：**任何 blocker 未清空，不得上传 Play Console。**

---

## A. 阻塞发布的硬性条件

| # | Blocker | 状态 | 责任方 | 完成判据 |
|---|---|---|---|---|
| B1 | **真机验收未执行** | ⚠️ 受阻 | 用户 | `docs/device_acceptance_guide.md` §1–§6 全过。**adb 通道已确认不可用（见 B9）→ 改走 MTP 侧载** |
| B2 | 测试门禁不绿（日期敏感用例「夏季不推荐羽绒服」） | ✅ 已解决 | Agent | 全量 **850 通过 / 5 跳过 / 0 失败 exit 0**（2026-12-26 实测） |
| B3 | **商店截图仍为程序绘制设计稿** | ❌ 阻塞正式轨道 | 用户 + Agent | `tool/build_store_screenshots.py --check` exit 0 |
| B4 | 付费语音包大陆不可下载（male-magnetic / lively-girl 仅 GitHub 直链） | ✅ 已解决 | Agent | 境内分片镜像已发布 + manifest 已回填 + 端到端 MD5 验证通过（见 §F） |
| B5 | versionCode 未递增 | ✅ 已解决 | Agent | `pubspec.yaml` → **`1.1.2+3`**（2026-09-22）；AAB + 3 个 APK 分包已重建并全项校验 PASS（见 §H） |
| B6 | upload-key.jks 未离线备份确认 | ⚠️ 风险 | 用户 | 用户确认已备份（丢失=永久无法更新） |
| B7 | **APK 冒烟包已产出**（新增） | ✅ 已解决 | Agent | 3 个 ABI 分包全部 PASS（见 §H）；**最新侧载包为通用包 r10**（见 §K） |
| B8 | **本机无法访问 Play Console**（新增） | ❌ 阻塞上传 | 用户 | 需在能访问 Google 的网络下手动上传 AAB（见 §I） |
| B9 | **该设备 ROM 屏蔽 ADB，adb 通道不可用**（新增） | ⛔ 不可解 | — | 见 §J；改用 MTP 侧载验证 |

> **2026-12-25 更新**：在 HEAD `649b26d` 上复测 `flutter analyze --no-pub`（0 error，21 info/warning）与
> `flutter test --no-pub`（822 通过 / 5 跳过 / 0 失败，exit 0），均绿。B2 基线更新为 822。
> 注意：§H 的 3 个 ABI 分包是 2026-09-23 产物，不含 9/23–10/1 的 16 个修复；
> 真机侧载请一律使用 §K 的通用包 r10。

> **2026-09-23 更新**：新增 **B9** —— 实测设备 HUAWEI Pura 70 Pro+（HarmonyOS 4.x）的
> 开发者选项**只有「USB 调试」一项，无「"仅充电"模式下允许 ADB 调试」**，USB 枚举
> 只暴露 HDC 接口 → **adb 无解**；但 **MTP 通道正常**，可直接侧载 apk。
> B1 因此改走 MTP 路径。另已产出**通用包**（含全部 ABI，便于侧载）。

> **2026-09-22 更新**：B2、B4、B5 已清空。剩余硬阻塞仅 **B1（真机验收，需用户设备）**；
> B3 为正式轨道前项；B6 为需用户确认的风险项。

## B. 已完成项（无需再动）

| 项 | 证据 |
|---|---|
| AAB 已构建（上一版） | `build/app/outputs/bundle/release/app-release.aab` **124.33MB**，1.1.1+2，targetSdk 36 |
| 签名正确 | SHA-256 `E2:06:49:E5:...:06:E3:A0:52`，apksigner 验签通过 |
| 包内清单一致 | `assets/models/manifest.json` 与仓库逐字节 MATCH |
| 权限声明完整 | INTERNET + ACCESS_NETWORK_STATE 均在 AAB 内 |
| 隐私政策公网 URL 可用 | `https://gitee.com/yan-tongda/styleme-models/raw/master/privacy_policy.html`（HTTP 200 已验证） |
| 商店图标 / 功能图 | `store_assets/icon_512.png`、`icon_1024.png`、`feature_graphic.png` ✅ |
| 提审资料清单 | `docs/store_submission.md`（权限→数据安全表单、文案、分级、步骤） |
| 红线测试 | `offline_red_line_test.dart` 6/6 通过 |
| **CI 质量门禁** | `.github/workflows/quality-gate.yml`：analyze / red-line / test / build-apk；此前 push 到 master 无任何验证 |
| **推荐引擎组套缺陷修复** | 年龄/换季小衣橱用户点推荐会抛异常；`relaxFiltersForComposability` + 2 条回归用例 |
| **付费语音包境内镜像** | 见 §F |

> 上一版 AAB 内嵌的是旧版 manifest（不含付费包分片）；B5 已清，且 2026-12-25 已按 HEAD 重建 AAB（见 §K）。

---

## G. 出包环境避坑（2026-09-22 实测）

| 现象 | 根因 | 处置 |
|---|---|---|
| `PathExistsException: Cannot copy file to .../notices/NOTICE.md (errno=183)` | 上轮构建中断留下**脏增量产物** | 删 `build/app/intermediates/flutter` 与 `build/app/intermediates/assets` 后重建 |
| `EPERM` 改 `pubspec.yaml` 失败 | 文件带只读 `R` 属性 | `attrib -R pubspec.yaml` |
| Gradle 随机失败 | 安全软件拦截文件写入 | 构建前终止 `QQPCExternal.exe`（注意：该进程属**桌面整理 DeskGo**，非电脑管家） |
| 后台构建无日志 | shim 缺 `tail`，管道断裂 | 不要 `\| tail`；日志统一写 `build/build_<kind>.log` |

---

## H. APK 分包产物与校验（2026-09-22）

构建：`python tool/build_aab.py --apk` → `build/app/outputs/flutter-apk/`（`--split-per-abi`）。

| 分包 | 体积 | sha256（前 16 位） | versionCode |
|---|---|---|---|
| `app-armeabi-v7a-release.apk` | 41.96 MB | `2e9baaa23cc15b32` | 1003 |
| `app-arm64-v8a-release.apk` | 59.29 MB | `9a3fa4d8af047ee6` | 2003 |
| `app-x86_64-release.apk` | 58.95 MB | `fda04d023f973815` | 4003 |

三个包**全部 PASS**，逐项核对：

- `versionName` = `1.1.2`、`package` = `com.styleme.app`、`minSdk` = 24、`targetSdk` = 36
- 权限 9 项，与白名单**完全一致**（无越权、无缺失）：
  `INTERNET` / `ACCESS_NETWORK_STATE` / `CAMERA` / `RECORD_AUDIO` / `MODIFY_AUDIO_SETTINGS` /
  `POST_NOTIFICATIONS` / `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE` / `VIBRATE`
- 签名：**APK Signature Scheme v2/v3**（`APK Sig Block 42`）；无 v1 `META-INF/*.SF`，属正常
- `assets/models/manifest.json` 存在

**versionCode 的 ABI 偏移（重要，实测）**：`--split-per-abi` 会给每个分包叠加 ABI 权重，
`1000 / 2000 / 4000` 分别对应 `armeabi-v7a / arm64-v8a / x86_64`，真实值 = `1000n + buildNumber`。
AAB 内不含偏移，仍是 `3`。核对 versionCode 时**必须按 ABI 换算**，否则会误判为错值。

一键复核：`python tool/verify_apk.py --all`（exit 0 = 全 PASS）。

> 说明：APK 分包是**冒烟/内测用**。Play 商店上传仍用 **AAB**（`app-release.aab`）。
> `x86_64` 分包仅用于模拟器/Chromebook，无需上架。

Agent 侧一键入口：`python tool/build_aab.py`（自动清代理 / 设 JDK17 / 终止干扰进程 / 报产物）。

## F. B4 证据：付费语音包境内镜像（2026-09-21 闭环）

| 项 | 证据 |
|---|---|
| 镜像位置 | Gitee `models-v1` 发行版，10 个分片（两包 × 5 片） |
| 分片清单 | `male-magnetic` 119,159,130 B / md5 `796fea9d738d65ea99e1ac99471dca5c`；`lively-girl` 119,326,431 B / md5 `2629ec8197d4d2c560e2596517a19880` |
| manifest 回填 | `download_parts` / `part_sizes` / `size_bytes` / `md5` 已写入；`download_urls` 保留 GitHub 直链作境外备用 |
| 端到端验证 | 匿名下载 10 分片 → 拼接 → **MD5 双包均 OK**，**~1.95 MB/s**（比 GitHub 代理快约 65 倍） |
| 内容验证 | `tarfile.open(p,'r:bz2')` 两包各解析 23 个成员（含 `dict/` 子目录）全部正常 |
| 一致性 | `tool/check_ohos_manifest.py` **41 checks / 0 FAIL / 1 WARN**（付费包 2 个 WARN 已消除） |
| 语音包测试 | `test/voice_pack_test.dart` 24/24 通过 |
| 全量回归 | **796 通过 / 5 跳过 / 0 失败**（`build/test_after_mirror.log`） |
| 工具 | `tool/robust_fetch.py`（分片+文件锁+漂移检测）、`tool/fetch_premium_voice_packs.py`（顺序编排） |

> 取源详情与两个隐蔽陷阱（单发静默截断、并发写污染）见 `docs/model_mirror.md` §5.1。

## C. 发布轨道策略

```
内部测试(internal testing)  ← 当前目标，B1/B3 可用设计稿截图 + 真机自测通过
   ↓ 验证模型下载全链路稳定
封闭测试(closed testing)
   ↓
生产灰度(10% → 50% → 100%)  ← 前须清空 B3(真机截图)
```

> B4 已于 2026-09-21 清空，不再阻塞正式轨道。

## D. 出包命令（清空 B5 后）

```bash
# 1) 递增版本号
#    pubspec.yaml: version: 1.1.2+3
# 2) 构建（用户终端执行，非 Agent 沙盒；构建前卸载腾讯管家）
cd /d D:\StyleMe && tool\build_apk.bat        # APK 冒烟
# 3) AAB
dart.exe --disable-dart-dev D:\flutter\bin\cache\flutter_tools.snapshot build appbundle --release --no-pub
# 4) 上传 key 指纹核对（与 docs/store_submission.md §1 一致）
python tool/verify_download.bat
```

## E. 已知永久性约束（不可逆）

1. **包名 `com.styleme.app` 已固化** —— 首次上传后不可更改。
2. **versionCode 必须单调递增** —— 每次出包 `+1`。
3. **Play App Signing 开启后**，Google 用 Play 签名密钥重签分发；上传密钥仅用于验签。
4. 上传密钥丢失 → 只能走 Play 重置流程（耗时且可能需重新发布）。

---

## I. B8 证据：本机无法访问 Play Console（2026-09-22 实测）

### 诊断过程

用 `agent-browser`（v0.27.0，装于
`~/.workbuddy/binaries/node/workspace/node_modules/agent-browser`，
复用本机 Chrome `%LOCALAPPDATA%\Google\Chrome\Application\chrome.exe`，
因 `storage.googleapis.com` 的 Chromium 下载被墙）尝试打开 `play.google.com/console`：

| 尝试 | 结果 |
|---|---|
| 直连 | `net::ERR_CONNECTION_TIMED_OUT` |
| 经 `HTTP_PROXY=127.0.0.1:34683` | `net::ERR_TUNNEL_CONNECTION_FAILED` |

### 网络环境探测

| 检查项 | 结果 |
|---|---|
| 系统代理（`Internet Settings\ProxyEnable`） | `0`（未启用） |
| 常见代理端口 7890/7891/7897/1080/10808/10809/8080/8888… | **全部关闭** |
| `127.0.0.1:34683`（`HTTP_PROXY` 环境变量） | 端口开放，但**不支持通用 CONNECT 隧道**（WorkBuddy 内部服务代理） |
| `https://play.google.com/console` | ❌ 连接超时 |
| `https://www.google.com` | ❌ 连接超时 |
| `https://gitee.com` | ✅ HTTP 200 |

### 结论

**本机没有任何可用的科学上网通道**，Play Console 上传无法由 Agent 代做。
该项转为**用户手动操作**，前置物料已全部离线备好（见
`docs/internal_testing_guide.md` §1.0）。

### 旁路方案（若短期无法解决网络）

用 `app-arm64-v8a-release.apk` 直装真机，可完成 **B1 真机验收 + 模型下载全链路验证**，
只是无法验证「Play 分发的 AAB 是否正常」。这条路径能让 P5/P6 的大部分验证先跑起来。

> 环境记录：`agent-browser` 已装于隔离 workspace，**未污染全局**
> （误装的全局 shim 已删除）。复用系统 Chrome 与 `--executable-path` 的用法可复用。

---

## J. B9 证据：该设备 ROM 屏蔽 ADB（2026-09-23 实测）

**设备**：HUAWEI Pura 70 Pro+（HBN-AL80），**HarmonyOS 4.x**（含 Android 兼容层，用户确认）
**序列号实例**：`36G0224430042599`

### USB 枚举实测（`tool/check_usb_enum.py`）

| 项 | 真实身份 | Service | 角色 |
|---|---|---|---|
| `VID_12D1&PID_1101&MI_00` | HDC Interface | `WINUSB` | HDC 调试（鸿蒙） |
| `VID_12D1&PID_1101&MI_01` | **HUAWEI Pura 70 Pro+** | `WUDFWpdMtp` | MTP 文件传输 |
| `VID_12D1&PID_5000` | "HDC Device" | `WINUSB` | HDC 调试（鸿蒙） |
| `VID_2717&PID_5017` | USB Input Device | `HidUsb` | HID（键鼠，非手机） |

**驱动全部 ✅ 已绑定** —— 不是驱动问题。

### 用户侧核实

开发人员选项里 **只有「USB 调试」一项**，**没有**
「"仅充电"模式下允许 ADB 调试」（HarmonyOS 4.x 上该开关可解 ADB）。

### 结论

**该 ROM 屏蔽了 ADB 通道，`adb` 在这台设备上不可用，无解。** 与 `hdc` 无关（本机也未装 DevEco）。

### 替代路径（已就绪）

**MTP 侧载**（推荐，现在就可用）：

1. Windows 资源管理器 → 此电脑 → `HUAWEI Pura 70 Pro+` → 内部存储
2. 拖入 `build/apk_fixed/StyleMe-1.1.2-universal.apk`
3. 手机「文件管理」→ 找到 apk → 点击安装

> **务必用通用包**（含全部 ABI），避免 ABI 不匹配被误判成 App 问题。
> 安装前先「设置 → 应用 → StyleMe → 存储 → 清除数据」，
> 否则麦克风权限已授权，测不出白屏修复是否生效。

**代价**：无法用 `adb logcat` 抓实时日志 → 改由 `lib/services/boot_log.dart`
落盘到 `Android/data/com.styleme.app/files/boot_log.txt`，
装完后用文件管理器导出回传即可（**该能力已在 1.1.2+3 内置**）。

### 排查中的工具 bug（已修，commit 6d99c57）

旧版 `tool/check_usb_enum.py` 只读 `Enum\USB\VID_xx&PID_xx` **父节点**的值。
该层是复合设备，值本就稀少（仅 `DeviceDesc` / `Service=usbccgp`），**真实型号与驱动绑定在
实例子键 `VID_xx&PID_xx\<实例ID>` 里** → 脚本把「驱动良好」误报成「驱动未装」，
**误导了两轮排查方向**。现改为递归下钻实例子键。

---

## K. 当前基线核验与最新侧载包（2026-12-25）

| 项 | 实测结果 |
|---|---|
| HEAD | `649b26d`（2026-10-01）`fix(voice): 文字输入「无法发出」——LLM 推理超时 + 发送即时反馈 + 输入框自动聚焦` |
| Git | `master` 工作区干净；领先 `origin/master` **16 个提交**未推送；远端 `https://gitee.com/yan-tongda/style-me.git` |
| 静态分析 | `flutter analyze --no-pub`：**0 error / 1 warning / 20 info**（21 issues，与 CI 注释基线一致） |
| 全量测试 | `flutter test --no-pub`：**850 通过 / 5 跳过 / 0 失败，exit 0**（2026-12-26，日志 `build/verify_full21.log`） |
| 最新侧载包 | `build/apk_fixed/StyleMe-1.1.2-universal-r23.apk`（2026-12-28，162.71 MB，`verify_apk.py` PASS，sha256 `F93A33A2…A1`，统一 #F7F7F5 拍摄底与明细微距特写） |
| 新主链路验收清单 | `docs/device_acceptance_v2.md`（端侧对话 + 拍照建档 + 小数字 + 明细页） |
| 穷尽拓扑 | `docs/topology.md`（190 节点 / 484 条内部依赖边） |
| CI 门禁现状 | ✅ GitHub 镜像 `yantongda/styleme` 已建立，`.github/workflows/quality-gate.yml`（analyze / red-line / test / build-web）**4/4 全绿**；debug APK job 因免费 runner 原生库编译超时移除，出包由本机校验；Gitee 主仓需另开 Gitee Go |
| 最新 AAB | `build/app/outputs/bundle/release/app-release.aab` 已按当前 HEAD 重建（2026-12-26 22:47，131,573,246 B = 125.48 MiB，sha256 `4447DC01…B5`，versionCode 3 / versionName 1.1.2）；Play 上传仍受 B8 阻塞；国内渠道见 `docs/domestic_store_submission.md` |
| 待用户确认 | 装 r10 后**清数据重测**文字发送：衣橱空应显示「衣橱还空着」字幕，衣橱非空应先显示「好的，正在为你搭配…」再出结果 |

> 注意：§H 的 3 个 ABI 分包（`app-*-release.apk`）与 `build/apk_fixed/` 中 r2–r9 均为历史包，
> 不含 `4c4e03a` 之后的对话记录、语音唤醒/退出、60fps 转场、LLM 超时等修复；
> B1 真机验收与 MTP 侧载请只用 **r10**。
