# StyleMe 授权图鉴资产与标签体系

> 拍摄层锁死，标签层演进：**部位（7 部位）稳定，风格/品类/材质/色系/工艺标签按版本更新。**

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
