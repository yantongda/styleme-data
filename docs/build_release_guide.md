# StyleMe 打包发布构建指南

> 适用版本：v1.1.2+3（当前在版）
> 环境：Flutter 3.47.0 / Dart 3.13.0

---

## 一、版本号约定

-  顶部  中：
  -  = 版本名（versionName，iOS CFBundleShortVersionString & Android versionName）
  -  = 版本号（versionCode，iOS CFBundleVersion & Android versionCode）
- 每次提审递增 `versionCode`，`versionName` 按产品节奏更新。

```yaml
# pubspec.yaml
version: 1.1.2+3  # ← 改这里即可
```

构建后 Android / iOS 字段自动同步（由 Flutter Gradle / Xcode 插件读取）。

---

## 二、Android：生成 Release AAB

### 2.1 准备签名密钥（首次）

```bash
# 在 android/app 目录下生成上传密钥（保存到安全位置，丢失无法更新应用）
keytool -genkey -v -keystore android/app/upload-key.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

> ✅ **已完成（2026-09-17）**：本机已生成 `android/app/upload-key.jks`（alias `upload`，RSA 2048，有效期 10000 天），证书 SHA-256：
> `E2:06:49:E5:69:44:E7:99:97:B6:C8:B3:DD:CD:A3:39:35:47:11:09:A1:DC:66:DB:6A:4F:27:8A:06:E3:A0:52`
> **务必备份** `android/app/upload-key.jks` 与 `android/key.properties`（密钥与密码丢失 = 永久无法更新应用）。

会提示输入：
- keystore 密码
- 你的姓名 / 组织等（填真实信息）
- 密钥密码（可与 keystore 密码相同）

### 2.2 配置 key.properties

在 `android/` 下新建 `key.properties`（**不入 git**）：

```properties
storePassword=<你的 keystore 密码>
keyPassword=<你的 key 密码>
keyAlias=upload
storeFile=app/upload-key.jks   # 相对 android/ 目录
```

将 `key.properties` 加入 `.gitignore`。

> ✅ **已完成**：本机 `android/key.properties` 已配置并加入 `.gitignore`（永不入库）；入库模板见 `android/key.properties.example`。

### 2.3 配置 signingConfig

修改 `android/app/build.gradle.kts`，在 `android {}` 块内 `signingConfigs` 加入 release 签名（替换「release 用 debug 签名」的占位）：

```kotlin
import java.util.Properties
import java.io.FileInputStream

// 顶部新增：读取 key.properties
val keystoreProperties = Properties()
val keystoreFile = rootProject.file("key.properties")
if (keystoreFile.exists()) {
    keystoreProperties.load(FileInputStream(keystoreFile))
}

android {
    namespace = "com.styleme.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // 新增：release 签名
    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    defaultConfig {
        applicationId = "com.styleme.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            // 可选：缩减 / 混淆
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
```

### 2.4 构建命令

```bash
# 在项目根目录
flutter clean
flutter pub get

# 构建 AAB（推荐上架格式）
flutter build appbundle --release
```

**本机沙盒推荐入口**（已固化，规避 shim 缺命令 / 引号被破坏 / 干扰进程）：

```bash
python tool/build_aab.py          # 构建 AAB
python tool/build_aab.py --apk    # 构建 APK 分包（--split-per-abi）
```

脚本会：清代理变量 → 终止干扰进程 → 构建 → 写 `build/build_<kind>.log` → 打印产物。

### 2.5 产物位置

```
build/app/outputs/bundle/release/app-release.aab
```

> 该 AAB **未经 Google Play 签名**，需在 Play Console「应用签名」中启用 Play App Signing 后上传。

### 2.6 本地安装测试（可选）

```bash
# 构建普通 APK（不通过 Play 商店安装时使用）
flutter build apk --release --split-per-abi
# 产物：build/app/outputs/flutter-apk/app-arm64-v8a-release.apk 等
```

### 2.7 出包后校验（必须做）

```bash
python tool/verify_apk.py --all              # 批量校验 3 个 APK 分包
python tool/read_aab_version.py <file.aab>   # 读 AAB / APK 版本号
```

校验项：版本号、包名、min/targetSdk、权限白名单、签名、模型清单。**exit 0 = 全 PASS。**

**versionCode 的 ABI 偏移（易误判）**：`--split-per-abi` 会给分包叠加权重，
`armeabi-v7a / arm64-v8a / x86_64` 分别 `+1000 / +2000 / +4000`，
真实值 = `偏移 + buildNumber`。例如 `1.1.2+3` 的 arm64 分包 versionCode 是 **2003**（不是 3）。
AAB 内**不含**偏移，仍是 `3`。

> 解析注意：AAB 的 `AndroidManifest.xml` 是 **protobuf**；APK 的是 **AXML**。
> AXML 属性项固定 20 字节，`dataType` 在 **+15**、`data` 在 **+16**；
> 若用 `<IIIIHB` 一次性解会因缺 1 字节对齐而读错。详见 `tool/verify_apk.py` 注释。

---

## 三、iOS：生成 Release IPA

### 3.1 Xcode 签名配置

1. 用 Xcode 打开 `ios/Runner.xcworkspace`（**注意是 workspace，不是 .xcodeproj**）。
2. 左侧选 `Runner` → TARGETS Runner → Signing & Capabilities：
   - 勾选 **Automatically manage signing**
   - Team 选择你的 Apple Developer 团队
   - Bundle Identifier 改为 `com.styleme.app`（与 Android 一致；首次可改为 `com.<你的域名>.styleme`）
3. 修改 `ios/Runner/Info.plist` 中所有 `$(...)` 变量由 Xcode Build Settings 注入。

### 3.2 隐私清单（PrivacyInfo.xcprivacy）

iOS 17+ 上架要求 `PrivacyInfo.xcprivacy`。在 `ios/Runner/` 下创建：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key>
  <false/>
  <key>NSPrivacyCollectedDataTypes</key>
  <array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>C617.1</string></array>
    </dict>
    <dict>
      <key>NSPrivacyAccessedAPIType</key>
      <string>NSPrivacyAccessedAPICategoryUserDefaults</string>
      <key>NSPrivacyAccessedAPITypeReasons</key>
      <array><string>CA92.1</string></array>
    </dict>
  </array>
</dict>
</plist>
```

> ✅ **已完成（2026-09-17）**：`ios/Runner/PrivacyInfo.xcprivacy` 已创建并注册进 `Runner.xcodeproj/project.pbxproj`（Runner target → Resources），Codemagic / Xcode 云构建无需手动添加。

### 3.3 构建命令

```bash
flutter clean
flutter pub get
flutter build ipa --release
```

### 3.4 产物位置

```
build/ios/ipa/styleme.ipa
```

上传到 App Store Connect（Xcode → Window → Organizer → Distribute App → App Store Connect）。

---

## 四、版本发版前最终自检

| 项 | 命令 / 操作 | 期望 |
| --- | --- | --- |
| 静态分析 | `flutter analyze lib test` | No issues found! |
| 全测 | `flutter test` | All tests passed! |
| 离线红线 | 已含在 `flutter test` 中 | 通过 |
| 真机冷启动 | 真机 `flutter run --release` 后杀冷启 | ≤ 3s（高端） |
| 资源打包 | `flutter build appbundle --debug` 抽查 | 包含 `assets/notices/` |

---

## 五、提审资料清单

### 5.1 真机截图替换管线（已实装）

截图池与产出目录（**真机截图属个人隐私，永不入库**，见 .gitignore）：

```
screenshots_raw/<槽位>.png|.jpg      # 真机截图放入此处
docs/store_assets/screenshots/      # 工具产出的商店就绪图 + manifest.json
```

槽位约定（`tool/build_store_screenshots.py` 中 `SLOTS`）：
`01_wardrobe`（衣橱）/ `02_recommend`（推荐）/ `03_voice`（语音）/
`04_tryon`（参数化试穿）/ `05_care`（护理建议）/ `06_mirror`（试衣镜模式）。

常用命令（工具为纯标准库，装 Pillow 后自动归一化到 1080×2400）：

```bash
# 真机截屏直接进池
adb exec-out screencap -p > screenshots_raw/01_wardrobe.png

# 与 App 内功能串联：
#  - 试穿预览页「生成试穿图」→ 沙盒 tryon/*.png（adb pull 后）
python tool/build_store_screenshots.py --ingest tryon_xxx.png 04_tryon
#  - 试衣镜「硬件抓拍」→ 沙盒 mirror_capture/frames/*.jpg
python tool/build_store_screenshots.py --ingest frame_xxx.jpg 06_mirror

# 校验 + 产出（全部 6 槽就绪前 exit 1，作为发布门禁）
python tool/build_store_screenshots.py
python tool/build_store_screenshots.py --check
```

产出 `manifest.json` 含每张图的来源、尺寸、字节数与 sha256，便于提审时核对。

### 5.2 清单

- [ ] AAB / IPA 产物
- [ ] 应用图标 1024×1024（`store_assets/icon_1024.png`）
- [ ] 6 张关键截图（走 5.1 管线产出 `docs/store_assets/screenshots/`，提审前**必须替换为真机截图**）
- [ ] 隐私政策 URL（`docs/privacy_policy.html` 可上传到公司官网或 GitHub Pages）
- [ ] 简短描述 + 完整描述（中文）
- [ ] 关键词（iOS）
- [ ] 类别：Android `LIFESTYLE`、iOS `Lifestyle`
- [ ] 内容分级问卷（IARC）
- [ ] 数据安全 / Privacy 标签（参考 `docs/final_code_review.md` 第六节）

---

## 六、构建问题排查

| 现象 | 原因 | 解决 |
| --- | --- | --- |
| `flutter build` 卡在 `Running pub get` | pub.dev 不可达 | 设 `PUB_HOSTED_URL=https://pub.flutter-io.cn` |
| gradle 下载失败 | services.gradle.org 不可达 | 改用 `android/gradle/wrapper/gradle-wrapper.properties` 中 `distributionUrl=https\://mirrors.cloud.tencent.com/gradle/...` |
| 找不到 `upload-key.jks` | `key.properties` 路径错 | `storeFile=` 必须相对 `android/` 目录 |
| iOS build 报 "No signing certificate" | Team 未选 / 证书失效 | Xcode → Runner → Signing & Capabilities 重新选 |
| AAB 大小异常大 | 包含未压缩资源 | 跑 `flutter build appbundle --release --dart-define=...` 检查；考虑 `isShrinkResources = true` |

---

## 七、本机沙盒说明

本仓库 Agent 沙盒内 `flutter build` 会触发 `D:\flutter\bin\cache` 下 stamp 文件写入，被腾讯电脑管家实时文件保护拦截（仅 agent 子进程受限，宿主机正常）。AAB / IPA 构建需在本机或构建机上执行。
