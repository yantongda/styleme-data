// [API 12+] 运行时权限统一封装
// 对应原 Flutter permission_handler。user_grant 权限需先声明于 module.json5，
// 运行时经此请求（相机/麦克风/相册/提醒）。
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'StyleMePerm';

export class PermissionService {
  // 请求一组权限；返回是否全部授权
  static async request(context: common.UIAbilityContext, permissions: Array<Permissions>): Promise<boolean> {
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    try {
      const result: abilityAccessCtrl.PermissionRequestResult =
        await atManager.requestPermissionsFromUser(context, permissions);
      const granted: string[] = result.authResults;
      if (granted.length !== permissions.length) {
        hilog.warn(0x0000, TAG, '部分权限被拒绝');
        return false;
      }
      for (let i = 0; i < granted.length; i++) {
        if (granted[i] !== '0') { // 0 = 授权
          hilog.warn(0x0000, TAG, '权限 %{public}s 未授权', permissions[i]);
          return false;
        }
      }
      return true;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'requestPermissionsFromUser failed: %{public}d %{public}s', e.code, e.message);
      return false;
    }
  }

  static async requestCamera(context: common.UIAbilityContext): Promise<boolean> {
    return PermissionService.request(context, ['ohos.permission.CAMERA']);
  }

  static async requestMicrophone(context: common.UIAbilityContext): Promise<boolean> {
    return PermissionService.request(context, ['ohos.permission.MICROPHONE']);
  }

  static async requestMedia(context: common.UIAbilityContext): Promise<boolean> {
    return PermissionService.request(context, ['ohos.permission.READ_IMAGEVIDEO']);
  }

  static async requestReminder(context: common.UIAbilityContext): Promise<boolean> {
    return PermissionService.request(context, ['ohos.permission.PUBLISH_AGENT_REMINDER']);
  }
}
