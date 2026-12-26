# StyleMe 国内商店上架材料清单（华为应用市场优先）

> 编制：2026-12-26 ｜ 对应版本：1.1.2+3（versionCode 3）｜ 目标：国内 Android 商店（华为 / 小米 / 应用宝）
> 说明：原 [store_submission.md](store_submission.md) 为 Google Play 专属；本机无法访问 Play Console（B8），目标用户为国内 50–00 年代居家带娃女性，故以国内渠道为主。

## 一、当前包内事实（可直接填表）

| 项 | 值 |
|---|---|
| 包名 | `com.styleme.app`（已固化） |
| versionName / versionCode | `1.1.2` / `3`（每次上架必须 +1） |
| minSdk / targetSdk | 24 / 36 |
| 签名 | `android/app/upload-key.jks`（alias `upload`；缺 keystore 时自动回退 debug，上架必须用 upload key） |
| 最新 APK | `build/apk_fixed/StyleMe-1.1.2-universal-r18.apk`（`tool/verify_apk.py` PASS） |
| 隐私政策 | `assets/notices/` 应用内可查看；公网 URL 见 `docs/release_blockers.md` §B |
| 权限（9 项，与白名单完全一致） | `INTERNET` / `ACCESS_NETWORK_STATE` / `CAMERA` / `RECORD_AUDIO` / `MODIFY_AUDIO_SETTINGS` / `POST_NOTIFICATIONS` / `READ_MEDIA_IMAGES` / `READ_EXTERNAL_STORAGE` / `VIBRATE` |
| 离线红线 | `test/offline_red_line_test.dart` 6/6，`lib/` 零 URL 字面量 |

## 二、权限用途 → 商店「权限说明」口径

| 权限 | 用途（对用户怎么说） | 数据安全表单口径 |
|---|---|---|
| `CAMERA`、`READ_MEDIA_IMAGES`、`READ_EXTERNAL_STORAGE` | 拍摄/选择衣物照片，本机建档与识别 | 照片仅存本机沙盒，不上传 |
| `RECORD_AUDIO`、`MODIFY_AUDIO_SETTINGS` | 语音聊天输入（离线识别） | 语音仅在本机处理，不上传 |
| `POST_NOTIFICATIONS` | 洗护/归位本地提醒 | 本地调度，不收集个人信息 |
| `INTERNET`、`ACCESS_NETWORK_STATE` | **可选**模型文件下载（需用户确认） | 仅 GET 公开模型文件；不上传用户数据 |
| `VIBRATE` | 拍照轻反馈 | — |

应用内无账号、无第三方统计/崩溃 SDK、无设备唯一标识采集；付费语音包入口当前未接真实支付渠道（IAP 桩），表单按「无应用内购买」填报。

## 三、尚缺材料（需用户/外部办理）

| # | 材料 | 状态 |
|---|---|---|
| 1 | 软件著作权登记证书 | ❌ 未确认（国内商店硬要求） |
| 2 | App 备案（工信部 ICP 备案，需软著后办理） | ❌ 未确认 |
| 3 | `upload-key.jks` 离线备份 | ⚠️ 需用户确认（B6，丢失=永久无法更新） |
| 4 | 真机商店截图（按商店规格，替换程序绘制设计稿） | ❌ B3 阻塞，需真机验收后截取 |
| 5 | 华为/小米/应用宝开发者账号与实名 | ❌ 需用户办理 |
| 6 | 应用分级与适龄提示、隐私政策公网可访问地址 | 部分就绪（见 §B） |
| 7 | 鸿蒙 NEXT HAP（若上华为鸿蒙原生市场） | 🟡 需 DevEco Studio 5.0+ / API 12，本环境无法编译 |

## 四、发布前仍须完成
1. 真机验收 [device_acceptance_v2.md](device_acceptance_v2.md) §1–§9（装 r18 清数据）
2. versionCode 从 3 递增到 4 并重新出包（商店不接受重复 versionCode）
3. 补齐 §三材料后，按各商店后台指引上传 APK / 填写表单
