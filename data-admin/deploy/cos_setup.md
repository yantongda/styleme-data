# 腾讯云 COS 配置手册

用于 StyleMe 数据分发（模型 GGUF / 趋势 JSON / 商品图片），国内主分发通道。

## 1. 创建存储桶

1. 登录[腾讯云控制台](https://console.cloud.tencent.com/cos) → 存储桶 → 创建存储桶
2. 名称：`styleme-data-1250000000`（桶名全局唯一，替换数字部分）
3. 地域：`ap-guangzhou`（华南，可改近用户地域）
4. 访问权限：**公有读私有写**（数据要供 APP 匿名 GET）
5. 开启：版本控制（可选）、默认加密（可选）

## 2. 配置跨域（可选，管理网页不直连 COS 可跳过）

存储桶 → 权限管理 → 跨域访问 CORS 规则：
```
AllowedOrigin: https://<yantongda>.github.io
AllowedMethod: GET, HEAD
AllowedHeader: *
ExposeHeader: ETag
MaxAgeSeconds: 600
```

## 3. 创建 API 密钥（供 GitHub Actions）

1. 访问[访问管理 CAM](https://console.cloud.tencent.com/cam/capi) → API 密钥管理
2. 新建密钥，得到 `SecretId` / `SecretKey`
3. 建议创建**子账号** + 最小权限策略（仅 `QcloudCOSFullAccess`），避免用主账号密钥

## 4. 配置 GitHub Actions Secrets

仓库 Settings → Secrets and variables → Actions：

| Secret | 值 |
|:---|:---|
| `COS_SECRET_ID` | SecretId |
| `COS_SECRET_KEY` | SecretKey |

变量（Settings → Variables）：
| 变量 | 值 |
|:---|:---|
| `COS_BUCKET` | `styleme-data-1250000000` |
| `COS_REGION` | `ap-guangzhou` |

## 5. 触发同步

push 修改 `trends/ products/ models/` 后，`sync_to_cos.yml` 自动上传。
手动触发：Actions → Sync to Tencent COS → Run workflow。

## 6. （可选）CDN 加速

1. 控制台 → CDN 域名管理 → 添加域名（如 `cdn.styleme.cn`）→ 源站类型 COS 存储桶
2. 在 COS 桶开启「自定义加速域名」绑定
3. `models/models.json` 的 `urls.cos` 换成 CDN 域名（可选，速度更好）
4. 如需自动刷新：workflow 里安装 `cos-python-sdk-v5` 后调用 `refresh_dir`（见 cos_sync.py 注释）

## 7. 模型文件上传（首次）

模型 GGUF 较大（约 1GB），建议直接控制台/工具上传到 COS：
```
models/qwen2.5-1.5b-instruct-q4_k_m.gguf
```
同时发布 GitHub Release（附件同名文件）作为备份源；
更新 `models/models.json` 的 `urls.cos` 与 `urls.release` 与 `md5`。

## 验证

```bash
# 公有读验证
curl -I https://styleme-data-1250000000.cos.ap-guangzhou.myqcloud.com/trends/2026/trends_2026_w34.json
# 预期 HTTP/1.1 200 与 Content-Type: application/json
```
