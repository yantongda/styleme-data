# StyleMe · Google Play 提审资料清单（v1.1.1+2）

> 目标：从「本地能构建」到「Play Console 可提交」的全部物料与待办。
> 当前策略：**先发 internal testing（内部测试轨道）**，验证真实安装与模型下载链路后再申请正式发布。

## 1. 产物

| 项 | 值 |
|---|---|
| 文件 | `build/app/outputs/bundle/release/app-release.aab`（**124.33 MB**，2026-09-20 已构建并校验） |
| 构建 | `flutter build appbundle --release --no-pub`（本机配方见 `tool/build_apk.bat` 头注） |
| 校验 | ① 上传密钥签名（SHA-256 与上表一致）② ABI 三拆分（Play 按设备下发）③ 包内 manifest 与仓库逐字节一致（ASR/TTS 分片 md5 均为 tar.bz2 镜像值）④ arm64 原生库齐全（llama/mtmd/ggml/onnxruntime/sherpa/sqlcipher/OpenCL） |
| versionName / versionCode | 1.1.1 / 2 |
| targetSdk / minSdk | 36 / 24 |
| 签名 | `android/app/upload-key.jks`（alias `upload`；缺 keystore 时自动回退 debug，**上架必须用 upload key**） |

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
| `INTERNET` + `ACCESS_NETWORK_STATE` | **可选**模型下载（Gitee/ModelScope 公开 CDN）与趋势数据（默认关闭） | 不收集个人信息；仅 GET 下载公开文件 |
| `VIBRATE` | 拍照反馈 | — |

表单结论：**「不收集、不共享任何用户数据」**；应用零账号、零分析 SDK、零第三方跟踪
（`test/offline_red_line_test.dart` 在 CI 中强制扫描网络调用面）。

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
| 手机截图 | ≥2 张（建议 4–8 张，9:16） | ⚠️ `store_assets/screenshot_1~5.png`（1080×1920 设计稿示意，internal testing 可用；正式轨道前建议真机替换：`tool/build_store_screenshots.py` 6 槽位 + `--ingest`） |
| 7 英寸平板截图 | 可选 | 暂缓 |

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
2. 「内部测试」轨道 → 上传 `app-release.aab`。
3. 完善：商店资料（§4/§5）、内容分级问卷（§6）、数据安全（§2）、隐私政策 URL（§3）。
4. 内部测试名单加自己的 Gmail → 手机安装 → **验证模型下载全链路**（Gitee 分片 + 断点续传）。
5. 通过后再推进「正式版」轨道（需补充:生产轨道说明与更多截图）。

## 8. 已知风险

- **首次上传后不能改包名**：`com.styleme.app` 已固化。
- **versionCode 必须递增**：下次出包记得升 `pubspec.yaml` 的 `+N`。
- 中国大陆网络下 Play Console 网页可能不稳定——素材上传可换网络环境操作。
