// ohosTest 测试入口聚合（DevEco 约定的 List.test.ets）。
//
// 脚手架已补齐（commit 2ac515f）：
//   1) src/ohosTest/module.json5（测试模块清单）；
//   2) entry/build-profile.json5 的 targets 中已有 ohosTest 目标。
// 在 DevEco 里右键 entry 的 ohosTest 源集 → Run，或命令行
// `hvigorw --mode module -p module=entry@ohosTest test` 即可执行本文件聚合的用例。
// 操作细节见 docs/ohos_test_acceptance.md。
import sherpaTtsTest from './SherpaTtsService.test';
import modelMirrorTest from './ModelMirrorService.test';

export default function testsuite(): void {
  sherpaTtsTest();
  modelMirrorTest();
}
