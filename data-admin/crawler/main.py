# -*- coding: utf-8 -*-
"""StyleMe 趋势爬虫

每周在 GitHub Actions 运行：抓取/生成趋势数据，写入 trends/<year>/trends_<year>_w<week>.json。

用法:
    python main.py --output trends/2026 --week 34 --year 2026

数据源适配器（crawler/adapters/）:
    demo: 内置示例数据生成器（默认，保证产出结构合法、workflow 稳定可跑）
    web:  从公开端点抓取（需在 config.py 配置真实源地址）

新增数据源: 在 adapters/ 新建 xxx.py，实现 fetch() -> dict，并在 adapters/__init__.py 注册。
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config  # noqa: E402


def generate_demo_trends(year: int, week: int) -> dict:
    """内置示例数据生成器（结构符合 trends schema；替换数据源时保持相同返回结构）"""
    return {
        "schema_version": 1,
        "year": year,
        "week": week,
        "fetched_at": __import__("datetime").datetime.now(
            __import__("datetime").timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "source": "demo 示例数据源（替换 config.DATA_SOURCE 可启用真实抓取）",
        "colors": [
            {"name": "雾霾蓝", "hex": "#A9B8D0", "heat": 92},
            {"name": "奶油白", "hex": "#F5F0E6", "heat": 88},
        ],
        "styles": [
            {"name": "clean fit 通勤", "heat": 90, "keywords": ["直筒", "低饱和"]},
        ],
        "items": [
            {"category": "top", "name": "圆领针织衫", "heat": 86},
            {"category": "bottom", "name": "高腰直筒裤", "heat": 83},
        ],
        "advice": "示例建议文案：低饱和大地色系 + 干净利落剪裁。",
    }


def load_adapter(name: str):
    """动态加载数据源适配器；未找到时回退 demo。"""
    try:
        module = __import__("adapters." + name, fromlist=["fetch"])
        return module.fetch
    except (ImportError, AttributeError):
        print("[warn] adapter '%s' not found, fallback to demo" % name)
        return lambda year, week: generate_demo_trends(year, week)


def main() -> int:
    parser = argparse.ArgumentParser(description="StyleMe trend crawler")
    parser.add_argument("--output", default=config.OUTPUT_DIR, help="output dir")
    parser.add_argument("--week", type=int, required=True, help="ISO week number")
    parser.add_argument("--year", type=int, required=True, help="year")
    args = parser.parse_args()

    os.makedirs(args.output, exist_ok=True)

    fetch = load_adapter(config.DATA_SOURCE)
    data = fetch(args.year, args.week)

    out_path = os.path.join(args.output, "trends_%d_w%02d.json" % (args.year, args.week))
    with open(out_path, "w", encoding="utf-8") as fp:
        json.dump(data, fp, ensure_ascii=False, indent=2)

    print("written:", out_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
