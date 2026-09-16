# 试穿模块合并评估报告

> 评估日期：2026-09-16 ｜ 状态：**仅评估，未改动任何代码**
> 仓库：`D:\StyleMe` ｜ 基线提交：`6a4ebba`

---

## 一、结论摘要（TL;DR）

项目里确实存在**两套并行试穿实现**，但它们不是「新旧两代」，而是**同源分叉后各自长出了不同的能力**：

| | 设置 A | 设置 B |
|---|---|---|
| 判断引擎 | `core/garment_fit.dart` | `services/fit_calculator.dart` |
| 画布 | `widgets/parametric_tryon_preview.dart`（自带摆放） | `widgets/body_model_canvas.dart` |
| 页面 | `screens/tryon_preview_screen.dart` | `screens/fit_preview_screen.dart` |
| 可达性 | ⚠️ **实际不可达**（`/classic` 无人跳转） | ✅ **活的**：语音首页组合卡片主链路 |
| 独有能力 | 鞋/配饰贴图、归一化贴图覆盖率补偿、`BoxFit.contain` 防变形 | 用户录入尺寸、连衣裙/裤装专项阈值、三身高对比、身高 140–190 |

**推荐方案：以 B 为基座，移植 A 的 3 项独有能力，然后删除 A 整套。** 分两步走（先补能力、后删文件），第一步零行为回归风险。

同时发现 **4 个真实问题**（详见第五节）：其中 2 个是缺陷（B 缺贴图补偿、A 摆放与取图不自洽），2 个是接线缺口（标准化白底图管线未接线、`subjectRect` 生产未用）。

---

## 二、现状：三条链路与真实可达性

```
【主链路 · 活】语音首页 VoiceHomeScreen (/)
      └─ OutfitPreviewCard ──push('/fit-preview')──▶ FitPreviewScreen
                                                        ├─ services/fit_calculator.dart   ← 设置 B 引擎
                                                        └─ widgets/body_model_canvas.dart ← 设置 B 画布

【旁链路 · 不可达】/classic ──▶ HomeScreen
      └─ Navigator.push ──▶ TryOnPreviewScreen
                              ├─ core/garment_fit.dart              ← 设置 A 引擎
                              └─ widgets/parametric_tryon_preview.dart ← 设置 A 画布
```

**关键事实（已核实）**

1. `/fit-preview` 在路由表中（`lib/app.dart:94-98`），由 `lib/widgets/outfit_preview_card.dart:133` 主动跳转 → **可正常抵达**。
2. `/classic` 只在 `lib/app.dart:44-48` **定义**，全项目**没有任何代码跳转它**（全量 grep 仅此一处命中）→ `HomeScreen` 及其下的 `TryOnPreviewScreen`（设置 A）**用户无法抵达**。
3. `TryOnPreviewScreen` 唯一入口是 `lib/screens/home_screen.dart:546` 的 `Navigator` builder；`ParametricTryOnPreview` 唯一生产入口是 `TryOnPreviewScreen`。
4. 两套画布**共用同一个** `BodySilhouettePainter`（`parametric_tryon_preview.dart:11` 与 `body_model_canvas.dart:11`）—— 说明它们是同源分叉，人体绘制层无需合并。

> 含义：**设置 A 目前是"不可达但仍被测试覆盖"的代码**。合并的最大收益是消除这层重复；最大风险也在于误判它「还有用」而保留。

---

## 三、判断引擎逐维对照

| 维度 | 设置 A `garment_fit.dart` | 设置 B `fit_calculator.dart` |
|---|---|---|
| 核心模型 | `ratio = 实际成衣长 ÷ 期望衣长`；期望衣长 = (锚点比例 − 目标衣摆比例) × 身高 | `hemPosition = 衣长 ÷ 身高`（裤装：`裤长 ÷ (身高 × 0.63)`） |
| 长度来源 | **硬编码**按子分类的 M 码成衣尺寸（`_kGarmentSpecs`，`garment_fit.dart:72-230`） | **用户录入优先**，品类默认兜底（`effectiveLengthFor`，`item_measurements.dart:265`） |
| 品类分化 | 仅按「锚点」分：hps / waist / foot / head | **专项规则**：top / dress / pant，各一套阈值 |
| 阈值 | 0.90 / 1.12（不分品类） | top 0.35–0.48｜dress 0.50–0.75｜pant 0.92–1.02（`fit_calculator.dart:120-130`） |
| 结论枚举 | 4 值：偏短/合适/偏长/**不适用** | 3 档 + 语义化标签（裤装偏长显示「**拖地**」）；不判断返回 `null` |
| 不判断对象 | 鞋、配饰（显式 `notApplicable`） | 半身裙、鞋、配饰（`fitGarmentTypeFor` 返回 `null`） |
| 连衣裙 | 无专门规则（走 bottom/top 锚点） | **有专门阈值** |
| 身高区间 | `BodyMetrics` **150–190**（`body_metrics.dart:38-41`） | **硬编码 140–190**（`fit_calculator.dart:307`） |
| 与人体模型印证 | 锚点比例独立定义 | 显式 `kLegLengthFactor = 0.63` 对齐 `BodyMetrics.waist` |
| 结论文案 | 带 cm 差值（「约短 7cm，会显得比例偏短」） | 固定短句（「偏短，可能露腰」） |
| 测试 | `test/parametric_tryon_test.dart` | `test/fit_calculator_test.dart` |

**判断**：B 的引擎在**产品规格完备性**上明显更强（分品类阈值、拖地、连衣裙、用户真实尺寸）。A 的「期望衣长比例法」在理论上更贴合「版型是否适合该身高」的直觉，但它是**参数化设计意图**而非用户真实衣物 —— 在「未录入尺码」时代合理，在已有 `measurements` 列（v13）之后已被 B 取代。

---

## 四、UI / 画布逐维对照

| 维度 | 设置 A `ParametricTryOnPreview` | 设置 B `BodyModelCanvas` + `FitPreviewScreen` |
|---|---|---|
| 人体绘制 | `BodySilhouettePainter`（CustomPaint） | **同一个** `BodySilhouettePainter` |
| 贴图机制 | `Positioned.fromRect(rect)` + `Image.file(fit: contain)`，**正方形 rect**、`BoxFit.contain` 等比 | `CustomPainter` + `canvas.drawImageRect`，rect = 真实 cm 尺寸，**拉伸填充** |
| 取图来源 | `thumbPath` → `imagePath`（**不读 `standardizedImagePath`**，`:411-413`） | `standardizedImagePath` → `thumbPath` → `imagePath`（`:121-126`） |
| 覆盖率补偿 | ✅ 有（`kCoverageCompensation = 1.5`） | ❌ **无** |
| 鞋 | ✅ 两只并排贴地 | ❌ 不绘制（`fitGarmentTypeFor` → null） |
| 配饰 | ✅ 帽子/眼镜/围巾/首饰/腰带/包 各自定位 | ❌ 不绘制 |
| 叠放顺序 | bottom → top → outer → shoes → accessory | pant(0) → dress(1) → top(2) → outer(3) |
| 身高滑块 | 150–190（`BodyMetrics`） | 140–190（硬编码） |
| 三身高对比 | ❌ 无 | ✅ 155 / 165 / 175 并排（`fit_preview_screen.dart:43,187`） |
| 单品结论 | 横向徽标行（品类 + 偏短/合适/偏长） | 徽标行（子分类 + 标签） |
| 整体结论 | 顶部总评条 | 底部整条（带建议文案） |
| 侧栏信息 | ✅ 试穿参数表（身高/肩宽/胸围/腰围/臀围）+ 单品清单 | ❌ 无 |
| 响应式 | ✅ 宽屏左右分栏（`responsive.dart`） | ❌ 仅竖排 |
| 无图兜底 | 主色半透明块 + 品类文字 | 圆角色块 + 品类角标 |

**判断**：能力上是**互补**而非包含关系 —— A 强在**贴图正确性**（补偿、等比、鞋、配饰、兜底），B 强在**交互与结论表达**（三身高对比、整体结论、录入尺寸联动）。

---

## 五、发现的 4 个真实问题

### F1 · 缺陷（潜伏）：B 的画布缺少归一化贴图覆盖率补偿

- 事实：`ImageProcessor.normalizeClothing`（`lib/utils/image_processor.dart:120-176`）把主体长边缩到 `targetLongEdge`（200px），**居中放进 300×300 透明画布** → 主体只占画布 `200/300 = 2/3`。
- A 的处理：`kCoverageCompensation = 1/ (200/300) = 1.5`，把贴图矩形放大 1.5 倍以抵消留边（`parametric_tryon_preview.dart:19-22,163-165`）。
- B 的处理：`_GarmentPainter._garmentRect`（`body_model_canvas.dart:243-254`）直接以真实 cm 尺寸建 rect，再 `canvas.drawImageRect(..., rect)` **拉伸填满** → **无任何补偿**。
- 后果：一旦衣物使用归一化白底图，B 会把它渲染成真实尺寸的 **约 2/3**；且 `drawImageRect` 不等比，非正方形图会被拉变形。
- 为什么现在没暴露：见 F3 —— 目前根本没有归一化图，B 实际回退到原始缩略图。

### F2 · 内部不自洽：A 的摆放数学与取图来源不匹配

- A 的 `placeGarment` / `_contain` 文档与系数**全部按「归一化贴图（带透明留边）」推导**（`parametric_tryon_preview.dart:13-31, 26-30`）。
- 但真正取图时用的是 `thumbPath` → `imagePath`（`:411-413`），即**原始照片，不含留边**。按同一套数学就应产生约 1.5× 的放大。
- 且 `GarmentPlacement.subjectRect`（注释称「衣物主体实际呈现的位置与大小」）**在生产代码中从未被使用**，只被 `test/parametric_tryon_test.dart` 断言引用 —— 实际渲染用的是放大后的 `rect`。
- 定性：这是一个**「代码意图 vs 实际用法」不一致**，需要**视觉验收**判定当前呈现是否正好合适（不排除 1.5× 是当年对着原图经验调出来的）。**不作为已确认缺陷，但合并时必须明确基准**。

### F3 · 接线缺口：标准化白底图管线没有接线

- `normalizeClothing` **零生产调用者**（仅 `test/image_processor_test.dart` 调用）。
- `wardrobe_items.standardized_image_path` 列存在（v13）、模型字段存在、DB 读写存在，但**没有任何生产代码写入它**（全量 grep 只有模型/DB/测试/一处读取）。
- 唯一的读取方是 `fit_preview_screen.dart:122`（B 套）优先取它。
- 定性：与刚修复的 `laundry_batch` P0 属**同一类问题** —— 「表在、字段在、代码在，但没人写」。这直接决定了 F1 目前是潜伏缺陷。

### F4 · 能力缺失：B 不支持鞋 / 配饰

- `fitGarmentTypeFor('shoes', ...)` / `('accessory', ...)` 返回 `null` → B 既不贴图也不判断（`fit_preview_screen.dart:79,107`）。
- 一套搭配里的鞋与配饰在 B 的试穿图上**完全不可见**；A 则完整支持（两只鞋贴地、6 类配饰定位）。
- 这是**用户可感知的体验降级**，合并时若直接删 A 会丢失。

### F5 · 参数不一致：身高区间

- `BodyMetrics.kMinHeightCm = 150`、`kMaxHeightCm = 190`（`body_metrics.dart:38-41`）。
- B 的 `clampPreviewHeight` 硬编码 `140...190`（`fit_calculator.dart:306-307`），滑块也是 140–190（`fit_preview_screen.dart:274-277`）。
- 后果：滑块 140–150 段与 `BodyMetrics`（人体模型、A 套）的合法区间不一致，可能导致该段小人体的比例失真。

---

## 六、合并方案

### 方案 1（推荐）：以 B 为基座，移植 A 的贴图能力，然后删除 A

**第一步 —— 补齐能力（低风险，无删除，可独立回归）**

1. **修 F1**：给 `body_model_canvas.dart` 引入覆盖率补偿常量，并把 `_garmentRect` 产出的 rect 按 `1/(kNormalizedTargetLongEdge/canvasSize)` 放大；同时把 `drawImageRect` 的拉伸改为**等比 contain**（内部按 `BoxFit.contain` 自行计算目标子矩形，避免非正方形图变形）。
2. **修 F5**：`clampPreviewHeight` 与滑块统一改为 `BodyMetrics.kMinHeightCm ~ kMaxHeightCm`（150–190）。
3. **移植 F4（鞋/配饰）**：在 `GarmentLayer`/`_GarmentPainter` 增加 `shoes` 与 `accessory` 的锚点定位（直接搬 `parametric_tryon_preview.dart` 的 `placeGarment` 分支与 `_accessoryRect` 的坐标映射，二者都基于同一个 `BodyGeometry`，属机械迁移）。
4. 回归：`fit_calculator_test.dart` + 新增画布摆放单测（可把 A 的 `placeGarment` 单测平移过来改断言对象）+ 离线红线测试。

**第二步 —— 删除 A（需一次视觉验收）**

5. 删除：`lib/core/garment_fit.dart`、`lib/widgets/parametric_tryon_preview.dart`、`lib/screens/tryon_preview_screen.dart`、`test/parametric_tryon_test.dart`。
6. 清理入口：`home_screen.dart:546` 的 `Navigator` 调用及其 import。
7. 单独决策 `/classic` 与 `home_screen.dart` 的去留（`HomeScreen` 还含推荐面板等，**不建议与本任务捆绑**）。
8. 更新 `docs/` 与记忆中的模块说明。

**收益**：单一引擎 + 单一画布；消除约 1,300 行重复；顺带修掉 F1/F5 与补回 F4。
**风险**：第 2 步删除后若发现 `HomeScreen` 链路仍需保留，回退成本为一次 `git revert`（文件已入库）。

### 方案 2：以 A 为基座

保留 A 的贴图正确性，把 B 的 `fit_calculator` 阈值引擎与 `measurements` 接进 A，并补三身高对比。
**代价**：要重写 A 的判断层、接入 `ItemMeasurements`、新增三身高对比 UI；工作量约为方案 1 的 2–3 倍，且 A 的「比例法」结论文案需全部重做。**不推荐**。

### 方案 3：最小改动 —— 统一引擎，保留两套 UI

把 `fit_calculator` 接到 A 的组件上（或反之），不删任何文件。
**收益**：风险最低。**代价**：重复代码与重复画布仍在，F1/F4 依旧存在。适合「本任务只想止血、不想动结构」的情形。

---

## 七、需你决策的 4 个问题

| # | 问题 | 影响 |
|---|---|---|
| 1 | **保留哪套判断规则？** B 的分品类阈值（0.35–0.48 / 0.50–0.75 / 0.92–1.02）还是 A 的比例法（0.90 / 1.12）？ | 决定结论文案、阈值与全部相关测试 |
| 2 | **鞋 / 配饰是否要参与试穿贴图？** | 决定方案 1 是否必须包含第 3 步（F4 移植） |
| 3 | **`/classic` 与 `home_screen.dart` 是否一并废弃？** | 决定方案 1 第一步的清理范围，建议**分开**处理 |
| 4 | **标准化白底图管线（F3）是否立为独立任务？** | 它是 F1 修复真正生效的前提；不接线则 F1 修复属于「防御性」 |

---

## 附：本次评估用到的核实依据（文件:行）

- 路由：`lib/app.dart:44-48`（`/classic`）、`:94-98`（`/fit-preview`）
- 跳转：`lib/widgets/outfit_preview_card.dart:133`、`lib/screens/home_screen.dart:546`
- 设置 A：`lib/core/garment_fit.dart:65,377,419,436`；`lib/widgets/parametric_tryon_preview.dart:19-22,68,142,185,244,365-433`；`lib/screens/tryon_preview_screen.dart:19,99`
- 设置 B：`lib/services/fit_calculator.dart:120-130,195,251,286,306`；`lib/widgets/body_model_canvas.dart:14-50,198-254`；`lib/screens/fit_preview_screen.dart:43,56-118,122,187`
- 数据层：`lib/models/item_measurements.dart:265,293`；`lib/core/body_metrics.dart:38-44`
- 贴图归一化：`lib/utils/image_processor.dart:120-176`
- 测试：`test/parametric_tryon_test.dart`、`test/fit_calculator_test.dart`、`test/image_processor_test.dart`
