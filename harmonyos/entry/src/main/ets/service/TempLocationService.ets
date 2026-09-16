// [API 12+] 临时位置服务：语音「X 放 Y」/ 归位提醒 / 待整理列表
// 联动 temporary_location 表与 NotificationService 定时提醒。
import { common } from '@kit.AbilityKit';
import { DbHelper } from '../db/DbHelper';
import { TemporaryLocation } from '../model/TemporaryLocation';
import { NotificationService } from './NotificationService';

export class TempLocationService {
  // 把单品放入临时位置：记录 + 默认 30 分钟后归位提醒
  static async putItemToTemp(context: common.UIAbilityContext,
    itemId: string, locationName: string, secondsFromNow: number): Promise<boolean> {
    if (locationName.trim().length === 0) {
      return false;
    }
    const now = new Date();
    const t = new TemporaryLocation();
    t.id = `${now.getTime()}`;
    t.itemId = itemId;
    t.tempLocationName = locationName.trim();
    t.createdAt = now.toISOString();
    t.remindAt = new Date(now.getTime() + secondsFromNow * 1000).toISOString();
    t.isReturned = false;
    await DbHelper.getInstance().insertTemporaryLocation(context, t);
    await NotificationService.scheduleReturnReminder(
      context, secondsFromNow, '归位提醒',
      `「${t.tempLocationName}」里的单品该归位啦`);
    return true;
  }

  // 待归位列表（未归位的临时位置）
  static async pendingList(context: common.UIAbilityContext): Promise<TemporaryLocation[]> {
    return DbHelper.getInstance().queryPendingTempLocations(context);
  }
}
