# 真机验收执行指南（P5 质量关卡 · 唯一阻塞项移交）

> 生成：2026-09-21 | 适用版本：v1.1.1+2（DB v17）
> **前提**：本机 `adb devices` 实测为空 → **无任何设备连接**，Agent 无法执行本节。以下步骤需由你在有设备的环境完成。
> 完整 14 节清单见 `docs/manual_test_checklist.md`；本文只给「最短可行路径」。

---

## 0. 环境准备（5 分钟）

```bash
# 1) 确认设备已连接（应看到 device 状态，不是 unauthorized/offline）
D:/Android/platform-tools/adb.exe devices

# 2) 安装 release APK（157.43MB，签名已验）
D:/Android/platform-tools/adb.exe install -r build/app/outputs/flutter-apk/app-release.apk
```

> 若 `adb devices` 仍为空：开启手机「开发者选项 → USB 调试」，换数据线（部分线仅充电），
> 或 Windows 上装厂商 USB 驱动。**这一步是后续全部验收的前置。**

## 1. 部署与首启（关键：无模型也必须可用）

| # | 操作 | 期望 |
|---|---|---|
| 1.1 | 冷启动计时 | 高端机 ≤ 3s |
| 1.2 | 首启引导 | 出现「模型步骤」页，可**跳过** |
| 1.3 | 跳过模型直接进主界面 | 主界面顶部出现「模型未下载」提示条，但**衣橱/推荐等功能可正常进入** |
| 1.4 | 建立一条衣物记录（拍照） | 权限弹窗 → 授予 → 图片进沙盒，网格出现缩略图 |

## 2. 模型下载全链路（A~E，本次验收核心）

用 `tool/verify_download_device.py` 做实时日志辅助：
```bash
python tool/verify_download_device.py           # 打印引导
python tool/verify_download_device.py --watch   # 实时跟日志
```
日志标签：`[NET]`（网络类型）、`[WIFI-QUEUE]`（仅 WiFi 队列）、`[DL]`（下载进度/续传）。

| 项 | 场景 | 期望 |
|---|---|---|
| A | **移动网络下点下载** | 弹出网络门禁确认框（明示体积 + 流量提示）；**不确认就不下载** |
| B | 选「仅 WiFi」后在移动网络下 | 进入等待队列（`[WIFI-QUEUE]`），切到 WiFi 后**自动开始** |
| C | 下载中**暂停 → 继续** | 从已完成分片继续（不发重复请求，`[DL]` 可见跳过日志） |
| D | 下载完成 | 自动加载模型，主界面提示条消失；MD5 校验通过 |
| E | 飞行模式下点下载 | 明确报错文案（非静默失败、非崩溃） |

**Gitee 分片专项**（大陆网络必测）：
- ASR 3 片 / TTS 5 片，逐片下载 → 拼接 → MD5 与清单一致。
- 若失败，记录 `[DL]` 日志与失败分片序号。

## 3. 权限与拒绝态（每项都要测「拒绝」路径）

| 权限 | 授予路径 | **拒绝路径（重点）** |
|---|---|---|
| 相机 | 拍照录入成功 | 出现引导文案 + 可跳系统设置；不崩溃 |
| 麦克风 | 语音指令识别成功 | 提示且**不卡在监听态** |
| 相册 | 选图成功 | 同上 |
| 通知 | 收到洗护提醒 | 拒绝后功能不报错 |

## 4. 五态自检（每个核心页面过一遍）

**空态 / 加载态 / 错误态 / 无网态 / 权限拒绝态** —— 衣橱首页、推荐页、语音首页、单品详情、试穿预览、模型管理、语音包页。

## 5. 语音包与商业化

| 项 | 期望 |
|---|---|
| 4 个包展示 | builtin-female 免费 / male-magnetic ¥6（7 天试用）/ lively-girl 赞助免费 / system-default |
| 试听 | 临时加载，不改变当前音色 |
| 试用 | 只记一次（重进不重置） |
| 兑换码 | `SM-<KEY>-<rand>-<8hex>` 可校验；篡改被拒 |
| **付费包下载（重点）** | male-magnetic / lively-girl **仅 GitHub 直链，大陆可能下载失败** —— 必须实测并记录 |
| 删除回退 | 删除语音包后回退 builtin，不静默失败 |

## 6. 试穿 / 试衣镜 / 鸿蒙（次要）

- 试穿预览：三身高切换、拖地判定、美妆灵感、护理卡。
- 试衣镜模式：横屏分栏、大屏布局不破版。
- 鸿蒙：见 `docs/ohos_test_acceptance.md`（需 DevEco，本机不可能完成）。

---

## 7. 验收后动作

1. **采集截图**（同时解决 P6 素材缺口）：
   ```bash
   D:/Android/platform-tools/adb.exe exec-out screencap -p > screenshots_raw/01_wardrobe.png
   # 槽位：01_wardrobe / 02_recommend / 03_voice / 04_tryon / 05_care / 06_mirror
   python tool/build_store_screenshots.py           # 产出商店就绪图 + manifest.json
   python tool/build_store_screenshots.py --check   # 6 槽全就绪才 exit 0 = 发布门禁
   ```
2. **记录性能基线**：填入 `docs/performance_report_template.md`（冷启动、内存、帧率）。
3. **反馈结果**：把每节的通过/失败 + 日志片段回给 Agent，由 Agent 修缺陷并重建 AAB。

## 8. 常见踩坑

| 现象 | 处置 |
|---|---|
| 安装报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | `adb uninstall com.styleme.app` 后再装 |
| release 包安装后被系统杀 | 检查是否被厂商省电策略限制（白名单） |
| 下载卡在 0% | 检查是否被门禁拦下未确认；看 `[DL] GET start=` 是否有输出 |
| 小米/华为/OPPO/vivo 启动异常 | 分别抽查一次启动 + 相机权限（ROM 差异项） |
