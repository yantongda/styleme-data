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

## 四、可复用的排查方法论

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
