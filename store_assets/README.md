# store_assets · 商店素材（v1 初稿，可替换）

| 文件 | 规格 | 用途 |
|---|---|---|
| `icon_512.png` | 512×512 PNG | Play Console「应用图标」（上传后商店自动出圆角/圆形蒙版，故图中未预切圆角） |
| `feature_graphic.png` | 1024×500 PNG | Play 商店详情页顶部横幅 |

## 再生成 / 调整

```bash
dart run tool/gen_store_assets.dart
```

- 纯 Dart + `image` 包离线绘制，4x/2x 超采样后立方插值缩小（边缘平滑）。
- 设计元素：紫粉对角渐变 + 白色衣架 + 三色卡（图标）；手机衣橱网格 + 三徽章（盾=本地隐私 /
  闪电=离线 AI / 衣架=智能衣橱）（功能图）。
- **未渲染文字**（无中文字体位图）：功能图徽章下方的灰色圆条是文案占位。
  建议用 Canva/PS 叠加中文文案（如「数据不出设备」「离线 AI 推荐」「智能衣橱管理」，
  16~20% 高度、深灰 #4A4458），或提供 ttf 后在脚本里接入 `drawString`。

## 手机截图（Play 要求 ≥2 张）

`tool/build_store_screenshots.py` 的 6 槽位管线需要**模拟器或真机**（无设备时该脚本无法产出）。
流程：启动应用 → 跑脚本截取 6 槽位 → `--ingest` 归一化入库（`screenshots_raw/` 不进 git）。

## 替换指引

直接覆盖同名文件即可保持文件名不变（提审清单 `docs/store_submission.md` 引用这些名字）。
