# UI 极简打磨收尾报告

> 收官日期：2026-09-20 · 覆盖：全局 1 轮 + 单页 3 批（5 页）+ 收尾清扫 1 轮
> 终检结论：**越界圆角 / 字号 / 字重 = 0**，BoxShadow 仅剩 3 处保留项，体系全量对齐。

## 一、极简设计体系（唯一权威定义，后续新增 UI 必须遵守）

| 维度 | 规格 |
|------|------|
| 配色 | 主色 1 个（seed 紫 `0xFF6D5BD0`）+ 中性灰阶；语义色仅限 红绿橙蓝（衣长结论/错误）与衣物数据色 |
| 圆角 | 四档：**8**（小元素/chip）· **12**（卡片容器）· **20**（弹层/大容器）· **999**（胶囊） |
| 字号 | 五档：**11**（labelSmall 辅助）· **12**（bodySmall 说明）· **14**（bodyMedium 标题正文）· **16**（titleMedium 区块）· **20**（hero） |
| 字重 | 统一 **w600**（强调）/ 默认（正文）；禁用 bold/w700+ |
| 间距 | **4/8 网格**（4 的倍数）；组间 ≥ 组内 |
| 层级 | 靠留白与表面色差（surface / surfaceContainerLow/High），不靠阴影 |
| 卡片 | elevation 0、surfaceTintColor 透明、圆角 12 |
| 分隔线 | 中性淡灰 hairline（浅色 black @8% / 深色 white @12%），thickness 1 |
| 输入框 | filled、enabledBorder outlineVariant 淡描边、focusedBorder primary 1.5 |
| 状态 | 选中 = 主色描边（width 2）或主色填充；禁用 = M3 默认 |

主题层：`lib/app.dart` 的 `baseTheme(Brightness)` 工厂（浅/深共用）。MirrorScreen 有独立大屏 ThemeData（不受全局约束）。

## 二、改动批次记录

| 轮次 | 范围 | 提交 | 内容 |
|------|------|------|------|
| 全局 | 主题层 + 共享组件 + 15 文件散点 | `ae9a4dd` | Card/Divider/Input/Dialog/AppBar 主题化；去麦克风光晕；字号/圆角收敛 |
| 单页 1 | 语音首页 | `a1c2438` | 13 处：输入框 24→12、徽章 6→8、提示条统一 h12 v8、标题 titleMedium w600 |
| 单页 2 | 语音包管理页 + 试穿预览页 | `5f00283` | 10 处：卡片 14→12、包名 bold→w600、chip h12/v4、字重统一 |
| 单页 3 | 录入页 + 单品详情页 | `71da18b` | 13 处：Colors.grey→主题化 ×1、显式 TextStyle→bodySmall ×3、间距网格化 |
| 收尾清扫 | 全 lib/ 19 文件 | 本次 | 42 处机械替换（见下）+ voice_pack_screen unused theme 清理 |

收尾清扫明细（`build/ui_polish_patch.py`，fail-closed 断言命中数）：

- 圆角越界 5 处：first_run_guide/voice_capture_flow `28→20`、storage `14→12`、outfit_preview_card `16→12`、voice_input_bar `24→20`
- 字重越界 7 处：bold/w700 → w600（location / model_management / organize / settings / splash / zone_annotation / zone_highlight 选中态）
- 间距网格化 30 处：`6→4`、`10→8`、`14→12/16`、`3→4`、`5→4` 等（first_run_guide / model_management / profile / relayout / settings / voice_capture_flow / voice_home / wardrobe / item_popup_dialog / outfit_preview_card / split_recommendation_panel / standard_outfit_demos / voice_input_bar / location）

## 三、保留清单（判定理由，终检不再报告）

| 类别 | 位置 | 理由 |
|------|------|------|
| 地图叠层 | location_screen 圆点白边(1.5)+投影、zone_annotation 标注描边(1.2)与 mini 元素(circular 2/3、间距 1/3) | 叠在照片/地图上的可读性与视觉锚定 |
| 大屏主题 | mirror_screen（fontSize 13、光晕 BoxShadow、独立 ThemeData） | 独立硬件形态的状态反馈 |
| 试穿贴片 | outfit_preview_card:579 极轻阴影 | 渐变背景上的分离度 |
| 对齐微调 | 各处 `top:2` / `height:2`（图标与文字基线对齐） | 对齐属性，非间距节奏 |
| hairline | BorderSide width 1/1.5、竖分隔线 width 1 | 描边宽度，非间距 |
| 选中态 | 描边 width 2（voice_pack/wardrobe/split_panel 等） | 选中态语义 |
| 位置 offset | outfit_preview_card 角标 Positioned top/right 6 | 定位属性，非间距 |
| 数据色 | 衣物色字典、`Color(0xFF000000|value)`、Colors.grey 兜底 | 用户数据驱动，非 UI 配色 |
| 白勾/遮罩 | 色板选中白勾、Colors.black38/54 照片遮罩 | 色块/照片上的可读性 |
| 行高 | TextStyle height 1.5/1.6、Divider(height:1) | 行高属性，非间距 |

## 四、终检数据（2026-09-20）

- 清扫前 raw hits：**200**（28 文件）；清扫后：**112**（剩余全部为上表保留项）
- 越界圆角/字号/字重（排除保留清单）：**0**
- BoxShadow 全 lib/：**3 处**，全部在保留清单
- 工具：`build/ui_audit.py`（扫描）、`build/ui_polish_patch.py`（补丁，可复用模式）

## 五、维护守则

1. 新增 UI 直接使用 `baseTheme` 与上述四档圆角/五档字号，禁止新定义散值。
2. 提交前可跑 `python build/ui_audit.py` 自检；输出中非保留项应为 0。
3. 批量样式修正参考 `build/ui_polish_patch.py` 的 fail-closed 模式（断言命中数，不符即跳过）。
