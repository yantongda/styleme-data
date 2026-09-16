# 趋势爬虫

每周在 GitHub Actions 自动运行（`update_trends.yml`），也可手动：

```bash
cd crawler
pip install -r requirements.txt
python main.py --output ../trends/2026 --week 34 --year 2026
```

## 数据源

| 适配器 | 说明 | 启用方式 |
|:---|:---|:---|
| `demo`（默认） | 内置示例生成器，产出结构合法数据，保证 workflow 稳定 | `config.DATA_SOURCE = "demo"` |
| `web`（骨架） | 从公开端点抓取真实趋势 | `config.py` 配 `WEB_SOURCE_URL` 后设为 `"web"` |

## 新增真实数据源

1. `crawler/adapters/xxx.py`：实现 `fetch(year, week) -> dict`，返回结构与 `trends/` schema 一致（colors / styles / items / advice）
2. `adapters/__init__.py` 注册
3. `config.py` 的 `DATA_SOURCE` 指向适配器名

> 建议：真实数据源优先选择**结构化公开 JSON**（如品牌趋势报告、公开 API），
> 避免 HTML 解析的脆弱性；抓取遵守目标站点 robots 与版权要求。
