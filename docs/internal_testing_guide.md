# StyleMe · Internal Testing 上传与验证指引（v1.1.2+3）

> 目标：把 `app-release.aab`（1.1.2+3）发布到 Play Console 内部测试轨道，
> 并在真机上验证 **模型下载全链路**（本次重点是付费/赞助语音包的境内镜像）。
>
> 本文是**操作性清单**，逐项可勾。背景资料见 `docs/store_submission.md`，
> 完整真机验收步骤见 `docs/device_acceptance_guide.md`。

---

## 0. 上传前自检（本地，已完成 ✅）

| 项 | 值 | 状态 |
|---|---|---|
| AAB 路径 | `build/app/outputs/bundle/release/app-release.aab` | ✅ |
| 大小 | 124.83 MB | ✅ |
| versionCode / versionName | 3 / 1.1.2 | ✅ |
| 包名 | `com.styleme.app` | ✅ |
| 签名 | `META-INF/UPLOAD.{SF,RSA}` | ✅ |
| 包内语音包分片 | 4 包齐（含付费包 5 片 + md5） | ✅ |
| 权限 | INTERNET / ACCESS_NETWORK_STATE / CAMERA / RECORD_AUDIO | ✅ |
| sha256（前 32 位） | `3d8d30848628db3fab0eb9bc9be60f04` | — |

复检命令（任意时刻可重跑）：

```bash
python tool/read_aab_version.py
```

---

## 1. Play Console 侧操作

> ⚠️ **网络前提（2026-09-22 实测）**：本机**无可用科学上网代理**
> （常见端口 7890/10809/1080/8080 全部关闭；环境变量里的
> `HTTP_PROXY=127.0.0.1:34683` 是 WorkBuddy 内部服务代理，**不支持通用 CONNECT 隧道**）。
> 实测：`play.google.com` / `www.google.com` **连接超时**，`gitee.com` 正常。
> → **Play Console 的上传与表单填写必须由你在能访问 Google 的环境下手动完成。**
> Agent 只能负责：产物校验、文案/素材准备、表单答案整理、真机 APK 旁路验证。

### 1.0 离线准备（Agent 已完成，可直接取用）

| 项 | 文件 / 值 |
|---|---|
| AAB 上传包 | `build/app/outputs/bundle/release/app-release.aab`（124.83 MB，sha256 `3d8d30848628db3f…`） |
| 备用 APK（真机直装） | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`（59.29 MB） |
| 商店图标 512 / 1024 | `store_assets/icon_512.png`、`store_assets/icon_1024.png` |
| 功能图 1024×500 | `store_assets/feature_graphic.png` |
| 截图 | `store_assets/screenshot_1~5.png`（设计稿，internal testing 可用） |
| 隐私政策 URL | `https://gitee.com/yan-tongda/styleme-models/raw/master/privacy_policy.html` |
| 文案（名称/简介/详述） | `docs/store_submission.md` §5 |
| 数据安全表单口径 | `docs/store_submission.md` §2 |
| 内容分级要点 | 本文件 §6 |

### 1.1 操作步骤

1. **创建应用**（若尚未创建）
   - 应用名称：`StyleMe 智能衣橱`
   - 默认语言：中文（简体）
   - 应用或游戏：应用 ｜ 免费

2. **上传 AAB**
   - 路径：`测试和发布 → 测试 → 内部测试 → 创建新版本`
   - 上传 `app-release.aab`
   - 版本说明（示例）：
     ```
     1.1.2+3
     - 修复：小衣橱用户在换季时推荐可能失败的问题
     - 新增：付费/赞助语音包支持国内镜像下载（速度提升约 65 倍）
     - 优化：下载可靠性（分片校验 + 断点续传）
     ```

3. **完善必填资料**（缺任一项无法发布该轨道）
   - 商店资料：应用名称 / 简短说明 / 完整说明（文案见 `store_submission.md` §5）
   - 图形素材：图标 512×512、功能图 1024×500、**至少 2 张截图**
     - ⚠️ 截图门禁当前为 `0 ready / 6 missing`。internal testing 可用现有设计稿
       `store_assets/screenshot_1~5.png`；正式轨道前必须真机替换。
   - 内容分级问卷（要点见 §6）
   - 数据安全表单（口径见 §2）
   - 隐私政策 URL：`https://gitee.com/yan-tongda/styleme-models/raw/master/privacy_policy.html`

4. **添加测试账号**
   - 内部测试 → 测试人员 → 创建邮件列表 → 加入你自己的 Gmail
   - 保存后复制「加入链接」或「选择测试人员」页的 Play 商店链接

5. **发布轨道**
   - 检查无误 → `发布内部测试版本`
   - 注意：内部测试通常 **几分钟内**可用（无需等待审核）

6. **真机安装（网络受限时的旁路）**
   - 若 Play 商店在该网络下不可用，直接把
     `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` 传到手机安装
     （与 AAB 同签名，可直接覆盖旧版本）
   - 局限：此路径绕过 Play，无法验证「Play 分发的 AAB 是否正常」，但能验功能

---

## 2. 真机安装与首启

| 步骤 | 期望 |
|---|---|
| 手机浏览器打开内部测试加入链接 | 显示「成为测试人员」→ 接受 |
| 从 Play 商店安装 | 正常下载安装，无「应用未签名」报错 |
| 首启 | 进入引导页，中文文案正常，无崩溃 |
| 权限弹窗 | 相机 / 麦克风 / 相册 / 通知（按需触发，理由文案为中文） |

---

## 3. 模型下载全链路验证（**本次核心**）

### 3.1 免费包

| 项 | 分片 | 期望 |
|---|---|---|
| ASR（流式识别） | 3 片 | 进度平滑，完成后可语音识别 |
| TTS（基础合成） | 5 片 | 进度平滑，完成后可朗读 |

### 3.2 付费 / 赞助语音包（**境内镜像的主要验证目标**）

| 包 | 分片 | 期望 | 对比基准 |
|---|---|---|---|
| `male-magnetic` | 5 片 / 119,159,130 B | 走 Gitee 分片通道，完成 |
| `lively-girl` | 5 片 / 119,326,431 B | 同上 |

**速率预期**：桌面端实测 **~1.95 MB/s**（约 60 秒/包）。手机上受 Wi-Fi/移动网络影响，
但应明显快于「GitHub 直链 + 代理」路径（0.03–0.10 MB/s）。

**判定成功的硬信号**：
- 下载完成后**不报 MD5 错误**（App 侧流式校验）
- 语音包里该包状态变为「已下载/可试听」
- 试听能出声

### 3.3 断点续传与取消

| 操作 | 期望 |
|---|---|
| 下载中暂停 | 保留已完成分片；恢复时跳过已完成片，不重新下载 |
| 下载中取消 | 清理全部分片，无残留 |
| 下载中断网 | 报错可重试；重试从已完成分片继续 |
| 下载中杀进程再启动 | 不崩溃，状态可恢复 |

> ⚠️ 关于 Range：Gitee 发行版附件 CDN **忽略 Range 头**，因此 App 侧按「未完成分片整片重下」
> 处理（≤26MB），这是刻意设计，非缺陷。

---

## 4. 其余验收项（详见 `device_acceptance_guide.md`）

- 衣橱 CRUD + 拍照/相册导入 + 缩略图
- 推荐（含**换季小衣橱**场景 —— 本次修复的缺陷）
- 试穿 / AI 试穿图
- 语音指令（ASR）+ 语音播报（TTS）
- 权限拒绝态：逐个拒绝相机/麦克风/相册，确认不崩溃且有中文引导
- 洗护提醒（本地通知）
- 低端设备降级路径（如可模拟）

---

## 5. 通过后

1. 记录真机截图 → `screenshots_raw/<slot>.png` → `python tool/build_store_screenshots.py --check`（应 exit 0）
2. 填写 `docs/performance_report_template.md`（P5-4 性能基线）
3. 回填 `docs/release_blockers.md`：B1 标记已解决、B3 截图门禁通过
4. 推进「正式版」轨道（需补生产轨道说明）

---

## 6. 常见坑

| 现象 | 原因 | 处置 |
|---|---|---|
| Play Console 上传卡住/失败 | 境内网络不稳 | 换网络环境（或代理）重试 |
| 手机收不到更新 | 内部测试需时间生效 / 缓存 | 等几分钟，或清除 Play 商店缓存 |
| 安装报「应用未签名」 | 用了 debug 签名 | 确认 `android/key.properties` 指向 upload key，重建 |
| 下载极慢 | 走了 GitHub 直链备用源 | 检查包内 manifest 是否有 `download_parts`（应为有） |
| 下载报 MD5 失败 | 网络损坏分片 | App 应能重试；若持续失败，核对 `docs/model_mirror.md` 的分片清单 |
| 构建报 `notices/NOTICE.md` 已存在 | 脏增量产物 | 删 `build/app/intermediates/flutter` 后重建 |

---

## 7. 已知约束

- 包名 `com.styleme.app` **首次上传后不可更改**。
- versionCode **必须单调递增**：本次 3，下次 ≥ 4。
- 上传密钥 `.jks` 丢失 → 只能走 Play 重置流程；**务必离线备份**。
- 当前**未接入真实支付渠道**（`NativeIap` 为桩，返回 false），数据安全表单按「无应用内购买」填写。
