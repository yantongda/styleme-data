# StyleMe 鸿蒙 NEXT 版（ArkTS）

纯本地 AI 穿搭助手 — HarmonyOS NEXT 原生实现。原 Flutter 版本位于项目根目录（保持不变），本目录为鸿蒙工程。

## 快速开始

1. 安装 DevEco Studio 5.0+ 与 HarmonyOS SDK（API 12）
2. `File → Open` 选择本目录
3. `Build → Build HAP(s)/APP(s)` 或命令行 `hvigorw assembleHap --mode module -p module=entry@default`
4. 运行到 HarmonyOS NEXT 真机/模拟器（首次启动需同意隐私协议）

## 已实现

- ✅ 底部导航三 Tab（首页 / 衣橱 / 设置）+ Navigation 路由
- ✅ 衣橱列表（分类筛选 + 语音搜索 + LazyForEach）+ 新增单品（相册选图 / 相机拍摄）+ 单品详情
- ✅ RDB 数据库 17 张表（与 Android 版 schema 一致）+ Preferences + Asset 安全存储
- ✅ 语音：离线识别（衣橱语音搜索）+ 播报（首页推荐朗读）
- ✅ 通知：临时位置归位提醒（系统定时 + 即时通知兜底）
- ✅ 位置指引：家具照片分区标注（归一化坐标落库）
- ✅ 设置：性能模式 / 电商开关（默认关，零网络）/ 开发模型路径（长按版本号输入）/ 隐私政策
- ✅ 隐私合规：首次启动协议弹窗

## 说明

- 推荐引擎当前为**规则推荐**（LLM 文案生成待鸿蒙原生 llama 方案，与 Android 现状一致）
- 权限：相机 / 麦克风 / 相册 / 提醒，按需申请并说明用途
- 详见 `docs/harmonyos_migration.md`
