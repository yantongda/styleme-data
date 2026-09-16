# StyleMe 数据管理后台（styleme-data）

> StyleMe 纯本地 AI 穿搭助手 —— 公开数据分发与运营管理仓库。
> 定位：**只做「下行」公开数据分发（趋势/商品/模型），不做用户数据采集**；
> 用户匿名上报默认关闭（电商开关控制），数据最小化、可随时停用。

## 架构总览

```
┌────────────────────────────────────────────────────────────────┐
│                    内容生产（管理网页）                          │
│   admin/  Vue3 + GitHub Contents API + PAT 认证 → 直接改仓库文件 │
└──────────────────────────┬─────────────────────────────────────┘
                           │ git push
┌──────────────────────────▼─────────────────────────────────────┐
│            GitHub 仓库 styleme-data（单一数据源）                │
│  trends/ products/ models/ reports/ crawler/ admin/            │
│  .github/workflows/                                            │
└──────┬──────────────┬────────────────┬─────────────────────────┘
       │ push 触发      │ cron 周更        │ cron 月汇总
┌──────▼──────┐  ┌─────▼──────┐   ┌─────▼─────────┐
│ sync_to_cos │  │ update_    │   │ aggregate_    │
│ (Actions→COS)│ │ trends     │   │ reports       │
└──────┬──────┘  └─────┬──────┘   └─────┬─────────┘
       │               │                │
┌──────▼───────────────▼────────────────▼─────────┐
│          内容分发 CDN（国内加速）                  │
│  ① 腾讯云 COS（公有读，主分发）   ← 模型/大文件    │
│  ② jsDelivr（GitHub 加速）       ← JSON/小文件    │
│  ③ Gitee raw（GitHub 仓库镜像）   ← 备用          │
│  ④ GitHub raw / Release          ← 兜底（备份）   │
└──────────────────┬───────────────────────────────┘
                   │ APP 多源降级下载（jsDelivr→Gitee→COS→GitHub）
┌──────────────────▼───────────────────────────────┐
│            StyleMe APP（Android / 鸿蒙 NEXT）      │
│  趋势 JSON / 商品目录 / 模型清单 / GGUF 模型        │
│  仅 GET、端点显式启用、默认零网络（隐私红线）        │
└───────────────────────────────────────────────────┘
```

## 目录结构

| 目录 | 内容 | 更新方式 |
|:---|:---|:---|
| `trends/` | 每周趋势数据（JSON，含色彩/风格/单品趋势） | 爬虫（Actions 周更）+ 手动 |
| `products/` | 商品目录（JSON + images/ 图片） | 管理网页 |
| `models/` | 模型清单（GGUF 等，含 COS/Release 双源 URL） | 管理网页 |
| `reports/` | 匿名上报 schema 与月度聚合（默认无上报） | Actions 月汇总 |
| `crawler/` | 趋势爬虫脚本（Python） | Actions 调用 |
| `admin/` | 管理网页源码（Vue3 + GitHub API） | 手动 push 触发部署 |
| `deploy/` | COS 同步脚本 + 配置手册 | Actions 调用 |
| `app/` | APP 侧多源下载器参考实现（Flutter） | 拷入 APP 工程 |
| `.github/workflows/` | 自动化：周更爬虫 / COS 同步 / 月汇总 / Pages 部署 | 事件触发 |

## 快速开始

### 1. 创建仓库并推送

```bash
# 本目录即仓库内容；在 GitHub 新建空仓库 styleme-data 后：
cd data-admin
git init
git add .
git commit -m "init: data admin architecture"
git branch -M main
git remote add origin git@github.com:<yantongda>/styleme-data.git
git push -u origin main
```

### 2. 配置 Actions 密钥（Settings → Secrets and variables → Actions）

| Secret | 用途 | 必填 |
|:---|:---|:---:|
| `COS_SECRET_ID` | 腾讯云 API 密钥 ID | sync_to_cos 必需 |
| `COS_SECRET_KEY` | 腾讯云 API 密钥 Key | sync_to_cos 必需 |
| `GITEE_TOKEN` | Gitee 仓库同步令牌（可选，镜像 GitHub 仓库） | 可选 |
| `ADMIN_PAT` | 管理网页可用的 GitHub Token（仓库内容写权限） | 管理网页用 |

### 3. 腾讯云 COS（见 `deploy/cos_setup.md`）

创建公有读存储桶（如 `styleme-data-1250000000`，地域 ap-guangzhou），
`sync_to_cos.yml` 会在每次 push 后把 `trends/ products/ models/` 同步到 COS，
并刷新 CDN 缓存（如有）。

### 4. 管理网页

- 源码在 `admin/`，push 后由 `deploy_admin.yml` 自动部署到 GitHub Pages。
- 访问 `https://<yantongda>.github.io/styleme-data/admin/`，输入 PAT 即可编辑数据。

### 5. APP 接入

- 多源下载器参考实现：`app/data_source.dart`（jsDelivr → Gitee → COS → GitHub 降级）。
- 模型分发：`models/models.json` 提供 COS + GitHub Release 双 URL；
  APP `ModelDownloadService.downloadAndActivate` 传入对应 URL 即可。

## 验收对照

| 验收项 | 达成方式 |
|:---|:---|
| 管理网页可正常访问和编辑数据 | admin/ + GitHub Pages + Contents API 读写仓库 JSON |
| APP 可从多个 CDN 下载数据，自动降级 | app/data_source.dart 多源顺序尝试 + 超时回退 |
| GitHub Actions 自动同步到 COS | sync_to_cos.yml（push 触发，cos_sync.py 上传） |
| 模型文件可通过 COS 下载 | models/models.json 含 COS URL；GGUF 走 COS 主分发 |
| 国内访问速度明显提升 | COS（腾讯节点）+ jsDelivr（国内加速）双 CDN |

## 隐私红线（务必遵守）

- 本仓库**不保存任何用户个人信息**；`reports/` 仅定义匿名聚合 schema。
- APP 端上报入口由「电商推荐」开关控制，默认关闭 = 零网络。
- 匿名事件仅含：设备类别、时间片、品类偏好聚合值，无 ID/位置/账号。
- 详见 `docs/privacy_note.md`。
