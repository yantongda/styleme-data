// [API 12+] 归位提醒服务（对应原 Flutter flutter_local_notifications 的归位提醒）
// 使用 reminderAgentManager 系统定时提醒（REMINDER_TYPE_TIMER，需 PUBLISH_AGENT_REMINDER 权限）
// + notificationManager 即时通知兜底。
import { common } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PermissionService } from './PermissionService';

const TAG: string = 'StyleMeNotify';

export class NotificationService {
  // 发布「N 秒后」的定时归位提醒（系统级，App 不在前台也触发）
  static async scheduleReturnReminder(context: common.UIAbilityContext,
    secondsFromNow: number, title: string, content: string): Promise<number> {
    const granted = await PermissionService.requestReminder(context);
    if (!granted) {
      hilog.warn(0x0000, TAG, 'PUBLISH_AGENT_REMINDER not granted, fallback to notification');
      return await NotificationService.publishNow(context, title, content);
    }
    try {
      const reminder: reminderAgentManager.ReminderRequestTimer = {
        reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_TIMER,
        triggerTimeInSeconds: secondsFromNow,
        title: title,
        content: content,
      };
      const id: number = await reminderAgentManager.publishReminder(reminder);
      hilog.info(0x0000, TAG, 'reminder published id=%{public}d', id);
      return id;
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'publishReminder failed: %{public}d %{public}s', e.code, e.message);
      return -1;
    }
  }

  // 即时通知（兜底 / 归位完成反馈）
  static async publishNow(context: common.UIAbilityContext, title: string, content: string): Promise<void> {
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        await notificationManager.requestEnableNotification(context);
      }
      const request: notificationManager.NotificationRequest = {
        id: Math.floor(Date.now() / 1000) % 100000,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: title,
            text: content,
          },
        },
      };
      await notificationManager.publish(request);
      hilog.info(0x0000, TAG, 'notification published');
    } catch (err) {
      const e = err as BusinessError;
      hilog.error(0x0000, TAG, 'publishNow failed: %{public}d %{public}s', e.code, e.message);
    }
  }

  // 取消指定提醒
  static async cancelReminder(reminderId: number): Promise<void> {
    if (reminderId <= 0) {
      return;
    }
    try {
      await reminderAgentManager.cancelReminder(reminderId);
    } catch (err) {
      const e = err as BusinessError;
      hilog.warn(0x0000, TAG, 'cancelReminder failed: %{public}d %{public}s', e.code, e.message);
    }
  }
}
