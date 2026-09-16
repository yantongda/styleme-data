# -*- coding: utf-8 -*-
"""StyleMe 趋势爬虫配置"""

# 输出目录（相对仓库根）
OUTPUT_DIR = "trends"

# 数据源适配器（crawler/adapters/ 下注册）
# demo: 内置示例（保证可跑，产出的 JSON 结构合法）
# web:  真实抓取（需配置源地址，见 adapters/web.py）
DATA_SOURCE = "demo"

# web 数据源配置（可选）
WEB_SOURCE_URL = "https://example.com/trends.json"
WEB_SOURCE_HEADERS = {
    "User-Agent": "StyleMe-crawler/1.0 (+https://github.com/yantongda/styleme-data)"
}
WEB_TIMEOUT_SECONDS = 15
