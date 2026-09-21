# P6 上架发布 · 发布阻塞清单（Release Blocker）

> 生成：2026-09-21 | 目标版本：v1.1.1+2 → 下一次出包为 **1.1.2+3**
> 红线：**任何 blocker 未清空，不得上传 Play Console。**

---

## A. 阻塞发布的硬性条件

| # | Blocker | 状态 | 责任方 | 完成判据 |
|---|---|---|---|---|
| B1 | **真机验收未执行**（`adb devices` 为空） | ❌ 阻塞 | 用户 | `docs/device_acceptance_guide.md` §1–§6 全过 |
| B2 | **1 项测试失败**（日期敏感用例「夏季不推荐羽绒服」） | ❌ 阻塞门禁 | Agent | 全量测试绿（或改为注入固定季节后绿） |
| B3 | **商店截图仍为程序绘制设计稿** | ❌ 阻塞正式轨道 | 用户 + Agent | `tool/build_store_screenshots.py --check` exit 0 |
| B4 | 付费语音包大陆不可下载（male-magnetic / lively-girl 仅 GitHub 直链） | ⚠️ 风险 | 用户提供 Gitee token | 补境内分片镜像 + 回填 manifest |
| B5 | versionCode 未递增 | ⏳ 待改 | Agent | `pubspec.yaml` → `1.1.2+3` 后重建 AAB |
| B6 | upload-key.jks 未离线备份确认 | ⚠️ 风险 | 用户 | 用户确认已备份（丢失=永久无法更新） |

## B. 已完成项（无需再动）

| 项 | 证据 |
|---|---|
| AAB 已构建并校验 | `build/app/outputs/bundle/release/app-release.aab` **124.33MB**，1.1.1+2，targetSdk 36 |
| 签名正确 | SHA-256 `E2:06:49:E5:...:06:E3:A0:52`，apksigner 验签通过 |
| 包内清单一致 | `assets/models/manifest.json` 与仓库逐字节 MATCH |
| 权限声明完整 | INTERNET + ACCESS_NETWORK_STATE 均在 AAB 内 |
| 隐私政策公网 URL 可用 | `https://gitee.com/yan-tongda/styleme-models/raw/master/privacy_policy.html`（HTTP 200 已验证） |
| 商店图标 / 功能图 | `store_assets/icon_512.png`、`icon_1024.png`、`feature_graphic.png` ✅ |
| 提审资料清单 | `docs/store_submission.md`（权限→数据安全表单、文案、分级、步骤） |
| 红线测试 | `offline_red_line_test.dart` 6/6 通过 |

## C. 发布轨道策略

```
内部测试(internal testing)  ← 当前目标，B1/B3 可用设计稿截图 + 真机自测通过
   ↓ 验证模型下载全链路稳定
封闭测试(closed testing)
   ↓
生产灰度(10% → 50% → 100%)  ← 前须清空 B3(真机截图) + B4
```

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
