// [API 12+] ohosTest 测试入口 Ability（DevEco 标准模板）
//
// 作用：作为测试模块的入口 Ability，被 OpenHarmonyTestRunner 拉起后调用
// Hypium.hypiumTest(...) 执行 List.test.ets 聚合的用例。
//
// 说明：本文件按 DevEco「New → OhosTest」生成的模板编写；若本地 DevEco 版本
// 生成的模板不同，以向导产物为准（结构等价即可）。
import { UIAbility, Want, AbilityConstant } from '@kit.AbilityKit';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { Hypium } from '@ohos/hypium';
import testsuite from '../test/List.test';

const TAG: string = 'testTag';

export default class TestAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onCreate');
    hilog.info(0x0000, TAG, '%{public}s', 'want param:' + JSON.stringify(want) ?? '');
    hilog.info(0x0000, TAG, '%{public}s',
      'launchParam:' + JSON.stringify(launchParam) ?? '');

    const abilityDelegator = abilityDelegatorRegistry.getAbilityDelegator();
    const abilityDelegatorArguments = abilityDelegatorRegistry.getArguments();
    const timeout = abilityDelegatorArguments.parameters['-s timeout'] ?? '5000';
    const testCase = abilityDelegatorArguments.parameters['-s class'] ?? '';
    hilog.info(0x0000, TAG, 'start run testcase: %{public}s', testCase);
    Hypium.hypiumTest(abilityDelegator, abilityDelegatorArguments, testsuite,
      timeout, testCase);
  }

  onDestroy(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onWindowStageCreate');
    windowStage.loadContent('testability/pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x0000, TAG, 'Failed to load the content. Cause: %{public}s',
          JSON.stringify(err) ?? '');
        return;
      }
      hilog.info(0x0000, TAG, '%{public}s', 'Succeeded in loading the content.');
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onWindowStageDestroy');
  }

  onForeground(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onForeground');
  }

  onBackground(): void {
    hilog.info(0x0000, TAG, '%{public}s', 'TestAbility onBackground');
  }
}
