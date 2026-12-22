/**
 * DATA_TRANSFER 长时任务守卫（backgroundTaskManager 生产形态，PocBackgroundTask
 * 语义转正）：begin(context) startBackgroundRunning(DATA_TRANSFER, wantAgent)
 * 申请后台传输保活，end() stopBackgroundRunning 释放。起停由装配侧挂接传输事件
 * （首个会话入窗起/全终态止），本组件幂等——重复 begin/未运行 end 静默跳过，
 * 异常入日志不炸事件路径。系统侧约束：传输速率持续过低或进度 10 分钟级不更新
 * 系统撤销任务——实况窗/通知进度更新保活（LiveViewTracker 同链）。
 * wantAgent 点击回链 EntryAbility（WANT_ROUTE_KEY session→S05）。
 */
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { WANT_ROUTE_KEY } from '../ui/viewmodel/NavParams';

const ENTRY_ABILITY = 'EntryAbility';

export class BackgroundTaskGuard {
  private log: (line: string) => void;
  private context: common.UIAbilityContext | null = null;
  private runningValue: boolean = false;

  constructor(log: (line: string) => void) {
    this.log = log;
  }

  isRunning(): boolean {
    return this.runningValue;
  }

  /** 起 DATA_TRANSFER 长时任务（幂等；失败入日志不抛——事件路径不炸）。 */
  async begin(context: common.UIAbilityContext): Promise<void> {
    if (this.runningValue) {
      return;
    }
    try {
      const parameters: Record<string, Object> = {};
      parameters[WANT_ROUTE_KEY] = 'session';
      const want: Want = {
        bundleName: context.abilityInfo.bundleName,
        abilityName: ENTRY_ABILITY,
        parameters: parameters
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
      this.context = context;
      this.runningValue = true;
      this.log('DATA_TRANSFER 长时任务已启动');
    } catch (err) {
      this.log(`长时任务启动失败: ${(err as BusinessError).message}`);
    }
  }

  /** 止长时任务（幂等；未运行静默跳过）。 */
  async end(): Promise<void> {
    const context: common.UIAbilityContext | null = this.context;
    if (!this.runningValue || context === null) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(context);
      this.log('长时任务已停止');
    } catch (err) {
      this.log(`长时任务停止失败: ${(err as BusinessError).message}`);
    }
    this.runningValue = false;
    this.context = null;
  }
}
