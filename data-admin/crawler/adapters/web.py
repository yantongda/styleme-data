# -*- coding: utf-8 -*-
"""web 数据源适配器（示例骨架）

真实抓取需：把 config.WEB_SOURCE_URL 换成你订阅的公开趋势 JSON 端点，
并按该端点的返回结构映射到 trends schema（colors/styles/items）。

用法示例（伪代码）：
    import requests
    resp = requests.get(config.WEB_SOURCE_URL, headers=config.WEB_SOURCE_HEADERS,
                        timeout=config.WEB_TIMEOUT_SECONDS)
    raw = resp.json()
    return {
        "schema_version": 1, "year": year, "week": week,
        "fetched_at": ..., "source": config.WEB_SOURCE_URL,
        "colors": [{"name": c["name"], "hex": c["hex"], "heat": c["heat"]} for c in raw["colors"]],
        "styles": [...], "items": [...], "advice": raw.get("advice", ""),
    }
"""


def fetch(year: int, week: int) -> dict:
    raise NotImplementedError(
        "web 适配器需配置真实数据源后启用（config.DATA_SOURCE='web' + WEB_SOURCE_URL）"
    )
