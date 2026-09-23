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

---

## 0.1 HarmonyOS 4.x 设备专章（2026-09-23 实测补充）

**实测设备**：HUAWEI Pura 70 Pro+（HBN-AL80），HarmonyOS 4.x（含 Android 兼容层）→ **可装 apk**。

**实测现象**：`adb devices` 为空，但 USB 枚举里**只有 HDC 接口，没有 ADB 接口**。

```
VID_12D1&PID_1101&MI_00   HDC Interface    Service=WINUSB      ← 鸿蒙调试
VID_12D1&PID_1101&MI_01   HUAWEI Pura 70 Pro+  Service=WUDFWpdMtp  ← MTP（正常）
VID_12D1&PID_5000         "HDC Device"     Service=WINUSB      ← 鸿蒙调试
```

**根因**：HarmonyOS 4.x 的开发者选项里有**两个独立开关**：

| 开关 | 作用 |
|---|---|
| **USB 调试** | 只启用 **HDC**（鸿蒙调试协议），`adb` **看不到** |
| **"仅充电"模式下允许 ADB 调试** | **必须单独打开**，才会枚举出 ADB Interface |

只开前者 → 只有 HDC；**两者都开** → 同时出现 HDC 与 ADB 接口，`adb devices` 才有输出。

### 开启步骤（手机侧）

1. 设置 → 关于本机 → 连点「版本号」7 次，解锁开发者选项
2. 设置 → 系统和更新 → 开发人员选项
3. 打开 **「USB 调试」**
4. **同时打开「"仅充电"模式下允许 ADB 调试」**（关键，容易漏）
5. 若列表里有「USB 调试（安全设置）」也一并打开
6. **拔插数据线**；下拉通知栏，把 USB 连接方式选为 **传输文件(MTP)**
7. 手机弹出「是否允许 USB 调试？」→ 勾选「始终允许」→ 确定

### 验证

```bash
python tool/check_usb_enum.py        # 应出现「ADB 调试」角色，且不再是「只有 HDC」
D:/Android/platform-tools/adb.exe devices    # 应显示 <序列号> device
```

> ⚠️ **若第 4 步找不到该开关**：说明该 ROM 屏蔽了 ADB 通道（部分华为/荣耀机型如此）。
> 此时只能走 **HDC**（需 DevEco Studio 的 `hdc.exe`，本机未安装）
> 或**用 U 盘/文件管理器直接拷贝 apk 手动安装**（见 §0.2）。

### 已排除的误判

排查中被一个**工具 bug** 误导了两轮：旧版 `check_usb_enum.py` 只读
`Enum\USB\VID_xx&PID_xx` 父节点的值，而该节点是「复合设备」，值本就稀少
（只有 `DeviceDesc`/`Service=usbccgp`），**真实型号与驱动绑定在实例子键里**。
所以脚本误报「驱动未装/未知设备」，实际**驱动全部正常**。
已修正为递归下钻实例子键（2026-09-23）。

---

## 0.2 无 ADB 时的旁路安装（**本机当前主推路径**）

> **2026-09-23 实测定论**：HUAWEI Pura 70 Pro+（HarmonyOS 4.x）的开发人员选项里
> **只有「USB 调试」，没有「"仅充电"模式下允许 ADB 调试」**，USB 枚举只暴露 HDC 接口
> → **该 ROM 屏蔽 ADB，`adb` 不可用（blocker B9，无解）**。
> **但 MTP 通道正常**（Windows 已识别 `HUAWEI Pura 70 Pro+`），可直接侧载 apk。

### 步骤（3 分钟）

**① 清数据**（关键，否则测不出白屏修复）
手机 → 设置 → 应用 → 应用管理 → StyleMe → 存储 → **清除数据**
（若尚未安装过，跳过此步）

**② 传包**
方式 A（推荐）：数据线连电脑 → Windows 资源管理器 → 此电脑 →
`HUAWEI Pura 70 Pro+` → 内部存储 → 把
`D:\StyleMe\build\apk_fixed\StyleMe-1.1.2-universal.apk` 拖进去
方式 B：微信「文件传输助手」发给自己 → 手机端点击下载

**③ 安装**
手机「文件管理」→ 找到该 apk → 点击 → 允许「安装未知来源应用」→ 安装

> **务必用通用包**（`StyleMe-1.1.2-universal.apk`，158 MB，含全部 ABI）。
> 不要用分包，避免「ABI 不匹配 → 安装失败」被误判成 App 问题。

### ④ 验收判据（白屏修复）

| 项 | 期望 |
|---|---|
| 打开应用 | **立即**出现启动页（紫色衣架图标 + "StyleMe"），**不是纯白** |
| 首次点麦克风 | 此时才弹权限框（启动时**不**弹） |
| 冷启动速度 | 高端机 ≤ 3s 进入语音首页 |

### ⑤ 若仍白屏 —— 取日志

`boot_log.txt` 落在应用沙盒：
```
Android/data/com.styleme.app/files/boot_log.txt
```
用手机「文件管理」进入该目录（Android 11+ 需在「文件」App 里启用
「显示 Android/data」或直接用手机自带文件管理器）复制出来回传。

该文件含 `main.enter` → `runApp.called` → `bootstrap.done` 全链路时间戳，
一眼能看出卡在哪一步。

---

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
