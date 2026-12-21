import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { PocLog } from '../PocLog';

const POC_ENTRY_ABILITY = 'EntryAbility';

/**
 * DATA_TRANSFER 长时任务封装：startBackgroundRunning(context, DATA_TRANSFER, wantAgent)
 * 申请后台传输保活，stopBackgroundRunning(context) 释放；wantAgent 点击回链 EntryAbility。
 * 系统侧约束（d.ts 实核）：传输速率持续过低或进度长时间（10 分钟级）不更新，
 * 系统会撤销该长时任务——PoC 需配合实况窗/通知进度更新保活，运行时实测后置。
 */
export class PocBackgroundTask {
  private runningValue: boolean = false;

  isRunning(): boolean {
    return this.runningValue;
  }

  async start(context: common.UIAbilityContext): Promise<void> {
    if (this.runningValue) {
      throw new Error('长时任务已在运行，不可重复 start');
    }
    const want: Want = {
      bundleName: context.abilityInfo.bundleName,
      abilityName: POC_ENTRY_ABILITY
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    await backgroundTaskManager.startBackgroundRunning(context,
      backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
    this.runningValue = true;
    PocLog.append('bgtask', 'DATA_TRANSFER 长时任务已启动（通知点击回链 EntryAbility）');
  }

  async stop(context: common.UIAbilityContext): Promise<void> {
    if (!this.runningValue) {
      PocLog.append('bgtask', '长时任务未在运行，stop 忽略');
      return;
    }
    await backgroundTaskManager.stopBackgroundRunning(context);
    this.runningValue = false;
    PocLog.append('bgtask', '长时任务已停止');
  }
}
