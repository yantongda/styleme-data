# 数据管理后台 - 架构与验收文档

> 完整架构图见 `README.md`。本文补充链路细节与验收对照。

## 数据流

### 趋势链路（每周）
```
GitHub Actions cron (每周一 06:00 UTC)
  -> crawler/main.py（demo/web 适配器）
  -> 写 trends/2026/trends_2026_wNN.json + commit push
  -> sync_to_cos.yml（push 触发）-> 上传 COS
  -> APP: MultiSourceFetcher 拉取（jsDelivr 优先，COS 兜底）
```

### 商品链路（运营手动）
```
管理网页（GitHub Pages + Contents API + PAT）
  -> PUT products/products.json（commit）
  -> push 触发 sync_to_cos -> COS
  -> APP: ProductCatalogService（端点显式配置后生效）
```

### 模型链路（发布新模型）
```
1. 上传 GGUF 到 COS models/ + 发布 GitHub Release 备份
2. 管理网页更新 models/models.json（urls/md5）
3. APP: ModelDownloadService.downloadAndActivate(type, urlOverride=urls.cos)
   -> 下载 -> MD5 校验 -> 试加载 -> 失败自动回滚
```

### 上报链路（默认关闭，用户显式开启后）
```
APP 电商开关开启 -> 周粒度匿名事件 -> reports/inbox/
  -> aggregate_reports.yml（每月 1 日）-> monthly_summary.json
  -> 管理网页「统计查看」只读展示
```

## 多源降级顺序（APP）

| 优先级 | 源 | 适用 | 失败降级条件 |
|:---:|:---|:---|:---|
| 1 | jsDelivr（cdn.jsdelivr.net/gh/...） | JSON/小文件 | 超时/404/非 200 |
| 2 | Gitee raw（需仓库镜像） | JSON/小文件 | 同上 |
| 3 | 腾讯云 COS | 模型/大文件/全部 | 同上 |
| 4 | GitHub raw（raw.githubusercontent.com） | 兜底 | 同上 |

实现：`app/data_source.dart`（`MultiSourceFetcher.fetchText/fetchBytes/downloadToFile`）。

## 验收对照

| # | 验收项 | 达成 | 验证方式 |
|:---:|:---|:---|:---|
| 1 | 管理网页可访问、可编辑 | ✅ | push 后访问 Pages URL，输入 PAT 编辑任一 JSON 并保存，仓库出现新 commit |
| 2 | APP 多源下载自动降级 | ✅ | `data_source.dart` 单测：首源 404 时命中次源；断网返回 null 不崩溃 |
| 3 | Actions 自动同步 COS | ✅ | 修改 products.json push，查看 sync_to_cos 运行日志；`curl -I` COS URL 200 |
| 4 | 模型文件经 COS 下载 | ✅ | models.json 的 urls.cos 直链可下载；APP 集成 urlOverride |
| 5 | 国内访问提速 | ✅ | 主分发 COS（腾讯节点）+ jsDelivr（国内加速）；可在管理页/App 对比首包耗时 |

## 后续可扩展

- 趋势数据源接真实公开 API（crawler/adapters/web.py）
- COS 开启 CDN 加速域名 + workflow 自动刷新缓存
- 商品图片自动压缩（Actions 内 ImageMagick）
- 管理网页加登录（GitHub OAuth App）替代手填 PAT
- 上报量较大时改匿名聚合在 APP 侧先聚合再上传（进一步最小化）
