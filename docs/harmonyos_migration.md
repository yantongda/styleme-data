# StyleMe 鸿蒙 NEXT 移植文档

> 目标：将 StyleMe（Flutter，Android/iOS）完整移植为 **HarmonyOS NEXT（ArkTS 原生）** 实现。
> 原 Flutter 项目保持不变（`D:\StyleMe\` 根），鸿蒙工程位于 **`D:\StyleMe\harmonyos\`**。
> 兼容目标：HarmonyOS NEXT 5.0.0（API 12）及以上。代码均标注 `[API 12+]`。

---

## 一、移植范围与模块映射

### 1.1 第三方依赖映射（Flutter → 鸿蒙原生）

| Flutter 依赖 | 鸿蒙 NEXT 原生替代 | 状态 |
|:---|:---|:---:|
| flutter_riverpod（状态管理） | ArkUI 装饰器：`@State / @Prop / @Link / @Provide/@Consume / AppStorage` | ✅ 已用 |
| go_router（路由） | `Navigation + NavPathStack`（弃用 router.pushUrl） | ✅ 已用 |
| sqflite_sqlcipher（加密数据库） | `@kit.ArkData → relationalStore`（RDB，沙盒 S1 安全等级） | ✅ 已迁移 17 表 |
| shared_preferences | `@kit.ArkData → preferences` | ✅ 已封装 |
| flutter_secure_storage | `@kit.AssetStoreKit → asset`（AssetStorage 封装） | ✅ 已实现 |
| image_picker（相册） | `photoAccessHelper.selectPhotoUri`（MediaPickerService） | ✅ 已实现 |
| image_picker（相机） | `CameraKit PhotoSession`（CameraService + CameraCapture 页） | ✅ 已实现 |
| speech_to_text | `@kit.CoreSpeechKit → speechRecognizer`（VoiceService，离线 online:0） | ✅ 已实现 |
| flutter_tts | `@kit.CoreSpeechKit → textToSpeech`（VoiceService） | ✅ 已实现 |
| flutter_local_notifications | `reminderAgentManager`（定时归位提醒）+ `notificationManager`（即时） | ✅ 已实现 |
| llama_cpp_dart（本地 LLM） | 无原生等价；以**规则推荐**兜底（同 Android 现状） | ⏸️ 兜底 |
| crypto | `@kit.CryptoArchitectureKit → cryptoFramework` | 📋 未用到（见备注） |
| uuid | `@kit.ArkTS → uuid.generateUUID` | ✅ 已用 |

### 1.2 系统能力（module.json5 权限）

| 权限 | 用途 | 类型 | 状态 |
|:---|:---|:---|:---:|
| `ohos.permission.CAMERA` | 拍摄衣橱单品 | user_grant | ✅ 已声明 |
| `ohos.permission.MICROPHONE` | 本地语音交互 | user_grant | ✅ 已声明 |
| `ohos.permission.READ_IMAGEVIDEO` | 相册选图 | user_grant | ✅ 已声明 |
| `ohos.permission.PUBLISH_AGENT_REMINDER` | 定时归位提醒 | user_grant | ✅ 已声明 |
| 通知 | 即时通知（普通通知无需权限） | normal | ✅ 无需声明 |

> 隐私红线与 Android 版一致：全部数据仅存沙盒、无账号、零网络（电商开关默认关闭时无任何请求）。

### 1.3 数据库（17 张表全量迁移）

`entry/src/main/ets/db/DbHelper.ets` 已完成建表（与 Android `kDatabaseVersion=9` 一致）：

user_profile · wardrobe_items · recommendation_history · user_preferences · trend_cache ·
care_knowledge · beauty_products · makeup_rules · chat_sessions · storage_furniture ·
storage_zone · location_history · temporary_location · ecommerce_settings ·
ecommerce_products · ecommerce_events · model_versions（+ 9 个索引）

---

## 二、项目结构

```
harmonyos/
├── AppScope/
│   ├── app.json5                      # bundleName=com.styleme.app, versionCode/Name
│   └── resources/base/                # 应用级图标与名称
├── build-profile.json5                # 工程配置（compatibleSdkVersion 5.0.0(12)）
├── hvigorfile.ts                      # 构建入口（appTasks）
├── oh-package.json5                   # 工程级 ohpm 依赖（当前零三方依赖）
├── hvigor/hvigor-config.json5
└── entry/
    ├── build-profile.json5            # release 混淆配置
    ├── oh-package.json5
    ├── obfuscation-rules.txt
    └── src/main/
        ├── module.json5               # Ability + 权限声明（相机/麦克风/相册/提醒）
        ├── resources/                 # string/color/media/profile
        └── ets/
            ├── entryability/EntryAbility.ets
            ├── pages/                 # Index · Home · Wardrobe · ItemDetail · AddItem
            │                          # · Settings · CameraCapture · ZoneAnnotation
            ├── model/                 # WardrobeItem · UserProfile · TemporaryLocation · StorageModels
            ├── db/DbHelper.ets        # RDB 17 表 + CRUD
            ├── service/               # PermissionService · AssetStorage · MediaPickerService
            │                          # · CameraService · VoiceService · NotificationService
            │                          # · TempLocationService
            └── common/                # Prefs · Constants · TextInputDialog
```

---

## 三、本机构建与验证（需 DevEco Studio）

> 本 Agent 环境无法访问华为开发者站点（防火墙屏蔽），**无法代跑构建**；以下为本机步骤。

### 3.1 环境准备

1. 安装 **DevEco Studio 5.0+**（HarmonyOS NEXT）：https://developer.huawei.com/consumer/cn/deveco-studio/
2. 首次启动按向导安装 **HarmonyOS SDK（API 12）** 与 **ohpm**。
3. 打开工程：`File → Open → 选择 D:\StyleMe\harmonyos`。
4. 自动执行 `ohpm install`（当前零三方依赖，直接跳过）。

### 3.2 构建

```bash
cd D:\StyleMe\harmonyos
# 命令行构建（也可用 IDE：Build → Build HAP(s)/APP(s)）
hvigorw assembleHap --mode module -p module=entry@default --no-daemon
# 产物：entry/build/default/outputs/default/entry-default-signed.hap
```

**一键构建脚本**：`harmonyos\build_hap.bat`（Windows，DevEco Studio 就绪后双击或命令行运行）：

```bash
build_hap.bat          # debug 模式（默认）
build_hap.bat release  # release 模式（含混淆）
```

> 说明：本 Agent 环境因防火墙屏蔽华为开发者站点（DevEco Studio 下载 403）且无 HarmonyOS SDK，**无法直接生成 HAP**。脚本已就绪，本机安装 DevEco Studio 5.0+ 后即可一键出包。

### 3.3 真机/模拟器验证清单

| 项 | 预期 |
|:---|:---|
| 启动 | 底部三 Tab（首页/衣橱/设置）正常渲染；**首次启动弹隐私协议** |
| 首页 | 显示在柜单品数；空衣橱有引导文案；**推荐卡片点击语音播报** |
| 衣橱 | 分类筛选切换；**按住 🎤 语音搜索**（说出单品名） |
| 新增 | 填写信息 + **相册选图 / 相机拍摄** → 保存 → 列表出现（含图片） |
| 详情 | 属性展示、记录穿着 +1、删除回退、**放入临时位置 → 30 分钟后归位提醒** |
| 设置 | 性能模式/语音/电商开关持久化；**开发模型路径输入框**（长按版本号或点击行）；隐私政策；**位置标注入口** |
| 位置标注 | 选家具照片 → 点击照片标注分区（归一化坐标落库） |
| 权限 | 相机/麦克风/相册/提醒按需弹窗并说明用途 |

### 3.4 编译注意点（CameraKit / 语音 / 通知）

- **CameraKit**：`photoOutput.on('photoAvailable')` 回调中 `photo.main` 为 `image.Image`，经 `ImagePacker.packing` 转 JPEG 写沙盒；**拍照后必须 `photo.release()`**；页面销毁务必 `CameraService.stopSession()`（stop→release 全链路），否则相机被占用。
- **语音**：ASR 用 `online: 0` 离线识别；`init → setListener → startListening → finish → release` 顺序执行；`startListening` 前需 MICROPHONE 权限；页面退出 `aboutToDisappear` 中 `releaseAsr/releaseTts` 防泄漏。
- **通知**：`reminderAgentManager.publishReminder` 需 `ohos.permission.PUBLISH_AGENT_REMINDER`（user_grant，运行时请求）；被拒时降级为 `notificationManager.publish` 即时通知（`requestEnableNotification` 引导开启）。
- **相册**：`selectPhotoUri` 返回 `file://media/...` URI，用 `fs.openSync(uri, READ_ONLY)` 读取后写沙盒 `filesDir/wardrobe/`；`Image` 显示用 `file://绝对路径`。
- 上述能力若因 SDK 版本差异报错（如参数结构调整），按 DevEco 报错提示微调即可，逻辑层已隔离在 `service/`。

---

## 四、遗留事项（处理状态）

| 事项 | 说明 | 状态 |
|:---|:---|:---:|
| 图片能力 | 相册选图（MediaPickerService）+ 相机（CameraService + CameraCapture 页）接入 AddItem | ✅ 已实现 |
| 语音交互 | speechRecognizer（衣橱语音搜索）+ textToSpeech（首页推荐播报） | ✅ 已实现 |
| 安全存储 | AssetStoreKit → AssetStorage 封装（含幂等 put/get/remove） | ✅ 已实现 |
| 通知 | reminderAgentManager 定时归位提醒 + notificationManager 即时兜底 | ✅ 已实现 |
| 推荐引擎 | 规则推荐兜底；LLM 文案生成待鸿蒙原生 llama 方案（无原生等价，保持兜底） | ⏸️ 保持兜底 |
| 位置指引 | ZoneAnnotation 页：家具照片 + 点击标注归一化坐标分区 | ✅ 已实现 |
| 隐私合规 | 首次启动隐私协议弹窗（Index）+ 设置页隐私政策入口；**AGC 隐私标签上架时填写** | ✅ 弹窗已实现 |
| 开发模型路径 | TextInputDialog（CustomDialog）替代 AlertDialog，支持输入 | ✅ 已实现 |
| 相机预览异常 | 真机无后置摄像头/权限拒绝 → 页面提示并返回 | ✅ 已处理 |
| 语音识别精度 | 离线 ASR 受系统模型影响，可接受时再评估 | 📋 观察 |

---

## 五、ArkTS 迁移要点记录（踩坑预留）

- **禁止项**：`var` / `any` / `unknown` / 解构赋值 / 函数表达式 / `for...in` / 嵌套函数 / 运行时增删属性。泛型必须显式标注。
- **@Prop/@State 属性名冲突**：`width/height/onClick/borderRadius/fontSize` 等 13 个高频名与 ArkUI 基类方法冲突，组件内属性已改用 `itemWidth/outerMargin/handleTap` 等别名。
- **路由**：用 `Navigation + NavPathStack`（`@Provide('pathStack')` 跨组件共享，子页面 `@Consume`），`router.pushUrl` 在 API 26 已移除。
- **列表**：>100 条用 `LazyForEach` + `IDataSource`，`ForEach` 必须提供唯一键。
- **上下文**：`this.getUIContext().getHostContext()` 获取 UIAbilityContext，避免 `globalThis`/`getContext(this)`。
- **组件通信**：跨组件用 `@Provide/@Consume`；跨页面共享状态用 `AppStorage`。
- **对话框输入**：`AlertDialog` 不支持输入框，用 `@CustomDialog` + `CustomDialogController`（builder 闭包可引用 `this` 成员方法，官方模式）。
- **性能**：build() 内不做计算与对象创建；`aboutToDisappear` 清理 Timer/相机会话/语音引擎/订阅（避免泄漏）。
- **拍照/语音/提醒等原生能力**：统一封装在 `service/` 层，页面只调方法；真机验证前先在 DevEco 编译确认 SDK 版本 API 签名一致。
