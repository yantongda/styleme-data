# StyleMe

端侧 AI 穿搭参谋 —— 面向 50–00 年代居家带娃女性，让她一眼看清自己已有多少衣服、还能怎么穿，由她自己点头。

**一套产品与一套代码架构**：手机 / 桌面 / 网页共用同一套 `ContourStage` 与端侧对话（打字 + 语音输入 + 语音播报），未来镜端只替换中心区域为真人实时镜像；推理后端按设备能力在 T0 端侧 LLM / T1 轻量 / T2 可选云端辅助 / T3 规则安全网之间无感升降级，核心在端侧。

## 主链路
- 打开即「今天穿这套」：中心人形 + 周边按身体锚点排布的授权单品图 + 右上角整数小数字（衣橱里有几件）
- 端侧自然聊天：「今天接孩子想舒服点」「不是这个」「OK」→ 只改一两格，由她点头
- 拍照建档：一张照片自动识主色 + 大类轻确认，不填表，小数字来自真实衣橱
- 点「就穿这套」看明细；「更多」进入原语音首页，保留全部既有能力

## 快速开始
```bash
flutter pub get
flutter run                 # 默认 / 即新主入口（Web / 桌面 / 手机同源）
flutter test --no-pub       # 全量测试
flutter build web --no-pub  # Web 构建
```

镜端预览路由：`/today-mirror`（中心区域接 `ExternalCameraService` 实时帧，无帧自动回退轮廓）。

## 文档
| 主题 | 位置 |
|---|---|
| 项目总览与现状 | [PROJECT_SUMMARY.md](PROJECT_SUMMARY.md) |
| 需求基线 | [docs/PRD.md](docs/PRD.md) |
| 网状关联拓扑（穷尽） | [docs/topology.md](docs/topology.md) |
| 新主链路真机验收 | [docs/device_acceptance_v2.md](docs/device_acceptance_v2.md) |
| 发布阻塞清单 | [docs/release_blockers.md](docs/release_blockers.md) |
| 逐日工作记录 | `.workbuddy/memory/YYYY-MM-DD.md` |
