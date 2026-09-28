# 设置页文字竖排 + 「声音出不来」根因与修复（2026-09-23）

真机（HONOR / HarmonyOS 4.x，release 通用 APK `1.1.2+3`）用户反馈两条：

1. 设置页大面积**文字竖排成一列**（「LM(Qwe…」每行一个字）；
2. **声音出不来**。

---

## 一、文字竖排：`ButtonStyle.minimumSize` 是「强制尺寸」而非「下限」

### 现象

设置页「模型管理」卡片内：

- 「当前模型」右侧应为 `Qwen2.5-1.5B（预置版）`，实际渲染成
  `Q` / `w` / `e` / `n` … 每行一个字；
- 「图像分割」右侧、底部说明文字同样竖排。

### 根因

`ButtonStyleButton`（`FilledButton` / `OutlinedButton` / `TextButton` 的基类）
在布局阶段实际执行的是：

```dart
final BoxConstraints effectiveConstraints =
    constraints.enforce(visualDensityConstraints);
final BoxConstraints combined =
    effectiveConstraints.constrain(minimumSize);   // ← 关键
```

`constrain` 的语义是**把范围钳到该值内**，即把 `minimumSize`
当成 **tight 目标尺寸**，而不是「不小于」。于是：

```
Row(
  children: [
    Expanded(child: AppButton(label: '立即学习')),   // 给 tight 宽度 = 剩余空间
    SizedBox(width: 12),
    Expanded(child: Text('当前模型 Qwen2.5-1.5B（预置版）')),
  ],
)
```

- `Expanded` → 按钮拿到 **tight** 宽度约束（如 194）；
- 按钮内部 `constrain(Size(64, 48))` → 又把这个 tight 约束压回 **64**；
- 结果整行宽度缩到 ~64 + 12 + 194 之外的布局被连带影响；
- 兄弟 `Text` 实际可用宽度只剩下几个像素 → 中文**逐字换行**。

### 受影响的三处（全部修掉）

| 文件 | 原值 | 问题 |
| :--- | :--- | :--- |
| `lib/widgets/app_button.dart` | `Size(64, 48)` | 所有 `AppButton` 宽度锁死 64dp |
| `lib/widgets/app_button.dart` | `compact` → `Size(48, 40)` | 密集行按钮宽度锁死 48dp |
| `lib/app.dart` | 全局 `Size(48, 48)` | 所有 Material 原生按钮宽度锁死 48dp |
| `lib/utils/error_feedback.dart` | 冗余 `styleFrom` | 同源隐患，一并清理 |

### 修复原则

> **不许给 `ButtonStyle.minimumSize` 传带宽度（非 0）的尺寸。**

- 高度基线：`minimumSize: Size(0, 48)` 只约束高度 —— 高度被锁定不影响横向布局；
- 宽度：交给父约束与文案自然撑开；
- 需要等宽并排 → 调用方用 `Expanded`；
- 需要撑满 → `AppButton(expand: true)`（`SizedBox(width: double.infinity)`）。

`AppButton` 内部实现改为：

```dart
const ButtonStyle baseStyle = ButtonStyle(
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  padding: WidgetStatePropertyAll<EdgeInsetsGeometry>(
    EdgeInsets.symmetric(horizontal: 12),
  ),
);
// ...
if (widget.expand) {
  button = SizedBox(width: double.infinity, child: button);
} else {
  button = ConstrainedBox(
    constraints: BoxConstraints(minWidth: minWidth, minHeight: minHeight),
    child: button,
  );
}
```

`ConstrainedBox` 是真正的「不小于」语义，命中框仍是 ≥48dp，
但不再挟持父布局的宽度。

### 全局主题额外加保险

```dart
const ButtonStyle _minTapTargetStyle = ButtonStyle(
  minimumSize: WidgetStatePropertyAll<Size>(Size(0, 48)),
  maximumSize: WidgetStatePropertyAll<Size>(Size.infinite),
);
```

`ButtonStyleButton` 会把 `minimumSize` 与 `maximumSize` **一并**并入生效
约束，显式放开 `maximumSize` 可封死主题链上游残留的宽度上限。

### 回归测试

`test/app_button_test.dart` 新增两例：

1. `Expanded 内不挟持父布局宽度（防止同行文本按字换行）`
   —— 400dp 宽行内，按钮宽度必须 > 150（而非退化成 64），
   同行文本宽度必须 > 120（而非个位数）；
2. `非 expand 时宽度由文案自然撑开，不再锁死在最小值`
   —— 「清除模型缓存」按钮宽度必须 > 64。

---

## 二、「声音出不来」：两条通道都缺，但设置页写死「系统原生」

### 现象

设置页「模型管理」显示：

- `离线神经音色` → 未下载（`models/tts/` 不存在）；
- `语音识别/合成` → 写死的「系统原生（端侧 onDevice + flutter_tts）」；
- 用户点击播报 → **无声**。

### 根因（两层）

1. **能力展示失真**：`_InfoRow('语音识别/合成', ...)` 是 `const` 硬编码字符串，
   与真实能力无关。用户据此以为「应用支持播报」，实际两只通道皆缺。
2. **启动期静默预热不可靠**：白屏修复（`cb1faf1`）后，启动期走
   `PiperTtsService.initialize(requestPermission: false)` →
   `VoiceService.ensureTtsReady()`。该路径依赖 `flutter_tts` 原生侧异步
   回调（`setLanguage` 等），在部分 ROM 上静默失败（项目内
   **方案 B** 早已记录此风险）。失败被 `catch (_)` 吞掉，
   `_ttsReady` 仍为 `false`，但 UI 完全不知道。

### 修复：把「能不能出声」变成可观测事实

`lib/services/sherpa_tts_service.dart` 新增两个**只读**探测
（不发声、不申请权限，可安全在启动期与设置页调用）：

```dart
/// 模拟最短合成，识别「模型已加载但产出空音频」的假就绪。
(bool, String) selfCheck();

/// getEngines 非空才算设备真装有系统 TTS 引擎。
Future<bool> probeSystemTtsEngine();
```

`lib/services/piper_tts_service.dart` 汇聚为统一结论：

```dart
Future<(bool, String, String)> probeReadiness();
// → (是否可发声, 中文描述, 命中通道)
```

判据与 `TtsChain` 的降级顺序一致：神经音色 → 系统 TTS → 文字兜底。

接线：

| 位置 | 作用 |
| :--- | :--- |
| `lib/main.dart` → `BootLog.step('tts.readiness')` | 结论落盘 `boot_log.txt`，release 下第一现场证据 |
| `lib/screens/settings_screen.dart` | 「离线神经音色」「播报能力自检」两行如实展示 |

### 并发坑（本次踩到并修掉）

首版实现里 `probeSystemTtsEngine()` 先置 `_systemTtsProbed = true` 再
`await`，await 期间若有第二次调用进来，会读到「已探测」但结果仍为 `null`
→ 空断言崩溃。`ui_responsiveness_test` 稳定复现。

修法：**先算出结果、再写缓存**。

```dart
final bool? cached = _systemTtsAvailable;
if (cached != null) return cached;
bool available;
try { ... } catch (_) { available = false; }
_systemTtsAvailable = available;
return available;
```

---

## 三、验证

| 项目 | 结果 |
| :--- | :--- |
| `flutter analyze`（改动 7 文件） | **No issues found** |
| 全量 `flutter test` | **798 通过 / 5 跳过 / 0 失败** |
| 布局相关专项（6 文件 37 例） | 全部通过 |
| 原基线对比 | 767/5/1 → 798/5/0（+31，含新增 2 例回归；既有日期用例亦通过） |

---

## 四、兜底计时器必须可取消（回归修复）

### 症状

修好无声问题后，全量测试出现 4 例失败：

```
item_popup_dialog_test.dart: 弹窗渲染：名称/属性/按钮/进度条齐全
item_popup_dialog_test.dart: 5 秒倒计时自动关闭
item_popup_dialog_test.dart: 点击弹窗暂停倒计时，再次点击继续
voice_home_screen_test.dart: 语音录入向导渲染无溢出（描述步 + 取消按钮）
```

```
A Timer is still pending even after the widget tree was disposed.
Pending timers:
Timer (duration: 0:00:14.000000, periodic: false), created:
#5  VoiceNotifier.speakAndUpdate (voice_provider.dart:343)
#6  _ItemPopupDialogState._speakItemInfo (item_popup_dialog.dart:88)
```

### 根因（两层，都要修）

**第 1 层：不可取消的计时器。**

`_verifyInvariants`（`flutter_test/src/binding.dart`）在 widget 树销毁后校验
`!timersPending`。而兜底窗口是 **8~35 秒**，弹窗只活 5 秒、语音向导也只活
几百毫秒 —— 页面销毁时计时器**必然**还在挂。

**第 2 层（真正让它「来不及取消」的原因）：在 `await speak()` 后取消。**

```dart
// ❌ 反例
try {
  await PiperTtsService.instance.speak(content);   // 测试环境：几十秒才返回甚至永不返回
} finally {
  guardTimer.cancel();                             // 永远执行不到
}
```

`speak()` 内部依次尝试**神经音色 → 系统 TTS**，两条路都要走插件通道。
测试环境无插件宿主 → 要么挂起，要么抛错重试。把它 `await` 住，
`finally` 就等于不存在。

### 修法（三条同时上）

1. **播报「发射后不管」** —— 去掉 `await`，改 `unawaited(...).then/.catchError`
   收尾。函数立即返回，状态回落完全交给回调 + 计时器：

```dart
unawaited(
  PiperTtsService.instance.speak(content)
      .then<void>((_) { cancelSpeakGuard(); /* 幂等落 idle */ })
      .catchError((Object e, StackTrace st) {
        cancelSpeakGuard();
        AppLog.e('tts', '播报异常', e, st);
      }),
);
```

2. **计时器持有句柄 + 公开取消 API**：

```dart
Timer? _speakGuardTimer;

void cancelSpeakGuard() {
  _speakGuardTimer?.cancel();
  _speakGuardTimer = null;
}
```

   同时 `speakAndUpdate` 开头先 `_speakGuardTimer?.cancel()`，
   避免连续播报时旧计时器把新播报的状态误落 idle。

3. **页面 `dispose` 里取消** —— 所有会触发自动播报的页面都要接。

### 连带踩的坑：`dispose` 里不能用 `ref`

第一版直接在 `dispose()` 里写 `ref.read(voiceProvider.notifier)`，测试立刻变成：

```
StateError: Bad state: Cannot use "ref" after the widget was disposed.
```

Riverpod 在 widget 销毁后禁用 `ref`。必须**在 `initState` 里提前抓一份**：

```dart
VoiceNotifier? _voiceNotifier;

@override
void initState() {
  super.initState();
  _voiceNotifier = ref.read(voiceProvider.notifier);   // 提前抓
  ...
}

@override
void dispose() {
  _voiceNotifier?.cancelSpeakGuard();                  // 安全
  super.dispose();
}
```

### 需要接线的页面（凡是启动后自动播报的都要）

| 文件 | 触发点 |
| :--- | :--- |
| `lib/widgets/item_popup_dialog.dart` | `initState` → 后帧播报单品信息 |
| `lib/screens/voice_capture_flow.dart` | `initState` → 400ms 后播报第一步 |

其余页面（`location_screen` / `mirror_screen` / `organize_screen` /
`voice_home_screen` / `first_run_guide`）的播报由**用户操作**触发，
页面存活时间远长于兜底窗口，暂不接线；若后续出现同类泄漏按同一模式补。

---

## 五、可复用的排查方法论

### 「A Timer is still pending even after the widget tree was disposed」

这类失败的通用排查顺序：

1. **看栈里的 `created:` 一行** —— 它直接给出计时器是**谁**创建的，
   不要从失败点往回猜；
2. **算时间账** —— 计时器 duration（14s）对比页面存活时长（5s / 0.6s），
   若前者远大于后者，一定是「页面销毁时计时器仍在挂」；
3. **找为什么没被 cancel** —— 常见两种：
   - 压根没写 `cancel`（缺 `dispose` 钩子）；
   - 写了但在 **`await` 之后**（await 不返回 → `finally`/后续永不执行）；
4. **确认取消钩子里没有非法调用** —— 本例中 `ref` 在 disposed 后不可用，
   必须提前抓引用。

### 「文字竖排 / 一行一个字」

按以下顺序排：

1. **是否在 `Row` 里** —— 竖排是「宽约束被压到极窄」的典型征兆；
2. **同 `Row` 内是否有 Material 按钮** —— 查 `ButtonStyle.minimumSize` /
   `fixedSize` / `maximumSize` / `SizedBox(width:)` 是否钉死了宽度；
3. **确认 `Expanded` / `Flexible` 是否真的生效** —— `Expanded` 只保证
   拿到 tight 约束，子组件仍可自行收窄；
4. **排查 `IntrinsicWidth` / `Table` / 自定义 `RenderBox`** ——
   它们会绕过 `Expanded` 协商。

### 「设置页/界面说可用，实际不可用」

UI 上的能力声明**必须是异步探测的结果**，不能是硬编码字符串。
凡是「××引擎已就绪」类文案，都要能回答：**谁探测的、失败长什么样**。

### 「release 下无从下手」

优先建**启动期分步落盘日志**（本项目：`BootLog` + `boot_log.txt`）。
把「需要区分的两种失败」变成两条不同的日志行，
比事后加日志重打一版快得多。

---

## 六、「测试播报显示已发声但没听到」—— 华为系统 TTS 误判（2026-09-28）

### 症状

华为 Pura 70 Pro+（HarmonyOS 4.x）真机：设置页「测试播报」按钮结果
显示「**已通过 xx 通道发声**」，但耳朵没听到任何声音。

### 根因（三层叠加）

**第 1 层 —— 平台误判（根因）**

HarmonyOS 4.x 的 `/system/build.prop` **没有** `harmony`/`harmonyos`/`hmos`
/`hongmeng` 特征串（只含 `HUAWEI`）。`PlatformProfileDetector` 的
`harmonyHit=false`、`huaweiHit=true` → `os` 落在 `AppPlatform.android`。

而 `PlatformProfile.hasSystemTts` 只看 `os`：

```dart
// ❌ 只看 os：华为（os=android 误判）被当成「有系统 TTS」
bool get hasSystemTts => os == AppPlatform.ios || os == AppPlatform.android;
```

**第 2 层 —— 降级链误报已发声**

`TtsChain` 的 `SystemTtsProvider.checkAvailability` 依据 `hasSystemTts=true`
判可用 → 走 flutter_tts（华为无标准 TTS 引擎，静默无声）。更糟的是
`NeuralTtsProvider.speak` / `SystemTtsProvider.speak` **无条件返回
`spoken=true`**，降级链把「无声」当「已发声」。

**第 3 层 —— 旧路径绕过平台判断**

业务播报走 `PiperTtsService.speak` → `SherpaTtsService.speak`，神经未加载时
直接回退 `VoiceService.speak`（flutter_tts），不经过平台画像判断。

### 修复

| 文件 | 改动 |
| :--- | :--- |
| `platform_profile.dart` | `hasSystemTts` 加 `!huaweiFamily` |
| `sherpa_tts_service.dart` | 新增 `speakNeural`：只神经、返回真实结果 |
| `tts_provider.dart` | `NeuralTtsProvider.speak` 改用 `speakNeural` 如实返回 |
| `voice_service.dart` | `speak` 入口加平台判断，华为跳过 flutter_tts |

### 结论（重要）

**华为系设备（无 GMS）没有可靠的系统 TTS 引擎**（「小艺」不通过标准
Android TTS API 暴露）。唯一可靠出声路径 = **下载离线神经音色模型**
（sherpa-onnx vits-zh-ll，113MB，Gitee 镜像分片）→ 合成 + MediaPlayer 播放。

### 排查方法论：「显示已发声但没听到」

1. **provider.speak 是否无条件返回 true** —— 降级链靠 `spoken` 决定是否
   继续降级，无条件 true 会让它停在第一个「看似可用」的实现；
2. **checkAvailability 是否误判可用** —— 平台画像里 `hasSystemXxx` 不能
   只看 `os` 大类，必须结合 `huaweiFamily`/`hasGms` 判断「该厂商系统能力
   是否可靠」；
3. **是否走了 flutter_tts 而该平台系统 TTS 不可用** —— 华为/鸿蒙无标准
   TTS 引擎，flutter_tts 静默无声。

---

## 七、「下载到 99% 闪退」—— 归档解压 OOM（2026-09-28）

### 症状

华为真机下载「自然语音合成（TTS）」模型（113MB tar.bz2）到 99% 时应用
**闪退**，重新打开显示「下载失败」。

### 根因

`ModelDownloadService.downloadAndExtractArchive` 把整个归档**读入内存**再解压：

```dart
// ❌ OOM：113MB tar.bz2 解压后 ~200MB，三层同时驻留内存
final List<int> bytes = await File(tempPath).readAsBytes();      // 113MB
final List<int> tarBytes = BZip2Decoder().decodeBytes(bytes);    // +200MB
final Archive archive = TarDecoder().decodeBytes(tarBytes);      // +200MB
```

内存峰值数百 MB，且 `readAsBytes`/`decodeBytes` 都是**主线程同步** CPU 密集
操作 → OOM + 主线程卡死，华为真机直接闪退。

### 修法（流式解压 + isolate）

用 archive 4.3.0 的**流式 API**，在 isolate 内逐文件写盘：

```dart
// ① bzip2 流式解压到临时 .tar（64KB 缓冲，不整体读入内存）
BZip2Decoder().decodeStream(InputFileStream(tempPath), OutputFileStream(tarTmp));
// ② tar 流式解码（readBytes 返回惰性子流视图，不复制）
final Archive archive = TarDecoder().decodeStream(InputFileStream(tarTmp));
// ③ 逐文件流式写盘
file.writeContent(OutputFileStream(outPath));
```

关键：archive 4.3.0 的 `InputFileStream.readBytes` 返回**惰性子流视图**
（共享 FileBuffer，不复制数据），`writeContent` 走 `writeStream` 流式写。
内存峰值从数百 MB 降到 ~64KB。整个解压放在 `Isolate.run` 里，避免主线程卡死。

### 方法论：「下载到 99% 闪退」

下载进度到 99%（分片下载完成）紧接着就是「合并/解压/加载」，闪退几乎都
发生在**解压或加载**阶段，而不是下载网络层。先查解压实现是否 `readAsBytes`
+ `decodeBytes` 整体读入内存；是就改流式。

---

## 八、「没法按住说话」—— ASR 模型未下载 + hasSystemAsr 误判（2026-09-28）

### 症状

华为真机首次使用：权限只申请了话筒（正常，按需申请），但**按住说话没反应**。

### 根因（两层）

**第 1 层 —— `hasSystemAsr` 对称误判**：与 §6 的 `hasSystemTts` 完全对称，
华为系（`huaweiFamily=true` 但 `os=android`）被误判为「有系统识别」，走
`speech_to_text`（华为无 GMS）静默失败，却提示「需要麦克风权限」（误导）。

**第 2 层 —— 离线 ASR 模型未下载**：华为无 GMS → 系统识别不可用，只能靠
离线 sherpa-onnx ASR（zipformer-zh-14M，70MB，`models/asr/`）。未下载 → 按住
说话无可用识别通道。

### 修法

- `hasSystemAsr` 加 `!huaweiFamily`（与 `hasSystemTts` 对称）；
- `_startListening` 失败文案改为「请先到模型管理下载『语音识别』模型」。

### 结论（重要）

华为上三个语音/模型功能都依赖**模型下载**：

| 功能 | 模型 | 大小 |
| :--- | :--- | :--- |
| 按住说话（ASR） | sherpa-onnx zipformer-zh-14M | 70MB |
| 出声（TTS） | sherpa-onnx vits-zh-ll | 113MB |
| 推荐（LLM） | Qwen2.5 GGUF（可选，规则引擎兜底） | 1066MB |

「按住说话没反应」「没声音」「没推荐」在华为上几乎总是**模型没下载成功**
（而非代码 bug）；下载 OOM 闪退（§7）是模型下载失败的常见根因。

---

## 九、「按住说话一按就闪退 + 没有日志」—— modelType 错配致 native SIGSEGV（2026-09-29）

### 症状

ASR 模型已下载后，**按住说话按钮一按就闪退**，且 `boot_log.txt` **没有任何
相关记录**。

### 根因（决定性信号：无日志）

「闪退 + 无日志」≈ **native 段错误（SIGSEGV）**：Dart 的 `try/catch`、
`BootLog`、`debugPrint` 全都来不及执行，进程就被 C++ 直接杀掉。这不是 Dart
异常，无法靠加 try/catch 兜住。

`SherpaAsrService.loadModel` 有三处配置错误，叠加触发 native 崩溃：

1. **`modelType: 'zipformer2'` 写错（致命）** —— 模型
   `sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23` 是**第一代 zipformer**
   （2023-02 发布，encoder 输出多 cache 结构），官方示例明确应填
   **`zipformer`**。`zipformer2` 只用于 `*-en-2023-06-26` / `chunk-16-left-128`
   系列。填错会让 C++ 按 zipformer2 的 encoder 输出结构解析 zipformer 模型 →
   读不存在的输出 tensor → SIGSEGV。
2. **`numThreads: 2`** —— 14M 小模型多线程是负优化，官方用 1，且降低麒麟
   onnxruntime 多线程兼容风险。
3. **无文件完整性预检** —— 直接把（可能损坏的）onnx 喂给 native 构造器。

### 修法

- `modelType: 'zipformer'`、`numThreads: 1`；
- `loadModel` 开头做 4 文件（encoder/decoder/joiner.onnx + tokens.txt）存在 +
  非空预检，缺一即降级；
- `ensureBindings()` 加 try/catch（对齐 TTS 写法），`initBindings()` 抛异常
  不再从 `loadModel` try 块外冒泡；`loadModel` 内检查 `_bindingsInited`。

### 方法论：「闪退 + 无日志」= native 崩溃

1. **先确认是不是 native 崩溃**：有日志 = Dart 异常（能 catch）；无日志 = 
   SIGSEGV（catch 不到）。这是排查方向的分水岭。
2. **核对 FFI 库的配置参数**是否与模型/平台实际匹配（modelType/numThreads/
   provider/ABI），官方示例是权威。
3. **文件完整性预检**：任何要喂给 native 的二进制，先存在 + 非空校验，
   把「下载损坏」挡在 Dart 侧（native 崩溃无法 catch）。
4. **FFI init 必须 try/catch**：绑定初始化异常不能从业务 try 块外冒泡。





