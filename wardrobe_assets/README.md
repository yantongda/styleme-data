# StyleMe 授权图鉴资产与标签体系

> 拍摄层锁死，标签层演进：**部位（7 部位）稳定，风格/品类/材质/色系/工艺标签按版本更新。**

## 核心：60 维多标签（9 组）

**`ml/attributes_schema.py` 是唯一权威 schema**：color 14 / style 10 / pattern 7 / sleeve 4 / length 3 / season 4 / gender 3 / occasion 8 / material 7 = **60 维**。云端训练、端侧识别、推荐引擎、衣橱统计与图鉴全部以此为契约；`taxonomy.json` 只管理其上的风格演进与细粒度扩展词表，不复制、不新增核心维度。

`tool/wardrobe_assets/attribute_vector.py` 把 `items.csv` 的 40 件图鉴编码为 60 维 multi-hot 向量 → `attribute_vectors.jsonl`（每件 9 组各 1 个显著标签），作为模型训练与端侧识别的标注基线。

## 标签体系 v1.2.0（2026-12-28 扩充）
- **20 个风格**：8 个 `active`（已排期生产，8×5=40 件）+ 12 个 `planned`（候选待排期：静奢老钱 / Clean Fit / 城市通勤 / 多巴胺 / 芭蕾风 / City Boy / 轻户外 / 复古港风 / 温柔知性 / Y2K 回潮 / 度假慵懒 / 国风新锐），只作标签与趋势入口，不进生产。
- **13 个受控词表**（`vocabularies`）：在 60 维核心之上补充品类、版型、工艺、搭配、场景等细粒度词表，共 150+ 标签值，归一规则见 `ml_schema_map`。
- **演进方式**：新增/合并/停用只改 `taxonomy.json` 并升版本；`resolve_tags.py` 按别名与迁移规则归一旧标签，支持 9 组统计。

## 实测生成参数（2026-12-27 试跑）
- **模型**：`high_aes_general_v50_flash`（Seedream 5.0 Flash）；`high_aes_general_v55` 报 `credit miss role`，不可用。
- **单价**：3 积分/张（主图 + 特写 = 6 积分/件）；账号 40 积分约可跑 6 件，建议分天推进。
- **特写图**：采用**纯微距特写**（原「主图 + 右下角小窗」会与卡片特写窗形成窗中窗），已写入 `taxonomy.json` 的 `detail_suffix`。
- **水印**：即梦平台自动打「AI生成」标识（合规要求，提示词「无水印」无法去除），保留不裁切；图鉴仅作风格示意，不冒充品牌实物图。
- **格式**：接口返回 JPEG 字节却以 `.png` 命名，`collect_generated.py` 已统一转为真 PNG 落盘。

## 文件
| 文件 | 职责 |
|---|---|
| `taxonomy.json` | **标签体系唯一权威**（版本、锁定拍摄提示词、风格段、8×5 单品、别名、合并、迁移规则） |
| `tool/wardrobe_assets/generate_prompts.py` | 读 taxonomy 生成 `items.csv` + `prompts.jsonl`（80 条母子提示词），不调生成接口 |
| `tool/wardrobe_assets/resolve_tags.py` | 把旧版/别名标签按 taxonomy 归一到当前版本，产出 `wardrobe_tag_counts.json` |
| `tool/wardrobe_assets/build_cards.py` | 读 `items.csv` + 主图/特写 + 标签计数，按固定 7 字段排图鉴卡（2×2 或横排）并出 `tag_summary.png` |
| `tool/wardrobe_assets/collect_generated.py` | 把即梦生成到工作区根目录的图片按序归位到 `<风格>/<品类>/<编号>_main.png` / `_detail.png` |

## 标签演进规则（时尚是发展的）
1. **新增风格/品类/单品**：只改 `taxonomy.json`，升 `version`，重跑 `generate_prompts.py`；脚本不写死任何风格词。
2. **别名归一**：在风格项 `aliases` 里补同义词（如「通勤」「商务休闲」→「极简通勤」），`resolve_tags.py` 自动把用户旧衣橱标签合并统计。
3. **风格合并 / 停用**：设 `status: deprecated` + `merged_into: 新风格`，历史数据不丢，统计时自动并到新标签。
4. **版本迁移**：`migrations` 记录 `tag_renames`，旧标签按版本链升级；`items.csv` 每行带 `标签版本` 字段可追溯。
5. **趋势候选**：`assets/trends/` 与云端趋势包只作为**新标签候选来源**，经版本审核后进入 taxonomy，不自动污染用户衣橱。

## 图鉴页衣橱件数（按标签分）
- `build_cards.py --tag-counts wardrobe_tag_counts.json`：每张卡底部显示「衣橱 N 件 · 风格 X · 品类 Y · 色系 Z」，另出 `tag_summary.png` 按风格 / 品类 / 色系分组汇总。
- JSON 格式：`{"total": 23, "by_style": {...}, "by_category": {...}, "by_color": {...}}`，经 `resolve_tags.py` 归一后使用。
- 该数字与手机/镜端 `ContourStage` 右上角的整数语义一致：**衣橱里有几件**；`#01/40` 是图鉴编号，放卡片左上，两者不混用。
