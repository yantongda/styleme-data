# StyleMe 授权图鉴 · 每日自动化流程

> 目标：每天即梦积分到账后，自动按 `taxonomy.json` 版本化标签体系补齐下一批授权主图 + 纯微距特写，归位、导出内置图、构建、测试并同步双仓。

## 前置条件
- 即梦 DSH 插件 `@local/dsh-jimeng-seedance` 已启用；**调用前需退出即梦桌面客户端**（独占 Cookies 数据库）。
- 模型固定 `high_aes_general_v50_flash`（Seedream 5.0 Flash），3 积分/张。
- 主图 + 特写 = 6 积分/件；每日 40 积分约可跑 **6 件 / 12 张**（留 4 积分缓冲）。
- 拍摄层锁死在 `taxonomy.json.master_prompt`，只换【风格段】和【主体段】；特写用 `detail_suffix`（纯微距，不出现整件）。

## 每日执行 SOP（Agent 定时任务按此运行）
1. `jimeng_status` 查余额；若 `< 36` 积分先做**零点复核**（不扣费）：
   - `python tool/wardrobe_assets/check_jimeng_cookies.py` 检查 `Partitions/dreamina-web/Network/Cookies` 的 mtime 是否为当天。
   - 若为 `STALE`（即梦桌面端当日未打开，Cookies 仍是旧会话，接口会误报 0 积分）：打开即梦 AI 桌面端（`%LOCALAPPDATA%\Programs\dreamina-desktop\即梦 AI.exe`）刷新登录态与积分，待 Cookies mtime 更新到当天后**完全退出客户端**（释放独占锁），再重跑 `jimeng_status`。
   - 仅当复核后余额仍 `< 36` 积分才跳过本日并报告，不扣费。
2. `python tool/wardrobe_assets/next_batch.py --count 6` 取下一批待生成项的 `main`/`detail` 提示词。
3. 对每项调用两次 `jimeng_image`（`model=high_aes_general_v50_flash`, `ratio=1:1`），记录返回的**任务 ID**与 `id`/`kind` 写入 `batch_map.json`。
4. `python tool/wardrobe_assets/place_batch.py --map batch_map.json` 按任务 ID 精确归位到 `wardrobe_assets/<风格>/<品类>/`，更新 `items.csv` 状态。
5. `python tool/wardrobe_assets/attribute_vector.py` 按 `ml/attributes_schema.py` 的 **60 维核心属性**（9 组）生成 `attribute_vectors.jsonl`；再运行 `gen_flutter_manifest.py` 导出 512×512 ASCII 文件名到 `assets/gallery/`，更新 `generated_asset_manifest.dart`。
   同批运行 `python tool/wardrobe_assets/export_ml_dataset.py`，把已生成主图与 60 维标签同步到 `ml/data/wardrobe_gallery.csv`（训练标注基线）。
6. `flutter pub get` → `flutter analyze --no-pub` → `flutter test --no-pub` → `flutter build web --no-pub`。
7. `python tool/build_aab.py --universal` → `python tool/verify_apk.py <最新 rN.apk>`；把 `PROJECT_SUMMARY.md` / `docs/PRD.md` / `docs/device_acceptance_v2.md` / `docs/release_blockers.md` 中的最新包号更新为 rN。
8. `git add -A && git commit && git push origin master`；再运行 `python .workbuddy/scripts/push_github_api.py`（环境变量 `GH_TOKEN`）增量同步 GitHub 镜像。
9. 报告：本批完成件数、剩余待生成件数、即梦余额、最新包号与双仓同步状态。

## 标签演进（时尚是发展的）
- **60 维核心属性（`ml/attributes_schema.py`）不动**：云端训练、端侧识别、推荐与衣橱统计统一以它为契约。
- 新增/合并/停用风格、别名、迁移规则一律改 `wardrobe_assets/taxonomy.json` 并升 `version`，再跑 `generate_prompts.py`、`resolve_tags.py` 与 `attribute_vector.py`。
- 图鉴页「衣橱 N 件 · 按标签分」来自 `wardrobe_tag_counts.json`（由 `resolve_tags.py` 归一），与手机/镜端右上角小数字语义一致。

## 积分与合规
- 即梦平台自动打「AI生成」水印（合规要求，保留不裁切）；提示词固定段已写「无 Logo / 无字标 / 无仿款」，图鉴只作风格示意。
- 接口返回 JPEG 字节却以 `.png` 命名，`place_batch.py` 统一转真 PNG；`gen_flutter_manifest.py` 缩放到 512×512 并输出 ASCII 文件名，规避各端 URL 编码问题。
