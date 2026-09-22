# StyleMe · Google Play 提审资料清单（v1.1.2+3）

> 目标：从「本地能构建」到「Play Console 可提交」的全部物料与待办。
> 当前策略：**先发 internal testing（内部测试轨道）**，验证真实安装与模型下载链路后再申请正式发布。
> 最后更新：**2026-09-22**

## 1. 产物

| 项 | 值 |
|---|---|
| 文件 | `build/app/outputs/bundle/release/app-release.aab`（**124.83 MB**，2026-09-22 构建，exit 0） |
| 构建 | `python tool/build_aab.py`（Agent 入口）／用户终端 `flutter build appbundle --release --no-pub` |
| versionName / versionCode | **1.1.2 / 3** |
| targetSdk / minSdk | 36 / 24 |
| 签名 | `android/app/upload-key.jks`（alias `upload`；缺 keystore 时自动回退 debug，**上架必须用 upload key**） |
| sha256（前 32 位） | `3d8d30848628db3fab0eb9bc9be60f04` |

**包内校验（2026-09-22 实测）**：

| 检查项 | 结果 |
|---|---|
| versionCode / versionName / package | `3` / `1.1.2` / `com.styleme.app` ✅ |
| 签名条目 | `META-INF/UPLOAD.SF`、`UPLOAD.RSA` 就位 ✅ |
| 权限 | INTERNET / ACCESS_NETWORK_STATE / CAMERA / RECORD_AUDIO 均在 ✅ |
| **manifest 语音包分片** | `builtin-female` 5 片、`male-magnetic` 5 片（119159130 / `796fea9d…`）、`lively-girl` 5 片（119326431 / `2629ec81…`）✅ |
| ABI | arm64 原生库齐全（llama/mtmd/ggml/onnxruntime/sherpa/sqlcipher/OpenCL） |

> 版本读取工具：`python tool/read_aab_version.py`（AAB 的 `AndroidManifest.xml` 是
> **protobuf** 而非 AXML，不能用 `strings`/正则读版本号）。

上传密钥指纹（Play Console → 设置 → 应用签名 → 「上传密钥证书」校验用）：

```
SHA-1  : FB:DD:42:8D:47:09:8E:14:6F:66:2E:8D:AC:CB:E4:AD:39:31:85:16
SHA-256: E2:06:49:E5:69:44:E7:99:97:B6:C8:B3:DD:CD:A3:39:35:47:11:09:A1:DC:66:DB:6A:4F:27:8A:06:E3:A0:52
CN     : CN=StyleMe, OU=StyleMe, O=StyleMe, L=Beijing, ST=Beijing, C=CN
```

> Play App Signing 开启后，Google 会用 **Play 签名密钥**重签分发；上传密钥只用于验签。
> 把上传密钥 `.jks` 与密码**离线备份**（丢失后只能走 Play 的重置流程）。

## 2. 权限清单 → 数据安全表单（底稿）

| 权限 | 用途 | 数据安全表单口径 |
|---|---|---|
| `CAMERA` | 拍摄衣物照片（仅本地） | 不收集、不共享 |
| `RECORD_AUDIO` | 语音指令（本地识别） | 不收集、不共享 |
| `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE(≤32)` | 选择相册衣物照片（仅本地） | 不收集、不共享 |
| `POST_NOTIFICATIONS` | 洗护提醒（本地通知） | 不收集、不共享 |
| `INTERNET` + `ACCESS_NETWORK_STATE` | **可选**模型下载（Gitee 公开 CDN）与趋势数据（默认关闭） | 不收集个人信息；仅 GET 下载公开文件 |
| `VIBRATE` | 拍照反馈 | — |

表单结论：**「不收集、不共享任何用户数据」**；应用零账号、零分析 SDK、零第三方跟踪
（`test/offline_red_line_test.dart` 在 CI 中强制扫描网络调用面）。

**关于应用内付款**：应用含「赞助/购买语音包」入口，代码走 `PurchaseGateway`
（debug 为模拟实现，release 为 `NativeIap` 桩且返回 false）。**当前版本未接入任何
真实支付渠道**（无 Google Play Billing），因此表单按「无应用内购买」填写。
若后续接入 Play Billing，须同步更新数据安全表单与内容分级答案。

## 3. 隐私政策

- 内容：`docs/privacy_policy.html`（**v1.1，2026-09-20**：新增「AI 模型包下载」章节，覆盖模型分片镜像的可选联网；应用内文本版 `assets/notices/privacy_policy.txt` 已同步）。
- **当前可用 URL（已验证匿名可访问，HTTP 200）**：
  `https://gitee.com/yan-tongda/styleme-models/raw/master/privacy_policy.html`
- 升级（可选）：在 Gitee 网页上给公开仓库 `styleme-models` 开 **Gitee Pages**
  （仓库页 → 服务 → Gitee Pages → 部署分支 master、目录 / → 启动；需实名认证）。
  开启后改用更美观的 `https://yan-tongda.gitee.io/styleme-models/privacy_policy.html`。
  注意：Pages 无法通过 API 开启（POST/GET 均 405），必须网页手动操作一次。

## 4. 商店素材

| 素材 | 规格 | 状态 |
|---|---|---|
| 应用图标 | 512×512 PNG（32-bit） | ✅ `store_assets/icon_512.png`（全出血、全不透明；1024 源图同目录） |
| 功能图 Feature graphic | 1024×500 JPG/PNG | ✅ `store_assets/feature_graphic.png`（中文文案正式版） |
| 手机截图 | ≥2 张（建议 4–8 张，9:16） | ⚠️ `store_assets/screenshot_1~5.png`（1080×1920 设计稿示意，internal testing 可用）。**门禁实测（2026-09-22）：0 ready / 6 missing**，需真机替换后再走正式轨道 |
| 7 英寸平板截图 | 可选 | 暂缓 |

> 真机截图管线：`adb exec-out screencap -p > screenshots_raw/<slot>.png` →
> `python tool/build_store_screenshots.py --check` 应 exit 0。
> 6 个槽位：`01_wardrobe` / `02_recommend` / `03_voice` / `04_tryon` / `05_care` / `06_mirror`。

> 素材再生成：`python tool/gen_store_assets.py`（详见 `store_assets/README.md`，含 RGBA 半透明绘制坑位记录）。

## 5. 商店文案（草稿，可直接粘贴）

- **应用名称（≤30 字符）**：StyleMe 智能衣橱
- **简短说明（≤80 字符）**：AI 衣橱管理 + 试衣镜 + 语音整理，全离线运行，数据只存在你手机里。
- **完整说明（≤4000 字符）**：要点——①拍照建档、AI 分类打标；②试衣镜与穿搭推荐（规则+端侧大模型）；
  ③语音整理与洗护提醒；④**纯本地**：无账号、无上传、无广告；⑤模型包可选下载（Wi-Fi 场景），
  不下载也完整可用。

## 6. 内容分级问卷要点

- 无暴力/恐怖/赌博/成人内容；无广告；不含用户生成内容分享（UGC 不对外）。
- 目标受众：建议 **13+**（电商推荐为本地个性化展示，无交易闭环）。
- 电商相关：App 内仅展示本地化商品推荐与跳转外部链接（如有），**无应用内购买**。

## 7. 提交步骤

1. Play Console → 创建应用（名称/语言/应用或游戏/免费）。
2. 「内部测试」轨道 → 上传 `app-release.aab`（**1.1.2+3**）。
3. 完善：商店资料（§4/§5）、内容分级问卷（§6）、数据安全（§2）、隐私政策 URL（§3）。
4. 内部测试名单加自己的 Gmail → 手机安装 → **验证模型下载全链路**：
   - 免费包：ASR（3 片）+ TTS（5 片）走 Gitee 分片
   - **付费/赞助包：`male-magnetic`（5 片）、`lively-girl`（5 片）——本次镜像的主要验证目标**
   - 期间测断点续传（暂停/恢复/取消）
5. 通过后再推进「正式版」轨道（需补充:生产轨道说明与更多截图）。

## 8. 已知风险

- **首次上传后不能改包名**：`com.styleme.app` 已固化。
- **versionCode 必须单调递增**：本次为 `3`，下次出包必须 ≥ `4`。
- 中国大陆网络下 Play Console 网页可能不稳定——素材上传可换网络环境操作。
- 出包环境避坑（脏增量构建 / 只读属性 / 干扰进程）见 `docs/release_blockers.md` §G。

