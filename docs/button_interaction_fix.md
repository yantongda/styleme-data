# 按键联动系统化修复 · 验收报告

> 目标：消灭「按了没反应 / 点了没日志 / 连点重复触发 / 报错无提示」，全应用统一按钮交互基线。
> 日期：2026-09-20　·　Flutter 3.47　·　验收：`flutter analyze` **0 error**、全量测试 **767 通过 / 5 跳过 / 1 失败（基线已知项）**

---

## 一、两个真实的「点不中」根因（已定位并修复）

| # | 根因 | 证据 | 修法 |
|:--|:--|:--|:--|
| 1 | **Flutter 3.47 的 `InkWell` / `InkResponse` 没有 `behavior` 参数** | 内部 `GestureDetector` 固定 `deferToChild`，`InkWell(Padding(Text(...)))` 的 padding 只是渲染留白，**不参与命中**——点在文字周围完全没反应 | 新增 `AppTapArea`：子组件套透明 `DecoratedBox`（`Color(0x00000000)`），走 `RenderDecoratedBox.hitTestSelf`（`Decoration.hitTest` 默认 true）覆盖整块，并 `ConstrainedBox(minWidth/minHeight: 48)` |
| 2 | **`textButton minimumSize: Size.zero` + `tapTargetSize: shrinkWrap`** | Material 把命中框压到约 24×16（远低于 48dp 基线），「重试」按钮点不中 | 删除该组合；全局主题注入 `minimumSize: Size(48,48)` 并恢复 `padded`，密集行改用 `AppButton.compact`（40dp 高、命中框仍 ≥48dp 宽） |

> 全局兜底：`lib/app.dart` 的 `_minTapTargetStyle` 已注入 filled / outlined / text 三种 buttonTheme，
> **连尚未迁移的存量按钮也自动满足 48dp**，这是「先止血、再逐个替换」的双保险。

---

## 二、8 项任务落地清单

| # | 任务 | 交付物 | 状态 |
|:--|:--|:--|:--|
| 1 | 统一按钮组件 | `lib/widgets/app_button.dart`（`AppButton` / `.compact` / `AppIconButton` / `AppTapArea`） | ✅ |
| 2 | 语音输入条 | `lib/widgets/voice_input_bar.dart`（全量重写：onTap + onLongPress 双绑定、权限前置、5 态） | ✅ |
| 3 | 快捷操作按钮 | `voice_home_screen` 天气 chip / 临时位置 / 模型发现条 / 快捷指令 → `AppTapArea` | ✅ |
| 4 | 模型下载按钮 | `model_management_screen` 进度条 + 暂停/继续/取消（Wrap 布局）+ 失败重试；`download_consent_flow` 门禁三键；`voice_pack_screen` 全套下载键 | ✅ |
| 5 | 权限统一 | `lib/services/permission_helper.dart`（check / request / ensure / 拒绝引导 / openSettings）；`permission_service.dart` 改为薄封装，5 处旧调用点自动升级 | ✅ |
| 6 | 全局日志 | `lib/utils/app_log.dart` 统一 tag；每次点击落 `ui.tap` | ✅ |
| 7 | 防重复点击 | `_busy` 异步闸门 + **350ms 抖动窗口**，忽略时记日志 | ✅ |
| 8 | 错误处理 | `lib/utils/error_feedback.dart`（`showAppSnackBar` / `runGuarded` + 重试 / `friendlyError` 中文翻译 / `confirmDangerAction`） | ✅ |

---

## 三、统一组件速查

| 组件 | 用途 | 关键保障 |
|:--|:--|:--|
| `AppButton` | 常规按钮，5 变体（filled / tonal / outlined / text / danger） | 48dp、`onPressedAsync` 自动加载态、防连点、`ui.tap` 日志、`Semantics` |
| `AppButton.compact` | 密集行 / 弹窗并排（40dp 高） | 避免 48dp 命中框互相吞点击、避免 RenderFlex 溢出 |
| `AppIconButton` | 48dp 圆形图标热区 | 透明 `DecoratedBox` 扩命中区、tooltip、日志、加载/禁用 |
| `AppTapArea` | 纯文字 / 色块等「不像按钮但可点」的区域 | 补满 48dp 命中区（修根因 #1） |

### 麦克风五态（`voice_input_bar`）

| 相位 | 触发 | 视觉 |
|:--|:--|:--|
| `idle` | 默认 | 麦克风描边图标，中性色 |
| `requestingPermission` | 点击瞬间 | 转圈 + 禁用（权限返回前不重复触发） |
| `listening` | 权限通过、开始收音 | 实心主色 + 脉冲 |
| `processing` | 收音结束、识别中 | 转圈 + 「识别中」 |
| `speaking` | TTS 播报中 | 喇叭图标，可点击打断 |

**双绑定**：`GestureDetector(behavior: HitTestBehavior.opaque)`，长按说话（`onLongPressStart/End`）+ 单击切换，
`_handlingMic` 互斥避免长按结束误触发单击。

---

## 四、日志 tag 约定（`app_log.dart`）

| Tag | 覆盖 |
|:--|:--|
| `ui.tap` | 所有按钮 / 热区点击，含被忽略的重复点击与原因 |
| `permission` | 权限申请、拒绝、永久拒绝、跳设置 |
| `asr` / `tts` | 语音识别与播报 |
| `download` | 下载启动 / 进度 / 暂停 / 取消 / 失败 |
| `lifecycle` | 页面与引擎初始化 |
| `error` | 异常与堆栈（`AppLog.e`） |

格式：`HH:mm:ss.mmm [等级/标签] 消息`；`AppLog.enabled` 可全局开关。

---

## 五、替换覆盖面

原生 Material 按钮调用点：**190 → 13**（业务侧）

| 文件 | 迁移 |
|:--|:--|
| `settings_screen` | 39 处 |
| `first_run_guide` | 13 处 |
| `add_item_screen` | 13 处 + 2 处色块 `GestureDetector` → `AppTapArea` |
| `item_detail_screen` | 12 处 |
| `voice_pack_screen` | 18 处（含下载/试听/使用/解锁/删除） |
| `zone_annotation_screen` | 9 处 |
| `voice_capture_flow` | 6 处 |
| `storage / wardrobe / organize / profile / relayout / location / fit_preview / mirror` | 29 处 |
| `outfit_preview_card / item_popup_dialog / storage_zone_picker_sheet / split_recommendation_panel / standard_outfit_demos / storage_photo_zone_picker` | 12 处 |
| `model_management_screen / voice_home_screen / download_consent_flow / voice_input_bar` | 本轮核心重写 |

**有意保留（非缺陷）**：`FloatingActionButton.extended`、`SegmentedButton` / `ChoiceChip`（选择控件，有选中态）、
`SimpleDialogOption`（整行热区已够大）、`ListTile`、`SnackBarAction`、输入框 `suffixIcon`（48dp 会撑高输入框）、
声纹录入弹窗的 84dp 圆形麦克风按钮、画布上的拖拽 `GestureDetector`（需拖拽语义，非点击）。

---

## 六、验收结果

| 项 | 结果 |
|:--|:--|
| `flutter analyze` | **12 issues，0 error**（全为 `info`，且较修复前的 18 处下降；无 `error` / `warning`） |
| 全量测试 | **767 通过 / 5 跳过 / 1 失败** |
| 失败用例 | `夏季不推荐冬季单品（羽绒服）` —— **基线已知日期用例，非本轮回归**（修复前基线即为 759/5/1） |
| 新增用例 | `test/app_button_test.dart` 8 例全过（防连点、异步 busy、禁用、加载、≥48dp、异步异常不炸 UI、`AppTapArea` 留白可点、`AppIconButton` 48dp） |
| 布局回归 | 修复过程中出现的 2 处 `RenderFlex overflow 17px` 已修（`_buildEmpty` 改 `LayoutBuilder + SingleChildScrollView`；下载三键 Row → Wrap） |

---

## 七、遗留与阻塞

| 项 | 状态 |
|:--|:--|
| 华为鸿蒙真机实测 | ⚠️ **阻塞**：本机无 adb 设备，需连机后手动跑一遍「麦克风长按 / 模型下载 / 快捷指令」三条主路径 |
| 付费语音包国内镜像 | ⚠️ **需用户提供 Gitee token** 后执行 `python tool/publish_model_mirror.py --token <T> ...`（ GitHub 直链字节已与 manifest 逐字节校验一致） |
| 后续可选项 | 把「一站式下载按钮套件」抽成公共组件，供未来新增下载入口直接复用 |
