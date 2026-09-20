// ohosTest 测试入口聚合（DevEco 约定的 List.test.ets）。
//
// 运行前提（当前仓库尚未包含，需在 DevEco/云端补一次）：
//   1) src/ohosTest 需要自带的 module.json5（测试模块清单）；
//   2) 根 build-profile.json5 的 modules 中需要有 test 目标声明。
//   DevEco 里的等价操作：右键 entry → New → OhosTest（向导会补齐上述两项）。
// 补齐后执行 `hvigor test`（或 DevEco 的 Run Test）即可跑本文件聚合的用例。
import sherpaTtsTest from './SherpaTtsService.test';
import modelMirrorTest from './ModelMirrorService.test';

export default function testsuite(): void {
  sherpaTtsTest();
  modelMirrorTest();
}
