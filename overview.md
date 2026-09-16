# StyleMe 模型下载 + 轻量模型分档推荐/自适应加载 — 完成情况

## 完成内容

实现了「App 内大模型下载」与「轻量模型分档推荐 + 自适应加载」两大功能，已通过编译与 47 项相关测试。

### 新增文件
- `lib/core/device_utils.dart`：设备分级与推理参数自适应
  - `getRamGb()` 读取 `/proc/meminfo` 内存；`getRecommendedModelId()` 按 RAM 推荐档位（≥8GB→3B / ≥4GB→1.5B / 否则 0.5B）；`getRecommendedThreads()`、`getRecommendedContextLength(modelId)`（≤1.5B→1024，否则 2048）、`isLowEnd()`。
- `lib/services/model_manifest_service.dart`：从 CDN 拉取 `models/manifest.json`（多源降级），`ModelInfo` 解析（兼容 download_urls 数组/单串）、`filterBy  Device`（按 RAM 过滤 + 推荐置顶）、`pickRecommended`。
- `lib/services/model_download_service.dart`：基于 `dart:io HttpClient` 的流式下载 + Range 断点续传 + 进度回调 + 取消令牌 + 多镜像降级 + MD5 校验 + 沙盒落盘；保留 legacy `downloadAndActivate`/`transport` 接口（既有测试依赖）。
- `lib/providers/model_provider.dart`：`ChangeNotifierProvider` 管理下载状态（notDownloaded/downloading/completed/failed）、当前模型、进度、切换与删除；下载完成自动加载生效，删除回退规则引擎。
- `lib/screens/model_management_screen.dart`：模型列表页——说明卡片（WiFi/本地/不上传）、RAM 与推荐档位卡片、每模型下载进度/取消/使用/删除；首次引导「立即下载」自动拉起推荐模型下载。

### 修改文件
- `lib/app.dart`：新增路由 `/model-management`。
- `lib/screens/settings_screen.dart`, `lib/screens/first_run_guide.dart`：设置入口「模型管理」卡片 + 引导弹窗「立即下载 / 稍后下载」。
- `lib/services/llm_service.dart`：`buildEngineConfig` 按 RAM 设定 `n_ctx`/`n_threads`，低端机关闭 GPU。

## 关键决策
- **未引入 `dio`/`http`**：项目零网络红线（pubspec 明确不涉及任何网络包）。改用原生 `dart:io HttpClient` 实现流式 + Range 断点续传，特性等价满足流式/进度/取消/多源/MD5/GET-only。
- **`kModelManifestUrls` 为占位**：`model_manifest_service.dart` 中的 CDN 地址为占位注释，**发布前需替换为实际 CDN**（多降级源）。
- 下载/校验端点默认空，未配置时零网络请求。

## 修复的问题
- `model_provider.dart`：补充 `database_helper`/`model_version`/`path` 导入；`ModelPathsResolver`→`ModelPaths`；移除重复的 `isDownloaded` 定义；`useModel` 改用完整路径加载。
- `model_download_service.dart`：补全 `ModelDownloadTransport` typedef；本环境 `HttpClient.close()` 返回 `void`，移除非法 `await`。
- 静态分析 0 error，47 项模型相关测试全部通过。

## 验证
- `flutter analyze --no-pub`：0 error / 0 warning（仅 Dart telemetry 沙箱卸载报权限错，与代码无关）。
- `flutter test`（model_abstraction / model_manager / llm_service）：47 passed。
- 注：本环境 Flutter 分析/测试需先 `rm -f D:/flutter/bin/cache/lockfile`;telemetry 日志权限错误为环境限制不影响结果。

## 后续事项
- 配置真实 `kModelManifestUrls`（CDN 多源）与 manifest.json 内容（0.5B/1.5B/3B 三档 Q4_K_M）。
- 真机验收：下载流程、断点续传、切换、删除、自适应推理参数在实际设备上的表现。
- HarmonyOS 侧同步：本特性为 Flutter 层，鸿蒙需另做对应能力对齐。
