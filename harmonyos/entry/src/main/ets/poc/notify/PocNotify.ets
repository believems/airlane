import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { PocLog } from '../PocLog';

export const POC_NOTIFY_ID_ONGOING = 9101;
export const POC_NOTIFY_ID_DONE = 9102;
const POC_ENTRY_ABILITY = 'EntryAbility';

/**
 * 通知封装（NotificationKit）三态：
 * - 权限申请 requestEnableNotification(context) + isNotificationEnabled 回执；
 * - 常驻通知：isOngoing + isUnremovable 形态（传输进行中，不可被用户划除），
 *   固定 id 重复 publish 即原地更新；cancel(id) 撤销；
 * - 完成通知：普通 BASIC_TEXT 通知，独立 id，点击 wantAgent 回链 EntryAbility。
 * 内容类型走 notificationContentType（新字段）+ normal  basic 文本。
 */
export class PocNotify {
  private context: common.UIAbilityContext;
  private clickAgent: WantAgent | null = null;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async requestEnable(): Promise<void> {
    await notificationManager.requestEnableNotification(this.context);
    const enabled: boolean = await notificationManager.isNotificationEnabled();
    PocLog.append('notify', `通知权限申请完成 enabled=${enabled}`);
  }

  async publishOngoing(title: string, text: string): Promise<void> {
    const agent: WantAgent = await this.requireClickAgent();
    const normal: notificationManager.NotificationBasicContent = { title: title, text: text };
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: normal
    };
    const request: notificationManager.NotificationRequest = {
      id: POC_NOTIFY_ID_ONGOING,
      content: content,
      isOngoing: true,
      isUnremovable: true,
      wantAgent: agent
    };
    await notificationManager.publish(request);
    PocLog.append('notify', `常驻通知已发 id=${POC_NOTIFY_ID_ONGOING} title=${title}`);
  }

  async publishDone(title: string, text: string): Promise<void> {
    const agent: WantAgent = await this.requireClickAgent();
    const normal: notificationManager.NotificationBasicContent = { title: title, text: text };
    const content: notificationManager.NotificationContent = {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: normal
    };
    const request: notificationManager.NotificationRequest = {
      id: POC_NOTIFY_ID_DONE,
      content: content,
      wantAgent: agent
    };
    await notificationManager.publish(request);
    PocLog.append('notify', `完成通知已发 id=${POC_NOTIFY_ID_DONE} title=${title}`);
  }

  async cancelOngoing(): Promise<void> {
    await notificationManager.cancel(POC_NOTIFY_ID_ONGOING);
    PocLog.append('notify', `常驻通知已撤销 id=${POC_NOTIFY_ID_ONGOING}`);
  }

  private async requireClickAgent(): Promise<WantAgent> {
    const cached: WantAgent | null = this.clickAgent;
    if (cached !== null) {
      return cached;
    }
    const want: Want = {
      bundleName: this.context.abilityInfo.bundleName,
      abilityName: POC_ENTRY_ABILITY
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    this.clickAgent = agent;
    return agent;
  }
}
