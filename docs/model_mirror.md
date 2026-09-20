# StyleMe 模型国内镜像（Gitee）

> 目的：让端侧模型的下载在中国大陆网络下**真正可用**。上游 sherpa-onnx 的
> 模型只发布在 GitHub Releases，而 github.com 在大陆不可达，公共 gh-proxy 代理
> 实测极不稳定（0.07 MB/s 或 TLS 证书错误），因此自建 Gitee 镜像。

## 1. 镜像位置

- 仓库：<https://gitee.com/yan-tongda/styleme-models>（**公开**，App 匿名 GET）
- 发行版：`models-v1`
- 下载基址：`https://gitee.com/yan-tongda/styleme-models/releases/download/models-v1/`

| 模型 | 归档 | 原始大小 | 分片 | MD5 |
|---|---|---|---|---|
| ASR（流式 Zipformer zh 14M） | `sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23.tar.bz2` | 73,748,274 B | 3 片（26/26/18.33 MB） | `2f03840950c3d1aa859e3b21ade3441b` |
| TTS（VITS zh-ll） | `sherpa-onnx-vits-zh-ll.tar.bz2` | 118,840,292 B | 5 片（26×4 + 9.33 MB） | `e3c2351c7befe20e2050445bfc94c74f` |

清单（`assets/models/manifest.json`）中这两项的 `download_parts` / `part_sizes` /
`size_bytes` / `md5` 即对应上表；`download_urls` 保留 GitHub 直链作为**境外**备用源。

## 2. 为什么必须「分片」

两个都是实测出来的硬约束：

1. **Gitee 单文件上限 100MB**。113.33MB 的 TTS 归档被直接拒绝：
   `{"message":"验证失败：文件大小已超出限制：100 MB"}`。
2. **Gitee 发行版附件的 CDN 不支持 Range**：带 `Range: bytes=0-4095` 的请求
   仍然返回 `200` + **完整文件**（实测 73,748,274 B 全量返回）。也就是说，单文件
   内部无法断点续传。

因此把归档切成 ≤26MB 的分片：既绕过 100MB 上限，又把**重试粒度降到单片**——
中断后只重下当前那一片（已完成片会被跳过，不再产生请求）。

## 3. App 侧实现

- `ModelDownloadService.downloadParts()`：按序下载到 `<dest>.part<i>` → 全部完成后
  流式拼接为 `<dest>.part` → MD5（流式校验，避免 GB 级文件读入内存）→ 提升为目标文件
  → 清理分片。
- 依据 `part_sizes` 判定「已完成分片」并在恢复时跳过；暂停保留已完成分片，取消全部清理。
- `ModelDownloadProvider` 无需感知：`downloadAndExtractArchive()` 在
  `ModelInfo.hasParts` 时自动走分片通道，之后照常解压。
- 归档解压仍走原逻辑（ASR 抽取 encoder/decoder/joiner + tokens；TTS 保留目录结构）。

## 4. 发布 / 更新镜像（重新上传）

```bash
# 1) 拿到新归档（例如从 hf-mirror 取原始文件后自行打包，见第 5 节）
# 2) 上传（自动分片 + 打印清单片段）
python tool/publish_model_mirror.py \
  --token <GITEE_TOKEN> \
  --repo yan-tongda/styleme-models --tag models-v1 \
  --archive sherpa-onnx-vits-zh-ll.tar.bz2
# 3) 把打印出的 download_parts / part_sizes / size_bytes / md5 贴回
#    assets/models/manifest.json（或先跑 python 脚本批量改再跑测试）
```

附件管理（清理历史文件 / 查看现状）：

```bash
# 列出附件（含 id；release 对象本身不返回 id）
python tool/publish_model_mirror.py --token <T> --repo yan-tongda/styleme-models \
  --tag models-v1 --list
# 按名称删除历史附件
python tool/publish_model_mirror.py --token <T> --repo yan-tongda/styleme-models \
  --tag models-v1 --delete-stale _probe.txt \
  --delete-stale sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23.tar.bz2
```

> 2026-09-20 已清理：早期上传的探针文件与「单文件 ASR 副本」均已删除，发行版只剩 8 个分片。
> 需要改发行版说明时**必须带上 `tag_name`**，否则 Gitee 会静默忽略 PATCH（返回体看似成功）。
> 权威清单同时写在发行版说明与仓库 README 里，避免有人误用非 `.00N` 文件。

脚本要点（踩过的坑）：
- 上传端点用**数字 release id**：`POST /repos/{owner}/{repo}/releases/{release_id}/attach_files`
  （用 tag 名会 404）。
- Windows 上 curl 必须 `--ssl-no-revoke`，否则 schannel 报
  `CRYPT_E_REVOCATION_OFFLINE`。
- **空仓库不能设为公开**（`空仓库不支持设置为公开仓库`）→ 先建首个提交（可用
  Contents API 写 README），再 `PATCH` 设为 `private=false`。

## 5. 上游归档怎么取（GitHub 不可达时）

hf-mirror 上有同一模型的**原始文件**（非归档），速度 5–13 MB/s：

- ASR：`https://hf-mirror.com/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23/resolve/main/<file>`
  （encoder/decoder/joiner 的 fp32 与 int8 版本 + `tokens.txt`）
- TTS：`https://hf-mirror.com/csukuangfj/sherpa-onnx-vits-zh-ll/resolve/main/<file>`
  （`model.onnx`、`tokens.txt`、`lexicon.txt`、`*.fst`、`dict/**`）

用 `tarfile` 打包为 `tar.bz2`（保持 `dict/` 等子目录结构）后即可上传。注意 TTS 官方
归档还含 `espeak-ng-data`（仅供中英混读），本镜像未包含；中文合成不受影响，
App 侧关键文件校验只要求 `tokens.txt` + `model.onnx`/`vits.onnx`。

## 6. 验证

- 本地确定性测试：`test/model_download_http_test.dart`（分片下载/跳过已完成片/暂停保留）。
- **真实镜像测试**（默认跳过）：

```bash
STYLEME_NET_TEST=1 flutter test test/model_download_network_test.dart --plain-name "真实 Gitee"
```

实测结果（2026-09-20）：ASR 3 片 70.3MB/36s、TTS 5 片 113.3MB/58s，两者 MD5 校验通过，
解压后 ASR 得 4 个关键文件、TTS 得 `model.onnx` + `tokens.txt`，即 App 真实链路全通。
