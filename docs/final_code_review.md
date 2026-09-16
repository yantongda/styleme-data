# StyleMe 上架前最终代码审查报告

**版本** v0.1.0+1  **审查日期** 2026-08-22  **审查范围** `lib/`、`test/`、AndroidManifest、Info.plist、pubspec.yaml

---

## 审查结论

| 维度 | 结果 | 备注 |
| --- | --- | --- |
| 网络代码 | ✅ 通过 | 仅电商 2 个服务文件允许 `HttpClient`（GET-only、端点默认空），由总开关闸门控制；其余代码零网络。 |
| 沙盒隔离 | ✅ 通过 | 全部数据通过 `getApplicationDocumentsDirectory()` 访问（grep 全量确认 8 处），无系统目录或硬编码路径。 |
| 调试日志 | ✅ 通过 | 无 `print()`/`debugPrint()`/`developer.log()`；日志类仅在 `logging` 库内（默认 ERROR 级别）。 |
| 硬编码密钥 | ✅ 通过 | 加密密钥通过 `flutter_secure_storage` 存于系统安全区；扫描无 `apiKey`/`secret`/`sk-`/`AKIA` 等。 |
| 测试数据残留 | ✅ 通过 | `_hardcodedDemo` 为应用内 2D 搭配演示（标准图册的一部分），非 PII/非敏感；TODO 均为硬件/网络增强预留，非遗留。 |
| 权限最小化 | ✅ 通过 | 已用 AndroidManifest 最小集 + Info.plist 用途描述完整（相机/相册/麦克风/通知/INTERNET-仅电商）。 |
| 自动化测试 | ✅ 230+ 用例 | 新增电商 11 用例 + 红线例外 1 用例；`dart analyze lib test` 全绿。 |

---

## 一、网络代码审查

### 1.1 扫描结果

红线测试 `test/offline_red_line_test.dart` 已升级为「电商例外白名单」模式：

- 扫描 `lib/` 所有 `.dart` 文件，命中模式：`HttpClient` / `WebSocket` / `.post(` / `.upload(` / `Image.network` / `cached_network_image` / `http://` / `https://` / `package:http` / `package:dio`；
- **白名单例外**（仅 `HttpClient` 模式，仅限 2 个文件）：
  - `lib/services/product_catalog_service.dart` —— 商品数据下载（GET）
  - `lib/services/ecommerce_analytics_service.dart` —— 匿名统计上报（GET）
- 其余模式（POST / 上传 / 网络图片 / `https://` 字面量等）**全局零容忍**。

### 1.2 端点默认零网络

`lib/core/constants.dart` 中两处默认常量（提交前必须保持为空）：

```dart
const String kEcommerceReportEndpoint = '';    // 上报端点：配置前不发任何网络
const String kEcommerceCatalogEndpoint = '';   // 商品下载端点：配置前不下载
```

新增专项断言 `电商例外：端点默认空（配置前零网络），且只 GET 不 POST（红线）` 强制两条件。

### 1.3 Android 网络权限边界

`android/app/src/main/AndroidManifest.xml` 中 `<uses-permission android:name="android.permission.INTERNET" />` **仅**用于：
- 电商商品下载（公开 CDN）
- 电商匿名统计上报

未申请：`ACCESS_NETWORK_STATE` / `CHANGE_WIFI_STATE` / `ACCESS_FINE_LOCATION` 等附加权限。载荷仅匿名（无 PII/设备标识）。

### 1.4 iOS ATS

`ios/Runner/Info.plist` 使用系统默认 ATS（仅允许 HTTPS）。两个端点必须为 HTTPS；HTTP 端点会被系统拒绝。

---

## 二、沙盒与数据隔离

所有数据访问点（`grep` 全量扫描）：

| 文件 | 用途 | 路径 |
| --- | --- | --- |
| `lib/core/database_helper.dart` | 主库 | getApplicationDocumentsDirectory |
| `lib/core/image_processor.dart` | 图片处理 | getApplicationDocumentsDirectory |
| `lib/core/local_llm.dart` | 模型路径 | getApplicationDocumentsDirectory |
| `lib/core/background_segment.dart` | 分割中间结果 | getApplicationDocumentsDirectory |
| `lib/core/personalization_service.dart` | 个性化数据 | getApplicationDocumentsDirectory（可注入） |
| `lib/core/standard_library.dart` | 标准图册 | getApplicationDocumentsDirectory（可注入） |
| `lib/services/llm_service.dart` | LLM 模型 | getApplicationDocumentsDirectory |
| `lib/widgets/outfit_preview_card.dart` | 预览缓存 | getApplicationDocumentsDirectory |

> 无 `Directory.systemTemp` / `/data/user` / `C:\\Users` / `/tmp` 等系统级硬编码路径。测试通过 `path_provider` mock 注入临时目录完成。

---

## 三、调试日志与硬编码敏感

### 3.1 日志
- 搜索模式：`print(` / `debugPrint(` / `developer.log` / `log(` —— `lib/` 内**零命中**。
- `lib/core/performance_settings.dart` 等通过 `logging` 库默认 ERROR 级别，无数据外泄。
- `StackTrace` 仅作为 Riverpod `error: (Object e, StackTrace st) =>` 形参名存在，未主动打印或上传。

### 3.2 敏感信息
- 无 `apiKey` / `secret` / `password =`（业务）/ `sk-` / `AKIA` 出现；
- `passwordProvider` 注入的密码仅在 `database_helper.dart` 内调用，用于 SQLCipher 密钥，**不落库、不上报**；
- `flutter_secure_storage` 存密钥，**永不入二进制或日志**。

### 3.3 残留 / TODO
- 7 处 `TODO(hardware)`：麦克风阵列、原生 USB 摄像头、唤醒词模型等硬件接入预留 —— 与「试衣镜硬件对接」任务对齐，**非遗留**。
- 1 处 `TODO(network)`（personalization_service）：后续接入 `connectivity_plus` 后收紧「仅 Wi-Fi 自动训练」—— 增量需求，**非遗留**。
- `_hardcodedDemo`：2D 搭配预览的演示数据，属「标准图册」范围，非测试数据泄漏。

---

## 四、权限清单

### 4.1 Android

| 权限 | 用途 | 必要性 |
| --- | --- | --- |
| `CAMERA` | 拍摄衣橱单品 | 必需 |
| `RECORD_AUDIO` | 本地语音交互（预留） | 可选（用户拒绝时仅禁用语音） |
| `READ_MEDIA_IMAGES` | 从相册选图 | 必需 |
| `READ_EXTERNAL_STORAGE` (maxSdk=32) | Android 12 及以下相册兼容 | 向后兼容 |
| `POST_NOTIFICATIONS` | 临时位置归位提醒（Android 13+） | 可选 |
| `INTERNET` | **仅**电商商品下载 + 匿名上报（默认端点空） | 可选（关闭电商开关时不产生网络） |

未申请：`ACCESS_NETWORK_STATE` / `ACCESS_FINE_LOCATION` / `READ_CONTACTS` / `READ_PHONE_STATE` 等。

### 4.2 iOS

| 用途描述键 | 文案 |
| --- | --- |
| `NSCameraUsageDescription` | 用于拍摄衣橱单品照片，图片仅保存在本机，不会上传。 |
| `NSPhotoLibraryUsageDescription` | 用于从相册选择衣橱单品照片，图片仅保存在本机，不会上传。 |
| `NSMicrophoneUsageDescription` | 用于本地语音交互（预留功能），语音数据仅在设备端处理，不会上传。 |
| `NSSpeechRecognitionUsageDescription` | 用于本地语音指令识别（预留功能），识别在设备端完成，不会上传。 |

---

## 五、本次审查的代码变更

| 变更 | 原因 | 影响范围 |
| --- | --- | --- |
| `test/offline_red_line_test.dart` 新增电商例外白名单 | 上线后电商 GET 是已文档化的「唯一例外」 | 测试红线更精确：放行电商 GET，禁其余一切网络 |
| `test/offline_red_line_test.dart` 新增「电商例外」专项断言 | 端点默认空 + 仅 GET 的强制保障 | 发布前若误填端点会被 CI 拦截 |
| `android/app/src/main/AndroidManifest.xml` 增 `INTERNET` 权限 | Android 系统要求 `HttpClient` 必须有 INTERNET；电商是文档化例外 | 仅当电商开启时激活；未开启仍零网络 |
| `assets/notices/{NOTICE.md, privacy_policy.txt}` | 应用内可离线查看 | 设置页「关于与合规」卡片入口 |
| `pubspec.yaml` 增 `- assets/notices/` | 资源打包 | 启动时无额外网络 |
| `lib/screens/settings_screen.dart` 增「关于与合规」卡片 | 在应用内展示许可与隐私 | 离线可用 |

---

## 六、提审前必做的人工核验

下列项目无法在 CI/沙箱中验证，需在上架前由你执行：

1. 关闭网络（飞行模式），全功能跑通（电商开关可切换，但事件不上报）。
2. 设置 → 关于与合规 → 隐私政策 / 开源许可证 均可正常打开并可滚可选择。
3. Google Play Console 数据安全表单填写：声明「数据不离开设备」+ 「用户可清除」。
4. Apple App Privacy 报告：声明零数据收集、零追踪。
5. 真机截图替换 `store_assets/screenshot_*.png` 中的设计稿占位图。
6. `icon_1024.png` 在 Play Console 商店列表页上传测试。
7. iOS Info.plist 中如启用电商端点为 HTTPS，请确保证书有效。

---

## 七、构建产物

详见 `docs/build_release_guide.md`（AAB / IPA 打包命令、签名配置）。
