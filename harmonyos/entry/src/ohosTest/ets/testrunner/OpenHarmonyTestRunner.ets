// [API 12+] ohosTest 测试运行器（DevEco 标准模板，最小实现）
//
// 职责：hvigor/DevEco 执行 `test` 任务时，由本类拉起测试模块的 TestAbility，
// 后者再调用 Hypium.hypiumTest(...) 运行 List.test.ets 聚合的用例。
//
// 说明（重要）：本文件是**按标准模板编写的最小实现**。若本地 DevEco 生成的
// OpenHarmonyTestRunner 与本文不同（例如从 testability 配置读取额外参数），
// 请以「右键 entry → New → OhosTest」生成的产物为准——那一步会把本文件覆盖成
// 官方版本，其余脚手架（module.json5 / TestAbility / 资源 / 测试用例）保持不变。
import { abilityDelegatorRegistry, TestRunner } from '@kit.TestKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG: string = 'testTag';

export default class OpenHarmonyTestRunner implements TestRunner {
  constructor() {
  }

  onPrepare(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'OpenHarmonyTestRunner onPrepare');
  }

  onRun(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'OpenHarmonyTestRunner onRun');
    const delegator: abilityDelegatorRegistry.AbilityDelegator =
      abilityDelegatorRegistry.getAbilityDelegator();
    const args: abilityDelegatorRegistry.AbilityDelegatorArgs =
      abilityDelegatorRegistry.getArguments();
    // 测试模块名与入口 Ability 名需与 ohosTest/module.json5 保持一致。
    const moduleName: string = args.parameters['-m'] ?? 'entry_test';
    delegator.startAbility({
      bundleName: args.bundleName,
      moduleName: moduleName,
      abilityName: 'TestAbility',
      parameters: {}
    }).then(() => {
      hilog.info(0x0000, TAG, '%{public}s', 'startAbility TestAbility ok');
    }).catch((err: BusinessError) => {
      hilog.error(0x0000, TAG, 'startAbility TestAbility failed %{public}d %{public}s',
        err.code, err.message);
    });
  }
}
