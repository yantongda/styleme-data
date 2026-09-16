# StyleMe 数据管理后台 - 管理网页

Vue 3 + Vite + GitHub Contents API。push 后由 `deploy_admin.yml` 自动部署到 GitHub Pages。

## 本地开发

```bash
cd admin
npm install
cp .env.example .env.local   # 修改为你的仓库 yantongda/styleme-data
npm run dev                  # 默认 http://localhost:5173
```

## 部署

修改 `admin/` 后 push 到 main，GitHub Actions 自动构建部署：
`https://<yantongda>.github.io/styleme-data/admin/`

## 认证

- 打开管理网页 → 输入 **GitHub Personal Access Token**（需仓库 `contents: write` 权限）
- 输入仓库名 `owner/styleme-data`
- Token 仅存浏览器 localStorage，请用最小权限 Token（建议单独建、可随时吊销）

## 功能

| 视图 | 说明 |
|:---|:---|
| 趋势管理 | 浏览每周趋势 JSON，选择年份/周文件，直接编辑保存（commit） |
| 商品管理 | 商品列表预览 + products.json 编辑 |
| 模型管理 | 模型清单预览（含 COS/Release 双源链接）+ models.json 编辑 |
| 统计查看 | 只读展示匿名上报月度聚合 |

## Token 创建指引

1. GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens
2. Repository access：仅 styleme-data
3. Permissions → Contents：Read and write
4. 生成后粘贴到网页
