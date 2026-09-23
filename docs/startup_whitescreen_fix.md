# 启动白屏问题：根因与修复（2026-09-23）

> 现象：release APK 安装到 HONOR 7X 后，打开应用仅显示纯白，无启动页图标、无任何 UI。
> 结论：**既有架构缺陷**（非本次未提交改动引入），已在 1.1.2+3 修复。

---

## 1. 根因

`main()` 把「会弹运行时权限对话框的异步初始化」排在 `runApp()` **之前**：

```dart
// 修复前（错误）
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ...
  await PerformanceSettings.instance.init();
  await PersonalizationService.instance.init();
  await NotificationService.instance.init();
  await PiperTtsService.instance.initialize();   // ← 内部 await 麦克风权限
  runApp(...);                                    // ← 永远到不了
}
```

调用链：

```
main()
 └─ await PiperTtsService.instance.initialize()
     └─ await VoiceService.instance.initialize()
         └─ await PermissionService.instance.requestMicrophone()   ← 弹系统对话框
             └─ await PermissionHelper.request(AppPermission.microphone)
                 └─ await Permission.microphone.request()          ← 等待用户点击
```

### 为什么表现为白屏

| 阶段 | 系统状态 |
|---|---|
| `runApp` 未执行 | Flutter **未渲染任何一帧** |
| Activity 已创建 | 只显示 `LaunchTheme` 的 `launch_background`（纯白） |
| `await request()` 等待中 | 主 isolate 事件循环继续，但 UI 无内容可画 |

即：**首帧渲染被权限对话框阻塞**。三档后果：

1. 权限框正常弹出 → 用户点掉后才继续 → 「先白一会儿再进 App」（轻度）
2. 权限框弹出但被 ROM 启动窗口遮挡 → 用户看不见 → 长时间白屏（中度）
3. EMUI 在 Activity 未 `onResume` 时**不弹框**且不回回调 → `await` **永久挂起** → 永久白屏（重度，本机命中）

### 为什么旧用户不复现

`PermissionHelper.request()` 首行是 `check()`：**已授权直接返回，不弹框**。

```dart
final PermissionResult before = await check(kind);
if (before == granted || before == unsupported) return before;   // ← 旧用户走这里
```

因此：
- 之前装过、已授权麦克风的设备 → 不弹框 → 不白屏
- **全新安装 / 清除数据 / 换手机 → 权限重置 → 首次启动必白屏**

这解释了「以前能跑，现在白屏」的错觉 —— 不是代码变了，是**权限状态变了**。

---

## 2. 修复

### 2.1 启动顺序铁律（`lib/main.dart`）

**`runApp` 必须尽早执行，且不得被任何 `await` 挡在前面。**

新结构：

```dart
Future<void> main() async {
  BootLog.installGlobalHandlers();               // 全局错误捕获最先装

  final binding = WidgetsFlutterBinding.ensureInitialized() as WidgetsFlutterBinding;
  binding.imageCache..maximumSize = 200..maximumSizeBytes = 100 * 1024 * 1024;

  // 只做同步、无阻塞的注册
  _safeSync('modelManager.registerObserver', ModelManager.instance.registerObserver);
  _safeSync('networkType.installProbe', installPlatformNetworkTypeProbe);

  // ★ 先把 UI 挂起来 —— 此后任何失败都只影响功能，不会白屏
  runApp(const ProviderScope(child: StyleMeApp()));

  // 异步初始化全部移到首帧之后（best-effort）
  unawaited(_bootstrapAfterFirstFrame());
}
```

`_bootstrapAfterFirstFrame()` 内部：
1. `await` 首帧提交（`addPostFrameCallback` + 3s 超时兜底）
2. 再依次执行 5 个异步初始化，每个由 `BootLog.step` 独立包 try-catch

### 2.2 启动期不申请麦克风（第二道防线）

`VoiceService.initialize()` 新增 `requestPermission` 参数：

```dart
Future<bool> initialize({bool requestPermission = true}) async {
  if (_initialized) return true;

  if (!requestPermission) {
    // 静默预热：只配置 TTS + 预热识别器，不碰权限
    await ensureTtsReady();
    await warmUpAsr();
    return true;
  }
  final bool micGranted = await PermissionService.instance.requestMicrophone();
  ...
}
```

`PiperTtsService.initialize()` 透传该参数；`main()` 传 `requestPermission: false`：

```dart
await BootLog.step('piperTts.initialize',
    () => PiperTtsService.instance.initialize(requestPermission: false));
```

麦克风权限延后到**用户首次主动按住说话**（`startListening` → `initialize()`）时申请 —— 那时 Activity 已在前台，对话框必定可正常显示。

### 2.3 启动日志落盘（`lib/services/boot_log.dart`）

release 包看不到控制台，白屏时无现场可取。新增 `BootLog`：

- `installGlobalHandlers()` —— `FlutterError.onError` + `PlatformDispatcher.instance.onError`
- `mark(stage)` —— 带毫秒时间戳的阶段记录
- `step(stage, action)` —— **执行并吞掉异常**，失败不中断启动
- 落盘位置：`getApplicationDocumentsDirectory()/boot_log.txt`
- 单文件上限 64KB，超出后截断重写
- **零网络、不申请权限、写盘失败静默**

设备取回方式：`设备文件管理器 → Android/data/com.styleme.app/files/`（Android 11+ 需用「文件」App 的 Android/data 入口），或用 `adb pull`。

---

## 3. 验证要点

修复后需在**权限未授予**的干净环境验证（关键：必须清数据或全新安装）：

```bash
adb shell pm clear com.styleme.app        # 清除数据（权限一并重置）
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

预期：
1. 打开后**立即**看到启动页（紫色衣架图标 + "StyleMe"），**不再是纯白**
2. 随后进入语音首页
3. 首次点麦克风时才弹权限框
4. `boot_log.txt` 中 `main.enter` → `runApp.called` → `bootstrap.done` 顺序完整、无 `FAILED`

---

## 4. 排查方法论（可复用）

release 白屏的定位顺序：

| 步骤 | 排除项 | 手段 |
|---|---|---|
| 1 | R8 混淆 | 查 `build.gradle.kts` 有无 `isMinifyEnabled true` |
| 2 | 资源缺失 | 解压 APK 点 `flutter_assets/` 条目 |
| 3 | native 库缺失 | 点 `lib/<abi>/` 下 `.so` |
| 4 | 编译期错误 | `flutter analyze`（本次：No issues） |
| 5 | **启动期阻塞** | **审 `main()`：`runApp` 前有几个 `await`？哪个会等用户？** |
| 6 | 运行期异常 | 装全局错误捕获 + 落盘日志 |

**第 5 步是本次的关键**。思维定式容易盯着「新改的代码」，但真凶是**一直存在、只在特定状态触发的顺序问题**。

判据速查：**白屏但能听到系统提示音/看到状态栏变化 → `runApp` 未执行**（若已执行，至少渲染出启动页背景色与图标）。

---

## 5. 相关文件

| 文件 | 变更 |
|---|---|
| `lib/main.dart` | 重写启动顺序；`runApp` 提前；分步容错 |
| `lib/services/boot_log.dart` | **新增**：启动日志 + 全局错误捕获 |
| `lib/services/voice_service.dart` | `initialize({bool requestPermission = true})` |
| `lib/services/piper_tts_service.dart` | `initialize({bool requestPermission = true})` 透传 |
