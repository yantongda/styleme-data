# store_assets · 商店素材（v2 正式版）

生成方式：`python tool/gen_store_assets.py`（Pillow + 微软雅黑，纯离线，无网络）。

| 文件 | 规格 | 用途 | 状态 |
|---|---|---|---|
| `icon_512.png` | 512×512 PNG（32-bit，全不透明） | Play Console「应用图标」 | ✅ 全出血方形，无预切圆角/透明角（商店自动出圆角/圆形蒙版） |
| `icon_1024.png` | 1024×1024 PNG | 源图/备用（其他商店） | ✅ 与 512 同源同设计（渐变+白衣架+三色卡） |
| `feature_graphic.png` | 1024×500 PNG | 商店详情页顶部横幅 | ✅ 中文文案已渲染（应用名 + 三卖点行） |
| `screenshot_1~5.png` | 1080×1920（9:16） | 手机截图（Play 要求 ≥2 张） | ⚠️ 设计稿示意（程序绘制），internal testing 可用；正式轨道前建议真机替换 |

## 截图槽位（设计稿示意）

1. 衣橱首页（拍照建档网格）
2. 组合预览（AI 智能搭配）
3. 单品详情（位置 / 状态 / 护理）
4. 语音整理（一句话归位）
5. 电商推荐设置（可选联网透明化）

真机截图管线：`tool/build_store_screenshots.py`（6 槽位，需模拟器/真机）→ `--ingest` 归一化入库；`screenshots_raw/` 不进 git。

## 再生成 / 调整

```bash
C:/Users/Administrator/.workbuddy/binaries/python/versions/3.11.9/python.exe tool/gen_store_assets.py
```

- 依赖 Pillow（managed python 3.11.9 已带 12.3.0）；字体取 `C:\Windows\Fonts\msyh.ttc` / `msyhbd.ttc`。
- 渐变实现：小图逐像素 + 双线性放大（快且无损）；光斑/柔光：不透明亮色椭圆 + `GaussianBlur`。

### 已知坑（已写进脚本注释，勿再踩）

- **RGBA 画布上 `ImageDraw` 的半透明 fill 是直接替换像素、不做混合**（alpha 混合仅对 RGB 底图 +
  `Draw(img, "RGBA")` 生效）。半透明像素被查看器合成到黑底显示 → 「黑圆 / 硬色块」假象；
  且 **Play 图标不允许半透明像素**。
- 卡片阴影同理弃用，改扁平卡 + 淡描边（与 app 极简主题 elevation 0 一致）。

## 替换指引

直接覆盖同名文件即可（提审清单 `docs/store_submission.md` §4 引用这些名字）。
