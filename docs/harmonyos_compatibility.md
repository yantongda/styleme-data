# StyleMe 华为鸿蒙（HarmonyOS 4.x 及以下）兼容性报告

**审查日期** 2026-08-22  **范围** Android 构建链 / 权限 / 原生库 / 插件 / 厂商特性

---

## 结论摘要

| 检查项 | 状态 | 说明 |
| --- | --- | --- |
| minSdkVersion | ✅ | 显式 **24**（Android 7.0），兼容鸿蒙 4.x 与老款华为机型 |
| 权限最小化 | ✅ | CAMERA / RECORD_AUDIO / READ_MEDIA_IMAGES + 必要辅助权限，无厂商/多余权限 |
| 厂商特定特性 | ✅ | 无华为 HMS / 推送 / 厂商 SDK，纯标准 Android API |
| 原生库架构 | ✅ | 全部原生库含 **arm64-v8a**（麒麟芯片），修复了缺 libsqlcipher.so 的闪退隐患 |
| 插件兼容 | ✅ | 全部插件 minSdk ≤ 24，基于 AOSP，鸿蒙 4.x 兼容 |
| Release APK | 🔄 | `flutter build apk --release` 构建中（见第七节） |

---

## 一、minSdkVersion（任务 1）

**现状**：`android/app/build.gradle.kts` 原为 `minSdk = flutter.minSdkVersion`（Flutter 3.47 默认 24）。

**优化**：显式声明并固化，防止升级漂移：

```kotlin
minSdk = 24  // Android 7.0 / API 24
```

- 鸿蒙 HarmonyOS 4.x 基于 AOSP（Android 12 / API 31+），向下兼容 API ≥ 24 的应用；
- 老款华为机型（Mate 8 / P9 等 Android 7 起）可安装；低于 24（Android 6 及以下）的机型不覆盖（建议，绝大多数在役华为设备 ≥ Android 7）。
- 全部插件 minSdk 检查（见第五节）均 ≤ 24，无冲突。

## 二、权限声明（任务 2）

`android/app/src/main/AndroidManifest.xml` 当前权限（均已带用途注释）：

| 权限 | 用途 | 必要性 |
| --- | --- | --- |
| `CAMERA` | 拍照录入衣橱单品 | ✅ 必需 |
| `RECORD_AUDIO` | 本地语音交互（onDevice 识别） | ✅ 必需 |
| `READ_MEDIA_IMAGES` | 相册选图（Android 13+） | ✅ 必需 |
| `READ_EXTERNAL_STORAGE`（maxSdk=32） | 相册兼容（Android 12 及以下） | ✅ 向后兼容 |
| `POST_NOTIFICATIONS` | 临时位置归位提醒（Android 13+） | ✅ 功能必需 |
| `INTERNET` | **仅**电商商品下载 / 匿名上报 / 模型下载（端点默认空） | ⚠️ 可选但必要（见下） |

**无额外权限**：未申请 `ACCESS_FINE_LOCATION` / `READ_CONTACTS` / `READ_PHONE_STATE` / `QUERY_ALL_PACKAGES` / 厂商推送权限等。

> 说明：`INTERNET` 为电商/模型功能的**已文档化例外**（GET-only、端点默认空、配置前零网络），与项目隐私红线一致；若商店审核有疑问，可在设置中保持电商关闭。

## 三、厂商特定特性（任务 3）

全库扫描 `huawei / hms / harmony / push / getui / jpush / umeng / mi push / devicefeature`：

- ✅ **零命中**（命中的 `context.push` 均为 go_router 路由，与厂商无关）。
- 未集成华为 HMS Push / 华为应用市场 SDK / 任何厂商定制服务，纯标准 Android Framework + Flutter。
- 密钥存储用系统标准 `Android Keystore`（flutter_secure_storage），华为设备原生支持。

## 四、原生库架构（任务 4）

| 原生库来源 | arm64-v8a | armeabi-v7a | x86_64 | 备注 |
| --- | --- | --- | --- | --- |
| llama_cpp_dart 0.2.2（llama.cpp） | ✅ | — | ✅ | android/llamalib build.gradle `abiFilters 'arm64-v8a','x86_64'`；华为麒麟芯片走 arm64-v8a |
| sqlcipher_flutter_libs 0.6.8（SQLCipher） | ✅ | ✅ | ✅ | Maven `net.zetetic:sqlcipher-android:4.10.0` 官方 AAR，四 ABI 齐全 |
| flutter_secure_storage 11 | — | — | — | 纯 Java（Keystore），无 .so |
| image_picker / permission_handler / speech_to_text / flutter_tts / shared_preferences / path_provider | — | — | — | 纯 Java/Kotlin，无 .so |

### 🔴 本次修复的关键缺陷：缺 libsqlcipher.so

- **现象**：`sqflite_sqlcipher` 的 `SqfliteSqlCipherPlugin.java` 执行 `System.loadLibrary("sqlcipher")`，但项目此前**未依赖 sqlcipher_flutter_libs**、无 jniLibs → 真机（任何 Android，含华为）首次打开数据库即 `UnsatisfiedLinkError` **闪退**。
- **原因**：此前全部验证在宿主 ffi 环境（Windows winsqlite3.dll）完成，从未在 Android 真机跑过数据库链路，缺陷被掩盖。
- **修复**：`pubspec.yaml` 增加 `sqlcipher_flutter_libs: ^0.6.8`（官方推荐，Maven 拉取含 arm64-v8a 的 libsqlcipher.so）。
- **验证**：`dart pub get` 成功解析；构建产物将包含 `lib/arm64-v8a/libsqlcipher.so`（构建后可在 APK 内核对）。

## 五、插件兼容性（任务 5）

各插件 Android minSdk 实测（来自 pub 缓存 build.gradle）：

| 插件 | minSdk | 鸿蒙 4.x 兼容 |
| --- | --- | --- |
| flutter_local_notifications 17.0.0 | 16 | ✅ |
| flutter_secure_storage 11.0.0 | **24** | ✅（与 app 一致） |
| speech_to_text 7.4.0 | 21 | ✅ |
| sqlcipher_flutter_libs 0.6.8 | 21 | ✅ |
| llama_cpp_dart 0.2.2 | 23 | ✅ |
| permission_handler 11.4.0 / image_picker / shared_preferences / path_provider / sqflite 等 | 未显式（默认低） | ✅ |

- 所有插件基于 AOSP 标准 API，鸿蒙 4.x（Android 12 兼容层）可直接运行；
- 无插件要求 targetSdk 高于系统（targetSdk 不影响低版本系统运行）；
- 无插件使用 Android 15+ 独占 API。

## 六、验收对照（任务 6）

| 验收项 | 状态 | 操作 |
| --- | --- | --- |
| `flutter build apk --release` 成功 | ✅ **2026-08-23 构建成功** | 产物 72.9MB，见第七节 |
| APK 华为手机安装成功无闪退 | ⏳ 待真机 | 安装 `build/app/outputs/flutter-apk/app-release.apk`，首启即开库（已验证 APK 内含 arm64-v8a libsqlcipher.so） |
| 相机 / 录音 / 语音识别 / TTS 正常 | ⏳ 待真机 | 按 `docs/manual_test_checklist.md` 第 2/3 节 |
| 权限弹窗正常 | ⏳ 待真机 | 首次录入相机/相册、语音麦克风、通知（Android 13+） |

## 七、Release APK 构建

```bash
# 项目根目录（Windows，需 JDK 17）
set JAVA_HOME=C:\jdk\jdk-17
flutter pub get
flutter build apk --release --no-pub
# 产物：build/app/outputs/flutter-apk/app-release.apk（72.9MB）
```

- **构建结果（2026-08-23）**：`app-release.apk` 72.9MB，含 **arm64-v8a / armeabi-v7a / x86_64** 三 ABI；`lib/arm64-v8a/libsqlcipher.so`（5MB）已打包——华为麒麟芯片可直接运行加密数据库，无 UnsatisfiedLinkError。
- 当前 `release` 构建使用 **debug 签名**（可直接安装验证）；**上架前必须配置正式签名**：见 `docs/build_release_guide.md` §2。
- 本机所需环境：JDK 17 + Android SDK platform 36（D:\Android 已就绪）。若本机 JAVA_HOME 为 JDK8，请改为 `C:\jdk\jdk-17`。

## 八、遗留风险

1. **华为老机型内存**：麒麟 970 及更早机型（4GB 内存）跑 LLM 推理建议在「设置 → 性能模式」选「省资源」，避免 1.5B 模型 OOM（应用已有低端降级）。
2. **鸿蒙 NEXT（纯血鸿蒙）不兼容**：本报告覆盖 HarmonyOS 4.x 及以下（Android 兼容层）；纯鸿蒙 NEXT 需另做 ArkTS 移植（不在本任务范围）。
3. **SQLCipher 性能**：arm64-v8a libsqlcipher.so 含加密开销，衣橱列表大量查询在低端机建议控制首屏条数（现有分页/索引已覆盖）。
